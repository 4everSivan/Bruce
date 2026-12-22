#![deny(unsafe_code)]

//! Request-log connection lifecycle and schema-version handling (C053 split).

use collector_secure_fs::{restrict_database_files, restrict_directory};
use rusqlite::Connection;
use std::path::Path;

use crate::error::RequestLogError;
use crate::schema::{
    ensure_schema, schema_version, BUSY_TIMEOUT, LEGACY_SCHEMA_VERSION_V1,
    LEGACY_SCHEMA_VERSION_V2, SCHEMA_VERSION,
};

pub struct RequestLogStore {
    pub(crate) connection: Connection,
    pub(crate) schema_version: i64,
    migrated: bool,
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
        let (schema_version, migrated) = ensure_schema(&connection)?;
        let store = Self {
            connection,
            schema_version,
            migrated,
        };
        restrict_database_files(path);
        Ok(store)
    }

    /// Read-only open for the Bridge query path: never creates the database,
    /// never changes WAL state, and rejects unknown schemas. v1 and v2 are
    /// supported for reads with `provider_id` (and v1 `timing_source`) projected
    /// as NULL.
    pub fn open_read_only(path: &Path) -> Result<Self, RequestLogError> {
        let connection = Connection::open_with_flags(
            path,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        connection.busy_timeout(BUSY_TIMEOUT)?;
        let version = schema_version(&connection)?;
        if version != SCHEMA_VERSION
            && version != LEGACY_SCHEMA_VERSION_V2
            && version != LEGACY_SCHEMA_VERSION_V1
        {
            return Err(RequestLogError::UnsupportedSchema(version));
        }
        Ok(Self {
            connection,
            schema_version: version,
            migrated: false,
        })
    }

    pub fn open_in_memory() -> Result<Self, RequestLogError> {
        let connection = Connection::open_in_memory()?;
        connection.busy_timeout(BUSY_TIMEOUT)?;
        let (schema_version, migrated) = ensure_schema(&connection)?;
        Ok(Self {
            connection,
            schema_version,
            migrated,
        })
    }

    /// True when this open migrated an existing v1 or v2 database to v3.
    /// The application layer must force a replay in that round.
    pub fn migrated(&self) -> bool {
        self.migrated
    }

    pub fn schema_version(&self) -> Result<i64, RequestLogError> {
        schema_version(&self.connection)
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
}
