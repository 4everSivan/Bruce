//! Windows 托盘常驻壳 —— 对齐 mac `MenuBarStatusItemController` 交互语义:
//! 托盘常驻 + 左键切换面板 + 右键菜单; 无装饰置顶面板, 失焦自动隐藏,
//! 位置记忆; 全局热键唤出; 后台调度器周期采集 (退避 + Toast, 常驻不门控)。

// 模块 pub 导出供 tests/ 集成测试覆盖 (GUI 入口 run() 除外)。
pub mod alerts;
pub mod collector;
pub mod credentials;
pub mod egress_probe;
pub mod paths;
pub mod platform;
#[cfg(feature = "desktop")]
pub mod power_events;
pub mod pricing_sync;
pub mod quota_policy;
pub mod reachability;
pub mod scheduler;
pub mod session_state;
pub mod settings;
pub mod software_update;
pub mod startup_diagnostics;
pub mod tray_icon_renderer;

pub mod runtime_core;

#[cfg(feature = "desktop")]
pub(crate) use desktop::show_quota_alert;

#[cfg(feature = "desktop")]
mod desktop;

#[cfg(feature = "desktop")]
pub use desktop::run;
