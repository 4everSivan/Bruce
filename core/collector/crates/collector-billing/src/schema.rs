#![deny(unsafe_code)]

//! `billing-ledger-v1.sqlite` Schema v1 定义 (design/18 R3.2)。

pub(crate) const SCHEMA_VERSION: i64 = 1;

pub(crate) const SCHEMA_SQL: &str = r#"
CREATE TABLE IF NOT EXISTS balance_snapshots (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    provider_id TEXT NOT NULL,
    account_id TEXT NOT NULL,
    observed_at TEXT NOT NULL,
    month TEXT NOT NULL,
    balance REAL NOT NULL,
    currency TEXT NOT NULL,
    UNIQUE(provider_id, account_id, observed_at)
);
CREATE INDEX IF NOT EXISTS idx_balance_snap_lookup
    ON balance_snapshots (provider_id, account_id, observed_at DESC);

CREATE TABLE IF NOT EXISTS balance_ledger_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    provider_id TEXT NOT NULL,
    account_id TEXT NOT NULL,
    occurred_at TEXT NOT NULL,
    month TEXT NOT NULL,
    kind TEXT NOT NULL,
    delta REAL NOT NULL,
    balance_after REAL,
    currency TEXT NOT NULL,
    note TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_balance_events_month
    ON balance_ledger_events (month, provider_id, occurred_at DESC);

CREATE TABLE IF NOT EXISTS monthly_plan_snapshots (
    month TEXT NOT NULL,
    vendor_id TEXT NOT NULL,
    tier_id TEXT NOT NULL,
    cycle TEXT NOT NULL,
    account_count INTEGER NOT NULL DEFAULT 1,
    unit_price REAL NOT NULL,
    currency TEXT NOT NULL,
    included INTEGER NOT NULL,
    auto_detected INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    PRIMARY KEY (month, vendor_id)
);
"#;
