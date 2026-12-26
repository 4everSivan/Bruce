import CoreGraphics
import Foundation

// MARK: - SubscriptionReorderPhase & Cursor

/// 订阅卡片拖拽排序手势生命周期阶段 (design/03 规则 34 · T53-3).
package enum SubscriptionReorderPhase: String, Equatable, Sendable {
    /// 空闲态: 零帧循环、零子面板挂载.
    case idle
    /// 按下蓄力期 (`0 ..< 220ms`): 卡片微沉并展开细边蓄力条，位移 `> 8pt` 取消.
    case arming
    /// 已浮出拖动中: 子 NSPanel 跟随指针、插入线中展跟移、两侧阶梯避让.
    case dragging
    /// 松手/取消落位动画中: 携带释放速度飞入目标槽并同步驱动兄弟卡片 FLIP.
    case settling
}

/// 拖拽排序关联的光标语义状态 (design/03 规则 34).
package enum SubscriptionReorderCursorState: String, Equatable, Sendable {
    case `default`
    /// 悬停于可排序订阅卡片/迷你项主体.
    case pointingHand
    /// 按下瞬间、蓄力及拖动全程强制抓手.
    case closedHand
}

// MARK: - SubscriptionReorderSpring

/// 120Hz 速度连续一维阻尼弹簧积分器 (与 local/subscription-reorder-demo.html `stepSpring` 同构).
package struct SubscriptionReorderSpring: Equatable, Sendable {
    package var value: Double
    package var velocity: Double
    package var target: Double
    package var stiffness: Double
    package var damping: Double

    package init(
        value: Double = 0,
        velocity: Double = 0,
        target: Double? = nil,
        parameters: SubscriptionReorderSpringParameters
    ) {
        self.value = value
        self.velocity = velocity
        self.target = target ?? value
        self.stiffness = parameters.stiffness
        self.damping = parameters.damping
    }

    package mutating func apply(_ parameters: SubscriptionReorderSpringParameters) {
        stiffness = parameters.stiffness
        damping = parameters.damping
    }

    /// 推进一帧积分; `dt > 10ms` 自动拆成 2 亚步以保证 60Hz 与 120Hz 数值稳定一致.
    /// - Returns: `true` 表示仍在运动，需要继续驱动帧循环；`false` 表示已收敛落定到 `target`.
    @discardableResult
    package mutating func step(
        dt: TimeInterval,
        positionEpsilon: Double = 0.08,
        velocityEpsilon: Double = 0.4
    ) -> Bool {
        let clampedDt = min(max(dt, 0.001), 0.032)
        let substeps = clampedDt > 0.01 ? 2 : 1
        let h = clampedDt / Double(substeps)
        for _ in 0..<substeps {
            let force = -stiffness * (value - target) - damping * velocity
            velocity += force * h
            value += velocity * h
        }
        if abs(velocity) < velocityEpsilon && abs(value - target) < positionEpsilon {
            value = target
            velocity = 0
            return false
        }
        return true
    }

    /// 立即落定到目标并清零速度 (`motionSuppressed == true` 或强制收口时使用).
    package mutating func snapToTarget() {
        value = target
        velocity = 0
    }
}

// MARK: - 渲染快照类型

/// 无畸变端帽中展插入线的单帧渲染状态 (design/03 规则 34).
///
/// 端帽作为独立兄弟元素沿中点向外滑行 `±capOffsetFromCenter` 并按 `capUniformScale` 等比缩放，
/// 彻底避免随主线 `scaleX`/`scaleY` 拉伸或挤压成椭圆。
package struct SubscriptionInsertionLineRenderState: Equatable, Sendable {
    package let isVisible: Bool
    package let axis: SubscriptionReorderAxis
    /// 相对列表局部起点的主轴坐标 (pt).
    package let position: Double
    /// 主线从中心展开的缩放比例 (`>= 0`).
    package let expandScale: Double
    /// 整体透明度 (`min(1, max(0, expandScale) * 1.45)`).
    package let opacity: Double
    /// 两端端帽距中点的对称位移距离 (`max(0, expandScale) * trackSpan * 0.5`).
    package let capOffsetFromCenter: Double
    /// 端帽等比缩放系数 (`min(1, 0.35 + max(0, expandScale) * 0.65)`，横纵等比无畸变).
    package let capUniformScale: Double

    package static func make(
        axis: SubscriptionReorderAxis,
        position: Double,
        expandScale: Double,
        trackSpan: Double,
        isActive: Bool
    ) -> Self {
        let clampedScale = max(0.0, expandScale)
        let opacity = min(1.0, clampedScale * 1.45)
        let capOffset = clampedScale * max(0.0, trackSpan) * 0.5
        let capScale = min(1.0, 0.35 + clampedScale * 0.65)
        return Self(
            isVisible: isActive || opacity > 0.001,
            axis: axis,
            position: position,
            expandScale: clampedScale,
            opacity: opacity,
            capOffsetFromCenter: capOffset,
            capUniformScale: capScale
        )
    }
}

/// 浮出卡片在子 NSPanel 中的单帧渲染状态.
package struct SubscriptionFloatingCardRenderState: Equatable, Sendable {
    /// 浮出卡片左上角在容器坐标系中的实时位置.
    package let origin: CGPoint
    /// 浮出卡片尺寸 (等于源卡片尺寸).
    package let size: CGSize
    /// 缩放比例 (`0.986/0.965` 蓄力微沉 → `1.036` 浮出 → `1.0` 落位).
    package let scale: Double
    /// 水平速度微倾角度 (度，`±1.6°` 限幅；`motionSuppressed` 下恒为 `0`).
    package let tiltDegrees: Double
    /// 阴影层不透明度 (`0...1`，预渲染阴影层仅动画化不透明度).
    package let elevation: Double
    /// 是否处于移出范围取消提示态.
    package let isOutsideCancel: Bool
    /// 是否正处于松手落位阶段 (供浮出壳随 `elevation` 平滑融隐描边、高光与浮出底色).
    package let isSettling: Bool

    package init(
        origin: CGPoint,
        size: CGSize,
        scale: Double,
        tiltDegrees: Double,
        elevation: Double,
        isOutsideCancel: Bool,
        isSettling: Bool = false
    ) {
        self.origin = origin
        self.size = size
        self.scale = scale
        self.tiltDegrees = tiltDegrees
        self.elevation = elevation
        self.isOutsideCancel = isOutsideCancel
        self.isSettling = isSettling
    }
}

/// 拖拽提交动作: 返回落位后的新顺序目标槽位坐标 (用于松手弹簧飞向目标槽与兄弟 FLIP).
package struct SubscriptionReorderCommitIntent: Equatable, Sendable {
    package let draggedID: String
    package let sourceIndex: Int
    package let gap: Int
    package let destinationIndex: Int

    package init(draggedID: String, sourceIndex: Int, gap: Int, destinationIndex: Int) {
        self.draggedID = draggedID
        self.sourceIndex = sourceIndex
        self.gap = gap
        self.destinationIndex = destinationIndex
    }
}

/// 单帧步进结果: 由 `SubscriptionReorderEngine` 消费以同步子 NSPanel、回调与帧循环开关.
package struct SubscriptionReorderStepResult: Equatable, Sendable {
    /// 是否刚刚由 `.arming` 跨越 220ms 阈值进入 `.dragging` (需要挂载子 NSPanel).
    package let didLiftOut: Bool
    /// 落位动画是否刚刚结束并回到 `.idle` (需要卸载子 NSPanel 并停帧).
    package let didFinishSettle: Bool
    /// 是否仍需下一帧回调；为 `false` 时宿主必须立即停止 `CADisplayLink`.
    package let needsNextFrame: Bool
    /// 当本次落位为有效重排且刚刚收敛时返回落定项 ID，供目标槽位播放轻柔着陆微光.
    package let settledLandedID: String?

    package init(
        didLiftOut: Bool = false,
        didFinishSettle: Bool = false,
        needsNextFrame: Bool = false,
        settledLandedID: String? = nil
    ) {
        self.didLiftOut = didLiftOut
        self.didFinishSettle = didFinishSettle
        self.needsNextFrame = needsNextFrame
        self.settledLandedID = settledLandedID
    }
}

// MARK: - SubscriptionReorderSessionKernel

/// 横纵统一的 120Hz 弹簧拖拽纯状态与物理内核 (design/03 规则 34 / 规则 13 · T53-3).
///
/// 与平台 API (`CADisplayLink` / `NSCursor` / `NSPanel`) 完全解耦，
/// 由 `BruceApp.SubscriptionReorderEngine` 包装驱动，并可在 `NativeLifecycleHarness` 中
/// 以确定性时间步长覆盖全部门控、弹簧、延迟、惯性、中断与零空转不变式。
package struct SubscriptionReorderSessionKernel: Sendable {
    private struct RippleItemState: Sendable {
        let id: String
        var spring: SubscriptionReorderSpring
        var pendingTarget: Double = 0
        var activateAt: TimeInterval = 0
        var hasPending: Bool = false
        var layer: Int? = nil
        var delayMilliseconds: Double = 0
    }

    private struct FlipItemState: Sendable {
        let id: String
        var springX: SubscriptionReorderSpring
        var springY: SubscriptionReorderSpring
    }

    // MARK: 门控与公开只读状态

    package private(set) var phase: SubscriptionReorderPhase = .idle
    package private(set) var panelVisible: Bool = true
    package private(set) var motionSuppressed: Bool = false
    package private(set) var hoveredID: String? = nil
    package private(set) var hoveredSectionCount: Int = 0

    package private(set) var axis: SubscriptionReorderAxis = .vertical
    package private(set) var draggedID: String? = nil
    package private(set) var sourceIndex: Int = -1
    package private(set) var itemIDs: [String] = []
    package private(set) var staticRects: [CGRect] = []
    package private(set) var listRect: CGRect = .zero
    package private(set) var trackSpan: Double = 0

    package private(set) var armStartTime: TimeInterval = 0
    package private(set) var armProgress: Double = 0
    /// 是否已越过点击静默期并进入可见蓄力阶段 (C295: 0..<180ms 不闪进度条/边框/缩放/抓手光标).
    package private(set) var isArmVisuallyActive: Bool = false
    /// 蓄力走满 100% 后的 55ms 满格微闪停顿期 (C283).
    package private(set) var isArmCompleteHold: Bool = false
    /// 单调递增蓄力会话号与会话终态记录 (C295): 彻底隔离 AppKit LIFO/FIFO 本地监视器派发顺序，
    /// 保证 `engine.localPointerMonitor` 先把 `.arming` 收口为 `.idle` 后，交互宿主仍能准确判定本次抬手是否为纯粹蓄力态短点.
    package private(set) var sessionID: UInt64 = 0
    package private(set) var currentSessionEnteredDragging: Bool = false
    package private(set) var currentSessionWasInterrupted: Bool = false
    private var armHoldStartTime: TimeInterval? = nil
    package private(set) var startPointer: CGPoint = .zero
    package private(set) var pointer: CGPoint = .zero
    package private(set) var grabOffset: CGPoint = .zero
    package private(set) var lastMoveTime: TimeInterval = 0
    package private(set) var velocityX: Double = 0
    package private(set) var velocityY: Double = 0

    package private(set) var currentGap: Int? = nil
    package private(set) var isInsertionLineActive: Bool = false
    package private(set) var isOutsideCancel: Bool = false
    package private(set) var hiddenLandedID: String? = nil
    private var pendingLandedFlashID: String? = nil

    // 弹簧集合
    package private(set) var linePosition = SubscriptionReorderSpring(
        parameters: SubscriptionReorderPolicy.insertionPositionSpring
    )
    package private(set) var lineScale = SubscriptionReorderSpring(
        parameters: SubscriptionReorderPolicy.insertionExpandSpring
    )
    package private(set) var floatX = SubscriptionReorderSpring(
        parameters: SubscriptionReorderPolicy.floatPositionSpring
    )
    package private(set) var floatY = SubscriptionReorderSpring(
        parameters: SubscriptionReorderPolicy.floatPositionSpring
    )
    package private(set) var floatScale = SubscriptionReorderSpring(
        value: 1,
        parameters: SubscriptionReorderPolicy.floatLiftScaleSpring
    )
    package private(set) var floatTilt = SubscriptionReorderSpring(
        parameters: SubscriptionReorderPolicy.floatTiltSpring
    )
    package private(set) var floatElevation = SubscriptionReorderSpring(
        parameters: SubscriptionReorderPolicy.floatElevationSpring
    )

    private var rippleItems: [RippleItemState] = []
    private var flipItems: [FlipItemState] = []
    private var sourceRect: CGRect = .zero
    private var lastTickTime: TimeInterval? = nil

    package init(panelVisible: Bool = true, motionSuppressed: Bool = false) {
        self.panelVisible = panelVisible
        self.motionSuppressed = motionSuppressed
    }

    // MARK: 派生门控状态

    /// 是否允许并需要持续运行 `CADisplayLink`.
    /// 空闲态或面板隐藏时严格返回 `false` (遵守 C044 零空转契约).
    package var shouldRunDisplayLink: Bool {
        panelVisible && phase != .idle
    }

    /// 是否应挂载瞬态浮出子 `NSPanel` (仅浮出拖动与落位飞行期间为 `true`).
    package var shouldMountOverlay: Bool {
        panelVisible && (phase == .dragging || phase == .settling)
    }

    /// 当前应展示的光标语义状态 (design/03 规则 34 · C295).
    package var cursorState: SubscriptionReorderCursorState {
        guard panelVisible else { return .default }
        switch phase {
        case .arming:
            return isArmVisuallyActive ? .closedHand : .pointingHand
        case .dragging:
            return .closedHand
        case .settling:
            return .default
        case .idle:
            if hoveredID != nil && SubscriptionReorderPolicy.canReorder(sectionCount: hoveredSectionCount) {
                return .pointingHand
            }
            return .default
        }
    }

    /// 当前蓄力卡片的微沉缩放比例 (`motionSuppressed` 或静默宽限期内保持 1.0，避免普通短点闪缩).
    package var armingScale: CGFloat {
        guard phase == .arming, isArmVisuallyActive else { return 1.0 }
        if motionSuppressed { return 1.0 }
        if isArmCompleteHold {
            return SubscriptionReorderPolicy.armHoldScale(for: axis)
        }
        let target = SubscriptionReorderPolicy.armScale(for: axis)
        let eased = 1.0 - pow(1.0 - armProgress, 2.2)
        return 1.0 + (target - 1.0) * CGFloat(eased)
    }

    /// 当前插入线渲染快照; 空闲或完全不可见时返回 `nil`.
    package var insertionLineRenderState: SubscriptionInsertionLineRenderState? {
        guard phase == .dragging || phase == .settling else { return nil }
        let state = SubscriptionInsertionLineRenderState.make(
            axis: axis,
            position: linePosition.value,
            expandScale: lineScale.value,
            trackSpan: trackSpan,
            isActive: isInsertionLineActive
        )
        return state.isVisible ? state : nil
    }

    /// 当前浮出卡片渲染快照; 仅 `.dragging` / `.settling` 非 nil.
    package var floatingCardRenderState: SubscriptionFloatingCardRenderState? {
        guard shouldMountOverlay else { return nil }
        return SubscriptionFloatingCardRenderState(
            origin: CGPoint(x: floatX.value, y: floatY.value),
            size: sourceRect.size,
            scale: floatScale.value,
            tiltDegrees: motionSuppressed ? 0.0 : floatTilt.value,
            elevation: min(max(floatElevation.value, 0.0), 1.0),
            isOutsideCancel: isOutsideCancel,
            isSettling: phase == .settling
        )
    }

    /// 各可见项当前二维位移表 (合并拖动避让弹簧与松手 FLIP 弹簧).
    package var itemDisplacements: [String: CGSize] {
        var result: [String: CGSize] = [:]
        for item in rippleItems where abs(item.spring.value) >= 0.01 {
            result[item.id] = SubscriptionReorderPolicy.displacement(
                for: item.spring.value,
                axis: axis
            )
        }
        for item in flipItems where abs(item.springX.value) >= 0.01 || abs(item.springY.value) >= 0.01 {
            result[item.id] = CGSize(width: item.springX.value, height: item.springY.value)
        }
        return result
    }

    /// 纵向列表插入线落到 `index` 上方缝隙时，淡隐该项顶部的 `1px` 静态分隔线.
    package func hidesDividerAbove(index: Int, axis targetAxis: SubscriptionReorderAxis) -> Bool {
        phase == .dragging && axis == targetAxis && targetAxis == .vertical && currentGap == index
    }

    /// 返回指定项当前的避让目标层数与延迟 (供诊断与单测校验).
    package func rippleDebugInfo(for id: String) -> (layer: Int?, delayMilliseconds: Double, value: Double)? {
        guard let item = rippleItems.first(where: { $0.id == id }) else { return nil }
        return (item.layer, item.delayMilliseconds, item.spring.value)
    }

    /// 校验指定蓄力会话自按下起是否从未进入拖拽、也未被超距/Esc/失焦中止 (C295).
    package func didSessionStayPureArming(sessionID targetSessionID: UInt64) -> Bool {
        sessionID == targetSessionID
            && !currentSessionEnteredDragging
            && !currentSessionWasInterrupted
    }

    // MARK: 门控更新

    /// 更新面板可见性; 面板隐藏时立即中止在途手势、清零位移、恢复光标并停帧 (C044).
    package mutating func setPanelVisible(_ visible: Bool) {
        panelVisible = visible
        if !visible {
            if phase == .arming {
                currentSessionWasInterrupted = true
            }
            hoveredID = nil
            hoveredSectionCount = 0
            resetToIdle()
        }
    }

    /// 更新全局动效抑制开关 (C145): 保持排序功能可用，仅跳过弹簧过冲、微倾与层级延迟.
    package mutating func setMotionSuppressed(_ suppressed: Bool) {
        motionSuppressed = suppressed
        guard suppressed else { return }
        floatTilt.target = 0
        floatTilt.snapToTarget()
        if phase == .dragging {
            floatScale.snapToTarget()
            floatElevation.snapToTarget()
            linePosition.snapToTarget()
            lineScale.snapToTarget()
            for index in rippleItems.indices {
                if rippleItems[index].hasPending {
                    rippleItems[index].spring.target = rippleItems[index].pendingTarget
                    rippleItems[index].hasPending = false
                }
                rippleItems[index].delayMilliseconds = 0
                rippleItems[index].spring.snapToTarget()
            }
        }
    }

    /// 更新鼠标悬停态 (仅在 `.idle` 下影响 `pointingHand` 光标；段数 `≤ 1` 时保持默认光标).
    package mutating func setHovered(itemID: String?, sectionCount: Int) {
        guard panelVisible else {
            hoveredID = nil
            hoveredSectionCount = 0
            return
        }
        if let itemID, SubscriptionReorderPolicy.canReorder(sectionCount: sectionCount) {
            hoveredID = itemID
            hoveredSectionCount = sectionCount
        } else {
            hoveredID = nil
            hoveredSectionCount = sectionCount
        }
    }

    // MARK: 手势入口

    /// 按下左键开始蓄力 (若上一次落位仍在尾帧，无感即时收口后再进入蓄力).
    ///
    /// - Returns: 是否成功进入 `.arming` (段数 `≤ 1`、面板隐藏或下标越界时返回 `false`).
    @discardableResult
    package mutating func beginArming(
        itemID: String,
        axis: SubscriptionReorderAxis,
        itemIDs: [String],
        staticRects: [CGRect],
        listRect: CGRect,
        pointer: CGPoint,
        now: TimeInterval,
        longPressDuration: TimeInterval = SubscriptionReorderPolicy.longPressDuration
    ) -> Bool {
        guard panelVisible,
              SubscriptionReorderPolicy.canReorder(sectionCount: itemIDs.count),
              itemIDs.count == staticRects.count,
              let srcIdx = itemIDs.firstIndex(of: itemID) else {
            return false
        }

        // 落位尾帧内立刻抓起下一张卡时无感即时收口，绝不卡手.
        if phase == .settling {
            forceFinishSettle()
        }
        guard phase == .idle else { return false }

        let srcRect = staticRects[srcIdx]
        self.sessionID &+= 1
        self.currentSessionEnteredDragging = false
        self.currentSessionWasInterrupted = false
        self.phase = .arming
        self.axis = axis
        self.draggedID = itemID
        self.sourceIndex = srcIdx
        self.itemIDs = itemIDs
        self.staticRects = staticRects
        self.listRect = listRect
        self.sourceRect = srcRect
        self.trackSpan = axis == .vertical
            ? Double(listRect.width + 8.0)
            : Double(listRect.height + 4.0)
        self.armStartTime = now
        self.armProgress = 0
        self.isArmVisuallyActive = SubscriptionReorderPolicy.armVisualRevealDelay <= 0 || longPressDuration <= 0
        self.isArmCompleteHold = false
        self.armHoldStartTime = nil
        self.startPointer = pointer
        self.pointer = pointer
        self.grabOffset = CGPoint(x: pointer.x - srcRect.minX, y: pointer.y - srcRect.minY)
        self.lastMoveTime = now
        self.lastTickTime = now
        self.velocityX = 0
        self.velocityY = 0
        self.currentGap = nil
        self.isInsertionLineActive = false
        self.isOutsideCancel = false
        self.hiddenLandedID = nil
        self.pendingLandedFlashID = nil
        self.rippleItems = []
        self.flipItems = []

        if longPressDuration <= 0 {
            activateLiftOut(now: now)
        }
        return true
    }

    /// 更新指针坐标:
    /// - 蓄力期移动严格大于 `8pt` 时立即取消蓄力并交还常规交互；
    /// - 拖动期平滑采样指针速度供微倾与松手惯性飞行使用。
    package mutating func updatePointer(_ nextPointer: CGPoint, now: TimeInterval) {
        if phase == .arming {
            pointer = nextPointer
            if SubscriptionReorderPolicy.shouldCancelArming(start: startPointer, current: nextPointer) {
                currentSessionWasInterrupted = true
                resetToIdle()
            }
            return
        }
        guard phase == .dragging else { return }

        let dtSec = max(now - lastMoveTime, 0.004)
        let instVx = Double(nextPointer.x - pointer.x) / dtSec
        let instVy = Double(nextPointer.y - pointer.y) / dtSec
        velocityX = velocityX * 0.55 + instVx * 0.45
        velocityY = velocityY * 0.55 + instVy * 0.45
        pointer = nextPointer
        lastMoveTime = now
    }

    /// 120Hz 帧步进驱动: 推进蓄力进度 (含 140ms 点击静默期与 55ms 满格微闪停顿)、弹簧物理、延迟避让与落位收敛.
    package mutating func tick(
        now: TimeInterval,
        longPressDuration: TimeInterval = SubscriptionReorderPolicy.longPressDuration,
        armHoldDuration: TimeInterval = SubscriptionReorderPolicy.armHoldDuration,
        armVisualRevealDelay: TimeInterval = SubscriptionReorderPolicy.armVisualRevealDelay
    ) -> SubscriptionReorderStepResult {
        guard panelVisible else {
            resetToIdle()
            return SubscriptionReorderStepResult(needsNextFrame: false)
        }

        let previousTime = lastTickTime ?? now
        let dt = min(max(now - previousTime, 0.001), 0.032)
        lastTickTime = now

        switch phase {
        case .idle:
            return SubscriptionReorderStepResult(needsNextFrame: false)

        case .arming:
            if longPressDuration <= 0 {
                isArmVisuallyActive = true
                armProgress = 1.0
                isArmCompleteHold = false
                armHoldStartTime = nil
                activateLiftOut(now: now)
                return SubscriptionReorderStepResult(didLiftOut: true, needsNextFrame: true)
            }
            if isArmCompleteHold {
                isArmVisuallyActive = true
                armProgress = 1.0
                let held = max(0.0, now - (armHoldStartTime ?? now))
                if motionSuppressed || armHoldDuration <= 0 || held + 1e-9 >= armHoldDuration {
                    isArmCompleteHold = false
                    armHoldStartTime = nil
                    activateLiftOut(now: now)
                    return SubscriptionReorderStepResult(didLiftOut: true, needsNextFrame: true)
                }
                return SubscriptionReorderStepResult(needsNextFrame: true)
            }
            let elapsed = max(0.0, now - armStartTime)
            let effectiveDelay = min(max(0.0, armVisualRevealDelay), max(0.0, longPressDuration - 0.001))
            if elapsed + 1e-9 >= longPressDuration {
                isArmVisuallyActive = true
                armProgress = 1.0
                if !motionSuppressed && armHoldDuration > 0 {
                    isArmCompleteHold = true
                    armHoldStartTime = now
                    return SubscriptionReorderStepResult(needsNextFrame: true)
                }
                activateLiftOut(now: now)
                return SubscriptionReorderStepResult(didLiftOut: true, needsNextFrame: true)
            }
            if elapsed + 1e-9 < effectiveDelay {
                isArmVisuallyActive = false
                armProgress = 0.0
            } else {
                isArmVisuallyActive = true
                let visualSpan = max(0.001, longPressDuration - effectiveDelay)
                armProgress = min(1.0, (elapsed - effectiveDelay) / visualSpan)
            }
            return SubscriptionReorderStepResult(needsNextFrame: true)

        case .dragging:
            stepDraggingFrame(now: now, dt: dt)
            return SubscriptionReorderStepResult(needsNextFrame: true)

        case .settling:
            let stillMoving = stepSettlingFrame(dt: dt)
            if stillMoving {
                return SubscriptionReorderStepResult(needsNextFrame: true)
            }
            let landedFlash = motionSuppressed ? nil : pendingLandedFlashID
            resetToIdle()
            return SubscriptionReorderStepResult(
                didFinishSettle: true,
                needsNextFrame: false,
                settledLandedID: landedFlash
            )
        }
    }

    /// 结束拖拽 (松手提交或 Esc/失焦/超界取消).
    ///
    /// - Parameters:
    ///   - cancelled: `true` 表示强制取消（如 Esc / 失焦），`false` 表示正常松手。
    ///   - now: 当前时间戳。
    ///   - resolvePostCommitRects: 当顺序将变更时由调用方立即提交新顺序并返回
    ///     `(landedRect: 新槽位坐标, afterRectsByID: 兄弟项提交后的目标坐标字典)`；
    ///     若传入 `nil` 或调用方拒绝提交 (如 fail-closed 返回 `nil`)，则按取消弹回原位。
    /// - Returns: 若本次松手触发了有效顺序变更则返回对应提交意图，否则返回 `nil`.
    @discardableResult
    package mutating func finishDrag(
        cancelled: Bool,
        now: TimeInterval,
        resolvePostCommitRects: ((SubscriptionReorderCommitIntent) -> (landedRect: CGRect, afterRectsByID: [String: CGRect])?)? = nil
    ) -> SubscriptionReorderCommitIntent? {
        if phase == .arming {
            if cancelled {
                currentSessionWasInterrupted = true
            }
            resetToIdle()
            return nil
        }
        guard phase == .dragging, let draggedID else { return nil }

        // 先快照落位前每一项包含避让位移在内的实时坐标 (供兄弟卡片 FLIP).
        let beforeVisualRects: [String: CGRect] = Dictionary(
            uniqueKeysWithValues: zip(itemIDs, staticRects).map { id, rect in
                let shift = itemDisplacements[id] ?? .zero
                return (id, rect.offsetBy(dx: shift.width, dy: shift.height))
            }
        )

        // 插入线向正中收起.
        isInsertionLineActive = false
        lineScale.apply(SubscriptionReorderPolicy.insertionSettleCollapseSpring)
        lineScale.target = 0

        let wasOutsideCancel = isOutsideCancel
        // 浮出卡片承接松手瞬时速度 (限幅防止甩飞)，并切至 C283 柔韧磁吸落槽弹簧.
        let maxV = SubscriptionReorderPolicy.releaseVelocityClamp
        let scaleV = SubscriptionReorderPolicy.releaseVelocityScale
        floatX.apply(SubscriptionReorderPolicy.floatPositionSpring)
        floatY.apply(SubscriptionReorderPolicy.floatPositionSpring)
        floatX.velocity = motionSuppressed ? 0 : min(max(velocityX * scaleV, -maxV), maxV)
        floatY.velocity = motionSuppressed ? 0 : min(max(velocityY * scaleV, -maxV), maxV)
        floatScale.apply(SubscriptionReorderPolicy.floatSettleScaleSpring)
        floatScale.target = 1.0
        // 落槽轻压回弹初速: 1.036 → ~0.995 → 1.0，提供实体卡片轻按落槽触感.
        floatScale.velocity = motionSuppressed ? 0 : SubscriptionReorderPolicy.settleScaleInitialVelocity
        floatTilt.target = 0.0
        floatElevation.apply(SubscriptionReorderPolicy.floatElevationSpring)
        floatElevation.target = 0.0
        isOutsideCancel = false
        lastTickTime = now

        var committedIntent: SubscriptionReorderCommitIntent? = nil
        if !cancelled,
           !wasOutsideCancel,
           let gap = currentGap,
           let destIndex = SubscriptionReorderPolicy.destinationIndex(
               from: sourceIndex,
               toGap: gap,
               count: itemIDs.count
           ) {
            let intent = SubscriptionReorderCommitIntent(
                draggedID: draggedID,
                sourceIndex: sourceIndex,
                gap: gap,
                destinationIndex: destIndex
            )
            if let resolved = resolvePostCommitRects?(intent) {
                committedIntent = intent
                hiddenLandedID = draggedID
                pendingLandedFlashID = draggedID
                floatX.target = Double(resolved.landedRect.minX)
                floatY.target = Double(resolved.landedRect.minY)
                rippleItems = []
                flipItems = []
                if !motionSuppressed {
                    for (id, afterRect) in resolved.afterRectsByID where id != draggedID {
                        guard let beforeRect = beforeVisualRects[id] else { continue }
                        let dx = Double(beforeRect.minX - afterRect.minX)
                        let dy = Double(beforeRect.minY - afterRect.minY)
                        if abs(dx) < 0.5 && abs(dy) < 0.5 { continue }
                        flipItems.append(FlipItemState(
                            id: id,
                            springX: SubscriptionReorderSpring(
                                value: dx,
                                target: 0,
                                parameters: SubscriptionReorderPolicy.siblingFlipSpring
                            ),
                            springY: SubscriptionReorderSpring(
                                value: dy,
                                target: 0,
                                parameters: SubscriptionReorderPolicy.siblingFlipSpring
                            )
                        ))
                    }
                }
            }
        }

        if committedIntent == nil {
            // 取消或原位松手: 浮出卡弹簧飞回原位，避让项同步收零.
            floatX.target = Double(sourceRect.minX)
            floatY.target = Double(sourceRect.minY)
            for index in rippleItems.indices {
                rippleItems[index].hasPending = false
                rippleItems[index].layer = nil
                rippleItems[index].delayMilliseconds = 0
                rippleItems[index].spring.target = 0
            }
            flipItems = []
        }

        phase = .settling
        if motionSuppressed {
            // 动效抑制态直接落定终值并立即回到空闲，零过冲零空转.
            _ = stepSettlingFrame(dt: 0.016)
            resetToIdle()
        }
        return committedIntent
    }

    /// 立即强制完成落位并回到空闲 (用于落位尾帧内连续抓取下一张卡片).
    package mutating func forceFinishSettle() {
        guard phase == .settling else { return }
        resetToIdle()
    }

    /// 立即中止全部在途状态并归零 (用于 Esc / 失焦 / 面板关闭 / 销毁).
    package mutating func cancel() {
        if phase == .arming {
            currentSessionWasInterrupted = true
        }
        resetToIdle()
    }

    // MARK: 内部物理步进

    private mutating func activateLiftOut(now: TimeInterval) {
        currentSessionEnteredDragging = true
        phase = .dragging
        let initX = Double(pointer.x - grabOffset.x)
        let initY = Double(pointer.y - grabOffset.y)
        floatX = SubscriptionReorderSpring(
            value: initX,
            parameters: SubscriptionReorderPolicy.floatPositionSpring
        )
        floatY = SubscriptionReorderSpring(
            value: initY,
            parameters: SubscriptionReorderPolicy.floatPositionSpring
        )
        let startScale = motionSuppressed ? 1.0 : Double(SubscriptionReorderPolicy.armHoldScale(for: axis))
        floatScale = SubscriptionReorderSpring(
            value: startScale,
            target: Double(SubscriptionReorderPolicy.liftedScale),
            parameters: SubscriptionReorderPolicy.floatLiftScaleSpring
        )
        floatTilt = SubscriptionReorderSpring(
            value: 0,
            target: 0,
            parameters: SubscriptionReorderPolicy.floatTiltSpring
        )
        floatElevation = SubscriptionReorderSpring(
            value: 0,
            target: 1.0,
            parameters: SubscriptionReorderPolicy.floatLiftElevationSpring
        )
        linePosition = SubscriptionReorderSpring(
            value: 0,
            target: 0,
            parameters: SubscriptionReorderPolicy.insertionPositionSpring
        )
        lineScale = SubscriptionReorderSpring(
            value: 0,
            target: 0,
            parameters: SubscriptionReorderPolicy.insertionExpandSpring
        )
        if motionSuppressed {
            floatScale.snapToTarget()
            floatElevation.snapToTarget()
        }

        rippleItems = itemIDs.map { id in
            RippleItemState(
                id: id,
                spring: SubscriptionReorderSpring(
                    value: 0,
                    target: 0,
                    parameters: SubscriptionReorderPolicy.rippleSpring
                )
            )
        }
        flipItems = []
        currentGap = nil
        isInsertionLineActive = false
        isOutsideCancel = false
        evaluateDropGap(now: now)
    }

    private mutating func stepDraggingFrame(now: TimeInterval, dt: TimeInterval) {
        // 1. 浮出卡片 1:1 零延迟跟随指针，缩放/微倾/阴影弹簧连续演化.
        let targetX = Double(pointer.x - grabOffset.x)
        let targetY = Double(pointer.y - grabOffset.y)
        floatX.value = targetX
        floatX.target = targetX
        floatY.value = targetY
        floatY.target = targetY

        if now - lastMoveTime > SubscriptionReorderPolicy.velocityDecayIdleThreshold {
            let decayFactor = pow(SubscriptionReorderPolicy.velocityDecayBasePerSecond, dt)
            velocityX *= decayFactor
            velocityY *= decayFactor
        }
        let maxTilt = SubscriptionReorderPolicy.maxTiltDegrees
        let rawTilt = velocityX * SubscriptionReorderPolicy.tiltVelocityFactor
        floatTilt.target = motionSuppressed ? 0.0 : min(max(rawTilt, -maxTilt), maxTilt)

        if motionSuppressed {
            floatScale.snapToTarget()
            floatTilt.snapToTarget()
            floatElevation.snapToTarget()
        } else {
            floatScale.step(dt: dt, positionEpsilon: 0.001, velocityEpsilon: 0.008)
            floatTilt.step(dt: dt, positionEpsilon: 0.02, velocityEpsilon: 0.08)
            floatElevation.step(dt: dt, positionEpsilon: 0.003, velocityEpsilon: 0.015)
        }

        // 2. 合并高频鼠标事件，每帧统一评估冻结基准中线落点.
        evaluateDropGap(now: now)

        // 3. 插入线弹簧 (中心展开 + 磁吸跟移).
        if motionSuppressed {
            linePosition.snapToTarget()
            lineScale.snapToTarget()
        } else {
            linePosition.step(dt: dt, positionEpsilon: 0.08, velocityEpsilon: 0.5)
            lineScale.step(dt: dt, positionEpsilon: 0.002, velocityEpsilon: 0.01)
        }

        // 4. 两侧元素按 t0 + 24ms × n 错峰激活，速度连续弹簧推进.
        for index in rippleItems.indices {
            if rippleItems[index].hasPending && now >= rippleItems[index].activateAt {
                rippleItems[index].spring.target = rippleItems[index].pendingTarget
                rippleItems[index].hasPending = false
            }
            if motionSuppressed {
                rippleItems[index].spring.snapToTarget()
            } else {
                rippleItems[index].spring.step(dt: dt)
            }
        }
    }

    private mutating func stepSettlingFrame(dt: TimeInterval) -> Bool {
        if motionSuppressed {
            floatX.snapToTarget()
            floatY.snapToTarget()
            floatScale.snapToTarget()
            floatTilt.snapToTarget()
            floatElevation.snapToTarget()
            lineScale.snapToTarget()
            for index in rippleItems.indices {
                rippleItems[index].spring.target = 0
                rippleItems[index].spring.snapToTarget()
            }
            for index in flipItems.indices {
                flipItems[index].springX.target = 0
                flipItems[index].springY.target = 0
                flipItems[index].springX.snapToTarget()
                flipItems[index].springY.snapToTarget()
            }
            return false
        }

        var moving = false
        moving = floatX.step(dt: dt, positionEpsilon: 0.12, velocityEpsilon: 0.8) || moving
        moving = floatY.step(dt: dt, positionEpsilon: 0.12, velocityEpsilon: 0.8) || moving
        moving = floatScale.step(dt: dt, positionEpsilon: 0.001, velocityEpsilon: 0.008) || moving
        moving = floatTilt.step(dt: dt, positionEpsilon: 0.02, velocityEpsilon: 0.10) || moving
        moving = floatElevation.step(dt: dt, positionEpsilon: 0.006, velocityEpsilon: 0.02) || moving
        moving = lineScale.step(dt: dt, positionEpsilon: 0.005, velocityEpsilon: 0.02) || moving

        for index in rippleItems.indices {
            moving = rippleItems[index].spring.step(dt: dt) || moving
        }
        for index in flipItems.indices {
            let mx = flipItems[index].springX.step(dt: dt)
            let my = flipItems[index].springY.step(dt: dt)
            moving = mx || my || moving
        }
        return moving
    }

    private mutating func evaluateDropGap(now: TimeInterval) {
        let outside = SubscriptionReorderPolicy.isOutsideCancelZone(
            pointer: pointer,
            listRect: listRect,
            axis: axis
        )
        isOutsideCancel = outside

        let nextGap: Int?
        if outside {
            nextGap = nil
        } else {
            nextGap = SubscriptionReorderPolicy.dropGap(
                pointer: pointer,
                staticRects: staticRects,
                sourceIndex: sourceIndex,
                axis: axis,
                listRect: listRect
            )
        }

        guard nextGap != currentGap else { return }
        currentGap = nextGap

        if let gap = nextGap {
            let coord = Double(SubscriptionReorderPolicy.insertionCoordinate(
                gap: gap,
                staticRects: staticRects,
                listRect: listRect,
                axis: axis
            ))
            if !isInsertionLineActive {
                // 首次进入有效落点: 瞬时锚定目标缝隙，再从正中弹簧展开 (0 -> 1).
                linePosition.value = coord
                linePosition.velocity = 0
                linePosition.target = coord
                lineScale.apply(SubscriptionReorderPolicy.insertionExpandSpring)
                lineScale.target = 1.0
                isInsertionLineActive = true
            } else {
                // 拖动切换至新落点: 保持展开态，弹簧平滑跟移.
                linePosition.apply(SubscriptionReorderPolicy.insertionPositionSpring)
                linePosition.target = coord
                lineScale.target = 1.0
            }
        } else {
            isInsertionLineActive = false
            lineScale.apply(SubscriptionReorderPolicy.insertionCollapseSpring)
            lineScale.target = 0.0
        }

        let entries = SubscriptionReorderPolicy.rippleOffsets(
            itemCount: rippleItems.count,
            gap: nextGap,
            motionSuppressed: motionSuppressed
        )
        if entries.isEmpty {
            for index in rippleItems.indices {
                rippleItems[index].pendingTarget = 0
                rippleItems[index].activateAt = now
                rippleItems[index].hasPending = true
                rippleItems[index].layer = nil
                rippleItems[index].delayMilliseconds = 0
            }
        } else {
            for entry in entries where entry.index < rippleItems.count {
                rippleItems[entry.index].pendingTarget = entry.offset
                rippleItems[entry.index].activateAt = now + entry.delaySeconds
                rippleItems[entry.index].hasPending = true
                rippleItems[entry.index].layer = entry.layer
                rippleItems[entry.index].delayMilliseconds = entry.delayMilliseconds
            }
        }
    }

    private mutating func resetToIdle() {
        phase = .idle
        draggedID = nil
        sourceIndex = -1
        itemIDs = []
        staticRects = []
        listRect = .zero
        trackSpan = 0
        armStartTime = 0
        armProgress = 0
        isArmVisuallyActive = false
        isArmCompleteHold = false
        armHoldStartTime = nil
        velocityX = 0
        velocityY = 0
        currentGap = nil
        isInsertionLineActive = false
        isOutsideCancel = false
        hiddenLandedID = nil
        pendingLandedFlashID = nil
        rippleItems = []
        flipItems = []
        lastTickTime = nil
        lineScale.target = 0
        lineScale.snapToTarget()
        floatElevation.target = 0
        floatElevation.snapToTarget()
    }
}
