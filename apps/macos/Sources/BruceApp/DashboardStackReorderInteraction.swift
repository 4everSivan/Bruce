import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 纵向级联顶层卡片几何注册中心与视口门控

/// 纵向级联顶层卡片长按浮出排序的视图测量注册中心 (design/03 规则 34 · C295).
///
/// 与 `SubscriptionReorderGeometryRegistry` 同构:
/// - 仅上报未经拖拽 `.offset` / `.scaleEffect` 变换的顶卡尺寸、标题行高度与卡栈列表矩形，
///   确保 120Hz 阶梯避让与落位尾帧连拖时基准矩形始终精准；
/// - 基于 `anchorView.visibleRect` 做 ScrollView 视口裁切门控，滚出可视区的卡片绝不误命中；
/// - 登记收起态卡内关键操作控件矩形 (如告警行「去设置 / 重试」)，点击控件时原样放行。
@MainActor
final class DashboardStackReorderGeometryRegistry: ObservableObject {
    let coordinateSpaceName = "DashboardStackReorder-\(UUID().uuidString)"

    private weak var anchorView: NSView?
    var hasAttachedAnchor: Bool { anchorView != nil }

    private var cardSizes: [DashboardCardID: CGSize] = [:]
    private var cardFrames: [DashboardCardID: CGRect] = [:]
    private var headerHeights: [DashboardCardID: CGFloat] = [:]
    private var stackListRect: CGRect = .zero
    private var controlRects: [UUID: CGRect] = [:]

    /// 卡片顶部内边距与标题行下方轻度触控余量，保证标题行整条区域手感自然.
    private static let cardTopPadding: CGFloat = 11
    private static let defaultHeaderHeight: CGFloat = 20
    private static let headerLowerSlack: CGFloat = 4

    // MARK: 锚点与坐标系换算

    func attachAnchor(_ view: NSView) {
        anchorView = view
    }

    func detachAnchor(_ view: NSView) {
        if anchorView === view {
            anchorView = nil
        }
    }

    var anchorWindow: NSWindow? {
        anchorView?.window
    }

    /// 校验点是否位于 ScrollView 当前可视裁切区域内，杜绝点到顶栏/底栏遮挡下的卡片.
    func isPointVisibleInViewport(_ point: CGPoint) -> Bool {
        guard let view = anchorView else { return false }
        let visible = view.visibleRect
        guard visible.width > 0, visible.height > 0 else { return false }
        return visible.contains(point)
    }

    /// 把卡栈局部坐标系 (顶左原点) 的矩形换算为屏幕坐标系 (NSPanel 使用底左原点).
    func containerToScreenRect(_ rect: CGRect) -> CGRect {
        guard let view = anchorView, let window = view.window else { return .zero }
        let windowRect = view.convert(rect, to: nil)
        return window.convertToScreen(windowRect)
    }

    /// 把屏幕坐标 (`NSEvent.mouseLocation`) 换算为卡栈局部坐标系.
    func containerPoint(fromScreen point: CGPoint) -> CGPoint {
        guard let view = anchorView, let window = view.window else { return .zero }
        let windowPoint = window.convertPoint(fromScreen: point)
        return view.convert(windowPoint, from: nil)
    }

    /// 把窗口坐标系事件点换算为卡栈局部坐标系.
    func containerPoint(fromWindowPoint point: CGPoint) -> CGPoint {
        guard let view = anchorView else { return point }
        return view.convert(point, from: nil)
    }

    // MARK: 视图测量

    func updateCardSize(_ size: CGSize, for cardID: DashboardCardID) {
        cardSizes[cardID] = size
    }

    func updateCardFrame(_ frame: CGRect, for cardID: DashboardCardID) {
        guard frame.width > 0, frame.height > 0 else { return }
        cardFrames[cardID] = frame
        cardSizes[cardID] = frame.size
    }

    func updateHeaderHeight(_ height: CGFloat, for cardID: DashboardCardID) {
        guard height > 0 else { return }
        headerHeights[cardID] = height
    }

    func updateStackListRect(_ rect: CGRect) {
        stackListRect = rect
    }

    /// 计算当前可见顶层卡片的冻结基准矩形与卡栈容器矩形.
    /// 优先走纯布局计算；在折叠/展开 0.30s 过渡帧中若子项与容器测量存在瞬时 >0.5pt 相位差，
    /// 自动回退至各卡未经位移变换的实测 `cardFrames`，确保点击命中零失效 (C295).
    func itemRects(
        cardIDs: [DashboardCardID]
    ) -> (rects: [CGRect], listRect: CGRect)? {
        var rawSizes: [String: CGSize] = [:]
        rawSizes.reserveCapacity(cardIDs.count)
        for cardID in cardIDs {
            if let size = cardSizes[cardID] {
                rawSizes[cardID.rawValue] = size
            }
        }
        if let rects = SubscriptionReorderLayout.itemRects(
            itemIDs: cardIDs.map(\.rawValue),
            sizes: rawSizes,
            listRect: stackListRect,
            axis: .vertical
        ) {
            return (rects, stackListRect)
        }
        let measured = cardIDs.compactMap { cardFrames[$0] }
        guard measured.count == cardIDs.count,
              measured.allSatisfy({ $0.width > 0 && $0.height > 0 })
        else {
            return nil
        }
        let fallbackListRect = stackListRect.width > 0 && stackListRect.height > 0
            ? stackListRect
            : measured.dropFirst().reduce(measured[0]) { $0.union($1) }
        return (measured, fallbackListRect)
    }

    /// 由未经位移变换的卡片基准矩形与标题行自然高度推导标题行命中带.
    func headerBandRect(for cardID: DashboardCardID, in cardRect: CGRect) -> CGRect {
        let headerH = headerHeights[cardID] ?? Self.defaultHeaderHeight
        let bandHeight = min(
            cardRect.height,
            Self.cardTopPadding + headerH + Self.headerLowerSlack
        )
        return CGRect(
            x: cardRect.minX,
            y: cardRect.minY,
            width: cardRect.width,
            height: bandHeight
        )
    }

    // MARK: 交互控件排除区

    func updateControlRect(_ rect: CGRect, token: UUID, expansion: CGFloat = 2) {
        guard rect.width > 0, rect.height > 0 else {
            controlRects.removeValue(forKey: token)
            return
        }
        controlRects[token] = expansion > 0 ? rect.insetBy(dx: -expansion, dy: -expansion) : rect
    }

    func removeControlRect(token: UUID) {
        controlRects.removeValue(forKey: token)
    }

    func containsControl(at point: CGPoint) -> Bool {
        controlRects.values.contains { $0.contains(point) }
    }
}

// MARK: - 标题行测量与控件排除环境

private struct DashboardStackReorderRegistryKey: EnvironmentKey {
    static let defaultValue: DashboardStackReorderGeometryRegistry? = nil
}

extension EnvironmentValues {
    /// 由纵向级联卡栈根视图注入; Tab 模式/浮出副本为 nil 时相关修饰器自动降级为 no-op.
    var dashboardStackReorderRegistry: DashboardStackReorderGeometryRegistry? {
        get { self[DashboardStackReorderRegistryKey.self] }
        set { self[DashboardStackReorderRegistryKey.self] = newValue }
    }
}

private struct DashboardStackReorderHeaderModifier: ViewModifier {
    let cardID: DashboardCardID?
    @Environment(\.dashboardStackReorderRegistry) private var registry

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
            guard let cardID else { return }
            registry?.updateHeaderHeight(height, for: cardID)
        }
    }
}

private struct DashboardStackReorderExcludeControlModifier: ViewModifier {
    let isActive: Bool
    let expansion: CGFloat
    @Environment(\.dashboardStackReorderRegistry) private var registry
    @State private var token = UUID()

    func body(content: Content) -> some View {
        let spaceName = registry?.coordinateSpaceName ?? "DashboardStackReorder"
        content
            .onGeometryChange(for: CGRect.self, of: { proxy in
                isActive ? proxy.frame(in: .named(spaceName)) : .zero
            }) { rect in
                if isActive {
                    registry?.updateControlRect(rect, token: token, expansion: expansion)
                } else {
                    registry?.removeControlRect(token: token)
                }
            }
            .onChange(of: isActive) { _, active in
                if !active {
                    registry?.removeControlRect(token: token)
                }
            }
            .onDisappear {
                registry?.removeControlRect(token: token)
            }
    }
}

extension View {
    /// 上报顶层卡片标题行自然高度，供纵向级联长按排序界定标题行拖拽与短点收放区域 (C295).
    func dashboardStackReorderHeader(cardID: DashboardCardID?) -> some View {
        modifier(DashboardStackReorderHeaderModifier(cardID: cardID))
    }

    /// 标记卡片内的独立操作控件或内层托管区，点击时交还控件不触发外层拖拽 (`expansion` 默认外扩 2pt，托管区传 0 避免边界缝隙).
    func dashboardStackReorderExcludeControl(isActive: Bool = true, expansion: CGFloat = 2) -> some View {
        modifier(DashboardStackReorderExcludeControlModifier(isActive: isActive, expansion: expansion))
    }
}

// MARK: - 纵向级联顶卡事件监视宿主 (NSViewRepresentable)

/// 纵向级联顶层卡片长按浮出排序的 AppKit 事件接入层 (design/03 规则 34 · C295).
///
/// 复用 `SubscriptionReorderEngine` 的 120Hz 弹簧物理与瞬态子 `NSPanel`:
/// - 仅监听 `mouseMoved` / `leftMouseDown` / `leftMouseUp`，绝不拦截滚轮滚动；
/// - 标题行短点 (`< 300ms` 且位移 `≤ 8pt`) 切换卡片展开/收起，长按 `300ms` 浮出重排顶卡；
/// - 收起态整张卡片任意非控件区长按 `300ms` 浮出重排顶卡；展开态正文区域完全放行给卡内交互；
/// - 仅在面板可见且可见顶卡 `> 1` 时挂载监听，隐藏或离窗立即卸载零残留。
@MainActor
struct DashboardStackReorderHostConfiguration {
    var panelVisible: Bool
    var visibleCardIDs: [DashboardCardID]
    var collapsedCards: Set<DashboardCardID>
    var existingOrder: [DashboardCardID]
    var theme: ResolvedTheme
    var colorScheme: ColorScheme?
    var hostWindow: NSWindow?
    var onReorder: ([DashboardCardID]) -> Void
    var onHeaderQuickClick: (DashboardCardID) -> Void
    var floatingContent: (DashboardCardID) -> AnyView
}

struct DashboardStackReorderInteractionHost: NSViewRepresentable {
    let registry: DashboardStackReorderGeometryRegistry
    let engine: SubscriptionReorderEngine
    let configuration: DashboardStackReorderHostConfiguration

    func makeCoordinator() -> Coordinator {
        Coordinator(registry: registry, engine: engine)
    }

    func makeNSView(context: Context) -> DashboardStackReorderAnchorView {
        let view = DashboardStackReorderAnchorView()
        view.registry = registry
        view.onWindowChange = { [weak coordinator = context.coordinator] in
            coordinator?.updateMonitoring()
        }
        view.onMouseMoved = { [weak coordinator = context.coordinator] location in
            coordinator?.handlePointerMoved(atWindowPoint: location)
        }
        view.onMouseExited = { [weak coordinator = context.coordinator] in
            coordinator?.handleMouseExited()
        }
        return view
    }

    func updateNSView(_ nsView: DashboardStackReorderAnchorView, context: Context) {
        nsView.registry = registry
        registry.attachAnchor(nsView)
        context.coordinator.registry = registry
        context.coordinator.engine = engine
        context.coordinator.configuration = configuration
        context.coordinator.updateMonitoring()
    }

    static func dismantleNSView(_ nsView: DashboardStackReorderAnchorView, coordinator: Coordinator) {
        coordinator.stop()
        nsView.registry?.detachAnchor(nsView)
        nsView.registry = nil
        nsView.onWindowChange = nil
        nsView.onMouseMoved = nil
        nsView.onMouseExited = nil
    }

    @MainActor
    final class Coordinator {
        var registry: DashboardStackReorderGeometryRegistry
        var engine: SubscriptionReorderEngine
        var configuration: DashboardStackReorderHostConfiguration

        private var monitor: Any?
        private weak var mouseMovedWindow: NSWindow?
        private var previousAcceptsMouseMovedEvents: Bool?

        private struct EventSnapshot: Sendable {
            let type: NSEvent.EventType
            let windowNumber: Int
            let locationInWindow: CGPoint
            let timestamp: TimeInterval
        }

        private struct CardClickCandidate {
            let cardID: DashboardCardID
            let startPoint: CGPoint
            let startTime: TimeInterval
            let armingSessionID: UInt64?
            var didExceedMovement: Bool = false
        }

        private var clickCandidate: CardClickCandidate?

        init(registry: DashboardStackReorderGeometryRegistry, engine: SubscriptionReorderEngine) {
            self.registry = registry
            self.engine = engine
            self.configuration = DashboardStackReorderHostConfiguration(
                panelVisible: false,
                visibleCardIDs: [],
                collapsedCards: [],
                existingOrder: [],
                theme: .nothing,
                colorScheme: nil,
                hostWindow: nil,
                onReorder: { _ in },
                onHeaderQuickClick: { _ in },
                floatingContent: { _ in AnyView(EmptyView()) }
            )
        }

        func updateMonitoring() {
            let windowAvailable = (configuration.hostWindow ?? registry.anchorWindow) != nil
            // C295: 只要存在至少 1 张可见顶卡即启用监听以支持整卡短点展开/收起；
            // 外层长按拖拽仍严格受 SubscriptionReorderPolicy.canReorder(sectionCount:) 门控。
            let shouldMonitor = configuration.panelVisible
                && !configuration.visibleCardIDs.isEmpty
                && registry.hasAttachedAnchor
                && windowAvailable
            if shouldMonitor {
                startMonitorIfNeeded()
            } else {
                stopMonitor()
            }
            if !configuration.panelVisible {
                clickCandidate = nil
            }
        }

        private func startMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { [weak self] event in
                guard let self else { return event }
                let snapshot = EventSnapshot(
                    type: event.type,
                    windowNumber: event.windowNumber,
                    locationInWindow: event.locationInWindow,
                    timestamp: event.timestamp
                )
                let swallow = MainActor.assumeIsolated { self.handle(snapshot) }
                return swallow ? nil : event
            }
            if previousAcceptsMouseMovedEvents == nil,
               let window = configuration.hostWindow ?? registry.anchorWindow {
                previousAcceptsMouseMovedEvents = window.acceptsMouseMovedEvents
                mouseMovedWindow = window
                window.acceptsMouseMovedEvents = true
            }
        }

        private func stopMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            if let previous = previousAcceptsMouseMovedEvents, let window = mouseMovedWindow {
                window.acceptsMouseMovedEvents = previous
            }
            previousAcceptsMouseMovedEvents = nil
            mouseMovedWindow = nil
            clickCandidate = nil
            if engine.phase == .idle, engine.hoveredItemID != nil {
                engine.updateHover(itemID: nil, sectionCount: 0)
            }
        }

        func stop() {
            stopMonitor()
        }

        func handlePointerMoved(atWindowPoint point: CGPoint) {
            guard configuration.panelVisible else { return }
            if engine.phase == .idle, NSEvent.pressedMouseButtons != 0 { return }
            let containerPoint = registry.containerPoint(fromWindowPoint: point)
            if engine.phase == .idle {
                engine.updateHover(
                    itemID: hoveredCardID(at: containerPoint)?.rawValue,
                    sectionCount: configuration.visibleCardIDs.count
                )
            } else {
                engine.refreshActiveCursor()
            }
        }

        func handleMouseExited() {
            guard engine.phase == .idle else { return }
            engine.updateHover(itemID: nil, sectionCount: configuration.visibleCardIDs.count)
        }

        private func handle(_ snapshot: EventSnapshot) -> Bool {
            guard configuration.panelVisible else { return false }
            guard let window = configuration.hostWindow ?? registry.anchorWindow else { return false }
            guard snapshot.windowNumber == window.windowNumber else {
                if snapshot.type == .mouseMoved, engine.phase == .idle {
                    engine.updateHover(itemID: nil, sectionCount: configuration.visibleCardIDs.count)
                }
                return false
            }
            let point = registry.containerPoint(fromWindowPoint: snapshot.locationInWindow)
            switch snapshot.type {
            case .mouseMoved:
                if engine.phase == .idle {
                    guard NSEvent.pressedMouseButtons == 0 else { return false }
                    engine.updateHover(
                        itemID: hoveredCardID(at: point)?.rawValue,
                        sectionCount: configuration.visibleCardIDs.count
                    )
                } else {
                    engine.refreshActiveCursor()
                }
                return false
            case .leftMouseDown:
                return handleMouseDown(timestamp: snapshot.timestamp, at: point)
            case .leftMouseDragged:
                handleMouseDragged(at: point)
                return false
            case .leftMouseUp:
                return handleMouseUp(timestamp: snapshot.timestamp, at: point)
            default:
                return false
            }
        }

        private struct CardHit {
            let cardID: DashboardCardID
            let sourceIndex: Int
            let inHeader: Bool
            let isCollapsed: Bool
            let action: SubscriptionReorderPolicy.DashboardStackPointerAction
            let rects: [CGRect]
            let listRect: CGRect
        }

        private func hitCard(at point: CGPoint) -> CardHit? {
            let visibleIDs = configuration.visibleCardIDs
            guard !visibleIDs.isEmpty,
                  registry.isPointVisibleInViewport(point),
                  let snapshot = registry.itemRects(cardIDs: visibleIDs),
                  let sourceIndex = snapshot.rects.firstIndex(where: { $0.contains(point) })
            else {
                return nil
            }
            let cardID = visibleIDs[sourceIndex]
            let cardRect = snapshot.rects[sourceIndex]
            let inHeader = registry.headerBandRect(for: cardID, in: cardRect).contains(point)
            let isCollapsed = configuration.collapsedCards.contains(cardID)
            let canReorderOuter = SubscriptionReorderPolicy.canReorder(sectionCount: visibleIDs.count)
            let isExcluded = registry.containsControl(at: point)
            let action = SubscriptionReorderPolicy.stackPointerAction(
                inHeader: inHeader,
                isCollapsed: isCollapsed,
                canReorderOuter: canReorderOuter,
                isExcludedControl: isExcluded
            )
            return CardHit(
                cardID: cardID,
                sourceIndex: sourceIndex,
                inHeader: inHeader,
                isCollapsed: isCollapsed,
                action: action,
                rects: snapshot.rects,
                listRect: snapshot.listRect
            )
        }

        private func hoveredCardID(at point: CGPoint) -> DashboardCardID? {
            guard let hit = hitCard(at: point),
                  hit.action == .armOuterDragAndQuickToggle else {
                return nil
            }
            return hit.cardID
        }

        private func handleMouseDown(timestamp: TimeInterval, at point: CGPoint) -> Bool {
            clickCandidate = nil
            guard engine.phase == .idle || engine.phase == .settling else { return false }
            guard let hit = hitCard(at: point) else { return false }

            switch hit.action {
            case .passThrough:
                return false

            case .observeQuickToggleOnly:
                guard engine.phase == .idle else { return false }
                clickCandidate = CardClickCandidate(
                    cardID: hit.cardID,
                    startPoint: point,
                    startTime: timestamp,
                    armingSessionID: nil
                )
                return false

            case .armOuterDragAndQuickToggle:
                let frozenCardIDs = configuration.visibleCardIDs
                let frozenRawIDs = frozenCardIDs.map(\.rawValue)
                let frozenRects = hit.rects
                let frozenListRect = hit.listRect
                let hostWindow = configuration.hostWindow ?? registry.anchorWindow
                let theme = configuration.theme
                let colorScheme = configuration.colorScheme
                let floatingBuilder = configuration.floatingContent
                let registry = self.registry

                let started = engine.beginArming(
                    itemID: hit.cardID.rawValue,
                    axis: .vertical,
                    itemIDs: frozenRawIDs,
                    staticRects: frozenRects,
                    listRect: frozenListRect,
                    pointer: point,
                    hostWindow: hostWindow,
                    theme: theme,
                    colorScheme: colorScheme,
                    floatingHorizontalPadding: 0,
                    containerToScreenRect: { [weak registry] rect in
                        registry?.containerToScreenRect(rect) ?? .zero
                    },
                    screenToContainerPoint: { [weak registry] screenPoint in
                        registry?.containerPoint(fromScreen: screenPoint) ?? .zero
                    },
                    floatingContent: { floatingBuilder(hit.cardID) },
                    onCommit: { [weak self] intent in
                        self?.commit(
                            intent,
                            visibleCardIDs: frozenCardIDs,
                            rects: frozenRects
                        )
                    }
                )
                guard started else { return false }

                clickCandidate = CardClickCandidate(
                    cardID: hit.cardID,
                    startPoint: point,
                    startTime: timestamp,
                    armingSessionID: engine.currentSessionID
                )
                return true
            }
        }

        private func handleMouseDragged(at point: CGPoint) {
            guard var candidate = clickCandidate, !candidate.didExceedMovement else { return }
            let distance = hypot(point.x - candidate.startPoint.x, point.y - candidate.startPoint.y)
            if distance > SubscriptionReorderPolicy.quickClickMaxMovement {
                candidate.didExceedMovement = true
                clickCandidate = candidate
            }
        }

        private func handleMouseUp(timestamp: TimeInterval, at point: CGPoint) -> Bool {
            guard let candidate = clickCandidate else { return false }
            clickCandidate = nil
            let elapsed = timestamp - candidate.startTime

            if let armingSessionID = candidate.armingSessionID {
                // C295: 经 sessionID 判定本次按下是否始终处于纯粹蓄力态（免疫 AppKit LIFO 监视器顺序竞态）；
                // 仅在未升级拖拽、未被超距/Esc 中止、且满足 <280ms ∧ ≤8pt 短点时切换收放。
                let stayedPureArming = engine.didSessionStayPureArming(sessionID: armingSessionID)
                guard SubscriptionReorderPolicy.isQuickClick(
                    elapsed: elapsed,
                    start: candidate.startPoint,
                    end: point,
                    didEnterDrag: !stayedPureArming,
                    didExceedMovement: candidate.didExceedMovement
                ) else {
                    return false
                }
                if engine.phase == .arming {
                    engine.endDrag(cancelled: true)
                }
                configuration.onHeaderQuickClick(candidate.cardID)
                return true
            }

            guard engine.phase == .idle,
                  registry.isPointVisibleInViewport(point),
                  !registry.containsControl(at: point),
                  SubscriptionReorderPolicy.isQuickClick(
                      elapsed: elapsed,
                      start: candidate.startPoint,
                      end: point,
                      didEnterDrag: false,
                      didExceedMovement: candidate.didExceedMovement
                  ) else {
                return false
            }
            configuration.onHeaderQuickClick(candidate.cardID)
            return false
        }

        private func commit(
            _ intent: SubscriptionReorderCommitIntent,
            visibleCardIDs: [DashboardCardID],
            rects: [CGRect]
        ) -> (landedRect: CGRect, afterRectsByID: [String: CGRect])? {
            guard let merged = SubscriptionReorderPolicy.reorderedCardOrder(
                visibleCardIDs: visibleCardIDs,
                movingFrom: intent.sourceIndex,
                toGap: intent.gap,
                existingOrder: configuration.existingOrder
            ) else {
                return nil
            }
            guard let layout = SubscriptionReorderLayout.reorderedRects(
                itemIDs: visibleCardIDs.map(\.rawValue),
                rects: rects,
                sourceIndex: intent.sourceIndex,
                destinationIndex: intent.destinationIndex,
                axis: .vertical
            ) else {
                return nil
            }
            configuration.onReorder(merged)
            return (landedRect: layout.landedRect, afterRectsByID: layout.afterRectsByID)
        }
    }
}

// MARK: - 坐标系锚点视图

final class DashboardStackReorderAnchorView: NSView {
    weak var registry: DashboardStackReorderGeometryRegistry?
    var onWindowChange: (() -> Void)?
    var onMouseMoved: ((CGPoint) -> Void)?
    var onMouseExited: (() -> Void)?

    override var isFlipped: Bool { true }

    /// 仅作为透明坐标锚点与鼠标追踪区宿主，永不拦截任何命中事件.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                registry?.attachAnchor(self)
                onWindowChange?()
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        forwardMouseMoved(event)
    }

    override func mouseMoved(with event: NSEvent) {
        forwardMouseMoved(event)
    }

    private func forwardMouseMoved(_ event: NSEvent) {
        let location = event.locationInWindow
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                onMouseMoved?(location)
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        _ = event
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                onMouseExited?()
            }
        }
    }
}
