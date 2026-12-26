import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 订阅用量卡: 标题行、provider 段列表与底栏 (design/03 规则 32).
// 段版式见 SubscriptionProviderSectionView, 共用部件见 SubscriptionCardComponents.
// 只排内容, 卡片容器 (纯色背景, 圆角) 由装配层统一提供.
// 数据全部来自 BruceAppCore 的 SubscriptionViewModel, 组件不读取任何凭证或 artifact.

/// 订阅用量卡: 标题行 + 若干 provider 段, 段间 1pt 分隔线.
/// 每个 provider 段头部行尾带独立定向刷新按钮 (设计契约), 状态与动作
/// 全部经参数注入; 组件不读取凭证, artifact 或 AppModel.
struct SubscriptionCard: View {
    let viewModel: SubscriptionViewModel
    /// 卡片收起态 (定稿方案 C 变体 2): 收起时只渲染标题行 + 迷你摘要.
    var isCollapsed: Bool = false
    var onToggleCollapse: () -> Void = {}
    /// C271: Tab 模式不再渲染卡内标题行 (标题已上移到顶栏); 栈模式保持默认 true.
    var showsHeader: Bool = true
    /// 各 Provider 刷新按钮呈现状态, key 为 SubscriptionProviderID rawValue;
    /// section 无法归一为已知 Provider 或缺键时不渲染按钮 (fail-closed).
    var refreshControls: [String: SubscriptionRefreshControlPresentation] = [:]
    /// Provider 定向刷新动作; 目标由 section ID 经
    /// SubscriptionRefreshControlPolicy 解析, 与按钮禁用态共用同一解析.
    var onRefreshProvider: (SubscriptionProviderID) -> Void = { _ in }
    /// 断网横幅「全部重试」: 与底栏「刷新」同一条全量刷新链路.
    var onRefreshAll: () -> Void = {}
    var onOpenSubscriptionSettings: () -> Void = {}
    /// 面板可见性: 隐藏时不得挂载逐帧动画载体 (C044, 见 DashboardPanelAnimationPolicy).
    var panelVisible: Bool = true
    /// 首次呈现即展开账号的段 ID; 仅供预览与渲染核对, 正式装配不传.
    var initiallyExpandedSectionIDs: Set<String> = []
    /// T54: 完整持久化的 Provider 展示顺序 (含未展示/禁用项), 重排按可见段做无损合并写回.
    var subscriptionProviderOrder: [SubscriptionProviderID] = []
    /// T54: 松手落入新顺序后回调, 由装配点注入 `coordinator.setSubscriptionProviderOrder`.
    var onReorderProviders: ([SubscriptionProviderID]) -> Void = { _ in }
    /// T54: 仪表盘承载窗口, 用于挂载突破面板裁切的瞬态浮出子 NSPanel.
    var hostWindow: NSWindow? = nil
    /// C295: 外层纵向级联顶卡拖拽进行中时为 true，立即暂停内层排序与行悬停高亮防双层冲突.
    var isOuterReorderActive: Bool = false
    /// C295: 今日真实消费信号（当日额度增量 + 当日本机关联 Agent/模型 Token），供收起态动态选卡排除今日未用服务.
    var todayActivity: SubscriptionCardPolicy.TodayActivity = .empty
    /// T64: 各支持切号 Provider 的当前本机活跃 accountID (`providerRawValue -> accountID`).
    var activeAccountIDs: [String: String] = [:]
    /// T64: 正在切换中的 accountID (`providerRawValue -> accountID`).
    var switchingAccountIDs: [String: String] = [:]
    /// T64 SW-A: 展开态非活跃账号行尾 ⇄ 切换回调.
    var onSwitchAccount: ((SubscriptionProviderID, String) -> Void)? = nil

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @Environment(\.BruceResolvedTheme) private var resolvedTheme
    @Environment(\.colorScheme) private var colorScheme
    /// C148 / C295: 收起态（动态活跃前 2 项）与展开态（用户自定义顺序全量列表 + 断网横幅 + 底栏）
    /// 各自的自然高度，以单一高度对驱动单向行程展开/收起，彻底隔离收起态动态选卡与展开态内层排序几何.
    @State private var collapsedBodyHeight: CGFloat = 0
    @State private var expandedBodyHeight: CGFloat = 0
    /// T54: 多账号展开态由卡片统一持有, 浮出副本可读取一致状态.
    @State private var expandedSectionIDs: Set<String>? = nil
    /// T64 D2-B: 双池选中态由卡片统一持有, 保证浮出副本与收起/展开切池一致.
    @State private var selectedPools: [String: String] = [:]
    /// C283: 由各 provider 段上报的实时悬停 ID (含单段卡片及鼠标移入刷新按钮期间, 防高亮闪烁).
    @State private var hoveredSectionID: String? = nil

    @StateObject private var reorderEngine = SubscriptionReorderEngine()
    @StateObject private var reorderRegistry = SubscriptionReorderGeometryRegistry()

    var body: some View {
        let outage = sharedOutage
        let isEffectivelyCollapsed = isCollapsed && showsHeader
        let collapsedSelection = SubscriptionCardPolicy.collapsedSelection(
            viewModel.sections,
            todayActivity: todayActivity
        )
        let horizontalClipOutset = max(
            SubscriptionCardLayout.tintOutset,
            SubscriptionReorderPolicy.slotHorizontalOutset
        )

        return VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                CollapsibleCardHeader(
                    title: "订阅用量",
                    isCollapsed: isCollapsed,
                    onToggle: onToggleCollapse,
                    cardID: .subscription
                ) {
                    EmptyView()
                } mini: {
                    collapsedMini(for: collapsedSelection, outage: outage)
                }

                // C148 / C295: 单一高度交换壳 — 收起态渲染动态活跃 Top 2（按消耗降序），
                // 展开态即刻切回原始用户持久化排序全量列表并开放内层 120Hz 排序。
                ZStack(alignment: .top) {
                    if isEffectivelyCollapsed {
                        collapsedBody(selection: collapsedSelection, outage: outage)
                            .readingNaturalHeight(into: $collapsedBodyHeight)
                            .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.20)))
                    } else {
                        expandedBody(outage: outage, horizontalClipOutset: horizontalClipOutset)
                            .readingNaturalHeight(into: $expandedBodyHeight)
                            .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.20)))
                    }
                }
                .frame(
                    height: DashboardSwapHeight.target(
                        measured: isEffectivelyCollapsed ? collapsedBodyHeight : expandedBodyHeight
                    ),
                    alignment: .top
                )
                // 水平放宽容纳 10pt 同心槽与告警底色；展开态内层拖拽/落位期间放开纵向裁切，
                // 避免首尾 ±10pt 避让位移与插入线端帽被截断。
                .clipShape(SideRelaxedClip(
                    dx: horizontalClipOutset,
                    dy: (!isEffectivelyCollapsed && reorderEngine.phase != .idle) ? 1000 : 0
                ))
            } else {
                // Tab 模式无卡头且永不收起：直接按自然高度渲染用户自定义顺序全量列表.
                expandedBody(outage: outage, horizontalClipOutset: horizontalClipOutset)
            }
        }
        .coordinateSpace(.named(reorderRegistry.coordinateSpaceName))
        .environment(\.subscriptionReorderRegistry, reorderRegistry)
        .background {
            GeometryReader { proxy in
                SubscriptionReorderInteractionHost(
                    registry: reorderRegistry,
                    engine: reorderEngine,
                    configuration: reorderHostConfiguration
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .onChange(of: panelVisible, initial: true) { _, visible in
            if !visible {
                hoveredSectionID = nil
            }
            reorderEngine.updateGating(
                panelVisible: visible,
                motionSuppressed: motionSuppressed
            )
        }
        .onChange(of: motionSuppressed) { _, suppressed in
            reorderEngine.updateGating(
                panelVisible: panelVisible,
                motionSuppressed: suppressed
            )
        }
        .onChange(of: isCollapsed) { _, _ in
            hoveredSectionID = nil
            reorderEngine.cancel()
        }
        .onChange(of: isOuterReorderActive) { _, active in
            if active {
                hoveredSectionID = nil
                reorderEngine.cancel()
            }
        }
        .onChange(of: reorderEngine.phase) { _, phase in
            if phase != .idle {
                hoveredSectionID = nil
            }
        }
        .onDisappear {
            hoveredSectionID = nil
            reorderEngine.cancel()
        }
    }

    // MARK: 收起态与展开态独立正文容器 (C295)

    /// 纵向级联收起态正文: 仅展示动态选取的最多 2 个正在消耗/高用量订阅（按消耗降序），
    /// 不上报内层拖拽几何、关闭行悬停高亮，将整张收起卡让渡给外层顶卡长按排序.
    private func collapsedBody(
        selection: SubscriptionCardPolicy.CollapsedSelection,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> some View {
        let visible = selection.visible
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    collapsedSectionDivider(
                        between: visible[index - 1],
                        and: section,
                        outage: outage
                    )
                }
                SubscriptionProviderSectionView(
                    section: section,
                    isFirst: index == 0,
                    isInSharedOutage: outage?.sectionIDs.contains(section.id) ?? false,
                    refreshControl: refreshControl(for: section),
                    onOpenSettings: onOpenSubscriptionSettings,
                    panelVisible: panelVisible,
                    initiallyExpanded: false,
                    expandedBinding: expandedBinding(for: section.id),
                    selectedPoolBinding: selectedPoolBinding(for: section.id),
                    isDraggingAny: isOuterReorderActive,
                    isFloatingPreview: false,
                    isExternallyHovered: false,
                    isHoverEnabled: false,
                    onHoverChange: { _ in },
                    activeAccountID: activeAccountIDs[section.badgeProviderID],
                    switchingAccountID: switchingAccountIDs[section.badgeProviderID],
                    onSwitchAccount: switchAccountHandler(for: section)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 展开态与 Tab 模式正文: 严格恢复并按用户持久化自定义顺序 (`viewModel.sections`) 渲染全部服务、
    /// 断网横幅与底部图例更新栏，并完整接入内层 120Hz 服务长按浮出排序.
    private func expandedBody(
        outage: SubscriptionCardPolicy.SharedOutage?,
        horizontalClipOutset: CGFloat
    ) -> some View {
        let spaceName = reorderRegistry.coordinateSpaceName
        return VStack(alignment: .leading, spacing: 0) {
            if let outage {
                SharedOutageBanner(
                    outage: outage, canRetry: canRetryAll, onRetryAll: onRefreshAll
                )
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(viewModel.sections.enumerated()), id: \.element.id) { index, section in
                    if index > 0 {
                        expandedSectionDivider(above: index, outage: outage)
                    }
                    verticalSectionItem(section: section, index: index, outage: outage)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // C295: 展开态多服务列表（含左右 10pt 内层拖拽命中外扩区）统一交由内层引擎托管
            // （短点 <280ms 收缩 / 280~419ms 安全取消 / ≥420ms 内层排序），外层宿主按精确 0pt 边界放行防缝隙与双触发。
            .background {
                Color.clear
                    .padding(.horizontal, -SubscriptionReorderPolicy.slotHorizontalOutset)
                    .dashboardStackReorderExcludeControl(
                        isActive: allowsInnerReorder
                            && SubscriptionReorderPolicy.canReorder(sectionCount: viewModel.sections.count),
                        expansion: 0
                    )
            }
            .onGeometryChange(for: CGRect.self, of: { proxy in
                proxy.frame(in: .named(spaceName))
            }) { rect in
                reorderRegistry.updateVerticalListRect(rect)
            }
            .overlay {
                verticalInsertionLineOverlay
            }
            .clipShape(SideRelaxedClip(
                dx: horizontalClipOutset,
                dy: max(reorderClipRelaxY, !showsHeader ? SubscriptionReorderPolicy.tabFirstItemTopOutset : 0)
            ))

            SubscriptionFooterView(updatedText: viewModel.updatedText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func collapsedSectionDivider(
        between first: SubscriptionProviderSection,
        and second: SubscriptionProviderSection,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> some View {
        let hides = hidesDivider(between: first, and: second, outage: outage)
        Rectangle()
            .fill(theme.border)
            .frame(height: 1)
            .opacity(hides ? 0 : 1)
    }

    @ViewBuilder
    private func expandedSectionDivider(
        above index: Int,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> some View {
        let hides = hidesDivider(
            between: viewModel.sections[index - 1],
            and: viewModel.sections[index],
            outage: outage
        )
            || reorderEngine.hidesDividerAbove(index: index, axis: .vertical)
            || hidesDividerForHover(above: index)
        Rectangle()
            .fill(theme.border)
            .frame(height: 1)
            .opacity(hides ? 0 : 1)
            .animation(motionSuppressed ? nil : .easeOut(duration: 0.14), value: hides)
    }

    private var sharedOutage: SubscriptionCardPolicy.SharedOutage? {
        SubscriptionCardPolicy.sharedOutage(in: viewModel.sections)
    }

    /// 至少一个 Provider 可刷新且当前没有刷新在途时, 才允许「全部重试」.
    private var canRetryAll: Bool {
        refreshControls.values.contains(where: \.isEnabled)
            && !refreshControls.values.contains(where: \.showsProgress)
    }

    /// 整段染色的段自带边界, 紧邻它的分隔线隐去 (仍占位, 间距不变).
    private func hidesDivider(
        between first: SubscriptionProviderSection,
        and second: SubscriptionProviderSection,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> Bool {
        [first, second].contains { section in
            SubscriptionCardPolicy.isFullyDown(section)
                && outage?.sectionIDs.contains(section.id) != true
        }
    }

    /// C283 / C295: 仅允许内层排序的空闲态悬停某张卡片时，自动淡隐紧邻其上下两侧的 1px 分隔线.
    private var activeHoveredSectionID: String? {
        guard allowsInnerReorder, reorderEngine.phase == .idle else { return nil }
        return reorderEngine.hoveredItemID ?? hoveredSectionID
    }

    private func hidesDividerForHover(above index: Int) -> Bool {
        guard let hoveredID = activeHoveredSectionID else { return false }
        let sections = viewModel.sections
        guard index > 0, index < sections.count else { return false }
        return sections[index].id == hoveredID || sections[index - 1].id == hoveredID
    }

    // MARK: 拖拽排序接入 (design/03 规则 34 · T54 / C283 / C295)

    /// 纵向拖拽时放宽正文垂直裁切, 让 380pt 面板内的插入线端帽与 ±10pt 避让不被裁掉.
    private var reorderClipRelaxY: CGFloat {
        reorderEngine.activeAxis == .vertical ? 11 : 0
    }

    /// C295: 收起态禁止内层服务排序（由外层顶卡整卡拖拽接管）；展开态与 Tab 模式正常启用内层纵向排序.
    private var allowsInnerReorder: Bool {
        SubscriptionReorderPolicy.shouldAllowInnerSubscriptionReorder(
            isCollapsed: isCollapsed,
            showsHeader: showsHeader,
            isOuterReorderActive: isOuterReorderActive
        )
    }

    private var activeReorderItemIDs: [String] {
        allowsInnerReorder ? viewModel.sections.map(\.id) : []
    }

    private var effectiveExpandedSectionIDs: Set<String> {
        expandedSectionIDs ?? initiallyExpandedSectionIDs
    }

    private func expandedBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { effectiveExpandedSectionIDs.contains(id) },
            set: { isOn in
                var next = effectiveExpandedSectionIDs
                if isOn {
                    next.insert(id)
                } else {
                    next.remove(id)
                }
                expandedSectionIDs = next
            }
        )
    }

    private var reorderHostConfiguration: SubscriptionReorderHostConfiguration {
        SubscriptionReorderHostConfiguration(
            panelVisible: panelVisible && allowsInnerReorder,
            isCollapsed: isCollapsed,
            axis: .vertical,
            itemIDs: activeReorderItemIDs,
            existingOrder: subscriptionProviderOrder,
            theme: resolvedTheme,
            colorScheme: colorScheme,
            hostWindow: hostWindow,
            onReorder: onReorderProviders,
            allowsQuickCollapseOnBodyClick: showsHeader && !isCollapsed,
            onMiniQuickClick: {
                withAnimation(motionSuppressed ? nil : DashboardMotionTiming.contentResizeCurve) {
                    onToggleCollapse()
                }
            },
            floatingContent: { id, _ in
                floatingContent(for: id)
            }
        )
    }

    /// 纵向列表单项: 原位虚影槽 / 蓄力微沉与进度条 / 阶梯避让位移 / 同心悬停反馈 (C283 / C295).
    @ViewBuilder
    private func verticalSectionItem(
        section: SubscriptionProviderSection,
        index: Int,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> some View {
        let id = section.id
        let isGhost = reorderEngine.isSourceGhost(id)
        let isHidden = reorderEngine.hiddenLandedID == id
        let isArming = reorderEngine.isArming(id)
        let isArmHold = isArming && reorderEngine.isArmCompleteHold
        let isExternallyHovered = allowsInnerReorder && reorderEngine.phase == .idle && reorderEngine.hoveredItemID == id
        let isHovered = allowsInnerReorder && reorderEngine.phase == .idle && (isExternallyHovered || hoveredSectionID == id)
        let isDraggingAny = reorderEngine.phase == .dragging || reorderEngine.phase == .settling || isOuterReorderActive
        let isLandedFlash = !motionSuppressed && reorderEngine.landedFlashID == id
        let displacement = reorderEngine.displacement(for: id)
        let slotCornerRadius = theme.dragMotion.slotCornerRadius
        let horizontalOutset = SubscriptionReorderPolicy.slotHorizontalOutset
        let topInset: CGFloat = (!showsHeader && index == 0 && outage == nil)
            ? -SubscriptionReorderPolicy.tabFirstItemTopOutset
            : SubscriptionReorderPolicy.slotVerticalInset
        let bottomInset: CGFloat = SubscriptionReorderPolicy.slotVerticalInset

        verticalSectionView(
            section: section,
            index: index,
            outage: outage,
            expandedBinding: expandedBinding(for: id),
            isDraggingAny: isDraggingAny,
            isExternallyHovered: isExternallyHovered,
            isHoverEnabled: allowsInnerReorder,
            onHoverChange: { hovering in
                guard allowsInnerReorder else {
                    hoveredSectionID = nil
                    return
                }
                if hovering {
                    hoveredSectionID = id
                } else if hoveredSectionID == id {
                    hoveredSectionID = nil
                }
            }
        )
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(reorderRegistry.coordinateSpaceName)) }) { rect in
            reorderRegistry.updateVerticalFrame(rect, for: id)
        }
        .saturation(isGhost ? 0.32 : 1)
        .opacity(isGhost ? theme.dragMotion.ghostContentOpacity : (isHidden ? 0 : 1))
        .background {
            reorderItemBackground(
                isGhost: isGhost,
                isHovered: isHovered,
                isArming: isArming,
                isArmHold: isArmHold,
                cornerRadius: slotCornerRadius,
                horizontalOutset: horizontalOutset,
                topInset: topInset,
                bottomInset: bottomInset
            )
        }
        .overlay {
            if isArming {
                ZStack(alignment: .top) {
                    Color.clear
                    SubscriptionArmingProgressBar(
                        progress: reorderEngine.armingProgress,
                        isCompleteHold: isArmHold
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: slotCornerRadius, style: .continuous))
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
                .padding(.horizontal, -horizontalOutset)
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if isGhost {
                RoundedRectangle(cornerRadius: slotCornerRadius, style: .continuous)
                    .strokeBorder(
                        theme.dragMotion.ghostBorder,
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
                    .padding(.top, topInset)
                    .padding(.bottom, bottomInset)
                    .padding(.horizontal, -horizontalOutset)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isLandedFlash {
                SubscriptionLandedSlotFlash(cornerRadius: slotCornerRadius)
                    .padding(.top, topInset)
                    .padding(.bottom, bottomInset)
                    .padding(.horizontal, -horizontalOutset)
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(isArming ? reorderEngine.armingScale : 1)
        .offset(x: displacement.width, y: displacement.height)
    }

    @ViewBuilder
    private func verticalSectionView(
        section: SubscriptionProviderSection,
        index: Int,
        outage: SubscriptionCardPolicy.SharedOutage?,
        expandedBinding: Binding<Bool>,
        isDraggingAny: Bool,
        isExternallyHovered: Bool,
        isHoverEnabled: Bool,
        onHoverChange: @escaping (Bool) -> Void
    ) -> some View {
        SubscriptionProviderSectionView(
            section: section,
            isFirst: index == 0 && outage == nil,
            isInSharedOutage: outage?.sectionIDs.contains(section.id) ?? false,
            refreshControl: refreshControl(for: section),
            onOpenSettings: onOpenSubscriptionSettings,
            panelVisible: panelVisible,
            initiallyExpanded: false,
            expandedBinding: expandedBinding,
            selectedPoolBinding: selectedPoolBinding(for: section.id),
            isDraggingAny: isDraggingAny,
            isFloatingPreview: false,
            isExternallyHovered: isExternallyHovered,
            isHoverEnabled: isHoverEnabled,
            onHoverChange: onHoverChange,
            activeAccountID: activeAccountIDs[section.badgeProviderID],
            switchingAccountID: switchingAccountIDs[section.badgeProviderID],
            onSwitchAccount: switchAccountHandler(for: section)
        )
    }

    @ViewBuilder
    private func reorderItemBackground(
        isGhost: Bool,
        isHovered: Bool,
        isArming: Bool,
        isArmHold: Bool = false,
        cornerRadius: CGFloat,
        horizontalOutset: CGFloat,
        topInset: CGFloat = 0,
        bottomInset: CGFloat = 0
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isGhost {
            shape.fill(theme.dragMotion.ghostFill)
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
                .padding(.horizontal, -horizontalOutset)
        } else if isArming {
            shape.fill(theme.dragMotion.armBackground)
                .overlay {
                    shape.strokeBorder(theme.dragMotion.armRing, lineWidth: 1)
                        .brightness(isArmHold ? 0.16 : 0)
                }
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
                .padding(.horizontal, -horizontalOutset)
        } else if isHovered {
            shape.fill(theme.dragMotion.hoverTint)
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
                .padding(.horizontal, -horizontalOutset)
        }
    }

    @ViewBuilder
    private var verticalInsertionLineOverlay: some View {
        if let line = reorderEngine.insertionLine, line.axis == .vertical {
            GeometryReader { proxy in
                SubscriptionInsertionLineView(state: line)
                    .frame(width: proxy.size.width + 8, height: 12)
                    .position(x: proxy.size.width / 2, y: CGFloat(line.position))
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: 收起态标题行右对齐堆叠微缩图标摘要 (C295 方案 A)

    /// 收起态标题行右侧摘要: 右对齐堆叠展示被折叠服务的微缩品牌图标（最多 3 个，保持用户自定义顺序），
    /// 超出 3 个时在图标堆叠右侧附加 `+N`；多服务同时断网时在左侧附加警告图标.
    private func collapsedMini(
        for selection: SubscriptionCardPolicy.CollapsedSelection,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> some View {
        let hiddenBadges = selection.hiddenBadges
        let overflowCount = selection.hiddenOverflowCount
        return HStack(spacing: 4) {
            Spacer(minLength: 0)
            if let outage {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.issueBadge)
                    .padding(.trailing, hiddenBadges.isEmpty ? 0 : 2)
                    .accessibilityLabel(outage.title)
            }
            if !hiddenBadges.isEmpty {
                CollapsedStackedBrandBadges(sections: hiddenBadges)
                    .accessibilityHidden(true)
            }
            if overflowCount > 0 {
                Text("+\(overflowCount)")
                    .font(theme.font(.microNumber, instrument: NothingFont.mono(9.5)))
                    .monospacedDigit()
                    .foregroundStyle(theme.tertiary)
            }
        }
        .frame(height: 15)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(collapsedMiniAccessibilityLabel(selection: selection, outage: outage))
    }

    private func collapsedMiniAccessibilityLabel(
        selection: SubscriptionCardPolicy.CollapsedSelection,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> String {
        var parts: [String] = []
        if let outage {
            parts.append(outage.title)
        }
        if selection.hiddenCount > 0 {
            let names = selection.hidden.map(\.name).joined(separator: "、")
            parts.append("已折叠 \(selection.hiddenCount) 个订阅：\(names)")
        }
        return parts.joined(separator: "，")
    }

    /// 浮出子 NSPanel 的克隆内容; 与展开态源项共享同一版式与展开态, 保证落位起止外观一致.
    private func floatingContent(for id: String) -> AnyView {
        guard let section = viewModel.sections.first(where: { $0.id == id }) else {
            return AnyView(EmptyView())
        }
        let outage = sharedOutage
        let index = viewModel.sections.firstIndex(where: { $0.id == id }) ?? 0
        return AnyView(
            SubscriptionProviderSectionView(
                section: section,
                isFirst: index == 0 && outage == nil,
                isInSharedOutage: outage?.sectionIDs.contains(section.id) ?? false,
                refreshControl: refreshControl(for: section),
                onOpenSettings: {},
                panelVisible: panelVisible,
                initiallyExpanded: false,
                expandedBinding: .constant(effectiveExpandedSectionIDs.contains(id)),
                selectedPoolBinding: .constant(selectedPools[id] ?? "gemini"),
                isDraggingAny: true,
                isFloatingPreview: true,
                isHoverEnabled: false,
                activeAccountID: activeAccountIDs[section.badgeProviderID],
                switchingAccountID: switchingAccountIDs[section.badgeProviderID]
            )
        )
    }

    private func selectedPoolBinding(for id: String) -> Binding<String> {
        Binding(
            get: { selectedPools[id] ?? "gemini" },
            set: { selectedPools[id] = $0 }
        )
    }

    private func switchAccountHandler(
        for section: SubscriptionProviderSection
    ) -> ((String) -> Void)? {
        guard let onSwitchAccount,
              let provider = SubscriptionRefreshControlPolicy.providerID(
                  forSectionID: section.id
              ),
              provider == .googleOne else {
            return nil
        }
        return { accountID in
            onSwitchAccount(provider, accountID)
        }
    }

    /// 解析 section 的刷新按钮呈现与动作; 未知 Provider 或缺呈现状态时
    /// 返回 nil, 该 section 不渲染刷新按钮.
    private func refreshControl(
        for section: SubscriptionProviderSection
    ) -> ProviderRefreshControl? {
        guard let provider = SubscriptionRefreshControlPolicy.providerID(
            forSectionID: section.id
        ), let presentation = refreshControls[provider.rawValue] else {
            return nil
        }
        return ProviderRefreshControl(
            presentation: presentation,
            action: { onRefreshProvider(provider) }
        )
    }
}

// MARK: - 收起态折叠服务堆叠微缩徽章 (C295)

/// 最多 3 个折叠服务品牌徽章的紧致叠放视图:
/// 左侧首项居最前，后项依次向右偏置 10pt（重叠 5pt）；通过 `.compositingGroup()` + `.destinationOut`
/// 镂空 1.5pt 隔离环，在纯色底与原生半透明液态玻璃上均零透底串色。
private struct CollapsedStackedBrandBadges: View {
    let sections: [SubscriptionProviderSection]

    @Environment(\.theme) private var theme

    private static let badgeSize: CGFloat = 15
    private static let stride: CGFloat = 10
    private static let cutoutHalo: CGFloat = 1.5

    private var totalWidth: CGFloat {
        guard !sections.isEmpty else { return 0 }
        return Self.badgeSize + CGFloat(sections.count - 1) * Self.stride
    }

    private var cutoutCornerRadius: CGFloat {
        max(theme.logoMinRadius, Self.badgeSize * theme.logoRadiusRatio) + Self.cutoutHalo
    }

    var body: some View {
        let count = sections.count
        ZStack(alignment: .leading) {
            ForEach((0..<count).reversed(), id: \.self) { index in
                let section = sections[index]
                let xOffset = CGFloat(index) * Self.stride
                if index < count - 1 {
                    RoundedRectangle(cornerRadius: cutoutCornerRadius, style: .continuous)
                        .frame(
                            width: Self.badgeSize + Self.cutoutHalo * 2,
                            height: Self.badgeSize + Self.cutoutHalo * 2
                        )
                        .offset(x: xOffset - Self.cutoutHalo)
                        .blendMode(.destinationOut)
                }
                ProviderBrandBadge(
                    providerID: section.badgeProviderID,
                    name: section.name,
                    size: Self.badgeSize
                )
                .offset(x: xOffset)
            }
        }
        .frame(width: totalWidth, height: Self.badgeSize, alignment: .leading)
        .compositingGroup()
    }
}

// MARK: - 落位着陆瞬态微光 (C283 / C295 订阅卡与顶层卡片共用)

/// 拖拽提交落位收口瞬间在目标槽位闪过一次 360ms 淡出主题强调微光，确认新位置落定；
/// 零循环动画、零 Timer，动效抑制态外层不挂载。
struct SubscriptionLandedSlotFlash: View {
    let cornerRadius: CGFloat

    @Environment(\.theme) private var theme
    @State private var glowIntensity: Double = 1

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(theme.accent.opacity(0.14 * glowIntensity))
            .overlay {
                shape.strokeBorder(theme.accent.opacity(0.42 * glowIntensity), lineWidth: 1)
            }
            .onAppear {
                withAnimation(.easeOut(duration: SubscriptionReorderPolicy.landedFlashDuration)) {
                    glowIntensity = 0
                }
            }
    }
}

// MARK: - 订阅卡底栏 (三档阈值图例 + 最后刷新时间)

/// 订阅卡底部栏: 1pt 边框分隔线, 左侧三档阈值图例 (<50/50–79/≥80),
/// 右侧与图例平齐展示最后刷新时间 (updatedText).
private struct SubscriptionFooterView: View {
    let updatedText: String?

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(theme.border)
                .frame(height: 1)
                .padding(.top, 11)

            HStack(alignment: .center, spacing: 0) {
                HStack(spacing: 12) {
                    legendItem(color: theme.levelNormal, text: "<50")
                    legendItem(color: theme.levelWarning, text: "50–79")
                    legendItem(color: theme.levelCritical, text: "≥80")
                }

                if let updatedText {
                    Spacer(minLength: 8)
                    Text(updatedText)
                        .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                        .foregroundStyle(theme.tertiary)
                }
            }
            .padding(.top, 10)
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: theme.swatchRadius, style: .continuous)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                .foregroundStyle(theme.tertiary)
        }
    }
}

// MARK: - 预览 fixture

private extension SubscriptionViewModel {
    /// 覆盖 mockup 全部数据形态: 多窗口 provider, ownRow, 高消耗橙/红告警, extraText,
    /// Codex 多账号 (其中一个登录过期), 单账号整段失败, 余额沉底段.
    static var previewFixture: SubscriptionViewModel {
        SubscriptionViewModel(sections: [
            SubscriptionProviderSection(
                id: "kimi",
                name: "Kimi",
                plan: "Fixture Plan",
                status: "ok",
                note: nil,
                extraText: "加量包余额 38%",
                windows: [
                    SubscriptionWindowRow(label: "每 5 小时", usedPercent: 68, resetText: "15:00", ownRow: false),
                    SubscriptionWindowRow(label: "每周", usedPercent: 39, resetText: "3 天后", ownRow: false),
                    SubscriptionWindowRow(label: "每月", usedPercent: 52, resetText: "18 天后", ownRow: false),
                    SubscriptionWindowRow(label: "赠送额度", usedPercent: 81, resetText: "", ownRow: true),
                    SubscriptionWindowRow(label: "加量包", usedPercent: 88, resetText: "", ownRow: true),
                ],
                balance: nil,
                accountCountText: nil
            ),
            SubscriptionProviderSection(
                id: "volcengine",
                name: "火山引擎",
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [
                    SubscriptionWindowRow(label: "每 5 小时", usedPercent: 74, resetText: "14:00", ownRow: false),
                    SubscriptionWindowRow(label: "每周", usedPercent: 46, resetText: "5 天后", ownRow: false),
                    SubscriptionWindowRow(label: "每月", usedPercent: 63, resetText: "21 天后", ownRow: false),
                ],
                balance: nil,
                accountCountText: nil
            ),
            SubscriptionProviderSection(
                id: "codex",
                name: "ChatGPT",
                plan: nil,
                status: "error",
                note: nil,
                extraText: nil,
                windows: [],
                accounts: [
                    CodexAccountViewModel(
                        id: "codex-personal",
                        name: "sivan…",
                        plan: "个人版",
                        status: "ok",
                        note: nil,
                        windows: [
                            SubscriptionWindowRow(label: "每 5 小时", usedPercent: 57, resetText: "16:00", ownRow: false),
                            SubscriptionWindowRow(label: "每周", usedPercent: 96, resetText: "2 天后", ownRow: false),
                        ]
                    ),
                    CodexAccountViewModel(
                        id: "codex-work",
                        name: "work…",
                        plan: "团队版",
                        status: "error",
                        note: "授权已过期, 请重新登录",
                        windows: [
                            SubscriptionWindowRow(label: "每 5 小时", usedPercent: 92, resetText: "13:30", ownRow: false),
                            SubscriptionWindowRow(label: "每周", usedPercent: 71, resetText: "4 天后", ownRow: false),
                        ]
                    ),
                ],
                collapsedWindow: SubscriptionWindowRow(label: "每 5 小时", usedPercent: 92, resetText: "13:30", ownRow: false),
                balance: nil,
                accountCountText: "2 个账号",
                failureIssue: SubscriptionIssuePresentation(
                    title: "凭据失效", detail: "1/2 个账号刷新失败",
                    tooltip: "work…：授权已过期, 请重新登录"
                )
            ),
            SubscriptionProviderSection(
                id: "openai",
                name: "OpenAI",
                plan: nil,
                status: "error",
                note: "用量接口超时, 显示上次快照",
                extraText: nil,
                windows: [
                    SubscriptionWindowRow(label: "每月", usedPercent: 12, resetText: "24 天后", ownRow: false),
                ],
                accounts: [],
                collapsedWindow: nil,
                balance: nil,
                accountCountText: nil,
                lastSuccessText: "上次成功 14:20",
                failureIssue: SubscriptionIssuePresentation(
                    title: "网络异常", detail: "用量接口超时", tooltip: "用量接口超时"
                )
            ),
            SubscriptionProviderSection(
                id: "deepseek",
                name: "DeepSeek",
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [],
                
                balance: BalanceRow(amount: 38.21, currency: "CNY"),
                accountCountText: "按量付费"
            ),
        ])
    }
}

// MARK: - 预览

// 命令行 swift build 无法解析 #Preview 宏插件 (PreviewsMacros),
// 这里用 PreviewProvider, Xcode 画布同样可直接预览;
// canImport 守住无 Xcode 工具链, 与 UsageHeroCard 的处理一致.
#if DEBUG && canImport(PreviewsMacros)
struct SubscriptionCard_Previews: PreviewProvider {
    /// 预览呈现矩阵: kimi/volcengine 常态可点; codex (多账号) 定向刷新中
    /// (spinner+禁用); deepseek 模拟全量刷新冲突禁用;
    /// openai 非已知 SubscriptionProviderID, 不渲染按钮 (fail-closed).
    private static var previewControls: [String: SubscriptionRefreshControlPresentation] {
        func make(
            _ name: String, refreshing: Bool = false, enabled: Bool = true
        ) -> SubscriptionRefreshControlPresentation {
            SubscriptionRefreshControlPolicy.make(
                displayName: name,
                isProviderRefreshing: refreshing,
                isFullRefreshRunning: !enabled,
                isRunnable: true
            )
        }
        return [
            "kimi": make("Kimi"),
            "volcengine": make("火山引擎"),
            "codex": make("ChatGPT", refreshing: true, enabled: false),
            "deepseek": make("DeepSeek", enabled: false),
        ]
    }

    static var previews: some View {
        SubscriptionCard(
            viewModel: .previewFixture,
            refreshControls: previewControls,
            onRefreshProvider: { _ in },
            initiallyExpandedSectionIDs: ["codex"]
        )
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(12)
            .frame(width: 400)
            .background(
                LinearGradient(
                    colors: [Color(hex: "#dce8f2"), Color(hex: "#e9e4ef"), Color(hex: "#f2ede4")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .previewDisplayName("订阅用量卡")
    }
}
#endif
