import Foundation
@testable import BruceAppCore

private enum RequestLogHarnessFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw RequestLogHarnessFailure.expectation(message)
    }
}

@MainActor
private final class FakeProcessHandle: CollectorProcessHandling {
    func requestCancellation() {}
    func forceTerminate() {}
}

@MainActor
private final class FakeLauncher: CollectorProcessLaunching {
    var stdout = Data()
    var exitCode: Int32 = 0
    private(set) var lastInput: Data?

    func launch(
        executableURL: URL,
        arguments: [String],
        input: Data,
        completion: @escaping @MainActor (Result<CollectorProcessOutput, Error>) -> Void
    ) throws -> CollectorProcessHandling {
        lastInput = input
        let output = CollectorProcessOutput(
            stdout: stdout,
            stderr: Data(),
            exitCode: exitCode
        )
        completion(.success(output))
        return FakeProcessHandle()
    }
}

/// Holds every launch until the test completes it, so queries can finish in any order.
@MainActor
private final class DeferredLauncher: CollectorProcessLaunching {
    struct Pending {
        let context: [String: Any]
        let complete: @MainActor (Result<CollectorProcessOutput, Error>) -> Void
    }

    private(set) var pending: [Pending] = []

    func launch(
        executableURL: URL,
        arguments: [String],
        input: Data,
        completion: @escaping @MainActor (Result<CollectorProcessOutput, Error>) -> Void
    ) throws -> CollectorProcessHandling {
        let json = try JSONSerialization.jsonObject(with: input) as? [String: Any]
        pending.append(Pending(context: json?["context"] as? [String: Any] ?? [:], complete: completion))
        return FakeProcessHandle()
    }

    /// Complete launch `index` with a page of `ids` (`total` defaults to the id count).
    func finish(_ index: Int, ids: [String], total: Int? = nil) {
        let entries = ids.map { id in
            """
            {"requestId":"\(id)","agentId":"claude-code","model":"m","rawModel":"m","occurredAt":1,\
            "input":1,"output":1,"cacheRead":0,"cacheCreation":0,"costUsd":null,"statusCode":200,\
            "project":null,"fidelity":"exact","latencyMs":null,"firstTokenMs":null}
            """
        }
        let body = """
            {"schemaVersion":1,"runId":"x","generatedAt":"x","status":"success","artifact":{
            "schemaVersion":1,"module":"request-log","generatedAt":"x","total":\(total ?? ids.count),
            "page":0,"pageSize":50,"summary":{"tokens":0,"costUsd":0,"avgTokens":0},"models":[],
            "entries":[\(entries.joined(separator: ","))]},"credentialUpdates":[],
            "credentialChallenges":[],"diagnostics":[]}
            """
        pending[index].complete(.success(
            CollectorProcessOutput(stdout: Data(body.utf8), stderr: Data(), exitCode: 0)
        ))
    }

    func fail(_ index: Int, error: Error) {
        pending[index].complete(.failure(error))
    }
}

@MainActor
private func settle(until condition: () -> Bool) async throws {
    for _ in 0..<200 where !condition() {
        await Task.yield()
    }
    try expect(condition(), "async work did not settle")
}

@MainActor
private final class FakeRefreshTimerToken: RunnerTimerToken {
    let delay: TimeInterval
    let action: @MainActor () -> Void
    var cancelled = false
    var fired = false

    init(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.action = action
    }

    func cancel() {
        cancelled = true
    }

    func fire() {
        guard !cancelled, !fired else { return }
        fired = true
        action()
    }
}

@MainActor
private final class FakeRefreshTimerScheduler: RunnerTimerScheduling {
    private(set) var jobs: [FakeRefreshTimerToken] = []

    func schedule(
        after seconds: Double,
        action: @escaping @MainActor () -> Void
    ) -> RunnerTimerToken {
        let job = FakeRefreshTimerToken(delay: seconds, action: action)
        jobs.append(job)
        return job
    }

    func pending(after delay: TimeInterval? = nil) -> [FakeRefreshTimerToken] {
        jobs.filter { job in
            guard !job.cancelled, !job.fired else { return false }
            if let delay {
                return abs(job.delay - delay) < 0.0001
            }
            return true
        }
    }
}

@MainActor
private final class CoordinatorTestState {
    var now = Date(timeIntervalSince1970: 1_000)
    var outcomes: [LocalObservationOutcome] = []
    var observeCount = 0
    var reloads: [Bool] = []
}

struct RequestLogHarness {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            print("usage: BruceRequestLogHarness <repository-root>")
            exit(2)
        }
        try await run(repository: URL(fileURLWithPath: CommandLine.arguments[1]))
    }

    /// 测试入口 (C270): 不读 CLI 参数、不退出进程。
    static func run(repository: URL) async throws {
        try await clientDecodesPage()
        try await clientMapsCollectorError()
        try await missingExecutableFailsClosed()
        try modelDecodingIsTolerantToOptionalNotice()
        try agentFilterSingleSelectAndReconcile()
        try supportedAgentsMatchCollectorScope(repository: repository)
        try displayModelFallsBackToRawLabel()
        try speedPolicyAndTimingSourceMatchSharedFixture(repository: repository)
        try statsPolicyMatchesSharedFixture(repository: repository)
        try statsContentStatePriorityAndLegacyCollector()
        try statsSortingPolicy()
        try summaryBarUnpricedPolicy(repository: repository)
        try formattingPolicy()
        try timingSourceDecodesForEntryAndLegacyRows()
        try await userQuerySupersedesInFlightBackgroundQuery()
        try await backgroundRefreshSkipsWhileQueryInFlight()
        try await shrunkTotalFallsBackToLastPage()
        try await refreshPolicyAndCoordinatorBehavior()
        try await refreshCoordinatorManualSkippedOrFailedStillReloads()
        try await availableAgentsUpdatePreservesValidSelectionAndFallsBack()
        try await singleSelectAgentLaunchesOwnQueryAndKeepsSelectionOnRepeat()
        try await tabAwareRefreshInPlace()
        print("BruceRequestLogHarness: all checks passed")
    }

    /// 2026-12-22: 速度策略契约 fixture 与 mac 实现一致 (Windows TD-014 复用同一夹具)。
    private static func speedPolicyAndTimingSourceMatchSharedFixture(repository: URL) throws {
        struct Thresholds: Decodable {
            let minOutputTokens: UInt64
            let minLatencyMs: Int64
            let maxTokensPerSecond: UInt64
        }
        struct Case: Decodable {
            let name: String
            let output: UInt64
            let latencyMs: Int64?
            let statusCode: Int
            let expectedSpeed: Double?
            let expectedText: String
            let timingSource: String?
            let expectedSourceLabel: String
        }
        struct SummaryCase: Decodable {
            let name: String
            let speedOutputTokens: UInt64
            let speedLatencyMs: UInt64
            let expectedSpeed: Double?
            let expectedText: String
        }
        struct Fixture: Decodable {
            let thresholds: Thresholds
            let cases: [Case]
            let summaryCases: [SummaryCase]
        }
        let fixture = try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: repository.appendingPathComponent(
                "tests/fixtures/bridge/request-log-speed-policy.json"
            ))
        )
        try expect(
            fixture.thresholds.minOutputTokens == RequestLogSpeedPolicy.minOutputTokens,
            "minOutputTokens fixture mismatch"
        )
        try expect(
            fixture.thresholds.minLatencyMs == RequestLogSpeedPolicy.minLatencyMs,
            "minLatencyMs fixture mismatch"
        )
        try expect(
            fixture.thresholds.maxTokensPerSecond == RequestLogSpeedPolicy.maxTokensPerSecond,
            "maxTokensPerSecond fixture mismatch"
        )
        for item in fixture.cases {
            let speed = RequestLogSpeedPolicy.tokensPerSecond(
                output: item.output,
                latencyMs: item.latencyMs,
                statusCode: item.statusCode
            )
            switch (speed, item.expectedSpeed) {
            case (nil, nil):
                break
            case let (actual?, expected?):
                try expect(
                    abs(actual - expected) < 0.0001,
                    "speed case \(item.name): got \(actual), expected \(expected)"
                )
            default:
                throw RequestLogHarnessFailure.expectation(
                    "speed case \(item.name): got \(String(describing: speed)), expected \(String(describing: item.expectedSpeed))"
                )
            }
            try expect(
                RequestLogSpeedPolicy.speedText(speed) == item.expectedText,
                "speed text case \(item.name)"
            )
            try expect(
                RequestLogSpeedPolicy.timingSourceLabel(item.timingSource) == item.expectedSourceLabel,
                "timing source label case \(item.name)"
            )
        }
        for item in fixture.summaryCases {
            let speed = RequestLogStatsPolicy.summarySpeed(
                speedOutputTokens: item.speedOutputTokens,
                speedLatencyMs: item.speedLatencyMs
            )
            switch (speed, item.expectedSpeed) {
            case (nil, nil):
                break
            case let (actual?, expected?):
                try expect(
                    abs(actual - expected) < 0.0001,
                    "summary speed case \(item.name): got \(actual), expected \(expected)"
                )
            default:
                throw RequestLogHarnessFailure.expectation(
                    "summary speed case \(item.name): got \(String(describing: speed)), expected \(String(describing: item.expectedSpeed))"
                )
            }
            try expect(
                RequestLogStatsPolicy.summarySpeedText(
                    speedOutputTokens: item.speedOutputTokens,
                    speedLatencyMs: item.speedLatencyMs
                ) == item.expectedText,
                "summary speed text case \(item.name)"
            )
        }
    }

    /// design/17 §4.2.7: 统计/标签/排序共享夹具与 mac 纯策略一致。
    private static func statsPolicyMatchesSharedFixture(repository: URL) throws {
        struct LabelCase: Decodable {
            let providerId: String?
            let agentId: String
            let agentName: String
            let expected: String
        }
        struct StatsCase: Decodable {
            let name: String
            let expectedProviders: [RequestLogProviderStatRow]
            let expectedModels: [RequestLogModelStatRow]
        }
        struct SortProviderRow: Decodable {
            let agentId: String
            let providerId: String?
            let requestCount: UInt64
        }
        struct SortProviderKey: Decodable {
            let agentId: String
            let providerId: String?
        }
        struct SortModelRow: Decodable {
            let model: String?
            let requestCount: UInt64
        }
        struct SortCases: Decodable {
            let providerRows: [SortProviderRow]
            let expectedProviderOrder: [SortProviderKey]
            let modelRows: [SortModelRow]
            let expectedModelOrder: [String?]
        }
        struct Fixture: Decodable {
            let providerLabels: [LabelCase]
            let statsCases: [StatsCase]
            let sortCases: SortCases
        }
        let fixture = try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: repository.appendingPathComponent(
                "tests/fixtures/bridge/request-log-stats-cases.json"
            ))
        )
        for item in fixture.providerLabels {
            try expect(
                RequestLogViewModel.agentName(item.agentId) == item.agentName,
                "label fixture agent name mismatch for \(item.agentId)"
            )
            try expect(
                RequestLogStatsPolicy.providerLabel(
                    agentId: item.agentId,
                    providerId: item.providerId
                ) == item.expected,
                "provider label fixture mismatch for \(item.providerId ?? "nil")"
            )
        }
        let stats = try expectUnwrap(fixture.statsCases.first, "stats fixture case")
        try expect(
            !stats.expectedProviders.isEmpty && !stats.expectedModels.isEmpty,
            "stats fixture rows"
        )
        let providerOrder = RequestLogStatsPolicy.sortedProviders(
            stats.expectedProviders,
            by: RequestLogStatsSort()
        )
        try expect(
            providerOrder.map(\.id) == stats.expectedProviders.map(\.id),
            "default provider sort must match fixture order"
        )
        let modelOrder = RequestLogStatsPolicy.sortedModels(
            stats.expectedModels,
            by: RequestLogStatsSort()
        )
        try expect(
            modelOrder.map(\.id) == stats.expectedModels.map(\.id),
            "default model sort must match fixture order"
        )

        let paid = stats.expectedProviders[0]
        try expect(
            RequestLogStatsPolicy.providerLabel(
                agentId: paid.agentId,
                providerId: paid.providerId
            ) == "Anthropic",
            "built-in Anthropic label"
        )
        try expect(
            RequestLogStatsPolicy.costText(
                costUsd: paid.costUsd,
                pricedRequestCount: paid.pricedRequestCount
            ) == "$0.88",
            "priced cost formatting"
        )
        try expect(
            RequestLogStatsPolicy.cacheHitRateText(
                cacheReadTokens: paid.cacheReadTokens,
                cacheableInputTokens: paid.cacheableInputTokens
            ) == "22.2%",
            "hit rate formatting"
        )
        try expect(
            RequestLogStatsPolicy.summarySpeedText(
                speedOutputTokens: paid.speedOutputTokens,
                speedLatencyMs: paid.speedLatencyMs
            ) == "≈310/s",
            "weighted summary speed"
        )
        try expect(
            RequestLogStatsPolicy.firstTokenText(
                nativeMedianMs: paid.nativeFirstTokenMedianMs,
                nativeSampleCount: paid.nativeFirstTokenSampleCount,
                estimatedMedianMs: paid.estimatedFirstTokenMedianMs,
                estimatedSampleCount: paid.estimatedFirstTokenSampleCount
            ) == "400ms",
            "native first token median wins"
        )
        let paidTooltip = RequestLogStatsPolicy.firstTokenTooltip(
            nativeMedianMs: paid.nativeFirstTokenMedianMs,
            nativeSampleCount: paid.nativeFirstTokenSampleCount,
            estimatedMedianMs: paid.estimatedFirstTokenMedianMs,
            estimatedSampleCount: paid.estimatedFirstTokenSampleCount
        )
        try expect(
            paidTooltip.contains("原生计时") && paidTooltip.contains("≈200ms")
                && paidTooltip.contains("2") && paidTooltip.contains("1"),
            "dual first-token tooltip must list both medians and sample counts"
        )

        let unpriced = stats.expectedProviders[1]
        try expect(
            RequestLogStatsPolicy.costText(
                costUsd: unpriced.costUsd,
                pricedRequestCount: unpriced.pricedRequestCount
            ) == "未计价",
            "unpriced group shows 未计价"
        )
        try expect(
            RequestLogStatsPolicy.cacheHitRateText(
                cacheReadTokens: unpriced.cacheReadTokens,
                cacheableInputTokens: unpriced.cacheableInputTokens
            ) == "20.0%",
            "hit rate case"
        )
        try expect(
            RequestLogStatsPolicy.summarySpeedText(
                speedOutputTokens: unpriced.speedOutputTokens,
                speedLatencyMs: unpriced.speedLatencyMs
            ) == "≈50/s",
            "unpriced provider speed"
        )
        try expect(
            RequestLogStatsPolicy.firstTokenText(
                nativeMedianMs: unpriced.nativeFirstTokenMedianMs,
                nativeSampleCount: unpriced.nativeFirstTokenSampleCount,
                estimatedMedianMs: unpriced.estimatedFirstTokenMedianMs,
                estimatedSampleCount: unpriced.estimatedFirstTokenSampleCount
            ) == "≈1.00s",
            "estimated first token gets ≈ prefix"
        )

        let sessionFallback = stats.expectedProviders[2]
        try expect(sessionFallback.providerId == nil, "fixture session fallback row")
        try expect(
            RequestLogStatsPolicy.providerLabel(
                agentId: sessionFallback.agentId,
                providerId: sessionFallback.providerId
            ) == "ZCode · 会话日志",
            "session fallback label"
        )
        try expect(
            RequestLogStatsPolicy.costText(
                costUsd: sessionFallback.costUsd,
                pricedRequestCount: sessionFallback.pricedRequestCount
            ) == "未计价",
            "all unpriced group"
        )
        try expect(
            RequestLogStatsPolicy.cacheHitRateText(
                cacheReadTokens: sessionFallback.cacheReadTokens,
                cacheableInputTokens: sessionFallback.cacheableInputTokens
            ) == "0.0%",
            "hit rate with zero numerator"
        )
        try expect(
            RequestLogStatsPolicy.summarySpeedText(
                speedOutputTokens: sessionFallback.speedOutputTokens,
                speedLatencyMs: sessionFallback.speedLatencyMs
            ) == "—",
            "zero speed denominator shows —"
        )
        try expect(
            RequestLogStatsPolicy.firstTokenText(
                nativeMedianMs: sessionFallback.nativeFirstTokenMedianMs,
                nativeSampleCount: sessionFallback.nativeFirstTokenSampleCount,
                estimatedMedianMs: sessionFallback.estimatedFirstTokenMedianMs,
                estimatedSampleCount: sessionFallback.estimatedFirstTokenSampleCount
            ) == "—",
            "zero first-token samples shows —"
        )
        let nilModel = try expectUnwrap(
            stats.expectedModels.first(where: { $0.model == nil }),
            "null model group fixture"
        )
        try expect(
            RequestLogStatsPolicy.modelLabel(nilModel.model) == "未标注模型",
            "empty model label"
        )

        let providerRows = fixture.sortCases.providerRows.map { row in
            RequestLogProviderStatRow(
                agentId: row.agentId,
                providerId: row.providerId,
                requestCount: row.requestCount,
                tokens: 0,
                costUsd: 0,
                pricedRequestCount: 0,
                unpricedRequestCount: 0,
                cacheReadTokens: 0,
                cacheableInputTokens: 0,
                speedOutputTokens: 0,
                speedLatencyMs: 0,
                nativeFirstTokenMedianMs: nil,
                nativeFirstTokenSampleCount: 0,
                estimatedFirstTokenMedianMs: nil,
                estimatedFirstTokenSampleCount: 0
            )
        }
        let sortedProviders = RequestLogStatsPolicy.sortedProviders(
            providerRows,
            by: RequestLogStatsSort()
        )
        try expect(
            sortedProviders.map(\.agentId) == fixture.sortCases.expectedProviderOrder.map(\.agentId)
                && sortedProviders.map(\.providerId)
                    == fixture.sortCases.expectedProviderOrder.map(\.providerId),
            "provider sort fixture order"
        )
        let modelRows = fixture.sortCases.modelRows.map { row in
            RequestLogModelStatRow(
                model: row.model,
                requestCount: row.requestCount,
                tokens: 0,
                costUsd: 0,
                pricedRequestCount: 0,
                unpricedRequestCount: 0,
                cacheReadTokens: 0,
                cacheableInputTokens: 0,
                speedOutputTokens: 0,
                speedLatencyMs: 0,
                nativeFirstTokenMedianMs: nil,
                nativeFirstTokenSampleCount: 0,
                estimatedFirstTokenMedianMs: nil,
                estimatedFirstTokenSampleCount: 0
            )
        }
        let sortedModels = RequestLogStatsPolicy.sortedModels(
            modelRows,
            by: RequestLogStatsSort()
        )
        try expect(
            sortedModels.map(\.model) == fixture.sortCases.expectedModelOrder,
            "model sort fixture order"
        )
    }

    /// design/17 §4.2.6: 6 级内容状态优先级、empty 非空 stats 与旧采集器缺 stats。
    private static func statsContentStatePriorityAndLegacyCollector() throws {
        try expect(
            RequestLogPageModel.empty.stats == RequestLogStatsModel.empty,
            "local empty page carries non-nil stats: .empty"
        )

        let legacyJSON = Data(
            """
            {
              "total": 0,
              "page": 0,
              "pageSize": 50,
              "summary": {"tokens": 0, "costUsd": 0, "avgTokens": 0},
              "models": [],
              "entries": []
            }
            """.utf8
        )
        let legacy = try JSONDecoder().decode(RequestLogPageModel.self, from: legacyJSON)
        try expect(legacy.stats == nil, "legacy payload keeps stats nil")
        try expect(
            legacy.effectiveSummary.pricedRequestCount == nil,
            "legacy payload summary counts stay nil"
        )

        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: true,
                errorMessage: "boom",
                hasStats: false,
                hasRows: false
            ) == .loading,
            "loading wins first"
        )
        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: false,
                errorMessage: "boom",
                hasStats: false,
                hasRows: false
            ) == .error("boom"),
            "error with no data"
        )
        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: false,
                errorMessage: nil,
                hasStats: false,
                hasRows: false
            ) == .missingStats,
            "legacy collector missing stats"
        )
        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: false,
                errorMessage: nil,
                hasStats: true,
                hasRows: false
            ) == .empty,
            "empty filtered result"
        )
        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: false,
                errorMessage: nil,
                hasStats: true,
                hasRows: true
            ) == .content,
            "normal table"
        )
        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: true,
                errorMessage: nil,
                hasStats: true,
                hasRows: true
            ) == .content,
            "background refresh keeps existing table"
        )
        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: false,
                errorMessage: "boom",
                hasStats: true,
                hasRows: true
            ) == .content,
            "failed manual refresh keeps existing table"
        )
        try expect(
            RequestLogStatsPolicy.contentState(
                isLoading: false,
                errorMessage: nil,
                hasStats: RequestLogPageModel.empty.stats != nil,
                hasRows: false
            ) == .empty,
            "empty local state is empty result, not missing stats"
        )

        // New collector payload decodes optional providerId, summary counts and stats.
        let payload = Data(
            """
            {
              "total": 1,
              "page": 0,
              "pageSize": 50,
              "summary": {
                "tokens": 10, "costUsd": 0.1, "avgTokens": 10,
                "pricedRequestCount": 1, "unpricedRequestCount": 0
              },
              "stats": {
                "providers": [{
                  "agentId": "claude-code", "providerId": "anthropic",
                  "requestCount": 1, "tokens": 10, "costUsd": 0.1,
                  "pricedRequestCount": 1, "unpricedRequestCount": 0,
                  "cacheReadTokens": 2, "cacheableInputTokens": 10,
                  "speedOutputTokens": 300, "speedLatencyMs": 2000,
                  "nativeFirstTokenMedianMs": 300, "nativeFirstTokenSampleCount": 1,
                  "estimatedFirstTokenMedianMs": null, "estimatedFirstTokenSampleCount": 0
                }],
                "models": [{
                  "model": "claude-opus-5-6",
                  "requestCount": 1, "tokens": 10, "costUsd": 0.1,
                  "pricedRequestCount": 1, "unpricedRequestCount": 0,
                  "cacheReadTokens": 2, "cacheableInputTokens": 10,
                  "speedOutputTokens": 300, "speedLatencyMs": 2000,
                  "nativeFirstTokenMedianMs": 300, "nativeFirstTokenSampleCount": 1,
                  "estimatedFirstTokenMedianMs": null, "estimatedFirstTokenSampleCount": 0
                }]
              },
              "models": ["claude-opus-5-6"],
              "entries": []
            }
            """.utf8
        )
        let decoded = try JSONDecoder().decode(RequestLogPageModel.self, from: payload)
        try expect(decoded.stats?.providers.count == 1, "stats providers decode")
        try expect(decoded.stats?.providers[0].providerId == "anthropic", "providerId decode")
        try expect(decoded.effectiveSummary.pricedRequestCount == 1, "summary count decode")
        try expect(decoded.stats?.models[0].model == "claude-opus-5-6", "stats models decode")
    }

    /// design/17 §4.2.6: 排序默认请求数降序、首次点击更优方向、空值恒置底与稳定 tie-break。
    private static func statsSortingPolicy() throws {
        func provider(
            _ id: String,
            requests: UInt64,
            tokens: UInt64 = 0,
            cost: Double = 0,
            priced: UInt64 = 0,
            cacheRead: UInt64 = 0,
            cacheable: UInt64 = 0,
            speedOut: UInt64 = 0,
            speedMs: UInt64 = 0,
            native: Int64? = nil,
            nativeCount: UInt64 = 0,
            estimated: Int64? = nil,
            estimatedCount: UInt64 = 0
        ) -> RequestLogProviderStatRow {
            RequestLogProviderStatRow(
                agentId: id,
                providerId: "anthropic",
                requestCount: requests,
                tokens: tokens,
                costUsd: cost,
                pricedRequestCount: priced,
                unpricedRequestCount: 0,
                cacheReadTokens: cacheRead,
                cacheableInputTokens: cacheable,
                speedOutputTokens: speedOut,
                speedLatencyMs: speedMs,
                nativeFirstTokenMedianMs: native,
                nativeFirstTokenSampleCount: nativeCount,
                estimatedFirstTokenMedianMs: estimated,
                estimatedFirstTokenSampleCount: estimatedCount
            )
        }

        var sort = RequestLogStatsSort()
        try expect(sort.column == .requests && !sort.ascending, "default requests desc")
        sort.toggle(.name)
        try expect(sort.column == .name && sort.ascending, "first name click sorts A→Z")
        sort.toggle(.name)
        try expect(sort.column == .name && !sort.ascending, "second name click reverses")
        sort.toggle(.cost)
        try expect(sort.column == .cost && !sort.ascending, "first cost click sorts high→low")
        sort.toggle(.firstToken)
        try expect(sort.column == .firstToken && sort.ascending, "first first-token click sorts low→high")

        let rows = [
            provider(
                "alpha",
                requests: 2,
                tokens: 100,
                cost: 0.5,
                priced: 1,
                cacheRead: 10,
                cacheable: 20,
                speedOut: 1000,
                speedMs: 1000,
                native: 200,
                nativeCount: 1,
                estimated: 300,
                estimatedCount: 1
            ),
            provider(
                "beta",
                requests: 2,
                tokens: 100,
                cost: 0,
                priced: 0,
                cacheRead: 0,
                cacheable: 0,
                speedOut: 0,
                speedMs: 0
            ),
            provider(
                "gamma",
                requests: 5,
                tokens: 50,
                cost: 2.0,
                priced: 2,
                cacheRead: 10,
                cacheable: 10,
                speedOut: 2000,
                speedMs: 1000,
                native: nil,
                nativeCount: 0,
                estimated: 100,
                estimatedCount: 2
            ),
        ]
        // Default requests desc, tie by request count then name asc.
        let byRequests = RequestLogStatsPolicy.sortedProviders(rows, by: RequestLogStatsSort())
        try expect(byRequests.map(\.agentId) == ["gamma", "alpha", "beta"], "requests desc + name tie")
        // Empty cost/hit-rate/speed/first-token rows stay last in both directions.
        for column in [RequestLogStatsColumn.cost, .cacheHitRate, .speed, .firstToken] {
            for ascending in [true, false] {
                let ordered = RequestLogStatsPolicy.sortedProviders(
                    rows,
                    by: RequestLogStatsSort(column: column, ascending: ascending)
                )
                try expect(
                    ordered.last?.agentId == "beta",
                    "empty row last for \(column) ascending=\(ascending)"
                )
            }
        }
        // Cost desc first click: gamma 2.0 before alpha 0.5.
        let byCost = RequestLogStatsPolicy.sortedProviders(rows, by: RequestLogStatsSort(column: .cost))
        try expect(byCost.prefix(2).map(\.agentId) == ["gamma", "alpha"], "cost desc")
        // First token asc: gamma estimated 100 before alpha native 200.
        let byFirst = RequestLogStatsPolicy.sortedProviders(
            rows,
            by: RequestLogStatsSort(column: .firstToken, ascending: true)
        )
        try expect(byFirst.prefix(2).map(\.agentId) == ["gamma", "alpha"], "first token asc")
        // Models: nil model always last regardless of direction.
        func model(_ id: String?, requests: UInt64) -> RequestLogModelStatRow {
            RequestLogModelStatRow(
                model: id,
                requestCount: requests,
                tokens: 0,
                costUsd: 0,
                pricedRequestCount: 0,
                unpricedRequestCount: 0,
                cacheReadTokens: 0,
                cacheableInputTokens: 0,
                speedOutputTokens: 0,
                speedLatencyMs: 0,
                nativeFirstTokenMedianMs: nil,
                nativeFirstTokenSampleCount: 0,
                estimatedFirstTokenMedianMs: nil,
                estimatedFirstTokenSampleCount: 0
            )
        }
        let models = [model(nil, requests: 9), model("a-model", requests: 1), model("B-Model", requests: 1)]
        for ascending in [true, false] {
            let ordered = RequestLogStatsPolicy.sortedModels(
                models,
                by: RequestLogStatsSort(column: .name, ascending: ascending)
            )
            try expect(ordered.last?.model == nil, "nil model last regardless of direction")
        }
        let nameAsc = RequestLogStatsPolicy.sortedModels(
            models,
            by: RequestLogStatsSort(column: .name, ascending: true)
        )
        try expect(nameAsc.prefix(2).map(\.model) == ["a-model", "B-Model"], "model name asc")
    }

    /// design/17 §4.2.6: 摘要条与汇总表在全未定价场景统一显示「未计价」。
    private static func summaryBarUnpricedPolicy(repository: URL) throws {
        let allUnpriced = RequestLogSummaryModel(
            tokens: 10,
            costUsd: 0,
            avgTokens: 5,
            pricedRequestCount: 0,
            unpricedRequestCount: 2
        )
        try expect(
            RequestLogStatsPolicy.summaryIsUnpriced(total: 2, summary: allUnpriced),
            "all-unpriced non-empty summary"
        )
        try expect(
            RequestLogStatsPolicy.summaryCostText(total: 2, summary: allUnpriced) == "未计价",
            "all-unpriced summary text"
        )
        try expect(
            RequestLogStatsPolicy.summaryCostTooltip(total: 2, summary: allUnpriced)?
                .contains("2") == true,
            "all-unpriced summary tooltip"
        )

        let empty = RequestLogSummaryModel(
            tokens: 0,
            costUsd: 0,
            avgTokens: 0,
            pricedRequestCount: 0,
            unpricedRequestCount: 0
        )
        try expect(
            !RequestLogStatsPolicy.summaryIsUnpriced(total: 0, summary: empty),
            "empty total keeps legacy cost format"
        )
        try expect(
            RequestLogStatsPolicy.summaryCostText(total: 0, summary: empty) == "$0.00",
            "empty summary keeps $0.00"
        )

        let legacy = RequestLogSummaryModel(tokens: 1, costUsd: 1.5, avgTokens: 1)
        try expect(
            RequestLogStatsPolicy.summaryCostText(total: 1, summary: legacy) == "$1.50",
            "legacy collector summary uses $%.2f"
        )
        try expect(
            RequestLogStatsPolicy.summaryCostTooltip(total: 1, summary: legacy) == nil,
            "legacy collector has no unpriced tooltip"
        )

        let mixed = RequestLogSummaryModel(
            tokens: 10,
            costUsd: 0.875,
            avgTokens: 5,
            pricedRequestCount: 2,
            unpricedRequestCount: 1
        )
        try expect(
            RequestLogStatsPolicy.summaryCostText(total: 3, summary: mixed) == "$0.88",
            "mixed summary formats cost"
        )
        try expect(
            RequestLogStatsPolicy.summaryCostTooltip(total: 3, summary: mixed)
                == "另有 1 条未计价请求未计入",
            "mixed summary tooltip notes unpriced count"
        )

        // Shared fixture summaryCases also verifies no-eligible speed text.
        struct SummaryCase: Decodable {
            let name: String
            let speedOutputTokens: UInt64
            let speedLatencyMs: UInt64
            let expectedText: String
        }
        struct Fixture: Decodable { let summaryCases: [SummaryCase] }
        let fixture = try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: repository.appendingPathComponent(
                "tests/fixtures/bridge/request-log-speed-policy.json"
            ))
        )
        for item in fixture.summaryCases {
            try expect(
                RequestLogStatsPolicy.summarySpeedText(
                    speedOutputTokens: item.speedOutputTokens,
                    speedLatencyMs: item.speedLatencyMs
                ) == item.expectedText,
                "summary speed fixture case \(item.name)"
            )
        }
    }

    /// RequestLogFormat 下沉 BruceAppCore 后直接可测；汇总格式化口径与摘要/明细分工明确。
    private static func formattingPolicy() throws {
        try expect(RequestLogFormat.tokens(1_500_000) == "1.5M", "tokens formatting in core")
        try expect(RequestLogFormat.count(1_234) == "1,234", "count formatting in core")
        try expect(RequestLogFormat.duration(1_500) == "1.50s", "duration formatting in core")
        try expect(
            RequestLogStatsPolicy.costTooltip(
                costUsd: 0.875,
                pricedRequestCount: 2,
                unpricedRequestCount: 3
            ).contains("3"),
            "cost tooltip mentions unpriced rows"
        )
        try expect(
            RequestLogStatsPolicy.cacheHitRateTooltip(
                cacheReadTokens: 100,
                cacheableInputTokens: 450
            ).contains("100") == true,
            "hit rate tooltip shows numerator/denominator"
        )
        try expect(
            RequestLogStatsPolicy.summarySpeedTooltip(
                speedOutputTokens: 1300,
                speedLatencyMs: 4200
            ).contains("1,300"),
            "speed tooltip explains weighted sum"
        )
    }

    /// timingSource 解码与新来源文案；旧 payload 缺字段时显示「未记录」而非猜测。
    private static func timingSourceDecodesForEntryAndLegacyRows() throws {
        func decode(_ source: String?) throws -> RequestLogEntryModel {
            let sourceField = source.map { ",\"timingSource\":\"\($0)\"" } ?? ""
            return try JSONDecoder().decode(
                RequestLogEntryModel.self,
                from: Data(
                    """
                    {
                      "requestId": "r1",
                      "agentId": "claude-code",
                      "model": "claude-opus-5-5",
                      "rawModel": "claude-opus-5-5",
                      "occurredAt": 1795057200000,
                      "input": 10,
                      "output": 600,
                      "cacheRead": 0,
                      "cacheCreation": 0,
                      "statusCode": 200,
                      "fidelity": "exact",
                      "latencyMs": 2000,
                      "firstTokenMs": 300\(sourceField)
                    }
                    """.utf8
                )
            )
        }
        let estimated = try decode("estimated")
        try expect(estimated.timingSourceText == "按会话日志时间戳估算", "estimated label")
        try expect(estimated.speedTokensPerSecond == 300, "estimated speed")
        let native = try decode("native")
        try expect(native.timingSourceText == "原生计时", "native label")
        let legacy = try decode(nil)
        try expect(legacy.timingSourceText == "未记录", "legacy row source must not guess native")
    }

    /// 2026-12-22: 可见聚焦 60s / 失焦 120s / 隐藏暂停、真防抖重查、失焦暂停策略。
    @MainActor
    private static func refreshPolicyAndCoordinatorBehavior() async throws {
        let policy = RequestLogRefreshPolicy()
        try expect(policy.observeInterval(visible: false, focused: true) == nil, "hidden pauses")
        try expect(policy.observeInterval(visible: true, focused: true) == 60, "focused 60s")
        try expect(policy.observeInterval(visible: true, focused: false) == 120, "unfocused 120s")
        let base = Date(timeIntervalSince1970: 1_000)
        try expect(
            !policy.shouldObserveOnFocus(visible: true, lastCycleCompletedAt: base, now: base.addingTimeInterval(5)),
            "refocus within 10s does not force another observe"
        )
        try expect(
            policy.shouldObserveOnFocus(visible: true, lastCycleCompletedAt: base, now: base.addingTimeInterval(10)),
            "refocus after 10s catches up"
        )

        let timer = FakeRefreshTimerScheduler()
        let state = CoordinatorTestState()
        state.outcomes = [.completed, .completed, .completed]
        let coordinator = RequestLogRefreshCoordinator(
            policy: policy,
            clock: { state.now },
            timerScheduler: timer,
            observe: {
                state.observeCount += 1
                return state.outcomes.isEmpty ? .completed : state.outcomes.removeFirst()
            },
            onReload: { manual in
                state.reloads.append(manual)
            }
        )
        coordinator.pageAppeared()
        coordinator.setFocused(true)
        try await settle { state.observeCount == 1 }
        try await settle { !timer.pending(after: 0.25).isEmpty && !timer.pending(after: 60).isEmpty }
        let reloadA = try expectUnwrap(timer.pending(after: 0.25).first, "debounced reload")
        reloadA.fire()
        try await settle { state.reloads == [false] }

        // Repeated scheduler cycle notifications must cancel the previous reload task
        // and leave a single pending debounce (true debounce, not parallel queries).
        coordinator.schedulerCycleAdvanced()
        let reloadB = try expectUnwrap(timer.pending(after: 0.25).first, "second debounce")
        coordinator.schedulerCycleAdvanced()
        let reloadC = try expectUnwrap(timer.pending(after: 0.25).first, "third debounce")
        try expect(reloadC !== reloadB, "debounce replaced previously queued job")
        try expect(reloadB.cancelled, "previous debounce was cancelled")
        reloadC.fire()
        try await settle { state.reloads == [false, false] }

        let nextObserve = try expectUnwrap(timer.pending(after: 60).first, "focused cadence timer")
        nextObserve.fire()
        try await settle { state.observeCount == 2 }

        coordinator.setFocused(false)
        try await settle { !timer.pending(after: 120).isEmpty }
        coordinator.pageDisappeared()
        try await settle { timer.pending().isEmpty }
    }

    @MainActor
    private static func refreshCoordinatorManualSkippedOrFailedStillReloads() async throws {
        for outcome in [LocalObservationOutcome.skipped, .failed] {
            let timer = FakeRefreshTimerScheduler()
            let state = CoordinatorTestState()
            state.outcomes = [.completed, outcome]
            let coordinator = RequestLogRefreshCoordinator(
                policy: RequestLogRefreshPolicy(),
                clock: { state.now },
                timerScheduler: timer,
                observe: {
                    state.observeCount += 1
                    return state.outcomes.isEmpty ? .completed : state.outcomes.removeFirst()
                },
                onReload: { manual in
                    state.reloads.append(manual)
                }
            )
            coordinator.pageAppeared()
            try await settle { state.observeCount == 1 }
            await coordinator.manualRefresh()
            try expect(state.observeCount == 2, "manual refresh triggers observation (\(outcome))")
            try expect(
                state.reloads.contains(true),
                "manual refresh reloads current DB even when observation is \(outcome)"
            )
            coordinator.pageDisappeared()
        }
    }

    /// design/14 §4.2.12: 范围可用集合变化时，仍有效的单选保持选中并保留页码/详情；
    /// 选中 Agent 从集合消失时回落「全部」。
    @MainActor
    private static func availableAgentsUpdatePreservesValidSelectionAndFallsBack() async throws {
        let (model, launcher) = makeViewModel()
        model.updateAvailableAgents(["claude-code"])
        Task { await model.loadIfNeeded() }
        try await settle { launcher.pending.count == 1 }
        launcher.finish(0, ids: ["p0"], total: 120)
        try await settle { model.pageCount == 3 && !model.isLoading }

        model.selectAgent("claude-code")
        try await settle { launcher.pending.count == 2 }
        launcher.finish(1, ids: ["p0"], total: 120)
        try await settle { model.selectedAgentID == "claude-code" && model.page == 0 && !model.isLoading }

        Task { await model.nextPage() }
        try await settle { launcher.pending.count == 3 }
        launcher.finish(2, ids: ["p1"], total: 120)
        try await settle { model.page == 1 && !model.isLoading }

        let entry = try JSONDecoder().decode(
            RequestLogEntryModel.self,
            from: Data(
                """
                {
                  "requestId": "selected-1",
                  "agentId": "antigravity",
                  "model": "gemini-3",
                  "rawModel": "gemini-3",
                  "occurredAt": 1795057200000,
                  "input": 10,
                  "output": 900,
                  "cacheRead": 0,
                  "cacheCreation": 0,
                  "statusCode": 200,
                  "fidelity": "exact",
                  "latencyMs": 2000
                }
                """.utf8
            )
        )
        model.selectedEntry = entry

        let changed = model.updateAvailableAgents(["claude-code", "codex"])
        try expect(!changed, "still-available selection must not change")
        try expect(model.selectedAgentID == "claude-code", "valid single selection is retained")
        try expect(model.selectedAgentIDs == ["claude-code"], "query scope follows selection")
        try expect(model.page == 1, "availability update must not reset current page")
        try expect(model.selectedEntry == entry, "open detail selection must remain unchanged")

        let fellBack = model.updateAvailableAgents(["codex"])
        try expect(fellBack, "unavailable selected agent falls back to all")
        try expect(model.selectedAgentID == nil, "fallback selects all")
        try expect(model.selectedAgentIDs == RequestLogAgentFilter.supportedAgentIDs, "all queries supported set")
        try expect(model.availableAgents.map(\.id) == ["codex"], "available icons follow used set")
        try expect(model.page == 1, "state update itself preserves page; caller reload resets page")
    }

    /// C249: mac 支持集与 collector REQUEST_LOG_AGENT_IDS 由同一 fixture 锁定。
    private static func supportedAgentsMatchCollectorScope(repository: URL) throws {
        struct Fixture: Decodable { let agents: [String] }
        let fixture = try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: repository.appendingPathComponent(
                "tests/fixtures/bridge/request-log-agents.json"
            ))
        )
        try expect(
            Set(fixture.agents) == RequestLogAgentFilter.supportedAgentIDs,
            "mac 请求日志支持集应与 collector 范围一致, got \(RequestLogAgentFilter.supportedAgentIDs.sorted())"
        )
    }

    @MainActor
    private static func makeViewModel() -> (RequestLogViewModel, DeferredLauncher) {
        let launcher = DeferredLauncher()
        let client = RequestLogClient(executableURL: URL(fileURLWithPath: "/bin/sh"), launcher: launcher)
        let model = RequestLogViewModel(client: client)
        return (model, launcher)
    }

    /// C249: 后台查询进行中切换筛选, 新查询必须发出; 旧查询晚到的结果不得覆盖新筛选。
    @MainActor
    private static func userQuerySupersedesInFlightBackgroundQuery() async throws {
        let (model, launcher) = makeViewModel()
        Task { await model.refreshInPlace() }
        try await settle { launcher.pending.count == 1 }

        model.setModel("claude-sonnet-5-5")
        try await settle { launcher.pending.count == 2 }
        try expect(
            launcher.pending[1].context["model"] as? String == "claude-sonnet-5-5",
            "filter change must launch its own query while another is in flight"
        )

        launcher.finish(1, ids: ["fresh"])
        try await settle { model.data.entries.map(\.id) == ["fresh"] }
        launcher.finish(0, ids: ["stale"])
        for _ in 0..<20 { await Task.yield() }
        try expect(model.data.entries.map(\.id) == ["fresh"], "stale result must be discarded")
        try expect(!model.isLoading, "loading clears once the latest query lands")
    }

    /// C249: 用户查询进行中时, 30s / artifact 后台刷新直接跳过, 不再多起一个进程。
    @MainActor
    private static func backgroundRefreshSkipsWhileQueryInFlight() async throws {
        let (model, launcher) = makeViewModel()
        Task { await model.loadIfNeeded() }
        try await settle { launcher.pending.count == 1 }
        await model.refreshInPlace()
        try expect(launcher.pending.count == 1, "background refresh must skip while busy")
        launcher.finish(0, ids: ["a"])
        try await settle { !model.isLoading }
    }

    /// C249: 总量收缩使当前页越界时回到最后一页再查一次, 不停在空页。
    @MainActor
    private static func shrunkTotalFallsBackToLastPage() async throws {
        let (model, launcher) = makeViewModel()
        Task { await model.loadIfNeeded() }
        try await settle { launcher.pending.count == 1 }
        launcher.finish(0, ids: ["p0"], total: 120)
        try await settle { model.pageCount == 3 }

        Task { await model.nextPage() }
        try await settle { launcher.pending.count == 2 }
        launcher.finish(1, ids: ["p1"], total: 120)
        try await settle { model.page == 1 && !model.isLoading }
        Task { await model.nextPage() }
        try await settle { launcher.pending.count == 3 }
        try expect(launcher.pending[2].context["page"] as? Int == 2, "third page requested")

        launcher.finish(2, ids: [], total: 60)
        try await settle { launcher.pending.count == 4 }
        try expect(launcher.pending[3].context["page"] as? Int == 1, "falls back to the last page")
        launcher.finish(3, ids: ["last"], total: 60)
        try await settle { model.data.entries.map(\.id) == ["last"] }
        try expect(model.page == 1, "page clamped to the last page")
    }

    /// 客户端必须发送 module=request-log，并解析 summary/models/entries。
    @MainActor
    private static func clientDecodesPage() async throws {
        let launcher = FakeLauncher()
        launcher.stdout = Data(
            """
            {
              "schemaVersion": 1,
              "runId": "ignored",
              "generatedAt": "2026-11-19T00:00:00Z",
              "status": "success",
              "artifact": {
                "schemaVersion": 1,
                "module": "request-log",
                "generatedAt": "2026-11-19T00:00:00Z",
                "total": 1,
                "page": 0,
                "pageSize": 50,
                "summary": {"tokens": 617, "costUsd": 0.01, "avgTokens": 617},
                "models": ["claude-opus-5-5"],
                "entries": [{
                  "requestId": "abc",
                  "agentId": "claude-code",
                  "model": "claude-opus-5-5",
                  "rawModel": "claude-opus-5-5",
                  "occurredAt": 1795057200000,
                  "input": 10,
                  "output": 600,
                  "cacheRead": 3,
                  "cacheCreation": 4,
                  "costUsd": 0.01,
                  "pricingModel": "claude-opus-5-5",
                  "statusCode": 200,
                  "project": "Bruce",
                  "fidelity": "exact",
                  "latencyMs": 2500,
                  "firstTokenMs": 500
                }]
              },
              "credentialUpdates": [],
              "credentialChallenges": [],
              "diagnostics": []
            }
            """.utf8
        )
        let client = RequestLogClient(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            launcher: launcher
        )
        let page = try await client.query(
            RequestLogQuery(
                start: 0,
                end: 2_000_000_000_000,
                agentIDs: ["claude-code"],
                page: 0,
                pageSize: 50
            )
        )
        try expect(page.total == 1, "total")
        try expect(page.entries.count == 1, "entries")
        try expect(page.entries[0].input == 10, "input")
        try expect(page.entries[0].costUsd == 0.01, "cost")
        try expect(page.entries[0].speedTokensPerSecond == 240, "speed estimated from total latency")
        try expect(page.entries[0].speedText == "≈240/s", "speed text")
        try expect(page.effectiveSummary.tokens == 617, "summary tokens")
        try expect(page.models == ["claude-opus-5-5"], "models")
        try expect(page.entries[0].pricingModelText == "claude-opus-5-5", "matched price key")

        let input = try expectUnwrap(launcher.lastInput, "request input")
        let json = try JSONSerialization.jsonObject(with: input) as? [String: Any]
        try expect(json?["module"] as? String == "request-log", "module")
        let context = json?["context"] as? [String: Any]
        try expect(context?["pageSize"] as? Int == 50, "pageSize")
        try expect(context?["agentIds"] as? [String] == ["claude-code"], "agentIds")
    }

    @MainActor
    private static func clientMapsCollectorError() async throws {
        let launcher = FakeLauncher()
        launcher.stdout = Data(
            """
            {
              "schemaVersion": 1,
              "runId": "ignored",
              "generatedAt": "2026-11-19T00:00:00Z",
              "status": "error",
              "artifact": null,
              "credentialUpdates": [],
              "credentialChallenges": [],
              "diagnostics": [{
                "code": "REQUEST_LOG_UNAVAILABLE",
                "category": "local",
                "stage": "request-log",
                "message": "请求日志库不可用",
                "retryable": true
              }]
            }
            """.utf8
        )
        let client = RequestLogClient(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            launcher: launcher
        )
        do {
            _ = try await client.query(RequestLogQuery(start: 0, end: 1_000))
            throw RequestLogHarnessFailure.expectation("error envelope should throw")
        } catch let error as RequestLogClientError {
            try expect(error == .collector("请求日志库不可用"), "collector message")
        }
    }

    @MainActor
    private static func missingExecutableFailsClosed() async throws {
        let client = RequestLogClient(executableURL: nil)
        do {
            _ = try await client.query(RequestLogQuery(start: 0, end: 1_000))
            throw RequestLogHarnessFailure.expectation("missing executable should throw")
        } catch let error as RequestLogClientError {
            try expect(error == .missingExecutable, "missing executable")
        }
    }

    /// 旧版/测试 fixture 可能没有 notice 字段；页面仍需可解码。
    private static func modelDecodingIsTolerantToOptionalNotice() throws {
        let json = Data(
            """
            {
              "total": 0,
              "page": 0,
              "pageSize": 50,
              "summary": null,
              "models": null,
              "entries": []
            }
            """.utf8
        )
        let page = try JSONDecoder().decode(RequestLogPageModel.self, from: json)
        try expect(page.total == 0, "total")
        try expect(page.notice == nil, "notice")
        try expect(page.effectiveSummary.tokens == 0, "summary")
    }

    /// design/14 §4.2.12: Agent 单选（默认全部、重复点击保持选中、范围集合失效回落全部）。
    private static func agentFilterSingleSelectAndReconcile() throws {
        var filter = RequestLogAgentFilter()
        try expect(filter.isAll && filter.selectedAgentID == nil, "default is all")
        try expect(filter.queryAgentIDs == RequestLogAgentFilter.supportedAgentIDs, "all queries supported set")
        try expect(!filter.selectAll(), "all is already selected")
        try expect(filter.select("claude-code"), "first select changes choice")
        try expect(filter.selectedAgentID == "claude-code", "single selected agent")
        try expect(filter.queryAgentIDs == ["claude-code"], "query narrows to agent")
        try expect(!filter.select("claude-code"), "repeat click keeps selected, never cancels")
        try expect(filter.selectedAgentID == "claude-code", "selection remains after repeat click")
        try expect(!filter.select("opencode"), "unsupported agent ignored")
        try expect(filter.selectedAgentID == "claude-code", "unsupported agent does not change choice")
        try expect(!filter.reconcile(availableIDs: ["claude-code", "codex"]), "available selection kept")
        try expect(filter.reconcile(availableIDs: ["codex"]), "missing selection falls back to all")
        try expect(filter.isAll && filter.selectedAgentID == nil, "fallback resets to all")
        try expect(filter.select("codex"), "select after fallback")
        try expect(filter.selectAll(), "select all clears single selection")
        try expect(filter.isAll, "select all returns to all")
        try expect(!filter.selectAll(), "repeat select all is no-op")

        try expect(RequestLogRange.today.analyticsTimeRange == .today, "today mapping")
        try expect(RequestLogRange.sevenDays.analyticsTimeRange == .sevenDays, "7d mapping")
        try expect(RequestLogRange.thirtyDays.analyticsTimeRange == .thirtyDays, "30d mapping")
    }

    /// design/14 §4.2.12: 单选切换走 reloadForFilterChange（重置页码）；「全部」传受支持全集；
    /// 重复点击当前图标与全部不触发新查询。
    @MainActor
    private static func singleSelectAgentLaunchesOwnQueryAndKeepsSelectionOnRepeat() async throws {
        let (model, launcher) = makeViewModel()
        model.updateAvailableAgents(["claude-code", "codex", "zcode"])
        Task { await model.loadIfNeeded() }
        try await settle { launcher.pending.count == 1 }
        try expect(
            Set(launcher.pending[0].context["agentIds"] as? [String] ?? [])
                == RequestLogAgentFilter.supportedAgentIDs,
            "default all queries supported agent set"
        )
        launcher.finish(0, ids: ["p0"], total: 120)
        try await settle { !model.isLoading && model.pageCount == 3 }

        Task { await model.nextPage() }
        try await settle { launcher.pending.count == 2 }
        launcher.finish(1, ids: ["p1"], total: 120)
        try await settle { model.page == 1 && !model.isLoading }

        model.selectAgent("codex")
        try await settle { launcher.pending.count == 3 }
        try expect(
            launcher.pending[2].context["agentIds"] as? [String] == ["codex"],
            "single agent query narrows agentIds"
        )
        try expect(launcher.pending[2].context["page"] as? Int == 0, "selection resets page to 0")
        launcher.finish(2, ids: ["p0"], total: 60)
        try await settle { model.selectedAgentID == "codex" && model.page == 0 && !model.isLoading }

        model.selectAgent("codex")
        for _ in 0..<20 { await Task.yield() }
        try expect(launcher.pending.count == 3, "repeat click keeps selection without new query")

        model.selectAgent("claude-code")
        try await settle { launcher.pending.count == 4 }
        try expect(launcher.pending[3].context["agentIds"] as? [String] == ["claude-code"], "switch agent")
        launcher.finish(3, ids: ["p0"], total: 60)
        try await settle { model.selectedAgentID == "claude-code" && !model.isLoading }

        model.selectAllAgents()
        try await settle { launcher.pending.count == 5 }
        try expect(
            Set(launcher.pending[4].context["agentIds"] as? [String] ?? [])
                == RequestLogAgentFilter.supportedAgentIDs,
            "all sends all supported ids"
        )
        launcher.finish(4, ids: ["p0"], total: 120)
        try await settle { model.selectedAgentID == nil && !model.isLoading }

        model.selectAllAgents()
        for _ in 0..<20 { await Task.yield() }
        try expect(launcher.pending.count == 5, "repeat all no-op")
    }

    /// 归一化模型缺失时展示原始标签（Antigravity Orchestrator 行不再显示 unknown）。
    private static func displayModelFallsBackToRawLabel() throws {
        let orchestrator = try JSONDecoder().decode(
            RequestLogEntryModel.self,
            from: Data(
                """
                {
                  "requestId": "agy-1",
                  "agentId": "antigravity",
                  "model": null,
                  "rawModel": "Orchestrator (Neon)",
                  "occurredAt": 1795057200000,
                  "input": 10,
                  "output": 600,
                  "cacheRead": 0,
                  "cacheCreation": 0,
                  "statusCode": 200,
                  "fidelity": "exact"
                }
                """.utf8
            )
        )
        try expect(orchestrator.displayModel == "Orchestrator (Neon)", "raw label wins over unknown")
        try expect(orchestrator.pricingModelText == "未计价", "unpriced rows say so (C249)")
        try expect(
            RequestLogViewModel.supportedAgentNames == "Claude Code / Codex / Antigravity / ZCode",
            "scope line follows the supported set"
        )

        let bare = try JSONDecoder().decode(
            RequestLogEntryModel.self,
            from: Data(
                """
                {
                  "requestId": "agy-2",
                  "agentId": "antigravity",
                  "model": null,
                  "rawModel": null,
                  "occurredAt": 1795057200000,
                  "input": 10,
                  "output": 600,
                  "cacheRead": 0,
                  "cacheCreation": 0,
                  "statusCode": 200,
                  "fidelity": "exact"
                }
                """.utf8
            )
        )
        try expect(bare.displayModel == "未标注模型", "both missing uses unlabeled placeholder")
    }

    /// design/17 §4.2.6: 切页签不查询；明细 page > 0 切到汇总页签时 refreshInPlace
    /// 照常静默刷新、保留页码且不触发明细高亮；后台失败保留旧数据。
    @MainActor
    private static func tabAwareRefreshInPlace() async throws {
        let (model, launcher) = makeViewModel()
        try expect(model.activeTab == .entries, "default tab is entries")
        Task { await model.loadIfNeeded() }
        try await settle { launcher.pending.count == 1 }
        launcher.finish(0, ids: ["p0"], total: 120)
        try await settle { model.pageCount == 3 }

        Task { await model.nextPage() }
        try await settle { launcher.pending.count == 2 }
        launcher.finish(1, ids: ["p1"], total: 120)
        try await settle { model.page == 1 && !model.isLoading }

        // Tab switching is local state only: no query, page/filter preserved.
        model.activeTab = .providers
        for _ in 0..<20 { await Task.yield() }
        try expect(launcher.pending.count == 2, "switching tabs must not issue a query")
        try expect(model.page == 1, "switching tabs keeps current page")
        try expect(
            model.selectedAgentIDs == RequestLogAgentFilter.supportedAgentIDs,
            "switching tabs keeps default all filter"
        )

        // Entries tab still guards page > 0.
        model.activeTab = .entries
        await model.refreshInPlace()
        try expect(launcher.pending.count == 2, "entries tab page > 0 still skips refreshInPlace")

        // Providers tab refreshes at page 1, keeps page, no detail highlight.
        let highlightedBefore = model.highlightedEntryIDs
        model.activeTab = .providers
        Task { await model.refreshInPlace() }
        try await settle { launcher.pending.count == 3 }
        try expect(
            launcher.pending[2].context["page"] as? Int == 1,
            "stats tab refreshInPlace must not force page 0"
        )
        launcher.finish(2, ids: ["p1", "new-row"], total: 120)
        try await settle {
            model.data.entries.map(\.id) == ["p1", "new-row"] && !model.isLoading
        }
        try expect(model.page == 1, "stats refresh preserves detail page")
        try expect(
            model.highlightedEntryIDs == highlightedBefore
                && !model.highlightedEntryIDs.contains("new-row"),
            "stats refresh must not add detail row highlights"
        )
        try expect(model.activeTab == .providers, "stats refresh preserves active tab")

        // Models tab also refreshes; silent failure keeps previous data.
        model.activeTab = .models
        Task { await model.refreshInPlace() }
        try await settle { launcher.pending.count == 4 }
        launcher.fail(3, error: NSError(domain: "bruce.test", code: 1))
        try await settle { !model.isLoading }
        try expect(
            model.data.entries.map(\.id) == ["p1", "new-row"],
            "silent failure keeps previous page data"
        )
        try expect(model.errorMessage == nil, "silent failure does not replace data with error")
    }

    private static func expectUnwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else {
            throw RequestLogHarnessFailure.expectation(message)
        }
        return value
    }
}
