import Foundation
import LocalAuthentication
import Security

// MARK: - KeychainCredentialStore

enum KeychainQueryOperation: Equatable {
    case copyMatching
    case mutation
}

/// macOS Keychain 实现.
/// 保存为 update 优先的原子语义: 不先删后加, 添加失败不会丢失原凭证.
public final class KeychainCredentialStore: IntentAwareCredentialStore, @unchecked Sendable {
    public static let legacyService = "com.bruce.dashboard.credentials"
    public static let defaultService = "com.bruce.dashboard.credentials.v2"

    private let service: String
    private let accessController: KeychainAccessController

    public init(
        service: String = KeychainCredentialStore.defaultService,
        accessController: KeychainAccessController = KeychainAccessController()
    ) {
        self.service = service
        self.accessController = accessController
    }

    static func currentQuery(
        service: String,
        account: String
    ) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    /// User-triggered setup first enumerates metadata. Requesting all item data
    /// together with `kSecMatchLimitAll` is rejected by macOS Keychain with
    /// `errSecParam` on legacy login-Keychain items.
    static func legacyListQuery(context: LAContext) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.legacyService,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        Self.applyAuthenticationPolicy(
            to: &query,
            intent: .userInitiated,
            operation: .copyMatching,
            context: context
        )
        return query
    }

    /// Read one legacy item at a time so macOS can authenticate the protected
    /// data while reusing the single setup LAContext.
    static func legacyDataQuery(
        account: String,
        context: LAContext
    ) -> [String: Any] {
        var query = Self.currentQuery(
            service: Self.legacyService,
            account: account
        )
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        Self.applyAuthenticationPolicy(
            to: &query,
            intent: .userInitiated,
            operation: .copyMatching,
            context: context
        )
        return query
    }

    private func currentQuery(forAccount account: String) -> [String: Any] {
        Self.currentQuery(service: service, account: account)
    }

    public func saveCredential(_ value: String, forAccount account: String) throws {
        try saveCredential(value, forAccount: account, intent: .automatic)
    }

    public func saveCredential(
        _ value: String,
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws {
        try requireAccess(intent)
        let data = Data(value.utf8)

        let baseQuery = currentQuery(forAccount: account)

        if intent == .automatic {
            try saveAutomatically(
                data: data,
                baseQuery: baseQuery
            )
            return
        }

        var interactiveQuery = baseQuery
        Self.applyAuthenticationPolicy(
            to: &interactiveQuery,
            intent: intent,
            operation: .mutation
        )
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data
        ]

        // 优先 SecItemUpdate: 已存在则就地更新, 不经过删除窗口
        var status = SecItemUpdate(
            interactiveQuery as CFDictionary, updateAttributes as CFDictionary
        )
        if status == errSecItemNotFound {
            // 不存在才添加; 并发下撞见重复项则回退 update
            var addQuery = interactiveQuery
            addQuery[kSecValueData as String] = data
            // 新 namespace 只由当前 App 创建和读取; Collector 只消费 stdin
            // 注入值, 不直接读取该 service.
            status = SecItemAdd(addQuery as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(
                    interactiveQuery as CFDictionary, updateAttributes as CFDictionary
                )
            }
        }
        guard status == errSecSuccess else {
            throw saveError(status: status, intent: intent)
        }
    }

    private func saveAutomatically(
        data: Data,
        baseQuery: [String: Any]
    ) throws {
        var probeQuery = baseQuery
        probeQuery[kSecReturnAttributes as String] = true
        probeQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        Self.applyAuthenticationPolicy(
            to: &probeQuery,
            intent: .automatic,
            operation: .copyMatching
        )

        var probeResult: CFTypeRef?
        let probeStatus = SecItemCopyMatching(
            probeQuery as CFDictionary,
            &probeResult
        )
        switch probeStatus {
        case errSecSuccess:
            var updateQuery = baseQuery
            Self.applyAuthenticationPolicy(
                to: &updateQuery,
                intent: .automatic,
                operation: .mutation
            )
            let status = SecItemUpdate(
                updateQuery as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            guard status == errSecSuccess else {
                throw saveError(status: status, intent: .automatic)
            }
        case errSecItemNotFound:
            // `UISkip` also hides legacy items that need UI. Add first in this
            // branch; duplicate means an inaccessible legacy item exists, so
            // fail closed instead of letting SecItemUpdate open a prompt.
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            let status = SecItemAdd(addQuery as CFDictionary, nil)
            if status == errSecDuplicateItem {
                accessController.markBlocked()
                throw KeychainError.accessBlocked(
                    .bruceStore,
                    errSecInteractionNotAllowed
                )
            }
            guard status == errSecSuccess else {
                throw saveError(status: status, intent: .automatic)
            }
        default:
            throw saveError(status: probeStatus, intent: .automatic)
        }
    }

    /// 把旧 login Keychain 中的 Bruce 项目迁移到新的 Bruce namespace.
    /// 只在用户主动配置时读取旧项目, 并复用同一个认证上下文; 后台永远
    /// 不再触碰 legacy item. 旧项目不删除, 作为失败回滚副本保留.
    public func configureKeychainAccess() throws -> Int {
        // 一个上下文覆盖旧项目枚举和数据迁移. 旧 login Keychain 项目如果
        // 每次读取都创建新上下文, 会把一次配置放大成按项目重复认证.
        let authenticationContext = LAContext()
        authenticationContext.localizedReason =
            "Bruce 需要一次性配置钥匙串访问权限"

        let query = Self.legacyListQuery(context: authenticationContext)
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return 0
        }
        guard status == errSecSuccess else {
            throw KeychainAccessError.listFailed(status)
        }

        let items: [[String: Any]]
        if let array = result as? [[String: Any]] {
            items = array
        } else if let item = result as? [String: Any] {
            items = [item]
        } else {
            return 0
        }

        guard !items.isEmpty else {
            return 0
        }

        var migrated = 0
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String else {
                continue
            }

            let dataQuery = Self.legacyDataQuery(
                account: account,
                context: authenticationContext
            )
            var dataResult: CFTypeRef?
            let dataStatus = SecItemCopyMatching(
                dataQuery as CFDictionary,
                &dataResult
            )
            if dataStatus == errSecItemNotFound {
                continue
            }
            guard dataStatus == errSecSuccess,
                  let data = dataResult as? Data else {
                throw KeychainAccessError.listFailed(dataStatus)
            }

            var addQuery = Self.currentQuery(
                service: service,
                account: account
            )
            addQuery[kSecValueData as String] = data

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecDuplicateItem {
                var updateQuery = Self.currentQuery(
                    service: service,
                    account: account
                )
                Self.applyAuthenticationPolicy(
                    to: &updateQuery,
                    intent: .userInitiated,
                    operation: .mutation,
                    context: authenticationContext
                )
                let updateStatus = SecItemUpdate(
                    updateQuery as CFDictionary,
                    [kSecValueData as String: data] as CFDictionary
                )
                guard updateStatus == errSecSuccess else {
                    throw KeychainAccessError.updateFailed(updateStatus)
                }
            } else if addStatus != errSecSuccess {
                throw KeychainAccessError.updateFailed(addStatus)
            }
            migrated += 1
        }
        return migrated
    }

    public func loadCredential(forAccount account: String) throws -> String? {
        try loadCredential(forAccount: account, intent: .automatic)
    }

    public func loadCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws -> String? {
        try requireAccess(intent)
        var query = currentQuery(forAccount: account)
        query.merge([
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]) { _, new in new }
        Self.applyAuthenticationPolicy(
            to: &query,
            intent: intent,
            operation: .copyMatching
        )

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw loadError(status: status, intent: intent)
        }
        guard let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteCredential(forAccount account: String) throws {
        try deleteCredential(forAccount: account, intent: .automatic)
    }

    public func deleteCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws {
        try requireAccess(intent)
        let baseQuery = currentQuery(forAccount: account)

        if intent == .automatic {
            var probeQuery = baseQuery
            probeQuery[kSecReturnAttributes as String] = true
            probeQuery[kSecMatchLimit as String] = kSecMatchLimitOne
            Self.applyAuthenticationPolicy(
                to: &probeQuery,
                intent: .automatic,
                operation: .copyMatching
            )
            var probeResult: CFTypeRef?
            let probeStatus = SecItemCopyMatching(
                probeQuery as CFDictionary,
                &probeResult
            )
            // UISkip 会把需要 UI 的项目视为不可见. 此时不再调用
            // mutation API, 避免自动清理重新唤起系统授权.
            guard probeStatus == errSecSuccess else {
                if probeStatus == errSecItemNotFound {
                    return
                }
                throw deleteError(status: probeStatus, intent: intent)
            }
        }

        var query = baseQuery
        Self.applyAuthenticationPolicy(
            to: &query,
            intent: intent,
            operation: .mutation
        )

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw deleteError(status: status, intent: intent)
        }
    }

    private func requireAccess(_ intent: KeychainAccessIntent) throws {
        guard accessController.allows(
            source: .bruceStore,
            intent: intent
        ) else {
            if accessController.policy.state == .blocked {
                throw KeychainError.accessBlocked(
                    .bruceStore,
                    errSecInteractionNotAllowed
                )
            }
            throw KeychainError.notConfigured(.bruceStore)
        }
    }

    static func applyAuthenticationPolicy(
        to query: inout [String: Any],
        intent: KeychainAccessIntent,
        operation: KeychainQueryOperation,
        context: LAContext? = nil
    ) {
        switch intent {
        case .automatic:
            // 后台读取只允许立即返回, 绝不让 Security.framework 拉起
            // 认证 UI. UISkip 只对 SecItemCopyMatching 有效, mutation
            // 不得携带它.
            let context = context ?? LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
            if operation == .copyMatching {
                query[kSecUseAuthenticationUI as String] =
                    kSecUseAuthenticationUISkip
            }
        case .userInitiated:
            if let context {
                // Keep the system authentication UI available for an explicit
                // user action. Automatic operations set this to true above.
                context.interactionNotAllowed = false
                query[kSecUseAuthenticationContext as String] = context
            }
        }
    }

    private static func isAccessBlockedStatus(_ status: OSStatus) -> Bool {
        status == errSecInteractionNotAllowed
            || status == errSecAuthFailed
            || status == errSecUserCanceled
    }

    private func saveError(
        status: OSStatus,
        intent: KeychainAccessIntent
    ) -> KeychainError {
        if intent == .automatic && Self.isAccessBlockedStatus(status) {
            accessController.markBlocked()
            return .accessBlocked(.bruceStore, status)
        }
        return .saveFailed(status)
    }

    private func loadError(
        status: OSStatus,
        intent: KeychainAccessIntent
    ) -> KeychainError {
        if intent == .automatic && Self.isAccessBlockedStatus(status) {
            accessController.markBlocked()
            return .accessBlocked(.bruceStore, status)
        }
        return .loadFailed(status)
    }

    private func deleteError(
        status: OSStatus,
        intent: KeychainAccessIntent
    ) -> KeychainError {
        if intent == .automatic && Self.isAccessBlockedStatus(status) {
            accessController.markBlocked()
            return .accessBlocked(.bruceStore, status)
        }
        return .deleteFailed(status)
    }
}

// MARK: - KeychainError

public enum KeychainError: Error, Equatable {
    case notConfigured(KeychainAccessSource)
    case accessBlocked(KeychainAccessSource, OSStatus)
    case saveFailed(OSStatus)
    case loadFailed(OSStatus)
    case deleteFailed(OSStatus)
}

public enum KeychainAccessError: Error, Equatable {
    case accessControlCreationFailed
    case listFailed(OSStatus)
    case updateFailed(OSStatus)
}
