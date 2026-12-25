#![deny(unsafe_code)]

//! 近 N 个自然月统一账单只读聚合引擎 (design/18 R4.2/R4.3)。
//!
//! 单次查询 `usage-history-v1.sqlite` (`agent_month_model`) 与 `billing-ledger-v1.sqlite`
//! (`monthly_plan_snapshots` / `balance_ledger_events` / `balance_snapshots`)，绝无 N+1 查库。

use crate::ledger::{BalanceLedgerEvent, MonthlyPlanSnapshot};
use crate::store::{BillingError, BillingStore};
use chrono::{Datelike, NaiveDate};
use collector_domain::{
    CatalogModel, CodingPlanBillingKind, CodingPlanCatalogFile, PricingTable, TokenBucket,
    VendorAttributionMatcher,
};
use collector_sqlite::{open_read_only, DEFAULT_BUSY_TIMEOUT};
use rusqlite::params;
use serde::{Deserialize, Serialize};
use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MonthlyBillEntry {
    pub vendor_id: String,
    pub display_name: String,
    pub tier_name: Option<String>,
    pub account_count: i64,
    pub billing_kind: String,
    pub actual_cny: f64,
    pub share_percent: f64,
    pub equiv_api_cny: f64,
    pub tokens: u64,
    pub roi_ratio: Option<f64>,
    pub current_balance_cny: Option<f64>,
    pub ledger_events: Vec<BalanceLedgerEvent>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MonthlySummary {
    pub month: String,
    pub days_elapsed: u32,
    pub total_days: u32,
    pub is_current_month: bool,
    pub total_actual_cny: f64,
    pub fixed_subscription_cny: f64,
    pub balance_spend_cny: f64,
    pub equiv_api_cny: f64,
    pub net_saved_cny: f64,
    pub roi_ratio: Option<f64>,
    pub blended_per_1m_cny: Option<f64>,
    pub api_per_1m_cny: Option<f64>,
    pub cache_savings_cny: f64,
    pub cache_hit_rate: Option<f64>,
    pub total_tokens: u64,
    pub daily_spend_cny: Option<f64>,
    pub projected_month_cny: f64,
    pub fx_usd_cny: f64,
    pub entries: Vec<MonthlyBillEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MonthlyBillReport {
    pub fx_usd_cny: f64,
    pub months: Vec<MonthlySummary>,
}

/// 生成截至 `anchor_date` 所在自然月的近 `count` 个自然月列表（升序 `YYYY-MM`）。
pub fn recent_month_keys(anchor_date: NaiveDate, count: usize) -> Vec<(String, u32, u32, bool)> {
    let count = count.clamp(1, 12);
    let anchor_year = anchor_date.year();
    let anchor_month = anchor_date.month() as i32;
    let total_months_now = anchor_year * 12 + (anchor_month - 1);

    let mut out = Vec::with_capacity(count);
    for offset in (0..count).rev() {
        let idx = total_months_now - offset as i32;
        let year = idx.div_euclid(12);
        let month = (idx.rem_euclid(12) + 1) as u32;
        let total_days = days_in_month(year, month);
        let is_current = offset == 0;
        let days_elapsed = if is_current {
            anchor_date.day().min(total_days)
        } else {
            total_days
        };
        out.push((
            format!("{year:04}-{month:02}"),
            days_elapsed,
            total_days,
            is_current,
        ));
    }
    out
}

fn days_in_month(year: i32, month: u32) -> u32 {
    let (next_year, next_month) = if month == 12 {
        (year + 1, 1)
    } else {
        (year, month + 1)
    };
    let start = NaiveDate::from_ymd_opt(year, month, 1).expect("valid start date");
    let end = NaiveDate::from_ymd_opt(next_year, next_month, 1).expect("valid end date");
    (end - start).num_days() as u32
}

fn to_cny(amount: f64, currency: &str, fx_usd_cny: f64) -> f64 {
    if currency.eq_ignore_ascii_case("USD") {
        amount * fx_usd_cny
    } else {
        amount
    }
}

struct UsageMonthRow {
    agent_id: String,
    month: String,
    model: String,
    bucket: TokenBucket,
}

fn load_usage_month_rows(
    usage_history_path: &Path,
    start_month: &str,
    end_month: &str,
) -> Vec<UsageMonthRow> {
    if !usage_history_path.is_file() {
        return Vec::new();
    }
    let Ok(conn) = open_read_only(usage_history_path, DEFAULT_BUSY_TIMEOUT) else {
        return Vec::new();
    };
    let Ok(mut stmt) = conn.prepare(
        "SELECT agent_id, month, model, bucket_json \
         FROM agent_month_model \
         WHERE month >= ?1 AND month <= ?2",
    ) else {
        return Vec::new();
    };
    let Ok(rows) = stmt.query_map(params![start_month, end_month], |row| {
        Ok((
            row.get::<_, String>(0)?,
            row.get::<_, String>(1)?,
            row.get::<_, String>(2)?,
            row.get::<_, String>(3)?,
        ))
    }) else {
        return Vec::new();
    };

    let mut out = Vec::new();
    for row in rows.flatten() {
        let (agent_id, month, model, bucket_json) = row;
        if let Ok(bucket) = serde_json::from_str::<TokenBucket>(&bucket_json) {
            out.push(UsageMonthRow {
                agent_id,
                month,
                model,
                bucket,
            });
        }
    }
    out
}

/// 一次性聚合近 `months` 个自然月的实付支出、服务占比、等价 API 价值与缓存省费 (R4.3)。
pub fn query_monthly_report(
    anchor_date: NaiveDate,
    months: usize,
    pricing_catalog: &[CatalogModel],
    pricing_table: &PricingTable,
    coding_plans: &CodingPlanCatalogFile,
    usage_history_path: &Path,
    billing_store: Option<&BillingStore>,
) -> Result<MonthlyBillReport, BillingError> {
    let month_specs = recent_month_keys(anchor_date, months);
    let start_month = &month_specs.first().expect("at least 1 month").0;
    let end_month = &month_specs.last().expect("at least 1 month").0;
    let fx = coding_plans.fx_rates.usd_cny;

    // 1. 单次批量加载 usage-history (agent_month_model) 与 billing-ledger 三张表，零 N+1
    let usage_rows = load_usage_month_rows(usage_history_path, start_month, end_month);
    let (plan_snapshots, ledger_events, balance_snapshots) = match billing_store {
        Some(store) => (
            store.load_plan_snapshots_range(start_month, end_month)?,
            store.load_ledger_events_range(start_month, end_month)?,
            store.load_balance_snapshots_up_to(end_month)?,
        ),
        None => (Vec::new(), Vec::new(), Vec::new()),
    };

    // 2. 按月份分桶预处理
    let mut usage_by_month: BTreeMap<&str, Vec<&UsageMonthRow>> = BTreeMap::new();
    for row in &usage_rows {
        usage_by_month
            .entry(row.month.as_str())
            .or_default()
            .push(row);
    }

    let mut plans_by_month: BTreeMap<&str, Vec<&MonthlyPlanSnapshot>> = BTreeMap::new();
    for snap in &plan_snapshots {
        plans_by_month
            .entry(snap.month.as_str())
            .or_default()
            .push(snap);
    }

    let mut events_by_month: BTreeMap<&str, Vec<&BalanceLedgerEvent>> = BTreeMap::new();
    for ev in &ledger_events {
        events_by_month
            .entry(ev.month.as_str())
            .or_default()
            .push(ev);
    }

    let matcher = VendorAttributionMatcher::new(pricing_catalog, coding_plans);

    // 3. 逐月聚合
    let mut monthly_summaries = Vec::with_capacity(month_specs.len());
    for (month, days_elapsed, total_days, is_current_month) in &month_specs {
        let month_plans = plans_by_month
            .get(month.as_str())
            .map(Vec::as_slice)
            .unwrap_or(&[]);
        let month_events = events_by_month
            .get(month.as_str())
            .map(Vec::as_slice)
            .unwrap_or(&[]);
        let month_usage = usage_by_month
            .get(month.as_str())
            .map(Vec::as_slice)
            .unwrap_or(&[]);

        // 计算截至本月末每个 (vendor_id, account_id) 的最新余额快照（单次线性折算，按 observed_at 升序后覆盖）
        let mut latest_balance_by_vendor_account: BTreeMap<(String, String), (f64, String)> =
            BTreeMap::new();
        let mut balance_observed_in_month: BTreeSet<String> = BTreeSet::new();
        for snap in &balance_snapshots {
            if snap.month.as_str() > month.as_str() {
                continue;
            }
            let canonical_vendor_id = canonical_balance_vendor_id(&snap.provider_id, coding_plans);
            latest_balance_by_vendor_account.insert(
                (canonical_vendor_id.clone(), snap.account_id.clone()),
                (snap.balance, snap.currency.clone()),
            );
            if snap.month == *month {
                balance_observed_in_month.insert(canonical_vendor_id);
            }
        }

        // 收集当月活跃供应商（供归因匹配器识别专属/聚合 Agent）
        let mut active_vendor_ids = BTreeSet::new();
        for snap in month_plans {
            if snap.included {
                active_vendor_ids.insert(snap.vendor_id.clone());
            }
        }
        let mut events_by_balance_vendor: BTreeMap<String, Vec<BalanceLedgerEvent>> =
            BTreeMap::new();
        for ev in month_events {
            let vendor_id = canonical_balance_vendor_id(&ev.provider_id, coding_plans);
            active_vendor_ids.insert(vendor_id.clone());
            events_by_balance_vendor
                .entry(vendor_id)
                .or_default()
                .push((*ev).clone());
        }
        for vid in &balance_observed_in_month {
            active_vendor_ids.insert(vid.clone());
        }

        // 统计当月 Token、等价 API 价值、缓存省费、命中率与按供应商归因的等价价值
        let mut total_tokens: u64 = 0;
        let mut total_input: u64 = 0;
        let mut total_cache_read: u64 = 0;
        let mut total_cache_creation: u64 = 0;
        let mut equiv_api_cny = 0.0_f64;
        let mut cache_savings_cny = 0.0_f64;
        let mut vendor_equiv_api_cny: BTreeMap<String, f64> = BTreeMap::new();
        let mut vendor_tokens: BTreeMap<String, u64> = BTreeMap::new();

        for row in month_usage {
            total_tokens = total_tokens.saturating_add(row.bucket.total);
            total_input = total_input.saturating_add(row.bucket.input);
            total_cache_read = total_cache_read.saturating_add(row.bucket.cache_read);
            total_cache_creation = total_cache_creation.saturating_add(row.bucket.cache_creation);

            let (row_cost_cny, row_cache_savings_cny) = match pricing_table.resolve(&row.model) {
                Some(pricing) => {
                    let cost_usd = pricing_table.calculate_cost(&row.bucket, &pricing);
                    let save_usd = pricing_table.calculate_cache_savings(&row.bucket, &pricing);
                    (
                        to_cny(cost_usd, &pricing.currency, fx),
                        to_cny(save_usd, &pricing.currency, fx),
                    )
                }
                None => (0.0, 0.0),
            };
            equiv_api_cny += row_cost_cny;
            cache_savings_cny += row_cache_savings_cny;

            let attribution =
                matcher.attribute(Some(&row.agent_id), &row.model, &active_vendor_ids);
            if let Some(vendor_id) = attribution.vendor_id {
                *vendor_equiv_api_cny.entry(vendor_id.clone()).or_insert(0.0) += row_cost_cny;
                *vendor_tokens.entry(vendor_id).or_insert(0) += row.bucket.total;
            }
        }

        // 组装当月统一支出条目（订阅 + 余额统一平铺，不割裂分组）
        let mut entries = Vec::new();
        let mut fixed_subscription_cny = 0.0_f64;
        let mut balance_spend_cny = 0.0_f64;

        for snap in month_plans {
            if !snap.included {
                continue;
            }
            let raw_amount = if snap.cycle == "custom" {
                snap.unit_price
            } else {
                snap.unit_price * (snap.account_count as f64)
            };
            let actual_cny = to_cny(raw_amount, &snap.currency, fx);
            fixed_subscription_cny += actual_cny;

            let vendor_meta = coding_plans.vendor(&snap.vendor_id);
            let display_name = vendor_meta
                .map(|v| v.display_name.clone())
                .unwrap_or_else(|| snap.vendor_id.clone());
            let tier_name = vendor_meta
                .and_then(|v| {
                    v.tiers
                        .iter()
                        .find(|t| t.id.eq_ignore_ascii_case(&snap.tier_id))
                })
                .map(|t| t.name.clone())
                .or_else(|| Some(snap.tier_id.clone()));
            let v_equiv = vendor_equiv_api_cny
                .get(&snap.vendor_id)
                .copied()
                .unwrap_or(0.0);
            let v_tok = vendor_tokens.get(&snap.vendor_id).copied().unwrap_or(0);
            let roi_ratio = (actual_cny > 0.0).then_some(v_equiv / actual_cny);

            entries.push(MonthlyBillEntry {
                vendor_id: snap.vendor_id.clone(),
                display_name,
                tier_name,
                account_count: snap.account_count,
                billing_kind: "subscription".to_owned(),
                actual_cny,
                share_percent: 0.0,
                equiv_api_cny: v_equiv,
                tokens: v_tok,
                roi_ratio,
                current_balance_cny: None,
                ledger_events: Vec::new(),
            });
        }

        // 汇总所有当月存在流水或余额快照的余额型供应商（零硬编码，通用支持多账号多供应商）
        let mut balance_vendor_ids: BTreeSet<String> =
            events_by_balance_vendor.keys().cloned().collect();
        for vid in &balance_observed_in_month {
            balance_vendor_ids.insert(vid.clone());
        }
        for vendor_id in balance_vendor_ids {
            let events = events_by_balance_vendor
                .remove(&vendor_id)
                .unwrap_or_default();
            let spend_cny: f64 = events
                .iter()
                .filter(|ev| ev.kind == "spend")
                .map(|ev| to_cny(ev.delta.abs(), &ev.currency, fx))
                .sum();
            balance_spend_cny += spend_cny;

            let mut account_count: i64 = 0;
            let mut sum_balance_cny = 0.0_f64;
            for ((vid, _acc), (bal, cur)) in &latest_balance_by_vendor_account {
                if vid == &vendor_id {
                    account_count += 1;
                    sum_balance_cny += to_cny(*bal, cur, fx);
                }
            }
            let current_balance_cny = (account_count > 0).then_some(sum_balance_cny);

            let vendor_meta = coding_plans.vendor(&vendor_id);
            let display_name = vendor_meta
                .map(|v| v.display_name.clone())
                .unwrap_or_else(|| vendor_id.clone());
            let v_equiv = vendor_equiv_api_cny.get(&vendor_id).copied().unwrap_or(0.0);
            let v_tok = vendor_tokens.get(&vendor_id).copied().unwrap_or(0);
            let roi_ratio = (spend_cny > 0.0).then_some(v_equiv / spend_cny);

            // 若既无消耗又无流水但当月存在余额快照，仅在当前月保留显示余额与补录入口；
            // 无消费且无流水的纯零条目若也无余额则不污染账单。
            if spend_cny > 0.0 || !events.is_empty() || (*is_current_month && account_count > 0) {
                entries.push(MonthlyBillEntry {
                    vendor_id,
                    display_name,
                    tier_name: None,
                    account_count: account_count.max(1),
                    billing_kind: "balance".to_owned(),
                    actual_cny: spend_cny,
                    share_percent: 0.0,
                    equiv_api_cny: v_equiv,
                    tokens: v_tok,
                    roi_ratio,
                    current_balance_cny,
                    ledger_events: events,
                });
            }
        }

        let total_actual_cny = fixed_subscription_cny + balance_spend_cny;
        for entry in &mut entries {
            entry.share_percent = if total_actual_cny > 0.0 {
                (entry.actual_cny / total_actual_cny) * 100.0
            } else {
                0.0
            };
        }
        entries.sort_by(|a, b| {
            b.actual_cny
                .partial_cmp(&a.actual_cny)
                .unwrap_or(Ordering::Equal)
                .then_with(|| a.vendor_id.cmp(&b.vendor_id))
        });

        let net_saved_cny = (equiv_api_cny - total_actual_cny).max(0.0);
        let roi_ratio = (total_actual_cny > 0.0).then_some(equiv_api_cny / total_actual_cny);
        let blended_per_1m_cny =
            (total_tokens > 0).then_some(total_actual_cny / (total_tokens as f64 / 1_000_000.0));
        let api_per_1m_cny =
            (total_tokens > 0).then_some(equiv_api_cny / (total_tokens as f64 / 1_000_000.0));
        let cache_denom = total_input
            .saturating_add(total_cache_read)
            .saturating_add(total_cache_creation);
        let cache_hit_rate =
            (cache_denom > 0).then_some(total_cache_read as f64 / cache_denom as f64);
        let daily_spend_cny =
            (*days_elapsed > 0).then_some(total_actual_cny / (*days_elapsed as f64));
        let projected_month_cny = if *is_current_month {
            fixed_subscription_cny
                + (balance_spend_cny / (*days_elapsed).max(1) as f64) * (*total_days as f64)
        } else {
            total_actual_cny
        };

        monthly_summaries.push(MonthlySummary {
            month: month.clone(),
            days_elapsed: *days_elapsed,
            total_days: *total_days,
            is_current_month: *is_current_month,
            total_actual_cny,
            fixed_subscription_cny,
            balance_spend_cny,
            equiv_api_cny,
            net_saved_cny,
            roi_ratio,
            blended_per_1m_cny,
            api_per_1m_cny,
            cache_savings_cny,
            cache_hit_rate,
            total_tokens,
            daily_spend_cny,
            projected_month_cny,
            fx_usd_cny: fx,
            entries,
        });
    }

    Ok(MonthlyBillReport {
        fx_usd_cny: fx,
        months: monthly_summaries,
    })
}

fn canonical_balance_vendor_id(provider_id: &str, coding_plans: &CodingPlanCatalogFile) -> String {
    if let Some(vendor) = coding_plans.vendor_for_provider(provider_id) {
        if vendor.billing_kind == CodingPlanBillingKind::Balance {
            return vendor.id.clone();
        }
    }
    if let Some(vendor) = coding_plans.vendor(provider_id) {
        if vendor.billing_kind == CodingPlanBillingKind::Balance {
            return vendor.id.clone();
        }
    }
    provider_id.trim().to_owned()
}
