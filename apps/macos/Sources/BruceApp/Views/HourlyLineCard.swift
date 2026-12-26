import Foundation
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// Agent 用量卡 (design/03 规则 36 · T60, 方案 C + C3 + A1):
/// - 单层卡片内嵌纯图标相连文件夹页签（全部 2×2 网格图标 + 各活跃 Agent 18pt 图标，无内套卡片），
///   右侧固定刷新入口；
/// - 「全部」页 (A1)：同构身份行 + 3-KPI 微卡 + 24时/14日全员堆叠趋势图 + 全景占比与可点击排行 + 跨 Agent 2×2 项目胶囊；
/// - 单 Agent 页 (C3)：同构身份行 + 3-KPI 微卡 + 24时/14日专属图 + Token 构成带 + 模型全宽单行 + 项目 2×2 胶囊；
/// - 收起态：Top-3 活跃 Agent 紧凑芯片组 + 超出 `+N` 计数；
/// - 颜色、字体、圆角与顶栏徽章样式一律取自 `ThemeSpec`，视图层零主题名分支。
struct HourlyLineCard: View {
    let viewModel: HourlyLineViewModel
    /// 14 日全员堆叠柱数据 (UsageHeroViewModel.days); 为空时隐藏历史趋势.
    let dailyDays: [UsageChartDay]
    /// 保留既有装配签名兼容（新架构由顶栏图标页签与排行直接表达 Agent 身份）.
    let dailyLegend: [UsageLegendItem]

    /// 卡片收起态 (定稿方案 C): 收起时渲染标题行 + Top-3 Agent 芯片组.
    var isCollapsed: Bool = false
    var onToggleCollapse: () -> Void = {}
    /// C271: Tab 模式隐藏卡内标题行; 栈模式默认 true.
    var showsHeader: Bool = true
    /// C212: 卡片内刷新入口 (Agent 用量模块).
    var onRefresh: () -> Void = {}
    /// C212: 刷新中禁用并旋转图标.
    var isRefreshing: Bool = false
    /// C044: 面板可见性门控, 隐藏时不挂载刷新旋转动效.
    var panelVisible: Bool = true

    @Environment(\.motionSuppressed) private var motionSuppressed
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.theme) private var theme

    /// 展开态自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0
    /// 顶部纯图标相连页签当前选中项: 默认落在「全部」(A1 总览).
    @State private var selectedTab: AgentCardTab = .all
    /// 趋势图周期切换: 24时 / 14日.
    @State private var chartSpan: AgentChartSpan = .hours24
    /// 趋势图悬停列索引 (0..<24 或 0..<14).
    @State private var hoveredChartIndex: Int?
    /// 全部页悬停的 Agent ID (占比条 / 排行行与堆叠图三向联动).
    @State private var hoveredAllAgentID: String?
    /// 单 Agent 页悬停的 Token 构成段.
    @State private var hoveredTokenPart: TokenPartKind?
    /// 顶部页签悬停态.
    @State private var hoveredTab: AgentCardTab?

    private enum AgentCardTab: Hashable {
        case all
        case agent(String)
    }

    private enum AgentChartSpan: Equatable {
        case hours24
        case days14
    }

    private enum TokenPartKind: CaseIterable, Equatable {
        case input
        case output
        case cacheRead
        case cacheCreation

        var shortLabel: String {
            switch self {
            case .input: "入"
            case .output: "出"
            case .cacheRead: "缓读"
            case .cacheCreation: "缓写"
            }
        }

        var fullLabel: String {
            switch self {
            case .input: "原始输入"
            case .output: "输出生成"
            case .cacheRead: "缓存读取"
            case .cacheCreation: "缓存写入"
            }
        }

        var tierIndex: Int {
            switch self {
            case .input: 0
            case .output: 1
            case .cacheRead: 2
            case .cacheCreation: 3
            }
        }
    }

    init(
        viewModel: HourlyLineViewModel,
        dailyDays: [UsageChartDay] = [],
        dailyLegend: [UsageLegendItem] = [],
        initiallyExpandedAgentIDs: Set<String>? = nil,
        isCollapsed: Bool = false,
        showsHeader: Bool = true,
        onToggleCollapse: @escaping () -> Void = {},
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
        self.onRefresh = onRefresh
        self.isRefreshing = isRefreshing
        self.panelVisible = panelVisible
        if let firstID = initiallyExpandedAgentIDs?.first,
           viewModel.rows.contains(where: { $0.agentID == firstID }) {
            _selectedTab = State(initialValue: .agent(firstID))
        } else {
            _selectedTab = State(initialValue: .all)
        }
    }

    /// 当前聚焦的单 Agent; 若选中的 Agent 已不在今日列表中则平滑回落到「全部」.
    private var focusedAgent: HourlyAgentRow? {
        guard case let .agent(agentID) = selectedTab else { return nil }
        return viewModel.rows.first(where: { $0.agentID == agentID })
    }

    private var activeTab: AgentCardTab {
        focusedAgent != nil ? selectedTab : .all
    }

    /// 近 14 日是否存在任何非零用量; 无历史时隐藏历史条.
    private var hasHistory: Bool {
        dailyDays.contains { $0.total > 0 }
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
            hoveredAllAgentID = nil
            hoveredTokenPart = nil
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                hoveredChartIndex = nil
                hoveredAllAgentID = nil
                hoveredTokenPart = nil
                hoveredTab = nil
            }
        }
    }

    // MARK: - 收起态 Top-3 芯片组

    /// 收起态 (T60): Top-3 活跃 Agent 紧凑芯片 (`[徽章 + 今日总量]`) + 超出 `+N` 计数;
    /// 纯 SwiftUI 静态布局, 零 Swift Charts 折叠插值形变风险.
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
                ForEach(Array(viewModel.rows.prefix(3)), id: \.agentID) { row in
                    HStack(spacing: 4) {
                        AgentBrandBadge(
                            asset: AgentBrandPalette.asset(forAgent: row.agentID),
                            seriesHex: row.color.hex,
                            size: theme.usesInstrumentType ? 9.5 : 11,
                            agentID: row.agentID,
                            fallbackMonogram: Self.monogram(row.name)
                        )
                        Text(row.todayTotalText)
                            .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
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
                folderTabBar
            }

            if let agent = focusedAgent {
                singleAgentCabin(agent)
            } else {
                allAgentsCabin
            }
        }
        .padding(.top, showsHeader ? 7 : 0)
    }

    // MARK: - 顶部纯图标相连文件夹页签栏 (零内套卡片)

    private var folderTabBar: some View {
        let showScroll = viewModel.rows.count > 6
        return HStack(alignment: .bottom, spacing: 0) {
            if showScroll {
                ScrollView(.horizontal, showsIndicators: false) {
                    tabButtonsStrip
                }
                .scrollIndicators(.hidden)
                .frame(height: 31)
            } else {
                tabButtonsStrip
            }

            // 右侧底线延展 + 刷新按钮
            HStack(spacing: 0) {
                Spacer(minLength: 4)
                refreshIconButton
                    .padding(.bottom, 5)
            }
            .frame(maxWidth: .infinity, minHeight: 31, maxHeight: 31, alignment: .bottomTrailing)
            .overlay(alignment: .bottom) {
                theme.borderStrong.frame(height: 1)
            }
        }
        .frame(height: 31)
    }

    private var tabButtonsStrip: some View {
        HStack(alignment: .bottom, spacing: 0) {
            allFolderTabButton
            ForEach(viewModel.rows, id: \.agentID) { row in
                agentFolderTabButton(row)
            }
        }
        .dashboardStackReorderExcludeControl()
    }

    private var allFolderTabButton: some View {
        let isSelected = activeTab == .all
        let isHovered = hoveredTab == .all
        return Button {
            selectTab(.all)
        } label: {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? theme.accent : (isHovered ? theme.primary : theme.secondary))
                .opacity(isSelected ? 1 : (isHovered ? 0.95 : 0.65))
                .frame(width: 38, height: 31)
                .background(folderTabBackground(isSelected: isSelected, isHovered: isHovered, accent: theme.accent))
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
        .help("全部 · \(viewModel.rows.count) 个活跃")
        .accessibilityLabel("全部 Agent，共 \(viewModel.rows.count) 个活跃")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func agentFolderTabButton(_ row: HourlyAgentRow) -> some View {
        let tab = AgentCardTab.agent(row.agentID)
        let isSelected = activeTab == tab
        let isHovered = hoveredTab == tab
        let agentColor = theme.agentColor(row.agentID)
        return Button {
            selectTab(tab)
        } label: {
            AgentBrandBadge(
                asset: AgentBrandPalette.asset(forAgent: row.agentID),
                seriesHex: row.color.hex,
                size: 18,
                agentID: row.agentID,
                followsTheme: !theme.folderTabUsesTrueColor,
                fallbackMonogram: Self.monogram(row.name),
                usesBrandChrome: theme.folderTabUsesTrueColor,
                roundedFilled: true
            )
            .opacity(isSelected ? 1 : (isHovered ? 0.95 : 0.62))
            .frame(width: 38, height: 31)
            .background(folderTabBackground(isSelected: isSelected, isHovered: isHovered, accent: agentColor))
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

    /// 文件夹页签描边与底线: 选中态画左/上/右 1pt 线且底部开放, 未选中态仅画底边 1pt 线.
    @ViewBuilder
    private func folderTabBackground(isSelected: Bool, isHovered: Bool, accent: Color) -> some View {
        let radius = CGFloat(theme.folderTabRadius)
        ZStack(alignment: .bottom) {
            if !isSelected && isHovered {
                UnevenRoundedRectangle(
                    topLeadingRadius: radius,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: radius,
                    style: .continuous
                )
                .fill(theme.controlFill)
            }
            if isSelected {
                FolderTabOpenBottomStroke(radius: radius)
                    .stroke(theme.borderStrong, lineWidth: 1)
                if theme.folderTabShowsTopAccent {
                    VStack(spacing: 0) {
                        accent
                            .frame(height: 2)
                            .padding(.horizontal, 1)
                        Spacer(minLength: 0)
                    }
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: radius,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: radius,
                            style: .continuous
                        )
                    )
                }
            } else {
                theme.borderStrong
                    .frame(height: 1)
            }
        }
        // C294: 未选中且非悬停时 ZStack 仅含 1pt 底线，必须撑满页签高度并贴底对齐，
        // 避免 .background(...) 默认居中把底线画在图标正中间。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func selectTab(_ tab: AgentCardTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        hoveredChartIndex = nil
        hoveredAllAgentID = nil
        hoveredTokenPart = nil
    }

    // MARK: - 「全部」总览页 (A1 · 同构排行 + 项目胶囊)

    @ViewBuilder
    private var allAgentsCabin: some View {
        if viewModel.rows.isEmpty {
            emptyAllCabin
        } else {
            let summary = viewModel.allSummary
            let firstAgentColor = theme.agentColor(viewModel.rows[0].agentID)
            VStack(alignment: .leading, spacing: 6.5) {
                identityHeaderRow(
                    title: theme.usesInstrumentType ? "ALL AGENTS" : "全部 Agent",
                    pillText: "\(viewModel.rows.count) 活跃",
                    deltaText: summary.dayDeltaText,
                    deltaNegative: summary.dayDeltaNegative,
                    savingsText: summary.cacheSavingsText
                )

                kpiThreeRow(
                    tokenLabel: theme.usesInstrumentType ? "TOTAL" : "今日合计",
                    tokenText: summary.totalTokensText,
                    tokenAccent: theme.usesInstrumentType ? firstAgentColor : theme.display,
                    costLabel: theme.usesInstrumentType ? "TOTAL COST" : "合计费用",
                    costText: summary.costText,
                    cacheLabel: theme.usesInstrumentType ? "AVG CACHE" : "整体命中",
                    cacheText: summary.tokenComposition.cacheHitRateText,
                    cacheRate: summary.tokenComposition.cacheHitRate
                )

                allStackedTrendSection(summary: summary)

                hairlineDivider

                allAgentLeaderboardSection

                if !summary.projects.isEmpty {
                    hairlineDivider
                    projectChipsSection(
                        title: theme.usesInstrumentType ? "TOP PROJECTS" : "全盘项目分布",
                        countText: "跨 \(viewModel.rows.count) 个 Agent",
                        projects: summary.projects,
                        colorAgentID: viewModel.rows[0].agentID
                    )
                }
            }
        }
    }

    /// 今日无量时的全部页: 若近 14 日有历史则保留 14 日迷你堆叠条 + 空态引导; 否则直接空态.
    private var emptyAllCabin: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasHistory {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(theme.usesInstrumentType ? "ALL AGENTS" : "全部 Agent")
                        .font(theme.font(.title, instrument: NothingFont.ui(12.5, weight: .semibold)))
                        .foregroundStyle(theme.display)
                    Spacer(minLength: 6)
                    Text("近 14 日有历史记录")
                        .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                        .foregroundStyle(theme.tertiary)
                }
                let maxDay = max(dailyDays.map(\.total).max() ?? 0, 1)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(dailyDays.enumerated()), id: \.offset) { _, day in
                        stackedBarColumn(
                            total: day.total,
                            maxTotal: maxDay,
                            segments: day.segments,
                            height: 34,
                            dimmed: false,
                            isolatedAgentID: nil
                        )
                    }
                }
                .frame(height: 34)
                hairlineDivider
            }
            emptyTodayState
        }
    }

    /// 全盘 A1 堆叠趋势图 (24时 / 14日 切换 + 悬停实时读数).
    private func allStackedTrendSection(summary: HourlyAllSummary) -> some View {
        let is24h = chartSpan == .hours24
        let slotCount = is24h ? summary.hourlySlots.count : dailyDays.count
        let maxTotal: Int = if is24h {
            max(summary.hourlySlots.map(\.total).max() ?? 0, 1)
        } else {
            max(dailyDays.map(\.total).max() ?? 0, 1)
        }

        let peakReadout: (label: String, valueText: String, costText: String?) = {
            if is24h {
                let peak = summary.hourlySlots.max(by: { $0.total < $1.total })
                return (peak?.label ?? "00:00", peak?.totalText ?? "0", nil)
            } else {
                let peak = dailyDays.max(by: { $0.total < $1.total })
                let date = peak?.date ?? ""
                return (Self.dayLabelWithWeekday(date), peak?.totalText ?? "0", summary.dailyCostByDate[date])
            }
        }()

        let hoveredReadout: (label: String, valueText: String, costText: String?)? = {
            guard let idx = hoveredChartIndex, idx >= 0, idx < slotCount else { return nil }
            if is24h {
                let slot = summary.hourlySlots[idx]
                return (slot.label, slot.totalText, nil)
            } else {
                let day = dailyDays[idx]
                return (Self.dayLabelWithWeekday(day.date), day.totalText, summary.dailyCostByDate[day.date])
            }
        }()

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                if let hovered = hoveredReadout {
                    HStack(spacing: 4) {
                        Text(hovered.label)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.accent)
                        Text("· \(hovered.valueText)\(hovered.costText.map { " · \($0)" } ?? "")")
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                            .foregroundStyle(theme.primary)
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                } else {
                    Text("峰值 \(peakReadout.label) · \(peakReadout.valueText)")
                        .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                        .monospacedDigit()
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                chartSpanSegmentedControl
            }

            HStack(alignment: .bottom, spacing: is24h ? 2 : 3.5) {
                if is24h {
                    ForEach(Array(summary.hourlySlots.enumerated()), id: \.offset) { index, slot in
                        stackedBarColumn(
                            total: slot.total,
                            maxTotal: maxTotal,
                            segments: slot.segments,
                            height: 36,
                            dimmed: hoveredChartIndex != nil && hoveredChartIndex != index,
                            isolatedAgentID: hoveredAllAgentID,
                            highlighted: hoveredChartIndex == index
                        )
                        .onHover { hovering in
                            if hovering {
                                hoveredChartIndex = index
                            } else if hoveredChartIndex == index {
                                hoveredChartIndex = nil
                            }
                        }
                    }
                } else {
                    ForEach(Array(dailyDays.enumerated()), id: \.offset) { index, day in
                        stackedBarColumn(
                            total: day.total,
                            maxTotal: maxTotal,
                            segments: day.segments,
                            height: 36,
                            dimmed: hoveredChartIndex != nil && hoveredChartIndex != index,
                            isolatedAgentID: hoveredAllAgentID,
                            highlighted: hoveredChartIndex == index
                        )
                        .onHover { hovering in
                            if hovering {
                                hoveredChartIndex = index
                            } else if hoveredChartIndex == index {
                                hoveredChartIndex = nil
                            }
                        }
                    }
                }
            }
            .frame(height: 36)

            chartAxisRow
        }
    }

    private func stackedBarColumn(
        total: Int,
        maxTotal: Int,
        segments: [UsageChartSegment],
        height: CGFloat,
        dimmed: Bool,
        isolatedAgentID: String?,
        highlighted: Bool = false
    ) -> some View {
        let barHeight: CGFloat = total == 0
            ? 2
            : max(4, height * 0.96 * CGFloat(total) / CGFloat(max(maxTotal, 1)))
        let positive = segments.filter { $0.value > 0 }
        let segSum = max(positive.reduce(0) { $0 + $1.value }, 1)
        let corner = CGFloat(min(theme.barRadius, 2))
        return ZStack(alignment: .bottom) {
            if highlighted {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(theme.accent.opacity(0.14))
            }
            VStack(spacing: 0) {
                ForEach(Array(positive.enumerated()).reversed(), id: \.offset) { _, segment in
                    let isMuted = isolatedAgentID != nil && isolatedAgentID != segment.agentID
                    theme.agentColor(segment.agentID)
                        .opacity(isMuted ? 0.18 : 1)
                        .frame(height: barHeight * CGFloat(segment.value) / CGFloat(segSum))
                }
                if positive.isEmpty {
                    (total > 0 ? theme.levelNormal : theme.columnTrack)
                        .frame(height: barHeight)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: barHeight)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: corner,
                    bottomLeadingRadius: min(corner, 0.5),
                    bottomTrailingRadius: min(corner, 0.5),
                    topTrailingRadius: corner,
                    style: .continuous
                )
            )
            .opacity(dimmed ? 0.48 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .bottom)
        .contentShape(Rectangle())
    }

    /// 全部页 A1 「Agent 分布排行」: 4.5pt 全景占比条 + 可点击全宽单行排行.
    private var allAgentLeaderboardSection: some View {
        let hoveredRow = hoveredAllAgentID.flatMap { id in
            viewModel.rows.first(where: { $0.agentID == id })
        }
        let maxAgentTotal = max(viewModel.rows.first?.todayTotal ?? 0, 1)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                sectionEyebrow(theme.usesInstrumentType ? "AGENT SHARE" : "Agent 分布排行")
                Spacer(minLength: 4)
                Text(
                    hoveredRow.map { "\($0.name) · 命中 \($0.tokenComposition.cacheHitRateText) · 点击进详情" }
                        ?? "\(viewModel.rows.count) 个活跃 · 点击切入"
                )
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                .foregroundStyle(hoveredRow != nil ? theme.primary : theme.tertiary)
                .lineLimit(1)
            }

            // 4.5pt 全景多段占比构成带
            GeometryReader { proxy in
                let gap: CGFloat = theme.usesInstrumentType ? 1.5 : 2
                let totalGap = gap * CGFloat(max(viewModel.rows.count - 1, 0))
                let usable = max(proxy.size.width - totalGap, 1)
                HStack(spacing: gap) {
                    ForEach(viewModel.rows, id: \.agentID) { row in
                        let isDimmed = hoveredAllAgentID != nil && hoveredAllAgentID != row.agentID
                        RoundedRectangle(cornerRadius: CGFloat(min(theme.barRadius, 2)), style: .continuous)
                            .fill(theme.agentColor(row.agentID))
                            .frame(width: max(3, usable * row.share), height: 4.5)
                            .opacity(isDimmed ? 0.25 : 1)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    hoveredAllAgentID = row.agentID
                                } else if hoveredAllAgentID == row.agentID {
                                    hoveredAllAgentID = nil
                                }
                            }
                            .onTapGesture {
                                selectTab(.agent(row.agentID))
                            }
                            .dashboardStackReorderExcludeControl()
                    }
                }
            }
            .frame(height: 5)

            // 紧凑全宽排行行 (点击直接切入该 Agent 的 C3 聚焦舱)
            VStack(spacing: 1.5) {
                ForEach(viewModel.rows, id: \.agentID) { row in
                    let isHl = hoveredAllAgentID == row.agentID
                    let rel = Double(row.todayTotal) / Double(maxAgentTotal)
                    Button {
                        selectTab(.agent(row.agentID))
                    } label: {
                        HStack(spacing: 6) {
                            AgentBrandBadge(
                                asset: AgentBrandPalette.asset(forAgent: row.agentID),
                                seriesHex: row.color.hex,
                                size: theme.usesInstrumentType ? 10 : 12,
                                agentID: row.agentID,
                                fallbackMonogram: Self.monogram(row.name)
                            )
                            Text(row.name)
                                .font(isHl
                                    ? theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold))
                                    : theme.font(.agentRow, instrument: NothingFont.mono(9.5)))
                                .foregroundStyle(theme.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: 72, alignment: .leading)
                            inlineProgressBar(share: rel, color: theme.agentColor(row.agentID), height: 3)
                                .frame(maxWidth: .infinity)
                            Text(Self.sharePercentText(row.share))
                                .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                                .monospacedDigit()
                                .foregroundStyle(theme.primary)
                                .frame(width: 26, alignment: .trailing)
                            Text(row.todayTotalText)
                                .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                                .monospacedDigit()
                                .foregroundStyle(theme.secondary)
                                .frame(width: 35, alignment: .trailing)
                            Text(row.costText ?? "—")
                                .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                                .monospacedDigit()
                                .foregroundStyle(row.costText != nil ? theme.tertiary : theme.tertiary.opacity(0.6))
                                .frame(width: 38, alignment: .trailing)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(isHl ? theme.primary : theme.tertiary)
                                .frame(width: 8)
                        }
                        .frame(height: 18)
                        .padding(.horizontal, 4)
                        .background(
                            isHl ? theme.controlFill.opacity(0.65) : Color.clear,
                            in: RoundedRectangle(cornerRadius: CGFloat(theme.innerRadius), style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, -4)
                    .onHover { hovering in
                        if hovering {
                            hoveredAllAgentID = row.agentID
                        } else if hoveredAllAgentID == row.agentID {
                            hoveredAllAgentID = nil
                        }
                    }
                }
            }
            .dashboardStackReorderExcludeControl()
        }
    }

    // MARK: - 单 Agent 聚焦舱 (C3 · 三区平铺控高)

    private func singleAgentCabin(_ agent: HourlyAgentRow) -> some View {
        let color = theme.agentColor(agent.agentID)
        return VStack(alignment: .leading, spacing: 6.5) {
            identityHeaderRow(
                title: agent.name,
                pillText: "占 \(Self.sharePercentText(agent.share))",
                deltaText: agent.dayDeltaText,
                deltaNegative: agent.dayDeltaNegative,
                savingsText: agent.cacheSavingsText
            )

            kpiThreeRow(
                tokenLabel: theme.usesInstrumentType ? "TOKENS" : "今日用量",
                tokenText: agent.todayTotalText,
                tokenAccent: theme.usesInstrumentType ? color : theme.display,
                costLabel: theme.usesInstrumentType ? "EST COST" : "估算费用",
                costText: agent.costText,
                cacheLabel: theme.usesInstrumentType ? "CACHE" : "缓存命中",
                cacheText: agent.tokenComposition.cacheHitRateText,
                cacheRate: agent.tokenComposition.cacheHitRate
            )

            singleAgentTrendSection(agent, color: color)

            hairlineDivider

            tokenCompositionStrip(agent.tokenComposition, agentID: agent.agentID)

            if !agent.models.isEmpty {
                hairlineDivider
                fullWidthModelsSection(agent.models, agentID: agent.agentID)
            }

            if !agent.projects.isEmpty {
                hairlineDivider
                projectChipsSection(
                    title: theme.usesInstrumentType ? "PROJECTS" : "项目分布",
                    countText: "\(agent.projects.count) 个工作区",
                    projects: agent.projects,
                    colorAgentID: agent.agentID
                )
            }
        }
    }

    /// 单 Agent 专属趋势图 (24时面积折线 / 14日柱图).
    private func singleAgentTrendSection(_ agent: HourlyAgentRow, color: Color) -> some View {
        let is24h = chartSpan == .hours24
        let hours24: [Int] = (0..<24).map { idx in
            agent.points.indices.contains(idx) ? agent.points[idx] : 0
        }
        let daily = agent.dailyPoints
        let count = is24h ? hours24.count : daily.count

        let peakReadout: (label: String, valueText: String) = {
            if is24h {
                let best = hours24.enumerated().max(by: { $0.element < $1.element })
                let label = String(format: "%02d:00", best?.offset ?? 0)
                return (label, PanelFormat.tokenCount(best?.element ?? 0))
            } else {
                let best = daily.max(by: { $0.total < $1.total })
                let label = best.map { "\($0.shortDate) \($0.weekday)" } ?? "—"
                return (label, best?.totalText ?? "0")
            }
        }()

        let hoveredReadout: (label: String, valueText: String, costText: String?)? = {
            guard let idx = hoveredChartIndex, idx >= 0, idx < count else { return nil }
            if is24h {
                return (String(format: "%02d:00", idx), PanelFormat.tokenCount(hours24[idx]), nil)
            } else {
                let pt = daily[idx]
                return ("\(pt.shortDate) \(pt.weekday)", pt.totalText, pt.costText)
            }
        }()

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                if let hovered = hoveredReadout {
                    HStack(spacing: 4) {
                        Text(hovered.label)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                            .fontWeight(.semibold)
                            .foregroundStyle(color)
                        Text("· \(hovered.valueText) tokens\(hovered.costText.map { " · \($0)" } ?? "")")
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                            .foregroundStyle(theme.primary)
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                } else {
                    Text("峰值 \(peakReadout.label) · \(peakReadout.valueText)")
                        .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                        .monospacedDigit()
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                chartSpanSegmentedControl
            }

            if is24h {
                singleAgentAreaChart(points: hours24, color: color)
            } else {
                singleAgentDailyBarChart(points: daily, color: color)
            }

            chartAxisRow
        }
    }

    /// 36pt 单 Agent 24h 面积折线图 (纯 Path 绘制 + 24 列透明悬停区, 零 Swift Charts 折叠副作用).
    private func singleAgentAreaChart(points: [Int], color: Color) -> some View {
        let maxVal = max(points.max() ?? 0, 1)
        let lineColor = theme.lineColor(focusedAgent?.agentID ?? "")
        return GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            let h = max(proxy.size.height, 1)
            let baselineY = h - 3
            let usableH = max(h - 7, 1)
            let coords: [CGPoint] = points.enumerated().map { idx, val in
                let x = points.count > 1 ? w * CGFloat(idx) / CGFloat(points.count - 1) : 0
                let y = baselineY - usableH * CGFloat(val) / CGFloat(maxVal)
                return CGPoint(x: x, y: y)
            }

            ZStack {
                // 底部发丝基准线
                Path { path in
                    path.move(to: CGPoint(x: 0, y: baselineY))
                    path.addLine(to: CGPoint(x: w, y: baselineY))
                }
                .stroke(theme.border, lineWidth: 1)

                // 柔和渐变面积
                if coords.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: baselineY))
                        for pt in coords { path.addLine(to: pt) }
                        path.addLine(to: CGPoint(x: w, y: baselineY))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                lineColor.opacity(colorScheme == .dark ? 0.26 : 0.18),
                                Color.clear,
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    // 折线描边
                    Path { path in
                        path.move(to: coords[0])
                        for pt in coords.dropFirst() { path.addLine(to: pt) }
                    }
                    .stroke(
                        lineColor,
                        style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
                    )
                }

                // 悬停虚线光标 + 锚点圆
                if let idx = hoveredChartIndex, coords.indices.contains(idx) {
                    let pt = coords[idx]
                    Path { path in
                        path.move(to: CGPoint(x: pt.x, y: 2))
                        path.addLine(to: CGPoint(x: pt.x, y: baselineY))
                    }
                    .stroke(
                        lineColor.opacity(0.7),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 2])
                    )
                    Circle()
                        .fill(lineColor)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(theme.cardFill, lineWidth: 1.5))
                        .position(pt)
                }

                // 24 列透明悬停捕捉条
                HStack(spacing: 0) {
                    ForEach(0..<points.count, id: \.self) { idx in
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    hoveredChartIndex = idx
                                } else if hoveredChartIndex == idx {
                                    hoveredChartIndex = nil
                                }
                            }
                    }
                }
            }
        }
        .frame(height: 36)
    }

    private func singleAgentDailyBarChart(points: [HourlyDailyPoint], color: Color) -> some View {
        let maxVal = max(points.map(\.total).max() ?? 0, 1)
        let corner = CGFloat(min(theme.barRadius, 2))
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(points.enumerated()), id: \.offset) { index, pt in
                let barH: CGFloat = pt.total == 0
                    ? 2
                    : max(4, 34 * CGFloat(pt.total) / CGFloat(maxVal))
                let isDimmed = hoveredChartIndex != nil && hoveredChartIndex != index
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(pt.total == 0 ? theme.columnTrack : color)
                        .frame(height: barH)
                        .opacity(isDimmed ? 0.35 : 1)
                }
                .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .bottom)
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        hoveredChartIndex = index
                    } else if hoveredChartIndex == index {
                        hoveredChartIndex = nil
                    }
                }
            }
        }
        .frame(height: 36)
    }

    /// 单 Agent C3 「Token 构成」带: 4pt 四段堆叠条 + 单行四元数值.
    private func tokenCompositionStrip(
        _ composition: HourlyTokenComposition,
        agentID: String
    ) -> some View {
        let total = max(composition.total, 1)
        let values: [(kind: TokenPartKind, value: Int, text: String)] = [
            (.input, composition.input, composition.inputText),
            (.output, composition.output, composition.outputText),
            (.cacheRead, composition.cacheRead, composition.cacheReadText),
            (.cacheCreation, composition.cacheCreation, composition.cacheCreationText),
        ]
        let hoveredItem = hoveredTokenPart.flatMap { kind in
            values.first(where: { $0.kind == kind })
        }

        return VStack(alignment: .leading, spacing: 3.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                sectionEyebrow(theme.usesInstrumentType ? "TOKEN MIX" : "Token 构成")
                Spacer(minLength: 4)
                Text(
                    hoveredItem.map {
                        "\($0.kind.fullLabel) · \($0.text) (\(Self.sharePercentText(Double($0.value) / Double(total))))"
                    } ?? (theme.usesInstrumentType ? "4-PART SPLIT" : "输入 / 输出 / 缓存")
                )
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                .monospacedDigit()
                .foregroundStyle(hoveredItem != nil ? theme.primary : theme.tertiary)
                .lineLimit(1)
            }

            // 4pt 四段堆叠构成条
            GeometryReader { proxy in
                let gap: CGFloat = theme.usesInstrumentType ? 1.5 : 2
                let nonZero = values.filter { $0.value > 0 }
                let totalGap = gap * CGFloat(max(nonZero.count - 1, 0))
                let usable = max(proxy.size.width - totalGap, 1)
                HStack(spacing: gap) {
                    if nonZero.isEmpty {
                        RoundedRectangle(cornerRadius: CGFloat(min(theme.barRadius, 2)), style: .continuous)
                            .fill(theme.shareTrack)
                            .frame(maxWidth: .infinity, maxHeight: 4)
                    } else {
                        ForEach(nonZero, id: \.kind) { item in
                            let share = Double(item.value) / Double(total)
                            let isDimmed = hoveredTokenPart != nil && hoveredTokenPart != item.kind
                            RoundedRectangle(cornerRadius: CGFloat(min(theme.barRadius, 2)), style: .continuous)
                                .fill(theme.shareColor(agentID, index: item.kind.tierIndex))
                                .frame(width: max(3, usable * share), height: 4)
                                .opacity(isDimmed ? 0.28 : 1)
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    if hovering {
                                        hoveredTokenPart = item.kind
                                    } else if hoveredTokenPart == item.kind {
                                        hoveredTokenPart = nil
                                    }
                                }
                        }
                    }
                }
            }
            .frame(height: 4)

            // 单行四元数值
            HStack(spacing: 0) {
                ForEach(Array(values.enumerated()), id: \.element.kind) { index, item in
                    if index > 0 { Spacer(minLength: 4) }
                    let isHl = hoveredTokenPart == item.kind
                    HStack(spacing: 3.5) {
                        RoundedRectangle(cornerRadius: theme.usesInstrumentType ? 0 : 1.5, style: .continuous)
                            .fill(theme.shareColor(agentID, index: item.kind.tierIndex))
                            .frame(width: 5, height: 5)
                        Text(item.kind.shortLabel)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                            .foregroundStyle(isHl ? theme.primary : theme.tertiary)
                        Text(item.text)
                            .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(isHl ? theme.display : theme.primary)
                    }
                    .opacity(hoveredTokenPart != nil && !isHl ? 0.45 : 1)
                    .lineLimit(1)
                    .fixedSize()
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            hoveredTokenPart = item.kind
                        } else if hoveredTokenPart == item.kind {
                            hoveredTokenPart = nil
                        }
                    }
                }
            }
        }
    }

    /// 单 Agent C3 「模型分布」: 全宽紧凑单行 (模型名 + 内联细条 + 占比 + Token + 费用).
    private func fullWidthModelsSection(_ models: [DistributionBar], agentID: String) -> some View {
        VStack(alignment: .leading, spacing: 3.5) {
            HStack(alignment: .firstTextBaseline) {
                sectionEyebrow(theme.usesInstrumentType ? "MODELS" : "模型分布")
                Spacer(minLength: 6)
                Text("\(models.count) 个模型")
                    .font(theme.font(.agentAxis, instrument: NothingFont.mono(8.5)))
                    .foregroundStyle(theme.tertiary)
            }
            VStack(spacing: 2) {
                ForEach(Array(models.enumerated()), id: \.offset) { index, bar in
                    HStack(spacing: 6) {
                        Text(bar.name)
                            .font(theme.font(.agentRow, instrument: NothingFont.mono(9.5)))
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: 106, alignment: .leading)
                            .help(bar.name)
                        inlineProgressBar(
                            share: bar.share,
                            color: theme.shareColor(agentID, index: index),
                            height: 3
                        )
                        .frame(maxWidth: .infinity)
                        Text(Self.sharePercentText(bar.share))
                            .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(theme.primary)
                            .frame(width: 26, alignment: .trailing)
                        Text(bar.totalText)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                            .monospacedDigit()
                            .foregroundStyle(theme.secondary)
                            .frame(width: 34, alignment: .trailing)
                        Text(bar.costText ?? "—")
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                            .monospacedDigit()
                            .foregroundStyle(bar.costText != nil ? theme.tertiary : theme.tertiary.opacity(0.6))
                            .frame(width: 38, alignment: .trailing)
                    }
                    .frame(height: 16)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: - 共享构建块 (身份行 / 3-KPI / 2×2 项目胶囊 / 分段器 / 空态)

    private func identityHeaderRow(
        title: String,
        pillText: String,
        deltaText: String?,
        deltaNegative: Bool,
        savingsText: String?
    ) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(title)
                .font(theme.font(.title, instrument: NothingFont.ui(12.5, weight: .semibold)))
                .foregroundStyle(theme.display)
                .lineLimit(1)
            Text(pillText)
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                .fontWeight(.semibold)
                .foregroundStyle(theme.chipCurrentInk)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                    theme.chipCurrentFill,
                    in: RoundedRectangle(
                        cornerRadius: theme.usesInstrumentType ? 2 : 99,
                        style: .continuous
                    )
                )
                .fixedSize()
            Spacer(minLength: 6)
            if deltaText != nil || savingsText != nil {
                HStack(spacing: 3) {
                    if let deltaText {
                        Text("较昨日")
                            .foregroundStyle(theme.tertiary)
                        Text(deltaText)
                            .fontWeight(.semibold)
                            .foregroundStyle(
                                deltaNegative
                                    ? theme.negativeDelta
                                    : (deltaText == "持平" ? theme.secondary : theme.statusOK)
                            )
                    }
                    if deltaText != nil && savingsText != nil {
                        Text("·")
                            .foregroundStyle(theme.tertiary)
                    }
                    if let savingsText {
                        Text("省 \(savingsText)")
                            .foregroundStyle(theme.tertiary)
                    }
                }
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
        .frame(minHeight: 19)
    }

    /// 统一 4 级字阶的 3 列等高 KPI 微卡 (44pt 高, 17pt 同字族同基线, 第 3 格进度条贴底).
    private func kpiThreeRow(
        tokenLabel: String,
        tokenText: String,
        tokenAccent: Color,
        costLabel: String,
        costText: String?,
        cacheLabel: String,
        cacheText: String,
        cacheRate: Double?
    ) -> some View {
        let tokenParts = Self.splitNumberUnit(tokenText)
        let costParts = Self.splitCurrency(costText)
        let cacheParts = Self.splitNumberUnit(cacheText)
        let radius = CGFloat(theme.innerRadius)

        return HStack(spacing: 5.5) {
            // KPI 1: 用量
            kpiTile(label: tokenLabel, radius: radius) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(tokenParts.main)
                        .font(theme.font(.kpiMetric, instrument: NothingFont.display(17, weight: .bold)))
                    if !tokenParts.unit.isEmpty {
                        Text(tokenParts.unit)
                            .font(theme.font(.kpiUnit, instrument: NothingFont.display(12.5, weight: .bold)))
                            .opacity(0.82)
                    }
                }
                .monospacedDigit()
                .foregroundStyle(tokenAccent)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)

            // KPI 2: 费用
            kpiTile(label: costLabel, radius: radius) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    if !costParts.prefix.isEmpty {
                        Text(costParts.prefix)
                            .font(theme.font(.kpiUnit, instrument: NothingFont.display(12.5, weight: .bold)))
                            .opacity(0.82)
                    }
                    Text(costParts.main)
                        .font(theme.font(.kpiMetric, instrument: NothingFont.display(17, weight: .bold)))
                }
                .monospacedDigit()
                .foregroundStyle(costText != nil ? theme.display : theme.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)

            // KPI 3: 缓存命中 (贴底 2.5pt 进度条, 绝不挤压基线)
            kpiTile(label: cacheLabel, radius: radius) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(cacheParts.main)
                        .font(theme.font(.kpiMetric, instrument: NothingFont.display(17, weight: .bold)))
                    if !cacheParts.unit.isEmpty {
                        Text(cacheParts.unit)
                            .font(theme.font(.kpiUnit, instrument: NothingFont.display(12.5, weight: .bold)))
                            .opacity(0.82)
                    }
                }
                .monospacedDigit()
                .foregroundStyle(cacheRate != nil ? theme.statusOK : theme.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .overlay(alignment: .bottom) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        theme.shareTrack
                        theme.statusOK
                            .frame(width: proxy.size.width * min(max(cacheRate ?? 0, 0), 1))
                    }
                }
                .frame(height: 2.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .frame(width: 96)
        }
    }

    private func kpiTile<Value: View>(
        label: String,
        radius: CGFloat,
        @ViewBuilder value: () -> Value
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            value()
        }
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            theme.chipFill,
            in: RoundedRectangle(cornerRadius: radius, style: .continuous)
        )
        .overlay {
            if theme.usesInstrumentType {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            }
        }
    }

    /// 2 列项目分布胶囊 (底部贴边 2pt 占比进度线, 全部页 A1 与单页 C3 共用).
    private func projectChipsSection(
        title: String,
        countText: String,
        projects: [DistributionBar],
        colorAgentID: String
    ) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 5),
            count: projects.count == 1 ? 1 : 2
        )
        let radius = CGFloat(theme.innerRadius)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                sectionEyebrow(title)
                Spacer(minLength: 6)
                Text(countText)
                    .font(theme.font(.agentAxis, instrument: NothingFont.mono(8.5)))
                    .foregroundStyle(theme.tertiary)
            }

            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Array(projects.enumerated()), id: \.offset) { index, proj in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(proj.name)
                            .font(theme.font(.agentRow, instrument: NothingFont.mono(9.5)))
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                        HStack(spacing: 3) {
                            Text(Self.sharePercentText(proj.share))
                                .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9, weight: .bold)))
                                .foregroundStyle(theme.primary)
                            Text("· \(proj.totalText)")
                                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                                .foregroundStyle(theme.secondary)
                        }
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    }
                    .padding(.horizontal, 7)
                    .padding(.top, 4)
                    .padding(.bottom, 5.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        theme.chipFill,
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous)
                    )
                    .overlay(alignment: .bottom) {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Color.clear
                                theme.shareColor(colorAgentID, index: index)
                                    .frame(width: max(4, proxy.size.width * min(max(proj.share, 0), 1)))
                            }
                        }
                        .frame(height: 2)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay {
                        if theme.usesInstrumentType {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(theme.border, lineWidth: 1)
                        }
                    }
                    .help("\(proj.name) · \(proj.totalText) (\(Self.sharePercentText(proj.share)))")
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var chartSpanSegmentedControl: some View {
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

    private var chartAxisRow: some View {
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

    private func sectionEyebrow(_ text: String) -> some View {
        Text(text)
            .font(theme.font(.microStrong, instrument: NothingFont.mono(9, weight: .semibold)))
            .tracking(theme.tracking(0.6))
            .foregroundStyle(theme.secondary)
    }

    private func inlineProgressBar(share: Double, color: Color, height: CGFloat) -> some View {
        let radius = CGFloat(theme.barRadius)
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(theme.shareTrack)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(color)
                    .frame(width: max(2, proxy.size.width * min(max(share, 0), 1)))
            }
        }
        .frame(height: height)
    }

    private var hairlineDivider: some View {
        theme.border
            .frame(height: 1)
    }

    // MARK: - 刷新按钮与空态 (C212 / C287)

    private var showsRefreshProgress: Bool {
        isRefreshing
            && DashboardPanelAnimationPolicy.allowsRefreshProgress(panelVisible: panelVisible)
    }

    private var refreshIconButton: some View {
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

    private var emptyTodayState: some View {
        let title = hasHistory ? "今天还没有 Agent 用量" : "暂无 Agent 用量"
        return VStack(spacing: 7) {
            VStack(spacing: 7) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(theme.secondary)
                    .frame(width: 36, height: 36)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(
                                theme.borderStrong,
                                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                            )
                    }

                Text(title)
                    .font(theme.font(.name, instrument: NothingFont.ui(11.5, weight: .semibold)))
                    .foregroundStyle(theme.primary)

                Text("检测到 Agent 活动后，这里会显示多 Agent 对比、时间趋势与模型、项目明细。")
                    .font(theme.font(.label, instrument: NothingFont.ui(10)))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(1.5)
                    .frame(maxWidth: 258)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Agent 用量，\(title)。检测到 Agent 活动后，这里会显示多 Agent 对比、时间趋势与模型、项目明细。")

            refreshIconButton
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, 3)
    }

    // MARK: - 文本辅助

    private static func monogram(_ name: String) -> String {
        String(name.prefix(1)).uppercased()
    }

    private static func sharePercentText(_ share: Double) -> String {
        if share > 0, share < 0.005 {
            return "<1%"
        }
        return String(format: "%.0f%%", share * 100)
    }

    /// 拆分 "98.4M" -> ("98.4", "M"), "83%" -> ("83", "%").
    private static func splitNumberUnit(_ text: String) -> (main: String, unit: String) {
        let main = String(text.prefix { $0.isNumber || $0 == "." || $0 == "," })
        guard !main.isEmpty else { return (text, "") }
        let unit = String(text.dropFirst(main.count))
        return (main, unit)
    }

    /// 拆分 "¥28.38" / "$28.38" -> ("¥"/"$", "28.38"), nil -> ("", "—").
    private static func splitCurrency(_ text: String?) -> (prefix: String, main: String) {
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

    private static func dayLabelWithWeekday(_ dateKey: String) -> String {
        let parts = dateKey.split(separator: "-")
        let short = parts.count == 3 ? "\(parts[1])/\(parts[2])" : dateKey
        guard let date = dateParser.date(from: dateKey) else { return short }
        let idx = Calendar.current.component(.weekday, from: date) - 1
        guard weekdays.indices.contains(idx) else { return short }
        return "\(short) \(weekdays[idx])"
    }
}

/// 文件夹页签开放底边描边形状 (仅绘制左、左上圆角、顶、右上圆角、右, 底部完全敞开与主卡无缝融合).
private struct FolderTabOpenBottomStroke: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 0.5
        let minX = rect.minX + inset
        let maxX = rect.maxX - inset
        let minY = rect.minY + inset
        let maxY = rect.maxY
        let r = min(radius, (maxX - minX) / 2, maxY - minY)

        var path = Path()
        path.move(to: CGPoint(x: minX, y: maxY))
        path.addLine(to: CGPoint(x: minX, y: minY + r))
        path.addQuadCurve(
            to: CGPoint(x: minX + r, y: minY),
            control: CGPoint(x: minX, y: minY)
        )
        path.addLine(to: CGPoint(x: maxX - r, y: minY))
        path.addQuadCurve(
            to: CGPoint(x: maxX, y: minY + r),
            control: CGPoint(x: maxX, y: minY)
        )
        path.addLine(to: CGPoint(x: maxX, y: maxY))
        return path
    }
}
