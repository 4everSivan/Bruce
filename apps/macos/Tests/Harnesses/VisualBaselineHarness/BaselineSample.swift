import BruceTestSupport
import AppKit
import Foundation
@testable import BruceApp
@testable import BruceAppCore
@testable import BruceOnboardingCore

/// 渲染基线使用的固定样例: 全部数据写死在仓库内, 存储、凭据、网络与子进程均为替身,
/// 不读写用户的配置、钥匙串与应用数据。
@MainActor
struct BaselineSample {
    let model: AppModel
    let coordinator: OnboardingCoordinator
    let diagnostics: DiagnosticService
    let updates: SoftwareUpdateService
    let pricingSync: PricingCatalogSyncService
    let billing: MonthlyBillingStore
    let credentials: InMemoryCredentialStore
    private let answered: URL

    /// 与 `workbench` 样例的生成时间对齐: 2026-08-03 10:05 (Asia/Shanghai)。
    static let now = "2026-08-03T10:05:00+08:00"

    init(
        directory: URL,
        artifacts: URL,
        style: InterfaceStylePreference,
        appearance: AppearancePreference
    ) throws {
        // 先固定目录再触发任何读取: 首次访问默认会读取 (并可能清理) 用户已同步的价格文件。
        Self.installFixedCatalogs()

        let defaults = InMemoryDefaults()
        let configStore = try OnboardingConfigurationStore(
            configDirectory: directory.appendingPathComponent("config")
        )
        let configuration = try Self.configuration(style: style, appearance: appearance)
        try configStore.save(configuration)
        let access = KeychainAccessController(
            policy: KeychainAccessPolicy(configuration: configuration.keychainAccess)
        )
        let credentials = InMemoryCredentialStore()
        self.credentials = credentials
        let runner = UnavailableCollectorAdapter()
        let artifactStore = try ArtifactStore(rootURL: directory.appendingPathComponent("artifacts"))
        let scheduler = RefreshScheduler(
            executor: runner,
            store: artifactStore,
            registerWakeNotifications: false
        )
        let model = AppModel(collapsedDefaults: defaults)
        let collector = directory.appendingPathComponent("collector")
        answered = directory.appendingPathComponent("answered")
        try """
        #!/bin/sh
        cat >/dev/null
        cat <<'JSON'
        \(Self.requestLogResponse())
        JSON
        : > '\(answered.path)'
        """.write(to: collector, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: collector.path
        )
        model.collectorExecutableURL = collector
        // 订阅页出现时会探测 Google One 的本机登录态 (含系统钥匙串); 标记为忙碌即跳过该探测。
        model.setBusySubscription(true, for: .googleOne)
        coordinator = OnboardingCoordinator(
            scheduler: scheduler,
            model: model,
            runtime: AppRuntime(),
            configStore: configStore,
            credentialStore: credentials,
            keychainAccessController: access,
            homeURL: directory,
            localProbe: LocalCredentialProbe(
                homeURL: directory,
                accessController: access,
                externalCredentialReader: InMemoryExternalCredentialReader()
            ),
            collectorRuntime: .rustAvailable,
            launchAtLoginService: FixedLaunchAtLogin()
        )
        self.model = model

        for (provider, accounts) in Self.accounts {
            model.setSubscriptionCredentialConfigured(true, for: provider)
            model.setProviderAccountSummaries(accounts, for: provider)
        }
        model.setArtifact(try Self.artifact(at: artifacts), for: .agentUsage)
        model.setStatus(ModuleStatus(state: .ready, detail: nil), for: .agentUsage)
        model.setDashboardPanelVisible(true)

        diagnostics = DiagnosticService(model: model, scheduler: scheduler, store: artifactStore)
        updates = SoftwareUpdateService(
            localVersion: SemanticVersion("1.0.0"),
            installedApp: directory.appendingPathComponent("Bruce.app"),
            bundleIdentifier: nil,
            preferences: UpdatePreferences(defaults: defaults),
            transport: OfflineTransport(),
            installer: nil,
            model: model
        )
        pricingSync = PricingCatalogSyncService(
            fileURL: directory.appendingPathComponent("pricing-catalog.json"),
            codingPlansFileURL: directory.appendingPathComponent("coding-plans.json"),
            preferences: PricingCatalogPreferences(defaults: defaults),
            transport: OfflineTransport(),
            model: model
        )
        billing = MonthlyBillingStore(transport: FixedBilling())
    }

    /// 替身采集端是否已答完请求日志查询。
    var requestLogAnswered: Bool { FileManager.default.fileExists(atPath: answered.path) }

    // MARK: - 固定数据

    /// 固定价格与套餐目录: 日常更新价格不应使外观基线失效。
    private static func installFixedCatalogs() {
        let rates: [(String, String, String, Double, Double, Double)] = [
            ("claude-opus-5-5", "Claude Opus 5.5", "Anthropic", 4, 20, 0.2),
            ("claude-sonnet-5", "Claude Sonnet 5", "Anthropic", 2, 10, 0.1),
            ("gpt-5.6-sol", "GPT-5.6 Sol", "OpenAI", 4, 20, 0.4),
            ("k3", "Kimi K3", "Kimi", 3, 15, 0.3),
        ]
        BuiltinModelPricingCatalog.setActiveCatalog(ParsedPricingCatalogFile(
            schemaVersion: BuiltinModelPricingCatalog.builtinBaseline.schemaVersion,
            updatedAt: "2026-08-01",
            models: rates.map { name, title, vendor, input, output, cacheRead in
                BuiltinModelPricing(
                    modelName: name, displayName: title, vendor: vendor,
                    inputPricePerMillion: input, outputPricePerMillion: output,
                    cacheReadPricePerMillion: cacheRead
                )
            },
            modelAliases: [:],
            source: .synced,
            rawData: nil
        ))
        let plans = BuiltinCodingPlanCatalog.builtinBaseline
        BuiltinCodingPlanCatalog.setActiveCatalog(ParsedCodingPlanCatalogFile(
            schemaVersion: plans.schemaVersion,
            updatedAt: "2026-08-01",
            fxRates: plans.fxRates,
            vendors: Array(plans.vendors.prefix(6)),
            source: .synced,
            rawData: nil
        ))
    }

    private static let accounts: [(SubscriptionProviderID, [ProviderAccountSummary])] = [
        (.claude, [
            .init(accountID: "a1", displayName: "个人", authorizationState: .connected),
            .init(accountID: "a2", displayName: "团队", authorizationState: .needsReauthorization),
        ]),
        (.kimi, [.init(accountID: "k1", displayName: "默认", authorizationState: .connected)]),
        (.zhipu, [.init(accountID: "z1", displayName: "默认", authorizationState: .connected)]),
        (.deepseek, [.init(accountID: "d1", displayName: "默认", authorizationState: .connected)]),
        (.volcengine, [.init(accountID: "v1", displayName: "默认", authorizationState: .connected)]),
    ]

    private static func configuration(
        style: InterfaceStylePreference,
        appearance: AppearancePreference
    ) throws -> OnboardingConfiguration {
        var configuration = OnboardingConfiguration()
        configuration.selectedModules = [CollectorModule.agentUsage.rawValue]
        configuration.consentVersion = 1
        configuration.welcomeCompletedVersion = OnboardingConfiguration.currentWelcomeVersion
        configuration.keychainAccessConfigured = true
        configuration.interfaceStyle = style
        configuration.appearanceMode = appearance
        configuration.motionPreference = .never
        for (provider, _) in accounts {
            configuration.subscriptionProviders[provider.rawValue] = .init(
                enabled: true, lastVerifiedAt: now, verificationStatus: .ok
            )
        }
        configuration.subscriptionProviderOrder = accounts.map(\.0.rawValue)
        try configuration.egressGroups.addCountry("SG")
        try configuration.egressGroups.setProxyPort(7890, for: "SG")
        try configuration.egressGroups.assign(.claude, to: "SG")
        return configuration
    }

    /// 仓库内的工作台样例, 补上各类订阅状态: 多账号、预警、余额双列、刷新失败与出口拦截。
    private static func artifact(at url: URL) throws -> JSONValue {
        guard case .object(let root) = try JSONDecoder().decode(
            JSONValue.self, from: Data(contentsOf: url)
        ), case .object(var artifact)? = root["artifact"] ?? .object(root) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if case .array(var agents)? = artifact["agents"], case .object(var first)? = agents.first,
           case .array(let recent)? = first["daily"] {
            first["daily"] = .array(earlierDays(before: "2026-06-25") + recent)
            agents[0] = .object(first)
            artifact["agents"] = .array(agents)
        }
        artifact["services"] = try JSONDecoder().decode(JSONValue.self, from: Data(services.utf8))
        return .object(artifact)
    }

    /// 样例只有近 40 天; 向前补足半年, 使热力图与按月卡片接近真实密度。
    private static func earlierDays(before day: String) -> [JSONValue] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let end = ISODate.parse("\(day)T00:00:00+08:00")!
        return (1...142).reversed().map { offset in
            let date = calendar.date(byAdding: .day, value: -offset, to: end)!
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let input = (offset * 7_919) % 5 == 0 ? 0 : (offset * 104_729) % 900_000
            let label = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            return .object([
                "date": .string(label), "input": .integer(input), "output": .integer(input / 9),
                "total": .integer(input + input / 9), "cacheRead": .integer(input / 2),
                "cacheCreation": .integer(0),
            ])
        }
    }

    private static let services = """
    [
      {"id":"claude_a1","name":"Claude · 个人","provider":"claude","app":"claude","isCurrent":true,
       "status":"ok","kind":"windows","plan":"Max 20x","freshness":"fresh",
       "capturedAt":"2026-08-03T10:00:00+08:00",
       "egress":{"status":"allowed","expected":"SG","observed":"SG"},
       "windows":[
         {"label":"5h","windowMinutes":300,"usedPercent":92,"resetsAt":"2026-08-03T11:40:00+08:00"},
         {"label":"7d","windowMinutes":10080,"usedPercent":41,"resetsAt":"2026-08-06T09:00:00+08:00"},
         {"label":"7d Opus","windowMinutes":10080,"usedPercent":18,"resetsAt":"2026-08-06T09:00:00+08:00"}]},
      {"id":"claude_a2","name":"Claude · 团队","provider":"claude","app":"claude","isCurrent":false,
       "status":"error","kind":"windows","plan":"Team","freshness":"stale","failureKind":"auth",
       "capturedAt":"2026-08-03T08:10:00+08:00","note":"登录已过期",
       "windows":[
         {"label":"5h","windowMinutes":300,"usedPercent":63,"resetsAt":"2026-08-03T12:10:00+08:00"},
         {"label":"7d","windowMinutes":10080,"usedPercent":77,"resetsAt":"2026-08-05T09:00:00+08:00"}]},
      {"id":"kimi","name":"Kimi","provider":"kimi","app":"kimi","isCurrent":true,
       "status":"ok","kind":"windows","plan":"Allegro","freshness":"fresh","extra":"加量包 ¥36.50",
       "capturedAt":"2026-08-03T10:00:00+08:00",
       "windows":[
         {"label":"5h","windowMinutes":300,"usedPercent":8,"resetsAt":"2026-08-03T13:00:00+08:00"},
         {"label":"7d","windowMinutes":10080,"usedPercent":64,"resetsAt":"2026-08-09T00:00:00+08:00"}]},
      {"id":"zhipu","name":"智谱 GLM","provider":"zhipu","app":"zhipu","isCurrent":true,
       "status":"error","kind":"windows","plan":"Pro","freshness":"stale","failureKind":"network",
       "capturedAt":"2026-08-03T07:30:00+08:00","note":"网络异常",
       "windows":[
         {"label":"5h","windowMinutes":300,"usedPercent":100,"resetsAt":"2026-08-03T10:30:00+08:00"}]},
      {"id":"deepseek","name":"DeepSeek","provider":"deepseek","app":"deepseek","isCurrent":true,
       "status":"ok","kind":"balance","freshness":"fresh","balance":128.4,"currency":"CNY",
       "toppedUpBalance":100,"grantedBalance":28.4,"isAvailable":true,
       "capturedAt":"2026-08-03T10:00:00+08:00","windows":[]},
      {"id":"volcengine","name":"火山引擎（Coding Plan）","provider":"volcengine","app":"volcengine",
       "isCurrent":true,"status":"ok","kind":"windows","plan":"Pro","freshness":"fresh",
       "capturedAt":"2026-08-03T10:00:00+08:00",
       "windows":[
         {"label":"5h","windowMinutes":300,"usedPercent":0},
         {"label":"30d","windowMinutes":43200,"usedPercent":35,"resetsAt":"2026-08-21T00:00:00+08:00"}]}
    ]
    """

    /// 请求日志页的固定响应 (采集端 request-log 查询的信封)。
    private static func requestLogResponse() -> String {
        let sources = [
            ("claude-code", "claude-opus-5-5", "anthropic", 812, 1840, 96_300, 4_100, 0.081),
            ("codex", "gpt-5.6-sol", "openai", 5_420, 2_310, 41_200, 0, 0.084),
            ("zcode", "glm-5.2", "bigmodel", 1_204, 655, 18_000, 0, 0.012),
            ("antigravity", "gemini-3.5-pro", "google", 9_031, 1_102, 0, 0, 0.029),
        ]
        let entries = (0..<14).map { index -> String in
            let (agent, model, provider, input, output, read, write, cost) = sources[index % 4]
            let at = 1_785_722_640_000 - index * 173_000
            let failed = index == 5
            return """
            {"requestId":"r\(index)","agentId":"\(agent)","model":"\(model)","rawModel":"\(model)",
             "providerId":"\(provider)","occurredAt":\(at),"input":\(input),"output":\(failed ? 0 : output),
             "cacheRead":\(read),"cacheCreation":\(write),"cacheCreation1h":0,
             "costUsd":\(failed ? "null" : "\(cost)"),"pricingModel":"\(model)",
             "statusCode":\(failed ? 529 : 200),"project":"bruce","fidelity":"session",
             "latencyMs":\(4_200 + index * 310),"firstTokenMs":\(620 + index * 40),
             "timingSource":"\(index.isMultiple(of: 2) ? "native" : "estimated")"}
            """
        }
        let totals = sources.enumerated().map { index, source -> (String, String, String, String) in
            let fields = """
            "requestCount":\(4 - index / 2),"tokens":\(412_600 - index * 98_000),
             "costUsd":\(0.324 - Double(index) * 0.08),"pricedRequestCount":\(index == 1 ? 3 : 4 - index / 2),
             "unpricedRequestCount":\(index == 1 ? 1 : 0),"cacheReadTokens":\(385_200 - index * 96_300),
             "cacheableInputTokens":\(404_800 - index * 90_100),"speedOutputTokens":\(7_360 - index * 900),
             "speedLatencyMs":\(21_600 + index * 1_400),
             "nativeFirstTokenMedianMs":\(index == 3 ? "null" : "\(660 + index * 120)"),
             "nativeFirstTokenSampleCount":\(index == 3 ? 0 : 3),
             "estimatedFirstTokenMedianMs":\(index == 3 ? "820" : "null"),
             "estimatedFirstTokenSampleCount":\(index == 3 ? 3 : 0)
            """
            return (source.0, source.1, source.2, fields)
        }
        let providers = totals.map { "{\"agentId\":\"\($0.0)\",\"providerId\":\"\($0.2)\",\($0.3)}" }
            .joined(separator: ",")
        let models = totals.map { "{\"model\":\"\($0.1)\",\($0.3)}" }.joined(separator: ",")
        return """
        {"schemaVersion":1,"runId":"baseline","module":"request-log","status":"success",
         "diagnostics":[],"credentialUpdates":[],"credentialChallenges":[],
         "artifact":{"total":14,"page":0,"pageSize":50,"models":["claude-opus-5-5","gpt-5.6-sol"],
           "summary":{"tokens":842600,"costUsd":0.691,"avgTokens":60185,
             "pricedRequestCount":13,"unpricedRequestCount":1},
           "stats":{"providers":[\(providers)],"models":[\(models)]},
           "entries":[\(entries.joined(separator: ","))]}}
        """
    }
}

// MARK: - 替身

/// 不落盘的偏好: 并行运行的主题之间互不影响, 也不在用户偏好目录留下文件。
private final class InMemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    override func object(forKey name: String) -> Any? { values[name] }
    override func set(_ value: Any?, forKey name: String) { values[name] = value }
    override func removeObject(forKey name: String) { values[name] = nil }
}

private final class FixedLaunchAtLogin: LaunchAtLoginServiceProtocol, @unchecked Sendable {
    let status = LaunchAtLoginStatus.enabled
    func register() throws {}
    func unregister() throws {}
    func openSystemSettings() {}
}

private struct OfflineTransport: UpdateTransport, PricingCatalogTransport {
    func fetchManifest(from url: URL) async throws -> Data { throw URLError(.notConnectedToInternet) }
    func contentLength(of url: URL) async -> Int64? { nil }
    func download(
        from url: URL,
        to destination: URL,
        progress: @escaping @Sendable (UpdateDownloadProgress) -> Void
    ) async throws {
        throw URLError(.notConnectedToInternet)
    }
    func fetchCatalog(from url: URL) async throws -> Data { throw URLError(.notConnectedToInternet) }
}

@MainActor
private final class FixedBilling: BillingBridgeTransport {
    func queryMonthly(months: Int, now: Date, timeZone: TimeZone) async throws -> BillingMonthlyReport {
        BillingMonthlyReport(fxUsdCny: 7.2, months: [
            Self.month("2026-07", days: 31, of: 31, current: false, balance: 32.5),
            Self.month("2026-08", days: 3, of: 31, current: true, balance: 4.5),
        ])
    }

    func syncMonthSnapshot(
        month: String,
        snapshots: [BillingMonthPlanSnapshotInput]
    ) async throws -> BillingSyncSnapshotReceipt {
        throw BillingClientError.collector("样例不写入账本")
    }

    func recordManualTopup(
        _ request: BillingManualTopupRequest
    ) async throws -> BillingManualTopupReceipt {
        throw BillingClientError.collector("样例不写入账本")
    }

    private static func month(
        _ month: String, days: Int, of total: Int, current: Bool, balance: Double
    ) -> BillingMonthSummary {
        let actual = 1_440 + balance
        return BillingMonthSummary(
            month: month, daysElapsed: days, totalDays: total, isCurrentMonth: current,
            totalActualCny: actual, fixedSubscriptionCny: 1_440, balanceSpendCny: balance,
            equivApiCny: 4_860, netSavedCny: 4_860 - actual, roiRatio: 4_860 / actual,
            blendedPer1MCny: 2.1, apiPer1MCny: 6.9, cacheSavingsCny: 910,
            cacheHitRate: 0.72, totalTokens: 704_000_000, dailySpendCny: actual / Double(days),
            projectedMonthCny: 1_440 + balance / Double(days) * Double(total), fxUsdCny: 7.2,
            entries: [
                BillingMonthEntry(
                    vendorId: "claude", displayName: "Claude", tierName: "Max 20x",
                    accountCount: 1, billingKind: "subscription", actualCny: 1_440,
                    sharePercent: 1_440 / actual * 100, equivApiCny: 4_700, tokens: 640_000_000,
                    roiRatio: 3.26, currentBalanceCny: nil, ledgerEvents: []
                ),
                BillingMonthEntry(
                    vendorId: "deepseek", displayName: "DeepSeek", tierName: nil,
                    accountCount: 1, billingKind: "balance", actualCny: balance,
                    sharePercent: balance / actual * 100, equivApiCny: 160, tokens: 64_000_000,
                    roiRatio: 160 / balance, currentBalanceCny: 128.4, ledgerEvents: []
                ),
            ]
        )
    }
}
