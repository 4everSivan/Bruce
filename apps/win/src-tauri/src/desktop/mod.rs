//! Windows 桌面壳装配: 子模块声明、托盘/热键/调度初始化与 Tauri Builder 入口。

mod commands;
mod hotkey;
mod state;
mod tray;
mod window;
mod window_events;

pub(crate) use window::show_quota_alert;

use crate::paths;
use crate::runtime_core::DashboardOpenSource;
use crate::scheduler;
use crate::scheduler::SchedulerControl;
use crate::settings;
use crate::software_update::desktop_impl::UpdateState;
use crate::startup_diagnostics::{initialization_failure, show_native_failure};
use tauri::Manager;

// MARK: - 入口

pub fn run() {
    let result = tauri::Builder::default()
        // 单实例必须最先注册 (插件文档要求): 托盘常驻应用再次启动时唤出既有面板,
        // 而不是再起一个无声无窗口的进程 (C149)。
        .plugin(tauri_plugin_single_instance::init(|app, _argv, _cwd| {
            window::reveal_dashboard(app, DashboardOpenSource::Tray, true);
        }))
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        // 导出文件的系统保存对话框 (C033): 与 mac NSSavePanel 等价
        .plugin(tauri_plugin_dialog::init())
        // 应用内软件更新 (T11): latest.json 检查 + minisign 验签 + NSIS 静默安装
        .plugin(tauri_plugin_updater::Builder::new().build())
        .setup(move |app| {
            // C252: 旧版明文凭据在启动时原地迁移为 DPAPI 密文 (非 Windows 为 no-op)。
            let _ = crate::credentials::migrate_plaintext_credentials(&paths::data_root());
            // 调度控制状态 (托盘菜单/命令/热键共享)。
            let control = SchedulerControl::new();
            if let Ok(mut state) = control.snapshot.lock() {
                *state = crate::runtime_core::SnapshotState::load(&paths::data_root());
            }
            app.manage(control);
            app.manage(state::RegisteredHotkey::default());
            app.manage(state::TrayBoundsState::default());
            app.manage(state::ActivityState::default());
            app.manage(state::SettingsNavigationState::default());
            // 软件更新状态机 + 自动检查 (启动 30 秒后首查, 每 24 小时一次)。
            app.manage(UpdateState::default());
            crate::software_update::desktop_impl::spawn_auto_check(app.handle().clone());
            // 模型价格表防倒退检查与状态管理 (T21)
            crate::pricing_sync::init_pricing_catalog(&crate::pricing_sync::pricing_catalog_path());
            app.manage(crate::pricing_sync::PricingSyncManager::new());
            crate::pricing_sync::start_auto_sync_timer(app.handle().clone());
            // 后台调度器 (常驻周期采集 + 退避 + Toast)。
            // 全局热键 (设置可配)。
            let hotkey = settings::load_settings(&paths::data_root()).hotkey;
            if let Err(error) = hotkey::register_hotkey(app.handle(), &hotkey) {
                eprintln!("全局热键注册失败: {error}");
            } else if let Ok(mut registered) = app.state::<state::RegisteredHotkey>().0.lock() {
                *registered = hotkey;
            }

            tray::setup(app.handle())?;
            // C264: 睡眠唤醒通知 (Windows); 60s 去重由调度循环处理。
            crate::power_events::start(app.handle().clone());
            scheduler::spawn(app.handle().clone());
            // C149 / T22: 首次安装或尚未完成向导时直接打开设置窗承载欢迎向导遮罩;
            // 已完成向导或存量老用户升级则保持双击启动直接呈现看板面板。
            let initial_settings = settings::load_settings(&paths::data_root());
            if settings::should_present_welcome(&initial_settings) {
                commands::settings::open_settings(app.handle().clone(), None);
            } else {
                window::reveal_dashboard(app.handle(), DashboardOpenSource::Tray, false);
            }
            Ok(())
        })
        .on_window_event(window_events::handle)
        .invoke_handler(tauri::generate_handler![
            commands::dashboard::get_dashboard,
            commands::dashboard::get_runtime_info,
            commands::dashboard::clear_snapshot_cache,
            commands::dashboard::export_billing,
            commands::dashboard::export_diagnostics,
            commands::dashboard::get_usage_analytics,
            commands::dashboard::get_request_log,
            commands::dashboard::egress_test,
            commands::dashboard::export_workbench_csv,
            commands::dashboard::export_workbench_json,
            commands::settings::get_model_prices,
            commands::credentials::get_credential_accounts,
            commands::credentials::get_credential_rejections,
            commands::credentials::remove_credential_account,
            commands::credentials::save_credential_account,
            commands::credentials::rename_credential_account,
            commands::credentials::codex_device_start,
            commands::credentials::codex_device_poll,
            commands::credentials::open_verification_page,
            commands::credentials::codex_import_discovered,
            commands::credentials::codex_discovery_sources,
            commands::credentials::claude_local_status,
            commands::credentials::import_claude_from_local,
            commands::credentials::grok_local_status,
            commands::credentials::import_grok_from_local,
            commands::credentials::grok_bot_login_start,
            commands::credentials::grok_bot_login_poll,
            commands::credentials::grok_bot_login_cancel,
            commands::settings::get_settings,
            commands::settings::save_settings_command,
            commands::credentials::credential_allowlist,
            commands::credentials::verify_subscription,
            commands::credentials::remove_provider_credentials,
            commands::credentials::ccswitch_status,
            commands::credentials::import_volcengine_from_ccswitch,
            commands::stepfun::stepfun_web_login_open,
            commands::stepfun::stepfun_web_login_action,
            commands::stepfun::stepfun_web_login_poll,
            commands::stepfun::stepfun_web_login_clear_session,
            commands::stepfun::stepfun_web_login_close,
            commands::dashboard::refresh_now,
            commands::dashboard::refresh_subscription,
            commands::dashboard::refresh_agent_usage_local,
            commands::settings::open_settings,
            commands::settings::take_pending_settings_pane,
            commands::windows::hide_dashboard,
            commands::windows::hide_preview_window,
            commands::windows::hide_quota_alert_window,
            commands::windows::show_dashboard_from_alert,
            commands::windows::expand_dashboard,
            commands::settings::set_hotkey_recording,
            commands::settings::quit_app,
            commands::settings::open_external_link,
            crate::software_update::desktop_impl::update_state,
            crate::software_update::desktop_impl::update_check,
            crate::software_update::desktop_impl::update_download,
            crate::software_update::desktop_impl::update_install,
            crate::software_update::desktop_impl::update_cancel,
            crate::software_update::desktop_impl::update_dismiss_ready,
            crate::software_update::desktop_impl::update_skip,
            crate::software_update::desktop_impl::update_unskip,
            crate::software_update::desktop_impl::open_release_page,
            commands::settings::get_pricing_catalog_state,
            commands::settings::sync_pricing_catalog,
            commands::settings::restore_builtin_pricing_catalog
        ])
        .run(tauri::generate_context!());
    if let Some(stage) = initialization_failure(&result) {
        // Do not surface framework error text: it may include paths or other
        // machine-specific details. This native prompt remains available if
        // Tauri never created a WebView or tray window.
        show_native_failure(stage);
        std::process::exit(1);
    }
}
