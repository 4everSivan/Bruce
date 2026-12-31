import Foundation
@testable import BruceApp
@testable import BruceAppCore
@testable import BruceOnboardingCore

/// 官网样例：替换渲染基线样例中的数据部分，其余替身（存储、凭据、网络、子进程）沿用基线。
/// 数据来自 sample.mjs 写出的 JSON，不读取本机用量。
extension BaselineSample {
    static func installFixedCatalogs() {
        BuiltinModelPricingCatalog.setActiveCatalog(BuiltinModelPricingCatalog.builtinBaseline)
        BuiltinCodingPlanCatalog.setActiveCatalog(BuiltinCodingPlanCatalog.builtinBaseline)
    }

    static let accounts: [(SubscriptionProviderID, [ProviderAccountSummary])] = [
        (.claude, [.init(accountID: "a1", displayName: "默认", authorizationState: .connected)]),
        (.codex, [
            .init(accountID: "c1", displayName: "个人", authorizationState: .connected),
            .init(accountID: "c2", displayName: "工作", authorizationState: .connected),
        ]),
        (.kimi, [.init(accountID: "k1", displayName: "默认", authorizationState: .connected)]),
        (.zhipu, [.init(accountID: "z1", displayName: "默认", authorizationState: .connected)]),
        (.deepseek, [.init(accountID: "d1", displayName: "默认", authorizationState: .connected)]),
    ]

    /// Codex 账号列表由 `model.codexAccountStatuses` 单独驱动；未填充时新版扁平侧栏会误显未配置灰点。
    static func populateExtraAccounts(on model: AppModel) {
        let codex = accounts.first { $0.0 == .codex }?.1 ?? []
        model.setCodexAccountIndex(codex.map { account in
            CodexAccountStatus(
                accountID: account.accountID,
                displayName: account.displayName,
                authorizationState: .connected,
                credentialOrigin: .Bruce,
                storageBlocked: false,
                updatedAt: nil
            )
        })
    }

    static func assignEgress(_ groups: inout EgressCountryGroups) throws {
        try groups.addCountry("JP")
        try groups.setProxyPort(7891, for: "JP")
        try groups.assign(.codex, to: "JP")
        groups.setLastTestResult("线路探测匹配 · 103.6.***.*** (SG)", for: "SG")
        groups.setLastTestResult("线路探测匹配 · 203.104.***.*** (JP)", for: "JP")
    }

    /// `blocked` 为真时换成出口国家不符的订阅状态，其余数据不变。
    static func artifact(at url: URL, blocked: Bool) throws -> JSONValue {
        guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)),
              case .object(var artifact)? = root["artifact"] else { throw CocoaError(.fileReadCorruptFile) }
        if blocked { artifact["services"] = root["blockedServices"] }
        return .object(artifact)
    }

    /// 请求日志页的响应：汇总与样例的近 7 天一致，明细为当天最近 40 条。
    static func requestLogResponse(for url: URL) throws -> String {
        struct Sample: Decodable {
            struct Log: Decodable { let tokens: UInt64; let costUsd: Double; let requests: UInt64 }
            let requestLog: Log
        }
        let log = try JSONDecoder().decode(Sample.self, from: Data(contentsOf: url)).requestLog
        let sources = [
            ("claude-code", "claude-opus-5-6", "anthropic", 2_812, 1_840, 186_300, 0.0853),
            ("codex", "gpt-6.2-sol", "openai", 5_420, 2_310, 141_200, 0.0481),
            ("kimi-code-cli", "k3", "moonshot", 3_204, 1_655, 98_000, 0.0638),
            ("opencode", "glm-5.3", "bigmodel", 4_031, 1_102, 62_400, 0.0267),
        ]
        let entries = (0..<40).map { index -> String in
            let (agent, model, provider, input, output, read, cost) = sources[[0, 1, 0, 2, 0, 3, 1, 0, 2, 1][index % 10]]
            let at = 1_798_449_480_000 - index * 97_000 - (index % 3) * 21_000
            return """
            {"requestId":"r\(index)","agentId":"\(agent)","model":"\(model)","rawModel":"\(model)",
             "providerId":"\(provider)","occurredAt":\(at),"input":\(input),"output":\(output),
             "cacheRead":\(read),"cacheCreation":0,"cacheCreation1h":0,
             "costUsd":\(cost),"pricingModel":"\(model)","statusCode":200,
             "project":"\(["bruce", "atlas", "bruce", "notes"][index % 4])","fidelity":"session",
             "latencyMs":\(4_200 + index * 310),"firstTokenMs":\(620 + index * 40),
             "timingSource":"\(index.isMultiple(of: 2) ? "native" : "estimated")"}
            """
        }
        // 页签上的「供应商 / 模型」计数取自这里，与明细使用同一组来源。
        let totals = sources.enumerated().map { index, _ in
            """
            "requestCount":\(412 - index * 96),"tokens":\(412_600 - index * 98_000),
             "costUsd":\(0.324 - Double(index) * 0.08),"pricedRequestCount":\(412 - index * 96),
             "unpricedRequestCount":0,"cacheReadTokens":\(385_200 - index * 96_300),
             "cacheableInputTokens":\(404_800 - index * 90_100),"speedOutputTokens":\(7_360 - index * 900),
             "speedLatencyMs":\(21_600 + index * 1_400),"nativeFirstTokenMedianMs":\(660 + index * 120),
             "nativeFirstTokenSampleCount":3,"estimatedFirstTokenMedianMs":null,"estimatedFirstTokenSampleCount":0
            """
        }
        let providers = zip(sources, totals).map { "{\"agentId\":\"\($0.0)\",\"providerId\":\"\($0.2)\",\($1)}" }
        let models = zip(sources, totals).map { "{\"model\":\"\($0.1)\",\($1)}" }
        let names = sources.map { "\"\($0.1)\"" }
        return """
        {"schemaVersion":1,"runId":"site","module":"request-log","status":"success",
         "diagnostics":[],"credentialUpdates":[],"credentialChallenges":[],
         "artifact":{"total":\(log.requests),"page":0,"pageSize":50,"models":[\(names.joined(separator: ","))],
           "summary":{"tokens":\(log.tokens),"costUsd":\(String(format: "%.2f", log.costUsd)),
             "avgTokens":\(Int((Double(log.tokens) / Double(log.requests)).rounded())),
             "pricedRequestCount":\(log.requests),"unpricedRequestCount":0},
           "stats":{"providers":[\(providers.joined(separator: ","))],"models":[\(models.joined(separator: ","))]},
           "entries":[\(entries.joined(separator: ","))]}}
        """
    }
}

/// 月度账单：用量与等价费用来自样例，订阅费用为虚构的固定档位。
@MainActor
final class SiteBilling: BillingBridgeTransport {
    private struct Sample: Decodable {
        struct Vendor: Decodable { let id: String; let tokens: UInt64; let equivUsd: Double }
        struct Month: Decodable {
            let month: String
            let tokens: UInt64
            let equivUsd: Double
            let savingsUsd: Double
            let hitRate: Double
            let vendors: [Vendor]
        }
        let billing: [Month]
    }

    private struct Row {
        let id: String
        let name: String
        let tier: String?
        let accounts: Int
        let cny: Double
        let kind: String
    }

    private static let fx = 7.2
    private let months: [Sample.Month]

    init(sample: URL) throws {
        months = try JSONDecoder().decode(Sample.self, from: Data(contentsOf: sample)).billing
    }

    func queryMonthly(months count: Int, now: Date, timeZone: TimeZone) async throws -> BillingMonthlyReport {
        BillingMonthlyReport(fxUsdCny: Self.fx, months: months.map(Self.summary))
    }

    func syncMonthSnapshot(
        month: String, snapshots: [BillingMonthPlanSnapshotInput]
    ) async throws -> BillingSyncSnapshotReceipt {
        throw BillingClientError.collector("样例不写入账本")
    }

    func recordManualTopup(_ request: BillingManualTopupRequest) async throws -> BillingManualTopupReceipt {
        throw BillingClientError.collector("样例不写入账本")
    }

    /// 每家订阅从某个月开始付费，部分在途中升档或加开账号。
    private static func subscriptions(in month: String) -> [Row] {
        let rows: [(since: String, row: Row)] = [
            ("2026-07", Row(id: "claude", name: "Claude", tier: month < "2026-10" ? "Max" : "Ultra", accounts: 1,
                            cny: month < "2026-10" ? 720 : 1_440, kind: "subscription")),
            ("2026-08", Row(id: "codex", name: "Codex", tier: "Pro 100", accounts: month < "2026-11" ? 1 : 2,
                            cny: month < "2026-11" ? 720 : 1_440, kind: "subscription")),
            ("2026-09", Row(id: "zhipu", name: "Z.ai / 智谱", tier: "Pro", accounts: 1, cny: 538, kind: "subscription")),
            ("2026-07", Row(id: "kimi", name: "Kimi", tier: "Pro", accounts: 1, cny: 199, kind: "subscription")),
        ]
        return rows.filter { $0.since <= month }.map(\.row)
    }

    private static func summary(_ m: Sample.Month) -> BillingMonthSummary {
        let current = m.month == "2026-12"
        let days = current ? 28 : 30
        let length = current ? 31 : 30
        let usage = Dictionary(uniqueKeysWithValues: m.vendors.map { ($0.id, $0) })
        let balance = (usage["deepseek"]?.equivUsd ?? 0) * fx
        let rows = subscriptions(in: m.month)
            + [Row(id: "deepseek", name: "DeepSeek", tier: nil, accounts: 1, cny: balance, kind: "balance")]
        let actual = rows.reduce(0) { $0 + $1.cny }
        let equivalent = m.equivUsd * fx
        return BillingMonthSummary(
            month: m.month, daysElapsed: days, totalDays: length, isCurrentMonth: current,
            totalActualCny: actual, fixedSubscriptionCny: actual - balance, balanceSpendCny: balance,
            equivApiCny: equivalent, netSavedCny: equivalent - actual, roiRatio: equivalent / actual,
            blendedPer1MCny: actual / Double(m.tokens) * 1e6, apiPer1MCny: equivalent / Double(m.tokens) * 1e6,
            cacheSavingsCny: m.savingsUsd * fx, cacheHitRate: m.hitRate, totalTokens: m.tokens,
            dailySpendCny: actual / Double(days),
            projectedMonthCny: actual - balance + balance / Double(days) * Double(length), fxUsdCny: fx,
            entries: rows.sorted { $0.cny > $1.cny }.map { row in
                let value = (usage[row.id]?.equivUsd ?? 0) * fx
                return BillingMonthEntry(
                    vendorId: row.id, displayName: row.name, tierName: row.tier,
                    accountCount: row.accounts, billingKind: row.kind, actualCny: row.cny,
                    sharePercent: row.cny / actual * 100, equivApiCny: value,
                    tokens: usage[row.id]?.tokens ?? 0, roiRatio: row.cny > 0 ? value / row.cny : nil,
                    currentBalanceCny: row.kind == "balance" ? 128.4 : nil, ledgerEvents: []
                )
            }
        )
    }
}
