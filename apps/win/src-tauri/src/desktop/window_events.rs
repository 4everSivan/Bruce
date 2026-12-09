//! 窗口失焦 / 关闭事件分发 (预览卡、看板、设置窗口)。

use super::hotkey::apply_hotkey_recording;
use super::state::{ActivityState, RegisteredHotkey};
use crate::runtime_core::{window_action, UnfocusDecision, WindowAction};
use tauri::{Manager, WindowEvent};

pub(crate) fn handle(window: &tauri::Window, event: &WindowEvent) {
    let lost_focus = matches!(event, WindowEvent::Focused(false));
    let close = matches!(event, WindowEvent::CloseRequested { .. });
    match window_action(window.label(), lost_focus, close) {
        WindowAction::HidePreview => {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
            }
            let _ = window.hide();
        }
        WindowAction::HideDashboardAndPersist => {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
            }
            if lost_focus {
                let decision = window
                    .app_handle()
                    .try_state::<ActivityState>()
                    .and_then(|s| {
                        s.0.lock()
                            .ok()
                            .map(|mut g| g.on_dashboard_unfocus(std::time::Instant::now()))
                    })
                    .unwrap_or(UnfocusDecision::Hide);
                match decision {
                    UnfocusDecision::IgnoreTransientAndRefocus => {
                        let _ = window.set_focus();
                        return;
                    }
                    UnfocusDecision::AlreadyHidden => {
                        return;
                    }
                    UnfocusDecision::Hide => {}
                }
            } else if let Some(activity) = window.app_handle().try_state::<ActivityState>() {
                if let Ok(mut guard) = activity.0.lock() {
                    guard.record_explicit_hide();
                }
            }
            let _ = window.hide();
        }
        WindowAction::HideSettings => {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
            }
            // 录制中关闭设置窗口: 恢复被注销的已生效热键。
            let app = window.app_handle();
            if let Ok(mut current) = app.state::<RegisteredHotkey>().0.lock() {
                if let Err(error) = apply_hotkey_recording(app, &mut current, false) {
                    eprintln!("全局热键恢复失败: {error}");
                }
            }
            let _ = window.hide();
        }
        WindowAction::None => {}
    }
}
