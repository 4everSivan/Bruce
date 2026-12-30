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

use super::{read_bounded_line, trim_line_end, ScanStats, READ_BUFFER_BYTES};
use collector_domain::{
    CollectionWindow, UsageContribution, UsageContributionBuilder, UsageSample,
};
use collector_runtime::{CancellationToken, RuntimeError};
use serde_json::Value;
use sha2::{Digest, Sha256};
// C126: 目录遍历只剩参照实现使用
#[cfg(test)]
use std::collections::BTreeSet;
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
    pricing: &collector_domain::PricingTable,
    timestamp_millis: i64,
    model: Option<&str>,
    input: u64,
    output: u64,
    cache_read: u64,
    cache_creation: u64,
    project: Option<&str>,
) {
    let _ = builder.record(
        UsageSample {
            timestamp_millis,
            model,
            input,
            output,
            cache_read,
            cache_creation,
            cache_creation_1h: 0,
            project,
        },
        pricing,
    );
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
    let mut stats = ScanStats::default();
    let mut visited_dirs = BTreeSet::new();
    if let Ok(canonical) = fs::canonicalize(root) {
        visited_dirs.insert(canonical);
    }
    walk_jsonl_tree(
        root,
        cutoff_ts,
        cancellation,
        &mut callback,
        &mut stats,
        0,
        &mut visited_dirs,
    )?;
    Ok(stats)
}

#[cfg(test)]
fn walk_jsonl_tree<F>(
    root: &Path,
    cutoff_ts: f64,
    cancellation: &CancellationToken,
    callback: &mut F,
    stats: &mut ScanStats,
    depth: usize,
    visited_dirs: &mut BTreeSet<PathBuf>,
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
        scan_jsonl_file(&path, modified, cancellation, callback, stats, &[])?;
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
    }
    Ok(truncated_usage)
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
