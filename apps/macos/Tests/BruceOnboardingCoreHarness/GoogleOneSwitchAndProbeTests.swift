import Foundation
@testable import BruceOnboardingCore

// MARK: - T63 Google One AI 2.40+ 统一会话探测与安全零弹窗钥匙串切号单测

private final class MockGoogleOneRunner: GoogleOneCommandRunning, @unchecked Sendable {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
        let stdinString: String?
    }

    private let lock = NSLock()
    private var slots: [String: String]
    private var calls: [Call] = []
    var agyHelpOutput: String
    /// 若设置，前 N 次写后读回返回旧值或空值以测试最多 2 次回读校验与失败保留 switch_incomplete。
    var corruptReadbacksRemaining: Int = 0
    var readbackAlwaysMismatches: Bool = false

    init(initialSlots: [String: String] = [:], agyHelpOutput: String = "Usage: agy login [--no-browser]") {
        self.slots = initialSlots
        self.agyHelpOutput = agyHelpOutput
    }

    func recordedCalls() -> [Call] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func run(
        executable: String,
        arguments: [String],
        stdin: Data?,
        timeout: TimeInterval
    ) -> GoogleOneCommandOutput? {
        lock.lock()
        defer { lock.unlock() }

        let stdinStr = stdin.flatMap { String(data: $0, encoding: .utf8) }
        calls.append(Call(executable: executable, arguments: arguments, stdinString: stdinStr))

        if executable == "agy", arguments == ["login", "--help"] {
            return GoogleOneCommandOutput(exitCode: 0, stdout: Data(agyHelpOutput.utf8))
        }

        if executable == "/usr/bin/security" {
            if arguments == ["-i"], let stdinStr {
                // 解析 add-generic-password -U -s "<svc>" -a "<acct>" -w "<secret>"
                if let svc = extractFlag("-s", from: stdinStr),
                   let secret = extractFlag("-w", from: stdinStr) {
                    slots[svc] = secret
                    return GoogleOneCommandOutput(exitCode: 0)
                }
                return GoogleOneCommandOutput(exitCode: 1)
            }
            if arguments.count == 4,
               arguments[0] == "find-generic-password",
               arguments[1] == "-s",
               arguments[3] == "-w" {
                let svc = arguments[2]
                if readbackAlwaysMismatches, calls.contains(where: { $0.arguments == ["-i"] }) {
                    let wrong = GoogleOneStoredCredential(
                        email: "wrong@example.com",
                        accessToken: "ya29.wrong",
                        refreshToken: "1//wrong-rt"
                    ).encodeGoKeyringSecret() ?? ""
                    return GoogleOneCommandOutput(exitCode: 0, stdout: Data(wrong.utf8))
                }
                if corruptReadbacksRemaining > 0, calls.contains(where: { $0.arguments == ["-i"] }) {
                    corruptReadbacksRemaining -= 1
                    return GoogleOneCommandOutput(exitCode: 44)
                }
                if let secret = slots[svc] {
                    return GoogleOneCommandOutput(exitCode: 0, stdout: Data(secret.utf8))
                }
                return GoogleOneCommandOutput(exitCode: 44)
            }
            if arguments.count == 3,
               arguments[0] == "find-generic-password",
               arguments[1] == "-s" {
                let svc = arguments[2]
                if slots[svc] != nil {
                    return GoogleOneCommandOutput(
                        exitCode: 0,
                        stdout: Data("\"acct\"<blob>=\"default\"\n".utf8)
                    )
                }
                return GoogleOneCommandOutput(exitCode: 44)
            }
        }
        return GoogleOneCommandOutput(exitCode: 1)
    }

    private func extractFlag(_ flag: String, from line: String) -> String? {
        guard let range = line.range(of: "\(flag) \"") else { return nil }
        var idx = range.upperBound
        var result = ""
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "\\" {
                let next = line.index(after: idx)
                if next < line.endIndex {
                    result.append(line[next])
                    idx = line.index(after: next)
                    continue
                }
            }
            if ch == "\"" {
                return result
            }
            result.append(ch)
            idx = line.index(after: idx)
        }
        return nil
    }
}

@MainActor
func googleOneUnifiedAndLegacyKeychainDecodeAndUnmanagedDetection() throws {
    let tempHome = FileManager.default.temporaryDirectory
        .appendingPathComponent("Bruce-google-one-probe-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
        at: tempHome.appendingPathComponent(".gemini"),
        withIntermediateDirectories: true
    )
    defer { try? FileManager.default.removeItem(at: tempHome) }

    // 创建 2.40+ 统一会话标记文件
    let markerURL = tempHome.appendingPathComponent(GoogleOneKeychainProbe.unifiedMarkerRelativePath)
    try Data("1".utf8).write(to: markerURL)

    let activeCred = GoogleOneStoredCredential(
        email: "sivan@gmail.com",
        accessToken: "ya29.active",
        refreshToken: "1//rt-active",
        expiryTimestamp: 1_900_000_000,
        projectID: "proj-1",
        unified: true
    )
    let encoded = try unwrapGoogleOne(activeCred.encodeGoKeyringSecret(), "encodeGoKeyringSecret 失败")
    try coreExpect(
        encoded.hasPrefix(GoogleOneStoredCredential.goKeyringBase64Prefix),
        "统一会话须采用 go-keyring-base64 前缀编码"
    )

    let runner = MockGoogleOneRunner(
        initialSlots: [GoogleOneStoredCredential.unifiedServiceName: encoded],
        agyHelpOutput: "Usage: agy login [--no-browser]"
    )
    let probe = GoogleOneKeychainProbe(homeURL: tempHome, commandRunner: runner)
    let result = probe.probeActiveLogin()
    try coreExpect(result.unifiedSessionMarkerExists, "须检测到 2.40+ 统一会话标记")
    try coreExpect(result.agySupportsNoBrowser, "含 --no-browser 时应判 agy >= 1.5.28")
    try coreExpect(result.activeEmail == "sivan@gmail.com", "须正确解码活跃邮箱")

    // 未收录账号发现与忽略过滤
    let unmanaged = GoogleOneKeychainProbe.detectUnmanagedAccount(
        probe: result,
        storedAccountIDs: [],
        ignoredEmails: []
    )
    try coreExpect(unmanaged?.email == "sivan@gmail.com", "未收录本机登录须返回供 S2 虚线卡渲染")
    try coreExpect(
        GoogleOneKeychainProbe.detectUnmanagedAccount(
            probe: result,
            storedAccountIDs: [activeCred.accountID],
            ignoredEmails: []
        ) == nil,
        "已收录账号不得重复显示未收录虚线卡"
    )
    try coreExpect(
        GoogleOneKeychainProbe.detectUnmanagedAccount(
            probe: result,
            storedAccountIDs: [],
            ignoredEmails: ["sivan@gmail.com"]
        ) == nil,
        "已忽略邮箱不得再显示未收录虚线卡"
    )

    // 旧版 agy 缺少 --no-browser
    runner.agyHelpOutput = "Usage: agy login [--headless]"
    try coreExpect(!probe.probeAgySupportsNoBrowser(), "缺 --no-browser 时必须阻断旧版 agy")
}

@MainActor
func googleOneSafeSwitchStashStdinZeroArgvLeakReadbackJetskiAndScopeCleanup() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("Bruce-google-one-switch-\(UUID().uuidString)")
    let tempHome = tempRoot.appendingPathComponent("home")
    let tempAppSupport = tempRoot.appendingPathComponent("app-support")
    try FileManager.default.createDirectory(
        at: tempHome.appendingPathComponent(".gemini"),
        withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: tempHome.appendingPathComponent("Library/Application Support/Antigravity"),
        withIntermediateDirectories: true
    )
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    // 标记 2.40+ 统一会话 + 仅预置 unified jetski 文件 (不创建 legacy 文件以验证「仅存在时同步」)
    try Data("1".utf8).write(
        to: tempHome.appendingPathComponent(GoogleOneKeychainProbe.unifiedMarkerRelativePath)
    )
    let jetskiUnifiedURL = tempHome.appendingPathComponent(".gemini/jetski-standalone-oauth-token-unified")
    let jetskiLegacyURL = tempHome.appendingPathComponent(".gemini/jetski-standalone-oauth-token")
    try Data("old-secret".utf8).write(to: jetskiUnifiedURL)

    let scopeCacheURL = tempHome.appendingPathComponent("Library/Application Support/Antigravity/credential-user-scope")
    try Data("cached-scope".utf8).write(to: scopeCacheURL)

    let unmanagedLive = GoogleOneStoredCredential(
        email: "unmanaged@gmail.com",
        accessToken: "ya29.unmanaged",
        refreshToken: "1//rt-unmanaged",
        unified: true
    )
    let targetCred = GoogleOneStoredCredential(
        email: "work@company.com",
        accessToken: "ya29.target-secret",
        refreshToken: "1//rt-target-secret",
        expiryTimestamp: 1_900_009_999,
        unified: true
    )

    let runner = MockGoogleOneRunner(
        initialSlots: [
            GoogleOneStoredCredential.unifiedServiceName: try unwrapGoogleOne(
                unmanagedLive.encodeGoKeyringSecret(), "encode unmanaged"
            )
        ]
    )
    // 模拟第 1 次回读未命中, 第 2 次回读命中
    runner.corruptReadbacksRemaining = 1

    let service = GoogleOneAccountSwitchService(
        homeURL: tempHome,
        appSupportURL: tempAppSupport,
        commandRunner: runner
    )
    let receipt = try await service.switchAccount(
        to: targetCred,
        knownStoredAccountIDs: [targetCred.accountID]
    )

    // 1. 校验回执与 2 次回读
    try coreExpect(receipt.activeEmail == "work@company.com", "活跃邮箱应切至目标账号")
    try coreExpect(receipt.readbackAttempts == 2, "第 1 次回读 miss 后应自动重试第 2 次并成功")
    try coreExpect(receipt.stashedPreviousEmail == "unmanaged@gmail.com", "未收录现役登录必须先暂存")
    try coreExpect(receipt.syncedJetskiFiles == ["jetski-standalone-oauth-token-unified"], "只应同步已存在的 jetski 文件")
    try coreExpect(!FileManager.default.fileExists(atPath: jetskiLegacyURL.path), "不存在的 jetski 文件不得凭空创建")
    try coreExpect(receipt.removedScopeCache && !FileManager.default.fileExists(atPath: scopeCacheURL.path), "须删除 credential-user-scope 缓存")

    // 2. 校验 agy-login-stash.json POSIX 0600 权限与内容
    let stashAttrs = try FileManager.default.attributesOfItem(atPath: service.stashFileURL.path)
    let stashPerms = (stashAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    try coreExpect(stashPerms == 0o600, "agy-login-stash.json 权限必须为 0600，实际 \(String(stashPerms, radix: 8))")
    let stashed = try JSONDecoder().decode([GoogleOneStoredCredential].self, from: Data(contentsOf: service.stashFileURL))
    try coreExpect(stashed.first?.email == "unmanaged@gmail.com", "暂存文件必须保留原未收录凭据")

    // 3. 校验 /usr/bin/security -i 仅经 stdin 传递凭据, argv 零凭据泄露
    let writeCalls = runner.recordedCalls().filter { $0.executable == "/usr/bin/security" && $0.arguments == ["-i"] }
    try coreExpect(writeCalls.count == 1, "应通过 /usr/bin/security -i 写入一次")
    for call in runner.recordedCalls() {
        let joinedArgv = call.arguments.joined(separator: " ")
        try coreExpect(!joinedArgv.contains("ya29.target-secret"), "access_token 严禁进入 argv")
        try coreExpect(!joinedArgv.contains("1//rt-target-secret"), "refresh_token 严禁进入 argv")
    }
    try coreExpect(
        writeCalls[0].stdinString?.contains("add-generic-password -U -s \"gemini:antigravity-unified\"") == true,
        "stdin 应包含 add-generic-password -U 与统一会话 service 名"
    )

    // 4. 校验完成后清除 switch_incomplete
    let finalState = service.readSwitchState()
    try coreExpect(finalState?.switchIncomplete == false, "切号成功后须清除 switch_incomplete")
}

@MainActor
func googleOneSwitchReadbackFailureAndUsageQueryGateMutex() async throws {
    let tempRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("Bruce-google-one-fail-\(UUID().uuidString)")
    let tempHome = tempRoot.appendingPathComponent("home")
    let tempAppSupport = tempRoot.appendingPathComponent("app-support")
    try FileManager.default.createDirectory(at: tempHome, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let runner = MockGoogleOneRunner()
    runner.readbackAlwaysMismatches = true
    let gate = UsageQueryGate()

    // 登记一个在途查询, 验证切号独占锁会触发取消并等待其释放
    let cancelTriggered = LockedFlag()
    let ticket = try unwrapGoogleOne(
        await gate.beginQuery { cancelTriggered.set(true) },
        "无切号时应允许登记在途查询"
    )
    let target = GoogleOneStoredCredential(
        email: "target@gmail.com",
        accessToken: "ya29.t",
        refreshToken: "1//rt-t"
    )
    let service = GoogleOneAccountSwitchService(
        homeURL: tempHome,
        appSupportURL: tempAppSupport,
        commandRunner: runner,
        usageQueryGate: gate
    )

    let switchTask = Task<Error?, Never> {
        do {
            _ = try await service.switchAccount(to: target, knownStoredAccountIDs: [target.accountID])
            return nil
        } catch {
            return error
        }
    }

    // 等待切号进入等待并触发在途查询取消回调
    for _ in 0..<50 where !cancelTriggered.get() {
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    try coreExpect(cancelTriggered.get(), "切号独占锁必须取消在途查询")
    let deniedTicket = await gate.beginQuery()
    try coreExpect(deniedTicket == nil, "切号期间不得放行新的查询")
    await gate.endQuery(ticket)

    let caught = await switchTask.value
    try coreExpect(
        (caught as? GoogleOneSwitchError) == .readbackVerificationFailed,
        "2 次回读校验均失败时必须返回 readbackVerificationFailed"
    )
    try coreExpect(
        service.readSwitchState()?.switchIncomplete == true,
        "回读失败时必须保留 switch_incomplete = true"
    )
    let stillSwitching = await gate.isSwitchInProgress()
    try coreExpect(stillSwitching == false, "失败退出后必须释放切号锁")
}

@MainActor
func googleOneRegistryRotationPreviewAndRedlines() throws {
    let desc = ProviderRegistry.descriptor(for: .googleOne)
    try coreExpect(desc.injectionKind == .googleOneQuotaAccounts, "googleOne 注入类型应为 googleOneQuotaAccounts")
    try coreExpect(SubscriptionProviderID.googleOne.displayName == "Google One AI", "展示名应为 Google One AI")

    let original = GoogleOneStoredCredential(
        email: "sivan@gmail.com",
        accessToken: "ya29.old",
        refreshToken: "1//rt-keep",
        expiryTimestamp: 1_700_000_000,
        projectID: "proj-keep",
        unified: true
    )
    let mergedJSON = try unwrapGoogleOne(
        CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: original.toStoredJSON(),
            update: CredentialRotationUpdate(
                provider: "google-one",
                accountId: original.accountID,
                tokens: ["access_token": "ya29.fresh", "expiry": "1900001234"]
            ),
            providerID: .googleOne
        ),
        "googleOne 轮换合并失败"
    )
    let merged = try unwrapGoogleOne(GoogleOneStoredCredential.parseStoredJSON(mergedJSON), "合并后 JSON 解码失败")
    try coreExpect(merged.accessToken == "ya29.fresh", "access_token 应更新")
    try coreExpect(merged.expiryTimestamp == 1_900_001_234, "expiry_timestamp 应更新")
    try coreExpect(merged.refreshToken == "1//rt-keep", "未轮换 refresh_token 必须保留")
    try coreExpect(merged.email == "sivan@gmail.com" && merged.projectID == "proj-keep", "元数据必须保留")

    let record = ProviderAccountRecord(
        accountID: merged.accountID,
        displayName: "Google One AI · sivan",
        credentialJSON: mergedJSON,
        authorizationState: .connected,
        updatedAt: Date()
    )
    let preview = AccountCredentialPreview.from(provider: .googleOne, record: record)
    try coreExpect(preview.oauthIdentity == "siv***@gmail.com", "编辑页须脱敏展示邮箱，实际 \(preview.oauthIdentity ?? "nil")")

    // 红线源码守卫：切号服务绝不触碰 state.vscdb、绝不强杀进程、绝不硬编码 OAuth secret
    let sourceURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources/BruceOnboardingCore/GoogleOneAccountSwitchService.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)
    let codeLines = source
        .split(separator: "\n")
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
    try coreExpect(!codeLines.contains("state.vscdb"), "红线违反：切号代码不得触碰 state.vscdb")
    try coreExpect(!codeLines.contains("pkill") && !codeLines.contains("killall"), "红线违反：切号代码不得强杀外部应用进程")
    try coreExpect(!codeLines.contains("GOC" + "SPX-"), "红线违反：不得硬编码 Google client_secret")
}

private func unwrapGoogleOne<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else {
        throw NSError(domain: "GoogleOneTest", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    return value
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set(_ next: Bool) {
        lock.lock()
        value = next
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
