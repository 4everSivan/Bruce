import Foundation
import BruceOnboardingCore

package struct AgentTokenBucket: Codable, Equatable, Sendable {
    let input: Int
    let output: Int
    let cacheRead: Int
    let cacheCreation: Int
    let total: Int
}

package struct AgentDailyUsage: Codable, Equatable, Sendable {
    let date: String
    /// 展示口径: 含缓存读取与缓存写入.
    let input: Int
    let output: Int
    let total: Int
    /// 原始缓存读取 / 写入 (C070); 旧 artifact 无此字段 (nil).
    /// 原始输入 = input − cacheRead − cacheCreation.
    var cacheRead: Int? = nil
    var cacheCreation: Int? = nil
}

/// 模型 × 时段 token 桶 (C070): `dailyModels` 带 date, `monthModels` 带 month,
/// `hourModels` 带 hour; token 为原始口径 (与 `today` 同), 费用由采集端按单价表计价,
/// 无匹配单价时为 nil (工作台计为未定价, 不估算).
package struct AgentModelDetail: Codable, Equatable, Sendable {
    package var date: String? = nil
    package var month: String? = nil
    package var hour: Int? = nil
    package let model: String
    package let input: Int
    package let output: Int
    package let cacheRead: Int
    package let cacheCreation: Int
    package let total: Int
    package let costUsd: Double?
    package let cacheSavingsUsd: Double?

    package init(
        date: String? = nil,
        month: String? = nil,
        hour: Int? = nil,
        model: String,
        input: Int,
        output: Int,
        cacheRead: Int,
        cacheCreation: Int,
        total: Int,
        costUsd: Double?,
        cacheSavingsUsd: Double?
    ) {
        self.date = date
        self.month = month
        self.hour = hour
        self.model = model
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheCreation = cacheCreation
        self.total = total
        self.costUsd = costUsd
        self.cacheSavingsUsd = cacheSavingsUsd
    }
}

package struct AgentProjectUsage: Codable, Equatable, Sendable {
    package let name: String
    package let total: Int

    package init(name: String, total: Int) {
        self.name = name
        self.total = total
    }
}

package struct AgentModelUsageItem: Codable, Equatable, Sendable {
    package let model: String
    package let total: Int
    package let input: Int
    package let output: Int
    package let costUsd: Double?
    /// C334: 当日达标请求的输出速率分子分母 (可选, 旧 artifact 与无样本来源为 nil).
    /// 字段名沿用同结构 `output` 命名且不含 `token` 子串，避免命中快照敏感键守卫。
    package var speedOutput: Int? = nil
    package var speedLatencyMs: Int? = nil

    package init(
        model: String,
        total: Int,
        input: Int,
        output: Int,
        costUsd: Double?,
        speedOutput: Int? = nil,
        speedLatencyMs: Int? = nil
    ) {
        self.model = model
        self.total = total
        self.input = input
        self.output = output
        self.costUsd = costUsd
        self.speedOutput = speedOutput
        self.speedLatencyMs = speedLatencyMs
    }
}

package struct AgentUsageItem: Codable, Equatable, Sendable {
    package let id: String
    package let name: String
    package let status: String
    package let note: String?
    package let today: AgentTokenBucket
    package let daily: [AgentDailyUsage]
    package let hours: [Int]
    package let todayCostUsd: Double?
    /// 今日按模型聚合的 token 总量 (模型名 -> total), collector 已按量降序截断.
    package let models: [String: Int]?
    /// 今日模型用量明细 (包含输入输出与折算花费).
    package let todayModels: [AgentModelUsageItem]?
    /// 自然月 × 模型 token 总量 ("2026-08" -> 模型名 -> total), 供用量卡模型分档统计;
    /// 旧版 artifact 无此字段 (解码为 nil, 模型区块隐藏).
    package let modelMonths: [String: [String: Int]]?
    /// 今日按项目聚合的分布 (collector 只保留 Top 3).
    package let projects: [AgentProjectUsage]?
    /// C070 工作台明细; 旧 artifact 无这些字段 (nil), 工作台对应指标显示「—」.
    package var dailyModels: [AgentModelDetail]? = nil
    package var monthModels: [AgentModelDetail]? = nil
    package var hourModels: [AgentModelDetail]? = nil

    package init(
        id: String,
        name: String,
        status: String,
        note: String?,
        today: AgentTokenBucket,
        daily: [AgentDailyUsage],
        hours: [Int],
        todayCostUsd: Double?,
        models: [String: Int]?,
        todayModels: [AgentModelUsageItem]? = nil,
        modelMonths: [String: [String: Int]]?,
        projects: [AgentProjectUsage]?,
        dailyModels: [AgentModelDetail]? = nil,
        monthModels: [AgentModelDetail]? = nil,
        hourModels: [AgentModelDetail]? = nil
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.note = note
        self.today = today
        self.daily = daily
        self.hours = hours
        self.todayCostUsd = todayCostUsd
        self.models = models
        self.todayModels = todayModels
        self.modelMonths = modelMonths
        self.projects = projects
        self.dailyModels = dailyModels
        self.monthModels = monthModels
        self.hourModels = hourModels
    }
}

/// 专用线路探测后的放行状态。未知值不能被当成放行。
package enum EgressCountryStatus: String, Codable, Equatable, Sendable {
    case allowed
    case blocked
}

/// 专用线路的探测结果；不代表后续连接的实际出口已经得到验证。
package struct EgressPresentationInfo: Codable, Equatable, Sendable {
    package let status: EgressCountryStatus
    package let reason: String?
    package let expected: String?
    package let observed: String?
    package let maskedIp: String?

    package init(status: EgressCountryStatus, reason: String?, expected: String?, observed: String?, maskedIp: String?) {
        self.status = status
        self.reason = reason
        self.expected = expected
        self.observed = observed
        self.maskedIp = maskedIp
    }

    package var badgeText: String {
        guard status == .blocked else {
            guard let expected else { return "" }
            return EgressCountryGroups.flagEmoji(for: expected)
        }
        switch reason {
        case "EGRESS_CN_DIRECT": return "国内出口"
        case "EGRESS_COUNTRY_MISMATCH": return "\(observed ?? "?") ≠ \(expected ?? "?")"
        case "EGRESS_PROBE_TIMEOUT": return "探测失败"
        case "EGRESS_PROXY_UNREACHABLE": return "代理不可达"
        case "EGRESS_PROXY_AUTH": return "代理需认证"
        case "EGRESS_BAD_STATUS": return "信标异常"
        case "EGRESS_COUNTRY_UNKNOWN": return "出口未知"
        default: return "配置无效"
        }
    }

    /// 阻断问题卡（单行紧凑布局）的标题文案。
    ///
    /// 国家不匹配不再把 `US ≠ SG` 这类对比串当作标题，统一显示「出口 IP 泄漏」；
    /// 对比信息由卡片 tooltip（预期国家 · 探测国家）与设置页承载。
    /// 其余阻断原因保留各自原因文案，避免把探测超时 / 配置无效误述为 IP 泄漏。
    /// 注意：`badgeText` 仍供状态预警气泡等入口复用，本属性只服务仪表盘问题卡。
    package var cardTitleText: String {
        guard status == .blocked else { return badgeText }
        return reason == "EGRESS_COUNTRY_MISMATCH" ? "出口 IP 泄漏" : badgeText
    }

    package var explanation: String {
        status == .blocked ? "已拦截查额 · 请检查专用代理线路" : ""
    }
}

package struct AgentServiceItem: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let status: String
    let windows: [JSONValue]
    /// 来源应用标记, codex 账号条目为 "codex", App 合成条目为 kimi/deepseek/volcengine.
    let app: String?
    let isCurrent: Bool?
    /// "windows" 为量条型, "balance" 为余额型, 未授权占位为 nil.
    let kind: String?
    let plan: String?
    let balance: Double?
    let currency: String?
    /// C305: DeepSeek /user/balance 充值余额 topped_up_balance; 旧快照或非 DeepSeek 为 nil.
    let toppedUpBalance: Double?
    /// C305: DeepSeek /user/balance 赠金余额 granted_balance; 旧快照或非 DeepSeek 为 nil.
    let grantedBalance: Double?
    /// C305: DeepSeek /user/balance is_available (余额是否足够调用 API); 旧快照为 nil.
    let isAvailable: Bool?
    let note: String?
    /// 附加说明 (如 Kimi 加量包余额文案), 与 windows 并列展示.
    let extra: String?
    /// 该账号当前展示额度数据的成功采集时间 (ISO-8601).
    /// freshness=fresh 时等于本轮成功时间; stale 时为旧额度时间; unavailable 时为 nil.
    let capturedAt: String?
    /// 额度新鲜度: fresh (本轮成功), stale (保留旧额度), unavailable (从未成功).
    let freshness: String?
    /// 失败类型: auth | permission | rateLimit | network | server | invalidResponse | credential |
    /// storage | tokenUnavailable. C118 起 collector 对全部服务下发 (成功为 null)。
    let failureKind: String?
    /// 订阅 Provider 稳定标识 (C118), 与 `SubscriptionProviderID` rawValue 同值;
    /// 旧 artifact 为 nil, 由 `SubscriptionPresentationPolicy.providerID(for:)` 回退按 id 推断。
    let provider: String?
    let egress: EgressPresentationInfo?

    package init(
        id: String,
        name: String,
        status: String,
        windows: [JSONValue],
        app: String? = nil,
        isCurrent: Bool? = nil,
        kind: String? = nil,
        plan: String? = nil,
        balance: Double? = nil,
        currency: String? = nil,
        note: String? = nil,
        extra: String? = nil,
        capturedAt: String? = nil,
        freshness: String? = nil,
        failureKind: String? = nil,
        provider: String? = nil,
        egress: EgressPresentationInfo? = nil,
        toppedUpBalance: Double? = nil,
        grantedBalance: Double? = nil,
        isAvailable: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.windows = windows
        self.app = app
        self.isCurrent = isCurrent
        self.kind = kind
        self.plan = plan
        self.balance = balance
        self.currency = currency
        self.toppedUpBalance = toppedUpBalance
        self.grantedBalance = grantedBalance
        self.isAvailable = isAvailable
        self.note = note
        self.extra = extra
        self.capturedAt = capturedAt
        self.freshness = freshness
        self.failureKind = failureKind
        self.provider = provider
        self.egress = egress
    }
}

package struct AgentUsageArtifact: Codable, Equatable, Sendable {
    package let schemaVersion: Int
    package let module: CollectorModule
    package let generatedAt: String
    package let agents: [AgentUsageItem]
    package let services: [AgentServiceItem]
    package let totalCostUsd: Double?

    /// 复制并替换 services, 其余字段原样保留.
    /// C020: 仪表盘展示门禁在 AppModel 侧按验证状态过滤服务后重建 artifact.
    package func replacingServices(_ services: [AgentServiceItem]) -> AgentUsageArtifact {
        AgentUsageArtifact(
            schemaVersion: schemaVersion,
            module: module,
            generatedAt: generatedAt,
            agents: agents,
            services: services,
            totalCostUsd: totalCostUsd
        )
    }
}

package enum DecodedArtifact: Equatable, Sendable {
    case agentUsage(AgentUsageArtifact)
}

package enum ArtifactValidationError: Error, Equatable {
    case notAnObject
    case unsupportedSchema(Int)
    case moduleMismatch
    case invalidDate
    case invalidValue
    case sensitiveField
    case decodeFailed
}

package struct ArtifactValidator {
    package static let currentSchemaVersion = 1

    package init() {}

    package func validate(
        _ artifact: JSONValue,
        for expectedModule: CollectorModule
    ) throws -> DecodedArtifact {
        try validateEnvelope(artifact, for: expectedModule)
        let data: Data
        do {
            data = try JSONEncoder().encode(artifact)
        } catch {
            throw ArtifactValidationError.decodeFailed
        }
        return try validateDecoded(data, for: expectedModule)
    }

    /// 同 `validate(_:for:)`, 但复用调用方已有的 JSON 字节 (C121: 刚编码待写盘的、或刚从磁盘
    /// 读出并解码出 `artifact` 的字节), 省去一次整树再编码。`data` 必须是 `artifact` 的编码。
    package func validate(
        _ artifact: JSONValue,
        encoded data: Data,
        for expectedModule: CollectorModule
    ) throws -> DecodedArtifact {
        try validateEnvelope(artifact, for: expectedModule)
        return try validateDecoded(data, for: expectedModule)
    }

    private func validateEnvelope(
        _ artifact: JSONValue,
        for expectedModule: CollectorModule
    ) throws {
        guard case .object(let object) = artifact else {
            throw ArtifactValidationError.notAnObject
        }
        if containsSensitiveField(artifact) {
            throw ArtifactValidationError.sensitiveField
        }
        guard case .integer(let schemaVersion)? = object["schemaVersion"] else {
            throw ArtifactValidationError.unsupportedSchema(0)
        }
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ArtifactValidationError.unsupportedSchema(schemaVersion)
        }
        guard case .string(let moduleName)? = object["module"],
              moduleName == expectedModule.rawValue else {
            throw ArtifactValidationError.moduleMismatch
        }
    }

    private func validateDecoded(
        _ data: Data,
        for expectedModule: CollectorModule
    ) throws -> DecodedArtifact {
        switch expectedModule {
        case .agentUsage:
            let decoded: AgentUsageArtifact = try decode(data)
            try validateHeader(
                version: decoded.schemaVersion,
                module: decoded.module,
                generatedAt: decoded.generatedAt,
                expectedModule: expectedModule
            )
            guard decoded.totalCostUsd.map({ $0 >= 0 }) ?? true else {
                throw ArtifactValidationError.invalidValue
            }
            for agent in decoded.agents {
                let bucket = agent.today
                guard [
                    bucket.input,
                    bucket.output,
                    bucket.cacheRead,
                    bucket.cacheCreation,
                    bucket.total,
                ].allSatisfy({ $0 >= 0 }),
                    agent.hours.count == 24,
                    agent.hours.allSatisfy({ $0 >= 0 }),
                    agent.todayCostUsd.map({ $0 >= 0 }) ?? true else {
                    throw ArtifactValidationError.invalidValue
                }
                for day in agent.daily {
                    guard validDay(day.date),
                          day.input >= 0,
                          day.output >= 0,
                          day.total >= 0,
                          (day.cacheRead ?? 0) >= 0,
                          (day.cacheCreation ?? 0) >= 0 else {
                        throw ArtifactValidationError.invalidValue
                    }
                }
                // C070 明细桶: 非负、时段键合法, 费用非负.
                let details = (agent.dailyModels ?? []) + (agent.monthModels ?? []) + (agent.hourModels ?? [])
                for detail in details {
                    guard [detail.input, detail.output, detail.cacheRead, detail.cacheCreation, detail.total]
                            .allSatisfy({ $0 >= 0 }),
                          detail.costUsd.map({ $0 >= 0 }) ?? true,
                          detail.cacheSavingsUsd.map({ $0 >= 0 }) ?? true else {
                        throw ArtifactValidationError.invalidValue
                    }
                }
                for detail in agent.dailyModels ?? [] where !validDay(detail.date ?? "") {
                    throw ArtifactValidationError.invalidValue
                }
                for detail in agent.hourModels ?? [] where !(0..<24).contains(detail.hour ?? -1) {
                    throw ArtifactValidationError.invalidValue
                }
                for item in agent.todayModels ?? [] {
                    guard (item.speedOutput ?? 0) >= 0,
                          (item.speedLatencyMs ?? 0) >= 0 else {
                        throw ArtifactValidationError.invalidValue
                    }
                }
            }
            return .agentUsage(decoded)
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ArtifactValidationError.decodeFailed
        }
    }

    private func validateHeader(
        version: Int,
        module: CollectorModule,
        generatedAt: String,
        expectedModule: CollectorModule
    ) throws {
        guard version == Self.currentSchemaVersion else {
            throw ArtifactValidationError.unsupportedSchema(version)
        }
        guard module == expectedModule else {
            throw ArtifactValidationError.moduleMismatch
        }
        guard ISODate.parse(generatedAt) != nil else {
            throw ArtifactValidationError.invalidDate
        }
    }

    /// C106: 逐日校验不再每次新建 DateFormatter (约 0.26 ms/次, 182 天 × 10 agent
    /// 的 artifact 单次校验即约 0.5 s 主线程耗时).
    private func validDay(_ value: String) -> Bool {
        CalendarDay.isValid(value)
    }

    /// C121: 键名判定按键缓存 —— artifact 只有几十种键名却有上万次键访问, 逐次
    /// lowercased + filter 曾占单次校验约 27 ms (181 KB 真实 artifact)。
    private func containsSensitiveField(_ value: JSONValue) -> Bool {
        var verdicts: [String: Bool] = [:]
        return containsSensitiveField(value, verdicts: &verdicts)
    }

    private func containsSensitiveField(
        _ value: JSONValue,
        verdicts: inout [String: Bool]
    ) -> Bool {
        switch value {
        case .object(let object):
            for (key, child) in object {
                let sensitive: Bool
                if let cached = verdicts[key] {
                    sensitive = cached
                } else {
                    sensitive = Self.isSensitiveKey(key)
                    verdicts[key] = sensitive
                }
                if sensitive || containsSensitiveField(child, verdicts: &verdicts) {
                    return true
                }
            }
            return false
        case .array(let values):
            for child in values where containsSensitiveField(child, verdicts: &verdicts) {
                return true
            }
            return false
        default:
            return false
        }
    }

    private static func isSensitiveKey(_ key: String) -> Bool {
        let normalized = key
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return [
            "token",
            "secret",
            "password",
            "authorization",
            "cookie",
            "apikey",
            "privatekey",
            "credential",
        ].contains(where: { normalized.contains($0) })
    }
}
