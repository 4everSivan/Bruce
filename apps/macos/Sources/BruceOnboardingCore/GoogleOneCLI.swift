import Darwin
import Foundation

// MARK: - Command Execution Abstraction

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

public protocol GoogleOneCommandRunning: Sendable {
    func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval
    ) -> GoogleOneCommandOutput?
}

/// 生产子进程运行器 (C255 并发管道排空 + 有界超时, 零交互弹窗).
public struct SystemGoogleOneCommandRunner: GoogleOneCommandRunning, Sendable {
    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 5
    ) -> GoogleOneCommandOutput? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                               "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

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
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()

        guard drained, !timedOut, !process.isRunning else { return nil }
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
        case .unsupported: return "当前 agy 不支持登录状态查询，请升级官方 CLI"
        case .signedOut: return "请在官方 Antigravity CLI 登录后重新导入"
        case .unidentified: return "agy 未报告唯一的登录邮箱，请升级官方 CLI 后重试"
        case .failed: return "无法确认 agy 登录状态，请稍后重试"
        case .signedIn: return "已确认当前登录"
        }
    }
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

    public func status() -> GoogleOneLoginState {
        guard let executable else { return .unavailable }
        guard let help = runner.run(executable: executable, arguments: ["login", "--help"], timeout: 3)
        else { return .failed }
        guard help.exitCode == 0, (help.stdoutString + "\n" + help.stderrString)
            .split(whereSeparator: { $0.isWhitespace }).contains("--status") else { return .unsupported }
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
        guard let usage = runner.run(executable: executable, arguments: ["usage", "--help"], timeout: 3)
        else { return .failed }
        guard usage.exitCode == 0, (usage.stdoutString + "\n" + usage.stderrString)
            .split(whereSeparator: { $0.isWhitespace }).contains("--json") else { return .unsupported }
        return .signedIn(identity)
    }
}

public enum GoogleOneSwitchError: Error, CustomStringConvertible {
    case managedByClient
    public var description: String { "请在官方 Antigravity 客户端切换账号后重新导入" }
}
