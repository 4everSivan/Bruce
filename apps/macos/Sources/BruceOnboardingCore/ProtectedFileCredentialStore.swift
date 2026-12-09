import Foundation
import Security

// MARK: - ProtectedFileCredentialStore

/// 文件凭据存储的错误面.
///
/// `corrupted` 是关键语义: 文件存在但无法读取/解码时, 读与写都必须失败并保留现场,
/// 严禁把损坏折叠为空 payload —— 空 payload 被写回会抹除其余全部凭据 (C042).
public enum ProtectedFileCredentialStoreError: Error, Equatable {
    /// 文件存在但无法读取或解码. `backupPath` 为损坏现场副本 (尽力而为, 可能为 nil).
    case corrupted(backupPath: String?)
    /// 读取文件本身失败 (瞬时 I/O 错误, 如 `EMFILE`): 文件可能完好, 不得挪走或视为损坏.
    case readFailed(String)
    /// 写入流程失败 (临时文件/属性设置/替换), 失败原因摘要.
    case writeFailed(String)
}

/// 本地受权限保护的文件凭据存储 (0600 POSIX 权限: -rw-------).
/// 专为本地优先设计, 避免 macOS Keychain 因 Ad-hoc 签名哈希变动而频繁弹出密码授权框.
/// 同时为后续 Windows (%LOCALAPPDATA%\Bruce\credentials.json) 和 Linux 跨平台提供统一的基础存储模型.
///
/// 写盘规格与 `AtomicJSONStore` 对齐: 创建即 0600 -> 写 -> fsync -> 重读校验 -> 备份 -> 原子替换 -> 复位 0600;
/// 任一步失败即抛错, 不做静默降级 (C042).
/// 删除写入后 `.bak` 同步为删除后的内容, 被删凭据不留在备份里; 损坏现场副本只保留最近一份 (C173).
public final class ProtectedFileCredentialStore: IntentAwareCredentialStore, @unchecked Sendable {
    public static let defaultDirectoryName = "Bruce"
    public static let defaultFileName = "credentials.json"

    private struct Payload: Codable {
        var version: Int = 1
        var credentials: [String: String] = [:]
    }

    /// `.bak` 的内容口径.
    private enum BackupContent {
        /// 覆盖写: 备份为替换前的上一版, 供新文件损坏时人工恢复.
        case previousVersion
        /// 删除写: 备份与替换后的新文件一致 —— 上一版恰好含被删凭据, 留作备份等于没删 (C173).
        case writtenVersion
    }

    public let fileURL: URL
    private let accessController: KeychainAccessController
    private let fallbackKeychainStore: KeychainCredentialStore?
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(
        fileURL: URL? = nil,
        accessController: KeychainAccessController = KeychainAccessController(),
        fallbackKeychainStore: KeychainCredentialStore? = nil,
        fileManager: FileManager = .default
    ) {
        self.accessController = accessController
        self.fallbackKeychainStore = fallbackKeychainStore
        self.fileManager = fileManager

        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent(Self.defaultDirectoryName, isDirectory: true)
                .appendingPathComponent(Self.defaultFileName, isDirectory: false)
        }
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
        lock.lock()
        defer { lock.unlock() }

        var payload = try loadPayloadLocked()
        payload.credentials[account] = value
        try writePayloadLocked(payload)
    }

    public func loadCredential(forAccount account: String) throws -> String? {
        try loadCredential(forAccount: account, intent: .automatic)
    }

    public func loadCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws -> String? {
        try requireAccess(intent)
        lock.lock()
        defer { lock.unlock() }

        var payload = try loadPayloadLocked()
        if let existing = payload.credentials[account] {
            return existing
        }

        // 本地文件未命中时, 尝试从既有 Keychain fallback 读取并自动迁移至文件
        if let fallbackKeychainStore,
           let result = try? fallbackKeychainStore.loadCredential(forAccount: account, intent: intent),
           !result.isEmpty {
            payload.credentials[account] = result
            // 迁移写盘失败不得吞错: 错误上抛以便调用方感知持久化未生效
            try writePayloadLocked(payload)
            return result
        }
        return nil
    }

    public func deleteCredential(forAccount account: String) throws {
        try deleteCredential(forAccount: account, intent: .automatic)
    }

    public func deleteCredential(
        forAccount account: String,
        intent: KeychainAccessIntent
    ) throws {
        try requireAccess(intent)
        lock.lock()
        defer { lock.unlock() }

        var payload = try loadPayloadLocked()
        if payload.credentials.removeValue(forKey: account) != nil {
            try writePayloadLocked(payload, backup: .writtenVersion)
        }

        if let fallbackKeychainStore {
            try? fallbackKeychainStore.deleteCredential(forAccount: account, intent: intent)
        }
    }

    public func configureKeychainAccess() throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        return try loadPayloadLocked().credentials.count
    }

    // MARK: - 内部私有方法

    private func requireAccess(_ intent: KeychainAccessIntent) throws {
        guard accessController.allows(source: .bruceStore, intent: intent) else {
            if accessController.policy.state == .blocked {
                throw KeychainError.accessBlocked(
                    .bruceStore,
                    errSecInteractionNotAllowed
                )
            }
            throw KeychainError.notConfigured(.bruceStore)
        }
    }

    private static let posixPermissionsKey = FileAttributeKey.posixPermissions

    /// 读取 payload.
    ///
    /// 三态语义: 文件不存在 -> 空 payload (正常首次使用);
    /// 文件存在但读/解码失败 -> 保留损坏现场副本后抛 `.corrupted`, **不得**转空.
    private func loadPayloadLocked() throws -> Payload {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return Payload()
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            // C255: 瞬时 I/O 错误不代表文件损坏 — 直接上抛，绝不挪走完好的 credentials.json。
            throw ProtectedFileCredentialStoreError.readFailed(String(describing: error))
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            let backup = preserveCorruptedFile()
            throw ProtectedFileCredentialStoreError.corrupted(backupPath: backup?.path)
        }
        return payload
    }

    /// 损坏现场副本 (尽力而为): 保留原始字节便于人工恢复, 不阻断错误上抛.
    /// 只保留最近一份 (C173): 副本同样含明文凭据, 更早的副本在新副本就位后清理.
    private func preserveCorruptedFile() -> URL? {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let directory = fileURL.deletingLastPathComponent()
        let prefix = "\(fileURL.lastPathComponent).corrupt-"
        let backupURL = directory.appendingPathComponent("\(prefix)\(stamp)")
        do {
            if fileManager.fileExists(atPath: backupURL.path) {
                try fileManager.removeItem(at: backupURL)
            }
            try fileManager.moveItem(at: fileURL, to: backupURL)
        } catch {
            return nil
        }
        let siblings = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in siblings where name.hasPrefix(prefix) && name != backupURL.lastPathComponent {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
        return backupURL
    }

    /// 原子写盘: 创建即 0600 -> 写 -> fsync -> 重读校验 -> 备份 -> 替换 -> 复位 0600.
    /// `backup` 决定 `.bak` 保存上一版还是本次写入的内容 (见 `BackupContent`).
    private func writePayloadLocked(_ payload: Payload, backup: BackupContent = .previousVersion) throws {
        let parentDirectory = fileURL.deletingLastPathComponent()
        // 目录存在也校正权限 (原实现仅在不存在时创建, 已存在则放任漂移)
        if !fileManager.fileExists(atPath: parentDirectory.path) {
            try fileManager.createDirectory(
                at: parentDirectory,
                withIntermediateDirectories: true,
                attributes: [Self.posixPermissionsKey: 0o700]
            )
        } else {
            try? fileManager.setAttributes([Self.posixPermissionsKey: 0o700], ofItemAtPath: parentDirectory.path)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)

        let tempURL = parentDirectory.appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            // createFile 即带 0600, 不留 umask 窗口
            guard fileManager.createFile(
                atPath: tempURL.path,
                contents: nil,
                attributes: [Self.posixPermissionsKey: 0o600]
            ) else {
                throw ProtectedFileCredentialStoreError.writeFailed("无法创建临时文件")
            }
            let handle = try FileHandle(forWritingTo: tempURL)
            // C255: 任一写入/同步步骤抛错也要关闭句柄，避免泄漏。
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            // 重读校验: 确认落盘内容可解码, 防止半写文件成为新的「损坏」
            let reread = try Data(contentsOf: tempURL)
            _ = try JSONDecoder().decode(Payload.self, from: reread)
            let backupURL = parentDirectory.appendingPathComponent("\(fileURL.lastPathComponent).bak")
            if fileManager.fileExists(atPath: fileURL.path) {
                switch backup {
                case .previousVersion:
                    // 覆盖前备份既有文件, 失败即回滚
                    if fileManager.fileExists(atPath: backupURL.path) {
                        try? fileManager.removeItem(at: backupURL)
                    }
                    try fileManager.copyItem(at: fileURL, to: backupURL)
                    // C255: .bak 同样含明文凭据，必须与主文件同权限。
                    try fileManager.setAttributes(
                        [Self.posixPermissionsKey: 0o600],
                        ofItemAtPath: backupURL.path
                    )
                case .writtenVersion:
                    // 旧备份可能含被删凭据: 清不掉就不删, 整体失败交由调用方重试
                    if fileManager.fileExists(atPath: backupURL.path) {
                        try fileManager.removeItem(at: backupURL)
                    }
                }
                _ = try fileManager.replaceItemAt(fileURL, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: fileURL)
            }
            // 权限设置失败必须上抛 (原实现 try? 吞掉)
            try fileManager.setAttributes([Self.posixPermissionsKey: 0o600], ofItemAtPath: fileURL.path)
            if backup == .writtenVersion {
                // 主文件已替换, 删除已生效: 备份重建失败只是少一份备份, 不回报为删除失败
                if (try? fileManager.copyItem(at: fileURL, to: backupURL)) != nil {
                    try? fileManager.setAttributes(
                        [Self.posixPermissionsKey: 0o600],
                        ofItemAtPath: backupURL.path
                    )
                }
            }
        } catch let error as ProtectedFileCredentialStoreError {
            try? fileManager.removeItem(at: tempURL)
            throw error
        } catch {
            try? fileManager.removeItem(at: tempURL)
            throw ProtectedFileCredentialStoreError.writeFailed(String(describing: error))
        }
    }
}
