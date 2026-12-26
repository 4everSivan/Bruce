import BruceAppCore
import BruceOnboardingCore

// 看板主题表 (design/03 规则 33): 一套主题 = 一组值.
// 布局尺寸、间距、列宽与层级不在这里, 四套主题完全相同.

/// 一套主题的颜色. 图形色 (`level*`) 与文字色 (`level*Ink`) 分开取值, 保证小字对比度.
public struct DashboardThemeColors: Equatable, Sendable {
    // MARK: 面板与卡片
    /// 面板底色. 原生主题在系统玻璃不可用时用它作实色底.
    public let panelFill: DashboardThemeColor
    /// 预警气泡实色底 (C292). 原生主题在系统玻璃不可用或开启降低透明度时使用此实色回退.
    public let alertBubbleFill: DashboardThemeColor
    /// 顶栏与底栏底色.
    public let chromeFill: DashboardThemeColor
    public let chromeLine: DashboardThemeColor
    public let panelBorder: DashboardThemeColor
    /// 内容溢出视口时底部的渐隐提示.
    public let overflowShade: DashboardThemeColor
    public let cardFill: DashboardThemeColor
    public let cardEdgeTop: DashboardThemeColor
    public let cardEdgeBottom: DashboardThemeColor
    public let cardShadow: DashboardThemeColor

    // MARK: 线与控件
    public let border: DashboardThemeColor
    public let borderStrong: DashboardThemeColor
    public let controlFill: DashboardThemeColor
    public let controlPressed: DashboardThemeColor
    public let controlInk: DashboardThemeColor
    public let controlBorder: DashboardThemeColor

    // MARK: 文字
    public let display: DashboardThemeColor
    public let primary: DashboardThemeColor
    public let secondary: DashboardThemeColor
    public let tertiary: DashboardThemeColor
    /// 名称类正文 / 模型用量行的弱化文字与注脚.
    public let ink: DashboardThemeColor
    public let subdued: DashboardThemeColor
    public let faint: DashboardThemeColor
    /// 图标按钮与段内元数据.
    public let quiet: DashboardThemeColor
    public let cardTitle: DashboardThemeColor
    public let headerStatus: DashboardThemeColor
    public let negativeDelta: DashboardThemeColor

    // MARK: 强调
    public let accent: DashboardThemeColor
    public let heroTop: DashboardThemeColor
    public let heroBottom: DashboardThemeColor
    public let heroGlow: DashboardThemeColor
    /// Token 用量卡四主题专属底纹线/点墨色与柔光微晕 (design/03 规则 33 · C295).
    public let heroBackdropTint: DashboardThemeColor
    public let heroBackdropGlow: DashboardThemeColor

    // MARK: 阈值与状态
    public let levelNormal: DashboardThemeColor
    public let levelWarning: DashboardThemeColor
    public let levelCritical: DashboardThemeColor
    public let levelNormalInk: DashboardThemeColor
    public let levelWarningInk: DashboardThemeColor
    public let levelCriticalInk: DashboardThemeColor
    public let statusOK: DashboardThemeColor

    // MARK: 图形底槽
    public let meterTrack: DashboardThemeColor
    public let barTrack: DashboardThemeColor
    public let shareTrack: DashboardThemeColor
    public let columnTrack: DashboardThemeColor
    public let heatFill: DashboardThemeColor
    public let heatTrack: DashboardThemeColor

    // MARK: 告警
    public let issueInk: DashboardThemeColor
    public let issueFill: DashboardThemeColor
    public let issueLine: DashboardThemeColor
    public let issueBadge: DashboardThemeColor
    public let issueBadgeInk: DashboardThemeColor

    // MARK: 分段控件与月份卡
    public let segmentTrack: DashboardThemeColor
    public let segmentBorder: DashboardThemeColor
    public let segmentActive: DashboardThemeColor
    public let segmentActiveInk: DashboardThemeColor
    public let segmentShadow: DashboardThemeColor
    public let chipFill: DashboardThemeColor
    public let chipBorder: DashboardThemeColor
    public let chipCurrentFill: DashboardThemeColor
    public let chipCurrentBorder: DashboardThemeColor
    public let chipCurrentInk: DashboardThemeColor

    // MARK: 系列
    /// 逐小时折线 (`linesFollowAgent == false` 时使用).
    public let line: DashboardThemeColor
    /// 系列色徽章里的图形.
    public let agentGlyph: DashboardThemeColor
}

/// 一套主题的圆角与图形样式.
public struct DashboardThemeShape: Equatable, Sendable {
    public enum Meter: Equatable, Sendable {
        /// 分段量条.
        case segmented
        /// 6pt 圆头连续量条.
        case continuous
    }

    public enum DayColumn: Equatable, Sendable {
        /// 3 × 8 点阵.
        case dots
        /// 实心堆叠柱.
        case solid
    }

    public enum AgentBadge: Equatable, Sendable {
        /// 1pt 描边 + 系列色图形.
        case outlined
        /// 系列色瓷砖 + 反白图形.
        case filled
    }

    public enum CardEdge: Equatable, Sendable {
        /// 1pt 纯色描边.
        case solid
        /// 一个物理像素的上下渐变发丝线.
        case hairline
    }

    /// Token 用量卡四主题专属浅色材质底纹样式 (design/03 规则 33 · C295).
    public enum HeroBackdrop: String, Equatable, Sendable, CaseIterable {
        /// Nothing: 既有 16pt 终端点阵.
        case dotGrid
        /// 原生 Native: 0.5pt 精密光学微格 + 极淡顶部玻璃折射高光.
        case opticalHairlineGrid
        /// 石墨 Graphite: 0.5pt 精密水平阳极拉丝微纹 + 极淡顶部金属微光 (严格纯中性灰).
        case brushedMicroRules
        /// 松绿 Pine: 交错和纸亚麻微织纹 + 极淡顶部松雾微光.
        case washiLinenWeave
    }

    public let panelRadius: Double
    public let cardRadius: Double
    /// 菜单栏状态预警气泡外壳圆角 (pt, design/03 §14 · C292).
    public let alertBubbleRadius: Double
    public let innerRadius: Double
    public let controlRadius: Double
    /// 整段告警染色.
    public let issueRadius: Double
    public let tagRadius: Double
    public let segmentTrackRadius: Double
    public let segmentThumbRadius: Double
    /// 阈值图例与模型行的色块.
    public let swatchRadius: Double
    public let modelSwatchRadius: Double
    public let heatCellRadius: Double
    public let dotRadius: Double
    public let barRadius: Double
    public let meterSegmentRadius: Double
    /// 服务徽章圆角 = max(最小值, 边长 × 比例).
    public let logoMinRadius: Double
    public let logoRadiusRatio: Double
    /// Agent 用量卡里系列徽章的边长.
    public let agentBadgeSize: Double
    /// Agent 用量卡顶部文件夹页签上圆角 (pt, design/03 规则 36 · T60).
    public let folderTabRadius: Double
    /// Agent 用量卡顶部文件夹页签图标是否采用品牌真彩徽章 (T60: 原生为 true, 其余走主题系列圆角实底).
    public let folderTabUsesTrueColor: Bool
    /// Agent 用量卡选中文件夹页签顶部是否绘制 2pt 强调色边线 (T60: Nothing 为 true).
    public let folderTabShowsTopAccent: Bool

    public let meter: Meter
    public let dayColumn: DayColumn
    public let agentBadge: AgentBadge
    public let cardEdge: CardEdge
    /// Token 用量卡四主题专属浅色底纹样式 (design/03 规则 33 · C295).
    public let heroBackdrop: HeroBackdrop
    /// 面板窗口投影.
    public let castsWindowShadow: Bool

    /// 用量卡是否使用点阵底纹 (兼容既有访问点).
    public var showsDotGrid: Bool {
        heroBackdrop == .dotGrid
    }
}

/// 一套主题的字体.
public enum DashboardTypography: Equatable, Sendable {
    public enum HeroWeight: Equatable, Sendable {
        case medium
        case semibold
    }

    public enum SystemHeroFont: Equatable, Sendable {
        case monospaced
        /// 仓库已内置几何无衬线字体 (Space Grotesk, T55 非 Nothing 大数字定稿).
        case spaceGrotesk
    }

    /// Nothing 仪器面板: Doto / Space Mono / Space Grotesk, 字距放宽, 英文标签大写.
    case instrument
    /// 系统字体, 正文数字为 SF Mono; Hero 大数字由 `heroFont` 决定.
    /// `heroSuffixFollowsHero` 决定总量单位与数字同色还是降为次级墨色.
    case system(
        rounded: Bool,
        heroWeight: HeroWeight,
        heroSuffixFollowsHero: Bool,
        heroFont: SystemHeroFont = .spaceGrotesk
    )
}

/// 一套主题的系列色 (每个 Agent 一个稳定颜色).
public struct DashboardThemeSeries: Equatable, Sendable {
    enum AgentColors: Equatable, Sendable {
        /// 品牌登记表里的 Nothing 色阶.
        case brandRegistry
        /// 同色系五档, 高频 Agent 先占对比最强的档位.
        case ramp([DashboardThemeColor])
        /// 逐 Agent 指定; 未登记的 Agent 稳定落到其中一色.
        case perAgent([String: DashboardThemeColor])
    }

    let agents: AgentColors
    /// 模型 / 项目占比的三档固定色; nil 时由系列色按不透明度分档.
    public let shareTiers: [DashboardThemeColor]?
    /// 逐小时折线与占比条是否跟随 Agent 系列色.
    public let linesFollowAgent: Bool
    /// 模型用量行是否沿用数据自带的颜色.
    public let modelsUseDataColor: Bool

    /// 单色系主题的档位: 同一张堆叠图里相邻的 Agent 不落在同一档.
    static let rampTiers: [String: Int] = [
        "claude-code": 0, "codex": 1, "kimi-code-cli": 2, "opencode": 3, "zcode": 4,
        "antigravity": 2, "codebuddy": 3, "dsh": 0, "grok": 2, "kimi-work": 3, "pi": 3,
    ]
    /// 占比与模型行的不透明度分档.
    static let tierOpacities: [Double] = [1, 0.76, 0.56]

    /// 某个 Agent 的系列色.
    public func agentColor(_ agentID: String) -> DashboardThemeColor {
        switch agents {
        case .brandRegistry:
            func token(dark: Bool) -> DashboardColorToken {
                DashboardColorToken(
                    hexString: PanelAgentColor.nothingRampHex(agentID: agentID, darkMode: dark)
                ) ?? DashboardColorToken(0x000000)
            }
            return .fixed(light: token(dark: false), dark: token(dark: true))
        case let .ramp(colors):
            let tier = Self.rampTiers[agentID]
                ?? PanelAgentColor.stableTier(agentID: agentID, count: colors.count)
            return colors[tier]
        case let .perAgent(colors):
            if let color = colors[agentID] { return color }
            let known = colors.sorted { $0.key < $1.key }.map(\.value)
            return known[PanelAgentColor.stableTier(agentID: agentID, count: known.count)]
        }
    }

    /// 某一行图形色按次序减淡; 第三行起不再变化.
    public static func tierOpacity(_ index: Int) -> Double {
        tierOpacities[min(max(index, 0), tierOpacities.count - 1)]
    }
}

/// 插入线两端端帽的几何形状 (design/03 规则 34).
public enum DashboardDragCapShape: String, Equatable, Sendable {
    /// 仪器方形端帽 (Nothing 主题: 1pt 微角方块，呼应 `dotRadius: 0`).
    case square
    /// 圆形端帽 (原生 / 石墨 / 松绿主题).
    case circle
}

/// 订阅卡片长按浮出拖拽排序的四主题 × 深/浅动效色板与形状取值 (design/03 规则 34 · T53-2).
///
/// 所有颜色均为固定 `.fixed` sRGB 值（零系统语义色），经 `ThemeSpec.dragMotion` 统一下发，
/// 视图层不得按主题名写任何条件分支。取值与已验收原型 `local/subscription-reorder-demo.html` 1:1 对齐。
public struct DashboardDragMotionPalette: Equatable, Sendable {
    // MARK: 悬停与长按蓄力
    public let hoverTint: DashboardThemeColor
    public let armBackground: DashboardThemeColor
    public let armRing: DashboardThemeColor
    /// 满宽蓄力进度条淡色底轨 (C283).
    public let armTrack: DashboardThemeColor
    public let armBarEdge: DashboardThemeColor
    public let armBarCenter: DashboardThemeColor
    /// 左→右蓄力条前沿高光色 (C283; Nothing 与主色同值保持纯色仪器条).
    public let armBarTip: DashboardThemeColor
    public let armBarGlow: DashboardThemeColor

    // MARK: 插入线与无畸变端帽
    public let insertionLine: DashboardThemeColor
    public let insertionBarEdge: DashboardThemeColor
    public let insertionBarCenter: DashboardThemeColor
    public let insertionGlow: DashboardThemeColor
    public let insertionCapFill: DashboardThemeColor
    public let insertionCapRing: DashboardThemeColor
    public let insertionCapGlow: DashboardThemeColor

    // MARK: 原位虚影槽
    public let ghostFill: DashboardThemeColor
    public let ghostBorder: DashboardThemeColor
    public let ghostContentOpacityLight: Double
    public let ghostContentOpacityDark: Double

    // MARK: 浮出卡片 (子 NSPanel)
    public let floatFill: DashboardThemeColor
    public let floatBorder: DashboardThemeColor
    /// 浮出卡片顶部 1px 玻璃/绒面高光发线; Nothing 为 `.clear` (无高光).
    public let floatSpecular: DashboardThemeColor
    public let floatShadowPrimary: DashboardThemeColor
    public let floatShadowSecondary: DashboardThemeColor
    public let floatShadowRing: DashboardThemeColor
    public let outsideCancelBorder: DashboardThemeColor

    // MARK: 动效形状参数
    /// 插入线圆角 (pt): Nothing 为 `0` (方角仪器条)，其余为胶囊 (`99`).
    public let insertionBarRadius: Double
    /// 插入线两端端帽形态: Nothing 为 `.square`，其余为 `.circle`.
    public let insertionCapShape: DashboardDragCapShape
    /// 插入线端帽圆角 (pt): Nothing 为 `1`，其余圆形端帽为 `3.5` (7pt 端帽半径).
    public let insertionCapRadius: Double
    /// 浮出卡片圆角 (pt，与各主题 `cardRadius` 同源).
    public let floatCornerRadius: Double
    /// 卡片内部悬停/蓄力/虚影槽同心圆角 (pt，C283 遵循 `max(4, cardRadius - 4)`).
    public let slotCornerRadius: Double
    /// 是否绘制浮出卡片顶部 1px 高光发线 (Nothing 为 `false`).
    public let showsFloatSpecular: Bool

    public func ghostContentOpacity(for appearance: DashboardAppearance) -> Double {
        appearance == .dark ? ghostContentOpacityDark : ghostContentOpacityLight
    }
}

/// Token 用量卡大数字单个升温档位的渐变起止色与可选热晕 (design/03 规则 35 · T55).
public struct DashboardHeroThermalStop: Equatable, Sendable {
    public let top: DashboardThemeColor
    public let bottom: DashboardThemeColor
    public let glow: DashboardThemeColor
    public let glowRadius: Double

    public init(
        top: DashboardThemeColor,
        bottom: DashboardThemeColor,
        glow: DashboardThemeColor = .clear,
        glowRadius: Double = 0
    ) {
        self.top = top
        self.bottom = bottom
        self.glow = glow
        self.glowRadius = glowRadius
    }
}

/// Token 用量卡大数字按用量逐级升温的 6 档色板 (Lv.0 静默 + UsageTier 1-5 档, T55).
///
/// 全部采用固定 `.fixed` sRGB 色值, 深浅所有档位在各自卡片底色上满足 WCAG ≥ 4.5:1 对比度;
/// Nothing 主题此字段为 nil, 保持既有 Doto 单色与双层辉光回归基线.
public struct DashboardHeroThermalPalette: Equatable, Sendable {
    /// 0 token 静默档.
    public let idle: DashboardHeroThermalStop
    /// 5 档升温色阶, 依次对应 UsageTier sage (<100M) / moss (<200M) / fern (<300M) / pine (<400M) / forest (≥400M).
    public let levels: [DashboardHeroThermalStop]

    public init(idle: DashboardHeroThermalStop, levels: [DashboardHeroThermalStop]) {
        precondition(levels.count == 5, "DashboardHeroThermalPalette 必须提供 5 档 UsageTier 升温色")
        self.idle = idle
        self.levels = levels
    }

    /// 按当日 token 总量返回对应升温色档; 0 或负值落入 `idle`, 其余严格对齐 `UsageTier.forTotal`.
    public func stop(for totalTokens: Int) -> DashboardHeroThermalStop {
        guard totalTokens > 0 else { return idle }
        let index = min(max(UsageTier.forTotal(totalTokens).heatmapLevel - 1, 0), levels.count - 1)
        return levels[index]
    }
}

/// 一套完整主题. 用引用类型承载, 经 SwiftUI Environment 传递时不复制整张表.
public final class DashboardThemePalette: Sendable {
    public let style: InterfaceStylePreference
    public let colors: DashboardThemeColors
    public let shape: DashboardThemeShape
    public let typography: DashboardTypography
    public let series: DashboardThemeSeries
    /// 订阅卡片拖拽排序动效色板与形状 (design/03 规则 34 · T53-2).
    public let dragMotion: DashboardDragMotionPalette
    /// Token 大数字按用量升温色板 (design/03 规则 35 · T55); Nothing 为 nil.
    public let heroThermal: DashboardHeroThermalPalette?
    /// 系统玻璃上的中性衬底, 保证小字对比度; nil 表示该主题只用实色面板.
    public let glassTint: DashboardThemeColor?

    init(
        style: InterfaceStylePreference,
        colors: DashboardThemeColors,
        shape: DashboardThemeShape,
        typography: DashboardTypography,
        series: DashboardThemeSeries,
        dragMotion: DashboardDragMotionPalette,
        heroThermal: DashboardHeroThermalPalette? = nil,
        glassTint: DashboardThemeColor? = nil
    ) {
        self.style = style
        self.colors = colors
        self.shape = shape
        self.typography = typography
        self.series = series
        self.dragMotion = dragMotion
        self.heroThermal = heroThermal
        self.glassTint = glassTint
    }

    public static func palette(for style: InterfaceStylePreference) -> DashboardThemePalette {
        switch style {
        case .nothing: nothing
        case .native: native
        case .graphite: graphite
        case .pine: pine
        }
    }

    /// 占比条与序号的图形色: 固定三档, 或系列色按次序减淡.
    public func shareColor(agentID: String, index: Int) -> DashboardThemeColor {
        if let tiers = series.shareTiers {
            return tiers[min(max(index, 0), tiers.count - 1)]
        }
        let base = series.linesFollowAgent ? series.agentColor(agentID) : colors.levelNormal
        return base.opacity(DashboardThemeSeries.tierOpacity(index))
    }

    /// 系列色瓷砖上的图形色: 优先主题反白色, 与瓷砖对比不足 3:1 时改用正文最深 / 最亮的墨色.
    public func agentGlyph(agentID: String, appearance: DashboardAppearance) -> DashboardColorToken {
        let preferred = colors.agentGlyph.token(for: appearance) ?? .clear
        guard let tile = series.agentColor(agentID).token(for: appearance),
              tile.contrast(with: preferred) < 3,
              let fallback = colors.display.token(for: appearance)
        else { return preferred }
        return fallback
    }

    /// 顶部文件夹页签圆角实底徽章的图形色 (design/03 规则 36 · T60):
    /// 非 Nothing 主题沿用 `agentGlyph`；Nothing 实底色块按 WCAG 对比度在纯黑与纯白间自动取更高者
    /// （任意 sRGB 底色对纯黑/纯白的最大对比度恒 ≥ √21 ≈ 4.58:1，满足 AA 可读性）.
    public func agentFilledGlyph(agentID: String, appearance: DashboardAppearance) -> DashboardColorToken {
        if shape.agentBadge != .outlined {
            return agentGlyph(agentID: agentID, appearance: appearance)
        }
        guard let tile = series.agentColor(agentID).token(for: appearance) else {
            return DashboardColorToken(0xFFFFFF)
        }
        let darkInk = DashboardColorToken(0x000000)
        let lightInk = DashboardColorToken(0xFFFFFF)
        return tile.contrast(with: darkInk) >= tile.contrast(with: lightInk) ? darkInk : lightInk
    }

    /// 逐小时折线色.
    public func lineColor(agentID: String) -> DashboardThemeColor {
        series.linesFollowAgent ? series.agentColor(agentID) : colors.line
    }
}
