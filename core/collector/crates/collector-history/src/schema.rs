//! 台账 schema 版本、建表 / 清理 SQL 与跨模块共享的常量。

/// 台账 schema 版本, 写入 SQLite 的 `PRAGMA user_version`。
/// v1 (T26); v2 (C199): `agent_state.derivation_version` 记录各 agent 写入时的派生口径版本;
/// v3 (T51): `agent_state.timezone` 与 `needs_timezone_rebase` 记录 IANA 时区与重基标记;
/// v4 (C340): 增量增加 `agent_unit` 与 `agent_legacy_*` 表以按贡献身份守恒、去重与跨时区无损重投影;
/// v5 (C340): 补齐已有 v4 台账的 `agent_state.legacy_timezone` 增量升级，并新增 `agent_legacy_hour*`
/// 以在 v3 同区升级时无损保留已有的可信今日逐小时归属;
/// v6 (C340): 新增 `agent_legacy_reconcile` 持久化各请求单元已核销日期、金额及待核销状态，
/// 保证顺序无关、幂等及原始证据恢复后可收敛。
pub(crate) const SCHEMA_VERSION: i64 = 6;
/// C199 之前的口径视为版本 1: v1 → v2 迁移把既有 agent 记为 1, 升级本身不触发修正。
pub const BASELINE_DERIVATION_VERSION: u32 = 1;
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
    needs_timezone_rebase INTEGER NOT NULL DEFAULT 0,
    legacy_timezone TEXT
);
CREATE INDEX IF NOT EXISTS idx_agent_day_date ON agent_day (date);
CREATE INDEX IF NOT EXISTS idx_agent_day_model_date ON agent_day_model (date);
CREATE INDEX IF NOT EXISTS idx_agent_month_model_month ON agent_month_model (month);
CREATE INDEX IF NOT EXISTS idx_agent_today_model_date ON agent_today_model (date);
CREATE INDEX IF NOT EXISTS idx_agent_hour_date ON agent_hour (date);
CREATE INDEX IF NOT EXISTS idx_agent_hour_model_date ON agent_hour_model (date);
CREATE INDEX IF NOT EXISTS idx_agent_project_date ON agent_project (date);
CREATE TABLE IF NOT EXISTS agent_unit (
    agent_id TEXT NOT NULL,
    unit_key TEXT NOT NULL,
    timestamp_millis INTEGER NOT NULL,
    model TEXT NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, unit_key)
);
CREATE TABLE IF NOT EXISTS agent_legacy_day (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (agent_id, date)
);
CREATE TABLE IF NOT EXISTS agent_legacy_day_model (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, date, model)
);
CREATE TABLE IF NOT EXISTS agent_legacy_month_model (
    agent_id TEXT NOT NULL,
    month TEXT NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, month, model)
);
CREATE TABLE IF NOT EXISTS agent_legacy_hour (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    hour INTEGER NOT NULL,
    total INTEGER NOT NULL,
    PRIMARY KEY (agent_id, date, hour)
);
CREATE TABLE IF NOT EXISTS agent_legacy_hour_model (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    hour INTEGER NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, date, hour, model)
);
CREATE TABLE IF NOT EXISTS agent_legacy_reconcile (
    agent_id TEXT NOT NULL,
    unit_key TEXT NOT NULL,
    model TEXT NOT NULL,
    primary_date TEXT NOT NULL,
    primary_bucket_json TEXT NOT NULL,
    shadow_date TEXT,
    shadow_bucket_json TEXT,
    pending_shadow INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (agent_id, unit_key)
);
CREATE INDEX IF NOT EXISTS idx_agent_unit_agent ON agent_unit (agent_id);
"#;

/// C340: v3 → v4 仅增量建表（绝不删除、清空或重置既有 v3 历史表）。
pub(crate) const SCHEMA_V4_TABLES_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS agent_unit (
    agent_id TEXT NOT NULL,
    unit_key TEXT NOT NULL,
    timestamp_millis INTEGER NOT NULL,
    model TEXT NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, unit_key)
);
CREATE TABLE IF NOT EXISTS agent_legacy_day (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (agent_id, date)
);
CREATE TABLE IF NOT EXISTS agent_legacy_day_model (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, date, model)
);
CREATE TABLE IF NOT EXISTS agent_legacy_month_model (
    agent_id TEXT NOT NULL,
    month TEXT NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, month, model)
);
CREATE INDEX IF NOT EXISTS idx_agent_unit_agent ON agent_unit (agent_id);
"#;

/// C340 (P0-01 / P1-02): v4 → v5 增量建表，保存 v3 迁入的可信今日小时残量。
pub(crate) const SCHEMA_V5_TABLES_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS agent_legacy_hour (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    hour INTEGER NOT NULL,
    total INTEGER NOT NULL,
    PRIMARY KEY (agent_id, date, hour)
);
CREATE TABLE IF NOT EXISTS agent_legacy_hour_model (
    agent_id TEXT NOT NULL,
    date TEXT NOT NULL,
    hour INTEGER NOT NULL,
    model TEXT NOT NULL,
    ordinal INTEGER NOT NULL,
    total INTEGER NOT NULL,
    bucket_json TEXT NOT NULL,
    PRIMARY KEY (agent_id, date, hour, model)
);
"#;

/// C340 (P0-04): v5 → v6 增量建表，持久化各贡献单元已核销日期、金额与待核销状态。
pub(crate) const SCHEMA_V6_TABLES_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS agent_legacy_reconcile (
    agent_id TEXT NOT NULL,
    unit_key TEXT NOT NULL,
    model TEXT NOT NULL,
    primary_date TEXT NOT NULL,
    primary_bucket_json TEXT NOT NULL,
    shadow_date TEXT,
    shadow_bucket_json TEXT,
    pending_shadow INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (agent_id, unit_key)
);
"#;

/// 每轮 merge 末尾清理的临时表 (昨日及更早的行只保留当日)。
pub(crate) const TEMP_CLEANUP_SQL: &[&str] = &[
    "DELETE FROM agent_today_model WHERE date < ?1",
    "DELETE FROM agent_hour WHERE date < ?1",
    "DELETE FROM agent_hour_model WHERE date < ?1",
    "DELETE FROM agent_project WHERE date < ?1",
    "DELETE FROM agent_legacy_hour WHERE date < ?1",
    "DELETE FROM agent_legacy_hour_model WHERE date < ?1",
];
