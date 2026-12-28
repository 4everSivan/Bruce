import AppKit
import SwiftUI
import XCTest
@testable import BruceApp
@testable import BruceAppCore
@testable import BruceGlassSurfaceCore
@testable import BruceOnboardingCore

/// 一个待渲染的画面。点击坐标以内容视图左上角为原点。
struct BaselineScene {
    enum Kind {
        case dashboard(DashboardLayoutMode, card: DashboardCardID, collapsed: Bool)
        case settings(SettingsCategory, height: CGFloat)
    }

    let name: String
    let kind: Kind
    var clicks: [CGPoint] = []

    static let all: [BaselineScene] = [
        .init(name: "dashboard-stack", kind: .dashboard(.stack, card: .usage, collapsed: false)),
        .init(name: "dashboard-collapsed", kind: .dashboard(.stack, card: .usage, collapsed: true)),
        .init(name: "dashboard-tab-usage", kind: .dashboard(.tabbed, card: .usage, collapsed: false)),
        .init(
            name: "dashboard-tab-subscription",
            kind: .dashboard(.tabbed, card: .subscription, collapsed: false)
        ),
        .init(
            name: "dashboard-tab-agent",
            kind: .dashboard(.tabbed, card: .hourly, collapsed: false),
            clicks: [CGPoint(x: 78, y: 76)]
        ),
        .init(name: "settings-general", kind: .settings(.general, height: 680)),
        .init(name: "settings-subscription", kind: .settings(.subscription, height: 680)),
        .init(
            name: "settings-addService", kind: .settings(.subscription, height: 680),
            clicks: [CGPoint(x: 270, y: 591)]
        ),
        .init(
            name: "settings-egress", kind: .settings(.subscription, height: 680),
            clicks: [CGPoint(x: 270, y: 638)]
        ),
        .init(name: "settings-agentUsage", kind: .settings(.agentUsage, height: 1_200)),
        .init(name: "settings-billing", kind: .settings(.modelPricing, height: 680)),
        .init(
            name: "settings-codingPlans", kind: .settings(.modelPricing, height: 680),
            clicks: [CGPoint(x: 798, y: 31)]
        ),
        .init(
            name: "settings-modelRates", kind: .settings(.modelPricing, height: 680),
            clicks: [CGPoint(x: 878, y: 31)]
        ),
        .init(name: "settings-requestLog", kind: .settings(.requestLog, height: 680)),
        .init(
            name: "settings-requestLog-providers", kind: .settings(.requestLog, height: 680),
            clicks: [CGPoint(x: 308, y: 211)]
        ),
        .init(
            name: "settings-requestLog-models", kind: .settings(.requestLog, height: 680),
            clicks: [CGPoint(x: 372, y: 211)]
        ),
        .init(name: "settings-maintenance", kind: .settings(.maintenance, height: 680)),
    ]
}

/// 把生产视图渲染成位图。窗口自报为 key 且带投影 (失焦时控件与玻璃外观不同),
/// 但只放在屏幕外, 不激活应用, 不抢用户焦点。
@MainActor
final class BaselineRenderer {
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
        // 不让系统把屏幕外的窗口移回可见区, 看板高度也不受屏幕尺寸限制。
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
            frameRect
        }
    }

    let scene: BaselineScene
    let window: NSWindow
    private let sample: BaselineSample
    private let backdrop: () -> NSColor?

    init(scene: BaselineScene, sample: BaselineSample) {
        self.scene = scene
        self.sample = sample
        let coordinator = sample.coordinator
        let model = sample.model
        switch scene.kind {
        case let .dashboard(layout, card, collapsed):
            model.setLayoutMode(layout)
            model.selectCard(card)
            for card in model.cardOrder where collapsed != model.isCardCollapsed(card) {
                model.toggleCardCollapsed(card)
            }
            let window = Self.makeWindow(style: .borderless, sample: sample)
            window.isOpaque = false
            window.backgroundColor = .clear
            let root = MenuBarDashboardView(
                hostWindow: window,
                openSettings: {},
                openSubscriptionSettings: {},
                terminateApplication: {},
                onContentSizeChange: { [weak window] size in window?.setContentSize(size) }
            )
            .environmentObject(model)
            .environmentObject(coordinator)
            let controller = DashboardGlassPanelController(
                rootView: MotionEnvironmentRoot(coordinator: coordinator, content: root),
                theme: coordinator.resolvedTheme,
                preferredColorScheme: coordinator.appearanceMode.colorScheme
            )
            window.contentViewController = controller
            window.hasShadow = controller.castsWindowShadow
            window.setContentSize(
                NSSize(width: DashboardPanelSizingPolicy.panelWidth, height: 900)
            )
            self.window = window
            // 系统玻璃由窗口服务器合成, 离屏位图取不到; 与外观切换快照一样以同主题实色垫底。
            backdrop = { controller.snapshotBackdrop }
        case let .settings(category, height):
            let window = Self.makeWindow(
                style: [.titled, .closable, .miniaturizable, .resizable], sample: sample
            )
            window.titlebarAppearsTransparent = true
            model.requestedSettingsCategory = category
            let root = SettingsView()
                .environmentObject(model)
                .environmentObject(coordinator)
                .environmentObject(sample.diagnostics)
                .environmentObject(sample.updates)
                .environmentObject(sample.pricingSync)
                .environmentObject(sample.billing)
            window.contentViewController = NSHostingController(
                rootView: MotionEnvironmentRoot(coordinator: coordinator, content: root)
            )
            window.setContentSize(
                NSSize(width: SettingsWindowMetrics.defaultContentWidth, height: height)
            )
            self.window = window
            backdrop = { nil }
        }
        window.orderBack(nil)
        window.becomeKey()
        window.becomeMain()
    }

    func click() {
        let height = window.contentView!.bounds.height
        for point in scene.clicks {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: point.x, y: height - point.y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1
                )!)
            }
        }
    }

    func close() {
        window.orderOut(nil)
        window.contentViewController = nil
        window.close()
    }

    func capture() -> BaselineImage {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        let image = BaselineImage(size: view.bounds.size)
        let content = Self.bitmap(view.bounds.size)
        view.cacheDisplay(in: view.bounds, to: content)
        image.draw { rect in
            if let color = backdrop() {
                color.setFill()
                rect.fill()
            }
            content.draw(in: rect)
        }
        return image
    }

    /// 请求日志页要等替身采集端答完, 其余画面不依赖外部进程。
    private var isLoaded: Bool {
        guard case .settings(.requestLog, _) = scene.kind else { return true }
        return sample.requestLogAnswered
    }

    /// 同一批画面同时布局, 一起等待。数据到齐后骨架屏至少再停留 0.5 秒,
    /// 等过这段时间且画面不再变化才点击或取图, 结果不受机器快慢影响。
    static func render(_ renderers: [BaselineRenderer]) -> [BaselineImage] {
        for _ in 0..<200 where !renderers.allSatisfy(\.isLoaded) { spin(0.05) }
        XCTAssertTrue(renderers.allSatisfy(\.isLoaded), "请求日志样例未载入")
        spin(0.8)
        let clicked = renderers.filter { !$0.scene.clicks.isEmpty }
        let before = settle(clicked)
        clicked.forEach { $0.click() }
        let images = settle(renderers)
        for (renderer, image) in zip(renderers, images) {
            guard let index = clicked.firstIndex(where: { $0 === renderer }) else { continue }
            XCTAssertNotEqual(before[index], image, "\(renderer.scene.name): 点击没有生效")
        }
        return images
    }

    private static func settle(_ renderers: [BaselineRenderer]) -> [BaselineImage] {
        spin(0.15)
        var last = renderers.map { $0.capture() }
        var repeats = 0
        for _ in 0..<40 where repeats < 1 {
            spin(0.15)
            let next = renderers.map { $0.capture() }
            repeats = next == last ? repeats + 1 : 0
            last = next
        }
        XCTAssertEqual(repeats, 1, "画面一直在变化, 无法作为基线")
        return last
    }

    private static func spin(_ seconds: Double) {
        let end = CFAbsoluteTimeGetCurrent() + seconds
        while CFAbsoluteTimeGetCurrent() < end {
            CFRunLoopRunInMode(.defaultMode, 0.02, false)
        }
    }

    private static func makeWindow(style: NSWindow.StyleMask, sample: BaselineSample) -> NSWindow {
        let window = KeyWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 400),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.hasShadow = true
        window.animationBehavior = .none
        // 与正式应用相同: 明暗由窗口外观驱动, preferredColorScheme 只影响 SwiftUI 环境。
        window.appearance = NSAppearance(
            named: sample.coordinator.appearanceMode == .dark ? .darkAqua : .aqua
        )
        return window
    }

    private static func bitmap(_ size: NSSize) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!.retagging(with: .sRGB)!
        rep.size = size
        return rep
    }
}
