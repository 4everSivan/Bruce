import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension SettingsView {
    // MARK: - 侧边栏 (C344: 顶部固定添加服务+出口校验 / 中间订阅服务独立滚动 / 底部 5 项系统导航)

    /// 底部锚定的 5 项系统导航 (移除「订阅服务」, 由上方订阅列表与工具栏直接承载).
    var bottomNavigationCategories: [SettingsCategory] {
        SettingsCategory.allCases.filter { $0 != .subscription }
    }

    private var hasAnyFailedEgressChannel: Bool {
        coordinator.egressGroups.groups.contains { channelIsFailed($0) }
    }

    func sidebar(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sidebarTopActionBar

            sidebarSubscriptionList

            sidebarBottomNavigation
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(SettingsDemoTokens.nav)
    }

    // MARK: - 顶部固定工具栏: [＋ 添加服务] + [🛡 出口校验]

    private var sidebarTopActionBar: some View {
        let isAddSelected = category == .subscription && subscriptionRailSelection == .addService
        let isEgressSelected = category == .subscription && subscriptionRailSelection == .egress

        return HStack(spacing: 6) {
            Button {
                addServiceSearchQuery = ""
                category = .subscription
                subscriptionRailSelection = .addService
                showsRoutePopover = false
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isAddSelected ? SettingsDemoTokens.navActiveText : SettingsDemoTokens.accent)
                    Text("添加服务")
                        .font(.system(size: 12.5, weight: isAddSelected ? .semibold : .medium))
                        .foregroundStyle(isAddSelected ? SettingsDemoTokens.navActiveText : SettingsDemoTokens.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(
                    isAddSelected ? SettingsDemoTokens.navActiveFill : SettingsDemoTokens.surface,
                    in: RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                        .strokeBorder(
                            isAddSelected ? SettingsDemoTokens.navActiveBorder : SettingsDemoTokens.borderStrong,
                            lineWidth: 1
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isAddSelected ? .isSelected : [])
            .help("添加订阅服务")

            Button {
                category = .subscription
                subscriptionRailSelection = .egress
                showsRoutePopover = false
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "shield")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isEgressSelected ? SettingsDemoTokens.navActiveText : SettingsDemoTokens.navIcon)
                        .frame(width: 34, height: 34)
                        .background(
                            isEgressSelected ? SettingsDemoTokens.navActiveFill : SettingsDemoTokens.surface,
                            in: RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                                .strokeBorder(
                                    isEgressSelected ? SettingsDemoTokens.navActiveBorder : SettingsDemoTokens.borderStrong,
                                    lineWidth: 1
                                )
                        )

                    if hasAnyFailedEgressChannel {
                        Circle()
                            .fill(SettingsDemoTokens.warn)
                            .frame(width: 6, height: 6)
                            .overlay(
                                Circle()
                                    .strokeBorder(SettingsDemoTokens.surface, lineWidth: 1.2)
                            )
                            .offset(x: -5, y: 5)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasAnyFailedEgressChannel ? "出口校验（存在异常通道）" : "出口校验")
            .accessibilityAddTraits(isEgressSelected ? .isSelected : [])
            .help("出口校验")
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) {
            SettingsDemoTokens.separator.frame(height: 1)
        }
    }

    // MARK: - 中间独立滚动区: 已添加订阅服务列表 (极细悬浮滚动条 + 上下边缘渐隐, 无搜索框)

    private var sidebarSubscriptionList: some View {
        let providers = visibleSubscriptionProviders
        return Group {
            if providers.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "square.3.layers.3d")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(SettingsDemoTokens.text3.opacity(0.8))
                    Text("暂无服务")
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SidebarScrollFadeHost(
                    metrics: sidebarScrollController.metrics,
                    isHovered: sidebarListHovered,
                    motionSuppressed: motionSuppressed,
                    onDragFraction: { fraction in
                        sidebarScrollController.scrollTo(fraction: fraction)
                    }
                ) {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 2) {
                            SlimOverlayScrollBridge(
                                controller: sidebarScrollController,
                                contentVersion: providers.count
                            )
                            .frame(width: 0, height: 0)

                            ForEach(providers, id: \.self) { id in
                                sidebarProviderRow(id)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                }
                .onHover { hovering in
                    sidebarListHovered = hovering
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sidebarProviderRow(_ id: SubscriptionProviderID) -> some View {
        let isSelected = category == .subscription && subscriptionRailSelection == .provider(id)
        let accounts = accountItems(for: id)
        let egress = egressState(for: id)
        let hasWarn = accounts.contains { $0.authorizationState != .connected || $0.storageBlocked }
        let dotLevel: FluentStatusDot.Level = egress.isFailed
            ? .warn
            : (accounts.isEmpty ? .off : (hasWarn ? .warn : .ok))

        return Button {
            category = .subscription
            subscriptionRailSelection = .provider(id)
            showsRoutePopover = false
        } label: {
            HStack(spacing: 9) {
                ProviderBrandBadge(providerID: id.rawValue, name: id.displayName, size: 20)
                    .modifier(SettingsProviderCornerBadgeModifier(egressState: egress, badgeDiameter: 10))
                Text(id.displayName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? SettingsDemoTokens.navActiveText : SettingsDemoTokens.navText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    if accounts.count > 1 {
                        Text("\(accounts.count)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    FluentStatusDot(level: dotLevel, pulsing: dotLevel == .ok)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                isSelected ? SettingsDemoTokens.navActiveFill : Color.clear,
                in: RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                        .strokeBorder(SettingsDemoTokens.navActiveBorder, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 底部锚定区: 5 项系统导航 + 极简无底线版本号

    private var sidebarBottomNavigation: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(bottomNavigationCategories) { item in
                let isSelected = category == item
                Button {
                    category = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 13.5))
                            .foregroundStyle(
                                isSelected
                                    ? SettingsDemoTokens.navActiveText
                                    : SettingsDemoTokens.navIcon
                            )
                            .frame(width: 18)
                        Text(item.title)
                            .font(.system(
                                size: 12.5,
                                weight: isSelected ? .semibold : .medium
                            ))
                            .foregroundStyle(
                                isSelected
                                    ? SettingsDemoTokens.navActiveText
                                    : SettingsDemoTokens.navText
                            )
                        Spacer()
                        if item == .maintenance && updates.phase.showsNavigationBadge {
                            SoftwareUpdateNavigationBadge()
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(
                        isSelected ? SettingsDemoTokens.navActiveFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                    )
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                                .strokeBorder(SettingsDemoTokens.navActiveBorder, lineWidth: 1)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }

            Button {
                category = .maintenance
            } label: {
                Text(updates.localVersion?.tag ?? AppVersion.current())
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text3.opacity(0.75))
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("查看软件更新")
        }
        .padding(.top, 8)
        .overlay(alignment: .top) {
            SettingsDemoTokens.separator.frame(height: 1)
        }
    }

    /// 页面主标题: 20pt semibold.
    func paneTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(SettingsDemoTokens.text)
    }

    /// 分组标题: 12pt semibold 次级文字.
    func paneCaption(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(SettingsDemoTokens.text2)
            .padding(.leading, 4)
    }

    /// Bento 卡上方 20pt 分组标题条; 可选尾部 (如计数).
    func bentoCaptionBar<Tail: View>(
        _ title: String,
        @ViewBuilder tail: () -> Tail
    ) -> some View {
        HStack(alignment: .center) {
            paneCaption(title)
            Spacer()
            tail()
        }
        .frame(height: 20)
    }

    func bentoCaptionBar(_ title: String) -> some View {
        bentoCaptionBar(title) { EmptyView() }
    }
}

/// 隔离观察侧栏滚动指标的宿主容器: 提供极细悬浮滚动条与上下 16pt 边缘渐隐遮罩,
/// 避免高频滚动触发外层 `SettingsView` 重绘.
private struct SidebarScrollFadeHost<Content: View>: View {
    @ObservedObject var metrics: SlimOverlayScrollController.Metrics
    let isHovered: Bool
    let motionSuppressed: Bool
    let onDragFraction: (CGFloat) -> Void
    @ViewBuilder var content: () -> Content

    private var showsTopFade: Bool {
        metrics.isScrollable && metrics.offsetY > 2
    }

    private var showsBottomFade: Bool {
        metrics.isScrollable && (metrics.maxOffset - metrics.offsetY) > 2
    }

    var body: some View {
        content()
            .overlay(alignment: .top) {
                if showsTopFade {
                    LinearGradient(
                        colors: [SettingsDemoTokens.nav, SettingsDemoTokens.nav.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 16)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if showsBottomFade {
                    LinearGradient(
                        colors: [SettingsDemoTokens.nav.opacity(0), SettingsDemoTokens.nav],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 16)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .trailing) {
                SlimOverlayScrollbar(
                    coordinateSpaceName: "SidebarSubscriptionScrollbar",
                    metrics: metrics,
                    isHostHovered: isHovered,
                    motionSuppressed: motionSuppressed,
                    onDragFraction: onDragFraction
                )
            }
    }
}
