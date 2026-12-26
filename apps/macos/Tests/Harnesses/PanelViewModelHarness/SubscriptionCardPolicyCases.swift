import Foundation

import BruceAppCore
import BruceOnboardingCore

/// 订阅卡展示判定用例 (design/03 规则 32 · T49).
enum SubscriptionCardPolicyCases {
    private struct Failure: Error, CustomStringConvertible { let description: String }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(description: message) }
    }

    static func run() throws {
        try windowsPairUpAndKeepOwnRows()
        try collapsedSelectionPrioritizesActiveConsumptionAndRestoresHiddenOrder()
        try digestPrefersFiveHourUnlessExhaustedOrWeeklyFull()
        try digestKeepsThreeAccountsMaxAndLocksActiveFirst()
        try dualPoolFilteringAndCompactLabels()
        try fullyDownSeparatesPartialFailure()
        try accountReasonsAppearOnlyWhenUseful()
        try sharedOutageNeedsThreeAndMajority()
        try sharedOutageIgnoresBlockedAndPartialSections()
        try headerTimeFollowsRealDateAcrossMidnight()
    }

    // MARK: Fixture

    private static func window(
        _ label: String,
        _ percent: Double,
        ownRow: Bool = false,
        minutes: Int? = nil,
        pool: String? = nil
    ) -> SubscriptionWindowRow {
        SubscriptionWindowRow(
            label: label,
            usedPercent: percent,
            resetText: "",
            ownRow: ownRow,
            windowMinutes: minutes,
            pool: pool
        )
    }

    private static func account(
        _ id: String, _ windows: [SubscriptionWindowRow] = [], status: String = "ok",
        note: String? = nil, time: String? = nil, at: Date? = nil, isActive: Bool = false
    ) -> CodexAccountViewModel {
        CodexAccountViewModel(
            id: id, name: id, plan: nil, status: status, note: note, windows: windows,
            lastSuccessText: time, lastSuccessAt: at, isActive: isActive
        )
    }

    private static func section(
        _ id: String, accounts: [CodexAccountViewModel] = [], failure: String? = nil,
        status: String = "ok", blocked: Bool = false, windows: [SubscriptionWindowRow] = [],
        time: String? = nil, balance: Double? = nil
    ) -> SubscriptionProviderSection {
        SubscriptionProviderSection(
            id: id, name: id, plan: nil, status: status, note: nil, extraText: nil,
            windows: windows, accounts: accounts, collapsedWindow: nil,
            balance: balance.map { BalanceRow(amount: $0, currency: "CNY") },
            accountCountText: nil,
            egress: blocked ? EgressPresentationInfo(
                status: .blocked, reason: "EGRESS_COUNTRY_MISMATCH",
                expected: "JP", observed: "US", maskedIp: nil
            ) : nil,
            lastSuccessText: time,
            failureIssue: failure.map {
                SubscriptionIssuePresentation(title: $0, detail: "原因", tooltip: "原因")
            }
        )
    }

    private static let network = "网络异常"

    // MARK: 用例

    private static func windowsPairUpAndKeepOwnRows() throws {
        // C283: 连续 3 个非 ownRow 窗口排入单行 3 列，其余两两成行，ownRow 仍独占整行.
        let mixed = SubscriptionCardPolicy.windowLines([
            window("每 5 小时", 1), window("每周", 2), window("每月", 3),
            window("赠送额度", 4, ownRow: true), window("加量包", 5, ownRow: true), window("其他", 6),
        ], soleSpansFullWidth: true)
        try expect(
            mixed.map { $0.rows.map(\.label) }
                == [["每 5 小时", "每周", "每月"], ["赠送额度"], ["加量包"], ["其他"]],
            "连续 3 个非 ownRow 窗口应排入单行 3 列且 ownRow 独占: \(mixed.map { $0.rows.map(\.label) })"
        )
        try expect(
            mixed.map(\.spansFullWidth) == [false, true, true, false],
            "只有 ownRow 占满整行, 末行单格保持半宽"
        )
        try expect(Set(mixed.map(\.id)).count == mixed.count, "行身份应唯一")

        // 2 / 3 / 4 / 5 连续非 ownRow 窗口排布矩阵
        let two = SubscriptionCardPolicy.windowLines([window("5h", 1), window("周", 2)], soleSpansFullWidth: true)
        try expect(two.map { $0.rows.count } == [2], "2 窗口应为单行 2 列")
        let three = SubscriptionCardPolicy.windowLines(
            [window("每 5 小时", 1), window("每周", 2), window("每月", 3)],
            soleSpansFullWidth: true
        )
        try expect(three.map { $0.rows.count } == [3] && !three[0].spansFullWidth, "3 窗口应为单行 3 列")
        let four = SubscriptionCardPolicy.windowLines(
            [window("a", 1), window("b", 2), window("c", 3), window("d", 4)],
            soleSpansFullWidth: true
        )
        try expect(four.map { $0.rows.count } == [2, 2], "4 窗口应为 2+2")
        let five = SubscriptionCardPolicy.windowLines(
            [window("a", 1), window("b", 2), window("c", 3), window("d", 4), window("e", 5)],
            soleSpansFullWidth: true
        )
        try expect(five.map { $0.rows.count } == [2, 3], "5 窗口应拆为 2+3 避免末行孤项留白")

        // C283: 三列紧凑短标签规则
        try expect(SubscriptionCardPolicy.compactWindowLabel("每 5 小时") == "5小时", "每 5 小时 -> 5小时")
        try expect(SubscriptionCardPolicy.compactWindowLabel("每5小时") == "5小时", "每5小时 -> 5小时")
        try expect(SubscriptionCardPolicy.compactWindowLabel("每 12 小时") == "12小时", "每 12 小时 -> 12小时")
        try expect(SubscriptionCardPolicy.compactWindowLabel("每周") == "每周", "每周保持不变")
        try expect(SubscriptionCardPolicy.compactWindowLabel("每月") == "每月", "每月保持不变")

        // C295: 全部闲置（0%/无窗口）时回落保持用户自定义顺序前 2 项并计算折叠隐藏数
        let fourIdleSections = [
            section("claude"), section("codex"), section("kimi"), section("deepseek"),
        ]
        try expect(SubscriptionCardPolicy.collapsedSectionLimit == 2, "订阅收起态上限必须为 2")
        try expect(SubscriptionCardPolicy.collapsedHiddenBadgeLimit == 3, "折叠堆叠微缩图标上限必须为 3")
        try expect(
            SubscriptionCardPolicy.collapsedSections(fourIdleSections).map(\.id) == ["claude", "codex"],
            "全部闲置时订阅收起态应按用户自定义顺序保留前 2 个服务"
        )
        try expect(
            SubscriptionCardPolicy.collapsedHiddenCount(fourIdleSections) == 2,
            "4 个服务收起态应折叠 2 个"
        )
        try expect(
            SubscriptionCardPolicy.collapsedSections(Array(fourIdleSections.prefix(1))).map(\.id) == ["claude"]
                && SubscriptionCardPolicy.collapsedHiddenCount(Array(fourIdleSections.prefix(1))) == 0,
            "不足 2 个服务时完整保留且隐藏数为 0"
        )
        try expect(
            SubscriptionCardPolicy.collapsedSections([]).isEmpty
                && SubscriptionCardPolicy.collapsedHiddenCount([]) == 0,
            "空列表收起裁剪应安全返回空"
        )

        let sole = [window("每月", 3)]
        try expect(
            SubscriptionCardPolicy.windowLines(sole, soleSpansFullWidth: true)[0].spansFullWidth,
            "单账号唯一窗口应占满整行"
        )
        try expect(
            !SubscriptionCardPolicy.windowLines(sole, soleSpansFullWidth: false)[0].spansFullWidth,
            "账号行的唯一窗口应与其他账号等宽"
        )
        try expect(
            SubscriptionCardPolicy.windowLines([], soleSpansFullWidth: true).isEmpty, "无窗口应无行"
        )
    }

    /// C295: 纵向级联订阅卡收起态「今日真实活跃 Top 2」选取、Ollama 今日未用排除、当日增量差分与本机归属单测.
    private static func collapsedSelectionPrioritizesActiveConsumptionAndRestoresHiddenOrder() throws {
        // 1. 短窗正在消耗优先；今日未用的历史周/月占比（如 Ollama 88% 月额）绝不被误选，hidden 保持用户原序.
        let activeScenario = [
            section("claude", windows: [
                window("每 5 小时", 0, minutes: 300),
                window("每周", 35, minutes: 10_080),
            ]),
            section("codex", windows: [
                window("每 5 小时", 0, minutes: 300),
                window("每周", 0, minutes: 10_080),
            ]),
            section("kimi", windows: [
                window("每 5 小时", 22, minutes: 300),
                window("每周", 14, minutes: 10_080),
            ]),
            section("ollama", windows: [
                window("每月", 88, minutes: 43_200),
            ]),
            section("minimax", windows: [
                window("每 5 小时", 8, minutes: 300),
                window("每周", 5, minutes: 10_080),
            ]),
            section("deepseek", balance: 38.2),
        ]
        let pick1 = SubscriptionCardPolicy.collapsedSelection(activeScenario)
        try expect(
            pick1.visible.map(\.id) == ["kimi", "minimax"],
            "正在消耗的短窗服务应按用量降序排前 2，今日未用的 Ollama 88% 月额不得抢占: \(pick1.visible.map(\.id))"
        )
        try expect(
            pick1.hidden.map(\.id) == ["claude", "codex", "ollama", "deepseek"],
            "被折叠服务必须严格保持用户原始顺序: \(pick1.hidden.map(\.id))"
        )
        try expect(
            pick1.hiddenBadges.map(\.id) == ["claude", "codex", "ollama"]
                && pick1.hiddenOverflowCount == 1,
            "4 个折叠服务时最多堆叠展示 3 个微缩图标并附加 +1 溢出"
        )

        // 2. 仅 1 家今日通过本机 Agent 活跃，Ollama 虽有 88% 月额但今日未用 -> 第 2 槽回落用户顺序而非 Ollama.
        let ollamaUnusedScenario = [
            section("claude", windows: [
                window("每 5 小时", 0, minutes: 300),
                window("每周", 35, minutes: 10_080),
            ]),
            section("codex", windows: [
                window("每 5 小时", 0, minutes: 300),
                window("每周", 0, minutes: 10_080),
            ]),
            section("ollama", windows: [
                window("每月", 88, minutes: 43_200),
            ]),
            section("deepseek", balance: 38.2),
        ]
        let pickUnusedOllama = SubscriptionCardPolicy.collapsedSelection(
            ollamaUnusedScenario,
            todayActivity: SubscriptionCardPolicy.TodayActivity(
                localTokens: ["claude": 120_000]
            )
        )
        try expect(
            pickUnusedOllama.visible.map(\.id) == ["claude", "codex"],
            "Ollama 今日未用时即使月额已用 88% 也不应被选出，不足 2 家须按用户顺序补 codex: \(pickUnusedOllama.visible.map(\.id))"
        )

        // 3. 当 Ollama 今日实测发生正向消耗增量（88% -> 90%）时，立即升级为今日正在消耗且高危前置.
        let day1Morning = Date(timeIntervalSince1970: 1_800_000_000)
        let day1Later = day1Morning.addingTimeInterval(600)
        let day2Morning = day1Morning.addingTimeInterval(86_400)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        var deltaState = SubscriptionCardPolicy.TodayQuotaDeltaState()
        _ = deltaState.observe(sections: ollamaUnusedScenario, now: day1Morning, calendar: utc)
        try expect(deltaState.quotaDeltas.isEmpty, "当日首次观测只建立基线，不得凭空产生增量")

        // 静态不变的 Ollama 再次刷新仍无增量；DeepSeek 余额下降产生正向增量；Ollama 88%->90% 产生增量
        let laterSections = [
            section("claude", windows: [
                window("每 5 小时", 15, minutes: 300),
                window("每周", 35, minutes: 10_080),
            ]),
            section("codex", windows: [
                window("每 5 小时", 0, minutes: 300),
                window("每周", 0, minutes: 10_080),
            ]),
            section("ollama", windows: [
                window("每月", 90, minutes: 43_200),
            ]),
            section("deepseek", balance: 37.9),
        ]
        _ = deltaState.observe(sections: laterSections, now: day1Later, calendar: utc)
        try expect(
            abs((deltaState.quotaDeltas["ollama"] ?? 0) - 2.0) < 1e-6
                && abs((deltaState.quotaDeltas["deepseek"] ?? 0) - 0.3) < 1e-6,
            "Ollama 月额 88->90 应记录 +2 增量，DeepSeek 余额扣减 0.3 应记录增量: \(deltaState.quotaDeltas)"
        )
        let pickOllamaConsuming = SubscriptionCardPolicy.collapsedSelection(
            laterSections,
            todayActivity: SubscriptionCardPolicy.TodayActivity(
                quotaDeltas: deltaState.quotaDeltas,
                lastConsumedAt: deltaState.lastConsumedAt
            )
        )
        try expect(
            pickOllamaConsuming.visible.map(\.id) == ["ollama", "claude"],
            "今日实测正在消耗且已达高危(90%)的 Ollama 应前置第一，其次为 5h 15% 的 Claude: \(pickOllamaConsuming.visible.map(\.id))"
        )

        // 跨日归零验证
        _ = deltaState.observe(sections: laterSections, now: day2Morning, calendar: utc)
        try expect(deltaState.quotaDeltas.isEmpty, "跨自然日后当日额度增量必须自动归零")

        // 4. 仅正在消耗的服务享受高危(>=80%)前置；未在今日消耗的旧高危与失败/阻断旧快照均不抢位.
        let staleScenario = [
            section("staleHigh", failure: network, status: "error", windows: [
                window("每 5 小时", 95, minutes: 300),
            ], time: "上次成功 10:00"),
            section("blockedHigh", status: "ok", blocked: true, windows: [
                window("每 5 小时", 90, minutes: 300),
            ], time: "上次成功 09:00"),
            section("freshLow", windows: [
                window("每 5 小时", 4, minutes: 300),
            ]),
            section("freshHighActive", windows: [
                window("每 5 小时", 10, minutes: 300),
                window("每周", 86, minutes: 10_080),
            ]),
        ]
        let pickStale = SubscriptionCardPolicy.collapsedSelection(staleScenario)
        try expect(
            pickStale.visible.map(\.id) == ["freshHighActive", "freshLow"],
            "正在消耗且达高危的服务排第一，其次为实时短窗消耗，失败/阻断旧快照绝不抢位: \(pickStale.visible.map(\.id))"
        )

        // 5. 多账号按账号粒度区分实时与失效旧快照；好账号短窗参与今日活跃，坏账号旧值忽略.
        let multiPartial = section("codex", accounts: [
            account("good", [window("每 5 小时", 30, minutes: 300)], status: "ok"),
            account("bad", [window("每 5 小时", 96, minutes: 300)], status: "error", time: "上次成功 08:00"),
        ], failure: network, status: "partial")
        let freshShortHigher = section("claude", windows: [window("每 5 小时", 45, minutes: 300)])
        let freshShortLower = section("kimi", windows: [window("每 5 小时", 15, minutes: 300)])
        let pickMulti = SubscriptionCardPolicy.collapsedSelection([freshShortLower, multiPartial, freshShortHigher])
        try expect(
            pickMulti.visible.map(\.id) == ["claude", "codex"],
            "多账号坏账号旧 96% 不得压过 Claude 45%，好账号 30% 短窗仍胜过 Kimi 15%: \(pickMulti.visible.map(\.id))"
        )

        // 6. 仅 1 家有消耗时，另一槽位跳过 empty 按用户顺序补齐；全部未用时保持用户前 2.
        let sparseScenario = [
            section("emptyOne", status: "empty"),
            section("deepseek", balance: 12.5),
            section("claude", windows: [window("每 5 小时", 20, minutes: 300)]),
            section("codex", windows: [window("每周", 0, minutes: 10_080)]),
        ]
        let pickSparse = SubscriptionCardPolicy.collapsedSelection(sparseScenario)
        try expect(
            pickSparse.visible.map(\.id) == ["claude", "deepseek"],
            "1 家活跃时第 2 槽应跳过 empty 按用户顺序取非 empty 项: \(pickSparse.visible.map(\.id))"
        )

        // 7. todayLocalTokens 逐模型优先匹配（代理模型归属真实供应商）与 agentId 兜底验证.
        let sampleJSON = """
        {
          "schemaVersion": 1,
          "module": "agent-usage",
          "generatedAt": "2026-12-26T12:00:00Z",
          "agents": [
            {
              "id": "claude-code",
              "name": "Claude Code",
              "status": "ok",
              "today": {"input": 100000, "output": 0, "cacheRead": 0, "cacheCreation": 0, "total": 100000},
              "daily": [],
              "hours": [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],
              "models": {"claude-opus-4-6": 60000, "glm-4.7": 40000}
            },
            {
              "id": "opencode",
              "name": "OpenCode",
              "status": "ok",
              "today": {"input": 25000, "output": 0, "cacheRead": 0, "cacheCreation": 0, "total": 25000},
              "daily": [],
              "hours": [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],
              "models": {"custom-unmatched": 25000}
            }
          ],
          "services": []
        }
        """
        let sampleArtifact = try JSONDecoder().decode(
            AgentUsageArtifact.self,
            from: Data(sampleJSON.utf8)
        )
        let localMap = SubscriptionCardPolicy.todayLocalTokens(from: sampleArtifact)
        try expect(
            localMap["claude"] == 60_000
                && localMap["zhipu"] == 40_000
                && localMap["opencodeGo"] == 25_000
                && localMap["ollama"] == nil,
            "本机今日用量应按模型前缀优先归属并按 agentId 兜底，未使用的 ollama 为 nil: \(localMap)"
        )

        // 8. 5 家与 8 家服务收起态堆叠徽章上限（3 个）与溢出计数验证.
        let fiveSections = (1...5).map { i in
            section("f\(i)", windows: [window("每 5 小时", Double(i == 4 ? 50 : (i == 2 ? 20 : 0)), minutes: 300)])
        }
        let pickFive = SubscriptionCardPolicy.collapsedSelection(fiveSections)
        try expect(
            pickFive.visible.map(\.id) == ["f4", "f2"]
                && pickFive.hiddenBadges.map(\.id) == ["f1", "f3", "f5"]
                && pickFive.hiddenOverflowCount == 0,
            "5 家服务（3 个折叠项）时刚好堆叠 3 个微缩图标且无 +N"
        )

        let eightSections = (1...8).map { i in
            section("s\(i)", windows: [window("每 5 小时", Double(i == 7 ? 50 : (i == 3 ? 20 : 0)), minutes: 300)])
        }
        let pickEight = SubscriptionCardPolicy.collapsedSelection(eightSections)
        try expect(
            pickEight.visible.map(\.id) == ["s7", "s3"]
                && pickEight.hidden.map(\.id) == ["s1", "s2", "s4", "s5", "s6", "s8"]
                && pickEight.hiddenBadges.map(\.id) == ["s1", "s2", "s4"]
                && pickEight.hiddenOverflowCount == 3,
            "8 家服务收起时 2 显 + 3 堆叠微缩图标 + +3 溢出且 hidden 保持用户原序"
        )
    }

    /// T64: 全局多账号收起态窗口裁决 — 5h 未用完优先 5h（即使周限更高），5h==100% 或周限==100% 切周限，无 5h 退回峰值.
    private static func digestPrefersFiveHourUnlessExhaustedOrWeeklyFull() throws {
        let digest = SubscriptionCardPolicy.accountDigest([
            // 5h 12% < 100%, 周限 80% < 100% -> 仍优先 5h
            account("prefer5h", [window("每 5 小时", 12, minutes: 300), window("每周", 80, minutes: 10_080)]),
            // 5h 100% 已用完 -> 切周限
            account("exhausted5h", [window("每 5 小时", 100, minutes: 300), window("每周", 42, minutes: 10_080)]),
            // 周限 100% 已用完 -> 即使 5h 只有 10% 也切周限
            account("exhaustedWeek", [window("每 5 小时", 10, minutes: 300), window("每周", 100, minutes: 10_080)]),
        ])
        try expect(digest.map(\.account.id) == ["prefer5h", "exhausted5h", "exhaustedWeek"], "3 账号顺序不变")
        try expect(
            digest.map(\.peak?.label) == ["每 5 小时", "每周", "每周"],
            "5h 未用完须优先 5h，5h 或周限用完须切周限: \(digest.map(\.peak?.label))"
        )

        // 无 5h/周组合的服务退回峰值窗口, 无窗口为 nil
        let fallback = SubscriptionCardPolicy.accountDigest([
            account("monthly", [window("每月", 35, minutes: 43_200), window("加油包", 75)]),
            account("empty"),
        ])
        try expect(
            fallback.map(\.peak?.label) == ["加油包", nil],
            "无 5h/周组合须退回峰值窗口, 无窗口为 nil: \(fallback.map(\.peak?.label))"
        )
    }

    /// T64: 单行最多 3 个账号 (`digestLimit == 3`), 活跃账号恒定第 1 位永不被裁切, 第 4 个及以后仅展开可见.
    private static func digestKeepsThreeAccountsMaxAndLocksActiveFirst() throws {
        try expect(SubscriptionCardPolicy.digestLimit == 3, "全局多账号收起上限必须为 3 (单行三列)")

        let percents: [Double] = [10, 90, 30, 30, 70, 30]
        let accounts = percents.enumerated().map { account("a\($0.offset)", [window("每周", $0.element)]) }
        try expect(
            SubscriptionCardPolicy.accountDigest(accounts).map(\.account.id) == ["a1", "a2", "a4"],
            "无活跃语义时应留用量最高的 3 个且保持原顺序, 同值取靠前者: \(SubscriptionCardPolicy.accountDigest(accounts).map(\.account.id))"
        )
        try expect(
            SubscriptionCardPolicy.accountDigest(Array(accounts.prefix(3))).count == 3,
            "恰好 3 个账号不应删减"
        )
        let withEmpty = SubscriptionCardPolicy.accountDigest([account("none")] + accounts.prefix(3))
        try expect(!withEmpty.contains { $0.account.id == "none" }, "无窗口的账号应最先让位")

        // 活跃账号在第 4 位且用量最低 (0%)，收起态必须置顶第 1 位且不被 3 账号上限裁切
        let googleAccounts = [
            account("google_one_a1", [window("每 5 小时", 85, minutes: 300, pool: "gemini")]),
            account("google_one_a2", [window("每 5 小时", 60, minutes: 300, pool: "gemini")]),
            account("google_one_a3", [window("每 5 小时", 40, minutes: 300, pool: "gemini")]),
            account("google_one_a4", [window("每 5 小时", 0, minutes: 300, pool: "gemini")]),
        ]
        let activeDigest = SubscriptionCardPolicy.accountDigest(
            googleAccounts,
            activeAccountID: "a4",
            providerID: "googleOne",
            pool: "gemini"
        )
        try expect(
            activeDigest.map(\.account.id) == ["google_one_a4", "google_one_a1", "google_one_a2"],
            "活跃账号必须锁定第 1 位不被裁切，其余 2 槽取最忙账号: \(activeDigest.map(\.account.id))"
        )
        try expect(
            activeDigest[0].isActive && !activeDigest[1].isActive && !activeDigest[2].isActive,
            "仅首位活跃账号标记 isActive"
        )
    }

    /// T64: Google One AI 双池分组过滤与三列紧凑后缀校验.
    private static func dualPoolFilteringAndCompactLabels() throws {
        let dualWindows = [
            window("每 5 小时", 85, minutes: 300, pool: "gemini"),
            window("每周", 95, minutes: 10_080, pool: "gemini"),
            window("每 5 小时", 0, minutes: 300, pool: "third_party"),
            window("每周", 20, minutes: 10_080, pool: "third_party"),
        ]
        let sec = section("google_one_abc", windows: dualWindows)
        try expect(
            SubscriptionCardPolicy.availablePools(in: sec) == ["gemini", "third_party"],
            "Google One AI 仅应暴露 gemini 与 third_party 2 个真实池"
        )
        try expect(
            SubscriptionCardPolicy.filteringPool("gemini", in: dualWindows).map(\.usedPercent) == [85, 95],
            "gemini 池过滤须精确返回 Gemini 窗口"
        )
        try expect(
            SubscriptionCardPolicy.filteringPool("third_party", in: dualWindows).map(\.usedPercent) == [0, 20],
            "third_party 池过滤须精确返回 Claude & GPT 窗口"
        )
        try expect(SubscriptionCardPolicy.compactDigestWindowSuffix("每 5 小时") == "5h", "紧凑后缀 5h")
        try expect(SubscriptionCardPolicy.compactDigestWindowSuffix("每周") == "周", "紧凑后缀 周")
        try expect(SubscriptionCardPolicy.compactDigestWindowSuffix("每月") == "月", "紧凑后缀 月")
    }

    private static func fullyDownSeparatesPartialFailure() throws {
        let good = account("good"), bad = account("bad", status: "error")
        try expect(
            !SubscriptionCardPolicy.isFullyDown(section("p", accounts: [good, bad], failure: network)),
            "部分账号失败不是整个服务失败"
        )
        try expect(
            SubscriptionCardPolicy.isFullyDown(section(
                "p", accounts: [bad, account("bad2", status: "partial")], failure: network
            )),
            "全部账号失败应视为整个服务失败"
        )
        try expect(SubscriptionCardPolicy.isFullyDown(section("p", failure: network)), "单账号失败即整个服务失败")
        try expect(SubscriptionCardPolicy.isFullyDown(section("p", blocked: true)), "出口阻断即整个服务失败")
        let empty = section("p", status: "empty")
        try expect(
            !SubscriptionCardPolicy.isFullyDown(empty) && !SubscriptionCardPolicy.hasIssue(empty),
            "empty 不是刷新失败"
        )
    }

    private static func accountReasonsAppearOnlyWhenUseful() throws {
        let good = account("good")
        let expired = account("expired", status: "error", note: "查询失败: HTTP 401")
        let limited = account("limited", status: "error", note: "查询失败: HTTP 429")
        let expiredToo = account("expiredToo", status: "error", note: "查询失败：HTTP 401")
        func ids(_ accounts: [CodexAccountViewModel], blocked: Bool = false) -> Set<String> {
            SubscriptionCardPolicy.accountIDsShowingReason(
                in: section("p", accounts: accounts, failure: blocked ? nil : network, blocked: blocked)
            )
        }
        try expect(ids([good, expired]) == ["expired"], "部分失败应写明失败账号的原因")
        try expect(ids([good, expired, expiredToo]) == ["expired", "expiredToo"], "部分失败时每个失败账号都写原因")
        try expect(ids([expired, limited]) == ["expired", "limited"], "全部失败且原因不同应逐行写明")
        try expect(ids([expired, expiredToo]).isEmpty, "全部失败且原因相同不应逐行重复")
        try expect(ids([expired, limited], blocked: true).isEmpty, "出口阻断由告警行统一说明")
        try expect(SubscriptionCardPolicy.failureReason(for: limited) == "HTTP 429", "原因应去掉采集前缀")
        try expect(
            SubscriptionCardPolicy.failureReason(for: account("x", status: "error")) == "请稍后重试",
            "无说明时应有兜底文案"
        )
    }

    private static func sharedOutageNeedsThreeAndMajority() throws {
        func sections(failed: Int, healthy: Int) -> [SubscriptionProviderSection] {
            (0..<failed).map { section("f\($0)", failure: network) }
                + (0..<healthy).map { section("h\($0)") }
        }
        func outage(_ failed: Int, _ healthy: Int) -> SubscriptionCardPolicy.SharedOutage? {
            SubscriptionCardPolicy.sharedOutage(in: sections(failed: failed, healthy: healthy))
        }
        try expect(outage(2, 0) == nil, "只有 2 个服务失败不合并")
        try expect(outage(3, 3) == nil, "恰好一半不合并")
        try expect(outage(3, 2)?.sectionIDs == ["f0", "f1", "f2"], "3 个且过半应合并")
        try expect(outage(3, 0)?.title == network, "横幅标题应为网络异常")
        try expect(outage(3, 0)?.detail == "3 个服务刷新失败", "没有旧数据时不应声称显示上次数据")
        let withData = (0..<3).map { section("f\($0)", failure: network, windows: [window("每周", 5)]) }
        try expect(
            SubscriptionCardPolicy.sharedOutage(in: withData)?.detail == "3 个服务刷新失败 · 显示上次数据",
            "有旧数据时应说明显示的是上次数据"
        )
    }

    private static func sharedOutageIgnoresBlockedAndPartialSections() throws {
        let failing = [section("a", failure: network), section("b", failure: network)]
        try expect(
            SubscriptionCardPolicy.sharedOutage(in: failing + [section("c", failure: network, blocked: true)]) == nil,
            "出口阻断不应计入合并"
        )
        try expect(
            SubscriptionCardPolicy.sharedOutage(in: failing + [section("c", failure: "服务端异常")]) == nil,
            "其他失败类型不应计入合并"
        )
        let partial = section(
            "c", accounts: [account("ok"), account("bad", status: "error")], failure: network
        )
        try expect(
            SubscriptionCardPolicy.sharedOutage(in: failing + [partial]) == nil,
            "只坏一部分账号的服务不应计入合并"
        )
    }

    private static func headerTimeFollowsRealDateAcrossMidnight() throws {
        let midnight = Date(timeIntervalSince1970: 1_800_000_000)
        let yesterday = account(
            "a", status: "error", time: "上次成功 23:50", at: midnight.addingTimeInterval(-600)
        )
        let today = account(
            "b", status: "error", time: "上次成功 00:10", at: midnight.addingTimeInterval(600)
        )
        let down = section("p", accounts: [today, yesterday], failure: network)
        try expect(
            SubscriptionCardPolicy.headerLastSuccessText(for: down, isExpanded: false) == "上次成功 23:50",
            "跨天时应取真实时间最早的一次, 不按文案比较"
        )
        try expect(
            SubscriptionCardPolicy.headerLastSuccessText(for: down, isExpanded: true) == nil,
            "展开后由各账号行自己标注"
        )
        let partial = section("p", accounts: [account("ok"), yesterday], failure: network)
        try expect(
            SubscriptionCardPolicy.headerLastSuccessText(for: partial, isExpanded: false) == nil,
            "部分失败不应给整个服务标注旧时间"
        )
        try expect(
            SubscriptionCardPolicy.headerLastSuccessText(
                for: section("p", time: "上次成功 12:05"), isExpanded: false
            ) == "上次成功 12:05",
            "单账号取段级文案"
        )
    }
}
