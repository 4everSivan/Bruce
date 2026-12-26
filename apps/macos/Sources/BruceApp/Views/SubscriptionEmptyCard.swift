import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 订阅卡空状态 (C157): 未配置 / 已配置但无数据两态.
// 只排内容, 卡片容器 (PanelCardContainer) 由面板装配层统一提供, 与其余卡片同构.
// 不读取凭证或 artifact, 全部展示值来自 SubscriptionEmptyStateViewModel.

struct SubscriptionEmptyCard: View {
    let viewModel: SubscriptionEmptyStateViewModel
    var isCollapsed: Bool = false
    var onToggleCollapse: () -> Void = {}
    var onAction: () -> Void = {}

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var expandedHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CollapsibleCardHeader(
                title: "订阅用量",
                isCollapsed: isCollapsed,
                onToggle: onToggleCollapse,
                cardID: .subscription
            ) {
                statusLabel
            } mini: {
                statusLabel
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            ZStack(alignment: .top) {
                if !isCollapsed {
                    expandedContent
                        .readingNaturalHeight(into: $expandedHeight)
                        .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.22)))
                }
            }
            .frame(
                height: isCollapsed
                    ? DashboardSwapHeight.collapsed
                    : DashboardSwapHeight.target(measured: expandedHeight),
                alignment: .top
            )
            .clipped()
        }
        .clipped()
    }

    // MARK: - 标题行状态词

    private var statusLabel: some View {
        Text(viewModel.statusText)
            .font(theme.font(.micro, instrument: NothingFont.mono(9)))
            .foregroundStyle(theme.tertiary)
    }

    // MARK: - 展开态

    private var expandedContent: some View {
        VStack(spacing: 7) {
            emptyMessage
            Button(action: onAction) {
                Text(viewModel.actionTitle)
                    .font(theme.font(.label, instrument: NothingFont.mono(10)))
                    .tracking(theme.tracking(0.6))
            }
            .panelGlassButtonStyle()
            .accessibilityLabel(viewModel.actionTitle)
            .dashboardStackReorderExcludeControl()
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, 3)
    }

    /// 图标 + 标题 + 说明合并为一个无障碍元素, 按钮保持独立可操作.
    private var emptyMessage: some View {
        VStack(spacing: 7) {
            Image(systemName: viewModel.systemImage)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(theme.secondary)
                .frame(width: 36, height: 36)
                .overlay {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(
                            theme.borderStrong,
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                        )
                }

            Text(viewModel.title)
                .font(theme.font(.name, instrument: NothingFont.ui(11.5, weight: .semibold)))
                .foregroundStyle(theme.display)

            Text(viewModel.message)
                .font(theme.font(.label, instrument: NothingFont.ui(10)))
                .foregroundStyle(theme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(1.5)
                .frame(maxWidth: 258)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "订阅用量，\(viewModel.statusText)。\(viewModel.title)，\(viewModel.message)"
        )
    }
}
