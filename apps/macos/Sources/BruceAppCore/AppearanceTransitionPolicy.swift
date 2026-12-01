import Foundation

/// 解析后的窗口明暗极性, 用于判定浅色/深色模式切换是否真正改变了可见外观.
package enum AppearancePolarity: String, Equatable, Sendable {
    case light
    case dark
}

/// 柔边渐变遮罩上的单个归一化停靠点 (`location` 与 `alpha` 均落在 `[0, 1]`).
package struct AppearanceGradientStop: Equatable, Sendable {
    package let location: Double
    package let alpha: Double

    package init(location: Double, alpha: Double) {
        self.location = location
        self.alpha = alpha
    }
}

/// 自上而下柔边遮罩在默认未翻转 Core Animation 坐标系 (`y = 0` 为底边, `y = height` 为顶边)
/// 下的几何布局与起止位置.
///
/// 遮罩分为三段 (总高 `hostHeight * (2 + featherRatio)`):
/// - 底段 `[0, hostHeight]`: 不透明 (`alpha = 1`), 保留旧外观快照;
/// - 中段 `[hostHeight, hostHeight * (1 + featherRatio)]`: smoothstep 柔边 (`1 -> 0`);
/// - 顶段 `[hostHeight * (1 + featherRatio), maskHeight]`: 透明 (`alpha = 0`), 揭露底层新外观.
///
/// 动画期间遮罩 `origin.y` 从 `0` (整窗采样底段 = 100% 旧外观) 平滑下移至
/// `-hostHeight * (1 + featherRatio)` (整窗采样顶段 = 100% 新外观),
/// 从而实现从窗口顶部到底部的柔边渐变扫过效果.
package struct AppearanceMaskLayout: Equatable, Sendable {
    package let maskHeight: Double
    package let startOriginY: Double
    package let endOriginY: Double
    package let startPositionY: Double
    package let endPositionY: Double

    package init(
        maskHeight: Double,
        startOriginY: Double,
        endOriginY: Double,
        startPositionY: Double,
        endPositionY: Double
    ) {
        self.maskHeight = maskHeight
        self.startOriginY = startOriginY
        self.endOriginY = endOriginY
        self.startPositionY = startPositionY
        self.endPositionY = endPositionY
    }
}

/// 浅色/深色模式切换的自上而下渐变过渡纯策略与几何数学 (C274).
///
/// 保持零 AppKit/QuartzCore 依赖, 供 NativeLifecycleHarness 确定性单测全部门控条件、
/// smoothstep 渐变停靠点与遮罩起止采样坐标.
package enum AppearanceTransitionPolicy {
    /// 渐变扫过时长 (秒): 兼顾丝滑可见度与响应速度.
    package static let duration: TimeInterval = 0.42

    /// 旧快照盖住窗口后等待底层 SwiftUI 新外观首帧提交的缓冲时长 (秒).
    /// 实测 macOS SwiftUI `preferredColorScheme` + 热力图 `CALayer` 更新约 3–5ms 完成,
    /// 等待 1 帧 (18ms) 可彻底避免顶部率先露出的区域闪现未更新的旧色.
    package static let commitDelay: TimeInterval = 0.018

    /// 柔边渐变带占窗口高度比例 (34%): 既有清晰的从上到下流动感, 亦无生硬扫描线切边.
    package static let featherRatio: Double = 0.34

    /// 三次贝塞尔缓动控制点: 顶边即刻柔启, 中段流畅推进, 底边顺滑收尾.
    package static let timingControlPoints: (Double, Double, Double, Double) = (0.32, 0.08, 0.24, 1.0)

    /// smoothstep 柔边采样分段数 (6 段 7 采样点, 消除线性渐变的 Mach 带感).
    package static let featherSampleCount: Int = 6

    /// 柔边比例安全夹取边界.
    private static let minFeatherRatio: Double = 0.05
    private static let maxFeatherRatio: Double = 0.85

    /// 唯一门控裁决: 仅当明暗极性确实翻转、窗口可见且未最小化、且全局未抑制动效时播放过渡.
    package static func shouldPlayTransition(
        from previous: AppearancePolarity,
        to next: AppearancePolarity,
        windowVisible: Bool,
        windowMiniaturized: Bool,
        motionSuppressed: Bool
    ) -> Bool {
        previous != next
            && windowVisible
            && !windowMiniaturized
            && !motionSuppressed
    }

    /// 夹取柔边比例到有效区间, 防止非有限值或极端值破坏遮罩分段单调性.
    package static func clampedFeatherRatio(_ ratio: Double) -> Double {
        guard ratio.isFinite else { return featherRatio }
        return min(max(ratio, minFeatherRatio), maxFeatherRatio)
    }

    /// 生成 `CAGradientLayer` 归一化停靠点 (`startPoint = (0.5, 0)`, `endPoint = (0.5, 1)`).
    /// - `[0, t0]`: 恒定 `alpha = 1.0` (旧外观完全可见);
    /// - `[t0, t1]`: 三次 smoothstep (`3t² - 2t³`) 从 `1.0` 平滑降至 `0.0`;
    /// - `[t1, 1]`: 恒定 `alpha = 0.0` (新外观完全显露).
    package static func gradientStops(
        featherRatio: Double = featherRatio
    ) -> [AppearanceGradientStop] {
        let clamped = clampedFeatherRatio(featherRatio)
        let totalUnits = 2.0 + clamped
        let featherStart = 1.0 / totalUnits
        let featherEnd = (1.0 + clamped) / totalUnits

        var stops: [AppearanceGradientStop] = [
            AppearanceGradientStop(location: 0.0, alpha: 1.0),
            AppearanceGradientStop(location: featherStart, alpha: 1.0),
        ]
        let segments = max(2, featherSampleCount)
        for index in 1..<segments {
            let t = Double(index) / Double(segments)
            let smoothstep = t * t * (3.0 - 2.0 * t)
            let location = featherStart + (featherEnd - featherStart) * t
            stops.append(AppearanceGradientStop(
                location: location,
                alpha: 1.0 - smoothstep
            ))
        }
        stops.append(AppearanceGradientStop(location: featherEnd, alpha: 0.0))
        stops.append(AppearanceGradientStop(location: 1.0, alpha: 0.0))
        return stops
    }

    /// 按宿主容器逻辑高度计算遮罩高度与 `position.y` 起止值 (默认 `anchorPoint = (0.5, 0.5)`).
    package static func maskLayout(
        hostHeight: Double,
        featherRatio: Double = featherRatio
    ) -> AppearanceMaskLayout? {
        guard hostHeight.isFinite, hostHeight > 0 else { return nil }
        let clamped = clampedFeatherRatio(featherRatio)
        let maskHeight = hostHeight * (2.0 + clamped)
        let startOriginY = 0.0
        let endOriginY = -hostHeight * (1.0 + clamped)
        return AppearanceMaskLayout(
            maskHeight: maskHeight,
            startOriginY: startOriginY,
            endOriginY: endOriginY,
            startPositionY: startOriginY + maskHeight / 2.0,
            endPositionY: endOriginY + maskHeight / 2.0
        )
    }
}
