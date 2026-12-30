//! 单调合并一轮扫描贡献 (含 C199 派生口径版本修正与 T51 跨时区/迁移自愈窗口重基)
//! 与今日临时表的整体重写。

use crate::bucket::{encode_bucket, ordered_models, saturating_i64};
use crate::error::HistoryError;
use crate::schema::{BASELINE_DERIVATION_VERSION, HOURS_PER_DAY, TEMP_CLEANUP_SQL};
use crate::store::HistoryStore;
use collector_domain::{
    parse_rfc3339_offset_seconds, CollectionWindow, TokenBucket, UsageContribution,
};
use rusqlite::{params, OptionalExtension, TransactionBehavior};
use std::collections::{BTreeMap, BTreeSet};

/// 一轮 merge 的统计 (供 application 层诊断与测试断言)。
#[derive(Debug, Default, Clone)]
pub struct MergeStats {
    pub written_days: usize,
    pub kept_days: usize,
    pub written_months: usize,
    pub kept_months: usize,
    /// C199 / T51: 本轮因派生口径版本升级或时区重基而按新值替换 (可能向下) 的日期数;
    /// 0 表示单调合并。
    pub corrected_days: usize,
    /// C260: 内容与存量完全一致、因此没有落盘的日期数 (历史窗口每轮扫描的常态)。
    pub unchanged_days: usize,
    /// T51: 本轮是否因时区切换或 v2→v3 多偏移/异偏移迁移自愈触发了窗口重基。
    pub timezone_rebased: bool,
    /// C322: 时区重基中能证明来源已丢失该日数据、因而保留原值的日期数。
    pub preserved_days: usize,
}

struct StoredAgentState {
    derivation_version: i64,
    timezone: Option<String>,
    needs_timezone_rebase: bool,
}

impl HistoryStore {
    /// 单调合并一轮扫描贡献 (单事务 IMMEDIATE), 派生口径按基线版本、不做修正,
    /// 不覆写 `agent_state.timezone` (供向后兼容与单测调用)。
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
        self.merge_internal(
            agent_id,
            contribution,
            found,
            today,
            now,
            BASELINE_DERIVATION_VERSION,
            &[],
            None,
        )
    }

    /// 合并一轮扫描贡献并声明来源的派生口径版本 (C199, 不传 IANA 时区)。
    #[cfg(test)]
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn merge_versioned(
        &mut self,
        agent_id: &str,
        contribution: &UsageContribution,
        found: bool,
        today: &str,
        now: &str,
        derivation_version: u32,
        window_days: &[String],
    ) -> Result<MergeStats, HistoryError> {
        self.merge_internal(
            agent_id,
            contribution,
            found,
            today,
            now,
            derivation_version,
            window_days,
            None,
        )
    }

    /// 按当前采集窗口合并一轮扫描贡献 (C199 + T51)。
    ///
    /// 默认同区单调合并。来源可见 (`found`) 时，若触发以下任一条件则进入窗口替换轮：
    /// 1. C199：来源声明的 `derivation_version` 高于台账记录的版本；
    /// 2. T51：`agent_state.needs_timezone_rebase == 1`、已记录 IANA `timezone` 与
    ///    `window.timezone_name` 不同（且台账已有历史数据），或 v2→v3 迁入后
    ///    `timezone IS NULL` 但既有 `agent_day` 偏移与 `now` 偏移不一致。
    ///
    /// 时区重基只替换来源仍读得到的日期: 旧日总量超过扫描在相邻三天的总和时保留原值 (C322)。
    /// 窗口替换重写 `window.day_list`（182 天）内的日桶、日×模型、窗口内整月模型与今日
    /// 临时表；时区重基同时清除因西移残留在 `date > today` / `month > today[..7]` 及其他
    /// 日期上的陈旧临时表行，窗口外（>182 天）与 `found = false` 来源的历史保持不动。
    pub fn merge_window(
        &mut self,
        agent_id: &str,
        contribution: &UsageContribution,
        found: bool,
        window: &CollectionWindow,
        now: &str,
        derivation_version: u32,
    ) -> Result<MergeStats, HistoryError> {
        self.merge_internal(
            agent_id,
            contribution,
            found,
            &window.today,
            now,
            derivation_version,
            &window.day_list,
            Some(&window.timezone_name),
        )
    }

    #[allow(clippy::too_many_arguments)]
    fn merge_internal(
        &mut self,
        agent_id: &str,
        contribution: &UsageContribution,
        found: bool,
        today: &str,
        now: &str,
        derivation_version: u32,
        window_days: &[String],
        timezone_name: Option<&str>,
    ) -> Result<MergeStats, HistoryError> {
        let transaction = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut stats = MergeStats::default();
        let mut wrote_today = false;
        let stored_state: Option<StoredAgentState> = transaction
            .query_row(
                "SELECT derivation_version, timezone, needs_timezone_rebase
                 FROM agent_state
                 WHERE agent_id = ?1",
                params![agent_id],
                |row| {
                    let needs_rebase: i64 = row.get(2)?;
                    Ok(StoredAgentState {
                        derivation_version: row.get(0)?,
                        timezone: row.get(1)?,
                        needs_timezone_rebase: needs_rebase != 0,
                    })
                },
            )
            .optional()?;

        let version_correcting = found
            && !window_days.is_empty()
            && stored_state
                .as_ref()
                .is_some_and(|state| state.derivation_version < i64::from(derivation_version));

        let timezone_rebasing = if found && !window_days.is_empty() {
            if let Some(requested_tz) = timezone_name {
                if stored_state
                    .as_ref()
                    .is_some_and(|state| state.needs_timezone_rebase)
                {
                    true
                } else if let Some(stored_tz) = stored_state
                    .as_ref()
                    .and_then(|state| state.timezone.as_deref())
                {
                    // 同一 IANA 时区内 DST 切换不改变 timezone_name，不触发重基；
                    // 仅当既有台账存有数据时才计为重基（空目录来源静默更新时区）。
                    stored_tz != requested_tz && agent_has_prior_data(&transaction, agent_id)?
                } else {
                    // v2→v3 迁入的纯单偏移老库（timezone IS NULL）：
                    // 唯一偏移与本轮一致时直接静默补录 timezone、零重算；
                    // 多偏移或偏移不符时执行一次性窗口重基。
                    let offsets = agent_day_utc_offsets(&transaction, agent_id)?;
                    if offsets.len() >= 2 {
                        true
                    } else if let Some(&stored_offset) = offsets.iter().next() {
                        parse_rfc3339_offset_seconds(now)
                            .is_some_and(|current_offset| current_offset != stored_offset)
                    } else {
                        false
                    }
                }
            } else {
                false
            }
        } else {
            false
        };

        let replacing_window = version_correcting || timezone_rebasing;
        stats.timezone_rebased = timezone_rebasing;

        // C322: 仅时区重基可以判断「来源丢了数据」; 口径升版 (C199) 的目的就是向下修正多计,
        // 与来源缺失无法区分, 维持整窗替换。
        let detect_loss = timezone_rebasing && !version_correcting;
        let mut preserved_months = BTreeSet::<String>::new();
        if replacing_window {
            for (index, date) in window_days.iter().enumerate() {
                let date = date.as_str();
                let stored: Option<i64> = transaction
                    .query_row(
                        "SELECT total FROM agent_day WHERE agent_id = ?1 AND date = ?2",
                        params![agent_id, date],
                        |row| row.get(0),
                    )
                    .optional()?;
                if detect_loss
                    && date != today
                    && stored.is_some_and(|total| {
                        total > saturating_i64(scanned_around(contribution, window_days, index))
                    })
                {
                    // 换时区只会把用量移到相邻日期: 旧日总量超过扫描在前后共三天的总和,
                    // 说明来源已读不到其中一部分 (清理 / 归档), 替换会永久丢失历史。
                    stats.preserved_days += 1;
                    preserved_months.extend(date.get(..7).map(str::to_owned));
                    continue;
                }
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
            if timezone_rebasing {
                // T51: 西移切换时区可能使旧时区「今日」位于新时区 today 之后（date > today）；
                // 清除这些残留在未来日期上的日桶与日×模型，避免新时区跨入该日时被旧高水位卡死，
                // 同时保留窗口起点之前（>182 天）的全部历史日桶。
                let deleted_future_days = transaction.execute(
                    "DELETE FROM agent_day WHERE agent_id = ?1 AND date > ?2",
                    params![agent_id, today],
                )?;
                stats.corrected_days += deleted_future_days;
                transaction.execute(
                    "DELETE FROM agent_day_model WHERE agent_id = ?1 AND date > ?2",
                    params![agent_id, today],
                )?;
            }
            // 今日临时表按扫描值整体重写 (扫描今日无量时清空)。
            wrote_today = true;
        }

        for (date, bucket) in contribution.by_day.iter().filter(|_| !replacing_window) {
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
                if timezone_rebasing {
                    // T51: 时区重基清除该 agent 全部日期（含西移残留未来日期）的临时表行。
                    transaction.execute(
                        &format!("DELETE FROM {table} WHERE agent_id = ?1"),
                        params![agent_id],
                    )?;
                } else {
                    transaction.execute(
                        &format!("DELETE FROM {table} WHERE agent_id = ?1 AND date = ?2"),
                        params![agent_id, today],
                    )?;
                }
            }
            write_today_tables(&transaction, agent_id, contribution, today)?;
        }

        // C199 / T51: 窗口替换轮中起始日在窗口内的整月按扫描值替换 (扫描没有的月份删除)。
        let covered_months: BTreeSet<&str> = if replacing_window {
            window_days
                .iter()
                .filter(|date| date.ends_with("-01"))
                .filter_map(|date| date.get(..7))
                .collect()
        } else {
            BTreeSet::new()
        };
        for month in &covered_months {
            if preserved_months.contains(*month) {
                // C322: 本月有保留的日期, 扫描的月桶不完整 —— 由落库后的日×模型行重新汇总。
                rebuild_month_from_days(&transaction, agent_id, month)?;
                stats.written_months += 1;
            } else if !contribution.models_by_month.contains_key(*month) {
                transaction.execute(
                    "DELETE FROM agent_month_model WHERE agent_id = ?1 AND month = ?2",
                    params![agent_id, month],
                )?;
            }
        }
        if timezone_rebasing {
            // T51: 西移跨月时清除残留在未来月份上的月×模型行。
            if let Some(today_month) = today.get(..7) {
                transaction.execute(
                    "DELETE FROM agent_month_model WHERE agent_id = ?1 AND month > ?2",
                    params![agent_id, today_month],
                )?;
            }
        }

        // 月×模型: 新月份总量 >= 存量 SUM(total) 才整月替换 (窗口替换轮的整月覆盖除外)。
        for (month, models) in &contribution.models_by_month {
            let month = month.as_str();
            let replace = covered_months.contains(month);
            if replace && preserved_months.contains(month) {
                continue;
            }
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
            write_month_models(&transaction, agent_id, month, &ordered)?;
            stats.written_months += 1;
        }

        // 来源探测状态: last_scan_at 每轮更新, last_found_at 仅在 found 时更新。
        // C199: 派生口径版本只在来源可见时前进 (取大, 降级运行旧版本不回退);
        // T51: IANA 时区与重基标记同样只在来源可见且带有效窗口时更新; 来源不可见时
        // 不重基、不改写 timezone / needs_timezone_rebase, 等来源重新出现后再重基。
        let version = i64::from(derivation_version);
        if found {
            if let Some(requested_tz) = timezone_name.filter(|_| !window_days.is_empty()) {
                transaction.execute(
                    "INSERT INTO agent_state (
                         agent_id, last_scan_at, last_found_at,
                         derivation_version, timezone, needs_timezone_rebase
                     )
                     VALUES (?1, ?2, ?2, ?3, ?4, 0)
                     ON CONFLICT (agent_id) DO UPDATE SET
                         last_scan_at = excluded.last_scan_at,
                         last_found_at = excluded.last_found_at,
                         derivation_version = MAX(
                             agent_state.derivation_version,
                             excluded.derivation_version
                         ),
                         timezone = excluded.timezone,
                         needs_timezone_rebase = 0",
                    params![agent_id, now, version, requested_tz],
                )?;
            } else {
                transaction.execute(
                    "INSERT INTO agent_state (
                         agent_id, last_scan_at, last_found_at,
                         derivation_version, timezone, needs_timezone_rebase
                     )
                     VALUES (?1, ?2, ?2, ?3, NULL, 0)
                     ON CONFLICT (agent_id) DO UPDATE SET
                         last_scan_at = excluded.last_scan_at,
                         last_found_at = excluded.last_found_at,
                         derivation_version = MAX(
                             agent_state.derivation_version,
                             excluded.derivation_version
                         )",
                    params![agent_id, now, version],
                )?;
            }
        } else {
            transaction.execute(
                "INSERT INTO agent_state (
                     agent_id, last_scan_at, last_found_at,
                     derivation_version, timezone, needs_timezone_rebase
                 )
                 VALUES (?1, ?2, NULL, ?3, NULL, 0)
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
        // C257/C286: 写后 -wal/-shm 可能已重建，经 collector-sqlite 重新收紧为 0600。
        collector_sqlite::restrict_sidecar_files(&self.connection);
        Ok(stats)
    }
}

/// 扫描在窗口第 `index` 天及其前后各一天的总量之和 (C322)。
fn scanned_around(contribution: &UsageContribution, window_days: &[String], index: usize) -> u64 {
    window_days[index.saturating_sub(1)..window_days.len().min(index + 2)]
        .iter()
        .filter_map(|date| contribution.by_day.get(date))
        .fold(0, |sum, bucket| sum.saturating_add(bucket.total))
}

/// 用已落库的日×模型行重写某个整月的月×模型行 (C322)。
fn rebuild_month_from_days(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
    month: &str,
) -> Result<(), HistoryError> {
    let mut models = BTreeMap::<String, TokenBucket>::new();
    let mut statement = transaction.prepare(
        "SELECT model, bucket_json FROM agent_day_model
         WHERE agent_id = ?1 AND date >= ?2 || '-01' AND date <= ?2 || '-31'",
    )?;
    let rows = statement.query_map(params![agent_id, month], |row| {
        Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
    })?;
    for row in rows {
        let (model, bucket_json) = row?;
        models
            .entry(model)
            .or_default()
            .merge(&serde_json::from_str(&bucket_json)?);
    }
    write_month_models(transaction, agent_id, month, &ordered_models(&models))
}

/// 整体替换某月的月×模型行。
fn write_month_models(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
    month: &str,
    ordered: &[(&String, &TokenBucket)],
) -> Result<(), HistoryError> {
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
    Ok(())
}

fn agent_has_prior_data(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
) -> Result<bool, HistoryError> {
    let found: i64 = transaction.query_row(
        "SELECT EXISTS(SELECT 1 FROM agent_day WHERE agent_id = ?1)
             OR EXISTS(SELECT 1 FROM agent_month_model WHERE agent_id = ?1)
             OR EXISTS(SELECT 1 FROM agent_today_model WHERE agent_id = ?1)
             OR EXISTS(SELECT 1 FROM agent_hour WHERE agent_id = ?1)
             OR EXISTS(SELECT 1 FROM agent_hour_model WHERE agent_id = ?1)
             OR EXISTS(SELECT 1 FROM agent_project WHERE agent_id = ?1)",
        params![agent_id],
        |row| row.get(0),
    )?;
    Ok(found != 0)
}

fn agent_day_utc_offsets(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
) -> Result<BTreeSet<i32>, HistoryError> {
    let mut statement =
        transaction.prepare("SELECT updated_at FROM agent_day WHERE agent_id = ?1")?;
    let mut rows = statement.query(params![agent_id])?;
    let mut offsets = BTreeSet::new();
    while let Some(row) = rows.next()? {
        let updated_at: String = row.get(0)?;
        if let Some(offset) = parse_rfc3339_offset_seconds(&updated_at) {
            offsets.insert(offset);
        }
    }
    Ok(offsets)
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
