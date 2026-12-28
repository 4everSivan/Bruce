import AppKit
import Foundation
import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

/// 用量卡 (design/03 规则 26 / 33 / 35 · T55 / C295):
/// - Nothing 保持 Doto 点阵大数字、方形小数点与双层辉光回归基线;
/// - 非 Nothing 主题 (原生 / 石墨 / 松绿) 采用已内置 Space Grotesk 大数字、H1 平衡双栏
///   (纵向栈与 Tab 双模式均不渲染左上眉标) 与 T1 主题专属 5 档升温色板;
/// - 纵向级联收起态采用方案 A (C295): 始终保留 Hero 行 + 分隔线 + 四格细分，仅折叠月度卡片与热力图;
/// - 四套主题各自渲染底部渐隐专属静态材质底纹 (Nothing 16pt 点阵 / 原生 0.5pt 光学微格 / 石墨 0.5pt 水平阳极微纹 / 松绿和纸亚麻微织纹);
/// - 数据原位更新动效 (C295): 受 `panelVisible && !motionSuppressed` 门控, Hero 总量、估算费用、环比/省费胶囊、四格细分、半年汇总、按月卡片与变更热力图格均支持平滑原位过渡, 首次挂载零伪入场、零定时器、零 repeatForever;
/// - 原卡内模型用量排行已迁至设置中心「模型用量」, 热力图标题行右侧保留「模型排行 →」深链.
/// 颜色、字体与图形样式一律取自 `ThemeSpec`, 不按主题名分支.
struct UsageHeroCard: View {
    let viewModel: UsageHeroViewModel
    /// 卡片收起态 (C295 方案 A): 收起时保留 Hero 与四格细分，仅折叠月度卡片与热力图.
    var isCollapsed: Bool = false
    /// C271: Tab 模式不再渲染卡内标题行 (标题已上移到顶栏); 栈模式保持默认 true.
    var showsHeader: Bool = true
    /// C044 / T55: 面板可见性门控, 隐藏时停止全部热力图图层动画.
    var panelVisible: Bool = true
    /// T55: 点击「模型排行 →」深链直达设置中心「模型用量」页.
    var onOpenModelUsage: (() -> Void)? = nil
    var onToggleCollapse: () -> Void = {}

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    /// 展开态正文的自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0
    /// T55: 热力图当前悬停格 (同步驱动 P1 详细浮泡与底部图例档位高亮).
    @State private var hoveredHeatmapCell: HoveredHeatmapCell? = nil
    /// T55 A1: 热力图波浪入场代数; 展开或面板重新可见时递增一次.
    @State private var heatmapRevealGeneration: Int = 1

    /// C044 / C295: 仅在面板可见且未开启减弱动态效果时执行原位数据更新过渡.
    private var allowsDataUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    init(
        viewModel: UsageHeroViewModel,
        isCollapsed: Bool = false,
        showsHeader: Bool = true,
        panelVisible: Bool = true,
        onOpenModelUsage: (() -> Void)? = nil,
        onToggleCollapse: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.isCollapsed = isCollapsed
        self.showsHeader = showsHeader
        self.panelVisible = panelVisible
        self.onOpenModelUsage = onOpenModelUsage
        self.onToggleCollapse = onToggleCollapse
    }

    var body: some View {
        let hasCollapsibleDetails = !viewModel.monthly.isEmpty || !viewModel.heatmap.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                CollapsibleCardHeader(
                    title: "Token 用量",
                    isCollapsed: isCollapsed,
                    onToggle: onToggleCollapse,
                    cardID: .usage
                ) {
                    EmptyView()
                } mini: {
                    EmptyView()
                }
            }

            // C295 方案 A: 无论展开还是收起，均保留 Hero 行 + 分隔线 + 4 列细分.
            heroRow
                .padding(.top, showsHeader ? 6 : 4)
            dividerLine
                .padding(.top, 11)
            breakdownRow
                .padding(.top, 10)

            // C148 / C295: 仅月度卡片与热力图参与折叠高度动画，由标题行按钮的同一条 withAnimation 驱动.
            if hasCollapsibleDetails {
                ZStack(alignment: .top) {
                    if !isCollapsed {
                        expandedDetailsContent
                            .readingNaturalHeight(into: $expandedHeight)
                            // C148: 正文淡出比外框收拢更快收尾, 避免半透明文字在收拢过程中拖成残影.
                            .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.22)))
                    }
                }
                .frame(
                    height: isCollapsed
                        ? DashboardSwapHeight.collapsed
                        : DashboardSwapHeight.target(measured: expandedHeight),
                    alignment: .top
                )
                .clipped()
            }
        }
        .background {
            // 四套主题专属浅色静态底纹 (C295)，铺满卡片容器内缘并在底部渐隐，不干扰月度与热力图.
            UsageHeroBackdropView(
                style: theme.heroBackdrop,
                tint: theme.heroBackdropTint,
                glow: theme.heroBackdropGlow
            )
            .padding(.horizontal, -DashboardCardHeaderLayout.cardHorizontalPadding)
            .padding(.vertical, -11)
        }
        .onChange(of: panelVisible) { _, visible in
            if visible && !isCollapsed {
                heatmapRevealGeneration &+= 1
            } else {
                hoveredHeatmapCell = nil
            }
        }
        .onChange(of: isCollapsed) { _, collapsed in
            if !collapsed && panelVisible {
                heatmapRevealGeneration &+= 1
            } else {
                hoveredHeatmapCell = nil
            }
        }
    }

    /// 展开态附加图表内容 (按月 6 格 + 近半年热力图; 收起态按方案 A 仅折叠此区块).
    private var expandedDetailsContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !viewModel.monthly.isEmpty {
                monthlySection
                    .padding(.top, 12)
            }
            if !viewModel.heatmap.isEmpty {
                heatmapHeaderRow
                    .padding(.top, 13)
                heatmapView
                    .padding(.top, 1.5)
                heatmapFooter
                    .padding(.top, 2.5)
            }
        }
    }

    // MARK: Hero 行

    /// Nothing 保持既有单行仪器排版; 非 Nothing 采用 H1 平衡双栏 (无左上眉标):
    /// 左大数字 (Space Grotesk + T1 5 档升温色), 右上下双行 (估算费用 + 较昨日/省费胶囊).
    @ViewBuilder
    private var heroRow: some View {
        if theme.usesInstrumentType {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                heroNumber
                Text("tokens")
                    .font(theme.font(.heroUnit, instrument: NothingFont.mono(10)))
                    .tracking(theme.tracking(0.9))
                    .textCase(theme.labelCase)
                    .foregroundStyle(theme.secondary)
                    .fixedSize()
                Spacer(minLength: 6)
                if let costText = viewModel.costText {
                    AnimatedUsageMetric(
                        text: costText,
                        value: UsageMetricAnimator.parseCurrency(costText),
                        panelVisible: panelVisible,
                        duration: 0.38,
                        delay: 0.02
                    ) { displayed, pulse, opacity in
                        theme.number(displayed, size: 15)
                            .font(theme.font(.cost, instrument: NothingFont.mono(15)))
                            .monospacedDigit()
                            .foregroundStyle(theme.primary)
                            .overlay {
                                theme.number(displayed, size: 15)
                                    .font(theme.font(.cost, instrument: NothingFont.mono(15)))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.accent)
                                    .opacity(0.45 * pulse)
                            }
                            .scaleEffect(1 + 0.025 * pulse, anchor: .trailing)
                            .opacity(opacity)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    heroNumber
                    Text("tokens")
                        .font(theme.font(.heroUnit, instrument: NothingFont.mono(10)))
                        .foregroundStyle(theme.tertiary)
                        .fixedSize()
                }
                Spacer(minLength: 6)
                heroRightMetrics
            }
        }
    }

    /// H1 平衡双栏右侧: 上行估算费用 + 下行较昨日环比/缓存省费胶囊 (两者皆空时省略胶囊).
    private var heroRightMetrics: some View {
        let summary = viewModel.collapsedSummary
        let hasDelta = summary.dayDeltaText != nil
        let hasSavings = summary.cacheSavingsText != nil
        let costDisplay = viewModel.costText ?? "—"
        let pillKey = "\(summary.dayDeltaText ?? "")|\(summary.cacheSavingsText ?? "")"

        return VStack(alignment: .trailing, spacing: 4) {
            AnimatedUsageMetric(
                text: costDisplay,
                value: UsageMetricAnimator.parseCurrency(costDisplay),
                panelVisible: panelVisible,
                duration: 0.38,
                delay: 0.02
            ) { displayed, pulse, opacity in
                theme.number(displayed, size: 15)
                    .font(theme.font(.cost, instrument: NothingFont.mono(15)))
                    .monospacedDigit()
                    .foregroundStyle(viewModel.costText != nil ? theme.primary : theme.tertiary)
                    .overlay {
                        theme.number(displayed, size: 15)
                            .font(theme.font(.cost, instrument: NothingFont.mono(15)))
                            .monospacedDigit()
                            .foregroundStyle(theme.accent)
                            .opacity(0.45 * pulse)
                    }
                    .scaleEffect(1 + 0.025 * pulse, anchor: .trailing)
                    .opacity(opacity)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .animation(
                        allowsDataUpdateAnimation ? .easeOut(duration: 0.28) : nil,
                        value: viewModel.costText != nil
                    )
            }

            if hasDelta || hasSavings {
                AnimatedUsagePulseBox(
                    triggerKey: pillKey,
                    panelVisible: panelVisible,
                    duration: 0.38,
                    delay: 0.03
                ) { pillPulse in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if let delta = summary.dayDeltaText {
                            let deltaColor: Color = summary.dayDeltaNegative
                                ? theme.negativeDelta
                                : (delta == "持平" ? theme.secondary : theme.statusOK)
                            AnimatedUsageMetric(
                                text: delta,
                                value: UsageMetricAnimator.parseDayDelta(delta),
                                panelVisible: panelVisible,
                                duration: 0.36,
                                delay: 0.03
                            ) { displayed, _, opacity in
                                Text(displayed)
                                    .font(theme.font(.microNumberStrong, instrument: NothingFont.mono(9, weight: .bold)))
                                    .foregroundStyle(deltaColor)
                                    .opacity(opacity)
                                    .animation(
                                        allowsDataUpdateAnimation ? .easeOut(duration: 0.28) : nil,
                                        value: deltaColor
                                    )
                            }
                        }
                        if hasDelta && hasSavings {
                            Text("·")
                                .font(theme.font(.micro, instrument: NothingFont.mono(9)))
                                .foregroundStyle(theme.tertiary)
                        }
                        if let savings = summary.cacheSavingsText {
                            let savingsDisplay = "省 \(savings)"
                            AnimatedUsageMetric(
                                text: savingsDisplay,
                                value: UsageMetricAnimator.parseCurrency(savingsDisplay),
                                panelVisible: panelVisible,
                                duration: 0.36,
                                delay: 0.04
                            ) { displayed, pulse, opacity in
                                Text(displayed)
                                    .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                                    .foregroundStyle(theme.secondary)
                                    .overlay {
                                        Text(displayed)
                                            .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                                            .foregroundStyle(theme.accent)
                                            .opacity(0.45 * pulse)
                                    }
                                    .opacity(opacity)
                            }
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.chipFill, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(theme.accent.opacity(0.28 * pillPulse), lineWidth: 1)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(allowsDataUpdateAnimation ? .easeOut(duration: 0.24) : nil, value: hasDelta || hasSavings)
        .fixedSize(horizontal: true, vertical: true)
    }

    /// Hero 总量数字: 极长数值弹性压缩防碰撞 (C275); 静态渲染, 不呼吸 (C233);
    /// 数据原位刷新时按 `@MainActor Animatable` 平滑计数并随 T1 升温色过渡 (C295).
    /// Nothing 把小数点画成 4x4 实心方块压基线 (左右各 3.5pt); 非 Nothing 主题使用 Space Grotesk + T1 升温色.
    private var heroNumber: some View {
        let thermalGlow = theme.heroThermalGlow(for: viewModel.totalTokens)
        return AnimatedUsageMetric(
            text: viewModel.totalTokensText,
            value: .tokenCount(Double(viewModel.totalTokens)),
            panelVisible: panelVisible,
            duration: 0.44
        ) { displayed, pulse, opacity in
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if !theme.usesInstrumentType {
                    systemHeroText(for: displayed)
                } else if let dotIndex = displayed.firstIndex(of: ".") {
                    Text(String(displayed[..<dotIndex]))
                    Rectangle()
                        .fill(theme.accent)
                        .frame(width: 4, height: 4)
                        .padding(.horizontal, 3.5)
                    Text(String(displayed[displayed.index(after: dotIndex)...]))
                } else {
                    Text(displayed)
                }
            }
            .font(theme.font(.hero, instrument: NothingFont.display(44, weight: .bold)))
            .tracking(theme.tracking(-0.88))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .foregroundStyle(theme.heroStyle(for: viewModel.totalTokens))
            .scaleEffect(1 + 0.014 * pulse, anchor: .leading)
            .opacity(opacity)
            // C271: 数字本体静态氛围辉光 (方案 C); 纯阴影, 无动画无定时器. 只有 Nothing 给出 heroGlow.
            .shadow(
                color: theme.heroGlow.opacity(colorScheme == .dark ? 0.55 : 0.42),
                radius: colorScheme == .dark ? 5 : 3
            )
            .shadow(
                color: theme.heroGlow.opacity(colorScheme == .dark ? 0.30 : 0.24),
                radius: colorScheme == .dark ? 16 : 11
            )
            // T55 T1: 非 Nothing 深色高热档柔和热晕 (浅色与低载为 clear/0).
            .shadow(color: thermalGlow.color, radius: thermalGlow.radius)
            .animation(
                allowsDataUpdateAnimation ? .easeOut(duration: 0.38) : nil,
                value: viewModel.usageTier
            )
        }
    }

    /// "149.8M" 拆成数字与单位两段; Space Grotesk 本身小数点紧致, 直接等宽数字紧字距.
    @ViewBuilder
    private func systemHeroText(for text: String) -> some View {
        let digits = text.prefix { !$0.isLetter }
        let suffix = text.dropFirst(digits.count)
        if theme.usesGroteskHero {
            Text(String(digits))
                .tracking(-1.8)
        } else {
            theme.number(String(digits), size: 44, tracking: -2.4)
        }
        if !suffix.isEmpty {
            Text(suffix)
                .font(theme.font(.heroSuffix, instrument: NothingFont.display(28)))
                .tracking(theme.usesGroteskHero ? -0.6 : 0)
                .foregroundStyle(theme.heroSuffixStyle(for: viewModel.totalTokens))
                .opacity(0.86)
                .padding(.leading, 1.5)
        }
    }

    // MARK: 分隔线

    private var dividerLine: some View {
        Rectangle()
            .fill(theme.border)
            .frame(height: 1)
    }

    // MARK: 四格细分

    private var breakdownRow: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(viewModel.breakdown.enumerated()), id: \.element.label) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(theme.border)
                        .frame(width: 1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label)
                        .font(theme.font(.label, instrument: NothingFont.mono(9.5)))
                        .tracking(theme.tracking(0.7))
                        .textCase(theme.labelCase)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    AnimatedUsageMetric(
                        text: item.valueText,
                        value: UsageMetricAnimator.parseBreakdown(item),
                        panelVisible: panelVisible,
                        duration: 0.36,
                        delay: Double(index) * 0.024
                    ) { displayed, pulse, opacity in
                        theme.number(displayed, size: 13)
                            .font(theme.font(.figure, instrument: NothingFont.mono(12.5, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(theme.primary)
                            .overlay {
                                theme.number(displayed, size: 13)
                                    .font(theme.font(.figure, instrument: NothingFont.mono(12.5, weight: .bold)))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.accent)
                                    .opacity(0.45 * pulse)
                            }
                            .scaleEffect(1 + 0.028 * pulse, anchor: .leading)
                            .opacity(opacity)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            // 数值自取高度, 不因标签行高取整而被压缩.
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, index == 0 ? 0 : 9)
                .padding(.trailing, index == viewModel.breakdown.count - 1 ? 0 : 9)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: 按月统计 (T55: 纯静态只读, 移除点击交互)

    /// 标题行 (右侧并入半年汇总) + 3 列静态月度 chip 网格 (当月高亮).
    private var monthlySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("按月 · 近 6 个月")
                Spacer()
                if let halfYear = viewModel.halfYear {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        theme.number("近半年 ", size: 10)
                        AnimatedUsageMetric(
                            text: halfYear.totalText,
                            value: UsageMetricAnimator.parseTokenCount(halfYear.totalText),
                            panelVisible: panelVisible,
                            duration: 0.36,
                            delay: 0.02
                        ) { displayed, pulse, opacity in
                            theme.number(displayed, size: 10)
                                .font(theme.font(.microNumberStrong, instrument: NothingFont.mono(9, weight: .bold)))
                                .overlay {
                                    theme.number(displayed, size: 10)
                                        .font(theme.font(.microNumberStrong, instrument: NothingFont.mono(9, weight: .bold)))
                                        .foregroundStyle(theme.accent)
                                        .opacity(0.45 * pulse)
                                }
                                .opacity(opacity)
                        }
                        theme.number(" · 月均 ", size: 10)
                        AnimatedUsageMetric(
                            text: halfYear.averageText,
                            value: UsageMetricAnimator.parseTokenCount(halfYear.averageText),
                            panelVisible: panelVisible,
                            duration: 0.36,
                            delay: 0.04
                        ) { displayed, pulse, opacity in
                            theme.number(displayed, size: 10)
                                .overlay {
                                    theme.number(displayed, size: 10)
                                        .foregroundStyle(theme.accent)
                                        .opacity(0.45 * pulse)
                                }
                                .opacity(opacity)
                        }
                    }
                    .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                    .tracking(theme.tracking(0.54))
                    .monospacedDigit()
                    .foregroundStyle(theme.tertiary)
                }
            }
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 6),
                    count: 3
                ),
                spacing: 6
            ) {
                ForEach(viewModel.monthly, id: \.stableIdentity) { month in
                    chipContent(month)
                }
            }
        }
    }

    /// 区块小标题.
    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(theme.font(.section, instrument: NothingFont.mono(10)))
            .tracking(theme.tracking(0.9))
            .textCase(theme.labelCase)
            .foregroundStyle(theme.secondary)
    }

    /// 纯静态月度 chip (T55 去掉点击与选中态, 仅当月单独取底色与描边; C295 数据刷新时平滑滚动数值并轻触描边高亮).
    private func chipContent(_ month: UsageMonthlyTotal) -> some View {
        AnimatedUsageMetric(
            text: month.totalText,
            value: UsageMetricAnimator.parseTokenCount(month.totalText),
            panelVisible: panelVisible,
            duration: 0.38,
            delay: 0.03
        ) { displayed, pulse, opacity in
            VStack(alignment: .leading, spacing: 1) {
                Text(month.label)
                    .font(theme.font(.micro, instrument: NothingFont.mono(9)))
                    .tracking(theme.tracking(0.81))
                    .foregroundStyle(month.isCurrent ? theme.chipCurrentInk : theme.secondary)
                theme.number(displayed, size: 13)
                    .font(theme.font(.chip, instrument: NothingFont.mono(12.5)))
                    .monospacedDigit()
                    .foregroundStyle(theme.primary)
                    .overlay {
                        theme.number(displayed, size: 13)
                            .font(theme.font(.chip, instrument: NothingFont.mono(12.5)))
                            .monospacedDigit()
                            .foregroundStyle(theme.accent)
                            .opacity(0.45 * pulse)
                    }
                    .scaleEffect(1 + 0.025 * pulse, anchor: .leading)
                    .opacity(opacity)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: theme.innerRadius, style: .continuous)
                        .fill(month.isCurrent ? theme.chipCurrentFill : theme.chipFill)
                    RoundedRectangle(cornerRadius: theme.innerRadius, style: .continuous)
                        .fill(theme.accent.opacity(0.08 * pulse))
                }
            }
            .overlay {
                ZStack {
                    RoundedRectangle(cornerRadius: theme.innerRadius, style: .continuous)
                        .strokeBorder(
                            month.isCurrent ? theme.chipCurrentBorder : theme.chipBorder,
                            lineWidth: 1
                        )
                    RoundedRectangle(cornerRadius: theme.innerRadius, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.32 * pulse), lineWidth: 1)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: 用量热力图 (T55: P1 悬停详细浮泡 + A1 波浪入场与今日脉动 + 右侧「模型排行 →」深链)

    private var heatmapHeaderRow: some View {
        HStack(alignment: .firstTextBaseline) {
            sectionTitle("热力图 · 近半年")
            Spacer(minLength: 8)
            if let onOpenModelUsage {
                Button(action: onOpenModelUsage) {
                    HStack(spacing: 2.5) {
                        Text("模型排行")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(theme.font(.microStrong, instrument: NothingFont.mono(9, weight: .semibold)))
                    .tracking(theme.tracking(0.5))
                    .foregroundStyle(theme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("前往设置中心「模型用量」查看完整模型排行")
                .dashboardStackReorderExcludeControl()
            }
        }
    }

    private var heatmapView: some View {
        HeatmapGridView(
            weeks: viewModel.heatmap,
            panelVisible: panelVisible,
            motionSuppressed: motionSuppressed,
            revealGeneration: heatmapRevealGeneration,
            hoveredCell: $hoveredHeatmapCell
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("用量热力图")
    }

    /// 底部单行: 起始日期居左 · 程度图例水平居中 · 截止日期居右 (C202), 水平对齐热力图起止列.
    private var heatmapFooter: some View {
        ZStack {
            HStack(spacing: 0) {
                Text(heatmapBoundaryText(first: true))
                Spacer(minLength: 8)
                Text(heatmapBoundaryText(first: false))
            }
            heatmapLegend
        }
        .padding(.horizontal, HeatmapLayerView.edgeInset)
        .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
        .foregroundStyle(theme.tertiary)
    }

    /// "yyyy-MM-dd" -> "yy/MM/dd"; 取窗口首个/末个有效格.
    private func heatmapBoundaryText(first: Bool) -> String {
        let cells = viewModel.heatmap.flatMap(\.cells).compactMap { $0 }
        guard let cell = first ? cells.first : cells.last else {
            return ""
        }
        let parts = cell.date.split(separator: "-")
        guard parts.count == 3 else {
            return cell.date
        }
        return "\(parts[0].suffix(2))/\(parts[1])/\(parts[2])"
    }

    /// 程度图例 (GitHub 风格): 「少」 + level 0-5 格子 + 「多」, 悬停热力图时同步高亮对应档位.
    private var heatmapLegend: some View {
        let activeLevel = hoveredHeatmapCell?.cell.level
        return HStack(spacing: 3) {
            Text("少")
            heatmapLevelSwatch(0, highlighted: activeLevel == 0)
            ForEach(1...5, id: \.self) { level in
                heatmapLevelSwatch(level, highlighted: activeLevel == level)
            }
            Text("多")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("热力图程度图例: 颜色从少到多")
    }

    private func heatmapLevelSwatch(_ level: Int, highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: theme.heatCellRadius, style: .continuous)
            .fill(Self.heatmapColor(level: level, theme: theme))
            .frame(width: 9, height: 9)
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: theme.heatCellRadius, style: .continuous)
                        .strokeBorder(theme.accent, lineWidth: 1.5)
                }
            }
            .scaleEffect(highlighted ? 1.28 : 1.0)
            .animation(motionSuppressed ? nil : .easeOut(duration: 0.14), value: highlighted)
    }

    /// 填充格与图例共用: 0 档为空槽, 1-5 档固定 20/40/60/80/100%.
    static func heatmapColor(level: Int, theme: ThemeSpec) -> Color {
        guard level > 0 else { return theme.heatTrack }
        return theme.heatFill.opacity([0.2, 0.4, 0.6, 0.8, 1.0][min(level, 5) - 1])
    }
}

// MARK: - Preview

#if DEBUG && canImport(PreviewsMacros)
private enum UsageHeroPreviewFixture {
    static func makeViewModel() -> UsageHeroViewModel {
        let artifact = try! JSONDecoder().decode(
            AgentUsageArtifact.self,
            from: Data(artifactJSON.utf8)
        )
        let panel = PanelViewModelMapper().make(
            agentUsage: artifact,
            moduleStatuses: [:]
        )
        guard let usage = panel.usage else {
            preconditionFailure("fixture artifact 应映射出用量卡 view model")
        }
        return usage
    }

    private static let kimiCodeTotals = [6000, 10000, 8000, 16000, 13000, 9000, 19000, 15000, 22000, 18000, 11000, 25000, 20000, 30000]
    private static let kimiWorkTotals = [3000, 5000, 5000, 9000, 7000, 6000, 12000, 8000, 13000, 10000, 8000, 16000, 11000, 19000]
    private static let claudeTotals = [0, 3000, 0, 4000, 4000, 0, 5000, 4000, 6000, 5000, 0, 7000, 5000, 9000]
    private static let codexTotals = [0, 0, 0, 2000, 0, 0, 2000, 0, 3000, 0, 0, 4000, 0, 6000]

    private static var artifactJSON: String {
        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "yyyy-MM-dd"
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        let calendar = Calendar.current
        let today = Date()

        func dailyJSON(_ totals: [Int]) -> String {
            totals.enumerated().compactMap { index, total in
                guard total > 0,
                      let date = calendar.date(byAdding: .day, value: index - 13, to: today)
                else {
                    return nil
                }
                let dateText = dayFormatter.string(from: date)
                return #"{"date":"\#(dateText)","input":\#(total * 3 / 4),"output":\#(total / 4),"total":\#(total)}"#
            }
            .joined(separator: ",")
        }

        func agentJSON(
            id: String,
            name: String,
            totals: [Int],
            today: (input: Int, output: Int, cacheRead: Int, cacheCreation: Int, total: Int)
        ) -> String {
            """
            {"id":"\(id)","name":"\(name)","status":"ok",\
            "today":{"input":\(today.input),"output":\(today.output),\
            "cacheRead":\(today.cacheRead),"cacheCreation":\(today.cacheCreation),"total":\(today.total)},\
            "daily":[\(dailyJSON(totals))],"hours":\(Array(repeating: 0, count: 24))}
            """
        }

        let generatedAt = ISODate.string(from: today)
        return """
        {"schemaVersion":1,"module":"agent-usage","generatedAt":"\(generatedAt)",\
        "agents":[
        \(agentJSON(id: "kimi-code-cli", name: "Kimi Code CLI", totals: kimiCodeTotals,
                    today: (98000, 14000, 20000, 7000, 98000))),
        \(agentJSON(id: "kimi-work", name: "Kimi Work", totals: kimiWorkTotals,
                    today: (34000, 6000, 8000, 3000, 52000))),
        \(agentJSON(id: "claude-code", name: "Claude Code", totals: claudeTotals,
                    today: (18000, 3000, 4000, 1200, 21000))),
        \(agentJSON(id: "codex", name: "Codex", totals: codexTotals,
                    today: (9000, 2000, 2000, 800, 13000)))
        ],"services":[],"totalCostUsd":0.375}
        """
    }
}

#Preview("用量卡 · 完整数据") {
    UsageHeroCard(viewModel: UsageHeroPreviewFixture.makeViewModel())
        .padding(15)
        .frame(width: 400)
        .background(Color(hex: "#e9e4ef"))
}
#endif
