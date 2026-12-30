//! 本机来源: agent 行合并、缓存热路径、价卡选择与来源说明。

use crate::{
    collect_agent_usage, collect_agent_usage_with_dependencies, finalize_local_agent,
    LocalAgentResult, LOCAL_SOURCE_NOTICE,
};
use serde_json::json;
use std::sync::atomic::AtomicUsize;

use crate::tests_support::*;

/// C046: 用量合并失败必须可见 —— agent 降级为 partial 且 note 说明缺失,
/// 不得继续对外报 ok 而静默丢数据。
#[test]
fn local_agent_merge_failure_is_visible_not_silent() {
    use collector_domain::{CollectionWindow, PricingTable, UsageContribution};

    let context: serde_json::Map<String, serde_json::Value> = serde_json::from_value(json!({
        "now": "2026-07-28T12:00:00+08:00",
        "timezone": "Asia/Shanghai",
        "days": 3
    }))
    .unwrap();
    let window = CollectionWindow::from_context(&context).unwrap();
    let pricing = PricingTable::new(std::collections::HashMap::new());

    // 构造不可合并的 contribution: 某天不在当前窗口 day_list 内
    let mut invalid = UsageContribution {
        by_day: std::collections::BTreeMap::new(),
        models_by_month: std::collections::BTreeMap::new(),
        models_today: Vec::new(),
        projects_today: Vec::new(),
        hours: Vec::new(),
        models_by_day: std::collections::BTreeMap::new(),
        hour_models_today: std::collections::BTreeMap::new(),
    };
    invalid.by_day.insert(
        "1999-01-01".to_owned(),
        collector_domain::TokenBucket {
            input: 1,
            output: 1,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
            total: 2,
            ..Default::default()
        },
    );

    let source = LocalAgentResult {
        found: true,
        contribution: invalid,
        requests: collector_domain::RequestRows::default(),
        diagnostic: None,
        notice: None,
        history_note: None,
    };
    let agent = finalize_local_agent(
        &window,
        "claude-code",
        "Claude Code",
        &source,
        "本机会话聚合",
        "unavailable",
        "未发现会话记录",
        &pricing,
    );
    assert_eq!(
        agent.status, "partial",
        "合并失败必须降级为 partial, 不得静默报 ok"
    );
    assert!(
        agent.note.contains("合并失败"),
        "note 必须说明数据不完整: {}",
        agent.note
    );
}

#[test]
fn source_metrics_follow_the_stable_local_source_order() {
    let home =
        std::env::temp_dir().join(format!("bruce-source-metrics-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&home);
    std::fs::create_dir_all(home.join(".kimi-code/sessions")).unwrap();
    let mut request = request(&["localSessions"]);
    request.context.insert(
        "home".to_owned(),
        serde_json::Value::String(home.to_string_lossy().into_owned()),
    );
    // 隔离 dsh: $DSH_HOME 会让默认路径指向开发者的真实 ~/.dsh, 用例必须显式覆盖。
    // 隔离请求库: Windows 上 resolve_request_log_path 固定用 LOCALAPPDATA,
    // 不注入覆盖会把夹具请求行写进开发机/CI 的真实库 (C250)。
    request.context.insert(
        "paths".to_owned(),
        json!({
            "dsh_sessions": home.join("dsh/sessions"),
            "request_log_db": home.join("request-log.sqlite")
        }),
    );

    let output = collect_agent_usage_with_dependencies(
        &request,
        &FixtureHttp {
            calls: AtomicUsize::new(0),
            body: Vec::new(),
        },
    )
    .unwrap();

    assert_eq!(
        output
            .source_metrics
            .iter()
            .map(|metric| metric.source_id.as_str())
            .collect::<Vec<_>>(),
        vec![
            "kimi-code-cli",
            "kimi-work",
            "claude-code",
            "codex",
            "codebuddy",
            "grok",
            "opencode",
            "pi",
            "zcode",
            "dsh",
            "antigravity",
        ]
    );
    assert!(output.artifact.get("sources").is_none());
    let _ = std::fs::remove_dir_all(home);
}

#[test]
fn warm_jsonl_sources_keep_agent_results_and_skip_body_parsing() {
    let home = std::env::temp_dir().join(format!(
        "bruce-warm-jsonl-sources-test-{}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&home);
    let kimi_work = home.join("kimi-work");
    let claude = home.join("claude/project");
    let codebuddy = home.join("codebuddy/project");
    let grok = home.join("grok/sessions/project/session");
    let pi = home.join("pi");
    let dsh = home.join("dsh/sessions/workspace-dir/session-a");
    for path in [&kimi_work, &claude, &codebuddy, &grok, &pi, &dsh] {
        std::fs::create_dir_all(path).unwrap();
    }
    std::fs::write(
        kimi_work.join("session.jsonl"),
        json!({
            "type": "usage.record",
            "time": 1_788_912_000_000_i64,
            "model": "kimi-k2",
            "usage": {"inputOther": 10, "output": 2}
        })
        .to_string(),
    )
    .unwrap();
    std::fs::write(
        claude.join("session.jsonl"),
        json!({
            "type": "assistant",
            "timestamp": "2026-09-09T04:00:00Z",
            "message": {
                "id": "warm-claude-message",
                "model": "claude-sonnet",
                "usage": {"input_tokens": 11, "output_tokens": 3}
            }
        })
        .to_string(),
    )
    .unwrap();
    std::fs::write(
        codebuddy.join("session.jsonl"),
        json!({
            "type": "message",
            "role": "assistant",
            "timestamp": 1_789_128_000_000_i64,
            "message": {"usage": {"input_tokens": 12, "output_tokens": 4}},
            "providerData": {"model": "codebuddy-model", "messageId": "warm-codebuddy-message"}
        })
        .to_string(),
    )
    .unwrap();
    std::fs::write(
        grok.join("conversation.jsonl"),
        json!({"type": "assistant", "content": "abcdefgh"}).to_string(),
    )
    .unwrap();
    std::fs::write(
        pi.join("session.jsonl"),
        json!({
            "type": "message",
            "message": {
                "role": "assistant",
                "timestamp": 1_789_128_000_000_i64,
                "model": "pi-model",
                "usage": {"input": 13, "output": 5}
            }
        })
        .to_string(),
    )
    .unwrap();
    // C189: dsh 夹具用未压缩 .jsonl (生产环境为 .jsonl.zstd), 同样走按文件签名缓存。
    std::fs::write(
        dsh.join("session.v4.jsonl"),
        [
            json!({"type": "session", "version": 4, "cwd": "/workspace/warm-dsh-project"})
                .to_string(),
            json!({
                "type": "assistant/message",
                "time": 1_788_912_000_000_i64,
                "data": {
                    "message": {"id": "warm-dsh-message", "source": {"model": "deepseek-flash"}},
                    "usage": {"inputTokens": 14, "outputTokens": 6, "cacheReadTokens": 2}
                }
            })
            .to_string(),
        ]
        .join("\n")
            + "\n",
    )
    .unwrap();

    let mut request = request(&["localSessions"]);
    request.context.insert(
        "home".to_owned(),
        serde_json::Value::String(home.to_string_lossy().into_owned()),
    );
    request
        .context
        .insert("now".to_owned(), json!("2026-09-09T12:00:00+08:00"));
    request
        .context
        .insert("timezone".to_owned(), json!("Asia/Shanghai"));
    request.context.insert("days".to_owned(), json!(14));
    request.context.insert(
        "paths".to_owned(),
        json!({
            "kimi_cli_sessions": home.join("kimi-cli").to_string_lossy(),
            "daimon_kimi_sessions": kimi_work,
            "claude_projects": home.join("claude"),
            "codex_sessions": home.join("codex"),
            "orca_home": home.join("orca"),
            "grok_home": home.join("grok"),
            "pi_sessions": pi,
            "opencode_db": home.join("opencode.db"),
            "zcode_db": home.join("zcode.db"),
            "codebuddy_projects": home.join("codebuddy"),
            "dsh_sessions": home.join("dsh/sessions"),
            // C250: Windows 请求库路径不跟随 home, 必须显式注入。
            "request_log_db": home.join("request-log.sqlite")
        }),
    );

    let first = collect_agent_usage_with_dependencies(
        &request,
        &FixtureHttp {
            calls: AtomicUsize::new(0),
            body: Vec::new(),
        },
    )
    .unwrap();
    let second = collect_agent_usage_with_dependencies(
        &request,
        &FixtureHttp {
            calls: AtomicUsize::new(0),
            body: Vec::new(),
        },
    )
    .unwrap();

    assert_eq!(first.artifact["agents"], second.artifact["agents"]);
    assert!(second.scan_stats.cache_hits > 0);
    assert_eq!(second.scan_stats.json_lines_parsed, 0);
    for source_id in ["kimi-work", "claude-code", "codebuddy", "grok", "pi", "dsh"] {
        let metric = second
            .source_metrics
            .iter()
            .find(|metric| metric.source_id == source_id)
            .expect("source metric should be present");
        assert!(metric.stats.cache_hits > 0, "{source_id} should be warm");
        assert_eq!(
            metric.stats.json_lines_parsed, 0,
            "{source_id} should not parse JSONL"
        );
    }
    let dsh_agent = second.artifact["agents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|agent| agent["id"] == "dsh")
        .unwrap();
    assert_ne!(dsh_agent["status"], "not_found", "dsh 行应产出用量");
    assert_eq!(dsh_agent["today"]["total"], 22, "14 + 6 + 2");
    let _ = std::fs::remove_dir_all(home);
}

#[test]
fn codex_warm_cache_preserves_found_status() {
    let home = std::env::temp_dir().join(format!(
        "bruce-codex-warm-cache-test-{}",
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&home);
    let codex_root = home.join("codex");
    let rollout = codex_root.join("2026/07/28/rollout-warm.jsonl");
    std::fs::create_dir_all(rollout.parent().unwrap()).unwrap();
    std::fs::write(
        &rollout,
        br#"{"timestamp":"2026-07-28T04:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":10,"cached_input_tokens":2,"output_tokens":3}}}}
"#,
    )
    .unwrap();

    let empty = home.join("empty");
    let empty_paths = [
        ("kimi_cli_sessions", empty.join("kimi-cli")),
        ("daimon_kimi_sessions", empty.join("kimi-work")),
        ("claude_projects", empty.join("claude")),
        ("orca_codex_sessions", empty.join("orca-sessions")),
        ("orca_home", empty.join("orca-home")),
        ("grok_home", empty.join("grok")),
        ("pi_sessions", empty.join("pi")),
        ("opencode_db", empty.join("opencode.db")),
        ("zcode_db", empty.join("zcode.db")),
        ("codebuddy_projects", empty.join("codebuddy")),
        ("dsh_sessions", empty.join("dsh")),
    ];
    let paths = empty_paths
        .into_iter()
        .map(|(key, path)| {
            (
                key.to_owned(),
                serde_json::Value::String(path.to_string_lossy().into_owned()),
            )
        })
        .chain(std::iter::once((
            "codex_sessions".to_owned(),
            serde_json::Value::String(codex_root.to_string_lossy().into_owned()),
        )))
        // C250: Windows 请求库路径不跟随 home, 必须显式注入。
        .chain(std::iter::once((
            "request_log_db".to_owned(),
            serde_json::Value::String(
                home.join("request-log.sqlite")
                    .to_string_lossy()
                    .into_owned(),
            ),
        )))
        .collect();
    let mut request = request(&["localSessions"]);
    request.context.insert(
        "home".to_owned(),
        serde_json::Value::String(home.to_string_lossy().into_owned()),
    );
    request.context.insert(
        "now".to_owned(),
        serde_json::Value::String("2026-07-28T12:00:00+08:00".to_owned()),
    );
    request
        .context
        .insert("timezone".to_owned(), json!("Asia/Shanghai"));
    request.context.insert("days".to_owned(), json!(3));
    request
        .context
        .insert("paths".to_owned(), serde_json::Value::Object(paths));

    let first = collect_agent_usage_with_dependencies(
        &request,
        &FixtureHttp {
            calls: AtomicUsize::new(0),
            body: Vec::new(),
        },
    )
    .unwrap();
    let second = collect_agent_usage_with_dependencies(
        &request,
        &FixtureHttp {
            calls: AtomicUsize::new(0),
            body: Vec::new(),
        },
    )
    .unwrap();

    let first_codex = first.artifact["agents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|agent| agent["id"] == "codex")
        .unwrap();
    let second_codex = second.artifact["agents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|agent| agent["id"] == "codex")
        .unwrap();
    assert_ne!(first_codex["status"], "not_found");
    assert_ne!(second_codex["status"], "not_found");
    let _ = std::fs::remove_dir_all(home);
}

/// C119: Orca 内置 Codex 的会话计入 Codex 行, artifact 不输出 Orca 行。
#[test]
fn orca_sessions_count_toward_codex_and_no_orca_row_is_emitted() {
    let home =
        std::env::temp_dir().join(format!("bruce-orca-into-codex-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&home);
    let rollout = |root: &std::path::Path, name: &str, input: u64, output: u64| {
        let path = root.join("2026/07/28").join(name);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(
            &path,
            format!(
                "{}\n",
                json!({"timestamp": "2026-07-28T04:00:00Z", "type": "event_msg",
                    "payload": {"type": "token_count", "info": {"last_token_usage":
                        {"input_tokens": input, "cached_input_tokens": 0, "output_tokens": output}}}})
            ),
        )
        .unwrap();
    };
    let codex_root = home.join("codex");
    let orca_home = home.join("orca");
    let orca_sessions = orca_home.join("codex-runtime-home/home/sessions");
    rollout(&codex_root, "rollout-cli.jsonl", 10, 3);
    rollout(&orca_sessions, "rollout-orca.jsonl", 7, 2);

    let empty = home.join("empty");
    let mut paths = serde_json::Map::new();
    for (key, path) in [
        ("kimi_cli_sessions", empty.join("kimi-cli")),
        ("daimon_kimi_sessions", empty.join("kimi-work")),
        ("claude_projects", empty.join("claude")),
        ("grok_home", empty.join("grok")),
        ("pi_sessions", empty.join("pi")),
        ("opencode_db", empty.join("opencode.db")),
        ("zcode_db", empty.join("zcode.db")),
        ("codebuddy_projects", empty.join("codebuddy")),
        ("dsh_sessions", empty.join("dsh")),
        ("codex_sessions", codex_root),
        ("orca_home", orca_home),
        ("orca_codex_sessions", orca_sessions),
        // C250: Windows 请求库路径不跟随 home, 必须显式注入。
        ("request_log_db", home.join("request-log.sqlite")),
    ] {
        paths.insert(key.to_owned(), json!(path.to_string_lossy()));
    }
    let mut request = request(&["localSessions"]);
    for (key, value) in [
        ("home", json!(home.to_string_lossy())),
        ("now", json!("2026-07-28T12:00:00+08:00")),
        ("timezone", json!("Asia/Shanghai")),
        ("days", json!(3)),
        ("paths", serde_json::Value::Object(paths)),
    ] {
        request.context.insert(key.to_owned(), value);
    }
    let output = collect_agent_usage_with_dependencies(
        &request,
        &FixtureHttp {
            calls: AtomicUsize::new(0),
            body: Vec::new(),
        },
    )
    .unwrap();
    let agents = output.artifact["agents"].as_array().unwrap();
    assert!(
        agents.iter().all(|agent| agent["id"] != "orca"),
        "不再输出 Orca 行"
    );
    let codex = agents.iter().find(|agent| agent["id"] == "codex").unwrap();
    assert_eq!(codex["status"], "ok");
    assert_eq!(
        codex["today"]["total"], 22,
        "Codex CLI 13 + Orca 内置 Codex 9 均计入 Codex 行"
    );
    let _ = std::fs::remove_dir_all(home);
}

#[test]
fn application_pricing_table_selection_logic() {
    // Test 1: valid pricingCatalog is accepted and used
    let mut req = request(&[]);
    req.context.insert(
        "pricingCatalog".to_string(),
        json!({
            "schemaVersion": 1,
            "updatedAt": "2026-10-31",
            "models": [
                {
                    "model": "dynamic-model",
                    "displayName": "Dynamic Model",
                    "vendor": "Dynamic",
                    "input": 10.0,
                    "output": 50.0,
                    "note": "dynamic"
                }
            ]
        }),
    );
    let res = collect_agent_usage(&req);
    assert!(res.is_ok());

    // Test 2: invalid pricingCatalog falls back to builtin without failing
    let mut bad_req = request(&[]);
    bad_req.context.insert(
        "pricingCatalog".to_string(),
        json!({
            "schemaVersion": 999,
            "updatedAt": "invalid",
            "models": []
        }),
    );
    let bad_res = collect_agent_usage(&bad_req);
    assert!(bad_res.is_ok());

    // Test 3: older updatedAt falls back to builtin baseline
    let mut stale_req = request(&[]);
    stale_req.context.insert(
        "pricingCatalog".to_string(),
        json!({
            "schemaVersion": 1,
            "updatedAt": "2020-01-01",
            "models": [
                {
                    "model": "stale-model",
                    "displayName": "Stale",
                    "vendor": "Stale",
                    "input": 1.0,
                    "output": 1.0,
                    "note": "stale"
                }
            ]
        }),
    );
    let stale_res = collect_agent_usage(&stale_req);
    assert!(stale_res.is_ok());
}

#[test]
fn finalize_local_agent_with_dynamic_catalog_and_overrides() {
    use collector_domain::{CollectionWindow, PricingTable, UsageContributionBuilder, UsageSample};
    use std::collections::HashMap;

    let context: serde_json::Map<String, serde_json::Value> = serde_json::from_value(json!({
        "now": "2026-07-28T12:00:00+08:00",
        "timezone": "Asia/Shanghai",
        "days": 1
    }))
    .unwrap();
    let window = CollectionWindow::from_context(&context).unwrap();
    let mut builder = UsageContributionBuilder::new(window.clone());
    assert!(builder.record(
        UsageSample {
            timestamp_millis: 1_785_211_200_000,
            model: Some("dynamic-test-model"),
            project: None,
            input: 1_000_000,
            output: 1_000_000,
            cache_read: 0,
            cache_creation: 0,
            cache_creation_1h: 0,
        },
        &PricingTable::default(),
    ));
    let contribution = builder.contribution();
    let local_result = LocalAgentResult {
        found: true,
        contribution,
        requests: collector_domain::RequestRows::default(),
        diagnostic: None,
        notice: None,
        history_note: None,
    };

    // Construct dynamic catalog: dynamic-test-model @ $2 / $10
    let dynamic_catalog = vec![collector_domain::pricing::CatalogModel {
        model: "dynamic-test-model".to_string(),
        display_name: "Dynamic Test".to_string(),
        vendor: "Dynamic".to_string(),
        input: 2.0,
        output: 10.0,
        cache_read: None,
        cache_write: None,
        note: "Dynamic".to_string(),
        listed: true,
        alias_of: None,
        peak: None,
        long_context: None,
    }];

    let pricing_table = PricingTable::with_catalog(&dynamic_catalog, HashMap::new());
    let agent = finalize_local_agent(
        &window,
        "test_agent",
        "Test Agent",
        &local_result,
        "note",
        "unavailable",
        "missing",
        &pricing_table,
    );

    // 1M in * $2 + 1M out * $10 = $12
    assert_eq!(agent.today_cost_usd, Some(12.0));

    // Now with user override: input $5 -> 1M * $5 + 1M * $10 = $15
    let mut overrides = HashMap::new();
    overrides.insert(
        "dynamic-test-model".to_string(),
        collector_domain::ModelPricingOverride {
            input_price_per_million: Some(5.0),
            ..Default::default()
        },
    );
    let overridden_table = PricingTable::with_catalog(&dynamic_catalog, overrides);
    let overridden_agent = finalize_local_agent(
        &window,
        "test_agent",
        "Test Agent",
        &local_result,
        "note",
        "unavailable",
        "missing",
        &overridden_table,
    );
    assert_eq!(overridden_agent.today_cost_usd, Some(15.0));
}

// MARK: - T26: 用量历史台账

fn has_diagnostic(diagnostics: &[collector_domain::Diagnostic], code: &str, stage: &str) -> bool {
    diagnostics
        .iter()
        .any(|diagnostic| diagnostic.code == code && diagnostic.stage == stage)
}

/// C198: 来源说明 (Codex 会话副本分叉合并, C190) 只输出信息级 LOCAL_SOURCE_NOTICE —— agent 保持 ok、
/// note 附说明、envelope 不升级为 Partial; 同一轮的真实读取故障 (OpenCode 库不可解析)
/// 仍为 error + LOCAL_SOURCE_SCHEMA_INCOMPATIBLE。
#[test]
fn source_notice_stays_informational_while_source_fault_stays_error() {
    let home = history_test_home("source-notice");
    let history_db = home.join("usage-history.sqlite");
    for (copy, input) in [("a", 100_u64), ("b", 1_000)] {
        let dir = home.join("codex").join(copy);
        std::fs::create_dir_all(&dir).unwrap();
        let line = json!({
            "timestamp": "2026-07-28T03:00:00Z",
            "type": "event_msg",
            "payload": {"type": "token_count", "info": {"last_token_usage": {
                "input_tokens": input, "cached_input_tokens": 0, "output_tokens": 5
            }}}
        });
        std::fs::write(dir.join("rollout-c198.jsonl"), format!("{line}\n")).unwrap();
    }
    std::fs::write(home.join("opencode.db"), b"not a sqlite database").unwrap();
    let request = history_request(&home, &history_db);

    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    let codex = agent(&output.artifact, "codex");
    assert_eq!(
        codex["status"], "ok",
        "副本取舍是说明, 不得把 Codex 置 error"
    );
    let note = codex["note"].as_str().unwrap_or_default();
    assert!(
        note.starts_with("额度见下方 Codex 账号") && note.contains("会话副本已分叉"),
        "note 保留来源原说明并附上副本说明: {note}"
    );
    assert!(codex["today"]["total"].as_u64().unwrap_or(0) > 0);
    assert!(
        has_diagnostic(&output.diagnostics, LOCAL_SOURCE_NOTICE, "codex"),
        "副本取舍须以信息级诊断输出"
    );
    let schema_fault = "LOCAL_SOURCE_SCHEMA_INCOMPATIBLE";
    assert!(!has_diagnostic(&output.diagnostics, schema_fault, "codex"));

    let opencode = agent(&output.artifact, "opencode");
    assert_eq!(opencode["status"], "error", "真实读取故障不得被降级");
    assert!(has_diagnostic(
        &output.diagnostics,
        schema_fault,
        "opencode"
    ));
    assert_eq!(
        collector_domain::response_status(true, &output.diagnostics),
        collector_domain::ResponseStatus::Partial,
        "故障仍使 envelope 为 Partial"
    );

    // 只剩说明时 envelope 为 Success。
    std::fs::remove_file(home.join("opencode.db")).unwrap();
    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert!(has_diagnostic(
        &output.diagnostics,
        LOCAL_SOURCE_NOTICE,
        "codex"
    ));
    assert_eq!(
        collector_domain::response_status(true, &output.diagnostics),
        collector_domain::ResponseStatus::Success,
        "信息级说明不得触发 Partial: {:?}",
        output.diagnostics
    );

    std::fs::remove_dir_all(&home).ok();
}

/// C193: 来源 usage 键改名 (Claude message.usage → message.token_usage) → 口径哨兵说明经
/// LOCAL_SOURCE_NOTICE 输出, Claude 仍为 ok、envelope 不 Partial。
#[test]
fn usage_drift_sentinel_is_a_notice_not_an_error() {
    let home = history_test_home("usage-drift");
    let history_db = home.join("usage-history.sqlite");
    let claude = home.join("claude").join("demo");
    std::fs::create_dir_all(&claude).unwrap();
    let lines: String = (0..5)
        .map(|index| {
            json!({
                "type": "assistant",
                "timestamp": format!("2026-07-28T03:0{index}:00Z"),
                "message": {
                    "id": format!("drift-{index}"),
                    "model": "claude-sonnet",
                    "token_usage": {"input_tokens": 100, "output_tokens": 10}
                }
            })
            .to_string()
                + "\n"
        })
        .collect();
    std::fs::write(claude.join("session.jsonl"), lines).unwrap();
    let request = history_request(&home, &history_db);
    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    let claude = claude_agent(&output.artifact);
    assert_eq!(claude["status"], "ok", "哨兵说明不得把 agent 置 error");
    assert!(
        claude["note"]
            .as_str()
            .unwrap_or_default()
            .contains("疑似来源 usage 字段口径变化"),
        "{}",
        claude["note"]
    );
    assert!(has_diagnostic(
        &output.diagnostics,
        LOCAL_SOURCE_NOTICE,
        "claude-code"
    ));
    assert_eq!(
        collector_domain::response_status(true, &output.diagnostics),
        collector_domain::ResponseStatus::Success
    );
    std::fs::remove_dir_all(&home).ok();
}

/// C198: 说明附在 note 后且不改变状态; 故障优先, 说明不覆盖故障说明。
#[test]
fn finalize_local_agent_appends_notice_without_changing_status() {
    use collector_domain::{CollectionWindow, PricingTable, UsageContributionBuilder};

    let context: serde_json::Map<String, serde_json::Value> = serde_json::from_value(json!({
        "now": "2026-07-28T12:00:00+08:00",
        "timezone": "Asia/Shanghai",
        "days": 3
    }))
    .unwrap();
    let window = CollectionWindow::from_context(&context).unwrap();
    let pricing = PricingTable::new(std::collections::HashMap::new());
    let finalize = |diagnostic: Option<&str>, history_note: Option<&str>| {
        let source = LocalAgentResult {
            found: history_note.is_none(),
            contribution: UsageContributionBuilder::new(window.clone()).contribution(),
            requests: collector_domain::RequestRows::default(),
            diagnostic: diagnostic.map(str::to_owned),
            notice: Some("缓存已重建".to_owned()),
            history_note: history_note.map(str::to_owned),
        };
        finalize_local_agent(
            &window,
            "codex",
            "Codex",
            &source,
            "本机会话聚合",
            "not_found",
            "未发现会话记录",
            &pricing,
        )
    };

    let ok = finalize(None, None);
    assert_eq!(ok.status, "ok");
    assert_eq!(ok.note, "本机会话聚合 (缓存已重建)");

    let history = finalize(None, Some("显示已保存的历史用量"));
    assert_eq!(history.status, "history");
    assert_eq!(history.note, "显示已保存的历史用量 (缓存已重建)");

    let fault = finalize(Some("本机 codex 数据库schema 不兼容"), None);
    assert_eq!(fault.status, "error");
    assert_eq!(fault.note, "本机 codex 数据库schema 不兼容");
}

/// T26: 从未使用的 agent 不得因占位而写入 0 行或变成 history。
#[test]
fn empty_sources_keep_placeholder_status() {
    let home = history_test_home("empty-sources");
    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);

    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    let agent = claude_agent(&output.artifact);
    assert_eq!(agent["status"], "not_found");
    assert_eq!(agent["note"], "未发现会话记录");
    assert_eq!(daily_total(agent), 0);

    std::fs::remove_dir_all(&home).ok();
}

/// design/14: Claude 请求行写入独立库, 连续两轮幂等且不影响 artifact。
/// C249: CodeBuddy 经共享 DedupedAggregator 也会产出请求行, 但不在请求日志范围内,
/// 聚合照常计入而请求库不落行。
#[test]
fn request_log_rows_are_idempotent_and_keep_aggregate_parity() {
    use collector_request_log::{RequestLogFilter, RequestLogStore};

    let home = history_test_home("request-log-rows");
    let claude = home.join("claude").join("project");
    std::fs::create_dir_all(&claude).unwrap();
    std::fs::write(
        claude.join("session.jsonl"),
        concat!(
            r#"{"type":"assistant","message":{"id":"msg_request_1","#,
            r#""model":"claude-opus-5-5","stop_reason":"end_turn","#,
            r#""usage":{"input_tokens":10,"output_tokens":2,"#,
            r#""cache_read_input_tokens":3,"cache_creation_input_tokens":4}},"#,
            r#""timestamp":"2026-07-28T03:00:00Z","sessionId":"session-1"}"#,
            "\n"
        ),
    )
    .unwrap();
    let codebuddy = home.join("codebuddy").join("project");
    std::fs::create_dir_all(&codebuddy).unwrap();
    std::fs::write(
        codebuddy.join("session.jsonl"),
        serde_json::json!({
            "type": "message",
            "role": "assistant",
            "timestamp": 1_785_207_600_000_i64,
            "message": {"usage": {"input_tokens": 12, "output_tokens": 4}},
            "providerData": {"model": "codebuddy-model", "messageId": "request-log-scope"}
        })
        .to_string(),
    )
    .unwrap();
    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);

    let first = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    let second = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(first.artifact["agents"], second.artifact["agents"]);
    assert_eq!(claude_agent(&first.artifact)["today"]["total"], 19);
    let codebuddy_agent = first.artifact["agents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|agent| agent["id"] == "codebuddy")
        .unwrap();
    assert_eq!(
        codebuddy_agent["today"]["total"], 16,
        "范围外来源聚合不受影响"
    );

    let store = RequestLogStore::open(&home.join("request-log.sqlite")).unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page: 0,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1, "重复运行不得重复插入, 范围外来源不得落库");
    assert_eq!(page.entries[0].agent_id, "claude-code");
    let entry = &page.entries[0];
    assert_eq!(entry.input, 10);
    assert_eq!(entry.output, 2);
    assert_eq!(entry.cache_read, 3);
    assert_eq!(entry.cache_creation, 4);
    assert_eq!(entry.model.as_deref(), Some("claude-opus-5-5"));
    assert!(entry.cost_usd.is_some(), "claude-opus-5-5 应命中内置价卡");
    let baseline_cost = entry.cost_usd.unwrap();

    // C260: 第二轮来源缓存全命中且价卡指纹一致 → 跳过全量重放, 仍执行保留期清理。
    assert_eq!(first.metrics.request_log_replay_skipped, 0);
    assert_eq!(second.metrics.request_log_replay_skipped, 1);
    assert!(
        !home.join("request-log.sqlite.replay.json").exists(),
        "版本记在请求日志库内, C317 之前的旁路标记应被清理"
    );

    // 价卡指纹变化必须触发重放, 并按新价重算历史行。
    let mut repriced = request.clone();
    repriced.context.insert(
        "pricingOverrides".to_owned(),
        json!({"claude-opus-5-5": {"inputPricePerMillion": 100.0}}),
    );
    let third = collect_agent_usage_with_dependencies(&repriced, &empty_http()).unwrap();
    assert_eq!(
        third.metrics.request_log_replay_skipped, 0,
        "价卡变化必须重放"
    );
    let page = RequestLogStore::open(&home.join("request-log.sqlite"))
        .unwrap()
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page: 0,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert!(
        page.entries[0].cost_usd.unwrap() > baseline_cost,
        "覆盖价必须写入请求日志"
    );
    let fourth = collect_agent_usage_with_dependencies(&repriced, &empty_http()).unwrap();
    // C273: 失败时附带缓存事件计数, 便于 Windows 复现时定位。
    let stats = &fourth.scan_stats;
    assert_eq!(
        fourth.metrics.request_log_replay_skipped,
        1,
        "同价卡再次跳过; scan_stats: appends={} rebuilds={} corrupt={} invalid={} del={} io={}",
        stats.cache_appends,
        stats.cache_rebuilds,
        stats.cache_corruptions,
        stats.cache_invalidations,
        stats.cache_deletions,
        stats.io_errors
    );

    std::fs::remove_dir_all(&home).ok();
}

/// C315: 逐轮只写变化行得到的请求日志, 与同一份数据一次全量写入逐行一致;
/// 库内被删掉的行由下一次每日校准补回。
#[test]
fn incremental_request_log_matches_a_full_replay_and_is_calibrated_daily() {
    use collector_request_log::{RequestLogEntry, RequestLogFilter, RequestLogStore};

    let home = history_test_home("request-log-incremental");
    let project = home.join("claude").join("project");
    std::fs::create_dir_all(&project).unwrap();
    let line = |id: &str, minute: u32, output: u64| {
        let line = json!({
            "type": "assistant",
            "message": {
                "id": id, "model": "claude-opus-5-5", "stop_reason": "end_turn",
                "usage": {"input_tokens": 10, "output_tokens": output}
            },
            "timestamp": format!("2026-07-28T03:{minute:02}:00Z")
        });
        format!("{line}\n")
    };
    let write = |name: &str, body: String| std::fs::write(project.join(name), body).unwrap();
    let request = history_request(&home, &home.join("usage-history.sqlite"));
    let db = home.join("request-log.sqlite");
    let rows = |db: &std::path::Path| -> Vec<RequestLogEntry> {
        let filter = RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page_size: 200,
            ..RequestLogFilter::default()
        };
        RequestLogStore::open(db)
            .unwrap()
            .query(&filter)
            .unwrap()
            .entries
    };
    let run = |request: &collector_domain::BridgeRequest| {
        let metrics = collect_agent_usage_with_dependencies(request, &empty_http())
            .unwrap()
            .metrics;
        (
            metrics.request_log_rows_written,
            metrics.request_log_replay_skipped,
        )
    };

    let base: String = (0..40).map(|i| line(&format!("m{i}"), i, 5)).collect();
    write("a.jsonl", base.clone());
    assert_eq!(run(&request), (40, 0));
    write("a.jsonl", base.clone() + &line("m40", 40, 7));
    assert_eq!(run(&request), (1, 0), "追加一条只写一行");
    write("b.jsonl", line("m3", 3, 50) + &line("m41", 41, 9));
    assert_eq!(run(&request), (2, 0), "跨文件去重后变化的行与新增行");
    write("a.jsonl", base + &line("m40", 40, 7) + "not json\n");
    assert_eq!(run(&request), (0, 1), "来源变化但请求行不变时不写");

    let incremental = rows(&db);
    assert_eq!(incremental.len(), 42);
    let mut fresh = request.clone();
    let full_db = home.join("full.sqlite");
    fresh.context["paths"]["request_log_db"] = json!(full_db);
    run(&fresh);
    assert_eq!(rows(&full_db), incremental);

    rusqlite::Connection::open(&db)
        .unwrap()
        .execute("DELETE FROM request_log WHERE rowid % 3 = 0", [])
        .unwrap();
    assert_eq!(run(&request), (0, 1), "当天来源不变时不检查库内行");
    let mut tomorrow = request.clone();
    tomorrow
        .context
        .insert("now".to_owned(), json!("2026-07-29T09:00:00+08:00"));
    assert_eq!(run(&tomorrow).1, 0);
    assert_eq!(rows(&db), incremental, "每日校准补回缺失的行");
    std::fs::remove_dir_all(&home).ok();
}

/// C273: 行数不变但请求行内容变化时必须重放, 跳过判定不依赖缓存事件计数。
#[test]
fn request_log_replays_when_row_content_changes_without_row_count_change() {
    use collector_request_log::{RequestLogFilter, RequestLogStore};

    let home = history_test_home("request-log-content");
    let claude = home.join("claude").join("project");
    std::fs::create_dir_all(&claude).unwrap();
    let session = claude.join("session.jsonl");
    let write_session = |input_tokens: u64| {
        std::fs::write(
            &session,
            json!({
                "type": "assistant",
                "message": {
                    "id": "msg_content_1",
                    "model": "claude-opus-5-5",
                    "stop_reason": "end_turn",
                    "usage": {"input_tokens": input_tokens, "output_tokens": 2}
                },
                "timestamp": "2026-07-28T03:00:00Z",
                "sessionId": "session-1"
            })
            .to_string()
                + "\n",
        )
        .unwrap();
    };
    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);

    write_session(10);
    let first = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(first.metrics.request_log_replay_skipped, 0);
    let second = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(
        second.metrics.request_log_replay_skipped, 1,
        "来源不变应跳过重放"
    );

    // 同一条请求的 input 10 -> 3000: 行数不变, 内容签名必须失配并重放。
    write_session(3_000);
    let third = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(
        third.metrics.request_log_replay_skipped, 0,
        "行内容变化必须重放"
    );
    let store = RequestLogStore::open(&home.join("request-log.sqlite")).unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page: 0,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1, "同一请求不得重复插入");
    assert_eq!(page.entries[0].input, 3_000, "重放必须更新库内行");

    let fourth = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(
        fourth.metrics.request_log_replay_skipped, 1,
        "内容稳定后再次跳过"
    );

    std::fs::remove_dir_all(&home).ok();
}

/// C249: 本轮无首批来源请求行时仍清理已有请求库的过期明细; 库不存在时不创建。
#[test]
fn request_log_prunes_expired_rows_without_new_entries_and_never_creates_a_store() {
    use collector_request_log::{RequestLogEntry, RequestLogFilter, RequestLogStore};

    let home = history_test_home("request-log-prune");
    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);
    let store_path = home.join("request-log.sqlite");

    let idle = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert!(!store_path.exists(), "无请求行时不得凭空创建请求库");
    assert_eq!(idle.metrics.request_log_rows_written, 0);

    let now = 1_785_211_200_000_i64; // history_request 的 now
    let day = 86_400_000_i64;
    {
        let mut store = RequestLogStore::open(&store_path).unwrap();
        store
            .merge(
                &[
                    RequestLogEntry::exact("claude-code", "expired", now - 40 * day),
                    RequestLogEntry::exact("claude-code", "recent", now - day),
                ],
                0,
            )
            .unwrap();
    }
    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(output.metrics.request_log_rows_pruned, 1);
    let page = RequestLogStore::open(&store_path)
        .unwrap()
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1);
    assert_eq!(page.entries[0].request_key, "recent");

    std::fs::remove_dir_all(&home).ok();
}

/// C249: 范围内来源的截断给出信息级说明并计入指标 (范围外来源不报);
/// pricing_model 记录实际命中的价卡键而非请求模型名。
#[test]
fn request_log_reports_truncation_and_stores_the_matched_price_key() {
    use collector_domain::{
        CollectionWindow, PricingTable, RequestRecord, RequestRows, UsageContributionBuilder,
        LOCAL_SOURCE_NOTICE,
    };
    use collector_request_log::{RequestLogFilter, RequestLogStore};
    use std::collections::BTreeMap;

    let home = history_test_home("request-log-truncation");
    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);
    let window = CollectionWindow::from_context(&request.context).unwrap();
    let http = empty_http();
    let context = crate::RunContext::new(
        &request,
        window.clone(),
        &http,
        crate::RuntimeLimits::default(),
    )
    .unwrap();
    let agent = |rows: Vec<RequestRecord>, truncated: usize| crate::LocalAgentResult {
        found: true,
        contribution: UsageContributionBuilder::new(window.clone()).contribution(),
        requests: RequestRows {
            rows,
            truncated,
            ..RequestRows::default()
        },
        diagnostic: None,
        notice: None,
        history_note: None,
    };
    let row = RequestRecord {
        key: "dated".to_owned(),
        timestamp_millis: 1_785_207_600_000,
        model: Some("claude-opus-5-5-20261001".to_owned()),
        raw_model: Some("claude-opus-5-5-20261001".to_owned()),
        provider_id: None,
        project: None,
        input: 1_000,
        output: 200,
        cache_read: 0,
        cache_creation: 0,
        cache_creation_1h: 0,
        fidelity: "exact".to_owned(),
        timing: None,
    };
    let mut agents = BTreeMap::new();
    agents.insert("claude-code".to_owned(), agent(vec![row], 3));
    agents.insert("codebuddy".to_owned(), agent(Vec::new(), 5));

    let mut diagnostics = Vec::new();
    crate::persist_request_logs(
        &context,
        &agents,
        &PricingTable::default(),
        &mut diagnostics,
    );

    assert_eq!(diagnostics.len(), 1, "{diagnostics:?}");
    assert_eq!(diagnostics[0].code, LOCAL_SOURCE_NOTICE);
    assert_eq!(diagnostics[0].stage, "claude-code");
    assert!(
        diagnostics[0].message.contains("较早的 3 条"),
        "{}",
        diagnostics[0].message
    );
    let metrics = context.metrics.snapshot();
    assert_eq!(metrics.request_log_rows_truncated, 3);
    assert_eq!(metrics.request_log_rows_written, 1);

    let entry = RequestLogStore::open(&home.join("request-log.sqlite"))
        .unwrap()
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap()
        .entries
        .remove(0);
    assert_eq!(entry.pricing_model.as_deref(), Some("claude-opus-5-5"));
    assert!(entry.cost_usd.is_some_and(|cost| cost > 0.0));

    std::fs::remove_dir_all(&home).ok();
}

/// C253: artifact 总额只在「无任何已计价 agent」时为 None；$0 定价仍算已计价。
#[test]
fn artifact_total_cost_keeps_zero_priced_agents() {
    assert_eq!(
        crate::total_cost_of([Some(0.0), None].into_iter()),
        Some(0.0)
    );
    assert_eq!(crate::total_cost_of([None, None].into_iter()), None);
    assert_eq!(
        crate::total_cost_of([Some(1.5), Some(0.0)].into_iter()),
        Some(1.5)
    );
}

/// C260 维护陷阱修正: 重放标记的计价指纹必须包含计价逻辑探针, 且探针真正命中价卡
/// (全部未计价时指纹对逻辑变化不敏感, 等于没有守卫)。
#[test]
fn request_log_pricing_fingerprint_folds_real_cost_probes() {
    use collector_domain::{ModelPricingOverride, PricingTable, RequestRecord};
    use std::collections::HashMap;

    let builtin = PricingTable::default();
    let priced = crate::REQUEST_COST_PROBES
        .iter()
        .filter(|(model, timestamp_millis, input, _)| {
            let probe = RequestRecord {
                key: String::new(),
                timestamp_millis: *timestamp_millis,
                model: Some((*model).to_owned()),
                raw_model: None,
                provider_id: None,
                project: None,
                input: *input,
                output: 0,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
                fidelity: String::new(),
                timing: None,
            };
            crate::request_cost(&builtin, &probe).0.is_some()
        })
        .count();
    assert!(
        priced >= crate::REQUEST_COST_PROBES.len() - 3,
        "探针须大多命中内置价卡才能感知计价逻辑变化 (命中 {priced})"
    );

    let fingerprint = crate::request_log_pricing_fingerprint(&builtin);
    assert_eq!(
        fingerprint,
        crate::request_log_pricing_fingerprint(&PricingTable::default()),
        "同一价卡与代码下指纹必须稳定 (否则每轮都会重放)"
    );
    assert_ne!(
        fingerprint,
        builtin.fingerprint(),
        "指纹必须折入计价探针结果, 而不只是价卡内容"
    );
    let overrides: HashMap<String, ModelPricingOverride> = serde_json::from_value(json!({
        "claude-opus-5-5": {"inputPricePerMillion": 100.0}
    }))
    .unwrap();
    assert_ne!(
        fingerprint,
        crate::request_log_pricing_fingerprint(&PricingTable::new(overrides)),
        "价卡变化仍须使指纹变化"
    );
}

/// 构造一个 schema v2 请求库 (无 provider_id 列) 供迁移用例使用。
fn create_request_log_v2_database(path: &std::path::Path) {
    let connection = rusqlite::Connection::open(path).unwrap();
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
            INSERT INTO request_log (agent_id, request_key, occurred_at, input, output)
            VALUES ('claude-code', 'legacy-v2', 1785207600000, 1, 2);",
        )
        .unwrap();
}

/// design/17 §4.2.1: v2→v3 迁移当轮算作重放; 该轮没有给出行的来源不登记版本,
/// 下一轮仍被要求给出全部行。迁移完成后的空轮按普通跳过判定工作。
#[test]
fn request_log_v2_migration_does_not_record_sources_without_rows() {
    use collector_domain::{CollectionWindow, PricingTable, RequestRows, UsageContributionBuilder};
    use collector_local::RequestDemand;
    use collector_request_log::RequestLogStore;
    use std::collections::BTreeMap;

    let home = history_test_home("request-log-v2-migration-empty");
    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);
    let window = CollectionWindow::from_context(&request.context).unwrap();
    let http = empty_http();
    let context = crate::RunContext::new(
        &request,
        window.clone(),
        &http,
        crate::RuntimeLimits::default(),
    )
    .unwrap();
    let db = home.join("request-log.sqlite");
    create_request_log_v2_database(&db);
    let pricing = PricingTable::default();
    let demand = |agent: &str| {
        let plan = crate::RequestLogPlan::new(&context, &pricing);
        match plan.demand(agent) {
            RequestDemand::Since(revision) => Some(revision.to_owned()),
            RequestDemand::All => None,
            RequestDemand::Skip => panic!("{agent} 应参与请求日志"),
        }
    };
    assert_eq!(demand("claude-code"), None);

    let agents = BTreeMap::from([(
        "claude-code".to_owned(),
        crate::LocalAgentResult {
            found: true,
            contribution: UsageContributionBuilder::new(window.clone()).contribution(),
            requests: RequestRows {
                revision: Some("revision-1".to_owned()),
                ..RequestRows::default()
            },
            diagnostic: None,
            notice: None,
            history_note: None,
        },
    )]);
    let persist = || {
        let mut diagnostics = Vec::new();
        crate::persist_request_logs(&context, &agents, &pricing, &mut diagnostics);
        assert!(diagnostics.is_empty(), "{diagnostics:?}");
        context.metrics.snapshot().request_log_replay_skipped
    };
    assert_eq!(persist(), 0, "迁移当轮不得计为跳过");
    assert_eq!(demand("claude-code"), None, "迁移当轮没有行时不得登记版本");
    let store = RequestLogStore::open(&db).unwrap();
    assert_eq!(store.schema_version().unwrap(), 3);
    let page = store
        .query(&collector_request_log::RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page_size: 50,
            ..collector_request_log::RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1, "迁移保留原有行");
    assert_eq!(page.entries[0].provider_id, None);
    drop(store);

    assert_eq!(persist(), 1);
    assert_eq!(demand("claude-code").as_deref(), Some("revision-1"));
    let plan = crate::RequestLogPlan::new(&context, &pricing);
    assert_eq!(plan.demand("grok"), RequestDemand::Skip);

    std::fs::remove_dir_all(&home).ok();
}

/// design/17 §4.2.2/§4.2.8: 真实会话链路 (Claude JSONL → 解析缓存 → 请求库重放)
/// 传递 provider_id，且 credential 不进入请求库/重放标记/解析缓存。
#[test]
fn request_log_replay_persists_claude_provider_id_end_to_end() {
    use collector_request_log::{RequestLogFilter, RequestLogStore};

    let home = history_test_home("request-log-provider-e2e");
    let project = home.join("claude").join("project");
    std::fs::create_dir_all(&project).unwrap();
    let session = project.join("session.jsonl");
    let lines = [
        json!({
            "type": "api-request-route",
            "provider": "anthropic",
            "credential": "fixture-secret-value-e2e",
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
                "id": "m-provider-e2e",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 100, "output_tokens": 20 }
            }
        })
        .to_string(),
    ];
    std::fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();
    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);

    let first = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(first.metrics.request_log_replay_skipped, 0);
    let store = RequestLogStore::open(&home.join("request-log.sqlite")).unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.total, 1);
    assert_eq!(page.entries[0].provider_id.as_deref(), Some("anthropic"));
    assert_eq!(page.stats.providers.len(), 1);
    assert_eq!(
        page.stats.providers[0].provider_id.as_deref(),
        Some("anthropic")
    );
    drop(store);

    let second = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(
        second.metrics.request_log_replay_skipped, 1,
        "provider stable so replay can be skipped"
    );
    let store = RequestLogStore::open(&home.join("request-log.sqlite")).unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.entries[0].provider_id.as_deref(), Some("anthropic"));
    drop(store);

    // Changing the routed provider must invalidate the replay signature and update the row.
    let rewritten = std::fs::read_to_string(&session)
        .unwrap()
        .replace("\"provider\": \"anthropic\"", "\"provider\": \"openai\"")
        .replace("\"provider\":\"anthropic\"", "\"provider\":\"openai\"");
    assert!(rewritten.contains("openai"));
    std::fs::write(&session, rewritten).unwrap();
    let third = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();
    assert_eq!(
        third.metrics.request_log_replay_skipped, 0,
        "provider_id change must alter the source signature and force replay"
    );
    let store = RequestLogStore::open(&home.join("request-log.sqlite")).unwrap();
    let page = store
        .query(&RequestLogFilter {
            start: 0,
            end: i64::MAX,
            page_size: 50,
            ..RequestLogFilter::default()
        })
        .unwrap();
    assert_eq!(page.entries[0].provider_id.as_deref(), Some("openai"));
    drop(store);

    // Credential must not leak into request log, replay marker or parse caches.
    fn walk_files(root: &std::path::Path, out: &mut Vec<std::path::PathBuf>) {
        if let Ok(entries) = std::fs::read_dir(root) {
            for entry in entries.flatten() {
                let path = entry.path();
                if path.is_dir() {
                    walk_files(&path, out);
                } else if path.is_file() {
                    out.push(path);
                }
            }
        }
    }
    let mut files = Vec::new();
    walk_files(&home, &mut files);
    for path in files {
        if path == session {
            continue;
        }
        let body = std::fs::read(&path).unwrap_or_default();
        assert!(
            !String::from_utf8_lossy(&body).contains("fixture-secret-value-e2e"),
            "credential leaked into {}",
            path.display()
        );
    }
    std::fs::remove_dir_all(&home).ok();
}

/// C043 / C314: 一个来源的解析代码 panic 时只降级该来源, 其余来源照常返回。
/// 依赖发布配置保持 panic = unwind, 故发布构建也应能通过:
/// `cargo test --release -p collector-application panicking_source`。
#[test]
fn panicking_source_only_degrades_itself() {
    use crate::{LocalSourceJob, RunContext, RuntimeLimits};
    use collector_domain::CollectionWindow;
    use collector_local::SourceScan;

    let home = history_test_home("panicking-source");
    let request = history_request(&home, &home.join("usage-history.sqlite"));
    let window = CollectionWindow::from_context(&request.context).unwrap();
    let http = empty_http();
    let limits = RuntimeLimits {
        local_workers: 2,
        ..RuntimeLimits::default()
    };
    let context = RunContext::new(&request, window.clone(), &http, limits).unwrap();
    let healthy = |source_id| LocalSourceJob {
        source_id,
        scan: Box::new(|| {
            let mut scan = SourceScan::empty(&window);
            scan.found = true;
            Ok(scan)
        }),
    };
    let jobs = vec![
        healthy("kimi-work"),
        LocalSourceJob {
            source_id: "codex",
            scan: Box::new(|| panic!("simulated parser failure")),
        },
        healthy("grok"),
        healthy("pi"),
    ];

    let results = crate::run_local_sources(&context, jobs).unwrap();

    let summary = results
        .iter()
        .map(|(scan, metric, warning)| {
            let code = warning.as_ref().map(|warning| warning.code.as_str());
            (metric.source_id.as_str(), scan.found, code)
        })
        .collect::<Vec<_>>();
    assert_eq!(
        summary,
        [
            ("kimi-work", true, None),
            ("codex", false, Some("COLLECTOR_WORKER_PANICKED")),
            ("grok", true, None),
            ("pi", true, None),
        ]
    );
}

/// C334: collector-application 在写完 request-log.sqlite 后自动为今日模型回填输出速率字段;
/// 无达标样本时字段保持省略不影响主采集。
#[test]
fn today_model_speeds_are_attached_from_request_log_and_omitted_without_samples() {
    let home = history_test_home("today-model-speeds");
    let claude_dir = home.join("claude").join("demo");
    std::fs::create_dir_all(&claude_dir).unwrap();
    let session = claude_dir.join("session-speed.jsonl");
    let lines = [
        json!({
            "type": "api-request",
            "sessionId": "s-speed",
            "id": "r-speed-1",
            "timestamp": "2026-07-28T03:00:00.000Z"
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p-speed-1",
            "apiBlockIndex": 0,
            "requestRef": "r-speed-1",
            "timestamp": "2026-07-28T03:00:05.000Z",
            "message": {
                "id": "m-speed-1",
                "model": "claude-opus-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 500, "output_tokens": 350 }
            }
        })
        .to_string(),
        json!({
            "type": "assistant",
            "parentUuid": "p-short-1",
            "timestamp": "2026-07-28T03:05:00.000Z",
            "message": {
                "id": "m-short-1",
                "model": "claude-haiku-5-5",
                "content": [{ "type": "text" }],
                "stop_reason": "end_turn",
                "usage": { "input_tokens": 100, "output_tokens": 20 }
            }
        })
        .to_string(),
    ];
    std::fs::write(&session, format!("{}\n", lines.join("\n"))).unwrap();

    let history_db = home.join("usage-history.sqlite");
    let request = history_request(&home, &history_db);
    let output = collect_agent_usage_with_dependencies(&request, &empty_http()).unwrap();

    let agents = output.artifact["agents"].as_array().unwrap();
    let claude = agents
        .iter()
        .find(|agent| agent["id"] == "claude-code")
        .expect("claude-code agent present");
    let today_models = claude["todayModels"].as_array().unwrap();

    let opus = today_models
        .iter()
        .find(|item| item["model"] == "claude-opus-5-5")
        .expect("opus model present");
    assert_eq!(opus["speedOutput"], 350);
    assert_eq!(opus["speedLatencyMs"], 5_000);

    let haiku = today_models
        .iter()
        .find(|item| item["model"] == "claude-haiku-5-5")
        .expect("haiku model present");
    assert!(haiku.get("speedOutput").is_none());
    assert!(haiku.get("speedLatencyMs").is_none());

    std::fs::remove_dir_all(&home).ok();
}

fn c339_qwen_catalog(long_context: Option<serde_json::Value>) -> serde_json::Value {
    let mut model = json!({
        "model": "qwen3.7-plus",
        "displayName": "Qwen3.7 Plus",
        "vendor": "Alibaba",
        "input": 0.40,
        "output": 1.60,
        "cacheRead": 0.04,
        "note": "C339 test",
        "listed": true
    });
    if let Some(long) = long_context {
        model
            .as_object_mut()
            .unwrap()
            .insert("longContext".to_owned(), long);
    }
    json!({
        "schemaVersion": 1,
        "updatedAt": "2099-01-01",
        "models": [model]
    })
}

fn c339_claude_line(id: &str, timestamp: &str, input: u64, output: u64, cache_read: u64) -> String {
    json!({
        "type": "assistant",
        "parentUuid": format!("p-{id}"),
        "timestamp": timestamp,
        "message": {
            "id": id,
            "model": "qwen3.7-plus",
            "content": [{ "type": "text" }],
            "stop_reason": "end_turn",
            "usage": {
                "input_tokens": input,
                "output_tokens": output,
                "cache_read_input_tokens": cache_read
            }
        }
    })
    .to_string()
}

fn c339_query_monthly(
    home: &std::path::Path,
    history_db: &std::path::Path,
    catalog: serde_json::Value,
    now: &str,
) -> (f64, f64) {
    let mut req = request(&[]);
    req.module = "billing".to_owned();
    req.context
        .insert("operation".to_owned(), json!("queryMonthly"));
    req.context
        .insert("home".to_owned(), json!(home.to_string_lossy()));
    req.context.insert("now".to_owned(), json!(now));
    req.context.insert("timezone".to_owned(), json!("UTC"));
    req.context.insert("months".to_owned(), json!(1));
    req.context.insert("pricingCatalog".to_owned(), catalog);
    req.context.insert(
        "paths".to_owned(),
        json!({
            "usage_history_db": history_db.to_string_lossy(),
            "billing_db": home.join("billing.sqlite").to_string_lossy(),
        }),
    );
    let report = crate::execute_billing_module(&req, now).unwrap();
    let fx = report["fxUsdCny"].as_f64().unwrap();
    let equiv_cny = report["months"][0]["equivApiCny"].as_f64().unwrap();
    (fx, equiv_cny)
}

/// C339: 端到端动态价卡双向分档（256k→128k 含增量追加与缓存节省、256k→320k 快照重建、
/// tierGone 撤档/失源冻结份额/重加/恢复重分类），聚合、月报与请求明细均匹配独立手算值。
#[test]
fn c339_dynamic_pricing_bidirectional_tiers_append_tier_gone_and_recovery() {
    use collector_request_log::{RequestLogFilter, RequestLogStore};

    let now = "2026-12-30T12:00:00Z";
    let ts = "2026-12-30T03:00:00.000Z";
    let make_req =
        |home: &std::path::Path, history_db: &std::path::Path, catalog: serde_json::Value| {
            let mut req = history_request(home, history_db);
            req.context.insert("now".to_owned(), json!(now));
            req.context.insert("timezone".to_owned(), json!("UTC"));
            req.context.insert("days".to_owned(), json!(30));
            req.context.insert("pricingCatalog".to_owned(), catalog);
            req
        };
    let request_log_sum = |home: &std::path::Path| -> f64 {
        let store = RequestLogStore::open_read_only(&home.join("request-log.sqlite")).unwrap();
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: i64::MAX,
                agent_ids: vec!["claude-code".to_owned()],
                page: 0,
                page_size: 50,
                ..Default::default()
            })
            .unwrap();
        page.entries.iter().filter_map(|row| row.cost_usd).sum()
    };

    // --- 1. 阈降 (256k -> 128k) + 缓存节省 + 增量追加 ---
    let home_down = history_test_home("c339-down");
    let claude_down = home_down.join("claude").join("proj");
    std::fs::create_dir_all(&claude_down).unwrap();
    let session_down = claude_down.join("s1.jsonl");
    let line1 = c339_claude_line("m-1", ts, 200_000, 0, 100_000);
    std::fs::write(&session_down, format!("{line1}\n")).unwrap();
    let hist_down = home_down.join("usage-history.sqlite");
    let cat_128k = c339_qwen_catalog(Some(json!({
        "threshold": 128_000, "input": 1.20, "output": 4.80, "cacheRead": 0.12
    })));
    let out1 = collect_agent_usage_with_dependencies(
        &make_req(&home_down, &hist_down, cat_128k.clone()),
        &empty_http(),
    )
    .unwrap();
    let claude1 = claude_agent(&out1.artifact);
    // 手算: 0.2*1.20 + 0.1*0.12 = $0.252; cache savings = 0.1*(1.20 - 0.12) = $0.108
    assert!((claude1["todayCostUsd"].as_f64().unwrap() - 0.252).abs() < 1e-9);
    let savings1 = claude1["dailyModels"][0]["cacheSavingsUsd"]
        .as_f64()
        .unwrap();
    assert!((savings1 - 0.108).abs() < 1e-9, "savings1 = {savings1}");
    assert!((request_log_sum(&home_down) - 0.252).abs() < 1e-9);
    let (fx, equiv_cny) = c339_query_monthly(&home_down, &hist_down, cat_128k.clone(), now);
    let expected_cny = 0.252 * fx;
    assert!(
        (equiv_cny - expected_cny).abs() < 1e-4,
        "equiv_cny = {equiv_cny} vs {expected_cny}"
    );

    // 增量追加第二行 200k input -> 新增 0.2*1.20 = $0.240, 合计 $0.492
    let line2 = c339_claude_line("m-2", "2026-12-30T03:05:00.000Z", 200_000, 0, 0);
    std::fs::write(&session_down, format!("{line1}\n{line2}\n")).unwrap();
    let out2 = collect_agent_usage_with_dependencies(
        &make_req(&home_down, &hist_down, cat_128k),
        &empty_http(),
    )
    .unwrap();
    let claude2 = claude_agent(&out2.artifact);
    assert!((claude2["todayCostUsd"].as_f64().unwrap() - 0.492).abs() < 1e-9);
    assert!((request_log_sum(&home_down) - 0.492).abs() < 1e-9);

    // --- 2. 阈升 (256k -> 320k) + tierGone 撤档/失源/重加/恢复重分类 ---
    let home_up = history_test_home("c339-up");
    let claude_up = home_up.join("claude").join("proj");
    std::fs::create_dir_all(&claude_up).unwrap();
    let session_up = claude_up.join("s1.jsonl");
    let line_300k = c339_claude_line("m-300k", ts, 300_000, 0, 0);
    std::fs::write(&session_up, format!("{line_300k}\n")).unwrap();
    let hist_up = home_up.join("usage-history.sqlite");
    let cat_256k = c339_qwen_catalog(Some(json!({
        "threshold": 256_000, "input": 1.20, "output": 4.80, "cacheRead": 0.12
    })));
    let cat_320k = c339_qwen_catalog(Some(json!({
        "threshold": 320_000, "input": 1.20, "output": 4.80, "cacheRead": 0.12
    })));
    let cat_none = c339_qwen_catalog(None);

    // 初始 256k 阈值 -> long 档 $0.360
    let out_init = collect_agent_usage_with_dependencies(
        &make_req(&home_up, &hist_up, cat_256k),
        &empty_http(),
    )
    .unwrap();
    assert!(
        (claude_agent(&out_init.artifact)["todayCostUsd"]
            .as_f64()
            .unwrap()
            - 0.360)
            .abs()
            < 1e-9
    );
    assert!((request_log_sum(&home_up) - 0.360).abs() < 1e-9);

    // 阈升至 320k -> 快照因 tier_fingerprint 变化重建，300k 回到基础档 $0.120
    let out_raised = collect_agent_usage_with_dependencies(
        &make_req(&home_up, &hist_up, cat_320k.clone()),
        &empty_http(),
    )
    .unwrap();
    assert!(
        (claude_agent(&out_raised.artifact)["todayCostUsd"]
            .as_f64()
            .unwrap()
            - 0.120)
            .abs()
            < 1e-9
    );
    assert!((request_log_sum(&home_up) - 0.120).abs() < 1e-9);
    let (fx_up, equiv_up) = c339_query_monthly(&home_up, &hist_up, cat_320k.clone(), now);
    assert!((equiv_up - 0.120 * fx_up).abs() < 1e-4);

    // 回到 256k 让历史冻结 long 份额，然后移走来源模拟失源 + 撤档 (tierGone)
    let _ = collect_agent_usage_with_dependencies(
        &make_req(
            &home_up,
            &hist_up,
            c339_qwen_catalog(Some(json!({
                "threshold": 256_000, "input": 1.20, "output": 4.80, "cacheRead": 0.12
            }))),
        ),
        &empty_http(),
    )
    .unwrap();
    std::fs::remove_file(&session_up).unwrap();
    let out_gone = collect_agent_usage_with_dependencies(
        &make_req(&home_up, &hist_up, cat_none),
        &empty_http(),
    )
    .unwrap();
    // 失源且撤档: 历史保留冻结的 long 份额，但按基础价估值回退 $0.120; 明细失源保持 $0.360
    assert!(
        (claude_agent(&out_gone.artifact)["todayCostUsd"]
            .as_f64()
            .unwrap()
            - 0.120)
            .abs()
            < 1e-9
    );
    assert!((request_log_sum(&home_up) - 0.360).abs() < 1e-9);

    // 失源状态下重加 320k 档: 不可恢复历史严禁由总量反推分布，冻结的 long 份额仍估 $0.360
    let out_readded_lost = collect_agent_usage_with_dependencies(
        &make_req(&home_up, &hist_up, cat_320k.clone()),
        &empty_http(),
    )
    .unwrap();
    assert!(
        (claude_agent(&out_readded_lost.artifact)["todayCostUsd"]
            .as_f64()
            .unwrap()
            - 0.360)
            .abs()
            < 1e-9
    );

    // 恢复原始会话并按 320k 重扫: 可恢复会话按新规则重分类，三端收敛到 $0.120
    std::fs::write(&session_up, format!("{line_300k}\n")).unwrap();
    let out_recovered = collect_agent_usage_with_dependencies(
        &make_req(&home_up, &hist_up, cat_320k.clone()),
        &empty_http(),
    )
    .unwrap();
    assert!(
        (claude_agent(&out_recovered.artifact)["todayCostUsd"]
            .as_f64()
            .unwrap()
            - 0.120)
            .abs()
            < 1e-9
    );
    assert!((request_log_sum(&home_up) - 0.120).abs() < 1e-9);
    let (fx_rec, equiv_rec) = c339_query_monthly(&home_up, &hist_up, cat_320k, now);
    assert!((equiv_rec - 0.120 * fx_rec).abs() < 1e-4);

    std::fs::remove_dir_all(&home_down).ok();
    std::fs::remove_dir_all(&home_up).ok();
}

/// C339: 旧库同价卡同日升级纠价与零冗余写 —— 含旧错误 peak_long 费用 ($0.294) 的 request_log
/// 升级后首次刷新自动纠价至 $0.302，二次刷新写入 0 行，且失源行不被破坏。
#[test]
fn c339_old_request_log_upgrades_peak_long_same_catalog_same_day_with_zero_redundant_writes() {
    use collector_domain::PricingTable;
    use collector_request_log::{
        RequestLogEntry, RequestLogFilter, RequestLogStore, SyncStamp, SyncUpdate,
    };

    let home = history_test_home("c339-upgrade-peak-long");
    let claude_dir = home.join("claude").join("proj");
    std::fs::create_dir_all(&claude_dir).unwrap();
    let session = claude_dir.join("s1.jsonl");
    let line = c339_claude_line(
        "m-live",
        "2026-12-30T03:00:00.000Z",
        200_000,
        10_000,
        100_000,
    );
    std::fs::write(&session, format!("{line}\n")).unwrap();

    // 构造 peak(1.20, 3.00, None) + long(128k, 0.40, 5.00, 0.04) 价卡
    // 独立手算: 0.2*1.20 + 0.01*5.00 + 0.1*0.12 = $0.302 (旧缺陷算成 $0.294)
    let catalog_json = json!({
        "schemaVersion": 1,
        "updatedAt": "2099-01-01",
        "models": [{
            "model": "qwen3.7-plus",
            "displayName": "Qwen3.7 Plus",
            "vendor": "Alibaba",
            "input": 0.40,
            "output": 1.60,
            "cacheRead": 0.04,
            "note": "C339 peak_long upgrade test",
            "listed": true,
            "peak": {
                "input": 1.20,
                "output": 3.00,
                "startMinuteUtc": 0,
                "endMinuteUtc": 720
            },
            "longContext": {
                "threshold": 128_000,
                "input": 0.40,
                "output": 5.00,
                "cacheRead": 0.04
            }
        }]
    });
    let catalog_file: collector_domain::pricing::CatalogFile =
        serde_json::from_value(catalog_json.clone()).unwrap();
    let pricing_table =
        PricingTable::with_catalog(&catalog_file.models, std::collections::HashMap::new());

    let hist_db = home.join("usage-history.sqlite");
    let mut req = history_request(&home, &hist_db);
    req.context
        .insert("now".to_owned(), json!("2026-12-30T12:00:00Z"));
    req.context.insert("timezone".to_owned(), json!("UTC"));
    req.context.insert("days".to_owned(), json!(30));
    req.context
        .insert("pricingCatalog".to_owned(), catalog_json);

    // 先跑一次拿到真实 request_key，然后把库手工倒退成「升级前旧库状态」
    let initial = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
    assert!(
        (claude_agent(&initial.artifact)["todayCostUsd"]
            .as_f64()
            .unwrap()
            - 0.302)
            .abs()
            < 1e-9
    );

    let rl_path = home.join("request-log.sqlite");
    let live_key = {
        let store = RequestLogStore::open_read_only(&rl_path).unwrap();
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: i64::MAX,
                agent_ids: vec!["claude-code".to_owned()],
                page: 0,
                page_size: 50,
                ..Default::default()
            })
            .unwrap();
        assert_eq!(page.entries.len(), 1);
        page.entries[0].request_key.clone()
    };

    // 模拟升级前旧库: m-live 带旧错误费用 $0.294, m-lost 为失源行 $0.555,
    // sync_state 记着同日 "2026-12-30"、mapping=5、以及旧版本不含 peak_long 探针的指纹。
    let _ = std::fs::remove_file(&rl_path);
    {
        let mut store = RequestLogStore::open(&rl_path).unwrap();
        let old_entries = vec![
            RequestLogEntry {
                agent_id: "claude-code".to_owned(),
                request_key: live_key.clone(),
                occurred_at: 1_798_600_000_000,
                model: Some("qwen3.7-plus".to_owned()),
                raw_model: Some("qwen3.7-plus".to_owned()),
                provider_id: None,
                project: None,
                input: 200_000,
                output: 10_000,
                cache_read: 100_000,
                cache_creation: 0,
                cache_creation_1h: 0,
                cost_usd: Some(0.294),
                pricing_model: Some("qwen3.7-plus".to_owned()),
                status_code: 200,
                fidelity: "exact".to_owned(),
                latency_ms: None,
                first_token_ms: None,
                timing_source: None,
            },
            RequestLogEntry {
                agent_id: "claude-code".to_owned(),
                request_key: "deadbeef000000000000000000000001".to_owned(),
                occurred_at: 1_798_600_000_000,
                model: Some("qwen3.7-plus".to_owned()),
                raw_model: Some("qwen3.7-plus".to_owned()),
                provider_id: None,
                project: None,
                input: 100_000,
                output: 5_000,
                cache_read: 0,
                cache_creation: 0,
                cache_creation_1h: 0,
                cost_usd: Some(0.555),
                pricing_model: Some("qwen3.7-plus".to_owned()),
                status_code: 200,
                fidelity: "exact".to_owned(),
                latency_ms: None,
                first_token_ms: None,
                timing_source: None,
            },
        ];
        let old_stamp = SyncStamp {
            pricing: pricing_table.fingerprint(),
            mapping: 5,
            calibrated_on: "2026-12-30".to_owned(),
        };
        let updates = vec![SyncUpdate {
            agent_id: "claude-code".to_owned(),
            base: None,
            revision: Some("old-rev".to_owned()),
            digest: None,
        }];
        store
            .merge_synced(&old_entries, 0, Some((&old_stamp, &updates)))
            .unwrap();
    }

    // 升级后同价卡同日首次刷新 -> 必须触发纠价落盘，且失源行不被破坏
    let upgraded = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
    assert_eq!(upgraded.metrics.request_log_rows_written, 1);
    assert_eq!(upgraded.metrics.request_log_replay_skipped, 0);
    {
        let store = RequestLogStore::open_read_only(&rl_path).unwrap();
        let page = store
            .query(&RequestLogFilter {
                start: 0,
                end: i64::MAX,
                agent_ids: vec!["claude-code".to_owned()],
                page: 0,
                page_size: 50,
                ..Default::default()
            })
            .unwrap();
        assert_eq!(page.entries.len(), 2);
        let live = page
            .entries
            .iter()
            .find(|r| r.request_key == live_key)
            .unwrap();
        let lost = page
            .entries
            .iter()
            .find(|r| r.request_key == "deadbeef000000000000000000000001")
            .unwrap();
        assert!(
            (live.cost_usd.unwrap() - 0.302).abs() < 1e-9,
            "live = {:?}",
            live.cost_usd
        );
        assert!(
            (lost.cost_usd.unwrap() - 0.555).abs() < 1e-9,
            "lost = {:?}",
            lost.cost_usd
        );
    }

    // 同价卡同日再次刷新 -> 零冗余写
    let steady = collect_agent_usage_with_dependencies(&req, &empty_http()).unwrap();
    assert_eq!(steady.metrics.request_log_rows_written, 0);
    assert_eq!(steady.metrics.request_log_replay_skipped, 1);

    std::fs::remove_dir_all(&home).ok();
}
