import SwiftUI
import BruceOnboardingCore

package enum DashboardModule: String, CaseIterable, Codable, Identifiable, Sendable {
    case agentUsage
    case settings

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .agentUsage:
            return "模型用量"
        case .settings:
            return "设置"
        }
    }

    package var systemImage: String {
        switch self {
        case .agentUsage:
            return "gauge.with.dots.needle.67percent"
        case .settings:
            return "gearshape"
        }
    }

    package init(_ module: CollectorModule) {
        switch module {
        case .agentUsage:
            self = .agentUsage
        }
    }
}

package enum ModuleRunState: String, Codable, Sendable {
    case notConfigured
    case ready
    case refreshing
    case fresh
    case partial
    case stale
    case authRequired
    case failed

    package var title: String {
        switch self {
        case .notConfigured:
            return "未配置"
        case .ready:
            return "可刷新"
        case .refreshing:
            return "刷新中"
        case .fresh:
            return "最新"
        case .partial:
            return "部分可用"
        case .stale:
            return "数据已过期"
        case .authRequired:
            return "需要授权"
        case .failed:
            return "刷新失败"
        }
    }

    package var symbolName: String {
        switch self {
        case .fresh, .ready:
            return "checkmark.circle"
        case .refreshing:
            return "arrow.clockwise"
        case .partial, .stale, .authRequired:
            return "exclamationmark.triangle"
        case .failed:
            return "xmark.circle"
        case .notConfigured:
            return "circle.dashed"
        }
    }
}

package struct ModuleStatus: Equatable, Sendable {
    package let state: ModuleRunState
    package let detail: String?

    package static let notConfigured = ModuleStatus(
        state: .notConfigured,
        detail: nil
    )

    package init(state: ModuleRunState, detail: String?) {
        self.state = state
        self.detail = detail
    }
}

/// Codex 旧凭证迁移结果的脱敏展示状态 (任务 7).
/// 不携带账号 ID, 邮箱, token 或 Keychain service/account 名称;
/// 文案只说明「旧 Codex 账号数据无法安全迁移/清理」.
package enum CodexMigrationDisplayStatus: Equatable, Sendable {
    /// 尚未执行迁移 (App 启动前).
    case notStarted
    /// 无旧数据或迁移成功: 正常, Codex gate 开放.
    case completed
    /// v2 数据已写入并校验, 旧键清理待重试: 非阻断, 下次启动重试清理.
    case cleanupPending
    /// 损坏 / 结构不支持 / 读写校验失败: 阻断, Codex 外部额度关闭.
    case blocked

    package var isBlocking: Bool {
        self == .blocked
    }

    /// 迁移结果 -> 脱敏展示状态 (任务 7).
    /// migrated / noLegacyData 正常; cleanupPending 非阻断 (v2 可用);
    /// corruptedJSON / incompatibleSchema / failed 阻断 Codex 外部额度.
    package static func from(_ result: CodexMigrationResult) -> CodexMigrationDisplayStatus {
        switch result {
        case .noLegacyData, .migrated:
            return .completed
        case .cleanupPending:
            return .cleanupPending
        case .corruptedJSON, .incompatibleSchema, .failed:
            return .blocked
        }
    }

    package var userMessage: String? {
        switch self {
        case .notStarted, .completed:
            return nil
        case .cleanupPending:
            return "旧 Codex 账号数据清理未完成, 下次启动将自动重试"
        case .blocked:
            return "旧 Codex 账号数据无法安全迁移, 已暂停 Codex 外部额度查询"
        }
    }
}

@MainActor
package final class AppModel: ObservableObject {
    @Published package var selectedModule: DashboardModule = .agentUsage
    /// Rust collector executable resolved at launch; request-log queries spawn it
    /// outside the refresh scheduler (design/14).
    package var collectorExecutableURL: URL?
    @Published package private(set) var moduleStatuses: [DashboardModule: ModuleStatus]
    @Published package private(set) var moduleArtifacts: [DashboardModule: JSONValue] = [:]
    /// 最近一次就绪评估结果, 来源是 OnboardingCoordinator 的扫描和验证.
    @Published package private(set) var moduleResults: [CollectorModule: ModuleReadinessResult] = [:]
    /// 正在扫描或验证的模块, 供设置页禁用对应按钮.
    @Published package private(set) var busyModules: Set<CollectorModule> = []
    /// 设置页操作失败的用户可读错误, 不含凭证. 仅用于无 provider 归属的场景
    /// (配置存储不可用, 导入通用错误等); 有 provider 归属的错误走
    /// `subscriptionErrorMessages`, 就地渲染在设置页对应 provider 行下方.
    @Published package private(set) var settingsErrorMessage: String?
    /// 设置中心四态悬浮 Toast 通知 (C287): 支持 ok / info / warn / danger,
    /// `setSettingsError(_:)` 自动联动派发 warn 提示, 保持既有错误契约 100% 兼容.
    @Published package private(set) var settingsToast: FeedbackToastNotification?
    /// 菜单栏看板手动刷新完成后的轻量 Toast 通知 (C287): 仅用户主动触发刷新后发布, 后台自动刷新保持静默.
    @Published package private(set) var dashboardToast: FeedbackToastNotification?
    /// 按订阅 provider 归集的错误, 就地渲染在设置页对应行下方.
    /// 新动作开始 (busy 置真) 即自动消解, 避免旧错误滞留误导.
    @Published package private(set) var subscriptionErrorMessages:
        [SubscriptionProviderID: String] = [:]
    /// 订阅 provider 非敏感配置 (来自 OnboardingConfiguration), 供设置页渲染状态.
    @Published package private(set) var subscriptionProviders: [SubscriptionProviderID: SubscriptionProviderConfiguration] = [:]
    /// 各订阅 provider 的 Keychain 凭证是否已配置.
    @Published package private(set) var subscriptionCredentialConfigured: [SubscriptionProviderID: Bool] = [:]
    /// 本机是否存在 Claude CLI 登录态 (Keychain 或 ~/.claude/.credentials.json);
    /// 由 coordinator 显式刷新, 同时作为 claude provider 的 configured 语义.
    @Published package private(set) var claudeLocalAvailable = false
    /// 本机是否存在 Grok CLI 登录态 (~/.grok/auth.json 含可用条目);
    /// 由 coordinator 显式刷新, 同时作为 grok provider 的 configured 语义.
    @Published package private(set) var grokLocalAvailable = false
    /// T66: 本机 CodeBuddy CLI 登录态 (有效 / 待续期 / 已失效 / 未登录).
    /// 只保存状态枚举, 不保存令牌内容; 由 refreshOfficialLocalAvailability 刷新.
    @Published package private(set) var codebuddyLocalStatus: SubscriptionCredentialStatus = .missing
    /// T66: 有效或待续期视为可用 (与 Claude refreshPending 口径一致).
    package var codebuddyLocalAvailable: Bool {
        codebuddyLocalStatus == .valid || codebuddyLocalStatus == .refreshPending
    }
    /// T63: 当前本机 Antigravity 官方 CLI 确认的登录邮箱.
    @Published package private(set) var googleOneActiveEmail: String?
    /// T63: 发现的本机已登录但未被 Bruce 收录的 Google One AI 账号 (供设置中心 S2 虚线卡).
    @Published package private(set) var googleOneUnmanagedLogin: GoogleOneIdentity?
    /// T63: 用户在本会话显式点击「忽略」的未收录邮箱集合 (小写).
    @Published package private(set) var googleOneIgnoredEmails: Set<String> = []
    /// T63: 本机 `agy` CLI 是否支持读取登录身份.
    @Published package private(set) var googleOneAgySupported = true
    /// T63/T64: 保留切号控件状态，登录由官方客户端管理.
    @Published package private(set) var googleOneSwitchingAccountID: String?
    /// 正在保存, 验证或导入的订阅 provider, 供设置页禁用对应按钮.
    @Published package private(set) var busySubscriptionProviders: Set<SubscriptionProviderID> = []
    /// 正在定向刷新额度的订阅 provider: 来源是 Scheduler 的 Provider 级状态回调
    /// (subscriptionRefreshState), 与 busySubscriptionProviders (凭证保存/导入)
    /// 严格分离, 互不误显 (设计契约).
    @Published package private(set) var refreshingSubscriptionProviders: Set<SubscriptionProviderID> = []
    /// 各 provider 多账号摘要 (数量与账号名列表), 供设置页渲染账号列表.
    @Published package private(set) var providerAccountSummaries: [SubscriptionProviderID: [ProviderAccountSummary]] = [:]
    /// nil 表示尚未成功读取索引。只有成功读到空索引时才展示「尚未配置」。
    @Published private var indexedCodexAccounts: [CodexAccountStatus]?
    @Published private var codexRuntime: [String: CodexTokenManagerState.AccountState] = [:]
    package var codexIndexUnavailable: Bool { indexedCodexAccounts == nil }

    /// 仅用运行状态补充同一账号。缓存可能为空、仅预热部分账号，或晚于移除操作返回。
    package var codexAccountStatuses: [CodexAccountStatus] {
        (indexedCodexAccounts ?? []).map { row in
            guard let live = codexRuntime[row.accountID] else { return row }
            return CodexAccountStatus(
                accountID: row.accountID, displayName: row.displayName,
                authorizationState: row.authorizationState == .connected
                    ? live.authorizationState : row.authorizationState,
                credentialOrigin: row.credentialOrigin,
                storageBlocked: live.storageBlocked, updatedAt: live.updatedAt
            )
        }
    }
    /// Codex 旧凭证迁移结果 (任务 7): 只保存脱敏可展示状态, 不暴露
    /// 存储错误对象或原始 Keychain 内容. 阻断性错误关闭 Codex 外部额度,
    /// 非阻断 (cleanupPending) 保留额度并提示下次启动重试清理.
    @Published package private(set) var codexMigrationStatus: CodexMigrationDisplayStatus = .notStarted
    /// 订阅 provider 展示顺序, 供设置页排列与面板映射排序使用.
    @Published package private(set) var subscriptionProviderOrder: [SubscriptionProviderID] = []
    @Published package private(set) var menuBarMetrics: [MenuBarMetric]
    /// 菜单栏是否仅显示图标 (隐藏文字指标).
    @Published package private(set) var menuBarIconOnly: Bool = false
    /// 解码缓存: 避免同一 artifact 在面板与菜单栏摘要多次构建间重复执行
    /// ArtifactValidator decode.
    /// C261: 以单调 `artifactRevision` 判等 —— 不再对整棵 `JSONValue` 做深度 `==`
    /// (设置页单次渲染可触发十余次)。
    private var cachedDecodedArtifact: AgentUsageArtifact?
    private var cachedArtifactRevision: UInt64?
    private var artifactRevision: UInt64 = 0
    /// T58: 暴露单调递增的 artifact 版本号，供 MonthlyBillingStore 监听真实采集刷新。
    package var currentArtifactRevision: UInt64 { artifactRevision }
    /// C261: `ArtifactStore.publish` 已校验解码的对象, 由 Pipeline/Scheduler 在写入前
    /// 直接交给 AppModel, 省去本轮再编码 + 再解码 (~70ms)。
    private var pendingDecodedAgentUsage: AgentUsageArtifact?
    /// C261: 工作台分析快照按 (artifactRevision, range) 缓存, 视图正文与模型列表共享。
    private var cachedAnalytics:
        (revision: UInt64, range: AnalyticsTimeRange, snapshot: WorkbenchAnalytics.Snapshot)?
    /// 面板映射缓存: 按版本号失效, 避免 SwiftUI body 多次求值时重复映射.
    private var cachedPanelViewModel: PanelViewModel?
    private var cachedMenuBarSummary: MenuBarSummary?
    private var panelCacheVersion = 0
    /// 面板与菜单栏摘要各自记录「上次构建时的版本号」, 不得共用同一计数器:
    /// 面板重建会同步其计数器, 若菜单栏摘要复用该计数器, 会把尚未重建的
    /// 陈旧摘要误判为新鲜 (artifact 就绪后仍显示 "--").
    private var lastPanelCacheVersion = -1
    private var lastMenuBarSummaryVersion = -1

    /// 仪表盘三张卡各自的收起状态 (持久化到 UserDefaults, 重启恢复).
    /// 纯 UI 状态, 不影响面板映射, 因此变更时不失效 panel 缓存.
    @Published package private(set) var collapsedCards: Set<DashboardCardID>
    /// 仪表盘卡片展示顺序 (持久化到 UserDefaults, 支持拖拽调序).
    @Published package private(set) var cardOrder: [DashboardCardID]
    /// 仪表盘布局模式 (持久化到 UserDefaults: stack 纵向级联 vs tabbed 顶栏 Tab 单卡).
    @Published package private(set) var layoutMode: DashboardLayoutMode
    /// 顶栏 Tab 模式当前选中的卡片 (持久化到 UserDefaults 记忆状态).
    @Published package private(set) var selectedCardID: DashboardCardID
    /// 设置窗口分类深链请求 (C157): 由菜单栏空态卡写入, SettingsView 消费后清空.
    @Published package var requestedSettingsCategory: SettingsCategory?
    /// C211: 面板宿主捕获的 ⌘1/2/3 请求; SwiftUI 视图消费后执行滚动/收放或切页签.
    @Published package private(set) var requestedCardShortcut: DashboardCardID?
    /// 收起状态与顺序持久化存储 (测试注入隔离 suite).
    private let collapsedDefaults: UserDefaults
    /// C295: 当日订阅额度正向消耗增量状态（仅含日期、providerID 与数值差分，零凭据；跨日自动归零）.
    private var todayQuotaDeltaState: SubscriptionCardPolicy.TodayQuotaDeltaState
    /// 缓存的今日订阅活跃消费信号（与 panelCacheVersion 同步更新）.
    package private(set) var subscriptionTodayActivity: SubscriptionCardPolicy.TodayActivity = .empty
    private static let collapsedCardsDefaultsKey = "dashboard.collapsedCards"
    private static let cardOrderDefaultsKey = "dashboard.cardOrder"
    private static let layoutModeDefaultsKey = "dashboard.layoutMode"
    private static let activeCardDefaultsKey = "dashboard.activeCardID"
    private static let subscriptionTodayDeltaDefaultsKey = "dashboard.subscriptionTodayQuotaDelta"

    package init(
        menuBarMetricRawValues: [String]? = nil,
        menuBarIconOnly: Bool = false,
        collapsedDefaults: UserDefaults = .standard
    ) {
        self.collapsedDefaults = collapsedDefaults
        if let rawData = collapsedDefaults.data(forKey: Self.subscriptionTodayDeltaDefaultsKey),
           let decoded = try? JSONDecoder().decode(
               SubscriptionCardPolicy.TodayQuotaDeltaState.self,
               from: rawData
           ) {
            self.todayQuotaDeltaState = decoded
        } else {
            self.todayQuotaDeltaState = SubscriptionCardPolicy.TodayQuotaDeltaState()
        }
        let stored = collapsedDefaults.stringArray(
            forKey: Self.collapsedCardsDefaultsKey
        ) ?? []
        collapsedCards = Set(stored.compactMap(DashboardCardID.init(rawValue:)))
        let storedOrder = collapsedDefaults.stringArray(
            forKey: Self.cardOrderDefaultsKey
        )
        cardOrder = Self.resolveCardOrder(storedOrder)
        let storedLayoutMode = collapsedDefaults.string(
            forKey: Self.layoutModeDefaultsKey
        ).flatMap(DashboardLayoutMode.init(rawValue:)) ?? .stack
        layoutMode = storedLayoutMode
        let storedActiveCard = collapsedDefaults.string(
            forKey: Self.activeCardDefaultsKey
        ).flatMap(DashboardCardID.init(rawValue:)) ?? .usage
        selectedCardID = storedActiveCard
        self.menuBarIconOnly = menuBarIconOnly
        menuBarMetrics = MenuBarMetricConfiguration(
            rawValues: menuBarMetricRawValues
        ).metrics
        moduleStatuses = Dictionary(
            uniqueKeysWithValues: DashboardModule.allCases.map {
                ($0, .notConfigured)
            }
        )
        moduleStatuses[.settings] = ModuleStatus(state: .ready, detail: nil)
    }

    package func status(for module: DashboardModule) -> ModuleStatus {
        moduleStatuses[module] ?? .notConfigured
    }

    package func setStatus(_ status: ModuleStatus, for module: DashboardModule) {
        moduleStatuses[module] = status
        invalidatePanelCache()
    }

    /// C211: 宿主窗口捕获 ⌘1/2/3 后写入, 视图消费即清空.
    package func requestCardShortcut(_ cardID: DashboardCardID) {
        requestedCardShortcut = cardID
    }

    package func consumeCardShortcut() {
        requestedCardShortcut = nil
    }

    package func setArtifact(_ artifact: JSONValue?, for module: DashboardModule) {
        moduleArtifacts[module] = artifact
        invalidatePanelCache()
        if module == .agentUsage {
            artifactRevision &+= 1
            // C261: publish 路径已校验解码时直接复用; 其余路径 (启动加载 / 测试注入) 惰性解码。
            cachedDecodedArtifact = pendingDecodedAgentUsage
            cachedArtifactRevision = pendingDecodedAgentUsage == nil ? nil : artifactRevision
            pendingDecodedAgentUsage = nil
        }
    }

    /// C261: `ArtifactStore.publish` 已通过 ArtifactValidator 的对象, 供随后的
    /// `setArtifact` 复用, 避免同一 artifact 在主线程二次编码 + 解码。
    /// 只接受 agent-usage 模块; 类型不符或未消费时会在下一次 `setArtifact` 丢弃。
    package func setValidatedArtifactHint(_ decoded: DecodedArtifact, for module: DashboardModule) {
        guard module == .agentUsage, case .agentUsage(let artifact) = decoded else { return }
        pendingDecodedAgentUsage = artifact
    }

    // MARK: - 账单导出

    /// 账单导出 CSV: 当前 artifact 的逐日 token 明细, 今日成本与 DeepSeek 月度摘要.
    /// 无有效 artifact 时返回 nil (设置页提示先刷新).
    package func billingReportCSV() -> String? {
        guard let artifact = decodedAgentUsageArtifact() else { return nil }
        var lines: [String] = [
            "# Bruce 账单导出",
            "# 数据时间,\(artifact.generatedAt)",
            "",
            "日期,Agent,输入 tokens,输出 tokens,合计 tokens",
        ]
        for agent in artifact.agents {
            for day in agent.daily {
                lines.append([
                    day.date,
                    Self.csvField(agent.name),
                    String(day.input),
                    String(day.output),
                    String(day.total),
                ].joined(separator: ","))
            }
        }
        lines.append("")
        lines.append("# 今日成本 (CNY 按汇率 \(PanelFormat.cnyPerUsd) 换算)")
        lines.append("Agent,成本 USD,成本 CNY")
        var hasCost = false
        for agent in artifact.agents {
            guard let usd = agent.todayCostUsd else { continue }
            hasCost = true
            lines.append([
                Self.csvField(agent.name),
                Self.moneyText(usd),
                Self.moneyText(usd * PanelFormat.cnyPerUsd),
            ].joined(separator: ","))
        }
        if let total = artifact.totalCostUsd {
            hasCost = true
            lines.append(
                "合计,\(Self.moneyText(total)),"
                    + Self.moneyText(total * PanelFormat.cnyPerUsd)
            )
        }
        if !hasCost {
            lines.append("无定价数据")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// CSV 字段转义: 含逗号, 引号或换行时加双引号包裹.
    private static func csvField(_ text: String) -> String {
        guard text.contains(",") || text.contains("\"") || text.contains("\n") else {
            return text
        }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func moneyText(_ value: Double) -> String {
        String(format: "%.4f", value)
    }

    /// 发布 Core 的就绪评估结果, 并把 readiness 映射为 Dashboard 状态.
    package func setModuleResult(_ result: ModuleReadinessResult) {
        moduleResults[result.module] = result
        let dashboardModule = DashboardModule(result.module)
        switch result.readiness {
        case .ready:
            setStatus(ModuleStatus(state: .ready, detail: nil), for: dashboardModule)
        case .partial:
            setStatus(
                ModuleStatus(state: .partial, detail: result.warnings.first),
                for: dashboardModule
            )
        case .missingDependency:
            setStatus(
                ModuleStatus(state: .notConfigured, detail: result.blockingReason),
                for: dashboardModule
            )
        case .pendingAuthorization:
            setStatus(
                ModuleStatus(state: .notConfigured, detail: result.blockingReason),
                for: dashboardModule
            )
        case .authorizationExpired:
            setStatus(
                ModuleStatus(
                    state: .authRequired,
                    detail: result.blockingReason ?? "请前往设置重新验证"
                ),
                for: dashboardModule
            )
        case .unsupported:
            setStatus(
                ModuleStatus(
                    state: .notConfigured,
                    detail: result.blockingReason ?? "当前环境不支持"
                ),
                for: dashboardModule
            )
        }
    }

    package func setBusy(_ busy: Bool, for module: CollectorModule) {
        if busy {
            busyModules.insert(module)
        } else {
            busyModules.remove(module)
        }
    }

    package func setSettingsError(_ message: String?) {
        settingsErrorMessage = message
        if let message {
            settingsToast = FeedbackToastNotification(message: message, tone: .warn)
        } else if settingsToast?.tone == .warn || settingsToast?.tone == .danger {
            settingsToast = nil
        }
    }

    /// 在设置中心弹出轻量悬浮 Toast (C287); 传 `.warn`/`.danger` 时同步更新 `settingsErrorMessage` 以便兼容观测.
    package func postSettingsToast(
        _ message: String,
        tone: FeedbackToastTone = .ok
    ) {
        settingsToast = FeedbackToastNotification(message: message, tone: tone)
        if tone == .ok || tone == .info {
            settingsErrorMessage = nil
        }
    }

    package func clearSettingsToast() {
        settingsToast = nil
        settingsErrorMessage = nil
    }

    /// 在菜单栏看板弹出手动刷新结果轻提示 (C287).
    package func postDashboardToast(
        _ message: String,
        tone: FeedbackToastTone = .ok
    ) {
        dashboardToast = FeedbackToastNotification(message: message, tone: tone)
    }

    package func clearDashboardToast() {
        dashboardToast = nil
    }

    /// 记录某个订阅 provider 的错误; 传 nil 表示消解.
    package func setSettingsError(
        _ message: String?, for provider: SubscriptionProviderID
    ) {
        subscriptionErrorMessages[provider] = message
    }

    /// 仪表盘面板窗口当前是否可见. 面板 orderOut 不销毁 SwiftUI 视图树,
    /// 纯装饰动画必须按此门控, 否则隐藏期间仍逐帧 layout + CA 提交.
    @Published package private(set) var dashboardPanelVisible = false

    package func setDashboardPanelVisible(_ visible: Bool) {
        guard dashboardPanelVisible != visible else { return }
        dashboardPanelVisible = visible
    }

    // MARK: - 卡片收起状态

    package func isCardCollapsed(_ card: DashboardCardID) -> Bool {
        collapsedCards.contains(card)
    }

    /// 切换卡片收起态并立即写回 UserDefaults; 未知 rawValue 在读取时已丢弃.
    package func toggleCardCollapsed(_ card: DashboardCardID) {
        if collapsedCards.contains(card) {
            collapsedCards.remove(card)
        } else {
            collapsedCards.insert(card)
        }
        collapsedDefaults.set(
            collapsedCards.map(\.rawValue).sorted(),
            forKey: Self.collapsedCardsDefaultsKey
        )
    }

    /// 解析存储的卡片顺序, 兜底默认全量并自动去重与补齐.
    package static func resolveCardOrder(_ stored: [String]?) -> [DashboardCardID] {
        let defaults: [DashboardCardID] = [.usage, .subscription, .hourly]
        guard let stored, !stored.isEmpty else { return defaults }
        var result: [DashboardCardID] = []
        for raw in stored {
            if let card = DashboardCardID(rawValue: raw), !result.contains(card) {
                result.append(card)
            }
        }
        for card in defaults where !result.contains(card) {
            result.append(card)
        }
        return result
    }

    /// 调整仪表盘卡片顺序并立即原子写回 UserDefaults.
    package func moveCard(from source: DashboardCardID, to destination: DashboardCardID) {
        guard let fromIndex = cardOrder.firstIndex(of: source),
              let toIndex = cardOrder.firstIndex(of: destination),
              fromIndex != toIndex else { return }
        cardOrder.remove(at: fromIndex)
        cardOrder.insert(source, at: toIndex)
        collapsedDefaults.set(
            cardOrder.map(\.rawValue),
            forKey: Self.cardOrderDefaultsKey
        )
    }

    /// 写入规范化后的仪表盘卡片完整顺序并立即原子持久化 (C295 长按浮出排序提交入口).
    package func setCardOrder(_ nextOrder: [DashboardCardID]) {
        let resolved = Self.resolveCardOrder(nextOrder.map(\.rawValue))
        guard resolved != cardOrder else { return }
        cardOrder = resolved
        collapsedDefaults.set(
            cardOrder.map(\.rawValue),
            forKey: Self.cardOrderDefaultsKey
        )
    }

    /// 切换仪表盘布局模式 (stack 纵向级联 vs tabbed 顶栏 Tab 单卡).
    package func setLayoutMode(_ mode: DashboardLayoutMode) {
        guard layoutMode != mode else { return }
        layoutMode = mode
        collapsedDefaults.set(mode.rawValue, forKey: Self.layoutModeDefaultsKey)
    }

    /// 顶栏 Tab 模式选择卡片并持久化记忆状态.
    package func selectCard(_ cardID: DashboardCardID) {
        guard selectedCardID != cardID else { return }
        selectedCardID = cardID
        collapsedDefaults.set(cardID.rawValue, forKey: Self.activeCardDefaultsKey)
    }

    package func setSubscriptionProviders(
        _ providers: [SubscriptionProviderID: SubscriptionProviderConfiguration]
    ) {
        subscriptionProviders = providers
        // C020: 验证状态变化影响仪表盘展示门禁, 必须失效面板缓存.
        invalidatePanelCache()
    }

    package func setSubscriptionCredentialConfigured(
        _ configured: Bool, for provider: SubscriptionProviderID
    ) {
        subscriptionCredentialConfigured[provider] = configured
    }

    package func setProviderAccountSummaries(
        _ summaries: [ProviderAccountSummary], for provider: SubscriptionProviderID
    ) {
        var updated = providerAccountSummaries
        updated[provider] = summaries
        providerAccountSummaries = updated
    }

    package func setClaudeLocalAvailable(_ available: Bool) {
        claudeLocalAvailable = available
    }

    package func setGrokLocalAvailable(_ available: Bool) {
        grokLocalAvailable = available
    }

    package func setCodebuddyLocalStatus(_ status: SubscriptionCredentialStatus) {
        codebuddyLocalStatus = status
    }

    package func setGoogleOneLocalState(
        activeEmail: String?,
        unmanagedLogin: GoogleOneIdentity?,
        agySupported: Bool
    ) {
        googleOneActiveEmail = activeEmail
        googleOneUnmanagedLogin = unmanagedLogin
        googleOneAgySupported = agySupported
    }

    package func setGoogleOneActiveEmail(_ email: String?) {
        googleOneActiveEmail = email
    }

    package func ignoreGoogleOneUnmanagedEmail(_ email: String) {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        googleOneIgnoredEmails.insert(normalized)
        if googleOneUnmanagedLogin?.email.lowercased() == normalized {
            googleOneUnmanagedLogin = nil
        }
    }

    package func setGoogleOneSwitchingAccountID(_ accountID: String?) {
        googleOneSwitchingAccountID = accountID
    }

    package func setBusySubscription(
        _ busy: Bool, for provider: SubscriptionProviderID
    ) {
        if busy {
            busySubscriptionProviders.insert(provider)
            // 新动作开始即消解上一次的就地错误, 避免旧提示滞留.
            subscriptionErrorMessages[provider] = nil
        } else {
            busySubscriptionProviders.remove(provider)
        }
    }

    /// 发布 Provider 级定向刷新状态: Scheduler 回调 (started) 进入集合,
    /// finished/failed/cancelled 移出. 不触碰 artifact, 模块状态与凭证 busy 集合.
    package func setSubscriptionRefreshing(
        _ refreshing: Bool, for provider: SubscriptionProviderID
    ) {
        if refreshing {
            refreshingSubscriptionProviders.insert(provider)
        } else {
            refreshingSubscriptionProviders.remove(provider)
        }
    }

    /// 订阅卡 Provider header 刷新按钮呈现状态 (UI 契约唯一计算入口):
    /// 目标刷新中 spinner+禁用; 全量刷新中全部禁用; 未配置/未启用或
    /// 当前 module 不可运行时禁用.
    package func subscriptionRefreshControl(
        for provider: SubscriptionProviderID,
        displayName: String
    ) -> SubscriptionRefreshControlPresentation {
        SubscriptionRefreshControlPolicy.make(
            displayName: displayName,
            isProviderRefreshing: refreshingSubscriptionProviders.contains(provider),
            isFullRefreshRunning: moduleStatuses[.agentUsage]?.state == .refreshing,
            isRunnable: canRunCollector(for: .agentUsage)
                && subscriptionProviders[provider]?.enabled == true
        )
    }

    package func setCodexAccountIndex(_ rows: [CodexAccountStatus]?) {
        guard rows != indexedCodexAccounts else { return }
        let previous = indexedCodexAccounts ?? []
        indexedCodexAccounts = rows
        // 移除、重新授权或更换来源后，不让旧的运行状态覆盖新索引。
        let unchanged = Set((rows ?? []).filter { previous.contains($0) }.map(\.accountID))
        codexRuntime = codexRuntime.filter { unchanged.contains($0.key) }
    }

    package func applyCodexRuntime(_ state: CodexTokenManagerState) {
        let members = Set((indexedCodexAccounts ?? []).map(\.accountID))
        var next: [String: CodexTokenManagerState.AccountState] = [:]
        for account in state.accounts where members.contains(account.accountID) {
            next[account.accountID] = account
        }
        if next != codexRuntime { codexRuntime = next }
    }

    /// 发布脱敏的 Codex 迁移结果 (任务 7). 只接收可展示状态,
    /// 不暴露存储错误对象或原始 Keychain 内容.
    package func setCodexMigrationStatus(_ status: CodexMigrationDisplayStatus) {
        codexMigrationStatus = status
    }

    package func setMenuBarMetrics(_ metrics: [MenuBarMetric]) {
        menuBarMetrics = MenuBarMetricConfiguration(metrics: metrics).metrics
    }

    package func setMenuBarIconOnly(_ iconOnly: Bool) {
        menuBarIconOnly = iconOnly
    }

    package func setSubscriptionProviderOrder(_ order: [SubscriptionProviderID]) {
        subscriptionProviderOrder = order
        invalidatePanelCache()
    }

    /// 判断模块是否满足前置依赖, 允许执行 Collector.
    package func canRunCollector(for module: CollectorModule) -> Bool {
        let readiness = moduleResults[module]?.readiness
        return readiness == .ready || readiness == .partial
    }

    // MARK: - 面板 view model

    /// 组装菜单栏面板的卡片 view model: artifact 经映射层条件渲染,
    /// 卡片为 nil 即不渲染. artifact 缺失或校验失败按缺失处理,
    /// 由映射层写入对应诊断.
    package func makePanelViewModel() -> PanelViewModel {
        if lastPanelCacheVersion == panelCacheVersion, let cached = cachedPanelViewModel {
            return cached
        }
        let artifact = gatedAgentUsageArtifact()
        let base = PanelViewModelMapper().make(
            agentUsage: artifact,
            moduleStatuses: moduleStatuses,
            providerOrder: subscriptionProviderOrder.map(\.rawValue)
        )
        if let subscription = base.subscription {
            if todayQuotaDeltaState.observe(sections: subscription.sections, now: Date()) {
                if let encoded = try? JSONEncoder().encode(todayQuotaDeltaState) {
                    collapsedDefaults.set(encoded, forKey: Self.subscriptionTodayDeltaDefaultsKey)
                }
            }
            let localTokens = artifact.map { SubscriptionCardPolicy.todayLocalTokens(from: $0) } ?? [:]
            subscriptionTodayActivity = SubscriptionCardPolicy.TodayActivity(
                quotaDeltas: todayQuotaDeltaState.quotaDeltas,
                lastConsumedAt: todayQuotaDeltaState.lastConsumedAt,
                localTokens: localTokens
            )
        } else {
            subscriptionTodayActivity = .empty
        }
        let eligibleProviderCount = subscriptionProviders.reduce(into: 0) { count, entry in
            let (id, configuration) = entry
            guard configuration.enabled,
                  SubscriptionPresentationPolicy.isVerifiedForDashboard(
                      configuration.verificationStatus
                  ),
                  !SubscriptionPresentationPolicy.isProviderTemporarilyDisabled(id.rawValue) else {
                return
            }
            count += 1
        }
        let vm = PanelViewModel(
            usage: base.usage,
            subscription: base.subscription,
            hourly: base.hourly,
            diagnostics: base.diagnostics,
            subscriptionEmpty: SubscriptionEmptyStatePolicy.resolve(
                hasArtifact: artifact != nil,
                hasSubscription: base.subscription != nil,
                eligibleProviderCount: eligibleProviderCount
            )
        )
        cachedPanelViewModel = vm
        lastPanelCacheVersion = panelCacheVersion
        return vm
    }

    /// 仪表盘展示门禁 (C020): 仅验证状态为 ok 的 Provider 的服务进入订阅段.
    /// 未验证/验证失败/需重新登录的 Provider 服务一律过滤, 避免未验证订阅
    /// 出现在仪表盘; agents (token 用量卡) 不受影响.
    private var verifiedProviderIDs: Set<String> {
        Set(subscriptionProviders.compactMap { id, configuration in
            SubscriptionPresentationPolicy.isVerifiedForDashboard(
                configuration.verificationStatus
            ) ? id.rawValue : nil
        })
    }

    /// 订阅套餐名 (取自最近一次采集的 artifact `service.plan`).
    /// C024: 套餐名不再出现在仪表盘, 统一在设置中心呈现;
    /// C288: 保留 Provider 级反查兼容既有调用, 新增账号级精确反查.
    package func subscriptionPlan(for provider: SubscriptionProviderID) -> String? {
        guard let artifact = decodedAgentUsageArtifact() else { return nil }
        return artifact.services.first { service in
            SubscriptionPresentationPolicy.providerID(for: service)
                == provider.rawValue
        }?.plan
    }

    /// 账号级套餐标签 (C288): 按 Provider 与账号显示名从最近一次采集快照精确匹配 `plan`.
    package func subscriptionPlan(
        for provider: SubscriptionProviderID,
        accountDisplayName: String,
        totalAccountCount: Int
    ) -> String? {
        guard let artifact = decodedAgentUsageArtifact() else { return nil }
        return SubscriptionSettingsPolicy.matchingService(
            for: provider,
            accountDisplayName: accountDisplayName,
            totalAccountCount: totalAccountCount,
            in: artifact.services
        )?.plan
    }

    /// 账号级纯文字额度摘要 (C288): 无进度条, 直接复用最近一次采集的窗口比例或余额.
    package func subscriptionQuotaDigest(
        for provider: SubscriptionProviderID,
        accountDisplayName: String,
        totalAccountCount: Int,
        now: Date = Date()
    ) -> AccountQuotaDigest? {
        guard let artifact = decodedAgentUsageArtifact(),
              let service = SubscriptionSettingsPolicy.matchingService(
                  for: provider,
                  accountDisplayName: accountDisplayName,
                  totalAccountCount: totalAccountCount,
                  in: artifact.services
              ) else {
            return nil
        }
        return SubscriptionSettingsPolicy.accountQuotaDigest(from: service, now: now)
    }

    /// Provider 运行时出口探测结果 (C288): 供设置页与通道测试结论联动展示 `!` 失败角标.
    package func subscriptionEgressInfo(
        for provider: SubscriptionProviderID
    ) -> EgressPresentationInfo? {
        guard let artifact = decodedAgentUsageArtifact() else { return nil }
        let matched = artifact.services.filter {
            SubscriptionPresentationPolicy.providerID(for: $0) == provider.rawValue
        }
        if let blocked = matched.first(where: { $0.egress?.status == .blocked })?.egress {
            return blocked
        }
        return matched.compactMap(\.egress).first
    }

    /// 按验证状态过滤 services 后的 artifact; 无 artifact 返回 nil.
    /// services 未发生变化时直接返回原对象 (保持引用与相等性).
    private func gatedAgentUsageArtifact() -> AgentUsageArtifact? {
        guard let artifact = decodedAgentUsageArtifact() else { return nil }
        let verified = verifiedProviderIDs
        let services = artifact.services.filter { service in
            verified.contains(SubscriptionPresentationPolicy.providerID(for: service))
        }
        if services.count == artifact.services.count {
            return artifact
        }
        return artifact.replacingServices(services)
    }

    /// 菜单栏标签摘要 (缓存, 复用已解码 artifact).
    /// 使用独立的 lastMenuBarSummaryVersion, 避免面板重建同步的共享计数器
    /// 让陈旧摘要误命中缓存.
    ///
    /// TD-009: 额度类摘要与面板共用同一验证门禁 —— 未验证/验证失败/需重新
    /// 登录的 Provider 不得通过菜单栏「最低/平均剩余额度」泄露出来。
    /// Token/费用类摘要不按订阅门禁过滤。
    package func makeMenuBarSummary() -> MenuBarSummary {
        if lastMenuBarSummaryVersion == panelCacheVersion,
           let cached = cachedMenuBarSummary {
            return cached
        }
        let summary = MenuBarSummaryBuilder().build(
            from: gatedAgentUsageArtifact(),
            moduleStatuses: moduleStatuses
        )
        cachedMenuBarSummary = summary
        lastMenuBarSummaryVersion = panelCacheVersion
        return summary
    }

    /// 校验并解码 agent-usage artifact; 任何失败都视为缺失.
    /// 结果按 `artifactRevision` 缓存, 避免同一 artifact 多次解码.
    package func decodedAgentUsageArtifact() -> AgentUsageArtifact? {
        if cachedArtifactRevision == artifactRevision, let cached = cachedDecodedArtifact {
            return cached
        }
        guard let raw = moduleArtifacts[.agentUsage] else { return nil }
        guard case .agentUsage(let decoded) = try? ArtifactValidator()
            .validate(raw, for: .agentUsage) else {
            return nil
        }
        cachedDecodedArtifact = decoded
        cachedArtifactRevision = artifactRevision
        return decoded
    }

    /// 使面板和菜单栏标签缓存失效. 在任何影响映射输出的 @Published 属性写入时调用.
    private func invalidatePanelCache() {
        panelCacheVersion += 1
    }

    /// 返回 Core 的 ModuleReadiness 枚举, 供 ActivationGate 使用.
    /// 优先使用最近的就绪评估结果, 没有评估时回退到运行状态推断.
    package func readinessValue(for module: CollectorModule) -> BruceOnboardingCore.ModuleReadiness {
        if let result = moduleResults[module] {
            return result.readiness
        }
        let dashboardModule = DashboardModule(module)
        let status = self.status(for: dashboardModule)
        switch status.state {
        case .ready, .fresh:
            return .ready
        case .refreshing:
            return .ready
        case .partial:
            return .partial
        case .notConfigured:
            return .missingDependency
        case .authRequired:
            return .authorizationExpired
        case .stale:
            // 有缓存但过期, 仍可能是 ready (依赖满足, 只是数据旧)
            return .ready
        case .failed:
            return .missingDependency
        }
    }

    // MARK: - Agent 用量工作台与 Token 深度分析

    /// 工作台一次性快照 (KPI / 模型归并 / 时序 / Agent 对比 / 今日 24h), 计算见 `WorkbenchAnalytics` (C070).
    /// 费用全部来自采集端按单价表 (含用户覆盖) 计价的明细桶, 这里不再接收覆盖表二次估算.
    /// C261: 同一 artifactRevision + 时间范围只计算一次 (视图正文与模型列表共用结果)。
    package func analyticsSnapshot(range: AnalyticsTimeRange) -> WorkbenchAnalytics.Snapshot {
        if let cached = cachedAnalytics,
           cached.revision == artifactRevision,
           cached.range == range {
            return cached.snapshot
        }
        let snapshot: WorkbenchAnalytics.Snapshot
        if let artifact = decodedAgentUsageArtifact() {
            snapshot = WorkbenchAnalytics.make(artifact: artifact, range: range)
        } else {
            snapshot = WorkbenchAnalytics.empty(range: range)
        }
        cachedAnalytics = (artifactRevision, range, snapshot)
        return snapshot
    }

    /// 设置页「模型用量排行」独立周期切片 (T55 · L1).
    package func analyticsModelRanking(
        period: WorkbenchModelRankingPeriod
    ) -> [CanonicalModelSummary] {
        WorkbenchAnalytics.modelRanking(
            artifact: decodedAgentUsageArtifact(),
            period: period
        )
    }
}
