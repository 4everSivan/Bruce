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

    /// 预警气泡底面的唯一判定点 (design/03 §14 & §33 · C292).
    ///
    /// 原生主题在 macOS 26+ 且未开启「降低透明度」时呈现真实系统玻璃 + 中性衬底;
    /// 其余主题与降级路径呈现各自 `alertBubbleFill` 不透明实色底面.
    public static func resolveAlertBubble(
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
        return .solid(alertBubbleSolidFill(palette, appearance))
    }

    /// 预警气泡在不使用系统玻璃时的不透明实色底.
    public static func alertBubbleSolidFill(
        style: InterfaceStylePreference, appearance: DashboardAppearance
    ) -> DashboardColorToken {
        alertBubbleSolidFill(.palette(for: style), appearance)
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

    private static func alertBubbleSolidFill(
        _ palette: DashboardThemePalette, _ appearance: DashboardAppearance
    ) -> DashboardColorToken {
        palette.colors.alertBubbleFill.token(for: appearance) ?? DashboardColorToken(0x000000)
    }
}
