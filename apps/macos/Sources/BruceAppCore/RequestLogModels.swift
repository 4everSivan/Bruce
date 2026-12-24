import Foundation

/// Request-log time slices. The server retains 30 days, so `allTime` is not offered.
package enum RequestLogRange: String, CaseIterable, Identifiable, Sendable {
    case today
    case sevenDays
    case thirtyDays

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .today: return "今日"
        case .sevenDays: return "近 7 天"
        case .thirtyDays: return "近 30 天"
        }
    }

    /// 与用量快照相映射的时间范围 (design/14 §4.2.12: 图标集合按该范围使用过的 Agent 生成)。
    package var analyticsTimeRange: AnalyticsTimeRange {
        switch self {
        case .today: return .today
        case .sevenDays: return .sevenDays
        case .thirtyDays: return .thirtyDays
        }
    }

    package func startDate(now: Date = Date()) -> Date {
        switch self {
        case .today:
            return Calendar.current.startOfDay(for: now)
        case .sevenDays:
            return now.addingTimeInterval(-7 * 24 * 60 * 60)
        case .thirtyDays:
            return now.addingTimeInterval(-30 * 24 * 60 * 60)
        }
    }
}

package struct RequestLogQuery: Equatable, Sendable {
    package var start: Int64
    package var end: Int64
    package var agentIDs: [String]
    package var model: String?
    package var page: Int
    package var pageSize: Int

    package init(
        start: Int64,
        end: Int64,
        agentIDs: [String] = [],
        model: String? = nil,
        page: Int = 0,
        pageSize: Int = 50
    ) {
        self.start = start
        self.end = end
        self.agentIDs = agentIDs
        self.model = model
        self.page = page
        self.pageSize = pageSize
    }
}

/// 请求日志 Agent 单选筛选策略 (design/14 §4.2.12):
/// 默认「全部」（不做 Agent 过滤，查询传受支持全集）；点图标只筛该 Agent，
/// 重复点击保持选中不取消；可选项仅限当前时间范围使用过的受支持 Agent。
package struct RequestLogAgentFilter: Equatable, Sendable {
    package static let supportedAgentIDs: Set<String> = [
        "claude-code", "codex", "antigravity", "zcode",
    ]

    /// nil 表示「全部」；否则为唯一选中的受支持 Agent。
    package private(set) var selectedAgentID: String?

    package init(selectedAgentID: String? = nil) {
        self.selectedAgentID = selectedAgentID.flatMap {
            Self.supportedAgentIDs.contains($0) ? $0 : nil
        }
    }

    package var isAll: Bool { selectedAgentID == nil }

    /// 查询使用的 Agent 集合：全部时传受支持全集，否则仅当前选中 Agent。
    package var queryAgentIDs: Set<String> {
        if let selectedAgentID { return [selectedAgentID] }
        return Self.supportedAgentIDs
    }

    /// 回到「全部」；重复点击保持全选（返回 false）。
    @discardableResult
    package mutating func selectAll() -> Bool {
        guard selectedAgentID != nil else { return false }
        selectedAgentID = nil
        return true
    }

    /// 单选某 Agent；重复点击当前图标保持选中（不取消，返回 false）。
    @discardableResult
    package mutating func select(_ id: String) -> Bool {
        guard Self.supportedAgentIDs.contains(id) else { return false }
        guard selectedAgentID != id else { return false }
        selectedAgentID = id
        return true
    }

    /// 可选项随日期范围/用量变化后校验当前选择：选中 Agent 不在集合中则回落「全部」。
    @discardableResult
    package mutating func reconcile(availableIDs: Set<String>) -> Bool {
        guard let selectedAgentID, !availableIDs.contains(selectedAgentID) else { return false }
        self.selectedAgentID = nil
        return true
    }
}

/// 请求日志页内三个页签 (design/17 §4.2.6)；切换只改 ViewModel 状态，不发起查询。
package enum RequestLogTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case entries
    case providers
    case models

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .entries: return "请求日志"
        case .providers: return "供应商"
        case .models: return "模型"
        }
    }
}

package struct RequestLogSummaryModel: Codable, Equatable, Sendable {
    package let tokens: UInt64
    package let costUsd: Double
    package let avgTokens: UInt64
    /// Optional for compatibility with older collectors (design/17 §3.6).
    package let pricedRequestCount: UInt64?
    package let unpricedRequestCount: UInt64?

    package init(
        tokens: UInt64,
        costUsd: Double,
        avgTokens: UInt64,
        pricedRequestCount: UInt64? = nil,
        unpricedRequestCount: UInt64? = nil
    ) {
        self.tokens = tokens
        self.costUsd = costUsd
        self.avgTokens = avgTokens
        self.pricedRequestCount = pricedRequestCount
        self.unpricedRequestCount = unpricedRequestCount
    }

    package static let empty = RequestLogSummaryModel(tokens: 0, costUsd: 0, avgTokens: 0)
}

package struct RequestLogEntryModel: Codable, Identifiable, Equatable, Sendable {
    package let requestId: String
    package let agentId: String
    package let model: String?
    package let rawModel: String?
    /// Source-recorded provider identifier (design/17 §4.2.2); nil when absent
    /// or rejected at collection.
    package let providerId: String?
    package let occurredAt: Int64
    package let input: UInt64
    package let output: UInt64
    package let cacheRead: UInt64
    package let cacheCreation: UInt64
    package let cacheCreation1h: UInt64?
    package let costUsd: Double?
    /// Price-catalog key that priced this row; nil when unpriced (C249).
    package let pricingModel: String?
    package let statusCode: Int
    package let project: String?
    package let fidelity: String
    package let latencyMs: Int64?
    package let firstTokenMs: Int64?
    /// `native` / `estimated` / nil (no timing or legacy v1 row).
    package let timingSource: String?

    package var id: String { requestId }

    /// Estimated output speed for session-log rows (design/14 §4.2.11.4):
    /// output ÷ total latency (first-token wait included), gated by the shared
    /// speed policy (2xx, output ≥ 200, latency ≥ 1s, ≤ 10,000 tok/s).
    package var speedTokensPerSecond: Double? {
        RequestLogSpeedPolicy.tokensPerSecond(
            output: output,
            latencyMs: latencyMs,
            statusCode: statusCode
        )
    }

    package var speedText: String {
        RequestLogSpeedPolicy.speedText(speedTokensPerSecond)
    }

    package var timingSourceText: String {
        RequestLogSpeedPolicy.timingSourceLabel(timingSource)
    }

    /// 表格/详情展示用模型名：优先归一化模型；归一化失败（如 Antigravity
    /// Orchestrator 模式）回退原始标签；两者皆缺才显示「未标注模型」。
    package var displayModel: String {
        if let model, !model.isEmpty { return model }
        if let rawModel, !rawModel.isEmpty { return rawModel }
        return "未标注模型"
    }

    /// 详情 Sheet「计价模型」: 实际命中的价卡键; 未命中价卡 (如 Orchestrator) 显示「未计价」。
    package var pricingModelText: String {
        if let pricingModel, !pricingModel.isEmpty { return pricingModel }
        return "未计价"
    }

    package var totalTokens: UInt64 {
        input + output + cacheRead + cacheCreation
    }
}

package struct RequestLogPageModel: Codable, Equatable, Sendable {
    package let total: UInt64
    package let page: Int
    package let pageSize: Int
    package let summary: RequestLogSummaryModel?
    package let models: [String]?
    package let entries: [RequestLogEntryModel]
    package let notice: String?
    /// Optional for compatibility with older collectors; `empty` carries a
    /// non-nil `.empty` so local empty states never look like a legacy payload.
    package let stats: RequestLogStatsModel?

    /// collector 自 C249 起空库响应也返回零值 summary; 缺字段的旧响应按零值处理,
    /// 不再用当前页条目拼凑 (那只是一页而非筛选全集)。
    package var effectiveSummary: RequestLogSummaryModel {
        summary ?? .empty
    }

    package static let empty = RequestLogPageModel(
        total: 0,
        page: 0,
        pageSize: 50,
        summary: .empty,
        models: [],
        entries: [],
        notice: nil,
        stats: .empty
    )
}

package enum RequestLogClientError: Error, Equatable, LocalizedError, Sendable {
    case missingExecutable
    case launchFailed
    case timedOut
    case processFailed(exitCode: Int32)
    case invalidEnvelope
    case collector(String)

    package var errorDescription: String? {
        switch self {
        case .missingExecutable:
            return "未找到 Bruce Collector, 无法查询请求日志"
        case .launchFailed:
            return "请求日志查询进程启动失败"
        case .timedOut:
            return "请求日志查询超时"
        case let .processFailed(exitCode):
            return "请求日志查询进程退出码 \(exitCode)"
        case .invalidEnvelope:
            return "请求日志查询返回格式无效"
        case let .collector(message):
            return message
        }
    }
}
