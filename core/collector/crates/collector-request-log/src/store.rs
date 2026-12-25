#![deny(unsafe_code)]

//! Request-log connection lifecycle and schema-version handling (C053 split, C286 `collector-sqlite`).

use collector_sqlite::{
    open_in_memory, open_owned_wal, open_read_only, schema_version, DEFAULT_BUSY_TIMEOUT,
};
use rusqlite::Connection;
use std::path::Path;

use crate::error::RequestLogError;
use crate::schema::{
    ensure_schema, LEGACY_SCHEMA_VERSION_V1, LEGACY_SCHEMA_VERSION_V2, SCHEMA_VERSION,
};

pub struct RequestLogStore {
    pub(crate) connection: Connection,
    pub(crate) schema_version: i64,
    migrated: bool,
}

impl RequestLogStore {
    pub fn open(path: &Path) -> Result<Self, RequestLogError> {
        let connection = open_owned_wal(path, DEFAULT_BUSY_TIMEOUT)?;
        let (schema_version, migrated) = ensure_schema(&connection)?;
        Ok(Self {
            connection,
            schema_version,
            migrated,
        })
    }

    /// Read-only open for the Bridge query path: never creates the database,
    /// never changes WAL state, and rejects unknown schemas. v1 and v2 are
    /// supported for reads with `provider_id` (and v1 `timing_source`) projected
    /// as NULL.
    pub fn open_read_only(path: &Path) -> Result<Self, RequestLogError> {
        let connection = open_read_only(path, DEFAULT_BUSY_TIMEOUT)?;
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
        let connection = open_in_memory(DEFAULT_BUSY_TIMEOUT)?;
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
        Ok(schema_version(&self.connection)?)
    }
}
