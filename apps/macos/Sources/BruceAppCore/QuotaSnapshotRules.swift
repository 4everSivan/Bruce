import Foundation
import BruceOnboardingCore

/// 合并期诊断: 与 `BridgeDiagnostic` 同构但由合并器生成, 不含账号标识与凭证。
package struct QuotaMergeDiagnostic: Equatable, Sendable {
    package let code: String
    package let category: String
    package let stage: String
    package let message: String
    package let retryable: Bool
}

package struct QuotaMergeResult: Equatable, Sendable {
    package let artifact: JSONValue
    package let mergedCount: Int
    package let diagnostics: [QuotaMergeDiagnostic]
    /// 按最终 artifact 重算的整体状态, 不直接采用 retry response 的状态。
    let recomputedStatus: BridgeStatus

    init(artifact: JSONValue, mergedCount: Int, diagnostics: [QuotaMergeDiagnostic]) {
        self.artifact = artifact
        self.mergedCount = mergedCount
        self.diagnostics = diagnostics
        recomputedStatus = QuotaSnapshotRules.overallStatus(of: artifact)
    }

    /// 合并后 artifact 的 generatedAt 字符串值。
    package var generatedAtValue: String? {
        artifact.objectValue?["generatedAt"]?.stringIdValue
    }
}

/// `CodexQuotaSnapshotMerger` 与 `ScopedQuotaSnapshotMerger` 共用的额度快照规则 (C319)。
enum QuotaSnapshotRules {
    /// 任一 agent / service 条目为 error 或 partial 时为 partial, 否则 success。
    static func overallStatus(of artifact: JSONValue) -> BridgeStatus {
        guard let object = artifact.objectValue else { return .error }
        let entries = ["agents", "services"].flatMap { object[$0]?.arrayValue ?? [] }
        let incomplete = entries.contains { entry in
            ["error", "partial"].contains(entry.objectValue?["status"]?.stringIdValue)
        }
        return incomplete ? .partial : .success
    }

    /// 上一份快照中的 service 能否作为旧数据继续展示。
    /// - 新格式: `freshness` 为 `fresh` 或 `stale`, 且 `capturedAt` 是有效时间;
    /// - 旧格式: 没有 `freshness`, `status` 显式为 `ok` 或空字符串, 且 `capturedAt` 是有效时间。
    ///
    /// 失败条目即使由旧版本误写了 `capturedAt` 也不具备资格。
    static func isQualifiedSuccess(_ service: [String: JSONValue]) -> Bool {
        guard let capturedAt = service["capturedAt"]?.stringIdValue,
              ISODate.parse(capturedAt) != nil else {
            return false
        }
        if let freshness = service["freshness"]?.stringIdValue {
            return freshness == "fresh" || freshness == "stale"
        }
        guard let status = service["status"]?.stringIdValue else { return false }
        return status == "ok" || status.isEmpty
    }

    /// 本轮成功: 使用本轮数据, 旧 artifact 缺 `freshness` 时补 `fresh`。
    static func markFresh(_ service: inout [String: JSONValue]) {
        if service["freshness"] == nil {
            service["freshness"] = .string("fresh")
        }
    }

    /// 本轮没有可用数据: 有合格旧数据时复制 `fields` 并标 `stale`,
    /// 否则标 `unavailable` 且不写 `capturedAt`。本轮的状态与说明保持不变。
    static func applyHistory(
        to service: inout [String: JSONValue],
        from previous: [String: JSONValue]?,
        fields: [String]
    ) {
        guard let previous, isQualifiedSuccess(previous) else {
            service["freshness"] = .string("unavailable")
            service.removeValue(forKey: "capturedAt")
            return
        }
        for key in fields {
            if let value = previous[key] {
                service[key] = value
            }
        }
        service["freshness"] = .string("stale")
    }

    /// generatedAt 取 retry (更新) 的生成时间, 无 retry 时保留 first 的。
    static func adoptGeneratedAt(from retry: JSONValue?, into object: inout [String: JSONValue]) {
        if let generated = retry?.objectValue?["generatedAt"] {
            object["generatedAt"] = generated
        }
    }

    /// 按 service id 建索引; id 重复时以后者为准。
    static func servicesByID(in artifact: JSONValue?) -> [String: JSONValue] {
        let services = artifact?.objectValue?["services"]?.arrayValue ?? []
        return Dictionary(
            services.compactMap { service in service.stringId().map { ($0, service) } },
            uniquingKeysWith: { $1 }
        )
    }
}
