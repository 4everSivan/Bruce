import Foundation
@testable import BruceAppCore
import BruceOnboardingCore

// MARK: - 锁屏订阅抑制 (C064)

extension RefreshSchedulerHarness {
    /// 锁屏状态下自动刷新抑制外部额度查询 (降级为 localOnly), 解锁后自动补偿全量刷新.
    static func screenLockSuppressesQuotaQueryAndWakesOnUnlock(
        repository: URL
    ) async throws {
        let executor = MockCollectorExecutor()
        let clock = ManualClock()
        let timers = FakeTimerScheduler()
        let lockState = StubScreenLockState(isLocked: true)
        let (scheduler, _, root) = try makeScheduler(
            repository: repository,
            executor: executor,
            clock: clock,
            timers: timers,
            screenLock: lockState
        )
        defer { try? FileManager.default.removeItem(at: root) }

        scheduler.start()
        try refreshExpect(lockState.startCount == 1, "调度器启动应接通锁屏监视")
        try refreshExpect(scheduler.isScreenLocked, "调度器应感知初始锁屏状态")

        scheduler.enableModule(.agentUsage)
        timers.fireFirst() // 触发定时刷新 (锁屏状态下)

        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 1)
        await waitForPhase(scheduler, module: .agentUsage, phase: .idle)

        // 验证执行了本地采集 (无外部额度请求)
        try refreshExpect(
            executor.runCount[.agentUsage] == 1,
            "锁屏时允许本地采集运行, got \(executor.runCount[.agentUsage] ?? 0)"
        )

        // 屏幕解锁: 自动触发 handleScreenUnlocked 补偿全量刷新
        lockState.setLocked(false)
        try refreshExpect(!scheduler.isScreenLocked, "屏幕解锁后 isScreenLocked 应为 false")

        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 2)
        await waitForPhase(scheduler, module: .agentUsage, phase: .idle)

        try refreshExpect(
            executor.runCount[.agentUsage] == 2,
            "解锁后应触发补偿刷新, got \(executor.runCount[.agentUsage] ?? 0)"
        )

        scheduler.stop()
        try refreshExpect(lockState.stopCount == 1, "调度器停止时应注销锁屏监视")
    }

    /// 纯策略: 锁屏抑制强制本地专用 run, 且 skipProviders 覆盖上一份全部
    /// provider (含 codex), 供回填原样保留 (C071); T15 起经策略子命令.
    /// C209 起锁屏抑制恒开, 原「开关关闭不抑制」用例随开关一并退役。
    static func quotaPolicySuppressedOnScreenLock() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let captured = ISO8601DateFormatter().string(from: now.addingTimeInterval(-7200))
        let previous = JSONValue.object([
            "services": .array([
                .object([
                    "id": .string("claude"),
                    "app": .string("claude"),
                    "capturedAt": .string(captured),
                    "attemptedAt": .string(captured)
                ]),
                .object([
                    "id": .string("codex"),
                    "app": .string("codex"),
                    "capturedAt": .string(captured),
                    "attemptedAt": .string(captured)
                ])
            ])
        ])
        let policy = try await HarnessQuotaPolicy.plan(
            previous: previous,
            now: now,
            interval: 1800,
            forceRefresh: true,
            bypassCooldown: true,
            suppressExternalQuotas: true
        )
        try refreshExpect(!policy.includeExternalQuotas, "锁屏抑制时必须返回本地专用 run，即使为 forceRefresh")
        try refreshExpect(
            policy.skipProviders == [.claude, .codex],
            "锁屏抑制等价于全部 provider 跳过, 上一份 services 必须可被回填 (C071)"
        )
    }

    /// C071: 锁屏抑制运行发布的 artifact 必须原样保留上一份订阅 services,
    /// 否则仪表盘订阅卡在解锁后被清空 (曾为线上缺陷).
    static func screenLockSuppressedRunCarriesOverServices(
        repository: URL
    ) async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let executor = MockCollectorExecutor()
        let clock = ManualClock(start: base)
        let timers = FakeTimerScheduler()
        let lockState = StubScreenLockState(isLocked: false)
        let (scheduler, store, root) = try makeScheduler(
            repository: repository,
            executor: executor,
            clock: clock,
            timers: timers,
            screenLock: lockState,
            refreshInterval: 1800,
            quotaRefreshInterval: 1800,
            wakeDedupSeconds: 0
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let inputProvider = QuotaPolicyInputProvider()
        scheduler.setRunInputProviderForTesting(inputProvider)

        // 预置上一份成功 artifact (claude + codex, 60 秒前捕获): 等价于
        // 锁屏前最后一次全量刷新的落盘结果.
        let fresh = base.addingTimeInterval(-60)
        let seeded = JSONValue.object([
            "schemaVersion": .integer(1),
            "module": .string("agent-usage"),
            "generatedAt": .string(ISODate.string(from: fresh)),
            "agents": .array([]),
            "services": .array([
                .object([
                    "id": .string("claude_a"),
                    "app": .string("claude"),
                    "name": .string("Claude"),
                    "kind": .string("windows"),
                    "status": .string("ok"),
                    "note": .string(""),
                    "windows": .array([
                        .object([
                            "label": .string("5小时"),
                            "usedPercent": .double(10),
                            "resetsAt": .integer(0),
                        ])
                    ]),
                    "capturedAt": .string(ISODate.string(from: fresh)),
                ]),
                .object([
                    "id": .string("codex_b"),
                    "app": .string("codex"),
                    "name": .string("Codex"),
                    "kind": .string("windows"),
                    "status": .string("ok"),
                    "note": .string(""),
                    "windows": .array([
                        .object([
                            "label": .string("周"),
                            "usedPercent": .double(20),
                            "resetsAt": .integer(0),
                        ])
                    ]),
                    "capturedAt": .string(ISODate.string(from: fresh)),
                ]),
            ]),
            "totalCostUsd": .double(1.0),
        ])
        try await store.publish(seeded, for: .agentUsage, attemptedAt: fresh)

        lockState.setLocked(true)
        scheduler.start()
        scheduler.enableModule(.agentUsage)
        timers.fireFirst() // 锁屏状态下的定时刷新 → 抑制运行

        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 1)
        await waitForPhase(scheduler, module: .agentUsage, phase: .idle)

        try refreshExpect(
            inputProvider.policies.last?.includeExternalQuotas == false,
            "锁屏抑制运行不得发起外部额度查询"
        )

        let stored = try store.load(.agentUsage, now: clock.now(), staleAfter: 3600)
        let services = stored.artifact.objectValue?["services"]?.arrayValue ?? []
        try refreshExpect(
            services.count == 2,
            "锁屏抑制运行后上一份订阅服务应被原样回填 (C071), got \(services.count)"
        )
        scheduler.stop()
    }
}

// MARK: - Agent 卡卡内刷新 (C212)

extension RefreshSchedulerHarness {
    /// Agent 卡卡内刷新只跑本地采集, 不查询订阅额度; 上一份 services 原样回填.
    static func agentCardRefreshRunsLocalOnlyAndKeepsServices(
        repository: URL
    ) async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let executor = MockCollectorExecutor()
        let clock = ManualClock(start: base)
        let timers = FakeTimerScheduler()
        let lockState = StubScreenLockState(isLocked: false)
        let (scheduler, store, root) = try makeScheduler(
            repository: repository,
            executor: executor,
            clock: clock,
            timers: timers,
            screenLock: lockState,
            refreshInterval: 1800,
            quotaRefreshInterval: 1800,
            wakeDedupSeconds: 0
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let inputProvider = QuotaPolicyInputProvider()
        scheduler.setRunInputProviderForTesting(inputProvider)

        let fresh = base.addingTimeInterval(-60)
        let seeded = JSONValue.object([
            "schemaVersion": .integer(1),
            "module": .string("agent-usage"),
            "generatedAt": .string(ISODate.string(from: fresh)),
            "agents": .array([]),
            "services": .array([
                .object([
                    "id": .string("claude_a"),
                    "app": .string("claude"),
                    "name": .string("Claude"),
                    "kind": .string("windows"),
                    "status": .string("ok"),
                    "note": .string(""),
                    "windows": .array([
                        .object([
                            "label": .string("5小时"),
                            "usedPercent": .double(10),
                            "resetsAt": .integer(0),
                        ])
                    ]),
                    "capturedAt": .string(ISODate.string(from: fresh)),
                ])
            ]),
            "totalCostUsd": .double(1.0),
        ])
        try await store.publish(seeded, for: .agentUsage, attemptedAt: fresh)

        scheduler.start()
        scheduler.enableModule(.agentUsage)
        scheduler.refreshLocalUsage(.agentUsage)

        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 1)
        await waitForPhase(scheduler, module: .agentUsage, phase: .idle)

        try refreshExpect(
            inputProvider.policies.last?.includeExternalQuotas == false,
            "Agent 卡刷新不得发起外部额度查询"
        )
        let context = executor.receivedContexts.last
        if case .boolean(true)? = context?["localUsageOnly"] {
            // expected
        } else {
            throw RefreshTestFailure.expectation("Agent 卡刷新未注入 localUsageOnly")
        }
        let stored = try store.load(.agentUsage, now: clock.now(), staleAfter: 3600)
        let services = stored.artifact.objectValue?["services"]?.arrayValue ?? []
        try refreshExpect(services.count == 1, "上一份订阅服务应原样回填, got \(services.count)")
        try refreshExpect(
            services.first?.objectValue?["id"]?.stringIdValue == "claude_a",
            "回填服务应保持原 id"
        )
        scheduler.stop()
    }

    /// C334: 纯本地 Agent 刷新失败走短退避窗口 (5s→10s→20s, 上限 30s),
    /// 不沿用外部订阅 30→480s 退避, 且自动重试期间保持 localUsageOnly 不放大为外部额度查询.
    static func localUsageRefreshBackoffUsesShortWindowAndPreservesLocalOnly(
        repository: URL
    ) async throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let executor = MockCollectorExecutor()
        executor.blocksUntilReleased = true
        let clock = ManualClock(start: base)
        let timers = FakeTimerScheduler()
        let lockState = StubScreenLockState(isLocked: false)
        let (scheduler, _, root) = try makeScheduler(
            repository: repository,
            executor: executor,
            clock: clock,
            timers: timers,
            screenLock: lockState,
            refreshInterval: 1800,
            quotaRefreshInterval: 1800,
            wakeDedupSeconds: 0
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let inputProvider = QuotaPolicyInputProvider()
        scheduler.setRunInputProviderForTesting(inputProvider)

        scheduler.start()
        scheduler.enableModule(.agentUsage)
        scheduler.refreshLocalUsage(.agentUsage)

        // 第 1 次失败 → 5s 退避
        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 1)
        executor.release(module: .agentUsage, throwing: CollectorRunnerError.timedOut)
        await waitForPhase(scheduler, module: .agentUsage, phase: .backoff)
        try refreshExpect(
            timers.lastDelay == 5,
            "纯本地 Agent 刷新第 1 次失败退避应为 5s, got \(String(describing: timers.lastDelay))"
        )

        // 第 2 次由退避定时器触发 → 必须仍为 localUsageOnly，失败后 10s 退避
        timers.fireFirst()
        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 2)
        try refreshExpect(
            inputProvider.policies.last?.includeExternalQuotas == false,
            "纯本地退避重试不得放大为外部订阅额度查询"
        )
        if case .boolean(true)? = executor.receivedContexts.last?["localUsageOnly"] {
            // expected
        } else {
            throw RefreshTestFailure.expectation("纯本地退避重试未保持 localUsageOnly")
        }
        executor.release(module: .agentUsage, throwing: CollectorRunnerError.timedOut)
        await waitForPhase(scheduler, module: .agentUsage, phase: .backoff)
        try refreshExpect(
            timers.lastDelay == 10,
            "纯本地 Agent 刷新第 2 次失败退避应为 10s, got \(String(describing: timers.lastDelay))"
        )

        // 第 3 次由退避定时器触发 → 失败后 20s 退避 (远低于外部退避 120s/480s)
        timers.fireFirst()
        await waitForRunCount({ executor.runCount[.agentUsage] ?? 0 }, count: 3)
        executor.release(module: .agentUsage, throwing: CollectorRunnerError.timedOut)
        await waitForPhase(scheduler, module: .agentUsage, phase: .backoff)
        try refreshExpect(
            timers.lastDelay == 20,
            "纯本地 Agent 刷新第 3 次失败退避应为 20s, got \(String(describing: timers.lastDelay))"
        )
        scheduler.stop()
    }
}
