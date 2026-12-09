import Foundation

// MARK: - 价卡共享策略客户端 (C268, design/08)

/// 共享 `pricingValidate` 的决策结果: 校验 / 字段约束 / 防降级由 Rust 侧唯一实现。
public enum PricingPolicyClient {
    public struct Decision: Equatable, Sendable {
        public let accepted: Bool
        public let updatedAt: String?
        public let modelCount: Int?
        public let code: String?
        public let message: String?

        public init(
            accepted: Bool,
            updatedAt: String?,
            modelCount: Int?,
            code: String?,
            message: String?
        ) {
            self.accepted = accepted
            self.updatedAt = updatedAt
            self.modelCount = modelCount
            self.code = code
            self.message = message
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case invalidResponse
        case rejected(code: String)
    }

    /// 校验一份远端价卡 JSON。传入 `builtinUpdatedAt` 以固定防降级基线。
    public static func validate(
        catalogData: Data,
        builtinUpdatedAt: String
    ) throws -> Decision {
        let catalog: JSONValue
        do {
            catalog = try JSONDecoder().decode(JSONValue.self, from: catalogData)
        } catch {
            return Decision(
                accepted: false,
                updatedAt: nil,
                modelCount: nil,
                code: "PRICING_INVALID_JSON",
                message: "价卡不是合法 JSON"
            )
        }
        let result: [String: JSONValue]
        do {
            result = try PolicyFFITransport.call(
                operation: "pricingValidate",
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
        return Decision(
            accepted: accepted,
            updatedAt: result["updatedAt"]?.stringValue,
            modelCount: result["modelCount"]?.intValue,
            code: result["code"]?.stringValue,
            message: result["message"]?.stringValue
        )
    }
}
