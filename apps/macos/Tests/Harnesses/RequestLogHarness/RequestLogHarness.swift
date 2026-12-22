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
        try agentFilterDefaultsAndSelectAllAreIdempotent()
        try supportedAgentsMatchCollectorScope(repository: repository)
        try displayModelFallsBackToRawLabel()
        try speedPolicyAndTimingSourceMatchSharedFixture(repository: repository)
        try timingSourceDecodesForEntryAndLegacyRows()
        try await userQuerySupersedesInFlightBackgroundQuery()
        try await backgroundRefreshSkipsWhileQueryInFlight()
        try await shrunkTotalFallsBackToLastPage()
        try await refreshPolicyAndCoordinatorBehavior()
        try await refreshCoordinatorManualSkippedOrFailedStillReloads()
        try await defaultAgentChangePreservesPageAndSelectedEntry()
        print("BruceRequestLogHarness: all checks passed")
    }

    /// 2026-12-22: 速度策略契约 fixture 与 mac 实现一致 (Windows TD-014 复用同一夹具)。
    private static func speedPolicyAndTimingSourceMatchSharedFixture(repository: URL) throws {
        struct Thresholds: Decodable {
            let minOutputTokens: UInt64
            let minLatencyMs: Int64
            let maxTokensPerSecond: Double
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
        struct Fixture: Decodable {
            let thresholds: Thresholds
            let cases: [Case]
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

    /// 自动默认 Agent 集合变化时不重置页码，且已打开的详情选中项保持不变。
    @MainActor
    private static func defaultAgentChangePreservesPageAndSelectedEntry() async throws {
        let (model, launcher) = makeViewModel()
        Task { await model.loadIfNeeded() }
        try await settle { launcher.pending.count == 1 }
        launcher.finish(0, ids: ["p0"], total: 120)
        try await settle { model.pageCount == 3 }
        Task { await model.nextPage() }
        try await settle { launcher.pending.count == 2 }
        launcher.finish(1, ids: ["p1"], total: 120)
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
        let changed = model.applyDefaultAgents(["antigravity"])
        try expect(changed, "new default agent set should update auto selection")
        try expect(model.selectedAgentIDs == ["antigravity"], "selection follows new defaults")
        try expect(model.page == 1, "auto defaults must not reset the current page")
        try expect(model.selectedEntry == entry, "open detail selection must remain unchanged")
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
        model.applyDefaultAgents(["claude-code"])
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

    /// 默认只勾选今日有用量的受支持 Agent；用户改选后不再被覆盖；全选幂等。
    private static func agentFilterDefaultsAndSelectAllAreIdempotent() throws {
        var filter = RequestLogAgentFilter()
        let active: Set<String> = ["claude-code", "codex", "opencode"]
        try expect(filter.applyDefault(activeIDs: active), "defaults should change empty selection")
        try expect(filter.selectedIDs == ["claude-code", "codex"], "only supported active agents")
        try expect(filter.applyDefault(activeIDs: ["antigravity"]), "defaults follow today's active set")
        try expect(filter.selectedIDs == ["antigravity"], "defaults switch to the new active set")

        try expect(filter.selectAll(), "first select all changes selection")
        try expect(filter.selectedIDs == ["claude-code", "codex", "antigravity", "zcode"], "select all")
        try expect(!filter.selectAll(), "second select all is a no-op")
        try expect(filter.selectedIDs.count == 4, "select all never clears")

        try expect(filter.set("claude-code", selected: false), "manual uncheck changes selection")
        try expect(!filter.applyDefault(activeIDs: ["claude-code"]), "manual choice wins over defaults")
        try expect(!filter.selectedIDs.contains("claude-code"), "manual uncheck retained")
        try expect(!filter.set("opencode", selected: true), "unsupported agent is ignored")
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

    private static func expectUnwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else {
            throw RequestLogHarnessFailure.expectation(message)
        }
        return value
    }
}
