import BruceTestSupport
import Foundation
@testable import BruceOnboardingCore

// MARK: - First launch / subscription config / credentials / verifier / externalQuotas

extension BruceOnboardingCoreHarness {
    // MARK: - ProviderConnectionVerifier

    /// 可注入的假 URLSession, 记录请求并返回预设响应.
    final class MockURLSession: URLSessionProtocol, @unchecked Sendable {
        private let lock = NSLock()
        private var recordedRequest: URLRequest?
        let handler: (URLRequest) throws -> (Data, URLResponse)

        init(handler: @escaping (URLRequest) throws -> (Data, URLResponse)) {
            self.handler = handler
        }

        var lastRequest: URLRequest? {
            lock.lock()
            defer { lock.unlock() }
            return recordedRequest
        }

        private func record(_ request: URLRequest) {
            lock.lock()
            recordedRequest = request
            lock.unlock()
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            record(request)
            return try handler(request)
        }
    }

    // MARK: - 首次启动决策流 (临时目录配置, 只用 Core 类型)

    /// 完整决策流: 无授权全部 denied -> 写入授权后仅选中且 ready 的模块
    /// allowed -> 授权版本变化后全部 denied.
    static func firstLaunchDecisionFlow() throws {
        let tempDir = makeTempDir("first-launch")
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)

        // 阶段 1: 无授权记录, 所有模块 denied
        let initialGate = CollectorActivationGate(
            consentVersion: 1,
            confirmedConsentVersion: store.load()?.consentVersion
        )
        for module in CollectorModule.allCases {
            try coreExpect(
                !initialGate.canActivate(
                    module: module, readiness: .ready,
                    isModuleSelected: true, appIsAcceptingNewTasks: true,
                    keychainAccessConfigured: true
                ),
                "无授权时所有模块必须 denied"
            )
        }

        // 阶段 2: 写入授权 (选中 agentUsage), 选中且 ready 的 agentUsage allowed
        var config = store.load() ?? OnboardingConfiguration()
        config.consentVersion = 1
        config.selectedModules = ["agent-usage"]
        try store.save(config)

        let confirmedGate = CollectorActivationGate(
            consentVersion: 1,
            confirmedConsentVersion: store.load()?.consentVersion
        )
        let selectedModules = Set(
            (store.load()?.selectedModules ?? []).compactMap {
                CollectorModule(rawValue: $0)
            }
        )
        try coreExpect(
            confirmedGate.canActivate(
                module: .agentUsage, readiness: .ready,
                isModuleSelected: selectedModules.contains(.agentUsage),
                appIsAcceptingNewTasks: true,
                keychainAccessConfigured: true
            ),
            "选中且 ready 的 agent-usage 必须 allowed"
        )

        // 阶段 3: 授权版本升级后, 已确认版本不再匹配, 全部 denied
        let upgradedGate = CollectorActivationGate(
            consentVersion: 2,
            confirmedConsentVersion: store.load()?.consentVersion
        )
        for module in CollectorModule.allCases {
            try coreExpect(
                !upgradedGate.canActivate(
                    module: module, readiness: .ready,
                    isModuleSelected: true, appIsAcceptingNewTasks: true,
                    keychainAccessConfigured: true
                ),
                "授权版本变化后所有模块必须 denied"
            )
        }
    }

    // MARK: - 订阅额度配置 (schema v2)

    /// v1 配置文件没有 subscriptionProviders 键, 加载必须按缺省处理且不崩溃.
    static func configStoreLoadsV1WithSubscriptionDefaults() throws {
        let tempDir = makeTempDir("config-v1")
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)

        let v1Config: [String: Any] = [
            "schemaVersion": 1,
            "selectedModules": ["agent-usage"],
            "consentVersion": 1,
        ]
        let data = try JSONSerialization.data(withJSONObject: v1Config)
        let configURL = tempDir.appendingPathComponent("onboarding-v1.json")
        try data.write(to: configURL)

        let loaded = store.load()
        try coreExpect(loaded != nil, "v1 配置必须可加载")
        try coreExpect(
            loaded?.subscriptionProviders.isEmpty == true,
            "v1 配置的订阅 provider 必须按缺省 (空) 处理"
        )
        try coreExpect(
            loaded?.selectedModules == ["agent-usage"],
            "v1 配置的既有字段必须保留"
        )
        try coreExpect(
            OnboardingConfiguration.currentSchemaVersion == 3,
            "当前 schema 版本必须为 3"
        )
    }

    /// 高于当前版本的配置必须拒绝加载.
    static func configStoreRejectsNewerSchemaV4() throws {
        let tempDir = makeTempDir("config-v4")
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)

        let v3Config: [String: Any] = [
            "schemaVersion": 4,
            "selectedModules": ["agent-usage"],
        ]
        let data = try JSONSerialization.data(withJSONObject: v3Config)
        let configURL = tempDir.appendingPathComponent("onboarding-v1.json")
        try data.write(to: configURL)

        try coreExpect(store.load() == nil, "v4 配置必须拒绝加载")
    }

    /// 订阅 provider 配置 (含 failed 原因与 needsRelogin) 原子读写往返一致.
    static func configStoreSubscriptionProvidersRoundTrip() throws {
        let tempDir = makeTempDir("config-sub")
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)

        var config = OnboardingConfiguration(consentVersion: 1)
        config.subscriptionProviders = [
            SubscriptionProviderID.kimi.rawValue: SubscriptionProviderConfiguration(
                enabled: true,
                lastVerifiedAt: "2026-07-30T12:00:00+08:00",
                verificationStatus: .ok
            ),
            SubscriptionProviderID.deepseek.rawValue: SubscriptionProviderConfiguration(
                enabled: true,
                verificationStatus: .failed(reason: "API key 无效或已过期")
            ),
            SubscriptionProviderID.codex.rawValue: SubscriptionProviderConfiguration(
                enabled: false,
                verificationStatus: .needsRelogin
            ),
        ]
        try store.save(config)
        let loaded = store.load()

        try coreExpect(loaded != nil, "配置必须可加载")
        let kimi = loaded?.subscriptionProviders[SubscriptionProviderID.kimi.rawValue]
        try coreExpect(kimi?.enabled == true, "kimi enabled 丢失")
        try coreExpect(
            kimi?.verificationStatus == .ok,
            "kimi 验证状态丢失, got \(String(describing: kimi?.verificationStatus))"
        )
        try coreExpect(
            kimi?.lastVerifiedAt == "2026-07-30T12:00:00+08:00",
            "kimi lastVerifiedAt 丢失"
        )
        let deepseek = loaded?.subscriptionProviders[
            SubscriptionProviderID.deepseek.rawValue
        ]
        try coreExpect(
            deepseek?.verificationStatus == .failed(reason: "API key 无效或已过期"),
            "deepseek failed 原因丢失"
        )
        let codex = loaded?.subscriptionProviders[
            SubscriptionProviderID.codex.rawValue
        ]
        try coreExpect(
            codex?.verificationStatus == .needsRelogin,
            "codex needsRelogin 状态丢失"
        )
    }

    /// refreshIntervalMinutes: 缺键, 显式 null 与超出 1–1440 的值一律回落默认 30 分钟,
    /// 区间内任意整数 (含预设 3/6 与自定义 15/60/1440) 原样保留; 原子读写往返一致 (C160).
    static func configRefreshIntervalDecodeAndFallback() throws {
        // 缺键 -> nil -> 默认 30
        let missing = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(#"{"schemaVersion": 2}"#.utf8)
        )
        try coreExpect(missing.refreshIntervalMinutes == nil, "缺键必须为 nil")
        try coreExpect(
            missing.resolvedRefreshIntervalMinutes == 30,
            "缺键必须回落默认 30 分钟"
        )

        // 显式 null (用户真实配置中已存在该键) -> nil -> 默认 30
        let explicitNull = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(
                #"{"schemaVersion": 2, "refreshIntervalMinutes": null}"#.utf8
            )
        )
        try coreExpect(
            explicitNull.refreshIntervalMinutes == nil,
            "显式 null 必须按 nil 处理"
        )
        try coreExpect(
            explicitNull.resolvedRefreshIntervalMinutes == 30,
            "显式 null 必须回落默认 30 分钟"
        )

        // 越界值 (0 / 1441): 原始值保留可诊断, resolved 回落默认 30
        for outOfRange in [0, 1441] {
            let invalid = try JSONDecoder().decode(
                OnboardingConfiguration.self,
                from: Data(
                    #"{"schemaVersion": 2, "refreshIntervalMinutes": \#(outOfRange)}"#.utf8
                )
            )
            try coreExpect(
                invalid.refreshIntervalMinutes == outOfRange,
                "越界原始值 \(outOfRange) 必须保留"
            )
            try coreExpect(
                invalid.resolvedRefreshIntervalMinutes == 30,
                "越界值 \(outOfRange) 必须回落默认 30 分钟"
            )
        }

        // 区间内任意整数原样生效: 预设 3/6 与自定义 7/15/1440
        for validMinutes in [3, 6, 7, 15, 1440] {
            let valid = try JSONDecoder().decode(
                OnboardingConfiguration.self,
                from: Data(
                    #"{"schemaVersion": 2, "refreshIntervalMinutes": \#(validMinutes)}"#.utf8
                )
            )
            try coreExpect(
                valid.resolvedRefreshIntervalMinutes == validMinutes,
                "区间内值 \(validMinutes) 必须原样生效"
            )
        }

        // 预设与区间常量契约
        try coreExpect(
            OnboardingConfiguration.presetRefreshIntervalMinutes == [3, 6],
            "设置页预设必须为 3 / 6 分钟"
        )
        try coreExpect(
            OnboardingConfiguration.refreshIntervalRange == 1...1440,
            "自定义刷新间隔区间必须为 1–1440 分钟"
        )

        // 原子读写往返
        let tempDir = makeTempDir("config-refresh-interval")
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)
        var config = OnboardingConfiguration()
        config.refreshIntervalMinutes = 60
        try store.save(config)
        try coreExpect(
            store.load()?.refreshIntervalMinutes == 60,
            "refreshIntervalMinutes 往返必须一致"
        )
    }

    /// 设置页「自定义」输入解析 (C167): 回车与焦点离开共用, 合法才写盘, 其余回到当前生效值.
    static func customRefreshIntervalInputParsing() throws {
        let cases: [(String, Int?)] = [
            ("10", 10), ("1", 1), ("1440", 1440), (" 45 ", 45), ("0007", 7),
            ("0", nil), ("1441", nil), ("", nil), ("   ", nil), ("-5", nil),
            ("1.5", nil), ("10分钟", nil), ("３", nil), ("99999999999999999999", nil),
        ]
        for (text, expected) in cases {
            let parsed = OnboardingConfiguration.customRefreshIntervalMinutes(from: text)
            try coreExpect(parsed == expected, "自定义输入「\(text)」应解析为 \(String(describing: expected)), 实际 \(String(describing: parsed))")
        }
    }

    /// appearanceMode: 缺键, 显式 null 与非法字符串一律回落跟随系统,
    /// 合法值原样保留; 原子读写往返一致.
    static func configAppearanceModeDecodeAndFallback() throws {
        // 缺键 -> nil -> 跟随系统
        let missing = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(#"{"schemaVersion": 2}"#.utf8)
        )
        try coreExpect(missing.appearanceMode == nil, "缺键必须为 nil")
        try coreExpect(
            missing.resolvedAppearanceMode == .system,
            "缺键必须回落跟随系统"
        )

        // 显式 null -> nil -> 跟随系统
        let explicitNull = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(#"{"schemaVersion": 2, "appearanceMode": null}"#.utf8)
        )
        try coreExpect(
            explicitNull.appearanceMode == nil,
            "显式 null 必须按 nil 处理"
        )

        // 非法字符串 -> nil -> 跟随系统, 不拒绝加载
        let invalid = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(#"{"schemaVersion": 2, "appearanceMode": "neon"}"#.utf8)
        )
        try coreExpect(
            invalid.appearanceMode == nil,
            "非法字符串必须按 nil 处理"
        )
        try coreExpect(
            invalid.resolvedAppearanceMode == .system,
            "非法值必须回落跟随系统"
        )

        // 合法值原样生效
        let valid = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(#"{"schemaVersion": 2, "appearanceMode": "dark"}"#.utf8)
        )
        try coreExpect(
            valid.resolvedAppearanceMode == .dark,
            "合法值 dark 必须原样生效"
        )

        // 原子读写往返
        let tempDir = makeTempDir("config-appearance")
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)
        var config = OnboardingConfiguration()
        config.appearanceMode = .light
        try store.save(config)
        try coreExpect(
            store.load()?.appearanceMode == .light,
            "appearanceMode 往返必须一致"
        )
    }

    /// 底栏外观按钮的循环顺序: 跟随系统 -> 浅色 -> 深色 -> 跟随系统,
    /// 与设置中心分段选择器 (跟随系统/浅色/深色) 一致; 三轮回到原点.
    static func appearancePreferenceCycleOrder() throws {
        try coreExpect(
            AppearancePreference.allCases == [.system, .light, .dark],
            "循环顺序以声明顺序为准: 跟随系统/浅色/深色"
        )
        try coreExpect(
            AppearancePreference.system.next == .light,
            "跟随系统的下一档必须是浅色"
        )
        try coreExpect(
            AppearancePreference.light.next == .dark,
            "浅色的下一档必须是深色"
        )
        try coreExpect(
            AppearancePreference.dark.next == .system,
            "深色的下一档必须回到跟随系统"
        )
        // 循环封闭: 从任一档出发走 allCases.count 步必须回到自身.
        for mode in AppearancePreference.allCases {
            var current = mode
            for _ in 0..<AppearancePreference.allCases.count {
                current = current.next
            }
            try coreExpect(
                current == mode,
                "\(mode.rawValue) 循环 \(AppearancePreference.allCases.count) 步必须回到自身"
            )
        }
    }

    /// 界面风格 (C271 / T50): 四种主题解码、旧值兼容与 store 往返.
    static func configNothingStyleDecodeAndResolution() throws {
        // 合法值: "nothing" 经 decodeIfPresent 原样生效, 相邻字段不丢失.
        let valid = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(
                #"{"schemaVersion": 2, "interfaceStyle": "nothing", "appearanceMode": "dark", "refreshIntervalMinutes": 15}"#
                    .utf8
            )
        )
        try coreExpect(valid.interfaceStyle == .nothing, "interfaceStyle nothing 解码")
        try coreExpect(
            valid.appearanceMode == .dark,
            "interfaceStyle 解码不得丢失相邻 appearanceMode"
        )
        try coreExpect(
            valid.refreshIntervalMinutes == 15,
            "interfaceStyle 解码不得丢失相邻 refreshIntervalMinutes"
        )
        try coreExpect(
            valid.resolvedTheme.interfaceStyle == .nothing,
            "nothing 必须解析为 Nothing"
        )
        try coreExpect(
            OnboardingConfiguration().resolvedTheme == .nothing,
            "未选择界面风格时默认 Nothing"
        )

        // 新主题: 解码后按所选风格生效, 相邻字段不丢失.
        for style in InterfaceStylePreference.allCases {
            let chosen = try JSONDecoder().decode(
                OnboardingConfiguration.self,
                from: Data(
                    #"{"schemaVersion": 2, "interfaceStyle": "\#(style.rawValue)", "appearanceMode": "dark"}"#
                        .utf8
                )
            )
            try coreExpect(
                chosen.resolvedTheme.interfaceStyle == style && chosen.appearanceMode == .dark,
                "\(style.rawValue) 必须原样解码并生效"
            )
        }
        try coreExpect(
            InterfaceStylePreference.allCases.map(\.rawValue)
                == ["nothing", "native", "graphite", "pine"],
            "界面风格的存储值与展示顺序"
        )

        // 旧 classic / liquidGlass 值不再可解码: 回落 nil, 相邻字段不丢失;
        // 运行态仍为 Nothing, 不映射到「原生」.
        for retired in ["classic", "liquidGlass"] {
            let legacy = try JSONDecoder().decode(
                OnboardingConfiguration.self,
                from: Data(
                    #"{"schemaVersion": 2, "interfaceStyle": "\#(retired)", "appearanceMode": "dark"}"#
                        .utf8
                )
            )
            try coreExpect(
                legacy.interfaceStyle == nil,
                "旧 \(retired) 值必须解码为 nil"
            )
            try coreExpect(
                legacy.appearanceMode == .dark,
                "旧值解码失败不得丢失相邻字段"
            )
            try coreExpect(
                legacy.resolvedTheme.interfaceStyle == .nothing,
                "旧配置必须解析为 Nothing"
            )
        }

        // 非法字符串同样按 nil 处理, 不炸整份 config.
        let invalid = try JSONDecoder().decode(
            OnboardingConfiguration.self,
            from: Data(
                #"{"schemaVersion": 2, "interfaceStyle": "neon", "appearanceMode": "dark"}"#
                    .utf8
            )
        )
        try coreExpect(invalid.interfaceStyle == nil, "非法 interfaceStyle 必须按 nil 处理")
        try coreExpect(
            invalid.appearanceMode == .dark,
            "interfaceStyle 非法值不得丢失相邻字段"
        )


        // store 原子读写往返.
        let tempDir = makeTempDir("config-nothing")
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)
        for style in InterfaceStylePreference.allCases {
            var config = OnboardingConfiguration()
            config.interfaceStyle = style
            try store.save(config)
            try coreExpect(
                store.load()?.interfaceStyle == style,
                "interfaceStyle \(style.rawValue) 往返必须一致"
            )
        }
    }

    // MARK: - 订阅凭证 account 键 (内存实现)

    /// 七个订阅 provider account 键的增删改查与隔离.
    static func credentialStoreSubscriptionAccountsRoundTrip() throws {
        let store = InMemoryCredentialStore()
        let accounts = [
            SubscriptionCredentialAccount.kimiAPIKey,
            SubscriptionCredentialAccount.deepseekAPIKey,
            SubscriptionCredentialAccount.volcengineAccessKey,
            SubscriptionCredentialAccount.volcengineSecretKey,
            SubscriptionCredentialAccount.codexAccounts,
            SubscriptionCredentialAccount.codexActiveAccount,
        ]
        for (index, account) in accounts.enumerated() {
            try store.saveCredential("value-\(index)", forAccount: account)
        }
        for (index, account) in accounts.enumerated() {
            let loaded = try store.loadCredential(forAccount: account)
            try coreExpect(
                loaded == "value-\(index)",
                "\(account) 往返失败, got \(String(describing: loaded))"
            )
        }
        // update 优先语义: 覆盖写不经过删除窗口
        try store.saveCredential(
            "kimi-key-updated",
            forAccount: SubscriptionCredentialAccount.kimiAPIKey
        )
        let updated = try store.loadCredential(
            forAccount: SubscriptionCredentialAccount.kimiAPIKey
        )
        try coreExpect(
            updated == "kimi-key-updated",
            "kimi:api-key 覆盖写失败"
        )

        try store.deleteCredential(
            forAccount: SubscriptionCredentialAccount.deepseekAPIKey
        )
        let deleted = try store.loadCredential(
            forAccount: SubscriptionCredentialAccount.deepseekAPIKey
        )
        try coreExpect(deleted == nil, "deepseek:api-key 删除失败")
        let intact = try store.loadCredential(
            forAccount: SubscriptionCredentialAccount.volcengineAccessKey
        )
        try coreExpect(intact == "value-2", "其他 account 键被误删")
    }

    // MARK: - 订阅凭证 account 键 (真实 Keychain, 独立测试 service)

    /// 真实 Keychain 验证新 account 键的 update 优先语义;
    /// 使用独立 harness service, 测试结束清理, 不触碰正式凭证.
    static func keychainSubscriptionAccountsRoundTrip() throws {
        let accessController = KeychainAccessController(
            policy: KeychainAccessPolicy(
                configuration: KeychainAccessConfiguration(
                    bruceStoreConfigured: true
                )
            )
        )
        let store = KeychainCredentialStore(
            service: keychainTestService,
            accessController: accessController
        )
        let suffix = UUID().uuidString
        let kimiAccount = SubscriptionCredentialAccount.kimiAPIKey
        let volcAK = SubscriptionCredentialAccount.volcengineAccessKey
        defer {
            try? store.deleteCredential(forAccount: kimiAccount)
            try? store.deleteCredential(forAccount: volcAK)
        }

        let keyV1 = "kimi-key-\(suffix)"
        try store.saveCredential(keyV1, forAccount: kimiAccount)
        let first = try store.loadCredential(forAccount: kimiAccount)
        try coreExpect(first == keyV1, "kimi:api-key 初次写入失败")

        let keyV2 = "kimi-key-2-\(suffix)"
        try store.saveCredential(keyV2, forAccount: kimiAccount)
        let updated = try store.loadCredential(forAccount: kimiAccount)
        try coreExpect(
            updated == keyV2,
            "kimi:api-key update 覆盖失败, got \(String(describing: updated))"
        )

        try store.saveCredential("AK\(suffix.replacingOccurrences(of: "-", with: ""))",
                                 forAccount: volcAK)
        let ak = try store.loadCredential(forAccount: volcAK)
        try coreExpect(ak?.hasPrefix("AK") == true, "volcengine:ak 写入失败")

        try store.deleteCredential(forAccount: kimiAccount)
        let deleted = try store.loadCredential(forAccount: kimiAccount)
        try coreExpect(deleted == nil, "kimi:web-tokens 删除失败")
        let intactAK = try store.loadCredential(forAccount: volcAK)
        try coreExpect(intactAK != nil, "volcengine:ak 被误删")
    }

    // MARK: - 订阅 provider 验证器

    /// DeepSeek 200 -> ok; 请求必须带 Bearer header 且指向 user/balance.
    static func verifierDeepSeekConnectedWithMockSession() async throws {
        let session = MockURLSession { request in
            (
                Data("{\"balance_infos\":[]}".utf8),
                HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil
                )!
            )
        }
        let verifier = ProviderConnectionVerifier()
        let status = await verifier.verifyDeepSeek(
            apiKey: "sk-fixture-key", session: session
        )
        try coreExpect(status == .ok, "200 必须映射 ok, got \(status)")
        let request = session.lastRequest
        try coreExpect(
            request?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-fixture-key",
            "API key 必须经 Bearer header 发送"
        )
        try coreExpect(
            request?.url?.absoluteString == "https://api.deepseek.com/user/balance",
            "必须请求 user/balance, got \(String(describing: request?.url))"
        )
    }

    /// fail-closed: 401/403, 网络错误和空 key 一律 failed, 不静默通过.
    static func verifierDeepSeekFailClosed() async throws {
        let verifier = ProviderConnectionVerifier()

        for code in [401, 403] {
            let session = MockURLSession { request in
                (
                    Data(),
                    HTTPURLResponse(
                        url: request.url!, statusCode: code,
                        httpVersion: nil, headerFields: nil
                    )!
                )
            }
            let status = await verifier.verifyDeepSeek(
                apiKey: "sk-expired", session: session
            )
            guard case .failed = status else {
                throw CoreTestFailure.expectation(
                    "\(code) 必须映射 failed, got \(status)"
                )
            }
        }

        let networkFail = MockURLSession { _ in
            throw URLError(.cannotFindHost)
        }
        let unreachable = await verifier.verifyDeepSeek(
            apiKey: "sk-any", session: networkFail
        )
        guard case .failed = unreachable else {
            throw CoreTestFailure.expectation(
                "网络错误必须映射 failed, got \(unreachable)"
            )
        }

        // 空 key 不得发起网络请求
        let emptyKey = await verifier.verifyDeepSeek(apiKey: "   ")
        guard case .failed(let reason) = emptyKey else {
            throw CoreTestFailure.expectation(
                "空 key 必须映射 failed, got \(emptyKey)"
            )
        }
        try coreExpect(reason == "API key 为空", "空 key 原因不符: \(reason)")
    }

    /// C278: StepFun 官方套餐用量在线校验: 200 + 可解析结构 → ok, 请求带 Bearer API Key.
    static func verifierStepFunOfficialUsageSuccess() async throws {
        let body = """
        {
          "schema_version": 1,
          "plan": {"state": "known", "family": "token", "name": "Token-Plus"},
          "quota": {"state": "known", "allowed": true, "reason": null, "windows": [], "credit_buckets": []}
        }
        """
        let session = MockURLSession { request in
            (
                Data(body.utf8),
                HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil
                )!
            )
        }
        let verifier = ProviderConnectionVerifier()
        let status = await verifier.verifyStepFun(
            apiKey: "sk-stepfun-fixture", session: session
        )
        try coreExpect(status == .ok, "200 + 合法结构必须映射 ok, got \(status)")
        let request = session.lastRequest
        try coreExpect(
            request?.value(forHTTPHeaderField: "Authorization") == "Bearer sk-stepfun-fixture",
            "API Key 必须经 Bearer header 发送"
        )
        try coreExpect(
            request?.url?.absoluteString == "https://api.stepfun.com/step_plan/v1/usage",
            "必须请求官方 /step_plan/v1/usage, got \(String(describing: request?.url))"
        )
        try coreExpect(request?.httpMethod == "GET", "必须使用 GET")
    }

    /// C278: StepFun 在线校验 fail-closed: 401/403/5xx/坏结构/网络错误均 failed.
    static func verifierStepFunFailClosed() async throws {
        let verifier = ProviderConnectionVerifier()

        for code in [401, 403] {
            let session = MockURLSession { request in
                (
                    Data(#"{"error":{"type":"invalid_api_key","message":"Incorrect API key provided"}}"#.utf8),
                    HTTPURLResponse(
                        url: request.url!, statusCode: code,
                        httpVersion: nil, headerFields: nil
                    )!
                )
            }
            let status = await verifier.verifyStepFun(
                apiKey: "sk-expired", session: session
            )
            guard case .failed(let reason) = status else {
                throw CoreTestFailure.expectation("\(code) 必须 failed, got \(status)")
            }
            try coreExpect(
                reason == "API Key 无效或未订阅 Step Plan",
                "\(code) 原因不符: \(reason)"
            )
        }

        let serverError = MockURLSession { request in
            (
                Data(),
                HTTPURLResponse(
                    url: request.url!, statusCode: 500,
                    httpVersion: nil, headerFields: nil
                )!
            )
        }
        guard case .failed = await verifier.verifyStepFun(
            apiKey: "sk-any", session: serverError
        ) else {
            throw CoreTestFailure.expectation("5xx 必须 failed")
        }

        let badBody = MockURLSession { request in
            (
                Data(#"{"schema_version":1,"quota":{}}"#.utf8),
                HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil
                )!
            )
        }
        guard case .failed(let reason) = await verifier.verifyStepFun(
            apiKey: "sk-any", session: badBody
        ) else {
            throw CoreTestFailure.expectation("不可解析结构必须 failed")
        }
        try coreExpect(reason == "服务响应格式无效", "坏结构原因不符: \(reason)")

        let networkFail = MockURLSession { _ in
            throw URLError(.cannotFindHost)
        }
        guard case .failed(let reason) = await verifier.verifyStepFun(
            apiKey: "sk-any", session: networkFail
        ) else {
            throw CoreTestFailure.expectation("网络错误必须 failed")
        }
        try coreExpect(reason == "网络不可达", "网络错误原因不符: \(reason)")

        let emptyKey = await verifier.verifyStepFun(apiKey: "   ")
        guard case .failed = emptyKey else {
            throw CoreTestFailure.expectation("空 key 必须 failed, got \(emptyKey)")
        }
    }

    /// T41: Ollama 在线试查: 200 -> ok, 请求带 Bearer API Key 且指向 /api/balance.
    static func verifierOllamaSuccess() async throws {
        let session = MockURLSession { request in
            (
                Data("{\"included\":{\"balance_usd\":72.5,\"allowance_usd\":100},\"purchased\":{\"balance_usd\":25}}".utf8),
                HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil
                )!
            )
        }
        let verifier = ProviderConnectionVerifier()
        let status = await verifier.verifyOllama(apiKey: "ollama-fixture-key", session: session)
        try coreExpect(status == .ok, "200 必须映射 ok, got \(status)")
        let request = session.lastRequest
        try coreExpect(
            request?.value(forHTTPHeaderField: "Authorization") == "Bearer ollama-fixture-key",
            "API Key 必须经 Bearer header 发送"
        )
        try coreExpect(
            request?.url?.absoluteString == "https://ollama.com/api/balance",
            "必须请求 /api/balance, got \(String(describing: request?.url))"
        )
        try coreExpect(request?.httpMethod == "GET", "必须使用 GET")
    }

    /// T41: Ollama 在线试查 fail-closed: 401/403 区分原因, 其余状态码 / 网络错误 failed.
    static func verifierOllamaFailClosed() async throws {
        let verifier = ProviderConnectionVerifier()
        for (code, expected) in [
            (401, "API Key 无效"),
            (403, "账号已停用"),
        ] {
            let session = MockURLSession { request in
                (
                    Data(#"{"error":"unauthorized"}"#.utf8),
                    HTTPURLResponse(
                        url: request.url!, statusCode: code,
                        httpVersion: nil, headerFields: nil
                    )!
                )
            }
            let status = await verifier.verifyOllama(apiKey: "ollama-expired", session: session)
            guard case .failed(let reason) = status else {
                throw CoreTestFailure.expectation("\(code) 必须 failed, got \(status)")
            }
            try coreExpect(reason == expected, "\(code) 原因不符: \(reason)")
        }

        for code in [500, 429] {
            let session = MockURLSession { request in
                (
                    Data(),
                    HTTPURLResponse(
                        url: request.url!, statusCode: code,
                        httpVersion: nil, headerFields: nil
                    )!
                )
            }
            guard case .failed = await verifier.verifyOllama(apiKey: "ollama-any", session: session) else {
                throw CoreTestFailure.expectation("\(code) 必须 failed")
            }
        }

        let networkFail = MockURLSession { _ in throw URLError(.cannotFindHost) }
        guard case .failed(let reason) = await verifier.verifyOllama(
            apiKey: "ollama-any", session: networkFail
        ) else {
            throw CoreTestFailure.expectation("网络错误必须 failed")
        }
        try coreExpect(reason == "网络不可达", "网络错误原因不符: \(reason)")

        let emptyKey = await verifier.verifyOllama(apiKey: "   ")
        guard case .failed(let reason) = emptyKey else {
            throw CoreTestFailure.expectation("空 key 必须 failed, got \(emptyKey)")
        }
        try coreExpect(reason == "API Key 为空", "空 key 原因不符: \(reason)")

        let spacedKey = await verifier.verifyOllama(apiKey: "ollama key")
        guard case .failed(let reason) = spacedKey else {
            throw CoreTestFailure.expectation("带空格 key 必须 failed, got \(spacedKey)")
        }
        try coreExpect(reason == "API Key 格式不合理", "带空格原因不符: \(reason)")
    }

    static func verifierVolcengineCredentialsMappings() throws {
        try coreExpect(
            ProviderConnectionVerifier.verifyVolcengineCredentials(
                accessKey: "AKLTfixture-ak",
                secretKey: "fixture-secret-key-0123456789"
            ) == .ok,
            "合理 AK/SK 必须 ok"
        )
        let cases: [(String, String)] = [
            ("", "fixture-secret-key-0123456789"),
            ("AKLTfixture-ak", ""),
            ("AK with space", "fixture-secret-key-0123456789"),
            ("short", "fixture-secret-key-0123456789"),
        ]
        for (ak, sk) in cases {
            guard case .failed = ProviderConnectionVerifier
                .verifyVolcengineCredentials(accessKey: ak, secretKey: sk) else {
                throw CoreTestFailure.expectation(
                    "AK=\(ak) SK=\(sk) 必须 failed"
                )
            }
        }
    }

    static func verifierZhipuCredentialsMappings() throws {
        try coreExpect(
            ProviderConnectionVerifier.verifyZhipuCredentials(
                apiKey: "id.secret",
                baseURL: "https://open.bigmodel.cn/api/paas/v4"
            ) == .ok,
            "合理 api_key/国内站 base_url 必须 ok"
        )
        try coreExpect(
            ProviderConnectionVerifier.verifyZhipuCredentials(
                apiKey: "id.secret",
                baseURL: "https://api.z.ai/api/paas/v4"
            ) == .ok,
            "国外站 base_url 必须 ok"
        )
        let cases: [(String, String)] = [
            ("", "https://open.bigmodel.cn/api/paas/v4"),
            ("id.secret", ""),
            ("no dot key", "https://open.bigmodel.cn/api/paas/v4"),
            ("id.secret", "https://example.com/api/paas/v4"),
        ]
        for (key, base) in cases {
            guard case .failed = ProviderConnectionVerifier
                .verifyZhipuCredentials(apiKey: key, baseURL: base) else {
                throw CoreTestFailure.expectation(
                    "key=\(key) base=\(base) 必须 failed"
                )
            }
        }
    }

    // MARK: - StoredCredentialParser

    /// 解析 ProviderAccountStore 的 credentialJSON, 覆盖裸 key / AK-SK / 智谱
    /// 以及 OAuth 形态返回 nil 与非法输入的各种边界.
    static func storedCredentialParserMappings() throws {
        // Kimi / DeepSeek: 裸 key 字符串
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .kimi, credentialJSON: "  sk-abc123  "
            ) == .apiKey("sk-abc123"),
            "Kimi 裸 key 应去空白回传 apiKey"
        )
        try coreExpect(
            StoredCredentialParser.parse(provider: .deepseek, credentialJSON: "sk-xyz")
                == .apiKey("sk-xyz"),
            "DeepSeek 裸 key 应回传 apiKey"
        )
        try coreExpect(
            StoredCredentialParser.parse(provider: .kimi, credentialJSON: "   ")
                == nil,
            "空 key 应返回 nil"
        )

        // 火山引擎: {"accessKey","secretKey"}
        let volcJSON = """
        {"accessKey":"AKIDxxxx","secretKey":"SECRETyyyy"}
        """
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .volcengine, credentialJSON: volcJSON
            ) == .akSk(accessKey: "AKIDxxxx", secretKey: "SECRETyyyy"),
            "火山 AK/SK JSON 应回传 akSk"
        )
        // 多余字段容忍
        let volcExtra = """
        {"accessKey":"AK","secretKey":"SK","region":"cn-north-1"}
        """
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .volcengine, credentialJSON: volcExtra
            ) == .akSk(accessKey: "AK", secretKey: "SK"),
            "火山 AK/SK 多余字段应容忍"
        )
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .volcengine, credentialJSON: "{\"secretKey\":\"SK\"}"
            ) == nil,
            "火山缺 accessKey 应返回 nil"
        )
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .volcengine, credentialJSON: "not json"
            ) == nil,
            "火山非法 JSON 应返回 nil"
        )

        // 智谱: {"api_key","base_url"}
        let zhipuJSON = """
        {"api_key":"id.secret","base_url":"https://open.bigmodel.cn/api/paas/v4"}
        """
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .zhipu, credentialJSON: zhipuJSON
            ) == .zhipu(apiKey: "id.secret", baseURL: "https://open.bigmodel.cn/api/paas/v4"),
            "Z.ai api_key/base_url 应回传 zhipu"
        )
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .zhipu, credentialJSON: "{\"api_key\":\"id.secret\"}"
            ) == nil,
            "Z.ai 缺 base_url 应返回 nil"
        )

        // OAuth 形态 (Claude / Grok / OpenCode): 重新验证走 Evaluator, 不解析
        let oauthJSON = """
        {"claudeAiOauth":{"accessToken":"t","refreshToken":"r"}}
        """
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .claude, credentialJSON: oauthJSON
            ) == nil,
            "Claude OAuth JSON 应返回 nil"
        )
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .opencodeGo, credentialJSON: "{\"auth\":\"x\",\"workspaceId\":\"wrk\"}"
            ) == nil,
            "OpenCode 凭证应返回 nil"
        )
    }

    // MARK: - AtomicJSONStore

    /// 备份滚动刷新: 每次 backupPrevious 写入都把备份刷成「本次写入前」的状态,
    /// 回滚还原的是上一次内容, 而不是 write-once 的陈旧快照.
    static func atomicStoreBackupRefreshesOnEachWrite() throws {
        let tempDir = makeTempDir("atomic-backup")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = AtomicJSONStore()
        let target = tempDir.appendingPathComponent("state.json")

        try store.write(Data("v1".utf8), to: target)
        try store.write(Data("v2".utf8), to: target, backupPrevious: true)
        let firstBackup = try String(
            contentsOf: store.backupURL(for: target), encoding: .utf8
        )
        try coreExpect(firstBackup == "v1", "首次备份备份的应是写入前的 v1")

        try store.write(Data("v3".utf8), to: target, backupPrevious: true)
        let refreshedBackup = try String(
            contentsOf: store.backupURL(for: target), encoding: .utf8
        )
        try coreExpect(refreshedBackup == "v2", "再次写入后备份应刷新为 v2 (滚动深度 1)")

        try coreExpect(store.rollback(target) == .rolledBack, "回滚应成功")
        let rolledBack = try String(contentsOf: target, encoding: .utf8)
        try coreExpect(rolledBack == "v2", "回滚应还原上一次写入前的 v2")
    }

    static func protectedFileCredentialStoreRoundTripAndPermissions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-file-cred-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("credentials.json")
        let accessController = KeychainAccessController(
            policy: KeychainAccessPolicy(
                configuration: KeychainAccessConfiguration(
                    bruceStoreConfigured: true
                )
            )
        )
        let store = ProtectedFileCredentialStore(
            fileURL: fileURL,
            accessController: accessController
        )

        // 1. 初次写入与读取
        try store.saveCredential("secret-v1", forAccount: "test:account")
        let loaded = try store.loadCredential(forAccount: "test:account")
        try coreExpect(loaded == "secret-v1", "文件凭据初次写入读取一致")

        // 2. 校验文件权限: 必须是 0600 (-rw-------)
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        if let permissions = attrs[.posixPermissions] as? NSNumber {
            try coreExpect(
                permissions.intValue == 0o600,
                "凭据文件 POSIX 权限必须为 0600, 实际为: \(String(permissions.intValue, radix: 8))"
            )
        }

        // 3. 覆盖写入
        try store.saveCredential("secret-v2", forAccount: "test:account")
        let reloaded = try store.loadCredential(forAccount: "test:account")
        try coreExpect(reloaded == "secret-v2", "文件凭据覆盖更新一致")

        // 4. 多账号并存
        try store.saveCredential("deepseek-key", forAccount: "deepseek:key")
        let accountCount = try store.configureKeychainAccess()
        try coreExpect(accountCount == 2, "应记录两个账号")

        // 5. 删除
        try store.deleteCredential(forAccount: "test:account")
        let deletedValue = try store.loadCredential(forAccount: "test:account")
        let remainingValue = try store.loadCredential(forAccount: "deepseek:key")
        try coreExpect(deletedValue == nil, "删除后读取应为 nil")
        try coreExpect(remainingValue == "deepseek-key", "其余账号未被影响")
    }

    /// C255: 读取 I/O 失败不得把完好的 credentials.json 当作损坏挪走。
    static func protectedFileCredentialStoreReadErrorKeepsFile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-file-cred-read-error-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("credentials.json")
        try Data(#"{"version":1,"credentials":{"a":"secret"}}"#.utf8).write(to: fileURL)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: fileURL.path
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        }

        let accessController = KeychainAccessController(
            policy: KeychainAccessPolicy(
                configuration: KeychainAccessConfiguration(bruceStoreConfigured: true)
            )
        )
        let store = ProtectedFileCredentialStore(
            fileURL: fileURL,
            accessController: accessController
        )

        var readFailed = false
        do {
            _ = try store.loadCredential(forAccount: "a")
        } catch let error as ProtectedFileCredentialStoreError {
            if case .readFailed = error {
                readFailed = true
            }
        }
        try coreExpect(readFailed, "瞬时 I/O 读取失败应报 readFailed, 而不是 corrupted")
        try coreExpect(
            FileManager.default.fileExists(atPath: fileURL.path),
            "读取失败不得挪走原凭据文件"
        )
        let corruptCopies = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            .filter { $0.contains("credentials.json.corrupt-") }
        try coreExpect(corruptCopies.isEmpty, "读取失败不得产生损坏现场副本: \(corruptCopies)")
    }

    /// C042: 损坏的凭据文件不得被静默折叠为空 payload.
    ///
    /// 缺陷形态 (修复前): loadPayloadLocked 用 try? 把损坏转为空 Payload,
    /// saveCredential 随即整体覆盖写 —— 其余全部凭据被抹除且无任何报错.
    static func protectedFileCredentialStoreCorruptionIsNotSilentlyErased() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-file-cred-corrupt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("credentials.json")
        let accessController = KeychainAccessController(
            policy: KeychainAccessPolicy(
                configuration: KeychainAccessConfiguration(bruceStoreConfigured: true)
            )
        )
        let store = ProtectedFileCredentialStore(
            fileURL: fileURL,
            accessController: accessController
        )

        // 1. 先建立两个真实账号
        try store.saveCredential("key-a", forAccount: "a:api-key")
        try store.saveCredential("key-b", forAccount: "b:api-key")

        // 2. 制造损坏 (非 JSON 字节; 不能用截断代替 —— pretty-printed 前若干字节
        //    如 `{"credentials":{` 恰是合法 JSON 且字段全有默认值, 会被正常解码为空载荷)
        try "{ this is not json".write(to: fileURL, atomically: true, encoding: .utf8)

        // 3. 保存新凭据必须失败 (不得静默清空)
        var saveThrew = false
        do {
            try store.saveCredential("key-c", forAccount: "c:api-key")
        } catch let error as ProtectedFileCredentialStoreError {
            saveThrew = true
            if case .corrupted(let backupPath) = error {
                try coreExpect(backupPath != nil, "损坏时必须保留现场副本路径")
            } else {
                try coreExpect(false, "损坏场景应报 corrupted, 实际: \(error)")
            }
        }
        try coreExpect(saveThrew, "损坏文件上保存必须抛错而非静默覆盖")

        // 4. 现场副本必须在位且保真 (含原始损坏字节), 可人工恢复
        let corruptBackups = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            .filter { $0.contains("credentials.json.corrupt-") }
        try coreExpect(corruptBackups.count == 1, "应保留 1 份损坏现场副本, 实际: \(corruptBackups)")
        let preservedPath = tempDir.appendingPathComponent(corruptBackups[0])
        let preservedBytes = try String(contentsOf: preservedPath, encoding: .utf8)
        try coreExpect(
            preservedBytes == "{ this is not json",
            "现场副本必须是原始损坏字节 (不得被改写): \(preservedBytes)"
        )

        // 5. 损坏文件已被移出主路径 -> 此刻 store 视为全新;
        //    关键安全性状: 原「未损坏时的真实凭据」未被空 payload 覆盖写抹除 ——
        //    证据是主路径上只剩备份与现场副本, 没有任何被截断/清空后的 credentials.json
        let mainPathState = FileManager.default.fileExists(atPath: fileURL.path)
        try coreExpect(mainPathState == false, "损坏文件应已被移出主路径, 不得残留可被覆盖写的半文件")

        // 6. 从全新状态恢复可用 (自愈路径)
        try store.saveCredential("key-d", forAccount: "d:api-key")
        let healed = try store.loadCredential(forAccount: "d:api-key")
        try coreExpect(healed == "key-d", "损坏现场移出后应可正常写入读取")
    }

    /// C042: 写入加固 —— 目录 0700 / 文件 0600 / 备份可解码 / 无临时文件残留.
    static func protectedFileCredentialStoreWriteHardening() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-file-cred-hard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nestedDir = tempDir.appendingPathComponent("nested/deeper")
        let fileURL = nestedDir.appendingPathComponent("credentials.json")
        let accessController = KeychainAccessController(
            policy: KeychainAccessPolicy(
                configuration: KeychainAccessConfiguration(bruceStoreConfigured: true)
            )
        )
        let store = ProtectedFileCredentialStore(
            fileURL: fileURL,
            accessController: accessController
        )

        // 目录不存在时按 0700 创建
        try store.saveCredential("v1", forAccount: "x:key")
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: nestedDir.path)
        if let permissions = dirAttrs[.posixPermissions] as? NSNumber {
            try coreExpect(
                permissions.intValue == 0o700,
                "凭据父目录权限必须为 0700, 实际: \(String(permissions.intValue, radix: 8))"
            )
        }

        // 覆盖写后: 文件 0600 + 备份可解码 + 读取为最新值 + 无临时文件残留
        try store.saveCredential("v2", forAccount: "x:key")
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        if let permissions = fileAttrs[.posixPermissions] as? NSNumber {
            try coreExpect(permissions.intValue == 0o600, "凭据文件权限必须为 0600")
        }
        let backupURL = nestedDir.appendingPathComponent("credentials.json.bak")
        let backupData = try Data(contentsOf: backupURL)
        _ = try JSONSerialization.jsonObject(with: backupData)
        let live = try store.loadCredential(forAccount: "x:key")
        try coreExpect(live == "v2", "覆盖写后读取应为最新值")

        let leftovers = try FileManager.default.contentsOfDirectory(atPath: nestedDir.path)
            .filter { $0.hasSuffix(".tmp") }
        try coreExpect(leftovers.isEmpty, "写入完成后不应残留临时文件: \(leftovers)")
    }

    /// C173: 删除凭据后被删的值不得留在 `.bak` 里; 覆盖写仍备份上一版.
    ///
    /// 缺陷形态 (修复前): 删除写入前把含被删账号的上一版复制为 `.bak`,
    /// 被删密钥一直留在磁盘上直到下一次写入.
    static func protectedFileCredentialStoreDeleteLeavesNoBackupResidue() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-file-cred-delete-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("credentials.json")
        let backupURL = tempDir.appendingPathComponent("credentials.json.bak")
        let store = ProtectedFileCredentialStore(
            fileURL: fileURL,
            accessController: KeychainAccessController(
                policy: KeychainAccessPolicy(
                    configuration: KeychainAccessConfiguration(bruceStoreConfigured: true)
                )
            )
        )
        func credentials(at url: URL) throws -> [String: String] {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            return ((object as? [String: Any])?["credentials"] as? [String: String]) ?? [:]
        }

        try store.saveCredential("secret-a", forAccount: "a:api-key")
        try store.saveCredential("secret-b", forAccount: "b:api-key")
        try store.deleteCredential(forAccount: "a:api-key")

        for url in [fileURL, backupURL] {
            let bytes = try String(contentsOf: url, encoding: .utf8)
            let remaining = try credentials(at: url)
            try coreExpect(!bytes.contains("secret-a"), "\(url.lastPathComponent) 不得残留被删凭据")
            try coreExpect(remaining == ["b:api-key": "secret-b"], "\(url.lastPathComponent) 应只剩其余账号")
        }
        let backupAttrs = try FileManager.default.attributesOfItem(atPath: backupURL.path)
        if let permissions = backupAttrs[.posixPermissions] as? NSNumber {
            try coreExpect(permissions.intValue == 0o600, "删除后重建的备份权限必须为 0600")
        }

        // 覆盖写保留上一版备份语义
        try store.saveCredential("secret-b2", forAccount: "b:api-key")
        let previous = try credentials(at: backupURL)
        let live = try store.loadCredential(forAccount: "b:api-key")
        try coreExpect(previous == ["b:api-key": "secret-b"], "覆盖写后 .bak 应为上一版")
        try coreExpect(live == "secret-b2", "读取应为最新值")

        // 删除最后一个账号: 主文件与备份都只剩空凭据表
        try store.deleteCredential(forAccount: "b:api-key")
        for url in [fileURL, backupURL] {
            let bytes = try String(contentsOf: url, encoding: .utf8)
            let remaining = try credentials(at: url)
            try coreExpect(!bytes.contains("secret-b"), "\(url.lastPathComponent) 不得残留最后一个被删账号的任何版本")
            try coreExpect(remaining.isEmpty, "\(url.lastPathComponent) 应为空凭据表")
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            .filter { $0.hasSuffix(".tmp") }
        try coreExpect(leftovers.isEmpty, "删除完成后不应残留临时文件: \(leftovers)")
    }

    /// C173: 损坏现场副本只保留最近一份 (更早的副本同样含明文凭据).
    static func protectedFileCredentialStoreKeepsOnlyLatestCorruptCopy() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-file-cred-corrupt-prune-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("credentials.json")
        let store = ProtectedFileCredentialStore(
            fileURL: fileURL,
            accessController: KeychainAccessController(
                policy: KeychainAccessPolicy(
                    configuration: KeychainAccessConfiguration(bruceStoreConfigured: true)
                )
            )
        )
        // 更早一次损坏留下的副本 (时间戳不同, 不会与本次同名) 与无关文件
        let staleCopy = tempDir.appendingPathComponent("credentials.json.corrupt-2026-01-01T00-00-00Z")
        try "{ stale corrupt".write(to: staleCopy, atomically: true, encoding: .utf8)
        let unrelated = tempDir.appendingPathComponent("other.json.corrupt-2026-01-01T00-00-00Z")
        try "keep".write(to: unrelated, atomically: true, encoding: .utf8)

        try store.saveCredential("key-a", forAccount: "a:api-key")
        try store.saveCredential("key-b", forAccount: "b:api-key")
        try "{ latest corrupt".write(to: fileURL, atomically: true, encoding: .utf8)

        var reported: String?
        do {
            _ = try store.loadCredential(forAccount: "a:api-key")
        } catch ProtectedFileCredentialStoreError.corrupted(let backupPath) {
            reported = backupPath
        }
        try coreExpect(reported != nil, "损坏时仍须抛 corrupted 并报告现场副本路径")

        let copies = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            .filter { $0.hasPrefix("credentials.json.corrupt-") }
        try coreExpect(copies.count == 1, "只应保留 1 份损坏现场副本, 实际: \(copies)")
        let kept = tempDir.appendingPathComponent(copies[0])
        try coreExpect(kept.path == reported, "保留的应是本次报告的副本")
        let keptBytes = try String(contentsOf: kept, encoding: .utf8)
        try coreExpect(keptBytes == "{ latest corrupt", "保留的副本必须是最近一次的原始损坏字节")
        try coreExpect(FileManager.default.fileExists(atPath: unrelated.path), "其他文件的副本不受影响")
        try coreExpect(
            FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("credentials.json.bak").path),
            "上一版备份不受损坏副本清理影响"
        )
    }
}
