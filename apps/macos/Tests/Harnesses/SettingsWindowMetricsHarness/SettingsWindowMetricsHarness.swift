import CoreGraphics
import Foundation

@testable import BruceAppCore
import BruceOnboardingCore

/// 设置窗口比例锁定规则 (C152) 的边界测试:
/// 默认尺寸下的侧栏/面板宽度, 缩放时比例恒定, 长标签不挤压的下限兜底,
/// 以及非法宽度输入。
private enum SettingsWindowMetricsFailure: Error, CustomStringConvertible {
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
        throw SettingsWindowMetricsFailure.expectation(message)
    }
}

struct SettingsWindowMetricsHarness {
    static func main() throws {
        try defaultSize()
        try lockedRatio()
        try narrowerThanLegacy()
        try monotonicGrowth()
        try degenerateInputs()
        try subscriptionCategoryTitleAndSettingsPolicy()
        try subscriptionAccountPlanAndQuotaDigest()
        try googleOneQuotaRows()
        try generalBentoSidebarConvergenceAndWelcomePath()
        try codebuddyLocalShellPresentationCases()
        print("SettingsWindowMetrics tests passed: 9")
    }

    /// 默认 1000pt 内容宽度: 侧栏 176pt, 右侧面板保持 823pt.
    private static func defaultSize() throws {
        let width = SettingsWindowMetrics.defaultContentWidth
        try expect(width == 1000, "默认内容宽度应保持 1000pt, 实际 \(width)")
        try expect(
            SettingsWindowMetrics.defaultContentHeight == 680,
            "默认内容高度应保持 680pt"
        )
        try expect(
            SettingsWindowMetrics.sidebarWidth(forContentWidth: width) == 176,
            "1000pt 下侧栏应为 176pt, 实际 \(SettingsWindowMetrics.sidebarWidth(forContentWidth: width))"
        )
        try expect(
            SettingsWindowMetrics.paneWidth(forContentWidth: width) == 823,
            "1000pt 下右侧面板应为 823pt, 实际 \(SettingsWindowMetrics.paneWidth(forContentWidth: width))"
        )
    }

    /// 任意支持宽度下侧栏占比都锁定在 17.6% (±1px 取整误差).
    private static func lockedRatio() throws {
        for width in [980, 1000, 1040, 1160, 1280, 1440, 1680, 2048] as [CGFloat] {
            let sidebar = SettingsWindowMetrics.sidebarWidth(forContentWidth: width)
            let deviation = abs(sidebar - width * SettingsWindowMetrics.sidebarWidthRatio)
            try expect(
                deviation <= 0.5,
                "\(width)pt 下侧栏偏离比例 \(deviation)pt (侧栏 \(sidebar))"
            )
            try expect(
                SettingsWindowMetrics.paneWidth(forContentWidth: width) == width - sidebar - 1,
                "\(width)pt 下面板宽度未扣除侧栏与 1pt 分隔线"
            )
        }
        // 逐点核对取整结果, 防止比例常数被静默改动.
        try expect(SettingsWindowMetrics.sidebarWidth(forContentWidth: 1040) == 183, "1040pt 侧栏应为 183pt")
        try expect(SettingsWindowMetrics.sidebarWidth(forContentWidth: 1200) == 211, "1200pt 侧栏应为 211pt")
        try expect(SettingsWindowMetrics.sidebarWidth(forContentWidth: 1500) == 264, "1500pt 侧栏应为 264pt")
    }

    /// 同样是 1040pt 窗口, 侧栏必须比旧固定值 216pt 明显收窄, 右侧面板相应变宽.
    private static func narrowerThanLegacy() throws {
        let sidebar = SettingsWindowMetrics.sidebarWidth(forContentWidth: 1040)
        try expect(sidebar < 216, "1040pt 下侧栏应窄于旧的固定 216pt, 实际 \(sidebar)")
        try expect(
            SettingsWindowMetrics.paneWidth(forContentWidth: 1040) > 823,
            "收窄侧栏后 1040pt 窗口的右侧面板应宽于 823pt"
        )
    }

    /// 窗口放大时侧栏只增不减, 且不与面板宽度相加溢出窗口.
    private static func monotonicGrowth() throws {
        var previous: CGFloat = 0
        for width in stride(from: 900 as CGFloat, through: 2200, by: 40) {
            let sidebar = SettingsWindowMetrics.sidebarWidth(forContentWidth: width)
            try expect(sidebar >= previous, "\(width)pt 下侧栏宽度出现回退")
            try expect(
                sidebar + SettingsWindowMetrics.paneWidth(forContentWidth: width) + 1 == width,
                "\(width)pt 下侧栏与面板之和未填满窗口"
            )
            previous = sidebar
        }
    }

    /// 零宽/负宽/非有限宽度落在可读性下限, 面板宽度归零而不产生负值.
    private static func degenerateInputs() throws {
        let minimum = SettingsWindowMetrics.sidebarMinimumWidth
        for width in [0, -100, CGFloat.nan, CGFloat.infinity] {
            try expect(
                SettingsWindowMetrics.sidebarWidth(forContentWidth: width) == minimum,
                "非法宽度 \(width) 应兜底为 \(minimum)pt"
            )
        }
        try expect(
            SettingsWindowMetrics.paneWidth(forContentWidth: 0) == 0,
            "零宽窗口的面板宽度应为 0"
        )
        try expect(
            SettingsWindowMetrics.paneWidth(forContentWidth: 100) == 0,
            "窄于侧栏下限时面板宽度不应为负"
        )
    }

    /// C288: macOS 设置分类更名（「订阅服务」）、三态单选状态机与出口状态映射断言.
    private static func subscriptionCategoryTitleAndSettingsPolicy() throws {
        try expect(
            SettingsCategory.subscription.title == "订阅服务",
            "macOS 订阅设置分类应更名为「订阅服务」, 实际 \(SettingsCategory.subscription.title)"
        )
        try expect(
            SettingsCategory.general.title == "基础配置"
                && SettingsCategory.agentUsage.title == "模型用量"
                && SettingsCategory.requestLog.title == "请求日志"
                && SettingsCategory.modelPricing.title == "模型计费"
                && SettingsCategory.maintenance.title == "系统维护",
            "macOS 分类名称应为 基础配置 / 模型用量 / 请求日志 / 模型计费 / 系统维护, 实际 \(SettingsCategory.allCases.map(\.title))"
        )

        // 三态单选状态机: 空态下由出口校验切到添加服务必须保持互斥, 不得被强制回退.
        try expect(
            SubscriptionSettingsPolicy.reconcileSelection(.addService, visibleProviders: []) == .addService,
            "空态选中「添加服务」应保持 .addService"
        )
        try expect(
            SubscriptionSettingsPolicy.reconcileSelection(.egress, visibleProviders: []) == .egress,
            "空态选中「出口校验」应保持 .egress"
        )
        try expect(
            SubscriptionSettingsPolicy.reconcileSelection(.provider(.claude), visibleProviders: [.codex, .deepseek])
                == .provider(.codex),
            "当前选中服务被移除后应自动回落到首个可见服务"
        )

        // 出口通道精简状态映射 (去冗余前缀与多行提示)
        let okStatus = SubscriptionSettingsPolicy.channelStatus(
            testing: false,
            routeResult: nil,
            persistedResult: "线路探测匹配 · 198.44.***.*** (US)",
            port: 7897
        )
        try expect(okStatus.level == .ok && !okStatus.isFailed && okStatus.text == "198.44.***.*** (US)", "匹配态文案应去前缀")

        let mismatchStatus = SubscriptionSettingsPolicy.channelStatus(
            testing: false,
            routeResult: nil,
            persistedResult: "出口国家不匹配 · 预期 JP，实测 SG (45.121.***.***)",
            port: 18081
        )
        try expect(
            mismatchStatus.level == .danger && mismatchStatus.isFailed && mismatchStatus.failureTitle == "出口 IP 泄漏",
            "国家不匹配应判定失败并给出「出口 IP 泄漏」标题"
        )

        let pendingStatus = SubscriptionSettingsPolicy.channelStatus(
            testing: false,
            routeResult: nil,
            persistedResult: nil,
            port: 7897
        )
        try expect(pendingStatus.level == .off && !pendingStatus.isFailed && pendingStatus.text == "待探测", "修改端口后应展示精简「待探测」")

        let noPortStatus = SubscriptionSettingsPolicy.channelStatus(
            testing: false,
            routeResult: nil,
            persistedResult: nil,
            port: nil
        )
        try expect(noPortStatus.level == .warn && noPortStatus.isFailed && noPortStatus.text == "未填端口", "空端口应判定失败并展示「未填端口」")

        // 服务级出口角标判定 (结合通道测试与运行时 Collector blocked)
        var groups = EgressCountryGroups()
        try groups.addCountry("US")
        try groups.setProxyPort(7897, for: "US")
        try groups.assign(.codex, to: "US")
        groups.setLastTestResult("线路探测匹配 · 198.44.***.*** (US)", for: "US")

        try groups.addCountry("JP")
        try groups.setProxyPort(18081, for: "JP")
        try groups.assign(.opencodeGo, to: "JP")
        groups.setLastTestResult("出口国家不匹配 · 预期 JP，实测 SG (45.121.***.***)", for: "JP")

        let directState = SubscriptionSettingsPolicy.serviceEgressState(
            for: .deepseek, groups: groups, runtimeEgress: nil
        )
        try expect(directState == .direct, "未分配服务应返回 .direct")

        let usState = SubscriptionSettingsPolicy.serviceEgressState(
            for: .codex, groups: groups, runtimeEgress: nil
        )
        if case .protectedOK(let code, _) = usState {
            try expect(code == "US", "US 受保护服务应返回 .protectedOK(US)")
        } else {
            throw SettingsWindowMetricsFailure.expectation("US 受保护服务状态异常: \(usState)")
        }

        let jpState = SubscriptionSettingsPolicy.serviceEgressState(
            for: .opencodeGo, groups: groups, runtimeEgress: nil
        )
        if case .failed(let code, let title, _) = jpState {
            try expect(code == "JP" && title == "出口 IP 泄漏", "JP 失败服务应返回 .failed 触发 ! 角标")
        } else {
            throw SettingsWindowMetricsFailure.expectation("JP 失败服务状态异常: \(jpState)")
        }

        let runtimeBlocked = EgressPresentationInfo(
            status: .blocked,
            reason: "EGRESS_COUNTRY_MISMATCH",
            expected: "US",
            observed: "CN",
            maskedIp: "114.80.***.***"
        )
        let runtimeFailState = SubscriptionSettingsPolicy.serviceEgressState(
            for: .codex, groups: groups, runtimeEgress: runtimeBlocked
        )
        try expect(runtimeFailState.isFailed, "运行时 Collector 出口阻断必须覆盖通道历史通过态并触发失败")
    }

    private static func googleOneQuotaRows() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func window(_ pool: String, _ slot: String, _ used: Int) -> JSONValue {
            .object(["pool": .string(pool), "windowKey": .string(pool + "_" + slot),
                     "label": .string(slot == "5h" ? "每 5 小时" : "7d"), "usedPercent": .integer(used),
                     "resetsAt": .integer(1_800_003_600)])
        }
        let buckets = [window("third_party", "weekly", 100), window("gemini", "weekly", 98),
                       window("third_party", "5h", 56), window("gemini", "5h", 0)]
        func digest(_ windows: [JSONValue], provider: String = "googleOne") -> AccountQuotaDigest? {
            SubscriptionSettingsPolicy.accountQuotaDigest(from: AgentServiceItem(
                id: "sample", name: "Sample", status: "empty", windows: windows,
                kind: "windows", freshness: "stale", provider: provider
            ), now: now)
        }
        guard let result = digest(buckets), result.poolRows.count == 2 else {
            throw SettingsWindowMetricsFailure.expectation("AGY 应展示两个额度池")
        }
        let rows = result.poolRows
        try expect(result.windows.count == 4 && result.isStaleSnapshot, "四个周期和快照标记均须保留")
        try expect(rows[0].title == "Gemini" && rows[0].fiveHour?.usedPercent == 0
                   && rows[0].weekly?.usedPercent == 98, "Gemini 的零值与周额度不可丢失")
        try expect(rows[1].title == "Claude & GPT" && rows[1].fiveHour?.level == .warning
                   && rows[1].weekly?.usedPercent == 100, "第三方池额度不能被三项上限截断")
        try expect(result.tooltip.contains("每周 已用 100%") && result.tooltip.contains("1h 0m 后重置"),
                   "悬停提示应包含分池数值和 CLI 时间戳")
        let partial = digest([buckets[0]])?.poolRows
        try expect(partial?.count == 1 && partial?.first?.fiveHour == nil, "缺失周期不应补零或跨池借用")
        try expect(digest(buckets, provider: "codex")?.windows.count == 3, "其他服务的摘要规则保持不变")
    }

    /// C288: 账号去前缀、单账号套餐标签精确匹配与纯文字额度摘要 (窗口型 / 余额型 / 阻断快照).
    private static func subscriptionAccountPlanAndQuotaDigest() throws {
        try expect(
            SubscriptionSettingsPolicy.compactAccountName(from: "Codex · 主账号", provider: .codex) == "主账号",
            "应剥离重复 Provider 前缀"
        )

        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-25T14:00:00+08:00")!
        let codexMain = AgentServiceItem(
            id: "codex:main",
            name: "Codex · 主账号",
            status: "ok",
            windows: [
                .object(["label": .string("5小时窗口"), "usedPercent": .double(24), "windowMinutes": .integer(300)]),
                .object(["label": .string("每周窗口"), "usedPercent": .double(68), "windowMinutes": .integer(10080)]),
            ],
            kind: "windows",
            plan: "plus",
            provider: "codex"
        )
        let codexBackup = AgentServiceItem(
            id: "codex:backup",
            name: "Codex · 备用号",
            status: "ok",
            windows: [
                .object(["label": .string("5小时窗口"), "usedPercent": .double(85), "windowMinutes": .integer(300)]),
            ],
            kind: "windows",
            plan: "pro",
            provider: "codex"
        )
        let deepseekBalance = AgentServiceItem(
            id: "deepseek:1",
            name: "DeepSeek · 账号 1",
            status: "ok",
            windows: [],
            kind: "balance",
            balance: 42.8,
            currency: "CNY",
            provider: "deepseek"
        )
        let opencodeBlocked = AgentServiceItem(
            id: "opencode:1",
            name: "OpenCode · 主工作区",
            status: "ok",
            windows: [
                .object(["label": .string("5h"), "usedPercent": .double(38)]),
            ],
            kind: "windows",
            freshness: "stale",
            provider: "opencodeGo",
            egress: EgressPresentationInfo(
                status: .blocked, reason: "EGRESS_COUNTRY_MISMATCH",
                expected: "JP", observed: "SG", maskedIp: "45.121.***.***"
            )
        )
        let services = [codexMain, codexBackup, deepseekBalance, opencodeBlocked]

        let mainMatch = SubscriptionSettingsPolicy.matchingService(
            for: .codex, accountDisplayName: "Codex · 主账号", totalAccountCount: 2, in: services
        )
        let backupMatch = SubscriptionSettingsPolicy.matchingService(
            for: .codex, accountDisplayName: "Codex · 备用号", totalAccountCount: 2, in: services
        )
        try expect(mainMatch?.plan == "plus" && backupMatch?.plan == "pro", "多账号套餐标签应精确归属到各自账号")

        let mainDigest = SubscriptionSettingsPolicy.accountQuotaDigest(from: codexMain, now: fixedNow)
        try expect(mainDigest?.windows.count == 2, "Codex 主账号应输出 2 个窗口摘要")
        try expect(
            mainDigest?.windows[0].label == "5h"
                && mainDigest?.windows[0].usedPercent == 24
                && mainDigest?.windows[0].level == AccountQuotaWindowDigest.Level.normal,
            "24% 应为 normal 色阶"
        )
        try expect(
            mainDigest?.windows[1].label == "每周"
                && mainDigest?.windows[1].usedPercent == 68
                && mainDigest?.windows[1].level == AccountQuotaWindowDigest.Level.warning,
            "68% 应为 warning 色阶"
        )

        let backupDigest = SubscriptionSettingsPolicy.accountQuotaDigest(from: codexBackup, now: fixedNow)
        try expect(backupDigest?.windows[0].level == AccountQuotaWindowDigest.Level.critical, "85% 应为 critical 色阶")

        let dsDigest = SubscriptionSettingsPolicy.accountQuotaDigest(from: deepseekBalance, now: fixedNow)
        try expect(dsDigest?.balanceText == "¥42.80" && (dsDigest?.windows.isEmpty ?? false), "DeepSeek 应返回余额纯文字摘要")

        let ocDigest = SubscriptionSettingsPolicy.accountQuotaDigest(from: opencodeBlocked, now: fixedNow)
        try expect(ocDigest?.isStaleSnapshot == true && (ocDigest?.tooltip.contains("已拦截") ?? false), "出口阻断快照应标记 isStaleSnapshot 并提示已拦截")
    }

    /// T66: CodeBuddy 本机 CLI 壳四态展示、无粘贴/添加账号入口、规则 6 / 7 门禁与账号摘要.
    private static func codebuddyLocalShellPresentationCases() throws {
        let valid = SubscriptionSettingsPolicy.codebuddyLocalPresentation(for: .valid)
        try expect(
            valid.hasAccountRow && valid.accountIsConnected
                && valid.accountStatusText == "已连接" && !valid.forcesSnapshot,
            "valid 应展示已连接账号行"
        )
        try expect(valid.shellTitle == "有效" && !valid.shellIsWarn, "valid 壳状态应为有效")
        try expect(
            !valid.showsAddAccount && !valid.showsPasteEntry,
            "CodeBuddy 不得显示添加账号或粘贴入口"
        )

        let pending = SubscriptionSettingsPolicy.codebuddyLocalPresentation(for: .refreshPending)
        try expect(
            pending.hasAccountRow && !pending.accountIsConnected
                && pending.accountStatusText == "待续期" && pending.forcesSnapshot,
            "refreshPending 应显示待续期账号行并强制快照"
        )
        try expect(
            pending.shellTitle == "待续期" && pending.shellIsWarn
                && pending.shellGuidance == "运行一次 CodeBuddy CLI 即可恢复",
            "refreshPending 壳文案错误"
        )

        let expired = SubscriptionSettingsPolicy.codebuddyLocalPresentation(for: .expired)
        try expect(
            !expired.hasAccountRow && expired.emptyTitle == "登录态已失效"
                && expired.emptyGuidance == "在 CodeBuddy CLI 重新登录",
            "expired 应显示登录失效空态与重新登录引导"
        )
        try expect(
            expired.shellTitle == "登录已失效" && expired.shellIsWarn,
            "expired 壳文案错误"
        )

        let missing = SubscriptionSettingsPolicy.codebuddyLocalPresentation(for: .missing)
        try expect(
            !missing.hasAccountRow
                && missing.emptyTitle == "未检测到本机 CodeBuddy 登录态"
                && missing.emptyGuidance == "在终端登录 CodeBuddy CLI",
            "missing 应显示未登录空态与 CLI 登录引导"
        )
        try expect(
            missing.shellTitle == "未检测到登录" && !missing.shellIsWarn
                && missing.shellGuidance == "在终端登录 CodeBuddy CLI 后点击重新检测",
            "missing 壳文案错误"
        )
        for presentation in [valid, pending, expired, missing] {
            try expect(
                !presentation.showsAddAccount && !presentation.showsPasteEntry,
                "CodeBuddy 任何状态都不得提供凭据留存/粘贴或添加账号入口"
            )
        }

        // 规则 6 / 7 门禁: 可移除无死锁; 仅验证通过项进入仪表盘
        try expect(
            SubscriptionPresentationPolicy.showsProviderRemoval(
                isAdded: true,
                isConfigured: false
            ),
            "CodeBuddy 半添加/未登录状态必须保留移除通道"
        )
        try expect(
            SubscriptionPresentationPolicy.isVerifiedForDashboard(.ok)
                && !SubscriptionPresentationPolicy.isVerifiedForDashboard(.none)
                && !SubscriptionPresentationPolicy.isVerifiedForDashboard(.needsRelogin)
                && !SubscriptionPresentationPolicy.isVerifiedForDashboard(.failed(reason: "x")),
            "仅 verificationStatus == ok 的 CodeBuddy 进入订阅段"
        )

        // 账号行套餐标签与纯文字摘要匹配虚拟账号名「本机 CLI」
        let service = AgentServiceItem(
            id: "codebuddy_codebuddy-cli",
            name: "CodeBuddy",
            status: "ok",
            windows: [
                .object([
                    "label": .string("本周期积分"),
                    "usedPercent": .double(46),
                    "resetsAt": .string("2027-01-15T12:00:00+08:00"),
                    "amountDetail": .object([
                        "usedAmount": .double(5678),
                        "remainingAmount": .double(6667),
                        "currency": .string("credits"),
                    ]),
                ]),
            ],
            kind: "windows",
            plan: "体验版",
            provider: "codebuddy"
        )
        let now = ISO8601DateFormatter().date(from: "2026-12-28T12:00:00+08:00")!
        let matched = SubscriptionSettingsPolicy.matchingService(
            for: .codebuddy,
            accountDisplayName: "本机 CLI",
            totalAccountCount: 1,
            in: [service]
        )
        try expect(matched?.plan == "体验版", "CodeBuddy 账号行应匹配到套餐标签")
        let digest = SubscriptionSettingsPolicy.accountQuotaDigest(from: service, now: now)
        try expect(
            digest?.windows.count == 1
                && digest?.windows[0].label == "本周期积分"
                && digest?.windows[0].usedPercent == 46,
            "CodeBuddy 账号行摘要应为本周期积分 已用 46%"
        )
        try expect(
            digest?.tooltip.contains("本周期积分 已用 46%") == true
                && digest?.tooltip.contains("18 天后") == true,
            "CodeBuddy 摘要 tooltip 应含重置时间: \(digest?.tooltip ?? "nil")"
        )
        try expect(
            ProviderRegistry.descriptor(for: .codebuddy).injectionKind == .codebuddyQuotaAccounts,
            "CodeBuddy Provider 注入形状应为 codebuddyQuotaAccounts"
        )
    }

    /// C293 / C307: macOS 侧栏收敛为 6 项并重排为基础配置 → 订阅服务 → 模型用量 → 模型计费 → 请求日志 → 系统维护.
    private static func generalBentoSidebarConvergenceAndWelcomePath() throws {
        let expected: [SettingsCategory] = [
            .general, .subscription, .agentUsage, .modelPricing, .requestLog, .maintenance,
        ]
        try expect(
            SettingsCategory.allCases == expected,
            "macOS 设置侧栏应收敛为 6 项并重排为基础配置/订阅服务/模型用量/模型计费/请求日志/系统维护, 实际 \(SettingsCategory.allCases.map(\.rawValue))"
        )
        try expect(
            !SettingsCategory.allCases.map(\.title).contains("授权与隐私"),
            "侧栏不应再包含独立「授权与隐私」分类"
        )
        try expect(
            SettingsCategory.allCases.map(\.title) == ["基础配置", "订阅服务", "模型用量", "模型计费", "请求日志", "系统维护"],
            "macOS 侧栏 6 项标题应与 C307 一致, 实际 \(SettingsCategory.allCases.map(\.title))"
        )
        try expect(
            WelcomeCopy.step1ConsentBody.contains("设置 → 基础配置 → 授权与隐私"),
            "首次引导 Step 1 授权撤回路径应同步更新为「设置 → 基础配置 → 授权与隐私」"
        )
    }
}
