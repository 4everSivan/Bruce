import Foundation

// MARK: - AccountCredentialPreview

/// 供 macOS「配置账号」页只读展示的非敏感凭据配置摘要 (C288).
/// 绝不向界面暴露完整 API Key / Access Key / Secret Key / OAuth Token,
/// 仅输出脱敏尾号、站点选择、Workspace ID、CLI 来源或脱敏身份标识.
public struct AccountCredentialPreview: Equatable, Sendable {
    public let maskedAPIKey: String?
    public let maskedAccessKey: String?
    public let hasSecretKey: Bool
    public let workspaceId: String?
    public let zhipuSiteIsCN: Bool?
    public let cliSourceSummary: String?
    public let oauthIdentity: String?
    public private(set) var updatedAt: Date?

    public init(
        maskedAPIKey: String? = nil,
        maskedAccessKey: String? = nil,
        hasSecretKey: Bool = false,
        workspaceId: String? = nil,
        zhipuSiteIsCN: Bool? = nil,
        cliSourceSummary: String? = nil,
        oauthIdentity: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.maskedAPIKey = maskedAPIKey
        self.maskedAccessKey = maskedAccessKey
        self.hasSecretKey = hasSecretKey
        self.workspaceId = workspaceId
        self.zhipuSiteIsCN = zhipuSiteIsCN
        self.cliSourceSummary = cliSourceSummary
        self.oauthIdentity = oauthIdentity
        self.updatedAt = updatedAt
    }

    /// 脱敏遮罩: 超过 8 位保留前 5 位 + 后 4 位, 短串仅保留前 2 位; 空串返回 nil.
    public static func maskSecret(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count <= 8 {
            return "\(trimmed.prefix(2))••••••"
        }
        return "\(trimmed.prefix(5))•••••••\(trimmed.suffix(4))"
    }

    /// 邮箱脱敏: 保留本地段前 3 位 (短于 3 位保留 1 位) + `***@域名`, 非邮箱保留前 4 位.
    public static func maskEmail(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
            let local = String(parts[0])
            let keep = local.count >= 4 ? 3 : 1
            return "\(local.prefix(keep))***@\(parts[1])"
        }
        return "\(trimmed.prefix(4))***"
    }

    /// 从通用多账号存储记录解析非敏感配置摘要.
    public static func from(
        provider: SubscriptionProviderID,
        record: ProviderAccountRecord
    ) -> AccountCredentialPreview {
        let raw = record.credentialJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        var preview = ProviderRegistry.descriptor(for: provider).credential.preview(raw, record.accountID)
        preview.updatedAt = record.updatedAt
        return preview
    }

    /// API Key 类: 按已解析的密钥脱敏; 解析不出时按原文脱敏, 让用户认得出是哪条.
    static func apiKey(_ raw: String, parsed: StoredCredentialParser.Parsed?) -> AccountCredentialPreview {
        var key = raw
        if case let .apiKey(value)? = parsed { key = value }
        return AccountCredentialPreview(maskedAPIKey: maskSecret(key))
    }

    /// 从 Codex v2 账号记录解析非敏感配置摘要.
    public static func from(codexRecord: CodexAccountRecord) -> AccountCredentialPreview {
        let identity = codexRecord.email.flatMap(maskEmail)
            ?? String(codexRecord.accountID.prefix(8))
        return AccountCredentialPreview(
            oauthIdentity: identity,
            updatedAt: codexRecord.updatedAt
        )
    }

    static func grokBotIdentity(from raw: String) -> String? {
        guard let dict = CredentialJSON.object(from: raw) else { return nil }
        if let email = dict["email"] as? String, let masked = maskEmail(email) {
            return masked
        }
        if let sub = dict["sub"] as? String, !sub.isEmpty {
            let tail = sub.split(separator: "|").last.map(String.init) ?? sub
            return "\(tail.prefix(8))***"
        }
        return nil
    }
}
