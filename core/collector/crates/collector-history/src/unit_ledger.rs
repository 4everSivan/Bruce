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

pub(crate) struct UnitProjection {
    pub(crate) today_models: BTreeMap<String, TokenBucket>,
    pub(crate) today_hours: [u64; 24],
    pub(crate) today_hour_models: BTreeMap<u8, BTreeMap<String, TokenBucket>>,
    pub(crate) has_unrebased_legacy: bool,
    pub(crate) clear_legacy_timezone: bool,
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
    stats: &mut MergeStats,
) -> Result<UnitProjection, HistoryError> {
    let legacy_tz = stored_legacy_timezone.or(stored_timezone);
    let v2_multi_offset_self_heal =
        stored_needs_rebase && stored_timezone.is_none() && scan_complete;

    // 1. 读取当前库内该 agent 已有全部贡献单元与无源遗留保底。
    let mut existing_units = load_existing_units(transaction, agent_id)?;
    let (mut legacy_days, mut legacy_day_models, mut legacy_month_models) =
        load_legacy(transaction, agent_id)?;

    // 2. C199 口径升版一次性修正：仅在来源完整可见时清掉窗口内旧单元与旧遗留保底。
    let mut units_changed = false;
    let mut legacy_changed = false;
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
        }
    }

    // 3. 按 unit_key 增量写入/更新本轮观测到的贡献单元：
    //    - 缺席单元绝不删除（保留失源历史）；
    //    - 仅当新观测字段覆盖旧观测时更新（防止部分失源令同键最大值退化, P0-04）；
    //    - 只有首次入账的新单元或正向增量才可对旧版 legacy 保底做一次性冲减（保证幂等, P0-01/P0-04）。
    if !scan_complete {
        stats.incomplete_scan_kept = true;
    }
    let has_legacy = !legacy_days.is_empty() || !legacy_month_models.is_empty();
    let mut newly_reconcilable: Vec<(String, String, TokenBucket, Vec<String>)> = Vec::new();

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
                        newly_reconcilable.push((
                            legacy_date,
                            unit.model.clone(),
                            unit.bucket.clone(),
                            unit.shadow_dates.clone(),
                        ));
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
                        newly_reconcilable.push((
                            legacy_date,
                            unit.model.clone(),
                            growth_delta,
                            Vec::new(),
                        ));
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
        } else {
            for (legacy_date, model, delta_bucket, shadow_dates) in &newly_reconcilable {
                if subtract_legacy_entry(
                    &mut legacy_days,
                    &mut legacy_day_models,
                    &mut legacy_month_models,
                    legacy_date,
                    model,
                    delta_bucket,
                ) {
                    legacy_changed = true;
                }
                for shadow_date in shadow_dates {
                    if shadow_date == legacy_date {
                        continue;
                    }
                    if subtract_legacy_entry(
                        &mut legacy_days,
                        &mut legacy_day_models,
                        &mut legacy_month_models,
                        shadow_date,
                        model,
                        delta_bucket,
                    ) {
                        legacy_changed = true;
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
