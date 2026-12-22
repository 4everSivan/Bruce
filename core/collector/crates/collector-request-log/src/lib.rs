#![deny(unsafe_code)]

//! Request-granularity usage ledger.
//!
//! Stores only derived counters and identifiers: no prompts, responses, file
//! paths, session ids or credentials. The database is independent from the
//! non-regenerable usage-history ledger and can be rebuilt from session caches.

use collector_domain::TimingSource;
use rusqlite::{params, params_from_iter, types::Value, Connection};
use serde::{Deserialize, Serialize};
use std::fmt;
use std::io;
use std::path::Path;
use std::time::Duration;

const SCHEMA_VERSION: i64 = 2;
const LEGACY_SCHEMA_VERSION: i64 = 1;
const BUSY_TIMEOUT: Duration = Duration::from_secs(3);

const SCHEMA_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS request_log (
    agent_id            TEXT NOT NULL,
    request_key         TEXT NOT NULL,
    occurred_at         INTEGER NOT NULL,
    model               TEXT,
    raw_model           TEXT,
    project             TEXT,
    input               INTEGER NOT NULL DEFAULT 0,
    output              INTEGER NOT NULL DEFAULT 0,
    cache_read          INTEGER NOT NULL DEFAULT 0,
    cache_creation      INTEGER NOT NULL DEFAULT 0,
    cache_creation_1h   INTEGER NOT NULL DEFAULT 0,
    cost_usd            REAL,
    pricing_model       TEXT,
    status_code         INTEGER NOT NULL DEFAULT 200,
    fidelity            TEXT NOT NULL DEFAULT 'exact',
    latency_ms          INTEGER,
    first_token_ms      INTEGER,
    timing_source       TEXT,
    PRIMARY KEY (agent_id, request_key)
);
CREATE INDEX IF NOT EXISTS idx_request_log_time ON request_log(occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_request_log_agent_time ON request_log(agent_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_request_log_model_time ON request_log(model, occurred_at DESC);
CREATE INDEX IF NOT EXISTS idx_request_log_status_time ON request_log(status_code, occurred_at DESC);
"#;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RequestLogEntry {
    pub agent_id: String,
    pub request_key: String,
    pub occurred_at: i64,
    pub model: Option<String>,
    pub raw_model: Option<String>,
    pub project: Option<String>,
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_creation: u64,
    pub cache_creation_1h: u64,
    pub cost_usd: Option<f64>,
    pub pricing_model: Option<String>,
    pub status_code: u16,
    pub fidelity: String,
    pub latency_ms: Option<i64>,
    pub first_token_ms: Option<i64>,
    /// `native` / `estimated`; `None` for no timing or legacy v1 rows.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub timing_source: Option<TimingSource>,
}

impl RequestLogEntry {
    pub fn exact(
        agent_id: impl Into<String>,
        request_key: impl Into<String>,
        occurred_at: i64,
    ) -> Self {
        Self {
            agent_id: agent_id.into(),
            request_key: request_key.into(),
            occurred_at,
            model: None,
            raw_model: None,
            project: None,
            input: 0,
            output: 0,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
            cost_usd: None,
            pricing_model: None,
            status_code: 200,
            fidelity: "exact".to_owned(),
            latency_ms: None,
            first_token_ms: None,
            timing_source: None,
        }
    }
}

/// Row counts from one [`RequestLogStore::merge`] (design/14 §3.5.6).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct MergeOutcome {
    /// Rows inserted or actually updated; unchanged replays are not counted.
    pub written: usize,
    /// Rows older than the cutoff that were deleted.
    pub pruned: usize,
}

#[derive(Debug, Clone, Default)]
pub struct RequestLogFilter {
    pub start: i64,
    pub end: i64,
    pub agent_ids: Vec<String>,
    pub model: Option<String>,
    pub status: Option<u16>,
    pub page: u32,
    pub page_size: u32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct RequestLogPage {
    pub total: u64,
    /// Sum of the four normalized token buckets over the filtered set.
    pub tokens: u64,
    /// Sum of priced rows over the filtered set; unpriced rows contribute 0.
    pub cost_usd: f64,
    pub avg_tokens: u64,
    /// Distinct models present in the filtered set, for the UI model menu.
    pub models: Vec<String>,
    pub entries: Vec<RequestLogEntry>,
}

#[derive(Debug)]
pub enum RequestLogError {
    Sqlite(rusqlite::Error),
    Io(io::Error),
    UnsupportedSchema(i64),
}

impl fmt::Display for RequestLogError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Sqlite(error) => write!(formatter, "request log sqlite error: {error}"),
            Self::Io(error) => write!(formatter, "request log io error: {error}"),
            Self::UnsupportedSchema(version) => {
                write!(
                    formatter,
                    "unsupported request log schema version: {version}"
                )
            }
        }
    }
}

impl std::error::Error for RequestLogError {}

impl From<rusqlite::Error> for RequestLogError {
    fn from(error: rusqlite::Error) -> Self {
        Self::Sqlite(error)
    }
}

impl From<io::Error> for RequestLogError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

pub struct RequestLogStore {
    connection: Connection,
    schema_version: i64,
    migrated_from_v1: bool,
}

impl RequestLogStore {
    pub fn open(path: &Path) -> Result<Self, RequestLogError> {
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
                restrict_directory(parent);
            }
        }
        let connection = Connection::open(path)?;
        connection.busy_timeout(BUSY_TIMEOUT)?;
        connection.pragma_update(None, "journal_mode", "WAL")?;
        restrict_database_files(path);
        let (schema_version, migrated_from_v1) = ensure_schema(&connection)?;
        let store = Self {
            connection,
            schema_version,
            migrated_from_v1,
        };
        restrict_database_files(path);
        Ok(store)
    }

    /// Read-only open for the Bridge query path: never creates the database,
    /// never changes WAL state, and rejects unknown schemas. v1 is supported
    /// for reads with `timing_source` projected as NULL.
    pub fn open_read_only(path: &Path) -> Result<Self, RequestLogError> {
        let connection = Connection::open_with_flags(
            path,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        connection.busy_timeout(BUSY_TIMEOUT)?;
        let version = schema_version(&connection)?;
        if version != SCHEMA_VERSION && version != LEGACY_SCHEMA_VERSION {
            return Err(RequestLogError::UnsupportedSchema(version));
        }
        Ok(Self {
            connection,
            schema_version: version,
            migrated_from_v1: false,
        })
    }

    pub fn open_in_memory() -> Result<Self, RequestLogError> {
        let connection = Connection::open_in_memory()?;
        connection.busy_timeout(BUSY_TIMEOUT)?;
        let (schema_version, migrated_from_v1) = ensure_schema(&connection)?;
        Ok(Self {
            connection,
            schema_version,
            migrated_from_v1,
        })
    }

    pub fn migrated_from_v1(&self) -> bool {
        self.migrated_from_v1
    }

    /// Merge one scan's entries, then prune detail older than `cutoff`.
    ///
    /// Token counters never shrink; a rewritten response can only grow. Cost and
    /// `pricing_model` follow the current price table whenever the replayed row
    /// covers the stored tokens (C249), so request-log totals stay consistent
    /// with the aggregate artifact, which prices its buckets on every run; a
    /// partial replay can only fill a missing cost. The `WHERE` guard mirrors
    /// the `SET` list so a replayed, unchanged row is not rewritten: every
    /// refresh replays the whole 30-day window.
    pub fn merge(
        &mut self,
        entries: &[RequestLogEntry],
        cutoff: i64,
    ) -> Result<MergeOutcome, RequestLogError> {
        // C257: WAL 下 DEFERRED 事务的读升级写会绕过 busy_timeout 直接 SQLITE_BUSY。
        let transaction = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        let mut written = 0;
        {
            let mut statement = transaction.prepare_cached(&merge_sql())?;
            for entry in entries {
                written += statement.execute(params![
                    entry.agent_id,
                    entry.request_key,
                    entry.occurred_at,
                    entry.model,
                    entry.raw_model,
                    entry.project,
                    entry.input as i64,
                    entry.output as i64,
                    entry.cache_read as i64,
                    entry.cache_creation as i64,
                    entry.cache_creation_1h as i64,
                    entry.cost_usd,
                    entry.pricing_model,
                    entry.status_code as i64,
                    entry.fidelity,
                    entry.latency_ms,
                    entry.first_token_ms,
                    entry.timing_source.map(TimingSource::as_str),
                ])?;
            }
        }
        let pruned =
            transaction.execute("DELETE FROM request_log WHERE occurred_at < ?1", [cutoff])?;
        transaction.commit()?;
        // C257: -wal/-shm 可能在本轮写入时重建，权限随之漂移；写后重新收紧。
        self.restrict_sidecar_files();
        Ok(MergeOutcome { written, pruned })
    }

    pub fn query(&self, filter: &RequestLogFilter) -> Result<RequestLogPage, RequestLogError> {
        let (where_clause, values) = filter_clause(filter, true);
        // C257: 总计 / 分页 / 分面必须来自同一 WAL 快照，避免并发写入导致跨查询不一致。
        let transaction = self.connection.unchecked_transaction()?;
        let (total, tokens, cost_usd): (i64, i64, f64) = transaction.query_row(
            &format!(
                "SELECT COUNT(*),
                        COALESCE(SUM(input + output + cache_read + cache_creation), 0),
                        COALESCE(SUM(cost_usd), 0)
                 FROM request_log WHERE {where_clause}"
            ),
            params_from_iter(values.iter()),
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )?;

        let page_size = filter.page_size.clamp(1, 200) as i64;
        let page = filter.page.min(1000) as i64;
        let mut page_values = values;
        page_values.push(Value::Integer(page_size));
        page_values.push(Value::Integer(page * page_size));
        let timing_source_select = if self.schema_version == LEGACY_SCHEMA_VERSION {
            "NULL AS timing_source"
        } else {
            "timing_source"
        };
        let mut statement = transaction.prepare(&format!(
            "SELECT agent_id, request_key, occurred_at, model, raw_model, project,
                    input, output, cache_read, cache_creation, cache_creation_1h,
                    cost_usd, pricing_model, status_code, fidelity, latency_ms, first_token_ms,
                    {timing_source_select}
             FROM request_log WHERE {where_clause}
             ORDER BY occurred_at DESC, request_key ASC
             LIMIT ? OFFSET ?"
        ))?;
        let entries = statement
            .query_map(params_from_iter(page_values), row_to_entry)?
            .collect::<Result<Vec<_>, _>>()?;

        // The model menu is a facet: list every model matching the other
        // filters, so choosing one model does not hide the alternatives (C249).
        let (facet_clause, facet_values) = filter_clause(filter, false);
        let mut models_statement = transaction.prepare(&format!(
            "SELECT DISTINCT model FROM request_log
             WHERE {facet_clause} AND model IS NOT NULL
             ORDER BY model ASC LIMIT 256"
        ))?;
        let models = models_statement
            .query_map(params_from_iter(facet_values), |row| row.get(0))?
            .collect::<Result<Vec<String>, _>>()?;
        // 结束 SELECT 语句借用后才能提交只读事务（快照到此一致）。
        drop(statement);
        drop(models_statement);

        let total = u64::try_from(total).unwrap_or(0);
        let tokens = u64::try_from(tokens).unwrap_or(0);
        transaction.commit()?;
        Ok(RequestLogPage {
            total,
            tokens,
            cost_usd,
            avg_tokens: tokens.checked_div(total).unwrap_or(0),
            models,
            entries,
        })
    }

    pub fn schema_version(&self) -> Result<i64, RequestLogError> {
        schema_version(&self.connection)
    }

    /// 写后重新收紧主库与 -wal/-shm 权限 (C257)。
    fn restrict_sidecar_files(&self) {
        let Ok(path) = self
            .connection
            .query_row("PRAGMA database_list", [], |row| row.get::<_, String>(2))
        else {
            return;
        };
        if !path.is_empty() {
            restrict_database_files(Path::new(&path));
        }
    }
}

/// Upsert used by [`RequestLogStore::merge`]. `COVERS` holds when the replayed
/// row has at least the stored tokens in every column, i.e. it describes the
/// same (or a more complete) response, so its cost reflects the merged row.
fn merge_sql() -> String {
    const COVERS: &str = "excluded.input >= request_log.input
        AND excluded.output >= request_log.output
        AND excluded.cache_read >= request_log.cache_read
        AND excluded.cache_creation >= request_log.cache_creation
        AND excluded.cache_creation_1h >= request_log.cache_creation_1h";
    const NEW_TIMING: &str =
        "excluded.latency_ms IS NOT NULL AND excluded.timing_source IS NOT NULL";
    const TIMING_ALLOWED: &str =
        "NOT (request_log.timing_source IS 'native' AND excluded.timing_source IS 'estimated')";
    format!(
        "INSERT INTO request_log (
            agent_id, request_key, occurred_at, model, raw_model, project,
            input, output, cache_read, cache_creation, cache_creation_1h,
            cost_usd, pricing_model, status_code, fidelity, latency_ms, first_token_ms, timing_source
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18)
        ON CONFLICT(agent_id, request_key) DO UPDATE SET
            input = MAX(request_log.input, excluded.input),
            output = MAX(request_log.output, excluded.output),
            cache_read = MAX(request_log.cache_read, excluded.cache_read),
            cache_creation = MAX(request_log.cache_creation, excluded.cache_creation),
            cache_creation_1h = MAX(request_log.cache_creation_1h, excluded.cache_creation_1h),
            cost_usd = CASE
                WHEN {COVERS} THEN excluded.cost_usd
                WHEN request_log.cost_usd IS NULL THEN excluded.cost_usd
                ELSE request_log.cost_usd
            END,
            pricing_model = CASE
                WHEN {COVERS} THEN excluded.pricing_model
                WHEN request_log.cost_usd IS NULL THEN excluded.pricing_model
                ELSE request_log.pricing_model
            END,
            model = COALESCE(excluded.model, request_log.model),
            raw_model = COALESCE(excluded.raw_model, request_log.raw_model),
            project = COALESCE(excluded.project, request_log.project),
            status_code = CASE
                WHEN excluded.status_code = 200 THEN 200
                ELSE request_log.status_code
            END,
            fidelity = excluded.fidelity,
            latency_ms = CASE
                WHEN {NEW_TIMING} AND request_log.latency_ms IS NULL THEN excluded.latency_ms
                WHEN {NEW_TIMING} AND {COVERS} AND {TIMING_ALLOWED} THEN excluded.latency_ms
                ELSE request_log.latency_ms
            END,
            first_token_ms = CASE
                WHEN {NEW_TIMING} AND request_log.latency_ms IS NULL THEN excluded.first_token_ms
                WHEN {NEW_TIMING} AND {COVERS} AND {TIMING_ALLOWED} THEN
                    CASE
                        WHEN request_log.timing_source IS NULL
                            OR request_log.timing_source IS NOT excluded.timing_source
                        THEN excluded.first_token_ms
                        ELSE COALESCE(excluded.first_token_ms, request_log.first_token_ms)
                    END
                ELSE request_log.first_token_ms
            END,
            timing_source = CASE
                WHEN {NEW_TIMING} AND request_log.latency_ms IS NULL THEN excluded.timing_source
                WHEN {NEW_TIMING} AND {COVERS} AND {TIMING_ALLOWED} THEN excluded.timing_source
                ELSE request_log.timing_source
            END
        WHERE excluded.input > request_log.input
            OR excluded.output > request_log.output
            OR excluded.cache_read > request_log.cache_read
            OR excluded.cache_creation > request_log.cache_creation
            OR excluded.cache_creation_1h > request_log.cache_creation_1h
            OR (({COVERS})
                AND (excluded.cost_usd IS NOT request_log.cost_usd
                    OR excluded.pricing_model IS NOT request_log.pricing_model))
            OR (request_log.cost_usd IS NULL AND excluded.cost_usd IS NOT NULL)
            OR (excluded.model IS NOT NULL AND excluded.model IS NOT request_log.model)
            OR (excluded.raw_model IS NOT NULL AND excluded.raw_model IS NOT request_log.raw_model)
            OR (excluded.project IS NOT NULL AND excluded.project IS NOT request_log.project)
            OR (excluded.status_code = 200 AND request_log.status_code <> 200)
            OR excluded.fidelity IS NOT request_log.fidelity
            OR (
                {NEW_TIMING}
                AND (
                    (
                        request_log.latency_ms IS NULL
                        AND (
                            excluded.latency_ms IS NOT request_log.latency_ms
                            OR excluded.first_token_ms IS NOT request_log.first_token_ms
                            OR excluded.timing_source IS NOT request_log.timing_source
                        )
                    )
                    OR (
                        {COVERS}
                        AND {TIMING_ALLOWED}
                        AND (
                            excluded.latency_ms IS NOT request_log.latency_ms
                            OR excluded.timing_source IS NOT request_log.timing_source
                            OR (
                                request_log.timing_source IS NULL
                                OR request_log.timing_source IS NOT excluded.timing_source
                            )
                            OR (
                                request_log.timing_source IS NOT NULL
                                AND excluded.first_token_ms IS NOT NULL
                                AND excluded.first_token_ms IS NOT request_log.first_token_ms
                            )
                        )
                    )
                )
            )"
    )
}

/// Parameterized `WHERE` body for a filter; `include_model` is false for the
/// model facet so the menu keeps listing alternatives to the selected model.
fn filter_clause(filter: &RequestLogFilter, include_model: bool) -> (String, Vec<Value>) {
    let mut clauses = vec!["occurred_at >= ?".to_owned(), "occurred_at <= ?".to_owned()];
    let mut values = vec![Value::Integer(filter.start), Value::Integer(filter.end)];
    if !filter.agent_ids.is_empty() {
        let placeholders = vec!["?"; filter.agent_ids.len()].join(", ");
        clauses.push(format!("agent_id IN ({placeholders})"));
        values.extend(filter.agent_ids.iter().cloned().map(Value::Text));
    }
    if include_model {
        if let Some(model) = filter.model.as_ref().filter(|model| !model.is_empty()) {
            clauses.push("model = ?".to_owned());
            values.push(Value::Text(model.clone()));
        }
    }
    if let Some(status) = filter.status {
        clauses.push("status_code = ?".to_owned());
        values.push(Value::Integer(i64::from(status)));
    }
    (clauses.join(" AND "), values)
}

fn schema_version(connection: &Connection) -> Result<i64, RequestLogError> {
    Ok(connection.query_row("PRAGMA user_version", [], |row| row.get(0))?)
}

/// Create or migrate the schema inside a single `BEGIN IMMEDIATE` transaction.
/// Version is re-read after taking the write lock so concurrent openers cannot
/// run the non-idempotent `ALTER TABLE` twice.
fn ensure_schema(connection: &Connection) -> Result<(i64, bool), RequestLogError> {
    let transaction =
        rusqlite::Transaction::new_unchecked(connection, rusqlite::TransactionBehavior::Immediate)?;
    let version: i64 = transaction.query_row("PRAGMA user_version", [], |row| row.get(0))?;
    let (next, migrated_from_v1) = match version {
        0 => {
            transaction.execute_batch(SCHEMA_SQL)?;
            (SCHEMA_VERSION, false)
        }
        LEGACY_SCHEMA_VERSION => {
            transaction.execute_batch("ALTER TABLE request_log ADD COLUMN timing_source TEXT")?;
            (SCHEMA_VERSION, true)
        }
        SCHEMA_VERSION => (SCHEMA_VERSION, false),
        other => return Err(RequestLogError::UnsupportedSchema(other)),
    };
    if next != version {
        transaction.pragma_update(None, "user_version", next)?;
    }
    transaction.commit()?;
    Ok((next, migrated_from_v1))
}

fn parse_timing_source(value: Option<String>) -> Option<TimingSource> {
    value.as_deref().and_then(TimingSource::parse)
}

fn row_to_entry(row: &rusqlite::Row<'_>) -> rusqlite::Result<RequestLogEntry> {
    Ok(RequestLogEntry {
        agent_id: row.get(0)?,
        request_key: row.get(1)?,
        occurred_at: row.get(2)?,
        model: row.get(3)?,
        raw_model: row.get(4)?,
        project: row.get(5)?,
        input: row.get::<_, i64>(6)?.max(0) as u64,
        output: row.get::<_, i64>(7)?.max(0) as u64,
        cache_read: row.get::<_, i64>(8)?.max(0) as u64,
        cache_creation: row.get::<_, i64>(9)?.max(0) as u64,
        cache_creation_1h: row.get::<_, i64>(10)?.max(0) as u64,
        cost_usd: row.get(11)?,
        pricing_model: row.get(12)?,
        status_code: u16::try_from(row.get::<_, i64>(13)?).unwrap_or(200),
        fidelity: row.get(14)?,
        latency_ms: row.get(15)?,
        first_token_ms: row.get(16)?,
        timing_source: parse_timing_source(row.get(17)?),
    })
}

// C269: 目录 / 数据库文件权限收紧统一走 collector-secure-fs。
use collector_secure_fs::{restrict_database_files, restrict_directory};

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(key: &str, occurred_at: i64, input: u64, cost: Option<f64>) -> RequestLogEntry {
        let mut entry = RequestLogEntry::exact("claude-code", key, occurred_at);
        entry.model = Some("claude-opus-5-5".to_owned());
        entry.input = input;
        entry.cost_usd = cost;
        entry
    }

    /// C257: 并发写持有 IMMEDIATE 锁时，merge 必须等锁而不是因读升级写直接 SQLITE_BUSY。
    #[test]
    fn merge_waits_for_concurrent_writer_instead_of_failing_busy() {
        let dir = std::env::temp_dir().join(format!(
            "bruce-request-log-wal-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("request-log.sqlite");
        let mut store = RequestLogStore::open(&path).unwrap();

        let (locked_tx, locked_rx) = std::sync::mpsc::channel();
        let writer_path = path.clone();
        let writer = std::thread::spawn(move || {
            let connection = Connection::open(&writer_path).unwrap();
            connection.execute_batch("BEGIN IMMEDIATE").unwrap();
            locked_tx.send(()).unwrap();
            std::thread::sleep(Duration::from_millis(200));
            connection.execute_batch("COMMIT").unwrap();
        });
        locked_rx.recv().unwrap();

        // 旧 DEFERRED 实现在此直接 SQLITE_BUSY；IMMEDIATE 会按 busy_timeout 等写锁释放。
        let outcome = store.merge(&[], i64::MAX).unwrap();
        assert_eq!(outcome.written, 0);
        writer.join().unwrap();
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn merge_is_idempotent_and_query_filters_by_agent() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        let entries = vec![entry("a", 1000, 10, Some(0.01)), entry("b", 2000, 20, None)];
        assert_eq!(store.merge(&entries, 0).unwrap().written, 2);
        assert_eq!(
            store.merge(&entries, 0).unwrap().written,
            0,
            "replaying unchanged rows must not rewrite them"
        );
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: 10_000,
                agent_ids: vec!["claude-code".to_owned()],
                page: 0,
                page_size: 50,
                ..RequestLogFilter::default()
            })
            .unwrap();
        assert_eq!(page.total, 2);
        assert_eq!(page.entries[0].request_key, "b");
        assert_eq!(page.entries[1].request_key, "a");
    }

    #[test]
    fn merge_never_shrinks_tokens_and_fills_cost() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        store.merge(&[entry("a", 1000, 10, None)], 0).unwrap();
        store.merge(&[entry("a", 1000, 4, Some(0.5))], 0).unwrap();
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: 10_000,
                page: 0,
                page_size: 50,
                ..RequestLogFilter::default()
            })
            .unwrap();
        assert_eq!(page.entries[0].input, 10);
        assert_eq!(page.entries[0].cost_usd, Some(0.5));
    }

    #[test]
    fn merge_prunes_detail_older_than_cutoff() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        store
            .merge(
                &[entry("old", 1000, 1, None), entry("new", 5000, 1, None)],
                3000,
            )
            .unwrap();
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: 10_000,
                page: 0,
                page_size: 50,
                ..RequestLogFilter::default()
            })
            .unwrap();
        assert_eq!(page.total, 1);
        assert_eq!(page.entries[0].request_key, "new");
    }

    #[test]
    fn query_filters_model_and_status() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        let mut other = entry("other", 3000, 1, None);
        other.agent_id = "codex".to_owned();
        other.model = Some("gpt-6.2".to_owned());
        other.status_code = 500;
        store.merge(&[entry("a", 1000, 1, None), other], 0).unwrap();
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: 10_000,
                model: Some("gpt-6.2".to_owned()),
                status: Some(500),
                page: 0,
                page_size: 50,
                ..RequestLogFilter::default()
            })
            .unwrap();
        assert_eq!(page.total, 1);
        assert_eq!(page.entries[0].agent_id, "codex");
    }

    /// C249: only real changes pass the upsert guard; every merge rule still applies.
    #[test]
    fn merge_rewrites_only_rows_that_change() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        let base = entry("a", 1000, 10, None);
        assert_eq!(
            store.merge(std::slice::from_ref(&base), 0).unwrap().written,
            1
        );

        let mut smaller = base.clone();
        smaller.input = 4;
        assert_eq!(
            store.merge(&[smaller], 0).unwrap().written,
            0,
            "shrinking is a no-op"
        );

        let mut priced = base.clone();
        priced.cost_usd = Some(0.2);
        priced.pricing_model = Some("claude-opus-5-5".to_owned());
        assert_eq!(
            store
                .merge(std::slice::from_ref(&priced), 0)
                .unwrap()
                .written,
            1,
            "null cost is filled"
        );
        assert_eq!(
            store
                .merge(std::slice::from_ref(&priced), 0)
                .unwrap()
                .written,
            0
        );

        let mut timed = priced.clone();
        timed.latency_ms = Some(2_500);
        timed.timing_source = Some(TimingSource::Native);
        assert_eq!(
            store
                .merge(std::slice::from_ref(&timed), 0)
                .unwrap()
                .written,
            1,
            "first timing is kept"
        );
        let mut partial_retime = timed.clone();
        partial_retime.input = 4;
        partial_retime.latency_ms = Some(9_000);
        assert_eq!(
            store
                .merge(std::slice::from_ref(&partial_retime), 0)
                .unwrap()
                .written,
            0,
            "a partial replay must not overwrite timing"
        );
        let mut retimed = timed.clone();
        retimed.latency_ms = Some(9_000);
        assert_eq!(
            store.merge(&[retimed], 0).unwrap().written,
            1,
            "a covering same-source replay may correct timing"
        );

        let mut grown = timed.clone();
        grown.output = 50;
        assert_eq!(
            store.merge(&[grown], 0).unwrap().written,
            1,
            "growth is written"
        );

        let mut relabeled = timed.clone();
        relabeled.output = 50;
        relabeled.latency_ms = Some(9_000);
        relabeled.raw_model = Some("Claude Opus 5.5".to_owned());
        assert_eq!(
            store.merge(&[relabeled], 0).unwrap().written,
            1,
            "label change is written"
        );

        let row = store
            .query(&RequestLogFilter {
                start: 0,
                end: 10_000,
                page_size: 50,
                ..RequestLogFilter::default()
            })
            .unwrap()
            .entries
            .remove(0);
        assert_eq!(row.input, 10);
        assert_eq!(row.output, 50);
        assert_eq!(row.cost_usd, Some(0.2));
        assert_eq!(row.latency_ms, Some(9_000));
        assert_eq!(row.raw_model.as_deref(), Some("Claude Opus 5.5"));
    }

    fn timed_entry(
        key: &str,
        input: u64,
        source: TimingSource,
        latency_ms: i64,
        first_token_ms: Option<i64>,
    ) -> RequestLogEntry {
        let mut row = entry(key, 1000, input, None);
        row.input = input;
        row.latency_ms = Some(latency_ms);
        row.first_token_ms = first_token_ms;
        row.timing_source = Some(source);
        row
    }

    fn only_row(store: &RequestLogStore) -> RequestLogEntry {
        store
            .query(&RequestLogFilter {
                start: 0,
                end: 10_000,
                page_size: 50,
                ..RequestLogFilter::default()
            })
            .unwrap()
            .entries
            .remove(0)
    }

    #[test]
    fn timing_merge_upgrades_estimate_to_native_and_never_downgrades() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        let estimated = timed_entry("a", 10, TimingSource::Estimated, 1_200, Some(300));
        assert_eq!(
            store
                .merge(std::slice::from_ref(&estimated), 0)
                .unwrap()
                .written,
            1
        );
        let native = timed_entry("a", 10, TimingSource::Native, 1_300, None);
        assert_eq!(store.merge(&[native], 0).unwrap().written, 1);
        let row = only_row(&store);
        assert_eq!(row.timing_source, Some(TimingSource::Native));
        assert_eq!(row.latency_ms, Some(1_300));
        assert_eq!(
            row.first_token_ms, None,
            "cross-source upgrade replaces whole timing"
        );

        let downgrade = timed_entry("a", 10, TimingSource::Estimated, 5_000, Some(100));
        assert_eq!(
            store.merge(&[downgrade], 0).unwrap().written,
            0,
            "estimated timing must never overwrite native"
        );
        let row = only_row(&store);
        assert_eq!(row.timing_source, Some(TimingSource::Native));
        assert_eq!(row.latency_ms, Some(1_300));
    }

    #[test]
    fn partial_replay_does_not_erase_valid_first_token() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        let base = timed_entry("a", 10, TimingSource::Estimated, 1_200, Some(300));
        assert_eq!(
            store.merge(std::slice::from_ref(&base), 0).unwrap().written,
            1
        );
        let mut partial = timed_entry("a", 4, TimingSource::Estimated, 9_999, Some(50));
        partial.input = 4;
        assert_eq!(store.merge(&[partial], 0).unwrap().written, 0);
        let covering = timed_entry("a", 10, TimingSource::Estimated, 1_250, None);
        assert_eq!(store.merge(&[covering], 0).unwrap().written, 1);
        let row = only_row(&store);
        assert_eq!(row.latency_ms, Some(1_250));
        assert_eq!(
            row.first_token_ms,
            Some(300),
            "missing new first token keeps old value"
        );
    }

    #[test]
    fn legacy_native_zero_first_token_keeps_latency() {
        let timing = collector_domain::RequestTiming::native(2_000, Some(0)).unwrap();
        assert_eq!(timing.latency_ms, 2_000);
        assert_eq!(timing.first_token_ms, None);
    }

    #[test]
    fn schema_v1_migrates_in_transaction_and_reads_with_null_source() {
        let dir = std::env::temp_dir().join(format!(
            "bruce-request-log-migrate-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("request-log.sqlite");
        {
            let connection = Connection::open(&path).unwrap();
            connection
                .execute_batch(
                    "CREATE TABLE request_log (
                        agent_id TEXT NOT NULL, request_key TEXT NOT NULL,
                        occurred_at INTEGER NOT NULL, model TEXT, raw_model TEXT, project TEXT,
                        input INTEGER NOT NULL DEFAULT 0, output INTEGER NOT NULL DEFAULT 0,
                        cache_read INTEGER NOT NULL DEFAULT 0,
                        cache_creation INTEGER NOT NULL DEFAULT 0,
                        cache_creation_1h INTEGER NOT NULL DEFAULT 0,
                        cost_usd REAL, pricing_model TEXT,
                        status_code INTEGER NOT NULL DEFAULT 200,
                        fidelity TEXT NOT NULL DEFAULT 'exact',
                        latency_ms INTEGER, first_token_ms INTEGER,
                        PRIMARY KEY (agent_id, request_key)
                    );
                    PRAGMA user_version = 1;
                    INSERT INTO request_log (agent_id, request_key, occurred_at, input, output, latency_ms, first_token_ms)
                    VALUES ('antigravity', 'legacy', 1000, 1, 2, 5000, 200);",
                )
                .unwrap();
        }

        let read_only = RequestLogStore::open_read_only(&path).unwrap();
        let row = only_row(&read_only);
        assert_eq!(row.latency_ms, Some(5_000));
        assert_eq!(row.timing_source, None);
        drop(read_only);

        // Concurrent openers must serialize the non-idempotent ALTER TABLE.
        let p1 = path.clone();
        let p2 = path.clone();
        let one = std::thread::spawn(move || RequestLogStore::open(&p1).unwrap());
        let two = std::thread::spawn(move || RequestLogStore::open(&p2).unwrap());
        let mut first = one.join().unwrap();
        let second = two.join().unwrap();
        assert!(first.migrated_from_v1() || second.migrated_from_v1());
        assert_eq!(first.schema_version().unwrap(), SCHEMA_VERSION);
        assert_eq!(second.schema_version().unwrap(), SCHEMA_VERSION);

        let native = timed_entry("legacy", 1, TimingSource::Native, 5_100, Some(250));
        let mut native = native;
        native.agent_id = "antigravity".to_owned();
        native.request_key = "legacy".to_owned();
        native.occurred_at = 1000;
        native.model = None;
        native.output = 2;
        first.merge(&[native], 0).unwrap();
        let row = only_row(&first);
        assert_eq!(row.timing_source, Some(TimingSource::Native));
        assert_eq!(row.latency_ms, Some(5_100));
        std::fs::remove_dir_all(&dir).ok();
    }

    /// C249: a replay that covers the stored tokens reprices the row with the
    /// current price table (up, down or unpriced), matching the aggregate; a
    /// partial replay never overrides an existing cost.
    #[test]
    fn covering_replays_follow_the_current_price_table() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        let priced = |cost: Option<f64>, key: Option<&str>| {
            let mut row = entry("a", 1000, 10, cost);
            row.pricing_model = key.map(str::to_owned);
            row
        };
        let read = |store: &RequestLogStore| {
            let row = store
                .query(&RequestLogFilter {
                    start: 0,
                    end: 10_000,
                    page_size: 50,
                    ..RequestLogFilter::default()
                })
                .unwrap()
                .entries
                .remove(0);
            (row.cost_usd, row.pricing_model)
        };
        store.merge(&[priced(Some(0.1), Some("k1"))], 0).unwrap();
        for (cost, key) in [(Some(0.2), Some("k2")), (Some(0.05), Some("k2"))] {
            assert_eq!(store.merge(&[priced(cost, key)], 0).unwrap().written, 1);
            assert_eq!(read(&store), (cost, key.map(str::to_owned)));
        }
        let mut partial = priced(Some(0.01), Some("k3"));
        partial.input = 4;
        assert_eq!(store.merge(&[partial], 0).unwrap().written, 0);
        assert_eq!(read(&store), (Some(0.05), Some("k2".to_owned())));

        assert_eq!(store.merge(&[priced(None, None)], 0).unwrap().written, 1);
        assert_eq!(
            read(&store),
            (None, None),
            "now unpriced, like the aggregate"
        );
    }

    #[test]
    fn merge_reports_pruned_rows_even_without_new_entries() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        store
            .merge(
                &[entry("old", 1000, 1, None), entry("new", 5000, 1, None)],
                0,
            )
            .unwrap();
        assert_eq!(
            store.merge(&[], 3000).unwrap(),
            MergeOutcome {
                written: 0,
                pruned: 1
            }
        );
    }

    /// C249: choosing a model narrows rows and totals but keeps the model menu whole.
    #[test]
    fn model_facet_ignores_the_selected_model() {
        let mut store = RequestLogStore::open_in_memory().unwrap();
        let mut other = entry("b", 2000, 5, Some(0.1));
        other.model = Some("claude-sonnet-5-5".to_owned());
        let mut codex = entry("c", 3000, 7, None);
        codex.agent_id = "codex".to_owned();
        codex.model = Some("gpt-6.2".to_owned());
        store
            .merge(&[entry("a", 1000, 10, Some(0.3)), other, codex], 0)
            .unwrap();
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: 10_000,
                agent_ids: vec!["claude-code".to_owned()],
                model: Some("claude-sonnet-5-5".to_owned()),
                page_size: 50,
                ..RequestLogFilter::default()
            })
            .unwrap();
        assert_eq!(page.total, 1);
        assert_eq!(page.tokens, 5);
        assert_eq!(page.cost_usd, 0.1);
        assert_eq!(page.entries[0].request_key, "b");
        assert_eq!(
            page.models,
            vec!["claude-opus-5-5".to_owned(), "claude-sonnet-5-5".to_owned()],
            "facet keeps the agent filter but drops the model filter"
        );
    }

    #[test]
    fn unknown_schema_version_is_rejected() {
        let connection = Connection::open_in_memory().unwrap();
        connection.pragma_update(None, "user_version", 99).unwrap();
        assert!(matches!(
            ensure_schema(&connection),
            Err(RequestLogError::UnsupportedSchema(99))
        ));
    }
}
