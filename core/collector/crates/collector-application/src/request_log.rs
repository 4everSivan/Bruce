#![deny(unsafe_code)]

//! Request-log persistence, replay guard and Bridge query artifact
//! (design/14, design/17; C053 split from `lib.rs`).

use super::paths;
use super::{source_path, LocalAgentResult, RunContext};
use collector_domain::pricing::{LongContextPricing, PeakPricing};
use collector_domain::{
    request_log_cutoff_millis, AgentUsage, ContributionUnit, Diagnostic, ModelPricing,
    PricingTable, RequestRecord, TimingSource, TokenBucket, TokenTally, UsageSample,
    LOCAL_REQUEST_LOG_UNAVAILABLE, LOCAL_SOURCE_NOTICE, REQUEST_LOG_AGENT_IDS,
    REQUEST_LOG_MAX_PER_SOURCE,
};
use collector_history::PriorRequestEvidence;
use collector_local::RequestDemand;
use collector_request_log::{
    RequestLogEntry, RequestLogFilter, RequestLogPage, RequestLogStore, RowDigest, SyncStamp,
    SyncUpdate,
};
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering;
use std::time::Instant;

/// 本轮向各来源要哪些请求行 (C317)。
///
/// 请求日志记着每个来源已写入到哪个版本: 口径未变且当日已全量重放过的来源只需给出之后的变化,
/// 其余 (首次写入、价卡或映射变化、跨日校准、库被替换) 须给出保留期内全部行。
pub(crate) struct RequestLogPlan {
    synced: std::collections::BTreeMap<String, String>,
}

impl RequestLogPlan {
    pub(crate) fn new(context: &RunContext<'_>, pricing: &PricingTable) -> Self {
        let synced = request_log_path(context)
            .filter(|path| path.is_file())
            .and_then(|path| RequestLogStore::open_read_only(&path).ok())
            .and_then(|store| store.synced_revisions(&sync_stamp(context, pricing)).ok())
            .unwrap_or_default();
        Self { synced }
    }

    pub(crate) fn demand(&self, agent_id: &str) -> RequestDemand<'_> {
        if !REQUEST_LOG_AGENT_IDS.contains(&agent_id) {
            return RequestDemand::Skip;
        }
        self.synced
            .get(agent_id)
            .map_or(RequestDemand::All, |revision| {
                RequestDemand::Since(revision)
            })
    }
}

fn request_log_path(context: &RunContext<'_>) -> Option<PathBuf> {
    let home = context
        .request
        .context
        .get("home")
        .and_then(Value::as_str)?;
    Some(source_path(
        context,
        "request_log_db",
        paths::resolve_request_log_path(Path::new(home)),
    ))
}

/// C340 (P0-04): 在本轮 `persist_request_logs()` 写入前，只读加载跨时刻流式观测单元及
/// 挂起待核销单元的既有请求级证据（含对应影子自然日附近 48 小时窗内的其他请求）。
///
/// 严格区分「升级前原始旧日志」与「升级后新建日志」：仅当 `request_log_sync.mapping < REQUEST_LOG_MAPPING_VERSION`
/// （或无 `request_log_sync` 记录）时才视为有效原始历史证据；升级后由新版生成的日志一律忽略，
/// 杜绝无证据轮次落盘的新日志在后续轮次误触发影子冲减。
pub(crate) fn load_prior_request_evidence(
    context: &RunContext<'_>,
    agent_id: &str,
    units: &[ContributionUnit],
    pending_scope: &[(String, String)],
) -> Vec<PriorRequestEvidence> {
    let mut keys = Vec::new();
    let mut min_ts = i64::MAX;
    let mut max_ts = i64::MIN;
    for unit in units {
        if unit.observation_points.is_empty() {
            continue;
        }
        if let Some(req_key) = unit.key.strip_prefix("k:") {
            keys.push(req_key.to_owned());
        }
        for &(ts, _) in &unit.observation_points {
            min_ts = min_ts.min(ts);
            max_ts = max_ts.max(ts);
        }
    }
    for (unit_key, shadow_date) in pending_scope {
        if let Some(req_key) = unit_key.strip_prefix("k:") {
            keys.push(req_key.to_owned());
        }
        if let Some(dt) = collector_domain::parse_rfc3339_utc(&format!("{shadow_date}T12:00:00Z")) {
            let ts = dt.timestamp_millis();
            min_ts = min_ts.min(ts);
            max_ts = max_ts.max(ts);
        }
    }
    if keys.is_empty() || min_ts > max_ts {
        return Vec::new();
    }
    let Some(path) = request_log_path(context).filter(|path| path.is_file()) else {
        return Vec::new();
    };
    let Ok(store) = RequestLogStore::open_read_only(&path) else {
        return Vec::new();
    };
    // 严格拒绝升级后由新版写入的 request_log，仅接受原始旧版日志作为历史证据。
    if store
        .agent_sync_mapping(agent_id)
        .ok()
        .flatten()
        .is_some_and(|mapping| mapping >= REQUEST_LOG_MAPPING_VERSION)
    {
        return Vec::new();
    }
    // 前后各扩展 48 小时覆盖任意旧时区偏移下的同日全部请求行。
    const MARGIN_MS: i64 = 48 * 3600 * 1000;
    let Ok(rows) = store.prior_requests_for_reconcile(
        agent_id,
        &keys,
        min_ts.saturating_sub(MARGIN_MS),
        max_ts.saturating_add(MARGIN_MS),
    ) else {
        return Vec::new();
    };
    rows.into_iter()
        .map(|row| {
            let mut bucket = TokenBucket::default();
            bucket.add(row.input, row.output, row.cache_read, row.cache_creation);
            bucket.cache_creation_1h = row.cache_creation_1h.min(row.cache_creation);
            PriorRequestEvidence {
                request_key: row.request_key,
                occurred_at: row.occurred_at,
                model: row.model,
                bucket,
            }
        })
        .collect()
}

fn sync_stamp(context: &RunContext<'_>, pricing: &PricingTable) -> SyncStamp {
    SyncStamp {
        pricing: request_log_pricing_fingerprint(pricing),
        mapping: REQUEST_LOG_MAPPING_VERSION,
        calibrated_on: context.window.today.clone(),
    }
}

/// Persist request-granularity rows after the aggregate scan and pricing table
/// are ready. Failure is informational: the request log is a rebuildable
/// side-channel and must never fail the artifact.
pub(crate) fn persist_request_logs(
    context: &RunContext<'_>,
    agents: &std::collections::BTreeMap<String, LocalAgentResult>,
    pricing: &PricingTable,
    diagnostics: &mut Vec<Diagnostic>,
) {
    let Some(path) = request_log_path(context) else {
        return;
    };
    let cutoff = request_log_cutoff_millis(context.window.now.timestamp_millis());
    // Shared aggregators also emit rows for agents outside the request-log
    // scope (CodeBuddy / DSH); only in-scope agents reach the store (C249).
    let in_scope: Vec<(&str, &LocalAgentResult)> = agents
        .iter()
        .filter(|(agent_id, _)| REQUEST_LOG_AGENT_IDS.contains(&agent_id.as_str()))
        .map(|(agent_id, result)| (agent_id.as_str(), result))
        .collect();
    let mut truncated_total = 0;
    for (agent_id, result) in &in_scope {
        if result.requests.truncated > 0 {
            truncated_total += result.requests.truncated;
            // design/14 §3.5.3: the cap keeps the newest rows; say how many
            // older ones were left out (informational, not a fault).
            diagnostics.push(Diagnostic::new(
                LOCAL_SOURCE_NOTICE,
                "local",
                *agent_id,
                format!(
                    "请求日志明细超过每源 {REQUEST_LOG_MAX_PER_SOURCE} 条上限, 已保留最近 \
                     {REQUEST_LOG_MAX_PER_SOURCE} 条, 未记录较早的 {} 条",
                    result.requests.truncated
                ),
                false,
            ));
        }
    }
    context
        .metrics
        .request_log_rows_truncated
        .store(truncated_total, Ordering::Release);
    // With nothing to write, still prune an existing store so expired detail
    // does not linger while every in-scope agent is idle; never create one.
    let rows_total: usize = in_scope
        .iter()
        .map(|(_, result)| result.requests.rows.len())
        .sum();
    let existed = path.is_file();
    if rows_total == 0 && !existed {
        return;
    }

    let started = Instant::now();
    let mut store = match RequestLogStore::open(&path) {
        Ok(store) => store,
        Err(error) => {
            diagnostics.push(Diagnostic::new(
                LOCAL_REQUEST_LOG_UNAVAILABLE,
                "local",
                "request-log",
                format!("请求日志写入失败, 已跳过本轮明细: {error}"),
                true,
            ));
            return;
        }
    };
    let migrated = store.migrated();
    let stamp = sync_stamp(context, pricing);
    let mut entries = Vec::new();
    let mut updates = Vec::with_capacity(in_scope.len());
    for (agent_id, result) in &in_scope {
        let requests = &result.requests;
        // C315: 来源给出全部行时只写与上次不同的行; 续读的来源给出的本来就是变化部分。
        let mut digest = None;
        if requests.base.is_some() || requests.rows.is_empty() {
            entries.extend(
                requests
                    .rows
                    .iter()
                    .map(|request| request_log_entry(agent_id, request, pricing)),
            );
        } else {
            // 摘要读不到只会多写, 不影响结果。
            let previous = store.row_digest(agent_id).unwrap_or_default();
            let current = RowDigest::of(&requests.rows, &stamp);
            entries.extend(
                current
                    .changed(&previous, &requests.rows)
                    .into_iter()
                    .map(|request| request_log_entry(agent_id, request, pricing)),
            );
            digest = (current != previous).then_some(current);
        }
        updates.push(SyncUpdate {
            agent_id: (*agent_id).to_owned(),
            base: requests.base.clone(),
            // 2026-12-22: 旧库刚迁移而该来源本轮没有行 (可能只是暂时读不到) 时不登记版本,
            // 下一轮仍要全量重放以补齐 timing_source 与 provider_id。
            revision: requests
                .revision
                .clone()
                .filter(|_| !(migrated && requests.rows.is_empty())),
            digest,
        });
    }
    // C260/C317: 没有要写的行时不重放; 仍执行一次保留期清理。
    let skip_replay = existed && !migrated && entries.is_empty();
    context
        .metrics
        .request_log_replay_skipped
        .store(usize::from(skip_replay), Ordering::Release);
    let result = store.merge_synced(&entries, cutoff, Some((&stamp, &updates)));
    let elapsed_ms = usize::try_from(started.elapsed().as_millis()).unwrap_or(usize::MAX);
    context
        .metrics
        .request_log_merge_ms
        .store(elapsed_ms, Ordering::Release);
    match result {
        Ok(outcome) => {
            context
                .metrics
                .request_log_rows_written
                .store(outcome.written, Ordering::Release);
            context
                .metrics
                .request_log_rows_pruned
                .store(outcome.pruned, Ordering::Release);
            // C317: 重放标记已并入请求日志库, 清理此前的旁路文件。
            let _ = fs::remove_file(legacy_replay_marker_path(&path));
        }
        Err(error) => diagnostics.push(Diagnostic::new(
            LOCAL_REQUEST_LOG_UNAVAILABLE,
            "local",
            "request-log",
            format!("请求日志写入失败, 已跳过本轮明细: {error}"),
            true,
        )),
    }
}

/// 从已落盘的 `request-log.sqlite` 只读聚合当日各 `(agent, model)` 的输出速率分子分母,
/// 回填至 `AgentUsage.today_models` (C334)。请求库缺失或无达标样本时静默跳过, 不影响主采集。
pub(crate) fn attach_today_model_speeds(context: &RunContext<'_>, agents: &mut [AgentUsage]) {
    let Some((start_ms, end_ms)) = context.window.today_millis_range() else {
        return;
    };
    let Some(path) = request_log_path(context).filter(|path| path.is_file()) else {
        return;
    };
    let Ok(store) = RequestLogStore::open_read_only(&path) else {
        return;
    };
    let Ok(speeds) = store.model_speed_aggregates(start_ms, end_ms) else {
        return;
    };
    if speeds.is_empty() {
        return;
    }
    for agent in agents {
        for item in &mut agent.today_models {
            let model_key = item.model.trim().to_ascii_lowercase();
            if let Some(agg) = speeds.get(&(agent.id.clone(), model_key)) {
                if agg.latency_ms > 0 && agg.output_tokens > 0 {
                    item.speed_output = Some(agg.output_tokens);
                    item.speed_latency_ms = Some(agg.latency_ms);
                }
            }
        }
    }
}

fn request_log_entry(
    agent_id: &str,
    request: &RequestRecord,
    pricing: &PricingTable,
) -> RequestLogEntry {
    let (cost_usd, pricing_model) = request_cost(pricing, request);
    RequestLogEntry {
        agent_id: agent_id.to_owned(),
        request_key: request.key.clone(),
        occurred_at: request.timestamp_millis,
        model: request.model.clone(),
        raw_model: request.raw_model.clone(),
        provider_id: request.provider_id.clone(),
        project: request.project.clone(),
        input: request.input,
        output: request.output,
        cache_read: request.cache_read,
        cache_creation: request.cache_creation,
        cache_creation_1h: request.cache_creation_1h,
        cost_usd,
        pricing_model,
        status_code: 200,
        fidelity: request.fidelity.clone(),
        latency_ms: request.timing.map(|timing| timing.latency_ms),
        first_token_ms: request.timing.and_then(|timing| timing.first_token_ms),
        timing_source: request.timing.map(|timing| timing.source),
    }
}

/// 「请求行 → `RequestLogEntry` 字段映射」的版本; 与已写入行的版本不同即全量重放。
///
/// 计价与模型解析的代码变化已由 [`request_log_pricing_fingerprint`] 的探针自动覆盖;
/// 只有改动映射 (如 status_code / fidelity / 延迟口径) 而计价结果不变时, 才需要手动递增。
/// 5 = C317 起版本随请求日志库保存 (此前 1–4 记在 `.replay.json`)。
const REQUEST_LOG_MAPPING_VERSION: u64 = 6;

/// 计价探针 (模型名, 发生时刻 ms, input, cache_creation_1h): 覆盖精确命中、大小写 /
/// 厂商前缀 / 日期后缀归一、峰谷时段、长上下文分档、1h 缓存写与未知模型。
pub(crate) const REQUEST_COST_PROBES: [(&str, i64, u64, u64); 14] = [
    ("claude-opus-5-5", 1_764_000_000_000, 12_000, 0),
    ("Claude-Opus-5-5", 1_764_000_000_000, 12_000, 0),
    ("anthropic/claude-sonnet-5-5", 1_764_000_000_000, 12_000, 0),
    ("claude-sonnet-5-5-20261101", 1_764_000_000_000, 12_000, 0),
    ("claude-haiku-5-5", 1_764_000_000_000, 12_000, 4_000),
    ("gpt-6.2-sol", 1_764_000_000_000, 12_000, 0),
    ("gpt-6.2-sol", 1_764_000_000_000, 400_000, 0),
    ("gemini-4-neon", 1_764_000_000_000, 400_000, 0),
    ("models/gemini-3.5-flash", 1_764_000_000_000, 12_000, 0),
    ("deepseek-chat", 1_764_000_000_000, 12_000, 0),
    ("deepseek-chat", 1_764_043_200_000, 12_000, 0),
    ("glm-5.3", 1_764_000_000_000, 300_000, 0),
    ("k3", 1_764_000_000_000, 12_000, 0),
    (
        "bruce-replay-probe-unknown-model",
        1_764_000_000_000,
        12_000,
        0,
    ),
];

/// 已写入行的计价指纹 = 价卡内容 + 计价逻辑探针结果 (C260)。
///
/// 价卡指纹只覆盖表内容; 升级后若归一 / 分档 / 计费公式代码变化而表不变, 仅凭它会
/// 继续跳过重放, 让近 30 天明细保留旧口径。这里对固定探针跑真实的 `request_cost`,
/// 把 (计价模型, 费用位模式) 折进指纹: 逻辑一变指纹即失配, 自动重放一次。
pub(crate) fn request_log_pricing_fingerprint(pricing: &PricingTable) -> u64 {
    let mut hash = pricing.fingerprint();
    for (model, timestamp_millis, input, cache_creation_1h) in REQUEST_COST_PROBES {
        let probe = RequestRecord {
            key: String::new(),
            timestamp_millis,
            model: Some(model.to_owned()),
            raw_model: Some(model.to_owned()),
            provider_id: None,
            project: None,
            input,
            output: 3_000,
            cache_read: 20_000,
            cache_creation: 1_000,
            cache_creation_1h,
            fidelity: String::new(),
            timing: None,
        };
        let (cost, pricing_model) = request_cost(pricing, &probe);
        fnv1a(
            &mut hash,
            pricing_model.as_deref().unwrap_or("-").as_bytes(),
        );
        fnv1a(
            &mut hash,
            &cost.map_or(u64::MAX, f64::to_bits).to_le_bytes(),
        );
    }
    // C339: 显式覆盖 peak_long 组合档关键费率公式（同输入异输出、缺省 10% cache_read 胜显式、
    // 显式 0.0 保留），保证旧库在同价卡同日升级后自动触发一次纠价重放。
    let peak_long_bucket = TokenBucket {
        input: 200_000,
        output: 10_000,
        cache_read: 100_000,
        total: 310_000,
        rate_splits: std::collections::BTreeMap::from([(
            "peak_long".to_owned(),
            TokenTally {
                input: 200_000,
                output: 10_000,
                cache_read: 100_000,
                ..Default::default()
            },
        )]),
        ..Default::default()
    };
    let synthetic_peak_long_rules = [
        ModelPricing {
            input_price_per_million: 0.40,
            output_price_per_million: 1.60,
            cache_read_price_per_million: Some(0.04),
            currency: "USD".to_owned(),
            note: None,
            cache_write_multiplier: None,
            cache_write_1h_multiplier: None,
            peak: Some(PeakPricing {
                input: 0.40,
                output: 3.00,
                cache_read: Some(0.08),
                start_minute_utc: 0,
                end_minute_utc: 720,
            }),
            long_context: Some(LongContextPricing {
                threshold: 128_000,
                input: 0.40,
                output: 5.00,
                cache_read: Some(0.12),
            }),
        },
        ModelPricing {
            input_price_per_million: 0.40,
            output_price_per_million: 1.60,
            cache_read_price_per_million: Some(0.04),
            currency: "USD".to_owned(),
            note: None,
            cache_write_multiplier: None,
            cache_write_1h_multiplier: None,
            peak: Some(PeakPricing {
                input: 1.20,
                output: 3.00,
                cache_read: None,
                start_minute_utc: 0,
                end_minute_utc: 720,
            }),
            long_context: Some(LongContextPricing {
                threshold: 128_000,
                input: 0.40,
                output: 5.00,
                cache_read: Some(0.04),
            }),
        },
        ModelPricing {
            input_price_per_million: 0.40,
            output_price_per_million: 1.60,
            cache_read_price_per_million: Some(0.0),
            currency: "USD".to_owned(),
            note: None,
            cache_write_multiplier: None,
            cache_write_1h_multiplier: None,
            peak: Some(PeakPricing {
                input: 1.20,
                output: 3.00,
                cache_read: Some(0.0),
                start_minute_utc: 0,
                end_minute_utc: 720,
            }),
            long_context: Some(LongContextPricing {
                threshold: 128_000,
                input: 0.80,
                output: 5.00,
                cache_read: Some(0.0),
            }),
        },
    ];
    for rule in &synthetic_peak_long_rules {
        let cost = pricing.calculate_cost(&peak_long_bucket, rule);
        let savings = pricing.calculate_cache_savings(&peak_long_bucket, rule);
        fnv1a(&mut hash, &cost.to_bits().to_le_bytes());
        fnv1a(&mut hash, &savings.to_bits().to_le_bytes());
    }
    hash
}

fn fnv1a(hash: &mut u64, bytes: &[u8]) {
    for byte in bytes {
        *hash ^= u64::from(*byte);
        *hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
}

/// C317 之前的重放标记旁路文件。
fn legacy_replay_marker_path(db: &Path) -> PathBuf {
    let mut name = db
        .file_name()
        .map(|name| name.to_os_string())
        .unwrap_or_default();
    name.push(".replay.json");
    db.with_file_name(name)
}

/// Read-only request-log page for the `request-log` Bridge module.
pub fn query_request_log_artifact(
    request: &collector_domain::BridgeRequest,
    generated_at: &str,
) -> Result<Value, Diagnostic> {
    let context = &request.context;
    let home = context
        .get("home")
        .and_then(Value::as_str)
        .filter(|home| !home.is_empty())
        .ok_or_else(|| invalid_request("请求日志查询需要 home"))?;
    let start = context
        .get("start")
        .and_then(Value::as_i64)
        .ok_or_else(|| invalid_request("请求日志查询需要 start"))?;
    let end = context
        .get("end")
        .and_then(Value::as_i64)
        .ok_or_else(|| invalid_request("请求日志查询需要 end"))?;
    if end < start || end.saturating_sub(start) > 31 * 24 * 60 * 60 * 1000 {
        return Err(invalid_request("请求日志时间范围无效或超过 31 天"));
    }
    let page = context.get("page").and_then(Value::as_u64).unwrap_or(0);
    let page_size = context
        .get("pageSize")
        .and_then(Value::as_u64)
        .unwrap_or(50);
    if page > 1000 || page_size == 0 || page_size > 200 {
        return Err(invalid_request("请求日志分页参数无效"));
    }
    let agent_ids = match context.get("agentIds") {
        None => Vec::new(),
        Some(Value::Array(values)) if values.len() <= 32 => values
            .iter()
            .map(|value| {
                value
                    .as_str()
                    .filter(|value| REQUEST_LOG_AGENT_IDS.contains(value))
                    .map(str::to_owned)
                    .ok_or_else(|| invalid_request("请求日志 agentIds 无效"))
            })
            .collect::<Result<Vec<_>, _>>()?,
        Some(_) => return Err(invalid_request("请求日志 agentIds 无效")),
    };
    let model = context
        .get("model")
        .and_then(Value::as_str)
        .filter(|model| !model.is_empty())
        .map(str::to_owned);
    if model.as_ref().is_some_and(|model| model.len() > 128) {
        return Err(invalid_request("请求日志 model 过长"));
    }
    let status = match context.get("status") {
        None => None,
        Some(value) => {
            let value = value
                .as_u64()
                .and_then(|value| u16::try_from(value).ok())
                .filter(|value| (100..=599).contains(value))
                .ok_or_else(|| invalid_request("请求日志 status 无效"))?;
            Some(value)
        }
    };
    let path = context
        .get("paths")
        .and_then(Value::as_object)
        .and_then(|paths| paths.get("request_log_db"))
        .and_then(Value::as_str)
        .map(PathBuf::from)
        .unwrap_or_else(|| paths::resolve_request_log_path(Path::new(home)));
    if !path.is_file() {
        return Ok(json!({
            "schemaVersion": 1,
            "module": "request-log",
            "generatedAt": generated_at,
            "total": 0,
            "page": page,
            "pageSize": page_size,
            "summary": {
                "tokens": 0,
                "costUsd": 0.0,
                "avgTokens": 0,
                "pricedRequestCount": 0,
                "unpricedRequestCount": 0
            },
            "stats": { "providers": [], "models": [] },
            "models": [],
            "entries": [],
            "notice": "请求日志库尚未生成"
        }));
    }
    let store = RequestLogStore::open_read_only(&path).map_err(|error| {
        Diagnostic::new(
            "REQUEST_LOG_UNAVAILABLE",
            "local",
            "request-log",
            format!("请求日志库不可用: {error}"),
            true,
        )
    })?;
    let result = store
        .query(&RequestLogFilter {
            start,
            end,
            agent_ids,
            model,
            status,
            page: page as u32,
            page_size: page_size as u32,
        })
        .map_err(|error| {
            Diagnostic::new(
                "REQUEST_LOG_QUERY_FAILED",
                "local",
                "request-log",
                format!("请求日志查询失败: {error}"),
                true,
            )
        })?;
    let RequestLogPage {
        total,
        tokens,
        cost_usd,
        avg_tokens,
        priced_request_count,
        unpriced_request_count,
        models,
        stats,
        entries,
    } = result;
    let entries = entries
        .into_iter()
        .map(|entry| {
            json!({
                "requestId": entry.request_key,
                "agentId": entry.agent_id,
                "model": entry.model,
                "rawModel": entry.raw_model,
                "providerId": entry.provider_id,
                "occurredAt": entry.occurred_at,
                "input": entry.input,
                "output": entry.output,
                "cacheRead": entry.cache_read,
                "cacheCreation": entry.cache_creation,
                "cacheCreation1h": entry.cache_creation_1h,
                "costUsd": entry.cost_usd,
                "pricingModel": entry.pricing_model,
                "statusCode": entry.status_code,
                "project": entry.project,
                "fidelity": entry.fidelity,
                "latencyMs": entry.latency_ms,
                "firstTokenMs": entry.first_token_ms,
                "timingSource": entry.timing_source.map(TimingSource::as_str)
            })
        })
        .collect::<Vec<_>>();
    Ok(json!({
        "schemaVersion": 1,
        "module": "request-log",
        "generatedAt": generated_at,
        "total": total,
        "page": page,
        "pageSize": page_size,
        "summary": {
            "tokens": tokens,
            "costUsd": cost_usd,
            "avgTokens": avg_tokens,
            "pricedRequestCount": priced_request_count,
            "unpricedRequestCount": unpriced_request_count
        },
        "stats": stats,
        "models": models,
        "entries": entries
    }))
}

fn invalid_request(message: &str) -> Diagnostic {
    Diagnostic::new(
        "BRIDGE_INVALID_REQUEST",
        "protocol",
        "request",
        message,
        false,
    )
}

pub(crate) fn request_cost(
    pricing: &PricingTable,
    request: &RequestRecord,
) -> (Option<f64>, Option<String>) {
    let Some(model) = request.model.as_deref().filter(|model| !model.is_empty()) else {
        return (None, None);
    };
    let Some((pricing_key, price)) = pricing.resolve_with_key(model) else {
        return (None, None);
    };
    let sample = UsageSample {
        timestamp_millis: request.timestamp_millis,
        model: Some(model),
        input: request.input,
        output: request.output,
        cache_read: request.cache_read,
        cache_creation: request.cache_creation,
        cache_creation_1h: request.cache_creation_1h,
        project: request.project.as_deref(),
    };
    // C253: 用请求级价卡分类，`context.pricingCatalog` 热更新的峰谷/长上下文档才生效。
    let rate_class = pricing.rate_class(model, request.timestamp_millis, request.input);
    let mut bucket = TokenBucket::default();
    bucket.add_sample_classified(&sample, rate_class);
    (
        Some(pricing.calculate_cost(&bucket, &price)),
        Some(pricing_key),
    )
}
