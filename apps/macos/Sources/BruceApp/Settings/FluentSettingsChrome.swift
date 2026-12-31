import SwiftUI

// MARK: - Apple 原生克制平面 token (12pt 柔圆角 / 极弱描边 / 色差分层)

/// 设置窗口共享平面配色与圆角令牌; 保持纯平面色差分层与极弱描边,
/// 统一强调整个设置中心（含更新卡与价格卡）的强调色与语义色阶.
enum SettingsDemoTokens {
    /// 统一 3 级圆角: 控件 8pt / 卡片 12pt / 窗口与弹层 16pt.
    static let radiusControl: CGFloat = 8
    static let radiusCard: CGFloat = 12
    static let radiusModal: CGFloat = 16

    /// 最深层底色 (嵌套槽/输入框/轨道): dark #18181A / light #ECECEF.
    static let bg = Color.adaptive(light: Color(hex: "ECECEF"), dark: Color(hex: "18181A"))
    /// 窗口内容底: dark #1E1E1E / light #F5F5F7.
    static let window = Color.adaptive(light: Color(hex: "F5F5F7"), dark: Color(hex: "1E1E1E"))
    /// 侧栏底: dark #252527 / light #ECECEF.
    static let nav = Color.adaptive(light: Color(hex: "ECECEF"), dark: Color(hex: "252527"))
    /// 卡片/按钮面: dark #29292B / light #FFFFFF.
    static let surface = Color.adaptive(light: Color(hex: "FFFFFF"), dark: Color(hex: "29292B"))
    /// 次级柔和底面 (状态槽/底注): dark #232325 / light #F5F5F7.
    static let surfaceSoft = Color.adaptive(light: Color(hex: "F5F5F7"), dark: Color(hex: "232325"))
    /// 悬停/选中浅底: dark #323235 / light #E8E8EC.
    static let surfaceHover = Color.adaptive(light: Color(hex: "E8E8EC"), dark: Color(hex: "323235"))
    /// 内部分栏选中态底面与细描边.
    static let railSelected = Color.adaptive(light: Color(hex: "E5E5EA"), dark: Color(hex: "343438"))
    static let railSelectedBorder = Color.adaptive(light: Color.black.opacity(0.06), dark: Color.white.opacity(0.08))
    /// 极弱分隔线/卡片描边 (Apple 原生克制色差分层).
    static let separator = Color.adaptive(light: Color.black.opacity(0.065), dark: Color.white.opacity(0.075))
    /// 按钮描边.
    static let borderStrong = Color.adaptive(light: Color.black.opacity(0.13), dark: Color.white.opacity(0.14))
    /// 正文/次级/三级文字 (三级文字达到 WCAG AA 可读性).
    static let text = Color.adaptive(light: Color(hex: "111827"), dark: Color(hex: "F5F5F7"))
    static let text2 = Color.adaptive(light: Color(hex: "4B5563"), dark: Color(hex: "A1A1A6"))
    static let text3 = Color.adaptive(light: Color(hex: "6B7280"), dark: Color(hex: "7E7E85"))
    /// 分段选择器高对比度与高亮浮岛体系.
    static let segTrack = Color.adaptive(light: Color(hex: "E7E7EC"), dark: Color(hex: "171719"))
    static let segSelectedBg = Color.adaptive(light: Color(hex: "FFFFFF"), dark: Color(hex: "35353A"))
    static let segSelectedBorder = Color.adaptive(light: Color.black.opacity(0.06), dark: Color.white.opacity(0.10))
    static let segSelectedText = Color.adaptive(light: Color(hex: "111827"), dark: Color(hex: "FFFFFF"))
    /// 方案 C 连续圆角机械拨钮令牌 (C345: 34×19pt 同心圆角, 与分段器/按钮几何一致).
    static let switchTrackActiveBorder = Color.adaptive(
        light: Color(hex: "007AFF").opacity(0.40),
        dark: Color(hex: "0A84FF").opacity(0.46)
    )
    static let switchKnobOff = Color.adaptive(light: Color(hex: "FFFFFF"), dark: Color(hex: "3A3A40"))
    static let switchKnobOffBorder = Color.adaptive(
        light: Color.black.opacity(0.09),
        dark: Color.white.opacity(0.12)
    )
    static let switchNotchOff = Color.adaptive(
        light: Color.black.opacity(0.18),
        dark: Color.white.opacity(0.24)
    )
    /// 侧栏未选中文字/图标.
    static let navText = Color.adaptive(light: Color(hex: "474E58"), dark: Color(hex: "B8B8BE"))
    static let navIcon = Color.adaptive(light: Color(hex: "5D6672"), dark: Color(hex: "9A9AA2"))
    /// 侧栏选中态 (Apple 原生克制强调底 + 细描边).
    static let navActiveText = Color.adaptive(light: Color(hex: "007AFF"), dark: Color(hex: "409CFF"))
    static let navActiveFill = Color.adaptive(
        light: Color(hex: "007AFF").opacity(0.10),
        dark: Color(hex: "0A84FF").opacity(0.16)
    )
    static let navActiveBorder = Color.adaptive(
        light: Color(hex: "007AFF").opacity(0.24),
        dark: Color(hex: "0A84FF").opacity(0.32)
    )
    /// 统一主强调色: dark #0A84FF / light #007AFF.
    static let accent = Color.adaptive(light: Color(hex: "007AFF"), dark: Color(hex: "0A84FF"))
    /// 统一语义状态色 (浅/深双套自适应).
    static let ok = Color.adaptive(light: Color(hex: "1E8E4E"), dark: Color(hex: "3FB968"))
    static let warn = Color.adaptive(light: Color(hex: "B4690E"), dark: Color(hex: "E5A93B"))
    static let danger = Color.adaptive(light: Color(hex: "D93830"), dark: Color(hex: "F06058"))
    /// Token 构成微条三色 (4A: Input / Cache Read / Output).
    static let tokenInput = Color.adaptive(light: Color(hex: "007AFF"), dark: Color(hex: "4C9CFF"))
    static let tokenCache = ok
    static let tokenOutput = Color.adaptive(light: Color(hex: "7C3AED"), dark: Color(hex: "A78BFA"))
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

/// 卡片: surface 底 + 极弱 1px 描边 + 12pt 柔圆角;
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
        .clipShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous)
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

/// 分段选择器: 柔和轨道 + 8pt 柔圆角; 选中项高对比浮岛通过 matchedGeometryEffect 弹簧滑动 (Emil 动效).
struct FluentSegmentedPicker<Selection: Hashable>: View {
    let options: [(title: String, tag: Selection)]
    @Binding var selection: Selection
    var accessibilityHintText: String? = nil
    var horizontalPadding: CGFloat = 10
    var verticalPadding: CGFloat = 4
    @Environment(\.motionSuppressed) private var motionSuppressed
    @Namespace private var thumbNamespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.tag) { option in
                let isOn = selection == option.tag
                Button {
                    withAnimation(motionSuppressed ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                        selection = option.tag
                    }
                } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: isOn ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(
                            isOn ? SettingsDemoTokens.segSelectedText : SettingsDemoTokens.text2
                        )
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, verticalPadding)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(SettingsDemoTokens.segSelectedBg)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(SettingsDemoTokens.segSelectedBorder, lineWidth: 0.8)
                                    )
                                    .shadow(color: Color.black.opacity(0.10), radius: 2, x: 0, y: 1)
                                    .matchedGeometryEffect(id: "segThumb", in: thumbNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(SettingsDemoTokens.segTrack)
        .clipShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .accessibilityHint(accessibilityHintText ?? "")
    }
}

// MARK: - 按钮 (8pt 柔圆角 + Emil 物理按压 scale 0.96)

enum FluentButtonRole {
    case plain, primary, danger, link
}

/// 按钮: 12px 字, 8pt 柔圆角; 按压时 0.96 物理微缩回弹 (尊重 motionSuppressed);
/// C155: 非 link 角色统一 64pt 最小宽度并居中, 短标签按钮等宽对齐.
struct FluentButtonStyle: SwiftUI.ButtonStyle {
    /// 按钮最小占位宽度: 2~4 个汉字的行内操作共用同一尺寸, 行尾控件成列对齐.
    static let minimumWidth: CGFloat = 64

    let role: FluentButtonRole
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.motionSuppressed) private var motionSuppressed

    func makeBody(configuration: Configuration) -> some View {
        let padded = role != .link
        let pressed = configuration.isPressed && isEnabled
        return configuration.label
            .font(.system(size: 12, weight: role == .primary ? .semibold : .medium))
            .foregroundStyle(foreground(isPressed: pressed))
            .padding(.horizontal, padded ? 12 : 0)
            .padding(.vertical, padded ? 6 : 0)
            .frame(minWidth: padded ? Self.minimumWidth : 0)
            .background(background(isPressed: pressed))
            .clipShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusControl, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .scaleEffect(padded && pressed && !motionSuppressed ? 0.96 : 1.0)
            .animation(
                motionSuppressed ? nil : .spring(response: 0.22, dampingFraction: 0.72),
                value: pressed
            )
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

    func fluentSwitch() -> some View {
        toggleStyle(FluentSwitchToggleStyle())
    }
}

// MARK: - 开关 (C345: 方案 C 34×19pt 连续圆角机械拨钮, 与 8pt 分段器/按钮体系同源)

/// 方案 C 连续圆角机械拨钮: 34×19pt 外槽 (6pt 连续圆角) + 15×14pt 拨钮 (3.5pt 同心圆角 = 6 - 2.5pt 内边距),
/// 拨钮中心配精密微刻线; OFF 沿用 segTrack 凹槽与中性浮岛, ON 切换 accent 拨钮与淡蓝外槽描边;
/// 悬停提亮描边、按压 0.95 物理微缩与 Emil 弹簧回弹均严格遵守 motionSuppressed.
struct FluentSwitchToggleStyle: ToggleStyle {
    static let trackWidth: CGFloat = 34
    static let trackHeight: CGFloat = 19
    static let trackCornerRadius: CGFloat = 6
    static let inset: CGFloat = 2.5
    static let knobWidth: CGFloat = 15
    static let knobHeight: CGFloat = 14
    static let knobCornerRadius: CGFloat = 3.5

    func makeBody(configuration: Configuration) -> some View {
        FluentSwitchBody(isOn: configuration.$isOn)
    }
}

private struct FluentSwitchBody: View {
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var isHovered = false

    private var trackBorder: Color {
        if isOn { return SettingsDemoTokens.switchTrackActiveBorder }
        return isHovered && isEnabled ? SettingsDemoTokens.borderStrong : SettingsDemoTokens.separator
    }

    private var knobOffsetX: CGFloat {
        isOn
            ? FluentSwitchToggleStyle.trackWidth - FluentSwitchToggleStyle.inset - FluentSwitchToggleStyle.knobWidth
            : FluentSwitchToggleStyle.inset
    }

    var body: some View {
        Button {
            withAnimation(motionSuppressed ? nil : .spring(response: 0.24, dampingFraction: 0.80)) {
                isOn.toggle()
            }
        } label: {
            EmptyView()
        }
        .buttonStyle(
            FluentSwitchButtonStyle(
                isOn: isOn,
                trackBorder: trackBorder,
                knobOffsetX: knobOffsetX,
                isEnabled: isEnabled,
                motionSuppressed: motionSuppressed
            )
        )
        .onHover { isHovered = $0 }
        .opacity(isEnabled ? 1 : 0.42)
        .accessibilityValue(isOn ? "开启" : "关闭")
    }
}

private struct FluentSwitchButtonStyle: SwiftUI.ButtonStyle {
    let isOn: Bool
    let trackBorder: Color
    let knobOffsetX: CGFloat
    let isEnabled: Bool
    let motionSuppressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: FluentSwitchToggleStyle.trackCornerRadius, style: .continuous)
                .fill(SettingsDemoTokens.segTrack)
                .overlay(
                    RoundedRectangle(cornerRadius: FluentSwitchToggleStyle.trackCornerRadius, style: .continuous)
                        .strokeBorder(trackBorder, lineWidth: 1)
                )

            RoundedRectangle(cornerRadius: FluentSwitchToggleStyle.knobCornerRadius, style: .continuous)
                .fill(isOn ? SettingsDemoTokens.accent : SettingsDemoTokens.switchKnobOff)
                .overlay {
                    if !isOn {
                        RoundedRectangle(cornerRadius: FluentSwitchToggleStyle.knobCornerRadius, style: .continuous)
                            .strokeBorder(SettingsDemoTokens.switchKnobOffBorder, lineWidth: 0.8)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                        .fill(isOn ? Color.white.opacity(0.90) : SettingsDemoTokens.switchNotchOff)
                        .frame(width: 1.5, height: isOn ? 6.5 : 5.5)
                }
                .frame(
                    width: FluentSwitchToggleStyle.knobWidth,
                    height: FluentSwitchToggleStyle.knobHeight
                )
                .shadow(
                    color: Color.black.opacity(isOn ? 0.24 : 0.16),
                    radius: isOn ? 2 : 1.5,
                    x: 0,
                    y: 1
                )
                .scaleEffect(pressed && !motionSuppressed ? 0.95 : 1.0)
                .offset(x: knobOffsetX)
                .animation(
                    motionSuppressed ? nil : .spring(response: 0.24, dampingFraction: 0.80),
                    value: isOn
                )
                .animation(
                    motionSuppressed ? nil : .spring(response: 0.20, dampingFraction: 0.74),
                    value: pressed
                )
        }
        .frame(
            width: FluentSwitchToggleStyle.trackWidth,
            height: FluentSwitchToggleStyle.trackHeight,
            alignment: .leading
        )
        .contentShape(
            RoundedRectangle(cornerRadius: FluentSwitchToggleStyle.trackCornerRadius, style: .continuous)
        )
    }
}

// MARK: - 状态点 (支持 4B 实时探针/通道呼吸脉冲态, 严守 motionSuppressed)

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
    var pulsing: Bool = false
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var pulseActive = false

    private var shouldPulse: Bool {
        pulsing && level == .ok && !motionSuppressed
    }

    var body: some View {
        ZStack {
            if shouldPulse {
                Circle()
                    .fill(level.color.opacity(pulseActive ? 0.0 : 0.42))
                    .frame(width: 7, height: 7)
                    .scaleEffect(pulseActive ? 2.2 : 1.0)
                    .onAppear {
                        pulseActive = false
                        withAnimation(.easeOut(duration: 1.9).repeatForever(autoreverses: false)) {
                            pulseActive = true
                        }
                    }
                    .onDisappear {
                        pulseActive = false
                    }
            }
            Circle()
                .fill(level.color)
                .frame(width: 7, height: 7)
        }
        .frame(width: 8, height: 8)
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
