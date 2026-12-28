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
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.theme) var theme

    /// 展开态自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0
    /// 顶部纯图标相连页签当前选中项: 默认落在「全部」(A1 总览).
    @State private var selectedTab: AgentCardTab = .all
    /// 趋势图周期切换: 24时 / 14日.
    @State var chartSpan: AgentChartSpan = .hours24
    /// 趋势图悬停列索引 (0..<24 或 0..<14).
    @State var hoveredChartIndex: Int?
    /// 全部页悬停的 Agent ID (占比条 / 排行行与堆叠图三向联动).
    @State var hoveredAllAgentID: String?
    /// 单 Agent 页悬停的 Token 构成段.
    @State var hoveredTokenPart: TokenPartKind?
    /// 顶部页签悬停态.
    @State private var hoveredTab: AgentCardTab?

    enum AgentCardTab: Hashable {
        case all
        case agent(String)
    }

    enum AgentChartSpan: Equatable {
        case hours24
        case days14
    }

    enum TokenPartKind: CaseIterable, Equatable {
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
    var focusedAgent: HourlyAgentRow? {
        guard case let .agent(agentID) = selectedTab else { return nil }
        return viewModel.rows.first(where: { $0.agentID == agentID })
    }

    private var activeTab: AgentCardTab {
        focusedAgent != nil ? selectedTab : .all
    }

    /// 近 14 日是否存在任何非零用量; 无历史时隐藏历史条.
    var hasHistory: Bool {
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

    func selectTab(_ tab: AgentCardTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        hoveredChartIndex = nil
        hoveredAllAgentID = nil
        hoveredTokenPart = nil
    }

    // MARK: - 共享构建块 (身份行 / 3-KPI / 2×2 项目胶囊 / 分段器 / 空态)

    func identityHeaderRow(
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
    func kpiThreeRow(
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
    func projectChipsSection(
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

    func sectionEyebrow(_ text: String) -> some View {
        Text(text)
            .font(theme.font(.microStrong, instrument: NothingFont.mono(9, weight: .semibold)))
            .tracking(theme.tracking(0.6))
            .foregroundStyle(theme.secondary)
    }

    func inlineProgressBar(share: Double, color: Color, height: CGFloat) -> some View {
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

    var hairlineDivider: some View {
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

    var emptyTodayState: some View {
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

    static func dayLabelWithWeekday(_ dateKey: String) -> String {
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
