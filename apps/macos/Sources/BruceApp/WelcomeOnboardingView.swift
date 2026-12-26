import AppKit
import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

// MARK: - WelcomeWindowController (10-首次启动欢迎与引导向导 §4.2 R2/R6/R7)

/// 独立欢迎向导窗口控制器 (方案 B · 极简去噪版):
/// - 内容尺寸锁定 840 × 540 (左控制栏 396pt + 右静默实景活体看板 444pt), 单实例防重;
/// - 打开期间启用 Regular 激活策略显示 Dock 图标与主菜单;
/// - 完成向导后自动关闭并触发 `onCompleteOpenDashboard` 展开菜单栏看板.
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate, AppearanceTransitionHost {
    private let model: AppModel
    private let coordinator: OnboardingCoordinator
    private let onCompleteOpenDashboard: @MainActor () -> Void
    private let isSettingsWindowVisible: @MainActor () -> Bool
    var onWindowWillClose: @MainActor () -> Void = {}
    private var window: NSWindow?
    private var hostController: AppearanceTransitionHostController<AnyView>?
    private var isDockPresentationActive = false

    static let contentWidth: CGFloat = 840
    static let contentHeight: CGFloat = 540

    var managedWindow: NSWindow? { window }
    var transitionWindow: NSWindow? { window }
    var transitionContainerView: NSView? { hostController?.transitionContainerView }
    var transitionCornerRadius: CGFloat { 0 }

    init(
        model: AppModel,
        coordinator: OnboardingCoordinator,
        onCompleteOpenDashboard: @escaping @MainActor () -> Void,
        isSettingsWindowVisible: @escaping @MainActor () -> Bool = { false }
    ) {
        self.model = model
        self.coordinator = coordinator
        self.onCompleteOpenDashboard = onCompleteOpenDashboard
        self.isSettingsWindowVisible = isSettingsWindowVisible
        super.init()
    }

    /// 打开或前置欢迎向导窗口.
    func present() {
        coordinator.refreshOfficialLocalAvailability()
        coordinator.rescan()
        let window = window ?? makeWindow()
        setDockIconVisible(true)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// 关闭欢迎窗口并在下一拍触发菜单栏看板展开.
    func dismissAndOpenDashboard() {
        window?.close()
        DispatchQueue.main.async { [onCompleteOpenDashboard] in
            onCompleteOpenDashboard()
        }
    }

    func handleDockReopen() {
        guard isDockPresentationActive else { return }
        present()
    }

    func windowWillClose(_ notification: Notification) {
        onWindowWillClose()
        if !isSettingsWindowVisible() {
            setDockIconVisible(false)
        }
    }

    private func setDockIconVisible(_ visible: Bool) {
        guard isDockPresentationActive != visible else { return }
        isDockPresentationActive = visible
        if visible {
            _ = NSApp.setActivationPolicy(.regular)
        } else if !isSettingsWindowVisible() {
            _ = NSApp.setActivationPolicy(.accessory)
        }
    }

    private func makeWindow() -> NSWindow {
        let rootView = WelcomeOnboardingView(
            onFinish: { [weak self] in
                self?.dismissAndOpenDashboard()
            }
        )
        .environmentObject(model)
        .environmentObject(coordinator)
        .frame(
            width: Self.contentWidth,
            height: Self.contentHeight
        )

        let hostController = AppearanceTransitionHostController(
            rootView: AnyView(
                MotionEnvironmentRoot(
                    coordinator: coordinator,
                    content: rootView
                )
            )
        )
        self.hostController = hostController
        let window = WelcomeHostWindow(
            contentViewController: hostController
        )
        window.title = WelcomeCopy.windowTitle
        window.styleMask = [
            .titled,
            .closable,
            .miniaturizable,
            .fullSizeContentView,
        ]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(
            width: Self.contentWidth,
            height: Self.contentHeight
        ))
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.identifier = NSUserInterfaceItemIdentifier("Bruce.WelcomeWindow")
        window.delegate = self
        window.center()
        self.window = window
        return window
    }
}

private final class WelcomeHostWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - WelcomeOnboardingView (方案 B · 极简去噪版 · 840 × 540)

struct WelcomeOnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    let onFinish: () -> Void

    @Namespace private var stepIndicatorNamespace

    @State private var currentStep: WelcomeWizardStep = .environmentScan
    /// 导航方向 (+1 前进 / -1 返回), 驱动定向水平转场.
    @State private var stepDirection: Int = 1
    @State private var showAllLocalSources = false
    @State private var importedSources: Set<String> = []
    @State private var recentlyConnectedProviders: [SubscriptionProviderID] = []
    /// Step 2 左栏原地配置目标服务商; 非 nil 时留在向导内完成配置, 不跳出设置页.
    @State private var inlineConfiguringProvider: SubscriptionProviderID?
    /// C287: Step 2 一键导入乐观失败回滚与 6px 行抖动状态.
    @State private var importFailures: [String: OptimisticRowFailure] = [:]
    /// 首屏入场与重扫完成阶梯揭示状态 (有限动效, 零 repeatForever).
    @State private var hasEntered = false
    @State private var scanRevealEpoch = 0
    @State private var wasScanning = false

    private static let leftColumnWidth: CGFloat = 396
    private static let bruceActionGreen = Color.adaptive(
        light: Color(hex: "2D7D46"),
        dark: Color(hex: "4A9E5C")
    )
    private static let defaultHotkey = GlobalHotkey(
        keyCode: 11,
        modifiers: [.command, .shift]
    )

    private var normalizedSources: [WelcomeLocalSourceItem] {
        WelcomeLocalSourceNormalizer.normalize(
            probes: model.moduleResults[.agentUsage]?.localDependencies
        )
    }

    private var readyAgentIDs: [String] {
        normalizedSources.compactMap { $0.isReady ? $0.agentID : nil }
    }

    private var isLocalActivated: Bool {
        coordinator.consentConfirmed && coordinator.keychainAccessConfigured
    }

    private var connectedProviderIDs: [SubscriptionProviderID] {
        var ordered: [SubscriptionProviderID] = []
        for id in recentlyConnectedProviders where !ordered.contains(id) {
            ordered.append(id)
        }
        for id in SubscriptionProviderID.allCases where id != .jev && !ordered.contains(id) {
            let configured = model.subscriptionCredentialConfigured[id] ?? false
            let verified = model.subscriptionProviders[id]?.verificationStatus == .ok
            if configured || verified {
                ordered.append(id)
            }
        }
        return ordered
    }

    private var effectivePreviewColorScheme: ColorScheme {
        switch coordinator.appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return colorScheme
        }
    }

    private var directionalStepTransition: AnyTransition {
        guard !motionSuppressed else { return .identity }
        let insertionEdge: Edge = stepDirection >= 0 ? .trailing : .leading
        let removalEdge: Edge = stepDirection >= 0 ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            leftControlColumn
                .frame(width: Self.leftColumnWidth)
                .frame(maxHeight: .infinity)
                .background(SettingsDemoTokens.window)

            Rectangle()
                .fill(SettingsDemoTokens.separator)
                .frame(width: 1)
                .frame(maxHeight: .infinity)

            WelcomeLivePreviewCanvas(
                currentStep: currentStep,
                activated: currentStep != .environmentScan || isLocalActivated,
                connectedProviderIDs: connectedProviderIDs,
                readyAgentIDs: readyAgentIDs
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .preferredColorScheme(coordinator.appearanceMode.colorScheme)
        .onAppear {
            guard !hasEntered else { return }
            if motionSuppressed {
                hasEntered = true
            } else {
                withAnimation(.spring(response: 0.40, dampingFraction: 0.86)) {
                    hasEntered = true
                }
            }
        }
        .onChange(of: model.busyModules.contains(.agentUsage)) { _, isScanning in
            if wasScanning && !isScanning {
                scanRevealEpoch &+= 1
            }
            wasScanning = isScanning
        }
    }

    private func navigate(to target: WelcomeWizardStep) {
        guard target != currentStep else { return }
        stepDirection = target.rawValue >= currentStep.rawValue ? 1 : -1
        withAnimation(motionSuppressed ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
            inlineConfiguringProvider = nil
            currentStep = target
        }
    }

    // MARK: - 左侧控制栏 (396pt)

    private var leftControlColumn: some View {
        VStack(spacing: 0) {
            leftTopBar
                .frame(height: 48)
                .padding(.horizontal, 18)

            ZStack(alignment: .topLeading) {
                switch currentStep {
                case .environmentScan:
                    step1ScanPane
                        .id("step-1")
                        .transition(directionalStepTransition)
                case .subscriptionConnect:
                    step2SubscriptionPane
                        .id("step-2")
                        .transition(directionalStepTransition)
                case .appearanceAndShortcut:
                    step3AppearancePane
                        .id("step-3")
                        .transition(directionalStepTransition)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()

            Rectangle()
                .fill(SettingsDemoTokens.separator)
                .frame(height: 1)

            leftFooterBar
                .frame(height: 56)
                .padding(.horizontal, 20)
                .background(SettingsDemoTokens.nav)
        }
    }

    private var leftTopBar: some View {
        HStack(spacing: 4) {
            // 左侧为系统原生红黄绿窗口按钮留出自然间距
            Spacer(minLength: 72)

            ForEach(WelcomeWizardStep.allCases, id: \.rawValue) { step in
                let isActive = currentStep == step
                let isDone = step.rawValue < currentStep.rawValue
                    || (step == .environmentScan && isLocalActivated && currentStep != .environmentScan)

                Button {
                    navigate(to: step)
                } label: {
                    HStack(spacing: 5) {
                        ZStack {
                            if isDone && !isActive {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(SettingsDemoTokens.ok)
                                    .transition(
                                        motionSuppressed
                                            ? .identity
                                            : .scale(scale: 0.4).combined(with: .opacity)
                                    )
                            } else {
                                Circle()
                                    .fill(
                                        isActive
                                            ? SettingsDemoTokens.accent
                                            : SettingsDemoTokens.borderStrong
                                    )
                                    .frame(width: 5, height: 5)
                                    .scaleEffect(isActive ? 1.15 : 1.0)
                                    .transition(.opacity)
                            }
                        }
                        .frame(width: 9, height: 9)
                        Text(step.compactTitle)
                            .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                            .foregroundStyle(
                                isActive
                                    ? SettingsDemoTokens.text
                                    : isDone
                                        ? SettingsDemoTokens.ok
                                        : SettingsDemoTokens.text3
                            )
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background {
                        if isActive {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(SettingsDemoTokens.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                                )
                                .shadow(color: Color.black.opacity(0.10), radius: 2, y: 1)
                                .matchedGeometryEffect(
                                    id: "welcome-active-step-pill",
                                    in: stepIndicatorNamespace
                                )
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Step 1: 单列路径探测卡片 (保留原单列路径样式 + 阶梯揭示)

    private var step1ScanPane: some View {
        let sources = normalizedSources
        let readyCount = WelcomeLocalSourceNormalizer.readyCount(in: sources)
        let missingCount = sources.count - readyCount
        let visibleSources = WelcomeLocalSourceNormalizer.visibleItems(
            from: sources,
            showAll: showAllLocalSources
        )
        let isScanning = model.busyModules.contains(.agentUsage)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                appIconView
                    .scaleEffect(hasEntered || motionSuppressed ? 1.0 : 0.86)
                    .opacity(hasEntered || motionSuppressed ? 1.0 : 0)
                Text(WelcomeCopy.step1Title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .opacity(hasEntered || motionSuppressed ? 1.0 : 0)
                    .offset(y: hasEntered || motionSuppressed ? 0 : 4)
            }

            // 单列路径探测卡片 (design/10 R7.2)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("本机探测 · \(readyCount) 个就绪")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)

                    Spacer(minLength: 4)

                    if missingCount > 0 {
                        Button(showAllLocalSources ? "收起" : "全部 \(sources.count)") {
                            withAnimation(motionSuppressed ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                                showAllLocalSources.toggle()
                            }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .buttonStyle(.plain)
                    }

                    Button {
                        coordinator.rescan()
                    } label: {
                        HStack(spacing: 4) {
                            FullTurnSpinningIcon(
                                systemName: "arrow.clockwise",
                                isSpinning: isScanning,
                                font: .system(size: 10.5, weight: .medium)
                            )
                            Text("重扫")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(SettingsDemoTokens.text)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            SettingsDemoTokens.surface,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(SettingsDemoTokens.borderStrong, lineWidth: 1)
                        )
                    }
                    .buttonStyle(WelcomePressScaleButtonStyle())
                    .disabled(isScanning)
                }

                if visibleSources.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("暂未发现活跃会话目录")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text)
                        Text("启用后自动捕获新会话，可点右上角「全部 \(sources.count)」查看支持路径。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsDemoTokens.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) {
                            ForEach(Array(visibleSources.enumerated()), id: \.element.id) { index, source in
                                WelcomeStaggeredSourceRow(
                                    source: source,
                                    index: index,
                                    revealEpoch: scanRevealEpoch
                                )
                                .transition(
                                    motionSuppressed
                                        ? .identity
                                        : .opacity.combined(with: .move(edge: .top))
                                )
                            }
                        }
                        .animation(
                            motionSuppressed ? nil : .spring(response: 0.30, dampingFraction: 0.86),
                            value: showAllLocalSources
                        )
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                SettingsDemoTokens.surface,
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )

            // 静默隐私单行
            HStack(spacing: 7) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsDemoTokens.ok)
                Text("本地只读 · 凭据 0600 加密存储")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            .opacity(hasEntered || motionSuppressed ? 1.0 : 0)
        }
    }

    @ViewBuilder
    private var appIconView: some View {
        if let nsImage = Self.loadProjectAppIcon() {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
        } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Self.bruceActionGreen.opacity(0.18))
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Self.bruceActionGreen)
                )
        }
    }

    private static func loadProjectAppIcon() -> NSImage? {
        if let resourceURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: resourceURL) {
            return image
        }
        return NSApp.applicationIconImage
    }

    // MARK: - Step 2: 本机快导 + 12 家原地配置不断流 (design/10 R7.3)

    private struct DiscoveredLocalCredential: Identifiable {
        let id: String
        let provider: SubscriptionProviderID
        let title: String
        let sourceHint: String
        let action: @MainActor (@escaping (Bool) -> Void) -> Void
    }

    private var discoveredCredentials: [DiscoveredLocalCredential] {
        var items: [DiscoveredLocalCredential] = []
        if coordinator.codexCLIAuthFileExists() {
            items.append(DiscoveredLocalCredential(
                id: "codex-cli",
                provider: .codex,
                title: "ChatGPT / Codex CLI",
                sourceHint: "~/.codex/auth.json",
                action: { completion in coordinator.importCodexFromLocalCLI(completion: completion) }
            ))
        } else if coordinator.codexCCAccountsFileExists() {
            items.append(DiscoveredLocalCredential(
                id: "codex-cc",
                provider: .codex,
                title: "Codex (CC Switch)",
                sourceHint: "CC Switch 账号池",
                action: { completion in coordinator.importCodexFromCCSwitch(completion: completion) }
            ))
        }
        if model.claudeLocalAvailable {
            items.append(DiscoveredLocalCredential(
                id: "claude-local",
                provider: .claude,
                title: "Claude Code CLI",
                sourceHint: "本机只读凭证",
                action: { completion in coordinator.importClaudeFromLocal(completion: completion) }
            ))
        }
        if model.grokLocalAvailable {
            items.append(DiscoveredLocalCredential(
                id: "grok-local",
                provider: .grok,
                title: "Grok CLI",
                sourceHint: "~/.grok",
                action: { completion in coordinator.importGrokFromLocal(completion: completion) }
            ))
        }
        if coordinator.ccSwitchDatabaseExists() {
            items.append(DiscoveredLocalCredential(
                id: "volcengine-cc",
                provider: .volcengine,
                title: "火山引擎",
                sourceHint: "~/.cc-switch/cc-switch.db",
                action: { completion in coordinator.importVolcengineFromCCSwitch(completion: completion) }
            ))
        }
        return items
    }

    private var step2SubscriptionPane: some View {
        ZStack(alignment: .topLeading) {
            if let provider = inlineConfiguringProvider {
                WelcomeInlineProviderForm(
                    provider: provider,
                    onBack: {
                        withAnimation(motionSuppressed ? nil : .spring(response: 0.30, dampingFraction: 0.86)) {
                            inlineConfiguringProvider = nil
                        }
                    },
                    onConnected: { connectedID in
                        if !recentlyConnectedProviders.contains(connectedID) {
                            recentlyConnectedProviders.insert(connectedID, at: 0)
                        }
                        withAnimation(motionSuppressed ? nil : .spring(response: 0.30, dampingFraction: 0.86)) {
                            inlineConfiguringProvider = nil
                        }
                    }
                )
                .id("inline-\(provider.rawValue)")
                .transition(
                    motionSuppressed
                        ? .identity
                        : .asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .trailing).combined(with: .opacity)
                        )
                )
            } else {
                step2SubscriptionList
                    .id("step2-list")
                    .transition(
                        motionSuppressed
                            ? .identity
                            : .asymmetric(
                                insertion: .move(edge: .leading).combined(with: .opacity),
                                removal: .move(edge: .leading).combined(with: .opacity)
                            )
                    )
            }
        }
        .clipped()
    }

    private var step2SubscriptionList: some View {
        let discovered = Array(discoveredCredentials.prefix(3))
        let providers = SubscriptionProviderID.allCases.filter { $0 != .jev }

        return VStack(alignment: .leading, spacing: 14) {
            Text("订阅额度")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(SettingsDemoTokens.text)

            if !discovered.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("本机已登录")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text3)

                    ForEach(discovered) { item in
                        discoveredCredentialRow(item)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(discovered.isEmpty ? "选择服务" : "其他服务")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text3)

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 6),
                        GridItem(.flexible(), spacing: 6),
                        GridItem(.flexible(), spacing: 6),
                    ],
                    spacing: 6
                ) {
                    ForEach(providers, id: \.rawValue) { provider in
                        WelcomeProviderGridTile(
                            provider: provider,
                            isConnected: (model.subscriptionCredentialConfigured[provider] ?? false)
                                || model.subscriptionProviders[provider]?.verificationStatus == .ok
                                || recentlyConnectedProviders.contains(provider)
                        ) {
                            withAnimation(motionSuppressed ? nil : .spring(response: 0.30, dampingFraction: 0.86)) {
                                inlineConfiguringProvider = provider
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func discoveredCredentialRow(_ item: DiscoveredLocalCredential) -> some View {
        let isConfigured = (model.subscriptionCredentialConfigured[item.provider] ?? false)
            || importedSources.contains(item.id)

        return HStack(spacing: 9) {
            ProviderBrandBadge(
                providerID: item.provider.rawValue,
                name: item.provider.displayName,
                size: 18
            )
            Text(item.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)
                .lineLimit(1)
            Spacer(minLength: 6)
            if isConfigured {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(SettingsDemoTokens.ok)
                    .transition(
                        motionSuppressed
                            ? .identity
                            : .scale(scale: 0.45).combined(with: .opacity)
                    )
            } else {
                Button("导入") {
                    performOptimisticWelcomeImport(item)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    SettingsDemoTokens.surfaceSoft,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(SettingsDemoTokens.borderStrong, lineWidth: 1)
                )
                .buttonStyle(WelcomePressScaleButtonStyle())
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .optimisticRowFeedback(
            failure: importFailures[item.id],
            onRetry: { performOptimisticWelcomeImport(item) },
            onDismiss: { importFailures.removeValue(forKey: item.id) }
        )
        .background(
            SettingsDemoTokens.surface,
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isConfigured ? SettingsDemoTokens.ok.opacity(0.38) : SettingsDemoTokens.separator,
                    lineWidth: 1
                )
        )
        .animation(
            motionSuppressed ? nil : .spring(response: 0.28, dampingFraction: 0.72),
            value: isConfigured
        )
        .help(item.sourceHint)
    }

    private func performOptimisticWelcomeImport(_ item: DiscoveredLocalCredential) {
        withAnimation(motionSuppressed ? nil : .spring(response: 0.26, dampingFraction: 0.76)) {
            _ = importedSources.insert(item.id)
            importFailures.removeValue(forKey: item.id)
        }
        item.action { success in
            if success {
                if !recentlyConnectedProviders.contains(item.provider) {
                    recentlyConnectedProviders.insert(item.provider, at: 0)
                }
            } else {
                importedSources.remove(item.id)
                let reason = model.subscriptionErrorMessages[item.provider]
                    ?? model.settingsErrorMessage
                    ?? "导入失败，请检查本机登录态"
                let nextGen = (importFailures[item.id]?.shakeGeneration ?? 0) + 1
                importFailures[item.id] = OptimisticRowFailure(
                    reason: reason,
                    shakeGeneration: nextGen
                )
            }
        }
    }

    // MARK: - Step 3: 外观与常驻偏好 (design/10 R7.4)

    private var step3AppearancePane: some View {
        let selectedStyle = coordinator.interfaceStyle
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("外观")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer(minLength: 4)
                FluentSegmentedPicker(
                    options: [
                        ("系统", AppearancePreference.system),
                        ("浅色", AppearancePreference.light),
                        ("深色", AppearancePreference.dark),
                    ],
                    selection: Binding(
                        get: { coordinator.appearanceMode },
                        set: { coordinator.setAppearanceMode($0) }
                    ),
                    accessibilityHintText: "选择配色模式"
                )
            }

            // 2 × 2 四套主题真实色板可视化缩略卡 (零主题名分支)
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8),
                ],
                spacing: 8
            ) {
                ForEach(InterfaceStylePreference.allCases, id: \.self) { style in
                    WelcomeThemeSwatchCard(
                        style: style,
                        colorScheme: effectivePreviewColorScheme,
                        selected: selectedStyle == style
                    ) {
                        withAnimation(motionSuppressed ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                            coordinator.setInterfaceStyle(style)
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            // 四行单行原生偏好卡 (无副标题, 右侧实景看板即时反馈)
            FluentCard {
                preferenceRow("布局", divided: false) {
                    FluentSegmentedPicker(
                        options: [
                            ("级联", DashboardLayoutMode.stack),
                            ("单卡", DashboardLayoutMode.tabbed),
                        ],
                        selection: Binding(
                            get: { model.layoutMode },
                            set: { model.setLayoutMode($0) }
                        ),
                        accessibilityHintText: "选择看板布局模式"
                    )
                }
                preferenceRow("仅显示图标", divided: true) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { coordinator.menuBarIconOnly },
                            set: { coordinator.setMenuBarIconOnly($0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                preferenceRow("快捷键", divided: true) {
                    let hotkey = coordinator.dashboardHotkey
                    Button {
                        withAnimation(motionSuppressed ? nil : .spring(response: 0.24, dampingFraction: 0.80)) {
                            coordinator.setDashboardHotkey(hotkey == nil ? Self.defaultHotkey : nil)
                        }
                    } label: {
                        Text(hotkey?.displayString ?? "关闭")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(
                                hotkey != nil ? SettingsDemoTokens.accent : SettingsDemoTokens.text3
                            )
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(
                                hotkey != nil
                                    ? SettingsDemoTokens.accent.opacity(0.14)
                                    : SettingsDemoTokens.surfaceSoft,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        hotkey != nil
                                            ? SettingsDemoTokens.accent.opacity(0.36)
                                            : SettingsDemoTokens.borderStrong,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(WelcomePressScaleButtonStyle())
                    .help(hotkey == nil ? "启用 ⌘⇧B 全局唤出" : "点击清除全局快捷键")
                }
                preferenceRow("开机自启动", divided: true) {
                    HStack(spacing: 6) {
                        if coordinator.launchAtLoginStatus.needsApproval {
                            Button("允许") {
                                coordinator.openSystemLoginItemsSettings()
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(SettingsDemoTokens.warn)
                            .buttonStyle(.plain)
                        }
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { coordinator.launchAtLoginEnabled },
                                set: { coordinator.setLaunchAtLogin(enabled: $0) }
                            )
                        )
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }
                }
            }
        }
    }

    private func preferenceRow<Tail: View>(
        _ title: String,
        divided: Bool,
        @ViewBuilder tail: () -> Tail
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text)
            Spacer(minLength: 8)
            tail()
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .overlay(alignment: .top) {
            if divided {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
    }

    // MARK: - 底部固定操作栏

    @ViewBuilder
    private var leftFooterBar: some View {
        switch currentStep {
        case .environmentScan:
            HStack {
                Spacer()
                WelcomePrimaryCTAButton(
                    title: "启用并继续",
                    fill: Self.bruceActionGreen
                ) {
                    _ = coordinator.completeWelcomeStep1()
                    coordinator.refreshOfficialLocalAvailability()
                    navigate(to: .subscriptionConnect)
                }
                .keyboardShortcut(.defaultAction)
            }

        case .subscriptionConnect:
            HStack(spacing: 8) {
                backGhostButton {
                    navigate(to: .environmentScan)
                }
                Spacer()
                if inlineConfiguringProvider == nil {
                    Button("跳过") {
                        navigate(to: .appearanceAndShortcut)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .buttonStyle(WelcomePressScaleButtonStyle())
                    .padding(.horizontal, 6)
                    .transition(.opacity)

                    WelcomePrimaryCTAButton(
                        title: "下一步",
                        fill: SettingsDemoTokens.accent
                    ) {
                        navigate(to: .appearanceAndShortcut)
                    }
                    .keyboardShortcut(.defaultAction)
                    .transition(.opacity)
                }
            }
            .animation(
                motionSuppressed ? nil : .easeOut(duration: 0.18),
                value: inlineConfiguringProvider
            )

        case .appearanceAndShortcut:
            HStack(spacing: 8) {
                backGhostButton {
                    navigate(to: .subscriptionConnect)
                }
                Spacer()
                WelcomePrimaryCTAButton(
                    title: "打开看板",
                    fill: Self.bruceActionGreen
                ) {
                    _ = coordinator.completeWelcomeWizard()
                    onFinish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func backGhostButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 11, weight: .medium))
                Text("上一步")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(SettingsDemoTokens.text2)
            .contentShape(Rectangle())
        }
        .buttonStyle(WelcomePressScaleButtonStyle())
    }
}

// MARK: - Step 1 阶梯揭示源行

private struct WelcomeStaggeredSourceRow: View {
    @Environment(\.motionSuppressed) private var motionSuppressed

    let source: WelcomeLocalSourceItem
    let index: Int
    let revealEpoch: Int

    @State private var revealed = false
    @State private var revealTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 9) {
            if let agentID = source.agentID {
                AgentBrandBadge(
                    asset: AgentBrandPalette.asset(forAgent: agentID),
                    seriesHex: source.brandHex,
                    size: AgentBrandBadge.configurationSize,
                    followsTheme: false,
                    fallbackMonogram: String(source.name.prefix(1)).uppercased(),
                    frameless: true
                )
            } else {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(Color(hex: source.brandHex).opacity(0.16))
                    .frame(
                        width: AgentBrandBadge.configurationSize,
                        height: AgentBrandBadge.configurationSize
                    )
                    .overlay(
                        Text("CC")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(hex: source.brandHex))
                    )
            }

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                    if let badge = source.subBadge {
                        Text(badge)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text3)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                SettingsDemoTokens.surface,
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                            )
                    }
                }
                Text(source.pathHint)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            Text(source.isReady ? "就绪" : "未安装")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(source.isReady ? SettingsDemoTokens.ok : SettingsDemoTokens.text3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            SettingsDemoTokens.surfaceSoft,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .opacity((revealed || motionSuppressed ? 1.0 : 0.0) * (source.isReady ? 1.0 : 0.52))
        .offset(y: revealed || motionSuppressed ? 0 : 7)
        .onAppear {
            triggerReveal()
        }
        .onChange(of: revealEpoch) { _, _ in
            guard !motionSuppressed else { return }
            revealTask?.cancel()
            revealed = false
            revealTask = Task { @MainActor in
                // 让出至少一帧, 避免 SwiftUI 将 false -> true 合并成无动画的同一事务.
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                triggerReveal()
            }
        }
        .onDisappear {
            revealTask?.cancel()
            revealTask = nil
        }
    }

    private func triggerReveal() {
        if motionSuppressed {
            revealed = true
            return
        }
        let delay = Double(min(index, 8)) * 0.030
        withAnimation(.spring(response: 0.34, dampingFraction: 0.85).delay(delay)) {
            revealed = true
        }
    }
}

// MARK: - Step 2 交互服务商网格卡 (悬停轻提 + 按压回弹 + 状态点弹入)

private struct WelcomeProviderGridTile: View {
    @Environment(\.motionSuppressed) private var motionSuppressed

    let provider: SubscriptionProviderID
    let isConnected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ProviderBrandBadge(
                    providerID: provider.rawValue,
                    name: provider.displayName,
                    size: 16
                )
                Text(provider.displayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isConnected {
                    FluentStatusDot(level: .ok)
                        .transition(
                            motionSuppressed
                                ? .identity
                                : .scale(scale: 0.3).combined(with: .opacity)
                        )
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 34)
            .background(
                isConnected
                    ? SettingsDemoTokens.ok.opacity(isHovered ? 0.15 : 0.10)
                    : (isHovered ? SettingsDemoTokens.surfaceHover : SettingsDemoTokens.surface),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isConnected
                            ? SettingsDemoTokens.ok.opacity(0.40)
                            : (isHovered ? SettingsDemoTokens.borderStrong : SettingsDemoTokens.separator),
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(WelcomePressScaleButtonStyle())
        .onHover { hovering in
            withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.13)) {
                isHovered = hovering
            }
        }
        .animation(
            motionSuppressed ? nil : .spring(response: 0.28, dampingFraction: 0.72),
            value: isConnected
        )
    }
}

// MARK: - 触感主按钮与通用按压缩放样式

private struct WelcomePrimaryCTAButton: View {
    @Environment(\.motionSuppressed) private var motionSuppressed

    let title: String
    let fill: Color
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .offset(x: isHovered && !motionSuppressed ? 2.5 : 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .frame(height: 33)
            .background(
                fill.opacity(isHovered ? 0.90 : 1.0),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(WelcomePressScaleButtonStyle())
        .onHover { hovering in
            withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}

private struct WelcomePressScaleButtonStyle: ButtonStyle {
    @Environment(\.motionSuppressed) private var motionSuppressed

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !motionSuppressed ? 0.97 : 1.0)
            .animation(
                motionSuppressed ? nil : .spring(response: 0.20, dampingFraction: 0.75),
                value: configuration.isPressed
            )
    }
}

// MARK: - Step 3 四主题色板可视化缩略卡 (经 ThemeSpec 驱动, 零主题名分支)

private struct WelcomeThemeSwatchCard: View {
    @Environment(\.motionSuppressed) private var motionSuppressed

    let style: InterfaceStylePreference
    let colorScheme: ColorScheme
    let selected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let spec = ThemeSpec(ResolvedTheme(interfaceStyle: style), colorScheme: colorScheme)
        let swatchRadius = min(8, spec.cardRadius)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: swatchRadius, style: .continuous)
                        .fill(spec.panelFill)

                    if spec.showsDotGrid {
                        Canvas { context, size in
                            let step: CGFloat = 7
                            var y: CGFloat = 4
                            while y < size.height {
                                var x: CGFloat = 4
                                while x < size.width {
                                    context.fill(
                                        Path(CGRect(x: x, y: y, width: 1, height: 1)),
                                        with: .color(spec.secondary.opacity(0.22))
                                    )
                                    x += step
                                }
                                y += step
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: swatchRadius, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("124M")
                                .font(
                                    spec.usesInstrumentType
                                        ? NothingFont.display(12, weight: .bold)
                                        : NothingFont.ui(12, weight: .bold)
                                )
                                .foregroundStyle(spec.heroStyle(for: 124_300_000))
                            Spacer()
                            RoundedRectangle(
                                cornerRadius: spec.dotRadius == 0 ? 0 : 3,
                                style: .continuous
                            )
                            .fill(spec.accent)
                            .frame(width: 6, height: 6)
                        }

                        Spacer(minLength: 4)

                        swatchMeter(spec: spec)
                    }
                    .padding(6)
                }
                .frame(height: 38)
                .overlay(
                    RoundedRectangle(cornerRadius: swatchRadius, style: .continuous)
                        .strokeBorder(
                            spec.border == .clear ? Color.primary.opacity(0.10) : spec.border,
                            lineWidth: 1
                        )
                )

                HStack(spacing: 4) {
                    Text(style.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(SettingsDemoTokens.accent)
                            .transition(
                                motionSuppressed
                                    ? .identity
                                    : .scale(scale: 0.45).combined(with: .opacity)
                            )
                    }
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected
                    ? SettingsDemoTokens.accent.opacity(0.11)
                    : (isHovered ? SettingsDemoTokens.surfaceHover : SettingsDemoTokens.surface),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        selected
                            ? SettingsDemoTokens.accent
                            : (isHovered ? SettingsDemoTokens.accent.opacity(0.45) : SettingsDemoTokens.borderStrong),
                        lineWidth: selected ? 1.5 : 1
                    )
            )
            .scaleEffect(isHovered && !selected && !motionSuppressed ? 1.012 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(WelcomePressScaleButtonStyle())
        .onHover { hovering in
            withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .animation(
            motionSuppressed ? nil : .spring(response: 0.28, dampingFraction: 0.76),
            value: selected
        )
    }

    @ViewBuilder
    private func swatchMeter(spec: ThemeSpec) -> some View {
        switch spec.meter {
        case .segmented:
            HStack(spacing: 1.5) {
                ForEach(0..<10, id: \.self) { index in
                    RoundedRectangle(cornerRadius: spec.meterSegmentRadius, style: .continuous)
                        .fill(index < 6 ? spec.levelNormal : spec.meterTrack)
                        .frame(height: 4)
                }
            }
        case .continuous:
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(spec.meterTrack)
                    Capsule()
                        .fill(spec.levelNormal)
                        .frame(width: proxy.size.width * 0.62)
                }
            }
            .frame(height: 4)
        }
    }
}
