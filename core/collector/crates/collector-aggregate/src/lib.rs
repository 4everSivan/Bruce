#![deny(unsafe_code)]

//! Token, cost, day, model, and project aggregation.

use collector_domain::{
    AgentUsage, CollectionWindow, DailyModelUsage, DailyUsage, HourModelUsage, ModelPricing,
    ModelUsage, MonthModelUsage, PricingTable, ProjectUsage, TokenBucket, UsageContributionBuilder,
};
use std::collections::{BTreeMap, HashMap};

pub use collector_domain::{ModelDelta, ProjectDelta, UsageContribution, UsageSample};

/// C269: 聚合器不再复制 `UsageContributionBuilder` 的字段与合并逻辑,
/// 只保留最终 artifact 装配 (token → 展示结构 + 计价)。
#[derive(Debug, Clone)]
pub struct UsageAccumulator {
    window: CollectionWindow,
    builder: UsageContributionBuilder,
}

/// C342: `finalize_with_pricing` 单次调用生命周期内的模型解析正/负向局部缓存，
/// 避免日/月/小时/今日桶对同一前缀匹配或未知模型重复全表扫描。
struct PricingResolveCache<'a> {
    pricing: &'a PricingTable,
    resolved: HashMap<&'a str, Option<ModelPricing>>,
}

impl<'a> PricingResolveCache<'a> {
    fn new(pricing: &'a PricingTable) -> Self {
        Self {
            pricing,
            resolved: HashMap::new(),
        }
    }

    fn resolve(&mut self, model: &'a str) -> Option<&ModelPricing> {
        self.resolved
            .entry(model)
            .or_insert_with(|| self.pricing.resolve(model))
            .as_ref()
    }

    fn price_bucket(&mut self, model: &'a str, bucket: &TokenBucket) -> (Option<f64>, Option<f64>) {
        let pricing = self.pricing;
        match self.resolve(model) {
            Some(rule) => (
                Some(pricing.calculate_cost(bucket, rule)),
                Some(pricing.calculate_cache_savings(bucket, rule)),
            ),
            None => (None, None),
        }
    }
}

impl UsageAccumulator {
    pub fn new(window: CollectionWindow) -> Self {
        let builder = UsageContributionBuilder::new(window.clone());
        Self { window, builder }
    }

    pub fn merge_delta(&mut self, delta: &UsageContribution) -> bool {
        self.builder.merge_contribution(delta)
    }

    pub fn finalize(self, agent_id: &str, agent_name: &str) -> AgentUsage {
        self.finalize_with_pricing(agent_id, agent_name, &PricingTable::default())
    }

    pub fn finalize_with_pricing(
        self,
        agent_id: &str,
        agent_name: &str,
        pricing: &PricingTable,
    ) -> AgentUsage {
        let contribution = self.builder.contribution();
        let models_today: HashMap<String, TokenBucket> = contribution
            .models_today
            .iter()
            .map(|entry| (entry.model.clone(), entry.bucket.clone()))
            .collect();
        let model_order: Vec<String> = contribution
            .models_today
            .iter()
            .map(|entry| entry.model.clone())
            .collect();
        let projects_today: HashMap<String, u64> = contribution
            .projects_today
            .iter()
            .map(|entry| (entry.name.clone(), entry.total))
            .collect();
        let project_order: Vec<String> = contribution
            .projects_today
            .iter()
            .map(|entry| entry.name.clone())
            .collect();

        let empty = TokenBucket::default();
        let daily = self
            .window
            .day_list
            .iter()
            .map(|date| {
                let bucket = contribution.by_day.get(date).unwrap_or(&empty);
                DailyUsage {
                    date: date.clone(),
                    input: bucket.display_input(),
                    output: bucket.output,
                    total: bucket.total,
                    cache_read: bucket.cache_read,
                    cache_creation: bucket.cache_creation,
                }
            })
            .collect();
        let today = contribution
            .by_day
            .get(&self.window.today)
            .cloned()
            .unwrap_or_default();

        let mut ordered_models: Vec<(usize, String, TokenBucket)> = model_order
            .iter()
            .enumerate()
            .filter_map(|(position, model)| {
                models_today
                    .get(model)
                    .cloned()
                    .map(|bucket| (position, model.clone(), bucket))
            })
            .filter(|(_, model, bucket)| model != "<synthetic>" && bucket.total > 0)
            .collect();
        ordered_models.sort_by(|left, right| {
            right
                .2
                .total
                .cmp(&left.2.total)
                .then_with(|| left.0.cmp(&right.0))
        });

        let mut pricing_cache = PricingResolveCache::new(pricing);
        let mut today_models = Vec::with_capacity(ordered_models.len());
        for (_, model, bucket) in &ordered_models {
            let cost_usd = pricing_cache
                .resolve(model.as_str())
                .map(|rule| pricing.calculate_cost(bucket, rule));
            today_models.push(ModelUsage {
                model: model.clone(),
                total: bucket.total,
                input: bucket.display_input(),
                output: bucket.output,
                cost_usd,
                speed_output: None,
                speed_latency_ms: None,
            });
        }
        // C334: 仪表盘 Agent 用量卡最多展示 10 种模型。
        today_models.truncate(10);
        let models = today_models
            .iter()
            .map(|model| (model.model.clone(), model.total))
            .collect();

        let mut total_today_cost = 0.0;
        let mut has_cost = false;
        for (model, bucket) in &models_today {
            if let Some(rule) = pricing_cache.resolve(model.as_str()) {
                total_today_cost += pricing.calculate_cost(bucket, rule);
                has_cost = true;
            }
        }
        // C253: has_cost 只表示「价卡命中」，合法 $0 定价仍是已计价 (Some(0.0))。
        let today_cost_usd = if has_cost {
            Some(total_today_cost)
        } else {
            None
        };

        let model_months: BTreeMap<String, BTreeMap<String, u64>> = contribution
            .models_by_month
            .iter()
            .map(|(month, models)| {
                (
                    month.clone(),
                    models
                        .iter()
                        .map(|(model, bucket)| (model.clone(), bucket.total))
                        .collect(),
                )
            })
            .collect();

        let mut projects: Vec<(usize, String, u64)> = project_order
            .iter()
            .enumerate()
            .filter_map(|(position, project)| {
                projects_today
                    .get(project)
                    .copied()
                    .map(|total| (position, project.clone(), total))
            })
            .collect();
        projects.sort_by(|left, right| right.2.cmp(&left.2).then_with(|| left.0.cmp(&right.0)));
        let projects = projects
            .into_iter()
            .take(3)
            .map(|(_, name, total)| ProjectUsage { name, total })
            .collect();

        // C070 工作台明细: 非零桶全部输出 (不过滤任何模型), 任一范围内模型桶合计 = token 合计。
        // 只保留窗口内且属于最近 DETAIL_DAYS 天的日期 (增量缓存可能残留更早日期)。
        let detail_floor = self
            .window
            .day_list
            .len()
            .saturating_sub(collector_domain::DETAIL_DAYS);
        let detail_days: std::collections::BTreeSet<&String> =
            self.window.day_list[detail_floor..].iter().collect();
        let daily_models = contribution
            .models_by_day
            .iter()
            .filter(|(day, _)| detail_days.contains(day))
            .flat_map(|(day, models)| {
                models
                    .iter()
                    .filter(|(_, bucket)| bucket.total > 0)
                    .map(move |(model, bucket)| (day, model, bucket))
            })
            .map(|(day, model, bucket)| {
                let (cost_usd, cache_savings_usd) =
                    pricing_cache.price_bucket(model.as_str(), bucket);
                DailyModelUsage {
                    date: day.clone(),
                    model: model.clone(),
                    tokens: bucket.clone(),
                    cost_usd,
                    cache_savings_usd,
                }
            })
            .collect();
        let month_models = contribution
            .models_by_month
            .iter()
            .flat_map(|(month, models)| {
                models
                    .iter()
                    .filter(|(_, bucket)| bucket.total > 0)
                    .map(move |(model, bucket)| (month, model, bucket))
            })
            .map(|(month, model, bucket)| {
                let (cost_usd, cache_savings_usd) =
                    pricing_cache.price_bucket(model.as_str(), bucket);
                MonthModelUsage {
                    month: month.clone(),
                    model: model.clone(),
                    tokens: bucket.clone(),
                    cost_usd,
                    cache_savings_usd,
                }
            })
            .collect();
        let hour_models = contribution
            .hour_models_today
            .iter()
            .flat_map(|(hour, models)| {
                models
                    .iter()
                    .filter(|(_, bucket)| bucket.total > 0)
                    .map(move |(model, bucket)| (*hour, model, bucket))
            })
            .map(|(hour, model, bucket)| {
                let (cost_usd, cache_savings_usd) =
                    pricing_cache.price_bucket(model.as_str(), bucket);
                HourModelUsage {
                    hour,
                    model: model.clone(),
                    tokens: bucket.clone(),
                    cost_usd,
                    cache_savings_usd,
                }
            })
            .collect();

        AgentUsage {
            id: agent_id.to_owned(),
            name: agent_name.to_owned(),
            status: "ok".to_owned(),
            note: String::new(),
            quota: None,
            today,
            daily,
            models,
            model_months,
            today_models,
            projects,
            hours: contribution.hours.clone(),
            today_cost_usd,
            daily_models,
            month_models,
            hour_models,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{UsageAccumulator, UsageSample};
    use collector_domain::{CollectionWindow, PricingTable, UsageContributionBuilder};
    use serde_json::json;

    fn window() -> CollectionWindow {
        let context = serde_json::from_value(json!({
            "now": "2026-07-28T12:00:00+08:00",
            "timezone": "Asia/Shanghai",
            "days": 3
        }))
        .unwrap();
        CollectionWindow::from_context(&context).unwrap()
    }

    #[test]
    fn window_boundaries_and_cache_input_match_shared_contract() {
        let mut builder = UsageContributionBuilder::new(window());
        assert!(builder.record(
            UsageSample {
                timestamp_millis: 1_785_211_200_000,
                model: Some("provider/model[fast]"),
                input: 10,
                output: 3,
                cache_read: 2,
                cache_creation: 1,
                cache_creation_1h: 0,
                project: Some("Bruce"),
            },
            &PricingTable::default(),
        ));
        let contribution = builder.contribution();
        let mut aggregate = UsageAccumulator::new(window());
        assert!(aggregate.merge_delta(&contribution));
        let agent = aggregate.finalize("fixture", "Fixture");
        assert_eq!(agent.today.input, 10);
        assert_eq!(agent.today.cache_read, 2);
        assert_eq!(agent.today.total, 16);
        assert_eq!(agent.today_models[0].input, 13);
        assert_eq!(agent.projects[0].name, "Bruce");
        assert_eq!(agent.hours.iter().sum::<u64>(), 16);
        assert_eq!(agent.daily.len(), 3);
        // 自然月 × 模型聚合: 3 天窗口全部落在 2026-07, 样本模型全量归档
        assert_eq!(agent.model_months.len(), 1);
        let july = &agent.model_months["2026-07"];
        assert_eq!(july["provider/model[fast]"], 16);
        assert!(agent.today_models[0].cost_usd.is_none());
        assert!(agent.today_cost_usd.is_none());
        let encoded = serde_json::to_value(&agent).unwrap();
        assert!(encoded["todayCostUsd"].is_null());
        assert!(encoded["todayModels"][0]["costUsd"].is_null());
        assert_eq!(
            encoded["modelMonths"]["2026-07"]["provider/model[fast]"],
            16
        );
    }

    #[test]
    fn pricing_calculates_positive_costs_for_builtin_and_overrides() {
        let mut builder = UsageContributionBuilder::new(window());
        assert!(builder.record(
            UsageSample {
                timestamp_millis: 1_785_211_200_000,
                model: Some("k3-agent"),
                input: 1_000_000,
                output: 100_000,
                cache_read: 500_000,
                cache_creation: 0,
                cache_creation_1h: 0,
                project: Some("Bruce"),
            },
            &PricingTable::default(),
        ));
        let contribution = builder.contribution();
        let mut aggregate = UsageAccumulator::new(window());
        assert!(aggregate.merge_delta(&contribution));
        let agent = aggregate.finalize("fixture", "Fixture");
        assert!(agent.today_cost_usd.is_some());
        let cost = agent.today_cost_usd.unwrap();
        assert!((cost - 4.65).abs() < 1e-4);
        assert_eq!(agent.today_models[0].cost_usd, Some(cost));
    }

    /// C253: 合法 $0 定价仍是「已计价」，不得因合计为 0 被误报为未计价。
    #[test]
    fn zero_priced_model_keeps_priced_semantics() {
        let mut builder = UsageContributionBuilder::new(window());
        assert!(builder.record(
            UsageSample {
                timestamp_millis: 1_785_211_200_000,
                model: Some("free-model"),
                input: 10_000,
                output: 1_000,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
                project: Some("Bruce"),
            },
            &PricingTable::default(),
        ));
        let contribution = builder.contribution();
        let mut aggregate = UsageAccumulator::new(window());
        assert!(aggregate.merge_delta(&contribution));
        let catalog = vec![collector_domain::CatalogModel {
            model: "free-model".to_string(),
            display_name: "Free".to_string(),
            vendor: "Free".to_string(),
            input: 0.0,
            output: 0.0,
            cache_read: None,
            cache_write: None,
            note: "Free tier".to_string(),
            listed: true,
            alias_of: None,
            peak: None,
            long_context: None,
        }];
        let pricing = collector_domain::PricingTable::with_catalog(
            &catalog,
            std::collections::HashMap::new(),
        );
        let agent = aggregate.finalize_with_pricing("fixture", "Fixture", &pricing);
        assert_eq!(agent.today_cost_usd, Some(0.0));
        assert_eq!(agent.today_models[0].cost_usd, Some(0.0));
        let encoded = serde_json::to_value(&agent).unwrap();
        assert_eq!(encoded["todayCostUsd"], 0.0);
    }

    /// C070: 工作台明细桶 —— 最近 31 天 日期×模型、全部月份 月×模型、今日 小时×模型,
    /// 均为原始 token 口径并带采集端计价; 逐日补充原始缓存拆分。
    #[test]
    fn workbench_detail_buckets_are_real_bounded_and_priced() {
        const NOW: i64 = 1_785_211_200_000; // 2026-07-28T12:00:00+08:00
        const DAY: i64 = 86_400_000;
        let window = {
            let context = serde_json::from_value(json!({
                "now": "2026-07-28T12:00:00+08:00", "timezone": "Asia/Shanghai", "days": 40
            }))
            .unwrap();
            CollectionWindow::from_context(&context).unwrap()
        };
        let mut builder = UsageContributionBuilder::new(window.clone());
        let sample = |at: i64, model: &'static str, input: u64, cache_read: u64| UsageSample {
            timestamp_millis: at,
            model: Some(model),
            input,
            output: 100,
            cache_read,
            cache_creation: 10,
            cache_creation_1h: 0,
            project: None,
        };
        // 39 天前 (超出 31 天明细期, 只进月桶), 20 天前, 今日 10:00 与 12:00 两个模型
        let pricing = PricingTable::default();
        for record in [
            sample(NOW - 39 * DAY, "k3-agent", 1_000, 0),
            sample(NOW - 20 * DAY, "k3-agent", 2_000, 500),
            sample(NOW - 2 * 3_600_000, "k3-agent", 3_000, 1_000),
            sample(NOW, "mystery-model", 4_000, 0),
        ] {
            assert!(builder.record(record, &pricing));
        }
        let mut aggregate = UsageAccumulator::new(window);
        assert!(aggregate.merge_delta(&builder.contribution()));
        let agent = aggregate.finalize("fixture", "Fixture");

        // 逐日原始缓存拆分; input 仍为含缓存的展示口径
        let today = agent.daily.last().unwrap();
        assert_eq!(today.cache_read, 1_000);
        assert_eq!(today.cache_creation, 20);
        assert_eq!(today.input, 3_000 + 4_000 + 1_000 + 20);

        // 日期×模型: 39 天前的样本不在明细期内; 每天模型桶之和 = 当日合计
        let dates: std::collections::BTreeSet<&str> =
            agent.daily_models.iter().map(|d| d.date.as_str()).collect();
        assert_eq!(dates.len(), 2, "只含 20 天前与今日");
        for day in &agent.daily {
            let sum: u64 = agent
                .daily_models
                .iter()
                .filter(|d| d.date == day.date)
                .map(|d| d.tokens.total)
                .sum();
            if dates.contains(day.date.as_str()) {
                assert_eq!(sum, day.total, "{}", day.date);
            }
        }
        // 月×模型覆盖全部月份 (6 月与 7 月)
        let months: std::collections::BTreeSet<&str> = agent
            .month_models
            .iter()
            .map(|m| m.month.as_str())
            .collect();
        assert_eq!(months, ["2026-06", "2026-07"].into_iter().collect());
        let month_total: u64 = agent.month_models.iter().map(|m| m.tokens.total).sum();
        let daily_total: u64 = agent.daily.iter().map(|d| d.total).sum();
        assert_eq!(month_total, daily_total);

        // 今日 小时×模型: 10 点 k3-agent, 12 点 mystery-model; 与 hours 合计一致
        let hours: Vec<(u8, &str)> = agent
            .hour_models
            .iter()
            .map(|h| (h.hour, h.model.as_str()))
            .collect();
        assert_eq!(hours, vec![(10, "k3-agent"), (12, "mystery-model")]);
        let hour_sum: u64 = agent.hour_models.iter().map(|h| h.tokens.total).sum();
        assert_eq!(hour_sum, agent.hours.iter().sum::<u64>());

        // 计价: 内置单价命中则有费用与缓存收益; 未知模型两者为 null (工作台计为未定价)
        let priced = agent
            .daily_models
            .iter()
            .find(|d| d.model == "k3-agent" && d.tokens.cache_read == 1_000)
            .unwrap();
        // k3-agent: 输入 3.00 / 输出 15.00 / 缓存读 0.30 (USD/1M); 缓存写入按输入计价
        let expected = (3_000.0 * 3.0 + 100.0 * 15.0 + 1_000.0 * 0.30 + 10.0 * 3.0) / 1_000_000.0;
        assert!((priced.cost_usd.unwrap() - expected).abs() < 1e-12);
        assert!((priced.cache_savings_usd.unwrap() - 1_000.0 * 2.70 / 1_000_000.0).abs() < 1e-12);
        let unpriced = agent
            .hour_models
            .iter()
            .find(|h| h.model == "mystery-model")
            .unwrap();
        assert!(unpriced.cost_usd.is_none() && unpriced.cache_savings_usd.is_none());

        // 序列化字段名 (artifact 契约)
        let encoded = serde_json::to_value(&agent).unwrap();
        assert!(encoded["dailyModels"][0]["cacheRead"].is_u64());
        assert!(encoded["monthModels"][0]["month"].is_string());
        assert!(encoded["hourModels"][0]["hour"].is_u64());
        assert!(encoded["daily"][0]["cacheCreation"].is_u64());
    }

    /// C334: 仪表盘最多展示 10 种模型, today_models 截断上限同步至 10,
    /// 且无速率样本时省略 speedOutput / speedLatencyMs 保持向后兼容。
    #[test]
    fn today_models_keeps_top_ten_and_omits_unset_speed_fields() {
        const NOW: i64 = 1_785_211_200_000;
        let mut builder = UsageContributionBuilder::new(window());
        let pricing = PricingTable::default();
        for idx in 1..=12u64 {
            let model = format!("model-{idx:02}");
            assert!(builder.record(
                UsageSample {
                    timestamp_millis: NOW,
                    model: Some(&model),
                    input: idx * 100,
                    output: idx * 10,
                    cache_read: 0,
                    cache_creation: 0,
                    cache_creation_1h: 0,
                    project: None,
                },
                &pricing,
            ));
        }
        let mut aggregate = UsageAccumulator::new(window());
        assert!(aggregate.merge_delta(&builder.contribution()));
        let agent = aggregate.finalize("fixture", "Fixture");

        assert_eq!(agent.today_models.len(), 10);
        let names: Vec<&str> = agent
            .today_models
            .iter()
            .map(|item| item.model.as_str())
            .collect();
        assert_eq!(
            names,
            vec![
                "model-12", "model-11", "model-10", "model-09", "model-08", "model-07", "model-06",
                "model-05", "model-04", "model-03",
            ]
        );
        let encoded = serde_json::to_value(&agent).unwrap();
        let first = encoded["todayModels"][0].as_object().unwrap();
        assert!(!first.contains_key("speedOutput"));
        assert!(!first.contains_key("speedLatencyMs"));
    }

    /// C342: 计费语义与契约零漂移回归 ——
    /// 1) 零 Token 已定价模型保持 today_cost_usd = Some(0.0) 而非 None；
    /// 2) >10 模型总费用覆盖 Top 10 之外模型；
    /// 3) `<synthetic>` 从 today_models 过滤但计费/缓存契约不变；
    /// 4) 前缀匹配与未知模型负向缓存、分档边界（跨午夜与阈值 ±1）与缓存前完全一致。
    #[test]
    fn c342_resolve_cache_and_tier_fast_path_preserve_exact_billing_contracts() {
        const NOW: i64 = 1_785_211_200_000; // 2026-07-28T12:00:00+08:00
        let pricing = collector_domain::PricingTable::default();

        // 1. 零 Token 已定价模型 -> today_cost_usd 保持 Some(0.0)，且 today_models 过滤零桶
        let mut zero_builder = UsageContributionBuilder::new(window());
        assert!(zero_builder.record(UsageSample {
            timestamp_millis: NOW,
            model: Some("k3-agent-20261101"),
            input: 0,
            output: 0,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
            project: None,
        }));
        let mut zero_acc = UsageAccumulator::new(window());
        assert!(zero_acc.merge_delta(&zero_builder.contribution()));
        let zero_agent = zero_acc.finalize_with_pricing("fixture", "Fixture", &pricing);
        assert!(zero_agent.today_models.is_empty());
        assert_eq!(zero_agent.today_cost_usd, Some(0.0));

        // 2. >10 模型总费用覆盖 Top 10 之外的已定价模型 + `<synthetic>` 过滤 + 未知模型负向缓存
        let mut builder = UsageContributionBuilder::new(window());
        for idx in 1..=10u64 {
            let unknown = format!("unknown-rank-{idx:02}");
            assert!(builder.record(UsageSample {
                timestamp_millis: NOW,
                model: Some(&unknown),
                input: 100_000 + idx * 10_000,
                output: 1_000,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
                project: None,
            }));
        }
        // 第 11 名（Top 10 之外）是已定价前缀模型 k3-agent-20261101（input=10,000 -> $0.03）
        assert!(builder.record(UsageSample {
            timestamp_millis: NOW,
            model: Some("k3-agent-20261101"),
            input: 10_000,
            output: 0,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
            project: None,
        }));
        // `<synthetic>` 必须从 today_models 过滤
        assert!(builder.record(UsageSample {
            timestamp_millis: NOW,
            model: Some("<synthetic>"),
            input: 999_999,
            output: 0,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
            project: None,
        }));
        let mut acc = UsageAccumulator::new(window());
        assert!(acc.merge_delta(&builder.contribution()));
        let agent = acc.finalize_with_pricing("fixture", "Fixture", &pricing);
        assert_eq!(agent.today_models.len(), 10);
        assert!(
            agent
                .today_models
                .iter()
                .all(|m| m.model != "<synthetic>" && m.model != "k3-agent-20261101"),
            "<synthetic> 过滤且 Top 10 截断不含第 11 名"
        );
        assert!(
            (agent.today_cost_usd.unwrap() - 0.03).abs() < 1e-9,
            "today_cost_usd 必须包含 Top 10 之外的已定价模型"
        );
        assert!(agent.today_models.iter().all(|m| m.cost_usd.is_none()));

        // 3. 分档边界（跨 UTC 午夜与阈值 ±1）在预索引快路径下精确匹配
        let midnight_catalog = vec![collector_domain::CatalogModel {
            model: "midnight-tiered".to_owned(),
            display_name: "Midnight Tiered".to_owned(),
            vendor: "Test".to_owned(),
            input: 1.0,
            output: 2.0,
            cache_read: Some(0.1),
            cache_write: None,
            note: "C342 test".to_owned(),
            listed: true,
            alias_of: None,
            peak: Some(collector_domain::pricing::PeakPricing {
                input: 2.0,
                output: 4.0,
                cache_read: Some(0.2),
                start_minute_utc: 22 * 60,
                end_minute_utc: 2 * 60,
            }),
            long_context: Some(collector_domain::pricing::LongContextPricing {
                threshold: 100_000,
                input: 3.0,
                output: 6.0,
                cache_read: Some(0.3),
            }),
        }];
        let custom_pricing = collector_domain::PricingTable::with_catalog(
            &midnight_catalog,
            std::collections::HashMap::new(),
        );
        let ts = |iso: &str| {
            let ctx = serde_json::from_value(json!({
                "now": iso, "timezone": "UTC", "days": 1
            }))
            .unwrap();
            CollectionWindow::from_context(&ctx)
                .unwrap()
                .now
                .timestamp_millis()
        };
        assert_eq!(
            custom_pricing.rate_class(
                "midnight-tiered-20261230",
                ts("2026-12-30T21:59:00Z"),
                100_000
            ),
            None
        );
        assert_eq!(
            custom_pricing.rate_class(
                "midnight-tiered-20261230",
                ts("2026-12-30T22:00:00Z"),
                100_000
            ),
            Some("peak")
        );
        assert_eq!(
            custom_pricing.rate_class(
                "midnight-tiered-20261230",
                ts("2026-12-30T01:59:00Z"),
                100_001
            ),
            Some("peak_long")
        );
        assert_eq!(
            custom_pricing.rate_class(
                "midnight-tiered-20261230",
                ts("2026-12-30T02:00:00Z"),
                100_001
            ),
            Some("long")
        );
    }
}
