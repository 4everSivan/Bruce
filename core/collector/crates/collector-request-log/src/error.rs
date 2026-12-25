#![deny(unsafe_code)]

//! Request-log SQLite error type (C053 split).

use std::fmt;
use std::io;

#[derive(Debug)]
pub enum RequestLogError {
    Sqlite(rusqlite::Error),
    Io(io::Error),
    UnsupportedSchema(i64),
}

impl fmt::Display for RequestLogError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Sqlite(error) => write!(formatter, "request log sqlite error: {error}"),
            Self::Io(error) => write!(formatter, "request log io error: {error}"),
            Self::UnsupportedSchema(version) => {
                write!(
                    formatter,
                    "unsupported request log schema version: {version}"
                )
            }
        }
    }
}

impl std::error::Error for RequestLogError {}

impl From<rusqlite::Error> for RequestLogError {
    fn from(error: rusqlite::Error) -> Self {
        Self::Sqlite(error)
    }
}

impl From<io::Error> for RequestLogError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<collector_sqlite::SqliteError> for RequestLogError {
    fn from(error: collector_sqlite::SqliteError) -> Self {
        match error {
            collector_sqlite::SqliteError::Io(io_err) => Self::Io(io_err),
            collector_sqlite::SqliteError::Sqlite(sql_err) => Self::Sqlite(sql_err),
        }
    }
}
