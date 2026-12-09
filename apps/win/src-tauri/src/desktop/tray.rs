//! 托盘图标、托盘菜单与托盘事件 (悬停预览 / 左键切换面板)。

use super::commands::settings::open_settings;
use super::state::{ActivityState, TrayBoundsState};
use super::window::{hide_preview, rect_to_bounds, show_dashboard, show_preview, toggle_dashboard};
use crate::runtime_core::{DashboardOpenSource, ToggleDecision};
use crate::scheduler::SchedulerControl;
use tauri::{
    menu::{Menu, MenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    Manager,
};

pub(crate) fn setup(app: &tauri::AppHandle) -> tauri::Result<()> {
    let show = MenuItem::with_id(app, "show", "显示看板", true, None::<&str>)?;
    let refresh = MenuItem::with_id(app, "refresh", "立即刷新", true, None::<&str>)?;
    let settings_item = MenuItem::with_id(app, "settings", "设置", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "退出 Bruce", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&show, &refresh, &settings_item, &quit])?;
    TrayIconBuilder::with_id("bruce")
        .icon(tauri::image::Image::from_bytes(include_bytes!(
            "../../icons/icon.png"
        ))?)
        .tooltip("Bruce")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "show" => toggle_dashboard(app),
            "refresh" => app.state::<SchedulerControl>().request_manual_refresh(),
            "settings" => open_settings(app.clone(), None),
            "quit" => app.exit(0),
            _ => {}
        })
        .on_tray_icon_event(move |tray, event| {
            let app = tray.app_handle();
            let tray_rect = match &event {
                TrayIconEvent::Click { rect, .. }
                | TrayIconEvent::DoubleClick { rect, .. }
                | TrayIconEvent::Enter { rect, .. }
                | TrayIconEvent::Move { rect, .. } => Some(rect),
                _ => None,
            };
            if let Some(rect) = tray_rect {
                let scale = app
                    .get_webview_window("dashboard")
                    .and_then(|w| w.primary_monitor().ok().flatten())
                    .map(|m| m.scale_factor())
                    .unwrap_or(1.0);
                let bounds = rect_to_bounds(rect, scale);
                if bounds.width > 0 && bounds.height > 0 {
                    if let Some(state) = app.try_state::<TrayBoundsState>() {
                        if let Ok(mut lock) = state.0.lock() {
                            *lock = Some(bounds);
                        }
                    }
                }
            }
            if matches!(
                &event,
                TrayIconEvent::Enter { .. } | TrayIconEvent::Move { .. }
            ) {
                show_preview(app);
            }
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                hide_preview(app);
                let is_visible = app
                    .get_webview_window("dashboard")
                    .and_then(|w| w.is_visible().ok())
                    .unwrap_or(false);
                let decision = app
                    .try_state::<ActivityState>()
                    .and_then(|s| {
                        s.0.lock().ok().map(|mut g| {
                            g.on_tray_left_click(std::time::Instant::now(), is_visible)
                        })
                    })
                    .unwrap_or(if is_visible {
                        ToggleDecision::Hide
                    } else {
                        ToggleDecision::Show
                    });
                match decision {
                    ToggleDecision::Show => show_dashboard(app, DashboardOpenSource::Tray, true),
                    ToggleDecision::Hide => {
                        if let Some(window) = app.get_webview_window("dashboard") {
                            let _ = window.hide();
                        }
                    }
                    ToggleDecision::Ignore => {}
                }
            }
        })
        .build(app)?;
    Ok(())
}
