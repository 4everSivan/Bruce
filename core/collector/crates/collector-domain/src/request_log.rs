#![deny(unsafe_code)]

//! Request-log domain contracts shared by local adapters, the request-log store
//! and the application layer (design/17 §4.2.1).

use serde::{Deserialize, Serialize};

use crate::timing::RequestTiming;

/// Request detail retention (design/14). Older rows are pruned, not rolled up:
/// the aggregate history ledger already covers periods beyond this window.
pub const REQUEST_LOG_RETENTION_DAYS: i64 = 30;
/// Per-source safety cap for request rows emitted from one scan.
pub const REQUEST_LOG_MAX_PER_SOURCE: usize = 50_000;
const REQUEST_LOG_HARD_CAP: usize = REQUEST_LOG_MAX_PER_SOURCE * 2;
/// Agents whose request rows are persisted and queryable (design/14 §4.2.2, C249).
///
/// This is the single gate for request-log scope: adapters may emit rows as a
/// side effect of shared aggregators, but only these agents reach the store,
/// and the Bridge query rejects any other id. The mac host's supported set is
/// locked to the same list by `tests/fixtures/bridge/request-log-agents.json`.
pub const REQUEST_LOG_AGENT_IDS: &[&str] = &["claude-code", "codex", "antigravity", "zcode"];

/// Oldest `occurred_at` kept in the request log for a scan anchored at `now_millis`.
pub fn request_log_cutoff_millis(now_millis: i64) -> i64 {
    now_millis.saturating_sub(REQUEST_LOG_RETENTION_DAYS * 24 * 60 * 60 * 1000)
}

/// Speed display eligibility thresholds (design/14 §4.2.11.4, design/17 §4.2.1).
///
/// These constants are the single Rust fact source; the mac Swift policy
/// consumes the shared `request-log-speed-policy.json` fixture.
pub const REQUEST_LOG_SPEED_MIN_OUTPUT_TOKENS: u64 = 200;
pub const REQUEST_LOG_SPEED_MIN_LATENCY_MS: i64 = 1_000;
pub const REQUEST_LOG_SPEED_MAX_TOKENS_PER_SECOND: u64 = 10_000;

/// Whether one request row is eligible for the speed aggregate: 2xx, output
/// above the minimum, latency above the minimum, and an exact u128 comparison
/// against the burst cap to avoid 64-bit multiplication overflow.
pub fn is_speed_eligible(status_code: u16, output: u64, latency_ms: Option<i64>) -> bool {
    if !(200..300).contains(&status_code) || output < REQUEST_LOG_SPEED_MIN_OUTPUT_TOKENS {
        return false;
    }
    let Some(latency_ms) = latency_ms.filter(|value| *value >= REQUEST_LOG_SPEED_MIN_LATENCY_MS)
    else {
        return false;
    };
    u128::from(output) * 1_000
        <= u128::from(REQUEST_LOG_SPEED_MAX_TOKENS_PER_SECOND) * (latency_ms as u128)
}

/// Normalize and privacy-filter an untrusted provider identifier (design/17 §4.2.1).
///
/// This is the only normalization entry point in the repository. It trims the
/// input, rejects empty/overlong/control/whitespace values and rejects URL,
/// credential or path forms (`://`, `?`, `#`, `@`, `\`, `..`, leading `/`/`~`).
/// Valid identifiers keep their original case and separators so display labels
/// and cache dedupe stay stable.
pub fn normalize_provider_id(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 128 {
        return None;
    }
    if trimmed
        .chars()
        .any(|ch| ch.is_control() || ch.is_whitespace())
    {
        return None;
    }
    if trimmed.starts_with('/')
        || trimmed.starts_with('~')
        || trimmed.contains("://")
        || trimmed.contains("..")
        || trimmed.contains(['?', '#', '@', '\\'])
    {
        return None;
    }
    Some(trimmed.to_owned())
}

/// Deterministic, associative and commutative provider merge for cross-file
/// and cross-copy dedupe (design/17 §4.2.2). Empty never overwrites a value;
/// conflicting non-empty values pick the newer observation, then larger total
/// tokens, then the lexicographically smaller provider id.
#[cfg(test)]
#[must_use]
pub(crate) fn merge_provider_id(
    left: Option<&str>,
    right: Option<&str>,
    left_timestamp_millis: i64,
    right_timestamp_millis: i64,
    left_total_tokens: u64,
    right_total_tokens: u64,
) -> Option<String> {
    let left = left.and_then(normalize_provider_id);
    let right = right.and_then(normalize_provider_id);
    match (left, right) {
        (None, None) => None,
        (Some(value), None) => Some(value),
        (None, Some(value)) => Some(value),
        (Some(left), Some(right)) if left == right => Some(left),
        (Some(left), Some(right)) => {
            let left_key = (left_timestamp_millis, left_total_tokens);
            let right_key = (right_timestamp_millis, right_total_tokens);
            match right_key.cmp(&left_key) {
                std::cmp::Ordering::Greater => Some(right),
                std::cmp::Ordering::Less => Some(left),
                // (timestamp, total_tokens) equal: smaller id wins.
                std::cmp::Ordering::Equal => Some(left.min(right)),
            }
        }
    }
}

/// One request-granularity row emitted alongside the aggregate sample.
/// C260: 可序列化 —— ZCode 请求行按 SQLite 签名做侧缓存, 无变更时跳过全表扫描。
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct RequestRecord {
    pub key: String,
    pub timestamp_millis: i64,
    pub model: Option<String>,
    pub raw_model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub provider_id: Option<String>,
    pub project: Option<String>,
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_creation: u64,
    pub cache_creation_1h: u64,
    pub fidelity: String,
    /// Request timing with provenance; `None` when the source records none.
    pub timing: Option<RequestTiming>,
}

/// Request rows from one source scan, newest first, plus how many rows the
/// per-source cap dropped (design/14 §3.5.3).
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct RequestRows {
    pub rows: Vec<RequestRecord>,
    /// Rows inside the retention window dropped by [`REQUEST_LOG_MAX_PER_SOURCE`].
    pub truncated: usize,
    /// 产出这些行的来源状态标识 (C317); `None` 表示本轮有读取失败或并发写入, 下一轮须重新取全量。
    pub revision: Option<String>,
    /// `Some` 时 `rows` 只含该版本之后的变化, 而不是保留期内的全部行 (C317)。
    pub base: Option<String>,
}

/// Bounded request-row collector shared by every adapter (C249).
///
/// Drops rows outside the retention window, keeps memory under a hard cap by
/// compacting to the newest [`REQUEST_LOG_MAX_PER_SOURCE`] rows whenever the
/// buffer fills (so arrival order never decides which rows survive), and counts
/// every row it drops.
#[derive(Debug, Clone)]
pub struct RequestRowCollector {
    cutoff_millis: i64,
    rows: Vec<RequestRecord>,
    truncated: usize,
}

impl RequestRowCollector {
    pub fn new(now_millis: i64) -> Self {
        Self {
            cutoff_millis: request_log_cutoff_millis(now_millis),
            rows: Vec::new(),
            truncated: 0,
        }
    }

    pub fn keeps(&self, timestamp_millis: i64) -> bool {
        timestamp_millis >= self.cutoff_millis
    }

    pub fn push(&mut self, request: RequestRecord) {
        if !self.keeps(request.timestamp_millis) {
            return;
        }
        if self.rows.len() >= REQUEST_LOG_HARD_CAP {
            self.compact();
        }
        self.rows.push(request);
    }

    /// Rows newest first (ties by key), capped at [`REQUEST_LOG_MAX_PER_SOURCE`].
    pub fn finish(mut self) -> RequestRows {
        self.compact();
        RequestRows {
            rows: self.rows,
            truncated: self.truncated,
            revision: None,
            base: None,
        }
    }

    fn compact(&mut self) {
        self.rows.sort_by(|left, right| {
            right
                .timestamp_millis
                .cmp(&left.timestamp_millis)
                .then_with(|| left.key.cmp(&right.key))
        });
        self.truncated += self.rows.len().saturating_sub(REQUEST_LOG_MAX_PER_SOURCE);
        self.rows.truncate(REQUEST_LOG_MAX_PER_SOURCE);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn request_at(key: &str, timestamp_millis: i64) -> RequestRecord {
        RequestRecord {
            key: key.to_owned(),
            timestamp_millis,
            model: None,
            raw_model: None,
            provider_id: None,
            project: None,
            input: 1,
            output: 0,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
            fidelity: "exact".to_owned(),
            timing: None,
        }
    }

    /// C249: 每源上限保留最新行并精确计数截断; 硬上限压缩不按到达顺序丢弃较新行。
    #[test]
    fn request_row_collector_keeps_the_newest_rows_and_counts_truncation() {
        let now = 10_000_000_000_i64;
        let max = REQUEST_LOG_MAX_PER_SOURCE as i64;
        let mut collector = RequestRowCollector::new(now);
        // Newest rows arrive first: a buffer that stopped accepting at the hard
        // cap would keep them, but rows arriving later must not evict them.
        for offset in 0..(3 * max) {
            collector.push(request_at(&format!("k{offset}"), now - offset));
        }
        collector.push(request_at("expired", request_log_cutoff_millis(now) - 1));
        let rows = collector.finish();
        assert_eq!(rows.rows.len(), REQUEST_LOG_MAX_PER_SOURCE);
        assert_eq!(
            rows.truncated,
            2 * REQUEST_LOG_MAX_PER_SOURCE,
            "过期行不计入截断"
        );
        assert_eq!(rows.rows[0].timestamp_millis, now);
        assert_eq!(rows.rows.last().unwrap().timestamp_millis, now - max + 1);

        // Oldest-first arrival keeps the same newest rows.
        let mut reversed = RequestRowCollector::new(now);
        for offset in (0..(3 * max)).rev() {
            reversed.push(request_at(&format!("k{offset}"), now - offset));
        }
        assert_eq!(reversed.finish(), rows);

        let mut small = RequestRowCollector::new(now);
        small.push(request_at("b", now - 5));
        small.push(request_at("a", now - 5));
        small.push(request_at("c", now));
        let small = small.finish();
        assert_eq!(small.truncated, 0);
        let keys: Vec<&str> = small.rows.iter().map(|row| row.key.as_str()).collect();
        assert_eq!(keys, ["c", "a", "b"], "newest first, ties by key");
    }

    /// C249: 请求日志来源范围与共享 fixture 一致 (mac 侧以同一 fixture 校验支持集)。
    #[test]
    fn request_log_agents_match_the_shared_fixture() {
        let fixture: Value = serde_json::from_str(include_str!(
            "../../../../../tests/fixtures/bridge/request-log-agents.json"
        ))
        .unwrap();
        let expected: Vec<&str> = fixture["agents"]
            .as_array()
            .unwrap()
            .iter()
            .map(|id| id.as_str().unwrap())
            .collect();
        assert_eq!(REQUEST_LOG_AGENT_IDS, expected.as_slice());
    }

    #[test]
    fn normalize_provider_id_rejects_privacy_and_path_forms() {
        for valid in ["anthropic", "  openai  ", "opencode-go-messages", "xai"] {
            assert!(normalize_provider_id(valid).is_some(), "{valid}");
        }
        for invalid in [
            "",
            "   ",
            "a b",
            "line\nbreak",
            "https://api.example.com",
            "file:///tmp/key",
            "/Users/me/key",
            "~/secret",
            "C:\\secret",
            "a..b",
            "token@host",
            "key?x=1",
            "key#frag",
        ] {
            assert!(normalize_provider_id(invalid).is_none(), "{invalid}");
        }
        let too_long = "x".repeat(129);
        assert!(normalize_provider_id(&too_long).is_none());
        assert!(normalize_provider_id(&"x".repeat(128)).is_some());
    }

    #[test]
    fn speed_policy_matches_shared_fixture() {
        let fixture: Value = serde_json::from_str(include_str!(
            "../../../../../tests/fixtures/bridge/request-log-speed-policy.json"
        ))
        .unwrap();
        let thresholds = &fixture["thresholds"];
        assert_eq!(
            thresholds["minOutputTokens"].as_u64(),
            Some(REQUEST_LOG_SPEED_MIN_OUTPUT_TOKENS)
        );
        assert_eq!(
            thresholds["minLatencyMs"].as_i64(),
            Some(REQUEST_LOG_SPEED_MIN_LATENCY_MS)
        );
        assert_eq!(
            thresholds["maxTokensPerSecond"].as_u64(),
            Some(REQUEST_LOG_SPEED_MAX_TOKENS_PER_SECOND)
        );
        for case in fixture["cases"].as_array().unwrap() {
            let name = case["name"].as_str().unwrap();
            let output = case["output"].as_u64().unwrap();
            let latency_ms = case["latencyMs"].as_i64();
            let status_code = case["statusCode"].as_u64().unwrap() as u16;
            let eligible = is_speed_eligible(status_code, output, latency_ms);
            assert_eq!(
                eligible,
                !case["expectedSpeed"].is_null(),
                "speed fixture case {name}"
            );
        }
    }

    #[test]
    fn stats_cases_fixture_normalization_and_provider_merge() {
        let fixture: Value = serde_json::from_str(include_str!(
            "../../../../../tests/fixtures/bridge/request-log-stats-cases.json"
        ))
        .unwrap();
        for case in fixture["normalizeProviderIds"].as_array().unwrap() {
            let input = case["input"].as_str().unwrap();
            let expected = case["expected"].as_str();
            assert_eq!(
                normalize_provider_id(input).as_deref(),
                expected,
                "normalize case {input:?}"
            );
        }
        for case in fixture["providerMergeCases"].as_array().unwrap() {
            let left = case["left"].as_str();
            let right = case["right"].as_str();
            let expected = case["expected"].as_str();
            let merged = merge_provider_id(
                left,
                right,
                case["leftTimestampMillis"].as_i64().unwrap(),
                case["rightTimestampMillis"].as_i64().unwrap(),
                case["leftTotalTokens"].as_u64().unwrap(),
                case["rightTotalTokens"].as_u64().unwrap(),
            );
            assert_eq!(
                merged.as_deref(),
                expected,
                "provider merge case {}",
                case["name"].as_str().unwrap_or("<unnamed>")
            );
            // Commutative and idempotent by construction.
            let reverse = merge_provider_id(
                right,
                left,
                case["rightTimestampMillis"].as_i64().unwrap(),
                case["leftTimestampMillis"].as_i64().unwrap(),
                case["rightTotalTokens"].as_u64().unwrap(),
                case["leftTotalTokens"].as_u64().unwrap(),
            );
            assert_eq!(reverse, merged);
        }
        for case in fixture["providerLabels"].as_array().unwrap() {
            if let Some(provider_id) = case["providerId"]
                .as_str()
                .filter(|value| !value.is_empty())
            {
                assert!(
                    normalize_provider_id(provider_id).is_some(),
                    "label fixture provider must be a valid identifier"
                );
            }
            assert!(
                case["expected"]
                    .as_str()
                    .is_some_and(|label| !label.is_empty()),
                "label fixture expected must be non-empty"
            );
        }
    }
}
