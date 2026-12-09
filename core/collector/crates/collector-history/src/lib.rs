#![deny(unsafe_code)]

//! Bruce 自有用量历史聚合台账 (T26, design §7.3)。
//!
//! 该 crate 只持久化派生数值 (日 / 日×模型 / 月×模型 / 今日小时与工程) 与日期键,
//! 不存消息正文、路径或凭据。合并语义单调只增不减: 来源回退、会话修剪或部分
//! 扫描失败都不得抹掉既有历史。唯一例外 (C199): 来源声明的派生口径版本升级后的首个
//! 来源可见的全量扫描轮, 扫描窗口内的日期按新值替换 (允许向下), 用于清除已落库的多计。

mod bucket;
mod error;
mod merge;
mod query;
mod schema;
mod store;

#[cfg(test)]
mod tests;

pub use error::HistoryError;
pub use merge::MergeStats;
pub use query::StoredWindow;
pub use schema::BASELINE_DERIVATION_VERSION;
pub use store::HistoryStore;
