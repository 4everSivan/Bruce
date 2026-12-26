import BruceOnboardingCore
import Foundation

// MARK: - SubscriptionCardPolicy

/// 订阅用量卡的展示判定 (design/03 规则 32 · T49): 额度排布、账号摘要、失败分级与多服务合并.
/// 全部为纯函数; 视图只取结果排版, 不自行解读状态码.
package enum SubscriptionCardPolicy: Sendable {
    /// 多账号收起态最多展示的账号数 (T64: 单行最多 3 个账号, 对齐 C283 5h/周/月单行三列规范).
    package static let digestLimit = 3
    /// 纵向级联订阅用量卡收起态最多展示的服务数 (design/03 规则 32 · C295 方案 A).
    package static let collapsedSectionLimit = 2
    /// 纵向级联订阅卡收起态标题行右侧最多堆叠展示的折叠服务微缩徽章数，超出后以 `+N` 汇总.
    package static let collapsedHiddenBadgeLimit = 3
    /// 判定为「正在消耗」的短周期主窗口上限（分钟）：覆盖每 5 小时 / 每日（≤ 24 小时）.
    package static let activeShortWindowMaxMinutes = 1_440
    /// 实时高危保送阈值（百分比）：仅对今日确实在消耗的服务触发高危前置（≥ 80%）.
    package static let criticalUsageThreshold: Double = 80.0
    /// 合并为「网络异常」横幅所需的最少服务数.
    package static let sharedOutageMinimum = 3

    // MARK: 今日真实消费信号与收起态动态选取 (仅纵向级联收起态生效，展开与 Tab 恒定保持用户排序)

    /// 今日订阅活跃消费信号 (design/03 规则 32 · C295):
    /// 仅凭历史周/月累计占比无法证明「今天正在使用」（如 Ollama 上周已用 85% 月额但今日未用）。
    /// 本结构汇聚两类可验证的「今日真实使用」外部信号，并与各段 5h/日短窗实时用量共同驱动收起态选卡。
    package struct TodayActivity: Equatable, Sendable {
        package static let empty = TodayActivity()

        /// 今日实测额度正向增量（key 为 `badgeProviderID`）：窗口 `usedPercent` 上涨累计百分点或纯余额型余额实扣正值.
        package let quotaDeltas: [String: Double]
        /// 今日最近一次观测到额度实际消耗的时间戳（epoch 秒）.
        package let lastConsumedAt: [String: TimeInterval]
        /// 今日关联本机 Agent / 模型消耗的 Token 总量（key 为 `badgeProviderID`）.
        package let localTokens: [String: Int]

        package init(
            quotaDeltas: [String: Double] = [:],
            lastConsumedAt: [String: TimeInterval] = [:],
            localTokens: [String: Int] = [:]
        ) {
            self.quotaDeltas = quotaDeltas
            self.lastConsumedAt = lastConsumedAt
            self.localTokens = localTokens
        }
    }

    /// 当日订阅额度差分状态 (纯值类型，可按本地自然日持久化于 UserDefaults，零凭据信息，跨日自动归零).
    package struct TodayQuotaDeltaState: Codable, Equatable, Sendable {
        package var dayKey: String
        package var lastWindowPercents: [String: [String: Double]]
        package var lastBalances: [String: Double]
        package var quotaDeltas: [String: Double]
        package var lastConsumedAt: [String: TimeInterval]

        package init(
            dayKey: String = "",
            lastWindowPercents: [String: [String: Double]] = [:],
            lastBalances: [String: Double] = [:],
            quotaDeltas: [String: Double] = [:],
            lastConsumedAt: [String: TimeInterval] = [:]
        ) {
            self.dayKey = dayKey
            self.lastWindowPercents = lastWindowPercents
            self.lastBalances = lastBalances
            self.quotaDeltas = quotaDeltas
            self.lastConsumedAt = lastConsumedAt
        }

        /// 观测本轮最新订阅段列表，仅统计实时有效快照（非 stale/error/blocked）的当日正向增量。
        /// - Returns: 状态发生变化时返回 `true`（便于外层按需落盘）.
        @discardableResult
        package mutating func observe(
            sections: [SubscriptionProviderSection],
            now: Date,
            calendar: Calendar = .current
        ) -> Bool {
            let todayKey = Self.localDayKey(for: now, calendar: calendar)
            let before = self

            if dayKey != todayKey {
                dayKey = todayKey
                lastWindowPercents = [:]
                lastBalances = [:]
                quotaDeltas = [:]
                lastConsumedAt = [:]
            }

            let nowEpoch = now.timeIntervalSince1970
            for section in sections {
                let providerID = section.badgeProviderID

                // 1. 窗口型实时有效快照差分（过滤 < 0.05% 的舍入抖动）
                let freshWindows = SubscriptionCardPolicy.freshWindowSnapshots(in: section)
                if !freshWindows.isEmpty {
                    let prevWindows = lastWindowPercents[providerID]
                    var nextWindows = prevWindows ?? [:]
                    for (windowKey, usedPercent) in freshWindows {
                        if let prev = prevWindows?[windowKey], usedPercent > prev + 0.05 {
                            quotaDeltas[providerID, default: 0] += (usedPercent - prev)
                            lastConsumedAt[providerID] = nowEpoch
                        }
                        nextWindows[windowKey] = usedPercent
                    }
                    lastWindowPercents[providerID] = nextWindows
                }

                // 2. 纯余额型实时有效快照差分（余额实扣 > 0.001 即视为当日正在消耗）
                let isFreshBalanceOnly = section.windows.isEmpty
                    && !section.isMultiAccount
                    && !SubscriptionCardPolicy.isFullyDown(section)
                    && section.lastSuccessText == nil
                if isFreshBalanceOnly, let balance = section.balance, balance.amount.isFinite {
                    if let prevBalance = lastBalances[providerID], prevBalance - balance.amount > 0.001 {
                        quotaDeltas[providerID, default: 0] += (prevBalance - balance.amount)
                        lastConsumedAt[providerID] = nowEpoch
                    }
                    lastBalances[providerID] = balance.amount
                }
            }

            return self != before
        }

        package static func localDayKey(for date: Date, calendar: Calendar = .current) -> String {
            let comps = calendar.dateComponents([.year, .month, .day], from: date)
            return String(
                format: "%04d-%02d-%02d",
                comps.year ?? 0,
                comps.month ?? 0,
                comps.day ?? 0
            )
        }
    }

    /// 从当日 `AgentUsageArtifact.agents` 推导各订阅 Provider 今日关联本机 Token 消耗总量 (C295):
    /// - 优先按 `BuiltinCodingPlanCatalog.defaultCatalog` 的 `modelPrefixes` 逐模型归属（支持 Claude Code 接第三方代理模型如 GLM/Kimi 准确归到对应订阅）；
    /// - 未命中具体模型前缀的剩余 Token 再按 `agentIds` 归属（如 `opencode` → `opencodeGo`）；
    /// - 明确识别含 `ollama` 字样的模型归属 `ollama`，今日未跑 Ollama 模型则严格为 0。
    package static func todayLocalTokens(
        from artifact: AgentUsageArtifact,
        vendors: [CodingPlanVendor] = BuiltinCodingPlanCatalog.allVendors
    ) -> [String: Int] {
        struct ProviderMatcher {
            let providerID: String
            let modelPrefixes: [String]
            let agentIDs: Set<String>
        }

        let matchers: [ProviderMatcher] = vendors.compactMap { vendor in
            guard let rawIntegrated = vendor.integratedProviderId, !rawIntegrated.isEmpty else {
                return nil
            }
            let canonical = SubscriptionPresentationPolicy.providerID(forServiceID: rawIntegrated)
            var prefixes = vendor.modelMatching.modelPrefixes
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            if canonical == "ollama" && !prefixes.contains("ollama") {
                prefixes.append("ollama")
            }
            let agents = Set(
                vendor.modelMatching.agentIds
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    .filter { !$0.isEmpty }
            )
            return ProviderMatcher(
                providerID: canonical,
                modelPrefixes: prefixes,
                agentIDs: agents
            )
        }

        func matchModel(_ rawModel: String) -> String? {
            let normalized = rawModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty else { return nil }
            // 支持 provider/model 或 provider:model 写法（如 "ollama/qwen3"、"anthropic/claude-opus"）
            let segments = normalized.split { $0 == "/" || $0 == ":" }.map(String.init)
            if segments.first == "ollama" || normalized.contains("ollama") {
                return "ollama"
            }
            let leaf = segments.last ?? normalized
            for matcher in matchers {
                for prefix in matcher.modelPrefixes {
                    if normalized.hasPrefix(prefix) || leaf.hasPrefix(prefix) {
                        return matcher.providerID
                    }
                }
            }
            return nil
        }

        func matchAgent(_ rawAgentID: String) -> String? {
            let normalized = rawAgentID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty else { return nil }
            return matchers.first { $0.agentIDs.contains(normalized) }?.providerID
        }

        var totals: [String: Int] = [:]
        for agent in artifact.agents where agent.today.total > 0 {
            let modelEntries: [(String, Int)]
            if let models = agent.models, !models.isEmpty {
                modelEntries = models.filter { $0.value > 0 }.map { ($0.key, $0.value) }
            } else if let todayModels = agent.todayModels, !todayModels.isEmpty {
                modelEntries = todayModels.filter { $0.total > 0 }.map { ($0.model, $0.total) }
            } else {
                modelEntries = []
            }

            var matchedTokens = 0
            for (modelName, tokens) in modelEntries {
                if let providerID = matchModel(modelName) {
                    totals[providerID, default: 0] += tokens
                    matchedTokens += tokens
                }
            }

            let unmatchedTokens = max(0, agent.today.total - matchedTokens)
            if unmatchedTokens > 0, let providerID = matchAgent(agent.id) {
                totals[providerID, default: 0] += unmatchedTokens
            }
        }
        return totals
    }

    /// 纵向级联订阅卡收起态的动态选取结果 (design/03 规则 32 · C295):
    /// `visible` 按今日活跃消耗从高到低展示最多 2 项；`hidden` 按用户自定义原顺序保留剩余项。
    package struct CollapsedSelection: Equatable, Sendable {
        package let visible: [SubscriptionProviderSection]
        package let hidden: [SubscriptionProviderSection]

        /// 标题行右对齐堆叠展示的被折叠服务微缩品牌图标（最多 `collapsedHiddenBadgeLimit` = 3 个）.
        package var hiddenBadges: [SubscriptionProviderSection] {
            Array(hidden.prefix(SubscriptionCardPolicy.collapsedHiddenBadgeLimit))
        }

        /// 超出 3 个堆叠微缩图标后的额外折叠数量（仅 `hidden.count > 3` 时 `> 0`）.
        package var hiddenOverflowCount: Int {
            max(0, hidden.count - SubscriptionCardPolicy.collapsedHiddenBadgeLimit)
        }

        /// 收起态被折叠隐藏的总服务数量.
        package var hiddenCount: Int {
            hidden.count
        }
    }

    /// 按「今日真实正在消耗 → 今日有本机关联用量 → 用户自定义顺序兜底」选取收起态展示项 (design/03 规则 32 · C295):
    /// - **Tier 4（今日正在消耗且达高危）**：存在实时短窗 `> 0%` 或今日实测额度增量 `> 0`，且实时峰值 `≥ 80%`；
    /// - **Tier 3（今日实时正在消耗）**：存在实时短周期主窗口（`≤ 24h` 且非 `ownRow`）`usedPercent > 0` 或今日实测额度增量 `> 0`，
    ///   按 `max(短窗已用, 今日增量)` → 实时峰值 → 最近消耗时间 → 今日关联 Token 降序；
    /// - **Tier 2（今日有本机关联用量）**：无短窗/增量，但当日 `AgentUsageArtifact` 证实使用了该服务（如周/月限或余额型服务），
    ///   按今日关联 Token 降序（同值比实时峰值）；
    /// - **Tier 1（今日未检测到使用 · 非空兜底）**：**不按历史周/月累计百分比排序**（彻底杜绝 Ollama 等今日未用服务因旧月额占比被误选），
    ///   严格按用户自定义原顺序补齐至 `limit`；
    /// - **Tier 0（无数据空态 `status == "empty"`）**：排最后并保持用户原顺序。
    ///
    /// - Note: 仅在纵向级联收起态生效，绝不修改 `SubscriptionViewModel.sections`；展开及 Tab 模式恒定恢复用户排序。
    package static func collapsedSelection(
        _ sections: [SubscriptionProviderSection],
        todayActivity: TodayActivity = .empty,
        limit: Int = collapsedSectionLimit
    ) -> CollapsedSelection {
        guard !sections.isEmpty, limit > 0 else {
            return CollapsedSelection(visible: [], hidden: sections)
        }
        let ranked = sections.enumerated().sorted { lhs, rhs in
            collapsedRankKey(
                for: lhs.element,
                originalIndex: lhs.offset,
                todayActivity: todayActivity
            ) < collapsedRankKey(
                for: rhs.element,
                originalIndex: rhs.offset,
                todayActivity: todayActivity
            )
        }
        let chosenEntries = Array(ranked.prefix(limit))
        let chosenOffsets = Set(chosenEntries.map(\.offset))
        let visible = chosenEntries.map(\.element)
        let hidden = sections.enumerated().compactMap { offset, section in
            chosenOffsets.contains(offset) ? nil : section
        }
        return CollapsedSelection(visible: visible, hidden: hidden)
    }

    /// 纵向级联订阅卡收起态正文展示的最多 2 个服务（按今日活跃消耗从高到低排列）.
    package static func collapsedSections(
        _ sections: [SubscriptionProviderSection],
        todayActivity: TodayActivity = .empty
    ) -> [SubscriptionProviderSection] {
        collapsedSelection(sections, todayActivity: todayActivity).visible
    }

    /// 纵向级联订阅卡收起态被折叠隐藏的剩余服务数量.
    package static func collapsedHiddenCount(
        _ sections: [SubscriptionProviderSection],
        todayActivity: TodayActivity = .empty
    ) -> Int {
        collapsedSelection(sections, todayActivity: todayActivity).hiddenCount
    }

    private struct CollapsedRankKey: Comparable {
        let tier: Int
        let primaryMetric: Double
        let secondaryMetric: Double
        let tertiaryMetric: Double
        let originalIndex: Int

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
            if lhs.primaryMetric != rhs.primaryMetric { return lhs.primaryMetric > rhs.primaryMetric }
            if lhs.secondaryMetric != rhs.secondaryMetric { return lhs.secondaryMetric > rhs.secondaryMetric }
            if lhs.tertiaryMetric != rhs.tertiaryMetric { return lhs.tertiaryMetric > rhs.tertiaryMetric }
            return lhs.originalIndex < rhs.originalIndex
        }
    }

    /// 提取段内所有实时有效窗口（非失败/非出口阻断/非旧快照），供收起态活跃判定与当日增量跟踪复用.
    fileprivate static func freshWindowSnapshots(
        in section: SubscriptionProviderSection
    ) -> [String: Double] {
        var result: [String: Double] = [:]
        if section.isMultiAccount {
            guard !isEgressBlocked(section) else { return [:] }
            for account in section.accounts where !isFailed(account) && account.lastSuccessText == nil {
                for row in account.windows where row.usedPercent.isFinite {
                    result["\(account.id)|\(row.label)"] = row.usedPercent
                }
            }
            return result
        }
        guard !isFullyDown(section), section.lastSuccessText == nil else { return [:] }
        for row in section.windows where row.usedPercent.isFinite {
            result["single|\(row.label)"] = row.usedPercent
        }
        return result
    }

    private static func freshWindows(
        in section: SubscriptionProviderSection
    ) -> [SubscriptionWindowRow] {
        if section.isMultiAccount {
            guard !isEgressBlocked(section) else { return [] }
            return section.accounts
                .filter { !isFailed($0) && $0.lastSuccessText == nil }
                .flatMap(\.windows)
        }
        guard !isFullyDown(section), section.lastSuccessText == nil else { return [] }
        return section.windows
    }

    /// 判定是否为短周期活跃主窗口（≤ 24 小时，如每 5 小时 / 每日；排除 `ownRow` 赠送/加量包）.
    private static func isShortCycleWindow(_ row: SubscriptionWindowRow) -> Bool {
        guard !row.ownRow else { return false }
        if let minutes = row.windowMinutes {
            return minutes > 0 && minutes <= activeShortWindowMaxMinutes
        }
        let trimmed = row.label.trimmingCharacters(in: .whitespaces)
        return trimmed.contains("小时")
            || trimmed == "每日"
            || trimmed == "每天"
            || trimmed.lowercased().hasSuffix("h")
    }

    private static func collapsedRankKey(
        for section: SubscriptionProviderSection,
        originalIndex: Int,
        todayActivity: TodayActivity
    ) -> CollapsedRankKey {
        let providerID = section.badgeProviderID
        let liveWindows = freshWindows(in: section)
        let freshPeak = liveWindows.map(\.usedPercent).filter(\.isFinite).max() ?? 0
        let freshShortPeak = liveWindows
            .filter(isShortCycleWindow)
            .map(\.usedPercent)
            .filter(\.isFinite)
            .max() ?? 0
        let rawDelta = todayActivity.quotaDeltas[providerID] ?? 0
        let quotaDelta = rawDelta.isFinite ? max(0, rawDelta) : 0
        let rawLastConsumed = todayActivity.lastConsumedAt[providerID] ?? 0
        let lastConsumed = rawLastConsumed.isFinite ? max(0, rawLastConsumed) : 0
        let localTokens = max(0, todayActivity.localTokens[providerID] ?? 0)

        let isConsumingNow = freshShortPeak > 0 || quotaDelta > 0
        if isConsumingNow && freshPeak >= criticalUsageThreshold {
            return CollapsedRankKey(
                tier: 4,
                primaryMetric: freshPeak,
                secondaryMetric: max(freshShortPeak, quotaDelta),
                tertiaryMetric: lastConsumed,
                originalIndex: originalIndex
            )
        }
        if isConsumingNow {
            return CollapsedRankKey(
                tier: 3,
                primaryMetric: max(freshShortPeak, quotaDelta),
                secondaryMetric: freshPeak,
                tertiaryMetric: lastConsumed > 0 ? lastConsumed : Double(localTokens),
                originalIndex: originalIndex
            )
        }
        if localTokens > 0 {
            return CollapsedRankKey(
                tier: 2,
                primaryMetric: Double(localTokens),
                secondaryMetric: freshPeak,
                tertiaryMetric: 0,
                originalIndex: originalIndex
            )
        }
        return CollapsedRankKey(
            tier: section.status == "empty" ? 0 : 1,
            primaryMetric: 0,
            secondaryMetric: 0,
            tertiaryMetric: 0,
            originalIndex: originalIndex
        )
    }

    // MARK: 额度排布

    /// 额度网格的一行: 两格并排, 或一格占满整行.
    package struct WindowLine: Equatable, Sendable, Identifiable {
        package let rows: [SubscriptionWindowRow]
        package let spansFullWidth: Bool

        /// 按窗口标签标识 (design/03 规则 13 行身份), 不用下标.
        package var id: String { rows.map(\.label).joined(separator: "\u{1F}") }
    }

    /// 窗口排布 (design/03 规则 32 · C283 修订):
    /// - `ownRow` 独占整行；
    /// - 连续 3 个非 `ownRow` 窗口（如 OpenCode 的 5h / 每周 / 每月）排入单行 3 列，避免 2+1 折行留白；
    /// - 连续 5 个非 `ownRow` 窗口拆为 2 + 3，其余按两两成行。
    /// - Parameter soleSpansFullWidth: 只有一个窗口时是否占满整行 (单账号段为 true,
    ///   账号行为 false, 保证同一段内各账号的量条等长可比).
    package static func windowLines(
        _ windows: [SubscriptionWindowRow],
        soleSpansFullWidth: Bool
    ) -> [WindowLine] {
        var lines: [WindowLine] = []
        var run: [SubscriptionWindowRow] = []

        func flushRun() {
            guard !run.isEmpty else { return }
            let count = run.count
            if count == 3 {
                lines.append(WindowLine(rows: run, spansFullWidth: false))
            } else if count == 5 {
                lines.append(WindowLine(rows: Array(run[0..<2]), spansFullWidth: false))
                lines.append(WindowLine(rows: Array(run[2..<5]), spansFullWidth: false))
            } else {
                var idx = 0
                while idx < count {
                    let end = min(idx + 2, count)
                    let chunk = Array(run[idx..<end])
                    let isSole = windows.count == 1 && soleSpansFullWidth
                    lines.append(WindowLine(rows: chunk, spansFullWidth: isSole))
                    idx = end
                }
            }
            run.removeAll(keepingCapacity: true)
        }

        for window in windows {
            if window.ownRow {
                flushRun()
                lines.append(WindowLine(rows: [window], spansFullWidth: true))
            } else {
                run.append(window)
            }
        }
        flushRun()
        return lines
    }

    /// 三列紧凑单行模式下的短标签 (C283): 380pt 面板三列每列约 89pt，
    /// 将「每 5 小时」精简为「5小时」以保留重置时间与百分比不截断；完整文案保留在 tooltip 与无障碍中.
    package static func compactWindowLabel(_ label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        if trimmed == "每 5 小时" || trimmed == "每5小时" {
            return "5小时"
        }
        if trimmed.hasPrefix("每 "), trimmed.hasSuffix(" 小时") {
            let inner = trimmed.dropFirst(2).dropLast(3).trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty { return "\(inner)小时" }
        }
        return trimmed
    }

    /// T64: 三列紧凑多账号收起态的极简窗口后缀 (`5h` / `周` / `月`), 避免账号名被挤压截断.
    package static func compactDigestWindowSuffix(_ label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        if trimmed == "每 5 小时" || trimmed == "每5小时" || trimmed == "5小时" || trimmed == "5 小时" {
            return "5h"
        }
        if trimmed == "每周" || trimmed == "7 天" || trimmed == "7天" {
            return "周"
        }
        if trimmed == "每月" || trimmed == "30 天" || trimmed == "30天" {
            return "月"
        }
        return compactWindowLabel(trimmed)
    }

    // MARK: 双池分组 (T64: Google One AI D2-B 仅 Gemini / Claude & GPT 2 池)

    /// 规范池序: 仅允许 `gemini` 与 `third_party`, 绝不虚构第 3 池.
    package static let canonicalDualPoolOrder: [String] = ["gemini", "third_party"]

    /// 返回段内出现的真实双池列表 (按规范顺序); 无双池语义返回空.
    package static func availablePools(in section: SubscriptionProviderSection) -> [String] {
        let allWindows = section.isMultiAccount
            ? section.accounts.flatMap(\.windows)
            : section.windows
        let present = Set(allWindows.compactMap(\.pool))
        let ordered = canonicalDualPoolOrder.filter { present.contains($0) }
        if ordered.count >= 2 {
            return ordered
        }
        if section.badgeProviderID == "googleOne" && !ordered.isEmpty {
            return canonicalDualPoolOrder
        }
        return []
    }

    /// 过滤指定池的窗口; 若窗口本身无 pool 标签则原样透传.
    package static func filteringPool(
        _ pool: String?,
        in windows: [SubscriptionWindowRow]
    ) -> [SubscriptionWindowRow] {
        guard let pool, windows.contains(where: { $0.pool != nil }) else {
            return windows
        }
        return windows.filter { $0.pool == pool }
    }

    // MARK: 多账号摘要 (T64: 全局 5h 优先 + 活跃置顶 + 单行最多 3 账号)

    /// 从 Collector service ID (如 `google_one_abc123`) 提取纯 accountID.
    package static func rawAccountID(fromServiceID serviceID: String, providerID: String) -> String {
        let prefixes: [String]
        switch providerID {
        case "googleOne", "google_one", "google-one":
            prefixes = ["google_one_", "googleOne_", "google-one_"]
        case "grokBot", "grok-bot":
            prefixes = ["grokbot_", "grok_bot_"]
        case "opencodeGo", "opencode-go":
            prefixes = ["opencode_go_"]
        default:
            prefixes = ["\(providerID)_"]
        }
        for prefix in prefixes where serviceID.hasPrefix(prefix) {
            return String(serviceID.dropFirst(prefix.count))
        }
        return serviceID
    }

    /// 判定账号是否为当前活跃账号 (优先运行期 `activeAccountID`, 回退 `account.isActive`).
    package static func isActiveAccount(
        _ account: CodexAccountViewModel,
        activeAccountID: String?,
        providerID: String = "googleOne"
    ) -> Bool {
        if let activeAccountID, !activeAccountID.isEmpty {
            let raw = rawAccountID(fromServiceID: account.id, providerID: providerID)
            return raw.caseInsensitiveCompare(activeAccountID) == .orderedSame
                || account.id.caseInsensitiveCompare(activeAccountID) == .orderedSame
        }
        return account.isActive
    }

    /// 账号排序: 当前活跃账号恒定置顶第 1 位, 其余账号保持原相对顺序 (T64 SW-A / S2 同口径).
    package static func orderedAccounts(
        _ accounts: [CodexAccountViewModel],
        activeAccountID: String? = nil,
        providerID: String = "googleOne"
    ) -> [CodexAccountViewModel] {
        let active = accounts.filter {
            isActiveAccount($0, activeAccountID: activeAccountID, providerID: providerID)
        }
        guard !active.isEmpty else { return accounts }
        let rest = accounts.filter {
            !isActiveAccount($0, activeAccountID: activeAccountID, providerID: providerID)
        }
        return active + rest
    }

    /// 全局多账号收起态窗口裁决 (design/03 规则 32 · T64):
    /// - 周限已用完 (`>= 100%`) 时优先展示周限;
    /// - 否则若存在 5h 窗口且未用完 (`< 100%`) 优先展示 5h;
    /// - 若 5h 已用完 (`>= 100%`) 且存在周限, 切换展示周限;
    /// - 无 5h/周限组合的服务回退到用量最高的峰值窗口.
    package static func preferredDigestWindow(
        for windows: [SubscriptionWindowRow]
    ) -> SubscriptionWindowRow? {
        guard !windows.isEmpty else { return nil }
        let fiveHour = windows.first(where: isFiveHourWindow)
        let weekly = windows.first(where: isWeeklyWindow)

        if let weekly, weekly.usedPercent >= 100.0 {
            return weekly
        }
        if let fiveHour {
            if fiveHour.usedPercent < 100.0 {
                return fiveHour
            }
            return weekly ?? fiveHour
        }
        return windows.max { $0.usedPercent < $1.usedPercent }
    }

    private static func isFiveHourWindow(_ row: SubscriptionWindowRow) -> Bool {
        guard !row.ownRow else { return false }
        if let minutes = row.windowMinutes {
            return minutes == 300
        }
        let trimmed = row.label.trimmingCharacters(in: .whitespaces).lowercased()
        return trimmed == "每 5 小时" || trimmed == "每5小时" || trimmed == "5小时" || trimmed == "5 小时" || trimmed == "5h"
    }

    private static func isWeeklyWindow(_ row: SubscriptionWindowRow) -> Bool {
        guard !row.ownRow else { return false }
        if let minutes = row.windowMinutes {
            return minutes == 10_080
        }
        let trimmed = row.label.trimmingCharacters(in: .whitespaces).lowercased()
        return trimmed == "每周" || trimmed == "7 天" || trimmed == "7天" || trimmed == "weekly"
    }

    /// 收起态的一格: 账号与其按 T64 规则选出的摘要窗口 (无窗口时为 nil).
    package struct AccountDigest: Equatable, Sendable, Identifiable {
        package let account: CodexAccountViewModel
        package let peak: SubscriptionWindowRow?
        package let isActive: Bool
        package var id: String { account.id }

        package init(
            account: CodexAccountViewModel,
            peak: SubscriptionWindowRow?,
            isActive: Bool = false
        ) {
            self.account = account
            self.peak = peak
            self.isActive = isActive
        }
    }

    /// 全局多账号收起态摘要 (T64):
    /// 1. 活跃账号恒定排第 1 位且永不被 `digestLimit` (= 3) 裁切;
    /// 2. 窗口遵循 `preferredDigestWindow`（5h 未用完优先 5h，用完或周限 100% 切周限）;
    /// 3. 超过 3 个账号时仅保留 3 个 (单行三列), 第 4 个及以后仅展开态可见.
    package static func accountDigest(
        _ accounts: [CodexAccountViewModel],
        activeAccountID: String? = nil,
        providerID: String = "googleOne",
        pool: String? = nil
    ) -> [AccountDigest] {
        let ordered = orderedAccounts(accounts, activeAccountID: activeAccountID, providerID: providerID)
        let all = ordered.map { account in
            let scopedWindows = filteringPool(pool, in: account.windows)
            let active = isActiveAccount(account, activeAccountID: activeAccountID, providerID: providerID)
            return AccountDigest(
                account: account,
                peak: preferredDigestWindow(for: scopedWindows),
                isActive: active
            )
        }
        guard all.count > digestLimit else { return all }

        // 若首位为活跃账号, 锁定首位, 其余槽位从非活跃账号按摘要用量挑前 (digestLimit - 1) 个并维持相对顺序.
        if all[0].isActive {
            let tail = Array(all.dropFirst())
            let keptTailOffsets = tail.enumerated().sorted { lhs, rhs in
                let left = lhs.element.peak?.usedPercent ?? -1
                let right = rhs.element.peak?.usedPercent ?? -1
                return left == right ? lhs.offset < rhs.offset : left > right
            }.prefix(digestLimit - 1).map(\.offset).sorted()
            return [all[0]] + keptTailOffsets.map { tail[$0] }
        }

        // 无活跃语义的多账号服务: 留用量最高的 3 个并保持原相对顺序, 同值取靠前者.
        let kept = all.enumerated().sorted { lhs, rhs in
            let left = lhs.element.peak?.usedPercent ?? -1
            let right = rhs.element.peak?.usedPercent ?? -1
            return left == right ? lhs.offset < rhs.offset : left > right
        }.prefix(digestLimit).map(\.offset).sorted()
        return kept.map { all[$0] }
    }

    // MARK: 失败分级

    package static func isFailed(_ account: CodexAccountViewModel) -> Bool {
        account.status == "error" || account.status == "partial"
    }

    package static func isEgressBlocked(_ section: SubscriptionProviderSection) -> Bool {
        section.egress?.status == .blocked
    }

    /// 段内存在需要告警的问题 (出口阻断或刷新失败); empty 不算失败.
    package static func hasIssue(_ section: SubscriptionProviderSection) -> Bool {
        isEgressBlocked(section) || section.failureIssue != nil
    }

    /// 整个服务都没有刷新成功: 出口阻断、单账号失败或全部账号失败. 只坏一部分账号时为 false.
    package static func isFullyDown(_ section: SubscriptionProviderSection) -> Bool {
        if isEgressBlocked(section) { return true }
        guard section.failureIssue != nil else { return false }
        return !section.isMultiAccount || section.accounts.allSatisfy(isFailed)
    }

    /// 账号失败原因; 无说明时给出兜底文案.
    package static func failureReason(for account: CodexAccountViewModel) -> String {
        SubscriptionPresentationPolicy.failureDetail(from: account.note) ?? "请稍后重试"
    }

    /// 展开后需要逐行写明原因的账号 ID.
    /// 部分失败时每个失败账号都写; 全部失败时原因一致则只在告警行说一次, 不逐行重复;
    /// 出口阻断的原因由告警行统一说明.
    package static func accountIDsShowingReason(
        in section: SubscriptionProviderSection
    ) -> Set<String> {
        guard section.isMultiAccount, !isEgressBlocked(section) else { return [] }
        let failed = section.accounts.filter(isFailed)
        if isFullyDown(section), Set(failed.map(failureReason(for:))).count < 2 { return [] }
        return Set(failed.map(\.id))
    }

    // MARK: 多服务同时断网

    /// 合并展示的网络异常: 替代各段各自的告警.
    package struct SharedOutage: Equatable, Sendable {
        package let title: String
        package let detail: String
        package let sectionIDs: Set<String>
    }

    /// 至少 `sharedOutageMinimum` 个服务、且超过服务总数一半整体因网络异常失败时合并;
    /// 出口阻断必须单独可见, 不计入合并.
    package static func sharedOutage(
        in sections: [SubscriptionProviderSection]
    ) -> SharedOutage? {
        let title = SubscriptionPresentationPolicy.failureTitle(for: "network")
        let hit = sections.filter {
            !isEgressBlocked($0) && isFullyDown($0) && $0.failureIssue?.title == title
        }
        guard hit.count >= sharedOutageMinimum, hit.count * 2 > sections.count else { return nil }
        let showsOldData = hit.contains { section in
            section.balance != nil || section.collapsedPeakWindow != nil
        }
        return SharedOutage(
            title: title,
            detail: "\(hit.count) 个服务刷新失败" + (showsOldData ? " · 显示上次数据" : ""),
            sectionIDs: Set(hit.map(\.id))
        )
    }

    // MARK: 上次成功时间

    /// 标题行行尾的「上次成功」文案: 单账号取段级值; 多账号只在收起且整体失败时
    /// 取最早的一次, 其余情况由各账号行自己标注.
    package static func headerLastSuccessText(
        for section: SubscriptionProviderSection,
        isExpanded: Bool
    ) -> String? {
        guard section.isMultiAccount else { return section.lastSuccessText }
        guard !isExpanded, isFullyDown(section) else { return nil }
        // 文案只有 HH:mm, 跨天时按字符串比较会选错, 因此按真实时间取最早.
        return section.accounts
            .filter { $0.lastSuccessText != nil }
            .min { ($0.lastSuccessAt ?? .distantFuture) < ($1.lastSuccessAt ?? .distantFuture) }?
            .lastSuccessText
    }
}
