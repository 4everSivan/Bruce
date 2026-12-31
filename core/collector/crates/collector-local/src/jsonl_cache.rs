//! Rebuildable cache engine for local JSONL sources.
//!
//! Only derived usage observations cross the cache boundary. Raw JSONL lines,
//! credentials, and source paths are never stored.
//!
//! C116: 条目只保存与采集窗口无关的观测值 (时间戳 + token 计数), 身份不含 `today` /
//! 窗口天数 —— 每次运行再按当前窗口聚合。旧实现把按窗口天序号压缩的贡献写进条目并以
//! `today` 为身份, 每天首轮刷新与改动窗口长度都会让全部条目失效、整树重新解析。
//!
//! C176: 扫描逐文件把载荷并入适配器的聚合器, 不再同时持有全部文件的观测。
//!
//! C317: 条目存入统一存储 (`scan_store`)。先遍历目录得到全部文件身份; 与上一轮完全一致时直接
//! 取回聚合结果, 否则只重新解析变化的文件, 其余读回观测值后重新聚合。

use super::sources::{SourceScan, SourceScanError};
use super::{
    read_bounded_line, trim_line_end, ScanStats, MAX_DIRECTORY_SCAN_DEPTH, MAX_JSONL_RECORD_BYTES,
    READ_BUFFER_BYTES,
};
use crate::cache_util::{ends_with_newline, file_identity, fingerprint_range};
use crate::compact::{decode, encode, Compact, Reader, Writer};
use crate::scan_store::{ScanCache, ScanStore, SnapshotInputs, StoredFile};
use collector_domain::{CollectionWindow, RequestTiming, UsageContribution};
use collector_runtime::CancellationToken;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{self, BufReader, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

/// 观测载荷与续读位置的格式版本; 变化时全部条目按版本不匹配重建一次, 不计为损坏。
/// v2 (C116): 只存与窗口无关的观测值; v3 (C176): 紧凑载荷; v4 (C317): 统一存储的二进制载荷;
/// v5 (C340): 文件级载荷持久化 malformed_lines / truncated_lines，避免热缓存抹平不完整信号。
const JSONL_CACHE_SCHEMA_VERSION: u32 = 5;
const FINGERPRINT_SEGMENT_BYTES: u64 = 64 * 1024;

/// 来源文件的物理身份; JSONL / Codex / dsh / Antigravity 共用。
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct JsonlFileSignature {
    pub(crate) device: u64,
    pub(crate) inode: u64,
    pub(crate) size: u64,
    pub(crate) modified_ns: u64,
}

impl JsonlFileSignature {
    pub(crate) fn from_metadata(metadata: &fs::Metadata) -> Self {
        let modified_ns = metadata
            .modified()
            .ok()
            .and_then(|value| value.duration_since(UNIX_EPOCH).ok())
            .map(|value| value.as_nanos() as u64)
            .unwrap_or(0);
        let (device, inode) = file_identity(metadata);
        Self {
            device,
            inode,
            size: metadata.len(),
            modified_ns,
        }
    }
}

impl JsonlFileSignature {
    pub(crate) fn describe(&self, inputs: &mut SnapshotInputs) {
        for value in [self.device, self.inode, self.size, self.modified_ns] {
            inputs.number(value);
        }
    }
}

impl Compact for JsonlFileSignature {
    fn write(&self, out: &mut Writer) {
        for value in [self.device, self.inode, self.size, self.modified_ns] {
            out.number(value);
        }
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        Some(Self {
            device: input.number()?,
            inode: input.number()?,
            size: input.number()?,
            modified_ns: input.number()?,
        })
    }
}

/// Codex 的一条与窗口无关的用量观测 (C117); JSONL 层见 `JsonlObservation`。
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct CachedUsageObservation {
    pub(crate) dedupe_key: Option<String>,
    pub(crate) timestamp_millis: i64,
    pub(crate) model: Option<String>,
    pub(crate) provider_id: Option<String>,
    pub(crate) input: u64,
    pub(crate) output: u64,
    pub(crate) cache_read: u64,
    pub(crate) cache_creation: u64,
    /// cache_creation 中按 1 小时 TTL 写入的部分 (C107)。
    pub(crate) cache_creation_1h: u64,
    pub(crate) project: Option<String>,
    pub(crate) timing: Option<RequestTiming>,
}

impl CachedUsageObservation {
    pub(crate) fn sample(&self) -> collector_domain::UsageSample<'_> {
        collector_domain::UsageSample {
            timestamp_millis: self.timestamp_millis,
            model: self.model.as_deref(),
            input: self.input,
            output: self.output,
            cache_read: self.cache_read,
            cache_creation: self.cache_creation,
            cache_creation_1h: self.cache_creation_1h,
            project: self.project.as_deref(),
        }
    }
}

/// JSONL 去重键 (C176): SHA-256(域分隔 + 命名空间 + 原始 id) 的前 128 位, 大端解释。
/// 数值序与旧版 64 位十六进制键的字典序一致, 去重表的遍历 (即聚合与模型首见) 顺序不变。
pub(crate) type DedupeKey = u128;

/// 一条与窗口无关的 JSONL 用量观测 (C116 / C176)。project 由文件路径推导、同一文件恒定,
/// 存于文件级载荷而不在每条观测上重复。
#[derive(Debug, Clone, PartialEq, Default)]
pub(crate) struct JsonlObservation {
    pub(crate) dedupe_key: Option<DedupeKey>,
    pub(crate) timestamp_millis: i64,
    pub(crate) model: Option<String>,
    /// Provider routing/config identifier; `None` when the source records none
    /// or the value failed `normalize_provider_id`.
    pub(crate) provider_id: Option<String>,
    pub(crate) input: u64,
    pub(crate) output: u64,
    pub(crate) cache_read: u64,
    pub(crate) cache_creation: u64,
    /// cache_creation 中按 1 小时 TTL 写入的部分 (C107)。
    pub(crate) cache_creation_1h: u64,
    pub(crate) timing: Option<RequestTiming>,
}

impl JsonlObservation {
    pub(crate) fn sample<'a>(
        &'a self,
        project: Option<&'a str>,
    ) -> collector_domain::UsageSample<'a> {
        collector_domain::UsageSample {
            timestamp_millis: self.timestamp_millis,
            model: self.model.as_deref(),
            input: self.input,
            output: self.output,
            cache_read: self.cache_read,
            cache_creation: self.cache_creation,
            cache_creation_1h: self.cache_creation_1h,
            project,
        }
    }
}

/// usage 口径漂移哨兵 (C193): 来源字段改名或嵌套变化时, 适配器会静默记 0 或丢弃该行,
/// 用户只会看到数字骤降。按缓存单元 (会话文件 / 数据库) 记录「应带用量的候选行数」与
/// 「末尾连续取不到非零用量的候选行数」; 末尾连续条数达到阈值即疑似口径变化。
/// 随缓存条目持久化, 命中缓存的轮次同样可见; 旧条目缺省为空, 不触发说明。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub(crate) struct UsageProbe {
    #[serde(rename = "c", default)]
    pub(crate) candidates: u32,
    #[serde(rename = "z", default)]
    pub(crate) zero_streak: u32,
    /// C195: 超过单行上限被跳过、且保留下的前缀命中该来源用量字面量的行数 (疑似用量行)。
    #[serde(rename = "t", default, skip_serializing_if = "is_zero_u32")]
    pub(crate) truncated_usage: u32,
}

fn is_zero_u32(value: &u32) -> bool {
    *value == 0
}

/// 会话文件末尾连续这么多条候选行取不到用量即疑似口径变化 (本机真实数据: 0)。
pub(crate) const FILE_DRIFT_STREAK: u32 = 5;
/// 数据库按 rowid 末尾连续这么多行取不到用量即疑似口径变化 (本机 ZCode 4 万行中最长零值连续 5 行)。
pub(crate) const DATABASE_DRIFT_STREAK: u32 = 20;

impl UsageProbe {
    /// 记一条应带用量的候选行; `usable` 表示取到了非零用量。
    pub(crate) fn observe(&mut self, usable: bool) {
        self.candidates = self.candidates.saturating_add(1);
        self.zero_streak = if usable {
            0
        } else {
            self.zero_streak.saturating_add(1)
        };
    }

    /// 接在 `self` 之后读到的 `later` (追加段 / 增量行) 合并进来。
    pub(crate) fn then(self, later: Self) -> Self {
        let later_saw_usage = later.candidates > later.zero_streak;
        Self {
            candidates: self.candidates.saturating_add(later.candidates),
            zero_streak: if later_saw_usage {
                later.zero_streak
            } else {
                self.zero_streak.saturating_add(later.zero_streak)
            },
            truncated_usage: self.truncated_usage.saturating_add(later.truncated_usage),
        }
    }

    pub(crate) fn drifted(&self, threshold: u32) -> bool {
        self.zero_streak >= threshold
    }
}

/// C195: 疑似用量行超过单行上限被跳过的说明 (文案引用常量, C050)。
pub(crate) fn truncated_usage_notice(lines: u64) -> String {
    format!(
        "{lines} 条疑似用量记录超过 {} MiB 单行上限, 已跳过未计入",
        MAX_JSONL_RECORD_BYTES / (1024 * 1024)
    )
}

/// C201: 本轮读取 / 解析失败的会话文件数说明 (与 Codex C197 同口径; 沿用旧条目或暂未计入)。
pub(crate) fn unreadable_files_notice(files: u64) -> String {
    format!("会话文件读取失败 {files} 个, 本轮沿用上次结果或暂未计入, 下次刷新重试")
}

/// 一个来源的全部说明以「; 」连接; 没有说明时为 None。
pub(crate) fn join_notices(notes: Vec<String>) -> Option<String> {
    (!notes.is_empty()).then(|| notes.join("; "))
}

/// 文件级哨兵说明: 有 `files` 个会话文件末尾连续取不到用量。
pub(crate) fn file_drift_notice(files: u64) -> String {
    format!(
        "疑似来源 usage 字段口径变化: {files} 个会话文件末尾连续 {FILE_DRIFT_STREAK} 条以上用量记录均未取到用量"
    )
}

/// 一个 JSONL 文件的观测载荷; 存储形状见下方 `Compact` 实现 (C317)。
#[derive(Debug, Clone, PartialEq, Default)]
pub(crate) struct CachedFilePayload {
    pub(crate) project: Option<String>,
    pub(crate) observations: Vec<JsonlObservation>,
    pub(crate) probe: UsageProbe,
    /// C340: 该文件解析期间累计的损坏行与截断行数，缓存命中时回灌 stats 以保留不完整信号。
    pub(crate) malformed_lines: u64,
    pub(crate) truncated_lines: u64,
    /// Adapter-private incremental state (e.g. Claude tail timing context). The
    /// generic layer only persists it; it never interprets or merges drafts.
    pub(crate) adapter_state: Option<serde_json::Value>,
}

impl Compact for UsageProbe {
    fn write(&self, out: &mut Writer) {
        self.candidates.write(out);
        self.zero_streak.write(out);
        self.truncated_usage.write(out);
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        Some(Self {
            candidates: u32::read(input)?,
            zero_streak: u32::read(input)?,
            truncated_usage: u32::read(input)?,
        })
    }
}

impl Compact for JsonlObservation {
    fn write(&self, out: &mut Writer) {
        out.option(self.dedupe_key, Writer::fixed);
        self.timestamp_millis.write(out);
        out.option(self.model.as_deref(), Writer::name);
        out.option(self.provider_id.as_deref(), Writer::name);
        for value in [
            self.input,
            self.output,
            self.cache_read,
            self.cache_creation,
            self.cache_creation_1h,
        ] {
            out.number(value);
        }
        out.option(self.timing, |out, value| value.write(out));
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        Some(Self {
            dedupe_key: input.option(Reader::fixed)?,
            timestamp_millis: i64::read(input)?,
            model: input.option(Reader::name)?,
            provider_id: input.option(Reader::name)?,
            input: input.number()?,
            output: input.number()?,
            cache_read: input.number()?,
            cache_creation: input.number()?,
            cache_creation_1h: input.number()?,
            timing: input.option(RequestTiming::read)?,
        })
    }
}

impl Compact for CachedFilePayload {
    fn write(&self, out: &mut Writer) {
        out.option(self.project.as_deref(), Writer::name);
        out.list(&self.observations);
        self.probe.write(out);
        out.number(self.malformed_lines);
        out.number(self.truncated_lines);
        out.option(self.adapter_state.as_ref(), |out, state| {
            out.text(&state.to_string());
        });
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        Some(Self {
            project: input.option(Reader::name)?,
            observations: input.list()?,
            probe: UsageProbe::read(input)?,
            malformed_lines: input.number()?,
            truncated_lines: input.number()?,
            adapter_state: input.option(|input| serde_json::from_str(&input.text()?).ok())?,
        })
    }
}

impl Compact for CachedUsageObservation {
    fn write(&self, out: &mut Writer) {
        out.option(self.dedupe_key.as_deref(), Writer::text);
        self.timestamp_millis.write(out);
        out.option(self.model.as_deref(), Writer::name);
        out.option(self.provider_id.as_deref(), Writer::name);
        for value in [
            self.input,
            self.output,
            self.cache_read,
            self.cache_creation,
            self.cache_creation_1h,
        ] {
            out.number(value);
        }
        out.option(self.project.as_deref(), Writer::name);
        out.option(self.timing, |out, value| value.write(out));
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        Some(Self {
            dedupe_key: input.option(Reader::text)?,
            timestamp_millis: i64::read(input)?,
            model: input.option(Reader::name)?,
            provider_id: input.option(Reader::name)?,
            input: input.number()?,
            output: input.number()?,
            cache_read: input.number()?,
            cache_creation: input.number()?,
            cache_creation_1h: input.number()?,
            project: input.option(Reader::name)?,
            timing: input.option(RequestTiming::read)?,
        })
    }
}

#[derive(Debug, Clone)]
pub(crate) struct JsonlCacheConfig<'a> {
    pub(crate) cache: ScanCache<'a>,
    pub(crate) source_id: String,
    pub(crate) parser_version: u32,
    pub(crate) aggregation_version: u32,
    pub(crate) window: CollectionWindow,
}

/// 逐文件并入的聚合器 (C176): 按目录遍历顺序收到每个文件的载荷, 扫描结束后产出贡献。
/// 并入顺序与旧实现「全部载入后统一聚合」的遍历顺序相同, 结果逐字节一致。
pub(crate) trait JsonlAggregator {
    fn absorb(&mut self, file_key: &str, payload: &CachedFilePayload);

    /// 返回 (贡献, 请求行, 是否并入过任何文件, 诊断)。
    fn finish(
        self,
        pricing: &collector_domain::PricingTable,
    ) -> Result<
        (
            UsageContribution,
            collector_domain::RequestRows,
            bool,
            Option<String>,
        ),
        SourceScanError,
    >;
}

pub(crate) trait JsonlCacheAdapter {
    type Aggregator: JsonlAggregator;

    fn source_id(&self) -> &'static str;

    #[allow(clippy::too_many_arguments)]
    fn parse_file(
        &self,
        path: &Path,
        modified: f64,
        start_offset: u64,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
        previous: Option<&CachedFilePayload>,
    ) -> Result<CachedFilePayload, SourceScanError>;

    /// 合并追加段的观测值 (默认直接拼接; Grok 以文件 mtime 为时间戳, 需整体重打)。
    fn merge_append(
        &self,
        previous: CachedFilePayload,
        appended: CachedFilePayload,
        _modified: f64,
    ) -> CachedFilePayload {
        let previous_state = previous.adapter_state;
        let mut observations = previous.observations;
        observations.extend(appended.observations);
        CachedFilePayload {
            project: appended.project,
            observations,
            adapter_state: appended.adapter_state.or(previous_state),
            ..CachedFilePayload::default()
        }
    }

    fn aggregator(
        &self,
        window: &CollectionWindow,
        pricing: &collector_domain::PricingTable,
    ) -> Self::Aggregator;
}

/// 文件身份与续读位置; 与载荷分列存放, 判断命中时不读载荷。
#[derive(Debug, Clone, PartialEq)]
struct JsonlStamp {
    file: JsonlFileSignature,
    safe_offset: u64,
    head_length: u64,
    prefix_tail_length: u64,
    head_fingerprint: String,
    prefix_tail_fingerprint: String,
}

impl Compact for JsonlStamp {
    fn write(&self, out: &mut Writer) {
        self.file.write(out);
        out.number(self.safe_offset);
        out.number(self.head_length);
        out.number(self.prefix_tail_length);
        out.text(&self.head_fingerprint);
        out.text(&self.prefix_tail_fingerprint);
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        let stamp = Self {
            file: JsonlFileSignature::read(input)?,
            safe_offset: input.number()?,
            head_length: input.number()?,
            prefix_tail_length: input.number()?,
            head_fingerprint: input.text()?,
            prefix_tail_fingerprint: input.text()?,
        };
        (stamp.safe_offset <= stamp.file.size
            && stamp.head_length <= stamp.file.size
            && stamp.prefix_tail_length <= stamp.file.size)
            .then_some(stamp)
    }
}

/// 目录遍历得到的一个会话文件。
struct DiscoveredFile {
    path: PathBuf,
    modified: f64,
    file: JsonlFileSignature,
}

pub(crate) fn scan_cached_jsonl_tree<A: JsonlCacheAdapter>(
    root: &Path,
    config: &JsonlCacheConfig<'_>,
    adapter: &A,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree_impl(
        root,
        config,
        adapter,
        cancellation,
        #[cfg(test)]
        None,
        #[cfg(test)]
        None,
    )
}

/// 测试专用: 每个文件处理前回调 (C196: 模拟「列目录后、stat 前文件被删除」的竞态)。
#[cfg(test)]
pub(crate) fn scan_cached_jsonl_tree_with_hook<A: JsonlCacheAdapter>(
    root: &Path,
    config: &JsonlCacheConfig<'_>,
    adapter: &A,
    cancellation: &CancellationToken,
    before_file: &mut dyn FnMut(&Path),
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree_impl(
        root,
        config,
        adapter,
        cancellation,
        Some(Box::new(|path: &Path| before_file(path))),
        #[cfg(test)]
        None,
    )
}

/// 测试专用: stat 之后、解析之前回调 (C253: 模拟解析窗口内的追加写)。
#[cfg(test)]
pub(crate) fn scan_cached_jsonl_tree_with_stat_hook<A: JsonlCacheAdapter>(
    root: &Path,
    config: &JsonlCacheConfig<'_>,
    adapter: &A,
    cancellation: &CancellationToken,
    after_stat: &mut dyn FnMut(&Path),
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree_impl(
        root,
        config,
        adapter,
        cancellation,
        #[cfg(test)]
        None,
        Some(Box::new(|path: &Path| after_stat(path))),
    )
}

fn scan_cached_jsonl_tree_impl<A: JsonlCacheAdapter>(
    root: &Path,
    config: &JsonlCacheConfig<'_>,
    adapter: &A,
    cancellation: &CancellationToken,
    #[cfg(test)] before_file: Option<FileHook<'_>>,
    #[cfg(test)] after_stat: Option<FileHook<'_>>,
) -> Result<SourceScan, SourceScanError> {
    cancellation.check()?;
    if config.source_id != adapter.source_id() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "jsonl cache source identity mismatch",
        )
        .into());
    }
    match fs::metadata(root) {
        Ok(metadata) if !metadata.is_dir() => {
            return Err(io::Error::new(
                io::ErrorKind::NotADirectory,
                "jsonl source root is not a directory",
            )
            .into());
        }
        Ok(_) => {}
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            return Ok(SourceScan::empty(&config.window));
        }
        Err(_) => {
            let mut empty = SourceScan::empty(&config.window);
            empty.stats.io_errors = 1;
            return Ok(empty);
        }
    }

    let scope = format!(
        "{}:{}",
        config.source_id,
        digest_with_source(&config.source_id, root)
    );
    let mut stats = ScanStats::default();
    let mut files = Vec::new();
    let mut visited_dirs = std::collections::BTreeSet::new();
    discover_tree(
        root,
        config.window.cutoff_ts,
        cancellation,
        &mut files,
        &mut stats,
        &mut visited_dirs,
        0,
    )?;
    cancellation.check()?;
    // C341: 目录遍历遇到权限/属性读取失败时扫描不完整，严禁按差集误删旧缓存。
    let discovery_complete = stats.io_errors == 0;
    let identity = config.identity();
    let mut inputs = SnapshotInputs::new(
        &scope,
        &identity,
        &config.window,
        config.cache.pricing.tier_fingerprint(),
    );
    for file in &files {
        inputs.path(&file.path);
        file.file.describe(&mut inputs);
    }
    let snapshot = inputs.finish();
    let mut store = ScanStore::open(config.cache.root, &mut stats);
    if stats.io_errors == 0 {
        if let Some(scan) =
            store.reuse_snapshot(&snapshot, config.cache.requests, &stats, files.len() as u64)
        {
            return Ok(scan);
        }
    }

    let index = store.index(&scope);
    let mut state = TreeState {
        config,
        adapter,
        cancellation,
        scope,
        identity,
        store,
        index,
        stats,
        drifted_files: 0,
        truncated_usage: 0,
        unreadable_files: 0,
        raced: false,
        #[cfg(test)]
        before_file,
        #[cfg(test)]
        after_stat,
    };
    let mut aggregator = adapter.aggregator(&config.window, config.cache.pricing);
    for file in &files {
        cancellation.check()?;
        #[cfg(test)]
        if let Some(hook) = state.before_file.as_deref_mut() {
            hook(&file.path);
        }
        if let Some(payload) = process_file(file, &mut state)? {
            if payload.probe.drifted(FILE_DRIFT_STREAK) {
                state.drifted_files = state.drifted_files.saturating_add(1);
            }
            state.truncated_usage = state
                .truncated_usage
                .saturating_add(u64::from(payload.probe.truncated_usage));
            let file_key = digest_with_source(state.config.source_id.as_str(), &file.path);
            aggregator.absorb(&file_key, &payload);
        }
        state
            .store
            .flush_if_large(cancellation)
            .or_else(|error| record_cache_write_error(error, &mut state.stats))?;
    }
    // 已删除 / 移出窗口的文件: 仅在目录遍历完整无 I/O 错误时按差集清理 (C341)。
    if discovery_complete {
        for key in state.index.keys() {
            state.store.remove(&state.scope, key);
            state.stats.cache_deletions = state.stats.cache_deletions.saturating_add(1);
        }
    }
    cancellation.check()?;
    let (contribution, requests, adapter_found, diagnostic) =
        aggregator.finish(state.config.cache.pricing)?;
    cancellation.check()?;
    let mut scan = SourceScan {
        found: state.stats.files_scanned > 0 || adapter_found,
        contribution,
        requests,
        stats: ScanStats::default(),
        diagnostic,
        // C193 / C195: 口径哨兵与超长疑似用量行走信息级通道 (C198), 不把 agent 置 error。
        notice: join_notices(
            [
                (state.drifted_files > 0).then(|| file_drift_notice(state.drifted_files)),
                (state.truncated_usage > 0).then(|| truncated_usage_notice(state.truncated_usage)),
                (state.unreadable_files > 0)
                    .then(|| unreadable_files_notice(state.unreadable_files)),
            ]
            .into_iter()
            .flatten()
            .collect(),
        ),
    };
    // 本轮有文件读不到、正在被写入或存在损坏行/超长疑似用量行时不留快照: 避免后续热刷新丢失不完整信号 (C340)。
    if state.stats.io_errors == 0
        && !state.raced
        && state.stats.malformed_lines == 0
        && state.truncated_usage == 0
    {
        state.store.save_snapshot(&snapshot, &mut scan);
    }
    state.store.finish(cancellation, &mut state.stats)?;
    scan.stats = state.stats;
    Ok(scan)
}

struct TreeState<'a, A> {
    config: &'a JsonlCacheConfig<'a>,
    adapter: &'a A,
    cancellation: &'a CancellationToken,
    scope: String,
    identity: String,
    store: ScanStore,
    /// 上一轮的文件索引; 处理到的文件逐个取出, 剩余即已删除。
    index: HashMap<String, StoredFile>,
    stats: ScanStats,
    /// C193: 末尾连续取不到用量的会话文件数。
    drifted_files: u64,
    /// C195: 疑似用量的超长行数。
    truncated_usage: u64,
    /// C201: 本轮读取 / 解析失败的会话文件数。
    unreadable_files: u64,
    /// C253: 有文件在本轮遍历之后又发生变化。
    raced: bool,
    #[cfg(test)]
    before_file: Option<FileHook<'a>>,
    /// C253: 每个文件 stat 之后、解析之前回调 (模拟活跃 CLI 在 stat 与解析之间追加)。
    #[cfg(test)]
    after_stat: Option<FileHook<'a>>,
}

/// 测试专用的逐文件回调 (C196)。
#[cfg(test)]
type FileHook<'a> = Box<dyn FnMut(&Path) + 'a>;

/// 递归遍历会话目录树。
///
/// C045: 深度上限与已访问集合是硬性护栏 —— 会话目录可能包含 symlink 环
/// (如 a -> b -> a), 无防护时递归不会终止 (栈溢出/路径无限增长)。
/// 与 `sources.rs::walk_jsonl_tree` 使用同一套判定语义 (深度上限 + canonical 去重)。
fn discover_tree(
    root: &Path,
    cutoff_ts: f64,
    cancellation: &CancellationToken,
    files: &mut Vec<DiscoveredFile>,
    stats: &mut ScanStats,
    visited_dirs: &mut std::collections::BTreeSet<PathBuf>,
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
            let canonical = fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
            if visited_dirs.insert(canonical) {
                discover_tree(
                    &path,
                    cutoff_ts,
                    cancellation,
                    files,
                    stats,
                    visited_dirs,
                    depth + 1,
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
        stats.files_scanned = stats.files_scanned.saturating_add(1);
        files.push(DiscoveredFile {
            path,
            modified,
            file: JsonlFileSignature::from_metadata(&metadata),
        });
    }
    Ok(())
}

fn process_file<A: JsonlCacheAdapter>(
    discovered: &DiscoveredFile,
    state: &mut TreeState<'_, A>,
) -> Result<Option<CachedFilePayload>, SourceScanError> {
    state.cancellation.check()?;
    let path = discovered.path.as_path();
    let modified = discovered.modified;
    let key = digest_with_source(state.config.source_id.as_str(), path);
    // 取出即视为仍存在: 本轮不回收该条目, 文件真被删除时下一轮按差集回收。
    let stored = state.index.remove(&key);
    // C196: 文件在列目录与 stat 之间被删除 / 轮转 (会话清理竞态) 只跳过该文件, 不中止整个来源
    // —— 否则本轮整源按 LOCAL_SOURCE_IO_DEGRADED 跳过, found=false 时还会被误标为 history。
    let metadata = match fs::metadata(path) {
        Ok(metadata) => metadata,
        Err(error) => {
            state.stats.io_errors = state.stats.io_errors.saturating_add(1);
            // C201: 列目录后被删除是正常竞态, 不算读取失败; 其余 (权限等) 计入说明。
            if error.kind() != io::ErrorKind::NotFound {
                state.unreadable_files = state.unreadable_files.saturating_add(1);
            }
            return Ok(None);
        }
    };
    let current_file = JsonlFileSignature::from_metadata(&metadata);
    state.raced |= current_file != discovered.file;
    // C253 测试钩子: stat 之后、解析之前 (模拟活跃 CLI 在两者之间追加)。
    #[cfg(test)]
    if let Some(hook) = state.after_stat.as_deref_mut() {
        hook(path);
    }
    // C196: 同身份的旧条目即使签名已变, 也作为解析失败时的陈旧兜底 (与 dsh / Codex 同口径)。
    let mut stale: Option<CachedFilePayload> = None;
    if let Some(stored) = stored {
        let reusable = stored.identity == state.identity;
        let entry = reusable.then(|| {
            let stamp = decode::<JsonlStamp>(&stored.stamp)?;
            let payload = state.store.payload(&state.scope, &key)?;
            Some((stamp, decode::<CachedFilePayload>(&payload)?))
        });
        match entry {
            Some(Some((stamp, payload))) if stamp.file == current_file => {
                state.stats.cache_hits = state.stats.cache_hits.saturating_add(1);
                state.stats.malformed_lines = state
                    .stats
                    .malformed_lines
                    .saturating_add(payload.malformed_lines);
                return Ok(Some(payload));
            }
            Some(Some((stamp, previous))) => {
                // 追加指纹读不到 (文件在 stat 后被截断 / 删除) 按「不可追加」处理, 走整文件重解析。
                let append_safe =
                    match append_is_safe(path, &stamp, &current_file, state.cancellation) {
                        Ok(safe) => safe,
                        Err(SourceScanError::Runtime(error)) => return Err(error.into()),
                        Err(SourceScanError::Io(_)) => false,
                    };
                if append_safe {
                    return append_file(discovered, &key, &metadata, &stamp, previous, state)
                        .map(Some);
                }
                state.stats.cache_invalidations = state.stats.cache_invalidations.saturating_add(1);
                stale = Some(previous);
            }
            Some(None) => {
                state.stats.cache_corruptions = state.stats.cache_corruptions.saturating_add(1);
            }
            None => {
                state.stats.cache_invalidations = state.stats.cache_invalidations.saturating_add(1);
            }
        }
    }

    let before_malformed = state.stats.malformed_lines;
    let before_truncated = state.stats.truncated_lines;
    let mut payload = match state.adapter.parse_file(
        path,
        modified,
        0,
        &state.config.window,
        state.cancellation,
        &mut state.stats,
        None,
    ) {
        Ok(payload) => payload,
        Err(SourceScanError::Runtime(error)) => return Err(error.into()),
        Err(SourceScanError::Io(_)) => {
            // C196: 解析失败 (活写撕读 / 瞬时读错误) 沿用旧条目的陈旧载荷, 本轮数字不骤降;
            // 只计 io_errors (不计 cache_hits / cache_rebuilds), 旧条目原样留在存储里,
            // 签名仍不一致, 下一轮重试。没有旧条目时本轮不计入该文件。
            state.stats.io_errors = state.stats.io_errors.saturating_add(1);
            state.unreadable_files = state.unreadable_files.saturating_add(1);
            return Ok(stale);
        }
    };
    payload.malformed_lines = state.stats.malformed_lines.saturating_sub(before_malformed);
    payload.truncated_lines = state.stats.truncated_lines.saturating_sub(before_truncated);
    store_payload(path, &key, &metadata, &payload, state)?;
    state.stats.cache_rebuilds = state.stats.cache_rebuilds.saturating_add(1);
    Ok(Some(payload))
}

/// 只解析上次读到的位置之后追加的内容, 与旧观测合并。
fn append_file<A: JsonlCacheAdapter>(
    discovered: &DiscoveredFile,
    key: &str,
    metadata: &fs::Metadata,
    stamp: &JsonlStamp,
    previous: CachedFilePayload,
    state: &mut TreeState<'_, A>,
) -> Result<CachedFilePayload, SourceScanError> {
    let path = discovered.path.as_path();
    let prev_malformed = previous.malformed_lines;
    let prev_truncated = previous.truncated_lines;
    let before_malformed = state.stats.malformed_lines;
    let before_truncated = state.stats.truncated_lines;
    let appended = match state.adapter.parse_file(
        path,
        discovered.modified,
        stamp.safe_offset,
        &state.config.window,
        state.cancellation,
        &mut state.stats,
        Some(&previous),
    ) {
        Ok(appended) => appended,
        Err(SourceScanError::Runtime(error)) => return Err(error.into()),
        Err(SourceScanError::Io(_)) => {
            state.stats.io_errors = state.stats.io_errors.saturating_add(1);
            state.unreadable_files = state.unreadable_files.saturating_add(1);
            return Ok(previous);
        }
    };
    let delta_malformed = state.stats.malformed_lines.saturating_sub(before_malformed);
    let delta_truncated = state.stats.truncated_lines.saturating_sub(before_truncated);
    state.stats.malformed_lines = state.stats.malformed_lines.saturating_add(prev_malformed);
    // C193: 哨兵随追加段接续 (适配器的 merge_append 只管观测与项目)。
    let probe = previous.probe.then(appended.probe);
    let mut merged = state
        .adapter
        .merge_append(previous, appended, discovered.modified);
    merged.probe = probe;
    merged.malformed_lines = prev_malformed.saturating_add(delta_malformed);
    merged.truncated_lines = prev_truncated.saturating_add(delta_truncated);
    store_payload(path, key, metadata, &merged, state)?;
    state.stats.cache_appends = state.stats.cache_appends.saturating_add(1);
    Ok(merged)
}

/// C253: 解析期间被追加时不写条目 —— 载荷已含新字节, 但 `metadata` 的 `safe_offset` 不含它们,
/// 写回会让下一轮重复解析该段。保留旧条目, 本轮结果照常返回, 下一轮按追加正常结算。
fn store_payload<A: JsonlCacheAdapter>(
    path: &Path,
    key: &str,
    metadata: &fs::Metadata,
    payload: &CachedFilePayload,
    state: &mut TreeState<'_, A>,
) -> Result<(), SourceScanError> {
    let file = JsonlFileSignature::from_metadata(metadata);
    if !file_unchanged_since(path, &file) {
        state.raced = true;
        state.stats.cache_invalidations = state.stats.cache_invalidations.saturating_add(1);
        return Ok(());
    }
    match make_stamp(path, file, state.cancellation) {
        Ok(stamp) => {
            let (stamp, payload) = (encode(&stamp), encode(payload));
            state
                .store
                .put(&state.scope, key, &state.identity, stamp, payload);
            Ok(())
        }
        Err(error) => record_cache_write_error(error, &mut state.stats),
    }
}

/// C253: 解析前 stat 与解析后复 stat 必须一致才允许落缓存 (size/mtime/inode/device)。
fn file_unchanged_since(path: &Path, before: &JsonlFileSignature) -> bool {
    fs::metadata(path)
        .map(|metadata| JsonlFileSignature::from_metadata(&metadata) == *before)
        .unwrap_or(false)
}

fn record_cache_write_error(
    error: SourceScanError,
    stats: &mut ScanStats,
) -> Result<(), SourceScanError> {
    match error {
        SourceScanError::Io(_) => {
            stats.io_errors = stats.io_errors.saturating_add(1);
            Ok(())
        }
        SourceScanError::Runtime(error) => Err(error.into()),
    }
}

fn append_is_safe(
    path: &Path,
    entry: &JsonlStamp,
    current_file: &JsonlFileSignature,
    cancellation: &CancellationToken,
) -> Result<bool, SourceScanError> {
    if entry.safe_offset != entry.file.size
        || current_file.size <= entry.file.size
        || current_file.device != entry.file.device
        || current_file.inode != entry.file.inode
    {
        return Ok(false);
    }
    cancellation.check()?;
    let head = fingerprint_range(path, 0, entry.head_length, cancellation)?;
    let prefix_tail_start = entry.safe_offset.saturating_sub(entry.prefix_tail_length);
    let prefix_tail = fingerprint_range(
        path,
        prefix_tail_start,
        entry.prefix_tail_length,
        cancellation,
    )?;
    Ok(head == entry.head_fingerprint && prefix_tail == entry.prefix_tail_fingerprint)
}

fn make_stamp(
    path: &Path,
    file: JsonlFileSignature,
    cancellation: &CancellationToken,
) -> Result<JsonlStamp, SourceScanError> {
    let head_length = file.size.min(FINGERPRINT_SEGMENT_BYTES);
    let prefix_tail_length = file.size.min(FINGERPRINT_SEGMENT_BYTES);
    let safe_offset = if ends_with_newline(path, file.size, cancellation)? {
        file.size
    } else {
        0
    };
    Ok(JsonlStamp {
        safe_offset,
        head_length,
        prefix_tail_length,
        head_fingerprint: fingerprint_range(path, 0, head_length, cancellation)?,
        prefix_tail_fingerprint: fingerprint_range(
            path,
            safe_offset.saturating_sub(prefix_tail_length),
            prefix_tail_length,
            cancellation,
        )?,
        file,
    })
}

impl JsonlCacheConfig<'_> {
    /// 条目身份: 解析口径与解析无时区时间戳所用的时区; 天数与 today 不参与 (C116)。
    fn identity(&self) -> String {
        format!(
            "jsonl/{JSONL_CACHE_SCHEMA_VERSION}/{}/{}/{}",
            self.parser_version, self.aggregation_version, self.window.timezone_name
        )
    }
}

fn digest_with_source(source_id: &str, path: &Path) -> String {
    let mut hasher = Sha256::new();
    hasher.update(b"bruce-jsonl-cache-v1\0");
    hasher.update(source_id.as_bytes());
    hasher.update([0]);
    hasher.update(path.to_string_lossy().as_bytes());
    format!("{:x}", hasher.finalize())
}

/// 逐行回调; 返回超长且保留前缀命中 `usage_needles` 的行数 (C195: 疑似用量行)。
pub(crate) fn scan_jsonl_file_from_offset<F>(
    path: &Path,
    start_offset: u64,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
    usage_needles: &[&[u8]],
    mut callback: F,
) -> Result<u32, SourceScanError>
where
    F: FnMut(&Path, &[u8], &mut ScanStats),
{
    let mut no_truncated = |_: &[u8]| {};
    scan_jsonl_file_from_offset_with_truncated(
        path,
        start_offset,
        cancellation,
        stats,
        usage_needles,
        &mut callback,
        &mut no_truncated,
    )
}

/// Same as [`scan_jsonl_file_from_offset`] but also feeds the bounded prefix of
/// an over-limit truncated line to a timing observer.
#[allow(clippy::too_many_arguments)]
pub(crate) fn scan_jsonl_file_from_offset_with_truncated<F, T>(
    path: &Path,
    start_offset: u64,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
    usage_needles: &[&[u8]],
    callback: &mut F,
    truncated_callback: &mut T,
) -> Result<u32, SourceScanError>
where
    F: FnMut(&Path, &[u8], &mut ScanStats),
    T: FnMut(&[u8]),
{
    let mut truncated_usage = 0_u32;
    cancellation.check()?;
    let mut file = File::open(path)?;
    file.seek(SeekFrom::Start(start_offset))?;
    let mut reader = BufReader::with_capacity(READ_BUFFER_BYTES, file);
    let mut line_buffer = Vec::new();
    loop {
        cancellation.check()?;
        let Some(line) = read_bounded_line(&mut reader, MAX_JSONL_RECORD_BYTES, &mut line_buffer)?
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
        callback(path, line, stats);
    }
    Ok(truncated_usage)
}

/// 行前缀是否含任一字面量 (与 `sources::line_may_match` 同口径)。
pub(crate) fn line_may_match(line: &[u8], needles: &[&[u8]]) -> bool {
    needles
        .iter()
        .any(|needle| memchr::memmem::find(line, needle).is_some())
}
