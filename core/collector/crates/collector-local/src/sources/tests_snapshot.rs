//! C317: 输入没有变化时直接取回上一轮的聚合结果, 有变化或结果不确定时重新聚合。

use super::tests_cache::{day_totals, fresh_claude, temp_root, window};
use super::tests_dsh::zstd_raw_frame;
use super::{
    scan_claude_cached, scan_codex_cached_with_cancellation, scan_dsh_cached,
    scan_kimi_tree_cached, SourceScan,
};
use crate::scan_store::ScanStore;
use crate::{RequestDemand, ScanCache};
use collector_domain::CollectionWindow;
use collector_runtime::CancellationToken;
use serde_json::json;
use std::fs;
use std::path::{Path, PathBuf};

/// 对一个来源核对快照的全部约定, 返回当前版本。`scan` 须指向同一份源数据与同一存储。
pub(super) fn assert_unchanged_source_reuses_its_snapshot(
    scan: impl Fn(RequestDemand<'_>) -> SourceScan,
) -> String {
    let full = scan(RequestDemand::All);
    let revision = full.requests.revision.clone().expect("干净的扫描须有版本");
    assert_eq!(full.requests.base, None, "全部行不带起点");

    for demand in [RequestDemand::Since(&revision), RequestDemand::Skip] {
        let reused = scan(demand);
        assert_eq!(reused.contribution, full.contribution);
        assert_eq!(
            (reused.found, reused.diagnostic, reused.notice),
            (full.found, full.diagnostic.clone(), full.notice.clone())
        );
        assert_eq!(reused.stats.json_lines_parsed, 0);
        assert_eq!(reused.stats.cache_rebuilds, 0);
        assert!(reused.requests.rows.is_empty());
        assert_eq!(reused.requests.truncated, full.requests.truncated);
        assert_eq!(reused.requests.revision.as_ref(), Some(&revision));
        assert_eq!(reused.requests.base.as_ref(), Some(&revision));
    }

    let replayed = scan(RequestDemand::Since("another-revision"));
    assert_eq!(replayed.contribution, full.contribution);
    assert_eq!(
        replayed.requests.rows, full.requests.rows,
        "版本对不上时给出全部行"
    );
    assert_eq!(replayed.requests.base, None);
    assert_eq!(replayed.requests.revision.as_ref(), Some(&revision));
    revision
}

fn claude_line(id: &str, minute: u32, input: u64) -> String {
    let line = json!({
        "type": "assistant",
        "timestamp": format!("2026-07-28T03:{minute:02}:00Z"),
        "message": {
            "id": id,
            "model": "claude-opus-5-5",
            "stop_reason": "end_turn",
            "usage": {"input_tokens": input, "output_tokens": 1}
        }
    });
    format!("{line}\n")
}

struct Claude {
    root: PathBuf,
    cache: PathBuf,
}

impl Claude {
    fn new(label: &str) -> Self {
        let root = temp_root(label);
        fs::create_dir_all(root.join("project")).unwrap();
        let cache = temp_root(&format!("{label}-cache"));
        Self { root, cache }
    }

    fn write(&self, name: &str, body: &str) -> PathBuf {
        let path = self.root.join("project").join(name);
        fs::write(&path, body).unwrap();
        path
    }

    fn scan_in(&self, window: &CollectionWindow, requests: RequestDemand<'_>) -> SourceScan {
        let cache = ScanCache {
            root: &self.cache,
            requests,
            pricing: crate::scan_store::default_pricing(),
        };
        scan_claude_cached(&self.root, window, cache, &CancellationToken::new()).unwrap()
    }

    fn scan(&self, requests: RequestDemand<'_>) -> SourceScan {
        self.scan_in(&window(), requests)
    }

    fn scan_afresh(&self) -> SourceScan {
        fresh_claude(&self.root, &window())
    }
}

/// `(名称, 变化后的逐日用量, 变化)`
type Change<'a> = (&'a str, [u64; 4], &'a dyn Fn());

#[test]
fn every_kind_of_change_replaces_the_snapshot() {
    let claude = Claude::new("snapshot-claude");
    let first = claude.write("a.jsonl", &claude_line("m1", 1, 10));
    claude.write("b.jsonl", &claude_line("m2", 2, 20));
    let mut seen = vec![assert_unchanged_source_reuses_its_snapshot(|requests| {
        claude.scan(requests)
    })];

    let changes: [Change<'_>; 5] = [
        ("追加", [60, 3, 0, 0], &|| {
            let body = claude_line("m1", 1, 10) + &claude_line("m3", 3, 30);
            fs::write(&first, body).unwrap();
        }),
        ("同长度改写", [61, 3, 0, 0], &|| {
            let body = claude_line("m1", 1, 11) + &claude_line("m3", 3, 30);
            fs::write(&first, body).unwrap();
        }),
        ("新增文件", [101, 4, 0, 0], &|| {
            claude.write("c.jsonl", &claude_line("m4", 4, 40));
        }),
        ("改名", [101, 4, 0, 0], &|| {
            let renamed = first.with_file_name("z.jsonl");
            fs::rename(&first, renamed).unwrap();
        }),
        ("删除", [81, 3, 0, 0], &|| {
            fs::remove_file(first.with_file_name("b.jsonl")).unwrap();
        }),
    ];
    for (name, expected, change) in changes {
        change();
        let stale = seen.last().unwrap().clone();
        let scan = claude.scan(RequestDemand::Since(&stale));
        assert_eq!(day_totals(&scan), [("2026-07-28", expected)], "{name}");
        assert_eq!(
            scan.contribution,
            claude.scan_afresh().contribution,
            "{name}"
        );
        assert_eq!(scan.requests.base, None, "{name}: 须给出全部行");
        let revision =
            assert_unchanged_source_reuses_its_snapshot(|requests| claude.scan(requests));
        assert!(!seen.contains(&revision), "{name}: 版本必须变化");
        seen.push(revision);
    }
}

/// 跨日、改窗口长度与切换时区都会改变聚合结果, 不得取回旧结果。
#[test]
fn snapshot_follows_the_collection_window() {
    let claude = Claude::new("snapshot-window");
    claude.write("a.jsonl", &claude_line("m1", 1, 10));
    let at = |now: &str, timezone: &str, days: u32| {
        let context = json!({"now": now, "timezone": timezone, "days": days});
        CollectionWindow::from_context(context.as_object().unwrap()).unwrap()
    };
    let noon = "2026-07-28T12:00:00+08:00";
    let base = claude.scan_in(&at(noon, "Asia/Shanghai", 3), RequestDemand::Skip);
    let later = at("2026-07-28T18:30:00+08:00", "Asia/Shanghai", 3);
    let reused = claude.scan_in(&later, RequestDemand::Skip);
    assert_eq!(reused.contribution, base.contribution);
    assert!(reused.requests.base.is_some(), "同一天内取回上一轮结果");

    for changed in [
        at("2026-07-29T00:10:00+08:00", "Asia/Shanghai", 3),
        at(noon, "Asia/Shanghai", 4),
        at(noon, "America/New_York", 3),
    ] {
        let scan = claude.scan_in(&changed, RequestDemand::Skip);
        assert!(scan.requests.base.is_none(), "窗口变化后须重新聚合");
        assert_eq!(
            scan.contribution,
            fresh_claude(&claude.root, &changed).contribution
        );
    }
}

/// 有文件读不到时结果不完整: 不标版本也不留快照, 恢复可读后立即补上。
#[cfg(unix)]
#[test]
fn incomplete_scan_is_never_remembered() {
    use std::os::unix::fs::PermissionsExt;

    let claude = Claude::new("snapshot-unreadable");
    claude.write("a.jsonl", &claude_line("m1", 1, 10));
    let locked = claude.write("b.jsonl", &claude_line("m2", 2, 20));
    fs::set_permissions(&locked, fs::Permissions::from_mode(0o000)).unwrap();
    if fs::File::open(&locked).is_ok() {
        return; // root 不受权限限制, 无法构造。
    }
    for _ in 0..2 {
        let scan = claude.scan(RequestDemand::Skip);
        assert_eq!(scan.stats.io_errors, 1, "每轮都要重试");
        assert_eq!(scan.requests.revision, None);
    }
    fs::set_permissions(&locked, fs::Permissions::from_mode(0o600)).unwrap();
    let recovered = claude.scan(RequestDemand::Skip);
    assert_eq!(recovered.contribution, claude.scan_afresh().contribution);
    assert!(recovered.requests.revision.is_some());
}

/// 快照损坏时按没有快照处理, 由文件条目重新聚合。
#[test]
fn damaged_snapshot_falls_back_to_file_entries() {
    let claude = Claude::new("snapshot-damaged");
    claude.write("a.jsonl", &claude_line("m1", 1, 10));
    let revision = claude.scan(RequestDemand::All).requests.revision.unwrap();
    for damaged in [&b""[..], b"{", b"{\"found\":true}"] {
        let changed = ScanStore::execute_for_tests(
            &claude.cache,
            "UPDATE snapshot SET payload = ?1",
            damaged,
        );
        assert_eq!(changed, 1);
        let scan = claude.scan(RequestDemand::Since(&revision));
        assert_eq!(scan.contribution, claude.scan_afresh().contribution);
        assert_eq!(scan.requests.rows.len(), 1);
        assert_eq!(
            (scan.stats.cache_hits, scan.stats.json_lines_parsed),
            (1, 0)
        );
    }
}

/// 存储目录不可写时照常得到完整结果, 只是没有缓存可用。
#[test]
fn unusable_store_still_yields_complete_results() {
    let mut claude = Claude::new("snapshot-no-store");
    claude.write("a.jsonl", &claude_line("m1", 1, 10));
    let blocker = claude.cache.join("occupied");
    fs::write(&blocker, b"a file, not a directory").unwrap();
    claude.cache = blocker;
    for _ in 0..2 {
        let scan = claude.scan(RequestDemand::All);
        assert_eq!(scan.contribution, claude.scan_afresh().contribution);
        assert_eq!(scan.requests.rows.len(), 1);
    }
}

#[test]
fn kimi_codex_and_dsh_reuse_their_snapshots() {
    let root = temp_root("snapshot-sources");
    let cache = temp_root("snapshot-sources-cache");
    let token = CancellationToken::new();
    let write = |relative: &str, bytes: &[u8]| {
        let path = root.join(relative);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, bytes).unwrap();
    };
    let kimi = json!({
        "type": "usage.record", "time": 1_785_211_200_000_i64, "model": "kimi-k2",
        "usage": {"inputOther": 3, "output": 1}
    });
    write("kimi/a.jsonl", format!("{kimi}\n").as_bytes());
    let codex = |input: u64| {
        let line = json!({
            "timestamp": "2026-07-28T04:00:00Z", "type": "event_msg",
            "payload": {"type": "token_count", "info": {"last_token_usage": {
                "input_tokens": input, "cached_input_tokens": 0, "output_tokens": 1
            }}}
        });
        format!("{line}\n")
    };
    let day = "codex/2026/07/28/rollout-2026-07-28T00-00-00";
    write(&format!("{day}-a.jsonl"), codex(10).as_bytes());
    write(
        &format!("{day}-b.jsonl.zst"),
        &zstd_raw_frame(codex(20).as_bytes()),
    );
    let dsh = json!({
        "type": "message", "timestamp": 1_785_211_200_000_i64,
        "message": {"id": "m-1", "role": "assistant", "model": "deepseek-flash",
            "usage": {"inputTokens": 10, "outputTokens": 2, "totalTokens": 12}}
    });
    write("dsh/w/s/session.v4.jsonl", format!("{dsh}\n").as_bytes());

    fn at<'a>(root: &'a Path, requests: RequestDemand<'a>) -> ScanCache<'a> {
        ScanCache {
            root,
            requests,
            pricing: crate::scan_store::default_pricing(),
        }
    }
    let codex_roots = [root.join("codex")];
    let revisions = [
        assert_unchanged_source_reuses_its_snapshot(|requests| {
            let cache = at(&cache, requests);
            scan_kimi_tree_cached(&root.join("kimi"), &window(), cache, &token).unwrap()
        }),
        assert_unchanged_source_reuses_its_snapshot(|requests| {
            scan_codex_cached_with_cancellation(
                &codex_roots,
                &window(),
                at(&cache, requests),
                &token,
            )
            .unwrap()
        }),
        assert_unchanged_source_reuses_its_snapshot(|requests| {
            scan_dsh_cached(&root.join("dsh"), &window(), at(&cache, requests), &token).unwrap()
        }),
    ];
    assert!(revisions[0] != revisions[1] && revisions[1] != revisions[2]);
}
