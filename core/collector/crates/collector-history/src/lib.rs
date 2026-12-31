#![deny(unsafe_code)]

//! Bruce 自有用量历史聚合台账 (T26 / C199 / T51, design §7.3)。
//!
//! 该 crate 只持久化派生数值 (日 / 日×模型 / 月×模型 / 今日小时与工程) 与日期键,
//! 不存消息正文、路径或凭据。同区合并语义单调只增不减: 来源回退、会话修剪或部分
//! 扫描失败都不得抹掉既有历史。两类受控向下修正例外:
//! 1. C199: 来源声明的派生口径版本升级后的首个来源可见轮, 按扫描窗口替换清除多计;
//! 2. T51: 跨 IANA 时区切换或 v2→v3 多偏移/异偏移迁移自愈轮, 按扫描窗口重基并记录目标时区。

mod bucket;
mod error;
mod merge;
mod query;
mod schema;
mod store;
mod unit_ledger;

#[cfg(test)]
mod tests;

pub use error::HistoryError;
pub use merge::MergeStats;
pub use query::StoredWindow;
pub use schema::BASELINE_DERIVATION_VERSION;
pub use store::HistoryStore;
pub use unit_ledger::PriorRequestEvidence;
