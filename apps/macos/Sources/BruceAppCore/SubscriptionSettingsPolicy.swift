import BruceOnboardingCore
import Foundation

// MARK: - macOS「订阅服务」左右分栏三态单选状态机 (C288)

/// 左栏唯一选中态: 服务详情 / 添加服务 / 出口校验三者互斥, 统一驱动右侧工作区.
package enum SubscriptionRailSelection: Hashable, Sendable {
    case provider(SubscriptionProviderID)
    case addService
    case egress
}

// MARK: - 出口通道状态与服务出口角标呈现模型

/// 出口校验通道单行精简状态 (去冗余前缀与多行说明, 修改端口清空旧结果后展示「待探测」).
package struct EgressChannelStatusPresentation: Equatable, Sendable {
    package enum Level: Equatable, Sendable {
        case ok
        case warn
        case danger
        case off
    }

    package let level: Level
    package let text: String
    package let isFailed: Bool
    package let failureTitle: String?

    package init(level: Level, text: String, isFailed: Bool, failureTitle: String? = nil) {
        self.level = level
        self.text = text
        self.isFailed = isFailed
        self.failureTitle = failureTitle
    }
}

/// 单个订阅服务在左栏图标右下角与详情顶部警示条的出口状态判定结果.
package enum SubscriptionServiceEgressState: Equatable, Sendable {
    case direct
    case protectedOK(countryCode: String, tooltip: String)
    case failed(countryCode: String, title: String, detail: String)

    package var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    package var countryCode: String? {
        switch self {
        case .direct: return nil
        case .protectedOK(let code, _): return code
        case .failed(let code, _, _): return code
        }
    }
}

// MARK: - 账号级纯文字额度摘要 (无进度条)

/// 单窗口纯文字额度摘要; 阈值色阶与仪表盘 MeterLevel 保持一致 (<50 常规 / 50-79 警告 / >=80 危急).
package struct AccountQuotaWindowDigest: Equatable, Sendable {
    package enum Level: Equatable, Sendable {
        case normal
        case warning
        case critical

        package init(usedPercent: Double) {
            switch usedPercent {
            case ..<50: self = .normal
            case 50..<80: self = .warning
            default: self = .critical
            }
        }
    }

    package let label: String
    package let usedPercent: Int
    package let resetText: String?
    package let level: Level
    package let pool: String?

    package init(label: String, usedPercent: Int, resetText: String?, level: Level, pool: String? = nil) {
        self.label = label
        self.usedPercent = usedPercent
        self.resetText = resetText
        self.level = level
        self.pool = pool
    }
}

/// 账号行内联纯文字额度摘要: 窗口型或余额型二选一 (无数据返回 nil 静默不占位).
package struct AccountQuotaDigest: Equatable, Sendable {
    /// 一个真实额度池占一行。缺失的周期保留为空，不能补成 0%。
    package struct PoolRow: Equatable, Sendable {
        package let title: String
        package let fiveHour: AccountQuotaWindowDigest?
        package let weekly: AccountQuotaWindowDigest?
    }

    package var poolRows: [PoolRow] {
        SubscriptionCardPolicy.canonicalDualPoolOrder.compactMap { pool in
            let entries = windows.filter { $0.pool == pool }
            guard !entries.isEmpty else { return nil }
            return PoolRow(
                title: pool == "gemini" ? "Gemini" : "Claude & GPT",
                fiveHour: entries.first { $0.label == "5h" },
                weekly: entries.first { $0.label == "每周" }
            )
        }
    }

    package let windows: [AccountQuotaWindowDigest]
    package let balanceText: String?
    package let isStaleSnapshot: Bool

    package init(
        windows: [AccountQuotaWindowDigest] = [],
        balanceText: String? = nil,
        isStaleSnapshot: Bool = false
    ) {
        self.windows = windows
        self.balanceText = balanceText
        self.isStaleSnapshot = isStaleSnapshot
    }

    package var isEmpty: Bool {
        windows.isEmpty && (balanceText?.isEmpty ?? true)
    }

    /// 悬停详细提示 (含各窗口重置文案).
    package var tooltip: String {
        if let balanceText, !balanceText.isEmpty {
            return "余额 \(balanceText)"
        }
        func detail(_ window: AccountQuotaWindowDigest) -> String {
            if let reset = window.resetText, !reset.isEmpty {
                return "\(window.label) 已用 \(window.usedPercent)%（\(reset)）"
            }
            return "\(window.label) 已用 \(window.usedPercent)%"
        }
        let rows = poolRows
        if !rows.isEmpty {
            return rows.map { row in
                row.title + "   " + [row.fiveHour, row.weekly].compactMap { $0 }.map(detail).joined(separator: " · ")
            }.joined(separator: "\n")
        }
        return windows.map(detail).joined(separator: " · ")
    }
}

// MARK: - CodeBuddy 本机 CLI 壳展示模型 (T66 / design/02 规则 19 / 23)

/// CodeBuddy 本机 CLI 壳在各登录态下的唯一展示口径:
/// - 有效 / 待续期: 详情显示只读虚拟账号行 (无「＋ 添加账号」, 无删除账号);
///   待续期摘要强制附「快照」;
/// - 已失效 / 未登录: 详情显示本机 CLI 空态 (登录引导 + 重新检测);
/// - 任何状态都不提供凭据留存、粘贴或导入入口.
package struct CodeBuddyLocalPresentation: Equatable, Sendable {
    package let hasAccountRow: Bool
    package let accountStatusText: String
    package let accountIsConnected: Bool
    package let forcesSnapshot: Bool
    package let emptyTitle: String
    package let emptyGuidance: String
    package let shellTitle: String
    package let shellGuidance: String
    package let shellIsWarn: Bool
    package let showsAddAccount: Bool
    package let showsPasteEntry: Bool
}

package extension SubscriptionSettingsPolicy {
    static func codebuddyLocalPresentation(
        for status: SubscriptionCredentialStatus
    ) -> CodeBuddyLocalPresentation {
        switch status {
        case .valid:
            return CodeBuddyLocalPresentation(
                hasAccountRow: true,
                accountStatusText: "已连接",
                accountIsConnected: true,
                forcesSnapshot: false,
                emptyTitle: "",
                emptyGuidance: "",
                shellTitle: "有效",
                shellGuidance: "只读跟随本机 CodeBuddy CLI 登录态，不保存令牌",
                shellIsWarn: false,
                showsAddAccount: false,
                showsPasteEntry: false
            )
        case .refreshPending:
            return CodeBuddyLocalPresentation(
                hasAccountRow: true,
                accountStatusText: "待续期",
                accountIsConnected: false,
                forcesSnapshot: true,
                emptyTitle: "",
                emptyGuidance: "",
                shellTitle: "待续期",
                shellGuidance: "运行一次 CodeBuddy CLI 即可恢复",
                shellIsWarn: true,
                showsAddAccount: false,
                showsPasteEntry: false
            )
        case .expired:
            return CodeBuddyLocalPresentation(
                hasAccountRow: false,
                accountStatusText: "登录已失效",
                accountIsConnected: false,
                forcesSnapshot: false,
                emptyTitle: "登录态已失效",
                emptyGuidance: "在 CodeBuddy CLI 重新登录",
                shellTitle: "登录已失效",
                shellGuidance: "请在 CodeBuddy CLI 重新登录",
                shellIsWarn: true,
                showsAddAccount: false,
                showsPasteEntry: false
            )
        case .missing, .malformed:
            return CodeBuddyLocalPresentation(
                hasAccountRow: false,
                accountStatusText: "未登录",
                accountIsConnected: false,
                forcesSnapshot: false,
                emptyTitle: "未检测到本机 CodeBuddy 登录态",
                emptyGuidance: "在终端登录 CodeBuddy CLI",
                shellTitle: "未检测到登录",
                shellGuidance: "在终端登录 CodeBuddy CLI 后点击重新检测",
                shellIsWarn: false,
                showsAddAccount: false,
                showsPasteEntry: false
            )
        }
    }
}

extension AppModel {
    /// 新增或停用服务时会清空采集用的 configured 标记，设置页仍应显示本机登录态。
    package func localCLIAccount(for id: SubscriptionProviderID) -> ProviderAccountSummary? {
        let connected: Bool
        switch id {
        case .codebuddy:
            let presentation = SubscriptionSettingsPolicy.codebuddyLocalPresentation(for: codebuddyLocalStatus)
            guard presentation.hasAccountRow else { return nil }
            connected = presentation.accountIsConnected
        case .claude, .grok:
            guard providerAccountSummaries[id]?.isEmpty != false,
                  id == .claude ? claudeLocalAvailable : grokLocalAvailable else { return nil }
            connected = subscriptionProviders[id]?.verificationStatus != .needsRelogin
        default:
            return nil
        }
        return ProviderAccountSummary(
            accountID: id == .codebuddy ? "codebuddy-local-cli" : "local-cli-auto",
            displayName: "本机 CLI",
            authorizationState: connected ? .connected : .needsReauthorization
        )
    }
}

/// 本机探测只决定能否发起定向刷新，额度请求的成功与失败由采集结果呈现。
package struct LocalCLIVerification {
    package let status: SubscriptionVerificationStatus
    package let message: String
    package let tone: FeedbackToastTone

    package init(provider: SubscriptionProviderID, login: SubscriptionCredentialStatus) {
        let name = provider.displayName
        switch login {
        case .refreshPending where provider == .codebuddy:
            status = .ok
            message = "CodeBuddy 登录态待续期，请运行一次 CodeBuddy CLI"
            tone = .warn
        case .expired where provider != .claude:
            status = .needsRelogin
            message = "\(name) 登录态已失效，请在 \(name) CLI 重新登录"
            tone = .warn
        case .missing, .malformed:
            status = .needsRelogin
            message = "未检测到本机 \(name) 登录态，请先在 \(name) CLI 登录"
            tone = .warn
        case .valid, .refreshPending, .expired:
            // C059: Claude 本机凭据即使已过期也尝试查额，由实查 401 判定需重登。
            status = .ok
            message = "已检测到本机 \(name) 登录态，正在刷新额度"
            tone = .info
        }
    }
}

// MARK: - 纯策略集合 (BruceAppCore)

package enum SubscriptionSettingsPolicy {
    /// 协调左栏选中态与当前可见服务列表:
    /// - 停留在 `.addService` / `.egress` 时原样保持, 不被打断;
    /// - 选中的 `.provider(id)` 若已移除, 自动切到首个可见服务; 若已无任何服务则保留原态交由空态视图承载.
    package static func reconcileSelection(
        _ current: SubscriptionRailSelection,
        visibleProviders: [SubscriptionProviderID]
    ) -> SubscriptionRailSelection {
        switch current {
        case .addService, .egress:
            return current
        case .provider(let id):
            if visibleProviders.contains(id) {
                return .provider(id)
            }
            if let first = visibleProviders.first {
                return .provider(first)
            }
            return current
        }
    }

    /// 初始选中态: 有已添加服务时选中首项, 否则落在首个 provider 占位触发空态提示.
    package static func initialSelection(
        visibleProviders: [SubscriptionProviderID]
    ) -> SubscriptionRailSelection {
        if let first = visibleProviders.first {
            return .provider(first)
        }
        return .provider(.claude)
    }

    /// 出口通道单行状态与失败判定 (去冗余前缀与多行提示).
    package static func channelStatus(
        testing: Bool,
        routeResult: String?,
        persistedResult: String?,
        port: UInt16?
    ) -> EgressChannelStatusPresentation {
        if testing {
            return EgressChannelStatusPresentation(
                level: .warn,
                text: "正在探测…",
                isFailed: false
            )
        }
        guard let port, port > 0 else {
            return EgressChannelStatusPresentation(
                level: .warn,
                text: "未填端口",
                isFailed: true,
                failureTitle: "配置无效"
            )
        }
        if let raw = (routeResult ?? persistedResult)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            if raw.hasPrefix("线路探测匹配") {
                let stripped = stripLeadingPrefix(raw, prefixes: ["线路探测匹配 · ", "线路探测匹配·", "线路探测匹配: ", "线路探测匹配："])
                return EgressChannelStatusPresentation(
                    level: .ok,
                    text: stripped.isEmpty ? raw : stripped,
                    isFailed: false
                )
            }
            if raw.hasPrefix("出口国家不匹配") {
                let stripped = stripLeadingPrefix(raw, prefixes: ["出口国家不匹配 · ", "出口国家不匹配·", "出口国家不匹配: ", "出口国家不匹配："])
                return EgressChannelStatusPresentation(
                    level: .danger,
                    text: stripped.isEmpty ? raw : stripped,
                    isFailed: true,
                    failureTitle: "出口 IP 泄漏"
                )
            }
            return EgressChannelStatusPresentation(
                level: .warn,
                text: raw,
                isFailed: true,
                failureTitle: "出口校验失败"
            )
        }
        return EgressChannelStatusPresentation(
            level: .off,
            text: "待探测",
            isFailed: false
        )
    }

    /// 判定单个订阅服务在设置页的出口角标与详情异常条状态.
    /// 同时结合运行时 Collector `EgressPresentationInfo` 与设置页通道持久化探测结果:
    /// 任一来源出现阻断/不匹配/端口缺失均判定为 `.failed`, 触发左栏 `!` 角标与单行警示条.
    package static func serviceEgressState(
        for provider: SubscriptionProviderID,
        groups: EgressCountryGroups,
        runtimeEgress: EgressPresentationInfo?
    ) -> SubscriptionServiceEgressState {
        guard let group = groups.groups.first(where: { $0.providers.contains(provider) }) else {
            return .direct
        }
        let code = group.country.uppercased()

        if let runtimeEgress, runtimeEgress.status == .blocked {
            let detail = runtimeBlockedDetail(for: runtimeEgress, fallbackCountry: code)
            return .failed(
                countryCode: code,
                title: runtimeEgress.cardTitleText,
                detail: detail
            )
        }

        let channel = channelStatus(
            testing: false,
            routeResult: nil,
            persistedResult: group.lastTestResult,
            port: group.proxyPort
        )
        if channel.isFailed {
            return .failed(
                countryCode: code,
                title: channel.failureTitle ?? "出口校验失败",
                detail: channel.text
            )
        }

        let tooltip: String
        if let runtimeEgress, runtimeEgress.status == .allowed {
            tooltip = EgressFlagBadgePolicy.tooltip(for: runtimeEgress)
        } else if channel.level == .ok {
            tooltip = "\(code) · \(channel.text)"
        } else {
            tooltip = "预设出口：\(code)"
        }
        return .protectedOK(countryCode: code, tooltip: tooltip)
    }

    /// 剥离重复的 `<Provider> · ` 前缀, 供右侧账号列表直接展示干净的账号名.
    package static func compactAccountName(
        from displayName: String,
        provider: SubscriptionProviderID
    ) -> String {
        let stripped = ProviderAccountNaming.label(from: displayName, provider: provider)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stripped.isEmpty {
            return stripped
        }
        return displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 在 artifact.services 中按 Provider + 账号显示名定位对应条目 (供单账号套餐标签与额度摘要反查).
    package static func matchingService(
        for provider: SubscriptionProviderID,
        accountDisplayName: String,
        totalAccountCount: Int,
        in services: [AgentServiceItem]
    ) -> AgentServiceItem? {
        let providerServices = services.filter {
            SubscriptionPresentationPolicy.providerID(for: $0) == provider.rawValue
        }
        guard !providerServices.isEmpty else { return nil }

        let targetFull = accountDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetShort = compactAccountName(from: accountDisplayName, provider: provider).lowercased()

        if let exact = providerServices.first(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetFull
        }) {
            return exact
        }
        if let byShort = providerServices.first(where: {
            let candidateShort = SubscriptionPresentationPolicy.accountShortName(
                from: $0.name, providerID: provider.rawValue
            ).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let candidateStripped = compactAccountName(from: $0.name, provider: provider).lowercased()
            return candidateShort == targetShort || candidateStripped == targetShort
        }) {
            return byShort
        }
        if totalAccountCount <= 1 && providerServices.count == 1 {
            return providerServices[0]
        }
        return nil
    }

    /// 从单账号 `AgentServiceItem` 提取纯文字额度摘要 (窗口型或余额型); 无有效数据时返回 nil.
    package static func accountQuotaDigest(
        from service: AgentServiceItem,
        now: Date = Date()
    ) -> AccountQuotaDigest? {
        let isStale = service.egress?.status == .blocked || service.freshness == "stale"
        let isGoogleOne = SubscriptionPresentationPolicy.providerID(for: service) == "googleOne"

        let windows: [AccountQuotaWindowDigest] = service.windows.compactMap { raw in
            guard let object = raw.objectValue,
                  let used = object["usedPercent"]?.doubleValue, used.isFinite else {
                return nil
            }
            let clamped = min(100, max(0, used))
            let rawLabel = (object["label"]?.stringValue ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let windowMinutes = object["windowMinutes"]?.intValue
            var compactLabel = compactWindowLabel(rawLabel: rawLabel, windowMinutes: windowMinutes)
            var pool: String?
            if isGoogleOne {
                let key = object["windowKey"]?.stringValue ?? ""
                pool = object["pool"]?.stringValue ?? SubscriptionCardPolicy.canonicalDualPoolOrder.first {
                    key.hasPrefix($0 + "_")
                }
                if key.hasSuffix("_5h") || windowMinutes == 300 { compactLabel = "5h" }
                if key.hasSuffix("_weekly") || windowMinutes == 10_080 { compactLabel = "每周" }
            }
            let resetText = parseResetText(object: object, isBlocked: service.egress?.status == .blocked, now: now)
            return AccountQuotaWindowDigest(
                label: compactLabel,
                usedPercent: Int(clamped.rounded()),
                resetText: resetText,
                level: AccountQuotaWindowDigest.Level(usedPercent: clamped),
                pool: pool
            )
        }

        if service.kind == "balance" || windows.isEmpty, let balance = service.balance {
            let text = service.currency == "credits"
                ? PanelFormat.creditsText(balance)
                : PanelFormat.compactBalanceText(balance, currency: service.currency)
            let digest = AccountQuotaDigest(
                windows: [],
                balanceText: text,
                isStaleSnapshot: isStale
            )
            return digest.isEmpty ? nil : digest
        }

        guard !windows.isEmpty else { return nil }
        return AccountQuotaDigest(
            windows: isGoogleOne ? windows : Array(windows.prefix(3)),
            balanceText: nil,
            isStaleSnapshot: isStale
        )
    }

    // MARK: - Helpers

    private static func stripLeadingPrefix(_ text: String, prefixes: [String]) -> String {
        for prefix in prefixes where text.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private static func runtimeBlockedDetail(
        for egress: EgressPresentationInfo,
        fallbackCountry: String
    ) -> String {
        let expected = EgressFlagBadgePolicy.normalizedCountryCode(egress.expected) ?? fallbackCountry
        let observed = EgressFlagBadgePolicy.normalizedCountryCode(egress.observed)
        if let observed, observed != expected {
            if let ip = egress.maskedIp, !ip.isEmpty {
                return "预期 \(expected)，实测 \(observed) (\(ip))"
            }
            return "预期 \(expected)，实测 \(observed)"
        }
        if let ip = egress.maskedIp, !ip.isEmpty {
            return "预期 \(expected) · \(ip)"
        }
        return egress.explanation.isEmpty ? "请检查专用代理线路" : egress.explanation
    }

    private static func compactWindowLabel(rawLabel: String, windowMinutes: Int?) -> String {
        if !rawLabel.isEmpty {
            // T66: CodeBuddy 的规范窗口名「本周期积分」含「周」字, 但按月发放, 不得归一成「每周」.
            if rawLabel == "本周期积分" { return rawLabel }
            let lower = rawLabel.lowercased()
            if lower.contains("5h") || rawLabel.contains("5 小时") || rawLabel.contains("5小时") {
                return "5h"
            }
            if lower.contains("7d") || rawLabel.contains("7 天") || rawLabel.contains("7天") {
                return "7d"
            }
            if lower.contains("30d") || rawLabel.contains("30 天") || rawLabel.contains("30天") {
                return "30d"
            }
            if rawLabel.contains("每周") || rawLabel.contains("周") || lower == "weekly" {
                return "每周"
            }
            return rawLabel
        }
        if let minutes = windowMinutes {
            if minutes == 300 { return "5h" }
            if minutes == 10_080 { return "每周" }
            if minutes % 1440 == 0 { return "\(minutes / 1440)d" }
            if minutes % 60 == 0 { return "\(minutes / 60)h" }
        }
        return "额度"
    }

    private static func parseResetText(
        object: [String: JSONValue],
        isBlocked: Bool,
        now: Date
    ) -> String? {
        if isBlocked { return "已拦截" }
        let reset = object["resetsAt"]
        let date = reset?.stringValue.flatMap(ISODate.parse)
            ?? reset?.doubleValue.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        if let resetDate = date {
            let seconds = resetDate.timeIntervalSince(now)
            if seconds <= 0 { return "刷新中" }
            guard let totalMinutes = Int(exactly: (seconds / 60).rounded(.down)) else { return nil }
            let days = totalMinutes / (60 * 24)
            let hours = (totalMinutes % (60 * 24)) / 60
            let mins = totalMinutes % 60
            if days > 0 { return "\(days) 天后重置" }
            if hours > 0 { return "\(hours)h \(mins)m 后重置" }
            return "\(max(1, mins))m 后重置"
        }
        if let rawText = object["resetText"]?.stringValue, !rawText.isEmpty {
            return rawText
        }
        return nil
    }
}
