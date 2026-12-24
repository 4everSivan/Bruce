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

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @Environment(\.BruceResolvedTheme) private var resolvedTheme
    @Environment(\.colorScheme) private var colorScheme
    /// 展开态正文的自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0
    /// T54: 多账号展开态由卡片统一持有, 浮出副本可读取一致状态.
    @State private var expandedSectionIDs: Set<String>? = nil
    /// C283: 由各 provider 段上报的实时悬停 ID (含单段卡片及鼠标移入刷新按钮期间, 防高亮闪烁).
    @State private var hoveredSectionID: String? = nil

    @StateObject private var reorderEngine = SubscriptionReorderEngine()
    @StateObject private var reorderRegistry = SubscriptionReorderGeometryRegistry()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                CollapsibleCardHeader(
                    title: "订阅用量",
                    isCollapsed: isCollapsed,
                    onToggle: onToggleCollapse,
                    cardID: .subscription
                ) {
                    EmptyView()
                } mini: {
                    collapsedMini
                }
                // 徽章与角标比标题行高, 放宽竖直方向容纳溢出; 横向拖拽时再放宽以容纳 10pt 避让位移.
                .clipShape(SideRelaxedClip(dx: reorderClipRelaxX, dy: 9))
            }

            // C148: 正文高度是显式可动画值, 由标题行按钮的同一条 withAnimation 驱动.
            ZStack(alignment: .top) {
                if !isCollapsed {
                    expandedContent
                        .readingNaturalHeight(into: $expandedHeight)
                        // C148: 正文淡出比外框收拢更快收尾, 避免半透明文字在收拢过程中拖成残影.
                        .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.22)))
                }
            }
            .frame(
                height: isCollapsed
                    ? DashboardSwapHeight.collapsed
                    : DashboardSwapHeight.target(measured: expandedHeight),
                alignment: .top
            )
            .clipShape(SideRelaxedClip(
                dx: max(SubscriptionCardLayout.tintOutset, SubscriptionReorderPolicy.slotHorizontalOutset),
                dy: max(reorderClipRelaxY, !showsHeader ? SubscriptionReorderPolicy.tabFirstItemTopOutset : 0)
            ))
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

    private var sharedOutage: SubscriptionCardPolicy.SharedOutage? {
        SubscriptionCardPolicy.sharedOutage(in: viewModel.sections)
    }

    /// 至少一个 Provider 可刷新且当前没有刷新在途时, 才允许「全部重试」.
    private var canRetryAll: Bool {
        refreshControls.values.contains(where: \.isEnabled)
            && !refreshControls.values.contains(where: \.showsProgress)
    }

    /// 展开态内容 (不含标题行; 标题行由 CollapsibleCardHeader 承担).
    private var expandedContent: some View {
        let outage = sharedOutage
        let sections = viewModel.sections
        let spaceName = reorderRegistry.coordinateSpaceName
        return VStack(alignment: .leading, spacing: 0) {
            if let outage {
                SharedOutageBanner(
                    outage: outage, canRetry: canRetryAll, onRetryAll: onRefreshAll
                )
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    if index > 0 {
                        let hides = hidesDivider(above: index, outage: outage)
                            || reorderEngine.hidesDividerAbove(index: index, axis: .vertical)
                            || hidesDividerForHover(above: index)
                        Rectangle()
                            .fill(theme.border)
                            .frame(height: 1)
                            .opacity(hides ? 0 : 1)
                            .animation(motionSuppressed ? nil : .easeOut(duration: 0.14), value: hides)
                    }
                    verticalSectionItem(section: section, index: index, outage: outage)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGRect.self, of: { proxy in
                proxy.frame(in: .named(spaceName))
            }) { rect in
                reorderRegistry.updateVerticalListRect(rect)
            }
            .overlay {
                verticalInsertionLineOverlay
            }

            // 订阅卡底栏: 左侧为三档阈值图例, 右侧与图例平齐展示最后刷新时间 (updatedText).
            SubscriptionFooterView(updatedText: viewModel.updatedText)
        }
    }

    /// 整段染色的段自带边界, 紧邻它的分隔线隐去 (仍占位, 间距不变).
    private func hidesDivider(
        above index: Int, outage: SubscriptionCardPolicy.SharedOutage?
    ) -> Bool {
        [viewModel.sections[index - 1], viewModel.sections[index]].contains { section in
            SubscriptionCardPolicy.isFullyDown(section)
                && outage?.sectionIDs.contains(section.id) != true
        }
    }

    /// C283: 空闲态悬停某张卡片时，自动淡隐紧邻其上下两侧的 1px 分隔线，
    /// 避免实线切入悬停底色圆角外缘。
    private var activeHoveredSectionID: String? {
        guard reorderEngine.phase == .idle else { return nil }
        return reorderEngine.hoveredItemID ?? hoveredSectionID
    }

    private func hidesDividerForHover(above index: Int) -> Bool {
        guard let hoveredID = activeHoveredSectionID else { return false }
        let sections = viewModel.sections
        guard index > 0, index < sections.count else { return false }
        return sections[index].id == hoveredID || sections[index - 1].id == hoveredID
    }

    // MARK: 拖拽排序接入 (design/03 规则 34 · T54)

    /// 横向拖拽时放宽标题行横向裁切, 容纳两侧 10pt 阶梯避让位移.
    private var reorderClipRelaxX: CGFloat {
        reorderEngine.activeAxis == .horizontal ? 12 : 0
    }

    /// 纵向拖拽时放宽正文垂直裁切, 让 380pt 面板内的插入线端帽与 ±10pt 避让不被裁掉.
    private var reorderClipRelaxY: CGFloat {
        reorderEngine.activeAxis == .vertical ? 11 : 0
    }

    private var collapsedMiniSections: [SubscriptionProviderSection] {
        viewModel.sections.filter {
            $0.collapsedPeakWindow != nil || SubscriptionCardPolicy.hasIssue($0)
        }
    }

    private var activeReorderAxis: SubscriptionReorderAxis {
        isCollapsed && showsHeader ? .horizontal : .vertical
    }

    private var activeReorderItemIDs: [String] {
        switch activeReorderAxis {
        case .vertical:
            return viewModel.sections.map(\.id)
        case .horizontal:
            return collapsedMiniSections.map(\.id)
        }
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
        let axis = activeReorderAxis
        let itemIDs = activeReorderItemIDs
        return SubscriptionReorderHostConfiguration(
            panelVisible: panelVisible,
            isCollapsed: isCollapsed,
            axis: axis,
            itemIDs: itemIDs,
            existingOrder: subscriptionProviderOrder,
            theme: resolvedTheme,
            colorScheme: colorScheme,
            hostWindow: hostWindow,
            onReorder: onReorderProviders,
            onMiniQuickClick: {
                withAnimation(motionSuppressed ? nil : DashboardMotionTiming.contentResizeCurve) {
                    onToggleCollapse()
                }
            },
            floatingContent: { id, axis in
                floatingContent(for: id, axis: axis)
            }
        )
    }

    /// 纵向列表展开态单项: 原位虚影槽 / 蓄力微沉与进度条 / 阶梯避让位移 / 同心悬停反馈 (C283).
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
        let isExternallyHovered = reorderEngine.phase == .idle && reorderEngine.hoveredItemID == id
        let isHovered = reorderEngine.phase == .idle && (isExternallyHovered || hoveredSectionID == id)
        let isDraggingAny = reorderEngine.phase == .dragging || reorderEngine.phase == .settling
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
            onHoverChange: { hovering in
                if hovering {
                    hoveredSectionID = id
                } else if hoveredSectionID == id {
                    hoveredSectionID = nil
                }
            }
        )
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
            reorderRegistry.updateVerticalSize(size, for: id)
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
            isDraggingAny: isDraggingAny,
            isFloatingPreview: false,
            isExternallyHovered: isExternallyHovered,
            onHoverChange: onHoverChange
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

    // MARK: 收起态迷你摘要

    /// 收起条 (design/03 规则 32): 各 provider 一组「品牌徽章 + 迷你量条」, 量条取最紧张窗口.
    /// 超过 4 个 provider 时量条移到徽章下方; 无窗口的 provider (纯余额型) 只在有告警时出现.
    /// T54: 迷你项支持横向长按浮出排序.
    private var collapsedMini: some View {
        let sections = collapsedMiniSections
        let outage = sharedOutage
        // 横向可用约 235pt: 超过 8 个 provider 时收小徽章与间距, 不挤出卡片.
        let isDense = sections.count > 8
        let badgeSize: CGFloat = isDense ? 15 : 20
        let spaceName = reorderRegistry.coordinateSpaceName
        let pairLayout = sections.count > 4
            ? AnyLayout(VStackLayout(spacing: 3))
            : AnyLayout(HStackLayout(spacing: 6))
        return HStack(spacing: isDense ? 3 : 10) {
            if let outage {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.issueBadge)
                    .accessibilityLabel(outage.title)
            }
            HStack(spacing: isDense ? 3 : 10) {
                ForEach(sections, id: \.id) { section in
                    collapsedMiniItem(
                        section: section,
                        badgeSize: badgeSize,
                        pairLayout: pairLayout,
                        outage: outage
                    )
                }
            }
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGRect.self, of: { proxy in
                proxy.frame(in: .named(spaceName))
            }) { rect in
                reorderRegistry.updateHorizontalListRect(rect)
            }
            .overlay {
                horizontalInsertionLineOverlay
            }
        }
        // 占位沿用 15pt 徽章的行高, 标题行高度不随徽章变大.
        .frame(height: 15)
    }

    @ViewBuilder
    private func collapsedMiniItem(
        section: SubscriptionProviderSection,
        badgeSize: CGFloat,
        pairLayout: AnyLayout,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> some View {
        let id = section.id
        let isGhost = reorderEngine.isSourceGhost(id)
        let isHidden = reorderEngine.hiddenLandedID == id
        let isArming = reorderEngine.isArming(id)
        let isArmHold = isArming && reorderEngine.isArmCompleteHold
        let isHovered = reorderEngine.phase == .idle && reorderEngine.hoveredItemID == id
        let displacement = reorderEngine.displacement(for: id)
        let cornerRadius = theme.tagRadius + 2

        miniItemContent(
            section: section,
            badgeSize: badgeSize,
            pairLayout: pairLayout,
            outage: outage
        )
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
            reorderRegistry.updateHorizontalSize(size, for: id)
        }
        .saturation(isGhost ? 0.32 : 1)
        .opacity(isGhost ? theme.dragMotion.ghostContentOpacity : (isHidden ? 0 : 1))
        .background {
            reorderItemBackground(
                isGhost: isGhost,
                isHovered: isHovered,
                isArming: isArming,
                isArmHold: isArmHold,
                cornerRadius: cornerRadius,
                horizontalOutset: 0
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
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if isGhost {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        theme.dragMotion.ghostBorder,
                        style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                    )
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(isArming ? reorderEngine.armingScale : 1)
        .offset(x: displacement.width, y: displacement.height)
    }

    private func miniItemContent(
        section: SubscriptionProviderSection,
        badgeSize: CGFloat,
        pairLayout: AnyLayout,
        outage: SubscriptionCardPolicy.SharedOutage?
    ) -> some View {
        pairLayout {
            ProviderBrandBadge(
                providerID: section.badgeProviderID,
                name: section.name,
                size: badgeSize
            )
            .modifier(IssueBadge(
                isActive: SubscriptionCardPolicy.hasIssue(section)
                    && outage?.sectionIDs.contains(section.id) != true,
                size: badgeSize
            ))
            if let peak = section.collapsedPeakWindow {
                MiniMeterBar(
                    usedFraction: peak.usedPercent / 100,
                    isStale: SubscriptionCardPolicy.isFullyDown(section),
                    panelVisible: panelVisible
                )
            }
        }
        // 对称内边距让浮出迷你卡圆角不裁切徽章; 垂直 4pt 与 15pt 占位线叠加后徽章中心不变.
        .padding(.horizontal, 2)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var horizontalInsertionLineOverlay: some View {
        if let line = reorderEngine.insertionLine, line.axis == .horizontal {
            GeometryReader { proxy in
                SubscriptionInsertionLineView(state: line, compact: true)
                    .frame(width: 10, height: proxy.size.height + 4)
                    .position(x: CGFloat(line.position), y: proxy.size.height / 2)
            }
            .allowsHitTesting(false)
        }
    }

    /// 浮出子 NSPanel 的克隆内容; 与源项共享同一版式与展开态, 保证落位起止外观一致.
    private func floatingContent(for id: String, axis: SubscriptionReorderAxis) -> AnyView {
        guard let section = viewModel.sections.first(where: { $0.id == id }) else {
            return AnyView(EmptyView())
        }
        let outage = sharedOutage
        switch axis {
        case .vertical:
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
                    isDraggingAny: true,
                    isFloatingPreview: true
                )
            )
        case .horizontal:
            let sections = collapsedMiniSections
            let isDense = sections.count > 8
            let badgeSize: CGFloat = isDense ? 15 : 20
            let pairLayout = sections.count > 4
                ? AnyLayout(VStackLayout(spacing: 3))
                : AnyLayout(HStackLayout(spacing: 6))
            return AnyView(
                miniItemContent(
                    section: section,
                    badgeSize: badgeSize,
                    pairLayout: pairLayout,
                    outage: outage
                )
            )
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

// MARK: - 落位着陆瞬态微光 (C283)

/// 拖拽提交落位收口瞬间在目标槽位闪过一次 360ms 淡出主题强调微光，确认新位置落定；
/// 零循环动画、零 Timer，动效抑制态外层不挂载。
private struct SubscriptionLandedSlotFlash: View {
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
