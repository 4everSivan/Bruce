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
use crate::cache_util::source_roots_digest;
use crate::compact::{decode, encode, Compact, Reader, Writer};
use crate::jsonl_cache::JsonlFileSignature;
use crate::scan_store::{now_millis, ScanCache, ScanStore, SnapshotInputs, StoredFile};
use crate::sqlite_cache::SqliteSignature;
use collector_domain::{
    CollectionWindow, RequestRecord, RequestTiming, UsageContributionBuilder, UsageSample,
};
use collector_runtime::CancellationToken;
use rusqlite::{params_from_iter, types::Value as SqlValue};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashMap};
use std::fs::{self, File};
use std::io::BufReader;
use std::path::{Path, PathBuf};
use std::time::Duration;

const ANTIGRAVITY_CACHE_VERSION: u32 = 4;
const TRANSCRIPT_RELATIVE: &str = ".system_generated/logs/transcript_full.jsonl";
const KIND_USER: u8 = 1;
const KIND_PLANNER: u8 = 2;

#[derive(Debug, Clone, PartialEq, Eq)]
struct CachedStep {
    step: u64,
    kind: u8,
    status: Option<String>,
    timestamp: Option<i64>,
    model: Option<String>,
    /// Parsed `Model Selection` display name from USER_INPUT; content is never stored.
    selection: Option<String>,
    input: u64,
    output: u64,
    cache_read: u64,
    cache_creation: u64,
}

impl Compact for CachedStep {
    fn write(&self, out: &mut Writer) {
        out.number(self.step);
        out.number(u64::from(self.kind));
        out.option(self.status.as_deref(), Writer::name);
        out.option(self.timestamp, |out, value| value.write(out));
        out.option(self.model.as_deref(), Writer::name);
        out.option(self.selection.as_deref(), Writer::name);
        for value in [
            self.input,
            self.output,
            self.cache_read,
            self.cache_creation,
        ] {
            out.number(value);
        }
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        Some(Self {
            step: input.number()?,
            kind: u8::try_from(input.number()?).ok()?,
            status: input.option(Reader::name)?,
            timestamp: input.option(i64::read)?,
            model: input.option(Reader::name)?,
            selection: input.option(Reader::name)?,
            input: input.number()?,
            output: input.number()?,
            cache_read: input.number()?,
            cache_creation: input.number()?,
        })
    }
}

/// 一个会话文件的步骤列表; 文件身份与时区 (C258) 在索引列。
struct SessionSteps(Vec<CachedStep>);

impl Compact for SessionSteps {
    fn write(&self, out: &mut Writer) {
        out.list(&self.0);
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        input.list().map(Self)
    }
}

/// 目录遍历得到的一个会话。
struct DiscoveredSession {
    root_index: usize,
    session_id: String,
    transcript: PathBuf,
    file: JsonlFileSignature,
    native_db: Option<PathBuf>,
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct NativeTiming {
    first_token_ms: i64,
    latency_ms: i64,
}

const TIMING_SCOPE: &str = "antigravity-timing";
const TIMING_IDENTITY: &str = "antigravity-timing/2";

/// Positive results and known-negative (`None`) per step for one database signature.
struct NativeTimings(BTreeMap<u64, Option<NativeTiming>>);

impl Compact for NativeTimings {
    fn write(&self, out: &mut Writer) {
        out.number(self.0.len() as u64);
        for (step, timing) in &self.0 {
            out.number(*step);
            out.option(timing.as_ref(), |out, timing| {
                timing.first_token_ms.write(out);
                timing.latency_ms.write(out);
            });
        }
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        (0..input.number()?)
            .map(|_| {
                let step = input.number()?;
                let timing = input.option(|input| {
                    Some(NativeTiming {
                        first_token_ms: i64::read(input)?,
                        latency_ms: i64::read(input)?,
                    })
                })?;
                Some((step, timing))
            })
            .collect::<Option<_>>()
            .map(Self)
    }
}

/// 2026-12-22: 原生计时随 transcript 缓存一起持久化, 避免每次前台观测
/// 重开所有 DONE 会话的 native 库。签名未变时直接复用正/负结果; 签名变化时
/// 保留已有正计时, 只重查缺失或此前为负的 step; native 库不可读时保留旧缓存。
fn read_native_timing_cached(
    path: &Path,
    wanted_steps: &[u64],
    store: &mut ScanStore,
    cancellation: &CancellationToken,
) -> Result<BTreeMap<u64, Option<NativeTiming>>, SourceScanError> {
    let mut result = BTreeMap::new();
    if wanted_steps.is_empty() {
        return Ok(result);
    }
    let key = path_key(path);
    let signature = SqliteSignature::from_path(path).ok();
    let cached = store
        .file(TIMING_SCOPE, &key)
        .filter(|(stored, _)| stored.identity == TIMING_IDENTITY)
        .and_then(|(stored, payload)| Some((stored.stamp, decode::<NativeTimings>(&payload)?.0)));
    let Some(signature) = signature else {
        // Unreadable native DB: keep whatever positive timing was cached.
        if let Some((_, timings)) = cached {
            for step in wanted_steps {
                if let Some(Some(timing)) = timings.get(step) {
                    result.insert(*step, Some(*timing));
                }
            }
        }
        return Ok(result);
    };
    let stamp = encode(&signature);
    let cache_matches = cached.as_ref().is_some_and(|(stored, _)| *stored == stamp);
    let mut merged: BTreeMap<u64, Option<NativeTiming>> = BTreeMap::new();
    if let Some((_, timings)) = cached {
        for (step, timing) in timings {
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
    let known = merged.len();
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
    if !cache_matches || merged.len() != known {
        store.put(
            TIMING_SCOPE,
            &key,
            TIMING_IDENTITY,
            stamp,
            encode(&NativeTimings(merged)),
        );
    }
    Ok(result)
}

/// Scan Antigravity CLI and IDE brain roots as one agent.
///
/// `roots` are the `brain` directories themselves; the sibling
/// `conversation_summaries.db` is used only for an optional project name.
pub fn scan_antigravity_cached<'a>(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let mut stats = ScanStats::default();
    let mut found = false;
    for root in roots {
        match fs::metadata(root) {
            Ok(meta) if meta.is_dir() => found = true,
            Ok(_) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(_) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
            }
        }
    }
    if !found && stats.io_errors == 0 {
        return Ok(SourceScan::empty(window));
    }

    let cache = cache.into();
    let scope = format!(
        "antigravity:{}",
        source_roots_digest("bruce-antigravity-v1", roots)
    );
    let identity = format!(
        "antigravity/{ANTIGRAVITY_CACHE_VERSION}/{}",
        window.timezone_name
    );
    let mut inputs =
        SnapshotInputs::new(&scope, &identity, window, cache.pricing.tier_fingerprint());
    let mut discovered = Vec::new();
    for (root_index, root) in roots.iter().enumerate() {
        cancellation.check()?;
        discover_sessions(root_index, root, &mut discovered, &mut stats, cancellation)?;
        // 项目名来自同级的会话摘要库: 只比对签名, 有变化时才读取。
        if let Some(summaries) = conversation_summaries(root) {
            inputs.path(&summaries);
            describe_database(&summaries, &mut inputs);
        }
    }
    // C341: 遍历存在权限/属性读取失败时不可判定会话是否被删除，跳过缓存过期淘汰。
    let discovery_complete = stats.io_errors == 0;
    let mut discovered_native_dbs = std::collections::BTreeSet::new();
    for session in &discovered {
        inputs.number(session.root_index as u64);
        inputs.path(&session.transcript);
        session.file.describe(&mut inputs);
        if let Some(native_db) = &session.native_db {
            inputs.path(native_db);
            describe_database(native_db, &mut inputs);
            discovered_native_dbs.insert(path_key(native_db));
        }
    }
    let snapshot = inputs.finish();
    let mut store = ScanStore::open(cache.root, &mut stats);
    if stats.io_errors == 0 {
        let files = discovered.len() as u64;
        if let Some(scan) = store.reuse_snapshot(&snapshot, cache.requests, &stats, files) {
            return Ok(scan);
        }
    }

    let projects: Vec<HashMap<String, String>> =
        roots.iter().map(|root| read_projects(root)).collect();
    let mut index = store.index(&scope);
    let mut sessions: BTreeMap<String, SessionData> = BTreeMap::new();
    for found in discovered {
        cancellation.check()?;
        let DiscoveredSession {
            root_index,
            session_id,
            transcript,
            file,
            native_db,
        } = found;
        {
            let key = path_key(&transcript);
            let stored = index.remove(&key);
            let steps = match load_steps(
                &transcript,
                &file,
                (&scope, &key, &identity),
                stored,
                &mut store,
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
            let project = projects[root_index].get(&session_id).cloned();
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

    // C258 / C341: 仅在目录发现与文件读取均完整无 I/O 错误时清理过期条目；
    // 发现完成后发生文件读取失败（如 transcript 失权叠加切换时区）不得误删 scope 或 TIMING_SCOPE。
    if discovery_complete && stats.io_errors == 0 {
        let expired = now_millis() - STALE_ENTRY_MILLIS;
        for (key, stored) in &index {
            if stored.written_at < expired {
                store.remove(&scope, key);
                stats.cache_deletions = stats.cache_deletions.saturating_add(1);
            }
        }
        let mut timing_index = store.index(TIMING_SCOPE);
        for key in &discovered_native_dbs {
            timing_index.remove(key);
        }
        for session in sessions.values() {
            if let Some(native_db) = &session.native_db {
                timing_index.remove(&path_key(native_db));
            }
        }
        for (key, stored) in &timing_index {
            if stored.written_at < expired {
                store.remove(TIMING_SCOPE, key);
            }
        }
    }

    let mut builder = UsageContributionBuilder::with_pricing(window.clone(), cache.pricing);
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
                read_native_timing_cached(path, &wanted_steps, &mut store, cancellation)?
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
    if result.stats.io_errors == 0
        && result.stats.malformed_lines == 0
        && result.stats.truncated_lines == 0
    {
        store.save_snapshot(&snapshot, &mut result);
    }
    store.finish(cancellation, &mut result.stats)?;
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
    let Ok(connection) = collector_sqlite::open_read_only(path, Duration::from_millis(300)) else {
        return Ok(result);
    };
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

/// 不再被引用的条目保留 30 天 (C258): 源目录暂时缺席后恢复时不必全部重解析。
const STALE_ENTRY_MILLIS: i64 = 30 * 24 * 60 * 60 * 1000;

/// 列出一个根下的全部会话及其文件身份, 不读取内容。
fn discover_sessions(
    root_index: usize,
    root: &Path,
    discovered: &mut Vec<DiscoveredSession>,
    stats: &mut ScanStats,
    cancellation: &CancellationToken,
) -> Result<(), SourceScanError> {
    // C258: 双根中只安装一方时，另一根不存在属正常缺席，不得每轮虚报 I/O 错误。
    let canonical_root = match fs::canonicalize(root) {
        Ok(path) => path,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(_) => {
            stats.io_errors = stats.io_errors.saturating_add(1);
            return Ok(());
        }
    };
    let entries = match fs::read_dir(root) {
        Ok(entries) => entries,
        Err(_) => {
            stats.io_errors = stats.io_errors.saturating_add(1);
            return Ok(());
        }
    };
    for entry in entries {
        cancellation.check()?;
        let Ok(entry) = entry else {
            stats.io_errors = stats.io_errors.saturating_add(1);
            continue;
        };
        let session_id = match entry.file_name().to_str().map(str::to_owned) {
            Some(value) if valid_session_id(&value) => value,
            _ => continue,
        };
        let is_dir = match entry.file_type() {
            Ok(kind) => kind.is_dir(),
            Err(_) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
                continue;
            }
        };
        if !is_dir {
            continue;
        }
        stats.files_visited = stats.files_visited.saturating_add(1);
        let transcript = canonical_root.join(&session_id).join(TRANSCRIPT_RELATIVE);
        let (canonical_transcript, metadata) = match regular_file(&transcript, 2) {
            Some(metadata) => (transcript, metadata),
            None => {
                // C341: 显式区分 NotFound（正常缺席）与权限/I/O 错误（不可判定），
                // 不再用 !is_file() 把 EACCES 静默吞成 files_skipped。
                match fs::metadata(&transcript) {
                    Ok(meta) if !meta.is_file() => {
                        stats.files_skipped = stats.files_skipped.saturating_add(1);
                        continue;
                    }
                    Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                        stats.files_skipped = stats.files_skipped.saturating_add(1);
                        continue;
                    }
                    Err(_) => {
                        stats.io_errors = stats.io_errors.saturating_add(1);
                        continue;
                    }
                    Ok(_) => {}
                }
                let Ok(canonical) = fs::canonicalize(&transcript) else {
                    stats.io_errors = stats.io_errors.saturating_add(1);
                    continue;
                };
                if !canonical.starts_with(&canonical_root) {
                    stats.files_skipped = stats.files_skipped.saturating_add(1);
                    continue;
                }
                let Ok(metadata) = fs::metadata(&canonical) else {
                    stats.io_errors = stats.io_errors.saturating_add(1);
                    continue;
                };
                (canonical, metadata)
            }
        };
        let native_db = root
            .parent()
            .map(|app| app.join("conversations").join(format!("{session_id}.db")))
            .and_then(|path| match fs::metadata(&path) {
                Ok(meta) if meta.is_file() => Some(path),
                Ok(_) => None,
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
                Err(_) => {
                    stats.io_errors = stats.io_errors.saturating_add(1);
                    None
                }
            });
        discovered.push(DiscoveredSession {
            root_index,
            session_id,
            transcript: canonical_transcript,
            file: JsonlFileSignature::from_metadata(&metadata),
            native_db,
        });
    }
    Ok(())
}

/// 普通文件且最近 `parents` 级目录都不是符号链接时返回其元数据: 此时路径本身即规范路径,
/// 不必逐级解析 (C317)。其余情形返回 `None`, 由调用方按完整规则判断。
fn regular_file(path: &Path, parents: usize) -> Option<fs::Metadata> {
    let metadata = fs::symlink_metadata(path)
        .ok()
        .filter(fs::Metadata::is_file)?;
    path.ancestors()
        .skip(1)
        .take(parents)
        .all(|parent| fs::symlink_metadata(parent).is_ok_and(|metadata| metadata.is_dir()))
        .then_some(metadata)
}

fn conversation_summaries(brain_root: &Path) -> Option<PathBuf> {
    let path = brain_root.parent()?.join("conversation_summaries.db");
    path.is_file().then_some(path)
}

fn describe_database(path: &Path, inputs: &mut SnapshotInputs) {
    match SqliteSignature::from_path(path) {
        Ok(signature) => signature.describe(inputs),
        Err(_) => inputs.text("unreadable"),
    }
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
    file: &JsonlFileSignature,
    (scope, key, identity): (&str, &str, &str),
    stored: Option<StoredFile>,
    store: &mut ScanStore,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
) -> Result<Vec<CachedStep>, SourceScanError> {
    // C258: 未命中时保留旧步骤作解析失败兜底。
    let mut old_steps = None;
    if let Some(stored) = stored.filter(|stored| stored.identity == identity) {
        let steps = store
            .payload(scope, key)
            .and_then(|payload| decode::<SessionSteps>(&payload));
        match steps {
            Some(SessionSteps(steps)) => {
                if decode::<JsonlFileSignature>(&stored.stamp).as_ref() == Some(file) {
                    stats.cache_hits = stats.cache_hits.saturating_add(1);
                    return Ok(steps);
                }
                old_steps = Some(steps);
            }
            None => stats.cache_corruptions = stats.cache_corruptions.saturating_add(1),
        }
    }
    stats.cache_invalidations = stats.cache_invalidations.saturating_add(1);
    match parse_transcript(transcript, window, cancellation, stats) {
        Ok(steps) => {
            stats.cache_rebuilds = stats.cache_rebuilds.saturating_add(1);
            let steps = SessionSteps(steps);
            store.put(scope, key, identity, encode(file), encode(&steps));
            store
                .flush_if_large(cancellation)
                .or_else(|error| match error {
                    SourceScanError::Io(_) => Ok(()),
                    error => Err(error),
                })?;
            Ok(steps.0)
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
    let Some(db) = conversation_summaries(brain_root) else {
        return HashMap::new();
    };
    let Ok(connection) = collector_sqlite::open_read_only(&db, Duration::from_millis(300)) else {
        return HashMap::new();
    };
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

fn path_key(path: &Path) -> String {
    format!("{:x}", Sha256::digest(path.to_string_lossy().as_bytes()))
}

#[cfg(test)]
mod tests;
