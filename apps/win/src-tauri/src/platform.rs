//! Windows 平台薄封装 (C269)。
//!
//! 外部链接统一走系统默认浏览器；`ShellExecuteW` 只在这里保留一份实现,
//! 看板设置页与软件更新共用。

/// 用系统默认浏览器打开外部地址。
#[cfg(windows)]
pub(crate) fn open_url(url: &str) -> Result<(), String> {
    use windows_sys::Win32::UI::Shell::ShellExecuteW;
    let operation: Vec<u16> = "open\0".encode_utf16().collect();
    let file: Vec<u16> = format!("{url}\0").encode_utf16().collect();
    // Win32 约定: 返回值 <= 32 表示失败。
    let result = unsafe {
        ShellExecuteW(
            std::ptr::null_mut(),
            operation.as_ptr(),
            file.as_ptr(),
            std::ptr::null(),
            std::ptr::null(),
            1, // SW_SHOWNORMAL
        )
    };
    if result as isize > 32 {
        Ok(())
    } else {
        Err("无法打开系统浏览器".to_owned())
    }
}

/// 非 Windows 开发机只跑测试, 真实打开由 Windows 侧承担。
#[cfg(not(windows))]
#[cfg_attr(not(windows), allow(dead_code))]
pub(crate) fn open_url(_url: &str) -> Result<(), String> {
    Err("仅 Windows 支持打开外部浏览器".to_owned())
}
