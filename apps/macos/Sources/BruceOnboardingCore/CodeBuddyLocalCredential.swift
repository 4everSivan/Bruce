import Foundation

// MARK: - CodeBuddyCredentialTimestamp

/// CodeBuddy 凭据中的到期时刻 (规则 23): 数字 (秒/毫秒) 或时间字符串.
/// 解析失败或非正值按“不过期”口径处理, 与 Rust provider 的 `reset_epoch` 对齐.
package enum CodeBuddyCredentialTimestamp: Equatable, Sendable {
    case number(Double)
    case string(String)

    package init?(rawValue: Any) {
        if let string = rawValue as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            self = .string(trimmed)
            return
        }
        if let number = rawValue as? NSNumber, !(rawValue is Bool) {
            let value = number.doubleValue
            guard value.isFinite else { return nil }
            self = .number(value)
            return
        }
        if let number = rawValue as? Double, number.isFinite {
            self = .number(number)
            return
        }
        return nil
    }

    package func isExpired(now: Date) -> Bool {
        guard let seconds = epochSeconds else { return false }
        return seconds > 0 && seconds < now.timeIntervalSince1970
    }

    package var jsonValue: JSONValue {
        switch self {
        case .number(let value):
            return .double(value)
        case .string(let value):
            return .string(value)
        }
    }

    private var epochSeconds: Double? {
        switch self {
        case .number(let value):
            guard value.isFinite, value > 0 else { return nil }
            return value > 1_000_000_000_000 ? value / 1_000 : value
        case .string(let value):
            if let parsed = Double(value) {
                return Self.number(parsed).epochSeconds
            }
            if let iso = Self.parseISO(value) {
                return iso
            }
            return Self.parseBeijing(value)
        }
    }

    private static func parseISO(_ value: String) -> Double? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date.timeIntervalSince1970
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)?.timeIntervalSince1970
    }

    /// 规则 23: 计费后端日期时间串 `YYYY-MM-DD HH:MM:SS` 为北京时间.
    private static func parseBeijing(_ value: String) -> Double? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: value)?.timeIntervalSince1970
    }
}

// MARK: - CodeBuddyLocalCredential

/// CodeBuddy CLI 本机登录态中规则 23 允许使用的字段快照.
/// 不包含 refreshToken 等其他字段; 只在内存中短暂存在, 不落盘、不写日志.
package struct CodeBuddyLocalCredential: Equatable, Sendable {
    package enum ParseFailure: Error, Equatable, Sendable {
        case missing
        case malformed
    }

    package let accessToken: String
    package let uid: String
    package let domain: String?
    package let accessExpiresAt: CodeBuddyCredentialTimestamp?
    package let refreshExpiresAt: CodeBuddyCredentialTimestamp?
    package let enterpriseId: String?

    package static func parse(_ json: String) -> Result<CodeBuddyLocalCredential, ParseFailure> {
        guard let data = json.data(using: .utf8) else {
            return .failure(.malformed)
        }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            return .failure(.malformed)
        }
        guard let root = object as? [String: Any] else {
            return .failure(.malformed)
        }
        guard let auth = root["auth"] as? [String: Any] else {
            return .failure(.missing)
        }
        guard let rawToken = auth["accessToken"] as? String else {
            return .failure(.missing)
        }
        let accessToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accessToken.isEmpty,
              !accessToken.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return .failure(.missing)
        }
        guard let account = root["account"] as? [String: Any],
              let uid = Self.identifier(account["uid"]) else {
            return .failure(.missing)
        }
        let domain = Self.nonEmptyString(auth["domain"])
        let enterpriseId = Self.identifier(account["enterpriseId"])
        let accessExpiresAt = auth["expiresAt"].flatMap(CodeBuddyCredentialTimestamp.init(rawValue:))
        let refreshExpiresAt = auth["refreshExpiresAt"].flatMap(CodeBuddyCredentialTimestamp.init(rawValue:))
        return .success(CodeBuddyLocalCredential(
            accessToken: accessToken,
            uid: uid,
            domain: domain,
            accessExpiresAt: accessExpiresAt,
            refreshExpiresAt: refreshExpiresAt,
            enterpriseId: enterpriseId
        ))
    }

    package func status(now: Date) -> SubscriptionCredentialStatus {
        if let refreshExpiresAt, refreshExpiresAt.isExpired(now: now) {
            return .expired
        }
        if let accessExpiresAt, accessExpiresAt.isExpired(now: now) {
            return .refreshPending
        }
        return .valid
    }

    /// Bridge `codebuddyQuotaAccounts` 单账号载荷. 只包含规则 23 列出的字段
    /// 与 schema 必需的 display_name.
    package var bridgeCredentialFields: [String: JSONValue] {
        var fields: [String: JSONValue] = [
            "display_name": .string(CodeBuddyLocalCredentialProbe.displayName),
            "access_token": .string(accessToken),
            "uid": .string(uid),
        ]
        if let domain {
            fields["domain"] = .string(domain)
        }
        if let accessExpiresAt {
            fields["access_expires_at"] = accessExpiresAt.jsonValue
        }
        if let refreshExpiresAt {
            fields["refresh_expires_at"] = refreshExpiresAt.jsonValue
        }
        if let enterpriseId {
            fields["enterprise_id"] = .string(enterpriseId)
        }
        return fields
    }

    private static func nonEmptyString(_ raw: Any?) -> String? {
        guard let string = raw as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func identifier(_ raw: Any?) -> String? {
        if let string = raw as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = raw as? NSNumber, !(raw is Bool) {
            return number.stringValue
        }
        return nil
    }
}

// MARK: - CodeBuddyLocalCredentialProbe

/// CodeBuddy CLI 凭据文件的只读探测器 (design/02 规则 23).
/// 仅读取指定字段; 不写回、不续期、不读取钥匙串, 也不读取 WorkBuddy 通道.
package enum CodeBuddyLocalCredentialProbe {
    package static let accountKey = "codebuddy-cli"
    package static let displayName = "CodeBuddy"
    package static let authRelativePath =
        "Library/Application Support/CodeBuddyExtension/Data/Public/auth/Tencent-Cloud.coding-copilot.info"
    package static let logoutMarkerFileName =
        "Tencent-Cloud.coding-copilot.info.logged-out"

    private enum LoadFailure: Error {
        case missing
        case logout
        case malformed
    }

    package static func authFileURL(homeURL: URL) -> URL {
        homeURL.appendingPathComponent(authRelativePath)
    }

    package static func logoutMarkerURL(homeURL: URL) -> URL {
        authFileURL(homeURL: homeURL)
            .deletingLastPathComponent()
            .appendingPathComponent(logoutMarkerFileName)
    }

    package static func status(
        homeURL: URL,
        now: Date = Date()
    ) -> SubscriptionCredentialStatus {
        switch load(homeURL: homeURL) {
        case .success(let credential):
            return credential.status(now: now)
        case .failure(.malformed):
            return .malformed
        case .failure(.missing), .failure(.logout):
            return .missing
        }
    }

    /// 供 CollectorRunInput 每轮现读注入: 只要文件结构合法就返回字段 (过期也交由
    /// Rust provider 输出对应「待续期 / 已失效」空态); 文件缺失或登出标记不注入.
    package static func injectableCredential(
        homeURL: URL,
        now: Date = Date()
    ) -> (status: SubscriptionCredentialStatus, credential: CodeBuddyLocalCredential?) {
        switch load(homeURL: homeURL) {
        case .success(let credential):
            return (credential.status(now: now), credential)
        case .failure(.malformed):
            return (.malformed, nil)
        case .failure(.missing), .failure(.logout):
            return (.missing, nil)
        }
    }

    private static func load(
        homeURL: URL
    ) -> Result<CodeBuddyLocalCredential, LoadFailure> {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: logoutMarkerURL(homeURL: homeURL).path) {
            return .failure(.logout)
        }
        let authURL = authFileURL(homeURL: homeURL)
        guard fileManager.fileExists(atPath: authURL.path) else {
            return .failure(.missing)
        }
        guard let data = try? Data(contentsOf: authURL),
              let text = String(data: data, encoding: .utf8) else {
            return .failure(.malformed)
        }
        switch CodeBuddyLocalCredential.parse(text) {
        case .success(let credential):
            return .success(credential)
        case .failure(.missing):
            return .failure(.missing)
        case .failure(.malformed):
            return .failure(.malformed)
        }
    }
}
