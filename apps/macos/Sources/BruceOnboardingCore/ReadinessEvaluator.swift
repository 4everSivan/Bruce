import Foundation

// MARK: - ReadinessEvaluator

/// 根据本机扫描和连接状态计算模块就绪度.
/// 纯规则, 无副作用, 可测试.
public struct ReadinessEvaluator: Sendable {
    public init() {}

    /// 评估 Agent 用量模块.
    /// Release 必要条件: Rust Collector 可执行且至少一个会话源可读.
    public func evaluateAgentUsage(
        sessionSources: [DependencyProbe],
        collectorRuntime: CollectorRuntimeStatus = .rustUnavailable
    ) -> ModuleReadinessResult {
        let probes = sessionSources

        var issues: [ScanIssue] = []
        var warnings: [String] = []

        // Rust 缺失必须显式阻塞, 避免打包错误被误报为“没有会话源”.
        if collectorRuntime == .rustUnavailable {
            issues.append(ScanIssue(
                code: "RUST_COLLECTOR_UNAVAILABLE",
                stage: "scan",
                category: .dependency,
                retryable: false,
                suggestedAction: .retryLocalScan
            ))
            return ModuleReadinessResult(
                module: .agentUsage,
                readiness: .missingDependency,
                localDependencies: probes,
                connection: .notRequired,
                blockingReason: "Rust Collector 不存在或不可执行",
                issues: issues
            )
        }

        // 检查会话源
        let sessionProbes = sessionSources.filter { $0.kind == .sessionDirectory }
        let availableSessions = sessionProbes.filter { $0.status == .available }

        if availableSessions.isEmpty {
            for probe in sessionProbes where probe.status != .available {
                warnings.append("\(probe.detail ?? "会话源") 不可用")
            }
            issues.append(ScanIssue(
                code: "NO_SESSION_SOURCE",
                stage: "scan",
                category: .dependency,
                retryable: false,
                suggestedAction: .retryLocalScan
            ))
            return ModuleReadinessResult(
                module: .agentUsage,
                readiness: .missingDependency,
                localDependencies: probes,
                connection: .notRequired,
                blockingReason: "没有可用的本机会话源",
                warnings: warnings,
                issues: issues
            )
        }

        // 有部分会话源不可用 -> partial
        let hasUnavailableSessions = sessionProbes.contains { $0.status != .available }
        if hasUnavailableSessions {
            for probe in sessionProbes where probe.status != .available {
                warnings.append("\(probe.detail ?? "会话源") 暂不可用")
            }
        }

        let readiness: ModuleReadiness = hasUnavailableSessions ? .partial : .ready
        return ModuleReadinessResult(
            module: .agentUsage,
            readiness: readiness,
            localDependencies: probes,
            connection: .notRequired,
            warnings: warnings,
            issues: issues
        )
    }
}
