import AppKit
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

/// 看板的 AppKit 承载层: 底面 (实色或系统玻璃) 与 SwiftUI 内容是兄弟视图, 内容不参与材质合成.
@MainActor
final class DashboardGlassPanelController: NSViewController {
    private let hostingController: NSHostingController<AnyView>
    private let rootView = DashboardGlassRootView()
    private var theme: ResolvedTheme
    /// 面板配色模式映射; nil 表示跟随系统, 由 effectiveAppearance 决定明暗.
    private var preferredColorScheme: ColorScheme?
    private var surfaceView: (any DashboardPanelSurfaceView)?
    private var appliedSurface: DashboardPanelSurface?
    /// 系统「降低透明度」等显示选项变更观察. nonisolated(unsafe) 仅为让
    /// nonisolated deinit 能注销观察者; 令牌本身只在主线程写入一次.
    nonisolated(unsafe) private var displayOptionsObserver: NSObjectProtocol?

    init<Content: View>(
        rootView: Content,
        theme: ResolvedTheme,
        preferredColorScheme: ColorScheme? = nil
    ) {
        self.hostingController = NSHostingController(rootView: AnyView(rootView))
        self.theme = theme
        self.preferredColorScheme = preferredColorScheme
        super.init(nibName: nil, bundle: nil)
        // C256: NSHostingController 作为子控制器纳入 AppKit 控制器树，
        // 保证生命周期与外观环境正确传递（此前仅 addSubview，违反嵌套契约）。
        addChild(hostingController)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DashboardGlassPanelController does not support NSCoder initialization")
    }

    deinit {
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
        }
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

    private var shape: DashboardThemeShape {
        DashboardThemePalette.palette(for: theme.interfaceStyle).shape
    }

    /// 面板圆角, 与 SwiftUI 根视图的裁切同源.
    var panelCornerRadius: CGFloat { shape.panelRadius }

    /// 面板窗口是否投影; 由 MenuBarStatusItemController 写到窗口属性.
    var castsWindowShadow: Bool { shape.castsWindowShadow }

    /// 玻璃无法离屏取像; 外观切换过渡取快照时用这个实色垫底. 实色面板返回 nil.
    var snapshotBackdrop: NSColor? {
        guard case .systemGlass = appliedSurface else { return nil }
        return NSColor(DashboardPanelSurfacePolicy.solidFill(
            style: theme.interfaceStyle, appearance: dashboardAppearance
        ))
    }

    /// 主题或配色模式变化时只更新底面, 不重建面板和 SwiftUI 状态.
    func updateSurface(theme: ResolvedTheme, preferredColorScheme: ColorScheme?) {
        self.theme = theme
        self.preferredColorScheme = preferredColorScheme
        guard isViewLoaded else { return }
        refreshSurface()
    }

    private func installHostingView() {
        let hostedView = hostingController.view
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        hostedView.wantsLayer = true
        hostedView.layer?.masksToBounds = true
        hostedView.layer?.backgroundColor = NSColor.clear.cgColor
        view.addSubview(hostedView)
        // C148: 宿主视图四边贴合窗口 (不再用显式高度约束). 面板高度由控制器
        // 唯一驱动, 窗口 frame 每帧变化时宿主视图随之重排 —— 底栏因此贴着窗口
        // 下边缘同步移动, 不会出现「底栏先跳到位、窗口边缘随后追赶」的错位.
        // 摘掉 `fixedSize` 后 SwiftUI 内容按窗口高度布局, 视口过短时向下溢出、
        // 由根视图裁切, 不存在内容被强制平移 (C147 的 Header 顶出问题).
        pinToEdges(hostedView)
    }

    /// C274: 底面种类不变时只原地更新颜色与圆角; 种类改变 (实色与玻璃互换) 时只换底面视图.
    /// 两种情况都不拆装 hostingController.view, 避免滚位抖动或遮盖顶层渐变过渡覆层.
    private func refreshSurface() {
        let surface = DashboardPanelSurfacePolicy.resolve(
            style: theme.interfaceStyle,
            appearance: dashboardAppearance,
            supportsSystemGlass: Self.supportsSystemGlass,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        )
        rootView.layer?.cornerRadius = panelCornerRadius
        // 玻璃也必须裁切: 面板获得键盘焦点后, 系统玻璃会在圆角之外再画一圈柔光并填满窗口四角,
        // 窗口投影按内容轮廓计算, 不裁掉就会在圆角外露出一圈直角边框.
        rootView.layer?.masksToBounds = true
        hostingController.view.layer?.cornerRadius = panelCornerRadius

        if let surfaceView, surfaceView.apply(surface, cornerRadius: panelCornerRadius) {
            appliedSurface = surface
            return
        }
        surfaceView?.removeFromSuperview()
        let nextView = Self.makeSurfaceView(for: surface)
        nextView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(nextView, positioned: .below, relativeTo: hostingController.view)
        pinToEdges(nextView)
        nextView.apply(surface, cornerRadius: panelCornerRadius)
        surfaceView = nextView
        appliedSurface = surface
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
    ) -> any DashboardPanelSurfaceView {
        if surface.isSystemGlass, #available(macOS 26.0, *) {
            return DashboardSystemGlassSurfaceView()
        }
        return DashboardSolidSurfaceView()
    }

    /// 明暗判定: 显式配色模式 (light/dark) 优先, 跟随系统 (nil) 时读 effectiveAppearance.
    /// 不用 effectiveAppearance 作为唯一来源: 启动时 install 先于 applyAppearance 执行,
    /// 首次 viewDidLoad 时 NSApp.appearance 尚未设置深色, 会误判为浅色导致深色通透首帧白闪.
    private var dashboardAppearance: DashboardAppearance {
        if let preferredColorScheme {
            return preferredColorScheme == .dark ? .dark : .light
        }
        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark ? .dark : .light
    }
}

private final class DashboardGlassRootView: NSView {
    var onEffectiveAppearanceChange: (() -> Void)?

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onEffectiveAppearanceChange?()
    }
}

// MARK: - 底面视图

extension NSColor {
    convenience init(_ token: DashboardColorToken) {
        self.init(srgbRed: token.red, green: token.green, blue: token.blue, alpha: token.alpha)
    }
}

private extension DashboardPanelSurface {
    var isSystemGlass: Bool {
        if case .systemGlass = self { true } else { false }
    }
}

@MainActor
private protocol DashboardPanelSurfaceView: NSView {
    /// 原地应用底面取值; 不支持该种底面时返回 false, 由调用方换视图.
    @discardableResult
    func apply(_ surface: DashboardPanelSurface, cornerRadius: CGFloat) -> Bool
}

private final class DashboardSolidSurfaceView: NSView, DashboardPanelSurfaceView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DashboardSolidSurfaceView does not support NSCoder initialization")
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

/// 整块面板一层系统玻璃 + 中性衬底 (macOS 26+).
@available(macOS 26.0, *)
private final class DashboardSystemGlassSurfaceView: NSView, DashboardPanelSurfaceView {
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
        fatalError("DashboardSystemGlassSurfaceView does not support NSCoder initialization")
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
