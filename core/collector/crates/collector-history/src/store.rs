//! `HistoryStore` 的打开、schema 初始化与并发安全迁移（C286 收敛至 `collector-sqlite`）。

use crate::error::HistoryError;
use crate::schema::{
    BASELINE_DERIVATION_VERSION, SCHEMA_SQL, SCHEMA_V4_TABLES_SQL, SCHEMA_V5_TABLES_SQL,
    SCHEMA_V6_TABLES_SQL, SCHEMA_VERSION,
};
use collector_domain::parse_rfc3339_offset_seconds;
use collector_sqlite::{
    open_in_memory, open_owned_wal, run_immediate_migration, DEFAULT_BUSY_TIMEOUT,
};
use rusqlite::{params, Connection, Transaction};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

/// Bruce 自有的用量历史台账 (不可再生资产, 归 collector 独占写)。
pub struct HistoryStore {
    pub(crate) connection: Connection,
}

impl HistoryStore {
    /// 打开 (必要时创建) 磁盘台账: 经 `collector-sqlite` 统一建父目录 (unix 0700)、
    /// 并发安全 WAL 升级、`busy_timeout` 3s 与 RAII 事务 schema 迁移。
    pub fn open(path: &Path) -> Result<Self, HistoryError> {
        let connection = open_owned_wal(path, DEFAULT_BUSY_TIMEOUT)?;
        let store = Self { connection };
        store.ensure_schema()?;
        Ok(store)
    }

    /// 测试用内存台账 (同样建 schema, 不涉及文件权限 / WAL)。
    pub fn open_in_memory() -> Result<Self, HistoryError> {
        let connection = open_in_memory(DEFAULT_BUSY_TIMEOUT)?;
        let store = Self { connection };
        store.ensure_schema()?;
        Ok(store)
    }

    /// C340 (P0-04): 判断该来源是否仍存在待核销的旧版遗留历史行，仅在为真时才需从
    /// `request_log` 读取更新前的请求级证据，稳态热刷新零额外 I/O。
    pub fn agent_has_legacy(&self, agent_id: &str) -> Result<bool, HistoryError> {
        let found: i64 = self.connection.query_row(
            "SELECT EXISTS(SELECT 1 FROM agent_legacy_day WHERE agent_id = ?1)",
            params![agent_id],
            |row| row.get(0),
        )?;
        Ok(found != 0)
    }

    /// C340 (P0-04): 返回当前仍处于 `pending_shadow = 1` 的 `(unit_key, shadow_date)` 列表，
    /// 供应用层在原始 `request_log` 恢复后按需重新拉取请求级证据并完成收敛。
    pub fn pending_legacy_reconcile_scope(
        &self,
        agent_id: &str,
    ) -> Result<Vec<(String, String)>, HistoryError> {
        let mut stmt = self.connection.prepare(
            "SELECT unit_key, shadow_date
             FROM agent_legacy_reconcile
             WHERE agent_id = ?1 AND pending_shadow != 0 AND shadow_date IS NOT NULL",
        )?;
        let rows = stmt.query_map(params![agent_id], |row| Ok((row.get(0)?, row.get(1)?)))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    /// 在单一 `BEGIN IMMEDIATE` RAII 事务内重读 `user_version` 并完成建表或 v1/v2→v3 迁移，
    /// 杜绝并发首开时的 TOCTOU 重复 `ALTER TABLE`（C286）。
    pub(crate) fn ensure_schema(&self) -> Result<(), HistoryError> {
        run_immediate_migration(
            &self.connection,
            DEFAULT_BUSY_TIMEOUT,
            |tx, version| match version {
                0 => {
                    tx.execute_batch(SCHEMA_SQL)?;
                    Ok((SCHEMA_VERSION, ()))
                }
                1 | 2 => {
                    migrate_to_v3(tx, version)?;
                    migrate_to_v4(tx)?;
                    migrate_to_v5(tx)?;
                    migrate_to_v6(tx)?;
                    Ok((SCHEMA_VERSION, ()))
                }
                3 => {
                    migrate_to_v4(tx)?;
                    migrate_to_v5(tx)?;
                    migrate_to_v6(tx)?;
                    Ok((SCHEMA_VERSION, ()))
                }
                4 => {
                    migrate_to_v5(tx)?;
                    migrate_to_v6(tx)?;
                    Ok((SCHEMA_VERSION, ()))
                }
                5 => {
                    migrate_to_v6(tx)?;
                    Ok((SCHEMA_VERSION, ()))
                }
                SCHEMA_VERSION => Ok((SCHEMA_VERSION, ())),
                other => Err(HistoryError::UnsupportedSchema(other)),
            },
        )
    }
}

/// T51: 顺序完成 v1→v2→v3（或 v2→v3）迁移，并按 agent 扫描既有 `agent_day.updated_at`
/// 的 RFC 3339 尾部 UTC 偏移集合：含 ≥2 个不同偏移者置 `needs_timezone_rebase = 1`，
/// 纯单偏移或空表保持 `timezone = NULL` 与 `needs_timezone_rebase = 0`。
fn migrate_to_v3(tx: &Transaction<'_>, from_version: i64) -> Result<(), HistoryError> {
    if from_version == 1 {
        // C199: v1 → v2 只加列; 既有 agent 记为基线版本 1, 升级本身不触发口径修正。
        tx.execute(
            "ALTER TABLE agent_state ADD COLUMN derivation_version INTEGER NOT NULL DEFAULT 1",
            [],
        )?;
    }
    tx.execute("ALTER TABLE agent_state ADD COLUMN timezone TEXT", [])?;
    tx.execute(
        "ALTER TABLE agent_state ADD COLUMN needs_timezone_rebase INTEGER NOT NULL DEFAULT 0",
        [],
    )?;

    let mut offsets_by_agent: BTreeMap<String, BTreeSet<i32>> = BTreeMap::new();
    {
        let mut statement = tx.prepare("SELECT agent_id, updated_at FROM agent_day")?;
        let mut rows = statement.query([])?;
        while let Some(row) = rows.next()? {
            let agent_id: String = row.get(0)?;
            let updated_at: String = row.get(1)?;
            if let Some(offset) = parse_rfc3339_offset_seconds(&updated_at) {
                offsets_by_agent.entry(agent_id).or_default().insert(offset);
            }
        }
    }

    for (agent_id, offsets) in offsets_by_agent {
        if offsets.len() >= 2 {
            tx.execute(
                "INSERT INTO agent_state (
                     agent_id, last_scan_at, last_found_at,
                     derivation_version, timezone, needs_timezone_rebase
                 )
                 VALUES (?1, NULL, NULL, ?2, NULL, 1)
                 ON CONFLICT (agent_id) DO UPDATE SET
                     needs_timezone_rebase = 1",
                params![agent_id, i64::from(BASELINE_DERIVATION_VERSION)],
            )?;
        }
    }

    Ok(())
}

/// C340: v3 → v4 严格无损升级：仅新增 `agent_unit` 与 `agent_legacy_*` 表，并将既有 v3
/// 历史表原样镜像至 `agent_legacy_*` 作为无源历史保底，绝不清空、重置或丢弃已有历史。
fn migrate_to_v4(tx: &Transaction<'_>) -> Result<(), HistoryError> {
    tx.execute_batch(SCHEMA_V4_TABLES_SQL)?;
    tx.execute_batch(
        "INSERT OR IGNORE INTO agent_legacy_day (agent_id, date, total, bucket_json, updated_at)
         SELECT agent_id, date, total, bucket_json, updated_at FROM agent_day;
         INSERT OR IGNORE INTO agent_legacy_day_model (agent_id, date, model, ordinal, total, bucket_json)
         SELECT agent_id, date, model, ordinal, total, bucket_json FROM agent_day_model;
         INSERT OR IGNORE INTO agent_legacy_month_model (agent_id, month, model, ordinal, total, bucket_json)
         SELECT agent_id, month, model, ordinal, total, bucket_json FROM agent_month_model;",
    )?;
    Ok(())
}

/// C340 (P0-01 / P1-02): v4 → v5 严格无损增量升级：
/// 1. 为已有 v4 台账幂等补齐 `agent_state.legacy_timezone` 列并从 `timezone` 回填；
/// 2. 新增 `agent_legacy_hour` / `agent_legacy_hour_model`，并仅对尚未生成 `agent_unit` 的
///    agent 镜像既有 `agent_hour*` 记录（避免对已由 `agent_unit` 投影生成的 v4 小时重复计账）。
fn migrate_to_v5(tx: &Transaction<'_>) -> Result<(), HistoryError> {
    let has_legacy_tz = {
        let mut stmt = tx.prepare("PRAGMA table_info(agent_state)")?;
        let mut rows = stmt.query([])?;
        let mut found = false;
        while let Some(row) = rows.next()? {
            let name: String = row.get(1)?;
            if name == "legacy_timezone" {
                found = true;
                break;
            }
        }
        found
    };
    if !has_legacy_tz {
        tx.execute(
            "ALTER TABLE agent_state ADD COLUMN legacy_timezone TEXT",
            [],
        )?;
    }
    tx.execute(
        "UPDATE agent_state SET legacy_timezone = timezone WHERE timezone IS NOT NULL AND legacy_timezone IS NULL",
        [],
    )?;
    tx.execute_batch(SCHEMA_V5_TABLES_SQL)?;
    tx.execute_batch(
        "INSERT OR IGNORE INTO agent_legacy_hour (agent_id, date, hour, total)
         SELECT h.agent_id, h.date, h.hour, h.total
         FROM agent_hour h
         WHERE NOT EXISTS (SELECT 1 FROM agent_unit u WHERE u.agent_id = h.agent_id);
         INSERT OR IGNORE INTO agent_legacy_hour_model (agent_id, date, hour, model, ordinal, total, bucket_json)
         SELECT hm.agent_id, hm.date, hm.hour, hm.model, hm.ordinal, hm.total, hm.bucket_json
         FROM agent_hour_model hm
         WHERE NOT EXISTS (SELECT 1 FROM agent_unit u WHERE u.agent_id = hm.agent_id);",
    )?;
    Ok(())
}

/// C340 (P0-04): v5 → v6 增量建表 `agent_legacy_reconcile`，保留全部既有历史与核销记录。
fn migrate_to_v6(tx: &Transaction<'_>) -> Result<(), HistoryError> {
    tx.execute_batch(SCHEMA_V6_TABLES_SQL)?;
    Ok(())
}
