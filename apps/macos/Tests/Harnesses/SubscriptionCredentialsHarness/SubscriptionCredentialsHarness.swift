import BruceTestSupport
import Foundation
import BruceOnboardingCore
@testable import BruceAppCore

private enum CredentialsTestFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

private func credentialsExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw CredentialsTestFailure.expectation(message)
    }
}

/// 订阅凭证注入链路测试 (Phase 5) + CredentialUpdateCoordinator (Task 3):
/// OnboardingRunInputProvider 对 claude/grok 的凭证注入语义.
/// - 应用持有 claude:oauth/grok:oauth 时注入 claudeOAuth/grokOAuth
/// - 无应用凭证且外部来源未允许时仅保留 providerMeta, Collector 不回退主机凭证
/// - 禁用 provider 时两者皆无
/// - Coordinator: codex / 未知账号跳过; 成功写回可加载
@MainActor
struct SubscriptionCredentialsHarness {
    static func main() async throws {
        try await claudeInjectedWhenCredentialPresent()
        try await grokInjectedWhenCredentialPresent()
        try await claudeFollowDoesNotRequireWhitelist()
        try await allowedClaudeSourceIsInjectedIntoQuotaAccounts()
        try await disallowedGrokSourceDoesNotInvokeExternalReader()
        try await claudeFallbackToMetaWhenNoCredential()
        try await grokFallbackToMetaWhenNoCredential()
        try await noInjectionWhenProviderDisabled()
        try await nonCredentialProvidersUnaffected()
        try await quotaPolicyMapsToCollectorContext()
        try coordinatorSkipsCodexWithoutSave()
        try coordinatorSkipsKimiRotation()
        try coordinatorSkipsBadShapeAndUnknownProvider()
        try providerAccountStoreAddRemoveAndIndex()
        try providerAccountStoreDuplicateRejected()
        try providerAccountStoreUpdateAuthorizationState()
        try providerAccountStoreHasConnectedAndCount()
        try providerAccountStoreLegacyKeyMigration()
        try providerAccountStoreMigrationSkipsWithExistingIndex()
        try providerAccountStoreCleanupAfterMigration()
        try coordinatorRotationMultiAccountWritesPerAccountRecord()
        try coordinatorRotationMultiAccountUnknownAccountSkips()
        try providerAccountSummariesExposeNonSensitiveInfo()
        try providerAccountStoreRemoveLastAccountKeepsEmptyIndex()
        try providerAccountStoreUpsertUpdatesExisting()
        try providerAccountStoreWriteThenConnected()
        try await opencodeGoInjectedWhenCredentialPresent()
        try await opencodeGoNotInjectedWithoutCredential()
        try coordinatorRotationOpenCodeGo()
        try await zhipuInjectedWhenCredentialPresent()
        try await zhipuNotInjectedWithoutCredential()
        try await clineInjectedWhenCredentialPresent()
        try await clineNotInjectedWithoutCredential()
        try await ollamaInjectedWhenCredentialPresent()
        try await stepfunInjectsAPIKeyAndSkipsLegacy()
        try await grokBotInjectsOAuthTokensAndSkipsLegacyT39()
        try await grokBotNotInjectedWhenDisabledOrInvalid()
        try coordinatorRotationGrokBot()
        try providerAccountStoreCorruptedIndexFailsClosed()
        try providerAccountStoreCorruptedRecordFailsClosed()
        try enabledQuotaProvidersFollowEnabledFlag()
        try await scopedInputCarriesOnlyLiveContractFields()
        try await scopedRunInputForGrokBotCarriesOAuthCredentials()
        try await codebuddyLocalInjectionFromSandboxFile()
        try await codebuddyMissingOrLoggedOutNotInjected()
        try await codebuddyDoesNotWriteTokenIntoCredentialsFile()
        print("Subscription credentials tests passed: 46")
    }

    /// C278: StepFun 注入新 API Key 形状, 跳过旧网页登录令牌记录 (fail-closed).
    private static func stepfunInjectsAPIKeyAndSkipsLegacy() async throws {
        let (provider, store, _) = try makeProvider(
            enabled: [.stepfun],
            credentials: [:]
        )
        let accounts = ProviderAccountStore(provider: .stepfun, credentialStore: store)
        _ = try accounts.addAccount(
            accountID: "step-new",
            displayName: "StepFun · 账号 1",
            credentialJSON: StepFunCredential.encode(apiKey: "sk-stepfun-fixture")
        )
        _ = try accounts.addAccount(
            accountID: "step-old",
            displayName: "StepFun · 旧 1",
            credentialJSON: "old-oasis-token"
        )
        _ = try accounts.addAccount(
            accountID: "step-old-json",
            displayName: "StepFun (国际) · 旧 2",
            credentialJSON: #"{"token":"old","site":"global","is_global":true}"#
        )
        let input = try await provider.runInput(for: .agentUsage)
        guard case .object(let injected)? = input.credentials["stepfunQuotaAccounts"],
              case .object(let payload)? = injected["step-new"] else {
            throw CredentialsTestFailure.expectation(
                "StepFun 新 API Key 账号应注入 stepfunQuotaAccounts: \(input.credentials.keys.sorted())"
            )
        }
        try credentialsExpect(
            payload["api_key"] == .string("sk-stepfun-fixture")
                && payload["display_name"] == .string("StepFun · 账号 1")
                && payload["token"] == nil
                && payload["site"] == nil
                && payload["is_global"] == nil,
            "StepFun 注入形状应为 {display_name, api_key}: \(payload)"
        )
        try credentialsExpect(
            injected["step-old"] == nil && injected["step-old-json"] == nil,
            "旧网页登录令牌记录不得注入: \(injected.keys.sorted())"
        )
    }

    /// C123 / T39: 定向刷新输入携带 capabilities (= externalQuotas) 与 home (供本地客户端
    /// 状态定位数据目录), 不携带 localSessions / days / 已退役字段.
    private static func scopedInputCarriesOnlyLiveContractFields() async throws {
        let goJSON = #"{"apiKey":"oc_sk_fixture","workspaceId":"wrk_01"}"#
        let (provider, _, _) = try makeProvider(
            enabled: [.opencodeGo],
            credentials: [SubscriptionCredentialAccount.opencodeGoOAuth: goJSON]
        )
        let input = try await provider.scopedRunInput(
            for: .agentUsage,
            providers: [.opencodeGo]
        )
        try credentialsExpect(
            input.context.keys.sorted() == ["capabilities", "home"],
            "定向输入 context 只含 capabilities 与 home: \(input.context.keys.sorted())"
        )
        try credentialsExpect(
            input.context["capabilities"] == .array([.string("externalQuotas")]),
            "定向刷新只授予 externalQuotas"
        )
        try credentialsExpect(
            input.credentials["opencodeGoQuotaAccounts"] != nil,
            "目标凭证应注入"
        )
    }

    private static func makeGrokBotFixtureJWT(sub: String, exp: Int64) -> String {
        let header = GrokBotPKCEFlow.base64URLNoPadding(Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8))
        let payload = GrokBotPKCEFlow.base64URLNoPadding(
            try! JSONSerialization.data(
                withJSONObject: ["sub": sub, "exp": exp],
                options: [.sortedKeys]
            )
        )
        return "\(header).\(payload).fixture-sig"
    }

    /// T40: Grok Bot 定向刷新注入独立 OAuth 令牌 (access_token / refresh_token / expiry), 不含 data_dir.
    private static func scopedRunInputForGrokBotCarriesOAuthCredentials() async throws {
        let customHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("grok-bot-scoped-\(UUID().uuidString)", isDirectory: true)
        let (provider, store, _) = try makeProvider(
            enabled: [.grokBot],
            credentials: [:],
            homeURL: customHome
        )
        let accounts = ProviderAccountStore(provider: .grokBot, credentialStore: store)
        let accountKey = GrokBotAccountIdentity.accountKey(for: "grok|user_01")
        let jwt = makeGrokBotFixtureJWT(sub: "grok|user_01", exp: 1_801_235_861)
        let credJSON = GrokBotAccountIdentity.encodeStoredOAuth(
            accessToken: jwt,
            refreshToken: "fixture-rt",
            expiry: 1_801_235_861
        )!
        _ = try accounts.addAccount(
            accountID: accountKey,
            displayName: "Grok Bot · 账号 1",
            credentialJSON: credJSON
        )
        let input = try await provider.scopedRunInput(
            for: .agentUsage,
            providers: [.grokBot]
        )
        try credentialsExpect(
            input.context["home"] == .string(customHome.path),
            "Grok Bot 定向刷新仍携带 home: \(String(describing: input.context["home"]))"
        )
        try credentialsExpect(
            input.context["capabilities"] == .array([.string("externalQuotas")]),
            "Grok Bot 定向刷新只授予 externalQuotas"
        )
        guard case .object(let injected)? = input.credentials["grokBotQuotaAccounts"],
              case .object(let payload)? = injected[accountKey] else {
            throw CredentialsTestFailure.expectation(
                "Grok Bot 定向刷新未注入 grokBotQuotaAccounts: \(input.credentials.keys.sorted())"
            )
        }
        try credentialsExpect(
            payload["access_token"] == .string(jwt)
                && payload["refresh_token"] == .string("fixture-rt")
                && payload["expiry"] == .string("1801235861")
                && payload["data_dir"] == nil,
            "定向刷新应只透传 OAuth 令牌与 display_name 且不含 data_dir"
        )
    }

    /// C120: 额度策略的启用集合与凭证装配同一判据 (enabled == true), 停用条目不计入.
    private static func enabledQuotaProvidersFollowEnabledFlag() throws {
        let (provider, _, configStore) = try makeProvider(
            enabled: [.claude, .kimi],
            credentials: [:]
        )
        guard var config = configStore.load() else {
            throw CredentialsTestFailure.expectation("配置应可读")
        }
        var disabled = SubscriptionProviderConfiguration()
        disabled.enabled = false
        config.subscriptionProviders[SubscriptionProviderID.deepseek.rawValue] = disabled
        try configStore.save(config)
        try credentialsExpect(
            provider.enabledQuotaProviders(for: .agentUsage) == [.claude, .kimi],
            "启用集合应只含 enabled 条目"
        )
    }

    // MARK: - T66 CodeBuddy 本机登录态零配置跟随

    private static func writeCodeBuddyCredential(
        homeURL: URL,
        accessToken: String,
        uid: String = "uid-fixture",
        domain: String = "www.codebuddy.cn",
        accessExpiresAt: Int = 4_102_444_800_000,
        refreshExpiresAt: String = "2099-01-01T00:00:00Z"
    ) throws {
        let authURL = CodeBuddyLocalCredentialProbe.authFileURL(homeURL: homeURL)
        try FileManager.default.createDirectory(
            at: authURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let json = """
        {
          "auth": {
            "accessToken": "\(accessToken)",
            "domain": "\(domain)",
            "expiresAt": \(accessExpiresAt),
            "refreshExpiresAt": "\(refreshExpiresAt)",
            "refreshToken": "cb-secret-refresh-must-not-leak",
            "email": "private@example.test"
          },
          "account": {
            "uid": "\(uid)",
            "enterpriseId": "ent-fixture",
            "nickname": "secret-nickname"
          }
        }
        """
        try Data(json.utf8).write(to: authURL)
    }

    /// T66: 每轮现读沙箱凭据文件并注入 codebuddyQuotaAccounts (固定账号键 codebuddy-cli),
    /// 只含规则 23 字段; 第二轮回读新文件值.
    private static func codebuddyLocalInjectionFromSandboxFile() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("codebuddy-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try writeCodeBuddyCredential(homeURL: home, accessToken: "cb-token-round-1")

        let (provider, store, _) = try makeProvider(
            enabled: [.codebuddy],
            credentials: [:],
            homeURL: home
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let accounts)? = credentials["codebuddyQuotaAccounts"],
              Set(accounts.keys) == ["codebuddy-cli"],
              case .object(let payload)? = accounts["codebuddy-cli"] else {
            throw CredentialsTestFailure.expectation(
                "CodeBuddy 注入形状错误: \(credentials.keys.sorted())"
            )
        }
        try credentialsExpect(
            payload["access_token"] == .string("cb-token-round-1")
                && payload["uid"] == .string("uid-fixture")
                && payload["domain"] == .string("www.codebuddy.cn")
                && payload["display_name"] == .string("CodeBuddy")
                && payload["enterprise_id"] == .string("ent-fixture")
                && payload["access_expires_at"] != nil
                && payload["refresh_expires_at"] != nil,
            "CodeBuddy 注入字段不全: \(payload.keys.sorted())"
        )
        let allowed: Set<String> = [
            "display_name", "access_token", "uid", "domain",
            "access_expires_at", "refresh_expires_at", "enterprise_id",
        ]
        try credentialsExpect(
            Set(payload.keys).isSubset(of: allowed),
            "CodeBuddy 注入出现规则 23 以外字段: \(payload.keys.sorted())"
        )
        let payloadText = String(describing: payload)
        try credentialsExpect(
            !payloadText.contains("cb-secret-refresh") && !payloadText.contains("private@example.test")
                && !payloadText.contains("secret-nickname"),
            "规则 23 以外字段进入 Bridge 注入载荷"
        )
        let storedIndex = try store.loadCredential(forAccount: ProviderAccountKeys.indexKey(for: .codebuddy))
        try credentialsExpect(
            storedIndex == nil,
            "CodeBuddy 令牌不得写入 Bruce 凭据文件索引"
        )

        // 每轮现读: 文件变化后下一轮立即使用新令牌
        try writeCodeBuddyCredential(homeURL: home, accessToken: "cb-token-round-2")
        let (_, secondCredentials) = try await runInput(provider)
        guard case .object(let secondAccounts)? = secondCredentials["codebuddyQuotaAccounts"],
              case .object(let secondPayload)? = secondAccounts["codebuddy-cli"] else {
            throw CredentialsTestFailure.expectation("CodeBuddy 第二轮未注入")
        }
        try credentialsExpect(
            secondPayload["access_token"] == .string("cb-token-round-2"),
            "CodeBuddy 未每轮现读凭据文件"
        )

        // 定向刷新同样注入目标凭据
        let scoped = try await provider.scopedRunInput(
            for: .agentUsage,
            providers: [.codebuddy]
        )
        guard case .object(let scopedAccounts)? = scoped.credentials["codebuddyQuotaAccounts"],
              case .object(let scopedPayload)? = scopedAccounts["codebuddy-cli"] else {
            throw CredentialsTestFailure.expectation("CodeBuddy 定向刷新未注入")
        }
        try credentialsExpect(
            scopedPayload["access_token"] == .string("cb-token-round-2")
                && scoped.context["capabilities"] == .array([.string("externalQuotas")]),
            "CodeBuddy 定向刷新载荷或能力错误"
        )
    }

    /// T66: 文件缺失 / 登出标记 / 损坏 JSON 不注入凭据.
    private static func codebuddyMissingOrLoggedOutNotInjected() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("codebuddy-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let (provider, _, _) = try makeProvider(
            enabled: [.codebuddy],
            credentials: [:],
            homeURL: home
        )
        let (_, missingCredentials) = try await runInput(provider)
        try credentialsExpect(
            missingCredentials["codebuddyQuotaAccounts"] == nil,
            "文件缺失不应注入 codebuddyQuotaAccounts"
        )

        // 凭据文件存在但带登出标记 → 未登录, 不注入
        try writeCodeBuddyCredential(homeURL: home, accessToken: "cb-token-logged-out")
        let marker = CodeBuddyLocalCredentialProbe.logoutMarkerURL(homeURL: home)
        try Data().write(to: marker)
        let (_, loggedOutCredentials) = try await runInput(provider)
        try credentialsExpect(
            loggedOutCredentials["codebuddyQuotaAccounts"] == nil,
            "登出标记存在时不得注入 codebuddyQuotaAccounts"
        )
        try FileManager.default.removeItem(at: marker)

        // 损坏 JSON → 不注入
        try Data("{broken".utf8).write(
            to: CodeBuddyLocalCredentialProbe.authFileURL(homeURL: home)
        )
        let (_, malformedCredentials) = try await runInput(provider)
        try credentialsExpect(
            malformedCredentials["codebuddyQuotaAccounts"] == nil,
            "损坏凭据文件不得注入"
        )
    }

    /// T66 验收: 运行后 Bruce credentials.json 与配置文件均不含 CodeBuddy 令牌,
    /// 凭据文件字节内容不被改动.
    private static func codebuddyDoesNotWriteTokenIntoCredentialsFile() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codebuddy-persist-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        let configDirectory = root.appendingPathComponent("config", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let token = "cb-secret-token-persist-fixture"
        try writeCodeBuddyCredential(homeURL: home, accessToken: token)

        let configuration = KeychainAccessConfiguration(bruceStoreConfigured: true)
        let controller = KeychainAccessController(
            policy: KeychainAccessPolicy(configuration: configuration)
        )
        let credentialsURL = root.appendingPathComponent("credentials.json")
        let store = ProtectedFileCredentialStore(
            fileURL: credentialsURL,
            accessController: controller
        )
        try store.saveCredential(
            "kimi-fixture-key",
            forAccount: SubscriptionCredentialAccount.kimiAPIKey,
            intent: .automatic
        )
        let beforeCredentialsFile = try Data(contentsOf: credentialsURL)

        let configStore = try OnboardingConfigurationStore(configDirectory: configDirectory)
        var config = OnboardingConfiguration()
        config.consentVersion = 1
        config.keychainAccess = configuration
        config.subscriptionProviders[SubscriptionProviderID.codebuddy.rawValue] =
            SubscriptionProviderConfiguration(enabled: true)
        try configStore.save(config)

        let provider = OnboardingRunInputProvider(
            configStore: configStore,
            credentialStore: store,
            keychainAccessController: controller,
            homeURL: home
        )
        let input = try await provider.runInput(for: .agentUsage)
        guard case .object(let accounts)? = input.credentials["codebuddyQuotaAccounts"],
              case .object(let payload)? = accounts["codebuddy-cli"] else {
            throw CredentialsTestFailure.expectation("CodeBuddy 注入缺失")
        }
        try credentialsExpect(payload["access_token"] == .string(token), "Bridge 注入令牌错误")

        let afterCredentialsFile = try Data(contentsOf: credentialsURL)
        try credentialsExpect(
            afterCredentialsFile == beforeCredentialsFile,
            "运行后 Bruce credentials.json 被改动"
        )
        let credentialsText = String(decoding: afterCredentialsFile, as: UTF8.self)
        try credentialsExpect(!credentialsText.contains(token), "Bruce credentials.json 含 CodeBuddy 令牌")
        let storedRecord = try store.loadCredential(
            forAccount: ProviderAccountKeys.recordKey(for: .codebuddy, accountID: "codebuddy-cli"),
            intent: .automatic
        )
        try credentialsExpect(
            storedRecord == nil,
            "CodeBuddy 令牌被写入 Bruce 账号记录"
        )
        let configFiles = try FileManager.default.contentsOfDirectory(atPath: configDirectory.path)
        for file in configFiles {
            let data = try Data(contentsOf: configDirectory.appendingPathComponent(file))
            let text = String(decoding: data, as: UTF8.self)
            try credentialsExpect(
                !text.contains(token),
                "Bruce 配置文件 \(file) 含 CodeBuddy 令牌"
            )
        }
    }

    /// 构造 OnboardingRunInputProvider: 配置 claude 启用 + Keychain 持有 claude:oauth.
    private static func makeProvider(
        enabled: [SubscriptionProviderID],
        credentials: [String: String],
        externalSources: Set<KeychainExternalSource> = [],
        externalCredentialReader: ExternalCredentialReader? = nil,
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> (OnboardingRunInputProvider, InMemoryCredentialStore, OnboardingConfigurationStore) {
        let store = InMemoryCredentialStore()
        for (account, value) in credentials {
            try store.saveCredential(value, forAccount: account)
        }
        let configStore = try OnboardingConfigurationStore(
            configDirectory: FileManager.default.temporaryDirectory
                .appendingPathComponent("cred-harness-\(UUID().uuidString)", isDirectory: true)
        )
        var config = OnboardingConfiguration()
        config.consentVersion = 1
        config.keychainAccess = KeychainAccessConfiguration(
            bruceStoreConfigured: true,
            externalSources: externalSources
        )
        for id in enabled {
            var entry = SubscriptionProviderConfiguration()
            entry.enabled = true
            config.subscriptionProviders[id.rawValue] = entry
        }
        try configStore.save(config)
        let accessController = KeychainAccessController(
            policy: KeychainAccessPolicy(configuration: config.keychainAccess)
        )
        let provider = OnboardingRunInputProvider(
            configStore: configStore,
            credentialStore: store,
            keychainAccessController: accessController,
            externalCredentialReader: externalCredentialReader,
            homeURL: homeURL
        )
        return (provider, store, configStore)
    }

    /// 执行 agentUsageInput, 返回 (context, credentials).
    private static func runInput(
        _ provider: OnboardingRunInputProvider
    ) async throws -> ([String: JSONValue], [String: JSONValue]) {
        let input = try await provider.runInput(for: .agentUsage)
        return (input.context, input.credentials)
    }

    /// C059: Claude 零配置跟随 — 读取器调用与注入不再要求 externalSources 白名单
    /// (门禁下沉到 reader 内部: Keychain 尝试保留白名单, 家目录凭证文件回退无门禁;
    /// InMemory 读取器不区分两路, 断言整体跟随行为)。
    private static func claudeFollowDoesNotRequireWhitelist() async throws {
        let reader = InMemoryExternalCredentialReader(values: [
            .claudeCLI: #"{"claudeAiOauth":{"accessToken":"external"}}"#
        ])
        let (provider, _, _) = try makeProvider(
            enabled: [.claude],
            credentials: [:],
            externalCredentialReader: reader
        )
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            reader.requestedSources() == [.claudeCLI],
            "Claude 零配置跟随应调用一次读取器 (文件回退无门禁)"
        )
        guard case .object(let accounts)? = credentials["claudeQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation(
                "Claude 零配置跟随未注入 quota account"
            )
        }
        try credentialsExpect(accounts["claude-cli"] != nil, "Claude CLI account 缺失")
    }

    private static func allowedClaudeSourceIsInjectedIntoQuotaAccounts() async throws {
        let reader = InMemoryExternalCredentialReader(values: [
            .claudeCLI: #"{"claudeAiOauth":{"accessToken":"external"}}"#
        ])
        let (provider, _, _) = try makeProvider(
            enabled: [.claude],
            credentials: [:],
            externalSources: [.claudeCLI],
            externalCredentialReader: reader
        )
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            reader.requestedSources() == [.claudeCLI],
            "允许 Claude 外部来源时应调用一次读取器"
        )
        guard case .object(let accounts)? = credentials["claudeQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation(
                "允许 Claude 外部来源时未注入 quota account"
            )
        }
        try credentialsExpect(accounts["claude-cli"] != nil, "Claude CLI account 缺失")
    }

    private static func disallowedGrokSourceDoesNotInvokeExternalReader() async throws {
        let reader = InMemoryExternalCredentialReader(values: [
            .grokCLI: #"{"https://auth.x.ai::oidc":{"key":"external"}}"#
        ])
        let (provider, _, _) = try makeProvider(
            enabled: [.grok],
            credentials: [:],
            externalCredentialReader: reader
        )
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            reader.requestedSources().isEmpty,
            "未允许 Grok 外部来源时不得调用读取器"
        )
        try credentialsExpect(
            credentials["grokQuotaAccounts"] == nil,
            "未允许 Grok 外部来源时不得注入账号"
        )
    }

    private static func claudeInjectedWhenCredentialPresent() async throws {
        let claudeJSON = #"{"claudeAiOauth":{"accessToken":"tok"}}"#
        let (provider, _, _) = try makeProvider(
            enabled: [.claude],
            credentials: [SubscriptionCredentialAccount.claudeOAuth: claudeJSON]
        )
        let (_, credentials) = try await runInput(provider)
        // 多账号注入格式: claudeQuotaAccounts 字典
        guard case .object(let accounts)? = credentials["claudeQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation("claudeQuotaAccounts 未注入: \(credentials.keys.sorted())")
        }
        try credentialsExpect(accounts.count == 1, "claude 应有 1 个账号")
        guard case .object(let payload)? = accounts.values.first,
              case .object(let oauth)? = payload["oauth"] else {
            throw CredentialsTestFailure.expectation("claude oauth 结构不符")
        }
        try credentialsExpect(
            oauth["claudeAiOauth"] != nil,
            "claudeQuotaAccounts 应包含 claudeAiOauth 节点"
        )
        guard case .object(let meta)? = credentials["providerMeta"],
              case .object(let claudeMeta)? = meta["claude"] else {
            throw CredentialsTestFailure.expectation("providerMeta.claude 缺失")
        }
        try credentialsExpect(
            claudeMeta["enabled"] != nil,
            "providerMeta.claude.enabled 应保留"
        )
    }

    private static func grokInjectedWhenCredentialPresent() async throws {
        let grokJSON = #"{"https://auth.x.ai::injected":{"key":"gk"}}"#
        let (provider, _, _) = try makeProvider(
            enabled: [.grok],
            credentials: [SubscriptionCredentialAccount.grokOAuth: grokJSON]
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let accounts)? = credentials["grokQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation("grokQuotaAccounts 未注入: \(credentials.keys.sorted())")
        }
        try credentialsExpect(accounts.count == 1, "grok 应有 1 个账号")
        guard case .object(let payload)? = accounts.values.first,
              case .object(let oauth)? = payload["oauth"] else {
            throw CredentialsTestFailure.expectation("grok oauth 结构不符")
        }
        try credentialsExpect(
            oauth["https://auth.x.ai::injected"] != nil,
            "grokQuotaAccounts 应包含 scope 条目"
        )
    }

    private static func opencodeGoInjectedWhenCredentialPresent() async throws {
        let goJSON = #"{"apiKey":"oc_sk_fixture","workspaceId":"wrk_01"}"#
        let (provider, _, _) = try makeProvider(
            enabled: [.opencodeGo],
            credentials: [SubscriptionCredentialAccount.opencodeGoOAuth: goJSON]
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let accounts)? = credentials["opencodeGoQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation("opencodeGoQuotaAccounts 未注入: \(credentials.keys.sorted())")
        }
        try credentialsExpect(accounts.count == 1, "opencodeGo 应有 1 个账号")
        guard case .object(let payload)? = accounts.values.first,
              case .object(let oauth)? = payload["oauth"] else {
            throw CredentialsTestFailure.expectation("opencodeGo oauth 结构不符")
        }
        try credentialsExpect(
            oauth["apiKey"] != nil,
            "opencodeGoQuotaAccounts 应包含 apiKey (C204)"
        )
    }

    private static func opencodeGoNotInjectedWithoutCredential() async throws {
        let (provider, _, _) = try makeProvider(
            enabled: [.opencodeGo],
            credentials: [:]
        )
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            credentials["opencodeGoQuotaAccounts"] == nil,
            "无应用凭证时不应注入 opencodeGoQuotaAccounts"
        )
    }

    private static func zhipuInjectedWhenCredentialPresent() async throws {
        let (provider, _, _) = try makeProvider(
            enabled: [.zhipu],
            credentials: [
                SubscriptionCredentialAccount.zhipuAPIKey: "id.secret",
                SubscriptionCredentialAccount.zhipuBaseURL: "https://open.bigmodel.cn/api/paas/v4",
            ]
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let accounts)? = credentials["zhipuQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation("zhipuQuotaAccounts 未注入: \(credentials.keys.sorted())")
        }
        try credentialsExpect(accounts.count == 1, "zhipu 应有 1 个账号")
        guard case .object(let payload)? = accounts.values.first else {
            throw CredentialsTestFailure.expectation("zhipu 账号 payload 结构不符")
        }
        try credentialsExpect(
            payload["api_key"] != nil && payload["base_url"] != nil,
            "zhipuQuotaAccounts 应包含 api_key/base_url"
        )
        if case .string(let key)? = payload["api_key"] {
            try credentialsExpect(key == "id.secret", "api_key 应透传")
        } else {
            throw CredentialsTestFailure.expectation("api_key 应为字符串")
        }
        if case .string(let base)? = payload["base_url"] {
            try credentialsExpect(
                base == "https://open.bigmodel.cn/api/paas/v4",
                "base_url 应透传"
            )
        } else {
            throw CredentialsTestFailure.expectation("base_url 应为字符串")
        }
    }

    private static func zhipuNotInjectedWithoutCredential() async throws {
        let (provider, _, _) = try makeProvider(enabled: [.zhipu], credentials: [:])
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            credentials["zhipuQuotaAccounts"] == nil,
            "无凭证时不应注入 zhipuQuotaAccounts"
        )
    }

    /// Cline / ClinePass: 录入 API Key 后注入 clineQuotaAccounts (多账号形状).
    private static func clineInjectedWhenCredentialPresent() async throws {
        let clineKey = "cline-fixture-api-key-0001"
        let (provider, _, _) = try makeProvider(
            enabled: [.cline],
            credentials: [SubscriptionCredentialAccount.clineAPIKey: clineKey]
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let accounts)? = credentials["clineQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation(
                "clineQuotaAccounts 未注入: \(credentials.keys.sorted())"
            )
        }
        try credentialsExpect(accounts.count == 1, "cline 应有 1 个账号")
        guard case .object(let payload)? = accounts.values.first else {
            throw CredentialsTestFailure.expectation("cline 账号 payload 结构不符")
        }
        try credentialsExpect(
            payload["display_name"] != nil,
            "clineQuotaAccounts 应包含 display_name"
        )
        if case .string(let key)? = payload["api_key"] {
            try credentialsExpect(key == clineKey, "cline api_key 应透传")
        } else {
            throw CredentialsTestFailure.expectation("cline api_key 应为字符串")
        }
    }

    /// T41: Ollama 裸 key 账号注入 ollamaQuotaAccounts (多账号形状).
    private static func ollamaInjectedWhenCredentialPresent() async throws {
        let (provider, store, _) = try makeProvider(enabled: [.ollama], credentials: [:])
        let accounts = ProviderAccountStore(provider: .ollama, credentialStore: store)
        let accountID = ProviderAccountIDGenerator.ollamaAccountID(apiKey: "ollama-fixture-key")
        _ = try accounts.addAccount(
            accountID: accountID,
            displayName: "Ollama · 账号 1",
            credentialJSON: "ollama-fixture-key"
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let injected)? = credentials["ollamaQuotaAccounts"],
              case .object(let payload)? = injected[accountID] else {
            throw CredentialsTestFailure.expectation(
                "ollamaQuotaAccounts 未注入: \(credentials.keys.sorted())"
            )
        }
        try credentialsExpect(
            payload["display_name"] == .string("Ollama · 账号 1")
                && payload["api_key"] == .string("ollama-fixture-key"),
            "Ollama 注入形状应为 {display_name, api_key}: \(payload)"
        )
        try credentialsExpect(
            Set(payload.keys) == ["display_name", "api_key"],
            "Ollama 账号条目只允许 display_name/api_key: \(payload.keys.sorted())"
        )
    }

    private static func clineNotInjectedWithoutCredential() async throws {
        let (provider, _, _) = try makeProvider(enabled: [.cline], credentials: [:])
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            credentials["clineQuotaAccounts"] == nil,
            "无凭证时不应注入 clineQuotaAccounts"
        )
    }

    /// T40: Grok Bot 注入独立 OAuth 令牌 (账号键 = sha256(sub) 前 16 位), 跳过 T39 遗留纯账号字符串.
    private static func grokBotInjectsOAuthTokensAndSkipsLegacyT39() async throws {
        let (provider, store, _) = try makeProvider(enabled: [.grokBot], credentials: [:])
        let accounts = ProviderAccountStore(provider: .grokBot, credentialStore: store)
        let accountKey = GrokBotAccountIdentity.accountKey(for: "grok|user_01")
        let jwt = makeGrokBotFixtureJWT(sub: "grok|user_01", exp: 1_801_235_861)
        let credJSON = GrokBotAccountIdentity.encodeStoredOAuth(
            accessToken: jwt,
            refreshToken: "fixture-rt",
            expiry: 1_801_235_861
        )!
        _ = try accounts.addAccount(
            accountID: accountKey,
            displayName: "Grok Bot · 账号 1",
            credentialJSON: credJSON
        )
        _ = try accounts.addAccount(
            accountID: "1111111111111111",
            displayName: "Grok Bot · 旧绑定",
            credentialJSON: "grok|user_legacy"
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let injected)? = credentials["grokBotQuotaAccounts"],
              case .object(let payload)? = injected["f827599c055f9a8a"] else {
            throw CredentialsTestFailure.expectation(
                "grokBotQuotaAccounts 未按账号键注入: \(credentials.keys.sorted())"
            )
        }
        try credentialsExpect(accountKey == "f827599c055f9a8a", "账号键应与 Collector 锚点一致")
        try credentialsExpect(injected["1111111111111111"] == nil, "旧 T39 纯字符串绑定应被跳过 (fail-closed)")
        try credentialsExpect(
            payload["access_token"] == .string(jwt)
                && payload["refresh_token"] == .string("fixture-rt")
                && payload["expiry"] == .string("1801235861")
                && payload["display_name"] == .string("Grok Bot · 账号 1"),
            "应透传 OAuth 令牌与显示名"
        )
        try credentialsExpect(
            Set(payload.keys) == ["access_token", "refresh_token", "expiry", "display_name"],
            "Grok Bot 账号条目只允许 OAuth 白名单键: \(payload.keys.sorted())"
        )
    }

    private static func grokBotNotInjectedWhenDisabledOrInvalid() async throws {
        let jwt = makeGrokBotFixtureJWT(sub: "grok|user_01", exp: 1_801_235_861)
        let credJSON = GrokBotAccountIdentity.encodeStoredOAuth(
            accessToken: jwt,
            refreshToken: "fixture-rt",
            expiry: 1_801_235_861
        )!
        let (disabled, disabledStore, _) = try makeProvider(enabled: [], credentials: [:])
        _ = try ProviderAccountStore(provider: .grokBot, credentialStore: disabledStore)
            .addAccount(accountID: "f827599c055f9a8a", displayName: "Grok Bot", credentialJSON: credJSON)
        let (_, disabledCredentials) = try await runInput(disabled)
        try credentialsExpect(
            disabledCredentials["grokBotQuotaAccounts"] == nil,
            "停用时不应注入 grokBotQuotaAccounts"
        )

        let (invalid, invalidStore, _) = try makeProvider(enabled: [.grokBot], credentials: [:])
        _ = try ProviderAccountStore(provider: .grokBot, credentialStore: invalidStore)
            .addAccount(accountID: "0000000000000000", displayName: "Grok Bot", credentialJSON: "grok|legacy_only")
        let (_, invalidCredentials) = try await runInput(invalid)
        try credentialsExpect(
            invalidCredentials["grokBotQuotaAccounts"] == nil,
            "仅含旧 T39 绑定或非法凭证时不应注入"
        )
    }

    /// T40: Collector 发回 `provider: "grok-bot"` 轮换条目时，协调器必须归一为 `.grokBot` 并写回.
    private static func coordinatorRotationGrokBot() throws {
        let store = InMemoryCredentialStore()
        let accounts = ProviderAccountStore(provider: .grokBot, credentialStore: store)
        let accountKey = GrokBotAccountIdentity.accountKey(for: "grok|user_01")
        let oldJWT = makeGrokBotFixtureJWT(sub: "grok|user_01", exp: 1_796_000_000)
        let newJWT = makeGrokBotFixtureJWT(sub: "grok|user_01", exp: 1_806_000_000)
        let oldJSON = GrokBotAccountIdentity.encodeStoredOAuth(
            accessToken: oldJWT,
            refreshToken: "keep-rt",
            expiry: 1_796_000_000
        )!
        _ = try accounts.addAccount(
            accountID: accountKey,
            displayName: "Grok Bot · 主账号",
            credentialJSON: oldJSON
        )

        let coordinator = CredentialUpdateCoordinator(credentialStore: store)
        let applied = coordinator.apply(credentialUpdates: [
            .object([
                "provider": .string("grok-bot"),
                "accountId": .string(accountKey),
                "kind": .string("oauthTokens"),
                "operation": .string("replace"),
                "credentials": .object([
                    "access_token": .string(newJWT),
                    "expiry": .string("1806000000"),
                ]),
            ])
        ])
        try credentialsExpect(applied.appliedCount == 1 && applied.failed.isEmpty, "应成功应用 1 条 grok-bot 更新")
        guard let updatedRecord = try accounts.loadRecord(for: accountKey),
              let parsed = GrokBotAccountIdentity.parseStoredOAuth(from: updatedRecord.credentialJSON) else {
            throw CredentialsTestFailure.expectation("写回后未能读取 Grok Bot 凭证")
        }
        try credentialsExpect(parsed.accessToken == newJWT, "accessToken 应更新")
        try credentialsExpect(parsed.refreshToken == "keep-rt", "未轮换 refresh_token 时应保留原值")
        try credentialsExpect(parsed.expiry == 1_806_000_000, "expiry 应更新")
        let index = try accounts.loadIndex()
        try credentialsExpect(
            index.entry(for: accountKey)?.displayName == "Grok Bot · 主账号",
            "轮换写回不得覆盖自定义名称"
        )
    }

    private static func claudeFallbackToMetaWhenNoCredential() async throws {
        // C059: 注入空外部读取器保证封闭性 — 无 reader 时会走真实 System 读取器
        // 读本机 ~/.claude/.credentials.json (文件回退无门禁), 开发机有登录态会误注入。
        let (provider, _, _) = try makeProvider(
            enabled: [.claude],
            credentials: [:],
            externalCredentialReader: InMemoryExternalCredentialReader()
        )
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            credentials["claudeQuotaAccounts"] == nil,
            "无应用凭证时不应注入 claudeQuotaAccounts"
        )
        guard case .object(let meta)? = credentials["providerMeta"],
              case .object(let claudeMeta)? = meta["claude"] else {
            throw CredentialsTestFailure.expectation("providerMeta.claude 缺失")
        }
        try credentialsExpect(
            claudeMeta["enabled"] != nil,
            "无凭证时仍应注入 enabled 标记 (collector 回退本机)"
        )
    }

    private static func grokFallbackToMetaWhenNoCredential() async throws {
        let (provider, _, _) = try makeProvider(
            enabled: [.grok],
            credentials: [:]
        )
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            credentials["grokQuotaAccounts"] == nil,
            "无应用凭证时不应注入 grokQuotaAccounts"
        )
        guard case .object(let meta)? = credentials["providerMeta"],
              case .object(let grokMeta)? = meta["grok"] else {
            throw CredentialsTestFailure.expectation("providerMeta.grok 缺失")
        }
        try credentialsExpect(
            grokMeta["enabled"] != nil,
            "无凭证时仍应注入 enabled 标记 (collector 回退本机)"
        )
    }

    private static func noInjectionWhenProviderDisabled() async throws {
        let claudeJSON = #"{"claudeAiOauth":{"accessToken":"tok"}}"#
        let grokJSON = #"{"https://auth.x.ai::injected":{"key":"gk"}}"#
        let (provider, _, _) = try makeProvider(
            enabled: [],
            credentials: [
                SubscriptionCredentialAccount.claudeOAuth: claudeJSON,
                SubscriptionCredentialAccount.grokOAuth: grokJSON,
            ]
        )
        let (_, credentials) = try await runInput(provider)
        try credentialsExpect(
            credentials["claudeQuotaAccounts"] == nil && credentials["grokQuotaAccounts"] == nil,
            "禁用 provider 时不应注入任何凭证"
        )
        try credentialsExpect(
            credentials["providerMeta"] == nil,
            "禁用 provider 时不应注入 providerMeta"
        )
    }

    private static func nonCredentialProvidersUnaffected() async throws {
        let kimiKey = "kimi-fixture-key"
        let (provider, _, _) = try makeProvider(
            enabled: [.kimi],
            credentials: [SubscriptionCredentialAccount.kimiAPIKey: kimiKey]
        )
        let (_, credentials) = try await runInput(provider)
        guard case .object(let accounts)? = credentials["kimiQuotaAccounts"] else {
            throw CredentialsTestFailure.expectation("kimiQuotaAccounts 未注入: \(credentials.keys.sorted())")
        }
        try credentialsExpect(accounts.count == 1, "kimi 应有 1 个账号")
        try credentialsExpect(
            credentials["claudeQuotaAccounts"] == nil && credentials["grokQuotaAccounts"] == nil,
            "kimi 启用时不应注入 claude/grok 凭证"
        )
    }

    /// C062: QuotaRunPolicy -> Collector context 的映射.
    private static func quotaPolicyMapsToCollectorContext() async throws {
        let claudeJSON = #"{"claudeAiOauth":{"accessToken":"tok"}}"#
        let (provider, _, _) = try makeProvider(
            enabled: [.claude],
            credentials: [SubscriptionCredentialAccount.claudeOAuth: claudeJSON]
        )

        let local = try await provider.runInput(for: .agentUsage, quotaPolicy: .localOnly)
        try credentialsExpect(
            local.context["localUsageOnly"] == .boolean(true),
            "本地 run 未注入 localUsageOnly"
        )
        let localCapabilities = local.context["capabilities"]?.arrayValue ?? []
        try credentialsExpect(
            !localCapabilities.contains(.string("externalQuotas")),
            "本地 run 不得授予 externalQuotas"
        )
        try credentialsExpect(local.credentials.isEmpty, "本地 run 不得注入订阅凭证")

        let quota = try await provider.runInput(
            for: .agentUsage,
            quotaPolicy: QuotaRunPolicy(
                includeExternalQuotas: true,
                skipProviders: [.claude]
            )
        )
        try credentialsExpect(
            quota.context["quotaSkipProviders"] == .array([.string("claude")]),
            "skipProviders 未映射为 quotaSkipProviders"
        )
        let capabilities = quota.context["capabilities"]?.arrayValue ?? []
        try credentialsExpect(
            capabilities.contains(.string("externalQuotas")),
            "额度 run 应授予 externalQuotas"
        )
        try credentialsExpect(
            quota.credentials["claudeQuotaAccounts"] != nil,
            "额度 run 应注入 claudeQuotaAccounts"
        )
    }

    // MARK: - CredentialUpdateCoordinator (Task 3)

    /// 构造 oauthTokens/replace 条目.
    private static func oauthUpdate(
        provider: String,
        accountId: String = "default",
        tokens: [String: String]
    ) -> JSONValue {
        .object([
            "provider": .string(provider),
            "kind": .string("oauthTokens"),
            "operation": .string("replace"),
            "accountId": .string(accountId),
            "credentials": .object(
                Dictionary(uniqueKeysWithValues: tokens.map { ($0.key, .string($0.value)) })
            ),
        ])
    }

    /// codex rotation 明确跳过, 不写 Keychain.
    private static func coordinatorSkipsCodexWithoutSave() throws {
        let store = InMemoryCredentialStore()
        let coordinator = CredentialUpdateCoordinator(credentialStore: store)
        let result = coordinator.apply(credentialUpdates: [
            oauthUpdate(
                provider: "codex",
                accountId: "acc-1",
                tokens: [
                    "refresh_token": "rotated-rt",
                    "access_token": "rotated-at",
                ]
            ),
        ])
        try credentialsExpect(result.appliedCount == 0, "codex 不得 applied")
        try credentialsExpect(result.skippedCount == 1, "codex 应记 skipped")
        try credentialsExpect(result.failed.isEmpty, "codex 不是 failed")
        let stored = try store.loadCredential(
            forAccount: SubscriptionCredentialAccount.codexAccounts
        )
        try credentialsExpect(stored == nil, "Codex rotation 不得写回 Keychain")
        let legacy = try store.loadCredential(
            forAccount: SubscriptionCredentialAccount.codexLegacyAccounts
        )
        try credentialsExpect(legacy == nil, "Codex rotation 不得写旧库")
    }

    /// kimi 不参与 OAuth 轮换, 更新必须被跳过.
    private static func coordinatorSkipsKimiRotation() throws {
        let store = InMemoryCredentialStore()
        let coordinator = CredentialUpdateCoordinator(credentialStore: store)
        let result = coordinator.apply(credentialUpdates: [
            oauthUpdate(
                provider: "kimi",
                tokens: [
                    "access_token": "new-a",
                    "refresh_token": "new-r",
                ]
            ),
        ])
        try credentialsExpect(result.appliedCount == 0, "kimi 轮换必须跳过")
        try credentialsExpect(result.skippedCount == 1, "kimi 轮换应 skipped=1")
        try credentialsExpect(result.failed.isEmpty, "kimi 轮换不是 failed")
    }

    /// 坏形状与未知 provider 记 skipped, 不写 store.
    private static func coordinatorSkipsBadShapeAndUnknownProvider() throws {
        let store = InMemoryCredentialStore()
        let coordinator = CredentialUpdateCoordinator(credentialStore: store)
        let result = coordinator.apply(credentialUpdates: [
            .string("not-an-object"),
            .object([
                "provider": .string("kimi"),
                "kind": .string("other"),
                "operation": .string("replace"),
                "credentials": .object(["access_token": .string("a")]),
            ]),
            oauthUpdate(
                provider: "deepseek",
                tokens: ["access_token": "ds-token"]
            ),
        ])
        try credentialsExpect(result.appliedCount == 0, "坏条目不得 applied")
        try credentialsExpect(
            result.skippedCount == 3,
            "坏形状/未知 provider 应全记 skipped, got \(result.skippedCount)"
        )
        try credentialsExpect(result.failed.isEmpty, "坏条目不是 failed")
        let kimi = try store.loadCredential(
            forAccount: SubscriptionCredentialAccount.kimiAPIKey
        )
        try credentialsExpect(kimi == nil, "坏条目不得写入 kimi")
    }

    // MARK: - ProviderAccountStore 测试

    /// 添加、移除账号, 验证 index 和 record 读写.
    private static func providerAccountStoreAddRemoveAndIndex() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .kimi, credentialStore: credStore)

        // 空索引
        let emptyIndex = try store.loadIndex()
        try credentialsExpect(emptyIndex.accounts.isEmpty, "初始索引应为空")

        // 添加账号
        let added = try store.addAccount(
            accountID: "abc123",
            displayName: "Kimi · personal",
            credentialJSON: "{\"access_token\":\"tok_a\",\"refresh_token\":\"tok_b\"}"
        )
        try credentialsExpect(added, "添加新账号应返回 true")

        // 验证 index
        let index = try store.loadIndex()
        try credentialsExpect(index.accounts.count == 1, "索引应有 1 条: \(index.accounts.count)")
        try credentialsExpect(index.accounts[0].accountID == "abc123", "accountID 不匹配")
        try credentialsExpect(index.accounts[0].displayName == "Kimi · personal", "displayName 不匹配")

        // 验证 record
        let record = try store.loadRecord(for: "abc123")
        try credentialsExpect(record != nil, "record 应存在")
        try credentialsExpect(record?.credentialJSON.contains("tok_a") == true, "凭证内容不匹配")
        try credentialsExpect(record?.authorizationState == .needsReauthorization, "初始状态应为 needsReauthorization")

        // 添加第二个账号
        _ = try store.addAccount(
            accountID: "def456",
            displayName: "Kimi · work",
            credentialJSON: "{\"access_token\":\"tok_c\",\"refresh_token\":\"tok_d\"}"
        )
        let count2 = try store.accountCount(); try credentialsExpect(count2 == 2, "应有 2 个账号")

        // 移除第一个账号
        try store.removeAccount(accountID: "abc123")
        let count1 = try store.accountCount(); try credentialsExpect(count1 == 1, "移除后应有 1 个账号")
        let afterRemove = try store.loadIndex()
        try credentialsExpect(afterRemove.accounts[0].accountID == "def456", "剩余账号应为 def456")
        let removedRecord = try store.loadRecord(for: "abc123")
        try credentialsExpect(removedRecord == nil, "移除的账号 record 应不存在")
    }

    /// 重复 accountID 被拒绝.
    private static func providerAccountStoreDuplicateRejected() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .deepseek, credentialStore: credStore)

        _ = try store.addAccount(
            accountID: "sk-12345",
            displayName: "DeepSeek · 1",
            credentialJSON: "sk-1234567890"
        )
        let duplicate = try store.addAccount(
            accountID: "sk-12345",
            displayName: "DeepSeek · 2",
            credentialJSON: "sk-different"
        )
        try credentialsExpect(!duplicate, "重复 accountID 应返回 false")
        let dupCount = try store.accountCount(); try credentialsExpect(dupCount == 1, "重复添加后仍应只有 1 个账号")

        // 原始凭证未被覆盖
        let record = try store.loadRecord(for: "sk-12345")
        try credentialsExpect(record?.credentialJSON == "sk-1234567890", "原始凭证不应被覆盖")
    }

    /// 更新账号授权状态.
    private static func providerAccountStoreUpdateAuthorizationState() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .claude, credentialStore: credStore)

        _ = try store.addAccount(
            accountID: "a1b2c3d4e5f6g7h8",
            displayName: "Claude · personal",
            credentialJSON: "{\"claudeAiOauth\":{\"accessToken\":\"tok\"}}"
        )

        try store.updateAuthorizationState(.connected, for: "a1b2c3d4e5f6g7h8")
        let index = try store.loadIndex()
        try credentialsExpect(
            index.accounts[0].authorizationState == .connected,
            "index 状态应为 connected"
        )
        let record = try store.loadRecord(for: "a1b2c3d4e5f6g7h8")
        try credentialsExpect(
            record?.authorizationState == .connected,
            "record 状态应为 connected"
        )

        // hasConnectedAccount
        let hasConnected = try store.hasConnectedAccount()
        try credentialsExpect(hasConnected == true, "应有 connected 账号")

        // 改回 needsReauthorization
        try store.updateAuthorizationState(.needsReauthorization, for: "a1b2c3d4e5f6g7h8")
        let hasConnectedAfter = try store.hasConnectedAccount()
        try credentialsExpect(hasConnectedAfter == false, "无 connected 账号时应返回 false")
    }

    /// hasConnectedAccount 和 accountCount.
    private static func providerAccountStoreHasConnectedAndCount() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .grok, credentialStore: credStore)

        let emptyCount = try store.accountCount(); try credentialsExpect(emptyCount == 0, "空 store count 应为 0")
        let emptyHasConnected = try store.hasConnectedAccount()
        try credentialsExpect(emptyHasConnected == false, "空 store 无 connected")

        _ = try store.addAccount(
            accountID: "grok-001",
            displayName: "Grok · 1",
            credentialJSON: "{\"key\":\"k1\"}"
        )
        _ = try store.addAccount(
            accountID: "grok-002",
            displayName: "Grok · 2",
            credentialJSON: "{\"key\":\"k2\"}"
        )

        let count2 = try store.accountCount(); try credentialsExpect(count2 == 2, "应有 2 个账号")
        try store.updateAuthorizationState(.connected, for: "grok-002")
        let grokHasConnected = try store.hasConnectedAccount()
        try credentialsExpect(grokHasConnected == true, "应有 connected 账号")
    }

    /// 旧单条凭证迁移: 读取旧 Keychain 键, 写入 account-index + record.
    private static func providerAccountStoreLegacyKeyMigration() throws {
        let credStore = InMemoryCredentialStore()

        // 模拟旧 DeepSeek 单条凭证
        let oldKey = SubscriptionCredentialAccount.deepseekAPIKey
        try credStore.saveCredential("sk-legacy1234", forAccount: oldKey)

        // 迁移: 用旧键值创建 account + record
        let store = ProviderAccountStore(provider: .deepseek, credentialStore: credStore)
        let accountID = ProviderAccountIDGenerator.deepseekAccountID(apiKey: "sk-legacy1234")
        let migrated = try store.addAccount(
            accountID: accountID,
            displayName: "DeepSeek · \(accountID)",
            credentialJSON: "sk-legacy1234"
        )
        try credentialsExpect(migrated, "迁移应成功添加账号")

        // 验证新 record
        let record = try store.loadRecord(for: accountID)
        try credentialsExpect(record?.credentialJSON == "sk-legacy1234", "迁移后凭证应匹配")

        // 验证旧键仍存在 (迁移后下次启动才删除)
        let oldVal = try credStore.loadCredential(forAccount: oldKey)
        try credentialsExpect(oldVal == "sk-legacy1234", "旧键在迁移后应仍存在")

        // 迁移后删除旧键
        try credStore.deleteCredential(forAccount: oldKey)
        let oldAfterDelete = try credStore.loadCredential(forAccount: oldKey)
        try credentialsExpect(oldAfterDelete == nil, "旧键删除后应为 nil")

        // 新 record 仍可用
        let recordAfterCleanup = try store.loadRecord(for: accountID)
        try credentialsExpect(recordAfterCleanup != nil, "删除旧键后新 record 应仍可用")
    }

    /// 已有 index 的 provider 不重复迁移.
    private static func providerAccountStoreMigrationSkipsWithExistingIndex() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .deepseek, credentialStore: credStore)

        // 先手动添加一个账号
        _ = try store.addAccount(
            accountID: "manual01",
            displayName: "DeepSeek · manual",
            credentialJSON: "sk-manualkey1"
        )

        // 模拟旧键存在
        let oldKey = SubscriptionCredentialAccount.deepseekAPIKey
        try credStore.saveCredential("sk-legacy999", forAccount: oldKey)

        // 迁移应跳过 (index 已有账号)
        let index = try store.loadIndex()
        try credentialsExpect(index.accounts.count == 1, "不应重复迁移: \(index.accounts.count)")
        try credentialsExpect(index.accounts[0].accountID == "manual01", "应保留手动添加的账号")

        // 旧键仍存在 (未被迁移消费)
        let oldVal = try credStore.loadCredential(forAccount: oldKey)
        try credentialsExpect(oldVal == "sk-legacy999", "旧键应未被迁移消费")
    }

    /// 迁移成功后清理旧键.
    private static func providerAccountStoreCleanupAfterMigration() throws {
        let credStore = InMemoryCredentialStore()

        // 模拟旧 Kimi 凭证
        let oldKey = SubscriptionCredentialAccount.kimiAPIKey
        let kimiKey = "kimi-legacy-key"
        try credStore.saveCredential(kimiKey, forAccount: oldKey)

        let store = ProviderAccountStore(provider: .kimi, credentialStore: credStore)

        // 迁移: 读取旧键, 添加账号
        let accountID = ProviderAccountIDGenerator.kimiAccountID(apiKey: kimiKey)
        _ = try store.addAccount(
            accountID: accountID,
            displayName: "Kimi · \(accountID)",
            credentialJSON: kimiKey
        )
        try store.updateAuthorizationState(.connected, for: accountID)

        // 验证迁移成功
        let index = try store.loadIndex()
        try credentialsExpect(index.accounts.count == 1, "迁移后应有 1 个账号")
        try credentialsExpect(
            index.accounts[0].authorizationState == .connected,
            "迁移后状态应为 connected"
        )

        // 清理旧键 (模拟 cleanupLegacyCredentials)
        try credStore.deleteCredential(forAccount: oldKey)
        let oldAfterCleanup = try credStore.loadCredential(forAccount: oldKey)
        try credentialsExpect(oldAfterCleanup == nil, "清理后旧键应为 nil")

        // 新 record 仍可用
        let record = try store.loadRecord(for: accountID)
        try credentialsExpect(record?.credentialJSON == kimiKey, "清理后 record 应仍可用")
        try credentialsExpect(
            record?.authorizationState == .connected,
            "清理后状态应仍为 connected"
        )
    }

    /// 多账号轮换: 按 accountId 写回 per-account record, 不影响其他账号.
    private static func coordinatorRotationMultiAccountWritesPerAccountRecord() throws {
        let store = InMemoryCredentialStore()
        let accountStore = ProviderAccountStore(provider: .claude, credentialStore: store)
        _ = try accountStore.addAccount(
            accountID: "acct-a",
            displayName: "Claude · a",
            credentialJSON: "{\"claudeAiOauth\":{\"accessToken\":\"old-a\"}}"
        )
        _ = try accountStore.addAccount(
            accountID: "acct-b",
            displayName: "Claude · b",
            credentialJSON: "{\"claudeAiOauth\":{\"accessToken\":\"keep-b\"}}"
        )

        let coordinator = CredentialUpdateCoordinator(credentialStore: store)
        let result = coordinator.apply(credentialUpdates: [
            oauthUpdate(
                provider: "claude",
                accountId: "acct-a",
                tokens: ["access_token": "new-a", "refresh_token": "new-ra"]
            ),
        ])
        try credentialsExpect(result.appliedCount == 1, "多账号轮换应 applied=1")
        try credentialsExpect(result.failed.isEmpty, "多账号轮换不应 failed")

        // acct-a 已轮换
        let recordA = try accountStore.loadRecord(for: "acct-a")
        try credentialsExpect(
            recordA?.credentialJSON.contains("new-a") == true,
            "acct-a 应含新 access_token"
        )
        try credentialsExpect(
            recordA?.authorizationState == .connected,
            "轮换后 acct-a 应为 connected"
        )
        // acct-b 不受影响
        let recordB = try accountStore.loadRecord(for: "acct-b")
        try credentialsExpect(
            recordB?.credentialJSON.contains("keep-b") == true,
            "acct-b 凭证不应被轮换影响"
        )
    }

    /// OpenCode 网页会话无轮换语义: 轮换条目应被跳过
    /// (key 失效需用户重新粘贴, 不自动续期; C204 起凭据为 API Key 形状).
    private static func coordinatorRotationOpenCodeGo() throws {
        let store = InMemoryCredentialStore()
        let accountStore = ProviderAccountStore(provider: .opencodeGo, credentialStore: store)
        _ = try accountStore.addAccount(
            accountID: "go-acct",
            displayName: "OpenCode · a",
            credentialJSON: #"{"apiKey":"oc_sk_old"}"#
        )

        let coordinator = CredentialUpdateCoordinator(credentialStore: store)
        let result = coordinator.apply(credentialUpdates: [
            oauthUpdate(
                provider: "opencode-go",
                accountId: "go-acct",
                tokens: ["access_token": "st_new", "refresh_token": "rt_new"]
            ),
        ])
        try credentialsExpect(result.appliedCount == 0, "opencode-go 不应接受轮换 (skipped)")
        try credentialsExpect(result.skippedCount == 1, "opencode-go 轮换应 skipped=1")

        let record = try accountStore.loadRecord(for: "go-acct")
        try credentialsExpect(
            record?.credentialJSON.contains("oc_sk_old") == true,
            "opencodeGo record 不应被轮换修改"
        )
    }

    /// 多账号轮换: 未知 accountId 不再回退旧单条 Keychain 键.
    private static func coordinatorRotationMultiAccountUnknownAccountSkips() throws {
        let store = InMemoryCredentialStore()
        let accountStore = ProviderAccountStore(provider: .claude, credentialStore: store)
        _ = try accountStore.addAccount(
            accountID: "known-acct",
            displayName: "Claude · known",
            credentialJSON: #"{"claudeAiOauth":{"accessToken":"old-a"}}"#
        )
        let coordinator = CredentialUpdateCoordinator(credentialStore: store)
        let result = coordinator.apply(credentialUpdates: [
            oauthUpdate(
                provider: "claude",
                accountId: "unknown-acct",
                tokens: ["access_token": "new-a", "refresh_token": "new-r"]
            ),
        ])
        try credentialsExpect(result.appliedCount == 0, "未知账号不得 applied")
        try credentialsExpect(result.skippedCount == 1, "未知账号应 skipped=1")
        try credentialsExpect(result.failed.isEmpty, "未知账号不是 failed")
    }

    /// 账号摘要只暴露非敏感信息 (displayName + 状态), 不含凭证.
    private static func providerAccountSummariesExposeNonSensitiveInfo() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .deepseek, credentialStore: credStore)
        _ = try store.addAccount(
            accountID: "sk-12345",
            displayName: "DeepSeek · sk-12345",
            credentialJSON: "sk-secret-key-here"
        )
        try store.updateAuthorizationState(.connected, for: "sk-12345")

        let summaries = try store.summaries()
        try credentialsExpect(summaries.count == 1, "应有 1 条摘要")
        try credentialsExpect(
            summaries[0].accountID == "sk-12345",
            "摘要应含 accountID"
        )
        try credentialsExpect(
            summaries[0].displayName == "DeepSeek · sk-12345",
            "摘要应含 displayName"
        )
        try credentialsExpect(
            summaries[0].authorizationState == .connected,
            "摘要应含授权状态"
        )
        // 序列化后不得含凭证明文
        let encoded = try JSONEncoder().encode(summaries)
        let json = String(data: encoded, encoding: .utf8) ?? ""
        try credentialsExpect(
            !json.contains("sk-secret-key-here"),
            "摘要不得含凭证明文"
        )
    }

    /// 移除最后一个账号后 index 为空 (provider 仍保留, 可再添加).
    private static func providerAccountStoreRemoveLastAccountKeepsEmptyIndex() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .claude, credentialStore: credStore)
        _ = try store.addAccount(
            accountID: "claude-001",
            displayName: "Claude · 1",
            credentialJSON: "{\"claudeAiOauth\":{\"accessToken\":\"tok\"}}"
        )

        try store.removeAccount(accountID: "claude-001")

        let index = try store.loadIndex()
        try credentialsExpect(index.accounts.isEmpty, "移除后 index 应为空")
        let count = try store.accountCount()
        try credentialsExpect(count == 0, "账号数应为 0")
        let record = try store.loadRecord(for: "claude-001")
        try credentialsExpect(record == nil, "record 应已删除")
    }

    /// upsert: 已存在账号更新凭证 (更换场景), 不存在则新增.
    private static func providerAccountStoreUpsertUpdatesExisting() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .deepseek, credentialStore: credStore)

        // 新增
        try store.upsertAccount(
            accountID: "sk-abc123",
            displayName: "DeepSeek · sk-abc123",
            credentialJSON: "sk-old-key"
        )
        let countAfterAdd = try store.accountCount()
        try credentialsExpect(countAfterAdd == 1, "upsert 新增后应有 1 个账号")
        let record1 = try store.loadRecord(for: "sk-abc123")
        try credentialsExpect(record1?.credentialJSON == "sk-old-key", "新增凭证不匹配")

        // 更新 (更换 API key)
        try store.upsertAccount(
            accountID: "sk-abc123",
            displayName: "DeepSeek · sk-abc123",
            credentialJSON: "sk-new-key"
        )
        let countAfterUpdate = try store.accountCount()
        try credentialsExpect(countAfterUpdate == 1, "upsert 更新不应新增账号")
        let record2 = try store.loadRecord(for: "sk-abc123")
        try credentialsExpect(record2?.credentialJSON == "sk-new-key", "更新凭证不匹配")

        // 更新后 index 状态保留 (connected 不被重置)
        try store.updateAuthorizationState(.connected, for: "sk-abc123")
        try store.upsertAccount(
            accountID: "sk-abc123",
            displayName: "DeepSeek · sk-abc123",
            credentialJSON: "sk-newer-key"
        )
        let record3 = try store.loadRecord(for: "sk-abc123")
        try credentialsExpect(record3?.credentialJSON == "sk-newer-key", "二次更新凭证不匹配")
        try credentialsExpect(
            record3?.authorizationState == .connected,
            "更新凭证不应重置 connected 状态"
        )
    }

    /// 模拟 saveProviderAccountCredential 流程: upsert 后显式标记 connected.
    /// 回归: 只 upsert 不置 connected 会让账号列表一直显示"需要重新登录".
    private static func providerAccountStoreWriteThenConnected() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .kimi, credentialStore: credStore)

        // 模拟导入流程: upsert 新增 + 标记 connected
        try store.upsertAccount(
            accountID: "kimi-001",
            displayName: "Kimi · kimi-001",
            credentialJSON: "{\"access_token\":\"at\",\"refresh_token\":\"rt\"}"
        )
        try store.updateAuthorizationState(.connected, for: "kimi-001")

        let summaries = try store.summaries()
        try credentialsExpect(summaries.count == 1, "应有 1 个账号")
        try credentialsExpect(
            summaries[0].authorizationState == .connected,
            "导入后账号应为 connected, 而不是 needsReauthorization"
        )
    }

    /// C046: 损坏的账号索引必须抛错, 不得静默返回空索引 ——
    /// 空索引被后续 saveIndex 覆盖写回后, 遗留记录会成为不可达孤儿。
    private static func providerAccountStoreCorruptedIndexFailsClosed() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .deepseek, credentialStore: credStore)
        try credStore.saveCredential(
            "{ not a valid index",
            forAccount: ProviderAccountKeys.indexKey(for: .deepseek)
        )

        var threwCorrupted = false
        do {
            _ = try store.loadIndex()
        } catch let error as ProviderAccountStoreError {
            if case .indexCorrupted(let provider) = error {
                threwCorrupted = (provider == SubscriptionProviderID.deepseek.rawValue)
            }
        }
        try credentialsExpect(
            threwCorrupted,
            "损坏索引必须抛 indexCorrupted (而非静默返回空索引)"
        )

        // 关键安全性状: removeAllAccounts 在索引损坏时不得清空/覆盖索引
        var removeThrew = false
        do {
            try store.removeAllAccounts()
        } catch {
            removeThrew = true
        }
        try credentialsExpect(removeThrew, "索引损坏时清空账号必须抛错而非静默成功")
        let raw = try credStore.loadCredential(
            forAccount: ProviderAccountKeys.indexKey(for: .deepseek)
        )
        try credentialsExpect(
            raw == "{ not a valid index",
            "损坏索引必须原样保留, 不得被清空后的索引覆盖"
        )
    }

    /// C046: 损坏的单账号记录必须抛错, 不得静默当作「不存在」。
    private static func providerAccountStoreCorruptedRecordFailsClosed() throws {
        let credStore = InMemoryCredentialStore()
        let store = ProviderAccountStore(provider: .grok, credentialStore: credStore)
        _ = try store.addAccount(
            accountID: "aaaabbbbccccdddd",
            displayName: "Grok · personal",
            credentialJSON: "{\"grok\":\"tok\"}"
        )
        try credStore.saveCredential(
            "{ broken record",
            forAccount: ProviderAccountKeys.recordKey(
                for: .grok,
                accountID: "aaaabbbbccccdddd"
            )
        )

        var threwCorrupted = false
        do {
            _ = try store.loadRecord(for: "aaaabbbbccccdddd")
        } catch let error as ProviderAccountStoreError {
            if case .recordCorrupted(_, let accountID) = error {
                threwCorrupted = (accountID == "aaaabbbbccccdddd")
            }
        }
        try credentialsExpect(
            threwCorrupted,
            "损坏记录必须抛 recordCorrupted (而非静默返回 nil)"
        )
    }
}
