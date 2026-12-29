import SwiftUI

// MARK: - Fluent 平面 token (1:1 取自 _adflow_backup/original_docs/design/settings-layout-demo.html)

/// 设置窗口 Fluent 平面配色; 不使用 macOS 材质/语义色, 保证任何主题下都是
/// 纯平面表面, 并与未来 WinUI 迁移共享同一套 token.
enum SettingsDemoTokens {
    /// 最深层底色 (picker 轨道等): dark #1B1B1B / light #EFEFEF.
    static let bg = Color.adaptive(light: Color(hex: "EFEFEF"), dark: Color(hex: "1B1B1B"))
    /// 窗口内容底: dark #242424 / light #FAFAFA.
    static let window = Color.adaptive(light: Color(hex: "FAFAFA"), dark: Color(hex: "242424"))
    /// 侧栏底: dark #1F1F1F / light #F3F3F3.
    static let nav = Color.adaptive(light: Color(hex: "F3F3F3"), dark: Color(hex: "1F1F1F"))
    /// 卡片/按钮面: dark #2C2C2C / light #FFFFFF.
    static let surface = Color.adaptive(light: Color(hex: "FFFFFF"), dark: Color(hex: "2C2C2C"))
    /// 分栏左栏柔和底面: dark #272727 / light #F7F7F7.
    static let surfaceSoft = Color.adaptive(light: Color(hex: "F7F7F7"), dark: Color(hex: "272727"))
    /// 悬停/选中浅底: dark #333333 / light #F0F0F0.
    static let surfaceHover = Color.adaptive(light: Color(hex: "F0F0F0"), dark: Color(hex: "333333"))
    /// 内部分栏选中态底面与细描边 (无左竖线高亮条, C288).
    static let railSelected = Color.adaptive(light: Color(hex: "EAECEF"), dark: Color(hex: "353538"))
    static let railSelectedBorder = Color.adaptive(light: Color.black.opacity(0.07), dark: Color.white.opacity(0.08))
    /// 分隔线/卡片描边: dark #3A3A3A / light #E2E2E2.
    static let separator = Color.adaptive(light: Color(hex: "E2E2E2"), dark: Color(hex: "3A3A3A"))
    /// 按钮描边: dark #4A4A4A / light #CFCFCF.
    static let borderStrong = Color.adaptive(light: Color(hex: "CFCFCF"), dark: Color(hex: "4A4A4A"))
    /// 正文/次级/三级文字.
    static let text = Color.adaptive(light: Color(hex: "1B1B1B"), dark: Color(hex: "F2F2F2"))
    static let text2 = Color.adaptive(light: Color(hex: "5C5C5C"), dark: Color(hex: "A8A8A8"))
    static let text3 = Color.adaptive(light: Color(hex: "9A9A9A"), dark: Color(hex: "6E6E6E"))
    /// 分段选择器高对比度与高亮浮岛体系 (C112: 彻底解决背景对比微弱难识别缺陷).
    static let segTrack = Color.adaptive(light: Color(hex: "EAECEF"), dark: Color(hex: "17191E"))
    static let segSelectedBg = Color.adaptive(light: Color(hex: "FFFFFF"), dark: Color(hex: "343946"))
    static let segSelectedBorder = Color.adaptive(light: Color.black.opacity(0.08), dark: Color.white.opacity(0.14))
    static let segSelectedText = Color.adaptive(light: Color(hex: "0F172A"), dark: Color(hex: "FFFFFF"))
    /// 侧栏未选中文字/图标 (C307 S3): 浅色加深保可读, 深色沿用柔和灰阶.
    static let navText = Color.adaptive(light: Color(hex: "474E58"), dark: Color(hex: "B7B7B7"))
    static let navIcon = Color.adaptive(light: Color(hex: "5D6672"), dark: Color(hex: "9F9F9F"))
    /// 侧栏选中态 (C307 S3 淡蓝强调): accent 10%/18% 淡底 + 淡描边 + accent 文字/图标; 不再使用左缘竖线.
    static let navActiveText = Color.adaptive(light: Color(hex: "0B5CBB"), dark: Color(hex: "9CCBFF"))
    static let navActiveFill = Color.adaptive(
        light: Color(hex: "0B5CBB").opacity(0.10),
        dark: Color(hex: "4C9CFF").opacity(0.18)
    )
    static let navActiveBorder = Color.adaptive(
        light: Color(hex: "0B5CBB").opacity(0.30),
        dark: Color(hex: "4C9CFF").opacity(0.38)
    )
    /// accent: dark #4C9CFF / light #0B5CBB.
    static let accent = Color.adaptive(light: Color(hex: "0B5CBB"), dark: Color(hex: "4C9CFF"))
    /// 状态横幅: ok 绿 / warn 黄, 13% 透明度铺底.
    static let ok = Color(hex: "4A9E5C")
    static let warn = Color(hex: "D4A843")
    static let danger = Color(hex: "E5534B")
    /// 1:1 仪表盘 IssueBadge 橙底深墨告警色 (C288 / C284).
    static let issueBadge = Color.adaptive(light: Color(hex: "EB7A0C"), dark: Color(hex: "FF9F0A"))
    static let issueInk = Color(hex: "2B1600")
    /// 设置页自定义模态层统一遮罩 (C330): 浅色轻量中性遮罩 / 深色沿用 38% 黑.
    static let modalScrim = Color.adaptive(
        light: Color.black.opacity(0.14),
        dark: Color.black.opacity(0.38)
    )
}

// MARK: - 自定义模态遮罩 (C330)

/// 设置页自定义模态层统一遮罩：浅色 14% 黑保持浅色观感，深色沿用 38% 黑；
/// 自定义 ZStack 确认层统一复用，不得硬编码固定黑色遮罩.
struct SettingsModalScrim: View {
    var body: some View {
        SettingsDemoTokens.modalScrim
            .ignoresSafeArea()
    }
}

// MARK: - 卡片 (demo .card)

/// demo 卡片: surface 底 + 1px 边框 + 8px 圆角, 行间 1px 分隔;
/// 行内边距由 FluentRow 承担, 容器本身零内边距.
struct FluentCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }
}

// MARK: - 行 (demo .row)

/// demo 行: 标题 13px + 副标题 11.5px 灰 + 右端尾件; min-height 默认 42 (C307 可传 48/56),
/// 行间分隔用 `divided` (非首行传 true).
struct FluentRow<Tail: View>: View {
    let title: String
    var sub: String? = nil
    var divided: Bool = false
    var minHeight: CGFloat = 42
    @ViewBuilder var tail: Tail

    init(
        _ title: String,
        sub: String? = nil,
        divided: Bool = false,
        minHeight: CGFloat = 42,
        @ViewBuilder tail: () -> Tail
    ) {
        self.title = title
        self.sub = sub
        self.divided = divided
        self.minHeight = minHeight
        self.tail = tail()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(SettingsDemoTokens.text)
                if let sub {
                    Text(sub)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
            }
            Spacer(minLength: 8)
            tail
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: minHeight)
        .overlay(alignment: .top) {
            if divided {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
    }
}

// MARK: - 维护页 Bento 状态槽 (C307)

/// 维护页 Bento 卡底部状态槽/底注: surfaceSoft 底 + 1pt 顶分隔, 单行内容垂直居中,
/// 固定 64pt 高度（内容区 48pt，溢出裁切）确保任何阶段内容都不改变卡片高度 (C307 / C329).
struct FluentCardSlot<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 64, alignment: .leading)
            .background(SettingsDemoTokens.surfaceSoft)
            .overlay(alignment: .top) {
                SettingsDemoTokens.separator.frame(height: 1)
            }
            .clipped()
    }
}

// MARK: - 分段选择器 (demo .picker)

/// demo 分段选择器: 柔和轨道 + 6px 圆角; 选中项高对比纯白/明亮浮岛 + 0.8px 细描边 + 软阴影 (C112).
struct FluentSegmentedPicker<Selection: Hashable>: View {
    let options: [(title: String, tag: Selection)]
    @Binding var selection: Selection
    var accessibilityHintText: String? = nil
    var horizontalPadding: CGFloat = 9
    var verticalPadding: CGFloat = 3.5
    @Environment(\.motionSuppressed) private var motionSuppressed

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.tag) { option in
                let isOn = selection == option.tag
                Button {
                    withAnimation(motionSuppressed ? nil : .spring(response: 0.22, dampingFraction: 0.85)) {
                        selection = option.tag
                    }
                } label: {
                    Text(option.title)
                        .font(.system(size: 11.5, weight: isOn ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(
                            isOn ? SettingsDemoTokens.segSelectedText : SettingsDemoTokens.text2
                        )
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, verticalPadding)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(SettingsDemoTokens.segSelectedBg)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .strokeBorder(SettingsDemoTokens.segSelectedBorder, lineWidth: 0.8)
                                    )
                                    .shadow(color: Color.black.opacity(0.10), radius: 2, x: 0, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(SettingsDemoTokens.segTrack)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .accessibilityHint(accessibilityHintText ?? "")
    }
}

// MARK: - 按钮 (demo .btn / .btn.primary / .btn.danger / .btn.link)

enum FluentButtonRole {
    case plain, primary, danger, link
}

/// demo 按钮: 12px 字, 5/12 内边距, 5px 圆角; plain = surface 底 + 描边,
/// primary = accent 实底白字, danger = 红字 (保留底与描边),
/// link = 无底无框零内边距的灰字 (按下转正文色).
/// C155: 非 link 角色统一 64pt 最小宽度并居中, 短标签按钮 (配置 / 管理 / 预览) 等宽对齐.
struct FluentButtonStyle: SwiftUI.ButtonStyle {
    /// 按钮最小占位宽度: 2~4 个汉字的行内操作共用同一尺寸, 行尾控件成列对齐.
    static let minimumWidth: CGFloat = 64

    let role: FluentButtonRole
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let padded = role != .link
        return configuration.label
            .font(.system(size: 12))
            .foregroundStyle(foreground(isPressed: configuration.isPressed))
            .padding(.horizontal, padded ? 12 : 0)
            .padding(.vertical, padded ? 5 : 0)
            .frame(minWidth: padded ? Self.minimumWidth : 0)
            .background(background(isPressed: configuration.isPressed))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
    }

    private func foreground(isPressed: Bool) -> Color {
        switch role {
        case .plain: return SettingsDemoTokens.text
        case .primary: return .white
        case .danger: return SettingsDemoTokens.danger
        case .link: return isPressed ? SettingsDemoTokens.text : SettingsDemoTokens.text2
        }
    }

    private func background(isPressed: Bool) -> Color {
        switch role {
        case .plain:
            return isPressed ? SettingsDemoTokens.surfaceHover : SettingsDemoTokens.surface
        case .primary:
            return SettingsDemoTokens.accent.opacity(isPressed ? 0.8 : 1)
        case .danger:
            return isPressed ? SettingsDemoTokens.surfaceHover : SettingsDemoTokens.surface
        case .link:
            return .clear
        }
    }

    private var border: Color {
        switch role {
        case .primary: return SettingsDemoTokens.accent
        case .plain, .danger: return SettingsDemoTokens.borderStrong
        case .link: return .clear
        }
    }
}

extension View {
    func fluentButton(_ role: FluentButtonRole = .plain) -> some View {
        buttonStyle(FluentButtonStyle(role: role))
    }
}

// MARK: - 状态点 (demo .statusdot)

struct FluentStatusDot: View {
    enum Level {
        case ok, warn, danger, off

        var color: Color {
            switch self {
            case .ok: return SettingsDemoTokens.ok
            case .warn: return SettingsDemoTokens.warn
            case .danger: return SettingsDemoTokens.danger
            case .off: return SettingsDemoTokens.text3
            }
        }
    }

    let level: Level

    var body: some View {
        Circle()
            .fill(level.color)
            .frame(width: 6.5, height: 6.5)
            .accessibilityHidden(true)
    }
}

// MARK: - 无框 24x24pt 图标按钮 (C288: 顶栏校验/删除、账号行编辑/删除、出口探测/删除统一规格)

struct FluentGhostIconButton: View {
    let systemName: String
    var iconSize: CGFloat = 14
    var isDestructive: Bool = false
    var isDisabled: Bool = false
    var helpText: String = ""
    var accessibilityLabelText: String = ""
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .regular))
                .foregroundStyle(foregroundColor)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(backgroundColor)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText.isEmpty ? helpText : accessibilityLabelText)
    }

    private var foregroundColor: Color {
        guard !isDisabled, isHovered else { return SettingsDemoTokens.text2 }
        return isDestructive ? SettingsDemoTokens.danger : SettingsDemoTokens.text
    }

    private var backgroundColor: Color {
        guard !isDisabled, isHovered else { return .clear }
        return isDestructive
            ? SettingsDemoTokens.danger.opacity(0.14)
            : SettingsDemoTokens.surfaceHover
    }
}

// MARK: - 1:1 仪表盘橙底深墨感叹号圆标 (C288)

struct SettingsIssueBadgeCircle: View {
    var diameter: CGFloat = 12

    var body: some View {
        Circle()
            .fill(SettingsDemoTokens.issueBadge)
            .frame(width: diameter, height: diameter)
            .overlay {
                Image(systemName: "exclamationmark")
                    .font(.system(size: diameter * 0.62, weight: .heavy))
                    .foregroundStyle(SettingsDemoTokens.issueInk)
            }
            .accessibilityHidden(true)
    }
}
