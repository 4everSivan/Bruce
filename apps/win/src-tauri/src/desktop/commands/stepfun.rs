//! StepFun 网页登录窗口与 Cookie 自动捕获相关 IPC 命令 (C086 / 设计规则 24)。

use super::util::off_main_thread;
use crate::scheduler::SchedulerControl;
use crate::{credentials, paths};
use tauri::{Emitter, Manager};

const STEPFUN_LOGIN_WINDOW_LABEL: &str = "stepfun-login";

fn parse_stepfun_site(raw: &str) -> Result<credentials::StepFunSite, String> {
    credentials::StepFunSite::parse(raw).ok_or_else(|| "未知 StepFun 站点".to_owned())
}

/// 从 WebviewWindow 采集候选 Cookie。
///
/// 调用方必须位于 `async` command 或独立线程: WebView2 的 `cookies()` / `cookies_for_url()`
/// 在 Windows 同步 command 中会因 STA 重入死锁 (wry#583)。
fn collect_stepfun_cookies(
    window: &tauri::WebviewWindow,
    site: credentials::StepFunSite,
) -> Vec<credentials::StepFunCookieCandidate> {
    let mut out = Vec::new();
    if let Ok(home_url) = site.home_url().parse::<tauri::Url>() {
        if let Ok(cookies) = window.cookies_for_url(home_url) {
            for cookie in cookies {
                out.push(credentials::StepFunCookieCandidate {
                    name: cookie.name().to_owned(),
                    value: cookie.value().to_owned(),
                    domain: cookie.domain().unwrap_or(site.domain_keyword()).to_owned(),
                });
            }
        }
    }
    if let Ok(cookies) = window.cookies() {
        for cookie in cookies {
            out.push(credentials::StepFunCookieCandidate {
                name: cookie.name().to_owned(),
                value: cookie.value().to_owned(),
                domain: cookie.domain().unwrap_or_default().to_owned(),
            });
        }
    }
    out
}

/// 打开或切换 StepFun 网页登录窗口 (`WebviewUrl::External`, async command 避免 STA 死锁)。
#[tauri::command]
pub(crate) async fn stepfun_web_login_open(
    app: tauri::AppHandle,
    site: String,
) -> Result<serde_json::Value, String> {
    let site = parse_stepfun_site(&site)?;
    let target_url: tauri::Url = site
        .base_url()
        .parse()
        .map_err(|_| "StepFun 订阅页地址无效".to_owned())?;
    let title = format!("登录阶跃星辰开放平台 · {}", site.display_name());

    if let Some(window) = app.get_webview_window(STEPFUN_LOGIN_WINDOW_LABEL) {
        let _ = window.set_title(&title);
        let _ = window.navigate(target_url);
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    } else {
        let app_for_load = app.clone();
        let window = tauri::WebviewWindowBuilder::new(
            &app,
            STEPFUN_LOGIN_WINDOW_LABEL,
            tauri::WebviewUrl::External(target_url),
        )
        .title(&title)
        .inner_size(580.0, 700.0)
        .min_inner_size(540.0, 640.0)
        .resizable(true)
        .center()
        .user_agent(credentials::STEPFUN_DESKTOP_CHROME_UA)
        .on_page_load(move |_window, payload| {
            let loading = matches!(payload.event(), tauri::webview::PageLoadEvent::Started);
            let _ = app_for_load.emit(
                "stepfun-page-load",
                serde_json::json!({
                    "url": payload.url().as_str(),
                    "loading": loading,
                }),
            );
        })
        .build()
        .map_err(|e| format!("无法打开 StepFun 登录窗口: {e}"))?;
        let _ = window.show();
        let _ = window.set_focus();
    }

    Ok(serde_json::json!({
        "site": site.as_str(),
        "url": site.base_url(),
        "title": title,
        "intervalMs": 2000,
    }))
}

/// 网页登录工具栏动作: 后退 / 前进 / 刷新 / 订阅页 / 平台首页。
#[tauri::command]
pub(crate) async fn stepfun_web_login_action(
    app: tauri::AppHandle,
    action: String,
    site: Option<String>,
) -> Result<serde_json::Value, String> {
    let window = app
        .get_webview_window(STEPFUN_LOGIN_WINDOW_LABEL)
        .ok_or_else(|| "StepFun 登录窗口尚未打开".to_owned())?;
    let parsed_site = site
        .as_deref()
        .and_then(credentials::StepFunSite::parse)
        .unwrap_or(credentials::StepFunSite::Domestic);
    match action.as_str() {
        "back" => {
            let _ = window.eval("window.history.back()");
        }
        "forward" => {
            let _ = window.eval("window.history.forward()");
        }
        "reload" => {
            let _ = window.reload();
        }
        "plan" => {
            if let Ok(url) = parsed_site.base_url().parse::<tauri::Url>() {
                let _ = window.navigate(url);
            }
        }
        "home" => {
            if let Ok(url) = parsed_site.home_url().parse::<tauri::Url>() {
                let _ = window.navigate(url);
            }
        }
        _ => return Err("未知网页操作".to_owned()),
    }
    let current_url = window.url().map(|u| u.to_string()).unwrap_or_default();
    Ok(serde_json::json!({ "url": current_url }))
}

/// 双轨自动轮询与手动「我已登录，立即绑定」共用的异步 Cookie 提取与远程校验入口。
///
/// 必须保持 `async fn`: 在 Tokio 工作线程上调用 `cookies_for_url` / `cookies` 与远程
/// `QueryStepPlanRateLimit` 校验, 绝不阻塞 Win32 STA 主线程。
#[tauri::command]
pub(crate) async fn stepfun_web_login_poll(
    app: tauri::AppHandle,
    site: String,
    manual: bool,
) -> Result<serde_json::Value, String> {
    let site = parse_stepfun_site(&site)?;
    let Some(window) = app.get_webview_window(STEPFUN_LOGIN_WINDOW_LABEL) else {
        return Ok(serde_json::json!({
            "status": "closed",
            "message": "登录窗口已关闭",
            "currentUrl": "",
        }));
    };
    let current_url = window.url().map(|u| u.to_string()).unwrap_or_default();
    let cookies = collect_stepfun_cookies(&window, site);
    // C252: 远程校验 (最长 8s HTTP) 与 STORE_LOCK/fsync 落盘放到阻塞线程池，
    // 不占用 Tokio 工作线程。
    let root = paths::data_root();
    let polled_url = current_url.clone();
    let outcome = off_main_thread(move || {
        credentials::capture_stepfun_cookie(&root, site, &polled_url, &cookies, manual)
    })
    .await??;
    match outcome {
        credentials::StepFunCaptureOutcome::Captured {
            site: captured_site,
            account_id,
            message,
            ..
        } => {
            let _ = window.close();
            app.state::<SchedulerControl>().request_manual_refresh();
            Ok(serde_json::json!({
                "status": "captured",
                "site": captured_site.as_str(),
                "accountId": account_id,
                "message": message,
                "currentUrl": current_url,
            }))
        }
        credentials::StepFunCaptureOutcome::Waiting { message } => Ok(serde_json::json!({
            "status": "waiting",
            "message": message,
            "currentUrl": current_url,
        })),
        credentials::StepFunCaptureOutcome::Failed { message } => Ok(serde_json::json!({
            "status": "failed",
            "message": message,
            "currentUrl": current_url,
        })),
    }
}

/// 清除当前站点域下的全部登录 Cookie 并重新加载订阅页 (对齐 `clearSessionAndReload`)。
#[tauri::command]
pub(crate) async fn stepfun_web_login_clear_session(
    app: tauri::AppHandle,
    site: String,
) -> Result<serde_json::Value, String> {
    let site = parse_stepfun_site(&site)?;
    let window = app
        .get_webview_window(STEPFUN_LOGIN_WINDOW_LABEL)
        .ok_or_else(|| "StepFun 登录窗口尚未打开".to_owned())?;
    if let Ok(home_url) = site.home_url().parse::<tauri::Url>() {
        if let Ok(cookies) = window.cookies_for_url(home_url) {
            for cookie in cookies {
                let _ = window.delete_cookie(cookie);
            }
        }
    }
    if let Ok(cookies) = window.cookies() {
        for cookie in cookies {
            let domain = cookie.domain().unwrap_or_default();
            if credentials::stepfun_cookie_matches_site(domain, site) {
                let _ = window.delete_cookie(cookie);
            }
        }
    }
    if let Ok(base_url) = site.base_url().parse::<tauri::Url>() {
        let _ = window.navigate(base_url);
    }
    Ok(serde_json::json!({
        "status": "cleared",
        "url": site.base_url(),
        "message": format!("已清空 {} 登录缓存，正在刷新...", site.display_name()),
    }))
}

/// 关闭 StepFun 网页登录窗口。
#[tauri::command]
pub(crate) async fn stepfun_web_login_close(app: tauri::AppHandle) -> Result<(), String> {
    if let Some(window) = app.get_webview_window(STEPFUN_LOGIN_WINDOW_LABEL) {
        let _ = window.close();
    }
    Ok(())
}
