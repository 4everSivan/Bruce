//! C316: ZCode 请求行续读。每一步都把续读结果并入「请求日志」, 与一次全量读取逐行比较。

use super::scan_zcode_cached;
use super::tests_cache::{temp_root, window};
use crate::{RequestDemand, ScanCache};
use collector_domain::{RequestRecord, RequestRows};
use collector_runtime::CancellationToken;
use rusqlite::Connection;
use std::collections::BTreeMap;
use std::fs;
use std::path::PathBuf;

const BASE: i64 = 1_785_211_200_000;
const TABLES: &str = "CREATE TABLE session (id text primary key, directory text, task_type text);
     CREATE TABLE model_usage (
        id text primary key, started_at integer not null, model_id text,
        input_tokens integer, output_tokens integer, reasoning_tokens integer,
        cache_creation_input_tokens integer, cache_read_input_tokens integer,
        session_id text, duration_ms integer, time_to_first_token_ms integer,
        status text, provider_id text
     );
     INSERT INTO session VALUES ('s1', '/work/demo', NULL);";

struct Fixture {
    db: PathBuf,
    cache: PathBuf,
    revision: Option<String>,
    log: BTreeMap<String, RequestRecord>,
}

impl Fixture {
    fn new(label: &str, rows: i64) -> Self {
        let root = temp_root(label);
        let fixture = Self {
            db: root.join("db.sqlite"),
            cache: root.join("cache"),
            revision: None,
            log: BTreeMap::new(),
        };
        fixture.sql(TABLES);
        for index in 0..rows {
            fixture.insert(
                &format!("seed-{index}"),
                BASE - index * 1_000,
                "completed",
                5,
            );
        }
        fixture
    }

    fn sql(&self, sql: &str) {
        Connection::open(&self.db)
            .unwrap()
            .execute_batch(sql)
            .unwrap();
    }

    fn insert(&self, id: &str, started_at: i64, status: &str, output: i64) {
        self.sql(&format!(
            "INSERT INTO model_usage (id, started_at, model_id, input_tokens, output_tokens,
                 session_id, duration_ms, status, provider_id)
             VALUES ('{id}', {started_at}, 'glm-5.3', {output}, {output}, 's1', 900, '{status}', 'zai')"
        ));
    }

    fn read(&self, requests: RequestDemand<'_>) -> RequestRows {
        let cache = ScanCache {
            root: &self.cache,
            requests,
            pricing: crate::scan_store::default_pricing(),
        };
        let token = CancellationToken::new();
        let scan = scan_zcode_cached(&self.db, &window(), cache, &token).unwrap();
        assert_eq!(scan.notice, None);
        scan.requests
    }

    /// 走一轮刷新, 返回本轮交出的行数与是否为续读; 结果须与全量读取一致。
    fn refresh(&mut self) -> (usize, bool) {
        let rows = match &self.revision {
            Some(revision) => self.read(RequestDemand::Since(revision)),
            None => self.read(RequestDemand::All),
        };
        let (count, incremental) = (rows.rows.len(), rows.base.is_some());
        if incremental {
            assert_eq!(rows.base, self.revision, "续读须接在已写入的版本之后");
        }
        for row in rows.rows {
            self.log.insert(row.key.clone(), row);
        }
        self.revision = rows.revision;

        // 对照: 另一份空存储上的全量读取。被删除的行仍留在请求日志里, 因此只比较仍存在的行。
        let full = Fixture {
            db: self.db.clone(),
            cache: self.cache.with_extension("reference"),
            revision: None,
            log: BTreeMap::new(),
        }
        .read(RequestDemand::All);
        assert!(full.base.is_none());
        for row in &full.rows {
            assert_eq!(self.log.get(&row.key), Some(row));
        }
        (count, incremental)
    }
}

#[test]
fn only_new_and_unfinished_rows_are_read_again() {
    let mut zcode = Fixture::new("zcode-delta", 700);
    assert_eq!(zcode.refresh(), (700, false));
    assert_eq!(zcode.refresh(), (0, true), "没有变化时不交出任何行");

    zcode.insert("new", BASE + 1_000, "completed", 9);
    zcode.insert("late", BASE - 86_400_000, "completed", 8);
    assert_eq!(zcode.refresh(), (502, true), "新增行 + 500 行重叠");
    assert_eq!(zcode.log.len(), 702);

    // 运行中的行先没有用量; 被后来的行推出重叠范围后完成。
    zcode.insert("slow", BASE + 2_000, "running", 0);
    zcode.refresh();
    assert_eq!(zcode.log.len(), 702, "没有用量的行不计");
    zcode.sql(
        "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 600)
         INSERT INTO model_usage (id, started_at, model_id, output_tokens, session_id, status)
         SELECT 'bulk-' || i, 1785211203000 + i, 'glm-5.3', 1, 's1', 'completed' FROM n;",
    );
    assert_eq!(zcode.refresh(), (1_099, true));
    zcode.sql(
        "UPDATE model_usage SET status = 'completed', output_tokens = 70, duration_ms = 4000
         WHERE id = 'slow'",
    );
    assert_eq!(zcode.refresh(), (501, true));
    let slow = zcode.log.values().find(|row| row.output == 70).unwrap();
    assert_eq!(slow.timing.unwrap().latency_ms, 4_000);
    assert_eq!(zcode.log.len(), 1_303);
    assert_eq!(zcode.refresh(), (0, true));
}

/// 刚写入的行随后补上计时, 落在重叠范围内即可更新。
#[test]
fn late_timing_on_recent_rows_is_picked_up() {
    let mut zcode = Fixture::new("zcode-late-timing", 20);
    zcode.refresh();
    zcode.sql("UPDATE model_usage SET time_to_first_token_ms = 120 WHERE id = 'seed-3'");
    let (_, incremental) = zcode.refresh();
    assert!(incremental);
    let timed = |row: &&RequestRecord| row.timing.unwrap().first_token_ms == Some(120);
    assert_eq!(zcode.log.values().filter(timed).count(), 1);
}

#[test]
fn deleted_replaced_or_restructured_databases_are_read_in_full() {
    let mut zcode = Fixture::new("zcode-fallback", 30);
    zcode.refresh();

    zcode.sql("DELETE FROM model_usage WHERE id = 'seed-7'");
    assert_eq!(zcode.refresh(), (29, false), "中间的行被删除");

    zcode.sql("DELETE FROM model_usage WHERE id = 'seed-29'");
    zcode.insert("reused-rowid", BASE + 5_000, "completed", 3);
    assert_eq!(zcode.refresh(), (29, false), "末行被删除, rowid 由新行复用");

    // 隐式 rowid 可能被重新编号 (VACUUM 的文档允许): 总行数不变, 末行换了位置。
    zcode.sql("UPDATE model_usage SET rowid = rowid - 1 WHERE rowid > 8");
    zcode.log.clear();
    assert_eq!(zcode.refresh(), (29, false), "rowid 重排");

    zcode.sql("ALTER TABLE model_usage DROP COLUMN provider_id");
    assert!(!zcode.refresh().1, "可选列变化");
    zcode.insert_without_provider("after-restructure");
    assert!(zcode.refresh().1, "全量读取之后恢复续读");

    let replacement = Fixture::new("zcode-replacement", 40);
    fs::remove_file(&zcode.db).unwrap();
    fs::copy(&replacement.db, &zcode.db).unwrap();
    zcode.log.clear();
    assert_eq!(zcode.refresh(), (40, false), "整库被替换");
}

impl Fixture {
    fn insert_without_provider(&self, id: &str) {
        self.sql(&format!(
            "INSERT INTO model_usage (id, started_at, model_id, output_tokens, session_id, status)
             VALUES ('{id}', {BASE}, 'glm-5.3', 4, 's1', 'completed')"
        ));
    }
}

/// 没有 `status` 列的旧库无从得知哪些行还会更新, 有变化就全量读取。
#[test]
fn databases_without_status_are_always_read_in_full() {
    let mut zcode = Fixture::new("zcode-no-status", 10);
    zcode.sql("ALTER TABLE model_usage DROP COLUMN status");
    zcode.refresh();
    assert_eq!(zcode.refresh(), (0, true));
    zcode.sql(&format!(
        "INSERT INTO model_usage (id, started_at, model_id, output_tokens, session_id)
         VALUES ('next', {BASE}, 'glm-5.3', 4, 's1')"
    ));
    assert_eq!(zcode.refresh(), (11, false));
}

/// 请求日志停在更早的版本 (例如上一轮写入失败) 时, 不能只补最近一段。
#[test]
fn log_behind_the_saved_position_gets_every_row() {
    let mut zcode = Fixture::new("zcode-behind", 600);
    zcode.refresh();
    let behind = zcode.revision.clone().unwrap();
    zcode.insert("first", BASE + 1_000, "completed", 9);
    zcode.refresh();
    zcode.insert("second", BASE + 2_000, "completed", 9);
    let rows = zcode.read(RequestDemand::Since(&behind));
    assert_eq!((rows.rows.len(), rows.base), (602, None));
}
