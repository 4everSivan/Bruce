import CoreFoundation
import Darwin
import Foundation
import OSLog

/// macOS 宿主启动时区净化结果（T52, design/01 规则 3）。
package enum HostTimezoneSanitizationOutcome: Equatable, Sendable {
    /// 进程环境未设置 `TZ`，未执行任何变更。
    case notSet
    /// 显式设置了 `BRUCE_ALLOW_TZ_OVERRIDE=1`，保留 `TZ` 覆盖供测试/调试使用。
    case preservedByOverride(originalTZ: String)
    /// 检测到意外继承的 `TZ` 并已清除，系统时区缓存已重置至系统真实时区。
    case sanitized(
        originalTZ: String,
        restoredTimeZoneIdentifier: String
    )

    /// 非阻断诊断说明；未设置 `TZ` 时为 `nil`。
    package var diagnosticMessage: String? {
        switch self {
        case .notSet:
            return nil
        case .preservedByOverride(let originalTZ):
            return "保留显式 TZ 覆盖 (\(originalTZ))，已设置 \(HostTimezoneGuard.allowOverrideEnvironmentKey)=\(HostTimezoneGuard.allowOverrideEnabledValue)"
        case .sanitized(let originalTZ, let restored):
            return "启动时清除了意外继承的 TZ 环境变量 (\(originalTZ))，已恢复系统时区 (\(restored))"
        }
    }
}

/// macOS GUI 宿主启动防 `TZ` 污染守卫（T52, design/01 规则 3）。
///
/// 当 BruceApp 从带 `TZ` 变量的终端或 Agent Shell 启动时，Foundation 的
/// `TimeZone.current` / `Calendar.current` / `DateFormatter` 均会被 `TZ` 劫持；
/// 本守卫在启动最早阶段（早于 Scheduler / Model / Formatters 初始化）清除意外
/// 继承的 `TZ` 并重置系统时区缓存，除非显式设置 `BRUCE_ALLOW_TZ_OVERRIDE=1`。
package enum HostTimezoneGuard {
    package static let tzEnvironmentKey = "TZ"
    package static let allowOverrideEnvironmentKey = "BRUCE_ALLOW_TZ_OVERRIDE"
    package static let allowOverrideEnabledValue = "1"

    private static let logger = Logger(
        subsystem: "com.bruce.app",
        category: "timezone"
    )

    /// 检查并按需净化当前进程的 `TZ` 环境变量与 Foundation/CoreFoundation 系统时区缓存。
    ///
    /// - Parameter diagnosticSink: 可选非阻断诊断回调；未提供时写入 OSLog `.notice`，
    ///   绝不阻塞启动或触发错误态。
    @discardableResult
    package static func sanitizeProcessEnvironment(
        diagnosticSink: ((String) -> Void)? = nil
    ) -> HostTimezoneSanitizationOutcome {
        guard let rawTZ = readEnvironmentVariable(tzEnvironmentKey) else {
            return .notSet
        }
        if readEnvironmentVariable(allowOverrideEnvironmentKey) == allowOverrideEnabledValue {
            return .preservedByOverride(originalTZ: rawTZ)
        }

        unsetenv(tzEnvironmentKey)
        tzset()
        CFTimeZoneResetSystem()
        NSTimeZone.resetSystemTimeZone()

        let restoredIdentifier = TimeZone.autoupdatingCurrent.identifier
        let outcome = HostTimezoneSanitizationOutcome.sanitized(
            originalTZ: rawTZ,
            restoredTimeZoneIdentifier: restoredIdentifier
        )
        if let message = outcome.diagnosticMessage {
            if let diagnosticSink {
                diagnosticSink(message)
            } else {
                logger.notice("\(message, privacy: .public)")
            }
        }
        return outcome
    }

    /// 解析 `/etc/localtime` 软链指向的 IANA 系统时区标识（供测试核对系统真实时区）。
    package static func systemLocaltimeIANAIdentifier(
        localtimePath: String = "/etc/localtime"
    ) -> String? {
        let resolved = URL(fileURLWithPath: localtimePath)
            .resolvingSymlinksInPath()
            .path
        for marker in ["/zoneinfo/", "/zoneinfo.default/"] {
            if let range = resolved.range(of: marker) {
                let identifier = String(resolved[range.upperBound...])
                if !identifier.isEmpty {
                    return identifier
                }
            }
        }
        return nil
    }

    private static func readEnvironmentVariable(_ key: String) -> String? {
        guard let pointer = getenv(key) else {
            return nil
        }
        return String(cString: pointer)
    }
}
