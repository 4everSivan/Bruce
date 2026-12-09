//! 全局热键注册、替换与录制态挂起 / 恢复。

use super::state::ActivityState;
use super::window::show_dashboard;
use crate::runtime_core::{suspend_or_resume_hotkey, DashboardOpenSource, ToggleDecision};
use tauri::Manager;
use tauri_plugin_global_shortcut::GlobalShortcutExt;

/// Validate and stage the new global shortcut before replacing the old one.
pub(crate) fn register_hotkey(app: &tauri::AppHandle, hotkey: &str) -> Result<(), String> {
    if hotkey.is_empty() {
        return Ok(());
    }
    let parsed: tauri_plugin_global_shortcut::Shortcut =
        hotkey.parse().map_err(|_| "HOTKEY_INVALID".to_owned())?;
    app.global_shortcut()
        .on_shortcut(parsed, |app, _shortcut, event| {
            if event.state == tauri_plugin_global_shortcut::ShortcutState::Pressed {
                let is_visible = app
                    .get_webview_window("dashboard")
                    .and_then(|w| w.is_visible().ok())
                    .unwrap_or(false);
                let decision = app
                    .try_state::<ActivityState>()
                    .and_then(|s| {
                        s.0.lock()
                            .ok()
                            .map(|mut g| g.on_hotkey_pressed(std::time::Instant::now(), is_visible))
                    })
                    .unwrap_or(if is_visible {
                        ToggleDecision::Hide
                    } else {
                        ToggleDecision::Show
                    });
                match decision {
                    ToggleDecision::Show => show_dashboard(app, DashboardOpenSource::Hotkey, true),
                    ToggleDecision::Hide => {
                        if let Some(window) = app.get_webview_window("dashboard") {
                            let _ = window.hide();
                        }
                    }
                    ToggleDecision::Ignore => {}
                }
            }
        })
        .map_err(|_| "HOTKEY_REGISTER_FAILED".into())
}

/// 进入 / 退出热键录制态 (C099): 先翻转防误弹开关, 再真正注销 / 恢复已生效热键 ——
/// RegisterHotKey 会截走组合键, 只挂起回调时设置页仍录不到当前热键。
pub(crate) fn apply_hotkey_recording(
    app: &tauri::AppHandle,
    current: &mut String,
    recording: bool,
) -> Result<(), String> {
    let was_recording = app
        .try_state::<ActivityState>()
        .and_then(|s| {
            s.0.lock()
                .ok()
                .map(|mut g| g.set_recording_hotkey(recording))
        })
        .unwrap_or(false);
    let result = suspend_or_resume_hotkey(
        current,
        was_recording,
        recording,
        |key| register_hotkey(app, key),
        |key| {
            app.global_shortcut()
                .unregister(key)
                .map_err(|_| "HOTKEY_SUSPEND_FAILED".into())
        },
    );
    if result.is_err() && !recording {
        // 挂起时注销未成功 (热键仍在册) 则视为已恢复; 否则热键已失效, 清空登记,
        // 避免后续替换去注销一个不存在的注册。
        if app.global_shortcut().is_registered(current.as_str()) {
            return Ok(());
        }
        current.clear();
        return Err("HOTKEY_RESUME_FAILED".into());
    }
    result
}
