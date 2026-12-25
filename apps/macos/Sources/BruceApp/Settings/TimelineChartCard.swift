import Charts
import SwiftUI
import BruceAppCore

/// 时序趋势面积分析卡片 (基于 Swift Charts 原生渲染, C290 单行零抖动顶栏 + 图内悬浮用量卡).
struct TimelineChartCard: View {
    let points: [AnalyticsTimelinePoint]
    let granularity: AnalyticsTimelineGranularity
    let peakSummary: String
    let avgSummary: String
    let availableAgents: [AnalyticsAgentCardItem]
    let availableModels: [CanonicalModelSummary]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var mode: AnalyticsChartSeriesMode = .byAgent
    @State private var selectedLabel: String? = nil
    @State private var hoverPointerY: CGFloat = 110
    @State private var hoverCardSize: CGSize = CGSize(width: 214, height: 126)
    @State private var avgBadgeSize: CGSize = CGSize(width: 82, height: 21)
    @State private var hadVisibleHoverCard: Bool = false

    // C163 / C165: 视口状态只存倍率与起点, 计算见 AnalyticsTimelineViewport (Windows timelineViewport 同口径)
    @State private var zoomLevel: Double = 1.0
    @State private var startIndex: Int = 0
    /// 拖拽 / 捏合开始时的视口: 手势给的是累计位移 / 累计倍率, 必须相对起点计算 (C165).
    @State private var dragBase: AnalyticsTimelineViewport? = nil
    @State private var pinchBase: AnalyticsTimelineViewport? = nil
    @State private var chartWidth: CGFloat = 0
    @State private var scrollPanRemainder: CGFloat = 0
    @State private var isHoveringChart: Bool = false
    @State private var scrollMonitor: Any? = nil

    /// C290: 有数据绘区与空态占位严格锁死同一高度, 保证全模式/缩放/空态 0pt 高度跳动,
    /// 并把移除图例条与底部栏后释放的空间回补给绘区, 平衡右侧「模型用量排行」L1 等高双栏视野.
    private static let chartHeight: CGFloat = 276
    private static let hoverCardWidth: CGFloat = 214

    private struct ChartDataPoint: Identifiable {
        var id: String { "\(date)_\(seriesKey)" }
        let date: String
        let seriesKey: String
        let seriesName: String
        let seriesColor: Color
        let value: Double
    }

    var body: some View {
        FluentCard {
            VStack(alignment: .leading, spacing: 10) {
                // C290: 单行 24pt 齐平顶栏 (标题 + 定宽缩放条 + 4 维度分段器), 980pt 最小窗宽下零换行零抖动
                HStack(alignment: .center, spacing: 6) {
                    Text("时序趋势")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 4)

                    zoomControls

                    FluentSegmentedPicker(
                        options: AnalyticsChartSeriesMode.allCases.map { ($0.displayName, $0) },
                        selection: $mode,
                        horizontalPadding: 7,
                        verticalPadding: 2.5
                    )
                }
                .frame(height: 24)

                // Swift Charts 恒高绘区 (空态同高 276pt, minimap 以 overlay 叠放, 全程 0pt 高度变动)
                ZStack {
                    if chartPoints.isEmpty {
                        emptyChartPlaceholder
                    } else {
                        chartView
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: Self.chartHeight)
                .overlay(alignment: .bottom) {
                    if !chartPoints.isEmpty && viewport.isZoomedOrPanned {
                        minimapIndicator
                            .padding(.leading, mode == .cost ? 46 : 38)
                            .padding(.trailing, 8)
                            .padding(.bottom, 25)
                            .allowsHitTesting(false)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .onChange(of: mode) { _, _ in
            selectedLabel = nil
            hadVisibleHoverCard = false
        }
    }

    // MARK: - Swift Charts 主图 (默认且固定为单调样条面积图 + 图内悬浮用量卡 + 绘区右上角均值微标)

    private struct DisplayedAxisTick: Identifiable {
        let label: String
        let isPeak: Bool
        let anchor: UnitPoint
        var id: String { label }
    }

    private var chartView: some View {
        let ticks = displayedXAxisTicks
        let tickByLabel = Dictionary(uniqueKeysWithValues: ticks.map { ($0.label, $0) })
        let peakColor = peakHighlightColor
        let activeSeries = activeSeriesMeta
        let colorsByKey = resolvedSeriesColorHexes
        let selected = isDragging ? nil : selectedPoint
        let activeHighlightPoints: [ChartDataPoint] = {
            guard let selected else { return [] }
            return chartPoints.filter { item in
                guard item.date == selected.label else { return false }
                return item.value > 0 || (mode == .cost ? selected.costUsd == 0 : selected.totalTokens == 0)
            }
        }()

        return Chart {
            ForEach(chartPoints) { item in
                AreaMark(
                    x: .value("Time", item.date),
                    y: .value(yAxisTitle, item.value),
                    series: .value("Series", item.seriesName)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [item.seriesColor.opacity(0.34), item.seriesColor.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.monotone)

                LineMark(
                    x: .value("Time", item.date),
                    y: .value(yAxisTitle, item.value),
                    series: .value("Series", item.seriesName)
                )
                .foregroundStyle(item.seriesColor)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .interpolationMethod(.monotone)

                if visiblePoints.count <= 14 {
                    PointMark(
                        x: .value("Time", item.date),
                        y: .value(yAxisTitle, item.value)
                    )
                    .foregroundStyle(item.seriesColor)
                    .symbolSize(16)
                }
            }

            if let selected {
                RuleMark(x: .value("Time", selected.label))
                    .foregroundStyle(SettingsDemoTokens.separator.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                ForEach(activeHighlightPoints) { item in
                    PointMark(
                        x: .value("Time", item.date),
                        y: .value(yAxisTitle, item.value)
                    )
                    .symbol {
                        Circle()
                            .fill(item.seriesColor)
                            .frame(width: 8, height: 8)
                            .overlay(
                                Circle()
                                    .strokeBorder(SettingsDemoTokens.surface, lineWidth: 1.8)
                            )
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plotRect = proxy.plotFrame.map { geo[$0] } ?? geo.frame(in: .local)
                let avgBadge = TimelineHoverPresentation.plotAverageBadgeText(
                    points: points,
                    mode: mode,
                    granularity: granularity
                )
                let hoverState: (content: TimelineHoverPresentation.HoverCardContent, placement: TimelineHoverPresentation.PlacementResult)? = {
                    guard let selected,
                          let rawX = proxy.position(forX: selected.label) else { return nil }
                    let crosshairX = plotRect.minX + rawX
                    let isSelectedPeak = peakIndex.map { points[$0].label == selected.label } ?? false
                    let content = TimelineHoverPresentation.buildHoverContent(
                        point: selected,
                        allPoints: points,
                        mode: mode,
                        granularity: granularity,
                        series: activeSeries,
                        resolvedColors: colorsByKey,
                        isPeak: isSelectedPeak
                    )
                    let placement = TimelineHoverPresentation.computeCardPlacement(
                        crosshairX: crosshairX,
                        pointerY: hoverPointerY,
                        cardSize: hoverCardSize,
                        plotRect: plotRect,
                        avgBadgeSize: avgBadge == nil ? .zero : avgBadgeSize
                    )
                    return (content, placement)
                }()

                ZStack(alignment: .topLeading) {
                    // 连续悬停探测层: 精确驱动选点与指针 Y, 离开绘区立即清空绝不粘滞挡曲线
                    Color.clear
                        .contentShape(Rectangle())
                        .onContinuousHover(coordinateSpace: .local) { phase in
                            switch phase {
                            case .active(let location):
                                guard !isDragging, plotRect.width > 0 else { return }
                                guard plotRect.contains(location) else {
                                    if selectedLabel != nil {
                                        selectedLabel = nil
                                        hadVisibleHoverCard = false
                                    }
                                    return
                                }
                                let relX = location.x - plotRect.minX
                                let resolved: String? = proxy.value(atX: relX, as: String.self) ?? {
                                    guard !visiblePoints.isEmpty else { return nil }
                                    let ratio = min(max(relX / plotRect.width, 0), 0.9999)
                                    let idx = Int(ratio * CGFloat(visiblePoints.count))
                                    return visiblePoints[min(visiblePoints.count - 1, max(0, idx))].label
                                }()
                                hoverPointerY = location.y
                                if selectedLabel != resolved {
                                    selectedLabel = resolved
                                }
                            case .ended:
                                selectedLabel = nil
                                hadVisibleHoverCard = false
                            }
                        }

                    // 绘区右上角「时均 / 日均 / 月均」微标 (仅与浮卡碰撞时自动淡出)
                    if let avgBadge {
                        plotAveragePill(prefix: avgBadge.prefix, value: avgBadge.value)
                            .background(
                                GeometryReader { badgeGeo in
                                    Color.clear
                                        .onAppear { avgBadgeSize = badgeGeo.size }
                                        .onChange(of: badgeGeo.size) { _, newSize in avgBadgeSize = newSize }
                                }
                            )
                            .offset(
                                x: max(plotRect.minX + 4, plotRect.maxX - avgBadgeSize.width - 6),
                                y: plotRect.minY + 4
                            )
                            .opacity((hoverState?.placement.overlapsAverageBadge ?? false) ? 0 : 1)
                            .animation(motionSuppressed ? nil : .easeOut(duration: 0.11), value: hoverState?.placement.overlapsAverageBadge ?? false)
                            .allowsHitTesting(false)
                    }

                    // 图内紧凑清单悬浮用量卡 (allowsHitTesting = false, 智能左右避让, 首次出现零飞入)
                    if let hoverState {
                        hoverUsageCard(hoverState.content)
                            .frame(width: Self.hoverCardWidth)
                            .background(
                                GeometryReader { cardGeo in
                                    Color.clear
                                        .onAppear { hoverCardSize = cardGeo.size }
                                        .onChange(of: cardGeo.size) { _, newSize in hoverCardSize = newSize }
                                }
                            )
                            .offset(x: hoverState.placement.origin.x, y: hoverState.placement.origin.y)
                            .animation(
                                (motionSuppressed || !hadVisibleHoverCard) ? nil : .easeOut(duration: 0.09),
                                value: hoverState.placement.origin
                            )
                            .onAppear {
                                DispatchQueue.main.async {
                                    hadVisibleHoverCard = true
                                }
                            }
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    let base = dragBase ?? viewport
                    if dragBase == nil {
                        dragBase = base
                        selectedLabel = nil
                        hadVisibleHoverCard = false
                    }
                    apply(base.dragged(translation: value.translation.width, pointWidth: pointWidth))
                }
                .onEnded { _ in
                    dragBase = nil
                }
        )
        .simultaneousGesture(
            TapGesture(count: 2)
                .onEnded {
                    withAnimation(motionSuppressed ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        resetViewport()
                    }
                }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let base = pinchBase ?? viewport
                    if pinchBase == nil {
                        pinchBase = base
                        selectedLabel = nil
                        hadVisibleHoverCard = false
                    }
                    apply(base.pinched(magnification: value.magnification))
                }
                .onEnded { _ in
                    pinchBase = nil
                }
        )
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { chartWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, width in chartWidth = width }
            }
        )
        .onHover { hovering in
            isHoveringChart = hovering
            if hovering {
                setupScrollMonitor()
            } else {
                tearDownScrollMonitor()
                selectedLabel = nil
                hadVisibleHoverCard = false
            }
        }
        .onDisappear {
            tearDownScrollMonitor()
        }
        // 换范围 (标签序列变化) 才复位视口; 同一范围的后台刷新保留缩放 (C165)
        .onChange(of: points.map(\.label)) { _, _ in
            resetViewport()
            selectedLabel = nil
            hadVisibleHoverCard = false
            // 滚轮监听捕获的是安装时的视图副本 (含 points), 数据换代后重装
            if scrollMonitor != nil {
                tearDownScrollMonitor()
                setupScrollMonitor()
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks.map(\.label)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(SettingsDemoTokens.separator.opacity(0.6))
                if let label = value.as(String.self), let tick = tickByLabel[label] {
                    AxisValueLabel(
                        centered: true,
                        anchor: tick.anchor,
                        collisionResolution: .disabled
                    ) {
                        if tick.isPeak {
                            Text("🔥 \(label)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(peakColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(peakColor.opacity(0.16))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .strokeBorder(peakColor.opacity(0.42), lineWidth: 1)
                                )
                                .fixedSize()
                        } else {
                            Text(label)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text3)
                                .padding(.vertical, 1.5)
                                .fixedSize()
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(SettingsDemoTokens.separator.opacity(0.6))
                if let str = yAxisValue(from: value) {
                    AxisValueLabel(str)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text3)
                }
            }
        }
        .padding(.trailing, 4)
    }

    // MARK: - 绘区右上角均值微标与图内悬浮用量卡视图

    private func plotAveragePill(prefix: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(prefix)
                .font(.system(size: 11))
                .foregroundStyle(SettingsDemoTokens.text3)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text2)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(SettingsDemoTokens.surface.opacity(colorScheme == .dark ? 0.65 : 0.78))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator.opacity(0.75), lineWidth: 0.8)
        )
    }

    private func hoverUsageCard(_ content: TimelineHoverPresentation.HoverCardContent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // 头栏: 日期/时段 + 峰值标记 + (实计费用) + 总量
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(spacing: 4) {
                    Text(content.label)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.accent)
                        .fixedSize()

                    if content.isPeak {
                        Text("🔥 峰值")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(hex: "F97352"))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(
                                Color(hex: "F97352").opacity(0.18),
                                in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            )
                            .fixedSize()
                    }
                }

                Spacer(minLength: 4)

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let secondaryCost = content.secondaryCostText {
                        Text(secondaryCost)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text3)
                            .fixedSize()
                    }
                    Text(content.primaryValueText)
                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(content.isPrimaryCost ? SettingsDemoTokens.ok : SettingsDemoTokens.text)
                        .fixedSize()
                }
            }
            .padding(.bottom, 5)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(SettingsDemoTokens.separator.opacity(0.75))
                    .frame(height: 0.8)
            }

            if let emptyText = content.emptyText {
                Text(emptyText)
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsDemoTokens.text3)
                    .padding(.vertical, 2)
            } else if !content.costMetrics.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(content.costMetrics) { metric in
                        HStack(spacing: 6) {
                            Text(metric.label)
                                .font(.system(size: 11))
                                .foregroundStyle(SettingsDemoTokens.text2)
                            Spacer(minLength: 4)
                            Text(metric.valueText)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(metricColor(metric.tone))
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4.5) {
                    ForEach(content.breakdownRows) { row in
                        HStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color(hex: row.colorHex).opacity(row.isMuted ? 0.55 : 1.0))
                                    .frame(width: 6.5, height: 6.5)
                                Text(row.name)
                                    .font(.system(size: 11))
                                    .foregroundStyle(row.isMuted ? SettingsDemoTokens.text3 : SettingsDemoTokens.text2)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                            HStack(spacing: 5) {
                                Text(row.valueText)
                                    .font(.system(size: 11, weight: row.isMuted ? .regular : .medium, design: .monospaced))
                                    .foregroundStyle(row.isMuted ? SettingsDemoTokens.text2 : SettingsDemoTokens.text)
                                Text(row.shareText)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(SettingsDemoTokens.text3)
                                    .frame(width: 28, alignment: .trailing)
                            }
                            .fixedSize()
                        }
                    }
                }

                if let footer = content.footerMetric {
                    HStack(spacing: 6) {
                        Text(footer.label)
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsDemoTokens.text3)
                        Spacer(minLength: 4)
                        Text(footer.valueText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(metricColor(footer.tone))
                    }
                    .padding(.top, 5)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(SettingsDemoTokens.separator.opacity(0.75))
                            .frame(height: 0.8)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color(hex: "1A1C22").opacity(0.84)
                                : Color.white.opacity(0.90)
                        )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark
                        ? Color.white.opacity(0.13)
                        : Color.black.opacity(0.10),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.14),
            radius: 12,
            x: 0,
            y: 6
        )
    }

    private func metricColor(_ tone: TimelineHoverPresentation.MetricLine.Tone) -> Color {
        switch tone {
        case .normal: return SettingsDemoTokens.text
        case .positive: return SettingsDemoTokens.ok
        case .warm: return Color(hex: "F97352")
        }
    }

    private var emptyChartPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 26))
                .foregroundStyle(SettingsDemoTokens.text3)
            Text("当前时间跨度暂无活跃用量点")
                .font(.system(size: 12))
                .foregroundStyle(SettingsDemoTokens.text3)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.chartHeight)
        .background(
            SettingsDemoTokens.bg.opacity(0.35),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }

    // MARK: - 视口与缩放计算 (C163 视口切片 / C165 纯值视口与锚定 LOD)

    private var viewport: AnalyticsTimelineViewport {
        AnalyticsTimelineViewport(count: points.count, zoom: zoomLevel, start: startIndex)
    }

    private func apply(_ next: AnalyticsTimelineViewport) {
        zoomLevel = next.zoom
        startIndex = next.start
    }

    private func resetViewport() {
        apply(AnalyticsTimelineViewport(count: points.count))
    }

    private var isDragging: Bool { dragBase != nil }

    /// 每个数据点在图上的宽度, 拖拽与水平滑动据此换算平移点数; 未测得宽度前按 500pt 估算.
    private var pointWidth: CGFloat {
        (chartWidth > 0 ? chartWidth : 500) / CGFloat(max(1, viewport.visibleCount))
    }

    private var visiblePoints: [AnalyticsTimelinePoint] {
        Array(points[viewport.visibleRange])
    }

    /// 当前维度的全局峰值: 费用维度按费用, 其余按 token (C165).
    private var peakIndex: Int? {
        WorkbenchAnalytics.timelinePeakIndex(in: points, metric: mode == .cost ? .cost : .tokens)
    }

    // MARK: - 数据转换与元数据

    private var selectedPoint: AnalyticsTimelinePoint? {
        guard let label = selectedLabel else { return nil }
        return visiblePoints.first { $0.label == label }
    }

    private var xAxisTicks: [AnalyticsTimelineAxisTick] {
        WorkbenchAnalytics.timelineAxisTicks(for: points, visible: viewport.visibleRange, peakIndex: peakIndex)
    }

    /// 呈现层防碰撞与边缘锚定刻度:
    /// - 以共享对拍的 `WorkbenchAnalytics.timelineAxisTicks` 为候选集, 不改动双端纯逻辑契约;
    /// - 结合实测 `chartWidth`, 将左右边界会溢出的刻度自动切换 `.topLeading` / `.topTrailing` 锚点;
    /// - 严格优先保留峰值刻度与首末刻度, 按像素间距过滤相互重叠的邻近普通刻度.
    private var displayedXAxisTicks: [DisplayedAxisTick] {
        let rawTicks = xAxisTicks
        guard !rawTicks.isEmpty else { return [] }

        let visibleCount = max(1, visiblePoints.count)
        let indexByLabel = Dictionary(
            uniqueKeysWithValues: visiblePoints.enumerated().map { ($0.element.label, $0.offset) }
        )
        let yAxisReserve: CGFloat = mode == .cost ? 48 : 38
        let plotWidth = max(180, (chartWidth > 0 ? chartWidth : 406) - yAxisReserve)
        let minGap: CGFloat = 6

        struct Candidate {
            let index: Int
            let label: String
            let isPeak: Bool
            let anchor: UnitPoint
            let minX: CGFloat
            let maxX: CGFloat
        }

        let candidates: [Candidate] = rawTicks.compactMap { tick in
            guard let idx = indexByLabel[tick.label] else { return nil }
            let center = plotWidth * (CGFloat(idx) + 0.5) / CGFloat(visibleCount)
            let width = CGFloat(tick.label.count) * 6.4 + (tick.isPeak ? 28 : 4)
            let anchor: UnitPoint
            let minX: CGFloat
            let maxX: CGFloat
            if center - width / 2 < 0 {
                anchor = .topLeading
                minX = center
                maxX = center + width
            } else if center + width / 2 > plotWidth {
                anchor = .topTrailing
                minX = center - width
                maxX = center
            } else {
                anchor = .top
                minX = center - width / 2
                maxX = center + width / 2
            }
            return Candidate(
                index: idx,
                label: tick.label,
                isPeak: tick.isPeak,
                anchor: anchor,
                minX: minX,
                maxX: maxX
            )
        }

        guard candidates.count > 1 else {
            return candidates.map {
                DisplayedAxisTick(label: $0.label, isPeak: $0.isPeak, anchor: $0.anchor)
            }
        }

        func collides(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
            lhs.minX < rhs.maxX + minGap && rhs.minX < lhs.maxX + minGap
        }

        var kept: [Candidate] = []
        func tryKeep(_ candidate: Candidate) {
            if kept.contains(where: { $0.label == candidate.label }) { return }
            if kept.contains(where: { collides($0, candidate) }) { return }
            kept.append(candidate)
        }

        // 1. 峰值胶囊绝对优先
        if let peak = candidates.first(where: \.isPeak) {
            kept.append(peak)
        }
        // 2. 首末刻度次优先 (只要不撞峰值胶囊)
        if let first = candidates.first {
            tryKeep(first)
        }
        if let last = candidates.last {
            tryKeep(last)
        }
        // 3. 其余普通刻度按时间顺序无碰撞填入
        for candidate in candidates {
            tryKeep(candidate)
        }

        return kept
            .sorted { $0.index < $1.index }
            .map { DisplayedAxisTick(label: $0.label, isPeak: $0.isPeak, anchor: $0.anchor) }
    }

    private var resolvedSeriesColorHexes: [String: String] {
        TimelineHoverPresentation.resolveSeriesColorHexes(
            series: activeSeriesMeta,
            isModelMode: mode == .byModel,
            isLightAppearance: colorScheme == .light
        )
    }

    private var peakHighlightColor: Color {
        let seriesWithResolvedColors = activeSeriesMeta.map { meta in
            AnalyticsChartSeriesMeta(
                key: meta.key,
                name: meta.name,
                colorHex: resolvedSeriesColorHexes[meta.key] ?? meta.colorHex
            )
        }
        return Color(hex: WorkbenchAnalytics.peakDominantColorHex(
            point: peakIndex.map { points[$0] },
            series: seriesWithResolvedColors
        ))
    }

    private var yAxisTitle: String {
        mode == .cost ? "费用 ($)" : "Tokens"
    }

    private func yAxisValue(from axisValue: AxisValue) -> String? {
        if mode == .cost {
            guard let val = axisValue.as(Double.self) else { return nil }
            if val == 0 { return "$0" }
            if val >= 100 { return String(format: "$%.0f", val) }
            return String(format: "$%.2f", val)
        } else {
            guard let val = axisValue.as(Double.self) else { return nil }
            let intVal = Int(val.rounded())
            if intVal >= 1_000_000_000 {
                let billions = Double(intVal) / 1_000_000_000.0
                let isWhole = abs(billions - billions.rounded()) < 0.05
                return isWhole ? String(format: "%.0fB", billions) : String(format: "%.1fB", billions)
            } else if intVal >= 1_000_000 {
                let millions = Double(intVal) / 1_000_000.0
                let isWhole = abs(millions - millions.rounded()) < 0.05
                return isWhole ? String(format: "%.0fM", millions) : String(format: "%.1fM", millions)
            } else if intVal >= 1_000 {
                return String(format: "%.0fK", Double(intVal) / 1_000.0)
            } else {
                return "\(intVal)"
            }
        }
    }

    private var activeSeriesMeta: [AnalyticsChartSeriesMeta] {
        switch mode {
        case .byAgent:
            return availableAgents.map {
                AnalyticsChartSeriesMeta(key: $0.agentID, name: $0.name, colorHex: $0.colorHex)
            }
        case .byModel:
            return availableModels.prefix(5).map {
                AnalyticsChartSeriesMeta(key: "model_" + $0.canonicalKey, name: $0.displayName, colorHex: $0.colorHex)
            }
        case .byTokenType:
            return [
                AnalyticsChartSeriesMeta(key: "type_input", name: "输入 Prompt", colorHex: "4C9CFF"),
                AnalyticsChartSeriesMeta(key: "type_output", name: "输出 Output", colorHex: "A855F7"),
                AnalyticsChartSeriesMeta(key: "type_cache", name: "缓存命中 Read", colorHex: "10B981")
            ]
        case .cost:
            return [
                AnalyticsChartSeriesMeta(key: "cost", name: "折算总费用 ($)", colorHex: "10B981")
            ]
        }
    }

    private var chartPoints: [ChartDataPoint] {
        let colorsByKey = resolvedSeriesColorHexes
        var result: [ChartDataPoint] = []
        for p in visiblePoints {
            switch mode {
            case .byAgent:
                for agent in availableAgents {
                    let val = Double(p.seriesValues[agent.agentID] ?? 0)
                    let hex = colorsByKey[agent.agentID] ?? agent.colorHex
                    result.append(ChartDataPoint(
                        date: p.label,
                        seriesKey: agent.agentID,
                        seriesName: agent.name,
                        seriesColor: Color(hex: hex),
                        value: val
                    ))
                }
            case .byModel:
                for m in availableModels.prefix(5) {
                    let key = "model_" + m.canonicalKey
                    let val = Double(p.seriesValues[key] ?? 0)
                    let hex = colorsByKey[key] ?? m.colorHex
                    result.append(ChartDataPoint(
                        date: p.label,
                        seriesKey: key,
                        seriesName: m.displayName,
                        seriesColor: Color(hex: hex),
                        value: val
                    ))
                }
            case .byTokenType:
                let input = Double(p.seriesValues["type_input"] ?? 0)
                let output = Double(p.seriesValues["type_output"] ?? 0)
                let cache = Double(p.seriesValues["type_cache"] ?? 0)
                result.append(ChartDataPoint(date: p.label, seriesKey: "type_input", seriesName: "输入 Prompt", seriesColor: Color(hex: colorsByKey["type_input"] ?? "4C9CFF"), value: input))
                result.append(ChartDataPoint(date: p.label, seriesKey: "type_output", seriesName: "输出 Output", seriesColor: Color(hex: colorsByKey["type_output"] ?? "A855F7"), value: output))
                result.append(ChartDataPoint(date: p.label, seriesKey: "type_cache", seriesName: "缓存命中 Read", seriesColor: Color(hex: colorsByKey["type_cache"] ?? "10B981"), value: cache))
            case .cost:
                result.append(ChartDataPoint(
                    date: p.label,
                    seriesKey: "cost",
                    seriesName: "费用 ($)",
                    seriesColor: Color(hex: colorsByKey["cost"] ?? "10B981"),
                    value: p.costUsd
                ))
            }
        }
        return result
    }

    // MARK: - 定宽缩放条与视口指示器 (C163 / C290: 统一 24pt 高度, 放大态点击倍率即复位, 0pt 宽度抖动)

    private var zoomControls: some View {
        let canReset = viewport.isZoomedOrPanned
        return HStack(spacing: 2) {
            Button {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.12)) {
                    apply(viewport.zoomed(to: (zoomLevel * 10).rounded() / 10 - 0.5))
                }
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .foregroundStyle(zoomLevel > 1.0 ? SettingsDemoTokens.text : SettingsDemoTokens.text3)
                    .background(SettingsDemoTokens.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(zoomLevel <= 1.0)
            .help("缩小 (亦可 ⌘ + 滚轮向下 / 双指捏合)")

            Button {
                guard canReset else { return }
                withAnimation(motionSuppressed ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                    resetViewport()
                }
            } label: {
                Text(String(format: "%.1fx", zoomLevel))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(canReset ? SettingsDemoTokens.accent : SettingsDemoTokens.text2)
                    .frame(width: 34, height: 18)
                    .background(
                        canReset ? SettingsDemoTokens.accent.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canReset)
            .help(canReset ? "点击复位全景 (亦可双击图表区域)" : "当前缩放倍率")

            Button {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.12)) {
                    apply(viewport.zoomed(to: (zoomLevel * 10).rounded() / 10 + 0.5))
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .foregroundStyle(zoomLevel < 4.0 ? SettingsDemoTokens.text : SettingsDemoTokens.text3)
                    .background(SettingsDemoTokens.bg.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(zoomLevel >= 4.0)
            .help("放大 (亦可 ⌘ + 滚轮向上 / 双指张开)")
        }
        .padding(2)
        .frame(height: 24)
        .background(SettingsDemoTokens.segTrack)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .fixedSize()
    }

    private var minimapIndicator: some View {
        GeometryReader { geo in
            let total = CGFloat(viewport.count)
            let visible = CGFloat(viewport.visibleCount)
            let start = CGFloat(viewport.start)
            let thumbWidth = max(24, (visible / max(1, total)) * geo.size.width)
            let maxTravel = max(0, geo.size.width - thumbWidth)
            let thumbX = total > visible ? (start / max(1, total - visible)) * maxTravel : 0

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(SettingsDemoTokens.separator.opacity(0.35))
                    .frame(height: 2)

                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(SettingsDemoTokens.accent.opacity(0.8))
                    .frame(width: thumbWidth, height: 2)
                    .offset(x: thumbX)
            }
        }
        .frame(height: 2)
    }

    private func setupScrollMonitor() {
        guard scrollMonitor == nil else { return }
        // C165: 普通纵向滚动一律放行给设置页 ScrollView; ⌘ + 滚轮缩放, 放大后水平滑动平移.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [self] event in
            guard isHoveringChart else { return event }
            if event.modifierFlags.contains(.command) {
                let raw = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
                let notches = event.hasPreciseScrollingDeltas ? raw / 60 : raw
                if notches != 0 {
                    apply(viewport.zoomed(byWheelNotches: notches))
                }
                return nil
            }
            let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 10
            guard viewport.maxStart > 0, abs(dx) > abs(event.scrollingDeltaY) else { return event }
            scrollPanRemainder += dx
            let steps = Int((scrollPanRemainder / pointWidth).rounded(.towardZero))
            if steps != 0 {
                scrollPanRemainder -= CGFloat(steps) * pointWidth
                apply(viewport.panned(by: -steps))
            }
            return nil
        }
    }

    private func tearDownScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }
}
