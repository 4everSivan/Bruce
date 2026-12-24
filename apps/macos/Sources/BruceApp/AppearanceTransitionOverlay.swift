import AppKit
import BruceAppCore
import BruceOnboardingCore
import QuartzCore
import SwiftUI

/// 可参与浅色/深色模式渐变过渡的应用窗口宿主协议 (C274).
///
/// 显式登记受管窗口 (看板面板 / 设置窗口 / 欢迎向导), 避免遍历 `NSApp.windows`
/// 时误触 `NSStatusBarWindow`、系统弹窗或私有工具窗口.
@MainActor
protocol AppearanceTransitionHost: AnyObject {
    var transitionWindow: NSWindow? { get }
    var transitionContainerView: NSView? { get }
    var transitionCornerRadius: CGFloat { get }
    /// 窗口底面无法离屏取像 (系统玻璃) 时, 快照用来垫底的实色; 其余情况为 nil.
    var transitionBackdrop: NSColor? { get }
}

extension AppearanceTransitionHost {
    var transitionBackdrop: NSColor? { nil }
}

/// 轻量 AppKit 容器控制器: 为设置窗口与欢迎向导包裹 `NSHostingController`,
/// 使过渡覆层作为兄弟视图安全叠加在 `NSHostingView` 之上, 不侵入 SwiftUI 内部子视图管理.
@MainActor
final class AppearanceTransitionHostController<Content: View>: NSViewController, AppearanceTransitionHost {
    private let hostingController: NSHostingController<Content>
    private let containerView = NSView()

    init(rootView: Content) {
        self.hostingController = NSHostingController(rootView: rootView)
        super.init(nibName: nil, bundle: nil)
        addChild(hostingController)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AppearanceTransitionHostController does not support NSCoder initialization")
    }

    override func loadView() {
        containerView.wantsLayer = true
        view = containerView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let hostedView = hostingController.view
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(hostedView)
        NSLayoutConstraint.activate([
            hostedView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            hostedView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            hostedView.topAnchor.constraint(equalTo: containerView.topAnchor),
            hostedView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])
    }

    var transitionWindow: NSWindow? {
        isViewLoaded ? view.window : nil
    }

    var transitionContainerView: NSView? {
        isViewLoaded ? view : nil
    }

    var transitionCornerRadius: CGFloat { 0 }
}

/// 承载旧外观快照与自上而下 smoothstep `CAGradientLayer` 遮罩的 GPU 过渡覆层.
///
/// 采用 layer-hosting 视图 + 独立子层 `snapshotLayer`:
/// - `snapshotLayer` 保持默认未翻转 Core Animation 坐标 (`y = 0` 底边, `y = H` 顶边),
///   无论父容器 `isFlipped` 为 true (看板) 或 false (设置/欢迎) 均严格自上而下扫过;
/// - `hitTest` 恒返回 nil, 过渡期间完全透传点击、连击与滚轮事件.
@MainActor
private final class AppearanceTransitionOverlayView: NSView {
    let transitionID = UUID()
    private let snapshotLogicalSize: CGSize
    private let snapshotLayer = CALayer()
    private let maskLayer = CAGradientLayer()
    private var hasStartedSweep = false
    private var hasCompleted = false
    var onInvalidatedByResize: (() -> Void)?

    /// 是否已进入实际 GPU 扫过阶段 (未进入表示仍在 18ms 首帧提交缓冲内, 画面仍为 100% 旧外观).
    var isSweeping: Bool {
        hasStartedSweep && !hasCompleted
    }

    override var isFlipped: Bool { false }

    /// 过渡覆层只负责视觉合成, 不拦截任何鼠标或触控板交互.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init?(
        frame: NSRect,
        snapshot: CGImage,
        scale: CGFloat,
        cornerRadius: CGFloat
    ) {
        guard let maskLayout = AppearanceTransitionPolicy.maskLayout(
            hostHeight: Double(frame.height)
        ) else {
            return nil
        }
        self.snapshotLogicalSize = frame.size
        super.init(frame: frame)

        // 先挂 layer 再设 wantsLayer = true (AppKit layer-hosting 契约),
        // 防止 AppKit 接管并清空 backing layer.contents.
        let rootLayer = CALayer()
        rootLayer.masksToBounds = true
        rootLayer.cornerRadius = cornerRadius
        rootLayer.cornerCurve = .continuous
        rootLayer.zPosition = 10_000
        self.layer = rootLayer
        self.wantsLayer = true
        self.autoresizingMask = [.width, .height]

        snapshotLayer.frame = CGRect(origin: .zero, size: frame.size)
        snapshotLayer.contents = snapshot
        snapshotLayer.contentsScale = max(scale, 1.0)
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.masksToBounds = true
        snapshotLayer.cornerRadius = cornerRadius
        snapshotLayer.cornerCurve = .continuous

        let stops = AppearanceTransitionPolicy.gradientStops()
        maskLayer.colors = stops.map {
            NSColor(white: 1.0, alpha: CGFloat($0.alpha)).cgColor
        }
        maskLayer.locations = stops.map { NSNumber(value: $0.location) }
        maskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        maskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        maskLayer.bounds = CGRect(
            x: 0,
            y: 0,
            width: frame.width,
            height: CGFloat(maskLayout.maskHeight)
        )
        maskLayer.position = CGPoint(
            x: frame.width / 2.0,
            y: CGFloat(maskLayout.startPositionY)
        )

        snapshotLayer.mask = maskLayer
        rootLayer.addSublayer(snapshotLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AppearanceTransitionOverlayView does not support NSCoder initialization")
    }

    override func layout() {
        super.layout()
        // 过渡期间若用户手动拖拽缩放窗口, 直接撤销覆层, 避免旧快照被非等比拉伸.
        if abs(bounds.width - snapshotLogicalSize.width) > 1.0
            || abs(bounds.height - snapshotLogicalSize.height) > 1.0 {
            onInvalidatedByResize?()
        }
    }

    /// 在底层新外观提交完成后, 启动单条 GPU `position.y` 渐变扫过动画.
    func startSweep(completion: @escaping @Sendable @MainActor () -> Void) {
        guard !hasStartedSweep,
              !hasCompleted,
              let maskLayout = AppearanceTransitionPolicy.maskLayout(
                  hostHeight: Double(snapshotLogicalSize.height)
              ) else {
            return
        }
        hasStartedSweep = true

        let startY = CGFloat(maskLayout.startPositionY)
        let endY = CGFloat(maskLayout.endPositionY)
        let (c1x, c1y, c2x, c2y) = AppearanceTransitionPolicy.timingControlPoints

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self, !self.hasCompleted else { return }
                self.hasCompleted = true
                completion()
            }
        }

        // 先以无隐式动画将模型层落到终值, 再附加显式动画, 彻底避免结束瞬间回闪.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.position = CGPoint(x: snapshotLogicalSize.width / 2.0, y: endY)
        CATransaction.commit()

        let sweep = CABasicAnimation(keyPath: "position.y")
        sweep.fromValue = startY
        sweep.toValue = endY
        sweep.duration = AppearanceTransitionPolicy.duration
        sweep.timingFunction = CAMediaTimingFunction(
            controlPoints: Float(c1x),
            Float(c1y),
            Float(c2x),
            Float(c2y)
        )
        sweep.isRemovedOnCompletion = true
        maskLayer.add(sweep, forKey: "bruce.appearanceTopToBottomSweep")

        CATransaction.commit()
    }

    func invalidate() {
        hasCompleted = true
        onInvalidatedByResize = nil
        maskLayer.removeAllAnimations()
        removeFromSuperview()
    }
}

/// 协调应用级外观 (`NSApp.appearance`) 切换与各可见窗口的自上而下渐变过渡 (C274).
@MainActor
final class AppearanceTransitionCoordinator {
    private struct WeakHostBox {
        weak var host: (any AppearanceTransitionHost)?
    }

    private struct ActiveTransition {
        let id: UUID
        let originPolarity: AppearancePolarity
        let overlay: AppearanceTransitionOverlayView
        var sweepWorkItem: DispatchWorkItem?
    }

    private struct CapturedHost {
        let hostKey: ObjectIdentifier
        let host: any AppearanceTransitionHost
        let window: NSWindow
        let container: NSView
        let oldPolarity: AppearancePolarity
        let pendingOriginPolarity: AppearancePolarity?
        let snapshot: CGImage
        let scale: CGFloat
    }

    private var registeredHosts: [WeakHostBox] = []
    private var activeTransitions: [ObjectIdentifier: ActiveTransition] = [:]

    func register(host: any AppearanceTransitionHost) {
        pruneDeallocatedHosts()
        let key = ObjectIdentifier(host)
        guard !registeredHosts.contains(where: { $0.host.map(ObjectIdentifier.init) == key }) else {
            return
        }
        registeredHosts.append(WeakHostBox(host: host))
    }

    /// 应用外观偏好; 仅在 `animated == true`、全局未抑制动效且窗口明暗极性确实变化时播放过渡.
    func applyAppearance(
        _ mode: AppearancePreference,
        motionSuppressed: Bool,
        animated: Bool
    ) {
        pruneDeallocatedHosts()
        let targetAppearance = Self.nsAppearance(for: mode)

        guard animated, !motionSuppressed else {
            cancelAllTransitions()
            NSApp.appearance = targetAppearance
            return
        }

        // 1. 变更 NSApp.appearance 前截取各可见受管窗口的旧外观 Retina 快照.
        var captured: [CapturedHost] = []
        for box in registeredHosts {
            guard let host = box.host,
                  let window = host.transitionWindow,
                  let container = host.transitionContainerView,
                  window.isVisible,
                  !window.isMiniaturized,
                  container.bounds.width > 0,
                  container.bounds.height > 0 else {
                continue
            }
            let hostKey = ObjectIdentifier(host)
            let scale = max(window.backingScaleFactor, 1.0)
            let oldPolarity = Self.effectivePolarity(of: window)
            let existing = activeTransitions[hostKey]
            // 若旧过渡仍在 18ms 缓冲期内未开始扫过, 画面仍 100% 展示旧外观 (existing.originPolarity);
            // 若目标极性恰好回到该旧外观, 稍后直接撤销覆层即可, 无需做无意义的同色扫过.
            let pendingOriginPolarity: AppearancePolarity? =
                (existing != nil && existing?.overlay.isSweeping == false)
                ? existing?.originPolarity
                : nil
            let preferPresentation = existing?.overlay.isSweeping == true
            guard let snapshot = Self.captureSnapshot(
                of: container,
                scale: scale,
                backdrop: host.transitionBackdrop,
                preferPresentationLayer: preferPresentation
            ) else {
                continue
            }
            captured.append(CapturedHost(
                hostKey: hostKey,
                host: host,
                window: window,
                container: container,
                oldPolarity: oldPolarity,
                pendingOriginPolarity: pendingOriginPolarity,
                snapshot: snapshot,
                scale: scale
            ))
        }

        // 2. 立即切换应用外观 (AppKit 同步刷新各窗口 effectiveAppearance).
        NSApp.appearance = targetAppearance

        // 3. 逐窗复核有效明暗极性是否翻转: 同极性切换不挂载覆层, 零冗余开销.
        for item in captured {
            let newPolarity = Self.effectivePolarity(of: item.window)
            cancelTransition(forKey: item.hostKey)

            if let pendingOrigin = item.pendingOriginPolarity, pendingOrigin == newPolarity {
                continue
            }

            guard AppearanceTransitionPolicy.shouldPlayTransition(
                from: item.oldPolarity,
                to: newPolarity,
                windowVisible: item.window.isVisible,
                windowMiniaturized: item.window.isMiniaturized,
                motionSuppressed: motionSuppressed
            ) else {
                continue
            }

            guard let overlay = AppearanceTransitionOverlayView(
                frame: item.container.bounds,
                snapshot: item.snapshot,
                scale: item.scale,
                cornerRadius: item.host.transitionCornerRadius
            ) else {
                continue
            }

            let transitionID = overlay.transitionID
            let hostKey = item.hostKey
            overlay.onInvalidatedByResize = { [weak self] in
                self?.finishTransition(id: transitionID, forKey: hostKey)
            }
            item.container.addSubview(overlay, positioned: .above, relativeTo: nil)

            let workItem = DispatchWorkItem { [weak self, weak overlay] in
                guard let self,
                      let overlay,
                      self.activeTransitions[hostKey]?.id == transitionID else {
                    return
                }
                overlay.startSweep { [weak self] in
                    self?.finishTransition(id: transitionID, forKey: hostKey)
                }
            }
            activeTransitions[hostKey] = ActiveTransition(
                id: transitionID,
                originPolarity: item.oldPolarity,
                overlay: overlay,
                sweepWorkItem: workItem
            )
            DispatchQueue.main.asyncAfter(
                deadline: .now() + AppearanceTransitionPolicy.commitDelay,
                execute: workItem
            )
        }
    }

    func cancelTransition(for host: any AppearanceTransitionHost) {
        cancelTransition(forKey: ObjectIdentifier(host))
    }

    func cancelAllTransitions() {
        let keys = Array(activeTransitions.keys)
        for key in keys {
            cancelTransition(forKey: key)
        }
    }

    private func finishTransition(id: UUID, forKey hostKey: ObjectIdentifier) {
        guard let active = activeTransitions[hostKey], active.id == id else { return }
        active.sweepWorkItem?.cancel()
        active.overlay.invalidate()
        activeTransitions.removeValue(forKey: hostKey)
    }

    private func cancelTransition(forKey hostKey: ObjectIdentifier) {
        guard let active = activeTransitions.removeValue(forKey: hostKey) else { return }
        active.sweepWorkItem?.cancel()
        active.overlay.invalidate()
    }

    private func pruneDeallocatedHosts() {
        registeredHosts.removeAll { $0.host == nil }
    }

    private static func nsAppearance(for mode: AppearancePreference) -> NSAppearance? {
        switch mode {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }

    private static func effectivePolarity(of window: NSWindow) -> AppearancePolarity {
        let isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark ? .dark : .light
    }

    /// 截取窗口容器离屏快照 (纯进程内绘制, 绝不触发系统录屏权限弹窗).
    /// 连击打断旧过渡时优先从 `presentation()` 图层捕获当前半途合成画面,
    /// 常规态直接使用 `cacheDisplay` 以完整保留 SwiftUI + AppKit + 热力图 CALayer 像素.
    /// `backdrop` 非 nil 时先铺这层实色: 否则旧外观的半透明卡片会与新外观叠成重影.
    private static func captureSnapshot(
        of view: NSView,
        scale: CGFloat,
        backdrop: NSColor?,
        preferPresentationLayer: Bool
    ) -> CGImage? {
        let image = captureContent(
            of: view, scale: scale, preferPresentationLayer: preferPresentationLayer
        )
        guard let image, let backdrop else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.setFillColor(backdrop.cgColor)
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    private static func captureContent(
        of view: NSView,
        scale: CGFloat,
        preferPresentationLayer: Bool
    ) -> CGImage? {
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        if preferPresentationLayer,
           let rootLayer = view.layer,
           let presentationLayer = rootLayer.presentation(),
           let image = renderLayer(
               presentationLayer,
               size: bounds.size,
               scale: scale,
               isGeometryFlipped: rootLayer.isGeometryFlipped
           ) {
            return image
        }

        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            return nil
        }
        view.cacheDisplay(in: bounds, to: rep)
        return rep.cgImage
    }

    private static func renderLayer(
        _ layer: CALayer,
        size: CGSize,
        scale: CGFloat,
        isGeometryFlipped: Bool
    ) -> CGImage? {
        let pixelWidth = Int((size.width * scale).rounded())
        let pixelHeight = Int((size.height * scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: pixelWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.scaleBy(x: scale, y: scale)
        if isGeometryFlipped {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        layer.render(in: context)
        return context.makeImage()
    }
}
