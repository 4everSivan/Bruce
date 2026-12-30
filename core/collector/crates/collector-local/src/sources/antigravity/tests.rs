use super::*;
use crate::RequestDemand;
use serde_json::json;
use std::time::{SystemTime, UNIX_EPOCH};

fn temp_dir(name: &str) -> PathBuf {
    let path = std::env::temp_dir().join(format!(
        "bruce-antigravity-{name}-{}-{}",
        std::process::id(),
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos()
    ));
    let _ = fs::remove_dir_all(&path);
    fs::create_dir_all(&path).unwrap();
    path
}

fn window() -> CollectionWindow {
    let context = json!({
        "now": "2026-11-19T12:00:00Z",
        "timezone": "UTC",
        "days": 2
    });
    CollectionWindow::from_context(context.as_object().unwrap()).unwrap()
}

fn write_transcript(root: &Path, session: &str, rows: &[Value]) -> PathBuf {
    let path = root.join(session).join(TRANSCRIPT_RELATIVE);
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    let mut body = String::new();
    for row in rows {
        body.push_str(&serde_json::to_string(row).unwrap());
        body.push('\n');
    }
    fs::write(&path, body).unwrap();
    path
}

fn planner(step: u64, input: u64, output: u64, cache_read: u64) -> Value {
    json!({
        "step_index": step,
        "type": "PLANNER_RESPONSE",
        "status": "DONE",
        "created_at": "2026-11-19T10:00:00Z",
        "input_tokens": input,
        "output_tokens": output,
        "cache_read_tokens": cache_read
    })
}

#[test]
fn token_semantics_and_model_inheritance() {
    let root = temp_dir("tokens");
    let cache = temp_dir("tokens-cache");
    write_transcript(
        &root,
        "session-a",
        &[
            json!({
                "step_index": 0,
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-19T09:59:00Z",
                "content": "Model Selection` from None to Gemini 3.6 Flash (High). No need to comment."
            }),
            planner(1, 100, 5, 20),
        ],
    );
    let scan = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    let bucket = scan.contribution.by_day.values().next().unwrap();
    assert_eq!(bucket.input, 100, "input excludes cache");
    assert_eq!(bucket.cache_read, 20);
    assert_eq!(bucket.output, 5);
    assert_eq!(bucket.total, 125);
    assert_eq!(scan.contribution.models_today[0].model, "gemini-3.6-flash");
    assert_eq!(scan.stats.usage_records, 1);
    assert_eq!(scan.requests.rows.len(), 1);
    let request = &scan.requests.rows[0];
    assert_eq!(request.key.len(), 32);
    assert_eq!(
        request.provider_id, None,
        "Antigravity has no provider metadata and must not invent one"
    );
    assert_eq!(request.model.as_deref(), Some("gemini-3.6-flash"));
    assert_eq!(
        request.raw_model.as_deref(),
        Some("Gemini 3.6 Flash (High)")
    );
    assert_eq!(
        (request.input, request.output, request.cache_read),
        (100, 5, 20)
    );
    let _ = fs::remove_dir_all(root);
    let _ = fs::remove_dir_all(cache);
}

#[test]
fn orchestrator_rows_keep_raw_label_without_pricing_guess() {
    let root = temp_dir("orchestrator-label");
    let cache = temp_dir("orchestrator-label-cache");
    write_transcript(
        &root,
        "session-o",
        &[
            json!({
                "step_index": 0,
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-19T09:59:00Z",
                "content": "Model Selection` from None to Orchestrator (Neon)."
            }),
            planner(1, 100, 5, 0),
        ],
    );
    let scan = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(
        scan.contribution.models_today[0].model, "Orchestrator (Neon)",
        "模型用量不得落回 unknown"
    );
    assert_eq!(scan.requests.rows.len(), 1);
    assert_eq!(
        scan.requests.rows[0].model.as_deref(),
        Some("Orchestrator (Neon)")
    );
    assert_eq!(
        scan.requests.rows[0].raw_model.as_deref(),
        Some("Orchestrator (Neon)")
    );
    let _ = fs::remove_dir_all(root);
    let _ = fs::remove_dir_all(cache);
}

#[test]
fn same_step_last_write_wins_and_cache_is_warm() {
    let root = temp_dir("rewrite");
    let cache = temp_dir("rewrite-cache");
    write_transcript(
        &root,
        "session-b",
        &[
            json!({
                "step_index": 0,
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-19T09:59:00Z",
                "content": "Model Selection` from None to Gemini 4 Pro (Low)."
            }),
            planner(1, 10, 1, 0),
            planner(1, 10, 9, 0),
        ],
    );
    let first = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(first.contribution.by_day.values().next().unwrap().output, 9);
    let second = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(first.contribution, second.contribution);
    assert!(second.stats.cache_hits > 0);
    assert_eq!(second.stats.json_lines_parsed, 0);
    assert_eq!(second.contribution.models_today[0].model, "gemini-4-pro");
    let _ = fs::remove_dir_all(root);
    let _ = fs::remove_dir_all(cache);
}

#[test]
fn cli_without_tokens_is_visible_not_error() {
    let root = temp_dir("cli");
    let cache = temp_dir("cli-cache");
    write_transcript(
        &root,
        "session-c",
        &[json!({
            "step_index": 1,
            "type": "PLANNER_RESPONSE",
            "status": "DONE",
            "created_at": "2026-11-19T10:00:00Z"
        })],
    );
    let scan = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert!(scan.found);
    assert!(scan.diagnostic.is_none());
    assert!(scan.contribution.by_day.is_empty());
    assert!(scan.notice.unwrap_or_default().contains("未记录 Token"));
    let _ = fs::remove_dir_all(root);
    let _ = fs::remove_dir_all(cache);
}

#[test]
fn duplicate_roots_merge_steps_once() {
    let cli = temp_dir("dual-cli");
    let ide = temp_dir("dual-ide");
    let cache = temp_dir("dual-cache");
    write_transcript(
        &cli,
        "session-d",
        &[
            json!({
                "step_index": 0,
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-19T09:59:00Z",
                "content": "Model Selection` from None to Gemini 3.6 Flash (High)."
            }),
            planner(1, 10, 1, 0),
        ],
    );
    write_transcript(
        &ide,
        "session-d",
        &[
            json!({
                "step_index": 0,
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-19T09:59:00Z",
                "content": "Model Selection` from None to Gemini 3.6 Flash (High)."
            }),
            planner(1, 10, 1, 0),
            planner(2, 20, 2, 0),
        ],
    );
    let scan = scan_antigravity_cached(
        &[cli.clone(), ide.clone()],
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    let bucket = scan.contribution.by_day.values().next().unwrap();
    assert_eq!(bucket.input, 30, "step 1 counted once + step 2");
    assert_eq!(bucket.output, 3);
    assert_eq!(scan.stats.duplicate_session_groups, 1);
    assert!(scan.notice.unwrap_or_default().contains("多根"));
    let _ = fs::remove_dir_all(cli);
    let _ = fs::remove_dir_all(ide);
    let _ = fs::remove_dir_all(cache);
}

fn encode_varint(mut value: u64) -> Vec<u8> {
    let mut bytes = Vec::new();
    loop {
        let byte = (value & 0x7f) as u8;
        value >>= 7;
        if value == 0 {
            bytes.push(byte);
            return bytes;
        }
        bytes.push(byte | 0x80);
    }
}

fn encode_varint_field(field: u64, value: u64) -> Vec<u8> {
    let mut bytes = encode_varint(field << 3);
    bytes.extend(encode_varint(value));
    bytes
}

fn encode_bytes_field(field: u64, payload: &[u8]) -> Vec<u8> {
    let mut bytes = encode_varint((field << 3) | 2);
    bytes.extend(encode_varint(payload.len() as u64));
    bytes.extend_from_slice(payload);
    bytes
}

fn duration(seconds: u64, nanos: u64) -> Vec<u8> {
    let mut bytes = encode_varint_field(1, seconds);
    bytes.extend(encode_varint_field(2, nanos));
    bytes
}

#[test]
fn native_timing_decodes_duration_fields() {
    let mut response = encode_bytes_field(11, &duration(1, 0));
    response.extend(encode_bytes_field(12, &duration(1, 500_000_000)));
    let generation = encode_bytes_field(1, &response);
    let timing = timing_from_generation(&generation).unwrap();
    assert_eq!(timing.first_token_ms, 1_000);
    assert_eq!(timing.latency_ms, 2_500);
    let metadata = encode_bytes_field(20, &encode_varint_field(3, 7));
    assert_eq!(step_generation(&metadata), Some(7));
}

#[test]
fn native_timing_reads_the_session_database() {
    let dir = temp_dir("native-timing");
    let path = dir.join("session.db");
    let connection = rusqlite::Connection::open(&path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);
             CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);",
        )
        .unwrap();
    let metadata = encode_bytes_field(20, &encode_varint_field(3, 7));
    let mut response = encode_bytes_field(11, &duration(0, 800_000_000));
    response.extend(encode_bytes_field(12, &duration(1, 200_000_000)));
    let data = encode_bytes_field(1, &response);
    connection
        .execute(
            "INSERT INTO steps (idx, metadata) VALUES (5, ?1)",
            rusqlite::params![metadata],
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO gen_metadata (idx, data) VALUES (7, ?1)",
            rusqlite::params![data],
        )
        .unwrap();
    drop(connection);
    let timings = read_native_timing(&path, &[5, 6], &CancellationToken::new()).unwrap();
    assert_eq!(timings.len(), 1);
    let timing = timings.get(&5).unwrap();
    assert_eq!(timing.first_token_ms, 800);
    assert_eq!(timing.latency_ms, 2_000);
    let _ = fs::remove_dir_all(dir);
}

#[test]
fn native_timing_cache_survives_unreadable_database() {
    let dir = temp_dir("native-timing-cache");
    let cache = temp_dir("native-timing-cache-dir");
    let path = dir.join("session.db");
    let connection = rusqlite::Connection::open(&path).unwrap();
    connection
        .execute_batch(
            "CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);
             CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);",
        )
        .unwrap();
    let metadata = encode_bytes_field(20, &encode_varint_field(3, 7));
    let mut response = encode_bytes_field(11, &duration(0, 800_000_000));
    response.extend(encode_bytes_field(12, &duration(1, 200_000_000)));
    let data = encode_bytes_field(1, &response);
    connection
        .execute(
            "INSERT INTO steps (idx, metadata) VALUES (5, ?1)",
            rusqlite::params![metadata],
        )
        .unwrap();
    connection
        .execute(
            "INSERT INTO gen_metadata (idx, data) VALUES (7, ?1)",
            rusqlite::params![data],
        )
        .unwrap();
    drop(connection);
    let token = CancellationToken::new();
    let read = || {
        let mut stats = ScanStats::default();
        let mut store = ScanStore::open(&cache, &mut stats);
        let timing = read_native_timing_cached(&path, &[5], &mut store, &token).unwrap();
        store.finish(&token, &mut stats).unwrap();
        assert_eq!((stats.io_errors, stats.cache_corruptions), (0, 0));
        timing
    };
    let first = read();
    assert_eq!(first.get(&5).copied().flatten().unwrap().latency_ms, 2_000);
    assert_eq!(
        ScanStore::rows_for_tests(&cache).len(),
        1,
        "timing must be persisted"
    );
    fs::remove_file(&path).unwrap();
    let cached = read();
    assert_eq!(
        cached
            .get(&5)
            .copied()
            .flatten()
            .map(|t| (t.latency_ms, t.first_token_ms)),
        Some((2_000, 800)),
        "unreadable native database keeps cached timing"
    );
    let _ = fs::remove_dir_all(dir);
    let _ = fs::remove_dir_all(cache);
}

#[test]
fn model_selection_parser_is_bounded() {
    assert_eq!(
        model_selection("Model Selection` from None to Gemini 3.8 Flash (High). No need"),
        Some("Gemini 3.8 Flash (High)".to_owned())
    );
    assert_eq!(
        normalize_model("Gemini 3.8 Flash (High)"),
        Some("gemini-3.8-flash".to_owned())
    );
    assert_eq!(normalize_model("Orchestrator Carbon"), None);
    assert_eq!(normalize_model("gemini-api"), None);
}
fn window_with_timezone(timezone: &str) -> CollectionWindow {
    let context = json!({
        "now": "2026-11-19T12:00:00Z",
        "timezone": timezone,
        "days": 2
    });
    CollectionWindow::from_context(context.as_object().unwrap()).unwrap()
}

/// C258: 双根只安装一方时，缺席根的 NotFound 不得计入 io_errors 或弹出读取失败提示。
#[test]
fn missing_secondary_root_is_silent() {
    let root = temp_dir("single-root");
    let cache = temp_dir("single-root-cache");
    write_transcript(&root, "session-a", &[planner(1, 100, 0, 0)]);
    let missing = root.parent().unwrap().join("antigravity-not-installed");
    let roots = vec![root.clone(), missing];
    let scan =
        scan_antigravity_cached(&roots, &window(), &cache, &CancellationToken::new()).unwrap();
    assert_eq!(scan.stats.io_errors, 0, "缺席根不是读取失败");
    assert!(
        !scan
            .notice
            .as_deref()
            .unwrap_or_default()
            .contains("读取失败"),
        "不得弹出假失败提示: {:?}",
        scan.notice
    );
    let _ = fs::remove_dir_all(root);
}

/// C258: 未 DONE 的 PLANNER_RESPONSE 不算「已完成响应」，不得触发「未记录 Token」提示。
#[test]
fn non_done_planner_is_not_counted_as_completed() {
    let root = temp_dir("non-done");
    let cache = temp_dir("non-done-cache");
    write_transcript(
        &root,
        "session-a",
        &[
            planner(1, 100, 0, 0),
            json!({
                "step_index": 2,
                "type": "PLANNER_RESPONSE",
                "status": "RUNNING",
                "created_at": "2026-11-19T10:05:00Z",
                "input_tokens": 0,
                "output_tokens": 0
            }),
        ],
    );
    let scan = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert!(
        !scan
            .notice
            .as_deref()
            .unwrap_or_default()
            .contains("未记录 Token"),
        "进行中的响应不得被当成缺 Token 的完成响应: {:?}",
        scan.notice
    );
    let _ = fs::remove_dir_all(root);
}

/// C258: 空行不是畸形行。
#[test]
fn blank_lines_are_not_malformed() {
    let root = temp_dir("blank-lines");
    let cache = temp_dir("blank-lines-cache");
    let transcript = write_transcript(&root, "session-a", &[planner(1, 100, 0, 0)]);
    let mut body = fs::read_to_string(&transcript).unwrap();
    body.push_str("\n\n");
    fs::write(&transcript, body).unwrap();
    let scan = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(scan.stats.malformed_lines, 0, "空行不得计为畸形行");
    let _ = fs::remove_dir_all(root);
}

/// C258: 时区进入缓存身份，切换时区必须整体重建而不是复用旧日期归类。
#[test]
fn timezone_change_invalidates_the_cache() {
    let root = temp_dir("timezone-cache");
    let cache = temp_dir("timezone-cache-root");
    write_transcript(&root, "session-a", &[planner(1, 100, 0, 0)]);
    let first = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(first.stats.cache_rebuilds, 1);
    let second = scan_antigravity_cached(
        std::slice::from_ref(&root),
        &window_with_timezone("Asia/Shanghai"),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(second.stats.cache_hits, 0, "切时区不得命中旧条目");
    assert_eq!(second.stats.cache_rebuilds, 1, "切时区必须整体重建");
    let _ = fs::remove_dir_all(root);
}

/// C317: 会话没有变化时取回上一轮聚合结果; 追加一步后重新聚合。
#[test]
fn unchanged_sessions_reuse_the_snapshot() {
    let root = temp_dir("snapshot");
    let cache = temp_dir("snapshot-cache");
    let scan = |requests: RequestDemand<'_>| {
        scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            ScanCache {
                root: &cache,
                requests,
                pricing: crate::scan_store::default_pricing(),
            },
            &CancellationToken::new(),
        )
        .unwrap()
    };
    let check = super::super::tests_snapshot::assert_unchanged_source_reuses_its_snapshot;
    write_transcript(&root, "session-a", &[planner(1, 100, 5, 0)]);
    let first = check(scan);
    write_transcript(
        &root,
        "session-a",
        &[planner(1, 100, 5, 0), planner(2, 30, 5, 0)],
    );
    let appended = scan(RequestDemand::Since(&first));
    assert_eq!(appended.requests.rows.len(), 2);
    assert_eq!(appended.contribution.by_day["2026-11-19"].total, 140);
    assert_ne!(check(scan), first);
    let _ = fs::remove_dir_all(root);
    let _ = fs::remove_dir_all(cache);
}

/// C258: 超过 30 天且不再被引用的条目由 GC 清理。
#[test]
fn stale_entries_are_collected() {
    let root = temp_dir("gc-root");
    let cache = temp_dir("gc-cache");
    let scan = || {
        scan_antigravity_cached(
            std::slice::from_ref(&root),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap()
    };
    let transcript = write_transcript(&root, "session-a", &[planner(1, 100, 0, 0)]);
    assert_eq!(scan().stats.cache_rebuilds, 1);
    fs::remove_file(transcript).unwrap();
    assert_eq!(scan().stats.cache_deletions, 0, "未过期的条目保留");
    assert_eq!(ScanStore::rows_for_tests(&cache).len(), 1);
    let aged = (now_millis() - 40 * 24 * 3600 * 1000).to_string();
    ScanStore::execute_for_tests(
        &cache,
        "UPDATE file SET written_at = CAST(CAST(?1 AS TEXT) AS INTEGER)",
        aged.as_bytes(),
    );
    assert_eq!(scan().stats.cache_deletions, 1);
    assert!(
        ScanStore::rows_for_tests(&cache).is_empty(),
        "过期条目应被清理"
    );
    let _ = fs::remove_dir_all(root);
}

/// C341: Antigravity 子目录权限 000 / 0444 不得静默吞为 files_skipped（必须记 io_errors > 0），
/// 且 29 天 / 31 天 written_at 三类对照（可见、正常移走、刚失权不可判定）同时保护 scope 与 TIMING_SCOPE。
#[cfg(unix)]
#[test]
fn c341_antigravity_permission_errors_not_swallowed_and_stale_eviction_matrix() {
    use std::os::unix::fs::PermissionsExt;

    struct ModeGuard<'a>(&'a Path);
    impl Drop for ModeGuard<'_> {
        fn drop(&mut self) {
            let _ = fs::set_permissions(self.0, fs::Permissions::from_mode(0o755));
        }
    }

    let make_native_db = |app_root: &Path, session_id: &str| {
        let dir = app_root.join("conversations");
        fs::create_dir_all(&dir).unwrap();
        let db = dir.join(format!("{session_id}.db"));
        let conn = rusqlite::Connection::open(&db).unwrap();
        conn.execute_batch(
            "CREATE TABLE steps (idx INTEGER, metadata TEXT);
             INSERT INTO steps VALUES (1, '{\"startTime\":\"2026-11-19T08:00:00Z\",\"endTime\":\"2026-11-19T08:00:02Z\"}');",
        )
        .unwrap();
        db
    };

    let age_store = |cache: &Path, days: i64| {
        let aged = (now_millis() - days * 24 * 3600 * 1000).to_string();
        ScanStore::execute_for_tests(
            cache,
            "UPDATE file SET written_at = CAST(CAST(?1 AS TEXT) AS INTEGER)",
            aged.as_bytes(),
        );
    };

    // 1. 权限 000 与 0444 对照：不静默吞错，不删 31 天 written_at 条目（含 TIMING_SCOPE）
    for mode in [0o000_u32, 0o444_u32] {
        let app = temp_dir(&format!("c341-ag-perm-{mode:o}"));
        let brain = app.join("brain");
        let cache = temp_dir(&format!("c341-ag-perm-cache-{mode:o}"));
        let _transcript = write_transcript(&brain, "session-a", &[planner(1, 100, 10, 0)]);
        let _native_db = make_native_db(&app, "session-a");

        let cold = scan_antigravity_cached(
            std::slice::from_ref(&brain),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(cold.stats.io_errors, 0);
        assert_eq!(cold.stats.cache_rebuilds, 1);
        let rows_before = ScanStore::rows_for_tests(&cache);
        assert!(
            rows_before.iter().any(|(s, ..)| s == TIMING_SCOPE),
            "冷扫须写入 TIMING_SCOPE 缓存"
        );
        assert!(
            rows_before
                .iter()
                .any(|(s, ..)| s.starts_with("antigravity:")),
            "冷扫须写入 transcript 缓存"
        );

        // 将所有缓存条目 written_at 设为 31 天前，然后令会话子目录失权
        age_store(&cache, 31);
        let session_dir = brain.join("session-a");
        fs::set_permissions(&session_dir, fs::Permissions::from_mode(mode)).unwrap();
        let _guard = ModeGuard(&session_dir);

        let denied = scan_antigravity_cached(
            std::slice::from_ref(&brain),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert!(
            denied.stats.io_errors > 0,
            "mode {mode:o} 下不得静默吞错 (io_errors={})",
            denied.stats.io_errors
        );
        assert_eq!(
            denied.stats.files_skipped, 0,
            "mode {mode:o} 下权限拒绝不得归为 files_skipped"
        );
        assert_eq!(
            denied.stats.cache_deletions, 0,
            "mode {mode:o} 下 31 天不可判定条目刚失权当轮不得误删"
        );
        let rows_after_denied = ScanStore::rows_for_tests(&cache);
        assert_eq!(
            rows_after_denied.len(),
            rows_before.len(),
            "mode {mode:o} 下 scope 与 TIMING_SCOPE 均须完整保留"
        );

        // 恢复权限后应直接命中旧缓存零重建
        drop(_guard);
        let recovered = scan_antigravity_cached(
            std::slice::from_ref(&brain),
            &window(),
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(recovered.stats.io_errors, 0);
        assert_eq!(recovered.stats.cache_rebuilds, 0);
        assert!(recovered.stats.cache_hits >= 1);

        let _ = fs::remove_dir_all(&app);
        let _ = fs::remove_dir_all(&cache);
    }

    // 2. 29 天 vs 31 天 written_at：可见不删、正常移走 29 天不删 / 31 天删（含 TIMING_SCOPE）
    let app = temp_dir("c341-ag-age");
    let brain = app.join("brain");
    let cache = temp_dir("c341-ag-age-cache");
    let transcript = write_transcript(&brain, "session-b", &[planner(1, 100, 10, 0)]);
    let native_db = make_native_db(&app, "session-b");
    let _ = scan_antigravity_cached(
        std::slice::from_ref(&brain),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();

    // 31 天仍可见 -> 不删
    age_store(&cache, 31);
    let visible_31 = scan_antigravity_cached(
        std::slice::from_ref(&brain),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(visible_31.stats.cache_deletions, 0);
    assert_eq!(ScanStore::rows_for_tests(&cache).len(), 2);

    // 正常移走 + 29 天 -> 不删
    fs::remove_file(&transcript).unwrap();
    fs::remove_file(&native_db).unwrap();
    age_store(&cache, 29);
    let removed_29 = scan_antigravity_cached(
        std::slice::from_ref(&brain),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(removed_29.stats.io_errors, 0);
    assert_eq!(removed_29.stats.cache_deletions, 0);
    assert_eq!(ScanStore::rows_for_tests(&cache).len(), 2);

    // 正常移走 + 31 天 -> scope 与 TIMING_SCOPE 一并清理
    age_store(&cache, 31);
    let removed_31 = scan_antigravity_cached(
        std::slice::from_ref(&brain),
        &window(),
        &cache,
        &CancellationToken::new(),
    )
    .unwrap();
    assert_eq!(removed_31.stats.io_errors, 0);
    assert_eq!(removed_31.stats.cache_deletions, 1);
    assert!(
        ScanStore::rows_for_tests(&cache).is_empty(),
        "正常移走且满 31 天后 scope 与 TIMING_SCOPE 均应清理"
    );

    // 3. R10 (P1-01): 目录可枚举但 transcript 文件失权 (000) 叠加切换时区时，
    //    29 天与 31 天的 scope 与 TIMING_SCOPE 均须完整保留，恢复权限后合法复用。
    for age_days in [29_i64, 31_i64] {
        let app = temp_dir(&format!("c341-r10-file000-{age_days}"));
        let brain = app.join("brain");
        let cache = temp_dir(&format!("c341-r10-file000-cache-{age_days}"));
        let transcript = write_transcript(&brain, "session-r10", &[planner(1, 100, 10, 0)]);
        let _native_db = make_native_db(&app, "session-r10");

        let utc_ctx: serde_json::Map<String, Value> = serde_json::from_value(json!({
            "now": "2026-07-28T12:00:00Z",
            "timezone": "UTC",
            "days": 3
        }))
        .unwrap();
        let utc_window = CollectionWindow::from_context(&utc_ctx).unwrap();
        let _ = scan_antigravity_cached(
            std::slice::from_ref(&brain),
            &utc_window,
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(ScanStore::rows_for_tests(&cache).len(), 2);

        age_store(&cache, age_days);
        fs::set_permissions(&transcript, fs::Permissions::from_mode(0o000)).unwrap();
        let _guard = ModeGuard(&transcript);

        let taipei_ctx: serde_json::Map<String, Value> = serde_json::from_value(json!({
            "now": "2026-07-28T20:00:00+08:00",
            "timezone": "Asia/Taipei",
            "days": 3
        }))
        .unwrap();
        let taipei_window = CollectionWindow::from_context(&taipei_ctx).unwrap();
        let denied = scan_antigravity_cached(
            std::slice::from_ref(&brain),
            &taipei_window,
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert!(
            denied.stats.io_errors > 0,
            "R10 {age_days}d 必须记录 io_errors"
        );
        assert_eq!(denied.stats.cache_deletions, 0);
        assert_eq!(
            ScanStore::rows_for_tests(&cache).len(),
            2,
            "R10 {age_days}d 文件失权叠加切区不得删除 scope 或 TIMING_SCOPE"
        );

        drop(_guard);
        let recovered = scan_antigravity_cached(
            std::slice::from_ref(&brain),
            &taipei_window,
            &cache,
            &CancellationToken::new(),
        )
        .unwrap();
        assert_eq!(recovered.stats.io_errors, 0);
        assert!(recovered.found);
        assert_eq!(ScanStore::rows_for_tests(&cache).len(), 2);

        let _ = fs::remove_dir_all(&app);
        let _ = fs::remove_dir_all(&cache);
    }

    let _ = fs::remove_dir_all(&app);
    let _ = fs::remove_dir_all(&cache);
}
