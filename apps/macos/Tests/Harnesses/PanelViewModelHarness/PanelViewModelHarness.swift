import Foundation
#if canImport(AppKit)
import AppKit
#endif
@testable import BruceAppCore
import BruceOnboardingCore

private enum PanelTestFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw PanelTestFailure.expectation(message)
    }
}

// MARK: - Fixture 构造 (内嵌, 不读真实 data/)

private let fixedNow: Date = ISO8601DateFormatter()
    .date(from: "2026-07-30T14:00:00+00:00")! // swiftlint:disable:this force_unwrap

private var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

private let dayList: [String] = (0..<14).reversed().map { offset in
    let date = fixedNow.addingTimeInterval(TimeInterval(-offset * 86400))
    let formatter = DateFormatter()
    formatter.calendar = utcCalendar
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

private func makeBucket(
    input: Int = 0,
    output: Int = 0,
    cacheRead: Int = 0,
    cacheCreation: Int = 0
) -> AgentTokenBucket {
    AgentTokenBucket(
        input: input,
        output: output,
        cacheRead: cacheRead,
        cacheCreation: cacheCreation,
        total: input + output + cacheRead + cacheCreation
    )
}

private func makeAgent(
    id: String,
    name: String,
    status: String = "ok",
    note: String? = nil,
    today: AgentTokenBucket = AgentTokenBucket(
        input: 0, output: 0, cacheRead: 0, cacheCreation: 0, total: 0
    ),
    dailyTotals: [Int]? = nil,
    dailyEntries: [AgentDailyUsage]? = nil,
    hours: [Int] = Array(repeating: 0, count: 24),
    todayCostUsd: Double? = nil,
    models: [String: Int]? = nil,
    todayModels: [AgentModelUsageItem]? = nil,
    modelMonths: [String: [String: Int]]? = nil,
    projects: [AgentProjectUsage]? = nil,
    dailyModels: [AgentModelDetail]? = nil
) -> AgentUsageItem {
    let totals = dailyTotals ?? Array(repeating: 0, count: 14)
    let daily = dailyEntries ?? zip(dayList, totals).map { date, total in
        AgentDailyUsage(date: date, input: total, output: 0, total: total)
    }
    return AgentUsageItem(
        id: id,
        name: name,
        status: status,
        note: note,
        today: today,
        daily: daily,
        hours: hours,
        todayCostUsd: todayCostUsd,
        models: models,
        todayModels: todayModels,
        modelMonths: modelMonths,
        projects: projects,
        dailyModels: dailyModels
    )
}

/// 工作台 fixture (C070): 两个活跃 Agent + 一个零用量 Agent, 金额取 0.25 的倍数以免浮点噪声.
/// - Claude Code: 14 天每天 500 (原始输入 100 / 输出 50 / 缓存读 300 / 缓存写 50),
///   模型 sonnet 400 ($1.25, 省 $0.5) + 未定价 deepseek-flash 100; 今日 9 点 200、14 点 300.
/// - Codex: 仅最后 2 天每天 2000 (输入 1000 / 输出 200 / 缓存读 800), gpt-5.4 $2.0 (省 $0.75); 今日 14 点.
private func makeWorkbenchArtifact() -> AgentUsageArtifact {
    func detail(
        date: String? = nil, month: String? = nil, hour: Int? = nil, model: String,
        _ input: Int, _ output: Int, _ cacheRead: Int, _ cacheCreation: Int,
        cost: Double?, savings: Double?
    ) -> AgentModelDetail {
        AgentModelDetail(
            date: date, month: month, hour: hour, model: model,
            input: input, output: output, cacheRead: cacheRead, cacheCreation: cacheCreation,
            total: input + output + cacheRead + cacheCreation, costUsd: cost, cacheSavingsUsd: savings
        )
    }
    var claudeHours = Array(repeating: 0, count: 24)
    claudeHours[9] = 200
    claudeHours[14] = 300
    let claude = AgentUsageItem(
        id: "claude-code", name: "Claude Code", status: "ok", note: nil,
        today: makeBucket(input: 100, output: 50, cacheRead: 300, cacheCreation: 50),
        daily: dayList.map {
            AgentDailyUsage(date: $0, input: 450, output: 50, total: 500, cacheRead: 300, cacheCreation: 50)
        },
        hours: claudeHours, todayCostUsd: 1.25, models: nil, modelMonths: nil,
        projects: [AgentProjectUsage(name: "bruce", total: 500)],
        dailyModels: dayList.flatMap { date in [
            detail(date: date, model: "anthropic/claude-sonnet-5", 80, 40, 240, 40, cost: 1.25, savings: 0.5),
            detail(date: date, model: "deepseek-flash", 20, 10, 60, 10, cost: nil, savings: nil),
        ] },
        monthModels: [
            detail(month: "2026-07", model: "anthropic/claude-sonnet-5", 1_120, 560, 3_360, 560, cost: 17.5, savings: 7.0),
            detail(month: "2026-07", model: "deepseek-flash", 280, 140, 840, 140, cost: nil, savings: nil),
        ],
        hourModels: [
            detail(hour: 9, model: "anthropic/claude-sonnet-5", 40, 20, 120, 20, cost: 0.5, savings: 0.2),
            detail(hour: 14, model: "anthropic/claude-sonnet-5", 40, 20, 120, 20, cost: 0.75, savings: 0.3),
            detail(hour: 14, model: "deepseek-flash", 20, 10, 60, 10, cost: nil, savings: nil),
        ]
    )
    var codexHours = Array(repeating: 0, count: 24)
    codexHours[14] = 2_000
    let activeDays = Array(dayList.suffix(2))
    let codex = AgentUsageItem(
        id: "codex", name: "Codex", status: "ok", note: nil,
        today: makeBucket(input: 1_000, output: 200, cacheRead: 800),
        daily: dayList.map { date in
            activeDays.contains(date)
                ? AgentDailyUsage(date: date, input: 1_800, output: 200, total: 2_000, cacheRead: 800, cacheCreation: 0)
                : AgentDailyUsage(date: date, input: 0, output: 0, total: 0, cacheRead: 0, cacheCreation: 0)
        },
        hours: codexHours, todayCostUsd: 2.0, models: nil, modelMonths: nil, projects: nil,
        dailyModels: activeDays.map {
            detail(date: $0, model: "gpt-5.4", 1_000, 200, 800, 0, cost: 2.0, savings: 0.75)
        },
        monthModels: [detail(month: "2026-07", model: "gpt-5.4", 2_000, 400, 1_600, 0, cost: 4.0, savings: 1.5)],
        hourModels: [detail(hour: 14, model: "gpt-5.4", 1_000, 200, 800, 0, cost: 2.0, savings: 0.75)]
    )
    let idle = AgentUsageItem(
        id: "gemini-cli", name: "Gemini CLI", status: "ok", note: nil,
        today: makeBucket(),
        daily: dayList.map { AgentDailyUsage(date: $0, input: 0, output: 0, total: 0, cacheRead: 0, cacheCreation: 0) },
        hours: Array(repeating: 0, count: 24), todayCostUsd: nil, models: nil, modelMonths: nil, projects: nil,
        dailyModels: [], monthModels: [], hourModels: []
    )
    return makeAgentUsageArtifact(agents: [claude, codex, idle], services: [], totalCostUsd: 3.25)
}

private func makeWindow(
    label: String,
    usedPercent: Double,
    windowMinutes: Int? = nil,
    resetsAt: JSONValue? = nil,
    ownRow: Bool? = nil,
    amountDetail: JSONValue? = nil
) -> JSONValue {
    var object: [String: JSONValue] = [
        "label": .string(label),
        "usedPercent": .double(usedPercent),
    ]
    if let windowMinutes {
        object["windowMinutes"] = .integer(windowMinutes)
    } else {
        object["windowMinutes"] = .null
    }
    object["resetsAt"] = resetsAt ?? .null
    if let ownRow {
        object["ownRow"] = .boolean(ownRow)
    }
    if let amountDetail {
        object["amountDetail"] = amountDetail
    }
    return .object(object)
}

private func makeService(
    id: String,
    name: String,
    status: String = "ok",
    kind: String? = nil,
    windows: [JSONValue] = [],
    app: String? = nil,
    isCurrent: Bool? = nil,
    plan: String? = nil,
    balance: Double? = nil,
    currency: String? = nil,
    note: String? = nil,
    extra: String? = nil,
    capturedAt: String? = nil,
    freshness: String? = nil,
    failureKind: String? = nil,
    egress: EgressPresentationInfo? = nil,
    toppedUpBalance: Double? = nil,
    grantedBalance: Double? = nil,
    isAvailable: Bool? = nil
) -> AgentServiceItem {
    AgentServiceItem(
        id: id,
        name: name,
        status: status,
        windows: windows,
        app: app,
        isCurrent: isCurrent,
        kind: kind,
        plan: plan,
        balance: balance,
        currency: currency,
        note: note,
        extra: extra,
        capturedAt: capturedAt,
        freshness: freshness,
        failureKind: failureKind,
        egress: egress,
        toppedUpBalance: toppedUpBalance,
        grantedBalance: grantedBalance,
        isAvailable: isAvailable
    )
}

private func makeAgentUsageArtifact(
    agents: [AgentUsageItem],
    services: [AgentServiceItem],
    totalCostUsd: Double? = nil,
    generatedAt: String = "2026-07-30T13:50:00+00:00"
) -> AgentUsageArtifact {
    AgentUsageArtifact(
        schemaVersion: 1,
        module: .agentUsage,
        generatedAt: generatedAt,
        agents: agents,
        services: services,
        totalCostUsd: totalCostUsd
    )
}

private func makeMapper() -> PanelViewModelMapper {
    PanelViewModelMapper(now: { fixedNow }, calendar: utcCalendar)
}

private let readyStatuses: [DashboardModule: ModuleStatus] = [
    .agentUsage: ModuleStatus(state: .fresh, detail: nil),
]

struct PanelViewModelHarness {
    @MainActor
    static func main() throws {
        BuiltinModelPricingCatalog.setActiveCatalog(BuiltinModelPricingCatalog.builtinBaseline)
        defer { BuiltinModelPricingCatalog.setActiveCatalog(nil) }
        try windowWordingMatrixMapsMinutes()
        try windowWordingFallsBackToKnownLabels()
        try windowWordingKeepsSuffixedWeeklyLabels()
        try grokBotWeeklyLabelsNormalizeToWeekly()
        try ownRowFlagIsPreserved()
        try balanceSinksToBottom()
        try kimiDisabledBoosterExtraIsHidden()
        try ollamaMonthlyAndPaygSections()
        try codebuddyCreditsWindowAndTouchDetail()
        try codexAccountsGroupIntoOneSection()
        try subscriptionIsNilWhenAllPlaceholders()
        try serviceErrorKeepsNoteAndDiagnoses()
        try subscriptionFailureIssueUsesHumanTitles()
        try multiAccountFailureIssueAggregates()
        try SubscriptionCardPolicyCases.run()
        try SubscriptionReorderPolicyCases.run()
        try UsageMetricAnimatorCases.run()
        try EgressFlagBadgePolicyCases.run()
        try QuotaAlertBubblePolicyCases.run()
        try egressStateMapsWithoutAffectingUnmanagedProviders()
        try blockedSnapshotWindowsShowInterceptedText()
        try egressScopeFiltersBlockedAlertsToTargetProvider()
        try statusBubbleAlertPolymorphismAndEgressEvaluation()
        try malformedWindowIsDroppedWithDiagnostic()
        try usageHeroAggregatesTotalsAndFormatting()
        try usageTierFollowsTotalThresholds()
        try usageHeatmapBuildsWeekGrid()
        try usageHeatmapEndsTodayWithoutData()
        try usageHeatmapPopulatesDailyDetailsAndCost()
        try workbenchSnapshotModelsFollowsTopTimeRanges()
        try usageMonthlyAggregatesCalendarMonths()
        try liveStateFollowsFreshnessThreshold()
        try chartBuilds14DaysWithStableSegments()
        try legendOnlyIncludesActiveAgents()
        try hourlyRowsFilterAndShape()
        try historyStatusIsNotAnAgentIssue()
        try hourlyRowsHideAgentsWithoutUsage()
        try hourlyRowsSortByTodayTotalDesc()
        try hourlyDetailAggregatesTopAndOther()
        try modelUsageBuildsTiersMonthsAndColors()
        try modelUsageLabelsUnknownAsUnlabeled()
        try modelUsageHiddenWithoutMonthData()
        try nothingRampStableAndDistinctForTopAgents()
        try resetTextVariants()
        try negativeResetEpochYieldsEmptyResetText()
        try tokenAndBalanceFormatting()
        try costTextConvertsUsdToCny()
        try unknownAgentColorIsStable()
        try emptyArtifactsProduceDiagnostics()
        try subscriptionUpdatedTextFormatsGeneratedAt()
        try subscriptionUpdatedTextNilForBadDate()
        try subscriptionEmptyStatusStillRenders()
        try quota100PercentRendersNormally()
        try codexErrorShowsLastSuccessTime()
        try googleOneInactiveShowsHistoryWithoutWarning()
        try codexFreshnessStaleShowsLastSuccess()
        try codexFreshnessUnavailableHidesLastSuccess()
        try singleAccountStaleSectionCarriesLastSuccess()
        try balanceSlotStatusUsesSharedToneTable()
        try codexDisplayNameStripsPrefixOnly()
        try providerOrderOverridesDefaultSort()
        try providerOrderUnknownIDsGoLast()
        try providerOrderNormalizesKimiCodingID()
        try providerOrderMatchesOpenCodeGoRawValue()
        try grokBotBadgeOrderAndReorderHelperContracts()
        try presentationPolicyTableDrivenRules()
        try singleAccountSectionNameOmitsAccountSuffix()
        try appVersionReadsBundleAndFallsBack()
        try collapsedSummaryComputesDayDeltaAndCap()
        try collapsedSummarySumsTodayDailyModelSavingsOnly()
        try collapsedSummaryCarriesMonthTotalAndMissingFallback()
        try collapsedSummaryMatchesWorkbenchTodaySavings()
        try collapsedMonthTotalRequiresCurrentMonth()
        try collapsedPeakWindowPicksTightestWindow()
        try collapsedPeakWindowSpansAccountsAndSkipsBalanceOnly()
        try hourlyCollapsedPointsSumWithPeakText()
        try collapseStatePersistsAcrossAppModelInstances()
        try cardCollapseAnimationStabilityContracts()
        try modelNormalizerCanonicalKeyContracts()
        try workbenchTodayRangeUsesRealBucketsContracts()
        try workbenchMultiDayRangesUseDailyDetailContracts()
        try workbenchThisMonthStopsAtMonthBoundaryContracts()
        try workbenchLegacyArtifactShowsDashesContracts()
        try billionTokenFormattingContracts()
        try subscriptionEmptyStatePolicyContracts()
        try balanceRowAmountMatchesTextContracts()
        try deepseekBalanceBreakdownContracts()
        try timelineAxisAndViewportMatchSharedParityFixture()
        try timelineHoverPresentationContracts()
        try hourlyRedesignC3AndA1AggregationContracts()
        try hourlyModelsTopTenAndWeightedSpeedAggregation()
        print("PanelViewModel tests passed: 81")
    }

    // 措辞映射矩阵: windowMinutes 优先, 容差约 2%.
    private static func windowWordingMatrixMapsMinutes() throws {
        let service = makeService(
            id: "kimi",
            name: "Kimi",
            windows: [
                makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300),
                makeWindow(label: "x", usedPercent: 1, windowMinutes: 298),
                makeWindow(label: "7天窗口", usedPercent: 39, windowMinutes: 10080),
                makeWindow(label: "x", usedPercent: 1, windowMinutes: 10090),
                makeWindow(label: "每月窗口", usedPercent: 52, windowMinutes: 43200),
                makeWindow(label: "x", usedPercent: 1, windowMinutes: 43000),
                makeWindow(label: "自定义窗口", usedPercent: 7, windowMinutes: 999),
            ]
        )
        let vm = try subscriptionSections(services: [service])
        let labels = vm[0].windows.map(\.label)
        try expect(
            labels == ["每 5 小时", "每 5 小时", "每周", "每周", "每月", "每月", "自定义窗口"],
            "措辞映射矩阵失败: \(labels)"
        )
    }

    // windowMinutes 缺失时按 collector 规范 label 归一.
    private static func windowWordingFallsBackToKnownLabels() throws {
        let service = makeService(
            id: "volc",
            name: "火山引擎",
            windows: [
                makeWindow(label: "5小时窗口", usedPercent: 74),
                makeWindow(label: "7天窗口", usedPercent: 46),
                makeWindow(label: "每周窗口", usedPercent: 47),
                makeWindow(label: "每月窗口", usedPercent: 63),
                makeWindow(label: "赠送额度", usedPercent: 81),
            ]
        )
        let vm = try subscriptionSections(services: [service])
        let labels = vm[0].windows.map(\.label)
        try expect(
            labels == ["每 5 小时", "每周", "每周", "每月", "赠送额度"],
            "label 回落映射失败: \(labels)"
        )
    }

    // Claude 模型专属周窗口 (C058): 带「每周」前缀的 label 原样保留,
    // 避免总量 + Fable/Opus/Sonnet 多行被归一成同一文案; 普通 7 天窗口仍归一.
    private static func windowWordingKeepsSuffixedWeeklyLabels() throws {
        let service = makeService(
            id: "claude",
            name: "Claude",
            windows: [
                makeWindow(label: "每 5 小时", usedPercent: 68, windowMinutes: 300),
                makeWindow(label: "每周", usedPercent: 39, windowMinutes: 10080),
                makeWindow(label: "每周 Fable", usedPercent: 41, windowMinutes: 10080),
                makeWindow(label: "每周 Opus", usedPercent: 12, windowMinutes: 10090),
                makeWindow(label: "每周 Sonnet", usedPercent: 5, windowMinutes: 10080),
                makeWindow(label: "7天窗口", usedPercent: 9, windowMinutes: 10080),
            ]
        )
        let vm = try subscriptionSections(services: [service])
        let labels = vm[0].windows.map(\.label)
        try expect(
            labels == ["每 5 小时", "每周", "每周 Fable", "每周 Opus", "每周 Sonnet", "每周"],
            "模型专属周窗口文案保留失败: \(labels)"
        )
    }

    // T39: Grok Bot 共享池 / 旧版独立周额度在仪表盘均归一为「每周」.
    private static func grokBotWeeklyLabelsNormalizeToWeekly() throws {
        let withMinutes = makeService(
            id: "grokbot_f827599c055f9a8a",
            name: "Grok Bot · 账号 1",
            windows: [
                makeWindow(label: "共享每周用量", usedPercent: 31, windowMinutes: 10080),
                makeWindow(label: "Grok Bot 每周用量", usedPercent: 12, windowMinutes: 10080),
            ]
        )
        let vm = try subscriptionSections(services: [withMinutes])
        let labels = vm[0].windows.map(\.label)
        try expect(
            labels == ["每周", "每周"],
            "Grok Bot 周用量文案应归一为每周: \(labels)"
        )

        let withoutMinutes = makeService(
            id: "grokbot_f827599c055f9a8a",
            name: "Grok Bot · 账号 1",
            windows: [
                makeWindow(label: "共享每周用量", usedPercent: 31),
                makeWindow(label: "Grok Bot 每周用量", usedPercent: 12),
            ]
        )
        let vmNoMin = try subscriptionSections(services: [withoutMinutes])
        let labelsNoMin = vmNoMin[0].windows.map(\.label)
        try expect(
            labelsNoMin == ["每周", "每周"],
            "无 windowMinutes 时 Grok Bot 周用量文案也应归一为每周: \(labelsNoMin)"
        )
    }

    // ownRow (赠送额度单独占一行) 原样保留.
    private static func ownRowFlagIsPreserved() throws {
        let service = makeService(
            id: "kimi",
            name: "Kimi",
            windows: [
                makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300),
                makeWindow(label: "赠送额度", usedPercent: 81, ownRow: true),
            ]
        )
        let vm = try subscriptionSections(services: [service])
        try expect(vm[0].windows[0].ownRow == false, "普通窗口不应 ownRow")
        try expect(vm[0].windows[1].ownRow == true, "赠送额度 ownRow 未保留")
    }

    // kind=balance 的 DeepSeek 沉底, 左右排版数据齐全.
    private static func balanceSinksToBottom() throws {
        let deepseek = makeService(
            id: "deepseek",
            name: "DeepSeek",
            kind: "balance",
            balance: 38.21,
            currency: "CNY"
        )
        let kimi = makeService(
            id: "kimi",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        // artifact 中 DeepSeek 在前, 映射后必须沉底.
        let vm = try subscriptionSections(services: [deepseek, kimi])
        try expect(vm.count == 2, "provider 段数量错误: \(vm.count)")
        try expect(vm[0].id == "kimi", "窗口型应在前: \(vm.map(\.id))")
        try expect(vm[1].id == "deepseek", "余额型应沉底: \(vm.map(\.id))")
        let balance = vm[1].balance
        try expect(balance?.label == "账户余额", "余额标签错误")
        try expect(balance?.amountText == "¥ 38.21", "余额文案错误: \(balance?.amountText ?? "nil")")
        try expect(vm[1].windows.isEmpty, "余额型不应有量条")
    }

    // Kimi 加量包未启用的附加文案不展示, 余额文案保留.
    private static func kimiDisabledBoosterExtraIsHidden() throws {
        let disabled = makeService(
            id: "kimi",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)],
            extra: "加量包未启用"
        )
        let withBalance = makeService(
            id: "kimi2",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 20, windowMinutes: 300)],
            extra: "加量包余额 ¥12.00"
        )
        let vm = try subscriptionSections(services: [disabled, withBalance])
        try expect(vm[0].extraText == nil, "加量包未启用应隐藏: \(vm[0].extraText ?? "nil")")
        try expect(vm[1].extraText == "加量包余额 ¥12.00", "余额文案应保留: \(vm[1].extraText ?? "nil")")
    }

    // T41: Ollama 现行套餐每月窗口 + 充值胶囊; 段头无额外小字, 金额明细挂在窗口上供触碰显示; PAYG 余额型双槽.
    private static func ollamaMonthlyAndPaygSections() throws {
        let monthly = makeService(
            id: "ollama",
            name: "Ollama",
            kind: "windows",
            windows: [
                makeWindow(
                    label: "每月窗口",
                    usedPercent: 3.1,
                    windowMinutes: 43200,
                    amountDetail: .object([
                        "usedAmount": .double(1.86),
                        "remainingAmount": .double(58.14),
                        "currency": .string("USD"),
                    ])
                ),
            ],
            plan: "pro",
            balance: 25,
            currency: "USD",
            extra: "额度剩余 $72.50 / $100"
        )
        let monthlySections = try subscriptionSections(services: [monthly])
        try expect(monthlySections.count == 1, "Ollama 段数量错误")
        let section = monthlySections[0]
        try expect(section.name == "Ollama", "Ollama 段名错误: \(section.name)")
        try expect(section.plan == "pro", "Ollama 套餐名应透传: \(section.plan ?? "nil")")
        try expect(section.windows.map(\.label) == ["每月"], "Ollama 月度窗口标签错误: \(section.windows.map(\.label))")
        try expect(section.balance?.amountText == "$ 25.00", "Ollama 充值胶囊错误: \(section.balance?.amountText ?? "nil")")
        try expect(section.extraText == nil, "Ollama 段头不再输出额外小字: \(section.extraText ?? "nil")")
        try expect(
            section.windows[0].amountDetail == SubscriptionWindowAmountDetail(
                usedAmount: 1.86, remainingAmount: 58.14, currency: "USD"
            ),
            "Ollama 窗口金额明细解析错误"
        )
        try expect(
            section.windows[0].amountDetailText == "消耗 $1.86 · 剩余 $58.14",
            "Ollama 进度条内明细文案错误: \(section.windows[0].amountDetailText ?? "nil")"
        )

        let multi = makeService(
            id: "ollama_a",
            name: "Ollama · 账号 1",
            kind: "windows",
            windows: [
                makeWindow(
                    label: "每月窗口",
                    usedPercent: 3.1,
                    windowMinutes: 43200,
                    amountDetail: .object([
                        "usedAmount": .double(1.86),
                        "remainingAmount": .double(58.14),
                        "currency": .string("USD"),
                    ])
                ),
            ]
        )
        let multiSecond = makeService(
            id: "ollama_b",
            name: "Ollama · 账号 2",
            kind: "windows",
            windows: [
                makeWindow(label: "每月窗口", usedPercent: 10, windowMinutes: 43200),
            ]
        )
        let multiSections = try subscriptionSections(services: [multi, multiSecond])
        try expect(multiSections.count == 1, "多账号 Ollama 应合并为一段")
        try expect(
            multiSections[0].accounts[0].windows[0].amountDetail == nil,
            "多账号账号子卡沿用既定行为, 不展示金额明细"
        )

        let malformed = makeService(
            id: "ollama_malformed",
            name: "Ollama",
            kind: "windows",
            windows: [
                makeWindow(
                    label: "每月窗口",
                    usedPercent: 3.1,
                    windowMinutes: 43200,
                    amountDetail: .object(["usedAmount": .double(1.86)])
                ),
            ]
        )
        let malformedSections = try subscriptionSections(services: [malformed])
        try expect(
            malformedSections[0].windows[0].amountDetail == nil
                && malformedSections[0].windows[0].amountDetailText == nil,
            "缺失字段的 amountDetail 应视为无明细 (fail-closed)"
        )

        let payg = makeService(
            id: "ollama",
            name: "Ollama",
            kind: "balance",
            balance: 12.5,
            currency: "USD"
        )
        let paygSections = try subscriptionSections(services: [payg])
        try expect(paygSections.count == 1, "Ollama PAYG 段数量错误")
        try expect(paygSections[0].windows.isEmpty, "PAYG 不应有窗口")
        try expect(paygSections[0].balance?.amountText == "$ 12.50", "PAYG 余额文案错误: \(paygSections[0].balance?.amountText ?? "nil")")
    }

    // T66: CodeBuddy 单条「本周期积分」窗口 + credits 触碰明细; resetsAt 缺失/过期沿用通用文案;
    // USD / CNY 既有货币窗口文案不变.
    private static func codebuddyCreditsWindowAndTouchDetail() throws {
        func makeCodebuddy(
            resetsAt: JSONValue?,
            amountDetail: JSONValue
        ) -> AgentServiceItem {
            makeService(
                id: "codebuddy_codebuddy-cli",
                name: "CodeBuddy",
                status: "ok",
                kind: "windows",
                windows: [
                    makeWindow(
                        label: "本周期积分",
                        usedPercent: 46,
                        resetsAt: resetsAt,
                        amountDetail: amountDetail
                    ),
                ],
                app: "codebuddy",
                plan: "体验版"
            )
        }
        let creditsDetail: JSONValue = .object([
            "usedAmount": .double(5678),
            "remainingAmount": .double(6667),
            "currency": .string("credits"),
        ])
        let service = makeCodebuddy(
            resetsAt: .string("2026-08-10T14:00:00+00:00"),
            amountDetail: creditsDetail
        )
        let sections = try subscriptionSections(services: [service])
        try expect(sections.count == 1, "CodeBuddy 段数量错误: \(sections.count)")
        let section = sections[0]
        try expect(section.name == "CodeBuddy", "CodeBuddy 段名错误: \(section.name)")
        try expect(section.plan == "体验版", "CodeBuddy 套餐名应透传: \(section.plan ?? "nil")")
        try expect(
            section.windows.map(\.label) == ["本周期积分"],
            "CodeBuddy 窗口标签应保留「本周期积分」: \(section.windows.map(\.label))"
        )
        try expect(
            section.windows[0].resetText == "11 天后",
            "CodeBuddy 最早到期倒计时错误: \(section.windows[0].resetText)"
        )
        try expect(
            section.windows[0].amountDetailText == "消耗 5,678.00 · 剩余 6,667.00",
            "CodeBuddy 触碰明细应为千分位纯数字: \(section.windows[0].amountDetailText ?? "nil")"
        )
        try expect(
            !section.windows[0].amountDetailText!.contains("credits")
                && !section.windows[0].amountDetailText!.contains("¥")
                && !section.windows[0].amountDetailText!.contains("$"),
            "CodeBuddy 触碰明细不得带货币符号或 credits 前缀"
        )

        // resetsAt 缺失不显示倒计时
        let noReset = try subscriptionSections(services: [
            makeCodebuddy(resetsAt: nil, amountDetail: creditsDetail),
        ])
        try expect(noReset[0].windows[0].resetText == "", "缺失 resetsAt 不应显示倒计时")
        // 过期窗口显示「刷新中」
        let expired = try subscriptionSections(services: [
            makeCodebuddy(
                resetsAt: .string("2026-07-30T13:00:00+00:00"),
                amountDetail: creditsDetail
            ),
        ])
        try expect(expired[0].windows[0].resetText == "刷新中", "过期窗口应显示刷新中")

        // 既有货币窗口文案不变 (USD / CNY)
        let usd = makeService(
            id: "ollama",
            name: "Ollama",
            kind: "windows",
            windows: [
                makeWindow(
                    label: "每月窗口",
                    usedPercent: 3.1,
                    windowMinutes: 43200,
                    amountDetail: .object([
                        "usedAmount": .double(1.86),
                        "remainingAmount": .double(58.14),
                        "currency": .string("USD"),
                    ])
                ),
            ]
        )
        let cny = makeService(
            id: "other",
            name: "Other",
            kind: "windows",
            windows: [
                makeWindow(
                    label: "每月窗口",
                    usedPercent: 20,
                    windowMinutes: 43200,
                    amountDetail: .object([
                        "usedAmount": .double(1.86),
                        "remainingAmount": .double(58.14),
                        "currency": .string("CNY"),
                    ])
                ),
            ]
        )
        let currencySections = try subscriptionSections(services: [usd, cny])
        try expect(
            currencySections[0].windows[0].amountDetailText == "消耗 $1.86 · 剩余 $58.14",
            "USD 触碰明细文案不应变化"
        )
        try expect(
            currencySections[1].windows[0].amountDetailText == "消耗 ¥1.86 · 剩余 ¥58.14",
            "CNY 触碰明细文案不应变化"
        )

        // 失败告警行沿用通用机制: auth 失败标题为人话「凭据失效」, detail 去前缀供 tooltip
        let failed = makeService(
            id: "codebuddy_codebuddy-cli",
            name: "CodeBuddy",
            status: "error",
            kind: "windows",
            windows: [],
            app: "codebuddy",
            note: "查询失败: CodeBuddy 登录态已失效，请在 CodeBuddy CLI 重新登录 (HTTP 401)",
            failureKind: "auth"
        )
        let failedSections = try subscriptionSections(services: [failed])
        let issue = failedSections[0].failureIssue
        try expect(issue?.title == "凭据失效", "CodeBuddy auth 失败标题错误: \(issue?.title ?? "nil")")
        try expect(
            issue?.detail == "CodeBuddy 登录态已失效，请在 CodeBuddy CLI 重新登录 (HTTP 401)",
            "CodeBuddy 失败原因应进入 tooltip/detail: \(issue?.detail ?? "nil")"
        )
    }

    // app=="codex" 的多账号分组成一张卡内多个账号子卡.
    private static func codexAccountsGroupIntoOneSection() throws {
        let personal = makeService(
            id: "codex_abcd1234",
            name: "Codex · sivan",
            windows: [
                makeWindow(label: "5小时窗口", usedPercent: 57, windowMinutes: 300),
                makeWindow(label: "每周窗口", usedPercent: 8, windowMinutes: 10080),
            ],
            app: "codex",
            isCurrent: true,
            plan: "plus"
        )
        let work = makeService(
            id: "codex_efgh5678",
            name: "Codex · work",
            status: "partial",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 92, windowMinutes: 300)],
            app: "codex",
            isCurrent: false,
            plan: "team",
            note: "接口已通但未返回额度窗口"
        )
        let kimi = makeService(
            id: "kimi",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let vm = try subscriptionSections(services: [kimi, personal, work])
        try expect(vm.count == 2, "codex 应合并为一段: \(vm.map(\.id))")
        let group = vm[1]
        try expect(group.id == "codex" && group.name == "ChatGPT", "codex 分组头错误")
        try expect(group.accountCountText == "2 个账号", "账号数文案错误")
        try expect(group.status == "partial", "分组状态应取最差: \(group.status)")
        let accounts = group.accounts
        try expect(accounts.count == 2, "账号子卡数量错误")
        try expect(accounts[0].name == "sivan", "应去掉 Codex 前缀: \(accounts[0].name)")
        try expect(accounts[0].plan == "plus", "账号 plan 丢失")
        try expect(accounts[0].windows.count == 2, "账号窗口丢失")
        try expect(accounts[1].note == "接口已通但未返回额度窗口", "账号 note 未保留")
    }

    // 全部条目是未授权占位时订阅卡为 nil, 且留下诊断.
    private static func subscriptionIsNilWhenAllPlaceholders() throws {
        let placeholders = [
            makeService(
                id: "cc_switch_providers",
                name: "CC Switch 云端额度",
                status: "partial",
                app: "cc-switch",
                note: "未授权 externalQuotas 能力, 已跳过云端额度查询"
            ),
            makeService(
                id: "codex_accounts",
                name: "Codex 账号额度",
                status: "partial",
                app: "codex",
                note: "未授权 externalQuotas 能力, 已跳过云端额度查询"
            ),
        ]
        let artifact = makeAgentUsageArtifact(agents: [], services: placeholders)
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        try expect(vm.subscription == nil, "未授权占位不应渲染订阅卡")
        let skipped = vm.diagnostics.filter {
            if case .serviceSkipped = $0 { return true }
            return false
        }
        try expect(skipped.count == 2, "占位条目应各留一条诊断: \(vm.diagnostics)")
    }

    // status=error 的 provider 保留在卡内并带 note, 同时产生诊断.
    private static func serviceErrorKeepsNoteAndDiagnoses() throws {
        let failing = makeService(
            id: "kimi",
            name: "Kimi",
            status: "error",
            note: "查询失败: HTTP 401"
        )
        let vm = try subscriptionSectionsWithDiagnostics(services: [failing])
        try expect(vm.sections.count == 1, "error provider 应保留展示")
        try expect(vm.sections[0].status == "error", "error 状态未保留")
        try expect(vm.sections[0].note == "查询失败: HTTP 401", "error note 未保留")
        try expect(
            vm.diagnostics.contains(.serviceIssue(
                serviceID: "kimi",
                status: "error",
                note: "查询失败: HTTP 401"
            )),
            "缺少 serviceIssue 诊断: \(vm.diagnostics)"
        )
    }

    // C246: 刷新失败统一为段内问题卡, 标题按 failureKind 转人话, 原始 note 进 tooltip.
    private static func subscriptionFailureIssueUsesHumanTitles() throws {
        let auth = makeService(
            id: "kimi",
            name: "Kimi",
            status: "error",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)],
            note: "查询失败: HTTP 401",
            failureKind: "auth"
        )
        let authSection = try subscriptionSectionsWithDiagnostics(services: [auth]).sections[0]
        let authIssue = authSection.failureIssue
        try expect(authIssue?.title == "凭据失效", "auth 应映射为凭据失效: \(String(describing: authIssue))")
        try expect(authIssue?.detail == "HTTP 401", "detail 应去掉「查询失败: 」前缀: \(String(describing: authIssue?.detail))")
        try expect(authIssue?.tooltip == "HTTP 401", "tooltip 应承载原因: \(String(describing: authIssue?.tooltip))")
        // note 仍保留给诊断与旧入口, 只是 UI 不再直接渲染.
        try expect(authSection.note == "查询失败: HTTP 401", "section note 应保留")

        // 无 note 时给出可执行兜底.
        let offline = makeService(id: "grok", name: "Grok", status: "error", failureKind: "network")
        let offlineIssue = try subscriptionSectionsWithDiagnostics(services: [offline]).sections[0].failureIssue
        try expect(offlineIssue?.title == "网络异常", "network 应映射为网络异常")
        try expect(offlineIssue?.detail == "请稍后重试", "无 note 时 detail 应有兜底")

        // empty 不是刷新失败, 不升级为问题卡.
        let empty = makeService(id: "stepfun", name: "StepFun", status: "empty", note: "未取到额度数据")
        let emptySection = try subscriptionSectionsWithDiagnostics(services: [empty]).sections[0]
        try expect(emptySection.failureIssue == nil, "empty 不应生成失败卡")

        // 出口阻断优先: 同时失败时失败卡让位, 避免双卡重复.
        let blocked = EgressPresentationInfo(
            status: .blocked, reason: "EGRESS_COUNTRY_MISMATCH",
            expected: "JP", observed: "US", maskedIp: "192.0.***.***"
        )
        let blockedService = makeService(
            id: "claude", name: "Claude", status: "error",
            note: "查询失败: HTTP 500", failureKind: "server", egress: blocked
        )
        let blockedSection = try subscriptionSectionsWithDiagnostics(services: [blockedService]).sections[0]
        try expect(blockedSection.egress?.status == .blocked, "出口阻断应保留")
        try expect(blockedSection.failureIssue == nil, "出口阻断时不应叠加失败卡")
    }

    // C246: 多账号失败聚合为 provider 级一张卡; 标题取最需处置类型, 逐账号原因进 tooltip.
    private static func multiAccountFailureIssueAggregates() throws {
        let auth = makeService(
            id: "codex_aaaa0001", name: "Codex · main", status: "error",
            app: "codex", note: "查询失败: HTTP 401", failureKind: "auth"
        )
        let limited = makeService(
            id: "codex_bbbb0002", name: "Codex · work", status: "error",
            app: "codex", note: "查询失败: 429 Too Many Requests", failureKind: "rateLimit"
        )
        let healthy = makeService(
            id: "codex_cccc0003", name: "Codex · spare", status: "ok",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 12, windowMinutes: 300)],
            app: "codex"
        )
        let section = try subscriptionSectionsWithDiagnostics(services: [auth, limited, healthy]).sections[0]
        let issue = section.failureIssue
        try expect(issue?.title == "凭据失效", "多账号标题应取最高优先类型 auth: \(String(describing: issue))")
        try expect(issue?.detail == "2/3 个账号刷新失败", "多账号 detail 应为失败账号统计: \(String(describing: issue?.detail))")
        let tooltip = issue?.tooltip ?? ""
        try expect(tooltip.contains("main：HTTP 401"), "tooltip 应列出失败账号原因: \(tooltip)")
        try expect(tooltip.contains("work：429 Too Many Requests"), "tooltip 应列出失败账号原因: \(tooltip)")
        try expect(!tooltip.contains("spare"), "健康账号不应进入 tooltip: \(tooltip)")
    }

    private static func egressStateMapsWithoutAffectingUnmanagedProviders() throws {
        let blocked = EgressPresentationInfo(status: .blocked, reason: "EGRESS_COUNTRY_MISMATCH",
            expected: "JP", observed: "US", maskedIp: "192.0.***.***")
        let services = [
            makeService(id: "codex_1", name: "Codex", status: "error", freshness: "stale", egress: blocked),
            makeService(id: "deepseek_1", name: "DeepSeek", status: "ok"),
        ]
        let vm = try subscriptionSectionsWithDiagnostics(services: services)
        guard let managed = vm.sections.first(where: { $0.badgeProviderID == "codex" }),
              let unmanaged = vm.sections.first(where: { $0.badgeProviderID == "deepseek" }) else {
            throw PanelTestFailure.expectation("缺少订阅分组")
        }
        try expect(managed.egress?.badgeText == "US ≠ JP", "应呈现国家不匹配")
        // C188: 阻断问题卡标题不再复用对比串，改为可读的「出口 IP 泄漏」；
        // badgeText 保持原样，供状态预警气泡等入口继续使用。
        try expect(managed.egress?.cardTitleText == "出口 IP 泄漏", "阻断问题卡标题应为「出口 IP 泄漏」，got \(String(describing: managed.egress?.cardTitleText))")
        try expect(managed.hasProtectedSnapshot, "应标记受保护的历史快照")
        try expect(unmanaged.egress == nil, "未分组订阅不得出现出口状态")
        // 其余阻断原因保留各自原因文案，避免被误述为 IP 泄漏。
        let cnDirect = EgressPresentationInfo(status: .blocked, reason: "EGRESS_CN_DIRECT",
            expected: "JP", observed: "CN", maskedIp: nil)
        try expect(cnDirect.cardTitleText == "国内出口", "国内直连问题卡标题应保留原因文案")
        let probeTimeout = EgressPresentationInfo(status: .blocked, reason: "EGRESS_PROBE_TIMEOUT",
            expected: "JP", observed: nil, maskedIp: nil)
        try expect(probeTimeout.cardTitleText == "探测失败", "探测超时问题卡标题应保留原因文案")
        let allowed = EgressPresentationInfo(status: .allowed, reason: nil, expected: "JP", observed: "JP", maskedIp: nil)
        try expect(allowed.badgeText == "🇯🇵", "匹配态应只显示国旗徽标")
        do {
            _ = try JSONDecoder().decode(EgressPresentationInfo.self, from: Data("{\"status\":\"unknown\"}".utf8))
            throw PanelTestFailure.expectation("未知出口状态不得视为放行")
        } catch is DecodingError {}
    }

    // MARK: - 出口阻断快照窗口文案 (C186)

    /// 阻断 + stale 快照的窗口重置时间列统一显示「已拦截」，阻断优先于过期「刷新中」；
    /// 放行态仍保持真实倒计时 / 过期「刷新中」语义。
    private static func blockedSnapshotWindowsShowInterceptedText() throws {
        let blocked = EgressPresentationInfo(
            status: .blocked, reason: "EGRESS_COUNTRY_MISMATCH",
            expected: "JP", observed: "US", maskedIp: "104.28.***.***"
        )
        let expired = makeWindow(
            label: "5小时窗口", usedPercent: 68, windowMinutes: 300,
            resetsAt: .integer(Int(fixedNow.timeIntervalSince1970) - 100)
        )
        let future = makeWindow(
            label: "每周窗口", usedPercent: 39, windowMinutes: 10080,
            resetsAt: .integer(Int(fixedNow.timeIntervalSince1970) + 3 * 86400)
        )
        let blockedService = makeService(
            id: "codex_1", name: "Codex", status: "error",
            windows: [expired, future],
            capturedAt: "2026-07-30T10:00:00+00:00",
            freshness: "stale",
            egress: blocked
        )
        let blockedSections = try subscriptionSections(services: [blockedService])
        try expect(blockedSections.count == 1, "阻断服务应保留为订阅段")
        try expect(blockedSections[0].hasProtectedSnapshot, "阻断 + stale 应标记受保护快照")
        try expect(
            blockedSections[0].windows.map(\.resetText) == ["已拦截", "已拦截"],
            "阻断快照窗口应显示已拦截, got \(blockedSections[0].windows.map(\.resetText))"
        )

        // 反向: 未阻断时倒计时语义不变.
        let allowed = EgressPresentationInfo(
            status: .allowed, reason: nil, expected: "JP", observed: "JP", maskedIp: nil
        )
        let normalService = makeService(
            id: "codex_1", name: "Codex", status: "ok",
            windows: [expired, future],
            freshness: "fresh",
            egress: allowed
        )
        let normalSections = try subscriptionSections(services: [normalService])
        try expect(
            normalSections[0].windows.map(\.resetText) == ["刷新中", "3 天后"],
            "未阻断服务的倒计时不得被改写, got \(normalSections[0].windows.map(\.resetText))"
        )
    }

    // MARK: - 出口告警作用域过滤 (C185)

    /// 定向 scope 只保留目标 Provider 的阻断告警；未知归属条目 fail-closed 丢弃；
    /// 全量 scope 原样返回。
    private static func egressScopeFiltersBlockedAlertsToTargetProvider() throws {
        func blockedService(_ id: String, provider: String) -> JSONValue {
            .object([
                "id": .string(id),
                "name": .string(id),
                "provider": .string(provider),
                "egress": .object(["status": .string("blocked")]),
            ])
        }
        let artifact: JSONValue = .object([
            "services": .array([
                blockedService("claude", provider: "claude"),
                blockedService("codex", provider: "codex"),
                blockedService("mystery_1", provider: "mystery"),
            ]),
        ])
        let entries = EgressAlertEvaluator.blockedEntries(artifact: artifact)
        try expect(entries.count == 3, "应提取全部 3 条阻断告警")
        let scoped = EgressAlertEvaluator.scopedEntries(
            entries,
            scope: .subscriptionProviders([.claude])
        )
        try expect(
            scoped.map(\.serviceID) == ["claude"],
            "定向刷新应只保留目标 Provider 告警, got \(scoped.map(\.serviceID))"
        )
        let all = EgressAlertEvaluator.scopedEntries(entries, scope: .all)
        try expect(all.count == entries.count, "全量刷新应保留全部阻断告警")
    }

    // MARK: - 通用状态预警气泡多态与阻断评估 (T24)

    private static func statusBubbleAlertPolymorphismAndEgressEvaluation() throws {
        // 1. EgressAlertEvaluator 提取与原因映射测试
        let artifact: JSONValue = .object([
            "schemaVersion": .integer(1),
            "module": .string("agent-usage"),
            "generatedAt": .string("2026-11-03T12:00:00Z"),
            "services": .array([
                .object([
                    "id": .string("claude"),
                    "name": .string("Claude"),
                    "provider": .string("claude"),
                    "egress": .object([
                        "status": .string("blocked"),
                        "reason": .string("EGRESS_CN_DIRECT"),
                        "expected": .string("US"),
                        "observed": .string("CN"),
                        "maskedIp": .string("114.114.***.***")
                    ])
                ]),
                .object([
                    "id": .string("codex"),
                    "name": .string("Codex"),
                    "provider": .string("codex"),
                    "egress": .object([
                        "status": .string("blocked"),
                        "reason": .string("EGRESS_COUNTRY_MISMATCH"),
                        "expected": .string("JP"),
                        "observed": .string("US"),
                        "maskedIp": .string("104.28.***.***")
                    ])
                ]),
                .object([
                    "id": .string("kimi"),
                    "name": .string("Kimi"),
                    "provider": .string("kimi"),
                    "egress": .object([
                        "status": .string("allowed"),
                        "reason": .null,
                        "expected": .string("CN"),
                        "observed": .string("CN")
                    ])
                ])
            ])
        ])

        let blockedEntries = EgressAlertEvaluator.blockedEntries(artifact: artifact)
        try expect(blockedEntries.count == 2, "应提取出 2 个阻断服务，放行的 kimi 不得被提取")

        let claudeAlert = blockedEntries.first(where: { $0.serviceID == "claude" })?.alert
        try expect(claudeAlert?.badgeText == "⚠️ 国内直连", "国内直连徽标匹配错误: \(String(describing: claudeAlert?.badgeText))")
        try expect(claudeAlert?.explanation == "已拦截海外查额以保护账号 · 保持快照", "保护文案不匹配")

        let codexAlert = blockedEntries.first(where: { $0.serviceID == "codex" })?.alert
        try expect(codexAlert?.badgeText == "⚠️ US ≠ JP", "国家不匹配徽标文本错误: \(String(describing: codexAlert?.badgeText))")

        // 2. StatusBubbleAlertItem 多态抽象与分流路由判定
        let quotaAlert = QuotaAlert(
            serviceID: "deepseek",
            serviceName: "DeepSeek",
            windowLabel: "5小时窗口",
            usedPercent: 88,
            tier: 80
        )
        let quotaItem = StatusBubbleAlertItem.quota(quotaAlert)
        let egressItem = StatusBubbleAlertItem.egressIssue(claudeAlert!)

        try expect(quotaItem.serviceName == "DeepSeek", "quota item 服务名错误")
        try expect(quotaItem.id == "quota|deepseek|5小时窗口|80", "quota item ID 规范不匹配")

        try expect(egressItem.serviceName == "Claude", "egress item 服务名错误")
        try expect(egressItem.id == "egress|claude", "egress item ID 规范不匹配")

        // 3. 差异化路由分流断言:
        // 额度告警 -> 路由主仪表盘看板
        // 出口阻断 -> 路由设置中心订阅额度面板
        var navigatedToDashboard = false
        var navigatedToSettings = false

        let routeItem: (StatusBubbleAlertItem) -> Void = { item in
            switch item {
            case .quota:
                navigatedToDashboard = true
            case .egressIssue:
                navigatedToSettings = true
            }
        }

        routeItem(quotaItem)
        try expect(navigatedToDashboard && !navigatedToSettings, "额度告警微卡点击必须路由至主看板")

        navigatedToDashboard = false
        navigatedToSettings = false
        routeItem(egressItem)
        try expect(!navigatedToDashboard && navigatedToSettings, "出口阻断微卡点击必须路由至设置中心订阅面板")
    }

    // 单个窗口解析失败被丢弃并产生诊断, 不拖垮整段.
    private static func malformedWindowIsDroppedWithDiagnostic() throws {
        let service = makeService(
            id: "kimi",
            name: "Kimi",
            windows: [
                makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300),
                .object(["label": .string("坏窗口")]),
                .string("not-an-object"),
            ]
        )
        let vm = try subscriptionSectionsWithDiagnostics(services: [service])
        try expect(vm.sections[0].windows.count == 1, "坏窗口应被丢弃")
        let dropped = vm.diagnostics.filter {
            if case .windowDropped = $0 { return true }
            return false
        }
        try expect(dropped.count == 2, "每个坏窗口一条诊断: \(vm.diagnostics)")
    }

    // hero 总量, 成本, 四格细分与 K 格式化.
    private static func usageHeroAggregatesTotalsAndFormatting() throws {
        let cli = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            today: makeBucket(input: 80000, output: 15000, cacheRead: 2000, cacheCreation: 1000)
        )
        let work = makeAgent(
            id: "kimi-work",
            name: "Kimi Work",
            today: makeBucket(input: 79000, output: 10000, cacheRead: 32000, cacheCreation: 11000)
        )
        let artifact = makeAgentUsageArtifact(
            agents: [cli, work],
            services: [],
            totalCostUsd: 0.375
        )
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        let usage = vm.usage
        try expect(usage?.totalTokens == 230000, "总量聚合错误: \(usage?.totalTokens ?? -1)")
        try expect(usage?.totalTokensText == "230K", "K 格式化错误: \(usage?.totalTokensText ?? "")")
        try expect(usage?.costText == "≈ ¥2.70", "成本文案错误: \(usage?.costText ?? "nil")")
        let labels = usage?.breakdown.map(\.label) ?? []
        try expect(labels == ["输入", "输出", "缓存读取", "缓存命中率"], "细分顺序错误: \(labels)")
        try expect(usage?.breakdown[0].value == 159000, "输入聚合错误")
        try expect(usage?.breakdown[2].value == 34000, "缓存读取聚合错误")
        // 命中率 = 34000 / (159000 + 34000 + 12000) ≈ 16.6% -> "17%".
        try expect(usage?.breakdown[3].valueText == "17%", "缓存命中率错误: \(usage?.breakdown[3].valueText ?? "nil")")
        try expect(usage?.isLive == true, "新鲜 artifact 应为 LIVE")
    }

    // 总量档位: 统一绿色阶, <100M sage, 100M-200M moss, 200M-300M fern,
    // 300M-400M pine, >=400M forest.
    private static func usageTierFollowsTotalThresholds() throws {
        func tier(for total: Int) -> UsageTier {
            UsageHeroViewModel(
                totalTokens: total,
                costText: nil,
                breakdown: [],
                days: [],
                legend: [],
                isLive: false
            ).usageTier
        }
        try expect(tier(for: 0) == .sage, "0 应为 sage")
        try expect(tier(for: 99_999_999) == .sage, "100M-1 应为 sage")
        try expect(tier(for: 100_000_000) == .moss, "100M 应为 moss")
        try expect(tier(for: 199_999_999) == .moss, "200M-1 应为 moss")
        try expect(tier(for: 200_000_000) == .fern, "200M 应为 fern")
        try expect(tier(for: 299_999_999) == .fern, "300M-1 应为 fern")
        try expect(tier(for: 300_000_000) == .pine, "300M 应为 pine")
        try expect(tier(for: 399_999_999) == .pine, "400M-1 应为 pine")
        try expect(tier(for: 400_000_000) == .forest, "400M 应为 forest")
        try expect(tier(for: 900_000_000) == .forest, "900M 应为 forest")
    }

    // 热力图: 连续 7 天块, 末格为今天; level 按当日绝对总量 100M 步进分 0-5 档.
    // 固定时钟 2026-07-30, 数据 07-17..07-30 (14 天) -> 2 块: 07-17..23, 07-24..30.
    private static func usageHeatmapBuildsWeekGrid() throws {
        var totals = Array(repeating: 0, count: 14)
        totals[13] = 450_000_000 // 07-30 今天, >=400M -> level 5
        totals[6] = 250_000_000 // 07-23, 200M-300M -> level 3
        totals[0] = 150_000_000 // 07-17, 100M-200M -> level 2
        totals[1] = 50_000_000 // 07-18, <100M -> level 1
        let agent = makeAgent(
            id: "kimi-code-cli", name: "Kimi Code CLI", dailyTotals: totals
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        let heatmap = vm.usage?.heatmap ?? []
        try expect(heatmap.count == 2, "14 天应覆盖 2 个完整 7 天块: \(heatmap.count)")
        let firstBlock = heatmap[0].cells
        try expect(firstBlock.count == 7, "每块必须 7 格")
        try expect(
            firstBlock.allSatisfy { $0 != nil },
            "连续 7 天块不应有 nil 缺口"
        )
        try expect(
            firstBlock[0]?.date == "2026-07-17",
            "首块首日应为数据首日: \(firstBlock[0]?.date ?? "nil")"
        )
        try expect(
            firstBlock[0]?.level == 2,
            "150M 应为 level 2: \(firstBlock[0]?.level ?? -1)"
        )
        try expect(
            firstBlock[1]?.level == 1,
            "50M 应为 level 1: \(firstBlock[1]?.level ?? -1)"
        )
        try expect(
            firstBlock[6]?.date == "2026-07-23" && firstBlock[6]?.level == 3,
            "首块末日 07-23 应为 level 3: \(firstBlock[6]?.date ?? "nil")"
        )
        let lastBlock = heatmap[1].cells
        try expect(
            lastBlock[0]?.date == "2026-07-24" && lastBlock[0]?.level == 0,
            "末块首日 07-24 无量应为 level 0"
        )
        try expect(
            lastBlock[6]?.date == "2026-07-30",
            "末块末格应为今天: \(lastBlock[6]?.date ?? "nil")"
        )
        try expect(
            lastBlock[6]?.level == 5,
            "450M 应为 level 5: \(lastBlock[6]?.level ?? -1)"
        )
        // 柱状图窗口不受热力图影响, 仍为 14 天.
        try expect(
            vm.usage?.days.count == 14,
            "柱状图应仍为 14 天: \(vm.usage?.days.count ?? -1)"
        )
    }

    /// C223: 今天无 daily 数据时也生成完整 7 天块, 末格为今天 (level 0), 无未来格.
    private static func usageHeatmapEndsTodayWithoutData() throws {
        // 固定时钟 2026-07-30; 数据只到 07-29, 不含今天 -> 1 块 07-24..07-30.
        let daily = ["2026-07-27": 50_000_000, "2026-07-28": 0, "2026-07-29": 150_000_000]
            .sorted { $0.key < $1.key }
            .map { AgentDailyUsage(date: $0.key, input: $0.value, output: 0, total: $0.value) }
        let agent = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            dailyEntries: daily
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])
        let vm = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses)
        let heatmap = vm.usage?.heatmap ?? []
        try expect(heatmap.count == 1, "4 天数据应补齐为 1 个完整 7 天块: \(heatmap.count)")
        let cells = heatmap[0].cells
        try expect(
            cells.allSatisfy { $0 != nil },
            "补块后不应有 nil 缺口"
        )
        try expect(
            cells[0]?.date == "2026-07-24",
            "块首应为 07-24 (数据首日前补 3 天): \(cells[0]?.date ?? "nil")"
        )
        try expect(
            cells[6]?.date == "2026-07-30",
            "末格应为今天: \(cells[6]?.date ?? "nil")"
        )
        try expect(
            cells[6]?.total == 0 && cells[6]?.level == 0,
            "今天无数据应为 level 0"
        )
    }

    /// T55 P1: 热力图格子真实聚合每日 input/output/cacheRead/cacheHitRateText 与 dailyModels 费用 (零估算).
    private static func usageHeatmapPopulatesDailyDetailsAndCost() throws {
        let daily = [
            AgentDailyUsage(
                date: "2026-07-29",
                input: 100_000_000, // 展示口径含缓存: 原始输入 10M + cacheRead 80M + cacheCreation 10M
                output: 5_000_000,
                total: 105_000_000,
                cacheRead: 80_000_000,
                cacheCreation: 10_000_000
            ),
            AgentDailyUsage(
                date: "2026-07-30",
                input: 50_000_000, // 无缓存拆分字段, 且无定价明细 -> 命中率与费用均为 nil
                output: 2_000_000,
                total: 52_000_000
            ),
        ]
        let dailyModels = [
            AgentModelDetail(
                date: "2026-07-29",
                model: "deepseek-v4.1-flash",
                input: 10_000_000,
                output: 5_000_000,
                cacheRead: 80_000_000,
                cacheCreation: 10_000_000,
                total: 105_000_000,
                costUsd: 10.0,
                cacheSavingsUsd: 2.0
            ),
            AgentModelDetail(
                date: "2026-07-30",
                model: "unpriced-model",
                input: 50_000_000,
                output: 2_000_000,
                cacheRead: 0,
                cacheCreation: 0,
                total: 52_000_000,
                costUsd: nil,
                cacheSavingsUsd: nil
            ),
        ]
        let agent = AgentUsageItem(
            id: "claude-code",
            name: "Claude Code",
            status: "ok",
            note: nil,
            today: AgentTokenBucket(input: 50_000_000, output: 2_000_000, cacheRead: 0, cacheCreation: 0, total: 52_000_000),
            daily: daily,
            hours: Array(repeating: 0, count: 24),
            todayCostUsd: nil,
            models: nil,
            modelMonths: nil,
            projects: nil,
            dailyModels: dailyModels
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])
        let vm = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses)
        let flat = (vm.usage?.heatmap ?? []).flatMap(\.cells).compactMap { $0 }
        let d29 = try unwrap(flat.first(where: { $0.date == "2026-07-29" }))
        try expect(d29.input == 10_000_000, "07-29 原始输入应扣除缓存读写: \(d29.input)")
        try expect(d29.output == 5_000_000, "07-29 输出应为 5M: \(d29.output)")
        try expect(d29.cacheRead == 80_000_000, "07-29 缓存读取应为 80M: \(d29.cacheRead)")
        try expect(d29.cacheHitRateText == "80%", "07-29 缓存命中率应为 80%: \(d29.cacheHitRateText ?? "nil")")
        try expect(d29.costText == PanelFormat.costText(10.0), "07-29 费用应取真实 dailyModels 聚合: \(d29.costText ?? "nil")")

        let d30 = try unwrap(flat.first(where: { $0.date == "2026-07-30" }))
        try expect(d30.input == 50_000_000, "07-30 缺缓存拆分时输入回退展示输入: \(d30.input)")
        try expect(d30.cacheHitRateText == nil, "07-30 缺缓存拆分时命中率应为 nil")
        try expect(d30.costText == nil, "07-30 未定价时费用应为 nil (不估算)")
    }

    /// C332: 设置页「用量排行」卡统一复用 WorkbenchAnalytics.make(artifact:range:).models，
    /// 验证今日 / 近 7 天 / 近 30 天 / 本月 / 全部历史五档时间切片下的跨源归并、排序与费用口径.
    private static func workbenchSnapshotModelsFollowsTopTimeRanges() throws {
        let daily: [AgentDailyUsage] =
            (20...30).map { day in
                AgentDailyUsage(date: String(format: "2026-06-%02d", day), input: 100, output: 50, total: 150)
            } + (1...30).map { day in
                AgentDailyUsage(date: String(format: "2026-07-%02d", day), input: 100, output: 50, total: 150)
            }
        let dailyModels = [
            AgentModelDetail(date: "2026-06-25", model: "openai/gpt-5", input: 100, output: 50, cacheRead: 0, cacheCreation: 0, total: 150, costUsd: 1.0, cacheSavingsUsd: nil),
            AgentModelDetail(date: "2026-07-05", model: "deepseek/deepseek-v4.1-flash", input: 200, output: 100, cacheRead: 0, cacheCreation: 0, total: 300, costUsd: 2.0, cacheSavingsUsd: nil),
            AgentModelDetail(date: "2026-07-26", model: "cline-pass/deepseek-v4.1-flash", input: 400, output: 100, cacheRead: 0, cacheCreation: 0, total: 500, costUsd: 3.0, cacheSavingsUsd: nil),
            AgentModelDetail(date: "2026-07-30", model: "anthropic/claude-sonnet-4-6", input: 600, output: 200, cacheRead: 0, cacheCreation: 0, total: 800, costUsd: 5.0, cacheSavingsUsd: nil),
        ]
        let monthModels = [
            AgentModelDetail(month: "2026-03", model: "openai/gpt-5", input: 200, output: 100, cacheRead: 0, cacheCreation: 0, total: 300, costUsd: 2.0, cacheSavingsUsd: nil),
            AgentModelDetail(month: "2026-07", model: "deepseek/deepseek-v4.1-flash", input: 200, output: 100, cacheRead: 0, cacheCreation: 0, total: 300, costUsd: 2.0, cacheSavingsUsd: nil),
            AgentModelDetail(month: "2026-07", model: "cline-pass/deepseek-v4.1-flash", input: 400, output: 100, cacheRead: 0, cacheCreation: 0, total: 500, costUsd: 3.0, cacheSavingsUsd: nil),
            AgentModelDetail(month: "2026-07", model: "anthropic/claude-sonnet-4-6", input: 600, output: 200, cacheRead: 0, cacheCreation: 0, total: 800, costUsd: 5.0, cacheSavingsUsd: nil),
        ]
        let agent = AgentUsageItem(
            id: "claude-code",
            name: "Claude Code",
            status: "ok",
            note: nil,
            today: AgentTokenBucket(input: 600, output: 200, cacheRead: 0, cacheCreation: 0, total: 800),
            daily: daily,
            hours: Array(repeating: 0, count: 24),
            todayCostUsd: 5.0,
            models: nil,
            modelMonths: nil,
            projects: nil,
            dailyModels: dailyModels,
            monthModels: monthModels
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])

        let todayModels = WorkbenchAnalytics.make(artifact: artifact, range: .today).models
        try expect(
            todayModels.count == 1 && todayModels[0].canonicalKey == "claude-sonnet-4-6" && todayModels[0].totalTokens == 800 && todayModels[0].estimatedCostUsd == 5.0,
            "今日排行应仅包含 2026-07-30 的 claude-sonnet-4-6"
        )

        let sevenDaysModels = WorkbenchAnalytics.make(artifact: artifact, range: .sevenDays).models
        try expect(
            sevenDaysModels.map(\.canonicalKey) == ["claude-sonnet-4-6", "deepseek-v4.1-flash"]
                && sevenDaysModels[1].totalTokens == 500
                && sevenDaysModels[1].sources.count == 1,
            "近 7 天排行应包含 07-26 deepseek (500) 与 07-30 claude (800)"
        )

        let thisMonthModels = WorkbenchAnalytics.make(artifact: artifact, range: .thisMonth).models
        let deepseekMonth = try unwrap(thisMonthModels.first(where: { $0.canonicalKey == "deepseek-v4.1-flash" }))
        try expect(
            thisMonthModels.count == 2
                && deepseekMonth.totalTokens == 800
                && deepseekMonth.estimatedCostUsd == 5.0
                && deepseekMonth.sources.count == 2,
            "本月排行应跨源合并 07-05 与 07-26 的 deepseek (800 / 2 来源 / $5.0)"
        )

        let allTimeModels = WorkbenchAnalytics.make(artifact: artifact, range: .allTime).models
        try expect(
            allTimeModels.count == 3 && allTimeModels.contains(where: { $0.canonicalKey == "gpt-5" && $0.totalTokens == 300 }),
            "全部历史排行应读取 monthModels 包含 03 月 gpt-5 共 3 款主模型"
        )
    }

    // 按月聚合: 日历月分组, 保留最近 6 个月, 末位为当月;
    // 半年总量含全部被裁月份, 月均按实际覆盖月数平均.
    private static func usageMonthlyAggregatesCalendarMonths() throws {
        func day(_ date: String, _ total: Int) -> AgentDailyUsage {
            AgentDailyUsage(date: date, input: total, output: 0, total: total)
        }
        let agent = AgentUsageItem(
            id: "kimi-code-cli",
            name: "Kimi Code",
            status: "ok",
            note: nil,
            today: AgentTokenBucket(
                input: 0, output: 0, cacheRead: 0, cacheCreation: 0, total: 0
            ),
            daily: [
                day("2026-01-15", 100), // 1月: 超出 6 个月上限, 应被裁
                day("2026-02-10", 2_000_000),
                day("2026-03-05", 1_500_000),
                day("2026-04-20", 1_000_000),
                day("2026-05-01", 500_000),
                day("2026-06-30", 2_500_000),
                day("2026-07-30", 3_000_000),
            ],
            hours: Array(repeating: 0, count: 24),
            todayCostUsd: nil,
            models: nil,
            modelMonths: nil,
            projects: nil
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        let monthly = vm.usage?.monthly ?? []
        try expect(monthly.count == 6, "应保留最近 6 个月: \(monthly.count)")
        try expect(
            monthly.first?.label == "2月",
            "首月应为 2月 (1月被裁): \(monthly.first?.label ?? "")"
        )
        try expect(
            monthly.first?.isCurrent == false,
            "首月不应为当月"
        )
        try expect(monthly.last?.label == "7月", "末月应为 7月")
        try expect(monthly.last?.isCurrent == true, "末月应为当月")
        try expect(
            monthly.last?.totalText == "3M",
            "7月总量: \(monthly.last?.totalText ?? "")"
        )
        // 半年总量 = 全部 daily 之和 (含被裁的 1月 100): 10,500,100 -> "10.5M".
        try expect(
            vm.usage?.halfYear?.totalText == "10.5M",
            "半年总量: \(vm.usage?.halfYear?.totalText ?? "")"
        )
        // 月均 = 10,500,100 / 6 = 1,750,016 -> "1.8M".
        try expect(
            vm.usage?.halfYear?.averageText == "1.8M",
            "月均: \(vm.usage?.halfYear?.averageText ?? "")"
        )

        // 无数据: monthly 为空, halfYear 为 nil.
        let empty = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: []),
            moduleStatuses: readyStatuses
        )
        try expect(
            empty.usage?.monthly.isEmpty == true,
            "无数据 monthly 应为空"
        )
        try expect(empty.usage?.halfYear == nil, "无数据 halfYear 应为 nil")
    }

    // LIVE 由 generatedAt 新鲜度决定, 超过阈值或解析失败均为 false.
    private static func liveStateFollowsFreshnessThreshold() throws {
        let agent = makeAgent(id: "kimi-code-cli", name: "Kimi Code CLI")
        let stale = makeAgentUsageArtifact(
            agents: [agent],
            services: [],
            generatedAt: "2026-07-30T12:00:00+00:00" // 2 小时前
        )
        let vm = makeMapper().make(
            agentUsage: stale,
            moduleStatuses: readyStatuses
        )
        try expect(vm.usage?.isLive == false, "过期 artifact 不应 LIVE")

        let badDate = makeAgentUsageArtifact(
            agents: [agent],
            services: [],
            generatedAt: "not-a-date"
        )
        let vm2 = makeMapper().make(
            agentUsage: badDate,
            moduleStatuses: readyStatuses
        )
        try expect(vm2.usage?.isLive == false, "无法解析的 generatedAt 不应 LIVE")
    }

    // 14 日堆叠柱状图: 每日总量 + 按 agent 分段, 颜色稳定.
    private static func chartBuilds14DaysWithStableSegments() throws {
        let cli = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            dailyTotals: Array(repeating: 1000, count: 14)
        )
        let claude = makeAgent(
            id: "claude-code",
            name: "Claude Code",
            dailyTotals: [0, 0, 0, 0, 0, 0, 0, 500, 0, 0, 0, 0, 0, 500]
        )
        let artifact = makeAgentUsageArtifact(agents: [cli, claude], services: [])
        let usage = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        ).usage
        let days = usage?.days ?? []
        try expect(days.count == 14, "柱状图应为 14 天: \(days.count)")
        try expect(days.last?.date == dayList.last, "最后一天应为今天")
        try expect(days.last?.total == 1500, "每日总量错误")
        try expect(days.last?.totalText == "1.5K", "柱顶标注错误: \(days.last?.totalText ?? "")")
        let lastSegments = days.last?.segments ?? []
        try expect(lastSegments.count == 2, "有量的 agent 各占一段")
        try expect(lastSegments[0].agentID == "kimi-code-cli", "分段顺序应与 artifact 一致")
        try expect(lastSegments[0].color == .blue, "Kimi Code CLI 应为蓝色")
        try expect(lastSegments[1].color == .coral, "Claude 应为珊瑚暖色")
        try expect(days[7].segments.count == 2, "中间日两段")
        try expect(days[0].segments.count == 1, "无量的 agent 不占段")
    }

    // 图例只包含 14 日窗口内有量的 agent.
    private static func legendOnlyIncludesActiveAgents() throws {
        let active = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            dailyTotals: Array(repeating: 100, count: 14)
        )
        let idle = makeAgent(id: "codex", name: "Codex CLI")
        let artifact = makeAgentUsageArtifact(agents: [active, idle], services: [])
        let usage = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        ).usage
        let legend = usage?.legend ?? []
        try expect(legend.count == 1, "无量 agent 不进图例: \(legend)")
        try expect(legend[0].name == "Kimi Code CLI", "图例名称错误")
        try expect(legend[0].color.hex == "#0a84ff", "图例颜色错误")
    }

    // 逐小时卡: 过滤无量 not_found, 24 点折线, 今日总量.
    private static func hourlyRowsFilterAndShape() throws {
        var hours = Array(repeating: 0, count: 24)
        hours[9] = 5000
        let cli = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            today: makeBucket(input: 9000, output: 1000),
            hours: hours,
            models: ["kimi-k2": 9000]
        )
        let missing = makeAgent(
            id: "claude-code",
            name: "Claude Code",
            status: "not_found",
            note: "未发现会话记录"
        )
        let artifact = makeAgentUsageArtifact(agents: [cli, missing], services: [])
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        let rows = vm.hourly?.rows ?? []
        try expect(rows.count == 1, "无量的 not_found agent 应被过滤: \(rows.map(\.agentID))")
        try expect(rows[0].points.count == 24, "折线应为 24 点")
        try expect(rows[0].points[9] == 5000, "折线数据错位")
        try expect(rows[0].todayTotal == 10000, "今日总量错误")
        try expect(rows[0].todayTotalText == "10K", "今日总量文案错误")
        try expect(rows[0].name == "Kimi Code", "展示名应简化: \(rows[0].name)")
        try expect(rows[0].isExpandable == true, "有模型明细应可展开")
        try expect(
            vm.diagnostics.contains(.agentIssue(
                agentID: "claude-code",
                status: "not_found",
                note: "未发现会话记录"
            )),
            "缺少 agentIssue 诊断"
        )
    }

    // T26: history = 来源消失但自有台账有历史量, 数据有效, 不得产出 agentIssue 诊断.
    private static func historyStatusIsNotAnAgentIssue() throws {
        let historical = makeAgent(
            id: "claude-code",
            name: "Claude Code",
            status: "history",
            note: "本机未发现会话来源, 显示已保存的历史用量",
            dailyTotals: Array(repeating: 100, count: 14)
        )
        let artifact = makeAgentUsageArtifact(agents: [historical], services: [])
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        let hasIssue = vm.diagnostics.contains { diagnostic in
            if case .agentIssue(let agentID, _, _) = diagnostic {
                return agentID == "claude-code"
            }
            return false
        }
        try expect(!hasIssue, "history 状态不得产出 agentIssue 诊断")
        try expect(
            (vm.usage?.legend.count ?? 0) == 1,
            "有历史量的 agent 应出现在用量图例"
        )
    }

    // 逐小时卡: 柱状图下方只显示今日有量的 agent; ok 但今日无量 (含窗口内有历史量) 也不显示.
    private static func hourlyRowsHideAgentsWithoutUsage() throws {
        let idle = makeAgent(id: "grok", name: "Grok") // ok 但今日与 14 日均无量
        let earlier = makeAgent(
            id: "codex",
            name: "Codex",
            dailyTotals: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 800, 0] // 窗口内有量, 今日为 0
        )
        let active = makeAgent(
            id: "zcode",
            name: "ZCode",
            today: makeBucket(input: 900, output: 100)
        )
        let artifact = makeAgentUsageArtifact(agents: [idle, earlier, active], services: [])
        let rows = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        ).hourly?.rows ?? []
        let ids = rows.map(\.agentID)
        try expect(ids == ["zcode"], "柱状图下方只应显示今日有量的 agent: \(ids)")
    }

    // 逐小时卡: 行按今日用量从高到低排序.
    private static func hourlyRowsSortByTodayTotalDesc() throws {
        let low = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            today: makeBucket(input: 9000, output: 1000)
        )
        let high = makeAgent(
            id: "codex-cli",
            name: "Codex CLI",
            today: makeBucket(input: 50000, output: 5000)
        )
        let artifact = makeAgentUsageArtifact(agents: [low, high], services: [])
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        let ids = vm.hourly?.rows.map(\.agentID) ?? []
        try expect(ids == ["codex-cli", "kimi-code-cli"], "行应按今日用量降序: \(ids)")
    }

    // C334: 模型最多 10 种且不追加「其他」行; 项目保留向后兼容的 Top 3 + 其他补差.
    private static func hourlyDetailAggregatesTopAndOther() throws {
        let agent = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            today: makeBucket(input: 90000, output: 8000),
            models: ["kimi-k2": 70500, "kimi-k1.5": 20600, "m3": 5000, "m4": 1900],
            projects: [
                AgentProjectUsage(name: "Bruce", total: 56800),
                AgentProjectUsage(name: "app_project", total: 30400),
            ]
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])
        let row = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        ).hourly?.rows.first
        let models = row?.models ?? []
        try expect(models.count == 4, "4 种模型应完整保留且不合并为其他: \(models.map(\.name))")
        try expect(models[0].name == "kimi-k2" && models[0].total == 70500, "模型排序错误")
        try expect(models.last?.name == "m4" && models.last?.total == 1900, "第 4 模型应保持原名 m4")
        try expect(!models.contains(where: { $0.name == "其他" }), "C334: 模型列表不得追加其他行")
        try expect(abs(models[0].share - 70500.0 / 98000.0) < 0.0001, "模型份额错误")
        try expect(models[0].speedText == "—", "无速率样本时应显示占位符 —")
        let projects = row?.projects ?? []
        try expect(projects.count == 3, "项目 Top 2 + 其他: \(projects.map(\.name))")
        try expect(projects.last?.name == "其他" && projects.last?.total == 10800, "项目其他补差错误")
        let noDetail = makeAgent(id: "codex", name: "Codex CLI", today: makeBucket(input: 100))
        let row2 = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [noDetail], services: []),
            moduleStatuses: readyStatuses
        ).hourly?.rows.first
        try expect(row2?.isExpandable == false, "无明细不应可展开")
    }

    // 重置时间文案: 当天 HH:mm, 跨天 N 天后, 过期与空值.
    private static func resetTextVariants() throws {
        let service = makeService(
            id: "kimi",
            name: "Kimi",
            windows: [
                makeWindow(
                    label: "5小时窗口",
                    usedPercent: 68,
                    resetsAt: .integer(Int(fixedNow.timeIntervalSince1970) + 3600)
                ),
                makeWindow(
                    label: "每周窗口",
                    usedPercent: 39,
                    resetsAt: .integer(Int(fixedNow.timeIntervalSince1970) + 3 * 86400)
                ),
                makeWindow(
                    label: "每月窗口",
                    usedPercent: 52,
                    resetsAt: .integer(Int(fixedNow.timeIntervalSince1970) - 100)
                ),
                makeWindow(label: "赠送额度", usedPercent: 81),
            ]
        )
        let vm = try subscriptionSections(services: [service])
        let texts = vm[0].windows.map(\.resetText)
        try expect(texts[0] == "15:00", "当天应显示时刻: \(texts[0])")
        try expect(texts[1] == "3 天后", "跨天应显示天数: \(texts[1])")
        try expect(texts[2] == "刷新中", "过期应显示刷新中 (窗口已重置, 刷新在途): \(texts[2])")
        try expect(texts[3] == "", "无 resetsAt 应为空串")
    }

    // 防御: 非正 epoch (如火山未开始窗口的 ResetTimestamp=-1) 不得解析成 1970 误判「已到期」.
    private static func negativeResetEpochYieldsEmptyResetText() throws {
        let service = makeService(
            id: "volcengine",
            name: "火山引擎（Coding Plan）",
            windows: [
                makeWindow(label: "5小时窗口", usedPercent: 0, resetsAt: .integer(-1)),
                makeWindow(label: "每周窗口", usedPercent: 10, resetsAt: .double(0)),
            ]
        )
        let vm = try subscriptionSectionsWithDiagnostics(services: [service])
        try expect(vm.sections[0].name == "火山引擎", "Coding Plan 后缀应剥离: \(vm.sections[0].name)")
        let texts = vm.sections[0].windows.map(\.resetText)
        try expect(texts == ["", ""], "resetsAt 非正数应为空串: \(texts)")
        let dropped = vm.diagnostics.filter {
            if case .windowDropped = $0 { return true }
            return false
        }
        try expect(dropped.isEmpty, "resetsAt 非正数不应产生诊断: \(vm.diagnostics)")
    }

    // K 格式化与余额格式化边界.
    private static func tokenAndBalanceFormatting() throws {
        try expect(PanelFormat.tokenCount(0) == "0", "0 格式化错误")
        try expect(PanelFormat.tokenCount(900) == "900", "百位格式化错误")
        try expect(PanelFormat.tokenCount(9000) == "9K", "整 K 格式化错误")
        try expect(PanelFormat.tokenCount(70500) == "70.5K", "小数 K 格式化错误")
        try expect(PanelFormat.tokenCount(1_200_000) == "1.2M", "M 格式化错误")
        try expect(PanelFormat.balanceText(38.2, currency: "CNY") == "¥ 38.20", "CNY 格式化错误")
        try expect(PanelFormat.balanceText(5, currency: "USD") == "$ 5.00", "USD 格式化错误")
        try expect(PanelFormat.compactBalanceText(1.86, currency: "USD") == "$1.86", "紧凑 USD 格式化错误")
        try expect(PanelFormat.compactBalanceText(58.14, currency: "USD") == "$58.14", "紧凑 USD 小数错误")
        try expect(PanelFormat.compactBalanceText(5, currency: "CNY") == "¥5.00", "紧凑 CNY 格式化错误")
        try expect(PanelFormat.costText(0.4) == "≈ ¥2.88", "成本两位下限错误")
        try expect(PanelFormat.costText(0.375) == "≈ ¥2.70", "成本小数裁剪错误")
    }

    // 成本按 cnyPerUsd (7.2) 从 USD 换算为 CNY.
    private static func costTextConvertsUsdToCny() throws {
        try expect(PanelFormat.costText(1.0) == "≈ ¥7.20", "1 USD 应换算为 ¥7.20")
        try expect(PanelFormat.costText(2.5) == "≈ ¥18.00", "2.5 USD 应换算为 ¥18.00")
        try expect(PanelFormat.costText(0.05) == "≈ ¥0.36", "0.05 USD 应换算为 ¥0.36")
    }

    // 已知 agent 固定配色 + 未知 id 稳定落在调色板; Claude/Grok 必须互不重合.
    private static func unknownAgentColorIsStable() throws {
        let first = PanelAgentColor.resolve(agentID: "some-future-agent")
        let second = PanelAgentColor.resolve(agentID: "some-future-agent")
        try expect(first == second, "同一 id 颜色必须稳定")
        try expect(PanelAgentColor.allCases.contains(first), "必须落在调色板内")
        try expect(PanelAgentColor.resolve(agentID: "kimi-work") == .cyan, "Kimi Work 配色错误")
        try expect(PanelAgentColor.resolve(agentID: "kimi-code-cli") == .blue, "Kimi Code CLI 配色错误")
        try expect(PanelAgentColor.resolve(agentID: "grok") == .indigo, "Grok 配色错误")
        try expect(PanelAgentColor.resolve(agentID: "codex") == .purple, "Codex 配色错误")
        try expect(PanelAgentColor.resolve(agentID: "claude-code") == .coral, "Claude 配色错误")
        try expect(
            PanelAgentColor.resolve(agentID: "claude-code")
                != PanelAgentColor.resolve(agentID: "grok"),
            "Claude 与 Grok 不得共用同一色"
        )
        try expect(PanelAgentColor.resolve(agentID: "pi") == .rose, "Pi 应为显式 rose 色")
        try expect(PanelAgentColor.resolve(agentID: "zcode") == .mint, "ZCode 应为显式 mint 色")
        try expect(PanelAgentColor.resolve(agentID: "opencode") == .green, "OpenCode 应为显式 green 色")
        try expect(PanelAgentColor.resolve(agentID: "codebuddy") == .orange, "CodeBuddy 应为显式 orange 色")
        try expect(PanelAgentColor.resolve(agentID: "dsh") == .azure, "DSH 应为显式 azure 色")
        try expect(PanelAgentColor.azure.hex == "#4d6bfe", "DSH 系列色应为 DeepSeek 官方蓝 #4d6bfe")
        let knownIDs = [
            "kimi-work", "kimi-code-cli", "grok", "codex",
            "claude-code", "pi", "zcode", "opencode", "codebuddy", "dsh",
        ]
        let knownColors = knownIDs.map { PanelAgentColor.resolve(agentID: $0) }
        try expect(
            Set(knownColors).count == knownIDs.count,
            "已知 agent 配色必须互不重复: \(zip(knownIDs, knownColors.map(\.rawValue)))"
        )
        for id in ["kimi-work", "kimi-code-cli", "grok", "codex", "claude-code", "zcode"] {
            try expect(
                PanelAgentColor.resolve(agentID: id) != .rose,
                "Pi 与 \(id) 不得共用同一色"
            )
        }
    }

    // 空 agents / 全缺失全部产生可诊断状态.
    private static func emptyArtifactsProduceDiagnostics() throws {
        let emptyUsage = makeAgentUsageArtifact(agents: [], services: [])
        let vm = makeMapper().make(
            agentUsage: emptyUsage,
            moduleStatuses: readyStatuses
        )
        try expect(vm.diagnostics.contains(.emptyUsageAgents), "空 agents 应有诊断")
        try expect(vm.usage != nil, "空 agents 仍渲染用量卡骨架")
        try expect(vm.usage?.days.isEmpty == true, "空 agents 无日期轴")
        try expect(vm.subscription == nil, "无 provider 时订阅卡为 nil")
    }

    // MARK: - 辅助


    private static func subscriptionSections(
        services: [AgentServiceItem]
    ) throws -> [SubscriptionProviderSection] {
        try subscriptionSectionsWithDiagnostics(services: services).sections
    }

    private static func subscriptionSectionsWithDiagnostics(
        services: [AgentServiceItem]
    ) throws -> (sections: [SubscriptionProviderSection], diagnostics: [PanelDiagnostic]) {
        let artifact = makeAgentUsageArtifact(agents: [], services: services)
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses
        )
        guard let subscription = vm.subscription else {
            throw PanelTestFailure.expectation("订阅卡意外为 nil, diagnostics: \(vm.diagnostics)")
        }
        return (subscription.sections, vm.diagnostics)
    }

    // 订阅卡右上角展示 artifact generatedAt 的本地 HH:mm.
    private static func subscriptionUpdatedTextFormatsGeneratedAt() throws {
        let service = makeService(
            id: "kimi",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service]),
            moduleStatuses: readyStatuses
        )
        try expect(vm.subscription?.updatedText == "最后更新 13:50", "更新时间文本错误: \(vm.subscription?.updatedText ?? "nil")")
    }

    // generatedAt 无法解析时不渲染更新时间.
    private static func subscriptionUpdatedTextNilForBadDate() throws {
        let service = makeService(
            id: "kimi",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service], generatedAt: "not-a-date"),
            moduleStatuses: readyStatuses
        )
        try expect(vm.subscription?.updatedText == nil, "坏日期不应渲染更新时间")
    }

    // 12.1.11: 额度 100% 不进入 authRequired, 正常渲染窗口与重置时间.
    private static func quota100PercentRendersNormally() throws {        let service = makeService(
            id: "codex_acc-1",
            name: "Codex · user",
            status: "ok",
            kind: "windows",
            windows: [
                makeWindow(
                    label: "5小时窗口",
                    usedPercent: 100,
                    windowMinutes: 300,
                    resetsAt: .string("2026-07-30T16:00:00+00:00")
                ),
            ],
            app: "codex",
            plan: "team"
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service]),
            moduleStatuses: readyStatuses
        )
        let section = vm.subscription?.sections.first
        try expect(section?.status == "ok", "100% 额度不应改变认证状态: \(section?.status ?? "nil")")
        let window = section?.windows.first
        try expect(window?.usedPercent == 100, "100% 窗口应保留")
        try expect(window?.percentText == "100%", "百分比文案错误")
        try expect(window?.resetText == "16:00", "重置时间错误: \(window?.resetText ?? "nil")")
        let issues = vm.diagnostics.filter {
            if case .serviceIssue = $0 { return true }
            return false
        }
        try expect(issues.isEmpty, "100% 额度不应产生 serviceIssue 诊断: \(vm.diagnostics)")
    }

    private static func googleOneInactiveShowsHistoryWithoutWarning() throws {
        let idle = makeService(
            id: "google_one_old", name: "Google One AI · old", status: "empty", kind: "windows",
            windows: [makeWindow(label: "每周", usedPercent: 98, windowMinutes: 10080)],
            app: "google-one", isCurrent: false, capturedAt: "2026-07-30T13:50:00Z", freshness: "stale"
        )
        for failed in [false, true] {
            let active = makeService(
                id: "google_one_current", name: "Google One AI · current", status: failed ? "error" : "ok",
                kind: "windows", app: "google-one", isCurrent: true, failureKind: failed ? "credential" : nil
            )
            let vm = makeMapper().make(
                agentUsage: makeAgentUsageArtifact(agents: [], services: [idle, active]),
                moduleStatuses: readyStatuses
            )
            guard let section = vm.subscription?.sections.first, let account = section.accounts.first else {
                throw PanelTestFailure.expectation("未激活账号必须留在看板中")
            }
            try expect(section.status == active.status && (section.failureIssue != nil) == failed,
                       "未激活不能导致全组告警，也不能掩盖当前账号错误")
            try expect(account.lastSuccessText == "上次成功 13:50" && account.windows.first?.usedPercent == 98,
                       "应展示同账号历史额度和时间")
            try expect(!SubscriptionCardPolicy.accountIDsShowingReason(in: section).contains(account.id),
                       "非活跃账号不应提示重新导入")
        }
    }

    // 13.1.2: freshness=stale 的 Codex 账号显示"上次成功 HH:mm" (保留的旧
    // capturedAt); freshness=fresh 不显示.
    private static func codexErrorShowsLastSuccessTime() throws {
        let service = makeService(
            id: "codex_acc-1",
            name: "Codex · user",
            status: "error",
            kind: "windows",
            windows: [],
            app: "codex",
            note: "额度查询暂时失败, 请稍后重试",
            capturedAt: "2026-07-30T13:50:00+00:00",
            freshness: "stale",
            failureKind: "network"
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service]),
            moduleStatuses: readyStatuses
        )
        let account = vm.subscription?.sections.first?.accounts.first
        try expect(
            account?.lastSuccessText == "上次成功 13:50",
            "stale 状态应显示上次成功时间, got \(account?.lastSuccessText ?? "nil")"
        )

        // fresh 状态不显示
        let okService = makeService(
            id: "codex_acc-2",
            name: "Codex · other",
            status: "ok",
            kind: "windows",
            windows: [],
            app: "codex",
            capturedAt: "2026-07-30T13:50:00+00:00",
            freshness: "fresh"
        )
        let okVM = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [okService]),
            moduleStatuses: readyStatuses
        )
        let okAccount = okVM.subscription?.sections.first?.accounts.first
        try expect(
            okAccount?.lastSuccessText == nil,
            "fresh 状态不应显示上次成功时间"
        )
    }

    // freshness=stale 且有 capturedAt 时显示"上次成功 HH:mm".
    private static func codexFreshnessStaleShowsLastSuccess() throws {
        let service = makeService(
            id: "codex_acc-1",
            name: "Codex · user",
            status: "error",
            kind: "windows",
            windows: [],
            app: "codex",
            note: "额度查询暂时失败, 请稍后重试",
            capturedAt: "2026-07-30T13:50:00+00:00",
            freshness: "stale",
            failureKind: "network"
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service]),
            moduleStatuses: readyStatuses
        )
        let account = vm.subscription?.sections.first?.accounts.first
        try expect(
            account?.lastSuccessText == "上次成功 13:50",
            "stale + capturedAt 应显示上次成功时间: \(account?.lastSuccessText ?? "nil")"
        )
    }

    // freshness=unavailable 不显示"上次成功", 即使 capturedAt 存在也不显示.
    private static func codexFreshnessUnavailableHidesLastSuccess() throws {
        let service = makeService(
            id: "codex_acc-1",
            name: "Codex · user",
            status: "error",
            kind: "windows",
            windows: [],
            app: "codex",
            note: "额度查询暂时失败, 请稍后重试",
            capturedAt: "2026-07-30T13:50:00+00:00",
            freshness: "unavailable",
            failureKind: "network"
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service]),
            moduleStatuses: readyStatuses
        )
        let account = vm.subscription?.sections.first?.accounts.first
        try expect(
            account?.lastSuccessText == nil,
            "unavailable 不应显示上次成功时间: \(account?.lastSuccessText ?? "nil")"
        )
    }

    // C224: 单账号段 (窗口型与纯余额型) 沿用旧快照时 section 级携带上次成功时间;
    // fresh 为 nil; 多账号段 section 级为 nil, 由账号子卡各自携带.
    private static func singleAccountStaleSectionCarriesLastSuccess() throws {
        let staleWindowService = makeService(
            id: "kimi",
            name: "Kimi",
            status: "ok",
            kind: "windows",
            windows: [makeWindow(label: "每周", usedPercent: 40, windowMinutes: 10080)],
            capturedAt: "2026-07-30T12:05:00+00:00",
            freshness: "stale"
        )
        let staleBalanceService = makeService(
            id: "deepseek",
            name: "DeepSeek",
            status: "error",
            kind: "balance",
            balance: 38.21,
            currency: "CNY",
            capturedAt: "2026-07-30T11:40:00+00:00",
            freshness: "stale"
        )
        let freshService = makeService(
            id: "volcengine",
            name: "火山引擎",
            status: "ok",
            kind: "windows",
            windows: [makeWindow(label: "每月", usedPercent: 20, windowMinutes: 43200)],
            capturedAt: "2026-07-30T13:50:00+00:00",
            freshness: "fresh"
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(
                agents: [],
                services: [staleWindowService, staleBalanceService, freshService]
            ),
            moduleStatuses: readyStatuses
        )
        let sections = vm.subscription?.sections ?? []
        func section(_ id: String) -> SubscriptionProviderSection? {
            sections.first { $0.id == id }
        }
        try expect(
            section("kimi")?.lastSuccessText == "上次成功 12:05",
            "单账号窗口型 stale 段应携带上次成功时间: \(section("kimi")?.lastSuccessText ?? "nil")"
        )
        try expect(
            section("deepseek")?.lastSuccessText == "上次成功 11:40",
            "单账号纯余额型 stale 段应携带上次成功时间: \(section("deepseek")?.lastSuccessText ?? "nil")"
        )
        try expect(
            section("volcengine")?.lastSuccessText == nil,
            "fresh 单账号段不应携带上次成功时间"
        )

        let multi = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [
                makeService(
                    id: "codex_a",
                    name: "Codex · a",
                    status: "error",
                    kind: "windows",
                    app: "codex",
                    capturedAt: "2026-07-30T12:05:00+00:00",
                    freshness: "stale"
                ),
                makeService(
                    id: "codex_b",
                    name: "Codex · b",
                    status: "ok",
                    kind: "windows",
                    windows: [makeWindow(label: "每周", usedPercent: 10, windowMinutes: 10080)],
                    app: "codex",
                    freshness: "fresh"
                ),
            ]),
            moduleStatuses: readyStatuses
        )
        let group = multi.subscription?.sections.first
        try expect(group?.isMultiAccount == true, "两个 Codex 账号应合并为多账号段")
        try expect(group?.lastSuccessText == nil, "多账号段 section 级不应携带上次成功时间")
        try expect(
            group?.accounts.first?.lastSuccessText == "上次成功 12:05",
            "多账号 stale 账号仍由子卡携带上次成功时间"
        )
        // T49: 真实时间与文案同源, fresh 账号两者都没有.
        try expect(
            group?.accounts.map(\.lastSuccessAt)
                == [ISO8601DateFormatter().date(from: "2026-07-30T12:05:00+00:00"), nil],
            "账号应携带与文案同源的上次成功时间"
        )
    }

    // C225: 余额双槽「订阅状态」与顶部状态灯共用同一张态名/灯色映射, 不直出状态码.
    private static func balanceSlotStatusUsesSharedToneTable() throws {
        let cases: [(status: String, label: String, tone: DashboardStatusTone)] = [
            ("ok", "正常", .ok),
            ("error", "失败", .error),
            ("partial", "部分失败", .warn),
            ("stale", "数据过期", .warn),
            ("authRequired", "需要授权", .warn),
            ("empty", "暂无数据", .neutral),
        ]
        for item in cases {
            let label = DashboardStatusToneResolver.statusLabel(for: item.status)
            let tone = DashboardStatusToneResolver.sectionTone(for: item.status)
            try expect(label == item.label, "\(item.status) 态名应为 \(item.label): \(label)")
            try expect(tone == item.tone, "\(item.status) 灯色应为 \(item.tone): \(tone)")
        }
    }

    // 账号行名称只删除开头固定前缀 "Codex · ", 不用 replacingOccurrences 全局替换.
    // 账号名内部包含 "Codex · " 时不应被误改.
    private static func codexDisplayNameStripsPrefixOnly() throws {
        let service = makeService(
            id: "codex_acc-1",
            name: "Codex · Codex · sivan",
            status: "ok",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 42, windowMinutes: 300)],
            app: "codex",
            plan: "plus"
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service]),
            moduleStatuses: readyStatuses
        )
        let account = vm.subscription?.sections.first?.accounts.first
        try expect(
            account?.name == "Codex · sivan",
            "只应删开头前缀, 保留内部: \(account?.name ?? "nil")"
        )
    }

    // status=empty (瞬时故障未取到数据) 不是未授权占位, 必须保留段和 note.
    private static func subscriptionEmptyStatusStillRenders() throws {        let service = makeService(
            id: "kimi",
            name: "Kimi",
            status: "empty",
            note: "未取到额度数据"
        )
        let vm = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [service]),
            moduleStatuses: readyStatuses
        )
        let section = vm.subscription?.sections.first
        try expect(section?.id == "kimi", "empty 段应保留: \(vm.subscription?.sections.map(\.id) ?? [])")
        try expect(section?.note == "未取到额度数据", "empty 段 note 错误: \(section?.note ?? "nil")")
        let issues = vm.diagnostics.filter {
            if case .serviceIssue = $0 { return true }
            return false
        }
        try expect(issues.count == 1, "empty 应留一条 serviceIssue 诊断: \(vm.diagnostics)")
    }

    // 用户自定义 provider 顺序优先于默认的"余额沉底"排序.
    private static func providerOrderOverridesDefaultSort() throws {
        let deepseek = makeService(
            id: "deepseek",
            name: "DeepSeek",
            kind: "balance",
            balance: 38.21,
            currency: "CNY"
        )
        let kimi = makeService(
            id: "kimi",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let volcengine = makeService(
            id: "volcengine",
            name: "火山引擎",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 50, windowMinutes: 300)]
        )

        // 默认 (无自定义顺序): 余额型沉底 -> [kimi, volcengine, deepseek]
        let defaultVM = try subscriptionSections(services: [deepseek, kimi, volcengine])
        try expect(defaultVM.count == 3, "默认段数量错误: \(defaultVM.count)")
        try expect(defaultVM[0].id == "kimi", "默认 kimi 应在前: \(defaultVM.map(\.id))")
        try expect(defaultVM[2].id == "deepseek", "默认 deepseek 应沉底: \(defaultVM.map(\.id))")

        // 自定义顺序: deepseek 在前, kimi 在后
        let order = ["deepseek", "volcengine", "kimi"]
        let artifact = makeAgentUsageArtifact(agents: [], services: [deepseek, kimi, volcengine])
        let customVM = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses,
            providerOrder: order
        )
        guard let sections = customVM.subscription?.sections else {
            throw PanelTestFailure.expectation("自定义顺序订阅卡意外为 nil")
        }
        try expect(sections.count == 3, "自定义顺序段数量错误: \(sections.count)")
        try expect(sections[0].id == "deepseek", "自定义顺序 deepseek 应在前: \(sections.map(\.id))")
        try expect(sections[1].id == "volcengine", "自定义顺序 volcengine 应居中: \(sections.map(\.id))")
        try expect(sections[2].id == "kimi", "自定义顺序 kimi 应在后: \(sections.map(\.id))")
    }

    // 不在自定义顺序中的 service ID 排在已知 ID 之后, 保持 artifact 顺序.
    private static func providerOrderUnknownIDsGoLast() throws {
        let kimi = makeService(
            id: "kimi",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let unknown = makeService(
            id: "custom-provider",
            name: "Custom",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 50, windowMinutes: 300)]
        )
        let artifact = makeAgentUsageArtifact(agents: [], services: [kimi, unknown])
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses,
            providerOrder: ["kimi"]
        )
        guard let sections = vm.subscription?.sections else {
            throw PanelTestFailure.expectation("订阅卡意外为 nil")
        }
        try expect(sections.count == 2, "段数量错误: \(sections.count)")
        try expect(sections[0].id == "kimi", "已知 ID 应在前: \(sections.map(\.id))")
        try expect(sections[1].id == "custom-provider", "未知 ID 应在后: \(sections.map(\.id))")
    }

    // artifact 中 Kimi 的 service ID 是 "kimi_coding", 用户顺序中用 "kimi";
    // 映射器必须归一化后匹配, 否则 Kimi 不受自定义顺序控制.
    private static func providerOrderNormalizesKimiCodingID() throws {
        let kimi = makeService(
            id: "kimi_coding",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let deepseek = makeService(
            id: "deepseek",
            name: "DeepSeek",
            kind: "balance",
            balance: 38.21,
            currency: "CNY"
        )
        let artifact = makeAgentUsageArtifact(agents: [], services: [kimi, deepseek])
        // 用户顺序: kimi (rawValue) 在前, deepseek 在后
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses,
            providerOrder: ["kimi", "deepseek"]
        )
        guard let sections = vm.subscription?.sections else {
            throw PanelTestFailure.expectation("订阅卡意外为 nil")
        }
        try expect(sections.count == 2, "段数量错误: \(sections.count)")
        try expect(
            sections[0].id == "kimi_coding",
            "kimi_coding 应被 'kimi' 顺序匹配并排在前面: \(sections.map(\.id))"
        )
        try expect(
            sections[1].id == "deepseek",
            "deepseek 应排在后面: \(sections.map(\.id))"
        )
    }
    /// opencode_go service ID 归一为 rawValue "opencodeGo",
    /// 与配置 providerOrder 键一致, 用户调整顺序可正确匹配.
    private static func providerOrderMatchesOpenCodeGoRawValue() throws {
        let go = makeService(
            id: "opencode_go_eada03635c22306a",
            name: "OpenCode · eada0363",
            kind: "windows",
            windows: [makeWindow(label: "每 5 小时", usedPercent: 3, windowMinutes: 300)]
        )
        let kimi = makeService(
            id: "kimi_coding",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let artifact = makeAgentUsageArtifact(agents: [], services: [go, kimi])
        // 配置顺序: opencodeGo 在前 (rawValue 键)
        let vm = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses,
            providerOrder: ["opencodeGo", "kimi"]
        )
        guard let sections = vm.subscription?.sections else {
            throw PanelTestFailure.expectation("订阅卡意外为 nil")
        }
        try expect(sections.count == 2, "段数量错误: \(sections.count)")
        try expect(
            sections[0].id == "opencode_go_eada03635c22306a",
            "opencodeGo 应按 rawValue 顺序排前: \(sections.map(\.id))"
        )
        try expect(
            sections[0].name == "OpenCode",
            "分组名应为 OpenCode: \(sections[0].name)"
        )
    }

    /// T39: grokbot_ 单账号 section 徽章键与自定义排序归一为 "grokBot",
    /// 且列表拖拽重排支持向下与移至末尾.
    private static func grokBotBadgeOrderAndReorderHelperContracts() throws {
        let grokBot = makeService(
            id: "grokbot_f827599c055f9a8a",
            name: "Grok Bot · 账号 1",
            kind: "windows",
            windows: [makeWindow(label: "共享每周用量", usedPercent: 31, windowMinutes: 10080)]
        )
        let kimi = makeService(
            id: "kimi_coding",
            name: "Kimi",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 68, windowMinutes: 300)]
        )
        let artifact = makeAgentUsageArtifact(agents: [], services: [kimi, grokBot])

        let firstVM = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses,
            providerOrder: ["grokBot", "kimi"]
        )
        guard let firstSections = firstVM.subscription?.sections else {
            throw PanelTestFailure.expectation("订阅卡意外为 nil")
        }
        try expect(firstSections.count == 2, "段数量错误: \(firstSections.count)")
        try expect(
            firstSections[0].id == "grokbot_f827599c055f9a8a",
            "grokBot 应按顺序排前: \(firstSections.map(\.id))"
        )
        try expect(
            firstSections[0].badgeProviderID == "grokBot",
            "grokbot_ badgeProviderID 应归一为 grokBot: \(firstSections[0].badgeProviderID)"
        )
        try expect(
            ProviderBrandGlyph.resolvedShapes(for: firstSections[0].badgeProviderID, size: 15) != nil,
            "grokBot 应命中品牌图形"
        )
        try expect(
            ProviderBrandPalette.hex(for: firstSections[0].badgeProviderID) == "#111111",
            "grokBot 品牌色应为 #111111"
        )

        let secondVM = makeMapper().make(
            agentUsage: artifact,
            moduleStatuses: readyStatuses,
            providerOrder: ["kimi", "grokBot"]
        )
        try expect(
            secondVM.subscription?.sections.map(\.id) == ["kimi_coding", "grokbot_f827599c055f9a8a"],
            "kimi 在前时 grokBot 应排第二: \(secondVM.subscription?.sections.map(\.id) ?? [])"
        )

        // 拖拽重排纯规则: 向下移一格 / 拖至末尾 / 向上移 / 同项与未知项空操作.
        let items = ["a", "b", "c"]
        try expect(
            SubscriptionPresentationPolicy.reordered(items, moving: "a", onto: "b") == ["b", "a", "c"],
            "向下移动一格失败"
        )
        try expect(
            SubscriptionPresentationPolicy.reordered(items, moving: "a", onto: "c") == ["b", "c", "a"],
            "向下拖至末尾失败"
        )
        try expect(
            SubscriptionPresentationPolicy.reordered(items, moving: "c", onto: "a") == ["c", "a", "b"],
            "向上移至首位失败"
        )
        try expect(
            SubscriptionPresentationPolicy.reordered(items, moving: "c", onto: "b") == ["a", "c", "b"],
            "向上移动一格失败"
        )
        try expect(
            SubscriptionPresentationPolicy.reordered(items, moving: "a", onto: "a") == items,
            "拖至自身不应变动"
        )
        try expect(
            SubscriptionPresentationPolicy.reordered(items, moving: "x", onto: "a") == items,
            "未知元素不应变动"
        )
    }

    // S5a: SubscriptionPresentationPolicy 纯规则表驱动锁定.
    private static func presentationPolicyTableDrivenRules() throws {        // kimi_coding → kimi 排序键; 其他原样.
        let providerIDCases: [(String, String)] = [
            ("kimi_coding", "kimi"),
            ("kimi", "kimi"),
            ("deepseek", "deepseek"),
            ("volcengine", "volcengine"),
            ("zhipu", "zhipu"),
            ("zhipu_abc12345", "zhipu"),
            ("codex", "codex"),
            ("opencode_go_eada03635c22306a", "opencodeGo"),
            ("opencode_go_acct1", "opencodeGo"),
            ("grokbot_f827599c055f9a8a", "grokBot"),
            ("grok-bot", "grokBot"),
            ("grokbot", "grokBot"),
            ("grok_a1b2", "grok"),
            ("ollama", "ollama"),
            ("ollama_abc123", "ollama"),
        ]
        for (input, expected) in providerIDCases {
            let got = SubscriptionPresentationPolicy.providerID(forServiceID: input)
            try expect(got == expected, "providerID(\(input)) => \(got), expected \(expected)")
        }
        try expect(
            SubscriptionPresentationPolicy.groupDisplayName(providerID: "ollama") == "Ollama",
            "Ollama 分组展示名应由品牌注册表提供"
        )

        // volcengine 显示名剥离 Coding Plan 后缀; 其他保留.
        let displayCases: [(String, String, String)] = [
            ("volcengine", "火山引擎（Coding Plan）", "火山引擎"),
            ("volcengine", "火山引擎", "火山引擎"),
            ("zhipu", "Z.ai", "Z.ai"),
            ("kimi", "Kimi Coding", "Kimi Coding"),
            ("deepseek", "DeepSeek", "DeepSeek"),
        ]
        for (id, name, expected) in displayCases {
            let got = SubscriptionPresentationPolicy.displayName(serviceID: id, serviceName: name)
            try expect(got == expected, "displayName(\(id), \(name)) => \(got)")
        }

        // 加量包未启用隐藏; 其他 extra 保留.
        let extraCases: [(String?, String?)] = [
            ("加量包未启用", nil),
            ("加量包余额 ¥12.00", "加量包余额 ¥12.00"),
            (nil, nil),
            ("其他说明", "其他说明"),
        ]
        for (input, expected) in extraCases {
            let got = SubscriptionPresentationPolicy.extraText(input)
            try expect(
                got == expected,
                "extraText(\(String(describing: input))) => \(String(describing: got))"
            )
        }

        // partial 占位 skip; empty 仍渲染; 有窗口/余额不 skip.
        struct SkipCase {
            let kind: String?
            let hasWindows: Bool
            let hasBalance: Bool
            let status: String
            let skip: Bool
        }
        let skipCases: [SkipCase] = [
            SkipCase(kind: nil, hasWindows: false, hasBalance: false, status: "partial", skip: true),
            SkipCase(kind: nil, hasWindows: false, hasBalance: false, status: "empty", skip: false),
            SkipCase(kind: nil, hasWindows: false, hasBalance: false, status: "error", skip: false),
            SkipCase(kind: "windows", hasWindows: false, hasBalance: false, status: "partial", skip: false),
            SkipCase(kind: nil, hasWindows: true, hasBalance: false, status: "partial", skip: false),
            SkipCase(kind: nil, hasWindows: false, hasBalance: true, status: "partial", skip: false),
        ]
        for c in skipCases {
            let got = SubscriptionPresentationPolicy.shouldSkipPlaceholder(
                kind: c.kind, hasWindows: c.hasWindows, hasBalance: c.hasBalance, status: c.status
            )
            try expect(
                got == c.skip,
                "skip(kind:\(String(describing: c.kind)), win:\(c.hasWindows), bal:\(c.hasBalance), \(c.status)) => \(got)"
            )
        }

        // Codex 账号短名: 只剥开头前缀.
        let nameCases: [(String, String)] = [
            ("Codex · work", "work"),
            ("Codex · Codex · nested", "Codex · nested"),
            ("plain", "plain"),
            ("My Codex · account", "My Codex · account"),
        ]
        for (input, expected) in nameCases {
            let got = SubscriptionPresentationPolicy.codexAccountShortName(from: input)
            try expect(got == expected, "codexShortName(\(input)) => \(got)")
        }

        // Codex 分组最差状态.
        // 空列表沿用原公式 max() ?? 0 → "ok" (生产路径有 isEmpty 守卫不会调用).
        let statusCases: [([String], String)] = [
            (["ok", "ok"], "ok"),
            (["ok", "partial"], "partial"),
            (["ok", "error", "partial"], "error"),
            (["unknown"], "partial"),
            ([], "ok"),
        ]
        for (statuses, expected) in statusCases {
            let got = SubscriptionPresentationPolicy.codexGroupStatus(from: statuses)
            try expect(got == expected, "groupStatus(\(statuses)) => \(got)")
        }

        // C246: failureKind → 人话标题; 未知 / 缺省统一兜底「刷新失败」.
        let failureTitleCases: [(String?, String)] = [
            ("credential", "凭据读取失败"),
            ("storage", "凭据存储异常"),
            ("auth", "凭据失效"),
            ("permission", "权限不足"),
            ("rateLimit", "请求被限流"),
            ("network", "网络异常"),
            ("server", "服务端异常"),
            ("invalidResponse", "数据格式异常"),
            ("tokenUnavailable", "登录已失效"),
            (nil, "刷新失败"),
            ("unknown", "刷新失败"),
        ]
        for (kind, expected) in failureTitleCases {
            let got = SubscriptionPresentationPolicy.failureTitle(for: kind)
            try expect(
                got == expected,
                "failureTitle(\(String(describing: kind))) => \(got), 期望 \(expected)"
            )
        }
        // 半角 / 全角「查询失败」前缀都应剥离, 空原因回落 nil.
        try expect(
            SubscriptionPresentationPolicy.failureDetail(from: "查询失败: HTTP 401") == "HTTP 401",
            "半角前缀应剥离"
        )
        try expect(
            SubscriptionPresentationPolicy.failureDetail(from: "查询失败：HTTP 401") == "HTTP 401",
            "全角前缀应剥离"
        )
        try expect(
            SubscriptionPresentationPolicy.failureDetail(from: "  ") == nil,
            "空白原因应回落 nil"
        )
        try expect(
            SubscriptionPresentationPolicy.failureDetail(from: nil) == nil,
            "nil 原因应回落 nil"
        )

        // Jev 暂时屏蔽规则 (C018)
        try expect(
            SubscriptionPresentationPolicy.isProviderTemporarilyDisabled("jev"),
            "jev 应被暂时屏蔽"
        )
        try expect(
            !SubscriptionPresentationPolicy.isProviderTemporarilyDisabled("deepseek"),
            "deepseek 不应被屏蔽"
        )
        try expect(
            !SubscriptionPresentationPolicy.isProviderTemporarilyDisabled("kimi"),
            "kimi 不应被屏蔽"
        )

        // 移除入口门禁 (C019): 半添加状态 (已添加未配置) 必须可移除,
        // 否则「启用开关随未配置禁用 + 无移除入口」形成死锁态.
        let removalCases: [(isAdded: Bool, isConfigured: Bool, expected: Bool, label: String)] = [
            (true, false, true, "已添加未配置 → 必须可移除 (C019 缺陷场景)"),
            (true, true, true, "已添加已配置 → 可移除"),
            (false, true, true, "未添加而已配置 → 可移除 (防御性清理)"),
            (false, false, false, "未添加未配置 → 不可移除"),
        ]
        for removalCase in removalCases {
            let got = SubscriptionPresentationPolicy.showsProviderRemoval(
                isAdded: removalCase.isAdded,
                isConfigured: removalCase.isConfigured
            )
            try expect(
                got == removalCase.expected,
                "showsProviderRemoval(added:\(removalCase.isAdded), configured:\(removalCase.isConfigured)) => \(got), 期望 \(removalCase.expected) [\(removalCase.label)]"
            )
        }

        // 仪表盘展示门禁 (C020): 仅验证状态 ok 进入订阅段, 其余三态一律不展示.
        let verificationCases: [(SubscriptionVerificationStatus, Bool, String)] = [
            (.ok, true, "已通过验证 → 展示"),
            (.none, false, "未验证 → 不展示"),
            (.failed(reason: "fixture"), false, "验证失败 → 不展示"),
            (.needsRelogin, false, "需重新登录 → 不展示"),
        ]
        for (status, expected, label) in verificationCases {
            let got = SubscriptionPresentationPolicy.isVerifiedForDashboard(status)
            try expect(
                got == expected,
                "isVerifiedForDashboard(\(status)) => \(got), 期望 \(expected) [\(label)]"
            )
        }

        let jevService = makeService(
            id: "jev",
            name: "Jev",
            status: "ok",
            kind: "balance",
            windows: [],
            balance: 10.0,
            currency: "USD"
        )
        let jevVM = makeMapper().make(
            agentUsage: makeAgentUsageArtifact(agents: [], services: [jevService]),
            moduleStatuses: readyStatuses
        )
        try expect(
            jevVM.subscription?.sections.isEmpty ?? true,
            "屏蔽状态下的 jev service 不应生成 subscription section"
        )
    }

    // 单账号 section 名称只显示 provider 名, 不带账号后缀 (无需区分).
    // 多账号分组名由 groupDisplayName 提供.
    private static func singleAccountSectionNameOmitsAccountSuffix() throws {
        let deepseek = makeService(
            id: "deepseek_sk-12345",
            name: "DeepSeek · sk-12345",
            kind: "balance",
            balance: 38.21,
            currency: "CNY"
        )
        let vm = try subscriptionSections(services: [deepseek])
        try expect(vm.count == 1, "单账号应只有 1 段: \(vm.count)")
        try expect(
            vm[0].name == "DeepSeek",
            "单账号不应显示账号名: \(vm[0].name)"
        )
        try expect(
            !vm[0].name.contains("sk-12345"),
            "单账号名称不得含账号 ID: \(vm[0].name)"
        )
        // 徽章取色键必须归一化为 provider rawValue, 否则带后缀的
        // serviceID 会让品牌色全部落空为默认灰 (回归断言).
        try expect(
            vm[0].badgeProviderID == "deepseek",
            "单账号徽章键应归一化为 deepseek: \(vm[0].badgeProviderID)"
        )

        // 多账号: 分组名仍为 provider 名, 账号名在 accounts 子卡内.
        let second = makeService(
            id: "deepseek_sk-67890",
            name: "DeepSeek · sk-67890",
            kind: "balance",
            balance: 10.0,
            currency: "CNY"
        )
        let multi = try subscriptionSections(services: [deepseek, second])
        try expect(multi.count == 1, "多账号应合并为 1 段: \(multi.count)")
        try expect(multi[0].name == "DeepSeek", "多账号分组名应为 DeepSeek: \(multi[0].name)")
        try expect(multi[0].isMultiAccount, "多账号应标记 isMultiAccount")
        try expect(multi[0].accounts.count == 2, "多账号应有 2 个子卡: \(multi[0].accounts.count)")
        try expect(
            multi[0].accounts.map(\.name) == ["sk-12345", "sk-67890"],
            "子卡名应剥离 DeepSeek 前缀: \(multi[0].accounts.map(\.name))"
        )

        // StepFun 国内站与国外站标记规则:
        // 1. 仅有 1 个国际站账号时: 不做标记 (tag == nil, section.name == "StepFun")
        let stepfunGlobalOnly = makeService(
            id: "stepfun_a5c5847a",
            name: "StepFun (国际) · a5c5847a",
            kind: "rateLimit"
        )
        let singleStepfun = try subscriptionSections(services: [stepfunGlobalOnly])
        try expect(singleStepfun.count == 1, "单个 StepFun 国际站账号应为 1 段")
        try expect(singleStepfun[0].name == "StepFun", "单个账号 section 名称应为 StepFun: \(singleStepfun[0].name)")
        try expect(!singleStepfun[0].isMultiAccount, "单个账号不应为多账号")
        try expect(singleStepfun[0].accounts.first?.tag == nil, "单个国际站账号不应做标记")

        // 2. 多个账号 (国内 + 国际): 仅国际站账号在子卡头部标记 "国际", 国内站不做标记
        let stepfunDomestic = makeService(
            id: "stepfun_cfc5d7b3",
            name: "StepFun · cfc5d7b3",
            kind: "rateLimit"
        )
        let multiStepfun = try subscriptionSections(services: [stepfunDomestic, stepfunGlobalOnly])
        try expect(multiStepfun.count == 1, "多账号应合并为 1 段")
        try expect(multiStepfun[0].isMultiAccount, "多账号应标记 isMultiAccount")
        try expect(multiStepfun[0].accounts.count == 2, "应有 2 个子卡")
        let domAccount = multiStepfun[0].accounts.first(where: { $0.id == "stepfun_cfc5d7b3" })
        let globalAccount = multiStepfun[0].accounts.first(where: { $0.id == "stepfun_a5c5847a" })
        try expect(domAccount?.tag == nil, "国内站账号不应做标记")
        try expect(globalAccount?.tag == "国际", "国外站账号旁边应标记 '国际': \(String(describing: globalAccount?.tag))")
    }

    // MARK: - AppVersion

    /// AppVersion: 纯逻辑读取版本; 缺失回落 unknown.
    private static func appVersionReadsBundleAndFallsBack() throws {
        try expect(
            AppVersion.current(raw: "0.3.0") == "0.3.0",
            "应读取注入的短版本字符串"
        )
        try expect(
            AppVersion.current(raw: nil) == "unknown",
            "缺版本应回落 unknown"
        )
        try expect(
            AppVersion.current(raw: "") == "unknown",
            "空字符串应回落 unknown"
        )
        try expect(
            AppVersion.current(raw: 123) == "unknown",
            "非字符串应回落 unknown"
        )
    }

    // MARK: - 模型用量

    /// 模型用量: 三档窗口求和、月卡数据、降序排序与颜色跨周期稳定.
    private static func modelUsageBuildsTiersMonthsAndColors() throws {
        let agentA = makeAgent(
            id: "zcode",
            name: "ZCode",
            modelMonths: [
                "2026-08": ["GLM-5.3": 300, "Kimi K3": 100],
                "2026-07": ["GLM-5.3": 200, "Kimi K3": 250],
                "2026-06": ["GLM-5.3": 50, "Kimi K3": 400],
            ]
        )
        let agentB = makeAgent(
            id: "claude-code",
            name: "Claude Code",
            modelMonths: [
                "2026-08": ["Claude Sonnet": 150],
                "2026-07": ["Claude Sonnet": 120],
            ]
        )
        let artifact = makeAgentUsageArtifact(agents: [agentA, agentB], services: [])
        let vm = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses)
        let models = vm.usage?.models
        try expect(models != nil, "modelMonths 存在时模型区块不应为 nil")

        let tiers = models?.tiers ?? []
        try expect(
            tiers.map(\.label) == ["本月", "3 月", "6 月"],
            "三档窗口标签顺序错误: \(tiers.map(\.label))"
        )
        // 本月 = 2026-08 跨 agent 求和, 降序.
        try expect(
            tiers[0].rows.map(\.name) == ["GLM-5.3", "Claude Sonnet", "Kimi K3"],
            "本月排序应按用量降序: \(tiers[0].rows.map(\.name))"
        )
        try expect(
            tiers[0].rows[0].totalText == PanelFormat.tokenCount(300),
            "本月 GLM 应跨 agent 求和: \(tiers[0].rows[0].totalText)"
        )
        try expect(
            tiers[0].rows[0].pctText == "55%",
            "本月 GLM 份额应约 55%: \(tiers[0].rows[0].pctText)"
        )
        // 3 月 = 6+7+8 月求和.
        let kimi3m = tiers[1].rows.first(where: { $0.name == "Kimi K3" })
        try expect(
            kimi3m?.totalText == PanelFormat.tokenCount(750),
            "3 月窗口应覆盖 6-8 月: \(kimi3m?.totalText ?? "nil")"
        )
        try expect(tiers[2].rows.count == 3, "6 月窗口模型数应一致")

        // 日历月降序 + 同一模型颜色跨周期稳定.
        try expect(
            models?.months.map(\.id) == ["2026-08", "2026-07", "2026-06"],
            "日历月应最新在前: \(models?.months.map(\.id) ?? [])"
        )
        let glmTierColor = tiers[0].rows[0].colorHex
        let glmJuneColor = models?.months.last?.rows.first(where: { $0.name == "GLM-5.3" })?.colorHex
        try expect(
            glmJuneColor == glmTierColor,
            "同一模型颜色应跨周期稳定: \(String(describing: glmJuneColor)) vs \(glmTierColor)"
        )
        // 进度条份额 = 周期内占比.
        let share = tiers[0].rows[0].share
        try expect(
            abs(share - 300.0 / 550.0) < 0.001,
            "进度条份额应为周期内占比: \(share)"
        )
    }

    /// 缺少模型标签的聚合键在模型用量中显示中文占位, 不暴露 unknown.
    private static func modelUsageLabelsUnknownAsUnlabeled() throws {
        let agent = makeAgent(
            id: "antigravity",
            name: "Antigravity",
            modelMonths: ["2026-08": ["unknown": 100, "Orchestrator (Neon)": 50]]
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])
        let models = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses).usage?.models
        let names = models?.tiers.first?.rows.map(\.name) ?? []
        try expect(names.contains("未标注模型"), "unknown 应显示为未标注模型: \(names)")
        try expect(names.contains("Orchestrator (Neon)"), "原始标签应保留: \(names)")
        try expect(!names.contains("unknown"), "不得暴露 unknown: \(names)")
    }

    /// 旧版 artifact (无 modelMonths): 模型区块为 nil, 按月/热力图不受影响.
    private static func modelUsageHiddenWithoutMonthData() throws {
        let agent = makeAgent(
            id: "kimi-code-cli",
            name: "Kimi Code CLI",
            dailyTotals: [100, 200],
            models: ["k3": 300]
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [])
        let vm = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses)
        try expect(vm.usage?.models == nil, "无 modelMonths 时模型区块应为 nil")
        try expect(
            !(vm.usage?.monthly.isEmpty ?? true),
            "按月区块不应受模型数据缺失影响"
        )
    }

    /// Nothing 绿阶系列色: 5 个高频 agent 占满 5 档且稳定, 深浅模式色板互为反转, 未知 agent 也能落档.
    private static func nothingRampStableAndDistinctForTopAgents() throws {
        let top = ["kimi-code-cli", "claude-code", "codex", "zcode", "opencode"]
        let colors = top.map { PanelAgentColor.nothingRampHex(agentID: $0, darkMode: true) }
        try expect(
            Set(colors).count == 5,
            "5 个高频 agent 应占满 5 档绿阶: \(colors)"
        )
        try expect(
            colors == top.map { PanelAgentColor.nothingRampHex(agentID: $0, darkMode: true) },
            "同一 agent 绿阶色应稳定不变"
        )
        try expect(
            Set(colors).isSubset(of: ["#8CCB98", "#5FAF6E", "#4A9E5C", "#35854A", "#2A6B3C"]),
            "深色绿阶色值必须落在定稿 5 档内"
        )
        try expect(
            PanelAgentColor.nothingRampHex(agentID: "kimi-code-cli", darkMode: false) == "#946A08",
            "浅色模式应取杏色阶首档 (C221)"
        )
        let lightColors = top.map { PanelAgentColor.nothingRampHex(agentID: $0, darkMode: false) }
        try expect(
            Set(lightColors).count == 5,
            "浅色 5 个高频 agent 应占满 5 档杏色阶: \(lightColors)"
        )
        try expect(
            Set(lightColors).isSubset(of: ["#946A08", "#B8860B", "#D4A843", "#E3BE6B", "#F0D69A"]),
            "浅色杏色阶色值必须落在定稿 5 档内 (C221)"
        )
        try expect(
            PanelAgentColor.nothingRampHex(agentID: "dsh", darkMode: true) == "#5FAF6E",
            "DSH 固定复用绿阶第 1 档"
        )
        try expect(
            !PanelAgentColor.nothingRampHex(agentID: "unknown-agent", darkMode: true).isEmpty,
            "未知 agent 也应稳定落档"
        )
    }

    // MARK: - 卡片收起态

    /// 收起态方案 A4 较昨日环比: 含正负百分比、持平、↑999%+ 封顶与昨日缺数据省略.
    private static func collapsedSummaryComputesDayDeltaAndCap() throws {
        func summaryFor(today: Int, yesterday: Int) -> UsageCollapsedSummary {
            var totals = Array(repeating: 0, count: 14)
            totals[12] = yesterday
            totals[13] = today
            let artifact = makeAgentUsageArtifact(
                agents: [makeAgent(
                    id: "kimi-code-cli", name: "Kimi Code",
                    today: makeBucket(input: today),
                    dailyTotals: totals
                )],
                services: []
            )
            return makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses).usage!.collapsedSummary
        }

        let up = summaryFor(today: 184, yesterday: 127)
        try expect(up.dayDeltaText == "↑45%" && !up.dayDeltaNegative, "正增长输出 ↑45%")

        let down = summaryFor(today: 64, yesterday: 100)
        try expect(down.dayDeltaText == "↓36%" && down.dayDeltaNegative, "下降输出 ↓36% 且标记 negative")

        let flat = summaryFor(today: 500, yesterday: 500)
        try expect(flat.dayDeltaText == "持平" && !flat.dayDeltaNegative, "持平不标 negative")

        let capped = summaryFor(today: 2_500, yesterday: 100)
        try expect(capped.dayDeltaText == "↑999%+" && !capped.dayDeltaNegative, "超出 999% 上封顶")

        let missingYesterday = summaryFor(today: 500, yesterday: 0)
        try expect(missingYesterday.dayDeltaText == nil && !missingYesterday.dayDeltaNegative, "昨日为 0 不算环比")

        let missingToday = summaryFor(today: 0, yesterday: 500)
        try expect(missingToday.dayDeltaText == nil && !missingToday.dayDeltaNegative, "今日为 0 不算环比")
    }

    /// 缓存省费仅合计今日 dailyModels 中的 cacheSavingsUsd; 跨日 / 零值 / 次分极小值均不输出.
    private static func collapsedSummarySumsTodayDailyModelSavingsOnly() throws {
        let todayKey = dayList[13]
        let yesterdayKey = dayList[12]
        let artifact = makeAgentUsageArtifact(
            agents: [
                makeAgent(
                    id: "claude-code", name: "Claude Code",
                    today: makeBucket(input: 100, cacheRead: 100),
                    dailyModels: [
                        AgentModelDetail(
                            date: todayKey, month: nil, hour: nil, model: "claude-sonnet",
                            input: 100, output: 0, cacheRead: 100, cacheCreation: 0,
                            total: 200, costUsd: 1.0, cacheSavingsUsd: 0.25
                        ),
                        AgentModelDetail(
                            date: yesterdayKey, month: nil, hour: nil, model: "claude-sonnet",
                            input: 100, output: 0, cacheRead: 100, cacheCreation: 0,
                            total: 200, costUsd: 2.0, cacheSavingsUsd: 5.0
                        ),
                    ]
                ),
                makeAgent(
                    id: "codex", name: "Codex",
                    today: makeBucket(input: 50),
                    dailyModels: [
                        AgentModelDetail(
                            date: todayKey, month: nil, hour: nil, model: "gpt-5",
                            input: 50, output: 0, cacheRead: 0, cacheCreation: 0,
                            total: 50, costUsd: 0.5, cacheSavingsUsd: 0.75
                        ),
                    ]
                ),
            ],
            services: []
        )
        let summary = try unwrap(
            makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses).usage?.collapsedSummary
        )
        // 今日合计 $1.00 = ¥7.20 (昨日 $5.00 不得计入).
        try expect(summary.cacheSavingsText == "¥7.20", "今日省费应为 ¥7.20, 实得 \(summary.cacheSavingsText ?? "nil")")

        // 极小正数格式化为 ¥0.00 时不应显示伪零.
        let tiny = makeAgentUsageArtifact(
            agents: [makeAgent(
                id: "claude-code", name: "Claude Code",
                today: makeBucket(input: 10),
                dailyModels: [
                    AgentModelDetail(
                        date: todayKey, month: nil, hour: nil, model: "claude-sonnet",
                        input: 10, output: 0, cacheRead: 0, cacheCreation: 0,
                        total: 10, costUsd: nil, cacheSavingsUsd: 0.00001
                    ),
                ]
            )],
            services: []
        )
        let tinySummary = try unwrap(
            makeMapper().make(agentUsage: tiny, moduleStatuses: readyStatuses).usage?.collapsedSummary
        )
        try expect(tinySummary.cacheSavingsText == nil, "极小金额 ¥0.00 不应展示")
    }

    /// 命中率占位 "—" 与月累计缺省时自然置空.
    private static func collapsedSummaryCarriesMonthTotalAndMissingFallback() throws {
        let artifact = makeAgentUsageArtifact(agents: [], services: [])
        let usage = try unwrap(
            makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses).usage
        )
        try expect(usage.costText == nil, "无成本应为 nil")
        try expect(usage.collapsedSummary.cacheHitRateText == "—", "无命中率分母应回退 —")
        try expect(usage.collapsedSummary.dayDeltaText == nil, "无数据环比为空")
        try expect(usage.collapsedSummary.cacheSavingsText == nil, "无省费为空")
        try expect(usage.collapsedSummary.monthTotalText == nil, "无月度为空")
    }

    /// C240: 「本月」只取 now 所在本地月份的累计; 当月尚无数据 (数据止于上月) 或跨年时省略,
    /// 不能把上一个有数据月份的整月总量标成「本月」.
    private static func collapsedMonthTotalRequiresCurrentMonth() throws {
        func monthTotal(now: String, days: [(String, Int)]) throws -> String? {
            let date = try unwrap(ISO8601DateFormatter().date(from: now))
            let artifact = makeAgentUsageArtifact(
                agents: [makeAgent(
                    id: "codex", name: "Codex",
                    dailyEntries: days.map { AgentDailyUsage(date: $0.0, input: $0.1, output: 0, total: $0.1) }
                )],
                services: []
            )
            let mapper = PanelViewModelMapper(now: { date }, calendar: utcCalendar)
            return try unwrap(
                mapper.make(agentUsage: artifact, moduleStatuses: readyStatuses).usage
            ).collapsedSummary.monthTotalText
        }
        let noCurrent = try monthTotal(
            now: "2026-12-01T09:00:00Z",
            days: [("2026-11-20", 300_000), ("2026-11-30", 11_000)]
        )
        try expect(noCurrent == nil, "当月无数据时不得把 11 月总量标成本月, 实得 \(noCurrent ?? "nil")")
        let current = try monthTotal(
            now: "2026-11-30T09:00:00Z",
            days: [("2026-10-31", 900_000), ("2026-11-30", 11_000)]
        )
        try expect(current == "11K", "当月有数据取当月累计, 实得 \(current ?? "nil")")
        let newYear = try monthTotal(now: "2027-01-02T09:00:00Z", days: [("2026-12-31", 4_000)])
        try expect(newYear == nil, "跨年: 数据止于 12 月、now 为 1 月时省略, 实得 \(newYear ?? "nil")")
    }

    /// 工作台真实 dailyModels fixture: 验证持平环比与跨 Agent 今日省费求和.
    private static func collapsedSummaryMatchesWorkbenchTodaySavings() throws {
        let usage = try unwrap(
            makeMapper().make(agentUsage: makeWorkbenchArtifact(), moduleStatuses: readyStatuses).usage
        )
        try expect(usage.collapsedSummary.dayDeltaText == "持平", "工作台今日昨日相等应为 持平")
        try expect(usage.collapsedSummary.cacheSavingsText == "¥9.00", "工作台今日省费 $1.25 = ¥9.00")
        try expect(usage.collapsedSummary.monthTotalText == "11K", "本月累计应为 11K")
    }

    /// 订阅卡收起态: 单账号多窗口取 usedPercent 最大的窗口.
    private static func collapsedPeakWindowPicksTightestWindow() throws {
        let artifact = makeAgentUsageArtifact(
            agents: [],
            services: [makeService(
                id: "kimi", name: "Kimi",
                windows: [
                    makeWindow(label: "每 5 小时", usedPercent: 68),
                    makeWindow(label: "每周", usedPercent: 92),
                    makeWindow(label: "每月", usedPercent: 39),
                ]
            )]
        )
        let panel = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses)
        let peak = try unwrap(panel.subscription?.sections.first?.collapsedPeakWindow)
        try expect(peak.label == "每周" && peak.usedPercent == 92, "应取最紧张窗口")
    }

    /// 多账号 section 跨账号取最紧张窗口; 纯余额型 (无窗口) 为 nil.
    private static func collapsedPeakWindowSpansAccountsAndSkipsBalanceOnly() throws {
        let artifact = makeAgentUsageArtifact(
            agents: [],
            services: [
                makeService(
                    id: "codex_abcd1234", name: "Codex · a",
                    windows: [makeWindow(label: "每 5 小时", usedPercent: 57)]
                ),
                makeService(
                    id: "codex_efgh5678", name: "Codex · b",
                    windows: [makeWindow(label: "每周", usedPercent: 96)]
                ),
                makeService(id: "deepseek", name: "DeepSeek", balance: 38.21, currency: "CNY"),
            ]
        )
        let panel = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses)
        let sections = panel.subscription?.sections ?? []
        let codex = sections.first { $0.isMultiAccount }
        let deepseek = sections.first { $0.balance != nil }
        try expect(codex?.collapsedPeakWindow?.usedPercent == 96, "多账号应跨账号取 max")
        try expect(deepseek?.collapsedPeakWindow == nil, "纯余额型 provider 无最紧张窗口")
    }

    /// 逐小时卡收起态: 24 点全 agent 合计 + 峰值文案.
    private static func hourlyCollapsedPointsSumWithPeakText() throws {
        var hoursA = Array(repeating: 0, count: 24)
        var hoursB = Array(repeating: 0, count: 24)
        hoursA[10] = 9000
        hoursB[10] = 6500
        hoursB[22] = 2000
        let artifact = makeAgentUsageArtifact(
            agents: [
                makeAgent(id: "kimi-code-cli", name: "Kimi Code",
                          today: makeBucket(input: 9000), hours: hoursA),
                makeAgent(id: "claude-code", name: "Claude Code",
                          today: makeBucket(input: 8500), hours: hoursB),
            ],
            services: []
        )
        let panel = makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses)
        let hourly = try unwrap(panel.hourly)
        try expect(hourly.collapsedPoints.count == 24, "合计序列恒为 24 点")
        try expect(hourly.collapsedPoints[10] == 15_500, "同一小时应跨 agent 合计")
        try expect(hourly.collapsedPoints[22] == 2000, "单 agent 小时保留")
        try expect(hourly.collapsedPeakText == "峰值 15.5K", "峰值文案取合计最大值")
    }

    /// 收起状态持久化: 写入 UserDefaults 后新实例恢复; 未知 rawValue 读取时丢弃.
    @MainActor
    private static func collapseStatePersistsAcrossAppModelInstances() throws {
        let suite = "BrucePanelCollapseTest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(collapsedDefaults: defaults)
        try expect(!model.isCardCollapsed(.usage), "默认全部展开")
        model.toggleCardCollapsed(.usage)
        model.toggleCardCollapsed(.hourly)
        model.toggleCardCollapsed(.usage) // 再切回展开
        try expect(!model.isCardCollapsed(.usage) && model.isCardCollapsed(.hourly),
                   "切换语义应正确")
        defaults.set(["hourly", "bogus-card"], forKey: "dashboard.collapsedCards")
        let restored = AppModel(collapsedDefaults: defaults)
        try expect(restored.isCardCollapsed(.hourly), "重启后应恢复收起状态")
        try expect(!restored.isCardCollapsed(.subscription), "未收起卡片不受影响")
        try expect(restored.collapsedCards.count == 1, "未知 rawValue 读取时必须丢弃")

        // 卡片顺序与拖拽调序持久化
        try expect(model.cardOrder == [.usage, .subscription, .hourly], "默认卡片顺序应为 usage, subscription, hourly")
        model.setCardOrder([.hourly, .usage, .subscription])
        try expect(model.cardOrder == [.hourly, .usage, .subscription], "卡片调序应成功")
        let restoredOrderModel = AppModel(collapsedDefaults: defaults)
        try expect(restoredOrderModel.cardOrder == [.hourly, .usage, .subscription], "重启后应恢复卡片顺序")
        // C295: 长按浮出排序 setCardOrder 规范化与持久化
        model.setCardOrder([.subscription, .hourly, .subscription])
        try expect(model.cardOrder == [.subscription, .hourly, .usage], "setCardOrder 应去重并自动补齐缺失卡片")
        let restoredSetOrderModel = AppModel(collapsedDefaults: defaults)
        try expect(restoredSetOrderModel.cardOrder == [.subscription, .hourly, .usage], "setCardOrder 重启后应恢复顺序")
        defaults.set(["subscription", "bogus-card"], forKey: "dashboard.cardOrder")
        let fallbackModel = AppModel(collapsedDefaults: defaults)
        try expect(fallbackModel.cardOrder == [.subscription, .usage, .hourly], "未知或缺失卡片应自动补齐并去重")
    }

    /// 卡片收起动画与静态呈现契约: 确保三种卡片状态切换幂等，且收起态迷你图表点序列稳定保真.
    @MainActor
    private static func cardCollapseAnimationStabilityContracts() throws {
        let defaults = UserDefaults(suiteName: "BruceCardAnimTest.\(UUID().uuidString)")!
        let model = AppModel(collapsedDefaults: defaults)

        // 1. 三卡全部具备可收起能力，切换幂等且状态集合自洽
        for card in [DashboardCardID.usage, DashboardCardID.subscription, DashboardCardID.hourly] {
            try expect(!model.isCardCollapsed(card), "\(card) 默认展开")
            model.toggleCardCollapsed(card)
            try expect(model.isCardCollapsed(card), "\(card) 收起状态应生效")
            model.toggleCardCollapsed(card)
            try expect(!model.isCardCollapsed(card), "\(card) 再次展开应还原")
        }

        // 2. 空数据/全零数据下 Hourly 迷你图表序列恒为 24 点，避免动画阶段 Y 域除零或 NaN 导致图表重绘崩溃
        let zeroArtifact = makeAgentUsageArtifact(agents: [], services: [])
        let panelZero = makeMapper().make(agentUsage: zeroArtifact, moduleStatuses: readyStatuses)
        if let hourly = panelZero.hourly {
            try expect(hourly.collapsedPoints.count == 24, "零数据下收起态点数恒为 24")
            let maxP = hourly.collapsedPoints.max() ?? 0
            try expect(maxP == 0, "零数据下最大点为 0")
            // 契约：YDomain 采用 max(maxPoint, 1) * 1.1，保证 0 值时不崩溃
            let safeScale = Double(max(maxP, 1)) * 1.1
            try expect(safeScale > 1.0, "安全尺度必须大于 1.0 杜绝零除")
        }
    }

    // MARK: - ModelNormalizer 与工作台分析 (C070)

    private static func modelNormalizerCanonicalKeyContracts() throws {
        // 1. 渠道 / 厂商前缀剥离, 目录精确命中取展示名与厂商
        let deepseekKey = ModelNormalizer.canonicalKey(for: "cline-pass/deepseek-v4.1-flash")
        try expect(deepseekKey == "deepseek-v4.1-flash", "前缀剥离后必须为 deepseek-v4.1-flash: \(deepseekKey)")
        try expect(ModelNormalizer.vendor(for: deepseekKey) == "DeepSeek", "厂商必须为 DeepSeek")
        try expect(ModelNormalizer.displayName(for: deepseekKey) == "DeepSeek V4.1 Flash", "显示名取目录")
        for raw in ["zhipu/glm-5.3", "openrouter/glm-5.3", "GLM-5.3"] {
            try expect(ModelNormalizer.canonicalKey(for: raw) == "glm-5.3", "\(raw) 必须收敛为 glm-5.3")
        }
        try expect(ModelNormalizer.vendor(for: "glm-5.3").contains("智谱 AI"), "厂商必须包含 智谱 AI")

        // 2. 快照日期 / -latest / [标记] 修剪
        let claudeKey = ModelNormalizer.canonicalKey(for: "anthropic/claude-3-7-sonnet-20250219")
        try expect(claudeKey == "claude-3-7-sonnet", "日期后缀与厂商前缀必须剔除: \(claudeKey)")
        try expect(ModelNormalizer.vendor(for: claudeKey) == "Anthropic", "厂商必须为 Anthropic")
        try expect(ModelNormalizer.canonicalKey(for: "gpt-4o-latest") == "gpt-4o", "-latest 必须剔除")
        try expect(ModelNormalizer.canonicalKey(for: "deepseek-r1[thinking]") == "deepseek-r1", "[thinking] 必须剥离")
        try expect(ModelNormalizer.canonicalKey(for: "  ") == "unknown", "空名归为 unknown")
        // C282 / C289: 冒号部署标签剥离 (含未入目录新模型), 参数规模保留
        try expect(
            ModelNormalizer.canonicalKey(for: "deepseek-v4.1-flash:1214-cloud") == "deepseek-v4.1-flash",
            "冒号部署标签必须剥离"
        )
        try expect(
            ModelNormalizer.canonicalKey(for: "openrouter/gemini-4-neon:free") == "gemini-4-neon",
            "渠道前缀后的冒号路由标签必须剥离"
        )
        // C289: 四阶段归并 — 大小写 / 空格 / 下划线 / 修饰括号 / 多层部署加速后缀 / 未知渠道尾标 / 点横杠版本
        for raw in [
            "DeepSeek-V4.1-Flash",
            "DEEPSEEK V4.1 FLASH",
            "deepseek_v4.1_flash",
            "DeepSeek V4.1 Flash (Cloud)",
            "deepseek-v4.1-flash-cloud",
            "deepseek-v4.1-flash-fast",
            "deepseek-v4.1-flash-cloud-fast",
            "deepseek-v4.1-flash-1214-cloud",
            "cline-pass/deepseek-v4-1-flash-hk-vip",
            "deepseek-v4.1-flash-cpass",
        ] {
            let k = ModelNormalizer.canonicalKey(for: raw)
            try expect(k == "deepseek-v4.1-flash", "\(raw) 必须归并至 deepseek-v4.1-flash: \(k)")
            try expect(ModelNormalizer.canonicalKey(for: k) == k, "幂等性失败: \(raw)")
        }
        try expect(
            ModelNormalizer.canonicalKey(for: "gemini-4-hydrogen-tiered") == "gemini-4-hydrogen",
            "-tiered 分档后缀必须归并至基础模型"
        )
        for raw in [
            "GLM-5.4",
            "glm-5-4",
            "zhipu/glm-5.4:cloud",
            "glm-5.4-fast-1214",
            "glm-5.4-cloud-fast",
        ] {
            let k = ModelNormalizer.canonicalKey(for: raw)
            try expect(k == "glm-5.4", "目录模型变体 \(raw) 必须归并至 glm-5.4: \(k)")
            try expect(ModelNormalizer.canonicalKey(for: k) == k, "幂等性失败: \(raw)")
        }
        for raw in [
            "GLM-5.9",
            "glm-5-9",
            "zhipu/glm-5.9:cloud",
            "glm-5.9-fast-1214",
        ] {
            let k = ModelNormalizer.canonicalKey(for: raw)
            try expect(k == "glm-5.9", "未入目录新模型 \(raw) 必须归并至 glm-5.9: \(k)")
            try expect(ModelNormalizer.canonicalKey(for: k) == k, "幂等性失败: \(raw)")
        }
        try expect(
            ModelNormalizer.canonicalKey(for: "us.anthropic.claude-opus-5.5-20251101-v1:0") == "claude-opus-5-5",
            "Bedrock 云点前缀 + 点版本号 + 日期 + v1:0 必须归并"
        )
        try expect(ModelNormalizer.canonicalKey(for: "claude-opus-5.5") == "claude-opus-5-5", "目录 claude 点版本收敛")
        try expect(ModelNormalizer.canonicalKey(for: "claude-opus-6.1") == "claude-opus-6-1", "未入目录 claude-* 保留连字符")
        try expect(ModelNormalizer.canonicalKey(for: "claude-opus-5-7") == "claude-opus-5-7", "未来子版本不得误锚定旧版")
        try expect(ModelNormalizer.canonicalKey(for: "llama3:8b-q4_k_m") == "llama3:8b", "量化后缀收敛并保留参数规模")
        try expect(ModelNormalizer.canonicalKey(for: "Orchestrator (Neon)") == "orchestrator (neon)", "含身份词括号保留")
        for raw in ["llama3:8b", "llama3:70b"] {
            try expect(ModelNormalizer.canonicalKey(for: raw) == raw, "冒号参数规模标签不得合并: \(raw)")
        }
        try expect(
            WorkbenchAnalytics.modelDisplayName(for: "unknown") == "未标注模型",
            "unknown 在模型分布中显示为未标注模型"
        )
        try expect(
            WorkbenchAnalytics.modelDisplayName(for: "orchestrator (neon)", rawModel: "Orchestrator (Neon)") == "Orchestrator (Neon)",
            "自定义模型保留原始大小写标签"
        )
        try expect(
            WorkbenchAnalytics.modelDisplayName(for: "gpt-6.1-sol", rawModel: "gpt-6.1-sol") == ModelNormalizer.displayName(for: "gpt-6.1-sol"),
            "目录模型仍使用策展显示名"
        )

        // 3. C289: 仅 listed:false 且显式声明 aliasOf 的条目归并; 未声明者与跨型号/跨版本严格保持独立
        try expect(ModelNormalizer.canonicalKey(for: "deepseek-flash") == "deepseek-v4-flash", "listed:false + aliasOf 显式别名必须归并")
        try expect(ModelNormalizer.canonicalKey(for: "deepseek-flash-cloud") == "deepseek-v4-flash", "显式别名带修饰后缀同样归并")
        try expect(ModelNormalizer.displayName(for: "deepseek-v4-flash") == "DeepSeek V4 Flash", "归并后展示名取目标目录项")
        for raw in [
            "claude-mythos-5-2",
            "glm-4.5",
            "gpt-5.4-preview",
            "gpt-5.4-mini",
            "deepseek-v4.1-flash-lite",
            "claude-opus-4-1",
            "claude-opus-5-6",
            "deepseek-chat",
            "mistral-medium",
        ] {
            let k = ModelNormalizer.canonicalKey(for: raw)
            try expect(k == raw, "\(raw) 不得被别名合并: \(k)")
            try expect(ModelNormalizer.canonicalKey(for: k) == k, "幂等性失败: \(raw)")
        }
        try expect(ModelNormalizer.displayName(for: "glm-5.4") == "GLM-5.4", "C333 入表后展示名取目录名")
        try expect(ModelNormalizer.canonicalKey(for: "gemini-4-helium") == "gemini-helium", "C333 aliasOf 显式别名归并至 gemini-helium")
        try expect(ModelNormalizer.displayName(for: "gemini-helium") == "Gemini Helium", "gemini-helium 展示名取目录名")
        try expect(ModelNormalizer.canonicalKey(for: "hy4-free") == "hy4", "hy4-free 剥离 -free 归并至 hy4")
        try expect(ModelNormalizer.displayName(for: "glm-5.9") == "glm-5.9", "目录未收录时展示名即规范键")
        try expect(ModelNormalizer.vendor(for: "glm-5.9") == "智谱 AI (Zhipu)", "目录未收录时按前缀推断厂商")
        try expect(ModelNormalizer.vendor(for: "acme-coder") == "其他", "未知厂商为「其他」")

        // 4. C282: 合并视图按冒号标签归并同一主模型，来源保留原始名
        let todayKey = dayList[13]
        let zcode = AgentUsageItem(
            id: "zcode", name: "ZCode", status: "ok", note: nil,
            today: makeBucket(input: 300),
            daily: dayList.map {
                AgentDailyUsage(
                    date: $0,
                    input: $0 == todayKey ? 300 : 0,
                    output: 0,
                    total: $0 == todayKey ? 300 : 0,
                    cacheRead: 0,
                    cacheCreation: 0
                )
            },
            hours: Array(repeating: 0, count: 24), todayCostUsd: 0.3, models: nil, modelMonths: nil, projects: nil,
            dailyModels: [
                AgentModelDetail(
                    date: todayKey, model: "deepseek-v4.1-flash:1214-cloud",
                    input: 100, output: 0, cacheRead: 0, cacheCreation: 0, total: 100, costUsd: 0.1, cacheSavingsUsd: 0
                ),
                AgentModelDetail(
                    date: todayKey, model: "deepseek-v4.1-flash",
                    input: 200, output: 0, cacheRead: 0, cacheCreation: 0, total: 200, costUsd: 0.2, cacheSavingsUsd: 0
                ),
            ],
            monthModels: [], hourModels: []
        )
        let merged = WorkbenchAnalytics.make(
            artifact: makeAgentUsageArtifact(agents: [zcode], services: []),
            range: .today
        )
        try expect(merged.models.count == 1, "冒号部署标签必须与基础模型归并")
        let mergedModel = try unwrap(merged.models.first)
        try expect(mergedModel.canonicalKey == "deepseek-v4.1-flash", "归并后规范键")
        try expect(mergedModel.displayName == "DeepSeek V4.1 Flash" && mergedModel.vendor == "DeepSeek", "归并后取目录展示名与厂商")
        try expect(mergedModel.totalTokens == 300 && mergedModel.costText == "$0.30", "归并后总量与费用")
        try expect(
            Set(mergedModel.sources.map(\.rawModelName)) == ["deepseek-v4.1-flash", "deepseek-v4.1-flash:1214-cloud"],
            "来源保留两个原始模型名"
        )
    }

    private static func workbenchTodayRangeUsesRealBucketsContracts() throws {
        let snapshot = WorkbenchAnalytics.make(artifact: makeWorkbenchArtifact(), range: .today)
        let kpi = snapshot.kpi
        // 四象限为原始口径, 之和 = 总量
        try expect(kpi.totalTokens == 2_500, "今日总量: \(kpi.totalTokens)")
        try expect(
            [kpi.inputTokens, kpi.outputTokens, kpi.cacheReadTokens, kpi.cacheCreationTokens] == [1_100, 250, 1_100, 50],
            "今日四象限取 today 桶"
        )
        try expect(kpi.costText == "$3.25", "费用 = 已定价明细桶之和: \(kpi.costText)")
        try expect(kpi.pricedTokens == 2_400 && kpi.unpricedTokens == 100, "已定价 / 未定价 token 分别计")
        try expect(kpi.costTagText == "100 未定价", "未定价量标在费用标签: \(kpi.costTagText)")
        try expect(kpi.averageCostPerMillionText == "$1354.17 / 1M", "均价 = 费用 ÷ 已定价 tokens: \(kpi.averageCostPerMillionText)")
        try expect(kpi.cacheHitRateText == "48.9%", "命中率 = 缓存读 ÷ (输入 + 缓存读写): \(kpi.cacheHitRateText)")
        try expect(kpi.cacheSavedCostText == "省 $1.25", "缓存节省取采集端计价: \(kpi.cacheSavedCostText)")
        try expect(kpi.activeAgentsCount == 2, "零用量 Agent 不计入活跃")
        try expect(kpi.topAgentText == "最活跃 Codex · 80.0%", "最活跃 Agent: \(kpi.topAgentText)")

        // 时序: 24 个整点, Token 构成取小时 × 模型桶, 三者之和 = 该小时总量
        let timeline = snapshot.timeline
        try expect(timeline.granularity == .hour && timeline.points.count == 24, "今日逐小时 24 点")
        let peak = timeline.points[14]
        try expect(peak.label == "14:00" && peak.totalTokens == 2_300, "14 点合计")
        try expect(peak.seriesValues["claude-code"] == 300 && peak.seriesValues["codex"] == 2_000, "Agent 序列取 hours")
        try expect(
            [peak.seriesValues["type_input"], peak.seriesValues["type_output"], peak.seriesValues["type_cache"]] == [1_090, 230, 980],
            "小时 Token 构成 (输入含缓存写入)"
        )
        try expect(peak.costUsd == 2.75, "小时费用取小时桶计价: \(peak.costUsd)")
        try expect(peak.seriesValues["model_gpt-5.4"] == 2_000, "模型序列按规范键")
        let idle = timeline.points[3]
        try expect(idle.totalTokens == 0 && idle.seriesValues["type_input"] == 0 && idle.costUsd == 0, "空小时构成为 0")
        try expect(timeline.peakSummary == "🔥 峰值时段: **14:00** (\(PanelFormat.tokenCount(2_300)) Tokens)", timeline.peakSummary)
        try expect(timeline.avgSummary == "时均: **\(PanelFormat.tokenCount(2_500 / 24))** Tokens", timeline.avgSummary)
        try expect(snapshot.todayHourlyTokens[9] == 200 && snapshot.todayHourlyTokens[14] == 2_300, "今日 24h 密度")

        // C162: 方案 A1 (3h 等步长) + 峰值防撞吸附与主导系列色
        let todayTicks = WorkbenchAnalytics.timelineAxisTicks(for: timeline.points)
        try expect(
            todayTicks.map(\.label) == ["00:00", "03:00", "06:00", "09:00", "12:00", "14:00", "18:00", "21:00"],
            "14:00 峰值距离 15:00 为 1h，自动替换 15:00 防止重叠: \(todayTicks.map(\.label))"
        )
        try expect(todayTicks.filter(\.isPeak).map(\.label) == ["14:00"], "仅 14:00 标记为峰值刻度")
        let agentSeries = snapshot.agents.map {
            AnalyticsChartSeriesMeta(key: $0.agentID, name: $0.name, colorHex: $0.colorHex)
        }
        let codexHex = try unwrap(snapshot.agents.first { $0.agentID == "codex" }?.colorHex)
        try expect(
            WorkbenchAnalytics.peakDominantColorHex(points: timeline.points, series: agentSeries) == codexHex,
            "14:00 峰值处 Codex 占优，胶囊颜色跟随 Codex 系列色"
        )
        let grid15Points = (0..<24).map { hour in
            AnalyticsTimelinePoint(
                label: String(format: "%02d:00", hour),
                totalTokens: hour == 15 ? 87_500_000 : 0,
                costUsd: 0,
                seriesValues: [:]
            )
        }
        let grid15Ticks = WorkbenchAnalytics.timelineAxisTicks(for: grid15Points)
        try expect(
            grid15Ticks.map(\.label) == ["00:00", "03:00", "06:00", "09:00", "12:00", "15:00", "18:00", "21:00"],
            "15:00 恰在 3h 网格上，保持 8 个严格 3h 等距刻度"
        )
        try expect(grid15Ticks.filter(\.isPeak).map(\.label) == ["15:00"], "15:00 标记为峰值")

        // C165: 费用维度峰值按费用口径, 底部摘要同步换成费用; 视口内刻度 / 缩放规则见
        // timelineAxisAndViewportMatchSharedParityFixture (共享 fixture).
        let costPoints = (0..<24).map { hour in
            AnalyticsTimelinePoint(
                label: String(format: "%02d:00", hour),
                totalTokens: hour == 14 ? 9_000 : (hour == 9 ? 1_000 : 0),
                costUsd: hour == 9 ? 1.5 : (hour == 14 ? 0.25 : 0),
                seriesValues: [:]
            )
        }
        try expect(WorkbenchAnalytics.timelinePeakIndex(in: costPoints, metric: .tokens) == 14, "token 峰值 14:00")
        try expect(WorkbenchAnalytics.timelinePeakIndex(in: costPoints, metric: .cost) == 9, "费用峰值 09:00, 不跟随 token 峰值")
        let costTicks = WorkbenchAnalytics.timelineAxisTicks(for: costPoints, visible: costPoints.indices, peakIndex: 9)
        try expect(costTicks.filter(\.isPeak).map(\.label) == ["09:00"], "费用维度胶囊标在 09:00")
        let costSummary = WorkbenchAnalytics.costSummaries(points: costPoints, granularity: .hour)
        try expect(costSummary.peak == "🔥 峰值时段: **09:00** ($1.5000)", costSummary.peak)
        try expect(costSummary.average == "时均: **$0.0729**", costSummary.average)
        let emptyCost = WorkbenchAnalytics.costSummaries(points: [], granularity: .day)
        try expect(emptyCost == ("—", "日均: **$0.0000**"), "无数据时费用摘要: \(emptyCost)")

        // 项目分布只有今日数据, 今日范围才下发
        let claude = try unwrap(snapshot.agents.first { $0.agentID == "claude-code" })
        try expect(claude.topProjects.map(\.name) == ["bruce"], "今日范围下发项目分布")
    }

    private static func workbenchMultiDayRangesUseDailyDetailContracts() throws {
        let artifact = makeWorkbenchArtifact()
        let week = WorkbenchAnalytics.make(artifact: artifact, range: .sevenDays)
        try expect(week.kpi.totalTokens == 7_500, "近 7 天总量: \(week.kpi.totalTokens)")
        try expect(week.kpi.inputTokens == 2_700 && week.kpi.cacheCreationTokens == 350, "原始输入 = daily.input − 缓存读写")
        try expect(week.kpi.costText == "$12.75", "近 7 天费用取逐日明细: \(week.kpi.costText)")
        try expect(week.kpi.topAgentText == "最活跃 Codex · 53.3%", week.kpi.topAgentText)

        // 模型归并: token 降序, 来源保留原始名与 Agent (C289: deepseek-flash 经 aliasOf 归并至 deepseek-v4-flash)
        try expect(week.models.map(\.canonicalKey) == ["gpt-5.4", "claude-sonnet-5", "deepseek-v4-flash"], "模型按量降序")
        let sonnet = week.models[1]
        try expect(sonnet.totalTokens == 2_800 && sonnet.costText == "$8.75", "模型费用为来源费用之和")
        try expect(sonnet.sources.map(\.rawModelName) == ["anthropic/claude-sonnet-5"], "来源为原始模型名")
        try expect(week.models[2].costText == nil, "未定价模型不出费用")
        let shareSum = week.models.reduce(0.0) { $0 + $1.sharePercent }
        try expect(abs(shareSum - 100) < 1e-9, "模型占比之和为 100%")

        // Agent 对比: 只列活跃者, 比例条三段之和 = 总量, 非今日不冒用今日项目
        try expect(week.agents.map(\.agentID) == ["codex", "claude-code"], "活跃 Agent 按量降序")
        let claude = week.agents[1]
        try expect(claude.inputTokens + claude.outputTokens + claude.cacheReadTokens == claude.totalTokens, "比例条守恒")
        try expect(claude.costText == "$8.75" && claude.topProjects.isEmpty, "Agent 费用取自身明细; 项目仅今日")
        try expect(claude.topModels.map(\.canonicalKey) == ["claude-sonnet-5", "deepseek-v4-flash"], "Agent 模型下钻")

        // 逐日时序: 标签 MM-dd, 构成之和 = 当日总量, 峰值取首个最大日
        let timeline = week.timeline
        try expect(timeline.granularity == .day && timeline.points.map(\.label).first == "07-24", "近 7 天逐日")
        let last = try unwrap(timeline.points.last)
        try expect(last.label == "07-30" && last.totalTokens == 2_500 && last.costUsd == 3.25, "当日合计与费用")
        let types = ["type_input", "type_output", "type_cache"].compactMap { last.seriesValues[$0] }
        try expect(types == [1_150, 250, 1_100], "逐日 Token 构成: \(types)")
        try expect(timeline.peakSummary.contains("**07-29**"), "峰值取首个最大日: \(timeline.peakSummary)")
        try expect(timeline.avgSummary == "日均: **\(PanelFormat.tokenCount(7_500 / 7))** Tokens", timeline.avgSummary)

        // 全部历史: monthModels 定模型与费用, 逐月时序
        let all = WorkbenchAnalytics.make(artifact: artifact, range: .allTime)
        try expect(all.kpi.totalTokens == 11_000 && all.kpi.costText == "$21.50", "全部历史取月明细: \(all.kpi.costText)")
        try expect(all.timeline.granularity == .month && all.timeline.points.map(\.label) == ["2026-07"], "逐月时序")
        try expect(all.timeline.points[0].costUsd == 21.5, "月费用")
        let month = WorkbenchAnalytics.make(artifact: artifact, range: .thisMonth)
        try expect(month.kpi.totalTokens == 11_000 && month.kpi.costText == "$21.50", "本月 = 当月逐日明细")
    }

    private static func workbenchThisMonthStopsAtMonthBoundaryContracts() throws {
        let dates = ["2026-07-30", "2026-07-31", "2026-08-01", "2026-08-02"]
        let daily = dates.map { AgentDailyUsage(date: $0, input: 100, output: 0, total: 100, cacheRead: 0, cacheCreation: 0) }
        let agent = AgentUsageItem(
            id: "codex", name: "Codex", status: "ok", note: nil,
            today: makeBucket(input: 100), daily: daily, hours: Array(repeating: 0, count: 24),
            todayCostUsd: nil, models: nil, modelMonths: nil, projects: nil,
            dailyModels: dates.map {
                AgentModelDetail(date: $0, model: "gpt-5.4", input: 100, output: 0, cacheRead: 0, cacheCreation: 0,
                                 total: 100, costUsd: 0.25, cacheSavingsUsd: 0)
            },
            monthModels: [], hourModels: []
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [], generatedAt: "2026-08-02T09:00:00+00:00")
        let month = WorkbenchAnalytics.make(artifact: artifact, range: .thisMonth)
        try expect(month.kpi.totalTokens == 200 && month.kpi.costText == "$0.50", "本月只含今日所在自然月")
        try expect(month.timeline.points.map(\.label) == ["08-01", "08-02"], "本月时序从 1 日起")
        let all = WorkbenchAnalytics.make(artifact: artifact, range: .allTime)
        try expect(all.timeline.points.map(\.label) == ["2026-07", "2026-08"], "全部历史跨月分桶")
    }

    private static func workbenchLegacyArtifactShowsDashesContracts() throws {
        // C070 前的 artifact: 无明细桶, daily 无缓存拆分 —— 一律「—」, 不估算
        let agent = makeAgent(
            id: "codex", name: "Codex",
            today: makeBucket(input: 400, output: 200, cacheRead: 400),
            dailyTotals: Array(repeating: 0, count: 13) + [1_000],
            todayCostUsd: 0.5,
            models: ["gpt-5.4": 1_000]
        )
        let artifact = makeAgentUsageArtifact(agents: [agent], services: [], totalCostUsd: 0.5)
        let week = WorkbenchAnalytics.make(artifact: artifact, range: .sevenDays)
        try expect(week.kpi.totalTokens == 1_000, "总量仍取 daily")
        try expect(week.kpi.costText == "—" && week.kpi.costTagText == "无明细", "无明细不估算费用")
        try expect(week.kpi.cacheHitRateText == "—" && week.kpi.cacheReadTokensText == "—", "无拆分不出缓存指标")
        try expect(week.kpi.inputTokensText == "—" && week.kpi.outputTokensText == "0", "输入未知, 输出已知")
        try expect(week.kpi.cacheSavedCostText == "—" && week.kpi.averageCostPerMillionText == "—", "节省 / 均价为「—」")
        try expect(week.models.isEmpty, "无明细不出模型归并")
        try expect(week.agents.first?.costText == "—", "Agent 费用为「—」")
        let last = try unwrap(week.timeline.points.last)
        try expect(last.seriesValues["type_input"] == nil, "无拆分不出 Token 构成序列")

        let today = WorkbenchAnalytics.make(artifact: artifact, range: .today)
        try expect(today.kpi.cacheHitRateText == "50.0%", "今日 today 桶恒带拆分: \(today.kpi.cacheHitRateText)")
        try expect(today.timeline.points[0].seriesValues["type_input"] == nil, "无小时明细不出构成")

        let empty = WorkbenchAnalytics.empty(range: .today)
        try expect(empty.kpi.costText == "—" && empty.agents.isEmpty && empty.todayHourlyTokens.count == 24, "无 artifact 空快照")
    }

    private static func billionTokenFormattingContracts() throws {
        try expect(PanelFormat.tokenCount(1_000_000_000) == "1B", "1B 格式化错误: \(PanelFormat.tokenCount(1_000_000_000))")
        try expect(PanelFormat.tokenCount(1_500_000_000) == "1.5B", "1.5B 格式化错误: \(PanelFormat.tokenCount(1_500_000_000))")
        try expect(PanelFormat.tokenCount(3_530_000_000) == "3.53B", "3.53B 格式化错误: \(PanelFormat.tokenCount(3_530_000_000))")
        try expect(PanelFormat.tokenCount(4_743_838_856) == "4.74B", "4.74B 格式化错误: \(PanelFormat.tokenCount(4_743_838_856))")
    }

    /// C157: 订阅卡空状态只做未配置 / 无数据两态; artifact 缺失与已有订阅都不出空态.
    private static func subscriptionEmptyStatePolicyContracts() throws {
        try expect(
            SubscriptionEmptyStatePolicy.resolve(
                hasArtifact: false,
                hasSubscription: false,
                eligibleProviderCount: 0
            ) == nil,
            "无 artifact 不应出空态"
        )
        try expect(
            SubscriptionEmptyStatePolicy.resolve(
                hasArtifact: true,
                hasSubscription: true,
                eligibleProviderCount: 2
            ) == nil,
            "已有订阅卡不应出空态"
        )

        let notConfigured = try unwrap(SubscriptionEmptyStatePolicy.resolve(
            hasArtifact: true,
            hasSubscription: false,
            eligibleProviderCount: 0
        ))
        try expect(notConfigured.reason == .notConfigured, "无 eligible provider 应判未配置")
        try expect(notConfigured.statusText == "未配置", "未配置状态词")
        try expect(notConfigured.actionTitle == "添加订阅", "未配置动作")
        try expect(notConfigured.systemImage == "creditcard", "未配置图标必须是有效 SF Symbol 名")

        let noData = try unwrap(SubscriptionEmptyStatePolicy.resolve(
            hasArtifact: true,
            hasSubscription: false,
            eligibleProviderCount: 1
        ))
        try expect(noData.reason == .noData, "有 eligible provider 但无 section 应判无数据")
        try expect(noData.statusText == "无数据", "无数据状态词")
        try expect(noData.actionTitle == "刷新额度", "无数据动作")
        try expect(noData.systemImage == "arrow.clockwise", "无数据图标")

        #if canImport(AppKit)
        // 图标名必须能解析为系统 SF Symbol, 否则 Image(systemName:) 静默渲染为空.
        for model in [notConfigured, noData] {
            try expect(
                NSImage(systemSymbolName: model.systemImage, accessibilityDescription: nil) != nil,
                "空态图标不是有效 SF Symbol: \(model.systemImage)"
            )
        }
        #endif
    }

    /// C158: BalanceRow.amount 与 amountText 同源; 滚动方向取 amount, 展示仍以 amountText 为准.
    private static func balanceRowAmountMatchesTextContracts() throws {
        let deepseek = makeService(
            id: "deepseek",
            name: "DeepSeek",
            kind: "balance",
            balance: 12_345.6,
            currency: "CNY"
        )
        let codex = makeService(
            id: "codex",
            name: "Codex",
            kind: "windows",
            windows: [makeWindow(label: "5小时窗口", usedPercent: 10, windowMinutes: 300)],
            balance: 1_520.5,
            currency: "credits"
        )
        let sections = try subscriptionSections(services: [deepseek, codex])
        let money = try unwrap(sections.first { $0.id == "deepseek" }?.balance)
        try expect(money.amount == 12_345.6, "货币余额 amount 必须取自 artifact: \(money.amount)")
        try expect(
            money.amountText == PanelFormat.balanceText(money.amount, currency: "CNY"),
            "货币余额文案必须由 amount 格式化: \(money.amountText)"
        )
        let credits = try unwrap(sections.first { $0.id == "codex" }?.balance)
        try expect(credits.amount == 1_520.5, "Credits amount 必须取自 artifact: \(credits.amount)")
        try expect(
            credits.amountText == PanelFormat.creditsText(credits.amount),
            "Credits 文案必须由 amount 格式化: \(credits.amountText)"
        )
        for amount in [0, -3.5, 999.99, 1_000.12] {
            let row = BalanceRow(amount: amount, currency: "USD")
            try expect(row.amount == amount, "amount 必须原样保留: \(amount)")
            try expect(
                row.amountText == PanelFormat.balanceText(amount, currency: "USD"),
                "amountText 与 amount 不一致: \(row.amountText)"
            )
            try expect(
                row.toppedUpText == nil && row.grantedText == nil,
                "未带分项的余额行不得生成充值/赠金文案"
            )
        }
    }

    /// C305: DeepSeek 充值/赠金分项与 is_available 映射、旧快照回退与非 DeepSeek 余额段隔离.
    private static func deepseekBalanceBreakdownContracts() throws {
        let raw = """
        {"id":"deepseek","name":"DeepSeek","status":"ok","windows":[],"app":"deepseek",\
        "kind":"balance","balance":43.2,"currency":"CNY","toppedUpBalance":33.2,\
        "grantedBalance":10.0,"isAvailable":true}
        """
        let decoded = try JSONDecoder().decode(AgentServiceItem.self, from: Data(raw.utf8))
        try expect(
            decoded.toppedUpBalance == 33.2 && decoded.grantedBalance == 10.0
                && decoded.isAvailable == true,
            "artifact 契约字段 toppedUpBalance/grantedBalance/isAvailable 解码失败"
        )

        let deepseek = makeService(
            id: "deepseek",
            name: "DeepSeek",
            kind: "balance",
            balance: 43.20,
            currency: "CNY",
            toppedUpBalance: 33.20,
            grantedBalance: 10.00,
            isAvailable: true
        )
        let available = try unwrap(try subscriptionSections(services: [deepseek]).first?.balance)
        try expect(available.toppedUpText == "¥ 33.20", "充值文案错误: \(available.toppedUpText ?? "nil")")
        try expect(available.grantedText == "¥ 10.00", "赠金文案错误: \(available.grantedText ?? "nil")")
        try expect(available.isAvailable, "is_available=true 应透传为可用")

        let insufficient = makeService(
            id: "deepseek",
            name: "DeepSeek",
            kind: "balance",
            balance: -0.47,
            currency: "CNY",
            toppedUpBalance: -0.47,
            grantedBalance: 0,
            isAvailable: false
        )
        let low = try unwrap(try subscriptionSections(services: [insufficient]).first?.balance)
        try expect(!low.isAvailable, "is_available=false 应透传为余额不足")
        try expect(low.toppedUpText == "¥ -0.47", "余额不足充值文案错误: \(low.toppedUpText ?? "nil")")
        try expect(low.grantedText == "¥ 0.00", "余额不足赠金文案错误: \(low.grantedText ?? "nil")")

        // 旧快照缺少分项：DeepSeek 回退为充值=总额、赠金=0，仍走新双列布局.
        let legacy = makeService(
            id: "deepseek",
            name: "DeepSeek",
            kind: "balance",
            balance: 43.20,
            currency: "CNY"
        )
        let legacyRow = try unwrap(try subscriptionSections(services: [legacy]).first?.balance)
        try expect(legacyRow.toppedUpText == "¥ 43.20", "旧快照充值回退错误: \(legacyRow.toppedUpText ?? "nil")")
        try expect(legacyRow.grantedText == "¥ 0.00", "旧快照赠金回退错误: \(legacyRow.grantedText ?? "nil")")
        try expect(legacyRow.isAvailable, "旧快照缺 is_available 应视为可用")

        // 非 DeepSeek 纯余额型 (如 Ollama PAYG) 不带分项标记，保留旧两列布局.
        let ollama = makeService(
            id: "ollama",
            name: "Ollama",
            kind: "balance",
            balance: 12.5,
            currency: "USD"
        )
        let ollamaRow = try unwrap(try subscriptionSections(services: [ollama]).first?.balance)
        try expect(
            ollamaRow.toppedUpText == nil && ollamaRow.grantedText == nil,
            "非 DeepSeek 纯余额型不得生成充值/赠金分项文案"
        )
    }

    /// 轻量解包: 与 expect 同风格, 避免引入 XCTest.
    /// C165: 时序图刻度与视口的共享对拍 (tests/fixtures/timeline-axis-parity); drag / pinch
    /// 的多次回调都作用于手势起点视口, 叠乘或相对上一帧计算都会对不上 expected.
    private static func timelineAxisAndViewportMatchSharedParityFixture() throws {
        let url = resolveRepoRoot().appendingPathComponent("tests/fixtures/timeline-axis-parity/cases.json")
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let labelSets = try unwrap(fixture?["labelSets"] as? [String: [String]])
        let tickCases = try unwrap(fixture?["ticks"] as? [[String: Any]])
        let viewportCases = try unwrap(fixture?["viewports"] as? [[String: Any]])
        try expect(tickCases.count >= 14 && viewportCases.count >= 11, "timeline parity fixture 缺少用例")

        for item in tickCases {
            let name = try unwrap(item["name"] as? String)
            let labels = try unwrap(labelSets[try unwrap(item["labels"] as? String)])
            let visible = try unwrap(item["visible"] as? [Int])
            let points = labels.map { AnalyticsTimelinePoint(label: $0, totalTokens: 0, costUsd: 0, seriesValues: [:]) }
            let ticks = WorkbenchAnalytics.timelineAxisTicks(
                for: points,
                visible: visible[0]..<visible[1],
                peakIndex: item["peakIndex"] as? Int
            )
            try expect(ticks.map(\.label) == item["expected"] as? [String], "\(name): \(ticks.map(\.label))")
            try expect(
                ticks.first(where: \.isPeak)?.label == item["expectedPeak"] as? String,
                "\(name): 峰值胶囊 \(String(describing: ticks.first(where: \.isPeak)?.label))"
            )
        }

        for item in viewportCases {
            let name = try unwrap(item["name"] as? String)
            let initial = AnalyticsTimelineViewport(
                count: try unwrap(item["count"] as? Int),
                zoom: try unwrap(item["zoom"] as? Double),
                start: try unwrap(item["start"] as? Int)
            )
            let op = try unwrap(item["op"] as? [String: Any])
            var result = initial
            switch op["type"] as? String {
            case "zoomTo":
                result = initial.zoomed(to: try unwrap(op["zoom"] as? Double))
            case "wheel":
                result = initial.zoomed(byWheelNotches: try unwrap(op["notches"] as? Double))
            case "pinch":
                for magnification in try unwrap(op["magnifications"] as? [Double]) {
                    result = initial.pinched(magnification: magnification)
                }
            case "drag":
                let pointWidth = try unwrap(op["pointWidth"] as? Double)
                for translation in try unwrap(op["translations"] as? [Double]) {
                    result = initial.dragged(translation: translation, pointWidth: pointWidth)
                }
            case "pan":
                result = initial.panned(by: try unwrap(op["delta"] as? Int))
            case "none":
                break
            default:
                throw PanelTestFailure.expectation("\(name): 未知视口操作")
            }
            let expected = try unwrap(item["expected"] as? [String: Any])
            let expectedZoom = try unwrap(expected["zoom"] as? Double)
            try expect(
                abs(result.zoom - expectedZoom) < 1e-9
                    && result.start == expected["start"] as? Int
                    && result.visibleCount == expected["visibleCount"] as? Int,
                "\(name): zoom \(result.zoom) start \(result.start) visible \(result.visibleCount)"
            )
        }
    }

    /// C290: 时序趋势图内悬浮卡定位/避让、右上角均值微标防碰撞、4 维度明细核平与模型去重配色契约.
    private static func timelineHoverPresentationContracts() throws {
        // 1. 模型同色冲突去重 + 浅色模式下纯白(Grok)防隐身
        let modelSeries = [
            AnalyticsChartSeriesMeta(key: "model_gemini-4-neon", name: "Gemini 4 Neon", colorHex: "#1A73E8"),
            AnalyticsChartSeriesMeta(key: "model_gemini-4-hydrogen", name: "Gemini 4 Hydrogen", colorHex: "#1A73E8"),
            AnalyticsChartSeriesMeta(key: "model_gpt-6.3-astra", name: "gpt-6.3-astra", colorHex: "#0A84FF"),
            AnalyticsChartSeriesMeta(key: "model_grok-3", name: "Grok 3", colorHex: "#FFFFFF"),
        ]
        let darkColors = TimelineHoverPresentation.resolveSeriesColorHexes(
            series: modelSeries,
            isModelMode: true,
            isLightAppearance: false
        )
        try expect(
            darkColors["model_gemini-4-neon"] != darkColors["model_gemini-4-hydrogen"],
            "同厂双 Gemini 模型曲线必须自动去重: \(darkColors)"
        )
        try expect(
            Set(darkColors.values).count == 4,
            "4 条模型曲线呈现色必须互不重复: \(darkColors)"
        )
        let lightColors = TimelineHoverPresentation.resolveSeriesColorHexes(
            series: modelSeries,
            isModelMode: true,
            isLightAppearance: true
        )
        try expect(
            lightColors["model_grok-3"] != "#FFFFFF",
            "浅色模式下 Grok 纯白色必须自动替换为高对比深色: \(lightColors)"
        )

        // 2. 浮卡智能左右避让、绘区钳制与右上角均值微标防碰撞
        let plot = CGRect(x: 38, y: 10, width: 370, height: 238)
        let cardSize = CGSize(width: 214, height: 132)
        let avgSize = CGSize(width: 82, height: 22)

        // 左侧悬停 -> 放虚线右侧, 不碰撞右上角微标
        let leftPlace = TimelineHoverPresentation.computeCardPlacement(
            crosshairX: 60,
            pointerY: 120,
            cardSize: cardSize,
            plotRect: plot,
            avgBadgeSize: avgSize
        )
        try expect(!leftPlace.flippedToLeft && leftPlace.origin.x == 72, "左侧点应放虚线右侧: \(leftPlace)")
        try expect(!leftPlace.overlapsAverageBadge, "左侧浮卡不应触发右上角微标碰撞")

        // 右侧边缘悬停 (如 12-24) -> 自动翻到左侧且不碰右上角微标
        let rightPlace = TimelineHoverPresentation.computeCardPlacement(
            crosshairX: 390,
            pointerY: 120,
            cardSize: cardSize,
            plotRect: plot,
            avgBadgeSize: avgSize
        )
        try expect(rightPlace.flippedToLeft && rightPlace.origin.x < 390 - cardSize.width, "右侧边缘必须自动左翻: \(rightPlace)")
        try expect(rightPlace.origin.x >= plot.minX + 4, "左翻后不得遮挡 Y 轴")
        try expect(!rightPlace.overlapsAverageBadge, "左翻后右上角微标保持可见")

        // 中右上部悬停 -> 浮卡向右延伸进入右上角微标区域 -> 触发淡出防碰撞
        let collidePlace = TimelineHoverPresentation.computeCardPlacement(
            crosshairX: 170,
            pointerY: 20,
            cardSize: cardSize,
            plotRect: plot,
            avgBadgeSize: avgSize
        )
        try expect(collidePlace.overlapsAverageBadge, "浮卡进入右上角区域必须触发均值微标避让")
        try expect(collidePlace.origin.y >= plot.minY + 4, "顶部钳制不得越出绘区")

        // 3. 4 维度明细组装 (降序、滤 0、模型差额核平「其他模型」、Token 缓存命中率、费用三行、空日)
        let pt = AnalyticsTimelinePoint(
            label: "12-24",
            totalTokens: 1_570_000_000,
            costUsd: 31.4,
            seriesValues: [
                "zcode": 1_150_000_000,
                "antigravity": 237_000_000,
                "claude-code": 153_000_000,
                "codex": 0,
                "model_m1": 1_000_000_000,
                "model_m2": 400_000_000,
                "type_input": 300_000_000,
                "type_output": 100_000_000,
                "type_cache": 1_170_000_000,
            ]
        )
        let zeroPt = AnalyticsTimelinePoint(label: "11-29", totalTokens: 0, costUsd: 0, seriesValues: [:])
        let agentSeries = [
            AnalyticsChartSeriesMeta(key: "codex", name: "Codex", colorHex: "#6366F1"),
            AnalyticsChartSeriesMeta(key: "claude-code", name: "Claude Code", colorHex: "#F97352"),
            AnalyticsChartSeriesMeta(key: "zcode", name: "ZCode", colorHex: "#2DD4EC"),
            AnalyticsChartSeriesMeta(key: "antigravity", name: "Antigravity", colorHex: "#4C9CFF"),
        ]
        let agentContent = TimelineHoverPresentation.buildHoverContent(
            point: pt,
            allPoints: [zeroPt, pt],
            mode: .byAgent,
            granularity: .day,
            series: agentSeries,
            resolvedColors: [:],
            isPeak: true
        )
        try expect(agentContent.isPeak && agentContent.secondaryCostText == "$31.40", "峰值标签与实计费用")
        try expect(
            agentContent.breakdownRows.map(\.id) == ["zcode", "antigravity", "claude-code"],
            "按当日用量降序且过滤 0 值项: \(agentContent.breakdownRows.map(\.id))"
        )

        let mSeries = [
            AnalyticsChartSeriesMeta(key: "model_m1", name: "M1", colorHex: "#30D158"),
            AnalyticsChartSeriesMeta(key: "model_m2", name: "M2", colorHex: "#4C9CFF"),
        ]
        let modelContent = TimelineHoverPresentation.buildHoverContent(
            point: pt,
            allPoints: [pt],
            mode: .byModel,
            granularity: .day,
            series: mSeries,
            resolvedColors: [:],
            isPeak: false
        )
        try expect(
            modelContent.breakdownRows.last?.name == "其他模型" && modelContent.breakdownRows.last?.isMuted == true,
            "模型模式 Top 5 之外差额必须补「其他模型」核平"
        )

        let tokenSeries = [
            AnalyticsChartSeriesMeta(key: "type_input", name: "输入 Prompt", colorHex: "#4C9CFF"),
            AnalyticsChartSeriesMeta(key: "type_output", name: "输出 Output", colorHex: "#A855F7"),
            AnalyticsChartSeriesMeta(key: "type_cache", name: "缓存命中 Read", colorHex: "#10B981"),
        ]
        let tokenContent = TimelineHoverPresentation.buildHoverContent(
            point: pt,
            allPoints: [pt],
            mode: .byTokenType,
            granularity: .day,
            series: tokenSeries,
            resolvedColors: [:],
            isPeak: false
        )
        try expect(tokenContent.footerMetric?.label == "缓存命中率", "Token 构成必须附带缓存命中率")

        let costContent = TimelineHoverPresentation.buildHoverContent(
            point: pt,
            allPoints: [zeroPt, pt],
            mode: .cost,
            granularity: .day,
            series: [],
            resolvedColors: [:],
            isPeak: true
        )
        try expect(costContent.costMetrics.count == 3 && costContent.costMetrics[1].valueText == "$0.02", "费用模式三行遥测: \(costContent.costMetrics)")

        let emptyContent = TimelineHoverPresentation.buildHoverContent(
            point: zeroPt,
            allPoints: [zeroPt, pt],
            mode: .byAgent,
            granularity: .day,
            series: agentSeries,
            resolvedColors: [:],
            isPeak: false
        )
        try expect(emptyContent.emptyText == "当日无活跃用量", "全 0 日展示空提示")

        // 4. 绘区右上角均值微标
        let avgDay = TimelineHoverPresentation.plotAverageBadgeText(points: [zeroPt, pt], mode: .byAgent, granularity: .day)
        try expect(avgDay?.prefix == "日均", "日粒度微标前缀为日均")
        let avgHourCost = TimelineHoverPresentation.plotAverageBadgeText(points: [zeroPt, pt], mode: .cost, granularity: .hour)
        try expect(avgHourCost?.prefix == "时均" && avgHourCost?.value == "$15.70", "小时费用均值微标")
    }

    // T60: Agent 用量卡 C3 单页与 A1 全部页跨 Agent 聚合、费用/省费/环比/14日与无定价安全回退.
    private static func hourlyRedesignC3AndA1AggregationContracts() throws {
        let todayKey = dayList[13]
        let yesterdayKey = dayList[12]

        var claudeHours = Array(repeating: 0, count: 24)
        claudeHours[10] = 60_000
        claudeHours[15] = 40_000
        var codexHours = Array(repeating: 0, count: 24)
        codexHours[15] = 50_000

        var claudeDaily = Array(repeating: 10_000, count: 14)
        claudeDaily[12] = 80_000 // yesterday
        claudeDaily[13] = 100_000 // today (+25%)

        var codexDaily = Array(repeating: 5_000, count: 14)
        codexDaily[12] = 100_000 // yesterday
        codexDaily[13] = 50_000 // today (-50%)

        let claude = makeAgent(
            id: "claude-code",
            name: "Claude Code",
            today: makeBucket(input: 10_000, output: 10_000, cacheRead: 75_000, cacheCreation: 5_000),
            dailyTotals: claudeDaily,
            hours: claudeHours,
            todayCostUsd: 2.5, // ¥18.00
            models: ["claude-opus-4-6": 70_000, "claude-sonnet-4-6": 30_000],
            todayModels: [
                AgentModelUsageItem(model: "claude-opus-4-6", total: 70_000, input: 7_000, output: 7_000, costUsd: 2.0),
                AgentModelUsageItem(model: "claude-sonnet-4-6", total: 30_000, input: 3_000, output: 3_000, costUsd: 0.5),
            ],
            projects: [
                AgentProjectUsage(name: "Bruce", total: 60_000),
                AgentProjectUsage(name: "collector-rs", total: 25_000),
            ],
            dailyModels: [
                AgentModelDetail(
                    date: todayKey, model: "claude-opus-4-6",
                    input: 7_000, output: 7_000, cacheRead: 52_500, cacheCreation: 3_500,
                    total: 70_000, costUsd: 2.0, cacheSavingsUsd: 1.5
                ),
                AgentModelDetail(
                    date: yesterdayKey, model: "claude-opus-4-6",
                    input: 5_000, output: 5_000, cacheRead: 60_000, cacheCreation: 10_000,
                    total: 80_000, costUsd: 1.0, cacheSavingsUsd: 0.5
                ),
            ]
        )

        let codex = makeAgent(
            id: "codex",
            name: "Codex",
            today: makeBucket(input: 20_000, output: 5_000, cacheRead: 20_000, cacheCreation: 5_000),
            dailyTotals: codexDaily,
            hours: codexHours,
            todayCostUsd: nil, // 无定价时不得估算
            models: ["gpt-5.4-codex": 50_000],
            projects: [
                AgentProjectUsage(name: "Bruce", total: 30_000),
                AgentProjectUsage(name: "swift-harness", total: 20_000),
            ],
            dailyModels: [
                AgentModelDetail(
                    date: todayKey, model: "gpt-5.4-codex",
                    input: 20_000, output: 5_000, cacheRead: 20_000, cacheCreation: 5_000,
                    total: 50_000, costUsd: nil, cacheSavingsUsd: 0.5
                ),
            ]
        )

        let artifact = makeAgentUsageArtifact(
            agents: [codex, claude],
            services: [],
            totalCostUsd: 2.5
        )
        let hourly = try unwrap(
            makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses).hourly
        )

        // 1. 排序与占比
        try expect(hourly.rows.map(\.agentID) == ["claude-code", "codex"], "按今日用量降序")
        let row0 = hourly.rows[0]
        let row1 = hourly.rows[1]
        try expect(abs(row0.share - (100_000.0 / 150_000.0)) < 0.0001, "Claude 占比 2/3")
        try expect(abs(row1.share - (50_000.0 / 150_000.0)) < 0.0001, "Codex 占比 1/3")

        // 2. 单 Agent 费用 / 缓存省费 / 环比 / Token 构成 / 模型单价 / 14日
        try expect(row0.costText == "¥18.00", "Claude 今日费用应为 ¥18.00, 实际 \(String(describing: row0.costText))")
        try expect(row1.costText == nil, "无定价 Agent 费用必须为 nil")
        try expect(row0.cacheSavingsText == "¥10.80", "Claude 今日省费 ¥10.80, 实际 \(String(describing: row0.cacheSavingsText))")
        try expect(row0.dayDeltaText == "↑25%" && !row0.dayDeltaNegative, "Claude 环比 ↑25%")
        try expect(row1.dayDeltaText == "↓50%" && row1.dayDeltaNegative, "Codex 环比 ↓50% 且为负")
        // cacheHitRate = 75000 / (10000 + 75000 + 5000) = 83.33% -> "83%"
        try expect(row0.tokenComposition.cacheHitRateText == "83%", "Claude 命中率 83%, 实际 \(row0.tokenComposition.cacheHitRateText)")
        try expect(row0.models.first?.costText == "¥14.40", "首模型费用 ¥14.40")
        try expect(row1.models.first?.costText == nil, "无定价模型费用为 nil")
        try expect(row0.dailyPoints.count == 14 && row0.dailyPoints.last?.total == 100_000, "单 Agent 14 日序列对齐")

        // 3. A1 全盘聚合摘要
        let all = hourly.allSummary
        try expect(all.totalTokens == 150_000 && all.costText == "¥18.00", "全盘合计 150K 与 ¥18.00")
        try expect(all.cacheSavingsText == "¥14.40", "全盘今日省费 $2.0 -> ¥14.40, 实际 \(String(describing: all.cacheSavingsText))")
        // yesterday = 80000 + 100000 = 180000, today = 150000 -> -17%
        try expect(all.dayDeltaText == "↓17%" && all.dayDeltaNegative, "全盘环比 ↓17%, 实际 \(String(describing: all.dayDeltaText))")
        // grand cacheRead = 95000, base = 30000 + 95000 + 10000 = 135000 -> 70.37% -> 70%
        try expect(all.tokenComposition.cacheHitRateText == "70%", "全盘命中率 70%, 实际 \(all.tokenComposition.cacheHitRateText)")
        try expect(all.hourlySlots.count == 24, "全盘 24 小时槽位恒为 24")
        try expect(all.hourlySlots[15].total == 90_000 && all.hourlySlots[15].segments.count == 2, "15 时合并双 Agent 90K")
        try expect(all.dailyCostByDate[yesterdayKey] == "¥7.20", "昨日定价记录 ¥7.20")

        // 跨 Agent 项目聚合: Bruce = 60k + 30k = 90k, collector-rs = 25k, swift-harness = 20k, 其他 = 15k
        try expect(all.projects.count == 4, "跨 Agent 聚合 Top 3 + 其他: \(all.projects.map(\.name))")
        try expect(all.projects[0].name == "Bruce" && all.projects[0].total == 90_000, "跨 Agent Bruce 应合并为 90K")
        try expect(all.projects.last?.name == "其他" && all.projects.last?.total == 15_000, "跨 Agent 其他补差 15K")
    }

    // C334: 单 Agent 与全盘模型最多保留 10 种（不追加其他）并按 Σoutput ÷ Σlatency 聚合无 ≈ 输出速率.
    private static func hourlyModelsTopTenAndWeightedSpeedAggregation() throws {
        var agentAModels: [String: Int] = [:]
        var agentATodayModels: [AgentModelUsageItem] = []
        for idx in 1...12 {
            let name = String(format: "model-%02d", idx)
            let total = idx * 10_000
            agentAModels[name] = total
            if idx == 12 {
                // 680 / 10s = 68/s
                agentATodayModels.append(AgentModelUsageItem(
                    model: name, total: total, input: total - 1_000, output: 1_000,
                    costUsd: 1.0, speedOutputTokens: 680, speedLatencyMs: 10_000
                ))
            } else if idx == 11 {
                // 8 / 10s = 0.8/s
                agentATodayModels.append(AgentModelUsageItem(
                    model: name, total: total, input: total - 100, output: 100,
                    costUsd: 0.5, speedOutputTokens: 8, speedLatencyMs: 10_000
                ))
            }
        }
        let agentA = makeAgent(
            id: "claude-code",
            name: "Claude Code",
            today: makeBucket(input: 700_000, output: 80_000),
            models: agentAModels,
            todayModels: agentATodayModels
        )
        // 另一 Agent 使用大小写变体 "MODEL-12", 速度样本 1320 / 10s -> 合并 (680+1320)/(10+10)s = 100/s
        let agentB = makeAgent(
            id: "zcode",
            name: "ZCode",
            today: makeBucket(input: 50_000, output: 10_000),
            models: ["MODEL-12": 60_000],
            todayModels: [
                AgentModelUsageItem(
                    model: "MODEL-12", total: 60_000, input: 50_000, output: 10_000,
                    costUsd: 0.5, speedOutputTokens: 1_320, speedLatencyMs: 10_000
                ),
            ]
        )
        let artifact = makeAgentUsageArtifact(agents: [agentA, agentB], services: [])
        let hourly = try unwrap(
            makeMapper().make(agentUsage: artifact, moduleStatuses: readyStatuses).hourly
        )

        let rowA = try unwrap(hourly.rows.first(where: { $0.agentID == "claude-code" }))
        try expect(rowA.models.count == 10, "单 Agent 最多展示 10 种模型, 实际 \(rowA.models.count)")
        try expect(!rowA.models.contains(where: { $0.name == "其他" }), "单 Agent 模型列表不得追加其他行")
        try expect(rowA.models[0].name == "model-12" && rowA.models[0].speedText == "68/s", "首模型速率应为 68/s, 实际 \(rowA.models[0].speedText)")
        try expect(rowA.models[1].name == "model-11" && rowA.models[1].speedText == "0.8/s", "低速模型应为 0.8/s, 实际 \(rowA.models[1].speedText)")
        try expect(rowA.models[2].name == "model-10" && rowA.models[2].speedText == "—", "无样本模型速率应为 —")

        let allModels = hourly.allSummary.models
        try expect(allModels.count == 10, "全盘最多展示 10 种模型, 实际 \(allModels.count)")
        try expect(!allModels.contains(where: { $0.name == "其他" }), "全盘模型列表不得追加其他行")
        try expect(
            allModels[0].name == "model-12" && allModels[0].total == 180_000,
            "全盘 model-12 应大小写归并为 180K, 实际 \(allModels[0].name)=\(allModels[0].total)"
        )
        try expect(
            allModels[0].speedText == "100/s" && !allModels[0].speedText.contains("≈"),
            "全盘加权速率应为 100/s 且无 ≈, 实际 \(allModels[0].speedText)"
        )
        try expect(allModels[0].costText == "¥10.80", "全盘合并费用 $1.5 -> ¥10.80, 实际 \(String(describing: allModels[0].costText))")
    }

    private static func resolveRepoRoot() -> URL {
        if let root = ProcessInfo.processInfo.environment["BRUCE_REPO_ROOT"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        var candidate = URL(fileURLWithPath: #filePath)
        while candidate.path != "/" {
            if FileManager.default.fileExists(
                atPath: candidate.appendingPathComponent("core/collector/Cargo.toml").path
            ) {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    }

    private static func unwrap<T>(_ value: T?) throws -> T {
        guard let value else {
            throw PanelTestFailure.expectation("期望非 nil 值")
        }
        return value
    }

}
