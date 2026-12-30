import Foundation
@testable import BruceOnboardingCore

private struct MockAgy: GoogleOneCommandRunning {
    var help = "Usage: agy login [flags]\n  --status   show login"
    var status = "Signed in as User@Example.org (Google OAuth)."
    var code: Int32 = 0
    var usageHelp = "--json"
    var login = GoogleOneCommandOutput(exitCode: 0)

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> GoogleOneCommandOutput? {
        if arguments == ["login"] {
            precondition(executable == "/test/agy" && timeout == 180)
            precondition(help.contains("--status") && usageHelp.contains("--json"))
            return login
        }
        precondition(executable == "/test/agy" && timeout <= 5)
        if arguments == ["login", "--help"] {
            return GoogleOneCommandOutput(exitCode: 0, stderr: Data(help.utf8))
        }
        if arguments == ["usage", "--help"] {
            return GoogleOneCommandOutput(exitCode: 0, stdout: Data(usageHelp.utf8))
        }
        precondition(arguments == ["login", "--status"] && help.contains("--status"))
        return GoogleOneCommandOutput(exitCode: code, stdout: Data(status.utf8))
    }

    var result: GoogleOneLoginState { GoogleOneCLI(executable: "/test/agy", runner: self).status() }

    func authorize(_ expectedID: String? = nil) async -> GoogleOneBrowserLoginResult {
        await GoogleOneCLI(executable: "/test/agy", runner: self).browserLogin(expectedID: expectedID) {}
    }
}

@MainActor func googleOneBrowserAuthorization() async throws {
    guard let identity = MockAgy().result.identity else { throw CoreTestFailure.expectation("模拟身份无效") }
    let added = await MockAgy().authorize()
    let refreshed = await MockAgy().authorize(identity.accountID)
    let mismatch = await MockAgy().authorize("different")
    try coreExpect(added == .confirmed(identity) && refreshed == added, "添加和刷新须识别同一身份")
    try coreExpect(mismatch == .rejected(.signedIn(identity)), "错号重登不得写入")
    let cases: [(MockAgy, GoogleOneBrowserLoginResult)] = [
        (MockAgy(help: "old"), .rejected(.unsupported)),
        (MockAgy(usageHelp: ""), .rejected(.unsupported)),
        (MockAgy(code: 1), .rejected(.signedOut)),
        (MockAgy(status: "Signed in"), .rejected(.unidentified)),
        (MockAgy(login: .init(exitCode: 1)), .failed),
        (MockAgy(login: .init(exitCode: -1, timedOut: true)), .timedOut),
    ]
    for (mock, expected) in cases {
        let result = await mock.authorize()
        try coreExpect(result == expected, "授权未完成时禁止收录已有登录")
    }
    let cancelled = await Task.detached {
        await GoogleOneCLI(executable: "/test/agy", runner: MockAgy()).browserLogin(expectedID: nil) {
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }.value
    try coreExpect(cancelled == .cancelled, "确认阶段取消不得收录")
}

@MainActor func googleOneLoginProcessLifecycle() async throws {
    let runner = SystemGoogleOneCommandRunner()
    let output = runner.run(executable: "/bin/echo", arguments: ["login"], timeout: 1)
    try coreExpect(output == .init(exitCode: 0), "登录输出不得返回到应用层")
    let timedOut = runner.run(executable: "/bin/sleep", arguments: ["5"], timeout: 0.5)
    try coreExpect(timedOut?.timedOut == true, "阻塞的 CLI 须超时退出")
    let start = Date()
    let task = Task.detached { runner.run(executable: "/bin/sleep", arguments: ["5"], timeout: 6) }
    try await Task.sleep(for: .milliseconds(150))
    task.cancel()
    let result = await task.value
    try coreExpect(result == nil && Date().timeIntervalSince(start) < 4, "取消时须终止本次子进程")
}

@MainActor func googleOneStatusAndIdentity() throws {
    let active = MockAgy().result.identity
    try coreExpect(active?.email == "user@example.org", "登录邮箱须标准化")
    try coreExpect(active?.toStoredJSON() == #"{"email":"user@example.org"}"#, "身份部分保持纯 email")
    let old = GoogleOneIdentity.parseStoredJSON(#"{"email":"user@example.org","access_token":"obsolete"}"#)
    try coreExpect(old == active, "身份解析忽略快照字段")
    try coreExpect(old?.accountID == ProviderAccountIDGenerator.googleOneAccountID(email: "USER@example.org"), "账号去重")

    // C338: 真实磁盘二进制按 (path, size, mtime) 缓存 --help 能力探测，避免每次 status() 重复冷启动
    let tempBin = FileManager.default.temporaryDirectory.appendingPathComponent("agy-cache-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempBin) }
    try Data("v1".utf8).write(to: tempBin)
    final class CountingRunner: GoogleOneCommandRunning, @unchecked Sendable {
        let lock = NSLock()
        var invocations: [[String]] = []
        func run(executable: String, arguments: [String], timeout: TimeInterval) -> GoogleOneCommandOutput? {
            lock.lock()
            invocations.append(arguments)
            lock.unlock()
            if arguments == ["login", "--help"] { return .init(exitCode: 0, stdout: Data("--status".utf8)) }
            if arguments == ["usage", "--help"] { return .init(exitCode: 0, stdout: Data("--json".utf8)) }
            return .init(exitCode: 0, stdout: Data("Signed in as User@Example.org (Google OAuth).".utf8))
        }
    }
    let counter = CountingRunner()
    let cli = GoogleOneCLI(executable: tempBin.path, runner: counter)
    try coreExpect(cli.status().identity?.email == "user@example.org", "首次探测须成功")
    try coreExpect(counter.invocations.count == 3, "首次应执行两次 --help 和一次 --status")
    try coreExpect(cli.status().identity?.email == "user@example.org", "缓存命中时须成功")
    try coreExpect(counter.invocations.count == 4, "第二次应命中能力缓存，仅执行一次 --status")
    try Data("v2-upgraded".utf8).write(to: tempBin)
    try coreExpect(cli.status().identity?.email == "user@example.org", "二进制变更后须重新探测并成功")
    try coreExpect(counter.invocations.count == 7, "二进制大小变化后缓存应失效并重跑两次 --help")
}

@MainActor func googleOneUnsupportedOrSignedOut() throws {
    try coreExpect(MockAgy(help: "Usage of agy:").result == .unsupported, "旧版不允许尝试登录")
    try coreExpect(MockAgy(usageHelp: "").result == .unsupported, "缺少结构化用量命令不得报告就绪")
    try coreExpect(MockAgy(code: 1).result == .signedOut, "退出码 1 不得当作已登录")
}

@MainActor func googleOneAmbiguousOrFailed() throws {
    for line in ["", "Signed in", "Signed in as invalid", "error: user@example.org",
                 "Signed in as a@example.org\nSigned in as b@example.org"] {
        try coreExpect(MockAgy(status: line).result == .unidentified, "无法唯一识别时禁止收录")
    }
    try coreExpect(MockAgy(code: 2).result == .failed, "错误输出不得当作登录成功")
}

@MainActor
func googleOneRegistryRotationPreviewAndRedlines() throws {
    let desc = ProviderRegistry.descriptor(for: .googleOne)
    try coreExpect(desc.injectionKind == .googleOneQuotaAccounts, "Google One 注入类型")
    let merged = CredentialRotationMerge.mergedAccountJSON(
        existingCredentialJSON: nil,
        update: CredentialRotationUpdate(provider: "google-one", accountId: "sample", tokens: ["access_token": "obsolete"]),
        providerID: .googleOne
    )
    try coreExpect(merged == nil, "禁止令牌轮换写入")
    let record = ProviderAccountRecord(accountID: "sample", displayName: "Sample",
        credentialJSON: #"{"email":"sample@example.org"}"#, authorizationState: .connected, updatedAt: Date())
    let preview = AccountCredentialPreview.from(provider: .googleOne, record: record)
    try coreExpect(preview.oauthIdentity == "sam***@example.org", "邮箱预览脱敏")
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    for file in ["BruceOnboardingCore/GoogleOneCLI.swift", "BruceApp/SubscriptionService+GoogleOne.swift"] {
        let code = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
        for forbidden in ["security", "state.vscdb", "access_token", "refresh_token", "pkill", "killall",
                          "GOC" + "SPX-", "v1internal", "osascript", "--no-browser"] {
            try coreExpect(!code.contains(forbidden), "AGY 身份/查额路径应只通过官方 CLI 操作")
        }
    }
    let models = try String(
        contentsOf: sources.appendingPathComponent("BruceOnboardingCore/GoogleOneAccountModels.swift"),
        encoding: .utf8
    )
    for forbidden in ["state.vscdb", "pkill", "killall", "GOC" + "SPX-", "v1internal", "osascript",
                      "--no-browser", "client_secret"] {
        try coreExpect(!models.contains(forbidden), "凭据快照模型不得含危险写入或密钥")
    }
    let switchCode = try String(
        contentsOf: sources.appendingPathComponent("BruceOnboardingCore/GoogleOneAccountSwitchService.swift"),
        encoding: .utf8
    )
    for forbidden in ["state.vscdb", "pkill", "killall", "GOC" + "SPX-", "v1internal", "osascript"] {
        try coreExpect(!switchCode.contains(forbidden), "切号服务不得触碰危险边界")
    }
    try coreExpect(
        switchCode.contains("add-generic-password")
            && switchCode.contains("arguments: [\"-i\"]")
            && switchCode.contains("stdin: Data(line.utf8)")
            && switchCode.contains("restartIfRunning"),
        "切号须经 security -i stdin 写回并自动重启客户端"
    )
    let editing = try String(
        contentsOf: sources.appendingPathComponent("BruceApp/SubscriptionService+AccountEditing.swift"),
        encoding: .utf8
    )
    let verification = try String(
        contentsOf: sources.appendingPathComponent("BruceApp/SubscriptionService+VerificationAndCodex.swift"),
        encoding: .utf8
    )
    let modelsFile = try String(
        contentsOf: sources.appendingPathComponent("BruceOnboardingCore/SubscriptionCredentialImport.swift"),
        encoding: .utf8
    )
    try coreExpect(
        editing.contains("preserveEnabled: id == .googleOne")
            && verification.contains("verifyGoogleOneProvider")
            && verification.contains("preserveEnabled: true")
            && modelsFile.contains("preserveEnabled: Bool = false"),
        "Google One 校验失败不得停用服务或清空账号列表"
    )
}
