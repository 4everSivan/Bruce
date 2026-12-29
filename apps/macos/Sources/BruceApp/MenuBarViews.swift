import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// 外观偏好 -> SwiftUI colorScheme 覆盖; system 返回 nil 表示跟随系统.
extension AppearancePreference {
    var colorScheme: ColorScheme? {
        switch self {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    /// 底栏外观按钮的当前态图标: 跟随系统为半明半暗圆, 浅色为太阳, 深色为月亮.
    var symbolName: String {
        switch self {
        case .system:
            return "circle.lefthalf.filled"
        case .light:
            return "sun.max"
        case .dark:
            return "moon"
        }
    }

    /// 外观偏好中文名, 与设置中心「配色模式」分段选择器一致.
    var displayName: String {
        switch self {
        case .system:
            return "跟随系统"
        case .light:
            return "浅色"
        case .dark:
            return "深色"
        }
    }
}

// C287: 底栏与卡内刷新图标统一收口至 `FullTurnSpinningIcon` (640ms/圈, 至少转满一圈并停在整圈, 零 repeatForever).

/// 菜单栏看板面板: 纵向卡片 (按 PanelViewModel 非 nil 渲染) + 底栏.
/// 卡片栈包 ScrollView: 内容超出屏幕可用高度时封顶出滚动条, 不足时高度自适应;
/// 底栏在滚动区外固定; 卡片全空时展示未配置引导.
struct MenuBarDashboardView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    /// 根视图自身在主题注入点之外, 直接由偏好推出; 子树经 `\.theme` 读取.
    private var theme: ThemeSpec {
        ThemeSpec(coordinator.resolvedTheme, colorScheme: colorScheme)
    }

    /// T54: 承载面板窗口 (由 MenuBarStatusItemController 注入), 供订阅卡浮出子 NSPanel 挂载.
    let hostWindow: NSWindow?
    let openSettings: @MainActor () -> Void
    /// C157: 空态卡「添加订阅」直达设置「订阅额度」页.
    let openSubscriptionSettings: @MainActor () -> Void
    /// T55: Token 用量卡「模型排行 →」直达设置「模型用量」页.
    var openModelUsageSettings: @MainActor () -> Void = {}
    let terminateApplication: @MainActor () -> Void

    /// 面板理想尺寸变化回调 (宿主控制器据此跟随调整承载窗口尺寸).
    var onContentSizeChange: ((CGSize) -> Void)?

    /// 仅通知 AppKit 视觉宿主更新系统材质与配色, 不携带业务模型或统计数据.
    var onSurfaceThemeChange: ((ResolvedTheme, ColorScheme?) -> Void)?

    /// 顶部 Header 实测高度 (Header + 发线); 0 表示尚未测量, 预留 32 兜底.
    @State private var headerHeight: CGFloat = 0

    /// 卡片栈实测理想高度; 0 表示尚未测量到 (首帧), 此时不上报面板尺寸.
    @State private var cardStackHeight: CGFloat = 0

    /// 卡片栈视口实测高度 (C148): 内容填满窗口后由窗口高度决定, 仅用于溢出提示.
    @State private var cardStackViewportHeight: CGFloat = 0

    /// 底栏实测高度 (发线+操作行); 0 表示尚未测量, 上报前以 49 兜底预留.
    @State private var footerHeight: CGFloat = 0

    /// Tab 模式方案 1 水平定向滑动方向
    @State private var slideDirection: Edge = .trailing
    /// Tab 模式当前卡片的自然高度 (C148); 容器高度只跟它走一个数值, 切换时单程插值.
    @State private var tabCardHeight: CGFloat = 0
    /// C211: 纵向级联快捷键请求; 标题行不在视口内时先定位 (C234), 再切换折叠态.
    @State private var shortcutScrollTarget: DashboardCardID?
    /// C295: 纵向级联顶层卡片 120Hz 长按浮出/FLIP 排序引擎与几何注册中心.
    @StateObject private var stackReorderEngine = SubscriptionReorderEngine()
    @StateObject private var stackReorderRegistry = DashboardStackReorderGeometryRegistry()

    var body: some View {
        let panel = model.makePanelViewModel()
        let panelShape = RoundedRectangle(cornerRadius: theme.panelRadius, style: .continuous)
        return VStack(spacing: 0) {
            // 全局顶部 Header (方案 3: HUD 终端点阵状态栏 · 全风格适配)
            VStack(spacing: 0) {
                dashboardTopHeader(panel)
                headerHairline
            }
            .background {
                Rectangle().fill(theme.chromeFill)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                guard height > 0, abs(height - headerHeight) > 0.5 else { return }
                headerHeight = height
            }

            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: 0) {
                        // macOS 26 上 scrollIndicators(.hidden) 会被系统重设, 用
                        // AppKit 看门狗持续压制 scroller; 滚轮滚动不受影响.
                        // 看门狗随面板可见性启停 (C044).
                        ScrollIndicatorSuppressor(panelVisible: model.dashboardPanelVisible)
                            .frame(width: 0, height: 0)
                        glassCardStack(panel)
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                        // 仅变化时更新, 并忽略微小抖动, 避免回环引起布局振荡.
                        guard height > 0, abs(height - cardStackHeight) > 1.0 else { return }
                        cardStackHeight = height
                    }
                }
                // C148: 视口高度由窗口高度决定 (内容填满窗口, 底栏贴窗口底边),
                // 因此这里不再按内容高度封顶; 内容超出视口时由 ScrollView 滚动.
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    guard height >= 0, abs(height - cardStackViewportHeight) > 0.5 else { return }
                    cardStackViewportHeight = height
                }
                // 隐藏滚动指示条, 滚轮/触控板滚动不受影响.
                .scrollIndicators(.hidden)
                .overlay(alignment: .bottom) {
                    // 内容溢出视口时呈现轻柔渐隐下潜提示, 杜绝卡片被生硬腰斩
                    if cardStackViewportHeight > 0.5, cardStackHeight > cardStackViewportHeight + 0.5 {
                        LinearGradient(
                            colors: [.clear, theme.overflowShade],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 12)
                        .allowsHitTesting(false)
                    }
                }
                // C232: 与鼠标点击收放对齐 —— 先无动画定位, 再播放唯一一次
                // 高度动画. 滚动若也参与动画, 滚动目标会随卡片高度逐帧变化,
                // 与窗口高度动画互相追尾 (快捷键收放抖动).
                // C234: 定位只认标题行且不带锚点 (最小滚动): 标题行已在视口内时
                // 不滚动, 与鼠标路径逐帧一致; 顶到上缘的定位会在内容可滚动时
                // 先滚走、再随卡片收起被夹回 (抖动).
                .onChange(of: shortcutScrollTarget) { _, target in
                    guard let target else { return }
                    scrollProxy.scrollTo(DashboardStackShortcutScrollAnchor.headerID(for: target))
                    switch DashboardStackShortcutMotionPolicy.motion(
                        motionSuppressed: motionSuppressed
                    ) {
                    case .instantScrollAnimatedToggle:
                        withAnimation(DashboardMotionTiming.contentResizeCurve) {
                            model.toggleCardCollapsed(target)
                        }
                    case .instantScrollInstantToggle:
                        model.toggleCardCollapsed(target)
                    }
                    shortcutScrollTarget = nil
                }
            }

            VStack(spacing: 0) {
                footerHairline
                actionFooter
            }
            .background {
                Rectangle().fill(theme.chromeFill)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                guard height > 0, abs(height - footerHeight) > 0.5 else { return }
                footerHeight = height
            }
        }
        .frame(width: DashboardPanelSizingPolicy.panelWidth)
        .overlay {
            panelShape.strokeBorder(theme.panelBorder, lineWidth: 1)
        }
        .clipShape(panelShape)
        .preferredColorScheme(coordinator.appearanceMode.colorScheme)
        .environment(\.BruceResolvedTheme, coordinator.resolvedTheme)
        // C148: 内容填满面板窗口 (顶栏 + 弹性视口 + 底栏), 面板高度的唯一动画源
        // 交给窗口层. 目标高度按三段实测值合成后上报, 不再让窗口采纳 SwiftUI
        // 的理想高度 —— 理想高度会在动画期间先跳到终值, 窗口只能被动跳变.
        .onChange(of: reportedContentSize, initial: true) { _, size in
            guard let size else { return }
            onContentSizeChange?(size)
        }
        .onChange(of: coordinator.resolvedTheme) { _, theme in
            onSurfaceThemeChange?(theme, coordinator.appearanceMode.colorScheme)
        }
        .onChange(of: coordinator.appearanceMode) { _, _ in
            onSurfaceThemeChange?(coordinator.resolvedTheme, coordinator.appearanceMode.colorScheme)
        }
        // C211: 宿主面板捕获 ⌘1/2/3 后写入 model, 视图在此消费并执行.
        .onChange(of: model.requestedCardShortcut) { _, cardID in
            guard let cardID else { return }
            model.consumeCardShortcut()
            performCardShortcut(cardID, panel: panel)
        }
        .onChange(of: model.dashboardPanelVisible, initial: true) { _, visible in
            stackReorderEngine.updateGating(
                panelVisible: visible,
                motionSuppressed: motionSuppressed
            )
        }
        .onChange(of: motionSuppressed) { _, suppressed in
            stackReorderEngine.updateGating(
                panelVisible: model.dashboardPanelVisible,
                motionSuppressed: suppressed
            )
        }
        .onChange(of: model.layoutMode) { _, _ in
            stackReorderEngine.cancel()
        }
        .onChange(of: model.collapsedCards) { _, _ in
            if stackReorderEngine.phase != .idle {
                stackReorderEngine.cancel()
            }
        }
        .onDisappear {
            stackReorderEngine.cancel()
        }
    }

    /// C211: Tab 模式切页签; 纵向级联写入滚动目标, 由 ScrollViewReader 先按需定位再收放.
    private func performCardShortcut(_ cardID: DashboardCardID, panel: PanelViewModel) {
        let action = DashboardShortcutPolicy.action(
            cardID: cardID,
            layoutMode: model.layoutMode,
            isAvailable: { target in
                switch target {
                case .usage:
                    return panel.usage != nil
                case .subscription:
                    return panel.subscription != nil || panel.subscriptionEmpty != nil
                case .hourly:
                    return panel.hourly != nil
                }
            }
        )
        switch action {
        case .none:
            return
        case .selectTab(let target):
            selectTab(target)
        case .toggleCollapsed(let target):
            shortcutScrollTarget = target
        }
    }

    /// 面板目标尺寸 (C148): 顶栏 + 卡片栈理想高度 + 底栏.
    ///
    /// 三段都测到值之后才上报 —— 缺一段就上报会把窗口压成一条或让底栏悬空.
    /// 超过屏幕可用高度时不在这里封顶: 上限由 `DashboardPanelSizingPolicy` 落到
    /// 窗口 frame 时夹取, 视口随窗口收窄, 卡片栈转为滚动. 这样内容的理想高度
    /// 只由内容决定, 不会因为窗口开合或滚动位置跳变.
    private var reportedContentSize: CGSize? {
        guard headerHeight > 0, footerHeight > 0, cardStackHeight > 0 else { return nil }
        return CGSize(
            width: DashboardPanelSizingPolicy.panelWidth,
            height: headerHeight + cardStackHeight + footerHeight
        )
    }

    // MARK: - 全局顶部 Header (方案 3: HUD 终端点阵状态栏 · 全风格适配)

    @ViewBuilder
    private func dashboardTopHeader(_ panel: PanelViewModel) -> some View {
        let activeCount = panel.hourly?.rows.filter { $0.todayTotal > 0 }.count ?? 0
        let isLive = panel.usage?.isLive ?? false
        let resolvedStatus = DashboardStatusToneResolver.resolve(
            moduleStatus: model.status(for: .agentUsage),
            panel: panel
        )

        HStack(spacing: 8) {
            // 左侧：四色状态灯 (C100, hover 显示原因) + 统一品牌字 Bruce;
            // C276: Tab 模式不再追加页标题与分隔线, 顶栏仅保留品牌标识.
            HStack(spacing: 6) {
                topHeaderStatusDot(status: resolvedStatus, isLive: isLive)
                Text("Bruce")
                    .font(theme.font(.title, instrument: NothingFont.ui(11, weight: .bold)))
                    .tracking(theme.tracking(0.8))
                    .foregroundStyle(theme.primary)
            }

            Spacer(minLength: 0)

            // 右侧：仅 Tab 模式展示三图标分段切换；Stack 模式保持顶栏留白简洁 (C295 移除运行中 Agent 文案)
            if model.layoutMode == .tabbed {
                headerTabSwitcher(activeCount: activeCount)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    /// 顶栏 Tab 分段切换器: 3 个图标, 无容器填充/描边 (C276 移除最外层长方形外框);
    /// C208 起不再渲染绿点角标, 活跃数仅悬停提示.
    @ViewBuilder
    private func headerTabSwitcher(activeCount: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(DashboardCardID.allCases) { cardID in
                let isSelected = model.selectedCardID == cardID
                Button {
                    selectTab(cardID)
                } label: {
                    Image(systemName: cardID.systemImage)
                        .font(.system(size: 10.5, weight: .semibold))
                        // 选中态只换强调色, 不铺药丸底 (C214).
                        .foregroundStyle(isSelected ? theme.accent : theme.quiet)
                        .frame(width: 24, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(cardID.title)\(cardID == .hourly && activeCount > 0 ? " (\(activeCount) 个运行中)" : "")")
            }
        }
    }

    /// 顶部四色状态灯 (C100): 绿 (ok) / 黄 (warn) / 红 (error) / 中性灰 (neutral),
    /// 实时或刷新中带静态外圈光晕 (C233: 不再呼吸脉冲), 触碰显示状态原因 (.help + .accessibilityLabel).
    @ViewBuilder
    private func topHeaderStatusDot(status: DashboardStatusResolution, isLive: Bool) -> some View {
        let dotColor = statusDotColor(for: status.tone)

        ZStack {
            if isLive || status.isRefreshing {
                Circle()
                    .fill(dotColor.opacity(0.25))
                    .frame(width: 12, height: 12)
            }
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
        }
        .frame(width: 12, height: 12)
        .contentShape(Rectangle())
        .help(status.reason)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.reason)
    }

    private func statusDotColor(for tone: DashboardStatusTone) -> Color {
        switch tone {
        case .ok:
            return Color.adaptive(light: Color(hex: "#2E7D32"), dark: Color(hex: "#4A9E5C"))
        case .warn:
            return Color.adaptive(light: Color(hex: "#B8860B"), dark: Color(hex: "#D4A843"))
        case .error:
            return Color.adaptive(light: Color(hex: "#C62828"), dark: Color(hex: "#D71921"))
        case .neutral:
            return Color.adaptive(light: Color(hex: "#999999"), dark: Color(hex: "#666666"))
        }
    }

    /// 顶部分隔发线: 1px 高度, 与 footerHairline 保持严格分层对称
    private var headerHairline: some View {
        Rectangle()
            .fill(theme.chromeLine)
            .frame(height: 1)
    }

    // MARK: 卡片栈与 Tab 视图

    @ViewBuilder
    private func glassCardStack(_ panel: PanelViewModel) -> some View {
        // The AppKit surface is the single window-level material. Keeping the
        // existing card backgrounds independent avoids blurring dashboard text
        // and charts through a container that spans the full scroll content.
        if model.layoutMode == .tabbed {
            tabbedCardView(panel)
                .transition(.opacity)
        } else {
            cardStack(panel)
                .transition(.opacity)
        }
    }

    /// Tab 模式：单卡渲染 + 方案 1 水平定向滑动过渡
    /// C148: 容器高度由当前卡片自然高度显式驱动并单向插值; 若交给 `if`/`else`
    /// 增删布局空间的隐式插值, 新旧卡片会先按较高者占位、旧卡退场后再回落,
    /// 面板高度因此先冲高再缩回, 读起来就是被弹一下.
    @ViewBuilder
    private func tabbedCardView(_ panel: PanelViewModel) -> some View {
        let hasCards = panel.usage != nil
            || panel.subscription != nil
            || panel.subscriptionEmpty != nil
            || panel.hourly != nil
        ZStack(alignment: .top) {
            if hasCards {
                renderSingleTabCard(model.selectedCardID, panel: panel)
                    .readingNaturalHeight(into: $tabCardHeight)
                    .id(model.selectedCardID)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: slideDirection).combined(with: .opacity),
                            removal: .move(edge: slideDirection == .trailing ? .leading : .trailing).combined(with: .opacity)
                        )
                    )
            } else {
                emptyPanelState
            }
        }
        .frame(
            height: hasCards
                ? DashboardSwapHeight.target(measured: tabCardHeight)
                : nil,
            alignment: .top
        )
        .animation(motionSuppressed ? nil : .easeOut(duration: 0.24), value: tabCardHeight)
        .clipped()
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func renderSingleTabCard(_ cardID: DashboardCardID, panel: PanelViewModel) -> some View {
        switch cardID {
        case .usage:
            if let usage = panel.usage {
                PanelCardContainer {
                    UsageHeroCard(
                        viewModel: usage,
                        isCollapsed: false,
                        showsHeader: false,
                        panelVisible: model.dashboardPanelVisible,
                        onOpenModelUsage: openModelUsageSettings,
                        onToggleCollapse: {}
                    )
                }
            } else {
                fallbackTabCard(panel)
            }
        case .subscription:
            if let subscription = panel.subscription {
                PanelCardContainer {
                    SubscriptionCard(
                        viewModel: subscription,
                        isCollapsed: false,
                        onToggleCollapse: {},
                        showsHeader: false,
                        refreshControls: subscriptionRefreshControls(for: subscription),
                        onRefreshProvider: { provider in
                            coordinator.refreshSubscription(provider)
                        },
                        onRefreshAll: { coordinator.refresh(.agentUsage) },
                        onOpenSubscriptionSettings: {
                            coordinator.requestedEgressSettings = true
                            openSubscriptionSettings()
                        },
                        panelVisible: model.dashboardPanelVisible,
                        subscriptionProviderOrder: coordinator.subscriptionProviderOrder,
                        onReorderProviders: { order in
                            coordinator.setSubscriptionProviderOrder(order)
                        },
                        hostWindow: hostWindow,
                        activeAccountIDs: dashboardActiveAccountIDs,
                        switchingAccountIDs: dashboardSwitchingAccountIDs,
                        onSwitchAccount: handleDashboardAccountSwitch
                    )
                }
            } else if let empty = panel.subscriptionEmpty {
                subscriptionEmptyCard(empty, isCollapsed: false, onToggle: {})
            } else {
                // C157: 订阅页签不再回退到其他卡; 仅 artifact 缺失时到达, 走全局兜底.
                emptyPanelState
            }
        case .hourly:
            if let hourly = panel.hourly {
                PanelCardContainer {
                    HourlyLineCard(
                        viewModel: hourly,
                        dailyDays: panel.usage?.days ?? [],
                        dailyLegend: panel.usage?.legend ?? [],
                        isCollapsed: false,
                        showsHeader: false,
                        onToggleCollapse: {},
                        onOpenModelUsage: openModelUsageSettings,
                        onRefresh: refreshAgentUsage,
                        isRefreshing: isAgentUsageRefreshing,
                        panelVisible: model.dashboardPanelVisible
                    )
                }
            } else {
                fallbackTabCard(panel)
            }
        }
    }

    @ViewBuilder
    private func fallbackTabCard(_ panel: PanelViewModel) -> some View {
        if let usage = panel.usage {
            PanelCardContainer {
                UsageHeroCard(
                    viewModel: usage,
                    isCollapsed: false,
                    showsHeader: false,
                    panelVisible: model.dashboardPanelVisible,
                    onOpenModelUsage: openModelUsageSettings,
                    onToggleCollapse: {}
                )
            }
        } else if let subscription = panel.subscription {
            PanelCardContainer {
                SubscriptionCard(
                    viewModel: subscription,
                    isCollapsed: false,
                    onToggleCollapse: {},
                    showsHeader: false,
                    refreshControls: subscriptionRefreshControls(for: subscription),
                    onRefreshProvider: { provider in
                        coordinator.refreshSubscription(provider)
                    },
                    onRefreshAll: { coordinator.refresh(.agentUsage) },
                    onOpenSubscriptionSettings: {
                        // C187: Tab 回退路径同样补齐设置深链路由.
                        coordinator.requestedEgressSettings = true
                        openSubscriptionSettings()
                    },
                    panelVisible: model.dashboardPanelVisible,
                    subscriptionProviderOrder: coordinator.subscriptionProviderOrder,
                    onReorderProviders: { order in
                        coordinator.setSubscriptionProviderOrder(order)
                    },
                    hostWindow: hostWindow,
                    activeAccountIDs: dashboardActiveAccountIDs,
                    switchingAccountIDs: dashboardSwitchingAccountIDs,
                    onSwitchAccount: handleDashboardAccountSwitch
                )
            }
        } else if let hourly = panel.hourly {
            PanelCardContainer {
                HourlyLineCard(
                    viewModel: hourly,
                    dailyDays: panel.usage?.days ?? [],
                    dailyLegend: panel.usage?.legend ?? [],
                    isCollapsed: false,
                    showsHeader: false,
                    onToggleCollapse: {},
                    onOpenModelUsage: openModelUsageSettings,
                    onRefresh: refreshAgentUsage,
                    isRefreshing: isAgentUsageRefreshing,
                    panelVisible: model.dashboardPanelVisible
                )
            }
        } else {
            emptyPanelState
        }
    }

    /// C212: Agent 用量卡内刷新入口; 与底栏刷新共用同一次模块刷新.
    private var isAgentUsageRefreshing: Bool {
        model.busyModules.contains(.agentUsage)
    }

    private func refreshAgentUsage() {
        coordinator.refreshAgentUsageLocalOnly()
    }

    /// 切换 Tab 并自动判定水平滑入方向.
    /// C148: 不用 spring —— 过冲曲线叠在高度切换上就是肉眼可见的"弹簧跳动",
    /// 收尾还会反向回弹一次.
    private func selectTab(_ target: DashboardCardID) {
        guard target != model.selectedCardID else { return }
        let order: [DashboardCardID] = [.usage, .subscription, .hourly]
        let fromIndex = order.firstIndex(of: model.selectedCardID) ?? 0
        let toIndex = order.firstIndex(of: target) ?? 0
        slideDirection = toIndex > fromIndex ? .trailing : .leading
        withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.24)) {
            model.selectCard(target)
        }
    }

    /// 当前面板下实际有内容可展示的顶层卡片顺序 (用于纵向级联 120Hz 排序与无损合并).
    private func visibleStackCardIDs(for panel: PanelViewModel) -> [DashboardCardID] {
        model.cardOrder.filter { cardID in
            switch cardID {
            case .usage:
                return panel.usage != nil
            case .subscription:
                return panel.subscription != nil || panel.subscriptionEmpty != nil
            case .hourly:
                return panel.hourly != nil
            }
        }
    }

    @ViewBuilder
    private func cardStack(_ panel: PanelViewModel) -> some View {
        let visibleIDs = visibleStackCardIDs(for: panel)
        let spaceName = stackReorderRegistry.coordinateSpaceName
        let reorderRules = DashboardStackReorderRules(
            panelVisible: model.dashboardPanelVisible && model.layoutMode == .stack,
            visibleCardIDs: visibleIDs,
            collapsedCards: model.collapsedCards,
            existingOrder: model.cardOrder,
            theme: coordinator.resolvedTheme,
            colorScheme: coordinator.appearanceMode.colorScheme ?? colorScheme,
            hostWindow: hostWindow,
            onReorder: { nextOrder in
                model.setCardOrder(nextOrder)
            },
            onHeaderQuickClick: { cardID in
                withAnimation(motionSuppressed ? nil : DashboardMotionTiming.contentResizeCurve) {
                    model.toggleCardCollapsed(cardID)
                }
            },
            content: { cardID in
                AnyView(renderCard(cardID, panel: panel, isFloatingPreview: true))
            }
        )

        VStack(spacing: 0) {
            if visibleIDs.isEmpty {
                emptyPanelState
            } else {
                VStack(spacing: 8) {
                    ForEach(visibleIDs) { cardID in
                        stackCardItem(cardID, panel: panel)
                    }
                }
                .onGeometryChange(for: CGRect.self, of: { proxy in
                    proxy.frame(in: .named(spaceName))
                }) { rect in
                    stackReorderRegistry.updateListRect(rect)
                }
                .overlay {
                    stackInsertionLineOverlay
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .coordinateSpace(.named(spaceName))
        .environment(\.dashboardStackReorderRegistry, stackReorderRegistry)
        .background {
            GeometryReader { proxy in
                ReorderInteractionHost(
                    registry: stackReorderRegistry,
                    engine: stackReorderEngine,
                    rules: reorderRules
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    /// 纵向级联单张顶卡: 接入 120Hz 长按蓄力条 / 原位虚影槽 / 阶梯避让 / FLIP / 落槽微光 (C295).
    @ViewBuilder
    private func stackCardItem(_ cardID: DashboardCardID, panel: PanelViewModel) -> some View {
        let rawID = cardID.rawValue
        let isCollapsed = model.isCardCollapsed(cardID)
        let isGhost = stackReorderEngine.isSourceGhost(rawID)
        let isHidden = stackReorderEngine.hiddenLandedID == rawID
        let isArming = stackReorderEngine.isArming(rawID)
        let isArmHold = isArming && stackReorderEngine.isArmCompleteHold
        let isHoveredCollapsed = isCollapsed
            && stackReorderEngine.phase == .idle
            && stackReorderEngine.hoveredItemID == rawID
        let isLandedFlash = !motionSuppressed && stackReorderEngine.landedFlashID == rawID
        let displacement = stackReorderEngine.displacement(for: rawID)
        let cardShape = RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)

        let cardSpaceName = stackReorderRegistry.coordinateSpaceName
        renderCard(cardID, panel: panel, isFloatingPreview: false)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(cardSpaceName)) }) { rect in
                stackReorderRegistry.updateItemFrame(rect, for: rawID)
            }
            .saturation(isGhost ? 0.32 : 1)
            .opacity(isGhost ? theme.dragMotion.ghostContentOpacity : (isHidden ? 0 : 1))
            .overlay {
                if isGhost {
                    cardShape
                        .fill(theme.dragMotion.ghostFill)
                        .overlay {
                            cardShape.strokeBorder(
                                theme.dragMotion.ghostBorder,
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                        }
                        .allowsHitTesting(false)
                } else if isArming {
                    cardShape
                        .fill(theme.dragMotion.armBackground)
                        .overlay {
                            cardShape
                                .strokeBorder(theme.dragMotion.armRing, lineWidth: 1)
                                .brightness(isArmHold ? 0.16 : 0)
                        }
                        .overlay(alignment: .top) {
                            SubscriptionArmingProgressBar(
                                progress: stackReorderEngine.armingProgress,
                                isCompleteHold: isArmHold
                            )
                        }
                        .clipShape(cardShape)
                        .allowsHitTesting(false)
                } else if isHoveredCollapsed {
                    cardShape
                        .strokeBorder(theme.borderStrong, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if isLandedFlash {
                    SubscriptionLandedSlotFlash(cornerRadius: theme.cardRadius)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(isArming ? stackReorderEngine.armingScale : 1)
            .offset(x: displacement.width, y: displacement.height)
            .id(cardID)
            // C234: 快捷键定位用的标题行探针; 不参与布局与命中.
            .overlay(alignment: .top) {
                Color.clear
                    .frame(height: DashboardStackShortcutScrollAnchor.headerProbeHeight)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .id(DashboardStackShortcutScrollAnchor.headerID(for: cardID))
            }
    }

    @ViewBuilder
    private var stackInsertionLineOverlay: some View {
        if let line = stackReorderEngine.insertionLine, line.axis == .vertical {
            GeometryReader { proxy in
                SubscriptionInsertionLineView(state: line)
                    .frame(width: proxy.size.width + 4, height: 12)
                    .position(x: proxy.size.width / 2, y: CGFloat(line.position))
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func renderCard(
        _ cardID: DashboardCardID,
        panel: PanelViewModel,
        isFloatingPreview: Bool = false
    ) -> some View {
        let effectivePanelVisible = !isFloatingPreview && model.dashboardPanelVisible
        switch cardID {
        case .usage:
            if let usage = panel.usage {
                PanelCardContainer(showsShadow: !isFloatingPreview) {
                    UsageHeroCard(
                        viewModel: usage,
                        isCollapsed: model.isCardCollapsed(.usage),
                        panelVisible: effectivePanelVisible,
                        onOpenModelUsage: openModelUsageSettings,
                        onToggleCollapse: { model.toggleCardCollapsed(.usage) }
                    )
                }
            }
        case .subscription:
            if let subscription = panel.subscription {
                PanelCardContainer(showsShadow: !isFloatingPreview) {
                    SubscriptionCard(
                        viewModel: subscription,
                        isCollapsed: model.isCardCollapsed(.subscription),
                        onToggleCollapse: { model.toggleCardCollapsed(.subscription) },
                        refreshControls: subscriptionRefreshControls(for: subscription),
                        onRefreshProvider: { provider in
                            coordinator.refreshSubscription(provider)
                        },
                        onRefreshAll: { coordinator.refresh(.agentUsage) },
                        onOpenSubscriptionSettings: {
                            // C187: stack 布局与 tab 布局共用同一条设置深链路由;
                            // 注入的 openSubscriptionSettings 内部先关闭仪表盘再打开设置.
                            coordinator.requestedEgressSettings = true
                            openSubscriptionSettings()
                        },
                        panelVisible: effectivePanelVisible,
                        subscriptionProviderOrder: coordinator.subscriptionProviderOrder,
                        onReorderProviders: { order in
                            coordinator.setSubscriptionProviderOrder(order)
                        },
                        hostWindow: hostWindow,
                        isOuterReorderActive: isFloatingPreview || stackReorderEngine.phase != .idle,
                        todayActivity: model.subscriptionTodayActivity,
                        activeAccountIDs: dashboardActiveAccountIDs,
                        switchingAccountIDs: dashboardSwitchingAccountIDs,
                        onSwitchAccount: handleDashboardAccountSwitch
                    )
                }
            } else if let empty = panel.subscriptionEmpty {
                subscriptionEmptyCard(
                    empty,
                    isCollapsed: model.isCardCollapsed(.subscription),
                    showsShadow: !isFloatingPreview,
                    onToggle: { model.toggleCardCollapsed(.subscription) }
                )
            }
        case .hourly:
            if let hourly = panel.hourly {
                PanelCardContainer(showsShadow: !isFloatingPreview) {
                    HourlyLineCard(
                        viewModel: hourly,
                        dailyDays: panel.usage?.days ?? [],
                        dailyLegend: panel.usage?.legend ?? [],
                        isCollapsed: model.isCardCollapsed(.hourly),
                        onToggleCollapse: { model.toggleCardCollapsed(.hourly) },
                        onOpenModelUsage: openModelUsageSettings,
                        onRefresh: refreshAgentUsage,
                        isRefreshing: isAgentUsageRefreshing,
                        panelVisible: effectivePanelVisible
                    )
                }
            }
        }
    }

    /// 卡片全 nil 时的兜底: 居中玻璃卡 + 设置入口.
    private var emptyPanelState: some View {
        PanelCardContainer {
            VStack(spacing: 10) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 28))
                    .foregroundStyle(theme.quiet)
                Text("未配置模块, 前往设置")
                    .font(theme.font(.title, instrument: NothingFont.ui(13, weight: .semibold)))
                    .foregroundStyle(theme.ink)
                Button("打开设置", action: openSettings)
                    .font(theme.font(.label, instrument: NothingFont.ui(13)))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
    }

    /// C157: 订阅卡空状态; 「添加订阅」直达设置「订阅额度」, 「刷新额度」触发全量采集.
    @ViewBuilder
    private func subscriptionEmptyCard(
        _ empty: SubscriptionEmptyStateViewModel,
        isCollapsed: Bool,
        showsShadow: Bool = true,
        onToggle: @escaping () -> Void
    ) -> some View {
        PanelCardContainer(showsShadow: showsShadow) {
            SubscriptionEmptyCard(
                viewModel: empty,
                isCollapsed: isCollapsed,
                onToggleCollapse: onToggle,
                onAction: {
                    switch empty.reason {
                    case .notConfigured:
                        openSubscriptionSettings()
                    case .noData:
                        coordinator.refresh(.agentUsage)
                    }
                }
            )
        }
    }

    /// 订阅卡各 Provider 的刷新按钮呈现: 按 section ID 解析目标 Provider
    /// (fail-closed, 未知 service 不出按钮), 呈现状态由 AppModel 按契约计算
    /// (目标刷新中 / 全量刷新冲突 / 未配置 / 未启用 / 模块不可运行).
    private func subscriptionRefreshControls(
        for viewModel: SubscriptionViewModel
    ) -> [String: SubscriptionRefreshControlPresentation] {
        var controls: [String: SubscriptionRefreshControlPresentation] = [:]
        for section in viewModel.sections {
            guard let provider = SubscriptionRefreshControlPolicy.providerID(
                forSectionID: section.id
            ) else { continue }
            controls[provider.rawValue] = model.subscriptionRefreshControl(
                for: provider, displayName: section.name
            )
        }
        return controls
    }

    /// T64: 仪表盘订阅卡活跃账号 ID 映射 (Google One AI 首位活跃与 5pt 绿点标识).
    private var dashboardActiveAccountIDs: [String: String] {
        guard let email = model.googleOneActiveEmail, !email.isEmpty else {
            return [:]
        }
        return [
            SubscriptionProviderID.googleOne.rawValue:
                ProviderAccountIDGenerator.googleOneAccountID(email: email),
        ]
    }

    /// T64: 仪表盘订阅卡切换进行中账号 ID 映射.
    private var dashboardSwitchingAccountIDs: [String: String] {
        guard let id = model.googleOneSwitchingAccountID, !id.isEmpty else {
            return [:]
        }
        return [SubscriptionProviderID.googleOne.rawValue: id]
    }

    /// T64 SW-A: 看板展开态行尾 ⇄ 安全切号，完成后复用 C287 底部操作栏居中反馈胶囊提示.
    private func handleDashboardAccountSwitch(
        provider: SubscriptionProviderID,
        accountID: String
    ) {
        guard provider == .googleOne else { return }
        coordinator.switchGoogleOneAccount(accountID: accountID) { result in
            switch result {
            case .success(let shortName):
                model.postDashboardToast("已切换至 \(shortName)", tone: .ok)
            case .failure(let error):
                let detail = (error as? GoogleOneSwitchError)?.description ?? "切换失败"
                model.postDashboardToast(detail, tone: .danger)
            }
        }
    }

    // MARK: 底栏

    /// 底栏顶部 1px 分隔线.
    private var footerHairline: some View {
        Rectangle()
            .fill(theme.chromeLine)
            .frame(height: 1)
    }

    private var actionFooter: some View {
        let refreshableModules = CollectorModule.allCases.filter {
            model.canRunCollector(for: $0)
        }
        let refreshing = model.moduleStatuses.values.contains {
            $0.state == .refreshing
        }
        return HStack(spacing: 8) {
            Button {
                for module in refreshableModules {
                    coordinator.refresh(module)
                }
            } label: {
                Label {
                    Text("刷新")
                } icon: {
                    // C287: 按下即转, 至少转满 640ms 整圈并停在整圈; 面板隐藏或抑制动效时不转.
                    FullTurnSpinningIcon(
                        systemName: "arrow.clockwise",
                        isSpinning: refreshing,
                        panelVisible: model.dashboardPanelVisible,
                        font: .system(size: 12, weight: .medium)
                    )
                }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(refreshableModules.isEmpty)
            .accessibilityLabel(refreshing ? "正在刷新全部模块" : "刷新全部模块")
            .accessibilityHint("使用当前授权重新采集全部已就绪模块")
            // 外观切换: 单击在「跟随系统 -> 浅色 -> 深色」间循环,
            // 图标即当前态; 与设置中心「配色模式」共用同一持久化偏好.
            Button {
                coordinator.setAppearanceMode(coordinator.appearanceMode.next)
            } label: {
                Label {
                    Text("外观")
                } icon: {
                    Image(systemName: coordinator.appearanceMode.symbolName)
                }
            }
            .accessibilityLabel("外观：\(coordinator.appearanceMode.displayName)")
            .accessibilityHint("点击切换浅色、深色或跟随系统")
            .help("外观：\(coordinator.appearanceMode.displayName)（点击切换）")
            Spacer()
            Button(action: openSettings) {
                Label("设置", systemImage: "gearshape")
            }
            Button(action: terminateApplication) {
                Label("退出", systemImage: "power")
            }
        }
        .labelStyle(.iconOnly)
        .help("刷新、外观、设置或退出 Bruce")
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .panelGlassButtonStyle()
        .overlay(alignment: .center) {
            // C287: 手动刷新完成提示居中置于底栏左右按钮中间空位, 完全不遮挡卡片内容且零高度抖动.
            if let toast = model.dashboardToast, model.dashboardPanelVisible {
                DashboardFloatingToastPill(
                    notification: toast,
                    panelVisible: model.dashboardPanelVisible,
                    onDismiss: {
                        withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.18)) {
                            model.clearDashboardToast()
                        }
                    }
                )
                .id(toast.id)
                .frame(maxWidth: 204)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(motionSuppressed ? nil : .easeOut(duration: 0.18), value: model.dashboardToast?.id)
    }
}


// MARK: - ScrollIndicatorSuppressor

/// macOS 26 上 `.scrollIndicators(.hidden)` 不生效: HostingScrollView 在
/// 附加后仍被系统重设为 `hasVerticalScroller = true` (本地最小复现实证).
/// 该视图放在 ScrollView 内容内, 附加到窗口后向上找到 NSScrollView 并压制
/// scroller; 滚动本身经 NSClipView 完成, 滚轮/触控板不受影响.
///
/// TD-012: 不再用 0.3s 周期 Timer 轮询, 改为 KVO 观察 scroller 相关属性 +
/// `NSScroller.preferredScrollerStyleDidChangeNotification` 事件驱动.
private struct ScrollIndicatorSuppressor: NSViewRepresentable {
    /// 面板可见性 (C044): 隐藏时不得改写 scroller —— orderOut 不触发视图离窗.
    var panelVisible: Bool = true

    func makeNSView(context: Context) -> SuppressorView {
        let view = SuppressorView()
        view.panelVisible = panelVisible
        return view
    }

    func updateNSView(_ nsView: SuppressorView, context: Context) {
        nsView.panelVisible = panelVisible
        nsView.enforce()
    }
}

private final class SuppressorView: NSView {
    /// 通知 token 的 Sendable 包装: nonisolated deinit 需要直接释放,
    /// 而 `NSObjectProtocol` 存在值不满足 Sendable.
    private final class NotificationToken: @unchecked Sendable {
        let value: NSObjectProtocol

        init(_ value: NSObjectProtocol) {
            self.value = value
        }
    }

    private var observedScrollView: NSScrollView?
    private var observations: [NSKeyValueObservation] = []
    private var styleObserver: NotificationToken?

    /// 由 `DashboardPanelAnimationPolicy.allowsScrollIndicatorSuppression` 派生:
    /// 隐藏态不观察也不改写 scroller.
    var panelVisible: Bool = true {
        didSet {
            guard panelVisible != oldValue else { return }
            syncObservation()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncObservation()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        syncObservation()
    }

    override func layout() {
        super.layout()
        // SwiftUI 可能在本视图附加后才挂上祖先 ScrollView.
        syncObservation()
    }

    deinit {
        // deinit 对自身存储属性有独占访问, 直接释放观察资源, 不调用 MainActor 隔离方法.
        observations.removeAll()
        if let styleObserver {
            NotificationCenter.default.removeObserver(styleObserver.value)
        }
    }

    /// 面板可见且已入窗时建立观察并立即压制一次; 否则解除观察.
    private func syncObservation() {
        guard window != nil,
              DashboardPanelAnimationPolicy.allowsScrollIndicatorSuppression(
                  panelVisible: panelVisible
              ),
              let scrollView = findScrollView()
        else {
            detachObservation()
            return
        }
        guard scrollView !== observedScrollView else {
            enforce()
            return
        }
        detachObservation()
        observedScrollView = scrollView
        observations = [
            scrollView.observe(\.hasVerticalScroller, options: [.new]) {
                [weak self] _, _ in self?.scheduleEnforce()
            },
            scrollView.observe(\.hasHorizontalScroller, options: [.new]) {
                [weak self] _, _ in self?.scheduleEnforce()
            },
            scrollView.observe(\.scrollerStyle, options: [.new]) {
                [weak self] _, _ in self?.scheduleEnforce()
            },
        ]
        styleObserver = NotificationToken(
            NotificationCenter.default.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleEnforce()
            }
        )
        enforce()
    }

    private func detachObservation() {
        observations.removeAll()
        observedScrollView = nil
        if let styleObserver {
            NotificationCenter.default.removeObserver(styleObserver.value)
            self.styleObserver = nil
        }
    }

    /// 供 nonisolated 的 KVO 与通知回调使用: 主线程同步压制, 其他线程交主队列.
    private nonisolated func scheduleEnforce() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { enforce() }
        } else {
            DispatchQueue.main.async { [weak self] in self?.enforce() }
        }
    }

    private func findScrollView() -> NSScrollView? {
        var current = superview
        while let view = current {
            if let scrollView = view as? NSScrollView {
                return scrollView
            }
            current = view.superview
        }
        return nil
    }

    func enforce() {
        guard window != nil,
              DashboardPanelAnimationPolicy.allowsScrollIndicatorSuppression(
                  panelVisible: panelVisible
              ),
              let scrollView = observedScrollView ?? findScrollView()
        else { return }
        if scrollView !== observedScrollView {
            syncObservation()
            return
        }
        // legacy scroller 即使隐藏也会占约 17pt 布局宽度, 造成左右
        // 内边距不对称; 先切 overlay 样式 (不占布局) 再关闭 scroller.
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if scrollView.hasVerticalScroller {
            scrollView.hasVerticalScroller = false
        }
        if scrollView.hasHorizontalScroller {
            scrollView.hasHorizontalScroller = false
        }
    }
}
