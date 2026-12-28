import CryptoKit
import Foundation

// MARK: - ProviderAccountAuthorizationState

/// 账号授权状态. 与 CodexAuthorizationState 保持一致语义.
public enum ProviderAccountAuthorizationState: String, Codable, Sendable, Equatable {
    case needsReauthorization
    case connected
    case revoked
}

// MARK: - ProviderAccountIndex

/// 通用多账号索引 (Keychain item value).
/// 与 CodexAccountIndex 结构对齐, 适用于所有 provider.
/// 不保存 token, 只保存元数据与状态.
public struct ProviderAccountIndex: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public struct Entry: Codable, Equatable, Sendable {
        public let accountID: String
        /// Keychain per-account 键的 hash 部分: SHA-256(accountID) 前 16 位 hex.
        public let credentialKeyHash: String
        public var displayName: String
        public var authorizationState: ProviderAccountAuthorizationState

        public init(
            accountID: String,
            credentialKeyHash: String,
            displayName: String,
            authorizationState: ProviderAccountAuthorizationState
        ) {
            self.accountID = accountID
            self.credentialKeyHash = credentialKeyHash
            self.displayName = displayName
            self.authorizationState = authorizationState
        }
    }

    public let schemaVersion: Int
    public var accounts: [Entry]

    public init(
        schemaVersion: Int = ProviderAccountIndex.schemaVersion,
        accounts: [Entry] = []
    ) {
        self.schemaVersion = schemaVersion
        self.accounts = accounts
    }

    public func entry(for accountID: String) -> Entry? {
        accounts.first { $0.accountID == accountID }
    }
}

// MARK: - ProviderAccountRecord

/// 通用单账号凭证记录 (Keychain item value).
/// provider 特定凭证以 JSON 字符串保存在 `credentialJSON` 中,
/// 格式与旧单条 Keychain 条目一致 (Kimi: {"access_token","refresh_token"},
/// DeepSeek: 纯 API key 字符串, 火山: 两条字符串分别保存, 等).
/// 简单凭证 (DeepSeek API key, 火山 AK/SK) 直接用 credentialJSON 存原始值;
/// 复杂凭证 (Kimi/Claude/Grok OAuth JSON) 存 JSON 字符串.
public struct ProviderAccountRecord: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public let schemaVersion: Int
    public let accountID: String
    public var displayName: String
    /// 凭证本体 (provider 特定格式, 不在此结构内解析).
    public var credentialJSON: String
    public var authorizationState: ProviderAccountAuthorizationState
    public var updatedAt: Date

    public init(
        schemaVersion: Int = ProviderAccountRecord.schemaVersion,
        accountID: String,
        displayName: String,
        credentialJSON: String,
        authorizationState: ProviderAccountAuthorizationState = .needsReauthorization,
        updatedAt: Date
    ) {
        self.schemaVersion = schemaVersion
        self.accountID = accountID
        self.displayName = displayName
        self.credentialJSON = credentialJSON
        self.authorizationState = authorizationState
        self.updatedAt = updatedAt
    }
}

// MARK: - ProviderAccountKeys

/// 通用多账号 Keychain 键命名.
/// index:  `<provider>:account-index`
/// record: `<provider>:account:<sha256(accountID)[:16]>`
public enum ProviderAccountKeys {
    /// index 键.
    public static func indexKey(for provider: SubscriptionProviderID) -> String {
        "\(provider.rawValue):account-index"
    }

    /// per-account record 键.
    public static func recordKey(
        for provider: SubscriptionProviderID, accountID: String
    ) -> String {
        "\(provider.rawValue):account:\(sha256Hex(accountID))"
    }

    /// SHA-256 前 16 位 hex.
    public static func sha256Hex(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// 从旧单条 Keychain 键列表中识别 provider.
    /// 返回该 provider 的全部旧键 (供迁移读取).
    public static func legacyKeys(for provider: SubscriptionProviderID) -> [String] {
        switch provider {
        case .kimi:
            return [SubscriptionCredentialAccount.kimiAPIKey]
        case .deepseek:
            return [SubscriptionCredentialAccount.deepseekAPIKey]
        case .volcengine:
            return [
                SubscriptionCredentialAccount.volcengineAccessKey,
                SubscriptionCredentialAccount.volcengineSecretKey,
            ]
        case .zhipu:
            return [
                SubscriptionCredentialAccount.zhipuAPIKey,
                SubscriptionCredentialAccount.zhipuBaseURL,
            ]
        case .codex:
            // Codex 已有独立的多账号体系, 不走通用迁移.
            return []
        case .claude:
            return [SubscriptionCredentialAccount.claudeOAuth]
        case .grok:
            return [SubscriptionCredentialAccount.grokOAuth]
        case .opencodeGo:
            return [SubscriptionCredentialAccount.opencodeGoOAuth]
        case .stepfun:
            // C278: 旧单条网页登录令牌不迁移, 由启动清理自动删除.
            return []
        case .jev:
            return [SubscriptionCredentialAccount.jevAPIKey]
        case .cline:
            return [SubscriptionCredentialAccount.clineAPIKey]
        case .grokBot:
            // T39 新增 provider, 自始即走多账号存储, 无旧单条键.
            return []
        case .ollama:
            return [SubscriptionCredentialAccount.ollamaAPIKey]
        case .googleOne:
            // T63 新增 provider, 自始即走多账号存储, 无旧单条键.
            return []
        case .codebuddy:
            // T66 零配置跟随 provider, 令牌不落盘, 无旧单条键.
            return []
        }
    }
}

// MARK: - ProviderAccountIDGenerator

/// 各 provider 的 accountID 生成规则.
/// 在同一 provider 内唯一, 用于 index 去重和 Keychain 键命名.
public enum ProviderAccountIDGenerator {
    /// DeepSeek: API key 前 8 位.
    public static func deepseekAccountID(apiKey: String) -> String {
        String(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
    }

    /// 火山引擎: AccessKey 前 8 位.
    public static func volcengineAccountID(accessKey: String) -> String {
        String(accessKey.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
    }

    /// 智谱: API key 前 8 位.
    public static func zhipuAccountID(apiKey: String) -> String {
        String(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
    }

    /// Kimi: API key 前 8 位.
    public static func kimiAccountID(apiKey: String) -> String {
        String(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
    }

    /// Claude: accessToken SHA-256 前 16 位.
    public static func claudeAccountID(accessToken: String) -> String {
        ProviderAccountKeys.sha256Hex(accessToken)
    }

    /// Grok: key SHA-256 前 16 位.
    public static func grokAccountID(key: String) -> String {
        ProviderAccountKeys.sha256Hex(key)
    }

    /// OpenCode: API Key SHA-256 前 16 位 (C204: apiKey 为身份字段).
    public static func opencodeGoAccountID(apiKey: String) -> String {
        ProviderAccountKeys.sha256Hex(apiKey)
    }

    /// Google One AI: `sha256(lowercase(email))` 前 16 位 (T63 / design/02 规则 22).
    public static func googleOneAccountID(email: String) -> String {
        ProviderAccountKeys.sha256Hex(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// StepFun: API Key SHA-256 前 16 位 (C278).
    public static func stepfunAccountID(apiKey: String) -> String {
        ProviderAccountKeys.sha256Hex(apiKey)
    }

    /// TypeSafe Jev: API key SHA-256 前 16 位.
    public static func jevAccountID(apiKey: String) -> String {
        ProviderAccountKeys.sha256Hex(apiKey)
    }

    /// Cline / ClinePass: API key SHA-256 前 16 位.
    public static func clineAccountID(apiKey: String) -> String {
        ProviderAccountKeys.sha256Hex(apiKey)
    }

    /// Ollama: API Key SHA-256 前 16 位 (T41).
    public static func ollamaAccountID(apiKey: String) -> String {
        ProviderAccountKeys.sha256Hex(apiKey)
    }
}

// MARK: - ProviderAccountSummary

/// 非敏感账号摘要, 供设置页渲染账号列表. 不携带任何凭证.
public struct ProviderAccountSummary: Codable, Equatable, Sendable {
    public let accountID: String
    public let displayName: String
    public let authorizationState: ProviderAccountAuthorizationState

    public init(
        accountID: String,
        displayName: String,
        authorizationState: ProviderAccountAuthorizationState
    ) {
        self.accountID = accountID
        self.displayName = displayName
        self.authorizationState = authorizationState
    }
}

// MARK: - ProviderAccountStore

/// 账号索引与记录的结构化错误 (C046).
///
/// 损坏必须可区分于「不存在」: 前者会让调用方在保存时覆盖写空索引,
/// 导致遗留记录成为不可达孤儿。
public enum ProviderAccountStoreError: Error, Equatable {
    case indexCorrupted(provider: String)
    case recordCorrupted(provider: String, accountID: String)
    case accountNotFound(provider: String, accountID: String)
}

/// 通用多账号凭证存储. 按 provider 实例化, 管理 index + per-account record.
///
/// Codex 不使用本类 (已有独立的 CodexCredentialStore).
/// 其余 6 个 provider 共用本类, 凭证格式由调用方按 provider 约定组装.
public final class ProviderAccountStore: @unchecked Sendable {
    public let provider: SubscriptionProviderID
    private let credentialStore: CredentialStore

    public init(
        provider: SubscriptionProviderID,
        credentialStore: CredentialStore
    ) {
        self.provider = provider
        self.credentialStore = credentialStore
    }

    // MARK: - Index

    /// 加载账号索引; 不存在返回空索引.
    public func loadIndex() throws -> ProviderAccountIndex {
        guard let raw = try credentialStore.loadCredential(
            forAccount: ProviderAccountKeys.indexKey(for: provider),
            intent: .automatic
        ), !raw.isEmpty else {
            return ProviderAccountIndex()
        }
        guard let data = raw.data(using: .utf8) else {
            return ProviderAccountIndex()
        }
        // C046: 解码失败必须抛错而非返回空索引 —— 空索引会被后续 saveIndex
        // 覆盖写回, 使遗留 Keychain 记录变成不可达的孤儿 (账号无声消失)。
        do {
            return try JSONDecoder().decode(ProviderAccountIndex.self, from: data)
        } catch {
            throw ProviderAccountStoreError.indexCorrupted(provider: provider.rawValue)
        }
    }

    /// 保存账号索引.
    public func saveIndex(_ index: ProviderAccountIndex) throws {
        let data = try JSONEncoder().encode(index)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try credentialStore.saveCredential(
            json,
            forAccount: ProviderAccountKeys.indexKey(for: provider),
            intent: .automatic
        )
    }

    // MARK: - Record

    /// 加载单账号凭证记录; 不存在返回 nil, 内容损坏抛错 (C046)。
    public func loadRecord(for accountID: String) throws -> ProviderAccountRecord? {
        let key = ProviderAccountKeys.recordKey(for: provider, accountID: accountID)
        guard let raw = try credentialStore.loadCredential(
            forAccount: key,
            intent: .automatic
        ),
              !raw.isEmpty else {
            return nil
        }
        guard let data = raw.data(using: .utf8) else { return nil }
        do {
            return try JSONDecoder().decode(ProviderAccountRecord.self, from: data)
        } catch {
            throw ProviderAccountStoreError.recordCorrupted(
                provider: provider.rawValue,
                accountID: accountID
            )
        }
    }

    /// 保存单账号凭证记录.
    public func saveRecord(_ record: ProviderAccountRecord) throws {
        let data = try JSONEncoder().encode(record)
        guard let json = String(data: data, encoding: .utf8) else { return }
        let key = ProviderAccountKeys.recordKey(for: provider, accountID: record.accountID)
        try credentialStore.saveCredential(
            json,
            forAccount: key,
            intent: .automatic
        )
    }

    /// 删除单账号凭证记录.
    public func deleteRecord(for accountID: String) throws {
        let key = ProviderAccountKeys.recordKey(for: provider, accountID: accountID)
        try credentialStore.deleteCredential(
            forAccount: key,
            intent: .automatic
        )
    }

    // MARK: - 高层操作

    /// 添加账号: 写入 record, 更新 index. 重复 accountID 返回 false.
    public func addAccount(
        accountID: String,
        displayName: String,
        credentialJSON: String,
        now: Date = Date()
    ) throws -> Bool {
        var index = try loadIndex()
        guard index.entry(for: accountID) == nil else {
            return false
        }
        let record = ProviderAccountRecord(
            accountID: accountID,
            displayName: displayName,
            credentialJSON: credentialJSON,
            authorizationState: .needsReauthorization,
            updatedAt: now
        )
        try saveRecord(record)
        index.accounts.append(ProviderAccountIndex.Entry(
            accountID: accountID,
            credentialKeyHash: ProviderAccountKeys.sha256Hex(accountID),
            displayName: displayName,
            authorizationState: .needsReauthorization
        ))
        try saveIndex(index)
        return true
    }

    /// 移除账号: 删除 record, 从 index 移除条目.
    public func removeAccount(accountID: String) throws {
        try deleteRecord(for: accountID)
        var index = try loadIndex()
        index.accounts.removeAll { $0.accountID == accountID }
        try saveIndex(index)
    }

    /// 移除全部账号: 删除全部 record 并清空 index.
    public func removeAllAccounts() throws {
        let index = try loadIndex()
        // C046: 删除失败必须上抛 —— 原实现 try? 吞错后仍清空索引并写回,
        // 遗留记录变成孤儿且调用方以为删除成功。
        var firstError: Error?
        for entry in index.accounts {
            do {
                try deleteRecord(for: entry.accountID)
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }
        if let firstError {
            throw firstError
        }
        var emptyIndex = index
        emptyIndex.accounts.removeAll()
        try saveIndex(emptyIndex)
    }

    /// 新增或更新账号凭证 (upsert).
    /// - 账号不存在: 新增 record + index 条目.
    /// - 账号已存在: 更新 credentialJSON, **保留现有 displayName** (T18:
    ///   重复粘贴同一凭证不得覆盖用户自定义名称).
    /// 用于"更换凭证"场景 (重新粘贴 / 重新导入).
    public func upsertAccount(
        accountID: String,
        displayName: String,
        credentialJSON: String,
        now: Date = Date()
    ) throws {
        var index = try loadIndex()
        if let idx = index.accounts.firstIndex(where: { $0.accountID == accountID }) {
            // 已存在: 更新 record 与 index 元数据, 保留授权状态与用户名称.
            let preservedName = index.accounts[idx].displayName
            if var record = try loadRecord(for: accountID) {
                record.credentialJSON = credentialJSON
                record.displayName = preservedName
                record.updatedAt = now
                try saveRecord(record)
            } else {
                let record = ProviderAccountRecord(
                    accountID: accountID,
                    displayName: preservedName,
                    credentialJSON: credentialJSON,
                    authorizationState: index.accounts[idx].authorizationState,
                    updatedAt: now
                )
                try saveRecord(record)
            }
            index.accounts[idx].displayName = preservedName
            try saveIndex(index)
        } else {
            // 不存在: 走 addAccount (新增).
            _ = try addAccount(
                accountID: accountID,
                displayName: displayName,
                credentialJSON: credentialJSON,
                now: now
            )
        }
    }

    /// 生成该 Provider 新建账号的默认显示名 («账号 N», 最小未占用序号).
    public func makeDefaultDisplayName() throws -> String {
        let index = try loadIndex()
        return ProviderAccountNaming.defaultDisplayName(
            for: provider,
            existingDisplayNames: index.accounts.map(\.displayName)
        )
    }

    /// C278: 删除 StepFun 旧网页登录令牌账号 (非新 API Key 形状), 保留新形状与其他 Provider.
    /// 返回删除的账号数. 只允许在 `.stepfun` store 上调用.
    @discardableResult
    public func purgeLegacyStepFunAccounts() throws -> Int {
        guard provider == .stepfun else { return 0 }
        var index = try loadIndex()
        guard !index.accounts.isEmpty else { return 0 }
        var kept: [ProviderAccountIndex.Entry] = []
        var removed = 0
        for entry in index.accounts {
            let record: ProviderAccountRecord?
            do {
                record = try loadRecord(for: entry.accountID)
            } catch {
                // 损坏 record 不擅自删除, 留给上层按损坏语义处理.
                kept.append(entry)
                continue
            }
            if let record, StepFunCredential.apiKey(from: record.credentialJSON) != nil {
                kept.append(entry)
                continue
            }
            if record != nil {
                try deleteRecord(for: entry.accountID)
            }
            removed += 1
        }
        if removed > 0 {
            index.accounts = kept
            try saveIndex(index)
        }
        return removed
    }

    /// 重命名账号 (T18): 只改显示名, 保留凭据、授权状态与 accountID.
    /// 先写 record 再写 index; 任一步失败上抛, 调用方不得假装成功.
    public func renameAccount(
        accountID: String,
        displayName: String,
        now: Date = Date()
    ) throws {
        var index = try loadIndex()
        guard let idx = index.accounts.firstIndex(where: { $0.accountID == accountID }) else {
            throw ProviderAccountStoreError.accountNotFound(
                provider: provider.rawValue,
                accountID: accountID
            )
        }
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ProviderAccountNamingError.empty
        }
        guard ProviderAccountNaming.fitsCollectorLimit(trimmed) else {
            throw ProviderAccountNamingError.tooLong
        }
        if var record = try loadRecord(for: accountID) {
            record.displayName = trimmed
            record.updatedAt = now
            try saveRecord(record)
        }
        index.accounts[idx].displayName = trimmed
        try saveIndex(index)
    }

    /// 更新账号状态.
    public func updateAuthorizationState(
        _ state: ProviderAccountAuthorizationState,
        for accountID: String,
        now: Date = Date()
    ) throws {
        var index = try loadIndex()
        guard let idx = index.accounts.firstIndex(where: { $0.accountID == accountID }) else {
            return
        }
        index.accounts[idx].authorizationState = state
        try saveIndex(index)

        if var record = try loadRecord(for: accountID) {
            record.authorizationState = state
            record.updatedAt = now
            try saveRecord(record)
        }
    }

    /// 是否至少有一个 connected 账号.
    public func hasConnectedAccount() throws -> Bool {
        let index = try loadIndex()
        return index.accounts.contains { $0.authorizationState == .connected }
    }

    /// 账号数量.
    public func accountCount() throws -> Int {
        try loadIndex().accounts.count
    }

    /// 全部账号的非敏感摘要 (供设置页渲染).
    public func summaries() throws -> [ProviderAccountSummary] {
        try summaries(from: loadIndex())
    }

    /// 从已加载的 index 构造摘要, 避免重复读 Keychain.
    public func summaries(from index: ProviderAccountIndex) -> [ProviderAccountSummary] {
        index.accounts.map { entry in
            ProviderAccountSummary(
                accountID: entry.accountID,
                displayName: entry.displayName,
                authorizationState: entry.authorizationState
            )
        }
    }

    // MARK: - 旧凭证迁移

    /// 检测旧单条 Keychain 凭证, 迁移为 account-index + record.
    /// 迁移只读取不删除旧键; 调用方在迁移成功后清理旧键.
    /// 已有 index 的 provider 跳过 (用户已手动添加新账号).
    /// 旧键不完整时跳过该 provider, 不创建不完整 index.
    /// 返回是否执行了迁移 (供调用方决定是否清理旧键).
    public func migrateLegacyAccountsIfNeeded(
        legacyKeys: [String]
    ) throws -> Bool {
        guard !legacyKeys.isEmpty else { return false }

        // 已有 index 则跳过 (可能已由其他路径迁移)
        let index = try loadIndex()
        if !index.accounts.isEmpty {
            return false
        }

        // 收集旧键值; 任一缺失则跳过该 provider
        var legacyValues: [String] = []
        for key in legacyKeys {
            guard let value = try credentialStore.loadCredential(
                forAccount: key,
                intent: .automatic
            ),
                  !value.isEmpty else {
                return false
            }
            legacyValues.append(value)
        }

        // 按 provider 格式组装 accountID / displayName / credentialJSON
        // T18: 迁移产生的新账号同样使用统一默认名「账号 N」.
        func defaultName() -> String {
            ProviderAccountNaming.defaultDisplayName(
                for: provider,
                existingDisplayNames: []
            )
        }
        let (accountID, displayName, credentialJSON): (String, String, String)
        switch provider {
        case .kimi:
            let key = legacyValues[0]
            accountID = ProviderAccountIDGenerator.kimiAccountID(apiKey: key)
            displayName = defaultName()
            credentialJSON = key
        case .deepseek:
            let key = legacyValues[0]
            accountID = ProviderAccountIDGenerator.deepseekAccountID(apiKey: key)
            displayName = defaultName()
            credentialJSON = key
        case .volcengine:
            let ak = legacyValues[0]
            let sk = legacyValues[1]
            accountID = ProviderAccountIDGenerator.volcengineAccountID(accessKey: ak)
            displayName = defaultName()
            let dict: [String: String] = ["accessKey": ak, "secretKey": sk]
            let data = (try? JSONSerialization.data(
                withJSONObject: dict, options: [.sortedKeys]
            )) ?? Data()
            credentialJSON = String(data: data, encoding: .utf8) ?? "{}"
        case .zhipu:
            let apiKey = legacyValues[0]
            let baseURL = legacyValues[1]
            accountID = ProviderAccountIDGenerator.zhipuAccountID(apiKey: apiKey)
            displayName = defaultName()
            let dict: [String: String] = ["api_key": apiKey, "base_url": baseURL]
            let data = (try? JSONSerialization.data(
                withJSONObject: dict, options: [.sortedKeys]
            )) ?? Data()
            credentialJSON = String(data: data, encoding: .utf8) ?? "{}"
        case .claude:
            let token = legacyValues[0]
            let access = Self.jsonStringField(
                in: token, path: ["claudeAiOauth", "accessToken"]
            ) ?? token
            accountID = ProviderAccountIDGenerator.claudeAccountID(accessToken: access)
            displayName = defaultName()
            credentialJSON = token
        case .grok:
            let token = legacyValues[0]
            let key = Self.grokKeyFromJSON(token) ?? token
            accountID = ProviderAccountIDGenerator.grokAccountID(key: key)
            displayName = defaultName()
            credentialJSON = token
        case .opencodeGo:
            let token = legacyValues[0]
            let apiKey = Self.jsonStringField(
                in: token, path: ["apiKey"]
            ) ?? token
            accountID = ProviderAccountIDGenerator.opencodeGoAccountID(apiKey: apiKey)
            displayName = defaultName()
            credentialJSON = token
        case .stepfun:
            // C278: 旧单条网页登录令牌不迁移 (legacyKeys 已为空, 上方提前返回).
            return false
        case .jev:
            let key = legacyValues[0]
            accountID = ProviderAccountIDGenerator.jevAccountID(apiKey: key)
            displayName = defaultName()
            credentialJSON = key
        case .cline:
            let key = legacyValues[0]
            accountID = ProviderAccountIDGenerator.clineAccountID(apiKey: key)
            displayName = defaultName()
            credentialJSON = key
        case .codex:
            return false // Codex 已有独立的多账号体系
        case .grokBot:
            return false // 无旧单条键 (legacyKeys 为空, 上方已提前返回)
        case .ollama:
            let key = legacyValues[0]
            accountID = ProviderAccountIDGenerator.ollamaAccountID(apiKey: key)
            displayName = defaultName()
            credentialJSON = key
        case .googleOne:
            return false
        case .codebuddy:
            return false
        }

        let added = try addAccount(
            accountID: accountID,
            displayName: displayName,
            credentialJSON: credentialJSON
        )
        if added {
            try updateAuthorizationState(.connected, for: accountID)
        }
        return true
    }

    /// 从 JSON 字符串按路径提取 String 字段 (含嵌套 dict); 失败返回 nil.
    private static func jsonStringField(in json: String, path: [String]) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              var current = object as? [String: Any] else {
            return nil
        }
        for (index, key) in path.enumerated() {
            if index == path.count - 1 {
                return current[key] as? String
            }
            guard let next = current[key] as? [String: Any] else { return nil }
            current = next
        }
        return nil
    }

    /// Grok auth.json: 任意 scope 条目中的 key 字段.
    private static func grokKeyFromJSON(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            return nil
        }
        for (_, value) in dict {
            guard let entry = value as? [String: Any],
                  let key = entry["key"] as? String,
                  !key.isEmpty else { continue }
            return key
        }
        return nil
    }
}
