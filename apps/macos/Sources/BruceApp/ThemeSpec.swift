import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

/// 看板主题在 SwiftUI 侧的唯一取值入口 (design/03 规则 33).
///
/// 数值全部来自 `DashboardThemePalette`, 这里只按当前明暗外观换算成 `Color` / `Font`.
/// 颜色与圆角直接按字段名读取, 如 `theme.primary`、`theme.cardRadius`.
/// 视图不得判断主题名; 需要区分时在主题表里加一个值.
@dynamicMemberLookup
struct ThemeSpec {
    private let palette: DashboardThemePalette
    private let appearance: DashboardAppearance

    init(_ resolved: ResolvedTheme, colorScheme: ColorScheme) {
        palette = .palette(for: resolved.interfaceStyle)
        appearance = colorScheme == .dark ? .dark : .light
    }

    subscript(dynamicMember keyPath: KeyPath<DashboardThemeColors, DashboardThemeColor>) -> Color {
        color(palette.colors[keyPath: keyPath])
    }

    subscript<Value>(dynamicMember keyPath: KeyPath<DashboardThemeShape, Value>) -> Value {
        palette.shape[keyPath: keyPath]
    }

    private func color(_ value: DashboardThemeColor) -> Color {
        switch value {
        case .fixed:
            guard let token = value.token(for: appearance) else { return .clear }
            return Color(token)
        case let .system(ink, opacity):
            let base: Color = switch ink {
            case .primary: .primary
            case .secondary: .secondary
            case .orange: .orange
            }
            return opacity == 1 ? base : base.opacity(opacity)
        }
    }
}

extension ThemeSpec {
    /// 卡片投影色; 主题在当前外观下没有投影时为 nil.
    var visibleCardShadow: Color? {
        guard let token = palette.colors.cardShadow.token(for: appearance), token.alpha > 0
        else { return nil }
        return Color(token)
    }

    /// 订阅卡片拖拽排序动效色板与形状 (design/03 规则 34 · T53-2, 视图零主题名分支).
    var dragMotion: DragMotionThemeSpec {
        DragMotionThemeSpec(palette: palette.dragMotion, appearance: appearance)
    }
}

/// 订阅卡片拖拽排序动效的 SwiftUI 解析入口: 全部色值与形状取自 `DashboardDragMotionPalette`.
@dynamicMemberLookup
struct DragMotionThemeSpec {
    private let palette: DashboardDragMotionPalette
    private let appearance: DashboardAppearance

    init(palette: DashboardDragMotionPalette, appearance: DashboardAppearance) {
        self.palette = palette
        self.appearance = appearance
    }

    subscript(dynamicMember keyPath: KeyPath<DashboardDragMotionPalette, DashboardThemeColor>) -> Color {
        guard let token = palette[keyPath: keyPath].token(for: appearance) else { return .clear }
        return Color(token)
    }

    var insertionBarRadius: CGFloat { CGFloat(palette.insertionBarRadius) }
    var insertionCapShape: DashboardDragCapShape { palette.insertionCapShape }
    var insertionCapRadius: CGFloat { CGFloat(palette.insertionCapRadius) }
    var floatCornerRadius: CGFloat { CGFloat(palette.floatCornerRadius) }
    var slotCornerRadius: CGFloat { CGFloat(palette.slotCornerRadius) }
    var showsFloatSpecular: Bool { palette.showsFloatSpecular }
    var ghostContentOpacity: Double { palette.ghostContentOpacity(for: appearance) }

    /// 插入线填充样式: 边→中→边三段渐变 (Nothing 边中同色，自然退化为纯实色条).
    func insertionBarStyle(axis: SubscriptionReorderAxis) -> LinearGradient {
        let edge = self.insertionBarEdge
        let center = self.insertionBarCenter
        let startPoint: UnitPoint = axis == .vertical ? .leading : .top
        let endPoint: UnitPoint = axis == .vertical ? .trailing : .bottom
        return LinearGradient(
            colors: [edge, center, edge],
            startPoint: startPoint,
            endPoint: endPoint
        )
    }

    /// 长按蓄力顶部左→右充能条填充样式 (C283; Nothing 三色同值退化为纯实色条).
    var armBarStyle: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: self.armBarEdge, location: 0.0),
                .init(color: self.armBarCenter, location: 0.68),
                .init(color: self.armBarTip, location: 1.0),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

extension Color {
    init(_ token: DashboardColorToken) {
        let base = Color(red: token.red, green: token.green, blue: token.blue)
        self = token.alpha == 1 ? base : base.opacity(token.alpha)
    }
}

extension EnvironmentValues {
    /// 由已解析主题与当前配色模式推出; 看板之外未注入主题, 恒为 Nothing.
    var theme: ThemeSpec { ThemeSpec(BruceResolvedTheme, colorScheme: colorScheme) }
}

// MARK: - 系列色

extension ThemeSpec {
    /// 某个 Agent 的系列色: 柱段、图例与徽章同源.
    func agentColor(_ agentID: String) -> Color {
        color(palette.series.agentColor(agentID))
    }

    /// 系列色瓷砖上的图形色.
    func agentGlyphColor(_ agentID: String) -> Color {
        Color(palette.agentGlyph(agentID: agentID, appearance: appearance))
    }

    /// 顶部文件夹页签圆角实底徽章的图形色 (T60: Nothing 自动按亮度取深墨/浅白高对比度).
    func agentFilledGlyphColor(_ agentID: String) -> Color {
        Color(palette.agentFilledGlyph(agentID: agentID, appearance: appearance))
    }

    func lineColor(_ agentID: String) -> Color {
        color(palette.lineColor(agentID: agentID))
    }

    /// 模型 / 项目占比条.
    func shareColor(_ agentID: String, index: Int) -> Color {
        color(palette.shareColor(agentID: agentID, index: index))
    }

    /// 占比行的序号与百分比: 图形色够深时沿用, 否则由主题给出文字墨色.
    func shareInk(_ agentID: String, index: Int, otherwise ink: Color) -> Color {
        palette.series.shareTiers == nil ? ink : shareColor(agentID, index: index)
    }

    /// 模型用量行: 数据自带颜色, 或主题色按次序减淡.
    func modelColor(dataHex: String, index: Int) -> Color {
        palette.series.modelsUseDataColor
            ? Color(hex: dataHex)
            : color(palette.colors.levelNormal.opacity(DashboardThemeSeries.tierOpacity(index)))
    }
}

// MARK: - 阈值

extension ThemeSpec {
    /// 量条等图形.
    func levelMark(_ level: MeterLevel) -> Color {
        switch level {
        case .normal: self.levelNormal
        case .warning: self.levelWarning
        case .critical: self.levelCritical
        }
    }

    /// 百分比等文字.
    func levelInk(_ level: MeterLevel) -> Color {
        switch level {
        case .normal: self.levelNormalInk
        case .warning: self.levelWarningInk
        case .critical: self.levelCriticalInk
        }
    }
}

// MARK: - 字体

extension ThemeSpec {
    /// 系统字体主题的字阶. 主行 12 / 明细行 11 / 注脚 10, 卡片标题 13 半粗是卡内最高一级文字;
    /// 半粗只给标题与关键数值, 其余靠字号与墨色分层.
    enum FontRole {
        // 总量
        case hero, heroSuffix, heroUnit, cost, summary
        // Agent 卡统一 4 级字阶 (T60: KPI 同字族同基线 + 系统无衬线行项)
        case kpiMetric, kpiUnit, agentRow, agentRowStrong, agentMeta, agentAxis
        // 主行
        case title, name, value, valueQuiet, figure, chip
        // 明细行
        case section, label, detailValue
        // 注脚
        case micro, microStrong, microNumber, microNumberStrong, nested
        // 图内标注
        case caption, captionNumber, captionNumberStrong
    }

    /// 取某个角色的字体; Nothing 的字号与字体逐处不同, 由调用处给出.
    func font(_ role: FontRole, instrument: @autoclosure () -> Font) -> Font {
        guard case let .system(isRounded, heroWeight, _, heroFont) = palette.typography else {
            return instrument()
        }
        func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight, design: isRounded ? .rounded : .default)
        }
        func number(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight, design: .monospaced)
        }
        func hero(_ size: CGFloat, _ weight: Font.Weight) -> Font {
            switch heroFont {
            case .monospaced:
                return number(size, weight)
            case .spaceGrotesk:
                return NothingFont.ui(size, weight: weight)
            }
        }
        let heroFontWeight: Font.Weight = heroWeight == .medium ? .medium : .semibold
        return switch role {
        case .hero: hero(46, heroFontWeight)
        case .heroSuffix: hero(25, heroFontWeight)
        case .heroUnit: text(11.5, .medium)
        case .cost: number(15, .semibold)
        case .summary: number(16, .semibold)
        case .kpiMetric: hero(17, .bold)
        case .kpiUnit: hero(12.5, .semibold)
        case .agentRow: text(10.5, .medium)
        case .agentRowStrong: text(10.5, .semibold)
        case .agentMeta: text(9.5, .regular)
        case .agentAxis: text(9, .regular)
        case .title: text(13, .semibold)
        case .name: text(12, .medium)
        case .value: number(12, .semibold)
        case .valueQuiet: number(12, .medium)
        case .figure: number(13, .semibold)
        case .chip: number(13)
        case .section: text(11, .medium)
        case .label: text(11)
        case .detailValue: number(11, .medium)
        case .micro: text(10)
        case .microStrong: text(10, .medium)
        case .microNumber: number(10)
        case .microNumberStrong: number(10, .medium)
        case .nested: isRounded ? text(10) : text(10).width(Font.Width(-0.12))
        case .caption: text(9)
        case .captionNumber: number(9)
        case .captionNumberStrong: number(9, .semibold)
        }
    }

    /// Nothing 的仪器字体: 字距放宽、英文标签大写、终端式状态词.
    var usesInstrumentType: Bool { palette.typography == .instrument }

    /// 非 Nothing 主题使用 Space Grotesk 大数字时不需要 SF Mono 的小数点收紧补丁.
    var usesGroteskHero: Bool {
        if case .system(_, _, _, .spaceGrotesk) = palette.typography { return true }
        return false
    }

    func tracking(_ instrument: CGFloat) -> CGFloat { usesInstrumentType ? instrument : 0 }

    var labelCase: Text.Case? { usesInstrumentType ? .uppercase : nil }

    /// 明细行名称的字距: 固定列宽内收紧, 减少截断.
    var nestedTracking: CGFloat {
        guard case let .system(isRounded, _, _, _) = palette.typography else { return 0 }
        return isRounded ? -0.42 : -0.1
    }

    /// 数字文本. SF Mono 的小数点与空格各占一整格, 大字号下显得断开;
    /// 系统字体主题只收紧这两处, 数字仍逐列对齐.
    func number(_ string: String, size: CGFloat, tracking: CGFloat = 0) -> Text {
        guard !usesInstrumentType else { return Text(string) }
        var text = AttributedString(string)
        text.tracking = tracking
        var index = text.characters.startIndex
        while index < text.characters.endIndex {
            let next = text.characters.index(after: index)
            let precedesDot = next < text.characters.endIndex && text.characters[next] == "."
            if text.characters[index] == "." || precedesDot {
                text[index..<next].tracking = tracking - size * 0.15
            } else if text.characters[index] == " " {
                text[index..<next].tracking = tracking - size * 0.3
            }
            index = next
        }
        return Text(text)
    }

    // MARK: 总量

    var heroStyle: AnyShapeStyle {
        palette.colors.heroTop == palette.colors.heroBottom
            ? AnyShapeStyle(self.heroTop)
            : AnyShapeStyle(LinearGradient(
                colors: [self.heroTop, self.heroBottom], startPoint: .top, endPoint: .bottom
            ))
    }

    var heroSuffixStyle: AnyShapeStyle {
        guard case .system(_, _, heroSuffixFollowsHero: true, _) = palette.typography else {
            return AnyShapeStyle(self.secondary)
        }
        return heroStyle
    }

    /// T55 T1 主题专属 5 档升温主色样式; Nothing (`heroThermal == nil`) 原样回退 `heroStyle`.
    func heroStyle(for totalTokens: Int) -> AnyShapeStyle {
        guard let thermal = palette.heroThermal else {
            return heroStyle
        }
        let stop = thermal.stop(for: totalTokens)
        let topColor = color(stop.top)
        let bottomColor = color(stop.bottom)
        return stop.top == stop.bottom
            ? AnyShapeStyle(topColor)
            : AnyShapeStyle(LinearGradient(
                colors: [topColor, bottomColor], startPoint: .top, endPoint: .bottom
            ))
    }

    /// T55 T1 升温单位后缀样式; Nothing 原样回退 `heroSuffixStyle`.
    func heroSuffixStyle(for totalTokens: Int) -> AnyShapeStyle {
        guard palette.heroThermal != nil else {
            return heroSuffixStyle
        }
        return heroStyle(for: totalTokens)
    }

    /// T55 T1 深色高热档柔和热晕; 浅色、低载与 Nothing 均为 clear/0.
    func heroThermalGlow(for totalTokens: Int) -> (color: Color, radius: CGFloat) {
        guard let thermal = palette.heroThermal else {
            return (.clear, 0)
        }
        let stop = thermal.stop(for: totalTokens)
        guard let token = stop.glow.token(for: appearance), token.alpha > 0, stop.glowRadius > 0 else {
            return (.clear, 0)
        }
        return (Color(token), CGFloat(stop.glowRadius))
    }
}
