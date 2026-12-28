import AppKit
import Foundation
import QuartzCore
@testable import BruceAppCore
import BruceOnboardingCore

enum TestFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

@MainActor
private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw TestFailure.expectation(message)
    }
}

@MainActor
private final class Runtime: ApplicationRuntimeControlling {
    var hasRunningTasks = false
    private(set) var schedulerStartCount = 0
    private(set) var stopCount = 0
    private(set) var cancelCount = 0
    private(set) var forceCount = 0

    func startSchedulerIfNeeded() {
        if schedulerStartCount == 0 {
            schedulerStartCount = 1
        }
    }

    func stopScheduling() {
        stopCount += 1
    }

    func cancelRunningTasks() {
        cancelCount += 1
    }

    func forceTerminateRunningTasks() {
        forceCount += 1
        hasRunningTasks = false
    }

    func resumeScheduling() {
        resumeCount += 1
    }

    private(set) var resumeCount = 0
}

@MainActor
struct NativeLifecycleHarness {
    static func main() throws {
        try exitForcesRemainingTasksAfterGracePeriod()
        try exitCompletesImmediatelyWithoutRunningTasks()
        try cancelTerminationRestoresScheduling()
        try closeTransitionPublishesHiddenWhenWindowAlreadyHidden()
        try occludedPanelIsNotPublishedAsVisible()
        try statusItemToggleAlternatesOpenAndClosed()
        try statusItemResignDoesNotBreakToggle()
        try hiddenPanelDisablesAllDecorativeAnimations()
        try metricSelectionNormalizes()
        try menuBarSummaryUsesValidQuotaWindows()
        try metricFormatterUsesCompactValues()
        try menuBarContentUsesStableIconAndMetrics()
        try menuBarContentUsesRefreshAndFailureIcons()
        try menuBarImageRenderingSurvivesHighFrequencyRedraw()
        try dashboardPlacementFallsBackFromInvalidStatusItemCoordinates()
        try panelSizingKeepsTopAnchoredWithinScreen()
        try dashboardSettingsRouteOrdersCloseBeforeOpen()
        try swapHeightNeverClampsUnmeasuredContent()
        try stackShortcutMotionNeverAnimatesScroll()
        try stackShortcutLocatesHeaderWithMinimalScroll()
        try cardHeaderHandleStaysInsideCardGutter()
        try decorativeDashboardMotionStaysRemoved()
        try nothingOnlyHeaderAndHeroGlowSourceGuards()
        try welcomeOnboardingPresentationMatchesParityFixture()
        try launchAtLoginServiceMockAndStateTransitions()
        try appearanceTransitionPolicyAndGradientGeometry()
        try appearanceTransitionCoreAnimationWipeRendersTopToBottom()
        try hostTimezoneGuardStartupOrderSourceGuards()
        try subscriptionReorderEngineAndOverlayGuards()
        try subscriptionReorderDashboardIntegrationGuards()
        try subscriptionCardPolishAndMotionGuards()
        try egressFlagCornerBadgeSourceGuards()
        try tokenCardRedesignAndWorkbenchGuards()
        try asyncFeedbackMotionAndIntegrationGuards()
        try agentUsageCardRedesignGuards()
        try quotaAlertBubbleFourThemeAndSoftDropGuards()
        try welcomeLocalSourceNormalizationAndPreviewBuilder()
        try welcomeOnboardingRedesignVariantBGuards()
        try verticalCascadeCollapseAndStackReorderGuards()
        print("Native lifecycle tests passed: 38")
    }

    /// C271 / T50: 旧风格退役、主题取值口径、Tab 页标题上移与 Hero 静态辉光的源码守卫.
    private static func nothingOnlyHeaderAndHeroGlowSourceGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // NativeLifecycleHarness.swift -> NativeLifecycleHarness/
            .deletingLastPathComponent() // -> Harnesses/
            .deletingLastPathComponent() // -> Tests/
            .deletingLastPathComponent() // -> macos/
        let theme = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceOnboardingCore/ThemeResolution.swift"),
            encoding: .utf8
        )
        try expect(
            !theme.contains("case classic") && !theme.contains("case liquidGlass"),
            "C271: 经典 / 液态玻璃枚举必须退役"
        )
        try expect(
            theme.contains("static let nothing = ResolvedTheme"),
            "C271: 默认主题必须为 Nothing"
        )

        // T50: 看板视图只经 ThemeSpec 取值, 不按主题名分支.
        let dashboardViews = [
            "MenuBarViews", "Views/PanelCardContainer", "Views/UsageHeroCard",
            "Views/HourlyLineCard", "Views/AgentBrandBadge", "Views/SubscriptionCard", "Views/SubscriptionCardComponents",
            "Views/SubscriptionProviderSectionView", "Views/EgressFlagCornerBadge",
            "Views/SubscriptionEmptyCard", "Views/QuotaAlertBubbleView",
            "SubscriptionReorderInteraction", "DashboardStackReorderInteraction",
        ]
        for name in dashboardViews {
            let source = try String(
                contentsOf: macos.appendingPathComponent("Sources/BruceApp/\(name).swift"),
                encoding: .utf8
            )
            for branch in ["interfaceStyle ==", "case .nothing", "case .native", "case .graphite", "case .pine"] {
                try expect(!source.contains(branch), "T50: \(name) 不得按主题名分支 (\(branch))")
            }
        }

        // T50: 设置与首次引导都列出全部主题并写入同一入口; 保存成功后才发布.
        for name in ["SettingsView+GeneralPane", "WelcomeOnboardingView"] {
            let picker = try String(
                contentsOf: macos.appendingPathComponent("Sources/BruceApp/\(name).swift"),
                encoding: .utf8
            )
            try expect(
                picker.contains("InterfaceStylePreference.allCases")
                    && picker.contains("coordinator.setInterfaceStyle(")
                    && !picker.contains("敬请期待"),
                "T50: \(name) 必须可选全部界面风格"
            )
        }
        let coordinator = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/OnboardingCoordinator.swift"),
            encoding: .utf8
        )
        let setter = coordinator.components(separatedBy: "func setInterfaceStyle(").last ?? ""
        let saved = setter.range(of: "configStore.save(config)")
        let published = setter.range(of: "interfaceStyle = style\n        model")
        try expect(
            saved != nil && published != nil && saved!.upperBound < published!.lowerBound,
            "T50: 界面风格必须先落盘再发布"
        )

        // T50: 系统玻璃在窗口获得焦点后会画到圆角之外, 根视图不裁切时窗口投影会变成直角边框.
        let surfaceHost = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/DashboardGlassPanelController.swift"),
            encoding: .utf8
        )
        try expect(
            surfaceHost.contains("rootView.layer?.masksToBounds = true")
                && !surfaceHost.contains("rootView.layer?.masksToBounds = !")
                && !surfaceHost.contains("rootView.layer?.masksToBounds = false"),
            "T50: 面板根视图对所有底面都必须按圆角裁切"
        )

        let header = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/MenuBarViews.swift"),
            encoding: .utf8
        )
        try expect(
            !header.contains("pageTitle"),
            "C276: Tab 顶栏不再渲染当前页标题文字"
        )
        try expect(
            !header.contains("RoundedRectangle(cornerRadius: 3, style: .continuous)"),
            "C276: 三图标切换器不再渲染最外层长方形外框"
        )
        try expect(
            header.components(separatedBy: "showsHeader: false").count - 1 >= 4,
            "C271: Tab 模式卡构造必须隐藏卡内标题行"
        )

        let hero = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Views/UsageHeroCard.swift"),
            encoding: .utf8
        )
        try expect(
            hero.contains("theme.heroGlow.opacity(colorScheme == .dark ? 0.55 : 0.42)"),
            "C271: Hero 近层辉光参数缺失"
        )
        try expect(
            hero.contains("theme.heroGlow.opacity(colorScheme == .dark ? 0.30 : 0.24)"),
            "C271: Hero 远层辉光参数缺失"
        )

        let models = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceAppCore/PanelModels.swift"),
            encoding: .utf8
        )
        try expect(
            !models.contains("var pageTitle")
                && models.contains("case .subscription: return \"订阅与配额\"")
                && models.contains("case .hourly: return \"Agent 活跃\""),
            "C276: 顶栏页标题字段退役, 卡内标题与 hover 短名保持不变"
        )
    }

    /// T52: BruceApp 启动早期净化顺序与 CollectorRunInput / RequestLogFormat 动态时区源码守卫。
    private static func hostTimezoneGuardStartupOrderSourceGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let appSource = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/BruceApp.swift"),
            encoding: .utf8
        )
        let initBody = appSource.components(separatedBy: "init() {").dropFirst().first ?? ""
        let sanitizeRange = initBody.range(of: "HostTimezoneGuard.sanitizeProcessEnvironment()")
        let runInputRange = initBody.range(of: "OnboardingRunInputProvider(")
        let schedulerRange = initBody.range(of: "RefreshScheduler(")
        let modelRange = initBody.range(of: "AppModel()")
        try expect(
            sanitizeRange != nil && runInputRange != nil && schedulerRange != nil && modelRange != nil
                && sanitizeRange!.upperBound < runInputRange!.lowerBound
                && sanitizeRange!.upperBound < schedulerRange!.lowerBound
                && sanitizeRange!.upperBound < modelRange!.lowerBound,
            "T52: BruceApp.init() 必须在 OnboardingRunInputProvider / RefreshScheduler / AppModel 之前调用 HostTimezoneGuard.sanitizeProcessEnvironment()"
        )

        let runInputSource = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceAppCore/CollectorRunInput.swift"),
            encoding: .utf8
        )
        try expect(
            !runInputSource.contains("TimeZone.current"),
            "T52: CollectorRunInput 不得静态使用 TimeZone.current"
        )
        try expect(
            runInputSource.contains(".autoupdatingCurrent"),
            "T52: CollectorRunInput 默认时区提供器必须绑定 .autoupdatingCurrent"
        )

        let requestLogFormatSource = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceAppCore/RequestLogFormat.swift"),
            encoding: .utf8
        )
        try expect(
            requestLogFormatSource.components(separatedBy: "formatter.timeZone = .autoupdatingCurrent").count - 1 >= 2,
            "T52: RequestLogFormat 静态格式器必须绑定 .autoupdatingCurrent"
        )
    }

    /// T53-3: 120Hz 弹簧拖拽引擎与瞬态子 NSPanel 的门控、零空转、速度连续性与源码守卫.
    private static func subscriptionReorderEngineAndOverlayGuards() throws {
        // 1. 速度连续性与横纵对称避让运行态验证
        let ids = ["kimi", "volcengine", "codex", "claude", "zhipu"]
        let hRects = (0..<5).map { idx in
            CGRect(x: CGFloat(idx * 52), y: 0, width: 46, height: 22)
        }
        let hList = CGRect(x: 0, y: 0, width: 254, height: 22)

        var kernel = SubscriptionReorderSessionKernel(panelVisible: true, motionSuppressed: false)
        try expect(!kernel.shouldRunDisplayLink && !kernel.shouldMountOverlay, "T53: 空闲态零帧循环零子面板")
        try expect(
            kernel.beginArming(
                itemID: "kimi",
                axis: .horizontal,
                itemIDs: ids,
                staticRects: hRects,
                listRect: hList,
                pointer: CGPoint(x: 20, y: 11),
                now: 0,
                longPressDuration: 0
            ),
            "T53: 横向模式应正常进入拖动"
        )
        try expect(kernel.phase == .dragging && kernel.shouldRunDisplayLink && kernel.shouldMountOverlay, "T53: 浮出后激活帧循环与子面板")

        // 先扫向 gap 4，再快速反向扫向 gap 2: 弹簧必须保持速度连续转向，不能清零跳变.
        kernel.updatePointer(CGPoint(x: 200, y: 11), now: 0.01)
        _ = kernel.tick(now: 0.02)
        _ = kernel.tick(now: 0.05)
        let midPos = kernel.linePosition.value
        kernel.updatePointer(CGPoint(x: 90, y: 11), now: 0.06)
        _ = kernel.tick(now: 0.07)
        try expect(kernel.currentGap == 2, "T53: 横向反向扫过应命中 gap 2")
        try expect(kernel.linePosition.velocity < 0 && kernel.linePosition.value != midPos, "T53: 插入线跟移应保持连续弹簧速度")

        // 取消并推进到落位收敛，验证结束后自动停帧卸载.
        _ = kernel.finishDrag(cancelled: true, now: 0.08)
        var t = 0.08
        var finished = false
        for _ in 0..<200 {
            t += 0.008 // 120Hz 步进
            let step = kernel.tick(now: t)
            if step.didFinishSettle {
                finished = true
                break
            }
        }
        try expect(finished && kernel.phase == .idle && !kernel.shouldRunDisplayLink && !kernel.shouldMountOverlay,
                   "T53: 落位收敛后必须立即停帧并卸载子面板")

        // 2. 源码守卫: CADisplayLink、无 repeatForever/Timer、瞬态无焦点子 NSPanel、零主题名分支、保护 T50 masksToBounds.
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let engineSource = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/SubscriptionReorderEngine.swift"),
            encoding: .utf8
        )
        let overlaySource = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/SubscriptionDragOverlayController.swift"),
            encoding: .utf8
        )
        let themeSpecSource = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/ThemeSpec.swift"),
            encoding: .utf8
        )

        try expect(
            engineSource.contains(".displayLink(target:") && engineSource.contains("displayLink?.invalidate()"),
            "T53: SubscriptionReorderEngine 必须使用 CADisplayLink 并在停帧时 invalidate"
        )
        try expect(
            engineSource.contains("NSCursor.pointingHand") && engineSource.contains("NSCursor.closedHand"),
            "T53: SubscriptionReorderEngine 必须实现 pointingHand 与 closedHand 光标切换"
        )
        try expect(
            engineSource.contains("keyCode == 53") && engineSource.contains("didResignActiveNotification"),
            "T53: SubscriptionReorderEngine 必须支持 Esc 与失焦安全取消"
        )
        for (name, source) in [
            ("SubscriptionReorderEngine.swift", engineSource),
            ("SubscriptionDragOverlayController.swift", overlaySource),
        ] {
            try expect(!source.contains(".repeatForever("), "T53: \(name) 严禁引入 repeatForever")
            try expect(!source.contains("Timer.scheduledTimer") && !source.contains("Timer("), "T53: \(name) 严禁引入后台 Timer")
        }

        try expect(
            overlaySource.contains("[.borderless, .nonactivatingPanel]")
                && overlaySource.contains("ignoresMouseEvents = true")
                && overlaySource.contains("NSWindow.Level.statusBar.rawValue + 1")
                && overlaySource.contains("override var canBecomeKey: Bool { false }")
                && overlaySource.contains("override var canBecomeMain: Bool { false }")
                && overlaySource.contains("addChildWindow(")
                && overlaySource.contains("removeChildWindow("),
            "T53: SubscriptionDragOverlayController 必须以无焦点不拦事件的 .statusBar + 1 子 NSPanel 承载并及时卸载"
        )

        for (name, source) in [
            ("SubscriptionReorderEngine.swift", engineSource),
            ("SubscriptionDragOverlayController.swift", overlaySource),
            ("ThemeSpec.swift", themeSpecSource),
        ] {
            for branch in ["interfaceStyle ==", "case .nothing", "case .native", "case .graphite", "case .pine"] {
                try expect(!source.contains(branch), "T53: \(name) 不得按主题名分支 (\(branch))")
            }
        }
    }

    /// T54: 仪表盘订阅卡长按排序接入、设置页订阅排序入口退役与菜单栏指标排序兼容守卫.
    private static func subscriptionReorderDashboardIntegrationGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        func source(_ relativePath: String) throws -> String {
            try String(
                contentsOf: macos.appendingPathComponent(relativePath),
                encoding: .utf8
            )
        }

        let menuBarViews = try source("Sources/BruceApp/MenuBarViews.swift")
        let subscriptionCard = try source("Sources/BruceApp/Views/SubscriptionCard.swift")
        let interaction = try source("Sources/BruceApp/SubscriptionReorderInteraction.swift")
        let controller = try source("Sources/BruceApp/MenuBarStatusItemController.swift")
        let settingsPane = try source("Sources/BruceApp/SettingsView+SubscriptionPane.swift")
        let menuBarMetrics = try source("Sources/BruceApp/SettingsView+MenuBarMetrics.swift")
        let liveReorder = try source("Sources/BruceApp/LiveReorderDropDelegate.swift")
        let presentationPolicy = try source("Sources/BruceAppCore/SubscriptionPresentationPolicy.swift")

        // 1. MenuBarViews 三处 SubscriptionCard 装配点全部接入顺序、持久化回调与承载窗口.
        let cardCount = menuBarViews.components(separatedBy: "SubscriptionCard(\n").count - 1
        let callbackCount = menuBarViews.components(separatedBy: "onReorderProviders:").count - 1
        let orderCount = menuBarViews
            .components(separatedBy: "subscriptionProviderOrder: coordinator.subscriptionProviderOrder").count - 1
        let hostWindowCount = menuBarViews.components(separatedBy: "hostWindow: hostWindow").count - 1
        let persistCount = menuBarViews
            .components(separatedBy: "coordinator.setSubscriptionProviderOrder(order)").count - 1
        try expect(
            cardCount >= 3 && callbackCount == cardCount && orderCount == cardCount
                && hostWindowCount >= cardCount + 1 && persistCount == cardCount,
            "T54/C295: 每处 SubscriptionCard 与纵向级联排序宿主都必须接入顺序、排序回调与承载窗口: cards=\(cardCount) callback=\(callbackCount) order=\(orderCount) host=\(hostWindowCount) persist=\(persistCount)"
        )
        try expect(
            controller.contains("hostWindow: panel")
                && menuBarViews.contains("let hostWindow: NSWindow?"),
            "T54: MenuBarStatusItemController 必须把面板窗口注入 MenuBarDashboardView"
        )

        // 2. SubscriptionCard / 交互宿主接入引擎、无损合并与安全取消 (C295: 收起态动态活跃前 2 项且禁用内层排序).
        try expect(
            subscriptionCard.contains("SubscriptionReorderEngine")
                && subscriptionCard.contains("SubscriptionReorderInteractionHost(")
                && subscriptionCard.contains("SubscriptionInsertionLineView(")
                && subscriptionCard.contains("SubscriptionArmingProgressBar(")
                && subscriptionCard.contains("updateGating(")
                && subscriptionCard.contains("reorderEngine.cancel()")
                && subscriptionCard.contains("SubscriptionCardPolicy.collapsedSelection(")
                && subscriptionCard.contains("allowsInnerReorder")
                && subscriptionCard.contains("verticalSectionItem("),
            "T54/C295: SubscriptionCard 必须接入排序引擎、插入线、蓄力条、安全取消与收起态动态选取防冲突门控"
        )
        try expect(
            interaction.contains("SubscriptionReorderPolicy.mergedProviderOrder(")
                && interaction.contains("SubscriptionReorderLayout.reorderedRects(")
                && interaction.contains("configuration.onReorder(merged)")
                && interaction.contains("matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]")
                && interaction.contains("SubscriptionReorderPolicy.isQuickClick(")
                && interaction.contains("containsControl(at:"),
            "T54/C295: 拖拽交互宿主必须无损合并回写顺序、不拦截滚轮、支持短点收缩防误触并排除卡内交互控件"
        )

        // 3. 设置页订阅排序入口彻底退役, 只读对齐订阅顺序.
        for token in [
            "line.3.horizontal",
            ".draggable(",
            "LiveReorderDropDelegate",
            "func moveSubscriptionProvider",
            "move: moveSubscriptionProvider",
            "按住拖拽以调整在仪表盘的展示顺序",
        ] {
            try expect(
                !settingsPane.contains(token),
                "T54: SettingsView+SubscriptionPane.swift 不得残留旧排序入口: \(token)"
            )
        }
        try expect(
            settingsPane.contains("visibleSubscriptionProviders")
                && settingsPane.contains("model.subscriptionProviderOrder"),
            "T54: 设置页订阅列表仍须按 subscriptionProviderOrder 只读对齐展示"
        )

        // 4. 菜单栏指标排序与兼容纯函数保留.
        try expect(
            liveReorder.contains("struct LiveReorderDropDelegate")
                && menuBarMetrics.contains("LiveReorderDropDelegate<MenuBarMetric>")
                && menuBarMetrics.contains(".draggable(metric.rawValue)"),
            "T54: LiveReorderDropDelegate 必须继续服务菜单栏指标拖拽排序"
        )
        try expect(
            presentationPolicy.contains("static func reordered<T: Equatable>"),
            "T54: SubscriptionPresentationPolicy.reordered 必须保留兼容"
        )
    }

    /// C283: 订阅卡外观 B 同心几何、12% 羽化蓄力条、浮出对称内边距、刷新按钮悬停折叠、
    /// 三进度条紧凑单行与受门控轻量刷新动画源码守卫。
    private static func subscriptionCardPolishAndMotionGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        func source(_ relativePath: String) throws -> String {
            try String(contentsOf: macos.appendingPathComponent(relativePath), encoding: .utf8)
        }

        let card = try source("Sources/BruceApp/Views/SubscriptionCard.swift")
        let components = try source("Sources/BruceApp/Views/SubscriptionCardComponents.swift")
        let section = try source("Sources/BruceApp/Views/SubscriptionProviderSectionView.swift")
        let engine = try source("Sources/BruceApp/SubscriptionReorderEngine.swift")
        let overlay = try source("Sources/BruceApp/SubscriptionDragOverlayController.swift")

        try expect(
            card.contains("theme.dragMotion.slotCornerRadius")
                && card.contains("SubscriptionReorderPolicy.slotHorizontalOutset")
                && card.contains("SubscriptionReorderPolicy.slotVerticalInset")
                && card.contains("SubscriptionReorderPolicy.tabFirstItemTopOutset")
                && card.contains("hidesDividerForHover(")
                && card.contains("SubscriptionLandedSlotFlash("),
            "C283: SubscriptionCard 必须使用同心 slotCornerRadius、外扩/内缩几何、悬停淡隐分隔线与着陆微光"
        )
        try expect(
            overlay.contains("horizontalPadding: CGFloat")
                && overlay.contains(".padding(.horizontal, horizontalPadding)")
                && overlay.contains("state.isSettling"),
            "C283: SubscriptionDragOverlayController 必须为浮出卡片补齐对称水平内边距并在落位期间渐融描边阴影"
        )
        try expect(
            engine.contains("SubscriptionReorderPolicy.armEdgeFadeFraction")
                && engine.contains(".mask(")
                && engine.contains("isArmCompleteHold")
                && engine.contains("landedFlashID"),
            "C283: SubscriptionReorderEngine 必须提供两端羽化蓄力条、满格确认与着陆微光状态"
        )
        try expect(
            section.contains("showsRefreshSlot(for:")
                && section.contains("ThreeColumns")
                && section.contains("SubscriptionCardPolicy.compactWindowLabel(")
                && !section.contains("shortWindowLabel(")
                && section.contains("RollingPercentText(")
                && section.contains("isReorderExcluded: showsRefresh"),
            "C283/C295: SubscriptionProviderSectionView 必须实现悬停折叠刷新按钮、三进度条紧凑单行、原 compactWindowLabel 与受门控百分比过渡"
        )
        try expect(
            components.contains("static let compactThreeColumnGap: CGFloat = 8")
                && components.contains("static let halfSegments = 20")
                && components.contains("static let thirdSegments = 13")
                && components.contains("static let fullSegments = 42")
                && components.contains("panelVisible && !motionSuppressed")
                && !components.contains(".repeatForever(")
                && !components.contains("Timer("),
            "C283/C295: SubscriptionCardComponents 必须维持 20/13/42 段数与间距并在 panelVisible && !motionSuppressed 下执行轻量刷新过渡"
        )
    }

    /// C284: 40pt 品牌徽章右下角 14pt 柔化圆形国旗角标与标题行清理源码守卫.
    private static func egressFlagCornerBadgeSourceGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let section = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Views/SubscriptionProviderSectionView.swift"),
            encoding: .utf8
        )
        let badge = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Views/EgressFlagCornerBadge.swift"),
            encoding: .utf8
        )

        try expect(
            !section.contains("egressFlag")
                && section.contains("ProviderLogoCornerBadge(")
                && section.contains("EgressFlagBadgePolicy.cornerBadge(")
                && section.contains("EgressFlagBadgePolicy.tooltip("),
            "C284: SubscriptionProviderSectionView 必须移除标题行裸国旗并通过 ProviderLogoCornerBadge / EgressFlagBadgePolicy 承载角标"
        )
        try expect(
            badge.contains("static let diameter: CGFloat = 14")
                && badge.contains("static let cutoutHalo: CGFloat = 2")
                && badge.contains(".blendMode(.destinationOut)")
                && badge.contains(".compositingGroup()")
                && badge.contains("EgressVectorFlagCanvas(")
                && badge.contains(".help(tooltip)"),
            "C284: EgressFlagCornerBadge 必须实现 14pt 柔化圆形国旗、2pt 同心透空环、矢量绘制与悬停脱敏提示"
        )
    }

    /// C187: 仪表盘/气泡跳转设置中心的顺序固定为 关闭面板 → 写入深链 → 打开设置，
    /// 且主面板可见时状态预警气泡静默跳过（设计 03 §14 互斥门控）。
    private static func dashboardSettingsRouteOrdersCloseBeforeOpen() throws {
        var order: [String] = []
        DashboardSettingsRoute.open(
            deepLink: { order.append("deepLink") },
            closeDashboard: { order.append("close") },
            openSettings: { order.append("open") }
        )
        try expect(
            order == ["close", "deepLink", "open"],
            "设置跳转必须 关闭面板→置深链→打开设置, got \(order)"
        )
        try expect(
            !StatusBubblePresentationPolicy.shouldPresent(dashboardOpen: true),
            "仪表盘打开时应静默跳过状态气泡"
        )
        try expect(
            StatusBubblePresentationPolicy.shouldPresent(dashboardOpen: false),
            "仪表盘关闭时应允许状态气泡"
        )
    }

    /// T25: 开机自启动 Mock 服务与状态转换断言
    private static func launchAtLoginServiceMockAndStateTransitions() throws {
        let mock = MockLaunchAtLoginService(status: .notRegistered)
        try expect(mock.status == .notRegistered, "initial status must be notRegistered")
        try expect(!mock.status.isEnabled, "notRegistered must not be enabled")
        try expect(!mock.status.needsApproval, "notRegistered must not need approval")

        // 注册测试
        try mock.register()
        try expect(mock.registerCallCount == 1, "registerCallCount must be 1")
        try expect(mock.status == .enabled, "status must be enabled after register")
        try expect(mock.status.isEnabled, "enabled status must return isEnabled == true")

        // 注销测试
        try mock.unregister()
        try expect(mock.unregisterCallCount == 1, "unregisterCallCount must be 1")
        try expect(mock.status == .notRegistered, "status must be notRegistered after unregister")

        // 拦截与需系统批准状态测试
        mock.setStatus(.requiresApproval)
        try expect(mock.status.needsApproval, "requiresApproval must return needsApproval == true")
        try expect(!mock.status.isEnabled, "requiresApproval must not be enabled")

        // 打开系统设置
        mock.openSystemSettings()
        try expect(mock.openSettingsCallCount == 1, "openSettingsCallCount must be 1")

        // 错误抛出测试
        mock.shouldThrowOnRegister = NSError(domain: "SMAppServiceErrorDomain", code: 1)
        do {
            try mock.register()
            throw TestFailure.expectation("mock.register should have thrown error")
        } catch where !(error is TestFailure) {
            // Expected error
        }
    }

    /// C148: 交换态容器的高度目标 —— 未测量时退回自然高度, 绝不用 0 裁死内容;
    /// 折叠是显式的 0, 与被测内容无关.
    private static func swapHeightNeverClampsUnmeasuredContent() throws {
        try expect(
            DashboardSwapHeight.target(measured: 0) == nil,
            "unmeasured content must fall back to natural height, never 0"
        )
        try expect(
            DashboardSwapHeight.target(measured: 0.4) == nil,
            "sub-pixel noise must not count as a measured height"
        )
        try expect(
            DashboardSwapHeight.target(measured: 212.4) == 212.4,
            "a measured natural height must be used verbatim as the container target"
        )
        try expect(
            DashboardSwapHeight.collapsed == 0,
            "the collapsed target is an explicit zero, not the unmeasured fallback"
        )
    }

    /// C232: 纵向布局快捷键固定为「无动画定位 + 单次高度动画」; 减弱动效时全部落值.
    /// 滚动与收放同时动画会让滚动目标随卡片高度逐帧移动, 与窗口高度互相追尾.
    private static func stackShortcutMotionNeverAnimatesScroll() throws {
        try expect(
            DashboardStackShortcutMotionPolicy.motion(motionSuppressed: false)
                == .instantScrollAnimatedToggle,
            "normal motion: locate instantly, then animate the toggle exactly once"
        )
        try expect(
            DashboardStackShortcutMotionPolicy.motion(motionSuppressed: true)
                == .instantScrollInstantToggle,
            "reduced motion: shortcut must animate neither scroll nor toggle"
        )
    }

    /// C234: 快捷键定位只认标题行探针且不带锚点 (最小滚动); 标题行可见时不得滚动.
    /// 把整张卡片顶到视口上缘的定位会在内容可滚动时先滚走、再随收起被夹回.
    private static func stackShortcutLocatesHeaderWithMinimalScroll() throws {
        let headerIDs = DashboardCardID.allCases.map {
            DashboardStackShortcutScrollAnchor.headerID(for: $0)
        }
        try expect(
            Set(headerIDs).count == DashboardCardID.allCases.count,
            "each card needs its own header scroll anchor: \(headerIDs)"
        )
        for cardID in DashboardCardID.allCases {
            try expect(
                DashboardStackShortcutScrollAnchor.headerID(for: cardID) != cardID.rawValue,
                "header anchor must not collide with the card id: \(cardID.rawValue)"
            )
        }
        try expect(
            DashboardStackShortcutScrollAnchor.headerProbeHeight > 0,
            "header probe needs a positive height to be a scroll target"
        )

        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // NativeLifecycleHarness.swift -> NativeLifecycleHarness/
                .deletingLastPathComponent() // -> Harnesses/
                .deletingLastPathComponent() // -> Tests/
                .deletingLastPathComponent() // -> macos/
                .appendingPathComponent("Sources/BruceApp/MenuBarViews.swift"),
            encoding: .utf8
        )
        try expect(
            source.contains(
                "scrollProxy.scrollTo(DashboardStackShortcutScrollAnchor.headerID(for: target))"
            ),
            "stack shortcut must locate the header anchor without an explicit anchor"
        )
        try expect(
            source.contains(".id(DashboardStackShortcutScrollAnchor.headerID(for: cardID))"),
            "every stacked card must carry its header scroll anchor"
        )
        try expect(
            !source.contains("scrollTo(target, anchor:"),
            "stack shortcut must not pin the whole card to a viewport edge"
        )
    }

    /// C147 + C275: 面板尺寸裁决 —— 380pt 宽度单一真源、顶边锚定、屏幕夹取、超高压缩、水平夹取.
    private static func panelSizingKeepsTopAnchoredWithinScreen() throws {
        try expect(
            DashboardPanelSizingPolicy.panelWidth == 380,
            "C275: 面板宽度单一真源应为 380pt, got \(DashboardPanelSizingPolicy.panelWidth)"
        )
        let visibleFrame = CGRect(x: 0, y: 0, width: 1920, height: 1055)
        let content = CGSize(width: DashboardPanelSizingPolicy.panelWidth, height: 662)

        // 1. 正常尺寸: 顶部保持不动, 高度不变.
        let anchored = DashboardPanelSizingPolicy.topAnchoredFrame(
            topY: 1000,
            contentSize: content,
            currentX: 700,
            visibleFrame: visibleFrame
        )
        try expect(
            anchored.size == content && abs(anchored.maxY - 1000) < 0.01,
            "normal content must keep its size and top edge"
        )

        // 2. 内容高于屏幕可用高度: 压缩高度, 顶栏与底栏都留在屏内.
        let oversized = DashboardPanelSizingPolicy.topAnchoredFrame(
            topY: 1000,
            contentSize: CGSize(width: DashboardPanelSizingPolicy.panelWidth, height: 1600),
            currentX: 700,
            visibleFrame: visibleFrame
        )
        let availableHeight = visibleFrame.height - DashboardPanelSizingPolicy.edgeInset * 2
        try expect(
            abs(oversized.height - availableHeight) < 0.01,
            "oversized content must be clamped to the visible frame height"
        )
        try expect(
            oversized.maxY <= visibleFrame.maxY - DashboardPanelSizingPolicy.edgeInset + 0.01
                && oversized.minY >= visibleFrame.minY + DashboardPanelSizingPolicy.edgeInset - 0.01,
            "oversized panel must stay fully inside the visible frame"
        )

        // 3. 顶部越屏: 必须被拉回屏内 (Header 不允许被顶出窗口/屏幕).
        let aboveScreen = DashboardPanelSizingPolicy.topAnchoredFrame(
            topY: visibleFrame.maxY + 200,
            contentSize: content,
            currentX: 700,
            visibleFrame: visibleFrame
        )
        try expect(
            abs(aboveScreen.maxY - (visibleFrame.maxY - DashboardPanelSizingPolicy.edgeInset)) < 0.01,
            "a panel top above the screen must be pulled back below the visible frame top"
        )

        // 4. 底部越屏 (顶边压得太低): 整体上移, 底栏不得掉出屏幕下沿.
        let belowScreen = DashboardPanelSizingPolicy.topAnchoredFrame(
            topY: 100,
            contentSize: content,
            currentX: 700,
            visibleFrame: visibleFrame
        )
        try expect(
            abs(belowScreen.minY - (visibleFrame.minY + DashboardPanelSizingPolicy.edgeInset)) < 0.01,
            "a panel bottom below the screen must be lifted to the visible frame bottom"
        )

        // 5. 水平夹取: 面板不得越过屏幕左右内距.
        let leftOverflow = DashboardPanelSizingPolicy.topAnchoredFrame(
            topY: 1000,
            contentSize: content,
            currentX: -120,
            visibleFrame: visibleFrame
        )
        try expect(
            abs(leftOverflow.minX - DashboardPanelSizingPolicy.edgeInset) < 0.01,
            "a panel left of the screen must be clamped to the left inset"
        )
        let rightOverflow = DashboardPanelSizingPolicy.topAnchoredFrame(
            topY: 1000,
            contentSize: content,
            currentX: 5000,
            visibleFrame: visibleFrame
        )
        try expect(
            abs(
                rightOverflow.maxX
                    - (visibleFrame.maxX - DashboardPanelSizingPolicy.edgeInset)
            ) < 0.01,
            "a panel right of the screen must be clamped to the right inset"
        )

        // 6. 非正尺寸兜底: 宽高至少 1pt, 不允许出现零/负尺寸窗口.
        let degenerate = DashboardPanelSizingPolicy.resolvedContentSize(
            CGSize(width: -10, height: 0)
        )
        try expect(
            degenerate.width >= 1 && degenerate.height >= 1,
            "non-positive content sizes must resolve to at least one point"
        )
    }

    private static func closeTransitionPublishesHiddenWhenWindowAlreadyHidden() throws {
        let alreadyHidden = DashboardPanelVisibilityTransition.close(panelIsVisible: false)
        try expect(
            alreadyHidden.visible == false,
            "closing an already-hidden panel must publish hidden state"
        )
        try expect(
            alreadyHidden.shouldOrderOut == false,
            "closing an already-hidden panel must not order it out again"
        )

        let visible = DashboardPanelVisibilityTransition.close(panelIsVisible: true)
        try expect(
            visible.visible == false,
            "closing a visible panel must publish hidden state"
        )
        try expect(
            visible.shouldOrderOut,
            "closing a visible panel must order it out"
        )
    }

    private static func occludedPanelIsNotPublishedAsVisible() throws {
        try expect(
            !DashboardPanelVisibilityTransition.isActuallyVisible(
                panelIsVisible: true,
                occlusionStateIsVisible: false
            ),
            "an occluded panel must publish hidden state"
        )
        try expect(
            DashboardPanelVisibilityTransition.isActuallyVisible(
                panelIsVisible: true,
                occlusionStateIsVisible: true
            ),
            "an onscreen panel must publish visible state"
        )
        try expect(
            !DashboardPanelVisibilityTransition.isActuallyVisible(
                panelIsVisible: false,
                occlusionStateIsVisible: true
            ),
            "an ordered-out panel must publish hidden state"
        )
    }

    private static func statusItemResignDoesNotBreakToggle() throws {
        try expect(
            !DashboardPanelDismissalPolicy.shouldDismissOnApplicationResign(
                panelIsVisible: false,
                pointerIsInsideStatusItem: true,
                statusItemActionInProgress: false
            ),
            "first status item click must not dismiss a hidden panel"
        )
        try expect(
            !DashboardPanelDismissalPolicy.shouldDismissOnApplicationResign(
                panelIsVisible: true,
                pointerIsInsideStatusItem: true,
                statusItemActionInProgress: false
            ),
            "second status item click must reach toggle instead of resign dismissal"
        )
        try expect(
            !DashboardPanelDismissalPolicy.shouldDismissOnApplicationResign(
                panelIsVisible: true,
                pointerIsInsideStatusItem: false,
                statusItemActionInProgress: true
            ),
            "status item action must win over resign notification"
        )
        try expect(
            DashboardPanelDismissalPolicy.shouldDismissOnApplicationResign(
                panelIsVisible: true,
                pointerIsInsideStatusItem: false,
                statusItemActionInProgress: false
            ),
            "clicking another application must dismiss the panel"
        )
    }

    private static func statusItemToggleAlternatesOpenAndClosed() throws {
        let closed = DashboardPanelToggleState.closed
        let opened = closed.toggled
        try expect(
            opened == .open,
            "the first status item toggle must open the dashboard"
        )
        try expect(
            opened.toggled == .closed,
            "the second status item toggle must close the dashboard"
        )
        try expect(
            opened.toggled.toggled == .open,
            "the third status item toggle must open the dashboard again"
        )
    }

    /// C233 + C275: 拖拽手柄必须完整落在卡片左边距内 (380pt 方案 A 为 14pt, 手柄 13pt <= 14pt) ——
    /// 手柄一旦宽过边距就得挤占标题行, 标题又会在每次收放时横移.
    private static func cardHeaderHandleStaysInsideCardGutter() throws {
        try expect(
            DashboardCardHeaderLayout.cardHorizontalPadding == 14,
            "C275: 卡片左边距应收敛为 14pt, got \(DashboardCardHeaderLayout.cardHorizontalPadding)"
        )
        try expect(
            DashboardCardHeaderLayout.handleWidth > 0,
            "drag handle must have a positive width"
        )
        try expect(
            DashboardCardHeaderLayout.handleFitsGutter,
            "drag handle must fit inside the card gutter"
        )
        let menuBarViews = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/BruceApp/MenuBarViews.swift"),
            encoding: .utf8
        )
        try expect(
            menuBarViews.contains(".frame(width: DashboardPanelSizingPolicy.panelWidth)")
                && !menuBarViews.contains(".frame(width: 440)"),
            "C275: MenuBarViews 必须消费 DashboardPanelSizingPolicy.panelWidth (380pt) 且不残留 440pt"
        )
        // T49: 漏接任一装配点, 该布局下的「全部重试」就会点了没反应.
        let cardCount = menuBarViews.components(separatedBy: "SubscriptionCard(\n").count - 1
        let retryAllCount = menuBarViews
            .components(separatedBy: "onRefreshAll: { coordinator.refresh(.agentUsage) }").count - 1
        try expect(
            cardCount >= 3 && retryAllCount == cardCount,
            "T49: 每处 SubscriptionCard 都必须接入全量刷新: \(retryAllCount)/\(cardCount)"
        )
    }

    /// C233: 已移除的装饰性动效不得回流到看板视图 (量条扫光 / 高光 / 入场生长、
    /// 数字滚动、柱体生长、Hero 呼吸、状态灯脉冲、标题行接力淡入).
    private static func decorativeDashboardMotionStaysRemoved() throws {
        let appSources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // NativeLifecycleHarness.swift -> NativeLifecycleHarness/
            .deletingLastPathComponent() // -> Harnesses/
            .deletingLastPathComponent() // -> Tests/
            .deletingLastPathComponent() // -> macos/
            .appendingPathComponent("Sources/BruceApp")
        let viewsDirectory = appSources.appendingPathComponent("Views")
        var files = try FileManager.default
            .contentsOfDirectory(at: viewsDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "QuotaAlertBubbleView.swift" }
        files.append(appSources.appendingPathComponent("MenuBarViews.swift"))
        try expect(files.count > 4, "dashboard view sources must be found: \(files.count)")

        let banned = [
            "MeterMotionPolicy",
            "contentTransition(.numericText",
            "sheenPhase",
            "animateEntrance",
            "grownColumns",
            "heroBreathing",
            "PulsingStatusDot",
            "miniSwapAnimation",
            "statusSwapAnimation",
        ]
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in banned {
                try expect(
                    !source.contains(token),
                    "\(file.lastPathComponent) reintroduces removed decorative motion: \(token)"
                )
            }
        }
        // C287: 底栏与卡内刷新均已升级为有限整圈 (640ms) 旋转, 看板内零 repeatForever.
        let loops = try files.reduce(into: [String: Int]()) { counts, file in
            let source = try String(contentsOf: file, encoding: .utf8)
            let count = source.components(separatedBy: ".repeatForever(").count - 1
            if count > 0 { counts[file.lastPathComponent] = count }
        }
        try expect(
            loops.isEmpty,
            "dashboard views must contain zero repeatForever loops: \(loops)"
        )
    }

    private static func hiddenPanelDisablesAllDecorativeAnimations() throws {
        // C044 / TD-012: 定向刷新进度指示 / 滚动条压制 (Hero 呼吸与小时卡生长已随 C233 移除)
        try expect(
            !DashboardPanelAnimationPolicy.allowsRefreshProgress(panelVisible: false),
            "a hidden panel must not mount the provider refresh ProgressView"
        )
        try expect(
            DashboardPanelAnimationPolicy.allowsRefreshProgress(panelVisible: true),
            "a visible panel may mount the provider refresh ProgressView"
        )
        try expect(
            !DashboardPanelAnimationPolicy.allowsScrollIndicatorSuppression(
                panelVisible: false
            ),
            "a hidden panel must not rewrite the scroll view scroller"
        )
        try expect(
            DashboardPanelAnimationPolicy.allowsScrollIndicatorSuppression(
                panelVisible: true
            ),
            "a visible panel may suppress the scroll view scroller"
        )
        try expect(
            DashboardPanelAnimationPolicy.allowsCurtainTransition(motionSuppressed: false),
            "curtain transition must be allowed when motion is not suppressed"
        )
        try expect(
            !DashboardPanelAnimationPolicy.allowsCurtainTransition(motionSuppressed: true),
            "curtain transition must be suppressed when motion is suppressed"
        )
        // C145: MotionPreference 三态 × 系统值共 6 组, 唯一裁决点语义.
        let motionMatrix: [(MotionPreference, Bool, Bool)] = [
            (.system, false, false),
            (.system, true, true),
            (.always, false, false),
            (.always, true, false),
            (.never, false, true),
            (.never, true, true),
        ]
        for (preference, systemReduceMotion, expected) in motionMatrix {
            try expect(
                preference.suppressesMotion(systemReduceMotion: systemReduceMotion) == expected,
                "MotionPreference.\(preference.rawValue) with system=\(systemReduceMotion) must suppress=\(expected)"
            )
        }
        try expect(
            DashboardPanelAnimationPolicy.curtainOpenDuration == 0.24,
            "curtain open duration must be 0.24s"
        )
        try expect(
            DashboardPanelAnimationPolicy.curtainCloseDuration == 0.14,
            "curtain close duration must be 0.14s"
        )
    }

    /// C274: 外观切换自上而下渐变过渡的门控矩阵、smoothstep 停靠点与遮罩起止几何契约.
    private static func appearanceTransitionPolicyAndGradientGeometry() throws {
        // 1. 门控矩阵: 必须同时满足 极性翻转 && 可见 && 未最小化 && 未抑制动效.
        try expect(
            AppearanceTransitionPolicy.shouldPlayTransition(
                from: .light,
                to: .dark,
                windowVisible: true,
                windowMiniaturized: false,
                motionSuppressed: false
            ),
            "light -> dark on visible non-suppressed window must play transition"
        )
        try expect(
            AppearanceTransitionPolicy.shouldPlayTransition(
                from: .dark,
                to: .light,
                windowVisible: true,
                windowMiniaturized: false,
                motionSuppressed: false
            ),
            "dark -> light on visible non-suppressed window must play transition"
        )
        try expect(
            !AppearanceTransitionPolicy.shouldPlayTransition(
                from: .light,
                to: .light,
                windowVisible: true,
                windowMiniaturized: false,
                motionSuppressed: false
            ),
            "same light polarity must skip transition"
        )
        try expect(
            !AppearanceTransitionPolicy.shouldPlayTransition(
                from: .dark,
                to: .dark,
                windowVisible: true,
                windowMiniaturized: false,
                motionSuppressed: false
            ),
            "same dark polarity must skip transition"
        )
        try expect(
            !AppearanceTransitionPolicy.shouldPlayTransition(
                from: .light,
                to: .dark,
                windowVisible: false,
                windowMiniaturized: false,
                motionSuppressed: false
            ),
            "hidden window must skip transition (C044)"
        )
        try expect(
            !AppearanceTransitionPolicy.shouldPlayTransition(
                from: .light,
                to: .dark,
                windowVisible: true,
                windowMiniaturized: true,
                motionSuppressed: false
            ),
            "miniaturized window must skip transition"
        )
        try expect(
            !AppearanceTransitionPolicy.shouldPlayTransition(
                from: .light,
                to: .dark,
                windowVisible: true,
                windowMiniaturized: false,
                motionSuppressed: true
            ),
            "motionSuppressed must disable appearance transition (C145)"
        )

        // 2. 时长与柔边参数合理性及夹取边界.
        try expect(
            AppearanceTransitionPolicy.duration > 0.25 && AppearanceTransitionPolicy.duration <= 0.60,
            "transition duration should stay smooth and snappy: \(AppearanceTransitionPolicy.duration)"
        )
        try expect(
            AppearanceTransitionPolicy.commitDelay > 0 && AppearanceTransitionPolicy.commitDelay <= 0.05,
            "commit delay should buffer SwiftUI render without visible lag"
        )
        try expect(
            AppearanceTransitionPolicy.clampedFeatherRatio(.nan) == AppearanceTransitionPolicy.featherRatio,
            "NaN feather ratio must fall back to default"
        )
        try expect(
            AppearanceTransitionPolicy.clampedFeatherRatio(-1.0) >= 0.05,
            "negative feather ratio must clamp to lower bound"
        )
        try expect(
            AppearanceTransitionPolicy.clampedFeatherRatio(3.0) <= 0.85,
            "oversized feather ratio must clamp to upper bound"
        )

        // 3. smoothstep 停靠点: 单调位置、非增透明度、首 1.0 尾 0.0、中点严格 0.5.
        let stops = AppearanceTransitionPolicy.gradientStops()
        try expect(stops.count >= 6, "smoothstep gradient must include intermediate feather stops")
        try expect(stops.first == AppearanceGradientStop(location: 0.0, alpha: 1.0), "first stop must be opaque")
        try expect(stops.last == AppearanceGradientStop(location: 1.0, alpha: 0.0), "last stop must be transparent")
        for index in 1..<stops.count {
            try expect(
                stops[index].location > stops[index - 1].location,
                "gradient stop locations must be strictly increasing"
            )
            try expect(
                stops[index].alpha <= stops[index - 1].alpha,
                "gradient stop alphas must be monotonically non-increasing"
            )
        }
        let midpointStop = stops.first { abs($0.alpha - 0.5) < 1e-9 }
        try expect(midpointStop != nil, "smoothstep curve must pass symmetrically through alpha=0.5")

        // 4. 遮罩布局: 非法高度返回 nil; 合法高度起止坐标自上而下无跳变.
        for invalid in [0.0, -40.0, Double.nan, Double.infinity] {
            try expect(
                AppearanceTransitionPolicy.maskLayout(hostHeight: invalid) == nil,
                "invalid hostHeight \(invalid) must yield nil mask layout"
            )
        }
        let hostHeight = 640.0
        guard let layout = AppearanceTransitionPolicy.maskLayout(hostHeight: hostHeight) else {
            throw TestFailure.expectation("valid hostHeight must produce mask layout")
        }
        let expectedFeather = AppearanceTransitionPolicy.featherRatio
        try expect(
            abs(layout.maskHeight - hostHeight * (2.0 + expectedFeather)) < 1e-9,
            "maskHeight must equal hostHeight * (2 + featherRatio)"
        )
        try expect(
            abs(layout.startOriginY) < 1e-9,
            "startOriginY must be 0 so [0, H] samples the opaque bottom band"
        )
        try expect(
            abs(layout.endOriginY - (-hostHeight * (1.0 + expectedFeather))) < 1e-9,
            "endOriginY must move the transparent top band over [0, H]"
        )
        try expect(
            layout.startPositionY > layout.endPositionY,
            "unflipped CA position.y must decrease to sweep visually top-to-bottom"
        )
    }

    /// C274: 真实 CAGradientLayer 离屏像素渲染验证 (确保顶部先露新外观、中段平滑融合、底部后落)
    /// 及隐私/无循环动画源码守卫.
    private static func appearanceTransitionCoreAnimationWipeRendersTopToBottom() throws {
        let width = 120
        let height = 240
        guard let layout = AppearanceTransitionPolicy.maskLayout(hostHeight: Double(height)) else {
            throw TestFailure.expectation("maskLayout failed for height \(height)")
        }

        let container = CALayer()
        container.frame = CGRect(x: 0, y: 0, width: width, height: height)
        // 底层 = 新外观 (纯蓝)
        container.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).cgColor

        let oldOverlay = CALayer()
        oldOverlay.frame = container.bounds
        // 覆层 = 旧外观 (纯红)
        oldOverlay.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor
        oldOverlay.masksToBounds = true
        container.addSublayer(oldOverlay)

        let mask = CAGradientLayer()
        let stops = AppearanceTransitionPolicy.gradientStops()
        mask.colors = stops.map { NSColor(white: 1, alpha: CGFloat($0.alpha)).cgColor }
        mask.locations = stops.map { NSNumber(value: $0.location) }
        mask.startPoint = CGPoint(x: 0.5, y: 0.0)
        mask.endPoint = CGPoint(x: 0.5, y: 1.0)
        mask.bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(layout.maskHeight))
        oldOverlay.mask = mask

        func sample(progress: Double) throws -> (top: (Int, Int), mid: (Int, Int), bot: (Int, Int)) {
            let posY = layout.startPositionY + (layout.endPositionY - layout.startPositionY) * progress
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.position = CGPoint(x: CGFloat(width) / 2.0, y: CGFloat(posY))
            CATransaction.commit()

            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            guard let ctx = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw TestFailure.expectation("failed to allocate offscreen CGContext")
            }
            container.render(in: ctx)

            func rbAtVisualY(_ visualY: Int) -> (Int, Int) {
                // CGBitmapContext 行 0 对应图像顶边 (visualY = 0 为顶边, height - 1 为底边).
                let offset = (visualY * width + width / 2) * 4
                return (Int(pixels[offset]), Int(pixels[offset + 2]))
            }
            return (rbAtVisualY(12), rbAtVisualY(height / 2), rbAtVisualY(height - 12))
        }

        let start = try sample(progress: 0.0)
        try expect(
            start.top.0 > 240 && start.mid.0 > 240 && start.bot.0 > 240,
            "p=0.0 must show 100% old red everywhere: \(start)"
        )

        let middle = try sample(progress: 0.5)
        try expect(
            middle.top.1 > 240 && middle.top.0 < 15,
            "p=0.5 visual TOP must already reveal new blue: \(middle)"
        )
        try expect(
            middle.mid.0 > 90 && middle.mid.0 < 165 && middle.mid.1 > 90 && middle.mid.1 < 165,
            "p=0.5 visual MID must softly blend old and new: \(middle)"
        )
        try expect(
            middle.bot.0 > 240 && middle.bot.1 < 15,
            "p=0.5 visual BOTTOM must still show old red: \(middle)"
        )

        let end = try sample(progress: 1.0)
        try expect(
            end.top.1 > 240 && end.mid.1 > 240 && end.bot.1 > 240,
            "p=1.0 must reveal 100% new blue everywhere: \(end)"
        )

        // 源码守卫: 禁止录屏 API (防权限弹窗) 与循环动画.
        let overlayFile = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BruceApp/AppearanceTransitionOverlay.swift")
        let overlaySource = try String(contentsOf: overlayFile, encoding: .utf8)
        for forbidden in ["CGWindowListCreateImage", "ScreenCaptureKit", "repeatForever"] {
            try expect(
                !overlaySource.contains(forbidden),
                "AppearanceTransitionOverlay.swift must not use \(forbidden)"
            )
        }
    }

    private static func exitForcesRemainingTasksAfterGracePeriod() throws {
        let runtime = Runtime()
        runtime.hasRunningTasks = true
        var graceAction: (@MainActor () -> Void)?
        var completionCount = 0
        let coordinator = ApplicationLifecycleCoordinator(
            runtime: runtime,
            scheduleGracePeriod: { action in graceAction = action }
        )

        coordinator.beginTermination {
            completionCount += 1
        }

        try expect(runtime.stopCount == 1, "exit did not stop scheduling")
        try expect(runtime.cancelCount == 1, "exit did not cancel tasks")
        try expect(completionCount == 0, "exit ignored the grace period")
        graceAction?()
        try expect(runtime.forceCount == 1, "exit did not force termination")
        try expect(completionCount == 1, "exit completion count is invalid")
    }

    private static func exitCompletesImmediatelyWithoutRunningTasks() throws {
        let runtime = Runtime()
        var completed = false
        let coordinator = ApplicationLifecycleCoordinator(
            runtime: runtime
        )
        coordinator.beginTermination {
            completed = true
        }
        try expect(completed, "idle exit should complete immediately")
        try expect(runtime.forceCount == 0, "idle exit forced a task")

        runtime.startSchedulerIfNeeded()
        runtime.startSchedulerIfNeeded()
        try expect(
            runtime.schedulerStartCount == 1,
            "scheduler started more than once"
        )
    }

    /// 用户取消退出后恢复调度: cancelTermination 调用 resumeScheduling,
    /// 后续刷新继续可用 (回归: 曾永久 stopped 导致刷新按钮失效).
    private static func cancelTerminationRestoresScheduling() throws {
        let runtime = Runtime()
        runtime.hasRunningTasks = true
        var graceAction: (@MainActor () -> Void)?
        let coordinator = ApplicationLifecycleCoordinator(
            runtime: runtime,
            scheduleGracePeriod: { action in graceAction = action }
        )

        coordinator.beginTermination { }
        try expect(graceAction != nil, "有运行任务时退出应先安排宽限期回调")
        try expect(runtime.stopCount == 1, "cancel 前应 stop scheduling")
        try expect(runtime.resumeCount == 0, "cancel 前不应 resume")

        // 用户取消退出
        coordinator.cancelTermination()
        try expect(runtime.resumeCount == 1, "取消退出应恢复调度")
        try expect(runtime.stopCount == 1, "取消退出不应重复 stop")

        // 再次取消无操作 (幂等)
        coordinator.cancelTermination()
        try expect(runtime.resumeCount == 1, "重复取消应幂等")
    }

    private static func metricSelectionNormalizes() throws {
        let config = MenuBarMetricConfiguration(rawValues: [
            MenuBarMetric.todayTokens.rawValue,
            MenuBarMetric.todayTokens.rawValue,
            "unknown",
            MenuBarMetric.averageRemainingQuota.rawValue,
            MenuBarMetric.todayCost.rawValue,
            MenuBarMetric.overallStatus.rawValue,
        ])
        try expect(
            config.metrics == [
                .todayTokens,
                .averageRemainingQuota,
                .todayCost,
            ],
            "menu bar metrics were not normalized"
        )
        try expect(
            MenuBarMetricConfiguration(rawValues: []).metrics
                == MenuBarMetricConfiguration.defaultMetrics,
            "empty menu bar metrics did not use defaults"
        )
    }

    private static func menuBarSummaryUsesValidQuotaWindows() throws {
        let artifact = agentUsageArtifact()
        let statuses: [DashboardModule: ModuleStatus] = [
            .agentUsage: ModuleStatus(state: .fresh, detail: nil),
        ]
        let summary = MenuBarSummaryBuilder().build(
            agentArtifact: artifact,
            moduleStatuses: statuses
        )
        try expect(
            summary.minimumRemainingQuota == 30,
            "minimum remaining quota is invalid"
        )
        try expect(
            summary.averageRemainingQuota == 50,
            "average remaining quota is invalid"
        )
        try expect(summary.todayTokens == 124_000, "today tokens are invalid")
        try expect(summary.todayCostUsd == 1.28, "today cost is invalid")
        try expect(
            summary.overallStatus == .fresh,
            "overall status priority is invalid"
        )
    }

    private static func metricFormatterUsesCompactValues() throws {
        let summary = MenuBarSummary(
            minimumRemainingQuota: 67.6,
            averageRemainingQuota: nil,
            todayTokens: 124_000,
            todayCostUsd: 1.28,
            overallStatus: .authRequired
        )
        let formatter = MenuBarMetricFormatter()
        try expect(
            formatter.string(
                for: .minimumRemainingQuota,
                summary: summary
            ) == "68%",
            "quota formatting is invalid"
        )
        try expect(
            formatter.string(for: .todayTokens, summary: summary) == "124k",
            "token formatting is invalid"
        )
        try expect(
            formatter.string(for: .todayCost, summary: summary) == "$1.28",
            "cost formatting is invalid"
        )
        try expect(
            formatter.string(
                for: .averageRemainingQuota,
                summary: summary
            ) == "--",
            "missing value formatting is invalid"
        )
        try expect(
            formatter.string(for: .overallStatus, summary: summary) == "需要授权",
            "status formatting is invalid"
        )
    }

    private static func menuBarContentUsesStableIconAndMetrics() throws {
        let summary = MenuBarSummary(
            minimumRemainingQuota: 67.6,
            averageRemainingQuota: 50,
            todayTokens: 124_000,
            todayCostUsd: 1.28,
            overallStatus: .fresh
        )
        let content = MenuBarStatusItemContentBuilder().build(
            metrics: [.todayTokens, .todayCost],
            summary: summary,
            isRefreshing: false
        )

        try expect(
            content.iconName == "gauge",
            "normal menu bar content must use a native gauge icon"
        )
        try expect(
            content.metricText == "124K / $1.28",
            "menu bar content must use Nothing compact metric formatting"
        )
        try expect(
            content.accessibilityLabel.contains("今日 Token 124K")
                && content.accessibilityLabel.contains("今日费用 $1.28"),
            "menu bar accessibility content must describe visible metrics"
        )
        try expect(
            abs((content.outerQuotaRatio ?? 0) - 0.50) < 0.001
                && abs((content.innerQuotaRatio ?? 0) - 0.676) < 0.001,
            "dual concentric quota ratios must map average and minimum quotas respectively"
        )
        // C183: 整体订阅单轨星规映射与三档色阶动力学校验
        try expect(
            abs((content.subscriptionQuotaRatio ?? 0) - 0.50) < 0.001,
            "subscription quota ratio must map average quota for single orbit gauge"
        )
        try expect(
            MenuBarQuotaTier.tier(for: 0.51) == .healthy,
            ">50% quota must be healthy tier (emerald green)"
        )
        try expect(
            MenuBarQuotaTier.tier(for: 0.50) == .warning,
            "50% quota must be warning tier (amber)"
        )
        try expect(
            MenuBarQuotaTier.tier(for: 0.20) == .warning,
            "20% quota must be warning tier (amber)"
        )
        try expect(
            MenuBarQuotaTier.tier(for: 0.19) == .critical,
            "<20% quota must be critical tier (red)"
        )

        // C180: Nothing 极客点阵主题自动切 T-4 极客等宽与斜杠弱化分隔符
        let nothingContent = MenuBarStatusItemContentBuilder().build(
            metrics: [.minimumRemainingQuota, .todayTokens, .todayCost],
            summary: summary,
            isRefreshing: false
        )
        try expect(
            nothingContent.metricText == "68% / 124K / $1.28",
            "nothing theme must format metrics with uppercase units and slash separators"
        )
    }

    private static func menuBarContentUsesRefreshAndFailureIcons() throws {
        let refreshing = MenuBarSummary(
            minimumRemainingQuota: nil,
            averageRemainingQuota: nil,
            todayTokens: nil,
            todayCostUsd: nil,
            overallStatus: .fresh
        )
        let refreshingContent = MenuBarStatusItemContentBuilder().build(
            metrics: [],
            summary: refreshing,
            isRefreshing: true
        )
        try expect(
            refreshingContent.iconName == "arrow.clockwise",
            "refreshing menu bar content must use the refresh icon"
        )

        let authRequired = MenuBarSummary(
            minimumRemainingQuota: nil,
            averageRemainingQuota: nil,
            todayTokens: nil,
            todayCostUsd: nil,
            overallStatus: .authRequired
        )
        let authContent = MenuBarStatusItemContentBuilder().build(
            metrics: [.overallStatus],
            summary: authRequired,
            isRefreshing: false
        )
        try expect(
            authContent.iconName == "exclamationmark.triangle",
            "authorization-required menu bar content must use the warning icon"
        )

        let failed = MenuBarSummary(
            minimumRemainingQuota: nil,
            averageRemainingQuota: nil,
            todayTokens: nil,
            todayCostUsd: nil,
            overallStatus: .failed
        )
        let failedContent = MenuBarStatusItemContentBuilder().build(
            metrics: [.overallStatus],
            summary: failed,
            isRefreshing: false
        )
        try expect(
            failedContent.iconName == "xmark.circle",
            "failed menu bar content must use the failure icon"
        )
    }

    /// C203: 菜单栏图标高频重绘压力回归 —— drawingHandler 闭包内只绘制不测量.
    ///
    /// 背景: `attrString.size()` 走 NSStringDrawingEngine 的 CoreText 排版测量路径,
    /// 在 NSImage drawingHandler 的离屏上下文中偶发属性字典插 nil (SIGABRT, 每天多次自退).
    /// 本用例按修复后的模式 (缓存字体 + 闭包内仅 `draw(in:)`, 排版高度经字体度量推导)
    /// 高频光栅化双主题指标文本, 断言全程稳定出图.
    private static func menuBarImageRenderingSurvivesHighFrequencyRedraw() throws {
        let nothingFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)
        let nothingTexts = ["68% / 124K / $1.28", "9% / 2.4M / $240", "-- / -- / --"]

        for iteration in 0..<2_000 {
            let font = nothingFont
            let text = nothingTexts[iteration % nothingTexts.count]
            let canvas = NSSize(width: 96, height: 22)

            let image = NSImage(size: canvas, flipped: false) { _ in
                let attrString = NSMutableAttributedString(
                    string: text,
                    attributes: [
                        .font: font,
                        .foregroundColor: NSColor.white,
                    ]
                )
                let baselineY = round((canvas.height - font.capHeight) / 2.0 + font.descender)
                let textRect = NSRect(
                    x: 25,
                    y: max(0, baselineY),
                    width: max(0, canvas.width - 25),
                    height: ceil(font.ascender + abs(font.descender))
                )
                attrString.draw(in: textRect)
                return true
            }

            guard let rasterized = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw TestFailure.expectation(
                    "menu bar image rasterization returned nil at iteration \(iteration)"
                )
            }
            try expect(
                rasterized.width > 0 && rasterized.height > 0,
                "menu bar image rasterization must produce a non-empty bitmap at iteration \(iteration)"
            )
        }
    }

    private static func dashboardPlacementFallsBackFromInvalidStatusItemCoordinates() throws {
        let visibleFrame = CGRect(x: 65, y: 0, width: 1855, height: 1050)
        let screenFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let invalidMacOS27Anchor = CGRect(x: 8, y: -14, width: 22.5, height: 29)
        let fallback = DashboardPanelPlacementResolver.resolve(
            anchorRect: invalidMacOS27Anchor,
            panelSize: CGSize(width: 440, height: 880),
            visibleFrame: visibleFrame,
            screenFrame: screenFrame
        )
        try expect(
            fallback.usedFallbackAnchor,
            "invalid status item coordinates must use a fallback anchor"
        )
        try expect(
            fallback.origin == CGPoint(x: 1472, y: 162),
            "fallback dashboard placement is not inside the visible frame"
        )

        let validAnchor = CGRect(x: 1450, y: 1050, width: 22.5, height: 29)
        let anchored = DashboardPanelPlacementResolver.resolve(
            anchorRect: validAnchor,
            panelSize: CGSize(width: 440, height: 880),
            visibleFrame: visibleFrame,
            screenFrame: screenFrame
        )
        try expect(
            !anchored.usedFallbackAnchor,
            "valid status item coordinates must remain the panel anchor"
        )
        try expect(
            anchored.origin == CGPoint(x: 1241.25, y: 162),
            "valid dashboard placement changed unexpectedly"
        )
    }

    private static func agentUsageArtifact() -> JSONValue {
        let tokenBucket: JSONValue = .object([
            "input": .integer(100_000),
            "output": .integer(24_000),
            "cacheRead": .integer(0),
            "cacheCreation": .integer(0),
            "total": .integer(124_000),
        ])
        let agent: JSONValue = .object([
            "id": .string("fixture-agent"),
            "name": .string("Fixture Agent"),
            "status": .string("ok"),
            "today": tokenBucket,
            "daily": .array([]),
            "hours": .array(Array(repeating: .integer(0), count: 24)),
            "todayCostUsd": .double(1.28),
        ])
        let activeService: JSONValue = .object([
            "id": .string("active"),
            "name": .string("Active"),
            "status": .string("ok"),
            "windows": .array([
                .object(["usedPercent": .integer(30)]),
                .object(["usedPercent": .double(70)]),
                .object(["usedPercent": .integer(130)]),
            ]),
        ])
        let failedService: JSONValue = .object([
            "id": .string("failed"),
            "name": .string("Failed"),
            "status": .string("error"),
            "windows": .array([
                .object(["usedPercent": .integer(99)]),
            ]),
        ])
        return .object([
            "schemaVersion": .integer(1),
            "module": .string("agent-usage"),
            "generatedAt": .string("2026-07-30T00:00:00Z"),
            "agents": .array([agent]),
            "services": .array([activeService, failedService]),
            "totalCostUsd": .double(1.28),
        ])
    }

    // MARK: - T22 欢迎向导双端对拍

    private struct WelcomeParityFixture: Decodable {
        struct PresentCase: Decodable {
            let name: String
            let welcomeCompletedVersion: Int?
            let consentConfirmed: Bool
            let keychainAccessConfigured: Bool
            let expected: Bool
        }
        struct ReadyCase: Decodable {
            let readyCount: Int
            let expected: String
        }
        struct MetricsCase: Decodable {
            let isNothingTheme: Bool
            let iconOnly: Bool
            let expected: String
        }
        let copy: [String: String]
        let shouldPresentWelcomeCases: [PresentCase]
        let readySourcesSummaryCases: [ReadyCase]
        let menuBarPreviewMetricsCases: [MetricsCase]
    }

    private static func welcomeOnboardingPresentationMatchesParityFixture() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // NativeLifecycleHarness.swift -> NativeLifecycleHarness/
            .deletingLastPathComponent() // -> Harnesses/
            .deletingLastPathComponent() // -> Tests/
            .deletingLastPathComponent() // -> macos/
            .deletingLastPathComponent() // -> apps/
            .deletingLastPathComponent() // -> repoRoot
        let fixtureURL = repoRoot.appendingPathComponent("tests/fixtures/welcome-onboarding-parity/cases.json")
        let data = try Data(contentsOf: fixtureURL)
        let fixture = try JSONDecoder().decode(WelcomeParityFixture.self, from: data)

        try expect(fixture.copy["windowTitle"] == WelcomeCopy.windowTitle, "windowTitle mismatch")
        try expect(fixture.copy["privacyTitle"] == WelcomeCopy.privacyTitle, "privacyTitle mismatch")
        try expect(fixture.copy["step1NavTitle"] == WelcomeCopy.step1NavTitle, "step1NavTitle mismatch")
        try expect(fixture.copy["step2NavTitle"] == WelcomeCopy.step2NavTitle, "step2NavTitle mismatch")
        try expect(fixture.copy["step3NavTitle"] == WelcomeCopy.step3NavTitle, "step3NavTitle mismatch")
        try expect(fixture.copy["step1PrimaryButton"] == WelcomeCopy.step1PrimaryButton, "step1PrimaryButton mismatch")
        try expect(fixture.copy["step3FinishButton"] == WelcomeCopy.step3FinishButton, "step3FinishButton mismatch")
        try expect(fixture.copy["settingsRowTitle"] == WelcomeCopy.settingsRowTitle, "settingsRowTitle mismatch")
        try expect(fixture.copy["settingsRowSubtitle"] == WelcomeCopy.settingsRowSubtitle, "settingsRowSubtitle mismatch")
        try expect(fixture.copy["settingsReopenButton"] == WelcomeCopy.settingsReopenButton, "settingsReopenButton mismatch")

        for item in fixture.shouldPresentWelcomeCases {
            let actual = WelcomeOnboardingPresentation.shouldPresentWelcome(
                welcomeCompletedVersion: item.welcomeCompletedVersion,
                consentConfirmed: item.consentConfirmed,
                keychainAccessConfigured: item.keychainAccessConfigured
            )
            try expect(actual == item.expected, "shouldPresentWelcome mismatch for \(item.name)")

            var config = OnboardingConfiguration()
            config.welcomeCompletedVersion = item.welcomeCompletedVersion
            config.consentVersion = item.consentConfirmed ? 1 : nil
            config.keychainAccessConfigured = item.keychainAccessConfigured
            try expect(
                config.shouldPresentWelcomeOnStartup() == item.expected,
                "OnboardingConfiguration.shouldPresentWelcomeOnStartup mismatch for \(item.name)"
            )
        }

        for item in fixture.readySourcesSummaryCases {
            try expect(
                WelcomeOnboardingPresentation.readySourcesSummary(readyCount: item.readyCount) == item.expected,
                "readySourcesSummary mismatch for \(item.readyCount)"
            )
        }

        // C271: 仅 Nothing 格式仍可达; 旧 Fluent 格式用例随主题退役跳过.
        for item in fixture.menuBarPreviewMetricsCases where item.isNothingTheme {
            try expect(
                WelcomeOnboardingPresentation.menuBarPreviewMetricsText(
                    iconOnly: item.iconOnly
                ) == item.expected,
                "menuBarPreviewMetricsText mismatch"
            )
        }
    }

    /// T55: Token 用量卡重设计（H1 无左上眉标 / T1 升温 / 静态按月 / 移除卡内模型排行 / 热力图 P1+A1）
    /// 与设置中心「模型用量」L1 双栏融合 + S3 折叠探针摘要的源码守卫.
    private static func tokenCardRedesignAndWorkbenchGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let hero = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Views/UsageHeroCard.swift"),
            encoding: .utf8
        )
        try expect(!hero.contains("今日消耗"), "T55: UsageHeroCard 双模式不得渲染「今日消耗」眉标")
        try expect(!hero.contains("modelUsageSection"), "T55: UsageHeroCard 不得残留卡内模型用量排行区块")
        try expect(!hero.contains("点击查看该月模型用量"), "T55: 按月芯片必须为纯静态只读，不得含点击联动")
        try expect(hero.contains("heroStyle(for: viewModel.totalTokens)"), "T55: Hero 必须走 ThemeSpec T1 升温色样式")
        try expect(hero.contains("NSTrackingArea"), "T55: 热力图必须经单宿主 NSTrackingArea 追踪悬停")
        try expect(hero.contains("static let edgeInset: CGFloat"), "T55: 热力图必须保留四边安全留白防首末列悬停描边被裁切")
        try expect(hero.contains("playWaveEntrance") && hero.contains("updateTodayPulse"), "T55: 热力图必须接入 A1 波浪入场与今日脉动")
        try expect(hero.contains("panelVisible") && hero.contains("!motionSuppressed"), "T55: 热力图动效必须受 panelVisible 与 motionSuppressed 门控")
        try expect(hero.contains("onOpenModelUsage") && hero.contains("模型排行"), "T55: Token 卡必须保留「模型排行 →」深链入口")

        let menuBar = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/MenuBarViews.swift"),
            encoding: .utf8
        )
        try expect(
            menuBar.components(separatedBy: "onOpenModelUsage: openModelUsageSettings").count - 1 == 3,
            "T55: MenuBarViews 全部三处 UsageHeroCard 装配点均须接入 openModelUsageSettings 深链"
        )

        let workbench = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Settings/AgentUsageWorkbenchView.swift"),
            encoding: .utf8
        )
        try expect(workbench.contains("DualColumnSplitLayout") && workbench.contains("lockedHeight = bounds.height"), "T55: 设置页「模型用量」必须采用左右等高 L1 首屏双栏融合布局")
        try expect(workbench.contains("analyticsModelRanking(period: rankingPeriod)"), "T55: 设置页模型排行必须接入独立周期纯函数")
        try expect(workbench.contains("probesExpanded || hasIssues"), "T55: S3 会话探针必须常态折叠并在异常时自动展开")

        let modelCard = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Settings/CanonicalModelAnalyticsCard.swift"),
            encoding: .utf8
        )
        // C309: 细滚动条桥接抽为共享组件 SlimOverlayScrollSupport，与 Agent 表现卡复用同一实现
        let slimScrollSupport = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Settings/SlimOverlayScrollSupport.swift"),
            encoding: .utf8
        )
        try expect(
            modelCard.contains("模型用量排行")
                && modelCard.contains("WorkbenchModelRankingPeriod")
                && modelCard.contains("ScrollView(.vertical, showsIndicators: false)")
                && modelCard.contains(".scrollIndicators(.hidden)")
                && modelCard.contains("SlimOverlayScrollBridge")
                && slimScrollSupport.contains("scrollView.scrollerStyle = .overlay")
                && slimScrollSupport.contains("scrollView.hasVerticalScroller = false")
                && modelCard.contains("SlimOverlayScrollbar")
                && modelCard.contains(".onHover")
                && !modelCard.contains("Timer.")
                && !modelCard.contains("showsIndicators: true")
                && !modelCard.contains("同步上方")
                && !modelCard.contains("展开全部")
                && !modelCard.contains("(\"合并\", true)")
                && !modelCard.contains("(\"原始\", false)")
                && !modelCard.contains("rawSourceRow"),
            "T55/C290: CanonicalModelAnalyticsCard 必须移除合并/原始切换并将周期单行齐平顶栏，同时保持零抖动极细悬停悬浮滚动条"
        )

        let timelineCard = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Settings/TimelineChartCard.swift"),
            encoding: .utf8
        )
        try expect(
            timelineCard.contains("displayedXAxisTicks")
                && timelineCard.contains("anchor = .topTrailing")
                && timelineCard.contains("%.0fB")
                && timelineCard.contains(".interpolationMethod(.monotone)")
                && timelineCard.contains(".onContinuousHover")
                && timelineCard.contains("TimelineHoverPresentation.computeCardPlacement")
                && timelineCard.contains("TimelineHoverPresentation.resolveSeriesColorHexes")
                && timelineCard.contains("plotAveragePill")
                && timelineCard.contains(".allowsHitTesting(false)")
                && !timelineCard.contains("WrappingFlowLayout")
                && !timelineCard.contains("bottomSummaryStrip")
                && !timelineCard.contains("(\"折线\"")
                && !timelineCard.contains("(\"面积\"")
                && !timelineCard.contains(".catmullRom")
                && !timelineCard.contains("ScrollView(.horizontal, showsIndicators: false)"),
            "C290: TimelineChartCard 必须为单行零抖动顶栏、默认 monotone 面积图、无图例无底部条、含绘区右上角均值微标与图内悬浮用量卡"
        )
    }

    /// C287: 四模式异步反馈策略参数、状态机边界、四态 Toast 通道与选择性接入源码守卫.
    private static func asyncFeedbackMotionAndIntegrationGuards() throws {
        // 1. 推荐参数常量单一真源校验
        try expect(abs(FeedbackMotionConstants.loadingDelay - 0.30) < 1e-9, "loadingDelay must be 300ms")
        try expect(abs(FeedbackMotionConstants.loadingMinimumDisplay - 0.50) < 1e-9, "loadingMinimumDisplay must be 500ms")
        try expect(abs(FeedbackMotionConstants.spinnerTurnDuration - 0.64) < 1e-9, "spinnerTurnDuration must be 640ms")
        try expect(abs(FeedbackMotionConstants.skeletonDelay - 0.30) < 1e-9, "skeletonDelay must be 300ms")
        try expect(abs(FeedbackMotionConstants.skeletonShimmerPeriod - 1.20) < 1e-9, "skeletonShimmerPeriod must be 1.2s")
        try expect(abs(FeedbackMotionConstants.skeletonRowStagger - 0.04) < 1e-9, "skeletonRowStagger must be 40ms")
        try expect(abs(FeedbackMotionConstants.progressRevealDelay - 0.50) < 1e-9, "progressRevealDelay must be 0.5s")
        try expect(abs(FeedbackMotionConstants.progressETADelay - 1.00) < 1e-9, "progressETADelay must be 1.0s")
        try expect(abs(FeedbackMotionConstants.optimisticShakeAmplitude - 6.0) < 1e-9, "optimisticShakeAmplitude must be 6px")

        // 2. LoadingVisibilityGate: 300ms 门槛 + 500ms 最短保持 + 代次隔离
        var gate = LoadingVisibilityGate()
        let g1 = gate.begin(at: 10.0)
        try expect(!gate.evaluateDelayElapsed(at: 10.29, generation: g1), "must not show before 300ms")
        let quickHold = gate.end(at: 10.25, generation: g1)
        try expect(quickHold == 0 && !gate.isVisible, "loading <300ms must never display or hold")

        let g2 = gate.begin(at: 20.0)
        try expect(gate.evaluateDelayElapsed(at: 20.30, generation: g2), "must show at 300ms")
        try expect(gate.isVisible, "gate must be visible after 300ms")
        // 旧代次结束调用不得影响新周期
        try expect(gate.end(at: 20.40, generation: g1) == 0 && gate.isVisible, "stale generation must be ignored")
        // 显现仅 150ms 就加载完毕 -> 剩余保持 350ms
        let hold = gate.end(at: 20.45, generation: g2)
        try expect(abs(hold - 0.35) < 1e-6 && gate.isVisible, "must hold remaining 350ms to reach 500ms minimum, got \(hold)")
        try expect(!gate.finishHold(at: 20.75, generation: g2) && gate.isVisible, "must stay visible before 500ms")
        try expect(gate.finishHold(at: 20.80, generation: g2) && !gate.isVisible, "must hide once 500ms elapsed")

        let g3 = gate.begin(at: 30.0)
        try expect(gate.evaluateDelayElapsed(at: 30.30, generation: g3), "g3 shows at 300ms")
        let zeroHold = gate.end(at: 30.90, generation: g3)
        try expect(zeroHold == 0 && !gate.isVisible, "visible >=500ms must hide immediately")

        // 3. SpinnerTurnPolicy: 640ms/圈, 至少转满一圈并停在整圈
        let p0 = SpinnerTurnPolicy.completionPlan(elapsed: 0.0)
        try expect(p0.totalTurns == 1 && p0.targetDegrees == 360.0 && abs(p0.remainingDuration - 0.64) < 1e-6, "0ms -> 1 full turn")
        let pFast = SpinnerTurnPolicy.completionPlan(elapsed: 0.12)
        try expect(pFast.totalTurns == 1 && pFast.targetDegrees == 360.0 && abs(pFast.remainingDuration - 0.52) < 1e-6, "120ms -> finish first turn")
        let pExact = SpinnerTurnPolicy.completionPlan(elapsed: 0.64)
        try expect(pExact.totalTurns == 1 && pExact.targetDegrees == 360.0 && pExact.remainingDuration < 1e-6, "640ms -> stop on exact 1st turn")
        let pSecond = SpinnerTurnPolicy.completionPlan(elapsed: 0.80)
        try expect(pSecond.totalTurns == 2 && pSecond.targetDegrees == 720.0 && abs(pSecond.remainingDuration - 0.48) < 1e-6, "800ms -> finish 2nd turn")

        // 4. SkeletonRevealPolicy: 40ms 逐行错峰 + 12 行上限 + 动效抑制归零
        try expect(SkeletonRevealPolicy.rowDelay(index: 0, motionSuppressed: false) == 0, "row 0 has 0 delay")
        try expect(abs(SkeletonRevealPolicy.rowDelay(index: 3, motionSuppressed: false) - 0.12) < 1e-9, "row 3 has 120ms delay")
        try expect(abs(SkeletonRevealPolicy.rowDelay(index: 25, motionSuppressed: false) - 0.48) < 1e-9, "rows beyond cap clamp to 480ms")
        try expect(SkeletonRevealPolicy.rowDelay(index: 5, motionSuppressed: true) == 0, "motionSuppressed zeroes stagger")

        // 5. ProgressETACalculator: 0.5s 显露 + 1.0s 后给出平滑剩余时间
        var tracker = ProgressETACalculator()
        tracker.reset(startedAt: 100.0)
        let early = tracker.update(fraction: 0.10, at: 100.25)
        try expect(!early.isVisible && early.remainingText == nil, "progress must stay hidden before 0.5s")
        let halfSec = tracker.update(fraction: 0.20, at: 100.55)
        try expect(halfSec.isVisible && halfSec.remainingText == nil, "progress shows at 0.5s without ETA before 1s")
        let oneSec = tracker.update(fraction: 0.25, at: 101.0)
        try expect(oneSec.isVisible && oneSec.remainingSeconds != nil && oneSec.remainingText != nil, "ETA appears at 1.0s")
        try expect(ProgressETACalculator.formatRemaining(0.4) == "即将完成", "sub-second ETA")
        try expect(ProgressETACalculator.formatRemaining(12.2) == "剩余约 13 秒", "seconds ETA")
        try expect(ProgressETACalculator.formatRemaining(120.0) == "剩余约 2 分钟", "exact minutes ETA")
        try expect(ProgressETACalculator.formatRemaining(85.0) == "剩余约 1 分 25 秒", "minutes + seconds ETA")

        // 6. OptimisticShakeCurve: 起点/终点归零, 首峰精确 ±6px, 全程有界
        try expect(OptimisticShakeCurve.offset(progress: 0) == 0, "shake starts at 0")
        try expect(OptimisticShakeCurve.offset(progress: 1) == 0, "shake ends at 0")
        let firstPeak = OptimisticShakeCurve.offset(progress: 1.0 / 12.0)
        try expect(abs(firstPeak - 6.0) < 1e-6, "shake first peak must be +6px, got \(firstPeak)")
        for step in 0...100 {
            let v = OptimisticShakeCurve.offset(progress: Double(step) / 100.0)
            try expect(abs(v) <= 6.0 + 1e-9, "shake must stay within ±6px, got \(v)")
        }

        // 7. AppModel 四语义 Toast 通道与 settingsErrorMessage 向后兼容
        let toastModel = AppModel()
        toastModel.setSettingsError("测试警告")
        try expect(
            toastModel.settingsErrorMessage == "测试警告"
                && toastModel.settingsToast?.message == "测试警告"
                && toastModel.settingsToast?.tone == .warn,
            "setSettingsError must populate both settingsErrorMessage and warn toast"
        )
        toastModel.postSettingsToast("保存完成", tone: .ok)
        try expect(
            toastModel.settingsErrorMessage == nil
                && toastModel.settingsToast?.message == "保存完成"
                && toastModel.settingsToast?.tone == .ok,
            "ok toast must clear error message and publish ok tone"
        )
        toastModel.postDashboardToast("全部数据已刷新", tone: .ok)
        try expect(toastModel.dashboardToast?.message == "全部数据已刷新", "dashboard toast must publish")
        toastModel.clearDashboardToast()
        try expect(toastModel.dashboardToast == nil, "clearDashboardToast must clear state")

        // 8. 源码集成守卫
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        func source(_ rel: String) throws -> String {
            try String(contentsOf: macos.appendingPathComponent(rel), encoding: .utf8)
        }
        let feedbackComponents = try source("Sources/BruceApp/AsyncFeedbackComponents.swift")
        for forbidden in [".repeatForever(", "Timer.scheduledTimer", "Timer(", "interfaceStyle ==", "case .nothing", "case .native", "case .graphite", "case .pine"] {
            try expect(!feedbackComponents.contains(forbidden), "C287: AsyncFeedbackComponents 不得包含 \(forbidden)")
        }

        let requestLog = try source("Sources/BruceApp/Settings/RequestLogView.swift")
        let requestLogStats = try source("Sources/BruceApp/Settings/RequestLogStatsTableView.swift")
        try expect(
            !requestLog.contains("ProgressView(\"正在加载…\")")
                && !requestLogStats.contains("ProgressView(\"正在加载…\")")
                && requestLog.contains("DelayedLoadingGateObserver")
                && requestLog.contains("entriesSkeletonList")
                && requestLog.contains(".skeletonRowReveal(")
                && requestLogStats.contains("statsSkeletonList")
                && requestLogStats.contains(".skeletonRowReveal("),
            "C287: 请求日志三页签必须用 300ms/500ms 骨架屏与 40ms 逐行替换取代裸 ProgressView"
        )

        let updateCard = try source("Sources/BruceApp/Settings/SoftwareUpdateCard.swift")
        let settingsRoot = try source("Sources/BruceApp/SettingsView.swift")
        let maintenance = try source("Sources/BruceApp/SettingsView+MaintenancePane.swift")
        try expect(
            updateCard.contains("ProgressETACalculator")
                && settingsRoot.contains("ProgressETACalculator")
                && maintenance.contains("diagnosticExportETACalculator")
                && maintenance.contains("exportWithProgress("),
            "C287: 软件更新下载与诊断导出必须接入 0.5s/1s ProgressETACalculator"
        )

        let menuBarSrc = try source("Sources/BruceApp/MenuBarViews.swift")
        let footerSection = menuBarSrc.components(separatedBy: "private var actionFooter:").dropFirst().first ?? ""
        try expect(
            footerSection.contains("DashboardFloatingToastPill(")
                && footerSection.contains(".overlay(alignment: .center)"),
            "C287: 看板刷新完成提示胶囊必须居中挂在 actionFooter 空位，不遮挡上方卡片"
        )

        let subPane = try source("Sources/BruceApp/SettingsView+SubscriptionPane.swift")
        let genPane = try source("Sources/BruceApp/SettingsView+GeneralPane.swift")
        let welcome = try source("Sources/BruceApp/WelcomeOnboardingView.swift")
        try expect(
            !subPane.contains("subscriptionEnabledToggle")
                && genPane.contains(".optimisticRowFeedback(")
                && welcome.contains(".optimisticRowFeedback("),
            "C287/C291: 订阅顶栏移除启用勾选框，通用页开关与引导导入行必须保留 optimisticRowFeedback"
        )
    }

    /// T60: Agent 用量卡重设计 (C + C3 + A1) 纯图标相连页签、三区平铺、Nothing 顶栏圆角实底与收起态芯片守卫.
    private static func agentUsageCardRedesignGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let card = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Views/HourlyLineCard.swift"),
            encoding: .utf8
        )
        try expect(
            card.contains("FolderTabOpenBottomStroke")
                && card.contains("square.grid.2x2.fill")
                && card.contains("theme.folderTabUsesTrueColor")
                && card.contains("theme.folderTabShowsTopAccent")
                && card.contains("roundedFilled: true")
                && card.contains(".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)"),
            "T60/C294: HourlyLineCard 必须采用单层纯图标相连文件夹页签，且未选中底线须撑满页签高度并贴底对齐"
        )
        try expect(
            card.contains("tokenCompositionStrip")
                && card.contains("fullWidthModelsSection")
                && card.contains("projectChipsSection")
                && card.contains("allAgentLeaderboardSection")
                && card.contains("kpiThreeRow"),
            "T60: HourlyLineCard 必须实现全部页 A1 与单页 C3 三区平铺布局及统一 3-KPI"
        )
        try expect(
            card.contains("FullTurnSpinningIcon")
                && card.contains("emptyTodayState")
                && card.contains("viewModel.rows.prefix(3)")
                && !card.contains("import Charts"),
            "T60: HourlyLineCard 必须保留正文刷新与空态, 并使用零 Charts 形变风险的 Top-3 芯片收起态"
        )

        let badge = try String(
            contentsOf: macos.appendingPathComponent("Sources/BruceApp/Views/AgentBrandBadge.swift"),
            encoding: .utf8
        )
        try expect(
            badge.contains("var roundedFilled: Bool = false")
                && badge.contains("theme.agentFilledGlyphColor(agentID)"),
            "T60: AgentBrandBadge 必须支持顶栏圆角实底模式并走 ThemeSpec 自动高对比度图形色"
        )
    }

    /// C292: 预警气泡四主题接入、30pt 图标 / 308pt 宽度 / 10pt 顶栏间隔与柔落微浮动画源码守卫.
    private static func quotaAlertBubbleFourThemeAndSoftDropGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        func source(_ rel: String) throws -> String {
            try String(contentsOf: macos.appendingPathComponent(rel), encoding: .utf8)
        }

        let bubbleView = try source("Sources/BruceApp/Views/QuotaAlertBubbleView.swift")
        try expect(
            !bubbleView.contains("BubbleNothingTokens")
                && bubbleView.contains("QuotaAlertBubbleLayout.width")
                && bubbleView.contains("QuotaAlertBubbleLayout.iconSize")
                && bubbleView.contains("theme.alertBubbleRadius")
                && bubbleView.contains("theme.meter")
                && bubbleView.contains("theme.levelMark(")
                && bubbleView.contains("theme.levelInk(")
                && bubbleView.contains("@Environment(\\.motionSuppressed)"),
            "C292: QuotaAlertBubbleView 必须移除硬编码 Nothing 色表并全面消费 ThemeSpec 与 motionSuppressed"
        )

        let bubblePanel = try source("Sources/BruceApp/QuotaAlertBubblePanel.swift")
        try expect(
            bubblePanel.contains("QuotaAlertBubblePlacementResolver.resolve(")
                && bubblePanel.contains("QuotaAlertBubblePlacementResolver.enterStartOrigin(")
                && bubblePanel.contains("QuotaAlertBubblePlacementResolver.exitEndOrigin(")
                && bubblePanel.contains("QuotaAlertBubbleMotion.enterDuration")
                && bubblePanel.contains("QuotaAlertBubbleMotion.exitDuration")
                && bubblePanel.contains("DashboardPanelSurfacePolicy.resolveAlertBubble(")
                && bubblePanel.contains("NSGlassEffectView")
                && bubblePanel.contains("transitionGeneration")
                && bubblePanel.contains("panel.contentViewController = nil"),
            "C292: QuotaAlertBubblePanel 必须接入 10pt 锚点定位、柔落微浮动画、四主题玻璃表面、代际防竞态与离窗卸载"
        )

        let controller = try source("Sources/BruceApp/MenuBarStatusItemController.swift")
        try expect(
            controller.contains("theme: coordinator.resolvedTheme,")
                && controller.contains("motionSuppressed: coordinator.motionSuppressed,"),
            "C292: MenuBarStatusItemController.showStatusAlertBubble 必须透传 resolvedTheme 与 motionSuppressed"
        )
    }

    /// T61: 欢迎向导 Step 1 探针归一化（Antigravity CLI/IDE 聚合、零伪造就绪态）与右侧活体看板预览构建单测.
    private static func welcomeLocalSourceNormalizationAndPreviewBuilder() throws {
        // 1. 尚未扫描 (probes == nil) 不得伪造任何 .available
        let emptyNormalized = WelcomeLocalSourceNormalizer.normalize(probes: nil)
        try expect(emptyNormalized.count == 11, "T61: 标准探测项应为 11 项 (含合并后的 Antigravity 与 CC Switch)")
        try expect(
            WelcomeLocalSourceNormalizer.readyCount(in: emptyNormalized) == 0,
            "T61: 探针缺失时不得伪造就绪态"
        )
        let agEmpty = emptyNormalized.first(where: { $0.id == "antigravity" })
        try expect(
            agEmpty?.agentID == "antigravity"
                && agEmpty?.subBadge == "CLI · IDE"
                && agEmpty?.isReady == false,
            "T61: Antigravity 元数据必须独立登记且绑定 antigravity 图标与 CLI · IDE 角标"
        )

        // 2. Antigravity 双根任一可用即就绪, 且合并为单条不重复
        let cliOnly = WelcomeLocalSourceNormalizer.normalize(probes: [
            DependencyProbe(kind: .sessionDirectory, status: .available, detail: "Claude Code"),
            DependencyProbe(kind: .sessionDirectory, status: .available, detail: "Antigravity CLI"),
            DependencyProbe(kind: .sessionDirectory, status: .missing, detail: "Antigravity IDE"),
            DependencyProbe(kind: .sqliteDatabase, status: .available, detail: SQLiteSchemaProfile.ccSwitch.displayName),
        ])
        try expect(cliOnly.count == 11, "T61: Antigravity CLI/IDE 双根必须合并为单条")
        try expect(
            cliOnly.first(where: { $0.id == "antigravity" })?.isReady == true,
            "T61: Antigravity CLI 可用时合并项必须就绪"
        )
        try expect(
            WelcomeLocalSourceNormalizer.readyCount(in: cliOnly) == 3,
            "T61: Claude Code + Antigravity + CC Switch 应统计为 3 个就绪源"
        )

        let ideOnly = WelcomeLocalSourceNormalizer.normalize(probes: [
            DependencyProbe(kind: .sessionDirectory, status: .missing, detail: "Antigravity CLI"),
            DependencyProbe(kind: .sessionDirectory, status: .available, detail: "Antigravity IDE"),
        ])
        try expect(
            ideOnly.first(where: { $0.id == "antigravity" })?.isReady == true,
            "T61: Antigravity IDE 可用时合并项同样必须就绪"
        )

        // 3. 收起仅展示就绪, 展开将就绪置前避免顶部跳动
        let collapsed = WelcomeLocalSourceNormalizer.visibleItems(from: cliOnly, showAll: false)
        let expanded = WelcomeLocalSourceNormalizer.visibleItems(from: cliOnly, showAll: true)
        try expect(collapsed.count == 3 && collapsed.allSatisfy(\.isReady), "T61: 默认收起仅展示就绪源")
        try expect(
            expanded.count == 11 && Array(expanded.prefix(3)) == collapsed,
            "T61: 展开全部时已就绪行必须固定在前且包含全部 11 项"
        )

        // 4. 右侧活体看板预览构建: 待机态 -> 激活态 -> 已连服务商联动 -> 真实数据优先
        let emptyPanel = PanelViewModel(usage: nil, subscription: nil, hourly: nil, diagnostics: [])
        let standby = WelcomeDashboardPreviewBuilder.build(
            livePanel: emptyPanel,
            activated: false,
            connectedProviderIDs: [],
            readyAgentIDs: ["claude-code", "antigravity"]
        )
        try expect(
            standby.usageStack.totalTokens == 0
                && standby.usageStack.costText == nil
                && standby.runningAgentCount == 0
                && standby.menuBarMetricsText == "Bruce",
            "T61: 未激活时右侧预览必须处于待机态 (0 / Bruce)"
        )

        let active = WelcomeDashboardPreviewBuilder.build(
            livePanel: emptyPanel,
            activated: true,
            connectedProviderIDs: [.deepseek, .kimi],
            readyAgentIDs: ["claude-code", "codex", "antigravity"]
        )
        try expect(
            active.usageStack.totalTokens > 0
                && active.usageStack.monthly.isEmpty
                && !active.usageTabbed.monthly.isEmpty
                && !active.usageTabbed.heatmap.isEmpty
                && active.runningAgentCount == 3
                && active.menuBarMetricsText.contains("% / "),
            "T61: 激活后级联预览须裁剪按月/热力图以控高, 单卡保留完整明细并更新菜单栏指标"
        )
        try expect(
            active.subscription.sections.map(\.badgeProviderID) == ["deepseek", "kimi"],
            "T61: Step 2 新连接的服务商必须即时反映在右侧订阅预览段"
        )

        let liveUsage = UsageHeroViewModel(
            totalTokens: 58_000_000,
            costText: "≈ ¥4.10",
            breakdown: [UsageBreakdownItem(label: "输入", value: 2_000_000)],
            days: [],
            legend: [],
            isLive: true,
            heatmap: [],
            monthly: [UsageMonthlyTotal(label: "12月", totalText: "1.2B", isCurrent: true, key: "2026-12")]
        )
        let livePanel = PanelViewModel(usage: liveUsage, subscription: nil, hourly: nil, diagnostics: [])
        let livePreview = WelcomeDashboardPreviewBuilder.build(
            livePanel: livePanel,
            activated: true,
            connectedProviderIDs: [],
            readyAgentIDs: ["claude-code"]
        )
        try expect(
            livePreview.usageStack.totalTokens == 58_000_000
                && livePreview.usageStack.monthly.isEmpty
                && livePreview.usageTabbed.monthly.count == 1,
            "T61: 真实采集有数据时右侧预览必须优先展示真实用量"
        )
    }

    /// T61: 方案 B 极简去噪版欢迎向导（840×540、Step 2 原地连接不断流、四主题零分支、实景看板复用）源码守卫.
    private static func welcomeOnboardingRedesignVariantBGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        func source(_ rel: String) throws -> String {
            try String(contentsOf: macos.appendingPathComponent(rel), encoding: .utf8)
        }

        let welcome = try source("Sources/BruceApp/WelcomeOnboardingView.swift")
        let preview = try source("Sources/BruceApp/WelcomeLivePreviewCanvas.swift")
        let inlineForm = try source("Sources/BruceApp/WelcomeInlineProviderForm.swift")
        let agySheet = try source("Sources/BruceApp/Settings/ProviderConfigSheet.swift")
        let accountFields = try source("Sources/BruceApp/Settings/SubscriptionAccountFields.swift")
        let agyPane = try source("Sources/BruceApp/SettingsView+SubscriptionPane.swift")
        try expect(
            inlineForm.contains("SubscriptionAccountFields(")
                && inlineForm.contains("onConnected(.googleOne)")
                && agySheet.contains("SubscriptionAccountFields(")
                && accountFields.contains("GoogleOneLoginFields(onImported:")
                && agySheet.contains("GoogleOneLoginFields(expectedID: accountID")
                && agySheet.contains("coordinator.loginGoogleOne(expectedID: expectedID)")
                && agySheet.contains("coordinator.importGoogleOneFromCLI(expectedID: expectedID)")
                && agyPane.contains("coordinator.loginGoogleOne(expectedID: account.accountID)")
                && !inlineForm.contains("终端 agy login") && !agySheet.contains("终端 agy login")
                && !accountFields.contains("终端 agy login"),
            "C298: 引导和设置须共用 AGY 浏览器登录与本机导入，重新授权须绑定原账号"
        )
        try expect(
            accountFields.contains("SubscriptionProviderConfigCatalog.kind(for: id)")
                && accountFields.contains("SubscriptionProviderConfigCatalog.apiKeyFields(for: id)")
                && accountFields.contains("SecureField(field.placeholder")
                && accountFields.contains("coordinator.codexCLIAuthFileExists()")
                && accountFields.contains("coordinator.codexCCAccountsFileExists()")
                && accountFields.contains("onImportRequest(.discoverCodexFromCCSwitch)")
                && accountFields.contains("onImportRequest(.importVolcengineFromCCSwitch)")
                && accountFields.contains("coordinator.importClaudeFromLocal")
                && accountFields.contains("coordinator.importGrokFromLocal")
                && accountFields.contains("TextEditor(text: $draft.pasteText)")
                && accountFields.contains("SubscriptionAccountAction(")
                && accountFields.contains("SubscriptionInlineErrorView(provider: id)")
                && agySheet.contains("SubscriptionConfirmationOverlay(")
                && agySheet.contains("ViewThatFits(in: .vertical)")
                && agySheet.contains(".disabled(busy || !canSave)")
                && !agySheet.contains("private var standardSheet")
                && !inlineForm.contains("private var apiKeyFieldsSection")
                && !inlineForm.contains("private var localCLISection"),
            "C304: 共用添加表单应保留受保护的密钥输入、条件导入、确认、手动粘贴及提交门禁，并移除各入口的重复表单实现"
        )
        let settingsMetrics = try source("Sources/BruceApp/SettingsView+MenuBarMetrics.swift")

        try expect(
            welcome.contains("static let contentWidth: CGFloat = 840")
                && welcome.contains("static let contentHeight: CGFloat = 540")
                && welcome.contains("static let leftColumnWidth: CGFloat = 396"),
            "T61: WelcomeWindowController 与左栏必须锁定方案 B 840×540 / 396pt 尺寸"
        )
        try expect(
            welcome.contains("WelcomeLocalSourceNormalizer.normalize(")
                && welcome.contains("WelcomeInlineProviderForm(")
                && welcome.contains("WelcomeLivePreviewCanvas(")
                && welcome.contains("WelcomeThemeSwatchCard(")
                && welcome.contains("coordinator.setAppearanceMode(")
                && !welcome.contains("onOpenProviderSettings")
                && !welcome.contains("dualRingPreviewGauge"),
            "T61: WelcomeOnboardingView 必须接入探针归一化、Step 2 原地配置、配色切换与右侧实景画布, 并移除旧版跳出断流与双同心环"
        )
        try expect(
            preview.contains("MenuBarOrbitGauge(")
                && preview.contains("PanelCardContainer")
                && preview.contains("UsageHeroCard(")
                && preview.contains("SubscriptionCard(")
                && preview.contains("HourlyLineCard(")
                && preview.contains("BruceResolvedTheme")
                && settingsMetrics.contains("MenuBarOrbitGauge("),
            "T61: 右侧活体预览必须直接复用真实 Bruce 看板组件与共享 C183 MenuBarOrbitGauge"
        )
        try expect(
            inlineForm.contains("SubscriptionProviderConfigCatalog.save(")
                && inlineForm.contains("SubscriptionAccountFields(")
                && accountFields.contains("CodexDeviceLoginProgressBox(")
                && accountFields.contains("GrokBotLoginProgressBox(")
                && accountFields.contains("SubscriptionInlineErrorView("),
            "T61: WelcomeInlineProviderForm 必须复用共用配置目录与 OAuth/错误组件"
        )
        for (name, text) in [("WelcomeOnboardingView", welcome), ("WelcomeLivePreviewCanvas", preview)] {
            for branch in ["interfaceStyle ==", "case .nothing", "case .native", "case .graphite", "case .pine"] {
                try expect(!text.contains(branch), "T61: \(name) 不得按主题名硬编码分支 (\(branch))")
            }
            try expect(
                !text.contains(".repeatForever("),
                "T61: \(name) 严禁引入 repeatForever 装饰性无限循环动效"
            )
            try expect(
                text.contains("motionSuppressed"),
                "T61: \(name) 全部动画必须受 motionSuppressed 门控"
            )
        }
        try expect(
            welcome.contains("matchedGeometryEffect(")
                && welcome.contains("directionalStepTransition")
                && preview.contains("subscriptionPulse"),
            "T61: 欢迎向导必须包含共享几何步进胶囊、定向步骤转场与右侧订阅脉冲反馈"
        )
        let gauge = try source("Sources/BruceApp/Views/MenuBarOrbitGauge.swift")
        try expect(
            gauge.contains("Animatable") && gauge.contains("var animatableData: Double"),
            "T61: MenuBarOrbitGauge 必须支持 Animatable 轨道平滑插值"
        )
    }

    /// C295: 纵向级联方案 A 收起态、旧拖拽柄退役、顶层卡片 120Hz 长按排序与四主题 Token 底纹源码守卫.
    private static func verticalCascadeCollapseAndStackReorderGuards() throws {
        let macos = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        func source(_ rel: String) throws -> String {
            try String(contentsOf: macos.appendingPathComponent(rel), encoding: .utf8)
        }

        let container = try source("Sources/BruceApp/Views/PanelCardContainer.swift")
        try expect(
            !container.contains("struct DashboardDragHandle")
                && !container.contains("struct DashboardCardDropDelegate")
                && !container.contains(".draggable(")
                && container.contains("Color.clear.frame(height: 1)")
                && container.contains(".frame(maxWidth: .infinity, alignment: .trailing)")
                && container.contains("let showsChevron = isCollapsed || hovering")
                && container.contains(".dashboardStackReorderHeader(cardID: cardID)"),
            "C295: PanelCardContainer 必须彻底退役旧拖拽柄与 DashboardCardDropDelegate、收起态常显箭头且空摘要卡(Token)箭头右齐、上报标题行高度"
        )

        let menuBar = try source("Sources/BruceApp/MenuBarViews.swift")
        let welcomePreview = try source("Sources/BruceApp/WelcomeLivePreviewCanvas.swift")
        try expect(
            !menuBar.contains("DashboardCardDropDelegate")
                && !menuBar.contains("headerAgentStatusText")
                && !menuBar.contains("AGENTS RUNNING")
                && !menuBar.contains("个 Agent 运行中")
                && !welcomePreview.contains("headerStatusLabel")
                && !welcomePreview.contains("AGENTS RUNNING")
                && !welcomePreview.contains("个 Agent 运行中")
                && menuBar.contains("DashboardStackReorderInteractionHost(")
                && menuBar.contains("stackReorderEngine")
                && menuBar.contains("stackInsertionLineOverlay")
                && menuBar.contains("model.setCardOrder(")
                && menuBar.contains("todayActivity: model.subscriptionTodayActivity")
                && menuBar.contains("isOuterReorderActive:"),
            "C295: MenuBarViews 必须移除顶栏右侧运行中 Agent 文案并接入纵向级联 120Hz 排序宿主、插入线、今日订阅活跃信号、顺序持久化与外层拖动互锁"
        )

        let stackInteraction = try source("Sources/BruceApp/DashboardStackReorderInteraction.swift")
        let subInteraction = try source("Sources/BruceApp/SubscriptionReorderInteraction.swift")
        try expect(
            stackInteraction.contains("view.visibleRect")
                && stackInteraction.contains("SubscriptionReorderPolicy.stackPointerAction(")
                && stackInteraction.contains("SubscriptionReorderPolicy.isQuickClick(")
                && stackInteraction.contains("engine.didSessionStayPureArming(")
                && subInteraction.contains("engine.didSessionStayPureArming(")
                && menuBar.contains("stackReorderRegistry.updateCardFrame(")
                && stackInteraction.contains("SubscriptionReorderPolicy.reorderedCardOrder(")
                && stackInteraction.contains("SubscriptionReorderLayout.reorderedRects(")
                && !stackInteraction.contains(".repeatForever(")
                && !stackInteraction.contains("Timer("),
            "C295: DashboardStackReorderInteraction 与 SubscriptionReorderInteraction 必须具备视口裁切门控、sessionID 短点防 LIFO 竞态、实测帧回退与零循环动画"
        )

        let hero = try source("Sources/BruceApp/Views/UsageHeroCard.swift")
        let hourly = try source("Sources/BruceApp/Views/HourlyLineCard.swift")
        try expect(
            hero.contains("UsageHeroBackdropView(")
                && hero.contains("case .dotGrid:")
                && hero.contains("case .opticalHairlineGrid:")
                && hero.contains("case .brushedMicroRules:")
                && hero.contains("case .washiLinenWeave:")
                && !hero.contains("case .glassCrosshatch:")
                && !hero.contains("case .architecturalLines:")
                && !hero.contains("case .topographicContours:")
                && hero.contains("AnimatedUsageMetric(")
                && hero.contains("AnimatedUsageMetricLeaf")
                && hero.contains("@MainActor Animatable")
                && hero.contains("UsageMetricAnimator.changedHeatmapCellIndices(")
                && !hero.contains(".repeatForever(")
                && !hero.contains("Timer(")
                && hero.contains("expandedDetailsContent")
                && hero.contains(".dashboardStackReorderExcludeControl()")
                && hourly.contains(".dashboardStackReorderExcludeControl()"),
            "C295: UsageHeroCard 必须渲染精调四主题材质底纹、受控 @MainActor Animatable 全字段原位更新动效与热力图变更格过渡，并保持方案 A 与排除区登记"
        )

        let reorderEngine = try source("Sources/BruceApp/SubscriptionReorderEngine.swift")
        try expect(
            reorderEngine.contains("kernel.isArmVisuallyActive"),
            "C295: SubscriptionReorderEngine 必须由 isArmVisuallyActive 门控蓄力条显隐，避免常规短点闪烁顶部进度条"
        )

        let subscription = try source("Sources/BruceApp/Views/SubscriptionCard.swift")
        let subSection = try source("Sources/BruceApp/Views/SubscriptionProviderSectionView.swift")
        let subComponents = try source("Sources/BruceApp/Views/SubscriptionCardComponents.swift")
        try expect(
            subscription.contains("SubscriptionCardPolicy.collapsedSelection(")
                && subscription.contains("collapsedBody(")
                && subscription.contains("expandedBody(")
                && subscription.contains("CollapsedStackedBrandBadges(")
                && subscription.contains(".blendMode(.destinationOut)")
                && subscription.contains("allowsQuickCollapseOnBodyClick:")
                && subscription.contains("selection.hiddenBadges")
                && subscription.contains("selection.hiddenOverflowCount")
                && subscription.contains("ProviderBrandBadge(")
                && subscription.contains("SubscriptionReorderPolicy.shouldAllowInnerSubscriptionReorder(")
                && !subscription.contains("collapsedMiniItem("),
            "C295: SubscriptionCard 必须以独立收起/展开容器动态展示活跃 Top 2 与右对齐 3 图标堆叠徽章，展开恢复用户排序并防内外手势冲突"
        )
        try expect(
            subSection.contains("CellSuffix(text: row.resetText, compact: compact)")
                && !subSection.contains("footerText")
                && !subSection.contains("shortWindowLabel(")
                && subSection.contains("isHoverEnabled:")
                && subComponents.contains("static let halfSegments = 20")
                && subComponents.contains("static let thirdSegments = 13")
                && subComponents.contains("static let fullSegments = 42"),
            "C295: SubscriptionProviderSectionView 必须保持原 20/13/42 段数、同行重置时间与收起态关闭行悬停"
        )
    }
}
