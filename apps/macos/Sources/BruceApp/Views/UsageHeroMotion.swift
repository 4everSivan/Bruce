import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 原位数据更新动画器 (C295: @MainActor Animatable, 零 Timer / 零循环 / 零首帧伪入场)

extension UsageMonthlyTotal {
    var stableIdentity: String {
        key.isEmpty ? label : key
    }
}

/// 单值原位更新包装器: 首次挂载以 `progress = 1.0` 直出终值, 仅在 `panelVisible && !motionSuppressed`
/// 且展示文案实际变更时以递增单调步进驱动 `Animatable` 叶子平滑计数与单次高光微抬, 彻底避免 SwiftUI 状态合并吞动画。
struct AnimatedUsageMetric<Content: View>: View {
    let text: String
    let value: UsageMetricValue?
    let panelVisible: Bool
    var duration: Double = 0.38
    var delay: Double = 0
    @ViewBuilder let content: (_ displayedText: String, _ pulse: Double, _ opacity: Double) -> Content

    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var previousText: String
    @State private var currentText: String
    @State private var previousValue: UsageMetricValue?
    @State private var currentValue: UsageMetricValue?
    @State private var baseStep: Double = -1
    @State private var animatedStep: Double = 0

    init(
        text: String,
        value: UsageMetricValue?,
        panelVisible: Bool,
        duration: Double = 0.38,
        delay: Double = 0,
        @ViewBuilder content: @escaping (_ displayedText: String, _ pulse: Double, _ opacity: Double) -> Content
    ) {
        self.text = text
        self.value = value
        self.panelVisible = panelVisible
        self.duration = duration
        self.delay = delay
        self.content = content
        _previousText = State(initialValue: text)
        _currentText = State(initialValue: text)
        _previousValue = State(initialValue: value)
        _currentValue = State(initialValue: value)
    }

    private var allowsUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    var body: some View {
        AnimatedUsageMetricLeaf(
            animatedStep: animatedStep,
            baseStep: baseStep,
            previousText: previousText,
            currentText: currentText,
            previousValue: previousValue,
            currentValue: currentValue,
            content: content
        )
        .onChange(of: text) { _, nextText in
            guard nextText != currentText else { return }
            let nextValue = value
            if allowsUpdateAnimation {
                var snapTx = Transaction()
                snapTx.disablesAnimations = true
                withTransaction(snapTx) {
                    previousText = currentText
                    previousValue = currentValue
                    currentText = nextText
                    currentValue = nextValue
                    baseStep = animatedStep
                }
                let targetStep = animatedStep + 1
                withAnimation(
                    .timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration).delay(delay)
                ) {
                    animatedStep = targetStep
                }
            } else {
                snap(to: nextText, value: nextValue)
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                snap(to: text, value: value)
            }
        }
        .onChange(of: motionSuppressed) { _, suppressed in
            if suppressed {
                snap(to: text, value: value)
            }
        }
    }

    private func snap(to nextText: String, value nextValue: UsageMetricValue?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            previousText = nextText
            currentText = nextText
            previousValue = nextValue
            currentValue = nextValue
            baseStep = animatedStep - 1
        }
    }
}

private struct AnimatedUsageMetricLeaf<Content: View>: View, @MainActor Animatable {
    var animatedStep: Double
    let baseStep: Double
    let previousText: String
    let currentText: String
    let previousValue: UsageMetricValue?
    let currentValue: UsageMetricValue?
    let content: (_ displayedText: String, _ pulse: Double, _ opacity: Double) -> Content

    var animatableData: Double {
        get { animatedStep }
        set { animatedStep = newValue }
    }

    var body: some View {
        let progress = min(max(animatedStep - baseStep, 0), 1)
        let isNumeric = UsageMetricAnimator.canInterpolate(from: previousValue, to: currentValue)
        let displayed = UsageMetricAnimator.interpolatedText(
            fromText: previousText,
            toText: currentText,
            fromValue: previousValue,
            toValue: currentValue,
            progress: progress
        )
        let pulse = UsageMetricAnimator.emphasisPulse(progress: progress)
        let opacity = UsageMetricAnimator.crossfadeOpacity(
            progress: progress,
            isNumericInterpolation: isNumeric
        )
        content(displayed, pulse, opacity)
    }
}

/// 组合容器单次脉冲驱动器 (如 H1 环比/省费胶囊外框轻闪): 同源单调步进, 零 Timer。
struct AnimatedUsagePulseBox<Content: View>: View {
    let triggerKey: String
    let panelVisible: Bool
    var duration: Double = 0.38
    var delay: Double = 0
    @ViewBuilder let content: (_ pulse: Double) -> Content

    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var lastKey: String
    @State private var baseStep: Double = -1
    @State private var animatedStep: Double = 0

    init(
        triggerKey: String,
        panelVisible: Bool,
        duration: Double = 0.38,
        delay: Double = 0,
        @ViewBuilder content: @escaping (_ pulse: Double) -> Content
    ) {
        self.triggerKey = triggerKey
        self.panelVisible = panelVisible
        self.duration = duration
        self.delay = delay
        self.content = content
        _lastKey = State(initialValue: triggerKey)
    }

    private var allowsUpdateAnimation: Bool {
        panelVisible && !motionSuppressed
    }

    var body: some View {
        AnimatedUsagePulseLeaf(
            animatedStep: animatedStep,
            baseStep: baseStep,
            content: content
        )
        .onChange(of: triggerKey) { _, nextKey in
            guard nextKey != lastKey else { return }
            if allowsUpdateAnimation {
                var snapTx = Transaction()
                snapTx.disablesAnimations = true
                withTransaction(snapTx) {
                    lastKey = nextKey
                    baseStep = animatedStep
                }
                let targetStep = animatedStep + 1
                withAnimation(
                    .timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration).delay(delay)
                ) {
                    animatedStep = targetStep
                }
            } else {
                snap(to: nextKey)
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if !visible {
                snap(to: triggerKey)
            }
        }
        .onChange(of: motionSuppressed) { _, suppressed in
            if suppressed {
                snap(to: triggerKey)
            }
        }
    }

    private func snap(to nextKey: String) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            lastKey = nextKey
            baseStep = animatedStep - 1
        }
    }
}

private struct AnimatedUsagePulseLeaf<Content: View>: View, @MainActor Animatable {
    var animatedStep: Double
    let baseStep: Double
    let content: (_ pulse: Double) -> Content

    var animatableData: Double {
        get { animatedStep }
        set { animatedStep = newValue }
    }

    var body: some View {
        let progress = min(max(animatedStep - baseStep, 0), 1)
        content(UsageMetricAnimator.emphasisPulse(progress: progress))
    }
}
