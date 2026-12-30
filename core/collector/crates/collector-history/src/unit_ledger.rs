//! C340: 按贡献单元身份（`agent_unit`）守恒、去重与跨时区无损重投影，
//! 并与 v3 迁入的无源历史保底（`agent_legacy_*`）协同，绝不清空或丢弃已有可信历史。

use crate::bucket::{encode_bucket, ordered_models, saturating_i64};
use crate::error::HistoryError;
use crate::merge::MergeStats;
use collector_domain::{CollectionWindow, TokenBucket, UsageContribution};
use rusqlite::{params, Transaction};
use std::collections::{BTreeMap, BTreeSet};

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
    version_correcting: bool,
    timezone_rebasing: bool,
    scan_complete: bool,
    stats: &mut MergeStats,
) -> Result<BTreeMap<String, TokenBucket>, HistoryError> {
    // 1. C199 口径升版一次性修正：仅在来源完整可见时清掉窗口内旧单元与旧遗留保底。
    if version_correcting && scan_complete {
        if let (Some(first), Some(last)) = (window.day_list.first(), window.day_list.last()) {
            let mut to_delete = Vec::new();
            {
                let mut stmt = transaction.prepare(
                    "SELECT unit_key, timestamp_millis FROM agent_unit WHERE agent_id = ?1",
                )?;
                let mut rows = stmt.query(params![agent_id])?;
                while let Some(row) = rows.next()? {
                    let key: String = row.get(0)?;
                    let ts: i64 = row.get(1)?;
                    if let Some(date) = window.date_of_millis(ts) {
                        if date.as_str() >= first.as_str() && date.as_str() <= last.as_str() {
                            to_delete.push(key);
                        }
                    }
                }
            }
            for key in to_delete {
                transaction.execute(
                    "DELETE FROM agent_unit WHERE agent_id = ?1 AND unit_key = ?2",
                    params![agent_id, key],
                )?;
            }
            transaction.execute(
                "DELETE FROM agent_legacy_day WHERE agent_id = ?1 AND date >= ?2 AND date <= ?3",
                params![agent_id, first, last],
            )?;
            transaction.execute(
                "DELETE FROM agent_legacy_day_model WHERE agent_id = ?1 AND date >= ?2 AND date <= ?3",
                params![agent_id, first, last],
            )?;
            for date in &window.day_list {
                if date.ends_with("-01") {
                    if let Some(month) = date.get(..7) {
                        transaction.execute(
                            "DELETE FROM agent_legacy_month_model WHERE agent_id = ?1 AND month = ?2",
                            params![agent_id, month],
                        )?;
                    }
                }
            }
        }
    }

    // 2. 按 unit_key 原子写入/更新本轮观测到的贡献单元；缺席单元绝不删除。
    if !scan_complete {
        stats.incomplete_scan_kept = true;
    }
    for unit in &contribution.units {
        let total = saturating_i64(unit.bucket.total);
        let encoded = encode_bucket(&unit.bucket)?;
        if scan_complete {
            transaction.execute(
                "INSERT INTO agent_unit (
                     agent_id, unit_key, timestamp_millis, model, total, bucket_json
                 )
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                 ON CONFLICT (agent_id, unit_key) DO UPDATE SET
                     timestamp_millis = excluded.timestamp_millis,
                     model = excluded.model,
                     total = excluded.total,
                     bucket_json = excluded.bucket_json",
                params![
                    agent_id,
                    unit.key,
                    unit.timestamp_millis,
                    unit.model,
                    total,
                    encoded
                ],
            )?;
        } else {
            transaction.execute(
                "INSERT INTO agent_unit (
                     agent_id, unit_key, timestamp_millis, model, total, bucket_json
                 )
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                 ON CONFLICT (agent_id, unit_key) DO UPDATE SET
                     timestamp_millis = excluded.timestamp_millis,
                     model = excluded.model,
                     total = excluded.total,
                     bucket_json = excluded.bucket_json
                 WHERE excluded.total >= agent_unit.total",
                params![
                    agent_id,
                    unit.key,
                    unit.timestamp_millis,
                    unit.model,
                    total,
                    encoded
                ],
            )?;
        }
    }

    // 3. 将库内该 agent 的全部贡献单元按当前 IANA 时区精确投影。
    let mut unit_days: BTreeMap<String, TokenBucket> = BTreeMap::new();
    let mut unit_day_models: BTreeMap<String, BTreeMap<String, TokenBucket>> = BTreeMap::new();
    let mut unit_month_models: BTreeMap<String, BTreeMap<String, TokenBucket>> = BTreeMap::new();
    {
        let mut stmt = transaction.prepare(
            "SELECT timestamp_millis, model, bucket_json FROM agent_unit WHERE agent_id = ?1",
        )?;
        let mut rows = stmt.query(params![agent_id])?;
        while let Some(row) = rows.next()? {
            let ts: i64 = row.get(0)?;
            let model: String = row.get(1)?;
            let raw: String = row.get(2)?;
            let bucket: TokenBucket = serde_json::from_str(&raw)?;
            let Some(date) = window.date_of_millis(ts) else {
                continue;
            };
            let month = date[..7].to_owned();
            unit_days.entry(date.clone()).or_default().merge(&bucket);
            unit_day_models
                .entry(date)
                .or_default()
                .entry(model.clone())
                .or_default()
                .merge(&bucket);
            unit_month_models
                .entry(month)
                .or_default()
                .entry(model)
                .or_default()
                .merge(&bucket);
        }
    }

    // 4. 仅在存在 v3 遗留保底行时，吸收已被单元覆盖的日期与 shadow_dates（绝不碰无源历史）。
    let (mut legacy_days, mut legacy_day_models, mut legacy_month_models) =
        load_legacy(transaction, agent_id)?;
    if !legacy_days.is_empty() || !legacy_month_models.is_empty() {
        let mut legacy_changed = false;
        // 4a. 吸收已被 agent_unit 覆盖的自然日（含对应模型与月份）
        for (date, unit_bucket) in &unit_days {
            if let Some((legacy_day, updated_at)) = legacy_days.remove(date) {
                legacy_changed = true;
                let month = &date[..7];
                if timezone_rebasing && scan_complete {
                    // T51/C340: 时区重基或 v2 多偏移自愈轮中，来源已完整覆盖的日期直接以精确单元替换旧遗留值。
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
                } else {
                    let residual_day = sub_bucket(&legacy_day, unit_bucket);
                    if residual_day.total > 0 {
                        legacy_days.insert(date.clone(), (residual_day, updated_at));
                    }
                    if let Some(unit_models) = unit_day_models.get(date) {
                        if let Some(day_map) = legacy_day_models.get_mut(date) {
                            for (model, unit_model_bucket) in unit_models {
                                if let Some(legacy_model) = day_map.get_mut(model) {
                                    *legacy_model = sub_bucket(legacy_model, unit_model_bucket);
                                }
                            }
                            day_map.retain(|_, bucket| bucket.total > 0);
                            if day_map.is_empty() {
                                legacy_day_models.remove(date);
                            }
                        }
                        if let Some(month_map) = legacy_month_models.get_mut(month) {
                            for (model, unit_model_bucket) in unit_models {
                                if let Some(legacy_model) = month_map.get_mut(model) {
                                    *legacy_model = sub_bucket(legacy_model, unit_model_bucket);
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
        }

        // 4b. 清理旧版 FieldMaxLastSeen 在同键跨月/跨日时曾多记的 shadow_dates（只减对应键，不碰无源历史）
        let mut shadow_by_date: BTreeMap<&str, Vec<(&str, &TokenBucket)>> = BTreeMap::new();
        for unit in &contribution.units {
            for shadow_date in &unit.shadow_dates {
                shadow_by_date
                    .entry(shadow_date.as_str())
                    .or_default()
                    .push((unit.model.as_str(), &unit.bucket));
            }
        }
        for (shadow_date, entries) in shadow_by_date {
            if unit_days.contains_key(shadow_date) {
                continue;
            }
            let shadow_month = &shadow_date[..7];
            for (model, shadow_bucket) in entries {
                if let Some((legacy_day, _)) = legacy_days.get_mut(shadow_date) {
                    legacy_changed = true;
                    *legacy_day = sub_bucket(legacy_day, shadow_bucket);
                }
                if let Some(day_map) = legacy_day_models.get_mut(shadow_date) {
                    if let Some(legacy_model) = day_map.get_mut(model) {
                        legacy_changed = true;
                        *legacy_model = sub_bucket(legacy_model, shadow_bucket);
                    }
                    day_map.retain(|_, bucket| bucket.total > 0);
                }
                if let Some(month_map) = legacy_month_models.get_mut(shadow_month) {
                    if let Some(legacy_model) = month_map.get_mut(model) {
                        legacy_changed = true;
                        *legacy_model = sub_bucket(legacy_model, shadow_bucket);
                    }
                    month_map.retain(|_, bucket| bucket.total > 0);
                }
            }
            if legacy_days
                .get(shadow_date)
                .is_some_and(|(bucket, _)| bucket.total == 0)
            {
                legacy_days.remove(shadow_date);
            }
            if legacy_day_models
                .get(shadow_date)
                .is_some_and(BTreeMap::is_empty)
            {
                legacy_day_models.remove(shadow_date);
            }
            if legacy_month_models
                .get(shadow_month)
                .is_some_and(BTreeMap::is_empty)
            {
                legacy_month_models.remove(shadow_month);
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

    // 5. 合并「无源遗留保底 + 全部贡献单元投影」并原子写回 agent_day / agent_day_model / agent_month_model。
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

    let mut proj_day_models = legacy_day_models;
    for (date, models) in unit_day_models {
        let entry = proj_day_models.entry(date).or_default();
        for (model, bucket) in models {
            entry.entry(model).or_default().merge(&bucket);
        }
    }

    let mut proj_month_models = legacy_month_models;
    for (month, models) in unit_month_models {
        let entry = proj_month_models.entry(month).or_default();
        for (model, bucket) in models {
            entry.entry(model).or_default().merge(&bucket);
        }
    }

    // 写回 agent_day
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

    // 写回 agent_day_model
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

    // 写回 agent_month_model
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

    if timezone_rebasing {
        stats.timezone_rebased = true;
    }

    Ok(proj_day_models.remove(&window.today).unwrap_or_default())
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
