import Foundation

// MARK: - URLSessionProtocol

/// 可注入的 URLSession 协议, 便于测试替换网络边界.
public protocol URLSessionProtocol: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: URLSessionProtocol {}

/// URLSession delegate: 只允许同 host 重定向, 跨 host 重定向一律拒绝,
/// 防止凭证被转发到不受信任的 host.
private final class SameHostRedirectGuard: NSObject, URLSessionTaskDelegate {
    let trustedHost: String

    init(trustedHost: String) {
        self.trustedHost = trustedHost.lowercased()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url,
              let targetHost = target.host?.lowercased(),
              targetHost == trustedHost else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

// MARK: - ProviderConnectionVerifier

/// 外部连接验证. 与本机扫描分离, 只能由用户主动操作或既有授权触发.
/// 原始 CLI 输出, 响应正文和 header 不进入日志或诊断.
public struct ProviderConnectionVerifier: Sendable {
    private let statusProbe: AsyncProcessProbe
    private let requestTimeout: TimeInterval

    public init(
        statusTimeout: TimeInterval = 10,
        requestTimeout: TimeInterval = 15
    ) {
        self.statusProbe = AsyncProcessProbe(timeout: statusTimeout)
        self.requestTimeout = requestTimeout
    }

    // MARK: 订阅 provider 验证

    /// DeepSeek: GET api.deepseek.com/user/balance 试查.
    /// 200 -> ok, 401/403 -> failed(凭证无效), 其余一律 failed(fail-closed).
    /// 响应正文不读入诊断.
    public func verifyDeepSeek(
        apiKey: String,
        session: (any URLSessionProtocol)? = nil
    ) async -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API key 为空")
        }

        let apiURL = URL(string: "https://api.deepseek.com/user/balance")!
        var request = URLRequest(url: apiURL, timeoutInterval: requestTimeout)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let activeSession: any URLSessionProtocol
        if let session {
            activeSession = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            let guardDelegate = SameHostRedirectGuard(
                trustedHost: "api.deepseek.com"
            )
            activeSession = URLSession(
                configuration: configuration,
                delegate: guardDelegate,
                delegateQueue: nil
            )
        }

        do {
            let (_, response) = try await activeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(reason: "服务响应无效")
            }
            switch http.statusCode {
            case 200:
                return .ok
            case 401, 403:
                return .failed(reason: "API key 无效或已过期")
            default:
                return .failed(reason: "服务返回 HTTP \(http.statusCode)")
            }
        } catch {
            // 网络错误与取消统一 fail-closed, 保留可重试语义
            return .failed(reason: "网络不可达")
        }
    }

    /// Kimi For Coding API key 结构校验: 非空且不含空白.
    /// 真实额度查询由 collector 完成, 此处不发网络请求.
    public static func verifyKimiAPIKey(_ apiKey: String) -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API key 为空")
        }
        guard !key.contains(where: { $0.isWhitespace }) else {
            return .failed(reason: "API key 格式不合理")
        }
        return .ok
    }

    /// 火山引擎 AK/SK 本地格式校验: 非空, 去首尾空白后不含空白字符.
    /// 完整的 HMAC 签名试查由 Rust Collector 运行时完成,
    /// 本阶段不做网络验证.
    public static func verifyVolcengineCredentials(
        accessKey: String,
        secretKey: String
    ) -> SubscriptionVerificationStatus {
        let ak = accessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let sk = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ak.isEmpty else {
            return .failed(reason: "AccessKey 为空")
        }
        guard !sk.isEmpty else {
            return .failed(reason: "SecretKey 为空")
        }
        guard !ak.contains(where: { $0.isWhitespace }), ak.count >= 8 else {
            return .failed(reason: "AccessKey 格式不合理")
        }
        guard !sk.contains(where: { $0.isWhitespace }), sk.count >= 8 else {
            return .failed(reason: "SecretKey 格式不合理")
        }
        return .ok
    }

    /// 智谱 Coding Plan 手动录入: 仅本地结构校验, 完整额度试查由 Collector 运行时承担.
    /// API key 为 id.secret 形式; base URL 必须是智谱个人版站点.
    public static func verifyZhipuCredentials(
        apiKey: String,
        baseURL: String
    ) -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API key 为空")
        }
        guard !base.isEmpty else {
            return .failed(reason: "Base URL 为空")
        }
        guard !key.contains(where: { $0.isWhitespace }), key.contains(".") else {
            return .failed(reason: "API key 格式不合理 (应为 id.secret 形式)")
        }
        guard let url = URL(string: base),
              let host = url.host?.lowercased(),
              host.contains("bigmodel.cn") || host.contains("api.z.ai") else {
            return .failed(reason: "Base URL 必须是 Z.ai 个人版站点")
        }
        return .ok
    }

    /// StepFun (Step Plan) 个人 API Key 本地格式校验: 非空且不含空白.
    public static func verifyStepFunAPIKeyFormat(_ apiKey: String) -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API Key 为空")
        }
        guard !key.contains(where: { $0.isWhitespace }) else {
            return .failed(reason: "API Key 格式不合理")
        }
        return .ok
    }

    /// C278: StepFun 官方套餐用量在线校验:
    /// GET https://api.stepfun.com/step_plan/v1/usage (Bearer 个人 API Key).
    /// 200 且结构可解析 (schema_version=1 + quota.credit_buckets) 为通过;
    /// 401/403 判凭据无效或未订阅; 其余状态码与网络错误一律 fail-closed.
    public func verifyStepFun(
        apiKey: String,
        session: (any URLSessionProtocol)? = nil
    ) async -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API Key 为空")
        }
        if key.contains(where: { $0.isWhitespace }) {
            return .failed(reason: "API Key 格式不合理")
        }
        guard let apiURL = URL(string: "https://api.stepfun.com/step_plan/v1/usage") else {
            return .failed(reason: "服务地址无效")
        }
        var request = URLRequest(url: apiURL, timeoutInterval: requestTimeout)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let activeSession: any URLSessionProtocol
        if let session {
            activeSession = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            let guardDelegate = SameHostRedirectGuard(trustedHost: "api.stepfun.com")
            activeSession = URLSession(
                configuration: configuration,
                delegate: guardDelegate,
                delegateQueue: nil
            )
        }

        do {
            let (data, response) = try await activeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(reason: "服务响应无效")
            }
            switch http.statusCode {
            case 200:
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let schemaVersion = object["schema_version"] as? NSNumber,
                      schemaVersion.intValue == 1,
                      let quota = object["quota"] as? [String: Any],
                      quota["credit_buckets"] is [Any] else {
                    return .failed(reason: "服务响应格式无效")
                }
                return .ok
            case 401, 403:
                return .failed(reason: "API Key 无效或未订阅 Step Plan")
            default:
                return .failed(reason: "服务返回 HTTP \(http.statusCode)")
            }
        } catch {
            return .failed(reason: "网络不可达")
        }
    }

    /// T41: Ollama 官方余额接口在线试查:
    /// GET https://ollama.com/api/balance (Bearer API Key).
    /// 200 通过; 401 判 key 无效; 403 判账号停用; 其余状态码与网络错误 fail-closed.
    public func verifyOllama(
        apiKey: String,
        session: (any URLSessionProtocol)? = nil
    ) async -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API Key 为空")
        }
        guard !key.contains(where: { $0.isWhitespace }) else {
            return .failed(reason: "API Key 格式不合理")
        }
        guard let apiURL = URL(string: "https://ollama.com/api/balance") else {
            return .failed(reason: "服务地址无效")
        }
        var request = URLRequest(url: apiURL, timeoutInterval: requestTimeout)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let activeSession: any URLSessionProtocol
        if let session {
            activeSession = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            let guardDelegate = SameHostRedirectGuard(trustedHost: "ollama.com")
            activeSession = URLSession(
                configuration: configuration,
                delegate: guardDelegate,
                delegateQueue: nil
            )
        }

        do {
            let (_, response) = try await activeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(reason: "服务响应无效")
            }
            switch http.statusCode {
            case 200:
                return .ok
            case 401:
                return .failed(reason: "API Key 无效")
            case 403:
                return .failed(reason: "账号已停用")
            default:
                return .failed(reason: "服务返回 HTTP \(http.statusCode)")
            }
        } catch {
            return .failed(reason: "网络不可达")
        }
    }

    /// Google One AI 凭据校验 (T63, design/02 规则 22):
    /// 有效 access_token 直连 `loadCodeAssist` (含 `X-Aicode-Account-Track: consumer`) 试查;
    /// 200 -> ok, 401 -> needsRelogin, 403 -> failed (不暴露原文), 其余 fail-closed.
    public func verifyGoogleOne(
        credential: GoogleOneStoredCredential,
        session: (any URLSessionProtocol)? = nil
    ) async -> SubscriptionVerificationStatus {
        let token = credential.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            return .needsRelogin
        }
        let apiURL = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
        var request = URLRequest(url: apiURL, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("antigravity/1.15.8", forHTTPHeaderField: "User-Agent")
        request.setValue("consumer", forHTTPHeaderField: "X-Aicode-Account-Track")
        request.httpBody = Data(#"{"metadata":{"ideType":"ANTIGRAVITY"}}"#.utf8)

        let activeSession: any URLSessionProtocol
        if let session {
            activeSession = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            let guardDelegate = SameHostRedirectGuard(
                trustedHost: "daily-cloudcode-pa.googleapis.com"
            )
            activeSession = URLSession(
                configuration: configuration,
                delegate: guardDelegate,
                delegateQueue: nil
            )
        }

        do {
            let (_, response) = try await activeSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(reason: "服务响应无效")
            }
            switch http.statusCode {
            case 200:
                return .ok
            case 401:
                return .needsRelogin
            case 403:
                return .failed(reason: "当前地区不支持或账号暂不可用 (HTTP 403)")
            default:
                return .failed(reason: "服务返回 HTTP \(http.statusCode)")
            }
        } catch {
            return .failed(reason: "网络不可达")
        }
    }

    /// TypeSafe Jev API key 结构校验: 非空且不含空白.
    /// 真实额度查询与模型列表由 collector 完成, 此处不发网络请求.
    public static func verifyJevAPIKey(_ apiKey: String) -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API key 为空")
        }
        guard !key.contains(where: { $0.isWhitespace }) else {
            return .failed(reason: "API key 格式不合理")
        }
        return .ok
    }

    /// Cline / ClinePass API key 结构校验: 非空, 不含空白且长度合理.
    /// 观察到官方 key 形如 `sk_<64 位 hex>`, 此处仅做宽松防御不强制前缀.
    /// 真实额度查询 (plan / usages 三窗口) 由 collector 完成, 此处不发网络请求.
    public static func verifyClineAPIKey(_ apiKey: String) -> SubscriptionVerificationStatus {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .failed(reason: "API key 为空")
        }
        guard !key.contains(where: { $0.isWhitespace }) else {
            return .failed(reason: "API key 格式不合理")
        }
        guard key.count >= 16 else {
            return .failed(reason: "API key 长度过短")
        }
        return .ok
    }

    /// 解析凭证 JSON 字符串为对象; 非对象或解析失败返回 nil.
    private static func jsonObject(from json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            return nil
        }
        return dict
    }
}
