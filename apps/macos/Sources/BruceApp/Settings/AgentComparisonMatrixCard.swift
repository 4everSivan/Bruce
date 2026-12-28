import AppKit
import SwiftUI
import BruceAppCore

/// 多 Agent 主从对比详情卡片 (C309 · design/06 §2.1 第 4 条修订).
///
/// 左栏为固定高度的 Agent 选择列表，右栏常驻展示当前选中 Agent 的指标与模型/工程构成：
/// - 去掉卡头「N 个活跃」、行内 ok 状态胶囊、note 副标题、80pt 彩条与 emoji chip 下钻标签；
/// - 选中切换不改变卡片整体高度，替代原先撑动下方内容的手风琴展开；
/// - 左栏原生粗滚动条永久压制，复用工作台 3.5pt 极细悬浮滑块（默认隐藏、悬停/拖拽淡入）；
/// - 悬停卡片且左列表可滚动时，纵向滚轮直接驱动左列表而不冒泡滚动整页；列表无需滚动时不拦截；
/// - 仅异常才可见：history 显示无边框「历史」小字并弱化图标，数据跳过告警收进琥珀点 tooltip；
/// - 右栏顶条直接呈现 Top 3 模型份额（与下方模型行同色同序、双向悬停高亮），Token 类型降为纯文字行。
struct AgentComparisonMatrixCard: View {
    let agents: [AnalyticsAgentCardItem]

    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var selectedAgentID: String?
    @State private var hoveredAgentID: String?
    @State private var hoveredModelKey: String?
    @State private var isHoveringCard: Bool = false
    @State private var scrollController = SlimOverlayScrollController()
    @State private var scrollMonitor: Any? = nil

    private static let masterWidth: CGFloat = 232
    private static let bodyHeight: CGFloat = 252

    /// 当前选中 Agent：未手动选择或所选 Agent 已不在当前周期列表时回退到第一名，避免右栏空白。
    private var selectedAgent: AnalyticsAgentCardItem? {
        if let selectedAgentID, let match = agents.first(where: { $0.agentID == selectedAgentID }) {
            return match
        }
        return agents.first
    }

    var body: some View {
        FluentCard {
            VStack(alignment: .leading, spacing: 0) {
                Text("Agent 表现")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .frame(height: 24)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                SettingsDemoTokens.separator
                    .frame(height: 1)
                    .padding(.top, 12)

                if agents.isEmpty {
                    emptyAgentsPlaceholder
                        .frame(maxWidth: .infinity, minHeight: Self.bodyHeight, maxHeight: Self.bodyHeight)
                } else if let current = selectedAgent {
                    masterDetailBody(current: current)
                        .frame(height: Self.bodyHeight)
                }

                Color.clear.frame(height: 12)
            }
        }
        .onHover { hovering in
            isHoveringCard = hovering
            scrollController.isHostHovered = hovering
        }
        .onAppear { setupScrollMonitor() }
        .onDisappear { tearDownScrollMonitor() }
    }

    // MARK: - 左右主从双栏

    private var scrollContentVersion: Int {
        var hasher = Hasher()
        hasher.combine(agents.map(\.agentID))
        return hasher.finalize()
    }

    private func masterDetailBody(current: AnalyticsAgentCardItem) -> some View {
        HStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    SlimOverlayScrollBridge(
                        controller: scrollController,
                        contentVersion: scrollContentVersion
                    )
                    .frame(width: 0, height: 0)

                    ForEach(agents) { agent in
                        masterRow(agent, isSelected: agent.agentID == current.agentID)
                    }
                }
                .padding(8)
            }
            .scrollIndicators(.hidden)
            .frame(width: Self.masterWidth)
            .overlay(alignment: .trailing) {
                SlimOverlayScrollbar(
                    coordinateSpaceName: "AgentMasterScrollbarTrack",
                    metrics: scrollController.metrics,
                    isHostHovered: isHoveringCard,
                    motionSuppressed: motionSuppressed,
                    onDragFraction: { fraction in
                        scrollController.scrollTo(fraction: fraction)
                    }
                )
            }

            SettingsDemoTokens.separator
                .frame(width: 1, height: Self.bodyHeight)

            detailPane(current)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: Self.bodyHeight)
    }

    private func masterRow(_ agent: AnalyticsAgentCardItem, isSelected: Bool) -> some View {
        let isHistory = agent.status == "history"
        let isHovered = hoveredAgentID == agent.agentID

        return Button {
            withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.15)) {
                selectedAgentID = agent.agentID
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    AgentBrandBadge(
                        asset: AgentBrandPalette.asset(forAgent: agent.agentID),
                        seriesHex: agent.colorHex,
                        size: AgentBrandBadge.configurationSize,
                        followsTheme: false,
                        fallbackMonogram: String(agent.name.prefix(1)).uppercased(),
                        frameless: true
                    )
                    .grayscale(isHistory ? 1 : 0)
                    .opacity(isHistory ? 0.55 : 1)

                    Text(agent.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isHistory ? SettingsDemoTokens.text2 : SettingsDemoTokens.text)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if isHistory {
                        Text("历史")
                            .font(.system(size: 10))
                            .foregroundStyle(SettingsDemoTokens.text3)
                            .fixedSize()
                    }

                    if Self.hasDataLossNote(agent.note) {
                        Circle()
                            .fill(SettingsDemoTokens.warn)
                            .frame(width: 5, height: 5)
                            .fixedSize()
                    }

                    Spacer(minLength: 6)

                    Text(agent.totalTokensText)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(isSelected ? SettingsDemoTokens.text : SettingsDemoTokens.text2)
                        .lineLimit(1)
                        .fixedSize()
                }

                HStack(spacing: 6) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(SettingsDemoTokens.surfaceHover)
                            Capsule()
                                .fill(Color(hex: agent.colorHex))
                                .frame(width: max(2, proxy.size.width * CGFloat(min(1, max(0, agent.sharePercent / 100)))))
                        }
                    }
                    .frame(height: 3)

                    Text(String(format: "%.1f%%", agent.sharePercent))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text3)
                        .frame(width: 32, alignment: .trailing)
                }
                .padding(.leading, 27)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(
                isSelected
                    ? SettingsDemoTokens.railSelected
                    : (isHovered ? SettingsDemoTokens.surfaceHover.opacity(0.45) : Color.clear),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredAgentID = hovering ? agent.agentID : nil
        }
        .help(masterRowTooltip(agent, isHistory: isHistory))
        .accessibilityLabel(agent.name + (isHistory ? "，历史" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 右详情板

    private func detailPane(_ agent: AnalyticsAgentCardItem) -> some View {
        let models = Array(agent.topModels.prefix(3))
        let projects = Array(agent.topProjects.prefix(4))

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text(agent.totalTokensText)
                    .font(.system(size: 19, weight: .bold, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                Text(agent.costText)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(agent.costUsd == nil ? SettingsDemoTokens.text3 : SettingsDemoTokens.text2)
                    .lineLimit(1)
                Text(String(format: "%.1f%%", agent.sharePercent))
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .help("总 Token / 折算费用 / 占总 Token 份额")

            modelShareBar(models)
                .padding(.top, 10)

            tokenTypeSummaryLine(agent)
                .padding(.top, 8)

            SettingsDemoTokens.separator
                .frame(height: 1)
                .padding(.top, 12)
                .padding(.bottom, 4)

            VStack(spacing: 0) {
                ForEach(models) { model in
                    modelRow(model)
                }
            }

            if !projects.isEmpty {
                SettingsDemoTokens.separator
                    .frame(height: 1)
                    .padding(.top, 6)
                    .padding(.bottom, 5)

                projectGrid(projects, agent: agent)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// 模型份额堆叠条：与下方模型行同源 colorHex、同序排列；超出 Top 3 的余量留轨道底色表示其他模型。
    private func modelShareBar(_ models: [CanonicalModelSummary]) -> some View {
        GeometryReader { proxy in
            let trackW = proxy.size.width
            HStack(spacing: 0) {
                ForEach(models) { model in
                    let segW = max(0, min(trackW, trackW * CGFloat(min(1, max(0, model.sharePercent / 100)))))
                    Rectangle()
                        .fill(Color(hex: model.colorHex))
                        .frame(width: segW)
                        .opacity(hoveredModelKey == nil || hoveredModelKey == model.canonicalKey ? 1 : 0.35)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            hoveredModelKey = hovering ? model.canonicalKey : nil
                        }
                        .help("\(model.displayName)：\(model.totalTokensText)（\(String(format: "%.1f", model.sharePercent))%）")
                }
            }
        }
        .frame(height: 6)
        .background(SettingsDemoTokens.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .animation(motionSuppressed ? nil : .easeOut(duration: 0.12), value: hoveredModelKey)
    }

    /// Token 类型只保留一行纯文字主标签与数值，不用色块避免与下方模型条混淆。
    private func tokenTypeSummaryLine(_ agent: AnalyticsAgentCardItem) -> some View {
        HStack(spacing: 5) {
            Text("输入").font(.system(size: 11)).foregroundStyle(SettingsDemoTokens.text2).fixedSize()
            Text(PanelFormat.tokenCount(agent.inputTokens)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SettingsDemoTokens.text).fixedSize()
            Text("·").font(.system(size: 10)).foregroundStyle(SettingsDemoTokens.text3).fixedSize()
            Text("输出").font(.system(size: 11)).foregroundStyle(SettingsDemoTokens.text2).fixedSize()
            Text(PanelFormat.tokenCount(agent.outputTokens)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SettingsDemoTokens.text).fixedSize()
            Text("·").font(.system(size: 10)).foregroundStyle(SettingsDemoTokens.text3).fixedSize()
            Text("缓存").font(.system(size: 11)).foregroundStyle(SettingsDemoTokens.text2).fixedSize()
            Text(PanelFormat.tokenCount(agent.cacheReadTokens)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SettingsDemoTokens.text).fixedSize()
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .help("Token 类型构成：输入（含缓存写入）\(PanelFormat.tokenCount(agent.inputTokens)) · 输出 \(PanelFormat.tokenCount(agent.outputTokens)) · 缓存读取 \(PanelFormat.tokenCount(agent.cacheReadTokens))")
    }

    private func modelRow(_ model: CanonicalModelSummary) -> some View {
        HStack(spacing: 8) {
            AgentBrandBadge(
                asset: AgentBrandPalette.asset(forModelKey: model.canonicalKey),
                seriesHex: model.colorHex,
                size: AgentBrandBadge.configurationSize,
                followsTheme: false,
                fallbackMonogram: String(model.displayName.prefix(1)).uppercased(),
                frameless: true
            )

            Text(model.displayName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 160, alignment: .leading)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(SettingsDemoTokens.surfaceHover)
                    Capsule()
                        .fill(Color(hex: model.colorHex).opacity(0.85))
                        .frame(width: max(2, proxy.size.width * CGFloat(min(1, max(0, model.sharePercent / 100)))))
                }
            }
            .frame(height: 3.5)

            Text(String(format: "%.1f%%", model.sharePercent))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text2)
                .frame(width: 38, alignment: .trailing)

            Text(model.totalTokensText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text)
                .frame(width: 58, alignment: .trailing)
        }
        .frame(height: 30)
        .background(
            hoveredModelKey == model.canonicalKey ? SettingsDemoTokens.surfaceHover.opacity(0.6) : Color.clear,
            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredModelKey = hovering ? model.canonicalKey : nil
        }
        .help(model.displayName)
    }

    /// 工程分布仅 collector 今日口径提供（topProjects 非今日恒为空），双列对齐无需标题。
    private func projectGrid(_ projects: [AgentProjectUsage], agent: AnalyticsAgentCardItem) -> some View {
        let half = (projects.count + 1) / 2
        let left = Array(projects.prefix(half))
        let right = Array(projects.dropFirst(half))

        return HStack(alignment: .top, spacing: 24) {
            projectColumn(left, agent: agent)
            if !right.isEmpty {
                projectColumn(right, agent: agent)
            }
        }
    }

    private func projectColumn(_ items: [AgentProjectUsage], agent: AnalyticsAgentCardItem) -> some View {
        VStack(spacing: 4) {
            ForEach(items, id: \.name) { project in
                HStack(spacing: 6) {
                    Text(project.name)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(PanelFormat.tokenCount(project.total))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(height: 18)
                .help(projectHelp(project, agent: agent))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func projectHelp(_ project: AgentProjectUsage, agent: AnalyticsAgentCardItem) -> String {
        let share = Double(project.total) / Double(max(1, agent.totalTokens)) * 100
        return "\(project.name) · \(PanelFormat.tokenCount(project.total))（\(String(format: "%.1f", share))%）"
    }

    // MARK: - 状态与文案辅助

    private static func hasDataLossNote(_ note: String?) -> Bool {
        guard let note, !note.isEmpty else { return false }
        return note.contains("跳过") || note.contains("损坏") || note.contains("未记录")
    }

    private func masterRowTooltip(_ agent: AnalyticsAgentCardItem, isHistory: Bool) -> String {
        var parts: [String] = []
        if isHistory { parts.append("历史台账来源") }
        if let note = agent.note, !note.isEmpty {
            let isPlainAggregation = note.hasPrefix("本机会话聚合") && !Self.hasDataLossNote(note)
            if !isPlainAggregation { parts.append(note) }
        }
        return parts.isEmpty ? agent.name : parts.joined(separator: "\n")
    }

    // MARK: - 左栏滚轮路由（参照 TimelineChartCard 本地监听生命周期）

    private func setupScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak scrollController] event in
            guard let scrollController else { return event }
            let consumed: Bool = MainActor.assumeIsolated {
                Self.routeScrollWheel(event, controller: scrollController)
            }
            return consumed ? nil : event
        }
    }

    private func tearDownScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    /// 仅当悬停卡片且左栏确实可滚动时，将纵向滚轮交给左栏 NSScrollView 并吞掉，阻断外层页面滚动。
    /// 返回 true 表示已消费（监听器应返回 nil），false 表示放行原事件。
    @MainActor
    private static func routeScrollWheel(_ event: NSEvent, controller: SlimOverlayScrollController) -> Bool {
        guard controller.isHostHovered else { return false }
        if event.modifierFlags.contains(.command) || abs(event.scrollingDeltaY) <= abs(event.scrollingDeltaX) {
            return false
        }
        guard controller.metrics.isScrollable else { return false }
        controller.forwardScrollWheel(event)
        return true
    }

    private var emptyAgentsPlaceholder: some View {
        HStack {
            Spacer()
            Text("暂无活跃 Agent 消耗数据")
                .font(.system(size: 12))
                .foregroundStyle(SettingsDemoTokens.text3)
            Spacer()
        }
    }
}
