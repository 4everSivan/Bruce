import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

@main
struct BruceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel
    @StateObject private var coordinator: OnboardingCoordinator
    @StateObject private var diagnostics: DiagnosticService
    @StateObject private var updates: SoftwareUpdateService
    @StateObject private var pricingSync: PricingCatalogSyncService
    @StateObject private var billingStore: MonthlyBillingStore
    private let runtime: AppRuntime
    private let scheduler: RefreshScheduler
    private let runner: CollectorExecutable & CollectorRuntimeControlling
    private let bootstrap: ApplicationBootstrap
    private let settingsWindowController: SettingsWindowController
    private let welcomeWindowController: WelcomeWindowController
    private let statusItemController: MenuBarStatusItemController
    private let hotkeyMonitor: GlobalHotkeyMonitor

    init() {
        // T52: 启动最早阶段清除意外继承的 TZ 环境变量并重置系统时区缓存，
        // 必须早于 Scheduler / Model / Formatters 初始化，统一对齐系统真实时区。
        _ = HostTimezoneGuard.sanitizeProcessEnvironment()
        // Nothing 主题字体: UI 构建前注册 (失败静默回退 .system, 幂等).
        NothingFont.activate()
        let configStore = try? OnboardingConfigurationStore()
        let rustURL = Self.resolveRustCollectorURL()
        let collectorRuntime: CollectorRuntimeStatus
        if rustURL != nil {
            collectorRuntime = .rustAvailable
        } else {
            collectorRuntime = .rustUnavailable
        }
        let runner: CollectorExecutable & CollectorRuntimeControlling
        if let rustURL {
            runner = RustBinaryAdapter(executableURL: rustURL)
        } else {
            runner = UnavailableCollectorAdapter()
        }
        self.runner = runner
        // 默认存储不可用时退到临时目录; 临时目录也建不出来说明文件系统已不可用,
        // 与此前 try! 同样终止, 但带可读原因 (C228: 原第三次 try! 与第二次是同一调用, 必然再失败)。
        let fallbackRootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-fallback")
        guard let resolvedStore = (try? ArtifactStore())
            ?? (try? ArtifactStore(rootURL: fallbackRootURL)) else {
            fatalError("ArtifactStore 默认目录与临时目录 \(fallbackRootURL.path) 均不可用")
        }
        // 配置与凭证存储在 Scheduler 输入提供器和 Coordinator 之间共享同一实例
        let keychainAccessController = KeychainAccessController(
            policy: KeychainAccessPolicy(
                configuration: configStore?.load()?.keychainAccess
                    ?? KeychainAccessConfiguration()
            )
        )
        let credentialStore = ProtectedFileCredentialStore(
            accessController: keychainAccessController,
            fallbackKeychainStore: KeychainCredentialStore(
                accessController: keychainAccessController
            )
        )
        // Codex v2: 单一 store / OAuth client / token manager, 供登录、
        // 运行输入提供器和 Coordinator 共享 (任务 5 装配).
        let codexStore = CodexCredentialStore(store: credentialStore)
        let codexTokenManager = CodexTokenManager(
            store: codexStore,
            client: CodexOAuthClient.defaultClient()
        )
        let runInputProvider = OnboardingRunInputProvider(
            configStore: configStore,
            credentialStore: credentialStore,
            codexTokenInjector: codexTokenManager,
            codexStore: codexStore,
            keychainAccessController: keychainAccessController,
            externalCredentialReader: SystemExternalCredentialReader(
                homeURL: FileManager.default.homeDirectoryForCurrentUser,
                accessController: keychainAccessController
            )
        )
        // 与 runInputProvider 共享同一 Keychain 实例, 保证轮换写回与注入一致.
        let credentialUpdateCoordinator = CredentialUpdateCoordinator(
            credentialStore: credentialStore
        )
        let scheduler = RefreshScheduler(
            executor: runner, store: resolvedStore,
            runInputProvider: runInputProvider,
            credentialUpdateCoordinator: credentialUpdateCoordinator,
            networkReachability: SystemNetworkReachability(),
            screenLockState: SystemScreenLockMonitor(),
            quotaAlertStateStore: .standard
        )
        // 任务 9: 把 Codex token manager 挂到 Scheduler, 支持
        // quota 401 定向重试自愈 (强制刷新被挑战账号).
        scheduler.codexTokenManager = codexTokenManager
        self.scheduler = scheduler

        // 单一 AppModel: UI 和 Coordinator 共享同一实例
        let model = AppModel()
        model.collectorExecutableURL = rustURL
        let runtime = AppRuntime()
        self.runtime = runtime
        _model = StateObject(wrappedValue: model)
        let coordinator = OnboardingCoordinator(
            scheduler: scheduler,
            model: model,
            runtime: runtime,
            configStore: configStore,
            credentialStore: credentialStore,
            keychainAccessController: keychainAccessController,
            codexStore: codexStore,
            codexTokenManager: codexTokenManager,
            collectorRuntime: collectorRuntime
        )
        _coordinator = StateObject(wrappedValue: coordinator)
        let diagnostics = DiagnosticService(
            model: model,
            scheduler: scheduler,
            store: resolvedStore
        )
        _diagnostics = StateObject(wrappedValue: diagnostics)
        // 软件更新 (07 §4.2): 失败的手动检查经 AppModel 状态行告警, 安装完成后由等待器重启.
        let updates = SoftwareUpdateService(
            model: model,
            terminate: { NSApplication.shared.terminate(nil) }
        )
        _updates = StateObject(wrappedValue: updates)
        let billingStore = MonthlyBillingStore(
            transport: CollectorBillingBridgeClient(executableURL: rustURL),
            initialPreferences: coordinator.billingPreferences,
            savePreferences: { [weak coordinator] updated in
                coordinator?.saveBillingPreferences(updated)
            }
        )
        _billingStore = StateObject(wrappedValue: billingStore)
        let pricingSync = PricingCatalogSyncService(model: model)
        pricingSync.onCatalogUpdated = { [weak scheduler, weak billingStore, weak model, weak coordinator] in
            scheduler?.refresh(.agentUsage)
            if let billingStore {
                Task { @MainActor in
                    await billingStore.reloadAfterCatalogSync(
                        artifact: model?.decodedAgentUsageArtifact(),
                        enabledProviderIDs: coordinator?.enabledSubscriptionProviderIDs ?? []
                    )
                }
            }
        }
        _pricingSync = StateObject(wrappedValue: pricingSync)
        bootstrap = ApplicationBootstrap(
            runtime: runtime,
            scheduler: scheduler,
            runner: runner,
            coordinator: coordinator,
            runInputProvider: runInputProvider,
            codexTokenManager: codexTokenManager,
            model: model,
            codexMigration: codexStore
        )
        let settingsController = SettingsWindowController(
            model: model,
            coordinator: coordinator,
            diagnostics: diagnostics,
            updates: updates,
            pricingSync: pricingSync,
            billingStore: billingStore
        )
        self.settingsWindowController = settingsController
        let statusController = MenuBarStatusItemController(
            model: model,
            coordinator: coordinator,
            openSettings: { [settingsController] in
                settingsController.present()
            },
            openSubscriptionSettings: { [settingsController] in
                settingsController.present(category: .subscription)
            },
            openModelUsageSettings: { [settingsController] in
                settingsController.present(category: .agentUsage)
            },
            terminateApplication: {
                NSApplication.shared.terminate(nil)
            }
        )
        self.statusItemController = statusController
        let welcomeController = WelcomeWindowController(
            model: model,
            coordinator: coordinator,
            onCompleteOpenDashboard: { [weak statusController] in
                statusController?.openDashboardIfNeeded()
            },
            onOpenSubscriptionSettings: { [weak settingsController] _ in
                settingsController?.present(category: .subscription)
            },
            isSettingsWindowVisible: { [weak settingsController] in
                settingsController?.managedWindow?.isVisible == true
            }
        )
        self.welcomeWindowController = welcomeController
        settingsController.onReopenWelcome = { [weak welcomeController] in
            welcomeController?.present()
        }
        // C274: 登记受管窗口宿主并联动关闭取消, 浅色/深色切换时各可见窗同步自上而下渐变过渡.
        bootstrap.registerAppearanceTransitionHost(statusController)
        bootstrap.registerAppearanceTransitionHost(settingsController)
        bootstrap.registerAppearanceTransitionHost(welcomeController)
        statusController.onCancelAppearanceTransition = { [bootstrap, weak statusController] in
            guard let statusController else { return }
            bootstrap.cancelAppearanceTransition(for: statusController)
        }
        settingsController.onWindowWillClose = { [bootstrap, weak settingsController] in
            guard let settingsController else { return }
            bootstrap.cancelAppearanceTransition(for: settingsController)
        }
        welcomeController.onWindowWillClose = { [bootstrap, weak welcomeController] in
            guard let welcomeController else { return }
            bootstrap.cancelAppearanceTransition(for: welcomeController)
        }
        // 单一投递出口: quota + egress 合并批次, eventId 去重后只 show 一次 (T30).
        let statusAlertCenter = StatusAlertCenter { [weak statusController] items in
            statusController?.showStatusAlertBubble(items: items)
        }
        bootstrap.onStatusAlerts = { items in
            statusAlertCenter.deliver(items)
        }
        let monitor = GlobalHotkeyMonitor(
            onPress: { [weak statusController] in
                statusController?.toggleDashboard()
            },
            onRegistrationFailure: { [weak model] message in
                model?.setSettingsError(message)
            }
        )
        self.hotkeyMonitor = monitor
        coordinator.setHotkeyMonitor(monitor)
        startApplicationIfNeeded()
    }

    var body: some Scene {
        // 状态项与弹出面板由 AppDelegate 自管理; 无可见 SwiftUI 场景.
        // 设置窗口统一由 SettingsWindowController 单例管理 (带 Dock 图标 / Cmd-Tab 焦点 / 单实例防重).
        // Settings 场景仅提供空占位锚点, 避免默认弹窗; Cmd+, 系统快捷键统一派发至 settingsWindowController.
        Settings {
            EmptyView()
                .frame(width: 0, height: 0)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    settingsWindowController.present()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }

    private func startApplicationIfNeeded() {
        appDelegate.configure(
            runtime: runtime,
            settingsWindowController: settingsWindowController,
            welcomeWindowController: welcomeWindowController,
            statusItemController: statusItemController,
            hotkeyMonitor: hotkeyMonitor,
            startApplication: {
                Task { @MainActor in
                    let didStart = await bootstrap.startIfNeeded()
                    if didStart {
                        updates.start()
                        pricingSync.start()
                    }
                    if didStart, coordinator.shouldPresentWelcomeOnStartup {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            welcomeWindowController.present()
                        }
                    }
                }
            },
            stopServices: {
                // C256: 退出时联动停止后台调度与在途任务。
                updates.stop()
                pricingSync.stop()
                runtime.stopScheduling()
            }
        )
    }

    private static func resolveRustCollectorURL() -> URL? {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["BRUCE_COLLECTOR_PATH"], !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        if let resourceURL = Bundle.main.resourceURL {
            let packaged = resourceURL.appendingPathComponent("Bruce-collector")
            if FileManager.default.isExecutableFile(atPath: packaged.path) {
                return packaged
            }
        }
        #if DEBUG
        let executable = URL(fileURLWithPath: CommandLine.arguments[0])
        var current = executable.deletingLastPathComponent()
        for _ in 0..<10 {
            for relativePath in [
                "core/collector/target/debug/Bruce-collector",
                "core/collector/target/release/Bruce-collector"
            ] {
                let candidate = current.appendingPathComponent(relativePath)
                if FileManager.default.isExecutableFile(atPath: candidate.path) {
                    return candidate
                }
            }
            current = current.deletingLastPathComponent()
        }
        #endif
        return nil
    }
}
