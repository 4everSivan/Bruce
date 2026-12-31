//! 单调合并一轮扫描贡献 (含 C199 派生口径版本修正与 T51 跨时区/迁移自愈窗口重基)
//! 与今日临时表的整体重写。

use crate::bucket::{encode_bucket, ordered_models, saturating_i64};
use crate::error::HistoryError;
use crate::schema::{BASELINE_DERIVATION_VERSION, HOURS_PER_DAY, TEMP_CLEANUP_SQL};
use crate::store::HistoryStore;
use crate::unit_ledger::{self, PriorRequestEvidence};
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
    /// C340: 本轮因扫描不完整（存在 I/O 或解析损坏）而保留了已有可信历史。
    pub incomplete_scan_kept: bool,
}

struct StoredAgentState {
    derivation_version: i64,
    timezone: Option<String>,
    needs_timezone_rebase: bool,
    legacy_timezone: Option<String>,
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
            None,
            true,
            &[],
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
            None,
            true,
            &[],
        )
    }

    /// 按当前采集窗口、扫描完整性标记与更新前请求级证据合并一轮扫描贡献 (C199 + T51 + C340)。
    #[allow(clippy::too_many_arguments)]
    pub fn merge_window(
        &mut self,
        agent_id: &str,
        contribution: &UsageContribution,
        found: bool,
        window: &CollectionWindow,
        now: &str,
        derivation_version: u32,
        scan_complete: bool,
        prior_requests: &[PriorRequestEvidence],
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
            Some(window),
            scan_complete,
            prior_requests,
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
        window_opt: Option<&CollectionWindow>,
        scan_complete: bool,
        prior_requests: &[PriorRequestEvidence],
    ) -> Result<MergeStats, HistoryError> {
        let transaction = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut stats = MergeStats::default();
        let mut wrote_today = false;
        let stored_state: Option<StoredAgentState> = transaction
            .query_row(
                "SELECT derivation_version, timezone, needs_timezone_rebase, legacy_timezone
                 FROM agent_state
                 WHERE agent_id = ?1",
                params![agent_id],
                |row| {
                    let needs_rebase: i64 = row.get(2)?;
                    Ok(StoredAgentState {
                        derivation_version: row.get(0)?,
                        timezone: row.get(1)?,
                        needs_timezone_rebase: needs_rebase != 0,
                        legacy_timezone: row.get(3)?,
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

        // C340: 存在原子贡献单元（或库内已建该 agent 的单元台账）时走按身份守恒投影路径：
        // 彻底杜绝同日部分失源覆盖、同键跨月倒序/升级双计与跨时区重基失源/双计。
        if found {
            if let Some(window) = window_opt {
                if !contribution.units.is_empty()
                    || unit_ledger::agent_has_units(&transaction, agent_id)?
                {
                    let stored_tz = stored_state
                        .as_ref()
                        .and_then(|state| state.timezone.as_deref());
                    let stored_legacy_tz = stored_state
                        .as_ref()
                        .and_then(|state| state.legacy_timezone.as_deref());
                    let stored_needs_rebase = stored_state
                        .as_ref()
                        .is_some_and(|state| state.needs_timezone_rebase);
                    let projection = unit_ledger::merge_units_and_project(
                        &transaction,
                        agent_id,
                        contribution,
                        window,
                        now,
                        stored_tz,
                        stored_legacy_tz,
                        stored_needs_rebase,
                        version_correcting,
                        timezone_rebasing,
                        scan_complete,
                        prior_requests,
                        &mut stats,
                    )?;
                    for table in [
                        "agent_today_model",
                        "agent_hour",
                        "agent_hour_model",
                        "agent_project",
                    ] {
                        if timezone_rebasing {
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
                    // C340 (P0-01 / P1-02): 用台账精确投影覆盖今日模型、逐小时总量与逐小时模型，
                    // 保证同日部分失源下今日总量与逐小时汇总一致（不虚构无时间戳遗留历史的小时分布）。
                    if !projection.today_models.is_empty() {
                        transaction.execute(
                            "DELETE FROM agent_today_model WHERE agent_id = ?1 AND date = ?2",
                            params![agent_id, today],
                        )?;
                        let ordered = ordered_models(&projection.today_models);
                        for (ordinal, (model, bucket)) in ordered.into_iter().enumerate() {
                            transaction.execute(
                                "INSERT INTO agent_today_model
                                     (agent_id, date, model, ordinal, total, bucket_json)
                                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                                params![
                                    agent_id,
                                    today,
                                    model,
                                    ordinal as i64,
                                    saturating_i64(bucket.total),
                                    encode_bucket(bucket)?,
                                ],
                            )?;
                        }
                    }
                    if projection.today_hours.iter().any(|&v| v > 0) {
                        transaction.execute(
                            "DELETE FROM agent_hour WHERE agent_id = ?1 AND date = ?2",
                            params![agent_id, today],
                        )?;
                        for (hour, total) in projection.today_hours.iter().enumerate() {
                            if *total == 0 {
                                continue;
                            }
                            transaction.execute(
                                "INSERT INTO agent_hour (agent_id, date, hour, total)
                                 VALUES (?1, ?2, ?3, ?4)",
                                params![agent_id, today, hour as i64, saturating_i64(*total)],
                            )?;
                        }
                    }
                    if !projection.today_hour_models.is_empty() {
                        transaction.execute(
                            "DELETE FROM agent_hour_model WHERE agent_id = ?1 AND date = ?2",
                            params![agent_id, today],
                        )?;
                        for (hour, models) in &projection.today_hour_models {
                            let ordered = ordered_models(models);
                            for (ordinal, (model, bucket)) in ordered.into_iter().enumerate() {
                                transaction.execute(
                                    "INSERT INTO agent_hour_model
                                         (agent_id, date, hour, model, ordinal, total, bucket_json)
                                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                                    params![
                                        agent_id,
                                        today,
                                        i64::from(*hour),
                                        model,
                                        ordinal as i64,
                                        saturating_i64(bucket.total),
                                        encode_bucket(bucket)?,
                                    ],
                                )?;
                            }
                        }
                    }
                    let version = i64::from(derivation_version);
                    let needs_rebase_flag = i64::from(projection.has_unrebased_legacy);
                    let next_legacy_tz = if projection.clear_legacy_timezone {
                        None
                    } else {
                        stored_legacy_tz.or(stored_tz).map(str::to_owned)
                    };
                    transaction.execute(
                        "INSERT INTO agent_state (
                             agent_id, last_scan_at, last_found_at,
                             derivation_version, timezone, needs_timezone_rebase, legacy_timezone
                         )
                         VALUES (?1, ?2, ?2, ?3, ?4, ?5, ?6)
                         ON CONFLICT (agent_id) DO UPDATE SET
                             last_scan_at = excluded.last_scan_at,
                             last_found_at = excluded.last_found_at,
                             derivation_version = MAX(
                                 agent_state.derivation_version,
                                 excluded.derivation_version
                             ),
                             timezone = excluded.timezone,
                             needs_timezone_rebase = excluded.needs_timezone_rebase,
                             legacy_timezone = excluded.legacy_timezone",
                        params![
                            agent_id,
                            now,
                            version,
                            window.timezone_name,
                            needs_rebase_flag,
                            next_legacy_tz
                        ],
                    )?;
                    for sql in TEMP_CLEANUP_SQL {
                        transaction.execute(sql, params![today])?;
                    }
                    transaction.commit()?;
                    collector_sqlite::restrict_sidecar_files(&self.connection);
                    return Ok(stats);
                }
            }
        }

        let replacing_window = version_correcting || timezone_rebasing;
        stats.timezone_rebased = timezone_rebasing;

        // C322 / C340: 仅时区重基可以判断「来源丢了数据」; 口径升版 (C199) 的目的就是向下修正多计,
        // 与来源缺失无法区分, 维持整窗替换。
        let detect_loss = timezone_rebasing && !version_correcting;
        let mut preserved_months = BTreeSet::<String>::new();
        let mut defer_rebase_completion = false;
        if replacing_window {
            // C340: 按旧日记录的 UTC 偏移与新时区偏移差计算实际跨日位移区间 [min_shift, max_shift]，
            // 覆盖 >24h（跨两个自然日，如 UTC-11 -> UTC+14）时差，同时识别与保留日相邻的移入冲突。
            let (min_shift, max_shift) = if detect_loss {
                timezone_shift_bounds(&transaction, agent_id, now)?
            } else {
                (-1, 1)
            };
            let mut stored_by_index: Vec<Option<i64>> = Vec::with_capacity(window_days.len());
            let mut preserved_indices = BTreeSet::<usize>::new();
            for (index, date) in window_days.iter().enumerate() {
                let stored: Option<i64> = transaction
                    .query_row(
                        "SELECT total FROM agent_day WHERE agent_id = ?1 AND date = ?2",
                        params![agent_id, date.as_str()],
                        |row| row.get(0),
                    )
                    .optional()?;
                if detect_loss
                    && date.as_str() != today
                    && stored.is_some_and(|total| {
                        !scan_complete
                            || total
                                > saturating_i64(scanned_around(
                                    contribution,
                                    window_days,
                                    index,
                                    min_shift,
                                    max_shift,
                                ))
                    })
                {
                    preserved_indices.insert(index);
                }
                stored_by_index.push(stored);
            }
            // C340: 与保留日沿实际时区位移方向相邻且扫描值高于存量的日期，可能包含来自保留日的
            // 迁移事件（未证明互斥），严禁与保留日混加导致双计；保留旧值并保持 needs_timezone_rebase=1
            // 待来源完整恢复后自动重基收敛。
            let mut conflict_indices = BTreeSet::<usize>::new();
            if detect_loss && !preserved_indices.is_empty() {
                for &preserved in &preserved_indices {
                    for shift in min_shift..=max_shift {
                        if shift == 0 {
                            continue;
                        }
                        let Ok(target) = usize::try_from(preserved as i64 + shift) else {
                            continue;
                        };
                        if target >= window_days.len()
                            || preserved_indices.contains(&target)
                            || window_days[target].as_str() == today
                        {
                            continue;
                        }
                        let scanned = contribution
                            .by_day
                            .get(&window_days[target])
                            .map_or(0, |b| b.total);
                        let stored = stored_by_index[target].unwrap_or(0);
                        if saturating_i64(scanned) > stored {
                            conflict_indices.insert(target);
                        }
                    }
                }
            }
            if !conflict_indices.is_empty() || (detect_loss && !scan_complete) {
                defer_rebase_completion = true;
            }
            for (index, date) in window_days.iter().enumerate() {
                let date = date.as_str();
                let stored = stored_by_index[index];
                if preserved_indices.contains(&index) {
                    stats.preserved_days += 1;
                    preserved_months.extend(date.get(..7).map(str::to_owned));
                    continue;
                }
                if conflict_indices.contains(&index) {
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
                let total_changed = stored != bucket.map(|bucket| saturating_i64(bucket.total));
                if total_changed {
                    stats.corrected_days += 1;
                }
                // C340: 仅当扫描带该日模型明细、或该日被清空、或该日总量已变化时才更新 agent_day_model；
                // 超 31 天且总量未变的仍可读旧日保留早年已落库的日模型明细（防止 priorAndLive 丢失）。
                if let Some(models) = contribution.models_by_day.get(date) {
                    transaction.execute(
                        "DELETE FROM agent_day_model WHERE agent_id = ?1 AND date = ?2",
                        params![agent_id, date],
                    )?;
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
                } else if bucket.is_none() || total_changed {
                    transaction.execute(
                        "DELETE FROM agent_day_model WHERE agent_id = ?1 AND date = ?2",
                        params![agent_id, date],
                    )?;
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
            // C340: 无法核实扫描完整性（存在 I/O 或损坏行）时，保留已有可信历史，不以残缺子集覆盖。
            if !scan_complete && stored.is_some() {
                stats.kept_days += 1;
                stats.incomplete_scan_kept = true;
                continue;
            }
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
                // C322 / C340: 仅当日模型完整覆盖整月日账时才由日行重建整月；
                // 禁止以空表或残缺日模型覆盖可信整月（超 31 天旧月保持可信整月）。
                if rebuild_month_from_days_if_complete(&transaction, agent_id, month)? {
                    stats.written_months += 1;
                } else {
                    stats.kept_months += 1;
                }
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
            if !replace {
                if !scan_complete && stored > 0 {
                    stats.kept_months += 1;
                    stats.incomplete_scan_kept = true;
                    continue;
                }
                let day_total_in_month: i64 = transaction.query_row(
                    "SELECT COALESCE(SUM(total), 0) FROM agent_day
                     WHERE agent_id = ?1 AND date >= ?2 || '-01' AND date <= ?2 || '-31'",
                    params![agent_id, month],
                    |row| row.get(0),
                )?;
                // C340: 当月已有保留历史日（含窗口首月窗口外历史）导致日账合计高于本轮扫描月账时，
                // 先尝试由完整日模型重建整月，禁止用残缺月账覆盖或提前跳过重建。
                if stored > 0
                    && stats.written_days > 0
                    && day_total_in_month > stored
                    && saturating_i64(new_total) < day_total_in_month
                    && month_has_preserved_day(&transaction, agent_id, month, contribution)?
                {
                    if rebuild_month_from_days_if_complete(&transaction, agent_id, month)? {
                        stats.written_months += 1;
                    } else {
                        stats.kept_months += 1;
                    }
                    continue;
                }
                if !replacing_window && saturating_i64(new_total) < stored {
                    stats.kept_months += 1;
                    continue;
                }
            }
            write_month_models(&transaction, agent_id, month, &ordered)?;
            stats.written_months += 1;
        }

        // 来源探测状态: last_scan_at 每轮更新, last_found_at 仅在 found 时更新。
        // C199: 派生口径版本只在来源可见时前进 (取大, 降级运行旧版本不回退);
        // T51: IANA 时区与重基标记同样只在来源可见且带有效窗口时更新; 来源不可见时
        // 不重基、不改写 timezone / needs_timezone_rebase, 等来源重新出现后再重基。
        let version = i64::from(derivation_version);
        let needs_rebase_flag = i64::from(defer_rebase_completion);
        if found {
            if let Some(requested_tz) = timezone_name.filter(|_| !window_days.is_empty()) {
                transaction.execute(
                    "INSERT INTO agent_state (
                         agent_id, last_scan_at, last_found_at,
                         derivation_version, timezone, needs_timezone_rebase
                     )
                     VALUES (?1, ?2, ?2, ?3, ?4, ?5)
                     ON CONFLICT (agent_id) DO UPDATE SET
                         last_scan_at = excluded.last_scan_at,
                         last_found_at = excluded.last_found_at,
                         derivation_version = MAX(
                             agent_state.derivation_version,
                             excluded.derivation_version
                         ),
                         timezone = excluded.timezone,
                         needs_timezone_rebase = excluded.needs_timezone_rebase",
                    params![agent_id, now, version, requested_tz, needs_rebase_flag],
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

/// 计算已有日账 UTC 偏移到本轮 `now` UTC 偏移的自然日位移区间 `[min_shift, max_shift]` (C340)。
/// 覆盖 >24h（如 `UTC-11` 到 `UTC+14` 跨两个自然日）的极端时区切换。
fn timezone_shift_bounds(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
    now: &str,
) -> Result<(i64, i64), HistoryError> {
    let Some(new_offset) = parse_rfc3339_offset_seconds(now) else {
        return Ok((-2, 2));
    };
    let offsets = agent_day_utc_offsets(transaction, agent_id)?;
    if offsets.is_empty() {
        return Ok((-1, 1));
    }
    let mut min_shift = i64::MAX;
    let mut max_shift = i64::MIN;
    for old_offset in offsets {
        let delta = i64::from(new_offset) - i64::from(old_offset);
        min_shift = min_shift.min(delta.div_euclid(86_400));
        max_shift = max_shift.max((delta + 86_399).div_euclid(86_400));
    }
    Ok((min_shift, max_shift))
}

/// 扫描在窗口第 `index` 天及按时区位移范围 `[min_shift, max_shift]` 覆盖的相邻日期总量之和 (C322 / C340)。
fn scanned_around(
    contribution: &UsageContribution,
    window_days: &[String],
    index: usize,
    min_shift: i64,
    max_shift: i64,
) -> u64 {
    let low = min_shift.min(-1);
    let high = max_shift.max(1);
    let start = usize::try_from((index as i64 + low).max(0)).unwrap_or(0);
    let end = usize::try_from((index as i64 + high + 1).max(0))
        .unwrap_or(0)
        .min(window_days.len());
    window_days[start..end]
        .iter()
        .filter_map(|date| contribution.by_day.get(date))
        .fold(0, |sum, bucket| sum.saturating_add(bucket.total))
}

/// 判断 `month` 内是否存在本轮未完整覆盖的已存历史日（缺失日或扫描值小于存量日）(C340)。
fn month_has_preserved_day(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
    month: &str,
    contribution: &UsageContribution,
) -> Result<bool, HistoryError> {
    let mut statement = transaction.prepare(
        "SELECT date, total FROM agent_day
         WHERE agent_id = ?1 AND date >= ?2 || '-01' AND date <= ?2 || '-31'",
    )?;
    let rows = statement.query_map(params![agent_id, month], |row| {
        Ok((row.get::<_, String>(0)?, row.get::<_, i64>(1)?))
    })?;
    for row in rows {
        let (date, stored_total) = row?;
        let scanned_total = contribution
            .by_day
            .get(&date)
            .map_or(0, |bucket| saturating_i64(bucket.total));
        if scanned_total < stored_total {
            return Ok(true);
        }
    }
    Ok(false)
}

/// 仅当日×模型行完整覆盖当月日账总量时，才由已落库的日×模型行重写整月月×模型行 (C322 / C340)。
/// 返回 `true` 表示已重写，`false` 表示日模型残缺/缺失而保留了既有可信月账。
fn rebuild_month_from_days_if_complete(
    transaction: &rusqlite::Transaction<'_>,
    agent_id: &str,
    month: &str,
) -> Result<bool, HistoryError> {
    let day_total: i64 = transaction.query_row(
        "SELECT COALESCE(SUM(total), 0) FROM agent_day
         WHERE agent_id = ?1 AND date >= ?2 || '-01' AND date <= ?2 || '-31'",
        params![agent_id, month],
        |row| row.get(0),
    )?;
    let mut models = BTreeMap::<String, TokenBucket>::new();
    let mut day_model_total: u64 = 0;
    {
        let mut statement = transaction.prepare(
            "SELECT model, bucket_json FROM agent_day_model
             WHERE agent_id = ?1 AND date >= ?2 || '-01' AND date <= ?2 || '-31'",
        )?;
        let rows = statement.query_map(params![agent_id, month], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
        })?;
        for row in rows {
            let (model, bucket_json) = row?;
            let bucket: TokenBucket = serde_json::from_str(&bucket_json)?;
            day_model_total = day_model_total.saturating_add(bucket.total);
            models.entry(model).or_default().merge(&bucket);
        }
    }
    if day_total > 0 && saturating_i64(day_model_total) < day_total {
        // C340: 禁止以缺失或残缺的日模型行替换可信整月。
        return Ok(false);
    }
    write_month_models(transaction, agent_id, month, &ordered_models(&models))?;
    Ok(true)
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
