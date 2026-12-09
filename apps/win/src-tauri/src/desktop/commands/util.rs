//! Tauri command 共用的阻塞隔离与外部链接打开工具。

/// 用系统默认浏览器打开外部地址 (C084); `ShellExecuteW` 由 `platform` 单点封装 (C269)。
pub(crate) fn open_external_url(url: &str) -> Result<(), String> {
    crate::platform::open_url(url)
}

/// 阻塞型网络请求移出主线程 (C109)。
///
/// Tauri 2 的同步 command 在主线程执行: 期间托盘、看板与设置窗口全部失去响应,
/// 网络慢时最长卡住整个请求超时 (设备码 30 s / DeepSeek 试查 8 s)。凡含出站
/// HTTP 的 command 一律声明为 `async` 并经此放到阻塞线程池, 不占用 Tokio 工作线程。
pub(crate) async fn off_main_thread<T, F>(work: F) -> Result<T, String>
where
    T: Send + 'static,
    F: FnOnce() -> T + Send + 'static,
{
    tauri::async_runtime::spawn_blocking(work)
        .await
        .map_err(|_| "BACKGROUND_TASK_FAILED".to_owned())
}

/// `ShellExecuteW` 可能委托经 COM 激活的 Shell 扩展, 须在已初始化 COM 的主 (STA)
/// 线程调用: async command 运行在 Tokio 工作线程, 故派回主线程执行并等待结果 (C109)。
pub(crate) async fn open_external_url_on_main_thread(
    app: &tauri::AppHandle,
    url: impl Into<String>,
) -> bool {
    let url = url.into();
    let (sender, receiver) = std::sync::mpsc::channel();
    let scheduled = app.run_on_main_thread(move || {
        let _ = sender.send(open_external_url(&url).is_ok());
    });
    if scheduled.is_err() {
        return false;
    }
    off_main_thread(move || receiver.recv().unwrap_or(false))
        .await
        .unwrap_or(false)
}
