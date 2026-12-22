import Foundation

/// Sorting columns shared by the provider and model stats tables.
package enum RequestLogStatsColumn: String, CaseIterable, Hashable, Sendable {
    case name
    case requests
    case tokens
    case cost
    case cacheHitRate
    case speed
    case firstToken

    package var title: String {
        switch self {
        case .name: return "名称"
        case .requests: return "请求数"
        case .tokens: return "Tokens"
        case .cost: return "已计价费用"
        case .cacheHitRate: return "命中率"
        case .speed: return "速度"
        case .firstToken: return "首字"
        }
    }
}

/// Page-local sort state for the stats tables: default requests descending;
/// the first click on a column uses its "better first" direction, the next
/// click reverses it.
package struct RequestLogStatsSort: Equatable, Sendable {
    package var column: RequestLogStatsColumn
    package var ascending: Bool

    package init(
        column: RequestLogStatsColumn = .requests,
        ascending: Bool = RequestLogStatsSort.defaultAscending(for: .requests)
    ) {
        self.column = column
        self.ascending = ascending
    }

    package static func defaultAscending(for column: RequestLogStatsColumn) -> Bool {
        switch column {
        case .name, .firstToken: return true
        case .requests, .tokens, .cost, .cacheHitRate, .speed: return false
        }
    }

    package mutating func toggle(_ column: RequestLogStatsColumn) {
        if self.column == column {
            ascending.toggle()
        } else {
            self.column = column
            ascending = Self.defaultAscending(for: column)
        }
    }
}

/// Render-state priority for the provider/model tabs (design/17 §4.2.6).
package enum RequestLogStatsContentState: Equatable, Sendable {
    case loading
    case noAgentSelected
    case error(String)
    case missingStats
    case empty
    case content
}

/// Pure display policy for the request-log provider/model summary tabs:
/// built-in route labels, cell formatting, summary-bar cost口径 and sorting.
package enum RequestLogStatsPolicy {
    /// Pure display mapping for known route/config identifiers. Deliberately
    /// separate from `config/brand-registry.json`'s subscription provider names.
    package static let builtinProviderLabels: [String: String] = [
        "anthropic": "Anthropic",
        "openai": "OpenAI",
        "google": "Google",
        "xai": "xAI",
    ]

    // MARK: - Labels

    package static func providerLabel(agentId: String, providerId: String?) -> String {
        guard let raw = providerId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return "\(RequestLogViewModel.agentName(agentId)) · 会话日志"
        }
        return builtinProviderLabels[raw.lowercased()] ?? raw
    }

    package static func providerIdentifier(agentId: String, providerId: String?) -> String {
        guard let raw = providerId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return "\(agentId) · 会话日志"
        }
        return "\(agentId) · \(raw)"
    }

    package static func modelLabel(_ model: String?) -> String {
        guard let model, !model.isEmpty else { return "未标注模型" }
        return model
    }

    // MARK: - State machine

    package static func contentState(
        isLoading: Bool,
        hasSelectedAgents: Bool,
        errorMessage: String?,
        hasStats: Bool,
        hasRows: Bool
    ) -> RequestLogStatsContentState {
        if isLoading && !hasRows { return .loading }
        if !hasSelectedAgents { return .noAgentSelected }
        if let errorMessage, !errorMessage.isEmpty, !hasRows { return .error(errorMessage) }
        if !hasStats { return .missingStats }
        if !hasRows { return .empty }
        return .content
    }

    // MARK: - Summary bar cost

    package static func summaryIsUnpriced(
        total: UInt64,
        summary: RequestLogSummaryModel
    ) -> Bool {
        guard let priced = summary.pricedRequestCount else { return false }
        return total > 0 && priced == 0
    }

    package static func summaryCostText(
        total: UInt64,
        summary: RequestLogSummaryModel
    ) -> String {
        summaryIsUnpriced(total: total, summary: summary)
            ? "未计价"
            : RequestLogFormat.costSummary(summary.costUsd)
    }

    package static func summaryCostTooltip(
        total: UInt64,
        summary: RequestLogSummaryModel
    ) -> String? {
        guard let unpriced = summary.unpricedRequestCount, unpriced > 0 else { return nil }
        if summaryIsUnpriced(total: total, summary: summary) {
            return "共 \(RequestLogFormat.count(unpriced)) 条请求均未计价"
        }
        return "另有 \(RequestLogFormat.count(unpriced)) 条未计价请求未计入"
    }

    // MARK: - Cell formatting

    package static func costText(costUsd: Double, pricedRequestCount: UInt64) -> String {
        pricedRequestCount == 0 ? "未计价" : RequestLogFormat.costSummary(costUsd)
    }

    package static func costTooltip(
        costUsd: Double,
        pricedRequestCount: UInt64,
        unpricedRequestCount: UInt64
    ) -> String {
        if pricedRequestCount == 0 {
            return unpricedRequestCount > 0
                ? "共 \(RequestLogFormat.count(unpricedRequestCount)) 条请求均未计价"
                : "无已计价请求"
        }
        var text = RequestLogFormat.costSummary(costUsd)
        if unpricedRequestCount > 0 {
            text += "；另有 \(RequestLogFormat.count(unpricedRequestCount)) 条未计价请求未计入"
        }
        return text
    }

    package static func cacheHitRate(
        cacheReadTokens: UInt64,
        cacheableInputTokens: UInt64
    ) -> Double? {
        guard cacheableInputTokens > 0 else { return nil }
        return Double(cacheReadTokens) / Double(cacheableInputTokens)
    }

    package static func cacheHitRateText(
        cacheReadTokens: UInt64,
        cacheableInputTokens: UInt64
    ) -> String {
        guard let rate = cacheHitRate(
            cacheReadTokens: cacheReadTokens,
            cacheableInputTokens: cacheableInputTokens
        ) else {
            return "—"
        }
        return String(format: "%.1f%%", rate * 100)
    }

    package static func cacheHitRateTooltip(
        cacheReadTokens: UInt64,
        cacheableInputTokens: UInt64
    ) -> String {
        guard cacheableInputTokens > 0 else { return "无可缓存输入" }
        return "缓存读取 \(RequestLogFormat.count(cacheReadTokens)) / 可缓存输入 \(RequestLogFormat.count(cacheableInputTokens))"
    }

    package static func summarySpeed(
        speedOutputTokens: UInt64,
        speedLatencyMs: UInt64
    ) -> Double? {
        guard speedLatencyMs > 0 else { return nil }
        return Double(speedOutputTokens) * 1000 / Double(speedLatencyMs)
    }

    package static func summarySpeedText(
        speedOutputTokens: UInt64,
        speedLatencyMs: UInt64
    ) -> String {
        RequestLogSpeedPolicy.speedText(
            summarySpeed(speedOutputTokens: speedOutputTokens, speedLatencyMs: speedLatencyMs)
        )
    }

    package static func summarySpeedTooltip(
        speedOutputTokens: UInt64,
        speedLatencyMs: UInt64
    ) -> String {
        guard speedLatencyMs > 0 else { return "无达标明细" }
        let ms = speedLatencyMs > UInt64(Int64.max) ? Int64.max : Int64(speedLatencyMs)
        let duration = RequestLogFormat.duration(ms)
        return "达标明细 Σ输出 \(RequestLogFormat.count(speedOutputTokens)) ÷ Σ耗时 \(duration)"
    }

    package static func firstTokenText(
        nativeMedianMs: Int64?,
        nativeSampleCount: UInt64,
        estimatedMedianMs: Int64?,
        estimatedSampleCount: UInt64
    ) -> String {
        if nativeSampleCount > 0, let nativeMedianMs {
            return RequestLogFormat.duration(nativeMedianMs)
        }
        if estimatedSampleCount > 0, let estimatedMedianMs {
            return "≈\(RequestLogFormat.duration(estimatedMedianMs))"
        }
        return "—"
    }

    package static func firstTokenTooltip(
        nativeMedianMs: Int64?,
        nativeSampleCount: UInt64,
        estimatedMedianMs: Int64?,
        estimatedSampleCount: UInt64
    ) -> String {
        var parts: [String] = []
        if nativeSampleCount > 0, let nativeMedianMs {
            parts.append(
                "原生计时 \(RequestLogFormat.duration(nativeMedianMs))（\(RequestLogFormat.count(nativeSampleCount)) 条样本）"
            )
        }
        if estimatedSampleCount > 0, let estimatedMedianMs {
            parts.append(
                "按会话日志时间戳估算 ≈\(RequestLogFormat.duration(estimatedMedianMs))（\(RequestLogFormat.count(estimatedSampleCount)) 条样本）"
            )
        }
        return parts.isEmpty ? "无首字样本" : parts.joined(separator: " · ")
    }

    // MARK: - Sorting

    package static func sortedProviders(
        _ rows: [RequestLogProviderStatRow],
        by sort: RequestLogStatsSort
    ) -> [RequestLogProviderStatRow] {
        rows.sorted { left, right in
            let primary: ComparisonResult
            switch sort.column {
            case .name:
                primary = compareText(
                    providerSortName(left),
                    providerSortName(right),
                    ascending: sort.ascending
                )
            case .requests:
                primary = compareNumbers(
                    Double(left.requestCount),
                    Double(right.requestCount),
                    ascending: sort.ascending
                )
            case .tokens:
                primary = compareNumbers(
                    Double(left.tokens),
                    Double(right.tokens),
                    ascending: sort.ascending
                )
            case .cost:
                primary = compareNumbers(
                    costSortValue(left.costUsd, priced: left.pricedRequestCount),
                    costSortValue(right.costUsd, priced: right.pricedRequestCount),
                    ascending: sort.ascending
                )
            case .cacheHitRate:
                primary = compareNumbers(
                    cacheHitRate(
                        cacheReadTokens: left.cacheReadTokens,
                        cacheableInputTokens: left.cacheableInputTokens
                    ),
                    cacheHitRate(
                        cacheReadTokens: right.cacheReadTokens,
                        cacheableInputTokens: right.cacheableInputTokens
                    ),
                    ascending: sort.ascending
                )
            case .speed:
                primary = compareNumbers(
                    summarySpeed(
                        speedOutputTokens: left.speedOutputTokens,
                        speedLatencyMs: left.speedLatencyMs
                    ),
                    summarySpeed(
                        speedOutputTokens: right.speedOutputTokens,
                        speedLatencyMs: right.speedLatencyMs
                    ),
                    ascending: sort.ascending
                )
            case .firstToken:
                primary = compareNumbers(
                    firstTokenSortValue(left),
                    firstTokenSortValue(right),
                    ascending: sort.ascending
                )
            }
            if primary != .orderedSame { return primary == .orderedAscending }
            return compareProviderTie(left, right) == .orderedAscending
        }
    }

    package static func sortedModels(
        _ rows: [RequestLogModelStatRow],
        by sort: RequestLogStatsSort
    ) -> [RequestLogModelStatRow] {
        rows.sorted { left, right in
            let primary: ComparisonResult
            switch sort.column {
            case .name:
                primary = compareText(left.model, right.model, ascending: sort.ascending)
            case .requests:
                primary = compareNumbers(
                    Double(left.requestCount),
                    Double(right.requestCount),
                    ascending: sort.ascending
                )
            case .tokens:
                primary = compareNumbers(
                    Double(left.tokens),
                    Double(right.tokens),
                    ascending: sort.ascending
                )
            case .cost:
                primary = compareNumbers(
                    costSortValue(left.costUsd, priced: left.pricedRequestCount),
                    costSortValue(right.costUsd, priced: right.pricedRequestCount),
                    ascending: sort.ascending
                )
            case .cacheHitRate:
                primary = compareNumbers(
                    cacheHitRate(
                        cacheReadTokens: left.cacheReadTokens,
                        cacheableInputTokens: left.cacheableInputTokens
                    ),
                    cacheHitRate(
                        cacheReadTokens: right.cacheReadTokens,
                        cacheableInputTokens: right.cacheableInputTokens
                    ),
                    ascending: sort.ascending
                )
            case .speed:
                primary = compareNumbers(
                    summarySpeed(
                        speedOutputTokens: left.speedOutputTokens,
                        speedLatencyMs: left.speedLatencyMs
                    ),
                    summarySpeed(
                        speedOutputTokens: right.speedOutputTokens,
                        speedLatencyMs: right.speedLatencyMs
                    ),
                    ascending: sort.ascending
                )
            case .firstToken:
                primary = compareNumbers(
                    firstTokenSortValue(left),
                    firstTokenSortValue(right),
                    ascending: sort.ascending
                )
            }
            if primary != .orderedSame { return primary == .orderedAscending }
            return compareModelTie(left, right) == .orderedAscending
        }
    }

    // MARK: - Sorting helpers

    private static func providerSortName(_ row: RequestLogProviderStatRow) -> String {
        providerLabel(agentId: row.agentId, providerId: row.providerId)
    }

    private static func providerTieName(_ row: RequestLogProviderStatRow) -> String {
        providerIdentifier(agentId: row.agentId, providerId: row.providerId)
    }

    private static func costSortValue(_ costUsd: Double, priced: UInt64) -> Double? {
        priced == 0 ? nil : costUsd
    }

    private static func firstTokenSortValue(_ row: RequestLogProviderStatRow) -> Double? {
        if row.nativeFirstTokenSampleCount > 0, let median = row.nativeFirstTokenMedianMs {
            return Double(median)
        }
        if row.estimatedFirstTokenSampleCount > 0, let median = row.estimatedFirstTokenMedianMs {
            return Double(median)
        }
        return nil
    }

    private static func firstTokenSortValue(_ row: RequestLogModelStatRow) -> Double? {
        if row.nativeFirstTokenSampleCount > 0, let median = row.nativeFirstTokenMedianMs {
            return Double(median)
        }
        if row.estimatedFirstTokenSampleCount > 0, let median = row.estimatedFirstTokenMedianMs {
            return Double(median)
        }
        return nil
    }

    private static func compareNumbers(
        _ left: Double?,
        _ right: Double?,
        ascending: Bool
    ) -> ComparisonResult {
        switch (left, right) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case let (left?, right?):
            if left == right { return .orderedSame }
            let leftBefore = ascending ? left < right : left > right
            return leftBefore ? .orderedAscending : .orderedDescending
        }
    }

    private static func compareText(
        _ left: String?,
        _ right: String?,
        ascending: Bool
    ) -> ComparisonResult {
        switch (left, right) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case let (left?, right?):
            let result = left.lowercased().compare(right.lowercased())
            if result == .orderedSame { return .orderedSame }
            if ascending { return result }
            return result == .orderedAscending ? .orderedDescending : .orderedAscending
        }
    }

    private static func compareProviderTie(
        _ left: RequestLogProviderStatRow,
        _ right: RequestLogProviderStatRow
    ) -> ComparisonResult {
        compareTie(
            leftRequestCount: left.requestCount,
            rightRequestCount: right.requestCount,
            leftName: providerTieName(left),
            rightName: providerTieName(right),
            leftIdentifier: "\(left.agentId)\u{0}\(left.providerId ?? "")",
            rightIdentifier: "\(right.agentId)\u{0}\(right.providerId ?? "")"
        )
    }

    private static func compareModelTie(
        _ left: RequestLogModelStatRow,
        _ right: RequestLogModelStatRow
    ) -> ComparisonResult {
        compareTie(
            leftRequestCount: left.requestCount,
            rightRequestCount: right.requestCount,
            leftName: left.model ?? "",
            rightName: right.model ?? "",
            leftIdentifier: left.model ?? "",
            rightIdentifier: right.model ?? ""
        )
    }

    private static func compareTie(
        leftRequestCount: UInt64,
        rightRequestCount: UInt64,
        leftName: String,
        rightName: String,
        leftIdentifier: String,
        rightIdentifier: String
    ) -> ComparisonResult {
        if leftRequestCount != rightRequestCount {
            return leftRequestCount > rightRequestCount ? .orderedAscending : .orderedDescending
        }
        let nameOrder = leftName.lowercased().compare(rightName.lowercased())
        if nameOrder != .orderedSame { return nameOrder }
        if leftIdentifier != rightIdentifier {
            return leftIdentifier < rightIdentifier ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }
}
