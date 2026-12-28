import AppKit
import SwiftUI

// MARK: - 极细悬浮滚动条控制器与 AppKit 桥接 (设置工作台共享：零占位、零抖动、仅悬停显示)

/// 将滚动指标变化隔离到独立 Metrics 对象, 避免高频滚动触发父卡片重绘;
/// 同时持有弱引用 NSScrollView 以便拖拽极细滑块时直接驱动原生滚动位置.
@MainActor
final class SlimOverlayScrollController {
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

    /// 当前鼠标是否悬停在宿主卡片上（供滚轮路由闭包读取实时值，避免捕获过期 SwiftUI 值副本）。
    var isHostHovered: Bool = false

    /// 将纵向滚轮事件直接交给左栏原生 NSScrollView 处理（保留触控板惯性、相位与方向）。
    func forwardScrollWheel(_ event: NSEvent) {
        scrollView?.scrollWheel(with: event)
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
struct SlimOverlayScrollBridge: NSViewRepresentable {
    let controller: SlimOverlayScrollController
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

        weak var controller: SlimOverlayScrollController?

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
struct SlimOverlayScrollbar: View {
    var coordinateSpaceName: String = "SlimOverlayScrollbarTrack"
    private static let restingFill = Color.adaptive(
        light: Color.black.opacity(0.22),
        dark: Color.white.opacity(0.24)
    )
    private static let activeFill = Color.adaptive(
        light: Color.black.opacity(0.42),
        dark: Color.white.opacity(0.46)
    )

    @ObservedObject var metrics: SlimOverlayScrollController.Metrics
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
                            DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpaceName))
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
            .coordinateSpace(name: coordinateSpaceName)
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

