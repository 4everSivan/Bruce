//! 本机采集的统一派生存储 (C317)。
//!
//! 一个 SQLite 库取代此前六种 JSON 缓存格式, 只有两张表:
//! - `file`: 每个来源文件 (会话 / 数据库) 一行 —— `identity` 是解析口径, `stamp` 是文件身份与
//!   续读位置, `payload` 是与窗口无关的观测值。索引列与载荷分列, 判断「有没有变化」不读载荷。
//! - `snapshot`: 每个来源一行 —— 上一轮的聚合结果与它所依据的全部输入摘要。
//!
//! 库内全部可再生: 打不开、损坏或写入失败都只影响速度, 本轮改为重新解析。历史台账与
//! 请求日志不在这里。写入走 WAL 事务, 进程在任意时刻中断, 下一轮读到的都是完整的旧行或新行。

use crate::cache_util::CacheLoad;
use crate::sources::{SourceScan, SourceScanError};
use crate::ScanStats;
use collector_domain::{CollectionWindow, PricingTable, RequestRows, UsageContribution};
use collector_runtime::CancellationToken;
use rusqlite::{params, Connection, ErrorCode, OptionalExtension, TransactionBehavior};
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const SCAN_STORE_FILE: &str = "scan-store-v1.sqlite";
const SCAN_STORE_SCHEMA: i64 = 1;
/// 来源聚合结果的格式版本; 聚合规则变化时由各来源的 `identity` 一并失效。
const SNAPSHOT_SCHEMA: u32 = 1;
/// 待写内容累积到此大小即提交一批: 首扫中途超时, 已解析的文件不必从头再来。
const FLUSH_BYTES: usize = 1024 * 1024;

/// 同进程内的来源并行打开同一个库; 建库与损坏重建须互斥。
static OPEN_GUARD: Mutex<()> = Mutex::new(());

/// 调用方需要哪些请求行 (C317)。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum RequestDemand<'a> {
    /// 全部行: 首次写入、价卡变化或定期校准。
    #[default]
    All,
    /// 不使用请求行的来源。
    Skip,
    /// 已保存到该版本, 只需之后的变化。
    Since(&'a str),
}

static DEFAULT_PRICING: OnceLock<PricingTable> = OnceLock::new();

pub(crate) fn default_pricing() -> &'static PricingTable {
    DEFAULT_PRICING.get_or_init(PricingTable::default)
}

/// 来源扫描所用的存储位置、请求行需求与活动价卡。
#[derive(Debug, Clone, Copy)]
pub struct ScanCache<'a> {
    pub root: &'a Path,
    pub requests: RequestDemand<'a>,
    pub pricing: &'a PricingTable,
}

#[cfg(test)]
impl<'a> ScanCache<'a> {
    pub fn with_pricing(mut self, pricing: &'a PricingTable) -> Self {
        self.pricing = pricing;
        self
    }
}

#[cfg(test)]
impl<'a> From<&'a Path> for ScanCache<'a> {
    fn from(root: &'a Path) -> Self {
        Self {
            root,
            requests: RequestDemand::All,
            pricing: default_pricing(),
        }
    }
}

#[cfg(test)]
impl<'a> From<&'a PathBuf> for ScanCache<'a> {
    fn from(root: &'a PathBuf) -> Self {
        root.as_path().into()
    }
}

pub(crate) struct StoredFile {
    pub(crate) identity: String,
    pub(crate) stamp: Vec<u8>,
    pub(crate) written_at: i64,
}

enum Change {
    Put {
        scope: String,
        key: String,
        identity: String,
        stamp: Vec<u8>,
        payload: Vec<u8>,
    },
    Remove {
        scope: String,
        key: String,
    },
    Snapshot {
        scope: String,
        identity: String,
        payload: Vec<u8>,
    },
}

pub(crate) struct ScanStore {
    path: PathBuf,
    connection: Option<Connection>,
    pending: Vec<Change>,
    pending_bytes: usize,
    damaged: bool,
}

fn is_damage(error: &rusqlite::Error) -> bool {
    matches!(
        error.sqlite_error_code(),
        Some(ErrorCode::NotADatabase | ErrorCode::DatabaseCorrupt)
    )
}

fn connect(path: &Path) -> Result<Connection, rusqlite::Error> {
    let connection = collector_sqlite::open_owned_wal(path, collector_sqlite::DEFAULT_BUSY_TIMEOUT)
        .map_err(|error| match error {
            collector_sqlite::SqliteError::Sqlite(error) => error,
            collector_sqlite::SqliteError::Io(_) => rusqlite::Error::InvalidPath(path.into()),
        })?;
    // 可再生数据不为每次提交付出落盘等待 (C175); WAL 的校验和保证掉电后不会读到半截事务。
    connection.pragma_update(None, "synchronous", "NORMAL")?;
    if collector_sqlite::schema_version(&connection)? != SCAN_STORE_SCHEMA {
        collector_sqlite::run_immediate_migration::<_, rusqlite::Error, _>(
            &connection,
            collector_sqlite::DEFAULT_BUSY_TIMEOUT,
            |transaction, version| {
                if version != SCAN_STORE_SCHEMA {
                    transaction.execute_batch(
                        "DROP TABLE IF EXISTS file;
                         DROP TABLE IF EXISTS snapshot;
                         CREATE TABLE file (
                             scope TEXT NOT NULL,
                             key TEXT NOT NULL,
                             identity TEXT NOT NULL,
                             stamp BLOB NOT NULL,
                             written_at INTEGER NOT NULL,
                             payload BLOB NOT NULL,
                             PRIMARY KEY (scope, key)
                         );
                         CREATE TABLE snapshot (
                             scope TEXT PRIMARY KEY,
                             identity TEXT NOT NULL,
                             payload BLOB NOT NULL
                         );",
                    )?;
                }
                Ok((SCAN_STORE_SCHEMA, ()))
            },
        )?;
    }
    Ok(connection)
}

fn remove_database(path: &Path) {
    for suffix in ["", "-wal", "-shm"] {
        let mut name = path.as_os_str().to_owned();
        name.push(suffix);
        let _ = fs::remove_file(PathBuf::from(name));
    }
}

impl ScanStore {
    pub(crate) fn store_path(cache_root: &Path) -> PathBuf {
        cache_root.join(SCAN_STORE_FILE)
    }

    /// 打开存储。损坏时删除重建并计一次 `cache_corruptions`; 其余失败按无缓存继续。
    pub(crate) fn open(cache_root: &Path, stats: &mut ScanStats) -> Self {
        let path = Self::store_path(cache_root);
        let _guard = OPEN_GUARD.lock().unwrap_or_else(|error| error.into_inner());
        let connection = connect(&path).or_else(|error| {
            if !is_damage(&error) {
                return Err(error);
            }
            stats.cache_corruptions = stats.cache_corruptions.saturating_add(1);
            remove_database(&path);
            connect(&path)
        });
        Self {
            path,
            connection: connection.ok(),
            pending: Vec::new(),
            pending_bytes: 0,
            damaged: false,
        }
    }

    fn read<T>(&mut self, run: impl FnOnce(&Connection) -> rusqlite::Result<T>) -> Option<T> {
        match run(self.connection.as_ref()?) {
            Ok(value) => Some(value),
            Err(error) => {
                self.damaged |= is_damage(&error);
                None
            }
        }
    }

    /// 一个来源的全部文件索引, 不含载荷。
    pub(crate) fn index(&mut self, scope: &str) -> HashMap<String, StoredFile> {
        self.read(|connection| {
            let mut statement = connection
                .prepare("SELECT key, identity, stamp, written_at FROM file WHERE scope = ?1")?;
            let rows = statement.query_map([scope], |row| {
                Ok((
                    row.get(0)?,
                    StoredFile {
                        identity: row.get(1)?,
                        stamp: row.get(2)?,
                        written_at: row.get(3)?,
                    },
                ))
            })?;
            rows.collect()
        })
        .unwrap_or_default()
    }

    pub(crate) fn payload(&mut self, scope: &str, key: &str) -> Option<Vec<u8>> {
        self.read(|connection| {
            connection
                .prepare_cached("SELECT payload FROM file WHERE scope = ?1 AND key = ?2")?
                .query_row([scope, key], |row| row.get(0))
                .optional()
        })
        .flatten()
    }

    /// 按需读取的单个条目 (身份、文件标识与载荷)。
    pub(crate) fn file(&mut self, scope: &str, key: &str) -> Option<(StoredFile, Vec<u8>)> {
        self.read(|connection| {
            connection
                .prepare_cached(
                    "SELECT identity, stamp, written_at, payload FROM file
                     WHERE scope = ?1 AND key = ?2",
                )?
                .query_row([scope, key], |row| {
                    let stored = StoredFile {
                        identity: row.get(0)?,
                        stamp: row.get(1)?,
                        written_at: row.get(2)?,
                    };
                    Ok((stored, row.get(3)?))
                })
                .optional()
        })
        .flatten()
    }

    /// 单行 JSON 条目 (SQLite 来源): 身份判断在条目内部, 与多文件来源的索引路径分开。
    pub(crate) fn load_json<T: DeserializeOwned>(
        &mut self,
        scope: &str,
        key: &str,
    ) -> CacheLoad<T> {
        match self.payload(scope, key) {
            None if self.damaged => CacheLoad::Corrupt,
            None => CacheLoad::Missing,
            Some(payload) => serde_json::from_slice(&payload).map_or(CacheLoad::Corrupt, |value| {
                CacheLoad::Entry(Box::new(value))
            }),
        }
    }

    pub(crate) fn save_json<T: Serialize>(
        &mut self,
        scope: &str,
        key: &str,
        value: &T,
        cancellation: &CancellationToken,
    ) -> Result<(), SourceScanError> {
        let payload = serde_json::to_vec(value).map_err(std::io::Error::other)?;
        self.put(scope, key, "", Vec::new(), payload);
        self.flush(cancellation)
    }

    pub(crate) fn put(
        &mut self,
        scope: &str,
        key: &str,
        identity: &str,
        stamp: Vec<u8>,
        payload: Vec<u8>,
    ) {
        self.pending_bytes += payload.len();
        self.pending.push(Change::Put {
            scope: scope.to_owned(),
            key: key.to_owned(),
            identity: identity.to_owned(),
            stamp,
            payload,
        });
    }

    pub(crate) fn remove(&mut self, scope: &str, key: &str) {
        self.pending.push(Change::Remove {
            scope: scope.to_owned(),
            key: key.to_owned(),
        });
    }

    pub(crate) fn flush_if_large(
        &mut self,
        cancellation: &CancellationToken,
    ) -> Result<(), SourceScanError> {
        if self.pending_bytes < FLUSH_BYTES {
            return Ok(());
        }
        self.flush(cancellation)
    }

    /// 以一个事务提交全部待写内容。取消 / 超时后不再写入 (与此前的缓存写盘一致)。
    pub(crate) fn flush(
        &mut self,
        cancellation: &CancellationToken,
    ) -> Result<(), SourceScanError> {
        cancellation.check()?;
        let pending = std::mem::take(&mut self.pending);
        self.pending_bytes = 0;
        if pending.is_empty() {
            return Ok(());
        }
        let Some(connection) = self.connection.as_mut() else {
            return Err(std::io::Error::other("scan store is unavailable").into());
        };
        apply(connection, &pending).map_err(|error| {
            self.damaged |= is_damage(&error);
            std::io::Error::other(error).into()
        })
    }

    /// 扫描收尾: 提交剩余内容。缓存写不进去只影响下一轮速度, 计入 `io_errors`。
    pub(crate) fn finish(
        &mut self,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
    ) -> Result<(), SourceScanError> {
        match self.flush(cancellation) {
            Err(SourceScanError::Io(_)) => stats.io_errors = stats.io_errors.saturating_add(1),
            result => result?,
        }
        if self.damaged {
            stats.cache_corruptions = stats.cache_corruptions.saturating_add(1);
        }
        Ok(())
    }

    /// 输入与上一轮完全相同时直接取回聚合结果, 不读任何文件载荷。
    pub(crate) fn reuse_snapshot(
        &mut self,
        key: &SnapshotKey,
        demand: RequestDemand<'_>,
        stats: &ScanStats,
        files: u64,
    ) -> Option<SourceScan> {
        match demand {
            RequestDemand::All => return None,
            RequestDemand::Since(revision) if revision != key.identity => return None,
            RequestDemand::Since(_) | RequestDemand::Skip => {}
        }
        let payload: Vec<u8> = self
            .read(|connection| {
                connection
                    .query_row(
                        "SELECT payload FROM snapshot WHERE scope = ?1 AND identity = ?2",
                        [&key.scope, &key.identity],
                        |row| row.get(0),
                    )
                    .optional()
            })
            .flatten()?;
        let snapshot: Snapshot = serde_json::from_slice(&payload).ok()?;
        let mut stats = stats.clone();
        stats.cache_hits = stats.cache_hits.saturating_add(files);
        stats.duplicate_session_groups = snapshot.duplicate_session_groups;
        stats.conflict_session_groups = snapshot.conflict_session_groups;
        stats.malformed_lines = stats
            .malformed_lines
            .saturating_add(snapshot.malformed_lines);
        stats.truncated_lines = stats
            .truncated_lines
            .saturating_add(snapshot.truncated_lines);
        Some(SourceScan {
            found: snapshot.found,
            contribution: snapshot.contribution,
            requests: RequestRows {
                rows: Vec::new(),
                truncated: snapshot.truncated_requests,
                revision: Some(key.identity.clone()),
                base: Some(key.identity.clone()),
            },
            stats,
            diagnostic: snapshot.diagnostic,
            notice: snapshot.notice,
        })
    }

    /// 保存本轮结果并给请求行标上版本。只有输入在本轮内没有变化、也没有读取失败时才可调用:
    /// 否则同样的输入下一轮会得到不同结果。
    pub(crate) fn save_snapshot(&mut self, key: &SnapshotKey, scan: &mut SourceScan) {
        scan.requests.revision = Some(key.identity.clone());
        let snapshot = Snapshot {
            found: scan.found,
            contribution: scan.contribution.clone(),
            truncated_requests: scan.requests.truncated,
            diagnostic: scan.diagnostic.clone(),
            notice: scan.notice.clone(),
            duplicate_session_groups: scan.stats.duplicate_session_groups,
            conflict_session_groups: scan.stats.conflict_session_groups,
            malformed_lines: scan.stats.malformed_lines,
            truncated_lines: scan.stats.truncated_lines,
        };
        if let Ok(payload) = serde_json::to_vec(&snapshot) {
            self.pending.push(Change::Snapshot {
                scope: key.scope.clone(),
                identity: key.identity.clone(),
                payload,
            });
        }
    }

    /// 测试用: (scope, key, identity, payload), 按 scope 与 key 排序。
    #[cfg(test)]
    pub(crate) fn rows_for_tests(cache_root: &Path) -> Vec<(String, String, String, Vec<u8>)> {
        let store = Self::open(cache_root, &mut ScanStats::default());
        let connection = store.connection.as_ref().unwrap();
        let mut statement = connection
            .prepare("SELECT scope, key, identity, payload FROM file ORDER BY scope, key")
            .unwrap();
        let rows = statement
            .query_map([], |row| {
                Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?))
            })
            .unwrap();
        rows.map(Result::unwrap).collect()
    }

    /// 测试用: 改写已保存的内容 (`?1` 为 `value`), 返回受影响行数。
    #[cfg(test)]
    pub(crate) fn execute_for_tests(cache_root: &Path, sql: &str, value: &[u8]) -> usize {
        let store = Self::open(cache_root, &mut ScanStats::default());
        let connection = store.connection.as_ref().unwrap();
        connection.execute(sql, params![value]).unwrap()
    }

    #[cfg(test)]
    pub(crate) fn path_for_tests(cache_root: &Path) -> PathBuf {
        cache_root.join(SCAN_STORE_FILE)
    }
}

/// 读到损坏页时, 用完即删: 下一轮从空库重建, 不会每轮都撞上同一处损坏。
impl Drop for ScanStore {
    fn drop(&mut self) {
        if self.damaged {
            self.connection = None;
            let _guard = OPEN_GUARD.lock().unwrap_or_else(|error| error.into_inner());
            remove_database(&self.path);
        }
    }
}

fn apply(connection: &mut Connection, changes: &[Change]) -> rusqlite::Result<()> {
    let written_at = now_millis();
    let transaction = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
    for change in changes {
        match change {
            Change::Put {
                scope,
                key,
                identity,
                stamp,
                payload,
            } => transaction
                .prepare_cached(
                    "INSERT INTO file (scope, key, identity, stamp, written_at, payload)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                     ON CONFLICT (scope, key) DO UPDATE SET
                         identity = excluded.identity, stamp = excluded.stamp,
                         written_at = excluded.written_at, payload = excluded.payload",
                )?
                .execute(params![scope, key, identity, stamp, written_at, payload])?,
            Change::Remove { scope, key } => transaction
                .prepare_cached("DELETE FROM file WHERE scope = ?1 AND key = ?2")?
                .execute([scope, key])?,
            Change::Snapshot {
                scope,
                identity,
                payload,
            } => transaction
                .prepare_cached(
                    "INSERT INTO snapshot (scope, identity, payload) VALUES (?1, ?2, ?3)
                     ON CONFLICT (scope) DO UPDATE SET
                         identity = excluded.identity, payload = excluded.payload",
                )?
                .execute(params![scope, identity, payload])?,
        };
    }
    transaction.commit()
}

pub(crate) fn now_millis() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or(Duration::ZERO)
        .as_millis() as i64
}

/// 一个来源的聚合结果; 用量明细用领域类型原样保存, 不经有损的紧凑形状。
#[derive(Serialize, Deserialize)]
struct Snapshot {
    found: bool,
    contribution: UsageContribution,
    truncated_requests: usize,
    diagnostic: Option<String>,
    notice: Option<String>,
    duplicate_session_groups: u64,
    conflict_session_groups: u64,
    #[serde(default)]
    malformed_lines: u64,
    #[serde(default)]
    truncated_lines: u64,
}

pub(crate) struct SnapshotKey {
    scope: String,
    identity: String,
}

impl SnapshotKey {
    pub(crate) fn into_identity(self) -> String {
        self.identity
    }
}

/// 逐项累积一次扫描依据的全部输入: 解析口径、窗口, 以及按遍历顺序的每个文件身份。
/// 顺序也进摘要 —— 模型与项目的首见顺序取决于它。
pub(crate) struct SnapshotInputs {
    scope: String,
    hasher: Sha256,
}

impl SnapshotInputs {
    pub(crate) fn new(
        scope: &str,
        parser: &str,
        window: &CollectionWindow,
        tier_fingerprint: u64,
    ) -> Self {
        let mut inputs = Self {
            scope: scope.to_owned(),
            hasher: Sha256::new(),
        };
        inputs.number(u64::from(SNAPSHOT_SCHEMA));
        inputs.number(u64::from(crate::AGGREGATION_VERSION));
        inputs.number(tier_fingerprint);
        inputs.text(parser);
        inputs.text(&window.timezone_name);
        inputs.text(&window.today);
        inputs.number(u64::from(window.days));
        inputs
    }

    pub(crate) fn text(&mut self, value: &str) {
        self.number(value.len() as u64);
        self.hasher.update(value.as_bytes());
    }

    pub(crate) fn number(&mut self, value: u64) {
        self.hasher.update(value.to_le_bytes());
    }

    pub(crate) fn path(&mut self, path: &Path) {
        self.text(&path.to_string_lossy());
    }

    pub(crate) fn finish(self) -> SnapshotKey {
        SnapshotKey {
            scope: self.scope,
            identity: format!("{:x}", self.hasher.finalize()),
        }
    }
}

/// 删除 C317 之前六种格式的缓存文件, 返回删除数。只认本项目用过的确切命名。
pub fn remove_legacy_scan_caches(cache_root: &Path) -> u64 {
    let is_digest = |value: &str| value.len() == 64 && value.bytes().all(|b| b.is_ascii_hexdigit());
    let is_legacy = |name: &str| {
        let Some(stem) = name.strip_suffix(".json") else {
            return false;
        };
        matches!(stem, "codex-tree-v1" | "codex-files-v1" | "dsh-sessions-v1")
            || is_digest(stem)
            || [
                "manifest-jsonl-",
                "manifest-",
                "jsonl-",
                "sqlite-",
                "codex-files-v1-",
                "dsh-sessions-v1-",
                "zcode-requests-",
            ]
            .iter()
            .any(|prefix| stem.strip_prefix(prefix).is_some_and(is_digest))
    };
    let mut removed = 0;
    let mut sweep = |directory: &Path, accept: &dyn Fn(&str) -> bool| {
        for entry in fs::read_dir(directory).into_iter().flatten().flatten() {
            let accepted = entry.file_name().to_str().is_some_and(accept)
                && entry.file_type().is_ok_and(|kind| kind.is_file());
            if accepted && fs::remove_file(entry.path()).is_ok() {
                removed += 1;
            }
        }
    };
    sweep(cache_root, &is_legacy);
    let antigravity = cache_root.join("antigravity");
    sweep(&antigravity, &|name| {
        name.strip_suffix(".json")
            .is_some_and(|stem| is_digest(stem.strip_prefix("timing-").unwrap_or(stem)))
    });
    // 目录里还有别的东西时保留。
    let _ = fs::remove_dir(antigravity);
    removed
}
