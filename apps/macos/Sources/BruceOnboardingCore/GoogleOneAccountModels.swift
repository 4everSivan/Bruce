import Foundation

/// Bruce records identity metadata only. Authentication belongs to the official client.
public struct GoogleOneIdentity: Equatable, Sendable {
    public let email: String
    public var accountID: String { ProviderAccountIDGenerator.googleOneAccountID(email: email) }
    public var defaultShortLabel: String { String(email.prefix(while: { $0 != "@" })) }

    public init?(email: String) {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = normalized.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
              normalized.utf8.count <= 254, normalized.allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber || ".-_+@%".contains($0))
              }) else { return nil }
        self.email = normalized
    }

    public func toStoredJSON() -> String {
        #"{"email":"\#(email)"}"#
    }

    public static func parseStoredJSON(_ raw: String) -> Self? {
        struct Metadata: Decodable { let email: String }
        guard let value = try? JSONDecoder().decode(Metadata.self, from: Data(raw.utf8)) else { return nil }
        return Self(email: value.email)
    }
}

/// 单个 Google One AI 账号的本机 OAuth 凭据快照 (C299 起恢复保存).
///
/// 与 Antigravity 2.40+ 统一会话槽 (`gemini` / `antigravity-unified`)、旧槽 (`gemini` /
/// `antigravity`) 及 `~/.gemini/antigravity-cli/antigravity-oauth-token` 的结构双向兼容：
/// 钥匙串值为 `go-keyring-base64:<base64(JSON)>`，JSON 内层 `token` 对象携带
/// `access_token` / `refresh_token` / `token_type` / `expiry`。仅保存快照并原样写回，
/// 不自行刷新或签发 Google token。
public struct GoogleOneStoredCredential: Equatable, Sendable {
    public static let keychainService = "gemini"
    public static let unifiedSlotAccount = "antigravity-unified"
    public static let legacySlotAccount = "antigravity"
    public static let goKeyringBase64Prefix = "go-keyring-base64:"

    public var email: String
    public var accessToken: String
    public var refreshToken: String?
    public var tokenType: String?
    public var expiryTimestamp: Int64?
    public var idToken: String?
    public var projectID: String?
    public var unified: Bool
    public var tierDisplayName: String?
    public var writerID: String?
    public var authMethod: String?

    public var accountID: String { ProviderAccountIDGenerator.googleOneAccountID(email: email) }
    public var defaultShortLabel: String { String(email.prefix(while: { $0 != "@" })) }
    public var hasStoredTokens: Bool {
        !accessToken.isEmpty || (refreshToken?.isEmpty == false)
    }
    public var isSwitchable: Bool {
        !accessToken.isEmpty && (refreshToken?.isEmpty == false)
    }
    public var identity: GoogleOneIdentity {
        GoogleOneIdentity(email: email) ?? GoogleOneIdentity(email: "invalid@example.invalid")!
    }

    public init?(
        email: String,
        accessToken: String,
        refreshToken: String? = nil,
        tokenType: String? = nil,
        expiryTimestamp: Int64? = nil,
        idToken: String? = nil,
        projectID: String? = nil,
        unified: Bool,
        tierDisplayName: String? = nil,
        writerID: String? = nil,
        authMethod: String? = nil
    ) {
        guard let identity = GoogleOneIdentity(email: email) else { return nil }
        let access = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let refresh = refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !access.isEmpty || (refresh?.isEmpty == false) else { return nil }
        self.email = identity.email
        self.accessToken = access
        self.refreshToken = (refresh?.isEmpty == false) ? refresh : nil
        self.tokenType = tokenType?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expiryTimestamp = expiryTimestamp
        self.idToken = (idToken?.isEmpty == false) ? idToken : nil
        self.projectID = (projectID?.isEmpty == false) ? projectID : nil
        self.unified = unified
        self.tierDisplayName = tierDisplayName
        self.writerID = writerID
        self.authMethod = authMethod
    }

    /// 写入 Bruce `ProviderAccountRecord.credentialJSON` 的 0600 本地快照.
    public func toStoredJSON() -> String {
        var dict: [String: Any] = [
            "email": email,
            "access_token": accessToken,
            "unified": unified,
        ]
        if let refreshToken { dict["refresh_token"] = refreshToken }
        if let tokenType { dict["token_type"] = tokenType }
        if let expiryTimestamp { dict["expiry_timestamp"] = expiryTimestamp }
        if let idToken { dict["id_token"] = idToken }
        if let projectID { dict["project_id"] = projectID }
        if let tierDisplayName { dict["tier_display_name"] = tierDisplayName }
        if let writerID { dict["writer_id"] = writerID }
        if let authMethod { dict["auth_method"] = authMethod }
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    /// 解析 Bruce 本地快照；仅含 `email` 的旧记录返回 nil.
    public static func parseStoredJSON(_ raw: String) -> Self? {
        guard let object = jsonObject(from: raw),
              object["access_token"] != nil || object["refresh_token"] != nil else { return nil }
        return decodeObject(object, unified: (object["unified"] as? Bool) ?? false)
    }

    /// 从钥匙串值 (`go-keyring-base64:<base64(JSON)>` 或纯 JSON) 解码.
    public static func decodeKeychainSecret(_ raw: String, unified: Bool) -> Self? {
        guard let jsonText = decodeKeychainPayloadJSON(raw),
              let object = jsonObject(from: jsonText) else { return nil }
        return decodeObject(object, unified: unified)
    }

    /// 解码 `go-keyring-base64:` / 纯 JSON 为可再次解析的 UTF-8 JSON 文本.
    public static func decodeKeychainPayloadJSON(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix(goKeyringBase64Prefix) {
            let encoded = String(trimmed.dropFirst(goKeyringBase64Prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let data = Data(base64Encoded: encoded, options: [.ignoreUnknownCharacters]),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return text
        }
        return trimmed
    }

    /// 将目标快照合并进 unified 槽 JSON（保留既有 `auth_method` / `tier_display_name` /
    /// `writer_id` 等字段，只更新 token、`id_token_email` 与 `id_token`）.
    public func unifiedKeychainSecret(existingJSON: String?) -> String? {
        var object: [String: Any]
        if let existingJSON,
           let data = existingJSON.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object = parsed
        } else {
            object = [
                "auth_method": authMethod ?? "consumer",
                "unified": true,
                "id_token_email": email,
                "token": [String: Any](),
            ]
        }
        var token = object["token"] as? [String: Any] ?? [:]
        token["access_token"] = accessToken
        if let refreshToken { token["refresh_token"] = refreshToken }
        token["token_type"] = tokenType ?? "Bearer"
        token["expiry"] = Self.formatExpiry(expiryTimestamp ?? (Int64(Date().timeIntervalSince1970) + 3600))
        object["token"] = token
        object["unified"] = true
        object["id_token_email"] = email
        if object["auth_method"] == nil {
            object["auth_method"] = authMethod ?? "consumer"
        }
        if let idToken {
            object["id_token"] = idToken
        } else {
            object.removeValue(forKey: "id_token")
        }
        if let tierDisplayName, !tierDisplayName.isEmpty, object["tier_display_name"] == nil {
            object["tier_display_name"] = tierDisplayName
        }
        return Self.encodeGoKeyringJSON(object)
    }

    /// 旧槽 (`gemini` / `antigravity`) 的完整 `go-keyring-base64:` 载荷.
    public func legacyKeychainSecret() -> String? {
        Self.encodeGoKeyringJSON(filePayloadObject())
    }

    /// `~/.gemini/antigravity-cli/antigravity-oauth-token` 与 jetski 回退文件 JSON.
    public func filePayloadJSON() -> String? {
        guard let data = try? JSONSerialization.data(
            withJSONObject: filePayloadObject(),
            options: [.sortedKeys, .prettyPrinted]
        ), let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    private func filePayloadObject() -> [String: Any] {
        var token: [String: Any] = [
            "access_token": accessToken,
            "token_type": tokenType ?? "Bearer",
            "expiry": Self.formatExpiry(expiryTimestamp ?? (Int64(Date().timeIntervalSince1970) + 3600)),
            "expires_in": 3599,
        ]
        if let refreshToken { token["refresh_token"] = refreshToken }
        var object: [String: Any] = [
            "token": token,
            "auth_method": authMethod ?? "consumer",
            "id_token_email": email,
        ]
        if let idToken {
            object["id_token"] = idToken
        } else {
            object["id_token"] = NSNull()
        }
        return object
    }

    private static func encodeGoKeyringJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        return goKeyringBase64Prefix + data.base64EncodedString()
    }

    private static func jsonObject(from raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object
    }

    private static func decodeObject(_ object: [String: Any], unified: Bool) -> Self? {
        let token = object["token"] as? [String: Any] ?? [:]
        let access = (token["access_token"] as? String)
            ?? (object["access_token"] as? String) ?? ""
        let refresh = (token["refresh_token"] as? String)
            ?? (object["refresh_token"] as? String)
        let idToken = (object["id_token"] as? String) ?? (token["id_token"] as? String)
        guard let email = (object["id_token_email"] as? String)
            ?? (object["email"] as? String)
            ?? jwtEmail(idToken) else { return nil }
        let expiry = parseExpiry(token["expiry"] ?? object["expiry"] ?? object["expiry_timestamp"])
        let tokenType = (token["token_type"] as? String) ?? (object["token_type"] as? String)
        let projectID = (object["project_id"] as? String) ?? (token["project_id"] as? String)
        let unifiedFlag = (object["unified"] as? Bool) ?? unified
        return Self(
            email: email,
            accessToken: access,
            refreshToken: refresh,
            tokenType: tokenType,
            expiryTimestamp: expiry,
            idToken: idToken,
            projectID: projectID,
            unified: unifiedFlag,
            tierDisplayName: object["tier_display_name"] as? String,
            writerID: object["writer_id"] as? String,
            authMethod: object["auth_method"] as? String
        )
    }

    private static func parseExpiry(_ value: Any?) -> Int64? {
        guard let value else { return nil }
        if let number = value as? NSNumber {
            let raw = number.doubleValue
            return Int64(raw > 10_000_000_000 ? raw / 1000 : raw)
        }
        if let text = value as? String {
            if let number = Double(text) {
                return Int64(number > 10_000_000_000 ? number / 1000 : number)
            }
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: text) {
                return Int64(date.timeIntervalSince1970)
            }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = plain.date(from: text) {
                return Int64(date.timeIntervalSince1970)
            }
        }
        return nil
    }

    private static func formatExpiry(_ seconds: Int64) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone.current
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }

    public static func jwtEmail(_ token: String?) -> String? {
        guard let token else { return nil }
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object["email"] as? String
    }
}
