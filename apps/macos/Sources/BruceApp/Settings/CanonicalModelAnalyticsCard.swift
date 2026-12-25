import AppKit
import SwiftUI
import BruceAppCore

/// 全域模型用量排行与跨源归并卡片 (design/06 §4.4 · T55 L1 融合升级).
///
/// 承接从菜单栏 Token 用量卡移出的模型用量排行:
/// - 与左侧「时序趋势」卡片严格等高, 列表区内置垂直滚动浏览全部模型与多渠道下钻, 绝不撑破双栏结构;
/// - 支持「本月 / 近 3 月 / 近 6 月」独立周期与「合并 / 原始」视图切换;
/// - 压制 macOS 原生粗滚动条并改为悬停显隐的极细悬浮滚动条, 显隐零布局占位、卡片零抖动伸缩;
/// - 去除冗余次要徽章与说明文案, 让层级与排版自解释.
struct CanonicalModelAnalyticsCard: View {
    let canonicalModels: [CanonicalModelSummary]
    @Binding var rankingPeriod: WorkbenchModelRankingPeriod

    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var isMergedView = true
    @State private var expandedKeys: Set<String> = []
    @State private var isHoveringCard = false
    @State private var scrollController = SlimRankingScrollController()

    private var allRawSources: [ModelSourceContribution] {
        var list: [ModelSourceContribution] = []
        for model in canonicalModels {
            if model.sources.isEmpty {
                list.append(ModelSourceContribution(
                    rawModelName: model.canonicalKey == "unknown" ? "未标注模型" : model.canonicalKey,
                    agentID: "",
                    agentDisplayName: "通用",
                    tokens: model.totalTokens,
                    tokensText: model.totalTokensText,
                    costUsd: model.estimatedCostUsd,
                    costText: model.costText,
                    shareOfModelPercent: 100.0
                ))
            } else {
                list.append(contentsOf: model.sources)
            }
        }
        return list.sorted { $0.tokens > $1.tokens }
    }

    var body: some View {
        FluentCard {
            VStack(alignment: .leading, spacing: 10) {
                // 第一行: 标题 + 合并/原始切换 (去除冗余计数胶囊)
                HStack(alignment: .center, spacing: 8) {
                    Text("模型用量排行")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    FluentSegmentedPicker(
                        options: [
                            ("合并", true),
                            ("原始", false)
                        ],
                        selection: $isMergedView
                    )
                }
                .padding(.horizontal, 14)

                // 第二行: 本月 / 近 3 月 / 近 6 月独立周期切换
                FluentSegmentedPicker(
                    options: WorkbenchModelRankingPeriod.allCases.map { ($0.displayName, $0) },
                    selection: $rankingPeriod
                )
                .padding(.horizontal, 14)

                // 列表区内置滚动: 卡片整体与左侧「时序趋势」等高, 原生粗滚动条永久压制为 0pt 占位,
                // 右侧 14pt 留白槽内以悬浮极细滑块仅在悬停卡片且可滚动时淡入, 显隐零抖动伸缩.
                if canonicalModels.isEmpty {
                    Spacer(minLength: 0)
                    emptyModelsPlaceholder
                        .padding(.horizontal, 14)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            SlimRankingScrollBridge(
                                controller: scrollController,
                                contentVersion: scrollContentVersion
                            )
                            .frame(width: 0, height: 0)

                            if isMergedView {
                                VStack(spacing: 6) {
                                    ForEach(Array(canonicalModels.enumerated()), id: \.element.id) { idx, model in
                                        canonicalModelRow(model, rank: idx + 1)
                                    }
                                }
                            } else {
                                VStack(spacing: 6) {
                                    ForEach(Array(allRawSources.enumerated()), id: \.offset) { index, src in
                                        rawSourceRow(src, rank: index + 1)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .trailing) {
                        SlimOverlayScrollbar(
                            metrics: scrollController.metrics,
                            isHostHovered: isHoveringCard,
                            motionSuppressed: motionSuppressed,
                            onDragFraction: { fraction in
                                scrollController.scrollTo(fraction: fraction)
                            }
                        )
                    }
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onHover { hovering in
            isHoveringCard = hovering
        }
    }

    private var scrollContentVersion: Int {
        var hasher = Hasher()
        hasher.combine(rankingPeriod)
        hasher.combine(isMergedView)
        hasher.combine(canonicalModels.count)
        hasher.combine(allRawSources.count)
        hasher.combine(expandedKeys.count)
        for key in expandedKeys.sorted() {
            hasher.combine(key)
        }
        return hasher.finalize()
    }

    // MARK: - 排名徽章

    private func rankBadge(_ rank: Int) -> some View {
        let fg: Color
        let bg: Color
        switch rank {
        case 1:
            fg = SettingsDemoTokens.accent
            bg = SettingsDemoTokens.accent.opacity(0.18)
        case 2:
            fg = Color(hex: "A855F7")
            bg = Color(hex: "A855F7").opacity(0.16)
        case 3:
            fg = SettingsDemoTokens.ok
            bg = SettingsDemoTokens.ok.opacity(0.16)
        default:
            fg = SettingsDemoTokens.text2
            bg = SettingsDemoTokens.surfaceHover
        }
        return Text("\(rank)")
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(fg)
            .frame(width: 20, height: 20)
            .background(bg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    // MARK: - 归并后模型排行行

    private func canonicalModelRow(_ model: CanonicalModelSummary, rank: Int) -> some View {
        let isExpanded = expandedKeys.contains(model.canonicalKey)
        let hasMultipleSources = model.sources.count > 1

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                rankBadge(rank)

                // 厂商品牌徽章 (T47 配置页统一 18pt 规格)
                AgentBrandBadge(
                    asset: AgentBrandPalette.asset(forModelKey: model.canonicalKey),
                    seriesHex: model.colorHex,
                    size: AgentBrandBadge.configurationSize,
                    followsTheme: false,
                    fallbackMonogram: String(model.displayName.prefix(1)).uppercased(),
                    frameless: true
                )

                // 名称 + 极简多渠道展开指示 + 份额条
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(model.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help("\(model.displayName) · \(model.vendor)")

                        if hasMultipleSources {
                            HStack(spacing: 2) {
                                Text("\(model.sources.count)")
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 7.5, weight: .bold))
                            }
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.accent)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(
                                SettingsDemoTokens.accent.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            )
                            .fixedSize()
                            .help(isExpanded ? "收起 \(model.sources.count) 个来源渠道" : "展开 \(model.sources.count) 个来源渠道")
                        }
                    }

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(SettingsDemoTokens.surfaceHover)
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(Color(hex: model.colorHex))
                                .frame(
                                    width: max(
                                        2,
                                        proxy.size.width * CGFloat(min(1.0, max(0.0, model.sharePercent / 100.0)))
                                    )
                                )
                        }
                    }
                    .frame(height: 4.5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 右侧 Token / 占比 / 费用
                VStack(alignment: .trailing, spacing: 1.5) {
                    Text(model.totalTokensText)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(String(format: "%.1f%%", model.sharePercent))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text2)

                        if let costText = model.costText {
                            Text(costText)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.ok)
                        }
                    }
                    .lineLimit(1)
                }
                .fixedSize()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7.5)
            .background(
                SettingsDemoTokens.bg.opacity(0.45),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard hasMultipleSources else { return }
                if isExpanded {
                    expandedKeys.remove(model.canonicalKey)
                } else {
                    expandedKeys.insert(model.canonicalKey)
                }
            }

            // 展开后的各来源贡献下钻列表 (在固定高度 ScrollView 内平滑展开, 不拉伸外卡)
            if isExpanded && hasMultipleSources {
                VStack(spacing: 4) {
                    ForEach(model.sources) { src in
                        HStack(spacing: 6) {
                            Text("↳")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text3)

                            Text(src.rawModelName)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help("\(src.rawModelName) · \(src.agentDisplayName)")

                            Text(src.agentDisplayName)
                                .font(.system(size: 9.5))
                                .foregroundStyle(SettingsDemoTokens.text2)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(
                                    SettingsDemoTokens.surfaceHover,
                                    in: RoundedRectangle(cornerRadius: 3, style: .continuous)
                                )
                                .fixedSize()

                            Spacer(minLength: 4)

                            HStack(spacing: 4) {
                                Text(src.tokensText)
                                    .foregroundStyle(SettingsDemoTokens.text2)
                                if let cost = src.costText {
                                    Text(cost)
                                        .foregroundStyle(SettingsDemoTokens.ok)
                                }
                            }
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            SettingsDemoTokens.surface.opacity(0.72),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                    }
                }
                .padding(.leading, 8)
            }
        }
    }

    // MARK: - 原始渠道平铺行

    private func rawSourceRow(_ src: ModelSourceContribution, rank: Int) -> some View {
        HStack(spacing: 8) {
            rankBadge(rank)

            VStack(alignment: .leading, spacing: 1) {
                Text(src.rawModelName)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(src.rawModelName)
                Text(src.agentDisplayName)
                    .font(.system(size: 10))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 1) {
                Text(src.tokensText)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                if let cost = src.costText {
                    Text(cost)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.ok)
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            SettingsDemoTokens.bg.opacity(0.42),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }

    private var emptyModelsPlaceholder: some View {
        HStack {
            Spacer()
            Text("暂无模型消耗数据")
                .font(.system(size: 12))
                .foregroundStyle(SettingsDemoTokens.text3)
            Spacer()
        }
        .padding(.vertical, 24)
    }
}

// MARK: - 极细悬浮滚动条控制器与 AppKit 桥接 (零占位、零抖动、仅悬停显示)

/// 将滚动指标变化隔离到独立 Metrics 对象, 避免高频滚动触发父卡片重绘;
/// 同时持有弱引用 NSScrollView 以便拖拽极细滑块时直接驱动原生滚动位置.
@MainActor
private final class SlimRankingScrollController {
    @MainActor
    final class Metrics: ObservableObject {
        @Published var offsetY: CGFloat = 0
        @Published var viewportHeight: CGFloat = 0
        @Published var contentHeight: CGFloat = 0

        var maxOffset: CGFloat { max(0, contentHeight - viewportHeight) }
        var isScrollable: Bool { contentHeight > viewportHeight + 1.0 }
    }

    let metrics = Metrics()
    private weak var scrollView: NSScrollView?

    func attach(scrollView: NSScrollView) {
        self.scrollView = scrollView
    }

    func detach(scrollView: NSScrollView?) {
        guard let scrollView, self.scrollView === scrollView else { return }
        self.scrollView = nil
    }

    func updateMetrics(offsetY: CGFloat, viewportHeight: CGFloat, contentHeight: CGFloat) {
        let clampedOffset = max(0, min(max(0, contentHeight - viewportHeight), offsetY))
        if abs(metrics.offsetY - clampedOffset) > 0.5 {
            metrics.offsetY = clampedOffset
        }
        if abs(metrics.viewportHeight - viewportHeight) > 0.5 {
            metrics.viewportHeight = viewportHeight
        }
        if abs(metrics.contentHeight - contentHeight) > 0.5 {
            metrics.contentHeight = contentHeight
        }
    }

    func scrollTo(fraction: CGFloat) {
        guard let scrollView,
              let documentView = scrollView.documentView
        else { return }
        let clipView = scrollView.contentView
        let viewportHeight = clipView.bounds.height
        let contentHeight = documentView.frame.height
        let maxOffset = max(0, contentHeight - viewportHeight)
        guard maxOffset > 0 else { return }

        let clamped = min(1.0, max(0.0, fraction))
        let targetTopOffset = maxOffset * clamped
        let originY: CGFloat = clipView.isFlipped
            ? (documentView.frame.origin.y + targetTopOffset)
            : (documentView.frame.origin.y + (maxOffset - targetTopOffset))

        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: originY))
        scrollView.reflectScrolledClipView(clipView)
    }
}

/// 挂载在 ScrollView 内容内的零尺寸桥接视图:
/// 1. 永久压制 macOS 26/外接鼠标环境下的原生粗 legacy 滚动条 (先切 overlay 再禁用, 0pt 占位);
/// 2. 通过 AppKit KVO 与 bounds/frame 通知事件驱动上报滚动进度, 零 Timer 轮询.
private struct SlimRankingScrollBridge: NSViewRepresentable {
    let controller: SlimRankingScrollController
    let contentVersion: Int

    func makeNSView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.controller = controller
        return view
    }

    func updateNSView(_ nsView: BridgeView, context: Context) {
        nsView.controller = controller
        nsView.enforceAndScheduleMetrics()
    }

    final class BridgeView: NSView {
        private final class NotificationToken: @unchecked Sendable {
            let value: NSObjectProtocol

            init(_ value: NSObjectProtocol) {
                self.value = value
            }
        }

        weak var controller: SlimRankingScrollController?

        private weak var observedScrollView: NSScrollView?
        private weak var observedDocumentView: NSView?
        private var observations: [NSKeyValueObservation] = []
        private var scrollNotificationTokens: [NotificationToken] = []
        private var documentNotificationTokens: [NotificationToken] = []
        private var pendingMetricsPublish = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncObservation()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            syncObservation()
        }

        override func layout() {
            super.layout()
            syncObservation()
        }

        deinit {
            observations.removeAll()
            for token in scrollNotificationTokens {
                NotificationCenter.default.removeObserver(token.value)
            }
            for token in documentNotificationTokens {
                NotificationCenter.default.removeObserver(token.value)
            }
        }

        func enforceAndScheduleMetrics() {
            syncObservation()
            scheduleMetricsPublish()
        }

        private func syncObservation() {
            guard window != nil, let scrollView = findEnclosingScrollView() else {
                detachObservation()
                return
            }
            if scrollView !== observedScrollView {
                detachObservation()
                observedScrollView = scrollView
                controller?.attach(scrollView: scrollView)

                let clipView = scrollView.contentView
                clipView.postsBoundsChangedNotifications = true
                clipView.postsFrameChangedNotifications = true

                observations = [
                    scrollView.observe(\.hasVerticalScroller, options: [.new]) { [weak self] _, _ in
                        self?.scheduleEnforce()
                    },
                    scrollView.observe(\.hasHorizontalScroller, options: [.new]) { [weak self] _, _ in
                        self?.scheduleEnforce()
                    },
                    scrollView.observe(\.scrollerStyle, options: [.new]) { [weak self] _, _ in
                        self?.scheduleEnforce()
                    },
                    scrollView.observe(\.documentView, options: [.new]) { [weak self] _, _ in
                        self?.scheduleRebindDocument()
                    },
                ]

                let center = NotificationCenter.default
                scrollNotificationTokens = [
                    NotificationToken(
                        center.addObserver(
                            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                            object: nil,
                            queue: .main
                        ) { [weak self] _ in
                            self?.scheduleEnforce()
                        }
                    ),
                    NotificationToken(
                        center.addObserver(
                            forName: NSView.boundsDidChangeNotification,
                            object: clipView,
                            queue: .main
                        ) { [weak self] _ in
                            self?.scheduleMetricsPublishFromNotification()
                        }
                    ),
                    NotificationToken(
                        center.addObserver(
                            forName: NSView.frameDidChangeNotification,
                            object: clipView,
                            queue: .main
                        ) { [weak self] _ in
                            self?.scheduleMetricsPublishFromNotification()
                        }
                    ),
                ]
                rebindDocumentObserver(on: scrollView)
            } else if scrollView.documentView !== observedDocumentView {
                rebindDocumentObserver(on: scrollView)
            }

            enforce()
            scheduleMetricsPublish()
        }

        private func rebindDocumentObserver(on scrollView: NSScrollView) {
            for token in documentNotificationTokens {
                NotificationCenter.default.removeObserver(token.value)
            }
            documentNotificationTokens.removeAll()
            observedDocumentView = scrollView.documentView

            guard let documentView = scrollView.documentView else { return }
            documentView.postsFrameChangedNotifications = true
            documentView.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            documentNotificationTokens = [
                NotificationToken(
                    center.addObserver(
                        forName: NSView.frameDidChangeNotification,
                        object: documentView,
                        queue: .main
                    ) { [weak self] _ in
                        self?.scheduleMetricsPublishFromNotification()
                    }
                ),
                NotificationToken(
                    center.addObserver(
                        forName: NSView.boundsDidChangeNotification,
                        object: documentView,
                        queue: .main
                    ) { [weak self] _ in
                        self?.scheduleMetricsPublishFromNotification()
                    }
                ),
            ]
        }

        private func detachObservation() {
            controller?.detach(scrollView: observedScrollView)
            observations.removeAll()
            for token in scrollNotificationTokens {
                NotificationCenter.default.removeObserver(token.value)
            }
            scrollNotificationTokens.removeAll()
            for token in documentNotificationTokens {
                NotificationCenter.default.removeObserver(token.value)
            }
            documentNotificationTokens.removeAll()
            observedScrollView = nil
            observedDocumentView = nil
        }

        private func findEnclosingScrollView() -> NSScrollView? {
            var current = superview
            while let view = current {
                if let scrollView = view as? NSScrollView {
                    return scrollView
                }
                current = view.superview
            }
            return nil
        }

        private func enforce() {
            guard window != nil, let scrollView = observedScrollView else { return }
            // 先切换 overlay 消除 legacy 约 17pt 布局占位, 再永久关闭原生 scroller.
            if scrollView.scrollerStyle != .overlay {
                scrollView.scrollerStyle = .overlay
            }
            if scrollView.hasVerticalScroller {
                scrollView.hasVerticalScroller = false
            }
            if scrollView.hasHorizontalScroller {
                scrollView.hasHorizontalScroller = false
            }
        }

        private func scheduleMetricsPublish() {
            guard !pendingMetricsPublish else { return }
            pendingMetricsPublish = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pendingMetricsPublish = false
                self.publishMetricsNow()
            }
        }

        private func publishMetricsNow() {
            guard window != nil,
                  let scrollView = observedScrollView,
                  let documentView = scrollView.documentView
            else { return }
            let clipView = scrollView.contentView
            let viewportHeight = clipView.bounds.height
            let contentHeight = documentView.frame.height
            let maxOffset = max(0, contentHeight - viewportHeight)
            let rawY = clipView.bounds.origin.y - documentView.frame.origin.y
            let topOffset = clipView.isFlipped ? rawY : (maxOffset - rawY)
            controller?.updateMetrics(
                offsetY: topOffset,
                viewportHeight: viewportHeight,
                contentHeight: contentHeight
            )
        }

        private nonisolated func scheduleEnforce() {
            if Thread.isMainThread {
                MainActor.assumeIsolated { self.enforce() }
            } else {
                DispatchQueue.main.async { [weak self] in self?.enforce() }
            }
        }

        private nonisolated func scheduleRebindDocument() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let scrollView = self.observedScrollView else { return }
                self.rebindDocumentObserver(on: scrollView)
                self.publishMetricsNow()
            }
        }

        private nonisolated func scheduleMetricsPublishFromNotification() {
            if Thread.isMainThread {
                MainActor.assumeIsolated { self.scheduleMetricsPublish() }
            } else {
                DispatchQueue.main.async { [weak self] in self?.scheduleMetricsPublish() }
            }
        }
    }
}

/// 极细悬浮滚动条: 浮动于卡片右侧 14pt 留白槽内 (距右边 4pt, 宽 3.5pt),
/// 仅在悬停模型用量排行卡片 (或拖拽滑块期间) 且内容溢出时淡入, 显隐零布局抖动.
private struct SlimOverlayScrollbar: View {
    private static let trackSpaceName = "SlimRankingScrollbarTrack"
    private static let restingFill = Color.adaptive(
        light: Color.black.opacity(0.22),
        dark: Color.white.opacity(0.24)
    )
    private static let activeFill = Color.adaptive(
        light: Color.black.opacity(0.42),
        dark: Color.white.opacity(0.46)
    )

    @ObservedObject var metrics: SlimRankingScrollController.Metrics
    let isHostHovered: Bool
    let motionSuppressed: Bool
    let onDragFraction: (CGFloat) -> Void

    @State private var isHoveringThumb = false
    @State private var isDragging = false
    @State private var dragStartProgress: CGFloat? = nil

    private var shouldShow: Bool {
        metrics.isScrollable && (isHostHovered || isDragging)
    }

    var body: some View {
        GeometryReader { geo in
            let verticalInset: CGFloat = 2
            let trackHeight = max(0, geo.size.height - verticalInset * 2)
            let visibleRatio = metrics.contentHeight > 0
                ? min(1.0, max(0.0, metrics.viewportHeight / metrics.contentHeight))
                : 1.0
            let thumbHeight = min(trackHeight, max(24, trackHeight * visibleRatio))
            let scrollableTrack = max(0, trackHeight - thumbHeight)
            let progress = metrics.maxOffset > 0
                ? min(1.0, max(0.0, metrics.offsetY / metrics.maxOffset))
                : 0.0
            let thumbTop = verticalInset + scrollableTrack * progress

            ZStack(alignment: .topTrailing) {
                Color.clear

                if trackHeight > 0 && metrics.isScrollable {
                    // 12pt 隐形命中槽严格落在卡片右侧 14pt 留白内, 绝不遮挡行内数值与点击区
                    Color.clear
                        .frame(width: 12, height: thumbHeight)
                        .overlay(alignment: .trailing) {
                            Capsule(style: .continuous)
                                .fill(isHoveringThumb || isDragging ? Self.activeFill : Self.restingFill)
                                .frame(width: 3.5, height: thumbHeight)
                                .padding(.trailing, 4)
                        }
                        .contentShape(Rectangle())
                        .offset(y: thumbTop)
                        .onHover { hovering in
                            isHoveringThumb = hovering
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackSpaceName))
                                .onChanged { value in
                                    if dragStartProgress == nil {
                                        dragStartProgress = progress
                                        isDragging = true
                                    }
                                    if scrollableTrack > 0, let start = dragStartProgress {
                                        let target = min(1.0, max(0.0, start + value.translation.height / scrollableTrack))
                                        onDragFraction(target)
                                    }
                                }
                                .onEnded { _ in
                                    dragStartProgress = nil
                                    isDragging = false
                                }
                        )
                }
            }
            .coordinateSpace(name: Self.trackSpaceName)
        }
        .frame(width: 12)
        .opacity(shouldShow ? 1 : 0)
        .allowsHitTesting(shouldShow)
        .animation(
            motionSuppressed ? nil : .easeOut(duration: shouldShow ? 0.16 : 0.22),
            value: shouldShow
        )
        .accessibilityHidden(true)
    }
}
