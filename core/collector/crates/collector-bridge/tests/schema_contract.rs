//! C266: Bridge / policy JSON Schema 与实现白名单的契约校准。
//!
//! 校验器不引入 JSON Schema 运行时依赖：这里锁定“实现实际接受/产生的字段必须出现在
//! schema 中”的关键集合，防止 schema 再次与桥接实现漂移。

use collector_bridge::ALLOWED_CREDENTIAL_FIELDS;
use serde_json::Value;

fn schema(name: &str) -> Value {
    let path = format!("{}/../../schemas/{name}", env!("CARGO_MANIFEST_DIR"));
    let body = std::fs::read_to_string(&path).expect("schema 文件应存在");
    serde_json::from_str(&body).expect("schema 必须是合法 JSON")
}

fn strings(value: &Value) -> Vec<String> {
    value
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_owned)
        .collect()
}

#[test]
fn request_schema_covers_bridge_modules_context_and_credentials() {
    let request = schema("request-v1.schema.json");
    let modules = strings(&request["properties"]["module"]["enum"]);
    assert!(modules.contains(&"agent-usage".to_owned()));
    assert!(
        modules.contains(&"request-log".to_owned()),
        "request-log 模块必须可表达"
    );
    assert!(
        modules.contains(&"billing".to_owned()),
        "billing 模块必须可表达"
    );

    let context = request["properties"]["context"]["properties"]
        .as_object()
        .expect("context properties");
    for field in [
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
        "operation",
        "start",
        "end",
        "agentIds",
        "model",
        "status",
        "page",
        "pageSize",
        "months",
        "codingPlans",
        "billingMonth",
        "billingPayload",
    ] {
        assert!(
            context.contains_key(field),
            "request context 缺字段 {field}"
        );
    }

    let credentials = request["properties"]["credentials"]["$ref"]
        .as_str()
        .and_then(|reference| reference.strip_prefix("#/$defs/"))
        .and_then(|name| request["$defs"][name]["properties"].as_object())
        .expect("credentials $defs");
    for field in ALLOWED_CREDENTIAL_FIELDS {
        assert!(
            credentials.contains_key(*field),
            "request credentials 缺白名单字段 {field}"
        );
    }
    assert!(ALLOWED_CREDENTIAL_FIELDS.contains(&"codebuddyQuotaAccounts"));
    let codebuddy = request["$defs"]["codebuddyQuotaAccount"]["properties"]
        .as_object()
        .expect("codebuddyQuotaAccount properties");
    for field in [
        "display_name",
        "access_token",
        "uid",
        "domain",
        "access_expires_at",
        "refresh_expires_at",
        "enterprise_id",
        "accept_language",
    ] {
        assert!(
            codebuddy.contains_key(field),
            "codebuddyQuotaAccount 缺字段 {field}"
        );
    }
    // quotaAccounts 不再只允许 display_name（真实账号携带 api_key / token 等）。
    assert_eq!(
        request["$defs"]["quotaAccounts"]["additionalProperties"]["additionalProperties"],
        Value::Bool(true)
    );
}

#[test]
fn request_log_artifact_schema_locks_stats_and_provider_fields() {
    let artifact = schema("artifacts/request-log-v1.schema.json");
    assert_eq!(artifact["properties"]["module"]["const"], "request-log");
    let summary = artifact["properties"]["summary"]["properties"]
        .as_object()
        .expect("request-log summary properties");
    for field in [
        "tokens",
        "costUsd",
        "avgTokens",
        "pricedRequestCount",
        "unpricedRequestCount",
    ] {
        assert!(
            summary.contains_key(field),
            "request-log summary schema 缺字段 {field}"
        );
    }
    let stats = artifact["properties"]["stats"]["properties"]
        .as_object()
        .expect("request-log stats properties");
    assert!(stats.contains_key("providers") && stats.contains_key("models"));
    let entry = artifact["$defs"]["entry"]["properties"]
        .as_object()
        .expect("request-log entry properties");
    assert!(
        entry.contains_key("providerId"),
        "request-log entries schema 缺 providerId"
    );
    let provider = artifact["$defs"]["providerStatRow"]["properties"]
        .as_object()
        .expect("providerStatRow properties");
    for field in [
        "agentId",
        "providerId",
        "requestCount",
        "tokens",
        "costUsd",
        "pricedRequestCount",
        "unpricedRequestCount",
        "cacheReadTokens",
        "cacheableInputTokens",
        "speedOutputTokens",
        "speedLatencyMs",
        "nativeFirstTokenMedianMs",
        "nativeFirstTokenSampleCount",
        "estimatedFirstTokenMedianMs",
        "estimatedFirstTokenSampleCount",
    ] {
        assert!(
            provider.contains_key(field),
            "providerStatRow schema 缺字段 {field}"
        );
    }
    let model = artifact["$defs"]["modelStatRow"]["properties"]
        .as_object()
        .expect("modelStatRow properties");
    assert!(model.contains_key("model"));
    for field in provider
        .keys()
        .filter(|field| *field != "agentId" && *field != "providerId")
    {
        assert!(
            model.contains_key(field),
            "modelStatRow schema 缺字段 {field}"
        );
    }
}

#[test]
fn response_schema_includes_runtime_diagnostics() {
    let response = schema("response-v1.schema.json");
    let categories = strings(&response["$defs"]["diagnostic"]["properties"]["category"]["enum"]);
    for category in [
        "protocol",
        "security",
        "collector",
        "schema",
        "auth",
        "network",
        "storage",
        "runtime",
        "internal",
    ] {
        assert!(
            categories.contains(&category.to_owned()),
            "诊断分类缺 {category}"
        );
    }
}

#[test]
fn policy_schemas_cover_alert_decide() {
    let request = schema("policy-request-v1.schema.json");
    let cases = request["oneOf"].as_array().expect("policy request oneOf");
    assert!(
        cases
            .iter()
            .any(|case| { case["properties"]["operation"]["const"] == "alertDecide" }),
        "policy-request 缺 alertDecide"
    );
    for operation in [
        "pricingValidate",
        "codingPlansValidate",
        "codingPlanResolveTier",
        "vendorAttributeModel",
        "updateDecide",
    ] {
        assert!(
            cases
                .iter()
                .any(|case| { case["properties"]["operation"]["const"] == operation }),
            "policy-request 缺 {operation}"
        );
    }

    let response = schema("policy-response-v1.schema.json");
    let operations = strings(&response["properties"]["operation"]["enum"]);
    for operation in [
        "alertDecide",
        "pricingValidate",
        "codingPlansValidate",
        "codingPlanResolveTier",
        "vendorAttributeModel",
        "updateDecide",
    ] {
        assert!(operations.contains(&operation.to_owned()));
    }
    let results = response["properties"]["result"]["oneOf"]
        .as_array()
        .expect("policy response result oneOf");
    assert!(
        results.iter().any(|case| {
            case["required"].as_array().is_some_and(|required| {
                strings(&Value::Array(required.clone()))
                    == ["state".to_owned(), "events".to_owned()]
            })
        }),
        "policy-response 缺 alertDecide {{state, events}}"
    );
    assert!(
        results.iter().any(|case| {
            case["required"].as_array().is_some_and(|required| {
                strings(&Value::Array(required.clone()))
                    == [
                        "accepted".to_owned(),
                        "updatedAt".to_owned(),
                        "modelCount".to_owned(),
                        "code".to_owned(),
                        "message".to_owned(),
                    ]
            })
        }),
        "policy-response 缺 pricingValidate 结果"
    );
    assert!(
        results.iter().any(|case| {
            case["required"].as_array().is_some_and(|required| {
                strings(&Value::Array(required.clone()))
                    == [
                        "trustworthy".to_owned(),
                        "decision".to_owned(),
                        "clearSkip".to_owned(),
                        "clearSkipOnCatchup".to_owned(),
                    ]
            })
        }),
        "policy-response 缺 updateDecide 结果"
    );
}
