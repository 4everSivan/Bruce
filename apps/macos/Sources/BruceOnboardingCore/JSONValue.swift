import Foundation

/// 跨策略 FFI 与 Bridge 边界共用的 JSON 值表示 (C263 / C268)。
/// 位于 OnboardingCore，使共享策略传输层与价卡校验可进程内调用，
/// 同时供 BruceAppCore 的 Bridge 请求继续复用。
package enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case integer(Int)
    case double(Double)
    case boolean(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    package init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(
            [String: JSONValue].self
        ) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .integer(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .boolean(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }
}

// MARK: - 读取访问器 (C268: 与 JSONValue 同模块, 供策略传输层与价卡校验共用)

package extension JSONValue {
    var arrayValue: [JSONValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let object) = self { return object }
        return nil
    }

    /// JSONValue 自身是字符串时取值 (与 stringId 区分, 避免重名).
    var stringIdValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var doubleValue: Double? {
        switch self {
        case .double(let value):
            return value
        case .integer(let value):
            return Double(value)
        default:
            return nil
        }
    }

    var intValue: Int? {
        switch self {
        case .integer(let value):
            return value
        case .double(let value):
            return Int(value)
        default:
            return nil
        }
    }

    var boolValue: Bool? {
        if case .boolean(let value) = self { return value }
        return nil
    }
}

extension JSONValue {
    /// 把凭据文件读出的 JSON 字符串解析为对象;
    /// 非对象, 解析失败或含不支持的值类型一律返回 nil.
    package static func object(parsing text: String) -> JSONValue? {
        guard let object = CredentialJSON.object(from: text) else { return nil }
        return JSONValue(foundation: object)
    }

    private init?(foundation value: Any) {
        switch value {
        case is NSNull:
            self = .null
        case let string as String:
            self = .string(string)
        case let number as NSNumber:
            // JSONSerialization 的布尔与数字都是 NSNumber, 先按 CFBoolean 判定
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .boolean(number.boolValue)
            } else if let int = Int(exactly: number) {
                self = .integer(int)
            } else {
                self = .double(number.doubleValue)
            }
        case let dict as [String: Any]:
            var result: [String: JSONValue] = [:]
            for (key, child) in dict {
                guard let converted = JSONValue(foundation: child) else {
                    return nil
                }
                result[key] = converted
            }
            self = .object(result)
        case let array as [Any]:
            var result: [JSONValue] = []
            for child in array {
                guard let converted = JSONValue(foundation: child) else {
                    return nil
                }
                result.append(converted)
            }
            self = .array(result)
        default:
            return nil
        }
    }
}
