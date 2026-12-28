import Foundation

/// 价格表生效来源 (T20).
public enum PricingCatalogSource: String, Sendable, Equatable {
    case builtin
    case synced
}

/// 解析与校验后的模型价格表 (T20, C289).
public struct ParsedPricingCatalogFile: Equatable, Sendable {
    public let schemaVersion: Int
    public let updatedAt: String
    public let models: [BuiltinModelPricing]
    /// 仅包含 `listed == false` 且显式声明 `aliasOf` 的归一化别名映射 (key/target 均已小写去空白).
    public let modelAliases: [String: String]
    public let source: PricingCatalogSource
    public let rawData: Data?

    public init(
        schemaVersion: Int,
        updatedAt: String,
        models: [BuiltinModelPricing],
        modelAliases: [String: String] = [:],
        source: PricingCatalogSource,
        rawData: Data? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.models = models
        self.modelAliases = modelAliases
        self.source = source
        self.rawData = rawData
    }
}

/// 价格表校验与加载错误 (T20).
public enum PricingCatalogError: LocalizedError, Equatable, Sendable {
    case fileNotFound
    case invalidJSON(String)
    case unsupportedSchemaVersion(Int)
    case invalidUpdatedAt(String)
    case emptyOrTooManyModels
    case invalidModel(String)
    case duplicateModel(String)
    case staleVersionComparedToBuiltin(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return "价格表文件不存在"
        case .invalidJSON(let msg):
            return "价格表 JSON 解析失败: \(msg)"
        case .unsupportedSchemaVersion(let v):
            return "不支持的 schemaVersion: \(v) (期望 1)"
        case .invalidUpdatedAt(let s):
            return "updatedAt 格式无效: \(s)"
        case .emptyOrTooManyModels:
            return "模型列表为空或超出上限 (上限 2000)"
        case .invalidModel(let msg):
            return "模型定义无效: \(msg)"
        case .duplicateModel(let k):
            return "存在重复模型键: \(k)"
        case .staleVersionComparedToBuiltin(let s):
            return "价格表版本低于内置基线: \(s)"
        }
    }
}

/// 内置基准模型定价定义.
public struct BuiltinModelPricing: Identifiable, Equatable, Sendable {
    public var id: String { modelName }
    public let modelName: String
    public let displayName: String
    public let vendor: String
    public let inputPricePerMillion: Double
    public let outputPricePerMillion: Double
    public let cacheReadPricePerMillion: Double?
    public let defaultNote: String

    public init(
        modelName: String,
        displayName: String,
        vendor: String,
        inputPricePerMillion: Double,
        outputPricePerMillion: Double,
        cacheReadPricePerMillion: Double? = nil,
        defaultNote: String = ""
    ) {
        self.modelName = modelName
        self.displayName = displayName
        self.vendor = vendor
        self.inputPricePerMillion = inputPricePerMillion
        self.outputPricePerMillion = outputPricePerMillion
        self.cacheReadPricePerMillion = cacheReadPricePerMillion
        self.defaultNote = defaultNote
    }
}

/// 内置与动态模型基线目录 (Web Search 最新官方定价核对 / GitHub Raw 同步, C108, T19, T20).
public enum BuiltinModelPricingCatalog {
    // builtinModels 由 scripts/gen-pricing-catalog.mjs 生成于 BuiltinModelPricingCatalog+Data.swift (C108, T19):
    // 与采集端计费同源 (config/pricing-catalog.json), 不在此手写。

    private static let lock = NSLock()
    private nonisolated(unsafe) static var _activeCatalog: ParsedPricingCatalogFile?
    private nonisolated(unsafe) static var _isInitialized = false

    /// 编译期内置基线目录.
    public static var builtinBaseline: ParsedPricingCatalogFile {
        ParsedPricingCatalogFile(
            schemaVersion: builtinSchemaVersion,
            updatedAt: builtinUpdatedAt,
            models: builtinModels,
            modelAliases: builtinModelAliases,
            source: .builtin,
            rawData: nil
        )
    }

    /// 当前生效的模型目录 (优先已同步文件, 兜底编译期内置).
    public static var activeCatalog: ParsedPricingCatalogFile {
        lock.lock()
        defer { lock.unlock() }
        if !_isInitialized {
            _isInitialized = true
            let url = defaultSyncedFileURL()
            if FileManager.default.fileExists(atPath: url.path) {
                if let data = try? Data(contentsOf: url) {
                    do {
                        _activeCatalog = try validateAndParse(data: data, source: .synced)
                    } catch {
                        // 共享策略判定低于内置基线: 静默清理本地同步文件并回退内置.
                        if isStaleVersionError(error) {
                            try? FileManager.default.removeItem(at: url)
                        }
                        _activeCatalog = nil
                    }
                } else {
                    _activeCatalog = nil
                }
            }
        }
        return _activeCatalog ?? builtinBaseline
    }

    /// 当前生效的所有模型行 (展示列表与 ModelNormalizer 共用).
    public static var allModels: [BuiltinModelPricing] {
        activeCatalog.models
    }

    /// 当前价格表生效来源.
    public static var currentSource: PricingCatalogSource {
        activeCatalog.source
    }

    /// 当前价格表修订批次日期.
    public static var currentUpdatedAt: String {
        activeCatalog.updatedAt
    }

    /// 当前价格表模型数.
    public static var currentModelCount: Int {
        activeCatalog.models.count
    }

    /// 当前生效的同步文件原始数据 (用于向 Collector BridgeRequest 注入 context.pricingCatalog).
    public static var activeCatalogJSONData: Data? {
        activeCatalog.rawData
    }

    /// 默认本地已同步价格表路径 (`~/Library/Application Support/Bruce/config/pricing-catalog.json`).
    public static func defaultSyncedFileURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport
            .appendingPathComponent("Bruce", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
            .appendingPathComponent("pricing-catalog.json", isDirectory: false)
    }

    /// 重新从本地磁盘加载价格表 (含防倒退比对与静默清理).
    public static func reloadActiveCatalog(fileURL: URL? = nil) {
        let url = fileURL ?? defaultSyncedFileURL()
        lock.lock()
        defer { lock.unlock() }
        _isInitialized = true

        guard FileManager.default.fileExists(atPath: url.path) else {
            _activeCatalog = nil
            return
        }

        do {
            let data = try Data(contentsOf: url)
            _activeCatalog = try validateAndParse(data: data, source: .synced)
        } catch {
            if isStaleVersionError(error) {
                try? FileManager.default.removeItem(at: url)
            }
            _activeCatalog = nil
        }
    }

    /// 显式设置内存态活动目录.
    public static func setActiveCatalog(_ catalog: ParsedPricingCatalogFile?) {
        lock.lock()
        defer { lock.unlock() }
        _isInitialized = true
        _activeCatalog = catalog
    }

    /// 恢复内置基线 (显式移除本地同步文件并回退内置).
    public static func resetToBuiltin(fileURL: URL? = nil) {
        let url = fileURL ?? defaultSyncedFileURL()
        lock.lock()
        defer { lock.unlock() }
        _isInitialized = true
        try? FileManager.default.removeItem(at: url)
        _activeCatalog = nil
    }

    // MARK: - 校验与解析 (共享策略唯一判定, C268)

    private struct RawCatalogModel: Decodable {
        let model: String
        let displayName: String
        let vendor: String
        let input: Double
        let output: Double
        let cacheRead: Double?
        let cacheWrite: [Double]?
        let note: String?
        let listed: Bool?
        let aliasOf: String?
    }

    private struct RawCatalogFile: Decodable {
        let schemaVersion: Int?
        let updatedAt: String?
        let models: [RawCatalogModel]?
    }

    /// 校验并解析 JSON 数据 (R3 规范): 合法性、字段约束与防降级由共享
    /// `pricingValidate` 唯一判定, Swift 侧只负责展示模型映射。
    public static func validateAndParse(
        data: Data,
        source: PricingCatalogSource = .synced
    ) throws -> ParsedPricingCatalogFile {
        let file: RawCatalogFile
        do {
            file = try JSONDecoder().decode(RawCatalogFile.self, from: data)
        } catch {
            throw PricingCatalogError.invalidJSON(error.localizedDescription)
        }

        let decision: PricingPolicyClient.Decision
        do {
            decision = try PricingPolicyClient.validate(
                catalogData: data,
                builtinUpdatedAt: builtinUpdatedAt
            )
        } catch PricingPolicyClient.Failure.rejected(let code) {
            throw policyError(code: code, message: nil, file: file)
        } catch {
            throw PricingCatalogError.invalidJSON("共享策略入口不可用")
        }
        guard decision.accepted else {
            throw policyError(code: decision.code, message: decision.message, file: file)
        }
        guard let schemaVersion = file.schemaVersion,
              let updatedAt = file.updatedAt,
              let rawModels = file.models else {
            throw PricingCatalogError.invalidJSON("价卡字段缺失")
        }

        let models: [BuiltinModelPricing] = rawModels.compactMap { entry in
            guard entry.listed != false else { return nil }
            return BuiltinModelPricing(
                modelName: entry.model.trimmingCharacters(in: .whitespacesAndNewlines),
                displayName: entry.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                vendor: entry.vendor.trimmingCharacters(in: .whitespacesAndNewlines),
                inputPricePerMillion: entry.input,
                outputPricePerMillion: entry.output,
                cacheReadPricePerMillion: entry.cacheRead,
                defaultNote: entry.note ?? ""
            )
        }

        var aliases: [String: String] = [:]
        for entry in rawModels where entry.listed == false {
            guard let rawTarget = entry.aliasOf?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTarget.isEmpty else { continue }
            let aliasKey = entry.model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !aliasKey.isEmpty {
                aliases[aliasKey] = rawTarget.lowercased()
            }
        }

        return ParsedPricingCatalogFile(
            schemaVersion: schemaVersion,
            updatedAt: updatedAt,
            models: models,
            modelAliases: aliases,
            source: source,
            rawData: data
        )
    }

    /// 共享策略拒绝码 → 既有 Swift 错误分类 (界面文案与测试断言不变).
    private static func policyError(
        code: String?,
        message: String?,
        file: RawCatalogFile
    ) -> PricingCatalogError {
        switch code {
        case "PRICING_INVALID_JSON":
            return .invalidJSON(message ?? "JSON 格式无效")
        case "PRICING_INVALID_SCHEMA_VERSION":
            return .unsupportedSchemaVersion(file.schemaVersion ?? 0)
        case "PRICING_INVALID_UPDATED_AT":
            return .invalidUpdatedAt(file.updatedAt ?? "")
        case "PRICING_INVALID_MODEL_COUNT":
            return .emptyOrTooManyModels
        case "PRICING_DUPLICATE_MODEL":
            return .duplicateModel(firstDuplicateKey(in: file.models ?? []) ?? "")
        case "PRICING_INVALID_MODEL":
            return .invalidModel(message ?? "模型定义无效")
        case "PRICING_OLDER_THAN_BUILTIN":
            return .staleVersionComparedToBuiltin(file.updatedAt ?? "")
        default:
            return .invalidJSON(message ?? code ?? "共享策略拒绝价卡")
        }
    }

    private static func firstDuplicateKey(in models: [RawCatalogModel]) -> String? {
        var seen = Set<String>()
        for entry in models {
            let key = entry.model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !seen.insert(key.lowercased()).inserted {
                return key
            }
        }
        return nil
    }

    /// 价卡低于内置基线 (共享策略判定): 调用方据此清理本地同步文件.
    private static func isStaleVersionError(_ error: Error) -> Bool {
        guard let catalogError = error as? PricingCatalogError else { return false }
        if case .staleVersionComparedToBuiltin = catalogError { return true }
        return false
    }

    // MARK: - 覆盖合并
}
