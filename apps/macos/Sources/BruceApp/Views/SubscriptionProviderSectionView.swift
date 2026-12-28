import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 订阅用量卡的 provider 段: 并列版式 (design/03 规则 32 · T49).
// 40pt 徽章居左, 正文列内额度两两并排; 告警按影响范围分级, 判定全部来自 SubscriptionCardPolicy.

/// 单个 provider 段.
///
/// - 套餐名 (plan) 自 C024 起不在仪表盘展示, 统一在设置中心「订阅额度」行内呈现.
/// - 多账号 (>=2) 默认收起, 每个账号一格; 点名称展开后账号平铺成行.
/// - 头部行尾的定向刷新按钮与名称 + chevron 展开按钮互为兄弟控件, 互不误触.
struct SubscriptionProviderSectionView: View {
    let section: SubscriptionProviderSection
    let isFirst: Bool
    /// 已并入「网络异常」横幅: 本段只保留旧数据外观, 不再单独告警.
    var isInSharedOutage: Bool = false
    /// 非 nil 时头部行尾渲染定向刷新按钮.
    var refreshControl: ProviderRefreshControl? = nil
    var onOpenSettings: () -> Void = {}
    /// 面板可见性: 隐藏时刷新指示回退静态图标, 不挂 ProgressView (C044).
    var panelVisible: Bool = true
    /// C283: 列表存在任一卡片处于拖动/落位态时为 true，隐藏非刷新中卡片的悬停刷新按钮.
    var isDraggingAny: Bool = false
    /// C283: 当前视图是否渲染在瞬态浮出子 NSPanel 中 (浮出副本不响应悬停展开刷新按钮).
    var isFloatingPreview: Bool = false
    /// C283: 指针落在本段左右 10pt 同心外扩区时由外层同步悬停态，保证整槽悬停无死区.
    var isExternallyHovered: Bool = false
    /// C295: 收起态由外层顶卡接管交互时关闭行级悬停高亮与刷新滑槽，避免与顶卡长按排序冲突.
    var isHoverEnabled: Bool = true
    /// C283: 向外层卡片同步本段悬停状态，联动隐去相邻分隔线与维持悬停底色.
    var onHoverChange: (Bool) -> Void = { _ in }
    /// T64: 当前本机活跃账号 ID (用于置顶第 1 位 + 5pt 绿点标识).
    var activeAccountID: String? = nil
    /// T64: 正在切换中的账号 ID (行尾 ⇄ 显示轻量进度态).
    var switchingAccountID: String? = nil
    /// T64 SW-A: 展开态非活跃账号行尾 ⇄ 切换回调 (参数为纯 accountID).
    var onSwitchAccount: ((String) -> Void)? = nil

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var expanded: Bool
    @State private var isSectionHovered: Bool = false
    /// C287: 刷新图标正在补完最后一圈 (640ms) 期间保持悬停槽展开, 避免转到一半收起裁切.
    @State private var isRefreshVisuallySpinning: Bool = false
    /// T54: 多账号展开态可由外层持有 (仪表盘订阅卡可据此渲染一致的浮出副本);
    /// nil 时退回内部 `@State`.
    private let expandedBinding: Binding<Bool>?
    /// T64 D2-B: 双池选中态 (`"gemini"` / `"third_party"`), 支持外层绑定保持浮出副本一致.
    @State private var localSelectedPool: String = "gemini"
    private let selectedPoolBinding: Binding<String>?
    /// 展开态账号列表的自然高度 (C148).
    @State private var accountsHeight: CGFloat = 0
    /// 收起态账号摘要的自然高度 (C148).
    @State private var digestHeight: CGFloat = 0

    init(
        section: SubscriptionProviderSection,
        isFirst: Bool,
        isInSharedOutage: Bool = false,
        refreshControl: ProviderRefreshControl? = nil,
        onOpenSettings: @escaping () -> Void = {},
        panelVisible: Bool = true,
        initiallyExpanded: Bool = false,
        expandedBinding: Binding<Bool>? = nil,
        selectedPoolBinding: Binding<String>? = nil,
        isDraggingAny: Bool = false,
        isFloatingPreview: Bool = false,
        isExternallyHovered: Bool = false,
        isHoverEnabled: Bool = true,
        onHoverChange: @escaping (Bool) -> Void = { _ in },
        activeAccountID: String? = nil,
        switchingAccountID: String? = nil,
        onSwitchAccount: ((String) -> Void)? = nil
    ) {
        self.section = section
        self.isFirst = isFirst
        self.isInSharedOutage = isInSharedOutage
        self.refreshControl = refreshControl
        self.onOpenSettings = onOpenSettings
        self.panelVisible = panelVisible
        self.expandedBinding = expandedBinding
        self.selectedPoolBinding = selectedPoolBinding
        self.isDraggingAny = isDraggingAny
        self.isFloatingPreview = isFloatingPreview
        self.isExternallyHovered = isExternallyHovered
        self.isHoverEnabled = isHoverEnabled
        self.onHoverChange = onHoverChange
        self.activeAccountID = activeAccountID
        self.switchingAccountID = switchingAccountID
        self.onSwitchAccount = onSwitchAccount
        _expanded = State(initialValue: initiallyExpanded)
    }

    // MARK: 派生状态

    private var availablePools: [String] {
        SubscriptionCardPolicy.availablePools(in: section)
    }

    private var hasDualPools: Bool {
        availablePools.count >= 2
    }

    private var selectedPool: String {
        let raw = selectedPoolBinding?.wrappedValue ?? localSelectedPool
        return availablePools.contains(raw) ? raw : (availablePools.first ?? "gemini")
    }

    private func selectPool(_ pool: String) {
        if let selectedPoolBinding {
            selectedPoolBinding.wrappedValue = pool
        } else {
            localSelectedPool = pool
        }
    }

    private var activePoolFilter: String? {
        hasDualPools ? selectedPool : nil
    }

    private var isExpanded: Bool {
        expandedBinding?.wrappedValue ?? expanded
    }

    private func toggleExpanded() {
        if let expandedBinding {
            expandedBinding.wrappedValue.toggle()
        } else {
            expanded.toggle()
        }
    }

    /// 是否为纯余额型 Provider (无周期窗口, 且具备余额数据; 如 DeepSeek).
    private var isBalanceBased: Bool {
        section.windows.isEmpty && !section.isMultiAccount && section.balance != nil
    }

    private var isFullyDown: Bool { SubscriptionCardPolicy.isFullyDown(section) }

    /// 整段染色只用于整个服务都失败; 已并入横幅的段不再染色.
    private var isTinted: Bool { isFullyDown && !isInSharedOutage }

    private var hasContent: Bool {
        isBalanceBased || section.isMultiAccount || !section.windows.isEmpty
    }

    /// 告警行内容: 出口阻断优先, 其次刷新失败 (C246).
    private var issue: SectionIssue? {
        if isInSharedOutage { return nil }
        if let egress = section.egress, egress.status == .blocked {
            let snapshotHint = section.hasProtectedSnapshot ? " · 保持历史快照" : ""
            return SectionIssue(
                title: egress.cardTitleText,
                detail: "已拦截查额以保护账号\(snapshotHint)",
                tooltip: EgressFlagBadgePolicy.tooltip(for: egress),
                retryLabel: "重测"
            )
        }
        return section.failureIssue.map {
            SectionIssue(title: $0.title, detail: $0.detail, tooltip: $0.tooltip, retryLabel: "重试")
        }
    }

    /// 无告警行承载时的段内说明: empty 不是刷新失败, 用次级墨色; error 保留橙色.
    private var note: (text: String, color: Color)? {
        guard issue == nil, !isInSharedOutage, let text = section.note else { return nil }
        switch section.status {
        case "empty": return (text, theme.secondary)
        case "error": return (text, theme.issueInk)
        default: return nil
        }
    }

    /// 40pt 品牌徽章右下角槽位: 告警态 `!` 优先, 放行态展示 14pt 柔化圆形国旗 (C284).
    private var cornerBadge: EgressLogoCornerBadge {
        EgressFlagBadgePolicy.cornerBadge(egress: section.egress, hasIssue: issue != nil)
    }

    // MARK: 骨架

    var body: some View {
        HStack(alignment: .top, spacing: SubscriptionCardLayout.logoGap) {
            ProviderBrandBadge(
                providerID: section.badgeProviderID,
                name: section.name,
                size: SubscriptionCardLayout.logoSize
            )
            .accessibilityHidden(true)
            .modifier(ProviderLogoCornerBadge(
                badge: cornerBadge,
                size: SubscriptionCardLayout.logoSize
            ))

            VStack(alignment: .leading, spacing: 0) {
                head
                if let issue {
                    IssueLine(
                        issue: issue,
                        refreshControl: refreshControl,
                        onOpenSettings: onOpenSettings
                    )
                    .padding(.top, 2)
                }
                if let note {
                    Text(note.text)
                        .font(theme.font(.micro, instrument: .system(size: 10)))
                        .foregroundStyle(note.color)
                        .padding(.top, 3)
                }
                if hasContent {
                    content.padding(.top, 5)
                }
            }
        }
        .padding(.vertical, isTinted ? 7 : 0)
        .background {
            if isTinted {
                RoundedRectangle(cornerRadius: theme.issueRadius, style: .continuous)
                    .fill(theme.issueFill)
                    .padding(.horizontal, -SubscriptionCardLayout.tintOutset)
            }
        }
        .padding(.top, isFirst || !isTinted ? 10 : 6)
        .padding(.bottom, isTinted ? 6 : 10)
        .contentShape(Rectangle())
        .onHover { hovering in
            guard !isFloatingPreview, isHoverEnabled else { return }
            isSectionHovered = hovering
            onHoverChange(hovering)
        }
        .onChange(of: isHoverEnabled) { _, enabled in
            if !enabled, isSectionHovered {
                isSectionHovered = false
                onHoverChange(false)
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible, isSectionHovered {
                isSectionHovered = false
                onHoverChange(false)
            }
        }
    }

    /// C283 / C287 / C295: 悬停折叠显隐 — 刷新进行中或整圈收尾期间常显（移开鼠标也保持可见直到停稳），
    /// 其余仅在允许行悬停、非浮出、非拖动且悬停本卡时展开，未触碰时宽收为 0 不留尾空隙.
    private func showsRefreshSlot(for control: ProviderRefreshControl) -> Bool {
        if control.presentation.showsProgress || isRefreshVisuallySpinning {
            return true
        }
        guard isHoverEnabled, !isFloatingPreview, !isDraggingAny else { return false }
        return isSectionHovered || isExternallyHovered
    }

    // MARK: 头部

    private var head: some View {
        let lastSuccessText = SubscriptionCardPolicy.headerLastSuccessText(
            for: section, isExpanded: isExpanded
        )
        return HStack(spacing: 6) {
            nameControl
            // 余额 (Credits / 货币) 仅在非纯余额型时作为头部元数据胶囊呈现.
            if !isBalanceBased, let balance = section.balance {
                BalanceChip(
                    amountText: balance.amountText,
                    accessibilityText: balance.label,
                    color: Color(hex: ProviderBrandPalette.hex(for: section.badgeProviderID))
                )
                .fixedSize()
            }
            if let accountCountText = section.accountCountText {
                Text(accountCountText)
                    .font(theme.font(.micro, instrument: .system(size: 10)))
                    .foregroundStyle(theme.quiet)
                    .fixedSize()
            }
            if let extraText = section.extraText {
                Text(extraText)
                    .font(theme.font(.micro, instrument: .system(size: 9)))
                    .foregroundStyle(theme.quiet)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            // C224 / T49 / C283 / T64 D2-B:
            // 1) 未悬停且未刷新时刷新按钮宽 0pt 且间距 0pt，[✦ | A\] 切池器紧贴最右缘；
            // 2) 悬停或刷新中时刷新按钮在最右侧 0.16s 平滑滑出，自然左推切池器，展开/切池零抖动。
            HStack(spacing: 0) {
                if let text = lastSuccessText {
                    LastSuccessLabel(text: text)
                }
                if hasDualPools {
                    DualPoolIconSwitcher(
                        selectedPool: selectedPool,
                        isHoverEnabled: isHoverEnabled,
                        onSelect: selectPool
                    )
                    .padding(.leading, lastSuccessText != nil ? 6 : 0)
                }
                if let refreshControl {
                    let showsRefresh = showsRefreshSlot(for: refreshControl)
                    let hasPreceding = lastSuccessText != nil || hasDualPools
                    let leadingGap: CGFloat = (showsRefresh && hasPreceding) ? 6 : 0
                    ProviderRefreshButton(
                        presentation: refreshControl.presentation,
                        action: refreshControl.action,
                        panelVisible: panelVisible,
                        isReorderExcluded: showsRefresh,
                        onVisualSpinningChange: { spinning in
                            isRefreshVisuallySpinning = spinning
                        }
                    )
                    .padding(.leading, leadingGap)
                    .frame(width: showsRefresh ? (14 + leadingGap) : 0, alignment: .trailing)
                    .opacity(showsRefresh ? 1 : 0)
                    .clipped()
                    .allowsHitTesting(showsRefresh)
                    .accessibilityHidden(!showsRefresh)
                    .animation(motionSuppressed ? nil : .easeOut(duration: 0.16), value: showsRefresh)
                }
            }
        }
        .frame(height: 16)
    }

    @ViewBuilder
    private var nameControl: some View {
        if section.isMultiAccount {
            Button {
                toggleExpanded()
            } label: {
                HStack(spacing: 4) {
                    Text(section.name)
                        .font(theme.font(.name, instrument: .system(size: 11, weight: .semibold)))
                        .foregroundStyle(theme.ink)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8))
                        .foregroundStyle(theme.quiet)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityHint(isExpanded ? "收起账号" : "展开账号")
            .subscriptionReorderExcludeControl()
            .dashboardStackReorderExcludeControl(isActive: isHoverEnabled)
        } else {
            Text(section.name)
                .font(theme.font(.name, instrument: .system(size: 11, weight: .semibold)))
                .foregroundStyle(theme.ink)
                .fixedSize()
        }
    }

    // MARK: 正文

    @ViewBuilder
    private var content: some View {
        if section.isMultiAccount {
            multiAccountContent
        } else if isBalanceBased {
            BalanceColumns(section: section)
        } else {
            WindowGrid(
                windows: SubscriptionCardPolicy.filteringPool(activePoolFilter, in: section.windows),
                soleSpansFullWidth: true,
                isStale: section.lastSuccessText != nil,
                panelVisible: panelVisible
            )
        }
    }

    // C148 / T64: 两种状态的正文都保持自然高度, 容器高度只跟当前状态走一个数值,
    // 由 `.animation(value: isExpanded)` 插值 —— 展开与收起都是单向行程, 顶栏零抖动.
    private var multiAccountContent: some View {
        let digests = SubscriptionCardPolicy.accountDigest(
            section.accounts,
            activeAccountID: activeAccountID,
            providerID: section.badgeProviderID,
            pool: activePoolFilter
        )
        return ZStack(alignment: .top) {
            if isExpanded {
                accountRows
                    .padding(.top, 3)
                    .readingNaturalHeight(into: $accountsHeight)
                    .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.20)))
            } else {
                AccountDigestRow(
                    digests: digests,
                    marksFailure: !isFullyDown,
                    panelVisible: panelVisible,
                    pool: activePoolFilter
                )
                .readingNaturalHeight(into: $digestHeight)
                .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.20)))
            }
        }
        .frame(
            height: DashboardSwapHeight.target(measured: isExpanded ? accountsHeight : digestHeight),
            alignment: .top
        )
        .clipShape(SideRelaxedClip(dx: SubscriptionCardLayout.tintOutset))
        .animation(motionSuppressed ? nil : DashboardMotionTiming.contentResizeCurve, value: isExpanded)
    }

    /// 展开态: 活跃账号恒定第 1 位, 账号平铺成行, 与单账号段同列宽; SW-A 非活跃行尾呈 ⇄ 切号.
    private var accountRows: some View {
        let ordered = SubscriptionCardPolicy.orderedAccounts(
            section.accounts,
            activeAccountID: activeAccountID,
            providerID: section.badgeProviderID
        )
        let reasonIDs = isInSharedOutage
            ? []
            : SubscriptionCardPolicy.accountIDsShowingReason(in: section)
        let tintedIDs = isFullyDown
            ? []
            : Set(ordered.filter(SubscriptionCardPolicy.isFailed).map(\.id))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, account in
                let isTintedRow = tintedIDs.contains(account.id)
                let followsTintedRow = index > 0 && tintedIDs.contains(ordered[index - 1].id)
                let isLast = index == ordered.count - 1
                let isActive = SubscriptionCardPolicy.isActiveAccount(
                    account,
                    activeAccountID: activeAccountID,
                    providerID: section.badgeProviderID
                )
                let rawID = SubscriptionCardPolicy.rawAccountID(
                    fromServiceID: account.id,
                    providerID: section.badgeProviderID
                )
                let isSwitching = switchingAccountID.map {
                    $0.caseInsensitiveCompare(rawID) == .orderedSame
                } ?? false
                let anySwitching = switchingAccountID != nil
                let filteredWindows = SubscriptionCardPolicy.filteringPool(
                    activePoolFilter,
                    in: account.windows
                )

                // 每个账号上方一条细线, 与服务名分层; 染色行自带边界, 相邻细线隐去.
                Rectangle()
                    .fill(theme.border)
                    .frame(height: 1)
                    .opacity(isTintedRow || followsTintedRow ? 0 : 1)
                AccountRow(
                    account: account,
                    windows: filteredWindows,
                    isActive: isActive,
                    isTinted: isTintedRow,
                    reason: reasonIDs.contains(account.id)
                        ? SubscriptionCardPolicy.failureReason(for: account)
                        : nil,
                    isSwitching: isSwitching,
                    isSwitchDisabled: anySwitching,
                    isHoverEnabled: isHoverEnabled,
                    onSwitch: (!isActive && onSwitchAccount != nil) ? { onSwitchAccount?(rawID) } : nil,
                    panelVisible: panelVisible
                )
                .padding(.top, isTintedRow ? 1 : 7)
                .padding(.bottom, isLast ? 0 : (isTintedRow ? 1 : 8))
            }
        }
    }
}

// MARK: - 告警行

private struct SectionIssue {
    let title: String
    let detail: String
    /// 原始 note 或逐账号原因.
    let tooltip: String
    let retryLabel: String
}

/// 段内告警行: 标题、原因与「去设置 / 重试」同排; 放不下时原因另起一行, 不截断标题与操作.
private struct IssueLine: View {
    let issue: SectionIssue
    let refreshControl: ProviderRefreshControl?
    let onOpenSettings: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                title
                Rectangle()
                    .fill(theme.issueLine)
                    .frame(width: 1, height: 9)
                detail
                Spacer(minLength: 8)
                actions
            }
            .lineLimit(1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    title.lineLimit(1)
                    Spacer(minLength: 8)
                    actions
                }
                // 极长原因最多两行, 完整内容仍在 tooltip.
                detail.lineLimit(2)
            }
        }
        .foregroundStyle(theme.issueInk)
        .help(issue.tooltip)
    }

    private var title: some View {
        Text(issue.title)
            .font(theme.font(.microStrong, instrument: .system(size: 9.5, weight: .semibold)))
    }

    private var detail: some View {
        Text(issue.detail)
            .font(theme.font(.micro, instrument: .system(size: 9)))
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button("去设置", action: onOpenSettings)
                .buttonStyle(.plain)
            if let refreshControl {
                let isEnabled = refreshControl.presentation.isEnabled
                Rectangle()
                    .fill(theme.issueLine)
                    .frame(width: 1, height: 10)
                Button(issue.retryLabel, action: refreshControl.action)
                    .buttonStyle(.plain)
                    .disabled(!isEnabled)
                    .opacity(isEnabled ? 1 : 0.45)
            }
        }
        .font(theme.font(.microStrong, instrument: .system(size: 9, weight: .medium)))
        .fixedSize()
        .subscriptionReorderExcludeControl()
        .dashboardStackReorderExcludeControl()
    }
}

/// 旧数据的「上次成功 HH:mm」.
private struct LastSuccessLabel: View {
    let text: String

    @Environment(\.theme) private var theme

    var body: some View {
        theme.number(text, size: 10)
            .font(theme.font(.microNumber, instrument: .system(size: 9)))
            .monospacedDigit()
            .foregroundStyle(theme.quiet)
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel("这是上次成功的数据，\(text)")
    }
}

// MARK: - D2-B 双池图标切池器 (T64: 16pt 锁高, Gemini ✦ / Claude & GPT A\)

private struct DualPoolIconSwitcher: View {
    let selectedPool: String
    let isHoverEnabled: Bool
    let onSelect: (String) -> Void

    @Environment(\.theme) private var theme

    private static let pools: [(id: String, glyphID: String, tooltip: String)] = [
        ("gemini", "gemini", "Gemini Models"),
        ("third_party", "claude", "Claude and GPT models"),
    ]

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Self.pools, id: \.id) { pool in
                let isSelected = selectedPool == pool.id
                Button {
                    onSelect(pool.id)
                } label: {
                    PoolMiniGlyph(
                        glyphID: pool.glyphID,
                        color: isSelected ? theme.ink : theme.quiet
                    )
                    .frame(width: 17, height: 14)
                    .background(
                        isSelected ? theme.controlPressed : Color.clear,
                        in: RoundedRectangle(cornerRadius: 3, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pool.tooltip)
                .accessibilityLabel("切换至 \(pool.tooltip)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(1)
        .frame(height: 16)
        .background(
            theme.controlFill,
            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(theme.controlBorder, lineWidth: 0.75)
        )
        .fixedSize()
        .subscriptionReorderExcludeControl()
        .dashboardStackReorderExcludeControl(isActive: isHoverEnabled)
    }
}

private struct PoolMiniGlyph: View {
    let glyphID: String
    let color: Color

    var body: some View {
        if let shapes = ProviderBrandGlyph.resolvedShapes(for: glyphID, size: 12) {
            ZStack {
                ForEach(Array(shapes.enumerated()), id: \.offset) { _, shape in
                    Path(shape.path)
                        .fill(color, style: FillStyle(eoFill: shape.eoFill))
                        .opacity(shape.opacity)
                }
            }
            .frame(width: 12, height: 12)
        } else {
            Text(glyphID == "gemini" ? "✦" : "A")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}

// MARK: - 额度网格

/// T64 全局多账号收起态单行排布: 2 账号走 2 列 (14pt, 20 段), 3 账号复用 C283 ThreeColumns (8pt, 13 段), 与单账号严格等高.
private struct AccountDigestRow: View {
    let digests: [SubscriptionCardPolicy.AccountDigest]
    let marksFailure: Bool
    let panelVisible: Bool
    let pool: String?

    var body: some View {
        if digests.count >= 3 {
            ThreeColumns {
                AccountDigestCell(
                    digest: digests[0],
                    marksFailure: marksFailure,
                    segmentCount: SubscriptionCardLayout.thirdSegments,
                    compact: true,
                    panelVisible: panelVisible,
                    pool: pool
                )
            } second: {
                AccountDigestCell(
                    digest: digests[1],
                    marksFailure: marksFailure,
                    segmentCount: SubscriptionCardLayout.thirdSegments,
                    compact: true,
                    panelVisible: panelVisible,
                    pool: pool
                )
            } third: {
                AccountDigestCell(
                    digest: digests[2],
                    marksFailure: marksFailure,
                    segmentCount: SubscriptionCardLayout.thirdSegments,
                    compact: true,
                    panelVisible: panelVisible,
                    pool: pool
                )
            }
        } else if digests.count == 2 {
            TwoColumns {
                AccountDigestCell(
                    digest: digests[0],
                    marksFailure: marksFailure,
                    panelVisible: panelVisible,
                    pool: pool
                )
            } trailing: {
                AccountDigestCell(
                    digest: digests[1],
                    marksFailure: marksFailure,
                    panelVisible: panelVisible,
                    pool: pool
                )
            }
        } else if let first = digests.first {
            TwoColumns {
                AccountDigestCell(
                    digest: first,
                    marksFailure: marksFailure,
                    panelVisible: panelVisible,
                    pool: pool
                )
            } trailing: {
                EmptyView()
            }
        }
    }
}

/// 等宽两列; 右列为空时仍占位.
private struct TwoColumns<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: SubscriptionCardLayout.columnGap) {
            VStack(spacing: 0) { leading }
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 0) { trailing }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 等宽三列紧凑单行 (C283): 连续 3 个周期窗口 (如 OpenCode 5h/周/月) 排入同一行，间距 8pt.
private struct ThreeColumns<First: View, Second: View, Third: View>: View {
    @ViewBuilder let first: First
    @ViewBuilder let second: Second
    @ViewBuilder let third: Third

    var body: some View {
        HStack(alignment: .top, spacing: SubscriptionCardLayout.compactThreeColumnGap) {
            VStack(spacing: 0) { first }
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 0) { second }
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 0) { third }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 一组周期窗口: 连续 3 个非独占窗口单行 3 列，其余两两并排，独占窗口占满整行 (C283).
private struct WindowGrid: View {
    let windows: [SubscriptionWindowRow]
    let soleSpansFullWidth: Bool
    let isStale: Bool
    var panelVisible: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: SubscriptionCardLayout.rowGap) {
            ForEach(SubscriptionCardPolicy.windowLines(
                windows, soleSpansFullWidth: soleSpansFullWidth
            )) { line in
                if line.spansFullWidth {
                    WindowCell(
                        row: line.rows[0],
                        segmentCount: SubscriptionCardLayout.fullSegments,
                        isStale: isStale,
                        panelVisible: panelVisible
                    )
                } else if line.rows.count == 3 {
                    ThreeColumns {
                        WindowCell(
                            row: line.rows[0],
                            segmentCount: SubscriptionCardLayout.thirdSegments,
                            isStale: isStale,
                            compact: true,
                            panelVisible: panelVisible
                        )
                    } second: {
                        WindowCell(
                            row: line.rows[1],
                            segmentCount: SubscriptionCardLayout.thirdSegments,
                            isStale: isStale,
                            compact: true,
                            panelVisible: panelVisible
                        )
                    } third: {
                        WindowCell(
                            row: line.rows[2],
                            segmentCount: SubscriptionCardLayout.thirdSegments,
                            isStale: isStale,
                            compact: true,
                            panelVisible: panelVisible
                        )
                    }
                } else {
                    TwoColumns {
                        WindowCell(
                            row: line.rows[0],
                            isStale: isStale,
                            panelVisible: panelVisible
                        )
                    } trailing: {
                        if line.rows.count > 1 {
                            WindowCell(
                                row: line.rows[1],
                                isStale: isStale,
                                panelVisible: panelVisible
                            )
                        }
                    }
                }
            }
        }
    }
}

/// 额度格: 上行标签与已用百分比, 下行量条.
private struct MeterCell<Label: View>: View {
    /// 已用百分比; nil 表示没有额度数据, 显示空量条.
    let percent: Double?
    let percentText: String
    var segmentCount: Int = SubscriptionCardLayout.halfSegments
    let isStale: Bool
    var amountDetailText: String? = nil
    var compact: Bool = false
    var panelVisible: Bool = true
    @ViewBuilder let label: Label

    @Environment(\.theme) private var theme

    var body: some View {
        // usedPercent 是已用比例, 量条从 0 向 100 填充已用量 (消耗式), 与百分比文字语义一致.
        let level = MeterLevel(usedPercent: percent ?? 0)
        let percentFont: Font = compact
            ? theme.font(
                level == .normal || isStale ? .microNumber : .microNumberStrong,
                instrument: NothingFont.mono(10, weight: .bold)
            )
            : theme.font(
                level == .normal || isStale ? .valueQuiet : .value,
                instrument: NothingFont.mono(11.5, weight: .bold)
            )
        let percentColor = isStale || percent == nil ? theme.secondary : theme.levelInk(level)

        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: compact ? 2 : 3) {
                label
                Spacer(minLength: compact ? 1 : 2)
                RollingPercentText(
                    percent: percent,
                    fallbackText: percentText,
                    font: percentFont,
                    color: percentColor,
                    panelVisible: panelVisible
                )
            }
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            MeterBar(
                usedFraction: (percent ?? 0) / 100,
                level: level,
                segmentCount: segmentCount,
                isStale: isStale,
                amountDetailText: amountDetailText,
                panelVisible: panelVisible
            )
        }
        .accessibilityElement(children: .combine)
    }
}

/// 轻量百分比原位插值文本 (C283): 仅在已挂载视图的百分比数值变化且 `panelVisible && !motionSuppressed`
/// 时平滑插值过渡到新整数；首次挂载与隐藏/抑制态直出终值，零循环动画。
private struct RollingPercentText: View {
    let percent: Double?
    let fallbackText: String
    let font: Font
    let color: Color
    let panelVisible: Bool

    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var displayedValue: Double

    init(
        percent: Double?,
        fallbackText: String,
        font: Font,
        color: Color,
        panelVisible: Bool
    ) {
        self.percent = percent
        self.fallbackText = fallbackText
        self.font = font
        self.color = color
        self.panelVisible = panelVisible
        _displayedValue = State(initialValue: percent ?? 0)
    }

    private var allowsUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    var body: some View {
        Group {
            if percent != nil {
                InterpolatedPercentLabel(value: displayedValue, font: font, color: color)
            } else {
                Text(fallbackText)
                    .font(font)
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
        }
        .animation(allowsUpdateAnimation ? .easeOut(duration: 0.32) : nil, value: color)
        .fixedSize()
        .onChange(of: percent) { oldValue, newValue in
            guard let target = newValue else { return }
            if oldValue != nil, allowsUpdateAnimation {
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.36)) {
                    displayedValue = target
                }
            } else {
                snap(to: target)
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible, let target = percent {
                snap(to: target)
            }
        }
    }

    private func snap(to value: Double) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            displayedValue = value
        }
    }
}

private struct InterpolatedPercentLabel: View, @MainActor Animatable {
    var value: Double
    let font: Font
    let color: Color

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    private var formattedPercent: String {
        let normalized = abs(value) < 0.5 ? 0 : value
        return String(format: "%.0f%%", normalized)
    }

    var body: some View {
        Text(formattedPercent)
            .font(font)
            .monospacedDigit()
            .foregroundStyle(color)
    }
}

/// 「·」后的次要信息. 分隔点用系统字体: 等宽字体里点与空格各占一整格, 会显得断开.
private struct CellSuffix: View {
    let text: String
    var compact: Bool = false

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(compact ? "·" : " · ")
                .font(
                    compact
                        ? theme.font(.caption, instrument: .system(size: 8.5))
                        : theme.font(.micro, instrument: .system(size: 9))
                )
            theme.number(text, size: compact ? 8.5 : 10)
                .font(
                    compact
                        ? theme.font(.captionNumber, instrument: NothingFont.mono(8.5))
                        : theme.font(.microNumber, instrument: NothingFont.mono(9))
                )
        }
        .foregroundStyle(theme.tertiary)
        .fixedSize()
    }
}

/// 周期窗口: 「标签 · 重置时间」. 标签过长时只截标签, 重置时间始终完整.
private struct WindowCell: View {
    let row: SubscriptionWindowRow
    var segmentCount: Int = SubscriptionCardLayout.halfSegments
    let isStale: Bool
    var compact: Bool = false
    var panelVisible: Bool = true

    @Environment(\.theme) private var theme

    private var displayLabel: String {
        compact ? SubscriptionCardPolicy.compactWindowLabel(row.label) : row.label
    }

    private var fullAccessibilityAndTooltipText: String {
        "\(row.label) \(row.percentText)" + (row.resetText.isEmpty ? "" : " · \(row.resetText)")
    }

    var body: some View {
        let cell = MeterCell(
            percent: row.usedPercent,
            percentText: row.percentText,
            segmentCount: segmentCount,
            isStale: isStale,
            amountDetailText: row.amountDetailText,
            compact: compact,
            panelVisible: panelVisible
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(displayLabel)
                    .font(
                        compact
                            ? theme.font(.caption, instrument: NothingFont.mono(8.5))
                            : theme.font(.micro, instrument: NothingFont.mono(9.5))
                    )
                    .foregroundStyle(theme.secondary)
                if !row.resetText.isEmpty {
                    CellSuffix(text: row.resetText, compact: compact)
                }
            }
        }
        if compact {
            cell
                .help(fullAccessibilityAndTooltipText)
                .accessibilityLabel(fullAccessibilityAndTooltipText)
        } else {
            cell
        }
    }
}

// MARK: - 账号

/// 收起态的一个账号: 活跃账号首位带 5pt 绿点 + 「账号名 · 窗口名」与按 5h 优先规则选出的摘要窗口.
private struct AccountDigestCell: View {
    let digest: SubscriptionCardPolicy.AccountDigest
    /// 只坏一部分账号时, 在失败账号的格子上加感叹号; 整个服务失败时由段级告警统一说明.
    let marksFailure: Bool
    var segmentCount: Int = SubscriptionCardLayout.halfSegments
    var compact: Bool = false
    var panelVisible: Bool = true
    var pool: String? = nil

    @Environment(\.theme) private var theme

    private var account: CodexAccountViewModel { digest.account }

    var body: some View {
        MeterCell(
            percent: digest.peak?.usedPercent,
            percentText: digest.peak?.percentText ?? "--",
            segmentCount: segmentCount,
            isStale: account.lastSuccessText != nil,
            compact: compact,
            panelVisible: panelVisible
        ) {
            if marksFailure, SubscriptionCardPolicy.isFailed(account) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: compact ? 8 : 9, weight: .semibold))
                    .foregroundStyle(theme.issueBadge)
                    .accessibilityLabel("刷新失败")
            } else if digest.isActive {
                Circle()
                    .fill(theme.statusOK)
                    .frame(width: 5, height: 5)
                    .accessibilityLabel("当前使用中")
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(account.name)
                    .font(
                        compact
                            ? theme.font(.caption, instrument: .system(size: 8.5, weight: .semibold))
                            : theme.font(.microStrong, instrument: .system(size: 9.5, weight: .semibold))
                    )
                    .foregroundStyle(theme.ink)
                    .truncationMode(.tail)
                if let peak = digest.peak {
                    CellSuffix(
                        text: compact
                            ? SubscriptionCardPolicy.compactDigestWindowSuffix(peak.label)
                            : peak.label,
                        compact: compact
                    )
                }
            }
        }
        .help(tooltip)
    }

    /// 格子只放得下一个窗口, 其余窗口与上次成功时间放进 tooltip.
    private var tooltip: String {
        let activeTag = digest.isActive ? " · 使用中" : ""
        let name = account.name + (account.tag.map { "（\($0)）" } ?? "") + activeTag
        let scoped = SubscriptionCardPolicy.filteringPool(pool, in: account.windows)
        let windows = scoped.map { row in
            "\(row.label) \(row.percentText)" + (row.resetText.isEmpty ? "" : " · \(row.resetText)")
        }
        return ([name] + windows + [account.lastSuccessText].compactMap { $0 })
            .joined(separator: "\n")
    }
}

/// 展开态的一个账号: 名称行 (活跃绿点 / 非活跃 SW-A 行尾 ⇄ 切号) + 与单账号段同列宽的额度格.
private struct AccountRow: View {
    let account: CodexAccountViewModel
    let windows: [SubscriptionWindowRow]
    let isActive: Bool
    let isTinted: Bool
    /// 该账号自己的失败原因; nil 表示不需要逐行说明.
    let reason: String?
    var isSwitching: Bool = false
    var isSwitchDisabled: Bool = false
    var isHoverEnabled: Bool = true
    var onSwitch: (() -> Void)? = nil
    var panelVisible: Bool = true

    @Environment(\.theme) private var theme
    @State private var switchHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                if isActive {
                    Circle()
                        .fill(theme.statusOK)
                        .frame(width: 5, height: 5)
                        .accessibilityLabel("当前使用中")
                }
                Text(account.name)
                    .font(theme.font(.section, instrument: .system(size: 10.5, weight: .semibold)))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let tag = account.tag {
                    AccountTagChip(text: tag).fixedSize()
                }
                Spacer(minLength: 6)
                if let text = account.lastSuccessText {
                    LastSuccessLabel(text: text)
                }
                if let onSwitch {
                    switchButton(action: onSwitch)
                }
            }
            if let reason {
                Text(reason)
                    .font(theme.font(.micro, instrument: .system(size: 9)))
                    .foregroundStyle(theme.issueInk)
                    .lineLimit(2)
                    .padding(.top, 1)
                    .help(reason)
            }
            if !windows.isEmpty {
                WindowGrid(
                    windows: windows,
                    soleSpansFullWidth: false,
                    isStale: account.lastSuccessText != nil,
                    panelVisible: panelVisible
                )
                .padding(.top, 3)
            }
        }
        .padding(.vertical, isTinted ? 6 : 0)
        .background {
            if isTinted {
                RoundedRectangle(cornerRadius: theme.innerRadius, style: .continuous)
                    .fill(theme.issueFill)
                    .padding(.horizontal, -SubscriptionCardLayout.tintOutset)
            }
        }
    }

    @ViewBuilder
    private func switchButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if isSwitching && panelVisible {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.62)
                } else {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(switchHovered ? theme.ink : theme.quiet)
                }
            }
            .frame(width: 18, height: 15)
            .background(
                switchHovered ? theme.controlFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSwitchDisabled)
        .opacity(isSwitchDisabled && !isSwitching ? 0.45 : 1)
        .onHover { switchHovered = $0 }
        .help("切换到 \(account.name)")
        .accessibilityLabel("切换到账号 \(account.name)")
        .subscriptionReorderExcludeControl()
        .dashboardStackReorderExcludeControl(isActive: isHoverEnabled)
    }
}

// MARK: - 余额

/// 纯余额型: DeepSeek 显示「充值 / 赠金」双列大数字 (C305);
/// 其余纯余额型 (如 Ollama PAYG) 沿用「可用余额」与「订阅状态」两列.
private struct BalanceColumns: View {
    let section: SubscriptionProviderSection

    @Environment(\.theme) private var theme

    var body: some View {
        if let balance = section.balance,
           let toppedUp = balance.toppedUpText,
           let granted = balance.grantedText {
            TwoColumns {
                BalanceAmountColumn(
                    label: "充值", text: toppedUp, isWarning: !balance.isAvailable
                )
            } trailing: {
                BalanceAmountColumn(label: "赠金", text: granted, isWarning: false)
            }
        } else {
            legacyColumns
        }
    }

    @ViewBuilder
    private var legacyColumns: some View {
        TwoColumns {
            VStack(alignment: .leading, spacing: 2) {
                caption("可用余额")
                theme.number(section.balance?.amountText ?? "--", size: 13)
                    .font(theme.font(.figure, instrument: NothingFont.mono(13, weight: .bold)))
                    .monospacedDigit()
                    .foregroundStyle(
                        section.lastSuccessText != nil ? theme.secondary : theme.display
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } trailing: {
            // 有告警时告警行已说明状态, 不重复「失败」.
            if !SubscriptionCardPolicy.hasIssue(section) {
                VStack(alignment: .leading, spacing: 2) {
                    caption("订阅状态")
                    HStack(spacing: 4) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 5, height: 5)
                        // C225: 态名与点色取顶部状态灯同一张映射表, 不直出状态码、不恒绿.
                        Text(DashboardStatusToneResolver.statusLabel(for: section.status))
                            .font(theme.font(.name, instrument: NothingFont.mono(11, weight: .medium)))
                            .foregroundStyle(theme.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(theme.font(.micro, instrument: NothingFont.mono(9)))
            .foregroundStyle(theme.tertiary)
    }

    private var statusDotColor: Color {
        switch DashboardStatusToneResolver.sectionTone(for: section.status) {
        case .ok: theme.statusOK
        case .warn: theme.levelWarning
        case .error: theme.levelCritical
        case .neutral: theme.tertiary
        }
    }
}

/// 余额分项列 (C305): 9pt 标签行 10pt + 间距 2 + 13pt 粗体大数字 14pt = 26pt, 与其他段正文等高.
private struct BalanceAmountColumn: View {
    let label: String
    let text: String
    let isWarning: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(theme.font(.micro, instrument: NothingFont.mono(9)))
                .foregroundStyle(theme.tertiary)
                .lineLimit(1)
                .frame(height: 10, alignment: .leading)
            theme.number(text, size: 13)
                .font(theme.font(.figure, instrument: NothingFont.mono(13, weight: .bold)))
                .monospacedDigit()
                .foregroundStyle(isWarning ? theme.levelInk(.warning) : theme.display)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(height: 14, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 断网横幅

/// 多数服务同时网络异常时替代各段告警的横幅 (design/03 规则 32).
struct SharedOutageBanner: View {
    let outage: SubscriptionCardPolicy.SharedOutage
    /// 刷新进行中或模块不可运行时为 false.
    let canRetry: Bool
    let onRetryAll: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(outage.title)
                .font(theme.font(.microStrong, instrument: .system(size: 9.5, weight: .semibold)))
            Rectangle()
                .fill(theme.issueLine)
                .frame(width: 1, height: 9)
            Text(outage.detail)
                .font(theme.font(.micro, instrument: .system(size: 9)))
            Spacer(minLength: 6)
            Button("全部重试", action: onRetryAll)
                .buttonStyle(.plain)
                .font(theme.font(.microStrong, instrument: .system(size: 9, weight: .medium)))
                .disabled(!canRetry)
                .opacity(canRetry ? 1 : 0.45)
                .accessibilityHint("重新查询全部订阅额度与本机用量")
                .dashboardStackReorderExcludeControl()
        }
        .lineLimit(1)
        .foregroundStyle(theme.issueInk)
        .padding(.horizontal, SubscriptionCardLayout.tintOutset)
        .padding(.vertical, 8)
        .background(
            theme.issueFill,
            in: RoundedRectangle(cornerRadius: theme.issueRadius, style: .continuous)
        )
        .padding(.horizontal, -SubscriptionCardLayout.tintOutset)
        .padding(.top, 8)
    }
}
