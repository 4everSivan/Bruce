//! `HistoryStore` 的打开、schema 初始化与磁盘文件权限收紧。

use crate::error::HistoryError;
use crate::schema::{BASELINE_DERIVATION_VERSION, BUSY_TIMEOUT, SCHEMA_SQL, SCHEMA_VERSION};
use collector_domain::parse_rfc3339_offset_seconds;
use collector_secure_fs::{restrict_database_files, restrict_directory};
use rusqlite::{params, Connection};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

/// Bruce 自有的用量历史台账 (不可再生资产, 归 collector 独占写)。
pub struct HistoryStore {
    pub(crate) connection: Connection,
}

impl HistoryStore {
    /// 打开 (必要时创建) 磁盘台账: 建父目录 (unix 0700)、文件 0600、
    /// WAL、`busy_timeout` 3s, 并确保 schema 版本。
    pub fn open(path: &Path) -> Result<Self, HistoryError> {
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
                // 权限收紧是尽力而为: 父目录可能已存在且不归当前用户所有
                // (如显式指定到共享目录), chmod 失败不得阻断台账可用性。
                restrict_directory(parent);
            }
        }
        let connection = Connection::open(path)?;
        connection.busy_timeout(BUSY_TIMEOUT)?;
        connection.pragma_update(None, "journal_mode", "WAL")?;
        restrict_database_files(path);
        let store = Self { connection };
        store.ensure_schema()?;
        restrict_database_files(path);
        Ok(store)
    }

    /// 测试用内存台账 (同样建 schema, 不涉及文件权限 / WAL)。
    pub fn open_in_memory() -> Result<Self, HistoryError> {
        let connection = Connection::open_in_memory()?;
        connection.busy_timeout(BUSY_TIMEOUT)?;
        let store = Self { connection };
        store.ensure_schema()?;
        Ok(store)
    }

    /// 写后重新收紧主库与 -wal/-shm 权限 (C257)。
    pub(crate) fn restrict_sidecar_files(&self) {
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

    pub(crate) fn ensure_schema(&self) -> Result<(), HistoryError> {
        let version: i64 = self
            .connection
            .query_row("PRAGMA user_version", [], |row| row.get(0))?;
        if version == 0 {
            // C257: 建表与 user_version 原子提交，避免半初始化 schema。
            self.connection.execute_batch(&format!(
                "BEGIN IMMEDIATE;\n{SCHEMA_SQL}\nPRAGMA user_version = {SCHEMA_VERSION};\nCOMMIT;"
            ))?;
            Ok(())
        } else if version == 1 || version == 2 {
            // C199 / T51: v1→v2→v3 或 v2→v3 在单一 BEGIN IMMEDIATE 事务中完成。
            self.connection.execute_batch("BEGIN IMMEDIATE")?;
            match self.migrate_to_v3(version) {
                Ok(()) => {
                    if let Err(error) = self.connection.execute_batch("COMMIT") {
                        let _ = self.connection.execute_batch("ROLLBACK");
                        return Err(error.into());
                    }
                    Ok(())
                }
                Err(error) => {
                    let _ = self.connection.execute_batch("ROLLBACK");
                    Err(error)
                }
            }
        } else if version == SCHEMA_VERSION {
            Ok(())
        } else {
            Err(HistoryError::UnsupportedSchema(version))
        }
    }

    /// T51: 顺序完成 v1→v2→v3（或 v2→v3）迁移，并按 agent 扫描既有 `agent_day.updated_at`
    /// 的 RFC 3339 尾部 UTC 偏移集合：含 ≥2 个不同偏移者置 `needs_timezone_rebase = 1`，
    /// 纯单偏移或空表保持 `timezone = NULL` 与 `needs_timezone_rebase = 0`。
    fn migrate_to_v3(&self, from_version: i64) -> Result<(), HistoryError> {
        if from_version == 1 {
            // C199: v1 → v2 只加列; 既有 agent 记为基线版本 1, 升级本身不触发口径修正。
            self.connection.execute(
                "ALTER TABLE agent_state ADD COLUMN derivation_version INTEGER NOT NULL DEFAULT 1",
                [],
            )?;
        }
        self.connection
            .execute("ALTER TABLE agent_state ADD COLUMN timezone TEXT", [])?;
        self.connection.execute(
            "ALTER TABLE agent_state ADD COLUMN needs_timezone_rebase INTEGER NOT NULL DEFAULT 0",
            [],
        )?;

        let mut offsets_by_agent: BTreeMap<String, BTreeSet<i32>> = BTreeMap::new();
        {
            let mut statement = self
                .connection
                .prepare("SELECT agent_id, updated_at FROM agent_day")?;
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
                self.connection.execute(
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

        self.connection
            .execute_batch(&format!("PRAGMA user_version = {SCHEMA_VERSION};"))?;
        Ok(())
    }
}

// C269: 目录 / 台账文件权限收紧统一走 collector-secure-fs。
