import AppKit
import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 状态预警非激活无焦点浮层 Panel

/// 轻量非激活无焦点状态预警 Panel (design/03 §14 & §33 · C292).
///
/// 绝不抢占当前 IDE / 终端焦点; 阴影与底面材质随当前主题切换
/// (Nothing 无阴影纯色, 原生支持 macOS 26+ 系统玻璃 + 窗口阴影, 石墨/松绿实色 + 窗口阴影).
final class QuotaAlertBubblePanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - 气泡控制器

@MainActor
final class QuotaAlertBubbleController {
    private var panel: QuotaAlertBubblePanel?
    private var surfaceController: QuotaAlertBubbleSurfaceController?
    private var dismissTimer: Timer?
    private var isMouseHovering = false
    private var motionSuppressed = false
    /// 显隐动画代际令牌, 防止旧 hide 回调在重新 show 后误将新气泡 orderOut.
    private var transitionGeneration: UInt64 = 0
    /// 当前展示项、主题与配色; 相同配置再次 show 时只续期, 不重建视图/重播动画 (T30).
    private var currentItems: [StatusBubbleAlertItem] = []
    private var currentTheme: ResolvedTheme = .nothing
    private var currentColorScheme: ColorScheme?

    /// 外部回调: 点击气泡主体打开主看板 (额度告警)
    var onOpenDashboard: (() -> Void)?

    /// 外部回调: 点击出口异常条目跳转设置中心 (出口IP检查)
    var onOpenSettings: (() -> Void)?

    init() {}

    /// 显示通用状态预警气泡 (支持额度超限与网络出口阻断多态, 接入四套主题与柔落微浮动画)
    func show(
        items: [StatusBubbleAlertItem],
        theme: ResolvedTheme = .nothing,
        colorScheme: ColorScheme? = nil,
        motionSuppressed: Bool = false,
        relativeTo button: NSStatusBarButton?
    ) {
        guard !items.isEmpty else { return }

        self.motionSuppressed = motionSuppressed

        if let panel, panel.isVisible,
           currentItems == items,
           currentTheme == theme,
           currentColorScheme == colorScheme {
            dismissTimer?.invalidate()
            scheduleDismiss(after: QuotaAlertBubbleMotion.autoDismissDuration)
            return
        }

        transitionGeneration &+= 1
        let activeGeneration = transitionGeneration
        currentItems = items
        currentTheme = theme
        currentColorScheme = colorScheme

        dismissTimer?.invalidate()
        dismissTimer = nil
        isMouseHovering = false

        let bubblePanel = panel ?? QuotaAlertBubblePanel()
        self.panel = bubblePanel
        applyWindowAppearance(colorScheme, to: bubblePanel)

        let rootView = QuotaAlertBubbleView(
            items: items,
            rendersBackdrop: false,
            onOpenDashboard: { [weak self] in
                self?.hide(animated: false)
                self?.onOpenDashboard?()
            },
            onOpenSettings: { [weak self] in
                self?.hide(animated: false)
                self?.onOpenSettings?()
            },
            onClose: { [weak self] in
                self?.hide(animated: true)
            },
            onHoverChange: { [weak self] isHovered in
                self?.handleHoverChange(isHovered)
            }
        )
        .environment(\.BruceResolvedTheme, theme)
        .environment(\.motionSuppressed, motionSuppressed)
        .preferredColorScheme(colorScheme)

        let controller = QuotaAlertBubbleSurfaceController(
            rootView: rootView,
            theme: theme,
            preferredColorScheme: colorScheme
        )
        surfaceController = controller
        bubblePanel.contentViewController = controller

        let fittingSize = controller.fittingContentSize
        let targetSize = CGSize(
            width: max(QuotaAlertBubbleLayout.width, fittingSize.width),
            height: max(QuotaAlertBubbleLayout.minHeight, fittingSize.height)
        )

        let screen = button?.window?.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? .zero
        let screenFrame = screen?.frame ?? visibleFrame
        let anchorRect = button.flatMap { btn -> CGRect? in
            guard let window = btn.window else { return nil }
            return window.convertToScreen(btn.convert(btn.bounds, to: nil))
        }
        let placement = QuotaAlertBubblePlacementResolver.resolve(
            anchorRect: anchorRect,
            bubbleSize: targetSize,
            visibleFrame: visibleFrame,
            screenFrame: screenFrame
        )
        let finalFrame = CGRect(origin: placement.origin, size: targetSize)

        bubblePanel.hasShadow = controller.castsWindowShadow
        bubblePanel.backgroundColor = .clear
        bubblePanel.invalidateShadow()

        if QuotaAlertBubbleMotion.allowsMotion(motionSuppressed: motionSuppressed) {
            let startOrigin = QuotaAlertBubblePlacementResolver.enterStartOrigin(for: placement.origin)
            let startFrame = CGRect(origin: startOrigin, size: targetSize)
            bubblePanel.setFrame(startFrame, display: false)
            bubblePanel.alphaValue = 0.0
            bubblePanel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup({ context in
                context.duration = QuotaAlertBubbleMotion.enterDuration
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                bubblePanel.animator().setFrame(finalFrame, display: true)
                bubblePanel.animator().alphaValue = 1.0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.transitionGeneration == activeGeneration else { return }
                    bubblePanel.alphaValue = 1.0
                    bubblePanel.invalidateShadow()
                }
            })
        } else {
            bubblePanel.setFrame(finalFrame, display: true)
            bubblePanel.alphaValue = 1.0
            bubblePanel.orderFrontRegardless()
        }

        scheduleDismiss(after: QuotaAlertBubbleMotion.autoDismissDuration)
    }

    /// 便利方法: 兼容旧版仅传额度预警
    func show(
        alerts: [QuotaAlert],
        theme: ResolvedTheme = .nothing,
        colorScheme: ColorScheme? = nil,
        motionSuppressed: Bool = false,
        relativeTo button: NSStatusBarButton?
    ) {
        show(
            items: alerts.map { .quota($0) },
            theme: theme,
            colorScheme: colorScheme,
            motionSuppressed: motionSuppressed,
            relativeTo: button
        )
    }

    /// 隐藏气泡 (完成后卸载内容控制器, 保证 1s 读秒 Timer 立即销毁 · C044)
    func hide(animated: Bool = true) {
        dismissTimer?.invalidate()
        dismissTimer = nil
        isMouseHovering = false
        currentItems = []

        guard let panel else { return }
        transitionGeneration &+= 1
        let hideGeneration = transitionGeneration

        guard panel.isVisible else {
            detachContent(from: panel)
            return
        }

        let shouldAnimate = animated
            && QuotaAlertBubbleMotion.allowsMotion(motionSuppressed: motionSuppressed)

        if shouldAnimate {
            let exitOrigin = QuotaAlertBubblePlacementResolver.exitEndOrigin(for: panel.frame.origin)
            let exitFrame = CGRect(origin: exitOrigin, size: panel.frame.size)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = QuotaAlertBubbleMotion.exitDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().setFrame(exitFrame, display: true)
                panel.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.transitionGeneration == hideGeneration else { return }
                    panel.orderOut(nil)
                    panel.alphaValue = 1.0
                    self.detachContent(from: panel)
                }
            })
        } else {
            panel.orderOut(nil)
            panel.alphaValue = 1.0
            detachContent(from: panel)
        }
    }

    private func detachContent(from panel: QuotaAlertBubblePanel) {
        panel.contentViewController = nil
        surfaceController = nil
    }

    private func applyWindowAppearance(_ colorScheme: ColorScheme?, to panel: NSPanel) {
        switch colorScheme {
        case .dark:
            panel.appearance = NSAppearance(named: .darkAqua)
        case .light:
            panel.appearance = NSAppearance(named: .aqua)
        case nil:
            panel.appearance = nil
        @unknown default:
            panel.appearance = nil
        }
    }

    private func handleHoverChange(_ isHovered: Bool) {
        isMouseHovering = isHovered
        if isHovered {
            dismissTimer?.invalidate()
            dismissTimer = nil
            panel?.alphaValue = 1.0
        } else {
            scheduleDismiss(after: QuotaAlertBubbleMotion.hoverExitDismissDuration)
        }
    }

    private func scheduleDismiss(after interval: TimeInterval) {
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isMouseHovering else { return }
                self.hide(animated: true)
            }
        }
    }
}

// MARK: - 预警气泡 AppKit 底面宿主 (实色 / macOS 26+ 系统玻璃)

/// 预警气泡的 AppKit 承载控制器: 底面视图与 SwiftUI 内容为兄弟层,
/// 避免系统玻璃对文字与徽章做二次离屏合成 (与 DashboardGlassPanelController 同源架构).
@MainActor
private final class QuotaAlertBubbleSurfaceController: NSViewController {
    private let hostingController: NSHostingController<AnyView>
    private let rootView = QuotaAlertBubbleRootView()
    private let theme: ResolvedTheme
    private let preferredColorScheme: ColorScheme?
    private var surfaceView: (any AlertBubbleSurfaceView)?
    nonisolated(unsafe) private var displayOptionsObserver: NSObjectProtocol?

    init<Content: View>(
        rootView: Content,
        theme: ResolvedTheme,
        preferredColorScheme: ColorScheme?
    ) {
        self.hostingController = NSHostingController(rootView: AnyView(rootView))
        self.theme = theme
        self.preferredColorScheme = preferredColorScheme
        super.init(nibName: nil, bundle: nil)
        addChild(hostingController)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("QuotaAlertBubbleSurfaceController does not support NSCoder initialization")
    }

    deinit {
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
        }
    }

    private var shape: DashboardThemeShape {
        DashboardThemePalette.palette(for: theme.interfaceStyle).shape
    }

    var cornerRadius: CGFloat { CGFloat(shape.alertBubbleRadius) }
    var castsWindowShadow: Bool { shape.castsWindowShadow }

    var fittingContentSize: CGSize {
        _ = view
        let measured = hostingController.sizeThatFits(
            in: CGSize(
                width: QuotaAlertBubbleLayout.width,
                height: CGFloat.greatestFiniteMagnitude
            )
        )
        if measured.width > 0, measured.height > 0 {
            return measured
        }
        return hostingController.view.fittingSize
    }

    override func loadView() {
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.clear.cgColor
        rootView.onEffectiveAppearanceChange = { [weak self] in
            self?.refreshSurface()
        }
        view = rootView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHostingView()
        refreshSurface()
        displayOptionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSurface() }
        }
    }

    private func installHostingView() {
        let hostedView = hostingController.view
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        hostedView.wantsLayer = true
        hostedView.layer?.masksToBounds = true
        hostedView.layer?.backgroundColor = NSColor.clear.cgColor
        view.addSubview(hostedView)
        pinToEdges(hostedView)
    }

    private func refreshSurface() {
        let surface = DashboardPanelSurfacePolicy.resolveAlertBubble(
            style: theme.interfaceStyle,
            appearance: resolvedAppearance,
            supportsSystemGlass: Self.supportsSystemGlass,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        )
        rootView.layer?.cornerRadius = cornerRadius
        rootView.layer?.masksToBounds = true
        hostingController.view.layer?.cornerRadius = cornerRadius

        if let surfaceView, surfaceView.apply(surface, cornerRadius: cornerRadius) {
            return
        }
        surfaceView?.removeFromSuperview()
        let nextView = Self.makeSurfaceView(for: surface)
        nextView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(nextView, positioned: .below, relativeTo: hostingController.view)
        pinToEdges(nextView)
        nextView.apply(surface, cornerRadius: cornerRadius)
        surfaceView = nextView
    }

    private func pinToEdges(_ subview: NSView) {
        NSLayoutConstraint.activate([
            subview.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            subview.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            subview.topAnchor.constraint(equalTo: view.topAnchor),
            subview.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private static var supportsSystemGlass: Bool {
        if #available(macOS 26.0, *) { true } else { false }
    }

    private static func makeSurfaceView(
        for surface: DashboardPanelSurface
    ) -> any AlertBubbleSurfaceView {
        if case .systemGlass = surface, #available(macOS 26.0, *) {
            return QuotaAlertSystemGlassSurfaceView()
        }
        return QuotaAlertSolidSurfaceView()
    }

    private var resolvedAppearance: DashboardAppearance {
        if let preferredColorScheme {
            return preferredColorScheme == .dark ? .dark : .light
        }
        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark ? .dark : .light
    }
}

private final class QuotaAlertBubbleRootView: NSView {
    var onEffectiveAppearanceChange: (() -> Void)?

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onEffectiveAppearanceChange?()
    }
}

@MainActor
private protocol AlertBubbleSurfaceView: NSView {
    @discardableResult
    func apply(_ surface: DashboardPanelSurface, cornerRadius: CGFloat) -> Bool
}

private final class QuotaAlertSolidSurfaceView: NSView, AlertBubbleSurfaceView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("QuotaAlertSolidSurfaceView does not support NSCoder initialization")
    }

    func apply(_ surface: DashboardPanelSurface, cornerRadius: CGFloat) -> Bool {
        guard case let .solid(color) = surface else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = NSColor(color).cgColor
        layer?.cornerRadius = cornerRadius
        CATransaction.commit()
        return true
    }

    override var isOpaque: Bool { false }
}

@available(macOS 26.0, *)
private final class QuotaAlertSystemGlassSurfaceView: NSView, AlertBubbleSurfaceView {
    private let glassView = NSGlassEffectView()
    private let tintView = NSView()

    init() {
        super.init(frame: .zero)
        tintView.wantsLayer = true
        glassView.contentView = tintView
        glassView.autoresizingMask = [.width, .height]
        addSubview(glassView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("QuotaAlertSystemGlassSurfaceView does not support NSCoder initialization")
    }

    func apply(_ surface: DashboardPanelSurface, cornerRadius: CGFloat) -> Bool {
        guard case let .systemGlass(tint) = surface else { return false }
        glassView.cornerRadius = cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintView.layer?.backgroundColor = NSColor(tint).cgColor
        tintView.layer?.cornerRadius = cornerRadius
        CATransaction.commit()
        return true
    }
}
