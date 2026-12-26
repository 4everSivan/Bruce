import AppKit
import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import QuartzCore
import SwiftUI

// MARK: - CADisplayLink 弱引用桥接 (避免 DisplayLink 强持有 Engine 泄漏)

private final class SubscriptionReorderDisplayLinkProxy: NSObject {
    private weak var engine: SubscriptionReorderEngine?

    init(engine: SubscriptionReorderEngine) {
        self.engine = engine
    }

    @objc func handleTick(_ link: CADisplayLink) {
        _ = link
        MainActor.assumeIsolated { [weak engine] in
            engine?.handleDisplayLinkTick()
        }
    }
}

// MARK: - SubscriptionReorderEngine

/// 横纵统一的 120Hz 速度连续弹簧订阅拖拽排序引擎 (design/03 规则 34 / 规则 13 · T53-3).
///
/// 职责与约束:
/// - 使用 `CADisplayLink`（加入 `.main` RunLoop `.common` 模式并请求 120Hz ProMotion 帧率）
///   驱动蓄力进度、插入线中展跟移、速度连续阶梯避让与松手惯性落位/兄弟 FLIP；
/// - 严禁引入 `repeatForever` 或后台 `Timer`，空闲/面板隐藏/取消后立即停止 `CADisplayLink` 并卸载子 `NSPanel`；
/// - 完整受 `panelVisible`（C044）与 `motionSuppressed`（C145）门控：`motionSuppressed == true` 时
///   跳过弹簧过冲、微倾与层级延迟，但保留完整拖拽排序功能；
/// - 统一管理悬停 `pointingHand` / 按下及拖动全程 `closedHand` 光标，以及 Esc / 应用失焦 / 窗口关闭安全取消。
@MainActor
final class SubscriptionReorderEngine: ObservableObject {
    // MARK: 供视图消费的发布状态 (零主题名分支)

    @Published private(set) var phase: SubscriptionReorderPhase = .idle
    @Published private(set) var activeAxis: SubscriptionReorderAxis? = nil
    @Published private(set) var hoveredItemID: String? = nil
    @Published private(set) var draggedID: String? = nil
    @Published private(set) var armingID: String? = nil
    @Published private(set) var armingProgress: Double = 0
    @Published private(set) var isArmCompleteHold: Bool = false
    @Published private(set) var armingScale: CGFloat = 1
    @Published private(set) var currentGap: Int? = nil
    @Published private(set) var insertionLine: SubscriptionInsertionLineRenderState? = nil
    @Published private(set) var itemDisplacements: [String: CGSize] = [:]
    @Published private(set) var hiddenLandedID: String? = nil
    @Published private(set) var landedFlashID: String? = nil
    @Published private(set) var isOutsideCancel: Bool = false
    @Published private(set) var isFrameLoopActive: Bool = false

    // MARK: 内部内核与平台资源

    private var kernel: SubscriptionReorderSessionKernel
    private let overlayController: SubscriptionDragOverlayController

    private var displayLink: CADisplayLink?
    private var displayLinkProxy: SubscriptionReorderDisplayLinkProxy?
    private var appliedCursor: SubscriptionReorderCursorState = .default

    private weak var hostWindow: NSWindow?
    private var activeTheme: ResolvedTheme = .nothing
    private var activeColorScheme: ColorScheme?
    private var activeFloatingHorizontalPadding: CGFloat = 0
    private var landedFlashWorkItem: DispatchWorkItem?
    private var containerToScreenRect: ((CGRect) -> CGRect)?
    private var screenToContainerPoint: ((CGPoint) -> CGPoint)?
    private var floatingContentBuilder: (() -> AnyView)?
    private var onCommit: ((SubscriptionReorderCommitIntent) -> (landedRect: CGRect, afterRectsByID: [String: CGRect])?)?

    private var localKeyMonitor: Any?
    private var localPointerMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?
    private var windowCloseObserver: NSObjectProtocol?

    /// 浮出子 `NSPanel` 当前是否处于挂载状态.
    var isOverlayMounted: Bool {
        overlayController.isMounted
    }

    /// 当前最近一次蓄力会话的单调递增编号 (C295).
    var currentSessionID: UInt64 {
        kernel.sessionID
    }

    /// 校验指定会话是否始终停留在纯粹蓄力阶段 (未升级拖拽、未被超距/Esc/失焦中止), 免疫 AppKit 监视器派发顺序竞态 (C295).
    func didSessionStayPureArming(sessionID: UInt64) -> Bool {
        kernel.didSessionStayPureArming(sessionID: sessionID)
    }

    init(
        panelVisible: Bool = true,
        motionSuppressed: Bool = false,
        overlayController: SubscriptionDragOverlayController = SubscriptionDragOverlayController()
    ) {
        self.kernel = SubscriptionReorderSessionKernel(
            panelVisible: panelVisible,
            motionSuppressed: motionSuppressed
        )
        self.overlayController = overlayController
    }

    isolated deinit {
        landedFlashWorkItem?.cancel()
        landedFlashWorkItem = nil
        stopDisplayLink()
        removeSessionMonitors()
        overlayController.dismiss()
        applyCursor(.default)
    }

    // MARK: 视图查询辅助

    /// 判断指定项当前是否处于原位虚影槽状态.
    /// 取消 / 移出范围后的飞回落位期间继续保持原位虚影, 直到浮出卡片回到原槽.
    func isSourceGhost(_ id: String) -> Bool {
        guard draggedID == id else { return false }
        switch phase {
        case .dragging:
            return true
        case .settling:
            return hiddenLandedID == nil
        default:
            return false
        }
    }

    /// 判断指定项当前是否处于长按蓄力微沉状态.
    func isArming(_ id: String) -> Bool {
        phase == .arming && armingID == id
    }

    /// 获取指定项当前的二维避让 / FLIP 实时位移.
    func displacement(for id: String) -> CGSize {
        itemDisplacements[id] ?? .zero
    }

    /// 纵向列表插入线落到 `index` 上方缝隙时，淡隐该项顶部 `1px` 静态分隔线.
    func hidesDividerAbove(index: Int, axis: SubscriptionReorderAxis) -> Bool {
        kernel.hidesDividerAbove(index: index, axis: axis)
    }

    // MARK: 门控同步 (panelVisible / motionSuppressed)

    /// 同步面板可见性与全局动效抑制状态；面板隐藏立即取消手势、停帧、卸载子面板并恢复光标.
    func updateGating(panelVisible: Bool, motionSuppressed: Bool) {
        kernel.setMotionSuppressed(motionSuppressed)
        kernel.setPanelVisible(panelVisible)
        if !panelVisible {
            clearLandedFlash()
            stopDisplayLink()
            removeSessionMonitors()
            overlayController.dismiss()
            clearSessionContext()
        }
        syncCursor()
        syncPublishedState()
    }

    // MARK: 悬停与拖拽生命周期入口

    /// 悬停态同步：空闲且段数 `> 1` 时即时切换为 `NSCursor.pointingHand`，离开或不可排时恢复.
    func updateHover(itemID: String?, sectionCount: Int) {
        kernel.setHovered(itemID: itemID, sectionCount: sectionCount)
        let nextHovered = kernel.hoveredID
        if hoveredItemID != nextHovered {
            hoveredItemID = nextHovered
        }
        syncCursor()
        // 高频 mouseMoved 期间持续重申手指光标, 防止 AppKit 光标区重算把光标重置回箭头.
        if kernel.cursorState == .pointingHand {
            NSCursor.pointingHand.set()
        }
    }

    /// 蓄力/拖动期间重申当前光标 (监控层收到 mouseMoved 但尚未进入拖动事件时防止光标闪烁).
    func refreshActiveCursor() {
        switch appliedCursor {
        case .default:
            break
        case .pointingHand:
            NSCursor.pointingHand.set()
        case .closedHand:
            NSCursor.closedHand.set()
        }
    }

    /// 按下左键启动长按蓄力（默认 300ms + 55ms 满格确认）；落位尾帧内再次按下会自动即时收口，零卡手。
    @discardableResult
    func beginArming<FloatingContent: View>(
        itemID: String,
        axis: SubscriptionReorderAxis,
        itemIDs: [String],
        staticRects: [CGRect],
        listRect: CGRect,
        pointer: CGPoint,
        hostWindow: NSWindow?,
        theme: ResolvedTheme,
        colorScheme: ColorScheme?,
        floatingHorizontalPadding: CGFloat = 0,
        containerToScreenRect: @escaping (CGRect) -> CGRect,
        screenToContainerPoint: ((CGPoint) -> CGPoint)? = nil,
        @ViewBuilder floatingContent: @escaping () -> FloatingContent,
        onCommit: @escaping (SubscriptionReorderCommitIntent) -> (landedRect: CGRect, afterRectsByID: [String: CGRect])?
    ) -> Bool {
        clearLandedFlash()
        if kernel.phase == .settling {
            finishSettleImmediately()
        }

        let started = kernel.beginArming(
            itemID: itemID,
            axis: axis,
            itemIDs: itemIDs,
            staticRects: staticRects,
            listRect: listRect,
            pointer: pointer,
            now: CACurrentMediaTime()
        )
        guard started else {
            syncCursor()
            syncPublishedState()
            return false
        }

        self.hostWindow = hostWindow
        self.activeTheme = theme
        self.activeColorScheme = colorScheme
        self.activeFloatingHorizontalPadding = floatingHorizontalPadding
        self.containerToScreenRect = containerToScreenRect
        self.screenToContainerPoint = screenToContainerPoint
        self.floatingContentBuilder = { AnyView(floatingContent()) }
        self.onCommit = onCommit

        installSessionMonitors(for: hostWindow)
        if kernel.phase == .dragging {
            mountOverlayIfNeeded()
        }
        syncCursor()
        startDisplayLinkIfNeeded()
        syncPublishedState()
        return true
    }

    /// 更新容器坐标系内的指针位置（蓄力期移动 `> 8pt` 自动取消蓄力并交还常规点击/滚动）.
    func updatePointer(_ pointer: CGPoint) {
        kernel.updatePointer(pointer, now: CACurrentMediaTime())
        if kernel.phase == .idle {
            stopDisplayLink()
            removeSessionMonitors()
            overlayController.dismiss()
            clearSessionContext()
        } else if appliedCursor == .closedHand {
            // 拖出 380pt 面板外缘时刷新一次抓手光标，杜绝跨窗口边界闪烁回退。
            NSCursor.closedHand.set()
        }
        syncCursor()
        syncPublishedState()
    }

    /// 松手提交或外部中止拖拽（`cancelled == true` 时弹回原位，绝不改序）.
    func endDrag(cancelled: Bool = false) {
        guard kernel.phase == .arming || kernel.phase == .dragging else { return }
        let commitHandler = onCommit
        _ = kernel.finishDrag(
            cancelled: cancelled,
            now: CACurrentMediaTime(),
            resolvePostCommitRects: commitHandler
        )
        // 松手后清除悬停态, 避免落位尾帧沿用拖动前的悬停项与手指光标.
        kernel.setHovered(itemID: nil, sectionCount: 0)
        removeSessionMonitors()
        syncCursor()

        if kernel.phase == .idle {
            stopDisplayLink()
            overlayController.dismiss()
            clearSessionContext()
        } else {
            startDisplayLinkIfNeeded()
        }
        syncPublishedState()
    }

    /// 立即中止全部在途手势与动画：停帧、卸载子 NSPanel、恢复默认光标并清零位移。
    func cancel() {
        clearLandedFlash()
        kernel.cancel()
        kernel.setHovered(itemID: nil, sectionCount: 0)
        stopDisplayLink()
        removeSessionMonitors()
        overlayController.dismiss()
        clearSessionContext()
        syncCursor()
        syncPublishedState()
    }

    // MARK: 120Hz CADisplayLink 帧驱动 (空闲零空转)

    fileprivate func handleDisplayLinkTick() {
        let step = kernel.tick(now: CACurrentMediaTime())

        if step.didLiftOut {
            mountOverlayIfNeeded()
        } else if kernel.shouldMountOverlay {
            updateOverlayPositionAndVisuals()
        }
        syncCursor()

        if step.didFinishSettle || !step.needsNextFrame || !kernel.shouldRunDisplayLink {
            stopDisplayLink()
            removeSessionMonitors()
            overlayController.dismiss()
            clearSessionContext()
            syncCursor()
            if let landedID = step.settledLandedID {
                triggerLandedFlash(for: landedID)
            }
        }
        syncPublishedState()
    }

    private func triggerLandedFlash(for id: String) {
        clearLandedFlash()
        landedFlashID = id
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.landedFlashID == id else { return }
                self.landedFlashID = nil
                self.landedFlashWorkItem = nil
            }
        }
        landedFlashWorkItem = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + SubscriptionReorderPolicy.landedFlashDuration,
            execute: work
        )
    }

    private func clearLandedFlash() {
        landedFlashWorkItem?.cancel()
        landedFlashWorkItem = nil
        if landedFlashID != nil {
            landedFlashID = nil
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard kernel.shouldRunDisplayLink, displayLink == nil else { return }
        let proxy = SubscriptionReorderDisplayLinkProxy(engine: self)
        let selector = #selector(SubscriptionReorderDisplayLinkProxy.handleTick(_:))
        guard let link = hostWindow?.displayLink(target: proxy, selector: selector)
            ?? NSScreen.main?.displayLink(target: proxy, selector: selector) else {
            return
        }
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        // 加入 .common 模式确保 AppKit 鼠标拖拽跟踪 (.eventTracking) 期间保持 120Hz 不中断。
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
        isFrameLoopActive = true
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        isFrameLoopActive = false
    }

    private func finishSettleImmediately() {
        kernel.forceFinishSettle()
        kernel.setHovered(itemID: nil, sectionCount: 0)
        stopDisplayLink()
        removeSessionMonitors()
        overlayController.dismiss()
        clearSessionContext()
        syncCursor()
        syncPublishedState()
    }

    // MARK: 瞬态子 NSPanel 浮出同步

    private func mountOverlayIfNeeded() {
        guard kernel.shouldMountOverlay,
              let renderState = kernel.floatingCardRenderState,
              let contentBuilder = floatingContentBuilder,
              let mapRect = containerToScreenRect else {
            return
        }
        let localRect = CGRect(origin: renderState.origin, size: renderState.size)
        overlayController.present(
            content: contentBuilder(),
            parentWindow: hostWindow,
            cardScreenRect: mapRect(localRect),
            horizontalPadding: activeFloatingHorizontalPadding,
            theme: activeTheme,
            colorScheme: activeColorScheme,
            renderState: renderState
        )
    }

    private func updateOverlayPositionAndVisuals() {
        guard overlayController.isMounted,
              let renderState = kernel.floatingCardRenderState,
              let mapRect = containerToScreenRect else {
            return
        }
        let localRect = CGRect(origin: renderState.origin, size: renderState.size)
        overlayController.update(
            cardScreenRect: mapRect(localRect),
            renderState: renderState
        )
    }

    // MARK: 光标栈平衡控制 (pointingHand / closedHand)

    private func syncCursor() {
        applyCursor(kernel.cursorState)
    }

    private func applyCursor(_ next: SubscriptionReorderCursorState) {
        guard next != appliedCursor else { return }
        if appliedCursor != .default {
            NSCursor.pop()
        }
        switch next {
        case .default:
            break
        case .pointingHand:
            NSCursor.pointingHand.push()
        case .closedHand:
            NSCursor.closedHand.push()
        }
        appliedCursor = next
    }

    // MARK: 瞬态会话事件监听 (Esc / 失焦 / 关窗 / 越出面板松手兜底，空闲零常驻)

    private func installSessionMonitors(for window: NSWindow?) {
        removeSessionMonitors()

        // Esc 仅取消当前拖拽并回弹，不关闭主看板。
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.kernel.phase == .arming || self.kernel.phase == .dragging else {
                    return false
                }
                self.endDrag(cancelled: true)
                return true
            }
            return consumed ? nil : event
        }

        // 本地拖拽与松手兜底：越出 380pt 面板边界后仍可顺畅跟踪指针并可靠结束。
        localPointerMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            let isMouseUp = event.type == .leftMouseUp
            MainActor.assumeIsolated {
                guard let self, self.kernel.phase == .arming || self.kernel.phase == .dragging else {
                    return
                }
                if isMouseUp {
                    self.endDrag(cancelled: false)
                } else if let mapPoint = self.screenToContainerPoint {
                    self.updatePointer(mapPoint(NSEvent.mouseLocation))
                }
            }
            return event
        }

        // 全局松手兜底：防止极快拖出应用区域后松手导致残留浮窗或抓手光标。
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.kernel.phase == .arming || self.kernel.phase == .dragging else {
                    return
                }
                self.endDrag(cancelled: false)
            }
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancel()
            }
        }

        if let window {
            windowCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.cancel()
                }
            }
        }
    }

    private func removeSessionMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localPointerMonitor {
            NSEvent.removeMonitor(localPointerMonitor)
            self.localPointerMonitor = nil
        }
        if let globalMouseUpMonitor {
            NSEvent.removeMonitor(globalMouseUpMonitor)
            self.globalMouseUpMonitor = nil
        }
        if let resignActiveObserver {
            NotificationCenter.default.removeObserver(resignActiveObserver)
            self.resignActiveObserver = nil
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
    }

    private func clearSessionContext() {
        hostWindow = nil
        activeFloatingHorizontalPadding = 0
        containerToScreenRect = nil
        screenToContainerPoint = nil
        floatingContentBuilder = nil
        onCommit = nil
    }

    private func syncPublishedState() {
        phase = kernel.phase
        activeAxis = kernel.phase == .idle ? nil : kernel.axis
        hoveredItemID = kernel.hoveredID
        draggedID = kernel.draggedID
        armingID = (kernel.phase == .arming && kernel.isArmVisuallyActive) ? kernel.draggedID : nil
        armingProgress = kernel.armProgress
        isArmCompleteHold = kernel.isArmCompleteHold
        armingScale = kernel.armingScale
        currentGap = kernel.currentGap
        insertionLine = kernel.insertionLineRenderState
        itemDisplacements = kernel.itemDisplacements
        hiddenLandedID = kernel.hiddenLandedID
        isOutsideCancel = kernel.isOutsideCancel
    }
}

// MARK: - 无畸变端帽中展插入线视图（纵/横双轴通用，零主题名分支）

/// 中心展开、端帽无畸变的拖拽落点插入线视图 (design/03 规则 34 · T53-3).
///
/// 端帽作为独立兄弟视图沿中心对称外滑并等比缩放 (`capUniformScale`)，
/// 彻底避免随主线 `scaleX`/`scaleY` 拉伸变形为椭圆；全部视觉参数取自 `theme.dragMotion`。
struct SubscriptionInsertionLineView: View {
    let state: SubscriptionInsertionLineRenderState
    /// 紧凑尺寸模式（供收起态迷你摘要条使用: 2pt 细条 + 5pt 端帽；标准模式 2.5pt 条 + 7pt 端帽）.
    var compact: Bool = false

    @Environment(\.theme) private var theme

    var body: some View {
        let drag = theme.dragMotion
        let barThickness: CGFloat = compact ? 2.0 : 2.5
        let capSize: CGFloat = compact ? 5.0 : 7.0
        let isVertical = state.axis == .vertical

        ZStack {
            // 1. 中心展开主线
            RoundedRectangle(cornerRadius: drag.insertionBarRadius, style: .continuous)
                .fill(drag.insertionBarStyle(axis: state.axis))
                .frame(
                    width: isVertical ? nil : barThickness,
                    height: isVertical ? barThickness : nil
                )
                .shadow(color: drag.insertionGlow, radius: 5, x: 0, y: 0)
                .scaleEffect(
                    x: isVertical ? CGFloat(state.expandScale) : 1.0,
                    y: isVertical ? 1.0 : CGFloat(state.expandScale),
                    anchor: .center
                )

            // 2. 两端独立等比端帽（随展开进度自中心滑向两侧，严格无畸变）
            capView(size: capSize, drag: drag)
                .scaleEffect(CGFloat(state.capUniformScale))
                .offset(
                    x: isVertical ? CGFloat(-state.capOffsetFromCenter) : 0,
                    y: isVertical ? 0 : CGFloat(-state.capOffsetFromCenter)
                )

            capView(size: capSize, drag: drag)
                .scaleEffect(CGFloat(state.capUniformScale))
                .offset(
                    x: isVertical ? CGFloat(state.capOffsetFromCenter) : 0,
                    y: isVertical ? 0 : CGFloat(state.capOffsetFromCenter)
                )
        }
        .opacity(state.opacity)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func capView(size: CGFloat, drag: DragMotionThemeSpec) -> some View {
        let ringSize = size + 4
        switch drag.insertionCapShape {
        case .square:
            let capShape = RoundedRectangle(cornerRadius: drag.insertionCapRadius, style: .continuous)
            let ringShape = RoundedRectangle(cornerRadius: drag.insertionCapRadius + 1, style: .continuous)
            ZStack {
                ringShape
                    .fill(drag.insertionCapRing)
                    .frame(width: ringSize, height: ringSize)
                    .shadow(color: drag.insertionCapGlow, radius: 4, x: 0, y: 0)
                capShape
                    .fill(drag.insertionCapFill)
                    .frame(width: size, height: size)
            }
        case .circle:
            ZStack {
                Circle()
                    .fill(drag.insertionCapRing)
                    .frame(width: ringSize, height: ringSize)
                    .shadow(color: drag.insertionCapGlow, radius: 4, x: 0, y: 0)
                Circle()
                    .fill(drag.insertionCapFill)
                    .frame(width: size, height: size)
            }
        }
    }
}

// MARK: - 长按蓄力顶部左→右满宽淡入淡出充能条（零主题名分支 · C283）

struct SubscriptionArmingProgressBar: View {
    let progress: Double
    var isCompleteHold: Bool = false

    @Environment(\.theme) private var theme

    var body: some View {
        let drag = theme.dragMotion
        let clamped = min(max(progress, 0), 1)
        let visualProgress: Double = isCompleteHold ? 1.0 : (clamped > 0 ? 0.04 + 0.96 * clamped : 0)
        let fade = SubscriptionReorderPolicy.armEdgeFadeFraction

        ZStack(alignment: .leading) {
            Rectangle()
                .fill(drag.armTrack)
                .frame(height: 2.5)

            Rectangle()
                .fill(drag.armBarStyle)
                .frame(height: 2.5)
                .brightness(isCompleteHold ? 0.22 : 0)
                .shadow(color: drag.armBarGlow, radius: isCompleteHold ? 6 : 4, x: 0, y: 0)
                .scaleEffect(x: CGFloat(visualProgress), y: 1, anchor: .leading)
        }
        .frame(height: 2.5)
        // 两端 12% 透明渐变羽化，消除圆角槽位与直线加载条之间的硬缺口.
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(0.25), location: fade * 0.45),
                    .init(color: .black, location: fade),
                    .init(color: .black, location: 1.0 - fade),
                    .init(color: .black.opacity(0.25), location: 1.0 - fade * 0.45),
                    .init(color: .clear, location: 1.0),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
        .opacity(clamped > 0 || isCompleteHold ? 1.0 : 0)
        .allowsHitTesting(false)
    }
}
