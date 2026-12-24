import BruceOnboardingCore

/// 面板底面的渲染方式.
public enum DashboardPanelSurface: Equatable, Sendable {
    /// 不透明实色.
    case solid(DashboardColorToken)
    /// 整块面板一层系统玻璃, 上面垫中性衬底 (design/03 规则 2: 卡片不得各自叠加模糊).
    case systemGlass(tint: DashboardColorToken)
}

/// 面板底面的唯一判定点.
public enum DashboardPanelSurfacePolicy {
    /// - Parameters:
    ///   - supportsSystemGlass: 系统是否提供玻璃材质 (macOS 26+).
    ///   - reduceTransparency: 辅助功能「降低透明度」是否开启.
    public static func resolve(
        style: InterfaceStylePreference,
        appearance: DashboardAppearance,
        supportsSystemGlass: Bool,
        reduceTransparency: Bool
    ) -> DashboardPanelSurface {
        let palette = DashboardThemePalette.palette(for: style)
        if supportsSystemGlass, !reduceTransparency,
           let tint = palette.glassTint?.token(for: appearance) {
            return .systemGlass(tint: tint)
        }
        return .solid(solidFill(palette, appearance))
    }

    /// 玻璃无法离屏取像时 (如外观切换过渡的快照) 代替它的实色.
    public static func solidFill(
        style: InterfaceStylePreference, appearance: DashboardAppearance
    ) -> DashboardColorToken {
        solidFill(.palette(for: style), appearance)
    }

    private static func solidFill(
        _ palette: DashboardThemePalette, _ appearance: DashboardAppearance
    ) -> DashboardColorToken {
        // 面板底色恒为固定色值, 由主题表单测保证.
        palette.colors.panelFill.token(for: appearance) ?? DashboardColorToken(0x000000)
    }
}
