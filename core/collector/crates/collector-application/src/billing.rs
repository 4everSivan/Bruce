#![deny(unsafe_code)]

//! 财务台账旁路写入与 Bridge `module = "billing"` 聚合协议编排 (T57, design/18 R4)。

use super::paths;
use super::{resolve_pricing_table, source_path, RunContext};
use collector_billing::{
    extract_balance_observations, query_monthly_report, BillingError, BillingStore,
    ManualTopupInput, MonthlyPlanSnapshot,
};
use collector_domain::{
    builtin_catalog, builtin_coding_plan_catalog_file, builtin_coding_plan_updated_at,
    builtin_updated_at, BridgeRequest, CatalogFile, CodingPlanCatalogFile, CollectionWindow,
    Diagnostic, LOCAL_BILLING_LEDGER_UNAVAILABLE,
};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

pub(crate) const BILLING_SCHEMA_VERSION: u8 = 1;
pub(crate) const BILLING_MODULE: &str = "billing";

/// R4.1: `agent-usage` / `quotaRetryOnly` 旁路记录所有 `kind == "balance"` 货币余额快照。
/// 写锁超时或不可写时仅附加一条 `category = "storage"` 非致命诊断，绝不阻断主快照产出。
pub(crate) fn persist_balance_observations(
    context: &RunContext<'_>,
    services: &[Value],
    diagnostics: &mut Vec<Diagnostic>,
) {
    let observations = extract_balance_observations(services, &context.window);
    if observations.is_empty() {
        return;
    }
    let Some(home) = context.request.context.get("home").and_then(Value::as_str) else {
        return;
    };
    let path = source_path(
        context,
        "billing_ledger_db",
        paths::resolve_billing_ledger_path(Path::new(home)),
    );
    let mut store = match BillingStore::open(&path) {
        Ok(store) => store,
        Err(error) => {
            diagnostics.push(Diagnostic::new(
                LOCAL_BILLING_LEDGER_UNAVAILABLE,
                "storage",
                "billing-ledger",
                format!("账单余额台账打开失败，已跳过本轮记账: {error}"),
                true,
            ));
            return;
        }
    };
    if let Err(error) = store.record_balance_observations(&observations) {
        diagnostics.push(Diagnostic::new(
            LOCAL_BILLING_LEDGER_UNAVAILABLE,
            "storage",
            "billing-ledger",
            format!("账单余额台账写入失败，已跳过本轮记账: {error}"),
            true,
        ));
    }
}

/// R4.2: 执行 Bridge `module = "billing"` 三项操作:
/// - `queryMonthly` (默认，只读)
/// - `syncMonthSnapshot` (写当前月套餐快照)
/// - `recordManualTopup` (写手动补录充值)
pub fn execute_billing_module(
    request: &BridgeRequest,
    generated_at: &str,
) -> Result<Value, Diagnostic> {
    let operation = request
        .context
        .get("operation")
        .and_then(Value::as_str)
        .unwrap_or("queryMonthly");

    match operation {
        "queryMonthly" => execute_query_monthly(request, generated_at),
        "syncMonthSnapshot" => execute_sync_month_snapshot(request, generated_at),
        "recordManualTopup" => execute_record_manual_topup(request, generated_at),
        other => Err(Diagnostic::new(
            "BRIDGE_INVALID_REQUEST",
            "protocol",
            "billing",
            format!("不支持的 billing operation: {other}"),
            false,
        )),
    }
}

fn execute_query_monthly(request: &BridgeRequest, generated_at: &str) -> Result<Value, Diagnostic> {
    let window = CollectionWindow::from_context(&request.context).map_err(|error| {
        Diagnostic::new(
            "BRIDGE_INVALID_REQUEST",
            "protocol",
            "billing",
            error.to_string(),
            false,
        )
    })?;
    let months = request
        .context
        .get("months")
        .and_then(Value::as_u64)
        .unwrap_or(6);
    if !(1..=12).contains(&months) {
        return Err(Diagnostic::new(
            "BRIDGE_INVALID_REQUEST",
            "protocol",
            "billing",
            "months 必须在 1 到 12 之间",
            false,
        ));
    }

    let (usage_history_path, billing_ledger_path) = resolve_billing_paths(request)?;
    let billing_store = BillingStore::open_read_only(&billing_ledger_path)
        .map_err(|error| billing_error_diagnostic("BILLING_LEDGER_READ_FAILED", error))?;

    let pricing_catalog_owned = resolve_pricing_catalog_file(request);
    let pricing_models = match pricing_catalog_owned.as_ref() {
        Some(file) => file.models.as_slice(),
        None => builtin_catalog(),
    };
    let pricing_table = resolve_pricing_table(request);

    let coding_plans_owned = resolve_coding_plan_catalog_file(request);
    let coding_plans = match coding_plans_owned.as_ref() {
        Some(plans) => plans,
        None => builtin_coding_plan_catalog_file(),
    };

    let anchor_date = window.now.with_timezone(&window.timezone).date_naive();
    let report = query_monthly_report(
        anchor_date,
        months as usize,
        pricing_models,
        &pricing_table,
        coding_plans,
        &usage_history_path,
        billing_store.as_ref(),
    )
    .map_err(|error| billing_error_diagnostic("BILLING_QUERY_FAILED", error))?;

    Ok(json!({
        "schemaVersion": BILLING_SCHEMA_VERSION,
        "module": BILLING_MODULE,
        "operation": "queryMonthly",
        "generatedAt": generated_at,
        "fxUsdCny": report.fx_usd_cny,
        "months": report.months,
    }))
}

fn execute_sync_month_snapshot(
    request: &BridgeRequest,
    generated_at: &str,
) -> Result<Value, Diagnostic> {
    let month = request
        .context
        .get("billingMonth")
        .and_then(Value::as_str)
        .ok_or_else(|| {
            Diagnostic::new(
                "BRIDGE_INVALID_REQUEST",
                "protocol",
                "billing",
                "syncMonthSnapshot 缺少 billingMonth",
                false,
            )
        })?;
    let payload = request
        .context
        .get("billingPayload")
        .and_then(Value::as_object)
        .ok_or_else(|| {
            Diagnostic::new(
                "BRIDGE_INVALID_REQUEST",
                "protocol",
                "billing",
                "syncMonthSnapshot 缺少 billingPayload 对象",
                false,
            )
        })?;
    let raw_snapshots = payload.get("snapshots").ok_or_else(|| {
        Diagnostic::new(
            "BRIDGE_INVALID_REQUEST",
            "protocol",
            "billing",
            "billingPayload 缺少 snapshots 数组",
            false,
        )
    })?;
    let snapshots: Vec<MonthlyPlanSnapshot> = serde_json::from_value(raw_snapshots.clone())
        .map_err(|error| {
            Diagnostic::new(
                "BRIDGE_INVALID_REQUEST",
                "protocol",
                "billing",
                format!("billingPayload.snapshots 格式无效: {error}"),
                false,
            )
        })?;

    let (_, billing_ledger_path) = resolve_billing_paths(request)?;
    let mut store = BillingStore::open(&billing_ledger_path)
        .map_err(|error| billing_error_diagnostic("BILLING_LEDGER_OPEN_FAILED", error))?;
    let written_count = store
        .sync_month_snapshots(month, &snapshots)
        .map_err(|error| billing_error_diagnostic("BILLING_SYNC_SNAPSHOT_FAILED", error))?;

    Ok(json!({
        "schemaVersion": BILLING_SCHEMA_VERSION,
        "module": BILLING_MODULE,
        "operation": "syncMonthSnapshot",
        "generatedAt": generated_at,
        "month": month,
        "writtenCount": written_count,
    }))
}

fn execute_record_manual_topup(
    request: &BridgeRequest,
    generated_at: &str,
) -> Result<Value, Diagnostic> {
    let payload = request.context.get("billingPayload").ok_or_else(|| {
        Diagnostic::new(
            "BRIDGE_INVALID_REQUEST",
            "protocol",
            "billing",
            "recordManualTopup 缺少 billingPayload",
            false,
        )
    })?;
    let input: ManualTopupInput = serde_json::from_value(payload.clone()).map_err(|error| {
        Diagnostic::new(
            "BRIDGE_INVALID_REQUEST",
            "protocol",
            "billing",
            format!("recordManualTopup billingPayload 格式无效: {error}"),
            false,
        )
    })?;

    let (_, billing_ledger_path) = resolve_billing_paths(request)?;
    let mut store = BillingStore::open(&billing_ledger_path)
        .map_err(|error| billing_error_diagnostic("BILLING_LEDGER_OPEN_FAILED", error))?;
    let event = store
        .record_manual_topup(&input)
        .map_err(|error| billing_error_diagnostic("BILLING_TOPUP_FAILED", error))?;

    Ok(json!({
        "schemaVersion": BILLING_SCHEMA_VERSION,
        "module": BILLING_MODULE,
        "operation": "recordManualTopup",
        "generatedAt": generated_at,
        "event": event,
    }))
}

fn resolve_billing_paths(request: &BridgeRequest) -> Result<(PathBuf, PathBuf), Diagnostic> {
    let path_override = |key: &str| {
        request
            .context
            .get("paths")
            .and_then(Value::as_object)
            .and_then(|map| map.get(key))
            .and_then(Value::as_str)
            .filter(|s| !s.trim().is_empty())
            .map(PathBuf::from)
    };
    let home = request
        .context
        .get("home")
        .and_then(Value::as_str)
        .filter(|s| !s.trim().is_empty())
        .map(Path::new);

    let usage_path = match (path_override("usage_history_db"), home) {
        (Some(path), _) => path,
        (None, Some(home)) => paths::resolve_usage_history_path(home),
        (None, None) => {
            return Err(Diagnostic::new(
                "BRIDGE_INVALID_REQUEST",
                "protocol",
                "billing",
                "billing 请求缺少 context.home 或 paths 覆盖",
                false,
            ));
        }
    };
    let billing_path = match (path_override("billing_ledger_db"), home) {
        (Some(path), _) => path,
        (None, Some(home)) => paths::resolve_billing_ledger_path(home),
        (None, None) => {
            return Err(Diagnostic::new(
                "BRIDGE_INVALID_REQUEST",
                "protocol",
                "billing",
                "billing 请求缺少 context.home 或 paths 覆盖",
                false,
            ));
        }
    };
    Ok((usage_path, billing_path))
}

fn resolve_pricing_catalog_file(request: &BridgeRequest) -> Option<CatalogFile> {
    let raw = request.context.get("pricingCatalog")?;
    let file: CatalogFile = serde_json::from_value(raw.clone()).ok()?;
    if file.validate().is_ok() && !file.is_older_than(builtin_updated_at()) {
        Some(file)
    } else {
        None
    }
}

fn resolve_coding_plan_catalog_file(request: &BridgeRequest) -> Option<CodingPlanCatalogFile> {
    let raw = request.context.get("codingPlans")?;
    let bytes = serde_json::to_vec(raw).ok()?;
    let file = CodingPlanCatalogFile::parse_and_validate(&bytes).ok()?;
    if !file.is_older_than(builtin_coding_plan_updated_at()) {
        Some(file)
    } else {
        None
    }
}

fn billing_error_diagnostic(code: &str, error: BillingError) -> Diagnostic {
    let (category, retryable) = match &error {
        BillingError::InvalidInput(_) => ("protocol", false),
        BillingError::UnsupportedSchemaVersion(_) => ("schema", false),
        _ => ("storage", true),
    };
    Diagnostic::new(code, category, "billing", error.to_string(), retryable)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::collect_agent_usage_with_dependencies;
    use collector_domain::{response_status, BridgeTimeouts, ResponseStatus};
    use collector_provider::{HttpClient, HttpRequest, HttpResponse, ProviderError};
    use serde_json::Map;

    struct StaticDeepSeekHttp;

    impl HttpClient for StaticDeepSeekHttp {
        fn send(
            &self,
            _request: HttpRequest,
            _cancellation: &collector_runtime::CancellationToken,
        ) -> Result<HttpResponse, ProviderError> {
            Ok(HttpResponse {
                status: 200,
                body: br#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"120.50","granted_balance":"0.00","topped_up_balance":"120.50"}]}"#.to_vec(),
            })
        }
    }

    /// T57 (R4.1): 余额台账不可写时仅附加非致命 storage 诊断，绝不阻断 agent-usage 主快照。
    #[test]
    fn unwritable_billing_ledger_degrades_without_failing_agent_usage() {
        let dir = std::env::temp_dir().join(format!(
            "bruce-app-billing-fault-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let blocker_dir = dir.join("unwritable-dir-as-db");
        std::fs::create_dir_all(&blocker_dir).unwrap();

        let mut context = Map::new();
        context.insert("home".into(), json!(dir.to_string_lossy()));
        context.insert("timezone".into(), json!("Asia/Shanghai"));
        context.insert("now".into(), json!("2026-12-25T10:00:00+08:00"));
        context.insert("capabilities".into(), json!(["externalQuotas"]));
        context.insert(
            "paths".into(),
            json!({ "billing_ledger_db": blocker_dir.to_string_lossy() }),
        );
        let mut credentials = Map::new();
        credentials.insert(
            "deepseekQuotaAccounts".into(),
            json!({"ds_main": {"display_name": "DeepSeek", "api_key": "sk-test-key"}}),
        );

        let request = BridgeRequest {
            schema_version: 1,
            run_id: "12345678-1234-4234-9234-123456789abc".to_owned(),
            module: "agent-usage".to_owned(),
            timeouts: BridgeTimeouts {
                external_request_seconds: 5.0,
                module_seconds: 30.0,
            },
            context,
            credentials,
        };

        let output = collect_agent_usage_with_dependencies(&request, &StaticDeepSeekHttp)
            .expect("unwritable billing ledger must not fail agent-usage");
        assert!(output.artifact["services"].as_array().unwrap().len() == 1);
        let billing_diag = output
            .diagnostics
            .iter()
            .find(|d| d.code == LOCAL_BILLING_LEDGER_UNAVAILABLE)
            .expect("must emit LOCAL_BILLING_LEDGER_UNAVAILABLE");
        assert_eq!(billing_diag.category, "storage");
        // 信息级诊断不把主快照降为 partial
        assert_eq!(
            response_status(true, &output.diagnostics),
            ResponseStatus::Success
        );

        std::fs::remove_dir_all(&dir).ok();
    }
}
