//! 历史台账的结构化错误以及到 `std::error::Error` 的桥接。

use std::fmt;

/// 历史台账的结构化错误。所有失败都只读不破坏既有数据 (事务整体回滚)。
#[derive(Debug)]
pub enum HistoryError {
    Sqlite(rusqlite::Error),
    Io(std::io::Error),
    UnsupportedSchema(i64),
    Serialize(serde_json::Error),
}

impl fmt::Display for HistoryError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Sqlite(error) => write!(formatter, "history store sqlite error: {error}"),
            Self::Io(error) => write!(formatter, "history store io error: {error}"),
            Self::UnsupportedSchema(version) => {
                write!(
                    formatter,
                    "unsupported history store schema version: {version}"
                )
            }
            Self::Serialize(error) => write!(formatter, "history store json error: {error}"),
        }
    }
}

impl std::error::Error for HistoryError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Sqlite(error) => Some(error),
            Self::Io(error) => Some(error),
            Self::Serialize(error) => Some(error),
            Self::UnsupportedSchema(_) => None,
        }
    }
}

impl From<rusqlite::Error> for HistoryError {
    fn from(error: rusqlite::Error) -> Self {
        Self::Sqlite(error)
    }
}

impl From<std::io::Error> for HistoryError {
    fn from(error: std::io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<collector_sqlite::SqliteError> for HistoryError {
    fn from(error: collector_sqlite::SqliteError) -> Self {
        match error {
            collector_sqlite::SqliteError::Io(io_err) => Self::Io(io_err),
            collector_sqlite::SqliteError::Sqlite(sql_err) => Self::Sqlite(sql_err),
        }
    }
}

impl From<serde_json::Error> for HistoryError {
    fn from(error: serde_json::Error) -> Self {
        Self::Serialize(error)
    }
}
