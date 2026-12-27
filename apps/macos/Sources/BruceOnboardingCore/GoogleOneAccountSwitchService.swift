import AppKit
import Foundation

// MARK: - Keychain / Security command runner

public protocol GoogleOneKeychainRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        stdin: Data?,
        timeout: TimeInterval
    ) -> GoogleOneCommandOutput?
}

/// 生产钥匙串命令运行器：支持 `/usr/bin/security -i` 标准输入，凭据不进入 argv。
public struct SystemGoogleOneKeychainRunner: GoogleOneKeychainRunning, Sendable {
    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        stdin: Data?,
        timeout: TimeInterval
    ) -> GoogleOneCommandOutput? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "C",
        ]
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        var stdinPipe: Pipe?
        if stdin != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            stdinPipe = pipe
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        do {
            try process.run()
        } catch {
            return nil
        }
        if let stdin, let stdinPipe {
            let writer = stdinPipe.fileHandleForWriting
            DispatchQueue.global(qos: .utility).async {
                writer.write(stdin)
                try? writer.close()
            }
        }
        let outBuffer = LockedCommandBuffer()
        let errBuffer = LockedCommandBuffer()
        let group = DispatchGroup()
        for (pipe, buffer) in [(stdoutPipe, outBuffer), (stderrPipe, errBuffer)] {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                buffer.set(pipe.fileHandleForReading.readDataToEndOfFile())
                group.leave()
            }
        }
        let deadline = Date().addingTimeInterval(max(0.5, timeout))
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            let termDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning && Date() < termDeadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        if process.isRunning {
            let pid = process.processIdentifier
            if pid > 0 { kill(pid, SIGKILL) }
        }
        let drained = group.wait(timeout: .now() + 1) == .success
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()
        if timedOut {
            return GoogleOneCommandOutput(exitCode: -1, timedOut: true)
        }
        guard drained, !process.isRunning else { return nil }
        return GoogleOneCommandOutput(
            exitCode: process.terminationStatus,
            stdout: outBuffer.get(),
            stderr: errBuffer.get()
        )
    }
}

private final class LockedCommandBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ value: Data) {
        lock.lock()
        data = value
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

private final class LaunchErrorBox: @unchecked Sendable {
    var error: Error?
}

// MARK: - Keychain probe

/// 只读探测本机 Antigravity 2.40+ 统一会话槽、旧槽与 agy CLI 凭据文件。
public struct GoogleOneKeychainProbe: Sendable {
    public static let unifiedMarkerRelativePath = ".gemini/antigravity-unified-session"
    public static let cliTokenRelativePath = ".gemini/antigravity-cli/antigravity-oauth-token"

    private let homeURL: URL
    private let runner: any GoogleOneKeychainRunning
    private let securityPath: String

    public init(
        homeURL: URL,
        runner: any GoogleOneKeychainRunning = SystemGoogleOneKeychainRunner(),
        securityPath: String = "/usr/bin/security"
    ) {
        self.homeURL = homeURL
        self.runner = runner
        self.securityPath = securityPath
    }

    public func unifiedMarkerExists() -> Bool {
        FileManager.default.fileExists(
            atPath: homeURL.appendingPathComponent(Self.unifiedMarkerRelativePath).path
        )
    }

    public func readSlotRaw(unified: Bool) -> String? {
        let account = unified
            ? GoogleOneStoredCredential.unifiedSlotAccount
            : GoogleOneStoredCredential.legacySlotAccount
        guard let output = runner.run(
            executable: securityPath,
            arguments: [
                "find-generic-password",
                "-s", GoogleOneStoredCredential.keychainService,
                "-a", account,
                "-w",
            ],
            stdin: nil,
            timeout: 5
        ), output.exitCode == 0, !output.timedOut else { return nil }
        let text = output.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public func readSlot(unified: Bool) -> GoogleOneStoredCredential? {
        guard let raw = readSlotRaw(unified: unified) else { return nil }
        return GoogleOneStoredCredential.decodeKeychainSecret(raw, unified: unified)
    }

    public func readUnifiedPayloadJSON() -> String? {
        guard let raw = readSlotRaw(unified: true) else { return nil }
        return GoogleOneStoredCredential.decodeKeychainPayloadJSON(raw)
    }

    public func readCLITokenFile() -> GoogleOneStoredCredential? {
        let url = homeURL.appendingPathComponent(Self.cliTokenRelativePath)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return GoogleOneStoredCredential.decodeKeychainSecret(text, unified: false)
    }

    /// 当前本机活跃凭据（按 unified 槽优先，其次旧槽与 agy CLI 文件）。
    public func activeCredential() -> GoogleOneStoredCredential? {
        let slots = unifiedMarkerExists() ? [true, false] : [false, true]
        for unified in slots {
            if let credential = readSlot(unified: unified) { return credential }
        }
        return readCLITokenFile()
    }

    /// 查找与指定邮箱匹配的任一本机凭据快照。
    public func readMatchingCredential(email: String) -> GoogleOneStoredCredential? {
        let target = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for candidate in [readSlot(unified: true), readSlot(unified: false), readCLITokenFile()]
        .compactMap({ $0 }) where candidate.email == target {
            return candidate
        }
        return nil
    }

    /// 收集本机所有不重复的凭据快照（unified > legacy > CLI 文件）。
    public func localSnapshots() -> [GoogleOneStoredCredential] {
        var result: [GoogleOneStoredCredential] = []
        var seen: Set<String> = []
        for candidate in [readSlot(unified: true), readSlot(unified: false), readCLITokenFile()]
        .compactMap({ $0 }) where seen.insert(candidate.accountID).inserted {
            result.append(candidate)
        }
        return result
    }

    public func antigravityAppVersion() -> String? {
        let plistURL = homeURL.appendingPathComponent("../../Applications/Antigravity.app/Contents/Info.plist")
        let fallback = URL(fileURLWithPath: "/Applications/Antigravity.app/Contents/Info.plist")
        for url in [NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity")?
            .appendingPathComponent("Contents/Info.plist") ?? plistURL, plistURL, fallback] {
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: Any],
                  let version = plist["CFBundleShortVersionString"] as? String else { continue }
            return version
        }
        return nil
    }
}

// MARK: - Antigravity app restart

public protocol AntigravityAppControlling: Sendable {
    /// 若 Antigravity 正在运行则正常退出并重新启动；未运行时返回 false。
    func restartIfRunning() throws -> Bool
}

public struct SystemAntigravityAppController: AntigravityAppControlling, Sendable {
    public init() {}

    private static func isProcessAlive(_ pid: pid_t) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    public func restartIfRunning() throws -> Bool {
        let bundleID = "com.google.antigravity"
        var apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if apps.isEmpty {
            apps = NSWorkspace.shared.runningApplications.filter {
                $0.bundleURL?.lastPathComponent == "Antigravity.app"
            }
        }
        guard !apps.isEmpty else { return false }
        let appURL = apps.compactMap(\.bundleURL).first
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            ?? URL(fileURLWithPath: "/Applications/Antigravity.app")
        for app in apps {
            _ = app.terminate()
        }
        let pids = apps.map(\.processIdentifier).filter { $0 > 0 }
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline && pids.contains(where: { Self.isProcessAlive($0) }) {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if pids.contains(where: { Self.isProcessAlive($0) }) {
            throw GoogleOneSwitchError.restartFailed("Antigravity 未能在 15 秒内正常退出")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let semaphore = DispatchSemaphore(value: 0)
        let launchError = LaunchErrorBox()
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
            launchError.error = error
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 10) == .timedOut {
            throw GoogleOneSwitchError.restartFailed("重新启动 Antigravity 超时")
        }
        if let launchError = launchError.error {
            throw GoogleOneSwitchError.restartFailed(launchError.localizedDescription)
        }
        return true
    }
}

// MARK: - Switch errors / receipts

public enum GoogleOneSwitchError: Error, Equatable, CustomStringConvertible, Sendable {
    case invalidTargetPayload
    case missingSnapshot
    case unsafeKeychainCharacters
    case payloadTooLarge
    case stashFailed(String)
    case keychainWriteFailed(Int32)
    case readbackVerificationFailed
    case restartFailed(String)
    case identityNotConfirmed(String?)

    public var description: String {
        switch self {
        case .invalidTargetPayload:
            return "目标账号凭据快照不完整，无法写入系统钥匙串"
        case .missingSnapshot:
            return "该账号尚未保存本机凭据快照，请先在官方客户端登录该账号后点击「从本机导入」"
        case .unsafeKeychainCharacters:
            return "目标凭据包含非法控制字符，已拒绝写入"
        case .payloadTooLarge:
            return "目标凭据超出钥匙串单次写入上限"
        case .stashFailed(let detail):
            return "暂存当前登录失败，已中止切换: \(detail)"
        case .keychainWriteFailed(let code):
            return "写入系统钥匙串失败 (退出码 \(code))"
        case .readbackVerificationFailed:
            return "钥匙串写回校验未通过，已保留未完成标记"
        case .restartFailed(let detail):
            return "凭据已写回，但重启 Antigravity 失败: \(detail)"
        case .identityNotConfirmed(let detail):
            return detail ?? "凭据已写回，但官方 CLI 未确认新账号，请重启 Antigravity 后重试"
        }
    }
}

public struct GoogleOneSwitchReceipt: Equatable, Sendable {
    public let activeEmail: String
    public let accountID: String
    public let unifiedWritten: Bool
    public let stashedPreviousEmail: String?
    public let syncedFiles: [String]
    public let removedScopeCache: Bool
    public let restartedAntigravity: Bool
    public let readbackAttempts: Int
}

public struct GoogleOneSwitchStateSnapshot: Codable, Equatable, Sendable {
    public var switchIncomplete: Bool
    public var targetAccountID: String?
    public var updatedAtEpoch: Int64

    public init(switchIncomplete: Bool, targetAccountID: String?, updatedAtEpoch: Int64) {
        self.switchIncomplete = switchIncomplete
        self.targetAccountID = targetAccountID
        self.updatedAtEpoch = updatedAtEpoch
    }
}

// MARK: - Switch service

/// Google One AI 人工一键切号（C299，design/02 规则 22）.
///
/// 与 Antigravity-Manager v5.0.8 同构：把目标账号快照写回系统钥匙串
/// `gemini/antigravity-unified`（保留既有 JSON 结构）与 `gemini/antigravity`，
/// 同步 `~/.gemini/antigravity-cli/antigravity-oauth-token`、jetski 回退文件，
/// 清理 `credential-user-scope` 后自动重启 Antigravity.app。
public final class GoogleOneAccountSwitchService: Sendable {
    public static let stashFileName = "agy-login-stash.json"
    public static let switchStateFileName = "agy-switch-state.json"
    public static let switchBackupFileName = "agy-switch-backup.json"
    public typealias IdentityVerifier = @Sendable (URL) -> GoogleOneLoginState

    private struct SwitchBackup: Codable {
        var unifiedRaw: String?
        var legacyRaw: String?
        var cliTokenText: String?
        var jetskiText: String?
        var jetskiUnifiedText: String?
        var markerExisted: Bool
        var scopeDataBase64: String?
    }

    private let homeURL: URL
    private let appSupportURL: URL
    private let runner: any GoogleOneKeychainRunning
    private let appController: any AntigravityAppControlling
    private let securityPath: String
    private let verifyIdentity: IdentityVerifier

    public init(
        homeURL: URL,
        appSupportURL: URL,
        runner: any GoogleOneKeychainRunning = SystemGoogleOneKeychainRunner(),
        appController: any AntigravityAppControlling = SystemAntigravityAppController(),
        securityPath: String = "/usr/bin/security",
        verifyIdentity: @escaping IdentityVerifier = { GoogleOneCLI(homeURL: $0).status() }
    ) {
        self.homeURL = homeURL
        self.appSupportURL = appSupportURL
        self.runner = runner
        self.appController = appController
        self.securityPath = securityPath
        self.verifyIdentity = verifyIdentity
    }

    public var stashFileURL: URL {
        appSupportURL.appendingPathComponent(Self.stashFileName)
    }

    public var switchStateFileURL: URL {
        appSupportURL.appendingPathComponent(Self.switchStateFileName)
    }

    public var switchBackupFileURL: URL {
        appSupportURL.appendingPathComponent(Self.switchBackupFileName)
    }

    public func readSwitchState() -> GoogleOneSwitchStateSnapshot? {
        guard let data = try? Data(contentsOf: switchStateFileURL) else { return nil }
        return try? JSONDecoder().decode(GoogleOneSwitchStateSnapshot.self, from: data)
    }

    public func switchAccount(
        to target: GoogleOneStoredCredential,
        knownStoredAccountIDs: Set<String>,
        knownRefreshTokens: [String: String] = [:]
    ) throws -> GoogleOneSwitchReceipt {
        guard target.isSwitchable else { throw GoogleOneSwitchError.invalidTargetPayload }
        let probe = GoogleOneKeychainProbe(
            homeURL: homeURL,
            runner: runner,
            securityPath: securityPath
        )
        let markerExists = probe.unifiedMarkerExists()
        let unifiedSlotExists = probe.readSlot(unified: true) != nil
        let appVersion = probe.antigravityAppVersion()
        let useUnified = markerExists || unifiedSlotExists
            || (appVersion.map { Self.compareVersion($0, "2.40.0") != .orderedAscending } ?? false)

        guard let legacySecret = target.legacyKeychainSecret() else {
            throw GoogleOneSwitchError.invalidTargetPayload
        }
        let unifiedSecret: String?
        if useUnified {
            unifiedSecret = target.unifiedKeychainSecret(existingJSON: probe.readUnifiedPayloadJSON())
            guard unifiedSecret != nil else { throw GoogleOneSwitchError.invalidTargetPayload }
        } else {
            unifiedSecret = nil
        }
        guard let filePayload = target.filePayloadJSON() else {
            throw GoogleOneSwitchError.invalidTargetPayload
        }

        // 0. 备份当前双槽与文件，身份复核失败时自动回滚到原账号
        let backup = makeBackup(probe: probe)
        try saveBackup(backup)

        // 1. 静默读取当前活跃凭据，未收录或 refresh_token 更新时先暂存（0600）
        var stashedPreviousEmail: String?
        let currentLive = probe.activeCredential()
        if let currentLive, currentLive.accountID != target.accountID {
            let unmanaged = !knownStoredAccountIDs.contains(currentLive.accountID)
            let newerRefresh: Bool = {
                guard let liveRT = currentLive.refreshToken, !liveRT.isEmpty else { return false }
                return knownRefreshTokens[currentLive.accountID] != liveRT
            }()
            if unmanaged || newerRefresh {
                do {
                    try stashCredential(currentLive)
                    stashedPreviousEmail = currentLive.email
                } catch {
                    throw GoogleOneSwitchError.stashFailed(error.localizedDescription)
                }
            }
        }

        // 2. switch_incomplete = true
        try writeSwitchState(
            GoogleOneSwitchStateSnapshot(
                switchIncomplete: true,
                targetAccountID: target.accountID,
                updatedAtEpoch: Int64(Date().timeIntervalSince1970)
            )
        )

        // 3-4. 写回双槽、回读校验并用官方 CLI 复核新活跃身份；任一步失败回滚原凭据
        var attempts = 0
        do {
            try writeKeychainSlot(
                account: GoogleOneStoredCredential.legacySlotAccount,
                secret: legacySecret,
                updateExisting: false
            )
            if let unifiedSecret {
                try writeKeychainSlot(
                    account: GoogleOneStoredCredential.unifiedSlotAccount,
                    secret: unifiedSecret,
                    updateExisting: true
                )
            }

            var verified = false
            for attempt in 1...2 {
                attempts = attempt
                let legacyOK = probe.readSlot(unified: false).map { Self.matches($0, target) } ?? false
                let unifiedOK = useUnified
                    ? (probe.readSlot(unified: true).map { Self.matches($0, target) } ?? false)
                    : true
                if legacyOK && unifiedOK {
                    verified = true
                    break
                }
            }
            guard verified else {
                throw GoogleOneSwitchError.readbackVerificationFailed
            }

            let identityState = verifyIdentity(homeURL)
            guard let confirmed = identityState.identity,
                  confirmed.accountID == target.accountID else {
                let hint = identityState.identity == nil
                    ? "目标账号凭据可能已过期或已撤销（\(identityState.message)），已恢复原账号；请重新授权该账号后重试"
                    : "切换后官方 CLI 报告的是其他账号，已恢复原账号"
                throw GoogleOneSwitchError.identityNotConfirmed(hint)
            }
        } catch {
            try? restoreBackup(backup, probe: probe)
            try? writeSwitchState(
                GoogleOneSwitchStateSnapshot(
                    switchIncomplete: false,
                    targetAccountID: nil,
                    updatedAtEpoch: Int64(Date().timeIntervalSince1970)
                )
            )
            try? FileManager.default.removeItem(at: switchBackupFileURL)
            throw error
        }

        // 5. 同步 agy CLI token 文件、jetski 回退与 unified 标记
        var syncedFiles: [String] = []
        let fileData = Data(filePayload.utf8)
        try writeProtected0600(
            data: fileData,
            to: homeURL.appendingPathComponent(GoogleOneKeychainProbe.cliTokenRelativePath)
        )
        syncedFiles.append(GoogleOneKeychainProbe.cliTokenRelativePath)
        let jetskiURL = homeURL.appendingPathComponent(".gemini/jetski-standalone-oauth-token")
        try writeProtected0600(data: fileData, to: jetskiURL)
        syncedFiles.append(".gemini/jetski-standalone-oauth-token")
        let jetskiUnifiedURL = homeURL.appendingPathComponent(".gemini/jetski-standalone-oauth-token-unified")
        if FileManager.default.fileExists(atPath: jetskiUnifiedURL.path) {
            try writeProtected0600(data: fileData, to: jetskiUnifiedURL)
            syncedFiles.append(".gemini/jetski-standalone-oauth-token-unified")
        }
        if useUnified {
            let markerURL = homeURL.appendingPathComponent(GoogleOneKeychainProbe.unifiedMarkerRelativePath)
            if !FileManager.default.fileExists(atPath: markerURL.path) {
                try writeProtected0600(data: Data(), to: markerURL)
                syncedFiles.append(GoogleOneKeychainProbe.unifiedMarkerRelativePath)
            }
        }

        // 6. 清理桌面缓存 credential-user-scope
        let scopeCacheURL = homeURL
            .appendingPathComponent("Library/Application Support/Antigravity/credential-user-scope")
        var removedScopeCache = false
        if FileManager.default.fileExists(atPath: scopeCacheURL.path) {
            try? FileManager.default.removeItem(at: scopeCacheURL)
            removedScopeCache = !FileManager.default.fileExists(atPath: scopeCacheURL.path)
        }

        // 7. 自动重启 Antigravity 使其重新读取账号
        let restarted = try appController.restartIfRunning()

        // 8. 清除 switch_incomplete 并删除临时备份
        try writeSwitchState(
            GoogleOneSwitchStateSnapshot(
                switchIncomplete: false,
                targetAccountID: target.accountID,
                updatedAtEpoch: Int64(Date().timeIntervalSince1970)
            )
        )
        try? FileManager.default.removeItem(at: switchBackupFileURL)

        return GoogleOneSwitchReceipt(
            activeEmail: target.email,
            accountID: target.accountID,
            unifiedWritten: useUnified,
            stashedPreviousEmail: stashedPreviousEmail,
            syncedFiles: syncedFiles,
            removedScopeCache: removedScopeCache,
            restartedAntigravity: restarted,
            readbackAttempts: attempts
        )
    }

    static func matches(_ readback: GoogleOneStoredCredential, _ target: GoogleOneStoredCredential) -> Bool {
        guard readback.email.caseInsensitiveCompare(target.email) == .orderedSame else { return false }
        if let targetRefresh = target.refreshToken, !targetRefresh.isEmpty {
            return readback.refreshToken == targetRefresh
        }
        return !target.accessToken.isEmpty && readback.accessToken == target.accessToken
    }

    static func compareVersion(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: .numeric)
    }

    private func writeKeychainSlot(
        account: String,
        secret: String,
        updateExisting: Bool
    ) throws {
        if [account, secret].contains(where: {
            $0.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        }) {
            throw GoogleOneSwitchError.unsafeKeychainCharacters
        }
        if !updateExisting {
            _ = runner.run(
                executable: securityPath,
                arguments: [
                    "delete-generic-password",
                    "-s", GoogleOneStoredCredential.keychainService,
                    "-a", account,
                ],
                stdin: nil,
                timeout: 5
            )
        }
        let escaped = secret
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let line = updateExisting
            ? "add-generic-password -U -s \"\(GoogleOneStoredCredential.keychainService)\" -a \"\(account)\" -w \"\(escaped)\"\n"
            : "add-generic-password -s \"\(GoogleOneStoredCredential.keychainService)\" -a \"\(account)\" -w \"\(escaped)\" -A\n"
        guard line.utf8.count <= 3900 else { throw GoogleOneSwitchError.payloadTooLarge }
        guard let output = runner.run(
            executable: securityPath,
            arguments: ["-i"],
            stdin: Data(line.utf8),
            timeout: 5
        ), !output.timedOut else {
            throw GoogleOneSwitchError.keychainWriteFailed(-1)
        }
        let stderr = output.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.exitCode == 0, stderr.isEmpty else {
            throw GoogleOneSwitchError.keychainWriteFailed(output.exitCode == 0 ? -2 : output.exitCode)
        }
    }

    private func stashCredential(_ credential: GoogleOneStoredCredential) throws {
        var records: [[String: Any]] = []
        if let data = try? Data(contentsOf: stashFileURL),
           let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            records = array
        }
        if let object = try? JSONSerialization.jsonObject(
            with: Data(credential.toStoredJSON().utf8)
        ) as? [String: Any] {
            records.removeAll {
                ($0["email"] as? String)?.lowercased() == credential.email.lowercased()
            }
            records.append(object)
        }
        let data = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys, .prettyPrinted])
        try writeProtected0600(data: data, to: stashFileURL)
    }

    private func writeSwitchState(_ snapshot: GoogleOneSwitchStateSnapshot) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try writeProtected0600(data: data, to: switchStateFileURL)
    }

    private func makeBackup(probe: GoogleOneKeychainProbe) -> SwitchBackup {
        let cliURL = homeURL.appendingPathComponent(GoogleOneKeychainProbe.cliTokenRelativePath)
        let jetskiURL = homeURL.appendingPathComponent(".gemini/jetski-standalone-oauth-token")
        let jetskiUnifiedURL = homeURL.appendingPathComponent(".gemini/jetski-standalone-oauth-token-unified")
        let markerURL = homeURL.appendingPathComponent(GoogleOneKeychainProbe.unifiedMarkerRelativePath)
        let scopeURL = homeURL
            .appendingPathComponent("Library/Application Support/Antigravity/credential-user-scope")
        return SwitchBackup(
            unifiedRaw: probe.readSlotRaw(unified: true),
            legacyRaw: probe.readSlotRaw(unified: false),
            cliTokenText: (try? String(contentsOf: cliURL, encoding: .utf8)),
            jetskiText: (try? String(contentsOf: jetskiURL, encoding: .utf8)),
            jetskiUnifiedText: (try? String(contentsOf: jetskiUnifiedURL, encoding: .utf8)),
            markerExisted: FileManager.default.fileExists(atPath: markerURL.path),
            scopeDataBase64: (try? Data(contentsOf: scopeURL))?.base64EncodedString()
        )
    }

    private func saveBackup(_ backup: SwitchBackup) throws {
        let data = try JSONEncoder().encode(backup)
        try writeProtected0600(data: data, to: switchBackupFileURL)
    }

    private func restoreBackup(_ backup: SwitchBackup, probe: GoogleOneKeychainProbe) throws {
        if let unifiedRaw = backup.unifiedRaw {
            try writeRawKeychainSlot(
                account: GoogleOneStoredCredential.unifiedSlotAccount,
                secret: unifiedRaw,
                updateExisting: true
            )
        } else {
            deleteKeychainSlot(account: GoogleOneStoredCredential.unifiedSlotAccount)
        }
        if let legacyRaw = backup.legacyRaw {
            try writeRawKeychainSlot(
                account: GoogleOneStoredCredential.legacySlotAccount,
                secret: legacyRaw,
                updateExisting: false
            )
        } else {
            deleteKeychainSlot(account: GoogleOneStoredCredential.legacySlotAccount)
        }
        let cliURL = homeURL.appendingPathComponent(GoogleOneKeychainProbe.cliTokenRelativePath)
        if let text = backup.cliTokenText {
            try writeProtected0600(data: Data(text.utf8), to: cliURL)
        } else {
            try? FileManager.default.removeItem(at: cliURL)
        }
        let jetskiURL = homeURL.appendingPathComponent(".gemini/jetski-standalone-oauth-token")
        if let text = backup.jetskiText {
            try writeProtected0600(data: Data(text.utf8), to: jetskiURL)
        } else {
            try? FileManager.default.removeItem(at: jetskiURL)
        }
        let jetskiUnifiedURL = homeURL.appendingPathComponent(".gemini/jetski-standalone-oauth-token-unified")
        if let text = backup.jetskiUnifiedText {
            try writeProtected0600(data: Data(text.utf8), to: jetskiUnifiedURL)
        } else {
            try? FileManager.default.removeItem(at: jetskiUnifiedURL)
        }
        let markerURL = homeURL.appendingPathComponent(GoogleOneKeychainProbe.unifiedMarkerRelativePath)
        if !backup.markerExisted {
            try? FileManager.default.removeItem(at: markerURL)
        }
        let scopeURL = homeURL
            .appendingPathComponent("Library/Application Support/Antigravity/credential-user-scope")
        if let base64 = backup.scopeDataBase64, let data = Data(base64Encoded: base64) {
            try writeProtected0600(data: data, to: scopeURL)
        }
        _ = probe
    }

    private func writeRawKeychainSlot(account: String, secret: String, updateExisting: Bool) throws {
        if !updateExisting {
            deleteKeychainSlot(account: account)
        }
        let escaped = secret
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let line = updateExisting
            ? "add-generic-password -U -s \"\(GoogleOneStoredCredential.keychainService)\" -a \"\(account)\" -w \"\(escaped)\"\n"
            : "add-generic-password -s \"\(GoogleOneStoredCredential.keychainService)\" -a \"\(account)\" -w \"\(escaped)\" -A\n"
        _ = runner.run(
            executable: securityPath,
            arguments: ["-i"],
            stdin: Data(line.utf8),
            timeout: 5
        )
    }

    private func deleteKeychainSlot(account: String) {
        _ = runner.run(
            executable: securityPath,
            arguments: [
                "delete-generic-password",
                "-s", GoogleOneStoredCredential.keychainService,
                "-a", account,
            ],
            stdin: nil,
            timeout: 5
        )
    }

    /// 原子 POSIX 0600 落盘（父目录 0700，临时文件 + replaceItemAt）。
    private func writeProtected0600(data: Data, to destination: URL) throws {
        let fm = FileManager.default
        let dir = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
        }
        let tempURL = dir.appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")
        guard fm.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: NSNumber(value: 0o600)]
        ) else {
            throw NSError(domain: "GoogleOneAccountSwitchService", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "无法创建临时文件",
            ])
        }
        defer {
            if fm.fileExists(atPath: tempURL.path) {
                try? fm.removeItem(at: tempURL)
            }
        }
        let handle = try FileHandle(forUpdating: tempURL)
        try handle.synchronize()
        try handle.close()
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destination)
        }
        try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: destination.path)
    }
}
