import Foundation
import XCTest
@testable import BruceAppCore
@testable import BruceOnboardingCore

private enum ObserverTestFailure: Error, CustomStringConvertible {
    case expectation(String)
    var description: String {
        switch self {
        case .expectation(let message): return message
        }
    }
}

@MainActor
private final class LocalOnlyInputProvider: CollectorRunInputProviding {
    var codexTokenDecisions: [CodexTokenDecision] = []
    private(set) var lastQuotaPolicy: QuotaRunPolicy?

    func runInput(for module: CollectorModule) async throws -> CollectorRunInput {
        CollectorRunInput(context: [:], credentials: [:])
    }

    func runInput(
        for module: CollectorModule,
        quotaPolicy: QuotaRunPolicy
    ) async throws -> CollectorRunInput {
        lastQuotaPolicy = quotaPolicy
        var context: [String: JSONValue] = [:]
        if !quotaPolicy.includeExternalQuotas {
            context["localUsageOnly"] = .boolean(true)
        }
        return CollectorRunInput(context: context, credentials: [:])
    }

    func retryInput(
        for module: CollectorModule,
        accountIDs: [String]
    ) async throws -> CollectorRunInput? {
        nil
    }
}

@MainActor
final class RefreshSchedulerObserverHarnessTests: XCTestCase {
    private static var repositoryRoot: URL {
        if let root = ProcessInfo.processInfo.environment["BRUCE_REPO_ROOT"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        var candidate = URL(fileURLWithPath: #filePath)
        while candidate.path != "/" {
            if FileManager.default.fileExists(
                atPath: candidate.appendingPathComponent("core/collector/Cargo.toml").path
            ) {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    /// 2026-12-22: observe 完成不推进主排程/不触发告警与状态、周期号递增、
    /// 在途附着不双跑、手动意图排队优先且不与 observe 抢跑。
    func testObserveIsOrthogonalAndAttachesInFlight() async throws {
        let repository = Self.repositoryRoot
        let executor = MockCollectorExecutor()
        executor.blocksUntilReleased = true
        let clock = ManualClock()
        let timers = FakeTimerScheduler()
        let (scheduler, _, root) = try makeScheduler(
            repository: repository,
            executor: executor,
            clock: clock,
            timers: timers,
            refreshInterval: 1800
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let inputProvider = LocalOnlyInputProvider()
        scheduler.setRunInputProviderForTesting(inputProvider)
        scheduler.start()
        scheduler.enableModule(.agentUsage)
        let initialPendingTimers = timers.pendingCount
        let initialLastSuccess = scheduler.moduleState(for: .agentUsage)?.lastSuccessAt

        var statusChanges: [(CollectorModule, ModuleRunState, String?)] = []
        var alerts: [StatusBubbleAlertItem] = []
        var quotaAlerts: [QuotaAlert] = []
        var runCycleCompletions = 0
        var cycleIDs: [UInt64] = []
        scheduler.onStatusChange = { statusChanges.append(($0, $1, $2)) }
        scheduler.onStatusAlerts = { _, items in alerts.append(contentsOf: items) }
        scheduler.onQuotaAlerts = { _, items in quotaAlerts.append(contentsOf: items) }
        scheduler.onRunCycleCompleted = { runCycleCompletions += 1 }
        scheduler.onLocalRefreshCycle = { cycle, _ in cycleIDs.append(cycle) }

        let first = Task { await scheduler.observeLocalUsage(.agentUsage) }
        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 1)
        let firstContext = executor.receivedContexts.first
        try refreshExpect(
            firstContext?["localUsageOnly"] == .boolean(true),
            "observe must run local-only collection (policy=\(String(describing: inputProvider.lastQuotaPolicy)))"
        )
        try refreshExpect(
            scheduler.moduleState(for: .agentUsage)?.phase == .running,
            "observe occupies module capacity"
        )

        let second = Task { await scheduler.observeLocalUsage(.agentUsage) }
        for _ in 0..<20 { await Task.yield() }
        try refreshExpect(
            executor.runCount[.agentUsage] == 1,
            "attached observe must not start a second collector run"
        )

        executor.release(module: .agentUsage)
        let firstOutcome = await first.value
        let secondOutcome = await second.value
        try refreshExpect(firstOutcome == .completed, "first observe completed")
        try refreshExpect(secondOutcome == .completed, "attached observe completed")
        try refreshExpect(cycleIDs == [1], "observe cycle advances ID once: \(cycleIDs)")
        try refreshExpect(statusChanges.isEmpty, "observe must not flash status: \(statusChanges)")
        try refreshExpect(alerts.isEmpty && quotaAlerts.isEmpty, "observe must not alert")
        try refreshExpect(runCycleCompletions == 0, "observe must not fire full-cycle hook")
        try refreshExpect(
            scheduler.moduleState(for: .agentUsage)?.lastSuccessAt == initialLastSuccess,
            "observe must not advance the main schedule lastSuccessAt"
        )
        try refreshExpect(
            timers.pendingCount == initialPendingTimers,
            "observe must not cancel or reschedule the main timer"
        )

        // In-flight observe + manual intent: manual must queue (not double-run) and
        // starts after observe completes; both advance cycle IDs once each.
        let third = Task { await scheduler.observeLocalUsage(.agentUsage) }
        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 2)
        scheduler.refresh(.agentUsage)
        try refreshExpect(
            scheduler.moduleState(for: .agentUsage)?.pendingIntent?.reason == .manual,
            "manual refresh queues behind observe"
        )
        executor.release(module: .agentUsage)
        let thirdOutcome = await third.value
        try refreshExpect(thirdOutcome == .completed, "third observe completed")
        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 3)
        try refreshExpect(cycleIDs == [1, 2], "observe completion advances before pending manual starts")
        executor.release(module: .agentUsage)
        await waitForPhase(scheduler, module: .agentUsage, phase: .idle)
        try refreshExpect(cycleIDs == [1, 2, 3], "real manual cycle also advances ID")
        try refreshExpect(timers.pendingCount >= 1, "main schedule timer remains")
        try refreshExpect(initialPendingTimers == 1, "fixture: main timer scheduled")
    }

    /// 断网/锁屏/认证退避门禁跳过 observe：不启动 Collector、不推进状态，只递增周期号。
    func testObserveHonorsGatesWithoutSideEffects() async throws {
        let repository = Self.repositoryRoot
        for scenario in ["offline", "locked"] {
            let executor = MockCollectorExecutor()
            let clock = ManualClock()
            let timers = FakeTimerScheduler()
            let network = StubNetworkReachability(isAvailable: scenario != "offline")
            let screen = StubScreenLockState(isLocked: scenario == "locked")
            let (scheduler, _, root) = try makeScheduler(
                repository: repository,
                executor: executor,
                clock: clock,
                timers: timers,
                reachability: network,
                screenLock: screen
            )
            defer { try? FileManager.default.removeItem(at: root) }
            scheduler.start()
            scheduler.enableModule(.agentUsage)
            var statusChanges = 0
            scheduler.onStatusChange = { _, _, _ in statusChanges += 1 }
            var cycles: [UInt64] = []
            scheduler.onLocalRefreshCycle = { cycle, _ in cycles.append(cycle) }
            let pendingBefore = timers.pendingCount

            let outcome = await scheduler.observeLocalUsage(.agentUsage)
            try refreshExpect(outcome == .skipped, "\(scenario): gate must skip observe")
            try refreshExpect(
                executor.runCount[.agentUsage] == nil,
                "\(scenario): gated observe must not start collector"
            )
            try refreshExpect(cycles == [1], "\(scenario): skipped observe advances ID once")
            try refreshExpect(statusChanges == 0, "\(scenario): gated observe must not touch status")
            try refreshExpect(
                timers.pendingCount == pendingBefore,
                "\(scenario): gated observe must not alter main timer"
            )
            try refreshExpect(
                scheduler.moduleState(for: .agentUsage)?.phase == .idle,
                "\(scenario): phase remains idle"
            )
        }
    }

    /// 失败的 observe 同样递增周期号，且不闪状态、不触发告警、不推进主排程。
    func testFailedObserveAdvancesCycleIDWithoutSideEffects() async throws {
        let repository = Self.repositoryRoot
        let executor = MockCollectorExecutor()
        executor.blocksUntilReleased = true
        let clock = ManualClock()
        let timers = FakeTimerScheduler()
        let (scheduler, _, root) = try makeScheduler(
            repository: repository,
            executor: executor,
            clock: clock,
            timers: timers,
            refreshInterval: 1800
        )
        defer { try? FileManager.default.removeItem(at: root) }
        scheduler.setRunInputProviderForTesting(LocalOnlyInputProvider())
        scheduler.start()
        scheduler.enableModule(.agentUsage)
        let initialPendingTimers = timers.pendingCount
        let initialLastSuccess = scheduler.moduleState(for: .agentUsage)?.lastSuccessAt

        var statusChanges = 0
        var alerts: [StatusBubbleAlertItem] = []
        var cycles: [UInt64] = []
        scheduler.onStatusChange = { _, _, _ in statusChanges += 1 }
        scheduler.onStatusAlerts = { _, items in alerts.append(contentsOf: items) }
        scheduler.onLocalRefreshCycle = { cycle, _ in cycles.append(cycle) }

        let task = Task { await scheduler.observeLocalUsage(.agentUsage) }
        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 1)
        executor.release(
            module: .agentUsage,
            throwing: NSError(domain: "RefreshSchedulerObserverHarnessTests", code: 1)
        )
        let outcome = await task.value
        try refreshExpect(outcome == .failed, "failed observe outcome")
        try refreshExpect(cycles == [1], "failed observe advances cycle ID once")
        try refreshExpect(statusChanges == 0, "failed observe must not flash status")
        try refreshExpect(alerts.isEmpty, "failed observe must not alert")
        try refreshExpect(
            scheduler.moduleState(for: .agentUsage)?.lastSuccessAt == initialLastSuccess,
            "failed observe must not advance main schedule lastSuccessAt"
        )
        try refreshExpect(
            timers.pendingCount == initialPendingTimers,
            "failed observe must not alter main timer"
        )
        try refreshExpect(
            scheduler.moduleState(for: .agentUsage)?.phase == .idle,
            "failed observe returns module to idle"
        )
    }
}
