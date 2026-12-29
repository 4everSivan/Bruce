use super::tests_parsers::{provider_request, response, FixtureHttp};
use super::{
    build_codebuddy_result, catalog_entry_for_app, codebuddy_base_url,
    codebuddy_package_detail_requests, finalize_provider_outcome, parse_codebuddy_packages,
    parse_codebuddy_summary, provider_for_app, resolve_service_catalog, subscription_provider_id,
    AccountDescriptor, CatalogInput, CodeBuddyExpiry, CodeBuddyProvider, CodeBuddySummary,
    HttpResponse, ProviderError, QuotaProvider, ServiceDescriptor, CODEBUDDY_FREE_PACKAGES_PATH,
    CODEBUDDY_FREE_PACKAGE_CODES, CODEBUDDY_PAID_PACKAGES_PATH, CODEBUDDY_PAID_PACKAGE_CODES,
    CODEBUDDY_SUMMARY_PATH,
};
use chrono::{FixedOffset, NaiveDateTime};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::time::Duration;

const TOKEN: &str = "codebuddy-fixture-access-token";

fn codebuddy_request(credential: Value) -> super::ProviderRequest {
    provider_request("codebuddy", credential)
}

fn finalized_service(result: Result<Option<Value>, ProviderError>) -> Value {
    finalize_provider_outcome(
        "codebuddy",
        json!({"status": "ok", "note": ""}),
        Some("codebuddy-cli"),
        result,
    )
    .service
}

fn json_response(value: Value) -> Result<HttpResponse, ProviderError> {
    response(&serde_json::to_string(&value).unwrap())
}

fn status_response(status: u16, body: &str) -> Result<HttpResponse, ProviderError> {
    Ok(HttpResponse {
        status,
        body: body.as_bytes().to_vec(),
    })
}

fn beijing_millis(text: &str) -> i64 {
    let offset = FixedOffset::east_opt(8 * 3600).unwrap();
    NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M:%S")
        .unwrap()
        .and_local_timezone(offset)
        .single()
        .unwrap()
        .timestamp_millis()
}

fn summary_response(plan: &str, packages: Vec<Value>) -> Value {
    json!({
        "code": 0,
        "msg": "success",
        "data": {
            "SubscriptionPackageName": plan,
            "Packages": packages,
        },
    })
}

fn summary_package(code: Option<&str>, total: Value, remaining: Value, used: Value) -> Value {
    let mut package = json!({
        "CycleTotalCapacity": total,
        "CycleRemainCapacity": remaining,
        "CycleUsedCapacity": used,
    });
    if let Some(code) = code {
        package["PackageCode"] = json!(code);
    }
    package
}

#[test]
fn codebuddy_summary_then_detail_requests_and_credits_window() {
    let summary = summary_response(
        "体验版",
        vec![
            summary_package(
                Some("TCACA_code_008_cfWoLwvjU4"),
                json!("100.0"),
                json!("70.0"),
                json!("30.0"),
            ),
            summary_package(
                Some("TCACA_code_002_AkiJS3ZHF5"),
                json!(200),
                json!(150),
                json!("50"),
            ),
        ],
    );
    let free_payload = json!({
        "code": 0,
        "data": {
            "Accounts": [
                {
                    "ResourceId": 11,
                    "CapacityType": 0,
                    "CapacitySizePrecise": 0,
                    "CycleCapacityRemain": "70",
                    "DeductionEndTime": "2026-12-31 23:59:59",
                    "CycleEndTime": "2027-12-31 23:59:59"
                }
            ]
        }
    });
    let paid_expiry_ms = 1_900_000_000_000_i64;
    let paid_payload = json!({
        "code": 0,
        "data": {
            "Accounts": [
                {
                    "ResourceId": 22,
                    "CapacityType": "0",
                    "CapacitySizePrecise": 0,
                    "CycleCapacityRemain": 150,
                    "DeductionEndTime": paid_expiry_ms,
                    "CycleEndTime": "2035-01-01 00:00:00"
                }
            ]
        }
    });
    let http = FixtureHttp::new(vec![
        json_response(summary),
        json_response(free_payload),
        json_response(paid_payload),
    ]);
    let request = codebuddy_request(json!({
        "display_name": "CodeBuddy",
        "access_token": TOKEN,
        "uid": "fixture-uid",
        "domain": "www.codebuddy.cn"
    }));
    let result = CodeBuddyProvider
        .query(&request, &http, &super::CancellationToken::new())
        .unwrap()
        .unwrap();

    let requests = http.requests();
    assert_eq!(requests.len(), 3);
    for request in &requests {
        assert_eq!(request.headers["User-Agent"], "Bruce-collector");
    }
    assert_eq!(
        requests[0].url,
        format!("https://www.codebuddy.cn{CODEBUDDY_SUMMARY_PATH}")
    );
    assert_eq!(requests[0].method, "POST");
    assert_eq!(requests[0].body.as_deref(), Some(b"{}".as_slice()));
    assert_eq!(requests[0].timeout, Duration::from_secs(8));
    assert_eq!(
        requests[0].headers["Authorization"],
        format!("Bearer {TOKEN}")
    );
    assert_eq!(requests[0].headers["X-User-Id"], "fixture-uid");
    assert_eq!(requests[0].headers["X-Product"], "SaaS");
    assert_eq!(requests[0].headers["X-Domain"], "www.codebuddy.cn");
    assert_eq!(requests[0].headers["Accept-Language"], "zh");
    assert_eq!(requests[0].headers["Content-Type"], "application/json");

    assert_eq!(
        requests[1].url,
        format!("https://www.codebuddy.cn{CODEBUDDY_FREE_PACKAGES_PATH}")
    );
    let free_body: Value = serde_json::from_slice(requests[1].body.as_deref().unwrap()).unwrap();
    assert_eq!(free_body["PageNumber"], 1);
    assert_eq!(free_body["PageSize"], 200);
    assert_eq!(
        free_body["PackageCodes"],
        serde_json::to_value(CODEBUDDY_FREE_PACKAGE_CODES).unwrap()
    );
    assert_eq!(free_body["Status"], json!([0, 3]));
    assert_eq!(free_body["SlicePeriodStartTime"], "2026-08-21 00:00:00");
    assert_eq!(free_body["SlicePeriodEndTime"], "2026-08-21 23:59:59");
    assert!(free_body.get("NeedRenewInfo").is_none());

    assert_eq!(
        requests[2].url,
        format!("https://www.codebuddy.cn{CODEBUDDY_PAID_PACKAGES_PATH}")
    );
    let paid_body: Value = serde_json::from_slice(requests[2].body.as_deref().unwrap()).unwrap();
    assert_eq!(paid_body["PageNumber"], 1);
    assert_eq!(paid_body["PageSize"], 200);
    assert_eq!(
        paid_body["PackageCodes"],
        serde_json::to_value(CODEBUDDY_PAID_PACKAGE_CODES).unwrap()
    );
    assert_eq!(paid_body["Status"], json!([0, 3]));
    assert_eq!(paid_body["NeedRenewInfo"], true);
    assert!(paid_body.get("SlicePeriodStartTime").is_none());
    assert!(paid_body.get("SlicePeriodEndTime").is_none());

    assert_eq!(result["kind"], "windows");
    assert_eq!(result["plan"], "体验版");
    let windows = result["windows"].as_array().unwrap();
    assert_eq!(windows.len(), 1);
    let window = &windows[0];
    assert_eq!(window["label"], "本周期积分");
    assert_eq!(window["windowKey"], "credits");
    assert_eq!(window["windowMode"], "unknown");
    assert!(window["windowMinutes"].is_null());
    let percent = window["usedPercent"].as_f64().unwrap();
    assert!((percent - (80.0 / 300.0 * 100.0)).abs() < 1e-9);
    let free_expiry_secs = beijing_millis("2026-12-31 23:59:59") / 1000;
    let paid_expiry_secs = paid_expiry_ms / 1000;
    assert_eq!(
        window["resetsAt"],
        json!(free_expiry_secs.min(paid_expiry_secs))
    );
    assert_eq!(
        window["amountDetail"],
        json!({"usedAmount": 80.0, "remainingAmount": 220.0, "currency": "credits"})
    );
    assert!(result.get("credential_update").is_none());
    assert!(!result.to_string().contains(TOKEN));
}

#[test]
fn codebuddy_accept_language_and_domain_whitelist() {
    let http = FixtureHttp::new(vec![json_response(summary_response(
        "Free",
        vec![summary_package(None, json!(10), json!(5), json!(5))],
    ))]);
    let request = codebuddy_request(json!({
        "display_name": "CodeBuddy",
        "access_token": TOKEN,
        "uid": "u-1",
        "domain": "api.codebuddy.ai",
        "accept_language": "en"
    }));
    let result = CodeBuddyProvider
        .query(&request, &http, &super::CancellationToken::new())
        .unwrap()
        .unwrap();
    assert_eq!(result["windows"][0]["windowKey"], "credits");
    let requests = http.requests();
    assert_eq!(requests.len(), 1);
    assert_eq!(
        requests[0].url,
        "https://api.codebuddy.ai/billing/meter/get-user-resource-summary"
    );
    assert_eq!(requests[0].headers["Accept-Language"], "en");
    assert_eq!(requests[0].headers["User-Agent"], "Bruce-collector");
    assert_eq!(requests[0].headers["X-Domain"], "api.codebuddy.ai");

    for allowed in [
        ("codebuddy.cn", "https://codebuddy.cn"),
        ("codebuddy.ai", "https://codebuddy.ai"),
        ("www.codebuddy.cn", "https://www.codebuddy.cn"),
        ("a.b.codebuddy.ai.", "https://a.b.codebuddy.ai"),
        ("WWW.CODEBUDDY.CN", "https://www.codebuddy.cn"),
    ] {
        assert_eq!(
            codebuddy_base_url(Some(allowed.0)).as_deref(),
            Some(allowed.1)
        );
    }
    for rejected in [
        "codebuddy.cn.attacker.com",
        "evilcodebuddy.cn",
        "codebuddy.cn.evil.com",
        "codebuddy-cn.com",
        "codebuddy.ai.example",
        "https://codebuddy.cn",
        "codebuddy.cn/path",
        "codebuddy.cn:443",
        "code..codebuddy.cn",
        "-bad.codebuddy.cn",
        "",
    ] {
        assert_eq!(codebuddy_base_url(Some(rejected)), None, "{rejected}");
    }
    assert_eq!(codebuddy_base_url(None), None);

    // 伪装域名不发起任何请求且返回认不出站点。
    let spoof_http = FixtureHttp::new(vec![]);
    let spoof_request = codebuddy_request(json!({
        "display_name": "CodeBuddy",
        "access_token": TOKEN,
        "uid": "u-1",
        "domain": "codebuddy.cn.attacker.com"
    }));
    let spoof = CodeBuddyProvider
        .query(
            &spoof_request,
            &spoof_http,
            &super::CancellationToken::new(),
        )
        .unwrap()
        .unwrap();
    assert_eq!(spoof["status"], "empty");
    assert!(spoof["note"].as_str().unwrap().contains("认不出"));
    assert!(spoof_http.requests().is_empty());

    // 缺少 domain 同样视为认不出站点。
    let missing_domain_http = FixtureHttp::new(vec![]);
    let missing_domain = CodeBuddyProvider
        .query(
            &codebuddy_request(json!({
                "display_name": "CodeBuddy",
                "access_token": TOKEN,
                "uid": "u-1"
            })),
            &missing_domain_http,
            &super::CancellationToken::new(),
        )
        .unwrap()
        .unwrap();
    assert_eq!(missing_domain["status"], "empty");
    assert!(missing_domain["note"].as_str().unwrap().contains("认不出"));
    assert!(missing_domain_http.requests().is_empty());
}

#[test]
fn codebuddy_expired_tokens_enterprise_and_invalid_credentials_never_send_requests() {
    let expired_refresh = FixtureHttp::new(vec![]);
    let result = CodeBuddyProvider
        .query(
            &codebuddy_request(json!({
                "display_name": "CodeBuddy",
                "access_token": TOKEN,
                "uid": "u-1",
                "domain": "www.codebuddy.cn",
                "access_expires_at": "2100000000000",
                "refresh_expires_at": 1_600_000_000_000_i64
            })),
            &expired_refresh,
            &super::CancellationToken::new(),
        )
        .unwrap()
        .unwrap();
    assert_eq!(result["status"], "empty");
    assert!(result["note"].as_str().unwrap().contains("已失效"));
    assert!(expired_refresh.requests().is_empty());

    let expired_access = FixtureHttp::new(vec![]);
    let result = CodeBuddyProvider
        .query(
            &codebuddy_request(json!({
                "display_name": "CodeBuddy",
                "access_token": TOKEN,
                "uid": "u-1",
                "domain": "www.codebuddy.cn",
                "access_expires_at": 1_600_000_000_000_i64,
                "refresh_expires_at": 2_100_000_000_000_i64
            })),
            &expired_access,
            &super::CancellationToken::new(),
        )
        .unwrap()
        .unwrap();
    assert_eq!(result["status"], "empty");
    assert!(result["note"].as_str().unwrap().contains("待续期"));
    assert!(expired_access.requests().is_empty());

    // refresh 与 access 均过期时按登录失效处理。
    let both_expired = FixtureHttp::new(vec![]);
    let result = CodeBuddyProvider
        .query(
            &codebuddy_request(json!({
                "display_name": "CodeBuddy",
                "access_token": TOKEN,
                "uid": "u-1",
                "domain": "www.codebuddy.cn",
                "access_expires_at": 1_600_000_000_000_i64,
                "refresh_expires_at": 1_600_000_000_000_i64
            })),
            &both_expired,
            &super::CancellationToken::new(),
        )
        .unwrap()
        .unwrap();
    assert!(result["note"].as_str().unwrap().contains("已失效"));
    assert!(both_expired.requests().is_empty());

    let enterprise_http = FixtureHttp::new(vec![]);
    let enterprise = CodeBuddyProvider
        .query(
            &codebuddy_request(json!({
                "display_name": "CodeBuddy",
                "access_token": TOKEN,
                "uid": "u-1",
                "domain": "www.codebuddy.cn",
                "enterprise_id": "ent-1",
                "access_expires_at": 2_100_000_000_000_i64
            })),
            &enterprise_http,
            &super::CancellationToken::new(),
        )
        .unwrap()
        .unwrap();
    assert_eq!(enterprise["status"], "empty");
    assert_eq!(enterprise["note"], "暂不支持企业账号额度");
    assert!(enterprise_http.requests().is_empty());

    for credential in [
        json!({"display_name": "CodeBuddy", "uid": "u-1", "domain": "www.codebuddy.cn"}),
        json!({"display_name": "CodeBuddy", "access_token": "", "uid": "u-1", "domain": "www.codebuddy.cn"}),
        json!({"display_name": "CodeBuddy", "access_token": TOKEN, "domain": "www.codebuddy.cn"}),
        json!({"display_name": "CodeBuddy", "access_token": "bad token", "uid": "u-1", "domain": "www.codebuddy.cn"}),
    ] {
        let http = FixtureHttp::new(vec![]);
        let error = CodeBuddyProvider
            .query(
                &codebuddy_request(credential),
                &http,
                &super::CancellationToken::new(),
            )
            .unwrap_err();
        assert_eq!(error.diagnostic.code, "PROVIDER_INVALID_CREDENTIAL");
        assert!(http.requests().is_empty());
    }
}

#[test]
fn codebuddy_rejection_notes_are_bounded_and_never_echo_untrusted_text() {
    let denied = "CodeBuddy 请求被拒绝 (HTTP 403)";
    let reason = "CodeBuddy 请求被拒绝 (HTTP 403)，请求不合法";
    let oversized = json!({"msg":"请求不合法","extra":"x".repeat(4096)}).to_string();
    let secret = json!({"msg": format!("请求不合法 Bearer {TOKEN} uid=fixture-uid")}).to_string();
    for (status, body, expected) in [
        (
            401,
            r#"{"msg":"请求不合法"}"#,
            "CodeBuddy 登录态已失效, 请在 CodeBuddy CLI 重新登录 (HTTP 401)",
        ),
        (403, r#"{"msg":"请求不合法"}"#, reason),
        (403, r#"{"message":"请求不合法"}"#, reason),
        (
            403,
            r#"{"msg":"权限不足"}"#,
            "CodeBuddy 请求被拒绝 (HTTP 403)，权限不足",
        ),
        (403, "", denied),
        (403, "{", denied),
        (403, "<html>请求不合法</html>", denied),
        (403, r#"{"msg":"请求不合法\n"}"#, denied),
        (403, r#"{"msg":"fixture-uid"}"#, denied),
        (403, secret.as_str(), denied),
        (403, oversized.as_str(), denied),
    ] {
        let http = FixtureHttp::new(vec![status_response(status, body)]);
        let request = codebuddy_request(json!({
            "display_name":"CodeBuddy", "access_token":TOKEN,
            "uid":"fixture-uid", "domain":"www.codebuddy.cn"
        }));
        let result = CodeBuddyProvider.query(&request, &http, &super::CancellationToken::new());
        assert_eq!(result.as_ref().unwrap_err().diagnostic.message, expected);
        let service = finalized_service(result);
        assert_eq!(service["note"], format!("查询失败: {expected}"));
        assert_eq!(
            service["failureKind"],
            if status == 401 { "auth" } else { "permission" }
        );
        assert_eq!(http.requests().len(), 1);
    }
}

#[test]
fn codebuddy_failure_kinds_follow_existing_taxonomy_without_token_leaks() {
    let request = || {
        codebuddy_request(json!({
            "display_name": "CodeBuddy",
            "access_token": TOKEN,
            "uid": "u-1",
            "domain": "www.codebuddy.cn"
        }))
    };
    for (status, expected_kind) in [
        (401, "auth"),
        (403, "permission"),
        (429, "rateLimit"),
        (502, "server"),
    ] {
        let http = FixtureHttp::new(vec![status_response(status, "")]);
        let result = CodeBuddyProvider.query(&request(), &http, &super::CancellationToken::new());
        let service = finalized_service(result);
        assert_eq!(service["status"], "error", "{status}");
        assert_eq!(service["failureKind"], expected_kind, "{status}");
        assert!(!service.to_string().contains(TOKEN));
        assert_eq!(http.requests().len(), 1, "{status} 不应重试");
    }

    let network_http = FixtureHttp::new(vec![Err(ProviderError::new(
        "PROVIDER_TRANSPORT_ERROR",
        "request",
        "Provider 网络请求失败",
        true,
    ))]);
    let service = finalized_service(CodeBuddyProvider.query(
        &request(),
        &network_http,
        &super::CancellationToken::new(),
    ));
    assert_eq!(service["failureKind"], "network");
    assert!(!service.to_string().contains(TOKEN));

    let invalid_json_http = FixtureHttp::new(vec![response("{not-json")]);
    let service = finalized_service(CodeBuddyProvider.query(
        &request(),
        &invalid_json_http,
        &super::CancellationToken::new(),
    ));
    assert_eq!(service["failureKind"], "invalidResponse");

    let shape_http = FixtureHttp::new(vec![json_response(json!({"code": 0, "data": []}))]);
    let service = finalized_service(CodeBuddyProvider.query(
        &request(),
        &shape_http,
        &super::CancellationToken::new(),
    ));
    assert_eq!(service["failureKind"], "invalidResponse");

    let rejected_http = FixtureHttp::new(vec![json_response(json!({
        "code": 1001,
        "msg": "积分账户不存在"
    }))]);
    let error = CodeBuddyProvider
        .query(&request(), &rejected_http, &super::CancellationToken::new())
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_INVALID_PAYLOAD");
    assert!(error.diagnostic.message.contains("积分账户不存在"));
    assert!(!error.diagnostic.message.contains(TOKEN));
    let service = finalized_service(Err(error));
    assert_eq!(service["failureKind"], "invalidResponse");
    assert!(service["note"].as_str().unwrap().contains("积分账户不存在"));
    assert!(!service.to_string().contains(TOKEN));
}

#[test]
fn codebuddy_summary_parser_handles_amounts_dirty_packages_plan_and_errors() {
    let payload = json!({
        "code": 0,
        "data": {
            "SubscriptionPackageName": "  套餐 A  ",
            "Packages": [
                {
                    "PackageCode": "TCACA_code_008_cfWoLwvjU4",
                    "CycleTotalCapacity": "100.5",
                    "CycleRemainCapacity": 40,
                    "CycleUsedCapacity": "20"
                },
                {
                    "PackageCode": "TCACA_code_002_AkiJS3ZHF5",
                    "CycleTotalCapacity": 50,
                    "CycleRemainCapacity": "abc",
                    "CycleUsedCapacity": -5
                },
                {
                    "CycleTotalCapacity": "12.25",
                    "CycleRemainCapacity": "12.25",
                    "CycleUsedCapacity": 0
                },
                "dirty-package",
                null
            ]
        }
    });
    let summary = parse_codebuddy_summary(&payload).unwrap();
    assert_eq!(
        summary,
        CodeBuddySummary {
            total: 162.75,
            remaining: 52.25,
            used: 20.0,
            plan: Some("套餐 A".to_owned()),
            package_codes: vec![
                "TCACA_code_008_cfWoLwvjU4".to_owned(),
                "TCACA_code_002_AkiJS3ZHF5".to_owned(),
            ],
        }
    );

    let rejected =
        parse_codebuddy_summary(&json!({"code": 123, "msg": "额度服务拒绝"})).unwrap_err();
    assert_eq!(rejected.diagnostic.code, "PROVIDER_INVALID_PAYLOAD");
    assert_eq!(rejected.diagnostic.message, "额度服务拒绝");
    let fallback = parse_codebuddy_summary(&json!({"code": 123})).unwrap_err();
    assert!(fallback.diagnostic.message.contains("123"));
    for payload in [
        json!({"code": 0, "data": []}),
        json!({"code": 0}),
        json!({"code": "not-numeric", "data": {}}),
        json!([]),
    ] {
        assert_eq!(
            parse_codebuddy_summary(&payload)
                .unwrap_err()
                .diagnostic
                .code,
            "PROVIDER_INVALID_PAYLOAD"
        );
    }

    let zero = parse_codebuddy_summary(&json!({
        "code": 0,
        "data": {"Packages": [{"CycleTotalCapacity": "0", "CycleRemainCapacity": 0, "CycleUsedCapacity": 0}]}
    }))
    .unwrap();
    assert_eq!(zero.total, 0.0);
    assert!(build_codebuddy_result(&zero, None).is_none());

    let zero_http = FixtureHttp::new(vec![json_response(
        json!({"code": 0, "data": {"Packages": []}}),
    )]);
    let outcome = CodeBuddyProvider
        .query(
            &codebuddy_request(json!({
                "display_name": "CodeBuddy",
                "access_token": TOKEN,
                "uid": "u-1",
                "domain": "www.codebuddy.cn"
            })),
            &zero_http,
            &super::CancellationToken::new(),
        )
        .unwrap();
    assert!(outcome.is_none());
    assert_eq!(zero_http.requests().len(), 1, "total<=0 不得继续发明细请求");
    let service = finalized_service(Ok(outcome));
    assert_eq!(service["status"], "empty");
    assert!(service["note"].as_str().unwrap().contains("未取到额度数据"));
}

#[test]
fn codebuddy_packages_parser_dedupes_slices_fallbacks_and_expiries() {
    let now_ms = beijing_millis("2026-08-21 00:00:00");
    let first = json!({
        "code": 0,
        "data": {
            "Accounts": [
                {
                    "ResourceId": "r1",
                    "CapacityType": 0,
                    "CapacitySizePrecise": 10,
                    "CapacityRemainPrecise": 7,
                    "CycleCapacityRemainPrecise": 99,
                    "CycleCapacityRemain": 88,
                    "DeductionEndTime": "2030-01-01 00:00:00",
                    "CycleEndTime": "2029-12-01 00:00:00"
                },
                {
                    "ResourceId": "r2",
                    "CapacityType": 0,
                    "CapacitySizePrecise": 0,
                    "CycleCapacityRemainPrecise": 5,
                    "CycleCapacityRemain": "99",
                    "ExpiredTime": 1_900_000_000_000_i64,
                    "CycleEndTime": "2035-01-01 00:00:00"
                },
                {
                    "ResourceId": "r3",
                    "CapacityType": 0,
                    "CapacitySizePrecise": 0,
                    "CycleCapacityRemainPrecise": 0,
                    "CycleCapacityRemain": 3,
                    "DeductionEndTime": "2049-01-01 00:00:00"
                },
                {
                    "ResourceId": "slice",
                    "CapacityType": 4,
                    "SlicePeriodUsageDetails": [{"date": "2026-08-21"}],
                    "CycleCapacityRemain": 50,
                    "DeductionEndTime": "2026-09-01 00:00:00"
                },
                {
                    "ResourceId": "empty",
                    "CapacityType": 0,
                    "CapacitySizePrecise": 0,
                    "CycleCapacityRemainPrecise": 0,
                    "CycleCapacityRemain": 0
                },
            ]
        }
    });
    let second = json!({
        "code": 0,
        "data": {
            "Accounts": [
                {
                    "ResourceId": "r1",
                    "CapacitySizePrecise": 10,
                    "CapacityRemainPrecise": 100,
                    "DeductionEndTime": "2026-09-01 00:00:00"
                },
                {
                    "ResourceId": "r4",
                    "CapacitySizePrecise": 10,
                    "CapacityRemainPrecise": 2,
                    "DeductionEndTime": "1893456000000",
                    "CycleEndTime": "2049-01-01 00:00:00"
                },
                {
                    "ResourceId": "r5",
                    "CapacitySizePrecise": 10,
                    "CapacityRemainPrecise": 4,
                    "DeductionEndTime": "not-a-time"
                },
            ]
        }
    });
    let expiries = parse_codebuddy_packages(&[first, second], now_ms).unwrap();
    assert_eq!(expiries.len(), 5);
    assert_eq!(
        expiries,
        vec![
            CodeBuddyExpiry {
                credits: 7.0,
                expires_at: Some(beijing_millis("2029-12-01 00:00:00") / 1000),
            },
            CodeBuddyExpiry {
                credits: 2.0,
                expires_at: Some(1_893_456_000),
            },
            CodeBuddyExpiry {
                credits: 5.0,
                expires_at: Some(1_900_000_000),
            },
            CodeBuddyExpiry {
                credits: 3.0,
                expires_at: None,
            },
            CodeBuddyExpiry {
                credits: 4.0,
                expires_at: None,
            },
        ]
    );

    let summary = CodeBuddySummary {
        total: 10.0,
        remaining: 6.0,
        used: 4.0,
        plan: None,
        package_codes: Vec::new(),
    };
    let with_zero = [
        CodeBuddyExpiry {
            credits: 0.0,
            expires_at: Some(1_600_000_000),
        },
        CodeBuddyExpiry {
            credits: 1.0,
            expires_at: Some(1_893_456_003),
        },
        CodeBuddyExpiry {
            credits: 1.0,
            expires_at: Some(1_893_456_000),
        },
        CodeBuddyExpiry {
            credits: 1.0,
            expires_at: None,
        },
    ];
    let result = build_codebuddy_result(&summary, Some(&with_zero)).unwrap();
    assert_eq!(result["windows"][0]["usedPercent"], 40.0);
    assert_eq!(result["windows"][0]["resetsAt"], 1_893_456_000);
}

#[test]
fn codebuddy_detail_requests_follow_summary_package_groups() {
    let date = chrono::NaiveDate::from_ymd_opt(2026, 8, 21).unwrap();
    let summary = |codes: &[&str]| CodeBuddySummary {
        total: 1.0,
        remaining: 1.0,
        used: 0.0,
        plan: None,
        package_codes: codes.iter().map(|code| (*code).to_owned()).collect(),
    };
    assert!(codebuddy_package_detail_requests(&summary(&[]), date).is_empty());
    assert!(
        codebuddy_package_detail_requests(&summary(&["TCACA_code_999_unknown"]), date).is_empty()
    );
    let free =
        codebuddy_package_detail_requests(&summary(&[CODEBUDDY_FREE_PACKAGE_CODES[0]]), date);
    assert_eq!(free.len(), 1);
    assert_eq!(free[0].0, CODEBUDDY_FREE_PACKAGES_PATH);
    let paid =
        codebuddy_package_detail_requests(&summary(&[CODEBUDDY_PAID_PACKAGE_CODES[0]]), date);
    assert_eq!(paid.len(), 1);
    assert_eq!(paid[0].0, CODEBUDDY_PAID_PACKAGES_PATH);
    let both = codebuddy_package_detail_requests(
        &summary(&[
            CODEBUDDY_PAID_PACKAGE_CODES[0],
            CODEBUDDY_FREE_PACKAGE_CODES[0],
        ]),
        date,
    );
    assert_eq!(both.len(), 2);
    assert_eq!(both[0].0, CODEBUDDY_FREE_PACKAGES_PATH);
    assert_eq!(both[1].0, CODEBUDDY_PAID_PACKAGES_PATH);
}

#[test]
fn codebuddy_detail_failure_degrades_to_null_resets_at_without_failing_card() {
    let request = || {
        codebuddy_request(json!({
            "display_name": "CodeBuddy",
            "access_token": TOKEN,
            "uid": "u-1",
            "domain": "www.codebuddy.cn"
        }))
    };
    let summary = summary_response(
        "体验版",
        vec![summary_package(
            Some("TCACA_code_002_AkiJS3ZHF5"),
            json!(100),
            json!(70),
            json!(30),
        )],
    );

    for failure in [
        status_response(500, ""),
        response("not-json"),
        json_response(json!({"code": 9, "msg": "明细不可用"})),
    ] {
        let http = FixtureHttp::new(vec![json_response(summary.clone()), failure]);
        let result = CodeBuddyProvider
            .query(&request(), &http, &super::CancellationToken::new())
            .unwrap()
            .unwrap();
        assert_eq!(result["kind"], "windows");
        let window = &result["windows"][0];
        assert_eq!(window["windowKey"], "credits");
        assert!(window["resetsAt"].is_null());
        assert_eq!(window["amountDetail"]["currency"], "credits");
        assert_eq!(http.requests().len(), 2);
    }

    let cancelled_http = FixtureHttp::new(vec![
        json_response(summary),
        Err(ProviderError::new(
            "PROVIDER_CANCELLED",
            "request",
            "Provider 查询已取消",
            true,
        )),
    ]);
    let error = CodeBuddyProvider
        .query(
            &request(),
            &cancelled_http,
            &super::CancellationToken::new(),
        )
        .unwrap_err();
    assert_eq!(error.diagnostic.code, "PROVIDER_CANCELLED");
}

#[test]
fn codebuddy_provider_registers_catalog_and_service_mapping() {
    let entry = catalog_entry_for_app("codebuddy").expect("codebuddy catalog entry");
    assert_eq!(entry.provider, "codebuddy");
    assert_eq!(entry.prefix, "codebuddy_");
    assert_eq!(entry.display_prefix, "CodeBuddy");
    assert_eq!(entry.credential_field, "codebuddyQuotaAccounts");
    assert_eq!(provider_for_app("codebuddy").unwrap().app(), "codebuddy");
    assert_eq!(subscription_provider_id("codebuddy"), "codebuddy");

    let mut accounts = BTreeMap::new();
    accounts.insert(
        "codebuddy".to_owned(),
        vec![AccountDescriptor {
            account_id: "codebuddy-cli".to_owned(),
            display_name: Some("CodeBuddy".to_owned()),
        }],
    );
    let services = resolve_service_catalog(&CatalogInput {
        accounts,
        ..CatalogInput::default()
    })
    .unwrap();
    assert_eq!(
        services,
        vec![ServiceDescriptor {
            id: "codebuddy_codebuddy-cli".to_owned(),
            name: "CodeBuddy".to_owned(),
            app: "codebuddy".to_owned(),
            is_current: false,
        }]
    );
}
