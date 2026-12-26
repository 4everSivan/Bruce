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
        try digestKeepsTightestWindowPerAccount()
        try digestKeepsFourBusiestAccountsInOrder()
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
        minutes: Int? = nil
    ) -> SubscriptionWindowRow {
        SubscriptionWindowRow(
            label: label,
            usedPercent: percent,
            resetText: "",
            ownRow: ownRow,
            windowMinutes: minutes
        )
    }

    private static func account(
        _ id: String, _ windows: [SubscriptionWindowRow] = [], status: String = "ok",
        note: String? = nil, time: String? = nil, at: Date? = nil
    ) -> CodexAccountViewModel {
        CodexAccountViewModel(
            id: id, name: id, plan: nil, status: status, note: note, windows: windows,
            lastSuccessText: time, lastSuccessAt: at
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

    /// C295: 纵向级联订阅卡收起态「正在消耗/用量最多 Top 2」6 档选取、降序排列与隐藏图标顺序验证.
    private static func collapsedSelectionPrioritizesActiveConsumptionAndRestoresHiddenOrder() throws {
        // 1. 短窗正在消耗优先于长窗非高危用量；visible 按消耗降序，hidden 保持用户自定义原顺序.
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
            section("zhipu", windows: [
                window("每 5 小时", 0, minutes: 300),
                window("每周", 10, minutes: 10_080),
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
            "正在消耗的短窗服务应按用量降序排前 2: \(pick1.visible.map(\.id))"
        )
        try expect(
            pick1.hidden.map(\.id) == ["claude", "codex", "zhipu", "deepseek"],
            "被折叠服务必须严格保持用户原始顺序: \(pick1.hidden.map(\.id))"
        )
        try expect(
            pick1.hiddenBadges.map(\.id) == ["claude", "codex", "zhipu"]
                && pick1.hiddenOverflowCount == 1,
            "4 个折叠服务时最多堆叠展示 3 个微缩图标并附加 +1 溢出"
        )

        // 2. 高危警戒（≥80% 实时长窗）保送最前，不被轻度短窗挤掉；同档按峰值降序.
        let criticalScenario = [
            section("claude", windows: [
                window("每 5 小时", 0, minutes: 300),
                window("每周", 85, minutes: 10_080),
            ]),
            section("kimi", windows: [
                window("每 5 小时", 22, minutes: 300),
                window("每周", 14, minutes: 10_080),
            ]),
            section("minimax", windows: [
                window("每 5 小时", 18, minutes: 300),
                window("每周", 92, minutes: 10_080),
            ]),
        ]
        let pick2 = SubscriptionCardPolicy.collapsedSelection(criticalScenario)
        try expect(
            pick2.visible.map(\.id) == ["minimax", "claude"],
            "高危(>=80%)服务应保送并按峰值降序 (92% -> 85%): \(pick2.visible.map(\.id))"
        )

        // 3. 实时有效消耗优先于失败/旧快照/出口阻断历史高值；仅实时不足 2 家时旧快照才兜底.
        let staleScenario = [
            section("staleHigh", failure: network, status: "error", windows: [
                window("每 5 小时", 95, minutes: 300),
            ], time: "上次成功 10:00"),
            section("blockedHigh", status: "ok", blocked: true, windows: [
                window("每周", 90, minutes: 10_080),
            ], time: "上次成功 09:00"),
            section("freshLow", windows: [
                window("每 5 小时", 4, minutes: 300),
            ]),
            section("freshWeekly", windows: [
                window("每周", 12, minutes: 10_080),
            ]),
        ]
        let pick3 = SubscriptionCardPolicy.collapsedSelection(staleScenario)
        try expect(
            pick3.visible.map(\.id) == ["freshLow", "freshWeekly"],
            "实时有效消耗应优先于失败/阻断旧快照: \(pick3.visible.map(\.id))"
        )

        let staleFallback = [
            section("idleFirst", windows: [window("每 5 小时", 0, minutes: 300)]),
            section("staleMid", failure: network, status: "error", windows: [
                window("每周", 40, minutes: 10_080),
            ], time: "上次成功 11:00"),
            section("freshOne", windows: [window("每周", 25, minutes: 10_080)]),
        ]
        let pick3b = SubscriptionCardPolicy.collapsedSelection(staleFallback)
        try expect(
            pick3b.visible.map(\.id) == ["freshOne", "staleMid"],
            "实时有效消耗不足 2 家时应由旧快照有消耗项补位而非 0% 闲置项: \(pick3b.visible.map(\.id))"
        )

        // 4. 多账号按账号粒度区分实时与失效旧快照；仅健康账号的实时窗口参与实时档竞争.
        let multiPartial = section("codex", accounts: [
            account("good", [window("每 5 小时", 30, minutes: 300)], status: "ok"),
            account("bad", [window("每周", 96, minutes: 10_080)], status: "error", time: "上次成功 08:00"),
        ], failure: network, status: "partial")
        let freshCritical = section("claude", windows: [window("每周", 84, minutes: 10_080)])
        let freshShortLower = section("kimi", windows: [window("每 5 小时", 15, minutes: 300)])
        let pick4 = SubscriptionCardPolicy.collapsedSelection([freshShortLower, multiPartial, freshCritical])
        try expect(
            pick4.visible.map(\.id) == ["claude", "codex"],
            "多账号坏账号的旧 96% 不应压过健康高危 84%，好账号 30% 短窗仍胜过 15%: \(pick4.visible.map(\.id))"
        )

        // 5. 仅 1 家有消耗时，另一槽位按用户顺序由非 empty 常规/纯余额项补齐，empty 排最后.
        let sparseScenario = [
            section("emptyOne", status: "empty"),
            section("deepseek", balance: 12.5),
            section("claude", windows: [window("每周", 35, minutes: 10_080)]),
            section("codex", windows: [window("每周", 0, minutes: 10_080)]),
        ]
        let pick5 = SubscriptionCardPolicy.collapsedSelection(sparseScenario)
        try expect(
            pick5.visible.map(\.id) == ["claude", "deepseek"],
            "1 家有消耗时第 2 槽应跳过 empty 按用户顺序取非 empty 项: \(pick5.visible.map(\.id))"
        )

        // 6. 仅 2 家服务时收起态仍按消耗降序排列，hidden 为空；超出 6 家（>2+4）时溢出 +N 准确.
        let twoSections = [
            section("codex", windows: [window("每 5 小时", 0, minutes: 300)]),
            section("claude", windows: [window("每周", 35, minutes: 10_080)]),
        ]
        let pickTwo = SubscriptionCardPolicy.collapsedSelection(twoSections)
        try expect(
            pickTwo.visible.map(\.id) == ["claude", "codex"] && pickTwo.hidden.isEmpty,
            "仅 2 家服务收起时亦按消耗降序展示且无隐藏项"
        )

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

    private static func digestKeepsTightestWindowPerAccount() throws {
        let digest = SubscriptionCardPolicy.accountDigest([
            account("a", [window("每 5 小时", 12), window("每周", 80)]),
            account("b", [window("每 5 小时", 90), window("每周", 10)]),
            account("c"),
        ])
        try expect(digest.map(\.account.id) == ["a", "b", "c"], "账号顺序应保持不变")
        try expect(
            digest.map(\.peak?.label) == ["每周", "每 5 小时", nil],
            "每个账号应取用量最高的窗口, 无窗口为 nil: \(digest.map(\.peak?.label))"
        )
    }

    private static func digestKeepsFourBusiestAccountsInOrder() throws {
        let percents: [Double] = [10, 90, 30, 30, 70, 30]
        let accounts = percents.enumerated().map { account("a\($0.offset)", [window("每周", $0.element)]) }
        try expect(
            SubscriptionCardPolicy.accountDigest(accounts).map(\.account.id) == ["a1", "a2", "a3", "a4"],
            "应留用量最高的 4 个且保持原顺序, 同值取靠前的"
        )
        try expect(
            SubscriptionCardPolicy.accountDigest(Array(accounts.prefix(4))).count == 4,
            "恰好 4 个账号不应删减"
        )
        let withEmpty = SubscriptionCardPolicy.accountDigest([account("none")] + accounts.prefix(4))
        try expect(!withEmpty.contains { $0.account.id == "none" }, "无窗口的账号应最先让位")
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
