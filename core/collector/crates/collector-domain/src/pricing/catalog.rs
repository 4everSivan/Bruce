//! 价卡目录: 文件格式、校验、版本比较与内置目录 (C108, T19)。

use super::{LongContextPricing, PeakPricing};
use serde::{Deserialize, Serialize};
use std::sync::OnceLock;

/// 内置价卡目录行 (C108, T19)。唯一事实源为仓库顶层 `config/pricing-catalog.json`:
/// 采集端计费、Windows 设置页 / 工作台与 mac 设置页 (由 `scripts/gen-pricing-catalog.mjs`
/// 生成) 均派生自同一份数据, 不再各自维护价卡副本。单位为美元 / 百万 token。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CatalogModel {
    pub model: String,
    pub display_name: String,
    pub vendor: String,
    pub input: f64,
    pub output: f64,
    /// 缺省 (null) 时按输入单价 10% 计 (`calculate_cost` 兜底)。
    pub cache_read: Option<f64>,
    /// [5 分钟 TTL 倍率, 1 小时 TTL 倍率] (相对输入单价); 缺省按 1.0。
    #[serde(default)]
    pub cache_write: Option<(f64, f64)>,
    pub note: String,
    /// false 的行参与计费但不在设置页单列 (版本别名 / 受限型号)。
    #[serde(default = "listed_by_default")]
    pub listed: bool,
    /// 显式归并目标规范模型名 (C289): 仅允许 `listed == false` 条目指向同目录中已 `listed`
    /// 的基础模型 (禁止链式或环状引用); 客户端据此将旧官名归并到主模型。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub alias_of: Option<String>,
    /// 峰值档 (TD-002); 缺省表示单一费率。
    #[serde(default)]
    pub peak: Option<PeakPricing>,
    /// 长上下文档 (TD-002); 缺省表示不按单请求长度分档。
    #[serde(default)]
    pub long_context: Option<LongContextPricing>,
}

fn listed_by_default() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CatalogFile {
    #[serde(default)]
    pub schema_version: u32,
    #[serde(default)]
    pub updated_at: String,
    pub models: Vec<CatalogModel>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CatalogValidationError {
    Json(String),
    UnsupportedSchemaVersion(u32),
    InvalidUpdatedAt(String),
    InvalidModelCount,
    InvalidModel(String),
    DuplicateModel(String),
}

impl std::fmt::Display for CatalogValidationError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Json(msg) => write!(f, "JSON 格式无效: {msg}"),
            Self::UnsupportedSchemaVersion(v) => write!(f, "不支持的 schemaVersion: {v} (期望 1)"),
            Self::InvalidUpdatedAt(s) => write!(f, "updatedAt 格式无效: {s}"),
            Self::InvalidModelCount => write!(f, "模型列表为空或超出上限 (上限 2000)"),
            Self::InvalidModel(msg) => write!(f, "模型定义无效: {msg}"),
            Self::DuplicateModel(k) => write!(f, "存在重复模型键: {k}"),
        }
    }
}

impl std::error::Error for CatalogValidationError {}

pub fn is_valid_updated_at(s: &str) -> bool {
    let (date_part, rev_part) = match s.split_once('.') {
        Some((d, r)) => (d, Some(r)),
        None => (s, None),
    };
    let parts: Vec<&str> = date_part.split('-').collect();
    if parts.len() != 3 {
        return false;
    }
    if parts[0].len() != 4 || !parts[0].chars().all(|c| c.is_ascii_digit()) {
        return false;
    }
    if parts[1].len() != 2 || !parts[1].chars().all(|c| c.is_ascii_digit()) {
        return false;
    }
    if parts[2].len() != 2 || !parts[2].chars().all(|c| c.is_ascii_digit()) {
        return false;
    }
    if let Some(r) = rev_part {
        if r.is_empty() || !r.chars().all(|c| c.is_ascii_digit()) {
            return false;
        }
    }
    true
}

fn parse_updated_at(s: &str) -> Option<(&str, u32)> {
    if !is_valid_updated_at(s) {
        return None;
    }
    match s.split_once('.') {
        Some((d, r)) => Some((d, r.parse::<u32>().ok()?)),
        None => Some((s, 0)),
    }
}

pub fn compare_updated_at(a: &str, b: &str) -> std::cmp::Ordering {
    match (parse_updated_at(a), parse_updated_at(b)) {
        (Some((d1, r1)), Some((d2, r2))) => d1.cmp(d2).then_with(|| r1.cmp(&r2)),
        _ => a.cmp(b),
    }
}

impl CatalogFile {
    pub fn parse_and_validate(bytes: &[u8]) -> Result<Self, CatalogValidationError> {
        let raw_str =
            std::str::from_utf8(bytes).map_err(|e| CatalogValidationError::Json(e.to_string()))?;
        let file: CatalogFile = serde_json::from_str(raw_str)
            .map_err(|e| CatalogValidationError::Json(e.to_string()))?;
        file.validate()?;
        Ok(file)
    }

    pub fn validate(&self) -> Result<(), CatalogValidationError> {
        if self.schema_version != 1 {
            return Err(CatalogValidationError::UnsupportedSchemaVersion(
                self.schema_version,
            ));
        }
        if !is_valid_updated_at(&self.updated_at) {
            return Err(CatalogValidationError::InvalidUpdatedAt(
                self.updated_at.clone(),
            ));
        }
        if self.models.is_empty() || self.models.len() > 2000 {
            return Err(CatalogValidationError::InvalidModelCount);
        }
        let mut seen_keys = std::collections::HashSet::with_capacity(self.models.len());
        let mut listed_keys = std::collections::HashSet::with_capacity(self.models.len());
        for (idx, entry) in self.models.iter().enumerate() {
            let model_key = entry.model.trim();
            if model_key.is_empty() {
                return Err(CatalogValidationError::InvalidModel(format!(
                    "第 {idx} 条 model 键为空"
                )));
            }
            if entry.display_name.trim().is_empty() {
                return Err(CatalogValidationError::InvalidModel(format!(
                    "模型 {model_key} displayName 为空"
                )));
            }
            if entry.vendor.trim().is_empty() {
                return Err(CatalogValidationError::InvalidModel(format!(
                    "模型 {model_key} vendor 为空"
                )));
            }
            let lower_key = model_key.to_lowercase();
            if !seen_keys.insert(lower_key.clone()) {
                return Err(CatalogValidationError::DuplicateModel(entry.model.clone()));
            }
            if entry.listed {
                listed_keys.insert(lower_key.clone());
            }
            if let Some(alias_of) = &entry.alias_of {
                if entry.listed {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} 为 listed 条目，不允许声明 aliasOf"
                    )));
                }
                let target = alias_of.trim();
                if target.is_empty() {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} aliasOf 不能为空"
                    )));
                }
                if target.eq_ignore_ascii_case(model_key) {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} aliasOf 不能指向自身"
                    )));
                }
            }
            if !entry.input.is_finite() || entry.input < 0.0 {
                return Err(CatalogValidationError::InvalidModel(format!(
                    "模型 {model_key} input 价格无效: {}",
                    entry.input
                )));
            }
            if !entry.output.is_finite() || entry.output < 0.0 {
                return Err(CatalogValidationError::InvalidModel(format!(
                    "模型 {model_key} output 价格无效: {}",
                    entry.output
                )));
            }
            if let Some(cache_read) = entry.cache_read {
                if !cache_read.is_finite() || cache_read < 0.0 {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} cacheRead 价格无效: {cache_read}"
                    )));
                }
            }
            if let Some((five_min, one_hour)) = entry.cache_write {
                if !five_min.is_finite()
                    || five_min <= 0.0
                    || !one_hour.is_finite()
                    || one_hour <= 0.0
                {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} cacheWrite 倍率必须有限且大于 0"
                    )));
                }
            }
            if let Some(peak) = &entry.peak {
                if !peak.input.is_finite()
                    || peak.input < 0.0
                    || !peak.output.is_finite()
                    || peak.output < 0.0
                {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} peak 单价必须有限非负"
                    )));
                }
                if let Some(cr) = peak.cache_read {
                    if !cr.is_finite() || cr < 0.0 {
                        return Err(CatalogValidationError::InvalidModel(format!(
                            "模型 {model_key} peak cacheRead 必须有限非负"
                        )));
                    }
                }
                if peak.start_minute_utc >= 1440
                    || peak.end_minute_utc > 1440
                    || peak.start_minute_utc == peak.end_minute_utc
                {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} peak 时间窗口无效"
                    )));
                }
            }
            if let Some(long) = &entry.long_context {
                if !long.input.is_finite()
                    || long.input < 0.0
                    || !long.output.is_finite()
                    || long.output < 0.0
                {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} longContext 单价必须有限非负"
                    )));
                }
                if let Some(cr) = long.cache_read {
                    if !cr.is_finite() || cr < 0.0 {
                        return Err(CatalogValidationError::InvalidModel(format!(
                            "模型 {model_key} longContext cacheRead 必须有限非负"
                        )));
                    }
                }
                if long.threshold == 0 {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {model_key} longContext threshold 必须大于 0"
                    )));
                }
            }
        }
        for entry in &self.models {
            if let Some(alias_of) = &entry.alias_of {
                let target_lower = alias_of.trim().to_lowercase();
                if !listed_keys.contains(&target_lower) {
                    return Err(CatalogValidationError::InvalidModel(format!(
                        "模型 {} 的 aliasOf 目标 '{}' 必须是同目录中的 listed 模型",
                        entry.model.trim(),
                        alias_of.trim()
                    )));
                }
            }
        }
        Ok(())
    }

    /// 比较两个价格表的 updatedAt 版本。
    pub fn compare_version(&self, other_updated_at: &str) -> std::cmp::Ordering {
        compare_updated_at(&self.updated_at, other_updated_at)
    }

    /// 判断当前价格表是否落后于指定基线版本 (用于防倒退 Anti-Rollback)。
    pub fn is_older_than(&self, base_updated_at: &str) -> bool {
        self.compare_version(base_updated_at).is_lt()
    }
}

static BUILTIN_CATALOG_FILE: OnceLock<CatalogFile> = OnceLock::new();

pub fn builtin_catalog_file() -> &'static CatalogFile {
    BUILTIN_CATALOG_FILE.get_or_init(|| {
        serde_json::from_str::<CatalogFile>(include_str!(
            "../../../../../../config/pricing-catalog.json"
        ))
        .expect("config/pricing-catalog.json 由 catalog_is_well_formed 用例保证可解析")
    })
}

pub fn builtin_catalog() -> &'static [CatalogModel] {
    &builtin_catalog_file().models
}

pub fn builtin_updated_at() -> &'static str {
    &builtin_catalog_file().updated_at
}

/// 全部内置价卡行, 顺序即设置页展示顺序 (C108, T19)。
pub fn catalog() -> &'static [CatalogModel] {
    builtin_catalog()
}
