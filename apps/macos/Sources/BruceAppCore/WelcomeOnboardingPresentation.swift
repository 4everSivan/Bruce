import Foundation
import BruceOnboardingCore

// MARK: - 首次启动欢迎与三步引导向导表现层 (10-首次启动欢迎与引导向导 §4.2, 双端对拍同源)

/// 欢迎向导固定文案与步骤定义. 字面量受 tests/fixtures/welcome-onboarding-parity/cases.json 约束, 与 Windows 对齐.
package enum WelcomeCopy {
    package static let windowTitle = "欢迎使用 Bruce"
    package static let brandSubtitle = "LOCAL-FIRST"
    package static let privacyTitle = "100% 本地只读闭环"
    package static let privacyBody = "不代理对话流量、不修改外部会话数据库（SQLite 强制 mode=ro），凭据仅保存在本机受保护文件（macOS POSIX 0600 / Windows NTFS + DPAPI）。"

    package static let step1NavTitle = "环境扫描与启用"
    package static let step1NavSubtitle = "自动探测本机 Agent 目录"
    package static let step2NavTitle = "订阅额度连接"
    package static let step2NavSubtitle = "可选 · 一键导入或稍后配置"
    package static let step3NavTitle = "外观与快捷唤出"
    package static let step3NavSubtitle = "菜单栏预览 · 主题与快捷键"

    package static let step1Eyebrow = "STEP 01 · WELCOME & LOCAL SCAN"
    package static let step1Title = "欢迎使用 Bruce"
    package static let step1Description = "Bruce 已在后台完成本机只读探测。点击下方主按钮即可一步开启本地 Token 与费用统计，无需逐项翻找设置。"
    package static let step1SectionTitle = "本机 AI Agent 会话源（只读扫描）"
    package static let step1RescanButton = "重新扫描"
    package static let step1ConsentTitle = "一步启用：本地会话统计 + 本机凭据加密存储"
    package static let step1ConsentBody = "只读扫描已发现的 Agent 目录与 CC Switch 数据库（每 30 分钟自动刷新）；订阅凭据统一保存在本机受保护文件（macOS 权限 0600，Windows NTFS 仅当前用户并叠加 DPAPI 加密），不写入任何第三方数据库。可随时在「设置 → 基础配置 → 授权与隐私」撤销。"
    package static let step1PrimaryButton = "启用本地统计并继续 →"

    package static let step2Eyebrow = "STEP 02 · SUBSCRIPTION QUOTA"
    package static let step2OptionalBadge = "可选步骤 · 可随时跳过"
    package static let step2Title = "连接云端订阅额度"
    package static let step2Description = "监控 5 小时滑动窗、周限额与 API 余额预警。若本机已登录 CLI 或 CC Switch，可直接一键只读导入；也可跳过此步，先看本地 Token 统计。"
    package static let step2DiscoveryTitle = "发现本机已登录凭据（免填 Key 一键导入）"
    package static let step2ImportButton = "一键只读导入"
    package static let step2ImportedBadge = "✓ 已导入"
    package static let step2ProvidersSectionTitle = "支持的服务商（11 家）· 也可在「设置 → 订阅额度」随时添加"
    package static let step2BackButton = "← 上一步"
    package static let step2SkipButton = "稍后在设置中配置"
    package static let step2NextButton = "继续 →"

    package static let step3Eyebrow = "STEP 03 · APPEARANCE & SHORTCUT"
    package static let step3Title = "定制你的菜单栏看板"
    package static let step3Description = "完成最后一步外观与热键偏好，点击「完成并打开看板」即刻在菜单栏展开实时监控。"
    package static let step3RingOuterTitle = "菜单栏预览 · 实时用量"
    package static let step3RingOuterSubtitle = "额度环与状态灯随刷新实时更新"
    package static let step3RingInnerTitle = "全局热键 · 随时唤出"
    package static let step3RingInnerSubtitle = "不打断当前工作即可展开看板"
    package static let step3FinishButton = "完成并打开看板 ↵"

    package static let settingsRowTitle = "欢迎与使用引导"
    package static let settingsRowSubtitle = "重新查看三步快速上手向导、本机 Agent 扫描状态与菜单栏预览"
    package static let settingsReopenButton = "重新打开欢迎向导"
}

/// 欢迎向导步骤定义 (1 ~ 3).
package enum WelcomeWizardStep: Int, CaseIterable, Equatable, Sendable {
    case environmentScan = 1
    case subscriptionConnect = 2
    case appearanceAndShortcut = 3

    package var navTitle: String {
        switch self {
        case .environmentScan: return WelcomeCopy.step1NavTitle
        case .subscriptionConnect: return WelcomeCopy.step2NavTitle
        case .appearanceAndShortcut: return WelcomeCopy.step3NavTitle
        }
    }

    package var navSubtitle: String {
        switch self {
        case .environmentScan: return WelcomeCopy.step1NavSubtitle
        case .subscriptionConnect: return WelcomeCopy.step2NavSubtitle
        case .appearanceAndShortcut: return WelcomeCopy.step3NavSubtitle
        }
    }

    /// 方案 B 极简去噪版顶栏紧凑步名 (design/10 R7.1).
    package var compactTitle: String {
        switch self {
        case .environmentScan: return "扫描"
        case .subscriptionConnect: return "订阅"
        case .appearanceAndShortcut: return "外观"
        }
    }
}

/// 双端同源的欢迎向导纯函数表现层 (10-首次启动欢迎与引导向导 §4.2).
package enum WelcomeOnboardingPresentation {

    /// 首启判定纯函数 (与 OnboardingConfiguration.shouldPresentWelcomeOnStartup 同构, 供双端对拍).
    package static func shouldPresentWelcome(
        welcomeCompletedVersion: Int?,
        consentConfirmed: Bool,
        keychainAccessConfigured: Bool
    ) -> Bool {
        WelcomeGate.shouldPresent(
            welcomeCompletedVersion: welcomeCompletedVersion,
            consentConfirmed: consentConfirmed,
            keychainAccessConfigured: keychainAccessConfigured
        )
    }

    /// Step 1 就绪源计数胶囊文案.
    package static func readySourcesSummary(readyCount: Int) -> String {
        if readyCount > 0 {
            return "已发现 \(readyCount) 个就绪源"
        }
        return "暂未发现活跃源（仍可启用）"
    }

    /// Step 3 菜单栏预览条指标读数文案 (联动纯图标开关).
    package static func menuBarPreviewMetricsText(iconOnly: Bool) -> String {
        iconOnly ? "" : "68% / 124K / $1.28"
    }
}

// MARK: - Step 1 本机探测归一化 (design/10 R7.2, T61)

/// Step 1 单列路径探测卡片中的归一化展示项.
package struct WelcomeLocalSourceItem: Equatable, Sendable, Identifiable {
    package let id: String
    package let name: String
    /// 对应 `AgentBrandPalette` 的 agentID; 非 Agent 数据源 (如 CC Switch) 为 nil.
    package let agentID: String?
    package let brandHex: String
    package let pathHint: String
    /// 可选轻量角标 (如 Antigravity 的 "CLI · IDE").
    package let subBadge: String?
    package let isReady: Bool
    package let isDatabase: Bool

    package init(
        id: String,
        name: String,
        agentID: String?,
        brandHex: String,
        pathHint: String,
        subBadge: String? = nil,
        isReady: Bool,
        isDatabase: Bool = false
    ) {
        self.id = id
        self.name = name
        self.agentID = agentID
        self.brandHex = brandHex
        self.pathHint = pathHint
        self.subBadge = subBadge
        self.isReady = isReady
        self.isDatabase = isDatabase
    }
}

/// 将 `LocalDependencyScanner` 返回的原始探针列表归一化为 Step 1 展示项:
/// - 合并 `Antigravity CLI` 与 `Antigravity IDE` 双根为单条 `Antigravity` (`CLI · IDE`), 任一根 `.available` 即就绪;
/// - 探针缺失或未扫描完成时全部保持 `isReady = false`, 严禁伪造 `.available` 兜底;
/// - 保持稳定展示顺序, 并在默认收起态仅展示已就绪项、展开态将已就绪项置前以消除跳动.
package enum WelcomeLocalSourceNormalizer {
    private struct SourceDescriptor {
        let id: String
        let name: String
        let agentID: String?
        let brandHex: String
        let pathHint: String
        let subBadge: String?
        let isDatabase: Bool
        let probeNames: Set<String>
    }

    private static let canonicalDescriptors: [SourceDescriptor] = [
        SourceDescriptor(
            id: "claude-code", name: "Claude Code", agentID: "claude-code",
            brandHex: "#D97757", pathHint: "~/.claude/projects", subBadge: nil,
            isDatabase: false, probeNames: ["Claude Code"]
        ),
        SourceDescriptor(
            id: "codex", name: "Codex CLI", agentID: "codex",
            brandHex: "#10A37F", pathHint: "~/.codex/sessions", subBadge: nil,
            isDatabase: false, probeNames: ["Codex CLI"]
        ),
        SourceDescriptor(
            id: "antigravity", name: "Antigravity", agentID: "antigravity",
            brandHex: "#4F46E5", pathHint: "~/.gemini/antigravity{,-cli}/brain",
            subBadge: "CLI · IDE", isDatabase: false,
            probeNames: ["Antigravity CLI", "Antigravity IDE", "Antigravity"]
        ),
        SourceDescriptor(
            id: "kimi-code-cli", name: "Kimi Code CLI", agentID: "kimi-code-cli",
            brandHex: "#4C9CFF", pathHint: "~/.kimi-code/sessions", subBadge: nil,
            isDatabase: false, probeNames: ["Kimi Code CLI"]
        ),
        SourceDescriptor(
            id: "opencode", name: "OpenCode", agentID: "opencode",
            brandHex: "#A855F7", pathHint: "opencode.db (mode=ro)", subBadge: nil,
            isDatabase: false, probeNames: ["OpenCode"]
        ),
        SourceDescriptor(
            id: "kimi-work", name: "Kimi Work", agentID: "kimi-work",
            brandHex: "#4C9CFF", pathHint: "Application Support/kimi-desktop", subBadge: nil,
            isDatabase: false, probeNames: ["Kimi Work"]
        ),
        SourceDescriptor(
            id: "zcode", name: "ZCode", agentID: "zcode",
            brandHex: "#6366F1", pathHint: "~/.zcode/cli/db/db.sqlite", subBadge: nil,
            isDatabase: false, probeNames: ["ZCode"]
        ),
        SourceDescriptor(
            id: "codebuddy", name: "CodeBuddy", agentID: "codebuddy",
            brandHex: "#5B3DF5", pathHint: "~/.codebuddy/projects", subBadge: nil,
            isDatabase: false, probeNames: ["CodeBuddy"]
        ),
        SourceDescriptor(
            id: "dsh", name: "DSH", agentID: "dsh",
            brandHex: "#4D6BFE", pathHint: "~/.dsh/sessions", subBadge: nil,
            isDatabase: false, probeNames: ["DSH"]
        ),
        SourceDescriptor(
            id: "pi", name: "Pi", agentID: "pi",
            brandHex: "#EC4899", pathHint: "~/.pi/agent/sessions", subBadge: nil,
            isDatabase: false, probeNames: ["Pi"]
        ),
        SourceDescriptor(
            id: "cc-switch", name: "CC Switch", agentID: nil,
            brandHex: "#0EA5E9", pathHint: "~/.cc-switch/cc-switch.db (mode=ro)", subBadge: nil,
            isDatabase: true,
            probeNames: [SQLiteSchemaProfile.ccSwitch.displayName, "CC Switch"]
        ),
    ]

    /// 将原始探针数组归一化为无重复、已聚合 Antigravity 双根的展示列表.
    package static func normalize(probes: [DependencyProbe]?) -> [WelcomeLocalSourceItem] {
        let rawProbes = probes ?? []
        var consumedNames: Set<String> = []
        var items: [WelcomeLocalSourceItem] = []

        for descriptor in canonicalDescriptors {
            let matching = rawProbes.filter { probe in
                guard let detail = probe.detail else { return false }
                return descriptor.probeNames.contains(detail)
            }
            for probe in matching {
                if let detail = probe.detail {
                    consumedNames.insert(detail)
                }
            }
            let isReady = matching.contains { $0.status == .available }
            items.append(WelcomeLocalSourceItem(
                id: descriptor.id,
                name: descriptor.name,
                agentID: descriptor.agentID,
                brandHex: descriptor.brandHex,
                pathHint: descriptor.pathHint,
                subBadge: descriptor.subBadge,
                isReady: isReady,
                isDatabase: descriptor.isDatabase
            ))
        }

        // 保留未来新增但尚未登记在 canonicalDescriptors 的本机探针, 不静默丢弃.
        for probe in rawProbes {
            guard let detail = probe.detail, !detail.isEmpty, !consumedNames.contains(detail) else {
                continue
            }
            consumedNames.insert(detail)
            items.append(WelcomeLocalSourceItem(
                id: "extra:\(detail)",
                name: detail,
                agentID: nil,
                brandHex: "#64748B",
                pathHint: probe.kind == .sqliteDatabase ? "SQLite (mode=ro)" : "本机会话目录",
                subBadge: nil,
                isReady: probe.status == .available,
                isDatabase: probe.kind == .sqliteDatabase
            ))
        }

        return items
    }

    /// 统计已就绪源数量.
    package static func readyCount(in items: [WelcomeLocalSourceItem]) -> Int {
        items.reduce(0) { $0 + ($1.isReady ? 1 : 0) }
    }

    /// 计算当前卡片应展示的切片:
    /// - 收起态仅返回已就绪项;
    /// - 展开态保持已就绪项在前、未安装项在后, 避免展开/收起时顶部已就绪行跳动.
    package static func visibleItems(
        from items: [WelcomeLocalSourceItem],
        showAll: Bool
    ) -> [WelcomeLocalSourceItem] {
        let ready = items.filter(\.isReady)
        if !showAll {
            return ready
        }
        let missing = items.filter { !$0.isReady }
        return ready + missing
    }
}

// MARK: - 右侧实景活体看板预览模型构建器 (design/10 R7.5, T61)

/// 为右侧 380pt 实景活体看板提供真实 `PanelViewModel` 快照:
/// - 优先消费真实采集数据;
/// - Step 1 未激活时呈现待机态 (0 / —), 激活后若真实扫描尚未返回则以确定性示例数据平滑填充;
/// - 订阅段优先映射用户已导入/配置的服务商, 实时点亮预览;
/// - 级联模式裁剪按月与热力图以在 840×540 内单屏完整呈现三卡, 单卡模式保留完整细节.
package enum WelcomeDashboardPreviewBuilder {

    package struct PreviewSnapshot: Equatable, Sendable {
        package let usageStack: UsageHeroViewModel
        package let usageTabbed: UsageHeroViewModel
        package let subscription: SubscriptionViewModel
        package let hourly: HourlyLineViewModel
        package let runningAgentCount: Int
        package let menuBarQuotaRatio: Double
        package let menuBarMetricsText: String
    }

    package static func build(
        livePanel: PanelViewModel,
        activated: Bool,
        connectedProviderIDs: [SubscriptionProviderID],
        readyAgentIDs: [String]
    ) -> PreviewSnapshot {
        let usageTabbed = buildUsage(live: livePanel.usage, activated: activated, includeExtended: true)
        let usageStack = buildUsage(live: livePanel.usage, activated: activated, includeExtended: false)
        let subscription = buildSubscription(
            live: livePanel.subscription,
            connectedProviderIDs: connectedProviderIDs
        )
        let hourly = buildHourly(
            live: livePanel.hourly,
            activated: activated,
            readyAgentIDs: readyAgentIDs
        )
        let runningCount: Int
        if activated {
            let liveRunning = livePanel.hourly?.rows.filter { $0.todayTotal > 0 }.count ?? 0
            runningCount = liveRunning > 0 ? liveRunning : max(1, readyAgentIDs.count)
        } else {
            runningCount = 0
        }

        let quotaRatio = resolveQuotaRatio(
            subscription: subscription,
            hasConnectedProviders: !connectedProviderIDs.isEmpty
        )
        let metricsText: String
        if activated {
            let pct = Int((quotaRatio * 100).rounded())
            let costCompact = (usageStack.costText ?? "¥9.22").replacingOccurrences(of: "≈ ", with: "")
            metricsText = "\(pct)% / \(usageStack.totalTokensText) / \(costCompact)"
        } else {
            metricsText = "Bruce"
        }

        return PreviewSnapshot(
            usageStack: usageStack,
            usageTabbed: usageTabbed,
            subscription: subscription,
            hourly: hourly,
            runningAgentCount: runningCount,
            menuBarQuotaRatio: quotaRatio,
            menuBarMetricsText: metricsText
        )
    }

    private static func buildUsage(
        live: UsageHeroViewModel?,
        activated: Bool,
        includeExtended: Bool
    ) -> UsageHeroViewModel {
        if activated, let live, live.totalTokens > 0 {
            if includeExtended {
                return live
            }
            return UsageHeroViewModel(
                totalTokens: live.totalTokens,
                costText: live.costText,
                breakdown: live.breakdown,
                days: live.days,
                legend: live.legend,
                isLive: live.isLive,
                heatmap: [],
                monthly: [],
                halfYear: nil,
                models: nil,
                collapsedSummary: live.collapsedSummary
            )
        }

        if !activated {
            return UsageHeroViewModel(
                totalTokens: 0,
                costText: nil,
                breakdown: [
                    UsageBreakdownItem(label: "输入", value: 0),
                    UsageBreakdownItem(label: "输出", value: 0),
                    UsageBreakdownItem(label: "缓存读取", value: 0),
                    UsageBreakdownItem(label: "缓存命中率", valueText: "—"),
                ],
                days: [],
                legend: [],
                isLive: false,
                heatmap: [],
                monthly: [],
                halfYear: nil,
                models: nil,
                collapsedSummary: UsageCollapsedSummary(cacheHitRateText: "—")
            )
        }

        let sampleMonthly: [UsageMonthlyTotal] = includeExtended ? [
            UsageMonthlyTotal(label: "10月", totalText: "3.12B", isCurrent: false, key: "2026-10"),
            UsageMonthlyTotal(label: "11月", totalText: "4.65B", isCurrent: false, key: "2026-11"),
            UsageMonthlyTotal(label: "12月", totalText: "5.24B", isCurrent: true, key: "2026-12"),
        ] : []

        let sampleHalfYear: UsageHalfYearSummary? = includeExtended
            ? UsageHalfYearSummary(totalText: "13.01B", averageText: "4.34B")
            : nil

        let sampleHeatmap: [UsageHeatmapWeek] = includeExtended ? makeSampleHeatmap() : []

        return UsageHeroViewModel(
            totalTokens: 124_300_000,
            costText: "≈ ¥9.22",
            breakdown: [
                UsageBreakdownItem(label: "输入", value: 3_200_000),
                UsageBreakdownItem(label: "输出", value: 480_000),
                UsageBreakdownItem(label: "缓存读取", value: 120_620_000),
                UsageBreakdownItem(label: "缓存命中率", valueText: "97%"),
            ],
            days: [],
            legend: [],
            isLive: true,
            heatmap: sampleHeatmap,
            monthly: sampleMonthly,
            halfYear: sampleHalfYear,
            models: nil,
            collapsedSummary: UsageCollapsedSummary(
                cacheHitRateText: "97%",
                dayDeltaText: "↑12%",
                dayDeltaNegative: false,
                cacheSavingsText: "¥6.05",
                monthTotalText: "5.24B"
            )
        )
    }

    private static func buildSubscription(
        live: SubscriptionViewModel?,
        connectedProviderIDs: [SubscriptionProviderID]
    ) -> SubscriptionViewModel {
        let liveSections = live?.sections ?? []
        var result: [SubscriptionProviderSection] = []
        var usedProviderIDs: Set<String> = []

        // 1. 优先展示真实已拉取且在已连集合内的段
        for section in liveSections where result.count < 2 {
            result.append(section)
            usedProviderIDs.insert(section.badgeProviderID)
        }

        // 2. 用户刚在 Step 2 导入/连接但尚未拉回真实额度时, 立即点亮对应服务商预览段
        for provider in connectedProviderIDs where result.count < 2 {
            guard !usedProviderIDs.contains(provider.rawValue) else { continue }
            result.append(sampleSection(for: provider))
            usedProviderIDs.insert(provider.rawValue)
        }

        // 3. 若用户尚未连接任何服务, 用 Claude + ChatGPT 两段呈现真实 T49 并列版式
        for fallback in [SubscriptionProviderID.claude, .codex] where result.count < 2 {
            guard !usedProviderIDs.contains(fallback.rawValue) else { continue }
            result.append(sampleSection(for: fallback))
            usedProviderIDs.insert(fallback.rawValue)
        }

        return SubscriptionViewModel(sections: result, updatedText: live?.updatedText)
    }

    private static func sampleSection(for provider: SubscriptionProviderID) -> SubscriptionProviderSection {
        switch provider {
        case .deepseek:
            return SubscriptionProviderSection(
                id: provider.rawValue,
                name: provider.displayName,
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [],
                balance: BalanceRow(amount: 48.20, currency: "CNY"),
                accountCountText: nil
            )
        case .claude:
            return SubscriptionProviderSection(
                id: provider.rawValue,
                name: provider.displayName,
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [
                    SubscriptionWindowRow(label: "每 5 小时", usedPercent: 26, resetText: "14:18", ownRow: false, windowMinutes: 300),
                    SubscriptionWindowRow(label: "每周", usedPercent: 14, resetText: "5 天后", ownRow: false, windowMinutes: 10080),
                ],
                balance: nil,
                accountCountText: nil
            )
        case .codex:
            return SubscriptionProviderSection(
                id: provider.rawValue,
                name: provider.displayName,
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [
                    SubscriptionWindowRow(label: "每 5 小时", usedPercent: 38, resetText: "15:40", ownRow: false, windowMinutes: 300),
                    SubscriptionWindowRow(label: "每周", usedPercent: 9, resetText: "5 天后", ownRow: false, windowMinutes: 10080),
                ],
                balance: nil,
                accountCountText: nil
            )
        default:
            return SubscriptionProviderSection(
                id: provider.rawValue,
                name: provider.displayName,
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [
                    SubscriptionWindowRow(label: "每 5 小时", usedPercent: 22, resetText: "15:10", ownRow: false, windowMinutes: 300),
                    SubscriptionWindowRow(label: "每周", usedPercent: 18, resetText: "6 天后", ownRow: false, windowMinutes: 10080),
                ],
                balance: nil,
                accountCountText: nil
            )
        }
    }

    private static func buildHourly(
        live: HourlyLineViewModel?,
        activated: Bool,
        readyAgentIDs: [String]
    ) -> HourlyLineViewModel {
        if activated, let live, !live.rows.isEmpty {
            return live
        }
        let targetIDs = readyAgentIDs.isEmpty
            ? ["claude-code", "codex", "antigravity", "kimi-code-cli"]
            : Array(readyAgentIDs.prefix(4))

        let sampleTotals = [68_400_000, 34_200_000, 14_800_000, 6_900_000]
        let sampleCosts = ["≈ ¥5.04", "≈ ¥2.54", "≈ ¥1.12", "≈ ¥0.52"]
        let totalSum = sampleTotals.prefix(targetIDs.count).reduce(0, +)

        let rows: [HourlyAgentRow] = targetIDs.enumerated().map { idx, agentID in
            let today = activated ? sampleTotals[min(idx, sampleTotals.count - 1)] : 0
            let points = (0..<24).map { hour -> Int in
                guard activated else { return 0 }
                let wave = [2, 1, 0, 0, 0, 1, 3, 5, 9, 12, 10, 7, 6, 11, 15, 18, 13, 9, 11, 14, 16, 9, 5, 3][hour]
                return max(0, wave * max(1, today / 180))
            }
            let name = Self.agentDisplayName(for: agentID)
            let color = PanelAgentColor.resolve(agentID: agentID)
            return HourlyAgentRow(
                agentID: agentID,
                name: name,
                color: color,
                todayTotal: today,
                points: points,
                models: activated ? [
                    DistributionBar(name: "claude-sonnet-4", total: today, share: 1.0, costText: sampleCosts[min(idx, sampleCosts.count - 1)])
                ] : [],
                projects: activated ? [
                    DistributionBar(name: "Bruce", total: today, share: 1.0)
                ] : [],
                share: totalSum > 0 && activated ? Double(today) / Double(totalSum) : 0,
                costText: activated ? sampleCosts[min(idx, sampleCosts.count - 1)] : nil,
                tokenComposition: activated
                    ? HourlyTokenComposition(
                        input: today / 20,
                        output: today / 80,
                        cacheRead: today - today / 16,
                        cacheCreation: 0,
                        total: today
                    )
                    : .empty
            )
        }

        let slots: [HourlyStackedSlot] = (0..<24).map { hour in
            let segs = rows.compactMap { row -> UsageChartSegment? in
                let val = row.points[hour]
                return val > 0 ? UsageChartSegment(agentID: row.agentID, color: row.color, value: val) : nil
            }
            return HourlyStackedSlot(
                hour: hour,
                total: segs.reduce(0) { $0 + $1.value },
                segments: segs
            )
        }

        let summary = HourlyAllSummary(
            totalTokens: activated ? totalSum : 0,
            costText: activated ? "≈ ¥9.22" : nil,
            cacheSavingsText: activated ? "¥6.05" : nil,
            dayDeltaText: activated ? "↑12%" : nil,
            dayDeltaNegative: false,
            tokenComposition: activated
                ? HourlyTokenComposition(
                    input: 3_200_000,
                    output: 480_000,
                    cacheRead: 120_620_000,
                    cacheCreation: 0,
                    total: totalSum
                )
                : .empty,
            hourlySlots: slots,
            dailyCostByDate: [:],
            projects: activated ? [DistributionBar(name: "Bruce", total: totalSum, share: 1.0)] : []
        )

        return HourlyLineViewModel(rows: rows, allSummary: summary)
    }

    private static func resolveQuotaRatio(
        subscription: SubscriptionViewModel,
        hasConnectedProviders: Bool
    ) -> Double {
        let windows = subscription.sections.flatMap(\.windows)
        if !windows.isEmpty {
            let avgRemaining = windows
                .map { max(0, min(100, 100 - $0.usedPercent)) }
                .reduce(0, +) / Double(windows.count)
            return max(0.05, min(1.0, avgRemaining / 100.0))
        }
        return hasConnectedProviders ? 0.76 : 0.72
    }

    private static func makeSampleHeatmap() -> [UsageHeatmapWeek] {
        let pattern = [1, 2, 0, 3, 4, 2, 1, 3, 4, 2, 3, 5, 4, 2, 3, 4, 5, 4]
        return (0..<18).map { weekIdx in
            let cells: [UsageHeatmapCell?] = (0..<7).map { dayIdx in
                let level = pattern[(weekIdx + dayIdx * 3) % pattern.count]
                return UsageHeatmapCell(
                    date: String(format: "2026-12-%02d", max(1, min(26, weekIdx + dayIdx + 1))),
                    total: level * 80_000_000,
                    level: level
                )
            }
            return UsageHeatmapWeek(cells: cells)
        }
    }

    private static func agentDisplayName(for agentID: String) -> String {
        switch agentID {
        case "claude-code": return "Claude Code"
        case "codex": return "Codex"
        case "antigravity": return "Antigravity"
        case "kimi-code-cli": return "Kimi Code"
        case "kimi-work": return "Kimi Work"
        case "opencode": return "OpenCode"
        case "zcode": return "ZCode"
        case "codebuddy": return "CodeBuddy"
        case "dsh": return "DSH"
        case "pi": return "Pi"
        default: return agentID
        }
    }
}
