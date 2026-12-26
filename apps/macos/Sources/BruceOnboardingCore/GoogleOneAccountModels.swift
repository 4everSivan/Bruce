import Foundation

// MARK: - GoogleOneStoredCredential

/// Google One AI 订阅账号的本机隔离凭据结构 (T63, design/02 规则 22).
///
/// 统一落盘于 Bruce POSIX 0600 `credentials.json` (`ProviderAccountStore(.googleOne)`),
/// 与 Antigravity 2.40+ 统一会话槽 (`gemini:antigravity-unified`) 及旧槽 (`gemini:antigravity`)
/// 的 `go-keyring-base64:<base64(JSON)>` 格式双向兼容。
/// 严禁在源码或配置中硬编码任何 Google OAuth `client_id` / `client_secret`。
public struct GoogleOneStoredCredential: Codable, Equatable, Sendable {
    public static let unifiedServiceName = "gemini:antigravity-unified"
    public static let legacyServiceName = "gemini:antigravity"
    public static let goKeyringBase64Prefix = "go-keyring-base64:"

    public var email: String
    public var accessToken: String
    public var refreshToken: String?
    public var expiryTimestamp: Int64?
    public var projectID: String?
    public var idTokenEmail: String?
    public var unified: Bool
    public var slotService: String
    public var slotAccount: String

    public init(
        email: String,
        accessToken: String,
        refreshToken: String? = nil,
        expiryTimestamp: Int64? = nil,
        projectID: String? = nil,
        idTokenEmail: String? = nil,
        unified: Bool = true,
        slotService: String? = nil,
        slotAccount: String = "default"
    ) {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        self.email = trimmedEmail
        self.accessToken = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        self.refreshToken = refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expiryTimestamp = expiryTimestamp
        self.projectID = projectID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.idTokenEmail = idTokenEmail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmedEmail
        self.unified = unified
        self.slotService = slotService ?? (unified ? Self.unifiedServiceName : Self.legacyServiceName)
        let trimmedAccount = slotAccount.trimmingCharacters(in: .whitespacesAndNewlines)
        self.slotAccount = trimmedAccount.isEmpty ? "default" : trimmedAccount
    }

    /// 稳定账号标识: `sha256(lowercase(email))` 十六进制前 16 位.
    public var accountID: String {
        ProviderAccountIDGenerator.googleOneAccountID(email: email)
    }

    /// 默认短显示标签 (优先邮箱 `@` 前缀).
    public var defaultShortLabel: String {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if let at = trimmed.firstIndex(of: "@"), at > trimmed.startIndex {
            return String(trimmed[..<at])
        }
        return trimmed.isEmpty ? String(accountID.prefix(8)) : trimmed
    }

    /// 编码为 Bruce `ProviderAccountRecord.credentialJSON` 存储字符串.
    public func toStoredJSON() -> String {
        var dict: [String: Any] = [
            "email": email,
            "access_token": accessToken,
            "unified": unified,
            "slot_service": slotService,
            "slot_account": slotAccount,
        ]
        if let refreshToken, !refreshToken.isEmpty {
            dict["refresh_token"] = refreshToken
        }
        if let expiryTimestamp {
            dict["expiry_timestamp"] = expiryTimestamp
        }
        if let projectID, !projectID.isEmpty {
            dict["project_id"] = projectID
        }
        if let idTokenEmail, !idTokenEmail.isEmpty {
            dict["id_token_email"] = idTokenEmail
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.sortedKeys]
        ), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// 编码为 Antigravity 钥匙串 `go-keyring-base64:<base64(JSON)>` 载荷.
    public func encodeGoKeyringSecret() -> String? {
        var dict: [String: Any] = [
            "access_token": accessToken,
            "email": email,
            "id_token_email": idTokenEmail ?? email,
            "unified": unified,
        ]
        if let refreshToken, !refreshToken.isEmpty {
            dict["refresh_token"] = refreshToken
        }
        if let expiryTimestamp {
            dict["expiry_timestamp"] = expiryTimestamp
        }
        if let projectID, !projectID.isEmpty {
            dict["project_id"] = projectID
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.sortedKeys]
        ) else {
            return nil
        }
        return Self.goKeyringBase64Prefix + data.base64EncodedString()
    }

    /// 从 Bruce `ProviderAccountRecord.credentialJSON` 解析.
    public static func parseStoredJSON(_ raw: String) -> GoogleOneStoredCredential? {
        decodeKeychainSecret(raw, service: Self.unifiedServiceName, account: "default")
    }

    /// 从 Antigravity 钥匙串值 (`go-keyring-base64:...` 或纯 JSON) 解码.
    public static func decodeKeychainSecret(
        _ raw: String,
        service: String,
        account: String
    ) -> GoogleOneStoredCredential? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let jsonData: Data
        if trimmed.hasPrefix(Self.goKeyringBase64Prefix) {
            let b64 = String(trimmed.dropFirst(Self.goKeyringBase64Prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let decoded = Data(base64Encoded: b64, options: [.ignoreUnknownCharacters]) else {
                return nil
            }
            jsonData = decoded
        } else {
            guard let data = trimmed.data(using: .utf8) else { return nil }
            jsonData = data
        }

        guard let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }

        let accessToken = stringField(object, keys: ["access_token", "accessToken"]) ?? ""
        let refreshToken = stringField(object, keys: ["refresh_token", "refreshToken"])
        guard !accessToken.isEmpty || (refreshToken?.isEmpty == false) else {
            return nil
        }

        let idTokenEmail = stringField(object, keys: ["id_token_email", "idTokenEmail"])
            ?? stringField(object, keys: ["id_token", "idToken"]).flatMap(extractJWTEmail)
        guard let email = stringField(object, keys: ["email"]) ?? idTokenEmail,
              !email.isEmpty else {
            return nil
        }

        let expiry = int64Timestamp(object, keys: [
            "expiry_timestamp", "expiryTimestamp", "expiry", "expiry_date", "expires_at", "expiresAt",
        ])
        let projectID = stringField(object, keys: ["project_id", "projectId"])
        let unifiedFlag = (object["unified"] as? Bool)
            ?? (service == Self.unifiedServiceName)
        let resolvedService = stringField(object, keys: ["slot_service", "slotService"]) ?? service
        let resolvedAccount = stringField(object, keys: ["slot_account", "slotAccount"]) ?? account

        return GoogleOneStoredCredential(
            email: email,
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiryTimestamp: expiry,
            projectID: projectID,
            idTokenEmail: idTokenEmail ?? email,
            unified: unifiedFlag,
            slotService: resolvedService,
            slotAccount: resolvedAccount
        )
    }

    private static func stringField(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    private static func int64Timestamp(_ dict: [String: Any], keys: [String]) -> Int64? {
        for key in keys {
            guard let raw = dict[key] else { continue }
            if let num = raw as? NSNumber {
                let d = num.doubleValue
                guard d.isFinite, d > 0 else { continue }
                return Int64(d > 1_000_000_000_000 ? d / 1_000 : d)
            }
            if let str = raw as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if let d = Double(trimmed), d.isFinite, d > 0 {
                    return Int64(d > 1_000_000_000_000 ? d / 1_000 : d)
                }
                if let date = ISO8601DateFormatter().date(from: trimmed) {
                    return Int64(date.timeIntervalSince1970)
                }
            }
        }
        return nil
    }

    private static func extractJWTEmail(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: b64),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = dict["email"] as? String else {
            return nil
        }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - GoogleOneLocalLoginProbeResult

/// 本机 Antigravity 钥匙串与 `agy` CLI 静默探测结果 (零弹窗).
public struct GoogleOneLocalLoginProbeResult: Equatable, Sendable {
    public let activeCredential: GoogleOneStoredCredential?
    public let unifiedSessionMarkerExists: Bool
    public let agySupportsNoBrowser: Bool

    public init(
        activeCredential: GoogleOneStoredCredential?,
        unifiedSessionMarkerExists: Bool,
        agySupportsNoBrowser: Bool
    ) {
        self.activeCredential = activeCredential
        self.unifiedSessionMarkerExists = unifiedSessionMarkerExists
        self.agySupportsNoBrowser = agySupportsNoBrowser
    }

    public var activeEmail: String? {
        activeCredential?.email
    }
}
