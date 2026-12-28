import BruceAppCore
import BruceOnboardingCore
import Foundation

// 各测试目标共用的替身。原先放在生产目标里, 随正式应用一起编译 (C311 移出)。

/// 内存凭据库。
public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    public func saveCredential(_ value: String, forAccount account: String) throws {
        lock.lock()
        storage[account] = value
        lock.unlock()
    }

    public func loadCredential(forAccount account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[account]
    }

    public func deleteCredential(forAccount account: String) throws {
        lock.lock()
        storage[account] = nil
        lock.unlock()
    }
}

/// 确定性外部读取器: 只记录来源和意图, 不打印值。
public final class InMemoryExternalCredentialReader: ExternalCredentialReader,
    @unchecked Sendable
{
    private let lock = NSLock()
    private var storage: [KeychainExternalSource: String]
    private var requests: [(KeychainExternalSource, KeychainAccessIntent)] = []

    public init(
        values: [KeychainExternalSource: String] = [:]
    ) {
        self.storage = values
    }

    public func read(
        source: KeychainExternalSource,
        intent: KeychainAccessIntent
    ) throws -> String? {
        lock.lock()
        requests.append((source, intent))
        let value = storage[source]
        lock.unlock()
        return value
    }

    public func requestedSources() -> [KeychainExternalSource] {
        lock.lock()
        defer { lock.unlock() }
        return requests.map { $0.0 }
    }
}


/// 模拟开机自启动服务。
public final class MockLaunchAtLoginService: LaunchAtLoginServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: LaunchAtLoginStatus
    private var _registerCallCount = 0
    private var _unregisterCallCount = 0
    private var _openSettingsCallCount = 0
    public var shouldThrowOnRegister: Error?
    public var shouldThrowOnUnregister: Error?

    public init(status: LaunchAtLoginStatus = .notRegistered) {
        self._status = status
    }

    public var status: LaunchAtLoginStatus {
        lock.lock()
        defer { lock.unlock() }
        return _status
    }

    public var registerCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _registerCallCount
    }

    public var unregisterCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _unregisterCallCount
    }

    public var openSettingsCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _openSettingsCallCount
    }

    public func setStatus(_ newStatus: LaunchAtLoginStatus) {
        lock.lock()
        defer { lock.unlock() }
        _status = newStatus
    }

    public func register() throws {
        lock.lock()
        _registerCallCount += 1
        let error = shouldThrowOnRegister
        lock.unlock()

        if let error {
            throw error
        }
        lock.lock()
        _status = .enabled
        lock.unlock()
    }

    public func unregister() throws {
        lock.lock()
        _unregisterCallCount += 1
        let error = shouldThrowOnUnregister
        lock.unlock()

        if let error {
            throw error
        }
        lock.lock()
        _status = .notRegistered
        lock.unlock()
    }

    public func openSystemSettings() {
        lock.lock()
        _openSettingsCallCount += 1
        lock.unlock()
    }
}
