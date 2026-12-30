#![deny(unsafe_code)]

use super::*;
use crate::schema::{ensure_schema, SCHEMA_VERSION};
use crate::stats::{effective_model_key, median_ms, RequestLogStatsAccumulator, StatsObservation};
use collector_domain::{RequestRecord, TimingSource};
use rusqlite::Connection;
use serde_json::Value;
use std::time::Duration;

fn entry(key: &str, occurred_at: i64, input: u64, cost: Option<f64>) -> RequestLogEntry {
    let mut entry = RequestLogEntry::exact("claude-code", key, occurred_at);
    entry.model = Some("claude-opus-5-5".to_owned());
    entry.input = input;
    entry.cost_usd = cost;
    entry
}

fn stored(
    store: &RequestLogStore,
    predicate: impl Fn(&RequestLogEntry) -> bool,
) -> RequestLogEntry {
    store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            page_size: 200,
            ..RequestLogFilter::default()
        })
        .unwrap()
        .entries
        .into_iter()
        .find(|row| predicate(row))
        .expect("expected stored row")
}

fn stored_by_key(store: &RequestLogStore, key: &str) -> RequestLogEntry {
    stored(store, |row| row.request_key == key)
}

/// C257: 并发写持有 IMMEDIATE 锁时，merge 必须等锁而不是因读升级写直接 SQLITE_BUSY。
#[test]
fn merge_waits_for_concurrent_writer_instead_of_failing_busy() {
    let dir = std::env::temp_dir().join(format!(
        "bruce-request-log-wal-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("request-log.sqlite");
    let mut store = RequestLogStore::open(&path).unwrap();

    let (locked_tx, locked_rx) = std::sync::mpsc::channel();
    let writer_path = path.clone();
    let writer = std::thread::spawn(move || {
        let connection = Connection::open(&writer_path).unwrap();
        connection.execute_batch("BEGIN IMMEDIATE").unwrap();
        locked_tx.send(()).unwrap();
        std::thread::sleep(Duration::from_millis(200));
        connection.execute_batch("COMMIT").unwrap();
    });
    locked_rx.recv().unwrap();

    // 旧 DEFERRED 实现在此直接 SQLITE_BUSY；IMMEDIATE 会按 busy_timeout 等写锁释放。
    let outcome = store.merge(&[], i64::MAX).unwrap();
    assert_eq!(outcome.written, 0);
    writer.join().unwrap();
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn merge_is_idempotent_and_query_filters_by_agent() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let entries = vec![entry("a", 1000, 10, Some(0.01)), entry("b", 2000, 20, None)];
    assert_eq!(store.merge(&entries, 0).unwrap().written, 2);
    assert_eq!(
        store.merge(&entries, 0).unwrap().written,
        0,
        "replaying unchanged rows must not rewrite them"
    );
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            agent_ids: vec!["claude-code".to_owned()],
            page: 0,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 2);
    assert_eq!(page.entries[0].request_key, "b");
    assert_eq!(page.entries[1].request_key, "a");
}

#[test]
fn merge_never_shrinks_tokens_and_fills_cost() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    store.merge(&[entry("a", 1000, 10, None)], 0).unwrap();
    store.merge(&[entry("a", 1000, 4, Some(0.5))], 0).unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            page: 0,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.entries[0].input, 10);
    assert_eq!(page.entries[0].cost_usd, Some(0.5));
}

#[test]
fn merge_prunes_detail_older_than_cutoff() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    store
        .merge(
            &[entry("old", 1000, 1, None), entry("new", 5000, 1, None)],
            3000,
        )
        .unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            page: 0,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1);
    assert_eq!(page.entries[0].request_key, "new");
}

#[test]
fn query_filters_model_and_status() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let mut other = entry("other", 3000, 1, None);
    other.agent_id = "codex".to_owned();
    other.model = Some("gpt-6.2".to_owned());
    other.status_code = 500;
    store.merge(&[entry("a", 1000, 1, None), other], 0).unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            model: Some("gpt-6.2".to_owned()),
            status: Some(500),
            page: 0,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1);
    assert_eq!(page.entries[0].agent_id, "codex");
}

/// C249: only real changes pass the upsert guard; every merge rule still applies.
#[test]
fn merge_rewrites_only_rows_that_change() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let base = entry("a", 1000, 10, None);
    assert_eq!(
        store.merge(std::slice::from_ref(&base), 0).unwrap().written,
        1
    );

    let mut smaller = base.clone();
    smaller.input = 4;
    assert_eq!(
        store.merge(&[smaller], 0).unwrap().written,
        0,
        "shrinking is a no-op"
    );

    let mut priced = base.clone();
    priced.cost_usd = Some(0.2);
    priced.pricing_model = Some("claude-opus-5-5".to_owned());
    assert_eq!(
        store
            .merge(std::slice::from_ref(&priced), 0)
            .unwrap()
            .written,
        1,
        "null cost is filled"
    );
    assert_eq!(
        store
            .merge(std::slice::from_ref(&priced), 0)
            .unwrap()
            .written,
        0
    );

    let mut timed = priced.clone();
    timed.latency_ms = Some(2_500);
    timed.timing_source = Some(TimingSource::Native);
    assert_eq!(
        store
            .merge(std::slice::from_ref(&timed), 0)
            .unwrap()
            .written,
        1,
        "first timing is kept"
    );
    let mut partial_retime = timed.clone();
    partial_retime.input = 4;
    partial_retime.latency_ms = Some(9_000);
    assert_eq!(
        store
            .merge(std::slice::from_ref(&partial_retime), 0)
            .unwrap()
            .written,
        0,
        "a partial replay must not overwrite timing"
    );
    let mut retimed = timed.clone();
    retimed.latency_ms = Some(9_000);
    assert_eq!(
        store.merge(&[retimed], 0).unwrap().written,
        1,
        "a covering same-source replay may correct timing"
    );

    let mut grown = timed.clone();
    grown.output = 50;
    assert_eq!(
        store.merge(&[grown], 0).unwrap().written,
        1,
        "growth is written"
    );

    let mut relabeled = timed.clone();
    relabeled.output = 50;
    relabeled.latency_ms = Some(9_000);
    relabeled.raw_model = Some("Claude Opus 5.5".to_owned());
    assert_eq!(
        store.merge(&[relabeled], 0).unwrap().written,
        1,
        "label change is written"
    );

    let row = stored_by_key(&store, "a");
    assert_eq!(row.input, 10);
    assert_eq!(row.output, 50);
    assert_eq!(row.cost_usd, Some(0.2));
    assert_eq!(row.latency_ms, Some(9_000));
    assert_eq!(row.raw_model.as_deref(), Some("Claude Opus 5.5"));
}

fn timed_entry(
    key: &str,
    input: u64,
    source: TimingSource,
    latency_ms: i64,
    first_token_ms: Option<i64>,
) -> RequestLogEntry {
    let mut row = entry(key, 1000, input, None);
    row.input = input;
    row.latency_ms = Some(latency_ms);
    row.first_token_ms = first_token_ms;
    row.timing_source = Some(source);
    row
}

#[test]
fn timing_merge_upgrades_estimate_to_native_and_never_downgrades() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let estimated = timed_entry("a", 10, TimingSource::Estimated, 1_200, Some(300));
    assert_eq!(
        store
            .merge(std::slice::from_ref(&estimated), 0)
            .unwrap()
            .written,
        1
    );
    let native = timed_entry("a", 10, TimingSource::Native, 1_300, None);
    assert_eq!(store.merge(&[native], 0).unwrap().written, 1);
    let row = stored_by_key(&store, "a");
    assert_eq!(row.timing_source, Some(TimingSource::Native));
    assert_eq!(row.latency_ms, Some(1_300));
    assert_eq!(
        row.first_token_ms, None,
        "cross-source upgrade replaces whole timing"
    );

    let downgrade = timed_entry("a", 10, TimingSource::Estimated, 5_000, Some(100));
    assert_eq!(
        store.merge(&[downgrade], 0).unwrap().written,
        0,
        "estimated timing must never overwrite native"
    );
    let row = stored_by_key(&store, "a");
    assert_eq!(row.timing_source, Some(TimingSource::Native));
    assert_eq!(row.latency_ms, Some(1_300));
}

#[test]
fn partial_replay_does_not_erase_valid_first_token() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let base = timed_entry("a", 10, TimingSource::Estimated, 1_200, Some(300));
    assert_eq!(
        store.merge(std::slice::from_ref(&base), 0).unwrap().written,
        1
    );
    let mut partial = timed_entry("a", 4, TimingSource::Estimated, 9_999, Some(50));
    partial.input = 4;
    assert_eq!(store.merge(&[partial], 0).unwrap().written, 0);
    let covering = timed_entry("a", 10, TimingSource::Estimated, 1_250, None);
    assert_eq!(store.merge(&[covering], 0).unwrap().written, 1);
    let row = stored_by_key(&store, "a");
    assert_eq!(row.latency_ms, Some(1_250));
    assert_eq!(
        row.first_token_ms,
        Some(300),
        "missing new first token keeps old value"
    );
}

#[test]
fn legacy_native_zero_first_token_keeps_latency() {
    let timing = collector_domain::RequestTiming::native(2_000, Some(0)).unwrap();
    assert_eq!(timing.latency_ms, 2_000);
    assert_eq!(timing.first_token_ms, None);
}

#[test]
fn provider_id_merge_normalizes_and_never_clears() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let mut row = entry("a", 1000, 10, None);
    row.provider_id = Some("  anthropic  ".to_owned());
    assert_eq!(store.merge(&[row.clone()], 0).unwrap().written, 1);
    let stored_row = stored_by_key(&store, "a");
    assert_eq!(stored_row.provider_id.as_deref(), Some("anthropic"));
    assert_eq!(
        store.merge(&[row], 0).unwrap().written,
        0,
        "unchanged provider replay stays guarded"
    );

    let mut renamed = entry("a", 1000, 10, None);
    renamed.provider_id = Some("openai".to_owned());
    assert_eq!(
        store.merge(&[renamed], 0).unwrap().written,
        1,
        "non-empty provider updates the stored value"
    );
    assert_eq!(
        stored_by_key(&store, "a").provider_id.as_deref(),
        Some("openai")
    );

    let mut cleared = entry("a", 1000, 10, None);
    cleared.output = 5;
    assert_eq!(store.merge(&[cleared], 0).unwrap().written, 1);
    assert_eq!(
        stored_by_key(&store, "a").provider_id.as_deref(),
        Some("openai"),
        "NULL provider must never clear a stored one"
    );

    let mut invalid = entry("a", 1000, 10, None);
    invalid.output = 6;
    invalid.provider_id = Some("https://api.example.com".to_owned());
    assert_eq!(store.merge(&[invalid], 0).unwrap().written, 1);
    assert_eq!(
        stored_by_key(&store, "a").provider_id.as_deref(),
        Some("openai"),
        "invalid provider is normalized to NULL before merge"
    );

    let mut dirty_new = entry("dirty", 1000, 1, None);
    dirty_new.provider_id = Some("/Users/me/secret".to_owned());
    store.merge(&[dirty_new], 0).unwrap();
    assert_eq!(stored_by_key(&store, "dirty").provider_id, None);
}

#[test]
fn schema_v1_migrates_in_transaction_and_reads_with_null_projections() {
    let dir = std::env::temp_dir().join(format!(
        "bruce-request-log-migrate-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("request-log.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(
                "CREATE TABLE request_log (
                    agent_id TEXT NOT NULL, request_key TEXT NOT NULL,
                    occurred_at INTEGER NOT NULL, model TEXT, raw_model TEXT, project TEXT,
                    input INTEGER NOT NULL DEFAULT 0, output INTEGER NOT NULL DEFAULT 0,
                    cache_read INTEGER NOT NULL DEFAULT 0,
                    cache_creation INTEGER NOT NULL DEFAULT 0,
                    cache_creation_1h INTEGER NOT NULL DEFAULT 0,
                    cost_usd REAL, pricing_model TEXT,
                    status_code INTEGER NOT NULL DEFAULT 200,
                    fidelity TEXT NOT NULL DEFAULT 'exact',
                    latency_ms INTEGER, first_token_ms INTEGER,
                    PRIMARY KEY (agent_id, request_key)
                );
                PRAGMA user_version = 1;
                INSERT INTO request_log (agent_id, request_key, occurred_at, input, output, latency_ms, first_token_ms)
                VALUES ('antigravity', 'legacy', 1000, 1, 2, 5000, 200);",
            )
            .unwrap();
    }

    let read_only = RequestLogStore::open_read_only(&path).unwrap();
    let row = stored_by_key(&read_only, "legacy");
    assert_eq!(row.latency_ms, Some(5_000));
    assert_eq!(row.timing_source, None);
    assert_eq!(row.provider_id, None, "v1 read-only projects provider NULL");
    let page = read_only
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1);
    assert_eq!(page.stats.providers.len(), 1);
    assert_eq!(page.stats.providers[0].provider_id, None);
    drop(read_only);

    // Concurrent openers on a rollback-journal v1 DB must survive simultaneous
    // WAL mode activation and serialize the non-idempotent ALTER TABLE (C286).
    let threads = 6;
    let barrier = std::sync::Arc::new(std::sync::Barrier::new(threads));
    let mut handles = Vec::with_capacity(threads);
    for _ in 0..threads {
        let db_path = path.clone();
        let gate = std::sync::Arc::clone(&barrier);
        handles.push(std::thread::spawn(move || {
            gate.wait();
            RequestLogStore::open(&db_path).unwrap()
        }));
    }
    let mut stores: Vec<RequestLogStore> = handles
        .into_iter()
        .map(|handle| handle.join().unwrap())
        .collect();
    let migrated_count = stores.iter().filter(|store| store.migrated()).count();
    assert_eq!(migrated_count, 1, "并发首开必须且只能有 1 个连接执行迁移");
    for store in &stores {
        assert_eq!(store.schema_version().unwrap(), SCHEMA_VERSION);
    }
    let mut first = stores.remove(0);
    drop(stores);

    let mut native = timed_entry("legacy", 1, TimingSource::Native, 5_100, Some(250));
    native.agent_id = "antigravity".to_owned();
    native.request_key = "legacy".to_owned();
    native.occurred_at = 1000;
    native.model = None;
    native.output = 2;
    native.provider_id = Some("anthropic".to_owned());
    first.merge(&[native], 0).unwrap();
    let row = stored_by_key(&first, "legacy");
    assert_eq!(row.timing_source, Some(TimingSource::Native));
    assert_eq!(row.latency_ms, Some(5_100));
    assert_eq!(row.provider_id.as_deref(), Some("anthropic"));
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn schema_v2_migrates_and_reads_with_null_provider_projection() {
    let dir = std::env::temp_dir().join(format!(
        "bruce-request-log-migrate-v2-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("request-log.sqlite");
    {
        let connection = Connection::open(&path).unwrap();
        connection
            .execute_batch(
                "CREATE TABLE request_log (
                    agent_id TEXT NOT NULL, request_key TEXT NOT NULL,
                    occurred_at INTEGER NOT NULL, model TEXT, raw_model TEXT, project TEXT,
                    input INTEGER NOT NULL DEFAULT 0, output INTEGER NOT NULL DEFAULT 0,
                    cache_read INTEGER NOT NULL DEFAULT 0,
                    cache_creation INTEGER NOT NULL DEFAULT 0,
                    cache_creation_1h INTEGER NOT NULL DEFAULT 0,
                    cost_usd REAL, pricing_model TEXT,
                    status_code INTEGER NOT NULL DEFAULT 200,
                    fidelity TEXT NOT NULL DEFAULT 'exact',
                    latency_ms INTEGER, first_token_ms INTEGER, timing_source TEXT,
                    PRIMARY KEY (agent_id, request_key)
                );
                PRAGMA user_version = 2;
                INSERT INTO request_log
                    (agent_id, request_key, occurred_at, input, output, latency_ms, first_token_ms, timing_source)
                VALUES ('codex', 'v2-row', 1000, 1, 2, 5000, 200, 'native');",
            )
            .unwrap();
    }
    let read_only = RequestLogStore::open_read_only(&path).unwrap();
    let row = stored_by_key(&read_only, "v2-row");
    assert_eq!(row.provider_id, None);
    assert_eq!(row.timing_source, Some(TimingSource::Native));
    drop(read_only);

    let mut store = RequestLogStore::open(&path).unwrap();
    assert!(store.migrated(), "v2 migration forces replay");
    assert_eq!(store.schema_version().unwrap(), SCHEMA_VERSION);
    let mut update = RequestLogEntry::exact("codex", "v2-row", 1000);
    update.input = 1;
    update.output = 2;
    update.provider_id = Some("openai".to_owned());
    assert_eq!(store.merge(&[update], 0).unwrap().written, 1);
    assert_eq!(
        stored_by_key(&store, "v2-row").provider_id.as_deref(),
        Some("openai")
    );
    drop(store);
    let reopened = RequestLogStore::open(&path).unwrap();
    assert!(!reopened.migrated());
    std::fs::remove_dir_all(&dir).ok();
}

/// C249: a replay that covers the stored tokens reprices the row with the
/// current price table (up, down or unpriced), matching the aggregate; a
/// partial replay never overrides an existing cost.
#[test]
fn covering_replays_follow_the_current_price_table() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let priced = |cost: Option<f64>, key: Option<&str>| {
        let mut row = entry("a", 1000, 10, cost);
        row.pricing_model = key.map(str::to_owned);
        row
    };
    let read = |store: &RequestLogStore| {
        let row = stored_by_key(store, "a");
        (row.cost_usd, row.pricing_model)
    };
    store.merge(&[priced(Some(0.1), Some("k1"))], 0).unwrap();
    for (cost, key) in [(Some(0.2), Some("k2")), (Some(0.05), Some("k2"))] {
        assert_eq!(store.merge(&[priced(cost, key)], 0).unwrap().written, 1);
        assert_eq!(read(&store), (cost, key.map(str::to_owned)));
    }
    let mut partial = priced(Some(0.01), Some("k3"));
    partial.input = 4;
    assert_eq!(store.merge(&[partial], 0).unwrap().written, 0);
    assert_eq!(read(&store), (Some(0.05), Some("k2".to_owned())));

    assert_eq!(store.merge(&[priced(None, None)], 0).unwrap().written, 1);
    assert_eq!(
        read(&store),
        (None, None),
        "now unpriced, like the aggregate"
    );
}

#[test]
fn merge_reports_pruned_rows_even_without_new_entries() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    store
        .merge(
            &[entry("old", 1000, 1, None), entry("new", 5000, 1, None)],
            0,
        )
        .unwrap();
    assert_eq!(
        store.merge(&[], 3000).unwrap(),
        MergeOutcome {
            written: 0,
            pruned: 1
        }
    );
}

/// C249: choosing a model narrows rows and totals but keeps the model menu whole.
#[test]
fn model_facet_ignores_the_selected_model() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let mut other = entry("b", 2000, 5, Some(0.1));
    other.model = Some("claude-sonnet-5-5".to_owned());
    let mut codex = entry("c", 3000, 7, None);
    codex.agent_id = "codex".to_owned();
    codex.model = Some("gpt-6.2".to_owned());
    store
        .merge(&[entry("a", 1000, 10, Some(0.3)), other, codex], 0)
        .unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            agent_ids: vec!["claude-code".to_owned()],
            model: Some("claude-sonnet-5-5".to_owned()),
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1);
    assert_eq!(page.tokens, 5);
    assert_eq!(page.cost_usd, 0.1);
    assert_eq!(page.entries[0].request_key, "b");
    assert_eq!(
        page.models,
        vec!["claude-opus-5-5".to_owned(), "claude-sonnet-5-5".to_owned()],
        "facet keeps the agent filter but drops the model filter"
    );
}

#[test]
fn unknown_schema_version_is_rejected() {
    let connection = Connection::open_in_memory().unwrap();
    connection.pragma_update(None, "user_version", 99).unwrap();
    assert!(matches!(
        ensure_schema(&connection),
        Err(RequestLogError::UnsupportedSchema(99))
    ));
}

#[test]
fn query_stats_cover_summary_providers_models_and_filters() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let base = |key: &str,
                agent: &str,
                provider: Option<&str>,
                occurred_at: i64,
                model: Option<&str>,
                pricing: Option<&str>,
                input: u64,
                output: u64,
                cache_read: u64,
                cache_creation: u64,
                cost: Option<f64>,
                status: u16,
                latency_ms: Option<i64>,
                first_token_ms: Option<i64>,
                timing_source: Option<TimingSource>| {
        let mut row = RequestLogEntry::exact(agent, key, occurred_at);
        row.provider_id = provider.map(str::to_owned);
        row.model = model.map(str::to_owned);
        row.raw_model = model.map(str::to_owned);
        row.pricing_model = pricing.map(str::to_owned);
        row.input = input;
        row.output = output;
        row.cache_read = cache_read;
        row.cache_creation = cache_creation;
        row.cost_usd = cost;
        row.status_code = status;
        row.latency_ms = latency_ms;
        row.first_token_ms = first_token_ms;
        row.timing_source = timing_source;
        row
    };
    let rows = vec![
        base(
            "r1",
            "claude-code",
            Some("anthropic"),
            4000,
            Some("claude-opus-5-6"),
            Some("Claude-Opus-5-6"),
            100,
            600,
            50,
            25,
            Some(0.5),
            200,
            Some(2000),
            Some(300),
            Some(TimingSource::Native),
        ),
        base(
            "r2",
            "claude-code",
            Some("anthropic"),
            3000,
            Some("claude-opus-5-6"),
            Some("claude-opus-5-6"),
            100,
            400,
            50,
            25,
            Some(0.25),
            200,
            Some(1200),
            Some(500),
            Some(TimingSource::Estimated),
        ),
        base(
            "r3",
            "codex",
            Some("openai"),
            2000,
            Some("GPT-6.2"),
            None,
            40,
            250,
            10,
            0,
            None,
            200,
            Some(5000),
            Some(1000),
            Some(TimingSource::Estimated),
        ),
        base(
            "r4",
            "zcode",
            None,
            1000,
            None,
            None,
            5,
            0,
            0,
            0,
            None,
            500,
            Some(100),
            Some(10),
            Some(TimingSource::Native),
        ),
    ];
    store.merge(&rows, 0).unwrap();

    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            page: 0,
            page_size: 2,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 4);
    assert_eq!(page.tokens, 1655);
    assert_eq!(page.priced_request_count, 2);
    assert_eq!(page.unpriced_request_count, 2);
    assert_eq!(page.avg_tokens, 413);
    assert_eq!(page.entries.len(), 2);
    assert_eq!(page.entries[0].request_key, "r1");
    assert_eq!(page.entries[0].provider_id.as_deref(), Some("anthropic"));
    assert_eq!(page.entries[1].request_key, "r2");
    assert_eq!(page.stats.providers.len(), 3);
    assert_eq!(page.stats.models.len(), 3);
    assert_eq!(page.stats.providers[0].agent_id, "claude-code");
    assert_eq!(
        page.stats.providers[0].provider_id.as_deref(),
        Some("anthropic")
    );
    assert_eq!(page.stats.providers[0].request_count, 2);
    assert_eq!(page.stats.providers[0].tokens, 1350);
    assert_eq!(
        page.stats.providers[0].native_first_token_median_ms,
        Some(300)
    );
    assert_eq!(
        page.stats.providers[0].estimated_first_token_median_ms,
        Some(500)
    );
    assert_eq!(page.stats.providers[2].agent_id, "zcode");
    assert_eq!(page.stats.providers[2].provider_id, None);
    assert_eq!(
        page.stats.models[0].model.as_deref(),
        Some("claude-opus-5-6"),
        "different pricing-model casing folds into one group"
    );
    assert!(page.stats.models.iter().any(|row| row.model.is_none()));

    // Additive invariant: sum(providers) == sum(models) == summary.
    for (provider_sum, model_sum) in [
        (
            page.stats
                .providers
                .iter()
                .map(|row| row.request_count)
                .sum::<u64>(),
            page.stats
                .models
                .iter()
                .map(|row| row.request_count)
                .sum::<u64>(),
        ),
        (
            page.stats
                .providers
                .iter()
                .map(|row| row.tokens)
                .sum::<u64>(),
            page.stats.models.iter().map(|row| row.tokens).sum::<u64>(),
        ),
        (
            page.stats
                .providers
                .iter()
                .map(|row| row.priced_request_count)
                .sum::<u64>(),
            page.stats
                .models
                .iter()
                .map(|row| row.priced_request_count)
                .sum::<u64>(),
        ),
        (
            page.stats
                .providers
                .iter()
                .map(|row| row.unpriced_request_count)
                .sum::<u64>(),
            page.stats
                .models
                .iter()
                .map(|row| row.unpriced_request_count)
                .sum::<u64>(),
        ),
    ] {
        assert_eq!(provider_sum, model_sum);
    }
    assert_eq!(
        page.stats
            .providers
            .iter()
            .map(|row| row.request_count)
            .sum::<u64>(),
        page.total
    );
    assert_eq!(
        page.stats.models.iter().map(|row| row.tokens).sum::<u64>(),
        page.tokens
    );
    assert!(
        (page
            .stats
            .providers
            .iter()
            .map(|row| row.cost_usd)
            .sum::<f64>()
            - page.cost_usd)
            .abs()
            < 1e-12
    );

    // Filters apply before aggregation; stats shrink with the detail set.
    let filtered = store
        .query(&RequestLogFilter {
            start: 0,
            end: 10_000,
            agent_ids: vec!["codex".to_owned()],
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(filtered.total, 1);
    assert_eq!(filtered.stats.providers.len(), 1);
    assert_eq!(
        filtered.stats.providers[0].provider_id.as_deref(),
        Some("openai")
    );
    assert_eq!(filtered.stats.models.len(), 1);
    assert_eq!(filtered.stats.models[0].model.as_deref(), Some("gpt-6.2"));
    assert_eq!(filtered.stats.models[0].unpriced_request_count, 1);
}

#[test]
fn effective_model_key_matches_shared_fixture() {
    let fixture: Value = serde_json::from_str(include_str!(
        "../../../../../tests/fixtures/bridge/request-log-stats-cases.json"
    ))
    .unwrap();
    for case in fixture["modelKeys"].as_array().unwrap() {
        let actual = effective_model_key(
            case["pricingModel"].as_str(),
            case["model"].as_str(),
            case["rawModel"].as_str(),
        );
        assert_eq!(
            actual.as_deref(),
            case["expected"].as_str(),
            "model key case {:?}",
            case
        );
    }
}

#[test]
fn median_matches_shared_fixture() {
    let fixture: Value = serde_json::from_str(include_str!(
        "../../../../../tests/fixtures/bridge/request-log-stats-cases.json"
    ))
    .unwrap();
    for case in fixture["medianCases"].as_array().unwrap() {
        let samples: Vec<i64> = case["samples"]
            .as_array()
            .unwrap()
            .iter()
            .map(|value| value.as_i64().unwrap())
            .collect();
        assert_eq!(
            median_ms(&samples),
            case["expectedMedianMs"].as_i64(),
            "median case {}",
            case["name"].as_str().unwrap()
        );
        assert_eq!(
            samples.len() as u64,
            case["expectedSampleCount"].as_u64().unwrap()
        );
    }
}

#[test]
fn stats_accumulator_matches_shared_fixture() {
    let fixture: Value = serde_json::from_str(include_str!(
        "../../../../../tests/fixtures/bridge/request-log-stats-cases.json"
    ))
    .unwrap();
    for case in fixture["statsCases"].as_array().unwrap() {
        let mut accumulator = RequestLogStatsAccumulator::new();
        for row in case["rows"].as_array().unwrap() {
            let agent_id = row["agentId"].as_str().unwrap().to_owned();
            let provider_id = row["providerId"].as_str().map(str::to_owned);
            let pricing_model = row["pricingModel"].as_str().map(str::to_owned);
            let model = row["model"].as_str().map(str::to_owned);
            let raw_model = row["rawModel"].as_str().map(str::to_owned);
            let timing_source = row["timingSource"].as_str().and_then(TimingSource::parse);
            accumulator.observe(StatsObservation {
                agent_id: &agent_id,
                provider_id: provider_id.as_deref(),
                pricing_model: pricing_model.as_deref(),
                model: model.as_deref(),
                raw_model: raw_model.as_deref(),
                input: row["input"].as_u64().unwrap(),
                output: row["output"].as_u64().unwrap(),
                cache_read: row["cacheRead"].as_u64().unwrap(),
                cache_creation: row["cacheCreation"].as_u64().unwrap(),
                cost_usd: row["costUsd"].as_f64(),
                status_code: row["statusCode"].as_u64().unwrap() as u16,
                latency_ms: row["latencyMs"].as_i64(),
                first_token_ms: row["firstTokenMs"].as_i64(),
                timing_source,
            });
        }
        let (summary, stats) = accumulator.finish();
        let expected_summary = &case["expectedSummary"];
        assert_eq!(summary.total, expected_summary["total"].as_u64().unwrap());
        assert_eq!(summary.tokens, expected_summary["tokens"].as_u64().unwrap());
        assert!(
            (summary.cost_usd - expected_summary["costUsd"].as_f64().unwrap()).abs() < 1e-12,
            "summary cost case {}",
            case["name"].as_str().unwrap()
        );
        assert_eq!(
            summary.avg_tokens,
            expected_summary["avgTokens"].as_u64().unwrap()
        );
        assert_eq!(
            summary.priced_request_count,
            expected_summary["pricedRequestCount"].as_u64().unwrap()
        );
        assert_eq!(
            summary.unpriced_request_count,
            expected_summary["unpricedRequestCount"].as_u64().unwrap()
        );
        let expected_providers: Vec<ProviderStatRow> =
            serde_json::from_value(case["expectedProviders"].clone()).unwrap();
        let expected_models: Vec<ModelStatRow> =
            serde_json::from_value(case["expectedModels"].clone()).unwrap();
        assert_eq!(stats.providers, expected_providers);
        assert_eq!(stats.models, expected_models);
    }
}

#[test]
fn sort_order_matches_shared_fixture() {
    let fixture: Value = serde_json::from_str(include_str!(
        "../../../../../tests/fixtures/bridge/request-log-stats-cases.json"
    ))
    .unwrap();
    let sort_cases = &fixture["sortCases"];
    let mut provider_accumulator = RequestLogStatsAccumulator::new();
    for row in sort_cases["providerRows"].as_array().unwrap() {
        let agent_id = row["agentId"].as_str().unwrap().to_owned();
        let provider_id = row["providerId"].as_str().map(str::to_owned);
        for _ in 0..row["requestCount"].as_u64().unwrap() {
            provider_accumulator.observe(StatsObservation {
                agent_id: &agent_id,
                provider_id: provider_id.as_deref(),
                pricing_model: None,
                model: None,
                raw_model: None,
                input: 0,
                output: 0,
                cache_read: 0,
                cache_creation: 0,
                cost_usd: None,
                status_code: 200,
                latency_ms: None,
                first_token_ms: None,
                timing_source: None,
            });
        }
    }
    let (_, provider_stats) = provider_accumulator.finish();
    let actual_providers: Vec<(String, Option<String>)> = provider_stats
        .providers
        .iter()
        .map(|row| (row.agent_id.clone(), row.provider_id.clone()))
        .collect();
    let expected_providers: Vec<(String, Option<String>)> = sort_cases["expectedProviderOrder"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| {
            (
                row["agentId"].as_str().unwrap().to_owned(),
                row["providerId"].as_str().map(str::to_owned),
            )
        })
        .collect();
    assert_eq!(actual_providers, expected_providers);

    let mut model_accumulator = RequestLogStatsAccumulator::new();
    for row in sort_cases["modelRows"].as_array().unwrap() {
        let model = row["model"].as_str().map(str::to_owned);
        for _ in 0..row["requestCount"].as_u64().unwrap() {
            model_accumulator.observe(StatsObservation {
                agent_id: "claude-code",
                provider_id: None,
                pricing_model: None,
                model: model.as_deref(),
                raw_model: None,
                input: 0,
                output: 0,
                cache_read: 0,
                cache_creation: 0,
                cost_usd: None,
                status_code: 200,
                latency_ms: None,
                first_token_ms: None,
                timing_source: None,
            });
        }
    }
    let (_, model_stats) = model_accumulator.finish();
    let actual_models: Vec<Option<String>> = model_stats
        .models
        .iter()
        .map(|row| row.model.clone())
        .collect();
    let expected_models: Vec<Option<String>> = sort_cases["expectedModelOrder"]
        .as_array()
        .unwrap()
        .iter()
        .map(|value| value.as_str().map(str::to_owned))
        .collect();
    assert_eq!(actual_models, expected_models);
}

#[test]
fn speed_policy_fixture_boundaries_and_summary_cases() {
    let fixture: Value = serde_json::from_str(include_str!(
        "../../../../../tests/fixtures/bridge/request-log-speed-policy.json"
    ))
    .unwrap();
    for case in fixture["cases"].as_array().unwrap() {
        let eligible = collector_domain::is_speed_eligible(
            case["statusCode"].as_u64().unwrap() as u16,
            case["output"].as_u64().unwrap(),
            case["latencyMs"].as_i64(),
        );
        assert_eq!(
            eligible,
            !case["expectedSpeed"].is_null(),
            "case {}",
            case["name"].as_str().unwrap()
        );
    }
    for case in fixture["summaryCases"].as_array().unwrap() {
        let output = case["speedOutputTokens"].as_u64().unwrap();
        let latency = case["speedLatencyMs"].as_u64().unwrap();
        let speed = (latency > 0).then(|| output as f64 * 1000.0 / latency as f64);
        match (speed, case["expectedSpeed"].as_f64()) {
            (None, None) => {}
            (Some(actual), Some(expected)) => {
                assert!(
                    (actual - expected).abs() < 0.0001,
                    "summary speed case {}",
                    case["name"].as_str().unwrap()
                );
            }
            (actual, expected) => panic!(
                "summary speed case {}: {actual:?} != {expected:?}",
                case["name"].as_str().unwrap()
            ),
        }
    }
}

fn sync_stamp() -> SyncStamp {
    SyncStamp {
        pricing: u64::MAX - 1,
        mapping: 5,
        calibrated_on: "2026-12-28".to_owned(),
    }
}

fn sync_update(base: Option<&str>, revision: Option<&str>) -> SyncUpdate {
    SyncUpdate {
        agent_id: "claude-code".to_owned(),
        base: base.map(str::to_owned),
        revision: revision.map(str::to_owned),
        digest: None,
    }
}

/// C317: 版本与行同一事务写入; 价卡、映射或日期任一不同都视为没有写入过。
#[test]
fn synced_revision_requires_the_same_pricing_mapping_and_day() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let stamp = sync_stamp();
    assert!(store.synced_revisions(&stamp).unwrap().is_empty());
    let rows = [entry("a", 1_000, 10, None)];
    let updates = [sync_update(None, Some("r1"))];
    store
        .merge_synced(&rows, 0, Some((&stamp, &updates)))
        .unwrap();
    assert_eq!(store.synced_revisions(&stamp).unwrap()["claude-code"], "r1");
    assert_eq!(stored_by_key(&store, "a").input, 10);

    for other in [
        SyncStamp {
            pricing: 1,
            ..stamp.clone()
        },
        SyncStamp {
            mapping: 6,
            ..stamp.clone()
        },
        SyncStamp {
            calibrated_on: "2026-12-29".to_owned(),
            ..stamp.clone()
        },
    ] {
        assert!(
            store.synced_revisions(&other).unwrap().is_empty(),
            "{other:?}"
        );
    }
}

/// C317: 增量只有接在已记录的版本之后才推进; 起点不符或来源状态不确定时清除记录,
/// 下一轮由全量重放补齐。
#[test]
fn synced_revision_advances_only_from_the_recorded_base() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let stamp = sync_stamp();
    let mut apply = |base: Option<&str>, revision: Option<&str>| {
        let updates = [sync_update(base, revision)];
        store
            .merge_synced(&[], 0, Some((&stamp, &updates)))
            .unwrap();
        store
            .synced_revisions(&stamp)
            .unwrap()
            .remove("claude-code")
    };
    assert_eq!(
        apply(Some("r0"), Some("r1")),
        None,
        "没有记录时不能只凭增量登记"
    );
    assert_eq!(apply(None, Some("r1")).as_deref(), Some("r1"));
    assert_eq!(apply(Some("r1"), Some("r2")).as_deref(), Some("r2"));
    assert_eq!(apply(Some("r2"), Some("r2")).as_deref(), Some("r2"));
    assert_eq!(apply(Some("r1"), Some("r3")), None, "起点不符");
    assert_eq!(apply(None, Some("r3")).as_deref(), Some("r3"));
    assert_eq!(apply(None, None), None, "来源状态不确定");
}

fn record(key: &str, output: u64) -> RequestRecord {
    RequestRecord {
        key: key.to_owned(),
        timestamp_millis: 1_000,
        model: Some("claude-opus-5-5".to_owned()),
        raw_model: None,
        provider_id: None,
        project: None,
        input: 1,
        output,
        cache_read: 0,
        cache_creation: 0,
        cache_creation_1h: 0,
        fidelity: "exact".to_owned(),
        timing: None,
    }
}

/// C315: 只挑出内容变化或新增的行; 同一键有多行时整组重写; 口径或日期变化时全部重写。
#[test]
fn digest_selects_only_changed_rows() {
    let stamp = sync_stamp();
    let before = [
        record("a", 1),
        record("b", 2),
        record("b", 3),
        record("c", 4),
    ];
    let previous = RowDigest::of(&before, &stamp);
    let changed = |rows: &[RequestRecord], stamp: &SyncStamp| -> Vec<(String, u64)> {
        let changed = RowDigest::of(rows, stamp).changed(&previous, rows);
        let pairs = changed.iter().map(|row| (row.key.clone(), row.output));
        pairs.collect()
    };
    let pair = |key: &str, output| (key.to_owned(), output);
    assert!(changed(&before, &stamp).is_empty());

    let mut after = before.to_vec();
    after[2].output = 30;
    after.push(record("d", 5));
    after.remove(0);
    assert_eq!(
        changed(&after, &stamp),
        [pair("b", 2), pair("b", 30), pair("d", 5)]
    );

    let mut timed = before.to_vec();
    timed[3].timing = collector_domain::RequestTiming::native(900, None);
    assert_eq!(changed(&timed, &stamp), [pair("c", 4)], "任何字段都计入");

    let tomorrow = SyncStamp {
        calibrated_on: "2026-12-29".to_owned(),
        ..stamp
    };
    assert_eq!(changed(&before, &tomorrow).len(), before.len());
}

/// C315: 摘要随行同一事务保存; 旧库没有该表或内容残缺时按空摘要处理, 只会多写。
#[test]
fn digest_is_stored_per_source_and_tolerates_damage() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let stamp = sync_stamp();
    assert_eq!(
        store.row_digest("claude-code").unwrap(),
        RowDigest::default()
    );
    let digest = RowDigest::of(&[record("a", 1), record("b", 2)], &stamp);
    let mut update = sync_update(None, Some("r1"));
    update.digest = Some(digest.clone());
    store
        .merge_synced(&[], 0, Some((&stamp, &[update])))
        .unwrap();
    assert_eq!(store.row_digest("claude-code").unwrap(), digest);
    assert_eq!(store.row_digest("codex").unwrap(), RowDigest::default());

    // 没有新摘要时保留原来的。
    let update = sync_update(Some("r1"), Some("r2"));
    store
        .merge_synced(&[], 0, Some((&stamp, &[update])))
        .unwrap();
    assert_eq!(store.row_digest("claude-code").unwrap(), digest);

    store
        .connection
        .execute("UPDATE request_log_digest SET rows = x'0102'", [])
        .unwrap();
    assert_eq!(
        store.row_digest("claude-code").unwrap(),
        RowDigest::default()
    );
}

/// C334: 当日模型输出速率按时间窗口 + is_speed_eligible 规则汇总, 大小写不敏感。
#[test]
fn model_speed_aggregates_filters_window_and_eligibility() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let make = |key: &str,
                agent: &str,
                model: Option<&str>,
                at: i64,
                output: u64,
                latency_ms: Option<i64>,
                status: u16| {
        let mut row = RequestLogEntry::exact(agent, key, at);
        row.model = model.map(str::to_owned);
        row.output = output;
        row.latency_ms = latency_ms;
        row.status_code = status;
        row
    };
    let rows = vec![
        // 两条同模型达标样本 (含大小写差异) 应合并相加: output=1000, latency=15000ms
        make(
            "ok-1",
            "claude-code",
            Some("Claude-Opus-4-6"),
            2_000,
            400,
            Some(5_000),
            200,
        ),
        make(
            "ok-2",
            "claude-code",
            Some("claude-opus-4-6"),
            3_000,
            600,
            Some(10_000),
            201,
        ),
        // 另一 Agent 同名模型应独立计数
        make(
            "ok-codex",
            "codex",
            Some("gpt-5.4"),
            4_000,
            800,
            Some(8_000),
            200,
        ),
        // 窗口外不计入
        make(
            "old",
            "claude-code",
            Some("claude-opus-4-6"),
            500,
            1_000,
            Some(5_000),
            200,
        ),
        // 非 2xx 不计入
        make(
            "err",
            "claude-code",
            Some("claude-opus-4-6"),
            2_500,
            1_000,
            Some(5_000),
            500,
        ),
        // output < 200 不计入
        make(
            "short-out",
            "claude-code",
            Some("claude-sonnet-4-6"),
            2_500,
            199,
            Some(5_000),
            200,
        ),
        // latency < 1000ms 不计入
        make(
            "short-lat",
            "claude-code",
            Some("claude-sonnet-4-6"),
            2_500,
            500,
            Some(999),
            200,
        ),
        // > 10000 tok/s 异常值不计入
        make(
            "outlier",
            "claude-code",
            Some("claude-sonnet-4-6"),
            2_500,
            50_000,
            Some(1_000),
            200,
        ),
        // 无延迟不计入
        make(
            "no-lat",
            "claude-code",
            Some("claude-sonnet-4-6"),
            2_500,
            500,
            None,
            200,
        ),
    ];
    store.merge(&rows, 0).unwrap();

    let speeds = store.model_speed_aggregates(1_000, 5_000).unwrap();
    assert_eq!(speeds.len(), 2);
    assert_eq!(
        speeds.get(&("claude-code".to_owned(), "claude-opus-4-6".to_owned())),
        Some(&ModelSpeedAggregate {
            output_tokens: 1_000,
            latency_ms: 15_000,
        })
    );
    assert_eq!(
        speeds.get(&("codex".to_owned(), "gpt-5.4".to_owned())),
        Some(&ModelSpeedAggregate {
            output_tokens: 800,
            latency_ms: 8_000,
        })
    );
    assert!(!speeds.contains_key(&("claude-code".to_owned(), "claude-sonnet-4-6".to_owned())));
}

/// C340: 同键有效覆盖更新（含仅时间变化的有效修正）同步刷新 occurred_at，
/// 跨峰时间与费用一致、跨 30 天截止点不再写 1 删 1；非覆盖旧观测不改写 occurred_at 与价格。
#[test]
fn c340_covering_update_refreshes_occurred_at_and_protects_non_covering_rows() {
    let mut store = RequestLogStore::open_in_memory().unwrap();
    let cutoff = 1_796_000_000_000_i64;
    let old_ts = cutoff - 60_000; // 30 天截止点前 1 分钟
    let new_ts = cutoff + 60_000; // 30 天截止点后 1 分钟
    let peak_ts = cutoff + 3_600_000;

    // 1. 初始写入（在旧时间、基础价）
    let mut row = RequestLogEntry {
        agent_id: "claude-code".to_owned(),
        request_key: "k-c340".to_owned(),
        occurred_at: old_ts,
        model: Some("qwen3.7-plus".to_owned()),
        raw_model: Some("qwen3.7-plus".to_owned()),
        provider_id: None,
        project: None,
        input: 100_000,
        output: 10_000,
        cache_read: 0,
        cache_creation: 0,
        cache_creation_1h: 0,
        cost_usd: Some(0.056),
        pricing_model: Some("qwen3.7-plus".to_owned()),
        status_code: 200,
        fidelity: "exact".to_owned(),
        latency_ms: None,
        first_token_ms: None,
        timing_source: None,
    };
    let out1 = store.merge(std::slice::from_ref(&row), 0).unwrap();
    assert_eq!(out1.written, 1);

    // 2. 仅时间变化的有效覆盖（跨 30 天截止点）：同步刷新 occurred_at，同轮写 1 删 0！
    row.occurred_at = new_ts;
    let out2 = store.merge(std::slice::from_ref(&row), cutoff).unwrap();
    assert_eq!(out2.written, 1, "仅时间变化的有效覆盖必须触发更新");
    assert_eq!(
        out2.pruned, 0,
        "刷新 occurred_at >= cutoff 后不得被同轮误删"
    );
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page: 0,
            page_size: 10,
            ..Default::default()
        })
        .unwrap();
    assert_eq!(page.entries.len(), 1);
    assert_eq!(page.entries[0].occurred_at, new_ts);

    // 3. 跨峰值有效覆盖（时间与费用同步刷新）
    row.occurred_at = peak_ts;
    row.cost_usd = Some(0.112);
    let out3 = store.merge(std::slice::from_ref(&row), cutoff).unwrap();
    assert_eq!(out3.written, 1);
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page: 0,
            page_size: 10,
            ..Default::default()
        })
        .unwrap();
    assert_eq!(page.entries[0].occurred_at, peak_ts);
    assert!((page.entries[0].cost_usd.unwrap() - 0.112).abs() < 1e-9);

    // 4. 非覆盖旧观测（output 少于存量）：不得改写 occurred_at 与 cost_usd
    let mut non_covering = row.clone();
    non_covering.output = 5_000;
    non_covering.occurred_at = old_ts;
    non_covering.cost_usd = Some(0.010);
    let out4 = store
        .merge(std::slice::from_ref(&non_covering), cutoff)
        .unwrap();
    assert_eq!(out4.written, 0, "非覆盖旧观测不得改写 occurred_at 与价格");
    assert_eq!(out4.pruned, 0);
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page: 0,
            page_size: 10,
            ..Default::default()
        })
        .unwrap();
    assert_eq!(page.entries[0].occurred_at, peak_ts);
    assert!((page.entries[0].cost_usd.unwrap() - 0.112).abs() < 1e-9);
}
