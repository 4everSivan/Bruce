import BruceAppCore
import SwiftUI

extension SettingsView {
    // MARK: - 侧边栏

    /// L2 Fluent 侧栏 (定稿 settings-layout-demo.html): 平面导航, 宽度由
    /// `SettingsWindowMetrics` 按窗口内容宽度等比给出 (C152, 1000pt 窗口下 176pt),
    /// 线性图标 + 文字; C307 S3 选中态: accent 淡底 + 淡描边 + accent 文字/图标,
    /// 无左缘竖线; 未选中使用加深的 navText / navIcon 保证浅色可读, 不依赖材质模糊.
    func sidebar(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsCategory.allCases) { item in
                Button {
                    category = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 13))
                            .foregroundStyle(
                                category == item
                                    ? SettingsDemoTokens.navActiveText
                                    : SettingsDemoTokens.navIcon
                            )
                            .frame(width: 18)
                        Text(item.title)
                            .font(.system(
                                size: 12.5,
                                weight: category == item ? .semibold : .medium
                            ))
                            .foregroundStyle(
                                category == item
                                    ? SettingsDemoTokens.navActiveText
                                    : SettingsDemoTokens.navText
                            )
                        Spacer()
                        // 方案 B: 有可用更新且未处理时角标挂「系统维护」项尾部.
                        if item == .maintenance && updates.phase.showsNavigationBadge {
                            SoftwareUpdateNavigationBadge()
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        category == item ? SettingsDemoTokens.navActiveFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .overlay {
                        if category == item {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(SettingsDemoTokens.navActiveBorder, lineWidth: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(category == item ? .isSelected : [])
            }
            Spacer()
            Text(updates.localVersion?.tag ?? AppVersion.current())
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
        }
        .padding(.horizontal, 8)
        .padding(.top, 14)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(SettingsDemoTokens.nav)
    }

    /// demo .pane-title: 19px semibold 大标题.
    func paneTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(SettingsDemoTokens.text)
    }

    /// demo .caption: 11px semibold 灰色分组标题.
    func paneCaption(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(SettingsDemoTokens.text3)
            .padding(.leading, 2)
    }

    /// Bento 卡上方 18pt 分组标题条; 可选尾部 (如计数).
    func bentoCaptionBar<Tail: View>(
        _ title: String,
        @ViewBuilder tail: () -> Tail
    ) -> some View {
        HStack(alignment: .center) {
            paneCaption(title)
            Spacer()
            tail()
        }
        .frame(height: 18)
    }

    func bentoCaptionBar(_ title: String) -> some View {
        bentoCaptionBar(title) { EmptyView() }
    }
}
