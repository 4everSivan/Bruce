import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 右侧静默活体 macOS 实景看板画布 (design/10 R7.5, T61)

/// 欢迎向导右侧 444pt 静默活体预览画布:
/// - 无顶部眉标、无底部解说条, 让真实菜单栏星规与 380pt 实景看板自行说话;
/// - 直接复用 `PanelCardContainer`、`UsageHeroCard`、`SubscriptionCard`、`HourlyLineCard` 与 `ThemeSpec`,
///   零主题名分支、与实际菜单栏看板样式 1:1 保持同步;
/// - 全部动画为有限事件驱动过渡 (入场浮现、激活唤醒、导入订阅脉冲、主题与布局丝滑插值、单卡定向滑动),
///   严格受 `@Environment(\.motionSuppressed)` 门控, 零无限循环动画.
struct WelcomeLivePreviewCanvas: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @Environment(\.colorScheme) private var hostColorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    let currentStep: WelcomeWizardStep
    let activated: Bool
    let connectedProviderIDs: [SubscriptionProviderID]
    let readyAgentIDs: [String]

    @State private var previewSelectedTab: DashboardCardID = .usage
    @State private var tabSlideEdge: Edge = .trailing
    @State private var hasAppeared = false
    @State private var subscriptionPulse = false
    @State private var subscriptionPulseTask: Task<Void, Never>?

    private var effectiveColorScheme: ColorScheme {
        switch coordinator.appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return hostColorScheme
        }
    }

    private var isLight: Bool {
        effectiveColorScheme == .light
    }

    var body: some View {
        let snapshot = WelcomeDashboardPreviewBuilder.build(
            livePanel: model.makePanelViewModel(),
            activated: activated,
            connectedProviderIDs: connectedProviderIDs,
            readyAgentIDs: readyAgentIDs
        )

        ZStack(alignment: .top) {
            desktopBackdrop
                .animation(
                    motionSuppressed ? nil : .easeInOut(duration: 0.30),
                    value: effectiveColorScheme
                )
                .animation(
                    motionSuppressed ? nil : .easeOut(duration: 0.42),
                    value: activated
                )

            VStack(spacing: 0) {
                simulatedMenuBar(snapshot: snapshot)

                Spacer(minLength: 10)

                WelcomeLiveDashboardReplica(
                    snapshot: snapshot,
                    currentStep: currentStep,
                    activated: activated,
                    layoutMode: model.layoutMode,
                    appearanceMode: coordinator.appearanceMode,
                    resolvedTheme: coordinator.resolvedTheme,
                    subscriptionPulse: subscriptionPulse,
                    tabSlideEdge: tabSlideEdge,
                    selectedTab: previewSelectedTab,
                    onSelectTab: selectPreviewTab
                )
                .environment(\.BruceResolvedTheme, coordinator.resolvedTheme)
                .preferredColorScheme(effectiveColorScheme)
                .opacity(hasAppeared || motionSuppressed ? 1 : 0)
                .offset(y: hasAppeared || motionSuppressed ? 0 : 14)
                .scaleEffect(hasAppeared || motionSuppressed ? 1.0 : 0.975)

                Spacer(minLength: 10)
            }
        }
        .clipped()
        .onAppear {
            guard !hasAppeared else { return }
            if motionSuppressed {
                hasAppeared = true
            } else {
                withAnimation(.spring(response: 0.44, dampingFraction: 0.84).delay(0.06)) {
                    hasAppeared = true
                }
            }
        }
        .onChange(of: connectedProviderIDs) { oldValue, newValue in
            guard newValue.count > oldValue.count, !motionSuppressed else { return }
            triggerSubscriptionPulse()
        }
        .onDisappear {
            subscriptionPulseTask?.cancel()
            subscriptionPulseTask = nil
        }
    }

    private func selectPreviewTab(_ next: DashboardCardID) {
        guard next != previewSelectedTab else { return }
        let all = DashboardCardID.allCases
        let oldIdx = all.firstIndex(of: previewSelectedTab) ?? 0
        let newIdx = all.firstIndex(of: next) ?? 0
        tabSlideEdge = newIdx >= oldIdx ? .trailing : .leading
        withAnimation(motionSuppressed ? nil : .spring(response: 0.30, dampingFraction: 0.86)) {
            previewSelectedTab = next
        }
    }

    private func triggerSubscriptionPulse() {
        subscriptionPulseTask?.cancel()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.70)) {
            subscriptionPulse = true
        }
        subscriptionPulseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(460))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.28)) {
                subscriptionPulse = false
            }
        }
    }

    // MARK: - 静默桌面氛围底

    private var desktopBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: isLight
                    ? [Color(hex: "E3E9F3"), Color(hex: "D5DDE9")]
                    : [Color(hex: "151921"), Color(hex: "0D0F14")],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [
                    (isLight
                        ? Color(hex: "2D7D46").opacity(activated ? 0.16 : 0.08)
                        : Color(hex: "4FB872").opacity(activated ? 0.20 : 0.09)),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.75, y: 0.16),
                startRadius: 8,
                endRadius: activated ? 260 : 190
            )
        }
    }

    // MARK: - 通栏仿真 macOS 菜单栏 (复用 C183 MenuBarOrbitGauge)

    private func simulatedMenuBar(
        snapshot: WelcomeDashboardPreviewBuilder.PreviewSnapshot
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "apple.logo")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isLight ? Color.black.opacity(0.62) : Color.white.opacity(0.65))

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                MenuBarOrbitGauge(
                    ratio: snapshot.menuBarQuotaRatio,
                    isLight: isLight,
                    size: 14
                )
                .animation(
                    motionSuppressed ? nil : .spring(response: 0.42, dampingFraction: 0.82),
                    value: snapshot.menuBarQuotaRatio
                )

                if !coordinator.menuBarIconOnly {
                    Text(snapshot.menuBarMetricsText)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(isLight ? Color(hex: "111317") : .white)
                        .lineLimit(1)
                        .id(snapshot.menuBarMetricsText)
                        .transition(
                            motionSuppressed
                                ? .identity
                                : .asymmetric(
                                    insertion: .opacity.combined(with: .move(edge: .trailing)),
                                    removal: .opacity
                                )
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12)),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .animation(
                motionSuppressed ? nil : .spring(response: 0.28, dampingFraction: 0.86),
                value: coordinator.menuBarIconOnly
            )
            .animation(
                motionSuppressed ? nil : .easeInOut(duration: 0.24),
                value: snapshot.menuBarMetricsText
            )

            Text("11:42")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isLight ? Color.black.opacity(0.58) : Color.white.opacity(0.6))
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(isLight ? Color.white.opacity(0.68) : Color(hex: "12151C").opacity(0.82))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.08))
                .frame(height: 1)
        }
        .animation(motionSuppressed ? nil : .easeInOut(duration: 0.24), value: isLight)
    }
}

// MARK: - 1:1 真实 Bruce 380pt 看板组件装配 (零主题名分支)

/// 注入 `\.BruceResolvedTheme` 后直接经 `\.theme` (`ThemeSpec`) 装配真实看板顶栏、三张核心卡片与底栏.
private struct WelcomeLiveDashboardReplica: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    let snapshot: WelcomeDashboardPreviewBuilder.PreviewSnapshot
    let currentStep: WelcomeWizardStep
    let activated: Bool
    let layoutMode: DashboardLayoutMode
    let appearanceMode: AppearancePreference
    let resolvedTheme: ResolvedTheme
    let subscriptionPulse: Bool
    let tabSlideEdge: Edge
    let selectedTab: DashboardCardID
    let onSelectTab: (DashboardCardID) -> Void

    var body: some View {
        let panelShape = RoundedRectangle(cornerRadius: theme.panelRadius, style: .continuous)

        VStack(spacing: 0) {
            topHeader
            Rectangle()
                .fill(theme.chromeLine)
                .frame(height: 1)

            cardsArea

            Rectangle()
                .fill(theme.chromeLine)
                .frame(height: 1)
            actionFooter
        }
        .frame(width: DashboardPanelSizingPolicy.panelWidth)
        .frame(maxHeight: 486)
        .background(panelShape.fill(theme.panelFill))
        .overlay {
            panelShape.strokeBorder(
                theme.panelBorder == .clear ? theme.border : theme.panelBorder,
                lineWidth: 1
            )
        }
        .clipShape(panelShape)
        .shadow(
            color: theme.castsWindowShadow
                ? Color.black.opacity(colorScheme == .dark ? 0.48 : 0.16)
                : .clear,
            radius: theme.castsWindowShadow ? 20 : 0,
            y: theme.castsWindowShadow ? 10 : 0
        )
        .animation(motionSuppressed ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: resolvedTheme)
        .animation(motionSuppressed ? nil : .easeInOut(duration: 0.26), value: colorScheme)
        .animation(motionSuppressed ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: layoutMode)
        .animation(motionSuppressed ? nil : .easeInOut(duration: 0.24), value: currentStep)
        .animation(motionSuppressed ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: activated)
    }

    // MARK: - 真实顶栏 (对齐 MenuBarViews.dashboardTopHeader)

    private var topHeader: some View {
        let statusColor = activated ? theme.statusOK : theme.tertiary

        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(activated ? 0.25 : 0))
                        .frame(width: 12, height: 12)
                        .scaleEffect(activated ? 1.0 : 0.5)
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                }
                .frame(width: 12, height: 12)

                Text("Bruce")
                    .font(theme.font(.title, instrument: NothingFont.ui(11, weight: .bold)))
                    .tracking(theme.tracking(0.8))
                    .foregroundStyle(theme.primary)
            }

            Spacer(minLength: 0)

            if layoutMode == .tabbed {
                HStack(spacing: 2) {
                    ForEach(DashboardCardID.allCases) { cardID in
                        let isSelected = selectedTab == cardID
                        Button {
                            onSelectTab(cardID)
                        } label: {
                            Image(systemName: cardID.systemImage)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isSelected ? theme.accent : theme.quiet)
                                .scaleEffect(isSelected ? 1.08 : 1.0)
                                .frame(width: 24, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(cardID.title)
                    }
                }
                .transition(.opacity)
            } else {
                Text(headerStatusLabel)
                    .font(theme.font(.label, instrument: NothingFont.mono(9)))
                    .foregroundStyle(snapshot.runningAgentCount > 0 ? theme.headerStatus : theme.tertiary)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Rectangle().fill(theme.chromeFill))
    }

    private var headerStatusLabel: String {
        if snapshot.runningAgentCount > 0 {
            return theme.usesInstrumentType
                ? "\(snapshot.runningAgentCount) AGENTS RUNNING"
                : "\(snapshot.runningAgentCount) 个 Agent 运行中"
        }
        return theme.usesInstrumentType ? "STANDBY" : "空闲"
    }

    // MARK: - 真实卡片区 (纵向级联 vs 单卡页签)

    @ViewBuilder
    private var cardsArea: some View {
        if layoutMode == .tabbed {
            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .top) {
                    singleTabCardView(selectedTab)
                        .id(selectedTab)
                        .transition(
                            motionSuppressed
                                ? .identity
                                : .asymmetric(
                                    insertion: .move(edge: tabSlideEdge).combined(with: .opacity),
                                    removal: .move(edge: tabSlideEdge == .trailing ? .leading : .trailing)
                                        .combined(with: .opacity)
                                )
                        )
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .clipped()
            .transition(motionSuppressed ? .identity : .opacity.combined(with: .scale(scale: 0.985)))
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    PanelCardContainer {
                        UsageHeroCard(
                            viewModel: snapshot.usageStack,
                            isCollapsed: false,
                            showsHeader: true,
                            panelVisible: false
                        )
                    }
                    .opacity(stackCardOpacity(for: .usage))
                    .scaleEffect(stackCardScale(for: .usage))
                    .allowsHitTesting(false)

                    PanelCardContainer {
                        SubscriptionCard(
                            viewModel: snapshot.subscription,
                            isCollapsed: false,
                            showsHeader: true,
                            panelVisible: false
                        )
                    }
                    .overlay {
                        if currentStep == .subscriptionConnect || subscriptionPulse {
                            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                                .strokeBorder(
                                    theme.accent.opacity(subscriptionPulse ? 0.92 : 0.60),
                                    lineWidth: subscriptionPulse ? 1.8 : 1.2
                                )
                        }
                    }
                    .opacity(stackCardOpacity(for: .subscription))
                    .scaleEffect(subscriptionPulse ? 1.018 : stackCardScale(for: .subscription))
                    .allowsHitTesting(false)

                    PanelCardContainer {
                        HourlyLineCard(
                            viewModel: snapshot.hourly,
                            isCollapsed: true,
                            showsHeader: true,
                            panelVisible: false
                        )
                    }
                    .opacity(stackCardOpacity(for: .hourly))
                    .scaleEffect(stackCardScale(for: .hourly))
                    .allowsHitTesting(false)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .transition(motionSuppressed ? .identity : .opacity.combined(with: .scale(scale: 0.985)))
        }
    }

    @ViewBuilder
    private func singleTabCardView(_ cardID: DashboardCardID) -> some View {
        switch cardID {
        case .usage:
            PanelCardContainer {
                UsageHeroCard(
                    viewModel: snapshot.usageTabbed,
                    isCollapsed: false,
                    showsHeader: false,
                    panelVisible: false
                )
            }
        case .subscription:
            PanelCardContainer {
                SubscriptionCard(
                    viewModel: snapshot.subscription,
                    isCollapsed: false,
                    showsHeader: false,
                    panelVisible: false
                )
            }
        case .hourly:
            PanelCardContainer {
                HourlyLineCard(
                    viewModel: snapshot.hourly,
                    isCollapsed: false,
                    showsHeader: false,
                    panelVisible: false
                )
            }
        }
    }

    private func stackCardOpacity(for card: DashboardCardID) -> Double {
        switch currentStep {
        case .environmentScan:
            return card == .subscription ? 0.65 : 1.0
        case .subscriptionConnect:
            return card == .subscription ? 1.0 : 0.62
        case .appearanceAndShortcut:
            return 1.0
        }
    }

    private func stackCardScale(for card: DashboardCardID) -> CGFloat {
        switch currentStep {
        case .environmentScan:
            return card == .subscription ? 0.988 : 1.0
        case .subscriptionConnect:
            return card == .subscription ? 1.0 : 0.988
        case .appearanceAndShortcut:
            return 1.0
        }
    }

    // MARK: - 真实四键底栏 (对齐 MenuBarViews.actionFooter)

    private var actionFooter: some View {
        HStack(spacing: 8) {
            footerIcon("arrow.clockwise")
            footerIcon(appearanceMode.symbolName)
            Spacer()
            footerIcon("gearshape")
            footerIcon("power")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Rectangle().fill(theme.chromeFill))
        .allowsHitTesting(false)
    }

    private func footerIcon(_ systemName: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.controlRadius, style: .continuous)
        return Image(systemName: systemName)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(theme.controlInk)
            .frame(width: 26, height: 22)
            .background(theme.controlFill, in: shape)
            .overlay {
                shape.strokeBorder(theme.controlBorder, lineWidth: 1)
            }
    }
}
