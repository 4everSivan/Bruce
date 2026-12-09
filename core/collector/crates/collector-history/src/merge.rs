//! 单调合并一轮扫描贡献 (含 C199 派生口径版本修正) 与今日临时表的整体重写。

use crate::bucket::{encode_bucket, ordered_models, saturating_i64};
use crate::error::HistoryError;
use crate::schema::{BASELINE_DERIVATION_VERSION, HOURS_PER_DAY, TEMP_CLEANUP_SQL};
use crate::store::HistoryStore;
use collector_domain::{TokenBucket, UsageContribution};
use rusqlite::{params, OptionalExtension, TransactionBehavior};
use std::collections::{BTreeMap, BTreeSet};

/// 一轮 merge 的统计 (供 application 层诊断与测试断言)。
#[derive(Debug, Default, Clone)]
pub struct MergeStats {
    pub written_days: usize,
    pub kept_days: usize,
    pub written_months: usize,
    pub kept_months: usize,
    /// C199: 本轮因派生口径版本升级而按新值替换 (可能向下) 的日期数; 0 表示单调合并。
    pub corrected_days: usize,
    /// C260: 内容与存量完全一致、因此没有落盘的日期数 (历史窗口每轮扫描的常态)。
    pub unchanged_days: usize,
}

impl HistoryStore {
    /// 单调合并一轮扫描贡献 (单事务 IMMEDIATE), 派生口径按基线版本、不做修正。
    ///
    /// `today` 为本地日期 (`YYYY-MM-DD`), 用于判定今日临时表的整体替换与
    /// 昨日清理; 它是显式参数, 不从 contribution 形状反推。
    pub fn merge(
        &mut self,
        agent_id: &str,
        contribution: &UsageContribution,
        found: bool,
        today: &str,
        now: &str,
    ) -> Result<MergeStats, HistoryError> {
        self.merge_versioned(
            agent_id,
            contribution,
            found,
            today,
            now,
            BASELINE_DERIVATION_VERSION,
            &[],
        )
    }

    /// 合并一轮扫描贡献并声明来源的派生口径版本 (C199)。
    ///
    /// 默认单调合并。来源可见 (`found`) 且 `derivation_version` 高于台账记录的版本时为
    /// 修正轮: `window_days` (本轮扫描窗口, 升序) 内的每一天以扫描值替换, 扫描没有的日期
    /// 删除; 这些日期的日×模型行与今日临时表随之重写; 起始日在窗口内的整月按扫描值替换,
    /// 跨窗口起点的月份仍按单调规则 (窗口外的日子不在本轮扫描里)。随后记录新版本, 之后的
    /// 轮次恢复单调。代价: 修正轮之前已被来源修剪 / 删除的窗口内日期降到当前可见值。
    #[allow(clippy::too_many_arguments)]
    pub fn merge_versioned(
        &mut self,
        agent_id: &str,
        contribution: &UsageContribution,
        found: bool,
        today: &str,
        now: &str,
        derivation_version: u32,
        window_days: &[String],
    ) -> Result<MergeStats, HistoryError> {
        let transaction = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut stats = MergeStats::default();
        let mut wrote_today = false;
        let stored_version: Option<i64> = transaction
            .query_row(
                "SELECT derivation_version FROM agent_state WHERE agent_id = ?1",
                params![agent_id],
                |row| row.get(0),
            )
            .optional()?;
        let correcting = found
            && !window_days.is_empty()
            && stored_version.is_some_and(|stored| stored < i64::from(derivation_version));

        if correcting {
            for date in window_days {
                let date = date.as_str();
                let stored: Option<i64> = transaction
                    .query_row(
                        "SELECT total FROM agent_day WHERE agent_id = ?1 AND date = ?2",
                        params![agent_id, date],
                        |row| row.get(0),
                    )
                    .optional()?;
                let bucket = contribution
                    .by_day
                    .get(date)
                    .filter(|bucket| bucket.total > 0);
                match bucket {
                    Some(bucket) => {
                        transaction.execute(
                            "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                             VALUES (?1, ?2, ?3, ?4, ?5)
                             ON CONFLICT (agent_id, date) DO UPDATE SET
                                 total = excluded.total,
                                 bucket_json = excluded.bucket_json,
                                 updated_at = excluded.updated_at",
                            params![
                                agent_id,
                                date,
                                saturating_i64(bucket.total),
                                encode_bucket(bucket)?,
                                now
                            ],
                        )?;
                        stats.written_days += 1;
                    }
                    None => {
                        transaction.execute(
                            "DELETE FROM agent_day WHERE agent_id = ?1 AND date = ?2",
                            params![agent_id, date],
                        )?;
                    }
                }
                if stored != bucket.map(|bucket| saturating_i64(bucket.total)) {
                    stats.corrected_days += 1;
                }
                transaction.execute(
                    "DELETE FROM agent_day_model WHERE agent_id = ?1 AND date = ?2",
                    params![agent_id, date],
                )?;
                if let Some(models) = contribution.models_by_day.get(date) {
                    for (ordinal, (model, model_bucket)) in
                        ordered_models(models).iter().enumerate()
                    {
                        transaction.execute(
                            "INSERT INTO agent_day_model
                                 (agent_id, date, model, ordinal, total, bucket_json)
                             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                            params![
                                agent_id,
                                date,
                                model.as_str(),
                                ordinal as i64,
                                saturating_i64(model_bucket.total),
                                encode_bucket(model_bucket)?,
                            ],
                        )?;
                    }
                }
            }
            // 今日临时表按扫描值整体重写 (扫描今日无量时清空)。
            wrote_today = true;
        }

        for (date, bucket) in contribution.by_day.iter().filter(|_| !correcting) {
            let date = date.as_str();
            // 过滤空桶: 绝不写占位 0 行。
            if bucket.total == 0 {
                continue;
            }
            let stored: Option<(i64, String)> = transaction
                .query_row(
                    "SELECT total, bucket_json FROM agent_day WHERE agent_id = ?1 AND date = ?2",
                    params![agent_id, date],
                    |row| Ok((row.get(0)?, row.get(1)?)),
                )
                .optional()?;
            let new_total = saturating_i64(bucket.total);
            if matches!(stored.as_ref(), Some((value, _)) if new_total < *value) {
                // 来源回退 / 修剪 / 部分失败: 保留历史, 只计数。
                stats.kept_days += 1;
                continue;
            }

            let bucket_json = encode_bucket(bucket)?;
            // C260: 历史窗口里绝大多数日期每轮扫描都完全相同。总量 + 桶 JSON + 日×模型
            // 都一致时跳过写盘 (今日仍写: 今日临时表随之整体替换)。
            let unchanged = date != today
                && matches!(
                    stored.as_ref(),
                    Some((value, stored_json))
                        if *value == new_total && stored_json == &bucket_json
                )
                && match contribution.models_by_day.get(date) {
                    Some(models) => day_models_match(&transaction, agent_id, date, models)?,
                    None => true,
                };
            if unchanged {
                stats.unchanged_days += 1;
                continue;
            }
            transaction.execute(
                "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5)
                 ON CONFLICT (agent_id, date) DO UPDATE SET
                     total = excluded.total,
                     bucket_json = excluded.bucket_json,
                     updated_at = excluded.updated_at",
                params![agent_id, date, new_total, bucket_json, now],
            )?;

            // 只有贡献里带该日模型明细时才替换日×模型行; 否则保留存量。
            if let Some(models) = contribution.models_by_day.get(date) {
                transaction.execute(
                    "DELETE FROM agent_day_model WHERE agent_id = ?1 AND date = ?2",
                    params![agent_id, date],
                )?;
                let ordered = ordered_models(models);
                for (ordinal, (model, model_bucket)) in ordered.iter().enumerate() {
                    transaction.execute(
                        "INSERT INTO agent_day_model
                             (agent_id, date, model, ordinal, total, bucket_json)
                         VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                        params![
                            agent_id,
                            date,
                            model.as_str(),
                            ordinal as i64,
                            saturating_i64(model_bucket.total),
                            encode_bucket(model_bucket)?,
                        ],
                    )?;
                }
            }
            stats.written_days += 1;
            if date == today {
                wrote_today = true;
            }
        }

        // 今日模型 / 小时 / 工程桶随今日整体替换。
        if wrote_today {
            for table in [
                "agent_today_model",
                "agent_hour",
                "agent_hour_model",
                "agent_project",
            ] {
                transaction.execute(
                    &format!("DELETE FROM {table} WHERE agent_id = ?1 AND date = ?2"),
                    params![agent_id, today],
                )?;
            }
            write_today_tables(&transaction, agent_id, contribution, today)?;
        }

        // C199: 修正轮中起始日在窗口内的整月按扫描值替换 (扫描没有的月份删除)。
        let covered_months: BTreeSet<&str> = if correcting {
            window_days
                .iter()
                .filter(|date| date.ends_with("-01"))
                .filter_map(|date| date.get(..7))
                .collect()
        } else {
            BTreeSet::new()
        };
        for month in &covered_months {
            if !contribution.models_by_month.contains_key(*month) {
                transaction.execute(
                    "DELETE FROM agent_month_model WHERE agent_id = ?1 AND month = ?2",
                    params![agent_id, month],
                )?;
            }
        }

        // 月×模型: 新月份总量 >= 存量 SUM(total) 才整月替换 (修正轮的整月覆盖除外)。
        for (month, models) in &contribution.models_by_month {
            let month = month.as_str();
            let replace = covered_months.contains(month);
            let ordered = ordered_models(models);
            let new_total = ordered
                .iter()
                .fold(0u64, |sum, (_, bucket)| sum.saturating_add(bucket.total));
            let stored: i64 = transaction.query_row(
                "SELECT COALESCE(SUM(total), 0) FROM agent_month_model
                 WHERE agent_id = ?1 AND month = ?2",
                params![agent_id, month],
                |row| row.get(0),
            )?;
            if ordered.is_empty() {
                if replace {
                    transaction.execute(
                        "DELETE FROM agent_month_model WHERE agent_id = ?1 AND month = ?2",
                        params![agent_id, month],
                    )?;
                    continue;
                }
                // 过滤空桶后无内容: 不写 0 行; 存量非空时按「新小于存量」保留。
                if stored > 0 {
                    stats.kept_months += 1;
                }
                continue;
            }
            if !replace && saturating_i64(new_total) < stored {
                stats.kept_months += 1;
                continue;
            }
            transaction.execute(
                "DELETE FROM agent_month_model WHERE agent_id = ?1 AND month = ?2",
                params![agent_id, month],
            )?;
            for (ordinal, (model, bucket)) in ordered.iter().enumerate() {
                transaction.execute(
                    "INSERT INTO agent_month_model
                         (agent_id, month, model, ordinal, total, bucket_json)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                    params![
                        agent_id,
                        month,
                        model.as_str(),
                        ordinal as i64,
                        saturating_i64(bucket.total),
                        encode_bucket(bucket)?,
                    ],
                )?;
            }
            stats.written_months += 1;
        }

        // 来源探测状态: last_scan_at 每轮更新, last_found_at 仅在 found 时更新。
        // C199: 派生口径版本只在来源可见时前进 (取大, 降级运行旧版本不回退); 来源不可见时
        // 不修正、不改版本, 等来源重新出现后再修正。新 agent 直接记当前版本 (无可修正数据)。
        let version = i64::from(derivation_version);
        if found {
            transaction.execute(
                "INSERT INTO agent_state (agent_id, last_scan_at, last_found_at, derivation_version)
                 VALUES (?1, ?2, ?2, ?3)
                 ON CONFLICT (agent_id) DO UPDATE SET
                     last_scan_at = excluded.last_scan_at,
                     last_found_at = excluded.last_found_at,
                     derivation_version = MAX(agent_state.derivation_version, excluded.derivation_version)",
                params![agent_id, now, version],
            )?;
        } else {
            transaction.execute(
                "INSERT INTO agent_state (agent_id, last_scan_at, last_found_at, derivation_version)
                 VALUES (?1, ?2, NULL, ?3)
                 ON CONFLICT (agent_id) DO UPDATE SET
                     last_scan_at = excluded.last_scan_at",
                params![agent_id, now, version],
            )?;
        }

        // 今日临时表只保留 today 当天。
        for sql in TEMP_CLEANUP_SQL {
            transaction.execute(sql, params![today])?;
        }

        transaction.commit()?;
        // C257: 写后 -wal/-shm 可能已重建，重新收紧为 0600。
        self.restrict_sidecar_files();
        Ok(stats)
    }
}

fn write_today_tables(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
    contribution: &UsageContribution,
    today: &str,
) -> Result<(), HistoryError> {
    for (ordinal, model) in contribution
        .models_today
        .iter()
        .enumerate()
        .filter(|(_, model)| model.bucket.total > 0)
    {
        transaction.execute(
            "INSERT INTO agent_today_model
                 (agent_id, date, model, ordinal, total, bucket_json)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![
                agent_id,
                today,
                model.model.as_str(),
                ordinal as i64,
                saturating_i64(model.bucket.total),
                encode_bucket(&model.bucket)?,
            ],
        )?;
    }

    for (ordinal, project) in contribution
        .projects_today
        .iter()
        .enumerate()
        .filter(|(_, project)| project.total > 0)
    {
        transaction.execute(
            "INSERT INTO agent_project (agent_id, date, project, ordinal, total)
             VALUES (?1, ?2, ?3, ?4, ?5)",
            params![
                agent_id,
                today,
                project.name.as_str(),
                ordinal as i64,
                saturating_i64(project.total),
            ],
        )?;
    }

    for (hour, total) in contribution
        .hours
        .iter()
        .enumerate()
        .take(HOURS_PER_DAY)
        .filter(|(_, total)| **total > 0)
    {
        transaction.execute(
            "INSERT INTO agent_hour (agent_id, date, hour, total) VALUES (?1, ?2, ?3, ?4)",
            params![agent_id, today, hour as i64, saturating_i64(*total)],
        )?;
    }

    for (hour, models) in &contribution.hour_models_today {
        if usize::from(*hour) >= HOURS_PER_DAY {
            continue;
        }
        let ordered = ordered_models(models);
        for (ordinal, (model, bucket)) in ordered.iter().enumerate() {
            transaction.execute(
                "INSERT INTO agent_hour_model
                     (agent_id, date, hour, model, ordinal, total, bucket_json)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![
                    agent_id,
                    today,
                    i64::from(*hour),
                    model.as_str(),
                    ordinal as i64,
                    saturating_i64(bucket.total),
                    encode_bucket(bucket)?,
                ],
            )?;
        }
    }

    Ok(())
}

/// C260: 台账里某日的模型明细是否与扫描值一致 (模型名 / ordinal / 总量 / 桶 JSON)。
fn day_models_match(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
    date: &str,
    models: &BTreeMap<String, TokenBucket>,
) -> Result<bool, HistoryError> {
    let mut statement = transaction.prepare(
        "SELECT model, ordinal, total, bucket_json FROM agent_day_model
         WHERE agent_id = ?1 AND date = ?2 ORDER BY ordinal",
    )?;
    let rows = statement.query_map(params![agent_id, date], |row| {
        Ok((
            row.get::<_, String>(0)?,
            row.get::<_, i64>(1)?,
            row.get::<_, i64>(2)?,
            row.get::<_, String>(3)?,
        ))
    })?;
    let mut stored = Vec::new();
    for row in rows {
        stored.push(row?);
    }
    let ordered = ordered_models(models);
    if stored.len() != ordered.len() {
        return Ok(false);
    }
    for (ordinal, ((model, bucket), (stored_model, stored_ordinal, total, bucket_json))) in
        ordered.iter().zip(stored).enumerate()
    {
        if stored_model != model.as_str()
            || stored_ordinal != ordinal as i64
            || total != saturating_i64(bucket.total)
            || bucket_json != encode_bucket(bucket)?
        {
            return Ok(false);
        }
    }
    Ok(true)
}
