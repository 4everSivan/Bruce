#![deny(unsafe_code)]

mod catalog;
mod model_name;
#[cfg(test)]
mod tests;

pub use catalog::{
    builtin_catalog, builtin_catalog_file, builtin_updated_at, catalog, compare_updated_at,
    is_valid_updated_at, CatalogFile, CatalogModel, CatalogValidationError,
};

use crate::TokenBucket;
use model_name::{
    collapse_separators, is_pricing_modifier_group, is_pricing_tier_or_version_token,
    pricing_version_neutral, starts_with_param_size,
};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// 峰谷价中的峰值档 (TD-002): 窗口按 UTC 分钟表示, `[start, end)` 且允许跨零点。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PeakPricing {
    pub input: f64,
    pub output: f64,
    #[serde(default)]
    pub cache_read: Option<f64>,
    pub start_minute_utc: u32,
    pub end_minute_utc: u32,
}

/// 长上下文分档 (TD-002): 单请求 input 超过 `threshold` 时套用该档费率。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct LongContextPricing {
    pub threshold: u64,
    pub input: f64,
    pub output: f64,
    #[serde(default)]
    pub cache_read: Option<f64>,
}

/// Pricing rates for a model per million tokens.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ModelPricing {
    pub input_price_per_million: f64,
    pub output_price_per_million: f64,
    #[serde(default)]
    pub cache_read_price_per_million: Option<f64>,
    #[serde(default = "default_usd")]
    pub currency: String,
    #[serde(default)]
    pub note: Option<String>,
    /// 5 分钟 TTL 缓存写入相对输入单价的倍率 (C107); 缺省 1.0 (按输入单价计)。
    #[serde(default)]
    pub cache_write_multiplier: Option<f64>,
    /// 1 小时 TTL 缓存写入相对输入单价的倍率 (C107); 缺省沿用 5 分钟倍率。
    #[serde(default)]
    pub cache_write_1h_multiplier: Option<f64>,
    /// 峰值档 (TD-002); 基础单价保持非峰值档。
    #[serde(default)]
    pub peak: Option<PeakPricing>,
    /// 长上下文档 (TD-002); 基础单价保持 ≤ threshold 档。
    #[serde(default)]
    pub long_context: Option<LongContextPricing>,
}

fn default_usd() -> String {
    "USD".to_string()
}

/// User override configuration for model pricing.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase")]
pub struct ModelPricingOverride {
    #[serde(default)]
    pub input_price_per_million: Option<f64>,
    #[serde(default)]
    pub output_price_per_million: Option<f64>,
    #[serde(default)]
    pub cache_read_price_per_million: Option<f64>,
    #[serde(default)]
    pub currency: Option<String>,
    #[serde(default)]
    pub note: Option<String>,
}

/// C342: 分档判定所需的只读规则（Copy 零分配），供 PricingTable 预索引与构建器缓存复用。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct TierRule {
    peak_window: Option<(u32, u32)>,
    long_threshold: Option<u64>,
}

impl TierRule {
    fn from_pricing(pricing: &ModelPricing) -> Option<Self> {
        let peak_window = pricing
            .peak
            .as_ref()
            .map(|p| (p.start_minute_utc, p.end_minute_utc));
        let long_threshold = pricing.long_context.as_ref().map(|l| l.threshold);
        (peak_window.is_some() || long_threshold.is_some()).then_some(Self {
            peak_window,
            long_threshold,
        })
    }

    pub(crate) fn classify(self, timestamp_millis: i64, input_tokens: u64) -> Option<&'static str> {
        let peak = self.peak_window.is_some_and(|(start, end)| {
            let minute = ((timestamp_millis.rem_euclid(86_400_000)) / 60_000) as u32;
            if start <= end {
                minute >= start && minute < end
            } else {
                minute >= start || minute < end
            }
        });
        let long = self
            .long_threshold
            .is_some_and(|threshold| input_tokens > threshold);
        match (peak, long) {
            (true, true) => Some("peak_long"),
            (true, false) => Some("peak"),
            (false, true) => Some("long"),
            (false, false) => None,
        }
    }
}

#[derive(Debug, Clone)]
pub(crate) struct TierRuleIndex {
    entries: Vec<TieredRuleEntry>,
}

impl TierRuleIndex {
    pub(crate) fn resolve(&self, raw_model_name: &str) -> Option<TierRule> {
        resolve_tier_rule_in(&self.entries, raw_model_name)
    }
}

#[derive(Debug, Clone)]
struct TieredRuleEntry {
    key: String,
    neutral_target: String,
    neutral_prefix: String,
    rule: TierRule,
}

#[derive(Debug, Clone)]
pub struct PricingTable {
    builtin: HashMap<String, ModelPricing>,
    overrides: HashMap<String, ModelPricingOverride>,
    /// C342: 构建期预索引的分档条目，消除每次 rate_class 重复归一化与 format! 分配。
    tiered_rules: Vec<TieredRuleEntry>,
}

impl Default for PricingTable {
    fn default() -> Self {
        Self::new(HashMap::new())
    }
}

impl PricingTable {
    pub fn new(overrides: HashMap<String, ModelPricingOverride>) -> Self {
        Self::with_catalog(builtin_catalog(), overrides)
    }

    pub fn with_catalog(
        models: &[CatalogModel],
        overrides: HashMap<String, ModelPricingOverride>,
    ) -> Self {
        let builtin: HashMap<String, ModelPricing> = models
            .iter()
            .map(|entry| {
                (
                    entry.model.to_lowercase(),
                    ModelPricing {
                        input_price_per_million: entry.input,
                        output_price_per_million: entry.output,
                        cache_read_price_per_million: entry.cache_read,
                        currency: default_usd(),
                        note: Some(entry.note.clone()),
                        cache_write_multiplier: entry
                            .cache_write
                            .map(|(five_minutes, _)| five_minutes),
                        cache_write_1h_multiplier: entry.cache_write.map(|(_, one_hour)| one_hour),
                        peak: entry.peak.clone(),
                        long_context: entry.long_context.clone(),
                    },
                )
            })
            .collect();
        let tiered_rules = builtin
            .iter()
            .filter_map(|(key, pricing)| {
                let rule = TierRule::from_pricing(pricing)?;
                let normalized_key = Self::normalize_model_name(key);
                if normalized_key.is_empty() {
                    return None;
                }
                let neutral_target = pricing_version_neutral(&normalized_key);
                let neutral_prefix = format!("{neutral_target}-");
                Some(TieredRuleEntry {
                    key: key.clone(),
                    neutral_target,
                    neutral_prefix,
                    rule,
                })
            })
            .collect();
        Self {
            builtin,
            overrides,
            tiered_rules,
        }
    }

    /// C260: 生效价卡的稳定指纹 (模型键与覆盖项按字典序归一化)。
    ///
    /// 请求日志每轮重放近 30 天明细; 只有指纹变化时历史行才需要用新价重算。
    /// 内置基线与用户覆盖都属于生效口径, 因此两者一并纳入。
    pub fn fingerprint(&self) -> u64 {
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        let mut builtin: Vec<_> = self.builtin.iter().collect();
        builtin.sort_by_key(|(key, _)| key.as_str());
        for (key, pricing) in builtin {
            Self::fnv1a(&mut hash, key.as_bytes());
            if let Ok(bytes) = serde_json::to_vec(pricing) {
                Self::fnv1a(&mut hash, &bytes);
            }
        }
        let mut overrides: Vec<_> = self.overrides.iter().collect();
        overrides.sort_by_key(|(key, _)| key.as_str());
        for (key, value) in overrides {
            Self::fnv1a(&mut hash, key.as_bytes());
            if let Ok(bytes) = serde_json::to_vec(value) {
                Self::fnv1a(&mut hash, &bytes);
            }
        }
        hash
    }

    /// FNV-1a 64-bit: 进程间稳定, 无需额外哈希依赖。
    fn fnv1a(hash: &mut u64, bytes: &[u8]) {
        for byte in bytes {
            *hash ^= u64::from(*byte);
            *hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
    }

    /// C339: 仅覆盖分档分类决定因素（模型键、阈值、UTC 分钟窗、档位存在性，不含单价与覆盖项）的
    /// 独立子指纹。供本机扫描快照与 SQLite 聚合缓存感知远程动态分档变化并在变化时自然重建。
    pub fn tier_fingerprint(&self) -> u64 {
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        Self::fnv1a(&mut hash, b"tier-v1");
        let mut tiered: Vec<_> = self
            .builtin
            .iter()
            .filter(|(_, pricing)| pricing.peak.is_some() || pricing.long_context.is_some())
            .collect();
        tiered.sort_by_key(|(key, _)| key.as_str());
        for (key, pricing) in tiered {
            Self::fnv1a(&mut hash, &(key.len() as u64).to_le_bytes());
            Self::fnv1a(&mut hash, key.as_bytes());
            match &pricing.peak {
                Some(peak) => {
                    Self::fnv1a(&mut hash, &[1]);
                    Self::fnv1a(&mut hash, &peak.start_minute_utc.to_le_bytes());
                    Self::fnv1a(&mut hash, &peak.end_minute_utc.to_le_bytes());
                }
                None => Self::fnv1a(&mut hash, &[0]),
            }
            match &pricing.long_context {
                Some(long) => {
                    Self::fnv1a(&mut hash, &[1]);
                    Self::fnv1a(&mut hash, &long.threshold.to_le_bytes());
                }
                None => Self::fnv1a(&mut hash, &[0]),
            }
        }
        hash
    }

    /// Resolves model pricing by checking overrides first, then built-in baselines.
    pub fn resolve(&self, raw_model_name: &str) -> Option<ModelPricing> {
        self.resolve_with_key(raw_model_name)
            .map(|(_, pricing)| pricing)
    }

    /// Like [`Self::resolve`], also returning the matched catalog key: the
    /// built-in row when one matched (an override only adjusts its prices),
    /// otherwise the override row (C249: request-log `pricing_model`).
    pub fn resolve_with_key(&self, raw_model_name: &str) -> Option<(String, ModelPricing)> {
        let normalized = Self::normalize_model_name(raw_model_name);

        // 1. Direct or normalized match in overrides
        let matched_override = self
            .overrides
            .get_key_value(raw_model_name)
            .or_else(|| self.overrides.get_key_value(&normalized))
            .or_else(|| Self::best_prefix_match(&self.overrides, &normalized));

        // 2. Direct or normalized match in builtin
        let matched_builtin = self
            .builtin
            .get_key_value(&normalized)
            .or_else(|| self.builtin.get_key_value(raw_model_name))
            .or_else(|| Self::best_prefix_match(&self.builtin, &normalized));

        let key = matched_builtin
            .map(|(key, _)| key)
            .or(matched_override.map(|(key, _)| key))
            .cloned();
        let pricing = match (
            matched_builtin.map(|(_, value)| value),
            matched_override.map(|(_, value)| value),
        ) {
            (Some(builtin), Some(over)) => Some(ModelPricing {
                input_price_per_million: over
                    .input_price_per_million
                    .unwrap_or(builtin.input_price_per_million),
                output_price_per_million: over
                    .output_price_per_million
                    .unwrap_or(builtin.output_price_per_million),
                cache_read_price_per_million: over
                    .cache_read_price_per_million
                    .or(builtin.cache_read_price_per_million),
                currency: over
                    .currency
                    .clone()
                    .unwrap_or_else(|| builtin.currency.clone()),
                note: over.note.clone().or_else(|| builtin.note.clone()),
                cache_write_multiplier: builtin.cache_write_multiplier,
                cache_write_1h_multiplier: builtin.cache_write_1h_multiplier,
                peak: builtin.peak.clone(),
                long_context: builtin.long_context.clone(),
            }),
            (Some(builtin), None) => Some(builtin.clone()),
            (None, Some(over)) => {
                if let (Some(input), Some(output)) =
                    (over.input_price_per_million, over.output_price_per_million)
                {
                    Some(ModelPricing {
                        input_price_per_million: input,
                        output_price_per_million: output,
                        cache_read_price_per_million: over.cache_read_price_per_million,
                        currency: over.currency.clone().unwrap_or_else(default_usd),
                        note: over.note.clone(),
                        cache_write_multiplier: None,
                        cache_write_1h_multiplier: None,
                        peak: None,
                        long_context: None,
                    })
                } else {
                    None
                }
            }
            (None, None) => None,
        };
        Some((key?, pricing?))
    }

    /// Normalizes model identifier for pricing resolution (C289):
    /// lowercases, strips `[...]` and modifier-only trailing `(...)`, strips `/` & known cloud
    /// dot prefixes, strips `@...` and non-param `:<tag>`, and normalizes spaces/`_` to `-`.
    pub fn normalize_model_name(name: &str) -> String {
        let mut s = name.trim().to_lowercase();
        if let Some(pos) = s.find('[') {
            s.truncate(pos);
            s = s.trim().to_string();
        }
        while s.ends_with(')') {
            let Some(open) = s.rfind('(') else { break };
            let inner = s[open + 1..s.len() - 1].trim();
            if !is_pricing_modifier_group(inner) {
                break;
            }
            s = s[..open].trim().to_string();
        }
        if let Some(pos) = s.rfind('/') {
            s = s[pos + 1..].trim().to_string();
        }
        const CLOUD_DOT_PREFIXES: &[&str] = &[
            "global.anthropic.",
            "apac.anthropic.",
            "us.anthropic.",
            "eu.anthropic.",
            "us.deepseek.",
            "us.amazon.",
            "eu.amazon.",
            "us.meta.",
            "eu.meta.",
            "anthropic.",
            "mistral.",
            "amazon.",
            "meta.",
        ];
        for prefix in CLOUD_DOT_PREFIXES {
            if let Some(rest) = s.strip_prefix(prefix) {
                let trimmed = rest.trim();
                if !trimmed.is_empty() {
                    s = trimmed.to_string();
                    break;
                }
            }
        }
        if let Some(pos) = s.find('@') {
            let base = s[..pos].trim();
            if !base.is_empty() {
                s = base.to_string();
            }
        }
        if let Some(pos) = s.find(':') {
            let base = s[..pos].trim();
            let tag = s[pos + 1..].trim();
            if !base.is_empty() && !starts_with_param_size(tag) {
                s = base.to_string();
            }
        }
        if !s.contains('(') && !s.contains(':') {
            s = collapse_separators(&s);
        }
        s.trim().to_string()
    }

    /// 前缀匹配多候选时的确定性选择 (C070 / C289): 优先「目录键是模型名前缀」的候选并取最长
    /// (最具体的基础型号); 按版本点/横杠等价形式比对; 同长按键名字典序。
    fn best_prefix_match<'a, V>(
        map: &'a HashMap<String, V>,
        normalized: &str,
    ) -> Option<(&'a String, &'a V)> {
        Self::best_prefix_match_where(map, normalized, |_| true)
    }

    /// 与 [`Self::best_prefix_match`] 相同的确定性排序，但只考虑 `predicate` 通过的条目
    /// (C253: 分档规则只在声明了 peak / long_context 的行里找最长前缀命中)。
    fn best_prefix_match_where<'a, V>(
        map: &'a HashMap<String, V>,
        normalized: &str,
        predicate: impl Fn(&V) -> bool,
    ) -> Option<(&'a String, &'a V)> {
        let nm = pricing_version_neutral(normalized);
        map.iter()
            .filter(|(key, value)| predicate(value) && Self::model_matches(normalized, key))
            .map(|(key, value)| {
                let target = pricing_version_neutral(&Self::normalize_model_name(key));
                let exact = nm == target;
                let base_of_model = exact || nm.starts_with(&format!("{target}-"));
                let length_rank = if base_of_model {
                    target.len() as i64
                } else {
                    -(target.len() as i64)
                };
                (
                    (
                        exact,
                        base_of_model,
                        length_rank,
                        std::cmp::Reverse(key.clone()),
                    ),
                    (key, value),
                )
            })
            .max_by(|left, right| left.0.cmp(&right.0))
            .map(|(_, entry)| entry)
    }

    /// C342: 导出不可变分档规则索引快照，供 `UsageContributionBuilder` 在构造期绑定活动价卡。
    pub(crate) fn tier_index(&self) -> TierRuleIndex {
        TierRuleIndex {
            entries: self.tiered_rules.clone(),
        }
    }

    /// C342: 使用预索引表解析模型的分档规则，避免每样本重复归一化与 `format!` 堆分配。
    pub(crate) fn resolve_tier_rule(&self, raw_model_name: &str) -> Option<TierRule> {
        resolve_tier_rule_in(&self.tiered_rules, raw_model_name)
    }

    /// TD-002 / C253: 用本实例的价卡（含 `context.pricingCatalog` 热更新）分类样本。
    /// 静态 `OnceLock` 版本无法看到远端同步的分档规则，且 `.find()` 首次命中会违背
    /// `best_prefix_match` 的最长前缀优先规则。
    pub fn rate_class(
        &self,
        raw_model_name: &str,
        timestamp_millis: i64,
        input_tokens: u64,
    ) -> Option<&'static str> {
        self.resolve_tier_rule(raw_model_name)?
            .classify(timestamp_millis, input_tokens)
    }

    fn model_matches(model: &str, target: &str) -> bool {
        let t = Self::normalize_model_name(target);
        // C253: 归一化后为空的模型名不得命中任意键 (`""` / `"openai/"` / `"[fast]"`)。
        if model.is_empty() || t.is_empty() {
            return false;
        }
        let nm = pricing_version_neutral(model);
        let nt = pricing_version_neutral(&t);
        if nm == nt {
            return true;
        }
        // C289: 严格连字符边界前缀匹配, 且尾段不得含跨定位档位/子版本词
        // (避免 `deepseek-v4.1-flash-lite` 误套 `deepseek-v4.1-flash` 单价,
        // 或未来 `claude-opus-5-7` 误套 `claude-opus-5` 单价)。
        if let Some(tail) = nm.strip_prefix(&format!("{nt}-")) {
            return !tail.is_empty() && !tail.split('-').any(is_pricing_tier_or_version_token);
        }
        false
    }

    /// Calculates token cost in USD for a given bucket and pricing rule.
    ///
    /// TD-002: 桶内的 `rate_splits` 是总量的子集; 先把份额从基础桶扣除, 再按各类别
    /// 费率计费, 避免重复计价。无分档价卡的模型 `rate_splits` 为空, 行为与旧版一致。
    pub fn calculate_cost(&self, bucket: &TokenBucket, pricing: &ModelPricing) -> f64 {
        let five_minute_multiplier = pricing.cache_write_multiplier.unwrap_or(1.0);
        let one_hour_multiplier = pricing
            .cache_write_1h_multiplier
            .unwrap_or(five_minute_multiplier);
        let mut base = Counts::from_bucket(bucket);
        for tally in bucket.rate_splits.values() {
            base.subtract(tally);
        }
        let mut total = cost_for_counts(
            &base,
            rate_card(pricing, None),
            five_minute_multiplier,
            one_hour_multiplier,
        );
        for (class, tally) in &bucket.rate_splits {
            total += cost_for_counts(
                &Counts::from_tally(tally),
                rate_card(pricing, Some(class)),
                five_minute_multiplier,
                one_hour_multiplier,
            );
        }
        total
    }

    /// 缓存读取相对按输入单价计费节省的 USD (C070):
    /// cacheRead × (输入单价 − 缓存读取单价); 缓存读取单价缺省时与 `calculate_cost` 同取输入 10%。
    pub fn calculate_cache_savings(&self, bucket: &TokenBucket, pricing: &ModelPricing) -> f64 {
        let mut base = Counts::from_bucket(bucket);
        for tally in bucket.rate_splits.values() {
            base.subtract(tally);
        }
        let mut total = savings_for_counts(&base, rate_card(pricing, None));
        for (class, tally) in &bucket.rate_splits {
            total +=
                savings_for_counts(&Counts::from_tally(tally), rate_card(pricing, Some(class)));
        }
        total
    }
}

/// TD-002: 单条计价类别 (峰/长上下文) 的费率视图。
#[derive(Clone, Copy)]
struct RateCard {
    input: f64,
    output: f64,
    cache_read: Option<f64>,
}

fn rate_card(pricing: &ModelPricing, class: Option<&str>) -> RateCard {
    let base = RateCard {
        input: pricing.input_price_per_million,
        output: pricing.output_price_per_million,
        cache_read: pricing.cache_read_price_per_million,
    };
    match class {
        Some("peak") => pricing
            .peak
            .as_ref()
            .map(|tier| RateCard {
                input: tier.input,
                output: tier.output,
                cache_read: tier.cache_read,
            })
            .unwrap_or(base),
        Some("long") => pricing
            .long_context
            .as_ref()
            .map(|tier| RateCard {
                input: tier.input,
                output: tier.output,
                cache_read: tier.cache_read,
            })
            .unwrap_or(base),
        Some("peak_long") => match (pricing.peak.as_ref(), pricing.long_context.as_ref()) {
            (Some(peak), Some(long)) => {
                // C339: 先按各档 10% 缺省展开 cache_read（显式 0.0 保留），再逐项取高。
                let peak_cache = peak.cache_read.unwrap_or(peak.input * 0.1);
                let long_cache = long.cache_read.unwrap_or(long.input * 0.1);
                RateCard {
                    input: peak.input.max(long.input),
                    output: peak.output.max(long.output),
                    cache_read: Some(peak_cache.max(long_cache)),
                }
            }
            (Some(peak), None) => RateCard {
                input: peak.input,
                output: peak.output,
                cache_read: peak.cache_read,
            },
            (None, Some(long)) => RateCard {
                input: long.input,
                output: long.output,
                cache_read: long.cache_read,
            },
            (None, None) => base,
        },
        _ => base,
    }
}

#[derive(Clone, Copy, Default)]
struct Counts {
    input: u64,
    output: u64,
    cache_read: u64,
    cache_creation: u64,
    cache_creation_1h: u64,
}

impl Counts {
    fn from_bucket(bucket: &TokenBucket) -> Self {
        Self {
            input: bucket.input,
            output: bucket.output,
            cache_read: bucket.cache_read,
            cache_creation: bucket.cache_creation,
            cache_creation_1h: bucket.cache_creation_1h,
        }
    }

    fn from_tally(tally: &crate::TokenTally) -> Self {
        Self {
            input: tally.input,
            output: tally.output,
            cache_read: tally.cache_read,
            cache_creation: tally.cache_creation,
            cache_creation_1h: tally.cache_creation_1h,
        }
    }

    fn subtract(&mut self, tally: &crate::TokenTally) {
        self.input = self.input.saturating_sub(tally.input);
        self.output = self.output.saturating_sub(tally.output);
        self.cache_read = self.cache_read.saturating_sub(tally.cache_read);
        self.cache_creation = self.cache_creation.saturating_sub(tally.cache_creation);
        self.cache_creation_1h = self
            .cache_creation_1h
            .saturating_sub(tally.cache_creation_1h);
    }
}

fn cost_for_counts(
    counts: &Counts,
    rates: RateCard,
    five_minute_multiplier: f64,
    one_hour_multiplier: f64,
) -> f64 {
    let input_cost = (counts.input as f64) * rates.input / 1_000_000.0;
    let output_cost = (counts.output as f64) * rates.output / 1_000_000.0;
    let cache_rate = rates.cache_read.unwrap_or(rates.input * 0.1);
    let cache_read_cost = (counts.cache_read as f64) * cache_rate / 1_000_000.0;
    // C107: 缓存写入按 TTL 拆分计价; 倍率缺省 1.0 (非 Anthropic 模型沿用输入单价)。
    let one_hour = counts.cache_creation_1h.min(counts.cache_creation);
    let five_minutes = counts.cache_creation - one_hour;
    let cache_creation_cost = ((five_minutes as f64) * five_minute_multiplier
        + (one_hour as f64) * one_hour_multiplier)
        * rates.input
        / 1_000_000.0;
    input_cost + output_cost + cache_read_cost + cache_creation_cost
}

fn savings_for_counts(counts: &Counts, rates: RateCard) -> f64 {
    let cache_rate = rates.cache_read.unwrap_or(rates.input * 0.1);
    let saved_rate = (rates.input - cache_rate).max(0.0);
    (counts.cache_read as f64) * saved_rate / 1_000_000.0
}

fn resolve_tier_rule_in(entries: &[TieredRuleEntry], raw_model_name: &str) -> Option<TierRule> {
    if entries.is_empty() {
        return None;
    }
    let normalized = PricingTable::normalize_model_name(raw_model_name);
    if normalized.is_empty() {
        return None;
    }
    let nm = pricing_version_neutral(&normalized);
    type TierRank<'a> = (bool, usize, std::cmp::Reverse<&'a str>);
    let mut best: Option<(TierRank<'_>, TierRule)> = None;
    for entry in entries {
        let exact = nm == entry.neutral_target;
        let matched = exact
            || nm.strip_prefix(&entry.neutral_prefix).is_some_and(|tail| {
                !tail.is_empty() && !tail.split('-').any(is_pricing_tier_or_version_token)
            });
        if !matched {
            continue;
        }
        let rank = (
            exact,
            entry.neutral_target.len(),
            std::cmp::Reverse(entry.key.as_str()),
        );
        if best.as_ref().is_none_or(|(best_rank, _)| rank > *best_rank) {
            best = Some((rank, entry.rule));
        }
    }
    best.map(|(_, rule)| rule)
}

pub(crate) fn builtin_tier_index() -> TierRuleIndex {
    static TABLE: std::sync::OnceLock<PricingTable> = std::sync::OnceLock::new();
    TABLE.get_or_init(PricingTable::default).tier_index()
}
