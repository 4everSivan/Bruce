#![deny(unsafe_code)]

//! Request-log schema v3, migration and entry model (design/17 §4.2.1).

use collector_domain::TimingSource;
use rusqlite::Connection;
use serde::{Deserialize, Serialize};
use std::time::Duration;

use crate::error::RequestLogError;

pub(crate) const SCHEMA_VERSION: i64 = 3;
pub(crate) const LEGACY_SCHEMA_VERSION_V2: i64 = 2;
pub(crate) const LEGACY_SCHEMA_VERSION_V1: i64 = 1;
pub(crate) const BUSY_TIMEOUT: Duration = Duration::from_secs(3);

pub(crate) const SCHEMA_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS request_log (
    agent_id            TEXT NOT NULL,
    request_key         TEXT NOT NULL,
    occurred_at         INTEGER NOT NULL,
    model               TEXT,
    raw_model           TEXT,
    provider_id         TEXT,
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
    /// Source-recorded provider routing/config identifier; `None` when absent
    /// or rejected by [`collector_domain::normalize_provider_id`].
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub provider_id: Option<String>,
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
            provider_id: None,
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

pub(crate) fn schema_version(connection: &Connection) -> Result<i64, RequestLogError> {
    Ok(connection.query_row("PRAGMA user_version", [], |row| row.get(0))?)
}

/// Create or migrate the schema inside a single `BEGIN IMMEDIATE` transaction.
/// Version is re-read after taking the write lock so concurrent openers cannot
/// run the non-idempotent `ALTER TABLE` twice.
///
/// Returns `(schema_version, migrated)`, where `migrated` is true when the
/// database came from v1 or v2 and must therefore be replayed to backfill
/// `provider_id` (and `timing_source` for v1).
pub(crate) fn ensure_schema(connection: &Connection) -> Result<(i64, bool), RequestLogError> {
    let transaction =
        rusqlite::Transaction::new_unchecked(connection, rusqlite::TransactionBehavior::Immediate)?;
    let version: i64 = transaction.query_row("PRAGMA user_version", [], |row| row.get(0))?;
    let (next, migrated) = match version {
        0 => {
            transaction.execute_batch(SCHEMA_SQL)?;
            (SCHEMA_VERSION, false)
        }
        LEGACY_SCHEMA_VERSION_V1 => {
            transaction.execute_batch("ALTER TABLE request_log ADD COLUMN timing_source TEXT")?;
            transaction.execute_batch("ALTER TABLE request_log ADD COLUMN provider_id TEXT")?;
            (SCHEMA_VERSION, true)
        }
        LEGACY_SCHEMA_VERSION_V2 => {
            transaction.execute_batch("ALTER TABLE request_log ADD COLUMN provider_id TEXT")?;
            (SCHEMA_VERSION, true)
        }
        SCHEMA_VERSION => (SCHEMA_VERSION, false),
        other => return Err(RequestLogError::UnsupportedSchema(other)),
    };
    if next != version {
        transaction.pragma_update(None, "user_version", next)?;
    }
    transaction.commit()?;
    Ok((next, migrated))
}
