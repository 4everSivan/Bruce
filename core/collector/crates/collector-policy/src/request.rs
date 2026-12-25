//! 策略入口的 JSON 契约 (`schemas/policy-request-v1` / `policy-response-v1`, T14)。
//!
//! mac 经静态库 `collector-policy-ffi` 的 C ABI 进程内调用 (T16; T14 的 collector
//! `policy` 子命令已随之退役): 字节进、JSON 信封出。入口只收
//! artifact 的 `services` 与时间、间隔等纯数据: 顶层与操作字段按白名单拒绝未知字段,
//! 任意层级出现凭据形态的键 (token / secret / password / apiKey / cookie / authorization /
//! credential / oauth / *QuotaAccounts) 一律拒绝; 错误以结构化诊断返回, panic 也被收敛
//! 为诊断, 不越过入口。

use std::collections::BTreeSet;

use serde::Deserialize;
use serde_json::{json, Map, Value};

use crate::alerts::{decide, AlertState};
use crate::coding_plans::{
    attribute_model, resolve_plan_tier, validate_catalog as validate_coding_plan_catalog,
    CodingPlanCatalogDecision,
};
use crate::pricing::{validate_catalog, CatalogDecision};
use crate::quota::{annotate_services, merge, plan, provider_of_id, PlanInput, QuotaRunPolicy};
use crate::refresh::{
    backoff_seconds, boundary_delay, boundary_ids, boundary_vec, DEFAULT_BOUNDARY_SLACK_SECS,
};
use crate::update::{
    compare_semver, is_manifest_trustworthy, should_clear_skipped_on_catchup, skip_decision,
    SkipDecision,
};

pub const POLICY_SCHEMA_VERSION: u64 = 1;
/// 请求上限: 与采集请求同为 4 MiB (正常请求只含 services, 约数 KB)。
pub const MAX_POLICY_REQUEST_BYTES: usize = 4 * 1024 * 1024;

const OPERATIONS: [&str; 14] = [
    "quotaPlan",
    "quotaMerge",
    "quotaAnnotate",
    "boundaryIds",
    "boundaryWake",
    "backoff",
    "alertDecide",
    "pricingValidate",
    "codingPlansValidate",
    "codingPlanResolveTier",
    "vendorAttributeModel",
    "updateDecide",
    "updateCatchup",
    "providerOfId",
];

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct PlanRequest {
    now: String,
    #[serde(default)]
    previous_services: Option<Vec<Value>>,
    #[serde(default)]
    enabled_providers: Option<Vec<String>>,
    interval_seconds: i64,
    force_refresh: bool,
    bypass_cooldown: bool,
    suppress_external_quotas: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct MergeRequest {
    now: String,
    #[serde(default)]
    previous_services: Option<Vec<Value>>,
    current_services: Vec<Value>,
    policy: QuotaRunPolicy,
    interval_seconds: i64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct AnnotateRequest {
    now: String,
    /// 定向合并前的上一份 services (C237): 供瞬态出口退避计数按 ID 继承; 缺省视为无。
    #[serde(default)]
    previous_services: Option<Vec<Value>>,
    services: Vec<Value>,
    service_ids: BTreeSet<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct BoundaryIdsRequest {
    services: Vec<Value>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct BoundaryWakeRequest {
    interval: f64,
    boundaries: Vec<i64>,
    /// epoch 秒, 可含小数 (与 mac Date 精度一致)。
    now: f64,
    #[serde(default = "default_boundary_slack")]
    slack: f64,
    #[serde(default)]
    consumed: Vec<i64>,
}

fn default_boundary_slack() -> f64 {
    DEFAULT_BOUNDARY_SLACK_SECS
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct BackoffRequest {
    retry_count: u32,
    rate_limited: bool,
    base: f64,
    max: f64,
    rate_limit: f64,
    #[serde(default)]
    jitter_fraction: f64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct AlertDecideRequest {
    now_ms: i64,
    deliverable: bool,
    services: Vec<Value>,
    #[serde(default)]
    previous_state: Option<AlertState>,
    #[serde(default)]
    active_keys: Option<Vec<String>>,
}

/// C263: 价卡校验/防降级 (远端清单 ↔ 内置基线)。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct PricingValidateRequest {
    catalog: Value,
    /// 缺省取 domain 内置基线; 显式注入便于测试与双端对拍。
    #[serde(default)]
    builtin_updated_at: Option<String>,
}

/// T56: Coding Plan 目录校验/防降级 (远端清单 ↔ 内置基线)。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct CodingPlansValidateRequest {
    catalog: Value,
    #[serde(default)]
    builtin_updated_at: Option<String>,
}

/// T56: Coding Plan 档位自动识别 (R2.2)。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct CodingPlanResolveTierRequest {
    vendor_id: String,
    #[serde(default)]
    plan: Option<String>,
    #[serde(default)]
    catalog: Option<Value>,
}

/// T56: 声明式模型/Agent 归因匹配 (R2.1)。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct VendorAttributeModelRequest {
    #[serde(default)]
    agent_id: Option<String>,
    model: String,
    #[serde(default)]
    active_vendor_ids: Vec<String>,
    #[serde(default)]
    coding_plans: Option<Value>,
    #[serde(default)]
    pricing_catalog: Option<Value>,
}

/// C263: 软件更新纯决策 (清单可信 / 跳过恢复 / 本地追平)。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct UpdateDecideRequest {
    offered_version: String,
    manifest_version: String,
    download_url: String,
    #[serde(default)]
    skipped_version: Option<String>,
    #[serde(default)]
    local_version: Option<String>,
}

/// C268: 启动时清理已追平的跳过版本 (本地版本 >= 跳过版本)。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct UpdateCatchupRequest {
    local_version: String,
    #[serde(default)]
    skipped_version: Option<String>,
}

/// C268: service / section ID 归一为 provider rawValue。
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct ProviderOfIdRequest {
    id: String,
}

struct Failure {
    code: &'static str,
    message: String,
}

impl Failure {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

/// 处理一次策略请求, 总是返回 policy-response-v1 信封 (不 panic)。
pub fn handle_request(input: &[u8]) -> Value {
    let (operation, outcome) = match validate_envelope(input) {
        Err(failure) => (None, Err(failure)),
        Ok((operation, fields)) => {
            let outcome =
                std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| run(&operation, fields)))
                    .unwrap_or_else(|_| {
                        Err(Failure::new(
                            "POLICY_INTERNAL_PANIC",
                            "策略计算内部错误 (已捕获 panic)",
                        ))
                    });
            (Some(operation), outcome)
        }
    };
    match outcome {
        Ok(result) => json!({
            "schemaVersion": POLICY_SCHEMA_VERSION,
            "status": "success",
            "operation": operation,
            "result": result,
            "diagnostics": [],
        }),
        Err(failure) => json!({
            "schemaVersion": POLICY_SCHEMA_VERSION,
            "status": "error",
            "operation": operation,
            "result": null,
            "diagnostics": [{"code": failure.code, "message": failure.message}],
        }),
    }
}

/// 信封校验: 大小、JSON、凭据键、schema 版本与操作名; 返回操作名与其余字段。
fn validate_envelope(input: &[u8]) -> Result<(String, Value), Failure> {
    if input.len() > MAX_POLICY_REQUEST_BYTES {
        return Err(Failure::new(
            "POLICY_INPUT_TOO_LARGE",
            "策略请求超过 4 MiB 上限",
        ));
    }
    let request: Value = serde_json::from_slice(input)
        .map_err(|_| Failure::new("POLICY_INVALID_JSON", "策略请求不是有效 JSON"))?;
    let Value::Object(mut fields) = request else {
        return Err(Failure::new(
            "POLICY_INVALID_REQUEST",
            "策略请求必须是 JSON 对象",
        ));
    };
    if let Some(key) = credential_key_in_object(&fields) {
        return Err(Failure::new(
            "POLICY_CREDENTIAL_FIELD_REJECTED",
            format!("策略入口不接收凭据: 拒绝字段 {key}"),
        ));
    }
    if fields
        .remove("schemaVersion")
        .as_ref()
        .and_then(Value::as_u64)
        != Some(POLICY_SCHEMA_VERSION)
    {
        return Err(Failure::new(
            "POLICY_UNSUPPORTED_SCHEMA",
            "不支持的策略请求 schema 版本",
        ));
    }
    match fields.remove("operation") {
        Some(Value::String(name)) if OPERATIONS.contains(&name.as_str()) => {
            Ok((name, Value::Object(fields)))
        }
        _ => Err(Failure::new(
            "POLICY_UNKNOWN_OPERATION",
            "operation 必须是 quotaPlan / quotaMerge / quotaAnnotate / boundaryIds / boundaryWake / backoff / alertDecide / pricingValidate / updateDecide",
        )),
    }
}

fn run(operation: &str, fields: Value) -> Result<Value, Failure> {
    match operation {
        "quotaPlan" => {
            let request: PlanRequest = parse(fields)?;
            let previous = request
                .previous_services
                .map(|services| json!({"services": services}));
            let policy = plan(&PlanInput {
                previous: previous.as_ref(),
                enabled_providers: request.enabled_providers.as_deref(),
                now_ms: now_ms(&request.now)?,
                interval_secs: request.interval_seconds,
                force_refresh: request.force_refresh,
                bypass_cooldown: request.bypass_cooldown,
                suppress_external_quotas: request.suppress_external_quotas,
            });
            Ok(json!({"policy": policy}))
        }
        "quotaMerge" => {
            let request: MergeRequest = parse(fields)?;
            let previous = request
                .previous_services
                .map(|services| json!({"services": services}));
            let merged = merge(
                previous.as_ref(),
                &json!({"services": request.current_services}),
                &request.policy,
                now_ms(&request.now)?,
                request.interval_seconds,
            );
            Ok(json!({"services": merged["services"]}))
        }
        "quotaAnnotate" => {
            let request: AnnotateRequest = parse(fields)?;
            let mut artifact = json!({"services": request.services});
            let previous = request
                .previous_services
                .map(|services| json!({"services": services}));
            annotate_services(
                &mut artifact,
                previous.as_ref(),
                &request.service_ids,
                now_ms(&request.now)?,
            );
            Ok(json!({"services": artifact["services"]}))
        }
        "boundaryIds" => {
            let request: BoundaryIdsRequest = parse(fields)?;
            Ok(json!({"boundaries": boundary_ids(&request.services)}))
        }
        "boundaryWake" => {
            let request: BoundaryWakeRequest = parse(fields)?;
            let mut consumed: BTreeSet<i64> = request.consumed.into_iter().collect();
            let delay = boundary_delay(
                request.interval,
                &request.boundaries,
                request.now,
                request.slack,
                &mut consumed,
            );
            Ok(json!({"delay": delay, "consumed": boundary_vec(&consumed)}))
        }
        "backoff" => {
            let request: BackoffRequest = parse(fields)?;
            Ok(json!({
                "seconds": backoff_seconds(
                    request.retry_count,
                    request.rate_limited,
                    request.base,
                    request.max,
                    request.rate_limit,
                    request.jitter_fraction,
                )
            }))
        }
        "alertDecide" => {
            let request: AlertDecideRequest = parse(fields)?;
            let active_keys: Option<BTreeSet<String>> =
                request.active_keys.map(|keys| keys.into_iter().collect());
            let (state, events) = decide(
                &request.services,
                request.previous_state,
                request.deliverable,
                active_keys.as_ref(),
                request.now_ms,
            );
            Ok(json!({"state": state, "events": events}))
        }
        "pricingValidate" => {
            let request: PricingValidateRequest = parse(fields)?;
            let baseline = request
                .builtin_updated_at
                .unwrap_or_else(|| collector_domain::pricing::builtin_updated_at().to_owned());
            Ok(pricing_decision_json(validate_catalog(
                &request.catalog,
                &baseline,
            )))
        }
        "codingPlansValidate" => {
            let request: CodingPlansValidateRequest = parse(fields)?;
            let baseline = request.builtin_updated_at.unwrap_or_else(|| {
                collector_domain::coding_plans::builtin_coding_plan_updated_at().to_owned()
            });
            Ok(coding_plan_decision_json(validate_coding_plan_catalog(
                &request.catalog,
                &baseline,
            )))
        }
        "codingPlanResolveTier" => {
            let request: CodingPlanResolveTierRequest = parse(fields)?;
            let parsed_catalog = match request.catalog {
                Some(raw) => {
                    let bytes = serde_json::to_vec(&raw).map_err(|error| {
                        Failure::new(
                            "POLICY_INVALID_REQUEST",
                            format!("codingPlanResolveTier.catalog 无效: {error}"),
                        )
                    })?;
                    Some(
                        collector_domain::coding_plans::CodingPlanCatalogFile::parse_and_validate(
                            &bytes,
                        )
                        .map_err(|error| {
                            Failure::new(
                                "POLICY_INVALID_REQUEST",
                                format!("codingPlanResolveTier.catalog 校验失败: {error}"),
                            )
                        })?,
                    )
                }
                None => None,
            };
            let catalog = parsed_catalog.as_ref().unwrap_or_else(|| {
                collector_domain::coding_plans::builtin_coding_plan_catalog_file()
            });
            let resolved = resolve_plan_tier(catalog, &request.vendor_id, request.plan.as_deref());
            Ok(json!({
                "matched": resolved.matched,
                "vendorId": resolved.vendor_id,
                "tierId": resolved.tier_id,
                "tierName": resolved.tier_name,
                "autoDetected": resolved.auto_detected,
            }))
        }
        "vendorAttributeModel" => {
            let request: VendorAttributeModelRequest = parse(fields)?;
            let parsed_plans = match request.coding_plans {
                Some(raw) => {
                    let bytes = serde_json::to_vec(&raw).map_err(|error| {
                        Failure::new(
                            "POLICY_INVALID_REQUEST",
                            format!("vendorAttributeModel.codingPlans 无效: {error}"),
                        )
                    })?;
                    Some(
                        collector_domain::coding_plans::CodingPlanCatalogFile::parse_and_validate(
                            &bytes,
                        )
                        .map_err(|error| {
                            Failure::new(
                                "POLICY_INVALID_REQUEST",
                                format!("vendorAttributeModel.codingPlans 校验失败: {error}"),
                            )
                        })?,
                    )
                }
                None => None,
            };
            let parsed_pricing = match request.pricing_catalog {
                Some(raw) => {
                    let bytes = serde_json::to_vec(&raw).map_err(|error| {
                        Failure::new(
                            "POLICY_INVALID_REQUEST",
                            format!("vendorAttributeModel.pricingCatalog 无效: {error}"),
                        )
                    })?;
                    Some(
                        collector_domain::pricing::CatalogFile::parse_and_validate(&bytes)
                            .map_err(|error| {
                                Failure::new(
                                    "POLICY_INVALID_REQUEST",
                                    format!(
                                        "vendorAttributeModel.pricingCatalog 校验失败: {error}"
                                    ),
                                )
                            })?,
                    )
                }
                None => None,
            };
            let active_ids: BTreeSet<String> = request.active_vendor_ids.into_iter().collect();
            let attributed = attribute_model(
                request.agent_id.as_deref(),
                &request.model,
                &active_ids,
                parsed_plans.as_ref(),
                parsed_pricing.as_ref(),
            );
            Ok(json!({
                "vendorId": attributed.vendor_id,
                "matchedBy": attributed.matched_by,
            }))
        }
        "updateDecide" => {
            let request: UpdateDecideRequest = parse(fields)?;
            let clear_skip_on_catchup = request.local_version.as_deref().is_some_and(|local| {
                should_clear_skipped_on_catchup(local, request.skipped_version.as_deref())
            });
            let newer_than_local = request.local_version.as_deref().map(|local| {
                compare_semver(&request.offered_version, local) == std::cmp::Ordering::Greater
            });
            let decision =
                if is_manifest_trustworthy(&request.manifest_version, &request.download_url)
                    && request.offered_version == request.manifest_version
                {
                    match skip_decision(
                        &request.offered_version,
                        request.skipped_version.as_deref(),
                    ) {
                        SkipDecision::Ignore => json!({
                            "trustworthy": true,
                            "decision": "ignore",
                            "clearSkip": false,
                            "clearSkipOnCatchup": clear_skip_on_catchup,
                            "newerThanLocal": newer_than_local,
                        }),
                        SkipDecision::Offer { clear_skip } => json!({
                            "trustworthy": true,
                            "decision": "offer",
                            "clearSkip": clear_skip,
                            "clearSkipOnCatchup": clear_skip_on_catchup,
                            "newerThanLocal": newer_than_local,
                        }),
                    }
                } else {
                    json!({
                        "trustworthy": false,
                        "decision": "reject",
                        "clearSkip": false,
                        "clearSkipOnCatchup": clear_skip_on_catchup,
                        "newerThanLocal": newer_than_local,
                    })
                };
            Ok(decision)
        }
        "updateCatchup" => {
            let request: UpdateCatchupRequest = parse(fields)?;
            Ok(json!({
                "shouldClear": should_clear_skipped_on_catchup(
                    &request.local_version,
                    request.skipped_version.as_deref(),
                ),
            }))
        }
        "providerOfId" => {
            let request: ProviderOfIdRequest = parse(fields)?;
            Ok(json!({"provider": provider_of_id(&request.id)}))
        }
        _ => Err(Failure::new("POLICY_UNKNOWN_OPERATION", "未知的策略操作")),
    }
}

fn pricing_decision_json(decision: CatalogDecision) -> Value {
    match decision {
        CatalogDecision::Accept {
            updated_at,
            model_count,
        } => json!({
            "accepted": true,
            "updatedAt": updated_at,
            "modelCount": model_count,
            "code": null,
            "message": null,
        }),
        CatalogDecision::Reject { code, message } => json!({
            "accepted": false,
            "updatedAt": null,
            "modelCount": null,
            "code": code,
            "message": message,
        }),
    }
}

fn coding_plan_decision_json(decision: CodingPlanCatalogDecision) -> Value {
    match decision {
        CodingPlanCatalogDecision::Accept {
            updated_at,
            vendor_count,
        } => json!({
            "accepted": true,
            "updatedAt": updated_at,
            "vendorCount": vendor_count,
            "code": null,
            "message": null,
        }),
        CodingPlanCatalogDecision::Reject { code, message } => json!({
            "accepted": false,
            "updatedAt": null,
            "vendorCount": null,
            "code": code,
            "message": message,
        }),
    }
}

fn parse<T: for<'de> Deserialize<'de>>(fields: Value) -> Result<T, Failure> {
    serde_json::from_value(fields).map_err(|error| {
        Failure::new(
            "POLICY_INVALID_REQUEST",
            format!("策略请求字段无效: {error}"),
        )
    })
}

fn now_ms(text: &str) -> Result<i64, Failure> {
    collector_domain::parse_rfc3339_utc(text)
        .map(|time| time.timestamp_millis())
        .ok_or_else(|| Failure::new("POLICY_INVALID_TIME", "now 必须是 RFC 3339 时间"))
}

/// 凭据形态的键: 去掉非字母数字并小写后含凭据标记, 或为 `*QuotaAccounts` 凭据白名单键。
fn is_credential_key(key: &str) -> bool {
    const MARKERS: [&str; 8] = [
        "token",
        "secret",
        "password",
        "apikey",
        "cookie",
        "authorization",
        "credential",
        "oauth",
    ];
    let normalized: String = key
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|c| c.to_ascii_lowercase())
        .collect();
    MARKERS.iter().any(|marker| normalized.contains(marker))
        || normalized.ends_with("quotaaccounts")
}

fn credential_key_in_object(object: &Map<String, Value>) -> Option<String> {
    object.iter().find_map(|(key, value)| {
        if is_credential_key(key) {
            Some(key.clone())
        } else {
            credential_key(value)
        }
    })
}

fn credential_key(value: &Value) -> Option<String> {
    match value {
        Value::Object(object) => credential_key_in_object(object),
        Value::Array(items) => items.iter().find_map(credential_key),
        _ => None,
    }
}
