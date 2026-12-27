import AppKit
import Foundation
import BruceAppCore
import BruceOnboardingCore

/// 协调 Onboarding 扫描, 连接验证, 授权确认和 Scheduler 启用.
/// 本机扫描不产生外部请求; 外部验证只在用户主动操作或授权版本有效时触发.
/// 未确认统一授权时所有模块保持禁用; 授权后由 Gate 决定启用哪些模块.
/// 订阅 CRUD 由 SubscriptionService 承担, 本类保留同签名 thin façade (Settings 零变更).
@MainActor
final class OnboardingCoordinator: ObservableObject {
    static let currentConsentVersion = 1

    /// 用户在授权区选择的模块, 与配置持久化同步.
    @Published var selectedModules: Set<CollectorModule>
    /// 当前是否处于授权版本有效状态.
    @Published private(set) var consentConfirmed: Bool
    /// 首次启动欢迎向导完成版本 (T22).
    @Published private(set) var welcomeCompletedVersion: Int?
    /// 自动刷新间隔 (分钟), 与配置持久化同步.
    @Published private(set) var refreshIntervalMinutes: Int
    /// 外观偏好, 与配置持久化同步; 面板和设置窗口据此覆盖 colorScheme.
    @Published private(set) var appearanceMode: AppearancePreference
    /// 看板界面风格, 与配置持久化同步.
    @Published private(set) var interfaceStyle: InterfaceStylePreference
    /// 全局快捷键 (打开/关闭仪表盘), 与配置持久化同步; nil 表示未设置.
    @Published private(set) var dashboardHotkey: GlobalHotkey?
    /// Bruce 自有 Keychain 项目是否已完成访问配置.
    /// 只保存非敏感状态, 不保存系统密码或凭证内容.
    @Published private(set) var keychainAccessConfigured: Bool
    /// Bruce Keychain 当前运行时状态; blocked 不回写为 granted.
    @Published private(set) var keychainAccessState: KeychainAccessState
    /// 已显式允许的外部 CLI 来源.
    @Published private(set) var externalKeychainSources: Set<KeychainExternalSource>
    /// 全局界面动效偏好 (C145), 与配置持久化同步.
    @Published private(set) var motionPreference: MotionPreference
    /// 月度账单与 Coding Plan 计费偏好 (T58, design/18 R6.1).
    @Published private(set) var billingPreferences: BillingUserPreferences
    /// 开机自启动在系统登录项中的状态 (12-开机自启动.md, T25).
    @Published private(set) var launchAtLoginStatus: LaunchAtLoginStatus
    /// 开机自启动是否已启用.
    var launchAtLoginEnabled: Bool {
        launchAtLoginStatus.isEnabled
    }
    /// 国家分组及其专用代理端口，不包含凭据。
    @Published private(set) var egressGroups: EgressCountryGroups
    @Published var requestedEgressSettings = false
    /// 可注入的系统「减弱动态效果」读取 (测试), 默认读系统; C145.
    var systemReduceMotion: () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    /// 系统无障碍显示选项变更观察 (C145). nonisolated(unsafe) 仅为让
    /// nonisolated deinit 能注销观察者; 令牌本身只在主线程写入一次.
    nonisolated(unsafe) private var systemMotionObserver: NSObjectProtocol?

    /// 是否抑制全部显式动效: 唯一裁决点, 只由 MotionPreference 组合系统值给出.
    var motionSuppressed: Bool {
        motionPreference.suppressesMotion(systemReduceMotion: systemReduceMotion())
    }

    /// 看板运行态主题.
    var resolvedTheme: ResolvedTheme { ResolvedTheme(interfaceStyle: interfaceStyle) }

    /// 订阅 provider 展示顺序 (转发 SubscriptionService, 保持 Settings 观察入口).
    var subscriptionProviderOrder: [SubscriptionProviderID] {
        subscriptions.subscriptionProviderOrder
    }

    /// Codex 设备码登录展示状态 (转发 SubscriptionService).
    var codexDeviceLogin: DeviceLoginPresentation? {
        subscriptions.codexDeviceLogin
    }

    /// Grok Bot PKCE 浏览器登录展示状态 (转发 SubscriptionService, T40).
    var grokBotLogin: GrokBotLoginPresentation? {
        subscriptions.grokBotLogin
    }

    /// T63: Google One AI 活跃邮箱变更时同步到 CollectorRunInputProvider.
    var onGoogleOneActiveEmailChanged: ((String?) -> Void)? {
        get { subscriptions.onGoogleOneActiveEmailChanged }
        set { subscriptions.onGoogleOneActiveEmailChanged = newValue }
    }

    private let scheduler: RefreshScheduler
    private let model: AppModel
    private let runtime: AppRuntime
    private let configStore: OnboardingConfigurationStore?
    private let scanner: LocalDependencyScanner
    private let homeURL: URL
    private let collectorRuntime: CollectorRuntimeStatus
    private let keychainAccessController: KeychainAccessController
    private var gate: CollectorActivationGate
    private let subscriptions: SubscriptionService
    private var hotkeyMonitor: GlobalHotkeyMonitor?
    private let launchAtLoginService: LaunchAtLoginServiceProtocol
    /// C287: 仅追踪用户从看板手动发起的刷新, 用于结束后弹出轻量 Toast (自动后台刷新保持静默).
    private enum ManualDashboardRefreshKind {
        case full
        case localUsage
    }
    private var pendingManualDashboardRefresh: ManualDashboardRefreshKind?
    private var pendingManualSubscriptionRefreshes: Set<SubscriptionProviderID> = []

    init(
        scheduler: RefreshScheduler,
        model: AppModel,
        runtime: AppRuntime,
        configStore: OnboardingConfigurationStore? = try? OnboardingConfigurationStore(),
        credentialStore: CredentialStore? = nil,
        keychainAccessController: KeychainAccessController? = nil,
        codexStore: CodexCredentialStore? = nil,
        codexTokenManager: CodexTokenManager? = nil,
        scanner: LocalDependencyScanner? = nil,
        verifier: ProviderConnectionVerifier = ProviderConnectionVerifier(),
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        localProbe: LocalCredentialProbe? = nil,
        consentVersion: Int = OnboardingCoordinator.currentConsentVersion,
        collectorRuntime: CollectorRuntimeStatus = .rustUnavailable,
        launchAtLoginService: LaunchAtLoginServiceProtocol = SystemLaunchAtLoginService()
    ) {
        self.scheduler = scheduler
        self.model = model
        self.runtime = runtime
        self.configStore = configStore
        self.homeURL = homeURL
        self.collectorRuntime = collectorRuntime
        self.launchAtLoginService = launchAtLoginService
        self.launchAtLoginStatus = launchAtLoginService.status
        let config = configStore?.load()
        self.egressGroups = config?.egressGroups ?? EgressCountryGroups()
        let resolvedKeychainAccessController = keychainAccessController
            ?? KeychainAccessController(
                policy: KeychainAccessPolicy(
                    configuration: config?.keychainAccess
                        ?? KeychainAccessConfiguration()
                )
            )
        self.keychainAccessController = resolvedKeychainAccessController
        let resolvedCredentialStore: CredentialStore = credentialStore
            ?? ProtectedFileCredentialStore(
                accessController: resolvedKeychainAccessController,
                fallbackKeychainStore: KeychainCredentialStore(
                    accessController: resolvedKeychainAccessController
                )
            )
        let resolvedStore = codexStore
            ?? CodexCredentialStore(store: resolvedCredentialStore)
        let resolvedTokenManager = codexTokenManager ?? CodexTokenManager(
            store: resolvedStore,
            client: CodexOAuthClient.defaultClient()
        )
        let resolvedProbe = localProbe ?? LocalCredentialProbe(
            homeURL: homeURL,
            accessController: resolvedKeychainAccessController
        )
        self.scanner = scanner ?? LocalDependencyScanner(
            paths: .standard(home: homeURL)
        )
        let confirmedVersion = config?.consentVersion
        self.gate = CollectorActivationGate(
            consentVersion: consentVersion,
            confirmedConsentVersion: confirmedVersion
        )
        self.selectedModules = Set(
            (config?.selectedModules ?? []).compactMap {
                CollectorModule(rawValue: $0)
            }
        )
        self.consentConfirmed = confirmedVersion == consentVersion
        self.welcomeCompletedVersion = config?.welcomeCompletedVersion
        let resolvedInterval = config?.resolvedRefreshIntervalMinutes
            ?? OnboardingConfiguration.defaultRefreshIntervalMinutes
        self.refreshIntervalMinutes = resolvedInterval
        scheduler.updateRefreshInterval(TimeInterval(resolvedInterval * 60))
        self.appearanceMode = config?.resolvedAppearanceMode ?? .system
        self.interfaceStyle = (config?.resolvedTheme ?? .nothing).interfaceStyle
        self.dashboardHotkey = config?.resolvedDashboardHotkey
        self.keychainAccessConfigured = config?.keychainAccessConfigured ?? false
        self.keychainAccessState = resolvedKeychainAccessController.policy.state
        self.externalKeychainSources = config?.keychainAccess.externalSources ?? []
        // C209: 锁屏暂停订阅刷新与额度预警气泡开关已退役, 行为恒开,
        // 不再从配置读取或同步调度器 (见 design/02 §7.2 与 §15).
        self.motionPreference = config?.resolvedMotionPreference ?? .system
        self.billingPreferences = config?.billingPreferences ?? BillingUserPreferences()

        // SubscriptionService 在 self 部分初始化后创建; objectWillChange 经回调转发.
        // 使用临时无回调初始化, 随后在下方挂载 (init 内无法弱引用 self 前完成全量).
        let service = SubscriptionService(
            model: model,
            configStore: configStore,
            credentialStore: resolvedCredentialStore,
            codexStore: resolvedStore,
            codexTokenManager: resolvedTokenManager,
            keychainAccessController: resolvedKeychainAccessController,
            verifier: verifier,
            homeURL: homeURL,
            localProbe: resolvedProbe
        )
        self.subscriptions = service
        publishMenuBarMetrics(from: config)

        // 挂载状态变更转发: Settings 仍观察 Coordinator.
        service.bindStateChange { [weak self] in
            self?.objectWillChange.send()
        }

        // C020: 验证通过后立即定向刷新该 Provider, 使新配置订阅即时上仪表盘.
        service.onProviderVerified = { [weak self] id in
            self?.refreshSubscription(id)
        }

        // T18: 账号重命名后定向刷新, 让 collector 重新注入 display_name.
        service.onAccountRenamed = { [weak self] id in
            self?.refreshSubscription(id)
        }

        // C145: 系统「减弱动态效果」可能在运行中切换; 偏好为 system 时需立即重算,
        // 否则注入到视图树的环境值会停留在启动时的旧判定.
        systemMotionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.objectWillChange.send()
            }
        }
    }

    /// 对最新配置原子应用分组变更；失败不更新界面或凭据。
    func updateEgressGroups(_ mutate: (inout EgressCountryGroups) throws -> Void) {
        guard let configStore, var config = configStore.load() else {
            model.setSettingsError("无法读取配置，出口分组未更改")
            return
        }
        do {
            try mutate(&config.egressGroups)
            try configStore.save(config)
            egressGroups = config.egressGroups
        } catch EgressCountryGroupError.invalidCountry {
            model.setSettingsError("请输入有效的两位国家代码")
        } catch EgressCountryGroupError.duplicateCountry {
            model.setSettingsError("该国家已存在")
        } catch {
            model.setSettingsError("无法保存出口分组，请检查配置文件")
        }
    }

    deinit {
        if let systemMotionObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(systemMotionObserver)
        }
    }

    var collectorRuntimeStatus: CollectorRuntimeStatus {
        collectorRuntime
    }

    /// 启动时是否应自动呈现首次启动欢迎向导 (T22, 10-首次启动欢迎与引导向导 §4.2 R1).
    /// 存量老用户 (welcomeCompletedVersion == nil 但已同时完成 consentConfirmed 与 keychainAccessConfigured)
    /// 平滑免打扰, 返回 false.
    var shouldPresentWelcomeOnStartup: Bool {
        WelcomeOnboardingPresentation.shouldPresentWelcome(
            welcomeCompletedVersion: welcomeCompletedVersion,
            consentConfirmed: consentConfirmed,
            keychainAccessConfigured: keychainAccessConfigured
        )
    }

    // MARK: - 订阅额度 (SubscriptionService façade)

    func saveAndVerifyDeepSeek(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.saveAndVerifyDeepSeek(apiKey: apiKey, completion: completion)
    }

    func saveAndVerifyVolcengine(
        accessKey: String,
        secretKey: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        subscriptions.saveAndVerifyVolcengine(
            accessKey: accessKey,
            secretKey: secretKey,
            completion: completion
        )
    }

    func saveAndVerifyZhipu(
        apiKey: String,
        baseURL: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        subscriptions.saveAndVerifyZhipu(apiKey: apiKey, baseURL: baseURL, completion: completion)
    }

    func importVolcengineFromCCSwitch(completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importVolcengineFromCCSwitch(completion: completion)
    }

    func saveAndVerifyKimi(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.saveAndVerifyKimi(apiKey: apiKey, completion: completion)
    }

    func saveAndVerifyStepFun(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.saveAndVerifyStepFun(apiKey: apiKey, completion: completion)
    }

    func saveAndVerifyJev(
        apiKey: String,
        balance: Double? = nil,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        subscriptions.saveAndVerifyJev(apiKey: apiKey, balance: balance, completion: completion)
    }

    func saveAndVerifyCline(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.saveAndVerifyCline(apiKey: apiKey, completion: completion)
    }

    /// T41: Ollama 订阅 API Key 录入并在线试查.
    func saveAndVerifyOllama(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.saveAndVerifyOllama(apiKey: apiKey, completion: completion)
    }

    func importClaudeFromLocal(completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importClaudeFromLocal(completion: completion)
    }

    func importClaudeFromPaste(_ paste: String, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importClaudeFromPaste(paste, completion: completion)
    }

    func importGrokFromLocal(completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importGrokFromLocal(completion: completion)
    }

    func importGrokFromPaste(_ paste: String, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importGrokFromPaste(paste, completion: completion)
    }

    /// Grok Bot (T40): 独立 PKCE 浏览器登录新账号.
    func loginGrokBotNewAccount() {
        subscriptions.loginGrokBotNewAccount()
    }

    func cancelGrokBotLogin() {
        subscriptions.cancelGrokBotLogin()
    }

    func reopenGrokBotLoginPage() {
        subscriptions.reopenGrokBotLoginPage()
    }

    /// OpenCode: 表单录入 API Key 与可选 Workspace ID (C205).
    func saveAndVerifyOpenCodeGo(
        apiKey: String,
        workspaceId: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        subscriptions.saveAndVerifyOpenCodeGo(
            apiKey: apiKey,
            workspaceId: workspaceId,
            completion: completion
        )
    }

    /// 用已存凭证重跑验证 (设置页"重新验证"统一入口).
    func reverify(_ id: SubscriptionProviderID) {
        Task { await subscriptions.reverify(id) }
    }

    /// C288: 服务顶栏校验凭据按钮入口 (带轻量通过 Toast).
    func verifyProviderCredentials(_ id: SubscriptionProviderID) {
        Task { await subscriptions.verifyProviderCredentials(id) }
    }

    /// C288: 读取单账号非敏感脱敏配置摘要 (供编辑页展示, 不暴露明文密钥).
    func accountCredentialPreview(
        for id: SubscriptionProviderID,
        accountID: String
    ) -> AccountCredentialPreview {
        subscriptions.accountCredentialPreview(for: id, accountID: accountID)
    }

    /// C288: 新建账号后写入可选自定义名称.
    func applyCustomLabelForNewAccount(
        provider: SubscriptionProviderID,
        accountID: String,
        label: String
    ) {
        subscriptions.applyCustomLabelForNewAccount(
            provider: provider,
            accountID: accountID,
            label: label
        )
    }

    /// C288: 原地编辑已配置账号 (名称/站点/Workspace ID/替换密钥或粘贴凭证).
    func updateAccountConfiguration(
        provider: SubscriptionProviderID,
        accountID: String,
        label: String,
        newAPIKey: String,
        newSecretKey: String,
        workspaceId: String,
        zhipuSiteIsCN: Bool,
        cliPaste: String,
        completion: @escaping (Bool) -> Void
    ) {
        subscriptions.updateAccountConfiguration(
            provider: provider,
            accountID: accountID,
            label: label,
            newAPIKey: newAPIKey,
            newSecretKey: newSecretKey,
            workspaceId: workspaceId,
            zhipuSiteIsCN: zhipuSiteIsCN,
            cliPaste: cliPaste,
            completion: completion
        )
    }

    /// C288: 单账号凭据校验 (供配置账号页底栏「校验此账号」使用).
    func verifyAccount(accountID: String, from id: SubscriptionProviderID) {
        Task { await subscriptions.verifyAccount(accountID: accountID, from: id) }
    }

    func importCodexFromLocalCLI(completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importCodexFromLocalCLI(completion: completion)
    }

    func importCodexFromCCSwitch(completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importCodexFromCCSwitch(completion: completion)
    }

    func loginCodexNewAccount() {
        subscriptions.loginCodexNewAccount()
    }

    func cancelCodexLogin() {
        subscriptions.cancelCodexLogin()
    }

    func reopenCodexLoginPage() {
        subscriptions.reopenCodexLoginPage()
    }

    func addSubscriptionProvider(_ id: SubscriptionProviderID) {
        subscriptions.addSubscriptionProvider(id)
    }

    func removeSubscriptionProvider(
        _ id: SubscriptionProviderID,
        completion: ((Bool) -> Void)? = nil
    ) {
        subscriptions.removeSubscriptionProvider(id, completion: completion)
    }

    /// C278: 新添加但未保存凭据就关闭配置窗时回滚空配置条目.
    @discardableResult
    func rollbackAddedSubscriptionProviderIfUnconfigured(_ id: SubscriptionProviderID) -> Bool {
        subscriptions.rollbackAddedSubscriptionProviderIfUnconfigured(id)
    }

    func setSubscriptionProviderEnabled(_ id: SubscriptionProviderID, _ enabled: Bool) {
        subscriptions.setSubscriptionProviderEnabled(id, enabled)
    }

    @discardableResult
    func setSubscriptionProviderEnabledResult(
        _ id: SubscriptionProviderID,
        _ enabled: Bool,
        postErrorToModel: Bool = true
    ) -> Result<Void, OptimisticSaveError> {
        subscriptions.setSubscriptionProviderEnabledResult(
            id,
            enabled,
            postErrorToModel: postErrorToModel
        )
    }

    func setSubscriptionProviderOrder(_ order: [SubscriptionProviderID]) {
        subscriptions.setSubscriptionProviderOrder(order)
    }

    // MARK: - 多账号管理 (Phase 2)

    func accountSummaries(for id: SubscriptionProviderID) -> [ProviderAccountSummary] {
        subscriptions.accountSummaries(for: id)
    }

    func removeAccount(
        accountID: String,
        from id: SubscriptionProviderID,
        completion: ((Bool) -> Void)? = nil
    ) {
        subscriptions.removeAccount(accountID: accountID, from: id, completion: completion)
    }

    /// 重命名账号 (T18). label 为空表示恢复默认名.
    func renameAccount(
        accountID: String,
        from id: SubscriptionProviderID,
        label: String
    ) {
        subscriptions.renameAccount(
            accountID: accountID,
            from: id,
            label: label
        )
    }

    func updateAccountAuthorizationState(
        accountID: String,
        from id: SubscriptionProviderID,
        state: ProviderAccountAuthorizationState
    ) {
        subscriptions.updateAccountAuthorizationState(
            accountID: accountID, from: id, state: state
        )
    }

    func codexCLIAuthFileExists() -> Bool {
        subscriptions.codexCLIAuthFileExists()
    }

    func codexCCAccountsFileExists() -> Bool {
        subscriptions.codexCCAccountsFileExists()
    }

    func ccSwitchDatabaseExists() -> Bool {
        subscriptions.ccSwitchDatabaseExists()
    }

    func refreshCodexAccountIndex() {
        subscriptions.publishCodexSummaryFromIndex()
    }

    func refreshOfficialLocalAvailability() {
        subscriptions.refreshOfficialLocalAvailability()
    }

    func refreshGoogleOneLocalState() {
        subscriptions.refreshGoogleOneLocalState()
    }

    func isGoogleOneActiveAccount(accountID: String) -> Bool {
        subscriptions.isGoogleOneActiveAccount(accountID: accountID)
    }

    func collectUnmanagedGoogleOneAccount(completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.collectUnmanagedGoogleOneAccount(completion: completion)
    }

    func ignoreUnmanagedGoogleOneAccount() {
        subscriptions.ignoreUnmanagedGoogleOneAccount()
    }

    func importGoogleOneFromCLI(expectedID: String? = nil, completion: @escaping (Bool) -> Void = { _ in }) {
        subscriptions.importGoogleOneFromCLI(expectedID: expectedID, completion: completion)
    }

    var googleOneLoginStage: DeviceLoginPresentation.Stage? {
        subscriptions.googleOneLoginStage
    }

    func loginGoogleOne(expectedID: String? = nil) {
        subscriptions.loginGoogleOne(expectedID: expectedID)
    }

    func cancelGoogleOneLogin() {
        subscriptions.cancelGoogleOneLogin()
    }

    func switchGoogleOneAccount(
        accountID: String,
        completion: @escaping (Result<String, Error>) -> Void = { _ in }
    ) {
        subscriptions.switchGoogleOneAccount(accountID: accountID, completion: completion)
    }

    /// 已配置且启用的订阅 provider 列表, 供统一授权摘要展示.
    var enabledConfiguredSubscriptionProviders: [SubscriptionProviderID] {
        subscriptions.enabledConfiguredSubscriptionProviders
    }

    private func publishMenuBarMetrics(
        from config: OnboardingConfiguration?
    ) {
        model.setMenuBarIconOnly(config?.menuBarIconOnly ?? false)
        model.setMenuBarMetrics(
            MenuBarMetricConfiguration(
                rawValues: config?.menuBarMetrics
            ).metrics
        )
    }

    // MARK: - 扫描

    /// 执行本机扫描, 计算三模块就绪度并发布到 AppModel, 最后协调 Scheduler.
    /// 未确认授权时连接状态只取配置中持久化的非敏感状态, 不发外部请求;
    /// 授权版本有效时才对已选模块自动复核连接状态 (设计 6.5).
    func scanAndReconcile() {
        Task { @MainActor in
            await performScan()
        }
    }

    /// 用户主动触发的重新检查.
    func rescan() {
        scanAndReconcile()
    }

    /// 用户从模块页或看板主动刷新. Scheduler 负责同模块合并与容量排队.
    func refresh(_ module: CollectorModule) {
        if model.dashboardPanelVisible {
            pendingManualDashboardRefresh = .full
        }
        scheduler.refresh(module)
    }

    /// C212: Agent 卡内刷新只跑本机会话采集, 不刷新订阅用量.
    func refreshAgentUsageLocalOnly() {
        if model.dashboardPanelVisible {
            pendingManualDashboardRefresh = .localUsage
        }
        scheduler.refreshLocalUsage(.agentUsage)
    }

    /// C287: 看板模块状态落定时消费手动刷新标记并发布轻量 Toast (仅看板可见且手动触发).
    func handleDashboardModuleStatusChange(state: ModuleRunState, detail: String?) {
        guard state != .refreshing,
              let kind = pendingManualDashboardRefresh else {
            return
        }
        pendingManualDashboardRefresh = nil
        guard model.dashboardPanelVisible else { return }
        switch state {
        case .fresh:
            let message = kind == .localUsage ? "Agent 用量已更新" : "全部数据已刷新"
            model.postDashboardToast(message, tone: .ok)
        case .partial:
            model.postDashboardToast("已刷新（部分来源暂不可用）", tone: .warn)
        case .authRequired:
            model.postDashboardToast("部分服务需要重新授权", tone: .warn)
        case .stale, .failed:
            model.postDashboardToast(detail ?? "刷新失败，已保留历史快照", tone: .danger)
        case .ready, .notConfigured, .refreshing:
            break
        }
    }

    /// C287: 订阅 Provider 定向刷新落定时消费手动刷新标记并发布轻量 Toast.
    func handleSubscriptionRefreshStateChange(
        provider: SubscriptionProviderID,
        state: SubscriptionRefreshState
    ) {
        guard state != .started,
              pendingManualSubscriptionRefreshes.remove(provider) != nil,
              model.dashboardPanelVisible else {
            return
        }
        switch state {
        case .finished:
            model.postDashboardToast("\(provider.displayName) 额度已更新", tone: .ok)
        case .failed:
            model.postDashboardToast("\(provider.displayName) 刷新失败", tone: .warn)
        case .started, .cancelled:
            break
        }
    }

    /// 请求日志页前台轻观测 (design/14 §4.2.11.5): 不推进主排程/不触发告警/
    /// 遵守既有门禁; 在途时附着等待当前周期.
    func observeLocalUsageForRequestLog() async -> LocalObservationOutcome {
        await scheduler.observeLocalUsage(.agentUsage)
    }

    /// 请求日志页注册调度器周期号回调; 离开页面时传 nil 清理.
    func setRequestLogCycleObserver(_ handler: ((UInt64, LocalObservationOutcome) -> Void)?) {
        scheduler.onLocalRefreshCycle = handler
    }

    /// 定向刷新单个订阅 Provider (Stage 3 核心链路入口:
    /// SubscriptionCard -> OnboardingCoordinator -> RefreshScheduler).
    /// Scheduler 按显式 scope 合并/排队; 全量刷新优先于定向集合.
    func refreshSubscription(_ provider: SubscriptionProviderID) {
        if model.dashboardPanelVisible {
            pendingManualSubscriptionRefreshes.insert(provider)
        }
        scheduler.refreshSubscription(provider)
    }
    /// 设置页数据管理: 清理可再生快照缓存 (不影响配置, 凭证与账本).
    func clearSnapshotCaches() throws {
        try scheduler.clearSnapshotCaches()
    }

    private func performScan() async {
        let config = configStore?.load()
        publishMenuBarMetrics(from: config)

        for module in CollectorModule.allCases {
            model.setBusy(true, for: module)
        }
        defer {
            for module in CollectorModule.allCases {
                model.setBusy(false, for: module)
            }
        }

        // 本机只读扫描, 不产生外部请求
        let activeScanner = scanner
        let probes = await activeScanner.scan()

        let sessionProbes = probes.filter { $0.kind == .sessionDirectory }
        let ccSwitchStatus = sqliteResult(
            from: probes, displayName: SQLiteSchemaProfile.ccSwitch.displayName
        )
        let evaluator = ReadinessEvaluator()

        model.setModuleResult(evaluator.evaluateAgentUsage(
            sessionSources: sessionProbes,
            ccSwitchStatus: ccSwitchStatus,
            collectorRuntime: collectorRuntime
        ))

        reconcileScheduler()
    }

    /// 扫描得到的 SQLite 状态与 evaluator 的入参类型互转 (rawValue 一致).
    private func sqliteResult(
        from probes: [DependencyProbe],
        displayName: String
    ) -> SQLiteSchemaProbeResult {
        let probe = probes.first {
            $0.kind == .sqliteDatabase && $0.detail == displayName
        }
        guard let status = probe?.status else { return .missing }
        return SQLiteSchemaProbeResult(rawValue: status.rawValue) ?? .missing
    }

    /// 用户变更自动刷新间隔: 先持久化再通知 Scheduler 重启计时
    /// (先存后生效); 超出 1–1440 分钟的非法值回落默认 30 分钟, 保存失败不变更运行中间隔.
    func setRefreshIntervalMinutes(_ minutes: Int) {
        let normalized = OnboardingConfiguration
            .refreshIntervalRange.contains(minutes)
            ? minutes : OnboardingConfiguration.defaultRefreshIntervalMinutes
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存刷新间隔")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.refreshIntervalMinutes = normalized
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("刷新间隔保存失败")
            return
        }
        refreshIntervalMinutes = normalized
        scheduler.updateRefreshInterval(TimeInterval(normalized * 60))
        model.setSettingsError(nil)
    }

    /// 用户变更全局界面动效偏好 (C145): 先持久化再发布, 保存失败不改变运行中行为.
    func setMotionPreference(_ preference: MotionPreference) {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存界面动效设置")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.motionPreference = preference
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("界面动效设置保存失败")
            return
        }
        motionPreference = preference
        model.setSettingsError(nil)
    }

    /// 首次启动或设置页手动触发的 Keychain 访问配置.
    /// 只有 ACL 更新成功且配置文件写入成功后才发布已配置状态.
    func configureKeychainAccess() {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存凭据存储授权状态")
            return
        }
        do {
            _ = try subscriptions.configureKeychainAccess()
            var config = configStore.load() ?? OnboardingConfiguration()
            config.keychainAccessConfigured = true
            try configStore.save(config)
            keychainAccessController.update(
                policy: KeychainAccessPolicy(configuration: config.keychainAccess)
            )
            keychainAccessConfigured = true
            keychainAccessState = keychainAccessController.policy.state
            externalKeychainSources = config.keychainAccess.externalSources
            subscriptions.setKeychainAccessConfigured(true)
            model.setSettingsError(nil)
            reconcileScheduler()
        } catch {
            model.setSettingsError("凭据存储配置失败, 未保存授权状态")
        }
    }

    /// 在启动自动刷新前准备已启用 Provider 的 Keychain 状态.
    func prepareKeychainBackedStartup() async -> KeychainPreparationResult {
        let result = subscriptions.prepareKeychainBackedStartup()
        keychainAccessState = keychainAccessController.policy.state
        return result
    }

    /// 持久化外部 CLI 来源白名单. 只改变来源配置, 不立即读取外部凭证.
    func setExternalKeychainSource(
        _ source: KeychainExternalSource,
        enabled: Bool
    ) {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存外部钥匙串设置")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        var sources = config.keychainAccess.externalSources
        if enabled {
            sources.insert(source)
        } else {
            sources.remove(source)
        }
        config.keychainAccess.externalSources = sources
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("外部钥匙串设置保存失败")
            return
        }

        let state = keychainAccessController.policy.state
        keychainAccessController.update(
            policy: KeychainAccessPolicy(
                configuration: config.keychainAccess,
                state: state
            )
        )
        externalKeychainSources = sources
        keychainAccessState = keychainAccessController.policy.state
        model.setSettingsError(nil)
    }

    /// 读取非敏感配置中的 enabled Provider 集合, 不触碰 Keychain.
    func enabledSubscriptionProviders() -> Set<SubscriptionProviderID> {
        let config = configStore?.load()
        return Set(
            config?.subscriptionProviders.compactMap { rawID, entry in
                guard entry.enabled else { return nil }
                return SubscriptionProviderID(rawValue: rawID)
            } ?? []
        )
    }

    /// 用户变更外观偏好: 先持久化再发布 (先存后生效);
    /// 保存失败不变更运行中外观.
    func setAppearanceMode(_ mode: AppearancePreference) {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存外观偏好")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.appearanceMode = mode
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("外观偏好保存失败")
            return
        }
        appearanceMode = mode
        model.setSettingsError(nil)
    }

    /// 用户变更看板界面风格: 先持久化再发布 (先存后生效);
    /// 保存失败不变更运行中主题.
    func setInterfaceStyle(_ style: InterfaceStylePreference) {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存界面风格")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.interfaceStyle = style
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("界面风格保存失败")
            return
        }
        interfaceStyle = style
        model.setSettingsError(nil)
    }

    /// 注入全局快捷键监视器, 并注册已持久化的快捷键 (启动时装配).
    func setHotkeyMonitor(_ monitor: GlobalHotkeyMonitor) {
        hotkeyMonitor = monitor
        monitor.register(dashboardHotkey)
    }

    /// 用户变更全局快捷键: 先持久化再注册 (先存后生效);
    /// 保存失败不变更运行中快捷键.
    func setDashboardHotkey(_ hotkey: GlobalHotkey?) {
        if let hotkey {
            switch hotkey.validation {
            case .valid: break
            case .requiresModifier:
                model.setSettingsError("快捷键需至少一个修饰键, 请重试")
                return
            case .unsupportedKey:
                model.setSettingsError("该键不支持, 请换一个")
                return
            case .systemReserved:
                model.setSettingsError("该组合被系统保留, 请换一个")
                return
            }
        }
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存全局快捷键")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.dashboardHotkey = hotkey
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("全局快捷键保存失败")
            return
        }
        dashboardHotkey = hotkey
        hotkeyMonitor?.register(hotkey)
        model.setSettingsError(nil)
    }

    // MARK: - 授权

    /// 用户确认统一授权后调用.
    /// 保存失败时发布错误并直接返回 (fail-closed), 不启用任何模块.
    func confirmConsent(selectedModules: Set<CollectorModule>) {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存授权")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.consentVersion = Self.currentConsentVersion
        config.selectedModules = Set(selectedModules.map(\.rawValue))
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("授权保存失败, 未启用任何模块")
            return
        }

        self.selectedModules = selectedModules
        consentConfirmed = true
        gate = CollectorActivationGate(
            consentVersion: Self.currentConsentVersion,
            confirmedConsentVersion: Self.currentConsentVersion
        )
        reconcileScheduler()
    }

    /// 欢迎向导 Step 1 一键合并激活 (T22, 10-首次启动欢迎与引导向导 §4.2 R3):
    /// 原子化完成本地会话采集授权 (consentVersion = 1, selectedModules 包含 .agentUsage)
    /// 与本机 0600 凭据存储配置 (keychainAccessConfigured = true), 并立即触发首轮采集.
    @discardableResult
    func completeWelcomeStep1() -> Bool {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存欢迎向导激活状态")
            return false
        }
        do {
            _ = try subscriptions.configureKeychainAccess()
            var config = configStore.load() ?? OnboardingConfiguration()
            var modules = Set(
                config.selectedModules.compactMap { CollectorModule(rawValue: $0) }
            )
            modules.insert(.agentUsage)
            config.consentVersion = Self.currentConsentVersion
            config.selectedModules = Set(modules.map(\.rawValue))
            config.keychainAccessConfigured = true
            try configStore.save(config)

            keychainAccessController.update(
                policy: KeychainAccessPolicy(configuration: config.keychainAccess)
            )
            selectedModules = modules
            consentConfirmed = true
            keychainAccessConfigured = true
            keychainAccessState = keychainAccessController.policy.state
            externalKeychainSources = config.keychainAccess.externalSources
            subscriptions.setKeychainAccessConfigured(true)
            gate = CollectorActivationGate(
                consentVersion: Self.currentConsentVersion,
                confirmedConsentVersion: Self.currentConsentVersion
            )
            model.setSettingsError(nil)
            reconcileScheduler()
            scheduler.refresh(.agentUsage)
            return true
        } catch {
            model.setSettingsError("欢迎向导本地统计激活失败")
            return false
        }
    }

    /// 欢迎向导 Step 3 完成收口 (T22, 10-首次启动欢迎与引导向导 §4.2 R6):
    /// 若尚未完成 Step 1 激活则自动补齐, 随后写入 welcomeCompletedVersion = 1.
    @discardableResult
    func completeWelcomeWizard() -> Bool {
        if !consentConfirmed || !keychainAccessConfigured {
            guard completeWelcomeStep1() else { return false }
        }
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存向导完成状态")
            return false
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.welcomeCompletedVersion = OnboardingConfiguration.currentWelcomeVersion
        do {
            try configStore.save(config)
            welcomeCompletedVersion = OnboardingConfiguration.currentWelcomeVersion
            model.setSettingsError(nil)
            return true
        } catch {
            model.setSettingsError("向导完成状态保存失败")
            return false
        }
    }

    /// 撤销全部授权: 清除已确认版本, 所有模块停止调度.
    /// 保留模块选择, 用户可稍后重新确认授权.
    func revokeAllConsent() {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法撤销授权")
            return
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.consentVersion = nil
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("撤销授权保存失败")
            return
        }
        consentConfirmed = false
        gate = CollectorActivationGate(
            consentVersion: Self.currentConsentVersion,
            confirmedConsentVersion: nil
        )
        reconcileScheduler()
    }

    // MARK: - 用户操作

    /// 保存有序菜单栏指标. 先持久化再发布, 避免 UI 与磁盘配置分叉.
    func setMenuBarMetrics(_ metrics: [MenuBarMetric]) {
        guard let configStore else {
            model.setSettingsError("配置存储不可用, 无法保存菜单栏设置")
            return
        }
        let normalized = MenuBarMetricConfiguration(metrics: metrics).metrics
        var config = configStore.load() ?? OnboardingConfiguration()
        config.menuBarMetrics = normalized.map(\.rawValue)
        do {
            try configStore.save(config)
        } catch {
            model.setSettingsError("菜单栏设置保存失败")
            return
        }
        model.setMenuBarMetrics(normalized)
        model.setSettingsError(nil)
    }

    var menuBarIconOnly: Bool {
        model.menuBarIconOnly
    }

    func setMenuBarIconOnly(_ iconOnly: Bool) {
        _ = setMenuBarIconOnlyResult(iconOnly)
    }

    /// C287: 返回保存结果供「仅显示图标」开关乐观更新回滚与原地重试使用.
    @discardableResult
    func setMenuBarIconOnlyResult(
        _ iconOnly: Bool,
        postErrorToModel: Bool = true
    ) -> Result<Void, OptimisticSaveError> {
        guard let configStore else {
            let reason = "配置存储不可用，无法保存菜单栏设置"
            if postErrorToModel { model.setSettingsError(reason) }
            return .failure(OptimisticSaveError(reason))
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.menuBarIconOnly = iconOnly
        do {
            try configStore.save(config)
        } catch {
            let reason = "菜单栏设置保存失败"
            if postErrorToModel { model.setSettingsError(reason) }
            return .failure(OptimisticSaveError(reason))
        }
        model.setMenuBarIconOnly(iconOnly)
        if postErrorToModel { model.setSettingsError(nil) }
        return .success(())
    }

    // MARK: - 计费与 Coding Plan 偏好 (T58, design/18 R5/R6)

    /// 当前「订阅服务」中已启用的 Provider rawValue 集合（供月度账单只读自动加载，严禁反向改写开关）。
    var enabledSubscriptionProviderIDs: Set<String> {
        let map = configStore?.load()?.subscriptionProviders ?? [:]
        return Set(map.compactMap { key, value in value.enabled ? key : nil })
    }

    /// 持久化用户计费偏好（0600 原子写盘，不写入已退役的 pricingOverrides）。
    @discardableResult
    func saveBillingPreferences(_ updated: BillingUserPreferences) -> Bool {
        guard let configStore else {
            billingPreferences = updated
            return true
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        config.billingPreferences = updated
        do {
            try configStore.save(config)
            billingPreferences = updated
            model.setSettingsError(nil)
            return true
        } catch {
            model.setSettingsError("计费偏好配置保存失败")
            return false
        }
    }

    // MARK: - Scheduler 协调

    /// 根据当前 Gate 结果统一 enable 或 disable 模块.
    /// 未确认授权时所有模块保持禁用.
    func reconcileScheduler() {
        let config = configStore?.load()
        let selected = Set(
            (config?.selectedModules ?? []).compactMap {
                CollectorModule(rawValue: $0)
            }
        )
        let keychainAccessConfigured = keychainAccessController.allows(
            source: .bruceStore,
            intent: .automatic
        )

        for module in CollectorModule.allCases {
            let readiness = model.readinessValue(for: module)
            let allowed = gate.canActivate(
                module: module,
                readiness: readiness,
                isModuleSelected: selected.contains(module),
                appIsAcceptingNewTasks: runtime.acceptsNewTasks,
                keychainAccessConfigured: keychainAccessConfigured
            )
            if allowed {
                scheduler.enableModule(module)
            } else {
                scheduler.disableModule(module)
            }
        }
    }

    // MARK: - 开机自启动 (12-开机自启动.md, T25)

    /// 刷新开机自启动在系统登录项中的最新状态.
    func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = launchAtLoginService.status
    }

    /// 设置开机自启动开关并持久化偏好 (T25).
    func setLaunchAtLogin(enabled: Bool) {
        _ = setLaunchAtLoginResult(enabled: enabled)
    }

    /// C287: 返回注册/保存结果供「开机自启动」开关乐观更新回滚与原地重试使用.
    @discardableResult
    func setLaunchAtLoginResult(
        enabled: Bool,
        postErrorToModel: Bool = true
    ) -> Result<Void, OptimisticSaveError> {
        guard let configStore else {
            let reason = "配置存储不可用，无法保存开机自启动设置"
            if postErrorToModel { model.setSettingsError(reason) }
            return .failure(OptimisticSaveError(reason))
        }
        var config = configStore.load() ?? OnboardingConfiguration()
        if enabled {
            do {
                try launchAtLoginService.register()
                launchAtLoginStatus = launchAtLoginService.status
                config.launchAtLogin = true
                try configStore.save(config)
                if postErrorToModel { model.setSettingsError(nil) }
                return .success(())
            } catch {
                launchAtLoginStatus = launchAtLoginService.status
                let reason = launchAtLoginStatus.needsApproval
                    ? "开机自启动需要在系统设置中允许"
                    : "开机自启动注册失败：\(error.localizedDescription)"
                if postErrorToModel { model.setSettingsError(reason) }
                return .failure(OptimisticSaveError(reason))
            }
        } else {
            do {
                try launchAtLoginService.unregister()
                launchAtLoginStatus = launchAtLoginService.status
                config.launchAtLogin = false
                try configStore.save(config)
                if postErrorToModel { model.setSettingsError(nil) }
                return .success(())
            } catch {
                launchAtLoginStatus = launchAtLoginService.status
                let reason = "开机自启动注销失败：\(error.localizedDescription)"
                if postErrorToModel { model.setSettingsError(reason) }
                return .failure(OptimisticSaveError(reason))
            }
        }
    }

    /// 打开 macOS「系统设置 → 通用 → 登录项与扩展」.
    func openSystemLoginItemsSettings() {
        launchAtLoginService.openSystemSettings()
    }
}
