import Foundation

// MARK: - SubscriptionProviderID

/// 订阅额度 provider 标识. 持久化为配置字典键和 Keychain account 前缀.
public enum SubscriptionProviderID: String, Codable, Sendable, CaseIterable {
    case kimi
    case deepseek
    case volcengine
    case zhipu
    case codex
    case claude
    case grok
    case opencodeGo
    case stepfun
    case jev
    case cline
    /// Grok Bot 订阅周用量 (T40): 独立 PKCE OAuth 登录 + 在线查额与自动刷新.
    case grokBot
    /// Ollama 订阅额度 (T41): API Key 直连 /api/balance + /api/me.
    case ollama
    /// Google One AI 订阅额度 (T62/T63): 官方 CLI 托管登录与双池查额.
    case googleOne
    /// CodeBuddy 订阅积分 (T66): 本机 CodeBuddy CLI 登录态零配置跟随, 令牌不落盘.
    case codebuddy
}

// MARK: - SubscriptionVerificationStatus

/// 订阅 provider 的验证状态. failed 携带可诊断原因.
public enum SubscriptionVerificationStatus: Codable, Equatable, Sendable {
    case none
    case ok
    case failed(reason: String)
    case needsRelogin
}

// MARK: - SubscriptionProviderConfiguration

/// 单个订阅 provider 的非敏感配置. 凭证本体存 Keychain, 不进入此结构.
public struct SubscriptionProviderConfiguration: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var lastVerifiedAt: String?
    public var verificationStatus: SubscriptionVerificationStatus

    public init(
        enabled: Bool = false,
        lastVerifiedAt: String? = nil,
        verificationStatus: SubscriptionVerificationStatus = .none
    ) {
        self.enabled = enabled
        self.lastVerifiedAt = lastVerifiedAt
        self.verificationStatus = verificationStatus
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case lastVerifiedAt
        case verificationStatus
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        lastVerifiedAt = try container.decodeIfPresent(String.self, forKey: .lastVerifiedAt)
        verificationStatus = try container.decodeIfPresent(
            SubscriptionVerificationStatus.self, forKey: .verificationStatus
        ) ?? .none
        // 旧配置遗留的 usageTrackingID (账本追踪边界, C020 已移除) 由
        // JSONDecoder 忽略未知键, 无需迁移代码.
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encodeIfPresent(lastVerifiedAt, forKey: .lastVerifiedAt)
        try container.encode(verificationStatus, forKey: .verificationStatus)
    }
}

// MARK: - ModelPricingOverride

/// 模型单价人工校准项. 未设置的单价项自动继承内置基准.
public struct ModelPricingOverride: Codable, Equatable, Sendable {
    public var inputPricePerMillion: Double?
    public var outputPricePerMillion: Double?
    public var cacheReadPricePerMillion: Double?
    public var currency: String?
    public var note: String?

    public init(
        inputPricePerMillion: Double? = nil,
        outputPricePerMillion: Double? = nil,
        cacheReadPricePerMillion: Double? = nil,
        currency: String? = nil,
        note: String? = nil
    ) {
        self.inputPricePerMillion = inputPricePerMillion
        self.outputPricePerMillion = outputPricePerMillion
        self.cacheReadPricePerMillion = cacheReadPricePerMillion
        self.currency = currency
        self.note = note
    }
}
