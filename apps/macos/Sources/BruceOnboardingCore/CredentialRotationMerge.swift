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
        case "deepseek", "volcengine", "claude", "grok", "grok-bot", "grokBot", "google-one", "googleOne", "google_one":
            return true
        default:
            return false
        }
    }

    /// 把轮换令牌合并进 provider 的多账号 per-account record 的 credentialJSON.
    /// accountId 在 index 中必须存在; 更新后保存 record, 返回新 credentialJSON.
    /// 凭证格式按 provider 组装: Kimi/Claude/Grok 为 JSON,
    /// DeepSeek 为纯字符串, 火山为 {"accessKey","secretKey"}.
    public static func mergedAccountJSON(
        existingCredentialJSON: String?,
        update: CredentialRotationUpdate,
        providerID: SubscriptionProviderID
    ) -> String? {
        let tokens = update.tokens.filter { key, value in
            allowedKeys.contains(key) && !value.isEmpty
        }
        guard !tokens.isEmpty else { return nil }

        switch providerID {
        case .kimi, .zhipu, .jev, .cline, .stepfun, .ollama:
            // Kimi / 智谱 / Jev / Cline / StepFun / Ollama API key 不参与 OAuth 轮换, 无令牌写回.
            return nil

        case .grokBot:
            // T40: Grok Bot 独立 OAuth 令牌轮换: 更新 accessToken / expiry, 服务端不轮换
            // refresh_token 时保留既有 refreshToken.
            var root: [String: Any] = [:]
            if let existingCredentialJSON,
               let data = existingCredentialJSON.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data),
               let dict = object as? [String: Any] {
                root = dict
            }
            if let access = tokens["access_token"] {
                root["accessToken"] = access
                root.removeValue(forKey: "access_token")
            }
            if let refresh = tokens["refresh_token"] {
                root["refreshToken"] = refresh
                root.removeValue(forKey: "refresh_token")
            }
            if let expiry = tokens["expiry"] {
                root["expiry"] = expiry
            }
            return Self.jsonString(from: root)

        case .claude:
            var root: [String: Any] = [:]
            if let existingCredentialJSON,
               let data = existingCredentialJSON.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data),
               let dict = object as? [String: Any] {
                root = dict
            }
            for (key, value) in tokens { root[key] = value }
            // C171: 首次写回零配置 claude-cli 账号时尚无已存记录, 也必须落成嵌套
            // claudeAiOauth —— Collector 只从嵌套条目读取令牌, 只写顶层键等于把轮换后的
            // refresh token 存在读不到的位置.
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
            return Self.jsonString(from: root)

        case .grok, .opencodeGo:
            // scope 映射同构 JSON, 直接合并顶层
            var root: [String: Any] = [:]
            if let existingCredentialJSON,
               let data = existingCredentialJSON.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data),
               let dict = object as? [String: Any] {
                root = dict
            }
            for (key, value) in tokens { root[key] = value }
            return Self.jsonString(from: root)

        case .deepseek:
            // 纯字符串 API key: 轮换令牌取 access_token 或 refresh_token
            let key = tokens["access_token"] ?? tokens["refresh_token"]
            return key

        case .volcengine:
            var root: [String: Any] = [:]
            if let existingCredentialJSON,
               let data = existingCredentialJSON.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data),
               let dict = object as? [String: Any] {
                root = dict
            }
            if let ak = tokens["access_token"] { root["accessKey"] = ak }
            if let sk = tokens["refresh_token"] { root["secretKey"] = sk }
            return Self.jsonString(from: root)

        case .codex:
            return nil

        case .googleOne:
            // T63: Google One AI 活跃槽 agy 续期后写回新 access_token / expiry_timestamp,
            // 保留既有 email / refresh_token / project_id / unified / slot 元数据.
            var root: [String: Any] = [:]
            if let existingCredentialJSON,
               let data = existingCredentialJSON.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data),
               let dict = object as? [String: Any] {
                root = dict
            }
            if let access = tokens["access_token"] {
                root["access_token"] = access
            }
            if let refresh = tokens["refresh_token"] {
                root["refresh_token"] = refresh
            }
            if let expiry = tokens["expiry"], let secs = Int64(expiry) {
                root["expiry_timestamp"] = secs
            }
            return Self.jsonString(from: root)
        }
    }

    private static func jsonString(from dict: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict, options: [.sortedKeys]
        ), let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        return json
    }

}
