//! 看板 / 预览卡 / 额度提示的几何计算与显隐控制。

use super::state::{ActivityState, TrayBoundsState};
use crate::paths;
use crate::runtime_core::{
    compute_dashboard_geometry, select_dashboard_placement, DashboardOpenSource, MonitorBounds,
    TrayIconBounds,
};
use crate::scheduler::SchedulerControl;
use crate::settings;
use crate::startup_diagnostics::{classify_dashboard_show, show_native_failure};
use tauri::{Emitter, Manager, PhysicalPosition, PhysicalSize};

pub(crate) fn rect_to_bounds(rect: &tauri::Rect, scale: f64) -> TrayIconBounds {
    let pos = rect.position.to_physical::<i32>(scale);
    let sz = rect.size.to_physical::<u32>(scale);
    TrayIconBounds {
        x: pos.x,
        y: pos.y,
        width: sz.width,
        height: sz.height,
    }
}

fn monitor_to_bounds(m: &tauri::Monitor) -> MonitorBounds {
    let scale = m.scale_factor();
    let pos = m.position();
    let size = m.size();
    let work = m.work_area();
    MonitorBounds {
        x: pos.x,
        y: pos.y,
        width: size.width,
        height: size.height,
        work_x: work.position.x,
        work_y: work.position.y,
        work_width: work.size.width,
        work_height: work.size.height,
        scale_factor: scale,
    }
}

/// 依据目标显示器物理工作区 (work_area) 与托盘/光标位置动态计算自适应尺寸并贴靠定位 (C016/C099):
/// 托盘唤出贴托盘, 热键唤出在光标所在屏弹出 (托盘不在该屏时按该屏任务栏角落贴靠)。
fn apply_dashboard_geometry(
    window: &tauri::WebviewWindow,
    tray_bounds: Option<&TrayIconBounds>,
    source: DashboardOpenSource,
) {
    let cursor = window
        .cursor_position()
        .ok()
        .map(|pos| (pos.x.round() as i32, pos.y.round() as i32));
    let (placed_monitor, tray_anchor) = match window.available_monitors() {
        Ok(monitors) => {
            let bounds: Vec<MonitorBounds> = monitors.iter().map(monitor_to_bounds).collect();
            let placement = select_dashboard_placement(&bounds, tray_bounds, cursor, source);
            (
                placement
                    .monitor_index
                    .and_then(|idx| monitors.into_iter().nth(idx)),
                placement.tray_anchor,
            )
        }
        Err(_) => (None, tray_bounds.copied()),
    };
    let target_monitor = placed_monitor
        .or_else(|| window.current_monitor().ok().flatten())
        .or_else(|| window.primary_monitor().ok().flatten());

    if let Some(m) = target_monitor {
        let monitor_bounds = monitor_to_bounds(&m);
        let geom = compute_dashboard_geometry(&monitor_bounds, tray_anchor.as_ref());
        let _ = window.set_size(PhysicalSize::new(geom.width, geom.height));
        let _ = window.set_position(PhysicalPosition::new(geom.x, geom.y));
    }
}

fn apply_preview_geometry(window: &tauri::WebviewWindow, tray_bounds: Option<&TrayIconBounds>) {
    let target_monitor = window
        .current_monitor()
        .ok()
        .flatten()
        .or_else(|| window.primary_monitor().ok().flatten());

    if let Some(m) = target_monitor {
        let monitor_bounds = monitor_to_bounds(&m);
        let geom = crate::runtime_core::compute_preview_geometry(&monitor_bounds, tray_bounds);
        let _ = window.set_size(PhysicalSize::new(geom.width, geom.height));
        let _ = window.set_position(PhysicalPosition::new(geom.x, geom.y));
    }
}

pub(crate) fn show_preview(app: &tauri::AppHandle) {
    // 互斥保障: 若主面板已打开，则不弹出微缩预览卡
    if let Some(dashboard) = app.get_webview_window("dashboard") {
        if dashboard.is_visible().unwrap_or(false) {
            return;
        }
    }
    let Some(preview_window) = app.get_webview_window("preview") else {
        return;
    };
    // C115: 托盘 Move 事件随指针移动连续触发; 预览卡已显示时直接返回,
    // 不再逐次读取 settings.json 并重复 set_size / set_position / show / always_on_top。
    if preview_window.is_visible().unwrap_or(false) {
        return;
    }

    let settings = settings::load_settings(&paths::data_root());
    if !settings.tray_hover_preview {
        return;
    }

    let tray_bounds = app
        .try_state::<TrayBoundsState>()
        .and_then(|s| s.0.lock().ok().and_then(|guard| *guard));
    apply_preview_geometry(&preview_window, tray_bounds.as_ref());
    let _ = preview_window.show();
    let _ = preview_window.set_always_on_top(true);
}

pub(crate) fn hide_preview(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("preview") {
        let _ = window.hide();
    }
}

fn apply_quota_alert_geometry(
    window: &tauri::WebviewWindow,
    tray_bounds: Option<&TrayIconBounds>,
    height: f64,
) {
    let target_monitor = window
        .current_monitor()
        .ok()
        .flatten()
        .or_else(|| window.primary_monitor().ok().flatten());

    if let Some(m) = target_monitor {
        let monitor_bounds = monitor_to_bounds(&m);
        let geom = crate::runtime_core::compute_preview_geometry_custom(
            &monitor_bounds,
            tray_bounds,
            280.0,
            height,
        );
        let _ = window.set_size(PhysicalSize::new(geom.width, geom.height));
        let _ = window.set_position(PhysicalPosition::new(geom.x, geom.y));
    }
}

pub(crate) fn show_quota_alert(app: &tauri::AppHandle, alerts: &[crate::alerts::QuotaAlert]) {
    let Some(window) = app.get_webview_window("quota-alert") else {
        return;
    };
    let theme = crate::settings::load_settings(&crate::paths::data_root()).theme;
    #[derive(serde::Serialize, Clone)]
    struct QuotaAlertPayload<'a> {
        alerts: &'a [crate::alerts::QuotaAlert],
        theme: String,
    }
    let _ = window.emit("quota-alert-data", QuotaAlertPayload { alerts, theme });
    let tray_bounds = app
        .try_state::<TrayBoundsState>()
        .and_then(|s| s.0.lock().ok().and_then(|guard| *guard));
    let height = if alerts.len() > 1 { 76.0 } else { 54.0 };
    apply_quota_alert_geometry(&window, tray_bounds.as_ref(), height);
    let _ = window.show();
    let _ = window.set_always_on_top(true);
}

pub(crate) fn hide_quota_alert(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("quota-alert") {
        let _ = window.hide();
    }
}

/// `refresh`: 是否顺带请求一次手动刷新。用户唤出恒为 true; 启动呈现为 false ——
/// 调度器首轮采集紧随其后, 再排一次手动唤醒会让同一轮扫描重复一次。
pub(crate) fn show_dashboard(app: &tauri::AppHandle, source: DashboardOpenSource, refresh: bool) {
    hide_preview(app);
    hide_quota_alert(app);
    let Some(window) = app.get_webview_window("dashboard") else {
        if let Some(stage) = classify_dashboard_show(false, false) {
            show_native_failure(stage);
        }
        return;
    };

    let tray_bounds = app
        .try_state::<TrayBoundsState>()
        .and_then(|s| s.0.lock().ok().and_then(|guard| *guard));
    apply_dashboard_geometry(&window, tray_bounds.as_ref(), source);
    let _ = window.unminimize();
    if window.show().is_err() {
        if let Some(stage) = classify_dashboard_show(true, false) {
            show_native_failure(stage);
        }
        return;
    }
    let _ = window.set_always_on_top(true);
    // Foreground activation is subject to Windows policy and is nonfatal
    // after the dashboard itself has been shown.
    let _ = window.set_focus();
    let _ = window.emit("dashboard-show-transition", ());
    if refresh {
        // 打开面板立即出新数据 (常驻周期之外的手动唤醒通道, C007)。
        app.state::<SchedulerControl>().request_manual_refresh();
    }
}

/// 统一唤出入口 (C149): 先记录「用户显式唤出」再显示面板 —— 180ms 瞬态失焦保护
/// 依赖 `record_shown`, 漏记会让面板在焦点切换时被立刻收起。
/// 托盘菜单、预览卡展开、启动呈现与第二次启动唤出都必须走这里。
pub(crate) fn reveal_dashboard(app: &tauri::AppHandle, source: DashboardOpenSource, refresh: bool) {
    if let Some(activity) = app.try_state::<ActivityState>() {
        if let Ok(mut guard) = activity.0.lock() {
            guard.record_shown(std::time::Instant::now());
        }
    }
    show_dashboard(app, source, refresh);
}

pub(crate) fn toggle_dashboard(app: &tauri::AppHandle) {
    hide_preview(app);
    if let Some(window) = app.get_webview_window("dashboard") {
        if window.is_visible().unwrap_or(false) {
            if let Some(activity) = app.try_state::<ActivityState>() {
                if let Ok(mut guard) = activity.0.lock() {
                    guard.record_explicit_hide();
                }
            }
            let _ = window.hide();
        } else {
            // 仅托盘菜单「显示看板」调用: 菜单弹在托盘处, 面板随托盘定位
            reveal_dashboard(app, DashboardOpenSource::Tray, true);
        }
    }
}
