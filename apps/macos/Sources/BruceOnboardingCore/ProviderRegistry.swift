import Foundation

// MARK: - InjectionKind

/// Bridge 凭证注入形状. 原始值即注入 JSON 的顶层键, 值为 `{accountID: {display_name, ...}}`;
/// 键与嵌套必须与 Bridge 白名单一致. 多数服务的字段由 `StoredCredentialFormat.bridgeFields` 给出,
/// 需要额外流程的在 `assembleSubscriptionCredentials` 中单独处理.
public enum InjectionKind: String, Sendable, Equatable {
    case kimiAPIKeyEnv = "kimiQuotaAccounts"
    case deepseekAPIKeyEnv = "deepseekQuotaAccounts"
    case volcengineUsageScriptKeys = "volcengineQuotaAccounts"
    case zhipuAPIKeyEnv = "zhipuQuotaAccounts"
    /// token manager 决议出的短期 access token
    case codexQuotaAccounts
    /// 另写 `providerMeta.claude.enabled`; 没有账号时跟随本机 CLI 登录态
    case claudeMetaEnabledPlusOptionalOAuth = "claudeQuotaAccounts"
    /// 另写 `providerMeta.grok.enabled`; 没有账号时跟随本机 CLI 登录态
    case grokMetaEnabledPlusOptionalOAuth = "grokQuotaAccounts"
    case opencodeGoQuotaAccounts
    case stepfunQuotaAccounts
    case jevAPIKeyEnv = "jevQuotaAccounts"
    case clineQuotaAccounts
    /// 独立 PKCE OAuth 凭证 (T40)
    case grokBotQuotaAccounts
    case ollamaQuotaAccounts
    /// 只交身份与当前活跃标记 (T62/T63)
    case googleOneQuotaAccounts
    /// 零配置跟随本机 CodeBuddy CLI 登录态, 每轮现读注入, 令牌不落盘 (T66)
    case codebuddyQuotaAccounts
}

// MARK: - ConfiguredRule

/// Provider "已配置" 判定规则. 纯求值见 `ConfiguredRuleEvaluator`;
/// 本机文件/Keychain I/O 由 App 层 `LocalCredentialProbe` 负责.
public enum ConfiguredRule: Sendable, Equatable {
    /// 全部 `credentialAccounts` 在 Keychain 非空
    case allCredentialAccountsNonEmpty
    /// Codex: 至少一个 v2 完整凭证 record (非 metadata-only)
    case codexHasConfiguredRecords
    /// Claude: 应用 Keychain 凭证优先, 否则本机 CLI 登录态探测
    case claudeAppOrLocalProbe
    /// Grok: 应用 Keychain 凭证优先, 否则本机 CLI 登录态探测
    case grokAppOrLocalProbe
    /// CodeBuddy: 仅本机 CLI 登录态探测 (令牌不落盘)
    case codebuddyLocalProbe
}

// MARK: - ConfiguredRuleEvaluator

/// 纯规则求值: 无 I/O, 输入由调用方预加载 (Keychain 值 / Codex 探测 / 本机可用性).
public enum ConfiguredRuleEvaluator {
    /// 求值输入. `accountValues` 只收录非空字符串; 缺失键视为未配置.
    public struct Inputs: Sendable, Equatable {
        public var accountValues: [String: String]
        public var codexHasConfiguredRecords: Bool
        public var claudeLocalAvailable: Bool
        public var grokLocalAvailable: Bool
        public var codebuddyLocalAvailable: Bool
        public var now: Date

        public init(
            accountValues: [String: String] = [:],
            codexHasConfiguredRecords: Bool = false,
            claudeLocalAvailable: Bool = false,
            grokLocalAvailable: Bool = false,
            codebuddyLocalAvailable: Bool = false,
            now: Date = Date()
        ) {
            self.accountValues = accountValues
            self.codexHasConfiguredRecords = codexHasConfiguredRecords
            self.claudeLocalAvailable = claudeLocalAvailable
            self.grokLocalAvailable = grokLocalAvailable
            self.codebuddyLocalAvailable = codebuddyLocalAvailable
            self.now = now
        }
    }

    /// 按 `ConfiguredRule` 判定 provider 是否已配置.
    ///
    /// - `allCredentialAccountsNonEmpty`: 每个 account 均有非空值
    /// - `codexHasConfiguredRecords`: 透传 Codex store 结果 (fail-closed 由调用方保证)
    /// - `claudeAppOrLocalProbe` / `grokAppOrLocalProbe`: 应用 Keychain 有效凭证优先,
    ///   否则回退本机 CLI 登录态标志
    public static func evaluate(
        _ rule: ConfiguredRule,
        accounts: [String],
        inputs: Inputs
    ) -> Bool {
        switch rule {
        case .allCredentialAccountsNonEmpty:
            // 空 accounts 视为 true (与历史 for-loop 空迭代语义一致; Codex 不用本规则).
            for account in accounts {
                guard let value = inputs.accountValues[account], !value.isEmpty else {
                    return false
                }
            }
            return true

        case .codexHasConfiguredRecords:
            return inputs.codexHasConfiguredRecords

        case .claudeAppOrLocalProbe:
            if let raw = inputs.accountValues[SubscriptionCredentialAccount.claudeOAuth],
               !raw.isEmpty {
                // C059: refreshPending (刷新令牌活着) 同样视为就绪, 与 cc-switch 一致.
                switch SubscriptionCredentialEvaluator.claudeStatus(
                    of: raw, now: inputs.now
                ) {
                case .valid, .refreshPending:
                    return true
                case .missing, .malformed, .expired:
                    return false
                }
            }
            return inputs.claudeLocalAvailable

        case .grokAppOrLocalProbe:
            if let raw = inputs.accountValues[SubscriptionCredentialAccount.grokOAuth],
               !raw.isEmpty {
                return SubscriptionCredentialEvaluator.grokStatus(
                    of: raw, now: inputs.now
                ) == .valid
            }
            return inputs.grokLocalAvailable

        case .codebuddyLocalProbe:
            return inputs.codebuddyLocalAvailable
        }
    }
}

// MARK: - ProviderDescriptor

/// 用户如何接上这家服务.
package enum ProviderConfigKind: Sendable {
    case apiKey
    case localCLI
    case oauthLogin
}

/// 单一 provider 的注册描述: 名称, 接入方式, 凭证格式与各阶段规则 (C320).
/// 通用流程只读描述; 确有特殊步骤的服务 (Codex, Claude, Grok, Google One, CodeBuddy) 另有专门实现.
public struct ProviderDescriptor: Sendable {
    package enum Setup: Sendable {
        case apiKey(APIKeyForm)
        case localCLI
        case oauthLogin
    }

    public let id: SubscriptionProviderID
    /// 设置页展示名.
    public let displayName: String
    /// Collector service 的 `app` 字段; 部分服务在 Rust 侧使用连字符命名.
    package let collectorAppID: String
    /// Keychain account 键列表; Codex 为空 (v2 分账号键由 CodexCredentialStore 管理).
    public let credentialAccounts: [String]
    public let injectionKind: InjectionKind
    public let configuredRule: ConfiguredRule
    package let setup: Setup
    /// 创建 API Key 的网页入口.
    package let consoleLink: (title: String, url: String)?
    package let credential: StoredCredentialFormat

    init(
        id: SubscriptionProviderID,
        displayName: String,
        collectorAppID: String? = nil,
        credentialAccounts: [String],
        injectionKind: InjectionKind,
        configuredRule: ConfiguredRule = .allCredentialAccountsNonEmpty,
        setup: Setup,
        consoleLink: (title: String, url: String)? = nil,
        credential: StoredCredentialFormat
    ) {
        self.id = id
        self.displayName = displayName
        self.collectorAppID = collectorAppID ?? id.rawValue
        self.credentialAccounts = credentialAccounts
        self.injectionKind = injectionKind
        self.configuredRule = configuredRule
        self.setup = setup
        self.consoleLink = consoleLink
        self.credential = credential
    }

    package var configKind: ProviderConfigKind {
        switch setup {
        case .apiKey: return .apiKey
        case .localCLI: return .localCLI
        case .oauthLogin: return .oauthLogin
        }
    }

    package var apiKeyForm: APIKeyForm? {
        if case .apiKey(let form) = setup { return form }
        return nil
    }
}

// MARK: - ProviderRegistry

/// 订阅 provider 注册表. 新增 provider 时在 `ProviderRegistry+APIKey.swift` 或
/// `ProviderRegistry+Login.swift` 写一份描述并登记到 `all`.
public enum ProviderRegistry {
    /// 全部 provider 描述, 顺序与 `SubscriptionProviderID.allCases` 一致 (有测试保证无遗漏).
    public static let all: [ProviderDescriptor] = [
        kimi, deepseek, volcengine, zhipu, codex, claude, grok, opencodeGo,
        stepfun, jev, cline, grokBot, ollama, googleOne, codebuddy,
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// 按 id 取描述; 每个 `SubscriptionProviderID` 必须有登记.
    public static func descriptor(for id: SubscriptionProviderID) -> ProviderDescriptor {
        guard let descriptor = byID[id] else {
            preconditionFailure("\(id.rawValue) 未在 ProviderRegistry.all 登记")
        }
        return descriptor
    }
}
