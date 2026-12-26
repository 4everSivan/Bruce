import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 几何注册中心与坐标系锚点

/// 订阅卡拖拽排序的视图测量注册中心 (design/03 规则 34 · T54).
///
/// 视图只上报**未经拖拽变换**的项尺寸与列表容器矩形; 组件不读取带 `.offset` / `.scaleEffect`
/// 的渲染坐标, 因此 120Hz 避让与落位尾帧内抓取下一张卡片时基准矩形始终保持准确.
/// 同时登记卡内交互控件的命中矩形, 供事件监视器排除按钮与可点击量条, 避免拖拽拦截既有交互.
@MainActor
final class SubscriptionReorderGeometryRegistry: ObservableObject {
    /// 每个订阅卡实例独立的 SwiftUI 命名坐标系, 防止多卡实例互相串扰.
    let coordinateSpaceName = "SubscriptionReorderCard-\(UUID().uuidString)"

    private weak var anchorView: NSView?
    var hasAttachedAnchor: Bool { anchorView != nil }
    private var verticalSizes: [String: CGSize] = [:]
    private var verticalFrames: [String: CGRect] = [:]
    private var horizontalSizes: [String: CGSize] = [:]
    private var verticalListRect: CGRect = .zero
    private var horizontalListRect: CGRect = .zero
    private var controlRects: [UUID: CGRect] = [:]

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

    /// 校验点是否位于 ScrollView 当前可视裁切区 (含水平槽位外扩)，杜绝命中滚出视口的订阅行.
    func isPointVisibleInViewport(_ point: CGPoint, horizontalOutset: CGFloat = 0) -> Bool {
        guard let view = anchorView else { return false }
        let visible = view.visibleRect
        guard visible.width > 0, visible.height > 0 else { return false }
        return visible.insetBy(dx: -horizontalOutset, dy: 0).contains(point)
    }

    /// 把订阅卡局部坐标系 (顶左原点) 的矩形换算为屏幕坐标系 (NSPanel 使用底左原点).
    func containerToScreenRect(_ rect: CGRect) -> CGRect {
        guard let view = anchorView, let window = view.window else { return .zero }
        let windowRect = view.convert(rect, to: nil)
        return window.convertToScreen(windowRect)
    }

    /// 把屏幕坐标 (NSEvent.mouseLocation) 换算为订阅卡局部坐标系.
    func containerPoint(fromScreen point: CGPoint) -> CGPoint {
        guard let view = anchorView, let window = view.window else { return .zero }
        let windowPoint = window.convertPoint(fromScreen: point)
        return view.convert(windowPoint, from: nil)
    }

    /// 把窗口坐标系事件点换算为订阅卡局部坐标系.
    func containerPoint(fromWindowPoint point: CGPoint) -> CGPoint {
        guard let view = anchorView else { return point }
        return view.convert(point, from: nil)
    }

    // MARK: 视图测量

    func updateVerticalSize(_ size: CGSize, for id: String) {
        verticalSizes[id] = size
    }

    func updateVerticalFrame(_ frame: CGRect, for id: String) {
        guard frame.width > 0, frame.height > 0 else { return }
        verticalFrames[id] = frame
        verticalSizes[id] = frame.size
    }

    func updateHorizontalSize(_ size: CGSize, for id: String) {
        horizontalSizes[id] = size
    }

    func updateVerticalListRect(_ rect: CGRect) {
        verticalListRect = rect
    }

    func updateHorizontalListRect(_ rect: CGRect) {
        horizontalListRect = rect
    }

    /// 给定当前可见项顺序, 计算冻结基准矩形与对应列表容器矩形.
    func itemRects(
        itemIDs: [String],
        axis: SubscriptionReorderAxis
    ) -> (rects: [CGRect], listRect: CGRect)? {
        switch axis {
        case .vertical:
            if let rects = SubscriptionReorderLayout.itemRects(
                itemIDs: itemIDs,
                sizes: verticalSizes,
                listRect: verticalListRect,
                axis: .vertical
            ) {
                return (rects, verticalListRect)
            }
            let measured = itemIDs.compactMap { verticalFrames[$0] }
            guard measured.count == itemIDs.count,
                  measured.allSatisfy({ $0.width > 0 && $0.height > 0 })
            else { return nil }
            let fallbackListRect = verticalListRect.width > 0 && verticalListRect.height > 0
                ? verticalListRect
                : measured.dropFirst().reduce(measured[0]) { $0.union($1) }
            return (measured, fallbackListRect)
        case .horizontal:
            guard let rects = SubscriptionReorderLayout.itemRects(
                itemIDs: itemIDs,
                sizes: horizontalSizes,
                listRect: horizontalListRect,
                axis: .horizontal
            ) else { return nil }
            return (rects, horizontalListRect)
        }
    }

    // MARK: 交互控件排除区

    func updateControlRect(_ rect: CGRect, token: UUID) {
        guard rect.width > 0, rect.height > 0 else {
            controlRects.removeValue(forKey: token)
            return
        }
        // 控件尺寸较小 (如 14pt 定向刷新按钮), 外扩 2pt 吸收边界点击误差.
        controlRects[token] = rect.insetBy(dx: -2, dy: -2)
    }

    func removeControlRect(token: UUID) {
        controlRects.removeValue(forKey: token)
    }

    func containsControl(at point: CGPoint) -> Bool {
        controlRects.values.contains { $0.contains(point) }
    }
}

// MARK: - 交互控件排除环境

private struct SubscriptionReorderRegistryKey: EnvironmentKey {
    static let defaultValue: SubscriptionReorderGeometryRegistry? = nil
}

extension EnvironmentValues {
    /// 由订阅卡根视图注入; 浮出副本/未接入场景为 nil 时排除标记自动降级为 no-op.
    var subscriptionReorderRegistry: SubscriptionReorderGeometryRegistry? {
        get { self[SubscriptionReorderRegistryKey.self] }
        set { self[SubscriptionReorderRegistryKey.self] = newValue }
    }
}

private struct SubscriptionReorderInteractiveRegionModifier: ViewModifier {
    let isActive: Bool
    @Environment(\.subscriptionReorderRegistry) private var registry
    @State private var token = UUID()

    func body(content: Content) -> some View {
        let spaceName = registry?.coordinateSpaceName ?? "SubscriptionReorderCard"
        content
            .onGeometryChange(for: CGRect.self, of: { proxy in
                isActive ? proxy.frame(in: .named(spaceName)) : .zero
            }) { rect in
                if isActive {
                    registry?.updateControlRect(rect, token: token)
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
    /// 标记一个卡内独立交互控件 (按钮 / 可点击量条), 长按排序手势命中该区域时交还常规交互.
    func subscriptionReorderExcludeControl(isActive: Bool = true) -> some View {
        modifier(SubscriptionReorderInteractiveRegionModifier(isActive: isActive))
    }
}

// MARK: - 事件监视宿主 (NSViewRepresentable)

/// 订阅卡长按浮出排序的 AppKit 事件接入层 (design/03 规则 34 · T54).
///
/// 仅负责把鼠标悬停/按下事件翻译为引擎入口, 不拦截任何控件或滚轮:
/// - 本地事件监视器仅监听 `mouseMoved` / `leftMouseDown` / `leftMouseUp`, 不触碰滚动事件;
/// - 命中独立控件矩形或顶卡区域时原样放行事件; 仅命中可排序项主体时吞下按下事件并进入蓄力;
/// - 悬停手指 / 抓手光标、Esc / 失焦 / 关窗 / 拖离过远取消与 120Hz 帧循环均委托给 `SubscriptionReorderEngine`;
/// - 面板隐藏或卡片离窗时立即卸载监视器, 空闲零常驻监听.
@MainActor
struct SubscriptionReorderHostConfiguration {
    var panelVisible: Bool
    var isCollapsed: Bool
    var axis: SubscriptionReorderAxis
    var itemIDs: [String]
    var existingOrder: [SubscriptionProviderID]
    var theme: ResolvedTheme
    var colorScheme: ColorScheme?
    /// 仪表盘承载窗口 (MenuBarStatusItemController 注入); 缺失时回退到坐标锚点所在窗口.
    var hostWindow: NSWindow?
    var onReorder: ([SubscriptionProviderID]) -> Void
    /// C295: 纵向级联展开态短点 (<220ms ∧ ≤6pt) 收缩订阅卡回调；Tab 模式置为 false 不触发.
    var allowsQuickCollapseOnBodyClick: Bool = false
    var onMiniQuickClick: () -> Void
    var floatingContent: (String, SubscriptionReorderAxis) -> AnyView
}

struct SubscriptionReorderInteractionHost: NSViewRepresentable {
    let registry: SubscriptionReorderGeometryRegistry
    let engine: SubscriptionReorderEngine
    let configuration: SubscriptionReorderHostConfiguration

    func makeCoordinator() -> Coordinator {
        Coordinator(registry: registry, engine: engine)
    }

    func makeNSView(context: Context) -> SubscriptionReorderAnchorView {
        let view = SubscriptionReorderAnchorView()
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

    func updateNSView(_ nsView: SubscriptionReorderAnchorView, context: Context) {
        nsView.registry = registry
        registry.attachAnchor(nsView)
        context.coordinator.registry = registry
        context.coordinator.engine = engine
        context.coordinator.configuration = configuration
        context.coordinator.updateMonitoring()
    }

    static func dismantleNSView(_ nsView: SubscriptionReorderAnchorView, coordinator: Coordinator) {
        coordinator.stop()
        nsView.registry?.detachAnchor(nsView)
        nsView.registry = nil
        nsView.onWindowChange = nil
        nsView.onMouseMoved = nil
        nsView.onMouseExited = nil
    }

    @MainActor
    final class Coordinator {
        var registry: SubscriptionReorderGeometryRegistry
        var engine: SubscriptionReorderEngine
        var configuration: SubscriptionReorderHostConfiguration

        private var monitor: Any?
        private weak var mouseMovedWindow: NSWindow?
        private var previousAcceptsMouseMovedEvents: Bool?
        private struct EventSnapshot: Sendable {
            let type: NSEvent.EventType
            let windowNumber: Int
            let locationInWindow: CGPoint
            let timestamp: TimeInterval
        }
        private struct MiniClickCandidate {
            let startPoint: CGPoint
            let startTime: TimeInterval
            let armingSessionID: UInt64
            var didExceedMovement: Bool = false
        }
        private var miniClickCandidate: MiniClickCandidate?

        init(registry: SubscriptionReorderGeometryRegistry, engine: SubscriptionReorderEngine) {
            self.registry = registry
            self.engine = engine
            self.configuration = SubscriptionReorderHostConfiguration(
                panelVisible: false,
                isCollapsed: false,
                axis: .vertical,
                itemIDs: [],
                existingOrder: [],
                theme: .nothing,
                colorScheme: nil,
                hostWindow: nil,
                onReorder: { _ in },
                allowsQuickCollapseOnBodyClick: false,
                onMiniQuickClick: {},
                floatingContent: { _, _ in AnyView(EmptyView()) }
            )
        }

        func updateMonitoring() {
            let windowAvailable = (configuration.hostWindow ?? registry.anchorWindow) != nil
            let shouldMonitor = configuration.panelVisible
                && !configuration.itemIDs.isEmpty
                && registry.hasAttachedAnchor
                && windowAvailable
            if shouldMonitor {
                startMonitorIfNeeded()
            } else {
                stopMonitor()
            }
            if !configuration.panelVisible {
                miniClickCandidate = nil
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
            // 悬停手指 / 抓手光标依赖 mouseMoved; 菜单栏面板窗口默认不接收 mouseMoved 事件.
            // 仅在监视器存活期间打开, 停止时恢复原值.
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
            miniClickCandidate = nil
            if engine.phase == .idle, engine.hoveredItemID != nil {
                engine.updateHover(itemID: nil, sectionCount: 0)
            }
        }

        func stop() {
            stopMonitor()
        }

        func handlePointerMoved(atWindowPoint point: CGPoint) {
            guard configuration.panelVisible else { return }
            // 顶卡系统拖拽或其它鼠标按下态不更新悬停手指, 避免与既有拖拽手柄冲突.
            if engine.phase == .idle, NSEvent.pressedMouseButtons != 0 { return }
            let containerPoint = registry.containerPoint(fromWindowPoint: point)
            if engine.phase == .idle {
                engine.updateHover(
                    itemID: hoveredItemID(at: containerPoint),
                    sectionCount: configuration.itemIDs.count
                )
            } else {
                engine.refreshActiveCursor()
            }
        }

        func handleMouseExited() {
            guard engine.phase == .idle else { return }
            engine.updateHover(itemID: nil, sectionCount: configuration.itemIDs.count)
        }

        /// 返回 `true` 表示吞下该事件 (开始蓄力 / 迷你项短点), `false` 原样交还系统与既有控件.
        private func handle(_ snapshot: EventSnapshot) -> Bool {
            guard configuration.panelVisible else { return false }
            guard let window = configuration.hostWindow ?? registry.anchorWindow else { return false }
            guard snapshot.windowNumber == window.windowNumber else {
                if snapshot.type == .mouseMoved, engine.phase == .idle {
                    engine.updateHover(itemID: nil, sectionCount: configuration.itemIDs.count)
                }
                return false
            }
            let point = registry.containerPoint(fromWindowPoint: snapshot.locationInWindow)
            switch snapshot.type {
            case .mouseMoved:
                if engine.phase == .idle {
                    guard NSEvent.pressedMouseButtons == 0 else { return false }
                    engine.updateHover(
                        itemID: hoveredItemID(at: point),
                        sectionCount: configuration.itemIDs.count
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

        private func handleMouseDragged(at point: CGPoint) {
            guard var candidate = miniClickCandidate, !candidate.didExceedMovement else { return }
            let distance = hypot(point.x - candidate.startPoint.x, point.y - candidate.startPoint.y)
            if distance > SubscriptionReorderPolicy.quickClickMaxMovement {
                candidate.didExceedMovement = true
                miniClickCandidate = candidate
            }
        }

        private func hoveredItemID(at point: CGPoint) -> String? {
            let itemIDs = configuration.itemIDs
            let horizontalOutset = configuration.axis == .vertical
                ? SubscriptionReorderPolicy.slotHorizontalOutset : 0
            guard SubscriptionReorderPolicy.canReorder(sectionCount: itemIDs.count),
                  registry.isPointVisibleInViewport(point, horizontalOutset: horizontalOutset),
                  !registry.containsControl(at: point),
                  let snapshot = registry.itemRects(itemIDs: itemIDs, axis: configuration.axis)
            else { return nil }
            for (index, rect) in snapshot.rects.enumerated() {
                if rect.insetBy(dx: -horizontalOutset, dy: 0).contains(point) {
                    return itemIDs[index]
                }
            }
            return nil
        }

        private func handleMouseDown(timestamp: TimeInterval, at point: CGPoint) -> Bool {
            guard engine.phase == .idle || engine.phase == .settling else { return false }
            let itemIDs = configuration.itemIDs
            let horizontalOutset = configuration.axis == .vertical
                ? SubscriptionReorderPolicy.slotHorizontalOutset : 0
            guard SubscriptionReorderPolicy.canReorder(sectionCount: itemIDs.count),
                  registry.isPointVisibleInViewport(point, horizontalOutset: horizontalOutset),
                  !registry.containsControl(at: point),
                  let snapshot = registry.itemRects(itemIDs: itemIDs, axis: configuration.axis),
                  let sourceIndex = snapshot.rects.firstIndex(where: {
                      $0.insetBy(dx: -horizontalOutset, dy: 0).contains(point)
                  })
            else { return false }

            let itemID = itemIDs[sourceIndex]
            let frozenIDs = itemIDs
            let frozenRects = snapshot.rects
            let frozenListRect = snapshot.listRect
            let axis = configuration.axis
            let hostWindow = configuration.hostWindow ?? registry.anchorWindow
            let theme = configuration.theme
            let colorScheme = configuration.colorScheme
            let floatingBuilder = configuration.floatingContent
            let registry = self.registry

            let started = engine.beginArming(
                itemID: itemID,
                axis: axis,
                itemIDs: frozenIDs,
                staticRects: frozenRects,
                listRect: frozenListRect,
                pointer: point,
                hostWindow: hostWindow,
                theme: theme,
                colorScheme: colorScheme,
                floatingHorizontalPadding: horizontalOutset,
                containerToScreenRect: { [weak registry] rect in
                    registry?.containerToScreenRect(rect) ?? .zero
                },
                screenToContainerPoint: { [weak registry] point in
                    registry?.containerPoint(fromScreen: point) ?? .zero
                },
                floatingContent: { floatingBuilder(itemID, axis) },
                onCommit: { [weak self] intent in
                    self?.commit(
                        intent,
                        itemIDs: frozenIDs,
                        rects: frozenRects,
                        axis: axis
                    ) ?? nil
                }
            )
            guard started else { return false }
            if configuration.allowsQuickCollapseOnBodyClick
                || (axis == .horizontal && configuration.isCollapsed) {
                miniClickCandidate = MiniClickCandidate(
                    startPoint: point,
                    startTime: timestamp,
                    armingSessionID: engine.currentSessionID
                )
            } else {
                miniClickCandidate = nil
            }
            return true
        }

        private func handleMouseUp(timestamp: TimeInterval, at point: CGPoint) -> Bool {
            guard let candidate = miniClickCandidate else { return false }
            miniClickCandidate = nil
            guard configuration.allowsQuickCollapseOnBodyClick
                || (configuration.axis == .horizontal && configuration.isCollapsed) else {
                return false
            }
            let elapsed = timestamp - candidate.startTime
            // C295: 经 sessionID 判定本次按下是否始终处于纯粹蓄力态（免疫 AppKit LIFO 监视器顺序竞态）；
            // 仅在未升级拖拽、未因超距/Esc 取消且满足 <280ms ∧ ≤8pt 短点时收缩订阅卡。
            let stayedPureArming = engine.didSessionStayPureArming(sessionID: candidate.armingSessionID)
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
            configuration.onMiniQuickClick()
            return true
        }

        private func commit(
            _ intent: SubscriptionReorderCommitIntent,
            itemIDs: [String],
            rects: [CGRect],
            axis: SubscriptionReorderAxis
        ) -> (landedRect: CGRect, afterRectsByID: [String: CGRect])? {
            guard let merged = SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: itemIDs,
                movingFrom: intent.sourceIndex,
                toGap: intent.gap,
                existingOrder: configuration.existingOrder
            ) else { return nil }
            guard let layout = SubscriptionReorderLayout.reorderedRects(
                itemIDs: itemIDs,
                rects: rects,
                sourceIndex: intent.sourceIndex,
                destinationIndex: intent.destinationIndex,
                axis: axis
            ) else { return nil }
            configuration.onReorder(merged)
            return (landedRect: layout.landedRect, afterRectsByID: layout.afterRectsByID)
        }
    }
}

// MARK: - 坐标系锚点视图

final class SubscriptionReorderAnchorView: NSView {
    weak var registry: SubscriptionReorderGeometryRegistry?
    var onWindowChange: (() -> Void)?
    var onMouseMoved: ((CGPoint) -> Void)?
    var onMouseExited: (() -> Void)?

    override var isFlipped: Bool { true }

    /// 仅作为透明锚点与跟踪区宿主, 永不拦截任何鼠标命中.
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
