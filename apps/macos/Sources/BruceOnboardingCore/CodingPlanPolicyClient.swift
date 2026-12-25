import Foundation

// MARK: - Coding Plan 共享策略客户端 (T56, design/18 R1/R2)

/// 经 `PolicyFFITransport` 调用 Rust `collector-policy` 的 Coding Plan 目录校验、
/// 防降级、档位自动识别与声明式模型归因，保证双端唯一口径。
public enum CodingPlanPolicyClient {
    public struct ValidationDecision: Equatable, Sendable {
        public let accepted: Bool
        public let updatedAt: String?
        public let vendorCount: Int?
        public let code: String?
        public let message: String?

        public init(
            accepted: Bool,
            updatedAt: String?,
            vendorCount: Int?,
            code: String?,
            message: String?
        ) {
            self.accepted = accepted
            self.updatedAt = updatedAt
            self.vendorCount = vendorCount
            self.code = code
            self.message = message
        }
    }

    public struct TierResolution: Equatable, Sendable {
        public let matched: Bool
        public let vendorId: String
        public let tierId: String?
        public let tierName: String?
        public let autoDetected: Bool

        public init(
            matched: Bool,
            vendorId: String,
            tierId: String?,
            tierName: String?,
            autoDetected: Bool
        ) {
            self.matched = matched
            self.vendorId = vendorId
            self.tierId = tierId
            self.tierName = tierName
            self.autoDetected = autoDetected
        }
    }

    public enum AttributionSource: String, Codable, Equatable, Sendable {
        case agent
        case pricingCatalogVendor
        case modelPrefix
        case unattributed
    }

    public struct AttributionDecision: Equatable, Sendable {
        public let vendorId: String?
        public let matchedBy: AttributionSource

        public init(vendorId: String?, matchedBy: AttributionSource) {
            self.vendorId = vendorId
            self.matchedBy = matchedBy
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case invalidResponse
        case rejected(code: String)
    }

    /// 校验一份远端 Coding Plan 目录 JSON。传入 `builtinUpdatedAt` 以固定防降级基线。
    public static func validate(
        catalogData: Data,
        builtinUpdatedAt: String
    ) throws -> ValidationDecision {
        let catalog: JSONValue
        do {
            catalog = try JSONDecoder().decode(JSONValue.self, from: catalogData)
        } catch {
            return ValidationDecision(
                accepted: false,
                updatedAt: nil,
                vendorCount: nil,
                code: "CODING_PLANS_INVALID_JSON",
                message: "Coding Plan 目录不是合法 JSON"
            )
        }
        let result: [String: JSONValue]
        do {
            result = try PolicyFFITransport.call(
                operation: "codingPlansValidate",
                fields: [
                    "catalog": catalog,
                    "builtinUpdatedAt": .string(builtinUpdatedAt),
                ]
            )
        } catch PolicyFFITransport.Failure.rejected(let code) {
            throw Failure.rejected(code: code)
        } catch {
            throw Failure.invalidResponse
        }
        guard let accepted = result["accepted"]?.boolValue else {
            throw Failure.invalidResponse
        }
        return ValidationDecision(
            accepted: accepted,
            updatedAt: result["updatedAt"]?.stringValue,
            vendorCount: result["vendorCount"]?.intValue,
            code: result["code"]?.stringValue,
            message: result["message"]?.stringValue
        )
    }

    /// R2.2: 给定 `vendorId`（或已接入的 `providerId` / `aliasProviderId`）与 API `plan` 字符串识别档位。
    public static func resolvePlanTier(
        vendorId: String,
        plan: String?,
        catalogData: Data? = nil
    ) throws -> TierResolution {
        var fields: [String: JSONValue] = [
            "vendorId": .string(vendorId),
            "plan": plan.map(JSONValue.string) ?? .null,
        ]
        if let catalogData {
            let catalog = try JSONDecoder().decode(JSONValue.self, from: catalogData)
            fields["catalog"] = catalog
        }
        let result: [String: JSONValue]
        do {
            result = try PolicyFFITransport.call(
                operation: "codingPlanResolveTier",
                fields: fields
            )
        } catch PolicyFFITransport.Failure.rejected(let code) {
            throw Failure.rejected(code: code)
        } catch {
            throw Failure.invalidResponse
        }
        guard let matched = result["matched"]?.boolValue,
              let resolvedVendorId = result["vendorId"]?.stringValue,
              let autoDetected = result["autoDetected"]?.boolValue else {
            throw Failure.invalidResponse
        }
        return TierResolution(
            matched: matched,
            vendorId: resolvedVendorId,
            tierId: result["tierId"]?.stringValue,
            tierName: result["tierName"]?.stringValue,
            autoDetected: autoDetected
        )
    }

    /// R2.1: 声明式四级优先级模型/Agent 归因匹配。
    public static func attributeModel(
        agentId: String?,
        model: String,
        activeVendorIds: [String] = [],
        codingPlansData: Data? = nil,
        pricingCatalogData: Data? = nil
    ) throws -> AttributionDecision {
        var fields: [String: JSONValue] = [
            "agentId": agentId.map(JSONValue.string) ?? .null,
            "model": .string(model),
            "activeVendorIds": .array(activeVendorIds.map(JSONValue.string)),
        ]
        if let codingPlansData {
            let catalog = try JSONDecoder().decode(JSONValue.self, from: codingPlansData)
            fields["codingPlans"] = catalog
        }
        if let pricingCatalogData {
            let catalog = try JSONDecoder().decode(JSONValue.self, from: pricingCatalogData)
            fields["pricingCatalog"] = catalog
        }
        let result: [String: JSONValue]
        do {
            result = try PolicyFFITransport.call(
                operation: "vendorAttributeModel",
                fields: fields
            )
        } catch PolicyFFITransport.Failure.rejected(let code) {
            throw Failure.rejected(code: code)
        } catch {
            throw Failure.invalidResponse
        }
        guard let rawMatchedBy = result["matchedBy"]?.stringValue,
              let matchedBy = AttributionSource(rawValue: rawMatchedBy) else {
            throw Failure.invalidResponse
        }
        return AttributionDecision(
            vendorId: result["vendorId"]?.stringValue,
            matchedBy: matchedBy
        )
    }
}
