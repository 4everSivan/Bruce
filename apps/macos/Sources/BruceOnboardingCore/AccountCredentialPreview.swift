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
    public let updatedAt: Date?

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
        switch provider {
        case .kimi, .deepseek, .cline, .ollama, .stepfun, .jev:
            let key: String?
            if case let .apiKey(parsed) = StoredCredentialParser.parse(
                provider: provider, credentialJSON: raw
            ) {
                key = parsed
            } else {
                key = raw.isEmpty ? nil : raw
            }
            return AccountCredentialPreview(
                maskedAPIKey: key.flatMap(maskSecret),
                updatedAt: record.updatedAt
            )

        case .volcengine:
            if case let .akSk(ak, sk) = StoredCredentialParser.parse(
                provider: .volcengine, credentialJSON: raw
            ) {
                return AccountCredentialPreview(
                    maskedAccessKey: maskSecret(ak),
                    hasSecretKey: !sk.isEmpty,
                    updatedAt: record.updatedAt
                )
            }
            return AccountCredentialPreview(updatedAt: record.updatedAt)

        case .zhipu:
            if case let .zhipu(key, baseURL) = StoredCredentialParser.parse(
                provider: .zhipu, credentialJSON: raw
            ) {
                let isCN = !baseURL.lowercased().contains("api.z.ai")
                return AccountCredentialPreview(
                    maskedAPIKey: maskSecret(key),
                    zhipuSiteIsCN: isCN,
                    updatedAt: record.updatedAt
                )
            }
            return AccountCredentialPreview(
                maskedAPIKey: maskSecret(raw),
                zhipuSiteIsCN: true,
                updatedAt: record.updatedAt
            )

        case .opencodeGo:
            if let dict = jsonObject(from: raw) {
                let apiKey = (dict["apiKey"] as? String) ?? (dict["api_key"] as? String) ?? ""
                let workspace = (dict["workspaceId"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return AccountCredentialPreview(
                    maskedAPIKey: maskSecret(apiKey),
                    workspaceId: (workspace?.isEmpty == false) ? workspace : nil,
                    updatedAt: record.updatedAt
                )
            }
            return AccountCredentialPreview(
                maskedAPIKey: maskSecret(raw),
                updatedAt: record.updatedAt
            )

        case .claude:
            let hasOAuthEnvelope = jsonObject(from: raw)?["claudeAiOauth"] != nil
                || jsonObject(from: raw)?["claude.ai_oauth"] != nil
            let summary = hasOAuthEnvelope
                ? "本机 Claude CLI（静默只读）"
                : "已保存凭证"
            return AccountCredentialPreview(
                cliSourceSummary: summary,
                updatedAt: record.updatedAt
            )

        case .grok:
            let hasAuthEnvelope = jsonObject(from: raw) != nil
            let summary = hasAuthEnvelope
                ? "本机 Grok CLI（静默只读）"
                : "已保存凭证"
            return AccountCredentialPreview(
                cliSourceSummary: summary,
                updatedAt: record.updatedAt
            )

        case .grokBot:
            let identity = extractGrokBotIdentity(from: raw)
                ?? String(record.accountID.prefix(8))
            return AccountCredentialPreview(
                oauthIdentity: identity,
                updatedAt: record.updatedAt
            )

        case .codex:
            return AccountCredentialPreview(
                oauthIdentity: String(record.accountID.prefix(8)),
                updatedAt: record.updatedAt
            )

        case .googleOne:
            let parsed = GoogleOneIdentity.parseStoredJSON(raw)
            let identity = parsed.flatMap { maskEmail($0.email) } ?? String(record.accountID.prefix(8))
            let sourceSummary = "Antigravity CLI"
            return AccountCredentialPreview(
                cliSourceSummary: sourceSummary,
                oauthIdentity: identity,
                updatedAt: record.updatedAt
            )

        case .codebuddy:
            // 零配置跟随 provider, 无持久账号记录; 摘要只标识只读来源.
            return AccountCredentialPreview(
                cliSourceSummary: "本机 CodeBuddy CLI（只读）",
                updatedAt: record.updatedAt
            )
        }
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

    private static func jsonObject(from json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            return nil
        }
        return dict
    }

    private static func extractGrokBotIdentity(from raw: String) -> String? {
        guard let dict = jsonObject(from: raw) else { return nil }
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
