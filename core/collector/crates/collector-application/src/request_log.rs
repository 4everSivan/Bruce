#![deny(unsafe_code)]

//! Request-log persistence, replay guard and Bridge query artifact
//! (design/14, design/17; C053 split from `lib.rs`).

use super::paths;
use super::{source_path, LocalAgentResult, RunContext};
use collector_domain::{
    request_log_cutoff_millis, Diagnostic, PricingTable, RequestRecord, TimingSource, TokenBucket,
    UsageSample, LOCAL_REQUEST_LOG_UNAVAILABLE, LOCAL_SOURCE_NOTICE, REQUEST_LOG_AGENT_IDS,
    REQUEST_LOG_MAX_PER_SOURCE,
};
use collector_request_log::{RequestLogEntry, RequestLogFilter, RequestLogPage, RequestLogStore};
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering;
use std::time::Instant;

/// Persist request-granularity rows after the aggregate scan and pricing table
/// are ready. Failure is informational: the request log is a rebuildable
/// side-channel and must never fail the artifact.
pub(crate) fn persist_request_logs(
    context: &RunContext<'_>,
    agents: &std::collections::BTreeMap<String, LocalAgentResult>,
    pricing: &PricingTable,
    diagnostics: &mut Vec<Diagnostic>,
) {
    let Some(home) = context.request.context.get("home").and_then(Value::as_str) else {
        return;
    };
    let path = source_path(
        context,
        "request_log_db",
        paths::resolve_request_log_path(Path::new(home)),
    );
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

    // C260/C273: 请求行内容与价卡指纹均与上次落盘一致时, 近 30 天明细无需重新计价
    // 重放 (每轮 20 万行的定价 + clone + upsert); 仍打开库执行一次保留期清理。
    // 2026-12-22: open 可能把 v1/v2 库迁移到 v3; 迁移必须强制重放补齐 timing_source
    // 与 provider_id, 即使 .replay.json 仍然匹配 (例如用户恢复旧库备份但保留了标记)。
    let source_signature = request_log_source_signature(&in_scope);
    let pricing_fingerprint = request_log_pricing_fingerprint(pricing);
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
    let skip_replay =
        existed && !migrated && replay_marker_matches(&path, source_signature, pricing_fingerprint);
    context
        .metrics
        .request_log_replay_skipped
        .store(usize::from(skip_replay), Ordering::Release);

    let mut entries = Vec::new();
    if !skip_replay {
        for (agent_id, result) in &in_scope {
            for request in &result.requests.rows {
                let (cost_usd, pricing_model) = request_cost(pricing, request);
                entries.push(RequestLogEntry {
                    agent_id: (*agent_id).to_owned(),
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
                });
            }
        }
    }
    let result = store.merge(&entries, cutoff);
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
            if !skip_replay && !(migrated && entries.is_empty()) {
                write_replay_marker(&path, source_signature, pricing_fingerprint);
            }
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

/// C260: 请求日志重放标记的 schema 版本; 版本不符时保守重放。
///
/// 计价与模型解析的代码变化已由 [`request_log_pricing_fingerprint`] 的探针自动覆盖;
/// 只有改动「请求行 → `RequestLogEntry` 的字段映射」(如 status_code / fidelity /
/// 延迟口径) 而计价结果不变时, 才需要手动递增本常量强制重放一次。
///
/// C273: 2 = 来源签名改为请求行内容签名 (旧形状标记自动失效, 升级后重放一次)。
/// 2026-12-22: 3 = 计时来源 timing_source 纳入映射与签名。
/// 2026-12-22: 4 = provider_id 纳入映射与签名。
pub(crate) const REQUEST_LOG_REPLAY_SCHEMA_VERSION: u64 = 4;

/// C272: 重放标记读写的尝试次数与退避。Windows 上 Defender / 索引器会短暂占用
/// 刚写入的文件, 单次失败不应让标记丢失或让本轮误判为需要重放。
const REPLAY_MARKER_ATTEMPTS: usize = 3;
const REPLAY_MARKER_RETRY_DELAY: std::time::Duration = std::time::Duration::from_millis(15);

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

/// C260 重放标记的计价指纹 = 价卡内容 + 计价逻辑探针结果。
///
/// 价卡指纹只覆盖表内容; 升级后若归一 / 分档 / 计费公式代码变化而表不变, 仅凭它会
/// 继续跳过重放, 让近 30 天明细保留旧口径。这里对固定探针跑真实的 `request_cost`,
/// 把 (计价模型, 费用位模式) 折进指纹: 逻辑一变标记即失配, 自动重放一次。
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
    hash
}

/// C273: 范围内请求行的内容签名 (agent 集合 / found / 截断数 / 每行业务字段)。
///
/// 直接覆盖真正要落库的内容: 来源未变时签名稳定; 行数不变但 Token / 模型 / 耗时
/// 等数值就地变化时签名也会失配, 因此跳过判定不再依赖 cache 事件计数, 不会被
/// Windows 共享缓存目录上的瞬时读取失败 / 校验失败 / 删除误判为「来源已变化」。
fn request_log_source_signature(in_scope: &[(&str, &LocalAgentResult)]) -> u64 {
    let mut hash = 0xcbf2_9ce4_8422_2325_u64;
    for (agent_id, result) in in_scope {
        fnv1a_text(&mut hash, agent_id);
        fnv1a(&mut hash, &[u8::from(result.found)]);
        fnv1a(
            &mut hash,
            &(result.requests.rows.len() as u64).to_le_bytes(),
        );
        fnv1a(&mut hash, &result.requests.truncated.to_le_bytes());
        for row in &result.requests.rows {
            fnv1a_text(&mut hash, &row.key);
            fnv1a(&mut hash, &row.timestamp_millis.to_le_bytes());
            for text in [
                row.model.as_deref(),
                row.raw_model.as_deref(),
                row.project.as_deref(),
                row.provider_id.as_deref(),
            ] {
                fnv1a_option_text(&mut hash, text);
            }
            for value in [
                row.input,
                row.output,
                row.cache_read,
                row.cache_creation,
                row.cache_creation_1h,
            ] {
                fnv1a(&mut hash, &value.to_le_bytes());
            }
            fnv1a_text(&mut hash, &row.fidelity);
            match row.timing {
                Some(timing) => {
                    fnv1a(&mut hash, &[1]);
                    fnv1a_text(&mut hash, timing.source.as_str());
                    fnv1a(&mut hash, &timing.latency_ms.to_le_bytes());
                    match timing.first_token_ms {
                        Some(value) => {
                            fnv1a(&mut hash, &[1]);
                            fnv1a(&mut hash, &value.to_le_bytes());
                        }
                        None => fnv1a(&mut hash, &[0]),
                    }
                }
                None => fnv1a(&mut hash, &[0]),
            }
        }
    }
    hash
}

/// 长度前缀的文本哈希: 避免相邻字段串接造成跨字段碰撞。
fn fnv1a_text(hash: &mut u64, text: &str) {
    fnv1a(hash, &(text.len() as u64).to_le_bytes());
    fnv1a(hash, text.as_bytes());
}

fn fnv1a_option_text(hash: &mut u64, text: Option<&str>) {
    match text {
        Some(text) => {
            fnv1a(hash, &[1]);
            fnv1a_text(hash, text);
        }
        None => fnv1a(hash, &[0]),
    }
}

fn fnv1a(hash: &mut u64, bytes: &[u8]) {
    for byte in bytes {
        *hash ^= u64::from(*byte);
        *hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
}

fn replay_marker_path(db: &Path) -> PathBuf {
    let mut name = db
        .file_name()
        .map(|name| name.to_os_string())
        .unwrap_or_default();
    name.push(".replay.json");
    db.with_file_name(name)
}

pub(crate) fn replay_marker_matches(
    db: &Path,
    source_signature: u64,
    pricing_fingerprint: u64,
) -> bool {
    let path = replay_marker_path(db);
    let mut body = None;
    for attempt in 0..REPLAY_MARKER_ATTEMPTS {
        match fs::read_to_string(&path) {
            Ok(content) => {
                body = Some(content);
                break;
            }
            // 首次运行或标记被清理是正常状态, 不重试。
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return false,
            Err(_) if attempt + 1 == REPLAY_MARKER_ATTEMPTS => return false,
            // C272: Windows 上刚写完的标记可能被 Defender / 索引器瞬时占用。
            Err(_) => std::thread::sleep(REPLAY_MARKER_RETRY_DELAY),
        }
    }
    let Some(body) = body else {
        return false;
    };
    let Ok(value) = serde_json::from_str::<Value>(&body) else {
        return false;
    };
    value.get("schema_version").and_then(Value::as_u64) == Some(REQUEST_LOG_REPLAY_SCHEMA_VERSION)
        && value.get("source_signature").and_then(Value::as_u64) == Some(source_signature)
        && value.get("pricing_fingerprint").and_then(Value::as_u64) == Some(pricing_fingerprint)
}

pub(crate) fn write_replay_marker(db: &Path, source_signature: u64, pricing_fingerprint: u64) {
    let marker = replay_marker_path(db);
    let Some(parent) = marker.parent() else {
        return;
    };
    if fs::create_dir_all(parent).is_err() {
        return;
    }
    let body = json!({
        "schema_version": REQUEST_LOG_REPLAY_SCHEMA_VERSION,
        "source_signature": source_signature,
        "pricing_fingerprint": pricing_fingerprint,
    });
    // C272: 先写临时文件再 rename 原子替换, 覆盖写遇到瞬时占用时退避重试;
    // 标记只是跳过提示, 最终失败最多导致下一轮重放, 不计诊断。
    let body = body.to_string();
    for attempt in 0..REPLAY_MARKER_ATTEMPTS {
        if write_replay_marker_once(&marker, &body) {
            return;
        }
        if attempt + 1 < REPLAY_MARKER_ATTEMPTS {
            std::thread::sleep(REPLAY_MARKER_RETRY_DELAY);
        }
    }
}

fn write_replay_marker_once(marker: &Path, body: &str) -> bool {
    let mut name = marker
        .file_name()
        .map(|name| name.to_os_string())
        .unwrap_or_default();
    name.push(format!(".tmp-{}", std::process::id()));
    let temp = marker.with_file_name(name);
    if fs::write(&temp, body).is_err() {
        let _ = fs::remove_file(&temp);
        return false;
    }
    // rename 让并发读者只看到完整标记; Windows 上可原子覆盖已存在的目标。
    if fs::rename(&temp, marker).is_err() {
        let _ = fs::remove_file(&temp);
        return false;
    }
    true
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
