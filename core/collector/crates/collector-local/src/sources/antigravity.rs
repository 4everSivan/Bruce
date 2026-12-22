//! Antigravity (CLI + IDE) local usage source.
//!
//! Both products write the same layout under `~/.gemini`:
//! `brain/<session>/.system_generated/logs/transcript_full.jsonl`.
//! Only completed PLANNER_RESPONSE rows with exact counters are imported.
//! Token semantics match the source: input excludes cache, output already
//! includes thinking; never subtract cache or add reasoning again.

use super::super::{
    read_bounded_line, trim_line_end, ScanStats, MAX_JSONL_RECORD_BYTES, READ_BUFFER_BYTES,
};
use super::{finish, SourceScan, SourceScanError};
use crate::cache_util::{file_identity, load_json_cache, write_json_atomic, CacheLoad};
use crate::sqlite_cache::SqliteSignature;
use collector_domain::{
    CollectionWindow, RequestRecord, RequestTiming, UsageContributionBuilder, UsageSample,
};
use collector_runtime::CancellationToken;
use rusqlite::{params_from_iter, types::Value as SqlValue, Connection, OpenFlags};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashMap};
use std::fs::{self, File};
use std::io::BufReader;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const ANTIGRAVITY_CACHE_VERSION: u32 = 3;
const TRANSCRIPT_RELATIVE: &str = ".system_generated/logs/transcript_full.jsonl";
const KIND_USER: u8 = 1;
const KIND_PLANNER: u8 = 2;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
struct CachedStep {
    step: u64,
    kind: u8,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    status: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    timestamp: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    model: Option<String>,
    /// Parsed `Model Selection` display name from USER_INPUT; content is never stored.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    selection: Option<String>,
    #[serde(default, skip_serializing_if = "is_zero")]
    input: u64,
    #[serde(default, skip_serializing_if = "is_zero")]
    output: u64,
    #[serde(default, skip_serializing_if = "is_zero")]
    cache_read: u64,
    #[serde(default, skip_serializing_if = "is_zero")]
    cache_creation: u64,
}

fn is_zero(value: &u64) -> bool {
    *value == 0
}

#[derive(Debug, Serialize, Deserialize)]
struct CacheEntry {
    version: u32,
    mtime_ns: u64,
    size: u64,
    /// C258: 时区影响 ISO 时间戳换算，必须进缓存身份；切时区时整体重建。
    #[serde(default)]
    timezone: String,
    #[serde(default)]
    device: u64,
    #[serde(default)]
    inode: u64,
    steps: Vec<CachedStep>,
}

/// 写缓存时借用 steps，避免为了落盘再 clone 一整份步骤列表 (C258)。
#[derive(Serialize)]
struct CacheEntryRef<'a> {
    version: u32,
    mtime_ns: u64,
    size: u64,
    timezone: &'a str,
    device: u64,
    inode: u64,
    steps: &'a [CachedStep],
}

struct MergedStep {
    step: CachedStep,
    root_index: usize,
}

struct SessionData {
    steps: BTreeMap<u64, MergedStep>,
    project: Option<String>,
    native_db: Option<PathBuf>,
    /// C258: native_db 对应的最大 step 序号 —— 多根合并时取 step 更新的一方。
    native_step: Option<u64>,
    copies: usize,
    conflict: bool,
}

fn antigravity_timing(value: Option<&NativeTiming>) -> Option<RequestTiming> {
    let value = value?;
    RequestTiming::native(value.latency_ms, Some(value.first_token_ms))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
struct NativeTiming {
    first_token_ms: i64,
    latency_ms: i64,
}

const NATIVE_TIMING_CACHE_VERSION: u32 = 1;

#[derive(Debug, Serialize, Deserialize)]
struct NativeTimingCache {
    version: u32,
    signature: SqliteSignature,
    /// Positive results and known-negative (`None`) per step for this signature.
    timings: BTreeMap<u64, Option<NativeTiming>>,
}

fn native_timing_cache_path(cache_dir: &Path, native_db: &Path) -> PathBuf {
    let mut hasher = Sha256::new();
    hasher.update(b"bruce-antigravity-timing-v1\0");
    hasher.update(native_db.to_string_lossy().as_bytes());
    cache_dir.join(format!("timing-{:x}.json", hasher.finalize()))
}

/// 2026-12-22: 原生计时随 transcript 缓存一起持久化, 避免每次前台观测
/// 重开所有 DONE 会话的 native 库。签名未变时直接复用正/负结果; 签名变化时
/// 保留已有正计时, 只重查缺失或此前为负的 step; native 库不可读时保留旧缓存。
fn read_native_timing_cached(
    path: &Path,
    wanted_steps: &[u64],
    cache_dir: &Path,
    cancellation: &CancellationToken,
) -> Result<BTreeMap<u64, Option<NativeTiming>>, SourceScanError> {
    let mut result = BTreeMap::new();
    if wanted_steps.is_empty() {
        return Ok(result);
    }
    let cache_path = native_timing_cache_path(cache_dir, path);
    let signature = SqliteSignature::from_path(path).ok();
    let cached = match load_json_cache::<NativeTimingCache>(&cache_path) {
        CacheLoad::Entry(entry) if entry.version == NATIVE_TIMING_CACHE_VERSION => Some(*entry),
        _ => None,
    };
    let Some(signature) = signature else {
        // Unreadable native DB: keep whatever positive timing was cached.
        if let Some(cache) = cached {
            for step in wanted_steps {
                if let Some(Some(timing)) = cache.timings.get(step) {
                    result.insert(*step, Some(*timing));
                }
            }
        }
        return Ok(result);
    };
    let cache_matches = cached
        .as_ref()
        .is_some_and(|cache| cache.signature == signature);
    let mut merged: BTreeMap<u64, Option<NativeTiming>> = BTreeMap::new();
    if let Some(cache) = cached {
        for (step, timing) in cache.timings {
            if cache_matches || timing.is_some() {
                merged.insert(step, timing);
            }
        }
    }
    let missing: Vec<u64> = wanted_steps
        .iter()
        .copied()
        .filter(|step| !merged.contains_key(step))
        .collect();
    if !missing.is_empty() {
        let fetched = read_native_timing(path, &missing, cancellation)?;
        for step in missing {
            merged.insert(step, fetched.get(&step).copied());
        }
    }
    for step in wanted_steps {
        if let Some(timing) = merged.get(step) {
            result.insert(*step, *timing);
        }
    }
    if !cache_matches {
        let cache = NativeTimingCache {
            version: NATIVE_TIMING_CACHE_VERSION,
            signature,
            timings: merged,
        };
        if let Err(error) = write_json_atomic(&cache_path, &cache, cancellation) {
            match error {
                SourceScanError::Runtime(error) => return Err(error.into()),
                SourceScanError::Io(_) => {}
            }
        }
    }
    Ok(result)
}

/// Scan Antigravity CLI and IDE brain roots as one agent.
///
/// `roots` are the `brain` directories themselves; the sibling
/// `conversation_summaries.db` is used only for an optional project name.
pub fn scan_antigravity_cached(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cache_root: &Path,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let mut stats = ScanStats::default();
    let found = roots.iter().any(|root| root.is_dir());
    if !found {
        return Ok(SourceScan::empty(window));
    }

    let cache_dir = cache_root.join("antigravity");
    let mut sessions: BTreeMap<String, SessionData> = BTreeMap::new();
    let mut seen_caches = std::collections::BTreeSet::new();

    for (root_index, root) in roots.iter().enumerate() {
        cancellation.check()?;
        // C258: 双根中只安装一方时，另一根不存在属正常缺席，不得每轮虚报 I/O 错误。
        let canonical_root = match fs::canonicalize(root) {
            Ok(path) => path,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => continue,
            Err(_) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
                continue;
            }
        };
        let projects = read_projects(root);
        let entries = match fs::read_dir(root) {
            Ok(entries) => entries,
            Err(_) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
                continue;
            }
        };
        for entry in entries.flatten() {
            cancellation.check()?;
            let session_id = match entry.file_name().to_str().map(str::to_owned) {
                Some(value) if valid_session_id(&value) => value,
                _ => continue,
            };
            if !entry.file_type().map(|kind| kind.is_dir()).unwrap_or(false) {
                continue;
            }
            stats.files_visited = stats.files_visited.saturating_add(1);
            let transcript = entry.path().join(TRANSCRIPT_RELATIVE);
            if !transcript.is_file() {
                stats.files_skipped = stats.files_skipped.saturating_add(1);
                continue;
            }
            let Ok(canonical_transcript) = fs::canonicalize(&transcript) else {
                stats.io_errors = stats.io_errors.saturating_add(1);
                continue;
            };
            if !canonical_transcript.starts_with(&canonical_root) {
                stats.files_skipped = stats.files_skipped.saturating_add(1);
                continue;
            }
            let metadata = match fs::metadata(&canonical_transcript) {
                Ok(metadata) => metadata,
                Err(_) => {
                    stats.io_errors = stats.io_errors.saturating_add(1);
                    continue;
                }
            };
            let mtime_ns = modified_ns(&metadata);
            let size = metadata.len();
            let cache_path = cache_path(&cache_dir, &canonical_transcript);
            seen_caches.insert(cache_path.clone());
            let (device, inode) = file_identity(&metadata);
            let steps = match load_steps(
                &canonical_transcript,
                mtime_ns,
                size,
                device,
                inode,
                &cache_path,
                window,
                cancellation,
                &mut stats,
            ) {
                Ok(steps) => steps,
                Err(SourceScanError::Runtime(error)) => return Err(error.into()),
                Err(SourceScanError::Io(_)) => {
                    stats.io_errors = stats.io_errors.saturating_add(1);
                    continue;
                }
            };
            let project = projects.get(&session_id).cloned();
            let native_db = root
                .parent()
                .map(|app| app.join("conversations").join(format!("{session_id}.db")))
                .filter(|path| path.is_file());
            let session = sessions.entry(session_id).or_insert_with(|| SessionData {
                steps: BTreeMap::new(),
                project: project.clone(),
                native_db: None,
                native_step: None,
                copies: 0,
                conflict: false,
            });
            if session.project.is_none() {
                session.project = project;
            }
            // C258: 多根同名会话取 step 更新的那一方 native DB（不再固定首根）。
            if let Some(native_db) = native_db {
                let candidate = steps.iter().map(|step| step.step).max().unwrap_or(0);
                if session
                    .native_step
                    .is_none_or(|current| candidate >= current)
                {
                    session.native_db = Some(native_db);
                    session.native_step = Some(candidate);
                }
            }
            session.copies = session.copies.saturating_add(1);
            for step in steps {
                let current = MergedStep {
                    step: step.clone(),
                    root_index,
                };
                match session.steps.get(&step.step) {
                    None => {
                        session.steps.insert(step.step, current);
                    }
                    Some(existing) => {
                        if !same_step(&existing.step, &step) {
                            session.conflict = true;
                        }
                        let existing_ts = existing.step.timestamp.unwrap_or(i64::MIN);
                        let next_ts = step.timestamp.unwrap_or(i64::MIN);
                        if next_ts > existing_ts
                            || (next_ts == existing_ts && root_index >= existing.root_index)
                        {
                            session.steps.insert(step.step, current);
                        }
                    }
                }
            }
        }
    }

    // C258: 清理不再被任何现存 transcript 使用的过期缓存，避免缓存目录无限膨胀。
    gc_stale_antigravity_caches(&cache_dir, &seen_caches, cancellation, &mut stats)?;

    let mut builder = UsageContributionBuilder::new(window.clone());
    let mut saw_completed = 0u64;
    let mut token_rows = 0u64;
    let mut duplicate_sessions = 0u64;
    let mut conflicting_sessions = 0u64;

    for (session_id, session) in &sessions {
        if session.copies > 1 {
            duplicate_sessions = duplicate_sessions.saturating_add(1);
            stats.duplicate_session_groups = stats.duplicate_session_groups.saturating_add(1);
        }
        if session.conflict {
            conflicting_sessions = conflicting_sessions.saturating_add(1);
            stats.conflict_session_groups = stats.conflict_session_groups.saturating_add(1);
        }
        let wanted_steps: Vec<u64> = session
            .steps
            .values()
            .filter_map(|merged| {
                let step = &merged.step;
                let total = step
                    .input
                    .saturating_add(step.output)
                    .saturating_add(step.cache_read)
                    .saturating_add(step.cache_creation);
                (step.kind == KIND_PLANNER && step.status.as_deref() == Some("DONE") && total > 0)
                    .then_some(step.step)
            })
            .collect();
        // C258: 只有存在请求日志保留期内的 step 时才打开原生 DB；
        // 历史会话不再每轮逐一全表扫描，且循环内响应取消。
        let wanted_set: std::collections::HashSet<u64> = wanted_steps.iter().copied().collect();
        let newest_wanted_ts = session
            .steps
            .values()
            .filter(|merged| wanted_set.contains(&merged.step.step))
            .filter_map(|merged| merged.step.timestamp)
            .max();
        let native_cutoff =
            collector_domain::request_log_cutoff_millis(window.now.timestamp_millis());
        let timings = match session.native_db.as_deref() {
            Some(path) if newest_wanted_ts.is_some_and(|ts| ts >= native_cutoff) => {
                read_native_timing_cached(path, &wanted_steps, &cache_dir, cancellation)?
            }
            _ => BTreeMap::new(),
        };
        let mut current_model: Option<String> = None;
        let mut current_raw_model: Option<String> = None;
        for merged in session.steps.values() {
            let step = &merged.step;
            match step.kind {
                KIND_USER => {
                    if let Some(selection) = step.selection.as_deref() {
                        current_raw_model = Some(selection.to_owned());
                        current_model = normalize_model(selection);
                    }
                }
                KIND_PLANNER => {
                    // C258: 只有 DONE 的规划响应才计「已完成」，进行中/失败不污染统计。
                    if step.status.as_deref() != Some("DONE") {
                        continue;
                    }
                    saw_completed = saw_completed.saturating_add(1);
                    let total = step
                        .input
                        .saturating_add(step.output)
                        .saturating_add(step.cache_read)
                        .saturating_add(step.cache_creation);
                    if total == 0 {
                        continue;
                    }
                    token_rows = token_rows.saturating_add(1);
                    let Some(timestamp) = step.timestamp else {
                        continue;
                    };
                    let raw_model = step.model.clone().or_else(|| current_raw_model.clone());
                    // Orchestrator 等无公开模型 ID 的标签保留原始显示名：不猜测
                    // 映射、不参与计价，但模型用量与请求日志都不再落到 unknown。
                    let model = raw_model
                        .as_deref()
                        .and_then(normalize_model)
                        .or_else(|| current_model.clone())
                        .or_else(|| raw_model.clone());
                    let sample = UsageSample {
                        timestamp_millis: timestamp,
                        model: model.as_deref(),
                        input: step.input,
                        output: step.output,
                        cache_read: step.cache_read,
                        cache_creation: step.cache_creation,
                        cache_creation_1h: 0,
                        project: session.project.as_deref(),
                    };
                    if builder.record(sample) {
                        stats.usage_records = stats.usage_records.saturating_add(1);
                    }
                    let timing =
                        antigravity_timing(timings.get(&step.step).and_then(Option::as_ref));
                    builder.record_request(RequestRecord {
                        key: antigravity_request_key(session_id, step.step),
                        timestamp_millis: timestamp,
                        model,
                        raw_model,
                        provider_id: None,
                        project: session.project.clone(),
                        input: step.input,
                        output: step.output,
                        cache_read: step.cache_read,
                        cache_creation: step.cache_creation,
                        cache_creation_1h: 0,
                        fidelity: "exact".to_owned(),
                        timing,
                    });
                }
                _ => {}
            }
        }
    }

    let mut notes = Vec::new();
    if saw_completed == 0 {
        notes.push("未发现可计量的完成响应".to_owned());
    } else if token_rows == 0 {
        notes.push("Antigravity 会话未记录 Token（旧版 CLI 或无计量字段），未计入用量".to_owned());
    } else if token_rows < saw_completed {
        notes.push(format!(
            "Antigravity {} 个完成响应未记录 Token，已跳过",
            saw_completed - token_rows
        ));
    }
    if token_rows > 0 && stats.usage_records == 0 {
        notes.push("Antigravity 响应均不在采集窗口内".to_owned());
    }
    if duplicate_sessions > 0 {
        notes.push(format!(
            "Antigravity {duplicate_sessions} 个会话在 CLI/IDE 多根出现，已按 step 合并"
        ));
    }
    if conflicting_sessions > 0 {
        notes.push(format!(
            "Antigravity {conflicting_sessions} 个会话副本存在差异，已取较新 step"
        ));
    }
    if stats.io_errors > 0 {
        notes.push(format!(
            "Antigravity {} 个会话读取失败，已跳过",
            stats.io_errors
        ));
    }

    let mut result = finish(window, builder, stats, found);
    result.notice = (!notes.is_empty()).then(|| notes.join("；"));
    Ok(result)
}

fn antigravity_request_key(session_id: &str, step: u64) -> String {
    super::request_key("antigravity-request", &format!("{session_id}:{step}"))
}

/// Read exact first-token / total latency from Antigravity's native conversation
/// database when it is available. Missing or locked native stores are ignored:
/// the request still imports with token counters and a `—` speed.
fn read_native_timing(
    path: &Path,
    wanted_steps: &[u64],
    cancellation: &CancellationToken,
) -> Result<HashMap<u64, NativeTiming>, SourceScanError> {
    cancellation.check()?;
    let mut result = HashMap::new();
    if wanted_steps.is_empty() || !path.is_file() {
        return Ok(result);
    }
    let Ok(connection) = Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    ) else {
        return Ok(result);
    };
    let _ = connection.busy_timeout(Duration::from_millis(300));
    let wanted: std::collections::HashSet<u64> = wanted_steps.iter().copied().collect();
    let mut generations = HashMap::new();
    if let Ok(mut statement) = connection.prepare("SELECT idx, metadata FROM steps") {
        if let Ok(rows) = statement.query_map([], |row| {
            Ok((row.get::<_, i64>(0)?, row.get::<_, Option<Vec<u8>>>(1)?))
        }) {
            for row in rows.flatten() {
                cancellation.check()?;
                let Ok(step) = u64::try_from(row.0) else {
                    continue;
                };
                if !wanted.contains(&step) {
                    continue;
                }
                if let Some(metadata) = row.1.as_deref() {
                    if let Some(generation) = step_generation(metadata) {
                        generations.insert(step, generation);
                    }
                }
            }
        }
    }
    if generations.is_empty() {
        return Ok(result);
    }
    let mut generation_ids: Vec<u64> = generations.values().copied().collect();
    generation_ids.sort_unstable();
    generation_ids.dedup();
    let mut timings = HashMap::new();
    for chunk in generation_ids.chunks(400) {
        cancellation.check()?;
        let placeholders = vec!["?"; chunk.len()].join(", ");
        let values: Vec<SqlValue> = chunk
            .iter()
            .map(|value| SqlValue::Integer(*value as i64))
            .collect();
        let sql = format!("SELECT idx, data FROM gen_metadata WHERE idx IN ({placeholders})");
        let Ok(mut statement) = connection.prepare(&sql) else {
            continue;
        };
        let Ok(rows) = statement.query_map(params_from_iter(values.iter()), |row| {
            Ok((row.get::<_, i64>(0)?, row.get::<_, Option<Vec<u8>>>(1)?))
        }) else {
            continue;
        };
        for row in rows.flatten() {
            cancellation.check()?;
            let Ok(index) = u64::try_from(row.0) else {
                continue;
            };
            if let Some(data) = row.1.as_deref() {
                if let Some(timing) = timing_from_generation(data) {
                    timings.insert(index, timing);
                }
            }
        }
    }
    for (step, generation) in generations {
        if let Some(timing) = timings.get(&generation) {
            result.insert(step, *timing);
        }
    }
    Ok(result)
}

/// 删除 30 天未更新的 Antigravity 缓存文件 (C258)；仍被本轮引用的条目保留。
fn gc_stale_antigravity_caches(
    cache_dir: &Path,
    seen: &std::collections::BTreeSet<PathBuf>,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
) -> Result<(), SourceScanError> {
    let Ok(entries) = fs::read_dir(cache_dir) else {
        return Ok(());
    };
    let now = SystemTime::now();
    for entry in entries.flatten() {
        cancellation.check()?;
        let path = entry.path();
        if seen.contains(&path) {
            continue;
        }
        let Ok(modified) = entry.metadata().and_then(|metadata| metadata.modified()) else {
            continue;
        };
        let Ok(age) = now.duration_since(modified) else {
            continue;
        };
        if age > Duration::from_secs(30 * 24 * 60 * 60) && fs::remove_file(&path).is_ok() {
            stats.cache_deletions = stats.cache_deletions.saturating_add(1);
        }
    }
    Ok(())
}

/// `steps.metadata` -> field 20 (generation reference) -> field 3 index.
fn step_generation(metadata: &[u8]) -> Option<u64> {
    let reference = message_field(metadata, 20)?;
    Some(varint_field(reference, 3).unwrap_or(0))
}

/// `gen_metadata.data` -> field 1 (response) -> field 11 / 12 durations.
fn timing_from_generation(data: &[u8]) -> Option<NativeTiming> {
    let response = message_field(data, 1)?;
    let first_token_ms = duration_millis(message_field(response, 11)?)?;
    let streaming_ms = duration_millis(message_field(response, 12)?)?;
    let latency_ms = first_token_ms.checked_add(streaming_ms)?;
    (latency_ms > 0).then_some(NativeTiming {
        first_token_ms,
        latency_ms,
    })
}

fn duration_millis(data: &[u8]) -> Option<i64> {
    let seconds = i64::try_from(varint_field(data, 1).unwrap_or(0)).ok()?;
    let nanos = i64::try_from(varint_field(data, 2).unwrap_or(0)).ok()?;
    seconds
        .checked_mul(1000)?
        .checked_add(nanos / 1_000_000)
        .filter(|value| *value >= 0)
}

fn message_field(bytes: &[u8], target: u64) -> Option<&[u8]> {
    let mut position = 0;
    while position < bytes.len() {
        let (field, wire) = next_key(bytes, &mut position)?;
        match wire {
            0 => {
                read_varint(bytes, &mut position)?;
            }
            1 => position = position.checked_add(8)?,
            2 => {
                let length = usize::try_from(read_varint(bytes, &mut position)?).ok()?;
                let end = position.checked_add(length)?;
                if end > bytes.len() {
                    return None;
                }
                if field == target {
                    return Some(&bytes[position..end]);
                }
                position = end;
            }
            5 => position = position.checked_add(4)?,
            _ => return None,
        }
    }
    None
}

fn varint_field(bytes: &[u8], target: u64) -> Option<u64> {
    let mut position = 0;
    while position < bytes.len() {
        let (field, wire) = next_key(bytes, &mut position)?;
        if wire == 0 {
            let value = read_varint(bytes, &mut position)?;
            if field == target {
                return Some(value);
            }
            continue;
        }
        match wire {
            1 => position = position.checked_add(8)?,
            2 => {
                let length = usize::try_from(read_varint(bytes, &mut position)?).ok()?;
                position = position.checked_add(length)?;
            }
            5 => position = position.checked_add(4)?,
            _ => return None,
        }
    }
    None
}

fn next_key(bytes: &[u8], position: &mut usize) -> Option<(u64, u8)> {
    let key = read_varint(bytes, position)?;
    Some((key >> 3, (key & 7) as u8))
}

fn read_varint(bytes: &[u8], position: &mut usize) -> Option<u64> {
    let mut value = 0u64;
    let mut shift = 0u32;
    while *position < bytes.len() && shift < 64 {
        let byte = bytes[*position];
        *position += 1;
        value |= u64::from(byte & 0x7f) << shift;
        if byte & 0x80 == 0 {
            return Some(value);
        }
        shift += 7;
    }
    None
}

#[allow(clippy::too_many_arguments)]
fn load_steps(
    transcript: &Path,
    mtime_ns: u64,
    size: u64,
    device: u64,
    inode: u64,
    cache_path: &Path,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
) -> Result<Vec<CachedStep>, SourceScanError> {
    // C258: 命中时直接移出 steps（不再 clone 两份）；未命中时保留旧步骤作解析失败兜底。
    let mut old_steps = None;
    match load_json_cache::<CacheEntry>(cache_path) {
        CacheLoad::Entry(entry) if entry.version == ANTIGRAVITY_CACHE_VERSION => {
            if entry.mtime_ns == mtime_ns
                && entry.size == size
                && entry.device == device
                && entry.inode == inode
                && entry.timezone == window.timezone_name
            {
                stats.cache_hits = stats.cache_hits.saturating_add(1);
                return Ok(entry.steps);
            }
            old_steps = Some(entry.steps);
        }
        CacheLoad::Corrupt => {
            stats.cache_corruptions = stats.cache_corruptions.saturating_add(1);
        }
        _ => {}
    }
    stats.cache_invalidations = stats.cache_invalidations.saturating_add(1);
    match parse_transcript(transcript, window, cancellation, stats) {
        Ok(steps) => {
            stats.cache_rebuilds = stats.cache_rebuilds.saturating_add(1);
            let entry = CacheEntryRef {
                version: ANTIGRAVITY_CACHE_VERSION,
                mtime_ns,
                size,
                timezone: &window.timezone_name,
                device,
                inode,
                steps: &steps,
            };
            if let Err(error) = write_json_atomic(cache_path, &entry, cancellation) {
                match error {
                    SourceScanError::Runtime(error) => return Err(error.into()),
                    SourceScanError::Io(_) => {
                        stats.cache_corruptions = stats.cache_corruptions.saturating_add(1);
                    }
                }
            }
            Ok(steps)
        }
        Err(SourceScanError::Runtime(error)) => Err(error.into()),
        Err(SourceScanError::Io(error)) => {
            stats.io_errors = stats.io_errors.saturating_add(1);
            if let Some(steps) = old_steps {
                Ok(steps)
            } else {
                Err(error.into())
            }
        }
    }
}

fn parse_transcript(
    path: &Path,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
) -> Result<Vec<CachedStep>, SourceScanError> {
    let file = File::open(path)?;
    let mut reader = BufReader::with_capacity(READ_BUFFER_BYTES, file);
    let mut line_buffer = Vec::new();
    let mut steps: BTreeMap<u64, CachedStep> = BTreeMap::new();
    loop {
        cancellation.check()?;
        let Some(line) = read_bounded_line(&mut reader, MAX_JSONL_RECORD_BYTES, &mut line_buffer)?
        else {
            break;
        };
        stats.lines_seen = stats.lines_seen.saturating_add(1);
        // C258: 截断行按真实读取字节计（旧实现记的是被截断后的缓冲长度）。
        stats.bytes_read = stats.bytes_read.saturating_add(line.bytes as u64);
        if line.truncated {
            stats.truncated_lines = stats.truncated_lines.saturating_add(1);
            continue;
        }
        let trimmed = trim_line_end(&line_buffer);
        // C258: 空行不是畸形行。
        if trimmed.is_empty() {
            continue;
        }
        let value: Value = match serde_json::from_slice(trimmed) {
            Ok(value) => value,
            Err(_) => {
                stats.malformed_lines = stats.malformed_lines.saturating_add(1);
                continue;
            }
        };
        stats.json_lines_parsed = stats.json_lines_parsed.saturating_add(1);
        let Some(step_index) = value.get("step_index").and_then(Value::as_u64) else {
            continue;
        };
        let kind = match value.get("type").and_then(Value::as_str) {
            Some("USER_INPUT") => KIND_USER,
            Some("PLANNER_RESPONSE") => KIND_PLANNER,
            _ => continue,
        };
        let timestamp = value
            .get("created_at")
            .and_then(Value::as_str)
            .and_then(|value| window.epoch_from_iso(value))
            .map(|value| value.saturating_mul(1000));
        let step = if kind == KIND_USER {
            CachedStep {
                step: step_index,
                kind,
                status: None,
                timestamp,
                model: None,
                selection: value
                    .get("content")
                    .and_then(Value::as_str)
                    .and_then(model_selection),
                input: 0,
                output: 0,
                cache_read: 0,
                cache_creation: 0,
            }
        } else {
            CachedStep {
                step: step_index,
                kind,
                status: value
                    .get("status")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                timestamp,
                model: value
                    .get("model")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|value| !value.is_empty() && !value.eq_ignore_ascii_case("unknown"))
                    .map(str::to_owned),
                selection: None,
                input: number(value.get("input_tokens")),
                output: number(value.get("output_tokens")),
                cache_read: number(value.get("cache_read_tokens")),
                cache_creation: number(value.get("cache_write_tokens"))
                    .max(number(value.get("cache_creation_tokens"))),
            }
        };
        steps.insert(step_index, step);
    }
    Ok(steps.into_values().collect())
}

fn read_projects(brain_root: &Path) -> HashMap<String, String> {
    let Some(app_dir) = brain_root.parent() else {
        return HashMap::new();
    };
    let db = app_dir.join("conversation_summaries.db");
    if !db.is_file() {
        return HashMap::new();
    }
    let Ok(connection) = Connection::open_with_flags(
        &db,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    ) else {
        return HashMap::new();
    };
    let _ = connection.busy_timeout(Duration::from_millis(300));
    let Ok(mut statement) =
        connection.prepare("SELECT conversation_id, workspace_uris FROM conversation_summaries")
    else {
        return HashMap::new();
    };
    let Ok(rows) = statement.query_map([], |row| {
        Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
    }) else {
        return HashMap::new();
    };
    let mut projects = HashMap::new();
    for row in rows.flatten() {
        let (session_id, uris) = row;
        if !valid_session_id(&session_id) {
            continue;
        }
        let Some(project) = first_project(&uris) else {
            continue;
        };
        projects.insert(session_id, project);
    }
    projects
}

fn first_project(uris: &str) -> Option<String> {
    let values: Vec<String> = serde_json::from_str(uris).ok()?;
    let first = values.into_iter().next()?;
    let path = first.strip_prefix("file://").unwrap_or(&first);
    let decoded = percent_decode(path);
    Path::new(&decoded)
        .file_name()
        .and_then(|value| value.to_str())
        .map(str::to_owned)
        .filter(|value| !value.is_empty())
}

fn percent_decode(value: &str) -> String {
    let bytes = value.as_bytes();
    let mut output = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%' && index + 2 < bytes.len() {
            if let (Some(high), Some(low)) = (hex(bytes[index + 1]), hex(bytes[index + 2])) {
                output.push(high * 16 + low);
                index += 3;
                continue;
            }
        }
        output.push(bytes[index]);
        index += 1;
    }
    String::from_utf8_lossy(&output).into_owned()
}

fn hex(value: u8) -> Option<u8> {
    match value {
        b'0'..=b'9' => Some(value - b'0'),
        b'a'..=b'f' => Some(value - b'a' + 10),
        b'A'..=b'F' => Some(value - b'A' + 10),
        _ => None,
    }
}

fn model_selection(content: &str) -> Option<String> {
    let start = content.find("Model Selection")?;
    let rest = &content[start..];
    let to = rest.find(" to ")? + 4;
    let tail = &rest[to..];
    let end = tail
        .find(". ")
        .or_else(|| tail.find('\n'))
        .or_else(|| tail.find('`'))
        .unwrap_or(tail.len());
    let model = tail[..end].trim().trim_matches('.').trim();
    if model.is_empty() || model.eq_ignore_ascii_case("none") {
        None
    } else {
        Some(model.to_owned())
    }
}

fn normalize_model(display: &str) -> Option<String> {
    let display = display.trim();
    if display.is_empty()
        || display.eq_ignore_ascii_case("none")
        || display.eq_ignore_ascii_case("unknown")
    {
        return None;
    }
    let lower = display.to_ascii_lowercase();
    if lower.contains("orchestrator") || lower == "gemini-api" {
        return None;
    }
    let mut id = if display.contains(' ') {
        lower
            .replace(" (", "-")
            .replace(['(', ')'], "")
            .split_whitespace()
            .collect::<Vec<_>>()
            .join("-")
    } else {
        lower
    };
    for suffix in [
        "-xhigh", "-high", "-medium", "-low", "-max", "-trial", "-tiered", "-n",
    ] {
        if let Some(stripped) = id.strip_suffix(suffix) {
            id = stripped.to_owned();
            break;
        }
    }
    (!id.is_empty()).then_some(id)
}

fn same_step(left: &CachedStep, right: &CachedStep) -> bool {
    left.kind == right.kind
        && left.status == right.status
        && left.model == right.model
        && left.selection == right.selection
        && left.input == right.input
        && left.output == right.output
        && left.cache_read == right.cache_read
        && left.cache_creation == right.cache_creation
}

fn number(value: Option<&Value>) -> u64 {
    value.and_then(Value::as_u64).unwrap_or(0)
}

fn valid_session_id(value: &str) -> bool {
    !value.is_empty()
        && value
            .chars()
            .all(|character| character.is_ascii_alphanumeric() || character == '-')
}

fn modified_ns(metadata: &fs::Metadata) -> u64 {
    metadata
        .modified()
        .ok()
        .and_then(|value| value.duration_since(UNIX_EPOCH).ok())
        .map(|value| value.as_nanos() as u64)
        .unwrap_or_else(|| {
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map_or(0, |value| value.as_nanos() as u64)
        })
}

fn cache_path(cache_dir: &Path, transcript: &Path) -> PathBuf {
    let mut hasher = Sha256::new();
    hasher.update(transcript.to_string_lossy().as_bytes());
    cache_dir.join(format!("{:x}.json", hasher.finalize()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn temp_dir(name: &str) -> PathBuf {
        let path = std::env::temp_dir().join(format!(
            "bruce-antigravity-{name}-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap_or_default()
                .as_nanos()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).unwrap();
        path
    }

    fn window() -> CollectionWindow {
        let context = json!({
            "now": "2026-11-19T12:00:00Z",
            "timezone": "UTC",
            "days": 2
        });
        CollectionWindow::from_context(context.as_object().unwrap()).unwrap()
    }

    fn write_transcript(root: &Path, session: &str, rows: &[Value]) -> PathBuf {
        let path = root.join(session).join(TRANSCRIPT_RELATIVE);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        let mut body = String::new();
        for row in rows {
            body.push_str(&serde_json::to_string(row).unwrap());
            body.push('\n');
        }
        fs::write(&path, body).unwrap();
        path
    }

    fn planner(step: u64, input: u64, output: u64, cache_read: u64) -> Value {
        json!({
            "step_index": step,
            "type": "PLANNER_RESPONSE",
            "status": "DONE",
            "created_at": "2026-11-19T10:00:00Z",
            "input_tokens": input,
            "output_tokens": output,
            "cache_read_tokens": cache_read
        })
    }

    #[test]
    fn token_semantics_and_model_inheritance() {
        let root = temp_dir("tokens");
        let cache = temp_dir("tokens-cache");
        write_transcript(
            &root,
            "session-a",
            &[
                json!({
                    "step_index": 0,
                    "type": "USER_INPUT",
                    "status": "DONE",
                    "created_at": "2026-11-19T09:59:00Z",
                    "content": "Model Selection` from None to Gemini 3.6 Flash (High). No need to comment."
                }),
                planner(1, 100, 5, 20),
            ],
        );
        let scan = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        let bucket = scan.contribution.by_day.values().next().unwrap();
        assert_eq!(bucket.input, 100, "input excludes cache");
        assert_eq!(bucket.cache_read, 20);
        assert_eq!(bucket.output, 5);
        assert_eq!(bucket.total, 125);
        assert_eq!(scan.contribution.models_today[0].model, "gemini-3.6-flash");
        assert_eq!(scan.stats.usage_records, 1);
        assert_eq!(scan.requests.rows.len(), 1);
        let request = &scan.requests.rows[0];
        assert_eq!(request.key.len(), 32);
        assert_eq!(
            request.provider_id, None,
            "Antigravity has no provider metadata and must not invent one"
        );
        assert_eq!(request.model.as_deref(), Some("gemini-3.6-flash"));
        assert_eq!(
            request.raw_model.as_deref(),
            Some("Gemini 3.6 Flash (High)")
        );
        assert_eq!(
            (request.input, request.output, request.cache_read),
            (100, 5, 20)
        );
        let _ = fs::remove_dir_all(root);
        let _ = fs::remove_dir_all(cache);
    }

    #[test]
    fn orchestrator_rows_keep_raw_label_without_pricing_guess() {
        let root = temp_dir("orchestrator-label");
        let cache = temp_dir("orchestrator-label-cache");
        write_transcript(
            &root,
            "session-o",
            &[
                json!({
                    "step_index": 0,
                    "type": "USER_INPUT",
                    "status": "DONE",
                    "created_at": "2026-11-19T09:59:00Z",
                    "content": "Model Selection` from None to Orchestrator (Neon)."
                }),
                planner(1, 100, 5, 0),
            ],
        );
        let scan = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(
            scan.contribution.models_today[0].model, "Orchestrator (Neon)",
            "模型用量不得落回 unknown"
        );
        assert_eq!(scan.requests.rows.len(), 1);
        assert_eq!(
            scan.requests.rows[0].model.as_deref(),
            Some("Orchestrator (Neon)")
        );
        assert_eq!(
            scan.requests.rows[0].raw_model.as_deref(),
            Some("Orchestrator (Neon)")
        );
        let _ = fs::remove_dir_all(root);
        let _ = fs::remove_dir_all(cache);
    }

    #[test]
    fn same_step_last_write_wins_and_cache_is_warm() {
        let root = temp_dir("rewrite");
        let cache = temp_dir("rewrite-cache");
        write_transcript(
            &root,
            "session-b",
            &[
                json!({
                    "step_index": 0,
                    "type": "USER_INPUT",
                    "status": "DONE",
                    "created_at": "2026-11-19T09:59:00Z",
                    "content": "Model Selection` from None to Gemini 4 Pro (Low)."
                }),
                planner(1, 10, 1, 0),
                planner(1, 10, 9, 0),
            ],
        );
        let first = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(first.contribution.by_day.values().next().unwrap().output, 9);
        let second = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(first.contribution, second.contribution);
        assert!(second.stats.cache_hits > 0);
        assert_eq!(second.stats.json_lines_parsed, 0);
        assert_eq!(second.contribution.models_today[0].model, "gemini-4-pro");
        let _ = fs::remove_dir_all(root);
        let _ = fs::remove_dir_all(cache);
    }

    #[test]
    fn cli_without_tokens_is_visible_not_error() {
        let root = temp_dir("cli");
        let cache = temp_dir("cli-cache");
        write_transcript(
            &root,
            "session-c",
            &[json!({
                "step_index": 1,
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "created_at": "2026-11-19T10:00:00Z"
            })],
        );
        let scan = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert!(scan.found);
        assert!(scan.diagnostic.is_none());
        assert!(scan.contribution.by_day.is_empty());
        assert!(scan.notice.unwrap_or_default().contains("未记录 Token"));
        let _ = fs::remove_dir_all(root);
        let _ = fs::remove_dir_all(cache);
    }

    #[test]
    fn duplicate_roots_merge_steps_once() {
        let cli = temp_dir("dual-cli");
        let ide = temp_dir("dual-ide");
        let cache = temp_dir("dual-cache");
        write_transcript(
            &cli,
            "session-d",
            &[
                json!({
                    "step_index": 0,
                    "type": "USER_INPUT",
                    "status": "DONE",
                    "created_at": "2026-11-19T09:59:00Z",
                    "content": "Model Selection` from None to Gemini 3.6 Flash (High)."
                }),
                planner(1, 10, 1, 0),
            ],
        );
        write_transcript(
            &ide,
            "session-d",
            &[
                json!({
                    "step_index": 0,
                    "type": "USER_INPUT",
                    "status": "DONE",
                    "created_at": "2026-11-19T09:59:00Z",
                    "content": "Model Selection` from None to Gemini 3.6 Flash (High)."
                }),
                planner(1, 10, 1, 0),
                planner(2, 20, 2, 0),
            ],
        );
        let scan = scan_antigravity_cached(
            &[cli.clone(), ide.clone()],
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        let bucket = scan.contribution.by_day.values().next().unwrap();
        assert_eq!(bucket.input, 30, "step 1 counted once + step 2");
        assert_eq!(bucket.output, 3);
        assert_eq!(scan.stats.duplicate_session_groups, 1);
        assert!(scan.notice.unwrap_or_default().contains("多根"));
        let _ = fs::remove_dir_all(cli);
        let _ = fs::remove_dir_all(ide);
        let _ = fs::remove_dir_all(cache);
    }

    fn encode_varint(mut value: u64) -> Vec<u8> {
        let mut bytes = Vec::new();
        loop {
            let byte = (value & 0x7f) as u8;
            value >>= 7;
            if value == 0 {
                bytes.push(byte);
                return bytes;
            }
            bytes.push(byte | 0x80);
        }
    }

    fn encode_varint_field(field: u64, value: u64) -> Vec<u8> {
        let mut bytes = encode_varint(field << 3);
        bytes.extend(encode_varint(value));
        bytes
    }

    fn encode_bytes_field(field: u64, payload: &[u8]) -> Vec<u8> {
        let mut bytes = encode_varint((field << 3) | 2);
        bytes.extend(encode_varint(payload.len() as u64));
        bytes.extend_from_slice(payload);
        bytes
    }

    fn duration(seconds: u64, nanos: u64) -> Vec<u8> {
        let mut bytes = encode_varint_field(1, seconds);
        bytes.extend(encode_varint_field(2, nanos));
        bytes
    }

    #[test]
    fn native_timing_decodes_duration_fields() {
        let mut response = encode_bytes_field(11, &duration(1, 0));
        response.extend(encode_bytes_field(12, &duration(1, 500_000_000)));
        let generation = encode_bytes_field(1, &response);
        let timing = timing_from_generation(&generation).unwrap();
        assert_eq!(timing.first_token_ms, 1_000);
        assert_eq!(timing.latency_ms, 2_500);
        let metadata = encode_bytes_field(20, &encode_varint_field(3, 7));
        assert_eq!(step_generation(&metadata), Some(7));
    }

    #[test]
    fn native_timing_reads_the_session_database() {
        let dir = temp_dir("native-timing");
        let path = dir.join("session.db");
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(
                "CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);
                 CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);",
            )
            .unwrap();
        let metadata = encode_bytes_field(20, &encode_varint_field(3, 7));
        let mut response = encode_bytes_field(11, &duration(0, 800_000_000));
        response.extend(encode_bytes_field(12, &duration(1, 200_000_000)));
        let data = encode_bytes_field(1, &response);
        connection
            .execute(
                "INSERT INTO steps (idx, metadata) VALUES (5, ?1)",
                rusqlite::params![metadata],
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO gen_metadata (idx, data) VALUES (7, ?1)",
                rusqlite::params![data],
            )
            .unwrap();
        drop(connection);
        let timings = read_native_timing(&path, &[5, 6], &CancellationToken::new()).unwrap();
        assert_eq!(timings.len(), 1);
        let timing = timings.get(&5).unwrap();
        assert_eq!(timing.first_token_ms, 800);
        assert_eq!(timing.latency_ms, 2_000);
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn native_timing_cache_survives_unreadable_database() {
        let dir = temp_dir("native-timing-cache");
        let cache = temp_dir("native-timing-cache-dir");
        let path = dir.join("session.db");
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(
                "CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);
                 CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);",
            )
            .unwrap();
        let metadata = encode_bytes_field(20, &encode_varint_field(3, 7));
        let mut response = encode_bytes_field(11, &duration(0, 800_000_000));
        response.extend(encode_bytes_field(12, &duration(1, 200_000_000)));
        let data = encode_bytes_field(1, &response);
        connection
            .execute(
                "INSERT INTO steps (idx, metadata) VALUES (5, ?1)",
                rusqlite::params![metadata],
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO gen_metadata (idx, data) VALUES (7, ?1)",
                rusqlite::params![data],
            )
            .unwrap();
        drop(connection);
        let token = CancellationToken::new();
        let first = read_native_timing_cached(&path, &[5], &cache, &token).unwrap();
        assert_eq!(first.get(&5).copied().flatten().unwrap().latency_ms, 2_000);
        assert_eq!(
            fs::read_dir(&cache)
                .unwrap()
                .filter_map(Result::ok)
                .filter(|entry| entry.file_name().to_string_lossy().starts_with("timing-"))
                .count(),
            1,
            "timing sidecar cache must be persisted"
        );
        fs::remove_file(&path).unwrap();
        let cached = read_native_timing_cached(&path, &[5], &cache, &token).unwrap();
        assert_eq!(
            cached
                .get(&5)
                .copied()
                .flatten()
                .map(|t| (t.latency_ms, t.first_token_ms)),
            Some((2_000, 800)),
            "unreadable native database keeps cached timing"
        );
        let _ = fs::remove_dir_all(dir);
        let _ = fs::remove_dir_all(cache);
    }

    #[test]
    fn model_selection_parser_is_bounded() {
        assert_eq!(
            model_selection("Model Selection` from None to Gemini 3.8 Flash (High). No need"),
            Some("Gemini 3.8 Flash (High)".to_owned())
        );
        assert_eq!(
            normalize_model("Gemini 3.8 Flash (High)"),
            Some("gemini-3.8-flash".to_owned())
        );
        assert_eq!(normalize_model("Orchestrator Carbon"), None);
        assert_eq!(normalize_model("gemini-api"), None);
    }
    fn window_with_timezone(timezone: &str) -> CollectionWindow {
        let context = json!({
            "now": "2026-11-19T12:00:00Z",
            "timezone": timezone,
            "days": 2
        });
        CollectionWindow::from_context(context.as_object().unwrap()).unwrap()
    }

    /// C258: 双根只安装一方时，缺席根的 NotFound 不得计入 io_errors 或弹出读取失败提示。
    #[test]
    fn missing_secondary_root_is_silent() {
        let root = temp_dir("single-root");
        let cache = temp_dir("single-root-cache");
        write_transcript(&root, "session-a", &[planner(1, 100, 0, 0)]);
        let missing = root.parent().unwrap().join("antigravity-not-installed");
        let roots = vec![root.clone(), missing];
        let scan =
            scan_antigravity_cached(&roots, &window(), &cache, &CancellationToken::new()).unwrap();
        assert_eq!(scan.stats.io_errors, 0, "缺席根不是读取失败");
        assert!(
            !scan
                .notice
                .as_deref()
                .unwrap_or_default()
                .contains("读取失败"),
            "不得弹出假失败提示: {:?}",
            scan.notice
        );
        let _ = fs::remove_dir_all(root);
    }

    /// C258: 未 DONE 的 PLANNER_RESPONSE 不算「已完成响应」，不得触发「未记录 Token」提示。
    #[test]
    fn non_done_planner_is_not_counted_as_completed() {
        let root = temp_dir("non-done");
        let cache = temp_dir("non-done-cache");
        write_transcript(
            &root,
            "session-a",
            &[
                planner(1, 100, 0, 0),
                json!({
                    "step_index": 2,
                    "type": "PLANNER_RESPONSE",
                    "status": "RUNNING",
                    "created_at": "2026-11-19T10:05:00Z",
                    "input_tokens": 0,
                    "output_tokens": 0
                }),
            ],
        );
        let scan = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert!(
            !scan
                .notice
                .as_deref()
                .unwrap_or_default()
                .contains("未记录 Token"),
            "进行中的响应不得被当成缺 Token 的完成响应: {:?}",
            scan.notice
        );
        let _ = fs::remove_dir_all(root);
    }

    /// C258: 空行不是畸形行。
    #[test]
    fn blank_lines_are_not_malformed() {
        let root = temp_dir("blank-lines");
        let cache = temp_dir("blank-lines-cache");
        let transcript = write_transcript(&root, "session-a", &[planner(1, 100, 0, 0)]);
        let mut body = fs::read_to_string(&transcript).unwrap();
        body.push_str("\n\n");
        fs::write(&transcript, body).unwrap();
        let scan = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(scan.stats.malformed_lines, 0, "空行不得计为畸形行");
        let _ = fs::remove_dir_all(root);
    }

    /// C258: 时区进入缓存身份，切换时区必须整体重建而不是复用旧日期归类。
    #[test]
    fn timezone_change_invalidates_the_cache() {
        let root = temp_dir("timezone-cache");
        let cache = temp_dir("timezone-cache-root");
        write_transcript(&root, "session-a", &[planner(1, 100, 0, 0)]);
        let first = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(first.stats.cache_rebuilds, 1);
        let second = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window_with_timezone("Asia/Shanghai"),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(second.stats.cache_hits, 0, "切时区不得命中旧条目");
        assert_eq!(second.stats.cache_rebuilds, 1, "切时区必须整体重建");
        let _ = fs::remove_dir_all(root);
    }

    /// C258: 超过 30 天且不再被引用的缓存文件由 GC 清理。
    #[test]
    fn stale_cache_files_are_collected() {
        let root = temp_dir("gc-root");
        let cache = temp_dir("gc-cache");
        let cache_dir = cache.join("antigravity");
        fs::create_dir_all(&cache_dir).unwrap();
        let stale = cache_dir.join("stale.json");
        let file = fs::File::create(&stale).unwrap();
        file.set_modified(SystemTime::now() - Duration::from_secs(40 * 24 * 3600))
            .unwrap();
        drop(file);
        let scan = scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert!(!stale.exists(), "过期缓存应被清理");
        assert_eq!(scan.stats.cache_deletions, 1);
        let _ = fs::remove_dir_all(root);
    }
}
