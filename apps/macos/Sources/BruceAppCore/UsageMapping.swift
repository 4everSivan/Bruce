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

        let delta = Self.dayDelta(todayTotal: todayTotal, yesterdayTotal: yesterdayTotal)
        let dayDeltaText = delta.text
        let dayDeltaNegative = delta.negative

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

    // MARK: 逐小时卡 (design/03 规则 36 · T60)

    func makeHourly(
        _ artifact: AgentUsageArtifact,
        now: Date,
        diagnostics: inout [PanelDiagnostic]
    ) -> HourlyLineViewModel {
        let formatter = dayKeyFormatter()
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = formatter.string(from: todayStart)
        let yesterdayKey = calendar.date(byAdding: .day, value: -1, to: todayStart)
            .map { formatter.string(from: $0) }

        // 与 UsageHeroViewModel.days 同源的近 14 日升序日期轴.
        var dateSet = Set<String>()
        for agent in artifact.agents {
            for day in agent.daily {
                dateSet.insert(day.date)
            }
        }
        let recentDates = Array(dateSet.sorted().suffix(14))

        // 全盘按日期聚合费用 (来自 dailyModels, 仅记录已定价且 > 0 的日期).
        var allDailyCostUsd: [String: Double] = [:]
        for agent in artifact.agents {
            for detail in agent.dailyModels ?? [] {
                guard let date = detail.date, let cost = detail.costUsd, cost > 0 else { continue }
                allDailyCostUsd[date, default: 0] += cost
            }
        }
        var dailyCostByDate: [String: String] = [:]
        for date in recentDates {
            if let usd = allDailyCostUsd[date], usd > 0 {
                let text = PanelFormat.cnyText(usd)
                if text != "¥0.00" {
                    dailyCostByDate[date] = text
                }
            }
        }

        // 只显示今日有量的 agent, 按今日用量降序排序.
        let activeAgents = artifact.agents
            .filter { $0.today.total > 0 }
            .sorted { lhs, rhs in
                if lhs.today.total != rhs.today.total {
                    return lhs.today.total > rhs.today.total
                }
                return lhs.id < rhs.id
            }
        let grandTodayTotal = activeAgents.reduce(0) { $0 + $1.today.total }

        let rows: [HourlyAgentRow] = activeAgents.map { agent in
            // 单模型今日费用与输出速率映射: 优先取 todayModels, 费用缺失时回退当日 dailyModels.
            var modelCostUsd: [String: Double] = [:]
            var modelSpeedSamples: [String: (output: Int, latencyMs: Int)] = [:]
            if let todayModels = agent.todayModels, !todayModels.isEmpty {
                for item in todayModels {
                    let key = Self.normalizedModelKey(item.model)
                    if let cost = item.costUsd, cost > 0 {
                        modelCostUsd[key, default: 0] += cost
                    }
                    if let out = item.speedOutputTokens, let lat = item.speedLatencyMs, out > 0, lat > 0 {
                        var existing = modelSpeedSamples[key] ?? (0, 0)
                        existing.output += out
                        existing.latencyMs += lat
                        modelSpeedSamples[key] = existing
                    }
                }
            } else {
                for detail in agent.dailyModels ?? [] where detail.date == todayKey {
                    let key = Self.normalizedModelKey(detail.model)
                    if let cost = detail.costUsd, cost > 0 {
                        modelCostUsd[key, default: 0] += cost
                    }
                }
            }

            let rawModelEntries = Self.agentTodayModelEntries(agent, todayKey: todayKey)
            let models = Self.topModelBars(
                entries: rawModelEntries,
                base: agent.today.total,
                limit: Self.maxDisplayedHourlyModels,
                costUsdByKey: modelCostUsd,
                speedSamplesByKey: modelSpeedSamples
            )
            let projects = Self.topDistribution(
                entries: (agent.projects ?? []).map { ($0.name, $0.total) },
                base: agent.today.total,
                limit: 3
            )

            // 单 Agent 昨日总量与环比.
            let yesterdayTotal: Int = if let yesterdayKey {
                agent.daily.filter { $0.date == yesterdayKey }.reduce(0) { $0 + $1.total }
            } else {
                0
            }
            let delta = Self.dayDelta(todayTotal: agent.today.total, yesterdayTotal: yesterdayTotal)

            // 单 Agent 今日缓存省费 (取当日 dailyModels 之和).
            var savingsUsd = 0.0
            var hasSavings = false
            for detail in agent.dailyModels ?? [] where detail.date == todayKey {
                if let saving = detail.cacheSavingsUsd {
                    hasSavings = true
                    savingsUsd += saving
                }
            }
            let cacheSavingsText: String? = if hasSavings, savingsUsd > 0 {
                {
                    let formatted = PanelFormat.cnyText(savingsUsd)
                    return formatted != "¥0.00" ? formatted : nil
                }()
            } else {
                nil
            }

            // 单 Agent 近 14 日逐日点.
            var agentDailyCostUsd: [String: Double] = [:]
            for detail in agent.dailyModels ?? [] {
                guard let date = detail.date, let cost = detail.costUsd, cost > 0 else { continue }
                agentDailyCostUsd[date, default: 0] += cost
            }
            let dailyByDate = Dictionary(
                agent.daily.map { ($0.date, $0.total) },
                uniquingKeysWith: +
            )
            let dailyPoints: [HourlyDailyPoint] = recentDates.map { date in
                let costText: String? = if let usd = agentDailyCostUsd[date], usd > 0 {
                    {
                        let formatted = PanelFormat.cnyText(usd)
                        return formatted != "¥0.00" ? formatted : nil
                    }()
                } else {
                    nil
                }
                return HourlyDailyPoint(
                    date: date,
                    shortDate: Self.shortDateLabel(date),
                    weekday: weekdayLabel(for: date, formatter: formatter),
                    total: dailyByDate[date] ?? 0,
                    costText: costText
                )
            }

            let composition = HourlyTokenComposition(
                input: agent.today.input,
                output: agent.today.output,
                cacheRead: agent.today.cacheRead,
                cacheCreation: agent.today.cacheCreation,
                total: agent.today.total
            )
            let costText = agent.todayCostUsd.map(PanelFormat.cnyText)
            let share = grandTodayTotal > 0
                ? Double(agent.today.total) / Double(grandTodayTotal)
                : 0

            return HourlyAgentRow(
                agentID: agent.id,
                name: hourlyDisplayName(id: agent.id, fallback: agent.name),
                color: PanelAgentColor.resolve(agentID: agent.id),
                todayTotal: agent.today.total,
                points: agent.hours,
                models: models,
                projects: projects,
                share: share,
                costText: costText,
                cacheSavingsText: cacheSavingsText,
                dayDeltaText: delta.text,
                dayDeltaNegative: delta.negative,
                tokenComposition: composition,
                dailyPoints: dailyPoints
            )
        }

        // 全盘 A1 聚合摘要.
        let grandBucket = activeAgents.reduce(
            into: (input: 0, output: 0, cacheRead: 0, cacheCreation: 0, total: 0)
        ) { acc, agent in
            acc.input += agent.today.input
            acc.output += agent.today.output
            acc.cacheRead += agent.today.cacheRead
            acc.cacheCreation += agent.today.cacheCreation
            acc.total += agent.today.total
        }
        let grandComposition = HourlyTokenComposition(
            input: grandBucket.input,
            output: grandBucket.output,
            cacheRead: grandBucket.cacheRead,
            cacheCreation: grandBucket.cacheCreation,
            total: grandBucket.total
        )

        var grandCostUsd = 0.0
        var hasGrandCost = false
        for agent in activeAgents {
            if let cost = agent.todayCostUsd {
                hasGrandCost = true
                grandCostUsd += cost
            }
        }
        let grandCostText: String? = if let totalUsd = artifact.totalCostUsd {
            PanelFormat.cnyText(totalUsd)
        } else if hasGrandCost {
            PanelFormat.cnyText(grandCostUsd)
        } else {
            nil
        }

        var grandSavingsUsd = 0.0
        var hasGrandSavings = false
        for agent in artifact.agents {
            for detail in agent.dailyModels ?? [] where detail.date == todayKey {
                if let saving = detail.cacheSavingsUsd {
                    hasGrandSavings = true
                    grandSavingsUsd += saving
                }
            }
        }
        let grandSavingsText: String? = if hasGrandSavings, grandSavingsUsd > 0 {
            {
                let formatted = PanelFormat.cnyText(grandSavingsUsd)
                return formatted != "¥0.00" ? formatted : nil
            }()
        } else {
            nil
        }

        var grandYesterdayTotal = 0
        if let yesterdayKey {
            for agent in artifact.agents {
                for day in agent.daily where day.date == yesterdayKey {
                    grandYesterdayTotal += day.total
                }
            }
        }
        let grandDelta = Self.dayDelta(
            todayTotal: grandTodayTotal,
            yesterdayTotal: grandYesterdayTotal
        )

        // 全盘 24 小时堆叠槽位 (按活跃 Agent 排序保持与排行一致).
        let hourlySlots: [HourlyStackedSlot] = (0..<24).map { hour in
            var segments: [UsageChartSegment] = []
            var total = 0
            for row in rows {
                let value = row.points.indices.contains(hour) ? row.points[hour] : 0
                guard value > 0 else { continue }
                total += value
                segments.append(UsageChartSegment(
                    agentID: row.agentID,
                    color: row.color,
                    value: value
                ))
            }
            return HourlyStackedSlot(hour: hour, total: total, segments: segments)
        }

        // 跨活跃 Agent 聚合今日模型分布与加权输出速率 (C334: 最多 10 种, 不追加「其他」).
        struct AggregatedModel {
            var displayName: String
            var bestSingleTotal: Int
            var total: Int
            var costUsd: Double
            var speedOutput: Int
            var speedLatencyMs: Int
        }
        var aggregatedByModelKey: [String: AggregatedModel] = [:]
        for agent in activeAgents {
            let entries = Self.agentTodayModelEntries(agent, todayKey: todayKey)
            for entry in entries where entry.total > 0 {
                let key = Self.normalizedModelKey(entry.name)
                if var acc = aggregatedByModelKey[key] {
                    acc.total += entry.total
                    if entry.total > acc.bestSingleTotal {
                        acc.bestSingleTotal = entry.total
                        acc.displayName = entry.name
                    }
                    aggregatedByModelKey[key] = acc
                } else {
                    aggregatedByModelKey[key] = AggregatedModel(
                        displayName: entry.name,
                        bestSingleTotal: entry.total,
                        total: entry.total,
                        costUsd: 0,
                        speedOutput: 0,
                        speedLatencyMs: 0
                    )
                }
            }
            if let todayModels = agent.todayModels, !todayModels.isEmpty {
                for item in todayModels {
                    let key = Self.normalizedModelKey(item.model)
                    guard var acc = aggregatedByModelKey[key] else { continue }
                    if let cost = item.costUsd, cost > 0 {
                        acc.costUsd += cost
                    }
                    if let out = item.speedOutputTokens, let lat = item.speedLatencyMs, out > 0, lat > 0 {
                        acc.speedOutput += out
                        acc.speedLatencyMs += lat
                    }
                    aggregatedByModelKey[key] = acc
                }
            } else {
                for detail in agent.dailyModels ?? [] where detail.date == todayKey {
                    let key = Self.normalizedModelKey(detail.model)
                    guard var acc = aggregatedByModelKey[key] else { continue }
                    if let cost = detail.costUsd, cost > 0 {
                        acc.costUsd += cost
                    }
                    aggregatedByModelKey[key] = acc
                }
            }
        }
        let sortedAllModels = aggregatedByModelKey.values.sorted { lhs, rhs in
            if lhs.total != rhs.total { return lhs.total > rhs.total }
            return lhs.displayName < rhs.displayName
        }
        let allModelsCostByKey = Dictionary(
            uniqueKeysWithValues: sortedAllModels.compactMap { item -> (String, Double)? in
                guard item.costUsd > 0 else { return nil }
                return (Self.normalizedModelKey(item.displayName), item.costUsd)
            }
        )
        let allModelsSpeedByKey = Dictionary(
            uniqueKeysWithValues: sortedAllModels.compactMap { item -> (String, (output: Int, latencyMs: Int))? in
                guard item.speedOutput > 0, item.speedLatencyMs > 0 else { return nil }
                return (Self.normalizedModelKey(item.displayName), (item.speedOutput, item.speedLatencyMs))
            }
        )
        let aggregatedModels = Self.topModelBars(
            entries: sortedAllModels.map { ($0.displayName, $0.total) },
            base: grandTodayTotal,
            limit: Self.maxDisplayedHourlyModels,
            costUsdByKey: allModelsCostByKey,
            speedSamplesByKey: allModelsSpeedByKey
        )

        // 跨活跃 Agent 聚合今日项目分布 (Top 3 工作区 + 其他; 保留向后兼容字段).
        var projectTotals: [String: Int] = [:]
        var hasAnyProject = false
        for agent in activeAgents {
            for proj in agent.projects ?? [] where proj.total > 0 {
                hasAnyProject = true
                if proj.name != "其他" {
                    projectTotals[proj.name, default: 0] += proj.total
                }
            }
        }
        let aggregatedProjects: [DistributionBar] = if hasAnyProject {
            Self.topDistribution(
                entries: projectTotals.sorted { lhs, rhs in
                    lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
                }.map { ($0.key, $0.value) },
                base: grandTodayTotal,
                limit: 3
            )
        } else {
            []
        }

        let allSummary = HourlyAllSummary(
            totalTokens: grandTodayTotal,
            costText: grandCostText,
            cacheSavingsText: grandSavingsText,
            dayDeltaText: grandDelta.text,
            dayDeltaNegative: grandDelta.negative,
            tokenComposition: grandComposition,
            hourlySlots: hourlySlots,
            dailyCostByDate: dailyCostByDate,
            models: aggregatedModels,
            projects: aggregatedProjects
        )

        return HourlyLineViewModel(rows: rows, allSummary: allSummary)
    }

    /// 较昨日用量变化文案 ("↑N%" / "↑999%+" / "↓N%" / "持平").
    private static func dayDelta(todayTotal: Int, yesterdayTotal: Int) -> (text: String?, negative: Bool) {
        guard todayTotal > 0, yesterdayTotal > 0 else {
            return (nil, false)
        }
        let diff = todayTotal - yesterdayTotal
        let pct = Int(((Double(diff) / Double(yesterdayTotal)) * 100.0).rounded(.toNearestOrAwayFromZero))
        if pct > 999 {
            return ("↑999%+", false)
        } else if pct > 0 {
            return ("↑\(pct)%", false)
        } else if pct < 0 {
            return ("↓\(-pct)%", true)
        } else {
            return ("持平", false)
        }
    }

    /// "2026-12-25" -> "12/25".
    private static func shortDateLabel(_ dateKey: String) -> String {
        let parts = dateKey.split(separator: "-")
        guard parts.count == 3 else { return dateKey }
        return "\(parts[1])/\(parts[2])"
    }

    private static let weekdayLabels = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    private func weekdayLabel(for dateKey: String, formatter: DateFormatter) -> String {
        guard let date = formatter.date(from: dateKey) else { return "" }
        let idx = calendar.component(.weekday, from: date) - 1
        guard Self.weekdayLabels.indices.contains(idx) else { return "" }
        return Self.weekdayLabels[idx]
    }

    /// 逐小时卡展示名: 仅显示层覆盖, 不动 artifact 契约名.
    func hourlyDisplayName(id: String, fallback: String) -> String {
        id == "kimi-code-cli" ? "Kimi Code" : fallback
    }

    /// Agent 用量卡单页/全盘模型展示上限 (C334: 最多 10 种, 不追加「其他」行).
    static let maxDisplayedHourlyModels = 10

    private static func normalizedModelKey(_ model: String) -> String {
        model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func weightedSpeed(outputTokens: Int, latencyMs: Int) -> Double? {
        guard outputTokens > 0, latencyMs > 0 else { return nil }
        let speed = Double(outputTokens) * 1000.0 / Double(latencyMs)
        return speed.isFinite && speed > 0 ? speed : nil
    }

    /// 读取单个 Agent 今日模型条目: 优先使用全量 `agent.models`, 缺失时回退 `agent.todayModels`,
    /// 两者皆空时再回退当日 `agent.dailyModels` (兼容仅含明细桶的工作台快照).
    private static func agentTodayModelEntries(
        _ agent: AgentUsageItem,
        todayKey: String
    ) -> [(name: String, total: Int)] {
        if let models = agent.models, !models.isEmpty {
            return models
                .filter { $0.value > 0 }
                .sorted { lhs, rhs in
                    lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
                }
                .map { ($0.key, $0.value) }
        }
        if let todayModels = agent.todayModels, !todayModels.isEmpty {
            return todayModels
                .filter { $0.total > 0 }
                .sorted { lhs, rhs in
                    lhs.total != rhs.total ? lhs.total > rhs.total : lhs.model < rhs.model
                }
                .map { ($0.model, $0.total) }
        }
        if let dailyModels = agent.dailyModels, !dailyModels.isEmpty {
            var totals: [String: Int] = [:]
            for detail in dailyModels where detail.date == todayKey && detail.total > 0 {
                totals[detail.model, default: 0] += detail.total
            }
            if !totals.isEmpty {
                return totals
                    .sorted { lhs, rhs in
                        lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
                    }
                    .map { ($0.key, $0.value) }
            }
        }
        return []
    }

    /// 模型分布聚合 (C334): 按用量降序截断至 `limit` (10), 附带费用与加权输出速率, 不追加「其他」行.
    static func topModelBars(
        entries: [(name: String, total: Int)],
        base: Int,
        limit: Int,
        costUsdByKey: [String: Double] = [:],
        speedSamplesByKey: [String: (output: Int, latencyMs: Int)] = [:]
    ) -> [DistributionBar] {
        let positive = entries.filter { $0.total > 0 }
        guard !positive.isEmpty else {
            return []
        }
        let denominator = max(base, positive.reduce(0) { $0 + $1.total })
        guard denominator > 0 else {
            return []
        }
        return Array(positive.prefix(limit)).map { entry in
            let key = normalizedModelKey(entry.name)
            let costText: String? = if let usd = costUsdByKey[key], usd > 0 {
                PanelFormat.cnyText(usd)
            } else {
                nil
            }
            let speed: Double? = speedSamplesByKey[key].flatMap {
                weightedSpeed(outputTokens: $0.output, latencyMs: $0.latencyMs)
            }
            return DistributionBar(
                name: entry.name,
                total: entry.total,
                share: Double(entry.total) / Double(denominator),
                costText: costText,
                speedTokensPerSecond: speed
            )
        }
    }

    /// Top N + 其他聚合; base 为分组总量 (份额分母).
    /// projects 的 entries 只有 Top 3, 其他 = 今日总量与已知的差值.
    static func topDistribution(
        entries: [(name: String, total: Int)],
        base: Int,
        limit: Int,
        costUsdByName: [String: Double] = [:]
    ) -> [DistributionBar] {
        guard !entries.isEmpty else {
            return []
        }
        let denominator = max(base, entries.reduce(0) { $0 + $1.total })
        guard denominator > 0 else {
            return []
        }
        let topSlice = Array(entries.prefix(limit))
        var bars = topSlice.map { entry in
            let costText: String? = if let usd = costUsdByName[entry.name], usd > 0 {
                PanelFormat.cnyText(usd)
            } else {
                nil
            }
            return DistributionBar(
                name: entry.name,
                total: entry.total,
                share: Double(entry.total) / Double(denominator),
                costText: costText
            )
        }
        let otherTotal = denominator - bars.reduce(0) { $0 + $1.total }
        if otherTotal > 0 {
            let otherEntries = entries.dropFirst(limit)
            let otherUsd = otherEntries.reduce(0.0) { $0 + (costUsdByName[$1.name] ?? 0) }
            let otherCostText: String? = otherUsd > 0 ? PanelFormat.cnyText(otherUsd) : nil
            bars.append(DistributionBar(
                name: "其他",
                total: otherTotal,
                share: Double(otherTotal) / Double(denominator),
                costText: otherCostText
            ))
        }
        return bars
    }
}
