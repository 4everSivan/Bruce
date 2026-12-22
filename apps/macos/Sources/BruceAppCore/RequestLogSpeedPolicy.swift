import Foundation

/// Single speed/eligibility policy for request-log rows (design/14 §4.2.11.4).
/// Thresholds match the shared contract fixture consumed by mac tests; Windows
/// will consume the same fixture when its UI is aligned (TD-014).
package enum RequestLogSpeedPolicy {
    package static let minOutputTokens: UInt64 = 200
    package static let minLatencyMs: Int64 = 1_000
    package static let maxTokensPerSecond: Double = 10_000

    package static func tokensPerSecond(
        output: UInt64,
        latencyMs: Int64?,
        statusCode: Int
    ) -> Double? {
        guard (200..<300).contains(statusCode),
              output >= minOutputTokens,
              let latencyMs,
              latencyMs >= minLatencyMs else {
            return nil
        }
        let speed = Double(output) / (Double(latencyMs) / 1_000)
        guard speed.isFinite, speed > 0, speed <= maxTokensPerSecond else {
            return nil
        }
        return speed
    }

    package static func speedText(_ speed: Double?) -> String {
        guard let speed else { return "—" }
        let value = speed >= 1
            ? String(Int(speed.rounded()))
            : String(format: "%.1f", speed)
        return "≈\(value)/s"
    }

    package static func timingSourceLabel(_ source: String?) -> String {
        switch source?.lowercased() {
        case "native":
            return "原生计时"
        case "estimated":
            return "按会话日志时间戳估算"
        default:
            return "未记录"
        }
    }
}
