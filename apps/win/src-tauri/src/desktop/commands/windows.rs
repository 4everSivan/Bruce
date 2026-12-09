//! 看板 / 预览卡 / 额度提示窗口的显隐 IPC 命令。

use super::super::state::ActivityState;
use super::super::window::{hide_preview, hide_quota_alert, reveal_dashboard};
use crate::runtime_core::DashboardOpenSource;
use tauri::Manager;

#[tauri::command]
pub(crate) fn hide_dashboard(app: tauri::AppHandle) {
    if let Some(activity) = app.try_state::<ActivityState>() {
        if let Ok(mut guard) = activity.0.lock() {
            guard.record_explicit_hide();
        }
    }
    if let Some(window) = app.get_webview_window("dashboard") {
        let _ = window.hide();
    }
    hide_preview(&app);
}

#[tauri::command]
pub(crate) fn hide_preview_window(app: tauri::AppHandle) -> Result<(), String> {
    hide_preview(&app);
    Ok(())
}

#[tauri::command]
pub(crate) fn expand_dashboard(app: tauri::AppHandle) -> Result<(), String> {
    hide_preview(&app);
    hide_quota_alert(&app);
    if let Some(window) = app.get_webview_window("settings") {
        let _ = window.hide();
    }
    reveal_dashboard(&app, DashboardOpenSource::Tray, true);
    Ok(())
}

#[tauri::command]
pub(crate) fn hide_quota_alert_window(app: tauri::AppHandle) -> Result<(), String> {
    hide_quota_alert(&app);
    Ok(())
}

#[tauri::command]
pub(crate) fn show_dashboard_from_alert(app: tauri::AppHandle) -> Result<(), String> {
    hide_quota_alert(&app);
    reveal_dashboard(&app, DashboardOpenSource::Tray, true);
    Ok(())
}
