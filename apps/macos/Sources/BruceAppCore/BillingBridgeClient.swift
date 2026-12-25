import BruceOnboardingCore
import Foundation

// MARK: - Bridge module="billing" 强类型模型 (T58, design/18 R4.2/R4.3)

package struct BillingLedgerEventItem: Codable, Equatable, Sendable, Identifiable {
    package let id: Int64
    package let providerId: String
    package let accountId: String
    package let occurredAt: String
    package let month: String
    package let kind: String
    package let delta: Double
    package let balanceAfter: Double?
    package let currency: String
    package let note: String
    package let source: String

    package init(
        id: Int64,
        providerId: String,
        accountId: String,
        occurredAt: String,
        month: String,
        kind: String,
        delta: Double,
        balanceAfter: Double?,
        currency: String,
        note: String,
        source: String
    ) {
        self.id = id
        self.providerId = providerId
        self.accountId = accountId
        self.occurredAt = occurredAt
        self.month = month
        self.kind = kind
        self.delta = delta
        self.balanceAfter = balanceAfter
        self.currency = currency
        self.note = note
        self.source = source
    }
}

package struct BillingMonthEntry: Codable, Equatable, Sendable, Identifiable {
    package let vendorId: String
    package let displayName: String
    package let tierName: String?
    package let accountCount: Int
    package let billingKind: String
    package let actualCny: Double
    package let sharePercent: Double
    package let equivApiCny: Double
    package let tokens: UInt64
    package let roiRatio: Double?
    package let currentBalanceCny: Double?
    package let ledgerEvents: [BillingLedgerEventItem]

    package var id: String { vendorId }

    package var isBalanceKind: Bool { billingKind == "balance" }

    package init(
        vendorId: String,
        displayName: String,
        tierName: String?,
        accountCount: Int,
        billingKind: String,
        actualCny: Double,
        sharePercent: Double,
        equivApiCny: Double,
        tokens: UInt64,
        roiRatio: Double?,
        currentBalanceCny: Double?,
        ledgerEvents: [BillingLedgerEventItem]
    ) {
        self.vendorId = vendorId
        self.displayName = displayName
        self.tierName = tierName
        self.accountCount = accountCount
        self.billingKind = billingKind
        self.actualCny = actualCny
        self.sharePercent = sharePercent
        self.equivApiCny = equivApiCny
        self.tokens = tokens
        self.roiRatio = roiRatio
        self.currentBalanceCny = currentBalanceCny
        self.ledgerEvents = ledgerEvents
    }
}

package struct BillingMonthSummary: Codable, Equatable, Sendable, Identifiable {
    package let month: String
    package let daysElapsed: Int
    package let totalDays: Int
    package let isCurrentMonth: Bool
    package let totalActualCny: Double
    package let fixedSubscriptionCny: Double
    package let balanceSpendCny: Double
    package let equivApiCny: Double
    package let netSavedCny: Double
    package let roiRatio: Double?
    package let blendedPer1MCny: Double?
    package let apiPer1MCny: Double?
    package let cacheSavingsCny: Double
    package let cacheHitRate: Double?
    package let totalTokens: UInt64
    package let dailySpendCny: Double?
    package let projectedMonthCny: Double
    package let fxUsdCny: Double
    package let entries: [BillingMonthEntry]

    package var id: String { month }

    enum CodingKeys: String, CodingKey {
        case month
        case daysElapsed
        case totalDays
        case isCurrentMonth
        case totalActualCny
        case fixedSubscriptionCny
        case balanceSpendCny
        case equivApiCny
        case netSavedCny
        case roiRatio
        case blendedPer1MCny = "blendedPer1mCny"
        case apiPer1MCny = "apiPer1mCny"
        case cacheSavingsCny
        case cacheHitRate
        case totalTokens
        case dailySpendCny
        case projectedMonthCny
        case fxUsdCny
        case entries
    }

    package init(
        month: String,
        daysElapsed: Int,
        totalDays: Int,
        isCurrentMonth: Bool,
        totalActualCny: Double,
        fixedSubscriptionCny: Double,
        balanceSpendCny: Double,
        equivApiCny: Double,
        netSavedCny: Double,
        roiRatio: Double?,
        blendedPer1MCny: Double?,
        apiPer1MCny: Double?,
        cacheSavingsCny: Double,
        cacheHitRate: Double?,
        totalTokens: UInt64,
        dailySpendCny: Double?,
        projectedMonthCny: Double,
        fxUsdCny: Double,
        entries: [BillingMonthEntry]
    ) {
        self.month = month
        self.daysElapsed = daysElapsed
        self.totalDays = totalDays
        self.isCurrentMonth = isCurrentMonth
        self.totalActualCny = totalActualCny
        self.fixedSubscriptionCny = fixedSubscriptionCny
        self.balanceSpendCny = balanceSpendCny
        self.equivApiCny = equivApiCny
        self.netSavedCny = netSavedCny
        self.roiRatio = roiRatio
        self.blendedPer1MCny = blendedPer1MCny
        self.apiPer1MCny = apiPer1MCny
        self.cacheSavingsCny = cacheSavingsCny
        self.cacheHitRate = cacheHitRate
        self.totalTokens = totalTokens
        self.dailySpendCny = dailySpendCny
        self.projectedMonthCny = projectedMonthCny
        self.fxUsdCny = fxUsdCny
        self.entries = entries
    }
}

package struct BillingMonthlyReport: Codable, Equatable, Sendable {
    package let schemaVersion: Int
    package let module: String
    package let operation: String
    package let generatedAt: String
    package let fxUsdCny: Double
    package let months: [BillingMonthSummary]

    package init(
        schemaVersion: Int = 1,
        module: String = "billing",
        operation: String = "queryMonthly",
        generatedAt: String = "",
        fxUsdCny: Double,
        months: [BillingMonthSummary]
    ) {
        self.schemaVersion = schemaVersion
        self.module = module
        self.operation = operation
        self.generatedAt = generatedAt
        self.fxUsdCny = fxUsdCny
        self.months = months
    }
}

package struct BillingMonthPlanSnapshotInput: Codable, Equatable, Sendable {
    package let month: String
    package let vendorId: String
    package let tierId: String
    package let cycle: String
    package let accountCount: Int
    package let unitPrice: Double
    package let currency: String
    package let included: Bool
    package let autoDetected: Bool
    package let updatedAt: String

    package init(
        month: String,
        vendorId: String,
        tierId: String,
        cycle: String,
        accountCount: Int,
        unitPrice: Double,
        currency: String,
        included: Bool,
        autoDetected: Bool,
        updatedAt: String
    ) {
        self.month = month
        self.vendorId = vendorId
        self.tierId = tierId
        self.cycle = cycle
        self.accountCount = accountCount
        self.unitPrice = unitPrice
        self.currency = currency
        self.included = included
        self.autoDetected = autoDetected
        self.updatedAt = updatedAt
    }
}

package struct BillingManualTopupRequest: Codable, Equatable, Sendable {
    package let providerId: String
    package let accountId: String
    package let occurredAt: String
    package let month: String
    package let amount: Double
    package let currency: String
    package let note: String

    package init(
        providerId: String,
        accountId: String,
        occurredAt: String,
        month: String,
        amount: Double,
        currency: String,
        note: String
    ) {
        self.providerId = providerId
        self.accountId = accountId
        self.occurredAt = occurredAt
        self.month = month
        self.amount = amount
        self.currency = currency
        self.note = note
    }
}

package struct BillingSyncSnapshotReceipt: Codable, Equatable, Sendable {
    package let month: String
    package let writtenCount: Int
}

package struct BillingManualTopupReceipt: Codable, Equatable, Sendable {
    package let event: BillingLedgerEventItem
}

package enum BillingClientError: Error, Equatable, Sendable, LocalizedError {
    case missingExecutable
    case launchFailed
    case timedOut
    case processFailed(exitCode: Int32)
    case invalidEnvelope
    case collector(String)

    package var errorDescription: String? {
        switch self {
        case .missingExecutable: return "未找到采集器二进制，无法查询账单"
        case .launchFailed: return "账单聚合进程启动失败"
        case .timedOut: return "账单查询超时"
        case .processFailed(let code): return "账单聚合进程异常退出 (\(code))"
        case .invalidEnvelope: return "账单聚合响应格式无效"
        case .collector(let message): return message
        }
    }
}

// MARK: - 传输边界协议（供生产子进程与单测桩共用）

@MainActor
package protocol BillingBridgeTransport: AnyObject {
    func queryMonthly(months: Int, now: Date, timeZone: TimeZone) async throws -> BillingMonthlyReport
    func syncMonthSnapshot(month: String, snapshots: [BillingMonthPlanSnapshotInput]) async throws -> BillingSyncSnapshotReceipt
    func recordManualTopup(_ request: BillingManualTopupRequest) async throws -> BillingManualTopupReceipt
}

// MARK: - 生产实现：经 Bruce-collector Bridge module="billing"

@MainActor
package final class CollectorBillingBridgeClient: BillingBridgeTransport {
    private static let queryTimeout: Duration = .seconds(15)

    private let executableURL: URL?
    private let homeURL: URL
    private let pathOverrides: [String: String]
    private let launcher: CollectorProcessLaunching

    package convenience init(
        executableURL: URL?,
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        pathOverrides: [String: String] = [:]
    ) {
        self.init(
            executableURL: executableURL,
            homeURL: homeURL,
            pathOverrides: pathOverrides,
            launcher: SystemCollectorProcessLauncher()
        )
    }

    init(
        executableURL: URL?,
        homeURL: URL,
        pathOverrides: [String: String],
        launcher: CollectorProcessLaunching
    ) {
        self.executableURL = executableURL
        self.homeURL = homeURL
        self.pathOverrides = pathOverrides
        self.launcher = launcher
    }

    package func queryMonthly(
        months: Int,
        now: Date,
        timeZone: TimeZone
    ) async throws -> BillingMonthlyReport {
        var context = baseContext(operation: "queryMonthly")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        context["now"] = .string(formatter.string(from: now))
        context["timezone"] = .string(timeZone.identifier)
        context["months"] = .integer(min(max(months, 1), 12))

        if BuiltinModelPricingCatalog.currentSource == .synced,
           let raw = BuiltinModelPricingCatalog.activeCatalogJSONData,
           let value = try? JSONDecoder().decode(JSONValue.self, from: raw) {
            context["pricingCatalog"] = value
        }
        if BuiltinCodingPlanCatalog.currentSource == .synced,
           let raw = BuiltinCodingPlanCatalog.activeCatalogJSONData,
           let value = try? JSONDecoder().decode(JSONValue.self, from: raw) {
            context["codingPlans"] = value
        }
        return try await invoke(context: context, as: BillingMonthlyReport.self)
    }

    package func syncMonthSnapshot(
        month: String,
        snapshots: [BillingMonthPlanSnapshotInput]
    ) async throws -> BillingSyncSnapshotReceipt {
        var context = baseContext(operation: "syncMonthSnapshot")
        context["billingMonth"] = .string(month)
        let encoded = try JSONEncoder().encode(["snapshots": snapshots])
        context["billingPayload"] = try JSONDecoder().decode(JSONValue.self, from: encoded)
        return try await invoke(context: context, as: BillingSyncSnapshotReceipt.self)
    }

    package func recordManualTopup(
        _ request: BillingManualTopupRequest
    ) async throws -> BillingManualTopupReceipt {
        var context = baseContext(operation: "recordManualTopup")
        let encoded = try JSONEncoder().encode(request)
        context["billingPayload"] = try JSONDecoder().decode(JSONValue.self, from: encoded)
        return try await invoke(context: context, as: BillingManualTopupReceipt.self)
    }

    private func baseContext(operation: String) -> [String: JSONValue] {
        var context: [String: JSONValue] = [
            "home": .string(homeURL.path),
            "operation": .string(operation),
        ]
        if !pathOverrides.isEmpty {
            context["paths"] = .object(pathOverrides.mapValues(JSONValue.string))
        }
        return context
    }

    private func invoke<Artifact: Decodable>(
        context: [String: JSONValue],
        as _: Artifact.Type
    ) async throws -> Artifact {
        guard let executableURL else {
            throw BillingClientError.missingExecutable
        }
        let bridgeRequest = BillingBridgeRequest(
            schemaVersion: 1,
            runId: UUID().uuidString.lowercased(),
            module: "billing",
            timeouts: .init(externalRequestSeconds: 2, moduleSeconds: 15),
            context: context,
            credentials: [:]
        )
        let input = try JSONEncoder().encode(bridgeRequest)
        let output = try await run(executableURL: executableURL, input: input)
        guard output.exitCode == 0 else {
            throw BillingClientError.processFailed(exitCode: output.exitCode)
        }
        let envelope: BillingBridgeEnvelope<Artifact>
        do {
            envelope = try JSONDecoder().decode(BillingBridgeEnvelope<Artifact>.self, from: output.stdout)
        } catch {
            throw BillingClientError.invalidEnvelope
        }
        guard envelope.status == "success", let artifact = envelope.artifact else {
            let message = envelope.diagnostics.first?.message ?? "账单操作失败"
            throw BillingClientError.collector(message)
        }
        return artifact
    }

    private func run(executableURL: URL, input: Data) async throws -> CollectorProcessOutput {
        let gate = BillingProcessGate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.continuation = continuation
                do {
                    let handle = try launcher.launch(
                        executableURL: executableURL,
                        arguments: [],
                        input: input
                    ) { result in
                        guard !gate.settled else { return }
                        gate.settled = true
                        gate.timeoutTask?.cancel()
                        let cont = gate.continuation
                        gate.continuation = nil
                        switch result {
                        case .success(let output):
                            cont?.resume(returning: output)
                        case .failure:
                            cont?.resume(throwing: BillingClientError.launchFailed)
                        }
                    }
                    gate.handle = handle
                    gate.timeoutTask = Task { @MainActor in
                        try? await Task.sleep(for: Self.queryTimeout)
                        guard !gate.settled else { return }
                        gate.settled = true
                        gate.handle?.forceTerminate()
                        let cont = gate.continuation
                        gate.continuation = nil
                        cont?.resume(throwing: BillingClientError.timedOut)
                    }
                } catch {
                    gate.settled = true
                    let cont = gate.continuation
                    gate.continuation = nil
                    cont?.resume(throwing: BillingClientError.launchFailed)
                }
            }
        } onCancel: {
            Task { @MainActor in
                gate.cancel()
            }
        }
    }
}

@MainActor
private final class BillingProcessGate {
    var settled = false
    var handle: CollectorProcessHandling?
    var timeoutTask: Task<Void, Never>?
    var continuation: CheckedContinuation<CollectorProcessOutput, Error>?

    func cancel() {
        guard !settled else { return }
        settled = true
        timeoutTask?.cancel()
        timeoutTask = nil
        handle?.forceTerminate()
        let cont = continuation
        continuation = nil
        cont?.resume(throwing: CancellationError())
    }
}

private struct BillingBridgeRequest: Encodable {
    let schemaVersion: Int
    let runId: String
    let module: String
    let timeouts: Timeouts
    let context: [String: JSONValue]
    let credentials: [String: JSONValue]

    struct Timeouts: Encodable {
        let externalRequestSeconds: Double
        let moduleSeconds: Double
    }
}

private struct BillingBridgeEnvelope<Artifact: Decodable>: Decodable {
    let status: String
    let artifact: Artifact?
    let diagnostics: [BridgeDiagnostic]
}
