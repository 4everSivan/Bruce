//! 设置页、价卡目录、设置窗口与热键录制相关 IPC 命令。

use super::super::{hotkey, state};
use super::util::open_external_url;
use crate::runtime_core::replace_hotkey;
use crate::scheduler::SchedulerControl;
use crate::settings::AppSettings;
use crate::{paths, scheduler, settings};
use bruce_win_viewmodel::model_catalog;
use tauri::{Emitter, Manager};
use tauri_plugin_global_shortcut::GlobalShortcutExt;

/// 设置页「模型计费」的展示目录 (行集 / 显示名 / 厂商 / 单价), 供表格与校准弹窗消费;
/// 与采集端计费同源于 `pricing-catalog.json` (C108)。
#[tauri::command]
pub(crate) fn get_model_prices() -> serde_json::Value {
    model_catalog::as_json()
}

#[tauri::command]
pub(crate) fn get_pricing_catalog_state(
    manager: tauri::State<'_, crate::pricing_sync::PricingSyncManager>,
) -> crate::pricing_sync::PricingCatalogSummary {
    manager.summary()
}

#[tauri::command]
pub(crate) fn sync_pricing_catalog(
    app: tauri::AppHandle,
    manager: tauri::State<'_, crate::pricing_sync::PricingSyncManager>,
    manual: Option<bool>,
) {
    manager.sync(&app, manual.unwrap_or(true));
}

#[tauri::command]
pub(crate) fn restore_builtin_pricing_catalog(
    app: tauri::AppHandle,
    manager: tauri::State<'_, crate::pricing_sync::PricingSyncManager>,
) {
    manager.restore_builtin(&app);
}

#[tauri::command]
pub(crate) fn get_settings() -> AppSettings {
    settings::load_settings(&paths::data_root())
}

#[tauri::command]
pub(crate) fn save_settings_command(
    app: tauri::AppHandle,
    mut settings: AppSettings,
) -> Result<AppSettings, String> {
    settings::validate_settings(&settings)?;
    // 启用集合恒由 subscription_providers 派生 (C090 / 设计规则 22): 归一后落盘并回传,
    // 前端据此刷新本地缓存, 避免两处启用口径漂移。
    settings::sync_enabled_providers(&mut settings);
    // C251: 「读取基线 → 热键注册 → 落盘」必须作为整体串行，否则后台的
    // 更新检查 / 价卡同步并发写回时，任一方刚写的字段会被整份覆盖丢失。
    let root = paths::data_root();
    let previous = settings::with_settings_lock(|| -> Result<AppSettings, String> {
        let previous = settings::load_settings(&root);
        // C251: 界面回传的是它读到的整份设置; 后台独占字段一律以锁内磁盘值为准,
        // 迟到的旧副本 (如看板缓存) 不得把刚写入的同步/检查时间回滚。
        settings::keep_backend_owned_fields(&mut settings, &previous);
        let registered = app.state::<state::RegisteredHotkey>();
        let mut current = registered.0.lock().map_err(|_| "HOTKEY_LOCK_FAILED")?;
        // 录制态下旧热键处于注销状态: 先恢复登记, 替换流程才能按原语义注销旧键。
        let _ = hotkey::apply_hotkey_recording(&app, &mut current, false);
        replace_hotkey(
            &current,
            &settings.hotkey,
            |key| hotkey::register_hotkey(&app, key),
            |key| {
                app.global_shortcut()
                    .unregister(key)
                    .map_err(|_| "HOTKEY_UNREGISTER_FAILED".into())
            },
            || settings::save_settings_locked(&root, &settings),
        )?;
        *current = settings.hotkey.clone();
        Ok(previous)
    })?;
    let _ = app.emit("settings-updated", &settings);
    scheduler::publish(&app);
    // 设置即时生效 (C069): 只有采集输入变化才触发全量采集, 其余变更仅重新发布看板
    if settings::requires_collection(&previous, &settings) {
        app.state::<SchedulerControl>().request_manual_refresh();
    }
    Ok(settings)
}

/// 设置页引导链接统一出口 (C259): 仅允许 https，长度有界，交给系统浏览器。
#[tauri::command]
pub(crate) fn open_external_link(url: String) -> Result<(), String> {
    let trimmed = url.trim();
    if trimmed.len() > 2048 || !trimmed.to_ascii_lowercase().starts_with("https://") {
        return Err("INVALID_EXTERNAL_URL".to_owned());
    }
    open_external_url(trimmed)
}

/// 设置窗口接受的分类白名单 (与 settings-state.js CATEGORIES 对齐)。
const SETTINGS_PANES: &[&str] = &[
    "general",
    "agentUsage",
    "modelPricing",
    "subscription",
    "consent",
    "maintenance",
];

/// 打开设置窗口 (mac SettingsWindowController 单实例语义: 已存在则置前)。
/// 静态配置于 tauri.conf.json，随应用在主线程完成 WebView2 初始化并隐藏预备。
/// 若窗口因异常缺失，在主线程兜底创建并显式呈现。
/// `pane` (C262) 为可选的设置分类深链: 登记后由设置窗口取走并切换, 未知值忽略。
#[tauri::command]
pub(crate) fn open_settings(app: tauri::AppHandle, pane: Option<String>) {
    if let Some(pane) = pane.filter(|pane| SETTINGS_PANES.contains(&pane.as_str())) {
        if let Some(state) = app.try_state::<state::SettingsNavigationState>() {
            if let Ok(mut slot) = state.0.lock() {
                *slot = Some(pane);
            }
        }
    }
    if let Some(window) = app.get_webview_window("settings") {
        let _ = window.show();
        let _ = window.unminimize();
        let _ = window.set_focus();
        // 已常驻的窗口用事件即时消费; 未就绪时由设置页初始化时的 take 兜底。
        let _ = window.emit("settings-pane-requested", ());
        return;
    }
    let app_clone = app.clone();
    let _ = app.run_on_main_thread(move || {
        if let Ok(window) = tauri::WebviewWindowBuilder::new(
            &app_clone,
            "settings",
            tauri::WebviewUrl::App("settings.html".into()),
        )
        .title("Bruce 设置")
        .inner_size(1040.0, 680.0)
        .min_inner_size(980.0, 620.0)
        .resizable(true)
        .center()
        .build()
        {
            let _ = window.show();
            let _ = window.set_focus();
            let _ = window.emit("settings-pane-requested", ());
        }
    });
}

/// 取走一次待消费的设置分类深链 (C262): 读取即清空, 重复调用不会重复切换。
#[tauri::command]
pub(crate) fn take_pending_settings_pane(app: tauri::AppHandle) -> Option<String> {
    app.try_state::<state::SettingsNavigationState>()
        .and_then(|state| state.0.lock().ok().and_then(|mut slot| slot.take()))
}

/// 设置页热键录制态门控 (C099): 录制期间注销已生效热键, 设置页才能重新录到同一组合键;
/// 退出录制即恢复注册, 恢复失败回 `HOTKEY_RESUME_FAILED` 供前端提示。
#[tauri::command]
pub(crate) fn set_hotkey_recording(app: tauri::AppHandle, recording: bool) -> Result<(), String> {
    let registered = app.state::<state::RegisteredHotkey>();
    let mut current = registered.0.lock().map_err(|_| "HOTKEY_LOCK_FAILED")?;
    hotkey::apply_hotkey_recording(&app, &mut current, recording)
}

#[tauri::command]
pub(crate) fn quit_app(app: tauri::AppHandle) {
    app.exit(0);
}
