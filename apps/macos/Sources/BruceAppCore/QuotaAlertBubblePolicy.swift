import CoreGraphics
import Foundation

// MARK: - 预警气泡几何与动效常量 (design/03 §14 · C292)

/// macOS 状态预警微气泡的布局几何规格 (不随主题变化).
package enum QuotaAlertBubbleLayout {
    /// 气泡卡片固定宽度 (pt, C292 由 280pt 调宽至 308pt 以适配 30pt 品牌徽章).
    package static let width: CGFloat = 308
    /// 左侧品牌瓷砖徽章边长 (pt, C292 由 24pt 放大至 30pt).
    package static let iconSize: CGFloat = 30
    /// 气泡顶边与菜单栏底边的默认垂直间隔 (pt, C292 由 4pt 调大至 10pt).
    package static let menuBarGap: CGFloat = 10
    /// 气泡与屏幕可见区域边缘的最小安全内距 (pt).
    package static let screenEdgeInset: CGFloat = 8
    /// 气泡内容水平内边距 (pt).
    package static let horizontalPadding: CGFloat = 12
    /// 气泡内容垂直内边距 (pt).
    package static let verticalPadding: CGFloat = 10
    /// 多条告警行间纵向间距 (pt, 与 1px 主题分隔线配合).
    package static let rowSpacing: CGFloat = 9
    /// 额度进度条高度 (pt).
    package static let meterHeight: CGFloat = 5
    /// 分段量条总段数 (Nothing / 石墨 / 松绿主题共用).
    package static let segmentedMeterCount: Int = 14
    /// 气泡窗口兜底最小高度 (pt).
    package static let minHeight: CGFloat = 54
}

/// macOS 状态预警微气泡的柔落微浮入场/退场动效参数与门控 (design/03 §14 & §9 · C292).
package enum QuotaAlertBubbleMotion {
    /// 柔落微浮入场时长 (秒, 220ms).
    package static let enterDuration: TimeInterval = 0.22
    /// 向上轻收退场时长 (秒, 180ms).
    package static let exitDuration: TimeInterval = 0.18
    /// 入场起始位置相对静止位的上抬距离 (pt, AppKit 坐标系向上为正, 动画向下落 8pt).
    package static let enterDropOffset: CGFloat = 8
    /// 退场结束位置相对当前位的上收距离 (pt, 向上轻收 6pt).
    package static let exitLiftOffset: CGFloat = 6
    /// 入场首帧内容微缩比例 (0.97 → 1.0).
    package static let enterInitialScale: CGFloat = 0.97
    /// 退场终帧内容微缩比例 (1.0 → 0.98).
    package static let exitTargetScale: CGFloat = 0.98
    /// 内部额度量条顺滑填满时长 (秒).
    package static let meterFillDuration: TimeInterval = 0.46
    /// 自动消失停留时长 (秒).
    package static let autoDismissDuration: TimeInterval = 6.0
    /// 鼠标移出后重新排队的消失时长 (秒).
    package static let hoverExitDismissDuration: TimeInterval = 3.0

    /// 是否允许播放预警气泡显隐及量条入场过渡动画 (接入 C145 `motionSuppressed`).
    package static func allowsMotion(motionSuppressed: Bool) -> Bool {
        !motionSuppressed
    }
}

// MARK: - 预警气泡锚点定位裁决

/// 预警气泡在屏幕坐标系中的静止落点与锚点回退标记.
package struct QuotaAlertBubblePlacement: Equatable, Sendable {
    package let origin: CGPoint
    package let usedFallbackAnchor: Bool

    package init(origin: CGPoint, usedFallbackAnchor: Bool) {
        self.origin = origin
        self.usedFallbackAnchor = usedFallbackAnchor
    }
}

/// 预警气泡锚定于菜单栏状态项下方 `menuBarGap` (10pt) 的纯几何定位器.
///
/// 沿用 `DashboardPanelPlacementResolver` 的菜单栏有效锚点带守卫:
/// 状态项坐标缺失或落在屏幕菜单栏有效带之外时 (如 macOS 27 异常 rect 或刘海隐藏),
/// 安全回退至当前屏幕可见区右上角并保留 `menuBarGap` 顶距与 `screenEdgeInset` 边距.
package enum QuotaAlertBubblePlacementResolver {
    private static let menuBarBandHeight: CGFloat = 64

    package static func resolve(
        anchorRect: CGRect?,
        bubbleSize: CGSize,
        visibleFrame: CGRect,
        screenFrame: CGRect
    ) -> QuotaAlertBubblePlacement {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else {
            return QuotaAlertBubblePlacement(origin: .zero, usedFallbackAnchor: true)
        }

        let width = max(bubbleSize.width, 1)
        let height = max(bubbleSize.height, 1)
        let edgeInset = QuotaAlertBubbleLayout.screenEdgeInset
        let topGap = QuotaAlertBubbleLayout.menuBarGap

        let validAnchor = anchorRect.flatMap { rect in
            isUsableStatusItemAnchor(
                rect,
                visibleFrame: visibleFrame,
                screenFrame: screenFrame
            ) ? rect : nil
        }

        let minimumX = visibleFrame.minX + edgeInset
        let maximumX = max(minimumX, visibleFrame.maxX - width - edgeInset)
        let minimumY = visibleFrame.minY + edgeInset
        let maximumY = max(minimumY, visibleFrame.maxY - height - topGap)

        let unclampedX: CGFloat
        let unclampedY: CGFloat
        if let anchor = validAnchor {
            let anchorBottomY = min(anchor.minY, visibleFrame.maxY)
            unclampedX = anchor.midX - width / 2.0
            unclampedY = anchorBottomY - height - topGap
        } else {
            unclampedX = visibleFrame.maxX - width - edgeInset
            unclampedY = visibleFrame.maxY - height - topGap
        }

        let origin = CGPoint(
            x: min(max(unclampedX, minimumX), maximumX),
            y: min(max(unclampedY, minimumY), maximumY)
        )
        return QuotaAlertBubblePlacement(
            origin: origin,
            usedFallbackAnchor: validAnchor == nil
        )
    }

    /// 柔落微浮入场起始原点 (位于静止落点上方 `enterDropOffset` pt, 随后向下落定).
    package static func enterStartOrigin(for finalOrigin: CGPoint) -> CGPoint {
        CGPoint(
            x: finalOrigin.x,
            y: finalOrigin.y + QuotaAlertBubbleMotion.enterDropOffset
        )
    }

    /// 向上轻收退场终态原点 (位于当前位置上方 `exitLiftOffset` pt).
    package static func exitEndOrigin(for currentOrigin: CGPoint) -> CGPoint {
        CGPoint(
            x: currentOrigin.x,
            y: currentOrigin.y + QuotaAlertBubbleMotion.exitLiftOffset
        )
    }

    private static func isUsableStatusItemAnchor(
        _ rect: CGRect,
        visibleFrame: CGRect,
        screenFrame: CGRect
    ) -> Bool {
        guard rect.width > 0, rect.height > 0 else { return false }
        let expandedScreenFrame = screenFrame.insetBy(dx: -1, dy: -1)
        guard expandedScreenFrame.contains(CGPoint(x: rect.midX, y: rect.midY)) else {
            return false
        }
        return rect.maxY >= visibleFrame.maxY - menuBarBandHeight
            && rect.minY <= screenFrame.maxY + 1
    }
}
