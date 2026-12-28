import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 长按浮出排序的共用接入层 (design/03 规则 34), 看板顶层卡片与订阅段落都由它驱动 (C318)。
// 两处的差别只有「点到什么算可拖、短点做什么、排序结果写到哪里」, 由各自的 `ReorderRules` 给出。

// MARK: - 几何登记

/// 可排序区域的几何登记。
///
/// 视图只上报**未经拖拽变换**的项矩形与列表容器矩形, 不读取带 `.offset` / `.scaleEffect` 的
/// 渲染坐标, 因此避让与落位尾帧内抓取下一项时基准矩形始终准确。同时登记区域内交互控件的矩形,
/// 使拖拽不拦截按钮与可点击量条。
@MainActor
class ReorderGeometryRegistry: ObservableObject {
    /// 每个实例独立的 SwiftUI 命名坐标系, 防止多个实例互相串扰。
    let coordinateSpaceName = "Reorder-\(UUID().uuidString)"

    private weak var anchorView: NSView?
    private var itemFrames: [String: CGRect] = [:]
    private var listRect: CGRect = .zero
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

    var hasAttachedAnchor: Bool { anchorView != nil }
    var anchorWindow: NSWindow? { anchorView?.window }

    /// 点是否位于 ScrollView 当前可视裁切区 (水平可外扩), 避免命中滚出视口的项。
    func isPointVisibleInViewport(_ point: CGPoint, horizontalOutset: CGFloat = 0) -> Bool {
        guard let view = anchorView else { return false }
        let visible = view.visibleRect
        guard visible.width > 0, visible.height > 0 else { return false }
        return visible.insetBy(dx: -horizontalOutset, dy: 0).contains(point)
    }

    /// 局部坐标 (左上角原点) → 屏幕坐标 (NSPanel 使用左下角原点)。
    func containerToScreenRect(_ rect: CGRect) -> CGRect {
        guard let view = anchorView, let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    /// 屏幕坐标 (`NSEvent.mouseLocation`) → 局部坐标。
    func containerPoint(fromScreen point: CGPoint) -> CGPoint {
        guard let view = anchorView, let window = view.window else { return .zero }
        return view.convert(window.convertPoint(fromScreen: point), from: nil)
    }

    /// 窗口坐标 → 局部坐标。
    func containerPoint(fromWindowPoint point: CGPoint) -> CGPoint {
        anchorView?.convert(point, from: nil) ?? point
    }

    // MARK: 视图测量

    func updateItemFrame(_ frame: CGRect, for id: String) {
        guard frame.width > 0, frame.height > 0 else { return }
        itemFrames[id] = frame
    }

    func updateListRect(_ rect: CGRect) {
        listRect = rect
    }

    /// 当前可见项的冻结基准矩形与列表矩形。
    /// 优先由尺寸推算; 展开 / 收起过渡中项与容器的测量瞬时对不上时, 改用各项实测矩形,
    /// 保证过渡期间点击仍能命中 (C295)。
    func itemLayout(itemIDs: [String]) -> (rects: [CGRect], listRect: CGRect)? {
        if let rects = SubscriptionReorderLayout.itemRects(
            itemIDs: itemIDs,
            sizes: itemFrames.mapValues(\.size),
            listRect: listRect,
            axis: .vertical
        ) {
            return (rects, listRect)
        }
        let measured = itemIDs.compactMap { itemFrames[$0] }
        guard let first = measured.first, measured.count == itemIDs.count else { return nil }
        let hasListRect = listRect.width > 0 && listRect.height > 0
        return (measured, hasListRect ? listRect : measured.dropFirst().reduce(first) { $0.union($1) })
    }

    // MARK: 交互控件排除区

    /// 控件通常较小 (如 14pt 刷新按钮), 默认外扩 2pt 吸收边界点击误差。
    func updateControlRect(_ rect: CGRect, token: UUID, expansion: CGFloat = 2) {
        guard rect.width > 0, rect.height > 0 else {
            controlRects.removeValue(forKey: token)
            return
        }
        controlRects[token] = rect.insetBy(dx: -expansion, dy: -expansion)
    }

    func removeControlRect(token: UUID) {
        controlRects.removeValue(forKey: token)
    }

    func containsControl(at point: CGPoint) -> Bool {
        controlRects.values.contains { $0.contains(point) }
    }
}

/// 登记一个独立交互控件, 点到它时交还常规交互。环境中没有登记处 (浮出副本、未接入排序) 时不起作用。
struct ReorderExcludedControlModifier<Registry: ReorderGeometryRegistry>: ViewModifier {
    @Environment private var registry: Registry?
    @State private var token = UUID()
    private let isActive: Bool
    private let expansion: CGFloat

    init(
        _ registry: KeyPath<EnvironmentValues, Registry?>, isActive: Bool, expansion: CGFloat = 2
    ) {
        _registry = Environment(registry)
        self.isActive = isActive
        self.expansion = expansion
    }

    func body(content: Content) -> some View {
        let spaceName = registry?.coordinateSpaceName ?? "Reorder"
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

// MARK: - 区域规则

/// 在某一点按下左键时, 区域给出的裁决。
struct ReorderPress {
    enum Action: Equatable {
        /// 完全交还卡内控件。
        case passThrough
        /// 不拦截事件, 只在抬起时判断是否为短点。
        case observeClick
        /// 拦截事件并开始长按蓄力; `observesClick` 为真时短点仍然有效。
        case arm(observesClick: Bool)
    }

    let itemID: String
    let action: Action
    /// 与区域 `itemIDs` 同序的基准矩形。
    let rects: [CGRect]
    let listRect: CGRect
}

/// 一个可排序区域自己决定的部分。事件监视、蓄力、短点判定、光标与落位都是共用实现。
@MainActor
protocol ReorderRules {
    associatedtype Registry: ReorderGeometryRegistry

    var panelVisible: Bool { get }
    var itemIDs: [String] { get }
    var theme: ResolvedTheme { get }
    var colorScheme: ColorScheme? { get }
    /// 仪表盘承载窗口 (MenuBarStatusItemController 注入); 缺失时用坐标锚点所在窗口。
    var hostWindow: NSWindow? { get }
    var floatingHorizontalPadding: CGFloat { get }
    /// 抬起时短点是否仍然有效; 按下之后区域状态可能已经变化。
    var acceptsQuickClick: Bool { get }

    func press(at point: CGPoint, in registry: Registry) -> ReorderPress?
    func quickClick(_ itemID: String)
    /// 把一次落位合并为新的完整顺序并返回写入动作; 不能合并时返回 nil, 卡片回到原位。
    func reorder(_ itemIDs: [String], by intent: SubscriptionReorderCommitIntent) -> (() -> Void)?
    func floatingContent(for itemID: String) -> AnyView
}

// MARK: - 事件监视宿主

/// 把鼠标悬停 / 按下 / 抬起翻译为引擎入口的 AppKit 宿主。
///
/// - 本地事件监视器不监听滚轮, 只吞下命中可拖区域的按下事件与由此产生的短点抬起事件;
/// - Esc / 失焦 / 关窗 / 拖离过远取消与 120Hz 帧循环均由 `SubscriptionReorderEngine` 负责;
/// - 面板隐藏或离窗时立即卸载监视器, 空闲零常驻监听。
struct ReorderInteractionHost<Rules: ReorderRules>: NSViewRepresentable {
    let registry: Rules.Registry
    let engine: SubscriptionReorderEngine
    let rules: Rules

    func makeCoordinator() -> Coordinator {
        Coordinator(registry: registry, engine: engine, rules: rules)
    }

    func makeNSView(context: Context) -> ReorderAnchorView {
        let view = ReorderAnchorView()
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

    func updateNSView(_ nsView: ReorderAnchorView, context: Context) {
        nsView.registry = registry
        registry.attachAnchor(nsView)
        context.coordinator.registry = registry
        context.coordinator.engine = engine
        context.coordinator.rules = rules
        context.coordinator.updateMonitoring()
    }

    static func dismantleNSView(_ nsView: ReorderAnchorView, coordinator: Coordinator) {
        coordinator.stop()
        nsView.registry?.detachAnchor(nsView)
        nsView.registry = nil
        nsView.onWindowChange = nil
        nsView.onMouseMoved = nil
        nsView.onMouseExited = nil
    }

    @MainActor
    final class Coordinator {
        var registry: Rules.Registry
        var engine: SubscriptionReorderEngine
        var rules: Rules

        private var monitor: Any?
        private weak var mouseMovedWindow: NSWindow?
        private var previousAcceptsMouseMovedEvents: Bool?
        private var clickCandidate: ReorderClickCandidate?

        init(registry: Rules.Registry, engine: SubscriptionReorderEngine, rules: Rules) {
            self.registry = registry
            self.engine = engine
            self.rules = rules
        }

        private var window: NSWindow? { rules.hostWindow ?? registry.anchorWindow }

        // MARK: 监视器生命周期

        func updateMonitoring() {
            // 只有一项时仍需监听短点; 长按拖拽另由 SubscriptionReorderPolicy.canReorder 门控 (C295)。
            if rules.panelVisible, !rules.itemIDs.isEmpty, registry.hasAttachedAnchor, window != nil {
                startMonitorIfNeeded()
            } else {
                stop()
            }
        }

        private func startMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { [weak self] event in
                guard let self else { return event }
                let snapshot = ReorderPointerEvent(
                    type: event.type,
                    windowNumber: event.windowNumber,
                    locationInWindow: event.locationInWindow,
                    timestamp: event.timestamp
                )
                let swallow = MainActor.assumeIsolated { self.handle(snapshot) }
                return swallow ? nil : event
            }
            // 悬停手指 / 抓手光标依赖 mouseMoved, 而菜单栏面板窗口默认不接收;
            // 仅在监视器存活期间打开, 停止时恢复原值。
            if previousAcceptsMouseMovedEvents == nil, let window {
                previousAcceptsMouseMovedEvents = window.acceptsMouseMovedEvents
                mouseMovedWindow = window
                window.acceptsMouseMovedEvents = true
            }
        }

        func stop() {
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

        // MARK: 悬停

        func handlePointerMoved(atWindowPoint point: CGPoint) {
            guard rules.panelVisible else { return }
            updateHover(at: registry.containerPoint(fromWindowPoint: point))
        }

        func handleMouseExited() {
            guard engine.phase == .idle else { return }
            clearHover()
        }

        private func updateHover(at point: CGPoint) {
            guard engine.phase == .idle else {
                engine.refreshActiveCursor()
                return
            }
            // 其它控件正按住鼠标时不更新悬停手指。
            guard NSEvent.pressedMouseButtons == 0 else { return }
            var hovered: String?
            if let press = rules.press(at: point, in: registry), case .arm = press.action {
                hovered = press.itemID
            }
            engine.updateHover(itemID: hovered, sectionCount: rules.itemIDs.count)
        }

        private func clearHover() {
            engine.updateHover(itemID: nil, sectionCount: rules.itemIDs.count)
        }

        // MARK: 按下、拖动与抬起

        /// 返回 `true` 表示吞下该事件 (开始蓄力 / 短点), `false` 原样交还系统与既有控件。
        private func handle(_ event: ReorderPointerEvent) -> Bool {
            guard rules.panelVisible, let window else { return false }
            guard event.windowNumber == window.windowNumber else {
                if event.type == .mouseMoved, engine.phase == .idle {
                    clearHover()
                }
                return false
            }
            let point = registry.containerPoint(fromWindowPoint: event.locationInWindow)
            switch event.type {
            case .mouseMoved:
                updateHover(at: point)
                return false
            case .leftMouseDown:
                return handleMouseDown(at: point, timestamp: event.timestamp)
            case .leftMouseDragged:
                clickCandidate?.track(point)
                return false
            case .leftMouseUp:
                return handleMouseUp(at: point, timestamp: event.timestamp)
            default:
                return false
            }
        }

        private func handleMouseDown(at point: CGPoint, timestamp: TimeInterval) -> Bool {
            clickCandidate = nil
            guard engine.phase == .idle || engine.phase == .settling,
                  let press = rules.press(at: point, in: registry) else {
                return false
            }
            switch press.action {
            case .passThrough:
                return false
            case .observeClick:
                guard engine.phase == .idle else { return false }
                clickCandidate = ReorderClickCandidate(
                    itemID: press.itemID, startPoint: point, startTime: timestamp, armingSessionID: nil
                )
                return false
            case let .arm(observesClick):
                guard beginArming(press, at: point) else { return false }
                if observesClick {
                    clickCandidate = ReorderClickCandidate(
                        itemID: press.itemID, startPoint: point, startTime: timestamp,
                        armingSessionID: engine.currentSessionID
                    )
                }
                return true
            }
        }

        /// 以按下时的顺序、矩形与外观开始蓄力; 之后的视图刷新不影响本次拖动。
        private func beginArming(_ press: ReorderPress, at point: CGPoint) -> Bool {
            let rules = self.rules
            let itemIDs = rules.itemIDs
            return engine.beginArming(
                itemID: press.itemID,
                axis: .vertical,
                itemIDs: itemIDs,
                staticRects: press.rects,
                listRect: press.listRect,
                pointer: point,
                hostWindow: window,
                theme: rules.theme,
                colorScheme: rules.colorScheme,
                floatingHorizontalPadding: rules.floatingHorizontalPadding,
                containerToScreenRect: { [weak registry] rect in
                    registry?.containerToScreenRect(rect) ?? .zero
                },
                screenToContainerPoint: { [weak registry] point in
                    registry?.containerPoint(fromScreen: point) ?? .zero
                },
                floatingContent: { rules.floatingContent(for: press.itemID) },
                onCommit: { [weak self] intent in
                    self?.commit(intent, itemIDs: itemIDs, rects: press.rects)
                }
            )
        }

        private func handleMouseUp(at point: CGPoint, timestamp: TimeInterval) -> Bool {
            guard let candidate = clickCandidate else { return false }
            clickCandidate = nil
            guard rules.acceptsQuickClick else { return false }

            guard let sessionID = candidate.armingSessionID else {
                guard engine.phase == .idle,
                      registry.isPointVisibleInViewport(point),
                      !registry.containsControl(at: point),
                      candidate.isQuickClick(at: point, timestamp: timestamp, didEnterDrag: false) else {
                    return false
                }
                rules.quickClick(candidate.itemID)
                return false
            }
            // 引擎自己的监视器可能先收到这次抬起; 以会话编号判断本次按下是否始终停在蓄力阶段,
            // 不受监视器派发先后影响 (C295)。
            let stayedPureArming = engine.didSessionStayPureArming(sessionID: sessionID)
            guard candidate.isQuickClick(
                at: point, timestamp: timestamp, didEnterDrag: !stayedPureArming
            ) else {
                return false
            }
            if engine.phase == .arming {
                engine.endDrag(cancelled: true)
            }
            rules.quickClick(candidate.itemID)
            return true
        }

        private func commit(
            _ intent: SubscriptionReorderCommitIntent, itemIDs: [String], rects: [CGRect]
        ) -> (landedRect: CGRect, afterRectsByID: [String: CGRect])? {
            guard let apply = rules.reorder(itemIDs, by: intent),
                  let layout = SubscriptionReorderLayout.reorderedRects(
                      itemIDs: itemIDs,
                      rects: rects,
                      sourceIndex: intent.sourceIndex,
                      destinationIndex: intent.destinationIndex,
                      axis: .vertical
                  ) else {
                return nil
            }
            apply()
            return (landedRect: layout.landedRect, afterRectsByID: layout.afterRectsByID)
        }
    }
}

private struct ReorderPointerEvent: Sendable {
    let type: NSEvent.EventType
    let windowNumber: Int
    let locationInWindow: CGPoint
    let timestamp: TimeInterval
}

/// 一次可能成为短点的按下。
private struct ReorderClickCandidate {
    let itemID: String
    let startPoint: CGPoint
    let startTime: TimeInterval
    /// 由蓄力开始的按下带有会话编号; 只旁路观察的按下为 nil。
    let armingSessionID: UInt64?
    private var didExceedMovement = false

    init(itemID: String, startPoint: CGPoint, startTime: TimeInterval, armingSessionID: UInt64?) {
        self.itemID = itemID
        self.startPoint = startPoint
        self.startTime = startTime
        self.armingSessionID = armingSessionID
    }

    mutating func track(_ point: CGPoint) {
        if hypot(point.x - startPoint.x, point.y - startPoint.y)
            > SubscriptionReorderPolicy.quickClickMaxMovement {
            didExceedMovement = true
        }
    }

    func isQuickClick(at point: CGPoint, timestamp: TimeInterval, didEnterDrag: Bool) -> Bool {
        SubscriptionReorderPolicy.isQuickClick(
            elapsed: timestamp - startTime,
            start: startPoint,
            end: point,
            didEnterDrag: didEnterDrag,
            didExceedMovement: didExceedMovement
        )
    }
}

// MARK: - 坐标锚点视图

/// 透明的坐标锚点与鼠标跟踪区, 永不拦截命中。
final class ReorderAnchorView: NSView {
    weak var registry: ReorderGeometryRegistry?
    var onWindowChange: (() -> Void)?
    var onMouseMoved: ((CGPoint) -> Void)?
    var onMouseExited: (() -> Void)?

    override var isFlipped: Bool { true }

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
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                onMouseExited?()
            }
        }
    }
}
