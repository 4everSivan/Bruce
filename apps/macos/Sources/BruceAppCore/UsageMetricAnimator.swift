import Foundation

/// Token / Agent 用量卡数值原位更新动画的解析值类型 (C295 / C334):
/// 覆盖 Hero 总量 / 四格细分 / 估算费用 / 环比胶囊 / 缓存省费 / 半年汇总与按月芯片 / 模型速率与身份胶囊。
package enum UsageMetricValue: Equatable, Sendable {
    case tokenCount(Double)
    case currency(prefix: String, amount: Double, decimals: Int)
    case percent(Double)
    case dayDelta(Double)
    case speed(Double)
    case prefixedPercent(prefix: String, value: Double)
    case countSuffix(value: Double, suffix: String)
}

/// Token 用量卡原位数值更新插值与热力图变更检测纯逻辑 (C295):
/// - 全部在 `BruceAppCore` 可脱离 SwiftUI 单元测试;
/// - 终帧 (`progress >= 0.999`) 与首帧 (`progress <= 0.001`) 恒返回精确展示文案, 零浮点误差漂移;
/// - 占位符 (`"—"`) 与真实数值互切时不从 0 伪增长, 走平滑淡切。
package enum UsageMetricAnimator {
    /// 解析 `PanelFormat.tokenCount` 输出文案 (如 `"900"`, `"70.5K"`, `"124.3M"`, `"5.24B"`).
    package static func parseTokenCount(_ text: String) -> UsageMetricValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—" else { return nil }

        let multiplier: Double
        let numberPart: Substring
        if trimmed.hasSuffix("B") {
            multiplier = 1_000_000_000
            numberPart = trimmed.dropLast()
        } else if trimmed.hasSuffix("M") {
            multiplier = 1_000_000
            numberPart = trimmed.dropLast()
        } else if trimmed.hasSuffix("K") {
            multiplier = 1_000
            numberPart = trimmed.dropLast()
        } else {
            multiplier = 1
            numberPart = trimmed[...]
        }

        guard let value = Double(numberPart), value.isFinite, value >= 0 else {
            return nil
        }
        return .tokenCount(value * multiplier)
    }

    /// 解析带前缀的金额文案 (如 `"≈ ¥2.70"`, `"¥1.25"`, `"省 ¥0.305"`, `"$1.28"`).
    package static func parseCurrency(_ text: String) -> UsageMetricValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—" else { return nil }
        guard let firstDigit = trimmed.firstIndex(where: { $0.isNumber }) else {
            return nil
        }
        let prefix = String(trimmed[..<firstDigit])
        let numberSubstring = trimmed[firstDigit...]
        guard !numberSubstring.isEmpty,
              numberSubstring.allSatisfy({ $0.isNumber || $0 == "." }),
              let amount = Double(numberSubstring),
              amount.isFinite,
              amount >= 0
        else {
            return nil
        }
        let decimals: Int
        if let dotIndex = numberSubstring.firstIndex(of: ".") {
            let fracCount = numberSubstring.distance(from: numberSubstring.index(after: dotIndex), to: numberSubstring.endIndex)
            decimals = min(max(fracCount, 2), 3)
        } else {
            decimals = 2
        }
        return .currency(prefix: prefix, amount: amount, decimals: decimals)
    }

    /// 解析无符号百分比文案 (如 `"97%"`).
    package static func parsePercent(_ text: String) -> UsageMetricValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("%"),
              !trimmed.hasPrefix("↑"),
              !trimmed.hasPrefix("↓"),
              !trimmed.hasPrefix("+"),
              !trimmed.hasPrefix("-")
        else {
            return nil
        }
        let numberPart = trimmed.dropLast()
        guard let value = Double(numberPart), value.isFinite, value >= 0 else {
            return nil
        }
        return .percent(value)
    }

    /// 解析较昨日环比文案 (`"↑14%"`, `"↓8%"`, `"持平"`, `"↑999%+"`).
    package static func parseDayDelta(_ text: String) -> UsageMetricValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed == "持平" {
            return .dayDelta(0)
        }
        if trimmed.hasPrefix("↑") {
            var body = trimmed.dropFirst()
            if body.hasSuffix("+") { body = body.dropLast() }
            guard body.hasSuffix("%"),
                  let value = Double(body.dropLast()),
                  value.isFinite,
                  value >= 0
            else {
                return nil
            }
            return .dayDelta(value)
        }
        if trimmed.hasPrefix("↓") {
            let body = trimmed.dropFirst()
            guard body.hasSuffix("%"),
                  let value = Double(body.dropLast()),
                  value.isFinite,
                  value >= 0
            else {
                return nil
            }
            return .dayDelta(-value)
        }
        return nil
    }

    /// 解析模型输出速度文案 (C334, 无 `≈` 符号, 如 `"68/s"`, `"0.8/s"`); `"—"` 返回 nil。
    package static func parseSpeed(_ text: String) -> UsageMetricValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("/s"), trimmed != "—" else { return nil }
        let numberPart = trimmed.dropLast(2)
        guard !numberPart.isEmpty,
              let value = Double(numberPart),
              value.isFinite,
              value > 0
        else {
            return nil
        }
        return .speed(value)
    }

    /// 解析带前缀百分比文案 (C334, 如 `"占 69%"`); `"占 <1%"` 返回 nil 走柔和淡切。
    package static func parsePrefixedPercent(_ text: String) -> UsageMetricValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("%") else { return nil }
        let body = trimmed.dropLast()
        guard let firstDigit = body.firstIndex(where: { $0.isNumber }) else { return nil }
        let prefix = String(body[..<firstDigit])
        guard !prefix.isEmpty, !prefix.contains("<"), !prefix.contains("↑"), !prefix.contains("↓") else {
            return nil
        }
        let numberPart = body[firstDigit...]
        guard !numberPart.isEmpty,
              numberPart.allSatisfy({ $0.isNumber || $0 == "." }),
              let value = Double(numberPart),
              value.isFinite,
              value >= 0
        else {
            return nil
        }
        return .prefixedPercent(prefix: prefix, value: value)
    }

    /// 解析带后缀计数的文案 (C334, 如 `"4 活跃"`).
    package static func parseCountSuffix(_ text: String) -> UsageMetricValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first.isNumber else { return nil }
        let digits = trimmed.prefix(while: { $0.isNumber })
        let suffix = String(trimmed.dropFirst(digits.count))
        guard !digits.isEmpty, !suffix.isEmpty, let value = Double(digits), value.isFinite else {
            return nil
        }
        return .countSuffix(value: value, suffix: suffix)
    }

    /// 解析 Agent 身份行右侧胶囊文案 (`"4 活跃"` 或 `"占 69%"`), 跨形态互切时走柔和淡切。
    package static func parseIdentityPill(_ text: String) -> UsageMetricValue? {
        parsePrefixedPercent(text) ?? parseCountSuffix(text)
    }

    /// 解析四格细分项: 命中率走百分比, 其余 token 计数优先直接消费原始整型 `item.value`.
    package static func parseBreakdown(_ item: UsageBreakdownItem) -> UsageMetricValue? {
        if item.valueText.hasSuffix("%") {
            return parsePercent(item.valueText)
        }
        let trimmed = item.valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—" else { return nil }
        if item.value > 0 || trimmed == "0" {
            return .tokenCount(Double(item.value))
        }
        return parseTokenCount(trimmed)
    }

    /// 判断起止解析值是否属于同一可连续插值的数值域。
    package static func canInterpolate(from: UsageMetricValue?, to: UsageMetricValue?) -> Bool {
        switch (from, to) {
        case (.tokenCount, .tokenCount),
             (.percent, .percent),
             (.dayDelta, .dayDelta),
             (.speed, .speed):
            return true
        case let (.currency(p1, _, _), .currency(p2, _, _)):
            return p1 == p2
        case let (.prefixedPercent(p1, _), .prefixedPercent(p2, _)):
            return p1 == p2
        case let (.countSuffix(_, s1), .countSuffix(_, s2)):
            return s1 == s2
        default:
            return false
        }
    }

    /// 按归一化进度 `0...1` 计算当前帧展示文案; 边界帧严格返回原始文案保证零误差。
    package static func interpolatedText(
        fromText: String,
        toText: String,
        fromValue: UsageMetricValue?,
        toValue: UsageMetricValue?,
        progress: Double
    ) -> String {
        if fromText == toText { return toText }
        let t = min(max(progress, 0), 1)
        if t <= 0.001 { return fromText }
        if t >= 0.999 { return toText }

        switch (fromValue, toValue) {
        case let (.tokenCount(a), .tokenCount(b)):
            let raw = max(0, a + (b - a) * t)
            return PanelFormat.tokenCount(Int(raw.rounded()))

        case let (.currency(p1, a, _), .currency(p2, b, decimals)) where p1 == p2:
            let raw = max(0, a + (b - a) * t)
            return p2 + String(format: "%.*f", decimals, raw)

        case let (.percent(a), .percent(b)):
            let raw = min(100, max(0, a + (b - a) * t))
            return String(format: "%.0f%%", raw.rounded())

        case let (.dayDelta(a), .dayDelta(b)):
            let rounded = Int((a + (b - a) * t).rounded())
            if rounded > 999 { return "↑999%+" }
            if rounded > 0 { return "↑\(rounded)%" }
            if rounded < 0 { return "↓\(abs(rounded))%" }
            return "持平"

        case let (.speed(a), .speed(b)):
            let raw = max(0.1, a + (b - a) * t)
            return PanelFormat.speedText(raw)

        case let (.prefixedPercent(p1, a), .prefixedPercent(p2, b)) where p1 == p2:
            let raw = min(100, max(0, a + (b - a) * t))
            return "\(p2)\(Int(raw.rounded()))%"

        case let (.countSuffix(a, s1), .countSuffix(b, s2)) where s1 == s2:
            let raw = max(0, Int((a + (b - a) * t).rounded()))
            return "\(raw)\(s2)"

        default:
            return t < 0.38 ? fromText : toText
        }
    }

    /// 单次更新的帧锁强调曲线 (`0 -> 1 -> 0`), 零 Timer、零循环。
    package static func emphasisPulse(progress: Double) -> Double {
        guard progress > 0.001, progress < 0.999 else { return 0 }
        return sin(progress * .pi)
    }

    /// 非数值互切 (`"—"` ↔ 真实值) 的柔和淡切透明度曲线; 数值连续滚动保持恒定 1.0。
    package static func crossfadeOpacity(progress: Double, isNumericInterpolation: Bool) -> Double {
        guard !isNumericInterpolation, progress > 0.001, progress < 0.999 else { return 1 }
        if progress < 0.38 {
            return max(0.24, 1 - (progress / 0.38) * 0.76)
        }
        return min(1, 0.24 + ((progress - 0.38) / 0.62) * 0.76)
    }

    /// 识别热力图在同日窗口内真正发生数据更新的格子下标 (主题/深浅切换或跨日平移返回空集)。
    package static func changedHeatmapCellIndices(
        previous: [UsageHeatmapCell?],
        current: [UsageHeatmapCell?]
    ) -> Set<Int> {
        guard !previous.isEmpty, previous.count == current.count else { return [] }
        var changed: Set<Int> = []
        for index in previous.indices {
            guard let oldCell = previous[index],
                  let newCell = current[index],
                  oldCell.date == newCell.date
            else {
                continue
            }
            if oldCell.level != newCell.level || oldCell.total != newCell.total {
                changed.insert(index)
            }
        }
        return changed
    }
}
