use super::google_one::*;
use super::{
    CancellationToken, HttpClient, HttpRequest, HttpResponse, ProviderError, ProviderRequest,
    QuotaProvider,
};
use serde_json::{json, Value};
use std::{
    sync::Mutex,
    time::{Duration, Instant},
};

struct NoHttp;
impl HttpClient for NoHttp {
    fn loopback_proxy_port(&self) -> Option<u16> {
        Some(1080)
    }
    fn send(&self, _: HttpRequest, _: &CancellationToken) -> Result<HttpResponse, ProviderError> {
        panic!("no HTTP")
    }
}

struct Script(Mutex<std::collections::VecDeque<(&'static str, &'static str)>>);
impl AgyCliRunner for Script {
    fn run(
        &self,
        args: &[&str],
        _: Instant,
        _: &CancellationToken,
        port: Option<u16>,
    ) -> Result<String, ProviderError> {
        assert_eq!(port, Some(1080));
        let (expected, out) = self
            .0
            .lock()
            .unwrap()
            .pop_front()
            .expect("unexpected CLI invocation");
        assert_eq!(args.join(" "), expected);
        if out.starts_with("error") {
            return Err(command_error(out));
        }
        Ok(out.into())
    }
}
fn run(active: bool, lines: Vec<(&'static str, &'static str)>) -> Result<Value, ProviderError> {
    let request = ProviderRequest {
        account_id: Some(google_one_account_key("user@example.org")),
        captured_at: "2026-12-27T00:00:00Z".into(),
        timeout: Duration::from_secs(10),
        max_response_body_bytes: 1024 * 1024,
        credential: Some(json!({"is_active":active,"display_name":"User"})),
    };
    let provider = GoogleOneProvider {
        cli: Box::new(Script(Mutex::new(lines.into()))),
    };
    provider
        .query(&request, &NoHttp, &CancellationToken::default())
        .map(Option::unwrap)
}

const HELP: (&str, &str) = ("login --help", "Usage: agy login\n  --status   show login");
const STATUS: (&str, &str) = (
    "login --status",
    "Signed in as User@example.org (Google OAuth).",
);
const CHANGED: (&str, &str) = (
    "login --status",
    "Signed in as second@example.org (Google OAuth).",
);
const USAGE_HELP: (&str, &str) = ("usage --help", "Flags: --json");
const USAGE: (&str, &str) = (
    "usage --json",
    r#"{"status":"SUCCESS","usage":{},"command":{"data":{"groups":[{"buckets":[{"id":"gemini-5h","remaining_fraction":0.25},{"id":"gemini-weekly","remaining_fraction":1},{"id":"gemini-argon-wtu-weekly","remaining_fraction":0.2}]},{"buckets":[{"id":"3p-weekly","reset_time":"2030-01-01T00:00:00Z"},{"id":"3p-5h","remaining_fraction":0}]}]}}}"#,
);

#[test]
fn active_cli_only_maps_both_pools_without_token_updates() {
    let out = run(true, vec![HELP, STATUS, USAGE_HELP, USAGE, STATUS]).unwrap();
    assert_eq!(out["windows"].as_array().unwrap().len(), 4);
    assert_eq!(out["windows"][0]["windowKey"], "gemini_5h");
    assert_eq!(out["windows"][0]["usedPercent"], 75.0);
    assert_eq!(out["windows"][1]["usedPercent"], 0.0);
    assert_eq!(out["windows"][2]["usedPercent"], 100.0);
    assert_eq!(out["windows"][3]["windowKey"], "third_party_weekly");
    assert_eq!(out["windows"][3]["usedPercent"], 100.0);
    assert!(out.get("credential_update").is_none());
}
#[test]
fn stale_or_ambiguous_identity_cannot_mirror_quota() {
    assert!(run(false, vec![]).is_err());
    assert!(run(true, vec![HELP, CHANGED]).is_err());
    assert!(run(true, vec![HELP, STATUS, USAGE_HELP, USAGE, CHANGED]).is_err());
    assert!(run(true, vec![HELP, ("login --status", "Signed in")]).is_err());
    assert!(run(
        true,
        vec![
            HELP,
            (
                "login --status",
                "Signed in as user@example.org\nSigned in as user@example.org"
            )
        ]
    )
    .is_err());
}
#[test]
fn unsupported_cli_and_invalid_formats_stop() {
    assert!(run(true, vec![("login --help", "Usage of agy:")]).is_err());
    assert!(run(true, vec![HELP, STATUS, ("usage --help", "Usage of agy:")]).is_err());
    assert!(run(
        true,
        vec![HELP, STATUS, USAGE_HELP, ("usage --json", "invalid")]
    )
    .is_err());
    for v in [
        json!({}),
        json!({"command":{"data":{"groups":[]}}}),
        json!({"status":"ERROR","command":{"data":{"groups":[{"buckets":[{"id":"3p-5h","remaining_fraction":0.5}]}]}}}),
    ] {
        assert!(parse_google_one_quota_summary(&v).is_err());
    }
}
#[test]
fn cli_errors_stop_immediately_without_leaking_output() {
    for (output, kind) in [
        ("error 403 sensitive", "permission"),
        ("error 429 sensitive", "rateLimit"),
    ] {
        let error = run(
            true,
            vec![HELP, STATUS, USAGE_HELP, ("usage --json", output)],
        )
        .unwrap_err();
        assert!(!error.diagnostic.message.contains("sensitive"));
        assert_eq!(super::failure_kind_for_code(&error.diagnostic.code), kind);
    }
}

#[test]
fn proxy_env_respects_egress_port_and_passthrough_fallback() {
    let with_port = resolved_proxy_env(Some(7897), |_| Some("socks5://127.0.0.1:9999".into()));
    assert_eq!(
        with_port,
        vec![
            ("HTTP_PROXY".into(), "http://127.0.0.1:7897".into()),
            ("HTTPS_PROXY".into(), "http://127.0.0.1:7897".into()),
            ("http_proxy".into(), "http://127.0.0.1:7897".into()),
            ("https_proxy".into(), "http://127.0.0.1:7897".into()),
        ]
    );

    let passthrough = resolved_proxy_env(None, |key| match key {
        "HTTPS_PROXY" => Some(" http://127.0.0.1:7890 ".into()),
        "all_proxy" => Some("socks5://127.0.0.1:7891".into()),
        "HTTP_PROXY" => Some("   ".into()),
        _ => None,
    });
    assert_eq!(
        passthrough,
        vec![
            ("HTTPS_PROXY".into(), "http://127.0.0.1:7890".into()),
            ("all_proxy".into(), "socks5://127.0.0.1:7891".into()),
        ]
    );
}
