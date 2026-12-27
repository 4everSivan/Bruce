use crate::{
    classify_google_one_403, google_one_account_key, parse_agy_keychain_secret,
    parse_load_code_assist, AgyCliRunner, CancellationToken, GoogleOne403Kind, GoogleOneProvider,
    GoogleOneRefreshedToken, HttpClient, HttpRequest, HttpResponse, ProviderError, ProviderRequest,
    QuotaProvider, GOOGLE_ONE_ACCOUNT_TRACK_CONSUMER, GOOGLE_ONE_ACCOUNT_TRACK_HEADER,
    GOOGLE_ONE_LOAD_CODE_ASSIST_URLS, GOOGLE_ONE_QUOTA_SUMMARY_URLS,
};
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::sync::Mutex;
use std::time::Duration;

const GO_KEYRING_B64_PREFIX: &str = "go-keyring-base64:";

struct QueueHttp {
    responses: Mutex<VecDeque<Result<HttpResponse, ProviderError>>>,
    recorded: Mutex<Vec<HttpRequest>>,
}

impl QueueHttp {
    fn new(responses: Vec<Result<HttpResponse, ProviderError>>) -> Self {
        Self {
            responses: Mutex::new(responses.into()),
            recorded: Mutex::new(Vec::new()),
        }
    }

    fn recorded_requests(&self) -> Vec<HttpRequest> {
        self.recorded.lock().unwrap().clone()
    }
}

impl HttpClient for QueueHttp {
    fn send(
        &self,
        request: HttpRequest,
        _cancellation: &CancellationToken,
    ) -> Result<HttpResponse, ProviderError> {
        self.recorded.lock().unwrap().push(request);
        self.responses
            .lock()
            .unwrap()
            .pop_front()
            .expect("unexpected extra HTTP call")
    }
}

struct MockAgyCli {
    help: Result<String, ProviderError>,
    usage: Result<String, ProviderError>,
    refreshed: Option<GoogleOneRefreshedToken>,
    usage_calls: Mutex<usize>,
}

impl AgyCliRunner for MockAgyCli {
    fn login_help(&self, _timeout: Duration) -> Result<String, ProviderError> {
        self.help.clone()
    }

    fn print_usage_json(&self, _timeout: Duration) -> Result<String, ProviderError> {
        *self.usage_calls.lock().unwrap() += 1;
        self.usage.clone()
    }

    fn read_refreshed_active_token(
        &self,
        _expected_email: Option<&str>,
    ) -> Option<GoogleOneRefreshedToken> {
        self.refreshed.clone()
    }
}

fn base_request(credential: Value) -> ProviderRequest {
    ProviderRequest {
        account_id: Some(google_one_account_key("sivan@gmail.com")),
        captured_at: "2026-12-26T10:00:00Z".to_owned(),
        timeout: Duration::from_secs(10),
        max_response_body_bytes: 1024 * 1024,
        credential: Some(credential),
    }
}

#[test]
fn direct_fast_path_sends_consumer_header_normalizes_tier_and_parses_two_pools_with_proto3_zero() {
    let http = QueueHttp::new(vec![
        Ok(HttpResponse {
            status: 200,
            body: serde_json::to_vec(&json!({
                "cloudaicompanionProject": "proj-antigravity-123",
                "paidTier": { "id": "g1-ultra-tier", "name": "Google AI Ultra" },
                "isWorkspaceUser": false
            }))
            .unwrap(),
        }),
        Ok(HttpResponse {
            status: 200,
            body: serde_json::to_vec(&json!({
                "buckets": [
                    {
                        "bucketId": "gemini_5h",
                        "modelGroup": "Gemini Models",
                        "window": "5h",
                        "remainingFraction": 0.15,
                        "resetTime": "2026-12-26T12:34:00Z"
                    },
                    {
                        "bucketId": "gemini_weekly",
                        "modelGroup": "Gemini Models",
                        "window": "weekly",
                        "resetTime": "2026-12-27T09:56:00Z"
                    },
                    {
                        "bucketId": "third_party_5h",
                        "modelGroup": "Claude and GPT models",
                        "window": "5h",
                        "remainingFraction": 1.0,
                        "resetTime": "2026-12-26T15:00:00Z"
                    },
                    {
                        "bucketId": "third_party_weekly",
                        "modelGroup": "Claude and GPT models",
                        "window": "weekly",
                        "remainingFraction": 0.72,
                        "resetTime": "2026-12-31T00:00:00Z"
                    },
                    {
                        "bucketId": "argon_weekly",
                        "modelGroup": "Argon Experimental",
                        "window": "weekly",
                        "remainingFraction": 0.5,
                        "resetTime": "2026-12-31T00:00:00Z"
                    }
                ]
            }))
            .unwrap(),
        }),
    ]);
    let req = base_request(json!({
        "display_name": "Google One AI · sivan",
        "email": "sivan@gmail.com",
        "access_token": "ya29.fixture-valid",
        "expiry_timestamp": 1_900_000_000,
        "is_active": true
    }));

    let provider = GoogleOneProvider::default();
    let value = provider
        .query(&req, &http, &CancellationToken::new())
        .unwrap()
        .unwrap();
    assert_eq!(value["kind"], "windows");
    assert_eq!(value["plan"], "ULTRA");

    let windows = value["windows"].as_array().unwrap();
    assert_eq!(
        windows.len(),
        4,
        "严禁虚构 Argon 第 3 池，只能有 2 池 × 2 窗"
    );
    assert_eq!(windows[0]["windowKey"], "gemini_5h");
    assert_eq!(windows[0]["pool"], "gemini");
    assert!((windows[0]["usedPercent"].as_f64().unwrap() - 85.0).abs() < 0.01);
    assert_eq!(windows[1]["windowKey"], "gemini_weekly");
    assert_eq!(windows[1]["pool"], "gemini");
    assert_eq!(windows[1]["usedPercent"].as_f64().unwrap(), 100.0);
    assert_eq!(windows[2]["windowKey"], "third_party_5h");
    assert_eq!(windows[2]["pool"], "third_party");
    assert_eq!(windows[2]["usedPercent"].as_f64().unwrap(), 0.0);
    assert_eq!(windows[3]["windowKey"], "third_party_weekly");
    assert_eq!(windows[3]["pool"], "third_party");
    assert!((windows[3]["usedPercent"].as_f64().unwrap() - 28.0).abs() < 0.01);

    let recorded = http.recorded_requests();
    assert_eq!(recorded.len(), 2);
    assert_eq!(recorded[0].url, GOOGLE_ONE_LOAD_CODE_ASSIST_URLS[0]);
    assert_eq!(
        recorded[0]
            .headers
            .get(GOOGLE_ONE_ACCOUNT_TRACK_HEADER)
            .map(String::as_str),
        Some(GOOGLE_ONE_ACCOUNT_TRACK_CONSUMER)
    );
    assert_eq!(recorded[1].url, GOOGLE_ONE_QUOTA_SUMMARY_URLS[0]);
    let quota_body: Value = serde_json::from_slice(recorded[1].body.as_ref().unwrap()).unwrap();
    assert_eq!(quota_body["project"], "proj-antigravity-123");
}

#[test]
fn quota_summary_falls_back_daily_to_sandbox_and_never_prod() {
    let http = QueueHttp::new(vec![
        Ok(HttpResponse {
            status: 200,
            body: serde_json::to_vec(&json!({
                "cloudaicompanionProject": "proj-1",
                "currentTier": { "id": "g1-pro-tier" }
            }))
            .unwrap(),
        }),
        Ok(HttpResponse {
            status: 503,
            body: b"unavailable".to_vec(),
        }),
        Ok(HttpResponse {
            status: 503,
            body: b"unavailable".to_vec(),
        }),
    ]);
    let req = base_request(json!({
        "display_name": "Google One AI · test",
        "access_token": "ya29.fixture-valid",
        "expiry_timestamp": 1_900_000_000
    }));

    let err = GoogleOneProvider::default()
        .query(&req, &http, &CancellationToken::new())
        .unwrap_err();
    assert_eq!(err.diagnostic.code, "PROVIDER_SERVER_ERROR");
    let urls: Vec<String> = http
        .recorded_requests()
        .into_iter()
        .map(|r| r.url)
        .collect();
    assert_eq!(
        urls,
        vec![
            GOOGLE_ONE_LOAD_CODE_ASSIST_URLS[0],
            GOOGLE_ONE_QUOTA_SUMMARY_URLS[0],
            GOOGLE_ONE_QUOTA_SUMMARY_URLS[1],
        ]
    );
    assert!(
        !urls.iter().any(|u| u.starts_with(
            "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary"
        )),
        "retrieveUserQuotaSummary 绝不可回退 Prod"
    );
}

#[test]
fn load_code_assist_normalizes_all_five_tiers_and_workspace() {
    assert_eq!(parse_load_code_assist(&json!({})).tier, "FREE");
    assert_eq!(
        parse_load_code_assist(&json!({ "currentTier": { "id": "g1-plus-tier" } })).tier,
        "PLUS"
    );
    assert_eq!(
        parse_load_code_assist(&json!({ "currentTier": { "id": "standard-tier" } })).tier,
        "PRO"
    );
    assert_eq!(
        parse_load_code_assist(&json!({ "paidTier": { "id": "helium" } })).tier,
        "ULTRA"
    );
    let ws = parse_load_code_assist(&json!({
        "paidTier": { "id": "g1-pro-tier" },
        "isWorkspaceUser": true
    }));
    assert_eq!(ws.tier, "ENTERPRISE");
    assert!(ws.is_workspace_user);
    let ws_prefix = parse_load_code_assist(&json!({
        "currentTier": { "id": "ws-enterprise-tier" }
    }));
    assert_eq!(ws_prefix.tier, "ENTERPRISE");
    assert!(ws_prefix.is_workspace_user);
}

#[test]
fn active_slot_401_falls_back_to_agy_and_emits_credential_update() {
    let http = QueueHttp::new(vec![Ok(HttpResponse {
        status: 401,
        body: b"{}".to_vec(),
    })]);
    let cli = MockAgyCli {
        help: Ok("Usage: agy login [--no-browser]".to_owned()),
        usage: Ok(json!({
            "tier": "PRO",
            "pools": [
                {
                    "id": "gemini",
                    "windows": [
                        { "window": "5h", "remainingFraction": 0.6, "resetTime": "2026-12-26T14:00:00Z" },
                        { "window": "weekly", "remainingFraction": 0.9, "resetTime": "2026-12-30T00:00:00Z" }
                    ]
                },
                {
                    "id": "third_party",
                    "windows": [
                        { "window": "5h", "resetTime": "2026-12-26T14:00:00Z" }
                    ]
                }
            ]
        })
        .to_string()),
        refreshed: Some(GoogleOneRefreshedToken {
            access_token: "ya29.fresh-after-agy".to_owned(),
            refresh_token: None,
            expiry_secs: Some(1_900_003_600),
            email: Some("sivan@gmail.com".to_owned()),
        }),
        usage_calls: Mutex::new(0),
    };
    let provider = GoogleOneProvider::with_cli_runner(Box::new(cli));
    let req = base_request(json!({
        "display_name": "Google One AI · sivan",
        "email": "sivan@gmail.com",
        "access_token": "ya29.stale",
        "expiry_timestamp": 1_900_000_000,
        "is_active": true
    }));

    let res = provider
        .query(&req, &http, &CancellationToken::new())
        .unwrap()
        .unwrap();
    assert_eq!(res["plan"], "PRO");
    assert_eq!(res["windows"].as_array().unwrap().len(), 3);
    assert_eq!(res["windows"][2]["usedPercent"], 100.0);
    assert_eq!(
        res["credential_update"]["access_token"],
        "ya29.fresh-after-agy"
    );
    assert_eq!(res["credential_update"]["expiry"], "1900003600");
}

#[test]
fn inactive_slot_expired_never_invokes_agy_or_switches_keychain() {
    let http = QueueHttp::new(vec![]);
    let cli = MockAgyCli {
        help: Ok("--no-browser".to_owned()),
        usage: Ok("{}".to_owned()),
        refreshed: None,
        usage_calls: Mutex::new(0),
    };
    let provider = GoogleOneProvider::with_cli_runner(Box::new(cli));
    let req = base_request(json!({
        "display_name": "Google One AI · work",
        "email": "work@company.com",
        "access_token": "ya29.expired",
        "expiry_timestamp": 1000,
        "is_active": false
    }));

    let err = provider
        .query(&req, &http, &CancellationToken::new())
        .unwrap_err();
    assert_eq!(err.diagnostic.code, "PROVIDER_AUTH_REJECTED");
    assert!(http.recorded_requests().is_empty());
}

#[test]
fn outdated_agy_without_no_browser_flag_is_blocked() {
    let http = QueueHttp::new(vec![]);
    let cli = MockAgyCli {
        help: Ok("Usage: agy login [--headless]".to_owned()),
        usage: Ok("{}".to_owned()),
        refreshed: None,
        usage_calls: Mutex::new(0),
    };
    let provider = GoogleOneProvider::with_cli_runner(Box::new(cli));
    let req = base_request(json!({
        "display_name": "Google One AI · sivan",
        "email": "sivan@gmail.com",
        "access_token": "ya29.expired",
        "expiry_timestamp": 1000,
        "is_active": true
    }));

    let err = provider
        .query(&req, &http, &CancellationToken::new())
        .unwrap_err();
    assert_eq!(err.diagnostic.code, "PROVIDER_OUTDATED_CLI");
}

#[test]
fn classifies_403_variants_accurately() {
    let (k1, e1) = classify_google_one_403(
        br#"{"error":{"status":"PERMISSION_DENIED","message":"Service is not available in your country"}}"#,
    );
    assert_eq!(k1, GoogleOne403Kind::RegionUnsupported);
    assert_eq!(e1.diagnostic.code, "PROVIDER_REGION_UNSUPPORTED");
    assert!(e1.diagnostic.retryable);

    let (k2, e2) = classify_google_one_403(
        br#"{"error":{"status":"PERMISSION_DENIED","message":"Account suspended for terms of service abuse"}}"#,
    );
    assert_eq!(k2, GoogleOne403Kind::TosBanned);
    assert_eq!(e2.diagnostic.code, "PROVIDER_PERMISSION_DENIED");
    assert!(!e2.diagnostic.retryable);

    let (k3, e3) =
        classify_google_one_403(br#"{"error":{"details":[{"reason":"VALIDATION_REQUIRED"}]}}"#);
    assert_eq!(k3, GoogleOne403Kind::ValidationRequired);
    assert_eq!(e3.diagnostic.code, "PROVIDER_AUTH_REJECTED");

    let (k4, e4) = classify_google_one_403(
        br#"{"error":{"status":"PERMISSION_DENIED","message":"User is not_eligible"}}"#,
    );
    assert_eq!(k4, GoogleOne403Kind::NotEligible);
    assert_eq!(e4.diagnostic.code, "PROVIDER_PERMISSION_DENIED");
}

#[test]
fn decodes_go_keyring_base64_unified_slot_secret() {
    let payload = br#"{"access_token":"ya29.u1","refresh_token":"1//rt1","email":"sivan@gmail.com","expiry_timestamp":1800000000,"unified":true}"#;
    let b64 = encode_base64_for_test(payload);
    let decoded = parse_agy_keychain_secret(&format!("{GO_KEYRING_B64_PREFIX}{b64}")).unwrap();
    assert_eq!(decoded.access_token, "ya29.u1");
    assert_eq!(decoded.refresh_token.as_deref(), Some("1//rt1"));
    assert_eq!(decoded.email.as_deref(), Some("sivan@gmail.com"));
    assert_eq!(decoded.expiry_secs, Some(1_800_000_000));
}

#[test]
fn source_contains_zero_hardcoded_google_oauth_secrets() {
    let src = include_str!("google_one.rs");
    assert!(
        !src.contains(concat!("GOC", "SPX-")),
        "源码严禁硬编码 Google client_secret"
    );
    assert!(
        !src.contains(concat!("apps.google", "usercontent.com")),
        "源码严禁硬编码 Google OAuth client_id"
    );
}

fn encode_base64_for_test(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    let mut idx = 0;
    while idx < input.len() {
        let b0 = input[idx];
        let b1 = *input.get(idx + 1).unwrap_or(&0);
        let b2 = *input.get(idx + 2).unwrap_or(&0);
        let n = (u32::from(b0) << 16) | (u32::from(b1) << 8) | u32::from(b2);
        out.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
        out.push(if idx + 1 < input.len() {
            TABLE[((n >> 6) & 0x3f) as usize] as char
        } else {
            '='
        });
        out.push(if idx + 2 < input.len() {
            TABLE[(n & 0x3f) as usize] as char
        } else {
            '='
        });
        idx += 3;
    }
    out
}
