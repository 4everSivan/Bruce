import Foundation
import BruceOnboardingCore

/// 定向 (Provider-scoped) 额度快照合并 (任务 1.4 / 1.5).
///
/// 把一次定向 Collector 返回的 artifact (agents=[]、totalCostUsd=null、
/// services 仅含目标 Provider) 合并回上一份完整 artifact:
/// - 保留 agents、totalCostUsd 与**非目标** Provider 的 services.
/// - 目标 Provider service 按稳定 `service.id` 合并: 成功标 `fresh`,
///   失败保留合格旧窗口标 `stale`, 无合格历史标 `unavailable`, 不伪造成功.
/// - 已断开账号 (首轮未出现) 不从前一份复活.
/// - Codex 目标复用 `CodexQuotaSnapshotMerger` (legacy ID / order / 一次
///   forced refresh + 一次 retry-only 规则不变), 非 Codex 目标走通用合并.
///
/// 纯逻辑, 不触碰 Keychain 或外部服务; 不持有状态.
struct ScopedQuotaSnapshotMerger: Sendable {
    /// 失败时从旧快照沿用的字段。
    private static let historyFields = [
        "windows", "balance", "currency", "plan", "extra", "kind", "capturedAt",
    ]

    package init() {}

    // MARK: - 合并

    package func merge(
        previous: JSONValue?,
        first: JSONValue,
        retry: JSONValue?,
        targetProviders: Set<SubscriptionProviderID>,
        decisions: [CodexTokenDecision]
    ) -> QuotaMergeResult {
        guard case .object(var firstObject) = first else {
            return QuotaMergeResult(artifact: first, mergedCount: 0, diagnostics: [])
        }
        let firstServices = firstObject["services"]?.arrayValue ?? []
        let previousObject = previous?.objectValue
        let previousServices = previousObject?["services"]?.arrayValue ?? []

        let codexInTargets = targetProviders.contains(.codex)
        let nonCodexTargets = targetProviders.subtracting([.codex])

        var outputServices: [JSONValue] = []
        var diagnostics: [QuotaMergeDiagnostic] = []

        // 1. 保留非目标 Provider service (含未作为目标的 Codex).
        for svc in previousServices {
            if let provider = providerOfService(svc),
               targetProviders.contains(provider) {
                continue
            }
            outputServices.append(svc)
        }

        // 2. Codex 目标: 复用既有四源合并 (legacy ID / order / 一次 forced+retry).
        if codexInTargets {
            let codexFirst = makeArtifact(
                services: firstServices.filter { providerOfService($0) == .codex },
                generatedAt: firstObject["generatedAt"]
            )
            let codexPrev = makeArtifact(
                services: previousServices.filter { providerOfService($0) == .codex },
                generatedAt: previousObject?["generatedAt"]
            )
            let merged = CodexQuotaSnapshotMerger().merge(
                previous: codexPrev,
                first: codexFirst,
                retry: retry,
                decisions: decisions
            )
            if case .object(let mergedObject) = merged.artifact,
               let svcs = mergedObject["services"]?.arrayValue {
                outputServices.append(contentsOf: svcs)
            }
            diagnostics.append(contentsOf: merged.diagnostics)
        }

        // 3. 非 Codex 目标: 按稳定 service.id 合并 (成功 fresh / 失败 stale|unavailable).
        let targetFirst = firstServices.filter { svc in
            guard let provider = providerOfService(svc) else { return false }
            return nonCodexTargets.contains(provider)
        }
        let prevByID = QuotaSnapshotRules.servicesByID(in: previous)
        for svc in targetFirst {
            guard let id = svc.stringId() else {
                outputServices.append(svc)
                continue
            }
            let previous = prevByID[id]?.objectValue
            outputServices.append(mergeTargetService(round: svc, previous: previous))
        }

        firstObject["services"] = .array(outputServices)
        // agents / totalCost 保留上一份完整 artifact; 定向运行不重采本机会话/成本.
        if let previousObject {
            firstObject["agents"] = previousObject["agents"] ?? .array([])
            firstObject["totalCostUsd"] = previousObject["totalCostUsd"] ?? .null
        } else {
            firstObject["agents"] = .array([])
            firstObject["totalCostUsd"] = .null
        }
        QuotaSnapshotRules.adoptGeneratedAt(from: retry, into: &firstObject)

        return QuotaMergeResult(
            artifact: .object(firstObject),
            mergedCount: targetFirst.count + (codexInTargets ? 1 : 0),
            diagnostics: diagnostics
        )
    }

    // MARK: - 单 service 通用合并

    private func mergeTargetService(
        round: JSONValue,
        previous: [String: JSONValue]?
    ) -> JSONValue {
        guard case .object(var service) = round else { return round }
        let status = service["status"]?.stringIdValue
        let idleGoogleOne = status == "empty" && providerOfService(round) == .googleOne
            && service["isCurrent"] == .boolean(false)
        if status == "ok" || (status == "empty" && !idleGoogleOne) {
            QuotaSnapshotRules.markFresh(&service)
            return .object(service)
        }
        // 真实失败与未激活账号都只保留同 ID 的旧展示字段，不覆盖本轮状态。
        QuotaSnapshotRules.applyHistory(
            to: &service, from: previous, fields: Self.historyFields
        )
        return .object(service)
    }

    // MARK: - 工具

    /// service -> 目标 Provider rawValue (经稳定展示映射; opencode-go 等归一).
    private func providerOfService(_ service: JSONValue) -> SubscriptionProviderID? {
        guard case .object(let object) = service,
              let id = object["id"]?.stringIdValue else {
            return nil
        }
        let raw = SubscriptionPresentationPolicy.providerID(forServiceID: id)
        return SubscriptionProviderID(rawValue: raw)
    }

    private func makeArtifact(
        services: [JSONValue],
        generatedAt: JSONValue?
    ) -> JSONValue {
        .object([
            "generatedAt": generatedAt ?? .string(""),
            "services": .array(services),
        ])
    }
}
