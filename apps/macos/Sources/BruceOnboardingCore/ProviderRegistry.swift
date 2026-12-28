import Foundation

// MARK: - InjectionKind

/// Bridge 凭证注入形状. `assembleSubscriptionCredentials` 只按本枚举派发,
/// 输出 JSON 键与嵌套必须与现有 harness / Bridge 白名单一致.
public enum InjectionKind: Sendable, Equatable {
    /// 顶层 `kimiQuotaAccounts` = {accountID: {api_key}} 映射
    case kimiAPIKeyEnv
    /// 顶层 `deepseekQuotaAccounts` = {accountID: {api_key}} 映射
    case deepseekAPIKeyEnv
    /// `providerMeta.volcengine.usage_script.{accessKeyId,secretAccessKey}`
    case volcengineUsageScriptKeys
    /// 顶层 `zhipuQuotaAccounts` = {accountID: {api_key, base_url}} 映射
    case zhipuAPIKeyEnv
    /// 顶层 `codexQuotaAccounts` = token manager 决议的短期 access token 映射
    case codexQuotaAccounts
    /// `providerMeta.claude.enabled` + 可选顶层 `claudeOAuth` JSON
    case claudeMetaEnabledPlusOptionalOAuth
    /// `providerMeta.grok.enabled` + 可选顶层 `grokOAuth` JSON
    case grokMetaEnabledPlusOptionalOAuth
    /// `opencodeGoQuotaAccounts` = 多账号 oauth JSON 映射 (C204: Console API Key 形状)
    case opencodeGoQuotaAccounts
    /// 顶层 `stepfunQuotaAccounts` = {accountID: {token, display_name}} 映射
    case stepfunQuotaAccounts
    /// 顶层 `jevQuotaAccounts` = {accountID: {api_key, display_name}} 映射
    case jevAPIKeyEnv
    /// 顶层 `clineQuotaAccounts` = {accountID: {api_key, display_name}} 映射
    case clineQuotaAccounts
    /// 顶层 `grokBotQuotaAccounts` = {accountKey: {display_name, access_token, refresh_token?, expiry?}} 映射 (T40);
    /// 独立 PKCE OAuth 凭证, 支持多账号与自动续期.
    case grokBotQuotaAccounts
    /// 顶层 `ollamaQuotaAccounts` = {accountID: {display_name, api_key}} 映射 (T41)
    case ollamaQuotaAccounts
    /// 顶层 `googleOneQuotaAccounts` = {accountID: {display_name, is_active}} 映射 (T62/T63)
    case googleOneQuotaAccounts
    /// 顶层 `codebuddyQuotaAccounts` = {accountID: {display_name, access_token, ...}} 映射 (T66);
    /// 零配置跟随本机 CodeBuddy CLI 登录态, 每轮现读注入, 令牌不落盘.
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

/// 单一 provider 的注册描述: 凭证账户, 注入形状, configured 规则.
public struct ProviderDescriptor: Sendable, Equatable {
    public let id: SubscriptionProviderID
    /// Keychain account 键列表; Codex 为空 (v2 分账号键由 CodexCredentialStore 管理).
    public let credentialAccounts: [String]
    public let injectionKind: InjectionKind
    public let configuredRule: ConfiguredRule

    public init(
        id: SubscriptionProviderID,
        credentialAccounts: [String],
        injectionKind: InjectionKind,
        configuredRule: ConfiguredRule
    ) {
        self.id = id
        self.credentialAccounts = credentialAccounts
        self.injectionKind = injectionKind
        self.configuredRule = configuredRule
    }
}

// MARK: - ProviderRegistry

/// 订阅 provider 注册表. 新增 provider 时优先在此登记, 再补注入/探测实现.
public enum ProviderRegistry {
    /// 全部 provider 描述, 顺序与 `SubscriptionProviderID.allCases` 一致.
    public static var all: [ProviderDescriptor] {
        SubscriptionProviderID.allCases.map(descriptor(for:))
    }

    /// 按 id 取描述; 每个 `SubscriptionProviderID` 必须有登记.
    public static func descriptor(for id: SubscriptionProviderID) -> ProviderDescriptor {
        switch id {
        case .kimi:
            return ProviderDescriptor(
                id: .kimi,
                credentialAccounts: [SubscriptionCredentialAccount.kimiAPIKey],
                injectionKind: .kimiAPIKeyEnv,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .deepseek:
            return ProviderDescriptor(
                id: .deepseek,
                credentialAccounts: [SubscriptionCredentialAccount.deepseekAPIKey],
                injectionKind: .deepseekAPIKeyEnv,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .volcengine:
            return ProviderDescriptor(
                id: .volcengine,
                credentialAccounts: [
                    SubscriptionCredentialAccount.volcengineAccessKey,
                    SubscriptionCredentialAccount.volcengineSecretKey,
                ],
                injectionKind: .volcengineUsageScriptKeys,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .zhipu:
            return ProviderDescriptor(
                id: .zhipu,
                credentialAccounts: [
                    SubscriptionCredentialAccount.zhipuAPIKey,
                    SubscriptionCredentialAccount.zhipuBaseURL,
                ],
                injectionKind: .zhipuAPIKeyEnv,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .codex:
            return ProviderDescriptor(
                id: .codex,
                // v2 分账号键不在此枚举; 旧整体库键只供迁移, 不得作为运行时目标.
                credentialAccounts: [],
                injectionKind: .codexQuotaAccounts,
                configuredRule: .codexHasConfiguredRecords
            )
        case .claude:
            return ProviderDescriptor(
                id: .claude,
                credentialAccounts: [SubscriptionCredentialAccount.claudeOAuth],
                injectionKind: .claudeMetaEnabledPlusOptionalOAuth,
                configuredRule: .claudeAppOrLocalProbe
            )
        case .grok:
            return ProviderDescriptor(
                id: .grok,
                credentialAccounts: [SubscriptionCredentialAccount.grokOAuth],
                injectionKind: .grokMetaEnabledPlusOptionalOAuth,
                configuredRule: .grokAppOrLocalProbe
            )
        case .opencodeGo:
            return ProviderDescriptor(
                id: .opencodeGo,
                credentialAccounts: [SubscriptionCredentialAccount.opencodeGoOAuth],
                injectionKind: .opencodeGoQuotaAccounts,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .stepfun:
            return ProviderDescriptor(
                id: .stepfun,
                credentialAccounts: [SubscriptionCredentialAccount.stepfunToken],
                injectionKind: .stepfunQuotaAccounts,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .jev:
            return ProviderDescriptor(
                id: .jev,
                credentialAccounts: [SubscriptionCredentialAccount.jevAPIKey],
                injectionKind: .jevAPIKeyEnv,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .cline:
            return ProviderDescriptor(
                id: .cline,
                credentialAccounts: [SubscriptionCredentialAccount.clineAPIKey],
                injectionKind: .clineQuotaAccounts,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .grokBot:
            return ProviderDescriptor(
                id: .grokBot,
                credentialAccounts: [SubscriptionCredentialAccount.grokBotAccount],
                injectionKind: .grokBotQuotaAccounts,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .ollama:
            return ProviderDescriptor(
                id: .ollama,
                credentialAccounts: [SubscriptionCredentialAccount.ollamaAPIKey],
                injectionKind: .ollamaQuotaAccounts,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .googleOne:
            return ProviderDescriptor(
                id: .googleOne,
                credentialAccounts: [SubscriptionCredentialAccount.googleOneAccount],
                injectionKind: .googleOneQuotaAccounts,
                configuredRule: .allCredentialAccountsNonEmpty
            )
        case .codebuddy:
            return ProviderDescriptor(
                id: .codebuddy,
                credentialAccounts: [],
                injectionKind: .codebuddyQuotaAccounts,
                configuredRule: .codebuddyLocalProbe
            )
        }
    }
}
