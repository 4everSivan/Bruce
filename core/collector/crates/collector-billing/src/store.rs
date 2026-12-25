#![deny(unsafe_code)]

//! `billing-ledger-v1.sqlite` 连接生命周期与迁移守卫 (R3.1)。

use crate::schema::{SCHEMA_SQL, SCHEMA_VERSION};
use collector_sqlite::{
    open_in_memory, open_owned_wal, open_read_only, run_immediate_migration, schema_version,
    SqliteError, DEFAULT_BUSY_TIMEOUT,
};
use rusqlite::Connection;
use std::fmt;
use std::path::Path;

#[derive(Debug)]
pub enum BillingError {
    SqliteOpen(SqliteError),
    Sqlite(rusqlite::Error),
    UnsupportedSchemaVersion(i64),
    InvalidInput(String),
    Json(serde_json::Error),
}

impl fmt::Display for BillingError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::SqliteOpen(err) => write!(f, "打开账单台账失败: {err}"),
            Self::Sqlite(err) => write!(f, "账单台账 SQLite 错误: {err}"),
            Self::UnsupportedSchemaVersion(v) => {
                write!(
                    f,
                    "账单台账 schema 版本过新 (user_version={v}，当前支持 <={SCHEMA_VERSION})，拒绝覆写"
                )
            }
            Self::InvalidInput(msg) => write!(f, "账单参数无效: {msg}"),
            Self::Json(err) => write!(f, "账单数据 JSON 错误: {err}"),
        }
    }
}

impl std::error::Error for BillingError {}

impl From<SqliteError> for BillingError {
    fn from(value: SqliteError) -> Self {
        Self::SqliteOpen(value)
    }
}

impl From<rusqlite::Error> for BillingError {
    fn from(value: rusqlite::Error) -> Self {
        Self::Sqlite(value)
    }
}

impl From<serde_json::Error> for BillingError {
    fn from(value: serde_json::Error) -> Self {
        Self::Json(value)
    }
}

pub struct BillingStore {
    pub(crate) conn: Connection,
}

impl BillingStore {
    /// 打开或创建独立财务台账（0700 父目录、0600 主库与 WAL sidecar、RAII BEGIN IMMEDIATE 迁移）。
    pub fn open(path: &Path) -> Result<Self, BillingError> {
        let conn = open_owned_wal(path, DEFAULT_BUSY_TIMEOUT)?;
        Self::initialize(conn)
    }

    /// 严格只读打开已有台账；文件不存在时返回 `Ok(None)`，遇未知更高版本返回错误。
    pub fn open_read_only(path: &Path) -> Result<Option<Self>, BillingError> {
        if !path.is_file() {
            return Ok(None);
        }
        let conn = open_read_only(path, DEFAULT_BUSY_TIMEOUT)?;
        let version = schema_version(&conn)?;
        if version > SCHEMA_VERSION {
            return Err(BillingError::UnsupportedSchemaVersion(version));
        }
        if version == 0 {
            // 空文件尚未初始化表结构时按无数据返回，避免只读路径尝试建表
            return Ok(None);
        }
        Ok(Some(Self { conn }))
    }

    /// 内存台账（供单元测试使用）。
    pub fn open_in_memory() -> Result<Self, BillingError> {
        let conn = open_in_memory(DEFAULT_BUSY_TIMEOUT)?;
        Self::initialize(conn)
    }

    fn initialize(conn: Connection) -> Result<Self, BillingError> {
        run_immediate_migration::<(), BillingError, _>(
            &conn,
            DEFAULT_BUSY_TIMEOUT,
            |tx, version| match version {
                0 => {
                    tx.execute_batch(SCHEMA_SQL)?;
                    Ok((SCHEMA_VERSION, ()))
                }
                v if v == SCHEMA_VERSION => Ok((SCHEMA_VERSION, ())),
                other => Err(BillingError::UnsupportedSchemaVersion(other)),
            },
        )?;
        Ok(Self { conn })
    }
}
