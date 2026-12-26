import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 订阅用量卡的共用部件: 量条、胶囊、刷新按钮与告警角标. 颜色与字体取自 `ThemeSpec`.
// 版式见 SubscriptionProviderSectionView; 判定见 BruceAppCore.SubscriptionCardPolicy.

// MARK: - 版式常量

/// 订阅卡版式常量 (design/03 规则 32), 不随主题变化.
enum SubscriptionCardLayout {
    /// provider 段品牌徽章边长.
    static let logoSize: CGFloat = 40
    /// 徽章与正文列的间距.
    static let logoGap: CGFloat = 12
    /// 额度网格列间距 / 紧凑三列间距 / 行间距.
    static let columnGap: CGFloat = 14
    static let compactThreeColumnGap: CGFloat = 8
    static let rowGap: CGFloat = 6
    /// 告警底色向两侧伸入卡片内边距的宽度 (内边距 14pt, 余 6pt).
    static let tintOutset: CGFloat = 8
    /// 量条段数: 三列 / 半宽 / 整宽，单段宽度近似一致 (~4.9pt).
    static let thirdSegments = 13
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

/// 量条: 消耗式填充 (C283: 恢复轻量原位数值更新过渡，仅在已挂载视图的 `usedFraction` 变动且
/// `panelVisible && !motionSuppressed` 时执行；首次挂载直出终值，无入场增长、无扫光、无循环).
/// 分段或连续由主题决定，都占同一个 10pt 高的槽位.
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
    /// 面板可见性门控 (C044 / C283): 面板隐藏时跳过一切数值更新动画直接落定终值.
    var panelVisible: Bool = true

    @Environment(\.theme) private var theme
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

    @ViewBuilder
    var body: some View {
        if amountDetailText != nil {
            // 有金额明细的量条可悬停/点击固定, 内外层排序与整卡短点手势均应放行该区域交互.
            meterCore
                .subscriptionReorderExcludeControl()
                .dashboardStackReorderExcludeControl()
        } else {
            meterCore
        }
    }

    private var meterCore: some View {
        ZStack {
            meter.opacity(showsDetail ? 0.18 : 1)

            if let amountDetailText {
                Text(amountDetailText)
                    .font(theme.font(.captionNumberStrong, instrument: NothingFont.mono(8.5, weight: .bold)))
                    .monospacedDigit()
                    .foregroundStyle(theme.display)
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

    @ViewBuilder
    private var meter: some View {
        let fraction = min(max(usedFraction, 0), 1)
        let fill = theme.levelMark(level)
            .opacity(isStale ? SubscriptionCardLayout.staleFillOpacity : 1)
        switch theme.meter {
        case .segmented:
            SegmentedMeter(
                usedFraction: fraction,
                segmentCount: segmentCount,
                fill: fill,
                panelVisible: panelVisible
            )
        case .continuous:
            ContinuousMeter(
                usedFraction: fraction,
                fill: fill,
                panelVisible: panelVisible
            )
        }
    }
}

/// 分段量条: 段间 2pt, 段角由主题决定; 原位数值变化时仅对增/减段以 18ms 错峰顺滑点亮或退去 (C283).
private struct SegmentedMeter: View {
    /// 0...1.
    let usedFraction: Double
    let segmentCount: Int
    let fill: Color
    let panelVisible: Bool

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var displayedFilledCount: Int
    @State private var transitionBaselineCount: Int

    private static let segmentSpacing: CGFloat = 2
    private static let segmentStaggerSeconds: Double = 0.018

    init(usedFraction: Double, segmentCount: Int, fill: Color, panelVisible: Bool) {
        self.usedFraction = usedFraction
        self.segmentCount = segmentCount
        self.fill = fill
        self.panelVisible = panelVisible
        let initial = Self.filledCount(for: usedFraction, segmentCount: segmentCount)
        _displayedFilledCount = State(initialValue: initial)
        _transitionBaselineCount = State(initialValue: initial)
    }

    private static func filledCount(for fraction: Double, segmentCount: Int) -> Int {
        min(segmentCount, max(0, Int((fraction * Double(segmentCount)).rounded())))
    }

    private var targetFilledCount: Int {
        Self.filledCount(for: usedFraction, segmentCount: segmentCount)
    }

    private var allowsUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    private func staggerDelay(for index: Int) -> Double {
        if displayedFilledCount > transitionBaselineCount,
           index >= transitionBaselineCount,
           index < displayedFilledCount {
            return Double(index - transitionBaselineCount) * Self.segmentStaggerSeconds
        }
        if displayedFilledCount < transitionBaselineCount,
           index >= displayedFilledCount,
           index < transitionBaselineCount {
            return Double((transitionBaselineCount - 1) - index) * Self.segmentStaggerSeconds
        }
        return 0
    }

    var body: some View {
        HStack(spacing: Self.segmentSpacing) {
            ForEach(0..<segmentCount, id: \.self) { index in
                let isFilled = index < displayedFilledCount
                let delay = staggerDelay(for: index)
                RoundedRectangle(cornerRadius: theme.meterSegmentRadius, style: .continuous)
                    .fill(isFilled ? fill : theme.meterTrack)
                    .animation(
                        allowsUpdateAnimation ? .easeOut(duration: 0.18).delay(delay) : nil,
                        value: isFilled
                    )
                    .animation(
                        allowsUpdateAnimation ? .easeOut(duration: 0.28) : nil,
                        value: fill
                    )
            }
        }
        .onChange(of: targetFilledCount) { _, next in
            if allowsUpdateAnimation {
                transitionBaselineCount = displayedFilledCount
                displayedFilledCount = next
            } else {
                snap(to: next)
            }
        }
        .onChange(of: segmentCount) { _, _ in
            snap(to: targetFilledCount)
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                snap(to: targetFilledCount)
            }
        }
    }

    private func snap(to count: Int) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            transitionBaselineCount = count
            displayedFilledCount = count
        }
    }
}

/// 连续量条: 6pt 圆头, 在 10pt 槽位内垂直居中; 非零用量至少显示一个圆点.
/// C283: 原位数值更新时沿零过冲缓出曲线 (0.38s) 滑动宽度并过渡阈值色，首次挂载直出终值.
private struct ContinuousMeter: View {
    /// 0...1.
    let usedFraction: Double
    let fill: Color
    let panelVisible: Bool

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var displayedFraction: Double

    private static let thickness: CGFloat = 6

    init(usedFraction: Double, fill: Color, panelVisible: Bool) {
        self.usedFraction = usedFraction
        self.fill = fill
        self.panelVisible = panelVisible
        _displayedFraction = State(initialValue: usedFraction)
    }

    private var allowsUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.meterTrack)
                Capsule()
                    .fill(fill)
                    .frame(
                        width: displayedFraction > 0.0005
                            ? max(Self.thickness, proxy.size.width * displayedFraction)
                            : 0
                    )
                    .opacity(displayedFraction > 0.0005 ? 1 : 0)
                    .animation(
                        allowsUpdateAnimation ? .easeOut(duration: 0.32) : nil,
                        value: fill
                    )
            }
            .frame(height: Self.thickness)
            .frame(maxHeight: .infinity)
        }
        .onChange(of: usedFraction) { _, next in
            if allowsUpdateAnimation {
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38)) {
                    displayedFraction = next
                }
            } else {
                snap(to: next)
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                snap(to: usedFraction)
            }
        }
    }

    private func snap(to value: Double) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            displayedFraction = value
        }
    }
}

/// 收起条迷你量条: 5pt 高, 阈值纯色, 填充取该 provider 最紧张窗口的已用比例.
struct MiniMeterBar: View {
    let usedFraction: Double
    var isStale: Bool = false
    var panelVisible: Bool = true

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var displayedFraction: Double

    init(usedFraction: Double, isStale: Bool = false, panelVisible: Bool = true) {
        self.usedFraction = usedFraction
        self.isStale = isStale
        self.panelVisible = panelVisible
        _displayedFraction = State(initialValue: min(max(usedFraction, 0), 1))
    }

    private var clampedFraction: Double {
        min(max(usedFraction, 0), 1)
    }

    private var allowsUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    var body: some View {
        let fill = theme.levelMark(MeterLevel(usedPercent: clampedFraction * 100))
            .opacity(isStale ? SubscriptionCardLayout.staleFillOpacity : 1)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: theme.barRadius)
                    .fill(theme.meterTrack)
                RoundedRectangle(cornerRadius: theme.barRadius)
                    .fill(fill)
                    .frame(width: proxy.size.width * displayedFraction)
                    .animation(
                        allowsUpdateAnimation ? .easeOut(duration: 0.32) : nil,
                        value: fill
                    )
            }
        }
        .frame(height: 5)
        .onChange(of: clampedFraction) { _, next in
            if allowsUpdateAnimation {
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38)) {
                    displayedFraction = next
                }
            } else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    displayedFraction = next
                }
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    displayedFraction = clampedFraction
                }
            }
        }
    }
}

// MARK: - 告警角标

/// 徽章右下角的警示角标; 角标与徽章之间留一圈透空, 任何底色上都清晰.
/// 只承担视觉提示, 文字说明由告警行提供.
struct IssueBadge: ViewModifier {
    let isActive: Bool
    /// 徽章边长, 角标按比例取大小.
    let size: CGFloat

    @Environment(\.theme) private var theme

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
                        .fill(theme.issueBadge)
                        .frame(width: diameter, height: diameter)
                        .overlay {
                            Image(systemName: "exclamationmark")
                                .font(.system(size: diameter * 0.62, weight: .heavy))
                                .foregroundStyle(theme.issueBadgeInk)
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
/// 目标 Provider 刷新中图标原地按 640ms 整圈旋转并禁用 (C287, 至少转满一圈并停在整圈);
/// 全量刷新中 / 未配置 / 未启用 / 模块不可运行时禁用. 固定内容框, 状态切换不引发布局抖动.
/// 呈现快照由 SubscriptionRefreshControlPolicy 计算, 本组件不含业务判断.
///
/// C044: 面板隐藏时不执行旋转动画 (见 DashboardPanelAnimationPolicy).
struct ProviderRefreshButton: View {
    let presentation: SubscriptionRefreshControlPresentation
    let action: () -> Void
    var panelVisible: Bool = true
    /// C283: 折叠隐藏期间关闭拖拽排除区登记，避免卡片右上角残留不可见拖拽死区.
    var isReorderExcluded: Bool = true
    /// C287: 上报视觉整圈收尾状态, 让悬停显隐槽保持可见直到整圈停稳.
    var onVisualSpinningChange: ((Bool) -> Void)? = nil

    @Environment(\.theme) private var theme

    private var showsProgress: Bool {
        presentation.showsProgress
            && DashboardPanelAnimationPolicy.allowsRefreshProgress(panelVisible: panelVisible)
    }

    var body: some View {
        Button(action: action) {
            FullTurnSpinningIcon(
                systemName: "arrow.clockwise",
                isSpinning: showsProgress,
                panelVisible: panelVisible,
                font: .system(size: 10, weight: .semibold),
                onVisualSpinningChange: onVisualSpinningChange
            )
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.quiet)
        // 进行中保留图标原色; 其余禁用态降透明度给出明确不可点反馈.
        .opacity(presentation.isEnabled || presentation.showsProgress ? 1 : 0.45)
        .disabled(!presentation.isEnabled)
        .accessibilityLabel(presentation.accessibilityLabel)
        .accessibilityHint(presentation.accessibilityHint)
        .subscriptionReorderExcludeControl(isActive: isReorderExcluded)
        .dashboardStackReorderExcludeControl(isActive: isReorderExcluded)
    }
}

// MARK: - 胶囊与标签

/// 余额元数据胶囊 (C011): 品牌色圆点 + 金额, 排布在 section 头部;
/// Credits (Codex, 千分位纯数字) 与货币余额共用.
/// 透明底 + 1px 加强边框, 次级墨色文字.
struct BalanceChip: View {
    let amountText: String
    let accessibilityText: String
    let color: Color

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 4, height: 4)
            Text(amountText)
                .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                .foregroundStyle(theme.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .overlay(
            RoundedRectangle(cornerRadius: theme.tagRadius, style: .continuous)
                .strokeBorder(theme.borderStrong, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

/// 账号属性标签 (例如多账号场景下的 "国际" 站点标记): 小圆角 + 1px 加强边框.
struct AccountTagChip: View {
    let text: String

    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(theme.font(.micro, instrument: NothingFont.mono(8.5)))
            .foregroundStyle(theme.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 0.5)
            .overlay(
                RoundedRectangle(cornerRadius: theme.tagRadius, style: .continuous)
                    .strokeBorder(theme.borderStrong, lineWidth: 1)
            )
    }
}
