//! C340: 按贡献单元身份（`agent_unit`）守恒、去重与跨时区无损重投影，
//! 并与 v3 迁入的无源历史保底（`agent_legacy_*`）协同，绝不清空或丢弃已有可信历史。

use crate::bucket::{encode_bucket, ordered_models, saturating_i64};
use crate::error::HistoryError;
use crate::merge::MergeStats;
use collector_domain::{
    date_of_millis_in_tz, CollectionWindow, TokenBucket, TokenTally, UsageContribution,
};
use rusqlite::{params, Transaction};
use std::collections::{BTreeMap, BTreeSet, HashMap};

/// C340 (P0-04): 本轮 `request_log` 更新之前读取的请求级既有入账证据，
/// 用于严格判定旧版跨日/跨月重复入账，替代基于聚合数量的启发式猜测。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PriorRequestEvidence {
    pub request_key: String,
    pub occurred_at: i64,
    pub model: Option<String>,
    pub bucket: TokenBucket,
}

pub(crate) struct UnitProjection {
    pub(crate) today_models: BTreeMap<String, TokenBucket>,
    pub(crate) today_hours: [u64; 24],
    pub(crate) today_hour_models: BTreeMap<u8, BTreeMap<String, TokenBucket>>,
    pub(crate) has_unrebased_legacy: bool,
    pub(crate) clear_legacy_timezone: bool,
}

struct ReconcilableDelta {
    unit_key: String,
    legacy_date: String,
    timestamp_millis: i64,
    model: String,
    delta: TokenBucket,
    observation_points: Vec<(i64, TokenBucket)>,
}

/// C340 (P0-04): 持久化每个贡献单元对旧版 `agent_legacy_*` 的核销状态，
/// 明确记录已核销主日期/金额、跨日影子日期/金额与是否待原始证据收敛。
#[derive(Debug, Clone)]
struct LegacyReconcileRow {
    model: String,
    primary_date: String,
    primary_bucket: TokenBucket,
    shadow_date: Option<String>,
    shadow_bucket: Option<TokenBucket>,
    pending_shadow: bool,
}

pub(crate) fn agent_has_units(
    transaction: &Transaction<'_>,
    agent_id: &str,
) -> Result<bool, HistoryError> {
    let found: i64 = transaction.query_row(
        "SELECT EXISTS(SELECT 1 FROM agent_unit WHERE agent_id = ?1)",
        params![agent_id],
        |row| row.get(0),
    )?;
    Ok(found != 0)
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn merge_units_and_project(
    transaction: &Transaction<'_>,
    agent_id: &str,
    contribution: &UsageContribution,
    window: &CollectionWindow,
    now: &str,
    stored_timezone: Option<&str>,
    stored_legacy_timezone: Option<&str>,
    stored_needs_rebase: bool,
    version_correcting: bool,
    timezone_rebasing: bool,
    scan_complete: bool,
    prior_requests: &[PriorRequestEvidence],
    stats: &mut MergeStats,
) -> Result<UnitProjection, HistoryError> {
    let legacy_tz = stored_legacy_timezone.or(stored_timezone);
    let same_tz_for_legacy =
        !timezone_rebasing && legacy_tz.is_none_or(|tz| tz == window.timezone_name);
    let v2_multi_offset_self_heal =
        stored_needs_rebase && stored_timezone.is_none() && scan_complete;

    // 1. 读取当前库内该 agent 已有全部贡献单元、无源遗留保底（含今日可信小时残量）及核销状态。
    let mut existing_units = load_existing_units(transaction, agent_id)?;
    let (mut legacy_days, mut legacy_day_models, mut legacy_month_models) =
        load_legacy(transaction, agent_id)?;
    let (mut legacy_hours, mut legacy_hour_models) =
        load_legacy_hours(transaction, agent_id, &window.today)?;
    let mut reconcile_map = load_legacy_reconcile(transaction, agent_id)?;

    // 2. C199 口径升版一次性修正：仅在来源完整可见时清掉窗口内旧单元与旧遗留保底。
    let mut units_changed = false;
    let mut legacy_changed = false;
    let mut legacy_hours_changed = false;
    let mut reconcile_changed = false;
    if version_correcting && scan_complete {
        if let (Some(first), Some(last)) = (window.day_list.first(), window.day_list.last()) {
            let mut to_delete = Vec::new();
            for (key, (ts, _, _)) in &existing_units {
                if let Some(date) = window.date_of_millis(*ts) {
                    if date.as_str() >= first.as_str() && date.as_str() <= last.as_str() {
                        to_delete.push(key.clone());
                    }
                }
            }
            for key in to_delete {
                existing_units.remove(&key);
                transaction.execute(
                    "DELETE FROM agent_unit WHERE agent_id = ?1 AND unit_key = ?2",
                    params![agent_id, key],
                )?;
                units_changed = true;
            }
            legacy_days.retain(|d, _| d.as_str() < first.as_str() || d.as_str() > last.as_str());
            legacy_day_models
                .retain(|d, _| d.as_str() < first.as_str() || d.as_str() > last.as_str());
            let covered_months: BTreeSet<&str> = window
                .day_list
                .iter()
                .filter(|d| d.ends_with("-01"))
                .filter_map(|d| d.get(..7))
                .collect();
            legacy_month_models.retain(|m, _| !covered_months.contains(m.as_str()));
            legacy_changed = true;
            if !legacy_hours.is_empty() || !legacy_hour_models.is_empty() {
                legacy_hours.clear();
                legacy_hour_models.clear();
                legacy_hours_changed = true;
            }
        }
    }

    // 3. 按 unit_key 增量写入/更新本轮观测到的贡献单元：
    //    - 缺席单元绝不删除（保留失源历史）；
    //    - 仅当新观测字段覆盖旧观测时更新（防止部分失源令同键最大值退化, P0-04）；
    //    - 只有首次入账的新单元或正向增量才可对旧版 legacy 保底做一次性冲减（保证幂等, P0-01/P0-04）。
    if !scan_complete {
        stats.incomplete_scan_kept = true;
    }
    let has_legacy = !legacy_days.is_empty()
        || !legacy_month_models.is_empty()
        || !legacy_hours.is_empty()
        || !legacy_hour_models.is_empty();
    let mut newly_reconcilable: Vec<ReconcilableDelta> = Vec::new();

    for unit in &contribution.units {
        match existing_units.get(&unit.key) {
            None => {
                let encoded = encode_bucket(&unit.bucket)?;
                transaction.execute(
                    "INSERT INTO agent_unit (
                         agent_id, unit_key, timestamp_millis, model, total, bucket_json
                     )
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                    params![
                        agent_id,
                        unit.key,
                        unit.timestamp_millis,
                        unit.model,
                        saturating_i64(unit.bucket.total),
                        encoded
                    ],
                )?;
                existing_units.insert(
                    unit.key.clone(),
                    (
                        unit.timestamp_millis,
                        unit.model.clone(),
                        unit.bucket.clone(),
                    ),
                );
                units_changed = true;
                if has_legacy {
                    if let Some(legacy_date) =
                        legacy_date_for(unit.timestamp_millis, legacy_tz, window)
                    {
                        newly_reconcilable.push(ReconcilableDelta {
                            unit_key: unit.key.clone(),
                            legacy_date,
                            timestamp_millis: unit.timestamp_millis,
                            model: unit.model.clone(),
                            delta: unit.bucket.clone(),
                            observation_points: unit.observation_points.clone(),
                        });
                    }
                }
            }
            Some((old_ts, old_model, old_bucket)) => {
                // 仅当新观测覆盖旧观测各计数字段时才更新（同键部分失源不得退化, P0-04）。
                if !bucket_covers(&unit.bucket, old_bucket) {
                    continue;
                }
                if !scan_complete && unit.bucket.total < old_bucket.total {
                    continue;
                }
                if *old_ts == unit.timestamp_millis
                    && *old_model == unit.model
                    && *old_bucket == unit.bucket
                {
                    continue;
                }
                let growth_delta = sub_bucket(&unit.bucket, old_bucket);
                let encoded = encode_bucket(&unit.bucket)?;
                transaction.execute(
                    "UPDATE agent_unit
                     SET timestamp_millis = ?3, model = ?4, total = ?5, bucket_json = ?6
                     WHERE agent_id = ?1 AND unit_key = ?2",
                    params![
                        agent_id,
                        unit.key,
                        unit.timestamp_millis,
                        unit.model,
                        saturating_i64(unit.bucket.total),
                        encoded
                    ],
                )?;
                existing_units.insert(
                    unit.key.clone(),
                    (
                        unit.timestamp_millis,
                        unit.model.clone(),
                        unit.bucket.clone(),
                    ),
                );
                units_changed = true;
                if has_legacy && growth_delta.total > 0 {
                    if let Some(legacy_date) =
                        legacy_date_for(unit.timestamp_millis, legacy_tz, window)
                    {
                        newly_reconcilable.push(ReconcilableDelta {
                            unit_key: unit.key.clone(),
                            legacy_date,
                            timestamp_millis: unit.timestamp_millis,
                            model: unit.model.clone(),
                            delta: growth_delta,
                            observation_points: Vec::new(),
                        });
                    }
                }
            }
        }
    }

    // 4. 将库内该 agent 的全部贡献单元按当前 IANA 时区精确投影（含今日逐小时归属, P1-02）。
    let mut unit_days: BTreeMap<String, TokenBucket> = BTreeMap::new();
    let mut unit_day_models: BTreeMap<String, BTreeMap<String, TokenBucket>> = BTreeMap::new();
    let mut unit_month_models: BTreeMap<String, BTreeMap<String, TokenBucket>> = BTreeMap::new();
    let mut today_hours = [0u64; 24];
    let mut today_hour_models: BTreeMap<u8, BTreeMap<String, TokenBucket>> = BTreeMap::new();

    for (ts, model, bucket) in existing_units.values() {
        let Some(date) = window.date_of_millis(*ts) else {
            continue;
        };
        let month = date[..7].to_owned();
        unit_days.entry(date.clone()).or_default().merge(bucket);
        unit_day_models
            .entry(date.clone())
            .or_default()
            .entry(model.clone())
            .or_default()
            .merge(bucket);
        unit_month_models
            .entry(month)
            .or_default()
            .entry(model.clone())
            .or_default()
            .merge(bucket);
        if date == window.today {
            if let Some(hour) = window.hour_of_millis(*ts) {
                today_hours[hour] = today_hours[hour].saturating_add(bucket.total);
                today_hour_models
                    .entry(hour as u8)
                    .or_default()
                    .entry(model.clone())
                    .or_default()
                    .merge(bucket);
            }
        }
    }

    // 5. 仅对本轮首次入账的新单元/正向增量与旧版遗留保底做一次性冲减（按旧时区定位日期并保留分档份额）。
    if has_legacy {
        if v2_multi_offset_self_heal {
            // T51 v2 多偏移混写自愈：已完整覆盖的日期整日以精确单元替换旧虚高值。
            for date in unit_days.keys() {
                if legacy_days.remove(date).is_some() {
                    legacy_changed = true;
                    let month = &date[..7];
                    if let Some(day_map) = legacy_day_models.remove(date) {
                        if let Some(month_map) = legacy_month_models.get_mut(month) {
                            for (model, legacy_model_bucket) in &day_map {
                                if let Some(month_model) = month_map.get_mut(model) {
                                    *month_model = sub_bucket(month_model, legacy_model_bucket);
                                }
                            }
                            month_map.retain(|_, bucket| bucket.total > 0);
                            if month_map.is_empty() {
                                legacy_month_models.remove(month);
                            }
                        }
                    }
                }
            }
            if unit_days.contains_key(&window.today)
                && (!legacy_hours.is_empty() || !legacy_hour_models.is_empty())
            {
                legacy_hours.clear();
                legacy_hour_models.clear();
                legacy_hours_changed = true;
            }
        } else {
            let prior_by_key: HashMap<&str, &PriorRequestEvidence> = prior_requests
                .iter()
                .map(|row| (row.request_key.as_str(), row))
                .collect();
            let has_legacy_evidence = !prior_requests.is_empty();

            // Phase 1（顺序无关）: 先完成本轮全部新单元/正向增量的主日期核销并写入 reconcile_map。
            // 对跨日多时刻单元仅按 `legacy_date` 当日观测上界（且旧版单次仅写影子日时为 0）冲减，
            // 严禁把跨日增长额误扣到同日起始的独立失源历史 (C340 P0-04)。
            for item in &newly_reconcilable {
                let (legacy_date_max, shadow_date) = if !item.observation_points.is_empty() {
                    partition_observation_points(
                        &item.observation_points,
                        &item.legacy_date,
                        legacy_tz,
                        window,
                    )
                } else {
                    (None, None)
                };
                let prev = item
                    .unit_key
                    .strip_prefix("k:")
                    .and_then(|req_key| prior_by_key.get(req_key).copied());
                let prev_date =
                    prev.and_then(|row| legacy_date_for(row.occurred_at, legacy_tz, window));

                let primary_deduct = if let Some(ref s_date) = shadow_date {
                    if prev_date.as_deref() == Some(s_date.as_str()) {
                        // 旧版单次扫描仅将该请求记入 shadow_date，未写入 legacy_date
                        TokenBucket::default()
                    } else if let Some(mut day_max) = legacy_date_max {
                        attach_single_rate_class(&mut day_max, &item.delta);
                        if let Some(prev_row) = prev {
                            field_min_bucket(&day_max, &prev_row.bucket)
                        } else {
                            day_max
                        }
                    } else {
                        item.delta.clone()
                    }
                } else if let Some(prev_row) = prev {
                    let mut capped = field_min_bucket(&item.delta, &prev_row.bucket);
                    attach_single_rate_class(&mut capped, &item.delta);
                    capped
                } else {
                    item.delta.clone()
                };

                if primary_deduct.total > 0 {
                    if subtract_legacy_entry(
                        &mut legacy_days,
                        &mut legacy_day_models,
                        &mut legacy_month_models,
                        &item.legacy_date,
                        &item.model,
                        &primary_deduct,
                    ) {
                        legacy_changed = true;
                    }
                    if same_tz_for_legacy && item.legacy_date == window.today {
                        if let Some(hour) = window.hour_of_millis(item.timestamp_millis) {
                            if subtract_legacy_hour(
                                &mut legacy_hours,
                                &mut legacy_hour_models,
                                hour as u8,
                                &item.model,
                                &primary_deduct,
                            ) {
                                legacy_hours_changed = true;
                            }
                        }
                    }
                }

                reconcile_map
                    .entry(item.unit_key.clone())
                    .and_modify(|existing| {
                        existing.primary_bucket.merge(&primary_deduct);
                        if existing.shadow_date.is_none() && shadow_date.is_some() {
                            existing.shadow_date = shadow_date.clone();
                            existing.pending_shadow = true;
                        }
                    })
                    .or_insert_with(|| LegacyReconcileRow {
                        model: item.model.clone(),
                        primary_date: item.legacy_date.clone(),
                        primary_bucket: primary_deduct,
                        shadow_date: shadow_date.clone(),
                        shadow_bucket: None,
                        pending_shadow: shadow_date.is_some(),
                    });
                reconcile_changed = true;
            }

            // Phase 2（顺序无关 + 证据恢复可收敛）: 仅当具备更新前原始 `request_log` 证据时，
            // 按确定性键序逐一对所有 `pending_shadow == true` 的单元（含历史轮挂起项）核销影子日。
            if has_legacy_evidence {
                let pending_keys: Vec<String> = reconcile_map
                    .iter()
                    .filter(|(_, rec)| rec.pending_shadow && rec.shadow_date.is_some())
                    .map(|(k, _)| k.clone())
                    .collect();
                for unit_key in pending_keys {
                    let Some(rec_snapshot) = reconcile_map.get(&unit_key).cloned() else {
                        continue;
                    };
                    let unit_bucket = existing_units
                        .get(&unit_key)
                        .map(|(_, _, b)| b)
                        .unwrap_or(&rec_snapshot.primary_bucket);
                    if let Some((shadow_date, exact_deduct)) = resolve_shadow_deduction(
                        &unit_key,
                        &rec_snapshot,
                        unit_bucket,
                        legacy_tz,
                        window,
                        prior_requests,
                        &prior_by_key,
                        &reconcile_map,
                        &legacy_days,
                        &legacy_day_models,
                        &legacy_month_models,
                    ) {
                        if subtract_legacy_entry(
                            &mut legacy_days,
                            &mut legacy_day_models,
                            &mut legacy_month_models,
                            &shadow_date,
                            &rec_snapshot.model,
                            &exact_deduct,
                        ) {
                            legacy_changed = true;
                        }
                        if let Some(rec) = reconcile_map.get_mut(&unit_key) {
                            rec.shadow_bucket = Some(exact_deduct);
                            rec.pending_shadow = false;
                            reconcile_changed = true;
                        }
                    } else if let Some(rec) = reconcile_map.get_mut(&unit_key) {
                        // 已校验真实原始旧日志并确认无重复入账，结清待核销状态。
                        rec.pending_shadow = false;
                        reconcile_changed = true;
                    }
                }
            }
        }

        if legacy_changed {
            save_legacy(
                transaction,
                agent_id,
                &legacy_days,
                &legacy_day_models,
                &legacy_month_models,
            )?;
        }
        if legacy_hours_changed {
            save_legacy_hours(
                transaction,
                agent_id,
                &window.today,
                &legacy_hours,
                &legacy_hour_models,
            )?;
        }
        if reconcile_changed {
            save_legacy_reconcile(transaction, agent_id, &reconcile_map)?;
        }
    }

    // C340 (P1-02): 同区升级下将未冲减的 v3 可信小时残量叠加回今日逐小时投影，
    // 跨时区时不误投旧时区小时分布。
    if same_tz_for_legacy {
        for (&hour, &total) in &legacy_hours {
            let idx = usize::from(hour);
            if idx < today_hours.len() {
                today_hours[idx] = today_hours[idx].saturating_add(total);
            }
        }
        for (hour, models) in legacy_hour_models {
            let entry = today_hour_models.entry(hour).or_default();
            for (model, bucket) in models {
                entry.entry(model).or_default().merge(&bucket);
            }
        }
    }

    let legacy_empty = legacy_days.is_empty() && legacy_month_models.is_empty();
    let has_unrebased_legacy =
        !legacy_empty && legacy_tz.is_some_and(|tz| tz != window.timezone_name);

    // 6. 合并「无源遗留保底 + 全部贡献单元投影」；稳态无变化时跳过整表重写 (P2-02)。
    let mut proj_day_models = legacy_day_models;
    for (date, models) in unit_day_models {
        let entry = proj_day_models.entry(date).or_default();
        for (model, bucket) in models {
            entry.entry(model).or_default().merge(&bucket);
        }
    }
    let today_models = proj_day_models
        .get(&window.today)
        .cloned()
        .unwrap_or_default();

    let need_rewrite = units_changed || legacy_changed || timezone_rebasing || version_correcting;
    if need_rewrite {
        let mut proj_days: BTreeMap<String, (TokenBucket, String)> = legacy_days;
        for (date, bucket) in unit_days {
            proj_days
                .entry(date)
                .and_modify(|(existing, updated_at)| {
                    existing.merge(&bucket);
                    *updated_at = now.to_owned();
                })
                .or_insert_with(|| (bucket, now.to_owned()));
        }

        let mut proj_month_models = legacy_month_models;
        for (month, models) in unit_month_models {
            let entry = proj_month_models.entry(month).or_default();
            for (model, bucket) in models {
                entry.entry(model).or_default().merge(&bucket);
            }
        }

        let mut existing_dates = BTreeSet::new();
        {
            let mut stmt = transaction.prepare("SELECT date FROM agent_day WHERE agent_id = ?1")?;
            let mut rows = stmt.query(params![agent_id])?;
            while let Some(row) = rows.next()? {
                existing_dates.insert(row.get::<_, String>(0)?);
            }
        }
        for old_date in existing_dates {
            if !proj_days.contains_key(&old_date) {
                transaction.execute(
                    "DELETE FROM agent_day WHERE agent_id = ?1 AND date = ?2",
                    params![agent_id, old_date],
                )?;
                transaction.execute(
                    "DELETE FROM agent_day_model WHERE agent_id = ?1 AND date = ?2",
                    params![agent_id, old_date],
                )?;
            }
        }
        for (date, (bucket, updated_at)) in &proj_days {
            if bucket.total == 0 {
                continue;
            }
            let encoded = encode_bucket(bucket)?;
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
                    encoded,
                    updated_at
                ],
            )?;
            stats.written_days += 1;
        }

        transaction.execute(
            "DELETE FROM agent_day_model WHERE agent_id = ?1",
            params![agent_id],
        )?;
        for (date, models) in &proj_day_models {
            let ordered = ordered_models(models);
            for (ordinal, (model, bucket)) in ordered.into_iter().enumerate() {
                let encoded = encode_bucket(bucket)?;
                transaction.execute(
                    "INSERT INTO agent_day_model (agent_id, date, model, ordinal, total, bucket_json)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                    params![
                        agent_id,
                        date,
                        model,
                        ordinal as i64,
                        saturating_i64(bucket.total),
                        encoded
                    ],
                )?;
            }
        }

        transaction.execute(
            "DELETE FROM agent_month_model WHERE agent_id = ?1",
            params![agent_id],
        )?;
        for (month, models) in &proj_month_models {
            let ordered = ordered_models(models);
            if ordered.is_empty() {
                continue;
            }
            for (ordinal, (model, bucket)) in ordered.into_iter().enumerate() {
                let encoded = encode_bucket(bucket)?;
                transaction.execute(
                    "INSERT INTO agent_month_model (agent_id, month, model, ordinal, total, bucket_json)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                    params![
                        agent_id,
                        month,
                        model,
                        ordinal as i64,
                        saturating_i64(bucket.total),
                        encoded
                    ],
                )?;
            }
            stats.written_months += 1;
        }
    }

    if timezone_rebasing {
        stats.timezone_rebased = true;
    }

    Ok(UnitProjection {
        today_models,
        today_hours,
        today_hour_models,
        has_unrebased_legacy,
        clear_legacy_timezone: legacy_empty,
    })
}

fn legacy_date_for(
    timestamp_millis: i64,
    legacy_tz: Option<&str>,
    window: &CollectionWindow,
) -> Option<String> {
    legacy_tz
        .and_then(|tz| date_of_millis_in_tz(timestamp_millis, tz))
        .or_else(|| window.date_of_millis(timestamp_millis))
}

/// 判定 `candidate` 是否在全部计数字段上覆盖 `existing`（避免部分失源令同键最大值退化）。
fn bucket_covers(candidate: &TokenBucket, existing: &TokenBucket) -> bool {
    candidate.input >= existing.input
        && candidate.output >= existing.output
        && candidate.cache_read >= existing.cache_read
        && candidate.cache_creation >= existing.cache_creation
        && candidate.cache_creation_1h >= existing.cache_creation_1h
}

/// 在旧时区下将多时刻观测点归组，返回 `(legacy_date 当日字段上界, 最晚跨日 shadow_date)`。
fn partition_observation_points(
    observation_points: &[(i64, TokenBucket)],
    primary_date: &str,
    legacy_tz: Option<&str>,
    window: &CollectionWindow,
) -> (Option<TokenBucket>, Option<String>) {
    let mut legacy_date_max = TokenBucket::default();
    let mut has_primary = false;
    let mut latest_shadow: Option<(i64, String)> = None;
    for (obs_ts, obs_bucket) in observation_points {
        let Some(obs_date) = legacy_date_for(*obs_ts, legacy_tz, window) else {
            continue;
        };
        if obs_date == primary_date {
            field_max_bucket(&mut legacy_date_max, obs_bucket);
            has_primary = true;
        } else if latest_shadow.as_ref().is_none_or(|(ts, _)| *obs_ts >= *ts) {
            latest_shadow = Some((*obs_ts, obs_date));
        }
    }
    (
        has_primary.then_some(legacy_date_max),
        latest_shadow
            .map(|(_, date)| date)
            .filter(|d| d != primary_date),
    )
}

/// C340 (P0-04): 基于更新前原始 `request_log` 证据与持久化 `reconcile_map` 精确核销跨日影子贡献。
///
/// 1. 两条充分必要请求级证明（二选一）：
///    - `prev.occurred_at` 在旧时区直接落在 `shadow_date`；
///    - `prev.occurred_at` 落在 `primary_date` 且 `prev.bucket` 严格超出 `primary_bucket`（起始日上界）。
/// 2. 顺序无关的守恒辅助校验：计算 `shadow_date` 上其他独立请求在 `request_log` 中**尚未核销**的残余
///    贡献（扣除其已在 `reconcile_map` 中核销的金额），确保剩余未解释遗留桶与旧月桶完整覆盖 `prev.bucket`。
#[allow(clippy::too_many_arguments)]
fn resolve_shadow_deduction(
    unit_key: &str,
    rec: &LegacyReconcileRow,
    unit_bucket: &TokenBucket,
    legacy_tz: Option<&str>,
    window: &CollectionWindow,
    prior_requests: &[PriorRequestEvidence],
    prior_by_key: &HashMap<&str, &PriorRequestEvidence>,
    reconcile_map: &BTreeMap<String, LegacyReconcileRow>,
    legacy_days: &BTreeMap<String, (TokenBucket, String)>,
    legacy_day_models: &BTreeMap<String, BTreeMap<String, TokenBucket>>,
    legacy_month_models: &BTreeMap<String, BTreeMap<String, TokenBucket>>,
) -> Option<(String, TokenBucket)> {
    let shadow_date = rec.shadow_date.as_ref()?;
    if shadow_date == &rec.primary_date {
        return None;
    }
    let req_key = unit_key.strip_prefix("k:")?;
    let prev = *prior_by_key.get(req_key)?;
    if prev.model.as_deref().unwrap_or("unknown") != rec.model {
        return None;
    }
    if prev.bucket.total == 0 {
        return None;
    }
    let prev_date = legacy_date_for(prev.occurred_at, legacy_tz, window)?;

    let proven_by_direct_date = prev_date == *shadow_date;
    let proven_by_cross_day_growth =
        prev_date == rec.primary_date && !bucket_covers(&rec.primary_bucket, &prev.bucket);
    if !proven_by_direct_date && !proven_by_cross_day_growth {
        return None;
    }

    let mut deduct_bucket = prev.bucket.clone();
    attach_single_rate_class(&mut deduct_bucket, unit_bucket);

    let (legacy_day, _) = legacy_days.get(shadow_date)?;
    let legacy_day_model = legacy_day_models
        .get(shadow_date)
        .and_then(|map| map.get(&rec.model))?;
    let shadow_month = &shadow_date[..7];
    let legacy_month_model = legacy_month_models
        .get(shadow_month)
        .and_then(|map| map.get(&rec.model))?;

    let mut other_day_all = TokenBucket::default();
    let mut other_day_model = TokenBucket::default();
    for row in prior_requests {
        if row.request_key == prev.request_key {
            continue;
        }
        if legacy_date_for(row.occurred_at, legacy_tz, window).as_deref()
            != Some(shadow_date.as_str())
        {
            continue;
        }
        // 减去该独立请求在 shadow_date 上已通过 Phase 1 / Phase 2 核销的金额，消除顺序依赖。
        let already = reconciled_amount_on_date(reconcile_map, &row.request_key, shadow_date);
        let remaining = sub_bucket(&row.bucket, &already);
        if remaining.total == 0 {
            continue;
        }
        other_day_all.merge(&remaining);
        if row.model.as_deref().unwrap_or("unknown") == rec.model {
            other_day_model.merge(&remaining);
        }
    }
    let unexplained_day = sub_bucket(legacy_day, &other_day_all);
    let unexplained_day_model = sub_bucket(legacy_day_model, &other_day_model);
    if !bucket_covers(&unexplained_day, &deduct_bucket)
        || !bucket_covers(&unexplained_day_model, &deduct_bucket)
        || !bucket_covers(legacy_month_model, &deduct_bucket)
    {
        return None;
    }

    Some((shadow_date.clone(), deduct_bucket))
}

fn reconciled_amount_on_date(
    reconcile_map: &BTreeMap<String, LegacyReconcileRow>,
    request_key: &str,
    date: &str,
) -> TokenBucket {
    let key = format!("k:{request_key}");
    let Some(rec) = reconcile_map.get(&key) else {
        return TokenBucket::default();
    };
    let mut total = TokenBucket::default();
    if rec.primary_date == date {
        total.merge(&rec.primary_bucket);
    }
    if rec.shadow_date.as_deref() == Some(date) {
        if let Some(shadow_bucket) = &rec.shadow_bucket {
            total.merge(shadow_bucket);
        }
    }
    total
}

fn attach_single_rate_class(target: &mut TokenBucket, reference: &TokenBucket) {
    if reference.rate_splits.len() == 1 && target.input >= reference.input {
        if let Some(class) = reference.rate_splits.keys().next() {
            target.rate_splits.insert(
                class.clone(),
                TokenTally {
                    input: target.input,
                    output: target.output,
                    cache_read: target.cache_read,
                    cache_creation: target.cache_creation,
                    cache_creation_1h: target.cache_creation_1h,
                },
            );
        }
    }
}

fn field_min_bucket(a: &TokenBucket, b: &TokenBucket) -> TokenBucket {
    let input = a.input.min(b.input);
    let output = a.output.min(b.output);
    let cache_read = a.cache_read.min(b.cache_read);
    let cache_creation = a.cache_creation.min(b.cache_creation);
    let cache_creation_1h = a
        .cache_creation_1h
        .min(b.cache_creation_1h)
        .min(cache_creation);
    let total = input
        .saturating_add(output)
        .saturating_add(cache_read)
        .saturating_add(cache_creation);
    TokenBucket {
        input,
        output,
        cache_read,
        cache_creation,
        cache_creation_1h,
        total,
        rate_splits: BTreeMap::new(),
    }
}

fn load_legacy_reconcile(
    transaction: &Transaction<'_>,
    agent_id: &str,
) -> Result<BTreeMap<String, LegacyReconcileRow>, HistoryError> {
    let mut map = BTreeMap::new();
    let mut stmt = transaction.prepare(
        "SELECT unit_key, model, primary_date, primary_bucket_json,
                shadow_date, shadow_bucket_json, pending_shadow
         FROM agent_legacy_reconcile
         WHERE agent_id = ?1",
    )?;
    let mut rows = stmt.query(params![agent_id])?;
    while let Some(row) = rows.next()? {
        let unit_key: String = row.get(0)?;
        let model: String = row.get(1)?;
        let primary_date: String = row.get(2)?;
        let primary_raw: String = row.get(3)?;
        let shadow_date: Option<String> = row.get(4)?;
        let shadow_raw: Option<String> = row.get(5)?;
        let pending_shadow: i64 = row.get(6)?;
        let primary_bucket: TokenBucket = serde_json::from_str(&primary_raw)?;
        let shadow_bucket = shadow_raw
            .as_deref()
            .map(serde_json::from_str::<TokenBucket>)
            .transpose()?;
        map.insert(
            unit_key,
            LegacyReconcileRow {
                model,
                primary_date,
                primary_bucket,
                shadow_date,
                shadow_bucket,
                pending_shadow: pending_shadow != 0,
            },
        );
    }
    Ok(map)
}

fn save_legacy_reconcile(
    transaction: &Transaction<'_>,
    agent_id: &str,
    map: &BTreeMap<String, LegacyReconcileRow>,
) -> Result<(), HistoryError> {
    transaction.execute(
        "DELETE FROM agent_legacy_reconcile WHERE agent_id = ?1",
        params![agent_id],
    )?;
    for (unit_key, rec) in map {
        let primary_json = encode_bucket(&rec.primary_bucket)?;
        let shadow_json = rec.shadow_bucket.as_ref().map(encode_bucket).transpose()?;
        transaction.execute(
            "INSERT INTO agent_legacy_reconcile
                 (agent_id, unit_key, model, primary_date, primary_bucket_json,
                  shadow_date, shadow_bucket_json, pending_shadow)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            params![
                agent_id,
                unit_key,
                rec.model,
                rec.primary_date,
                primary_json,
                rec.shadow_date,
                shadow_json,
                i64::from(rec.pending_shadow),
            ],
        )?;
    }
    Ok(())
}

fn field_max_bucket(target: &mut TokenBucket, other: &TokenBucket) {
    target.input = target.input.max(other.input);
    target.output = target.output.max(other.output);
    target.cache_read = target.cache_read.max(other.cache_read);
    target.cache_creation = target.cache_creation.max(other.cache_creation);
    target.cache_creation_1h = target
        .cache_creation_1h
        .max(other.cache_creation_1h)
        .min(target.cache_creation);
    target.total = target
        .input
        .saturating_add(target.output)
        .saturating_add(target.cache_read)
        .saturating_add(target.cache_creation);
}

fn subtract_legacy_hour(
    legacy_hours: &mut BTreeMap<u8, u64>,
    legacy_hour_models: &mut BTreeMap<u8, BTreeMap<String, TokenBucket>>,
    hour: u8,
    model: &str,
    delta: &TokenBucket,
) -> bool {
    let mut changed = false;
    if let Some(total) = legacy_hours.get_mut(&hour) {
        let next = total.saturating_sub(delta.total);
        if next != *total {
            *total = next;
            changed = true;
        }
    }
    if legacy_hours.get(&hour).is_some_and(|&total| total == 0) {
        legacy_hours.remove(&hour);
    }
    if let Some(models) = legacy_hour_models.get_mut(&hour) {
        if let Some(bucket) = models.get_mut(model) {
            let next = sub_bucket(bucket, delta);
            if next != *bucket {
                *bucket = next;
                changed = true;
            }
        }
        models.retain(|_, bucket| bucket.total > 0);
        if models.is_empty() {
            legacy_hour_models.remove(&hour);
        }
    }
    changed
}

fn subtract_legacy_entry(
    legacy_days: &mut BTreeMap<String, (TokenBucket, String)>,
    legacy_day_models: &mut BTreeMap<String, BTreeMap<String, TokenBucket>>,
    legacy_month_models: &mut BTreeMap<String, BTreeMap<String, TokenBucket>>,
    date: &str,
    model: &str,
    delta: &TokenBucket,
) -> bool {
    let mut changed = false;
    if let Some((legacy_day, _)) = legacy_days.get_mut(date) {
        let next = sub_bucket(legacy_day, delta);
        if next != *legacy_day {
            *legacy_day = next;
            changed = true;
        }
    }
    if legacy_days
        .get(date)
        .is_some_and(|(bucket, _)| bucket.total == 0)
    {
        legacy_days.remove(date);
    }

    if let Some(day_map) = legacy_day_models.get_mut(date) {
        if let Some(legacy_model) = day_map.get_mut(model) {
            let next = sub_bucket(legacy_model, delta);
            if next != *legacy_model {
                *legacy_model = next;
                changed = true;
            }
        }
        day_map.retain(|_, bucket| bucket.total > 0);
        if day_map.is_empty() {
            legacy_day_models.remove(date);
        }
    }

    let month = &date[..7];
    if let Some(month_map) = legacy_month_models.get_mut(month) {
        if let Some(legacy_model) = month_map.get_mut(model) {
            let next = sub_bucket(legacy_model, delta);
            if next != *legacy_model {
                *legacy_model = next;
                changed = true;
            }
        }
        month_map.retain(|_, bucket| bucket.total > 0);
        if month_map.is_empty() {
            legacy_month_models.remove(month);
        }
    }

    changed
}

type ExistingUnitMap = HashMap<String, (i64, String, TokenBucket)>;

fn load_existing_units(
    transaction: &Transaction<'_>,
    agent_id: &str,
) -> Result<ExistingUnitMap, HistoryError> {
    let mut map = HashMap::new();
    let mut stmt = transaction.prepare(
        "SELECT unit_key, timestamp_millis, model, bucket_json
         FROM agent_unit
         WHERE agent_id = ?1",
    )?;
    let mut rows = stmt.query(params![agent_id])?;
    while let Some(row) = rows.next()? {
        let key: String = row.get(0)?;
        let ts: i64 = row.get(1)?;
        let model: String = row.get(2)?;
        let raw: String = row.get(3)?;
        let bucket: TokenBucket = serde_json::from_str(&raw)?;
        map.insert(key, (ts, model, bucket));
    }
    Ok(map)
}

type LegacyBundle = (
    BTreeMap<String, (TokenBucket, String)>,
    BTreeMap<String, BTreeMap<String, TokenBucket>>,
    BTreeMap<String, BTreeMap<String, TokenBucket>>,
);

fn load_legacy(
    transaction: &Transaction<'_>,
    agent_id: &str,
) -> Result<LegacyBundle, HistoryError> {
    let mut days = BTreeMap::new();
    {
        let mut stmt = transaction.prepare(
            "SELECT date, bucket_json, updated_at FROM agent_legacy_day WHERE agent_id = ?1",
        )?;
        let mut rows = stmt.query(params![agent_id])?;
        while let Some(row) = rows.next()? {
            let date: String = row.get(0)?;
            let raw: String = row.get(1)?;
            let updated_at: String = row.get(2)?;
            let bucket: TokenBucket = serde_json::from_str(&raw)?;
            days.insert(date, (bucket, updated_at));
        }
    }
    let mut day_models: BTreeMap<String, BTreeMap<String, TokenBucket>> = BTreeMap::new();
    {
        let mut stmt = transaction.prepare(
            "SELECT date, model, bucket_json FROM agent_legacy_day_model WHERE agent_id = ?1",
        )?;
        let mut rows = stmt.query(params![agent_id])?;
        while let Some(row) = rows.next()? {
            let date: String = row.get(0)?;
            let model: String = row.get(1)?;
            let raw: String = row.get(2)?;
            let bucket: TokenBucket = serde_json::from_str(&raw)?;
            day_models.entry(date).or_default().insert(model, bucket);
        }
    }
    let mut month_models: BTreeMap<String, BTreeMap<String, TokenBucket>> = BTreeMap::new();
    {
        let mut stmt = transaction.prepare(
            "SELECT month, model, bucket_json FROM agent_legacy_month_model WHERE agent_id = ?1",
        )?;
        let mut rows = stmt.query(params![agent_id])?;
        while let Some(row) = rows.next()? {
            let month: String = row.get(0)?;
            let model: String = row.get(1)?;
            let raw: String = row.get(2)?;
            let bucket: TokenBucket = serde_json::from_str(&raw)?;
            month_models.entry(month).or_default().insert(model, bucket);
        }
    }
    Ok((days, day_models, month_models))
}

type LegacyHoursBundle = (
    BTreeMap<u8, u64>,
    BTreeMap<u8, BTreeMap<String, TokenBucket>>,
);

fn load_legacy_hours(
    transaction: &Transaction<'_>,
    agent_id: &str,
    today: &str,
) -> Result<LegacyHoursBundle, HistoryError> {
    let mut hours = BTreeMap::new();
    {
        let mut stmt = transaction.prepare(
            "SELECT hour, total FROM agent_legacy_hour WHERE agent_id = ?1 AND date = ?2",
        )?;
        let mut rows = stmt.query(params![agent_id, today])?;
        while let Some(row) = rows.next()? {
            let hour: i64 = row.get(0)?;
            let total: i64 = row.get(1)?;
            if (0..24).contains(&hour) && total > 0 {
                hours.insert(hour as u8, total as u64);
            }
        }
    }
    let mut hour_models: BTreeMap<u8, BTreeMap<String, TokenBucket>> = BTreeMap::new();
    {
        let mut stmt = transaction.prepare(
            "SELECT hour, model, bucket_json FROM agent_legacy_hour_model
             WHERE agent_id = ?1 AND date = ?2",
        )?;
        let mut rows = stmt.query(params![agent_id, today])?;
        while let Some(row) = rows.next()? {
            let hour: i64 = row.get(0)?;
            let model: String = row.get(1)?;
            let raw: String = row.get(2)?;
            if (0..24).contains(&hour) {
                let bucket: TokenBucket = serde_json::from_str(&raw)?;
                if bucket.total > 0 {
                    hour_models
                        .entry(hour as u8)
                        .or_default()
                        .insert(model, bucket);
                }
            }
        }
    }
    Ok((hours, hour_models))
}

fn save_legacy_hours(
    transaction: &Transaction<'_>,
    agent_id: &str,
    today: &str,
    hours: &BTreeMap<u8, u64>,
    hour_models: &BTreeMap<u8, BTreeMap<String, TokenBucket>>,
) -> Result<(), HistoryError> {
    transaction.execute(
        "DELETE FROM agent_legacy_hour WHERE agent_id = ?1 AND date = ?2",
        params![agent_id, today],
    )?;
    for (&hour, &total) in hours {
        if total == 0 {
            continue;
        }
        transaction.execute(
            "INSERT INTO agent_legacy_hour (agent_id, date, hour, total)
             VALUES (?1, ?2, ?3, ?4)",
            params![agent_id, today, i64::from(hour), saturating_i64(total)],
        )?;
    }
    transaction.execute(
        "DELETE FROM agent_legacy_hour_model WHERE agent_id = ?1 AND date = ?2",
        params![agent_id, today],
    )?;
    for (&hour, models) in hour_models {
        let ordered = ordered_models(models);
        for (ordinal, (model, bucket)) in ordered.into_iter().enumerate() {
            let encoded = encode_bucket(bucket)?;
            transaction.execute(
                "INSERT INTO agent_legacy_hour_model
                     (agent_id, date, hour, model, ordinal, total, bucket_json)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![
                    agent_id,
                    today,
                    i64::from(hour),
                    model,
                    ordinal as i64,
                    saturating_i64(bucket.total),
                    encoded
                ],
            )?;
        }
    }
    Ok(())
}

fn save_legacy(
    transaction: &Transaction<'_>,
    agent_id: &str,
    days: &BTreeMap<String, (TokenBucket, String)>,
    day_models: &BTreeMap<String, BTreeMap<String, TokenBucket>>,
    month_models: &BTreeMap<String, BTreeMap<String, TokenBucket>>,
) -> Result<(), HistoryError> {
    transaction.execute(
        "DELETE FROM agent_legacy_day WHERE agent_id = ?1",
        params![agent_id],
    )?;
    for (date, (bucket, updated_at)) in days {
        if bucket.total == 0 {
            continue;
        }
        let encoded = encode_bucket(bucket)?;
        transaction.execute(
            "INSERT INTO agent_legacy_day (agent_id, date, total, bucket_json, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5)",
            params![
                agent_id,
                date,
                saturating_i64(bucket.total),
                encoded,
                updated_at
            ],
        )?;
    }

    transaction.execute(
        "DELETE FROM agent_legacy_day_model WHERE agent_id = ?1",
        params![agent_id],
    )?;
    for (date, models) in day_models {
        let ordered = ordered_models(models);
        for (ordinal, (model, bucket)) in ordered.into_iter().enumerate() {
            let encoded = encode_bucket(bucket)?;
            transaction.execute(
                "INSERT INTO agent_legacy_day_model (agent_id, date, model, ordinal, total, bucket_json)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                params![
                    agent_id,
                    date,
                    model,
                    ordinal as i64,
                    saturating_i64(bucket.total),
                    encoded
                ],
            )?;
        }
    }

    transaction.execute(
        "DELETE FROM agent_legacy_month_model WHERE agent_id = ?1",
        params![agent_id],
    )?;
    for (month, models) in month_models {
        let ordered = ordered_models(models);
        for (ordinal, (model, bucket)) in ordered.into_iter().enumerate() {
            let encoded = encode_bucket(bucket)?;
            transaction.execute(
                "INSERT INTO agent_legacy_month_model (agent_id, month, model, ordinal, total, bucket_json)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                params![
                    agent_id,
                    month,
                    model,
                    ordinal as i64,
                    saturating_i64(bucket.total),
                    encoded
                ],
            )?;
        }
    }
    Ok(())
}

/// 按字段与分档份额同步扣减，保留未扣减残量的原始 `rate_splits`（C340 P0-02）。
fn sub_bucket(base: &TokenBucket, delta: &TokenBucket) -> TokenBucket {
    let input = base.input.saturating_sub(delta.input);
    let output = base.output.saturating_sub(delta.output);
    let cache_read = base.cache_read.saturating_sub(delta.cache_read);
    let cache_creation = base.cache_creation.saturating_sub(delta.cache_creation);
    let cache_creation_1h = base
        .cache_creation_1h
        .saturating_sub(delta.cache_creation_1h)
        .min(cache_creation);
    let total = input
        .saturating_add(output)
        .saturating_add(cache_read)
        .saturating_add(cache_creation);
    let mut rate_splits = BTreeMap::new();
    for (class, base_tally) in &base.rate_splits {
        let delta_tally = delta.rate_splits.get(class);
        let s_in = base_tally
            .input
            .saturating_sub(delta_tally.map_or(0, |t| t.input))
            .min(input);
        let s_out = base_tally
            .output
            .saturating_sub(delta_tally.map_or(0, |t| t.output))
            .min(output);
        let s_cr = base_tally
            .cache_read
            .saturating_sub(delta_tally.map_or(0, |t| t.cache_read))
            .min(cache_read);
        let s_cc = base_tally
            .cache_creation
            .saturating_sub(delta_tally.map_or(0, |t| t.cache_creation))
            .min(cache_creation);
        let s_cc1h = base_tally
            .cache_creation_1h
            .saturating_sub(delta_tally.map_or(0, |t| t.cache_creation_1h))
            .min(cache_creation_1h)
            .min(s_cc);
        if s_in > 0 || s_out > 0 || s_cr > 0 || s_cc > 0 {
            rate_splits.insert(
                class.clone(),
                TokenTally {
                    input: s_in,
                    output: s_out,
                    cache_read: s_cr,
                    cache_creation: s_cc,
                    cache_creation_1h: s_cc1h,
                },
            );
        }
    }
    TokenBucket {
        input,
        output,
        cache_read,
        cache_creation,
        cache_creation_1h,
        total,
        rate_splits,
    }
}
