#![deny(unsafe_code)]

//! 独立财务台账与月度账单聚合引擎 (T57, design/18 R3/R4)。
//!
//! 物理存储 `billing-ledger-v1.sqlite` 经 `collector-sqlite` 管理（0700/0600、WAL、
//! RAII `BEGIN IMMEDIATE` 迁移），与可重建缓存 `usage-history-v1.sqlite` 和「清理用量缓存」
//! 彻底隔离。通用支持全部 `kind == "balance"` 货币余额服务差分记账、手动补录充值与
//! 不可变历史月套餐快照。

pub mod aggregate;
pub mod ledger;
mod schema;
mod store;

#[cfg(test)]
mod tests;

pub use aggregate::{query_monthly_report, MonthlyBillEntry, MonthlyBillReport, MonthlySummary};
pub use ledger::{
    extract_balance_observations, is_monetary_currency, is_valid_month, BalanceLedgerEvent,
    BalanceObservation, ManualTopupInput, MonthlyPlanSnapshot, RecordObservationsStats,
};
pub use store::{BillingError, BillingStore};
