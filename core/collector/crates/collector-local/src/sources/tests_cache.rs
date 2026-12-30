use super::{
    scan_claude_cached, scan_codebuddy, scan_codebuddy_cached, scan_grok_cached,
    scan_kimi_tree_cached, scan_opencode_cached, scan_pi_cached, scan_zcode_cached, SourceScan,
    SourceScanError,
};
use crate::jsonl_cache::{scan_jsonl_file_from_offset_with_truncated, CachedFilePayload};
use crate::scan_store::ScanStore;
use crate::{RequestDemand, ScanCache, ScanStats};
use collector_domain::{CollectionWindow, TokenBucket};
use collector_runtime::{CancellationToken, RuntimeError};
use serde_json::{json, Map, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub(super) fn window() -> CollectionWindow {
    let context: Map<String, Value> = serde_json::from_value(json!({
        "now": "2026-07-28T12:00:00+08:00",
        "timezone": "Asia/Shanghai",
        "days": 3
    }))
    .unwrap();
    CollectionWindow::from_context(&context).unwrap()
}

pub(super) fn temp_root(label: &str) -> PathBuf {
    let suffix = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let root = std::env::temp_dir().join(format!(
        "bruce-codex-dedup-{label}-{}-{suffix}",
        std::process::id()
    ));
    fs::create_dir_all(&root).unwrap();
    root
}

/// 参照结果: 用一份全新的缓存从头扫描发布入口, 与增量或取回的结果比较。
fn from_scratch(scan: impl FnOnce(&Path) -> Result<SourceScan, SourceScanError>) -> SourceScan {
    let cache = temp_root("reference-cache");
    let result = scan(&cache).unwrap();
    fs::remove_dir_all(cache).ok();
    result
}

/// 逐日用量 `(日期, [输入, 输出, 缓存读, 缓存写])`: 与手算的期望值比较, 不依赖另一次扫描。
pub(super) fn day_totals(scan: &SourceScan) -> Vec<(&str, [u64; 4])> {
    let days = scan.contribution.by_day.iter();
    days.map(|(day, bucket)| {
        let TokenBucket {
            input,
            output,
            cache_read,
            cache_creation,
            ..
        } = bucket;
        (
            day.as_str(),
            [*input, *output, *cache_read, *cache_creation],
        )
    })
    .collect()
}

pub(super) fn fresh_claude(root: &Path, window: &CollectionWindow) -> SourceScan {
    from_scratch(|cache| scan_claude_cached(root, window, cache, &CancellationToken::new()))
}

fn fresh_kimi_tree(root: &Path, window: &CollectionWindow) -> SourceScan {
    from_scratch(|cache| scan_kimi_tree_cached(root, window, cache, &CancellationToken::new()))
}

fn fresh_opencode(root: &Path, window: &CollectionWindow) -> SourceScan {
    from_scratch(|cache| scan_opencode_cached(root, window, cache, &CancellationToken::new()))
}

fn fresh_zcode(root: &Path, window: &CollectionWindow) -> SourceScan {
    from_scratch(|cache| scan_zcode_cached(root, window, cache, &CancellationToken::new()))
}

#[test]
fn cancellation_returns_typed_runtime_error_before_first_directory() {
    let root = temp_root("cancel-before-directory");
    let sessions = root.join("nested");
    fs::create_dir_all(&sessions).unwrap();
    fs::write(
        sessions.join("session.jsonl"),
        "{\"type\":\"usage.record\",\"time\":1785211200000,\"usage\":{\"inputOther\":1}}\n"
            .repeat(4_096),
    )
    .unwrap();
    let cancellation = CancellationToken::new();
    cancellation.cancel();

    let cache_root = root.join("cache");
    let result = scan_kimi_tree_cached(&root, &window(), &cache_root, &cancellation);

    assert!(matches!(
        result,
        Err(super::SourceScanError::Runtime(RuntimeError::Cancelled))
    ));
    assert!(ScanStore::rows_for_tests(&cache_root).is_empty());
    fs::remove_dir_all(root).ok();
}

#[test]
fn cancellation_discards_mid_file_partial_result() {
    let root = temp_root("cancel-mid-file");
    let session = root.join("session.jsonl");
    fs::write(
        &session,
        "{\"type\":\"usage.record\",\"time\":1785211200000,\"usage\":{\"inputOther\":1}}\n"
            .repeat(4_096),
    )
    .unwrap();
    let cancellation = CancellationToken::new();
    let mut probes = 0;

    let result = scan_jsonl_file_from_offset_with_truncated(
        &session,
        0,
        &cancellation,
        &mut ScanStats::default(),
        &[],
        &mut |_, line, stats| {
            let _ = super::parse_json_line(line, stats);
            probes += 1;
            cancellation.cancel();
        },
        &mut |_| {},
    );

    assert_eq!(
        probes, 1,
        "cancellation probe should run after the first parsed line"
    );
    assert!(matches!(
        result,
        Err(super::SourceScanError::Runtime(RuntimeError::Cancelled))
    ));
    fs::remove_dir_all(root).ok();
}

#[test]
fn grok_later_root_io_error_preserves_earlier_root_contribution() {
    let root = temp_root("grok-per-root-io");
    let valid = root.join("valid/project/session");
    fs::create_dir_all(&valid).unwrap();
    fs::write(
        valid.join("conversation.jsonl"),
        "{\"type\":\"assistant\",\"content\":\"abcdefgh\"}\n",
    )
    .unwrap();
    let unreadable = root.join("not-a-directory");
    fs::write(&unreadable, "fixture").unwrap();

    let grok_window = CollectionWindow::from_context(
        // 不固定 now: 该用例依赖文件 mtime (真实当前时间) 作为记录时间,
        // 固定过去时间会让记录落到窗口之外而恒失败 (时间炸弹).
        &serde_json::from_value(json!({
            "timezone": "Asia/Shanghai",
            "days": 14
        }))
        .unwrap(),
    )
    .unwrap();
    let roots = [valid, unreadable];
    let cache_root = root.join("cache");
    for round in ["cold", "warm"] {
        let scan =
            scan_grok_cached(&roots, &grok_window, &cache_root, &CancellationToken::new()).unwrap();
        assert!(scan.found, "earlier readable root must remain published");
        assert_eq!(scan.stats.io_errors, 1, "later root error must be counted");
        assert_eq!(
            scan.contribution
                .by_day
                .get(&grok_window.today)
                .map(|bucket| bucket.total),
            Some(2),
            "{round}"
        );
    }
    fs::remove_dir_all(root).ok();
}

#[test]
fn cached_additive_jsonl_sources_match_cold_and_warm_results() {
    let root = temp_root("jsonl-additive-cache");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64;

    let kimi_root = root.join("kimi");
    fs::create_dir_all(&kimi_root).unwrap();
    fs::write(
        kimi_root.join("session.jsonl"),
        [
            json!({
                "type": "usage.record",
                "time": base,
                "model": "kimi-k2",
                "usage": {"inputOther": 10, "output": 2}
            })
            .to_string(),
            json!({"type": "assistant", "text": "ignored"}).to_string(),
            json!({
                "type": "usage.record",
                "time": base + 3_600_000,
                "model": "kimi-k2",
                "usage": {"inputOther": 3, "inputCacheRead": 4, "output": 1}
            })
            .to_string(),
        ]
        .join("\n"),
    )
    .unwrap();
    let cold_kimi = scan_kimi_tree_cached(
        &kimi_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let warm_kimi = scan_kimi_tree_cached(
        &kimi_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(day_totals(&cold_kimi), [("2026-07-28", [13, 3, 4, 0])]);
    assert_eq!(warm_kimi.contribution, cold_kimi.contribution);
    assert!(warm_kimi.stats.cache_hits > 0);
    assert_eq!(warm_kimi.stats.json_lines_parsed, 0);

    let pi_root = root.join("pi");
    fs::create_dir_all(&pi_root).unwrap();
    fs::write(
        pi_root.join("session.jsonl"),
        [
            json!({
                "type": "message",
                "message": {
                    "role": "assistant",
                    "timestamp": base,
                    "model": "pi-model",
                    "usage": {"input": 7, "output": 5, "reasoning": 2, "cacheRead": 1}
                }
            })
            .to_string(),
            json!({"type": "session", "id": "ignored"}).to_string(),
        ]
        .join("\n"),
    )
    .unwrap();
    let cold_pi =
        scan_pi_cached(&pi_root, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let warm_pi =
        scan_pi_cached(&pi_root, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert_eq!(day_totals(&cold_pi), [("2026-07-28", [7, 7, 1, 0])]);
    assert_eq!(warm_pi.contribution, cold_pi.contribution);
    assert!(warm_pi.stats.cache_hits > 0);
    assert_eq!(warm_pi.stats.json_lines_parsed, 0);

    let grok_root = root.join("grok/project/session");
    fs::create_dir_all(&grok_root).unwrap();
    fs::write(
        grok_root.join("conversation.jsonl"),
        [
            json!({"type": "user", "content": "abcdefgh"}).to_string(),
            json!({"type": "assistant", "content": [{"text": "abcdefghijkl"}]}).to_string(),
            json!({"type": "system", "content": "ignored"}).to_string(),
        ]
        .join("\n")
            + "\n",
    )
    .unwrap();
    let grok_window = CollectionWindow::from_context(
        // 不固定 now: 该用例依赖文件 mtime (真实当前时间) 作为记录时间,
        // 固定过去时间会让记录落到窗口之外而恒失败 (时间炸弹).
        &serde_json::from_value(json!({
            "timezone": "Asia/Shanghai",
            "days": 14
        }))
        .unwrap(),
    )
    .unwrap();
    let cold_grok = scan_grok_cached(
        std::slice::from_ref(&grok_root),
        &grok_window,
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let warm_grok = scan_grok_cached(
        std::slice::from_ref(&grok_root),
        &grok_window,
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let grok_today = grok_window.today.as_str();
    assert_eq!(day_totals(&cold_grok), [(grok_today, [2, 3, 0, 0])]);
    assert_eq!(warm_grok.contribution, cold_grok.contribution);
    assert!(warm_grok.stats.cache_hits > 0);
    assert_eq!(warm_grok.stats.json_lines_parsed, 0);
    let mut grok_file = fs::OpenOptions::new()
        .append(true)
        .open(grok_root.join("conversation.jsonl"))
        .unwrap();
    std::io::Write::write_all(
        &mut grok_file,
        json!({"type": "assistant", "content": "abcdefghijklmnop"})
            .to_string()
            .as_bytes(),
    )
    .unwrap();
    drop(grok_file);
    let appended_grok = scan_grok_cached(
        &[root.join("grok/project/session")],
        &grok_window,
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let expected_appended_grok = from_scratch(|cache| {
        let roots = std::slice::from_ref(&grok_root);
        scan_grok_cached(roots, &grok_window, cache, &CancellationToken::new())
    });
    assert_eq!(
        day_totals(&expected_appended_grok),
        [(grok_today, [2, 7, 0, 0])]
    );
    assert_eq!(
        appended_grok.contribution,
        expected_appended_grok.contribution
    );
    assert!(appended_grok.stats.cache_appends > 0);

    fs::remove_dir_all(root).ok();
}

#[test]
fn cached_claude_and_codebuddy_preserve_cross_file_deduplication() {
    let root = temp_root("jsonl-dedupe-cache");
    let cache_root = root.join("cache");
    let base = "2026-07-28T04:00:00Z";

    let claude_root = root.join("claude");
    let claude_a = claude_root.join("project-a");
    let claude_b = claude_root.join("project-b");
    fs::create_dir_all(&claude_a).unwrap();
    fs::create_dir_all(&claude_b).unwrap();
    let claude_line = |id: &str, input: u64, output: u64| {
        json!({
            "type": "assistant",
            "timestamp": base,
            "message": {
                "id": id,
                "model": "claude-sonnet",
                "usage": {
                    "input_tokens": input,
                    "output_tokens": output,
                    "cache_read_input_tokens": 4
                }
            }
        })
        .to_string()
    };
    fs::write(
        claude_a.join("one.jsonl"),
        [
            claude_line("message-1", 10, 2),
            claude_line("direct-a", 3, 1),
        ]
        .join("\n")
            + "\n",
    )
    .unwrap();
    fs::write(claude_b.join("two.jsonl"), claude_line("message-1", 20, 5)).unwrap();
    let cold_claude = scan_claude_cached(
        &claude_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let warm_claude = scan_claude_cached(
        &claude_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(day_totals(&cold_claude), [("2026-07-28", [23, 6, 8, 0])]);
    assert_eq!(warm_claude.contribution, cold_claude.contribution);
    assert!(warm_claude.stats.cache_hits >= 2);
    assert_eq!(warm_claude.stats.json_lines_parsed, 0);
    let mut claude_file = fs::OpenOptions::new()
        .append(true)
        .open(claude_a.join("one.jsonl"))
        .unwrap();
    std::io::Write::write_all(&mut claude_file, claude_line("message-1", 30, 6).as_bytes())
        .unwrap();
    drop(claude_file);
    let appended_claude = scan_claude_cached(
        &claude_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let expected_appended_claude = fresh_claude(&claude_root, &window());
    assert_eq!(
        day_totals(&expected_appended_claude),
        [("2026-07-28", [33, 7, 8, 0])]
    );
    assert_eq!(
        appended_claude.contribution,
        expected_appended_claude.contribution
    );
    assert!(appended_claude.stats.cache_appends > 0);

    let codebuddy_root = root.join("codebuddy");
    let codebuddy_project_a = codebuddy_root.join("project-a");
    let codebuddy_project_b = codebuddy_root.join("project-b");
    fs::create_dir_all(&codebuddy_project_a).unwrap();
    fs::create_dir_all(&codebuddy_project_b).unwrap();
    let codebuddy_line = |session: &str, id: &str, input: u64, output: u64| {
        json!({
            "type": "message",
            "role": "assistant",
            "sessionId": session,
            "timestamp": 1_785_211_200_000_i64,
            "message": {"usage": {
                "input_tokens": input,
                "output_tokens": output,
                "cache_read_input_tokens": 0
            }},
            "providerData": {"model": "codebuddy-model", "messageId": id}
        })
        .to_string()
    };
    fs::write(
        codebuddy_project_a.join("first.jsonl"),
        codebuddy_line("same-session", "same-message", 10, 2),
    )
    .unwrap();
    fs::write(
        codebuddy_project_a.join("second.jsonl"),
        codebuddy_line("same-session", "same-message", 20, 5),
    )
    .unwrap();
    fs::write(
        codebuddy_project_b.join("third.jsonl"),
        codebuddy_line("same-session", "same-message", 7, 1),
    )
    .unwrap();
    let expected_codebuddy = scan_codebuddy(&codebuddy_root, &window());
    let cold_codebuddy = scan_codebuddy_cached(
        &codebuddy_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let warm_codebuddy = scan_codebuddy_cached(
        &codebuddy_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let mut cold_no_units = cold_codebuddy.contribution.clone();
    cold_no_units.units.clear();
    let mut warm_no_units = warm_codebuddy.contribution.clone();
    warm_no_units.units.clear();
    assert_eq!(cold_no_units, expected_codebuddy.contribution);
    assert_eq!(warm_no_units, expected_codebuddy.contribution);
    assert_eq!(cold_codebuddy.contribution, warm_codebuddy.contribution);
    assert!(warm_codebuddy.stats.cache_hits >= 3);
    assert_eq!(warm_codebuddy.stats.json_lines_parsed, 0);

    let mut cache_text = String::new();
    for entry in fs::read_dir(&cache_root).unwrap() {
        let path = entry.unwrap().path();
        if path.is_file() {
            cache_text.push_str(&String::from_utf8_lossy(&fs::read(path).unwrap()));
        }
    }
    assert!(
        !cache_text.contains("message-1") && !cache_text.contains("same-message"),
        "cache must store only hashed deduplication keys"
    );
    assert!(!cache_text.contains("refresh_token"));
    assert!(!cache_text.contains("/Users/"));

    fs::remove_dir_all(root).ok();
}

#[test]
fn cached_jsonl_handles_append_rewrite_delete_and_corruption() {
    let root = temp_root("jsonl-state-transitions");
    let source_root = root.join("kimi");
    let cache_root = root.join("cache");
    fs::create_dir_all(&source_root).unwrap();
    let path = source_root.join("session.jsonl");
    let base = 1_785_211_200_000_i64;
    let line = |input: u64| {
        json!({
            "type": "usage.record",
            "time": base,
            "model": "kimi-k2",
            "usage": {"inputOther": input, "output": 1}
        })
        .to_string()
    };
    fs::write(&path, format!("{}\n", line(3))).unwrap();

    let cold = scan_kimi_tree_cached(
        &source_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(cold.stats.cache_rebuilds, 1);

    let mut file = fs::OpenOptions::new().append(true).open(&path).unwrap();
    std::io::Write::write_all(&mut file, format!("{}\n", line(4)).as_bytes()).unwrap();
    drop(file);
    let appended = scan_kimi_tree_cached(
        &source_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let expected_appended = fresh_kimi_tree(&source_root, &window());
    assert_eq!(
        day_totals(&expected_appended),
        [("2026-07-28", [7, 2, 0, 0])]
    );
    assert_eq!(appended.contribution, expected_appended.contribution);
    assert_eq!(appended.stats.cache_appends, 1);
    assert_eq!(appended.stats.lines_seen, 1);

    fs::write(&path, line(9)).unwrap();
    let rewritten = scan_kimi_tree_cached(
        &source_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let expected_rewritten = fresh_kimi_tree(&source_root, &window());
    assert_eq!(
        day_totals(&expected_rewritten),
        [("2026-07-28", [9, 1, 0, 0])]
    );
    assert_eq!(rewritten.contribution, expected_rewritten.contribution);
    assert!(rewritten.stats.cache_invalidations > 0);
    assert_eq!(rewritten.stats.cache_rebuilds, 1);

    let damaged =
        ScanStore::execute_for_tests(&cache_root, "UPDATE file SET payload = ?1", b"not-compact");
    assert_eq!(damaged, 1, "source cache entry should exist");
    let repaired = scan_kimi_tree_cached(
        &source_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(repaired.contribution, expected_rewritten.contribution);
    assert_eq!(repaired.stats.cache_corruptions, 1);
    assert_eq!(repaired.stats.cache_rebuilds, 1);

    fs::remove_file(&path).unwrap();
    let deleted = scan_kimi_tree_cached(
        &source_root,
        &window(),
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    assert!(!deleted.found);
    assert!(deleted.contribution.by_day.is_empty());
    assert_eq!(deleted.stats.cache_deletions, 1);
    fs::remove_dir_all(root).ok();
}

#[test]
fn opencode_sqlite_cache_reuses_unchanged_and_reads_append() {
    use rusqlite::Connection;

    let root = temp_root("opencode-cache");
    let db_path = root.join("opencode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64;
    let message = |created: i64, input: u64| {
        json!({
            "role": "assistant",
            "time": { "created": created },
            "tokens": { "input": input, "output": 2 },
            "modelID": "qwen3-coder",
        })
        .to_string()
    };

    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute("CREATE TABLE message (data text not null)", [])
        .unwrap();
    connection
        .execute(
            "INSERT INTO message (data) VALUES (?1)",
            [&message(base - 3_600_000, 7)],
        )
        .unwrap();
    drop(connection);

    let cold =
        scan_opencode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let warm =
        scan_opencode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert!(cold.found);
    assert_eq!(
        warm.stats.cache_hits, 1,
        "unchanged database should hit cache"
    );
    assert_eq!(
        warm.stats.sqlite_rows_read, 0,
        "warm scan must not read rows"
    );
    assert_eq!(warm.contribution, cold.contribution);

    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute(
            "INSERT INTO message (data) VALUES (?1)",
            [&message(base - 1_800_000, 11)],
        )
        .unwrap();
    drop(connection);

    let appended =
        scan_opencode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let expected = fresh_opencode(&db_path, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [18, 4, 0, 0])]);
    assert_eq!(appended.contribution, expected.contribution);
    assert!(
        appended.stats.cache_appends > 0,
        "append-only database change should use cursor cache"
    );
    assert!(appended.stats.sqlite_rows_read <= 1);

    let replacement = root.join("opencode-replacement.db");
    let connection = Connection::open(&replacement).unwrap();
    connection
        .execute("CREATE TABLE message (data text not null)", [])
        .unwrap();
    connection
        .execute(
            "INSERT INTO message (data) VALUES (?1)",
            [&message(base - 900_000, 19)],
        )
        .unwrap();
    drop(connection);
    fs::rename(&replacement, &db_path).unwrap();

    let rewritten =
        scan_opencode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let expected = fresh_opencode(&db_path, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [19, 2, 0, 0])]);
    assert_eq!(rewritten.contribution, expected.contribution);
    assert!(
        rewritten.stats.cache_rebuilds > 0,
        "database replacement must fall back to a full rebuild"
    );
    fs::remove_dir_all(root).ok();
}

/// C040 回归: 跨窗口身份错位的缓存条目必须回退全量重建, 严禁以空 base 增量合并
/// (该路径曾把整个历史清空而游标照常前推, 今日用量只剩最后一轮 delta)。
#[test]
fn zcode_sqlite_cache_window_mismatch_rebuilds_instead_of_empty_append() {
    use rusqlite::Connection;

    let root = temp_root("zcode-cache-window-mismatch");
    let db_path = root.join("zcode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64; // 2026-07-28T12:00+08, 与 window() 锚点一致
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id text primary key, directory text, task_type text);
                 CREATE TABLE model_usage (
                    started_at integer not null, model_id text,
                    input_tokens integer, output_tokens integer, reasoning_tokens integer,
                    cache_creation_input_tokens integer, cache_read_input_tokens integer,
                    session_id text
                 );",
        )
        .unwrap();
    let insert = |connection: &Connection, timestamp: i64, input: i64| {
        connection
            .execute(
                "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens) \
                     VALUES (?1, 'glm', ?2, 3)",
                rusqlite::params![timestamp, input],
            )
            .unwrap();
    };
    // 一单在 3 天窗口之外 (30 天窗口之内), 一单在 3 天窗口之内。
    insert(&connection, base - 3 * 86_400_000, 5);
    insert(&connection, base - 1_800_000, 7);
    drop(connection);

    // 长窗口 (30 天) 先扫: 写下 window_days=30 的条目, cursor 越过全部行。
    let long_context: Map<String, Value> = serde_json::from_value(json!({
        "now": "2026-07-28T12:00:00+08:00",
        "timezone": "Asia/Shanghai",
        "days": 30
    }))
    .unwrap();
    let long_window = CollectionWindow::from_context(&long_context).unwrap();
    let seeded = scan_zcode_cached(
        &db_path,
        &long_window,
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    assert!(seeded.found);

    // DB 增长 (签名变化) 后换 3 天窗口扫描 (身份错位):
    // 旧行为 = to_domain 越界 → 空 base + 仅增量 → 窗口内旧行丢失;
    // 新行为 = 身份不匹配回退全量重建, 结果与同窗口冷扫逐字段一致。
    let connection = Connection::open(&db_path).unwrap();
    insert(&connection, base - 900_000, 11);
    drop(connection);

    let mismatched =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let expected = fresh_zcode(&db_path, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [18, 6, 0, 0])]);
    assert_eq!(
        mismatched.contribution, expected.contribution,
        "窗口身份错位必须回退全量重建, 不得以空 base 增量合并"
    );
    assert_eq!(
        mismatched.stats.cache_appends, 0,
        "身份错位时不得走增量追加路径"
    );

    // 反方向同样回退重建: 短窗口 (3 天) 条目的天索引在长窗口 (30 天) day_list 下
    // 恰好全部在界内, 跨窗口合并会"成功"解码但把数据平移到错误的日期 (scramble)。
    let connection = Connection::open(&db_path).unwrap();
    insert(&connection, base - 600_000, 13);
    drop(connection);

    let reverse = scan_zcode_cached(
        &db_path,
        &long_window,
        &cache_root,
        &CancellationToken::new(),
    )
    .unwrap();
    let expected_long = fresh_zcode(&db_path, &long_window);
    assert_eq!(
        day_totals(&expected_long),
        [("2026-07-25", [5, 3, 0, 0]), ("2026-07-28", [31, 9, 0, 0])]
    );
    assert_eq!(
        reverse.contribution, expected_long.contribution,
        "反方向窗口错位同样必须回退全量重建, 不得按错误日期合并"
    );
    assert_eq!(
        reverse.stats.cache_appends, 0,
        "反方向身份错位同样不得走增量追加"
    );
    fs::remove_dir_all(root).ok();
}

/// C072: 聚合版本失配的旧格式条目必须回退全量重建, 不得以缺明细的
/// v2 base 增量追加 —— 否则 C070 新增的逐日/逐小时模型明细会在升级
/// 后永久缺失 (月明细为 v2 既有字段而幸存, 形成月/日视图口径分裂)。
#[test]
fn zcode_sqlite_cache_aggregation_version_mismatch_rebuilds_detail() {
    use rusqlite::Connection;

    let root = temp_root("zcode-cache-aggregation-version");
    let db_path = root.join("zcode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64; // 2026-07-28T12:00+08, 与 window() 锚点一致
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id text primary key, directory text, task_type text);
                 CREATE TABLE model_usage (
                    started_at integer not null, model_id text,
                    input_tokens integer, output_tokens integer, reasoning_tokens integer,
                    cache_creation_input_tokens integer, cache_read_input_tokens integer,
                    session_id text
                 );",
        )
        .unwrap();
    let insert = |connection: &Connection, timestamp: i64, input: i64| {
        connection
            .execute(
                "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens) \
                     VALUES (?1, 'glm', ?2, 3)",
                rusqlite::params![timestamp, input],
            )
            .unwrap();
    };
    // 一单在前天 (窗口内非今日, 进 models_by_day 明细), 一单在今日。
    insert(&connection, base - 2 * 86_400_000, 5);
    insert(&connection, base - 1_800_000, 7);
    drop(connection);

    // 冷扫写入当前格式条目 (aggregation_version=3 + 全量日明细)。
    let seeded =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert!(seeded.found);
    assert_eq!(
        seeded.contribution.models_by_day.len(),
        2,
        "冷扫应产出两个日期的逐日模型明细"
    );

    // 把条目改写成 v2 形状: 剥离 aggregation_version 与逐日/逐小时明细
    // (字段均为 serde 可缺省), 复刻升级当晚生产缓存的真实状态。
    let entries: Vec<_> = ScanStore::rows_for_tests(&cache_root)
        .into_iter()
        .filter(|(scope, ..)| scope == "sqlite")
        .collect();
    assert_eq!(entries.len(), 1, "应恰好存在一个 sqlite 缓存条目");
    let legacy: Value = {
        let mut value: Value = serde_json::from_slice(&entries[0].3).unwrap();
        let object = value.as_object_mut().unwrap();
        object.remove("aggregation_version");
        let contribution = object.get_mut("contribution").unwrap();
        let contribution = contribution.as_object_mut().unwrap();
        contribution.remove("day_models");
        contribution.remove("hour_models");
        value
    };
    ScanStore::execute_for_tests(
        &cache_root,
        "UPDATE file SET payload = ?1 WHERE scope = 'sqlite'",
        &serde_json::to_vec(&legacy).unwrap(),
    );

    // DB 追加新行 (签名前进, 旧行为会走增量追加)。
    let connection = Connection::open(&db_path).unwrap();
    insert(&connection, base - 900_000, 11);
    drop(connection);

    let upgraded =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let expected = fresh_zcode(&db_path, &window());
    assert_eq!(
        day_totals(&expected),
        [("2026-07-26", [5, 3, 0, 0]), ("2026-07-28", [18, 6, 0, 0])]
    );
    assert_eq!(
        upgraded.contribution, expected.contribution,
        "聚合版本失配必须回退全量重建, 不得以缺明细的 v2 base 增量合并"
    );
    assert_eq!(
        upgraded.contribution.models_by_day.len(),
        2,
        "重建后前天的逐日模型明细必须恢复"
    );
    assert_eq!(
        upgraded.stats.cache_appends, 0,
        "聚合版本失配时不得走增量追加路径"
    );
    fs::remove_dir_all(root).ok();
}

#[test]
fn zcode_sqlite_cache_reuses_unchanged_and_reads_append() {
    use rusqlite::Connection;

    let root = temp_root("zcode-cache");
    let db_path = root.join("zcode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64;
    let create_schema = |path: &Path| {
        let connection = Connection::open(path).unwrap();
        connection
            .execute_batch(
                "CREATE TABLE session (id text primary key, directory text, task_type text);
                     CREATE TABLE model_usage (
                        started_at integer not null, model_id text,
                        input_tokens integer, output_tokens integer, reasoning_tokens integer,
                        cache_creation_input_tokens integer, cache_read_input_tokens integer,
                        session_id text
                     );",
            )
            .unwrap();
        connection
    };
    let insert = |connection: &Connection, timestamp: i64, input: i64| {
        connection
            .execute(
                "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens) \
                     VALUES (?1, 'glm', ?2, 3)",
                rusqlite::params![timestamp, input],
            )
            .unwrap();
    };

    let connection = create_schema(&db_path);
    insert(&connection, base - 3_600_000, 7);
    drop(connection);

    let cold =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let warm =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert!(cold.found);
    assert_eq!(
        warm.stats.cache_hits, 1,
        "unchanged database should hit cache"
    );
    assert_eq!(
        warm.stats.sqlite_rows_read, 0,
        "warm scan must not read rows"
    );
    assert_eq!(warm.contribution, cold.contribution);

    let connection = Connection::open(&db_path).unwrap();
    insert(&connection, base - 1_800_000, 11);
    drop(connection);

    let appended =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let expected = fresh_zcode(&db_path, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [18, 6, 0, 0])]);
    assert_eq!(appended.contribution, expected.contribution);
    assert!(
        appended.stats.cache_appends > 0,
        "append-only database change should use cursor cache"
    );
    assert!(appended.stats.sqlite_rows_read <= 1);

    let replacement = root.join("zcode-replacement.db");
    let connection = create_schema(&replacement);
    insert(&connection, base - 900_000, 19);
    drop(connection);
    fs::rename(&replacement, &db_path).unwrap();

    let rewritten =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let expected = fresh_zcode(&db_path, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [19, 3, 0, 0])]);
    assert_eq!(rewritten.contribution, expected.contribution);
    assert!(
        rewritten.stats.cache_rebuilds > 0,
        "database replacement must fall back to a full rebuild"
    );
    fs::remove_dir_all(root).ok();
}

#[test]
fn sqlite_cache_reports_incompatible_schema_instead_of_empty_success() {
    use rusqlite::Connection;

    let root = temp_root("sqlite-schema");
    let db_path = root.join("opencode.db");
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute("CREATE TABLE message (payload text not null)", [])
        .unwrap();
    drop(connection);

    let scan = scan_opencode_cached(
        &db_path,
        &window(),
        &root.join("cache"),
        &CancellationToken::new(),
    )
    .unwrap();
    assert!(!scan.found);
    assert!(scan
        .diagnostic
        .as_deref()
        .is_some_and(|message| message.contains("schema")));
    fs::remove_dir_all(root).ok();
}

/// T26: 不再有行数上限 —— 全部 30_010 行都进入聚合 (7/26 与 7/28 均完整).
#[test]
fn zcode_reads_all_rows_without_cap() {
    use rusqlite::Connection;
    let root = temp_root("zcode-cap");
    let db_path = root.join("db.sqlite");
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id text primary key, directory text, task_type text);
                 CREATE TABLE model_usage (
                    started_at integer not null, model_id text,
                    input_tokens integer, output_tokens integer, reasoning_tokens integer,
                    cache_creation_input_tokens integer, cache_read_input_tokens integer,
                    session_id text
                 );",
        )
        .unwrap();
    // 窗口: 2026-07-26 00:00+08 = base - 216_000_000ms; base = 7/28 12:00+08.
    let base = 1_785_211_200_000_i64;
    let old_ts = base - 215_700_000; // 7/26 00:05+08
    let new_ts = base - 3_600_000; // 7/28 11:00+08
    connection.execute("BEGIN", []).unwrap();
    for i in 0..10 {
        connection
            .execute(
                "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens) \
                     VALUES (?1, 'glm', 1000, 0)",
                [old_ts + i],
            )
            .unwrap();
    }
    for i in 0..30_000 {
        connection
            .execute(
                "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens) \
                     VALUES (?1, 'glm', 10, 0)",
                [new_ts + i],
            )
            .unwrap();
    }
    connection.execute("COMMIT", []).unwrap();
    drop(connection);

    let cache_root = root.join("cache");
    let token = CancellationToken::new();
    let scan = scan_zcode_cached(&db_path, &window(), &cache_root, &token).unwrap();
    let warm = scan_zcode_cached(&db_path, &window(), &cache_root, &token).unwrap();
    assert_eq!(warm.contribution, scan.contribution);
    assert_eq!((warm.stats.cache_hits, warm.stats.sqlite_rows_read), (1, 0));
    assert!(scan.diagnostic.is_none(), "扫描不应报错");
    assert!(scan.found, "应识别到数据");
    assert_eq!(
        scan.stats.sqlite_rows_read, 30_010,
        "T26: 应读取全部行, 不得截断"
    );
    let by_day = &scan.contribution.by_day;
    assert_eq!(
        by_day
            .get("2026-07-26")
            .map(|bucket| bucket.total)
            .unwrap_or(0),
        10 * 1_000,
        "最早的 10 行也必须计入 7/26"
    );
    assert_eq!(
        by_day
            .get("2026-07-28")
            .map(|bucket| bucket.total)
            .unwrap_or(0),
        30_000 * 10,
        "全部 30_000 行应完整计入 7/28"
    );
    fs::remove_dir_all(&root).ok();
}

/// T26: OpenCode 同样不设行数上限 —— 30_010 行全部进入聚合.
#[test]
fn opencode_reads_all_messages_without_cap() {
    use rusqlite::Connection;
    let root = temp_root("opencode-cap");
    let db_path = root.join("opencode.db");
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute("CREATE TABLE message (data text not null)", [])
        .unwrap();
    let base = 1_785_211_200_000_i64; // 7/28 12:00+08
    let old_ts = base - 215_700_000; // 7/26 00:05+08
    let new_ts = base - 3_600_000; // 7/28 11:00+08
    let message = |created: i64, input: u64| {
        json!({
            "role": "assistant",
            "time": { "created": created },
            "tokens": { "input": input, "output": 0 },
            "modelID": "qwen3-coder",
        })
        .to_string()
    };
    connection.execute("BEGIN", []).unwrap();
    for i in 0..10 {
        connection
            .execute(
                "INSERT INTO message (data) VALUES (?1)",
                [&message(old_ts + i, 1000)],
            )
            .unwrap();
    }
    for i in 0..30_000 {
        connection
            .execute(
                "INSERT INTO message (data) VALUES (?1)",
                [&message(new_ts + i, 7)],
            )
            .unwrap();
    }
    connection.execute("COMMIT", []).unwrap();
    drop(connection);

    let cache_root = root.join("cache");
    let token = CancellationToken::new();
    let scan = scan_opencode_cached(&db_path, &window(), &cache_root, &token).unwrap();
    let warm = scan_opencode_cached(&db_path, &window(), &cache_root, &token).unwrap();
    assert_eq!(warm.contribution, scan.contribution);
    assert_eq!((warm.stats.cache_hits, warm.stats.sqlite_rows_read), (1, 0));
    assert!(scan.diagnostic.is_none(), "扫描不应报错");
    assert_eq!(
        scan.stats.sqlite_rows_read, 30_010,
        "T26: 应读取全部消息, 不得截断"
    );
    let by_day = &scan.contribution.by_day;
    assert_eq!(
        by_day
            .get("2026-07-26")
            .map(|bucket| bucket.total)
            .unwrap_or(0),
        10 * 1_000,
        "最早的 10 行也必须计入 7/26"
    );
    assert_eq!(
        by_day
            .get("2026-07-28")
            .map(|bucket| bucket.total)
            .unwrap_or(0),
        30_000 * 7,
        "最新 30_000 行应完整计入 7/28"
    );
    fs::remove_dir_all(&root).ok();
}

fn window_at(now: &str, days: u32) -> CollectionWindow {
    let context: Map<String, Value> = serde_json::from_value(json!({
        "now": now,
        "timezone": "Asia/Shanghai",
        "days": days
    }))
    .unwrap();
    CollectionWindow::from_context(&context).unwrap()
}

/// C116: JSONL 缓存条目与窗口无关 —— 跨日 (today 变化) 与改窗口长度都直接命中缓存,
/// 不再整树重新解析; 聚合结果与从头扫描逐字段一致。
#[test]
fn jsonl_caches_survive_day_rollover_and_window_length_changes() {
    let root = temp_root("c116-rollover");
    let cache_root = root.join("cache");
    let claude_root = root.join("claude").join("-Users-demo-project");
    let kimi_cli_root = root.join("kimi-cli").join("session");
    fs::create_dir_all(&claude_root).unwrap();
    fs::create_dir_all(&kimi_cli_root).unwrap();
    let day_27 = 1_785_124_800_000_i64; // 2026-07-27 12:00+08
    let day_28 = 1_785_211_200_000_i64; // 2026-07-28 12:00+08
    let claude_line = |id: &str, at: &str, input: u64| {
        json!({"type": "assistant", "timestamp": at, "message": {"id": id, "model": "claude-opus-5-5",
            "usage": {"input_tokens": input, "output_tokens": 2, "cache_read_input_tokens": 5}}})
        .to_string()
    };
    fs::write(
        claude_root.join("session.jsonl"),
        format!(
            "{}\n{}\n",
            claude_line("m1", "2026-07-27T04:00:00Z", 10),
            claude_line("m2", "2026-07-28T04:00:00Z", 20)
        ),
    )
    .unwrap();
    let kimi_line = |at: i64, input: u64| {
        json!({"type": "usage.record", "time": at, "model": "kimi-k2", "usage": {"inputOther": input, "output": 1}})
            .to_string()
    };
    fs::write(
        kimi_cli_root.join("wire.jsonl"),
        format!("{}\n{}\n", kimi_line(day_27, 3), kimi_line(day_28, 4)),
    )
    .unwrap();
    let claude_dir = root.join("claude");
    let kimi_dir = root.join("kimi-cli");
    let token = CancellationToken::new();

    let windows = [
        ("2026-07-28T12:00:00+08:00", 3, true),
        ("2026-07-29T09:00:00+08:00", 3, false),
        ("2026-07-29T09:00:00+08:00", 182, false),
        ("2026-07-30T09:00:00+08:00", 14, false),
    ];
    for (now, days, cold) in windows {
        let window = window_at(now, days);
        let claude = scan_claude_cached(&claude_dir, &window, &cache_root, &token).unwrap();
        let kimi = super::scan_kimi_cli_cached(&kimi_dir, &window, &cache_root, &token).unwrap();
        let expected_claude = fresh_claude(&claude_dir, &window);
        let expected_kimi = fresh_kimi_tree(&kimi_dir, &window);
        assert_eq!(
            day_totals(&expected_claude),
            [("2026-07-27", [10, 2, 5, 0]), ("2026-07-28", [20, 2, 5, 0])]
        );
        assert_eq!(
            day_totals(&expected_kimi),
            [("2026-07-27", [3, 1, 0, 0]), ("2026-07-28", [4, 1, 0, 0])]
        );
        for scan in [&expected_claude, &expected_kimi] {
            let today = scan.contribution.models_today.len();
            assert_eq!(today, usize::from(cold), "只有 7/28 当天有今日模型");
        }
        assert_eq!(
            claude.contribution, expected_claude.contribution,
            "{now}/{days}"
        );
        assert_eq!(
            kimi.contribution, expected_kimi.contribution,
            "{now}/{days}"
        );
        for (label, stats) in [("claude", &claude.stats), ("kimi-cli", &kimi.stats)] {
            if cold {
                assert_eq!(stats.cache_rebuilds, 1, "{label} 首次冷扫");
            } else {
                assert_eq!(
                    (
                        stats.cache_hits,
                        stats.cache_rebuilds,
                        stats.cache_invalidations
                    ),
                    (1, 0, 0),
                    "{label} 在 {now} / {days} 天窗口必须直接命中缓存"
                );
                assert_eq!(stats.json_lines_parsed, 0, "{label} 命中缓存不得重新解析");
            }
        }
    }
    fs::remove_dir_all(root).ok();
}

/// C175: 缓存写盘不 fsync 之后, 重建出的存储仍须是 0600 且不残留临时文件或 WAL。
pub(super) fn assert_cache_files_private_without_temporaries(cache_root: &Path) {
    for entry in fs::read_dir(cache_root).unwrap() {
        let path = entry.unwrap().path();
        let name = path.file_name().unwrap().to_string_lossy().into_owned();
        assert!(
            !name.contains(".tmp-") && !name.ends_with("-wal") && !name.ends_with("-shm"),
            "临时文件残留: {name}"
        );
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(&path).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600, "缓存文件权限应为 0600: {name}");
        }
    }
}

/// C175 回归: 条目为空或被截断时必须判为 Corrupt 并重建该条目, 结果与无缓存解析一致;
/// 下一轮恢复命中。整个存储文件损坏 (截断 / 非数据库) 时删除重建, 同样不影响结果。
#[test]
fn jsonl_cache_entries_left_empty_or_truncated_are_rebuilt() {
    let root = temp_root("jsonl-power-loss");
    let source_root = root.join("kimi");
    let cache_root = root.join("cache");
    fs::create_dir_all(&source_root).unwrap();
    let base = 1_785_211_200_000_i64;
    for (name, input) in [("a.jsonl", 3_u64), ("b.jsonl", 5)] {
        let line = json!({
            "type": "usage.record",
            "time": base,
            "model": "kimi-k2",
            "usage": {"inputOther": input, "output": 1}
        });
        fs::write(source_root.join(name), format!("{line}\n")).unwrap();
    }
    let expected = fresh_kimi_tree(&source_root, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [8, 2, 0, 0])]);
    let scan = || {
        scan_kimi_tree_cached(
            &source_root,
            &window(),
            &cache_root,
            &CancellationToken::new(),
        )
        .unwrap()
    };
    let cold = scan();
    assert_eq!(cold.contribution, expected.contribution);
    assert_eq!(cold.stats.cache_rebuilds, 2);

    let entries = ScanStore::rows_for_tests(&cache_root);
    assert_eq!(entries.len(), 2);
    for (row, payload) in [
        (&entries[0], &[][..]),
        (&entries[1], &entries[1].3[..entries[1].3.len() / 2]),
    ] {
        let sql = format!("UPDATE file SET payload = ?1 WHERE key = '{}'", row.1);
        assert_eq!(ScanStore::execute_for_tests(&cache_root, &sql, payload), 1);
    }

    let repaired = scan();
    assert_eq!(repaired.contribution, expected.contribution);
    assert_eq!(repaired.stats.cache_corruptions, 2);
    assert_eq!(repaired.stats.cache_rebuilds, 2);
    assert_eq!(repaired.stats.cache_hits, 0);

    let warm = scan();
    assert_eq!(warm.contribution, expected.contribution);
    assert_eq!(warm.stats.cache_hits, 2, "重建后的条目下一轮应命中");
    assert_eq!(warm.stats.cache_corruptions, 0);

    // 整个存储损坏: 计一次损坏并全部重建, 下一轮恢复命中。
    let store = ScanStore::path_for_tests(&cache_root);
    let intact = fs::read(&store).unwrap();
    for damaged in [&b"not a database at all"[..], &intact[..intact.len() / 2]] {
        fs::write(&store, damaged).unwrap();
        let mut rebuilds = 0;
        let mut corruptions = 0;
        for _ in 0..2 {
            let scan = scan();
            assert_eq!(scan.contribution, expected.contribution);
            rebuilds += scan.stats.cache_rebuilds;
            corruptions += scan.stats.cache_corruptions;
        }
        assert!(rebuilds >= 2, "存储损坏后须重新解析");
        assert!(corruptions >= 1, "存储损坏须计数");
        assert_eq!(scan().stats.cache_hits, 2, "重建后的存储应命中");
    }

    // 删除源文件后回收对应条目。
    fs::remove_file(source_root.join("a.jsonl")).unwrap();
    let deleted = scan();
    assert_eq!(deleted.stats.cache_deletions, 1);
    let expected = fresh_kimi_tree(&source_root, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [5, 1, 0, 0])]);
    assert_eq!(deleted.contribution, expected.contribution);
    assert_cache_files_private_without_temporaries(&cache_root);
    fs::remove_dir_all(root).ok();
}

/// C260 回归: 源树没有变化的第二轮扫描不得写存储。
#[test]
fn unchanged_scan_does_not_write_the_store() {
    let root = temp_root("jsonl-store-clean");
    let source_root = root.join("kimi");
    let cache_root = root.join("cache");
    fs::create_dir_all(&source_root).unwrap();
    let line = json!({
        "type": "usage.record",
        "time": 1_785_211_200_000_i64,
        "model": "kimi-k2",
        "usage": {"inputOther": 3, "output": 1}
    });
    fs::write(source_root.join("a.jsonl"), format!("{line}\n")).unwrap();
    let scan = |requests| {
        scan_kimi_tree_cached(
            &source_root,
            &window(),
            ScanCache {
                root: &cache_root,
                requests,
                pricing: crate::scan_store::default_pricing(),
            },
            &CancellationToken::new(),
        )
        .unwrap()
    };
    let revision = scan(RequestDemand::All).requests.revision.unwrap();
    let store = ScanStore::path_for_tests(&cache_root);
    let pinned = UNIX_EPOCH + Duration::from_secs(1_000_000);
    let pin = || {
        let file = fs::OpenOptions::new().write(true).open(&store).unwrap();
        file.set_modified(pinned).unwrap();
    };
    let modified = || fs::metadata(&store).unwrap().modified().unwrap();
    for demand in [RequestDemand::Since(&revision), RequestDemand::Skip] {
        pin();
        assert_eq!(scan(demand).stats.cache_hits, 1);
        assert_eq!(modified(), pinned, "没有变化时不得写存储");
    }

    fs::write(source_root.join("b.jsonl"), format!("{line}\n")).unwrap();
    scan(RequestDemand::Since(&revision));
    assert!(modified() > pinned, "新增源文件后须写入存储");
    fs::remove_dir_all(root).ok();
}

/// C175 回归: SQLite 缓存条目为空或被截断时同样判 Corrupt 并全量重建。
#[test]
fn sqlite_cache_entry_left_empty_or_truncated_is_rebuilt() {
    use rusqlite::Connection;

    let root = temp_root("sqlite-power-loss");
    let db_path = root.join("opencode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64;
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute("CREATE TABLE message (data text not null)", [])
        .unwrap();
    for (offset, input) in [(3_600_000_i64, 7_u64), (1_800_000, 11)] {
        let message = json!({
            "role": "assistant",
            "time": { "created": base - offset },
            "tokens": { "input": input, "output": 2 },
            "modelID": "qwen3-coder",
        });
        connection
            .execute(
                "INSERT INTO message (data) VALUES (?1)",
                [&message.to_string()],
            )
            .unwrap();
    }
    drop(connection);
    let expected = fresh_opencode(&db_path, &window());
    assert_eq!(day_totals(&expected), [("2026-07-28", [18, 4, 0, 0])]);
    let scan = || {
        scan_opencode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap()
    };
    let cold = scan();
    assert_eq!(cold.contribution, expected.contribution);

    let entries = ScanStore::rows_for_tests(&cache_root);
    assert_eq!(entries.len(), 1);
    let intact = &entries[0].3;
    for damaged in [&intact[..0], &intact[..intact.len() / 2]] {
        ScanStore::execute_for_tests(&cache_root, "UPDATE file SET payload = ?1", damaged);
        let repaired = scan();
        assert_eq!(repaired.contribution, expected.contribution);
        assert_eq!(repaired.stats.cache_corruptions, 1);
        assert_eq!(repaired.stats.cache_hits, 0);
        assert!(
            repaired.stats.sqlite_rows_read > 0,
            "损坏条目必须回退全量读取"
        );

        let warm = scan();
        assert_eq!(warm.contribution, expected.contribution);
        assert_eq!(warm.stats.cache_hits, 1, "重建后的条目下一轮应命中");
    }
    assert_cache_files_private_without_temporaries(&cache_root);
    fs::remove_dir_all(root).ok();
}

/// C176 夹具: 3 个项目目录 × 若干会话文件, 40 个 message id 跨文件重复且模型 / 用量各异,
/// 另含无 id 的直接观测 —— 聚合顺序 (去重表键序 + 模型首见序) 不同就会让贡献不相等。
fn write_claude_dedupe_order_fixture(claude_root: &Path) {
    let models = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"];
    for (project_index, project) in ["alpha", "beta", "gamma"].iter().enumerate() {
        let directory = claude_root.join(project);
        fs::create_dir_all(&directory).unwrap();
        for file_index in 0..3 {
            let mut lines = Vec::new();
            for message in 0..40_u64 {
                if !(message + file_index + project_index as u64).is_multiple_of(3) {
                    continue;
                }
                let model = models[((message + file_index) % 3) as usize];
                lines.push(
                    json!({
                        "type": "assistant",
                        "timestamp": format!("2026-07-28T0{}:{:02}:00Z", file_index, message),
                        "message": {
                            "id": format!("msg-{message}"),
                            "model": model,
                            "usage": {
                                "input_tokens": message * 3 + file_index,
                                "output_tokens": 40 - message,
                                "cache_read_input_tokens": (message % 5) * 100,
                                "cache_creation_input_tokens": file_index * 7,
                            }
                        }
                    })
                    .to_string(),
                );
            }
            lines.push(
                json!({
                    "type": "assistant",
                    "timestamp": "2026-07-28T03:00:00Z",
                    "message": {
                        "model": models[file_index as usize],
                        "usage": {"input_tokens": 5, "output_tokens": 1}
                    }
                })
                .to_string(),
            );
            fs::write(
                directory.join(format!("session-{file_index}.jsonl")),
                lines.join("\n") + "\n",
            )
            .unwrap();
        }
    }
}

/// C312 夹具: 全部重复都在同一个文件内, 最后写入者只由行序决定, 与目录遍历顺序无关。
fn write_single_file_dedupe_order_fixture(root: &Path) {
    let models = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"];
    let line = |id: Option<String>, hour: u64, model: u64, input: u64, output: u64| {
        let mut message = json!({
            "model": models[model as usize % 3],
            "usage": {"input_tokens": input, "output_tokens": output}
        });
        if let Some(id) = id {
            message["id"] = json!(id);
        }
        let timestamp = format!("2026-07-28T0{hour}:00:00Z");
        json!({"type": "assistant", "timestamp": timestamp, "message": message}).to_string() + "\n"
    };
    let mut body = line(None, 3, 2, 5, 1);
    for pass in 0..3 {
        for message in (pass..12).step_by(2) {
            let id = Some(format!("msg-{message}"));
            body += &line(id, pass, message + pass, message * 3 + pass, 20 - message);
        }
    }
    let project = root.join("alpha");
    fs::create_dir_all(&project).unwrap();
    fs::write(project.join("session.jsonl"), body).unwrap();
}

/// C176 回归: 去重键改为 128 位、逐文件流式聚合后, 跨文件去重与模型 / 项目首见顺序
/// 冷热两轮逐字段一致, 期望值取自已删除的参照实现 (完整 64 位十六进制键、全部载入后聚合)。
#[test]
fn compact_dedupe_keys_and_streaming_keep_claude_aggregation_order() {
    let root = temp_root("jsonl-dedupe-order");
    let claude_root = root.join("claude");
    let cache_root = root.join("cache");
    write_claude_dedupe_order_fixture(&claude_root);
    let expected = fresh_claude(&claude_root, &window());
    let solo_root = root.join("solo");
    write_single_file_dedupe_order_fixture(&solo_root);
    let solo = fresh_claude(&solo_root, &window());
    let models = solo.contribution.models_today.iter();
    let models: Vec<_> = models
        .map(|delta| {
            (
                delta.model.as_str(),
                delta.bucket.input,
                delta.bucket.output,
            )
        })
        .collect();
    assert_eq!(
        models,
        [
            ("claude-opus-5-5", 96, 70),
            ("claude-sonnet-5-5", 72, 58),
            ("claude-haiku-5-5", 51, 47),
        ],
        "按去重键序聚合, 不是按出现顺序"
    );
    // C340: 同键流式追加锚定首见时间戳，避免跨午夜/跨月追加造成两月重复计账（合计仍为 394）。
    assert_eq!(solo.contribution.hours[8..12], [190, 198, 0, 6]);
    assert_eq!(
        day_totals(&expected),
        [("2026-07-28", [2465, 829, 8000, 560])]
    );
    assert!(
        expected.contribution.models_today.len() >= 3,
        "夹具应覆盖多个模型, 才能检出顺序差异"
    );
    let token = CancellationToken::new();
    let cold = scan_claude_cached(&claude_root, &window(), &cache_root, &token).unwrap();
    let warm = scan_claude_cached(&claude_root, &window(), &cache_root, &token).unwrap();
    assert_eq!(cold.contribution, expected.contribution);
    assert_eq!(warm.contribution, expected.contribution);
    assert_eq!(warm.stats.cache_hits, 9);
    assert_eq!(
        serde_json::to_string(&warm.contribution).unwrap(),
        serde_json::to_string(&expected.contribution).unwrap(),
        "序列化后逐字节一致"
    );
    fs::remove_dir_all(root).ok();
}

/// C176 / C317: 条目载荷为紧凑二进制 —— 去重键 16 字节、项目与模型名每个文件只写一次,
/// 平均每条观测不超过 48 字节。
#[test]
fn jsonl_cache_entries_use_compact_payload() {
    let root = temp_root("jsonl-compact-payload");
    let claude_root = root.join("claude");
    let cache_root = root.join("cache");
    write_claude_dedupe_order_fixture(&claude_root);
    let token = CancellationToken::new();
    let cold = scan_claude_cached(&claude_root, &window(), &cache_root, &token).unwrap();

    let entries = ScanStore::rows_for_tests(&cache_root);
    assert_eq!(entries.len(), 9);
    let mut bytes = 0;
    for (_, _, _, payload) in &entries {
        let text = String::from_utf8_lossy(payload);
        assert!(!text.contains("msg-"), "只保存去重键的摘要");
        for name in ["alpha", "beta", "gamma", "claude-opus-5-5"] {
            assert!(text.matches(name).count() <= 1, "{name} 在单个条目内重复");
        }
        let mut decoded: CachedFilePayload = crate::compact::decode(payload).unwrap();
        assert_eq!(crate::compact::encode(&decoded), *payload);
        // 续读状态的大小与观测数无关, 单独计。
        decoded.adapter_state = None;
        bytes += crate::compact::encode(&decoded).len();
    }
    let observations = cold.stats.json_lines_parsed as usize;
    assert!(
        bytes <= observations * 48,
        "{bytes} 字节 / {observations} 条观测"
    );
    fs::remove_dir_all(root).ok();
}

/// C116 / C176 回归: 其他版本写下的条目按版本不匹配重建一次, 不计为损坏; 下一轮全部命中。
#[test]
fn entries_from_another_version_rebuild_once_without_counting_corruption() {
    let root = temp_root("jsonl-version-upgrade");
    let claude_root = root.join("claude");
    let cache_root = root.join("cache");
    write_claude_dedupe_order_fixture(&claude_root);
    let token = CancellationToken::new();
    scan_claude_cached(&claude_root, &window(), &cache_root, &token).unwrap();

    // 载荷同时换成别的格式: 版本先于载荷判断, 不得当作损坏。
    ScanStore::execute_for_tests(
        &cache_root,
        "UPDATE file SET identity = 'older-version', payload = ?1",
        b"{\"observations\":[]}",
    );

    let upgraded = scan_claude_cached(&claude_root, &window(), &cache_root, &token).unwrap();
    assert_eq!(upgraded.stats.cache_corruptions, 0, "旧版本条目不是损坏");
    assert_eq!(upgraded.stats.cache_invalidations, 9);
    assert_eq!(upgraded.stats.cache_rebuilds, 9);
    assert_eq!(
        upgraded.contribution,
        fresh_claude(&claude_root, &window()).contribution
    );
    let warm = scan_claude_cached(&claude_root, &window(), &cache_root, &token).unwrap();
    assert_eq!(warm.stats.cache_hits, 9);
    assert_eq!(warm.stats.cache_rebuilds, 0);
    fs::remove_dir_all(root).ok();
}

#[test]
fn zcode_request_rows_normalize_tokens_and_survive_cache_hits() {
    use rusqlite::Connection;

    let root = temp_root("zcode-request-rows");
    let db_path = root.join("zcode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64; // 2026-07-28T12:00+08, 与 window() 锚点一致
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id text primary key, directory text, task_type text);
                 CREATE TABLE model_usage (
                    started_at integer not null, model_id text,
                    input_tokens integer, output_tokens integer, reasoning_tokens integer,
                    cache_creation_input_tokens integer, cache_read_input_tokens integer,
                    session_id text
                 );",
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO session (id, directory, task_type) VALUES ('s1', '/work/Bruce', 'subagent_child')",
            [],
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens, \
                 reasoning_tokens, cache_creation_input_tokens, cache_read_input_tokens, session_id) \
                 VALUES (?1, 'glm-5.3', 1000, 300, 50, 40, 200, 's1')",
            [base - 60_000],
        )
        .unwrap();
    // 30 天保留边界之外的行不得进入请求库。
    connection
        .execute(
            "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens, session_id) \
                 VALUES (?1, 'glm-5.3', 10, 10, 's1')",
            [base - 31 * 86_400_000],
        )
        .unwrap();
    drop(connection);

    let scan =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert_eq!(scan.requests.rows.len(), 1, "只保留 30 天内的请求行");
    assert_eq!(scan.requests.truncated, 0, "过期行不计入截断");
    let request = &scan.requests.rows[0];
    assert_eq!(request.model.as_deref(), Some("glm-5.3"));
    assert_eq!(
        request.input, 760,
        "新鲜输入 = input - cache read - cache creation"
    );
    assert_eq!(request.output, 350, "输出含 reasoning");
    assert_eq!(request.cache_read, 200);
    assert_eq!(request.cache_creation, 40);
    assert_eq!(request.project.as_deref(), Some("Bruce ·子代理"));
    assert_eq!(request.fidelity, "exact");
    assert_eq!(request.timestamp_millis, base - 60_000);
    assert_eq!(
        request.provider_id, None,
        "旧库缺 provider_id 列时请求行回落 None"
    );

    assert_eq!(
        request.key, "46dce88ca531087b08d8a8da0ee39546",
        "C249: 请求键字节布局已落库, 不得变化"
    );
    // C249: 聚合与请求行共用同一归一化 (design/14 §3.5.5 / G6)。
    let aggregate = scan
        .contribution
        .by_day
        .values()
        .fold((0, 0, 0, 0), |sum, bucket| {
            (
                sum.0 + bucket.input,
                sum.1 + bucket.output,
                sum.2 + bucket.cache_read,
                sum.3 + bucket.cache_creation,
            )
        });
    assert_eq!(
        aggregate,
        (
            request.input,
            request.output,
            request.cache_read,
            request.cache_creation
        ),
        "ZCode 请求行 Token 必须与聚合一致"
    );

    let again =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert_eq!(again.requests.rows.len(), 1, "缓存命中仍应重放请求行");
    assert_eq!(again.requests.rows[0].key, request.key, "rowid 键必须稳定");
    let revision = again.requests.revision.clone().unwrap();
    let since = |revision: &str| {
        let cache = ScanCache {
            root: &cache_root,
            requests: RequestDemand::Since(revision),
            pricing: crate::scan_store::default_pricing(),
        };
        scan_zcode_cached(&db_path, &window(), cache, &CancellationToken::new()).unwrap()
    };
    let unchanged = since(&revision).requests;
    assert_eq!(unchanged.rows.len(), 0, "已保存到该版本时不重复给出");
    assert_eq!(unchanged.base.as_deref(), Some(revision.as_str()));
    assert_eq!(unchanged.revision.as_deref(), Some(revision.as_str()));
    let unknown = since("another-revision").requests;
    assert_eq!(
        (unknown.rows.len(), unknown.base),
        (1, None),
        "版本对不上须给出全部行"
    );

    // 库内容变化后必须给出新行, 并换一个版本。
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute(
            "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens, session_id) \
                 VALUES (?1, 'glm-5.3', 5, 5, 's1')",
            [base - 30_000],
        )
        .unwrap();
    drop(connection);
    let appended =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert_eq!(
        appended.requests.rows.len(),
        2,
        "库变化后必须重新读取请求行"
    );
    assert_ne!(appended.requests.revision, Some(revision));
    fs::remove_dir_all(root).ok();
}

/// C249: 三个来源的请求键收敛到同一 helper 后字节布局不变 (金值取自收敛前实现)。
#[test]
fn request_keys_keep_their_persisted_byte_layout() {
    assert_eq!(
        super::request_key("codex-request", "r:resp_123"),
        "a405dd78356e7e35ea7b04985c88ce2e"
    );
    assert_eq!(
        super::request_key("zcode-request", "42"),
        "d951a2f07a21bd915983b8af7a5d042b"
    );
    assert_eq!(
        super::request_key("antigravity-request", "session-a:7"),
        "4af38513891a7aa2fa8b540e130ae65b"
    );
}

/// C257: 外部只读库的普通文件路径即使含 `?` / `#` 也不得按 URI 解析。
/// Windows 文件名不允许 `?`，该场景仅在 Unix 可构造；CI 的 Windows 作业跳过。
#[cfg(unix)]
#[test]
fn external_sqlite_path_with_query_characters_is_not_parsed_as_uri() {
    use rusqlite::Connection;

    let root = temp_root("opencode-uri-chars");
    let db_path = root.join("opencode?mode=ro#frag.db");
    let cache_root = root.join("cache");
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute("CREATE TABLE message (data text not null)", [])
        .unwrap();
    connection
        .execute(
            "INSERT INTO message (data) VALUES (?1)",
            [&json!({
                "role": "assistant",
                "time": { "created": 1_785_211_200_000_i64 },
                "tokens": { "input": 7, "output": 2 },
                "modelID": "qwen3-coder",
            })
            .to_string()],
        )
        .unwrap();
    drop(connection);

    let scan =
        scan_opencode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert!(scan.found, "含 ?/# 的普通文件路径不得被当作 URI 解析");
    fs::remove_dir_all(root).ok();
}

/// 2026-12-22: ZCode 原生计时映射、running 禁计、REAL 容错与请求缓存版本重建。
#[test]
fn zcode_request_rows_map_native_timing_tolerantly() {
    use rusqlite::Connection;

    let root = temp_root("zcode-timing");
    let db_path = root.join("zcode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64;
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id text primary key, directory text, task_type text);
             CREATE TABLE model_usage (
                started_at integer not null, model_id text,
                input_tokens integer, output_tokens integer, reasoning_tokens integer,
                cache_creation_input_tokens integer, cache_read_input_tokens integer,
                session_id text, duration_ms integer, time_to_first_token_ms integer,
                status text
             );",
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO session (id, directory, task_type) VALUES ('s1', '/work/Bruce', NULL)",
            [],
        )
        .unwrap();
    for (started, output, duration, first_token, status) in [
        (base - 60_000, 500, Some(2_500), Some(700), "completed"),
        (base - 30_000, 500, Some(1_000), Some(100), "running"),
    ] {
        connection
            .execute(
                "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens, \
                 cache_creation_input_tokens, cache_read_input_tokens, session_id, \
                 duration_ms, time_to_first_token_ms, status) \
                 VALUES (?1, 'glm-5.3', 100, ?2, 0, 0, 's1', ?3, ?4, ?5)",
                rusqlite::params![started, output, duration, first_token, status],
            )
            .unwrap();
    }
    drop(connection);

    let scan =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert_eq!(scan.requests.rows.len(), 2);
    let completed = scan
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == base - 60_000)
        .unwrap();
    let timing = completed.timing.expect("completed native timing");
    assert_eq!(timing.source, collector_domain::TimingSource::Native);
    assert_eq!(timing.latency_ms, 2_500);
    assert_eq!(timing.first_token_ms, Some(700));
    let running = scan
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == base - 30_000)
        .unwrap();
    assert_eq!(running.timing, None, "running rows must not report timing");

    let warm =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let warm_completed = warm
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == base - 60_000)
        .unwrap();
    assert_eq!(
        warm_completed.timing,
        Some(timing),
        "cache hit preserves timing"
    );

    // REAL-typed timing columns are tolerated and rounded; no scan failure.
    let real_db = root.join("zcode-real.db");
    let connection = Connection::open(&real_db).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id text primary key, directory text, task_type text);
             CREATE TABLE model_usage (
                started_at integer not null, model_id text,
                input_tokens integer, output_tokens integer, reasoning_tokens integer,
                cache_creation_input_tokens integer, cache_read_input_tokens integer,
                session_id text, duration_ms real, time_to_first_token_ms real,
                status text
             );",
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO session (id, directory, task_type) VALUES ('s1', '/work/Bruce', NULL)",
            [],
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens, \
             session_id, duration_ms, time_to_first_token_ms, status) \
             VALUES (?1, 'glm-5.3', 100, 50, 's1', 2500.4, 700.2, 'completed')",
            [base - 20_000],
        )
        .unwrap();
    drop(connection);
    let real_scan =
        scan_zcode_cached(&real_db, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let timing = real_scan.requests.rows[0]
        .timing
        .expect("REAL timing tolerated");
    assert_eq!(timing.latency_ms, 2_500);
    assert_eq!(timing.first_token_ms, Some(700));
    fs::remove_dir_all(root).ok();
}

/// 2026-12-22: Claude 计时重建、跨块合并、缓存命中/追加延续（私有尾部上下文）与
/// 毫秒首字公式。
#[test]
fn claude_request_rows_estimate_timing_and_preserve_across_append_cache() {
    let root = temp_root("claude-request-timing");
    let cache_root = root.join("cache");
    let project = root.join("-Users-demo-project");
    fs::create_dir_all(&project).unwrap();
    let session = project.join("session.jsonl");
    let lines = [
        json!({
            "type": "api-request",
            "sessionId": "s",
            "id": "r1",
            "timestamp": "2026-07-28T04:00:00.000Z"
        })
        .to_string(),
        json!({
            "type": "user",
            "parentUuid": null,
            "uuid": "p1",
            "timestamp": "2026-07-28T03:59:59.900Z",
            "message": { "role": "user", "content": "hi" }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p1",
            "apiBlockIndex": 0,
            "requestRef": "r1",
            "thinkingDurationMs": 300,
            "timestamp": "2026-07-28T04:00:00.500Z",
            "message": {
                "id": "m1",
                "model": "claude-opus-5-5",
                "content": [{ "type": "thinking" }],
                "stop_reason": null,
                "usage": { "input_tokens": 100, "output_tokens": 10 }
            }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p1",
            "apiBlockIndex": 1,
            "requestRef": "r1",
            "timestamp": "2026-07-28T04:00:00.800Z",
            "message": {
                "id": "m1",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 100, "output_tokens": 50 }
            }
        })
        .to_string(),
    ];
    fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();
    let token = CancellationToken::new();
    let scan = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(
        scan.requests.rows.len(),
        1,
        "one message id -> one request row"
    );
    let timing = scan.requests.rows[0]
        .timing
        .expect("claude estimated timing");
    assert_eq!(timing.source, collector_domain::TimingSource::Estimated);
    assert_eq!(timing.latency_ms, 800);
    assert_eq!(
        timing.first_token_ms,
        Some(200),
        "thinking start relative to request start"
    );

    let warm = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(
        warm.requests.rows[0].timing,
        Some(timing),
        "cache hit preserves timing"
    );

    // Append a second request; incremental parse continues from adapter-private state.
    let appended = [
        json!({
            "type": "api-request",
            "sessionId": "s",
            "id": "r2",
            "timestamp": "2026-07-28T04:00:01.000Z"
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": null,
            "apiBlockIndex": 0,
            "requestRef": "r2",
            "thinkingDurationMs": 100,
            "timestamp": "2026-07-28T04:00:01.300Z",
            "message": {
                "id": "m2",
                "model": "claude-opus-5-5",
                "content": [{ "type": "thinking" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 100, "output_tokens": 20 }
            }
        })
        .to_string(),
    ];
    let mut content = fs::read_to_string(&session).unwrap();
    content.push_str(&format!("{}\n", appended.join("\n")));
    fs::write(&session, content).unwrap();
    let after_append = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(after_append.requests.rows.len(), 2);
    let m2 = after_append
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == 1_785_211_201_000)
        .expect("m2 row");
    let timing = m2.timing.expect("m2 timing via appended api-request");
    assert_eq!(timing.latency_ms, 300);
    assert_eq!(timing.first_token_ms, Some(200));
    let m1 = after_append
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == 1_785_211_200_000)
        .expect("m1 row");
    assert!(
        m1.timing.is_some(),
        "previous message timing remains intact"
    );
    fs::remove_dir_all(root).ok();
}

/// 2026-12-22: 旧版 Claude 日志没有 apiBlockIndex；单条完整 assistant 行可估，
/// 同 message.id 出现多条碎片时放弃估算，避免猜错首块/首字。
#[test]
fn claude_legacy_logs_require_a_single_complete_assistant_line() {
    let token = CancellationToken::new();

    // Single complete legacy line: first block is the only line, keep thinking first-token.
    let root = temp_root("claude-legacy-single");
    let cache_root = root.join("cache");
    let project = root.join("-Users-demo-project");
    fs::create_dir_all(&project).unwrap();
    let session = project.join("legacy-single.jsonl");
    let lines = [
        json!({
            "type": "user",
            "parentUuid": null,
            "uuid": "legacy-user",
            "timestamp": "2026-07-28T03:59:59.500Z",
            "message": { "role": "user", "content": "hi" }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "legacy-user",
            "thinkingDurationMs": 200,
            "timestamp": "2026-07-28T04:00:00.500Z",
            "message": {
                "id": "m-legacy-single",
                "model": "claude-opus-5-5",
                "content": [{ "type": "thinking" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 10, "output_tokens": 20 }
            }
        })
        .to_string(),
    ];
    fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();
    let single = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(single.requests.rows.len(), 1);
    let timing = single.requests.rows[0]
        .timing
        .expect("single complete legacy line estimates timing");
    assert_eq!(timing.source, collector_domain::TimingSource::Estimated);
    assert_eq!(timing.latency_ms, 1_000);
    assert_eq!(timing.first_token_ms, Some(800));
    fs::remove_dir_all(&root).ok();

    // Multiple legacy fragments for the same message id: ambiguous, no estimate.
    let root = temp_root("claude-legacy-fragments");
    let cache_root = root.join("cache");
    let project = root.join("-Users-demo-project");
    fs::create_dir_all(&project).unwrap();
    let session = project.join("legacy-fragments.jsonl");
    let lines = [
        json!({
            "type": "user",
            "parentUuid": null,
            "uuid": "legacy-user",
            "timestamp": "2026-07-28T03:59:59.500Z",
            "message": { "role": "user", "content": "hi" }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "legacy-user",
            "thinkingDurationMs": 200,
            "timestamp": "2026-07-28T04:00:00.000Z",
            "message": {
                "id": "m-legacy-fragment",
                "model": "claude-opus-5-5",
                "content": [{ "type": "thinking" }],
                "stop_reason": null,
                "usage": { "input_tokens": 10, "output_tokens": 5 }
            }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "legacy-user",
            "timestamp": "2026-07-28T04:00:00.600Z",
            "message": {
                "id": "m-legacy-fragment",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 10, "output_tokens": 20 }
            }
        })
        .to_string(),
    ];
    fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();
    let fragments = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(fragments.requests.rows.len(), 1);
    assert!(
        fragments.requests.rows[0].timing.is_none(),
        "fragmented legacy message must not guess first block"
    );
    fs::remove_dir_all(&root).ok();
}

/// design/17 §4.2.2: Claude provider 提取与计时门控彻底解耦，跳过 credential，
/// 非法/URL 值在采集边界被拒，缓存命中与追加均保持结果。
#[test]
fn claude_provider_extraction_is_independent_of_timing_and_cached() {
    let token = CancellationToken::new();
    let root = temp_root("claude-provider");
    let cache_root = root.join("cache");
    let project = root.join("-Users-demo-project");
    fs::create_dir_all(&project).unwrap();
    let session = project.join("provider.jsonl");
    let lines = [
        json!({
            "type": "api-request-route",
            "provider": "anthropic",
            "credential": "fixture-secret-value-xyz",
            "sessionId": "s"
        })
        .to_string(),
        json!({
            "type": "api-request",
            "sessionId": "s",
            "id": "r1",
            "timestamp": "2026-07-28T04:00:00.000Z"
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p1",
            "apiBlockIndex": 0,
            "requestRef": "r1",
            "timestamp": "2026-07-28T04:00:00.500Z",
            "message": {
                "id": "m-nostop",
                "model": "claude-opus-5-5",
                "content": [{ "type": "thinking" }],
                "stop_reason": null,
                "usage": { "input_tokens": 100, "output_tokens": 10 }
            }
        })
        .to_string(),
        json!({
            "type": "api-request",
            "sessionId": "s",
            "id": "r2",
            "timestamp": "2026-07-28T04:00:05.000Z"
        })
        .to_string(),
        json!({
            "type": "api-request-route",
            "provider": "openai",
            "credential": "fixture-secret-value-xyz",
            "sessionId": "s"
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p2",
            "apiBlockIndex": 0,
            "requestRef": "r2",
            "timestamp": "2026-07-28T04:00:05.500Z",
            "message": {
                "id": "m-timed",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 100, "output_tokens": 20 }
            }
        })
        .to_string(),
    ];
    fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();
    let scan = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(scan.requests.rows.len(), 2);
    let timed = scan
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == 1_785_211_205_000)
        .expect("m-timed row");
    assert_eq!(timed.provider_id.as_deref(), Some("openai"));
    assert_eq!(
        timed.timing.map(|timing| timing.latency_ms),
        Some(500),
        "route after api-request still resolves provider and timing"
    );
    let no_stop = scan
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == 1_785_211_200_000)
        .expect("m-nostop row");
    assert_eq!(
        no_stop.provider_id.as_deref(),
        Some("anthropic"),
        "missing stop_reason must not drop provider"
    );
    assert_eq!(no_stop.timing, None);

    // Warm cache hit preserves provider.
    let warm = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(
        warm.requests
            .rows
            .iter()
            .find(|row| row.timestamp_millis == 1_785_211_200_000)
            .unwrap()
            .provider_id
            .as_deref(),
        Some("anthropic")
    );

    // Credential must never reach any cache file.
    for entry in fs::read_dir(&cache_root).unwrap() {
        let path = entry.unwrap().path();
        if path.is_file() {
            let body = fs::read(&path).unwrap();
            assert!(
                !String::from_utf8_lossy(&body).contains("fixture-secret-value-xyz"),
                "credential leaked into cache file {}",
                path.display()
            );
        }
    }

    // Append a message with no new route: persisted sidecar keeps last provider.
    let appended = json!({
        "type": "assistant",
        "apiBlockIndex": 0,
        "timestamp": "2026-07-28T04:00:06.000Z",
        "message": {
            "id": "m-appended",
            "model": "claude-opus-5-5",
            "content": [{ "type": "text" }],
            "stop_reason": "end_turn",
            "usage": { "input_tokens": 100, "output_tokens": 30 }
        }
    })
    .to_string();
    let mut content = fs::read_to_string(&session).unwrap();
    content.push_str(&appended);
    content.push('\n');
    fs::write(&session, content).unwrap();
    let after_append = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    let appended_row = after_append
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == 1_785_211_206_000)
        .expect("appended row");
    assert_eq!(
        appended_row.provider_id.as_deref(),
        Some("openai"),
        "appended request inherits persisted route provider"
    );
    fs::remove_dir_all(&root).ok();

    // Legacy multi-fragment + invalid URL provider: provider kept for fragments,
    // URL rejected at extraction boundary.
    let root = temp_root("claude-provider-legacy");
    let cache_root = root.join("cache");
    let project = root.join("-Users-demo-project");
    fs::create_dir_all(&project).unwrap();
    let session = project.join("legacy.jsonl");
    let lines = [
        json!({
            "type": "api-request-route",
            "provider": "xai",
            "credential": "fixture-secret-value-xyz",
            "sessionId": "s"
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p",
            "timestamp": "2026-07-28T04:01:00.000Z",
            "message": {
                "id": "m-legacy-provider",
                "model": "claude-opus-5-5",
                "content": [{ "type": "thinking" }],
                "stop_reason": null,
                "usage": { "input_tokens": 10, "output_tokens": 5 }
            }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p",
            "timestamp": "2026-07-28T04:01:00.600Z",
            "message": {
                "id": "m-legacy-provider",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 10, "output_tokens": 20 }
            }
        })
        .to_string(),
        json!({
            "type": "api-request-route",
            "provider": "https://bad.example.com",
            "sessionId": "s"
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p2",
            "apiBlockIndex": 0,
            "timestamp": "2026-07-28T04:02:00.000Z",
            "message": {
                "id": "m-invalid-provider",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 10, "output_tokens": 1 }
            }
        })
        .to_string(),
    ];
    fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();
    let legacy = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    let fragmented = legacy
        .requests
        .rows
        .iter()
        .find(|row| {
            row.model.as_deref() == Some("claude-opus-5-5")
                && row.timestamp_millis < 1_785_211_300_000
        })
        .unwrap();
    assert_eq!(fragmented.timing, None);
    assert_eq!(fragmented.provider_id.as_deref(), Some("xai"));
    let invalid = legacy
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis >= 1_785_211_300_000)
        .unwrap();
    assert_eq!(
        invalid.provider_id, None,
        "invalid URL provider is rejected before cache"
    );
    fs::remove_dir_all(&root).ok();
}

/// design/17 §4.2.2: ZCode provider_id 可选列宽容读取、归一化与缓存版本 3。
#[test]
fn zcode_request_provider_column_is_optional_normalized_and_cached() {
    use rusqlite::Connection;

    let root = temp_root("zcode-provider");
    let db_path = root.join("zcode.db");
    let cache_root = root.join("cache");
    let base = 1_785_211_200_000_i64;
    let connection = Connection::open(&db_path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id text primary key, directory text, task_type text);
             CREATE TABLE model_usage (
                started_at integer not null, model_id text,
                input_tokens integer, output_tokens integer, reasoning_tokens integer,
                cache_creation_input_tokens integer, cache_read_input_tokens integer,
                session_id text, duration_ms integer, time_to_first_token_ms integer,
                status text, provider_id
             );",
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO session (id, directory, task_type) VALUES ('s1', '/work/Bruce', NULL)",
            [],
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens, \
             session_id, duration_ms, time_to_first_token_ms, status, provider_id) \
             VALUES (?1, 'glm-5.3', 100, 50, 's1', 2500, 700, 'completed', '  Anthropic  ')",
            [base - 60_000],
        )
        .unwrap();
    for (offset, provider) in [
        (
            50_000_i64,
            rusqlite::types::Value::Text("https://api.example.com".to_owned()),
        ),
        (40_000, rusqlite::types::Value::Integer(123)),
        (30_000, rusqlite::types::Value::Blob(vec![0xff])),
    ] {
        connection
            .execute(
                "INSERT INTO model_usage (started_at, model_id, input_tokens, output_tokens, \
                 session_id, provider_id) VALUES (?1, 'glm-5.3', 100, 50, 's1', ?2)",
                rusqlite::params![base - offset, provider],
            )
            .unwrap();
    }
    drop(connection);

    let scan =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    assert_eq!(scan.requests.rows.len(), 4);
    let valid = scan
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == base - 60_000)
        .unwrap();
    assert_eq!(valid.provider_id.as_deref(), Some("Anthropic"));
    for offset in [50_000, 40_000, 30_000] {
        let row = scan
            .requests
            .rows
            .iter()
            .find(|row| row.timestamp_millis == base - offset)
            .unwrap();
        assert_eq!(
            row.provider_id, None,
            "invalid/non-text provider at offset {offset} must normalize to None"
        );
    }
    let warm =
        scan_zcode_cached(&db_path, &window(), &cache_root, &CancellationToken::new()).unwrap();
    let warm_valid = warm
        .requests
        .rows
        .iter()
        .find(|row| row.timestamp_millis == base - 60_000)
        .unwrap();
    assert_eq!(warm_valid.provider_id.as_deref(), Some("Anthropic"));
    fs::remove_dir_all(root).ok();
}

/// design/17 §4.2.2: Claude 解析缓存版本 3→4 时旧条目按版本失配重建一次, 不记为损坏,
/// 重建后 provider 写回条目。
#[test]
fn claude_parser_version_upgrade_rebuilds_old_cache_with_provider_table() {
    let token = CancellationToken::new();
    let root = temp_root("claude-parser-upgrade");
    let cache_root = root.join("cache");
    let project = root.join("-Users-demo-project");
    fs::create_dir_all(&project).unwrap();
    let session = project.join("upgrade.jsonl");
    let lines = [
        json!({
            "type": "api-request-route",
            "provider": "anthropic",
            "credential": "fixture-secret-value-xyz",
            "sessionId": "s"
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p",
            "apiBlockIndex": 0,
            "timestamp": "2026-07-28T04:00:00.500Z",
            "message": {
                "id": "m-upgrade",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 10, "output_tokens": 20 }
            }
        })
        .to_string(),
    ];
    fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();
    let cold = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(
        cold.requests.rows[0].provider_id.as_deref(),
        Some("anthropic")
    );
    let entry = || ScanStore::rows_for_tests(&cache_root).remove(0);
    let (_, _, identity, _) = entry();
    let provider = |payload: &[u8]| {
        let payload: CachedFilePayload = crate::compact::decode(payload).unwrap();
        payload.observations[0].provider_id.clone()
    };
    assert_eq!(provider(&entry().3).as_deref(), Some("anthropic"));
    // 供应商字段加入之前的条目: 解析器版本不同, 观测不带 provider。
    let mut old: CachedFilePayload = crate::compact::decode(&entry().3).unwrap();
    for observation in &mut old.observations {
        observation.provider_id = None;
    }
    ScanStore::execute_for_tests(
        &cache_root,
        "UPDATE file SET identity = 'parser-3', payload = ?1",
        &crate::compact::encode(&old),
    );

    let upgraded = scan_claude_cached(&root, &window(), &cache_root, &token).unwrap();
    assert_eq!(upgraded.stats.cache_rebuilds, 1);
    assert_eq!(upgraded.stats.cache_corruptions, 0);
    assert_eq!(
        upgraded.requests.rows[0].provider_id.as_deref(),
        Some("anthropic")
    );
    let rewritten = entry();
    assert_eq!(rewritten.2, identity);
    assert_eq!(provider(&rewritten.3).as_deref(), Some("anthropic"));
    fs::remove_dir_all(&root).ok();
}

/// C339: SQLite 聚合缓存（ZCode）在分档子指纹变化时自动重建并按新规则重分类；
/// 仅修改单价时分档子指纹不变，直接命中缓存不重建。
#[test]
fn c339_sqlite_cache_rebuilds_on_tier_change_and_hits_on_price_only_change() {
    use collector_domain::pricing::{CatalogModel, LongContextPricing};
    use collector_domain::PricingTable;
    use std::collections::HashMap;

    let root = temp_root("c339-zcode-tier-rebuild");
    let cache_root = root.join("cache");
    let db_path = root.join("zcode.db");
    let connection = rusqlite::Connection::open(&db_path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE session (id TEXT PRIMARY KEY, directory TEXT, task_type TEXT);
             CREATE TABLE model_usage (
                 id TEXT, started_at INTEGER, model_id TEXT,
                 input_tokens INTEGER, output_tokens INTEGER, reasoning_tokens INTEGER,
                 cache_creation_input_tokens INTEGER, cache_read_input_tokens INTEGER,
                 session_id TEXT
             );",
        )
        .unwrap();
    let ts = window().now.timestamp_millis() - 60_000;
    connection
        .execute(
            "INSERT INTO session (id, directory, task_type) VALUES ('s1', '/tmp/Bruce', 'chat')",
            [],
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO model_usage VALUES ('u1', ?1, 'qwen3.7-plus', 200000, 1000, 0, 0, 0, 's1')",
            rusqlite::params![ts],
        )
        .unwrap();
    drop(connection);

    let make_pricing = |input_price: f64, threshold: u64| {
        PricingTable::with_catalog(
            &[CatalogModel {
                model: "qwen3.7-plus".to_owned(),
                display_name: "Qwen3.7 Plus".to_owned(),
                vendor: "Alibaba".to_owned(),
                input: input_price,
                output: 1.60,
                cache_read: Some(0.04),
                cache_write: None,
                note: "C339 test".to_owned(),
                listed: true,
                alias_of: None,
                peak: None,
                long_context: Some(LongContextPricing {
                    threshold,
                    input: 1.20,
                    output: 4.80,
                    cache_read: Some(0.12),
                }),
            }],
            HashMap::new(),
        )
    };
    let token = CancellationToken::new();

    // 1. 初始 256k 阈值 -> 200k 落基础档，cache_rebuilds = 1
    let p_256k = make_pricing(0.40, 256_000);
    let scan1 = scan_zcode_cached(
        &db_path,
        &window(),
        ScanCache::from(&cache_root).with_pricing(&p_256k),
        &token,
    )
    .unwrap();
    assert_eq!(scan1.stats.cache_rebuilds, 1);
    assert!(scan1
        .contribution
        .by_day
        .values()
        .all(|b| b.rate_splits.is_empty()));

    // 2. 同价卡再次扫描 -> cache_hits = 1
    let scan2 = scan_zcode_cached(
        &db_path,
        &window(),
        ScanCache::from(&cache_root).with_pricing(&p_256k),
        &token,
    )
    .unwrap();
    assert_eq!(scan2.stats.cache_hits, 1);
    assert_eq!(scan2.stats.cache_rebuilds, 0);

    // 3. 阈降至 128k -> tier_fingerprint 变化，强制重建且 200k 落入 long 档
    let p_128k = make_pricing(0.40, 128_000);
    let scan3 = scan_zcode_cached(
        &db_path,
        &window(),
        ScanCache::from(&cache_root).with_pricing(&p_128k),
        &token,
    )
    .unwrap();
    assert_eq!(scan3.stats.cache_rebuilds, 1);
    assert_eq!(scan3.stats.cache_hits, 0);
    let long_split = scan3
        .contribution
        .by_day
        .values()
        .find_map(|b| b.rate_splits.get("long"))
        .expect("200k input must be classified as long under 128k threshold");
    assert_eq!(long_split.input, 200_000);

    // 4. 仅调单价（threshold 仍 128k）-> tier_fingerprint 不变，直接命中缓存
    let p_128k_price_only = make_pricing(0.80, 128_000);
    let scan4 = scan_zcode_cached(
        &db_path,
        &window(),
        ScanCache::from(&cache_root).with_pricing(&p_128k_price_only),
        &token,
    )
    .unwrap();
    assert_eq!(scan4.stats.cache_hits, 1);
    assert_eq!(scan4.stats.cache_rebuilds, 0);

    fs::remove_dir_all(&root).ok();
}

/// C341: Codex / Claude JSONL / DSH 在目录权限 000 与 0444（metadata 返回 EACCES）下
/// 必须记录 io_errors > 0 且 cache_deletions == 0，权限恢复后直接命中旧缓存零重建。
#[cfg(unix)]
#[test]
fn c341_codex_claude_dsh_permission_000_and_0444_preserve_cache_without_deletions() {
    use crate::{scan_codex_cached_with_cancellation, scan_dsh_cached};
    use std::os::unix::fs::PermissionsExt;

    struct ModeGuard<'a>(&'a Path);
    impl Drop for ModeGuard<'_> {
        fn drop(&mut self) {
            let _ = fs::set_permissions(self.0, fs::Permissions::from_mode(0o755));
        }
    }

    let token = CancellationToken::new();

    for mode in [0o000_u32, 0o444_u32] {
        // 1. Claude JSONL
        let root = temp_root(&format!("c341-claude-{mode:o}"));
        let cache = root.join("cache");
        let sub = root.join("proj");
        fs::create_dir_all(&sub).unwrap();
        let line = json!({
            "type": "assistant",
            "timestamp": "2026-07-28T03:00:00.000Z",
            "message": {
                "id": "m-c341",
                "model": "claude-opus-5-5",
                "usage": { "input_tokens": 100, "output_tokens": 20 }
            }
        });
        fs::write(sub.join("s.jsonl"), format!("{line}\n")).unwrap();
        let cold = scan_claude_cached(&root, &window(), &cache, &token).unwrap();
        assert_eq!(cold.stats.cache_rebuilds, 1);

        fs::set_permissions(&sub, fs::Permissions::from_mode(mode)).unwrap();
        let guard = ModeGuard(&sub);
        let denied = scan_claude_cached(&root, &window(), &cache, &token).unwrap();
        assert!(denied.stats.io_errors > 0, "claude {mode:o} io_errors");
        assert_eq!(denied.stats.cache_deletions, 0, "claude {mode:o} deletions");
        drop(guard);

        let recovered = scan_claude_cached(&root, &window(), &cache, &token).unwrap();
        assert_eq!(recovered.stats.io_errors, 0);
        assert_eq!(recovered.stats.cache_rebuilds, 0);
        assert!(recovered.stats.cache_hits >= 1);
        let _ = fs::remove_dir_all(&root);

        // 2. Codex
        let root = temp_root(&format!("c341-codex-{mode:o}"));
        let cache = root.join("cache");
        let sessions = root.join("sessions");
        let sub = sessions.join("2026");
        fs::create_dir_all(&sub).unwrap();
        let codex_line = json!({
            "timestamp": "2026-07-28T03:00:00.000Z",
            "type": "event_msg",
            "payload": {
                "type": "token_count",
                "info": {
                    "last_token_usage": {
                        "input_tokens": 200,
                        "output_tokens": 40,
                        "cached_input_tokens": 0
                    }
                }
            }
        });
        fs::write(sub.join("rollout-c341.jsonl"), format!("{codex_line}\n")).unwrap();
        let roots = vec![sessions.clone()];
        let cold = scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
        assert_eq!(cold.stats.cache_rebuilds, 1);

        fs::set_permissions(&sub, fs::Permissions::from_mode(mode)).unwrap();
        let guard = ModeGuard(&sub);
        let denied =
            scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
        assert!(denied.stats.io_errors > 0, "codex {mode:o} io_errors");
        assert_eq!(denied.stats.cache_deletions, 0, "codex {mode:o} deletions");
        drop(guard);

        let recovered =
            scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
        assert_eq!(recovered.stats.io_errors, 0);
        assert_eq!(recovered.stats.cache_rebuilds, 0);
        assert!(recovered.stats.cache_hits >= 1);
        let _ = fs::remove_dir_all(&root);

        // 3. DSH
        let root = temp_root(&format!("c341-dsh-{mode:o}"));
        let cache = root.join("cache");
        let sub = root.join("ws");
        fs::create_dir_all(&sub).unwrap();
        let dsh_line = json!({
            "type": "message",
            "timestamp": "2026-07-28T03:00:00.000Z",
            "message": {
                "id": "d-c341",
                "role": "assistant",
                "model": "deepseek-flash",
                "usage": { "inputTokens": 150, "outputTokens": 30, "totalTokens": 180 }
            }
        });
        fs::write(sub.join("session.v4.jsonl"), format!("{dsh_line}\n")).unwrap();
        let cold = scan_dsh_cached(&root, &window(), &cache, &token).unwrap();
        assert_eq!(cold.stats.cache_rebuilds, 1);

        fs::set_permissions(&sub, fs::Permissions::from_mode(mode)).unwrap();
        let guard = ModeGuard(&sub);
        let denied = scan_dsh_cached(&root, &window(), &cache, &token).unwrap();
        assert!(denied.stats.io_errors > 0, "dsh {mode:o} io_errors");
        assert_eq!(denied.stats.cache_deletions, 0, "dsh {mode:o} deletions");
        drop(guard);

        let recovered = scan_dsh_cached(&root, &window(), &cache, &token).unwrap();
        assert_eq!(recovered.stats.io_errors, 0);
        assert_eq!(recovered.stats.cache_rebuilds, 0);
        assert!(recovered.stats.cache_hits >= 1);
        let _ = fs::remove_dir_all(&root);
    }
}

/// C341 (决策三): Codex 全 NotFound 早退与 5 组正常缓存回收边界。
#[test]
fn c341_codex_all_not_found_early_return_and_five_reclamation_scenarios() {
    use crate::scan_codex_cached_with_cancellation;
    let token = CancellationToken::new();
    let base = temp_root("c341-codex-reclaim");
    let cache = base.join("cache");
    let missing_root = base.join("never-existed-sessions");
    let store_path = ScanStore::path_for_tests(&cache);

    // 1. 从未使用（全部根与缓存库均 NotFound）-> 提前返回且不创建空缓存库
    let unused = scan_codex_cached_with_cancellation(
        std::slice::from_ref(&missing_root),
        &window(),
        &cache,
        &token,
    )
    .unwrap();
    assert!(!unused.found);
    assert_eq!(unused.stats.io_errors, 0);
    assert!(
        !store_path.exists(),
        "全 NotFound 早退不得创建空 scan-store-v1.sqlite"
    );

    // 构造一次冷扫写入缓存，再验证其余 4 组回收/重建场景
    let sessions = base.join("sessions");
    fs::create_dir_all(&sessions).unwrap();
    let rollout = sessions.join("rollout-only.jsonl");
    let codex_line = json!({
        "timestamp": "2026-07-28T03:00:00.000Z",
        "type": "event_msg",
        "payload": {
            "type": "token_count",
            "info": {
                "last_token_usage": {
                    "input_tokens": 300,
                    "output_tokens": 50,
                    "cached_input_tokens": 0
                }
            }
        }
    });
    fs::write(&rollout, format!("{codex_line}\n")).unwrap();
    let roots = vec![sessions.clone()];

    let cold = scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
    assert!(cold.found);
    assert_eq!(cold.stats.cache_rebuilds, 1);
    assert!(store_path.exists());
    assert_eq!(ScanStore::rows_for_tests(&cache).len(), 1);

    // 2. 移走最后会话（目录存在为空）-> 正常回收僵尸缓存
    fs::remove_file(&rollout).unwrap();
    let emptied = scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
    assert!(!emptied.found);
    assert_eq!(emptied.stats.cache_deletions, 1);
    assert!(ScanStore::rows_for_tests(&cache).is_empty());

    // 3. 重新写入后再移走整个根目录（缓存库已存在，所有根 NotFound）-> 不误早退，正常回收
    fs::write(&rollout, format!("{codex_line}\n")).unwrap();
    let rebuilt = scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
    assert_eq!(rebuilt.stats.cache_rebuilds, 1);
    assert_eq!(ScanStore::rows_for_tests(&cache).len(), 1);

    fs::remove_dir_all(&sessions).unwrap();
    let root_gone = scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
    assert!(!root_gone.found);
    assert_eq!(
        root_gone.stats.cache_deletions, 1,
        "已有缓存库时移除整根不得误早退，须回收旧缓存"
    );
    assert!(ScanStore::rows_for_tests(&cache).is_empty());

    // 4. 目录存在但为空（无残留、零错误）
    fs::create_dir_all(&sessions).unwrap();
    let empty_dir = scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
    assert!(!empty_dir.found);
    assert_eq!(empty_dir.stats.io_errors, 0);
    assert_eq!(empty_dir.stats.cache_deletions, 0);

    // 5. 恢复会话 -> 正常重建并恢复用量
    fs::write(&rollout, format!("{codex_line}\n")).unwrap();
    let restored = scan_codex_cached_with_cancellation(&roots, &window(), &cache, &token).unwrap();
    assert!(restored.found);
    assert_eq!(restored.stats.cache_rebuilds, 1);
    assert_eq!(restored.contribution.by_day["2026-07-28"].total, 350);

    let _ = fs::remove_dir_all(&base);
}
