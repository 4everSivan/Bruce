//! policy-request-v1 / policy-response-v1 契约 (T14): 白名单、凭据拒绝与结构化诊断。

use collector_policy::{handle_request, MAX_POLICY_REQUEST_BYTES};
use serde_json::{json, Value};

const NOW: &str = "2026-10-26T12:00:00Z";

fn call(request: &Value) -> Value {
    handle_request(&serde_json::to_vec(request).unwrap())
}

fn error_code(response: &Value) -> &str {
    assert_eq!(response["status"], "error", "{response}");
    assert!(response["result"].is_null());
    response["diagnostics"][0]["code"].as_str().unwrap()
}

fn plan_request() -> Value {
    json!({
        "schemaVersion": 1,
        "operation": "quotaPlan",
        "now": NOW,
        "previousServices": [{"id": "kimi_coding", "provider": "kimi", "status": "ok",
            "windows": [], "capturedAt": "2026-10-26T11:55:00Z"}],
        "enabledProviders": ["kimi"],
        "intervalSeconds": 1800,
        "forceRefresh": false,
        "bypassCooldown": false,
        "suppressExternalQuotas": false,
    })
}

#[test]
fn plan_success_envelope() {
    let response = call(&plan_request());
    assert_eq!(
        response,
        json!({
            "schemaVersion": 1,
            "status": "success",
            "operation": "quotaPlan",
            "result": {"policy": {
                "includeExternalQuotas": false,
                "skipProviders": ["kimi"],
                "rateLimitedProviders": [],
            }},
            "diagnostics": [],
        })
    );
}

#[test]
fn optional_previous_and_enabled_may_be_null_or_absent() {
    let mut request = plan_request();
    request["previousServices"] = Value::Null;
    request.as_object_mut().unwrap().remove("enabledProviders");
    let response = call(&request);
    assert_eq!(response["status"], "success");
    assert_eq!(response["result"]["policy"]["includeExternalQuotas"], true);
}

#[test]
fn merge_and_annotate_return_services() {
    let merged = call(&json!({
        "schemaVersion": 1,
        "operation": "quotaMerge",
        "now": NOW,
        "previousServices": null,
        "currentServices": [{"id": "kimi_coding", "provider": "kimi", "status": "ok", "windows": []}],
        "policy": {"includeExternalQuotas": true, "skipProviders": [], "rateLimitedProviders": []},
        "intervalSeconds": 1800,
    }));
    assert_eq!(merged["status"], "success");
    assert_eq!(merged["result"]["services"][0]["quotaAttemptedAt"], NOW);
    assert_eq!(merged["result"]["services"][0]["freshness"], "fresh");

    let annotated = call(&json!({
        "schemaVersion": 1,
        "operation": "quotaAnnotate",
        "now": NOW,
        "services": [
            {"id": "kimi_coding", "status": "ok", "windows": []},
            {"id": "zhipu_a", "status": "ok", "windows": []},
        ],
        "serviceIds": ["zhipu_a"],
    }));
    assert_eq!(annotated["operation"], "quotaAnnotate");
    let services = annotated["result"]["services"].as_array().unwrap();
    assert!(services[0].get("quotaAttemptedAt").is_none());
    assert_eq!(services[1]["quotaAttemptedAt"], NOW);
}

#[test]
fn annotate_accepts_previous_services_for_egress_retry_count() {
    // C237: 定向刷新经 previousServices 继承瞬态出口退避计数; 缺省 / null 视为无历史。
    let blocked = json!({"id": "claude_1", "provider": "claude", "status": "error",
        "failureKind": "network", "windows": [],
        "egress": {"status": "blocked", "reason": "EGRESS_PROBE_TIMEOUT"}});
    let mut previous = blocked.clone();
    previous["egressRetryCount"] = json!(1);
    let request = |previous_services: Value| {
        json!({
            "schemaVersion": 1,
            "operation": "quotaAnnotate",
            "now": NOW,
            "previousServices": previous_services,
            "services": [blocked.clone()],
            "serviceIds": ["claude_1"],
        })
    };
    let inherited = call(&request(json!([previous])));
    assert_eq!(inherited["status"], "success", "{inherited}");
    assert_eq!(inherited["result"]["services"][0]["egressRetryCount"], 2);
    assert_eq!(
        inherited["result"]["services"][0]["egressRetryAt"],
        "2026-10-26T12:03:00Z"
    );

    let fresh = call(&request(Value::Null));
    assert_eq!(fresh["result"]["services"][0]["egressRetryCount"], 1);
}

#[test]
fn unknown_fields_are_rejected_at_every_level() {
    let mut top = plan_request();
    top["extra"] = json!(1);
    assert_eq!(error_code(&call(&top)), "POLICY_INVALID_REQUEST");
    assert_eq!(call(&top)["operation"], "quotaPlan");

    let policy_extra = json!({
        "schemaVersion": 1,
        "operation": "quotaMerge",
        "now": NOW,
        "currentServices": [],
        "policy": {"includeExternalQuotas": true, "skipProviders": [],
            "rateLimitedProviders": [], "force": true},
        "intervalSeconds": 1800,
    });
    assert_eq!(error_code(&call(&policy_extra)), "POLICY_INVALID_REQUEST");

    // 其他操作的字段同样不被接受 (按操作白名单)。
    let mut crossed = plan_request();
    crossed["currentServices"] = json!([]);
    assert_eq!(error_code(&call(&crossed)), "POLICY_INVALID_REQUEST");
}

#[test]
fn missing_or_mistyped_fields_are_rejected() {
    let mut missing = plan_request();
    missing.as_object_mut().unwrap().remove("intervalSeconds");
    assert_eq!(error_code(&call(&missing)), "POLICY_INVALID_REQUEST");

    let mut mistyped = plan_request();
    mistyped["forceRefresh"] = json!("yes");
    assert_eq!(error_code(&call(&mistyped)), "POLICY_INVALID_REQUEST");
}

#[test]
fn credential_shaped_keys_are_rejected_anywhere() {
    for key in [
        "accessToken",
        "refresh_token",
        "apiKey",
        "Authorization",
        "cookie",
        "clientSecret",
        "password",
        "claudeOAuth",
        "credentials",
        "kimiQuotaAccounts",
    ] {
        let mut top = plan_request();
        top[key] = json!("x");
        let response = call(&top);
        assert_eq!(
            error_code(&response),
            "POLICY_CREDENTIAL_FIELD_REJECTED",
            "{key}"
        );
        assert!(!response.to_string().contains("\"x\""), "诊断不回显凭据值");

        let mut nested = plan_request();
        let mut window = serde_json::Map::new();
        window.insert(key.to_owned(), json!("x"));
        nested["previousServices"][0]["windows"] = json!([window]);
        assert_eq!(
            error_code(&call(&nested)),
            "POLICY_CREDENTIAL_FIELD_REJECTED",
            "nested {key}"
        );
    }
    // 凭据检查先于操作解析: 未知操作带凭据也按凭据拒绝。
    let response = call(&json!({"schemaVersion": 1, "operation": "nope", "token": "x"}));
    assert_eq!(error_code(&response), "POLICY_CREDENTIAL_FIELD_REJECTED");
    assert!(response["operation"].is_null());
}

#[test]
fn real_service_keys_are_not_mistaken_for_credentials() {
    let mut request = plan_request();
    request["previousServices"] = json!([{
        "id": "codex_a", "name": "Codex", "provider": "codex", "app": "codex", "isCurrent": true,
        "status": "error", "kind": "windows", "plan": "Pro", "balance": 1.0, "currency": "USD",
        "note": "n", "extra": "e", "capturedAt": NOW, "quotaAttemptedAt": NOW,
        "rateLimitedAt": NOW, "freshness": "stale", "failureKind": "tokenUnavailable",
        "windows": [{"label": "5h", "usedPercent": 1, "resetsAt": 1, "resetAt": 1, "windowMinutes": 300}],
    }]);
    assert_eq!(call(&request)["status"], "success");
}

#[test]
fn envelope_errors_are_structured() {
    assert_eq!(
        error_code(&handle_request(b"{not json")),
        "POLICY_INVALID_JSON"
    );
    assert_eq!(error_code(&handle_request(b"[]")), "POLICY_INVALID_REQUEST");
    assert_eq!(
        error_code(&handle_request(&vec![b' '; MAX_POLICY_REQUEST_BYTES + 1])),
        "POLICY_INPUT_TOO_LARGE"
    );

    let mut version = plan_request();
    version["schemaVersion"] = json!(2);
    assert_eq!(error_code(&call(&version)), "POLICY_UNSUPPORTED_SCHEMA");

    let mut operation = plan_request();
    operation["operation"] = json!("quotaDelete");
    let unknown_response = call(&operation);
    assert_eq!(error_code(&unknown_response), "POLICY_UNKNOWN_OPERATION");
    let unknown_message = unknown_response["diagnostics"][0]["message"]
        .as_str()
        .unwrap();
    for op in [
        "quotaPlan",
        "quotaMerge",
        "quotaAnnotate",
        "boundaryIds",
        "boundaryWake",
        "backoff",
        "alertDecide",
        "pricingValidate",
        "updateDecide",
        "codingPlanResolveTier",
        "vendorAttributeModel",
        "codingPlanValidate",
        "pricingCatalogValidate",
        "requestLogStats",
    ] {
        // C343: 报错文案必须动态包含 OPERATIONS 全部已支持操作（只验实际存在的操作）
        if collector_policy::request::OPERATIONS.contains(&op) {
            assert!(
                unknown_message.contains(op),
                "POLICY_UNKNOWN_OPERATION 遗漏操作 {op}: {unknown_message}"
            );
        }
    }
    for op in collector_policy::request::OPERATIONS {
        assert!(
            unknown_message.contains(op),
            "POLICY_UNKNOWN_OPERATION 必须列出 OPERATIONS 全部项，遗漏 {op}: {unknown_message}"
        );
    }

    // C343: Coding Plan 去二次序列化后，displayName 置禁域仍须优先报 ForbiddenSourceDomain
    let forbidden_catalog = json!({
        "schemaVersion": 999,
        "updatedAt": "invalid-date",
        "fxRates": { "usdCny": -1.0 },
        "vendors": [{
            "id": "demo",
            "displayName": "https://anthropic.com/pricing",
            "category": "subscription",
            "tiers": []
        }]
    });
    let forbidden_resp = call(&json!({
        "schemaVersion": 1,
        "operation": "codingPlanResolveTier",
        "vendorId": "demo",
        "catalog": forbidden_catalog
    }));
    assert_eq!(error_code(&forbidden_resp), "POLICY_INVALID_REQUEST");
    let forbidden_msg = forbidden_resp["diagnostics"][0]["message"]
        .as_str()
        .unwrap();
    assert!(
        forbidden_msg.contains("anthropic.com") || forbidden_msg.contains("禁止"),
        "displayName 置禁域必须优先报 ForbiddenSourceDomain，实际: {forbidden_msg}"
    );

    let mut time = plan_request();
    time["now"] = json!("yesterday");
    let response = call(&time);
    assert_eq!(error_code(&response), "POLICY_INVALID_TIME");
    assert_eq!(response["operation"], "quotaPlan");
}

#[test]
fn diagnostic_codes_match_response_schema() {
    let schema: Value = serde_json::from_str(include_str!(
        "../../../schemas/policy-response-v1.schema.json"
    ))
    .unwrap();
    let declared: Vec<&str> = schema["properties"]["diagnostics"]["items"]["properties"]["code"]
        ["enum"]
        .as_array()
        .unwrap()
        .iter()
        .map(|code| code.as_str().unwrap())
        .collect();
    let source = include_str!("../src/request.rs");
    let mut used: Vec<&str> = source
        .match_indices("\"POLICY_")
        .map(|(start, _)| {
            let rest = &source[start + 1..];
            &rest[..rest.find('"').unwrap()]
        })
        .collect();
    used.sort_unstable();
    used.dedup();
    let mut declared_sorted = declared.clone();
    declared_sorted.sort_unstable();
    assert_eq!(used, declared_sorted, "诊断码与 policy-response-v1 一致");
}

#[test]
fn alert_decide_envelope_bootstraps_and_crosses() {
    let service = |used: f64| {
        json!({
            "id": "claude_acc", "name": "Claude", "provider": "claude",
            "freshness": "fresh",
            "windows": [{
                "label": "每 5 小时", "windowKey": "five_hour", "windowMode": "block",
                "windowMinutes": 300, "usedPercent": used, "resetsAt": 1_000
            }]
        })
    };
    let request = json!({
        "schemaVersion": 1,
        "operation": "alertDecide",
        "nowMs": 1_000_000,
        "deliverable": true,
        "services": [service(85.0)],
        "previousState": null,
        "activeKeys": null,
    });
    let first = call(&request);
    assert_eq!(first["status"], "success");
    assert!(
        first["result"]["events"].as_array().unwrap().is_empty(),
        "无状态文件时静默 bootstrap"
    );
    assert_eq!(
        first["result"]["state"]["windows"]["claude_acc|five_hour"]["deliveredTier"],
        80
    );

    let second = call(&json!({
        "schemaVersion": 1,
        "operation": "alertDecide",
        "nowMs": 1_001_000,
        "deliverable": true,
        "services": [service(96.0)],
        "previousState": first["result"]["state"].clone(),
        "activeKeys": ["claude_acc|five_hour"],
    }));
    assert_eq!(second["status"], "success");
    let events = second["result"]["events"].as_array().unwrap();
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["tier"], 95);
    assert_eq!(events[0]["windowKey"], "five_hour");
}

/// C263: 价卡校验/防降级经共享策略入口返回稳定错误码。
#[test]
fn pricing_validate_accepts_and_rejects_with_codes() {
    let catalog = |updated_at: &str| {
        json!({
            "schemaVersion": 1,
            "updatedAt": updated_at,
            "models": [{
                "model": "m1", "displayName": "Model 1", "vendor": "V",
                "input": 1.0, "output": 2.0, "cacheRead": 0.5, "note": ""
            }]
        })
    };
    let accepted = call(&json!({
        "schemaVersion": 1,
        "operation": "pricingValidate",
        "catalog": catalog("2026-11-02"),
        "builtinUpdatedAt": "2026-11-01",
    }));
    assert_eq!(accepted["status"], "success", "{accepted}");
    assert_eq!(accepted["result"]["accepted"], true);
    assert_eq!(accepted["result"]["updatedAt"], "2026-11-02");
    assert_eq!(accepted["result"]["modelCount"], 1);

    let rolled_back = call(&json!({
        "schemaVersion": 1,
        "operation": "pricingValidate",
        "catalog": catalog("2026-10-31"),
        "builtinUpdatedAt": "2026-11-01",
    }));
    assert_eq!(rolled_back["status"], "success");
    assert_eq!(rolled_back["result"]["accepted"], false);
    assert_eq!(rolled_back["result"]["code"], "PRICING_OLDER_THAN_BUILTIN");

    let invalid = call(&json!({
        "schemaVersion": 1,
        "operation": "pricingValidate",
        "catalog": json!({"schemaVersion": 2, "updatedAt": "2026-11-01", "models": []}),
        "builtinUpdatedAt": "2026-11-01",
    }));
    assert_eq!(invalid["result"]["code"], "PRICING_INVALID_SCHEMA_VERSION");
}

/// C263: 软件更新纯决策 (清单可信 / 跳过 / 本地追平) 经共享策略入口。
#[test]
fn update_decide_returns_trust_and_skip_semantics() {
    let base = |skipped: Option<&str>, local: Option<&str>| {
        json!({
            "schemaVersion": 1,
            "operation": "updateDecide",
            "offeredVersion": "0.14.0",
            "manifestVersion": "0.14.0",
            "downloadUrl": "https://github.com/4everSivan/Bruce/releases/download/v0.14.0/x.exe",
            "skippedVersion": skipped,
            "localVersion": local,
        })
    };
    let offer = call(&base(None, Some("0.13.0")));
    assert_eq!(offer["status"], "success", "{offer}");
    assert_eq!(offer["result"]["trustworthy"], true);
    assert_eq!(offer["result"]["decision"], "offer");
    assert_eq!(offer["result"]["clearSkip"], false);
    assert_eq!(offer["result"]["newerThanLocal"], true);

    let ignored = call(&base(Some("0.14.0"), Some("0.13.0")));
    assert_eq!(ignored["result"]["decision"], "ignore");
    assert_eq!(ignored["result"]["clearSkipOnCatchup"], false);

    let recovered = call(&base(Some("0.13.0"), Some("0.13.5")));
    assert_eq!(recovered["result"]["decision"], "offer");
    assert_eq!(recovered["result"]["clearSkip"], true);
    assert_eq!(recovered["result"]["clearSkipOnCatchup"], true);

    // C268: 本地追平/超过跳过版本时无条件给出清理信号 (与 skip 决策解耦)。
    let caught_up = call(&json!({
        "schemaVersion": 1,
        "operation": "updateCatchup",
        "localVersion": "0.14.0",
        "skippedVersion": "0.14.0",
    }));
    assert_eq!(caught_up["status"], "success", "{caught_up}");
    assert_eq!(caught_up["result"]["shouldClear"], true);
    let not_caught_up = call(&json!({
        "schemaVersion": 1,
        "operation": "updateCatchup",
        "localVersion": "0.13.0",
        "skippedVersion": "0.14.0",
    }));
    assert_eq!(not_caught_up["result"]["shouldClear"], false);

    let untrusted = call(&json!({
        "schemaVersion": 1,
        "operation": "updateDecide",
        "offeredVersion": "0.14.0",
        "manifestVersion": "0.14.0-beta",
        "downloadUrl": "http://github.com/x",
    }));
    assert_eq!(untrusted["result"]["trustworthy"], false);
    assert_eq!(untrusted["result"]["decision"], "reject");
}

/// C268: service / section ID 归一走共享前缀规则。
#[test]
fn provider_of_id_normalizes_service_ids() {
    let cases = [
        ("kimi_coding", "kimi"),
        ("grokbot_acct", "grokBot"),
        ("grok-bot", "grokBot"),
        ("opencode-go", "opencodeGo"),
        ("opencode_go_team", "opencodeGo"),
        ("codex_a1b2", "codex"),
        ("volcengine", "volcengine"),
        ("grokBotQuotaAccounts", "grokBot"),
        ("codebuddy_codebuddy-cli", "codebuddy"),
        ("codebuddy", "codebuddy"),
        ("codebuddyQuotaAccounts", "codebuddy"),
        ("kimi2", "kimi2"),
        ("unknown_service", "unknown_service"),
    ];
    for (id, expected) in cases {
        let response = call(&json!({
            "schemaVersion": 1,
            "operation": "providerOfId",
            "id": id,
        }));
        assert_eq!(response["status"], "success", "{response}");
        assert_eq!(response["result"]["provider"], expected, "id={id}");
    }
}

/// T56: Coding Plan 目录校验/防降级、档位识别与声明式模型归因经共享策略入口。
#[test]
fn coding_plan_policy_operations_follow_contract() {
    let valid_catalog =
        serde_json::to_value(collector_domain::coding_plans::builtin_coding_plan_catalog_file())
            .unwrap();

    let accepted = call(&json!({
        "schemaVersion": 1,
        "operation": "codingPlansValidate",
        "catalog": valid_catalog,
        "builtinUpdatedAt": "2026-12-25.1",
    }));
    assert_eq!(accepted["status"], "success", "{accepted}");
    assert_eq!(accepted["result"]["accepted"], true);
    assert_eq!(accepted["result"]["vendorCount"], 17);

    let rolled_back = call(&json!({
        "schemaVersion": 1,
        "operation": "codingPlansValidate",
        "catalog": valid_catalog,
        "builtinUpdatedAt": "2099-01-01.1",
    }));
    assert_eq!(rolled_back["status"], "success", "{rolled_back}");
    assert_eq!(rolled_back["result"]["accepted"], false);
    assert_eq!(
        rolled_back["result"]["code"],
        "CODING_PLANS_OLDER_THAN_BUILTIN"
    );

    let tier = call(&json!({
        "schemaVersion": 1,
        "operation": "codingPlanResolveTier",
        "vendorId": "stepfun",
        "plan": "Token-Plus-月付-官方原价",
    }));
    assert_eq!(tier["status"], "success", "{tier}");
    assert_eq!(tier["result"]["matched"], true);
    assert_eq!(tier["result"]["tierId"], "plus");
    assert_eq!(tier["result"]["autoDetected"], true);

    let attributed = call(&json!({
        "schemaVersion": 1,
        "operation": "vendorAttributeModel",
        "agentId": "opencode",
        "model": "glm-5.4",
        "activeVendorIds": ["opencodeGo"],
    }));
    assert_eq!(attributed["status"], "success", "{attributed}");
    assert_eq!(attributed["result"]["vendorId"], "opencodeGo");
    assert_eq!(attributed["result"]["matchedBy"], "agent");
}
