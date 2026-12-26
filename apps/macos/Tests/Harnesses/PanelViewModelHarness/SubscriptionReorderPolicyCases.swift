import CoreGraphics
import Foundation

import BruceAppCore
import BruceOnboardingCore

/// 订阅拖拽排序纯策略与速度连续弹簧内核表驱动用例 (design/03 规则 34 · T53-1 / T53-3).
enum SubscriptionReorderPolicyCases {
    private struct Failure: Error, CustomStringConvertible { let description: String }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(description: message) }
    }

    static func run() throws {
        try verticalMidlineHitTestAndOriginalSlotNoOp()
        try horizontalMidlineHitTestAndOriginalSlotNoOp()
        try outsideCancelZoneAndArmCancelBoundaries()
        try insertionCoordinatesMatchBothAxes()
        try rippleWaveFormulaCoversLayersZeroToFiveAndSuppressedMotion()
        try mergedProviderOrderPreservesHiddenAndBalanceProviders()
        try mergedProviderOrderFailsClosedOnUnknownDuplicateAndNoOp()
        try sessionKernelGatesFrameLoopMotionSuppressedAndOutsideCancel()
        try viewLayoutRectsAndFlipMapping()
        try dashboardCardReorderAndDualLayerGating()
    }

    // MARK: 1. 纵向静态中线命中与原位 no-op

    private static func verticalMidlineHitTestAndOriginalSlotNoOp() throws {
        // 4 张纵向卡片，每张高 60pt，无间隙: [0..60], [60..120], [120..180], [180..240]
        // 中线分别为 30, 90, 150, 210
        let rects = (0..<4).map { idx in
            CGRect(x: 0, y: CGFloat(idx * 60), width: 336, height: 60)
        }
        let listRect = CGRect(x: 0, y: 0, width: 336, height: 240)

        // 拖拽第 1 项 (sourceIndex = 1): 原位缝隙为 gap 1 与 gap 2，均应返回 nil.
        let matrix: [(y: CGFloat, expected: Int?)] = [
            (-10, 0),    // 列表上方 → gap 0
            (29.9, 0),   // 低于第 0 项中线 30 → gap 0
            (30.0, nil), // 命中 gap 1 (原位上缝隙) → nil
            (89.9, nil), // 命中 gap 1 → nil
            (90.0, nil), // 命中 gap 2 (原位下缝隙) → nil
            (149.9, nil),// 命中 gap 2 → nil
            (150.0, 3),  // 跨过第 2 项中线 150 → gap 3
            (209.9, 3),  // 低于第 3 项中线 210 → gap 3
            (210.0, 4),  // 跨过第 3 项中线 210 → gap 4 (末尾)
            (280.0, 4),  // 列表下方 (在 180pt 取消阈值内) → gap 4
        ]
        for (y, expected) in matrix {
            let actual = SubscriptionReorderPolicy.dropGap(
                pointer: CGPoint(x: 160, y: y),
                staticRects: rects,
                sourceIndex: 1,
                axis: .vertical,
                listRect: listRect
            )
            try expect(
                actual == expected,
                "vertical y=\(y): 期望 \(String(describing: expected)), 实际 \(String(describing: actual))"
            )
        }

        // 首项 (sourceIndex = 0) 的原位缝隙为 0 与 1; 末项 (sourceIndex = 3) 为 3 与 4.
        try expect(
            SubscriptionReorderPolicy.dropGap(
                pointer: CGPoint(x: 100, y: 10), staticRects: rects, sourceIndex: 0, axis: .vertical
            ) == nil,
            "首项落在 gap 0 应为 no-op"
        )
        try expect(
            SubscriptionReorderPolicy.dropGap(
                pointer: CGPoint(x: 100, y: 60), staticRects: rects, sourceIndex: 0, axis: .vertical
            ) == nil,
            "首项落在 gap 1 应为 no-op"
        )
        try expect(
            SubscriptionReorderPolicy.dropGap(
                pointer: CGPoint(x: 100, y: 230), staticRects: rects, sourceIndex: 3, axis: .vertical
            ) == nil,
            "末项落在 gap 4 应为 no-op"
        )
        // 段数 <= 1 禁用排序.
        try expect(!SubscriptionReorderPolicy.canReorder(sectionCount: 0), "0 段禁用")
        try expect(!SubscriptionReorderPolicy.canReorder(sectionCount: 1), "1 段禁用")
        try expect(SubscriptionReorderPolicy.canReorder(sectionCount: 2), "2 段启用")
        try expect(
            SubscriptionReorderPolicy.dropGap(
                pointer: CGPoint(x: 10, y: 5), staticRects: [rects[0]], sourceIndex: 0, axis: .vertical
            ) == nil,
            "单段必须返回 nil"
        )
    }

    // MARK: 2. 横向静态中线命中与原位 no-op

    private static func horizontalMidlineHitTestAndOriginalSlotNoOp() throws {
        // 4 个横向迷你项，每项宽 50pt，间距 6pt:
        // [0..50] mid 25, [56..106] mid 81, [112..162] mid 137, [168..218] mid 193
        let rects = (0..<4).map { idx in
            CGRect(x: CGFloat(idx * 56), y: 0, width: 50, height: 24)
        }
        let listRect = CGRect(x: 0, y: 0, width: 218, height: 24)

        // 拖拽第 2 项 (sourceIndex = 2): 原位缝隙为 2 与 3.
        let matrix: [(x: CGFloat, expected: Int?)] = [
            (0, 0),
            (24.9, 0),
            (25.0, 1),
            (80.9, 1),
            (81.0, nil),  // gap 2 (原位左缝)
            (136.9, nil), // gap 2
            (137.0, nil), // gap 3 (原位右缝)
            (192.9, nil), // gap 3
            (193.0, 4),   // 末尾 gap 4
            (260.0, 4),
        ]
        for (x, expected) in matrix {
            let actual = SubscriptionReorderPolicy.dropGap(
                pointer: CGPoint(x: x, y: 12),
                staticRects: rects,
                sourceIndex: 2,
                axis: .horizontal,
                listRect: listRect
            )
            try expect(
                actual == expected,
                "horizontal x=\(x): 期望 \(String(describing: expected)), 实际 \(String(describing: actual))"
            )
        }
    }

    // MARK: 3. 蓄力位移取消 (>8pt) 与移出范围取消 (>260pt 垂轴 / >180pt 主轴)

    private static func outsideCancelZoneAndArmCancelBoundaries() throws {
        let start = CGPoint(x: 100, y: 100)
        try expect(
            !SubscriptionReorderPolicy.shouldCancelArming(start: start, current: CGPoint(x: 108, y: 100)),
            "恰好移动 8pt 不应取消蓄力"
        )
        try expect(
            SubscriptionReorderPolicy.shouldCancelArming(start: start, current: CGPoint(x: 108.1, y: 100)),
            "移动超过 8pt 必须取消蓄力"
        )
        try expect(
            !SubscriptionReorderPolicy.shouldCancelArming(start: start, current: CGPoint(x: 105, y: 105)),
            "斜向 7.07pt 不应取消蓄力"
        )
        try expect(
            SubscriptionReorderPolicy.shouldCancelArming(start: start, current: CGPoint(x: 106, y: 106)),
            "斜向 8.49pt 必须取消蓄力"
        )

        let vList = CGRect(x: 10, y: 20, width: 336, height: 240)
        try expect(
            !SubscriptionReorderPolicy.isOutsideCancelZone(
                pointer: CGPoint(x: vList.maxX + 260, y: vList.maxY + 180),
                listRect: vList,
                axis: .vertical
            ),
            "恰好在 260/180 边界上不应判定移出"
        )
        try expect(
            SubscriptionReorderPolicy.isOutsideCancelZone(
                pointer: CGPoint(x: vList.maxX + 261, y: 100),
                listRect: vList,
                axis: .vertical
            ),
            "纵向列表水平偏离 > 260pt 必须判定移出"
        )
        try expect(
            SubscriptionReorderPolicy.isOutsideCancelZone(
                pointer: CGPoint(x: 100, y: vList.maxY + 181),
                listRect: vList,
                axis: .vertical
            ),
            "纵向列表竖直超界 > 180pt 必须判定移出"
        )

        let hList = CGRect(x: 10, y: 20, width: 220, height: 24)
        try expect(
            SubscriptionReorderPolicy.isOutsideCancelZone(
                pointer: CGPoint(x: 100, y: hList.maxY + 261),
                listRect: hList,
                axis: .horizontal
            ),
            "横向列表竖直偏离 > 260pt 必须判定移出"
        )
        try expect(
            SubscriptionReorderPolicy.isOutsideCancelZone(
                pointer: CGPoint(x: hList.maxX + 181, y: 30),
                listRect: hList,
                axis: .horizontal
            ),
            "横向列表水平超界 > 180pt 必须判定移出"
        )
    }

    // MARK: 4. 插入线锚点坐标

    private static func insertionCoordinatesMatchBothAxes() throws {
        let vRects = [
            CGRect(x: 10, y: 20, width: 300, height: 50),
            CGRect(x: 10, y: 74, width: 300, height: 50),
        ]
        let vList = CGRect(x: 10, y: 20, width: 300, height: 104)
        try expect(
            SubscriptionReorderPolicy.insertionCoordinate(gap: 0, staticRects: vRects, listRect: vList, axis: .vertical) == 0,
            "纵向首缝坐标应为 0"
        )
        try expect(
            SubscriptionReorderPolicy.insertionCoordinate(gap: 1, staticRects: vRects, listRect: vList, axis: .vertical) == 52,
            "纵向中缝坐标应取相邻边中点"
        )
        try expect(
            SubscriptionReorderPolicy.insertionCoordinate(gap: 2, staticRects: vRects, listRect: vList, axis: .vertical) == 104,
            "纵向尾缝坐标应贴底边"
        )

        let hRects = [
            CGRect(x: 10, y: 20, width: 40, height: 20),
            CGRect(x: 56, y: 20, width: 40, height: 20),
        ]
        let hList = CGRect(x: 10, y: 20, width: 86, height: 20)
        try expect(
            SubscriptionReorderPolicy.insertionCoordinate(gap: 0, staticRects: hRects, listRect: hList, axis: .horizontal) == -3,
            "横向首缝坐标应外扩 -3pt"
        )
        try expect(
            SubscriptionReorderPolicy.insertionCoordinate(gap: 1, staticRects: hRects, listRect: hList, axis: .horizontal) == 43,
            "横向中缝坐标应取相邻边中点"
        )
        try expect(
            SubscriptionReorderPolicy.insertionCoordinate(gap: 2, staticRects: hRects, listRect: hList, axis: .horizontal) == 89,
            "横向尾缝坐标应外扩 +3pt"
        )
    }

    // MARK: 5. 阶梯波浪避让公式 (n = 0..5, ±10 × 0.7ⁿ 与 24 × n ms, motionSuppressed 延迟归零)

    private static func rippleWaveFormulaCoversLayersZeroToFiveAndSuppressedMotion() throws {
        // 12 项，gap = 6: 前侧 0..5 对应 n = 5..0 (负向)，后侧 6..11 对应 n = 0..5 (正向)
        let expectedMagnitudes: [Double] = [
            10.0,       // n = 0: 10 * 0.7^0
            7.0,        // n = 1: 10 * 0.7^1
            4.9,        // n = 2: 10 * 0.7^2
            3.43,       // n = 3: 10 * 0.7^3
            2.401,      // n = 4: 10 * 0.7^4
            1.6807,     // n = 5: 10 * 0.7^5
        ]
        let expectedDelays: [Double] = [0, 24, 48, 72, 96, 120]

        let normal = SubscriptionReorderPolicy.rippleOffsets(
            itemCount: 12,
            gap: 6,
            motionSuppressed: false
        )
        try expect(normal.count == 12, "应覆盖全部 12 项")
        for n in 0...5 {
            let beforeEntry = normal[5 - n]
            let afterEntry = normal[6 + n]
            try expect(beforeEntry.layer == n && afterEntry.layer == n, "n=\(n) 层号错误")
            try expect(
                abs(beforeEntry.offset - (-expectedMagnitudes[n])) < 1e-9,
                "前侧 n=\(n) 位移应为 -\(expectedMagnitudes[n]), 实际 \(beforeEntry.offset)"
            )
            try expect(
                abs(afterEntry.offset - expectedMagnitudes[n]) < 1e-9,
                "后侧 n=\(n) 位移应为 +\(expectedMagnitudes[n]), 实际 \(afterEntry.offset)"
            )
            try expect(
                abs(beforeEntry.delayMilliseconds - expectedDelays[n]) < 1e-9
                    && abs(afterEntry.delayMilliseconds - expectedDelays[n]) < 1e-9,
                "n=\(n) 延迟应为 \(expectedDelays[n])ms"
            )
        }

        // motionSuppressed = true: 位移不变，延迟全部归零.
        let suppressed = SubscriptionReorderPolicy.rippleOffsets(
            itemCount: 12,
            gap: 6,
            motionSuppressed: true
        )
        for entry in suppressed {
            try expect(entry.delayMilliseconds == 0, "动效抑制时延迟必须恒为 0ms: index \(entry.index)")
            try expect(
                abs(entry.offset - normal[entry.index].offset) < 1e-9,
                "动效抑制不得改变目标避让位移"
            )
        }

        // 横纵轴向投影正确.
        try expect(
            SubscriptionReorderPolicy.displacement(for: -10.0, axis: .vertical) == CGSize(width: 0, height: -10),
            "纵向避让只沿 Y 轴"
        )
        try expect(
            SubscriptionReorderPolicy.displacement(for: 7.0, axis: .horizontal) == CGSize(width: 7, height: 0),
            "横向避让只沿 X 轴"
        )

        // gap == nil 或越界返回空表.
        try expect(
            SubscriptionReorderPolicy.rippleOffsets(itemCount: 6, gap: nil).isEmpty,
            "gap == nil 应无避让"
        )
        try expect(
            SubscriptionReorderPolicy.rippleOffsets(itemCount: 6, gap: 7).isEmpty,
            "越界 gap 应无避让"
        )
    }

    // MARK: 6. 无损合并重排 (保留未展示 / 禁用 / 未验证 / 临时屏蔽 / 纯余额 Provider)

    private static func mergedProviderOrderPreservesHiddenAndBalanceProviders() throws {
        // 完整顺序包含:
        // - deepseek (收起条中隐藏的纯余额型)
        // - jev (临时屏蔽)
        // - claude (未验证 / 禁用)
        // - grok (未展示)
        // 可见段 (含带后缀 service ID): kimi_coding, volcengine, codex_acc_1, zhipu
        let existing: [SubscriptionProviderID] = [
            .kimi, .deepseek, .volcengine, .jev, .codex, .claude, .zhipu, .grok,
        ]
        let visible = ["kimi_coding", "volcengine", "codex_acc_1", "zhipu"]

        // 把末尾 zhipu (idx 3) 移到首位 (gap 0):
        // 预期可见序变为 [zhipu, kimi, volcengine, codex]
        // 隐藏项 [deepseek @1, jev @3, claude @5, grok @7] 槽位与相对顺序完全保留.
        let movedToFront = SubscriptionReorderPolicy.mergedProviderOrder(
            visibleSectionIDs: visible,
            movingFrom: 3,
            toGap: 0,
            existingOrder: existing
        )
        try expect(
            movedToFront == [.zhipu, .deepseek, .kimi, .jev, .volcengine, .claude, .codex, .grok],
            "向前重排应无损保留全部隐藏/禁用/未验证/纯余额项: \(String(describing: movedToFront))"
        )

        // 把首位 kimi_coding (idx 0) 移到末尾 (gap 4):
        let movedToEnd = SubscriptionReorderPolicy.mergedProviderOrder(
            visibleSectionIDs: visible,
            movingFrom: 0,
            toGap: 4,
            existingOrder: existing
        )
        try expect(
            movedToEnd == [.volcengine, .deepseek, .codex, .jev, .zhipu, .claude, .kimi, .grok],
            "向后重排应无损保留全部隐藏项: \(String(describing: movedToEnd))"
        )

        // existingOrder 为空 (首次自定义排序): 按可见顺序补齐并重排.
        let fromEmpty = SubscriptionReorderPolicy.mergedProviderOrder(
            visibleSectionIDs: ["kimi_coding", "volcengine", "deepseek"],
            movingFrom: 2,
            toGap: 0,
            existingOrder: []
        )
        try expect(
            fromEmpty == [.deepseek, .kimi, .volcengine],
            "空 existingOrder 应正确产出新顺序: \(String(describing: fromEmpty))"
        )

        // existingOrder 仅含部分项 (新启用 provider 未登记): 保留原有隐藏项并补齐新项后重排.
        let fromPartial = SubscriptionReorderPolicy.mergedProviderOrder(
            visibleSectionIDs: ["kimi_coding", "volcengine", "codex"],
            movingFrom: 2,
            toGap: 0,
            existingOrder: [.claude, .kimi, .jev]
        )
        try expect(
            fromPartial == [.claude, .codex, .jev, .kimi, .volcengine],
            "部分 existingOrder 应保留隐藏项并无损补齐新项: \(String(describing: fromPartial))"
        )
    }

    // MARK: 7. 未知段 / 重复段 / 原位 / 越界 fail-closed

    private static func mergedProviderOrderFailsClosedOnUnknownDuplicateAndNoOp() throws {
        let existing: [SubscriptionProviderID] = [.kimi, .volcengine, .codex]

        // 未知 section ID (无论是否为被拖项) 均 fail-closed 返回 nil.
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi_coding", "unknown_vendor", "codex"],
                movingFrom: 0,
                toGap: 3,
                existingOrder: existing
            ) == nil,
            "包含未知 section ID 必须 fail-closed 返回 nil"
        )
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi", "", "codex"],
                movingFrom: 0,
                toGap: 3,
                existingOrder: existing
            ) == nil,
            "空 section ID 必须 fail-closed 返回 nil"
        )

        // 两个可见段归一到同一 Provider (如 kimi 与 kimi_coding) 必须 fail-closed 返回 nil.
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi", "kimi_coding", "codex"],
                movingFrom: 0,
                toGap: 3,
                existingOrder: existing
            ) == nil,
            "重复归一化 Provider 必须 fail-closed 返回 nil"
        )

        // 原位相邻缝隙返回 nil (no-op).
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi", "volcengine", "codex"],
                movingFrom: 1,
                toGap: 1,
                existingOrder: existing
            ) == nil,
            "原位前缝隙必须返回 nil"
        )
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi", "volcengine", "codex"],
                movingFrom: 1,
                toGap: 2,
                existingOrder: existing
            ) == nil,
            "原位后缝隙必须返回 nil"
        )

        // 单项与越界返回 nil.
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi"],
                movingFrom: 0,
                toGap: 1,
                existingOrder: existing
            ) == nil,
            "单项必须返回 nil"
        )
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi", "codex"],
                movingFrom: -1,
                toGap: 2,
                existingOrder: existing
            ) == nil,
            "负 sourceIndex 必须返回 nil"
        )
        try expect(
            SubscriptionReorderPolicy.mergedProviderOrder(
                visibleSectionIDs: ["kimi", "codex"],
                movingFrom: 0,
                toGap: 3,
                existingOrder: existing
            ) == nil,
            "越界 gap 必须返回 nil"
        )
    }

    // MARK: 8. 120Hz 弹簧物理内核门控、动效抑制与零空转不变式

    private static func sessionKernelGatesFrameLoopMotionSuppressedAndOutsideCancel() throws {
        let ids = ["kimi", "volcengine", "codex", "claude"]
        let rects = (0..<4).map { idx in
            CGRect(x: 0, y: CGFloat(idx * 60), width: 336, height: 60)
        }
        let listRect = CGRect(x: 0, y: 0, width: 336, height: 240)

        // A. 空闲零空转 + 悬停 pointingHand / 按下 closedHand / >8pt 取消蓄力
        var kernel = SubscriptionReorderSessionKernel(panelVisible: true, motionSuppressed: false)
        try expect(!kernel.shouldRunDisplayLink && !kernel.shouldMountOverlay, "空闲态不得驱动帧循环或挂载子面板")
        kernel.setHovered(itemID: "kimi", sectionCount: 1)
        try expect(kernel.cursorState == .default, "段数 <= 1 悬停不得显示手指光标")
        kernel.setHovered(itemID: "kimi", sectionCount: 4)
        try expect(kernel.cursorState == .pointingHand, "可排序悬停应为 pointingHand")

        try expect(
            kernel.beginArming(
                itemID: "kimi",
                axis: .vertical,
                itemIDs: ids,
                staticRects: rects,
                listRect: listRect,
                pointer: CGPoint(x: 100, y: 30),
                now: 1.0
            ),
            "应进入蓄力态"
        )
        try expect(
            kernel.phase == .arming
                && !kernel.isArmVisuallyActive
                && kernel.armProgress == 0
                && kernel.armingScale == 1.0
                && kernel.cursorState == .pointingHand,
            "按下进入 140ms 点击静默期：不闪顶部蓄力进度条、不缩放且光标保持 pointingHand"
        )
        try expect(kernel.shouldRunDisplayLink && !kernel.shouldMountOverlay, "静默期推进计时但不挂载浮出子面板")

        // 蓄力期内移动 > 8pt 立即取消并停止帧循环
        kernel.updatePointer(CGPoint(x: 112, y: 30), now: 1.05)
        try expect(kernel.phase == .idle && !kernel.shouldRunDisplayLink, "蓄力期移动 >8pt 应取消蓄力并立即停帧")

        // B. 180ms 点击静默期后 0%→100% 蓄力推进至 420ms，进入 55ms 满格微闪停顿，475ms 后浮出 (C283/C295)
        try expect(
            SubscriptionReorderPolicy.longPressDuration == 0.42
                && SubscriptionReorderPolicy.armVisualRevealDelay == 0.18
                && SubscriptionReorderPolicy.quickClickMaxDuration == 0.28
                && SubscriptionReorderPolicy.quickClickMaxMovement == 8.0
                && SubscriptionReorderPolicy.armHoldDuration == 0.055
                && SubscriptionReorderPolicy.armEdgeFadeFraction == 0.12
                && SubscriptionReorderPolicy.slotHorizontalOutset == 10
                && SubscriptionReorderPolicy.slotVerticalInset == 1.5
                && SubscriptionReorderPolicy.tabFirstItemTopOutset == 5
                && SubscriptionReorderPolicy.landedFlashDuration == 0.36
                && SubscriptionReorderPolicy.settleScaleInitialVelocity == -0.58
                && SubscriptionReorderPolicy.floatPositionSpring == SubscriptionReorderSpringParameters(stiffness: 210, damping: 23)
                && SubscriptionReorderPolicy.floatSettleScaleSpring == SubscriptionReorderSpringParameters(stiffness: 230, damping: 19)
                && SubscriptionReorderPolicy.siblingFlipSpring == SubscriptionReorderSpringParameters(stiffness: 220, damping: 24)
                && SubscriptionReorderPolicy.floatElevationSpring == SubscriptionReorderSpringParameters(stiffness: 175, damping: 22),
            "C283/C295 定稿几何、静默宽限与弹簧物理参数必须一致"
        )
        _ = kernel.beginArming(
            itemID: "kimi",
            axis: .vertical,
            itemIDs: ids,
            staticRects: rects,
            listRect: listRect,
            pointer: CGPoint(x: 100, y: 30),
            now: 2.0
        )
        let dragSessionID = kernel.sessionID
        let silentArm = kernel.tick(now: 2.12)
        try expect(
            !silentArm.didLiftOut && kernel.phase == .arming && !kernel.isArmVisuallyActive
                && kernel.armProgress == 0 && kernel.armingScale == 1.0 && kernel.cursorState == .pointingHand
                && kernel.didSessionStayPureArming(sessionID: dragSessionID),
            "120ms 仍在 180ms 点击静默宽限期内，绝不显示蓄力条或抓手光标"
        )
        let midArm = kernel.tick(now: 2.30)
        try expect(
            !midArm.didLiftOut && kernel.phase == .arming && kernel.isArmVisuallyActive
                && !kernel.isArmCompleteHold && kernel.armProgress > 0 && kernel.armProgress < 1
                && kernel.armingScale < 1.0 && kernel.cursorState == .closedHand,
            "300ms 越过静默期后应显示 0→100% 蓄力条、微沉缩放并切为 closedHand"
        )
        let holdTick = kernel.tick(now: 2.42)
        try expect(
            !holdTick.didLiftOut && kernel.phase == .arming && kernel.isArmCompleteHold && kernel.armProgress == 1.0 && !kernel.shouldMountOverlay,
            "420ms 满格时应先进入 55ms 满格确认停顿，尚未浮出"
        )
        let stillHolding = kernel.tick(now: 2.45)
        try expect(
            !stillHolding.didLiftOut && kernel.phase == .arming && kernel.isArmCompleteHold,
            "450ms 仍处于 55ms 满格确认停顿内"
        )
        let lifted = kernel.tick(now: 2.476)
        try expect(
            lifted.didLiftOut && kernel.phase == .dragging && !kernel.isArmCompleteHold && kernel.shouldMountOverlay
                && !kernel.didSessionStayPureArming(sessionID: dragSessionID),
            "420ms + 55ms 满格停顿结束后应浮出并挂载子 NSPanel，同时标记已进入拖拽态"
        )

        // 移到第 3 项下方 (gap 4): 验证插入线展开、端帽等比无畸变与错峰避让
        kernel.updatePointer(CGPoint(x: 100, y: 220), now: 2.50)
        _ = kernel.tick(now: 2.25)
        try expect(kernel.currentGap == 4, "指针在末项中线下应命中 gap 4")
        try expect(kernel.rippleDebugInfo(for: "claude")?.layer == 0, "紧挨 gap 4 的末项 n = 0")
        try expect(kernel.rippleDebugInfo(for: "codex")?.layer == 1, "相隔 1 层 n = 1")
        try expect(kernel.rippleDebugInfo(for: "codex")?.delayMilliseconds == 24, "n = 1 延迟应为 24ms")

        // 推进数帧后检查无畸变端帽几何 (capUniformScale 标量等比，capOffsetFromCenter 随 expandScale 扩展)
        _ = kernel.tick(now: 2.28)
        let line = try expectUnwrap(kernel.insertionLineRenderState, "插入线应已可见")
        try expect(
            line.expandScale > 0 && line.capOffsetFromCenter > 0 && line.capUniformScale >= 0.35 && line.capUniformScale <= 1.0,
            "插入线应从中心展开且端帽等比外滑: \(line)"
        )

        // 面板隐藏必须立即中止、停帧、卸载子面板并恢复光标
        kernel.setPanelVisible(false)
        try expect(
            kernel.phase == .idle
                && !kernel.shouldRunDisplayLink
                && !kernel.shouldMountOverlay
                && kernel.cursorState == .default
                && kernel.itemDisplacements.isEmpty,
            "panelVisible=false 必须立即停帧、卸载子面板、清零位移并恢复默认光标"
        )

        // C. motionSuppressed = true: 跳过 55ms 满格停顿、弹簧过冲、微倾与延迟，但保留完整排序提交能力
        var suppressedKernel = SubscriptionReorderSessionKernel(panelVisible: true, motionSuppressed: true)
        _ = suppressedKernel.beginArming(
            itemID: "kimi",
            axis: .vertical,
            itemIDs: ids,
            staticRects: rects,
            listRect: listRect,
            pointer: CGPoint(x: 100, y: 30),
            now: 10.0
        )
        _ = suppressedKernel.tick(now: 10.42)
        try expect(
            suppressedKernel.phase == .dragging && !suppressedKernel.isArmCompleteHold,
            "motionSuppressed 下满 420ms 应跳过满格停顿直接浮出"
        )
        suppressedKernel.updatePointer(CGPoint(x: 140, y: 170), now: 10.44)
        _ = suppressedKernel.tick(now: 10.45)
        try expect(suppressedKernel.currentGap == 3, "motionSuppressed 下仍可命中新落点")
        try expect(suppressedKernel.floatingCardRenderState?.tiltDegrees == 0, "motionSuppressed 下禁止速度微倾")
        try expect(suppressedKernel.rippleDebugInfo(for: "kimi")?.delayMilliseconds == 0, "motionSuppressed 下避让延迟为 0")
        try expect(
            abs((suppressedKernel.rippleDebugInfo(for: "codex")?.value ?? 0) - (-10.0)) < 1e-6,
            "motionSuppressed 下避让直接落定终值 -10pt 无过冲"
        )

        let committed = suppressedKernel.finishDrag(cancelled: false, now: 10.26) { intent in
            (landedRect: rects[intent.destinationIndex], afterRectsByID: [:])
        }
        try expect(
            committed == SubscriptionReorderCommitIntent(draggedID: "kimi", sourceIndex: 0, gap: 3, destinationIndex: 2),
            "motionSuppressed 下松手仍须正常提交排序: \(String(describing: committed))"
        )
        try expect(
            suppressedKernel.phase == .idle && !suppressedKernel.shouldRunDisplayLink && !suppressedKernel.shouldMountOverlay,
            "motionSuppressed 下松手应一步落定并立即停帧卸载"
        )

        // D. 移出取消区松手绝不提交排序
        var outsideKernel = SubscriptionReorderSessionKernel(panelVisible: true, motionSuppressed: false)
        _ = outsideKernel.beginArming(
            itemID: "kimi",
            axis: .vertical,
            itemIDs: ids,
            staticRects: rects,
            listRect: listRect,
            pointer: CGPoint(x: 100, y: 30),
            now: 20.0,
            longPressDuration: 0
        )
        outsideKernel.updatePointer(CGPoint(x: 700, y: 170), now: 20.02)
        _ = outsideKernel.tick(now: 20.03)
        try expect(outsideKernel.isOutsideCancel && outsideKernel.currentGap == nil, "水平偏离 >260pt 应进入移出取消态")
        let outsideCommit = outsideKernel.finishDrag(cancelled: false, now: 20.05) { _ in
            (landedRect: rects[2], afterRectsByID: [:])
        }
        try expect(outsideCommit == nil, "移出范围松手不得提交重排")
        // 落位尾帧内立刻抓起下一张卡应无感即时收口
        try expect(outsideKernel.phase == .settling, "取消后应进入弹簧飞回落位态")
        try expect(
            outsideKernel.beginArming(
                itemID: "volcengine",
                axis: .vertical,
                itemIDs: ids,
                staticRects: rects,
                listRect: listRect,
                pointer: CGPoint(x: 100, y: 90),
                now: 20.08
            ),
            "落位尾帧内立刻抓起下一张卡必须即时收口并进入新蓄力"
        )
        try expect(outsideKernel.phase == .arming && outsideKernel.draggedID == "volcengine", "应切换为新抓取项")

        // E. 提交落位软着陆 (210/23 位置 + 230/19 微压回弹 + 175/22 海拔渐融 + 着陆微光 ID) vs 取消落位不触发着陆微光 (C283)
        var settleKernel = SubscriptionReorderSessionKernel(panelVisible: true, motionSuppressed: false)
        _ = settleKernel.beginArming(
            itemID: "kimi",
            axis: .vertical,
            itemIDs: ids,
            staticRects: rects,
            listRect: listRect,
            pointer: CGPoint(x: 100, y: 30),
            now: 30.0,
            longPressDuration: 0
        )
        settleKernel.updatePointer(CGPoint(x: 100, y: 170), now: 30.05)
        _ = settleKernel.tick(now: 30.10)
        let settleIntent = settleKernel.finishDrag(cancelled: false, now: 30.12) { intent in
            (landedRect: rects[intent.destinationIndex], afterRectsByID: [:])
        }
        try expect(settleIntent?.draggedID == "kimi" && settleKernel.phase == .settling, "提交后应进入软着陆阶段")
        try expect(
            settleKernel.floatingCardRenderState?.isSettling == true,
            "落位阶段 renderState.isSettling 必须为 true 以驱动描边与阴影渐融"
        )
        var minScaleSeen = 2.0
        var settleTime = 30.12
        var settledLandedID: String? = nil
        var settleFinished = false
        for _ in 0..<200 {
            settleTime += 0.008
            let step = settleKernel.tick(now: settleTime)
            if let s = settleKernel.floatingCardRenderState?.scale {
                minScaleSeen = min(minScaleSeen, s)
            }
            if step.didFinishSettle {
                settleFinished = true
                settledLandedID = step.settledLandedID
                break
            }
        }
        try expect(
            settleFinished && settledLandedID == "kimi" && minScaleSeen < 1.0,
            "提交落位应出现 <1.0 的微压回弹并在收口时返回 settledLandedID=kimi: finished=\(settleFinished) id=\(String(describing: settledLandedID)) minScale=\(minScaleSeen)"
        )

        // 取消落位收口不得返回 settledLandedID
        var cancelSettle = SubscriptionReorderSessionKernel(panelVisible: true, motionSuppressed: false)
        _ = cancelSettle.beginArming(
            itemID: "kimi",
            axis: .vertical,
            itemIDs: ids,
            staticRects: rects,
            listRect: listRect,
            pointer: CGPoint(x: 100, y: 30),
            now: 40.0,
            longPressDuration: 0
        )
        _ = cancelSettle.finishDrag(cancelled: true, now: 40.05)
        var cancelTime = 40.05
        var cancelLandedID: String? = "sentinel"
        for _ in 0..<200 {
            cancelTime += 0.008
            let step = cancelSettle.tick(now: cancelTime)
            if step.didFinishSettle {
                cancelLandedID = step.settledLandedID
                break
            }
        }
        try expect(cancelLandedID == nil, "取消回弹收口不得触发着陆微光: \(String(describing: cancelLandedID))")
    }

    // MARK: 9. 视图层基准矩形与重排后 FLIP 映射 (T54)

    private static func viewLayoutRectsAndFlipMapping() throws {
        // 纵向: 3 项高 60/40/80, 列表高 182 => 项间 1pt 分隔线恰好两条.
        let verticalIDs = ["kimi", "volcengine", "codex"]
        let verticalSizes: [String: CGSize] = [
            "kimi": CGSize(width: 300, height: 60),
            "volcengine": CGSize(width: 280, height: 40),
            "codex": CGSize(width: 300, height: 80),
        ]
        let verticalList = CGRect(x: 14, y: 100, width: 336, height: 182)
        let verticalRects = try expectUnwrap(
            SubscriptionReorderLayout.itemRects(
                itemIDs: verticalIDs,
                sizes: verticalSizes,
                listRect: verticalList,
                axis: .vertical
            ),
            "T54: 纵向基准矩形应按测量尺寸与列表矩形生成"
        )
        try expect(
            verticalRects == [
                CGRect(x: 14, y: 100, width: 336, height: 60),
                CGRect(x: 14, y: 161, width: 336, height: 40),
                CGRect(x: 14, y: 202, width: 336, height: 80),
            ],
            "T54: 纵向矩形应按列表起边与 1pt 分隔线堆叠: \(verticalRects)"
        )

        // 把首项拖到末位 (destinationIndex = 2): 新顺序 codex? 不, 原 [kimi, volcengine, codex] -> [volcengine, codex, kimi].
        let verticalAfter = try expectUnwrap(
            SubscriptionReorderLayout.reorderedRects(
                itemIDs: verticalIDs,
                rects: verticalRects,
                sourceIndex: 0,
                destinationIndex: 2,
                axis: .vertical
            ),
            "T54: 纵向重排目标矩形应可计算"
        )
        try expect(
            verticalAfter.landedRect == CGRect(x: 14, y: 222, width: 336, height: 60)
                && verticalAfter.afterRectsByID["volcengine"] == CGRect(x: 14, y: 100, width: 336, height: 40)
                && verticalAfter.afterRectsByID["codex"] == CGRect(x: 14, y: 141, width: 336, height: 80),
            "T54: 纵向重排后各项目标矩形必须与新布局一致: \(verticalAfter.afterRectsByID)"
        )

        // 横向迷你项: 宽 50/60/50, 高 20/16/20, 列表 174x24 => 间隙 7pt, 垂直居中.
        let horizontalIDs = ["kimi", "codex", "deepseek"]
        let horizontalSizes: [String: CGSize] = [
            "kimi": CGSize(width: 50, height: 20),
            "codex": CGSize(width: 60, height: 16),
            "deepseek": CGSize(width: 50, height: 20),
        ]
        let horizontalList = CGRect(x: 80, y: 12, width: 174, height: 24)
        let horizontalRects = try expectUnwrap(
            SubscriptionReorderLayout.itemRects(
                itemIDs: horizontalIDs,
                sizes: horizontalSizes,
                listRect: horizontalList,
                axis: .horizontal
            ),
            "T54: 横向基准矩形应按测量尺寸与列表矩形生成"
        )
        try expect(
            horizontalRects == [
                CGRect(x: 80, y: 14, width: 50, height: 20),
                CGRect(x: 137, y: 16, width: 60, height: 16),
                CGRect(x: 204, y: 14, width: 50, height: 20),
            ],
            "T54: 横向矩形应按列表起边、间隙与垂直居中堆叠: \(horizontalRects)"
        )
        let horizontalAfter = try expectUnwrap(
            SubscriptionReorderLayout.reorderedRects(
                itemIDs: horizontalIDs,
                rects: horizontalRects,
                sourceIndex: 2,
                destinationIndex: 0,
                axis: .horizontal
            ),
            "T54: 横向重排目标矩形应可计算"
        )
        try expect(
            horizontalAfter.landedRect == CGRect(x: 80, y: 14, width: 50, height: 20)
                && horizontalAfter.afterRectsByID["kimi"] == CGRect(x: 137, y: 14, width: 50, height: 20)
                && horizontalAfter.afterRectsByID["codex"] == CGRect(x: 194, y: 16, width: 60, height: 16),
            "T54: 横向重排后各项目标矩形必须与新布局一致: \(horizontalAfter.afterRectsByID)"
        )

        // fail-closed: 缺尺寸 / 尺寸超出列表 / 重复 ID / 越界与 no-op.
        try expect(
            SubscriptionReorderLayout.itemRects(
                itemIDs: verticalIDs,
                sizes: ["kimi": CGSize(width: 300, height: 60)],
                listRect: verticalList,
                axis: .vertical
            ) == nil,
            "T54: 缺少任一可见项尺寸应 fail-closed"
        )
        try expect(
            SubscriptionReorderLayout.itemRects(
                itemIDs: ["kimi", "codex"],
                sizes: [
                    "kimi": CGSize(width: 200, height: 100),
                    "codex": CGSize(width: 200, height: 100),
                ],
                listRect: CGRect(x: 0, y: 0, width: 336, height: 150),
                axis: .vertical
            ) == nil,
            "T54: 项尺寸之和超过列表主轴长度应 fail-closed"
        )
        try expect(
            SubscriptionReorderLayout.reorderedRects(
                itemIDs: ["kimi", "kimi"],
                rects: [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 0, y: 11, width: 10, height: 10)],
                sourceIndex: 0,
                destinationIndex: 1,
                axis: .vertical
            ) == nil,
            "T54: 重复 ID 应 fail-closed"
        )
        try expect(
            SubscriptionReorderLayout.reorderedRects(
                itemIDs: verticalIDs,
                rects: verticalRects,
                sourceIndex: 1,
                destinationIndex: 1,
                axis: .vertical
            ) == nil,
            "T54: 原地下标重排应为 nil"
        )
    }

    // MARK: 10. C295 纵向级联顶层卡片重排与双层手势防冲突

    private static func dashboardCardReorderAndDualLayerGating() throws {
        // 1. 全量 3 张顶卡重排
        let usageToBottom = SubscriptionReorderPolicy.reorderedCardOrder(
            visibleCardIDs: [.usage, .subscription, .hourly],
            movingFrom: 0,
            toGap: 3,
            existingOrder: [.usage, .subscription, .hourly]
        )
        try expect(
            usageToBottom == [.subscription, .hourly, .usage],
            "C295: Token 拖到最底应为 [subscription, hourly, usage], got \(String(describing: usageToBottom))"
        )
        let hourlyToTop = SubscriptionReorderPolicy.reorderedCardOrder(
            visibleCardIDs: [.usage, .subscription, .hourly],
            movingFrom: 2,
            toGap: 0,
            existingOrder: [.usage, .subscription, .hourly]
        )
        try expect(
            hourlyToTop == [.hourly, .usage, .subscription],
            "C295: Agent 拖到最顶应为 [hourly, usage, subscription], got \(String(describing: hourlyToTop))"
        )

        // 2. 部分可见卡片重排必须保留隐藏卡原槽位
        let preserveHidden = SubscriptionReorderPolicy.reorderedCardOrder(
            visibleCardIDs: [.usage, .hourly],
            movingFrom: 1,
            toGap: 0,
            existingOrder: [.usage, .subscription, .hourly]
        )
        try expect(
            preserveHidden == [.hourly, .subscription, .usage],
            "C295: 隐藏的 subscription 卡必须保留在原位 (index 1), got \(String(describing: preserveHidden))"
        )

        // 3. fail-closed: 原位缝隙、重复可见卡、单项、越界均返回 nil
        try expect(
            SubscriptionReorderPolicy.reorderedCardOrder(
                visibleCardIDs: [.usage, .subscription, .hourly],
                movingFrom: 1,
                toGap: 1,
                existingOrder: [.usage, .subscription, .hourly]
            ) == nil,
            "C295: 原位前缝隙必须返回 nil"
        )
        try expect(
            SubscriptionReorderPolicy.reorderedCardOrder(
                visibleCardIDs: [.usage, .usage],
                movingFrom: 0,
                toGap: 2,
                existingOrder: [.usage, .subscription, .hourly]
            ) == nil,
            "C295: 重复可见卡必须 fail-closed 返回 nil"
        )
        try expect(
            SubscriptionReorderPolicy.reorderedCardOrder(
                visibleCardIDs: [.usage],
                movingFrom: 0,
                toGap: 1,
                existingOrder: [.usage, .subscription, .hourly]
            ) == nil,
            "C295: 单张可见卡必须返回 nil"
        )

        // 4. 双层手势隔离门控
        try expect(
            !SubscriptionReorderPolicy.shouldAllowInnerSubscriptionReorder(
                isCollapsed: true,
                showsHeader: true
            ),
            "C295: 纵向级联订阅卡收起态必须禁止内层服务排序"
        )
        try expect(
            SubscriptionReorderPolicy.shouldAllowInnerSubscriptionReorder(
                isCollapsed: false,
                showsHeader: true
            ),
            "C295: 纵向级联订阅卡展开态应允许内层服务排序"
        )
        try expect(
            SubscriptionReorderPolicy.shouldAllowInnerSubscriptionReorder(
                isCollapsed: true,
                showsHeader: false
            ),
            "C295: Tab 模式 (无卡头) 应允许内层服务排序"
        )
        try expect(
            !SubscriptionReorderPolicy.shouldAllowInnerSubscriptionReorder(
                isCollapsed: false,
                showsHeader: true,
                isOuterReorderActive: true
            ),
            "C295: 外层顶卡拖动期间必须互锁禁用内层排序"
        )

        // 5. 顶卡长按触发区: 仅标题行或收起态整卡可触发
        try expect(
            SubscriptionReorderPolicy.shouldStartDashboardCardReorder(inHeader: true, isCollapsed: false),
            "C295: 展开态标题行必须允许触发顶卡长按排序"
        )
        try expect(
            SubscriptionReorderPolicy.shouldStartDashboardCardReorder(inHeader: false, isCollapsed: true),
            "C295: 收起态正文任意位置必须允许触发顶卡长按排序"
        )
        try expect(
            SubscriptionReorderPolicy.shouldStartDashboardCardReorder(inHeader: true, isCollapsed: true),
            "C295: 收起态标题行必须允许触发顶卡长按排序"
        )
        try expect(
            !SubscriptionReorderPolicy.shouldStartDashboardCardReorder(inHeader: false, isCollapsed: false),
            "C295: 展开态正文区不得触发顶卡长按排序，须交还给卡内交互"
        )

        // 6. 短点展开/收起门槛与长按蓄力中止隔离（280ms / 8pt）及 LIFO 监视器会话竞态免疫
        let p0 = CGPoint(x: 100, y: 100)
        try expect(
            SubscriptionReorderPolicy.isQuickClick(
                elapsed: 0.22, start: p0, end: CGPoint(x: 104, y: 106)
            ),
            "C295: 220ms 且位移 7.2pt 应判为有效短点"
        )
        try expect(
            !SubscriptionReorderPolicy.isQuickClick(
                elapsed: 0.28, start: p0, end: p0
            ),
            "C295: 达到 280ms 中途取消蓄力不得误判为短点"
        )
        try expect(
            !SubscriptionReorderPolicy.isQuickClick(
                elapsed: 0.34, start: p0, end: p0
            ),
            "C295: 340ms 蓄力中途松手不得误触发展开/收起"
        )
        try expect(
            !SubscriptionReorderPolicy.isQuickClick(
                elapsed: 0.10, start: p0, end: CGPoint(x: 109, y: 100)
            ),
            "C295: 位移超过 8pt 不得判为短点"
        )
        try expect(
            !SubscriptionReorderPolicy.isQuickClick(
                elapsed: 0.10, start: p0, end: p0, didEnterDrag: true
            ),
            "C295: 已进入拖拽态绝不得判为短点"
        )
        try expect(
            !SubscriptionReorderPolicy.isQuickClick(
                elapsed: 0.10, start: p0, end: p0, didExceedMovement: true
            ),
            "C295: 拖拽中途超距移出再拖回原点绝不得判为短点"
        )

        // 6b. 模拟 AppKit LIFO 监视器顺序：engine.localPointerMonitor 先执行 finishDrag(cancelled: false)
        // 把 phase 归回 .idle，随后 Coordinator 读取 didSessionStayPureArming(sessionID:) 必须仍为 true
        var clickKernel = SubscriptionReorderSessionKernel(panelVisible: true, motionSuppressed: false)
        let cardRects = [
            CGRect(x: 8, y: 8, width: 364, height: 110),
            CGRect(x: 8, y: 126, width: 364, height: 150),
        ]
        let stackRect = CGRect(x: 8, y: 8, width: 364, height: 268)
        _ = clickKernel.beginArming(
            itemID: "usage",
            axis: .vertical,
            itemIDs: ["usage", "subscription"],
            staticRects: cardRects,
            listRect: stackRect,
            pointer: CGPoint(x: 100, y: 50),
            now: 10.0
        )
        let pureClickSession = clickKernel.sessionID
        _ = clickKernel.finishDrag(cancelled: false, now: 10.12)
        try expect(
            clickKernel.phase == .idle && clickKernel.didSessionStayPureArming(sessionID: pureClickSession),
            "C295: 蓄力期正常抬手经 LIFO 先收口为 .idle 后，didSessionStayPureArming 仍须返回 true 保障短点必触发"
        )
        // 6c. 蓄力期移动超距取消 -> didSessionStayPureArming 必须为 false
        _ = clickKernel.beginArming(
            itemID: "usage",
            axis: .vertical,
            itemIDs: ["usage", "subscription"],
            staticRects: cardRects,
            listRect: stackRect,
            pointer: CGPoint(x: 100, y: 50),
            now: 11.0
        )
        let movedSession = clickKernel.sessionID
        try expect(!clickKernel.didSessionStayPureArming(sessionID: pureClickSession), "旧会话号不得命中新会话")
        clickKernel.updatePointer(CGPoint(x: 120, y: 50), now: 11.05)
        try expect(
            clickKernel.phase == .idle && !clickKernel.didSessionStayPureArming(sessionID: movedSession),
            "C295: 蓄力期移动超距取消后 didSessionStayPureArming 必须返回 false"
        )
        // 6d. 蓄力期 Esc 强制取消 (cancelled: true) -> didSessionStayPureArming 必须为 false
        _ = clickKernel.beginArming(
            itemID: "usage",
            axis: .vertical,
            itemIDs: ["usage", "subscription"],
            staticRects: cardRects,
            listRect: stackRect,
            pointer: CGPoint(x: 100, y: 50),
            now: 12.0
        )
        let escSession = clickKernel.sessionID
        _ = clickKernel.finishDrag(cancelled: true, now: 12.05)
        try expect(
            clickKernel.phase == .idle && !clickKernel.didSessionStayPureArming(sessionID: escSession),
            "C295: Esc 强制取消蓄力后 didSessionStayPureArming 必须返回 false"
        )

        // 7. 顶卡鼠标按下行为裁决表
        try expect(
            SubscriptionReorderPolicy.stackPointerAction(
                inHeader: false, isCollapsed: true, canReorderOuter: true, isExcludedControl: false
            ) == .armOuterDragAndQuickToggle,
            "C295: 多卡收起态非控件正文应同时支持外层长按拖拽与短点展开"
        )
        try expect(
            SubscriptionReorderPolicy.stackPointerAction(
                inHeader: true, isCollapsed: false, canReorderOuter: true, isExcludedControl: false
            ) == .armOuterDragAndQuickToggle,
            "C295: 多卡展开态标题行应支持外层长按拖拽与短点收起"
        )
        try expect(
            SubscriptionReorderPolicy.stackPointerAction(
                inHeader: false, isCollapsed: false, canReorderOuter: true, isExcludedControl: false
            ) == .observeQuickToggleOnly,
            "C295: 展开态非控件正文区应仅旁路观察短点收缩，不吞事件不触发外层拖拽"
        )
        try expect(
            SubscriptionReorderPolicy.stackPointerAction(
                inHeader: false, isCollapsed: false, canReorderOuter: true, isExcludedControl: true
            ) == .passThrough,
            "C295: 命中卡内按钮或展开态订阅内层拖拽列表时外层必须完全放行"
        )
        try expect(
            SubscriptionReorderPolicy.stackPointerAction(
                inHeader: true, isCollapsed: true, canReorderOuter: false, isExcludedControl: false
            ) == .passThrough,
            "C295: 单卡场景标题行放行给 CollapsibleCardHeader 原生按钮防双触发"
        )
        try expect(
            SubscriptionReorderPolicy.stackPointerAction(
                inHeader: false, isCollapsed: true, canReorderOuter: false, isExcludedControl: false
            ) == .observeQuickToggleOnly,
            "C295: 单卡场景正文区仍应支持短点展开/收起"
        )
    }

    private static func expectUnwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(description: message) }
        return value
    }
}
