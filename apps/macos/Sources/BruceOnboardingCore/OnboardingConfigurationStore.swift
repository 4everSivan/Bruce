import Foundation

// MARK: - OnboardingConfigurationStore

/// 非敏感配置的原子读写. 文件权限 0600. 落到统一的 `AtomicJSONStore`.
public final class OnboardingConfigurationStore: @unchecked Sendable {
    private let configURL: URL
    private let fileManager: FileManager
    private let atomicStore: AtomicJSONStore
    private let queue = DispatchQueue(label: "Bruce.onboarding-config")

    public init(configDirectory: URL, fileManager: FileManager = .default) throws {
        self.fileManager = fileManager
        self.configURL = configDirectory
            .appendingPathComponent("onboarding-v1.json")
        self.atomicStore = AtomicJSONStore(
            fileManager: fileManager,
            filePermissions: 0o600,
            dirPermissions: 0o700
        )
        try ensureDirectory(at: configDirectory)
    }

    public convenience init() throws {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let configDir = appSupport
            .appendingPathComponent("Bruce", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
        try self.init(configDirectory: configDir)
    }

    /// 读取配置. 文件不存在返回空配置. schema 版本不匹配返回 nil.
    public func load() -> OnboardingConfiguration? {
        queue.sync {
            let result = atomicStore.read(
                OnboardingConfiguration.self,
                from: configURL
            )
            switch result {
            case .loaded(let config):
                // 未知新 schema -> 安全拒绝 (不回滚, 避免降回旧结构).
                guard config.schemaVersion <= OnboardingConfiguration.currentSchemaVersion else {
                    return nil
                }
                return config
            case .missing:
                return OnboardingConfiguration()
            case .incompatible:
                // 高版本 schema: 保守拒绝, 不回滚 (避免降回旧结构).
                return nil
            case .unreadable:
                // 无法证明旧配置中没有受保护订阅，必须拒绝加载。
                return nil
            case .corrupt:
                // 旧备份可能早于出口保护配置，不能自动回滚导致受管订阅放行。
                return nil
            }
        }
    }

    /// 原子写入配置: 由 `AtomicJSONStore` 统一临时文件 -> 同步 -> 重读校验 ->
    /// 原子替换, 并备份上一版本以支持回滚.
    public func save(_ config: OnboardingConfiguration) throws {
        try queue.sync {
            switch atomicStore.read(OnboardingConfiguration.self, from: configURL) {
            case .missing:
                break
            case .loaded(let current):
                guard current.schemaVersion <= OnboardingConfiguration.currentSchemaVersion else {
                    throw AtomicJSONStore.AtomicJSONStoreError.storageFailure
                }
            case .incompatible, .unreadable, .corrupt:
                // 保留损坏现场及备份，不能由默认配置覆盖后丢失保护规则。
                throw AtomicJSONStore.AtomicJSONStoreError.storageFailure
            }
            var stored = config
            if !stored.egressGroups.groups.isEmpty {
                stored.schemaVersion = OnboardingConfiguration.currentSchemaVersion
            }
            try atomicStore.write(
                stored,
                to: configURL,
                validate: { reread in
                    guard reread == stored else {
                        throw AtomicJSONStore.AtomicJSONStoreError.storageFailure
                    }
                },
                backupPrevious: true
            )
        }
    }

    private func ensureDirectory(at url: URL) throws {
        try atomicStore.prepareDirectory(at: url)
    }
}
