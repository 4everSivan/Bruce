//! 凭据账号、Codex / Claude / Grok 登录与订阅验证相关 IPC 命令。

use super::util::{off_main_thread, open_external_url, open_external_url_on_main_thread};
use crate::scheduler::SchedulerControl;
use crate::{credentials, paths};
use tauri::Manager;

#[tauri::command]
pub(crate) fn credential_allowlist() -> Vec<String> {
    collector_bridge::ALLOWED_CREDENTIAL_FIELDS
        .iter()
        .map(|field| (*field).to_owned())
        .collect()
}

#[tauri::command]
pub(crate) fn get_credential_accounts() -> Vec<serde_json::Value> {
    let root = paths::data_root();
    // C278: 加载凭据列表前清理旧 StepFun 网页登录令牌记录, 不触碰其他 Provider。
    let _ = credentials::purge_legacy_stepfun_accounts(&root);
    credentials::credential_accounts(&root)
}

/// 被读取侧丢弃的账号原因 (C092): 只回字段 / 账号 ID / 原因文案, 不含凭据值。
#[tauri::command]
pub(crate) fn get_credential_rejections() -> Vec<serde_json::Value> {
    credentials::credential_rejections(&paths::data_root())
}

#[tauri::command]
pub(crate) fn remove_credential_account(
    app: tauri::AppHandle,
    field: String,
    account_id: String,
) -> Result<(), String> {
    credentials::remove_credential_account(&paths::data_root(), &field, &account_id)?;
    app.state::<SchedulerControl>().request_manual_refresh();
    Ok(())
}

#[tauri::command]
pub(crate) fn save_credential_account(
    app: tauri::AppHandle,
    field: String,
    account_id: String,
    payload: serde_json::Value,
) -> Result<(), String> {
    credentials::save_credential_account(&paths::data_root(), &field, &account_id, &payload)?;
    app.state::<SchedulerControl>().request_manual_refresh();
    Ok(())
}

/// 重命名账号 (T18): 只改 display_name, 成功后触发定向刷新。
#[tauri::command]
pub(crate) fn rename_credential_account(
    app: tauri::AppHandle,
    field: String,
    account_id: String,
    display_name: String,
) -> Result<(), String> {
    credentials::rename_credential_account(
        &paths::data_root(),
        &field,
        &account_id,
        &display_name,
    )?;
    app.state::<SchedulerControl>().request_manual_refresh();
    Ok(())
}

/// Codex 设备码登录第一步 (C084 / 设计规则 23): 申请设备码并尝试打开官方验证页。
/// 只由用户在设置页点击触发。打不开浏览器不算致命 —— 前端仍展示 user_code 与地址。
#[tauri::command]
pub(crate) async fn codex_device_start(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    let authorization = off_main_thread(credentials::codex_device_start)
        .await?
        .map_err(|e| e.message())?;
    let browser_opened =
        open_external_url_on_main_thread(&app, credentials::CODEX_VERIFICATION_URL).await;
    Ok(serde_json::json!({
        "deviceAuthId": authorization.device_auth_id,
        "userCode": authorization.user_code,
        "verificationUrl": credentials::CODEX_VERIFICATION_URL,
        "intervalSeconds": authorization.interval_secs,
        "expiresInSeconds": authorization.expires_in_secs,
        "browserOpened": browser_opened,
    }))
}

/// Codex 设备码登录第二步: 单次轮询 (前端按 interval 驱动, 便于呈现等待 / 完成阶段)。
/// 授权完成后在同一次调用里换码、写账号并请求定向刷新; 任一步失败 fail-closed, 不写半成品。
#[tauri::command]
pub(crate) async fn codex_device_poll(
    app: tauri::AppHandle,
    device_auth_id: String,
    user_code: String,
    issued_at_millis: i64,
    expires_in_seconds: u64,
) -> Result<serde_json::Value, String> {
    off_main_thread(move || {
        codex_device_poll_blocking(
            &app,
            device_auth_id,
            user_code,
            issued_at_millis,
            expires_in_seconds,
        )
    })
    .await?
}

/// 单次轮询 + 授权后换码落库 (均为阻塞 HTTP / 磁盘), 只在 `off_main_thread` 内调用。
fn codex_device_poll_blocking(
    app: &tauri::AppHandle,
    device_auth_id: String,
    user_code: String,
    issued_at_millis: i64,
    expires_in_seconds: u64,
) -> Result<serde_json::Value, String> {
    let elapsed = chrono::Utc::now().timestamp_millis() - issued_at_millis;
    if elapsed >= (expires_in_seconds as i64) * 1000 {
        return Ok(serde_json::json!({"status": "expired"}));
    }
    let authorization = credentials::CodexDeviceAuthorization {
        device_auth_id,
        user_code,
        interval_secs: 0,
        expires_in_secs: expires_in_seconds,
    };
    match credentials::codex_device_poll_once(&authorization).map_err(|e| e.message())? {
        credentials::CodexPollOutcome::Pending => Ok(serde_json::json!({"status": "pending"})),
        credentials::CodexPollOutcome::Authorized(grant) => {
            let account =
                credentials::codex_device_exchange(&grant, chrono::Utc::now().timestamp())
                    .map_err(|e| e.message())?;
            credentials::save_credential_account(
                &paths::data_root(),
                "codexQuotaAccounts",
                &account.account_id,
                &account.to_payload(),
            )?;
            app.state::<SchedulerControl>().request_manual_refresh();
            Ok(serde_json::json!({
                "status": "authorized",
                "accountId": account.account_id,
                "email": account.email,
            }))
        }
    }
}

/// 重新打开 Codex 验证页 (C084)。
#[tauri::command]
pub(crate) fn open_verification_page() -> Result<(), String> {
    open_external_url(credentials::CODEX_VERIFICATION_URL)
}

/// 只读发现本机 Codex 账号 (C084): 读 CLI 与 CC Switch 文件, 只写元数据、不导入令牌。
#[tauri::command]
pub(crate) fn codex_import_discovered(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    let added = credentials::import_codex_discovered(&paths::data_root(), &paths::home_root())?;
    if added > 0 {
        app.state::<SchedulerControl>().request_manual_refresh();
    }
    Ok(serde_json::json!({"added": added}))
}

/// 两个 Codex 发现来源文件是否存在 (设置页按钮显隐)。
#[tauri::command]
pub(crate) fn codex_discovery_sources() -> serde_json::Value {
    let (cli_auth, cc_switch) = credentials::codex_discovery_sources(&paths::home_root());
    serde_json::json!({"cliAuth": cli_auth, "ccSwitch": cc_switch})
}

/// 本机 Claude CLI 登录态只读探测 (C075, 设置页状态文案): 返回状态与已存账号数。
#[tauri::command]
pub(crate) fn claude_local_status() -> serde_json::Value {
    let home = paths::home_root();
    let status = credentials::local_claude_status(&home, chrono::Utc::now().timestamp_millis());
    let stored = credentials::load_credentials(&paths::data_root())
        .get("claudeQuotaAccounts")
        .and_then(serde_json::Value::as_object)
        .map(|accounts| accounts.len())
        .unwrap_or(0);
    serde_json::json!({"status": status.as_str(), "storedAccountCount": stored})
}

/// 读取本机 Claude 登录态并保存为 `claude-cli` 账号 (C075): 只读外部文件, 不回写。
#[tauri::command]
pub(crate) fn import_claude_from_local(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    let status = credentials::follow_local_claude(&paths::data_root(), &paths::home_root())?;
    if status != credentials::ClaudeLocalStatus::NotFound {
        app.state::<SchedulerControl>().request_manual_refresh();
    }
    Ok(serde_json::json!({"status": status.as_str()}))
}

/// 本机 Grok CLI 登录态只读探测 (C085, 设置页状态文案): 返回状态与已存账号数。
#[tauri::command]
pub(crate) fn grok_local_status() -> serde_json::Value {
    let home = paths::home_root();
    let status = credentials::local_grok_status(&home, chrono::Utc::now().timestamp_millis());
    let stored = credentials::load_credentials(&paths::data_root())
        .get("grokQuotaAccounts")
        .and_then(serde_json::Value::as_object)
        .map(|accounts| accounts.len())
        .unwrap_or(0);
    serde_json::json!({"status": status.as_str(), "storedAccountCount": stored})
}

/// 读取本机 Grok 登录态并保存为 `grok-cli` 账号 (C085): 只读外部文件, 不回写。
#[tauri::command]
pub(crate) fn import_grok_from_local(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    let status = credentials::follow_local_grok(&paths::data_root(), &paths::home_root())?;
    if status != credentials::GrokLocalStatus::NotFound {
        app.state::<SchedulerControl>().request_manual_refresh();
    }
    Ok(serde_json::json!({"status": status.as_str()}))
}

/// Grok Bot 独立 PKCE 登录第一步 (T40 / design/02 规则 18): 在后端内存生成 PKCE
/// `verifier` (绝不返回给前端 JS), 拼装登录页 URL 并尝试通过系统默认浏览器打开。
#[tauri::command]
pub(crate) async fn grok_bot_login_start(
    app: tauri::AppHandle,
) -> Result<serde_json::Value, String> {
    let started = credentials::grok_bot_login_start(chrono::Utc::now().timestamp());
    let browser_opened = open_external_url_on_main_thread(&app, started.login_url.clone()).await;
    Ok(serde_json::json!({
        "loginId": started.login_id,
        "loginUrl": started.login_url,
        "intervalSeconds": started.interval_secs,
        "expiresInSeconds": started.expires_in_secs,
        "browserOpened": browser_opened,
    }))
}

/// Grok Bot 独立 PKCE 登录第二步 (T40): 单次轮询 (前端按 interval 驱动)。
/// 阻塞 HTTP 与磁盘写入全部置于 `off_main_thread`, 授权完成后写入 `grokBotQuotaAccounts`。
#[tauri::command]
pub(crate) async fn grok_bot_login_poll(
    app: tauri::AppHandle,
    login_id: String,
) -> Result<serde_json::Value, String> {
    off_main_thread(move || grok_bot_login_poll_blocking(&app, login_id)).await?
}

/// 单次 PKCE 轮询 + 落库 (均为阻塞 HTTP / 磁盘), 只在 `off_main_thread` 内调用。
fn grok_bot_login_poll_blocking(
    app: &tauri::AppHandle,
    login_id: String,
) -> Result<serde_json::Value, String> {
    match credentials::grok_bot_login_poll_once(&login_id, chrono::Utc::now().timestamp())
        .map_err(|e| e.message())?
    {
        credentials::GrokBotPollOutcome::Pending => Ok(serde_json::json!({"status": "pending"})),
        credentials::GrokBotPollOutcome::Expired => Ok(serde_json::json!({"status": "expired"})),
        credentials::GrokBotPollOutcome::Authorized(account) => {
            credentials::save_credential_account(
                &paths::data_root(),
                "grokBotQuotaAccounts",
                &account.account_id,
                &account.to_payload(),
            )?;
            app.state::<SchedulerControl>().request_manual_refresh();
            Ok(serde_json::json!({
                "status": "authorized",
                "accountId": account.account_id,
            }))
        }
    }
}

/// 取消进行中的 Grok Bot PKCE 登录会话并清理后端内存中的 `verifier`。
#[tauri::command]
pub(crate) fn grok_bot_login_cancel(login_id: String) {
    credentials::grok_bot_login_cancel(&login_id);
}

/// 订阅 Provider 验证 (C082): 结构校验口径与写入路径一致, 返回
/// `{status, reason}`; 前端据此落 `subscriptionProviders` 的验证状态。
/// DeepSeek 在结构校验通过后追加一次真实试查 (C083)。
/// Claude 无已存凭据时按本机 CLI 只读跟随判定 (C091)。
#[tauri::command]
pub(crate) async fn verify_subscription(provider: String) -> serde_json::Value {
    let verified = off_main_thread(move || {
        credentials::verify_subscription_following_local(
            &paths::data_root(),
            &paths::home_root(),
            &provider,
            chrono::Utc::now().timestamp_millis(),
        )
    })
    .await;
    match verified {
        Ok(result) => serde_json::json!({"status": result.status, "reason": result.reason}),
        Err(_) => serde_json::json!({"status": "failed", "reason": "验证任务异常中止, 请重试"}),
    }
}

/// 移除服务 (C089): 一次性删除该 Provider 的全部凭据; 失败时一个都不删。
#[tauri::command]
pub(crate) fn remove_provider_credentials(
    app: tauri::AppHandle,
    provider: String,
) -> Result<(), String> {
    credentials::remove_provider_credentials(&paths::data_root(), &provider)?;
    app.state::<SchedulerControl>().request_manual_refresh();
    Ok(())
}

/// CC Switch 库是否可用 (C083): 决定火山引擎对话框是否显示「从 CC Switch 导入」。
#[tauri::command]
pub(crate) fn ccswitch_status() -> serde_json::Value {
    serde_json::json!({
        "available": credentials::ccswitch_database_path(&paths::home_root()).is_some()
    })
}

/// 从 CC Switch 只读导入火山引擎 AK/SK 并保存 (C083); 不修改外部库。
#[tauri::command]
pub(crate) fn import_volcengine_from_ccswitch(
    app: tauri::AppHandle,
) -> Result<serde_json::Value, String> {
    let result =
        credentials::import_volcengine_from_cc_switch(&paths::data_root(), &paths::home_root())?;
    app.state::<SchedulerControl>().request_manual_refresh();
    Ok(serde_json::json!({"status": result.status, "reason": result.reason}))
}
