//! 额度通道: 出口校验、账号编排、retryOnly 与凭据轮换输出。

use crate::collect_agent_usage_with_dependencies;
use collector_domain::BridgeRequest;
use collector_provider::{codex_service_id, HttpClient, HttpRequest, HttpResponse, ProviderError};
use collector_runtime::CancellationToken;
use serde_json::json;
use std::sync::atomic::{AtomicUsize, Ordering};

use crate::tests_support::*;

struct EgressFixtureHttp {
    loc: &'static str,
    direct: AtomicUsize,
    proxy: AtomicUsize,
    probes: AtomicUsize,
}

impl HttpClient for EgressFixtureHttp {
    fn send(&self, _: HttpRequest, _: &CancellationToken) -> Result<HttpResponse, ProviderError> {
        self.direct.fetch_add(1, Ordering::SeqCst);
        Ok(HttpResponse {
            status: 200,
            body: b"{}".to_vec(),
        })
    }

    fn send_via_loopback_proxy(
        &self,
        port: u16,
        request: HttpRequest,
        _: &CancellationToken,
    ) -> Result<HttpResponse, ProviderError> {
        assert_eq!(port, 12345);
        if request.url.contains("cdn-cgi/trace") {
            self.probes.fetch_add(1, Ordering::SeqCst);
            if self.loc == "FAIL" {
                return Err(ProviderError::new(
                    "TEST_TIMEOUT",
                    "request",
                    "timeout",
                    true,
                ));
            }
            return Ok(HttpResponse {
                status: 200,
                body: format!("ip=192.0.2.1\nloc={}\n", self.loc).into_bytes(),
            });
        }
        self.proxy.fetch_add(1, Ordering::SeqCst);
        Ok(HttpResponse {
            status: 200,
            body: br#"{"is_available":true,"balance_infos":[]}"#.to_vec(),
        })
    }
}

#[test]
fn protected_quota_uses_proxy_and_blocks_mismatched_trace() {
    for (loc, expected_queries, expected_probes) in
        [("CN", 0, 1), ("US", 0, 1), ("FAIL", 0, 2), ("JP", 1, 1)]
    {
        let mut request = request(&["externalQuotas"]);
        request.context.insert(
            "egressRules".into(),
            json!({"deepseek":{"country":"JP","port":12345}}),
        );
        request.credentials.insert(
            "deepseekQuotaAccounts".into(),
            json!({
                "account": {"display_name":"fixture", "api_key":"fixture"}
            }),
        );
        let http = EgressFixtureHttp {
            loc,
            direct: AtomicUsize::new(0),
            proxy: AtomicUsize::new(0),
            probes: AtomicUsize::new(0),
        };
        let window = super::CollectionWindow::from_context(&request.context).unwrap();
        let context =
            super::RunContext::new(&request, window, &http, super::RuntimeLimits::default())
                .unwrap();
        let result = super::collect_quota_usage(&context);
        assert_eq!(http.direct.load(Ordering::SeqCst), 0);
        assert_eq!(http.probes.load(Ordering::SeqCst), expected_probes);
        assert_eq!(http.proxy.load(Ordering::SeqCst), expected_queries);
        let state = &result.services[0]["egress"];
        assert_eq!(
            state["status"],
            if expected_queries == 0 {
                "blocked"
            } else {
                "allowed"
            }
        );
        if expected_queries == 0 {
            assert_eq!(result.services[0]["failureKind"], "network");
            let code = match loc {
                "CN" => "EGRESS_CN_DIRECT",
                "US" => "EGRESS_COUNTRY_MISMATCH",
                _ => "EGRESS_PROBE_TIMEOUT",
            };
            assert!(result.diagnostics.iter().any(|item| item.code == code));
            assert!(result.credential_challenges.is_empty());
        }
        assert!(!result.services[0].to_string().contains("192.0.2.1"));
    }
}

#[test]
fn unmanaged_quota_stays_on_original_transport() {
    let mut request = request(&["externalQuotas"]);
    request.context.insert("egressRules".into(), json!({}));
    request.credentials.insert(
        "deepseekQuotaAccounts".into(),
        json!({
            "account": {"display_name":"fixture", "api_key":"fixture"}
        }),
    );
    let http = EgressFixtureHttp {
        loc: "CN",
        direct: AtomicUsize::new(0),
        proxy: AtomicUsize::new(0),
        probes: AtomicUsize::new(0),
    };
    let window = super::CollectionWindow::from_context(&request.context).unwrap();
    let context =
        super::RunContext::new(&request, window, &http, super::RuntimeLimits::default()).unwrap();
    let result = super::collect_quota_usage(&context);
    assert_eq!(http.direct.load(Ordering::SeqCst), 1);
    assert_eq!(http.probes.load(Ordering::SeqCst), 0);
    assert_eq!(http.proxy.load(Ordering::SeqCst), 0);
    assert!(result.services[0].get("egress").is_none());
}

struct StatusFixtureHttp {
    calls: AtomicUsize,
    status: u16,
}

impl HttpClient for StatusFixtureHttp {
    fn send(
        &self,
        _request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, ProviderError> {
        cancellation.check().map_err(ProviderError::from_runtime)?;
        self.calls.fetch_add(1, Ordering::AcqRel);
        Ok(HttpResponse {
            status: self.status,
            body: br#"{"error":"fixture"}"#.to_vec(),
        })
    }
}

#[test]
fn application_executes_injected_quota_account_through_registry() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {
            "externalRequestSeconds": 10,
            "moduleSeconds": 90
        },
        "context": {
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["externalQuotas"]
        },
        "credentials": {
            "kimiQuotaAccounts": {
                "acct-a": {"display_name": "Kimi A", "api_key": "fixture-key"}
            }
        }
    }))
    .unwrap();
    let http = FixtureHttp {
        calls: AtomicUsize::new(0),
        body: br#"{"limits":[{"detail":{"limit":100,"remaining":25,"resetTime":"2026-08-21T09:00:00Z"}}]}"#.to_vec(),
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    let services = output.artifact["services"].as_array().unwrap();
    assert_eq!(services.len(), 1);
    assert_eq!(services[0]["id"], "kimi_coding_acct-a");
    assert_eq!(services[0]["status"], "ok");
    assert_eq!(services[0]["windows"][0]["usedPercent"], 75.0);
    assert_eq!(output.metrics.http_request_count, 1);
    assert_eq!(http.calls.load(Ordering::Acquire), 1);
}

#[test]
fn application_executes_ordered_codex_accounts_with_stable_services() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {
            "externalRequestSeconds": 10,
            "moduleSeconds": 90
        },
        "context": {
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["externalQuotas"],
            "codexQuotaAccountOrder": ["acc-z", "acc-a"]
        },
        "credentials": {
            "codexQuotaAccounts": {
                "acc-a": {
                    "display_name": "Codex · A",
                    "access_token": "fixture-a"
                },
                "acc-z": {
                    "display_name": "Codex · Z",
                    "access_token": "fixture-z"
                }
            }
        }
    }))
    .unwrap();
    let http = FixtureHttp {
        calls: AtomicUsize::new(0),
        body: br#"{"plan_type":"fixture","rate_limit":{"primary_window":{"limit_window_seconds":18000,"used_percent":42,"reset_at":"2026-08-21T13:00:00Z"}}}"#.to_vec(),
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    let services = output.artifact["services"].as_array().unwrap();
    assert_eq!(services.len(), 2);
    assert_eq!(services[0]["id"], codex_service_id("acc-z"));
    assert_eq!(services[1]["id"], codex_service_id("acc-a"));
    assert_eq!(services[0]["name"], "Codex · Z");
    assert_eq!(services[0]["status"], "ok");
    assert_eq!(services[0]["windows"][0]["usedPercent"], 42.0);
    assert!(output.credential_challenges.is_empty());
    assert_eq!(output.metrics.http_request_count, 2);
    assert_eq!(http.calls.load(Ordering::Acquire), 2);
}

#[test]
fn application_emits_codex_challenge_without_credentials_in_output() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {
            "externalRequestSeconds": 10,
            "moduleSeconds": 90
        },
        "context": {
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["externalQuotas"],
            "codexQuotaAccountOrder": ["acc-1"]
        },
        "credentials": {
            "codexQuotaAccounts": {
                "acc-1": {
                    "display_name": "Codex · user",
                    "access_token": "fixture-secret-token"
                }
            }
        }
    }))
    .unwrap();
    let http = StatusFixtureHttp {
        calls: AtomicUsize::new(0),
        status: 401,
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    let service = &output.artifact["services"][0];
    assert_eq!(service["id"], codex_service_id("acc-1"));
    assert_eq!(service["status"], "error");
    assert_eq!(service["freshness"], "unavailable");
    assert_eq!(service["failureKind"], "auth");
    assert_eq!(
        output.credential_challenges,
        vec![json!({
            "provider": "codex",
            "accountId": "acc-1",
            "reason": "accessRejected"
        })]
    );
    let serialized = serde_json::to_string(&output.artifact).unwrap();
    assert!(!serialized.contains("fixture-secret-token"));
    assert_eq!(http.calls.load(Ordering::Acquire), 1);
}

#[test]
fn quota_retry_only_skips_local_agents_and_returns_only_quota_services() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {
            "externalRequestSeconds": 10,
            "moduleSeconds": 90
        },
        "context": {
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["externalQuotas"],
            "quotaRetryOnly": true,
            "codexQuotaAccountOrder": ["acc-1"]
        },
        "credentials": {
            "codexQuotaAccounts": {
                "acc-1": {
                    "display_name": "Codex · user",
                    "access_token": "fixture-token"
                }
            }
        }
    }))
    .unwrap();
    let http = FixtureHttp {
        calls: AtomicUsize::new(0),
        body: br#"{"plan_type":"fixture","rate_limit":{"primary_window":{"limit_window_seconds":18000,"used_percent":42}}}"#.to_vec(),
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    assert!(output.artifact["agents"].as_array().unwrap().is_empty());
    assert_eq!(output.artifact["services"].as_array().unwrap().len(), 1);
    assert_eq!(output.artifact["services"][0]["app"], "codex");
    assert_eq!(http.calls.load(Ordering::Acquire), 1);
}

/// C138 / TD-005: quotaRetryOnly 是通用契约 —— 非 codex provider 也能只重试额度,
/// 不再经 codex 专属计划构建入口。
#[test]
fn quota_retry_only_is_provider_agnostic() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {
            "externalRequestSeconds": 10,
            "moduleSeconds": 90
        },
        "context": {
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["externalQuotas"],
            "quotaRetryOnly": true
        },
        "credentials": {
            "kimiQuotaAccounts": {
                "acct-a": {
                    "display_name": "Kimi fixture",
                    "api_key": "fixture-key"
                }
            }
        }
    }))
    .unwrap();
    let http = FixtureHttp {
        calls: AtomicUsize::new(0),
        body: br#"{"limits":[{"detail":{"limit":100,"remaining":60}}]}"#.to_vec(),
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    assert!(output.artifact["agents"].as_array().unwrap().is_empty());
    assert_eq!(output.artifact["services"].as_array().unwrap().len(), 1);
    assert_eq!(output.artifact["services"][0]["app"], "kimi");
    assert_eq!(http.calls.load(Ordering::Acquire), 1);
}

#[test]
fn application_queries_stepfun_with_official_api_key_and_usage_endpoint() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {
            "externalRequestSeconds": 10,
            "moduleSeconds": 90
        },
        "context": {
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["externalQuotas"]
        },
        "credentials": {
            "stepfunQuotaAccounts": {
                "step-1": {
                    "display_name": "StepFun · 账号 1",
                    "api_key": "sk-stepfun-fixture"
                }
            }
        }
    }))
    .unwrap();

    struct StepFunMockHttp {
        calls: AtomicUsize,
        requests: std::sync::Mutex<Vec<HttpRequest>>,
    }
    impl HttpClient for StepFunMockHttp {
        fn send(
            &self,
            req: HttpRequest,
            _cancellation: &collector_runtime::CancellationToken,
        ) -> Result<HttpResponse, ProviderError> {
            self.calls.fetch_add(1, Ordering::SeqCst);
            self.requests.lock().unwrap().push(req);
            Ok(HttpResponse {
                status: 200,
                body: serde_json::to_vec(&json!({
                    "schema_version": 1,
                    "plan": {"state": "known", "family": "token", "name": "Token-Plus-月付-官方原价"},
                    "quota": {
                        "state": "known",
                        "allowed": true,
                        "reason": null,
                        "windows": [],
                        "credit_buckets": [{
                            "type": "subscription",
                            "total": "1600000000",
                            "remaining": "983000000",
                            "used_percent": 38.5625,
                            "resets_at_ms": null,
                            "expires_at_ms": 1769875200000_i64
                        }]
                    }
                }))
                .unwrap(),
            })
        }
    }

    let http = StepFunMockHttp {
        calls: AtomicUsize::new(0),
        requests: std::sync::Mutex::new(Vec::new()),
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    assert!(
        output.credential_updates.is_empty(),
        "API Key 不产生轮换更新"
    );
    let service = &output.artifact["services"][0];
    assert_eq!(service["app"], "stepfun");
    assert_eq!(service["status"], "ok");
    assert_eq!(service["plan"], "Token-Plus-月付-官方原价");
    assert!(service.get("credential_update").is_none());
    assert_eq!(http.calls.load(Ordering::Acquire), 1);
    let requests = http.requests.lock().unwrap();
    assert_eq!(requests.len(), 1);
    assert_eq!(requests[0].method, "GET");
    assert_eq!(
        requests[0].url,
        "https://api.stepfun.com/step_plan/v1/usage"
    );
    assert_eq!(
        requests[0].headers["Authorization"],
        "Bearer sk-stepfun-fixture"
    );
}

#[test]
fn application_queries_ollama_balance_and_plan_with_bearer_api_key() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {
            "externalRequestSeconds": 10,
            "moduleSeconds": 90
        },
        "context": {
            "now": "2026-10-01T08:00:00Z",
            "capabilities": ["externalQuotas"]
        },
        "credentials": {
            "ollamaQuotaAccounts": {
                "ollama-acc": {
                    "display_name": "Ollama · 账号 1",
                    "api_key": "ollama-fixture-key"
                }
            }
        }
    }))
    .unwrap();

    struct OllamaMockHttp {
        requests: std::sync::Mutex<Vec<HttpRequest>>,
    }
    impl HttpClient for OllamaMockHttp {
        fn send(
            &self,
            req: HttpRequest,
            _cancellation: &collector_runtime::CancellationToken,
        ) -> Result<HttpResponse, ProviderError> {
            self.requests.lock().unwrap().push(req.clone());
            let body = if req.url.ends_with("/api/balance") {
                json!({
                    "included": {
                        "balance_usd": 72.5,
                        "allowance_usd": 100,
                        "period": {"from": "2026-09-15T09:30:00Z", "until": "2026-10-15T09:30:00Z"}
                    },
                    "purchased": {"balance_usd": 25}
                })
            } else {
                json!({"id": "u1", "email": "llama@example.com", "name": "llama", "plan": "pro"})
            };
            Ok(HttpResponse {
                status: 200,
                body: serde_json::to_vec(&body).unwrap(),
            })
        }
    }

    let http = OllamaMockHttp {
        requests: std::sync::Mutex::new(Vec::new()),
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    assert!(
        output.credential_updates.is_empty(),
        "API Key 不产生轮换更新"
    );
    let services = output.artifact["services"].as_array().unwrap();
    assert_eq!(services.len(), 1);
    let service = &services[0];
    assert_eq!(service["id"], "ollama_ollama-acc");
    assert_eq!(service["app"], "ollama");
    assert_eq!(service["provider"], "ollama");
    assert_eq!(service["name"], "Ollama · 账号 1");
    assert_eq!(service["status"], "ok");
    assert_eq!(service["kind"], "windows");
    assert_eq!(service["plan"], "pro");
    assert_eq!(service["balance"], 25.0);
    assert_eq!(service["currency"], "USD");
    assert!(service.get("extra").is_none());
    assert_eq!(service["windows"][0]["label"], "每月窗口");
    assert_eq!(
        service["windows"][0]["amountDetail"],
        json!({"usedAmount": 27.5, "remainingAmount": 72.5, "currency": "USD"})
    );
    let requests = http.requests.lock().unwrap();
    assert_eq!(requests.len(), 2);
    assert_eq!(requests[0].url, "https://ollama.com/api/balance");
    assert_eq!(requests[1].url, "https://ollama.com/api/me");
    assert_eq!(requests[1].method, "POST");
    for req in requests.iter() {
        assert_eq!(req.headers["Authorization"], "Bearer ollama-fixture-key");
    }
}

/// 出口放行后的额度请求经真实 ureq 传输走一个接受连接但不应答的回环「代理」(C239):
/// 探测 trace 由夹具直接给出 JP, 额度请求委托给真实 `UreqHttpClient`。
struct AllowedThenStalledHttp {
    stalled_port: u16,
}

impl HttpClient for AllowedThenStalledHttp {
    fn send(&self, _: HttpRequest, _: &CancellationToken) -> Result<HttpResponse, ProviderError> {
        panic!("受保护订阅不得直连")
    }

    fn send_via_loopback_proxy(
        &self,
        _: u16,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, ProviderError> {
        if request.url.contains("cdn-cgi/trace") {
            return Ok(HttpResponse {
                status: 200,
                body: b"ip=192.0.2.1\nloc=JP\n".to_vec(),
            });
        }
        collector_provider::UreqHttpClient::default().send_via_loopback_proxy(
            self.stalled_port,
            request,
            cancellation,
        )
    }
}

#[test]
fn allowed_quota_request_timeout_keeps_transport_error_code() {
    use std::io::Read;
    use std::net::TcpListener;
    use std::time::Duration;

    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let stalled_port = listener.local_addr().unwrap().port();
    let server = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        let mut buffer = [0u8; 2048];
        let _ = stream.read(&mut buffer);
        std::thread::sleep(Duration::from_millis(1500));
    });

    let mut request = request(&["externalQuotas"]);
    request.timeouts.external_request_seconds = 1.0;
    request.context.insert(
        "egressRules".into(),
        json!({"deepseek":{"country":"JP","port":12345}}),
    );
    request.credentials.insert(
        "deepseekQuotaAccounts".into(),
        json!({"account": {"display_name":"fixture", "api_key":"fixture"}}),
    );
    let http = AllowedThenStalledHttp { stalled_port };
    let window = super::CollectionWindow::from_context(&request.context).unwrap();
    let context =
        super::RunContext::new(&request, window, &http, super::RuntimeLimits::default()).unwrap();
    let result = super::collect_quota_usage(&context);
    server.join().unwrap();

    let service = &result.services[0];
    assert_eq!(service["egress"]["status"], "allowed", "{service}");
    let codes: Vec<&str> = result
        .diagnostics
        .iter()
        .map(|item| item.code.as_str())
        .collect();
    assert!(codes.contains(&"PROVIDER_TRANSPORT_ERROR"), "{codes:?}");
    assert!(
        !codes.iter().any(|code| code.starts_with("EGRESS_")),
        "放行后的额度超时不得使用 EGRESS_* 代码: {codes:?}"
    );
    assert_eq!(service["failureKind"], "network", "{service}");
}

/// C254: quotaRetryOnly 不得绕过 localUsageOnly 与 externalQuotas 权限门禁。
#[test]
fn quota_retry_only_respects_local_usage_and_capability_gates() {
    for context in [
        json!({
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["externalQuotas"],
            "quotaRetryOnly": true,
            "localUsageOnly": true,
            "codexQuotaAccountOrder": ["acc-1"]
        }),
        json!({
            "now": "2026-08-21T08:00:00Z",
            "capabilities": ["localSessions"],
            "quotaRetryOnly": true,
            "codexQuotaAccountOrder": ["acc-1"]
        }),
    ] {
        let request: BridgeRequest = serde_json::from_value(json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "agent-usage",
            "timeouts": {"externalRequestSeconds": 10, "moduleSeconds": 90},
            "context": context,
            "credentials": {
                "codexQuotaAccounts": {
                    "acc-1": {"display_name": "Codex · user", "access_token": "fixture-token"}
                }
            }
        }))
        .unwrap();
        let http = FixtureHttp {
            calls: AtomicUsize::new(0),
            body: b"{}".to_vec(),
        };
        let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
        assert_eq!(http.calls.load(Ordering::Acquire), 0, "门禁关闭时不得出站");
        assert!(output.artifact["services"].as_array().unwrap().is_empty());
        assert!(output.artifact["agents"].as_array().unwrap().is_empty());
    }
}

/// T62-3: Google One AI 经 Bridge googleOneQuotaAccounts 完整执行、遵守 egressRules["googleOne"]
/// 出口阻断保护且正确归一化 provider = "googleOne" ，非活跃账号不发起查额。
#[test]
fn google_one_respects_egress_and_never_uses_private_http() {
    struct GoogleOneEgressHttp {
        loc: &'static str,
        quota_calls: AtomicUsize,
    }

    impl HttpClient for GoogleOneEgressHttp {
        fn send(
            &self,
            _request: HttpRequest,
            _cancellation: &CancellationToken,
        ) -> Result<HttpResponse, ProviderError> {
            panic!("受出口保护的 googleOne 请求不得直连");
        }

        fn send_via_loopback_proxy(
            &self,
            _port: u16,
            request: HttpRequest,
            _cancellation: &CancellationToken,
        ) -> Result<HttpResponse, ProviderError> {
            if request.url.contains("cdn-cgi/trace") {
                return Ok(HttpResponse {
                    status: 200,
                    body: format!("ip=198.51.100.7\nloc={}\n", self.loc).into_bytes(),
                });
            }
            self.quota_calls.fetch_add(1, Ordering::AcqRel);
            panic!("不得直接调用额度接口");
        }
    }

    // 1. 出口国家不符 (CN vs US) -> 熔断阻断、0 次查额请求、不标 auth 失效
    let mut blocked_req = request(&["externalQuotas"]);
    blocked_req.context.insert(
        "egressRules".into(),
        json!({"googleOne": {"country": "US", "port": 18081}}),
    );
    blocked_req.credentials.insert(
        "googleOneQuotaAccounts".into(),
        json!({
            "acct1": {
                "display_name": "Google One AI · sivan",
                "is_active": false
            }
        }),
    );
    let blocked_http = GoogleOneEgressHttp {
        loc: "CN",
        quota_calls: AtomicUsize::new(0),
    };
    let blocked_out = collect_agent_usage_with_dependencies(&blocked_req, &blocked_http).unwrap();
    assert_eq!(blocked_http.quota_calls.load(Ordering::Acquire), 0);
    let blocked_svc = &blocked_out.artifact["services"][0];
    assert_eq!(blocked_svc["provider"], "googleOne");
    assert_eq!(blocked_svc["egress"]["status"], "blocked");
    assert_ne!(blocked_svc["failureKind"], "auth");

    // 2. 出口符合规则，但账号非活跃，仍然不请求额度
    let allowed_http = GoogleOneEgressHttp {
        loc: "US",
        quota_calls: AtomicUsize::new(0),
    };
    let allowed_out = collect_agent_usage_with_dependencies(&blocked_req, &allowed_http).unwrap();
    assert_eq!(allowed_http.quota_calls.load(Ordering::Acquire), 0);
    let service = &allowed_out.artifact["services"][0];
    assert_eq!(service["provider"], "googleOne");
    assert_eq!(service["egress"]["status"], "allowed");
    assert_eq!(service["status"], "error");
    assert!(service["note"].as_str().unwrap().contains("未确认"));

    // 唯一活跃账号的出口被阻断时仍必须保留真实错误。旧账号不进入探测或查额。
    blocked_req
        .credentials
        .get_mut("googleOneQuotaAccounts")
        .unwrap()["acct2"] = json!({"display_name":"Google One AI · active","is_active":true});
    let switched = collect_agent_usage_with_dependencies(&blocked_req, &blocked_http).unwrap();
    let rows = switched.artifact["services"].as_array().unwrap();
    let idle = rows.iter().find(|s| s["id"] == "google_one_acct1").unwrap();
    assert_eq!(idle["status"], "empty");
    assert_eq!(idle["freshness"], "unavailable");
    assert_eq!(idle["isCurrent"], false);
    assert!(idle.get("capturedAt").is_none() && idle.get("egress").is_none());
    assert!(idle["failureKind"].is_null() && idle["note"] == "");
    let active = rows.iter().find(|s| s["id"] == "google_one_acct2").unwrap();
    assert_eq!(active["egress"]["status"], "blocked");
    assert_eq!(active["status"], "error");
    assert_eq!(blocked_http.quota_calls.load(Ordering::Acquire), 0);
}

/// T65: CodeBuddy 经 Bridge codebuddyQuotaAccounts 完整执行, 输出单条 credits 窗口,
/// 请求按「汇总 → 付费类明细」顺序 POST 且响应不含令牌明文。
#[test]
fn application_queries_codebuddy_credits_window() {
    let request: BridgeRequest = serde_json::from_value(json!({
        "schemaVersion": 1,
        "runId": "12345678-1234-4234-9234-123456789abc",
        "module": "agent-usage",
        "timeouts": {"externalRequestSeconds": 10, "moduleSeconds": 90},
        "context": {"capabilities": ["externalQuotas"]},
        "credentials": {
            "codebuddyQuotaAccounts": {
                "codebuddy-cli": {
                    "display_name": "CodeBuddy",
                    "access_token": "codebuddy-fixture-token",
                    "uid": "fixture-uid",
                    "domain": "www.codebuddy.cn"
                }
            }
        }
    }))
    .unwrap();

    struct CodeBuddyMockHttp {
        requests: std::sync::Mutex<Vec<HttpRequest>>,
    }
    impl HttpClient for CodeBuddyMockHttp {
        fn send(
            &self,
            req: HttpRequest,
            _cancellation: &collector_runtime::CancellationToken,
        ) -> Result<HttpResponse, ProviderError> {
            self.requests.lock().unwrap().push(req.clone());
            let body = if req.url.ends_with("/get-user-resource-summary") {
                json!({
                    "code": 0,
                    "data": {
                        "SubscriptionPackageName": "体验版",
                        "Packages": [{
                            "PackageCode": "TCACA_code_002_AkiJS3ZHF5",
                            "CycleTotalCapacity": "100",
                            "CycleRemainCapacity": "70",
                            "CycleUsedCapacity": "30"
                        }]
                    }
                })
            } else {
                json!({
                    "code": 0,
                    "data": {
                        "Accounts": [{
                            "ResourceId": "r1",
                            "CapacityType": 0,
                            "CapacitySizePrecise": 0,
                            "CycleCapacityRemain": "70",
                            "DeductionEndTime": "2030-01-01 00:00:00"
                        }]
                    }
                })
            };
            Ok(HttpResponse {
                status: 200,
                body: serde_json::to_vec(&body).unwrap(),
            })
        }
    }

    let http = CodeBuddyMockHttp {
        requests: std::sync::Mutex::new(Vec::new()),
    };
    let output = collect_agent_usage_with_dependencies(&request, &http).unwrap();
    assert!(output.credential_updates.is_empty());
    let services = output.artifact["services"].as_array().unwrap();
    assert_eq!(services.len(), 1);
    let service = &services[0];
    assert_eq!(service["id"], "codebuddy_codebuddy-cli");
    assert_eq!(service["app"], "codebuddy");
    assert_eq!(service["provider"], "codebuddy");
    assert_eq!(service["status"], "ok");
    assert_eq!(service["kind"], "windows");
    assert_eq!(service["plan"], "体验版");
    assert_eq!(service["windows"][0]["label"], "本周期积分");
    assert_eq!(service["windows"][0]["windowKey"], "credits");
    assert_eq!(service["windows"][0]["windowMode"], "unknown");
    assert_eq!(service["windows"][0]["usedPercent"], 30.0);
    assert_eq!(
        service["windows"][0]["amountDetail"],
        json!({"usedAmount": 30.0, "remainingAmount": 70.0, "currency": "credits"})
    );
    let requests = http.requests.lock().unwrap();
    assert_eq!(requests.len(), 2);
    assert_eq!(
        requests[0].url,
        "https://www.codebuddy.cn/billing/meter/get-user-resource-summary"
    );
    assert_eq!(
        requests[1].url,
        "https://www.codebuddy.cn/billing/meter/get-user-resource-paid-packages"
    );
    assert_eq!(requests[0].headers["X-Product"], "SaaS");
    assert_eq!(requests[1].headers["X-User-Id"], "fixture-uid");
    assert_eq!(requests[1].headers["X-Domain"], "www.codebuddy.cn");
    assert!(requests
        .iter()
        .all(|item| item.headers.contains_key("Accept-Language")));
    assert!(!output
        .artifact
        .to_string()
        .contains("codebuddy-fixture-token"));
    assert!(output
        .diagnostics
        .iter()
        .all(|diagnostic| !diagnostic.message.contains("codebuddy-fixture-token")));
}
