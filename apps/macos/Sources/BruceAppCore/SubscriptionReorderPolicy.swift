import BruceOnboardingCore
import CoreGraphics
import Foundation

// MARK: - SubscriptionReorderAxis

/// 订阅卡片拖拽排序的主轴方向 (design/03 规则 34 · T53).
/// 展开态纵向列表使用 `.vertical`，收起态迷你摘要条及横向卡片条使用 `.horizontal`.
package enum SubscriptionReorderAxis: String, Equatable, Sendable, CaseIterable {
    case vertical
    case horizontal
}

// MARK: - SubscriptionReorderRippleEntry

/// 插入线激活时单个可见项的避让目标描述 (design/03 规则 34).
package struct SubscriptionReorderRippleEntry: Equatable, Sendable {
    /// 元素在当前可见列表中的下标 (`0 ..< itemCount`).
    package let index: Int
    /// 距离插入线的层数 (`n = 0` 表示紧挨插入线，逐层递增).
    package let layer: Int
    /// 主轴避让位移 (pt): 插入线前侧为负 (`-10 × 0.7^n`)，后侧为正 (`+10 × 0.7^n`).
    package let offset: Double
    /// 阶梯延迟 (ms): `24 × n`；`motionSuppressed == true` 时恒为 `0`.
    package let delayMilliseconds: Double

    /// 阶梯延迟 (秒).
    package var delaySeconds: TimeInterval {
        delayMilliseconds / 1000.0
    }

    package init(
        index: Int,
        layer: Int,
        offset: Double,
        delayMilliseconds: Double
    ) {
        self.index = index
        self.layer = layer
        self.offset = offset
        self.delayMilliseconds = delayMilliseconds
    }
}

// MARK: - SubscriptionReorderSpringParameters

/// 一维速度连续弹簧参数 (stiffness / damping，与 local/subscription-reorder-demo.html 1:1 对齐).
package struct SubscriptionReorderSpringParameters: Equatable, Sendable {
    package let stiffness: Double
    package let damping: Double

    package init(stiffness: Double, damping: Double) {
        self.stiffness = stiffness
        self.damping = damping
    }
}

// MARK: - SubscriptionReorderPolicy

/// 仪表盘订阅卡片长按浮出拖拽排序的纯策略层 (design/03 规则 34 · T53-1).
///
/// 保持零 AppKit / SwiftUI 依赖，统一承载：
/// - 纵/横双轴基于冻结基准坐标的静态中线命中与原位相邻缝隙 no-op 判定；
/// - 紧挨插入线 `n = 0` 起算的 `±10pt × 0.7^n` 位移与 `24ms × n` 延迟表；
/// - 可见段重排后回写至完整 `subscriptionProviderOrder` 的无损合并（未知/重复段 fail-closed）。
package enum SubscriptionReorderPolicy: Sendable {
    // MARK: 交互与物理常量 (C283 定稿参数，与 local/subscription-card-polish-demo.html 一致)

    /// 长按蓄力总时长 (秒): 420ms = 180ms 点击静默宽限 + 240ms 顶部进度条 0%→100% 平滑推进 (C295).
    package static let longPressDuration: TimeInterval = 0.42
    /// 蓄力视觉显现前的点击静默宽限期 (秒): 180ms，常规鼠标/触控板点击在此期间完成释放，
    /// 不显示顶部蓄力进度条、微沉缩放与抓手光标，彻底消除点击卡片时的闪烁噪点 (C295).
    package static let armVisualRevealDelay: TimeInterval = 0.18
    /// 蓄力走满 100% 后的满格确认微闪停顿 (秒): 55ms (motionSuppressed 时跳过).
    package static let armHoldDuration: TimeInterval = 0.055
    /// 满宽蓄力条左右两端淡入淡出羽化占比 (12%，消除圆角与直线间硬缺口).
    package static let armEdgeFadeFraction: Double = 0.12
    /// 蓄力期取消位移阈值 (pt): 指针移动严格大于 8pt 即取消蓄力，避免与滚动/短点冲突.
    package static let armCancelMovementThreshold: CGFloat = 8.0
    /// 点击卡片展开/收起的短点时长上限 (秒): 280ms，覆盖常规及从容鼠标/触控板点击，
    /// 并与 420ms 长按留出 140ms 中途取消缓冲，避免看到进度条推进后松手取消拖拽时误触发收放 (C295).
    package static let quickClickMaxDuration: TimeInterval = 0.28
    /// 点击卡片展开/收起允许的最大指针位移 (pt): 8pt，与蓄力取消阈值一致，消除 6~8pt 死区 (C295).
    package static let quickClickMaxMovement: CGFloat = 8.0
    /// 纵向卡片蓄力微沉缩放比例 / 满格确认微压比例.
    package static let armScaleVertical: CGFloat = 0.984
    package static let armHoldScaleVertical: CGFloat = 0.980
    /// 横向卡片/迷你项蓄力微沉缩放比例 / 满格确认微压比例.
    package static let armScaleHorizontal: CGFloat = 0.965
    package static let armHoldScaleHorizontal: CGFloat = 0.958
    /// 浮出抬升缩放比例.
    package static let liftedScale: CGFloat = 1.036
    /// 展开态纵向卡片的槽位水平外扩与浮出对称水平内边距 (pt):
    /// 卡片内边距 14pt - 10pt = 4pt 外框侧距，浮出总宽 336 + 2×10 = 356pt (外观 B).
    package static let slotHorizontalOutset: CGFloat = 10.0
    /// 展开态悬停/蓄力/虚影槽上下微收内距 (pt)，与 1px 分隔线拉开呼吸缝隙.
    package static let slotVerticalInset: CGFloat = 1.5
    /// Tab 模式无卡头时首项遮罩顶部外扩 (pt): 11pt - 5pt = 6pt 顶距，平衡左右 4pt 侧距.
    package static let tabFirstItemTopOutset: CGFloat = 5.0
    /// 卡片松手落定后的槽位着陆微光持续时长 (秒).
    package static let landedFlashDuration: TimeInterval = 0.36
    /// 水平速度微倾最大角度 (度).
    package static let maxTiltDegrees: Double = 1.6
    /// 水平速度映射为微倾角度的系数 (deg / (pt/s)).
    package static let tiltVelocityFactor: Double = 0.0026
    /// 垂轴移出取消阈值 (pt).
    package static let outsideCancelOffAxisLimit: CGFloat = 260.0
    /// 主轴移出取消阈值 (pt).
    package static let outsideCancelMainAxisLimit: CGFloat = 180.0
    /// 紧挨插入线 (`n = 0`) 的基础避让位移 (pt).
    package static let rippleBaseOffset: Double = 10.0
    /// 逐层避让位移衰减系数 (`0.7^n`).
    package static let rippleDecay: Double = 0.7
    /// 逐层避让延迟步长 (ms, `24 × n`).
    package static let rippleStepDelayMilliseconds: Double = 24.0
    /// 松手惯性速度继承比例.
    package static let releaseVelocityScale: Double = 0.42
    /// 松手惯性速度限幅 (pt/s，防高速甩飞).
    package static let releaseVelocityClamp: Double = 1100.0
    /// 松手落槽缩放微压初速 (1.036 → ~0.995 → 1.0 实体轻按感; motionSuppressed 时为 0).
    package static let settleScaleInitialVelocity: Double = -0.58
    /// 指针静止后速度衰减的判定窗口 (秒).
    package static let velocityDecayIdleThreshold: TimeInterval = 0.035
    /// 指针静止每秒速度衰减底数 (`v *= pow(0.06, dt)`).
    package static let velocityDecayBasePerSecond: Double = 0.06
    /// 横向插入线首尾外扩偏移 (pt，与原型 `±3px` 一致).
    package static let horizontalInsertionEdgeOutset: CGFloat = 3.0

    // MARK: 弹簧参数表 (C283: 柔韧磁吸落槽 ~380ms)

    /// 两侧元素阶梯避让弹簧 (`ζ ≈ 0.764`，丝滑克制无生硬顿挫).
    package static let rippleSpring = SubscriptionReorderSpringParameters(stiffness: 360, damping: 29)
    /// 插入线跟移位置弹簧.
    package static let insertionPositionSpring = SubscriptionReorderSpringParameters(stiffness: 560, damping: 38)
    /// 插入线从正中展开弹簧.
    package static let insertionExpandSpring = SubscriptionReorderSpringParameters(stiffness: 460, damping: 29)
    /// 插入线回原位/超界收起弹簧.
    package static let insertionCollapseSpring = SubscriptionReorderSpringParameters(stiffness: 620, damping: 38)
    /// 插入线松手落位收起弹簧.
    package static let insertionSettleCollapseSpring = SubscriptionReorderSpringParameters(stiffness: 560, damping: 36)
    /// 浮出卡片落位位置弹簧 (C283: k=210, c=23, ζ≈0.79，轨迹清晰顺滑无多余晃动).
    package static let floatPositionSpring = SubscriptionReorderSpringParameters(stiffness: 210, damping: 23)
    /// 浮出卡片弹升缩放弹簧.
    package static let floatLiftScaleSpring = SubscriptionReorderSpringParameters(stiffness: 420, damping: 24)
    /// 浮出卡片落位缩放弹簧 (C283: k=230, c=19, 搭配微压初速产生轻柔落槽缓冲).
    package static let floatSettleScaleSpring = SubscriptionReorderSpringParameters(stiffness: 230, damping: 19)
    /// 浮出卡片速度微倾弹簧.
    package static let floatTiltSpring = SubscriptionReorderSpringParameters(stiffness: 260, damping: 22)
    /// 浮出卡片弹升阴影海拔弹簧.
    package static let floatLiftElevationSpring = SubscriptionReorderSpringParameters(stiffness: 360, damping: 26)
    /// 浮出卡片落位海拔/描边融隐弹簧 (C283: k=175, c=22，让描边与阴影柔和融回卡面).
    package static let floatElevationSpring = SubscriptionReorderSpringParameters(stiffness: 175, damping: 22)
    /// 松手后兄弟卡片 FLIP 弹簧 (C283: k=220, c=24，与浮出卡片同频让位).
    package static let siblingFlipSpring = SubscriptionReorderSpringParameters(stiffness: 220, damping: 24)

    // MARK: 门控与手势边界

    /// 当前展示段数 `≤ 1` 时禁用排序手势与悬停手指光标 (design/03 规则 34).
    package static func canReorder(sectionCount: Int) -> Bool {
        sectionCount > 1
    }

    /// 对应主轴的蓄力微沉缩放比例.
    package static func armScale(for axis: SubscriptionReorderAxis) -> CGFloat {
        switch axis {
        case .vertical: armScaleVertical
        case .horizontal: armScaleHorizontal
        }
    }

    /// 对应主轴的满格确认微压缩放比例.
    package static func armHoldScale(for axis: SubscriptionReorderAxis) -> CGFloat {
        switch axis {
        case .vertical: armHoldScaleVertical
        case .horizontal: armHoldScaleHorizontal
        }
    }

    /// 蓄力期间指针位移严格大于阈值 (`8pt`) 时取消蓄力，交还常规点击/滚动.
    package static func shouldCancelArming(
        start: CGPoint,
        current: CGPoint,
        threshold: CGFloat = armCancelMovementThreshold
    ) -> Bool {
        hypot(current.x - start.x, current.y - start.y) > threshold
    }

    /// 判断指针是否已移出有效排序范围（垂直轴向偏离 `> 260pt` 或主轴超界 `> 180pt`）.
    package static func isOutsideCancelZone(
        pointer: CGPoint,
        listRect: CGRect,
        axis: SubscriptionReorderAxis
    ) -> Bool {
        let offAxisDistance: CGFloat
        let mainAxisDistance: CGFloat
        switch axis {
        case .vertical:
            offAxisDistance = max(0, max(listRect.minX - pointer.x, pointer.x - listRect.maxX))
            mainAxisDistance = max(0, max(listRect.minY - pointer.y, pointer.y - listRect.maxY))
        case .horizontal:
            offAxisDistance = max(0, max(listRect.minY - pointer.y, pointer.y - listRect.maxY))
            mainAxisDistance = max(0, max(listRect.minX - pointer.x, pointer.x - listRect.maxX))
        }
        return offAxisDistance > outsideCancelOffAxisLimit
            || mainAxisDistance > outsideCancelMainAxisLimit
    }

    // MARK: 静态中线命中与插入坐标

    /// 基于浮出瞬间冻结的未位移基准矩形 (`staticRects`) 判定目标插入缝隙 (`0 ... count`).
    ///
    /// 坐标系约定: `staticRects` 与 `pointer` 均处于顶左原点 (flipped / SwiftUI) 坐标系，
    /// 纵向自上而下递增、横向自左向右递增，顺序与可见列表下标 `0 ..< count` 一致。
    ///
    /// - Returns: 有效落点缝隙下标；当段数 `≤ 1`、`sourceIndex` 越界、移出取消区，
    ///   或落在原位相邻两条缝隙 (`gap == sourceIndex || gap == sourceIndex + 1`) 时返回 `nil` (no-op).
    package static func dropGap(
        pointer: CGPoint,
        staticRects: [CGRect],
        sourceIndex: Int,
        axis: SubscriptionReorderAxis,
        listRect: CGRect? = nil
    ) -> Int? {
        guard canReorder(sectionCount: staticRects.count),
              sourceIndex >= 0,
              sourceIndex < staticRects.count else {
            return nil
        }
        if let listRect, isOutsideCancelZone(pointer: pointer, listRect: listRect, axis: axis) {
            return nil
        }

        var gap = staticRects.count
        for (index, rect) in staticRects.enumerated() {
            let midline = axis == .vertical ? rect.midY : rect.midX
            let coord = axis == .vertical ? pointer.y : pointer.x
            if coord < midline {
                gap = index
                break
            }
        }

        // 原位虚影模式下，源项左右/上下相邻的两条缝隙均不改变最终顺序，返回 nil 避免无效展开插入线.
        if gap == sourceIndex || gap == sourceIndex + 1 {
            return nil
        }
        return gap
    }

    /// 计算给定落点缝隙在列表局部坐标系中的主轴锚点坐标 (与原型 `computeInsertionCoord` 1:1 对齐).
    package static func insertionCoordinate(
        gap: Int,
        staticRects: [CGRect],
        listRect: CGRect,
        axis: SubscriptionReorderAxis
    ) -> CGFloat {
        guard !staticRects.isEmpty else { return 0 }
        let clampedGap = min(max(gap, 0), staticRects.count)

        switch axis {
        case .vertical:
            if clampedGap == 0 {
                return staticRects[0].minY - listRect.minY
            }
            if clampedGap >= staticRects.count {
                return staticRects[staticRects.count - 1].maxY - listRect.minY
            }
            return ((staticRects[clampedGap - 1].maxY + staticRects[clampedGap].minY) / 2.0)
                - listRect.minY

        case .horizontal:
            if clampedGap == 0 {
                return staticRects[0].minX - listRect.minX - horizontalInsertionEdgeOutset
            }
            if clampedGap >= staticRects.count {
                return staticRects[staticRects.count - 1].maxX - listRect.minX
                    + horizontalInsertionEdgeOutset
            }
            return ((staticRects[clampedGap - 1].maxX + staticRects[clampedGap].minX) / 2.0)
                - listRect.minX
        }
    }

    // MARK: 阶梯波浪避让公式 (横纵双轴通用)

    /// 按与插入线相隔层数 `n`（紧挨插入线 `n = 0`）计算每一可见项的避让位移与延迟。
    ///
    /// - 位移: `±baseOffset × decay^n`（默认 `±10pt × 0.7^n`，前侧负、后侧正）
    /// - 延迟: `stepDelayMilliseconds × n`（默认 `24ms × n`）；`motionSuppressed == true` 时恒为 `0`
    ///
    /// 当 `gap` 为 `nil` 或超出 `0 ... itemCount` 时返回空数组（无避让）。
    package static func rippleOffsets(
        itemCount: Int,
        gap: Int?,
        motionSuppressed: Bool = false,
        baseOffset: Double = rippleBaseOffset,
        decay: Double = rippleDecay,
        stepDelayMilliseconds: Double = rippleStepDelayMilliseconds
    ) -> [SubscriptionReorderRippleEntry] {
        guard itemCount > 0, let gap, gap >= 0, gap <= itemCount else {
            return []
        }
        return (0..<itemCount).map { index in
            let isBefore = index < gap
            let layer = isBefore ? (gap - 1 - index) : (index - gap)
            let sign = isBefore ? -1.0 : 1.0
            let magnitude = baseOffset * pow(decay, Double(layer))
            let delay = motionSuppressed ? 0.0 : stepDelayMilliseconds * Double(layer)
            return SubscriptionReorderRippleEntry(
                index: index,
                layer: layer,
                offset: sign * magnitude,
                delayMilliseconds: delay
            )
        }
    }

    /// 把标量避让位移按主轴投影为二维 `CGSize` 偏移量 (`.vertical` → `(0, offset)`, `.horizontal` → `(offset, 0)`).
    package static func displacement(
        for offset: Double,
        axis: SubscriptionReorderAxis
    ) -> CGSize {
        switch axis {
        case .vertical:
            CGSize(width: 0, height: offset)
        case .horizontal:
            CGSize(width: offset, height: 0)
        }
    }

    // MARK: 目标下标与无损合并重排

    /// 将 `(sourceIndex, gap)` 折算为移出源项后的插入下标；原位或越界返回 `nil`.
    package static func destinationIndex(
        from sourceIndex: Int,
        toGap gap: Int,
        count: Int
    ) -> Int? {
        guard canReorder(sectionCount: count),
              sourceIndex >= 0,
              sourceIndex < count,
              gap >= 0,
              gap <= count,
              gap != sourceIndex,
              gap != sourceIndex + 1 else {
            return nil
        }
        return gap > sourceIndex ? gap - 1 : gap
    }

    /// 将可见段的拖拽重排结果无损合并回完整 `subscriptionProviderOrder` (design/03 规则 34).
    ///
    /// 保证:
    /// 1. 逐项经 `SubscriptionRefreshControlPolicy.providerID(forSectionID:)` 归一化为 `SubscriptionProviderID`；
    ///    任一可见段为未知 ID 或存在重复归一化 Provider 时 **fail-closed 返回 `nil`**，绝不猜测或改写顺序。
    /// 2. 原位相邻缝隙、越界或段数 `≤ 1` 返回 `nil` (no-op)。
    /// 3. 对 `existingOrder` 执行槽位原位替换：所有未在 `visibleSectionIDs` 中展示的 Provider
    ///    （未启用、未验证、临时屏蔽如 `jev`、或收起条中不显示的纯余额型如 `deepseek`）
    ///    完整保留在原有槽位与相对顺序中，绝不截断或丢失。
    /// 4. 若 `existingOrder` 为空或缺少某些可见 Provider，先把缺失的可见 Provider 按原可见顺序补齐后再做槽位替换。
    package static func mergedProviderOrder(
        visibleSectionIDs: [String],
        movingFrom sourceIndex: Int,
        toGap gap: Int,
        existingOrder: [SubscriptionProviderID]
    ) -> [SubscriptionProviderID]? {
        guard let destIndex = destinationIndex(
            from: sourceIndex,
            toGap: gap,
            count: visibleSectionIDs.count
        ) else {
            return nil
        }

        // 1. 严格归一化全部可见段 (未知段 / 重复段 fail-closed).
        var visibleProviders: [SubscriptionProviderID] = []
        visibleProviders.reserveCapacity(visibleSectionIDs.count)
        var seenVisible: Set<SubscriptionProviderID> = []
        for sectionID in visibleSectionIDs {
            guard let provider = SubscriptionRefreshControlPolicy.providerID(
                forSectionID: sectionID
            ) else {
                return nil
            }
            guard seenVisible.insert(provider).inserted else {
                return nil
            }
            visibleProviders.append(provider)
        }

        // 2. 在可见段内执行重排.
        var reorderedVisible = visibleProviders
        let moved = reorderedVisible.remove(at: sourceIndex)
        reorderedVisible.insert(moved, at: destIndex)

        // 3. 构造去重后的基底顺序，补齐 existingOrder 中尚未登记的可见 Provider.
        var baseOrder: [SubscriptionProviderID] = []
        baseOrder.reserveCapacity(existingOrder.count + visibleProviders.count)
        var seenBase: Set<SubscriptionProviderID> = []
        for provider in existingOrder where seenBase.insert(provider).inserted {
            baseOrder.append(provider)
        }
        for provider in visibleProviders where seenBase.insert(provider).inserted {
            baseOrder.append(provider)
        }

        // 4. 仅替换基底顺序中属于本次可见集合的槽位，所有隐藏 Provider 的位置与相对顺序纹丝不动.
        var nextVisibleCursor = 0
        for index in baseOrder.indices where seenVisible.contains(baseOrder[index]) {
            baseOrder[index] = reorderedVisible[nextVisibleCursor]
            nextVisibleCursor += 1
        }
        return baseOrder
    }

    // MARK: 纵向级联顶层卡片重排与双层手势防冲突 (design/03 规则 34 · C295)

    /// 订阅卡内层服务长按排序门控 (C295):
    /// - 纵向级联收起态 (`isCollapsed && showsHeader`) 禁止内层排序，整张收起卡让渡给外层顶卡拖动；
    /// - 外层顶卡处于蓄力/拖动/落位期间同步禁用内层排序，彻底杜绝双层手势冲突；
    /// - 展开态与 Tab 模式 (`showsHeader == false`) 正常开放内层纵向排序。
    package static func shouldAllowInnerSubscriptionReorder(
        isCollapsed: Bool,
        showsHeader: Bool,
        isOuterReorderActive: Bool = false
    ) -> Bool {
        guard !isOuterReorderActive else { return false }
        if isCollapsed && showsHeader {
            return false
        }
        return true
    }

    /// 纵向级联顶层卡片长按排序命中区门控 (C295):
    /// 仅标题行 (`inHeader == true`) 或收起态整张卡片 (`isCollapsed == true`) 可发起顶卡长按排序；
    /// 展开态卡正文区域交还给卡内交互（如展开态订阅内层排序、热力图悬停、Agent 页签切换）。
    package static func shouldStartDashboardCardReorder(
        inHeader: Bool,
        isCollapsed: Bool
    ) -> Bool {
        inHeader || isCollapsed
    }

    /// 纵向级联顶层卡片上鼠标按下的外层处理模式 (design/03 规则 34 · C295).
    package enum DashboardStackPointerAction: Equatable, Sendable {
        /// 吞下按下事件并启动 300ms 外层长按浮出排序；若 `< 220ms` 且位移 `≤ 6pt` 抬起则展开/收起卡片.
        case armOuterDragAndQuickToggle
        /// 不吞下按下事件，仅旁路观察 `< 220ms` 且位移 `≤ 6pt` 的短点以收起/展开卡片，避免拦截卡内交互.
        case observeQuickToggleOnly
        /// 完全放行给卡内按钮、展开态订阅内层拖拽列表或单卡标题原生按钮.
        case passThrough
    }

    /// 裁决纵向级联顶层卡片按下左键后的外层行为，确保整卡点击展开/收缩与长按拖拽零冲突 (C295):
    /// - 命中排除控件（含按钮与展开态订阅内层可排序列表）→ `.passThrough`；
    /// - 可拖拽多卡 (`canReorderOuter`) 且位于标题行或收起态整卡 → `.armOuterDragAndQuickToggle`；
    /// - 仅 1 张顶卡且位于标题行 → `.passThrough`（交还 `CollapsibleCardHeader` 原生按钮防双触发）；
    /// - 展开态非控件正文区（或单卡正文区）→ `.observeQuickToggleOnly`。
    package static func stackPointerAction(
        inHeader: Bool,
        isCollapsed: Bool,
        canReorderOuter: Bool,
        isExcludedControl: Bool
    ) -> DashboardStackPointerAction {
        guard !isExcludedControl else { return .passThrough }
        if canReorderOuter && shouldStartDashboardCardReorder(inHeader: inHeader, isCollapsed: isCollapsed) {
            return .armOuterDragAndQuickToggle
        }
        if !canReorderOuter && inHeader {
            return .passThrough
        }
        return .observeQuickToggleOnly
    }

    /// 判定一次按下→抬起是否构成有效短点（展开/收起卡片），严格隔离长按蓄力中止与拖滑 (C295):
    /// - 从未进入拖拽态、蓄力期间未超距移出；
    /// - 按住时长在 `0 ..< quickClickMaxDuration (280ms)` 区间内；
    /// - 指针直线位移 `≤ quickClickMaxMovement (8pt)`。
    package static func isQuickClick(
        elapsed: TimeInterval,
        start: CGPoint,
        end: CGPoint,
        didEnterDrag: Bool = false,
        didExceedMovement: Bool = false
    ) -> Bool {
        guard !didEnterDrag, !didExceedMovement else { return false }
        guard elapsed >= 0, elapsed < quickClickMaxDuration else { return false }
        return hypot(end.x - start.x, end.y - start.y) <= quickClickMaxMovement
    }

    /// 将纵向级联可见顶层卡片的拖拽重排结果无损合并回完整 `cardOrder` (C295).
    ///
    /// 保证:
    /// 1. 存在重复可见卡、原位相邻缝隙、越界或可见卡数 `≤ 1` 时 fail-closed 返回 `nil`；
    /// 2. 所有当前未渲染的隐藏卡片保留在 `existingOrder` 原有槽位中不丢失；
    /// 3. 若 `existingOrder` 缺失部分已知卡片，自动去重并补齐后再做原位槽替换。
    package static func reorderedCardOrder(
        visibleCardIDs: [DashboardCardID],
        movingFrom sourceIndex: Int,
        toGap gap: Int,
        existingOrder: [DashboardCardID]
    ) -> [DashboardCardID]? {
        guard let destIndex = destinationIndex(
            from: sourceIndex,
            toGap: gap,
            count: visibleCardIDs.count
        ) else {
            return nil
        }

        var seenVisible: Set<DashboardCardID> = []
        for card in visibleCardIDs {
            guard seenVisible.insert(card).inserted else { return nil }
        }

        var reorderedVisible = visibleCardIDs
        let moved = reorderedVisible.remove(at: sourceIndex)
        reorderedVisible.insert(moved, at: destIndex)

        var baseOrder: [DashboardCardID] = []
        baseOrder.reserveCapacity(DashboardCardID.allCases.count)
        var seenBase: Set<DashboardCardID> = []
        for card in existingOrder where seenBase.insert(card).inserted {
            baseOrder.append(card)
        }
        for card in visibleCardIDs where seenBase.insert(card).inserted {
            baseOrder.append(card)
        }
        for card in DashboardCardID.allCases where seenBase.insert(card).inserted {
            baseOrder.append(card)
        }

        var cursor = 0
        for index in baseOrder.indices where seenVisible.contains(baseOrder[index]) {
            baseOrder[index] = reorderedVisible[cursor]
            cursor += 1
        }
        return baseOrder
    }
}
