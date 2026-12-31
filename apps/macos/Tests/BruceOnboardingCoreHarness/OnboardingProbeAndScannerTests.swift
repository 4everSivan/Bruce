import Foundation
import LocalAuthentication
import Security
@testable import BruceOnboardingCore

// MARK: - AsyncProcessProbe / SQLite / Keychain / Scanner

extension BruceOnboardingCoreHarness {
    // MARK: - AsyncProcessProbe

    static func probeSuccessCapturesOutput() async throws {
        let probe = AsyncProcessProbe()
        let result = await probe.run(executablePath: "/bin/echo", arguments: ["hello"])
        guard case .success(let output) = result else {
            throw CoreTestFailure.expectation("echo should succeed, got \(result)")
        }
        try coreExpect(output == "hello", "output mismatch: \(output)")
        try coreExpect(result.firstLine == "hello", "firstLine mismatch")
    }

    static func probeLaunchFailedForMissingExecutable() async throws {
        let probe = AsyncProcessProbe()
        let result = await probe.run(
            executablePath: "/nonexistent/binary-\(UUID().uuidString)",
            arguments: []
        )
        try coreExpect(result == .launchFailed, "should be launchFailed, got \(result)")
    }

    static func probeNonZeroExitCapturesStderrSummary() async throws {
        let probe = AsyncProcessProbe()
        let result = await probe.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "echo database-is-locked-here >&2; exit 3"]
        )
        guard case .nonZeroExit(let code, let stderrSummary) = result else {
            throw CoreTestFailure.expectation("should be nonZeroExit, got \(result)")
        }
        try coreExpect(code == 3, "exit code mismatch: \(code)")
        try coreExpect(
            stderrSummary?.contains("database-is-locked-here") == true,
            "stderr summary missing: \(String(describing: stderrSummary))"
        )
    }

    /// 子进程忽略 SIGTERM, 验证宽限期后 SIGKILL 生效且不遗留等待.
    /// exec 使 sleep 替换 shell 成为直接子进程 (SIG_IGN 跨 exec 保留),
    /// 避免孤儿孙进程干扰验证.
    static func probeTimeoutForceKillsIgnoringSIGTERM() async throws {
        let probe = AsyncProcessProbe(timeout: 0.3, gracePeriod: 0.2)
        let start = Date()
        let result = await probe.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "trap '' TERM; exec sleep 60"]
        )
        let elapsed = Date().timeIntervalSince(start)
        try coreExpect(result == .timedOut, "should be timedOut, got \(result)")
        try coreExpect(
            elapsed < 5,
            "force kill should finish fast, took \(elapsed)s"
        )
    }

    /// C255 回归: 超时后等待 SIGTERM 宽限期时执行分支已被取消, `try? await Task.sleep`
    /// 会零挂起立即返回, 旧实现因此在整个宽限期内空转占满一个核。宽限期 1s 内
    /// 本进程 CPU 时间必须远低于墙钟时间。
    static func probeForceKillGraceWaitDoesNotBusySpin() async throws {
        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
            let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
            return user + system
        }
        let probe = AsyncProcessProbe(timeout: 0.2, gracePeriod: 1.0)
        let cpuBefore = cpuSeconds()
        let start = Date()
        let result = await probe.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "trap '' TERM; exec sleep 60"]
        )
        let elapsed = Date().timeIntervalSince(start)
        let cpu = cpuSeconds() - cpuBefore
        try coreExpect(result == .timedOut, "should be timedOut, got \(result)")
        try coreExpect(elapsed >= 1.0, "前置: 应等满 SIGTERM 宽限期再 SIGKILL, took \(elapsed)s")
        try coreExpect(
            cpu < 0.4,
            "宽限期等待不得空转: \(String(format: "%.2f", elapsed))s 墙钟内耗 CPU \(String(format: "%.2f", cpu))s"
        )
    }

    static func probeCallerCancellationTerminatesProcess() async throws {
        let probe = AsyncProcessProbe(timeout: 30, gracePeriod: 0.2)
        let task = Task {
            await probe.run(executablePath: "/bin/sleep", arguments: ["60"])
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        let start = Date()
        task.cancel()
        let result = await task.value
        let elapsed = Date().timeIntervalSince(start)
        try coreExpect(result == .cancelled, "should be cancelled, got \(result)")
        try coreExpect(elapsed < 5, "cancel cleanup should be fast, took \(elapsed)s")
    }

    /// 输出远超管道缓冲区 (200KB > 64KB) 且超过上限:
    /// 验证读取期间强制截断, 且持续排空不阻塞子进程.
    static func probeOutputCapTruncatesAndDrains() async throws {
        let cap = 1_024
        let probe = AsyncProcessProbe(timeout: 10, maxOutputBytes: cap)
        let start = Date()
        let result = await probe.run(
            executablePath: "/bin/sh",
            arguments: ["-c", "yes X | head -c 200000"]
        )
        let elapsed = Date().timeIntervalSince(start)
        guard case .success(let output) = result else {
            throw CoreTestFailure.expectation("should succeed, got \(result)")
        }
        try coreExpect(
            output.utf8.count <= cap,
            "output should be capped at \(cap), got \(output.utf8.count)"
        )
        try coreExpect(
            elapsed < 8,
            "large output should not block the child, took \(elapsed)s"
        )
    }

    static func makeTempDir(_ label: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-\(label)-\(UUID().uuidString)")
    }

    // MARK: - Keychain (独立测试 service, 不触碰正式凭证)

    static let keychainTestService = "com.bruce.dashboard.credentials.harness"

    /// 自动访问必须在触碰 Security API 之前被策略拦截, 避免启动时弹出密码框.
    static func keychainAutomaticAccessRequiresConfiguration() throws {
        let controller = KeychainAccessController()
        let store = KeychainCredentialStore(
            service: keychainTestService,
            accessController: controller
        )

        do {
            _ = try store.loadCredential(
                forAccount: "automatic-(UUID().uuidString)",
                intent: .automatic
            )
            throw CoreTestFailure.expectation(
                "未配置钥匙串时自动读取不得触碰 Keychain"
            )
        } catch KeychainError.notConfigured(.bruceStore) {
            // expected
        }
    }

    /// 自动 mutation 不得携带只对 SecItemCopyMatching 有效的 UISkip;
    /// 用户主动配置则复用同一个 LAContext, 让多个 legacy item 共享一次认证.
    static func keychainAuthenticationQueryPolicies() throws {
        try coreExpect(
            KeychainCredentialStore.defaultService
                != KeychainCredentialStore.legacyService,
            "current credentials must not reuse the legacy login-Keychain service"
        )
        let setupContext = LAContext()
        let legacyListQuery = KeychainCredentialStore.legacyListQuery(
            context: setupContext
        )
        try coreExpect(
            String(describing: legacyListQuery[kSecMatchLimit as String]!)
                == String(describing: kSecMatchLimitAll),
            "legacy setup must enumerate all item attributes"
        )
        try coreExpect(
            legacyListQuery[kSecReturnData as String] == nil,
            "legacy item enumeration must not request all item data at once"
        )
        let legacyDataQuery = KeychainCredentialStore.legacyDataQuery(
            account: "data-test",
            context: setupContext
        )
        try coreExpect(
            String(describing: legacyDataQuery[kSecMatchLimit as String]!)
                == String(describing: kSecMatchLimitOne)
                && legacyDataQuery[kSecReturnData as String] as? Bool == true,
            "legacy setup must read data one account at a time"
        )
        let storageQuery = KeychainCredentialStore.currentQuery(
            service: keychainTestService,
            account: "storage-test"
        )
        try coreExpect(
            storageQuery[kSecAttrService as String] as? String
                == keychainTestService,
            "current credentials must use the current service"
        )

        var readQuery: [String: Any] = [:]
        KeychainCredentialStore.applyAuthenticationPolicy(
            to: &readQuery,
            intent: .automatic,
            operation: .copyMatching
        )
        try coreExpect(
            String(describing: readQuery[kSecUseAuthenticationUI as String]!)
                == String(describing: kSecUseAuthenticationUISkip),
            "automatic copy must skip items that need UI"
        )

        var mutationQuery: [String: Any] = [:]
        KeychainCredentialStore.applyAuthenticationPolicy(
            to: &mutationQuery,
            intent: .automatic,
            operation: .mutation
        )
        try coreExpect(
            mutationQuery[kSecUseAuthenticationUI as String] == nil,
            "automatic mutation must not pass copy-only UISkip"
        )

        let context = LAContext()
        var interactiveQuery: [String: Any] = [:]
        KeychainCredentialStore.applyAuthenticationPolicy(
            to: &interactiveQuery,
            intent: .userInitiated,
            operation: .copyMatching,
            context: context
        )
        try coreExpect(
            interactiveQuery[kSecUseAuthenticationUI as String] == nil,
            "interactive copy must not skip authentication UI"
        )
        try coreExpect(
            (interactiveQuery[kSecUseAuthenticationContext as String] as? LAContext)
                === context,
            "interactive setup must reuse its authentication context"
        )

        interactiveQuery.removeAll(keepingCapacity: true)
        KeychainCredentialStore.applyAuthenticationPolicy(
            to: &interactiveQuery,
            intent: .userInitiated,
            operation: .mutation,
            context: context
        )
        try coreExpect(
            (interactiveQuery[kSecUseAuthenticationContext as String] as? LAContext)
                === context,
            "interactive setup must reuse its authentication context"
        )
    }

    /// 验证 update 优先语义: 预置旧值后 saveCredential 是就地更新而非先删后加,
    /// 任何时刻凭证不丢失; 测试结束清理测试项.
    static func keychainUpdatePreservesAndOverwrites() throws {
        let accessController = KeychainAccessController(
            policy: KeychainAccessPolicy(
                configuration: KeychainAccessConfiguration(
                    bruceStoreConfigured: true
                )
            )
        )
        let store = KeychainCredentialStore(
            service: keychainTestService,
            accessController: accessController
        )
        let account = "harness-\(UUID().uuidString)"
        defer { try? store.deleteCredential(forAccount: account) }

        try store.saveCredential("old-value", forAccount: account)
        let first = try store.loadCredential(forAccount: account)
        try coreExpect(first == "old-value", "initial save failed")

        // 再次保存必须是更新语义: 新值可读, 且过程中不经过"已删除"窗口
        try store.saveCredential("new-value", forAccount: account)
        let updated = try store.loadCredential(forAccount: account)
        try coreExpect(
            updated == "new-value",
            "update should overwrite, got \(String(describing: updated))"
        )

        try store.deleteCredential(forAccount: account)
        let deleted = try store.loadCredential(forAccount: account)
        try coreExpect(deleted == nil, "delete should remove the item")
    }

    // MARK: - LocalDependencyScanner (全部注入临时路径)

    /// 构造可执行的假脚本并返回路径.
    static func makeExecutableScript(
        in dir: URL, name: String, body: String
    ) throws -> String {
        let url = dir.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body + "\n").write(
            to: url, atomically: true, encoding: .utf8
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: url.path
        )
        return url.path
    }

    static func scannerFindsSessions() async throws {
        let tempDir = makeTempDir("scanner-ok")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sessionDir = tempDir.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)

        let paths = LocalDependencyScanPaths(
            sessionDirectories: [
                .init(displayName: "Kimi Code CLI", url: sessionDir),
                .init(displayName: "Claude Code",
                      url: tempDir.appendingPathComponent("absent")),
            ]
        )
        let scanner = LocalDependencyScanner(paths: paths)
        let probes = await scanner.scan()

        let sessions = probes.filter { $0.kind == .sessionDirectory }
        try coreExpect(sessions.count == 2, "should have 2 session probes")
        try coreExpect(
            sessions.first { $0.detail == "Kimi Code CLI" }?.status == .available,
            "Kimi session dir should be available"
        )
        try coreExpect(
            sessions.first { $0.detail == "Claude Code" }?.status == .missing,
            "Claude session dir should be missing"
        )
    }

    static func standardPathsIncludePiSessions() throws {
        let home = URL(fileURLWithPath: "/Users/example")
        let paths = LocalDependencyScanPaths.standard(home: home)
        let pi = paths.sessionDirectories.first { $0.displayName == "Pi" }
        try coreExpect(pi != nil, "standard paths 应包含 Pi 会话目录")
        try coreExpect(
            pi?.url.path == "/Users/example/.pi/agent/sessions",
            "Pi 会话目录 URL 错误: \(String(describing: pi?.url))"
        )
    }

    static func standardPathsIncludeZcodeDatabase() throws {
        let home = URL(fileURLWithPath: "/Users/example")
        let paths = LocalDependencyScanPaths.standard(home: home)
        let zcode = paths.sessionDirectories.first { $0.displayName == "ZCode" }
        try coreExpect(zcode != nil, "standard paths 应包含 ZCode 会话库")
        try coreExpect(
            zcode?.url.path == "/Users/example/.zcode/cli/db/db.sqlite",
            "ZCode 会话库 URL 错误: \(String(describing: zcode?.url))"
        )
    }

    static func standardPathsIncludeCodeBuddyProjects() throws {
        let home = URL(fileURLWithPath: "/Users/example")
        let paths = LocalDependencyScanPaths.standard(home: home)
        let codebuddy = paths.sessionDirectories.first { $0.displayName == "CodeBuddy" }
        try coreExpect(codebuddy != nil, "standard paths 应包含 CodeBuddy 会话目录")
        try coreExpect(
            codebuddy?.url.path == "/Users/example/.codebuddy/projects",
            "CodeBuddy 会话目录 URL 错误: \(String(describing: codebuddy?.url))"
        )
    }

    /// C189: DSH (DeepSeek Harness) 会话树是第 10 个 agent 用量来源。
    static func standardPathsIncludeDshSessions() throws {
        let home = URL(fileURLWithPath: "/Users/example")
        let paths = LocalDependencyScanPaths.standard(home: home)
        let dsh = paths.sessionDirectories.first { $0.displayName == "DSH" }
        try coreExpect(dsh != nil, "standard paths 应包含 DSH 会话目录")
        try coreExpect(
            dsh?.url.path == "/Users/example/.dsh/sessions",
            "DSH 会话目录 URL 错误: \(String(describing: dsh?.url))"
        )
    }

    /// Antigravity CLI / IDE 两个 brain 根都进入环境探测; 缺一个不影响另一个。
    static func standardPathsIncludeAntigravityBrains() throws {
        let home = URL(fileURLWithPath: "/Users/example")
        let paths = LocalDependencyScanPaths.standard(home: home)
        let cli = paths.sessionDirectories.first { $0.displayName == "Antigravity CLI" }
        let ide = paths.sessionDirectories.first { $0.displayName == "Antigravity IDE" }
        try coreExpect(cli != nil, "standard paths 应包含 Antigravity CLI brain")
        try coreExpect(ide != nil, "standard paths 应包含 Antigravity IDE brain")
        try coreExpect(
            cli?.url.path == "/Users/example/.gemini/antigravity-cli/brain",
            "Antigravity CLI brain URL 错误: \(String(describing: cli?.url))"
        )
        try coreExpect(
            ide?.url.path == "/Users/example/.gemini/antigravity/brain",
            "Antigravity IDE brain URL 错误: \(String(describing: ide?.url))"
        )
    }

}
