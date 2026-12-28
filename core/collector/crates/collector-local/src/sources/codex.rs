use super::timing::{parse_iso_millis, scan_head_fields, LINE_HEAD_BYTES};
use super::zstd_stream::is_compressed_jsonl;
use super::{
    finish, line_may_match, number_u64, parse_json_line, scan_jsonl_file_with_truncated,
    SourceScan, SourceScanError,
};
use crate::cache_util::{
    file_identity, fingerprint_head_tail, load_json_cache, source_roots_digest, write_json_atomic,
    CacheLoad,
};
use crate::jsonl_cache::{
    file_drift_notice, truncated_usage_notice, CachedUsageObservation, UsageProbe,
    FILE_DRIFT_STREAK,
};

/// Codex rollout 中参与聚合的行类型 (C110 解析前预筛; C190 起含单次响应记录)。
const CODEX_NEEDLES: &[&[u8]] = &[b"turn_context", b"token_count", b"token_usage_record"];
/// Timing lines consumed by the lightweight head scanner (no DOM).
const CODEX_TIMING_NEEDLES: &[&[u8]] = &[
    b"\"response_item\"",
    b"\"event_msg\"",
    b"\"turn_context\"",
    b"\"token_usage_record\"",
];
const CODEX_SAME_FLUSH_SLACK_MS: i64 = 100;

/// 头尾指纹只读的定长块 (C117): 与 jsonl 缓存的头部/尾部段大小一致。
const CODEX_FINGERPRINT_CHUNK_BYTES: u64 = 64 * 1024;
use crate::{for_each_parallel, source_parse_threads, ScanStats, MAX_DIRECTORY_SCAN_DEPTH};
use collector_domain::{
    normalize_provider_id, CollectionWindow, RequestRecord, RequestTiming, UsageContributionBuilder,
};
use collector_runtime::CancellationToken;
use serde::de::Error as _;
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::borrow::Cow;
use std::cmp::Ordering;
use std::collections::{hash_map::Entry, BTreeMap, BTreeSet, HashMap};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering as AtomicOrdering};
use std::sync::Mutex;
use std::time::{Duration, Instant, UNIX_EPOCH};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
struct CodexTokenCounters {
    /// 含缓存读取与缓存写入的总输入 (OpenAI usage 口径)。
    input: u64,
    cache_read: u64,
    /// C193: Codex 0.164+ 的 `cache_write_input_tokens`, 同样包含在 input 内
    /// (Codex 解析用例: input 100 = cached 40 + cache_write 60, total = input + output)。
    cache_write: u64,
    output: u64,
}

impl CodexTokenCounters {
    const ZERO: Self = Self {
        input: 0,
        cache_read: 0,
        cache_write: 0,
        output: 0,
    };

    fn is_zero(&self) -> bool {
        *self == Self::ZERO
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct CodexTokenSignature {
    total: Option<CodexTokenCounters>,
    last: Option<CodexTokenCounters>,
}

fn codex_counter(value: &Value, names: &[&str]) -> u64 {
    names
        .iter()
        .find_map(|name| value.get(*name))
        .map(|value| number_u64(Some(value)))
        .unwrap_or(0)
}

fn codex_token_counters(value: Option<&Value>) -> Option<CodexTokenCounters> {
    let value = value?;
    let object = value.as_object()?;
    let has_supported_field = [
        "input_tokens",
        "cached_input_tokens",
        "cache_read_input_tokens",
        "cache_write_input_tokens",
        "output_tokens",
        "total_tokens",
    ]
    .iter()
    .any(|field| object.contains_key(*field));
    if !has_supported_field {
        return None;
    }
    Some(CodexTokenCounters {
        input: codex_counter(value, &["input_tokens"]),
        cache_read: codex_counter(value, &["cached_input_tokens", "cache_read_input_tokens"]),
        cache_write: codex_counter(value, &["cache_write_input_tokens"]),
        output: codex_counter(value, &["output_tokens"]),
    })
}

/// C190: 单次响应记录行 (`type = token_usage_record`) 只取 response_id 与 usage。
#[derive(Deserialize)]
struct CodexUsageRecordLine {
    #[serde(rename = "type")]
    kind: Option<String>,
    payload: Option<CodexUsageRecord>,
}

/// design/17 §4.2.2: lightweight streaming deserialization for the
/// `session_meta` line. Only `type` and `payload.model_provider` are kept;
/// large fields such as `base_instructions` are skipped by serde without a DOM.
#[derive(Deserialize)]
struct CodexSessionMetaLine {
    #[serde(rename = "type")]
    kind: Option<String>,
    payload: Option<CodexSessionMetaPayload>,
}

#[derive(Deserialize)]
struct CodexSessionMetaPayload {
    model_provider: Option<String>,
}

#[derive(Deserialize)]
struct CodexUsageRecord {
    response_id: Option<String>,
    usage: Option<CodexRecordUsage>,
}

#[derive(Deserialize)]
struct CodexRecordUsage {
    input_tokens: Option<u64>,
    cached_input_tokens: Option<u64>,
    cache_read_input_tokens: Option<u64>,
    cache_write_input_tokens: Option<u64>,
    output_tokens: Option<u64>,
}

impl CodexUsageRecord {
    /// 与 `codex_token_counters` 同口径的计数; 缺 response_id 或 usage 时不登记。
    fn into_pending(self) -> Option<(String, CodexTokenCounters)> {
        let response_id = self.response_id.filter(|id| !id.is_empty())?;
        let usage = self.usage?;
        Some((
            response_id,
            CodexTokenCounters {
                input: usage.input_tokens.unwrap_or(0),
                cache_read: usage
                    .cached_input_tokens
                    .or(usage.cache_read_input_tokens)
                    .unwrap_or(0),
                cache_write: usage.cache_write_input_tokens.unwrap_or(0),
                output: usage.output_tokens.unwrap_or(0),
            },
        ))
    }
}

fn codex_token_signature(info: &Value) -> Option<CodexTokenSignature> {
    let total = codex_token_counters(info.get("total_token_usage"));
    let last = codex_token_counters(info.get("last_token_usage"));
    (total.is_some() || last.is_some()).then_some(CodexTokenSignature { total, last })
}

fn codex_snapshot_source(payload: &Value) -> Option<String> {
    payload
        .get("rate_limits")
        .and_then(|value| value.get("limit_id"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
}

fn codex_delta(
    previous: Option<&CodexTokenCounters>,
    current: &CodexTokenCounters,
) -> CodexTokenCounters {
    let Some(previous) = previous else {
        return *current;
    };
    CodexTokenCounters {
        input: current.input.saturating_sub(previous.input),
        cache_read: current.cache_read.saturating_sub(previous.cache_read),
        cache_write: current.cache_write.saturating_sub(previous.cache_write),
        output: current.output.saturating_sub(previous.output),
    }
}

/// C191: 累计计数任一分量低于高水位即为回退。
fn codex_counters_rolled_back(
    high_water: &CodexTokenCounters,
    current: &CodexTokenCounters,
) -> bool {
    current.input < high_water.input
        || current.cache_read < high_water.cache_read
        || current.cache_write < high_water.cache_write
        || current.output < high_water.output
}

fn update_codex_high_water(high_water: &mut CodexTokenCounters, current: &CodexTokenCounters) {
    high_water.input = high_water.input.max(current.input);
    high_water.cache_read = high_water.cache_read.max(current.cache_read);
    high_water.cache_write = high_water.cache_write.max(current.cache_write);
    high_water.output = high_water.output.max(current.output);
}

#[derive(Debug, Clone)]
pub(super) struct CodexFileCandidate {
    pub(super) path: PathBuf,
    pub(super) modified: f64,
    /// 缓存身份用的整数纳秒 mtime: f64 秒经 JSON 往返会差 1 ULP (C117)。
    pub(super) modified_ns: u64,
    pub(super) size: u64,
    pub(super) digest: Option<String>,
    pub(super) device: u64,
    pub(super) inode: u64,
}

/// codex 文件收集的递归护栏 (C045): 深度上限 + 已访问目录 canonical 集合。
/// 与 `walk_jsonl_tree` / `jsonl_cache::visit_tree` 使用同一套判定语义,
/// 防止 symlink 环导致无限递归 (栈溢出/路径无限增长)。
#[derive(Default)]
#[cfg_attr(not(test), allow(dead_code))]
pub(super) struct CodexTreeGuard {
    visited_dirs: BTreeSet<PathBuf>,
}

pub(super) fn collect_codex_files(
    root: &Path,
    cutoff_ts: f64,
    cancellation: &CancellationToken,
    groups: &mut BTreeMap<String, Vec<CodexFileCandidate>>,
    stats: &mut ScanStats,
    guard: &mut CodexTreeGuard,
    depth: usize,
) -> Result<(), SourceScanError> {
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
            let canonical_dir = fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
            if guard.visited_dirs.insert(canonical_dir) {
                collect_codex_files(
                    &path,
                    cutoff_ts,
                    cancellation,
                    groups,
                    stats,
                    guard,
                    depth + 1,
                )?;
            }
            continue;
        }
        // C323: Codex 会把约一周前的 rollout 压缩为 `.jsonl.zst`, 与未压缩文件同样收集。
        let is_session = path.extension().and_then(|value| value.to_str()) == Some("jsonl")
            || is_compressed_jsonl(&path);
        if !metadata.is_file() || !is_session {
            continue;
        }
        stats.files_visited = stats.files_visited.saturating_add(1);
        let since_epoch = metadata
            .modified()
            .ok()
            .and_then(|value| value.duration_since(UNIX_EPOCH).ok())
            .unwrap_or_default();
        let modified = since_epoch.as_secs_f64();
        if modified < cutoff_ts {
            stats.files_skipped = stats.files_skipped.saturating_add(1);
            continue;
        }

        cancellation.check()?;
        let canonical = fs::canonicalize(&path).unwrap_or(path);
        let file_name = canonical
            .file_name()
            .and_then(|value| value.to_str())
            .unwrap_or_default();
        // C323: 同一 rollout 的压缩、未压缩与归档副本同名归组, 按单次响应去重键取并集。
        let session_name = file_name.strip_suffix(".zst").unwrap_or(file_name);
        let (group_key, digest) =
            if session_name.starts_with("rollout-") && session_name.ends_with(".jsonl") {
                (format!("rollout:{session_name}"), None)
            } else {
                cancellation.check()?;
                match fingerprint_head_tail(
                    &canonical,
                    metadata.len(),
                    CODEX_FINGERPRINT_CHUNK_BYTES,
                    cancellation,
                ) {
                    Ok(fingerprint) => (format!("content:{fingerprint}"), Some(fingerprint)),
                    Err(SourceScanError::Runtime(error)) => return Err(error.into()),
                    Err(_) => {
                        stats.io_errors = stats.io_errors.saturating_add(1);
                        (format!("path:{}", canonical.display()), None)
                    }
                }
            };
        let (device, inode) = file_identity(&metadata);
        groups
            .entry(group_key)
            .or_default()
            .push(CodexFileCandidate {
                path: canonical,
                modified,
                modified_ns: since_epoch.as_nanos() as u64,
                size: metadata.len(),
                digest,
                device,
                inode,
            });
    }
    Ok(())
}

/// 同名 rollout 即同一会话 (文件名含会话 UUID)。组内按偏好排序 (size 大者优先); 与首份
/// 物理相同 (硬链接) 或内容相同 (同 size + 头尾指纹) 的副本零解析跳过, 其余副本保留,
/// 逐份解析后由 `merge_codex_copies` 按单次响应去重键取并集 (C190)。组按首份路径排序。
fn resolve_codex_files(
    groups: BTreeMap<String, Vec<CodexFileCandidate>>,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
) -> Result<Vec<Vec<CodexFileCandidate>>, SourceScanError> {
    let mut resolved = Vec::new();
    for (_, mut group) in groups {
        cancellation.check()?;
        sort_codex_candidates(&mut group, cancellation)?;
        let winner = group.remove(0);
        let mut members = Vec::with_capacity(1 + group.len());
        if !group.is_empty() {
            stats.duplicate_session_groups = stats.duplicate_session_groups.saturating_add(1);
            let winner_digest = match candidate_digest(&winner, cancellation) {
                Ok(digest) => Some(digest),
                Err(SourceScanError::Runtime(error)) => return Err(error.into()),
                Err(SourceScanError::Io(_)) => None,
            };
            for candidate in group {
                cancellation.check()?;
                // 硬链接副本 (同 dev+inode) 是同一物理文件, 零 IO 判等;
                // Orca 的 codex-accounts 与 runtime-home 即此形态, 免去 GB 级重读.
                let hard_link = winner.inode != 0
                    && candidate.inode == winner.inode
                    && candidate.device == winner.device;
                let identical = hard_link
                    || (candidate.size == winner.size
                        && match (&winner_digest, candidate_digest(&candidate, cancellation)) {
                            (_, Err(SourceScanError::Runtime(error))) => return Err(error.into()),
                            (Some(winner), Ok(digest)) => winner == &digest,
                            _ => false,
                        });
                if identical {
                    stats.duplicate_files_skipped = stats.duplicate_files_skipped.saturating_add(1);
                } else {
                    members.push(candidate);
                }
            }
        }
        members.insert(0, winner);
        resolved.push(members);
    }
    cancellation.check()?;
    resolved.sort_by(|left, right| left[0].path.cmp(&right[0].path));
    Ok(resolved)
}

fn observation_total(observation: &CachedUsageObservation) -> u64 {
    observation
        .input
        .saturating_add(observation.output)
        .saturating_add(observation.cache_read)
        .saturating_add(observation.cache_creation)
}

/// 旧版 rollout (无单次响应记录) 的回退去重键: token_count 毫秒时间戳 + 本次用量。
fn codex_signature_key(timestamp_millis: i64, input: u64, cache_read: u64, output: u64) -> String {
    format!("t:{timestamp_millis}:{input}:{cache_read}:{output}")
}

fn observation_dedupe_key(observation: &CachedUsageObservation) -> Cow<'_, str> {
    match observation.dedupe_key.as_deref() {
        Some(key) => Cow::Borrowed(key),
        None => Cow::Owned(codex_signature_key(
            observation.timestamp_millis,
            // C253: 存储的 input 已扣除 cache_read 与 cache_creation，回退键必须把两者
            // 都加回才能还原旧版 rollout 的原始输入 (此前漏加 cache_creation)。
            observation
                .input
                .saturating_add(observation.cache_read)
                .saturating_add(observation.cache_creation),
            observation.cache_read,
            observation.output,
        )),
    }
}

fn codex_request(
    observation: &CachedUsageObservation,
    provider_id: Option<&str>,
) -> Option<RequestRecord> {
    let key = observation.dedupe_key.as_deref()?;
    Some(RequestRecord {
        key: super::request_key("codex-request", key),
        timestamp_millis: observation.timestamp_millis,
        model: observation.model.clone(),
        raw_model: observation.model.clone(),
        provider_id: provider_id.map(str::to_owned),
        project: observation.project.clone(),
        input: observation.input,
        output: observation.output,
        cache_read: observation.cache_read,
        cache_creation: observation.cache_creation,
        cache_creation_1h: observation.cache_creation_1h,
        fidelity: "exact".to_owned(),
        timing: observation.timing,
    })
}

/// 同一会话各副本的观测按单次响应去重键取并集 (C190)。副本的共享前缀逐字节相同, 同一次
/// 响应在各副本中得到同一个键; 每个键保留该键下总量最大的那份副本的观测 —— 值一致时取
/// 偏好靠前的副本, 同一 response_id 取值不一致时取大, 不会把同一次响应计两次。
/// 返回合并后的 (观测, provider_id) (按副本偏好、文件内原顺序) 与是否分叉: 只要有键来自
/// 首份以外的副本, 或同一键在副本间取值不一致, 即为分叉; 短副本是长副本前缀时不算分叉。
/// 主副本缺 provider 时, 按已确定性排序的副本偏好序取同去重键的首个非空 provider。
fn merge_codex_copies<'a>(
    copies: &[&'a [CachedUsageObservation]],
) -> (Vec<(&'a CachedUsageObservation, Option<&'a str>)>, bool) {
    if let [only] = copies {
        return (
            only.iter()
                .map(|observation| (observation, observation.provider_id.as_deref()))
                .collect(),
            false,
        );
    }
    let mut chosen: HashMap<Cow<'a, str>, (usize, u64, bool)> = HashMap::new();
    let mut selected_provider: HashMap<Cow<'a, str>, &'a str> = HashMap::new();
    let mut disagreement = false;
    for (index, copy) in copies.iter().enumerate() {
        let mut totals: HashMap<Cow<'a, str>, (u64, bool)> = HashMap::new();
        for observation in copy.iter() {
            let key = observation_dedupe_key(observation);
            if let Some(provider_id) = observation.provider_id.as_deref() {
                selected_provider.entry(key.clone()).or_insert(provider_id);
            }
            let entry = totals.entry(key).or_insert((0, false));
            entry.0 = entry.0.saturating_add(observation_total(observation));
            entry.1 |= observation.timing.is_some();
        }
        for (key, (total, has_timing)) in totals {
            match chosen.entry(key) {
                Entry::Vacant(entry) => {
                    entry.insert((index, total, has_timing));
                }
                Entry::Occupied(mut entry) => {
                    let best_total = entry.get().1;
                    disagreement |= best_total != total;
                    let best_timing = entry.get().2;
                    if total > best_total || (total == best_total && has_timing && !best_timing) {
                        entry.insert((index, total, has_timing));
                    }
                }
            }
        }
    }
    let diverged = disagreement || chosen.values().any(|(index, _, _)| *index != 0);
    let merged = copies
        .iter()
        .enumerate()
        .flat_map(|(index, copy)| {
            let chosen = &chosen;
            let selected_provider = &selected_provider;
            copy.iter().filter_map(move |observation| {
                let key = observation_dedupe_key(observation);
                let (owner, _, _) = chosen.get(&key)?;
                if *owner != index {
                    return None;
                }
                let provider_id = observation
                    .provider_id
                    .as_deref()
                    .or_else(|| selected_provider.get(&key).copied());
                Some((observation, provider_id))
            })
        })
        .collect();
    (merged, diverged)
}

fn diverged_copies_notice(groups: u64) -> String {
    format!("Codex 会话副本已分叉, 已按单次响应合并 (会话组: {groups})")
}

fn sort_codex_candidates(
    candidates: &mut [CodexFileCandidate],
    cancellation: &CancellationToken,
) -> Result<(), SourceScanError> {
    let cancellation_error = std::cell::Cell::new(None);
    candidates.sort_by(|left, right| match cancellation.check() {
        Ok(()) => candidate_preference(left, right),
        Err(error) => {
            cancellation_error.set(Some(error));
            Ordering::Equal
        }
    });
    cancellation_error
        .get()
        .map_or(Ok(()), |error| Err(error.into()))
}

fn candidate_preference(left: &CodexFileCandidate, right: &CodexFileCandidate) -> Ordering {
    right
        .size
        .cmp(&left.size)
        .then_with(|| {
            right
                .modified
                .partial_cmp(&left.modified)
                .unwrap_or(Ordering::Equal)
        })
        .then_with(|| left.path.cmp(&right.path))
}

fn candidate_digest(
    candidate: &CodexFileCandidate,
    cancellation: &CancellationToken,
) -> Result<String, SourceScanError> {
    cancellation.check()?;
    match &candidate.digest {
        Some(digest) => Ok(digest.clone()),
        None => fingerprint_head_tail(
            &candidate.path,
            candidate.size,
            CODEX_FINGERPRINT_CHUNK_BYTES,
            cancellation,
        ),
    }
}

/// Scan Codex CLI and Orca rollout JSONL files.  The quota snapshot remains a
/// provider concern; this function only builds the local token contribution.
#[cfg(test)]
pub(crate) fn scan_codex(roots: &[PathBuf], window: &CollectionWindow) -> SourceScan {
    scan_codex_with_cancellation(roots, window, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

#[cfg(test)]
pub(crate) fn scan_codex_with_cancellation(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let mut stats = ScanStats::default();
    let mut groups = BTreeMap::<String, Vec<CodexFileCandidate>>::new();
    for root in roots {
        let mut guard = CodexTreeGuard::default();
        match collect_codex_files(
            root,
            window.cutoff_ts,
            cancellation,
            &mut groups,
            &mut stats,
            &mut guard,
            0,
        ) {
            Ok(()) => {}
            Err(SourceScanError::Runtime(error)) => return Err(error.into()),
            Err(SourceScanError::Io(_)) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
            }
        }
    }
    let groups = resolve_codex_files(groups, cancellation, &mut stats)?;
    let mut builder = UsageContributionBuilder::new(window.clone());
    scan_selected_codex(groups, window, cancellation, &mut builder, &mut stats)?;
    let mut result = finish(window, builder, stats.clone(), stats.files_scanned > 0);
    if stats.conflict_session_groups > 0 {
        result.notice = Some(diverged_copies_notice(stats.conflict_session_groups));
    }
    Ok(result)
}

// ---- Codex 按文件观测缓存 (C117) ----
//
// Codex rollout 文件是 append-only: 同一 (path, size, mtime, dev, inode) 身份即同一内容。
// 每个选中文件缓存其解析出的、与窗口无关的用量观测; 下次刷新只重解析身份变化的文件
// (通常只有正在进行的会话), 其余直接复用, 再按当前窗口聚合。
// 旧实现以整树身份签名 + 按窗口聚合的快照为缓存: 任一文件追加、跨日或改窗口长度都会
// 让整树重读, 且每轮都要为全部候选文件读取头尾指纹来计算签名。

/// 观测值格式变化或 Codex 解析规则变化时必须升级, 令旧缓存整体重建。
/// v1 (C117); v2 (C190): 每条观测带单次响应去重键 (`r:<response_id>` / `t:<毫秒时间戳>`),
/// 供同会话副本取并集 —— 升版同时让 C197 前被写成空观测的条目整体重解析一次;
/// v3 (C191): 仅含累计计数的事件在计数回退时按新基线计量, 条目记录回退次数;
/// v4 (C193): 计入 `cache_write_input_tokens` (单列 cache_creation, 从 input 扣除), 条目带口径哨兵。
/// v6 (design/17 §4.2.2): 每条观测携带 `provider_id` (文件级 providers 驻留表).
const CODEX_FILE_CACHE_SCHEMA: u32 = 6;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
struct CodexFileCache {
    schema_version: u32,
    /// 解析无时区时间戳所用的时区; 天数 / today 不进身份。
    timezone: String,
    files: BTreeMap<String, CodexFileEntry>,
}

#[derive(Debug, Clone, PartialEq)]
struct CodexFileEntry {
    size: u64,
    /// 整数纳秒: serde_json 默认浮点解析不保证往返精确, f64 秒约 1/8 的 mtime
    /// 读回后差 1 ULP, 会让未变化的文件每轮都判为变化 (与 JSONL / SQLite 缓存同口径)。
    modified_ns: u64,
    device: u64,
    inode: u64,
    observations: Vec<CachedUsageObservation>,
    /// C191: 仅含累计计数的事件中累计值回退 (按新基线重置) 的次数; 随条目持久化,
    /// 命中缓存的轮次说明同样可见。
    counter_resets: u32,
    /// C193: usage 口径哨兵, 命中缓存的轮次同样可见。
    usage_probe: UsageProbe,
}

#[derive(Serialize, Deserialize)]
struct CodexFileEntryWire {
    size: u64,
    modified_ns: u64,
    device: u64,
    inode: u64,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    providers: Vec<String>,
    observations: Vec<CodexObservationWire>,
    #[serde(default, skip_serializing_if = "is_zero_u32")]
    counter_resets: u32,
    #[serde(default)]
    usage_probe: UsageProbe,
}

#[derive(Serialize, Deserialize)]
struct CodexObservationWire {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    dedupe_key: Option<String>,
    timestamp_millis: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    model: Option<String>,
    #[serde(rename = "p", default, skip_serializing_if = "Option::is_none")]
    provider: Option<u32>,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    input: u64,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    output: u64,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    cache_read: u64,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    cache_creation: u64,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    cache_creation_1h: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    project: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    timing: Option<RequestTiming>,
}

fn is_zero_u64(value: &u64) -> bool {
    *value == 0
}

fn is_zero_u32(value: &u32) -> bool {
    *value == 0
}

impl Serialize for CodexFileEntry {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut providers = Vec::<String>::new();
        let mut provider_index = HashMap::<String, u32>::new();
        let observations = self
            .observations
            .iter()
            .map(|observation| {
                let provider = observation.provider_id.as_deref().map(|provider| {
                    let index = *provider_index
                        .entry(provider.to_owned())
                        .or_insert_with(|| {
                            providers.push(provider.to_owned());
                            (providers.len() - 1) as u32
                        });
                    index
                });
                CodexObservationWire {
                    dedupe_key: observation.dedupe_key.clone(),
                    timestamp_millis: observation.timestamp_millis,
                    model: observation.model.clone(),
                    provider,
                    input: observation.input,
                    output: observation.output,
                    cache_read: observation.cache_read,
                    cache_creation: observation.cache_creation,
                    cache_creation_1h: observation.cache_creation_1h,
                    project: observation.project.clone(),
                    timing: observation.timing,
                }
            })
            .collect();
        CodexFileEntryWire {
            size: self.size,
            modified_ns: self.modified_ns,
            device: self.device,
            inode: self.inode,
            providers,
            observations,
            counter_resets: self.counter_resets,
            usage_probe: self.usage_probe,
        }
        .serialize(serializer)
    }
}

impl<'de> Deserialize<'de> for CodexFileEntry {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let wire = CodexFileEntryWire::deserialize(deserializer)?;
        let mut observations = Vec::with_capacity(wire.observations.len());
        for observation in wire.observations {
            let provider_id = match observation.provider {
                Some(index) => Some(
                    wire.providers
                        .get(index as usize)
                        .cloned()
                        .ok_or_else(|| D::Error::custom("codex provider index out of range"))?,
                ),
                None => None,
            };
            observations.push(CachedUsageObservation {
                dedupe_key: observation.dedupe_key,
                timestamp_millis: observation.timestamp_millis,
                model: observation.model,
                provider_id,
                input: observation.input,
                output: observation.output,
                cache_read: observation.cache_read,
                cache_creation: observation.cache_creation,
                cache_creation_1h: observation.cache_creation_1h,
                project: observation.project,
                timing: observation.timing,
            });
        }
        Ok(Self {
            size: wire.size,
            modified_ns: wire.modified_ns,
            device: wire.device,
            inode: wire.inode,
            observations,
            counter_resets: wire.counter_resets,
            usage_probe: wire.usage_probe,
        })
    }
}

/// 一个 rollout 的解析结果。
struct CodexParse {
    observations: Vec<CachedUsageObservation>,
    counter_resets: u32,
    probe: UsageProbe,
}

fn counter_reset_notice(sessions: u64) -> String {
    format!("Codex {sessions} 个会话的累计用量计数中途回退, 已按新基线计入")
}

impl CodexFileEntry {
    fn matches(&self, candidate: &CodexFileCandidate) -> bool {
        self.size == candidate.size
            && self.modified_ns == candidate.modified_ns
            && self.device == candidate.device
            && self.inode == candidate.inode
    }
}

/// C269: 缓存文件名带上源根集合摘要, 多个 Codex 根共用同一缓存目录时互不覆盖。
/// C323: 归档根由对应的 `sessions` 根派生, 不进摘要 —— 否则升级后旧缓存文件会成为孤儿,
/// 且全部会话要重解析一次 (条目按文件路径寻址, 新增根只会增加条目)。
fn codex_file_cache_path(cache_root: &Path, roots: &[PathBuf]) -> PathBuf {
    let roots: Vec<PathBuf> = roots
        .iter()
        .filter(|root| root.file_name() != Some(CODEX_ARCHIVED_DIRECTORY.as_ref()))
        .cloned()
        .collect();
    let digest = source_roots_digest("bruce-codex-files-v1", &roots);
    cache_root.join(format!("codex-files-v1-{digest}.json"))
}

/// C117 前的整树缓存文件, 迁移后删除。
fn legacy_codex_tree_cache_path(cache_root: &Path) -> PathBuf {
    cache_root.join("codex-tree-v1.json")
}

/// C269 前的单文件缓存名 (未按源根区分); 命中旧文件时删除, 由新条目重建。
fn legacy_codex_file_cache_path(cache_root: &Path) -> PathBuf {
    cache_root.join("codex-files-v1.json")
}

#[cfg(test)]
pub(super) fn codex_cache_path_for_tests(cache_root: &Path, roots: &[PathBuf]) -> PathBuf {
    codex_file_cache_path(cache_root, roots)
}

fn codex_path_key(path: &Path) -> String {
    let mut hasher = Sha256::new();
    hasher.update(b"bruce-codex-file-v1\0");
    hasher.update(path.to_string_lossy().as_bytes());
    format!("{:x}", hasher.finalize())
}

#[derive(Default)]
struct CodexRequestTimer {
    last_boundary_ms: Option<i64>,
    last_token_count_ms: Option<i64>,
    request_start_ms: Option<i64>,
    last_model_output_ms: Option<i64>,
    tool_output_after_model_output_ms: Option<i64>,
    usage_record_ms: Option<i64>,
    first_output_ms: Option<i64>,
}

impl CodexRequestTimer {
    fn observe_line(&mut self, line: &[u8], window: &CollectionWindow) {
        let prefix_len = line.len().min(LINE_HEAD_BYTES);
        if !line_may_match(&line[..prefix_len], CODEX_TIMING_NEEDLES) {
            return;
        }
        let fields = scan_head_fields(line);
        let timestamp_ms = parse_iso_millis(window, fields.timestamp.as_deref());
        let Some(timestamp_ms) = timestamp_ms else {
            return;
        };
        match fields.top_type.as_deref() {
            Some("turn_context") => self.on_boundary(timestamp_ms),
            Some("token_usage_record") => self.usage_record_ms = Some(timestamp_ms),
            Some("response_item") => match fields.payload_type.as_deref() {
                Some("message") => {
                    if fields.payload_role.as_deref() == Some("assistant") {
                        self.on_model_output(timestamp_ms);
                    } else {
                        self.on_boundary(timestamp_ms);
                    }
                }
                Some("reasoning") => self.on_model_output(timestamp_ms),
                Some(kind) if kind.ends_with("_output") => self.on_tool_output(timestamp_ms),
                Some(kind) if kind.ends_with("_call") => self.on_model_output(timestamp_ms),
                _ => {}
            },
            Some("event_msg") => match fields.payload_type.as_deref() {
                Some("task_started" | "turn_aborted") => self.on_turn_reset(timestamp_ms),
                Some("item_completed") => {
                    if matches!(
                        fields.item_type.as_deref(),
                        Some("Reasoning" | "AgentMessage")
                    ) {
                        if let Some(started) = fields.started_at_ms {
                            self.first_output_ms = Some(
                                self.first_output_ms
                                    .map_or(started, |previous| previous.min(started)),
                            );
                        }
                    }
                }
                _ => {}
            },
            _ => {}
        }
    }

    fn on_boundary(&mut self, timestamp_ms: i64) {
        self.last_boundary_ms = Some(
            self.last_boundary_ms
                .map_or(timestamp_ms, |previous| previous.max(timestamp_ms)),
        );
    }

    fn on_tool_output(&mut self, timestamp_ms: i64) {
        self.on_boundary(timestamp_ms);
        if self.last_model_output_ms.is_some() {
            self.tool_output_after_model_output_ms = Some(timestamp_ms);
        }
    }

    fn on_model_output(&mut self, timestamp_ms: i64) {
        let trails_token_count = self.request_start_ms.is_none()
            && self
                .last_token_count_ms
                .is_some_and(|at| timestamp_ms.saturating_sub(at) <= CODEX_SAME_FLUSH_SLACK_MS);
        if trails_token_count {
            return;
        }
        if self.request_start_ms.is_none() {
            self.request_start_ms = self.last_boundary_ms;
        }
        self.last_model_output_ms = Some(timestamp_ms);
        self.tool_output_after_model_output_ms = None;
    }

    fn on_turn_reset(&mut self, timestamp_ms: i64) {
        self.on_boundary(timestamp_ms);
        self.request_start_ms = None;
        self.last_model_output_ms = None;
        self.tool_output_after_model_output_ms = None;
        self.usage_record_ms = None;
        self.first_output_ms = None;
    }

    fn finish_request(&mut self, token_count_ms: i64) -> Option<RequestTiming> {
        let start_ms = self.request_start_ms.or(self.last_boundary_ms);
        let waited_for_tools = self
            .tool_output_after_model_output_ms
            .is_some_and(|tool_ms| {
                token_count_ms.saturating_sub(tool_ms) <= CODEX_SAME_FLUSH_SLACK_MS
            });
        let end_ms = self.usage_record_ms.take().or({
            if waited_for_tools {
                self.last_model_output_ms
            } else {
                Some(token_count_ms)
            }
        });
        let first_output_ms = self.first_output_ms;
        self.last_boundary_ms = Some(
            self.last_boundary_ms
                .map_or(token_count_ms, |previous| previous.max(token_count_ms)),
        );
        self.last_token_count_ms = Some(token_count_ms);
        self.request_start_ms = None;
        self.last_model_output_ms = None;
        self.tool_output_after_model_output_ms = None;
        self.usage_record_ms = None;
        self.first_output_ms = None;
        RequestTiming::estimated_between(start_ms?, end_ms?, first_output_ms)
    }
}

/// 单轮用于解压 Codex 压缩会话的时间预算 (C323)。首次扫描可能面对数 GB 历史: 到时后其余
/// 压缩会话留到下一轮 (已解析的照常落盘), 避免撞上模块超时而每轮从头再来。
const CODEX_COMPRESSED_BUDGET: Duration = Duration::from_secs(20);

/// 解析全部缓存未命中的文件: 新的在前, 至多数个线程并行。返回按路径索引的结果;
/// 预算用尽后未解析的压缩会话不在其中。每轮至少解析一个压缩会话, 保证总能推进。
fn parse_changed_codex_files(
    changed: &mut [&CodexFileCandidate],
    window: &CollectionWindow,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
    budget: Duration,
) -> HashMap<PathBuf, Result<CodexParse, SourceScanError>> {
    changed.sort_by(|left, right| {
        (is_compressed_jsonl(&left.path), right.modified_ns)
            .cmp(&(is_compressed_jsonl(&right.path), left.modified_ns))
    });
    let started = Instant::now();
    let compressed_started = AtomicBool::new(false);
    let results = Mutex::new((HashMap::with_capacity(changed.len()), ScanStats::default()));
    for_each_parallel(changed, source_parse_threads(), |candidate| {
        if is_compressed_jsonl(&candidate.path)
            && compressed_started.swap(true, AtomicOrdering::Relaxed)
            && started.elapsed() >= budget
        {
            return;
        }
        let mut local = ScanStats::default();
        let parsed = parse_codex_file(candidate, window, cancellation, &mut local);
        let mut results = results.lock().unwrap_or_else(|error| error.into_inner());
        results.0.insert(candidate.path.clone(), parsed);
        results.1.merge(local);
    });
    let (parsed, parse_stats) = results
        .into_inner()
        .unwrap_or_else(|error| error.into_inner());
    stats.merge(parse_stats);
    parsed
}

/// Codex 归档会话目录名, 与 `sessions` 同级 (C323)。
const CODEX_ARCHIVED_DIRECTORY: &str = "archived_sessions";

/// 为每个 `sessions` 根补上同级的归档根 (C323); 不存在的目录按空来源处理, 不报错。
pub fn codex_roots_with_archives(roots: Vec<PathBuf>) -> Vec<PathBuf> {
    let archives: Vec<PathBuf> = roots
        .iter()
        .filter(|root| root.file_name() == Some("sessions".as_ref()))
        .map(|root| root.with_file_name(CODEX_ARCHIVED_DIRECTORY))
        .collect();
    roots.into_iter().chain(archives).collect()
}

/// 解析一个 Codex rollout 文件为与窗口无关的用量观测 (C117: 供按文件缓存复用)。
///
/// 解析状态 (当前模型、累计高水位、重放快照去重) 只在单个文件内有效, 故文件一旦变化
/// 即整文件重解析; 时区仅用于无时区时间戳。
fn parse_codex_file(
    candidate: &CodexFileCandidate,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
) -> Result<CodexParse, SourceScanError> {
    cancellation.check()?;
    let mut current_model: Option<String> = None;
    let mut total_high_water: Option<CodexTokenCounters> = None;
    // C191: 文件内见过的累计值 —— 回退到见过的值是重放快照, 不是重置。
    let mut seen_totals = std::collections::HashSet::<CodexTokenCounters>::new();
    let mut counter_resets = 0_u32;
    let mut probe = UsageProbe::default();
    let mut last_signature_by_source = BTreeMap::<Option<String>, CodexTokenSignature>::new();
    let mut previous_token_signature: Option<CodexTokenSignature> = None;
    // C190: 最近一条单次响应记录 (response_id + 用量), 由下一条用量相同的 token_count 认领。
    let mut pending_record: Option<(String, CodexTokenCounters)> = None;
    let timing_timer = std::cell::RefCell::new(CodexRequestTimer::default());
    let current_provider = std::cell::RefCell::new(None::<String>);
    let mut observations = Vec::new();
    // C195: 超长行前缀含结构化的 "token_count" 即为疑似用量行 (裸字面量会命中转义文本)。
    probe.truncated_usage = scan_jsonl_file_with_truncated(
        &candidate.path,
        candidate.modified,
        cancellation,
        &mut |_, _, line, stats| {
            timing_timer.borrow_mut().observe_line(line, window);
            if line_may_match(line, &[b"\"session_meta\""]) {
                if let Ok(meta) = serde_json::from_slice::<CodexSessionMetaLine>(line) {
                    if meta.kind.as_deref() == Some("session_meta") {
                        stats.json_lines_parsed = stats.json_lines_parsed.saturating_add(1);
                        if let Some(provider) =
                            meta.payload.and_then(|payload| payload.model_provider)
                        {
                            if let Some(provider) = normalize_provider_id(&provider) {
                                *current_provider.borrow_mut() = Some(provider);
                            }
                        }
                        stats.ignored_lines = stats.ignored_lines.saturating_add(1);
                        return;
                    }
                }
            }
            // C110: 只有 turn_context (模型) 与 token_count (用量) 行参与聚合
            if !line_may_match(line, CODEX_NEEDLES) {
                stats.ignored_lines = stats.ignored_lines.saturating_add(1);
                return;
            }
            if line_may_match(line, &[b"token_usage_record"]) {
                // C190: Codex 0.164+ 在每个 token_count 前写一行单次响应记录, 带全局唯一的
                // response_id; 只记下, 用量仍以 token_count 为准。按需字段反序列化, 不为
                // 这类行 (每次响应一行) 构建 JSON DOM。
                if let Ok(record) = serde_json::from_slice::<CodexUsageRecordLine>(line) {
                    if record.kind.as_deref() == Some("token_usage_record") {
                        stats.json_lines_parsed = stats.json_lines_parsed.saturating_add(1);
                        pending_record = record.payload.and_then(CodexUsageRecord::into_pending);
                        return;
                    }
                }
            }
            let Some(value) = parse_json_line(line, stats) else {
                return;
            };
            if value.get("type").and_then(Value::as_str) == Some("turn_context") {
                if let Some(model) = value
                    .get("payload")
                    .and_then(|payload| {
                        payload
                            .get("model")
                            .or_else(|| payload.get("info").and_then(|info| info.get("model")))
                    })
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|model| !model.is_empty())
                {
                    current_model = Some(model.to_owned());
                }
                return;
            }
            if value
                .get("payload")
                .and_then(|value| value.get("type"))
                .and_then(Value::as_str)
                != Some("token_count")
            {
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
            let timing_ms = {
                let head = scan_head_fields(&line[..line.len().min(LINE_HEAD_BYTES)]);
                parse_iso_millis(window, head.timestamp.as_deref()).unwrap_or(timestamp)
            };
            let timing = timing_timer.borrow_mut().finish_request(timing_ms);
            let payload = value.get("payload").unwrap_or(&Value::Null);
            let info = payload.get("info").unwrap_or(&Value::Null);
            let model = info
                .get("model")
                .and_then(Value::as_str)
                .or_else(|| info.get("model_name").and_then(Value::as_str))
                .or_else(|| payload.get("model").and_then(Value::as_str))
                .or_else(|| value.get("model").and_then(Value::as_str));
            if let Some(model) = model.map(str::trim).filter(|model| !model.is_empty()) {
                current_model = Some(model.to_owned());
            }
            // C193: 带 info 的 token_count 都应带用量; 取不到计数字段 (改名 / 嵌套变化) 计入哨兵。
            let Some(signature) = codex_token_signature(info) else {
                if info.is_object() {
                    probe.observe(false);
                }
                return;
            };
            probe.observe(
                signature.last.is_some_and(|last| !last.is_zero())
                    || signature.total.is_some_and(|total| !total.is_zero()),
            );
            let snapshot_source = codex_snapshot_source(payload);
            let duplicate_snapshot = signature.total.is_some()
                && (last_signature_by_source.get(&snapshot_source) == Some(&signature)
                    || previous_token_signature.as_ref() == Some(&signature));
            if signature.total.is_some() {
                last_signature_by_source.insert(snapshot_source, signature.clone());
            }
            previous_token_signature = Some(signature.clone());
            // C191: 文件内出现过的累计值 = 重放旧快照 (记 0, 不动基线); 累计计数回退到从未
            // 出现过的值 = 计数重置 (旧版 rollout 恢复会话后从 0 重计), 以当前累计值为新基线 ——
            // 否则回退区间会一直按 saturating_sub 记 0, 直到超过旧高水位。
            let replayed = signature
                .total
                .as_ref()
                .is_some_and(|total| seen_totals.contains(total));
            let reset = !replayed
                && signature
                    .total
                    .as_ref()
                    .zip(total_high_water.as_ref())
                    .is_some_and(|(total, high_water)| {
                        codex_counters_rolled_back(high_water, total)
                    });
            let zero = CodexTokenCounters::ZERO;
            let usage = if duplicate_snapshot {
                zero
            } else if let Some(last) = signature.last {
                last
            } else if let Some(total) = signature.total {
                if replayed {
                    zero
                } else if reset {
                    counter_resets = counter_resets.saturating_add(1);
                    total
                } else {
                    codex_delta(total_high_water.as_ref(), &total)
                }
            } else {
                return;
            };
            if let Some(total) = signature.total.filter(|_| !replayed) {
                seen_totals.insert(total);
                match total_high_water.as_mut() {
                    Some(high_water) if reset => *high_water = total,
                    Some(high_water) => update_codex_high_water(high_water, &total),
                    None => total_high_water = Some(total),
                }
            }
            if usage.is_zero() {
                return;
            }
            // C190: 单次响应去重键 —— 前一条记录用量相同时取其 response_id, 否则 (旧版
            // rollout) 取本条 token_count 的毫秒时间戳 + 本次用量; 同会话副本据此取并集。
            let dedupe_key = match pending_record.take() {
                Some((response_id, record)) if record == usage => format!("r:{response_id}"),
                other => {
                    pending_record = other;
                    codex_signature_key(timestamp, usage.input, usage.cache_read, usage.output)
                }
            };
            observations.push(CachedUsageObservation {
                dedupe_key: Some(dedupe_key),
                timestamp_millis: timestamp,
                model: current_model.clone(),
                provider_id: current_provider.borrow().clone(),
                input: usage
                    .input
                    .saturating_sub(usage.cache_read)
                    .saturating_sub(usage.cache_write),
                output: usage.output,
                cache_read: usage.cache_read,
                // C193: 缓存写入单列为 cache_creation (OpenAI 不区分 TTL, 记 5 分钟档)。
                cache_creation: usage.cache_write,
                cache_creation_1h: 0,
                project: None,
                timing,
            });
            stats.usage_records = stats.usage_records.saturating_add(1);
        },
        &mut |truncated_prefix: &[u8]| {
            timing_timer
                .borrow_mut()
                .observe_line(truncated_prefix, window);
            let fields = scan_head_fields(truncated_prefix);
            if fields.top_type.as_deref() == Some("session_meta") {
                if let Some(provider) = fields
                    .model_provider
                    .as_deref()
                    .and_then(normalize_provider_id)
                {
                    *current_provider.borrow_mut() = Some(provider);
                }
            }
        },
        stats,
        &[b"\"token_count\""],
        #[cfg(test)]
        &mut None,
    )?;
    Ok(CodexParse {
        observations,
        counter_resets,
        probe,
    })
}

#[cfg(test)]
fn scan_selected_codex(
    groups: Vec<Vec<CodexFileCandidate>>,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
    builder: &mut UsageContributionBuilder,
    stats: &mut ScanStats,
) -> Result<(), SourceScanError> {
    for group in groups {
        let mut parsed = Vec::with_capacity(group.len());
        for candidate in &group {
            match parse_codex_file(candidate, window, cancellation, stats) {
                Ok(parse) => parsed.push(parse.observations),
                Err(SourceScanError::Runtime(error)) => return Err(error.into()),
                Err(SourceScanError::Io(_)) => {
                    stats.io_errors = stats.io_errors.saturating_add(1);
                }
            }
        }
        let copies: Vec<&[CachedUsageObservation]> = parsed.iter().map(Vec::as_slice).collect();
        let (merged, diverged) = merge_codex_copies(&copies);
        if diverged {
            stats.conflict_session_groups = stats.conflict_session_groups.saturating_add(1);
        }
        for (observation, provider_id) in merged {
            let _ = builder.record(observation.sample());
            if let Some(request) = codex_request(observation, provider_id) {
                builder.record_request(request);
            }
        }
    }
    Ok(())
}

/// 带按文件观测缓存的 Codex 扫描 (C117): 只重解析身份变化的文件, 跨日与改窗口长度
/// 直接复用缓存, 再按当前窗口聚合; 结果与 `scan_codex` 一致。缓存可再生, 损坏时整体重建
/// 并以信息级说明暴露 (C046)。
#[cfg(test)]
pub(crate) fn scan_codex_cached(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cache_root: &Path,
) -> SourceScan {
    scan_codex_cached_with_cancellation(roots, window, cache_root, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

pub fn scan_codex_cached_with_cancellation(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cache_root: &Path,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_codex_cached_with_budget(
        roots,
        window,
        cache_root,
        cancellation,
        CODEX_COMPRESSED_BUDGET,
    )
}

pub(super) fn scan_codex_cached_with_budget(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cache_root: &Path,
    cancellation: &CancellationToken,
    compressed_budget: Duration,
) -> Result<SourceScan, SourceScanError> {
    let mut stats = ScanStats::default();
    let mut groups = BTreeMap::<String, Vec<CodexFileCandidate>>::new();
    for root in roots {
        let mut guard = CodexTreeGuard::default();
        match collect_codex_files(
            root,
            window.cutoff_ts,
            cancellation,
            &mut groups,
            &mut stats,
            &mut guard,
            0,
        ) {
            Ok(()) => {}
            Err(SourceScanError::Runtime(error)) => return Err(error.into()),
            Err(SourceScanError::Io(_)) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
            }
        }
    }
    cancellation.check()?;
    let has_selected_codex_files = groups.values().any(|candidates| !candidates.is_empty());
    let groups = resolve_codex_files(groups, cancellation, &mut stats)?;

    let cache_path = codex_file_cache_path(cache_root, roots);
    // C269: 旧版未按源根区分的文件只服务单根历史; 已由新条目接管, 静默清理。
    let _ = fs::remove_file(legacy_codex_file_cache_path(cache_root));
    let mut previous = match load_json_cache::<CodexFileCache>(&cache_path) {
        CacheLoad::Entry(cache)
            if cache.schema_version == CODEX_FILE_CACHE_SCHEMA
                && cache.timezone == window.timezone_name =>
        {
            cache.files
        }
        CacheLoad::Entry(_) => {
            stats.cache_invalidations = stats.cache_invalidations.saturating_add(1);
            BTreeMap::new()
        }
        CacheLoad::Corrupt => {
            stats.cache_corruptions = stats.cache_corruptions.saturating_add(1);
            BTreeMap::new()
        }
        CacheLoad::Missing => BTreeMap::new(),
    };
    let previous_count = previous.len();
    let mut changed_files: Vec<&CodexFileCandidate> = groups
        .iter()
        .flatten()
        .filter(|candidate| {
            !previous
                .get(&codex_path_key(&candidate.path))
                .is_some_and(|entry| entry.matches(candidate))
        })
        .collect();
    let mut parsed = parse_changed_codex_files(
        &mut changed_files,
        window,
        cancellation,
        &mut stats,
        compressed_budget,
    );
    let mut deferred_files = 0_u64;
    let mut files = BTreeMap::new();
    let mut changed = false;
    let mut unreadable_files = 0_u64;
    let mut reset_sessions = 0_u64;
    let mut drifted_files = 0_u64;
    let mut truncated_usage = 0_u64;
    let mut builder = UsageContributionBuilder::new(window.clone());
    for group in &groups {
        let mut entries = Vec::with_capacity(group.len());
        for candidate in group {
            cancellation.check()?;
            let key = codex_path_key(&candidate.path);
            let entry = match previous.remove(&key) {
                Some(entry) if entry.matches(candidate) => {
                    stats.cache_hits = stats.cache_hits.saturating_add(1);
                    entry
                }
                stale => match parsed.remove(&candidate.path) {
                    // C323: 本轮预算用尽, 留到下一轮; 有旧条目时先沿用。
                    None => {
                        deferred_files = deferred_files.saturating_add(1);
                        match stale {
                            Some(entry) => entry,
                            None => continue,
                        }
                    }
                    Some(Ok(parse)) => {
                        stats.cache_rebuilds = stats.cache_rebuilds.saturating_add(1);
                        changed = true;
                        CodexFileEntry {
                            size: candidate.size,
                            modified_ns: candidate.modified_ns,
                            device: candidate.device,
                            inode: candidate.inode,
                            observations: parse.observations,
                            counter_resets: parse.counter_resets,
                            usage_probe: parse.probe,
                        }
                    }
                    Some(Err(SourceScanError::Runtime(error))) => return Err(error.into()),
                    Some(Err(SourceScanError::Io(_))) => {
                        // C197: 打开 / 读取失败只缓存成功解析的结果 —— 不得以当前文件身份写入空条目
                        // (文件恢复可读后身份不变, 会永久命中空条目)。与 dsh 活写兜底同口径: 该路径
                        // 有旧条目时沿用其陈旧观测 (保留旧身份, 下一轮仍会重试), 没有则本轮不计入;
                        // 只计 io_errors, 不计 cache_hits / cache_rebuilds / cache_deletions。
                        stats.io_errors = stats.io_errors.saturating_add(1);
                        unreadable_files = unreadable_files.saturating_add(1);
                        match stale {
                            Some(entry) => entry,
                            None => continue,
                        }
                    }
                },
            };
            entries.push((key, entry));
        }
        if entries.iter().any(|(_, entry)| entry.counter_resets > 0) {
            reset_sessions = reset_sessions.saturating_add(1);
        }
        drifted_files = drifted_files.saturating_add(
            entries
                .iter()
                .filter(|(_, entry)| entry.usage_probe.drifted(FILE_DRIFT_STREAK))
                .count() as u64,
        );
        // 同会话副本的超长行是同一批记录, 按组取最大值不重复计。
        truncated_usage = truncated_usage.saturating_add(
            entries
                .iter()
                .map(|(_, entry)| u64::from(entry.usage_probe.truncated_usage))
                .max()
                .unwrap_or(0),
        );
        // C190: 同会话各副本按单次响应去重键取并集后再并入聚合。
        let copies: Vec<&[CachedUsageObservation]> = entries
            .iter()
            .map(|(_, entry)| entry.observations.as_slice())
            .collect();
        let (merged, diverged) = merge_codex_copies(&copies);
        if diverged {
            stats.conflict_session_groups = stats.conflict_session_groups.saturating_add(1);
        }
        for (observation, provider_id) in merged {
            let _ = builder.record(observation.sample());
            if let Some(request) = codex_request(observation, provider_id) {
                builder.record_request(request);
            }
        }
        files.extend(entries);
    }
    // 未再被选中的文件 (删除 / 移出窗口 / 副本落选) 从缓存移除
    let removed = previous.len() as u64;
    stats.cache_deletions = stats.cache_deletions.saturating_add(removed);
    if changed || removed > 0 || files.len() != previous_count {
        let cache = CodexFileCache {
            schema_version: CODEX_FILE_CACHE_SCHEMA,
            timezone: window.timezone_name.clone(),
            files,
        };
        // C265: 与 jsonl/sqlite/dsh/antigravity 共用 cache_util 的原子写;
        // 取消/超时向上传播, 其余写盘错误只影响下一轮命中率 (缓存可再生)。
        match write_json_atomic(&cache_path, &cache, cancellation) {
            Ok(()) => {}
            Err(SourceScanError::Runtime(error)) => return Err(error.into()),
            Err(_) => {}
        }
    }
    let _ = fs::remove_file(legacy_codex_tree_cache_path(cache_root));
    cancellation.check()?;

    let mut result = finish(window, builder, stats.clone(), has_selected_codex_files);
    let mut notes: Vec<String> = Vec::new();
    if stats.cache_corruptions > 0 {
        notes.push("Codex 缓存文件格式异常, 已整体重建".to_owned());
    }
    if stats.conflict_session_groups > 0 {
        notes.push(diverged_copies_notice(stats.conflict_session_groups));
    }
    if reset_sessions > 0 {
        notes.push(counter_reset_notice(reset_sessions));
    }
    if drifted_files > 0 {
        notes.push(file_drift_notice(drifted_files));
    }
    if truncated_usage > 0 {
        notes.push(truncated_usage_notice(truncated_usage));
    }
    if unreadable_files > 0 {
        notes.push(format!(
            "Codex 会话文件读取失败 {unreadable_files} 个, 本轮沿用上次结果或暂未计入, 下次刷新重试"
        ));
    }
    if deferred_files > 0 {
        notes.push(format!(
            "Codex 尚有 {deferred_files} 个较早的压缩会话待读取, 后续刷新会继续"
        ));
    }
    // C198: 缓存重建、副本取舍与读取失败计数都是说明, 不是故障 —— 走信息级 notice,
    // 不把 Codex 置 error。
    if !notes.is_empty() {
        result.notice = Some(notes.join("; "));
    }
    Ok(result)
}

#[cfg(test)]
pub(super) fn test_candidate(path: &Path) -> CodexFileCandidate {
    let metadata = fs::metadata(path).unwrap();
    let since_epoch = metadata
        .modified()
        .unwrap()
        .duration_since(UNIX_EPOCH)
        .unwrap();
    let (device, inode) = file_identity(&metadata);
    CodexFileCandidate {
        path: path.to_owned(),
        modified: since_epoch.as_secs_f64(),
        modified_ns: since_epoch.as_nanos() as u64,
        size: metadata.len(),
        digest: None,
        device,
        inode,
    }
}

#[cfg(test)]
pub(super) fn test_parse(
    candidate: &CodexFileCandidate,
    window: &CollectionWindow,
) -> Vec<CachedUsageObservation> {
    parse_codex_file(
        candidate,
        window,
        &CancellationToken::new(),
        &mut ScanStats::default(),
    )
    .unwrap()
    .observations
}

#[cfg(test)]
mod tests;
