//! 台账单元测试: 合并 / 装载 / 来源状态与 schema 迁移。
//! C199 / C260 的派生口径版本与等价写盘用例见 `versioning` 子模块。

use crate::error::HistoryError;
use crate::schema::HOURS_PER_DAY;
use crate::store::HistoryStore;
use collector_domain::{
    CollectionWindow, ModelDelta, ProjectDelta, TokenBucket, TokenTally, UsageContribution,
};
use rusqlite::{params, Connection};
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

mod timezone;
mod versioning;

const AGENT: &str = "claude";
const TODAY: &str = "2026-11-04";
const NOW: &str = "2026-11-04T12:00:00Z";

fn window_with_now(now: &str) -> CollectionWindow {
    let mut context = Map::new();
    context.insert("timezone".to_owned(), Value::String("UTC".to_owned()));
    context.insert("days".to_owned(), json!(7));
    context.insert("now".to_owned(), Value::String(now.to_owned()));
    CollectionWindow::from_context(&context).expect("collection window")
}

fn window() -> CollectionWindow {
    window_with_now(NOW)
}

fn bucket(input: u64, output: u64, cache_read: u64, cache_creation: u64) -> TokenBucket {
    let mut value = TokenBucket::default();
    value.add(input, output, cache_read, cache_creation);
    value
}

/// 带 1h TTL 份额与计价类别份额的桶, 用于验证 bucket_json 保真。
fn claude_bucket() -> TokenBucket {
    let mut value = bucket(12, 6, 3, 1);
    value.cache_creation_1h = 1;
    value.rate_splits.insert(
        "peak".to_owned(),
        TokenTally {
            input: 12,
            output: 6,
            cache_read: 3,
            cache_creation: 1,
            cache_creation_1h: 1,
        },
    );
    value
}

fn empty_contribution() -> UsageContribution {
    UsageContribution {
        by_day: BTreeMap::new(),
        models_by_month: BTreeMap::new(),
        models_today: Vec::new(),
        projects_today: Vec::new(),
        hours: vec![0u64; HOURS_PER_DAY],
        models_by_day: BTreeMap::new(),
        hour_models_today: BTreeMap::new(),
        units: Vec::new(),
    }
}

fn sample_contribution() -> UsageContribution {
    let mut contribution = empty_contribution();
    contribution
        .by_day
        .insert("2026-11-03".to_owned(), bucket(10, 5, 2, 1));
    contribution
        .by_day
        .insert("2026-11-04".to_owned(), bucket(20, 10, 4, 2));

    let mut day_models_03 = BTreeMap::new();
    day_models_03.insert("claude".to_owned(), bucket(10, 5, 2, 1));
    contribution
        .models_by_day
        .insert("2026-11-03".to_owned(), day_models_03);
    let mut day_models_04 = BTreeMap::new();
    day_models_04.insert("claude".to_owned(), claude_bucket());
    day_models_04.insert("gpt".to_owned(), bucket(8, 4, 1, 1));
    contribution
        .models_by_day
        .insert("2026-11-04".to_owned(), day_models_04);

    let mut month_models = BTreeMap::new();
    month_models.insert("claude".to_owned(), claude_bucket());
    month_models.insert("gpt".to_owned(), bucket(8, 4, 1, 1));
    contribution
        .models_by_month
        .insert("2026-11".to_owned(), month_models);

    contribution.models_today = vec![
        ModelDelta {
            model: "claude".to_owned(),
            bucket: claude_bucket(),
        },
        ModelDelta {
            model: "gpt".to_owned(),
            bucket: bucket(8, 4, 1, 1),
        },
    ];
    contribution.projects_today = vec![ProjectDelta {
        name: "bruce".to_owned(),
        total: 20,
    }];

    contribution.hours[9] = 30;
    contribution.hours[10] = 6;
    let mut hour_models_9 = BTreeMap::new();
    hour_models_9.insert("claude".to_owned(), claude_bucket());
    contribution.hour_models_today.insert(9, hour_models_9);
    let mut hour_models_10 = BTreeMap::new();
    hour_models_10.insert("gpt".to_owned(), bucket(8, 4, 1, 1));
    contribution.hour_models_today.insert(10, hour_models_10);

    contribution
}

fn count(store: &HistoryStore, table: &str) -> i64 {
    store
        .connection
        .query_row(&format!("SELECT COUNT(*) FROM {table}"), [], |row| {
            row.get(0)
        })
        .expect("count rows")
}

fn count_on_date(store: &HistoryStore, table: &str, date: &str) -> i64 {
    store
        .connection
        .query_row(
            &format!("SELECT COUNT(*) FROM {table} WHERE date = ?1"),
            params![date],
            |row| row.get(0),
        )
        .expect("count rows on date")
}

const DATA_TABLES: &[&str] = &[
    "agent_day",
    "agent_day_model",
    "agent_month_model",
    "agent_today_model",
    "agent_hour",
    "agent_hour_model",
    "agent_project",
];

#[test]
fn merge_then_load_round_trips_all_shapes() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    let contribution = sample_contribution();
    let stats = store
        .merge(AGENT, &contribution, true, TODAY, NOW)
        .expect("merge");
    assert_eq!(stats.written_days, 2);
    assert_eq!(stats.kept_days, 0);
    assert_eq!(stats.written_months, 1);
    assert_eq!(stats.kept_months, 0);

    let stored = store.load(AGENT, &window()).expect("load");
    assert!(stored.has_data);
    assert_eq!(stored.last_found_at.as_deref(), Some(NOW));
    assert_eq!(stored.contribution.by_day, contribution.by_day);
    assert_eq!(
        stored.contribution.models_by_day,
        contribution.models_by_day
    );
    assert_eq!(
        stored.contribution.models_by_month,
        contribution.models_by_month
    );
    assert_eq!(stored.contribution.models_today, contribution.models_today);
    assert_eq!(
        stored.contribution.projects_today,
        contribution.projects_today
    );
    assert_eq!(stored.contribution.hours, contribution.hours);
    assert_eq!(
        stored.contribution.hour_models_today,
        contribution.hour_models_today
    );
    // bucket_json 必须保留 cacheCreation1h / rateSplits。
    let loaded = &stored.contribution.by_day["2026-11-03"];
    assert_eq!(loaded.total, 18);
}

#[test]
fn repeated_merge_is_idempotent() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    let contribution = sample_contribution();
    store
        .merge(AGENT, &contribution, true, TODAY, NOW)
        .expect("first merge");
    let first = store.load(AGENT, &window()).expect("first load");
    let counts: Vec<i64> = DATA_TABLES
        .iter()
        .map(|table| count(&store, table))
        .collect();

    let stats = store
        .merge(AGENT, &contribution, true, TODAY, NOW)
        .expect("second merge");
    assert_eq!(stats.kept_days, 0);
    assert_eq!(stats.kept_months, 0);
    let second = store.load(AGENT, &window()).expect("second load");
    assert_eq!(first.contribution, second.contribution);
    assert_eq!(first.has_data, second.has_data);
    let counts_again: Vec<i64> = DATA_TABLES
        .iter()
        .map(|table| count(&store, table))
        .collect();
    assert_eq!(counts, counts_again);
}

#[test]
fn smaller_merge_keeps_existing_history() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    let contribution = sample_contribution();
    store
        .merge(AGENT, &contribution, true, TODAY, NOW)
        .expect("first merge");
    let original = store.load(AGENT, &window()).expect("original load");

    let mut downgraded = sample_contribution();
    downgraded
        .by_day
        .insert("2026-11-03".to_owned(), bucket(1, 0, 0, 0));
    downgraded
        .by_day
        .insert("2026-11-04".to_owned(), bucket(2, 0, 0, 0));
    let mut smaller_month = BTreeMap::new();
    smaller_month.insert("claude".to_owned(), bucket(1, 0, 0, 0));
    downgraded
        .models_by_month
        .insert("2026-11".to_owned(), smaller_month);

    let stats = store
        .merge(AGENT, &downgraded, true, TODAY, NOW)
        .expect("downgraded merge");
    assert_eq!(stats.written_days, 0);
    assert_eq!(stats.kept_days, 2);
    assert_eq!(stats.written_months, 0);
    assert_eq!(stats.kept_months, 1);

    let after = store.load(AGENT, &window()).expect("after load");
    assert_eq!(original.contribution, after.contribution);
}

#[test]
fn merge_without_old_dates_keeps_their_history() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    let contribution = sample_contribution();
    store
        .merge(AGENT, &contribution, true, TODAY, NOW)
        .expect("first merge");

    let mut extra = empty_contribution();
    extra
        .by_day
        .insert("2026-11-01".to_owned(), bucket(7, 0, 0, 0));
    let mut extra_models = BTreeMap::new();
    extra_models.insert("claude".to_owned(), bucket(7, 0, 0, 0));
    extra
        .models_by_day
        .insert("2026-11-01".to_owned(), extra_models);
    store
        .merge(AGENT, &extra, true, TODAY, "2026-11-04T13:00:00Z")
        .expect("second merge");

    let stored = store.load(AGENT, &window()).expect("load");
    assert_eq!(stored.contribution.by_day.len(), 3);
    assert_eq!(
        stored.contribution.by_day["2026-11-03"],
        contribution.by_day["2026-11-03"]
    );
    assert_eq!(
        stored.contribution.by_day["2026-11-04"],
        contribution.by_day["2026-11-04"]
    );
    assert_eq!(stored.contribution.by_day["2026-11-01"].total, 7);
}

#[test]
fn today_tables_are_replaced_and_yesterday_is_cleaned() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    store
        .merge(AGENT, &sample_contribution(), true, TODAY, NOW)
        .expect("first merge");
    for table in [
        "agent_today_model",
        "agent_hour",
        "agent_hour_model",
        "agent_project",
    ] {
        assert!(count_on_date(&store, table, "2026-11-04") > 0, "{table}");
    }

    let next_today = "2026-11-05";
    let mut next = empty_contribution();
    next.by_day
        .insert(next_today.to_owned(), bucket(50, 25, 5, 0));
    next.models_today = vec![ModelDelta {
        model: "opus".to_owned(),
        bucket: bucket(50, 25, 5, 0),
    }];
    next.projects_today = vec![ProjectDelta {
        name: "other".to_owned(),
        total: 50,
    }];
    next.hours[11] = 50;
    let mut hour_models = BTreeMap::new();
    hour_models.insert("opus".to_owned(), bucket(50, 25, 5, 0));
    next.hour_models_today.insert(11, hour_models);
    store
        .merge(AGENT, &next, true, next_today, "2026-11-05T12:00:00Z")
        .expect("second merge");

    // 昨日临时行清理, 今日临时行重建; 永久日桶保留。
    for table in [
        "agent_today_model",
        "agent_hour",
        "agent_hour_model",
        "agent_project",
    ] {
        assert_eq!(count_on_date(&store, table, "2026-11-04"), 0, "{table}");
        assert!(count_on_date(&store, table, next_today) > 0, "{table}");
    }
    assert_eq!(count_on_date(&store, "agent_day", "2026-11-04"), 1);

    let next_window = window_with_now("2026-11-05T12:00:00Z");
    let stored = store.load(AGENT, &next_window).expect("load");
    assert_eq!(stored.contribution.models_today, next.models_today);
    assert_eq!(stored.contribution.projects_today, next.projects_today);
    assert_eq!(stored.contribution.hours, next.hours);
    assert_eq!(
        stored.contribution.hour_models_today,
        next.hour_models_today
    );
}

#[test]
fn month_buckets_replace_only_when_not_smaller() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    let mut contribution = empty_contribution();
    contribution
        .by_day
        .insert(TODAY.to_owned(), bucket(15, 0, 0, 0));
    let mut month = BTreeMap::new();
    month.insert("a".to_owned(), bucket(10, 0, 0, 0));
    month.insert("b".to_owned(), bucket(5, 0, 0, 0));
    contribution
        .models_by_month
        .insert("2026-11".to_owned(), month);
    let stats = store
        .merge(AGENT, &contribution, true, TODAY, NOW)
        .expect("first merge");
    assert_eq!(stats.written_months, 1);

    let mut larger = empty_contribution();
    let mut larger_month = BTreeMap::new();
    larger_month.insert("a".to_owned(), bucket(100, 0, 0, 0));
    larger
        .models_by_month
        .insert("2026-11".to_owned(), larger_month);
    let stats = store
        .merge(AGENT, &larger, true, TODAY, NOW)
        .expect("larger merge");
    assert_eq!(stats.written_months, 1);
    assert_eq!(stats.kept_months, 0);

    let mut smaller = empty_contribution();
    let mut smaller_month = BTreeMap::new();
    smaller_month.insert("a".to_owned(), bucket(3, 0, 0, 0));
    smaller
        .models_by_month
        .insert("2026-11".to_owned(), smaller_month);
    let stats = store
        .merge(AGENT, &smaller, true, TODAY, NOW)
        .expect("smaller merge");
    assert_eq!(stats.written_months, 0);
    assert_eq!(stats.kept_months, 1);

    // 整月全空桶: 不写 0 行, 存量非空时按「新小于存量」保留。
    let mut zeroed = empty_contribution();
    let mut zero_month = BTreeMap::new();
    zero_month.insert("a".to_owned(), TokenBucket::default());
    zeroed
        .models_by_month
        .insert("2026-11".to_owned(), zero_month);
    let stats = store
        .merge(AGENT, &zeroed, true, TODAY, NOW)
        .expect("zero merge");
    assert_eq!(stats.written_months, 0);
    assert_eq!(stats.kept_months, 1);

    let stored = store.load(AGENT, &window()).expect("load");
    let month_loaded = &stored.contribution.models_by_month["2026-11"];
    assert_eq!(month_loaded.len(), 1);
    assert_eq!(month_loaded["a"].total, 100);
}

#[test]
fn empty_contribution_and_zero_buckets_write_no_data_rows() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    let stats = store
        .merge(AGENT, &empty_contribution(), true, TODAY, NOW)
        .expect("empty merge");
    assert_eq!(stats.written_days, 0);
    assert_eq!(stats.kept_days, 0);
    assert_eq!(stats.written_months, 0);
    assert_eq!(stats.kept_months, 0);
    for table in DATA_TABLES {
        assert_eq!(count(&store, table), 0, "{table}");
    }
    assert_eq!(count(&store, "agent_state"), 1);
    assert!(!store.has_any_data(AGENT).expect("has_any_data"));

    let mut zeroed = empty_contribution();
    zeroed
        .by_day
        .insert(TODAY.to_owned(), TokenBucket::default());
    let mut zero_models = BTreeMap::new();
    zero_models.insert("m".to_owned(), TokenBucket::default());
    zeroed
        .models_by_day
        .insert(TODAY.to_owned(), zero_models.clone());
    zeroed
        .models_by_month
        .insert("2026-11".to_owned(), zero_models);
    zeroed.models_today = vec![ModelDelta {
        model: "m".to_owned(),
        bucket: TokenBucket::default(),
    }];
    zeroed.projects_today = vec![ProjectDelta {
        name: "p".to_owned(),
        total: 0,
    }];
    let stats = store
        .merge(AGENT, &zeroed, true, TODAY, NOW)
        .expect("zero merge");
    assert_eq!(stats.written_days, 0);
    assert_eq!(stats.written_months, 0);
    for table in DATA_TABLES {
        assert_eq!(count(&store, table), 0, "{table}");
    }
}

#[test]
fn unsupported_schema_version_is_reported() {
    let connection = Connection::open_in_memory().expect("connection");
    connection
        .pragma_update(None, "user_version", 99)
        .expect("set version");
    let store = HistoryStore { connection };
    match store.ensure_schema() {
        Err(HistoryError::UnsupportedSchema(version)) => assert_eq!(version, 99),
        other => panic!("expected UnsupportedSchema, got {other:?}"),
    }
}

#[test]
fn has_any_data_and_last_found_at_track_source_presence() {
    let mut store = HistoryStore::open_in_memory().expect("store");
    assert!(!store.has_any_data(AGENT).expect("empty store"));
    assert_eq!(store.last_found_at(AGENT).expect("no state"), None);

    // found=false: 数据写入但 last_found_at 保持 None。
    store
        .merge(AGENT, &sample_contribution(), false, TODAY, NOW)
        .expect("not found merge");
    assert!(store.has_any_data(AGENT).expect("after data"));
    assert_eq!(store.last_found_at(AGENT).expect("state"), None);

    // found=true 更新 last_found_at。
    let found_at = "2026-11-04T13:00:00Z";
    store
        .merge(AGENT, &sample_contribution(), true, TODAY, found_at)
        .expect("found merge");
    assert_eq!(
        store.last_found_at(AGENT).expect("state").as_deref(),
        Some(found_at)
    );

    // 再次 found=false 不得清空 last_found_at。
    let later = "2026-11-04T14:00:00Z";
    store
        .merge(AGENT, &empty_contribution(), false, TODAY, later)
        .expect("later merge");
    assert_eq!(
        store.last_found_at(AGENT).expect("state").as_deref(),
        Some(found_at)
    );

    // 另一 agent 互不影响。
    assert!(!store.has_any_data("other").expect("other agent"));
    assert_eq!(store.last_found_at("other").expect("other state"), None);
}
