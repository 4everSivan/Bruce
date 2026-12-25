import Foundation

// MARK: - Usage / Hourly mapping

extension PanelViewModelMapper {
    // MARK: 用量卡

    func makeUsage(
        _ artifact: AgentUsageArtifact,
        now: Date,
        diagnostics: inout [PanelDiagnostic]
    ) -> UsageHeroViewModel {
        if artifact.agents.isEmpty {
            diagnostics.append(.emptyUsageAgents)
        }
        // T26: history = 来源当前不可用但自有台账有历史量, 数据有效, 不作故障诊断。
        for agent in artifact.agents where agent.status != "ok" && agent.status != "history" {
            diagnostics.append(.agentIssue(
                agentID: agent.id,
                status: agent.status,
                note: normalizedNote(agent.note) ?? ""
            ))
        }

        let totals = artifact.agents.reduce(into: (input: 0, output: 0, cacheRead: 0, cacheCreation: 0, total: 0)) { acc, agent in
            acc.input += agent.today.input
            acc.output += agent.today.output
            acc.cacheRead += agent.today.cacheRead
            acc.cacheCreation += agent.today.cacheCreation
            acc.total += agent.today.total
        }

        // 14 日日期轴: 取各 agent daily 的日期并集升序, 保留最后 14 天.
        var dateSet = Set<String>()
        for agent in artifact.agents {
            for day in agent.daily {
                dateSet.insert(day.date)
            }
        }
        let dates = dateSet.sorted().suffix(14)
        let days: [UsageChartDay] = dates.map { date in
            var segments: [UsageChartSegment] = []
            var total = 0
            for agent in artifact.agents {
                let value = agent.daily.first(where: { $0.date == date })?.total ?? 0
                total += value
                if value > 0 {
                    segments.append(UsageChartSegment(
                        agentID: agent.id,
                        color: PanelAgentColor.resolve(agentID: agent.id),
                        value: value
                    ))
                }
            }
            return UsageChartDay(date: date, total: total, segments: segments)
        }

        // 图例: 14 日窗口内有量的 agent, 保持 artifact 顺序.
        let legend = artifact.agents
            .filter { $0.daily.suffix(14).contains(where: { $0.total > 0 }) }
            .map {
                UsageLegendItem(
                    agentID: $0.id,
                    name: $0.name,
                    color: PanelAgentColor.resolve(agentID: $0.id)
                )
            }

        let generatedAt = Self.parseISODate(artifact.generatedAt)
        let isLive: Bool
        if let generatedAt {
            let age = now.timeIntervalSince(generatedAt)
            isLive = age >= -300 && age <= liveThreshold
        } else {
            isLive = false
        }

        // 缓存命中率: 缓存读取 / (输入 + 缓存读取 + 缓存创建), 分母为 0 显示占位符.
        let cacheBase = totals.input + totals.cacheRead + totals.cacheCreation
        let cacheHitRateText = cacheBase > 0
            ? String(format: "%.0f%%", Double(totals.cacheRead) / Double(cacheBase) * 100)
            : "—"

        let monthly = makeUsageMonthly(artifact)
        // C240: 「本月」只取 now 所在本地月份 (与 dayKeyFormatter 同一时区口径); 当月尚无数据时
        // 省略该段, 不能沿用月份列表末位 (上一个有数据的月份).
        let currentMonthKey = String(dayKeyFormatter().string(from: now).prefix(7))
        let collapsedSummary = makeCollapsedSummary(
            artifact,
            todayTotal: totals.total,
            cacheHitRateText: cacheHitRateText,
            monthTotalText: monthly.months.first(where: { $0.key == currentMonthKey })?.totalText,
            now: now
        )
        return UsageHeroViewModel(
            totalTokens: totals.total,
            costText: artifact.totalCostUsd.map(PanelFormat.costText),
            breakdown: [
                UsageBreakdownItem(label: "输入", value: totals.input),
                UsageBreakdownItem(label: "输出", value: totals.output),
                UsageBreakdownItem(label: "缓存读取", value: totals.cacheRead),
                UsageBreakdownItem(label: "缓存命中率", valueText: cacheHitRateText),
            ],
            days: days,
            legend: legend,
            isLive: isLive,
            heatmap: makeUsageHeatmap(artifact, now: now),
            monthly: monthly.months,
            halfYear: monthly.summary,
            models: makeUsageModels(artifact),
            collapsedSummary: collapsedSummary
        )
    }

    /// 构造 yyyy-MM-dd 本地日历键格式化器, 复用 mapper 注入的 calendar 时区.
    private func dayKeyFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        return formatter
    }

    /// 收起态方案 A4 摘要 (C235): 缓存命中率 + 较昨日环比 + 今日缓存省费 + 当月累计.
    private func makeCollapsedSummary(
        _ artifact: AgentUsageArtifact,
        todayTotal: Int,
        cacheHitRateText: String,
        monthTotalText: String?,
        now: Date
    ) -> UsageCollapsedSummary {
        let formatter = dayKeyFormatter()
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = formatter.string(from: todayStart)
        let yesterdayKey = calendar.date(byAdding: .day, value: -1, to: todayStart)
            .map { formatter.string(from: $0) }

        var yesterdayTotal = 0
        if let yesterdayKey {
            for agent in artifact.agents {
                for day in agent.daily where day.date == yesterdayKey {
                    yesterdayTotal += day.total
                }
            }
        }

        let dayDeltaText: String?
        let dayDeltaNegative: Bool
        if todayTotal > 0, yesterdayTotal > 0 {
            let diff = todayTotal - yesterdayTotal
            let pct = Int(((Double(diff) / Double(yesterdayTotal)) * 100.0).rounded(.toNearestOrAwayFromZero))
            if pct > 999 {
                dayDeltaText = "↑999%+"
                dayDeltaNegative = false
            } else if pct > 0 {
                dayDeltaText = "↑\(pct)%"
                dayDeltaNegative = false
            } else if pct < 0 {
                dayDeltaText = "↓\(-pct)%"
                dayDeltaNegative = true
            } else {
                dayDeltaText = "持平"
                dayDeltaNegative = false
            }
        } else {
            dayDeltaText = nil
            dayDeltaNegative = false
        }

        var savingsUsd = 0.0
        var hasSavingsEntry = false
        for agent in artifact.agents {
            for detail in agent.dailyModels ?? [] where detail.date == todayKey {
                if let saving = detail.cacheSavingsUsd {
                    hasSavingsEntry = true
                    savingsUsd += saving
                }
            }
        }
        let cacheSavingsText: String?
        if hasSavingsEntry, savingsUsd > 0 {
            let formatted = PanelFormat.cnyText(savingsUsd)
            cacheSavingsText = formatted != "¥0.00" ? formatted : nil
        } else {
            cacheSavingsText = nil
        }

        return UsageCollapsedSummary(
            cacheHitRateText: cacheHitRateText,
            dayDeltaText: dayDeltaText,
            dayDeltaNegative: dayDeltaNegative,
            cacheSavingsText: cacheSavingsText,
            monthTotalText: monthTotalText
        )
    }

    // MARK: 按月统计

    /// 按日历月 (yyyy-MM) 聚合全量 daily, 保留最近 6 个月, 末位为当月;
    /// 半年总量为窗口全部 daily 之和, 月均按实际覆盖月数平均.
    func makeUsageMonthly(
        _ artifact: AgentUsageArtifact
    ) -> (months: [UsageMonthlyTotal], summary: UsageHalfYearSummary?) {
        var totalsByMonth: [String: Int] = [:]
        var grandTotal = 0
        for agent in artifact.agents {
            for day in agent.daily {
                let key = String(day.date.prefix(7)) // "yyyy-MM"
                guard key.count == 7 else { continue }
                totalsByMonth[key, default: 0] += day.total
                grandTotal += day.total
            }
        }
        let keys = Array(totalsByMonth.keys.sorted().suffix(6))
        guard let currentKey = keys.last else {
            return ([], nil)
        }
        let months = keys.map { key in
            UsageMonthlyTotal(
                label: Self.monthLabel(key),
                totalText: PanelFormat.tokenCount(totalsByMonth[key] ?? 0),
                isCurrent: key == currentKey,
                key: key
            )
        }
        let summary = UsageHalfYearSummary(
            totalText: PanelFormat.tokenCount(grandTotal),
            averageText: PanelFormat.tokenCount(grandTotal / keys.count)
        )
        return (months, summary)
    }

    /// "2026-07" -> "7月" (去掉年份与前导零, 跨年月份自然区分).
    private static func monthLabel(_ key: String) -> String {
        let month = key.suffix(2)
        let trimmed = month.hasPrefix("0") ? month.suffix(1) : month
        return "\(trimmed)月"
    }

    // MARK: 模型用量

    /// 模型用量展示名: 缺少模型标签的聚合键不直接暴露 `unknown`。
    static func modelDisplayName(_ model: String) -> String {
        model == "unknown" ? "未标注模型" : model
    }

    /// 模型名 -> 颜色的稳定调色板 (跨周期一致; 按名称排序取色, 模型数量超出后循环).
    private static let modelPalette = [
        "#0a84ff", "#ff9f0a", "#bf5af2", "#64d2ff", "#ff375f", "#30d158", "#ffcf7a", "#8e8e93",
    ]

    /// 模型用量区块: 聚合各 agent 的自然月 × 模型数据为三档窗口 (本月/3 月/6 月)
    /// 与可点击日历月 (最新在前); 行按所选周期用量降序, 进度条为周期内份额.
    /// 旧版 artifact 无 modelMonths 时返回 nil (区块隐藏).
    func makeUsageModels(_ artifact: AgentUsageArtifact) -> UsageModelUsageSection? {
        var byMonth: [String: [String: Int]] = [:]
        for agent in artifact.agents {
            for (month, models) in agent.modelMonths ?? [:] {
                for (model, total) in models {
                    byMonth[month, default: [:]][model, default: 0] += total
                }
            }
        }
        guard !byMonth.isEmpty else { return nil }

        let keys = byMonth.keys.sorted()
        let currentKey = keys.last ?? ""
        let allModels = Set(byMonth.values.flatMap { $0.keys }).sorted()
        let colorByModel = Dictionary(uniqueKeysWithValues: allModels.enumerated().map {
            ($1, Self.modelPalette[$0 % Self.modelPalette.count])
        })

        func rows(for monthKeys: [String]) -> [UsageModelRow] {
            var totals: [String: Int] = [:]
            for key in monthKeys {
                for (model, total) in byMonth[key] ?? [:] {
                    totals[model, default: 0] += total
                }
            }
            let grand = totals.values.reduce(0, +)
            guard grand > 0 else { return [] }
            return totals
                .sorted { $0.value > $1.value }
                .map { model, total in
                    let share = Double(total) / Double(grand)
                    let pct = Int((share * 100).rounded())
                    return UsageModelRow(
                        name: Self.modelDisplayName(model),
                        totalText: PanelFormat.tokenCount(total),
                        pctText: "\(pct)%",
                        share: share,
                        colorHex: colorByModel[model] ?? "#8e8e93"
                    )
                }
        }

        let tiers = [
            UsageModelPeriod(id: "m1", label: "本月", rows: rows(for: [currentKey])),
            UsageModelPeriod(id: "m3", label: "3 月", rows: rows(for: keys.suffix(3))),
            UsageModelPeriod(id: "m6", label: "6 月", rows: rows(for: keys)),
        ]
        let months = keys.reversed()
            .map { key in
                UsageModelPeriod(id: key, label: Self.monthLabel(key), rows: rows(for: [key]))
            }
        return UsageModelUsageSection(tiers: tiers, months: months, currentMonthKey: currentKey)
    }

    // MARK: 用量热力图

    /// 全量 daily 窗口按「连续 7 天块」组织, 末格为今天 (C223);
    /// level 按当日绝对总量以 100M 步进分 0-5 档 (与 UsageTier 一致).
    /// 首块可早于首个数据日 (补 level 0), 网格恒为完整矩形, 无缺口、无未来格;
    /// 仅统计近 182 天内的数据.
    /// 日期解析与网格使用 mapper 注入的 calendar 时区, 保证测试可替换.
    func makeUsageHeatmap(_ artifact: AgentUsageArtifact, now: Date) -> [UsageHeatmapWeek] {
        struct DayAccumulator {
            var total = 0
            var rawInput = 0
            var displayInput = 0
            var output = 0
            var cacheRead = 0
            var cacheCreation = 0
            var hasCacheSplit = true
            var sawEntry = false
        }

        var byDate: [String: DayAccumulator] = [:]
        var costByDate: [String: Double] = [:]
        var hasCostByDate: Set<String> = []

        for agent in artifact.agents {
            for day in agent.daily {
                var acc = byDate[day.date] ?? DayAccumulator()
                acc.sawEntry = true
                acc.total += day.total
                acc.displayInput += day.input
                acc.output += day.output
                if let read = day.cacheRead, let creation = day.cacheCreation {
                    acc.rawInput += max(0, day.input - read - creation)
                    acc.cacheRead += read
                    acc.cacheCreation += creation
                } else if day.total > 0 {
                    acc.hasCacheSplit = false
                }
                byDate[day.date] = acc
            }
            for detail in agent.dailyModels ?? [] {
                guard let date = detail.date, let cost = detail.costUsd else { continue }
                costByDate[date, default: 0] += cost
                hasCostByDate.insert(date)
            }
        }
        let dates = byDate.keys.sorted()
        let gridCalendar = calendar
        let formatter = dayKeyFormatter()
        guard let first = dates.first,
              let firstDataDate = formatter.date(from: first) else {
            return []
        }
        let today = gridCalendar.startOfDay(for: now)
        guard firstDataDate <= today else {
            return []
        }
        // 只取近 182 天; 首块向前扩展成完整 7 天, 缺失日补 level 0.
        let windowStart = gridCalendar.date(byAdding: .day, value: -181, to: today) ?? firstDataDate
        let effectiveFirst = max(firstDataDate, windowStart)
        let spanDays = gridCalendar.dateComponents([.day], from: effectiveFirst, to: today).day ?? 0
        let blockCount = max(1, spanDays / 7 + 1)
        guard let startDate = gridCalendar.date(
            byAdding: .day, value: -(blockCount * 7 - 1), to: today
        ) else {
            return []
        }
        var weeks: [UsageHeatmapWeek] = []
        var blockStart = startDate
        while blockStart <= today {
            var cells: [UsageHeatmapCell?] = []
            for offset in 0..<7 {
                guard let date = gridCalendar.date(
                    byAdding: .day, value: offset, to: blockStart
                ) else {
                    cells.append(nil)
                    continue
                }
                let key = formatter.string(from: date)
                let acc = byDate[key] ?? DayAccumulator()
                let total = acc.total
                let input = acc.hasCacheSplit ? acc.rawInput : acc.displayInput
                let cacheBase = acc.rawInput + acc.cacheRead + acc.cacheCreation
                let hitRateText: String? = if acc.sawEntry, acc.hasCacheSplit, cacheBase > 0 {
                    String(format: "%.0f%%", Double(acc.cacheRead) / Double(cacheBase) * 100.0)
                } else {
                    nil
                }
                let costText: String? = if hasCostByDate.contains(key), let usd = costByDate[key], usd > 0 {
                    PanelFormat.costText(usd)
                } else {
                    nil
                }
                cells.append(UsageHeatmapCell(
                    date: key,
                    total: total,
                    level: Self.heatmapLevel(total: total),
                    input: input,
                    output: acc.output,
                    cacheRead: acc.cacheRead,
                    cacheHitRateText: hitRateText,
                    costText: costText
                ))
            }
            weeks.append(UsageHeatmapWeek(cells: cells))
            guard let next = gridCalendar.date(byAdding: .day, value: 7, to: blockStart) else {
                break
            }
            blockStart = next
        }
        return weeks
    }

    /// 绝对阈值分档: 0 无量, 1-5 对应 UsageTier sage..forest (100M 步进).
    private static func heatmapLevel(total: Int) -> Int {
        switch total {
        case ..<1:
            return 0
        case ..<100_000_000:
            return 1
        case ..<200_000_000:
            return 2
        case ..<300_000_000:
            return 3
        case ..<400_000_000:
            return 4
        default:
            return 5
        }
    }

    // MARK: 逐小时卡

    func makeHourly(
        _ artifact: AgentUsageArtifact,
        diagnostics: inout [PanelDiagnostic]
    ) -> HourlyLineViewModel {
        // 柱状图下方只显示今日有量的 agent; 其余 (含 ok 但今日闲置,
        // 或仅窗口内有历史量) 不显示, not_found 等状态由用量卡诊断覆盖.
        let rows = artifact.agents
            .filter { $0.today.total > 0 }
            .map { agent -> HourlyAgentRow in
                let models = Self.topDistribution(
                    entries: (agent.models ?? [:]).sorted { lhs, rhs in
                        lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
                    }.map { ($0.key, $0.value) },
                    base: agent.today.total,
                    limit: 3
                )
                let projects = Self.topDistribution(
                    entries: (agent.projects ?? []).map { ($0.name, $0.total) },
                    base: agent.today.total,
                    limit: 3
                )
                return HourlyAgentRow(
                    agentID: agent.id,
                    name: hourlyDisplayName(id: agent.id, fallback: agent.name),
                    color: PanelAgentColor.resolve(agentID: agent.id),
                    todayTotal: agent.today.total,
                    points: agent.hours,
                    models: models,
                    projects: projects
                )
            }
            // 按今日用量从高到低动态排序.
            .sorted { $0.todayTotal > $1.todayTotal }
        return HourlyLineViewModel(rows: rows)
    }

    /// 逐小时卡展示名: 仅显示层覆盖, 不动 artifact 契约名.
    func hourlyDisplayName(id: String, fallback: String) -> String {
        id == "kimi-code-cli" ? "Kimi Code" : fallback
    }

    /// Top N + 其他聚合; base 为分组总量 (份额分母).
    /// models 的 entries 覆盖全部模型, 其他 = Top N 之外的余量;
    /// projects 的 entries 只有 Top 3, 其他 = 今日总量与已知的差值.
    static func topDistribution(
        entries: [(name: String, total: Int)],
        base: Int,
        limit: Int
    ) -> [DistributionBar] {
        guard !entries.isEmpty else {
            return []
        }
        let denominator = max(base, entries.reduce(0) { $0 + $1.total })
        guard denominator > 0 else {
            return []
        }
        var bars = entries.prefix(limit).map {
            DistributionBar(
                name: $0.name,
                total: $0.total,
                share: Double($0.total) / Double(denominator)
            )
        }
        let otherTotal = denominator - bars.reduce(0) { $0 + $1.total }
        if otherTotal > 0 {
            bars.append(DistributionBar(
                name: "其他",
                total: otherTotal,
                share: Double(otherTotal) / Double(denominator)
            ))
        }
        return bars
    }
}
