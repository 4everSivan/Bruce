import BruceAppCore
import BruceOnboardingCore

// 看板主题表 (design/03 规则 33): 一套主题 = 一组值.
// 布局尺寸、间距、列宽与层级不在这里, 四套主题完全相同.

/// 一套主题的颜色. 图形色 (`level*`) 与文字色 (`level*Ink`) 分开取值, 保证小字对比度.
public struct DashboardThemeColors: Equatable, Sendable {
    // MARK: 面板与卡片
    /// 面板底色. 原生主题在系统玻璃不可用时用它作实色底.
    public let panelFill: DashboardThemeColor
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

    public let panelRadius: Double
    public let cardRadius: Double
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

    public let meter: Meter
    public let dayColumn: DayColumn
    public let agentBadge: AgentBadge
    public let cardEdge: CardEdge
    /// 用量卡的点阵底纹.
    public let showsDotGrid: Bool
    /// 面板窗口投影.
    public let castsWindowShadow: Bool
}

/// 一套主题的字体.
public enum DashboardTypography: Equatable, Sendable {
    public enum HeroWeight: Equatable, Sendable {
        case medium
        case semibold
    }

    /// Nothing 仪器面板: Doto / Space Mono / Space Grotesk, 字距放宽, 英文标签大写.
    case instrument
    /// 系统字体, 数字为 SF Mono. `heroSuffixFollowsHero` 决定总量单位与数字同色还是降为次级墨色.
    case system(rounded: Bool, heroWeight: HeroWeight, heroSuffixFollowsHero: Bool)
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

/// 一套完整主题. 用引用类型承载, 经 SwiftUI Environment 传递时不复制整张表.
public final class DashboardThemePalette: Sendable {
    public let style: InterfaceStylePreference
    public let colors: DashboardThemeColors
    public let shape: DashboardThemeShape
    public let typography: DashboardTypography
    public let series: DashboardThemeSeries
    /// 系统玻璃上的中性衬底, 保证小字对比度; nil 表示该主题只用实色面板.
    public let glassTint: DashboardThemeColor?

    init(
        style: InterfaceStylePreference,
        colors: DashboardThemeColors,
        shape: DashboardThemeShape,
        typography: DashboardTypography,
        series: DashboardThemeSeries,
        glassTint: DashboardThemeColor? = nil
    ) {
        self.style = style
        self.colors = colors
        self.shape = shape
        self.typography = typography
        self.series = series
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

    /// 逐小时折线色.
    public func lineColor(agentID: String) -> DashboardThemeColor {
        series.linesFollowAgent ? series.agentColor(agentID) : colors.line
    }
}
