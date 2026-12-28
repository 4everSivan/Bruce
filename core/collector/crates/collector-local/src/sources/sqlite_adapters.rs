#[cfg(test)]
use super::finish;
use super::{
    number_u64, project_from_zcode, record, timestamp_number, SourceScan, SourceScanError,
};
use crate::cache_util::CacheLoad;
use crate::jsonl_cache::UsageProbe;
use crate::scan_store::{RequestDemand, ScanCache, ScanStore, SnapshotInputs};
use crate::sqlite_cache::{
    scan_sqlite_cached, SqliteCacheConfig, SqliteCursor, SqliteIncrementalAdapter,
    SqliteReadResult, SqliteSignature,
};
use crate::ScanStats;
use collector_domain::{
    normalize_provider_id, request_log_cutoff_millis, CollectionWindow, RequestRecord,
    RequestRowCollector, RequestRows, RequestTiming, UsageContribution, UsageContributionBuilder,
    REQUEST_LOG_MAX_PER_SOURCE,
};
use collector_runtime::CancellationToken;
use rusqlite::types::ValueRef;
use rusqlite::{Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::io;
use std::path::Path;

#[cfg(test)]
fn sqlite_error(window: &CollectionWindow, message: &str) -> SourceScan {
    let mut result = SourceScan::empty(window);
    result.diagnostic = Some(message.to_owned());
    result
}

#[cfg(test)]
fn open_read_only(path: &Path) -> rusqlite::Result<Connection> {
    collector_sqlite::open_read_only(path, std::time::Duration::from_millis(250))
}

fn sqlite_schema_error(message: impl Into<String>) -> SourceScanError {
    SourceScanError::Io(io::Error::new(io::ErrorKind::InvalidData, message.into()))
}

fn sqlite_query_error(message: impl Into<String>) -> SourceScanError {
    SourceScanError::Io(io::Error::other(message.into()))
}

fn sqlite_table_columns(
    connection: &Connection,
    table: &str,
) -> Result<Vec<(String, String)>, SourceScanError> {
    let pragma = format!("PRAGMA table_info({table})");
    let mut statement = connection
        .prepare(&pragma)
        .map_err(|_| sqlite_schema_error("sqlite table_info query failed"))?;
    let rows = statement
        .query_map([], |row| {
            Ok((row.get::<_, String>(1)?, row.get::<_, String>(2)?))
        })
        .map_err(|_| sqlite_schema_error("sqlite table_info query failed"))?;
    let mut columns = Vec::new();
    for row in rows {
        columns.push(row.map_err(|_| sqlite_schema_error("sqlite table_info query failed"))?);
    }
    if columns.is_empty() {
        return Err(sqlite_schema_error("sqlite table is missing"));
    }
    Ok(columns)
}

fn sqlite_schema_fingerprint(
    connection: &Connection,
    tables: &[&str],
) -> Result<String, SourceScanError> {
    let mut hasher = Sha256::new();
    for table in tables {
        let sql = connection
            .query_row(
                "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?1",
                [*table],
                |row| row.get::<_, Option<String>>(0),
            )
            .map_err(|_| sqlite_schema_error("sqlite schema query failed"))?
            .ok_or_else(|| sqlite_schema_error("sqlite table is missing"))?;
        let columns = sqlite_table_columns(connection, table)?;
        hasher.update(table.as_bytes());
        hasher.update(sql.as_bytes());
        for (name, kind) in columns {
            hasher.update(name.as_bytes());
            hasher.update(kind.as_bytes());
        }
    }
    Ok(format!("{:x}", hasher.finalize()))
}

fn merge_sqlite_contributions(
    base: &UsageContribution,
    delta: &UsageContribution,
    window: &CollectionWindow,
) -> UsageContribution {
    let mut builder = UsageContributionBuilder::new(window.clone());
    if !builder.merge_contribution(base) || !builder.merge_contribution(delta) {
        return base.clone();
    }
    builder.contribution()
}

#[derive(Debug, Clone)]
struct OpenCodeRow {
    rowid: Option<i64>,
    data: String,
}

struct OpenCodeSqliteAdapter;

impl OpenCodeSqliteAdapter {
    fn has_rows(connection: &Connection) -> Result<bool, SourceScanError> {
        match connection.query_row("SELECT 1 FROM message LIMIT 1", [], |row| {
            row.get::<_, i64>(0)
        }) {
            Ok(_) => Ok(true),
            Err(rusqlite::Error::QueryReturnedNoRows) => Ok(false),
            Err(_) => Err(sqlite_query_error("opencode message query failed")),
        }
    }

    fn read_and_parse(
        connection: &Connection,
        cursor: Option<&SqliteCursor>,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
    ) -> Result<(UsageContribution, SqliteCursor, u64, bool, UsageProbe), SourceScanError> {
        cancellation.check()?;
        let mut builder = UsageContributionBuilder::new(window.clone());
        let mut next_cursor = SqliteCursor::default();
        let mut rows_read = 0u64;
        let mut probe = UsageProbe::default();
        if let Some(cursor) = cursor {
            let Some(rowid) = cursor.rowid else {
                return Err(sqlite_schema_error("opencode row cursor is unavailable"));
            };
            let mut statement = connection
                .prepare(
                    "SELECT rowid, data FROM message \
                     WHERE rowid > ?1 AND (data LIKE '%tokens%' OR data LIKE '%\"assistant\"%') \
                     ORDER BY rowid ASC",
                )
                .map_err(|_| sqlite_schema_error("opencode row cursor is unavailable"))?;
            let result = statement
                .query_map(rusqlite::params![rowid], |row| {
                    Ok(OpenCodeRow {
                        rowid: Some(row.get(0)?),
                        data: row.get(1)?,
                    })
                })
                .map_err(|_| sqlite_query_error("opencode incremental query failed"))?;
            for row in result {
                cancellation.check()?;
                stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
                rows_read = rows_read.saturating_add(1);
                let row = row.map_err(|_| sqlite_query_error("opencode row read failed"))?;
                Self::record_row(
                    &mut builder,
                    &mut next_cursor,
                    &mut probe,
                    &row,
                    window,
                    stats,
                );
            }
            return Ok((builder.contribution(), next_cursor, rows_read, true, probe));
        }

        let mut rowid_supported = true;
        let mut statement = match connection.prepare(
            "SELECT rowid, data FROM message \
             WHERE data LIKE '%tokens%' OR data LIKE '%\"assistant\"%' ORDER BY rowid ASC",
        ) {
            Ok(statement) => statement,
            Err(_) => {
                rowid_supported = false;
                connection
                    .prepare(
                        "SELECT data FROM message \
                         WHERE data LIKE '%tokens%' OR data LIKE '%\"assistant\"%'",
                    )
                    .map_err(|_| sqlite_query_error("opencode message query failed"))?
            }
        };
        if rowid_supported {
            let result = statement
                .query_map([], |row| {
                    Ok(OpenCodeRow {
                        rowid: Some(row.get(0)?),
                        data: row.get(1)?,
                    })
                })
                .map_err(|_| sqlite_query_error("opencode message query failed"))?;
            for row in result {
                cancellation.check()?;
                stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
                rows_read = rows_read.saturating_add(1);
                let row = row.map_err(|_| sqlite_query_error("opencode row read failed"))?;
                Self::record_row(
                    &mut builder,
                    &mut next_cursor,
                    &mut probe,
                    &row,
                    window,
                    stats,
                );
            }
        } else {
            let result = statement
                .query_map([], |row| {
                    Ok(OpenCodeRow {
                        rowid: None,
                        data: row.get(0)?,
                    })
                })
                .map_err(|_| sqlite_query_error("opencode message query failed"))?;
            for row in result {
                cancellation.check()?;
                stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
                rows_read = rows_read.saturating_add(1);
                let row = row.map_err(|_| sqlite_query_error("opencode row read failed"))?;
                Self::record_row(
                    &mut builder,
                    &mut next_cursor,
                    &mut probe,
                    &row,
                    window,
                    stats,
                );
            }
        }
        Ok((
            builder.contribution(),
            next_cursor,
            rows_read,
            rowid_supported,
            probe,
        ))
    }

    fn record_row(
        builder: &mut UsageContributionBuilder,
        cursor: &mut SqliteCursor,
        probe: &mut UsageProbe,
        row: &OpenCodeRow,
        window: &CollectionWindow,
        stats: &mut ScanStats,
    ) {
        if let Some(rowid) = row.rowid {
            cursor.rowid = Some(cursor.rowid.unwrap_or(rowid).max(rowid));
        }
        let Ok(value) = serde_json::from_str::<Value>(&row.data) else {
            stats.malformed_lines = stats.malformed_lines.saturating_add(1);
            return;
        };
        stats.json_lines_parsed = stats.json_lines_parsed.saturating_add(1);
        if value.get("role").and_then(Value::as_str) != Some("assistant") {
            return;
        }
        let tokens = value.get("tokens").unwrap_or(&Value::Null);
        let cache = tokens.get("cache").unwrap_or(&Value::Null);
        let input = number_u64(tokens.get("input"));
        let output =
            number_u64(tokens.get("output")).saturating_add(number_u64(tokens.get("reasoning")));
        let cache_read = number_u64(cache.get("read"));
        let cache_write = number_u64(cache.get("write"));
        // C193: 助手消息都应带 tokens; 取不到 (键改名 / 嵌套变化) 计入口径哨兵。查询同时选出不含
        // tokens 的助手消息行, 否则改名后的行会在 SQL 层被静默滤掉。
        probe.observe(input > 0 || output > 0 || cache_read > 0 || cache_write > 0);
        let Some(created) =
            timestamp_number(value.get("time").and_then(|value| value.get("created")))
        else {
            return;
        };
        cursor.timestamp_millis = Some(cursor.timestamp_millis.unwrap_or(created).max(created));
        if created < (window.cutoff_ts * 1000.0) as i64 {
            return;
        }
        record(
            builder,
            created,
            value
                .get("modelID")
                .and_then(Value::as_str)
                .or(Some("opencode")),
            input,
            output,
            cache_read,
            cache_write,
            None,
        );
        stats.usage_records = stats.usage_records.saturating_add(1);
    }
}

impl SqliteIncrementalAdapter for OpenCodeSqliteAdapter {
    fn source_id(&self) -> &'static str {
        "opencode"
    }

    fn schema_fingerprint(&self, connection: &Connection) -> Result<String, SourceScanError> {
        let columns = sqlite_table_columns(connection, "message")?;
        if !columns.iter().any(|(name, _)| name == "data") {
            return Err(sqlite_schema_error(
                "opencode message.data column is missing",
            ));
        }
        sqlite_schema_fingerprint(connection, &["message"])
    }

    fn read_full(
        &self,
        connection: &Connection,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
    ) -> Result<SqliteReadResult, SourceScanError> {
        let found = Self::has_rows(connection)?;
        let (contribution, cursor, rows_read, rowid_supported, probe) =
            Self::read_and_parse(connection, None, window, cancellation, stats)?;
        Ok(SqliteReadResult {
            contribution,
            cursor,
            found,
            rows_read,
            diagnostic: None,
            append_safe: rowid_supported,
            probe,
        })
    }

    fn read_since(
        &self,
        connection: &Connection,
        cursor: &SqliteCursor,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
    ) -> Result<SqliteReadResult, SourceScanError> {
        let (contribution, cursor, rows_read, _rowid_supported, probe) =
            Self::read_and_parse(connection, Some(cursor), window, cancellation, stats)?;
        Ok(SqliteReadResult {
            contribution,
            cursor,
            found: rows_read > 0,
            rows_read,
            diagnostic: None,
            append_safe: true,
            probe,
        })
    }

    fn merge_delta(
        &self,
        base: &UsageContribution,
        delta: &UsageContribution,
        window: &CollectionWindow,
    ) -> UsageContribution {
        merge_sqlite_contributions(base, delta, window)
    }
}

fn opencode_cache_config<'a>(
    cache: ScanCache<'a>,
    window: &CollectionWindow,
) -> SqliteCacheConfig<'a> {
    SqliteCacheConfig {
        cache,
        source_id: "opencode".to_owned(),
        parser_version: 1,
        window: window.clone(),
    }
}

pub fn scan_opencode_cached<'a>(
    path: &Path,
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    scan_sqlite_cached(
        path,
        &opencode_cache_config(cache.into(), window),
        &OpenCodeSqliteAdapter,
        cancellation,
    )
}

#[derive(Debug, Clone)]
struct ZCodeRow {
    rowid: Option<i64>,
    started_at: i64,
    model: Option<String>,
    input: Option<i64>,
    output: Option<i64>,
    reasoning: Option<i64>,
    cache_creation: Option<i64>,
    cache_read: Option<i64>,
    directory: Option<String>,
    task_type: Option<String>,
    /// Optional native timing columns (request-log path only; aggregate keeps
    /// reading the shared ten-column projection).
    duration_ms: Option<i64>,
    time_to_first_token_ms: Option<i64>,
    status: Option<String>,
    /// Optional `model_usage.provider_id` column (request-log path only).
    provider_id: Option<String>,
}

/// Normalized token quadrants of one ZCode row.
struct ZCodeTokens {
    input: u64,
    output: u64,
    cache_read: u64,
    cache_creation: u64,
}

fn zcode_millis_column(row: &rusqlite::Row<'_>, index: usize) -> Option<i64> {
    match row.get_ref(index).ok()? {
        ValueRef::Integer(value) => Some(value),
        ValueRef::Real(value) if value.is_finite() && value >= 0.0 => Some(value.round() as i64),
        _ => None,
    }
}

/// Optional request-log columns of `model_usage` (design/17 §4.2.2), probed via
/// `PRAGMA table_info` without being added to the aggregate schema fingerprint.
#[derive(Debug, Clone, Copy, Default)]
struct ZCodeOptionalColumns {
    duration_ms: bool,
    time_to_first_token_ms: bool,
    status: bool,
    provider_id: bool,
}

impl ZCodeOptionalColumns {
    fn detect(connection: &Connection) -> Result<Self, SourceScanError> {
        let columns = sqlite_table_columns(connection, "model_usage")?;
        let has = |name: &str| columns.iter().any(|(column, _)| column == name);
        Ok(Self {
            duration_ms: has("duration_ms"),
            time_to_first_token_ms: has("time_to_first_token_ms"),
            status: has("status"),
            provider_id: has("provider_id"),
        })
    }

    fn projection(&self) -> String {
        let duration = if self.duration_ms {
            "m.duration_ms"
        } else {
            "NULL"
        };
        let first_token = if self.time_to_first_token_ms {
            "m.time_to_first_token_ms"
        } else {
            "NULL"
        };
        let status = if self.status { "m.status" } else { "NULL" };
        let provider = if self.provider_id {
            "m.provider_id"
        } else {
            "NULL"
        };
        format!("{duration}, {first_token}, {status}, {provider}")
    }
}

impl ZCodeRow {
    /// Read the shared 10-column projection
    /// (`rowid, started_at, model_id, input, output, reasoning, cache_creation,
    /// cache_read, directory, task_type`).
    fn read(row: &rusqlite::Row<'_>) -> rusqlite::Result<Self> {
        Ok(Self {
            rowid: Some(row.get(0)?),
            started_at: row.get(1)?,
            model: row.get(2)?,
            input: row.get(3)?,
            output: row.get(4)?,
            reasoning: row.get(5)?,
            cache_creation: row.get(6)?,
            cache_read: row.get(7)?,
            directory: row.get(8)?,
            task_type: row.get(9)?,
            duration_ms: None,
            time_to_first_token_ms: None,
            status: None,
            provider_id: None,
        })
    }

    /// Request-row projection with optional timing/provider columns. Numeric
    /// columns are read via `ValueRef` so a REAL/odd value cannot fail the scan.
    fn read_request(row: &rusqlite::Row<'_>) -> rusqlite::Result<Self> {
        let mut parsed = Self::read(row)?;
        parsed.duration_ms = zcode_millis_column(row, 10);
        parsed.time_to_first_token_ms = zcode_millis_column(row, 11);
        parsed.status = match row.get_ref(12) {
            Ok(ValueRef::Text(bytes)) => Some(String::from_utf8_lossy(bytes).into_owned()),
            _ => None,
        };
        parsed.provider_id = match row.get_ref(13) {
            Ok(ValueRef::Text(bytes)) => normalize_provider_id(&String::from_utf8_lossy(bytes)),
            _ => None,
        };
        Ok(parsed)
    }

    fn timing(&self) -> Option<RequestTiming> {
        if self.status.as_deref() == Some("running") {
            return None;
        }
        let latency_ms = self.duration_ms.filter(|value| *value > 0)?;
        RequestTiming::native(latency_ms, self.time_to_first_token_ms)
    }

    /// ZCode's `input_tokens` includes cache reads and writes, and reasoning is
    /// billed as output. The aggregate and the request log share this mapping so
    /// the two can never drift (design/14 §3.5.5, C249). `None` = all counters zero.
    fn tokens(&self) -> Option<ZCodeTokens> {
        let count = |value: Option<i64>| u64::try_from(value.unwrap_or(0)).unwrap_or(0);
        let input = count(self.input);
        let output = count(self.output);
        let reasoning = count(self.reasoning);
        let cache_creation = count(self.cache_creation);
        let cache_read = count(self.cache_read);
        if input == 0 && output == 0 && reasoning == 0 && cache_creation == 0 && cache_read == 0 {
            return None;
        }
        Some(ZCodeTokens {
            input: input
                .saturating_sub(cache_read)
                .saturating_sub(cache_creation),
            output: output.saturating_add(reasoning),
            cache_read,
            cache_creation,
        })
    }
}

struct ZCodeSqliteAdapter;

impl ZCodeSqliteAdapter {
    fn has_rows(connection: &Connection) -> Result<bool, SourceScanError> {
        match connection.query_row("SELECT 1 FROM model_usage LIMIT 1", [], |row| {
            row.get::<_, i64>(0)
        }) {
            Ok(_) => Ok(true),
            Err(rusqlite::Error::QueryReturnedNoRows) => Ok(false),
            Err(_) => Err(sqlite_query_error("zcode model_usage query failed")),
        }
    }

    fn read_and_parse(
        connection: &Connection,
        cursor: Option<&SqliteCursor>,
        window: &CollectionWindow,
        cutoff_ms: i64,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
    ) -> Result<(UsageContribution, SqliteCursor, u64, bool, UsageProbe), SourceScanError> {
        cancellation.check()?;
        let mut builder = UsageContributionBuilder::new(window.clone());
        let mut next_cursor = SqliteCursor::default();
        let mut rows_read = 0u64;
        let mut probe = UsageProbe::default();
        if let Some(cursor) = cursor {
            let Some(rowid) = cursor.rowid else {
                return Err(sqlite_schema_error("zcode row cursor is unavailable"));
            };
            let mut statement = connection
                .prepare(
                    "SELECT m.rowid, m.started_at, m.model_id, m.input_tokens, \
                     m.output_tokens, m.reasoning_tokens, m.cache_creation_input_tokens, \
                     m.cache_read_input_tokens, s.directory, s.task_type \
                     FROM model_usage m LEFT JOIN session s ON s.id = m.session_id \
                     WHERE m.rowid > ?1 AND m.started_at >= ?2 \
                     ORDER BY m.rowid ASC",
                )
                .map_err(|_| sqlite_schema_error("zcode row cursor is unavailable"))?;
            let result = statement
                .query_map(rusqlite::params![rowid, cutoff_ms], ZCodeRow::read)
                .map_err(|_| sqlite_query_error("zcode incremental query failed"))?;
            for row in result {
                cancellation.check()?;
                stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
                rows_read = rows_read.saturating_add(1);
                let row = row.map_err(|_| sqlite_query_error("zcode row read failed"))?;
                Self::record_row(&mut builder, &mut next_cursor, &mut probe, &row, window);
            }
            return Ok((builder.contribution(), next_cursor, rows_read, true, probe));
        }

        let mut rowid_supported = true;
        let mut statement = match connection.prepare(
            "SELECT m.rowid, m.started_at, m.model_id, m.input_tokens, \
             m.output_tokens, m.reasoning_tokens, m.cache_creation_input_tokens, \
             m.cache_read_input_tokens, s.directory, s.task_type \
             FROM model_usage m LEFT JOIN session s ON s.id = m.session_id \
             WHERE m.started_at >= ?1 ORDER BY m.rowid ASC",
        ) {
            Ok(statement) => statement,
            Err(_) => {
                rowid_supported = false;
                connection
                    .prepare(
                        "SELECT m.started_at, m.model_id, m.input_tokens, m.output_tokens, \
                         m.reasoning_tokens, m.cache_creation_input_tokens, \
                         m.cache_read_input_tokens, s.directory, s.task_type \
                         FROM model_usage m LEFT JOIN session s ON s.id = m.session_id \
                         WHERE m.started_at >= ?1 ORDER BY m.started_at ASC",
                    )
                    .map_err(|_| sqlite_query_error("zcode model_usage query failed"))?
            }
        };
        if rowid_supported {
            let result = statement
                .query_map(rusqlite::params![cutoff_ms], ZCodeRow::read)
                .map_err(|_| sqlite_query_error("zcode model_usage query failed"))?;
            for row in result {
                cancellation.check()?;
                stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
                rows_read = rows_read.saturating_add(1);
                let row = row.map_err(|_| sqlite_query_error("zcode row read failed"))?;
                Self::record_row(&mut builder, &mut next_cursor, &mut probe, &row, window);
            }
        } else {
            let result = statement
                .query_map(rusqlite::params![cutoff_ms], |row| {
                    Ok(ZCodeRow {
                        rowid: None,
                        started_at: row.get(0)?,
                        model: row.get(1)?,
                        input: row.get(2)?,
                        output: row.get(3)?,
                        reasoning: row.get(4)?,
                        cache_creation: row.get(5)?,
                        cache_read: row.get(6)?,
                        directory: row.get(7)?,
                        task_type: row.get(8)?,
                        duration_ms: None,
                        time_to_first_token_ms: None,
                        status: None,
                        provider_id: None,
                    })
                })
                .map_err(|_| sqlite_query_error("zcode model_usage query failed"))?;
            for row in result {
                cancellation.check()?;
                stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
                rows_read = rows_read.saturating_add(1);
                let row = row.map_err(|_| sqlite_query_error("zcode row read failed"))?;
                Self::record_row(&mut builder, &mut next_cursor, &mut probe, &row, window);
            }
        }
        Ok((
            builder.contribution(),
            next_cursor,
            rows_read,
            rowid_supported,
            probe,
        ))
    }

    fn record_row(
        builder: &mut UsageContributionBuilder,
        cursor: &mut SqliteCursor,
        probe: &mut UsageProbe,
        row: &ZCodeRow,
        _window: &CollectionWindow,
    ) {
        if let Some(rowid) = row.rowid {
            cursor.rowid = Some(cursor.rowid.unwrap_or(rowid).max(rowid));
        }
        cursor.timestamp_millis = Some(
            cursor
                .timestamp_millis
                .unwrap_or(row.started_at)
                .max(row.started_at),
        );
        let tokens = row.tokens();
        // C193: 每行 model_usage 都应带用量 (列改名已由 schema 指纹拦截, 这里看取值全零)。
        probe.observe(tokens.is_some());
        let Some(tokens) = tokens else {
            return;
        };
        let project = project_from_zcode(row.directory.clone(), row.task_type.clone());
        record(
            builder,
            row.started_at,
            row.model.as_deref().or(Some("unknown")),
            tokens.input,
            tokens.output,
            tokens.cache_read,
            tokens.cache_creation,
            project.as_deref(),
        );
    }
}

impl SqliteIncrementalAdapter for ZCodeSqliteAdapter {
    fn source_id(&self) -> &'static str {
        "zcode"
    }

    fn schema_fingerprint(&self, connection: &Connection) -> Result<String, SourceScanError> {
        let usage_columns = sqlite_table_columns(connection, "model_usage")?;
        let required_usage = [
            "started_at",
            "model_id",
            "input_tokens",
            "output_tokens",
            "reasoning_tokens",
            "cache_creation_input_tokens",
            "cache_read_input_tokens",
            "session_id",
        ];
        if required_usage
            .iter()
            .any(|name| !usage_columns.iter().any(|(column, _)| column == name))
        {
            return Err(sqlite_schema_error(
                "zcode model_usage columns are incompatible",
            ));
        }
        let session_columns = sqlite_table_columns(connection, "session")?;
        if ["id", "directory", "task_type"]
            .iter()
            .any(|name| !session_columns.iter().any(|(column, _)| column == name))
        {
            return Err(sqlite_schema_error(
                "zcode session columns are incompatible",
            ));
        }
        sqlite_schema_fingerprint(connection, &["model_usage", "session"])
    }

    fn read_full(
        &self,
        connection: &Connection,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
    ) -> Result<SqliteReadResult, SourceScanError> {
        let found = Self::has_rows(connection)?;
        let cutoff_ms = (window.cutoff_ts * 1000.0) as i64;
        let (contribution, cursor, rows_read, rowid_supported, probe) =
            Self::read_and_parse(connection, None, window, cutoff_ms, cancellation, stats)?;
        Ok(SqliteReadResult {
            contribution,
            cursor,
            found,
            rows_read,
            diagnostic: None,
            append_safe: rowid_supported,
            probe,
        })
    }

    fn read_since(
        &self,
        connection: &Connection,
        cursor: &SqliteCursor,
        window: &CollectionWindow,
        cancellation: &CancellationToken,
        stats: &mut ScanStats,
    ) -> Result<SqliteReadResult, SourceScanError> {
        let cutoff_ms = (window.cutoff_ts * 1000.0) as i64;
        let (contribution, cursor, rows_read, _rowid_supported, probe) = Self::read_and_parse(
            connection,
            Some(cursor),
            window,
            cutoff_ms,
            cancellation,
            stats,
        )?;
        Ok(SqliteReadResult {
            contribution,
            cursor,
            found: rows_read > 0,
            rows_read,
            diagnostic: None,
            append_safe: true,
            probe,
        })
    }

    fn merge_delta(
        &self,
        base: &UsageContribution,
        delta: &UsageContribution,
        window: &CollectionWindow,
    ) -> UsageContribution {
        merge_sqlite_contributions(base, delta, window)
    }
}

fn zcode_cache_config<'a>(
    cache: ScanCache<'a>,
    window: &CollectionWindow,
) -> SqliteCacheConfig<'a> {
    SqliteCacheConfig {
        cache,
        source_id: "zcode".to_owned(),
        parser_version: 1,
        window: window.clone(),
    }
}

pub fn scan_zcode_cached<'a>(
    path: &Path,
    window: &CollectionWindow,
    cache: impl Into<ScanCache<'a>>,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    let cache = cache.into();
    let mut scan = scan_sqlite_cached(
        path,
        &zcode_cache_config(cache, window),
        &ZCodeSqliteAdapter,
        cancellation,
    )?;
    // Request rows are a side-channel: the aggregate cache stays the source of
    // truth for usage; a failed request read only removes ZCode detail rows.
    match scan_zcode_requests_cached(path, window, cache, cancellation) {
        Ok(requests) => scan.requests = requests,
        // C257: 取消/超时是 Runtime 错误，必须向上传播，不能降级成「读取失败」提示。
        Err(SourceScanError::Runtime(error)) => return Err(error.into()),
        Err(SourceScanError::Io(_)) => {
            let notice = scan.notice.take().unwrap_or_default();
            scan.notice = Some(if notice.is_empty() {
                "ZCode 请求日志读取失败，本轮仅保留聚合用量".to_owned()
            } else {
                format!("{notice}；ZCode 请求日志读取失败，本轮仅保留聚合用量")
            });
        }
    }
    Ok(scan)
}

/// 上次交出请求行时的来源状态 (C316 / C317)。请求行本身保存在请求日志里, 这里只留读取位置。
#[derive(Debug, Serialize, Deserialize)]
struct ZCodeRequestState {
    revision: String,
    signature: SqliteSignature,
    /// 保留期内的请求数, 含超出单来源上限而未交出的。续读时只加新增行, 当天过期的行到
    /// 每日校准时才减去: 该数只用于说明文案。
    total: usize,
    /// 续读位置; 结构不支持续读 (没有 `status` 列) 或库内无行时为空。
    position: Option<ZCodeRequestPosition>,
}

#[derive(Debug, Serialize, Deserialize)]
struct ZCodeRequestPosition {
    /// 可选列的投影; 列有增减时须全量重读。
    projection: String,
    /// `model_usage` 总行数与末行 (rowid, started_at): 三者用来发现删除、替换与 rowid 重排。
    rows: i64,
    last_rowid: i64,
    last_started_at: i64,
    /// 仍为 `running` 的行: 完成时原地更新, rowid 不变。
    running: Vec<i64>,
}

const ZCODE_REQUEST_SCOPE: &str = "zcode-requests";
/// 请求行口径版本; 字段映射变化时递增, 令已保存的版本失配并重新取全量。
const ZCODE_REQUEST_PARSER: &str = "zcode-requests/5";
/// 续读时重新读取的末尾行数: 行在完成后短时间内仍可能补写计时。更早的改动由每日校准补上。
const ZCODE_REQUEST_OVERLAP: i64 = 500;

fn scan_zcode_requests_cached(
    path: &Path,
    window: &CollectionWindow,
    cache: ScanCache<'_>,
    cancellation: &CancellationToken,
) -> Result<RequestRows, SourceScanError> {
    if !path.is_file() || cache.requests == RequestDemand::Skip {
        return Ok(RequestRows::default());
    }
    let key = format!("{:x}", Sha256::digest(path.to_string_lossy().as_bytes()));
    // 签名先于读取取得: 读取期间的写入会让下一轮签名不同而重读, 不会漏行。
    let signature = SqliteSignature::from_path(path).ok();
    let revision = signature.as_ref().map(|signature| {
        let mut inputs = SnapshotInputs::new(ZCODE_REQUEST_SCOPE, ZCODE_REQUEST_PARSER, window);
        inputs.path(path);
        signature.describe(&mut inputs);
        inputs.finish().into_identity()
    });
    let mut store = ScanStore::open(cache.root, &mut ScanStats::default());
    // 请求日志停在哪个版本, 就只能从那个版本的状态续读。
    let previous = match cache.requests {
        RequestDemand::Since(known) => {
            match store.load_json::<ZCodeRequestState>(ZCODE_REQUEST_SCOPE, &key) {
                CacheLoad::Entry(state) if state.revision == known => Some(state),
                _ => None,
            }
        }
        RequestDemand::All | RequestDemand::Skip => None,
    };
    if let Some(state) = &previous {
        if Some(&state.revision) == revision.as_ref() {
            return Ok(RequestRows {
                rows: Vec::new(),
                truncated: truncated_requests(state.total),
                base: Some(state.revision.clone()),
                revision,
            });
        }
    }
    let reader = ZCodeRequestReader::open(path, window, cancellation)?;
    let delta = match (&previous, &signature) {
        (Some(state), Some(signature)) => reader.read_since(state, signature)?,
        _ => None,
    };
    let (mut requests, total, position) = match delta {
        Some(delta) => delta,
        None => reader.read_all()?,
    };
    if let (Some(revision), Some(signature)) = (revision, signature) {
        let state = ZCodeRequestState {
            revision: revision.clone(),
            signature,
            total,
            position,
        };
        // 存不下状态只影响下一轮是否重读, 不改本轮结果; 此时不声明版本。
        if store
            .save_json(ZCODE_REQUEST_SCOPE, &key, &state, cancellation)
            .is_ok()
        {
            requests.revision = Some(revision);
        }
    }
    Ok(requests)
}

fn truncated_requests(total: usize) -> usize {
    total.saturating_sub(REQUEST_LOG_MAX_PER_SOURCE)
}

/// 请求行、保留期内的请求数与下一轮的续读位置。
type ZCodeRequestRead = (RequestRows, usize, Option<ZCodeRequestPosition>);

/// 读取过程中的累积。
struct ZCodeRequestRows {
    requests: RequestRowCollector,
    running: Vec<i64>,
    /// 大于该 rowid 的行计入 `added`。
    known_rowid: i64,
    added: usize,
}

struct ZCodeRequestReader<'a> {
    connection: Connection,
    columns: ZCodeOptionalColumns,
    window: &'a CollectionWindow,
    cancellation: &'a CancellationToken,
}

impl<'a> ZCodeRequestReader<'a> {
    fn open(
        path: &Path,
        window: &'a CollectionWindow,
        cancellation: &'a CancellationToken,
    ) -> Result<Self, SourceScanError> {
        // C257/C286: 统一走 collector_sqlite::open_read_only，避免瞬时锁冲突被误报为读取失败。
        let connection =
            collector_sqlite::open_read_only(path, std::time::Duration::from_millis(250))
                .map_err(|_| sqlite_query_error("zcode request log open failed"))?;
        // 行与续读位置取自同一个读快照; 只读连接, 关闭时随连接结束。
        connection
            .execute_batch("BEGIN")
            .map_err(|_| sqlite_query_error("zcode request log open failed"))?;
        let columns = ZCodeOptionalColumns::detect(&connection)?;
        Ok(Self {
            connection,
            columns,
            window,
            cancellation,
        })
    }

    fn rows_after(&self, known_rowid: i64) -> ZCodeRequestRows {
        ZCodeRequestRows {
            // Same bounded, newest-first collector (and truncation count) as every
            // other source.
            requests: RequestRowCollector::new(self.window.now.timestamp_millis()),
            running: Vec::new(),
            known_rowid,
            added: 0,
        }
    }

    fn read_all(&self) -> Result<ZCodeRequestRead, SourceScanError> {
        let mut rows = self.rows_after(i64::MIN);
        self.read("m.started_at >= ?1 AND ?2 IS NULL", None, &mut rows)?;
        let position = self.position(rows.running)?;
        Ok((rows.requests.finish(), rows.added, position))
    }

    /// 只读 `state` 之后的变化: 新增行、末尾重叠行与当时未完成的行。
    /// 库被替换、有行被删除或结构变化时返回 `None`, 由调用方全量读取。
    ///
    /// 超出单来源上限后仍可续读: 全量读取交出的是最新的若干行, 而更早的行此前已写入请求日志,
    /// 写入从不删除, 两种读法得到的库相同。
    fn read_since(
        &self,
        state: &ZCodeRequestState,
        signature: &SqliteSignature,
    ) -> Result<Option<ZCodeRequestRead>, SourceScanError> {
        let Some(previous) = &state.position else {
            return Ok(None);
        };
        let same_file = state.signature.device == signature.device
            && state.signature.inode == signature.inode
            && signature.change_counter >= state.signature.change_counter;
        if !same_file || previous.projection != self.columns.projection() {
            return Ok(None);
        }
        let added = self.count("WHERE rowid > ?1", Some(previous.last_rowid))?;
        let kept = self.count("", None)? - added;
        let last_started_at = self.started_at(previous.last_rowid)?;
        if kept != previous.rows || last_started_at != Some(previous.last_started_at) {
            return Ok(None);
        }

        let mut rows = self.rows_after(previous.last_rowid);
        let overlap = previous.last_rowid.saturating_sub(ZCODE_REQUEST_OVERLAP);
        // `+` 让查询按 rowid 定位, 不走 started_at 索引扫整个保留期。
        self.read(
            "+m.started_at >= ?1 AND m.rowid > ?2",
            Some(overlap),
            &mut rows,
        )?;
        for rowid in previous.running.iter().filter(|rowid| **rowid <= overlap) {
            self.read(
                "+m.started_at >= ?1 AND m.rowid = ?2",
                Some(*rowid),
                &mut rows,
            )?;
        }
        let total = state.total + rows.added;
        let position = self.position(rows.running)?;
        let mut requests = rows.requests.finish();
        requests.truncated = truncated_requests(total);
        requests.base = Some(state.revision.clone());
        Ok(Some((requests, total, position)))
    }

    fn read(
        &self,
        condition: &str,
        rowid: Option<i64>,
        rows: &mut ZCodeRequestRows,
    ) -> Result<(), SourceScanError> {
        let query = format!(
            "SELECT m.rowid, m.started_at, m.model_id, m.input_tokens, \
             m.output_tokens, m.reasoning_tokens, m.cache_creation_input_tokens, \
             m.cache_read_input_tokens, s.directory, s.task_type, {} \
             FROM model_usage m LEFT JOIN session s ON s.id = m.session_id \
             WHERE {condition}",
            self.columns.projection()
        );
        let mut statement = self
            .connection
            .prepare(&query)
            .map_err(|_| sqlite_schema_error("zcode request log schema is incompatible"))?;
        let cutoff = request_log_cutoff_millis(self.window.now.timestamp_millis());
        let found = statement
            .query_map(rusqlite::params![cutoff, rowid], ZCodeRow::read_request)
            .map_err(|_| sqlite_query_error("zcode request log query failed"))?;
        for row in found {
            self.cancellation.check()?;
            let row = row.map_err(|_| sqlite_query_error("zcode request log row read failed"))?;
            if row.status.as_deref() == Some("running") {
                rows.running.extend(row.rowid);
            }
            let (Some(tokens), Some(rowid)) = (row.tokens(), row.rowid) else {
                continue;
            };
            rows.added += usize::from(rowid > rows.known_rowid);
            rows.requests.push(RequestRecord {
                key: super::request_key("zcode-request", &rowid.to_string()),
                timestamp_millis: row.started_at,
                model: row.model.clone(),
                raw_model: row.model.clone(),
                provider_id: row.provider_id.clone(),
                project: project_from_zcode(row.directory.clone(), row.task_type.clone()),
                input: tokens.input,
                output: tokens.output,
                cache_read: tokens.cache_read,
                cache_creation: tokens.cache_creation,
                cache_creation_1h: 0,
                fidelity: "exact".to_owned(),
                timing: row.timing(),
            });
        }
        Ok(())
    }

    fn position(&self, running: Vec<i64>) -> Result<Option<ZCodeRequestPosition>, SourceScanError> {
        // 没有 status 列就无从得知哪些行还会更新, 不续读。
        if !self.columns.status {
            return Ok(None);
        }
        let last_rowid: Option<i64> = self
            .connection
            .query_row("SELECT MAX(rowid) FROM model_usage", [], |row| row.get(0))
            .map_err(|_| sqlite_query_error("zcode request log query failed"))?;
        let Some(last_rowid) = last_rowid else {
            return Ok(None);
        };
        let Some(last_started_at) = self.started_at(last_rowid)? else {
            return Ok(None);
        };
        Ok(Some(ZCodeRequestPosition {
            projection: self.columns.projection(),
            rows: self.count("", None)?,
            last_rowid,
            last_started_at,
            running,
        }))
    }

    fn count(&self, condition: &str, rowid: Option<i64>) -> Result<i64, SourceScanError> {
        let query = format!("SELECT COUNT(*) FROM model_usage {condition}");
        self.connection
            .query_row(&query, rusqlite::params_from_iter(rowid), |row| row.get(0))
            .map_err(|_| sqlite_query_error("zcode request log query failed"))
    }

    fn started_at(&self, rowid: i64) -> Result<Option<i64>, SourceScanError> {
        self.connection
            .query_row(
                "SELECT started_at FROM model_usage WHERE rowid = ?1",
                [rowid],
                |row| row.get(0),
            )
            .optional()
            .map_err(|_| sqlite_query_error("zcode request log query failed"))
    }
}

#[cfg(test)]
pub(crate) fn scan_opencode(path: &Path, window: &CollectionWindow) -> SourceScan {
    scan_opencode_with_cancellation(path, window, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

#[cfg(test)]
pub(crate) fn scan_opencode_with_cancellation(
    path: &Path,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    cancellation.check()?;
    if !path.is_file() {
        return Ok(SourceScan::empty(window));
    }
    let connection = match open_read_only(path) {
        Ok(connection) => connection,
        Err(_) => return Ok(sqlite_error(window, "本机 opencode 数据库暂不可读")),
    };
    let any_message = match connection.query_row("SELECT 1 FROM message LIMIT 1", [], |row| {
        row.get::<_, i64>(0)
    }) {
        Ok(_) => true,
        Err(rusqlite::Error::QueryReturnedNoRows) => false,
        Err(_) => return Ok(sqlite_error(window, "本机 opencode 数据库 schema 不兼容")),
    };
    if !any_message {
        return Ok(SourceScan::empty(window));
    }
    // 行数超上限时按 rowid DESC 截断, 保留最新插入的消息 (rowid 随追加单调递增);
    // WITHOUT ROWID 表不支持该排序时回退旧行为 (无序全量前 N 行), 不把兼容性变成报错.
    let mut statement = match connection
        .prepare("SELECT data FROM message WHERE data LIKE '%tokens%' ORDER BY rowid ASC")
        .or_else(|_| connection.prepare("SELECT data FROM message WHERE data LIKE '%tokens%'"))
    {
        Ok(statement) => statement,
        Err(_) => return Ok(sqlite_error(window, "本机 opencode 数据库 schema 不兼容")),
    };
    let mut builder = UsageContributionBuilder::new(window.clone());
    let mut stats = ScanStats::default();
    let rows = match statement.query_map([], |row| row.get::<_, String>(0)) {
        Ok(rows) => rows,
        Err(_) => return Ok(sqlite_error(window, "本机 opencode 数据库查询失败")),
    };
    // T26: 不设行数上限, 逐行流式聚合 (按 rowid 升序, 保持模型出现顺序).
    for row in rows {
        cancellation.check()?;
        stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
        let Ok(data) = row else { continue };
        let Ok(value) = serde_json::from_str::<Value>(&data) else {
            stats.malformed_lines = stats.malformed_lines.saturating_add(1);
            continue;
        };
        stats.json_lines_parsed = stats.json_lines_parsed.saturating_add(1);
        if value.get("role").and_then(Value::as_str) != Some("assistant") {
            continue;
        }
        let tokens = value.get("tokens").unwrap_or(&Value::Null);
        let Some(created) =
            timestamp_number(value.get("time").and_then(|value| value.get("created")))
        else {
            continue;
        };
        if created < (window.cutoff_ts * 1000.0) as i64 {
            continue;
        }
        let cache = tokens.get("cache").unwrap_or(&Value::Null);
        record(
            &mut builder,
            created,
            value
                .get("modelID")
                .and_then(Value::as_str)
                .or(Some("opencode")),
            number_u64(tokens.get("input")),
            number_u64(tokens.get("output")).saturating_add(number_u64(tokens.get("reasoning"))),
            number_u64(cache.get("read")),
            number_u64(cache.get("write")),
            None,
        );
        stats.usage_records = stats.usage_records.saturating_add(1);
    }
    Ok(finish(window, builder, stats, true))
}

#[cfg(test)]
pub(crate) fn scan_zcode(path: &Path, window: &CollectionWindow) -> SourceScan {
    scan_zcode_with_cancellation(path, window, &CancellationToken::new())
        .unwrap_or_else(|_| SourceScan::empty(window))
}

#[cfg(test)]
pub(crate) fn scan_zcode_with_cancellation(
    path: &Path,
    window: &CollectionWindow,
    cancellation: &CancellationToken,
) -> Result<SourceScan, SourceScanError> {
    cancellation.check()?;
    if !path.is_file() {
        return Ok(SourceScan::empty(window));
    }
    let connection = match open_read_only(path) {
        Ok(connection) => connection,
        Err(error) => {
            return Ok(sqlite_error(
                window,
                &format!("本机 zcode 数据库暂不可读: {error}"),
            ))
        }
    };
    let any_usage = match connection.query_row("SELECT 1 FROM model_usage LIMIT 1", [], |row| {
        row.get::<_, i64>(0)
    }) {
        Ok(_) => true,
        Err(rusqlite::Error::QueryReturnedNoRows) => false,
        Err(error) => {
            return Ok(sqlite_error(
                window,
                &format!("本机 zcode 数据库 schema 不兼容: {error}"),
            ))
        }
    };
    if !any_usage {
        return Ok(SourceScan::empty(window));
    }
    let mut statement = match connection.prepare(
        "SELECT m.started_at, m.model_id, m.input_tokens, m.output_tokens, \
         m.reasoning_tokens, m.cache_creation_input_tokens, m.cache_read_input_tokens, \
         s.directory, s.task_type FROM model_usage m LEFT JOIN session s ON s.id = m.session_id \
         WHERE m.started_at >= ?1 ORDER BY m.started_at ASC",
    ) {
        Ok(statement) => statement,
        Err(error) => {
            return Ok(sqlite_error(
                window,
                &format!("本机 zcode 数据库 schema 不兼容: {error}"),
            ))
        }
    };
    let mut builder = UsageContributionBuilder::new(window.clone());
    let mut stats = ScanStats::default();
    let cutoff_ms = (window.cutoff_ts * 1000.0) as i64;
    // T26: 不设行数上限, 按时间升序逐行流式聚合.
    let rows = match statement.query_map(rusqlite::params![cutoff_ms], |row| {
        Ok((
            row.get::<_, i64>(0)?,
            row.get::<_, Option<String>>(1)?,
            row.get::<_, Option<i64>>(2)?,
            row.get::<_, Option<i64>>(3)?,
            row.get::<_, Option<i64>>(4)?,
            row.get::<_, Option<i64>>(5)?,
            row.get::<_, Option<i64>>(6)?,
            row.get::<_, Option<String>>(7)?,
            row.get::<_, Option<String>>(8)?,
        ))
    }) {
        Ok(rows) => rows,
        Err(error) => {
            return Ok(sqlite_error(
                window,
                &format!("本机 zcode 数据库查询失败: {error}"),
            ))
        }
    };
    for row in rows {
        cancellation.check()?;
        stats.sqlite_rows_read = stats.sqlite_rows_read.saturating_add(1);
        let Ok((
            started_at,
            model,
            input,
            output,
            reasoning,
            cache_creation,
            cache_read,
            directory,
            task_type,
        )) = row
        else {
            continue;
        };
        let input = u64::try_from(input.unwrap_or(0)).unwrap_or(0);
        let output = u64::try_from(output.unwrap_or(0)).unwrap_or(0);
        let reasoning = u64::try_from(reasoning.unwrap_or(0)).unwrap_or(0);
        let cache_creation = u64::try_from(cache_creation.unwrap_or(0)).unwrap_or(0);
        let cache_read = u64::try_from(cache_read.unwrap_or(0)).unwrap_or(0);
        if input == 0 && output == 0 && reasoning == 0 && cache_creation == 0 && cache_read == 0 {
            continue;
        }
        let project = project_from_zcode(directory, task_type);
        record(
            &mut builder,
            started_at,
            model.as_deref().or(Some("unknown")),
            input
                .saturating_sub(cache_read)
                .saturating_sub(cache_creation),
            output.saturating_add(reasoning),
            cache_read,
            cache_creation,
            project.as_deref(),
        );
        stats.usage_records = stats.usage_records.saturating_add(1);
    }
    Ok(finish(window, builder, stats, true))
}
