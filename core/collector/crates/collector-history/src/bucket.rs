//! `TokenBucket` 行在 SQLite 中的编码与顺序约定: 过滤空桶后的 BTreeMap
//! 顺序即 ordinal, 桶以 JSON 原样落库, u64 计数饱和到 i64。

use crate::error::HistoryError;
use collector_domain::TokenBucket;
use std::collections::BTreeMap;

/// 过滤空桶后按 BTreeMap (模型名) 顺序返回, ordinal 即此顺序的下标。
pub(crate) fn ordered_models(
    models: &BTreeMap<String, TokenBucket>,
) -> Vec<(&String, &TokenBucket)> {
    models
        .iter()
        .filter(|(_, bucket)| bucket.total > 0)
        .collect()
}

pub(crate) fn encode_bucket(bucket: &TokenBucket) -> Result<String, HistoryError> {
    Ok(serde_json::to_string(bucket)?)
}

pub(crate) fn saturating_i64(value: u64) -> i64 {
    i64::try_from(value).unwrap_or(i64::MAX)
}
