import CoreGraphics
import Foundation
@testable import BruceAppCore

private enum QuotaAlertBubbleTestFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

private func expectBubble(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw QuotaAlertBubbleTestFailure.expectation(message)
    }
}

/// C292: 预警气泡几何常量、10pt 顶栏锚点定位、屏幕夹取与 220ms 柔落微浮门控单测.
enum QuotaAlertBubblePolicyCases {
    static func run() throws {
        try layoutAndMotionConstantsMatchC292Contract()
        try placementAnchors10ptBelowValidMenuBarItem()
        try placementClampsHorizontalScreenEdges()
        try placementFallsBackOnMissingOrInvalidMacOS27Anchor()
        try softDropAndExitOriginsShiftUpwardInAppKitCoordinates()
    }

    private static func layoutAndMotionConstantsMatchC292Contract() throws {
        try expectBubble(QuotaAlertBubbleLayout.width == 308, "气泡宽度必须为 308pt")
        try expectBubble(QuotaAlertBubbleLayout.iconSize == 30, "品牌图标尺寸必须为 30pt")
        try expectBubble(QuotaAlertBubbleLayout.menuBarGap == 10, "顶栏垂直间隔必须为 10pt")
        try expectBubble(QuotaAlertBubbleLayout.meterHeight == 5, "量条高度必须为 5pt")
        try expectBubble(QuotaAlertBubbleLayout.segmentedMeterCount == 14, "分段量条段数为 14")

        try expectBubble(abs(QuotaAlertBubbleMotion.enterDuration - 0.22) < 1e-9, "柔落入场时长 220ms")
        try expectBubble(abs(QuotaAlertBubbleMotion.exitDuration - 0.18) < 1e-9, "轻收退场时长 180ms")
        try expectBubble(QuotaAlertBubbleMotion.enterDropOffset == 8, "柔落入场位移 8pt")
        try expectBubble(QuotaAlertBubbleMotion.exitLiftOffset == 6, "轻收退场位移 6pt")
        try expectBubble(abs(QuotaAlertBubbleMotion.enterInitialScale - 0.97) < 1e-9, "入场首帧微缩 0.97")
        try expectBubble(QuotaAlertBubbleMotion.allowsMotion(motionSuppressed: false), "未抑制时允许动效")
        try expectBubble(!QuotaAlertBubbleMotion.allowsMotion(motionSuppressed: true), "motionSuppressed=true 时必须禁用动效")
    }

    private static func placementAnchors10ptBelowValidMenuBarItem() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let anchor = CGRect(x: 1100, y: 875, width: 74, height: 25)
        let size = CGSize(width: 308, height: 64)

        let placement = QuotaAlertBubblePlacementResolver.resolve(
            anchorRect: anchor,
            bubbleSize: size,
            visibleFrame: visible,
            screenFrame: screen
        )
        try expectBubble(!placement.usedFallbackAnchor, "合法菜单栏锚点不得回退")
        try expectBubble(
            abs(placement.origin.x - (anchor.midX - size.width / 2.0)) < 1e-6,
            "气泡水平应居中对齐状态项 midX: \(placement.origin.x)"
        )
        let expectedY = visible.maxY - size.height - 10
        try expectBubble(
            abs(placement.origin.y - expectedY) < 1e-6,
            "气泡顶边应距菜单栏底边 10pt: got \(placement.origin.y), expected \(expectedY)"
        )
    }

    private static func placementClampsHorizontalScreenEdges() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let size = CGSize(width: 308, height: 64)

        // 右缘极近屏幕边界
        let rightAnchor = CGRect(x: 1380, y: 875, width: 50, height: 25)
        let rightPlacement = QuotaAlertBubblePlacementResolver.resolve(
            anchorRect: rightAnchor,
            bubbleSize: size,
            visibleFrame: visible,
            screenFrame: screen
        )
        try expectBubble(
            !rightPlacement.usedFallbackAnchor
                && abs(rightPlacement.origin.x - (visible.maxX - size.width - 8)) < 1e-6,
            "右侧越界须夹取至 8pt 边距: \(rightPlacement.origin.x)"
        )

        // 左缘极近屏幕边界
        let leftAnchor = CGRect(x: 4, y: 875, width: 40, height: 25)
        let leftPlacement = QuotaAlertBubblePlacementResolver.resolve(
            anchorRect: leftAnchor,
            bubbleSize: size,
            visibleFrame: visible,
            screenFrame: screen
        )
        try expectBubble(
            !leftPlacement.usedFallbackAnchor
                && abs(leftPlacement.origin.x - (visible.minX + 8)) < 1e-6,
            "左侧越界须夹取至 8pt 边距: \(leftPlacement.origin.x)"
        )
    }

    private static func placementFallsBackOnMissingOrInvalidMacOS27Anchor() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let size = CGSize(width: 308, height: 64)

        let expectedFallback = CGPoint(
            x: visible.maxX - size.width - 8,
            y: visible.maxY - size.height - 10
        )

        // nil 锚点
        let nilResult = QuotaAlertBubblePlacementResolver.resolve(
            anchorRect: nil,
            bubbleSize: size,
            visibleFrame: visible,
            screenFrame: screen
        )
        try expectBubble(
            nilResult.usedFallbackAnchor && nilResult.origin == expectedFallback,
            "缺锚点时应回退至右上角 8pt/10pt: \(nilResult)"
        )

        // macOS 27 异常屏幕外锚点 (y = -14)
        let invalidAnchor = CGRect(x: 1200, y: -14, width: 74, height: 24)
        let invalidResult = QuotaAlertBubblePlacementResolver.resolve(
            anchorRect: invalidAnchor,
            bubbleSize: size,
            visibleFrame: visible,
            screenFrame: screen
        )
        try expectBubble(
            invalidResult.usedFallbackAnchor && invalidResult.origin == expectedFallback,
            "屏幕外非法锚点必须回退: \(invalidResult)"
        )
    }

    private static func softDropAndExitOriginsShiftUpwardInAppKitCoordinates() throws {
        let resting = CGPoint(x: 980, y: 801)
        let start = QuotaAlertBubblePlacementResolver.enterStartOrigin(for: resting)
        let exit = QuotaAlertBubblePlacementResolver.exitEndOrigin(for: resting)
        try expectBubble(
            start == CGPoint(x: 980, y: 809),
            "入场起点应在静止位上方 8pt (y+8): \(start)"
        )
        try expectBubble(
            exit == CGPoint(x: 980, y: 807),
            "退场终点应在静止位上方 6pt (y+6): \(exit)"
        )
    }
}
