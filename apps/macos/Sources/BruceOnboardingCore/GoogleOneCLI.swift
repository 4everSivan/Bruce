import Darwin
import Foundation

// MARK: - Command Execution Abstraction

public struct GoogleOneCommandOutput: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: Data = Data(), stderr: Data = Data(), timedOut: Bool = false) {
        self.exitCode = exitCode
        self.timedOut = timedOut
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

public protocol GoogleOneCommandRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> GoogleOneCommandOutput?
}

/// 仅用户显式发起的 login 可唤起浏览器。取消和超时只终止本次子进程。
public struct SystemGoogleOneCommandRunner: GoogleOneCommandRunning, Sendable {
    public init() {}

    private static let proxyEnvKeys = [
        "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
        "http_proxy", "https_proxy", "all_proxy", "no_proxy",
    ]

    public func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 5
    ) -> GoogleOneCommandOutput? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                           "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        let currentEnv = ProcessInfo.processInfo.environment
        for key in Self.proxyEnvKeys {
            if let value = currentEnv[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                environment[key] = value
            }
        }
        process.environment = environment
        // 登录输出可能包含一次性授权链接。直接丢弃，身份只从 --status 获取。
        let capture = arguments != ["login"]
        let stdoutPipe = capture ? Pipe() : nil
        let stderrPipe = capture ? Pipe() : nil
        process.standardOutput = stdoutPipe?.fileHandleForWriting ?? FileHandle.nullDevice
        process.standardError = stderrPipe?.fileHandleForWriting ?? FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard !Task.isCancelled else { return nil }
        do { try process.run() } catch { return nil }

        let outBuf = LockedBuffer()
        let errBuf = LockedBuffer()
        let group = DispatchGroup()
        for (pipe, buffer) in [(stdoutPipe, outBuf), (stderrPipe, errBuf)] {
            guard let pipe else { continue }
            try? pipe.fileHandleForWriting.close()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                buffer.set(pipe.fileHandleForReading.readDataToEndOfFile())
                group.leave()
            }
        }

        let deadline = Date().addingTimeInterval(max(0.5, timeout))
        while process.isRunning && !Task.isCancelled && Date() < deadline {
            Thread.sleep(forTimeInterval: capture ? 0.02 : 0.1)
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
            if pid > 0 {
                kill(pid, SIGKILL)
            }
        }
        let drained = group.wait(timeout: .now() + 1) == .success
        try? stdoutPipe?.fileHandleForReading.close()
        try? stderrPipe?.fileHandleForReading.close()

        guard !Task.isCancelled else { return nil }
        if timedOut { return GoogleOneCommandOutput(exitCode: -1, timedOut: true) }
        guard drained, !process.isRunning else { return nil }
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

/// Only official status output can bind a local login to a Bruce account.
public enum GoogleOneLoginState: Equatable, Sendable {
    case unavailable, unsupported, signedOut, unidentified, failed
    case signedIn(GoogleOneIdentity)

    public var identity: GoogleOneIdentity? {
        if case .signedIn(let value) = self { return value }
        return nil
    }

    public var message: String {
        switch self {
        case .unavailable: return "未找到 agy，请先安装官方 Antigravity CLI"
        case .unsupported: return "当前 agy 缺少登录状态或用量查询能力，请升级官方 CLI"
        case .signedOut: return "尚未确认登录，请重新授权或先在官方 CLI 登录"
        case .unidentified: return "agy 未报告唯一的登录邮箱，请升级官方 CLI 后重试"
        case .failed: return "无法确认 agy 登录状态，请稍后重试"
        case .signedIn: return "已确认当前登录"
        }
    }
}

/// 浏览器授权的最终结果。身份不符时只同步活跃账号，不允许写入账号记录。
public enum GoogleOneBrowserLoginResult: Equatable, Sendable {
    case confirmed(GoogleOneIdentity)
    case rejected(GoogleOneLoginState)
    case failed, timedOut, cancelled
}

public struct GoogleOneCLI: Sendable {
    public let executable: String?
    private let runner: any GoogleOneCommandRunning

    public init(homeURL: URL, runner: any GoogleOneCommandRunning = SystemGoogleOneCommandRunner()) {
        let paths = [homeURL.appendingPathComponent(".local/bin/agy").path,
                     "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        executable = paths.first { FileManager.default.isExecutableFile(atPath: $0) }
        self.runner = runner
    }

    init(executable: String, runner: any GoogleOneCommandRunning) {
        self.executable = executable
        self.runner = runner
    }

    private static let capabilityCache = CapabilityCache()

    private func capabilityError(_ executable: String) -> GoogleOneLoginState? {
        let fingerprint = BinaryFingerprint.read(path: executable)
        if let fingerprint, let cached = Self.capabilityCache.get(for: fingerprint) {
            return cached
        }
        for (command, flag) in [("login", "--status"), ("usage", "--json")] {
            guard let help = runner.run(executable: executable, arguments: [command, "--help"], timeout: 3),
                  !help.timedOut else { return .failed }
            guard help.exitCode == 0, (help.stdoutString + "\n" + help.stderrString)
                .split(whereSeparator: { $0.isWhitespace }).contains(Substring(flag)) else {
                if let fingerprint {
                    Self.capabilityCache.set(.unsupported, for: fingerprint)
                }
                return .unsupported
            }
        }
        if let fingerprint {
            Self.capabilityCache.set(nil, for: fingerprint)
        }
        return nil
    }

    /// 在后台等待官方 CLI 完成授权。只在命令成功后核对身份，避免误收录之前的登录。
    /// expectedID 仅用于重新授权。取消不会注销或修改官方客户端中的账号。
    public func browserLogin(
        expectedID: String?,
        onConfirming: @Sendable () async -> Void
    ) async -> GoogleOneBrowserLoginResult {
        guard let executable else { return .rejected(.unavailable) }
        if let error = capabilityError(executable) { return .rejected(error) }
        guard !Task.isCancelled else { return .cancelled }
        let output = runner.run(executable: executable, arguments: ["login"], timeout: 180)
        guard !Task.isCancelled else { return .cancelled }
        if output?.timedOut == true { return .timedOut }
        guard output?.exitCode == 0 else { return .failed }
        await onConfirming()
        guard !Task.isCancelled else { return .cancelled }
        let state = readStatus(executable)
        guard !Task.isCancelled else { return .cancelled }
        guard let identity = state.identity, expectedID == nil || identity.accountID == expectedID else {
            return .rejected(state)
        }
        return .confirmed(identity)
    }

    public func status() -> GoogleOneLoginState {
        guard let executable else { return .unavailable }
        if let error = capabilityError(executable) { return error }
        return readStatus(executable)
    }

    private func readStatus(_ executable: String) -> GoogleOneLoginState {
        guard let result = runner.run(executable: executable, arguments: ["login", "--status"], timeout: 5)
        else { return .failed }
        if result.exitCode == 1 { return .signedOut }
        guard result.exitCode == 0 else { return .failed }
        let lines = (result.stdoutString + "\n" + result.stderrString)
            .split(whereSeparator: { $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("Signed in as ") }
        guard lines.count == 1,
              let first = lines[0].dropFirst("Signed in as ".count).split(separator: " ").first,
              let identity = GoogleOneIdentity(email: String(first).trimmingCharacters(in: CharacterSet(charactersIn: ".")))
        else { return .unidentified }
        return .signedIn(identity)
    }
}

private struct BinaryFingerprint: Hashable, Sendable {
    let path: String
    let size: UInt64
    let mtimeSeconds: TimeInterval

    static func read(path: String) -> Self? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value,
              let mtime = attrs[.modificationDate] as? Date else { return nil }
        return Self(path: path, size: size, mtimeSeconds: mtime.timeIntervalSince1970)
    }
}

private final class CapabilityCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [BinaryFingerprint: GoogleOneLoginState?] = [:]

    func get(for key: BinaryFingerprint) -> GoogleOneLoginState?? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    func set(_ value: GoogleOneLoginState?, for key: BinaryFingerprint) {
        lock.lock()
        entries[key] = value
        lock.unlock()
    }
}
