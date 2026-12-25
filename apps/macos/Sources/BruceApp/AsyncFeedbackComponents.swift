import BruceAppCore
import SwiftUI

// MARK: - Spinner: 按下即转、至少 640ms 满一圈并停在整圈 (C287)

/// 原地旋转的按钮图标:
/// - `isSpinning` 置真即刻启动首圈旋转 (640ms/圈);
/// - 即使后台任务在 640ms 内提前结束, 仍平滑补完当前整圈并精准停在 360° 整数倍;
/// - 无 `.repeatForever` 与后台 `Timer`, 面板隐藏 (`panelVisible == false`) 或
///   `motionSuppressed == true` 时自动停帧并静默归整.
@MainActor
struct FullTurnSpinningIcon: View {
    let systemName: String
    let isSpinning: Bool
    var panelVisible: Bool = true
    var font: Font = .system(size: 12, weight: .medium)
    var onVisualSpinningChange: ((Bool) -> Void)? = nil

    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var angleDegrees: Double = 0
    @State private var activeSpinRequest: Bool = false
    @State private var isCompletingTurn: Bool = false
    @State private var turnTask: Task<Void, Never>?

    init(
        systemName: String = "arrow.clockwise",
        isSpinning: Bool,
        panelVisible: Bool = true,
        font: Font = .system(size: 12, weight: .medium),
        onVisualSpinningChange: ((Bool) -> Void)? = nil
    ) {
        self.systemName = systemName
        self.isSpinning = isSpinning
        self.panelVisible = panelVisible
        self.font = font
        self.onVisualSpinningChange = onVisualSpinningChange
    }

    private var canAnimate: Bool {
        panelVisible && !motionSuppressed
    }

    var body: some View {
        Image(systemName: systemName)
            .font(font)
            .rotationEffect(.degrees(angleDegrees))
            .onAppear {
                syncState(spinning: isSpinning)
            }
            .onChange(of: isSpinning) { _, next in
                syncState(spinning: next)
            }
            .onChange(of: panelVisible) { _, visible in
                if !visible {
                    stopImmediately()
                } else if activeSpinRequest {
                    startTurnLoopIfNeeded()
                }
            }
            .onChange(of: motionSuppressed) { _, suppressed in
                if suppressed {
                    stopImmediately()
                } else if activeSpinRequest {
                    startTurnLoopIfNeeded()
                }
            }
            .onDisappear {
                stopImmediately()
            }
    }

    private func syncState(spinning: Bool) {
        activeSpinRequest = spinning
        if spinning {
            if canAnimate {
                startTurnLoopIfNeeded()
            } else {
                publishVisualSpinning(true)
            }
        } else if !canAnimate {
            publishVisualSpinning(false)
        }
        // canAnimate 且正在转圈时: 不中断当前圈, 等当前 640ms 整圈走完自然落停.
    }

    private func startTurnLoopIfNeeded() {
        guard canAnimate, turnTask == nil else { return }
        publishVisualSpinning(true)
        turnTask = Task { @MainActor in
            defer {
                turnTask = nil
                publishVisualSpinning(false)
            }
            let turnDuration = FeedbackMotionConstants.spinnerTurnDuration
            let turnMilliseconds = Int((turnDuration * 1000).rounded())
            while !Task.isCancelled {
                withAnimation(.linear(duration: turnDuration)) {
                    angleDegrees += 360
                }
                do {
                    try await Task.sleep(for: .milliseconds(turnMilliseconds))
                } catch {
                    break
                }
                if !activeSpinRequest || !canAnimate {
                    break
                }
            }
            // 归一化角度为 0 (等价于 360° 整圈视觉, 避免长时间运行后浮点数累积).
            snapToZero()
        }
    }

    private func stopImmediately() {
        turnTask?.cancel()
        turnTask = nil
        snapToZero()
        publishVisualSpinning(false)
    }

    private func snapToZero() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            angleDegrees = 0
        }
    }

    private func publishVisualSpinning(_ active: Bool) {
        guard isCompletingTurn != active else { return }
        isCompletingTurn = active
        onVisualSpinningChange?(active)
    }
}

// MARK: - 加载门槛控制器 (300ms 延迟 + 500ms 最短保持)

/// 把 `BruceAppCore.LoadingVisibilityGate` 桥接到 SwiftUI 视图生命周期 (C287).
@MainActor
final class DelayedLoadingGateObserver: ObservableObject {
    @Published private(set) var showsLoading: Bool = false
    /// 每次从骨架/加载态平稳退出到真实内容时递增, 触发 40ms 逐行替换过渡.
    @Published private(set) var revealGeneration: Int = 0

    private var gate: LoadingVisibilityGate
    private var delayTask: Task<Void, Never>?
    private var holdTask: Task<Void, Never>?

    init(
        delay: TimeInterval = FeedbackMotionConstants.loadingDelay,
        minimumDisplay: TimeInterval = FeedbackMotionConstants.loadingMinimumDisplay
    ) {
        self.gate = LoadingVisibilityGate(delay: delay, minimumDisplay: minimumDisplay)
    }

    func update(isLoading: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if isLoading {
            holdTask?.cancel()
            holdTask = nil
            let wasAlreadyLoading = gate.isLoading
            let gen = gate.begin(at: now)
            if gate.isVisible {
                showsLoading = true
                return
            }
            guard !wasAlreadyLoading else { return }
            delayTask?.cancel()
            let delayMs = max(1, Int((gate.delay * 1000).rounded()))
            delayTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(delayMs))
                } catch {
                    return
                }
                guard let self else { return }
                let tickNow = ProcessInfo.processInfo.systemUptime
                if self.gate.evaluateDelayElapsed(at: tickNow, generation: gen) {
                    self.showsLoading = true
                }
            }
        } else {
            delayTask?.cancel()
            delayTask = nil
            let gen = gate.generation
            let wasVisible = gate.isVisible
            let remainingHold = gate.end(at: now, generation: gen)
            if remainingHold > 0 {
                holdTask?.cancel()
                let holdMs = max(1, Int((remainingHold * 1000).rounded()))
                holdTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(for: .milliseconds(holdMs))
                    } catch {
                        return
                    }
                    guard let self else { return }
                    let tickNow = ProcessInfo.processInfo.systemUptime
                    if self.gate.finishHold(at: tickNow, generation: gen) {
                        self.showsLoading = false
                        self.revealGeneration &+= 1
                    }
                }
            } else {
                holdTask?.cancel()
                holdTask = nil
                if wasVisible || showsLoading {
                    showsLoading = false
                    revealGeneration &+= 1
                }
            }
        }
    }

    func reset() {
        delayTask?.cancel()
        delayTask = nil
        holdTask?.cancel()
        holdTask = nil
        gate.reset()
        showsLoading = false
    }
}

// MARK: - Skeleton: 1.2s 扫光占位块与 40ms 逐行替换 (C287)

/// 设置页骨架屏占位条: 每 1.2 秒一次斜向柔光扫过; `motionSuppressed` 下退化为静态占位块.
/// 仅用于设置中心列表/表格骨架, 不挂载于菜单栏看板 (遵循 C233).
struct ShimmerSkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 11
    var cornerRadius: CGFloat = 4
    var phase: Double = 0
    var motionSuppressed: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var baseFill: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.07)
    }

    private var highlightFill: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.18)
            : Color.white.opacity(0.65)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(baseFill)
            .overlay {
                if !motionSuppressed {
                    GeometryReader { proxy in
                        let w = max(proxy.size.width, 1)
                        let bandWidth = max(w * 0.45, 36)
                        let travel = w + bandWidth * 2
                        let xOffset = -bandWidth + travel * phase
                        LinearGradient(
                            colors: [.clear, highlightFill, .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: bandWidth)
                        .offset(x: xOffset)
                    }
                    .clipShape(shape)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .accessibilityHidden(true)
    }
}

/// 驱动同一骨架容器内所有占位条共享 1.2s 扫光时钟 (避免每条独立开定时器).
struct SkeletonShimmerScope<Content: View>: View {
    @Environment(\.motionSuppressed) private var motionSuppressed
    @ViewBuilder let content: (_ phase: Double, _ motionSuppressed: Bool) -> Content

    var body: some View {
        if motionSuppressed {
            content(0, true)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let period = FeedbackMotionConstants.skeletonShimmerPeriod
                let phase = t.truncatingRemainder(dividingBy: period) / period
                content(phase < 0 ? phase + 1 : phase, false)
            }
        }
    }
}

/// 真实行替换骨架时的 40ms 逐行浮现修饰符 (C287).
/// 仅在 `revealGeneration > 0`（刚退出骨架屏）且未抑制动效时触发;
/// 正常极速首屏或后台静默刷新保持直接落定零延迟.
struct SkeletonRowRevealModifier: ViewModifier {
    let rowIndex: Int
    let revealGeneration: Int

    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var revealed: Bool = true
    @State private var lastAppliedGeneration: Int = 0

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 3)
            .onAppear {
                triggerIfNeeded(generation: revealGeneration)
            }
            .onChange(of: revealGeneration) { _, next in
                triggerIfNeeded(generation: next)
            }
    }

    private func triggerIfNeeded(generation: Int) {
        guard generation > 0,
              generation != lastAppliedGeneration,
              !motionSuppressed,
              rowIndex < FeedbackMotionConstants.skeletonMaxStaggerRows else {
            lastAppliedGeneration = generation
            revealed = true
            return
        }
        lastAppliedGeneration = generation
        let delay = SkeletonRevealPolicy.rowDelay(
            index: rowIndex,
            motionSuppressed: motionSuppressed
        )
        var resetTx = Transaction()
        resetTx.disablesAnimations = true
        withTransaction(resetTx) {
            revealed = false
        }
        withAnimation(.easeOut(duration: 0.18).delay(delay)) {
            revealed = true
        }
    }
}

extension View {
    func skeletonRowReveal(index: Int, generation: Int) -> some View {
        modifier(SkeletonRowRevealModifier(rowIndex: index, revealGeneration: generation))
    }
}

// MARK: - Optimistic: 6px 整行轻微水平抖动与原地重试条 (C287)

/// 乐观更新失败时整行 6px 水平阻尼抖动 (纯水平位移, 不引发布局重排).
struct OptimisticHorizontalShakeEffect: GeometryEffect {
    var progress: CGFloat
    var amplitude: CGFloat = CGFloat(FeedbackMotionConstants.optimisticShakeAmplitude)

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let dx = CGFloat(OptimisticShakeCurve.offset(
            progress: Double(progress),
            amplitude: Double(amplitude)
        ))
        return ProjectionTransform(CGAffineTransform(translationX: dx, y: 0))
    }
}

struct OptimisticRowFailure: Equatable {
    let reason: String
    let shakeGeneration: Int
}

/// 附着在单行上的乐观更新失败反馈修饰符:
/// - `failure?.shakeGeneration` 递增时触发一次 6px 水平轻微抖动 (`motionSuppressed` 下跳过);
/// - 行下方原地展示简短失败原因、一键「重试」与关闭入口.
struct OptimisticRowFeedbackModifier: ViewModifier {
    let failure: OptimisticRowFailure?
    let onRetry: () -> Void
    let onDismiss: () -> Void

    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var shakeProgress: CGFloat = 1

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .modifier(OptimisticHorizontalShakeEffect(progress: shakeProgress))

            if let failure {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsDemoTokens.warn)
                    Text(failure.reason)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsDemoTokens.warn)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button("重试", action: onRetry)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.accent)
                        .buttonStyle(.plain)
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭错误提示")
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .onChange(of: failure?.shakeGeneration) { _, next in
            guard next != nil, !motionSuppressed else { return }
            var resetTx = Transaction()
            resetTx.disablesAnimations = true
            withTransaction(resetTx) {
                shakeProgress = 0
            }
            withAnimation(.linear(duration: FeedbackMotionConstants.optimisticShakeDuration)) {
                shakeProgress = 1
            }
        }
    }
}

extension View {
    func optimisticRowFeedback(
        failure: OptimisticRowFailure?,
        onRetry: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        modifier(OptimisticRowFeedbackModifier(
            failure: failure,
            onRetry: onRetry,
            onDismiss: onDismiss
        ))
    }
}

// MARK: - 菜单栏看板手动刷新轻量 Toast 胶囊 (C287)

/// 菜单栏看板底部浮层轻量反馈胶囊:
/// - 仅在用户主动触发刷新完成时短暂浮出 (2.4s 自动淡出, 悬停暂停, 点击关闭);
/// - 全部视觉令牌取自 `ThemeSpec`, 零按主题名分支 (遵守 T50), 零布局跳动;
/// - 面板隐藏 (`panelVisible == false`) 时立即卸载与停计时 (遵守 C044).
@MainActor
struct DashboardFloatingToastPill: View {
    let notification: FeedbackToastNotification
    let panelVisible: Bool
    let onDismiss: @MainActor () -> Void

    @Environment(\.theme) private var theme
    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var isHovered = false
    @State private var dismissTask: Task<Void, Never>?

    private var iconName: String {
        switch notification.tone {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .danger: return "xmark.circle.fill"
        }
    }

    private var tint: Color {
        switch notification.tone {
        case .ok: return theme.statusOK
        case .info: return theme.accent
        case .warn: return theme.issueInk
        case .danger: return theme.issueBadge
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: iconName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(notification.message)
                .font(theme.font(.microStrong, instrument: NothingFont.ui(11, weight: .medium)))
                .foregroundStyle(theme.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            ZStack {
                Capsule().fill(theme.panelFill)
                Capsule().fill(theme.cardFill)
            }
        }
        .overlay {
            Capsule().strokeBorder(theme.borderStrong, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
        .contentShape(Capsule())
        .onTapGesture {
            cancelDismiss()
            onDismiss()
        }
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                cancelDismiss()
            } else if panelVisible {
                scheduleDismiss()
            }
        }
        .onAppear {
            if panelVisible {
                scheduleDismiss()
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                cancelDismiss()
                onDismiss()
            }
        }
        .onDisappear {
            cancelDismiss()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(notification.message)
    }

    private func scheduleDismiss() {
        cancelDismiss()
        dismissTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(2400))
            } catch {
                return
            }
            guard !isHovered else { return }
            onDismiss()
        }
    }

    private func cancelDismiss() {
        dismissTask?.cancel()
        dismissTask = nil
    }
}
