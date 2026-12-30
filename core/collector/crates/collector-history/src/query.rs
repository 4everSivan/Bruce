//! 按请求窗口把台账投影回 `UsageContribution` 形状, 并读取今日明细与来源状态。

use crate::error::HistoryError;
use crate::schema::HOURS_PER_DAY;
use crate::store::HistoryStore;
use collector_domain::{
    parse_rfc3339_offset_seconds, CollectionWindow, ModelDelta, ProjectDelta, TokenBucket,
    UsageContribution,
};
use rusqlite::{params, OptionalExtension};
use std::collections::{BTreeMap, BTreeSet};

/// 按窗口从台账投影出的读数。`contribution` 直接交给既有 `UsageAccumulator`
/// 计价; `has_data` / `last_found_at` 支撑来源消失时的 `status=history`。
#[derive(Debug, Clone)]
pub struct StoredWindow {
    pub contribution: UsageContribution,
    pub has_data: bool,
    pub last_found_at: Option<String>,
}

impl HistoryStore {
    /// 按请求窗口把台账投影回 `UsageContribution` 形状。
    ///
    /// C257: 多次 SELECT 包在同一个只读事务内，保证日/月/今日明细来自同一快照。
    pub fn load(
        &self,
        agent_id: &str,
        window: &CollectionWindow,
    ) -> Result<StoredWindow, HistoryError> {
        self.connection.execute_batch("BEGIN DEFERRED")?;
        let result = self.load_locked(agent_id, window);
        match &result {
            Ok(_) => {
                if let Err(error) = self.connection.execute_batch("COMMIT") {
                    let _ = self.connection.execute_batch("ROLLBACK");
                    return Err(error.into());
                }
            }
            Err(_) => {
                let _ = self.connection.execute_batch("ROLLBACK");
            }
        }
        result
    }

    fn load_locked(
        &self,
        agent_id: &str,
        window: &CollectionWindow,
    ) -> Result<StoredWindow, HistoryError> {
        let mut contribution = UsageContribution {
            by_day: BTreeMap::new(),
            models_by_month: BTreeMap::new(),
            models_today: Vec::new(),
            projects_today: Vec::new(),
            hours: vec![0u64; HOURS_PER_DAY],
            models_by_day: BTreeMap::new(),
            hour_models_today: BTreeMap::new(),
            units: Vec::new(),
        };
        let mut has_data = false;
        let mut months_seen = BTreeSet::new();

        // C260: 按窗口日期区间一次拉取日桶 / 日×模型 / 月×模型，替代逐日逐月
        // 无缓存 prepare（366 天 × 10 Agent 曾达 7,300+ 次查询）。
        if let (Some(first_date), Some(last_date)) =
            (window.day_list.first(), window.day_list.last())
        {
            let mut buckets: BTreeMap<String, TokenBucket> = BTreeMap::new();
            {
                let mut statement = self.connection.prepare(
                    "SELECT date, bucket_json FROM agent_day
                     WHERE agent_id = ?1 AND date BETWEEN ?2 AND ?3 ORDER BY date",
                )?;
                let mut rows = statement.query(params![agent_id, first_date, last_date])?;
                while let Some(row) = rows.next()? {
                    let date: String = row.get(0)?;
                    let json: String = row.get(1)?;
                    buckets.insert(date, serde_json::from_str(&json)?);
                }
            }

            let mut day_models: BTreeMap<String, BTreeMap<String, TokenBucket>> = BTreeMap::new();
            {
                let mut statement = self.connection.prepare(
                    "SELECT date, model, bucket_json FROM agent_day_model
                     WHERE agent_id = ?1 AND date BETWEEN ?2 AND ?3 ORDER BY date, ordinal",
                )?;
                let mut rows = statement.query(params![agent_id, first_date, last_date])?;
                while let Some(row) = rows.next()? {
                    let date: String = row.get(0)?;
                    let model: String = row.get(1)?;
                    let json: String = row.get(2)?;
                    let bucket: TokenBucket = serde_json::from_str(&json)?;
                    if bucket.total > 0 {
                        day_models.entry(date).or_default().insert(model, bucket);
                    }
                }
            }

            for date in &window.day_list {
                if let Some(bucket) = buckets.remove(date.as_str()) {
                    has_data = true;
                    if bucket.total > 0 {
                        contribution.by_day.insert(date.clone(), bucket);
                    }
                }
                if let Some(models) = day_models.remove(date.as_str()) {
                    if !models.is_empty() {
                        contribution.models_by_day.insert(date.clone(), models);
                    }
                }
                if let Some(month) = date.get(..7) {
                    months_seen.insert(month.to_owned());
                }
            }

            if let (Some(first_month), Some(last_month)) = (first_date.get(..7), last_date.get(..7))
            {
                let mut month_models: BTreeMap<String, BTreeMap<String, TokenBucket>> =
                    BTreeMap::new();
                let mut statement = self.connection.prepare(
                    "SELECT month, model, bucket_json FROM agent_month_model
                     WHERE agent_id = ?1 AND month BETWEEN ?2 AND ?3 ORDER BY month, ordinal",
                )?;
                let mut rows = statement.query(params![agent_id, first_month, last_month])?;
                while let Some(row) = rows.next()? {
                    let month: String = row.get(0)?;
                    let model: String = row.get(1)?;
                    let json: String = row.get(2)?;
                    let bucket: TokenBucket = serde_json::from_str(&json)?;
                    if bucket.total > 0 {
                        month_models.entry(month).or_default().insert(model, bucket);
                    }
                }
                drop(rows);
                drop(statement);
                for month in &months_seen {
                    if let Some(models) = month_models.remove(month.as_str()) {
                        if !models.is_empty() {
                            has_data = true;
                            contribution.models_by_month.insert(month.clone(), models);
                        }
                    }
                }
            }
        }

        let stored_state: Option<(Option<String>, Option<String>, i64)> = self
            .connection
            .query_row(
                "SELECT last_found_at, timezone, needs_timezone_rebase
                 FROM agent_state
                 WHERE agent_id = ?1",
                params![agent_id],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()?;
        let (last_found_at, stored_timezone, needs_timezone_rebase) = match stored_state {
            Some((last_found, tz, needs_rebase)) => (last_found, tz, needs_rebase != 0),
            None => (None, None, false),
        };
        // T51: 未重基的异时区来源（found=false 尚未触发重基，或迁移标记未清零）保留日/月
        // 历史投影，但跳过今日临时表，避免把旧时区小时桶混入新时区逐小时分布。
        let skip_today_tables = if needs_timezone_rebase {
            true
        } else if let Some(ref stored_tz) = stored_timezone {
            stored_tz != &window.timezone_name
        } else {
            self.stored_day_offsets_mismatch_window(agent_id, window)?
        };

        if !skip_today_tables {
            contribution.models_today = self.load_today_models(agent_id, &window.today)?;
            contribution.projects_today = self.load_today_projects(agent_id, &window.today)?;
            contribution.hours = self.load_hours(agent_id, &window.today)?;
            contribution.hour_models_today = self.load_hour_models(agent_id, &window.today)?;

            if !has_data {
                has_data = self.has_today_rows(agent_id, &window.today)?;
            }
        }

        Ok(StoredWindow {
            contribution,
            has_data,
            last_found_at,
        })
    }

    /// v2→v3 迁入且尚未记录 IANA 时区的来源：若既有 `agent_day` 偏移多于 1 个或唯一偏移
    /// 与当前窗口偏移不符，则判定为未重基异时区状态。
    fn stored_day_offsets_mismatch_window(
        &self,
        agent_id: &str,
        window: &CollectionWindow,
    ) -> Result<bool, HistoryError> {
        let mut statement = self
            .connection
            .prepare("SELECT updated_at FROM agent_day WHERE agent_id = ?1")?;
        let mut rows = statement.query(params![agent_id])?;
        let mut offsets = BTreeSet::new();
        while let Some(row) = rows.next()? {
            let updated_at: String = row.get(0)?;
            if let Some(offset) = parse_rfc3339_offset_seconds(&updated_at) {
                offsets.insert(offset);
                if offsets.len() >= 2 {
                    return Ok(true);
                }
            }
        }
        let Some(&stored_offset) = offsets.iter().next() else {
            return Ok(false);
        };
        Ok(parse_rfc3339_offset_seconds(&window.generated_at())
            .is_some_and(|window_offset| window_offset != stored_offset))
    }

    /// 最近一次来源探测成功的时间; 从未发现过来源时为 `None`。
    #[cfg(test)]
    pub(crate) fn last_found_at(&self, agent_id: &str) -> Result<Option<String>, HistoryError> {
        let value: Option<Option<String>> = self
            .connection
            .query_row(
                "SELECT last_found_at FROM agent_state WHERE agent_id = ?1",
                params![agent_id],
                |row| row.get(0),
            )
            .optional()?;
        Ok(value.flatten())
    }

    /// 该 agent 在台账内是否存有任何历史数据 (不限窗口)。
    #[cfg(test)]
    pub(crate) fn has_any_data(&self, agent_id: &str) -> Result<bool, HistoryError> {
        let found: i64 = self.connection.query_row(
            "SELECT EXISTS(SELECT 1 FROM agent_day WHERE agent_id = ?1)
                 OR EXISTS(SELECT 1 FROM agent_today_model WHERE agent_id = ?1)
                 OR EXISTS(SELECT 1 FROM agent_hour WHERE agent_id = ?1)
                 OR EXISTS(SELECT 1 FROM agent_hour_model WHERE agent_id = ?1)
                 OR EXISTS(SELECT 1 FROM agent_project WHERE agent_id = ?1)",
            params![agent_id],
            |row| row.get(0),
        )?;
        Ok(found != 0)
    }

    fn load_today_models(
        &self,
        agent_id: &str,
        today: &str,
    ) -> Result<Vec<ModelDelta>, HistoryError> {
        let mut statement = self.connection.prepare(
            "SELECT model, bucket_json FROM agent_today_model
             WHERE agent_id = ?1 AND date = ?2 ORDER BY ordinal",
        )?;
        let mut rows = statement.query(params![agent_id, today])?;
        let mut models = Vec::new();
        while let Some(row) = rows.next()? {
            let model: String = row.get(0)?;
            let json: String = row.get(1)?;
            models.push(ModelDelta {
                model,
                bucket: serde_json::from_str(&json)?,
            });
        }
        Ok(models)
    }

    fn load_today_projects(
        &self,
        agent_id: &str,
        today: &str,
    ) -> Result<Vec<ProjectDelta>, HistoryError> {
        let mut statement = self.connection.prepare(
            "SELECT project, total FROM agent_project
             WHERE agent_id = ?1 AND date = ?2 ORDER BY ordinal",
        )?;
        let mut rows = statement.query(params![agent_id, today])?;
        let mut projects = Vec::new();
        while let Some(row) = rows.next()? {
            let name: String = row.get(0)?;
            let total: i64 = row.get(1)?;
            projects.push(ProjectDelta {
                name,
                total: u64::try_from(total).unwrap_or_default(),
            });
        }
        Ok(projects)
    }

    fn load_hours(&self, agent_id: &str, today: &str) -> Result<Vec<u64>, HistoryError> {
        let mut statement = self
            .connection
            .prepare("SELECT hour, total FROM agent_hour WHERE agent_id = ?1 AND date = ?2")?;
        let mut rows = statement.query(params![agent_id, today])?;
        let mut hours = vec![0u64; HOURS_PER_DAY];
        while let Some(row) = rows.next()? {
            let hour: i64 = row.get(0)?;
            let total: i64 = row.get(1)?;
            if let Ok(hour) = usize::try_from(hour) {
                if hour < hours.len() {
                    hours[hour] = u64::try_from(total).unwrap_or_default();
                }
            }
        }
        Ok(hours)
    }

    fn load_hour_models(
        &self,
        agent_id: &str,
        today: &str,
    ) -> Result<BTreeMap<u8, BTreeMap<String, TokenBucket>>, HistoryError> {
        let mut statement = self.connection.prepare(
            "SELECT hour, model, bucket_json FROM agent_hour_model
             WHERE agent_id = ?1 AND date = ?2 ORDER BY hour, ordinal",
        )?;
        let mut rows = statement.query(params![agent_id, today])?;
        let mut hours: BTreeMap<u8, BTreeMap<String, TokenBucket>> = BTreeMap::new();
        while let Some(row) = rows.next()? {
            let hour: i64 = row.get(0)?;
            let model: String = row.get(1)?;
            let json: String = row.get(2)?;
            let bucket: TokenBucket = serde_json::from_str(&json)?;
            if let Ok(hour) = u8::try_from(hour) {
                if (hour as usize) < HOURS_PER_DAY && bucket.total > 0 {
                    hours.entry(hour).or_default().insert(model, bucket);
                }
            }
        }
        Ok(hours)
    }

    fn has_today_rows(&self, agent_id: &str, today: &str) -> Result<bool, HistoryError> {
        let found: i64 = self.connection.query_row(
            "SELECT EXISTS(SELECT 1 FROM agent_today_model WHERE agent_id = ?1 AND date = ?2)
                 OR EXISTS(SELECT 1 FROM agent_hour WHERE agent_id = ?1 AND date = ?2)
                 OR EXISTS(SELECT 1 FROM agent_hour_model WHERE agent_id = ?1 AND date = ?2)
                 OR EXISTS(SELECT 1 FROM agent_project WHERE agent_id = ?1 AND date = ?2)",
            params![agent_id, today],
            |row| row.get(0),
        )?;
        Ok(found != 0)
    }
}
