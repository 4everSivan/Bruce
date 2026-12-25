import Foundation

// MARK: - Coding Plan 目录模型 (T56, design/18 R1/R2)

public enum CodingPlanRegion: String, Codable, Equatable, Sendable, CaseIterable {
    case domestic
    case overseas
}

public enum CodingPlanCurrency: String, Codable, Equatable, Sendable, CaseIterable {
    case cny = "CNY"
    case usd = "USD"
}

public enum CodingPlanBillingKind: String, Codable, Equatable, Sendable, CaseIterable {
    case subscription
    case balance
}

public struct CodingPlanBrandColor: Codable, Equatable, Sendable {
    public let light: String
    public let dark: String

    public init(light: String, dark: String) {
        self.light = light
        self.dark = dark
    }
}

public struct CodingPlanModelMatching: Codable, Equatable, Sendable {
    public let vendors: [String]
    public let modelPrefixes: [String]
    public let agentIds: [String]

    public init(
        vendors: [String] = [],
        modelPrefixes: [String] = [],
        agentIds: [String] = []
    ) {
        self.vendors = vendors
        self.modelPrefixes = modelPrefixes
        self.agentIds = agentIds
    }
}

public struct CodingPlanTier: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let monthly: Double
    public let annualMonthly: Double
    public let note: String

    public init(
        id: String,
        name: String,
        monthly: Double,
        annualMonthly: Double,
        note: String = ""
    ) {
        self.id = id
        self.name = name
        self.monthly = monthly
        self.annualMonthly = annualMonthly
        self.note = note
    }
}

public struct CodingPlanFxRates: Codable, Equatable, Sendable {
    public let usdCny: Double

    enum CodingKeys: String, CodingKey {
        case usdCny = "USD_CNY"
    }

    public init(usdCny: Double) {
        self.usdCny = usdCny
    }
}

public struct CodingPlanVendor: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let region: CodingPlanRegion
    public let currency: CodingPlanCurrency
    public let billingKind: CodingPlanBillingKind
    public let integratedProviderId: String?
    public let aliasProviderIds: [String]
    public let brandIconId: String
    public let brandColor: CodingPlanBrandColor
    public let modelMatching: CodingPlanModelMatching
    public let planAliases: [String: [String]]
    public let quotaRule: String
    public let priceSource: String
    public let tiers: [CodingPlanTier]

    public var isIntegrated: Bool {
        integratedProviderId != nil
    }

    public init(
        id: String,
        displayName: String,
        region: CodingPlanRegion,
        currency: CodingPlanCurrency,
        billingKind: CodingPlanBillingKind,
        integratedProviderId: String?,
        aliasProviderIds: [String] = [],
        brandIconId: String,
        brandColor: CodingPlanBrandColor,
        modelMatching: CodingPlanModelMatching = CodingPlanModelMatching(),
        planAliases: [String: [String]] = [:],
        quotaRule: String = "",
        priceSource: String = "",
        tiers: [CodingPlanTier] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.region = region
        self.currency = currency
        self.billingKind = billingKind
        self.integratedProviderId = integratedProviderId
        self.aliasProviderIds = aliasProviderIds
        self.brandIconId = brandIconId
        self.brandColor = brandColor
        self.modelMatching = modelMatching
        self.planAliases = planAliases
        self.quotaRule = quotaRule
        self.priceSource = priceSource
        self.tiers = tiers
    }

    public func matchesProviderID(_ providerID: String) -> Bool {
        let needle = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return false }
        if let integratedProviderId, integratedProviderId.caseInsensitiveCompare(needle) == .orderedSame {
            return true
        }
        return aliasProviderIds.contains { $0.caseInsensitiveCompare(needle) == .orderedSame }
    }

    public func tier(id tierID: String) -> CodingPlanTier? {
        let needle = tierID.trimmingCharacters(in: .whitespacesAndNewlines)
        return tiers.first { $0.id.caseInsensitiveCompare(needle) == .orderedSame }
    }
}

public struct ParsedCodingPlanCatalogFile: Sendable {
    public let schemaVersion: Int
    public let updatedAt: String
    public let fxRates: CodingPlanFxRates
    public let vendors: [CodingPlanVendor]
    public let source: PricingCatalogSource
    public let rawData: Data?

    public init(
        schemaVersion: Int,
        updatedAt: String,
        fxRates: CodingPlanFxRates,
        vendors: [CodingPlanVendor],
        source: PricingCatalogSource,
        rawData: Data?
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.fxRates = fxRates
        self.vendors = vendors
        self.source = source
        self.rawData = rawData
    }
}

public enum CodingPlanCatalogError: Error, Equatable, Sendable {
    case invalidJSON(String)
    case unsupportedSchemaVersion(Int)
    case invalidUpdatedAt(String)
    case invalidFxRate(String)
    case emptyOrTooManyVendors
    case duplicateVendor(String)
    case invalidVendor(String)
    case forbiddenSourceDomain(String)
    case staleVersionComparedToBuiltin(String)
}

// MARK: - Coding Plan 目录运行时加载与热替换

/// 供应商 Coding Plan 目录唯一入口 (T56, design/18 R1.2/R1.3/R1.4)。
/// 优先加载 `~/Library/Application Support/Bruce/config/coding-plans.json` 远端同步副本，
/// 校验与防倒退由 Rust `collector-policy::coding_plans` 唯一判定，缺省/过期时自动兜底内置基线。
public enum BuiltinCodingPlanCatalog {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var _activeCatalog: ParsedCodingPlanCatalogFile?
    private nonisolated(unsafe) static var _isInitialized = false

    public static var builtinBaseline: ParsedCodingPlanCatalogFile {
        ParsedCodingPlanCatalogFile(
            schemaVersion: builtinSchemaVersion,
            updatedAt: builtinUpdatedAt,
            fxRates: builtinFxRates,
            vendors: builtinVendors,
            source: .builtin,
            rawData: nil
        )
    }

    /// 当前生效的 Coding Plan 目录 (优先本地已同步副本，兜底编译期内置基线)。
    public static var activeCatalog: ParsedCodingPlanCatalogFile {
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

    public static var allVendors: [CodingPlanVendor] {
        activeCatalog.vendors
    }

    public static var subscriptionVendors: [CodingPlanVendor] {
        activeCatalog.vendors.filter { $0.billingKind == .subscription }
    }

    public static var balanceVendors: [CodingPlanVendor] {
        activeCatalog.vendors.filter { $0.billingKind == .balance }
    }

    public static var currentFxRates: CodingPlanFxRates {
        activeCatalog.fxRates
    }

    public static var currentSource: PricingCatalogSource {
        activeCatalog.source
    }

    public static var currentUpdatedAt: String {
        activeCatalog.updatedAt
    }

    public static var currentVendorCount: Int {
        activeCatalog.vendors.count
    }

    /// 当前生效的同步文件原始数据 (供 Bridge `context.codingPlans` 或策略查询透传)。
    public static var activeCatalogJSONData: Data? {
        activeCatalog.rawData
    }

    public static func vendor(id: String) -> CodingPlanVendor? {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return allVendors.first { $0.id.caseInsensitiveCompare(needle) == .orderedSame }
    }

    public static func vendor(forProviderID providerID: String) -> CodingPlanVendor? {
        allVendors.first { $0.matchesProviderID(providerID) }
    }

    /// 默认本地已同步目录路径 (`~/Library/Application Support/Bruce/config/coding-plans.json`).
    public static func defaultSyncedFileURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport
            .appendingPathComponent("Bruce", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
            .appendingPathComponent("coding-plans.json", isDirectory: false)
    }

    /// 重新从本地磁盘加载 Coding Plan 目录 (含防倒退比对与过期文件静默清理)。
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

    public static func setActiveCatalog(_ catalog: ParsedCodingPlanCatalogFile?) {
        lock.lock()
        defer { lock.unlock() }
        _isInitialized = true
        _activeCatalog = catalog
    }

    public static func resetToBuiltin(fileURL: URL? = nil) {
        let url = fileURL ?? defaultSyncedFileURL()
        lock.lock()
        defer { lock.unlock() }
        _isInitialized = true
        try? FileManager.default.removeItem(at: url)
        _activeCatalog = nil
    }

    // MARK: - 校验与解析 (共享策略唯一判定)

    private struct RawCatalogFile: Decodable {
        let schemaVersion: Int?
        let updatedAt: String?
        let fxRates: CodingPlanFxRates?
        let vendors: [RawVendor]?
    }

    private struct RawVendor: Decodable {
        let id: String
        let displayName: String
        let region: CodingPlanRegion
        let currency: CodingPlanCurrency
        let billingKind: CodingPlanBillingKind
        let integratedProviderId: String?
        let aliasProviderIds: [String]?
        let brandIconId: String
        let brandColor: CodingPlanBrandColor
        let modelMatching: RawModelMatching?
        let planAliases: [String: [String]]?
        let quotaRule: String?
        let priceSource: String?
        let tiers: [RawTier]?
    }

    private struct RawModelMatching: Decodable {
        let vendors: [String]?
        let modelPrefixes: [String]?
        let agentIds: [String]?
    }

    private struct RawTier: Decodable {
        let id: String
        let name: String
        let monthly: Double
        let annualMonthly: Double
        let note: String?
    }

    /// 校验并解析 JSON 数据: 合法性、域名红线与防降级由共享 `codingPlansValidate` 唯一判定。
    public static func validateAndParse(
        data: Data,
        source: PricingCatalogSource = .synced,
        builtinUpdatedAt overrideBaseline: String? = nil
    ) throws -> ParsedCodingPlanCatalogFile {
        let baseline = overrideBaseline ?? builtinUpdatedAt
        let decision: CodingPlanPolicyClient.ValidationDecision
        do {
            decision = try CodingPlanPolicyClient.validate(
                catalogData: data,
                builtinUpdatedAt: baseline
            )
        } catch CodingPlanPolicyClient.Failure.rejected(let code) {
            throw CodingPlanCatalogError.invalidJSON("共享策略拒绝请求: \(code)")
        } catch {
            throw CodingPlanCatalogError.invalidJSON("共享策略入口不可用")
        }

        let file = try? JSONDecoder().decode(RawCatalogFile.self, from: data)
        guard decision.accepted else {
            throw policyError(code: decision.code, message: decision.message, file: file)
        }

        guard let file,
              let schemaVersion = file.schemaVersion,
              let updatedAt = file.updatedAt,
              let fxRates = file.fxRates,
              let rawVendors = file.vendors else {
            throw CodingPlanCatalogError.invalidJSON("Coding Plan 目录字段缺失")
        }

        let vendors = rawVendors.map { raw in
            CodingPlanVendor(
                id: raw.id.trimmingCharacters(in: .whitespacesAndNewlines),
                displayName: raw.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                region: raw.region,
                currency: raw.currency,
                billingKind: raw.billingKind,
                integratedProviderId: raw.integratedProviderId?.trimmingCharacters(in: .whitespacesAndNewlines),
                aliasProviderIds: raw.aliasProviderIds ?? [],
                brandIconId: raw.brandIconId.trimmingCharacters(in: .whitespacesAndNewlines),
                brandColor: raw.brandColor,
                modelMatching: CodingPlanModelMatching(
                    vendors: raw.modelMatching?.vendors ?? [],
                    modelPrefixes: raw.modelMatching?.modelPrefixes ?? [],
                    agentIds: raw.modelMatching?.agentIds ?? []
                ),
                planAliases: raw.planAliases ?? [:],
                quotaRule: raw.quotaRule ?? "",
                priceSource: raw.priceSource ?? "",
                tiers: (raw.tiers ?? []).map { tier in
                    CodingPlanTier(
                        id: tier.id.trimmingCharacters(in: .whitespacesAndNewlines),
                        name: tier.name.trimmingCharacters(in: .whitespacesAndNewlines),
                        monthly: tier.monthly,
                        annualMonthly: tier.annualMonthly,
                        note: tier.note ?? ""
                    )
                }
            )
        }

        return ParsedCodingPlanCatalogFile(
            schemaVersion: schemaVersion,
            updatedAt: updatedAt,
            fxRates: fxRates,
            vendors: vendors,
            source: source,
            rawData: data
        )
    }

    /// 便捷入口: 通过共享策略解析当前生效目录的档位自动识别 (R2.2)。
    public static func resolvePlanTier(
        vendorID: String,
        rawPlan: String?
    ) -> CodingPlanPolicyClient.TierResolution? {
        try? CodingPlanPolicyClient.resolvePlanTier(
            vendorId: vendorID,
            plan: rawPlan,
            catalogData: activeCatalogJSONData
        )
    }

    /// 便捷入口: 通过共享策略按当前生效双目录归因模型 (R2.1)。
    public static func attributeModel(
        agentID: String?,
        model: String,
        activeVendorIDs: [String] = []
    ) -> CodingPlanPolicyClient.AttributionDecision? {
        try? CodingPlanPolicyClient.attributeModel(
            agentId: agentID,
            model: model,
            activeVendorIds: activeVendorIDs,
            codingPlansData: activeCatalogJSONData,
            pricingCatalogData: BuiltinModelPricingCatalog.activeCatalogJSONData
        )
    }

    private static func policyError(
        code: String?,
        message: String?,
        file: RawCatalogFile?
    ) -> CodingPlanCatalogError {
        switch code {
        case "CODING_PLANS_INVALID_JSON":
            return .invalidJSON(message ?? "JSON 格式无效")
        case "CODING_PLANS_INVALID_SCHEMA_VERSION":
            return .unsupportedSchemaVersion(file?.schemaVersion ?? 0)
        case "CODING_PLANS_INVALID_UPDATED_AT":
            return .invalidUpdatedAt(file?.updatedAt ?? "")
        case "CODING_PLANS_INVALID_FX_RATE":
            return .invalidFxRate(message ?? "fxRates 无效")
        case "CODING_PLANS_INVALID_VENDOR_COUNT":
            return .emptyOrTooManyVendors
        case "CODING_PLANS_DUPLICATE_VENDOR":
            return .duplicateVendor(message ?? "")
        case "CODING_PLANS_INVALID_VENDOR":
            return .invalidVendor(message ?? "供应商定义无效")
        case "CODING_PLANS_FORBIDDEN_DOMAIN":
            return .forbiddenSourceDomain(message ?? "命中禁止域名")
        case "CODING_PLANS_OLDER_THAN_BUILTIN":
            return .staleVersionComparedToBuiltin(file?.updatedAt ?? "")
        default:
            return .invalidJSON(message ?? code ?? "共享策略拒绝 Coding Plan 目录")
        }
    }

    private static func isStaleVersionError(_ error: Error) -> Bool {
        guard let catalogError = error as? CodingPlanCatalogError else { return false }
        if case .staleVersionComparedToBuiltin = catalogError { return true }
        return false
    }
}
