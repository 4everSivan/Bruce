#![deny(unsafe_code)]

//! 通用余额差分记账、充值识别、手动补录与不可变月度套餐快照持久化 (design/18 R3.2–R3.5)。

use crate::store::{BillingError, BillingStore};
use collector_domain::{parse_rfc3339_utc, CollectionWindow};
use collector_sqlite::restrict_sidecar_files;
use rusqlite::{params, OptionalExtension, TransactionBehavior};
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// 浮点与分以下抖动抑制阈值 (R3.3)。
const BALANCE_DIFF_EPSILON: f64 = 0.005;

/// 严格货币白名单：仅接受真实法币 `CNY` / `USD`，显式跳过 `credits` 等非货币积分。
pub fn is_monetary_currency(raw: &str) -> Option<&'static str> {
    match raw.trim().to_ascii_uppercase().as_str() {
        "CNY" => Some("CNY"),
        "USD" => Some("USD"),
        _ => None,
    }
}

pub fn is_valid_month(month: &str) -> bool {
    let bytes = month.as_bytes();
    if bytes.len() != 7 || bytes[4] != b'-' {
        return false;
    }
    let Ok(year) = month[0..4].parse::<u32>() else {
        return false;
    };
    let Ok(m) = month[5..7].parse::<u32>() else {
        return false;
    };
    (1970..=9999).contains(&year) && (1..=12).contains(&m)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct BalanceObservation {
    pub provider_id: String,
    pub account_id: String,
    pub observed_at: String,
    pub month: String,
    pub balance: f64,
    pub currency: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct BalanceLedgerEvent {
    pub id: i64,
    pub provider_id: String,
    pub account_id: String,
    pub occurred_at: String,
    pub month: String,
    pub kind: String,
    pub delta: f64,
    pub balance_after: Option<f64>,
    pub currency: String,
    pub note: String,
    pub source: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ManualTopupInput {
    pub provider_id: String,
    pub account_id: String,
    pub occurred_at: String,
    pub month: String,
    pub amount: f64,
    pub currency: String,
    #[serde(default)]
    pub note: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MonthlyPlanSnapshot {
    pub month: String,
    pub vendor_id: String,
    pub tier_id: String,
    pub cycle: String,
    pub account_count: i64,
    pub unit_price: f64,
    pub currency: String,
    pub included: bool,
    pub auto_detected: bool,
    pub updated_at: String,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct RecordObservationsStats {
    pub snapshots_inserted: usize,
    pub spend_events: usize,
    pub topup_events: usize,
    pub skipped: usize,
}

/// 从 `agent-usage` 的 `services[]` 通用提取全部货币余额观测（零厂商硬编码，显式过滤 credits）。
pub fn extract_balance_observations(
    services: &[Value],
    window: &CollectionWindow,
) -> Vec<BalanceObservation> {
    let mut out = Vec::new();
    for service in services {
        if service.get("status").and_then(Value::as_str) != Some("ok") {
            continue;
        }
        if service.get("kind").and_then(Value::as_str) != Some("balance") {
            continue;
        }
        let Some(balance) = service.get("balance").and_then(Value::as_f64) else {
            continue;
        };
        if !balance.is_finite() || balance < 0.0 {
            continue;
        }
        let Some(raw_currency) = service.get("currency").and_then(Value::as_str) else {
            continue;
        };
        let Some(currency) = is_monetary_currency(raw_currency) else {
            continue;
        };
        let Some(account_id) = service
            .get("id")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let provider_id = service
            .get("provider")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| account_id.split('_').next().unwrap_or(account_id));

        let observed_at = service
            .get("capturedAt")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| parse_rfc3339_utc(s).is_some())
            .map(str::to_owned)
            .unwrap_or_else(|| window.generated_at());

        let month = parse_rfc3339_utc(&observed_at)
            .map(|dt| {
                dt.with_timezone(&window.timezone)
                    .format("%Y-%m")
                    .to_string()
            })
            .unwrap_or_else(|| window.today[..7].to_owned());

        out.push(BalanceObservation {
            provider_id: provider_id.to_owned(),
            account_id: account_id.to_owned(),
            observed_at,
            month,
            balance,
            currency: currency.to_owned(),
        });
    }
    out
}

impl BillingStore {
    /// 批量记录余额观测并执行通用差分：首次仅建基线、换币重建基线、下降记 spend、上升记 topup。
    pub fn record_balance_observations(
        &mut self,
        observations: &[BalanceObservation],
    ) -> Result<RecordObservationsStats, BillingError> {
        let mut stats = RecordObservationsStats::default();
        if observations.is_empty() {
            return Ok(stats);
        }

        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        for obs in observations {
            let provider_id = obs.provider_id.trim();
            let account_id = obs.account_id.trim();
            let observed_at = obs.observed_at.trim();
            let Some(currency) = is_monetary_currency(&obs.currency) else {
                stats.skipped += 1;
                continue;
            };
            if provider_id.is_empty()
                || account_id.is_empty()
                || observed_at.is_empty()
                || !is_valid_month(&obs.month)
                || !obs.balance.is_finite()
                || obs.balance < 0.0
            {
                stats.skipped += 1;
                continue;
            }

            // 幂等检查：相同 (provider_id, account_id, observed_at) 已入库则跳过。
            let exists: Option<i64> = tx
                .query_row(
                    "SELECT 1 FROM balance_snapshots WHERE provider_id = ?1 AND account_id = ?2 AND observed_at = ?3",
                    params![provider_id, account_id, observed_at],
                    |row| row.get(0),
                )
                .optional()?;
            if exists.is_some() {
                stats.skipped += 1;
                continue;
            }

            let previous: Option<(f64, String)> = tx
                .query_row(
                    "SELECT balance, currency FROM balance_snapshots \
                     WHERE provider_id = ?1 AND account_id = ?2 \
                     ORDER BY observed_at DESC, id DESC LIMIT 1",
                    params![provider_id, account_id],
                    |row| Ok((row.get(0)?, row.get(1)?)),
                )
                .optional()?;

            tx.execute(
                "INSERT INTO balance_snapshots (provider_id, account_id, observed_at, month, balance, currency) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                params![provider_id, account_id, observed_at, &obs.month, obs.balance, currency],
            )?;
            stats.snapshots_inserted += 1;

            if let Some((prev_balance, prev_currency)) = previous {
                if prev_currency.eq_ignore_ascii_case(currency) {
                    let diff = obs.balance - prev_balance;
                    if diff.abs() >= BALANCE_DIFF_EPSILON {
                        if diff < 0.0 {
                            tx.execute(
                                "INSERT INTO balance_ledger_events \
                                 (provider_id, account_id, occurred_at, month, kind, delta, balance_after, currency, note, source) \
                                 VALUES (?1, ?2, ?3, ?4, 'spend', ?5, ?6, ?7, '余额消耗', 'auto_diff')",
                                params![provider_id, account_id, observed_at, &obs.month, diff, obs.balance, currency],
                            )?;
                            stats.spend_events += 1;
                        } else {
                            tx.execute(
                                "INSERT INTO balance_ledger_events \
                                 (provider_id, account_id, occurred_at, month, kind, delta, balance_after, currency, note, source) \
                                 VALUES (?1, ?2, ?3, ?4, 'topup', ?5, ?6, ?7, '自动识别充值', 'auto_diff')",
                                params![provider_id, account_id, observed_at, &obs.month, diff, obs.balance, currency],
                            )?;
                            stats.topup_events += 1;
                        }
                    }
                }
            }
        }
        tx.commit()?;
        restrict_sidecar_files(&self.conn);
        Ok(stats)
    }

    /// R3.4: 写入用户手动补录充值 (`kind = "manual_topup"`, `source = "manual"`)，不改写既有 auto_diff 记录。
    pub fn record_manual_topup(
        &mut self,
        input: &ManualTopupInput,
    ) -> Result<BalanceLedgerEvent, BillingError> {
        let provider_id = input.provider_id.trim();
        let account_id = input.account_id.trim();
        let occurred_at = input.occurred_at.trim();
        if provider_id.is_empty() {
            return Err(BillingError::InvalidInput("providerId 不能为空".to_owned()));
        }
        if account_id.is_empty() {
            return Err(BillingError::InvalidInput("accountId 不能为空".to_owned()));
        }
        if occurred_at.is_empty() {
            return Err(BillingError::InvalidInput("occurredAt 不能为空".to_owned()));
        }
        if !is_valid_month(&input.month) {
            return Err(BillingError::InvalidInput(format!(
                "month 格式无效: {}",
                input.month
            )));
        }
        if !input.amount.is_finite() || input.amount <= 0.0 {
            return Err(BillingError::InvalidInput(format!(
                "补录充值金额必须为有限正数，实际: {}",
                input.amount
            )));
        }
        let Some(currency) = is_monetary_currency(&input.currency) else {
            return Err(BillingError::InvalidInput(format!(
                "不支持的补录币种: {}",
                input.currency
            )));
        };
        let note = if input.note.trim().is_empty() {
            "手动补录充值".to_owned()
        } else {
            input.note.trim().to_owned()
        };

        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        tx.execute(
            "INSERT INTO balance_ledger_events \
             (provider_id, account_id, occurred_at, month, kind, delta, balance_after, currency, note, source) \
             VALUES (?1, ?2, ?3, ?4, 'manual_topup', ?5, NULL, ?6, ?7, 'manual')",
            params![
                provider_id,
                account_id,
                occurred_at,
                &input.month,
                input.amount,
                currency,
                &note
            ],
        )?;
        let id = tx.last_insert_rowid();
        tx.commit()?;
        restrict_sidecar_files(&self.conn);

        Ok(BalanceLedgerEvent {
            id,
            provider_id: provider_id.to_owned(),
            account_id: account_id.to_owned(),
            occurred_at: occurred_at.to_owned(),
            month: input.month.clone(),
            kind: "manual_topup".to_owned(),
            delta: input.amount,
            balance_after: None,
            currency: currency.to_owned(),
            note,
            source: "manual".to_owned(),
        })
    }

    /// R3.5: 同步指定自然月 (`target_month`) 的套餐快照，严格限定于该月，绝不改动其他历史月份。
    pub fn sync_month_snapshots(
        &mut self,
        target_month: &str,
        snapshots: &[MonthlyPlanSnapshot],
    ) -> Result<usize, BillingError> {
        if !is_valid_month(target_month) {
            return Err(BillingError::InvalidInput(format!(
                "billingMonth 格式无效: {target_month}"
            )));
        }
        for snap in snapshots {
            if snap.month != target_month {
                return Err(BillingError::InvalidInput(format!(
                    "快照月份 {} 与目标月份 {target_month} 不一致",
                    snap.month
                )));
            }
            if snap.vendor_id.trim().is_empty() || snap.tier_id.trim().is_empty() {
                return Err(BillingError::InvalidInput(
                    "vendorId 与 tierId 不能为空".to_owned(),
                ));
            }
            if !matches!(snap.cycle.as_str(), "monthly" | "annual" | "custom") {
                return Err(BillingError::InvalidInput(format!(
                    "非法计费周期: {}",
                    snap.cycle
                )));
            }
            if snap.account_count < 1 {
                return Err(BillingError::InvalidInput(format!(
                    "accountCount 必须 >= 1，实际: {}",
                    snap.account_count
                )));
            }
            if !snap.unit_price.is_finite() || snap.unit_price < 0.0 {
                return Err(BillingError::InvalidInput(format!(
                    "unitPrice 非法: {}",
                    snap.unit_price
                )));
            }
            if is_monetary_currency(&snap.currency).is_none() {
                return Err(BillingError::InvalidInput(format!(
                    "currency 非法: {}",
                    snap.currency
                )));
            }
        }

        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        // 仅清理当前同步目标月内已移除的条目；其余历史月份一行不碰 (R3.5)。
        tx.execute(
            "DELETE FROM monthly_plan_snapshots WHERE month = ?1",
            params![target_month],
        )?;
        for snap in snapshots {
            let currency = is_monetary_currency(&snap.currency).unwrap_or("CNY");
            tx.execute(
                "INSERT INTO monthly_plan_snapshots \
                 (month, vendor_id, tier_id, cycle, account_count, unit_price, currency, included, auto_detected, updated_at) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
                params![
                    target_month,
                    snap.vendor_id.trim(),
                    snap.tier_id.trim(),
                    snap.cycle.as_str(),
                    snap.account_count,
                    snap.unit_price,
                    currency,
                    i64::from(snap.included),
                    i64::from(snap.auto_detected),
                    snap.updated_at.trim(),
                ],
            )?;
        }
        tx.commit()?;
        restrict_sidecar_files(&self.conn);
        Ok(snapshots.len())
    }

    pub fn load_plan_snapshots_range(
        &self,
        start_month: &str,
        end_month: &str,
    ) -> Result<Vec<MonthlyPlanSnapshot>, BillingError> {
        let mut stmt = self.conn.prepare(
            "SELECT month, vendor_id, tier_id, cycle, account_count, unit_price, currency, included, auto_detected, updated_at \
             FROM monthly_plan_snapshots \
             WHERE month >= ?1 AND month <= ?2 \
             ORDER BY month ASC, vendor_id ASC",
        )?;
        let rows = stmt.query_map(params![start_month, end_month], |row| {
            Ok(MonthlyPlanSnapshot {
                month: row.get(0)?,
                vendor_id: row.get(1)?,
                tier_id: row.get(2)?,
                cycle: row.get(3)?,
                account_count: row.get(4)?,
                unit_price: row.get(5)?,
                currency: row.get(6)?,
                included: row.get::<_, i64>(7)? != 0,
                auto_detected: row.get::<_, i64>(8)? != 0,
                updated_at: row.get(9)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn load_ledger_events_range(
        &self,
        start_month: &str,
        end_month: &str,
    ) -> Result<Vec<BalanceLedgerEvent>, BillingError> {
        let mut stmt = self.conn.prepare(
            "SELECT id, provider_id, account_id, occurred_at, month, kind, delta, balance_after, currency, note, source \
             FROM balance_ledger_events \
             WHERE month >= ?1 AND month <= ?2 \
             ORDER BY occurred_at DESC, id DESC",
        )?;
        let rows = stmt.query_map(params![start_month, end_month], |row| {
            Ok(BalanceLedgerEvent {
                id: row.get(0)?,
                provider_id: row.get(1)?,
                account_id: row.get(2)?,
                occurred_at: row.get(3)?,
                month: row.get(4)?,
                kind: row.get(5)?,
                delta: row.get(6)?,
                balance_after: row.get(7)?,
                currency: row.get(8)?,
                note: row.get(9)?,
                source: row.get(10)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn load_balance_snapshots_up_to(
        &self,
        end_month: &str,
    ) -> Result<Vec<BalanceObservation>, BillingError> {
        let mut stmt = self.conn.prepare(
            "SELECT provider_id, account_id, observed_at, month, balance, currency \
             FROM balance_snapshots \
             WHERE month <= ?1 \
             ORDER BY observed_at ASC, id ASC",
        )?;
        let rows = stmt.query_map(params![end_month], |row| {
            Ok(BalanceObservation {
                provider_id: row.get(0)?,
                account_id: row.get(1)?,
                observed_at: row.get(2)?,
                month: row.get(3)?,
                balance: row.get(4)?,
                currency: row.get(5)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }
}
