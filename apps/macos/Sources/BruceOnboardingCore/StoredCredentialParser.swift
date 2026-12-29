import Foundation

// MARK: - StoredCredentialParser

/// 解析 `ProviderAccountStore` 中持久化的 `credentialJSON`, 供「重新验证」复用已存凭证.
/// 每家用哪一种形态见 `ProviderRegistry`; Claude / Grok / OpenCode 等 OAuth 形态
/// 重新验证走对应 Evaluator, 本法返回 nil.
public enum StoredCredentialParser {
    /// 解析出的结构化凭证形态.
    public enum Parsed: Equatable {
        case apiKey(String)
        case akSk(accessKey: String, secretKey: String)
        case zhipu(apiKey: String, baseURL: String)
    }

    /// 按 provider 解析 `credentialJSON`; 非法 JSON / 缺字段 / OAuth 形态返回 nil.
    public static func parse(
        provider: SubscriptionProviderID,
        credentialJSON: String
    ) -> Parsed? {
        ProviderRegistry.descriptor(for: provider).credential.parse(credentialJSON)
    }

    /// 整段文本就是 API Key.
    @Sendable static func plainKey(_ raw: String) -> Parsed? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : .apiKey(key)
    }

    /// Jev: `{"apiKey","balance"}`, 或 API Key 原文.
    @Sendable static func jevKey(_ raw: String) -> Parsed? {
        plainKey(CredentialJSON.object(from: raw).flatMap(CredentialJSON.apiKey) ?? raw)
    }

    /// 火山引擎: `{"accessKey","secretKey"}`.
    @Sendable static func volcengineKeys(_ raw: String) -> Parsed? {
        guard let object = CredentialJSON.object(from: raw),
              let accessKey = object["accessKey"] as? String,
              let secretKey = object["secretKey"] as? String,
              !accessKey.isEmpty, !secretKey.isEmpty else {
            return nil
        }
        return .akSk(accessKey: accessKey, secretKey: secretKey)
    }

    /// 智谱: `{"api_key","base_url"}`.
    @Sendable static func zhipuKey(_ raw: String) -> Parsed? {
        guard let object = CredentialJSON.object(from: raw),
              let key = object["api_key"] as? String,
              let baseURL = object["base_url"] as? String,
              !key.isEmpty, !baseURL.isEmpty else {
            return nil
        }
        return .zhipu(apiKey: key, baseURL: baseURL)
    }

    /// Grok auth.json 中的 key (用于生成 accountID).
    /// C255: 字典遍历顺序不稳定, 按 scope 排序保证同一 JSON 总生成同一 accountID.
    package static func grokKey(from json: String) -> String? {
        let object = CredentialJSON.object(from: json) ?? [:]
        return object.keys.sorted().lazy
            .compactMap { (object[$0] as? [String: Any])?["key"] as? String }
            .first { !$0.isEmpty }
    }
}
