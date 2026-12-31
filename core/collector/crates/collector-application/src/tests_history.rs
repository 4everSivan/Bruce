//! 台账 (T26): 来源移除后的历史保留与口径修正。

use crate::{
    collect_agent_usage_with_dependencies, LOCAL_HISTORY_STORE_UNAVAILABLE,
    LOCAL_HISTORY_TIMEZONE_REBASED,
};
use collector_domain::{response_status, ResponseStatus};
use serde_json::json;

use crate::tests_support::*;

fn write_claude_history(home: &std::path::Path) {
    let claude = home.join("claude");
    std::fs::create_dir_all(&claude).unwrap();
    let lines = [
        json!({
            "type": "assistant",
            "timestamp": "2026-07-28T03:00:00Z",
            "message": {
                "id": "t26-history-today",
                "model": "claude-sonnet",
                "usage": {"input_tokens": 100, "output_tokens": 10}
            }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "timestamp": "2026-07-27T03:00:00Z",
            "message": {
                "id": "t26-history-yesterday",
                "model": "claude-sonnet",
                "usage": {"input_tokens": 200, "output_tokens": 20}
            }
        })
        .to_string(),
    ]
    .join("\n")
        + "\n";
    std::fs::write(claude.join("session.jsonl"), lines).unwrap();
}

/// T26: 来源被删除后, 该 agent 的历史用量必须从台账继续输出, 且状态区分于 ok。
#[test]
fn history_survives_source_removal() {
    let home = history_test_home("source-removal");
    let history_db = home.join("usage-history.sqlite");
    write_claude_history(&home);
    let request = history_request(&home, &history_db);

    let first = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    let first_agent = claude_agent(&first.artifact);
    assert_eq!(first_agent["status"], "ok");
    let first_total = daily_total(first_agent);
    assert_eq!(first_total, 330, "两次调用应完整计入: {first_total}");
    assert!(!first
        .diagnostics
        .iter()
        .any(|diagnostic| diagnostic.code == LOCAL_HISTORY_STORE_UNAVAILABLE));

    // 清理来源 (卸载/删除会话目录)
    std::fs::remove_dir_all(home.join("claude")).unwrap();
    let second = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    let second_agent = claude_agent(&second.artifact);
    assert_eq!(
        second_agent["status"], "history",
        "来源消失后应显示历史状态而非 not_found"
    );
    assert!(
        second_agent["note"]
            .as_str()
            .unwrap_or_default()
            .contains("历史用量"),
        "note 应说明来源未发现但展示历史: {}",
        second_agent["note"]
    );
    assert_eq!(
        daily_total(second_agent),
        first_total,
        "来源删除不得减少台账历史"
    );
    assert_eq!(second_agent["today"]["total"], 110, "今日历史仍应保留");

    std::fs::remove_dir_all(&home).ok();
}

/// T26: 台账不可用时只降级为「仅扫描贡献」, artifact 与诊断码均可解释。
#[test]
fn history_store_unavailable_falls_back_to_scan() {
    let home = history_test_home("store-unavailable");
    write_claude_history(&home);
    let blocked_path = home.join("history-as-directory");
    std::fs::create_dir_all(&blocked_path).unwrap();
    let request = history_request(&home, &blocked_path);

    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert!(
        output
            .diagnostics
            .iter()
            .any(|diagnostic| diagnostic.code == LOCAL_HISTORY_STORE_UNAVAILABLE),
        "台账不可用必须输出信息级诊断"
    );
    let agent = claude_agent(&output.artifact);
    assert_eq!(agent["status"], "ok", "台账故障不得影响扫描结果");
    assert_eq!(daily_total(agent), 330, "回退路径仍应输出扫描贡献");

    std::fs::remove_dir_all(&home).ok();
}

/// C194: Grok 07-26 写入 300、07-27 追加 40 —— 旧实现追加时把已有观测重打为新 mtime,
/// 叠加台账按日取大得 07-26=300、07-27=340 (7 日合计 640, 月行 340); 现在日 / 月一致为 340。
#[test]
fn grok_cross_day_append_is_not_double_counted_by_the_ledger() {
    let home = history_test_home("grok-cross-day");
    let history_db = home.join("usage-history.sqlite");
    let session = home.join("grok/sessions/project/session/conversation.jsonl");
    std::fs::create_dir_all(session.parent().unwrap()).unwrap();
    let line = |kind: &str, chars: usize| {
        json!({"type": kind, "content": "x".repeat(chars)}).to_string() + "\n"
    };
    let set_mtime = |epoch_seconds: u64| {
        std::fs::File::options()
            .write(true)
            .open(&session)
            .unwrap()
            .set_modified(std::time::UNIX_EPOCH + std::time::Duration::from_secs(epoch_seconds))
            .unwrap();
    };
    let run = |now: &str| {
        let mut request = history_request(&home, &history_db);
        request.context.insert("now".to_owned(), json!(now));
        collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap()
    };
    std::fs::write(&session, line("user", 800) + &line("assistant", 400)).unwrap();
    set_mtime(1_785_038_400); // 2026-07-26 12:00 +08
    run("2026-07-26T18:00:00+08:00");
    let mut content = std::fs::read_to_string(&session).unwrap();
    content.push_str(&line("assistant", 160));
    std::fs::write(&session, content).unwrap();
    set_mtime(1_785_124_800); // 2026-07-27 12:00 +08
    let output = run("2026-07-27T18:00:00+08:00");

    let grok = agent(&output.artifact, "grok");
    let daily: std::collections::BTreeMap<&str, u64> = grok["daily"]
        .as_array()
        .unwrap()
        .iter()
        .map(|day| {
            (
                day["date"].as_str().unwrap(),
                day["total"].as_u64().unwrap_or(0),
            )
        })
        .collect();
    assert_eq!(daily.get("2026-07-26"), Some(&300));
    assert_eq!(daily.get("2026-07-27"), Some(&40));
    assert_eq!(daily_total(grok), 340, "7 日合计等于真实值");
    let month: u64 = grok["modelMonths"]["2026-07"]
        .as_object()
        .unwrap()
        .values()
        .map(|value| value.as_u64().unwrap_or(0))
        .sum();
    assert_eq!(month, 340, "日与月一致");
    std::fs::remove_dir_all(&home).ok();
}

/// C199: 旧口径 (C194 前) 已把 Grok 跨日追加写成 07-26=300、07-27=340 (7 日合计 640);
/// Grok 声明派生口径版本 2 后的首个来源可见轮按扫描窗口修正为 340, 之后恢复单调。
#[test]
fn grok_inflated_history_is_corrected_once_after_version_bump() {
    let home = history_test_home("grok-correction");
    let history_db = home.join("usage-history.sqlite");
    let session = home.join("grok/sessions/project/session/conversation.jsonl");
    std::fs::create_dir_all(session.parent().unwrap()).unwrap();
    let line = |kind: &str, chars: usize| {
        json!({"type": kind, "content": "x".repeat(chars)}).to_string() + "\n"
    };
    std::fs::write(
        &session,
        line("user", 800) + &line("assistant", 400) + &line("assistant", 160),
    )
    .unwrap();
    std::fs::File::options()
        .write(true)
        .open(&session)
        .unwrap()
        .set_modified(std::time::UNIX_EPOCH + std::time::Duration::from_secs(1_785_124_800))
        .unwrap(); // 2026-07-27 12:00 +08
    {
        // 按旧实现逐轮写入 (基线口径版本 1): 07-26 一轮 300, 07-27 追加后整体漂到 07-27 记 340。
        let mut store = collector_history::HistoryStore::open(&history_db).unwrap();
        for (now, today, millis, input) in [
            (
                "2026-07-26T18:00:00+08:00",
                "2026-07-26",
                1_785_038_400_000_i64,
                300,
            ),
            (
                "2026-07-27T18:00:00+08:00",
                "2026-07-27",
                1_785_124_800_000,
                340,
            ),
        ] {
            let window_context: serde_json::Map<String, serde_json::Value> =
                serde_json::from_value(json!({
                    "now": now,
                    "timezone": "Asia/Shanghai",
                    "days": 7
                }))
                .unwrap();
            let window = collector_domain::CollectionWindow::from_context(&window_context).unwrap();
            let mut builder = collector_domain::UsageContributionBuilder::new(window);
            builder.record(collector_domain::UsageSample {
                timestamp_millis: millis,
                model: Some("grok"),
                project: None,
                input,
                output: 0,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
            });
            store
                .merge("grok", &builder.contribution(), true, today, now)
                .unwrap();
        }
    }
    let mut request = history_request(&home, &history_db);
    request
        .context
        .insert("now".to_owned(), json!("2026-07-27T18:00:00+08:00"));
    let run = || collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    let corrected = run();
    let grok = agent(&corrected.artifact, "grok");
    assert_eq!(daily_total(grok), 340, "已落库的重复值被修正: 640 → 340");
    let month: u64 = grok["modelMonths"]["2026-07"]
        .as_object()
        .unwrap()
        .values()
        .map(|value| value.as_u64().unwrap_or(0))
        .sum();
    assert_eq!(month, 340, "日与月一致");
    // 修正只发生一次: 之后恢复单调 (来源被删除也不抹历史)。
    std::fs::remove_dir_all(home.join("grok")).unwrap();
    let after = run();
    let grok = agent(&after.artifact, "grok");
    assert_eq!(grok["status"], "history");
    assert_eq!(daily_total(grok), 340);
    std::fs::remove_dir_all(&home).ok();
}

/// T51: 跨时区西移/东移往返重基、found=false 异时区小时隔离与信息级诊断 LOCAL_HISTORY_TIMEZONE_REBASED。
#[test]
fn timezone_switch_round_trip_rebases_and_isolates_unfound_source_hours() {
    let home = history_test_home("tz-round-trip");
    let history_db = home.join("usage-history.sqlite");
    // 准备 Claude（持续可见）与 Pi（切时区后被移除，验证 found=false 异时区保日历且隔离小时）。
    // 时间点选择：
    // - 2026-12-23T17:30:00Z = 台北 2026-12-24 01:30 (+08) / 纽约 2026-12-23 12:30 (-05)
    // - 2026-12-24T05:30:00Z = 台北 2026-12-24 13:30 (+08) / 纽约 2026-12-24 00:30 (-05)
    // 在同一查询时刻 2026-12-24T13:30:00Z（台北 21:30 / 纽约 08:30，两边 today 都是 2026-12-24）：
    // - 台北今日 = 500 + 120 = 620（小时 1 与 13）
    // - 纽约今日 = 120（小时 0），12-23 = 500（小时不进今日）
    let claude = home.join("claude");
    std::fs::create_dir_all(&claude).unwrap();
    let claude_lines = [
        json!({
            "type": "assistant",
            "timestamp": "2026-12-23T17:30:00Z",
            "message": {
                "id": "t51-claude-1",
                "model": "claude-sonnet",
                "usage": {"input_tokens": 450, "output_tokens": 50}
            }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "timestamp": "2026-12-24T05:30:00Z",
            "message": {
                "id": "t51-claude-2",
                "model": "claude-sonnet",
                "usage": {"input_tokens": 100, "output_tokens": 20}
            }
        })
        .to_string(),
    ]
    .join("\n")
        + "\n";
    std::fs::write(claude.join("session.jsonl"), claude_lines).unwrap();

    let pi = home.join("pi");
    std::fs::create_dir_all(&pi).unwrap();
    let pi_line = json!({
        "type": "message",
        "timestamp": "2026-12-24T05:30:00Z",
        "message": {
            "role": "assistant",
            "model": "claude-sonnet",
            "usage": {"input": 300, "output": 30, "cacheRead": 0, "cacheWrite": 0}
        }
    })
    .to_string()
        + "\n";
    std::fs::write(pi.join("session.jsonl"), pi_line).unwrap();

    let run_in = |tz: &str, now: &str| {
        let mut request = history_request(&home, &history_db);
        request.context.insert("timezone".to_owned(), json!(tz));
        request.context.insert("now".to_owned(), json!(now));
        request.context.insert("days".to_owned(), json!(182));
        collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap()
    };

    // 1. 台北首轮：Claude 今日 620（小时 1=500, 13=120），Pi 今日 330（小时 13=330）。
    let taipei_first = run_in("Asia/Taipei", "2026-12-24T21:30:00+08:00");
    assert_eq!(
        response_status(true, &taipei_first.diagnostics),
        ResponseStatus::Success
    );
    assert!(!taipei_first
        .diagnostics
        .iter()
        .any(|d| d.code == LOCAL_HISTORY_TIMEZONE_REBASED));
    let claude_t1 = claude_agent(&taipei_first.artifact);
    assert_eq!(claude_t1["today"]["total"], 620);
    assert_eq!(claude_t1["hours"][1], 500);
    assert_eq!(claude_t1["hours"][13], 120);
    let pi_t1 = agent(&taipei_first.artifact, "pi");
    assert_eq!(pi_t1["status"], "ok");
    assert_eq!(pi_t1["hours"][13], 330);

    // 2. 移除 Pi（变为 found=false），切换至纽约（2026-12-24 08:30-05:00）。
    std::fs::remove_dir_all(&pi).unwrap();
    let ny_run = run_in("America/New_York", "2026-12-24T08:30:00-05:00");
    assert_eq!(
        response_status(true, &ny_run.diagnostics),
        ResponseStatus::Success,
        "时区重基诊断为信息级，不得将 envelope 降级为 partial"
    );
    let rebase_diag = ny_run
        .diagnostics
        .iter()
        .find(|d| d.code == LOCAL_HISTORY_TIMEZONE_REBASED)
        .expect("跨时区重基必须产出 LOCAL_HISTORY_TIMEZONE_REBASED");
    assert!(rebase_diag.message.contains("America/New_York"));
    assert!(rebase_diag.message.contains('1'));

    let claude_ny = claude_agent(&ny_run.artifact);
    assert_eq!(
        claude_ny["today"]["total"], 120,
        "西移后当日不得卡死在原台北高水位 620"
    );
    assert_eq!(claude_ny["hours"][0], 120);
    assert_eq!(claude_ny["hours"][1], 0);
    assert_eq!(claude_ny["hours"][13], 0);
    let claude_ny_daily: std::collections::BTreeMap<&str, u64> = claude_ny["daily"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| (d["date"].as_str().unwrap(), d["total"].as_u64().unwrap()))
        .collect();
    assert_eq!(claude_ny_daily["2026-12-23"], 500);
    assert_eq!(claude_ny_daily["2026-12-24"], 120);

    let pi_ny = agent(&ny_run.artifact, "pi");
    assert_eq!(pi_ny["status"], "history");
    assert_eq!(daily_total(pi_ny), 330, "found=false 来源日历历史保留");
    assert!(
        pi_ny["hours"]
            .as_array()
            .unwrap()
            .iter()
            .all(|v| v.as_u64() == Some(0)),
        "found=false 异时区来源不得把旧台北小时桶混入纽约逐小时图"
    );
    assert!(pi_ny["todayModels"].as_array().unwrap().is_empty());
    assert!(pi_ny["projects"].as_array().unwrap().is_empty());
    assert!(pi_ny["hourModels"].as_array().unwrap().is_empty());

    // 3. 纽约同区第二轮不再触发重基诊断。
    let ny_second = run_in("America/New_York", "2026-12-24T08:35:00-05:00");
    assert!(!ny_second
        .diagnostics
        .iter()
        .any(|d| d.code == LOCAL_HISTORY_TIMEZONE_REBASED));

    // 4. 切回台北：Claude 全部恢复台北真实分桶，12-23 不残留纽约 500 虚高。
    let taipei_back = run_in("Asia/Taipei", "2026-12-24T21:40:00+08:00");
    assert_eq!(
        response_status(true, &taipei_back.diagnostics),
        ResponseStatus::Success
    );
    assert!(taipei_back
        .diagnostics
        .iter()
        .any(|d| d.code == LOCAL_HISTORY_TIMEZONE_REBASED));
    let claude_back = claude_agent(&taipei_back.artifact);
    assert_eq!(claude_back["today"]["total"], 620);
    assert_eq!(daily_total(claude_back), 620, "切回台北后无历史日桶虚高");
    assert_eq!(claude_back["hours"][1], 500);
    assert_eq!(claude_back["hours"][13], 120);
    // Pi 原来就是台北且 timezone 未被纽约轮次改写：切回台北后仍可读到历史与原小时。
    let pi_back = agent(&taipei_back.artifact, "pi");
    assert_eq!(pi_back["status"], "history");
    assert_eq!(daily_total(pi_back), 330);
    assert_eq!(pi_back["hours"][13], 330);

    std::fs::remove_dir_all(&home).ok();
}

/// T51: v2 多偏移混写旧台账在应用层首轮扫描时自动自愈，不降级 partial 并产出信息级诊断。
#[test]
fn v2_multi_offset_history_db_self_heals_in_application_run() {
    let home = history_test_home("v2-app-self-heal");
    let history_db = home.join("usage-history.sqlite");
    write_claude_history(&home);
    {
        // 手动构造带多偏移混写的 v2 台账：今日 2026-07-28 虚高为 9999（真实 110）；07-27 为 330，
        // 即混写能造成的最大虚高（把相邻日的 110 也记进来，真实 220）。C322 起超过相邻三天
        // 总和的旧值会被视为「来源已丢失数据」而保留，故不能再用任意大的数模拟虚高。
        let store = collector_history::HistoryStore::open(&history_db).unwrap();
        drop(store);
        let conn = rusqlite::Connection::open(&history_db).unwrap();
        conn.execute_batch(
            "BEGIN IMMEDIATE;
             DROP TABLE agent_state;
             CREATE TABLE agent_state (
                 agent_id TEXT PRIMARY KEY,
                 last_scan_at TEXT,
                 last_found_at TEXT,
                 derivation_version INTEGER NOT NULL DEFAULT 1
             );
             INSERT INTO agent_state (agent_id, last_scan_at, last_found_at, derivation_version)
                 VALUES ('claude-code', '2026-07-28T03:00:00-05:00', '2026-07-28T03:00:00-05:00', 1);
             INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                 VALUES ('claude-code', '2026-07-27', 330,
                         '{\"input\":330,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":330}',
                         '2026-07-27T12:00:00+08:00');
             INSERT INTO agent_day (agent_id, date, total, bucket_json, updated_at)
                 VALUES ('claude-code', '2026-07-28', 9999,
                         '{\"input\":9999,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":9999}',
                         '2026-07-28T03:00:00-05:00');
             PRAGMA user_version = 2;
             COMMIT;",
        )
        .unwrap();
    }

    let request = history_request(&home, &history_db);
    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(
        response_status(true, &output.diagnostics),
        ResponseStatus::Success
    );
    assert!(output
        .diagnostics
        .iter()
        .any(|d| d.code == LOCAL_HISTORY_TIMEZONE_REBASED));
    let claude = claude_agent(&output.artifact);
    assert_eq!(claude["status"], "ok");
    assert_eq!(claude["today"]["total"], 110, "多偏移混写虚高 9999 已自愈");
    assert_eq!(
        daily_total(claude),
        330,
        "历史虚高 330 已自愈为 220 (合计 330)"
    );

    std::fs::remove_dir_all(&home).ok();
}

/// C340: 同区部分失源（跨日缺目录加新增、同日异模型权限拒绝、malformed）、
/// 同键模型修正不双计、同键跨月追加与完整冷扫守恒（100,500 / 1 条请求），且不丢弃已有可信历史台账。
#[test]
fn c340_same_tz_partial_loss_model_correction_malformed_and_cross_month_append_conservation() {
    let claude_line = |id: &str, ts: &str, model: &str, input: u64, output: u64| {
        json!({
            "type": "assistant",
            "parentUuid": format!("p-{id}"),
            "timestamp": ts,
            "message": {
                "id": id,
                "model": model,
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": input, "output_tokens": output }
            }
        })
        .to_string()
    };
    let make_req = |home: &std::path::Path, history_db: &std::path::Path, now: &str| {
        let mut req = history_request(home, history_db);
        req.context.insert("now".to_owned(), json!(now));
        req.context.insert("timezone".to_owned(), json!("UTC"));
        req.context.insert("days".to_owned(), json!(60));
        req
    };
    let month_sum = |agent: &serde_json::Value, month: &str| -> u64 {
        agent["modelMonths"][month]
            .as_object()
            .map(|m| m.values().filter_map(serde_json::Value::as_u64).sum())
            .unwrap_or(0)
    };

    // 1. 同键跨月追加 vs 一次完整冷扫守恒（两月合计均为 100,500 / 1 条请求）
    {
        let line1 = claude_line(
            "m-cross",
            "2026-11-30T23:59:59.000Z",
            "qwen3.7-plus",
            100_000,
            100,
        );
        let line2 = claude_line(
            "m-cross",
            "2026-12-01T00:00:01.000Z",
            "qwen3.7-plus",
            100_000,
            500,
        );

        let home_inc = history_test_home("c340-cross-month-inc");
        let dir_inc = home_inc.join("claude").join("p");
        std::fs::create_dir_all(&dir_inc).unwrap();
        let file_inc = dir_inc.join("s.jsonl");
        let db_inc = home_inc.join("usage-history.sqlite");
        let req_inc = make_req(&home_inc, &db_inc, "2026-12-30T12:00:00Z");

        std::fs::write(&file_inc, format!("{line1}\n")).unwrap();
        let _ = collect_agent_usage_with_dependencies(&req_inc, &empty_http()).unwrap();
        std::fs::write(&file_inc, format!("{line1}\n{line2}\n")).unwrap();
        let out_inc = collect_agent_usage_with_dependencies(&req_inc, &empty_http()).unwrap();
        let c_inc = claude_agent(&out_inc.artifact);

        let home_cold = history_test_home("c340-cross-month-cold");
        let dir_cold = home_cold.join("claude").join("p");
        std::fs::create_dir_all(&dir_cold).unwrap();
        let file_cold = dir_cold.join("s.jsonl");
        let db_cold = home_cold.join("usage-history.sqlite");
        let req_cold = make_req(&home_cold, &db_cold, "2026-12-30T12:00:00Z");
        std::fs::write(&file_cold, format!("{line1}\n{line2}\n")).unwrap();
        let out_cold = collect_agent_usage_with_dependencies(&req_cold, &empty_http()).unwrap();
        let c_cold = claude_agent(&out_cold.artifact);

        let inc_total = month_sum(c_inc, "2026-11") + month_sum(c_inc, "2026-12");
        let cold_total = month_sum(c_cold, "2026-11") + month_sum(c_cold, "2026-12");
        assert_eq!(inc_total, 100_500, "同键跨月追加不得双计为 200,600");
        assert_eq!(inc_total, cold_total, "增量追加必须与完整冷扫守恒");
        assert_eq!(daily_total(c_inc), daily_total(c_cold));

        std::fs::remove_dir_all(&home_inc).ok();
        std::fs::remove_dir_all(&home_cold).ok();
    }

    // 2. 同区跨日移走目录 + 次日新增：日月账守恒（均为 350k，不出现日 350k / 月 250k 脱节）
    {
        let home = history_test_home("c340-cross-day-move");
        let d1 = home.join("claude").join("d1");
        let d2 = home.join("claude").join("d2");
        std::fs::create_dir_all(&d1).unwrap();
        std::fs::create_dir_all(&d2).unwrap();
        let f1 = d1.join("s1.jsonl");
        let f2 = d2.join("s2.jsonl");
        let l1 = claude_line(
            "m-d1",
            "2026-12-10T03:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        let l2 = claude_line(
            "m-d2",
            "2026-12-11T03:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        let l3 = claude_line(
            "m-d3",
            "2026-12-11T04:00:00.000Z",
            "qwen3.7-plus",
            150_000,
            0,
        );
        std::fs::write(&f1, format!("{l1}\n")).unwrap();
        std::fs::write(&f2, format!("{l2}\n")).unwrap();
        let db = home.join("usage-history.sqlite");
        let req = make_req(&home, &db, "2026-12-30T12:00:00Z");

        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        // 移走 Day 1 并给 Day 2 新增 150k
        std::fs::remove_file(&f1).unwrap();
        std::fs::write(&f2, format!("{l2}\n{l3}\n")).unwrap();
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&out.artifact);
        assert_eq!(daily_total(claude), 350_000);
        assert_eq!(month_sum(claude, "2026-12"), 350_000, "日与月必须守恒一致");
        std::fs::remove_dir_all(&home).ok();
    }

    // 3. 同键模型修正（Sonnet 100k -> Qwen 100k）：不双计，干净更新为 100k Qwen
    {
        let home = history_test_home("c340-model-correction");
        let dir = home.join("claude").join("p");
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("s.jsonl");
        let db = home.join("usage-history.sqlite");
        let req = make_req(&home, &db, "2026-12-30T12:00:00Z");

        std::fs::write(
            &file,
            format!(
                "{}\n",
                claude_line(
                    "m-corr",
                    "2026-12-10T03:00:00.000Z",
                    "claude-sonnet-5-5",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        std::fs::write(
            &file,
            format!(
                "{}\n",
                claude_line(
                    "m-corr",
                    "2026-12-10T03:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&out.artifact);
        assert_eq!(daily_total(claude), 100_000, "同键模型修正不得双计");
        assert_eq!(month_sum(claude, "2026-12"), 100_000);
        assert_eq!(claude["modelMonths"]["2026-12"]["qwen3.7-plus"], 100_000);
        std::fs::remove_dir_all(&home).ok();
    }

    // 4. 损坏行（malformed）保护：无法核实完整覆盖时保留已有可信历史并发出提示，修复后收敛
    {
        let home = history_test_home("c340-malformed-guard");
        let dir = home.join("claude").join("p");
        std::fs::create_dir_all(&dir).unwrap();
        let f1 = dir.join("s1.jsonl");
        let f2 = dir.join("s2.jsonl");
        let l1 = claude_line(
            "m-a",
            "2026-12-10T03:00:00.000Z",
            "claude-sonnet-5-5",
            100_000,
            0,
        );
        let l2 = claude_line(
            "m-b",
            "2026-12-10T04:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        let l3 = claude_line(
            "m-c",
            "2026-12-10T05:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        std::fs::write(&f1, format!("{l1}\n")).unwrap();
        std::fs::write(&f2, format!("{l2}\n")).unwrap();
        let db = home.join("usage-history.sqlite");
        let req = make_req(&home, &db, "2026-12-30T12:00:00Z");

        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        // f1 损坏为非法 JSON，同时 f2 新增 100k Qwen（总量仍为 200k）：不得抹除 Sonnet
        std::fs::write(&f1, "{ \"type\": \"assistant\", \"usage\": broken }\n").unwrap();
        std::fs::write(&f2, format!("{l2}\n{l3}\n")).unwrap();
        let during = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&during.artifact);
        assert_eq!(
            claude["modelMonths"]["2026-12"]["claude-sonnet-5-5"], 100_000,
            "损坏行扫描不得抹除既有可信模型历史"
        );
        assert!(during
            .diagnostics
            .iter()
            .any(|d| d.code == collector_domain::LOCAL_SOURCE_NOTICE));

        // 修复 f1 后自动收敛至 300k
        std::fs::write(&f1, format!("{l1}\n")).unwrap();
        let recovered = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&recovered.artifact);
        assert_eq!(daily_total(claude), 300_000);
        assert_eq!(month_sum(claude, "2026-12"), 300_000);
        std::fs::remove_dir_all(&home).ok();
    }
}

/// C340 返工全回归（R01–R09）：逐项锁定独立代码审查复现的全部 P0-01 ~ P0-07 反例。
#[test]
fn c340_rework_r01_to_r09_end_to_end_conservation_matrix() {
    let claude_line = |id: &str, ts: &str, model: &str, input: u64, output: u64| {
        json!({
            "type": "assistant",
            "timestamp": ts,
            "message": {
                "id": id,
                "model": model,
                "usage": { "input_tokens": input, "output_tokens": output }
            }
        })
        .to_string()
    };
    let make_req =
        |home: &std::path::Path, db: &std::path::Path, now: &str, tz: &str, days: u64| {
            let mut req = history_request(home, db);
            req.context.insert("now".to_owned(), json!(now));
            req.context.insert("timezone".to_owned(), json!(tz));
            req.context.insert("days".to_owned(), json!(days));
            req
        };
    let month_sum = |agent: &serde_json::Value, month: &str| -> u64 {
        agent["modelMonths"][month]
            .as_object()
            .map(|m| m.values().filter_map(|v| v.as_u64()).sum())
            .unwrap_or(0)
    };

    // R01 (P0-01a) + R02 (P0-01b sameModel): 同日异模型移走一笔再等量新增，及同模型移走一笔再新增 150k
    {
        let home = history_test_home("c340-r01-r02");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let f_sonnet = proj.join("s1.jsonl");
        let f_qwen1 = proj.join("q1.jsonl");
        let f_qwen2 = proj.join("q2.jsonl");

        std::fs::write(
            &f_sonnet,
            format!(
                "{}\n",
                claude_line(
                    "r01-s",
                    "2026-12-30T03:00:00.000Z",
                    "claude-sonnet-5-5",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f_qwen1,
            format!(
                "{}\n",
                claude_line(
                    "r01-q1",
                    "2026-12-30T04:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        let req = make_req(&home, &db, "2026-12-30T12:00:00Z", "UTC", 30);
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        // R01: 移走 Sonnet，新增 Qwen 100k -> 合计 300k，Sonnet 100k 保留（含 today）
        std::fs::remove_file(&f_sonnet).unwrap();
        std::fs::write(
            &f_qwen2,
            format!(
                "{}\n",
                claude_line(
                    "r01-q2",
                    "2026-12-30T05:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        let r01 = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&r01.artifact);
        assert_eq!(daily_total(claude), 300_000, "R01 日账必须为 300k");
        assert_eq!(month_sum(claude, "2026-12"), 300_000, "R01 月账必须为 300k");
        assert_eq!(
            claude["modelMonths"]["2026-12"]["claude-sonnet-5-5"], 100_000,
            "R01 不得抹除旧模型 Sonnet"
        );
        assert_eq!(
            claude["modelMonths"]["2026-12"]["qwen3.7-plus"], 200_000,
            "R01 独立新增 Qwen 必须计入"
        );

        // R02 (sameModel): 再移走 q1 (100k) 并新增 q3 (150k) -> 合计 450k (Sonnet 100k + Qwen 350k)
        std::fs::remove_file(&f_qwen1).unwrap();
        std::fs::write(
            proj.join("q3.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    "r02-q3",
                    "2026-12-30T06:00:00.000Z",
                    "qwen3.7-plus",
                    150_000,
                    0
                )
            ),
        )
        .unwrap();
        let r02 = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&r02.artifact);
        assert_eq!(
            daily_total(claude),
            450_000,
            "R02 sameModel 日账必须为 450k"
        );
        assert_eq!(
            month_sum(claude, "2026-12"),
            450_000,
            "R02 sameModel 月账必须为 450k"
        );
        assert_eq!(claude["modelMonths"]["2026-12"]["qwen3.7-plus"], 350_000);
        std::fs::remove_dir_all(&home).ok();
    }

    // R03 (P0-02): malformed 连续三次热刷，第二、第三次文件不变时仍保留历史且持续发出缺口提示
    {
        let home = history_test_home("c340-r03-malformed-hot");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let f1 = proj.join("a.jsonl");
        let f2 = proj.join("b.jsonl");
        let l1 = claude_line(
            "r03-1",
            "2026-12-10T03:00:00.000Z",
            "claude-sonnet-5-5",
            100_000,
            0,
        );
        let l2 = claude_line(
            "r03-2",
            "2026-12-10T04:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        let l3 = claude_line(
            "r03-3",
            "2026-12-10T05:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        std::fs::write(&f1, format!("{l1}\n")).unwrap();
        std::fs::write(&f2, format!("{l2}\n")).unwrap();
        let req = make_req(&home, &db, "2026-12-30T12:00:00Z", "UTC", 30);
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        std::fs::write(&f1, "{ \"type\": \"assistant\", \"usage\": broken }\n").unwrap();
        std::fs::write(&f2, format!("{l2}\n{l3}\n")).unwrap();
        for round in 1..=3 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(
                claude["modelMonths"]["2026-12"]["claude-sonnet-5-5"], 100_000,
                "R03 第 {round} 次热刷不得抹除 Sonnet"
            );
            assert!(
                out.diagnostics
                    .iter()
                    .any(|d| d.code == collector_domain::LOCAL_SOURCE_NOTICE),
                "R03 第 {round} 次热刷必须持续产出缺口提示"
            );
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // R04 (P0-03a): 倒序跨月追加（先 12-01 100,100，后追加同键 11-30 100,500）与直接改时间 -> 合计 100,500 且请求库仅 1 行
    {
        let home = history_test_home("c340-r04-reverse-append");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let req_db = home.join("request-log.sqlite");
        let file = proj.join("rev.jsonl");
        let dec = claude_line(
            "rev-k",
            "2026-12-01T00:00:01.000Z",
            "qwen3.7-plus",
            100_000,
            100,
        );
        let nov = claude_line(
            "rev-k",
            "2026-11-30T23:59:59.000Z",
            "qwen3.7-plus",
            100_000,
            500,
        );
        std::fs::write(&file, format!("{dec}\n")).unwrap();

        let mut req = make_req(&home, &db, "2026-12-15T12:00:00Z", "UTC", 60);
        req.context["paths"]["requestLogDb"] = json!(req_db.to_string_lossy().to_string());
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        std::fs::write(&file, format!("{dec}\n{nov}\n")).unwrap();
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&out.artifact);
        assert_eq!(
            month_sum(claude, "2026-11"),
            100_500,
            "R04 11 月应为 100,500"
        );
        assert_eq!(
            month_sum(claude, "2026-12"),
            0,
            "R04 12 月旧归属必须撤销为 0"
        );
        assert_eq!(daily_total(claude), 100_500, "R04 倒序追加总计 100,500");
        let req_conn = rusqlite::Connection::open(&req_db).unwrap();
        let req_count: i64 = req_conn
            .query_row("SELECT COUNT(*) FROM request_log", [], |r| r.get(0))
            .unwrap();
        assert_eq!(req_count, 1, "R04 请求库必须仅 1 行");
        std::fs::remove_dir_all(&home).ok();
    }

    // R05 (P0-03b): 旧版 v3 已双计库（Oct 4 100k 无源历史 + Nov 30 100,100 + Dec 1 100,500）升级 v4 纠偏
    {
        let home = history_test_home("c340-r05-v3-upgrade");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let file = proj.join("cross.jsonl");
        let nov = claude_line(
            "v3-k",
            "2026-11-30T23:59:59.000Z",
            "qwen3.7-plus",
            100_000,
            100,
        );
        let dec = claude_line(
            "v3-k",
            "2026-12-01T00:00:01.000Z",
            "qwen3.7-plus",
            100_000,
            500,
        );
        std::fs::write(&file, format!("{nov}\n{dec}\n")).unwrap();

        // 真实旧版 Collector 会同步写入 request-log.sqlite（mapping=5，保留首次 occurred_at=Nov30 与二次增长后的 100,500）
        let probe_req = make_req(
            &home,
            &home.join("probe.sqlite"),
            "2026-12-15T12:00:00Z",
            "UTC",
            182,
        );
        let _ = collect_agent_usage_with_dependencies(&probe_req, &empty_http()).unwrap();
        let _ = std::fs::remove_file(home.join("probe.sqlite"));
        {
            let rconn = rusqlite::Connection::open(home.join("request-log.sqlite")).unwrap();
            rconn
                .execute("UPDATE request_log_sync SET mapping = 5", [])
                .unwrap();
        }
        // 构造真实 v3 双计旧库 + 一笔已无源文件的 10 月历史
        let conn = rusqlite::Connection::open(&db).unwrap();
        conn.execute_batch(
            "BEGIN IMMEDIATE;
             CREATE TABLE agent_day (agent_id TEXT NOT NULL, date TEXT NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (agent_id, date));
             CREATE TABLE agent_day_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_month_model (agent_id TEXT NOT NULL, month TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, month, model));
             CREATE TABLE agent_today_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_hour (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, hour));
             CREATE TABLE agent_hour_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, hour, model));
             CREATE TABLE agent_project (agent_id TEXT NOT NULL, date TEXT NOT NULL, project TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, project));
             CREATE TABLE agent_state (agent_id TEXT PRIMARY KEY, last_scan_at TEXT, last_found_at TEXT, derivation_version INTEGER NOT NULL DEFAULT 1, timezone TEXT, needs_timezone_rebase INTEGER NOT NULL DEFAULT 0);
             INSERT INTO agent_state VALUES ('claude-code', '2026-12-15T12:00:00Z', '2026-12-15T12:00:00Z', 1, 'UTC', 0);
             INSERT INTO agent_day VALUES ('claude-code', '2026-10-04', 100000, '{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}', '2026-10-04T12:00:00Z');
             INSERT INTO agent_month_model VALUES ('claude-code', '2026-10', 'claude-sonnet-5-5', 0, 100000, '{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');
             INSERT INTO agent_day VALUES ('claude-code', '2026-11-30', 100100, '{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}', '2026-11-30T23:59:59Z');
             INSERT INTO agent_day_model VALUES ('claude-code', '2026-11-30', 'qwen3.7-plus', 0, 100100, '{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code', '2026-11', 'qwen3.7-plus', 0, 100100, '{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code', '2026-12-01', 100500, '{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}', '2026-12-01T00:00:01Z');
             INSERT INTO agent_day_model VALUES ('claude-code', '2026-12-01', 'qwen3.7-plus', 0, 100500, '{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');
             INSERT INTO agent_month_model VALUES ('claude-code', '2026-12', 'qwen3.7-plus', 0, 100500, '{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');
             PRAGMA user_version = 3;
             COMMIT;",
        )
        .unwrap();
        drop(conn);

        let req = make_req(&home, &db, "2026-12-15T12:00:00Z", "UTC", 182);
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&out.artifact);
        assert_eq!(
            month_sum(claude, "2026-10"),
            100_000,
            "R05 无源历史 10 月不得丢失"
        );
        assert_eq!(
            month_sum(claude, "2026-11"),
            100_500,
            "R05 11 月纠正为 100,500"
        );
        assert_eq!(
            month_sum(claude, "2026-12"),
            0,
            "R05 12 月旧双计必须清除为 0"
        );
        assert_eq!(daily_total(claude), 200_500);
        std::fs::remove_dir_all(&home).ok();
    }

    // R06 (P0-04) + R07 (P0-05) + R08 (P0-06) + R09 (P0-07):
    // 邻日无关事件掩盖失源、失源跨日/今日/超31天跨月切区与恢复、窗口首月窗口外历史+窗口内新增
    {
        let home = history_test_home("c340-r06-r09-tz-and-months");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");

        // R09 窗口首月：先以 2026-07-15 (30天) 写入 June 3 (100k) + June 29 (50k)
        let f_jun3 = proj.join("jun3.jsonl");
        let f_jun29 = proj.join("jun29.jsonl");
        std::fs::write(
            &f_jun3,
            format!(
                "{}\n",
                claude_line(
                    "jun3",
                    "2026-06-03T03:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f_jun29,
            format!(
                "{}\n",
                claude_line(
                    "jun29-1",
                    "2026-06-29T03:00:00.000Z",
                    "qwen3.7-plus",
                    50_000,
                    0
                )
            ),
        )
        .unwrap();
        let _ = collect_agent_usage_with_dependencies(
            &make_req(&home, &db, "2026-06-30T12:00:00Z", "UTC", 30),
            &empty_http(),
        )
        .unwrap();
        // 移走 jun3（已出 30 天窗口），jun29 新增 150k -> 2026-06 应为 300k
        std::fs::remove_file(&f_jun3).unwrap();
        std::fs::write(
            proj.join("jun29b.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    "jun29-2",
                    "2026-06-29T05:00:00.000Z",
                    "qwen3.7-plus",
                    150_000,
                    0
                )
            ),
        )
        .unwrap();
        let r09 = collect_agent_usage_with_dependencies(
            &make_req(&home, &db, "2026-07-20T12:00:00Z", "UTC", 30),
            &empty_http(),
        )
        .unwrap();
        assert_eq!(
            month_sum(claude_agent(&r09.artifact), "2026-06"),
            300_000,
            "R09 窗口首月必须保留窗口外历史并叠加窗口内新增"
        );

        // R06 + R07 + R08：在 UTC 写入全部样本，再移走失源文件并切换至 Asia/Taipei
        let f_oct4 = proj.join("oct4.jsonl");
        let f_oct5 = proj.join("oct5.jsonl");
        let f_oct31 = proj.join("oct31.jsonl");
        let f_dec10 = proj.join("dec10.jsonl");
        let f_dec16 = proj.join("dec16.jsonl");
        let f_dec29_lost = proj.join("dec29-lost.jsonl");
        let f_dec29_move = proj.join("dec29-move.jsonl");

        std::fs::write(
            &f_oct4,
            format!(
                "{}\n",
                claude_line(
                    "oct4",
                    "2026-10-04T03:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f_oct5,
            format!(
                "{}\n",
                claude_line(
                    "oct5",
                    "2026-10-05T03:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f_oct31,
            format!(
                "{}\n",
                claude_line(
                    "oct31",
                    "2026-10-31T20:00:00.000Z",
                    "qwen3.7-plus",
                    50_000,
                    0
                )
            ),
        )
        .unwrap();
        let dec10_content = format!(
            "{}\n",
            claude_line(
                "dec10",
                "2026-12-10T20:00:00.000Z",
                "qwen3.7-plus",
                100_000,
                0
            )
        );
        std::fs::write(&f_dec10, &dec10_content).unwrap();
        std::fs::write(
            &f_dec16,
            format!(
                "{}\n",
                claude_line(
                    "dec16",
                    "2026-12-16T03:00:00.000Z",
                    "qwen3.7-plus",
                    50_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f_dec29_lost,
            format!(
                "{}\n",
                claude_line(
                    "dec29-a",
                    "2026-12-29T03:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f_dec29_move,
            format!(
                "{}\n",
                claude_line(
                    "dec29-b",
                    "2026-12-29T20:00:00.000Z",
                    "qwen3.7-plus",
                    50_000,
                    0
                )
            ),
        )
        .unwrap();

        let _ = collect_agent_usage_with_dependencies(
            &make_req(&home, &db, "2026-12-30T01:00:00Z", "UTC", 182),
            &empty_http(),
        )
        .unwrap();

        // 移走 oct4、dec10、dec29_lost，切换到 Asia/Taipei (UTC+8: 2026-12-30T09:00:00+08:00)
        std::fs::remove_file(&f_oct4).unwrap();
        std::fs::remove_file(&f_dec10).unwrap();
        std::fs::remove_file(&f_dec29_lost).unwrap();

        let taipei_req = make_req(&home, &db, "2026-12-30T09:00:00+08:00", "Asia/Taipei", 182);
        let rebased = collect_agent_usage_with_dependencies(&taipei_req, &empty_http()).unwrap();
        let claude = claude_agent(&rebased.artifact);
        // R06 + R08: 10 月保留 oct4(100k)+oct5(100k)=200k，oct31 20:00Z 迁入 11-01 -> 11 月 50k（零双计！）
        assert_eq!(
            month_sum(claude, "2026-10"),
            200_000,
            "R06/R08 10 月必须为 200k"
        );
        assert_eq!(
            month_sum(claude, "2026-11"),
            50_000,
            "R08 11 月仅含迁入 50k"
        );
        // R07: 12 月含 dec10->12-11(100k) + dec16(50k) + dec29-a(100k) + dec29-b->12-30(50k) = 300k（零双计！）
        assert_eq!(
            month_sum(claude, "2026-12"),
            300_000,
            "R07 12 月（含今日迁入）必须为 300k"
        );
        assert_eq!(claude["today"]["total"], 50_000, "R07 今日仅含迁入 50k");

        // 恢复 dec10 后再刷 -> 12 月仍为 300k（零永久双计）
        std::fs::write(&f_dec10, &dec10_content).unwrap();
        let restored = collect_agent_usage_with_dependencies(&taipei_req, &empty_http()).unwrap();
        assert_eq!(
            month_sum(claude_agent(&restored.artifact), "2026-12"),
            300_000,
            "R07 恢复 dec10 后必须保持 300k 零双计"
        );
        std::fs::remove_dir_all(&home).ok();
    }
}

/// C340 定向返工回归：覆盖 P0-01 ~ P0-06、P1-01、P1-02 及 5 次连续幂等复测。
#[test]
fn c340_rework_p0_01_to_p1_02_idempotent_legacy_codex_unkeyed_and_hours() {
    let claude_line = |id: Option<&str>, ts: &str, model: &str, input: u64, output: u64| {
        let mut msg = json!({
            "model": model,
            "usage": { "input_tokens": input, "output_tokens": output }
        });
        if let Some(id) = id {
            msg["id"] = json!(id);
        }
        json!({
            "type": "assistant",
            "timestamp": ts,
            "message": msg
        })
        .to_string()
    };
    let make_req =
        |home: &std::path::Path, db: &std::path::Path, now: &str, tz: &str, days: u64| {
            let mut req = history_request(home, db);
            req.context.insert("now".to_owned(), json!(now));
            req.context.insert("timezone".to_owned(), json!(tz));
            req.context.insert("days".to_owned(), json!(days));
            req
        };
    let month_sum = |agent: &serde_json::Value, month: &str| -> u64 {
        agent["modelMonths"][month]
            .as_object()
            .map(|m| m.values().filter_map(|v| v.as_u64()).sum())
            .unwrap_or(0)
    };
    let init_v3_db = |db: &std::path::Path, sql: &str| {
        let conn = rusqlite::Connection::open(db).unwrap();
        conn.execute_batch(
            "BEGIN IMMEDIATE;
             CREATE TABLE agent_day (agent_id TEXT NOT NULL, date TEXT NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (agent_id, date));
             CREATE TABLE agent_day_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_month_model (agent_id TEXT NOT NULL, month TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, month, model));
             CREATE TABLE agent_today_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_hour (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, hour));
             CREATE TABLE agent_hour_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, hour, model));
             CREATE TABLE agent_project (agent_id TEXT NOT NULL, date TEXT NOT NULL, project TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, project));
             CREATE TABLE agent_state (agent_id TEXT PRIMARY KEY, last_scan_at TEXT, last_found_at TEXT, derivation_version INTEGER NOT NULL DEFAULT 1, timezone TEXT, needs_timezone_rebase INTEGER NOT NULL DEFAULT 0);
             PRAGMA user_version = 3;
             COMMIT;",
        )
        .unwrap();
        conn.execute_batch(sql).unwrap();
    };

    // P0-01: 旧版 v3 同日两笔各 100k，升级前移走一笔，连续 5 次采集始终保持 200,000；恢复后仍 200,000
    {
        let home = history_test_home("c340-p0-01-repeat");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let l1 = claude_line(
            Some("p01-a"),
            "2026-12-10T03:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        let l2 = claude_line(
            Some("p01-b"),
            "2026-12-10T04:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        std::fs::write(proj.join("b.jsonl"), format!("{l2}\n")).unwrap();
        init_v3_db(
            &db,
            "INSERT INTO agent_state VALUES ('claude-code','2026-12-10T12:00:00Z','2026-12-10T12:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-12-10',200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}','2026-12-10T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-10','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');",
        );
        let req = make_req(&home, &db, "2026-12-20T12:00:00Z", "UTC", 30);
        for round in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(daily_total(claude), 200_000, "P0-01 第 {round} 次日账退化");
            assert_eq!(
                month_sum(claude, "2026-12"),
                200_000,
                "P0-01 第 {round} 次月账退化"
            );
        }
        // 恢复失源文件 -> 仍 200,000 且 legacy 残量清零
        std::fs::write(proj.join("a.jsonl"), format!("{l1}\n")).unwrap();
        let restored = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        assert_eq!(daily_total(claude_agent(&restored.artifact)), 200_000);
        let conn = rusqlite::Connection::open(&db).unwrap();
        let legacy_left: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM agent_legacy_day WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(legacy_left, 0, "P0-01 恢复后 legacy 残量应归零");
        std::fs::remove_dir_all(&home).ok();
    }

    // P0-02: 旧版 300k long ($0.36) + 100k base ($0.04) = 400k / $0.40，升级前移走 300k，5 次采集恒为 400k / $0.40
    {
        let home = history_test_home("c340-p0-02-tier");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let base_line = claude_line(
            Some("p02-base"),
            "2026-12-10T04:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        std::fs::write(proj.join("base.jsonl"), format!("{base_line}\n")).unwrap();
        let bucket_json = r#"{"input":400000,"output":0,"cacheRead":0,"cacheCreation":0,"total":400000,"rateSplits":{"long":{"input":300000,"output":0,"cacheRead":0,"cacheCreation":0}}}"#;
        init_v3_db(
            &db,
            &format!(
                "INSERT INTO agent_state VALUES ('claude-code','2026-12-10T12:00:00Z','2026-12-10T12:00:00Z',1,'UTC',0);
                 INSERT INTO agent_day VALUES ('claude-code','2026-12-10',400000,'{bucket_json}','2026-12-10T12:00:00Z');
                 INSERT INTO agent_day_model VALUES ('claude-code','2026-12-10','qwen3.7-plus',0,400000,'{bucket_json}');
                 INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,400000,'{bucket_json}');"
            ),
        );
        let req = make_req(&home, &db, "2026-12-20T12:00:00Z", "UTC", 30);
        for round in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(daily_total(claude), 400_000, "P0-02 第 {round} 次总量退化");
            let cost = claude["monthModels"]
                .as_array()
                .unwrap()
                .iter()
                .find(|entry| entry["month"] == "2026-12" && entry["model"] == "qwen3.7-plus")
                .and_then(|entry| entry["costUsd"].as_f64())
                .unwrap();
            assert!(
                (cost - 0.40).abs() < 1e-6,
                "P0-02 第 {round} 次长上下文分档费用丢失: got {cost}, expected 0.40"
            );
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // P0-03: v3 升级同时跨时区切换（UTC 10-31 20:00Z -> Asia/Taipei 11-01），含完整与部分失源双场景
    {
        // 3a. 完整 100k：零双计，10 月 0 / 11 月 100k / needs_timezone_rebase = 0
        let home = history_test_home("c340-p0-03a");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let line = claude_line(
            Some("p03-a"),
            "2026-10-31T20:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        std::fs::write(proj.join("a.jsonl"), format!("{line}\n")).unwrap();
        init_v3_db(
            &db,
            "INSERT INTO agent_state VALUES ('claude-code','2026-10-31T23:00:00Z','2026-10-31T23:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-10-31',100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}','2026-10-31T23:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-10-31','qwen3.7-plus',0,100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-10','qwen3.7-plus',0,100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');",
        );
        let req = make_req(&home, &db, "2026-11-15T12:00:00+08:00", "Asia/Taipei", 60);
        for round in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(
                month_sum(claude, "2026-10"),
                0,
                "P0-03a 第 {round} 次 10 月双计"
            );
            assert_eq!(
                month_sum(claude, "2026-11"),
                100_000,
                "P0-03a 第 {round} 次 11 月应 100k"
            );
            assert_eq!(daily_total(claude), 100_000);
        }
        std::fs::remove_dir_all(&home).ok();

        // 3b. 部分失源 200k（100k 失源 + 100k 可见）：保留 200k 且 needs_timezone_rebase=1，恢复后收敛且清 0
        let home = history_test_home("c340-p0-03b");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let l_lost = claude_line(
            Some("p03-lost"),
            "2026-10-31T03:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        let l_live = claude_line(
            Some("p03-live"),
            "2026-10-31T20:00:00.000Z",
            "qwen3.7-plus",
            100_000,
            0,
        );
        std::fs::write(proj.join("live.jsonl"), format!("{l_live}\n")).unwrap();
        init_v3_db(
            &db,
            "INSERT INTO agent_state VALUES ('claude-code','2026-10-31T23:00:00Z','2026-10-31T23:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-10-31',200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}','2026-10-31T23:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-10-31','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-10','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');",
        );
        let req = make_req(&home, &db, "2026-11-15T12:00:00+08:00", "Asia/Taipei", 60);
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&out.artifact);
        assert_eq!(daily_total(claude), 200_000, "P0-03b 不得丢失失源 100k");
        let conn = rusqlite::Connection::open(&db).unwrap();
        let needs_rebase: i64 = conn
            .query_row(
                "SELECT needs_timezone_rebase FROM agent_state WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(
            needs_rebase, 1,
            "P0-03b 未恢复遗留异时区数据须保持 needs_timezone_rebase=1"
        );
        drop(conn);

        std::fs::write(proj.join("lost.jsonl"), format!("{l_lost}\n")).unwrap();
        let rec = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        assert_eq!(daily_total(claude_agent(&rec.artifact)), 200_000);
        let conn = rusqlite::Connection::open(&db).unwrap();
        let needs_rebase_after: i64 = conn
            .query_row(
                "SELECT needs_timezone_rebase FROM agent_state WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(
            needs_rebase_after, 0,
            "P0-03b 恢复后须清零 needs_timezone_rebase"
        );
        std::fs::remove_dir_all(&home).ok();
    }

    // P0-04: (a) 跨月去重 + 60k 独立失源 5 次保持 160,500；(b) 同键 100,100 + 100,500 移走 100,500 后不退化
    {
        // 4a
        let home = history_test_home("c340-p0-04a");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let nov = claude_line(
            Some("p04-k"),
            "2026-11-30T23:59:59.000Z",
            "qwen3.7-plus",
            100_000,
            100,
        );
        let dec = claude_line(
            Some("p04-k"),
            "2026-12-01T00:00:01.000Z",
            "qwen3.7-plus",
            100_000,
            500,
        );
        std::fs::write(proj.join("cross.jsonl"), format!("{nov}\n{dec}\n")).unwrap();
        // 模拟真实旧版 Collector 同步落盘的 request-log.sqlite：p04-k 已增至 100,500，另有 Dec01 独立 60,000 请求
        let probe_home = history_test_home("c340-p0-04a-probe");
        let probe_proj = probe_home.join("claude");
        std::fs::create_dir_all(&probe_proj).unwrap();
        std::fs::write(probe_proj.join("cross.jsonl"), format!("{nov}\n{dec}\n")).unwrap();
        std::fs::write(
            probe_proj.join("lost60k.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    Some("p04-lost-60k"),
                    "2026-12-01T08:00:00.000Z",
                    "qwen3.7-plus",
                    60_000,
                    0
                )
            ),
        )
        .unwrap();
        let probe_req = make_req(
            &probe_home,
            &probe_home.join("probe.sqlite"),
            "2026-12-15T12:00:00Z",
            "UTC",
            60,
        );
        let _ = collect_agent_usage_with_dependencies(&probe_req, &empty_http()).unwrap();
        std::fs::copy(
            probe_home.join("request-log.sqlite"),
            home.join("request-log.sqlite"),
        )
        .unwrap();
        {
            let rconn = rusqlite::Connection::open(home.join("request-log.sqlite")).unwrap();
            rconn
                .execute("UPDATE request_log_sync SET mapping = 5", [])
                .unwrap();
        }
        std::fs::remove_dir_all(&probe_home).ok();
        init_v3_db(
            &db,
            "INSERT INTO agent_state VALUES ('claude-code','2026-12-02T12:00:00Z','2026-12-02T12:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-11-30T23:59:59Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}');",
        );
        let req = make_req(&home, &db, "2026-12-15T12:00:00Z", "UTC", 60);
        for round in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(
                daily_total(claude),
                160_500,
                "P0-04a 第 {round} 次误扣独立 60k"
            );
            assert_eq!(month_sum(claude, "2026-11"), 100_500);
            assert_eq!(month_sum(claude, "2026-12"), 60_000);
        }
        std::fs::remove_dir_all(&home).ok();

        // 4b: 同键 100,100 + 100,500 分两文件，移走 100,500 文件后历史与 request_log 均保持 100,500
        let home = history_test_home("c340-p0-04b");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let req_db = home.join("request-log.sqlite");
        let f_small = proj.join("small.jsonl");
        let f_large = proj.join("large.jsonl");
        std::fs::write(
            &f_small,
            format!(
                "{}\n",
                claude_line(
                    Some("same-k"),
                    "2026-12-10T03:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    100
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f_large,
            format!(
                "{}\n",
                claude_line(
                    Some("same-k"),
                    "2026-12-10T03:01:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    500
                )
            ),
        )
        .unwrap();
        let req = make_req(&home, &db, "2026-12-15T12:00:00Z", "UTC", 30);
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        std::fs::remove_file(&f_large).unwrap();
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        assert_eq!(
            daily_total(claude_agent(&out.artifact)),
            100_500,
            "P0-04b 部分失源不得令同键最大值退化"
        );
        let req_conn = rusqlite::Connection::open(&req_db).unwrap();
        let req_tokens: i64 = req_conn
            .query_row("SELECT input + output FROM request_log", [], |r| r.get(0))
            .unwrap();
        assert_eq!(req_tokens, 100_500);
        std::fs::remove_dir_all(&home).ok();
    }

    // P0-05: 无稳定键贡献移走排序靠前文件，剩余文件下标变化不得重复入账（5 次保持 200,000）
    {
        let home = history_test_home("c340-p0-05-unkeyed");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let fa = proj.join("a.jsonl");
        let fb = proj.join("b.jsonl");
        std::fs::write(
            &fa,
            format!(
                "{}\n",
                claude_line(None, "2026-12-10T03:00:00.000Z", "qwen3.7-plus", 100_000, 0)
            ),
        )
        .unwrap();
        std::fs::write(
            &fb,
            format!(
                "{}\n",
                claude_line(None, "2026-12-10T04:00:00.000Z", "qwen3.7-plus", 100_000, 0)
            ),
        )
        .unwrap();
        let req = make_req(&home, &db, "2026-12-15T12:00:00Z", "UTC", 30);
        let first = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        assert_eq!(daily_total(claude_agent(&first.artifact)), 200_000);

        std::fs::remove_file(&fa).unwrap();
        for round in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            assert_eq!(
                daily_total(claude_agent(&out.artifact)),
                200_000,
                "P0-05 第 {round} 次不得因枚举顺序变化重复入账"
            );
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // P0-06: Codex 两份各 100k，移走一份再新增 150k -> 日/月/request_log 均为 350,000 且 agent_unit 有 3 行
    {
        let home = history_test_home("c340-p0-06-codex");
        let codex_dir = home.join("codex");
        std::fs::create_dir_all(&codex_dir).unwrap();
        let db = home.join("usage-history.sqlite");
        let req_db = home.join("request-log.sqlite");
        let codex_line = |ts: &str, input: u64| {
            json!({
                "timestamp": ts,
                "type": "event_msg",
                "payload": {
                    "type": "token_count",
                    "info": {
                        "last_token_usage": {
                            "input_tokens": input,
                            "output_tokens": 0,
                            "cached_input_tokens": 0
                        }
                    }
                }
            })
            .to_string()
        };
        let f1 = codex_dir.join("rollout-1.jsonl");
        let f2 = codex_dir.join("rollout-2.jsonl");
        let f3 = codex_dir.join("rollout-3.jsonl");
        std::fs::write(
            &f1,
            format!("{}\n", codex_line("2026-12-10T03:00:00.000Z", 100_000)),
        )
        .unwrap();
        std::fs::write(
            &f2,
            format!("{}\n", codex_line("2026-12-10T04:00:00.000Z", 100_000)),
        )
        .unwrap();
        let req = make_req(&home, &db, "2026-12-15T12:00:00Z", "UTC", 30);
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        std::fs::remove_file(&f1).unwrap();
        std::fs::write(
            &f3,
            format!("{}\n", codex_line("2026-12-10T05:00:00.000Z", 150_000)),
        )
        .unwrap();
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let codex = out.artifact["agents"]
            .as_array()
            .unwrap()
            .iter()
            .find(|a| a["id"] == "codex")
            .unwrap();
        assert_eq!(
            daily_total(codex),
            350_000,
            "P0-06 Codex 日账必须为 350,000"
        );
        assert_eq!(
            month_sum(codex, "2026-12"),
            350_000,
            "P0-06 Codex 月账必须为 350,000"
        );
        let h_conn = rusqlite::Connection::open(&db).unwrap();
        let unit_rows: i64 = h_conn
            .query_row(
                "SELECT COUNT(*) FROM agent_unit WHERE agent_id = 'codex'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(unit_rows, 3, "P0-06 Codex agent_unit 应记录 3 行");
        let rl_conn = rusqlite::Connection::open(&req_db).unwrap();
        let rl_total: i64 = rl_conn
            .query_row(
                "SELECT COALESCE(SUM(input + output), 0) FROM request_log WHERE agent_id = 'codex'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(
            rl_total, 350_000,
            "P0-06 Codex request_log 与历史台账必须同为 350,000"
        );
        std::fs::remove_dir_all(&home).ok();
    }

    // P1-02: 今日两笔各 100k（10 点与 11 点），移走 10 点文件后今日总量与逐小时汇总均为 200,000
    {
        let home = history_test_home("c340-p1-02-today-hours");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let f10 = proj.join("h10.jsonl");
        let f11 = proj.join("h11.jsonl");
        std::fs::write(
            &f10,
            format!(
                "{}\n",
                claude_line(
                    Some("h10"),
                    "2026-12-30T10:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            &f11,
            format!(
                "{}\n",
                claude_line(
                    Some("h11"),
                    "2026-12-30T11:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        let req = make_req(&home, &db, "2026-12-30T12:00:00Z", "UTC", 30);
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();

        std::fs::remove_file(&f10).unwrap();
        let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&out.artifact);
        assert_eq!(
            claude["today"]["total"], 200_000,
            "P1-02 今日总量应为 200,000"
        );
        let hours_sum: u64 = claude["hours"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|v| v.as_u64())
            .sum();
        assert_eq!(
            hours_sum, 200_000,
            "P1-02 逐小时汇总必须与今日总量 200,000 一致"
        );
        assert_eq!(claude["hours"][10], 100_000);
        assert_eq!(claude["hours"][11], 100_000);
        std::fs::remove_dir_all(&home).ok();
    }

    // P1-01: 目录权限 000 叠加切换时区 —— 区分「已有精确时间戳(agent_unit)」与「无时间戳 v3 遗留残量」
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        struct ModeGuard<'a>(&'a std::path::Path);
        impl Drop for ModeGuard<'_> {
            fn drop(&mut self) {
                let _ = std::fs::set_permissions(self.0, std::fs::Permissions::from_mode(0o755));
            }
        }

        // Case 1: 全部历史已在 agent_unit（含精确时间戳）-> 000 切区仍可精确重投影 150k 且 needs_timezone_rebase=0，恢复收敛 150k
        let home = history_test_home("c340-p1-01-exact");
        let proj = home.join("claude");
        let sub_denied = proj.join("d1");
        let sub_ok = proj.join("d2");
        std::fs::create_dir_all(&sub_denied).unwrap();
        std::fs::create_dir_all(&sub_ok).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(
            sub_denied.join("a.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    Some("p11-a"),
                    "2026-12-10T20:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            sub_ok.join("b.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    Some("p11-b"),
                    "2026-12-11T03:00:00.000Z",
                    "qwen3.7-plus",
                    50_000,
                    0
                )
            ),
        )
        .unwrap();
        let _ = collect_agent_usage_with_dependencies(
            &make_req(&home, &db, "2026-12-12T12:00:00Z", "UTC", 30),
            &empty_http(),
        )
        .unwrap();

        std::fs::set_permissions(&sub_denied, std::fs::Permissions::from_mode(0o000)).unwrap();
        let guard = ModeGuard(&sub_denied);
        let taipei_req = make_req(&home, &db, "2026-12-12T20:00:00+08:00", "Asia/Taipei", 30);
        let out = collect_agent_usage_with_dependencies(&taipei_req, &empty_http()).unwrap();
        assert_eq!(daily_total(claude_agent(&out.artifact)), 150_000);
        let conn = rusqlite::Connection::open(&db).unwrap();
        let needs_rebase: i64 = conn
            .query_row(
                "SELECT needs_timezone_rebase FROM agent_state WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(
            needs_rebase, 0,
            "P1-01 Case 1: agent_unit 含精确时间戳已完成重基"
        );
        drop(conn);
        drop(guard);
        let recovered = collect_agent_usage_with_dependencies(&taipei_req, &empty_http()).unwrap();
        assert_eq!(daily_total(claude_agent(&recovered.artifact)), 150_000);
        std::fs::remove_dir_all(&home).ok();

        // Case 2: 含无时间戳 v3 遗留残量 -> 000 切区保留 150k 且 needs_timezone_rebase=1，恢复后收敛为 0
        let home = history_test_home("c340-p1-01-legacy");
        let proj = home.join("claude");
        let sub_denied = proj.join("d1");
        let sub_ok = proj.join("d2");
        std::fs::create_dir_all(&sub_denied).unwrap();
        std::fs::create_dir_all(&sub_ok).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(
            sub_denied.join("a.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    Some("p11-la"),
                    "2026-12-10T20:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        std::fs::write(
            sub_ok.join("b.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    Some("p11-lb"),
                    "2026-12-11T03:00:00.000Z",
                    "qwen3.7-plus",
                    50_000,
                    0
                )
            ),
        )
        .unwrap();
        init_v3_db(
            &db,
            "INSERT INTO agent_state VALUES ('claude-code','2026-12-12T12:00:00Z','2026-12-12T12:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-12-10',100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}','2026-12-10T20:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-10','qwen3.7-plus',0,100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-11',50000,'{\"input\":50000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":50000}','2026-12-11T03:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-11','qwen3.7-plus',0,50000,'{\"input\":50000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":50000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,150000,'{\"input\":150000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":150000}');",
        );
        std::fs::set_permissions(&sub_denied, std::fs::Permissions::from_mode(0o000)).unwrap();
        let guard = ModeGuard(&sub_denied);
        let taipei_req = make_req(&home, &db, "2026-12-12T20:00:00+08:00", "Asia/Taipei", 30);
        let out = collect_agent_usage_with_dependencies(&taipei_req, &empty_http()).unwrap();
        assert_eq!(daily_total(claude_agent(&out.artifact)), 150_000);
        let conn = rusqlite::Connection::open(&db).unwrap();
        let needs_rebase: i64 = conn
            .query_row(
                "SELECT needs_timezone_rebase FROM agent_state WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(
            needs_rebase, 1,
            "P1-01 Case 2: 未恢复遗留异时区数据必须保持 needs_timezone_rebase=1"
        );
        drop(conn);
        drop(guard);
        let recovered = collect_agent_usage_with_dependencies(&taipei_req, &empty_http()).unwrap();
        assert_eq!(daily_total(claude_agent(&recovered.artifact)), 150_000);
        let conn = rusqlite::Connection::open(&db).unwrap();
        let needs_rebase_after: i64 = conn
            .query_row(
                "SELECT needs_timezone_rebase FROM agent_state WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(
            needs_rebase_after, 0,
            "P1-01 Case 2: 权限恢复后须清零 needs_timezone_rebase"
        );
        std::fs::remove_dir_all(&home).ok();
    }
}

#[test]
fn c340_rework_v4_to_v5_post_v3_cross_month_and_v3_hours_upgrade() {
    let claude_line = |id: &str, ts: &str, model: &str, input: u64, output: u64| {
        serde_json::json!({
            "type": "assistant",
            "timestamp": ts,
            "message": {
                "id": id,
                "model": model,
                "usage": { "input_tokens": input, "output_tokens": output }
            }
        })
        .to_string()
    };
    let make_req =
        |home: &std::path::Path, db: &std::path::Path, now: &str, tz: &str, days: u64| {
            let mut req = history_request(home, db);
            req.context.insert("now".to_owned(), json!(now));
            req.context.insert("timezone".to_owned(), json!(tz));
            req.context.insert("days".to_owned(), json!(days));
            req
        };
    let claude_agent = |artifact: &serde_json::Value| -> serde_json::Value {
        artifact["agents"]
            .as_array()
            .unwrap()
            .iter()
            .find(|a| a["id"] == "claude-code")
            .unwrap()
            .clone()
    };
    let daily_total = |agent: &serde_json::Value| -> u64 {
        agent["daily"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|d| d["total"].as_u64())
            .sum()
    };
    let month_sum = |agent: &serde_json::Value, month: &str| -> u64 {
        agent["modelMonths"][month]
            .as_object()
            .map(|m| m.values().filter_map(|v| v.as_u64()).sum())
            .unwrap_or(0)
    };
    let init_v3_db = |db: &std::path::Path, insert_sql: &str| {
        let conn = rusqlite::Connection::open(db).unwrap();
        conn.execute_batch(
            "CREATE TABLE agent_day (agent_id TEXT NOT NULL, date TEXT NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (agent_id, date));
             CREATE TABLE agent_day_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_month_model (agent_id TEXT NOT NULL, month TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, month, model));
             CREATE TABLE agent_today_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_hour (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, hour));
             CREATE TABLE agent_hour_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, hour, model));
             CREATE TABLE agent_project (agent_id TEXT NOT NULL, date TEXT NOT NULL, project TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, project));
             CREATE TABLE agent_state (agent_id TEXT PRIMARY KEY, last_scan_at TEXT, last_found_at TEXT, derivation_version INTEGER NOT NULL DEFAULT 1, timezone TEXT, needs_timezone_rebase INTEGER NOT NULL DEFAULT 0);
             PRAGMA user_version = 3;",
        )
        .unwrap();
        conn.execute_batch(insert_sql).unwrap();
    };

    // 1. P0-01 (v4 -> v5): 已有修复前 v4 台账（无 legacy_timezone 列、已含 agent_unit + agent_legacy_day）
    //    连续 5 次采集不得报 LOCAL_HISTORY_STORE_UNAVAILABLE，始终保持 200,000 且 user_version=5
    {
        let home = history_test_home("c340-v4-to-v5-upgrade");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(
            proj.join("b.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    "msg-b",
                    "2026-12-10T04:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        // 先跑一次真实采集以拿到准确的 unit_key，然后构造修复前 v4 schema（缺 legacy_timezone 列）
        let probe_db = home.join("probe.sqlite");
        let probe_req = make_req(&home, &probe_db, "2026-12-20T12:00:00Z", "UTC", 30);
        let _ = collect_agent_usage_with_dependencies(&probe_req, &empty_http()).unwrap();
        let (unit_key, unit_ts, unit_json): (String, i64, String) = {
            let conn = rusqlite::Connection::open(&probe_db).unwrap();
            conn.query_row(
                "SELECT unit_key, timestamp_millis, bucket_json FROM agent_unit WHERE agent_id = 'claude-code'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .unwrap()
        };
        let conn = rusqlite::Connection::open(&db).unwrap();
        conn.execute_batch(
            "CREATE TABLE agent_day (agent_id TEXT NOT NULL, date TEXT NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (agent_id, date));
             CREATE TABLE agent_day_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_month_model (agent_id TEXT NOT NULL, month TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, month, model));
             CREATE TABLE agent_today_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_hour (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, hour));
             CREATE TABLE agent_hour_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, hour, model));
             CREATE TABLE agent_project (agent_id TEXT NOT NULL, date TEXT NOT NULL, project TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, project));
             CREATE TABLE agent_state (agent_id TEXT PRIMARY KEY, last_scan_at TEXT, last_found_at TEXT, derivation_version INTEGER NOT NULL DEFAULT 1, timezone TEXT, needs_timezone_rebase INTEGER NOT NULL DEFAULT 0);
             CREATE TABLE agent_unit (agent_id TEXT NOT NULL, unit_key TEXT NOT NULL, timestamp_millis INTEGER NOT NULL, model TEXT NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, unit_key));
             CREATE TABLE agent_legacy_day (agent_id TEXT NOT NULL, date TEXT NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (agent_id, date));
             CREATE TABLE agent_legacy_day_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_legacy_month_model (agent_id TEXT NOT NULL, month TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, month, model));
             PRAGMA user_version = 4;
             INSERT INTO agent_state VALUES ('claude-code','2026-12-10T12:00:00Z','2026-12-10T12:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-12-10',200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}','2026-12-10T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-10','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');
             INSERT INTO agent_legacy_day VALUES ('claude-code','2026-12-10',100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}','2026-12-10T12:00:00Z');
             INSERT INTO agent_legacy_day_model VALUES ('claude-code','2026-12-10','qwen3.7-plus',0,100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');
             INSERT INTO agent_legacy_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');",
        )
        .unwrap();
        conn.execute(
            "INSERT INTO agent_unit (agent_id, unit_key, timestamp_millis, model, total, bucket_json) VALUES ('claude-code', ?1, ?2, 'qwen3.7-plus', 100000, ?3)",
            rusqlite::params![unit_key, unit_ts, unit_json],
        )
        .unwrap();
        drop(conn);

        let req = make_req(&home, &db, "2026-12-20T12:00:00Z", "UTC", 30);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            assert!(
                !out.diagnostics
                    .iter()
                    .any(|d| d.code == "LOCAL_HISTORY_STORE_UNAVAILABLE"),
                "v4->v5 run {run} must not fail with LOCAL_HISTORY_STORE_UNAVAILABLE: {:?}",
                out.diagnostics
            );
            let claude = claude_agent(&out.artifact);
            assert_eq!(daily_total(&claude), 200_000, "v4->v5 run {run} daily");
            assert_eq!(
                month_sum(&claude, "2026-12"),
                200_000,
                "v4->v5 run {run} month"
            );
        }
        let conn = rusqlite::Connection::open(&db).unwrap();
        let ver: i64 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap();
        assert_eq!(ver, 6, "v4 DB must upgrade to user_version=6");
        let legacy_tz: Option<String> = conn
            .query_row(
                "SELECT legacy_timezone FROM agent_state WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(legacy_tz.as_deref(), Some("UTC"));
        std::fs::remove_dir_all(&home).ok();
    }

    // 2. P0-04 (post-v3 跨月追加边界): v3 库含 Nov30 ReqA (100,100) + Dec01 独立 ReqB (60,000)；
    //    移走 ReqB 后向 ReqA 追加 Dec01 跨月记录（100,500），升级后 5 次均须保留 Nov=100,500, Dec=60,000, 合计 160,500；
    //    恢复 ReqB 后仍为 160,500。
    {
        let home = history_test_home("c340-p0-04-post-v3-cross-month");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(
            proj.join("a.jsonl"),
            format!(
                "{}\n{}\n",
                claude_line(
                    "req-cm",
                    "2026-11-30T23:59:50.000Z",
                    "qwen3.7-plus",
                    100_000,
                    100
                ),
                claude_line(
                    "req-cm",
                    "2026-12-01T00:05:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    500
                ),
            ),
        )
        .unwrap();
        init_v3_db(
            &db,
            "INSERT INTO agent_state VALUES ('claude-code','2026-12-01T12:00:00Z','2026-12-01T12:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',60000,'{\"input\":60000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":60000}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,60000,'{\"input\":60000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":60000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,60000,'{\"input\":60000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":60000}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 30);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(
                month_sum(&claude, "2026-11"),
                100_500,
                "P0-04-post-v3 run {run} Nov"
            );
            assert_eq!(
                month_sum(&claude, "2026-12"),
                60_000,
                "P0-04-post-v3 run {run} Dec"
            );
            assert_eq!(
                daily_total(&claude),
                160_500,
                "P0-04-post-v3 run {run} total"
            );
        }
        // 恢复独立 ReqB 后须收敛为 160,500（不双计）
        std::fs::write(
            proj.join("b.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    "req-b",
                    "2026-12-01T08:00:00.000Z",
                    "qwen3.7-plus",
                    60_000,
                    0
                )
            ),
        )
        .unwrap();
        let recovered = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&recovered.artifact);
        assert_eq!(month_sum(&claude, "2026-11"), 100_500);
        assert_eq!(month_sum(&claude, "2026-12"), 60_000);
        assert_eq!(daily_total(&claude), 160_500);
        std::fs::remove_dir_all(&home).ok();
    }

    // 3. P1-02 (真实 v3 升级保留可信小时归属): v3 库含今日 03h (100k) 与 04h (100k)，升级前移走 03h 文件；
    //    连续 5 次采集须保留 today=200k、h03=100k、h04=100k、hours_sum=200k；恢复 03h 后仍为 200k。
    {
        let home = history_test_home("c340-p1-02-v3-hours-upgrade");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(
            proj.join("h04.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    "h04",
                    "2026-12-30T04:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        init_v3_db(
            &db,
            "INSERT INTO agent_state VALUES ('claude-code','2026-12-30T05:00:00Z','2026-12-30T05:00:00Z',1,'UTC',0);
             INSERT INTO agent_day VALUES ('claude-code','2026-12-30',200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}','2026-12-30T05:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-30','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,200000,'{\"input\":200000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":200000}');
             INSERT INTO agent_hour VALUES ('claude-code','2026-12-30',3,100000);
             INSERT INTO agent_hour VALUES ('claude-code','2026-12-30',4,100000);
             INSERT INTO agent_hour_model VALUES ('claude-code','2026-12-30',3,'qwen3.7-plus',0,100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');
             INSERT INTO agent_hour_model VALUES ('claude-code','2026-12-30',4,'qwen3.7-plus',0,100000,'{\"input\":100000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100000}');",
        );
        let req = make_req(&home, &db, "2026-12-30T12:00:00Z", "UTC", 30);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(
                claude["today"]["total"], 200_000,
                "P1-02-v3 run {run} today"
            );
            assert_eq!(claude["hours"][3], 100_000, "P1-02-v3 run {run} h03");
            assert_eq!(claude["hours"][4], 100_000, "P1-02-v3 run {run} h04");
            let hours_sum: u64 = claude["hours"]
                .as_array()
                .unwrap()
                .iter()
                .filter_map(|v| v.as_u64())
                .sum();
            assert_eq!(hours_sum, 200_000, "P1-02-v3 run {run} hours sum");
        }
        // 恢复 03h 文件后不得双计
        std::fs::write(
            proj.join("h03.jsonl"),
            format!(
                "{}\n",
                claude_line(
                    "h03",
                    "2026-12-30T03:00:00.000Z",
                    "qwen3.7-plus",
                    100_000,
                    0
                )
            ),
        )
        .unwrap();
        let recovered = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        let claude = claude_agent(&recovered.artifact);
        assert_eq!(claude["today"]["total"], 200_000);
        assert_eq!(claude["hours"][3], 100_000);
        assert_eq!(claude["hours"][4], 100_000);
        let hours_sum: u64 = claude["hours"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|v| v.as_u64())
            .sum();
        assert_eq!(hours_sum, 200_000);
        std::fs::remove_dir_all(&home).ok();
    }
}

/// C340 (P0-04 / P2-01): 基于更新前 request_log 请求级证据的 R1–R9 跨月对账矩阵。
/// 验证：完全相同的历史聚合数据（R1 vs R4、R2 vs R5）依据请求级证据做出相反的精确决策；
/// 部分增长后只扣旧版实际写入额（R6）；单次扫描直接跨日（R7）；无证据时严禁破坏历史（R8）；
/// 以及同步跨时区升级（R9）。全部场景连续执行 5 次并验证源文件恢复收敛。
#[test]
fn c340_p0_04_request_evidence_r1_to_r9_matrix() {
    let claude_line = |id: &str, ts: &str, input: u64, output: u64| {
        json!({
            "type": "assistant",
            "timestamp": ts,
            "message": {
                "id": id,
                "model": "qwen3.7-plus",
                "usage": { "input_tokens": input, "output_tokens": output }
            }
        })
        .to_string()
    };
    let make_req =
        |home: &std::path::Path, db: &std::path::Path, now: &str, tz: &str, days: u64| {
            let mut req = history_request(home, db);
            req.context.insert("now".to_owned(), json!(now));
            req.context.insert("timezone".to_owned(), json!(tz));
            req.context.insert("days".to_owned(), json!(days));
            req
        };
    let claude_agent = |artifact: &serde_json::Value| -> serde_json::Value {
        artifact["agents"]
            .as_array()
            .unwrap()
            .iter()
            .find(|a| a["id"] == "claude-code")
            .unwrap()
            .clone()
    };
    let daily_total = |agent: &serde_json::Value| -> u64 {
        agent["daily"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|d| d["total"].as_u64())
            .sum()
    };
    let month_sum = |agent: &serde_json::Value, month: &str| -> u64 {
        agent["modelMonths"][month]
            .as_object()
            .map(|m| m.values().filter_map(|v| v.as_u64()).sum())
            .unwrap_or(0)
    };
    let seed_v3_history = |db: &std::path::Path, tz: &str, rows_sql: &str| {
        let conn = rusqlite::Connection::open(db).unwrap();
        conn.execute_batch(&format!(
            "CREATE TABLE agent_day (agent_id TEXT NOT NULL, date TEXT NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (agent_id, date));
             CREATE TABLE agent_day_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_month_model (agent_id TEXT NOT NULL, month TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, month, model));
             CREATE TABLE agent_today_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, model));
             CREATE TABLE agent_hour (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, hour));
             CREATE TABLE agent_hour_model (agent_id TEXT NOT NULL, date TEXT NOT NULL, hour INTEGER NOT NULL, model TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, bucket_json TEXT NOT NULL, PRIMARY KEY (agent_id, date, hour, model));
             CREATE TABLE agent_project (agent_id TEXT NOT NULL, date TEXT NOT NULL, project TEXT NOT NULL, ordinal INTEGER NOT NULL, total INTEGER NOT NULL, PRIMARY KEY (agent_id, date, project));
             CREATE TABLE agent_state (agent_id TEXT PRIMARY KEY, last_scan_at TEXT, last_found_at TEXT, derivation_version INTEGER NOT NULL DEFAULT 1, timezone TEXT, needs_timezone_rebase INTEGER NOT NULL DEFAULT 0);
             INSERT INTO agent_state VALUES ('claude-code','2026-12-01T12:00:00Z','2026-12-01T12:00:00Z',1,'{tz}',0);
             {rows_sql}
             PRAGMA user_version = 3;"
        ))
        .unwrap();
    };
    let seed_request_log_from_lines = |target_req_db: &std::path::Path, lines: &[String]| {
        let tmp = history_test_home("c340-req-seed");
        let proj = tmp.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        std::fs::write(proj.join("seed.jsonl"), format!("{}\n", lines.join("\n"))).unwrap();
        let req = make_req(
            &tmp,
            &tmp.join("h.sqlite"),
            "2026-12-05T12:00:00Z",
            "UTC",
            60,
        );
        let _ = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        std::fs::copy(tmp.join("request-log.sqlite"), target_req_db).unwrap();
        {
            let rconn = rusqlite::Connection::open(target_req_db).unwrap();
            rconn
                .execute("UPDATE request_log_sync SET mapping = 5", [])
                .unwrap();
        }
        std::fs::remove_dir_all(&tmp).ok();
    };

    let nov_a = claude_line("req-A", "2026-11-30T23:59:50.000Z", 100_000, 100);
    let dec_a_300 = claude_line("req-A", "2026-12-01T00:02:00.000Z", 100_000, 300);
    let dec_a_500 = claude_line("req-A", "2026-12-01T00:05:00.000Z", 100_000, 500);
    let dec_b_100500 = claude_line("req-B", "2026-12-01T00:05:00.000Z", 100_000, 500);
    let dec_b_160500 = claude_line("req-B", "2026-12-01T08:00:00.000Z", 160_000, 500);
    let dec_b_60000 = claude_line("req-B", "2026-12-01T08:00:00.000Z", 60_000, 0);

    // R4: 与 R1 完全相同的历史聚合 (Nov=100,100, Dec=100,500)，但 Dec 100,500 是独立失源的 req-B，
    //     旧版 request_log 中 req-A 仅 100,100 且 req-B 在 Dec01=100,500 -> 5 次均必须保留 201,000
    {
        let home = history_test_home("c340-matrix-r4");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(proj.join("a.jsonl"), format!("{nov_a}\n{dec_a_500}\n")).unwrap();
        seed_request_log_from_lines(
            &home.join("request-log.sqlite"),
            &[nov_a.clone(), dec_b_100500.clone()],
        );
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(month_sum(&claude, "2026-11"), 100_500, "R4 run {run} Nov");
            assert_eq!(month_sum(&claude, "2026-12"), 100_500, "R4 run {run} Dec");
            assert_eq!(daily_total(&claude), 201_000, "R4 run {run} total");
        }
        std::fs::write(proj.join("b.jsonl"), format!("{dec_b_100500}\n")).unwrap();
        let rec = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        assert_eq!(daily_total(&claude_agent(&rec.artifact)), 201_000);
        std::fs::remove_dir_all(&home).ok();
    }

    // R5: 与 R2 完全相同的历史聚合 (Nov=100,100, Dec=160,500)，但 Dec 160,500 是独立失源 req-B -> 5 次保留 261,000
    {
        let home = history_test_home("c340-matrix-r5");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(proj.join("a.jsonl"), format!("{nov_a}\n{dec_a_500}\n")).unwrap();
        seed_request_log_from_lines(
            &home.join("request-log.sqlite"),
            &[nov_a.clone(), dec_b_160500.clone()],
        );
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(month_sum(&claude, "2026-11"), 100_500, "R5 run {run} Nov");
            assert_eq!(month_sum(&claude, "2026-12"), 160_500, "R5 run {run} Dec");
            assert_eq!(daily_total(&claude), 261_000, "R5 run {run} total");
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // R6: 旧版双计额为 100,300 (+ 60k 独立失源 = 160,300)，升级前再增至 100,500 -> 仅精确扣减 100,300，Dec 保持 60,000
    {
        let home = history_test_home("c340-matrix-r6");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(
            proj.join("a.jsonl"),
            format!("{nov_a}\n{dec_a_300}\n{dec_a_500}\n"),
        )
        .unwrap();
        seed_request_log_from_lines(
            &home.join("request-log.sqlite"),
            &[nov_a.clone(), dec_a_300.clone(), dec_b_60000.clone()],
        );
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',160300,'{\"input\":160000,\"output\":300,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160300}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,160300,'{\"input\":160000,\"output\":300,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160300}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,160300,'{\"input\":160000,\"output\":300,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160300}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(month_sum(&claude, "2026-11"), 100_500, "R6 run {run} Nov");
            assert_eq!(month_sum(&claude, "2026-12"), 60_000, "R6 run {run} Dec");
            assert_eq!(daily_total(&claude), 160_500, "R6 run {run} total");
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // R7: 旧版单次扫描直接将跨日请求记入 Dec01（request_log occurred_at=Dec01）-> 升级纠偏至 Nov=100,500, Dec=0
    {
        let home = history_test_home("c340-matrix-r7");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(proj.join("a.jsonl"), format!("{nov_a}\n{dec_a_500}\n")).unwrap();
        seed_request_log_from_lines(
            &home.join("request-log.sqlite"),
            std::slice::from_ref(&dec_a_500),
        );
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-12-01',100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(month_sum(&claude, "2026-11"), 100_500, "R7 run {run} Nov");
            assert_eq!(month_sum(&claude, "2026-12"), 0, "R7 run {run} Dec");
            assert_eq!(daily_total(&claude), 100_500, "R7 run {run} total");
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // R8: request_log.sqlite 缺失（无请求级证据）-> 严禁盲扣 Dec01 可信历史，5 次稳定保守留存 201,000
    {
        let home = history_test_home("c340-matrix-r8");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(proj.join("a.jsonl"), format!("{nov_a}\n{dec_a_500}\n")).unwrap();
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(month_sum(&claude, "2026-11"), 100_500, "R8 run {run} Nov");
            assert_eq!(month_sum(&claude, "2026-12"), 100_500, "R8 run {run} Dec");
            assert_eq!(daily_total(&claude), 201_000, "R8 run {run} total");
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // R9: 旧版 UTC 双计 + 失源 60k，升级同时切换 Asia/Taipei -> 精确冲减 100,500、保留 60k 与 rebase=1，恢复后清零
    {
        let home = history_test_home("c340-matrix-r9");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(proj.join("a.jsonl"), format!("{nov_a}\n{dec_a_500}\n")).unwrap();
        seed_request_log_from_lines(
            &home.join("request-log.sqlite"),
            &[nov_a.clone(), dec_a_500.clone(), dec_b_60000.clone()],
        );
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,160500,'{\"input\":160000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":160500}');",
        );
        let req = make_req(&home, &db, "2026-12-05T20:00:00+08:00", "Asia/Taipei", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(month_sum(&claude, "2026-11"), 0, "R9 run {run} Nov");
            assert_eq!(month_sum(&claude, "2026-12"), 160_500, "R9 run {run} Dec");
            assert_eq!(daily_total(&claude), 160_500, "R9 run {run} total");
        }
        std::fs::write(proj.join("b.jsonl"), format!("{dec_b_60000}\n")).unwrap();
        let rec = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
        assert_eq!(daily_total(&claude_agent(&rec.artifact)), 160_500);
        let conn = rusqlite::Connection::open(&db).unwrap();
        let rebase: i64 = conn
            .query_row(
                "SELECT needs_timezone_rebase FROM agent_state WHERE agent_id = 'claude-code'",
                [],
                |r| r.get(0),
            )
            .unwrap();
        assert_eq!(rebase, 0, "R9 恢复 B 后须清零 needs_timezone_rebase");
        std::fs::remove_dir_all(&home).ok();
    }

    // R10 (顺序无关): 独立请求 B=60k 与跨月请求 A(50k->55k) 同在场，两组键序互换均须得 115,000（非 170,000）
    for (label, id_a, id_b) in [
        ("R10a", "req-A-order-1", "req-B-order-0"),
        ("R10b", "req-A-order-2", "req-B-order-9"),
    ] {
        let home = history_test_home(&format!("c340-matrix-{label}"));
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let a_nov = claude_line(id_a, "2026-11-30T23:59:50.000Z", 50_000, 0);
        let a_dec = claude_line(id_a, "2026-12-01T00:05:00.000Z", 55_000, 0);
        let b_dec = claude_line(id_b, "2026-12-01T08:00:00.000Z", 60_000, 0);
        std::fs::write(proj.join("a.jsonl"), format!("{a_nov}\n{a_dec}\n")).unwrap();
        std::fs::write(proj.join("b.jsonl"), format!("{b_dec}\n")).unwrap();
        seed_request_log_from_lines(&home.join("request-log.sqlite"), &[a_nov, a_dec, b_dec]);
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',50000,'{\"input\":50000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":50000}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,50000,'{\"input\":50000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":50000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,50000,'{\"input\":50000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":50000}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',115000,'{\"input\":115000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":115000}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,115000,'{\"input\":115000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":115000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,115000,'{\"input\":115000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":115000}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(
                month_sum(&claude, "2026-11"),
                55_000,
                "{label} run {run} Nov"
            );
            assert_eq!(
                month_sum(&claude, "2026-12"),
                60_000,
                "{label} run {run} Dec"
            );
            assert_eq!(daily_total(&claude), 115_000, "{label} run {run} total");
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // R11a (证据暂缺后恢复收敛) + R11b (负例：升级后新建日志不得误触发，恢复后仍保留独立历史)
    {
        let home = history_test_home("c340-matrix-r11a");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        std::fs::write(proj.join("a.jsonl"), format!("{nov_a}\n{dec_a_500}\n")).unwrap();
        let bak_req_db = home.join("orig-request-log.sqlite");
        seed_request_log_from_lines(&bak_req_db, &[nov_a.clone(), dec_a_500.clone()]);
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,100100,'{\"input\":100000,\"output\":100,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100100}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,100500,'{\"input\":100000,\"output\":500,\"cacheRead\":0,\"cacheCreation\":0,\"total\":100500}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        // 缺少原始日志连跑 2 次：第 1 次会生成 mapping=6 的新日志，第 2 次绝不可被新日志误导
        for run in 1..=2 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            assert_eq!(
                daily_total(&claude_agent(&out.artifact)),
                201_000,
                "R11a missing run {run}"
            );
        }
        // 恢复原始 mapping=5 日志后，连跑 5 次收敛为 100,500
        for suffix in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(home.join(format!("request-log.sqlite{suffix}")));
        }
        std::fs::copy(&bak_req_db, home.join("request-log.sqlite")).unwrap();
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(
                month_sum(&claude, "2026-11"),
                100_500,
                "R11a restored run {run} Nov"
            );
            assert_eq!(
                month_sum(&claude, "2026-12"),
                0,
                "R11a restored run {run} Dec"
            );
            assert_eq!(
                daily_total(&claude),
                100_500,
                "R11a restored run {run} total"
            );
        }
        std::fs::remove_dir_all(&home).ok();
    }

    // R12 (同起始日独立失源 B=60k + 跨月增长 A 50k->55k): 5 次保持 115,000（绝不误扣 5,000），恢复 B 后仍 115,000
    {
        let home = history_test_home("c340-matrix-r12");
        let proj = home.join("claude");
        std::fs::create_dir_all(&proj).unwrap();
        let db = home.join("usage-history.sqlite");
        let a_nov = claude_line("req-A-r12", "2026-11-30T23:59:50.000Z", 50_000, 0);
        let a_dec = claude_line("req-A-r12", "2026-12-01T00:05:00.000Z", 55_000, 0);
        let b_nov = claude_line("req-B-r12", "2026-11-30T10:00:00.000Z", 60_000, 0);
        std::fs::write(proj.join("a.jsonl"), format!("{a_nov}\n{a_dec}\n")).unwrap();
        seed_request_log_from_lines(
            &home.join("request-log.sqlite"),
            &[a_nov, a_dec, b_nov.clone()],
        );
        seed_v3_history(
            &db,
            "UTC",
            "INSERT INTO agent_day VALUES ('claude-code','2026-11-30',110000,'{\"input\":110000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":110000}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-11-30','qwen3.7-plus',0,110000,'{\"input\":110000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":110000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-11','qwen3.7-plus',0,110000,'{\"input\":110000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":110000}');
             INSERT INTO agent_day VALUES ('claude-code','2026-12-01',55000,'{\"input\":55000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":55000}','2026-12-01T12:00:00Z');
             INSERT INTO agent_day_model VALUES ('claude-code','2026-12-01','qwen3.7-plus',0,55000,'{\"input\":55000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":55000}');
             INSERT INTO agent_month_model VALUES ('claude-code','2026-12','qwen3.7-plus',0,55000,'{\"input\":55000,\"output\":0,\"cacheRead\":0,\"cacheCreation\":0,\"total\":55000}');",
        );
        let req = make_req(&home, &db, "2026-12-05T12:00:00Z", "UTC", 60);
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            let claude = claude_agent(&out.artifact);
            assert_eq!(month_sum(&claude, "2026-11"), 115_000, "R12 run {run} Nov");
            assert_eq!(month_sum(&claude, "2026-12"), 0, "R12 run {run} Dec");
            assert_eq!(daily_total(&claude), 115_000, "R12 run {run} total");
        }
        std::fs::write(proj.join("b.jsonl"), format!("{b_nov}\n")).unwrap();
        for run in 1..=5 {
            let out = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
            assert_eq!(
                daily_total(&claude_agent(&out.artifact)),
                115_000,
                "R12 recovery run {run}"
            );
        }
        std::fs::remove_dir_all(&home).ok();
    }
}
