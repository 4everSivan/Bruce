#![deny(unsafe_code)]

//! Bruce 工作区共享 SQLite 连接生命周期、WAL 并发启用与 RAII 迁移原语（C286）。
//!
//! 统一收敛三类 SQLite 访问边界：
//! - 自有可写台账（`collector-history`、`collector-request-log`）：私有目录 0700、
//!   `busy_timeout`、并发安全的 WAL 升级重试、锁内读版本 RAII 迁移与 sidecar 0600 权限；
//! - 只读查询与外部应用数据库（`collector-request-log` 只读路径、`collector-local`）：
//!   强制 `SQLITE_OPEN_READ_ONLY | SQLITE_OPEN_NO_MUTEX`、禁用 `SQLITE_OPEN_URI` 并设 `busy_timeout`；
//! - 测试内存库：统一 `open_in_memory` 与 `busy_timeout`。

use collector_secure_fs::{restrict_database_files, restrict_directory};
use rusqlite::{Connection, ErrorCode, OpenFlags, Transaction, TransactionBehavior};
use std::fmt;
use std::io;
use std::path::Path;
use std::time::{Duration, Instant};

/// Bruce 自有 SQLite 台账的默认 `busy_timeout` 与并发打开重试总预算（3 秒）。
pub const DEFAULT_BUSY_TIMEOUT: Duration = Duration::from_secs(3);

const INITIAL_RETRY_BACKOFF: Duration = Duration::from_millis(5);
const MAX_RETRY_BACKOFF: Duration = Duration::from_millis(50);

/// SQLite 连接打开阶段的结构化错误，无损区分目录 I/O 错误与 SQLite 引擎错误。
#[derive(Debug)]
pub enum SqliteError {
    Io(io::Error),
    Sqlite(rusqlite::Error),
}

impl fmt::Display for SqliteError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(error) => write!(formatter, "sqlite io error: {error}"),
            Self::Sqlite(error) => write!(formatter, "sqlite error: {error}"),
        }
    }
}

impl std::error::Error for SqliteError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Io(error) => Some(error),
            Self::Sqlite(error) => Some(error),
        }
    }
}

impl From<io::Error> for SqliteError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<rusqlite::Error> for SqliteError {
    fn from(error: rusqlite::Error) -> Self {
        Self::Sqlite(error)
    }
}

/// 打开（必要时创建）Bruce 自有的 WAL 模式 SQLite 台账。
///
/// 1. 创建非空父目录并尽力收紧至 Unix `0700`；
/// 2. 打开连接并配置 `busy_timeout`；
/// 3. 通过先查后升与有界退避重试启用 WAL 模式，消除并发首开非 WAL 库时
///    `PRAGMA journal_mode = WAL` 因 `SHARED -> EXCLUSIVE` 锁升级死锁跳过 `busy_timeout` 的问题；
/// 4. 收紧主库及 `-wal`/`-shm` 权限至 Unix `0600`。
pub fn open_owned_wal(path: &Path, busy_timeout: Duration) -> Result<Connection, SqliteError> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)?;
            // 权限收紧尽力而为：父目录可能已存在且不归当前用户所有，不得阻断台账可用性。
            restrict_directory(parent);
        }
    }
    let connection = Connection::open(path)?;
    connection.busy_timeout(busy_timeout)?;
    ensure_wal_mode(&connection, busy_timeout)?;
    restrict_database_files(path);
    Ok(connection)
}

/// 打开内存 SQLite 连接并配置 `busy_timeout`（供测试使用）。
pub fn open_in_memory(busy_timeout: Duration) -> rusqlite::Result<Connection> {
    let connection = Connection::open_in_memory()?;
    connection.busy_timeout(busy_timeout)?;
    Ok(connection)
}

/// 以严格只读模式打开既有 SQLite 文件并配置 `busy_timeout`。
///
/// 不附加 `SQLITE_OPEN_URI`（避免普通路径含 `?` / `#` 被解析为 URI 参数，C257），
/// 绝不创建文件、绝不切换 WAL 或修改外部数据库。
pub fn open_read_only(path: &Path, busy_timeout: Duration) -> rusqlite::Result<Connection> {
    let connection = Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;
    connection.busy_timeout(busy_timeout)?;
    Ok(connection)
}

/// 读取 SQLite 的 `PRAGMA user_version`。
pub fn schema_version(connection: &Connection) -> rusqlite::Result<i64> {
    connection.query_row("PRAGMA user_version", [], |row| row.get(0))
}

/// 写后重新收紧主库及 `-wal`/`-shm` 附属文件权限至 Unix `0600`（C257）；内存库静默跳过。
pub fn restrict_sidecar_files(connection: &Connection) {
    let Ok(path) = connection.query_row("PRAGMA database_list", [], |row| row.get::<_, String>(2))
    else {
        return;
    };
    if !path.is_empty() {
        restrict_database_files(Path::new(&path));
    }
}

/// 在单一 `BEGIN IMMEDIATE` RAII 事务内读取 `PRAGMA user_version` 并执行 schema 初始化或迁移。
///
/// - 获取 `BEGIN IMMEDIATE` 锁时对瞬时 `DatabaseBusy` / `DatabaseLocked` 在 `busy_timeout` 预算内退避重试；
/// - `PRAGMA user_version` 强制在写锁内读取，结构上杜绝并发迁移 TOCTOU；
/// - 迁移闭包返回 `(next_version, outcome)`；仅当版本变化时原子写回 `PRAGMA user_version`；
/// - 失败或 panic 时由 `Transaction` Drop 自动回滚；提交后收紧 sidecar 文件权限。
pub fn run_immediate_migration<T, E, F>(
    connection: &Connection,
    busy_timeout: Duration,
    migrate: F,
) -> Result<T, E>
where
    E: From<rusqlite::Error>,
    F: FnOnce(&Transaction<'_>, i64) -> Result<(i64, T), E>,
{
    let transaction = retry_on_busy(busy_timeout, || {
        Transaction::new_unchecked(connection, TransactionBehavior::Immediate)
    })?;
    let current_version: i64 =
        transaction.query_row("PRAGMA user_version", [], |row| row.get(0))?;
    let (next_version, outcome) = migrate(&transaction, current_version)?;
    if next_version != current_version {
        transaction.pragma_update(None, "user_version", next_version)?;
    }
    transaction.commit()?;
    restrict_sidecar_files(connection);
    Ok(outcome)
}

fn is_transient_busy(error: &rusqlite::Error) -> bool {
    matches!(
        error,
        rusqlite::Error::SqliteFailure(sqlite_err, _)
            if matches!(
                sqlite_err.code,
                ErrorCode::DatabaseBusy | ErrorCode::DatabaseLocked
            )
    )
}

fn retry_on_busy<T, F>(budget: Duration, mut op: F) -> rusqlite::Result<T>
where
    F: FnMut() -> rusqlite::Result<T>,
{
    let deadline = Instant::now() + budget;
    let mut backoff = INITIAL_RETRY_BACKOFF;
    loop {
        match op() {
            Ok(value) => return Ok(value),
            Err(error) if is_transient_busy(&error) => {
                let now = Instant::now();
                if now >= deadline {
                    return Err(error);
                }
                let remaining = deadline.saturating_duration_since(now);
                std::thread::sleep(backoff.min(remaining));
                backoff = backoff.saturating_mul(2).min(MAX_RETRY_BACKOFF);
            }
            Err(error) => return Err(error),
        }
    }
}

fn ensure_wal_mode(connection: &Connection, busy_timeout: Duration) -> rusqlite::Result<()> {
    let deadline = Instant::now() + busy_timeout;
    let mut backoff = INITIAL_RETRY_BACKOFF;
    loop {
        // 1. 快路径：先只读检查 journal_mode；已是 WAL 时直接跳过写升级。
        match connection.query_row("PRAGMA journal_mode", [], |row| row.get::<_, String>(0)) {
            Ok(mode) if mode.eq_ignore_ascii_case("wal") => return Ok(()),
            Ok(_) => {}
            Err(error) if is_transient_busy(&error) => {
                if !sleep_before_retry(deadline, &mut backoff) {
                    return Err(error);
                }
                continue;
            }
            Err(error) => return Err(error),
        }

        // 2. 非 WAL 库切换为 WAL。并发连接同时执行该语句时，SQLite 在 SHARED -> EXCLUSIVE
        //    锁升级死锁时会跳过 busy_timeout 立即返回 SQLITE_BUSY 并释放 SHARED 锁；
        //    退避重试让胜出连接完成页头改写后，下轮即可通过快路径或无冲突切换成功。
        match connection.query_row("PRAGMA journal_mode = WAL", [], |row| {
            row.get::<_, String>(0)
        }) {
            Ok(mode) if mode.eq_ignore_ascii_case("wal") => return Ok(()),
            Ok(_) => {
                if !sleep_before_retry(deadline, &mut backoff) {
                    return Ok(());
                }
            }
            Err(error) if is_transient_busy(&error) => {
                if !sleep_before_retry(deadline, &mut backoff) {
                    return Err(error);
                }
            }
            Err(error) => return Err(error),
        }
    }
}

fn sleep_before_retry(deadline: Instant, backoff: &mut Duration) -> bool {
    let now = Instant::now();
    if now >= deadline {
        return false;
    }
    let remaining = deadline.saturating_duration_since(now);
    std::thread::sleep((*backoff).min(remaining));
    *backoff = backoff.saturating_mul(2).min(MAX_RETRY_BACKOFF);
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::{Arc, Barrier};

    fn unique_temp_dir(label: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "bruce-sqlite-{label}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// 回归压测 (C286)：8 个线程经 Barrier 同步并发打开默认 DELETE 模式的旧库并执行非幂等
    /// `ALTER TABLE` 迁移，不得因 `PRAGMA journal_mode = WAL` 锁升级死锁报 `SQLITE_BUSY`，
    /// 且有且仅有 1 个线程真正执行迁移。
    #[test]
    fn concurrent_wal_upgrade_and_migration_never_busy_or_duplicate() {
        let dir = unique_temp_dir("concurrent-wal");
        let path = dir.join("legacy.sqlite");
        {
            let seed = Connection::open(&path).unwrap();
            seed.execute_batch(
                "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
                 PRAGMA user_version = 1;
                 INSERT INTO items (id, name) VALUES (1, 'seed');",
            )
            .unwrap();
        }

        let threads = 8;
        let barrier = Arc::new(Barrier::new(threads));
        let migrated_count = Arc::new(AtomicUsize::new(0));
        let mut handles = Vec::with_capacity(threads);

        for _ in 0..threads {
            let db_path = path.clone();
            let gate = Arc::clone(&barrier);
            let counter = Arc::clone(&migrated_count);
            handles.push(std::thread::spawn(move || {
                gate.wait();
                let conn = open_owned_wal(&db_path, DEFAULT_BUSY_TIMEOUT).unwrap();
                let did_migrate = run_immediate_migration::<bool, rusqlite::Error, _>(
                    &conn,
                    DEFAULT_BUSY_TIMEOUT,
                    |tx, version| match version {
                        1 => {
                            tx.execute_batch("ALTER TABLE items ADD COLUMN tag TEXT")?;
                            Ok((2, true))
                        }
                        2 => Ok((2, false)),
                        other => panic!("unexpected schema version: {other}"),
                    },
                )
                .unwrap();
                if did_migrate {
                    counter.fetch_add(1, Ordering::SeqCst);
                }
                assert_eq!(schema_version(&conn).unwrap(), 2);
                let mode: String = conn
                    .query_row("PRAGMA journal_mode", [], |row| row.get(0))
                    .unwrap();
                assert!(mode.eq_ignore_ascii_case("wal"));
            }));
        }

        for handle in handles {
            handle.join().unwrap();
        }
        assert_eq!(migrated_count.load(Ordering::SeqCst), 1);
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn migration_error_rolls_back_atomically() {
        let conn = open_in_memory(DEFAULT_BUSY_TIMEOUT).unwrap();
        conn.execute_batch(
            "CREATE TABLE t (id INTEGER PRIMARY KEY);
             PRAGMA user_version = 1;",
        )
        .unwrap();

        let err: Result<(), SqliteError> =
            run_immediate_migration(&conn, DEFAULT_BUSY_TIMEOUT, |tx, version| {
                assert_eq!(version, 1);
                tx.execute_batch("ALTER TABLE t ADD COLUMN extra TEXT")?;
                Err(SqliteError::Io(io::Error::other("simulated failure")))
            });
        assert!(err.is_err());
        assert_eq!(schema_version(&conn).unwrap(), 1);
        // 回滚后 extra 列不得残留。
        assert!(conn.prepare("SELECT extra FROM t").is_err());
    }

    #[test]
    fn open_read_only_rejects_writes_and_handles_special_paths() {
        let dir = unique_temp_dir("ro");
        #[cfg(unix)]
        let path = dir.join("query?mode=rwc#frag.sqlite");
        #[cfg(not(unix))]
        let path = dir.join("readonly.sqlite");

        {
            let conn = open_owned_wal(&path, DEFAULT_BUSY_TIMEOUT).unwrap();
            conn.execute_batch("CREATE TABLE ro_check (id INTEGER PRIMARY KEY);")
                .unwrap();
        }

        let ro = open_read_only(&path, Duration::from_millis(250)).unwrap();
        assert!(ro
            .execute("INSERT INTO ro_check (id) VALUES (1)", [])
            .is_err());
        drop(ro);
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn open_owned_wal_retries_while_exclusive_lock_releases_and_respects_budget() {
        let dir = unique_temp_dir("wal-budget");
        let path = dir.join("contended.sqlite");
        {
            let seed = Connection::open(&path).unwrap();
            seed.execute_batch("CREATE TABLE k (id INTEGER PRIMARY KEY);")
                .unwrap();
        }

        // 1. 短暂写锁（80ms）在 2s 预算内应退避等待并成功升级到 WAL。
        let holder_path = path.clone();
        let locked = Arc::new(Barrier::new(2));
        let locked_bg = Arc::clone(&locked);
        let holder = std::thread::spawn(move || {
            let conn = Connection::open(&holder_path).unwrap();
            conn.execute_batch("BEGIN EXCLUSIVE").unwrap();
            locked_bg.wait();
            std::thread::sleep(Duration::from_millis(80));
            conn.execute_batch("COMMIT").unwrap();
        });
        locked.wait();
        let opened = open_owned_wal(&path, Duration::from_secs(2)).unwrap();
        let mode: String = opened
            .query_row("PRAGMA journal_mode", [], |row| row.get(0))
            .unwrap();
        assert!(mode.eq_ignore_ascii_case("wal"));
        holder.join().unwrap();
        drop(opened);

        // 2. 持久独占锁超过短预算（120ms）时应在预算边界返回 SQLITE_BUSY，不得无限阻塞。
        let path2 = dir.join("timeout.sqlite");
        {
            let seed = Connection::open(&path2).unwrap();
            seed.execute_batch("CREATE TABLE k (id INTEGER PRIMARY KEY);")
                .unwrap();
        }
        let blocker = Connection::open(&path2).unwrap();
        blocker.execute_batch("BEGIN EXCLUSIVE").unwrap();
        let started = Instant::now();
        let result = open_owned_wal(&path2, Duration::from_millis(120));
        let elapsed = started.elapsed();
        assert!(result.is_err());
        assert!(
            elapsed < Duration::from_secs(2),
            "超时重试不得显著超出预算: {elapsed:?}"
        );
        blocker.execute_batch("ROLLBACK").unwrap();
        drop(blocker);
        std::fs::remove_dir_all(&dir).ok();
    }
}
