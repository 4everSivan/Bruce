//! Agent-specific local session and usage sources.
//!
//! The cache-backed Kimi JSONL adapter remains in `lib.rs`. This module owns
//! the other read-only sources that make up the existing agent-usage contract:
//! Claude, Codex, Grok, Pi, OpenCode, and ZCode. Submodules under `sources/`
//! split individual adapters and test suites by responsibility (C053).

mod antigravity;
mod codebuddy;
mod codex;
mod dsh;
mod jsonl_adapters;
mod sqlite_adapters;
#[cfg(test)]
mod tests_cache;
#[cfg(test)]
mod tests_codex_compressed;
#[cfg(test)]
mod tests_drift;
#[cfg(test)]
mod tests_dsh;
#[cfg(test)]
mod tests_grok;
#[cfg(test)]
mod tests_limits;
#[cfg(test)]
mod tests_race;
#[cfg(test)]
mod tests_snapshot;
#[cfg(test)]
mod tests_sources;
#[cfg(test)]
mod tests_zcode_requests;
mod timing;
mod zstd_stream;

pub use antigravity::scan_antigravity_cached;
pub use codex::{codex_roots_with_archives, scan_codex_cached_with_cancellation};
pub use dsh::scan_dsh_cached;
pub use jsonl_adapters::{
    scan_claude_cached, scan_codebuddy_cached, scan_grok_cached, scan_kimi_cli_cached,
    scan_kimi_tree_cached, scan_pi_cached,
};
pub use sqlite_adapters::{scan_opencode_cached, scan_zcode_cached};

// C126: 不走缓存的参照实现只供对拍用例使用, 不属于 collector-local 的对外接口。
#[cfg(test)]
pub(crate) use codebuddy::scan_codebuddy;
#[cfg(test)]
pub(crate) use codex::{scan_codex, scan_codex_cached, scan_codex_with_cancellation};
#[cfg(test)]
pub(crate) use dsh::scan_dsh_uncached;
#[cfg(test)]
pub(crate) use sqlite_adapters::{scan_opencode, scan_zcode};

use super::{read_bounded_line, trim_line_end, ScanStats, READ_BUFFER_BYTES};
use collector_domain::{
    CollectionWindow, UsageContribution, UsageContributionBuilder, UsageSample,
};
use collector_runtime::{CancellationToken, RuntimeError};
#[cfg(test)]
use jsonl_adapters::digest_source_key;
use serde_json::Value;
use sha2::{Digest, Sha256};
// C126: 目录遍历只剩参照实现使用
#[cfg(test)]
use std::collections::{BTreeMap, BTreeSet};
#[cfg(test)]
use std::fs;
use std::io;
use std::path::Path;
#[cfg(test)]
use std::path::PathBuf;
#[cfg(test)]
use std::time::UNIX_EPOCH;

#[derive(Debug, Clone)]
pub struct SourceScan {
    pub found: bool,
    pub contribution: UsageContribution,
    /// Request-granularity rows emitted beside the aggregate sample (design/14).
    pub requests: collector_domain::RequestRows,
    pub stats: ScanStats,
    /// 真实 schema / 读取故障 (artifact 中 agent 置 error, 诊断码
    /// `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE`, envelope Partial)。
    pub diagnostic: Option<String>,
    /// 信息级说明 (C198): 缓存自愈重建、会话副本取舍等, 用量完整或少计可解释;
    /// 以 `LOCAL_SOURCE_NOTICE` 输出并附在 agent note 后, 不改变 agent 状态。
    pub notice: Option<String>,
}

#[derive(Debug)]
pub enum SourceScanError {
    Io(io::Error),
    Runtime(RuntimeError),
}

impl From<io::Error> for SourceScanError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<RuntimeError> for SourceScanError {
    fn from(error: RuntimeError) -> Self {
        Self::Runtime(error)
    }
}

impl SourceScan {
    pub fn empty(window: &CollectionWindow) -> Self {
        Self {
            found: false,
            contribution: UsageContributionBuilder::new(window.clone()).contribution(),
            requests: collector_domain::RequestRows::default(),
            stats: ScanStats::default(),
            diagnostic: None,
            notice: None,
        }
    }
}

/// Request-log row key (design/14): the first 128 bits of
/// SHA-256(`{namespace}:{id}`) as 32 lowercase hex digits. Rows are persisted
/// under this key, so the byte layout must never change (C249 golden test).
pub(super) fn request_key(namespace: &str, id: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(namespace.as_bytes());
    hasher.update(b":");
    hasher.update(id.as_bytes());
    hasher.finalize()[..16]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

pub(super) fn finish(
    _window: &CollectionWindow,
    mut builder: UsageContributionBuilder,
    stats: ScanStats,
    found: bool,
) -> SourceScan {
    let contribution = builder.contribution();
    let requests = builder.take_requests();
    SourceScan {
        found,
        contribution,
        requests,
        stats,
        diagnostic: None,
        notice: None,
    }
}

pub(super) fn timestamp_number(value: Option<&Value>) -> Option<i64> {
    value
        .and_then(Value::as_i64)
        .or_else(|| {
            value
                .and_then(Value::as_u64)
                .and_then(|value| i64::try_from(value).ok())
        })
        .or_else(|| {
            value
                .and_then(Value::as_f64)
                .filter(|value| value.is_finite())
                .map(|value| value as i64)
        })
}

pub(super) fn number_u64(value: Option<&Value>) -> u64 {
    value
        .and_then(Value::as_u64)
        .or_else(|| {
            value
                .and_then(Value::as_i64)
                .and_then(|value| u64::try_from(value).ok())
        })
        .or_else(|| {
            value
                .and_then(Value::as_f64)
                .filter(|value| value.is_finite() && *value >= 0.0)
                .map(|value| value as u64)
        })
        .unwrap_or(0)
}

/// 解析前的字节级预筛 (C110): 行内不含任一 `needles` 子串时, 该行不可能产出用量
/// (各适配器的判定字段必须以这些字面量出现), 直接计为 ignored 而不构建 JSON DOM。
/// Claude Code 日志约 90% 字节在不含用量的 user / tool_result 行, 预筛可省去其全部解析。
pub(super) use crate::jsonl_cache::line_may_match;

pub(super) fn parse_json_line(line: &[u8], stats: &mut ScanStats) -> Option<Value> {
    match serde_json::from_slice(line) {
        Ok(value) => {
            stats.json_lines_parsed = stats.json_lines_parsed.saturating_add(1);
            Some(value)
        }
        Err(_) => {
            stats.malformed_lines = stats.malformed_lines.saturating_add(1);
            None
        }
    }
}

#[allow(clippy::too_many_arguments)]
pub(super) fn record(
    builder: &mut UsageContributionBuilder,
    timestamp_millis: i64,
    model: Option<&str>,
    input: u64,
    output: u64,
    cache_read: u64,
    cache_creation: u64,
    project: Option<&str>,
) {
    let _ = builder.record(UsageSample {
        timestamp_millis,
        model,
        input,
        output,
        cache_read,
        cache_creation,
        cache_creation_1h: 0,
        project,
    });
}

/// Claude Code 用量里 1 小时 TTL 的缓存写入 token (C107): `usage.cache_creation.
/// ephemeral_1h_input_tokens`; 旧日志无该拆分时为 0 (整体按 5 分钟写入计价)。
pub(super) fn claude_cache_creation_1h(usage: &Value) -> u64 {
    number_u64(
        usage
            .get("cache_creation")
            .and_then(|split| split.get("ephemeral_1h_input_tokens")),
    )
}

#[cfg(test)]
pub(super) fn record_claude_usage(builder: &mut UsageContributionBuilder, usage: &ClaudeUsage) {
    let _ = builder.record(UsageSample {
        timestamp_millis: usage.timestamp_millis,
        model: usage.model.as_deref(),
        input: usage.input,
        output: usage.output,
        cache_read: usage.cache_read,
        cache_creation: usage.cache_creation,
        cache_creation_1h: usage.cache_creation_1h,
        project: usage.project.as_deref(),
    });
}

pub(super) fn project_from_parent(path: &Path) -> Option<String> {
    path.parent()
        .and_then(Path::file_name)
        .and_then(|value| value.to_str())
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
}

pub(super) fn project_from_zcode(
    value: Option<String>,
    task_type: Option<String>,
) -> Option<String> {
    let mut project = value.and_then(|value| {
        Path::new(&value)
            .file_name()
            .and_then(|name| name.to_str())
            .filter(|name| !name.is_empty())
            .map(str::to_owned)
    });
    if task_type.as_deref() == Some("subagent_child") {
        if let Some(name) = project.as_mut() {
            name.push_str(" ·子代理");
        }
    }
    project
}

/// 与 lib.rs 缓存 walker / jsonl_cache 树遍历共用同一深度护栏 (C045).
#[cfg(test)]
const MAX_DIRECTORY_SCAN_DEPTH: usize = super::MAX_DIRECTORY_SCAN_DEPTH;

#[cfg(test)]
pub(super) fn scan_jsonl_tree<F>(
    root: &Path,
    cutoff_ts: f64,
    cancellation: &CancellationToken,
    mut callback: F,
) -> Result<ScanStats, SourceScanError>
where
    F: FnMut(&Path, f64, &[u8], &mut ScanStats),
{
    scan_jsonl_tree_impl(
        root,
        cutoff_ts,
        cancellation,
        &mut callback,
        #[cfg(test)]
        None,
    )
}

#[cfg(test)]
#[cfg(test)]
pub(super) fn scan_jsonl_tree_with_line_probe<F, P>(
    root: &Path,
    cutoff_ts: f64,
    cancellation: &CancellationToken,
    mut callback: F,
    mut line_probe: P,
) -> Result<ScanStats, SourceScanError>
where
    F: FnMut(&Path, f64, &[u8], &mut ScanStats),
    P: FnMut(),
{
    scan_jsonl_tree_impl(
        root,
        cutoff_ts,
        cancellation,
        &mut callback,
        Some(&mut line_probe),
    )
}

#[cfg(test)]
fn scan_jsonl_tree_impl<F>(
    root: &Path,
    cutoff_ts: f64,
    cancellation: &CancellationToken,
    callback: &mut F,
    #[cfg(test)] mut line_probe: Option<&mut dyn FnMut()>,
) -> Result<ScanStats, SourceScanError>
where
    F: FnMut(&Path, f64, &[u8], &mut ScanStats),
{
    let mut stats = ScanStats::default();
    let mut visited_dirs = BTreeSet::new();
    if let Ok(canonical) = fs::canonicalize(root) {
        visited_dirs.insert(canonical);
    }
    walk_jsonl_tree(
        root,
        cutoff_ts,
        cancellation,
        callback,
        &mut stats,
        0,
        &mut visited_dirs,
        #[cfg(test)]
        &mut line_probe,
    )?;
    Ok(stats)
}

// 参数含递归状态 (depth/visited_dirs) 与测试探针, 拆分结构体收益低于可读性损失.
#[allow(clippy::too_many_arguments)]
#[cfg(test)]
fn walk_jsonl_tree<F>(
    root: &Path,
    cutoff_ts: f64,
    cancellation: &CancellationToken,
    callback: &mut F,
    stats: &mut ScanStats,
    depth: usize,
    visited_dirs: &mut BTreeSet<PathBuf>,
    #[cfg(test)] line_probe: &mut Option<&mut dyn FnMut()>,
) -> Result<(), SourceScanError>
where
    F: FnMut(&Path, f64, &[u8], &mut ScanStats),
{
    cancellation.check()?;
    if depth > MAX_DIRECTORY_SCAN_DEPTH {
        return Ok(());
    }
    let entries = match fs::read_dir(root) {
        Ok(entries) => entries,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(error) if error.kind() == io::ErrorKind::PermissionDenied => {
            stats.io_errors = stats.io_errors.saturating_add(1);
            return Ok(());
        }
        Err(error) => return Err(error.into()),
    };
    for entry in entries {
        cancellation.check()?;
        let Ok(entry) = entry else {
            stats.io_errors = stats.io_errors.saturating_add(1);
            continue;
        };
        let path = entry.path();
        let Ok(metadata) = entry.metadata() else {
            stats.io_errors = stats.io_errors.saturating_add(1);
            continue;
        };
        if metadata.is_dir() {
            let canonical = fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
            if visited_dirs.insert(canonical) {
                walk_jsonl_tree(
                    &path,
                    cutoff_ts,
                    cancellation,
                    callback,
                    stats,
                    depth + 1,
                    visited_dirs,
                    #[cfg(test)]
                    line_probe,
                )?;
            }
            continue;
        }
        if !metadata.is_file() || path.extension().and_then(|value| value.to_str()) != Some("jsonl")
        {
            continue;
        }
        stats.files_visited = stats.files_visited.saturating_add(1);
        let modified = metadata
            .modified()
            .ok()
            .and_then(|value| value.duration_since(UNIX_EPOCH).ok())
            .map(|value| value.as_secs_f64())
            .unwrap_or(0.0);
        if modified < cutoff_ts {
            stats.files_skipped = stats.files_skipped.saturating_add(1);
            continue;
        }
        scan_jsonl_file(
            &path,
            modified,
            cancellation,
            callback,
            stats,
            &[],
            #[cfg(test)]
            line_probe,
        )?;
    }
    Ok(())
}

#[cfg(test)]
pub(super) fn scan_jsonl_file<F>(
    path: &Path,
    modified: f64,
    cancellation: &CancellationToken,
    callback: &mut F,
    stats: &mut ScanStats,
    usage_needles: &[&[u8]],
    #[cfg(test)] line_probe: &mut Option<&mut dyn FnMut()>,
) -> Result<u32, SourceScanError>
where
    F: FnMut(&Path, f64, &[u8], &mut ScanStats),
{
    let mut no_truncated = |_: &[u8]| {};
    scan_jsonl_file_with_truncated(
        path,
        modified,
        cancellation,
        callback,
        &mut no_truncated,
        stats,
        usage_needles,
        #[cfg(test)]
        line_probe,
    )
}

/// Same as [`scan_jsonl_file`] but also feeds the bounded prefix of an
/// over-limit truncated line to a timing observer (design/14 §4.2.11.2). Usage
/// probe/sentinel accounting remains tied to `usage_needles` only.
#[allow(clippy::too_many_arguments)]
pub(super) fn scan_jsonl_file_with_truncated<F, T>(
    path: &Path,
    modified: f64,
    cancellation: &CancellationToken,
    callback: &mut F,
    truncated_callback: &mut T,
    stats: &mut ScanStats,
    usage_needles: &[&[u8]],
    #[cfg(test)] line_probe: &mut Option<&mut dyn FnMut()>,
) -> Result<u32, SourceScanError>
where
    F: FnMut(&Path, f64, &[u8], &mut ScanStats),
    T: FnMut(&[u8]),
{
    cancellation.check()?;
    stats.files_scanned = stats.files_scanned.saturating_add(1);
    // C195: 超长且保留前缀命中 `usage_needles` 的行数 (疑似用量行)。
    let mut truncated_usage = 0_u32;
    // C197: 打开失败与读取失败一样上抛, 由调用方计 io_errors 并决定口径 —— 吞成 Ok 会让
    // Codex 按文件缓存把「没读到」当成「空文件」按文件身份落盘, 恢复可读后永久记 0。
    // C323: Codex 压缩会话 (`.jsonl.zst`) 在此透明解压, 行边界、超长行与取消语义不变。
    let mut reader = zstd_stream::open_jsonl_reader(path)?;
    let mut line_buffer = Vec::new();
    loop {
        cancellation.check()?;
        let Some(line) =
            read_bounded_line(&mut reader, super::MAX_JSONL_RECORD_BYTES, &mut line_buffer)?
        else {
            break;
        };
        stats.lines_seen = stats.lines_seen.saturating_add(1);
        stats.bytes_read = stats.bytes_read.saturating_add(line.bytes as u64);
        if line.truncated {
            stats.truncated_lines = stats.truncated_lines.saturating_add(1);
            if line_may_match(&line_buffer, usage_needles) {
                truncated_usage = truncated_usage.saturating_add(1);
            }
            truncated_callback(&line_buffer);
            continue;
        }
        let line = trim_line_end(&line_buffer);
        if line.is_empty() {
            continue;
        }
        callback(path, modified, line, stats);
        #[cfg(test)]
        if let Some(probe) = line_probe.as_deref_mut() {
            probe();
        }
    }
    Ok(truncated_usage)
}

/// Scan a Kimi Work or Kimi Code JSONL tree without the Kimi-specific cache.
/// Kimi Code's primary path continues to use the cache-backed scanner in the
/// parent module; this function is used for Kimi Work and source parity tests.
#[cfg(test)]
pub(crate) fn scan_kimi_tree(root: &Path, window: &CollectionWindow) -> SourceScan {
    scan_kimi_tree_with_cancellation(root, window, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

#[cfg(test)]
pub(crate) fn scan_kimi_tree_with_cancellation(
    root: &Path,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let mut builder = UsageContributionBuilder::new(window.clone());
    let stats = scan_jsonl_tree(root, window.cutoff_ts, cancellation, |_, _, line, stats| {
        let Some(value) = parse_json_line(line, stats) else {
            return;
        };
        if value.get("type").and_then(Value::as_str) != Some("usage.record") {
            stats.ignored_lines = stats.ignored_lines.saturating_add(1);
            return;
        }
        let Some(timestamp) = timestamp_number(value.get("time")) else {
            stats.malformed_lines = stats.malformed_lines.saturating_add(1);
            return;
        };
        let usage = value.get("usage");
        record(
            &mut builder,
            timestamp,
            value.get("model").and_then(Value::as_str),
            number_u64(usage.and_then(|value| value.get("inputOther"))),
            number_u64(usage.and_then(|value| value.get("output"))),
            number_u64(usage.and_then(|value| value.get("inputCacheRead"))),
            number_u64(usage.and_then(|value| value.get("inputCacheCreation"))),
            None,
        );
        stats.usage_records = stats.usage_records.saturating_add(1);
    })?;
    Ok(finish(
        window,
        builder,
        stats.clone(),
        stats.files_scanned > 0,
    ))
}

/// 参照实现的去重用量 (C176 起缓存路径改用紧凑表示, 此类型只在测试构建中存在)。
#[cfg(test)]
#[derive(Debug, Clone, Default)]
pub(super) struct ClaudeUsage {
    pub(super) input: u64,
    pub(super) output: u64,
    pub(super) cache_read: u64,
    pub(super) cache_creation: u64,
    /// cache_creation 中按 1 小时 TTL 写入的部分 (C107)。
    pub(super) cache_creation_1h: u64,
    pub(super) timestamp_millis: i64,
    pub(super) model: Option<String>,
    pub(super) project: Option<String>,
}

/// Scan Claude Code assistant messages, coalescing repeated writes of one
/// message id so an in-progress skeleton is not counted as real usage.
#[cfg(test)]
pub(crate) fn scan_claude(root: &Path, window: &CollectionWindow) -> SourceScan {
    scan_claude_with_cancellation(root, window, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

#[cfg(test)]
pub(crate) fn scan_claude_with_cancellation(
    root: &Path,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let mut best = BTreeMap::<String, ClaudeUsage>::new();
    let mut direct = Vec::<ClaudeUsage>::new();
    let stats = scan_jsonl_tree(
        root,
        window.cutoff_ts,
        cancellation,
        |path, _, line, stats| {
            let Some(value) = parse_json_line(line, stats) else {
                return;
            };
            if value.get("type").and_then(Value::as_str) != Some("assistant") {
                return;
            }
            let Some(timestamp) = value
                .get("timestamp")
                .and_then(Value::as_str)
                .and_then(|value| window.epoch_from_iso(value))
                .map(|value| value.saturating_mul(1000))
            else {
                return;
            };
            let message = value.get("message").unwrap_or(&Value::Null);
            let usage = message.get("usage").unwrap_or(&Value::Null);
            let project = project_from_parent(path).map(|mut project| {
                if path
                    .components()
                    .any(|part| part.as_os_str() == "subagents")
                {
                    project.push_str(" ·子代理");
                }
                project
            });
            let usage = ClaudeUsage {
                input: number_u64(usage.get("input_tokens")),
                output: number_u64(usage.get("output_tokens")),
                cache_read: number_u64(usage.get("cache_read_input_tokens")),
                cache_creation: number_u64(usage.get("cache_creation_input_tokens")),
                cache_creation_1h: claude_cache_creation_1h(usage),
                timestamp_millis: timestamp,
                model: message
                    .get("model")
                    .and_then(Value::as_str)
                    .map(str::to_owned),
                project,
            };
            let id = message.get("id").and_then(Value::as_str);
            if let Some(id) = id {
                let entry = best
                    .entry(digest_source_key("claude-message", id))
                    .or_default();
                entry.input = entry.input.max(usage.input);
                entry.output = entry.output.max(usage.output);
                entry.cache_read = entry.cache_read.max(usage.cache_read);
                entry.cache_creation = entry.cache_creation.max(usage.cache_creation);
                entry.cache_creation_1h = entry.cache_creation_1h.max(usage.cache_creation_1h);
                entry.timestamp_millis = usage.timestamp_millis;
                entry.model = usage.model;
                entry.project = usage.project;
            } else {
                direct.push(usage);
            }
            stats.usage_records = stats.usage_records.saturating_add(1);
        },
    )?;
    let mut builder = UsageContributionBuilder::new(window.clone());
    for usage in best.into_values().chain(direct) {
        record_claude_usage(&mut builder, &usage);
    }
    Ok(finish(
        window,
        builder,
        stats.clone(),
        stats.files_scanned > 0,
    ))
}

/// Grok 消息级时间 (毫秒, C194): 有 `timestamp` / `created_at` / `createdAt` (ISO 或秒 / 毫秒数值)
/// 时优先使用; 没有时调用方退回文件 mtime。
pub(super) fn grok_message_timestamp(value: &Value, window: &CollectionWindow) -> Option<i64> {
    ["timestamp", "created_at", "createdAt"]
        .iter()
        .filter_map(|field| value.get(*field))
        .find_map(|field| match field {
            Value::String(text) => window.epoch_from_iso(text).map(|seconds| seconds * 1000),
            _ => timestamp_number(Some(field)).map(|number| {
                if number < 100_000_000_000 {
                    number * 1000
                } else {
                    number
                }
            }),
        })
}

pub(super) fn grok_content(value: Option<&Value>) -> String {
    match value {
        Some(Value::String(value)) => value.clone(),
        Some(Value::Array(values)) => values
            .iter()
            .filter_map(|value| match value {
                Value::String(value) => Some(value.clone()),
                Value::Object(value) => {
                    value.get("text").and_then(Value::as_str).map(str::to_owned)
                }
                _ => None,
            })
            .collect::<Vec<_>>()
            .join(" "),
        _ => String::new(),
    }
}

#[cfg(test)]
pub(crate) fn scan_grok(roots: &[PathBuf], window: &CollectionWindow) -> SourceScan {
    scan_grok_with_cancellation(roots, window, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

#[cfg(test)]
pub(crate) fn scan_grok_with_cancellation(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let mut builder = UsageContributionBuilder::new(window.clone());
    let mut stats = ScanStats::default();
    for root in roots {
        let current = scan_jsonl_tree(
            root,
            window.cutoff_ts,
            cancellation,
            |path, modified, line, stats| {
                let Some(value) = parse_json_line(line, stats) else {
                    return;
                };
                let kind = value.get("type").and_then(Value::as_str);
                if kind != Some("user") && kind != Some("assistant") {
                    return;
                }
                let content = grok_content(value.get("content"));
                if content.is_empty() {
                    return;
                }
                let tokens = (content.chars().count() as u64 / 4).max(1);
                let project = path
                    .parent()
                    .and_then(Path::parent)
                    .and_then(Path::file_name)
                    .and_then(|value| value.to_str());
                record(
                    &mut builder,
                    grok_message_timestamp(&value, window).unwrap_or((modified * 1000.0) as i64),
                    Some("grok"),
                    if kind == Some("user") { tokens } else { 0 },
                    if kind == Some("assistant") { tokens } else { 0 },
                    0,
                    0,
                    project,
                );
                stats.usage_records = stats.usage_records.saturating_add(1);
            },
        );
        match current {
            Ok(current) => stats.merge(current),
            Err(SourceScanError::Runtime(error)) => return Err(error.into()),
            Err(SourceScanError::Io(_)) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
            }
        }
    }
    Ok(finish(
        window,
        builder,
        stats.clone(),
        stats.files_scanned > 0,
    ))
}

#[cfg(test)]
pub(crate) fn scan_pi(root: &Path, window: &CollectionWindow) -> SourceScan {
    scan_pi_with_cancellation(root, window, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

#[cfg(test)]
pub(crate) fn scan_pi_with_cancellation(
    root: &Path,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let mut builder = UsageContributionBuilder::new(window.clone());
    let stats = scan_jsonl_tree(
        root,
        window.cutoff_ts,
        cancellation,
        |path, _, line, stats| {
            let Some(value) = parse_json_line(line, stats) else {
                return;
            };
            let kind = value.get("type").and_then(Value::as_str);
            if kind == Some("session") {
                return;
            }
            if kind != Some("message") {
                return;
            }
            let message = value.get("message").unwrap_or(&Value::Null);
            if message.get("role").and_then(Value::as_str) != Some("assistant") {
                return;
            }
            let usage = message.get("usage").unwrap_or(&Value::Null);
            if usage.is_null() {
                return;
            }
            let timestamp = timestamp_number(message.get("timestamp")).or_else(|| {
                value
                    .get("timestamp")
                    .and_then(Value::as_str)
                    .and_then(|value| window.epoch_from_iso(value).map(|value| value * 1000))
            });
            let Some(timestamp) = timestamp else { return };
            let project = project_from_parent(path);
            record(
                &mut builder,
                if timestamp < 10_000_000_000 {
                    timestamp * 1000
                } else {
                    timestamp
                },
                message.get("model").and_then(Value::as_str),
                number_u64(usage.get("input")),
                number_u64(usage.get("output")).saturating_add(number_u64(usage.get("reasoning"))),
                number_u64(usage.get("cacheRead")),
                number_u64(usage.get("cacheWrite")),
                project.as_deref(),
            );
            stats.usage_records = stats.usage_records.saturating_add(1);
        },
    )?;
    Ok(finish(
        window,
        builder,
        stats.clone(),
        stats.files_scanned > 0,
    ))
}
