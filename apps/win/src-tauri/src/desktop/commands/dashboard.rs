//! 看板 / 用量 / 导出 / 刷新相关 IPC 命令。

use crate::scheduler::SchedulerControl;
use crate::{paths, scheduler, settings};
use bruce_win_viewmodel::analytics::AnalyticsRange;
use tauri::Manager;

#[tauri::command]
pub(crate) fn get_dashboard(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    scheduler::cached_panel(&app)
}

#[tauri::command]
pub(crate) fn get_runtime_info(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    let root = paths::data_root();
    let panel = scheduler::cached_panel(&app)?;
    let artifact = scheduler::cached_artifact(&app);
    // 「模型计费」表所需: 今日总费用 (artifact totalCostUsd) 与按模型今日用量汇总
    let model_usage = artifact
        .as_ref()
        .map(crate::runtime_core::model_usage)
        .unwrap_or_default();
    let total_cost = artifact
        .as_ref()
        .and_then(|value| value.get("totalCostUsd"))
        .and_then(serde_json::Value::as_f64);
    let generated_at = artifact
        .as_ref()
        .and_then(|value| value.get("generatedAt"))
        .and_then(serde_json::Value::as_str)
        .map(str::to_owned);
    Ok(serde_json::json!({
        "version": app.package_info().version.to_string(),
        "dataRoot": root,
        "cacheRoot": paths::collector_cache_root(),
        "snapshotPath": root.join("snapshot.json"),
        "status": panel["runtime"],
        "diagnostics": panel["diagnostics"],
        "usage": panel["usage"],
        "totalCostUsd": total_cost,
        "modelUsage": model_usage,
        "generatedAt": generated_at,
        "localProbes": paths::probe_local_agents(&paths::home_root())
    }))
}

/// 清理用量缓存: 仅删除本应用快照 (与 mac「清理用量缓存」语义一致 —— 不动配置、
/// 凭证与账单统计); 随后请求一次刷新以重建快照。
#[tauri::command]
pub(crate) fn clear_snapshot_cache(app: tauri::AppHandle) -> Result<(), String> {
    // C251: 磁盘与内存必须一起清空，只删文件会让下一轮刷新继续以陈旧内存态为合并基线。
    app.state::<SchedulerControl>()
        .reset_snapshot(&paths::data_root())?;
    scheduler::publish(&app);
    app.state::<SchedulerControl>().request_manual_refresh();
    Ok(())
}

/// 导出账单 CSV: 列与 mac `billingReportCSV` 一致, UTF-8 BOM 前置 (Excel 识别中文),
/// 写入 `<dataRoot>/exports/` 并返回完整路径。Windows 侧不弹系统保存对话框 (见
/// design 05 §4.4 的适配取舍), 路径由界面回显。
#[tauri::command]
pub(crate) fn export_billing(
    app: tauri::AppHandle,
    path: Option<String>,
) -> Result<serde_json::Value, String> {
    let Some(artifact) = scheduler::cached_artifact(&app) else {
        return Err("暂无可导出的用量数据, 请先刷新".to_owned());
    };
    let csv = crate::runtime_core::billing_csv(&artifact)
        .ok_or_else(|| "暂无可导出的用量数据, 请先刷新".to_owned())?;
    let target = crate::runtime_core::resolve_export_path(
        &paths::data_root(),
        "Bruce-billing",
        "csv",
        path.as_deref(),
    )?;
    crate::runtime_core::write_export(&target, format!("\u{feff}{csv}").as_bytes())?;
    Ok(serde_json::json!({ "path": target }))
}

/// 设置页「测试线路」(C264): 经回环专用代理探测出口国家, 返回脱敏结论。
#[tauri::command]
pub(crate) async fn egress_test(country: String, port: u16) -> Result<serde_json::Value, String> {
    tauri::async_runtime::spawn_blocking(move || {
        crate::egress_probe::test_route_json(&country, port)
    })
    .await
    .map_err(|_| "EGRESS_TEST_JOIN_FAILED".to_owned())?
}

/// 设置页「请求日志」只读查询 (C264, design/14): 不启动全量刷新、不携带凭据。
#[tauri::command]
pub(crate) async fn get_request_log(
    start: i64,
    end: i64,
    page: u32,
    page_size: u32,
    agent_ids: Option<Vec<String>>,
    model: Option<String>,
) -> Result<serde_json::Value, String> {
    let home = paths::home_root().to_string_lossy().into_owned();
    let agents = agent_ids.unwrap_or_default();
    let query = crate::collector::RequestLogQuery {
        home: &home,
        start,
        end,
        // mac RequestLogQuery 的 page 为 0-based；不要抬高到 1。
        page,
        page_size: page_size.clamp(1, 200),
        agent_ids: &agents,
        model: model.as_deref(),
    };
    let request = crate::collector::build_request_log_request(&query)?;
    // 只读 SQLite 可能阻塞, 放到后台线程执行 (C109: 同步 command 不得占用主线程)。
    let response = tauri::async_runtime::spawn_blocking(move || {
        collector_bridge::run_request_panic_safe(request)
    })
    .await
    .map_err(|_| "REQUEST_LOG_JOIN_FAILED".to_owned())?;
    if response.status == collector_domain::ResponseStatus::Error {
        return Err(response
            .diagnostics
            .first()
            .map(|diagnostic| diagnostic.code.clone())
            .unwrap_or_else(|| "REQUEST_LOG_FAILED".to_owned()));
    }
    response
        .artifact
        .ok_or_else(|| "REQUEST_LOG_ARTIFACT_MISSING".to_owned())
}

/// 设置页「Agent 用量」工作台快照 (C070): 计算见 viewmodel `analytics` (mac golden 对拍)。
#[tauri::command]
pub(crate) fn get_usage_analytics(
    app: tauri::AppHandle,
    range: String,
) -> Result<bruce_win_viewmodel::analytics::AnalyticsSnapshot, String> {
    let range = AnalyticsRange::parse(&range).ok_or("UNKNOWN_RANGE")?;
    let settings = settings::load_settings(&paths::data_root());
    let artifact = scheduler::cached_artifact(&app);
    Ok(crate::runtime_core::usage_analytics(
        artifact.as_ref(),
        settings.usage_enabled,
        range,
    ))
}

/// 工作台「导出 CSV 账单」(mac `exportCSV`): 所选范围的归一模型; UTF-8 BOM 前置 (Excel)。
#[tauri::command]
pub(crate) fn export_workbench_csv(
    app: tauri::AppHandle,
    range: String,
    path: Option<String>,
) -> Result<serde_json::Value, String> {
    let snapshot = get_usage_analytics(app, range)?;
    let csv = crate::runtime_core::workbench_csv(&snapshot)
        .ok_or_else(|| "当前范围暂无模型用量明细, 请先刷新".to_owned())?;
    let target = crate::runtime_core::resolve_export_path(
        &paths::data_root(),
        "bruce_agent_usage",
        "csv",
        path.as_deref(),
    )?;
    crate::runtime_core::write_export(&target, format!("\u{feff}{csv}").as_bytes())?;
    Ok(serde_json::json!({ "path": target }))
}

/// 工作台「导出 JSON 明细」(mac `exportJSON`): 完整 artifact, 键排序缩进。
#[tauri::command]
pub(crate) fn export_workbench_json(
    app: tauri::AppHandle,
    path: Option<String>,
) -> Result<serde_json::Value, String> {
    let Some(artifact) = scheduler::cached_artifact(&app) else {
        return Err("当前暂无已缓存的 Agent 用量数据".to_owned());
    };
    let body =
        serde_json::to_vec_pretty(&artifact).map_err(|_| "EXPORT_WRITE_FAILED".to_owned())?;
    let target = crate::runtime_core::resolve_export_path(
        &paths::data_root(),
        "bruce_agent_usage_artifact",
        "json",
        path.as_deref(),
    )?;
    crate::runtime_core::write_export(&target, &body)?;
    Ok(serde_json::json!({ "path": target }))
}

/// 导出诊断报告: 脱敏单文件 JSON (mac 为 zip 包, Windows 侧不引入压缩依赖)。
#[tauri::command]
pub(crate) fn export_diagnostics(
    app: tauri::AppHandle,
    path: Option<String>,
) -> Result<serde_json::Value, String> {
    let panel = scheduler::cached_panel(&app)?;
    let report =
        crate::runtime_core::diagnostics_report(&app.package_info().version.to_string(), &panel);
    let target = crate::runtime_core::resolve_export_path(
        &paths::data_root(),
        "Bruce-diagnostics",
        "json",
        path.as_deref(),
    )?;
    let body = serde_json::to_vec_pretty(&report).map_err(|_| "EXPORT_WRITE_FAILED".to_owned())?;
    crate::runtime_core::write_export(&target, &body)?;
    Ok(serde_json::json!({ "path": target }))
}

#[tauri::command]
pub(crate) fn refresh_now(control: tauri::State<SchedulerControl>) {
    control.request_manual_refresh();
}

/// 订阅卡 Provider 定向刷新 (section ID 由后端归一为 provider, 未知一律拒绝)。
#[tauri::command]
pub(crate) fn refresh_subscription(
    app: tauri::AppHandle,
    section_id: String,
) -> Result<(), String> {
    scheduler::refresh_subscription(&app, &section_id)
}

/// C212: Agent 卡内刷新 —— 只做本机会话采集, 不查询订阅额度.
#[tauri::command]
pub(crate) fn refresh_agent_usage_local(app: tauri::AppHandle) -> Result<(), String> {
    scheduler::refresh_agent_usage_local(&app)
}
