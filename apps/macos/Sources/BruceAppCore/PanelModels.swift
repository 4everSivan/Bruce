import Foundation

// 菜单栏 Nothing 面板的 view model 与展示格式化.
// 纯数据与格式化, 不含映射逻辑; 卡片组件只消费这里的 view model.
// 视觉与条件渲染语义以 panel-layout-v8.html 和设计文档 §3 为准.

// MARK: - Agent 配色

/// 面板 agent 配色: 冷色→暖色相邻渐变, 堆叠柱与图例有连续感且互可区分.
/// 色阶贴近 macOS 系统色, 避免高饱和撞色.
package enum PanelAgentColor: String, CaseIterable, Equatable, Sendable {
    /// Kimi Work — 浅蓝青
    case cyan
    /// Kimi Code CLI — 系统蓝
    case blue
    /// Grok — 靛蓝 (介于蓝与紫, 与 Claude 暖色拉开)
    case indigo
    /// Codex — 紫
    case purple
    /// Claude Code — 暖珊瑚 (原 orange 易与散列碰撞重合)
    case coral
    /// ZCode — 青绿
    case mint
    case rose
    /// OpenCode — 系统绿 (8 个已知 agent 配满 7 色后扩的第 8 色)
    case green
    /// CodeBuddy — 系统橙 (第 9 个已知 agent; 与 coral 暖珊瑚拉开明度)
    case orange
    /// DSH (DeepSeek Harness) — 品牌蓝 (第 10 个已知 agent; 取 DeepSeek 官方 #4D6BFE)
    case azure
    /// Antigravity — Google 蓝 (第 11 个已知 agent; 取品牌图标主色)
    case sky

    package var hex: String {
        switch self {
        case .cyan:
            return "#5ac8fa"
        case .blue:
            return "#0a84ff"
        case .indigo:
            return "#6c63ff"
        case .purple:
            return "#bf5af2"
        case .coral:
            return "#ff7a59"
        case .mint:
            return "#40c8e0"
        case .rose:
            return "#ff6482"
        case .green:
            return "#30d158"
        case .orange:
            return "#ff9f0a"
        case .azure:
            return "#4d6bfe"
        case .sky:
            return "#4285f4"
        }
    }

    /// 同 agent 内模型/项目占比条的相邻色阶 (由主色向浅/邻近色过渡, 避免纯透明度重复).
    /// index 0 为主色, 后续逐级变浅并略偏邻近色相.
    package func distributionHex(at index: Int) -> String {
        let shades = Self.distributionShades(for: self)
        return shades[min(max(index, 0), shades.count - 1)]
    }

    /// 已知 agent 固定配色 (冷→暖: work → code → grok → codex → claude;
    /// pi/zcode/opencode/codebuddy/dsh 固定 rose/mint/green/orange/azure, 10 个已知 agent 各占一色);
    /// 未知 agent 用 FNV-1a 散列稳定落到调色板.
    package static func resolve(agentID: String) -> PanelAgentColor {
        switch agentID {
        case "kimi-work":
            return .cyan
        case "kimi-code-cli":
            return .blue
        case "grok":
            return .indigo
        case "codex":
            return .purple
        case "claude-code":
            return .coral
        case "pi":
            return .rose
        case "zcode":
            return .mint
        case "opencode":
            return .green
        case "codebuddy":
            return .orange
        case "dsh":
            return .azure
        case "antigravity":
            return .sky
        default:
            var hash: UInt64 = 0xcbf29ce484222325
            for byte in agentID.utf8 {
                hash ^= UInt64(byte)
                hash &*= 0x100000001b3
            }
            let palette = PanelAgentColor.allCases
            return palette[Int(hash % UInt64(palette.count))]
        }
    }

    /// 每色 4 档占比条色阶: 主色 → 中亮 → 浅 → 极浅, 同色系渐变.
    private static func distributionShades(for color: PanelAgentColor) -> [String] {
        switch color {
        case .cyan:
            return ["#5ac8fa", "#7dd4fb", "#a6e2fc", "#c8edfd"]
        case .blue:
            return ["#0a84ff", "#3d9fff", "#70b8ff", "#a3d0ff"]
        case .indigo:
            return ["#6c63ff", "#8b84ff", "#aaa5ff", "#c9c6ff"]
        case .purple:
            return ["#bf5af2", "#cd7cf5", "#db9ef8", "#e9c0fb"]
        case .coral:
            return ["#ff7a59", "#ff9580", "#ffb0a6", "#ffcbcb"]
        case .mint:
            return ["#40c8e0", "#66d4e6", "#8cdfed", "#b2ebf3"]
        case .rose:
            return ["#ff6482", "#ff839c", "#ffa2b6", "#ffc1d0"]
        case .green:
            return ["#30d158", "#5bda7f", "#8ae6a6", "#b8f1cc"]
        case .orange:
            return ["#ff9f0a", "#ffb340", "#ffcc7a", "#ffe5b3"]
        case .azure:
            return ["#4d6bfe", "#7089ff", "#9aabff", "#c3ccff"]
        case .sky:
            return ["#4285f4", "#6ba1f7", "#94befa", "#bddafc"]
        }
    }

    /// Nothing 主题系列色: 深色为呼吸灯绿 (#4A9E5C) 基色的 5 档绿阶,
    /// 浅色为同序杏色阶 (#D4A843 基色, C221), 与浅色 hero / 热力图同源;
    /// 深色模式亮→暗 (高频 agent 更亮, 黑底可读), 浅色模式深→浅;
    /// 色值与已知 agent 档位来自 `config/brand-registry.json` (C263 三端代码生成),
    /// 未知 agent 沿用 UTF-8 FNV-1a 64 散列稳定落档.
    package static func nothingRampHex(agentID: String, darkMode: Bool) -> String {
        let ramp = darkMode
            ? BrandRegistryGenerated.nothingRampDark
            : BrandRegistryGenerated.nothingRampLight
        let index = BrandRegistryGenerated.nothingAgentTiers[agentID]
            ?? stableTier(agentID: agentID, count: ramp.count)
        return ramp[index]
    }

    /// 未登记 agent 的稳定落档: UTF-8 FNV-1a 64 散列取余, 跨进程与版本不变.
    package static func stableTier(agentID: String, count: Int) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in agentID.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return Int(hash % UInt64(count))
    }
}

// MARK: - 展示格式化

package enum PanelFormat {
    /// token 计数 K/M/B 格式化: 900 -> "900", 9000 -> "9K", 70500 -> "70.5K", 1.2M, 3.53B.
    package static func tokenCount(_ value: Int) -> String {
        if value < 1000 {
            return "\(value)"
        }
        if value < 1_000_000 {
            return trimDecimal(String(format: "%.1f", Double(value) / 1000.0)) + "K"
        }
        if value < 1_000_000_000 {
            return trimDecimal(String(format: "%.1f", Double(value) / 1_000_000.0)) + "M"
        }
        return trimDecimal(String(format: "%.2f", Double(value) / 1_000_000_000.0)) + "B"
    }

    /// 美元转人民币汇率; 暂为固定常量, 后续可做成配置项.
    package static let cnyPerUsd: Double = 7.2

    /// 人民币金额文案: 输入 USD, 按 cnyPerUsd 换算为人民币, 至少两位小数, 最多三位 (如 "¥2.70").
    package static func cnyText(_ usd: Double) -> String {
        let cny = usd * cnyPerUsd
        var text = String(format: "%.3f", cny)
        while text.hasSuffix("0"), text.components(separatedBy: ".").last.map({ $0.count > 2 }) ?? false {
            text.removeLast()
        }
        return "¥" + text
    }

    /// 成本文案: 输入 USD, 按 cnyPerUsd 换算为人民币并加 "≈ " 前缀 (如 "≈ ¥2.70").
    package static func costText(_ usd: Double) -> String {
        "≈ " + cnyText(usd)
    }

    /// 余额文案, 左右排版右侧大数字 (mockup "¥ 38.21").
    package static func balanceText(_ amount: Double, currency: String?) -> String {
        let symbol: String
        switch (currency ?? "CNY").uppercased() {
        case "CNY", "RMB":
            symbol = "¥"
        case "USD":
            symbol = "$"
        case let other:
            symbol = other + " "
        }
        return "\(symbol) \(String(format: "%.2f", amount))"
    }

    /// 余额文案的 Decimal 版 (月度账本金额).
    package static func decimalBalanceText(_ amount: Decimal, currency: String?) -> String {
        balanceText(NSDecimalNumber(decimal: amount).doubleValue, currency: currency)
    }

    /// 行内金额文案 (符号与数字间无空格, 如 "$1.86"), 供进度条内消耗/剩余明细使用 (T41).
    package static func compactBalanceText(_ amount: Double, currency: String?) -> String {
        let symbol: String
        switch (currency ?? "CNY").uppercased() {
        case "CNY", "RMB":
            symbol = "¥"
        case "USD":
            symbol = "$"
        case let other:
            symbol = other + " "
        }
        return "\(symbol)\(String(format: "%.2f", amount))"
    }

    /// Credits 剩余余额文案: 千分位 + 两位小数纯数字 (如 "2,998.12"), 非货币不加符号;
    /// 分隔符固定为半角逗号, 不随 locale 漂移, 保证与 Windows 端 golden 对拍逐字符一致。
    package static func creditsText(_ amount: Double) -> String {
        let formatted = String(format: "%.2f", amount)
        let parts = formatted.components(separatedBy: ".")
        let fraction = parts.count > 1 ? "." + parts[1] : ""
        var digits = parts[0]
        let isNegative = digits.hasPrefix("-")
        if isNegative { digits.removeFirst() }
        var grouped = ""
        while digits.count > 3 {
            grouped = "," + digits.suffix(3) + grouped
            digits.removeLast(3)
        }
        return (isNegative ? "-" : "") + digits + grouped + fraction
    }

    /// 窗口措辞映射: windowMinutes 优先, 其次 collector 规范 label, 其余原样.
    package static func windowLabel(rawLabel: String, windowMinutes: Int?) -> String {
        if let minutes = windowMinutes {
            if approximately(minutes, 300) {
                return "每 5 小时"
            }
            if approximately(minutes, 10080) {
                // Claude 模型专属周窗口 ("每周 Fable/Opus/Sonnet" 带空格后缀) 原样保留,
                // 避免多行周窗口被归一成同一文案后不可区分 (C058);
                // "每周窗口"/裸"每周"以及 Grok Bot 周窗口均归一为「每周」.
                if rawLabel.hasPrefix("每周 ") { return rawLabel }
                return "每周"
            }
            if approximately(minutes, 43200) {
                return "每月"
            }
        }
        switch rawLabel {
        case "5小时窗口":
            return "每 5 小时"
        case "7天窗口", "每周窗口", "共享每周用量", "Grok Bot 每周用量":
            return "每周"
        case "每月窗口":
            return "每月"
        default:
            return rawLabel
        }
    }

    /// 重置时间文案: 当天显示 "HH:mm", 之后显示 "N 天后", 已过期显示 "刷新中".
    ///
    /// 已过期 = 窗口已重置但卡片数据仍属上一窗口 (刷新在途). C037 起与 Windows 端同文案:
    /// 此前写作 "已到期", 与「窗口过期」混淆, 观感上像到点不刷新; 调度侧另有窗口边界
    /// 唤醒 (SubscriptionBoundaryWakePolicy) 保证该状态通常只持续数十秒.
    package static func resetText(
        resetsAt: Date?,
        now: Date,
        calendar: Calendar
    ) -> String {
        guard let resetsAt else {
            return ""
        }
        if resetsAt <= now {
            return "刷新中"
        }
        if calendar.isDate(resetsAt, inSameDayAs: now) {
            let hour = calendar.component(.hour, from: resetsAt)
            let minute = calendar.component(.minute, from: resetsAt)
            return String(format: "%d:%02d", hour, minute)
        }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: resetsAt)
        ).day ?? 0
        return "\(max(days, 1)) 天后"
    }

    private static func approximately(_ value: Int, _ target: Int) -> Bool {
        abs(value - target) <= max(2, target / 50)
    }

    private static func trimDecimal(_ text: String) -> String {
        var str = text
        if str.contains(".") {
            while str.hasSuffix("0") {
                str.removeLast()
            }
            if str.hasSuffix(".") {
                str.removeLast()
            }
        }
        return str
    }
}

// MARK: - 诊断

/// 映射过程产生的可诊断状态; 空数据, error/partial 不得静默吞掉.
package enum PanelDiagnostic: Equatable, Sendable {
    /// 模块 artifact 缺失, 对应卡片为 nil.
    case missingArtifact(module: DashboardModule)
    /// agent 条目状态非 ok (error / not_found / partial).
    case agentIssue(agentID: String, status: String, note: String)
    /// service 条目状态非 ok 但仍展示 (保留 note 供 UI).
    case serviceIssue(serviceID: String, status: String, note: String)
    /// 未授权占位或无可渲染内容的 service 被排除出订阅卡.
    case serviceSkipped(serviceID: String, status: String, note: String)
    /// 单个窗口条目解析失败被丢弃.
    case windowDropped(serviceID: String, reason: String)
    /// agent-usage artifact 存在但 agents 为空.
    case emptyUsageAgents
}

// MARK: - 用量卡

package struct UsageChartSegment: Equatable, Sendable {
    package let agentID: String
    package let color: PanelAgentColor
    package let value: Int

    package init(agentID: String, color: PanelAgentColor, value: Int) {
        self.agentID = agentID
        self.color = color
        self.value = value
    }
}

package struct UsageChartDay: Equatable, Sendable {
    package let date: String
    package let total: Int
    package let totalText: String
    /// 按 agent 堆叠分段, 顺序与图例一致 (artifact agent 顺序).
    package let segments: [UsageChartSegment]

    package init(date: String, total: Int, segments: [UsageChartSegment]) {
        self.date = date
        self.total = total
        self.totalText = PanelFormat.tokenCount(total)
        self.segments = segments
    }
}

package struct UsageLegendItem: Equatable, Sendable {
    package let agentID: String
    package let name: String
    package let color: PanelAgentColor

    package init(agentID: String, name: String, color: PanelAgentColor) {
        self.agentID = agentID
        self.name = name
        self.color = color
    }
}

package struct UsageBreakdownItem: Equatable, Sendable {
    package let label: String
    package let value: Int
    package let valueText: String

    package init(label: String, value: Int) {
        self.label = label
        self.value = value
        self.valueText = PanelFormat.tokenCount(value)
    }

    /// 文本型数值 (如百分比命中率), value 仅占位.
    package init(label: String, valueText: String) {
        self.label = label
        self.value = 0
        self.valueText = valueText
    }
}

// MARK: - 用量档位

/// 总量分档: 驱动用量卡 hero 渐变与背景 tint.
/// 统一绿色阶 (源自 logo 底色 #7D9B76): 今日 <100M / <200M / <300M / <400M /
/// >= 400M 逐级加深, 语义为 sage/moss/fern/pine/forest.
package enum UsageTier: String, Equatable, Sendable {
    case sage
    case moss
    case fern
    case pine
    case forest

    package static func forTotal(_ totalTokens: Int) -> UsageTier {
        switch totalTokens {
        case ..<100_000_000:
            return .sage
        case ..<200_000_000:
            return .moss
        case ..<300_000_000:
            return .fern
        case ..<400_000_000:
            return .pine
        default:
            return .forest
        }
    }

    /// 热力图档位 (1-5), 与 UsageHeatmapCell.level 分档阈值一致.
    package var heatmapLevel: Int {
        switch self {
        case .sage: 1
        case .moss: 2
        case .fern: 3
        case .pine: 4
        case .forest: 5
        }
    }
}

// MARK: - 用量热力图

/// 热力图格子: date + 当日总量 + 绝对用量档位 + 真实日明细 (T55 P1 悬停浮泡).
package struct UsageHeatmapCell: Equatable, Sendable {
    package let date: String
    package let total: Int
    /// 0 = 无量; 1-5 按当日绝对总量 100M 步进分档,
    /// 与 UsageTier sage/moss/fern/pine/forest 一一对应.
    package let level: Int
    /// 当日输入 token (原始口径; 缺缓存拆分时回退展示输入).
    package let input: Int
    /// 当日输出 token.
    package let output: Int
    /// 当日缓存读取 token.
    package let cacheRead: Int
    /// 当日缓存命中率文案 ("XX%"); 缺缓存拆分或分母为 0 时为 nil.
    package let cacheHitRateText: String?
    /// 当日已定价模型汇总费用文案 ("≈ ¥XX.XX"); 缺明细或未定价时为 nil (不估算).
    package let costText: String?

    package init(
        date: String,
        total: Int,
        level: Int,
        input: Int = 0,
        output: Int = 0,
        cacheRead: Int = 0,
        cacheHitRateText: String? = nil,
        costText: String? = nil
    ) {
        self.date = date
        self.total = total
        self.level = level
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheHitRateText = cacheHitRateText
        self.costText = costText
    }
}

/// 热力图周列: 固定 7 格 (周一到周日), nil 为窗口外/未来占位.
package struct UsageHeatmapWeek: Equatable, Sendable {
    package let cells: [UsageHeatmapCell?]

    package init(cells: [UsageHeatmapCell?]) {
        precondition(cells.count == 7, "热力图周列必须 7 格")
        self.cells = cells
    }
}

// MARK: - 按月统计

/// 月度聚合 chip: 月份标签 + 总量文案 + 当月标记; key ("yyyy-MM") 供点击联动模型用量.
package struct UsageMonthlyTotal: Equatable, Sendable {
    /// 月份标签 (如 "7月", 不携带年份).
    package let label: String
    package let totalText: String
    package let isCurrent: Bool
    /// 自然月 key ("yyyy-MM").
    package let key: String

    package init(label: String, totalText: String, isCurrent: Bool, key: String = "") {
        self.label = label
        self.totalText = totalText
        self.isCurrent = isCurrent
        self.key = key
    }
}

/// 半年汇总: 窗口总量 + 月均 (按实际覆盖月数平均).
package struct UsageHalfYearSummary: Equatable, Sendable {
    package let totalText: String
    package let averageText: String

    package init(totalText: String, averageText: String) {
        self.totalText = totalText
        self.averageText = averageText
    }
}

// MARK: - 模型用量

/// 模型用量行: 色点 + 名称 + 份额进度条 + 百分比 + 总量文案.
package struct UsageModelRow: Equatable, Sendable {
    package let name: String
    package let totalText: String
    package let pctText: String
    /// 该模型占所选周期总量的份额 (0-1), 驱动进度条宽度.
    package let share: Double
    package let colorHex: String

    package init(name: String, totalText: String, pctText: String, share: Double, colorHex: String) {
        self.name = name
        self.totalText = totalText
        self.pctText = pctText
        self.share = share
        self.colorHex = colorHex
    }
}

/// 一个统计周期内的模型排行 (已按用量降序).
package struct UsageModelPeriod: Equatable, Sendable {
    package let id: String
    package let label: String
    package let rows: [UsageModelRow]

    package init(id: String, label: String, rows: [UsageModelRow]) {
        self.id = id
        self.label = label
        self.rows = rows
    }
}

/// 模型用量区块: 三档窗口 (本月/3 月/6 月) + 可点击的日历月 (与按月 chips 联动).
package struct UsageModelUsageSection: Equatable, Sendable {
    /// 窗口档位, 固定顺序 [本月, 3 月, 6 月].
    package let tiers: [UsageModelPeriod]
    /// 日历月降序 (最新在前), id 为 "yyyy-MM", 与按月 chip 的 key 对应.
    package let months: [UsageModelPeriod]
    /// 当前自然月 key (默认选中态的月卡).
    package let currentMonthKey: String

    package init(tiers: [UsageModelPeriod], months: [UsageModelPeriod], currentMonthKey: String) {
        self.tiers = tiers
        self.months = months
        self.currentMonthKey = currentMonthKey
    }
}

/// Token 用量卡收起态方案 A4 右侧摘要:
/// 主行显示「缓存命中率 | 今日成本」, 次行显示「较昨日 · 省费 · 本月」(缺失项省略).
package struct UsageCollapsedSummary: Equatable, Sendable {
    /// 缓存命中率文案 ("XX%" 或 "—").
    package let cacheHitRateText: String
    /// 较昨日用量变化 ("↑N%" / "↑999%+" / "↓N%" / "持平"); 缺数据时为 nil.
    package let dayDeltaText: String?
    /// 较昨日是否下降 (仅 "↓N%" 为 true, 驱动暖琥珀预警色).
    package let dayDeltaNegative: Bool
    /// 今日缓存省费人民币文案 ("¥XX.XX"); 无正值节省时为 nil.
    package let cacheSavingsText: String?
    /// 当月累计 Token 文案 (取 monthly 末位 totalText); 无月度数据时为 nil.
    package let monthTotalText: String?

    package init(
        cacheHitRateText: String = "—",
        dayDeltaText: String? = nil,
        dayDeltaNegative: Bool = false,
        cacheSavingsText: String? = nil,
        monthTotalText: String? = nil
    ) {
        self.cacheHitRateText = cacheHitRateText
        self.dayDeltaText = dayDeltaText
        self.dayDeltaNegative = dayDeltaNegative
        self.cacheSavingsText = cacheSavingsText
        self.monthTotalText = monthTotalText
    }
}

package struct UsageHeroViewModel: Equatable, Sendable {
    package let totalTokens: Int
    package let totalTokensText: String
    /// 总成本文案, 定价缺失时为 nil (UI 显示暗淡占位 "—").
    package let costText: String?
    /// 输入 / 输出 / 缓存读取 / 缓存命中率 四格.
    package let breakdown: [UsageBreakdownItem]
    /// 14 日堆叠柱状图数据, 日期升序, 今天在最后.
    package let days: [UsageChartDay]
    package let legend: [UsageLegendItem]
    /// LIVE 呼吸灯: artifact 生成时间在阈值内视为实时.
    package let isLive: Bool
    /// 用量热力图 (全量 daily 窗口, 按周列 × 周日行); 窗口内无数据为空数组.
    package let heatmap: [UsageHeatmapWeek]
    /// 按月聚合 (最近 6 个日历月, 升序, 末位为当月); 窗口内无数据为空数组.
    package let monthly: [UsageMonthlyTotal]
    /// 半年汇总 (窗口总量 + 月均); 窗口内无数据为 nil.
    package let halfYear: UsageHalfYearSummary?
    /// 模型用量区块 (三档窗口 + 日历月联动); 旧版 artifact 无模型月度数据为 nil (区块隐藏).
    package let models: UsageModelUsageSection?
    /// 收起态方案 A4 右侧摘要 (C235).
    package let collapsedSummary: UsageCollapsedSummary
    /// 总量档位 (由 totalTokens 推导), 驱动语义分档.
    package var usageTier: UsageTier {
        UsageTier.forTotal(totalTokens)
    }

    package init(
        totalTokens: Int,
        costText: String?,
        breakdown: [UsageBreakdownItem],
        days: [UsageChartDay],
        legend: [UsageLegendItem],
        isLive: Bool,
        heatmap: [UsageHeatmapWeek] = [],
        monthly: [UsageMonthlyTotal] = [],
        halfYear: UsageHalfYearSummary? = nil,
        models: UsageModelUsageSection? = nil,
        collapsedSummary: UsageCollapsedSummary = UsageCollapsedSummary()
    ) {
        self.totalTokens = totalTokens
        self.totalTokensText = PanelFormat.tokenCount(totalTokens)
        self.costText = costText
        self.breakdown = breakdown
        self.days = days
        self.legend = legend
        self.isLive = isLive
        self.heatmap = heatmap
        self.monthly = monthly
        self.halfYear = halfYear
        self.models = models
        self.collapsedSummary = collapsedSummary
    }
}

// MARK: - 订阅卡

/// T41: 窗口金额明细 (Ollama 现行套餐): 触碰进度条时在条内展示消耗与剩余.
package struct SubscriptionWindowAmountDetail: Equatable, Sendable {
    package let usedAmount: Double
    package let remainingAmount: Double
    package let currency: String

    package init(usedAmount: Double, remainingAmount: Double, currency: String) {
        self.usedAmount = usedAmount
        self.remainingAmount = remainingAmount
        self.currency = currency
    }
}

package struct SubscriptionWindowRow: Equatable, Sendable {
    /// 已映射措辞 (每 5 小时 / 每周 / 每月 / 赠送额度 ...).
    package let label: String
    /// 已用百分比 0...100.
    package let usedPercent: Double
    package let percentText: String
    /// 重置时间文案, 无数据为空串.
    package let resetText: String
    /// collector 标记单独占一行的量条 (如赠送额度).
    package let ownRow: Bool
    /// 原始窗口周期 (分钟), 供折叠态排序; 无数据为 nil.
    package let windowMinutes: Int?
    /// T41: 窗口金额明细 (有值时触碰进度条显示消耗/剩余).
    package let amountDetail: SubscriptionWindowAmountDetail?
    /// T64: 可选双池分组标识 (Google One AI: `"gemini"` / `"third_party"`).
    package let pool: String?

    package init(
        label: String,
        usedPercent: Double,
        resetText: String,
        ownRow: Bool,
        windowMinutes: Int? = nil,
        amountDetail: SubscriptionWindowAmountDetail? = nil,
        pool: String? = nil
    ) {
        self.label = label
        self.usedPercent = usedPercent
        self.percentText = String(format: "%.0f%%", usedPercent)
        self.resetText = resetText
        self.ownRow = ownRow
        self.windowMinutes = windowMinutes
        self.amountDetail = amountDetail
        self.pool = pool
    }

    /// T41/T66: 进度条内展示的「消耗 · 剩余」文案; 无金额明细时为 nil.
    /// currency == credits 时用无货币符号的千分位纯数字 (creditsText), 其余货币保持原格式.
    package var amountDetailText: String? {
        guard let amountDetail else { return nil }
        let isCredits = amountDetail.currency.uppercased() == "CREDITS"
        let used = isCredits
            ? PanelFormat.creditsText(amountDetail.usedAmount)
            : PanelFormat.compactBalanceText(
                amountDetail.usedAmount, currency: amountDetail.currency
            )
        let remaining = isCredits
            ? PanelFormat.creditsText(amountDetail.remainingAmount)
            : PanelFormat.compactBalanceText(
                amountDetail.remainingAmount, currency: amountDetail.currency
            )
        return "消耗 \(used) · 剩余 \(remaining)"
    }
}

package struct BalanceRow: Equatable, Sendable {
    package let label: String
    package let amountText: String
    /// C158: 原始数值, 仅供数字滚动动画判定方向; 展示与无障碍仍以 amountText 为准.
    package let amount: Double
    /// C305: DeepSeek 充值余额文案; 仅带分项的 DeepSeek 余额段有值, 其余为 nil.
    package let toppedUpText: String?
    /// C305: DeepSeek 赠金余额文案; 仅带分项的 DeepSeek 余额段有值, 其余为 nil.
    package let grantedText: String?
    /// C305: DeepSeek is_available; false 表示余额不足, 缺省视为可用.
    package let isAvailable: Bool

    package init(
        amount: Double,
        currency: String?,
        toppedUpAmount: Double? = nil,
        grantedAmount: Double? = nil,
        isAvailable: Bool = true
    ) {
        self.label = "账户余额"
        self.amountText = PanelFormat.balanceText(amount, currency: currency)
        self.amount = amount
        if toppedUpAmount == nil, grantedAmount == nil {
            self.toppedUpText = nil
            self.grantedText = nil
        } else {
            self.toppedUpText = PanelFormat.balanceText(toppedUpAmount ?? amount, currency: currency)
            self.grantedText = PanelFormat.balanceText(grantedAmount ?? 0, currency: currency)
        }
        self.isAvailable = isAvailable
    }

    /// Credits 剩余余额 (Codex; currency=="credits" 判别): 非货币, 千分位 + 两位小数,
    /// 以 section 头部元数据胶囊呈现 (C011); 采集侧归零后不产出, 下一次刷新自然消失。
    package init(creditsBalance amount: Double) {
        self.label = "Credits"
        self.amountText = PanelFormat.creditsText(amount)
        self.amount = amount
        self.toppedUpText = nil
        self.grantedText = nil
        self.isAvailable = true
    }
}

package struct CodexAccountViewModel: Equatable, Sendable {
    package let id: String
    /// 去掉 "Codex · " 前缀的账号名.
    package let name: String
    package let plan: String?
    package let status: String
    package let note: String?
    package let windows: [SubscriptionWindowRow]
    /// 非 ok 状态时显示的上次成功时间文案 ("上次成功 HH:mm"),
    /// 来自保留的旧 capturedAt; ok 状态为 nil.
    package let lastSuccessText: String?
    /// 与 lastSuccessText 同源的真实时间 (T49): 文案不含日期, 跨账号比较先后须用它.
    /// 仅 mac 内部使用, 不进双端对拍契约.
    package let lastSuccessAt: Date?
    /// 账号标记 (例如国外站/国际站标记, 仅在多账号时按需展示).
    package let tag: String?
    package let hasProtectedSnapshot: Bool
    /// T64: 是否为当前本机活跃账号 (Google One AI 首位置顶 + 绿点标识).
    package let isActive: Bool

    package init(
        id: String,
        name: String,
        plan: String?,
        status: String,
        note: String?,
        windows: [SubscriptionWindowRow],
        lastSuccessText: String? = nil,
        lastSuccessAt: Date? = nil,
        tag: String? = nil,
        hasProtectedSnapshot: Bool = false,
        isActive: Bool = false
    ) {
        self.id = id
        self.name = name
        self.plan = plan
        self.status = status
        self.note = note
        self.windows = windows
        self.lastSuccessText = lastSuccessText
        self.lastSuccessAt = lastSuccessAt
        self.tag = tag
        self.hasProtectedSnapshot = hasProtectedSnapshot
        self.isActive = isActive
    }
}

/// 订阅段问题卡呈现 (C246): 刷新失败与出口阻断共用同一紧凑问题卡形态.
/// title 为 failureKind 映射的人话标题, detail 为单行简短原因 (或账号统计),
/// tooltip 承载原始 note / 逐账号原因, 避免长文案撑破单行布局.
package struct SubscriptionIssuePresentation: Equatable, Sendable {
    package let title: String
    package let detail: String
    package let tooltip: String

    package init(title: String, detail: String, tooltip: String) {
        self.title = title
        self.detail = detail
        self.tooltip = tooltip
    }
}

package struct SubscriptionProviderSection: Equatable, Sendable {
    package let id: String
    package let name: String
    package let plan: String?
    /// ok / error / partial; codex 分组取账号中最差状态.
    package let status: String
    /// error/partial 时保留的说明, UI 直接展示.
    package let note: String?
    /// 附加文案 (如 Kimi 加量包余额).
    package let extraText: String?
    package let windows: [SubscriptionWindowRow]
    /// 多账号子卡; 单账号为 nil. 适用于所有 provider (不仅限 codex).
    package let accounts: [CodexAccountViewModel]
    /// 多账号折叠态的窗口摘要; 单账号为 nil.
    package let collapsedWindow: SubscriptionWindowRow?
    /// 余额型条目 (DeepSeek), 排序沉底, 左右排版.
    package let balance: BalanceRow?
    package let accountCountText: String?
    package let egress: EgressPresentationInfo?
    package let hasProtectedSnapshot: Bool
    /// C224: 单账号段的上次成功时间文案 ("上次成功 HH:mm", 仅 freshness=stale);
    /// 多账号段为 nil, 由各账号子卡的 lastSuccessText 呈现.
    package let lastSuccessText: String?
    /// C246: 刷新失败问题卡呈现; nil 表示无失败、空态或已被出口阻断卡接管.
    package let failureIssue: SubscriptionIssuePresentation?

    package init(
        id: String,
        name: String,
        plan: String?,
        status: String,
        note: String?,
        extraText: String?,
        windows: [SubscriptionWindowRow],
        accounts: [CodexAccountViewModel],
        collapsedWindow: SubscriptionWindowRow?,
        balance: BalanceRow?,
        accountCountText: String?,
        egress: EgressPresentationInfo? = nil,
        hasProtectedSnapshot: Bool = false,
        lastSuccessText: String? = nil,
        failureIssue: SubscriptionIssuePresentation? = nil
    ) {
        self.id = id
        self.name = name
        self.plan = plan
        self.status = status
        self.note = note
        self.extraText = extraText
        self.windows = windows
        self.accounts = accounts
        self.collapsedWindow = collapsedWindow
        self.balance = balance
        self.accountCountText = accountCountText
        self.egress = egress
        self.hasProtectedSnapshot = hasProtectedSnapshot
        self.lastSuccessText = lastSuccessText
        self.failureIssue = failureIssue
    }

    /// 是否为多账号 section (>= 2 个账号).
    package var isMultiAccount: Bool {
        accounts.count >= 2
    }

    /// 收起态迷你量条取数: 该 provider 最紧张的窗口
    /// (单账号取 windows, 多账号跨账号取 max usedPercent);
    /// 纯余额型 (无窗口) 为 nil, UI 不出该 provider 的迷你量条.
    package var collapsedPeakWindow: SubscriptionWindowRow? {
        (windows + accounts.flatMap(\.windows)).max(by: { $0.usedPercent < $1.usedPercent })
    }

    /// 徽章取色键: 单账号 section 的 id 可能是带账号后缀的 serviceID
    /// (如 "codex_<hash16>" / "deepseek_<accID>"), 必须归一化为 provider rawValue
    /// 再查品牌色, 否则全部落空为默认灰.
    package var badgeProviderID: String {
        SubscriptionPresentationPolicy.providerID(forServiceID: id)
    }

    /// 单账号便捷构造 (无 accounts, 无 collapsedWindow).
    package init(
        id: String,
        name: String,
        plan: String?,
        status: String,
        note: String?,
        extraText: String?,
        windows: [SubscriptionWindowRow],
        balance: BalanceRow?,
        accountCountText: String?
    ) {
        self.init(
            id: id, name: name, plan: plan, status: status,
            note: note, extraText: extraText, windows: windows,
            accounts: [], collapsedWindow: nil,
            balance: balance, accountCountText: accountCountText
        )
    }
}

package struct SubscriptionViewModel: Equatable, Sendable {
    /// 余额型 provider 已沉底, 其余保持 artifact 顺序.
    package let sections: [SubscriptionProviderSection]
    /// 卡片右上角最后更新时间 ("最后更新 HH:mm"); generatedAt 解析失败为 nil.
    package let updatedText: String?

    package init(sections: [SubscriptionProviderSection], updatedText: String? = nil) {
        self.sections = sections
        self.updatedText = updatedText
    }
}

// MARK: - 逐小时卡 (design/03 规则 36 · T60)

package struct DistributionBar: Equatable, Sendable {
    package let name: String
    package let total: Int
    package let totalText: String
    /// 占本组总量的比例 0...1, 作为量条宽度.
    package let share: Double
    /// 单项估算费用文案 (如 "¥19.98"); 无定价或非模型维度时为 nil (不估算).
    package let costText: String?

    package init(name: String, total: Int, share: Double, costText: String? = nil) {
        self.name = name
        self.total = total
        self.totalText = PanelFormat.tokenCount(total)
        self.share = share
        self.costText = costText
    }
}

/// 单 Agent 或全盘的 4 维 Token 构成与缓存命中率 (T60).
package struct HourlyTokenComposition: Equatable, Sendable {
    package let input: Int
    package let output: Int
    package let cacheRead: Int
    package let cacheCreation: Int
    package let total: Int
    package let inputText: String
    package let outputText: String
    package let cacheReadText: String
    package let cacheCreationText: String
    /// 缓存读取 / (原始输入 + 缓存读取 + 缓存写入); 分母为 0 时为 nil.
    package let cacheHitRate: Double?
    /// 如 "83%" 或 "—".
    package let cacheHitRateText: String

    package static let empty = HourlyTokenComposition(
        input: 0, output: 0, cacheRead: 0, cacheCreation: 0, total: 0
    )

    package init(
        input: Int,
        output: Int,
        cacheRead: Int,
        cacheCreation: Int,
        total: Int
    ) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheCreation = cacheCreation
        self.total = total
        self.inputText = PanelFormat.tokenCount(input)
        self.outputText = PanelFormat.tokenCount(output)
        self.cacheReadText = PanelFormat.tokenCount(cacheRead)
        self.cacheCreationText = PanelFormat.tokenCount(cacheCreation)
        let base = input + cacheRead + cacheCreation
        if base > 0 {
            let rate = Double(cacheRead) / Double(base)
            self.cacheHitRate = rate
            self.cacheHitRateText = String(format: "%.0f%%", rate * 100.0)
        } else {
            self.cacheHitRate = nil
            self.cacheHitRateText = "—"
        }
    }
}

/// 单 Agent 近 14 日逐日柱点 (T60 C3 专属 14 日切换).
package struct HourlyDailyPoint: Equatable, Sendable {
    package let date: String
    package let shortDate: String
    package let weekday: String
    package let total: Int
    package let totalText: String
    package let costText: String?

    package init(
        date: String,
        shortDate: String,
        weekday: String,
        total: Int,
        costText: String? = nil
    ) {
        self.date = date
        self.shortDate = shortDate
        self.weekday = weekday
        self.total = total
        self.totalText = PanelFormat.tokenCount(total)
        self.costText = costText
    }
}

/// 全盘 24 小时堆叠单小时槽位 (T60 A1 24时全员堆叠图).
package struct HourlyStackedSlot: Equatable, Sendable {
    package let hour: Int
    package let label: String
    package let total: Int
    package let totalText: String
    package let segments: [UsageChartSegment]

    package init(hour: Int, total: Int, segments: [UsageChartSegment]) {
        self.hour = hour
        self.label = String(format: "%02d:00", hour)
        self.total = total
        self.totalText = PanelFormat.tokenCount(total)
        self.segments = segments
    }
}

/// 全部总览页 (A1) 跨 Agent 聚合数据 (T60).
package struct HourlyAllSummary: Equatable, Sendable {
    package let totalTokens: Int
    package let totalTokensText: String
    /// 当日全员已定价费用合计 (如 "¥67.91"); 无定价时为 nil.
    package let costText: String?
    /// 当日全员缓存省费合计 (如 "¥42.35"); 无正值节省时为 nil.
    package let cacheSavingsText: String?
    /// 较昨日全员总量变化 ("↑14%" / "↓8%" / "持平"); 缺数据时为 nil.
    package let dayDeltaText: String?
    package let dayDeltaNegative: Bool
    package let tokenComposition: HourlyTokenComposition
    /// 固定 24 小时全员堆叠槽位 (00:00..23:00).
    package let hourlySlots: [HourlyStackedSlot]
    /// 14 日窗口内有定价记录日期的费用文案 ("yyyy-MM-dd" -> "¥XX.XX").
    package let dailyCostByDate: [String: String]
    /// 跨活跃 Agent 聚合的今日项目分布 (Top 3 + 其他).
    package let projects: [DistributionBar]

    package static let empty = HourlyAllSummary(
        totalTokens: 0,
        costText: nil,
        cacheSavingsText: nil,
        dayDeltaText: nil,
        dayDeltaNegative: false,
        tokenComposition: .empty,
        hourlySlots: (0..<24).map { HourlyStackedSlot(hour: $0, total: 0, segments: []) },
        dailyCostByDate: [:],
        projects: []
    )

    package init(
        totalTokens: Int,
        costText: String?,
        cacheSavingsText: String?,
        dayDeltaText: String?,
        dayDeltaNegative: Bool,
        tokenComposition: HourlyTokenComposition,
        hourlySlots: [HourlyStackedSlot],
        dailyCostByDate: [String: String],
        projects: [DistributionBar]
    ) {
        self.totalTokens = totalTokens
        self.totalTokensText = PanelFormat.tokenCount(totalTokens)
        self.costText = costText
        self.cacheSavingsText = cacheSavingsText
        self.dayDeltaText = dayDeltaText
        self.dayDeltaNegative = dayDeltaNegative
        self.tokenComposition = tokenComposition
        self.hourlySlots = hourlySlots
        self.dailyCostByDate = dailyCostByDate
        self.projects = projects
    }
}

package struct HourlyAgentRow: Equatable, Sendable {
    package let agentID: String
    package let name: String
    package let color: PanelAgentColor
    package let todayTotal: Int
    package let todayTotalText: String
    /// 24 点折线 (0-23 时).
    package let points: [Int]
    /// 有模型或项目明细时可展开.
    package let isExpandable: Bool
    /// 模型占比, Top 3 + 其他.
    package let models: [DistributionBar]
    /// 项目分布, Top 3 + 其他.
    package let projects: [DistributionBar]
    /// 占今日全部活跃 Agent 总量的份额 (0...1, T60).
    package let share: Double
    /// 单 Agent 今日估算费用 (如 "¥28.38"); 无定价时为 nil (T60).
    package let costText: String?
    /// 单 Agent 今日缓存省费 (如 "¥20.71"); 无正值节省时为 nil (T60).
    package let cacheSavingsText: String?
    /// 单 Agent 较昨日用量变化 ("↑11%" / "↓6%" / "持平"); 缺数据时为 nil (T60).
    package let dayDeltaText: String?
    package let dayDeltaNegative: Bool
    /// 单 Agent 4 维 Token 构成与缓存命中率 (T60).
    package let tokenComposition: HourlyTokenComposition
    /// 单 Agent 近 14 日逐日走势点 (T60).
    package let dailyPoints: [HourlyDailyPoint]

    package init(
        agentID: String,
        name: String,
        color: PanelAgentColor,
        todayTotal: Int,
        points: [Int],
        models: [DistributionBar],
        projects: [DistributionBar],
        share: Double = 0,
        costText: String? = nil,
        cacheSavingsText: String? = nil,
        dayDeltaText: String? = nil,
        dayDeltaNegative: Bool = false,
        tokenComposition: HourlyTokenComposition = .empty,
        dailyPoints: [HourlyDailyPoint] = []
    ) {
        self.agentID = agentID
        self.name = name
        self.color = color
        self.todayTotal = todayTotal
        self.todayTotalText = PanelFormat.tokenCount(todayTotal)
        self.points = points
        self.isExpandable = !models.isEmpty || !projects.isEmpty
        self.models = models
        self.projects = projects
        self.share = share
        self.costText = costText
        self.cacheSavingsText = cacheSavingsText
        self.dayDeltaText = dayDeltaText
        self.dayDeltaNegative = dayDeltaNegative
        self.tokenComposition = tokenComposition
        self.dailyPoints = dailyPoints
    }
}

package struct HourlyLineViewModel: Equatable, Sendable {
    package let rows: [HourlyAgentRow]
    /// T60 A1 「全部」总览页跨 Agent 聚合快照.
    package let allSummary: HourlyAllSummary

    package init(rows: [HourlyAgentRow], allSummary: HourlyAllSummary = .empty) {
        self.rows = rows
        self.allSummary = allSummary
    }

    /// C212: 今日没有任何 agent 用量.
    package var isEmptyToday: Bool {
        rows.isEmpty
    }

    /// C212: 第一个有模型/项目明细的 agent; 无则 nil.
    package var firstExpandableAgentID: String? {
        rows.first(where: \.isExpandable)?.agentID
    }

    /// 收起态迷你折线: 全 agent 逐小时合计, 固定 24 点 (0-23 时);
    /// 行数据不足 24 点的缺口按 0 计.
    package var collapsedPoints: [Int] {
        (0..<24).map { hour in
            rows.reduce(0) { $0 + ($1.points.indices.contains(hour) ? $1.points[hour] : 0) }
        }
    }

    /// 收起态峰值文案 (如 "峰值 15.6K"); 无数据峰值为 0.
    package var collapsedPeakText: String {
        "峰值 \(PanelFormat.tokenCount(collapsedPoints.max() ?? 0))"
    }
}

// MARK: - 卡片收起状态与布局模式

/// 仪表盘卡片布局模式: stack (纵向级联滚动) vs tabbed (顶栏三图标单卡切换).
package enum DashboardLayoutMode: String, CaseIterable, Equatable, Sendable, Identifiable {
    package var id: String { rawValue }
    /// 纵向瀑布流级联排列 (原版)
    case stack
    /// 顶栏 Tab 单卡切换 (极简新方案)
    case tabbed

    package var displayName: String {
        switch self {
        case .stack:
            return "纵向级联 (滚动)"
        case .tabbed:
            return "顶栏 Tab (单卡)"
        }
    }
}

/// 仪表盘可收起卡片标识; rawValue 作为 UserDefaults 持久化键值.
package enum DashboardCardID: String, CaseIterable, Equatable, Sendable, Identifiable {
    package var id: String { rawValue }
    /// Token 用量卡.
    case usage
    /// 订阅用量卡.
    case subscription
    /// Agent 用量 (逐小时) 卡.
    case hourly

    package var title: String {
        switch self {
        case .usage: return "Token 用量"
        case .subscription: return "订阅与配额"
        case .hourly: return "Agent 活跃"
        }
    }

    /// C276: 顶栏页标题退役 (C271 的 pageTitle 已删除), 页面身份只由三图标与 hover 提示表达.
    package var systemImage: String {
        switch self {
        case .usage: return "chart.bar.xaxis"
        case .subscription: return "creditcard"
        case .hourly: return "waveform.path.ecg"
        }
    }
}

/// C211: ⌘1/2/3 固定卡片快捷键动作.
package enum DashboardShortcutAction: Equatable, Sendable {
    /// Tab 模式: 切到对应页签.
    case selectTab(DashboardCardID)
    /// 纵向级联: 先滚动到卡片, 再切换折叠/展开.
    case toggleCollapsed(DashboardCardID)
    /// 键位无映射或卡片当前不可用 (静默 no-op).
    case none
}

/// C211: 快捷键的纯映射策略; 身份固定, 与 cardOrder 无关.
package enum DashboardShortcutPolicy {
    package static func cardID(for digit: Int) -> DashboardCardID? {
        switch digit {
        case 1: return .usage
        case 2: return .subscription
        case 3: return .hourly
        default: return nil
        }
    }

    package static func action(
        digit: Int,
        layoutMode: DashboardLayoutMode,
        isAvailable: (DashboardCardID) -> Bool
    ) -> DashboardShortcutAction {
        guard let cardID = cardID(for: digit) else {
            return .none
        }
        return action(cardID: cardID, layoutMode: layoutMode, isAvailable: isAvailable)
    }

    package static func action(
        cardID: DashboardCardID,
        layoutMode: DashboardLayoutMode,
        isAvailable: (DashboardCardID) -> Bool
    ) -> DashboardShortcutAction {
        guard isAvailable(cardID) else {
            return .none
        }
        switch layoutMode {
        case .tabbed:
            return .selectTab(cardID)
        case .stack:
            return .toggleCollapsed(cardID)
        }
    }
}

/// C232: 纵向布局快捷键收放的动画编排.
///
/// 鼠标点击卡片标题只在 Button action 里包一条 withAnimation 调 toggle;
/// 快捷键若同时动画滚动与收放, 滚动目标/可用滚动范围会随卡片高度逐帧变化,
/// 与窗口高度动画三方争抢同一时间线. 纵向布局固定为「先无动画定位,
/// 再播放唯一一次高度动画」; 减弱动态效果时连高度动画也直接落值.
package enum DashboardStackShortcutMotion: Equatable, Sendable {
    /// 定位不做动画, 收放播放唯一一次 0.30s 高度动画.
    case instantScrollAnimatedToggle
    /// 定位与收放都不做动画 (motionSuppressed).
    case instantScrollInstantToggle
}

package enum DashboardStackShortcutMotionPolicy {
    package static func motion(motionSuppressed: Bool) -> DashboardStackShortcutMotion {
        motionSuppressed ? .instantScrollInstantToggle : .instantScrollAnimatedToggle
    }
}

// MARK: - 卡片标题行几何 (C233)

/// 卡片左边距与拖拽手柄的几何口径 (C233).
///
/// 拖拽手柄只在收起态出现. 它若占标题行的布局宽度, 标题就得在每次收放时横移让位;
/// 因此手柄固定落在卡片左边距内, 标题全周期停在同一位置. 手柄宽度必须不超过左边距.
package enum DashboardCardHeaderLayout {
    /// 卡片内容左右边距 (pt, C275 380pt 方案 A 收敛至 14), 同时是手柄可用的槽宽 (13 <= 14).
    package static let cardHorizontalPadding: Double = 14
    /// 手柄点阵列间距 (pt).
    package static let handleDotSpacing: Double = 3
    /// 手柄悬停底左右内边距 (pt).
    package static let handleHorizontalPadding: Double = 3

    /// 手柄单点边长: Nothing 方点 2pt.
    package static let handleDotSize: Double = 2

    /// 手柄整体宽度: 两列点 + 列间距 + 左右内边距.
    package static var handleWidth: Double {
        handleDotSize * 2 + handleDotSpacing + handleHorizontalPadding * 2
    }

    /// 手柄是否完整落在卡片左边距内 (不压标题, 不出卡片).
    package static var handleFitsGutter: Bool {
        handleWidth <= cardHorizontalPadding
    }
}

/// C234: 纵向布局快捷键的定位锚 —— 只认卡片标题行, 且只做最小滚动.
///
/// 快捷键收放前的定位若把整张卡片顶到视口上缘 (`scrollTo(card, anchor: .top)`),
/// 面板贴屏幕下沿、内容可滚动时, 即使标题行本来就在视口内也会先瞬时滚走一段,
/// 随后卡片收起、内容变短, 滚动偏移又被逐帧夹回 —— 读起来就是抖一下; 鼠标点击
/// 从不滚动. 这里把定位目标改成盖在卡片顶部的标题行探针: 以不带锚点的
/// `scrollTo(id)` 做最小滚动, 标题行已可见时一像素不动 (与鼠标路径逐帧一致),
/// 只有标题行在视口外时才把它带回来.
package enum DashboardStackShortcutScrollAnchor {
    /// 标题行探针高度 (pt): 卡片上内边距 11 + 标题行 + 下内边距 11, 约等于收起态整卡高度 (C275).
    package static let headerProbeHeight: Double = 40

    /// 标题行探针的滚动标识; 与卡片自身的 `.id(cardID)` 区分开.
    package static func headerID(for cardID: DashboardCardID) -> String {
        "dashboard-card-header-\(cardID.rawValue)"
    }
}

// MARK: - 面板容器

package struct PanelViewModel: Equatable, Sendable {
    package let usage: UsageHeroViewModel?
    package let subscription: SubscriptionViewModel?
    package let hourly: HourlyLineViewModel?
    package let diagnostics: [PanelDiagnostic]
    /// 订阅卡空状态 (C157): 仅当 artifact 存在且 subscription 为 nil 时非 nil.
    package let subscriptionEmpty: SubscriptionEmptyStateViewModel?

    package init(
        usage: UsageHeroViewModel?,
        subscription: SubscriptionViewModel?,
        hourly: HourlyLineViewModel?,
        diagnostics: [PanelDiagnostic],
        subscriptionEmpty: SubscriptionEmptyStateViewModel? = nil
    ) {
        self.usage = usage
        self.subscription = subscription
        self.hourly = hourly
        self.diagnostics = diagnostics
        self.subscriptionEmpty = subscriptionEmpty
    }
}
