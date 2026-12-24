import AppKit
import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 瞬态无焦点浮出子 NSPanel (design/03 规则 34 · T53-3)

/// 独立于主面板裁切的瞬态无焦点子窗口。
///
/// 与 T50 原生玻璃根视图 `masksToBounds = true` 正交：
/// - 绝不关闭主面板圆角裁切，避免系统玻璃焦点直角边框回归；
/// - `ignoresMouseEvents = true`、`canBecomeKey == false`、`canBecomeMain == false`，
///   浮出与拖动全程不拦截鼠标也不抢占键盘焦点；
/// - `level = .statusBar + 1`，通过 `parentWindow.addChildWindow(..., ordered: .above)`
///   仅在拖动与落位期间挂载，空闲/隐藏/取消立即卸载销毁。
private final class SubscriptionDragOverlayPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        ignoresMouseEvents = true
        backgroundColor = .clear
        isOpaque = false
        // 阴影由浮出卡片内预渲染阴影层 GPU 合成，仅动画化 opacity，零逐帧模糊重绘。
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - 120Hz 轻量渲染状态盒

@MainActor
private final class SubscriptionDragOverlayState: ObservableObject {
    @Published var cardSize: CGSize = .zero
    @Published var scale: CGFloat = 1.0
    @Published var tiltDegrees: Double = 0.0
    @Published var elevation: Double = 0.0
    @Published var isOutsideCancel: Bool = false
    @Published var isSettling: Bool = false

    func apply(_ renderState: SubscriptionFloatingCardRenderState) {
        if cardSize != renderState.size {
            cardSize = renderState.size
        }
        scale = CGFloat(renderState.scale)
        tiltDegrees = renderState.tiltDegrees
        elevation = renderState.elevation
        isOutsideCancel = renderState.isOutsideCancel
        isSettling = renderState.isSettling
    }
}

// MARK: - 浮出卡片视觉壳（零主题名分支，全部取值来自 theme.dragMotion）

private struct SubscriptionFloatingCardChrome<Content: View>: View {
    @ObservedObject var state: SubscriptionDragOverlayState
    let shadowPadding: CGFloat
    let horizontalPadding: CGFloat
    let content: Content

    @Environment(\.theme) private var theme

    var body: some View {
        let drag = theme.dragMotion
        let cornerRadius = drag.floatCornerRadius
        let cardShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let visualWidth = state.cardSize.width + horizontalPadding * 2
        let clampedElevation = min(max(state.elevation, 0.0), 1.0)
        // C283: 松手落位期间描边、顶部高光与浮出底色随 elevation 平滑融回列表表面，避免最后瞬间硬切.
        let chromeAlpha = state.isSettling ? clampedElevation : 1.0
        let fillAlpha = state.isSettling ? (0.15 + 0.85 * pow(clampedElevation, 0.55)) : 1.0

        ZStack {
            // 预渲染 GPU 阴影层：仅由 elevation 驱动 opacity，120Hz 拖动零阴影重绘。
            ZStack {
                cardShape
                    .fill(drag.floatFill)
                    .shadow(color: drag.floatShadowPrimary, radius: 22, x: 0, y: 12)
                    .shadow(color: drag.floatShadowSecondary, radius: 7, x: 0, y: 3)
                cardShape
                    .strokeBorder(drag.floatShadowRing, lineWidth: 1)
            }
            .opacity(clampedElevation)
            .allowsHitTesting(false)

            // 卡片主体与内容（纵向浮出对称补齐左右 10pt 内边距，避免内容贴边被圆角/描边裁切）
            content
                .frame(width: state.cardSize.width, height: state.cardSize.height)
                .padding(.horizontal, horizontalPadding)
                .background(drag.floatFill.opacity(fillAlpha), in: cardShape)
                .overlay(alignment: .top) {
                    if drag.showsFloatSpecular {
                        Rectangle()
                            .fill(drag.floatSpecular)
                            .frame(height: 1)
                            .opacity(chromeAlpha)
                            .allowsHitTesting(false)
                    }
                }
                .clipShape(cardShape)
                .overlay {
                    cardShape
                        .strokeBorder(
                            state.isOutsideCancel ? drag.outsideCancelBorder : drag.floatBorder,
                            lineWidth: 1
                        )
                        .opacity(state.isOutsideCancel ? 1.0 : chromeAlpha)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if state.isOutsideCancel {
                        Text("移出范围 · 松手取消")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                drag.outsideCancelBorder,
                                in: RoundedRectangle(cornerRadius: theme.tagRadius, style: .continuous)
                            )
                            .padding(.top, 5)
                            .padding(.trailing, 8)
                            .allowsHitTesting(false)
                    }
                }
        }
        .frame(width: visualWidth, height: state.cardSize.height)
        .scaleEffect(state.scale)
        .rotationEffect(.degrees(state.tiltDegrees))
        .opacity(state.isOutsideCancel ? 0.72 : 1.0)
        .padding(shadowPadding)
    }
}

// MARK: - SubscriptionDragOverlayController

/// 瞬态无焦点浮出子 `NSPanel` 控制器 (design/03 规则 34 · T53-3 / C283).
///
/// 负责在长按浮出瞬间创建并挂载子面板、在 120Hz 物理帧中同步位置与弹簧形变、
/// 以及在落位完成/取消/面板隐藏/释放时立即卸载销毁，保证空闲态零窗口残留。
@MainActor
final class SubscriptionDragOverlayController {
    /// 子面板四周透明扩边 (pt)，用于完整容纳 `1.036×` 缩放、`±1.6°` 微倾与柔和投影，不裁切不拦截事件。
    static let shadowPadding: CGFloat = 72

    private weak var parentWindow: NSWindow?
    private var panel: SubscriptionDragOverlayPanel?
    private var hostingView: NSHostingView<AnyView>?
    private let overlayState = SubscriptionDragOverlayState()
    private var activeHorizontalPadding: CGFloat = 0

    /// 子 `NSPanel` 当前是否处于挂载展示状态.
    private(set) var isMounted: Bool = false

    init() {}

    isolated deinit {
        dismiss()
    }

    /// 挂载浮出卡片到独立瞬态子 `NSPanel`。
    func present<Content: View>(
        content: Content,
        parentWindow: NSWindow?,
        cardScreenRect: CGRect,
        horizontalPadding: CGFloat = 0,
        theme: ResolvedTheme,
        colorScheme: ColorScheme?,
        renderState: SubscriptionFloatingCardRenderState
    ) {
        dismiss()
        activeHorizontalPadding = horizontalPadding
        overlayState.apply(renderState)

        let overlayPanel = SubscriptionDragOverlayPanel()
        let chrome = SubscriptionFloatingCardChrome(
            state: overlayState,
            shadowPadding: Self.shadowPadding,
            horizontalPadding: horizontalPadding,
            content: content
        )
        .environment(\.BruceResolvedTheme, theme)
        .preferredColorScheme(colorScheme)

        let hosting = NSHostingView(rootView: AnyView(chrome))
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor

        let frame = Self.paddedScreenRect(for: cardScreenRect, horizontalPadding: horizontalPadding)
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        overlayPanel.contentView = hosting
        overlayPanel.setFrame(frame, display: true)

        if let parentWindow {
            parentWindow.addChildWindow(overlayPanel, ordered: .above)
            self.parentWindow = parentWindow
        }
        overlayPanel.orderFrontRegardless()

        self.panel = overlayPanel
        self.hostingView = hosting
        self.isMounted = true
    }

    /// 120Hz 物理帧内更新子 `NSPanel` 位置与缩放/微倾/海拔状态 (不重建 SwiftUI 内容树).
    func update(
        cardScreenRect: CGRect,
        renderState: SubscriptionFloatingCardRenderState
    ) {
        guard isMounted, let panel else { return }
        overlayState.apply(renderState)
        let targetFrame = Self.paddedScreenRect(
            for: cardScreenRect,
            horizontalPadding: activeHorizontalPadding
        )
        if panel.frame.size == targetFrame.size {
            panel.setFrameOrigin(targetFrame.origin)
        } else {
            panel.setFrame(targetFrame, display: false)
        }
    }

    /// 立即卸载子 `NSPanel` 并释放宿主视图，幂等安全。
    func dismiss() {
        if let panel {
            if let parent = panel.parent ?? parentWindow {
                parent.removeChildWindow(panel)
            }
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panel = nil
        hostingView = nil
        parentWindow = nil
        activeHorizontalPadding = 0
        isMounted = false
    }

    /// 为浮出卡片屏幕矩形添加对称水平内边距与四周透明阴影扩边。
    static func paddedScreenRect(
        for cardScreenRect: CGRect,
        horizontalPadding: CGFloat = 0
    ) -> CGRect {
        cardScreenRect
            .insetBy(dx: -horizontalPadding, dy: 0)
            .insetBy(dx: -shadowPadding, dy: -shadowPadding)
    }
}
