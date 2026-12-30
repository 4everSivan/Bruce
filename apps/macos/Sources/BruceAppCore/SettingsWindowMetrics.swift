import CoreGraphics

/// 设置窗口左右比例的单一裁决源 (C152 / C344).
///
/// 侧栏宽度按窗口内容宽度等比计算, 窗口缩放时左右比例保持不变,
/// C344 左侧栏扁平化并顶置 [＋ 添加服务] + [🛡 出口校验] 与订阅服务列表,
/// 侧栏比例调为 20% (1000pt 下为 200pt、右侧面板 799pt), 默认内容高度 696pt
/// 确保基础配置页一屏完整展示。
package enum SettingsWindowMetrics {
    /// 侧栏宽度占窗口内容宽度的比例 (1000pt 窗口下为 200pt).
    package static let sidebarWidthRatio: CGFloat = 0.20

    /// 侧栏可读性下限: 需完整容纳顶部 [＋ 添加服务] + [🛡] 与服务列表状态点.
    package static let sidebarMinimumWidth: CGFloat = 184

    /// 侧栏与内容区之间的 1pt 平面分隔线, 计算面板宽度时需扣除.
    package static let separatorWidth: CGFloat = 1

    /// 默认内容区尺寸: 1000×696 确保基础配置页一屏无滚动完整展示.
    package static let defaultContentWidth: CGFloat = 1000
    package static let defaultContentHeight: CGFloat = 696

    /// 最小内容区尺寸: 窄于此时基础配置页的分段选择器开始挤压.
    package static let minimumContentWidth: CGFloat = 980
    package static let minimumContentHeight: CGFloat = 640

    /// 按窗口内容宽度换算侧栏宽度; 非有限宽度或极窄窗口落在可读性下限.
    package static func sidebarWidth(forContentWidth width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return sidebarMinimumWidth }
        return max(sidebarMinimumWidth, (width * sidebarWidthRatio).rounded())
    }

    /// 按窗口内容宽度换算右侧面板宽度 (扣除侧栏与分隔线).
    package static func paneWidth(forContentWidth width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return 0 }
        return max(0, width - sidebarWidth(forContentWidth: width) - separatorWidth)
    }
}
