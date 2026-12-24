import Foundation

/// Shared request-log formatting helpers (moved from `BruceApp` so the Harness and
/// the stats policy can test them without the executable target).
package enum RequestLogFormat {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    package static func time(_ millis: Int64) -> String {
        timeFormatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    package static func dateTime(_ millis: Int64) -> String {
        dateTimeFormatter.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }

    package static func count(_ value: UInt64) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    package static func tokens(_ value: UInt64) -> String {
        if value >= 1_000_000_000 {
            return String(format: "%.2fB", Double(value) / 1_000_000_000)
        }
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", Double(value) / 1_000)
        }
        return String(value)
    }

    package static func rowCost(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value >= 0.1
            ? String(format: "$%.2f", value)
            : String(format: "$%.4f", value)
    }

    package static func costSummary(_ value: Double) -> String {
        String(format: "$%.2f", value)
    }

    package static func duration(_ millis: Int64?) -> String {
        guard let millis, millis > 0 else { return "—" }
        if millis >= 1000 {
            return String(format: "%.2fs", Double(millis) / 1000)
        }
        return "\(millis)ms"
    }
}
