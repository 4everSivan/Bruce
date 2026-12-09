import BruceAppCore
import SwiftUI

extension SettingsView {
    // MARK: - 侧边栏

    /// L2 Fluent 侧栏 (定稿 settings-layout-demo.html): 平面导航, 宽度由
    /// `SettingsWindowMetrics` 按窗口内容宽度等比给出 (C152, 1000pt 窗口下 176pt),
    /// 线性图标 + 文字; 选中项浅底 + 左缘 3pt accent 指示条;
    /// 不依赖材质模糊与彩色图标底, 为跨平台 (WinUI NavigationView) 同构设计.
    func sidebar(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsCategory.allCases) { item in
                Button {
                    category = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 13))
                            .frame(width: 18)
                        Text(item.title)
                            .font(.system(
                                size: 12.5,
                                weight: category == item ? .semibold : .regular
                            ))
                        Spacer()
                        // 方案 B: 有可用更新且未处理时角标挂「维护」项尾部.
                        if item == .maintenance && updates.phase.showsNavigationBadge {
                            SoftwareUpdateNavigationBadge()
                        }
                    }
                    .foregroundStyle(category == item ? Color.primary : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        category == item ? SettingsDemoTokens.navSelected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    // 左缘 accent 指示条 (Fluent NavigationView 同款)
                    .overlay(alignment: .leading) {
                        if category == item {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Color.accentColor)
                                .frame(width: 3)
                                .padding(.vertical, 9)
                                .padding(.leading, -6)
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

    /// demo crumb: 面板标题上方的灰色小字分类名.
    func crumb(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11))
            .foregroundStyle(SettingsDemoTokens.text3)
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
}
