import SwiftUI
import BruceAppCore
import BruceOnboardingCore

// MARK: - 状态预警微气泡视图 (design/03 §14 & §33 · C292)

/// 订阅额度与网络出口状态预警微气泡视图 (308pt 紧凑单卡, 四主题自适应).
///
/// 规格契约:
/// - 宽度固定 308pt (`QuotaAlertBubbleLayout.width`), 左侧品牌徽章 30pt (`QuotaAlertBubbleLayout.iconSize`),
///   量条高度 5pt (`QuotaAlertBubbleLayout.meterHeight`);
/// - 全部颜色、字体、圆角、边框与量条样式取自 `ThemeSpec`, 视图层零主题名分支:
///   - Nothing: 8pt 硬朗方角 + 1px 实线描边 + Doto/Space Grotesk/Space Mono + 14 段方角量条;
///   - 原生 / 石墨 / 松绿: 各自 14 / 11 / 12pt 连续圆角 + 顶部发丝高光边 + 系统/圆体字体与 SF Mono 数字 +
///     连续胶囊或微圆角分段量条 + 图形色/文字色双分保证深浅对比度;
/// - 多条告警项之间以 1px 发丝线分隔, 关闭按钮收敛于首行右侧并带悬停态;
/// - 视图可见期间以 1s 内部定时器跳动读秒, 离窗即销毁, 保持 0% CPU 空转;
/// - 全部入场缩放与量条填充过渡受 `\.motionSuppressed` (C145) 门控.
struct QuotaAlertBubbleView: View {
    let items: [StatusBubbleAlertItem]
    /// 独立预览时可为 true 以绘制实色底板; 在 `QuotaAlertBubblePanel` 中由底层 AppKit 表面承载, 默认 false.
    var rendersBackdrop: Bool = false
    var onOpenDashboard: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onClose: () -> Void = {}
    var onHoverChange: (Bool) -> Void = { _ in }

    init(
        items: [StatusBubbleAlertItem],
        rendersBackdrop: Bool = false,
        onOpenDashboard: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {},
        onHoverChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.items = items
        self.rendersBackdrop = rendersBackdrop
        self.onOpenDashboard = onOpenDashboard
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
        self.onHoverChange = onHoverChange
    }

    init(
        alerts: [QuotaAlert],
        rendersBackdrop: Bool = false,
        onOpenDashboard: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {},
        onHoverChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.items = alerts.map { .quota($0) }
        self.rendersBackdrop = rendersBackdrop
        self.onOpenDashboard = onOpenDashboard
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
        self.onHoverChange = onHoverChange
    }

    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var now: Date = Date()
    @State private var timer: Timer?
    @State private var contentPresented: Bool = false
    @State private var meterRevealed: Bool = false

    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private var bubbleShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CGFloat(theme.alertBubbleRadius), style: .continuous)
    }

    private var effectiveContentScale: CGFloat {
        guard QuotaAlertBubbleMotion.allowsMotion(motionSuppressed: motionSuppressed) else {
            return 1.0
        }
        return contentPresented ? 1.0 : QuotaAlertBubbleMotion.enterInitialScale
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(theme.border)
                        .frame(height: 1 / displayScale)
                        .padding(.vertical, QuotaAlertBubbleLayout.rowSpacing)
                }

                switch item {
                case .quota(let alert):
                    quotaAlertRow(alert: alert, showsCloseButton: index == 0)
                case .egressIssue(let egressAlert):
                    egressAlertRow(alert: egressAlert, showsCloseButton: index == 0)
                }
            }
        }
        .scaleEffect(effectiveContentScale, anchor: .top)
        .padding(.horizontal, QuotaAlertBubbleLayout.horizontalPadding)
        .padding(.vertical, QuotaAlertBubbleLayout.verticalPadding)
        .frame(width: QuotaAlertBubbleLayout.width)
        .background {
            if rendersBackdrop {
                bubbleShape.fill(theme.alertBubbleFill)
            }
        }
        .overlay { bubbleEdge }
        .clipShape(bubbleShape)
        .contentShape(bubbleShape)
        .onHover { isHovered in
            onHoverChange(isHovered)
        }
        .onAppear {
            now = Date()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                Task { @MainActor in
                    now = Date()
                }
            }
            if QuotaAlertBubbleMotion.allowsMotion(motionSuppressed: motionSuppressed) {
                DispatchQueue.main.async {
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: QuotaAlertBubbleMotion.enterDuration)) {
                        contentPresented = true
                    }
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: QuotaAlertBubbleMotion.meterFillDuration)) {
                        meterRevealed = true
                    }
                }
            } else {
                contentPresented = true
                meterRevealed = true
            }
        }
        .onDisappear {
            timer?.invalidate()
            timer = nil
        }
    }

    // MARK: - 外框发丝/实线描边

    @ViewBuilder
    private var bubbleEdge: some View {
        switch theme.cardEdge {
        case .solid:
            bubbleShape.strokeBorder(theme.borderStrong, lineWidth: 1)
        case .hairline:
            bubbleShape.strokeBorder(
                LinearGradient(
                    colors: [theme.cardEdgeTop, theme.cardEdgeBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1 / displayScale
            )
        }
    }

    // MARK: - 单服务额度超限告警条目 (点击跳主看板)

    @ViewBuilder
    private func quotaAlertRow(alert: QuotaAlert, showsCloseButton: Bool) -> some View {
        let level = alertMeterLevel(tier: alert.tier)
        let markColor = theme.levelMark(level)
        let inkColor = theme.levelInk(level)
        let percent = Int(alert.usedPercent.rounded())
        let countdown = formatCountdown(resetsAt: alert.resetsAt, resetText: alert.resetText)
        let shouldReveal = !QuotaAlertBubbleMotion.allowsMotion(motionSuppressed: motionSuppressed)
            || meterRevealed
        let usedFraction = shouldReveal ? min(max(alert.usedPercent / 100.0, 0.0), 1.0) : 0.0

        HStack(alignment: .center, spacing: 10) {
            Button {
                onOpenDashboard()
            } label: {
                ProviderBrandBadge(
                    providerID: alert.providerID
                        ?? SubscriptionPresentationPolicy.providerID(forServiceID: alert.serviceID),
                    name: alert.serviceName,
                    size: QuotaAlertBubbleLayout.iconSize
                )
            }
            .buttonStyle(.plain)

            Button {
                onOpenDashboard()
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(alert.serviceName)
                            .font(theme.font(.name, instrument: NothingFont.ui(12, weight: .semibold)))
                            .foregroundStyle(theme.display)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        HStack(alignment: .center, spacing: 6) {
                            windowCardChip(alert.windowLabel)

                            if let countdown {
                                Text(countdown)
                                    .font(theme.font(.microNumberStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                                    .monospacedDigit()
                                    .foregroundStyle(inkColor)
                                    .fixedSize()
                            }
                        }
                        .layoutPriority(1)
                    }

                    HStack(alignment: .center, spacing: 8) {
                        quotaMeter(usedFraction: usedFraction, fill: markColor)

                        Text("\(percent)%")
                            .font(theme.font(.value, instrument: NothingFont.mono(11.5, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(inkColor)
                            .fixedSize()
                    }
                }
            }
            .buttonStyle(.plain)

            trailingCloseSlot(visible: showsCloseButton)
        }
    }

    // MARK: - 单服务出口阻断异常条目 (点击跳设置中心订阅面板)

    @ViewBuilder
    private func egressAlertRow(alert: EgressAlertItem, showsCloseButton: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                onOpenSettings()
            } label: {
                ProviderBrandBadge(
                    providerID: alert.providerID
                        ?? SubscriptionPresentationPolicy.providerID(forServiceID: alert.serviceID),
                    name: alert.serviceName,
                    size: QuotaAlertBubbleLayout.iconSize
                )
            }
            .buttonStyle(.plain)

            Button {
                onOpenSettings()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(alert.serviceName)
                            .font(theme.font(.name, instrument: NothingFont.ui(12, weight: .semibold)))
                            .foregroundStyle(theme.display)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        egressBadge(alert.badgeText)
                            .layoutPriority(1)
                    }

                    Text(alert.explanation)
                        .font(theme.font(.micro, instrument: NothingFont.mono(9.5)))
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .buttonStyle(.plain)

            trailingCloseSlot(visible: showsCloseButton)
        }
    }

    // MARK: - 主题自适应量条与辅助组件

    @ViewBuilder
    private func quotaMeter(usedFraction: Double, fill: Color) -> some View {
        switch theme.meter {
        case .segmented:
            let segmentRadius = CGFloat(theme.meterSegmentRadius)
            ZStack(alignment: .leading) {
                HStack(spacing: 1.5) {
                    ForEach(0..<QuotaAlertBubbleLayout.segmentedMeterCount, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .fill(theme.meterTrack)
                            .frame(height: QuotaAlertBubbleLayout.meterHeight)
                    }
                }
                AlertSegmentedFillShape(
                    fraction: usedFraction,
                    segmentCount: QuotaAlertBubbleLayout.segmentedMeterCount,
                    spacing: 1.5,
                    cornerRadius: segmentRadius
                )
                .fill(fill)
            }
            .frame(height: QuotaAlertBubbleLayout.meterHeight)

        case .continuous:
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.meterTrack)
                    Capsule()
                        .fill(fill)
                        .frame(
                            width: usedFraction > 0.0005
                                ? max(QuotaAlertBubbleLayout.meterHeight, proxy.size.width * usedFraction)
                                : 0
                        )
                        .opacity(usedFraction > 0.0005 ? 1 : 0)
                }
            }
            .frame(height: QuotaAlertBubbleLayout.meterHeight)
        }
    }

    @ViewBuilder
    private func trailingCloseSlot(visible: Bool) -> some View {
        if visible {
            QuotaAlertCloseButton(action: onClose)
        } else {
            Color.clear.frame(width: 18, height: 18)
        }
    }

    /// 出口拦截微胶囊标签
    @ViewBuilder
    private func egressBadge(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(theme.tagRadius), style: .continuous)
        Text(text)
            .font(theme.font(.captionNumberStrong, instrument: NothingFont.mono(8.5, weight: .bold)))
            .foregroundStyle(theme.issueInk)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(shape.fill(theme.issueFill))
            .overlay(shape.strokeBorder(theme.issueLine, lineWidth: 1))
    }

    /// 周期窗口微胶囊标签 (严格单行不折行)
    @ViewBuilder
    private func windowCardChip(_ label: String) -> some View {
        let text = formattedWindowLabel(label)
        let shape = RoundedRectangle(cornerRadius: CGFloat(theme.tagRadius), style: .continuous)
        Text(text)
            .font(theme.font(.caption, instrument: NothingFont.mono(8.5)))
            .foregroundStyle(theme.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1)
            .background(shape.fill(theme.chipFill))
            .overlay(shape.strokeBorder(theme.border, lineWidth: 1))
    }

    private func formattedWindowLabel(_ label: String) -> String {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.contains("5") && (clean.contains("小时") || clean.contains("h")) {
            return "每5小时"
        }
        if clean.contains("周") || clean.contains("week") {
            return "每周"
        }
        if clean.contains("月") || clean.contains("month") {
            return "每月"
        }
        if clean.contains("天") || clean.contains("日") || clean.contains("day") {
            return "每日"
        }
        return clean.replacingOccurrences(of: " ", with: "")
    }

    // MARK: - 辅助计算

    private func alertMeterLevel(tier: Int) -> MeterLevel {
        switch tier {
        case 95...:
            return .critical
        case 80...:
            return .warning
        default:
            return .normal
        }
    }

    private func formatCountdown(resetsAt: String?, resetText: String?) -> String? {
        guard let resetsAt, !resetsAt.isEmpty else {
            return resetText
        }
        let targetDate = Self.isoFormatterWithFractional.date(from: resetsAt)
            ?? Self.isoFormatterStandard.date(from: resetsAt)
        guard let target = targetDate else {
            return resetText
        }
        let seconds = Int(target.timeIntervalSince(now))
        if seconds <= 0 {
            return "00:00:00"
        }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}

// MARK: - 关闭微按钮 (带悬停微底反馈)

private struct QuotaAlertCloseButton: View {
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(hovering ? theme.display : theme.secondary)
                .frame(width: 18, height: 18)
                .background(
                    Circle().fill(hovering ? theme.controlFill : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("关闭提示")
    }
}

// MARK: - 分段量条可动画填充 Shape

private struct AlertSegmentedFillShape: Shape {
    var fraction: Double
    let segmentCount: Int
    let spacing: CGFloat
    let cornerRadius: CGFloat

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let totalSpacing = CGFloat(segmentCount - 1) * spacing
        let segmentWidth = max((rect.width - totalSpacing) / CGFloat(segmentCount), 0)
        let filledCount = min(segmentCount, max(0, Int((fraction * Double(segmentCount)).rounded())))
        var path = Path()
        for index in 0..<filledCount {
            let segRect = CGRect(
                x: CGFloat(index) * (segmentWidth + spacing),
                y: 0,
                width: segmentWidth,
                height: rect.height
            )
            if cornerRadius > 0 {
                path.addRoundedRect(
                    in: segRect,
                    cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
                    style: .continuous
                )
            } else {
                path.addRect(segRect)
            }
        }
        return path
    }
}
