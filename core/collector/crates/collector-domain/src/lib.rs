#![deny(unsafe_code)]

//! Stable domain types shared by the Rust Collector crates.

use chrono::{DateTime, FixedOffset, SecondsFormat, TimeZone, Timelike, Utc};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::collections::{BTreeMap, HashMap};
use std::fmt;
use std::path::{Path, PathBuf};
use std::str::FromStr;

pub const BRIDGE_SCHEMA_VERSION: u8 = 1;
pub const AGENT_USAGE_SCHEMA_VERSION: u8 = 1;
pub const AGENT_USAGE_MODULE: &str = "agent-usage";

pub mod pricing;
pub mod timing;
pub use pricing::{
    builtin_catalog, builtin_updated_at, CatalogFile, CatalogModel, CatalogValidationError,
    ModelPricing, ModelPricingOverride, PricingTable,
};
pub use timing::{RequestTiming, TimingSource};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BridgeRequest {
    #[serde(rename = "schemaVersion")]
    pub schema_version: u8,
    #[serde(rename = "runId")]
    pub run_id: String,
    pub module: String,
    pub timeouts: BridgeTimeouts,
    pub context: Map<String, Value>,
    pub credentials: Map<String, Value>,
}

/// 请求超时预算。本机扫描只受 `moduleSeconds` 整轮 deadline 约束, 出站请求另受
/// `externalRequestSeconds` 单次上限约束。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(from = "BridgeTimeoutsWire")]
pub struct BridgeTimeouts {
    #[serde(rename = "externalRequestSeconds")]
    pub external_request_seconds: f64,
    #[serde(rename = "moduleSeconds")]
    pub module_seconds: f64,
}

/// 线上形状: 除现行两个字段外兼容接受已退役的 `localScanSeconds` (C177) ——
/// 它从未被消费, 旧宿主 (升级替换与重启之间的旧进程) 仍会发送, 解析时丢弃、不校验;
/// 其余未知字段照常拒绝。
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct BridgeTimeoutsWire {
    #[serde(rename = "localScanSeconds", default)]
    _local_scan_seconds: Option<serde::de::IgnoredAny>,
    #[serde(rename = "externalRequestSeconds")]
    external_request_seconds: f64,
    #[serde(rename = "moduleSeconds")]
    module_seconds: f64,
}

impl From<BridgeTimeoutsWire> for BridgeTimeouts {
    fn from(wire: BridgeTimeoutsWire) -> Self {
        Self {
            external_request_seconds: wire.external_request_seconds,
            module_seconds: wire.module_seconds,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Diagnostic {
    pub code: String,
    pub category: String,
    pub stage: String,
    pub message: String,
    pub retryable: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct BridgeResponse {
    #[serde(rename = "schemaVersion")]
    pub schema_version: u8,
    #[serde(rename = "runId")]
    pub run_id: String,
    #[serde(rename = "generatedAt")]
    pub generated_at: String,
    pub status: ResponseStatus,
    pub artifact: Option<Value>,
    #[serde(rename = "credentialUpdates")]
    pub credential_updates: Vec<Value>,
    #[serde(rename = "credentialChallenges")]
    pub credential_challenges: Vec<Value>,
    pub diagnostics: Vec<Diagnostic>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ResponseStatus {
    Success,
    Partial,
    Error,
}

/// The explicit date/time window used by every local source in one refresh.
///
/// `chrono-tz` keeps the boundary calculation in the requested IANA timezone
/// instead of converting timestamps to the machine timezone in each adapter.
#[derive(Debug, Clone, PartialEq)]
pub struct CollectionWindow {
    pub timezone_name: String,
    pub timezone: Tz,
    pub now: DateTime<FixedOffset>,
    pub today: String,
    pub day_list: Vec<String>,
    pub cutoff_ts: f64,
    pub days: u32,
    day_start_millis: Vec<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WindowError {
    InvalidTimezone(String),
    InvalidNow(String),
    InvalidDays,
    /// 该时区在给定本地日期的午夜之后 24 小时内找不到任何合法本地时刻 (理论上不可达,
    /// 保留为显式错误而非 panic, 让 Bridge 以诊断而不是 BRIDGE_INTERNAL_PANIC 收尾)。
    MissingDayBoundary {
        timezone: String,
        date: String,
    },
}

impl fmt::Display for WindowError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidTimezone(value) => write!(f, "invalid timezone: {value}"),
            Self::InvalidNow(value) => write!(f, "invalid now: {value}"),
            Self::InvalidDays => write!(f, "days must be between 1 and 366"),
            Self::MissingDayBoundary { timezone, date } => {
                write!(f, "no local day boundary for {date} in {timezone}")
            }
        }
    }
}

impl std::error::Error for WindowError {}

/// 本地自然日起点 (C227)。多数时区取本地午夜; 若午夜落在夏令时跳变空档 (如
/// America/Santiago、Asia/Beirut、America/Havana 在 00:00 直接跳到 01:00), 午夜本身
/// 不存在, `from_local_datetime` 返回 `None`, 此时取空档结束后的首个合法本地时刻;
/// 午夜重叠 (回拨) 取较早一次, 与此前行为一致。按分钟向后探测, 上限 24 小时。
fn local_day_start(timezone: Tz, date: chrono::NaiveDate) -> Option<DateTime<Tz>> {
    let midnight = date.and_hms_opt(0, 0, 0)?;
    (0..24 * 60).find_map(|minutes| {
        let candidate = midnight.checked_add_signed(chrono::Duration::minutes(minutes))?;
        timezone.from_local_datetime(&candidate).earliest()
    })
}

impl CollectionWindow {
    pub fn from_context(context: &Map<String, Value>) -> Result<Self, WindowError> {
        let timezone_name = context
            .get("timezone")
            .and_then(Value::as_str)
            .unwrap_or("UTC")
            .to_owned();
        let timezone = Tz::from_str(&timezone_name)
            .map_err(|_| WindowError::InvalidTimezone(timezone_name.clone()))?;
        let days = context.get("days").and_then(Value::as_u64).unwrap_or(14);
        if !(1..=366).contains(&days) {
            return Err(WindowError::InvalidDays);
        }
        let now = match context.get("now").and_then(Value::as_str) {
            Some(value) => parse_now(value, timezone)?,
            None => Utc::now().fixed_offset(),
        };
        let local_now = now.with_timezone(&timezone);
        let today = local_now.format("%Y-%m-%d").to_string();
        let today_date = local_now.date_naive();
        let mut day_list = Vec::with_capacity(days as usize);
        for offset in (0..days).rev() {
            let date = today_date
                .checked_sub_signed(chrono::Duration::days(offset as i64))
                .expect("date range is bounded");
            day_list.push(date.format("%Y-%m-%d").to_string());
        }
        let oldest_date = today_date
            .checked_sub_signed(chrono::Duration::days(days as i64 - 1))
            .expect("date range is bounded");
        let mut day_start_millis = Vec::with_capacity(day_list.len() + 1);
        for index in 0..=days {
            let date = oldest_date
                .checked_add_signed(chrono::Duration::days(index as i64))
                .expect("date range is bounded");
            let boundary = local_day_start(timezone, date)
                .ok_or_else(|| WindowError::MissingDayBoundary {
                    timezone: timezone_name.clone(),
                    date: date.format("%Y-%m-%d").to_string(),
                })?
                .timestamp_millis();
            day_start_millis.push(boundary);
        }
        Ok(Self {
            timezone_name,
            timezone,
            now,
            today,
            day_list,
            cutoff_ts: now.timestamp() as f64 - (days as f64 + 1.0) * 86_400.0,
            days: days as u32,
            day_start_millis,
        })
    }

    pub fn day_index_of_millis(&self, timestamp_millis: i64) -> Option<usize> {
        self.day_start_millis
            .partition_point(|boundary| *boundary <= timestamp_millis)
            .checked_sub(1)
            .filter(|index| *index < self.day_list.len())
    }

    pub fn hour_of_millis(&self, timestamp_millis: i64) -> Option<usize> {
        let value = Utc.timestamp_millis_opt(timestamp_millis).single()?;
        Some(value.with_timezone(&self.timezone).hour() as usize)
    }

    pub fn epoch_from_iso(&self, value: &str) -> Option<i64> {
        parse_timestamp(value, self.timezone).map(|timestamp| timestamp.timestamp())
    }

    /// Millisecond-precision RFC3339 parsing dedicated to request-timing
    /// derivation (design/14 §4.2.11.2). Existing observation timestamps and
    /// legacy Codex request keys intentionally keep [`Self::epoch_from_iso`].
    pub fn epoch_millis_from_iso(&self, value: &str) -> Option<i64> {
        parse_timestamp(value, self.timezone).map(|timestamp| timestamp.timestamp_millis())
    }

    pub fn generated_at(&self) -> String {
        self.now
            .with_timezone(&self.timezone)
            .to_rfc3339_opts(SecondsFormat::Secs, true)
    }
}

fn parse_now(value: &str, timezone: Tz) -> Result<DateTime<FixedOffset>, WindowError> {
    parse_timestamp(value, timezone)
        .map(|value| value.fixed_offset())
        .ok_or_else(|| WindowError::InvalidNow(value.to_owned()))
}

/// RFC 3339 (可带小数秒) → UTC。C269: 共享给 provider / policy 的时间戳解析。
pub fn parse_rfc3339_utc(value: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(value)
        .ok()
        .map(|parsed| parsed.with_timezone(&Utc))
}

/// RFC 3339 或无时区 `YYYY-MM-DDTHH:MM:SS[.f]` (按给定时区解释, 取最早实例)。
pub fn parse_rfc3339_or_naive(value: &str, timezone: Tz) -> Option<DateTime<Utc>> {
    if let Some(parsed) = parse_rfc3339_utc(value) {
        return Some(parsed);
    }
    let naive = chrono::NaiveDateTime::parse_from_str(value, "%Y-%m-%dT%H:%M:%S%.f").ok()?;
    timezone
        .from_local_datetime(&naive)
        .earliest()
        .map(|value| value.with_timezone(&Utc))
}

/// RFC 3339 或无时区时间 (按 UTC 解释); 用于已约定 UTC 的 artifact 字段。
pub fn parse_rfc3339_or_naive_utc(value: &str) -> Option<DateTime<Utc>> {
    if let Some(parsed) = parse_rfc3339_utc(value) {
        return Some(parsed);
    }
    chrono::NaiveDateTime::parse_from_str(value, "%Y-%m-%dT%H:%M:%S%.f")
        .ok()
        .map(|naive| naive.and_utc())
}

fn parse_timestamp(value: &str, timezone: Tz) -> Option<DateTime<Utc>> {
    parse_rfc3339_or_naive(value, timezone)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub struct TokenTally {
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_creation: u64,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub cache_creation_1h: u64,
}

impl TokenTally {
    pub fn add_sample(&mut self, sample: &UsageSample<'_>) {
        self.input = self.input.saturating_add(sample.input);
        self.output = self.output.saturating_add(sample.output);
        self.cache_read = self.cache_read.saturating_add(sample.cache_read);
        self.cache_creation = self.cache_creation.saturating_add(sample.cache_creation);
        self.cache_creation_1h = self
            .cache_creation_1h
            .saturating_add(sample.cache_creation_1h.min(sample.cache_creation));
    }

    pub fn merge(&mut self, other: &Self) {
        self.input = self.input.saturating_add(other.input);
        self.output = self.output.saturating_add(other.output);
        self.cache_read = self.cache_read.saturating_add(other.cache_read);
        self.cache_creation = self.cache_creation.saturating_add(other.cache_creation);
        self.cache_creation_1h = self
            .cache_creation_1h
            .saturating_add(other.cache_creation_1h);
    }

    pub fn total(&self) -> u64 {
        self.input
            .saturating_add(self.output)
            .saturating_add(self.cache_read)
            .saturating_add(self.cache_creation)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub struct TokenBucket {
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_creation: u64,
    pub total: u64,
    /// cache_creation 中按 1 小时 TTL 写入的部分 (C107): Anthropic 对 5 分钟 / 1 小时
    /// 缓存写入分别按输入单价 1.25× / 2× 计费; 其余来源恒为 0, 序列化时省略。
    #[serde(default, skip_serializing_if = "is_zero")]
    pub cache_creation_1h: u64,
    /// 按计价类别拆分的份额 (TD-002): 例如峰谷价的 `peak`、>256K 分档的 `long`。
    /// 桶总量仍是全部 token; 份额是其中的子集, 计价时从总量扣除后按类别费率重算。
    /// 无分档价卡的模型保持空 map, 序列化时省略。
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub rate_splits: BTreeMap<String, TokenTally>,
}

fn is_zero(value: &u64) -> bool {
    *value == 0
}

impl TokenBucket {
    pub fn add(&mut self, input: u64, output: u64, cache_read: u64, cache_creation: u64) {
        self.input = self.input.saturating_add(input);
        self.output = self.output.saturating_add(output);
        self.cache_read = self.cache_read.saturating_add(cache_read);
        self.cache_creation = self.cache_creation.saturating_add(cache_creation);
        self.total = self.total.saturating_add(
            input
                .saturating_add(output)
                .saturating_add(cache_read)
                .saturating_add(cache_creation),
        );
    }

    /// 计入一条用量样本 (含 1 小时 TTL 缓存写入份额; C107)。
    pub fn add_sample(&mut self, sample: &UsageSample<'_>) {
        self.add_sample_classified(sample, None);
    }

    /// 计入一条样本, 并在指定计价类别下累计份额 (TD-002)。
    pub fn add_sample_classified(&mut self, sample: &UsageSample<'_>, rate_class: Option<&str>) {
        self.add(
            sample.input,
            sample.output,
            sample.cache_read,
            sample.cache_creation,
        );
        self.cache_creation_1h = self
            .cache_creation_1h
            .saturating_add(sample.cache_creation_1h.min(sample.cache_creation));
        if let Some(class) = rate_class {
            self.rate_splits
                .entry(class.to_owned())
                .or_default()
                .add_sample(sample);
        }
    }

    pub fn display_input(&self) -> u64 {
        self.input
            .saturating_add(self.cache_read)
            .saturating_add(self.cache_creation)
    }

    pub fn merge(&mut self, other: &Self) {
        self.input = self.input.saturating_add(other.input);
        self.output = self.output.saturating_add(other.output);
        self.cache_read = self.cache_read.saturating_add(other.cache_read);
        self.cache_creation = self.cache_creation.saturating_add(other.cache_creation);
        self.total = self.total.saturating_add(other.total);
        self.cache_creation_1h = self
            .cache_creation_1h
            .saturating_add(other.cache_creation_1h);
        for (class, tally) in &other.rate_splits {
            self.rate_splits
                .entry(class.clone())
                .or_default()
                .merge(tally);
        }
    }
}

/// A source-local usage sample that can be folded without touching the
/// filesystem, SQLite, network, or credential layers.
#[derive(Debug, Clone, Copy)]
pub struct UsageSample<'a> {
    pub timestamp_millis: i64,
    pub model: Option<&'a str>,
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_creation: u64,
    /// cache_creation 中按 1 小时 TTL 写入的部分 (C107); 来源未区分 TTL 时为 0。
    pub cache_creation_1h: u64,
    pub project: Option<&'a str>,
}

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

/// One request-granularity row emitted alongside the aggregate sample.
/// C260: 可序列化 —— ZCode 请求行按 SQLite 签名做侧缓存, 无变更时跳过全表扫描。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RequestRecord {
    pub key: String,
    pub timestamp_millis: i64,
    pub model: Option<String>,
    pub raw_model: Option<String>,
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

    pub fn push(&mut self, request: RequestRecord) {
        if request.timestamp_millis < self.cutoff_millis {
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

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ModelDelta {
    pub model: String,
    pub bucket: TokenBucket,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ProjectDelta {
    pub name: String,
    pub total: u64,
}

/// Derived, source-local aggregate persisted by the incremental cache. It
/// contains no raw lines, message text, credentials, or provider responses.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct UsageContribution {
    pub by_day: BTreeMap<String, TokenBucket>,
    /// Natural-month × model token buckets; powers the usage card's model
    /// breakdown tiers (本月 / 3 月 / 6 月) without per-day model payload.
    pub models_by_month: BTreeMap<String, BTreeMap<String, TokenBucket>>,
    pub models_today: Vec<ModelDelta>,
    pub projects_today: Vec<ProjectDelta>,
    pub hours: Vec<u64>,
    /// 日期 × 模型 token 桶, 只覆盖截至今日的最近 [`DETAIL_DAYS`] 天 (C070):
    /// 支撑工作台近 7 / 30 天与本月的真实模型构成与按桶计价。
    #[serde(default)]
    pub models_by_day: BTreeMap<String, BTreeMap<String, TokenBucket>>,
    /// 今日 小时 × 模型 token 桶 (C070): 支撑今日逐小时的构成 / 模型 / 费用走势。
    #[serde(default)]
    pub hour_models_today: BTreeMap<u8, BTreeMap<String, TokenBucket>>,
}

/// 逐日 × 模型明细保留的天数 (截至今日, 含今日; C070)。覆盖近 30 天与任意整月;
/// 更早的历史只保留月 × 模型粒度, 以控制增量缓存与 artifact 体积。
pub const DETAIL_DAYS: usize = 31;

/// Pure contribution builder used by local source adapters. The aggregate
/// crate remains responsible for final artifact shaping and pricing.
#[derive(Debug, Clone)]
pub struct UsageContributionBuilder {
    window: CollectionWindow,
    by_day: HashMap<usize, TokenBucket>,
    models_by_month: BTreeMap<String, BTreeMap<String, TokenBucket>>,
    models_today: HashMap<String, TokenBucket>,
    model_order: Vec<String>,
    projects_today: HashMap<String, u64>,
    project_order: Vec<String>,
    hours: [u64; 24],
    models_by_day: BTreeMap<String, BTreeMap<String, TokenBucket>>,
    hour_models_today: BTreeMap<u8, BTreeMap<String, TokenBucket>>,
    requests: RequestRowCollector,
}

impl UsageContributionBuilder {
    pub fn new(window: CollectionWindow) -> Self {
        let requests = RequestRowCollector::new(window.now.timestamp_millis());
        Self {
            window,
            by_day: HashMap::new(),
            models_by_month: BTreeMap::new(),
            models_today: HashMap::new(),
            model_order: Vec::new(),
            projects_today: HashMap::new(),
            project_order: Vec::new(),
            hours: [0; 24],
            models_by_day: BTreeMap::new(),
            hour_models_today: BTreeMap::new(),
            requests,
        }
    }

    /// Collect one request row beside the aggregate sample; see
    /// [`RequestRowCollector`] for retention and cap handling.
    pub fn record_request(&mut self, request: RequestRecord) {
        self.requests.push(request);
    }

    /// Take the request rows collected so far (newest first, capped).
    pub fn take_requests(&mut self) -> RequestRows {
        let empty = RequestRowCollector::new(self.window.now.timestamp_millis());
        std::mem::replace(&mut self.requests, empty).finish()
    }

    pub fn record(&mut self, sample: UsageSample<'_>) -> bool {
        let Some(day_index) = self.window.day_index_of_millis(sample.timestamp_millis) else {
            return false;
        };
        let model = sample
            .model
            .filter(|value| !value.is_empty())
            .unwrap_or("unknown");
        let rate_class =
            crate::pricing::rate_class_for(model, sample.timestamp_millis, sample.input);
        self.by_day
            .entry(day_index)
            .or_default()
            .add_sample_classified(&sample, rate_class);
        // 自然月 × 模型聚合覆盖全部样本 (不只今日), 供用量卡模型分档统计.
        if let Some(date) = self.window.day_list.get(day_index) {
            let month = &date[..7];
            self.models_by_month
                .entry(month.to_owned())
                .or_default()
                .entry(model.to_owned())
                .or_default()
                .add_sample_classified(&sample, rate_class);
            // 日期 × 模型只保留最近 DETAIL_DAYS 天 (C070)
            if day_index + DETAIL_DAYS >= self.window.day_list.len() {
                self.models_by_day
                    .entry(date.clone())
                    .or_default()
                    .entry(model.to_owned())
                    .or_default()
                    .add_sample_classified(&sample, rate_class);
            }
        }
        if day_index + 1 != self.window.day_list.len() {
            return true;
        }
        if !self.models_today.contains_key(model) {
            self.model_order.push(model.to_owned());
        }
        self.models_today
            .entry(model.to_owned())
            .or_default()
            .add_sample_classified(&sample, rate_class);
        if let Some(hour) = self.window.hour_of_millis(sample.timestamp_millis) {
            self.hours[hour] = self.hours[hour].saturating_add(
                sample
                    .input
                    .saturating_add(sample.output)
                    .saturating_add(sample.cache_read)
                    .saturating_add(sample.cache_creation),
            );
            self.hour_models_today
                .entry(hour as u8)
                .or_default()
                .entry(model.to_owned())
                .or_default()
                .add_sample_classified(&sample, rate_class);
        }
        if let Some(project) = sample.project.filter(|value| !value.is_empty()) {
            if !self.projects_today.contains_key(project) {
                self.project_order.push(project.to_owned());
            }
            let entry = self.projects_today.entry(project.to_owned()).or_default();
            *entry = entry.saturating_add(
                sample
                    .input
                    .saturating_add(sample.output)
                    .saturating_add(sample.cache_read)
                    .saturating_add(sample.cache_creation),
            );
        }
        true
    }

    pub fn merge_contribution(&mut self, contribution: &UsageContribution) -> bool {
        if contribution.hours.len() != self.hours.len() {
            return false;
        }
        let day_indexes = contribution
            .by_day
            .keys()
            .map(|day| {
                // C260: day_list 升序 —— 二分定位。
                self.window.day_list.binary_search(day).ok()
            })
            .collect::<Option<Vec<_>>>();
        let Some(day_indexes) = day_indexes else {
            return false;
        };
        // 新增明细与 by_day 同一校验口径, 且在任何合并前完成 (失败不留半合并状态)
        let detail_outside_window = contribution
            .models_by_day
            .keys()
            .any(|day| self.window.day_list.binary_search(day).is_err())
            || contribution
                .hour_models_today
                .keys()
                .any(|hour| usize::from(*hour) >= self.hours.len());
        if detail_outside_window {
            return false;
        }
        for ((_, bucket), day_index) in contribution.by_day.iter().zip(day_indexes) {
            self.by_day.entry(day_index).or_default().merge(bucket);
        }
        for (month, models) in &contribution.models_by_month {
            let month_entry = self.models_by_month.entry(month.clone()).or_default();
            for (model, bucket) in models {
                month_entry.entry(model.clone()).or_default().merge(bucket);
            }
        }
        for model in &contribution.models_today {
            if !self.models_today.contains_key(&model.model) {
                self.model_order.push(model.model.clone());
            }
            self.models_today
                .entry(model.model.clone())
                .or_default()
                .merge(&model.bucket);
        }
        for project in &contribution.projects_today {
            if !self.projects_today.contains_key(&project.name) {
                self.project_order.push(project.name.clone());
            }
            let entry = self.projects_today.entry(project.name.clone()).or_default();
            *entry = entry.saturating_add(project.total);
        }
        for (index, value) in contribution.hours.iter().enumerate() {
            self.hours[index] = self.hours[index].saturating_add(*value);
        }
        for (day, models) in &contribution.models_by_day {
            let day_entry = self.models_by_day.entry(day.clone()).or_default();
            for (model, bucket) in models {
                day_entry.entry(model.clone()).or_default().merge(bucket);
            }
        }
        for (hour, models) in &contribution.hour_models_today {
            let hour_entry = self.hour_models_today.entry(*hour).or_default();
            for (model, bucket) in models {
                hour_entry.entry(model.clone()).or_default().merge(bucket);
            }
        }
        true
    }

    pub fn contribution(&self) -> UsageContribution {
        UsageContribution {
            by_day: self
                .by_day
                .iter()
                .filter_map(|(day_index, bucket)| {
                    self.window
                        .day_list
                        .get(*day_index)
                        .cloned()
                        .map(|day| (day, bucket.clone()))
                })
                .collect::<BTreeMap<_, _>>(),
            models_by_month: self.models_by_month.clone(),
            models_today: self
                .model_order
                .iter()
                .filter_map(|model| {
                    self.models_today
                        .get(model)
                        .cloned()
                        .map(|bucket| ModelDelta {
                            model: model.clone(),
                            bucket,
                        })
                })
                .collect(),
            projects_today: self
                .project_order
                .iter()
                .filter_map(|name| {
                    self.projects_today
                        .get(name)
                        .copied()
                        .map(|total| ProjectDelta {
                            name: name.clone(),
                            total,
                        })
                })
                .collect(),
            hours: self.hours.to_vec(),
            models_by_day: self.models_by_day.clone(),
            hour_models_today: self.hour_models_today.clone(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct DailyUsage {
    pub date: String,
    /// 展示口径: 含缓存读取与缓存写入 (历史契约, 保持不变)。
    pub input: u64,
    pub output: u64,
    pub total: u64,
    /// 原始缓存读取 / 写入 (C070): 原始输入 = input − cacheRead − cacheCreation。
    #[serde(default)]
    pub cache_read: u64,
    #[serde(default)]
    pub cache_creation: u64,
}

/// 日期 × 模型 token 桶 (原始口径, 与 `AgentUsage.today` 同) 及采集端计价 (C070)。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DailyModelUsage {
    pub date: String,
    pub model: String,
    #[serde(flatten)]
    pub tokens: TokenBucket,
    pub cost_usd: Option<f64>,
    pub cache_savings_usd: Option<f64>,
}

/// 自然月 × 模型 token 桶及计价 (C070)。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MonthModelUsage {
    pub month: String,
    pub model: String,
    #[serde(flatten)]
    pub tokens: TokenBucket,
    pub cost_usd: Option<f64>,
    pub cache_savings_usd: Option<f64>,
}

/// 今日 小时 × 模型 token 桶及计价 (C070)。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct HourModelUsage {
    pub hour: u8,
    pub model: String,
    #[serde(flatten)]
    pub tokens: TokenBucket,
    pub cost_usd: Option<f64>,
    pub cache_savings_usd: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ModelUsage {
    pub model: String,
    pub total: u64,
    pub input: u64,
    pub output: u64,
    pub cost_usd: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ProjectUsage {
    pub name: String,
    pub total: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AgentUsage {
    pub id: String,
    pub name: String,
    pub status: String,
    pub note: String,
    pub quota: Option<Value>,
    pub today: TokenBucket,
    pub daily: Vec<DailyUsage>,
    #[serde(default)]
    pub models: std::collections::BTreeMap<String, u64>,
    #[serde(default)]
    pub model_months: BTreeMap<String, BTreeMap<String, u64>>,
    #[serde(default)]
    pub today_models: Vec<ModelUsage>,
    #[serde(default)]
    pub projects: Vec<ProjectUsage>,
    #[serde(default)]
    pub hours: Vec<u64>,
    pub today_cost_usd: Option<f64>,
    /// C070 工作台明细 (旧 artifact 缺失时为空, 工作台对应指标显示「—」)。
    #[serde(default)]
    pub daily_models: Vec<DailyModelUsage>,
    #[serde(default)]
    pub month_models: Vec<MonthModelUsage>,
    #[serde(default)]
    pub hour_models: Vec<HourModelUsage>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AgentUsageArtifact {
    #[serde(default)]
    pub schema_version: u8,
    #[serde(default)]
    pub module: String,
    pub generated_at: String,
    pub agents: Vec<AgentUsage>,
    pub services: Vec<Value>,
    pub total_cost_usd: Option<f64>,
}

/// 信息级诊断码 (T26): 用量历史台账不可用 (打开/迁移/读写失败) 属于新能力的
/// 降级路径, 该轮回退为「仅扫描贡献」的旧行为; 不应把 envelope 打成 Partial
/// (避免菜单栏把台账故障误报为采集故障)。
pub const LOCAL_HISTORY_STORE_UNAVAILABLE: &str = "LOCAL_HISTORY_STORE_UNAVAILABLE";

/// 信息级诊断码 (C198): 本机来源的说明性信息 (缓存自愈重建、会话副本取舍等),
/// 用量完整或少计可解释; 不改变 agent 状态, 不把 envelope 打成 Partial。
/// 真实 schema/读取故障仍为 `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE`。
pub const LOCAL_SOURCE_NOTICE: &str = "LOCAL_SOURCE_NOTICE";

/// 信息级诊断码 (design/14): 请求日志库打开/写入失败只跳过明细, 不影响聚合
/// artifact 与菜单栏刷新。
pub const LOCAL_REQUEST_LOG_UNAVAILABLE: &str = "LOCAL_REQUEST_LOG_UNAVAILABLE";

/// 全部信息级诊断码 (C200): 宿主 (mac `BridgeDiagnostic.informationalCodes`) 取 partial 状态说明时
/// 跳过这些码; 两侧清单由 `tests/fixtures/bridge/informational-diagnostics.json` 锁定。
pub const INFORMATIONAL_DIAGNOSTIC_CODES: &[&str] = &[
    LOCAL_HISTORY_STORE_UNAVAILABLE,
    LOCAL_SOURCE_NOTICE,
    LOCAL_REQUEST_LOG_UNAVAILABLE,
];

fn is_informational_diagnostic(code: &str) -> bool {
    INFORMATIONAL_DIAGNOSTIC_CODES.contains(&code)
}

pub fn response_status(has_artifact: bool, diagnostics: &[Diagnostic]) -> ResponseStatus {
    if !has_artifact {
        ResponseStatus::Error
    } else if diagnostics
        .iter()
        .any(|diagnostic| !is_informational_diagnostic(&diagnostic.code))
    {
        ResponseStatus::Partial
    } else {
        ResponseStatus::Success
    }
}

impl Diagnostic {
    pub fn new(
        code: impl Into<String>,
        category: impl Into<String>,
        stage: impl Into<String>,
        message: impl Into<String>,
        retryable: bool,
    ) -> Self {
        Self {
            code: code.into(),
            category: category.into(),
            stage: stage.into(),
            message: message.into(),
            retryable,
        }
    }
}

impl BridgeResponse {
    pub fn error(
        run_id: impl Into<String>,
        generated_at: impl Into<String>,
        diagnostic: Diagnostic,
    ) -> Self {
        Self {
            schema_version: BRIDGE_SCHEMA_VERSION,
            run_id: run_id.into(),
            generated_at: generated_at.into(),
            status: ResponseStatus::Error,
            artifact: None,
            credential_updates: Vec::new(),
            credential_challenges: Vec::new(),
            diagnostics: vec![diagnostic],
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{
        response_status, AgentUsageArtifact, CollectionWindow, Diagnostic, ResponseStatus,
        TokenBucket, UsageContributionBuilder, UsageSample, LOCAL_HISTORY_STORE_UNAVAILABLE,
        LOCAL_SOURCE_NOTICE,
    };
    use serde_json::{json, Map, Value};

    #[test]
    fn window_uses_requested_timezone_for_day_and_hour_boundaries() {
        let context: Map<String, Value> = serde_json::from_value(json!({
            "now": "2026-07-28T00:30:00Z",
            "timezone": "Asia/Shanghai",
            "days": 2
        }))
        .unwrap();
        let window = CollectionWindow::from_context(&context).unwrap();
        assert_eq!(window.today, "2026-07-28");
        assert_eq!(window.day_list, ["2026-07-27", "2026-07-28"]);
        assert_eq!(window.hour_of_millis(1_785_198_600_000), Some(8));
    }

    #[test]
    fn iso_millis_parser_keeps_subsecond_precision_while_epoch_from_iso_stays_seconds() {
        let context: Map<String, Value> = serde_json::from_value(json!({
            "now": "2026-07-28T00:30:00Z",
            "timezone": "UTC",
            "days": 1
        }))
        .unwrap();
        let window = CollectionWindow::from_context(&context).unwrap();
        let value = "2026-07-28T00:30:00.987Z";
        assert_eq!(window.epoch_from_iso(value), Some(1_785_198_600));
        assert_eq!(window.epoch_millis_from_iso(value), Some(1_785_198_600_987));
    }

    /// C227: 夏令时在午夜跳变的时区 (智利 2026-09-06、黎巴嫩 2026-03-29 的 00:00 直接跳到
    /// 01:00) 本地午夜不存在, 此前 `expect("timezone has a day boundary")` 让整轮采集
    /// 以 BRIDGE_INTERNAL_PANIC 收尾且窗口覆盖该日的两周内持续复现。现取空档结束后的
    /// 首个合法时刻作为当日起点, 边界单调递增, 跳变前后的样本仍落在正确的本地日期。
    #[test]
    fn window_survives_dst_gap_at_local_midnight() {
        for (timezone, now, gap_day, gap_end_utc_millis) in [
            // 2026-09-06 00:00 -04 不存在 → 01:00 -03 = 04:00Z
            (
                "America/Santiago",
                "2026-09-10T12:00:00-03:00",
                "2026-09-06",
                1_788_667_200_000_i64,
            ),
            // 2026-03-29 00:00 +02 不存在 → 01:00 +03 = 2026-03-28T22:00Z
            (
                "Asia/Beirut",
                "2026-04-01T12:00:00+03:00",
                "2026-03-29",
                1_774_735_200_000_i64,
            ),
        ] {
            let context: Map<String, Value> = serde_json::from_value(json!({
                "now": now,
                "timezone": timezone,
                "days": 14
            }))
            .unwrap();
            let window = CollectionWindow::from_context(&context)
                .unwrap_or_else(|error| panic!("{timezone}: {error}"));
            assert!(
                window
                    .day_start_millis
                    .windows(2)
                    .all(|pair| pair[0] < pair[1]),
                "{timezone}: day boundaries must be strictly increasing"
            );
            let gap_index = window
                .day_list
                .iter()
                .position(|day| day == gap_day)
                .unwrap_or_else(|| panic!("{timezone}: window must cover {gap_day}"));
            assert_eq!(
                window.day_index_of_millis(gap_end_utc_millis),
                Some(gap_index),
                "{timezone}: first valid instant after the gap starts {gap_day}"
            );
            assert_eq!(
                window.day_index_of_millis(gap_end_utc_millis - 1),
                Some(gap_index - 1),
                "{timezone}: the instant before the gap still belongs to the previous day"
            );
        }
    }

    fn request_at(key: &str, timestamp_millis: i64) -> super::RequestRecord {
        super::RequestRecord {
            key: key.to_owned(),
            timestamp_millis,
            model: None,
            raw_model: None,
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
        use super::{RequestRowCollector, REQUEST_LOG_MAX_PER_SOURCE};
        let now = 10_000_000_000_i64;
        let max = REQUEST_LOG_MAX_PER_SOURCE as i64;
        let mut collector = RequestRowCollector::new(now);
        // Newest rows arrive first: a buffer that stopped accepting at the hard
        // cap would keep them, but rows arriving later must not evict them.
        for offset in 0..(3 * max) {
            collector.push(request_at(&format!("k{offset}"), now - offset));
        }
        collector.push(request_at(
            "expired",
            super::request_log_cutoff_millis(now) - 1,
        ));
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
        assert_eq!(super::REQUEST_LOG_AGENT_IDS, expected.as_slice());
    }

    /// C200: 信息级诊断码清单与共享 fixture 一致 (mac 侧以同一 fixture 校验), 代表性故障码不在其中。
    #[test]
    fn informational_codes_match_the_shared_fixture() {
        let fixture: Value = serde_json::from_str(include_str!(
            "../../../../../tests/fixtures/bridge/informational-diagnostics.json"
        ))
        .unwrap();
        let listed = |key: &str| -> Vec<String> {
            fixture[key]
                .as_array()
                .unwrap()
                .iter()
                .map(|code| code.as_str().unwrap().to_owned())
                .collect()
        };
        let mut expected = listed("informational");
        expected.sort();
        let mut actual: Vec<String> = super::INFORMATIONAL_DIAGNOSTIC_CODES
            .iter()
            .map(|code| (*code).to_owned())
            .collect();
        actual.sort();
        assert_eq!(actual, expected);
        for code in listed("faults") {
            assert!(!super::is_informational_diagnostic(&code), "{code}");
        }
    }

    #[test]
    fn status_precedence_and_previous_retention_are_explicit() {
        assert_eq!(response_status(false, &[]), ResponseStatus::Error);
        assert_eq!(response_status(true, &[]), ResponseStatus::Success);
        let degrading = Diagnostic::new(
            "LOCAL_SOURCE_SCHEMA_INCOMPATIBLE",
            "local",
            "zcode",
            "schema 不兼容",
            true,
        );
        assert_eq!(
            response_status(true, std::slice::from_ref(&degrading)),
            ResponseStatus::Partial
        );
        // T26: 历史台账不可用是信息级降级, 不把 envelope 打成 Partial。
        let store_degraded = Diagnostic::new(
            LOCAL_HISTORY_STORE_UNAVAILABLE,
            "local",
            "history",
            "用量历史台账不可用, 本轮仅使用扫描结果",
            true,
        );
        assert_eq!(
            response_status(true, std::slice::from_ref(&store_degraded)),
            ResponseStatus::Success,
            "台账不可用不得触发 Partial"
        );
        // C198: 来源说明 (缓存自愈 / 副本取舍) 同为信息级, 不触发 Partial。
        let source_notice = Diagnostic::new(
            LOCAL_SOURCE_NOTICE,
            "local",
            "codex",
            "Codex 缓存文件格式异常, 已整体重建",
            false,
        );
        assert_eq!(
            response_status(true, std::slice::from_ref(&source_notice)),
            ResponseStatus::Success,
            "来源说明不得触发 Partial"
        );
        // 读取失败跳过整源不是说明: 仍为 Partial (C046 语义不随 C198 改变)。
        let io_degraded = Diagnostic::new(
            "LOCAL_SOURCE_IO_DEGRADED",
            "local",
            "grok",
            "本机 grok 会话读取失败, 已跳过该源",
            true,
        );
        assert_eq!(
            response_status(true, std::slice::from_ref(&io_degraded)),
            ResponseStatus::Partial
        );
        let mixed = [store_degraded, degrading];
        assert_eq!(
            response_status(true, &mixed),
            ResponseStatus::Partial,
            "信息级与致降级诊断并存时仍为 Partial"
        );
        let previous = json!({"agents": ["previous"]});
        assert_eq!(
            None::<Value>.or(Some(previous.clone())),
            Some(previous.clone())
        );
        assert_eq!(
            Some(json!({"agents": ["current"]})).or(Some(previous)),
            Some(json!({"agents": ["current"]}))
        );
    }

    #[test]
    fn artifact_fields_serialize_with_bridge_camel_case() {
        let bucket = TokenBucket {
            input: 1,
            output: 2,
            cache_read: 3,
            cache_creation: 4,
            cache_creation_1h: 0,
            total: 10,
            ..Default::default()
        };
        let encoded = serde_json::to_value(&bucket).unwrap();
        assert_eq!(encoded["cacheRead"], 3);
        assert_eq!(encoded["cacheCreation"], 4);
        assert!(encoded.get("cache_read").is_none());

        let artifact: AgentUsageArtifact = serde_json::from_value(json!({
            "schemaVersion": 1,
            "module": "agent-usage",
            "generatedAt": "2026-07-28T12:00:00+08:00",
            "agents": [],
            "services": [],
            "totalCostUsd": null
        }))
        .unwrap();
        assert_eq!(artifact.schema_version, 1);
        assert_eq!(
            serde_json::to_value(artifact).unwrap()["totalCostUsd"],
            Value::Null
        );
    }

    #[test]
    fn agent_usage_deserializes_legacy_artifacts_missing_optional_collections() {
        // 旧版/精简 artifact (如 UI 对拍 fixture) 可能省略模型月度与明细集合;
        // 反序列化必须宽容, 视图模型层按空集合处理.
        let artifact: AgentUsageArtifact = serde_json::from_value(json!({
            "schemaVersion": 1,
            "module": "agent-usage",
            "generatedAt": "2026-07-28T12:00:00+08:00",
            "agents": [{
                "id": "kimi-code-cli",
                "name": "Kimi Code CLI",
                "status": "ok",
                "note": "fixture",
                "quota": null,
                "today": {"input": 1, "output": 2, "cacheRead": 0, "cacheCreation": 0, "total": 3},
                "daily": [],
                "todayCostUsd": null
            }],
            "services": [],
            "totalCostUsd": null
        }))
        .unwrap();
        let agent = &artifact.agents[0];
        assert!(agent.models.is_empty());
        assert!(agent.model_months.is_empty());
        assert!(agent.today_models.is_empty());
        assert!(agent.projects.is_empty());
        assert!(agent.hours.is_empty());
    }

    #[test]
    fn contribution_builder_preserves_window_and_round_trip_contract() {
        let context: Map<String, Value> = serde_json::from_value(json!({
            "now": "2026-07-28T12:00:00+08:00",
            "timezone": "Asia/Shanghai",
            "days": 3
        }))
        .unwrap();
        let window = CollectionWindow::from_context(&context).unwrap();
        let today = chrono::DateTime::parse_from_rfc3339("2026-07-28T10:00:00+08:00")
            .unwrap()
            .timestamp_millis();
        let outside = chrono::DateTime::parse_from_rfc3339("2026-07-20T10:00:00+08:00")
            .unwrap()
            .timestamp_millis();
        let mut builder = UsageContributionBuilder::new(window.clone());
        assert!(builder.record(UsageSample {
            timestamp_millis: today,
            model: Some("gpt-5"),
            input: 10,
            output: 3,
            cache_read: 2,
            cache_creation: 1,
            cache_creation_1h: 0,
            project: Some("Bruce"),
        }));
        assert!(!builder.record(UsageSample {
            timestamp_millis: outside,
            model: Some("ignored"),
            input: 100,
            output: 100,
            cache_read: 100,
            cache_creation: 100,
            cache_creation_1h: 0,
            project: Some("ignored"),
        }));
        let contribution = builder.contribution();
        assert_eq!(contribution.by_day[&window.today].total, 16);
        assert_eq!(contribution.models_today[0].model, "gpt-5");
        assert_eq!(contribution.projects_today[0].name, "Bruce");
        assert_eq!(contribution.hours.iter().sum::<u64>(), 16);
        let encoded = serde_json::to_value(&contribution).unwrap();
        assert!(encoded.get("modelsToday").is_some());
        assert!(encoded.get("models_today").is_none());
        let decoded: super::UsageContribution = serde_json::from_value(encoded).unwrap();
        assert_eq!(decoded, contribution);

        let invalid = super::UsageContribution {
            hours: vec![1],
            ..contribution.clone()
        };
        assert!(!UsageContributionBuilder::new(window).merge_contribution(&invalid));
    }

    /// TD-002: Builder 在逐条样本处按时间窗与单请求 input 分类, 份额只占总量子集。
    #[test]
    fn contribution_builder_records_rate_class_splits() {
        let context: Map<String, Value> = serde_json::from_value(json!({
            "now": "2026-08-21T23:00:00Z",
            "timezone": "UTC",
            "days": 1
        }))
        .unwrap();
        let window = CollectionWindow::from_context(&context).unwrap();
        let mut builder = UsageContributionBuilder::new(window);
        for (timestamp, model, input) in [
            ("2026-08-21T08:00:00Z", "deepseek-v4-pro", 1_000),
            ("2026-08-21T20:00:00Z", "deepseek-v4-pro", 2_000),
            ("2026-08-21T09:00:00Z", "cline-pass/qwen3.7-plus", 300_000),
        ] {
            let millis = chrono::DateTime::parse_from_rfc3339(timestamp)
                .unwrap()
                .timestamp_millis();
            assert!(builder.record(UsageSample {
                timestamp_millis: millis,
                model: Some(model),
                input,
                output: 10,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
                project: None,
            }));
        }
        let contribution = builder.contribution();
        let deepseek = contribution
            .models_today
            .iter()
            .find(|model| model.model == "deepseek-v4-pro")
            .unwrap();
        assert_eq!(deepseek.bucket.input, 3_000);
        assert_eq!(
            deepseek.bucket.rate_splits["peak"].input, 1_000,
            "只有 08:00Z 样本进入峰值档"
        );
        let qwen = contribution
            .models_today
            .iter()
            .find(|model| model.model == "cline-pass/qwen3.7-plus")
            .unwrap();
        assert_eq!(qwen.bucket.rate_splits["long"].input, 300_000);
        assert_eq!(qwen.bucket.input, 300_000);
    }
}

/// 采集缓存根目录 (C265): Windows 使用 `%LOCALAPPDATA%\Bruce\collector-cache-v1`
/// (空/缺失回退 home 相对路径); 其他平台沿用历史上的 Application Support 目录。
pub fn default_cache_root(home: &Path) -> PathBuf {
    #[cfg(windows)]
    {
        let local_app_data = std::env::var("LOCALAPPDATA").ok();
        windows_cache_root(home, local_app_data.as_deref())
    }
    #[cfg(not(windows))]
    {
        home.join("Library/Application Support/Bruce/collector-cache-v1")
    }
}

/// Windows 缓存根 (注入 `LOCALAPPDATA` 供测试); 空白值按未设置处理。
#[cfg(windows)]
fn windows_cache_root(home: &Path, local_app_data: Option<&str>) -> PathBuf {
    let trimmed = local_app_data
        .map(str::trim)
        .filter(|value| !value.is_empty());
    match trimmed {
        Some(value) => PathBuf::from(value)
            .join("Bruce")
            .join("collector-cache-v1"),
        None => home
            .join("AppData")
            .join("Local")
            .join("Bruce")
            .join("collector-cache-v1"),
    }
}

#[cfg(test)]
mod cache_root_tests {
    #[cfg(not(windows))]
    #[test]
    fn default_cache_root_keeps_historical_layout_outside_windows() {
        assert_eq!(
            super::default_cache_root(std::path::Path::new("/Users/dev")),
            std::path::PathBuf::from(
                "/Users/dev/Library/Application Support/Bruce/collector-cache-v1",
            )
        );
    }

    #[cfg(windows)]
    #[test]
    fn windows_cache_root_prefers_non_empty_localappdata_env() {
        assert_eq!(
            super::windows_cache_root(
                std::path::Path::new("C:\\Users\\dev"),
                Some("C:\\Users\\dev\\AppData\\Local"),
            ),
            std::path::PathBuf::from("C:\\Users\\dev\\AppData\\Local\\Bruce\\collector-cache-v1")
        );
    }

    #[cfg(windows)]
    #[test]
    fn windows_cache_root_falls_back_to_home_when_env_missing_or_blank() {
        let expected =
            std::path::PathBuf::from("C:\\Users\\dev\\AppData\\Local\\Bruce\\collector-cache-v1");
        assert_eq!(
            super::windows_cache_root(std::path::Path::new("C:\\Users\\dev"), None),
            expected
        );
        assert_eq!(
            super::windows_cache_root(std::path::Path::new("C:\\Users\\dev"), Some("   ")),
            expected
        );
    }
}
