use crate::{
    bounded_http_body, codex_service_id, parse_claude_usage, parse_codex_usage,
    parse_deepseek_balance, parse_grok_usage, parse_kimi_usage, parse_ollama_balance,
    parse_opencode_go_usage, parse_stepfun_usage, parse_volcengine_usage, parse_zhipu_usage,
    resolve_service_catalog, service_template, AccountDescriptor, CancellationToken, CatalogInput,
    CodexProvider, HttpClient, HttpRequest, HttpResponse, OllamaProvider, ProviderError,
    ProviderRequest, QuotaProvider, StepFunProvider, UreqHttpClient, ZhipuProvider,
    OLLAMA_BALANCE_URL, OLLAMA_ME_URL, STEPFUN_USAGE_URL,
};
use collector_runtime::RuntimeLimits;
use serde_json::{json, Value};
use sha2::Digest;
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Mutex;
use std::time::Duration;

pub(super) struct FixtureHttp {
    responses: Mutex<std::collections::VecDeque<Result<HttpResponse, ProviderError>>>,
    requests: Mutex<Vec<HttpRequest>>,
}

impl FixtureHttp {
    pub(super) fn new(responses: Vec<Result<HttpResponse, ProviderError>>) -> Self {
        Self {
            responses: Mutex::new(responses.into()),
            requests: Mutex::new(Vec::new()),
        }
    }

    pub(super) fn requests(&self) -> Vec<HttpRequest> {
        self.requests.lock().unwrap().clone()
    }
}

impl HttpClient for FixtureHttp {
    fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, ProviderError> {
        cancellation.check().map_err(ProviderError::from_runtime)?;
        self.requests.lock().unwrap().push(request);
        self.responses
            .lock()
            .unwrap()
            .pop_front()
            .unwrap_or_else(|| {
                Err(ProviderError::new(
                    "FIXTURE_EXHAUSTED",
                    "test",
                    "fixture response 不足",
                    false,
                ))
            })
    }
}

pub(super) fn provider_request(_app: &str, credential: Value) -> ProviderRequest {
    ProviderRequest {
        account_id: None,
        captured_at: "2026-08-21T00:00:00Z".to_owned(),
        timeout: Duration::from_secs(8),
        max_response_body_bytes: RuntimeLimits::default().response_body_bytes,
        credential: Some(credential),
    }
}

pub(super) fn response(body: &str) -> Result<HttpResponse, ProviderError> {
    Ok(HttpResponse {
        status: 200,
        body: body.as_bytes().to_vec(),
    })
}

#[test]
fn catalog_is_stable_and_rejects_duplicate_accounts() {
    let mut input = CatalogInput::default();
    input.accounts.insert(
        "kimi".to_owned(),
        vec![
            AccountDescriptor {
                account_id: "z-account".to_owned(),
                display_name: None,
            },
            AccountDescriptor {
                account_id: "a-account".to_owned(),
                display_name: Some("Kimi · A".to_owned()),
            },
        ],
    );
    input.enabled_official.insert("claude".to_owned());
    let services = resolve_service_catalog(&input).unwrap();
    assert_eq!(services[0].id, "kimi_coding_a-account");
    assert_eq!(services[1].id, "kimi_coding_z-account");
    assert_eq!(services[2].id, "claude");
    let mut duplicate = input;
    duplicate
        .accounts
        .get_mut("kimi")
        .unwrap()
        .push(AccountDescriptor {
            account_id: "a-account".to_owned(),
            display_name: None,
        });
    assert!(resolve_service_catalog(&duplicate).is_err());
}

#[test]
fn response_body_and_service_template_are_bounded() {
    assert_eq!(
        bounded_http_body(
            HttpResponse {
                status: 200,
                body: br#"{"ok":true}"#.to_vec(),
            },
            128,
        )
        .unwrap(),
        br#"{"ok":true}"#.to_vec()
    );
    assert!(bounded_http_body(
        HttpResponse {
            status: 200,
            body: vec![b'x'; 129],
        },
        128,
    )
    .is_err());
    let rate_limit = bounded_http_body(
        HttpResponse {
            status: 429,
            body: br#"{"error":"rate limited"}"#.to_vec(),
        },
        128,
    )
    .unwrap_err();
    assert_eq!(rate_limit.diagnostic.code, "PROVIDER_RATE_LIMIT");
    assert!(rate_limit.diagnostic.message.contains("HTTP 429"));
    let server_error = bounded_http_body(
        HttpResponse {
            status: 502,
            body: b"<html>bad gateway</html>".to_vec(),
        },
        128,
    )
    .unwrap_err();
    assert_eq!(server_error.diagnostic.code, "PROVIDER_SERVER_ERROR");
    assert!(server_error.diagnostic.message.contains("HTTP 502"));
    let client_error = bounded_http_body(
        HttpResponse {
            status: 404,
            body: b"not found".to_vec(),
        },
        128,
    )
    .unwrap_err();
    assert_eq!(client_error.diagnostic.code, "PROVIDER_HTTP_STATUS");
    assert!(client_error.diagnostic.message.contains("HTTP 404"));
    let parsed: Value = serde_json::from_slice(
        &bounded_http_body(
            HttpResponse {
                status: 200,
                body: br#"{"windows":[]}"#.to_vec(),
            },
            128,
        )
        .unwrap(),
    )
    .unwrap();
    assert!(parsed.is_object());
    let service = super::ServiceDescriptor {
        id: "kimi_coding_a".to_owned(),
        name: "Kimi · A".to_owned(),
        app: "kimi".to_owned(),
        is_current: false,
    };
    let value = service_template(&service, "2026-08-21T00:00:00+00:00");
    assert_eq!(value["status"], "ok");
}

#[test]
fn catalog_input_uses_ordered_maps_without_hash_iteration() {
    let input = CatalogInput {
        accounts: BTreeMap::new(),
        enabled_official: BTreeSet::new(),
    };
    assert!(resolve_service_catalog(&input).unwrap().is_empty());
}

#[test]
fn provider_registry_resolves_only_supported_stable_app_ids() {
    for app in [
        "opencode-go",
        "kimi",
        "deepseek",
        "zhipu",
        "volcengine",
        "claude",
        "grok",
        "codex",
        "stepfun",
        "ollama",
    ] {
        assert_eq!(super::provider_for_app(app).unwrap().app(), app);
    }
    assert_eq!(super::provider_for_app("codex").unwrap().app(), "codex");
    let _ = UreqHttpClient::default();
}

#[test]
fn codex_credits_map_to_structured_balance_and_vanish_at_zero() {
    // 有余额: 结构化 balance + credits 判别键, 不再有余额 extra 文本。
    let parsed = parse_codex_usage(&json!({
        "plan_type": "plus",
        "rate_limit": {},
        "credits": {"has_credits": true, "balance": 2998.116571}
    }))
    .unwrap()
    .unwrap();
    assert_eq!(parsed["balance"], 2998.116571);
    assert_eq!(parsed["currency"], "credits");
    assert!(parsed.get("extra").is_none());

    // 归零: 不产出 balance (下一次刷新条目自动消失)。
    let parsed = parse_codex_usage(&json!({
        "plan_type": "plus",
        "rate_limit": {},
        "credits": {"has_credits": true, "balance": 0.0}
    }))
    .unwrap()
    .unwrap();
    assert!(parsed.get("balance").is_none());
    assert!(parsed.get("extra").is_none());

    // 耗尽 (has_credits=false): 同样不产出。
    let parsed = parse_codex_usage(&json!({
        "plan_type": "plus",
        "rate_limit": {},
        "credits": {"has_credits": false, "balance": 12.0}
    }))
    .unwrap()
    .unwrap();
    assert!(parsed.get("balance").is_none());

    // 不限量: 维持 extra 文本, 无 balance。
    let parsed = parse_codex_usage(&json!({
        "plan_type": "plus",
        "rate_limit": {},
        "credits": {"unlimited": true}
    }))
    .unwrap()
    .unwrap();
    assert_eq!(parsed["extra"], "Credits 不限量");
    assert!(parsed.get("balance").is_none());
}

#[test]
fn codex_parser_and_provider_preserve_account_quota_contract() {
    let parsed = parse_codex_usage(&json!({
        "plan_type": "fixture-plan",
        "rate_limit": {
            "primary_window": {
                "limit_window_seconds": 18000,
                "used_percent": 42,
                "reset_at": "2026-08-21T17:00:00+08:00"
            },
            "secondary_window": {
                "limit_window_seconds": 604800,
                "used_percent": 12.5,
                "reset_at": 1785000000
            }
        },
        "credits": {"unlimited": true}
    }))
    .unwrap()
    .unwrap();
    assert_eq!(parsed["kind"], "windows");
    assert_eq!(parsed["plan"], "fixture-plan");
    assert_eq!(parsed["windows"][0]["label"], "5小时窗口");
    assert_eq!(parsed["windows"][0]["windowKey"], "five_hour");
    assert_eq!(parsed["windows"][0]["windowMode"], "block");
    assert_eq!(parsed["windows"][0]["windowMinutes"], 300);
    assert_eq!(parsed["windows"][0]["usedPercent"], 42.0);
    assert_eq!(parsed["extra"], "Credits 不限量");
    assert_eq!(
        codex_service_id("acc-1"),
        "codex_".to_owned() + &sha256_prefix("acc-1")
    );

    let http = FixtureHttp::new(vec![response(
        r#"{"plan_type":"fixture-plan","rate_limit":{"primary_window":{"limit_window_seconds":18000,"used_percent":42,"reset_at":"2026-08-21T17:00:00+08:00"}}}"#,
    )]);
    let mut request = provider_request(
        "codex",
        json!({"display_name": "Codex · user", "access_token": "fixture-token"}),
    );
    request.account_id = Some("acc-1".to_owned());
    let result = CodexProvider
        .query(&request, &http, &CancellationToken::new())
        .unwrap()
        .unwrap();
    assert_eq!(result["windows"][0]["usedPercent"], 42.0);
    let sent = &http.requests()[0];
    assert_eq!(sent.url, super::CODEX_USAGE_URL);
    assert_eq!(sent.headers["Authorization"], "Bearer fixture-token");
    assert_eq!(sent.headers["chatgpt-account-id"], "acc-1");
    assert!(!sent.url.contains("fixture-token"));
}

/// T28: Codex 的窗口身份由 limit_window_seconds 决定, 不随标签文案变化.
#[test]
fn codex_window_identity_follows_window_length() {
    let parsed = parse_codex_usage(&json!({
        "rate_limit": {
            "primary_window": {"limit_window_seconds": 18000, "used_percent": 10},
            "secondary_window": {"limit_window_seconds": 604800, "used_percent": 20}
        }
    }))
    .unwrap()
    .unwrap();
    assert_eq!(parsed["windows"][0]["windowKey"], "five_hour");
    assert_eq!(parsed["windows"][0]["windowMode"], "block");
    assert_eq!(parsed["windows"][1]["windowKey"], "weekly");
    assert_eq!(parsed["windows"][1]["windowMode"], "block");
}

fn sha256_prefix(value: &str) -> String {
    let digest = sha2::Sha256::digest(value.as_bytes());
    format!("{:x}", digest)[..16].to_owned()
}

#[test]
fn codex_401_is_auth_error_without_secret_in_diagnostic() {
    let secret = "fixture-codex-token";
    let http = FixtureHttp::new(vec![Ok(HttpResponse {
        status: 401,
        body: br#"{"error":"unauthorized"}"#.to_vec(),
    })]);
    let mut request = provider_request("codex", json!({"access_token": secret}));
    request.account_id = Some("acc-1".to_owned());
    let error = CodexProvider
        .query(&request, &http, &CancellationToken::new())
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_AUTH_REJECTED");
    assert!(error.diagnostic.message.contains("HTTP 401"));
    assert!(!error.diagnostic.message.contains(secret));
}

#[test]
fn zhipu_query_parses_quota_and_uses_monitor_endpoint() {
    let secret = "fixture-zhipu-secret";
    let http = FixtureHttp::new(vec![response(
        r#"{"success":true,"data":{"level":"pro","limits":[{"type":"TOKENS_LIMIT","unit":3,"percentage":18.0,"nextResetTime":1800000000000}]}}"#,
    )]);
    let result = ZhipuProvider
        .query(
            &provider_request(
                "zhipu",
                json!({
                    "api_key": secret,
                    "base_url": "https://open.bigmodel.cn/api/paas/v4"
                }),
            ),
            &http,
            &CancellationToken::new(),
        )
        .unwrap()
        .unwrap();
    assert_eq!(result["plan"], "pro");
    assert_eq!(result["windows"][0]["usedPercent"], 18.0);
    let sent = &http.requests()[0];
    assert_eq!(
        sent.url,
        "https://open.bigmodel.cn/api/monitor/usage/quota/limit"
    );
    assert_eq!(sent.headers["Authorization"], secret);
    assert!(!sent.url.contains(secret));
}

#[test]
fn zhipu_non_json_response_keeps_status_without_response_body() {
    let secret = "fixture-zhipu-secret";
    let http = FixtureHttp::new(vec![Ok(HttpResponse {
        status: 200,
        body: b"<html>gateway response</html>".to_vec(),
    })]);
    let error = ZhipuProvider
        .query(
            &provider_request(
                "zhipu",
                json!({
                    "api_key": secret,
                    "base_url": "https://open.bigmodel.cn/api/paas/v4"
                }),
            ),
            &http,
            &CancellationToken::new(),
        )
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_INVALID_JSON");
    assert_eq!(
        error.diagnostic.message,
        "Provider 响应不是有效 JSON (HTTP 200)"
    );
    assert!(!error.diagnostic.message.contains(secret));
    assert!(!error.diagnostic.message.contains("gateway response"));
}

#[test]
fn zhipu_http_failures_are_not_reported_as_invalid_json() {
    let credential = json!({
        "api_key": "fixture-zhipu-secret",
        "base_url": "https://api.z.ai/api/paas/v4"
    });
    let rate_limit = FixtureHttp::new(vec![Ok(HttpResponse {
        status: 429,
        body: br#"{"message":"too many requests"}"#.to_vec(),
    })]);
    let error = ZhipuProvider
        .query(
            &provider_request("zhipu", credential.clone()),
            &rate_limit,
            &CancellationToken::new(),
        )
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_RATE_LIMIT");
    assert!(error.diagnostic.message.contains("HTTP 429"));

    let server_error = FixtureHttp::new(vec![Ok(HttpResponse {
        status: 502,
        body: b"<html>bad gateway</html>".to_vec(),
    })]);
    let error = ZhipuProvider
        .query(
            &provider_request("zhipu", credential),
            &server_error,
            &CancellationToken::new(),
        )
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_SERVER_ERROR");
    assert!(error.diagnostic.message.contains("HTTP 502"));
}

#[test]
fn zhipu_business_error_json_is_not_misclassified_as_invalid_json() {
    let http = FixtureHttp::new(vec![response(
        r#"{"success":false,"code":1000,"msg":"Authentication Failed"}"#,
    )]);
    let error = ZhipuProvider
        .query(
            &provider_request(
                "zhipu",
                json!({
                    "api_key": "fixture-zhipu-secret",
                    "base_url": "https://api.z.ai/api/paas/v4"
                }),
            ),
            &http,
            &CancellationToken::new(),
        )
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_REMOTE_REJECTED");
    assert!(!error.diagnostic.message.contains("Authentication Failed"));
}

#[test]
fn provider_parsers_preserve_quota_shapes_and_reset_units() {
    let kimi = parse_kimi_usage(&json!({
            "limits": [{"detail": {"limit": 100, "remaining": 25, "resetTime": "2026-08-21T01:00:00Z"}}],
            "usage": {"limit": 200, "remaining": 100, "resetTime": "2026-08-22T00:00:00Z"}
        }))
        .unwrap()
        .unwrap();
    assert_eq!(kimi["windows"][0]["usedPercent"], 75.0);
    assert_eq!(kimi["windows"][0]["windowKey"], "five_hour");
    assert_eq!(kimi["windows"][0]["windowMode"], "block");
    assert_eq!(kimi["windows"][0]["windowMinutes"], 300);
    assert_eq!(kimi["windows"][1]["windowKey"], "weekly");
    assert_eq!(kimi["windows"][1]["windowMode"], "block");
    assert_eq!(kimi["windows"][1]["windowMinutes"], 10080);

    let deepseek = parse_deepseek_balance(&json!({
        "is_available": true,
        "balance_infos": [{
            "total_balance": "12.5",
            "granted_balance": "2.5",
            "topped_up_balance": "10.0",
            "currency": "USD"
        }]
    }))
    .unwrap()
    .unwrap();
    assert_eq!(deepseek["balance"], 12.5);
    assert_eq!(deepseek["currency"], "USD");
    assert_eq!(deepseek["toppedUpBalance"], 10.0);
    assert_eq!(deepseek["grantedBalance"], 2.5);
    assert_eq!(deepseek["isAvailable"], true);

    // 旧版响应缺少分项/可用字段时输出 null，保持向后兼容。
    let deepseek_legacy = parse_deepseek_balance(&json!({
        "balance_infos": [{"total_balance": "12.5", "currency": "USD"}]
    }))
    .unwrap()
    .unwrap();
    assert_eq!(deepseek_legacy["balance"], 12.5);
    assert!(deepseek_legacy["toppedUpBalance"].is_null());
    assert!(deepseek_legacy["grantedBalance"].is_null());
    assert!(deepseek_legacy["isAvailable"].is_null());

    let zhipu = parse_zhipu_usage(&json!({
            "success": true,
            "data": {
                "level": "pro",
                "limits": [
                    {"type": "CREDIT_LIMIT", "unit": 3, "percentage": 18.0, "nextResetTime": 1_800_000_000_000i64},
                    {"type": "TOKENS_LIMIT", "unit": 6, "percentage": 42.0, "nextResetTime": 1_800_100_000i64},
                    {"type": "TIME_LIMIT", "unit": 3, "percentage": 99.0}
                ]
            }
        }))
        .unwrap()
        .unwrap();
    assert_eq!(zhipu["plan"], "pro");
    assert_eq!(zhipu["windows"].as_array().unwrap().len(), 2);
    assert_eq!(zhipu["windows"][0]["resetsAt"], 1_800_000_000);

    let volc = parse_volcengine_usage(&json!({
        "QuotaUsage": [
            {"Level": "session", "Percent": 101.0, "ResetTimestamp": -1},
            {"Level": "weekly", "Percent": 33.0, "ResetTimestamp": 1_800_000_000}
        ]
    }))
    .unwrap()
    .unwrap();
    assert_eq!(volc["windows"][0]["usedPercent"], 100.0);
    assert_eq!(volc["windows"][0]["windowKey"], "five_hour");
    assert_eq!(volc["windows"][0]["windowMode"], "block");
    assert_eq!(volc["windows"][0]["resetsAt"], Value::Null);
    assert_eq!(volc["windows"][1]["windowKey"], "weekly");
    assert_eq!(volc["windows"][1]["windowMode"], "block");
    assert_eq!(volc["windows"][1]["resetsAt"], 1_800_000_000);

    let claude = parse_claude_usage(&json!({
        "five_hour": {"utilization": 7.0, "resets_at": "2026-08-21T02:00:00Z"},
        "extra_usage": {"is_enabled": true, "utilization": 3.0},
        "inactive": {"status": "not_subscribed", "utilization": 99.0}
    }))
    .unwrap()
    .unwrap();
    assert_eq!(claude["windows"].as_array().unwrap().len(), 3);
    let extra = claude["windows"]
        .as_array()
        .unwrap()
        .iter()
        .find(|window| window["ownRow"] == true)
        .expect("extra_usage row");
    assert_eq!(extra["windowKey"], "extra_usage");
    assert_eq!(extra["windowMode"], "unknown");
}

/// C058: limits[] weekly_scoped 模型专属周限额被解析 (对照 cc-switch 用例)。
fn scoped_limit(model: &str, percent: Value, resets_at: Value, surface: Value) -> Value {
    json!({
        "kind": "weekly_scoped",
        "group": "weekly",
        "percent": percent,
        "resets_at": resets_at,
        "is_active": true,
        "scope": { "model": { "id": null, "display_name": model }, "surface": surface }
    })
}

#[test]
fn claude_usage_renders_scoped_model_weekly_limits() {
    let claude = parse_claude_usage(&json!({
        "five_hour": { "utilization": 12.0, "resets_at": "2026-09-09T15:00:00Z" },
        "seven_day": { "utilization": 25.0, "resets_at": null },
        "seven_day_opus": null,
        "seven_day_sonnet": null,
        "limits": [scoped_limit("Fable", json!(37.5), json!("2026-09-12T00:00:00Z"), Value::Null)]
    }))
    .unwrap()
    .unwrap();
    let windows = claude["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 3);
    let labels: Vec<&str> = windows
        .iter()
        .map(|window| window["label"].as_str().unwrap())
        .collect();
    assert_eq!(labels, ["每 5 小时", "每周", "每周 Fable"]);
    let keys: Vec<&str> = windows
        .iter()
        .map(|window| window["windowKey"].as_str().unwrap())
        .collect();
    assert_eq!(keys, ["five_hour", "weekly", "weekly_scoped:fable"]);
    assert!(windows.iter().all(|window| window["windowMode"] == "block"));
    assert_eq!(windows[2]["usedPercent"], 37.5);
    assert_eq!(windows[2]["windowMinutes"], 10080);
    assert_eq!(windows[2]["resetsAt"], 1_789_171_200);
}

#[test]
fn claude_usage_scoped_limits_override_legacy_and_dedupe() {
    // 模型名 trim+小写归一; is_active=false 不过滤; 同名首条优先 (0% 胜过 90%);
    // 覆盖同名旧版顶层窗口 (Fable 80 → 0)。
    let claude = parse_claude_usage(&json!({
        "seven_day_fable": { "utilization": 80.0, "resets_at": "2026-09-11T00:00:00Z" },
        "seven_day_opus": { "utilization": 20.0 },
        "seven_day_sonnet": { "utilization": 30.0 },
        "limits": [
            scoped_limit("Sonnet", json!(5.0), json!("2026-09-12T00:00:00Z"), Value::Null),
            scoped_limit("  fAbLe  ", json!(0.0), Value::Null, Value::Null),
            scoped_limit("Fable", json!(90.0), json!("2026-09-13T00:00:00Z"), Value::Null),
            scoped_limit("Opus", json!(6.0), json!("2026-09-14T00:00:00Z"), Value::Null)
        ]
    }))
    .unwrap()
    .unwrap();
    let windows = claude["windows"].as_array().unwrap();
    let rendered: Vec<(&str, &Value)> = windows
        .iter()
        .map(|window| (window["label"].as_str().unwrap(), &window["usedPercent"]))
        .collect();
    assert_eq!(
        rendered,
        [
            ("每周 Fable", &json!(0.0)),
            ("每周 Opus", &json!(6.0)),
            ("每周 Sonnet", &json!(5.0))
        ]
    );
    assert_eq!(windows[0]["resetsAt"], Value::Null);
}

#[test]
fn claude_usage_skips_invalid_scoped_rows_and_dirty_windows() {
    let mut invalid = vec![Value::Null, json!("invalid")];
    for (pointer, value) in [
        ("/kind", json!("spend")),
        ("/group", json!("daily")),
        ("/percent", Value::Null),
        ("/percent", json!("37")),
        ("/percent", json!(-1)),
        ("/resets_at", json!(123)),
        ("/scope/model/display_name", Value::Null),
        ("/scope/model/display_name", json!("Unknown")),
        ("/scope/surface", json!("claude_code")),
    ] {
        let mut row = scoped_limit(
            "Fable",
            json!(37.0),
            json!("2026-09-12T00:00:00Z"),
            Value::Null,
        );
        *row.pointer_mut(pointer).unwrap() = value;
        invalid.push(row);
    }
    let mut payload = json!({
        "five_hour": { "utilization": 12.0 },
        "seven_day_fable": { "utilization": 8.0 },
        // 脏窗口逐条跳过, 不再让整卡报错 (C058 前为 invalid_payload 错误)。
        "dirty": { "utilization": "not-a-number" },
        "limits": invalid
    });
    let fallback = parse_claude_usage(&payload).unwrap().unwrap();
    let fallback_windows = fallback["windows"].as_array().unwrap();
    assert_eq!(fallback_windows.len(), 2);
    assert_eq!(fallback_windows[1]["usedPercent"], 8.0);
    payload["limits"].as_array_mut().unwrap().push(scoped_limit(
        "Fable",
        json!(37.0),
        json!("2026-09-12T00:00:00Z"),
        Value::Null,
    ));
    let claude = parse_claude_usage(&payload).unwrap().unwrap();
    let windows = claude["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 2);
    assert_eq!(windows[0]["usedPercent"], 12.0);
    assert_eq!(windows[1]["usedPercent"], 37.0);
}

#[test]
fn claude_usage_does_not_invent_windows_from_empty_limits() {
    for limits in [Value::Null, json!([]), json!({})] {
        let claude = parse_claude_usage(&json!({
            "five_hour": { "utilization": 12.0 },
            "limits": limits
        }))
        .unwrap()
        .unwrap();
        let windows = claude["windows"].as_array().unwrap();
        assert_eq!(windows.len(), 1);
        assert_eq!(windows[0]["label"], "每 5 小时");
    }
    let only_scoped = parse_claude_usage(&json!({
        "limits": [scoped_limit("Fable", json!(100.0), Value::Null, Value::Null)]
    }))
    .unwrap()
    .unwrap();
    let windows = only_scoped["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 1);
    assert_eq!(windows[0]["label"], "每周 Fable");
    assert_eq!(windows[0]["usedPercent"], 100.0);
}

#[test]
fn zhipu_current_credit_limit_array_response_is_rendered() {
    let zhipu = parse_zhipu_usage(&json!({
        "code": 200,
        "message": "success",
        "data": [
            {
                "type": "CREDIT_LIMIT",
                "unit": 3,
                "number": 5,
                "currentValue": 5,
                "remaining": 0,
                "nextResetTime": 1_800_000_000_000i64
            },
            {
                "type": "CREDIT_LIMIT",
                "unit": 6,
                "number": 1,
                "currentValue": 2,
                "remaining": 8,
                "nextResetTime": 1_800_100_000_000i64
            }
        ]
    }))
    .unwrap()
    .unwrap();

    assert_eq!(zhipu["plan"], Value::Null);
    assert_eq!(zhipu["windows"].as_array().unwrap().len(), 2);
    assert_eq!(zhipu["windows"][0]["label"], "每 5 小时");
    assert_eq!(zhipu["windows"][0]["windowKey"], "five_hour");
    assert_eq!(zhipu["windows"][0]["windowMode"], "block");
    assert_eq!(zhipu["windows"][0]["usedPercent"], 100.0);
    assert_eq!(zhipu["windows"][0]["resetsAt"], 1_800_000_000);
    assert_eq!(zhipu["windows"][1]["label"], "每周");
    assert_eq!(zhipu["windows"][1]["windowKey"], "weekly");
    assert_eq!(zhipu["windows"][1]["windowMode"], "block");
    assert_eq!(zhipu["windows"][1]["usedPercent"], 20.0);
    assert_eq!(zhipu["windows"][1]["resetsAt"], 1_800_100_000);
}

/// C204: 官方端点 `/zen/go/v1/usage` 公开实测响应样例 (issue #43983 形状) 三窗口全解析.
#[test]
fn opencode_usage_parser_reads_official_endpoint_shape() {
    let payload = json!({
        "usage": {
            "rolling": {"status": "ok", "percent": 1, "resetsAt": "2026-09-30T17:15:45.084Z"},
            "weekly": {"status": "ok", "percent": 25, "resetsAt": "2026-10-05T00:00:00.000Z"},
            "monthly": {"status": "ok", "percent": 29, "resetsAt": "2026-10-21T07:45:46.000Z"}
        }
    });
    let parsed = parse_opencode_go_usage(&payload).unwrap().unwrap();
    let windows = parsed["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 3);
    assert_eq!(windows[0]["label"], "每 5 小时");
    assert_eq!(windows[0]["windowKey"], "five_hour");
    assert_eq!(windows[0]["windowMode"], "block");
    assert_eq!(windows[0]["usedPercent"], 1.0);
    assert_eq!(windows[0]["windowMinutes"], 300);
    assert_eq!(windows[0]["resetsAt"], 1_790_788_545);
    assert_eq!(windows[1]["label"], "每周");
    assert_eq!(windows[1]["resetsAt"], 1_791_158_400);
    assert_eq!(windows[2]["label"], "每月");
    assert_eq!(windows[2]["resetsAt"], 1_792_568_746);
}

/// C204: rate-limited 窗口照常输出 (percent 即权威用量), 个别窗口缺失跳过,
/// percent 截断到 [0,100].
#[test]
fn opencode_usage_parser_keeps_limited_windows_and_skips_missing() {
    let payload = json!({
        "usage": {
            "rolling": {"status": "rate-limited", "percent": 100, "resetsAt": "2026-09-30T17:15:45Z"},
            "monthly": {"status": "ok", "percent": 250.0, "resetsAt": "2026-10-21T07:45:46Z"}
        }
    });
    let parsed = parse_opencode_go_usage(&payload).unwrap().unwrap();
    let windows = parsed["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 2, "rate-limited 不丢弃, 缺失的 weekly 跳过");
    assert_eq!(windows[0]["usedPercent"], 100.0);
    assert_eq!(windows[1]["usedPercent"], 100.0, "250 截断到 100");

    // usage 缺失 / 非对象 / 三窗口全缺 → fail-visible 报错.
    assert!(parse_opencode_go_usage(&json!({})).is_err());
    assert!(parse_opencode_go_usage(&json!({"usage": "ok"})).is_err());
    assert!(parse_opencode_go_usage(&json!({"usage": {}})).is_err());
    // 个别窗口缺 percent 字段 → 报错 (不静默置 0).
    assert!(parse_opencode_go_usage(
        &json!({"usage": {"rolling": {"status": "ok", "resetsAt": "2026-09-30T17:15:45Z"}}})
    )
    .is_err());
}

#[test]
fn grok_parser_handles_bounded_grpc_web_heuristic() {
    let reset = 1_800_000_100u64;
    let nested_reset = {
        let mut value = vec![0x08];
        value.extend(encode_varint(reset));
        value
    };
    let mut nested = vec![0x2a, nested_reset.len() as u8];
    nested.extend(nested_reset);
    nested.extend([0x30, 0x01]);
    let mut body = vec![0x0d];
    body.extend(20.0f32.to_le_bytes());
    body.extend([0x0a, nested.len() as u8]);
    body.extend(nested);
    let parsed = parse_grok_usage(&body, 1_800_000_000).unwrap().unwrap();
    assert_eq!(parsed["windows"][0]["usedPercent"], 20.0);
    assert_eq!(parsed["windows"][0]["label"], "每 5 小时");
    assert_eq!(parsed["windows"][0]["windowKey"], "five_hour");
    assert_eq!(parsed["windows"][0]["windowMode"], "block");
}

fn encode_varint(mut value: u64) -> Vec<u8> {
    let mut output = Vec::new();
    loop {
        let mut byte = (value & 0x7f) as u8;
        value >>= 7;
        if value != 0 {
            byte |= 0x80;
        }
        output.push(byte);
        if value == 0 {
            return output;
        }
    }
}

/// C254: Kimi 负 `remaining` 不得产生 >100% 的进度条。
#[test]
fn kimi_negative_remaining_clamps_percent() {
    let parsed = parse_kimi_usage(&json!({
        "limits": [{"detail": {"limit": 100, "remaining": -50, "resetTime": 1792485144}}],
        "usage": {"limit": 100, "remaining": -25}
    }))
    .unwrap()
    .unwrap();
    let windows = parsed["windows"].as_array().unwrap();
    assert_eq!(windows[0]["usedPercent"], 100.0);
    assert_eq!(windows[1]["usedPercent"], 100.0);
}

fn stepfun_official_payload() -> Value {
    json!({
        "schema_version": 1,
        "observed_at_ms": 1_767_196_800_000_i64,
        "scope": "personal_account",
        "account": {"id": "123456789012345678"},
        "plan": {
            "state": "known",
            "family": "token",
            "name": "Token-Plus-月付-官方原价",
            "subscription": {
                "id": "123456",
                "expires_at_ms": 1_769_875_200_000_i64
            }
        },
        "quota": {
            "state": "known",
            "allowed": true,
            "reason": null,
            "windows": [],
            "credit_buckets": [
                {
                    "type": "subscription",
                    "total": "1600000000",
                    "remaining": "983000000",
                    "used_percent": 38.5625,
                    "resets_at_ms": null,
                    "expires_at_ms": 1_769_875_200_000_i64
                },
                {
                    "type": "topup",
                    "total": "100",
                    "remaining": "80",
                    "resets_at_ms": 1_770_000_000_000_i64,
                    "expires_at_ms": null
                }
            ]
        }
    })
}

#[test]
fn stepfun_parser_maps_official_schema_credit_buckets() {
    let result = parse_stepfun_usage(&stepfun_official_payload())
        .unwrap()
        .unwrap();
    assert_eq!(result["kind"], "windows");
    assert_eq!(result["plan"], "Token-Plus-月付-官方原价");
    let windows = result["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 2);
    assert_eq!(windows[0]["label"], "Credits");
    assert_eq!(windows[0]["windowKey"], "credits");
    assert_eq!(windows[0]["windowMode"], "unknown");
    assert!(windows[0]["windowMinutes"].is_null());
    assert!((windows[0]["usedPercent"].as_f64().unwrap() - 38.5625).abs() < 0.001);
    assert!(windows[0]["resetsAt"].is_null());
    assert_eq!(windows[1]["label"], "加油包 Credits");
    assert_eq!(windows[1]["windowKey"], "topup_credits");
    assert!((windows[1]["usedPercent"].as_f64().unwrap() - 20.0).abs() < 0.001);
    assert_eq!(windows[1]["resetsAt"], 1_770_000_000_i64);
}

#[test]
fn stepfun_parser_fails_closed_on_unknown_schema_or_empty_buckets() {
    let mut unknown = stepfun_official_payload();
    unknown["schema_version"] = json!(2);
    assert_eq!(
        parse_stepfun_usage(&unknown).unwrap_err().diagnostic.code,
        "PROVIDER_INVALID_PAYLOAD"
    );
    let mut missing_quota = stepfun_official_payload();
    missing_quota.as_object_mut().unwrap().remove("quota");
    assert_eq!(
        parse_stepfun_usage(&missing_quota)
            .unwrap_err()
            .diagnostic
            .code,
        "PROVIDER_INVALID_PAYLOAD"
    );
    let mut empty = stepfun_official_payload();
    empty["quota"]["credit_buckets"] = json!([]);
    assert!(parse_stepfun_usage(&empty).unwrap().is_none());
    // 旧 Oasis 响应不再被接受。
    let legacy = json!({
        "plan_name": "Plus",
        "plan_credit_rate_limit": {
            "subscription_credit_left_rate": 0.9,
            "credit_buckets": []
        }
    });
    assert_eq!(
        parse_stepfun_usage(&legacy).unwrap_err().diagnostic.code,
        "PROVIDER_INVALID_PAYLOAD"
    );
}

#[test]
fn stepfun_provider_queries_official_usage_with_bearer_api_key() {
    let http = FixtureHttp::new(vec![Ok(HttpResponse {
        status: 200,
        body: serde_json::to_vec(&stepfun_official_payload()).unwrap(),
    })]);
    let request = ProviderRequest {
        account_id: Some("step-acc".to_owned()),
        captured_at: "2026-09-21T00:00:00Z".to_owned(),
        timeout: Duration::from_secs(5),
        max_response_body_bytes: 65536,
        credential: Some(json!({ "api_key": "sk-stepfun-fixture" })),
    };
    let result = StepFunProvider
        .query(&request, &http, &CancellationToken::default())
        .unwrap()
        .unwrap();
    assert_eq!(result["kind"], "windows");
    assert_eq!(result["plan"], "Token-Plus-月付-官方原价");
    assert!(result.get("credential_update").is_none());
    let requests = http.requests();
    assert_eq!(requests.len(), 1);
    assert_eq!(requests[0].method, "GET");
    assert_eq!(requests[0].url, STEPFUN_USAGE_URL);
    assert_eq!(
        requests[0].headers["Authorization"],
        "Bearer sk-stepfun-fixture"
    );
    assert_eq!(requests[0].headers["Accept"], "application/json");
    assert!(requests[0].body.is_none());
}

#[test]
fn stepfun_provider_maps_auth_failures_fail_closed() {
    for (status, expected) in [
        (401, "PROVIDER_AUTH_REJECTED"),
        (403, "PROVIDER_PERMISSION_DENIED"),
    ] {
        let http = FixtureHttp::new(vec![Ok(HttpResponse {
            status,
            body: b"{}".to_vec(),
        })]);
        let request = ProviderRequest {
            account_id: Some("step-acc".to_owned()),
            captured_at: "2026-09-21T00:00:00Z".to_owned(),
            timeout: Duration::from_secs(5),
            max_response_body_bytes: 65536,
            credential: Some(json!({ "api_key": "sk-stepfun-fixture" })),
        };
        let error = StepFunProvider
            .query(&request, &http, &CancellationToken::default())
            .unwrap_err();
        assert_eq!(error.diagnostic.code, expected, "HTTP {status}");
        assert_eq!(http.requests().len(), 1);
    }
}

#[test]
fn stepfun_provider_rejects_legacy_oasis_token_credential() {
    let http = FixtureHttp::new(vec![]);
    let request = ProviderRequest {
        account_id: Some("step-acc".to_owned()),
        captured_at: "2026-09-21T00:00:00Z".to_owned(),
        timeout: Duration::from_secs(5),
        max_response_body_bytes: 65536,
        credential: Some(json!({ "token": "legacy-oasis-fixture" })),
    };
    let error = StepFunProvider
        .query(&request, &http, &CancellationToken::default())
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_INVALID_CREDENTIAL");
    assert!(http.requests().is_empty());
}

fn ollama_balance_payload() -> Value {
    json!({
        "included": {
            "balance_usd": 72.5,
            "allowance_usd": 100,
            "period": {
                "from": "2026-09-15T09:30:00Z",
                "until": "2026-10-15T09:30:00Z"
            }
        },
        "purchased": {"balance_usd": 25}
    })
}

#[test]
fn ollama_parser_maps_current_plan_monthly_window_and_amount_detail() {
    let result = parse_ollama_balance(&ollama_balance_payload(), Some("pro"))
        .unwrap()
        .unwrap();
    assert_eq!(result["kind"], "windows");
    assert_eq!(result["plan"], "pro");
    assert_eq!(result["balance"], 25.0);
    assert_eq!(result["currency"], "USD");
    assert!(result.get("extra").is_none());
    let windows = result["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 1);
    assert_eq!(windows[0]["label"], "每月窗口");
    assert_eq!(windows[0]["windowKey"], "monthly");
    assert_eq!(windows[0]["windowMode"], "block");
    assert_eq!(windows[0]["windowMinutes"], 43_200);
    assert!((windows[0]["usedPercent"].as_f64().unwrap() - 27.5).abs() < 0.001);
    assert_eq!(
        windows[0]["amountDetail"],
        json!({
            "usedAmount": 27.5,
            "remainingAmount": 72.5,
            "currency": "USD"
        })
    );
    assert_eq!(windows[0]["resetsAt"], 1_792_056_600_i64);
}

#[test]
fn ollama_parser_clamps_usage_and_omits_zero_balance() {
    let mut exhausted = ollama_balance_payload();
    exhausted["included"]["balance_usd"] = json!(0.0);
    exhausted["purchased"]["balance_usd"] = json!(0.0);
    let result = parse_ollama_balance(&exhausted, None).unwrap().unwrap();
    assert_eq!(result["kind"], "windows");
    assert!(result["plan"].is_null());
    assert_eq!(result["windows"][0]["usedPercent"], 100.0);
    assert!(result.get("balance").is_none());
    assert_eq!(result["currency"], "USD");
    assert!(result.get("extra").is_none());
    assert_eq!(result["windows"][0]["amountDetail"]["usedAmount"], 100.0);
    assert_eq!(result["windows"][0]["amountDetail"]["remainingAmount"], 0.0);
}

#[test]
fn ollama_parser_maps_pay_as_you_go_to_balance_kind() {
    let payload = json!({
        "included": {"balance_usd": 0.0, "allowance_usd": 0},
        "purchased": {"balance_usd": 12.5}
    });
    let result = parse_ollama_balance(&payload, None).unwrap().unwrap();
    assert_eq!(result["kind"], "balance");
    assert!(result["windows"].as_array().unwrap().is_empty());
    assert_eq!(result["balance"], 12.5);
    assert_eq!(result["currency"], "USD");
    assert!(result.get("extra").is_none());
    assert!(result["plan"].is_null());
}

#[test]
fn ollama_parser_maps_legacy_session_and_weekly_windows() {
    let payload = json!({
        "included": {
            "session": {"remaining_percent": 75, "resets_at": "2026-10-01T07:00:00Z"},
            "weekly": {"remaining_percent": 40, "resets_at": "2026-10-05T00:00:00Z"}
        },
        "purchased": {"balance_usd": 25}
    });
    let result = parse_ollama_balance(&payload, None).unwrap().unwrap();
    assert_eq!(result["kind"], "windows");
    assert!(result["plan"].is_null());
    assert_eq!(result["balance"], 25.0);
    assert_eq!(result["currency"], "USD");
    assert!(result.get("extra").is_none());
    let windows = result["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 2);
    assert_eq!(windows[0]["label"], "会话窗口");
    assert_eq!(windows[0]["windowKey"], "five_hour");
    assert_eq!(windows[0]["windowMinutes"], 300);
    assert_eq!(windows[0]["usedPercent"], 25.0);
    assert_eq!(windows[0]["resetsAt"], 1_790_838_000_i64);
    assert_eq!(windows[1]["label"], "每周窗口");
    assert_eq!(windows[1]["windowKey"], "weekly");
    assert_eq!(windows[1]["windowMinutes"], 10_080);
    assert_eq!(windows[1]["usedPercent"], 60.0);
    assert_eq!(windows[1]["resetsAt"], 1_791_158_400_i64);
    assert!(windows[0].get("amountDetail").is_none());
    assert!(windows[1].get("amountDetail").is_none());
    assert!(result.get("extra").is_none());
}

#[test]
fn ollama_parser_fails_closed_on_missing_fields() {
    assert_eq!(
        parse_ollama_balance(&json!({}), None)
            .unwrap_err()
            .diagnostic
            .code,
        "PROVIDER_INVALID_PAYLOAD"
    );
    assert_eq!(
        parse_ollama_balance(&json!({"included": {}, "purchased": {}}), None)
            .unwrap_err()
            .diagnostic
            .code,
        "PROVIDER_INVALID_PAYLOAD"
    );
    let missing_balance = json!({
        "included": {"allowance_usd": 100, "period": {"until": "2026-10-15T09:30:00Z"}},
        "purchased": {"balance_usd": 0}
    });
    assert_eq!(
        parse_ollama_balance(&missing_balance, None)
            .unwrap_err()
            .diagnostic
            .code,
        "PROVIDER_INVALID_PAYLOAD"
    );
    let broken_legacy = json!({
        "included": {"session": {"resets_at": "2026-10-01T07:00:00Z"}},
        "purchased": {"balance_usd": 0}
    });
    assert_eq!(
        parse_ollama_balance(&broken_legacy, None)
            .unwrap_err()
            .diagnostic
            .code,
        "PROVIDER_INVALID_PAYLOAD"
    );
}

#[test]
fn ollama_provider_queries_balance_then_me_with_bearer_api_key() {
    let http = FixtureHttp::new(vec![
        response(&serde_json::to_string(&ollama_balance_payload()).unwrap()),
        response(r#"{"id":"u1","email":"llama@example.com","name":"llama","plan":"pro"}"#),
    ]);
    let request = provider_request("ollama", json!({ "api_key": "ollama-fixture-key" }));
    let result = OllamaProvider
        .query(&request, &http, &CancellationToken::default())
        .unwrap()
        .unwrap();
    assert_eq!(result["kind"], "windows");
    assert_eq!(result["plan"], "pro");
    assert_eq!(result["balance"], 25.0);
    let requests = http.requests();
    assert_eq!(requests.len(), 2);
    assert_eq!(requests[0].method, "GET");
    assert_eq!(requests[0].url, OLLAMA_BALANCE_URL);
    assert_eq!(
        requests[0].headers["Authorization"],
        "Bearer ollama-fixture-key"
    );
    assert_eq!(requests[0].headers["Accept"], "application/json");
    assert!(requests[0].body.is_none());
    assert_eq!(requests[1].method, "POST");
    assert_eq!(requests[1].url, OLLAMA_ME_URL);
    assert_eq!(
        requests[1].headers["Authorization"],
        "Bearer ollama-fixture-key"
    );
    assert_eq!(requests[1].body.as_deref(), Some(&[][..]));
}

#[test]
fn ollama_provider_me_failure_keeps_balance_and_null_plan() {
    for me_response in [
        Ok(HttpResponse {
            status: 503,
            body: b"{\"error\":\"unavailable\"}".to_vec(),
        }),
        Ok(HttpResponse {
            status: 401,
            body: b"{}".to_vec(),
        }),
        response("{}"),
        Err(ProviderError::new(
            "PROVIDER_TRANSPORT_ERROR",
            "request",
            "boom",
            true,
        )),
    ] {
        let http = FixtureHttp::new(vec![
            response(&serde_json::to_string(&ollama_balance_payload()).unwrap()),
            me_response,
        ]);
        let request = provider_request("ollama", json!({ "api_key": "ollama-fixture-key" }));
        let result = OllamaProvider
            .query(&request, &http, &CancellationToken::default())
            .unwrap()
            .unwrap();
        assert_eq!(result["kind"], "windows");
        assert!(result["plan"].is_null());
        assert_eq!(result["balance"], 25.0);
        assert_eq!(http.requests().len(), 2);
    }
}

#[test]
fn ollama_provider_maps_auth_permission_and_rate_limit_failures() {
    for (status, expected) in [
        (401, "PROVIDER_AUTH_REJECTED"),
        (403, "PROVIDER_PERMISSION_DENIED"),
        (429, "PROVIDER_RATE_LIMIT"),
    ] {
        let http = FixtureHttp::new(vec![Ok(HttpResponse {
            status,
            body: b"{}".to_vec(),
        })]);
        let request = provider_request("ollama", json!({ "api_key": "ollama-fixture-key" }));
        let error = OllamaProvider
            .query(&request, &http, &CancellationToken::default())
            .unwrap_err();
        assert_eq!(error.diagnostic.code, expected, "HTTP {status}");
        assert_eq!(http.requests().len(), 1, "失败时不得请求 /api/me");
    }
}
