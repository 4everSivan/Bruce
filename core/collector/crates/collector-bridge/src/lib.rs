#![deny(unsafe_code)]

//! Bridge v1 validation and stdout envelope boundary.

mod metrics;

use chrono::{SecondsFormat, Utc};
use collector_application::{
    collect_agent_usage, execute_billing_module, query_request_log_artifact,
    validate_credential_outputs, CollectionFailure, CollectionMetrics, CollectionOutput,
    CollectionScanStats, SourcePerformanceMetric,
};
use collector_domain::{
    response_status, BridgeRequest, BridgeResponse, Diagnostic, ResponseStatus,
    BRIDGE_SCHEMA_VERSION,
};
use std::io::{self, Read};
use std::time::Instant;
use uuid::Uuid;

const MAX_REQUEST_BYTES: usize = 4 * 1024 * 1024;
const MAX_EXTERNAL_REQUEST_SECONDS: f64 = 300.0;
const MAX_MODULE_SECONDS: f64 = 600.0;

const ALLOWED_CONTEXT_FIELDS: &[&str] = &[
    "home",
    "now",
    "timezone",
    "days",
    "paths",
    "capabilities",
    "quotaRetryOnly",
    "codexQuotaAccountOrder",
    "localUsageOnly",
    "quotaSkipProviders",
    "egressRules",
    "pricingOverrides",
    "pricingCatalog",
    // request-log 只读查询 (design/14)
    "operation",
    "start",
    "end",
    "agentIds",
    "model",
    "status",
    "page",
    "pageSize",
    // billing 月度账单聚合与台账写操作 (T57, design/18)
    "months",
    "codingPlans",
    "billingMonth",
    "billingPayload",
];

/// C123: `localPricing` 已移除 —— 计价恒随本机统计执行, 该能力从未被 collector 读取。
const ALLOWED_CAPABILITIES: &[&str] = &["localSessions", "externalQuotas"];

/// 凭证字段白名单; 各客户端注入 BridgeRequest.credentials 时共用,
/// 暴露为公共常量避免各端复制漂移。
pub const ALLOWED_CREDENTIAL_FIELDS: &[&str] = &[
    "kimiQuotaAccounts",
    "deepseekQuotaAccounts",
    "volcengineQuotaAccounts",
    "zhipuQuotaAccounts",
    "claudeOAuth",
    "claudeQuotaAccounts",
    "grokOAuth",
    "grokQuotaAccounts",
    "opencodeGoQuotaAccounts",
    "codexQuotaAccounts",
    "stepfunQuotaAccounts",
    "jevQuotaAccounts",
    "clineQuotaAccounts",
    "ollamaQuotaAccounts",
    "grokBotQuotaAccounts",
    "googleOneQuotaAccounts",
    "codebuddyQuotaAccounts",
    "providerMeta",
];

/// 解析请求以获得可用于错误的 runId (尽力而为)。
#[cfg(test)]
pub(crate) fn run_id_of(input: &[u8]) -> String {
    serde_json::from_slice::<BridgeRequest>(input)
        .map(|request| request.run_id)
        .unwrap_or_else(|_| new_run_id())
}

/// 进程级 panic 兜底: 采集链路出现未预期 panic 时仍产出可解释的 error envelope,
/// 而不是 stdout 为空 + 非零退出码 (调用方无法区分「哪个源坏了」)。
///
/// 已预期/已降级的错误不经过此路径 —— 只有真正的 bug 才会落到这里 (C043)。
pub fn run_bytes_panic_safe(input: &[u8]) -> BridgeResponse {
    if input.len() > MAX_REQUEST_BYTES {
        return error_response(
            new_run_id(),
            "BRIDGE_INPUT_TOO_LARGE",
            "protocol",
            "request",
            "Bridge request exceeds the input limit",
            false,
        );
    }
    match serde_json::from_slice::<BridgeRequest>(input) {
        Ok(request) => run_request_panic_safe(request),
        Err(_) => error_response(
            new_run_id(),
            "BRIDGE_INVALID_JSON",
            "protocol",
            "request",
            "输入不是有效的 JSON 文档",
            false,
        ),
    }
}

/// 进程内强类型入口 (C260): Rust 客户端可直接传 `BridgeRequest`，不必序列化后重复解析。
pub fn run_request_panic_safe(request: BridgeRequest) -> BridgeResponse {
    let fallback_run_id = request.run_id.clone();
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(move || run_request(request)))
        .unwrap_or_else(|_| {
            error_response(
                fallback_run_id,
                "BRIDGE_INTERNAL_PANIC",
                "runtime",
                "internal",
                "采集进程内部错误 (已捕获 panic), 本轮未产出 artifact",
                true,
            )
        })
}

#[cfg(test)]
pub(crate) fn run_bytes(input: &[u8]) -> BridgeResponse {
    if input.len() > MAX_REQUEST_BYTES {
        return error_response(
            new_run_id(),
            "BRIDGE_INPUT_TOO_LARGE",
            "protocol",
            "request",
            "Bridge request exceeds the input limit",
            false,
        );
    }
    match serde_json::from_slice::<BridgeRequest>(input) {
        Ok(request) => run_request(request),
        Err(_) => error_response(
            new_run_id(),
            "BRIDGE_INVALID_JSON",
            "protocol",
            "request",
            "输入不是有效的 JSON 文档",
            false,
        ),
    }
}

/// 单次解析后的采集执行与指标收尾 (C260)：JSON 只解析一次，指标仅在启用时采样。
fn run_request(request: BridgeRequest) -> BridgeResponse {
    let started = Instant::now();
    let metrics_enabled = std::env::var_os("BRUCE_COLLECTOR_METRICS_PATH").is_some();
    let resource_start = metrics_enabled
        .then(metrics::process_resource_snapshot)
        .flatten();
    let (response, stats, metrics, source_metrics) = match validate_request(&request) {
        Ok(()) => {
            if request.module == "request-log" || request.module == "billing" {
                let generated = generated_at();
                let outcome = if request.module == "request-log" {
                    query_request_log_artifact(&request, &generated)
                } else {
                    execute_billing_module(&request, &generated)
                };
                let response = match outcome {
                    Ok(artifact) => BridgeResponse {
                        schema_version: BRIDGE_SCHEMA_VERSION,
                        run_id: request.run_id.clone(),
                        generated_at: generated,
                        status: ResponseStatus::Success,
                        artifact: Some(artifact),
                        credential_updates: Vec::new(),
                        credential_challenges: Vec::new(),
                        diagnostics: Vec::new(),
                    },
                    Err(diagnostic) => {
                        BridgeResponse::error(request.run_id.clone(), generated, diagnostic)
                    }
                };
                (
                    response,
                    CollectionScanStats::default(),
                    CollectionMetrics::default(),
                    Vec::new(),
                )
            } else {
                match collect_agent_usage(&request) {
                    Ok(CollectionOutput {
                        artifact,
                        diagnostics,
                        generated_at,
                        scan_stats,
                        metrics,
                        source_metrics,
                        credential_updates,
                        credential_challenges,
                    }) => {
                        let response = BridgeResponse {
                            schema_version: BRIDGE_SCHEMA_VERSION,
                            run_id: request.run_id.clone(),
                            generated_at,
                            status: response_status(true, &diagnostics),
                            artifact: Some(artifact),
                            credential_updates,
                            credential_challenges,
                            diagnostics,
                        };
                        match validate_response_credentials(response) {
                            Ok(response) => (response, scan_stats, metrics, source_metrics),
                            Err(diagnostic) => (
                                BridgeResponse::error(
                                    request.run_id,
                                    crate::generated_at(),
                                    diagnostic,
                                ),
                                CollectionScanStats::default(),
                                CollectionMetrics::default(),
                                Vec::new(),
                            ),
                        }
                    }
                    Err(failure) => (
                        failure_response(request.run_id, failure),
                        CollectionScanStats::default(),
                        CollectionMetrics::default(),
                        Vec::new(),
                    ),
                }
            }
        }
        Err(diagnostic) => (
            BridgeResponse::error(request.run_id, generated_at(), diagnostic),
            CollectionScanStats::default(),
            CollectionMetrics::default(),
            Vec::new(),
        ),
    };
    let resource_end = metrics_enabled
        .then(metrics::process_resource_snapshot)
        .flatten();
    finish_metrics(
        started,
        response,
        stats,
        metrics,
        source_metrics,
        resource_start,
        resource_end,
    )
}

fn finish_metrics(
    started: Instant,
    response: BridgeResponse,
    stats: CollectionScanStats,
    metrics: CollectionMetrics,
    source_metrics: Vec<SourcePerformanceMetric>,
    resource_start: Option<metrics::ProcessResourceSnapshot>,
    resource_end: Option<metrics::ProcessResourceSnapshot>,
) -> BridgeResponse {
    metrics::write_if_enabled(
        started,
        &response,
        &stats,
        &metrics,
        &source_metrics,
        resource_start,
        resource_end,
    );
    response
}

pub fn physical_disk_read_bytes() -> Option<u64> {
    metrics::physical_disk_read_bytes()
}

/// C171: 整轮失败的 error envelope 也带出已校验的轮换令牌 (artifact 仍为空、status 仍为
/// error)。更新未通过白名单时丢弃更新, 原始失败诊断保持首位, 校验诊断追加其后。
fn failure_response(run_id: String, failure: CollectionFailure) -> BridgeResponse {
    let mut response = BridgeResponse::error(run_id, generated_at(), failure.diagnostic);
    match validate_credential_outputs(&failure.credential_updates, &[]) {
        Ok((updates, _)) => response.credential_updates = updates,
        Err(diagnostic) => response.diagnostics.push(diagnostic),
    }
    response
}

fn validate_response_credentials(
    mut response: BridgeResponse,
) -> Result<BridgeResponse, Diagnostic> {
    let (updates, challenges) = validate_credential_outputs(
        &response.credential_updates,
        &response.credential_challenges,
    )?;
    response.credential_updates = updates;
    response.credential_challenges = challenges;
    Ok(response)
}

pub fn read_request<R: Read>(mut reader: R) -> io::Result<Vec<u8>> {
    let mut input = Vec::new();
    let mut limited = reader.by_ref().take((MAX_REQUEST_BYTES + 1) as u64);
    limited.read_to_end(&mut input)?;
    Ok(input)
}

#[cfg(test)]
pub(crate) fn max_request_bytes() -> usize {
    MAX_REQUEST_BYTES
}

fn validate_request(request: &BridgeRequest) -> Result<(), Diagnostic> {
    if request.schema_version != BRIDGE_SCHEMA_VERSION {
        return Err(protocol_error(
            "BRIDGE_UNSUPPORTED_SCHEMA",
            "不支持的 Bridge schema 版本",
        ));
    }
    if request.module != "agent-usage"
        && request.module != "request-log"
        && request.module != "billing"
    {
        return Err(protocol_error("BRIDGE_UNKNOWN_MODULE", "不支持的采集模块"));
    }
    if Uuid::parse_str(&request.run_id).is_err() {
        return Err(protocol_error(
            "BRIDGE_INVALID_REQUEST",
            "runId 必须是有效 UUID",
        ));
    }
    validate_timeout(
        request.timeouts.external_request_seconds,
        MAX_EXTERNAL_REQUEST_SECONDS,
    )?;
    validate_timeout(request.timeouts.module_seconds, MAX_MODULE_SECONDS)?;
    for key in request.context.keys() {
        if !ALLOWED_CONTEXT_FIELDS.contains(&key.as_str()) {
            return Err(protocol_error(
                "BRIDGE_INVALID_REQUEST",
                "context 包含不支持的字段",
            ));
        }
    }
    if let Some(raw) = request.context.get("egressRules") {
        let invalid = || protocol_error("BRIDGE_INVALID_REQUEST", "出口保护规则无效");
        let rules = raw.as_object().ok_or_else(invalid)?;
        if rules.len() > 32 {
            return Err(invalid());
        }
        for (provider, raw_rule) in rules {
            if provider.is_empty() || provider.len() > 64 {
                return Err(invalid());
            }
            let rule = raw_rule.as_object().ok_or_else(invalid)?;
            if rule.len() != 2 || !rule.contains_key("country") || !rule.contains_key("port") {
                return Err(invalid());
            }
            let country = rule
                .get("country")
                .and_then(serde_json::Value::as_str)
                .ok_or_else(invalid)?;
            if country.len() != 2 || !country.bytes().all(|value| value.is_ascii_uppercase()) {
                return Err(invalid());
            }
            let port = rule.get("port").ok_or_else(invalid)?;
            if !port.is_null()
                && !port
                    .as_u64()
                    .is_some_and(|value| (1..=65535).contains(&value))
            {
                return Err(invalid());
            }
        }
    }
    if let Some(raw) = request.context.get("pricingOverrides") {
        let invalid = || protocol_error("BRIDGE_INVALID_REQUEST", "价格覆盖配置无效");
        let entries = raw.as_object().ok_or_else(invalid)?;
        if entries.len() > 512 {
            return Err(invalid());
        }
        for (name, price) in entries {
            if name.trim().is_empty() || name.len() > 256 {
                return Err(invalid());
            }
            let fields = price.as_object().ok_or_else(invalid)?;
            for (key, value) in fields {
                if ![
                    "inputPricePerMillion",
                    "outputPricePerMillion",
                    "cacheReadPricePerMillion",
                    "currency",
                    "note",
                ]
                .contains(&key.as_str())
                {
                    return Err(invalid());
                }
                if value.is_null() {
                    continue;
                }
                let valid = match key.as_str() {
                    "inputPricePerMillion"
                    | "outputPricePerMillion"
                    | "cacheReadPricePerMillion" => {
                        value.as_f64().is_some_and(|n| n.is_finite() && n >= 0.0)
                    }
                    "currency" => value
                        .as_str()
                        .is_some_and(|s| ["USD", "CNY", "EUR", "GBP"].contains(&s)),
                    "note" => value.as_str().is_some_and(|s| s.len() <= 1024),
                    _ => false,
                };
                if !valid {
                    return Err(invalid());
                }
            }
        }
    }
    if let Some(raw) = request.context.get("pricingCatalog") {
        let invalid = || protocol_error("BRIDGE_INVALID_REQUEST", "动态模型价格表结构无效");
        if !raw.is_object() {
            return Err(invalid());
        }
    }
    if let Some(raw) = request.context.get("codingPlans") {
        if !raw.is_object() {
            return Err(protocol_error(
                "BRIDGE_INVALID_REQUEST",
                "动态 Coding Plan 目录结构无效",
            ));
        }
    }
    if let Some(months) = request.context.get("months") {
        let valid = months.as_u64().map(|value| (1..=12).contains(&value));
        if valid != Some(true) {
            return Err(protocol_error(
                "BRIDGE_INVALID_REQUEST",
                "months 必须在 1 到 12 之间",
            ));
        }
    }
    if let Some(raw) = request.context.get("billingPayload") {
        if !raw.is_object() {
            return Err(protocol_error(
                "BRIDGE_INVALID_REQUEST",
                "billingPayload 必须是 JSON 对象",
            ));
        }
    }
    if let Some(days) = request.context.get("days") {
        let valid = days.as_u64().map(|value| (1..=366).contains(&value));
        if valid != Some(true) {
            return Err(protocol_error(
                "BRIDGE_INVALID_REQUEST",
                "days 必须在 1 到 366 之间",
            ));
        }
    }
    if let Some(capabilities) = request.context.get("capabilities") {
        let Some(values) = capabilities.as_array() else {
            return Err(protocol_error(
                "BRIDGE_INVALID_REQUEST",
                "capabilities 必须是字符串数组",
            ));
        };
        if values.iter().any(|value| {
            value
                .as_str()
                .map(|item| !ALLOWED_CAPABILITIES.contains(&item))
                .unwrap_or(true)
        }) {
            return Err(protocol_error(
                "BRIDGE_UNKNOWN_CAPABILITY",
                "请求包含未知能力",
            ));
        }
    }
    for key in request.credentials.keys() {
        if !ALLOWED_CREDENTIAL_FIELDS.contains(&key.as_str()) {
            return Err(Diagnostic::new(
                "BRIDGE_CREDENTIAL_SCOPE",
                "security",
                "request",
                "credentials 包含不允许的字段",
                false,
            ));
        }
    }
    Ok(())
}

fn validate_timeout(value: f64, maximum: f64) -> Result<(), Diagnostic> {
    if !value.is_finite() || value <= 0.0 || value > maximum {
        return Err(protocol_error(
            "BRIDGE_INVALID_REQUEST",
            "超时值必须为正数且不超过协议上限",
        ));
    }
    Ok(())
}

fn protocol_error(code: &str, message: &str) -> Diagnostic {
    Diagnostic::new(code, "protocol", "request", message, false)
}

fn error_response(
    run_id: String,
    code: &str,
    category: &str,
    stage: &str,
    message: &str,
    retryable: bool,
) -> BridgeResponse {
    BridgeResponse::error(
        run_id,
        generated_at(),
        Diagnostic::new(code, category, stage, message, retryable),
    )
}

fn generated_at() -> String {
    Utc::now().to_rfc3339_opts(SecondsFormat::Secs, true)
}

fn new_run_id() -> String {
    Uuid::new_v4().to_string()
}

#[cfg(test)]
mod tests {
    use super::{
        failure_response, generated_at, max_request_bytes, read_request, run_bytes,
        run_bytes_panic_safe, run_id_of, validate_response_credentials,
    };
    use collector_application::CollectionFailure;
    use collector_domain::Diagnostic;
    use collector_domain::{BridgeResponse, ResponseStatus, BRIDGE_SCHEMA_VERSION};
    use serde_json::{json, Value};
    use std::io::Cursor;

    fn local_cancelled() -> Diagnostic {
        Diagnostic::new(
            "LOCAL_SOURCE_CANCELLED",
            "local",
            "cancel",
            "fixture cancelled",
            true,
        )
    }

    #[test]
    fn failure_envelope_carries_validated_rotated_tokens() {
        // C171: 整轮失败的 error envelope 仍带出轮换令牌, artifact 为空、status 为 error
        let response = failure_response(
            "12345678-1234-4234-9234-123456789abc".to_owned(),
            CollectionFailure {
                diagnostic: local_cancelled(),
                credential_updates: vec![json!({
                    "provider": "claude",
                    "accountId": "acc",
                    "kind": "oauthTokens",
                    "operation": "replace",
                    "credentials": {
                        "access_token": "sk-ant-oat01-fresh_token",
                        "refresh_token": "sk-ant-ort01-new_refresh",
                        "expiry": "1792485144"
                    }
                })]
                .into(),
            },
        );
        assert_eq!(response.status, ResponseStatus::Error);
        assert!(response.artifact.is_none());
        assert_eq!(response.diagnostics.len(), 1);
        assert_eq!(response.diagnostics[0].code, "LOCAL_SOURCE_CANCELLED");
        assert_eq!(response.credential_updates.len(), 1);
        assert_eq!(
            response.credential_updates[0]["credentials"]["refresh_token"],
            "sk-ant-ort01-new_refresh"
        );
    }

    #[test]
    fn failure_envelope_drops_invalid_updates_but_keeps_original_failure_first() {
        let response = failure_response(
            "12345678-1234-4234-9234-123456789abc".to_owned(),
            CollectionFailure {
                diagnostic: local_cancelled(),
                credential_updates: vec![json!({"provider": "unknown", "credentials": {}})].into(),
            },
        );
        assert!(response.credential_updates.is_empty());
        assert_eq!(response.diagnostics[0].code, "LOCAL_SOURCE_CANCELLED");
        assert_eq!(response.diagnostics.len(), 2);
    }

    fn request() -> String {
        r#"{"schemaVersion":1,"runId":"12345678-1234-4234-9234-123456789abc","module":"agent-usage","timeouts":{"externalRequestSeconds":10,"moduleSeconds":90},"context":{"home":"/tmp","capabilities":["localSessions"]},"credentials":{}}"#.to_owned()
    }

    /// C260: 进程内强类型入口与字节入口必须产出同一结果（不再重复解析）。
    #[test]
    fn typed_entry_matches_byte_entry() {
        let raw = request();
        let typed: collector_domain::BridgeRequest = serde_json::from_str(&raw).unwrap();
        let by_bytes = run_bytes(raw.as_bytes());
        let by_typed = crate::run_request_panic_safe(typed);
        assert_eq!(by_bytes.run_id, by_typed.run_id);
        assert_eq!(by_bytes.status, by_typed.status);
        assert_eq!(
            by_bytes.diagnostics.len(),
            by_typed.diagnostics.len(),
            "诊断数量应一致"
        );
    }

    #[test]
    fn validates_egress_rules_without_treating_missing_port_as_unmanaged() {
        let mut request: collector_domain::BridgeRequest =
            serde_json::from_str(&request()).unwrap();
        request.context.insert(
            "egressRules".into(),
            json!({"codex":{"country":"JP","port":null}}),
        );
        assert!(super::validate_request(&request).is_ok());
        for invalid in [
            json!(null),
            json!({"codex":{"country":"JP","port":0}}),
            json!({"codex":{"country":"jp","port":1234}}),
            json!({"codex":{"country":"JP"}}),
        ] {
            request.context.insert("egressRules".into(), invalid);
            assert!(super::validate_request(&request).is_err());
        }
    }

    /// C043: panic 兜底必须产出可解析的 envelope (含 runId 与诊断码),
    /// 而不是空 stdout / 非零退出码。这里用类型相同的注入闭包验证兜底语义。
    #[test]
    fn panic_safe_wrapper_preserves_envelope_semantics() {
        let input = request().into_bytes();

        // 正常路径: 兜底包装不得改变既有行为
        let normal = run_bytes_panic_safe(&input);
        assert_eq!(normal.run_id, "12345678-1234-4234-9234-123456789abc");

        // panic 路径: 模拟采集链路内部 panic, 断言 error envelope 语义
        let fallback_run_id = run_id_of(&input);
        assert_eq!(fallback_run_id, "12345678-1234-4234-9234-123456789abc");
        let panicking = || -> BridgeResponse {
            panic!("simulated internal failure");
        };
        let recovered = std::panic::catch_unwind(std::panic::AssertUnwindSafe(panicking))
            .unwrap_or_else(|_| {
                super::error_response(
                    fallback_run_id,
                    "BRIDGE_INTERNAL_PANIC",
                    "runtime",
                    "internal",
                    "采集进程内部错误 (已捕获 panic), 本轮未产出 artifact",
                    true,
                )
            });
        assert_eq!(recovered.status, ResponseStatus::Error);
        assert_eq!(recovered.diagnostics.len(), 1);
        assert_eq!(recovered.diagnostics[0].code, "BRIDGE_INTERNAL_PANIC");
        assert!(recovered.artifact.is_none());
        assert_eq!(recovered.run_id, "12345678-1234-4234-9234-123456789abc");
        // 可序列化 = 宿主可解析
        let encoded = serde_json::to_string(&recovered).unwrap();
        let decoded: BridgeResponse = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded.diagnostics[0].code, "BRIDGE_INTERNAL_PANIC");
    }

    /// C043: run_id_of 对非法输入回退为新 runId (不 panic, 仍可用于错误信封)。
    #[test]
    fn run_id_of_falls_back_on_invalid_input() {
        let id = run_id_of(b"not json");
        assert!(!id.is_empty());
        let again = run_id_of(b"not json");
        assert_ne!(id, again, "非法输入应回退为新的随机 runId");
    }

    #[test]
    fn request_log_module_returns_an_empty_page_before_the_database_exists() {
        let home =
            std::env::temp_dir().join(format!("bruce-bridge-request-log-{}", std::process::id()));
        let input = serde_json::json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "request-log",
            "timeouts": {"externalRequestSeconds": 1, "moduleSeconds": 10},
            "context": {
                "home": home.to_string_lossy(),
                // C250: Windows 的 resolve_request_log_path 固定用 LOCALAPPDATA,
                // 仅传 home 会读到开发机/CI 的真实请求库; 显式指向不存在的路径
                // 才能在任何宿主上覆盖「库未生成」分支。
                "paths": {
                    "request_log_db": home
                        .join("missing")
                        .join("request-log-v1.sqlite")
                        .to_string_lossy()
                },
                "start": 0,
                "end": 1_000,
                "agentIds": ["claude-code"],
                "page": 0,
                "pageSize": 50
            },
            "credentials": {}
        })
        .to_string();
        let response = run_bytes(input.as_bytes());
        assert_eq!(response.status, ResponseStatus::Success);
        let artifact = response.artifact.expect("request-log artifact");
        assert_eq!(artifact["module"], "request-log");
        assert_eq!(artifact["total"], 0);
        assert_eq!(artifact["notice"], "请求日志库尚未生成");
        assert_eq!(artifact["entries"], serde_json::json!([]));
        // C249: 空库响应与正常页同形, 宿主不必按缺字段兜底。
        assert_eq!(artifact["summary"]["tokens"], 0);
        assert_eq!(artifact["summary"]["pricedRequestCount"], 0);
        assert_eq!(artifact["summary"]["unpricedRequestCount"], 0);
        assert_eq!(
            artifact["stats"],
            serde_json::json!({"providers": [], "models": []})
        );
        assert_eq!(artifact["models"], serde_json::json!([]));
    }

    /// C250: 查询必须使用 paths.request_log_db 覆盖 (Windows 上仅传 home 会解析到
    /// 真实 LOCALAPPDATA 请求库, 测试会读宿主数据)。
    #[test]
    fn request_log_module_reads_the_paths_override() {
        use collector_request_log::{RequestLogEntry, RequestLogStore};

        let home = std::env::temp_dir().join(format!(
            "bruce-bridge-request-log-override-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&home);
        std::fs::create_dir_all(&home).unwrap();
        let db = home.join("request-log.sqlite");
        let mut store = RequestLogStore::open(&db).unwrap();
        let mut row = RequestLogEntry::exact("claude-code", "override-row", 500);
        row.model = Some("claude-opus-5-6".to_owned());
        row.provider_id = Some("anthropic".to_owned());
        row.latency_ms = Some(2_000);
        row.first_token_ms = Some(300);
        row.timing_source = Some(collector_domain::TimingSource::Native);
        store.merge(&[row], 0).unwrap();

        let input = serde_json::json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "request-log",
            "timeouts": {"externalRequestSeconds": 1, "moduleSeconds": 10},
            "context": {
                "home": home.to_string_lossy(),
                "paths": {"request_log_db": db.to_string_lossy()},
                "start": 0,
                "end": 1_000,
                "agentIds": ["claude-code"],
                "page": 0,
                "pageSize": 50
            },
            "credentials": {}
        })
        .to_string();
        let response = run_bytes(input.as_bytes());
        assert_eq!(response.status, ResponseStatus::Success);
        let artifact = response.artifact.expect("request-log artifact");
        assert_eq!(artifact["total"], 1);
        assert_eq!(artifact["entries"][0]["requestId"], "override-row");
        assert_eq!(artifact["entries"][0]["latencyMs"], 2_000);
        assert_eq!(artifact["entries"][0]["firstTokenMs"], 300);
        assert_eq!(artifact["entries"][0]["timingSource"], "native");
        assert_eq!(artifact["entries"][0]["providerId"], "anthropic");
        assert_eq!(artifact["summary"]["pricedRequestCount"], 0);
        assert_eq!(artifact["summary"]["unpricedRequestCount"], 1);
        assert_eq!(artifact["stats"]["providers"][0]["providerId"], "anthropic");
        assert_eq!(artifact["stats"]["providers"][0]["requestCount"], 1);
        assert_eq!(
            artifact["stats"]["providers"][0]["nativeFirstTokenMedianMs"],
            300
        );
        assert_eq!(artifact["stats"]["models"][0]["model"], "claude-opus-5-6");
        std::fs::remove_dir_all(&home).ok();
    }

    /// C249: agentIds 只接受请求日志范围内的 Agent, 其余视为协议错误, 不执行查询。
    #[test]
    fn request_log_module_rejects_agents_outside_the_request_log_scope() {
        let input = serde_json::json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "request-log",
            "timeouts": {"externalRequestSeconds": 1, "moduleSeconds": 10},
            "context": {
                "home": "/tmp",
                "start": 0,
                "end": 1_000,
                "agentIds": ["claude-code", "codebuddy"],
                "page": 0,
                "pageSize": 50
            },
            "credentials": {}
        })
        .to_string();
        let response = run_bytes(input.as_bytes());
        assert_eq!(response.status, ResponseStatus::Error);
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST");
        assert!(response.artifact.is_none());
    }

    #[test]
    fn request_log_module_rejects_invalid_pagination() {
        let input = serde_json::json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "request-log",
            "timeouts": {"externalRequestSeconds": 1, "moduleSeconds": 10},
            "context": {
                "home": "/tmp",
                "start": 0,
                "end": 1_000,
                "page": 0,
                "pageSize": 500
            },
            "credentials": {}
        })
        .to_string();
        let response = run_bytes(input.as_bytes());
        assert_eq!(response.status, ResponseStatus::Error);
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST");
        assert!(response.artifact.is_none());
    }

    /// C124: 只授予 localSessions 的请求 (无订阅 / 未授权云端额度) 是完整成功的本机统计,
    /// 不再输出 partial 占位 service, 也就不再被判为部分失败。
    #[test]
    fn valid_request_returns_one_structured_artifact_response() {
        let response = run_bytes(request().as_bytes());
        assert_eq!(response.run_id, "12345678-1234-4234-9234-123456789abc");
        assert_eq!(response.status, ResponseStatus::Success);
        assert!(response
            .diagnostics
            .iter()
            .all(|diagnostic| diagnostic.code != "COLLECTOR_PARTIAL_RESULT"));
        let artifact = response.artifact.expect("artifact");
        assert_eq!(artifact["services"], json!([]));
    }

    #[test]
    fn configured_pricing_reaches_collection_and_invalid_rates_fail_closed() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["context"]["capabilities"] = json!([]);
        value["context"]["pricingOverrides"] = json!({"k3": {"inputPricePerMillion": 0.5}});
        let response = run_bytes(&serde_json::to_vec(&value).unwrap());
        assert!(
            response.artifact.is_some(),
            "valid UI price overrides must cross Bridge validation: {:?}",
            response.diagnostics
        );
        for bad in [
            json!({"k3":{"inputPricePerMillion":-1}}),
            json!({"k3":{"access_token":"fixture"}}),
            json!([]),
        ] {
            value["context"]["pricingOverrides"] = bad;
            let response = run_bytes(&serde_json::to_vec(&value).unwrap());
            assert!(response.artifact.is_none());
            assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST");
        }
    }

    #[test]
    fn pricing_catalog_in_context_passes_bridge_validation_and_invalid_type_fails_closed() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["context"]["capabilities"] = json!([]);
        value["context"]["pricingCatalog"] = json!({
            "schemaVersion": 1,
            "updatedAt": "2026-10-31",
            "models": [
                {
                    "model": "dynamic-m1",
                    "displayName": "Dynamic M1",
                    "vendor": "Dynamic",
                    "input": 1.0,
                    "output": 2.0,
                    "note": "dynamic"
                }
            ]
        });
        let response = run_bytes(&serde_json::to_vec(&value).unwrap());
        assert!(
            response.artifact.is_some(),
            "valid pricingCatalog in context must pass Bridge validation: {:?}",
            response.diagnostics
        );

        // Invalid type (array or primitive instead of object)
        value["context"]["pricingCatalog"] = json!("not-an-object");
        let response = run_bytes(&serde_json::to_vec(&value).unwrap());
        assert!(response.artifact.is_none());
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST");
    }

    #[test]
    fn malformed_json_fails_closed() {
        let response = run_bytes(b"not-json");
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_JSON");
        assert!(response.artifact.is_none());
    }

    #[test]
    fn unknown_context_and_credential_fields_are_rejected() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["context"]["unexpected"] = Value::Bool(true);
        let response = run_bytes(serde_json::to_vec(&value).unwrap().as_slice());
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST");

        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["context"] = serde_json::json!({"capabilities": ["localSessions"]});
        value["credentials"]["access_token"] = Value::String("fixture".to_owned());
        let response = run_bytes(serde_json::to_vec(&value).unwrap().as_slice());
        assert_eq!(response.diagnostics[0].code, "BRIDGE_CREDENTIAL_SCOPE");
    }

    /// C123: 从未被 collector 读取的契约字段已退役; 两端停止发送, Bridge 显式拒绝,
    /// 防止再被当作有效开关 (定向刷新只靠「不带 localSessions + 只装配目标凭证」)。
    #[test]
    fn retired_contract_fields_are_rejected() {
        let base: Value = serde_json::from_str(&request()).unwrap();
        for (key, value) in [
            ("subscriptionQuotaOnly", json!(true)),
            ("subscriptionProviders", json!(["kimi"])),
        ] {
            let mut request = base.clone();
            request["context"][key] = value;
            let response = run_bytes(&serde_json::to_vec(&request).unwrap());
            assert_eq!(
                response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST",
                "{key}"
            );
        }
        let mut request = base.clone();
        request["context"]["capabilities"] = json!(["localSessions", "localPricing"]);
        let response = run_bytes(&serde_json::to_vec(&request).unwrap());
        assert_eq!(response.diagnostics[0].code, "BRIDGE_UNKNOWN_CAPABILITY");
        let mut request = base;
        request["credentials"]["providerEnv"] = json!({"deepseek": "fixture"});
        let response = run_bytes(&serde_json::to_vec(&request).unwrap());
        assert_eq!(response.diagnostics[0].code, "BRIDGE_CREDENTIAL_SCOPE");
    }

    /// C177: `localScanSeconds` 从未被消费, 两端已停发; 旧宿主仍发送时兼容接受且不再校验取值。
    /// 现行两个超时的必填与上限校验不变, timeouts 内其他未知字段照常拒绝。
    #[test]
    fn retired_local_scan_seconds_is_accepted_but_not_validated() {
        let base: Value = serde_json::from_str(&request()).unwrap();
        assert!(base["timeouts"].get("localScanSeconds").is_none());
        for legacy in [json!(30), json!(120), json!(99_999), json!(0)] {
            let mut request = base.clone();
            request["timeouts"]["localScanSeconds"] = legacy.clone();
            let response = run_bytes(&serde_json::to_vec(&request).unwrap());
            assert_eq!(response.status, ResponseStatus::Success, "{legacy}");
            assert!(response.artifact.is_some(), "{legacy}");
        }

        let mut request = base.clone();
        request["timeouts"]["scanSeconds"] = json!(30);
        let response = run_bytes(&serde_json::to_vec(&request).unwrap());
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_JSON");

        for key in ["externalRequestSeconds", "moduleSeconds"] {
            let mut missing = base.clone();
            missing["timeouts"].as_object_mut().unwrap().remove(key);
            let response = run_bytes(&serde_json::to_vec(&missing).unwrap());
            assert_eq!(
                response.diagnostics[0].code, "BRIDGE_INVALID_JSON",
                "缺 {key}"
            );

            let mut oversized = base.clone();
            oversized["timeouts"][key] = json!(10_000);
            let response = run_bytes(&serde_json::to_vec(&oversized).unwrap());
            assert_eq!(
                response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST",
                "{key} 超上限"
            );
        }
    }

    #[test]
    fn cline_quota_accounts_pass_credential_scope_validation() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["credentials"]["clineQuotaAccounts"] = json!({
            "acc-cline-fixture": {
                "display_name": "Cline · fixture",
                "api_key": "cline-fixture-key"
            }
        });
        let response = run_bytes(serde_json::to_vec(&value).unwrap().as_slice());
        assert!(
            response
                .diagnostics
                .iter()
                .all(|diagnostic| diagnostic.code != "BRIDGE_CREDENTIAL_SCOPE"),
            "clineQuotaAccounts 应通过凭据白名单: {:?}",
            response.diagnostics
        );
    }

    #[test]
    fn ollama_quota_accounts_pass_credential_scope_validation() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["credentials"]["ollamaQuotaAccounts"] = json!({
            "acc-ollama-fixture": {
                "display_name": "Ollama · 账号 1",
                "api_key": "ollama-fixture-key"
            }
        });
        let response = run_bytes(serde_json::to_vec(&value).unwrap().as_slice());
        assert!(
            response
                .diagnostics
                .iter()
                .all(|diagnostic| diagnostic.code != "BRIDGE_CREDENTIAL_SCOPE"),
            "ollamaQuotaAccounts 应通过凭据白名单: {:?}",
            response.diagnostics
        );
    }

    #[test]
    fn codebuddy_quota_accounts_pass_credential_scope_validation() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        let token = "codebuddy-fixture-token";
        value["credentials"]["codebuddyQuotaAccounts"] = json!({
            "codebuddy-cli": {
                "display_name": "CodeBuddy",
                "access_token": token,
                "uid": "fixture-uid",
                "domain": "www.codebuddy.cn"
            }
        });
        let response = run_bytes(serde_json::to_vec(&value).unwrap().as_slice());
        assert!(
            response
                .diagnostics
                .iter()
                .all(|diagnostic| diagnostic.code != "BRIDGE_CREDENTIAL_SCOPE"),
            "codebuddyQuotaAccounts 应通过凭据白名单: {:?}",
            response.diagnostics
        );
        let encoded = serde_json::to_string(&response).unwrap();
        assert!(
            !encoded.contains(token),
            "响应 stdout 不得含 CodeBuddy 令牌明文"
        );
    }

    #[test]
    fn codex_accounts_require_matching_order_before_collection() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["context"]["codexQuotaAccountOrder"] = json!(["other"]);
        value["credentials"]["codexQuotaAccounts"] = json!({
            "acc-1": {
                "display_name": "Codex · fixture",
                "access_token": "fixture-token"
            }
        });
        let response = run_bytes(serde_json::to_string(&value).unwrap().as_bytes());
        assert_eq!(response.status, ResponseStatus::Error);
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST");
    }

    #[test]
    fn invalid_run_id_is_rejected_without_collecting() {
        let mut value: Value = serde_json::from_str(&request()).unwrap();
        value["runId"] = Value::String("not-a-uuid".to_owned());
        let response = run_bytes(serde_json::to_vec(&value).unwrap().as_slice());
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INVALID_REQUEST");
        assert!(response.artifact.is_none());
    }

    #[test]
    fn oversized_input_is_rejected_before_json_parsing() {
        let input = vec![b' '; max_request_bytes() + 1];
        let response = run_bytes(&input);
        assert_eq!(response.diagnostics[0].code, "BRIDGE_INPUT_TOO_LARGE");
    }

    #[test]
    fn reader_is_bounded() {
        let input = vec![b'x'; max_request_bytes() + 1];
        let output = read_request(Cursor::new(input)).unwrap();
        assert_eq!(output.len(), max_request_bytes() + 1);
    }

    #[test]
    fn response_serialization_has_no_embedded_log_lines() {
        let response = run_bytes(request().as_bytes());
        let encoded = serde_json::to_string(&response).unwrap();
        assert!(!encoded.contains('\n'));
        assert!(!encoded.contains("access_token"));
    }

    #[test]
    fn response_credentials_are_validated_and_errors_are_redacted() {
        let response = BridgeResponse {
            schema_version: BRIDGE_SCHEMA_VERSION,
            run_id: "12345678-1234-4234-9234-123456789abc".to_owned(),
            generated_at: generated_at(),
            status: ResponseStatus::Success,
            artifact: Some(json!({"ok": true})),
            credential_updates: vec![json!({
                "provider": "kimi",
                "accountId": "account-a",
                "kind": "oauthTokens",
                "operation": "replace",
                "credentials": {"access_token": "redacted"}
            })],
            credential_challenges: vec![json!({
                "provider": "codex",
                "accountId": "account-a",
                "reason": "accessRejected"
            })],
            diagnostics: Vec::new(),
        };
        let validated = validate_response_credentials(response).unwrap();
        assert_eq!(validated.credential_updates.len(), 1);
        assert_eq!(validated.credential_challenges.len(), 1);

        let invalid = BridgeResponse {
            credential_updates: vec![json!({
                "provider": "kimi",
                "accountId": "account-a",
                "kind": "oauthTokens",
                "operation": "replace",
                "credentials": {"secret": "raw-secret"}
            })],
            ..validated
        };
        let error = validate_response_credentials(invalid).unwrap_err();
        assert_eq!(error.code, "BRIDGE_INVALID_CREDENTIAL_UPDATE");
        assert!(!serde_json::to_string(&error)
            .unwrap()
            .contains("raw-secret"));
    }

    /// T57 (R4.2/R4.3): Bridge module="billing" 三项操作往返与非法参数拦截。
    #[test]
    fn billing_module_round_trip_sync_topup_and_query() {
        let dir = std::env::temp_dir().join(format!(
            "bruce-bridge-billing-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let billing_db = dir.join("billing-ledger-v1.sqlite");
        let usage_db = dir.join("missing-usage-history.sqlite");

        // 1. syncMonthSnapshot
        let sync_req = json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "billing",
            "timeouts": {"externalRequestSeconds": 5, "moduleSeconds": 30},
            "context": {
                "home": dir.to_string_lossy(),
                "paths": {
                    "billing_ledger_db": billing_db.to_string_lossy(),
                    "usage_history_db": usage_db.to_string_lossy()
                },
                "operation": "syncMonthSnapshot",
                "billingMonth": "2026-12",
                "billingPayload": {
                    "snapshots": [{
                        "month": "2026-12",
                        "vendorId": "claude",
                        "tierId": "max",
                        "cycle": "monthly",
                        "accountCount": 1,
                        "unitPrice": 100.0,
                        "currency": "USD",
                        "included": true,
                        "autoDetected": false,
                        "updatedAt": "2026-12-25T10:00:00Z"
                    }]
                }
            },
            "credentials": {}
        })
        .to_string();
        let sync_resp = run_bytes(sync_req.as_bytes());
        assert_eq!(sync_resp.status, ResponseStatus::Success);
        assert_eq!(sync_resp.artifact.unwrap()["writtenCount"], 1);

        // 2. recordManualTopup (正数通过，负数拒绝)
        let topup_req = json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "billing",
            "timeouts": {"externalRequestSeconds": 5, "moduleSeconds": 30},
            "context": {
                "home": dir.to_string_lossy(),
                "paths": {"billing_ledger_db": billing_db.to_string_lossy()},
                "operation": "recordManualTopup",
                "billingPayload": {
                    "providerId": "deepseek",
                    "accountId": "deepseek_main",
                    "occurredAt": "2026-12-20T10:00:00+08:00",
                    "month": "2026-12",
                    "amount": 200.0,
                    "currency": "CNY",
                    "note": "官方充值"
                }
            },
            "credentials": {}
        })
        .to_string();
        let topup_resp = run_bytes(topup_req.as_bytes());
        assert_eq!(topup_resp.status, ResponseStatus::Success);
        assert_eq!(
            topup_resp.artifact.unwrap()["event"]["kind"],
            "manual_topup"
        );

        let bad_topup = json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "billing",
            "timeouts": {"externalRequestSeconds": 5, "moduleSeconds": 30},
            "context": {
                "home": dir.to_string_lossy(),
                "paths": {"billing_ledger_db": billing_db.to_string_lossy()},
                "operation": "recordManualTopup",
                "billingPayload": {
                    "providerId": "deepseek",
                    "accountId": "deepseek_main",
                    "occurredAt": "2026-12-20T10:00:00+08:00",
                    "month": "2026-12",
                    "amount": -10.0,
                    "currency": "CNY"
                }
            },
            "credentials": {}
        })
        .to_string();
        assert_eq!(
            run_bytes(bad_topup.as_bytes()).status,
            ResponseStatus::Error
        );

        // 3. queryMonthly (6 个月，12 月包含 claude $100*7.2=720 与 deepseek 充值流水)
        let query_req = json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "billing",
            "timeouts": {"externalRequestSeconds": 5, "moduleSeconds": 30},
            "context": {
                "home": dir.to_string_lossy(),
                "timezone": "Asia/Shanghai",
                "now": "2026-12-25T10:00:00+08:00",
                "months": 6,
                "paths": {
                    "billing_ledger_db": billing_db.to_string_lossy(),
                    "usage_history_db": usage_db.to_string_lossy()
                },
                "operation": "queryMonthly"
            },
            "credentials": {}
        })
        .to_string();
        let query_resp = run_bytes(query_req.as_bytes());
        assert_eq!(query_resp.status, ResponseStatus::Success);
        let artifact = query_resp.artifact.unwrap();
        assert_eq!(artifact["module"], "billing");
        assert_eq!(artifact["operation"], "queryMonthly");
        let months = artifact["months"].as_array().unwrap();
        assert_eq!(months.len(), 6);
        let dec = &months[5];
        assert_eq!(dec["month"], "2026-12");
        assert_eq!(dec["totalActualCny"], 720.0);
        let entries = dec["entries"].as_array().unwrap();
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0]["vendorId"], "claude");
        assert_eq!(entries[1]["vendorId"], "deepseek");
        assert_eq!(entries[1]["ledgerEvents"].as_array().unwrap().len(), 1);

        // 4. months 越界拦截
        let bad_months = json!({
            "schemaVersion": 1,
            "runId": "12345678-1234-4234-9234-123456789abc",
            "module": "billing",
            "timeouts": {"externalRequestSeconds": 5, "moduleSeconds": 30},
            "context": {"home": dir.to_string_lossy(), "months": 99},
            "credentials": {}
        })
        .to_string();
        assert_eq!(
            run_bytes(bad_months.as_bytes()).diagnostics[0].code,
            "BRIDGE_INVALID_REQUEST"
        );

        std::fs::remove_dir_all(&dir).ok();
    }
}
