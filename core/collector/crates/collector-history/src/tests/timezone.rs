//! T51: 用量历史台账时区一致性、跨时区窗口重基、found=false 小时隔离与 v1/v2→v3 迁移自愈。

use super::*;
use crate::bucket::encode_bucket;
use crate::schema::{BASELINE_DERIVATION_VERSION, SCHEMA_SQL, SCHEMA_VERSION};
use crate::store::HistoryStore;
use collector_domain::{CollectionWindow, ModelDelta, ProjectDelta, UsageContribution};
use rusqlite::{params, Connection};
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

fn window_in_tz(timezone: &str, now: &str, days: u32) -> CollectionWindow {
    let mut context = Map::new();
    context.insert("timezone".to_owned(), Value::String(timezone.to_owned()));
    context.insert("days".to_owned(), json!(days));
    context.insert("now".to_owned(), Value::String(now.to_owned()));
    CollectionWindow::from_context(&context).expect("collection window")
}

fn contribution_with_today(
    days: &[(&str, u64)],
    today: &str,
    hour: usize,
    today_total: u64,
    project: &str,
) -> UsageContribution {
    let mut contribution = empty_contribution();
    for (date, input) in days {
        let value = bucket(*input, 0, 0, 0);
        contribution
            .by_day
            .insert((*date).to_owned(), value.clone());
        contribution.models_by_day.insert(
            (*date).to_owned(),
            BTreeMap::from([("claude".to_owned(), value.clone())]),
        );
        let month = contribution
            .models_by_month
            .entry(date[..7].to_owned())
            .or_default()
            .entry("claude".to_owned())
            .or_default();
        month.add(*input, 0, 0, 0);
    }
    if today_total > 0 {
        let today_bucket = bucket(today_total, 0, 0, 0);
        contribution.models_today = vec![ModelDelta {
            model: "claude".to_owned(),
            bucket: today_bucket.clone(),
        }];
        contribution.projects_today = vec![ProjectDelta {
            name: project.to_owned(),
            total: today_total,
        }];
        contribution.hours[hour] = today_total;
        contribution.hour_models_today.insert(
            hour as u8,
            BTreeMap::from([("claude".to_owned(), today_bucket)]),
        );
        // 确保 by_day[today] 与 today_total 一致（若调用方已写入则覆盖）。
        contribution
            .by_day
            .insert(today.to_owned(), bucket(today_total, 0, 0, 0));
    }
    contribution
}

fn agent_days(store: &HistoryStore, agent_id: &str) -> BTreeMap<String, i64> {
    let mut statement = store
        .connection
        .prepare("SELECT date, total FROM agent_day WHERE agent_id = ?1 ORDER BY date")
        .unwrap();
    statement
        .query_map(params![agent_id], |row| Ok((row.get(0)?, row.get(1)?)))
        .unwrap()
        .map(Result::unwrap)
        .collect()
}

fn agent_month_total(store: &HistoryStore, agent_id: &str, month: &str) -> i64 {
    store
        .connection
        .query_row(
            "SELECT COALESCE(SUM(total), 0) FROM agent_month_model
             WHERE agent_id = ?1 AND month = ?2",
            params![agent_id, month],
            |row| row.get(0),
        )
        .unwrap()
}

fn agent_state_row(store: &HistoryStore, agent_id: &str) -> (i64, Option<String>, i64) {
    store
        .connection
        .query_row(
            "SELECT derivation_version, timezone, needs_timezone_rebase
             FROM agent_state WHERE agent_id = ?1",
            params![agent_id],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .unwrap()
}

fn unique_temp_db(label: &str) -> (std::path::PathBuf, std::path::PathBuf) {
    let directory = std::env::temp_dir().join(format!(
        "bruce-t51-{label}-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&directory).unwrap();
    let path = directory.join("usage-history-v1.sqlite");
    (directory, path)
}

fn create_v1_schema(connection: &Connection) {
    let v1_schema = SCHEMA_SQL.replace(
        ",\n    derivation_version INTEGER NOT NULL DEFAULT 1,\n    timezone TEXT,\n    needs_timezone_rebase INTEGER NOT NULL DEFAULT 0",
        "",
    );
    assert_ne!(v1_schema, SCHEMA_SQL, "构造出不带 v2/v3 列的 v1 schema");
    connection.execute_batch(&v1_schema).unwrap();
    connection.pragma_update(None, "user_version", 1).unwrap();
}

fn create_v2_schema(connection: &Connection) {
    let v2_schema = SCHEMA_SQL.replace(
        ",\n    timezone TEXT,\n    needs_timezone_rebase INTEGER NOT NULL DEFAULT 0",
        "",
    );
    assert_ne!(v2_schema, SCHEMA_SQL, "构造出不带 v3 列的 v2 schema");
    connection.execute_batch(&v2_schema).unwrap();
    connection.pragma_update(None, "user_version", 2).unwrap();
}

/// T51-1: v1 老库顺序迁移至 v3，同时识别多偏移混写与纯单偏移来源。
#[test]
fn v1_ledger_migrates_sequentially_to_v3_with_multi_offset_detection() {
    let (directory, path) = unique_temp_db("v1-to-v3");
    {
        let connection = Connection::open(&path).unwrap();
        create_v1_schema(&connection);
        // mixed: +08:00 与 -05:00 混写（且无 agent_state 行，验证自动补建基线行）
        for (date, total, updated_at) in [
            ("2026-12-23", 500_i64, "2026-12-23T22:00:00+08:00"),
            ("2026-12-24", 715_i64, "2026-12-24T01:00:00-05:00"),
        ] {
            connection
                .execute(
                    "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                     VALUES ('mixed', ?1, ?2, ?3, ?4)",
                    params![
                        date,
                        total,
                        encode_bucket(&bucket(total as u64, 0, 0, 0)).unwrap(),
                        updated_at
                    ],
                )
                .unwrap();
        }
        // pure: 纯 +08:00 单偏移
        connection
            .execute(
                "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                 VALUES ('pure', '2026-12-23', 300, ?1, '2026-12-23T18:00:00+08:00')",
                params![encode_bucket(&bucket(300, 0, 0, 0)).unwrap()],
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO agent_state (agent_id, last_scan_at, last_found_at)
                 VALUES ('pure', '2026-12-23T18:00:00+08:00', '2026-12-23T18:00:00+08:00')",
                [],
            )
            .unwrap();
    }

    let store = HistoryStore::open(&path).unwrap();
    let version: i64 = store
        .connection
        .query_row("PRAGMA user_version", [], |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    assert_eq!(agent_state_row(&store, "mixed"), (1, None, 1));
    assert_eq!(agent_state_row(&store, "pure"), (1, None, 0));
    assert_eq!(agent_days(&store, "mixed")["2026-12-24"], 715);
    assert_eq!(agent_days(&store, "pure")["2026-12-23"], 300);
    drop(store);
    std::fs::remove_dir_all(&directory).ok();
}

/// T51-1 / T51-2: v2 多偏移混写库升级至 v3 自动标记 needs_timezone_rebase=1，
/// 首轮 found=true 执行一次性窗口自愈后清零并记录目标时区，随后恢复单调。
#[test]
fn v2_multi_offset_migration_self_heals_once_on_first_found_run() {
    let (directory, path) = unique_temp_db("v2-multi-offset");
    {
        let connection = Connection::open(&path).unwrap();
        create_v2_schema(&connection);
        for (date, total, updated_at) in [
            ("2026-06-01", 900_i64, "2026-06-01T12:00:00+08:00"), // 窗口外 (>182 天)
            ("2026-12-23", 600_i64, "2026-12-23T22:00:00+08:00"),
            ("2026-12-24", 715_i64, "2026-12-24T01:00:00-05:00"), // 混写虚高
        ] {
            connection
                .execute(
                    "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                     VALUES (?1, ?2, ?3, ?4, ?5)",
                    params![
                        AGENT,
                        date,
                        total,
                        encode_bucket(&bucket(total as u64, 0, 0, 0)).unwrap(),
                        updated_at
                    ],
                )
                .unwrap();
        }
        connection
            .execute(
                "INSERT INTO agent_state (agent_id, last_scan_at, last_found_at, derivation_version)
                 VALUES (?1, '2026-12-24T01:00:00-05:00', '2026-12-24T01:00:00-05:00', 1)",
                params![AGENT],
            )
            .unwrap();
    }

    let mut store = HistoryStore::open(&path).unwrap();
    assert_eq!(agent_state_row(&store, AGENT), (1, None, 1));

    let taipei = window_in_tz("Asia/Taipei", "2026-12-24T15:00:00+08:00", 182);
    let real_taipei = contribution_with_today(
        &[("2026-12-23", 400), ("2026-12-24", 220)],
        "2026-12-24",
        14,
        220,
        "bruce",
    );
    let stats = store
        .merge_window(
            AGENT,
            &real_taipei,
            true,
            &taipei,
            &taipei.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(stats.timezone_rebased, "多偏移老库首轮必须触发自愈重基");
    assert_eq!(
        agent_state_row(&store, AGENT),
        (1, Some("Asia/Taipei".to_owned()), 0)
    );
    assert_eq!(
        agent_days(&store, AGENT),
        BTreeMap::from([
            ("2026-06-01".to_owned(), 900), // 窗口外历史保留
            ("2026-12-23".to_owned(), 400),
            ("2026-12-24".to_owned(), 220),
        ])
    );

    // 自愈完成后同区轮次恢复单调，更小值不回退。
    let smaller = contribution_with_today(&[("2026-12-24", 100)], "2026-12-24", 14, 100, "bruce");
    let second = store
        .merge_window(
            AGENT,
            &smaller,
            true,
            &taipei,
            &taipei.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!second.timezone_rebased);
    assert_eq!(second.kept_days, 1);
    assert_eq!(agent_days(&store, AGENT)["2026-12-24"], 220);

    drop(store);
    std::fs::remove_dir_all(&directory).ok();
}

/// T51-1: 纯单偏移 v2 老库在偏移匹配的首轮仅静默补录 timezone、零重算，
/// 窗口内已被源修剪的既有历史零回退；偏移不匹配时则触发一次性窗口重基。
#[test]
fn v2_single_offset_backfills_on_match_and_rebases_on_mismatch() {
    let (directory, path) = unique_temp_db("v2-single-offset");
    {
        let connection = Connection::open(&path).unwrap();
        create_v2_schema(&connection);
        for (agent, date, total) in [
            ("same_tz", "2026-12-20", 800_i64),
            ("same_tz", "2026-12-24", 300_i64),
            ("diff_tz", "2026-12-24", 715_i64),
        ] {
            connection
                .execute(
                    "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                     VALUES (?1, ?2, ?3, ?4, '2026-12-24T09:00:00+08:00')",
                    params![
                        agent,
                        date,
                        total,
                        encode_bucket(&bucket(total as u64, 0, 0, 0)).unwrap()
                    ],
                )
                .unwrap();
            connection
                .execute(
                    "INSERT INTO agent_state (agent_id, last_scan_at, last_found_at, derivation_version)
                     VALUES (?1, '2026-12-24T09:00:00+08:00', '2026-12-24T09:00:00+08:00', 1)
                     ON CONFLICT (agent_id) DO NOTHING",
                    params![agent],
                )
                .unwrap();
        }
    }

    let mut store = HistoryStore::open(&path).unwrap();
    assert_eq!(agent_state_row(&store, "same_tz"), (1, None, 0));
    assert_eq!(agent_state_row(&store, "diff_tz"), (1, None, 0));

    // 1. same_tz 在 +08:00 (Asia/Taipei) 运行：偏移匹配 → 零重算、静默补录 timezone。
    let taipei = window_in_tz("Asia/Taipei", "2026-12-24T15:00:00+08:00", 182);
    let partial_scan =
        contribution_with_today(&[("2026-12-24", 150)], "2026-12-24", 15, 150, "bruce");
    let same_stats = store
        .merge_window(
            "same_tz",
            &partial_scan,
            true,
            &taipei,
            &taipei.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!same_stats.timezone_rebased, "同偏移单区老库不得触发重基");
    assert_eq!(same_stats.corrected_days, 0);
    assert_eq!(
        agent_state_row(&store, "same_tz"),
        (1, Some("Asia/Taipei".to_owned()), 0)
    );
    assert_eq!(
        agent_days(&store, "same_tz"),
        BTreeMap::from([
            ("2026-12-20".to_owned(), 800), // 已被源修剪的窗口内历史零丢失
            ("2026-12-24".to_owned(), 300), // 单调高水位保留
        ])
    );

    // 2. diff_tz 在 -05:00 (America/New_York) 运行：偏移不符 → 一次性窗口重基。
    let ny = window_in_tz("America/New_York", "2026-12-24T02:00:00-05:00", 182);
    let ny_scan = contribution_with_today(&[("2026-12-24", 120)], "2026-12-24", 1, 120, "bruce");
    let diff_stats = store
        .merge_window(
            "diff_tz",
            &ny_scan,
            true,
            &ny,
            &ny.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(diff_stats.timezone_rebased, "异偏移老库必须触发重基");
    assert_eq!(
        agent_state_row(&store, "diff_tz"),
        (1, Some("America/New_York".to_owned()), 0)
    );
    assert_eq!(agent_days(&store, "diff_tz")["2026-12-24"], 120);

    drop(store);
    std::fs::remove_dir_all(&directory).ok();
}

/// T51-2: 台北写入 → 西移纽约（含跨日 date > today 清理与同日降值）→ 纽约跨入次日 → 切回台北，
/// 全程不卡死、不留历史虚高、窗口外 >182 天不动、同区恢复单调。
#[test]
fn westward_and_eastward_round_trip_rebases_without_stuck_high_water_or_inflation() {
    let mut store = HistoryStore::open_in_memory().unwrap();

    // 1. 先在台北写入 >182 天历史与 12-23 / 12-24 用量。
    let taipei_morning = window_in_tz("Asia/Taipei", "2026-12-24T09:00:00+08:00", 182);
    let initial = contribution_with_today(
        &[
            ("2026-06-01", 999), // 窗口外 (>182 天)
            ("2026-12-23", 400),
            ("2026-12-24", 715),
        ],
        "2026-12-24",
        8,
        715,
        "bruce",
    );
    let first = store
        .merge_window(
            AGENT,
            &initial,
            true,
            &taipei_morning,
            &taipei_morning.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!first.timezone_rebased);
    assert_eq!(
        agent_state_row(&store, AGENT),
        (1, Some("Asia/Taipei".to_owned()), 0)
    );

    // 2. 西移至纽约（同一物理时刻，纽约仍是 2026-12-23 20:00-05:00，当日 12-23 合并为 1115）。
    let ny_evening = window_in_tz("America/New_York", "2026-12-23T20:00:00-05:00", 182);
    let ny_initial =
        contribution_with_today(&[("2026-12-23", 1115)], "2026-12-23", 19, 1115, "bruce");
    let rebased_west = store
        .merge_window(
            AGENT,
            &ny_initial,
            true,
            &ny_evening,
            &ny_evening.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(rebased_west.timezone_rebased);
    assert_eq!(
        agent_state_row(&store, AGENT),
        (1, Some("America/New_York".to_owned()), 0)
    );
    assert_eq!(
        agent_days(&store, AGENT),
        BTreeMap::from([
            ("2026-06-01".to_owned(), 999),  // 窗口外保留
            ("2026-12-23".to_owned(), 1115), // 按纽约重基；旧台北 12-24 已清除
        ]),
        "西移后残留在未来日期 2026-12-24 的旧台北日桶必须被清除"
    );
    let loaded_ny = store.load(AGENT, &ny_evening).unwrap();
    assert_eq!(loaded_ny.contribution.hours[19], 1115);
    assert_eq!(loaded_ny.contribution.hours[8], 0, "旧台北小时桶不得残留");

    // 3. 纽约跨过午夜进入 2026-12-24，新产生 50 tokens（远低于旧台北 715）：不得被旧台北卡死。
    let ny_next_day = window_in_tz("America/New_York", "2026-12-24T01:00:00-05:00", 182);
    let ny_next_scan = contribution_with_today(
        &[("2026-12-23", 1115), ("2026-12-24", 50)],
        "2026-12-24",
        0,
        50,
        "bruce",
    );
    let same_ny = store
        .merge_window(
            AGENT,
            &ny_next_scan,
            true,
            &ny_next_day,
            &ny_next_day.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!same_ny.timezone_rebased);
    assert_eq!(agent_days(&store, AGENT)["2026-12-24"], 50);
    let loaded_ny_next = store.load(AGENT, &ny_next_day).unwrap();
    assert_eq!(loaded_ny_next.contribution.hours[0], 50);
    assert_eq!(
        loaded_ny_next.contribution.hours[8], 0,
        "跨入 12-24 后不得冒出重基前的台北 08 时临时行"
    );

    // 4. 切回台北（2026-12-24 14:00+08:00）：窗口内全部恢复真实台北分桶，不留纽约 12-23 虚高。
    let taipei_afternoon = window_in_tz("Asia/Taipei", "2026-12-24T14:00:00+08:00", 182);
    let taipei_return = contribution_with_today(
        &[("2026-12-23", 400), ("2026-12-24", 765)],
        "2026-12-24",
        13,
        765,
        "bruce",
    );
    let rebased_east = store
        .merge_window(
            AGENT,
            &taipei_return,
            true,
            &taipei_afternoon,
            &taipei_afternoon.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(rebased_east.timezone_rebased);
    assert_eq!(
        agent_days(&store, AGENT),
        BTreeMap::from([
            ("2026-06-01".to_owned(), 999), // 窗口外仍完整保留
            ("2026-12-23".to_owned(), 400), // 纽约 1115 虚高已消除
            ("2026-12-24".to_owned(), 765),
        ])
    );
    assert_eq!(
        agent_month_total(&store, AGENT, "2026-12"),
        1165,
        "窗口内整月按新时区替换"
    );

    // 5. 同区恢复单调合并。
    let dipped = contribution_with_today(&[("2026-12-24", 100)], "2026-12-24", 13, 100, "bruce");
    let mono = store
        .merge_window(
            AGENT,
            &dipped,
            true,
            &taipei_afternoon,
            &taipei_afternoon.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!mono.timezone_rebased);
    assert_eq!(mono.kept_days, 1);
    assert_eq!(agent_days(&store, AGENT)["2026-12-24"], 765);
}

/// T51-2: 同一 IANA 时区的夏令时（DST）切换（冬令时 -05:00 ↔ 夏令时 -04:00）不触发重基。
#[test]
fn same_iana_timezone_dst_transition_does_not_trigger_rebase() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let winter = window_in_tz("America/New_York", "2026-03-07T12:00:00-05:00", 182);
    let winter_data =
        contribution_with_today(&[("2026-03-07", 500)], "2026-03-07", 11, 500, "bruce");
    let first = store
        .merge_window(
            AGENT,
            &winter_data,
            true,
            &winter,
            &winter.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!first.timezone_rebased);

    // 2026-03-08 纽约进入夏令时 (-04:00)；同一 IANA 标识下旧日若被来源修剪也不得被重基抹掉。
    let summer = window_in_tz("America/New_York", "2026-03-09T12:00:00-04:00", 182);
    let summer_data =
        contribution_with_today(&[("2026-03-09", 200)], "2026-03-09", 10, 200, "bruce");
    let second = store
        .merge_window(
            AGENT,
            &summer_data,
            true,
            &summer,
            &summer.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!second.timezone_rebased, "同 IANA 时区夏令时不得误触发重基");
    assert_eq!(second.corrected_days, 0);
    assert_eq!(agent_days(&store, AGENT)["2026-03-07"], 500);
    assert_eq!(agent_days(&store, AGENT)["2026-03-09"], 200);

    // 回拨冬令时 (-04:00 → -05:00) 同样不触发重基。
    let fall_back = window_in_tz("America/New_York", "2026-11-02T12:00:00-05:00", 182);
    let fall_data = contribution_with_today(&[("2026-11-02", 150)], "2026-11-02", 9, 150, "bruce");
    let third = store
        .merge_window(
            AGENT,
            &fall_data,
            true,
            &fall_back,
            &fall_back.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!third.timezone_rebased, "回拨冬令时同样不得触发重基");
    assert_eq!(agent_days(&store, AGENT)["2026-11-02"], 150);
}

/// T51-3: 某 Agent 在原时区有今日与历史数据，切到新时区后该源 found=false：
/// agent_day / agent_month_model 保留，agent_state.timezone 不改写；
/// load() 跳过今日临时表，避免把旧时区小时桶混入新时区逐小时分布。
#[test]
fn unfound_source_in_other_timezone_keeps_calendar_history_and_isolates_today_tables() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let taipei = window_in_tz("Asia/Taipei", "2026-12-24T22:00:00+08:00", 182);
    let initial = contribution_with_today(
        &[("2026-12-23", 300), ("2026-12-24", 450)],
        "2026-12-24",
        20,
        450,
        "bruce",
    );
    store
        .merge_window(
            AGENT,
            &initial,
            true,
            &taipei,
            &taipei.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();

    // 切到纽约（同一日历日 2026-12-24 09:00-05:00），该来源不可见 (found=false)。
    let ny = window_in_tz("America/New_York", "2026-12-24T09:00:00-05:00", 182);
    let stats = store
        .merge_window(
            AGENT,
            &empty_contribution(),
            false,
            &ny,
            &ny.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!stats.timezone_rebased);
    assert_eq!(
        agent_state_row(&store, AGENT),
        (1, Some("Asia/Taipei".to_owned()), 0),
        "found=false 不得提前改写 agent_state.timezone"
    );
    assert_eq!(
        store.last_found_at(AGENT).unwrap().as_deref(),
        Some(taipei.generated_at().as_str())
    );

    let loaded = store.load(AGENT, &ny).unwrap();
    assert!(loaded.has_data, "历史日/月桶保留，status=history 不丢");
    assert_eq!(loaded.contribution.by_day["2026-12-23"].total, 300);
    assert_eq!(loaded.contribution.by_day["2026-12-24"].total, 450);
    assert_eq!(
        loaded.contribution.models_by_month["2026-12"]["claude"].total,
        750
    );
    assert_eq!(
        loaded.contribution.hours,
        vec![0u64; HOURS_PER_DAY],
        "异时区未重基来源必须跳过 agent_hour，不把台北 20 时混入纽约"
    );
    assert!(loaded.contribution.models_today.is_empty());
    assert!(loaded.contribution.projects_today.is_empty());
    assert!(loaded.contribution.hour_models_today.is_empty());

    // 切回台北后原今日临时表仍完整可读。
    let loaded_back = store.load(AGENT, &taipei).unwrap();
    assert_eq!(loaded_back.contribution.hours[20], 450);
    assert_eq!(loaded_back.contribution.models_today.len(), 1);
    assert_eq!(loaded_back.contribution.projects_today.len(), 1);
}

/// T51-1 / T51-3: 迁移标记 needs_timezone_rebase=1 的来源若处于 found=false，
/// 保留标记与历史日/月桶，load() 跳过今日临时表，直至来源重新出现才自愈清零。
#[test]
fn pending_migration_rebase_isolates_today_tables_while_source_is_unfound() {
    let (directory, path) = unique_temp_db("v2-pending-unfound");
    {
        let connection = Connection::open(&path).unwrap();
        create_v2_schema(&connection);
        for (date, total, updated_at) in [
            ("2026-12-23", 400_i64, "2026-12-23T22:00:00+08:00"),
            ("2026-12-24", 700_i64, "2026-12-24T01:00:00-05:00"),
        ] {
            connection
                .execute(
                    "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                     VALUES (?1, ?2, ?3, ?4, ?5)",
                    params![
                        AGENT,
                        date,
                        total,
                        encode_bucket(&bucket(total as u64, 0, 0, 0)).unwrap(),
                        updated_at
                    ],
                )
                .unwrap();
        }
        connection
            .execute(
                "INSERT INTO agent_hour (agent_id, date, hour, total)
                 VALUES (?1, '2026-12-24', 1, 700)",
                params![AGENT],
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO agent_state (agent_id, last_scan_at, last_found_at, derivation_version)
                 VALUES (?1, '2026-12-24T01:00:00-05:00', '2026-12-24T01:00:00-05:00', 1)",
                params![AGENT],
            )
            .unwrap();
    }

    let mut store = HistoryStore::open(&path).unwrap();
    assert_eq!(agent_state_row(&store, AGENT), (1, None, 1));

    let taipei = window_in_tz("Asia/Taipei", "2026-12-24T15:00:00+08:00", 182);
    let stats = store
        .merge_window(
            AGENT,
            &empty_contribution(),
            false,
            &taipei,
            &taipei.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(!stats.timezone_rebased);
    assert_eq!(
        agent_state_row(&store, AGENT),
        (1, None, 1),
        "found=false 不得清零 needs_timezone_rebase"
    );

    let loaded = store.load(AGENT, &taipei).unwrap();
    assert!(loaded.has_data);
    assert_eq!(loaded.contribution.by_day["2026-12-23"].total, 400);
    assert_eq!(loaded.contribution.hours, vec![0u64; HOURS_PER_DAY]);
    assert!(loaded.contribution.models_today.is_empty());

    drop(store);
    std::fs::remove_dir_all(&directory).ok();
}

/// T51-2: 西移跨月边界（台北 12-01 → 纽约 11-30）重基时同步清除残留在未来月份上的月×模型行。
#[test]
fn westward_month_boundary_rebase_purges_future_month_rows() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let taipei_dec1 = window_in_tz("Asia/Taipei", "2026-12-01T03:00:00+08:00", 182);
    let dec1_data = contribution_with_today(&[("2026-12-01", 500)], "2026-12-01", 2, 500, "bruce");
    store
        .merge_window(
            AGENT,
            &dec1_data,
            true,
            &taipei_dec1,
            &taipei_dec1.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert_eq!(agent_month_total(&store, AGENT, "2026-12"), 500);

    let ny_nov30 = window_in_tz("America/New_York", "2026-11-30T14:00:00-05:00", 182);
    let nov30_data =
        contribution_with_today(&[("2026-11-30", 500)], "2026-11-30", 13, 500, "bruce");
    let stats = store
        .merge_window(
            AGENT,
            &nov30_data,
            true,
            &ny_nov30,
            &ny_nov30.generated_at(),
            BASELINE_DERIVATION_VERSION,
            true,
            &[],
        )
        .unwrap();
    assert!(stats.timezone_rebased);
    assert_eq!(agent_month_total(&store, AGENT, "2026-11"), 500);
    assert_eq!(
        agent_month_total(&store, AGENT, "2026-12"),
        0,
        "西移跨月重基后未来月份 2026-12 必须清除"
    );
}

/// C286: 6 个线程经 Barrier 同步并发打开默认 DELETE 模式的旧 v1 / v2 台账，
/// 不得触发 WAL 升级 SQLITE_BUSY，也不得因锁外读 user_version 触发 duplicate column name。
#[test]
fn concurrent_open_migrates_legacy_v1_and_v2_without_busy_or_duplicate_column() {
    for (label, is_v1) in [("concurrent-v1", true), ("concurrent-v2", false)] {
        let (directory, path) = unique_temp_db(label);
        {
            let connection = Connection::open(&path).unwrap();
            if is_v1 {
                create_v1_schema(&connection);
            } else {
                create_v2_schema(&connection);
            }
            for (date, total, updated_at) in [
                ("2026-12-23", 400_i64, "2026-12-23T22:00:00+08:00"),
                ("2026-12-24", 700_i64, "2026-12-24T01:00:00-05:00"),
            ] {
                connection
                    .execute(
                        "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                         VALUES (?1, ?2, ?3, ?4, ?5)",
                        params![
                            AGENT,
                            date,
                            total,
                            encode_bucket(&bucket(total as u64, 0, 0, 0)).unwrap(),
                            updated_at
                        ],
                    )
                    .unwrap();
            }
        }

        let threads = 6;
        let barrier = std::sync::Arc::new(std::sync::Barrier::new(threads));
        let mut handles = Vec::with_capacity(threads);
        for _ in 0..threads {
            let db_path = path.clone();
            let gate = std::sync::Arc::clone(&barrier);
            handles.push(std::thread::spawn(move || {
                gate.wait();
                HistoryStore::open(&db_path).unwrap()
            }));
        }
        let stores: Vec<HistoryStore> = handles
            .into_iter()
            .map(|handle| handle.join().unwrap())
            .collect();
        for store in &stores {
            let version: i64 = store
                .connection
                .query_row("PRAGMA user_version", [], |row| row.get(0))
                .unwrap();
            assert_eq!(version, SCHEMA_VERSION);
            assert_eq!(agent_state_row(store, AGENT), (1, None, 1));
        }
        drop(stores);
        std::fs::remove_dir_all(&directory).ok();
    }
}

/// C322: 来源只剩最近几天 (较早会话已清理 / 归档) 时换时区, 更早的日期保留原值,
/// 仍可读的日期照常重算, 整月由日行重新汇总。
#[test]
fn rebase_keeps_days_the_source_can_no_longer_read() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let days: Vec<(String, u64)> = (1..=30)
        .map(|day| (format!("2026-11-{day:02}"), 100))
        .chain((1..=24).map(|day| (format!("2026-12-{day:02}"), 100)))
        .collect();
    let days: Vec<(&str, u64)> = days.iter().map(|(date, n)| (date.as_str(), *n)).collect();
    let taipei = window_in_tz("Asia/Taipei", "2026-12-24T15:00:00+08:00", 182);
    let full = contribution_with_today(&days, "2026-12-24", 8, 100, "bruce");
    let merge = |store: &mut HistoryStore, scan: &_, window: &CollectionWindow| {
        store
            .merge_window(
                AGENT,
                scan,
                true,
                window,
                &window.generated_at(),
                BASELINE_DERIVATION_VERSION,
                true,
                &[],
            )
            .unwrap()
    };
    merge(&mut store, &full, &taipei);

    let new_york = window_in_tz("America/New_York", "2026-12-24T03:00:00-05:00", 182);
    let recent = contribution_with_today(
        &[
            ("2026-12-20", 60),
            ("2026-12-21", 110),
            ("2026-12-22", 90),
            ("2026-12-23", 120),
            ("2026-12-24", 20),
        ],
        "2026-12-24",
        2,
        20,
        "bruce",
    );
    let stats = merge(&mut store, &recent, &new_york);
    assert!(stats.timezone_rebased);
    assert_eq!(stats.preserved_days, 30 + 19, "11 月全月与 12-01..12-19");

    let stored = agent_days(&store, AGENT);
    assert_eq!(stored["2026-11-01"], 100);
    assert_eq!(stored["2026-12-18"], 100);
    assert_eq!(stored["2026-12-21"], 110, "仍可读的日期按新时区替换");
    assert_eq!(stored["2026-12-24"], 20, "今日始终替换, 不被旧高水位卡死");
    assert_eq!(agent_month_total(&store, AGENT, "2026-11"), 3_000);
    assert_eq!(
        agent_month_total(&store, AGENT, "2026-12"),
        stored
            .iter()
            .filter(|(date, _)| date.starts_with("2026-12"))
            .map(|(_, total)| total)
            .sum::<i64>(),
        "月合计与日合计一致"
    );

    // 来源恢复可读 (例如支持了压缩会话) 后, 同区单调合并把真实值补回。
    let again = merge(&mut store, &full, &new_york);
    assert!(!again.timezone_rebased);
    assert_eq!(agent_days(&store, AGENT)["2026-12-20"], 100);
}

/// C322: 某天只丢了一部分会话时同样保留; 用量只是移到相邻日期时不误判为丢失。
#[test]
fn rebase_distinguishes_partial_loss_from_shifted_usage() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let taipei = window_in_tz("Asia/Taipei", "2026-12-24T15:00:00+08:00", 182);
    let before = contribution_with_today(
        &[("2026-12-10", 260), ("2026-12-15", 300)],
        "2026-12-24",
        8,
        0,
        "bruce",
    );
    let window = window_in_tz("America/New_York", "2026-12-24T03:00:00-05:00", 182);
    // 12-10 只剩 20 可读; 12-15 整天移到了 12-14。
    let after = contribution_with_today(
        &[("2026-12-10", 20), ("2026-12-14", 300)],
        "2026-12-24",
        2,
        0,
        "bruce",
    );
    for (scan, window) in [(&before, &taipei), (&after, &window)] {
        store
            .merge_window(
                AGENT,
                scan,
                true,
                window,
                &window.generated_at(),
                BASELINE_DERIVATION_VERSION,
                true,
                &[],
            )
            .unwrap();
    }
    assert_eq!(
        agent_days(&store, AGENT),
        BTreeMap::from([
            ("2026-12-10".to_owned(), 260),
            ("2026-12-14".to_owned(), 300)
        ])
    );
    assert_eq!(agent_month_total(&store, AGENT, "2026-12"), 560);
}

/// C340: 跨时区重基全矩阵 —— 30/31 天边界、超 31 天无日模型旧月不归零、priorAndLive 保留可读旧日、
/// 25h 跨两日（Pago_Pago -> Kiritimati）零双计、跨日部分失源东/西移零双计与恢复收敛、今日例外。
#[test]
fn c340_timezone_rebase_matrix_over_31d_prior_detail_25h_cross_day_and_today_exception() {
    use collector_domain::{UsageContributionBuilder, UsageSample};

    let build = |window: &CollectionWindow, samples: &[(&str, &str, u64)]| {
        let mut builder = UsageContributionBuilder::new(window.clone());
        for (ts, model, input) in samples {
            let millis = window_in_tz("UTC", ts, 1).now.timestamp_millis();
            builder.record(UsageSample {
                timestamp_millis: millis,
                model: Some(model),
                input: *input,
                output: 0,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
                project: None,
            });
        }
        builder.contribution()
    };

    // 1. 超 31 天旧月（octMissing）与 31 天边界（d31）：生产 builder 不填 >31 天 models_by_day，
    // 切时区且缺 1 天时旧月绝不归零，二次刷新仍保持 150k / 100k。
    {
        let mut store = HistoryStore::open_in_memory().unwrap();
        let utc = window_in_tz("UTC", "2026-12-30T12:00:00Z", 182);
        let taipei = window_in_tz("Asia/Taipei", "2026-12-30T20:00:00+08:00", 182);
        let full = build(
            &utc,
            &[
                ("2026-10-04T03:00:00Z", "qwen3.7-plus", 100_000),
                ("2026-10-17T03:00:00Z", "qwen3.7-plus", 50_000),
                ("2026-11-29T03:00:00Z", "qwen3.7-plus", 100_000), // d31
                ("2026-12-15T03:00:00Z", "qwen3.7-plus", 50_000),
            ],
        );
        store
            .merge_window(AGENT, &full, true, &utc, &utc.generated_at(), 1, true, &[])
            .unwrap();
        let partial = build(
            &taipei,
            &[
                ("2026-10-17T03:00:00Z", "qwen3.7-plus", 50_000),
                ("2026-12-15T03:00:00Z", "qwen3.7-plus", 50_000),
            ],
        );
        store
            .merge_window(
                AGENT,
                &partial,
                true,
                &taipei,
                &taipei.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        assert_eq!(agent_month_total(&store, AGENT, "2026-10"), 150_000);
        assert_eq!(agent_month_total(&store, AGENT, "2026-11"), 100_000);
        // 二次同区刷新仍保持 150k / 100k
        store
            .merge_window(
                AGENT,
                &partial,
                true,
                &taipei,
                &taipei.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        assert_eq!(agent_month_total(&store, AGENT, "2026-10"), 150_000);
        assert_eq!(agent_month_total(&store, AGENT, "2026-11"), 100_000);
    }

    // 2. priorAndLive：早年（10 月在 31 天内时）已落库完整日模型明细，12-30 切时区仅 10-04 失源，
    // 仍可读的 10-17 日模型明细不被清空，10 月月账保持 150k。
    {
        let mut store = HistoryStore::open_in_memory().unwrap();
        let oct_utc = window_in_tz("UTC", "2026-10-20T12:00:00Z", 182);
        let oct_full = build(
            &oct_utc,
            &[
                ("2026-10-04T03:00:00Z", "qwen3.7-plus", 100_000),
                ("2026-10-17T03:00:00Z", "qwen3.7-plus", 50_000),
            ],
        );
        store
            .merge_window(
                AGENT,
                &oct_full,
                true,
                &oct_utc,
                &oct_utc.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        let dec_taipei = window_in_tz("Asia/Taipei", "2026-12-30T20:00:00+08:00", 182);
        let dec_partial = build(
            &dec_taipei,
            &[("2026-10-17T03:00:00Z", "qwen3.7-plus", 50_000)],
        );
        store
            .merge_window(
                AGENT,
                &dec_partial,
                true,
                &dec_taipei,
                &dec_taipei.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        assert_eq!(agent_month_total(&store, AGENT, "2026-10"), 150_000);
    }

    // 3. 完整来源跨 25 小时时差（Pacific/Pago_Pago UTC-11 -> Pacific/Kiritimati UTC+14）：
    // 单笔 100k 从 Dec 11 跨两天移至 Dec 13，零双计且与新库冷扫完全一致。
    {
        let mut store = HistoryStore::open_in_memory().unwrap();
        let pago = window_in_tz("Pacific/Pago_Pago", "2026-12-30T01:00:00-11:00", 182);
        let kiritimati = window_in_tz("Pacific/Kiritimati", "2026-12-31T02:00:00+14:00", 182);
        let event = [("2026-12-12T10:30:00Z", "qwen3.7-plus", 100_000)];
        let c_pago = build(&pago, &event);
        let c_kiri = build(&kiritimati, &event);
        store
            .merge_window(
                AGENT,
                &c_pago,
                true,
                &pago,
                &pago.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        assert_eq!(agent_days(&store, AGENT)["2026-12-11"], 100_000);

        store
            .merge_window(
                AGENT,
                &c_kiri,
                true,
                &kiritimati,
                &kiritimati.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();

        let mut cold = HistoryStore::open_in_memory().unwrap();
        cold.merge_window(
            AGENT,
            &c_kiri,
            true,
            &kiritimati,
            &kiritimati.generated_at(),
            1,
            true,
            &[],
        )
        .unwrap();
        assert_eq!(agent_days(&store, AGENT), agent_days(&cold, AGENT));
        assert_eq!(agent_month_total(&store, AGENT, "2026-12"), 100_000);
    }

    // 4. 跨日部分失源（UTC Dec 12 13:00 100k + 20:00 50k，首笔失源并切 Asia/Taipei 致次笔迁至 Dec 13）：
    // 失源期间绝不双计为 200k（保持 150k），恢复首笔后自动重基收敛并与新库冷扫严格一致。
    {
        let mut store = HistoryStore::open_in_memory().unwrap();
        let utc = window_in_tz("UTC", "2026-12-30T12:00:00Z", 182);
        let taipei = window_in_tz("Asia/Taipei", "2026-12-30T20:00:00+08:00", 182);
        let full_events = [
            ("2026-12-12T13:00:00Z", "qwen3.7-plus", 100_000),
            ("2026-12-12T20:00:00Z", "qwen3.7-plus", 50_000),
        ];
        let c_utc = build(&utc, &full_events);
        store
            .merge_window(AGENT, &c_utc, true, &utc, &utc.generated_at(), 1, true, &[])
            .unwrap();
        assert_eq!(agent_month_total(&store, AGENT, "2026-12"), 150_000);

        let partial_taipei = build(&taipei, &[full_events[1]]);
        store
            .merge_window(
                AGENT,
                &partial_taipei,
                true,
                &taipei,
                &taipei.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        let days_during_loss = agent_days(&store, AGENT);
        let sum_during_loss: i64 = days_during_loss.values().sum();
        assert_eq!(sum_during_loss, 150_000, "跨日部分失源不得双计为 200k");
        assert_eq!(agent_month_total(&store, AGENT, "2026-12"), 150_000);

        // 恢复首笔并继续正常刷新 -> 自动重基收敛，与新库冷扫严格一致
        let recovered_taipei = build(&taipei, &full_events);
        store
            .merge_window(
                AGENT,
                &recovered_taipei,
                true,
                &taipei,
                &taipei.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        let mut cold = HistoryStore::open_in_memory().unwrap();
        cold.merge_window(
            AGENT,
            &recovered_taipei,
            true,
            &taipei,
            &taipei.generated_at(),
            1,
            true,
            &[],
        )
        .unwrap();
        assert_eq!(agent_days(&store, AGENT), agent_days(&cold, AGENT));
        assert_eq!(
            agent_month_total(&store, AGENT, "2026-12"),
            agent_month_total(&cold, AGENT, "2026-12")
        );
    }

    // 5. 今日例外（todayDenied）：今日失源在时区重基时按设计 01:346 照常替换，恢复后收敛。
    {
        let mut store = HistoryStore::open_in_memory().unwrap();
        let utc = window_in_tz("UTC", "2026-12-30T12:00:00Z", 182);
        let taipei = window_in_tz("Asia/Taipei", "2026-12-30T20:00:00+08:00", 182);
        let full_events = [
            ("2026-12-17T03:00:00Z", "qwen3.7-plus", 50_000),
            ("2026-12-30T03:00:00Z", "qwen3.7-plus", 100_000),
        ];
        store
            .merge_window(
                AGENT,
                &build(&utc, &full_events),
                true,
                &utc,
                &utc.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        store
            .merge_window(
                AGENT,
                &build(&taipei, &[full_events[0]]),
                true,
                &taipei,
                &taipei.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        assert_eq!(agent_month_total(&store, AGENT, "2026-12"), 50_000);
        store
            .merge_window(
                AGENT,
                &build(&taipei, &full_events),
                true,
                &taipei,
                &taipei.generated_at(),
                1,
                true,
                &[],
            )
            .unwrap();
        assert_eq!(agent_month_total(&store, AGENT, "2026-12"), 150_000);
    }
}
