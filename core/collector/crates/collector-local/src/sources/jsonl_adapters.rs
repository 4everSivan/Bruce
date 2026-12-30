use super::codebuddy::{codebuddy_message_id, codebuddy_model, codebuddy_scope, codebuddy_usage};
use super::timing::{parse_iso_millis, scan_head_fields};
use super::{
    claude_cache_creation_1h, grok_content, grok_message_timestamp, line_may_match, number_u64,
    parse_json_line, project_from_parent, timestamp_number, SourceScan, SourceScanError,
};

/// 各 JSONL 适配器的解析前预筛子串 (C110): 只含判定所需的字面量, 是产出用量的必要条件。
const KIMI_USAGE_NEEDLES: &[&[u8]] = &[b"usage.record"];
const ASSISTANT_NEEDLES: &[&[u8]] = &[b"\"assistant\""];
const CODEBUDDY_NEEDLES: &[&[u8]] = &[b"\"assistant\"", b"\"function_call\""];
const GROK_NEEDLES: &[&[u8]] = &[b"\"user\"", b"\"assistant\""];
use crate::jsonl_cache::{
    scan_cached_jsonl_tree, scan_jsonl_file_from_offset,
    scan_jsonl_file_from_offset_with_truncated, CachedFilePayload, DedupeKey, JsonlAggregator,
    JsonlCacheAdapter, JsonlCacheConfig, JsonlObservation, UsageProbe,
};
use crate::scan_store::ScanCache;
use crate::ScanStats;
use collector_domain::{
    normalize_provider_id, CollectionWindow, RequestRecord, RequestRows, RequestTiming,
    UsageContribution, UsageContributionBuilder, UsageSample,
};
use collector_runtime::CancellationToken;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashMap};
use std::io;
use std::path::{Path, PathBuf};

/// v2 (C107): 观测值新增 Claude 1 小时 TTL 缓存写入份额; 旧条目按版本不匹配全量重建一次.
const JSONL_CACHE_PARSER_VERSION: u32 = 2;
/// Grok 独立的解析口径版本 (C194): Grok 口径变化只重建 Grok 条目, 不连带 Claude 等来源;
/// v3 (C194): 优先取消息级时间, 追加时已有观测保留原时间。C199 据此修正台账已落库的多计。
pub(crate) const GROK_PARSER_VERSION: u32 = 3;
const JSONL_CACHE_AGGREGATION_VERSION: u32 = 2;

pub(super) fn jsonl_cache_config<'a>(
    cache: impl Into<ScanCache<'a>>,
    source_id: &str,
    window: &CollectionWindow,
) -> JsonlCacheConfig<'a> {
    JsonlCacheConfig {
        cache: cache.into(),
        source_id: source_id.to_owned(),
        parser_version: if source_id == "grok" {
            GROK_PARSER_VERSION
        } else if source_id == "claude-code" {
            CLAUDE_PARSER_VERSION
        } else {
            JSONL_CACHE_PARSER_VERSION
        },
        aggregation_version: JSONL_CACHE_AGGREGATION_VERSION,
        window: window.clone(),
    }
}

/// Claude timing/context parser version, independent from the shared JSONL
/// parser version so timing/provider changes rebuild only Claude entries.
/// v4 (design/17 §4.2.2): extract `api-request-route.provider`.
const CLAUDE_PARSER_VERSION: u32 = 4;

/// 无去重的来源: 观测值按当前窗口逐条聚合 (C116: 缓存条目与窗口无关, 每次运行按当前窗口重建),
/// 逐文件并入后即丢弃载荷 (C176)。
pub(super) struct ObservationAggregator {
    builder: UsageContributionBuilder,
    absorbed: bool,
}

impl ObservationAggregator {
    fn new(window: &CollectionWindow, pricing: &collector_domain::PricingTable) -> Self {
        Self {
            builder: UsageContributionBuilder::with_pricing(window.clone(), pricing),
            absorbed: false,
        }
    }
}

impl JsonlAggregator for ObservationAggregator {
    fn absorb(&mut self, _file_key: &str, payload: &CachedFilePayload) {
        self.absorbed = true;
        for observation in &payload.observations {
            let _ = self
                .builder
                .record(observation.sample(payload.project.as_deref()));
        }
    }

    /// Kimi / Grok / Pi observations carry no stable request key, so this
    /// aggregator emits no request rows (design/14 §4.2.2).
    fn finish(
        self,
        _pricing: &collector_domain::PricingTable,
    ) -> Result<(UsageContribution, RequestRows, bool, Option<String>), SourceScanError> {
        Ok((
            self.builder.contribution(),
            RequestRows::default(),
            self.absorbed,
            None,
        ))
    }
}

/// 模型名与项目名驻留表 (C176): 去重表按下标引用, 不为每条观测复制字符串。
#[derive(Default)]
struct NameTable {
    names: Vec<String>,
    index: HashMap<String, u32>,
}

impl NameTable {
    fn intern(&mut self, value: &str) -> u32 {
        if let Some(&index) = self.index.get(value) {
            return index;
        }
        let index = self.names.len() as u32;
        self.names.push(value.to_owned());
        self.index.insert(value.to_owned(), index);
        index
    }

    fn name(&self, index: Option<u32>) -> Option<&str> {
        index.map(|index| self.names[index as usize].as_str())
    }
}

/// 去重期间保留的一条用量; 模型、项目与供应商为 `NameTable` 下标。
#[derive(Debug, Clone, Copy, Default)]
struct CompactUsage {
    input: u64,
    output: u64,
    cache_read: u64,
    cache_creation: u64,
    cache_creation_1h: u64,
    timestamp_millis: i64,
    /// C340: FieldMaxLastSeen 同键合并时记录最大观测时间，用于派生旧版 v3 曾写入的影子自然日。
    max_timestamp_millis: i64,
    model: Option<u32>,
    project: Option<u32>,
    provider: Option<u32>,
    /// Key of the observation that supplied the selected provider
    /// `(timestamp_millis, total_tokens)` for deterministic conflict resolution.
    provider_timestamp_millis: i64,
    provider_total_tokens: u64,
    timing: Option<collector_domain::RequestTiming>,
}

impl CompactUsage {
    fn total(&self) -> u64 {
        self.input
            .saturating_add(self.output)
            .saturating_add(self.cache_read)
            .saturating_add(self.cache_creation)
    }
}

/// 同一去重键多次出现时的取舍口径 (与参照实现一致)。
#[derive(Clone, Copy)]
pub(super) enum DedupeRule {
    /// Claude: 逐字段取最大 (流式写入的 usage 逐步增长), 时间戳 / 模型 / 项目取最后一次出现。
    FieldMaxLastSeen,
    /// CodeBuddy: 保留总量最大者, 总量相同取时间戳更晚者。
    LargestTotal,
}

/// 跨文件按消息 id 去重的来源 (Claude / CodeBuddy / dsh)。去重表须看完全部文件才能定稿, 但
/// 只保留定长键 + 紧凑用量; 产出顺序同旧实现: 去重表按键序, 其后为无 id 的观测 (按遍历顺序)。
pub(super) struct DedupedAggregator {
    window: CollectionWindow,
    rule: DedupeRule,
    best: BTreeMap<DedupeKey, CompactUsage>,
    /// C340 (P0-05): 无稳定去重键的观测按 `(file_key_hash, 文件内序号)` 稳定标识，
    /// 避免移除排序靠前的文件导致剩余记录全局下标漂移而重复入账。
    direct: Vec<(u64, u32, CompactUsage)>,
    /// C340 (P0-04): 仅对存在跨时刻多行流式观测的去重键记录观测点 `(ts, bucket)`，
    /// 供历史台账在旧时区下结合请求级证据精确核验旧版跨日/跨月重复入账。
    multi_ts_obs: HashMap<DedupeKey, Vec<(i64, collector_domain::TokenBucket)>>,
    names: NameTable,
    absorbed: bool,
}

impl DedupedAggregator {
    pub(super) fn new(window: &CollectionWindow, rule: DedupeRule) -> Self {
        Self {
            window: window.clone(),
            rule,
            best: BTreeMap::new(),
            direct: Vec::new(),
            multi_ts_obs: HashMap::new(),
            names: NameTable::default(),
            absorbed: false,
        }
    }
}

impl JsonlAggregator for DedupedAggregator {
    fn absorb(&mut self, file_key: &str, payload: &CachedFilePayload) {
        self.absorbed = true;
        let file_hash = stable_file_hash(file_key);
        let mut direct_seq = 0u32;
        let project = payload
            .project
            .as_deref()
            .map(|project| self.names.intern(project));
        for observation in &payload.observations {
            let total_tokens = observation
                .input
                .saturating_add(observation.output)
                .saturating_add(observation.cache_read)
                .saturating_add(observation.cache_creation);
            let usage = CompactUsage {
                input: observation.input,
                output: observation.output,
                cache_read: observation.cache_read,
                cache_creation: observation.cache_creation,
                cache_creation_1h: observation.cache_creation_1h,
                timestamp_millis: observation.timestamp_millis,
                max_timestamp_millis: observation.timestamp_millis,
                model: observation
                    .model
                    .as_deref()
                    .map(|model| self.names.intern(model)),
                project,
                provider: observation
                    .provider_id
                    .as_deref()
                    .map(|provider| self.names.intern(provider)),
                provider_timestamp_millis: observation.timestamp_millis,
                provider_total_tokens: total_tokens,
                timing: observation.timing,
            };
            let Some(key) = observation.dedupe_key else {
                self.direct.push((file_hash, direct_seq, usage));
                direct_seq = direct_seq.saturating_add(1);
                continue;
            };
            match self.rule {
                DedupeRule::FieldMaxLastSeen => {
                    use std::collections::btree_map::Entry;
                    match self.best.entry(key) {
                        Entry::Vacant(slot) => {
                            slot.insert(usage);
                        }
                        Entry::Occupied(mut slot) => {
                            let entry = slot.get_mut();
                            if usage.timestamp_millis != entry.timestamp_millis
                                || self.multi_ts_obs.contains_key(&key)
                            {
                                let points = self.multi_ts_obs.entry(key).or_insert_with(|| {
                                    vec![(entry.timestamp_millis, compact_usage_bucket(entry))]
                                });
                                points.push((usage.timestamp_millis, compact_usage_bucket(&usage)));
                            }
                            entry.input = entry.input.max(usage.input);
                            entry.output = entry.output.max(usage.output);
                            entry.cache_read = entry.cache_read.max(usage.cache_read);
                            entry.cache_creation = entry.cache_creation.max(usage.cache_creation);
                            entry.cache_creation_1h =
                                entry.cache_creation_1h.max(usage.cache_creation_1h);
                            // C340: 同键流式追加保持最早观测时间，确保跨午夜/跨月追加与
                            // 一次完整冷扫归属同一自然日与自然月，不会在两月重复计账。
                            entry.timestamp_millis =
                                entry.timestamp_millis.min(usage.timestamp_millis);
                            entry.max_timestamp_millis =
                                entry.max_timestamp_millis.max(usage.max_timestamp_millis);
                            entry.model = usage.model;
                            entry.project = usage.project;
                            entry.timing =
                                super::timing::merge_optional_timing(entry.timing, usage.timing);
                            merge_provider_candidate(
                                entry,
                                usage.provider,
                                usage.provider_timestamp_millis,
                                usage.provider_total_tokens,
                                &self.names,
                            );
                        }
                    }
                }
                DedupeRule::LargestTotal => {
                    let replace = match self.best.get(&key) {
                        None => true,
                        Some(previous) => {
                            usage.total() > previous.total()
                                || (usage.total() == previous.total()
                                    && usage.timestamp_millis > previous.timestamp_millis)
                        }
                    };
                    if replace {
                        let previous_provider = self.best.get(&key).map(|entry| {
                            (
                                entry.provider,
                                entry.provider_timestamp_millis,
                                entry.provider_total_tokens,
                            )
                        });
                        let existing_timing = self.best.get(&key).and_then(|entry| entry.timing);
                        let mut chosen = usage;
                        chosen.timing =
                            super::timing::merge_optional_timing(existing_timing, chosen.timing);
                        chosen.provider = previous_provider.and_then(|entry| entry.0);
                        chosen.provider_timestamp_millis =
                            previous_provider.map_or(0, |entry| entry.1);
                        chosen.provider_total_tokens = previous_provider.map_or(0, |entry| entry.2);
                        self.best.insert(key, chosen);
                        if let Some(entry) = self.best.get_mut(&key) {
                            merge_provider_candidate(
                                entry,
                                usage.provider,
                                usage.provider_timestamp_millis,
                                usage.provider_total_tokens,
                                &self.names,
                            );
                        }
                    } else if let Some(previous) = self.best.get_mut(&key) {
                        previous.timing =
                            super::timing::merge_optional_timing(previous.timing, usage.timing);
                        merge_provider_candidate(
                            previous,
                            usage.provider,
                            usage.provider_timestamp_millis,
                            usage.provider_total_tokens,
                            &self.names,
                        );
                    }
                }
            }
        }
    }

    fn finish(
        self,
        pricing: &collector_domain::PricingTable,
    ) -> Result<(UsageContribution, RequestRows, bool, Option<String>), SourceScanError> {
        let mut builder = UsageContributionBuilder::with_pricing(self.window.clone(), pricing);
        let mut multi_ts_obs = self.multi_ts_obs;
        for (key, usage) in self.best {
            let model = self.names.name(usage.model);
            let project = self.names.name(usage.project);
            let provider = self.names.name(usage.provider);
            let sample = UsageSample {
                timestamp_millis: usage.timestamp_millis,
                model,
                input: usage.input,
                output: usage.output,
                cache_read: usage.cache_read,
                cache_creation: usage.cache_creation,
                cache_creation_1h: usage.cache_creation_1h,
                project,
            };
            let observation_points = if usage.max_timestamp_millis != usage.timestamp_millis {
                multi_ts_obs.remove(&key).unwrap_or_default()
            } else {
                Vec::new()
            };
            let _ = builder.record_unit(format!("k:{key:032x}"), sample, observation_points);
            if !builder.keeps_request(usage.timestamp_millis) {
                continue;
            }
            builder.record_request(RequestRecord {
                key: format!("{key:032x}"),
                timestamp_millis: usage.timestamp_millis,
                model: model.map(str::to_owned),
                raw_model: model.map(str::to_owned),
                provider_id: provider.map(str::to_owned),
                project: project.map(str::to_owned),
                input: usage.input,
                output: usage.output,
                cache_read: usage.cache_read,
                cache_creation: usage.cache_creation,
                cache_creation_1h: usage.cache_creation_1h,
                fidelity: "exact".to_owned(),
                timing: usage.timing,
            });
        }
        for (file_hash, seq, usage) in self.direct {
            let model = self.names.name(usage.model);
            let _ = builder.record_unit(
                format!("d:{file_hash:016x}:{seq}"),
                UsageSample {
                    timestamp_millis: usage.timestamp_millis,
                    model,
                    input: usage.input,
                    output: usage.output,
                    cache_read: usage.cache_read,
                    cache_creation: usage.cache_creation,
                    cache_creation_1h: usage.cache_creation_1h,
                    project: self.names.name(usage.project),
                },
                Vec::new(),
            );
        }
        let contribution = builder.contribution();
        let requests = builder.take_requests();
        Ok((contribution, requests, self.absorbed, None))
    }
}

fn compact_usage_bucket(usage: &CompactUsage) -> collector_domain::TokenBucket {
    let mut bucket = collector_domain::TokenBucket::default();
    bucket.add(
        usage.input,
        usage.output,
        usage.cache_read,
        usage.cache_creation,
    );
    bucket.cache_creation_1h = usage.cache_creation_1h.min(usage.cache_creation);
    bucket
}

/// 稳定的 64 位 FNV-1a 文件键摘要，用于无去重键观测的跨次稳定单元标识 (C340 P0-05)。
fn stable_file_hash(key: &str) -> u64 {
    let mut hash = 0xcbf2_9ce4_8422_2325_u64;
    for byte in key.as_bytes() {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// Deterministic, commutative, associative and idempotent provider merge for
/// cross-file dedupe (design/17 §4.2.2). Empty never overwrites; conflicting
/// values pick the larger `(timestamp_millis, total_tokens)` observation, then
/// the lexicographically smaller provider id. The comparison mirrors
/// `collector_domain::merge_provider_id` while keeping `CompactUsage` Copy.
fn merge_provider_candidate(
    entry: &mut CompactUsage,
    candidate: Option<u32>,
    candidate_timestamp_millis: i64,
    candidate_total_tokens: u64,
    names: &NameTable,
) {
    let Some(candidate) = candidate else {
        return;
    };
    let candidate_key = (candidate_timestamp_millis, candidate_total_tokens);
    match entry.provider {
        None => {
            entry.provider = Some(candidate);
            entry.provider_timestamp_millis = candidate_timestamp_millis;
            entry.provider_total_tokens = candidate_total_tokens;
        }
        Some(existing) if existing == candidate => {
            let existing_key = (entry.provider_timestamp_millis, entry.provider_total_tokens);
            if candidate_key > existing_key {
                entry.provider_timestamp_millis = candidate_timestamp_millis;
                entry.provider_total_tokens = candidate_total_tokens;
            }
        }
        Some(existing) => {
            let existing_key = (entry.provider_timestamp_millis, entry.provider_total_tokens);
            let choose_candidate = match candidate_key.cmp(&existing_key) {
                std::cmp::Ordering::Greater => true,
                std::cmp::Ordering::Less => false,
                std::cmp::Ordering::Equal => {
                    let existing_name = names.name(Some(existing)).unwrap_or("");
                    let candidate_name = names.name(Some(candidate)).unwrap_or("");
                    candidate_name < existing_name
                }
            };
            if choose_candidate {
                entry.provider = Some(candidate);
                entry.provider_timestamp_millis = candidate_timestamp_millis;
                entry.provider_total_tokens = candidate_total_tokens;
            }
        }
    }
}

/// 一行对 usage 口径哨兵 (C193) 的意义: 不是应带用量的行 / 是但取不到用量 / 解析出的观测。
pub(super) enum LineUsage {
    Skip,
    Missing,
    Usage(JsonlObservation),
}

impl From<Option<JsonlObservation>> for LineUsage {
    fn from(observation: Option<JsonlObservation>) -> Self {
        observation.map_or(Self::Skip, Self::Usage)
    }
}

fn observation_has_usage(observation: &JsonlObservation) -> bool {
    observation.input > 0
        || observation.output > 0
        || observation.cache_read > 0
        || observation.cache_creation > 0
}

#[allow(clippy::too_many_arguments)]
fn parse_cached_file<F>(
    path: &Path,
    modified: f64,
    start_offset: u64,
    cancellation: &CancellationToken,
    stats: &mut ScanStats,
    needles: &[&[u8]],
    project: Option<String>,
    mut parse: F,
) -> Result<CachedFilePayload, SourceScanError>
where
    F: FnMut(&Path, f64, Value, &mut ScanStats) -> LineUsage,
{
    let mut observations = Vec::new();
    let mut probe = UsageProbe::default();
    // C195: 预筛字面量是产出用量的必要条件 (C110), 超长行的保留前缀命中即为疑似用量行。
    probe.truncated_usage = scan_jsonl_file_from_offset(
        path,
        start_offset,
        cancellation,
        stats,
        needles,
        |path, line, stats| {
            if !line_may_match(line, needles) {
                stats.ignored_lines = stats.ignored_lines.saturating_add(1);
                return;
            }
            let Some(value) = parse_json_line(line, stats) else {
                return;
            };
            match parse(path, modified, value, stats) {
                LineUsage::Skip => {}
                LineUsage::Missing => probe.observe(false),
                LineUsage::Usage(observation) => {
                    probe.observe(observation_has_usage(&observation));
                    observations.push(observation);
                }
            }
        },
    )?;
    Ok(CachedFilePayload {
        project,
        observations,
        probe,
        adapter_state: None,
        ..CachedFilePayload::default()
    })
}

/// Kimi Work 与 Kimi Code CLI 共用的 `usage.record` 解析 (C116: Kimi Code CLI 不再走独立的
/// 旧版缓存引擎, 两者仅缓存命名空间不同)。
pub(super) struct KimiUsageJsonlAdapter {
    source_id: &'static str,
}

impl JsonlCacheAdapter for KimiUsageJsonlAdapter {
    type Aggregator = ObservationAggregator;

    fn source_id(&self) -> &'static str {
        self.source_id
    }

    fn parse_file(
        &self,
        path: &Path,
        modified: f64,
        start_offset: u64,
        _window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
        _previous: Option<&CachedFilePayload>,
    ) -> Result<CachedFilePayload, SourceScanError> {
        parse_cached_file(
            path,
            modified,
            start_offset,
            cancellation,
            stats,
            KIMI_USAGE_NEEDLES,
            None,
            |_, _, value, stats| {
                if value.get("type").and_then(Value::as_str) != Some("usage.record") {
                    stats.ignored_lines = stats.ignored_lines.saturating_add(1);
                    return LineUsage::Skip;
                }
                let Some(timestamp) = timestamp_number(value.get("time")) else {
                    stats.malformed_lines = stats.malformed_lines.saturating_add(1);
                    return LineUsage::Skip;
                };
                let usage = value.get("usage");
                stats.usage_records = stats.usage_records.saturating_add(1);
                LineUsage::Usage(JsonlObservation {
                    dedupe_key: None,
                    timestamp_millis: timestamp,
                    model: value
                        .get("model")
                        .and_then(Value::as_str)
                        .map(str::to_owned),
                    provider_id: None,
                    input: number_u64(usage.and_then(|value| value.get("inputOther"))),
                    output: number_u64(usage.and_then(|value| value.get("output"))),
                    cache_read: number_u64(usage.and_then(|value| value.get("inputCacheRead"))),
                    cache_creation: number_u64(
                        usage.and_then(|value| value.get("inputCacheCreation")),
                    ),
                    cache_creation_1h: 0,
                    timing: None,
                })
            },
        )
    }

    fn aggregator(
        &self,
        window: &CollectionWindow,
        pricing: &collector_domain::PricingTable,
    ) -> Self::Aggregator {
        ObservationAggregator::new(window, pricing)
    }
}

pub fn scan_kimi_tree_cached<'a>(
    root: &Path,
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree(
        root,
        &jsonl_cache_config(cache, "kimi-work", window),
        &KimiUsageJsonlAdapter {
            source_id: "kimi-work",
        },
        cancellation,
    )
}

/// Kimi Code CLI (`~/.kimi-code/sessions`) 的缓存扫描 (C116)。
pub fn scan_kimi_cli_cached<'a>(
    root: &Path,
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree(
        root,
        &jsonl_cache_config(cache, "kimi-code-cli", window),
        &KimiUsageJsonlAdapter {
            source_id: "kimi-code-cli",
        },
        cancellation,
    )
}

struct ClaudeJsonlAdapter;

const CLAUDE_ANCHOR_LIMIT: usize = 256;
const CLAUDE_API_LIMIT: usize = 128;
const CLAUDE_DRAFT_LIMIT: usize = 64;
const CLAUDE_LEGACY_TIMING_NEEDLES: &[&[u8]] = &[
    b"\"api-request\"",
    b"\"api-request-route\"",
    b"\"parentUuid\"",
];

fn claude_ref_key(namespace: &str, value: &str) -> String {
    format!("{:032x}", dedupe_key(namespace, value))
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct ClaudeAnchor {
    parent: Option<String>,
    timestamp_ms: Option<i64>,
    is_attachment: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct ClaudeTimingDraft {
    first_parent: Option<String>,
    request_ref: Option<String>,
    first_block_seen: bool,
    first_output_ms: Option<i64>,
    end_ms: Option<i64>,
    stop_reason_present: bool,
    /// Legacy rows have no apiBlockIndex; only a single complete assistant
    /// line for a message id is treated as a complete first block.
    #[serde(default)]
    legacy_observations: usize,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct ClaudeApiAnchor {
    timestamp_ms: Option<i64>,
    provider_id: Option<String>,
}

/// Adapter-private incremental timing/provider context for Claude
/// (design/14 §4.2.11.2, design/17 §4.2.2): hashed chain/api-request anchors,
/// the latest route provider and unfinished message drafts. Persisted only as
/// the cache entry's opaque adapter sidecar; never enters shared observations
/// or generic aggregators.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct ClaudeTimingState {
    anchors: BTreeMap<String, ClaudeAnchor>,
    api_requests: BTreeMap<String, ClaudeApiAnchor>,
    #[serde(default)]
    route_providers: BTreeMap<String, String>,
    #[serde(default)]
    last_route_provider: Option<String>,
    drafts: BTreeMap<String, ClaudeTimingDraft>,
}

fn insert_bounded<V>(map: &mut BTreeMap<String, V>, key: String, value: V, limit: usize) {
    if !map.contains_key(&key) && map.len() >= limit {
        if let Some(oldest) = map.keys().next().cloned() {
            map.remove(&oldest);
        }
    }
    map.insert(key, value);
}

impl ClaudeTimingState {
    fn observe_head(&mut self, window: &CollectionWindow, fields: &super::timing::HeadFields) {
        match fields.top_type.as_deref() {
            Some("api-request-route") => {
                let provider = fields.provider.as_deref().and_then(normalize_provider_id);
                // An explicit route line with an invalid/missing provider clears
                // the previous route so later rows fall back to the session
                // placeholder instead of being misattributed to an old route.
                self.last_route_provider = provider.clone();
                // Real Claude samples carry only sessionId, but bind by request
                // association id when a future/fixture route line provides one
                // (supports route before/after api-request).
                if let (Some(provider), Some(id)) = (
                    provider,
                    fields.top_id.as_deref().or(fields.request_ref.as_deref()),
                ) {
                    insert_bounded(
                        &mut self.route_providers,
                        claude_ref_key("claude-api-request", id),
                        provider,
                        CLAUDE_API_LIMIT,
                    );
                }
            }
            Some("api-request") => {
                let Some(id) = fields.top_id.as_deref() else {
                    return;
                };
                let key = claude_ref_key("claude-api-request", id);
                let timestamp_ms = parse_iso_millis(window, fields.timestamp.as_deref());
                let provider_id = self.route_providers.get(&key).cloned();
                match self.api_requests.get_mut(&key) {
                    Some(anchor) => {
                        if timestamp_ms.is_some() {
                            anchor.timestamp_ms = timestamp_ms;
                        }
                        if anchor.provider_id.is_none() {
                            anchor.provider_id = provider_id;
                        }
                    }
                    None => {
                        if timestamp_ms.is_some() || provider_id.is_some() {
                            insert_bounded(
                                &mut self.api_requests,
                                key,
                                ClaudeApiAnchor {
                                    timestamp_ms,
                                    provider_id,
                                },
                                CLAUDE_API_LIMIT,
                            );
                        }
                    }
                }
            }
            Some(type_name @ ("user" | "attachment" | "system")) => {
                let Some(uuid) = fields.uuid.as_deref() else {
                    return;
                };
                let key = claude_ref_key("claude-node", uuid);
                let parent = fields
                    .parent_uuid
                    .as_deref()
                    .map(|value| claude_ref_key("claude-node", value));
                let timestamp_ms = parse_iso_millis(window, fields.timestamp.as_deref());
                if timestamp_ms.is_some() || parent.is_some() {
                    insert_bounded(
                        &mut self.anchors,
                        key,
                        ClaudeAnchor {
                            parent,
                            timestamp_ms,
                            is_attachment: type_name == "attachment",
                        },
                        CLAUDE_ANCHOR_LIMIT,
                    );
                }
            }
            _ => {}
        }
    }

    fn resolve_assistant_provider(
        &self,
        request_ref: Option<&str>,
        draft_ref: Option<&str>,
    ) -> Option<String> {
        let reference = request_ref.or(draft_ref);
        reference
            .and_then(|reference| {
                self.route_providers.get(reference).cloned().or_else(|| {
                    self.api_requests
                        .get(reference)
                        .and_then(|anchor| anchor.provider_id.clone())
                })
            })
            .or_else(|| self.last_route_provider.clone())
    }

    fn observe_assistant_value(
        &mut self,
        window: &CollectionWindow,
        value: &Value,
    ) -> (Option<RequestTiming>, Option<String>) {
        let request_ref = value
            .get("requestRef")
            .and_then(Value::as_str)
            .map(|id| claude_ref_key("claude-api-request", id));
        let Some(message) = value.get("message") else {
            return (
                None,
                self.resolve_assistant_provider(request_ref.as_deref(), None),
            );
        };
        let Some(message_id) = message.get("id").and_then(Value::as_str) else {
            return (
                None,
                self.resolve_assistant_provider(request_ref.as_deref(), None),
            );
        };
        let key = format!("{:032x}", dedupe_key("claude-message", message_id));
        let mut draft = self.drafts.remove(&key).unwrap_or_default();
        let provider_id =
            self.resolve_assistant_provider(request_ref.as_deref(), draft.request_ref.as_deref());
        let timestamp_ms = value
            .get("timestamp")
            .and_then(Value::as_str)
            .and_then(|raw| window.epoch_millis_from_iso(raw));
        let thinking_ms = value
            .get("thinkingDurationMs")
            .and_then(Value::as_i64)
            .filter(|duration| *duration > 0);
        let block_index = value.get("apiBlockIndex").and_then(Value::as_i64);
        let parent = value
            .get("parentUuid")
            .and_then(Value::as_str)
            .map(|id| claude_ref_key("claude-node", id));
        let first_type = value
            .pointer("/message/content/0/type")
            .and_then(Value::as_str);
        let first_output = if first_type == Some("thinking") {
            thinking_ms.and_then(|duration| timestamp_ms.and_then(|end| end.checked_sub(duration)))
        } else {
            None
        };
        let stop_present = message.get("stop_reason").and_then(Value::as_str).is_some();

        let legacy_observation = if block_index.is_none() {
            draft.legacy_observations = draft.legacy_observations.saturating_add(1);
            Some(draft.legacy_observations)
        } else {
            None
        };
        let is_first_block = match block_index {
            Some(0) => true,
            Some(_) => false,
            // Legacy logs without apiBlockIndex are estimable only when the
            // complete reply is a single assistant line. Multiple fragments
            // are ambiguous: do not guess a first block or first token.
            None => legacy_observation == Some(1),
        };
        if matches!(legacy_observation, Some(count) if count > 1) {
            draft.first_block_seen = false;
            draft.first_parent = None;
            draft.request_ref = None;
            draft.first_output_ms = None;
            if let Some(timestamp_ms) = timestamp_ms {
                draft.end_ms = Some(
                    draft
                        .end_ms
                        .map_or(timestamp_ms, |previous| previous.max(timestamp_ms)),
                );
            }
            if stop_present {
                draft.stop_reason_present = true;
            }
            insert_bounded(&mut self.drafts, key, draft, CLAUDE_DRAFT_LIMIT);
            return (None, provider_id);
        }
        if is_first_block {
            draft.first_block_seen = true;
            draft.first_parent = parent;
            draft.request_ref = request_ref;
            draft.first_output_ms = first_output;
        } else {
            if draft.first_parent.is_none() {
                draft.first_parent = parent;
            }
            if draft.request_ref.is_none() {
                draft.request_ref = request_ref;
            }
        }
        if let Some(timestamp_ms) = timestamp_ms {
            draft.end_ms = Some(
                draft
                    .end_ms
                    .map_or(timestamp_ms, |previous| previous.max(timestamp_ms)),
            );
        }
        if stop_present {
            draft.stop_reason_present = true;
        }
        let timing = self.resolve_draft_timing(&draft);
        insert_bounded(&mut self.drafts, key, draft, CLAUDE_DRAFT_LIMIT);
        (timing, provider_id)
    }

    fn resolve_draft_timing(&self, draft: &ClaudeTimingDraft) -> Option<RequestTiming> {
        if !draft.first_block_seen || !draft.stop_reason_present {
            return None;
        }
        let end_ms = draft.end_ms?;
        let chain_start = draft
            .first_parent
            .as_deref()
            .and_then(|parent| self.resolve_chain_start(parent));
        let api_start = draft
            .request_ref
            .as_deref()
            .and_then(|reference| self.api_requests.get(reference))
            .and_then(|anchor| anchor.timestamp_ms);
        let start_ms = match (chain_start, api_start) {
            (Some(chain), Some(api)) => Some(chain.max(api)),
            (chain, api) => chain.or(api),
        }?;
        RequestTiming::estimated_between(start_ms, end_ms, draft.first_output_ms)
    }

    fn resolve_chain_start(&self, start_key: &str) -> Option<i64> {
        let mut current = start_key.to_owned();
        for _ in 0..32 {
            let anchor = self.anchors.get(&current)?;
            if !anchor.is_attachment {
                return anchor.timestamp_ms;
            }
            current = anchor.parent.clone()?;
        }
        None
    }
}

fn source_digest(source_id: &str, value: &str) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(b"bruce-jsonl-dedupe-v1\0");
    hasher.update(source_id.as_bytes());
    hasher.update([0]);
    hasher.update(value.as_bytes());
    hasher.finalize().into()
}

/// 参照实现的去重键: 完整 SHA-256 的十六进制。
#[cfg(test)]
pub(super) fn digest_source_key(source_id: &str, value: &str) -> String {
    source_digest(source_id, value)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// 缓存层去重键 (C176): 同一 SHA-256 的前 128 位 (大端), 与 `digest_source_key` 同序。
pub(super) fn dedupe_key(source_id: &str, value: &str) -> DedupeKey {
    let digest = source_digest(source_id, value);
    let mut prefix = [0u8; 16];
    prefix.copy_from_slice(&digest[..16]);
    DedupeKey::from_be_bytes(prefix)
}

/// Claude 会话的项目名: 父目录名, 子代理会话加「·子代理」后缀。
fn claude_project(path: &Path) -> Option<String> {
    project_from_parent(path).map(|mut project| {
        if path
            .components()
            .any(|part| part.as_os_str() == "subagents")
        {
            project.push_str(" ·子代理");
        }
        project
    })
}

fn claude_observation(window: &CollectionWindow, value: &Value) -> Option<JsonlObservation> {
    if value.get("type").and_then(Value::as_str) != Some("assistant") {
        return None;
    }
    let timestamp = value
        .get("timestamp")
        .and_then(Value::as_str)
        .and_then(|value| window.epoch_from_iso(value))
        .map(|value| value.saturating_mul(1000))?;
    let message = value.get("message").unwrap_or(&Value::Null);
    let usage = message.get("usage").unwrap_or(&Value::Null);
    Some(JsonlObservation {
        dedupe_key: message
            .get("id")
            .and_then(Value::as_str)
            .map(|id| dedupe_key("claude-message", id)),
        timestamp_millis: timestamp,
        model: message
            .get("model")
            .and_then(Value::as_str)
            .map(str::to_owned),
        provider_id: None,
        input: number_u64(usage.get("input_tokens")),
        output: number_u64(usage.get("output_tokens")),
        cache_read: number_u64(usage.get("cache_read_input_tokens")),
        cache_creation: number_u64(usage.get("cache_creation_input_tokens")),
        cache_creation_1h: claude_cache_creation_1h(usage),
        timing: None,
    })
}

impl JsonlCacheAdapter for ClaudeJsonlAdapter {
    type Aggregator = DedupedAggregator;

    fn source_id(&self) -> &'static str {
        "claude-code"
    }

    fn parse_file(
        &self,
        path: &Path,
        modified: f64,
        start_offset: u64,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
        previous: Option<&CachedFilePayload>,
    ) -> Result<CachedFilePayload, SourceScanError> {
        let _ = modified;
        let timing_state = std::cell::RefCell::new(if start_offset == 0 {
            ClaudeTimingState::default()
        } else {
            previous
                .and_then(|previous| previous.adapter_state.as_ref())
                .and_then(|state| serde_json::from_value::<ClaudeTimingState>(state.clone()).ok())
                .unwrap_or_default()
        });
        let mut observations = Vec::new();
        let mut probe = UsageProbe::default();
        let truncated_usage = scan_jsonl_file_from_offset_with_truncated(
            path,
            start_offset,
            cancellation,
            stats,
            ASSISTANT_NEEDLES,
            &mut |_, line, stats| {
                if line_may_match(line, ASSISTANT_NEEDLES) {
                    let Some(value) = parse_json_line(line, stats) else {
                        return;
                    };
                    if value.get("type").and_then(Value::as_str) == Some("assistant") {
                        let (timing, provider_id) = timing_state
                            .borrow_mut()
                            .observe_assistant_value(window, &value);
                        let observation =
                            claude_observation(window, &value).map(|mut observation| {
                                observation.timing = timing;
                                observation.provider_id = provider_id;
                                observation
                            });
                        if observation.is_some() {
                            stats.usage_records = stats.usage_records.saturating_add(1);
                        }
                        if let Some(observation) = observation {
                            probe.observe(observation_has_usage(&observation));
                            observations.push(observation);
                        }
                        return;
                    }
                    let fields = scan_head_fields(line);
                    timing_state.borrow_mut().observe_head(window, &fields);
                    return;
                }
                if line_may_match(line, CLAUDE_LEGACY_TIMING_NEEDLES) {
                    let fields = scan_head_fields(line);
                    timing_state.borrow_mut().observe_head(window, &fields);
                    return;
                }
                stats.ignored_lines = stats.ignored_lines.saturating_add(1);
            },
            &mut |prefix: &[u8]| {
                let fields = scan_head_fields(prefix);
                timing_state.borrow_mut().observe_head(window, &fields);
            },
        )?;
        probe.truncated_usage = truncated_usage;
        let state_snapshot = timing_state.borrow().clone();
        let adapter_state = serde_json::to_value(&state_snapshot).ok();
        Ok(CachedFilePayload {
            project: claude_project(path),
            observations,
            probe,
            adapter_state,
            ..CachedFilePayload::default()
        })
    }

    fn aggregator(
        &self,
        window: &CollectionWindow,
        _pricing: &collector_domain::PricingTable,
    ) -> Self::Aggregator {
        DedupedAggregator::new(window, DedupeRule::FieldMaxLastSeen)
    }
}

/// 测试专用 (C196): 每个文件处理前回调, 用于模拟列目录后文件被删除的竞态。
#[cfg(test)]
pub(super) fn scan_claude_cached_with_hook(
    root: &Path,
    window: &CollectionWindow,
    cache_root: &Path,
    before_file: &mut dyn FnMut(&Path),
) -> Result<SourceScan, SourceScanError> {
    crate::jsonl_cache::scan_cached_jsonl_tree_with_hook(
        root,
        &jsonl_cache_config(cache_root, "claude-code", window),
        &ClaudeJsonlAdapter,
        &CancellationToken::new(),
        before_file,
    )
}

/// 测试专用 (C253): stat 之后、解析之前回调, 用于模拟活跃 CLI 的追加写竞态。
#[cfg(test)]
pub(super) fn scan_claude_cached_with_stat_hook(
    root: &Path,
    window: &CollectionWindow,
    cache_root: &Path,
    after_stat: &mut dyn FnMut(&Path),
) -> Result<SourceScan, SourceScanError> {
    crate::jsonl_cache::scan_cached_jsonl_tree_with_stat_hook(
        root,
        &jsonl_cache_config(cache_root, "claude-code", window),
        &ClaudeJsonlAdapter,
        &CancellationToken::new(),
        after_stat,
    )
}

pub fn scan_claude_cached<'a>(
    root: &Path,
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree(
        root,
        &jsonl_cache_config(cache, "claude-code", window),
        &ClaudeJsonlAdapter,
        cancellation,
    )
}

struct CodeBuddyJsonlAdapter;

fn codebuddy_observation(path: &Path, value: &Value, stats: &mut ScanStats) -> LineUsage {
    let record_type = value.get("type").and_then(Value::as_str);
    if record_type != Some("message") && record_type != Some("function_call") {
        return LineUsage::Skip;
    }
    if record_type == Some("message")
        && value.get("role").and_then(Value::as_str) != Some("assistant")
    {
        return LineUsage::Skip;
    }
    let Some(timestamp) = timestamp_number(value.get("timestamp")) else {
        return LineUsage::Skip;
    };
    let Some((input, output, cache_read, cache_creation)) = codebuddy_usage(value) else {
        return LineUsage::Missing;
    };
    stats.usage_records = stats.usage_records.saturating_add(1);
    let raw_key =
        codebuddy_message_id(value).map(|id| format!("{}::{id}", codebuddy_scope(path, value),));
    LineUsage::Usage(JsonlObservation {
        dedupe_key: raw_key
            .as_deref()
            .map(|key| dedupe_key("codebuddy-message", key)),
        timestamp_millis: timestamp,
        model: codebuddy_model(value),
        provider_id: None,
        input,
        output,
        cache_read,
        cache_creation,
        cache_creation_1h: 0,
        timing: None,
    })
}

impl JsonlCacheAdapter for CodeBuddyJsonlAdapter {
    type Aggregator = DedupedAggregator;

    fn source_id(&self) -> &'static str {
        "codebuddy"
    }

    fn parse_file(
        &self,
        path: &Path,
        modified: f64,
        start_offset: u64,
        _window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
        _previous: Option<&CachedFilePayload>,
    ) -> Result<CachedFilePayload, SourceScanError> {
        parse_cached_file(
            path,
            modified,
            start_offset,
            cancellation,
            stats,
            CODEBUDDY_NEEDLES,
            project_from_parent(path),
            |path, _, value, stats| codebuddy_observation(path, &value, stats),
        )
    }

    fn aggregator(
        &self,
        window: &CollectionWindow,
        _pricing: &collector_domain::PricingTable,
    ) -> Self::Aggregator {
        DedupedAggregator::new(window, DedupeRule::LargestTotal)
    }
}

pub fn scan_codebuddy_cached<'a>(
    root: &Path,
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree(
        root,
        &jsonl_cache_config(cache, "codebuddy", window),
        &CodeBuddyJsonlAdapter,
        cancellation,
    )
}

struct GrokJsonlAdapter;

/// Grok 会话的项目名: 会话文件的祖父目录名。
fn grok_project(path: &Path) -> Option<String> {
    path.parent()
        .and_then(Path::parent)
        .and_then(Path::file_name)
        .and_then(|value| value.to_str())
        .map(str::to_owned)
}

/// Grok 观测的时间 (C194): 来源带消息级时间时优先使用; 没有时取解析该行时的文件 mtime ——
/// 追加段的新观测取当时的 mtime, 已缓存的观测保留首次记录的时间 (默认 `merge_append`),
/// 不再随最后一次写入整体漂移到新日期 (叠加 T26 台账按日取大会变成跨日重复计数)。
fn grok_observation(
    window: &CollectionWindow,
    modified: f64,
    value: &Value,
) -> Option<JsonlObservation> {
    let kind = value.get("type").and_then(Value::as_str);
    if kind != Some("user") && kind != Some("assistant") {
        return None;
    }
    let content = grok_content(value.get("content"));
    if content.is_empty() {
        return None;
    }
    let tokens = (content.chars().count() as u64 / 4).max(1);
    Some(JsonlObservation {
        dedupe_key: None,
        timestamp_millis: grok_message_timestamp(value, window)
            .unwrap_or((modified * 1000.0) as i64),
        model: Some("grok".to_owned()),
        provider_id: None,
        input: if kind == Some("user") { tokens } else { 0 },
        output: if kind == Some("assistant") { tokens } else { 0 },
        cache_read: 0,
        cache_creation: 0,
        cache_creation_1h: 0,
        timing: None,
    })
}

impl JsonlCacheAdapter for GrokJsonlAdapter {
    type Aggregator = ObservationAggregator;

    fn source_id(&self) -> &'static str {
        "grok"
    }

    fn parse_file(
        &self,
        path: &Path,
        modified: f64,
        start_offset: u64,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
        _previous: Option<&CachedFilePayload>,
    ) -> Result<CachedFilePayload, SourceScanError> {
        parse_cached_file(
            path,
            modified,
            start_offset,
            cancellation,
            stats,
            GROK_NEEDLES,
            grok_project(path),
            |_, modified, value, stats| {
                let observation = grok_observation(window, modified, &value);
                if observation.is_some() {
                    stats.usage_records = stats.usage_records.saturating_add(1);
                }
                observation.into()
            },
        )
    }

    fn aggregator(
        &self,
        window: &CollectionWindow,
        pricing: &collector_domain::PricingTable,
    ) -> Self::Aggregator {
        ObservationAggregator::new(window, pricing)
    }
}

pub fn scan_grok_cached<'a>(
    roots: &[PathBuf],
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let cache = cache.into();
    let mut builder = UsageContributionBuilder::new(window.clone());
    let mut stats = ScanStats::default();
    let mut found = false;
    let mut diagnostic = None;
    let mut notice = None;
    for root in roots {
        let current = scan_cached_jsonl_tree(
            root,
            &jsonl_cache_config(cache, "grok", window),
            &GrokJsonlAdapter,
            cancellation,
        );
        match current {
            Ok(current) => {
                found |= current.found;
                stats.merge(current.stats);
                if diagnostic.is_none() {
                    diagnostic = current.diagnostic;
                }
                if notice.is_none() {
                    notice = current.notice;
                }
                if !builder.merge_contribution(&current.contribution) {
                    return Err(SourceScanError::Io(io::Error::new(
                        io::ErrorKind::InvalidData,
                        "grok root contribution is incompatible with the collection window",
                    )));
                }
            }
            Err(SourceScanError::Runtime(error)) => return Err(error.into()),
            Err(SourceScanError::Io(_)) => {
                stats.io_errors = stats.io_errors.saturating_add(1);
            }
        }
    }
    Ok(SourceScan {
        found,
        contribution: builder.contribution(),
        requests: RequestRows::default(),
        stats,
        diagnostic,
        notice,
    })
}

struct PiJsonlAdapter;

fn pi_observation(window: &CollectionWindow, value: &Value) -> LineUsage {
    let kind = value.get("type").and_then(Value::as_str);
    if kind == Some("session") || kind != Some("message") {
        return LineUsage::Skip;
    }
    let message = value.get("message").unwrap_or(&Value::Null);
    if message.get("role").and_then(Value::as_str) != Some("assistant") {
        return LineUsage::Skip;
    }
    let usage = message.get("usage").unwrap_or(&Value::Null);
    if usage.is_null() {
        return LineUsage::Missing;
    }
    let Some(timestamp) = timestamp_number(message.get("timestamp")).or_else(|| {
        value
            .get("timestamp")
            .and_then(Value::as_str)
            .and_then(|value| window.epoch_from_iso(value).map(|value| value * 1000))
    }) else {
        return LineUsage::Skip;
    };
    LineUsage::Usage(JsonlObservation {
        dedupe_key: None,
        timestamp_millis: if timestamp < 10_000_000_000 {
            timestamp * 1000
        } else {
            timestamp
        },
        model: message
            .get("model")
            .and_then(Value::as_str)
            .map(str::to_owned),
        provider_id: None,
        input: number_u64(usage.get("input")),
        output: number_u64(usage.get("output")).saturating_add(number_u64(usage.get("reasoning"))),
        cache_read: number_u64(usage.get("cacheRead")),
        cache_creation: number_u64(usage.get("cacheWrite")),
        cache_creation_1h: 0,
        timing: None,
    })
}

impl JsonlCacheAdapter for PiJsonlAdapter {
    type Aggregator = ObservationAggregator;

    fn source_id(&self) -> &'static str {
        "pi"
    }

    fn parse_file(
        &self,
        path: &Path,
        modified: f64,
        start_offset: u64,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
        _previous: Option<&CachedFilePayload>,
    ) -> Result<CachedFilePayload, SourceScanError> {
        parse_cached_file(
            path,
            modified,
            start_offset,
            cancellation,
            stats,
            ASSISTANT_NEEDLES,
            project_from_parent(path),
            |_, _, value, stats| {
                let observation = pi_observation(window, &value);
                if matches!(observation, LineUsage::Usage(_)) {
                    stats.usage_records = stats.usage_records.saturating_add(1);
                }
                observation
            },
        )
    }

    fn aggregator(
        &self,
        window: &CollectionWindow,
        pricing: &collector_domain::PricingTable,
    ) -> Self::Aggregator {
        ObservationAggregator::new(window, pricing)
    }
}

pub fn scan_pi_cached<'a>(
    root: &Path,
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_cached_jsonl_tree(
        root,
        &jsonl_cache_config(cache, "pi", window),
        &PiJsonlAdapter,
        cancellation,
    )
}

#[cfg(test)]
mod provider_tests;
