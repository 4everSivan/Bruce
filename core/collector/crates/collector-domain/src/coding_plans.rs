#![deny(unsafe_code)]

//! 供应商 Coding Plan 目录契约、声明式归因匹配器与档位自动识别 (T56, design/18 R1/R2)。
//!
//! 唯一事实源为仓库顶层 `config/coding-plans.json`，与 `config/pricing-catalog.json` 正交：
//! 不修改 `CatalogModel` 字段，而是由本目录反向声明 `modelMatching`、`planAliases`、
//! `brandColor` 与 `fxRates`，使新增供应商无需改写业务硬编码分支。

use crate::pricing::{
    builtin_catalog, compare_updated_at, is_valid_updated_at, CatalogModel, PricingTable,
};
use serde::{Deserialize, Serialize};
use std::cmp::{Ordering, Reverse};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fmt;
use std::sync::OnceLock;

/// Claude 价格来源合规红线 (R1.6): 禁止出现官方域名。
const FORBIDDEN_CLAUDE_DOMAINS: [&str; 3] = ["anthropic.com", "claude.ai", "claude.com"];

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "lowercase")]
pub enum CodingPlanRegion {
    Domestic,
    Overseas,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Hash)]
pub enum CodingPlanCurrency {
    #[serde(rename = "CNY")]
    Cny,
    #[serde(rename = "USD")]
    Usd,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "lowercase")]
pub enum CodingPlanBillingKind {
    Subscription,
    Balance,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CodingPlanBrandColor {
    pub light: String,
    pub dark: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CodingPlanModelMatching {
    #[serde(default)]
    pub vendors: Vec<String>,
    #[serde(default)]
    pub model_prefixes: Vec<String>,
    #[serde(default)]
    pub agent_ids: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CodingPlanTier {
    pub id: String,
    pub name: String,
    pub monthly: f64,
    pub annual_monthly: f64,
    #[serde(default)]
    pub note: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct CodingPlanFxRates {
    #[serde(rename = "USD_CNY")]
    pub usd_cny: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CodingPlanVendor {
    pub id: String,
    pub display_name: String,
    pub region: CodingPlanRegion,
    pub currency: CodingPlanCurrency,
    pub billing_kind: CodingPlanBillingKind,
    #[serde(default)]
    pub integrated_provider_id: Option<String>,
    #[serde(default)]
    pub alias_provider_ids: Vec<String>,
    pub brand_icon_id: String,
    pub brand_color: CodingPlanBrandColor,
    #[serde(default)]
    pub model_matching: CodingPlanModelMatching,
    #[serde(default)]
    pub plan_aliases: BTreeMap<String, Vec<String>>,
    #[serde(default)]
    pub quota_rule: String,
    #[serde(default)]
    pub price_source: String,
    #[serde(default)]
    pub tiers: Vec<CodingPlanTier>,
}

impl CodingPlanVendor {
    /// 聚合路由型厂商 (如 `opencodeGo`): 不绑定专属模型厂商/前缀，靠 `agentIds` 归属。
    pub fn is_aggregator(&self) -> bool {
        self.model_matching.vendors.is_empty() && self.model_matching.model_prefixes.is_empty()
    }

    /// 检查给定 `provider_id`（主接入 ID 或别称如 `grokBot`）是否隶属本厂商。
    pub fn matches_provider_id(&self, provider_id: &str) -> bool {
        let needle = provider_id.trim();
        if needle.is_empty() {
            return false;
        }
        if self
            .integrated_provider_id
            .as_deref()
            .is_some_and(|id| id.eq_ignore_ascii_case(needle))
        {
            return true;
        }
        self.alias_provider_ids
            .iter()
            .any(|id| id.eq_ignore_ascii_case(needle))
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CodingPlanCatalogFile {
    #[serde(rename = "$comment", default, skip_serializing_if = "Option::is_none")]
    pub comment: Option<String>,
    #[serde(default)]
    pub schema_version: u32,
    #[serde(default)]
    pub updated_at: String,
    pub fx_rates: CodingPlanFxRates,
    pub vendors: Vec<CodingPlanVendor>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CodingPlanValidationError {
    Json(String),
    UnsupportedSchemaVersion(u32),
    InvalidUpdatedAt(String),
    InvalidFxRate(String),
    InvalidVendorCount,
    DuplicateVendor(String),
    InvalidVendor(String),
    ForbiddenSourceDomain(String),
}

impl fmt::Display for CodingPlanValidationError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(msg) => write!(f, "JSON 格式无效: {msg}"),
            Self::UnsupportedSchemaVersion(v) => {
                write!(f, "不支持的 schemaVersion: {v} (期望 1)")
            }
            Self::InvalidUpdatedAt(s) => write!(f, "updatedAt 格式无效: {s}"),
            Self::InvalidFxRate(msg) => write!(f, "参考汇率 fxRates 无效: {msg}"),
            Self::InvalidVendorCount => write!(f, "供应商列表为空或超出上限 (上限 200)"),
            Self::DuplicateVendor(id) => write!(f, "存在重复供应商 ID: {id}"),
            Self::InvalidVendor(msg) => write!(f, "供应商定义无效: {msg}"),
            Self::ForbiddenSourceDomain(domain) => {
                write!(f, "违反价格来源合规红线，禁止包含域名: {domain}")
            }
        }
    }
}

impl std::error::Error for CodingPlanValidationError {}

fn is_valid_hex_color(s: &str) -> bool {
    let bytes = s.as_bytes();
    bytes.len() == 7 && bytes[0] == b'#' && bytes[1..].iter().all(u8::is_ascii_hexdigit)
}

fn find_forbidden_domain_in_value(value: &serde_json::Value) -> Option<&'static str> {
    match value {
        serde_json::Value::String(text) => find_forbidden_domain(text),
        serde_json::Value::Array(items) => items.iter().find_map(find_forbidden_domain_in_value),
        serde_json::Value::Object(map) => map.iter().find_map(|(key, val)| {
            find_forbidden_domain(key).or_else(|| find_forbidden_domain_in_value(val))
        }),
        _ => None,
    }
}

fn find_forbidden_domain(text: &str) -> Option<&'static str> {
    let lower = text.to_ascii_lowercase();
    FORBIDDEN_CLAUDE_DOMAINS
        .iter()
        .copied()
        .find(|domain| lower.contains(domain))
}

impl CodingPlanCatalogFile {
    pub fn parse_and_validate(bytes: &[u8]) -> Result<Self, CodingPlanValidationError> {
        let raw_str = std::str::from_utf8(bytes)
            .map_err(|e| CodingPlanValidationError::Json(e.to_string()))?;
        if let Some(domain) = find_forbidden_domain(raw_str) {
            return Err(CodingPlanValidationError::ForbiddenSourceDomain(
                domain.to_owned(),
            ));
        }
        let file: CodingPlanCatalogFile = serde_json::from_str(raw_str)
            .map_err(|e| CodingPlanValidationError::Json(e.to_string()))?;
        file.validate()?;
        Ok(file)
    }

    /// C343: 直接从 `serde_json::Value` 校验并反序列化（避免二次序列化），
    /// 先递归扫描所有对象键与字符串值，确保任意字段（含 `displayName`）置禁域仍优先报 `ForbiddenSourceDomain`。
    pub fn from_value_and_validate(
        value: serde_json::Value,
    ) -> Result<Self, CodingPlanValidationError> {
        if let Some(domain) = find_forbidden_domain_in_value(&value) {
            return Err(CodingPlanValidationError::ForbiddenSourceDomain(
                domain.to_owned(),
            ));
        }
        let file: CodingPlanCatalogFile = serde_json::from_value(value)
            .map_err(|e| CodingPlanValidationError::Json(e.to_string()))?;
        file.validate()?;
        Ok(file)
    }

    pub fn validate(&self) -> Result<(), CodingPlanValidationError> {
        if self.schema_version != 1 {
            return Err(CodingPlanValidationError::UnsupportedSchemaVersion(
                self.schema_version,
            ));
        }
        if !is_valid_updated_at(&self.updated_at) {
            return Err(CodingPlanValidationError::InvalidUpdatedAt(
                self.updated_at.clone(),
            ));
        }
        if !self.fx_rates.usd_cny.is_finite() || self.fx_rates.usd_cny <= 0.0 {
            return Err(CodingPlanValidationError::InvalidFxRate(format!(
                "USD_CNY 必须为有限正数，实际为 {}",
                self.fx_rates.usd_cny
            )));
        }
        if self.vendors.is_empty() || self.vendors.len() > 200 {
            return Err(CodingPlanValidationError::InvalidVendorCount);
        }
        if let Some(comment) = &self.comment {
            if let Some(domain) = find_forbidden_domain(comment) {
                return Err(CodingPlanValidationError::ForbiddenSourceDomain(
                    domain.to_owned(),
                ));
            }
        }

        let mut seen_vendors = HashSet::with_capacity(self.vendors.len());
        for (idx, vendor) in self.vendors.iter().enumerate() {
            let vendor_id = vendor.id.trim();
            if vendor_id.is_empty() {
                return Err(CodingPlanValidationError::InvalidVendor(format!(
                    "第 {idx} 条 vendor.id 为空"
                )));
            }
            if !seen_vendors.insert(vendor_id.to_ascii_lowercase()) {
                return Err(CodingPlanValidationError::DuplicateVendor(
                    vendor.id.clone(),
                ));
            }
            if vendor.display_name.trim().is_empty() {
                return Err(CodingPlanValidationError::InvalidVendor(format!(
                    "供应商 {vendor_id} displayName 为空"
                )));
            }
            if vendor.brand_icon_id.trim().is_empty() {
                return Err(CodingPlanValidationError::InvalidVendor(format!(
                    "供应商 {vendor_id} brandIconId 为空"
                )));
            }
            if !is_valid_hex_color(&vendor.brand_color.light)
                || !is_valid_hex_color(&vendor.brand_color.dark)
            {
                return Err(CodingPlanValidationError::InvalidVendor(format!(
                    "供应商 {vendor_id} brandColor 非法 (须为 #RRGGBB)"
                )));
            }
            if let Some(provider_id) = &vendor.integrated_provider_id {
                if provider_id.trim().is_empty() {
                    return Err(CodingPlanValidationError::InvalidVendor(format!(
                        "供应商 {vendor_id} integratedProviderId 不能为空白字符串"
                    )));
                }
            }
            for text in [&vendor.quota_rule, &vendor.price_source] {
                if let Some(domain) = find_forbidden_domain(text) {
                    return Err(CodingPlanValidationError::ForbiddenSourceDomain(
                        domain.to_owned(),
                    ));
                }
            }
            if vendor.billing_kind == CodingPlanBillingKind::Subscription && vendor.tiers.is_empty()
            {
                return Err(CodingPlanValidationError::InvalidVendor(format!(
                    "订阅型供应商 {vendor_id} 必须声明至少 1 个 tier"
                )));
            }

            let mut seen_tiers = HashSet::with_capacity(vendor.tiers.len());
            for (tier_idx, tier) in vendor.tiers.iter().enumerate() {
                let tier_id = tier.id.trim();
                if tier_id.is_empty() {
                    return Err(CodingPlanValidationError::InvalidVendor(format!(
                        "供应商 {vendor_id} 第 {tier_idx} 条 tier.id 为空"
                    )));
                }
                if tier.name.trim().is_empty() {
                    return Err(CodingPlanValidationError::InvalidVendor(format!(
                        "供应商 {vendor_id} 档位 {tier_id} name 为空"
                    )));
                }
                if !seen_tiers.insert(tier_id.to_ascii_lowercase()) {
                    return Err(CodingPlanValidationError::InvalidVendor(format!(
                        "供应商 {vendor_id} 存在重复 tier.id: {}",
                        tier.id
                    )));
                }
                if !tier.monthly.is_finite() || tier.monthly < 0.0 {
                    return Err(CodingPlanValidationError::InvalidVendor(format!(
                        "供应商 {vendor_id} 档位 {tier_id} monthly 非法: {}",
                        tier.monthly
                    )));
                }
                if !tier.annual_monthly.is_finite() || tier.annual_monthly < 0.0 {
                    return Err(CodingPlanValidationError::InvalidVendor(format!(
                        "供应商 {vendor_id} 档位 {tier_id} annualMonthly 非法: {}",
                        tier.annual_monthly
                    )));
                }
                if let Some(domain) = find_forbidden_domain(&tier.note) {
                    return Err(CodingPlanValidationError::ForbiddenSourceDomain(
                        domain.to_owned(),
                    ));
                }
            }

            for alias_tier_id in vendor.plan_aliases.keys() {
                if !seen_tiers.contains(&alias_tier_id.trim().to_ascii_lowercase()) {
                    return Err(CodingPlanValidationError::InvalidVendor(format!(
                        "供应商 {vendor_id} planAliases 引用了不存在的档位: {alias_tier_id}"
                    )));
                }
            }
        }
        Ok(())
    }

    pub fn is_older_than(&self, baseline_updated_at: &str) -> bool {
        compare_updated_at(&self.updated_at, baseline_updated_at) == Ordering::Less
    }

    pub fn vendor(&self, id: &str) -> Option<&CodingPlanVendor> {
        let needle = id.trim();
        self.vendors
            .iter()
            .find(|v| v.id.eq_ignore_ascii_case(needle))
    }

    pub fn vendor_for_provider(&self, provider_id: &str) -> Option<&CodingPlanVendor> {
        self.vendors
            .iter()
            .find(|v| v.matches_provider_id(provider_id))
    }
}

pub fn builtin_coding_plan_catalog_file() -> &'static CodingPlanCatalogFile {
    static CATALOG: OnceLock<CodingPlanCatalogFile> = OnceLock::new();
    CATALOG.get_or_init(|| {
        CodingPlanCatalogFile::parse_and_validate(include_bytes!(
            "../../../../../config/coding-plans.json"
        ))
        .expect("config/coding-plans.json 由 coding_plan_catalog_is_well_formed 用例保证可解析")
    })
}

pub fn builtin_coding_plan_updated_at() -> &'static str {
    &builtin_coding_plan_catalog_file().updated_at
}

// MARK: - 档位自动识别 (R2.2)

/// 规范化 API 返回的 plan 文案: 小写、`+` 转 `_plus`、非字母数字/中文分隔符归一为 `_`。
fn normalize_plan_phrase(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len() + 8);
    let mut prev_sep = true;
    for ch in raw.trim().chars() {
        if ch == '+' {
            if !prev_sep {
                out.push('_');
            }
            out.push_str("plus");
            prev_sep = false;
        } else if ch.is_alphanumeric() {
            for lc in ch.to_lowercase() {
                out.push(lc);
            }
            prev_sep = false;
        } else if !prev_sep {
            out.push('_');
            prev_sep = true;
        }
    }
    while out.ends_with('_') {
        out.pop();
    }
    out
}

/// 词边界包含匹配: `needle` 作为完整 `_` 边界片段出现在 `haystack` 中。
fn contains_token_phrase(haystack: &str, needle: &str) -> bool {
    if haystack.is_empty() || needle.is_empty() {
        return false;
    }
    if haystack == needle {
        return true;
    }
    let bytes = haystack.as_bytes();
    let needle_len = needle.len();
    let mut search_from = 0;
    while let Some(offset) = haystack[search_from..].find(needle) {
        let start = search_from + offset;
        let end = start + needle_len;
        let left_ok = start == 0 || bytes[start - 1] == b'_';
        let right_ok = end == bytes.len() || bytes[end] == b'_';
        if left_ok && right_ok {
            return true;
        }
        search_from = start + 1;
    }
    false
}

/// R2.2: 给定厂商定义与 `ServiceQuotaSnapshot.plan` 字符串，确定性识别所属套餐档位。
/// 优先顺序: 1) `tiers[].id` 精确命中 -> 2) `planAliases` 精确命中 -> 3) 词边界包含匹配 (长别名优先)。
pub fn resolve_plan_tier<'a>(
    vendor: &'a CodingPlanVendor,
    raw_plan: Option<&str>,
) -> Option<&'a CodingPlanTier> {
    let raw = raw_plan?.trim();
    if raw.is_empty() || vendor.tiers.is_empty() {
        return None;
    }
    let normalized = normalize_plan_phrase(raw);
    if normalized.is_empty() {
        return None;
    }

    // 1. 档位 ID 精确命中
    if let Some(tier) = vendor
        .tiers
        .iter()
        .find(|tier| normalize_plan_phrase(&tier.id) == normalized)
    {
        return Some(tier);
    }

    // 2. planAliases 精确命中
    for tier in &vendor.tiers {
        if let Some(aliases) = vendor.plan_aliases.get(&tier.id) {
            if aliases
                .iter()
                .any(|alias| normalize_plan_phrase(alias) == normalized)
            {
                return Some(tier);
            }
        }
    }

    // 3. 词边界包含匹配，长别名优先，同长按 tiers 声明顺序稳定决胜
    let mut best: Option<(usize, Reverse<usize>, &'a CodingPlanTier)> = None;
    for (tier_idx, tier) in vendor.tiers.iter().enumerate() {
        let mut phrases = Vec::new();
        phrases.push(normalize_plan_phrase(&tier.id));
        if let Some(aliases) = vendor.plan_aliases.get(&tier.id) {
            for alias in aliases {
                phrases.push(normalize_plan_phrase(alias));
            }
        }
        for phrase in phrases {
            if phrase.is_empty() || !contains_token_phrase(&normalized, &phrase) {
                continue;
            }
            let rank = (phrase.len(), Reverse(tier_idx));
            if best
                .as_ref()
                .is_none_or(|(best_len, best_idx, _)| rank > (*best_len, *best_idx))
            {
                best = Some((phrase.len(), Reverse(tier_idx), tier));
            }
        }
    }
    best.map(|(_, _, tier)| tier)
}

// MARK: - 声明式归因匹配器 (R2.1)

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub enum AttributionSource {
    Agent,
    PricingCatalogVendor,
    ModelPrefix,
    Unattributed,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AttributionMatch {
    pub vendor_id: Option<String>,
    pub matched_by: AttributionSource,
}

/// R2.1 四级优先级确定性归因匹配器 (模型 + Agent -> 计费供应商)。
pub struct VendorAttributionMatcher {
    pricing_table: PricingTable,
    catalog_vendors_by_model: HashMap<String, String>,
    /// coding-plans.json 供应商按 `id` 字典序排列，确保决胜顺序与输入顺序无关。
    vendors_sorted: Vec<CodingPlanVendor>,
    /// pricing-catalog `vendor` (lowercase) -> 对应 coding-plan `vendor.id` (字典序最小)。
    vendor_by_catalog_vendor: HashMap<String, String>,
    /// `(normalized_prefix, vendor_id)`，查询时按前缀最长 + vendor_id 字典序最小选优。
    prefixes: Vec<(String, String)>,
}

impl VendorAttributionMatcher {
    pub fn new(pricing_catalog: &[CatalogModel], coding_plans: &CodingPlanCatalogFile) -> Self {
        let pricing_table = PricingTable::with_catalog(pricing_catalog, HashMap::new());
        let catalog_vendors_by_model: HashMap<String, String> = pricing_catalog
            .iter()
            .map(|entry| (entry.model.to_lowercase(), entry.vendor.trim().to_owned()))
            .collect();

        let mut vendors_sorted = coding_plans.vendors.clone();
        vendors_sorted.sort_by(|a, b| a.id.cmp(&b.id));

        let mut vendor_by_catalog_vendor = HashMap::new();
        let mut prefixes = Vec::new();
        for vendor in &vendors_sorted {
            for v in &vendor.model_matching.vendors {
                let key = v.trim().to_lowercase();
                if !key.is_empty() {
                    vendor_by_catalog_vendor
                        .entry(key)
                        .or_insert_with(|| vendor.id.clone());
                }
            }
            for prefix in &vendor.model_matching.model_prefixes {
                let normalized = prefix.trim().to_lowercase();
                if !normalized.is_empty() {
                    prefixes.push((normalized, vendor.id.clone()));
                }
            }
        }

        Self {
            pricing_table,
            catalog_vendors_by_model,
            vendors_sorted,
            vendor_by_catalog_vendor,
            prefixes,
        }
    }

    pub fn builtin() -> Self {
        Self::new(builtin_catalog(), builtin_coding_plan_catalog_file())
    }

    /// 归因单条 `(agent_id, raw_model_name)` 到目标计费供应商。
    pub fn attribute(
        &self,
        agent_id: Option<&str>,
        raw_model_name: &str,
        active_vendor_ids: &BTreeSet<String>,
    ) -> AttributionMatch {
        let normalized_model = PricingTable::normalize_model_name(raw_model_name);

        // 先计算模型自身的价卡 vendor 与前缀归属，避免专属 Agent 误吞跨渠道模型。
        let resolved_catalog_vendor = self
            .pricing_table
            .resolve_with_key(raw_model_name)
            .and_then(|(key, _)| self.catalog_vendors_by_model.get(&key))
            .cloned();

        let catalog_vendor_match = resolved_catalog_vendor
            .as_deref()
            .and_then(|v| self.vendor_by_catalog_vendor.get(&v.to_lowercase()))
            .cloned();

        let prefix_match = self.longest_prefix_vendor(&normalized_model);
        let model_own_vendor = catalog_vendor_match.as_deref().or(prefix_match.as_deref());

        // 1. 专属 / 聚合 Agent 优先（仅当该 Agent 绑定的 subscription 厂商当月处于活跃计费态）
        if let Some(raw_agent) = agent_id.map(str::trim).filter(|s| !s.is_empty()) {
            let active_lower: BTreeSet<String> = active_vendor_ids
                .iter()
                .map(|id| id.trim().to_ascii_lowercase())
                .collect();
            let agent_candidates: Vec<&CodingPlanVendor> = self
                .vendors_sorted
                .iter()
                .filter(|v| {
                    v.billing_kind == CodingPlanBillingKind::Subscription
                        && active_lower.contains(&v.id.to_ascii_lowercase())
                        && v.model_matching
                            .agent_ids
                            .iter()
                            .any(|aid| aid.eq_ignore_ascii_case(raw_agent))
                })
                .collect();

            for candidate in agent_candidates {
                if candidate.is_aggregator() {
                    return AttributionMatch {
                        vendor_id: Some(candidate.id.clone()),
                        matched_by: AttributionSource::Agent,
                    };
                }
                // 非聚合型专属 Agent：仅当模型自身也匹配本厂商 (价卡 vendor 或前缀) 时按专属 Agent 归入，
                // 防止跨渠道或未归属模型借壳该 Agent 虚增套餐回本倍数。
                let belongs_to_self =
                    model_own_vendor.is_some_and(|owner| owner.eq_ignore_ascii_case(&candidate.id));
                if belongs_to_self {
                    return AttributionMatch {
                        vendor_id: Some(candidate.id.clone()),
                        matched_by: AttributionSource::Agent,
                    };
                }
            }
        }

        // 2. pricing-catalog.json vendor 精确匹配
        if let Some(vendor_id) = catalog_vendor_match {
            return AttributionMatch {
                vendor_id: Some(vendor_id),
                matched_by: AttributionSource::PricingCatalogVendor,
            };
        }

        // 3. modelPrefixes 最长前缀匹配（同长按 vendor.id 字典序最小）
        if let Some(vendor_id) = prefix_match {
            return AttributionMatch {
                vendor_id: Some(vendor_id),
                matched_by: AttributionSource::ModelPrefix,
            };
        }

        // 4. 未归属模型
        AttributionMatch {
            vendor_id: None,
            matched_by: AttributionSource::Unattributed,
        }
    }

    fn longest_prefix_vendor(&self, normalized_model: &str) -> Option<String> {
        if normalized_model.is_empty() {
            return None;
        }
        self.prefixes
            .iter()
            .filter(|(prefix, _)| normalized_model.starts_with(prefix.as_str()))
            .max_by(|(p1, id1), (p2, id2)| p1.len().cmp(&p2.len()).then_with(|| id2.cmp(id1)))
            .map(|(_, vendor_id)| vendor_id.clone())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn coding_plan_catalog_is_well_formed() {
        let catalog = builtin_coding_plan_catalog_file();
        assert_eq!(catalog.schema_version, 1);
        assert!(catalog.fx_rates.usd_cny > 0.0);

        let subs: Vec<_> = catalog
            .vendors
            .iter()
            .filter(|v| v.billing_kind == CodingPlanBillingKind::Subscription)
            .collect();
        let balances: Vec<_> = catalog
            .vendors
            .iter()
            .filter(|v| v.billing_kind == CodingPlanBillingKind::Balance)
            .collect();
        let domestic_subs = subs
            .iter()
            .filter(|v| v.region == CodingPlanRegion::Domestic)
            .count();
        let overseas_subs = subs
            .iter()
            .filter(|v| v.region == CodingPlanRegion::Overseas)
            .count();

        assert_eq!(subs.len(), 16);
        assert_eq!(domestic_subs, 7);
        assert_eq!(overseas_subs, 9);
        assert_eq!(balances.len(), 1);
        assert_eq!(balances[0].id, "deepseek");
    }

    #[test]
    fn rejects_invalid_fields_and_forbidden_domains() {
        let base = serde_json::to_value(builtin_coding_plan_catalog_file()).unwrap();

        let mut bad_region = base.clone();
        bad_region["vendors"][0]["region"] = serde_json::json!("mars");
        assert!(CodingPlanCatalogFile::parse_and_validate(
            &serde_json::to_vec(&bad_region).unwrap()
        )
        .is_err());

        let mut bad_currency = base.clone();
        bad_currency["vendors"][0]["currency"] = serde_json::json!("EUR");
        assert!(CodingPlanCatalogFile::parse_and_validate(
            &serde_json::to_vec(&bad_currency).unwrap()
        )
        .is_err());

        let mut neg_price = base.clone();
        neg_price["vendors"][0]["tiers"][0]["monthly"] = serde_json::json!(-10.0);
        assert!(matches!(
            CodingPlanCatalogFile::parse_and_validate(&serde_json::to_vec(&neg_price).unwrap()),
            Err(CodingPlanValidationError::InvalidVendor(_))
        ));

        let mut dup_vendor = base.clone();
        let cloned = dup_vendor["vendors"][0].clone();
        dup_vendor["vendors"].as_array_mut().unwrap().push(cloned);
        assert!(matches!(
            CodingPlanCatalogFile::parse_and_validate(&serde_json::to_vec(&dup_vendor).unwrap()),
            Err(CodingPlanValidationError::DuplicateVendor(_))
        ));

        let mut forbidden = base;
        forbidden["vendors"][0]["priceSource"] = serde_json::json!("https://anthropic.com/pricing");
        assert!(matches!(
            CodingPlanCatalogFile::parse_and_validate(&serde_json::to_vec(&forbidden).unwrap()),
            Err(CodingPlanValidationError::ForbiddenSourceDomain(_))
        ));
    }
}
