//! 台账 schema 版本、建表 / 清理 SQL 与跨模块共享的常量。

use std::time::Duration;

/// 台账 schema 版本, 写入 SQLite 的 `PRAGMA user_version`。
/// v1 (T26); v2 (C199): `agent_state.derivation_version` 记录各 agent 写入时的派生口径版本;
/// v3 (T51): `agent_state.timezone` 与 `needs_timezone_rebase` 记录 IANA 时区与重基标记。
pub(crate) const SCHEMA_VERSION: i64 = 3;
/// C199 之前的口径视为版本 1: v1 → v2 迁移把既有 agent 记为 1, 升级本身不触发修正。
pub const BASELINE_DERIVATION_VERSION: u32 = 1;
/// SQLITE_BUSY 等待上限 (design §7.3: `SQLITE_BUSY` 超时不得阻塞刷新)。
pub(crate) const BUSY_TIMEOUT: Duration = Duration::from_secs(3);
pub(crate) const HOURS_PER_DAY: usize = 24;

pub(crate) const SCHEMA_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS agent_day (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (agent_id, date)
);
CREATE TABLE IF NOT EXISTS agent_day_model (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, date, model)
);
CREATE TABLE IF NOT EXISTS agent_month_model (
    agent_id TEXT NOT NULL,
    month TEXT NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, month, model)
);
CREATE TABLE IF NOT EXISTS agent_today_model (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, date, model)
);
CREATE TABLE IF NOT EXISTS agent_hour (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    hour INTEGER NOT NULL,
    total INTEGER NOT NULL,
    PRIMARY KEY (agent_id, date, hour)
);
CREATE TABLE IF NOT EXISTS agent_hour_model (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    hour INTEGER NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, date, hour, model)
);
CREATE TABLE IF NOT EXISTS agent_project (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    project TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    PRIMARY KEY (agent_id, date, project)
);
CREATE TABLE IF NOT EXISTS agent_state (
    agent_id TEXT PRIMARY KEY,
    last_scan_at TEXT,
    last_found_at TEXT,
    derivation_version INTEGER NOT NULL DEFAULT 1,
    timezone TEXT,
    needs_timezone_rebase INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_agent_day_date ON agent_day (date);
CREATE INDEX IF NOT EXISTS idx_agent_day_model_date ON agent_day_model (date);
CREATE INDEX IF NOT EXISTS idx_agent_month_model_month ON agent_month_model (month);
CREATE INDEX IF NOT EXISTS idx_agent_today_model_date ON agent_today_model (date);
CREATE INDEX IF NOT EXISTS idx_agent_hour_date ON agent_hour (date);
CREATE INDEX IF NOT EXISTS idx_agent_hour_model_date ON agent_hour_model (date);
CREATE INDEX IF NOT EXISTS idx_agent_project_date ON agent_project (date);
"#;

/// 每轮 merge 末尾清理的临时表 (昨日及更早的行只保留当日)。
pub(crate) const TEMP_CLEANUP_SQL: &[&str] = &[
    "DELETE FROM agent_today_model WHERE date < ?1",
    "DELETE FROM agent_hour WHERE date < ?1",
    "DELETE FROM agent_hour_model WHERE date < ?1",
    "DELETE FROM agent_project WHERE date < ?1",
];
