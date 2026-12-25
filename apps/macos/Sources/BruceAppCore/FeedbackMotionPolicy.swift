import Foundation

// MARK: - 异步反馈与加载交互常量 (C287)

/// 全应用异步加载与微交互的推荐时序参数单一真源 (C287).
/// 数值严格对齐交互规范, 视图与测试一律经此枚举引用, 不在视图层散落魔法数字.
package enum FeedbackMotionConstants {
    /// 加载门槛: 300ms 以内不显示单独的加载状态.
    package static let loadingDelay: TimeInterval = 0.30
    /// 加载态出现后至少保持 500ms, 防止刚显示即消失的闪烁.
    package static let loadingMinimumDisplay: TimeInterval = 0.50

    /// 按钮图标旋转每圈时长 (640ms): 按下即转, 至少转满一圈并停在整圈.
    package static let spinnerTurnDuration: TimeInterval = 0.64

    /// 骨架屏延迟门槛 (300ms 后出现).
    package static let skeletonDelay: TimeInterval = 0.30
    /// 骨架屏扫光周期 (每 1.2 秒一次).
    package static let skeletonShimmerPeriod: TimeInterval = 1.20
    /// 骨架屏真实内容逐行替换间隔 (40ms).
    package static let skeletonRowStagger: TimeInterval = 0.04
    /// 可视区逐行错峰上限行数, 避免长列表尾部行滞后过久.
    package static let skeletonMaxStaggerRows: Int = 12

    /// 耗时进度条显现门槛 (开始约 0.5 秒后显示).
    package static let progressRevealDelay: TimeInterval = 0.50
    /// 剩余时间 (ETA) 显现门槛 (开始 1 秒后给出).
    package static let progressETADelay: TimeInterval = 1.00

    /// 乐观更新保存失败时整行水平轻微抖动幅度 (6px).
    package static let optimisticShakeAmplitude: Double = 6.0
    /// 乐观更新失败抖动总时长.
    package static let optimisticShakeDuration: TimeInterval = 0.38
}

// MARK: - 加载门槛状态机 (300ms 延迟 + 500ms 最短保持)

/// 纯逻辑加载态可见性门控状态机 (C287).
///
/// 规则:
/// - 开始加载后 300ms 内完成: `isVisible` 保持 false, 零闪屏;
/// - 超过 300ms 仍在加载: `isVisible` 转 true 并记录显现时刻;
/// - 加载结束时若显现尚不足 500ms: 返回需继续保持的剩余时长, 满 500ms 后再隐藏;
/// - 每次新一轮加载递增代次 (`generation`), 旧定时回调不会误改新周期状态.
package struct LoadingVisibilityGate: Equatable, Sendable {
    package let delay: TimeInterval
    package let minimumDisplay: TimeInterval

    package private(set) var isLoading: Bool = false
    package private(set) var isVisible: Bool = false
    package private(set) var startedAt: TimeInterval?
    package private(set) var shownAt: TimeInterval?
    package private(set) var generation: UInt64 = 0

    private static let epsilon: TimeInterval = 1e-9

    package init(
        delay: TimeInterval = FeedbackMotionConstants.loadingDelay,
        minimumDisplay: TimeInterval = FeedbackMotionConstants.loadingMinimumDisplay
    ) {
        self.delay = max(0, delay)
        self.minimumDisplay = max(0, minimumDisplay)
    }

    /// 标记一轮加载开始, 返回本轮代次. 若已在加载中则返回当前代次不重复重置.
    @discardableResult
    package mutating func begin(at now: TimeInterval) -> UInt64 {
        if isLoading { return generation }
        generation &+= 1
        isLoading = true
        startedAt = now
        if isVisible {
            // 仍在上一轮最短保持窗内就再次发起加载: 保持可见并续期起点.
            shownAt = now
        }
        return generation
    }

    /// 延迟门槛到期时调用; 满足门槛且仍在本轮加载中时切换为可见并返回 true.
    @discardableResult
    package mutating func evaluateDelayElapsed(
        at now: TimeInterval,
        generation expected: UInt64
    ) -> Bool {
        guard expected == generation,
              isLoading,
              !isVisible,
              let startedAt,
              now - startedAt + Self.epsilon >= delay else {
            return false
        }
        isVisible = true
        shownAt = now
        return true
    }

    /// 标记本轮加载结束. 返回尚需维持加载态可见的剩余秒数 (0 表示可立即隐藏/从未显示).
    @discardableResult
    package mutating func end(
        at now: TimeInterval,
        generation expected: UInt64
    ) -> TimeInterval {
        guard expected == generation else { return 0 }
        isLoading = false
        guard isVisible else {
            startedAt = nil
            shownAt = nil
            return 0
        }
        let elapsedVisible = max(0, now - (shownAt ?? now))
        let remaining = minimumDisplay - elapsedVisible
        if remaining > Self.epsilon {
            return remaining
        }
        isVisible = false
        startedAt = nil
        shownAt = nil
        return 0
    }

    /// 最短保持期结束后调用, 正式收起加载态.
    @discardableResult
    package mutating func finishHold(
        at now: TimeInterval,
        generation expected: UInt64
    ) -> Bool {
        guard expected == generation, !isLoading, isVisible else { return false }
        if let shownAt, now - shownAt + Self.epsilon < minimumDisplay {
            return false
        }
        isVisible = false
        startedAt = nil
        shownAt = nil
        return true
    }

    /// 立即复位 (用于视图卸载或显式取消).
    package mutating func reset() {
        generation &+= 1
        isLoading = false
        isVisible = false
        startedAt = nil
        shownAt = nil
    }
}

// MARK: - 按钮整圈旋转策略 (640ms/圈, 至少转满一圈, 停在整圈)

/// 按钮旋转收尾计划: 保证按下即转、至少转满 1 圈 (640ms) 且停在 360° 整数倍.
package struct SpinnerCompletionPlan: Equatable, Sendable {
    package let totalTurns: Int
    package let targetDegrees: Double
    package let remainingDuration: TimeInterval
}

package enum SpinnerTurnPolicy {
    private static let turnTolerance = 1e-6

    /// 计算从按下到任务结束历经 `elapsed` 秒后, 收尾至最近整圈所需的总圈数、目标角度与剩余补转时长.
    package static func completionPlan(
        elapsed: TimeInterval,
        turnDuration: TimeInterval = FeedbackMotionConstants.spinnerTurnDuration
    ) -> SpinnerCompletionPlan {
        let safeElapsed = max(0, elapsed)
        let safeTurn = max(0.05, turnDuration)
        let turns: Int
        if safeElapsed <= 1e-9 {
            turns = 1
        } else {
            let rawTurns = safeElapsed / safeTurn
            let nearest = rawTurns.rounded()
            if abs(rawTurns - nearest) < turnTolerance && nearest >= 1 {
                turns = Int(nearest)
            } else {
                turns = max(1, Int(ceil(rawTurns)))
            }
        }
        let totalDuration = Double(turns) * safeTurn
        return SpinnerCompletionPlan(
            totalTurns: turns,
            targetDegrees: Double(turns) * 360.0,
            remainingDuration: max(0, totalDuration - safeElapsed)
        )
    }
}

// MARK: - 骨架屏逐行替换策略 (40ms 错峰)

package enum SkeletonRevealPolicy {
    /// 第 `index` 行 (0-based) 替换骨架时的错峰延迟; `motionSuppressed` 下归零.
    package static func rowDelay(
        index: Int,
        motionSuppressed: Bool
    ) -> TimeInterval {
        guard !motionSuppressed, index > 0 else { return 0 }
        let clamped = min(index, FeedbackMotionConstants.skeletonMaxStaggerRows)
        return Double(clamped) * FeedbackMotionConstants.skeletonRowStagger
    }
}

// MARK: - 耗时任务进度与剩余时间估算 (0.5s 显露, 1s 给出 ETA)

package struct ProgressETASnapshot: Equatable, Sendable {
    /// 是否已跨过 0.5 秒显露门槛.
    package let isVisible: Bool
    /// 规范化进度 [0, 1].
    package let fraction: Double
    /// 满 1 秒且速率有效时的剩余秒数估计; 否则为 nil.
    package let remainingSeconds: TimeInterval?
    /// 面向用户展示的中文剩余时间文案 (如 "剩余约 12 秒" / "剩余约 1 分 20 秒" / "即将完成").
    package let remainingText: String?
}

/// 耗时任务进度追踪与 EMA 平滑剩余时间计算器 (C287).
package struct ProgressETACalculator: Equatable, Sendable {
    package let revealDelay: TimeInterval
    package let etaDelay: TimeInterval
    package let smoothingAlpha: Double

    package private(set) var startedAt: TimeInterval?
    private var lastSampleAt: TimeInterval?
    private var lastFraction: Double = 0
    private var smoothedRatePerSecond: Double?

    private static let epsilon: TimeInterval = 1e-9
    private static let minimumRateFraction: Double = 0.01
    private static let maximumReportableSeconds: TimeInterval = 3600

    package init(
        revealDelay: TimeInterval = FeedbackMotionConstants.progressRevealDelay,
        etaDelay: TimeInterval = FeedbackMotionConstants.progressETADelay,
        smoothingAlpha: Double = 0.30
    ) {
        self.revealDelay = max(0, revealDelay)
        self.etaDelay = max(0, etaDelay)
        self.smoothingAlpha = min(max(smoothingAlpha, 0.05), 1.0)
    }

    package mutating func reset(startedAt: TimeInterval) {
        self.startedAt = startedAt
        self.lastSampleAt = startedAt
        self.lastFraction = 0
        self.smoothedRatePerSecond = nil
    }

    /// 根据当前进度与时间戳更新平滑速率, 返回当前是否显露进度与剩余时间文案.
    package mutating func update(
        fraction rawFraction: Double,
        at now: TimeInterval
    ) -> ProgressETASnapshot {
        let fraction = min(max(rawFraction.isFinite ? rawFraction : 0, 0), 1)
        if startedAt == nil {
            reset(startedAt: now)
        }
        let start = startedAt ?? now
        let elapsed = max(0, now - start)

        if let prevTime = lastSampleAt {
            let dt = now - prevTime
            let df = fraction - lastFraction
            if dt >= 0.05, df > 0 {
                let instantRate = df / dt
                if let existing = smoothedRatePerSecond {
                    smoothedRatePerSecond = smoothingAlpha * instantRate
                        + (1.0 - smoothingAlpha) * existing
                } else {
                    smoothedRatePerSecond = instantRate
                }
                lastSampleAt = now
                lastFraction = fraction
            } else if fraction < lastFraction {
                // 进度回退 (如重试新任务): 重置速率基线.
                lastSampleAt = now
                lastFraction = fraction
                smoothedRatePerSecond = nil
            }
        }

        let isVisible = elapsed + Self.epsilon >= revealDelay
        let effectiveRate: Double?
        if let smoothedRatePerSecond, smoothedRatePerSecond > 1e-6 {
            effectiveRate = smoothedRatePerSecond
        } else if elapsed >= etaDelay, fraction >= Self.minimumRateFraction {
            effectiveRate = fraction / elapsed
        } else {
            effectiveRate = nil
        }

        let remainingSeconds: TimeInterval?
        if elapsed + Self.epsilon >= etaDelay,
           fraction >= Self.minimumRateFraction,
           fraction < 0.999,
           let rate = effectiveRate,
           rate > 1e-6 {
            let estimate = (1.0 - fraction) / rate
            if estimate.isFinite, estimate <= Self.maximumReportableSeconds {
                remainingSeconds = max(0, estimate)
            } else {
                remainingSeconds = nil
            }
        } else {
            remainingSeconds = nil
        }

        return ProgressETASnapshot(
            isVisible: isVisible,
            fraction: fraction,
            remainingSeconds: remainingSeconds,
            remainingText: remainingSeconds.map(Self.formatRemaining)
        )
    }

    package static func formatRemaining(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "" }
        let clamped = max(0, seconds)
        if clamped < 1.0 {
            return "即将完成"
        }
        let roundedSeconds = Int(ceil(clamped))
        if roundedSeconds < 60 {
            return "剩余约 \(roundedSeconds) 秒"
        }
        let minutes = roundedSeconds / 60
        let remainder = roundedSeconds % 60
        if remainder == 0 {
            return "剩余约 \(minutes) 分钟"
        }
        return "剩余约 \(minutes) 分 \(remainder) 秒"
    }
}

// MARK: - 乐观更新失败 6px 阻尼水平抖动曲线

package struct OptimisticSaveError: Error, Equatable, Sendable {
    package let reason: String

    package init(_ reason: String) {
        self.reason = reason
    }
}

package enum OptimisticShakeCurve {
    /// 3 周期阻尼正弦水平位移 (progress ∈ [0, 1]), 首峰精确落于 ±amplitude (默认 6px), 起点与终点归零.
    package static func offset(
        progress: Double,
        amplitude: Double = FeedbackMotionConstants.optimisticShakeAmplitude
    ) -> Double {
        let t = min(max(progress.isFinite ? progress : 0, 0), 1)
        if t <= 0 || t >= 1 { return 0 }
        // t = 1/12 处 sin(π/2) = 1, 衰减因子为 11/12; 归一后首峰精确命中 ±amplitude.
        let normalization = 11.0 / 12.0
        let raw = sin(t * .pi * 6.0) * (1.0 - t) / normalization * amplitude
        return min(max(raw, -amplitude), amplitude)
    }
}

// MARK: - 统一轻量 Toast 语义模型 (设置中心 + 菜单栏看板)

package enum FeedbackToastTone: String, Equatable, Sendable {
    case ok
    case info
    case warn
    case danger
}

package struct FeedbackToastNotification: Identifiable, Equatable, Sendable {
    package let id: UUID
    package let message: String
    package let tone: FeedbackToastTone

    package init(
        id: UUID = UUID(),
        message: String,
        tone: FeedbackToastTone
    ) {
        self.id = id
        self.message = message
        self.tone = tone
    }
}
