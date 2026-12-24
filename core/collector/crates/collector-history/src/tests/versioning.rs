//! C199 派生口径版本修正与 C260 等价写盘用例 (共享夹具见父模块 `tests`)。

use super::*;
use crate::bucket::encode_bucket;
use crate::schema::{BASELINE_DERIVATION_VERSION, SCHEMA_SQL, SCHEMA_VERSION};
use crate::store::HistoryStore;
use collector_domain::UsageContribution;
use rusqlite::{params, Connection};
use std::collections::BTreeMap;

// MARK: - C199: 派生口径版本与向下修正

/// C260: 历史窗口的重复扫描不做等价写盘 —— 总量 / 桶 / 日×模型都一致的日子只计数,
/// 今日仍走整体替换; 任一维度变化时该日重新写入。
#[test]
fn unchanged_days_are_not_rewritten() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let days = [("2026-11-01", 100_u64), ("2026-11-02", 200), (TODAY, 300)];
    let contribution = day_contribution(&days);
    let first = store.merge(AGENT, &contribution, true, TODAY, NOW).unwrap();
    assert_eq!(first.written_days, 3);
    assert_eq!(first.unchanged_days, 0);

    let second = store.merge(AGENT, &contribution, true, TODAY, NOW).unwrap();
    assert_eq!(second.unchanged_days, 2, "两天历史内容一致, 无需落盘");
    assert_eq!(second.written_days, 1, "今日仍写: 今日临时表整体替换");

    // 总量不变但模型拆分变化的日子必须重写。
    let mut split = contribution.clone();
    split.models_by_day.insert(
        "2026-11-01".to_owned(),
        BTreeMap::from([
            ("grok".to_owned(), bucket(60, 0, 0, 0)),
            ("codex".to_owned(), bucket(40, 0, 0, 0)),
        ]),
    );
    let third = store.merge(AGENT, &split, true, TODAY, NOW).unwrap();
    assert_eq!(third.unchanged_days, 1, "只有 11-02 完全一致");
    assert_eq!(third.written_days, 2);
    let loaded = store.load(AGENT, &window()).unwrap();
    assert_eq!(loaded.contribution.models_by_day["2026-11-01"].len(), 2);
    assert_eq!(stored_days(&store)["2026-11-01"], 100);
}

/// 只有逐日 / 逐日×模型 / 月×模型的贡献 (模型名固定为 grok)。
fn day_contribution(days: &[(&str, u64)]) -> UsageContribution {
    let mut contribution = empty_contribution();
    for (date, input) in days {
        let value = bucket(*input, 0, 0, 0);
        contribution
            .by_day
            .insert((*date).to_owned(), value.clone());
        contribution.models_by_day.insert(
            (*date).to_owned(),
            BTreeMap::from([("grok".to_owned(), value.clone())]),
        );
        let month = contribution
            .models_by_month
            .entry(date[..7].to_owned())
            .or_default()
            .entry("grok".to_owned())
            .or_default();
        month.add(*input, 0, 0, 0);
    }
    contribution
}

fn stored_days(store: &HistoryStore) -> BTreeMap<String, i64> {
    let mut statement = store
        .connection
        .prepare("SELECT date, total FROM agent_day WHERE agent_id = ?1 ORDER BY date")
        .unwrap();
    statement
        .query_map(params![AGENT], |row| Ok((row.get(0)?, row.get(1)?)))
        .unwrap()
        .map(Result::unwrap)
        .collect()
}

fn stored_month(store: &HistoryStore, month: &str) -> i64 {
    store
        .connection
        .query_row(
            "SELECT COALESCE(SUM(total), 0) FROM agent_month_model
             WHERE agent_id = ?1 AND month = ?2",
            params![AGENT, month],
            |row| row.get(0),
        )
        .unwrap()
}

fn stored_version(store: &HistoryStore) -> i64 {
    store
        .connection
        .query_row(
            "SELECT derivation_version FROM agent_state WHERE agent_id = ?1",
            params![AGENT],
            |row| row.get(0),
        )
        .unwrap()
}

/// 口径升版后的首个来源可见轮: 窗口内日期按扫描值替换 (扫描没有的删除、允许向下),
/// 窗口外日期与跨窗口起点的月份保留; 整月在窗口内的月份按扫描值替换。之后恢复单调。
#[test]
fn version_bump_corrects_window_days_downward_once() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let window = window();
    // 旧口径落库: 10-20 在窗口外, 10-30 / 11-03 在窗口内 (11-03 为重复计数后的 640)。
    let inflated = day_contribution(&[
        ("2026-10-20", 500),
        ("2026-10-30", 300),
        ("2026-11-03", 640),
    ]);
    store.merge(AGENT, &inflated, true, TODAY, NOW).unwrap();
    assert_eq!(stored_version(&store), 1);

    let corrected = day_contribution(&[("2026-11-03", 340)]);
    let stats = store
        .merge_versioned(AGENT, &corrected, true, TODAY, NOW, 2, &window.day_list)
        .unwrap();
    assert_eq!(stats.corrected_days, 2, "10-30 删除、11-03 640 → 340");
    assert_eq!(
        stored_days(&store),
        BTreeMap::from([
            ("2026-10-20".to_owned(), 500),
            ("2026-11-03".to_owned(), 340)
        ]),
        "窗口外日期保留"
    );
    assert_eq!(
        stored_month(&store, "2026-11"),
        340,
        "整月在窗口内: 按扫描值替换"
    );
    assert_eq!(
        stored_month(&store, "2026-10"),
        800,
        "跨窗口起点的月份按单调规则保留"
    );
    assert_eq!(stored_version(&store), 2);
    let loaded = store.load(AGENT, &window).unwrap();
    assert_eq!(loaded.contribution.by_day.len(), 1);
    assert_eq!(
        loaded.contribution.models_by_day["2026-11-03"]["grok"].total, 340,
        "日×模型行随之重写"
    );

    // 版本已记录: 之后的轮次恢复单调, 更小的值不再覆盖。
    let smaller = day_contribution(&[("2026-11-03", 100)]);
    let stats = store
        .merge_versioned(AGENT, &smaller, true, TODAY, NOW, 2, &window.day_list)
        .unwrap();
    assert_eq!(stats.corrected_days, 0);
    assert_eq!(stats.kept_days, 1);
    assert_eq!(stored_days(&store)["2026-11-03"], 340);
}

/// 来源不可见 (found=false) 的轮次不修正、不推进版本; 来源重新出现后再修正。
#[test]
fn version_bump_waits_for_the_source_to_be_found() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let window = window();
    store
        .merge(
            AGENT,
            &day_contribution(&[("2026-11-03", 640)]),
            true,
            TODAY,
            NOW,
        )
        .unwrap();
    let stats = store
        .merge_versioned(
            AGENT,
            &empty_contribution(),
            false,
            TODAY,
            NOW,
            2,
            &window.day_list,
        )
        .unwrap();
    assert_eq!(stats.corrected_days, 0);
    assert_eq!(stored_days(&store)["2026-11-03"], 640, "来源消失不抹历史");
    assert_eq!(stored_version(&store), 1, "版本不前进");

    let stats = store
        .merge_versioned(
            AGENT,
            &day_contribution(&[("2026-11-03", 340)]),
            true,
            TODAY,
            NOW,
            2,
            &window.day_list,
        )
        .unwrap();
    assert_eq!(stats.corrected_days, 1);
    assert_eq!(stored_days(&store)["2026-11-03"], 340);
}

/// 口径版本未变的 agent 永远单调; 新 agent 直接记当前版本。
#[test]
fn unchanged_version_never_corrects() {
    let mut store = HistoryStore::open_in_memory().unwrap();
    let window = window();
    store
        .merge_versioned(
            AGENT,
            &day_contribution(&[("2026-11-03", 640)]),
            true,
            TODAY,
            NOW,
            3,
            &window.day_list,
        )
        .unwrap();
    assert_eq!(stored_version(&store), 3, "新 agent 直接记当前版本");
    let stats = store
        .merge_versioned(
            AGENT,
            &day_contribution(&[("2026-11-03", 340)]),
            true,
            TODAY,
            NOW,
            3,
            &window.day_list,
        )
        .unwrap();
    assert_eq!(stats.corrected_days, 0);
    assert_eq!(stored_days(&store)["2026-11-03"], 640);
}

/// v1 台账 (T26) 迁移到 v2: 只加列, 数据原样保留, 既有 agent 记基线版本 1 ——
/// 升级本身不触发修正, 只有来源声明更高版本时才修正。
#[test]
fn v1_ledger_migrates_to_baseline_version() {
    let directory = std::env::temp_dir().join(format!(
        "bruce-c199-migrate-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&directory).unwrap();
    let path = directory.join("usage-history-v1.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        let v1_schema = SCHEMA_SQL.replace(
            ",\n    derivation_version INTEGER NOT NULL DEFAULT 1,\n    timezone TEXT,\n    needs_timezone_rebase INTEGER NOT NULL DEFAULT 0",
            "",
        );
        assert_ne!(v1_schema, SCHEMA_SQL, "构造出不带 v2/v3 列的 v1 schema");
        connection.execute_batch(&v1_schema).unwrap();
        connection.pragma_update(None, "user_version", 1).unwrap();
        connection
            .execute(
                "INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                 VALUES (?1, '2026-11-03', 640, ?2, ?3)",
                params![AGENT, encode_bucket(&bucket(640, 0, 0, 0)).unwrap(), NOW],
            )
            .unwrap();
        connection
            .execute(
                "INSERT INTO agent_state (agent_id, last_scan_at, last_found_at)
                 VALUES (?1, ?2, ?2)",
                params![AGENT, NOW],
            )
            .unwrap();
    }
    let mut store = HistoryStore::open(&path).unwrap();
    let version: i64 = store
        .connection
        .query_row("PRAGMA user_version", [], |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    assert_eq!(stored_version(&store), 1);
    assert_eq!(stored_days(&store)["2026-11-03"], 640, "迁移不动数据");
    assert_eq!(store.last_found_at(AGENT).unwrap().as_deref(), Some(NOW));

    let window = window();
    let stats = store
        .merge_versioned(
            AGENT,
            &day_contribution(&[("2026-11-03", 340)]),
            true,
            TODAY,
            NOW,
            BASELINE_DERIVATION_VERSION,
            &window.day_list,
        )
        .unwrap();
    assert_eq!(stats.corrected_days, 0, "基线版本不修正");
    assert_eq!(stored_days(&store)["2026-11-03"], 640);
    drop(store);
    // 再次打开不重复迁移。
    let reopened = HistoryStore::open(&path).unwrap();
    assert_eq!(stored_version(&reopened), 1);
    drop(reopened);
    std::fs::remove_dir_all(&directory).ok();
}
