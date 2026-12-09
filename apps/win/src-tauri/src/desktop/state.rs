//! `desktop` 共享的进程内状态: 托盘位置、面板活跃态、设置页深链与已注册热键。

use crate::runtime_core::{DashboardActivityState, TrayIconBounds};
use std::sync::Mutex;

#[derive(Clone, Default)]
pub(crate) struct TrayBoundsState(
    pub(crate) std::sync::Arc<std::sync::Mutex<Option<TrayIconBounds>>>,
);

#[derive(Clone, Default)]
pub(crate) struct ActivityState(
    pub(crate) std::sync::Arc<std::sync::Mutex<DashboardActivityState>>,
);

/// 跨窗口设置页签深链 (C262): 看板通过 `open_settings` 命令参数登记目标分类,
/// 设置窗口在加载完成 / 收到 `settings-pane-requested` 时取走并消费。
/// 取代原先的 localStorage + focus 轮询。
#[derive(Default)]
pub(crate) struct SettingsNavigationState(pub(crate) Mutex<Option<String>>);

#[derive(Default)]
pub(crate) struct RegisteredHotkey(pub(crate) Mutex<String>);
