import BruceAppCore
import SwiftUI

/// 表格卡片顶部的三页签条（design/17 §4.2.6）：切换只改 `activeTab`，不发起新查询。
struct RequestLogTabBar: View {
    @ObservedObject var model: RequestLogViewModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(RequestLogTab.allCases) { tab in
                let selected = model.activeTab == tab
                Button {
                    model.activeTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.title)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        if let count = countText(for: tab) {
                            Text(count)
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(
                                    selected ? SettingsDemoTokens.text2 : SettingsDemoTokens.text3
                                )
                        }
                    }
                    .foregroundStyle(
                        selected ? SettingsDemoTokens.text : SettingsDemoTokens.text2
                    )
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(
                        selected ? SettingsDemoTokens.surfaceHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(countText(for: tab).map { "\(tab.title) \($0)" } ?? tab.title)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
    }

    /// 请求日志页签不再重复摘要条总数；供应商/模型页签保留分组数 (design/14 §4.2.12)。
    private func countText(for tab: RequestLogTab) -> String? {
        switch tab {
        case .entries:
            return nil
        case .providers:
            return RequestLogFormat.count(UInt64(model.data.stats?.providers.count ?? 0))
        case .models:
            return RequestLogFormat.count(UInt64(model.data.stats?.models.count ?? 0))
        }
    }
}

/// 供应商 / 模型汇总表（design/17 §4.2.6）。排序、标签与单元格格式化全部走
/// `BruceAppCore.RequestLogStatsPolicy`，7 列宽度适配设置面板有效宽度。
struct RequestLogStatsTableView: View {
    @ObservedObject var model: RequestLogViewModel
    let tab: RequestLogTab
    @Binding var sort: RequestLogStatsSort
    /// C287: 由外层 `RequestLogView` 共享 300ms/500ms 骨架门控与 40ms 逐行替换代数.
    var showsSkeleton: Bool = false
    var inThresholdWindow: Bool = false
    var revealGeneration: Int = 0

    private enum Widths {
        static let requests: CGFloat = 58
        static let tokens: CGFloat = 68
        static let cost: CGFloat = 76
        static let hitRate: CGFloat = 62
        static let speed: CGFloat = 60
        static let firstToken: CGFloat = 66
    }

    var body: some View {
        VStack(spacing: 0) {
            tableHeader
            Divider().overlay(SettingsDemoTokens.separator)
            content
        }
    }

    private var rawRowCount: Int {
        switch tab {
        case .providers:
            return model.data.stats?.providers.count ?? 0
        case .models:
            return model.data.stats?.models.count ?? 0
        case .entries:
            return 0
        }
    }

    private var contentState: RequestLogStatsContentState {
        RequestLogStatsPolicy.contentState(
            isLoading: model.isLoading,
            errorMessage: model.errorMessage,
            hasStats: model.data.stats != nil,
            hasRows: rawRowCount > 0
        )
    }

    private var tableHeader: some View {
        HStack(spacing: 6) {
            headerCell(.name, width: nil, alignment: .leading)
            headerCell(.requests, width: Widths.requests, alignment: .trailing)
            headerCell(.tokens, width: Widths.tokens, alignment: .trailing)
            headerCell(.cost, width: Widths.cost, alignment: .trailing)
            headerCell(.cacheHitRate, width: Widths.hitRate, alignment: .trailing)
            headerCell(.speed, width: Widths.speed, alignment: .trailing)
            headerCell(.firstToken, width: Widths.firstToken, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
    }

    private func title(for column: RequestLogStatsColumn) -> String {
        if column == .name {
            return tab == .providers ? "供应商" : "模型"
        }
        return column.title
    }

    private func headerCell(
        _ column: RequestLogStatsColumn,
        width: CGFloat?,
        alignment: Alignment
    ) -> some View {
        Button {
            sort.toggle(column)
        } label: {
            HStack(spacing: 3) {
                Text(title(for: column))
                if sort.column == column {
                    Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .semibold))
                }
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(SettingsDemoTokens.text3)
            .frame(width: width, alignment: alignment)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        if showsSkeleton {
            statsSkeletonList
        } else {
            switch contentState {
            case .loading:
                if inThresholdWindow {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    statsSkeletonList
                }
            case let .error(message):
                errorState(message)
            case .missingStats:
                placeholder(
                    icon: "exclamationmark.triangle",
                    title: "当前采集器未返回汇总数据",
                    subtitle: "请更新 Bruce Collector 后重试。"
                )
            case .empty:
                placeholder(
                    icon: "chart.bar.xaxis",
                    title: "没有匹配的请求",
                    subtitle: "调整时间范围、Agent 或模型筛选；汇总基于最近 30 天请求明细。"
                )
            case .content:
                if tab == .providers {
                    providerRows
                } else {
                    modelRows
                }
            }
        }
    }

    /// C287: 与 7 列汇总表 34pt 行高 1:1 对齐的骨架屏 (1.2s 扫光, 到达后 40ms 逐行原位替换).
    private var statsSkeletonList: some View {
        SkeletonShimmerScope { phase, suppressed in
            VStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { row in
                    statsSkeletonRow(row: row, phase: phase, suppressed: suppressed)
                    Divider().overlay(SettingsDemoTokens.separator.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab == .providers ? "正在加载供应商汇总" : "正在加载模型汇总")
    }

    private func statsSkeletonRow(row: Int, phase: Double, suppressed: Bool) -> some View {
        let nameWidth: CGFloat = [110, 138, 92, 126, 102][row % 5]
        return HStack(spacing: 6) {
            HStack(spacing: 8) {
                if tab == .providers {
                    ShimmerSkeletonBar(width: 18, height: 18, cornerRadius: 4, phase: phase, motionSuppressed: suppressed)
                }
                ShimmerSkeletonBar(width: nameWidth, height: 10, phase: phase, motionSuppressed: suppressed)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ShimmerSkeletonBar(width: 34, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: Widths.requests, alignment: .trailing)
            ShimmerSkeletonBar(width: 44, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: Widths.tokens, alignment: .trailing)
            ShimmerSkeletonBar(width: 48, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: Widths.cost, alignment: .trailing)
            ShimmerSkeletonBar(width: 38, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: Widths.hitRate, alignment: .trailing)
            ShimmerSkeletonBar(width: 40, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: Widths.speed, alignment: .trailing)
            ShimmerSkeletonBar(width: 42, height: 10, phase: phase, motionSuppressed: suppressed)
                .frame(width: Widths.firstToken, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    private var providerRows: some View {
        let rows = RequestLogStatsPolicy.sortedProviders(
            model.data.stats?.providers ?? [],
            by: sort
        )
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    providerRow(row)
                        .skeletonRowReveal(index: index, generation: revealGeneration)
                    Divider().overlay(SettingsDemoTokens.separator.opacity(0.6))
                }
            }
        }
    }

    private var modelRows: some View {
        let rows = RequestLogStatsPolicy.sortedModels(
            model.data.stats?.models ?? [],
            by: sort
        )
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    modelRow(row)
                        .skeletonRowReveal(index: index, generation: revealGeneration)
                    Divider().overlay(SettingsDemoTokens.separator.opacity(0.6))
                }
            }
        }
    }

    private func providerRow(_ row: RequestLogProviderStatRow) -> some View {
        let label = RequestLogStatsPolicy.providerLabel(
            agentId: row.agentId,
            providerId: row.providerId
        )
        return HStack(spacing: 6) {
            HStack(spacing: 8) {
                AgentBrandBadge(
                    asset: AgentBrandPalette.asset(forAgent: row.agentId),
                    seriesHex: PanelAgentColor.resolve(agentID: row.agentId).hex,
                    size: AgentBrandBadge.configurationSize,
                    followsTheme: false,
                    fallbackMonogram: "?",
                    frameless: true
                )
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(
                RequestLogStatsPolicy.providerIdentifier(
                    agentId: row.agentId,
                    providerId: row.providerId
                )
            )
            metricCells(
                requestCount: row.requestCount,
                tokens: row.tokens,
                costUsd: row.costUsd,
                pricedRequestCount: row.pricedRequestCount,
                unpricedRequestCount: row.unpricedRequestCount,
                cacheReadTokens: row.cacheReadTokens,
                cacheableInputTokens: row.cacheableInputTokens,
                speedOutputTokens: row.speedOutputTokens,
                speedLatencyMs: row.speedLatencyMs,
                nativeFirstTokenMedianMs: row.nativeFirstTokenMedianMs,
                nativeFirstTokenSampleCount: row.nativeFirstTokenSampleCount,
                estimatedFirstTokenMedianMs: row.estimatedFirstTokenMedianMs,
                estimatedFirstTokenSampleCount: row.estimatedFirstTokenSampleCount
            )
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    private func modelRow(_ row: RequestLogModelStatRow) -> some View {
        let label = RequestLogStatsPolicy.modelLabel(row.model)
        return HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10.6, design: .monospaced))
                .foregroundStyle(
                    row.model == nil ? SettingsDemoTokens.text3 : SettingsDemoTokens.text
                )
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(label)
            metricCells(
                requestCount: row.requestCount,
                tokens: row.tokens,
                costUsd: row.costUsd,
                pricedRequestCount: row.pricedRequestCount,
                unpricedRequestCount: row.unpricedRequestCount,
                cacheReadTokens: row.cacheReadTokens,
                cacheableInputTokens: row.cacheableInputTokens,
                speedOutputTokens: row.speedOutputTokens,
                speedLatencyMs: row.speedLatencyMs,
                nativeFirstTokenMedianMs: row.nativeFirstTokenMedianMs,
                nativeFirstTokenSampleCount: row.nativeFirstTokenSampleCount,
                estimatedFirstTokenMedianMs: row.estimatedFirstTokenMedianMs,
                estimatedFirstTokenSampleCount: row.estimatedFirstTokenSampleCount
            )
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    @ViewBuilder
    private func metricCells(
        requestCount: UInt64,
        tokens: UInt64,
        costUsd: Double,
        pricedRequestCount: UInt64,
        unpricedRequestCount: UInt64,
        cacheReadTokens: UInt64,
        cacheableInputTokens: UInt64,
        speedOutputTokens: UInt64,
        speedLatencyMs: UInt64,
        nativeFirstTokenMedianMs: Int64?,
        nativeFirstTokenSampleCount: UInt64,
        estimatedFirstTokenMedianMs: Int64?,
        estimatedFirstTokenSampleCount: UInt64
    ) -> some View {
        let costText = RequestLogStatsPolicy.costText(
            costUsd: costUsd,
            pricedRequestCount: pricedRequestCount
        )
        let costUnpriced = pricedRequestCount == 0
        let hitRateText = RequestLogStatsPolicy.cacheHitRateText(
            cacheReadTokens: cacheReadTokens,
            cacheableInputTokens: cacheableInputTokens
        )
        let speedText = RequestLogStatsPolicy.summarySpeedText(
            speedOutputTokens: speedOutputTokens,
            speedLatencyMs: speedLatencyMs
        )
        let firstTokenText = RequestLogStatsPolicy.firstTokenText(
            nativeMedianMs: nativeFirstTokenMedianMs,
            nativeSampleCount: nativeFirstTokenSampleCount,
            estimatedMedianMs: estimatedFirstTokenMedianMs,
            estimatedSampleCount: estimatedFirstTokenSampleCount
        )
        let hasFirstToken = firstTokenText != "—"
        valueCell(RequestLogFormat.count(requestCount), width: Widths.requests)
        valueCell(
            RequestLogFormat.tokens(tokens),
            width: Widths.tokens,
            help: RequestLogFormat.count(tokens)
        )
        valueCell(
            costText,
            width: Widths.cost,
            color: costUnpriced ? SettingsDemoTokens.text3 : SettingsDemoTokens.text,
            help: RequestLogStatsPolicy.costTooltip(
                costUsd: costUsd,
                pricedRequestCount: pricedRequestCount,
                unpricedRequestCount: unpricedRequestCount
            )
        )
        valueCell(
            hitRateText,
            width: Widths.hitRate,
            color: cacheableInputTokens == 0 ? SettingsDemoTokens.text3 : SettingsDemoTokens.text2,
            help: RequestLogStatsPolicy.cacheHitRateTooltip(
                cacheReadTokens: cacheReadTokens,
                cacheableInputTokens: cacheableInputTokens
            )
        )
        valueCell(
            speedText,
            width: Widths.speed,
            color: speedLatencyMs == 0 ? SettingsDemoTokens.text3 : SettingsDemoTokens.text2,
            help: RequestLogStatsPolicy.summarySpeedTooltip(
                speedOutputTokens: speedOutputTokens,
                speedLatencyMs: speedLatencyMs
            )
        )
        valueCell(
            firstTokenText,
            width: Widths.firstToken,
            color: hasFirstToken ? SettingsDemoTokens.text2 : SettingsDemoTokens.text3,
            help: RequestLogStatsPolicy.firstTokenTooltip(
                nativeMedianMs: nativeFirstTokenMedianMs,
                nativeSampleCount: nativeFirstTokenSampleCount,
                estimatedMedianMs: estimatedFirstTokenMedianMs,
                estimatedSampleCount: estimatedFirstTokenSampleCount
            )
        )
    }

    private func valueCell(
        _ text: String,
        width: CGFloat,
        color: Color = SettingsDemoTokens.text2,
        help: String? = nil
    ) -> some View {
        let cell = Text(text)
            .font(.system(size: 10.6, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
        if let help {
            return AnyView(cell.help(help))
        }
        return AnyView(cell)
    }

    private func placeholder(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(SettingsDemoTokens.text3)
                .frame(width: 34, height: 34)
                .background(SettingsDemoTokens.surfaceHover, in: RoundedRectangle(cornerRadius: 9))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(SettingsDemoTokens.text2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func errorState(_ message: String) -> some View {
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
}
