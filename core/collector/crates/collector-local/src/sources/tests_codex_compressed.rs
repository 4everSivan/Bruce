//! C323: Codex 压缩会话 (`.jsonl.zst`) 与归档会话目录。

use super::codex::{codex_cache_path_for_tests, scan_codex_cached, scan_codex_cached_with_budget};
use super::codex_roots_with_archives;
use super::tests_cache::{temp_root, window};
use super::tests_dsh::zstd_raw_frame;
use crate::SourceScan;
use collector_runtime::CancellationToken;
use serde_json::json;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

fn session(seed: u64) -> String {
    (0..3)
        .map(|index| {
            let line = json!({
                "timestamp": format!("2026-07-28T0{index}:00:00Z"),
                "type": "event_msg",
                "payload": { "type": "token_count", "info": { "last_token_usage": {
                    "input_tokens": seed + index, "cached_input_tokens": 0, "output_tokens": 1
                } } }
            });
            format!("{line}\n")
        })
        .collect()
}

fn write(path: PathBuf, bytes: &[u8]) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, bytes).unwrap();
}

fn total(scan: &SourceScan) -> u64 {
    scan.contribution.by_day.values().map(|day| day.total).sum()
}

fn roots(home: &Path) -> Vec<PathBuf> {
    codex_roots_with_archives(vec![home.join("sessions")])
}

const NAME: &str = "rollout-2026-07-28T00-00-00-a.jsonl";

#[test]
fn compressed_and_archived_copies_count_once_like_the_plain_file() {
    let w = window();
    let plain = temp_root("codex-plain");
    write(
        plain.join("sessions/2026/07/28").join(NAME),
        session(10).as_bytes(),
    );
    let expected = scan_codex_cached(&roots(&plain), &w, &temp_root("codex-plain-cache"));
    assert_eq!(total(&expected), 10 + 11 + 12 + 3);

    let home = temp_root("codex-three-forms");
    let packed = zstd_raw_frame(session(10).as_bytes());
    let zst = format!("{NAME}.zst");
    write(
        home.join("sessions/2026/07/28").join(NAME),
        session(10).as_bytes(),
    );
    write(home.join("sessions/2026/07/28").join(&zst), &packed);
    write(home.join("archived_sessions").join(&zst), &packed);
    let scan = scan_codex_cached(&roots(&home), &w, &temp_root("codex-three-forms-cache"));
    assert_eq!(scan.contribution.by_day, expected.contribution.by_day);
    assert_eq!(scan.requests.rows.len(), expected.requests.rows.len());
    assert!(scan.diagnostic.is_none());
}

#[test]
fn compressed_only_sessions_are_counted_and_reused_from_cache() {
    let w = window();
    let home = temp_root("codex-compressed");
    let cache = temp_root("codex-compressed-cache");
    write(
        home.join("sessions/2026/07/28").join(format!("{NAME}.zst")),
        &zstd_raw_frame(session(10).as_bytes()),
    );
    write(
        home.join("archived_sessions/rollout-2026-07-28T00-00-00-b.jsonl.zst"),
        &zstd_raw_frame(session(20).as_bytes()),
    );
    let cold = scan_codex_cached(&roots(&home), &w, &cache);
    assert_eq!(total(&cold), (10 + 11 + 12 + 3) + (20 + 21 + 22 + 3));
    let warm = scan_codex_cached(&roots(&home), &w, &cache);
    assert_eq!(total(&warm), total(&cold));
    assert_eq!(warm.stats.cache_hits, 2);
    assert_eq!(warm.stats.bytes_read, 0, "未变化的压缩会话不得重新解压");
}

#[test]
fn a_damaged_compressed_session_only_skips_itself() {
    let w = window();
    let home = temp_root("codex-damaged");
    let day = home.join("sessions/2026/07/28");
    write(day.join(NAME), session(10).as_bytes());
    let packed = zstd_raw_frame(session(20).as_bytes());
    write(
        day.join("rollout-2026-07-28T00-00-00-b.jsonl.zst"),
        &packed[..packed.len() - 20],
    );
    write(
        day.join("rollout-2026-07-28T00-00-00-c.jsonl.zst"),
        b"garbage",
    );
    let scan = scan_codex_cached(&roots(&home), &w, &temp_root("codex-damaged-cache"));
    assert_eq!(total(&scan), 10 + 11 + 12 + 3);
    assert_eq!(scan.stats.io_errors, 2);
    assert!(scan.diagnostic.is_none(), "只作信息级说明, 不置 error");
    assert!(scan.notice.unwrap().contains("读取失败 2 个"));
}

#[test]
fn archive_roots_follow_sessions_roots_without_moving_the_cache() {
    let cache = Path::new("/cache");
    let base = vec![PathBuf::from("/h/.codex/sessions"), PathBuf::from("/other")];
    let with_archives = codex_roots_with_archives(base.clone());
    assert_eq!(
        with_archives[2..],
        [PathBuf::from("/h/.codex/archived_sessions")]
    );
    assert_eq!(
        codex_cache_path_for_tests(cache, &base),
        codex_cache_path_for_tests(cache, &with_archives)
    );
}

#[test]
fn an_exhausted_budget_defers_old_sessions_but_always_makes_progress() {
    let w = window();
    let home = temp_root("codex-budget");
    let cache = temp_root("codex-budget-cache");
    let day = home.join("sessions/2026/07/28");
    write(day.join(NAME), session(10).as_bytes());
    for (name, seed) in [("b", 20), ("c", 30), ("d", 40)] {
        write(
            day.join(format!("rollout-2026-07-28T00-00-00-{name}.jsonl.zst")),
            &zstd_raw_frame(session(seed).as_bytes()),
        );
    }
    let token = CancellationToken::new();
    let scan = || {
        scan_codex_cached_with_budget(&roots(&home), &w, &cache, &token, Duration::ZERO).unwrap()
    };
    let plain = 10 + 11 + 12 + 3;
    let first = scan();
    assert!(total(&first) > plain, "未压缩会话与至少一个压缩会话已计入");
    assert!(first.notice.unwrap().contains("待读取"));
    assert!(first.diagnostic.is_none());
    let mut previous = total(&scan());
    for _ in 0..3 {
        let next = total(&scan());
        assert!(next >= previous, "后续轮次只增不减");
        previous = next;
    }
    assert_eq!(previous, plain + (63 + 3) + (93 + 3) + (123 + 3));
    assert!(scan().notice.is_none(), "全部读完后不再提示");
}
