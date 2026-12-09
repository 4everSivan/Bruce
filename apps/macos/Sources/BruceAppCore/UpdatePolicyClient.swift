import Foundation
import BruceOnboardingCore

// MARK: - 软件更新共享策略客户端 (C268, design/08)

/// 共享 `updateDecide` / `updateCatchup` 的决策结果:
/// 清单可信、跳过恢复与本地追平由 Rust 侧唯一实现。
package enum UpdatePolicyClient {
    package enum Decision: String, Equatable, Sendable {
        case offer
        case ignore
        case reject

        init(raw: String?) {
            switch raw {
            case "offer": self = .offer
            case "ignore": self = .ignore
            default: self = .reject
            }
        }
    }

    package struct Result: Equatable, Sendable {
        package let trustworthy: Bool
        package let decision: Decision
        package let clearSkip: Bool
        package let clearSkipOnCatchup: Bool
        package let newerThanLocal: Bool?

        package init(
            trustworthy: Bool,
            decision: Decision,
            clearSkip: Bool,
            clearSkipOnCatchup: Bool,
            newerThanLocal: Bool?
        ) {
            self.trustworthy = trustworthy
            self.decision = decision
            self.clearSkip = clearSkip
            self.clearSkipOnCatchup = clearSkipOnCatchup
            self.newerThanLocal = newerThanLocal
        }
    }

    package enum Failure: Error, Equatable {
        case invalidResponse
        case rejected(code: String)
    }

    package static func decide(
        offeredVersion: String,
        manifestVersion: String,
        downloadURL: String,
        skippedVersion: String?,
        localVersion: String?
    ) throws -> Result {
        var fields: [String: JSONValue] = [
            "offeredVersion": .string(offeredVersion),
            "manifestVersion": .string(manifestVersion),
            "downloadUrl": .string(downloadURL),
        ]
        if let skippedVersion {
            fields["skippedVersion"] = .string(skippedVersion)
        }
        if let localVersion {
            fields["localVersion"] = .string(localVersion)
        }
        let result = try call(operation: "updateDecide", fields: fields)
        guard let trustworthy = result["trustworthy"]?.boolValue else {
            throw Failure.invalidResponse
        }
        return Result(
            trustworthy: trustworthy,
            decision: Decision(raw: result["decision"]?.stringValue),
            clearSkip: result["clearSkip"]?.boolValue ?? false,
            clearSkipOnCatchup: result["clearSkipOnCatchup"]?.boolValue ?? false,
            newerThanLocal: result["newerThanLocal"]?.boolValue
        )
    }

    /// 启动清理: 本地版本追平或超过跳过版本时返回 true (07 §4.2 R4)。
    package static func shouldClearSkippedOnCatchup(
        localVersion: String,
        skippedVersion: String
    ) throws -> Bool {
        let result = try call(
            operation: "updateCatchup",
            fields: [
                "localVersion": .string(localVersion),
                "skippedVersion": .string(skippedVersion),
            ]
        )
        guard let shouldClear = result["shouldClear"]?.boolValue else {
            throw Failure.invalidResponse
        }
        return shouldClear
    }

    private static func call(
        operation: String,
        fields: [String: JSONValue]
    ) throws -> [String: JSONValue] {
        do {
            return try PolicyFFITransport.call(operation: operation, fields: fields)
        } catch PolicyFFITransport.Failure.rejected(let code) {
            throw Failure.rejected(code: code)
        } catch {
            throw Failure.invalidResponse
        }
    }
}
