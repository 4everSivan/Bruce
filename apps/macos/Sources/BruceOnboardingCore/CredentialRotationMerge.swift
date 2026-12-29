import Foundation

// MARK: - CredentialRotationUpdate

/// Collector credentialUpdates 条目 (对照 Rust Bridge credential update contract).
/// 只构造自 kind=oauthTokens 且 operation=replace 的条目;
/// tokens 已按 collector 白名单过滤为字符串键值.
public struct CredentialRotationUpdate: Equatable, Sendable {
    public let provider: String
    public let accountId: String
    public let tokens: [String: String]

    public init(provider: String, accountId: String, tokens: [String: String]) {
        self.provider = provider
        self.accountId = accountId
        self.tokens = tokens
    }
}

// MARK: - CredentialRotationMerge

/// Collector 轮换令牌写回 Keychain 的纯合并逻辑.
/// 结构对齐 Rust Collector 的消费方式.
/// 输出 JSON 使用 sortedKeys 保证稳定.
/// Codex 不在此写回: 令牌链由 CodexTokenManager 独占持有并持久化,
/// 不消费 Collector 的 rotation 条目 (任务 6 起).
public enum CredentialRotationMerge {
    /// 允许写回的令牌键, 与 Rust Bridge 的白名单一致.
    private static let allowedKeys: Set<String> = [
        "access_token", "refresh_token", "id_token", "expiry",
    ]

    /// 是否支持按账号 (accountId) 写回轮换令牌.
    /// 多账号 provider 均返回 true; 未知 provider 返回 false.
    public static func supportsAccountScopedRotation(forProvider provider: String) -> Bool {
        switch provider {
        case "deepseek", "volcengine", "claude", "grok", "grok-bot", "grokBot":
            return true
        default:
            return false
        }
    }

    /// 把轮换令牌合并进 provider 的多账号 per-account record 的 credentialJSON.
    /// accountId 在 index 中必须存在; 更新后保存 record, 返回新 credentialJSON.
    /// 各家的合并方式见 `ProviderRegistry`; API Key 类与不落盘的服务不接受写回, 返回 nil.
    public static func mergedAccountJSON(
        existingCredentialJSON: String?,
        update: CredentialRotationUpdate,
        providerID: SubscriptionProviderID
    ) -> String? {
        let tokens = update.tokens.filter { key, value in
            allowedKeys.contains(key) && !value.isEmpty
        }
        guard !tokens.isEmpty else { return nil }

        return ProviderRegistry.descriptor(for: providerID).credential.rotate?(existingCredentialJSON, tokens)
    }

    /// 令牌直接写入顶层键.
    @Sendable static func topLevel(existing: String?, tokens: [String: String]) -> String? {
        let root = (CredentialJSON.object(from: existing) ?? [:]).merging(tokens) { _, new in new }
        return CredentialJSON.text(from: root)
    }

    /// T40: Grok Bot 更新 accessToken / expiry; 服务端不轮换 refresh_token 时保留既有 refreshToken.
    @Sendable static func grokBot(existing: String?, tokens: [String: String]) -> String? {
        var root = CredentialJSON.object(from: existing) ?? [:]
        if let access = tokens["access_token"] {
            root["accessToken"] = access
            root.removeValue(forKey: "access_token")
        }
        if let refresh = tokens["refresh_token"] {
            root["refreshToken"] = refresh
            root.removeValue(forKey: "refresh_token")
        }
        if let expiry = tokens["expiry"] { root["expiry"] = expiry }
        return CredentialJSON.text(from: root)
    }

    /// C171: 首次写回零配置 claude-cli 账号时尚无已存记录, 也必须落成嵌套
    /// claudeAiOauth —— Collector 只从嵌套条目读取令牌, 只写顶层键等于把轮换后的
    /// refresh token 存在读不到的位置.
    @Sendable static func claude(existing: String?, tokens: [String: String]) -> String? {
        var root = (CredentialJSON.object(from: existing) ?? [:]).merging(tokens) { _, new in new }
        let nestedKey = root["claudeAiOauth"] == nil && root["claude.ai_oauth"] is [String: Any]
            ? "claude.ai_oauth"
            : "claudeAiOauth"
        var oauth = (root[nestedKey] as? [String: Any]) ?? [:]
        if let access = tokens["access_token"] { oauth["accessToken"] = access }
        if let refresh = tokens["refresh_token"] { oauth["refreshToken"] = refresh }
        if let expiry = tokens["expiry"], let secs = Double(expiry) {
            oauth["expiresAt"] = Int64(secs * 1000)
        }
        root[nestedKey] = oauth
        return CredentialJSON.text(from: root)
    }
}
