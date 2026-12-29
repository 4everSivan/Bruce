import Foundation

// MARK: - StoredCredentialCheck

/// 已存凭证能否使用的判断.
package enum StoredCredentialCheck: Sendable {
    /// 看内容即有结论.
    case status(SubscriptionVerificationStatus)
    /// 内容可读, 还要向服务试查一次.
    case online(@Sendable (ProviderConnectionVerifier) async -> SubscriptionVerificationStatus)
    /// 内容读不出来, 需要用户处理.
    case unusable(message: String)
    /// 该服务的账号不在通用存储中, 由专门流程校验.
    case unsupported

    /// OAuth 类凭证: 刷新令牌仍有效时照常放行 (C059), 实际查询失败才要求重新登录.
    static func evaluated(
        _ status: SubscriptionCredentialStatus, unusable message: String
    ) -> StoredCredentialCheck {
        switch status {
        case .valid, .refreshPending: return .status(.ok)
        case .expired: return .status(.needsRelogin)
        case .missing, .malformed: return .unusable(message: message)
        }
    }
}

// MARK: - StoredCredentialFormat

/// 一家服务已存凭证 (`ProviderAccountRecord.credentialJSON`) 的读写规则 (C320).
/// 未给出的能力表示该服务没有, 通用流程据此跳过.
package struct StoredCredentialFormat: Sendable {
    /// 取出结构化密钥; OAuth 类返回 nil.
    var parse: @Sendable (String) -> StoredCredentialParser.Parsed? = { _ in nil }
    /// 旧单条键的值 (顺序同 `credentialAccounts`) 改存为账号记录; nil 表示没有需要迁移的旧键.
    var adoptLegacy: (@Sendable ([String]) -> (accountID: String, credentialJSON: String))?
    /// 设置页的脱敏摘要, 输入已去首尾空白.
    var preview: @Sendable (_ raw: String, _ accountID: String) -> AccountCredentialPreview
    /// 并入 Collector 轮换出的令牌; nil 表示不接受写回.
    var rotate: (@Sendable (_ existing: String?, _ tokens: [String: String]) -> String?)?
    package var check: @Sendable (String) -> StoredCredentialCheck = { _ in .unsupported }
    /// 交给 Collector 的字段 (不含 `display_name`); 返回 nil 时跳过该账号.
    package var bridgeFields: @Sendable (String) -> [String: JSONValue]? = { _ in nil }

    /// 凭证就是一把 API Key 原文.
    static func plainKey(
        accountID: @escaping @Sendable (String) -> String,
        check: @escaping @Sendable (String) -> StoredCredentialCheck,
        rotate: (@Sendable (String?, [String: String]) -> String?)? = nil,
        bridgeFields: @escaping @Sendable (String) -> [String: JSONValue]? = { ["api_key": .string($0)] }
    ) -> StoredCredentialFormat {
        StoredCredentialFormat(
            parse: StoredCredentialParser.plainKey,
            adoptLegacy: { (accountID($0[0]), $0[0]) },
            preview: { raw, _ in .apiKey(raw, parsed: StoredCredentialParser.plainKey(raw)) },
            rotate: rotate,
            check: check,
            bridgeFields: bridgeFields
        )
    }

    /// OAuth JSON 整体交给 Collector.
    static let oauthBridgeFields: @Sendable (String) -> [String: JSONValue]? = { raw in
        JSONValue.object(parsing: raw).map { ["oauth": $0] }
    }
}

// MARK: - CredentialJSON

/// 凭证文本与字典互转. 写出时键排序, 同一内容总得到同一文本.
enum CredentialJSON {
    static func object(from text: String?) -> [String: Any]? {
        guard let text, let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else {
            return nil
        }
        return object as? [String: Any]
    }

    static func text(from object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// 早期版本用 `api_key`, 现行格式用 `apiKey`.
    static func apiKey(in object: [String: Any]) -> String? {
        (object["apiKey"] as? String) ?? (object["api_key"] as? String)
    }
}
