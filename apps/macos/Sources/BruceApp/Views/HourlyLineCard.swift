import Foundation
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// Agent 用量卡 (design/03 规则 36 · C334, S2 + M1 + 极简空态 + C295 原位动效):
/// - 顶栏 S2 纯明暗选卡: 全部 `2×2` 网格图标 + 各活跃 Agent 18pt 无框原色品牌图标（全 4 套主题与设置页一致，
///   去外层彩色环与描边、去文件夹凹槽），选中全彩高亮微放大、未选中柔和退后，右侧固定刷新按钮，
///   下方仅保留单条 1pt 直线分隔线；
/// - 身份行: 左侧标题 + 活跃/占比胶囊（原位动效），右侧为与 Token 卡同款的强调色「模型用量 →」深链；
/// - 3-KPI 微卡: 精调 15pt/11pt 字阶与 1:1.22:84pt 均衡列宽（长金额不挤边），移除命中率底部绿线；
/// - 趋势图: 24时 / 14日切换（全盘堆叠柱 / 单 Agent 面积折线与 14 日柱）；
/// - 下方 M1 单行紧凑模型列表: 去掉项目分布、Agent 排行与 Token 构成，全部页与单 Agent 页统一展示最多 10 种模型
///   （14pt 无框厂商图标 + 模型名 + 占比条 + 用量 + 无 `≈` 输出速度）；
/// - 空态: 今日暂无（有历史）保持同构卡 + 14D/24H 切换 + 单行「今日暂无用量」；无数据展示 24 格静默柱状基线 + 单行「暂无 Agent 用量」；
/// - 收起态: Top-3 无框原色 Agent 芯片组 + 原位动效总量；
/// - 颜色、字体与圆角一律取自 `ThemeSpec`，视图层零主题名分支。
struct HourlyLineCard: View {
    let viewModel: HourlyLineViewModel
    /// 14 日全员堆叠柱数据 (UsageHeroViewModel.days); 为空时隐藏历史趋势.
    let dailyDays: [UsageChartDay]
    /// 保留既有装配签名兼容.
    let dailyLegend: [UsageLegendItem]

    /// 卡片收起态: 收起时渲染标题行 + Top-3 无框原色 Agent 芯片组.
    var isCollapsed: Bool = false
    var onToggleCollapse: () -> Void = {}
    /// C271: Tab 模式隐藏卡内标题行; 栈模式默认 true.
    var showsHeader: Bool = true
    /// C334: 身份行右侧「模型用量 →」深链回调, 直达设置中心「模型用量」页.
    var onOpenModelUsage: (() -> Void)? = nil
    /// C212: 卡片内刷新入口 (Agent 用量模块).
    var onRefresh: () -> Void = {}
    /// C212: 刷新中禁用并旋转图标.
    var isRefreshing: Bool = false
    /// C044 / C295: 面板可见性门控, 隐藏时不挂载刷新旋转与原位更新动效.
    var panelVisible: Bool = true

    @Environment(\.motionSuppressed) var motionSuppressed
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.theme) var theme

    /// 展开态自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0
    /// 顶部纯明暗选卡当前选中项: 默认落在「全部」总览.
    @State private var selectedTab: AgentCardTab = .all
    /// 趋势图周期切换: 有今日数据时默认 24时, 今日暂无但有历史时默认 14日.
    @State var chartSpan: AgentChartSpan = .hours24
    /// 趋势图悬停列索引 (0..<24 或 0..<14).
    @State var hoveredChartIndex: Int?
    /// 顶部图标悬停态.
    @State private var hoveredTab: AgentCardTab?
    /// 模型行悬停模型名.
    @State var hoveredModelName: String?

    enum AgentCardTab: Hashable {
        case all
        case agent(String)
    }

    enum AgentChartSpan: Equatable {
        case hours24
        case days14
    }

    /// 24 格静默基线高度节奏 (完全无数据时呼应卡片自身柱图视觉语汇).
    static let emptyGhostBarHeights: [CGFloat] = [
        3, 4, 3, 2, 2, 2, 3, 5, 9, 14, 18, 12, 6, 8, 15, 11, 13, 9, 5, 4, 3, 6, 3, 2,
    ]

    init(
        viewModel: HourlyLineViewModel,
        dailyDays: [UsageChartDay] = [],
        dailyLegend: [UsageLegendItem] = [],
        initiallyExpandedAgentIDs: Set<String>? = nil,
        isCollapsed: Bool = false,
        showsHeader: Bool = true,
        onToggleCollapse: @escaping () -> Void = {},
        onOpenModelUsage: (() -> Void)? = nil,
        onRefresh: @escaping () -> Void = {},
        isRefreshing: Bool = false,
        panelVisible: Bool = true
    ) {
        self.viewModel = viewModel
        self.dailyDays = dailyDays
        self.dailyLegend = dailyLegend
        self.isCollapsed = isCollapsed
        self.showsHeader = showsHeader
        self.onToggleCollapse = onToggleCollapse
        self.onOpenModelUsage = onOpenModelUsage
        self.onRefresh = onRefresh
        self.isRefreshing = isRefreshing
        self.panelVisible = panelVisible
        if let firstID = initiallyExpandedAgentIDs?.first,
           viewModel.rows.contains(where: { $0.agentID == firstID }) {
            _selectedTab = State(initialValue: .agent(firstID))
        } else {
            _selectedTab = State(initialValue: .all)
        }
        let initialSpan: AgentChartSpan = (viewModel.isEmptyToday && dailyDays.contains { $0.total > 0 })
            ? .days14
            : .hours24
        _chartSpan = State(initialValue: initialSpan)
    }

    /// 当前聚焦的单 Agent; 若选中的 Agent 已不在今日列表中则平滑回落到「全部」.
    var focusedAgent: HourlyAgentRow? {
        guard case let .agent(agentID) = selectedTab else { return nil }
        return viewModel.rows.first(where: { $0.agentID == agentID })
    }

    private var activeTab: AgentCardTab {
        focusedAgent != nil ? selectedTab : .all
    }

    /// 近 14 日是否存在任何非零用量; 无历史时进入极简无数据态.
    var hasHistory: Bool {
        dailyDays.contains { $0.total > 0 }
    }

    /// C295 同源动效门控: 仅面板可见且未减弱动态效果时播放原位数据过渡.
    var allowsDataUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                CollapsibleCardHeader(
                    title: "Agent 用量",
                    isCollapsed: isCollapsed,
                    onToggle: onToggleCollapse,
                    cardID: .hourly
                ) {
                    EmptyView()
                } mini: {
                    collapsedMini
                }
            }
            // C148: 正文高度是显式可动画值, 由标题行按钮的同一条 withAnimation 驱动.
            ZStack(alignment: .top) {
                if !isCollapsed {
                    expandedContent
                        .readingNaturalHeight(into: $expandedHeight)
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
        .clipped()
        .onChange(of: viewModel.rows.map(\.agentID)) { _, ids in
            if case let .agent(id) = selectedTab, !ids.contains(id) {
                selectedTab = .all
            }
            hoveredChartIndex = nil
            hoveredModelName = nil
        }
        .onChange(of: viewModel.isEmptyToday) { _, isEmpty in
            if isEmpty && hasHistory {
                chartSpan = .days14
            } else if !isEmpty {
                chartSpan = .hours24
            }
            hoveredChartIndex = nil
            hoveredModelName = nil
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                hoveredChartIndex = nil
                hoveredTab = nil
                hoveredModelName = nil
            }
        }
    }

    // MARK: - 收起态 Top-3 无框原色芯片组

    @ViewBuilder
    private var collapsedMini: some View {
        if viewModel.isEmptyToday {
            Text(hasHistory ? "今日暂无" : "暂无用量")
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                .foregroundStyle(theme.tertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .transition(.opacity)
        } else {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ForEach(Array(viewModel.rows.prefix(3).enumerated()), id: \.element.agentID) { idx, row in
                    HStack(spacing: 4) {
                        AgentBrandBadge(
                            asset: AgentBrandPalette.asset(forAgent: row.agentID),
                            seriesHex: row.color.hex,
                            size: 12,
                            agentID: row.agentID,
                            followsTheme: false,
                            fallbackMonogram: Self.monogram(row.name),
                            usesBrandChrome: true,
                            frameless: true
                        )
                        AnimatedUsageMetric(
                            text: row.todayTotalText,
                            value: .tokenCount(Double(row.todayTotal)),
                            panelVisible: panelVisible,
                            duration: 0.36,
                            delay: Double(idx) * 0.02
                        ) { displayed, pulse, opacity in
                            Text(displayed)
                                .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                                .monospacedDigit()
                                .foregroundStyle(theme.primary)
                                .overlay {
                                    Text(displayed)
                                        .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                                        .monospacedDigit()
                                        .foregroundStyle(theme.accent)
                                        .opacity(0.45 * pulse)
                                }
                                .scaleEffect(1 + 0.025 * pulse, anchor: .trailing)
                                .opacity(opacity)
                                .lineLimit(1)
                        }
                    }
                    .fixedSize()
                }
                if viewModel.rows.count > 3 {
                    Text("+\(viewModel.rows.count - 3)")
                        .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                        .monospacedDigit()
                        .foregroundStyle(theme.tertiary)
                        .fixedSize()
                }
            }
            .transition(.opacity)
        }
    }

    // MARK: - 展开态主体

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !viewModel.rows.isEmpty {
                selectorBar(activeOnly: false)
                if let agent = focusedAgent {
                    singleAgentCabin(agent)
                } else {
                    allAgentsCabin
                }
            } else if hasHistory {
                selectorBar(activeOnly: true)
                emptyTodayWithHistoryCabin
            } else {
                emptyNoneCabin
            }
        }
        .padding(.top, showsHeader ? 7 : 0)
    }

    // MARK: - 顶部 S2 纯明暗无框图标选择条 + 单条 1pt 直线分隔线

    private func selectorBar(activeOnly: Bool) -> some View {
        let showScroll = !activeOnly && viewModel.rows.count > 8
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                if showScroll {
                    ScrollView(.horizontal, showsIndicators: false) {
                        selectorIconsStrip(activeOnly: activeOnly)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 24)
                } else {
                    selectorIconsStrip(activeOnly: activeOnly)
                }

                Spacer(minLength: 4)
                refreshIconButton
            }
            .frame(minHeight: 24)

            hairlineDivider
        }
    }

    private func selectorIconsStrip(activeOnly: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            allSelectorButton(isEmptyToday: activeOnly)
            if !activeOnly {
                ForEach(viewModel.rows, id: \.agentID) { row in
                    agentSelectorButton(row)
                }
            }
        }
        .padding(.vertical, 1)
        .dashboardStackReorderExcludeControl()
    }

    private var litGlowColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.24) : Color.black.opacity(0.18)
    }

    private func allSelectorButton(isEmptyToday: Bool) -> some View {
        let isSelected = isEmptyToday || activeTab == .all
        let isHovered = !isEmptyToday && hoveredTab == .all
        return Button {
            if !isEmptyToday {
                selectTab(.all)
            }
        } label: {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(isSelected ? theme.display : (isHovered ? theme.primary : theme.secondary))
                .opacity(isSelected ? 1.0 : (isHovered ? 0.86 : 0.38))
                .scaleEffect(isSelected ? 1.08 : (isHovered ? 1.02 : 0.94))
                .shadow(color: isSelected ? litGlowColor : .clear, radius: isSelected ? 5 : 0, x: 0, y: 0)
                .animation(motionSuppressed ? nil : .easeOut(duration: 0.16), value: isSelected)
                .animation(motionSuppressed ? nil : .easeOut(duration: 0.14), value: isHovered)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredTab = .all
            } else if hoveredTab == .all {
                hoveredTab = nil
            }
        }
        .help(isEmptyToday ? "全部 · 今日暂无活跃" : "全部 · \(viewModel.rows.count) 个活跃")
        .accessibilityLabel(isEmptyToday ? "全部 Agent，今日暂无活跃" : "全部 Agent，共 \(viewModel.rows.count) 个活跃")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func agentSelectorButton(_ row: HourlyAgentRow) -> some View {
        let tab = AgentCardTab.agent(row.agentID)
        let isSelected = activeTab == tab
        let isHovered = hoveredTab == tab
        return Button {
            selectTab(tab)
        } label: {
            AgentBrandBadge(
                asset: AgentBrandPalette.asset(forAgent: row.agentID),
                seriesHex: row.color.hex,
                size: AgentBrandBadge.configurationSize,
                agentID: row.agentID,
                followsTheme: false,
                fallbackMonogram: Self.monogram(row.name),
                usesBrandChrome: true,
                frameless: true
            )
            .saturation(isSelected || isHovered ? 1.0 : 0.35)
            .opacity(isSelected ? 1.0 : (isHovered ? 0.86 : 0.38))
            .scaleEffect(isSelected ? 1.08 : (isHovered ? 1.02 : 0.94))
            .shadow(color: isSelected ? litGlowColor : .clear, radius: isSelected ? 5 : 0, x: 0, y: 0)
            .animation(motionSuppressed ? nil : .easeOut(duration: 0.16), value: isSelected)
            .animation(motionSuppressed ? nil : .easeOut(duration: 0.14), value: isHovered)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredTab = tab
            } else if hoveredTab == tab {
                hoveredTab = nil
            }
        }
        .help("\(row.name) · \(Self.sharePercentText(row.share))")
        .accessibilityLabel("\(row.name)，占 \(Self.sharePercentText(row.share))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    func selectTab(_ tab: AgentCardTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        hoveredChartIndex = nil
        hoveredModelName = nil
    }

    // MARK: - 身份行（保留标题与占比/活跃胶囊，右侧替换为「模型用量 →」深链）

    func identityHeaderRow(
        title: String,
        pillText: String
    ) -> some View {
        let pillCorner: CGFloat = theme.usesInstrumentType ? 2 : 99
        return HStack(alignment: .center, spacing: 6) {
            Text(title)
                .font(theme.font(.title, instrument: NothingFont.ui(12.5, weight: .semibold)))
                .foregroundStyle(theme.display)
                .lineLimit(1)

            AnimatedUsagePulseBox(
                triggerKey: pillText,
                panelVisible: panelVisible,
                duration: 0.36
            ) { boxPulse in
                AnimatedUsageMetric(
                    text: pillText,
                    value: UsageMetricAnimator.parseIdentityPill(pillText),
                    panelVisible: panelVisible,
                    duration: 0.36
                ) { displayed, pulse, opacity in
                    Text(displayed)
                        .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(theme.chipCurrentInk)
                        .overlay {
                            Text(displayed)
                                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(theme.accent)
                                .opacity(0.45 * pulse)
                        }
                        .opacity(opacity)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            theme.chipCurrentFill,
                            in: RoundedRectangle(cornerRadius: pillCorner, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: pillCorner, style: .continuous)
                                .strokeBorder(theme.accent.opacity(0.32 * boxPulse), lineWidth: 1)
                        }
                }
            }
            .fixedSize()

            Spacer(minLength: 6)

            if let onOpenModelUsage {
                Button(action: onOpenModelUsage) {
                    HStack(spacing: 2.5) {
                        Text("模型用量")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(theme.font(.microStrong, instrument: NothingFont.mono(9, weight: .semibold)))
                    .tracking(theme.tracking(0.5))
                    .foregroundStyle(theme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("前往设置中心「模型用量」查看完整明细")
                .accessibilityLabel("前往设置中心模型用量")
                .dashboardStackReorderExcludeControl()
            }
        }
        .frame(minHeight: 19)
    }

    // MARK: - 3 列均衡 KPI 微卡（15pt/11pt 字阶 · 1:1.22:84pt 列宽 · 无命中率底绿线 · C295 原位动效）

    func kpiThreeRow(
        tokenLabel: String,
        tokenValue: Int,
        tokenText: String,
        tokenAccent: Color,
        costLabel: String,
        costText: String?,
        cacheLabel: String,
        cacheText: String,
        cacheRate: Double?,
        muted: Bool = false
    ) -> some View {
        let radius = CGFloat(theme.innerRadius)
        let costDisplay = costText ?? "—"
        let mutedColor = theme.tertiary.opacity(0.72)

        return KPIColumnsLayout(gap: 5.5, trailingWidth: 84) {
            // KPI 1: 用量
            kpiAnimatedTile(
                label: tokenLabel,
                triggerKey: tokenText,
                radius: radius,
                delay: 0
            ) {
                AnimatedUsageMetric(
                    text: tokenText,
                    value: muted ? nil : .tokenCount(Double(tokenValue)),
                    panelVisible: panelVisible,
                    duration: 0.42,
                    delay: 0
                ) { displayed, pulse, opacity in
                    let parts = Self.splitNumberUnit(displayed)
                    kpiNumUnitText(
                        main: parts.main,
                        unit: parts.unit,
                        color: muted ? mutedColor : tokenAccent,
                        pulse: pulse,
                        opacity: opacity
                    )
                }
            }

            // KPI 2: 费用（最宽列，容纳长金额如 ¥1424.542 不缩字）
            kpiAnimatedTile(
                label: costLabel,
                triggerKey: costDisplay,
                radius: radius,
                delay: 0.024
            ) {
                AnimatedUsageMetric(
                    text: costDisplay,
                    value: muted ? nil : UsageMetricAnimator.parseCurrency(costDisplay),
                    panelVisible: panelVisible,
                    duration: 0.38,
                    delay: 0.024
                ) { displayed, pulse, opacity in
                    let parts = Self.splitCurrency(displayed == "—" ? nil : displayed)
                    kpiCurrencyText(
                        prefix: parts.prefix,
                        main: parts.main,
                        color: (!muted && costText != nil) ? theme.display : mutedColor,
                        pulse: pulse,
                        opacity: opacity
                    )
                }
            }

            // KPI 3: 缓存命中（无底部绿线，三卡对称）
            kpiAnimatedTile(
                label: cacheLabel,
                triggerKey: cacheText,
                radius: radius,
                delay: 0.048
            ) {
                AnimatedUsageMetric(
                    text: cacheText,
                    value: muted ? nil : UsageMetricAnimator.parsePercent(cacheText),
                    panelVisible: panelVisible,
                    duration: 0.38,
                    delay: 0.048
                ) { displayed, pulse, opacity in
                    let parts = Self.splitNumberUnit(displayed)
                    kpiNumUnitText(
                        main: parts.main,
                        unit: parts.unit,
                        color: (!muted && cacheRate != nil) ? theme.statusOK : mutedColor,
                        pulse: pulse,
                        opacity: opacity
                    )
                }
            }
        }
        .frame(height: 44)
    }

    private func kpiNumUnitText(
        main: String,
        unit: String,
        color: Color,
        pulse: Double,
        opacity: Double
    ) -> some View {
        let base = HStack(alignment: .firstTextBaseline, spacing: 1.5) {
            Text(main)
                .font(theme.font(.kpiMetric, instrument: NothingFont.display(15, weight: .bold)))
            if !unit.isEmpty {
                Text(unit)
                    .font(theme.font(.kpiUnit, instrument: NothingFont.display(11, weight: .bold)))
                    .opacity(0.78)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.82)

        return base
            .foregroundStyle(color)
            .overlay {
                base
                    .foregroundStyle(theme.accent)
                    .opacity(0.45 * pulse)
            }
            .scaleEffect(1 + 0.025 * pulse, anchor: .leading)
            .opacity(opacity)
    }

    private func kpiCurrencyText(
        prefix: String,
        main: String,
        color: Color,
        pulse: Double,
        opacity: Double
    ) -> some View {
        let base = HStack(alignment: .firstTextBaseline, spacing: 1.5) {
            if !prefix.isEmpty {
                Text(prefix)
                    .font(theme.font(.kpiUnit, instrument: NothingFont.display(11, weight: .bold)))
                    .opacity(0.78)
            }
            Text(main)
                .font(theme.font(.kpiMetric, instrument: NothingFont.display(15, weight: .bold)))
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.82)

        return base
            .foregroundStyle(color)
            .overlay {
                base
                    .foregroundStyle(theme.accent)
                    .opacity(0.45 * pulse)
            }
            .scaleEffect(1 + 0.025 * pulse, anchor: .leading)
            .opacity(opacity)
    }

    private func kpiAnimatedTile<Value: View>(
        label: String,
        triggerKey: String,
        radius: CGFloat,
        delay: Double,
        @ViewBuilder value: @escaping () -> Value
    ) -> some View {
        AnimatedUsagePulseBox(
            triggerKey: triggerKey,
            panelVisible: panelVisible,
            duration: 0.38,
            delay: delay
        ) { pulse in
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(theme.font(.agentAxis, instrument: NothingFont.mono(8.5)))
                    .foregroundStyle(theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                value()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(theme.chipFill)
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(theme.accent.opacity(0.06 * pulse))
                }
            }
            .overlay {
                ZStack {
                    if theme.usesInstrumentType {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(theme.border, lineWidth: 1)
                    }
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.28 * pulse), lineWidth: 1)
                }
            }
        }
    }

    // MARK: - M1 单行紧凑模型列表（全部页与单 Agent 页共用，最多 10 种，厂商图标 + 用量 + 无 ≈ 速度）

    func modelsListSection(_ models: [DistributionBar], colorAgentID: String) -> some View {
        let displayed = Array(models.prefix(10))
        return VStack(spacing: 2) {
            ForEach(Array(displayed.enumerated()), id: \.element.name) { index, bar in
                modelRow(bar, index: index, colorAgentID: colorAgentID)
            }
        }
    }

    private func modelRow(_ bar: DistributionBar, index: Int, colorAgentID: String) -> some View {
        let isHovered = hoveredModelName == bar.name
        let barColor = theme.shareColor(colorAgentID, index: index)
        let stagger = Double(min(index, 5)) * 0.018
        let tooltip = "\(bar.name) · \(Self.sharePercentText(bar.share))\(bar.costText.map { " · \($0)" } ?? "")\(bar.speedTokensPerSecond != nil ? " · 输出速率 \(bar.speedText)" : " · 暂无速率样本")"

        return HStack(spacing: 6) {
            HStack(spacing: 6) {
                AgentBrandBadge(
                    asset: AgentBrandPalette.asset(forModelKey: bar.name),
                    seriesHex: PanelAgentColor.resolve(agentID: bar.name).hex,
                    size: 14,
                    followsTheme: false,
                    fallbackMonogram: Self.monogram(bar.name),
                    usesBrandChrome: true,
                    frameless: true
                )
                Text(bar.name)
                    .font(theme.font(.agentRow, instrument: NothingFont.mono(9.5)))
                    .foregroundStyle(theme.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: 128, alignment: .leading)

            inlineProgressBar(
                share: max(0.04, min(1.0, bar.share)),
                color: barColor,
                height: 3
            )
            .frame(maxWidth: .infinity)

            AnimatedUsageMetric(
                text: bar.totalText,
                value: .tokenCount(Double(bar.total)),
                panelVisible: panelVisible,
                duration: 0.38,
                delay: stagger
            ) { displayed, pulse, opacity in
                Text(displayed)
                    .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                    .monospacedDigit()
                    .foregroundStyle(theme.primary)
                    .overlay {
                        Text(displayed)
                            .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(theme.accent)
                            .opacity(0.45 * pulse)
                    }
                    .scaleEffect(1 + 0.025 * pulse, anchor: .trailing)
                    .opacity(opacity)
                    .lineLimit(1)
            }
            .frame(width: 46, alignment: .trailing)

            AnimatedUsageMetric(
                text: bar.speedText,
                value: UsageMetricAnimator.parseSpeed(bar.speedText),
                panelVisible: panelVisible,
                duration: 0.38,
                delay: stagger + 0.02
            ) { displayed, pulse, opacity in
                Text(displayed)
                    .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(
                        bar.speedTokensPerSecond != nil ? theme.speedInk : theme.tertiary.opacity(0.65)
                    )
                    .overlay {
                        Text(displayed)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                            .fontWeight(.medium)
                            .monospacedDigit()
                            .foregroundStyle(theme.accent)
                            .opacity(0.45 * pulse)
                    }
                    .scaleEffect(1 + 0.025 * pulse, anchor: .trailing)
                    .opacity(opacity)
                    .lineLimit(1)
            }
            .frame(width: 42, alignment: .trailing)
        }
        .frame(height: 22)
        .padding(.horizontal, 4)
        .background(
            isHovered ? theme.controlFill.opacity(0.55) : Color.clear,
            in: RoundedRectangle(cornerRadius: CGFloat(theme.innerRadius), style: .continuous)
        )
        .padding(.horizontal, -4)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredModelName = bar.name
            } else if hoveredModelName == bar.name {
                hoveredModelName = nil
            }
        }
        .help(tooltip)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 趋势图共享控件

    func peakReadoutView(label: String, valueText: String) -> some View {
        HStack(spacing: 0) {
            Text("峰值 \(label) · ")
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                .foregroundStyle(theme.secondary)
            AnimatedUsageMetric(
                text: valueText,
                value: UsageMetricAnimator.parseTokenCount(valueText),
                panelVisible: panelVisible,
                duration: 0.38,
                delay: 0.03
            ) { displayed, pulse, opacity in
                Text(displayed)
                    .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                    .foregroundStyle(theme.secondary)
                    .overlay {
                        Text(displayed)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                            .foregroundStyle(theme.accent)
                            .opacity(0.45 * pulse)
                    }
                    .opacity(opacity)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
    }

    var chartSpanSegmentedControl: some View {
        let trackRadius = CGFloat(theme.segmentTrackRadius)
        let thumbRadius = CGFloat(theme.segmentThumbRadius)
        return HStack(spacing: 2) {
            spanSegmentButton(.hours24, title: theme.usesInstrumentType ? "24H" : "24时", thumbRadius: thumbRadius)
            spanSegmentButton(.days14, title: theme.usesInstrumentType ? "14D" : "14日", thumbRadius: thumbRadius)
        }
        .padding(2)
        .background(
            theme.segmentTrack,
            in: RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
                .strokeBorder(theme.segmentBorder, lineWidth: 1)
        }
        .dashboardStackReorderExcludeControl()
    }

    private func spanSegmentButton(_ span: AgentChartSpan, title: String, thumbRadius: CGFloat) -> some View {
        let isActive = chartSpan == span
        return Button {
            guard chartSpan != span else { return }
            chartSpan = span
            hoveredChartIndex = nil
        } label: {
            Text(title)
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: isActive ? .bold : .regular)))
                .fontWeight(isActive ? .semibold : .regular)
                .foregroundStyle(isActive ? theme.segmentActiveInk : theme.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    isActive ? theme.segmentActive : Color.clear,
                    in: RoundedRectangle(cornerRadius: thumbRadius, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var chartAxisRow: some View {
        HStack {
            if chartSpan == .hours24 {
                Text("00:00")
                Spacer()
                Text("06:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("18:00")
                Spacer()
                Text("23:00")
            } else {
                Text("14 天前")
                Spacer()
                Text("7 天前")
                Spacer()
                Text("今天")
            }
        }
        .font(theme.font(.agentAxis, instrument: NothingFont.mono(8.5)))
        .monospacedDigit()
        .foregroundStyle(theme.tertiary)
    }

    func inlineProgressBar(share: Double, color: Color, height: CGFloat) -> some View {
        let radius = CGFloat(theme.barRadius)
        let clamped = min(max(share, 0), 1)
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(theme.shareTrack)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, proxy.size.width * clamped))
                    .animation(
                        allowsDataUpdateAnimation
                            ? .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38)
                            : nil,
                        value: clamped
                    )
            }
        }
        .frame(height: height)
    }

    var hairlineDivider: some View {
        theme.border
            .frame(height: 1)
    }

    // MARK: - 刷新按钮与极简空态 (C212 / C334)

    private var showsRefreshProgress: Bool {
        isRefreshing
            && DashboardPanelAnimationPolicy.allowsRefreshProgress(panelVisible: panelVisible)
    }

    var refreshIconButton: some View {
        Button(action: onRefresh) {
            FullTurnSpinningIcon(
                systemName: "arrow.clockwise",
                isSpinning: showsRefreshProgress,
                panelVisible: panelVisible,
                font: .system(size: 10, weight: .semibold)
            )
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.quiet)
        .opacity(isRefreshing && !showsRefreshProgress ? 0.45 : 1)
        .disabled(isRefreshing)
        .help("刷新 Agent 用量")
        .accessibilityLabel("刷新 Agent 用量")
        .dashboardStackReorderExcludeControl()
    }

    /// 极简无数据空态 (无近 14 日历史): 右上刷新按钮 + 居中 24 格静默柱状基线 + 单行「暂无 Agent 用量」.
    var emptyNoneCabin: some View {
        let barCorner = CGFloat(min(theme.barRadius, 2))
        return VStack(spacing: 10) {
            HStack {
                Spacer(minLength: 0)
                refreshIconButton
            }
            .frame(minHeight: 20)

            VStack(spacing: 12) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(Self.emptyGhostBarHeights.enumerated()), id: \.offset) { _, h in
                        RoundedRectangle(cornerRadius: barCorner, style: .continuous)
                            .fill(theme.columnTrack)
                            .frame(maxWidth: .infinity)
                            .frame(height: h)
                    }
                }
                .frame(width: 168, height: 24, alignment: .bottom)
                .opacity(0.85)
                .accessibilityHidden(true)

                Text("暂无 Agent 用量")
                    .font(theme.font(.name, instrument: NothingFont.ui(11.5, weight: .medium)))
                    .foregroundStyle(theme.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .padding(.bottom, 16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Agent 用量，暂无 Agent 用量")
        }
    }

    // MARK: - 文本辅助

    static func monogram(_ name: String) -> String {
        String(name.prefix(1)).uppercased()
    }

    static func sharePercentText(_ share: Double) -> String {
        if share > 0, share < 0.005 {
            return "<1%"
        }
        return String(format: "%.0f%%", share * 100)
    }

    /// 拆分 "98.4M" -> ("98.4", "M"), "83%" -> ("83", "%").
    static func splitNumberUnit(_ text: String) -> (main: String, unit: String) {
        let main = String(text.prefix { $0.isNumber || $0 == "." || $0 == "," })
        guard !main.isEmpty else { return (text, "") }
        let unit = String(text.dropFirst(main.count))
        return (main, unit)
    }

    /// 拆分 "¥28.38" / "$28.38" -> ("¥"/"$", "28.38"), nil -> ("", "—").
    static func splitCurrency(_ text: String?) -> (prefix: String, main: String) {
        guard let text, !text.isEmpty else { return ("", "—") }
        if text.hasPrefix("¥") || text.hasPrefix("$") {
            return (String(text.prefix(1)), String(text.dropFirst()))
        }
        return ("", text)
    }

    private static let dateParser: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    static func dayLabelWithWeekday(_ dateKey: String) -> String {
        let parts = dateKey.split(separator: "-")
        let short = parts.count == 3 ? "\(parts[1])/\(parts[2])" : dateKey
        guard let date = dateParser.date(from: dateKey) else { return short }
        let idx = Calendar.current.component(.weekday, from: date) - 1
        guard weekdays.indices.contains(idx) else { return short }
        return "\(short) \(weekdays[idx])"
    }
}

/// 3 列均衡 KPI 布局 (1 : 1.22 : 84pt): 纯 `Layout` 协议单遍测量, 零 `GeometryReader` 高度回环。
private struct KPIColumnsLayout: Layout {
    let gap: CGFloat
    let trailingWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let width = proposal.width ?? 336
        let height = proposal.height ?? 44
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard subviews.count == 3 else { return }
        let remaining = max(bounds.width - trailingWidth - gap * 2, 120)
        let firstWidth = floor(remaining * (1.0 / 2.22))
        let secondWidth = max(remaining - firstWidth, 60)
        let widths = [firstWidth, secondWidth, trailingWidth]
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width + gap
        }
    }
}
