import Darwin
import Foundation

// MARK: - Command Execution Abstraction

/// 子进程执行输出 (供 Google One AI 钥匙串探测与切号服务注入测试).
public struct GoogleOneCommandOutput: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public init(exitCode: Int32, stdout: Data = Data(), stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var stdoutString: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }
}

/// 可注入的子进程执行边界: 生产走 `/usr/bin/security` / `agy`, 测试全内存 Mock.
public protocol GoogleOneCommandRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        stdin: Data?,
        timeout: TimeInterval
    ) -> GoogleOneCommandOutput?
}

/// 生产子进程运行器 (C255 并发管道排空 + 有界超时, 零交互弹窗).
public struct SystemGoogleOneCommandRunner: GoogleOneCommandRunning, Sendable {
    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        stdin: Data? = nil,
        timeout: TimeInterval = 5
    ) -> GoogleOneCommandOutput? {
        let resolvedURL: URL
        if executable.hasPrefix("/") {
            resolvedURL = URL(fileURLWithPath: executable)
            guard FileManager.default.isExecutableFile(atPath: resolvedURL.path) else {
                return nil
            }
        } else {
            resolvedURL = URL(fileURLWithPath: "/usr/bin/env")
        }

        let process = Process()
        process.executableURL = resolvedURL
        process.arguments = executable.hasPrefix("/") ? arguments : ([executable] + arguments)

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdinPipe: Pipe?
        if stdin != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            stdinPipe = pipe
        } else {
            process.standardInput = FileHandle.nullDevice
            stdinPipe = nil
        }

        do {
            try process.run()
        } catch {
            return nil
        }

        if let stdinData = stdin, let stdinPipe {
            let writer = stdinPipe.fileHandleForWriting
            DispatchQueue.global(qos: .utility).async {
                writer.write(stdinData)
                try? writer.close()
            }
        }

        let outBuf = LockedBuffer()
        let errBuf = LockedBuffer()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outBuf.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errBuf.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }

        let deadline = Date().addingTimeInterval(max(0.5, timeout))
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            let termDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning && Date() < termDeadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        if process.isRunning {
            let pid = process.processIdentifier
            if pid > 0 {
                kill(pid, SIGKILL)
            }
        }
        _ = group.wait(timeout: .now() + 1)
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()

        guard !process.isRunning else { return nil }
        return GoogleOneCommandOutput(
            exitCode: process.terminationStatus,
            stdout: outBuf.get(),
            stderr: errBuf.get()
        )
    }
}

private final class LockedBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ newData: Data) {
        lock.lock()
        data = newData
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

// MARK: - UsageQueryGate

/// 切号与在途额度查询的并发互斥门控 (design/02 规则 22).
///
/// 切号进入独占写锁时递增取消代次、触发全部在途查询取消回调并等待其退出,
/// 彻底避免后台旧刷新覆盖新写入的 Antigravity 钥匙串槽。
public actor UsageQueryGate {
    public struct QueryTicket: Equatable, Sendable {
        public let id: UUID
        public let generation: UInt64
    }

    private var generation: UInt64 = 0
    private var isSwitching: Bool = false
    private var activeQueries: [UUID: @Sendable () -> Void] = [:]
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func currentGeneration() -> UInt64 {
        generation
    }

    public func activeQueryCount() -> Int {
        activeQueries.count
    }

    public func isSwitchInProgress() -> Bool {
        isSwitching
    }

    /// 登记在途查询; 若正在切号则返回 nil (调用方直接跳过本轮外部查额).
    public func beginQuery(cancelHandler: @escaping @Sendable () -> Void = {}) -> QueryTicket? {
        guard !isSwitching else { return nil }
        let id = UUID()
        activeQueries[id] = cancelHandler
        return QueryTicket(id: id, generation: generation)
    }

    /// 结束在途查询; 若已归零则唤醒等待切号的写锁.
    public func endQuery(_ ticket: QueryTicket) {
        activeQueries.removeValue(forKey: ticket.id)
        if activeQueries.isEmpty {
            let waiters = drainWaiters
            drainWaiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
        }
    }

    /// 获取切号独占锁: 递增取消代次 → 取消全部在途查询 → 等待在途查询归零 → 执行切号.
    public func withExclusiveSwitchLock<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        while isSwitching {
            await Task.yield()
        }
        isSwitching = true
        generation &+= 1
        let handlers = Array(activeQueries.values)
        for cancel in handlers {
            cancel()
        }
        if !activeQueries.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if activeQueries.isEmpty {
                    continuation.resume()
                } else {
                    drainWaiters.append(continuation)
                }
            }
        }
        defer {
            isSwitching = false
        }
        return try await operation()
    }
}

// MARK: - GoogleOneKeychainProbe

/// 静默只读探测本机 Antigravity 2.40+ 统一会话与旧版钥匙串槽 (零弹窗).
public struct GoogleOneKeychainProbe: Sendable {
    public static let unifiedMarkerRelativePath = ".gemini/antigravity-unified-session"

    private let homeURL: URL
    private let commandRunner: any GoogleOneCommandRunning
    private let securityPath: String

    public init(
        homeURL: URL,
        commandRunner: any GoogleOneCommandRunning = SystemGoogleOneCommandRunner(),
        securityPath: String = "/usr/bin/security"
    ) {
        self.homeURL = homeURL
        self.commandRunner = commandRunner
        self.securityPath = securityPath
    }

    public func unifiedMarkerExists() -> Bool {
        FileManager.default.fileExists(
            atPath: homeURL.appendingPathComponent(Self.unifiedMarkerRelativePath).path
        )
    }

    /// 静默只读探测当前本机活跃账号与 `agy` 版本能力 (失败静默返回 nil/false).
    public func probeActiveLogin() -> GoogleOneLocalLoginProbeResult {
        let markerExists = unifiedMarkerExists()
        let services = markerExists
            ? [GoogleOneStoredCredential.unifiedServiceName, GoogleOneStoredCredential.legacyServiceName]
            : [GoogleOneStoredCredential.legacyServiceName, GoogleOneStoredCredential.unifiedServiceName]

        var active: GoogleOneStoredCredential?
        for service in services {
            if let cred = readSlot(service: service) {
                active = cred
                break
            }
        }

        let agySupported = probeAgySupportsNoBrowser()
        return GoogleOneLocalLoginProbeResult(
            activeCredential: active,
            unifiedSessionMarkerExists: markerExists,
            agySupportsNoBrowser: agySupported
        )
    }

    /// 从指定钥匙串 service 静默读取并解码凭据 (绝不触发系统授权弹窗).
    public func readSlot(service: String) -> GoogleOneStoredCredential? {
        guard let output = commandRunner.run(
            executable: securityPath,
            arguments: ["find-generic-password", "-s", service, "-w"],
            stdin: nil,
            timeout: 3
        ), output.exitCode == 0 else {
            return nil
        }
        let account = readSlotAccountName(service: service) ?? "default"
        return GoogleOneStoredCredential.decodeKeychainSecret(
            output.stdoutString,
            service: service,
            account: account
        )
    }

    private func readSlotAccountName(service: String) -> String? {
        guard let output = commandRunner.run(
            executable: securityPath,
            arguments: ["find-generic-password", "-s", service],
            stdin: nil,
            timeout: 2
        ), output.exitCode == 0 else {
            return nil
        }
        // security 输出形如: "acct"<blob>="default"
        for line in output.stdoutString.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("\"acct\"<blob>=\"") else { continue }
            if let range = trimmed.range(of: "\"acct\"<blob>=\"") {
                let rest = trimmed[range.upperBound...]
                if let endQuote = rest.firstIndex(of: "\"") {
                    let acct = String(rest[..<endQuote])
                    if !acct.isEmpty {
                        return acct
                    }
                }
            }
        }
        return nil
    }

    /// 探测 `agy login --help` 是否包含 `--no-browser` (`agy >= 1.5.28` 门控).
    public func probeAgySupportsNoBrowser() -> Bool {
        guard let output = commandRunner.run(
            executable: "agy",
            arguments: ["login", "--help"],
            stdin: nil,
            timeout: 3
        ) else {
            return false
        }
        let combined = output.stdoutString + "\n" + output.stderrString
        return combined.contains("--no-browser")
    }

    /// 发现本机已登录但尚未被 Bruce 收录的账号 (供设置中心 S2 虚线卡呈现).
    public static func detectUnmanagedAccount(
        probe: GoogleOneLocalLoginProbeResult,
        storedAccountIDs: Set<String>,
        ignoredEmails: Set<String>
    ) -> GoogleOneStoredCredential? {
        guard let active = probe.activeCredential else { return nil }
        if storedAccountIDs.contains(active.accountID) {
            return nil
        }
        if ignoredEmails.contains(active.email.lowercased()) {
            return nil
        }
        return active
    }
}

// MARK: - GoogleOneAccountSwitchService

public enum GoogleOneSwitchError: Error, Equatable, CustomStringConvertible, Sendable {
    case invalidTargetPayload
    case unsafeKeychainCharacters
    case stashFailed(String)
    case keychainWriteFailed(Int32)
    case readbackVerificationFailed

    public var description: String {
        switch self {
        case .invalidTargetPayload:
            return "目标账号凭据不完整，无法写入钥匙串"
        case .unsafeKeychainCharacters:
            return "目标凭据包含非法控制字符，已拒绝写入"
        case .stashFailed(let detail):
            return "暂存当前未收录登录失败，已中止切换: \(detail)"
        case .keychainWriteFailed(let code):
            return "写入系统钥匙串失败 (退出码 \(code))"
        case .readbackVerificationFailed:
            return "钥匙串写回校验未通过，已保留未完成标记"
        }
    }
}

public struct GoogleOneSwitchReceipt: Equatable, Sendable {
    public let activeEmail: String
    public let accountID: String
    public let targetService: String
    public let stashedPreviousEmail: String?
    public let syncedJetskiFiles: [String]
    public let removedScopeCache: Bool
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

/// Google One AI 安全零弹窗钥匙串切号引擎 (T63-2, design/02 规则 22, 借鉴 cc-switch 范式).
///
/// 严格执行 6 步原子序列:
/// 1. `UsageQueryGate` 独占写锁 (取消并等待在途查询结束);
/// 2. 静默读取现役钥匙串槽, 若未收录或 `refresh_token` 更新, 先 POSIX 0600 暂存至 `agy-login-stash.json`;
/// 3. 置 `switch_incomplete = true`;
/// 4. 通过 `/usr/bin/security -i` **标准输入**执行 `add-generic-password -U` (零 argv 泄露、零弹窗);
/// 5. 最多 2 次回读校验 `refresh_token` 一致 (失败时保留 `switch_incomplete = true` 并抛错);
/// 6. 仅当 `~/.gemini/jetski-standalone-oauth-token(-unified)` 已存在时同步更新, 删除
///    `~/Library/Application Support/Antigravity/credential-user-scope` (若存在), 清除 `switch_incomplete`.
///
/// 绝对红线: 绝不触碰 `state.vscdb`, 绝不修改设备指纹, 绝不强杀任何外部进程.
public struct GoogleOneAccountSwitchService: Sendable {
    public static let stashFileName = "agy-login-stash.json"
    public static let switchStateFileName = "agy-switch-state.json"

    private let homeURL: URL
    private let appSupportURL: URL
    private let commandRunner: any GoogleOneCommandRunning
    private let usageQueryGate: UsageQueryGate
    private let securityPath: String

    public init(
        homeURL: URL,
        appSupportURL: URL,
        commandRunner: any GoogleOneCommandRunning = SystemGoogleOneCommandRunner(),
        usageQueryGate: UsageQueryGate = UsageQueryGate(),
        securityPath: String = "/usr/bin/security"
    ) {
        self.homeURL = homeURL
        self.appSupportURL = appSupportURL
        self.commandRunner = commandRunner
        self.usageQueryGate = usageQueryGate
        self.securityPath = securityPath
    }

    public var stashFileURL: URL {
        appSupportURL.appendingPathComponent(Self.stashFileName)
    }

    public var switchStateFileURL: URL {
        appSupportURL.appendingPathComponent(Self.switchStateFileName)
    }

    public func readSwitchState() -> GoogleOneSwitchStateSnapshot? {
        guard let data = try? Data(contentsOf: switchStateFileURL) else { return nil }
        return try? JSONDecoder().decode(GoogleOneSwitchStateSnapshot.self, from: data)
    }

    /// 人工显式触发的账号切换。
    public func switchAccount(
        to target: GoogleOneStoredCredential,
        knownStoredAccountIDs: Set<String>,
        knownRefreshTokens: [String: String] = [:]
    ) async throws -> GoogleOneSwitchReceipt {
        try await usageQueryGate.withExclusiveSwitchLock {
            try self.performSwitchLocked(
                to: target,
                knownStoredAccountIDs: knownStoredAccountIDs,
                knownRefreshTokens: knownRefreshTokens
            )
        }
    }

    private func performSwitchLocked(
        to target: GoogleOneStoredCredential,
        knownStoredAccountIDs: Set<String>,
        knownRefreshTokens: [String: String]
    ) throws -> GoogleOneSwitchReceipt {
        let probe = GoogleOneKeychainProbe(
            homeURL: homeURL,
            commandRunner: commandRunner,
            securityPath: securityPath
        )
        let useUnified = target.unified || probe.unifiedMarkerExists()
        let targetService = useUnified
            ? GoogleOneStoredCredential.unifiedServiceName
            : GoogleOneStoredCredential.legacyServiceName

        var normalizedTarget = target
        normalizedTarget.unified = useUnified
        normalizedTarget.slotService = targetService

        guard let encodedSecret = normalizedTarget.encodeGoKeyringSecret() else {
            throw GoogleOneSwitchError.invalidTargetPayload
        }

        // 1. 静默读取当前现役钥匙串槽，若未收录或 refresh_token 更新则先 0600 暂存防丢失
        var stashedPreviousEmail: String?
        let currentLive = probe.readSlot(service: targetService) ?? probe.probeActiveLogin().activeCredential
        if let currentLive, currentLive.accountID != normalizedTarget.accountID {
            let unmanaged = !knownStoredAccountIDs.contains(currentLive.accountID)
            let newerRefreshToken: Bool = {
                guard let liveRT = currentLive.refreshToken, !liveRT.isEmpty else { return false }
                let storedRT = knownRefreshTokens[currentLive.accountID]
                return storedRT != liveRT
            }()
            if unmanaged || newerRefreshToken {
                do {
                    try stashUnmanagedLogin(currentLive)
                    stashedPreviousEmail = currentLive.email
                } catch {
                    throw GoogleOneSwitchError.stashFailed(error.localizedDescription)
                }
            }
        }

        // 2. 持久化 switch_incomplete = true
        let nowEpoch = Int64(Date().timeIntervalSince1970)
        try writeSwitchState(
            GoogleOneSwitchStateSnapshot(
                switchIncomplete: true,
                targetAccountID: normalizedTarget.accountID,
                updatedAtEpoch: nowEpoch
            )
        )

        // 3. 通过 /usr/bin/security -i 标准输入执行 add-generic-password -U（绝不进 argv）
        let stdinCommand = try Self.buildSecurityInteractiveCommand(
            service: targetService,
            account: normalizedTarget.slotAccount,
            secret: encodedSecret
        )
        guard let writeResult = commandRunner.run(
            executable: securityPath,
            arguments: ["-i"],
            stdin: Data(stdinCommand.utf8),
            timeout: 5
        ) else {
            throw GoogleOneSwitchError.keychainWriteFailed(-1)
        }
        guard writeResult.exitCode == 0 else {
            throw GoogleOneSwitchError.keychainWriteFailed(writeResult.exitCode)
        }

        // 4. 最多 2 次回读校验 refresh_token / access_token 一致；失败保留 switch_incomplete = true
        var verified = false
        var attempts = 0
        for attempt in 1...2 {
            attempts = attempt
            if let readback = probe.readSlot(service: targetService),
               Self.matchesExpected(readback: readback, target: normalizedTarget) {
                verified = true
                break
            }
        }
        guard verified else {
            throw GoogleOneSwitchError.readbackVerificationFailed
        }

        // 5. 仅当 jetski-standalone-oauth-token(-unified) 已存在时同步更新（绝不凭空新建）
        let syncedJetskiFiles = try syncExistingJetskiTokenFiles(
            secret: encodedSecret,
            unified: useUnified
        )

        // 6. 清理桌面缓存 credential-user-scope（若存在）
        let scopeCacheURL = homeURL
            .appendingPathComponent("Library/Application Support/Antigravity/credential-user-scope")
        var removedScopeCache = false
        if FileManager.default.fileExists(atPath: scopeCacheURL.path) {
            try? FileManager.default.removeItem(at: scopeCacheURL)
            removedScopeCache = !FileManager.default.fileExists(atPath: scopeCacheURL.path)
        }

        // 7. 清除 switch_incomplete
        try writeSwitchState(
            GoogleOneSwitchStateSnapshot(
                switchIncomplete: false,
                targetAccountID: normalizedTarget.accountID,
                updatedAtEpoch: Int64(Date().timeIntervalSince1970)
            )
        )

        return GoogleOneSwitchReceipt(
            activeEmail: normalizedTarget.email,
            accountID: normalizedTarget.accountID,
            targetService: targetService,
            stashedPreviousEmail: stashedPreviousEmail,
            syncedJetskiFiles: syncedJetskiFiles,
            removedScopeCache: removedScopeCache,
            readbackAttempts: attempts
        )
    }

    static func buildSecurityInteractiveCommand(
        service: String,
        account: String,
        secret: String
    ) throws -> String {
        for piece in [service, account, secret] {
            if piece.isEmpty || piece.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
                throw GoogleOneSwitchError.unsafeKeychainCharacters
            }
        }
        func quote(_ value: String) -> String {
            let escaped = value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return "add-generic-password -U -s \(quote(service)) -a \(quote(account)) -w \(quote(secret))\n"
    }

    private static func matchesExpected(
        readback: GoogleOneStoredCredential,
        target: GoogleOneStoredCredential
    ) -> Bool {
        guard readback.email.caseInsensitiveCompare(target.email) == .orderedSame else {
            return false
        }
        if let targetRT = target.refreshToken, !targetRT.isEmpty {
            return readback.refreshToken == targetRT
        }
        return !target.accessToken.isEmpty && readback.accessToken == target.accessToken
    }

    private func stashUnmanagedLogin(_ credential: GoogleOneStoredCredential) throws {
        var records: [GoogleOneStoredCredential] = []
        if let existing = try? Data(contentsOf: stashFileURL),
           let decoded = try? JSONDecoder().decode([GoogleOneStoredCredential].self, from: existing) {
            records = decoded.filter { $0.accountID != credential.accountID }
        }
        records.append(credential)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(records)
        try writeProtected0600(data: data, to: stashFileURL)
    }

    private func writeSwitchState(_ snapshot: GoogleOneSwitchStateSnapshot) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try writeProtected0600(data: data, to: switchStateFileURL)
    }

    private func syncExistingJetskiTokenFiles(secret: String, unified: Bool) throws -> [String] {
        let geminiDir = homeURL.appendingPathComponent(".gemini")
        let candidates = unified
            ? ["jetski-standalone-oauth-token-unified", "jetski-standalone-oauth-token"]
            : ["jetski-standalone-oauth-token"]
        var synced: [String] = []
        let data = Data(secret.utf8)
        for name in candidates {
            let url = geminiDir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            try writeProtected0600(data: data, to: url)
            synced.append(name)
        }
        return synced
    }

    /// 原子 POSIX 0600 落盘 (父目录 0700, 临时文件 + replaceItemAt).
    private func writeProtected0600(data: Data, to destination: URL) throws {
        let fm = FileManager.default
        let dir = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
        } else if dir == appSupportURL {
            try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: dir.path)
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
