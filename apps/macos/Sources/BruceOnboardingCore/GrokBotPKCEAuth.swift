import CryptoKit
import Foundation
import Security

// MARK: - GrokBotJwtClaims

/// 从 Grok Bot 访问令牌 JWT 载荷解析出的非敏感元数据 (只解析不验签, T40 design/02 规则 18).
public struct GrokBotJwtClaims: Equatable, Sendable {
    /// 原始 `sub` (如 `grok|user_...`), 仅用于派生稳定账号键, 不进入日志或 artifact.
    public let sub: String
    /// `sub` 末段 (`|` 之后), 用于派生 `WorkosCursorSessionToken` Cookie.
    public let userID: String
    /// JWT `exp` (Unix epoch 秒).
    public let exp: Int64?

    public init(sub: String, userID: String, exp: Int64?) {
        self.sub = sub
        self.userID = userID
        self.exp = exp
    }
}

// MARK: - GrokBotStoredOAuth

/// 存于 Bruce 本机凭据文件的 Grok Bot 独立 OAuth 凭证 (T40).
public struct GrokBotStoredOAuth: Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiry: Int64?
    public let claims: GrokBotJwtClaims

    public init(
        accessToken: String,
        refreshToken: String?,
        expiry: Int64?,
        claims: GrokBotJwtClaims
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiry = expiry
        self.claims = claims
    }
}

// MARK: - GrokBotAccountIdentity

/// Grok Bot 账号身份与 JWT / 存储凭证编解码 (T40, design/02 规则 18).
///
/// 账号键算法 `sha256(sub)` 十六进制前 16 位与共享 Collector `grok_bot_account_key`
/// 逐字对拍 (`grok|user_01` → `f827599c055f9a8a`).
public enum GrokBotAccountIdentity {
    public static let maxAccountBytes = 256
    private static let maxUserIDBytes = 128

    /// 账号键: `sha256(account)` 十六进制前 16 位. 服务 ID 为 `grokbot_<账号键>`.
    public static func accountKey(for account: String) -> String {
        ProviderAccountKeys.sha256Hex(account)
    }

    /// 账号标识 (`sub`) 是否可接受: 非空、不超长、无控制字符 (与 Collector 同口径).
    public static func isValidAccount(_ account: String) -> Bool {
        !account.isEmpty
            && account.utf8.count <= maxAccountBytes
            && !account.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// 校验令牌可用于 HTTP Header (无控制字符、空白或 `;`).
    public static func isSafeHeaderToken(_ token: String) -> Bool {
        !token.isEmpty
            && !token.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
                    || CharacterSet.whitespacesAndNewlines.contains($0)
                    || $0 == ";"
            }
    }

    /// 只解析不验签提取 Grok Bot JWT 的 `sub`、`userID` 与 `exp`.
    public static func parseJWT(_ token: String) -> GrokBotJwtClaims? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSafeHeaderToken(trimmed),
              let payload = CodexIDTokenParser.payload(of: trimmed),
              let rawSub = payload["sub"] as? String else {
            return nil
        }
        let sub = rawSub.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidAccount(sub) else { return nil }
        let userID = sub.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init) ?? sub
        guard isSafeCookieUserID(userID) else { return nil }

        let exp: Int64?
        if let num = payload["exp"] as? NSNumber {
            let secs = num.doubleValue
            exp = (secs.isFinite && secs > 0) ? Int64(secs) : nil
        } else if let text = payload["exp"] as? String,
                  let secs = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  secs.isFinite, secs > 0 {
            exp = Int64(secs)
        } else {
            exp = nil
        }
        return GrokBotJwtClaims(sub: sub, userID: userID, exp: exp)
    }

    /// 解析存储于 `ProviderAccountStore` 的 Grok Bot OAuth JSON.
    /// 旧 T39 纯账号字符串 (非 JSON 对象或无有效 JWT accessToken) 返回 nil.
    public static func parseStoredOAuth(from credentialJSON: String) -> GrokBotStoredOAuth? {
        guard let data = credentialJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let rawAccess = (object["accessToken"] as? String) ?? (object["access_token"] as? String) ?? ""
        let accessToken = rawAccess.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let claims = parseJWT(accessToken) else {
            return nil
        }
        let rawRefresh = (object["refreshToken"] as? String) ?? (object["refresh_token"] as? String) ?? ""
        let trimmedRefresh = rawRefresh.trimmingCharacters(in: .whitespacesAndNewlines)
        let refreshToken = isSafeHeaderToken(trimmedRefresh) ? trimmedRefresh : nil
        let expiry = parseExpirySeconds(
            object["expiry"] ?? object["expiresAt"] ?? object["expires_at"]
        ) ?? claims.exp
        return GrokBotStoredOAuth(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiry: expiry,
            claims: claims
        )
    }

    /// 规范化序列化为排序 JSON, 供持久化与轮换合并共享.
    public static func encodeStoredOAuth(
        accessToken: String,
        refreshToken: String?,
        expiry: Int64?
    ) -> String? {
        var dict: [String: Any] = ["accessToken": accessToken]
        if let refreshToken, !refreshToken.isEmpty {
            dict["refreshToken"] = refreshToken
        }
        if let expiry, expiry > 0 {
            dict["expiry"] = String(expiry)
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.sortedKeys]
        ) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// 判断是否为 T39 遗留的纯账号字符串绑定 (无 OAuth 令牌, 需提示重新登录).
    public static func isLegacyT39Binding(_ credentialJSON: String) -> Bool {
        let trimmed = credentialJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if parseStoredOAuth(from: trimmed) != nil {
            return false
        }
        if let data = trimmed.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let legacy = object["account"] as? String,
               !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               object["accessToken"] == nil,
               object["access_token"] == nil {
                return true
            }
            return false
        }
        return isValidAccount(trimmed)
    }

    private static func isSafeCookieUserID(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= maxUserIDBytes else { return false }
        return value.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2E || byte == 0x5F || byte == 0x2D
        }
    }

    private static func parseExpirySeconds(_ raw: Any?) -> Int64? {
        guard let raw else { return nil }
        let number: Double?
        if let num = raw as? NSNumber {
            number = num.doubleValue
        } else if let str = raw as? String {
            number = Double(str.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            number = nil
        }
        guard let value = number, value.isFinite, value > 0 else { return nil }
        let seconds = value > 1_000_000_000_000 ? value / 1000 : value
        return Int64(seconds)
    }
}

// MARK: - GrokBotPKCESession & Account

/// 一次浏览器 PKCE 登录会话. `verifier` 仅存于内存, 不落盘不入日志.
public struct GrokBotPKCESession: Equatable, Sendable {
    public let uuid: String
    public let verifier: String
    public let challenge: String
    public let loginURL: URL
    public let pollInterval: TimeInterval
    public let expiresIn: TimeInterval

    public init(
        uuid: String,
        verifier: String,
        challenge: String,
        loginURL: URL,
        pollInterval: TimeInterval = 2.0,
        expiresIn: TimeInterval = 600.0
    ) {
        self.uuid = uuid
        self.verifier = verifier
        self.challenge = challenge
        self.loginURL = loginURL
        self.pollInterval = pollInterval
        self.expiresIn = expiresIn
    }
}

/// PKCE 轮询成功换回的 Grok Bot 登录账号.
public struct GrokBotLoginAccount: Equatable, Sendable {
    public let accountID: String
    public let sub: String
    public let accessToken: String
    public let refreshToken: String?
    public let expiry: Int64?
    public let credentialJSON: String

    public init(
        accountID: String,
        sub: String,
        accessToken: String,
        refreshToken: String?,
        expiry: Int64?,
        credentialJSON: String
    ) {
        self.accountID = accountID
        self.sub = sub
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiry = expiry
        self.credentialJSON = credentialJSON
    }
}

// MARK: - GrokBotPKCEFlow

/// Grok Bot 独立 PKCE 浏览器登录流程 (T40, design/02 规则 18).
///
/// 1. 本地生成 32 字节随机 `verifier`、`challenge = base64url(sha256(verifier))` 与 UUID;
/// 2. 在系统浏览器打开 `https://cursor.com/loginDeepControl?challenge=...&uuid=...&mode=login&redirectTarget=cli`;
/// 3. 后台轮询 `GET https://api2.cursor.sh/auth/poll?uuid=...&verifier=...` (禁用重定向, 404 为等待);
/// 4. 200 返回后解析 `accessToken` JWT 得稳定账号键 `sha256(sub)[0..<16]`, 仅写 Bruce 自有凭据文件.
public enum GrokBotPKCEFlow {
    public static let loginBaseURL = "https://cursor.com/loginDeepControl"
    public static let pollBaseURL = "https://api2.cursor.sh/auth/poll"
    public static let defaultPollInterval: TimeInterval = 2.0
    public static let defaultExpiresIn: TimeInterval = 600.0

    /// URL-safe base64 无填充编码 (RFC 4648 §5).
    public static func base64URLNoPadding(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 生成 32 字节密码学随机 `verifier`.
    public static func generateVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
        return base64URLNoPadding(Data(bytes))
    }

    /// 计算 RFC 7636 S256 `challenge`.
    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLNoPadding(Data(digest))
    }

    /// 构造一次全新的 PKCE 登录会话 (纯函数, 可注入 `verifier`/`uuid` 供单测).
    public static func makeSession(
        verifier: String? = nil,
        uuid: String? = nil,
        pollInterval: TimeInterval = defaultPollInterval,
        expiresIn: TimeInterval = defaultExpiresIn
    ) -> GrokBotPKCESession {
        let actualVerifier = verifier ?? generateVerifier()
        let actualUUID = uuid ?? UUID().uuidString.lowercased()
        let challenge = codeChallenge(for: actualVerifier)
        var components = URLComponents(string: loginBaseURL)!
        components.queryItems = [
            URLQueryItem(name: "challenge", value: challenge),
            URLQueryItem(name: "uuid", value: actualUUID),
            URLQueryItem(name: "mode", value: "login"),
            URLQueryItem(name: "redirectTarget", value: "cli"),
        ]
        return GrokBotPKCESession(
            uuid: actualUUID,
            verifier: actualVerifier,
            challenge: challenge,
            loginURL: components.url!,
            pollInterval: pollInterval,
            expiresIn: expiresIn
        )
    }

    /// 禁用自动重定向的 ephemeral URLSession, 防止 `verifier` 或令牌随重定向泄露.
    static func defaultNoRedirectSession() -> any URLSessionProtocol {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(
            configuration: configuration,
            delegate: NoRedirectDelegate.shared,
            delegateQueue: nil
        )
    }

    /// 解析单次 `/auth/poll` 响应: 404 → `success(nil)` 等待; 200 → 解析令牌与账号键.
    public static func parsePollResponse(
        data: Data,
        statusCode: Int
    ) -> Result<GrokBotLoginAccount?, DeviceAuthError> {
        if statusCode == 404 {
            return .success(nil)
        }
        if statusCode == 429 {
            return .success(nil)
        }
        guard statusCode == 200 else {
            return .failure(.httpError(statusCode: statusCode))
        }
        guard let object = DeviceFlowHTTP.jsonObject(from: data) else {
            return .failure(.invalidResponse("轮询响应不是有效 JSON"))
        }
        let rawAccess = (object["accessToken"] as? String) ?? (object["access_token"] as? String) ?? ""
        let accessToken = rawAccess.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let claims = GrokBotAccountIdentity.parseJWT(accessToken) else {
            return .failure(.invalidResponse("缺少有效的 accessToken"))
        }
        let rawRefresh = (object["refreshToken"] as? String) ?? (object["refresh_token"] as? String) ?? ""
        let trimmedRefresh = rawRefresh.trimmingCharacters(in: .whitespacesAndNewlines)
        let refreshToken = GrokBotAccountIdentity.isSafeHeaderToken(trimmedRefresh) ? trimmedRefresh : nil
        guard let encoded = GrokBotAccountIdentity.encodeStoredOAuth(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiry: claims.exp
        ) else {
            return .failure(.invalidResponse("凭证序列化失败"))
        }
        let accountID = GrokBotAccountIdentity.accountKey(for: claims.sub)
        return .success(GrokBotLoginAccount(
            accountID: accountID,
            sub: claims.sub,
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiry: claims.exp,
            credentialJSON: encoded
        ))
    }

    /// 执行单次轮询请求.
    public static func pollOnce(
        session: GrokBotPKCESession,
        urlSession: (any URLSessionProtocol)? = nil,
        pollEndpoint: String = pollBaseURL
    ) async -> Result<GrokBotLoginAccount?, DeviceAuthError> {
        guard var components = URLComponents(string: pollEndpoint) else {
            return .failure(.invalidResponse("轮询地址无效"))
        }
        components.queryItems = [
            URLQueryItem(name: "uuid", value: session.uuid),
            URLQueryItem(name: "verifier", value: session.verifier),
        ]
        guard let url = components.url else {
            return .failure(.invalidResponse("轮询地址拼装失败"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = DeviceFlowHTTP.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let transport = urlSession ?? defaultNoRedirectSession()
        do {
            let (data, statusCode) = try await DeviceFlowHTTP.send(request, session: transport)
            return parsePollResponse(data: data, statusCode: statusCode)
        } catch let error as DeviceAuthError {
            return .failure(error)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.networkUnreachable)
        }
    }

    /// 持续轮询直到授权完成、取消或超时.
    public static func pollUntilAuthorized(
        session: GrokBotPKCESession,
        urlSession: (any URLSessionProtocol)? = nil,
        pollEndpoint: String = pollBaseURL,
        now: @Sendable () -> Date = { Date() },
        sleep: @Sendable (TimeInterval) async throws -> Void = { interval in
            try await Task.sleep(nanoseconds: UInt64(max(0.1, interval) * 1_000_000_000))
        }
    ) async -> Result<GrokBotLoginAccount, DeviceAuthError> {
        let deadline = now().addingTimeInterval(session.expiresIn)
        let transport = urlSession ?? defaultNoRedirectSession()
        while now() < deadline {
            if Task.isCancelled {
                return .failure(.cancelled)
            }
            switch await pollOnce(
                session: session,
                urlSession: transport,
                pollEndpoint: pollEndpoint
            ) {
            case .success(let account?):
                return .success(account)
            case .success(nil):
                break
            case .failure(let error):
                return .failure(error)
            }
            if now() >= deadline {
                break
            }
            do {
                try await sleep(session.pollInterval)
            } catch {
                return .failure(.cancelled)
            }
        }
        return .failure(.authorizationExpired)
    }
}

/// 禁用重定向的 URLSessionDelegate (确保 `verifier` 绝不随 3xx 跳转泄露至第三方).
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = NoRedirectDelegate()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
