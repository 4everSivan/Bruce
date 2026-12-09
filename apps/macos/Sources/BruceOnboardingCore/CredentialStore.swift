import Foundation

// MARK: - CredentialStore

/// 凭证存储协议. 系统实现使用 macOS Keychain, 测试使用内存 fake.
public protocol CredentialStore: Sendable {
    /// 通用 account 读写, 供订阅 provider 凭证使用.
    func saveCredential(_ value: String, forAccount account: String) throws
    func loadCredential(forAccount account: String) throws -> String?
    func deleteCredential(forAccount account: String) throws
    /// 配置该 store 管理的 Keychain 项目访问 ACL, 返回处理的项目数.
    /// 非 macOS Keychain fake 默认无副作用, 便于纯逻辑测试.
    func configureKeychainAccess() throws -> Int
}

/// 支持区分自动访问和用户主动操作的凭证存储.
/// 保留 `CredentialStore` 的旧方法, 让测试 fake 和外部调用方可以渐进迁移.
public protocol IntentAwareCredentialStore: CredentialStore {
    func saveCredential(
        _ value: String,
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws
    func loadCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws -> String?
    func deleteCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws
}

public extension CredentialStore {
    func configureKeychainAccess() throws -> Int {
        0
    }

    func saveCredential(
        _ value: String,
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws {
        if let intentAware = self as? any IntentAwareCredentialStore {
            try intentAware.saveCredential(value, forAccount: account, intent: intent)
        } else {
            try saveCredential(value, forAccount: account)
        }
    }

    func loadCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws -> String? {
        if let intentAware = self as? any IntentAwareCredentialStore {
            return try intentAware.loadCredential(forAccount: account, intent: intent)
        }
        return try loadCredential(forAccount: account)
    }

    func deleteCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws {
        if let intentAware = self as? any IntentAwareCredentialStore {
            try intentAware.deleteCredential(forAccount: account, intent: intent)
        } else {
            try deleteCredential(forAccount: account)
        }
    }
}

// MARK: - InMemoryCredentialStore

/// 内存 fake, 用于测试.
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
