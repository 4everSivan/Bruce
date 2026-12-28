import CoreFoundation
import Darwin
import Foundation
@testable import BruceAppCore
import BruceOnboardingCore

private enum RunnerTestFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

@MainActor
private func runnerExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw RunnerTestFailure.expectation(message)
    }
}

@MainActor
private final class FakeProcessHandle: CollectorProcessHandling {
    private(set) var cancellationCount = 0
    private(set) var forceCount = 0

    func requestCancellation() {
        cancellationCount += 1
    }

    func forceTerminate() {
        forceCount += 1
    }
}

@MainActor
private final class FakeProcessLauncher: CollectorProcessLaunching {
    struct Launch {
        let executableURL: URL
        let arguments: [String]
        let input: Data
        let handle: FakeProcessHandle
        let completion: @MainActor (
            Result<CollectorProcessOutput, Error>
        ) -> Void
    }

    private(set) var launches: [Launch] = []

    func launch(
        executableURL: URL,
        arguments: [String],
        input: Data,
        completion: @escaping @MainActor (
            Result<CollectorProcessOutput, Error>
        ) -> Void
    ) throws -> CollectorProcessHandling {
        let handle = FakeProcessHandle()
        launches.append(
            Launch(
                executableURL: executableURL,
                arguments: arguments,
                input: input,
                handle: handle,
                completion: completion
            )
        )
        return handle
    }

    func succeed(
        _ index: Int,
        runId: String? = nil,
        stderr: Data = Data()
    ) throws {
        let launch = launches[index]
        let resolvedRunId = try runId ?? requestRunId(index)
        let response = BridgeResponse(
            schemaVersion: 1,
            runId: resolvedRunId,
            generatedAt: "2026-07-28T12:00:00Z",
            status: .success,
            artifact: .object(["fixture": .boolean(true)]),
            credentialUpdates: [],
            diagnostics: [],
            credentialChallenges: []
        )
        launch.completion(
            .success(
                CollectorProcessOutput(
                    stdout: try JSONEncoder().encode(response),
                    stderr: stderr,
                    exitCode: 0
                )
            )
        )
    }

    func complete(
        _ index: Int,
        stdout: Data = Data(),
        stderr: Data = Data(),
        exitCode: Int32
    ) {
        launches[index].completion(
            .success(
                CollectorProcessOutput(
                    stdout: stdout,
                    stderr: stderr,
                    exitCode: exitCode
                )
            )
        )
    }

    func requestObject(_ index: Int) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(
            with: launches[index].input
        ) as? [String: Any] else {
            throw RunnerTestFailure.expectation("request is not an object")
        }
        return object
    }

    func requestRunId(_ index: Int) throws -> String {
        guard let runId = try requestObject(index)["runId"] as? String else {
            throw RunnerTestFailure.expectation("request has no runId")
        }
        return runId
    }
}

@MainActor
private final class FakeTimerToken: RunnerTimerToken {
    var isCancelled = false
    let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    func cancel() {
        isCancelled = true
    }

    func fire() {
        guard !isCancelled else { return }
        action()
    }
}

@MainActor
private final class FakeTimerScheduler: RunnerTimerScheduling {
    private(set) var delays: [Double] = []
    private(set) var tokens: [FakeTimerToken] = []

    func schedule(
        after seconds: Double,
        action: @escaping @MainActor () -> Void
    ) -> RunnerTimerToken {
        let token = FakeTimerToken(action: action)
        delays.append(seconds)
        tokens.append(token)
        return token
    }
}

private struct RunnerFixture {
    let root: URL
    let rust: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Bruce-runner-\(UUID().uuidString)",
            isDirectory: true
        )
        rust = root.appendingPathComponent("Bruce-collector")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        try Data("#!/bin/sh\n".utf8).write(to: rust)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: rust.path
        )
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
struct CollectorRunnerHarness {
    static func main() async throws {
        guard CommandLine.arguments.count >= 2 else {
            throw RunnerTestFailure.expectation(
                "expected an absolute Rust Collector path"
            )
        }
        try await run(rustURL: URL(fileURLWithPath: CommandLine.arguments[1]))
    }

    /// 测试入口 (C270): 由 XCTest 提供 Rust Collector 路径, 不读 CLI 参数。
    static func run(rustURL: URL) async throws {
        try await requestUsesAbsolutePathsAndPrivateStdin()
        try await enforcesModuleConcurrency()
        try await handlesTimeoutCancellationAndCrash()
        try await rejectsMismatchedAndPollutedResponses()
        try await oldBridgeResponseWithoutChallengesDecodesAsEmpty()
        try await runInputDeniesQuotasWithoutConsent()
        try await runInputBlockedWithoutKeychainAccess()
        try await scopedRunInputBlockedWithoutKeychainAccess()
        try await runInputLocalCapabilitiesOnlyWithoutProviders()
        try await runInputAssemblesKimiAPIKey()
        try await runInputAssemblesDeepSeekProviderEnv()
        try await runInputAssemblesVolcengineProviderMeta()
        try await runInputResolvesCodexQuotaAccounts()
        try await runInputFirstOrderMatchesResolvedAccounts()
        try await runInputRetryOrderFollowsIndexNotChallengeOrder()
        try await runInputCodexPartialFailureDoesNotBlockOthers()
        try await runInputIndexReadFailureClearsPreviousDecisions()
        try await runInputCodexInjectsOnlyShortLivedAccessToken()
        try await runInputCodexGatedUntilMigrationCompleted()
        try runInputRejectsCodexRotationUpdates()
        try await runInputAssemblesAllProvidersCombined()
        try await runInputDeniesQuotasWhenCredentialMissing()
        try await runInputDeniesQuotasWhenCredentialCorrupted()
        try await runInputDeniesQuotasWhenProviderDisabled()
        try await unavailableRustAdapterFailsClosed()
        try await runsRustCollector(rustURL: rustURL)
        try await codexBatchResolverMaxConcurrencyIs4()
        try await codexBatchResolverOutputOrderStable()
        try await hostTimezoneGuardSanitizesPollutedTZAndRestoresSystemTimezone()
        try await hostTimezoneGuardPreservesTZWhenOverrideEnabled()
        try await runInputTracksDynamicTimeZoneAndSyncsNowOffset()
        print("CollectorRunner tests passed: 31")
    }

    private static func waitForLaunches(
        _ launcher: FakeProcessLauncher,
        count: Int
    ) async {
        while launcher.launches.count < count {
            await Task.yield()
        }
    }

    private static func requestUsesAbsolutePathsAndPrivateStdin() async throws {
        let fixture = try RunnerFixture()
        defer { fixture.remove() }
        let launcher = FakeProcessLauncher()
        let timers = FakeTimerScheduler()
        let runner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: launcher,
            timerScheduler: timers
        )
        let task = Task {
            try await runner.run(
                module: .agentUsage,
                credentials: [
                    "kimiQuotaAccounts": .object([
                        "acct": .object([
                            "display_name": .string("Kimi · acct"),
                            "api_key": .string("fixture-secret"),
                        ])
                    ])
                ]
            )
        }
        await waitForLaunches(launcher, count: 1)

        let launch = launcher.launches[0]
        let request = try launcher.requestObject(0)
        let timeouts = request["timeouts"] as? [String: Any]
        try runnerExpect(
            launch.executableURL == fixture.rust,
            "runner did not use the configured absolute Rust path"
        )
        try runnerExpect(
            launch.arguments.isEmpty,
            "runner added credentials or unexpected arguments"
        )
        try runnerExpect(
            !launch.arguments.joined().contains("fixture-secret"),
            "credential leaked to process arguments"
        )
        try runnerExpect(
            timeouts?["localScanSeconds"] == nil,
            "retired localScanSeconds must not be sent (C177)"
        )
        try runnerExpect(
            timeouts?["externalRequestSeconds"] as? Double == 10,
            "external request timeout changed"
        )
        try runnerExpect(
            timeouts?["moduleSeconds"] as? Double == 90,
            "module timeout changed"
        )
        try runnerExpect(
            timeouts?["cancellationGraceSeconds"] == nil,
            "Swift-only cancellation grace leaked into Bridge protocol"
        )

        try launcher.succeed(
            0,
            stderr: Data("Bearer fixture-secret\n".utf8)
        )
        let output = try await task.value
        try runnerExpect(
            output.response.runId == (request["runId"] as? String),
            "response runId did not match"
        )
        try runnerExpect(
            output.stderrDiagnostic?.summary.contains("fixture-secret")
                == false,
            "stderr was not sanitized"
        )
    }

    /// 任务 1 冻结契约: 旧 Bridge v1 响应缺 credentialChallenges 时按空数组解码,
    /// 不升级 schemaVersion, 不报错.
    private static func oldBridgeResponseWithoutChallengesDecodesAsEmpty() async throws {
        let fixture = try RunnerFixture()
        defer { fixture.remove() }
        let launcher = FakeProcessLauncher()
        let runner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: launcher,
            timerScheduler: FakeTimerScheduler()
        )
        let task = Task {
            try await runner.run(module: .agentUsage)
        }
        await waitForLaunches(launcher, count: 1)

        let runId = try launcher.requestRunId(0)
        let oldStyleJSON = """
        {"schemaVersion":1,"runId":"\(runId)",\
        "generatedAt":"2026-07-28T12:00:00Z","status":"success",\
        "artifact":{"module":"agent-usage","schemaVersion":1,"fixture":true},\
        "credentialUpdates":[],"diagnostics":[]}
        """
        launcher.complete(
            0,
            stdout: Data(oldStyleJSON.utf8),
            exitCode: 0
        )
        let output = try await task.value
        try runnerExpect(
            output.response.schemaVersion == 1,
            "schemaVersion must stay 1 for old Bridge responses"
        )
        let challenges = output.response.credentialChallenges
        try runnerExpect(
            challenges.isEmpty,
            "missing credentialChallenges must decode as empty array"
        )
    }

    private static func enforcesModuleConcurrency() async throws {
        let fixture = try RunnerFixture()
        defer { fixture.remove() }
        let launcher = FakeProcessLauncher()
        let runner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: launcher,
            timerScheduler: FakeTimerScheduler()
        )
        let agent = Task {
            try await runner.run(module: .agentUsage)
        }
        await waitForLaunches(launcher, count: 1)

        // 同模块运行中重复提交必须拒绝
        do {
            _ = try await runner.run(module: .agentUsage)
            throw RunnerTestFailure.expectation(
                "same-module duplicate was accepted"
            )
        } catch CollectorRunnerError.alreadyRunning {
        }
        try runnerExpect(runner.activeModuleCount == 1, "active count changed")

        try launcher.succeed(0)
        _ = try await agent.value
        try runnerExpect(
            runner.activeModuleCount == 0,
            "module completion did not clear active count"
        )
    }

    private static func handlesTimeoutCancellationAndCrash() async throws {
        let fixture = try RunnerFixture()
        defer { fixture.remove() }

        let timeoutLauncher = FakeProcessLauncher()
        let timeoutTimers = FakeTimerScheduler()
        let timeoutRunner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: timeoutLauncher,
            timerScheduler: timeoutTimers,
            timeouts: CollectorTimeouts(
                externalRequestSeconds: 10,
                moduleSeconds: 1,
                cancellationGraceSeconds: 0.1
            )
        )
        let timedTask = Task {
            try await timeoutRunner.run(module: .agentUsage)
        }
        await waitForLaunches(timeoutLauncher, count: 1)
        // C171: 外层超时晚于 Collector 自身 deadline (module + external + 宽限),
        // 让 Collector 到期后仍能输出带轮换令牌的信封.
        try runnerExpect(
            abs((timeoutTimers.delays.first ?? 0) - (1 + 10 + 0.1)) < 1e-9,
            "host timeout must trail the collector deadline, got \(timeoutTimers.delays)"
        )
        timeoutTimers.tokens[0].fire()
        try runnerExpect(
            timeoutLauncher.launches[0].handle.cancellationCount == 1,
            "timeout did not request cancellation"
        )
        timeoutTimers.tokens[1].fire()
        try runnerExpect(
            timeoutLauncher.launches[0].handle.forceCount == 1,
            "timeout did not force termination after grace"
        )
        timeoutLauncher.complete(0, exitCode: SIGKILL)
        do {
            _ = try await timedTask.value
            throw RunnerTestFailure.expectation("timeout returned output")
        } catch CollectorRunnerError.timedOut {
        }

        let cancelLauncher = FakeProcessLauncher()
        let cancelRunner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: cancelLauncher,
            timerScheduler: FakeTimerScheduler()
        )
        let cancelledTask = Task {
            try await cancelRunner.run(module: .agentUsage)
        }
        await waitForLaunches(cancelLauncher, count: 1)
        cancelRunner.cancel(module: .agentUsage)
        cancelLauncher.complete(0, exitCode: SIGTERM)
        do {
            _ = try await cancelledTask.value
            throw RunnerTestFailure.expectation("cancel returned output")
        } catch is CancellationError {
        }

        let crashLauncher = FakeProcessLauncher()
        let crashRunner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: crashLauncher,
            timerScheduler: FakeTimerScheduler()
        )
        let crashTask = Task {
            try await crashRunner.run(module: .agentUsage)
        }
        await waitForLaunches(crashLauncher, count: 1)
        crashLauncher.complete(
            0,
            stderr: Data("token=fixture-secret".utf8),
            exitCode: 7
        )
        do {
            _ = try await crashTask.value
            throw RunnerTestFailure.expectation("crash returned output")
        } catch let CollectorRunnerError.processFailed(code, diagnostic) {
            try runnerExpect(code == 7, "crash exit code changed")
            try runnerExpect(
                diagnostic?.contains("fixture-secret") == false,
                "crash diagnostic leaked stderr"
            )
        }
    }

    private static func rejectsMismatchedAndPollutedResponses() async throws {
        let fixture = try RunnerFixture()
        defer { fixture.remove() }

        let mismatchLauncher = FakeProcessLauncher()
        let mismatchRunner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: mismatchLauncher,
            timerScheduler: FakeTimerScheduler()
        )
        let mismatchTask = Task {
            try await mismatchRunner.run(module: .agentUsage)
        }
        await waitForLaunches(mismatchLauncher, count: 1)
        try mismatchLauncher.succeed(
            0,
            runId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        )
        do {
            _ = try await mismatchTask.value
            throw RunnerTestFailure.expectation("mismatched runId accepted")
        } catch CollectorRunnerError.runIdMismatch {
        }

        let pollutedLauncher = FakeProcessLauncher()
        let pollutedRunner = CollectorRunner(
            rustURL: fixture.rust,
            launcher: pollutedLauncher,
            timerScheduler: FakeTimerScheduler()
        )
        let pollutedTask = Task {
            try await pollutedRunner.run(module: .agentUsage)
        }
        await waitForLaunches(pollutedLauncher, count: 1)
        pollutedLauncher.complete(
            0,
            stdout: Data("{}\n{}".utf8),
            exitCode: 0
        )
        do {
            _ = try await pollutedTask.value
            throw RunnerTestFailure.expectation("polluted stdout accepted")
        } catch CollectorRunnerError.invalidEnvelope {
        }
    }

    private static func runsRustCollector(rustURL: URL) async throws {
        try runnerExpect(
            FileManager.default.isExecutableFile(atPath: rustURL.path),
            "configured Rust Collector is not executable"
        )
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "Bruce-rust-collector-" + UUID().uuidString,
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: fakeHome,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: fakeHome) }
        // 通过生产装配使用的 adapter 验证 Rust binary seam, 而不是只测底层 runner.
        let runner = RustBinaryAdapter(executableURL: rustURL)
        let output = try await runner.run(
            module: .agentUsage,
            context: [
                "home": .string(fakeHome.path),
                "now": .string("2026-07-28T12:00:00+08:00"),
                "timezone": .string("Asia/Shanghai"),
                "days": .integer(14),
                "capabilities": .array([
                    .string("localSessions"),
                ]),
            ],
            credentials: [:]
        )
        try runnerExpect(
            [.success, .partial].contains(output.response.status),
            "Rust Collector did not return a usable artifact response"
        )
        try runnerExpect(
            output.response.artifact != nil,
            "Rust Collector returned no artifact"
        )
    }

    private static func unavailableRustAdapterFailsClosed() async throws {
        let adapter = UnavailableCollectorAdapter()
        do {
            _ = try await adapter.run(
                module: .agentUsage,
                context: [:],
                credentials: [:]
            )
            throw RunnerTestFailure.expectation(
                "missing Rust binary must fail closed"
            )
        } catch let error as CollectorRunnerError {
            try runnerExpect(
                error == .rustNotExecutable,
                "missing Release Rust binary returned the wrong error"
            )
        }
    }

    // MARK: - OnboardingRunInputProvider 凭证装配矩阵
    // 全部使用临时目录配置与内存凭证存储, 不触碰真实 Keychain 与用户配置.

    /// 构造临时目录配置 + 内存凭证存储的 run input 提供器.
    private static func makeRunInputProvider(
        consentVersion: Int?,
        providers: [String: SubscriptionProviderConfiguration],
        credentials: InMemoryCredentialStore,
        codexInjector: (any CodexAccessTokenInjecting)? = nil,
        codexStore: CodexCredentialStore? = nil,
        keychainAccessConfigured: Bool = true,
        homeURL: URL? = nil,
        isolateHome: Bool = false
    ) throws -> (OnboardingRunInputProvider, URL) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "Bruce-runinput-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        let resolvedHome = homeURL ?? (
            isolateHome
                ? tempDir.appendingPathComponent("isolated-home", isDirectory: true)
                : FileManager.default.homeDirectoryForCurrentUser
        )
        if isolateHome {
            try FileManager.default.createDirectory(
                at: resolvedHome, withIntermediateDirectories: true
            )
        }
        let store = try OnboardingConfigurationStore(configDirectory: tempDir)
        let config = OnboardingConfiguration(
            consentVersion: consentVersion,
            subscriptionProviders: providers,
            keychainAccessConfigured: keychainAccessConfigured
        )
        try store.save(config)
        return (
            OnboardingRunInputProvider(
                configStore: store,
                credentialStore: credentials,
                codexTokenInjector: codexInjector,
                codexStore: codexStore,
                homeURL: resolvedHome
            ),
            tempDir
        )
    }

    private static func capabilityStrings(
        _ input: CollectorRunInput
    ) -> [String] {
        guard case .array(let values)? = input.context["capabilities"] else {
            return []
        }
        return values.compactMap { value in
            if case .string(let string) = value { return string }
            return nil
        }
    }

    private static func enabledProvider(
        _ id: SubscriptionProviderID
    ) -> [String: SubscriptionProviderConfiguration] {
        [id.rawValue: SubscriptionProviderConfiguration(enabled: true)]
    }

    /// 统一授权未确认时, 即使 provider enabled 且凭证齐全也不授予 externalQuotas.
    private static func runInputDeniesQuotasWithoutConsent() async throws {
        let credentials = InMemoryCredentialStore()
        try credentials.saveCredential(
            "kimi-fixture-key",
            forAccount: SubscriptionCredentialAccount.kimiAPIKey
        )
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: nil,
            providers: enabledProvider(.kimi),
            credentials: credentials
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            !capabilityStrings(input).contains("externalQuotas"),
            "未确认统一授权时不得授予 externalQuotas"
        )
        try runnerExpect(
            input.credentials.isEmpty,
            "未确认统一授权时不得装配任何凭证"
        )
    }

    private static func runInputBlockedWithoutKeychainAccess() async throws {
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: [:],
            credentials: InMemoryCredentialStore(),
            keychainAccessConfigured: false
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        do {
            _ = try await provider.runInput(for: .agentUsage)
            throw RunnerTestFailure.expectation(
                "未配置钥匙串访问时不得启动 Collector"
            )
        } catch let error as CollectorRunInputError {
            guard case .missingAuthorization(_, let reason) = error,
                  reason.contains("凭据存储") else {
                throw RunnerTestFailure.expectation(
                    "凭据存储未配置时应返回明确授权错误, got \(error)"
                )
            }
        }
    }

    private static func scopedRunInputBlockedWithoutKeychainAccess() async throws {
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.kimi),
            credentials: InMemoryCredentialStore(),
            keychainAccessConfigured: false
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        do {
            _ = try await provider.scopedRunInput(
                for: .agentUsage,
                providers: Set([.kimi])
            )
            throw RunnerTestFailure.expectation(
                "未配置钥匙串访问时不得定向刷新额度"
            )
        } catch let error as CollectorRunInputError {
            guard case .missingAuthorization(_, let reason) = error,
                  reason.contains("凭据存储") else {
                throw RunnerTestFailure.expectation(
                    "凭据存储未配置时定向刷新应返回明确授权错误, got \(error)"
                )
            }
        }
    }

    /// 已确认授权但一个 provider 都没配置: 只有基础能力, 凭证为空.
    private static func runInputLocalCapabilitiesOnlyWithoutProviders() async throws {
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: [:],
            credentials: InMemoryCredentialStore()
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            capabilityStrings(input) == ["localSessions"],
            "未配置 provider 时必须只有 localSessions"
        )
        let nowParser = ISO8601DateFormatter()
        nowParser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard case .string(let home)? = input.context["home"],
              home == FileManager.default.homeDirectoryForCurrentUser.path,
              case .string(let now)? = input.context["now"],
              nowParser.date(from: now) != nil,
              case .string(let timezone)? = input.context["timezone"],
              !timezone.isEmpty,
              input.context["days"] == .integer(182) else {
            throw RunnerTestFailure.expectation(
                "agent-usage 输入缺少 Rust 本地扫描所需的 home/now/timezone/days"
            )
        }
        try runnerExpect(
            input.credentials.isEmpty,
            "未配置 provider 时凭证必须为空"
        )
    }

    private static func runInputAssemblesKimiAPIKey() async throws {
        let credentials = InMemoryCredentialStore()
        try credentials.saveCredential(
            "kimi-fixture-key",
            forAccount: SubscriptionCredentialAccount.kimiAPIKey
        )
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.kimi),
            credentials: credentials
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            capabilityStrings(input).contains("externalQuotas"),
            "kimi 已配置时必须授予 externalQuotas"
        )
        // 多账号注入格式: kimiQuotaAccounts 字典, 每个账号含 display_name + api_key
        guard case .object(let accounts)? = input.credentials["kimiQuotaAccounts"] else {
            throw RunnerTestFailure.expectation(
                "kimiQuotaAccounts 注入缺失: \(input.credentials.keys.sorted())"
            )
        }
        try runnerExpect(accounts.count == 1, "kimi 应有 1 个账号: \(accounts.count)")
        let firstPayload = accounts.values.first
        guard case .object(let payload)? = firstPayload else {
            throw RunnerTestFailure.expectation("kimi 账号 payload 结构不符")
        }
        guard payload["api_key"] == .string("kimi-fixture-key") else {
            throw RunnerTestFailure.expectation("kimi api_key 注入缺失")
        }
    }

    private static func runInputAssemblesDeepSeekProviderEnv() async throws {
        let credentials = InMemoryCredentialStore()
        try credentials.saveCredential(
            "sk-fixture",
            forAccount: SubscriptionCredentialAccount.deepseekAPIKey
        )
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.deepseek),
            credentials: credentials
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            capabilityStrings(input).contains("externalQuotas"),
            "deepseek 已配置时必须授予 externalQuotas"
        )
        // 多账号注入格式: deepseekQuotaAccounts 字典
        guard case .object(let accounts)? = input.credentials["deepseekQuotaAccounts"] else {
            throw RunnerTestFailure.expectation(
                "deepseekQuotaAccounts 注入缺失: \(input.credentials.keys.sorted())"
            )
        }
        try runnerExpect(accounts.count == 1, "deepseek 应有 1 个账号")
        let firstPayload = accounts.values.first
        guard case .object(let payload)? = firstPayload,
              case .string(let key)? = payload["api_key"] else {
            throw RunnerTestFailure.expectation("deepseek api_key 注入缺失")
        }
        try runnerExpect(key == "sk-fixture", "deepseek api_key 值不符: \(key)")
    }

    private static func runInputAssemblesVolcengineProviderMeta() async throws {
        let credentials = InMemoryCredentialStore()
        try credentials.saveCredential(
            "AK-fixture",
            forAccount: SubscriptionCredentialAccount.volcengineAccessKey
        )
        try credentials.saveCredential(
            "SK-fixture",
            forAccount: SubscriptionCredentialAccount.volcengineSecretKey
        )
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.volcengine),
            credentials: credentials
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            capabilityStrings(input).contains("externalQuotas"),
            "volcengine 已配置时必须授予 externalQuotas"
        )
        // 多账号注入格式: volcengineQuotaAccounts 字典
        guard case .object(let accounts)? = input.credentials["volcengineQuotaAccounts"] else {
            throw RunnerTestFailure.expectation(
                "volcengineQuotaAccounts 注入缺失: \(input.credentials.keys.sorted())"
            )
        }
        try runnerExpect(accounts.count == 1, "volcengine 应有 1 个账号")
        let firstPayload = accounts.values.first
        guard case .object(let payload)? = firstPayload,
              case .string(let ak)? = payload["accessKeyId"],
              case .string(let sk)? = payload["secretAccessKey"] else {
            throw RunnerTestFailure.expectation("volcengine accessKeyId/secretAccessKey 注入缺失")
        }
        try runnerExpect(ak == "AK-fixture", "volcengine AK 值不符: \(ak)")
        try runnerExpect(sk == "SK-fixture", "volcengine SK 值不符: \(sk)")
    }

    /// 全部 provider 配置: 注入键齐全且互不干扰.
    private static func runInputAssemblesAllProvidersCombined() async throws {
        let credentials = InMemoryCredentialStore()
        try credentials.saveCredential(
            "kimi-fixture-key",
            forAccount: SubscriptionCredentialAccount.kimiAPIKey
        )
        try credentials.saveCredential(
            "sk-fixture",
            forAccount: SubscriptionCredentialAccount.deepseekAPIKey
        )
        try credentials.saveCredential(
            "AK-fixture",
            forAccount: SubscriptionCredentialAccount.volcengineAccessKey
        )
        try credentials.saveCredential(
            "SK-fixture",
            forAccount: SubscriptionCredentialAccount.volcengineSecretKey
        )
        let (codexStore, _) = try makeCodexStore(accounts: [
            "acc-1": "user@example.com",
        ])
        let injector = StubCodexInjector(resolutions: [
            "acc-1": "short-at",
        ])
        var providers: [String: SubscriptionProviderConfiguration] = [:]
        for id in SubscriptionProviderID.allCases {
            providers[id.rawValue] = SubscriptionProviderConfiguration(enabled: true)
        }
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: providers,
            credentials: credentials,
            codexInjector: injector,
            codexStore: codexStore,
            isolateHome: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            capabilityStrings(input).contains("externalQuotas"),
            "全部配置时必须授予 externalQuotas"
        )
        // 多账号注入格式: 各 provider 的 *QuotaAccounts + codexQuotaAccounts + providerMeta
        // Claude/Grok 无凭证时只有 providerMeta enabled 标记, 无 *QuotaAccounts
        let expectedKeys: Set<String> = [
            "kimiQuotaAccounts", "deepseekQuotaAccounts",
            "volcengineQuotaAccounts",
            "codexQuotaAccounts", "providerMeta",
        ]
        for key in expectedKeys {
            try runnerExpect(
                input.credentials[key] != nil,
                "注入键缺失: \(key) (现有: \(input.credentials.keys.sorted()))"
            )
        }
        guard case .object(let meta)? = input.credentials["providerMeta"] else {
            throw RunnerTestFailure.expectation("providerMeta 结构不符")
        }
        try runnerExpect(
            meta["claude"] != nil && meta["grok"] != nil,
            "providerMeta claude/grok enabled 标记缺失"
        )
        guard case .object(let quotaAccounts)? = input.credentials["codexQuotaAccounts"],
              case .object(let account)? = quotaAccounts["acc-1"] else {
            throw RunnerTestFailure.expectation("codexQuotaAccounts 注入缺失")
        }
        try runnerExpect(
            account["access_token"] == .string("short-at"),
            "combined 场景 codex access token 缺失"
        )
    }

    // MARK: - Codex 短期 access token 注入 (任务 6)

    /// 可编程 stub: 按账号返回 access token 或 nil, 记录被请求的账号.
    @MainActor
    private final class StubCodexInjector: CodexAccessTokenInjecting {
        private let resolutions: [String: String?]
        private(set) var requested: [String] = []

        init(resolutions: [String: String?]) {
            self.resolutions = resolutions
        }

        func resolveToken(
            for accountID: String
        ) async -> CodexTokenDecision.Outcome {
            requested.append(accountID)
            if let token = resolutions[accountID] ?? nil {
                return .available(
                    accessToken: token,
                    expiresAt: Date(timeIntervalSince1970: 1_752_000_000)
                        .addingTimeInterval(3600)
                )
            }
            return .credentialNotFound
        }
    }

    /// 预置 connected v2 账号记录的 store.
    private static func makeCodexStore(
        accounts: [String: String]
    ) throws -> (CodexCredentialStore, InMemoryCredentialStore) {
        let memory = InMemoryCredentialStore()
        let store = CodexCredentialStore(store: memory)
        for (accountID, email) in accounts {
            try store.saveRecord(CodexAccountRecord(
                accountID: accountID,
                email: email,
                accessToken: "at-\(accountID)",
                refreshToken: "rt-\(accountID)",
                accessTokenExpiresAt: Date(timeIntervalSince1970: 1_752_000_000)
                    .addingTimeInterval(3600),
                authorizationState: .connected,
                credentialOrigin: .Bruce,
                updatedAt: Date(timeIntervalSince1970: 1_752_000_000)
            ))
        }
        return (store, memory)
    }

    /// 多账号成功决议: 组装为 codexQuotaAccounts, 不再注入整体账号库.
    private static func runInputResolvesCodexQuotaAccounts() async throws {
        let (codexStore, memory) = try makeCodexStore(accounts: [
            "acc-1": "user@example.com",
            "acc-2": "other@example.com",
        ])
        let injector = StubCodexInjector(resolutions: [
            "acc-1": "short-at-1",
            "acc-2": "short-at-2",
        ])
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.codex),
            credentials: memory,
            codexInjector: injector,
            codexStore: codexStore
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            capabilityStrings(input).contains("externalQuotas"),
            "codex 已配置时必须授予 externalQuotas"
        )
        guard case .object(let quotaAccounts)? = input.credentials["codexQuotaAccounts"],
              case .object(let account1)? = quotaAccounts["acc-1"],
              case .object(let account2)? = quotaAccounts["acc-2"] else {
            throw RunnerTestFailure.expectation(
                "codexQuotaAccounts 注入结构不符"
            )
        }
        try runnerExpect(
            account1["access_token"] == .string("short-at-1")
                && account2["access_token"] == .string("short-at-2"),
            "短期 access token 注入不完整"
        )
        try runnerExpect(
            account1["display_name"] == .string("Codex · user"),
            "display_name 必须脱敏为邮箱前缀"
        )
        // 旧注入键一律不存在
        try runnerExpect(
            input.credentials["codexOAuthAccounts"] == nil,
            "不得注入 codexOAuthAccounts"
        )
        try runnerExpect(
            input.credentials["codexAuth"] == nil,
            "不得注入 codexAuth"
        )
        // 决议结果进入 Swift 内记录
        try runnerExpect(
            provider.resolvedCodexAccountIDs() == ["acc-1", "acc-2"],
            "决议账号列表不符"
        )
    }

    /// ORD-01: 首轮 codexQuotaAccountOrder 与 codexQuotaAccounts 集合一致,
    /// 顺序为 v2 index 顺序 (b 决议失败时 order 只含成功账号).
    private static func runInputFirstOrderMatchesResolvedAccounts() async throws {
        let (codexStore, memory) = try makeCodexStore(accounts: [
            "acc-a": "a@example.com",
            "acc-b": "b@example.com",
        ])
        // acc-b 决议失败 (需要重新授权) -> 只注入 acc-a
        let injector = StubCodexInjector(resolutions: [
            "acc-a": "short-at-a",
            "acc-b": nil,
        ])
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.codex),
            credentials: memory,
            codexInjector: injector,
            codexStore: codexStore
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        guard case .object(let quotaAccounts)? = input.credentials["codexQuotaAccounts"] else {
            throw RunnerTestFailure.expectation("codexQuotaAccounts 注入缺失")
        }
        guard case .array(let orderValues)? = input.context["codexQuotaAccountOrder"] else {
            throw RunnerTestFailure.expectation("codexQuotaAccountOrder 缺失")
        }
        let order = orderValues.compactMap { value in
            if case .string(let string) = value { return string }
            return nil
        }
        try runnerExpect(
            order == ["acc-a"],
            "order 必须只含成功账号且按 index 顺序, got \(order)"
        )
        try runnerExpect(
            Set(order) == Set(quotaAccounts.keys),
            "order 集合必须与 codexQuotaAccounts 键一致"
        )
    }

    /// ORD-02: retryInput 按 v2 index 重新排序 challenge 账号, 并携带
    /// 与 codexQuotaAccounts 集合一致的 codexQuotaAccountOrder.
    private static func runInputRetryOrderFollowsIndexNotChallengeOrder() async throws {
        let (codexStore, memory) = try makeCodexStore(accounts: [
            "acc-b": "b@example.com",
            "acc-a": "a@example.com",
        ])
        let injector = StubCodexInjector(resolutions: [
            "acc-b": "short-at-b",
            "acc-a": "short-at-a",
        ])
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.codex),
            credentials: memory,
            codexInjector: injector,
            codexStore: codexStore
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configStore = try OnboardingConfigurationStore(configDirectory: tempDir)
        guard var config = configStore.load() else {
            throw RunnerTestFailure.expectation("配置加载失败")
        }
        try config.egressGroups.addCountry("JP")
        try config.egressGroups.assign(.codex, to: "JP")
        try config.egressGroups.setProxyPort(12345, for: "JP")
        try configStore.save(config)
        let initial = try await provider.runInput(for: .agentUsage)
        let expectedRule: JSONValue = .object(["codex": .object([
            "country": .string("JP"), "port": .integer(12345),
        ])])
        try runnerExpect(initial.context["egressRules"] == expectedRule, "常规刷新须携带出口规则")
        let scoped = try await provider.scopedRunInput(for: .agentUsage, providers: [.codex])
        try runnerExpect(scoped.context["egressRules"] == expectedRule, "定向刷新须携带出口规则")
        try runnerExpect(
            provider.resolvedCodexAccountIDs() == ["acc-a", "acc-b"],
            "v2 index 顺序应为 acc-a, acc-b (索引按 accountID 排序)"
        )
        // challenge 按到达顺序传入 (b 在前, 与 index 相反)
        guard let retry = try await provider.retryInput(
            for: .agentUsage,
            accountIDs: ["acc-b", "acc-a"]
        ) else {
            throw RunnerTestFailure.expectation("retryInput 返回 nil")
        }
        try runnerExpect(retry.context["egressRules"] == expectedRule, "重试须携带出口规则")
        guard case .object(let retryAccounts)? = retry.credentials["codexQuotaAccounts"] else {
            throw RunnerTestFailure.expectation("retry codexQuotaAccounts 缺失")
        }
        guard case .array(let orderValues)? = retry.context["codexQuotaAccountOrder"] else {
            throw RunnerTestFailure.expectation("retry codexQuotaAccountOrder 缺失")
        }
        let order = orderValues.compactMap { value in
            if case .string(let string) = value { return string }
            return nil
        }
        try runnerExpect(
            order == ["acc-a", "acc-b"],
            "retry order 必须按 v2 index 而非 challenge 顺序, got \(order)"
        )
        try runnerExpect(
            Set(order) == Set(retryAccounts.keys),
            "retry order 集合必须与 retry accounts 键一致"
        )
    }

    /// 单账号暂时失败或需要授权时不阻断其他账号和本地会话采集.
    private static func runInputCodexPartialFailureDoesNotBlockOthers() async throws {
        let (codexStore, memory) = try makeCodexStore(accounts: [
            "acc-1": "user@example.com",
            "acc-2": "other@example.com",
        ])
        // acc-1 决议失败 (需要重新授权), acc-2 成功
        let injector = StubCodexInjector(resolutions: [
            "acc-1": nil,
            "acc-2": "short-at-2",
        ])
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.codex),
            credentials: memory,
            codexInjector: injector,
            codexStore: codexStore
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            capabilityStrings(input).contains("externalQuotas"),
            "单账号失败不得撤销 externalQuotas"
        )
        guard case .object(let quotaAccounts)? = input.credentials["codexQuotaAccounts"],
              case .object(let account2)? = quotaAccounts["acc-2"] else {
            throw RunnerTestFailure.expectation(
                "成功账号必须注入, got \(input.credentials.keys)"
            )
        }
        try runnerExpect(
            account2["access_token"] == .string("short-at-2"),
            "成功账号 access token 缺失"
        )
        try runnerExpect(
            quotaAccounts["acc-1"] == nil,
            "失败账号不得注入"
        )
        try runnerExpect(
            provider.resolvedCodexAccountIDs() == ["acc-2"],
            "决议列表必须只含成功账号"
        )
    }

    /// v2 index 读取失败不能沿用上一轮账号与 token decisions. 否则本轮没有
    /// Codex credentials 时, Scheduler 仍可能按旧账号合成或发布错误快照.
    private static func runInputIndexReadFailureClearsPreviousDecisions() async throws {
        final class ToggleIndexLoadStore: CredentialStore, @unchecked Sendable {
            let inner: InMemoryCredentialStore
            var failIndexLoad = false

            init(inner: InMemoryCredentialStore) {
                self.inner = inner
            }

            func saveCredential(
                _ value: String,
                forAccount account: String
            ) throws {
                try inner.saveCredential(value, forAccount: account)
            }

            func loadCredential(forAccount account: String) throws -> String? {
                if failIndexLoad,
                   account == CodexCredentialKeys.accountIndexV2 {
                    throw KeychainError.loadFailed(-1)
                }
                return try inner.loadCredential(forAccount: account)
            }

            func deleteCredential(forAccount account: String) throws {
                try inner.deleteCredential(forAccount: account)
            }
        }

        let memory = InMemoryCredentialStore()
        let writer = CodexCredentialStore(store: memory)
        try writer.saveRecord(CodexAccountRecord(
            accountID: "acc-1",
            email: "user@example.com",
            accessToken: "at",
            refreshToken: "rt",
            accessTokenExpiresAt: Date(timeIntervalSince1970: 1_752_000_000)
                .addingTimeInterval(3600),
            authorizationState: .connected,
            credentialOrigin: .Bruce,
            updatedAt: Date(timeIntervalSince1970: 1_752_000_000)
        ))
        let toggled = ToggleIndexLoadStore(inner: memory)
        let codexStore = CodexCredentialStore(store: toggled)
        let injector = StubCodexInjector(resolutions: ["acc-1": "short-at"])
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.codex),
            credentials: memory,
            codexInjector: injector,
            codexStore: codexStore
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        _ = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            provider.resolvedCodexAccountIDs() == ["acc-1"],
            "前置: 首轮应决议 acc-1"
        )

        toggled.failIndexLoad = true
        let failed = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            failed.credentials["codexQuotaAccounts"] == nil,
            "index 读取失败不得注入 Codex credentials"
        )
        try runnerExpect(
            provider.resolvedCodexAccountIDs().isEmpty
                && provider.codexTokenDecisions.isEmpty,
            "index 读取失败必须清空上一轮账号与 decisions"
        )
    }

    /// 注入内容只含账号键、脱敏 display_name 和 access_token;
    /// 不含 refresh_token、id_token、完整邮箱.
    private static func runInputCodexInjectsOnlyShortLivedAccessToken() async throws {
        let (codexStore, memory) = try makeCodexStore(accounts: [
            "acc-1": "user@example.com",
        ])
        let injector = StubCodexInjector(resolutions: [
            "acc-1": "fresh-access",
        ])
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.codex),
            credentials: memory,
            codexInjector: injector,
            codexStore: codexStore
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        guard case .object(let quotaAccounts)? = input.credentials["codexQuotaAccounts"],
              case .object(let account)? = quotaAccounts["acc-1"] else {
            throw RunnerTestFailure.expectation("codexQuotaAccounts 注入缺失")
        }
        let serialized = input.credentials["codexQuotaAccounts"]
        let text = serialized.map(String.init(describing:)) ?? ""
        try runnerExpect(
            !text.contains("refresh_token") && !text.contains("rt"),
            "注入不得包含 refresh token"
        )
        try runnerExpect(
            !text.contains("id_token") && !text.contains("id-token"),
            "注入不得包含 id token"
        )
        try runnerExpect(
            !text.contains("user@example.com"),
            "注入不得包含完整邮箱"
        )
        try runnerExpect(
            account["display_name"] != nil && account["access_token"] != nil,
            "账号条目必须只含 display_name 和 access_token"
        )
    }

    /// 旧库迁移完成前 (任务 11 gate): 不注入 Codex quota 账号,
    /// 其他 provider 与本地能力不受影响; 迁移完成后恢复注入.
    private static func runInputCodexGatedUntilMigrationCompleted() async throws {
        let (codexStore, memory) = try makeCodexStore(accounts: [
            "acc-1": "user@example.com",
        ])
        let injector = StubCodexInjector(resolutions: [
            "acc-1": "fresh-access",
        ])
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.codex),
            credentials: memory,
            codexInjector: injector,
            codexStore: codexStore
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 迁移未完成: 无 Codex 注入, 但 externalQuotas 与本地能力保留
        provider.setCodexMigrationResult(.failed)
        let gated = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            gated.credentials["codexQuotaAccounts"] == nil,
            "迁移未完成时不得注入 Codex quota 账号"
        )
        try runnerExpect(
            capabilityStrings(gated).contains("localSessions"),
            "迁移未完成不得阻断本地会话能力"
        )

        // 迁移完成: 恢复注入
        provider.setCodexMigrationResult(.migrated(accountCount: 1))
        let opened = try await provider.runInput(for: .agentUsage)
        guard case .object(let quotaAccounts)? = opened.credentials["codexQuotaAccounts"],
              case .object(let account)? = quotaAccounts["acc-1"] else {
            throw RunnerTestFailure.expectation("迁移完成后必须恢复 Codex 注入")
        }
        try runnerExpect(
            account["access_token"] == .string("fresh-access"),
            "迁移后注入的 access token 不符"
        )
        try runnerExpect(
            provider.resolvedCodexAccountIDs() == ["acc-1"],
            "迁移后决议账号列表不符"
        )
    }

    /// Codex rotation update 被明确拒绝, 不写回 Keychain.
    private static func runInputRejectsCodexRotationUpdates() throws {        let credentials = InMemoryCredentialStore()
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: [:],
            credentials: credentials
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        provider.apply(credentialUpdates: [
            .object([
                "provider": .string("codex"),
                "kind": .string("oauthTokens"),
                "operation": .string("replace"),
                "accountId": .string("acc-1"),
                "credentials": .object([
                    "refresh_token": .string("rotated-rt"),
                    "access_token": .string("rotated-at"),
                ]),
            ]),
        ])
        let stored = try? credentials.loadCredential(
            forAccount: SubscriptionCredentialAccount.codexAccounts
        )
        try runnerExpect(
            stored == nil,
            "Codex rotation 不得写回 Keychain"
        )
    }

    /// provider enabled 但 Keychain 凭证缺失: 不授予 externalQuotas.
    private static func runInputDeniesQuotasWhenCredentialMissing() async throws {
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.deepseek),
            credentials: InMemoryCredentialStore()
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            !capabilityStrings(input).contains("externalQuotas"),
            "凭证缺失时不得授予 externalQuotas"
        )
        try runnerExpect(
            input.credentials.isEmpty,
            "凭证缺失时不得装配注入键"
        )
    }

    /// Keychain 里凭证 JSON 损坏: fail-closed, 不授予也不注入.
    private static func runInputDeniesQuotasWhenCredentialCorrupted() async throws {
        let credentials = InMemoryCredentialStore()
        try credentials.saveCredential(
            "not-json-at-all",
            forAccount: SubscriptionCredentialAccount.opencodeGoOAuth
        )
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: enabledProvider(.opencodeGo),
            credentials: credentials
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            !capabilityStrings(input).contains("externalQuotas"),
            "凭证 JSON 损坏时不得授予 externalQuotas"
        )
        try runnerExpect(
            input.credentials.isEmpty,
            "凭证 JSON 损坏时不得装配注入键"
        )
    }

    /// 凭证存在但 provider 未 enabled: 不授予不注入.
    private static func runInputDeniesQuotasWhenProviderDisabled() async throws {
        let credentials = InMemoryCredentialStore()
        try credentials.saveCredential(
            "sk-fixture",
            forAccount: SubscriptionCredentialAccount.deepseekAPIKey
        )
        let providers = [
            SubscriptionProviderID.deepseek.rawValue:
                SubscriptionProviderConfiguration(enabled: false),
        ]
        let (provider, tempDir) = try makeRunInputProvider(
            consentVersion: 1,
            providers: providers,
            credentials: credentials
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let input = try await provider.runInput(for: .agentUsage)
        try runnerExpect(
            !capabilityStrings(input).contains("externalQuotas"),
            "provider 未 enabled 时不得授予 externalQuotas"
        )
        try runnerExpect(
            input.credentials.isEmpty,
            "provider 未 enabled 时不得装配注入键"
        )
    }

    // MARK: - 任务 5: 批量 token 决议

    /// 8 个账号的实测最大并发量为 4 (任务 5 验收).
    private static func codexBatchResolverMaxConcurrencyIs4() async throws {
        let resolver = CodexTokenBatchResolver()
        let accounts = (0..<8).map { i in
            CodexTokenBatchResolver.Descriptor(
                index: i, accountID: "acc-\(i)", displayName: "Codex · u\(i)"
            )
        }
        // 用 actor 记录当前并发数和峰值
        actor ConcurrencyTracker {
            var current = 0
            var peak = 0
            func enter() { current += 1; if current > peak { peak = current } }
            func leave() { current -= 1 }
            func getPeak() -> Int { peak }
        }
        let tracker = ConcurrencyTracker()
        let decisions = await resolver.resolve(accounts: accounts) { _ in
            await tracker.enter()
            try? await Task.sleep(nanoseconds: 5_000_000)
            await tracker.leave()
            return .available(
                accessToken: "at", expiresAt: Date(timeIntervalSince1970: 1_752_000_000)
            )
        }
        let peak = await tracker.getPeak()
        try runnerExpect(
            peak <= 4,
            "并发峰值不得超过 4, got \(peak)"
        )
        try runnerExpect(
            decisions.count == 8,
            "决议结果数必须等于账号数: \(decisions.count)"
        )
    }

    /// 任意完成顺序下输出顺序保持稳定 (按 index 排序, 任务 5 验收).
    private static func codexBatchResolverOutputOrderStable() async throws {
        let resolver = CodexTokenBatchResolver()
        let accounts = (0..<6).map { i in
            CodexTokenBatchResolver.Descriptor(
                index: i, accountID: "acc-\(i)", displayName: "Codex · u\(i)"
            )
        }
        // 让偶数 index 账号延迟更久, 模拟乱序完成
        let decisions = await resolver.resolve(accounts: accounts) { accountID in
            let idx = Int(accountID.split(separator: "-").last.map(String.init) ?? "0") ?? 0
            if idx % 2 == 0 {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            return .available(
                accessToken: "at-\(idx)",
                expiresAt: Date(timeIntervalSince1970: 1_752_000_000)
            )
        }
        // 输出必须按 index 0..5 排序, 不受完成顺序影响
        for (position, decision) in decisions.enumerated() {
            try runnerExpect(
                decision.index == position,
                "输出顺序必须按 index 排序: position \(position) got index \(decision.index)"
            )
            try runnerExpect(
                decision.accountID == "acc-\(position)",
                "账号 ID 顺序不符: \(decision.accountID)"
            )
        }
    }

    // MARK: - T52: 宿主启动防 TZ 污染与 CollectorRunInput 动态时区跟踪

    private static func readEnv(_ key: String) -> String? {
        guard let pointer = getenv(key) else { return nil }
        return String(cString: pointer)
    }

    private static func restoreEnv(_ key: String, value: String?) {
        if let value {
            setenv(key, value, 1)
        } else {
            unsetenv(key)
        }
    }

    private static func resetSystemTimezoneCaches() {
        tzset()
        CFTimeZoneResetSystem()
        NSTimeZone.resetSystemTimeZone()
    }

    /// 将 `/etc/localtime` 解析出的原始 IANA 标识按 Foundation 口径规范化（例如 macOS 上 `UTC` -> `GMT`），
    /// 避免在 UTC 宿主（如 GitHub Actions macOS Runner）上与 `TimeZone.autoupdatingCurrent.identifier` 产生别名差异（C285）。
    private static func canonicalSystemTimezoneIdentifier(
        for rawIdentifier: String
    ) -> String {
        TimeZone(identifier: rawIdentifier)?.identifier ?? rawIdentifier
    }

    private static func resolveBaselineSystemTimezone() -> (
        rawLocaltime: String?,
        canonical: String
    ) {
        let raw = HostTimezoneGuard.systemLocaltimeIANAIdentifier()
        let canonical = raw.map(canonicalSystemTimezoneIdentifier(for:))
            ?? TimeZone.autoupdatingCurrent.identifier
        return (raw, canonical)
    }

    private static func pollutedTimezoneDifferentFrom(
        _ systemIdentifier: String,
        at sampleDate: Date
    ) -> String {
        let candidate = TimeZone(identifier: "America/New_York")!
        let systemTZ = TimeZone(identifier: systemIdentifier)
        if systemIdentifier == candidate.identifier
            || systemTZ?.secondsFromGMT(for: sampleDate) == candidate.secondsFromGMT(for: sampleDate) {
            return "Asia/Taipei"
        }
        return "America/New_York"
    }

    private static func hostTimezoneGuardSanitizesPollutedTZAndRestoresSystemTimezone() async throws {
        let originalTZ = readEnv(HostTimezoneGuard.tzEnvironmentKey)
        let originalAllow = readEnv(HostTimezoneGuard.allowOverrideEnvironmentKey)
        defer {
            restoreEnv(HostTimezoneGuard.tzEnvironmentKey, value: originalTZ)
            restoreEnv(HostTimezoneGuard.allowOverrideEnvironmentKey, value: originalAllow)
            resetSystemTimezoneCaches()
        }

        // 0. 回归防线 (C285): 验证 Foundation 对 UTC -> GMT 的规范化口径，防止在 UTC 宿主上误判。
        try runnerExpect(
            canonicalSystemTimezoneIdentifier(for: "UTC") == "GMT"
                && TimeZone(identifier: "UTC") == TimeZone(identifier: "GMT"),
            "UTC 标识必须按 Foundation 口径规范化为 GMT 且与 GMT 等价"
        )
        try runnerExpect(
            canonicalSystemTimezoneIdentifier(for: "Asia/Taipei") == "Asia/Taipei",
            "非别名 IANA 时区标识必须保持原样"
        )

        // 1. 未设置 TZ 时无副作用、不记录诊断。
        unsetenv(HostTimezoneGuard.tzEnvironmentKey)
        unsetenv(HostTimezoneGuard.allowOverrideEnvironmentKey)
        resetSystemTimezoneCaches()
        let baseline = resolveBaselineSystemTimezone()
        let baselineSystemTZ = baseline.canonical
        var idleMessages: [String] = []
        let notSetOutcome = HostTimezoneGuard.sanitizeProcessEnvironment {
            idleMessages.append($0)
        }
        try runnerExpect(
            notSetOutcome == .notSet,
            "未设置 TZ 时必须返回 .notSet, got \(notSetOutcome)"
        )
        try runnerExpect(idleMessages.isEmpty, "未设置 TZ 时不得产出诊断日志")
        try runnerExpect(readEnv(HostTimezoneGuard.tzEnvironmentKey) == nil, "TZ 应保持未设置")

        // 2. 携带污染 TZ 且未设 BRUCE_ALLOW_TZ_OVERRIDE=1：先确认污染已生效（含静态 Formatters）。
        let sampleDate = Date(timeIntervalSince1970: 1_798_119_000) // 2026-12-24T13:30:00Z
        let sampleMillis = Int64(sampleDate.timeIntervalSince1970 * 1000)
        let pollutedTZ = pollutedTimezoneDifferentFrom(baselineSystemTZ, at: sampleDate)
        setenv(HostTimezoneGuard.tzEnvironmentKey, pollutedTZ, 1)
        unsetenv(HostTimezoneGuard.allowOverrideEnvironmentKey)
        resetSystemTimezoneCaches()
        try runnerExpect(
            TimeZone.current.identifier == pollutedTZ,
            "前置条件：污染 TZ (\(pollutedTZ)) 应先劫持 TimeZone.current, got \(TimeZone.current.identifier)"
        )
        try runnerExpect(
            TimeZone.autoupdatingCurrent.identifier == pollutedTZ,
            "前置条件：污染 TZ 应先劫持 TimeZone.autoupdatingCurrent"
        )
        // 故意在污染状态下先触发静态 RequestLogFormat，验证净化后仍随系统时区同步。
        let pollutedFormatted = RequestLogFormat.dateTime(sampleMillis)

        var capturedDiagnostics: [String] = []
        let outcome = HostTimezoneGuard.sanitizeProcessEnvironment {
            capturedDiagnostics.append($0)
        }
        try runnerExpect(
            readEnv(HostTimezoneGuard.tzEnvironmentKey) == nil,
            "净化后 getenv(\"TZ\") 必须为 nil"
        )
        try runnerExpect(
            outcome == .sanitized(
                originalTZ: pollutedTZ,
                restoredTimeZoneIdentifier: baselineSystemTZ
            ),
            "净化结果应恢复系统时区 \(baselineSystemTZ), got \(outcome)"
        )
        try runnerExpect(
            TimeZone.current.identifier == baselineSystemTZ,
            "净化后 TimeZone.current 必须恢复为 \(baselineSystemTZ), got \(TimeZone.current.identifier)"
        )
        if let rawLocaltime = baseline.rawLocaltime {
            try runnerExpect(
                TimeZone(identifier: rawLocaltime) == TimeZone.current,
                "净化后系统时区必须与 /etc/localtime (\(rawLocaltime)) 等价, got \(TimeZone.current.identifier)"
            )
        }
        try runnerExpect(
            TimeZone.autoupdatingCurrent.identifier == baselineSystemTZ,
            "净化后 TimeZone.autoupdatingCurrent 必须恢复为 \(baselineSystemTZ), got \(TimeZone.autoupdatingCurrent.identifier)"
        )
        try runnerExpect(
            Calendar.current.timeZone.identifier == baselineSystemTZ,
            "净化后 Calendar.current 必须恢复为 \(baselineSystemTZ), got \(Calendar.current.timeZone.identifier)"
        )
        try runnerExpect(
            capturedDiagnostics.count == 1
                && capturedDiagnostics[0].contains(pollutedTZ)
                && capturedDiagnostics[0].contains(baselineSystemTZ),
            "必须以非阻断诊断记录被拦截的原始 TZ 与恢复时区, got \(capturedDiagnostics)"
        )

        // 净化后 RequestLogModels 今日范围起点与 RequestLogFormat UI 格式器均对齐系统时区。
        var expectedCalendar = Calendar(identifier: .gregorian)
        expectedCalendar.timeZone = TimeZone(identifier: baselineSystemTZ)!
        let expectedStartOfDay = expectedCalendar.startOfDay(for: sampleDate)
        try runnerExpect(
            RequestLogRange.today.startDate(now: sampleDate) == expectedStartOfDay,
            "净化后 RequestLogRange.today.startDate 必须对齐系统时区起点"
        )
        let expectedFormatter = DateFormatter()
        expectedFormatter.locale = Locale(identifier: "en_US_POSIX")
        expectedFormatter.timeZone = TimeZone(identifier: baselineSystemTZ)!
        expectedFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let expectedDateTime = expectedFormatter.string(from: sampleDate)
        let restoredFormatted = RequestLogFormat.dateTime(sampleMillis)
        try runnerExpect(
            restoredFormatted == expectedDateTime && restoredFormatted != pollutedFormatted,
            "净化后 RequestLogFormat 必须按系统时区格式化 (\(expectedDateTime)), got \(restoredFormatted)"
        )

        // 3. 空串 TZ="" 或 BRUCE_ALLOW_TZ_OVERRIDE=0 同样必须被净化。
        setenv(HostTimezoneGuard.tzEnvironmentKey, "", 1)
        setenv(HostTimezoneGuard.allowOverrideEnvironmentKey, "0", 1)
        resetSystemTimezoneCaches()
        let emptyOutcome = HostTimezoneGuard.sanitizeProcessEnvironment { _ in }
        try runnerExpect(
            emptyOutcome == .sanitized(
                originalTZ: "",
                restoredTimeZoneIdentifier: baselineSystemTZ
            ) && readEnv(HostTimezoneGuard.tzEnvironmentKey) == nil,
            "空串 TZ 且开关非 1 时必须净化恢复系统时区, got \(emptyOutcome)"
        )
    }

    private static func hostTimezoneGuardPreservesTZWhenOverrideEnabled() async throws {
        let originalTZ = readEnv(HostTimezoneGuard.tzEnvironmentKey)
        let originalAllow = readEnv(HostTimezoneGuard.allowOverrideEnvironmentKey)
        defer {
            restoreEnv(HostTimezoneGuard.tzEnvironmentKey, value: originalTZ)
            restoreEnv(HostTimezoneGuard.allowOverrideEnvironmentKey, value: originalAllow)
            resetSystemTimezoneCaches()
        }

        unsetenv(HostTimezoneGuard.tzEnvironmentKey)
        unsetenv(HostTimezoneGuard.allowOverrideEnvironmentKey)
        resetSystemTimezoneCaches()
        let systemTZ = resolveBaselineSystemTimezone().canonical
        let overrideTZ = pollutedTimezoneDifferentFrom(
            systemTZ,
            at: Date(timeIntervalSince1970: 1_798_119_000)
        )

        setenv(HostTimezoneGuard.tzEnvironmentKey, overrideTZ, 1)
        setenv(
            HostTimezoneGuard.allowOverrideEnvironmentKey,
            HostTimezoneGuard.allowOverrideEnabledValue,
            1
        )
        resetSystemTimezoneCaches()

        var logged: [String] = []
        let outcome = HostTimezoneGuard.sanitizeProcessEnvironment { logged.append($0) }
        try runnerExpect(
            outcome == .preservedByOverride(originalTZ: overrideTZ),
            "BRUCE_ALLOW_TZ_OVERRIDE=1 时必须放行保留 TZ, got \(outcome)"
        )
        try runnerExpect(
            readEnv(HostTimezoneGuard.tzEnvironmentKey) == overrideTZ,
            "放行后环境变量 TZ 必须保留为 \(overrideTZ)"
        )
        try runnerExpect(
            TimeZone.current.identifier == overrideTZ
                && TimeZone.autoupdatingCurrent.identifier == overrideTZ,
            "放行后进程时区必须保留覆盖值 \(overrideTZ)"
        )
        try runnerExpect(logged.isEmpty, "放行时不触发拦截诊断")
    }

    private static func runInputTracksDynamicTimeZoneAndSyncsNowOffset() async throws {
        // 1. 注入可切换的时区提供器：同一 provider 实例在两次调用间同步更新 timezone 与 now 偏移。
        final class MutableTimeZoneBox: @unchecked Sendable {
            var current: TimeZone
            init(_ initial: TimeZone) { self.current = initial }
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-tz-runinput-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try OnboardingConfigurationStore(configDirectory: tempDir)
        try store.save(OnboardingConfiguration(consentVersion: 1, keychainAccessConfigured: true))
        let fixedInstant = Date(timeIntervalSince1970: 1_798_119_000) // 2026-12-24T13:30:00Z
        let box = MutableTimeZoneBox(TimeZone(identifier: "Asia/Taipei")!)
        let injectedProvider = OnboardingRunInputProvider(
            configStore: store,
            credentialStore: InMemoryCredentialStore(),
            timeZoneProvider: { box.current },
            nowProvider: { fixedInstant }
        )

        let taipeiInput = try await injectedProvider.runInput(for: .agentUsage)
        try runnerExpect(
            taipeiInput.context["timezone"] == .string("Asia/Taipei"),
            "首次应输出 Asia/Taipei, got \(String(describing: taipeiInput.context["timezone"]))"
        )
        try runnerExpect(
            taipeiInput.context["now"] == .string("2026-12-24T21:30:00.000+08:00"),
            "台北 now 偏移应为 +08:00, got \(String(describing: taipeiInput.context["now"]))"
        )

        // 切换时区而不重建 provider：下一轮立即可见新时区与对应偏移。
        box.current = TimeZone(identifier: "America/New_York")!
        let nyInput = try await injectedProvider.runInput(for: .agentUsage)
        try runnerExpect(
            nyInput.context["timezone"] == .string("America/New_York"),
            "切换后应输出 America/New_York, got \(String(describing: nyInput.context["timezone"]))"
        )
        try runnerExpect(
            nyInput.context["now"] == .string("2026-12-24T08:30:00.000-05:00"),
            "纽约 now 偏移应同步切换为 -05:00, got \(String(describing: nyInput.context["now"]))"
        )

        // 2. 默认构造（绑定 TimeZone.autoupdatingCurrent）在系统时区变化后同步更新。
        let originalTZ = readEnv(HostTimezoneGuard.tzEnvironmentKey)
        let originalAllow = readEnv(HostTimezoneGuard.allowOverrideEnvironmentKey)
        defer {
            restoreEnv(HostTimezoneGuard.tzEnvironmentKey, value: originalTZ)
            restoreEnv(HostTimezoneGuard.allowOverrideEnvironmentKey, value: originalAllow)
            resetSystemTimezoneCaches()
        }
        let defaultProvider = OnboardingRunInputProvider(
            configStore: store,
            credentialStore: InMemoryCredentialStore(),
            nowProvider: { fixedInstant }
        )
        setenv(HostTimezoneGuard.tzEnvironmentKey, "Asia/Taipei", 1)
        setenv(
            HostTimezoneGuard.allowOverrideEnvironmentKey,
            HostTimezoneGuard.allowOverrideEnabledValue,
            1
        )
        resetSystemTimezoneCaches()
        let firstDefault = try await defaultProvider.runInput(for: .agentUsage)
        try runnerExpect(
            firstDefault.context["timezone"] == .string("Asia/Taipei")
                && firstDefault.context["now"] == .string("2026-12-24T21:30:00.000+08:00"),
            "默认 provider 首轮应跟随 autoupdatingCurrent (Asia/Taipei)"
        )

        setenv(HostTimezoneGuard.tzEnvironmentKey, "America/New_York", 1)
        resetSystemTimezoneCaches()
        let secondDefault = try await defaultProvider.runInput(for: .agentUsage)
        try runnerExpect(
            secondDefault.context["timezone"] == .string("America/New_York")
                && secondDefault.context["now"] == .string("2026-12-24T08:30:00.000-05:00"),
            "默认 provider 次轮应随 autoupdatingCurrent 切换至 America/New_York, got \(secondDefault.context)"
        )
    }
}
