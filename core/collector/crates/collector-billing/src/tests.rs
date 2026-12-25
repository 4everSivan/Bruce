#![deny(unsafe_code)]

use crate::aggregate::query_monthly_report;
use crate::ledger::{
    extract_balance_observations, BalanceObservation, ManualTopupInput, MonthlyPlanSnapshot,
};
use crate::store::{BillingError, BillingStore};
use chrono::NaiveDate;
use collector_domain::{
    builtin_catalog, builtin_coding_plan_catalog_file, CollectionWindow, PricingTable, TokenBucket,
    TokenTally,
};
use collector_sqlite::{open_owned_wal, DEFAULT_BUSY_TIMEOUT};
use rusqlite::Connection;
use serde_json::{json, Map};
use std::collections::{BTreeMap, HashMap};
use std::path::PathBuf;
use std::sync::{Arc, Barrier};

fn unique_temp_dir(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "bruce-billing-{label}-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn wal_concurrency_permissions_and_unknown_version_protection() {
    let dir = unique_temp_dir("r3-1");
    let db = dir.join("billing-ledger-v1.sqlite");

    // 8 线程并发首开不得报 SQLITE_BUSY
    let barrier = Arc::new(Barrier::new(8));
    let mut handles = Vec::new();
    for _ in 0..8 {
        let p = db.clone();
        let b = Arc::clone(&barrier);
        handles.push(std::thread::spawn(move || {
            b.wait();
            let store = BillingStore::open(&p).expect("concurrent open must succeed");
            drop(store);
        }));
    }
    for h in handles {
        h.join().unwrap();
    }

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(&db).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600, "主库权限须为 0600");
    }

    // 模拟未来更高版本 user_version=99：必须返回结构化错误且不覆写文件
    let future_db = dir.join("future-billing.sqlite");
    {
        let conn = Connection::open(&future_db).unwrap();
        conn.execute_batch(
            "CREATE TABLE sentinel (id INTEGER PRIMARY KEY);
             INSERT INTO sentinel (id) VALUES (42);
             PRAGMA user_version = 99;",
        )
        .unwrap();
    }
    let err = BillingStore::open(&future_db).err().expect("must fail");
    assert!(matches!(err, BillingError::UnsupportedSchemaVersion(99)));
    let ro_err = BillingStore::open_read_only(&future_db)
        .err()
        .expect("ro must fail");
    assert!(matches!(ro_err, BillingError::UnsupportedSchemaVersion(99)));
    // 确认未删未覆写
    let verify = Connection::open(&future_db).unwrap();
    let val: i64 = verify
        .query_row("SELECT id FROM sentinel", [], |r| r.get(0))
        .unwrap();
    assert_eq!(val, 42);

    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn generic_balance_diff_topup_credits_filter_and_jitter() {
    let mut store = BillingStore::open_in_memory().unwrap();
    let mut ctx = Map::new();
    ctx.insert("timezone".into(), json!("Asia/Shanghai"));
    ctx.insert("now".into(), json!("2026-12-25T10:00:00+08:00"));
    ctx.insert("days".into(), json!(14));
    let window = CollectionWindow::from_context(&ctx).unwrap();

    // 1. 提取过滤：包含 credits（跳过）、error（跳过）、虚构新供应商 acme_bal（双账号）+ deepseek
    let services = vec![
        json!({
            "id": "codex_1", "provider": "codex", "status": "ok", "kind": "balance",
            "balance": 150.0, "currency": "credits", "capturedAt": "2026-12-25T09:00:00+08:00"
        }),
        json!({
            "id": "deepseek_err", "provider": "deepseek", "status": "error", "kind": "balance",
            "balance": 10.0, "currency": "CNY"
        }),
        json!({
            "id": "acme_bal_a", "provider": "acme_bal", "status": "ok", "kind": "balance",
            "balance": 100.0, "currency": "CNY", "capturedAt": "2026-12-25T09:00:00+08:00"
        }),
        json!({
            "id": "acme_bal_b", "provider": "acme_bal", "status": "ok", "kind": "balance",
            "balance": 50.0, "currency": "CNY", "capturedAt": "2026-12-25T09:00:00+08:00"
        }),
    ];
    let obs = extract_balance_observations(&services, &window);
    assert_eq!(obs.len(), 2, "credits 与 error 须过滤，仅保留 2 条货币余额");

    // 首轮仅建基线，不生成消耗或充值事件
    let s1 = store.record_balance_observations(&obs).unwrap();
    assert_eq!(s1.snapshots_inserted, 2);
    assert_eq!(s1.spend_events, 0);
    assert_eq!(s1.topup_events, 0);

    // 重复相同 observed_at 幂等跳过
    let s_dup = store.record_balance_observations(&obs).unwrap();
    assert_eq!(s_dup.snapshots_inserted, 0);

    // 抖动 < 0.005 不写噪音事件
    let jitter = vec![BalanceObservation {
        provider_id: "acme_bal".into(),
        account_id: "acme_bal_a".into(),
        observed_at: "2026-12-25T09:05:00+08:00".into(),
        month: "2026-12".into(),
        balance: 99.997,
        currency: "CNY".into(),
    }];
    let s_jitter = store.record_balance_observations(&jitter).unwrap();
    assert_eq!(s_jitter.spend_events, 0);
    assert_eq!(s_jitter.topup_events, 0);

    // 下降 20 元记 spend，上升 200 元记 topup，换币种重建基线不相减
    let round2 = vec![
        BalanceObservation {
            provider_id: "acme_bal".into(),
            account_id: "acme_bal_a".into(),
            observed_at: "2026-12-25T10:00:00+08:00".into(),
            month: "2026-12".into(),
            balance: 79.997,
            currency: "CNY".into(),
        },
        BalanceObservation {
            provider_id: "acme_bal".into(),
            account_id: "acme_bal_a".into(),
            observed_at: "2026-12-25T11:00:00+08:00".into(),
            month: "2026-12".into(),
            balance: 279.997,
            currency: "CNY".into(),
        },
        BalanceObservation {
            provider_id: "acme_bal".into(),
            account_id: "acme_bal_b".into(),
            observed_at: "2026-12-25T11:00:00+08:00".into(),
            month: "2026-12".into(),
            balance: 10.0,
            currency: "USD".into(),
        },
    ];
    let s2 = store.record_balance_observations(&round2).unwrap();
    assert_eq!(s2.spend_events, 1);
    assert_eq!(s2.topup_events, 1);

    let events = store
        .load_ledger_events_range("2026-12", "2026-12")
        .unwrap();
    assert_eq!(events.len(), 2);
    let spend = events.iter().find(|e| e.kind == "spend").unwrap();
    let topup = events.iter().find(|e| e.kind == "topup").unwrap();
    assert!((spend.delta + 20.0).abs() < 1e-6);
    assert!((topup.delta - 200.0).abs() < 1e-6);
}

#[test]
fn manual_topup_validates_and_preserves_auto_diff() {
    let mut store = BillingStore::open_in_memory().unwrap();
    // 非法金额拒绝
    for bad in [0.0, -50.0, f64::NAN, f64::INFINITY] {
        let err = store.record_manual_topup(&ManualTopupInput {
            provider_id: "deepseek".into(),
            account_id: "deepseek_main".into(),
            occurred_at: "2026-12-20T12:00:00+08:00".into(),
            month: "2026-12".into(),
            amount: bad,
            currency: "CNY".into(),
            note: "非法测试".into(),
        });
        assert!(matches!(err, Err(BillingError::InvalidInput(_))));
    }

    // 合法补录成功
    let ev = store
        .record_manual_topup(&ManualTopupInput {
            provider_id: "deepseek".into(),
            account_id: "deepseek_main".into(),
            occurred_at: "2026-12-20T12:00:00+08:00".into(),
            month: "2026-12".into(),
            amount: 100.0,
            currency: "CNY".into(),
            note: "微信充值".into(),
        })
        .unwrap();
    assert_eq!(ev.kind, "manual_topup");
    assert_eq!(ev.source, "manual");
    assert_eq!(ev.delta, 100.0);
    assert_eq!(ev.note, "微信充值");
}

#[test]
fn historical_month_snapshots_are_immutable_and_formulas_are_exact() {
    let dir = unique_temp_dir("r3-5-r4-3");
    let usage_db = dir.join("usage-history-v1.sqlite");
    let billing_db = dir.join("billing-ledger-v1.sqlite");

    // 1. 构造 usage-history-v1.sqlite（含峰谷 rate_splits 与未归属模型 mimo-v2.5-pro）
    {
        let conn = open_owned_wal(&usage_db, DEFAULT_BUSY_TIMEOUT).unwrap();
        conn.execute_batch(
            "CREATE TABLE agent_month_model (
                agent_id TEXT NOT NULL,
                month TEXT NOT NULL,
                model TEXT NOT NULL,
                ordinal INTEGER NOT NULL,
                total INTEGER NOT NULL,
                bucket_json TEXT NOT NULL,
                PRIMARY KEY (agent_id, month, model)
            );",
        )
        .unwrap();

        // claude-opus-5-6 ($4 in / $20 out / $0.20 cacheRead):
        // 1M in ($4) + 1M out ($20) + 2M cacheRead ($0.40) => cost = $24.40 USD, cacheSavings = 2M * ($4 - $0.20) = $7.60 USD
        let claude_bucket = TokenBucket {
            input: 1_000_000,
            output: 1_000_000,
            cache_read: 2_000_000,
            cache_creation: 0,
            total: 4_000_000,
            cache_creation_1h: 0,
            rate_splits: BTreeMap::new(),
        };
        // deepseek-v4.1-flash 含 peak split（保留 rate_splits 峰谷价验证）
        let mut ds_splits = BTreeMap::new();
        ds_splits.insert(
            "peak".to_owned(),
            TokenTally {
                input: 1_000_000,
                output: 1_000_000,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
            },
        );
        let ds_bucket = TokenBucket {
            input: 2_000_000,
            output: 2_000_000,
            cache_read: 0,
            cache_creation: 0,
            total: 4_000_000,
            cache_creation_1h: 0,
            rate_splits: ds_splits,
        };
        // mimo-v2.5-pro (小米，未归属模型): 计入当月总 equivApiCny，但不挂入 claude 虚增回本
        let mimo_bucket = TokenBucket {
            input: 1_000_000,
            output: 1_000_000,
            cache_read: 0,
            cache_creation: 0,
            total: 2_000_000,
            cache_creation_1h: 0,
            rate_splits: BTreeMap::new(),
        };

        for (agent, model, bucket) in [
            ("claude-code", "claude-opus-5-6", &claude_bucket),
            ("dsh", "deepseek-v4.1-flash", &ds_bucket),
            ("claude-code", "mimo-v2.5-pro", &mimo_bucket),
        ] {
            conn.execute(
                "INSERT INTO agent_month_model (agent_id, month, model, ordinal, total, bucket_json) \
                 VALUES (?1, '2026-12', ?2, 0, ?3, ?4)",
                rusqlite::params![
                    agent,
                    model,
                    bucket.total as i64,
                    serde_json::to_string(bucket).unwrap()
                ],
            )
            .unwrap();
        }
    }

    // 2. 写入 2026-11 与 2026-12 套餐快照 + DeepSeek 余额消耗
    let mut store = BillingStore::open(&billing_db).unwrap();
    store
        .sync_month_snapshots(
            "2026-11",
            &[MonthlyPlanSnapshot {
                month: "2026-11".into(),
                vendor_id: "claude".into(),
                tier_id: "pro".into(),
                cycle: "monthly".into(),
                account_count: 1,
                unit_price: 20.0,
                currency: "USD".into(),
                included: true,
                auto_detected: false,
                updated_at: "2026-11-30T23:00:00Z".into(),
            }],
        )
        .unwrap();

    // 修改 2026-12 为 Max ($100) 且确认 2026-11 仍为 Pro ($20) 冻结不变
    store
        .sync_month_snapshots(
            "2026-12",
            &[MonthlyPlanSnapshot {
                month: "2026-12".into(),
                vendor_id: "claude".into(),
                tier_id: "max".into(),
                cycle: "monthly".into(),
                account_count: 1,
                unit_price: 100.0,
                currency: "USD".into(),
                included: true,
                auto_detected: false,
                updated_at: "2026-12-25T10:00:00Z".into(),
            }],
        )
        .unwrap();

    store
        .record_balance_observations(&[
            BalanceObservation {
                provider_id: "deepseek".into(),
                account_id: "deepseek_a".into(),
                observed_at: "2026-12-01T10:00:00+08:00".into(),
                month: "2026-12".into(),
                balance: 200.0,
                currency: "CNY".into(),
            },
            BalanceObservation {
                provider_id: "deepseek".into(),
                account_id: "deepseek_a".into(),
                observed_at: "2026-12-15T10:00:00+08:00".into(),
                month: "2026-12".into(),
                balance: 150.0,
                currency: "CNY".into(),
            },
        ])
        .unwrap();

    // 3. 聚合近 6 个月 (2026-07 .. 2026-12)
    let anchor = NaiveDate::from_ymd_opt(2026, 12, 10).unwrap();
    let table = PricingTable::new(HashMap::new());
    let report = query_monthly_report(
        anchor,
        6,
        builtin_catalog(),
        &table,
        builtin_coding_plan_catalog_file(),
        &usage_db,
        Some(&store),
    )
    .unwrap();
    assert_eq!(report.months.len(), 6);
    assert_eq!(report.months[0].month, "2026-07");
    assert_eq!(report.months[5].month, "2026-12");

    // 2026-07 无快照历史月：诚实为空、零 NaN、分母为 0 的指标为 None
    let jul = &report.months[0];
    assert_eq!(jul.total_actual_cny, 0.0);
    assert!(jul.entries.is_empty());
    assert!(jul.roi_ratio.is_none());
    assert!(jul.blended_per_1m_cny.is_none());
    assert!(jul.cache_hit_rate.is_none());

    // 2026-11 历史月冻结不变 ($20 * 7.2 = ¥144)
    let nov = &report.months[4];
    assert!((nov.total_actual_cny - 144.0).abs() < 1e-6);
    assert!(!nov.is_current_month);
    assert!((nov.projected_month_cny - 144.0).abs() < 1e-6);

    // 2026-12 当前月精确校验:
    // fixed = $100 * 7.2 = 720 CNY; balance = 50 CNY; total_actual = 770 CNY
    // projected = 720 + (50 / 10) * 31 = 720 + 155 = 875 CNY
    let dec = &report.months[5];
    assert!(dec.is_current_month);
    assert_eq!(dec.days_elapsed, 10);
    assert_eq!(dec.total_days, 31);
    assert!((dec.fixed_subscription_cny - 720.0).abs() < 1e-6);
    assert!((dec.balance_spend_cny - 50.0).abs() < 1e-6);
    assert!((dec.total_actual_cny - 770.0).abs() < 1e-6);
    assert!((dec.projected_month_cny - 875.0).abs() < 1e-6);
    assert!((dec.daily_spend_cny.unwrap() - 77.0).abs() < 1e-6);
    assert_eq!(dec.total_tokens, 10_000_000);

    // 确认 Claude 仅归属自身模型（不含 mimo-v2.5-pro），总 equivApiCny 严格大于各 entry equiv 之和
    let claude_entry = dec
        .entries
        .iter()
        .find(|e| e.vendor_id == "claude")
        .unwrap();
    let expected_claude_equiv = 24.40 * 7.2;
    assert!((claude_entry.equiv_api_cny - expected_claude_equiv).abs() < 1e-5);
    assert_eq!(claude_entry.tokens, 4_000_000);
    let entries_equiv_sum: f64 = dec.entries.iter().map(|e| e.equiv_api_cny).sum();
    assert!(
        dec.equiv_api_cny > entries_equiv_sum + 10.0,
        "未归属模型 mimo-v2.5-pro 须计入当月总 equivApiCny 但不虚增任何单卡回本"
    );

    // 确认 cacheHitRate = 2M / (1M+2M+1M + 2M) = 2/6 = 1/3
    assert!((dec.cache_hit_rate.unwrap() - (2.0 / 6.0)).abs() < 1e-6);
    assert!((dec.cache_savings_cny - (7.60 * 7.2)).abs() < 1e-5);

    std::fs::remove_dir_all(&dir).ok();
}
