import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 订阅用量卡的共用部件: 颜色 token、量条、胶囊、刷新按钮与告警角标.
// 版式见 SubscriptionProviderSectionView; 判定见 BruceAppCore.SubscriptionCardPolicy.

// MARK: - 颜色 token

/// 订阅卡颜色 token (Nothing). 数值取自定稿原型, 勿在视图里另写色值.
enum SubscriptionCardStyle {
    /// 文字 display: dark #FFFFFF / light #000000.
    static func display(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#FFFFFF") : Color(hex: "#000000")
    }

    /// 文字 secondary: dark #999999 / light #666666.
    static func secondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#999999") : Color(hex: "#666666")
    }

    /// 文字 disabled: dark #666666 / light #999999.
    static func disabled(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#666666") : Color(hex: "#999999")
    }

    /// 常规边框与分隔线: dark #222222 / light #E8E8E8.
    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#222222") : Color(hex: "#E8E8E8")
    }

    /// 加强边框: dark #333333 / light #CCCCCC.
    static func borderVisible(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#333333") : Color(hex: "#CCCCCC")
    }

    /// 分段量条空段: dark #222222 / light #E0E0E0.
    static func emptySegment(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#222222") : Color(hex: "#E0E0E0")
    }

    /// 阈值三色 (两模式一致): <50 success / 50-79 warning / >=80 critical.
    static let success = Color(hex: "#4A9E5C")
    static let warning = Color(hex: "#D4A843")
    static let critical = Color(hex: "#D71921")

    /// 告警: 文字与图标、底色、分隔线.
    static let issue = Color.orange
    static let issueFill = Color.orange.opacity(0.1)
    static let issueLine = Color.orange.opacity(0.3)

    /// 阈值档位 → 颜色的唯一映射点 (量条填充与百分比数字共用).
    static func threshold(_ level: MeterLevel) -> Color {
        switch level {
        case .normal: success
        case .warning: warning
        case .critical: critical
        }
    }
}

/// 订阅卡版式常量 (design/03 规则 32), 不随主题变化.
enum SubscriptionCardLayout {
    /// provider 段品牌徽章边长.
    static let logoSize: CGFloat = 40
    /// 徽章与正文列的间距.
    static let logoGap: CGFloat = 12
    /// 额度网格列间距 / 行间距.
    static let columnGap: CGFloat = 14
    static let rowGap: CGFloat = 6
    /// 告警底色向两侧伸入卡片内边距的宽度 (内边距 14pt, 余 6pt).
    static let tintOutset: CGFloat = 8
    /// 量条段数: 半宽 / 整宽, 段宽一致.
    static let halfSegments = 20
    static let fullSegments = 42
    /// 旧数据的量条填充透明度.
    static let staleFillOpacity = 0.5
}

/// 竖直方向照常裁切 (收放动画需要), 水平方向放宽 `dx`, 让告警底色伸进卡片内边距.
struct SideRelaxedClip: Shape {
    var dx: CGFloat
    var dy: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: -dx, dy: -dy))
    }
}

// MARK: - 量条

/// 量条告警级别 (消耗式, 阈值唯一来源, 全站统一口径不分主题):
/// 已用 <50% normal, 50-79% warning, >=80% critical.
enum MeterLevel: Hashable {
    case normal
    case warning
    case critical

    init(usedPercent: Double) {
        switch usedPercent {
        case ..<50:
            self = .normal
        case 50..<80:
            self = .warning
        default:
            self = .critical
        }
    }
}

/// 量条: 方角分段条, 消耗式填充, 数值变化直接落定终值, 不挂任何动画 (C233).
/// T41: 有金额明细的窗口 (如 Ollama 现行套餐) 触碰进度条时, 段条淡至 18% 并在条内淡入
/// 「消耗 · 剩余」文案; 移出淡出. 高度保持 10pt 不变, 不推挤布局.
struct MeterBar: View {
    /// 0...1, 越界值会被收敛.
    let usedFraction: Double
    let level: MeterLevel
    var segmentCount: Int = SubscriptionCardLayout.halfSegments
    /// 旧数据: 填充减淡, 不与实时数据同一外观.
    var isStale: Bool = false
    var amountDetailText: String? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var hovering = false
    @State private var pinned = false

    /// 触碰或点击固定时展示条内金额明细.
    private var showsDetail: Bool {
        amountDetailText != nil && (hovering || pinned)
    }

    private func revealAnimation(revealing: Bool) -> Animation? {
        motionSuppressed ? nil : .easeOut(duration: revealing ? 0.17 : 0.22)
    }

    var body: some View {
        ZStack {
            NothingSegmentedMeter(
                usedFraction: min(max(usedFraction, 0), 1),
                level: level,
                segmentCount: segmentCount,
                isStale: isStale,
                colorScheme: colorScheme
            )
            .opacity(showsDetail ? 0.18 : 1)

            if let amountDetailText {
                Text(amountDetailText)
                    .font(NothingFont.mono(8.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(SubscriptionCardStyle.display(colorScheme))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity)
                    .opacity(showsDetail ? 1 : 0)
                    .accessibilityHidden(!showsDetail)
            }
        }
        .frame(height: 10)
        .contentShape(Rectangle())
        .onHover { isHovering in
            guard amountDetailText != nil else { return }
            withAnimation(revealAnimation(revealing: isHovering)) {
                hovering = isHovering
            }
        }
        .onTapGesture {
            guard amountDetailText != nil else { return }
            let target = !pinned
            withAnimation(revealAnimation(revealing: target)) {
                pinned = target
            }
        }
    }
}

/// Nothing 分段量条 (定稿 .segbar): 全方角, 段间 2pt; 填充段按档位取阈值色.
private struct NothingSegmentedMeter: View {
    /// 0...1.
    let usedFraction: Double
    let level: MeterLevel
    let segmentCount: Int
    let isStale: Bool
    let colorScheme: ColorScheme

    private static let segmentSpacing: CGFloat = 2

    private var filledCount: Int {
        min(segmentCount, max(0, Int((usedFraction * Double(segmentCount)).rounded())))
    }

    private var fillColor: Color {
        SubscriptionCardStyle.threshold(level)
            .opacity(isStale ? SubscriptionCardLayout.staleFillOpacity : 1)
    }

    var body: some View {
        HStack(spacing: Self.segmentSpacing) {
            ForEach(0..<segmentCount, id: \.self) { index in
                Rectangle()
                    .fill(index < filledCount
                        ? fillColor
                        : SubscriptionCardStyle.emptySegment(colorScheme))
            }
        }
    }
}

/// 收起条迷你量条: 5pt 高, 直角 + 阈值纯色, 填充取该 provider 最紧张窗口的已用比例.
struct MiniMeterBar: View {
    let usedFraction: Double
    var isStale: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(SubscriptionCardStyle.emptySegment(colorScheme))
                Rectangle()
                    .fill(SubscriptionCardStyle.threshold(MeterLevel(usedPercent: usedFraction * 100)))
                    .opacity(isStale ? SubscriptionCardLayout.staleFillOpacity : 1)
                    .frame(width: proxy.size.width * min(max(usedFraction, 0), 1))
            }
        }
        .frame(height: 5)
    }
}

// MARK: - 告警角标

/// 徽章右下角的警示角标; 角标与徽章之间留一圈透空, 任何底色上都清晰.
/// 只承担视觉提示, 文字说明由告警行提供.
struct IssueBadge: ViewModifier {
    let isActive: Bool
    /// 徽章边长, 角标按比例取大小.
    let size: CGFloat

    private var diameter: CGFloat { max(9, size * 0.4) }

    func body(content: Content) -> some View {
        if isActive {
            content
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .frame(width: diameter + 3, height: diameter + 3)
                        .offset(x: diameter * 0.3 + 1.5, y: diameter * 0.3 + 1.5)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(SubscriptionCardStyle.issue)
                        .frame(width: diameter, height: diameter)
                        .overlay {
                            Image(systemName: "exclamationmark")
                                .font(.system(size: diameter * 0.62, weight: .heavy))
                                .foregroundStyle(.black)
                        }
                        .offset(x: diameter * 0.3, y: diameter * 0.3)
                }
        } else {
            content
        }
    }
}

// MARK: - Provider 定向刷新按钮

/// Provider 刷新按钮的呈现 + 动作对 (section 级注入值).
struct ProviderRefreshControl {
    let presentation: SubscriptionRefreshControlPresentation
    let action: () -> Void
}

/// Provider 头部行尾的定向刷新按钮 (设计契约): 常态 arrow.clockwise;
/// 目标 Provider 刷新中替换为小型进度指示并禁用; 全量刷新中 / 未配置 /
/// 未启用 / 模块不可运行时禁用. 固定内容框, 状态切换不引发布局抖动.
/// 呈现快照由 SubscriptionRefreshControlPolicy 计算, 本组件不含业务判断.
///
/// C044: 面板隐藏时不挂载 `ProgressView` (系统不确定进度逐帧驱动,
/// 定向刷新最长 90s, 隐藏面板会持续逐帧布局), 门控判定归 DashboardPanelAnimationPolicy.
struct ProviderRefreshButton: View {
    let presentation: SubscriptionRefreshControlPresentation
    let action: () -> Void
    var panelVisible: Bool = true

    private var showsProgress: Bool {
        presentation.showsProgress
            && DashboardPanelAnimationPolicy.allowsRefreshProgress(panelVisible: panelVisible)
    }

    var body: some View {
        Button(action: action) {
            Group {
                if showsProgress {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        // 进行中保留进度指示原色; 其余禁用态降透明度给出明确不可点反馈.
        .opacity(presentation.isEnabled || presentation.showsProgress ? 1 : 0.45)
        .disabled(!presentation.isEnabled)
        .accessibilityLabel(presentation.accessibilityLabel)
        .accessibilityHint(presentation.accessibilityHint)
    }
}

// MARK: - 胶囊与标签

/// 余额元数据胶囊 (C011): 品牌色圆点 + 金额, 排布在 section 头部;
/// Credits (Codex, 千分位纯数字) 与货币余额共用.
/// Nothing 定稿: 圆角 3, 透明底 + 1px 加强边框, Space Mono, secondary 文字.
struct BalanceChip: View {
    let amountText: String
    let accessibilityText: String
    let color: Color

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 4, height: 4)
            Text(amountText)
                .font(NothingFont.mono(9))
                .foregroundStyle(SubscriptionCardStyle.secondary(colorScheme))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(SubscriptionCardStyle.borderVisible(colorScheme), lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

/// 账号属性标签 (例如多账号场景下的 "国际" 站点标记): 3pt 方角 + 1px 加强边框 + Space Mono.
struct AccountTagChip: View {
    let text: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(NothingFont.mono(8.5))
            .foregroundStyle(SubscriptionCardStyle.secondary(colorScheme))
            .padding(.horizontal, 4)
            .padding(.vertical, 0.5)
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(SubscriptionCardStyle.borderVisible(colorScheme), lineWidth: 1)
            )
    }
}
