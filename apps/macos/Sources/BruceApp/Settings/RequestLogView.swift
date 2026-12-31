import AppKit
import BruceAppCore
import SwiftUI

/// 设置中心「请求日志」页 (design/14, design/17): 工具栏 + 摘要条 +
/// 三页签表格卡片（请求日志明细 / 供应商汇总 / 模型汇总）+ 居中详情 Sheet。
struct RequestLogView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @Environment(\.motionSuppressed) private var motionSuppressed
    @StateObject private var model: RequestLogViewModel
    /// C287: 300ms 加载门槛 + 500ms 最短保持骨架门控 (后台静默刷新不触发).
    @StateObject private var skeletonGate = DelayedLoadingGateObserver(
        delay: FeedbackMotionConstants.skeletonDelay,
        minimumDisplay: FeedbackMotionConstants.loadingMinimumDisplay
    )
    @State private var refreshCoordinator: RequestLogRefreshCoordinator?
    @State private var manualRefreshActive = false
    @State private var providerSort = RequestLogStatsSort()
    @State private var modelSort = RequestLogStatsSort()
    /// C348: 压制外接鼠标下 17pt legacy 滚动条占位，使高亮行与分隔线横向 100% 填满卡片全宽。
    @State private var entriesScrollController = SlimOverlayScrollController()
    @State private var isHoveringEntriesList = false

    init(collectorURL: URL?) {
        _model = StateObject(wrappedValue: RequestLogViewModel(collectorURL: collectorURL))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbar
            summary
            scopeLine
            tableCard
        }
        .task {
            if refreshCoordinator == nil {
                let viewModel = model
                let refresh = RequestLogRefreshCoordinator(
                    observe: { [weak coordinator] in
                        guard let coordinator else { return .skipped }
                        return await coordinator.observeLocalUsageForRequestLog()
                    },
                    onReload: { manual in
                        if manual {
                            await viewModel.refresh(highlightNew: false)
                        } else {
                            await viewModel.refreshInPlace()
                        }
                    }
                )
                refreshCoordinator = refresh
            }
            if let refresh = refreshCoordinator {
                coordinator.setRequestLogCycleObserver { [weak refresh] _, outcome in
                    refresh?.schedulerCycleAdvanced(outcome: outcome)
                }
            }
            _ = model.updateAvailableAgents(usedAgentIDs(for: model.range))
            await model.loadIfNeeded()
            refreshCoordinator?.pageAppeared()
        }
        .onDisappear {
            skeletonGate.reset()
            refreshCoordinator?.pageDisappeared()
            coordinator.setRequestLogCycleObserver(nil)
        }
        .onChange(of: model.isUserInitiatedLoading, initial: true) { _, loading in
            skeletonGate.update(isLoading: loading)
        }
        .onChange(of: model.range) { _, newRange in
            _ = model.updateAvailableAgents(usedAgentIDs(for: newRange))
            Task { await model.reloadForFilterChange() }
        }
        // 范围使用集合随快照更新：图标集合同步更新；当前选中 Agent 失效时回落「全部」并重查。
        .onChange(of: appModel.moduleArtifacts[.agentUsage]) { _, _ in
            if model.updateAvailableAgents(usedAgentIDs(for: model.range)) {
                Task { await model.reloadForFilterChange() }
            }
        }
        .sheet(item: $model.selectedEntry) { entry in
            RequestLogDetailSheet(entry: entry)
        }
    }

    /// 所选时间范围使用过的受支持 Agent（design/14 §4.2.12，与用量快照同源）。
    private func usedAgentIDs(for range: RequestLogRange) -> Set<String> {
        Set(
            appModel.analyticsSnapshot(range: range.analyticsTimeRange).agents
                .filter { $0.totalTokens > 0 }
                .map(\.agentID)
        )
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            FluentSegmentedPicker(
                options: RequestLogRange.allCases.map { ($0.title, $0) },
                selection: $model.range
            )

            agentFilterCapsule

            Menu {
                Button("全部模型") { model.setModel(nil) }
                Divider()
                ForEach(model.modelOptions, id: \.self) { name in
                    Button(name) { model.setModel(name) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(model.selectedModel ?? "全部模型")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(SettingsDemoTokens.text2)
                .frame(height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Spacer(minLength: 8)

            Button {
                Task {
                    manualRefreshActive = true
                    if let refreshCoordinator {
                        await refreshCoordinator.manualRefresh()
                    } else {
                        await model.refresh()
                    }
                    manualRefreshActive = false
                    if let error = model.errorMessage {
                        appModel.postSettingsToast("请求日志刷新失败：\(error)", tone: .warn)
                    } else {
                        appModel.postSettingsToast(
                            "请求日志已同步 · 共 \(RequestLogFormat.count(model.data.total)) 条",
                            tone: .ok
                        )
                    }
                }
            } label: {
                FullTurnSpinningIcon(
                    systemName: "arrow.clockwise",
                    isSpinning: manualRefreshActive || model.isUserInitiatedLoading,
                    font: .system(size: 12, weight: .medium)
                )
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .background(SettingsDemoTokens.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )
            .disabled(model.isLoading || manualRefreshActive)
            .help("同步并刷新")
        }
    }

    /// 行内 Agent 单选图标胶囊 (design/14 §4.2.12)：「全部」+ 当前范围使用过的 Agent 图标。
    private var agentFilterCapsule: some View {
        let allSelected = model.selectedAgentID == nil
        return HStack(spacing: 2) {
            Button {
                model.selectAllAgents()
            } label: {
                Text("全部")
                    .font(.system(size: 11.5, weight: allSelected ? .semibold : .medium))
                    .foregroundStyle(
                        allSelected ? SettingsDemoTokens.segSelectedText : SettingsDemoTokens.text2
                    )
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background {
                        if allSelected { selectedIslandBackground }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("显示全部 Agent 日志")
            .accessibilityAddTraits(allSelected ? .isSelected : [])

            ForEach(model.availableAgents) { agent in
                let selected = model.selectedAgentID == agent.id
                Button {
                    model.selectAgent(agent.id)
                } label: {
                    AgentBrandBadge(
                        asset: AgentBrandPalette.asset(forAgent: agent.id),
                        seriesHex: PanelAgentColor.resolve(agentID: agent.id).hex,
                        size: AgentBrandBadge.configurationSize,
                        followsTheme: false,
                        fallbackMonogram: String(agent.name.prefix(1)).uppercased(),
                        frameless: true
                    )
                    .opacity(selected ? 1 : 0.8)
                    .frame(width: 27, height: 22)
                    .background {
                        if selected { selectedIslandBackground }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(agent.name)
                .accessibilityLabel("只看 \(agent.name)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .frame(height: 28)
        .background(SettingsDemoTokens.segTrack, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private var selectedIslandBackground: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(SettingsDemoTokens.segSelectedBg)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.segSelectedBorder, lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.10), radius: 2, x: 0, y: 1)
    }

    private var summary: some View {
        let data = model.data.effectiveSummary
        let unpriced = RequestLogStatsPolicy.summaryIsUnpriced(
            total: model.data.total,
            summary: data
        )
        return HStack(spacing: 0) {
            summaryMetric("请求数", RequestLogFormat.count(model.data.total))
            summaryDivider
            summaryMetric("Token 合计", RequestLogFormat.tokens(data.tokens))
            summaryDivider
            summaryMetric(
                "已计价费用",
                RequestLogStatsPolicy.summaryCostText(total: model.data.total, summary: data),
                muted: unpriced,
                help: RequestLogStatsPolicy.summaryCostTooltip(
                    total: model.data.total,
                    summary: data
                )
            )
            summaryDivider
            summaryMetric("平均每请求", RequestLogFormat.tokens(data.avgTokens))
        }
        .frame(height: 54)
        .background(SettingsDemoTokens.surface, in: RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func summaryMetric(
        _ title: String,
        _ value: String,
        muted: Bool = false,
        help: String? = nil
    ) -> some View {
        let metric = VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(SettingsDemoTokens.text3)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(muted ? SettingsDemoTokens.text3 : SettingsDemoTokens.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        if let help {
            metric.help(help)
        } else {
            metric
        }
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(SettingsDemoTokens.separator)
            .frame(width: 1, height: 30)
    }

    private var scopeLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 10))
            Text("本机会话日志 · 保留 30 天")
                .font(.system(size: 10.5))
        }
        .foregroundStyle(SettingsDemoTokens.text2)
        .lineLimit(1)
        .help("基于本机会话日志，不包含未落盘的失败请求；明细保留 30 天。首版支持 \(RequestLogViewModel.supportedAgentNames)。")
    }

    private var tableCard: some View {
        VStack(spacing: 0) {
            RequestLogTabBar(model: model)
            Divider().overlay(SettingsDemoTokens.separator)
            if model.activeTab == .entries {
                tableHeader
                Divider().overlay(SettingsDemoTokens.separator)
                if skeletonGate.showsLoading {
                    entriesSkeletonList
                } else if model.isUserInitiatedLoading && model.data.entries.isEmpty {
                    // C287: 300ms 门槛内不显示单独加载状态, 也不误闪空态文案, 保持固定高度零跳动.
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = model.errorMessage, model.data.entries.isEmpty {
                    tableError(error)
                } else if model.data.entries.isEmpty {
                    tableEmpty
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            SlimOverlayScrollBridge(
                                controller: entriesScrollController,
                                contentVersion: entriesScrollContentVersion
                            )
                            .frame(width: 0, height: 0)

                            LazyVStack(spacing: 0) {
                                ForEach(Array(model.data.entries.enumerated()), id: \.element.id) { index, entry in
                                    tableRow(entry)
                                        .skeletonRowReveal(
                                            index: index,
                                            generation: skeletonGate.revealGeneration
                                        )
                                    Divider().overlay(SettingsDemoTokens.separator.opacity(0.6))
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .overlay(alignment: .trailing) {
                        SlimOverlayScrollbar(
                            coordinateSpaceName: "RequestLogEntriesScrollbarTrack",
                            metrics: entriesScrollController.metrics,
                            isHostHovered: isHoveringEntriesList,
                            motionSuppressed: motionSuppressed,
                            onDragFraction: { fraction in
                                entriesScrollController.scrollTo(fraction: fraction)
                            }
                        )
                    }
                    .onHover { hovering in
                        isHoveringEntriesList = hovering
                    }
                }
                Divider().overlay(SettingsDemoTokens.separator)
                tableFooter
            } else if model.activeTab == .providers {
                RequestLogStatsTableView(
                    model: model,
                    tab: .providers,
                    sort: $providerSort,
                    showsSkeleton: skeletonGate.showsLoading,
                    inThresholdWindow: model.isUserInitiatedLoading && !skeletonGate.showsLoading,
                    revealGeneration: skeletonGate.revealGeneration
                )
            } else {
                RequestLogStatsTableView(
                    model: model,
                    tab: .models,
                    sort: $modelSort,
                    showsSkeleton: skeletonGate.showsLoading,
                    inThresholdWindow: model.isUserInitiatedLoading && !skeletonGate.showsLoading,
                    revealGeneration: skeletonGate.revealGeneration
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 430)
        .background(SettingsDemoTokens.surface, in: RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous))
    }

    private var tableHeader: some View {
        HStack(spacing: 6) {
            headerCell("时间", width: 92)
            headerCell("Agent", width: 104)
            headerCell("模型", width: 128)
            headerCell("新鲜输入", width: 60, alignment: .trailing)
            headerCell("输出", width: 52, alignment: .trailing)
            headerCell("缓存读", width: 66, alignment: .trailing)
            headerCell("费用", width: 62, alignment: .trailing)
            headerCell("速度", width: 58, alignment: .trailing)
            headerCell("工程", width: nil)
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
    }

    private func headerCell(
        _ title: String,
        width: CGFloat?,
        alignment: Alignment = .leading
    ) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(SettingsDemoTokens.text3)
            .frame(width: width, alignment: alignment)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
    }

    private var entriesScrollContentVersion: Int {
        var hasher = Hasher()
        hasher.combine(model.page)
        hasher.combine(model.data.entries.count)
        hasher.combine(model.data.entries.first?.id)
        hasher.combine(model.data.entries.last?.id)
        return hasher.finalize()
    }

    private func tableRow(_ entry: RequestLogEntryModel) -> some View {
        RequestLogEntryRow(
            entry: entry,
            highlighted: model.highlightedEntryIDs.contains(entry.id),
            onSelect: { model.selectedEntry = entry },
            onCopyModel: { modelName in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(modelName, forType: .string)
                appModel.postSettingsToast("已复制模型名：\(modelName)", tone: .ok)
            }
        )
    }

    /// C287: 与明细表 9 列宽和 34pt 行高 1:1 对齐的骨架屏 (300ms 门槛显现, 1.2s 扫光, 到达后原位 40ms 逐行替换).
    private var entriesSkeletonList: some View {
        SkeletonShimmerScope { phase, suppressed in
            VStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { row in
                    entriesSkeletonRow(row: row, phase: phase, suppressed: suppressed)
                    Divider().overlay(SettingsDemoTokens.separator.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载请求日志")
    }

    private func entriesSkeletonRow(row: Int, phase: Double, suppressed: Bool) -> some View {
        let modelWidth: CGFloat = [92, 108, 78, 114, 86][row % 5]
        let projectWidth: CGFloat = [74, 56, 90, 64, 82][row % 5]
        return HStack(spacing: 6) {
            ShimmerSkeletonBar(width: 72, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: 92, alignment: .leading)
            HStack(spacing: 8) {
                ShimmerSkeletonBar(width: 18, height: 18, cornerRadius: 4, phase: phase, motionSuppressed: suppressed)
                ShimmerSkeletonBar(width: 62, height: 10, phase: phase, motionSuppressed: suppressed)
            }
            .frame(width: 104, alignment: .leading)
            ShimmerSkeletonBar(width: modelWidth, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: 128, alignment: .leading)
            ShimmerSkeletonBar(width: 40, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: 60, alignment: .trailing)
            ShimmerSkeletonBar(width: 34, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: 52, alignment: .trailing)
            ShimmerSkeletonBar(width: 44, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: 66, alignment: .trailing)
            ShimmerSkeletonBar(width: 42, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: 62, alignment: .trailing)
            ShimmerSkeletonBar(width: 38, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: 58, alignment: .trailing)
            ShimmerSkeletonBar(width: projectWidth, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    private var tableEmpty: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 18))
                .foregroundStyle(SettingsDemoTokens.text3)
                .frame(width: 34, height: 34)
                .background(SettingsDemoTokens.surfaceHover, in: RoundedRectangle(cornerRadius: 9))
            Text("没有匹配的请求")
                .font(.system(size: 13, weight: .semibold))
            Text("调整时间范围、Agent 或模型筛选；请求明细只保留最近 30 天。")
                .font(.system(size: 11))
                .foregroundStyle(SettingsDemoTokens.text2)
                .multilineTextAlignment(.center)
            if let notice = model.data.notice {
                Text(notice)
                    .font(.system(size: 10.5))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func tableError(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 18))
                .foregroundStyle(SettingsDemoTokens.warn)
                .frame(width: 34, height: 34)
                .background(SettingsDemoTokens.surfaceHover, in: RoundedRectangle(cornerRadius: 9))
            Text("请求日志暂不可用")
                .font(.system(size: 13, weight: .semibold))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(SettingsDemoTokens.text2)
                .multilineTextAlignment(.center)
            Button("重试") { Task { await model.refresh() } }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    /// 页脚只保留居中分页组 (design/14 §4.2.12)：无重复总数、无 50 条/页选择器，固定每页 50 条。
    private var tableFooter: some View {
        HStack(spacing: 10) {
            Button {
                Task { await model.previousPage() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(model.page == 0)
            Text("第 \(model.page + 1) / \(model.pageCount) 页")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text2)
                .frame(minWidth: 70)
            Button {
                Task { await model.nextPage() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(model.page + 1 >= model.pageCount)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .frame(height: 38)
    }
}

// MARK: - 请求明细行 (C344 3C 扫描线降噪 + 悬停快捷复制)

private struct RequestLogEntryRow: View {
    let entry: RequestLogEntryModel
    let highlighted: Bool
    let onSelect: () -> Void
    let onCopyModel: (String) -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(RequestLogFormat.time(entry.occurredAt))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text3)
                .frame(width: 92, alignment: .leading)

            HStack(spacing: 8) {
                AgentBrandBadge(
                    asset: AgentBrandPalette.asset(forAgent: entry.agentId),
                    seriesHex: PanelAgentColor.resolve(agentID: entry.agentId).hex,
                    size: AgentBrandBadge.configurationSize,
                    followsTheme: false,
                    fallbackMonogram: "?",
                    frameless: true
                )
                Text(RequestLogViewModel.agentName(entry.agentId))
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
            }
            .frame(width: 104, alignment: .leading)

            HStack(spacing: 4) {
                Text(entry.displayModel)
                    .font(.system(size: 10.6, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                if hovering {
                    Button {
                        onCopyModel(entry.displayModel)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(SettingsDemoTokens.text2)
                            .frame(width: 16, height: 16)
                            .background(
                                SettingsDemoTokens.surface,
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("复制模型名")
                    .accessibilityLabel("复制模型名 \(entry.displayModel)")
                }
            }
            .frame(width: 128, alignment: .leading)

            numberCell(entry.input, width: 60)
            numberCell(entry.output, width: 52)
            numberCell(entry.cacheRead, width: 66)

            Text(RequestLogFormat.rowCost(entry.costUsd))
                .font(.system(size: 10.8, weight: entry.costUsd == nil ? .regular : .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(entry.costUsd == nil ? SettingsDemoTokens.text3 : SettingsDemoTokens.text)
                .frame(width: 62, alignment: .trailing)

            Text(entry.speedText)
                .font(.system(size: 10.4, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SettingsDemoTokens.text3)
                .lineLimit(1)
                .frame(width: 58, alignment: .trailing)

            Text(entry.project ?? "—")
                .font(.system(size: 10))
                .foregroundStyle(SettingsDemoTokens.text3)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 34)
        // C348: 显式指定 Rectangle 形状，避免 macOS 26/27 SwiftUI 继承外层 tableCard 的 12pt 圆角。
        .background(
            hovering
                ? SettingsDemoTokens.surfaceHover
                : (highlighted ? SettingsDemoTokens.accent.opacity(0.16) : Color.clear),
            in: Rectangle()
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(SettingsDemoTokens.accent)
                .frame(width: 3)
                .opacity(highlighted ? 1 : 0)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.8), value: highlighted)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
    }

    private func numberCell(_ value: UInt64, width: CGFloat) -> some View {
        Text(RequestLogFormat.count(value))
            .font(.system(size: 10.6, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(SettingsDemoTokens.text3)
            .frame(width: width, alignment: .trailing)
    }
}
