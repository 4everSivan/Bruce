import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 面板装配层共享的卡片容器与底栏按钮样式.

/// 面板卡片容器: 主题底色 + 描边; 不做模糊 (design/03 规则 2).
struct PanelCardContainer<Content: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale
    private let showsShadow: Bool
    private let content: Content

    init(showsShadow: Bool = true, @ViewBuilder content: () -> Content) {
        self.showsShadow = showsShadow
        self.content = content()
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
    }

    var body: some View {
        content
            .padding(.horizontal, DashboardCardHeaderLayout.cardHorizontalPadding)
            .padding(.vertical, 11)
            .background { shape.fill(theme.cardFill) }
            .overlay { edge }
            .clipShape(shape)
            .background { shadow }
    }

    /// 投影垫在卡片背后, 不让卡片内容参与离屏合成; 浮出子 NSPanel 自带海拔阴影时可关闭.
    @ViewBuilder
    private var shadow: some View {
        if showsShadow, let color = theme.visibleCardShadow {
            shape.fill(theme.cardFill).shadow(color: color, radius: 5, y: 1)
        }
    }

    @ViewBuilder
    private var edge: some View {
        switch theme.cardEdge {
        case .solid:
            shape.strokeBorder(theme.cardEdgeTop, lineWidth: 1)
        case .hairline:
            shape.strokeBorder(
                LinearGradient(
                    colors: [theme.cardEdgeTop, theme.cardEdgeBottom],
                    startPoint: .top, endPoint: .bottom
                ),
                lineWidth: 1 / displayScale
            )
        }
    }
}

extension View {
    /// 面板底栏与卡内操作按钮.
    func panelGlassButtonStyle() -> some View {
        buttonStyle(PanelButtonStyle())
    }
}

/// 纯色控件面按钮, 按下时换底色.
private struct PanelButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: theme.controlRadius, style: .continuous)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(theme.font(.label, instrument: NothingFont.mono(11)))
            .tracking(theme.tracking(0.66))
            .textCase(theme.labelCase)
            .foregroundStyle(theme.controlInk)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                configuration.isPressed ? theme.controlPressed : theme.controlFill,
                in: shape
            )
            .overlay { shape.strokeBorder(theme.controlBorder, lineWidth: 1) }
            .contentShape(shape)
    }
}

/// 面板内容高度相关动效的统一时长与曲线 (C148).
///
/// 卡片折叠/展开、多账号开合、Tab 单卡切换与面板窗口高度过渡共用同一时长,
/// 保证「外框收放」与「正文收放」是同一条时间线; 各自为政的时长会让两者互相追尾.
enum DashboardMotionTiming {
    /// 内容高度过渡时长 (秒).
    static let contentResize: TimeInterval = 0.30
    /// 内容高度过渡曲线; 窗口层用同名 CAMediaTimingFunction 对齐.
    static var contentResizeCurve: Animation { .easeInOut(duration: contentResize) }
}

// MARK: - 交换态高度测量 (C148)

/// 上报视图的自然高度 (C148).
///
/// 被测内容被外层 `.frame(height:)` 与 `.clipped()` 裁切时仍按自然高度完成布局:
/// 否则容器一收, 测量值就跟着变小, 形成「越量越矮」的回环, 展开动画会在半途失速.
private struct NaturalHeightReader: ViewModifier {
    @Binding var height: CGFloat

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { measured in
                guard measured > 0, abs(measured - height) > 0.5 else { return }
                height = measured
            }
    }
}

extension View {
    /// 把视图的自然高度写入 `height`, 供外层容器做显式高度动画 (C148).
    func readingNaturalHeight(into height: Binding<CGFloat>) -> some View {
        modifier(NaturalHeightReader(height: height))
    }
}

// MARK: - 可收起卡片标题行

/// 卡片可收起标题行 (design/03 规则 34 · C295):
/// 版式: 左标题 (定宽 76, 三卡图形区左缘齐平) + 中间内容区 + 右 chevron;
/// chevron 常态隐藏, 悬停标题行淡入 (0.15s), 展开时旋转 90°;
/// 纵向级联中标题行短点切换收放、长按 300ms 由 `DashboardStackReorderInteractionHost` 浮出排序，
/// 彻底移除旧版左侧 2×3 拖拽柄与系统拖拽代理。
struct CollapsibleCardHeader<Status: View, Mini: View>: View {
    let title: String
    let isCollapsed: Bool
    let onToggle: () -> Void
    var cardID: DashboardCardID? = nil
    @ViewBuilder let status: Status
    @ViewBuilder let mini: Mini

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var hovering = false

    /// 标题定宽 76 (C275 380pt 方案 A 紧凑齐平, 给收起态摘要多留 8pt 横向余量).
    private var resolvedTitleWidth: CGFloat { 76 }

    var body: some View {
        Button {
            withAnimation(motionSuppressed ? nil : DashboardMotionTiming.contentResizeCurve) {
                onToggle()
            }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(theme.font(.title, instrument: NothingFont.ui(11.5, weight: .semibold)))
                    .foregroundStyle(theme.cardTitle)
                    .frame(width: resolvedTitleWidth, alignment: .leading)
                // 收起摘要与展开态状态件常驻同一个占位盒, 两者都贴右缘;
                // Color.clear 占位确保当 status 与 mini 均为 EmptyView()（如 Token 卡）时仍撑满剩余宽度，
                // 让三张卡片右上角箭头逐像素右齐。
                // C233: 直接换位, 不随收放事务淡入淡出 (半透明叠在一起读作糊成一团).
                ZStack(alignment: .trailing) {
                    Color.clear.frame(height: 1)
                    mini
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .opacity(isCollapsed ? 1 : 0)
                        .allowsHitTesting(false)
                    status
                        .opacity(isCollapsed ? 0 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .animation(nil, value: isCollapsed)
                let showsChevron = isCollapsed || hovering
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.quiet)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .opacity(showsChevron ? 1 : 0)
                    .animation(
                        motionSuppressed ? nil : .easeInOut(duration: 0.15),
                        value: showsChevron
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .dashboardStackReorderHeader(cardID: cardID)
        .accessibilityLabel(title)
        .accessibilityHint(isCollapsed ? "展开卡片" : "收起卡片")
        .accessibilityValue(isCollapsed ? "已收起" : "已展开")
    }
}
