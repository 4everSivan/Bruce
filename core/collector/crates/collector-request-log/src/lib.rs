#![deny(unsafe_code)]

//! Request-granularity usage ledger (design/14, design/17).
//!
//! Stores only derived counters and identifiers: no prompts, responses, file
//! paths, session ids or credentials. The database is independent from the
//! non-regenerable usage-history ledger and can be rebuilt from session caches.
//!
//! C053: split into `digest`, `error`, `schema`, `store`, `merge`, `query`, `stats`, `sync`
//! submodules; all public paths stay re-exported from the crate root.

mod digest;
mod error;
mod merge;
mod query;
mod schema;
mod stats;
mod store;
mod sync;
#[cfg(test)]
mod tests;

pub use digest::RowDigest;
pub use error::RequestLogError;
pub use merge::MergeOutcome;
pub use query::{ModelSpeedAggregate, PriorRequestSnapshot, RequestLogFilter, RequestLogPage};
pub use schema::RequestLogEntry;
pub use stats::{ModelStatRow, ProviderStatRow, RequestLogStats};
pub use store::RequestLogStore;
pub use sync::{SyncStamp, SyncUpdate};
