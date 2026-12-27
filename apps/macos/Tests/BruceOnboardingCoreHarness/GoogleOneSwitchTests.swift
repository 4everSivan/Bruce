import Foundation
@testable import BruceOnboardingCore

private final class MockSecurityRunner: GoogleOneKeychainRunning, @unchecked Sendable {
    var slots: [String: String] = [:]
    var commands: [[String]] = []
    var stdinLines: [String] = []
    var failWrites = false
    var ignoreWrites = false

    func run(
        executable: String,
        arguments: [String],
        stdin: Data?,
        timeout: TimeInterval
    ) -> GoogleOneCommandOutput? {
        commands.append(arguments)
        if arguments.first == "find-generic-password",
           let index = arguments.firstIndex(of: "-a"), index + 1 < arguments.count {
            let account = arguments[index + 1]
            if let value = slots[account] {
                return GoogleOneCommandOutput(exitCode: 0, stdout: Data(value.utf8))
            }
            return GoogleOneCommandOutput(exitCode: 44)
        }
        if arguments.first == "delete-generic-password",
           let index = arguments.firstIndex(of: "-a"), index + 1 < arguments.count {
            slots.removeValue(forKey: arguments[index + 1])
            return GoogleOneCommandOutput(exitCode: 0)
        }
        if arguments == ["-i"] {
            let line = String(data: stdin ?? Data(), encoding: .utf8) ?? ""
            stdinLines.append(line)
            if failWrites {
                return GoogleOneCommandOutput(exitCode: 1, stderr: Data("write failed".utf8))
            }
            if ignoreWrites {
                return GoogleOneCommandOutput(exitCode: 0)
            }
            guard let account = Self.argument("-a", in: line),
                  let secret = Self.argument("-w", in: line) else {
                return GoogleOneCommandOutput(exitCode: 2, stderr: Data("bad args".utf8))
            }
            slots[account] = secret
            return GoogleOneCommandOutput(exitCode: 0)
        }
        return GoogleOneCommandOutput(exitCode: 1)
    }

    private static func argument(_ flag: String, in line: String) -> String? {
        guard let start = line.range(of: "\(flag) \"") else { return nil }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}

private final class MockAppController: AntigravityAppControlling, @unchecked Sendable {
    var restartCount = 0
    var throwError: Error?

    func restartIfRunning() throws -> Bool {
        restartCount += 1
        if let throwError { throw throwError }
        return true
    }
}

private final class MockIdentityVerifier: @unchecked Sendable {
    var state: GoogleOneLoginState

    init(_ state: GoogleOneLoginState) {
        self.state = state
    }
}

private func base64URL(_ text: String) -> String {
    Data(text.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func keyringSecret(_ json: String) -> String {
    GoogleOneStoredCredential.goKeyringBase64Prefix + Data(json.utf8).base64EncodedString()
}

@MainActor func googleOneSnapshotModel() throws {
    let jwtEmail = "legacy@example.org"
    let idToken = "eyJhbGciOiJub25lIn0.\(base64URL(#"{"email":"\#(jwtEmail)"}"#)).sig"
    let unifiedJSON = """
    {"auth_method":"consumer","unified":true,"id_token_email":"unified@example.org",\
    "tier_display_name":"Google AI Pro","writer_id":"writer",\
    "token":{"access_token":"u-access","token_type":"Bearer","refresh_token":"u-refresh",\
    "expiry":"2026-12-27T12:27:07.633916+08:00"}}
    """
    let legacyJSON = """
    {"auth_method":"consumer","id_token":"\(idToken)",\
    "token":{"access_token":"l-access","token_type":"Bearer","refresh_token":"l-refresh",\
    "expiry":"2026-12-27T12:13:15.522803+08:00"}}
    """
    guard let unified = GoogleOneStoredCredential.decodeKeychainSecret(
        keyringSecret(unifiedJSON), unified: true
    ), let legacy = GoogleOneStoredCredential.decodeKeychainSecret(
        keyringSecret(legacyJSON), unified: false
    ) else { throw CoreTestFailure.expectation("钥匙串载荷解析失败") }
    try coreExpect(
        unified.email == "unified@example.org" && unified.accessToken == "u-access"
            && unified.refreshToken == "u-refresh" && unified.unified
            && unified.tierDisplayName == "Google AI Pro" && unified.writerID == "writer"
            && unified.expiryTimestamp != nil,
        "unified 槽须解析嵌套 token、id_token_email 与额外字段"
    )
    try coreExpect(
        legacy.email == jwtEmail && legacy.idToken == idToken && !legacy.unified
            && legacy.refreshToken == "l-refresh",
        "旧槽须从 id_token 解析邮箱"
    )

    guard let target = GoogleOneStoredCredential(
        email: "legacy@example.org",
        accessToken: "new-access",
        refreshToken: "new-refresh",
        expiryTimestamp: 1_798_000_000,
        idToken: nil,
        unified: true
    ) else { throw CoreTestFailure.expectation("目标快照无效") }
    guard let unifiedSecret = target.unifiedKeychainSecret(existingJSON: unifiedJSON),
          let merged = GoogleOneStoredCredential.decodeKeychainSecret(unifiedSecret, unified: true)
    else { throw CoreTestFailure.expectation("unified 合并失败") }
    try coreExpect(
        merged.email == "legacy@example.org" && merged.refreshToken == "new-refresh"
            && merged.tierDisplayName == "Google AI Pro" && merged.writerID == "writer"
            && merged.idToken == nil,
        "unified 写回须保留既有结构并清除旧 id_token"
    )
    guard let legacySecret = target.legacyKeychainSecret(),
          let roundTrip = GoogleOneStoredCredential.decodeKeychainSecret(legacySecret, unified: false)
    else { throw CoreTestFailure.expectation("旧槽编码失败") }
    try coreExpect(
        legacySecret.hasPrefix("go-keyring-base64:")
            && roundTrip.email == "legacy@example.org" && roundTrip.refreshToken == "new-refresh",
        "旧槽载荷须可往返解码"
    )
    let stored = target.toStoredJSON()
    try coreExpect(GoogleOneStoredCredential.parseStoredJSON(stored) == target, "本地快照须可往返解析")
    try coreExpect(
        GoogleOneIdentity.parseStoredJSON(stored)?.email == "legacy@example.org"
            && GoogleOneStoredCredential.parseStoredJSON(#"{"email":"a@example.org"}"#) == nil,
        "身份解析兼容快照，身份-only 旧记录不算快照"
    )
    let enabledConfig = SubscriptionProviderConfiguration(enabled: true)
    let preserved = enabledConfig.applyingVerification(
        .failed(reason: "identity mismatch"), verifiedAt: "2026-12-27T12:00:00Z", preserveEnabled: true
    )
    let disabledOnFailure = enabledConfig.applyingVerification(
        .needsRelogin, verifiedAt: "2026-12-27T12:00:00Z"
    )
    try coreExpect(
        preserved.enabled && disabledOnFailure.enabled == false && enabledConfig.applyingVerification(
            .ok, verifiedAt: "2026-12-27T12:00:00Z"
        ).enabled,
        "多账号校验失败须保留服务启用状态，默认 fail-closed 语义不变"
    )
}

@MainActor func googleOneSwitchService() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("Bruce-google-switch-\(UUID().uuidString)")
    let home = root.appendingPathComponent("home")
    let appSupport = root.appendingPathComponent("appsupport")
    try FileManager.default.createDirectory(
        at: home.appendingPathComponent(".gemini/antigravity-cli"),
        withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: home.appendingPathComponent("Library/Application Support/Antigravity"),
        withIntermediateDirectories: true
    )
    try Data().write(to: home.appendingPathComponent(".gemini/antigravity-unified-session"))
    let scopeURL = home.appendingPathComponent("Library/Application Support/Antigravity/credential-user-scope")
    try Data("scope".utf8).write(to: scopeURL)
    defer { try? FileManager.default.removeItem(at: root) }

    let oldUnified = """
    {"auth_method":"consumer","unified":true,"id_token_email":"old@example.org",\
    "tier_display_name":"Google AI Pro","writer_id":"writer",\
    "token":{"access_token":"old-u-access","token_type":"Bearer","refresh_token":"old-u-refresh",\
    "expiry":"2026-12-27T12:27:07.633916+08:00"}}
    """
    let oldLegacy = """
    {"auth_method":"consumer","id_token_email":"old@example.org",\
    "token":{"access_token":"old-l-access","token_type":"Bearer","refresh_token":"old-l-refresh",\
    "expiry":"2026-12-27T12:13:15.522803+08:00"}}
    """
    let runner = MockSecurityRunner()
    runner.slots["antigravity-unified"] = keyringSecret(oldUnified)
    runner.slots["antigravity"] = keyringSecret(oldLegacy)
    try Data(oldLegacy.utf8).write(
        to: home.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")
    )
    let probe = GoogleOneKeychainProbe(homeURL: home, runner: runner)
    try coreExpect(probe.unifiedMarkerExists() && probe.readSlot(unified: true)?.email == "old@example.org", "unified 槽探测")
    try coreExpect(probe.readSlot(unified: false)?.email == "old@example.org", "旧槽探测")
    try coreExpect(probe.localSnapshots().count == 1, "本机快照按邮箱去重")

    guard let target = GoogleOneStoredCredential(
        email: "target@example.org",
        accessToken: "t-access",
        refreshToken: "t-refresh",
        expiryTimestamp: 1_798_000_000,
        idToken: nil,
        unified: true
    ) else { throw CoreTestFailure.expectation("目标快照无效") }
    let controller = MockAppController()
    let verifier = MockIdentityVerifier(.signedIn(GoogleOneIdentity(email: "target@example.org")!))
    let service = GoogleOneAccountSwitchService(
        homeURL: home,
        appSupportURL: appSupport,
        runner: runner,
        appController: controller,
        verifyIdentity: { _ in verifier.state }
    )
    let receipt = try service.switchAccount(to: target, knownStoredAccountIDs: ["unknown"])
    try coreExpect(
        receipt.activeEmail == "target@example.org" && receipt.unifiedWritten
            && receipt.restartedAntigravity && receipt.readbackAttempts == 1,
        "切换须成功写回并重启客户端"
    )
    try coreExpect(runner.stdinLines.count == 2, "前后两次钥匙串 -i 写入")
    try coreExpect(
        runner.stdinLines[0].contains("add-generic-password -s \"gemini\" -a \"antigravity\"")
            && runner.stdinLines[0].contains(" -A"),
        "旧槽须删除后无 -U 写入"
    )
    try coreExpect(
        runner.stdinLines[1].contains("add-generic-password -U -s \"gemini\" -a \"antigravity-unified\""),
        "unified 槽须 -U 更新"
    )
    try coreExpect(
        !runner.commands.flatMap { $0 }.contains(where: {
            $0.contains("go-keyring-base64:") || $0.contains("t-refresh")
        }),
        "凭据不得进入 argv"
    )
    let unifiedRead = runner.slots["antigravity-unified"].flatMap {
        GoogleOneStoredCredential.decodeKeychainSecret($0, unified: true)
    }
    let legacyRead = runner.slots["antigravity"].flatMap {
        GoogleOneStoredCredential.decodeKeychainSecret($0, unified: false)
    }
    try coreExpect(
        unifiedRead?.email == "target@example.org" && unifiedRead?.refreshToken == "t-refresh"
            && unifiedRead?.tierDisplayName == "Google AI Pro" && unifiedRead?.writerID == "writer",
        "unified 槽须保留既有结构"
    )
    try coreExpect(
        legacyRead?.email == "target@example.org" && legacyRead?.refreshToken == "t-refresh",
        "旧槽须切到目标账号"
    )
    let cliFileURL = home.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")
    let cliCredential = (try? String(contentsOf: cliFileURL, encoding: .utf8)).flatMap {
        GoogleOneStoredCredential.decodeKeychainSecret($0, unified: false)
    }
    try coreExpect(
        cliCredential?.email == "target@example.org" && cliCredential?.refreshToken == "t-refresh",
        "agy CLI token 文件须同步"
    )
    let permissions = (try FileManager.default.attributesOfItem(atPath: cliFileURL.path)[.posixPermissions]
        as? NSNumber)?.intValue
    try coreExpect(permissions == 0o600, "CLI token 文件权限 0600")
    try coreExpect(
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".gemini/jetski-standalone-oauth-token").path),
        "jetski 回退文件须写入"
    )
    try coreExpect(!FileManager.default.fileExists(atPath: scopeURL.path), "须清理 credential-user-scope")
    try coreExpect(controller.restartCount == 1, "切换后自动重启 Antigravity")
    try coreExpect(service.readSwitchState()?.switchIncomplete == false, "成功后清除 incomplete")
    let stashText = (try? String(contentsOf: service.stashFileURL, encoding: .utf8)) ?? ""
    try coreExpect(stashText.contains("old@example.org"), "未收录现役凭据须先 0600 暂存")

    controller.throwError = GoogleOneSwitchError.restartFailed("mock")
    guard let other = GoogleOneStoredCredential(
        email: "other@example.org", accessToken: "o-access", refreshToken: "o-refresh", unified: true
    ) else { throw CoreTestFailure.expectation("其他账号无效") }
    verifier.state = .signedIn(GoogleOneIdentity(email: "other@example.org")!)
    do {
        _ = try service.switchAccount(to: other, knownStoredAccountIDs: [])
        throw CoreTestFailure.expectation("重启失败须抛错")
    } catch let error as GoogleOneSwitchError {
        try coreExpect(error == .restartFailed("mock"), "重启失败错误透传")
    }
    try coreExpect(service.readSwitchState()?.switchIncomplete == true, "重启失败保留 incomplete")

    controller.throwError = nil
    verifier.state = .signedIn(GoogleOneIdentity(email: "target@example.org")!)
    runner.ignoreWrites = true
    do {
        _ = try service.switchAccount(to: target, knownStoredAccountIDs: [])
        throw CoreTestFailure.expectation("回读不符须抛错")
    } catch let error as GoogleOneSwitchError {
        try coreExpect(error == .readbackVerificationFailed, "回读校验失败错误")
    }
    runner.ignoreWrites = false

    // 身份复核失败须回滚原双槽与文件，且不重启 Antigravity
    let slotsBeforeFailure = runner.slots
    let restartCountBeforeFailure = controller.restartCount
    verifier.state = .signedOut
    do {
        _ = try service.switchAccount(to: other, knownStoredAccountIDs: [])
        throw CoreTestFailure.expectation("身份不符须抛错")
    } catch let error as GoogleOneSwitchError {
        if case .identityNotConfirmed = error {
            // expected
        } else {
            throw CoreTestFailure.expectation("应返回 identityNotConfirmed，实际 \(error)")
        }
    }
    try coreExpect(runner.slots == slotsBeforeFailure, "身份复核失败须回滚钥匙串原值")
    try coreExpect(controller.restartCount == restartCountBeforeFailure, "身份复核失败不得重启客户端")
    try coreExpect(service.readSwitchState()?.switchIncomplete == false, "回滚后清除 incomplete")

    guard let incomplete = GoogleOneStoredCredential(
        email: "incomplete@example.org", accessToken: "a-only", refreshToken: nil, unified: true
    ) else { throw CoreTestFailure.expectation("不完整快照无效") }
    do {
        _ = try service.switchAccount(to: incomplete, knownStoredAccountIDs: [])
        throw CoreTestFailure.expectation("缺少 refresh_token 须拒绝")
    } catch let error as GoogleOneSwitchError {
        try coreExpect(error == .invalidTargetPayload, "拒绝不完整快照")
    }
}
