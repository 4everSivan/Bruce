import CoreGraphics
import Foundation

// MARK: - SubscriptionReorderLayout

/// 订阅卡片拖拽排序的视图层纯几何辅助 (design/03 规则 34 · T54).
///
/// 将各可见项测量到的尺寸与列表容器矩形换算为冻结基准矩形 (纵向/横向共用),
/// 并在松手提交时推算重排后的目标矩形, 供 120Hz 内核执行浮出卡片落位与兄弟卡片 FLIP.
/// 保持零 AppKit / SwiftUI 依赖, 可由 `PanelViewModelHarness` 表驱动锁定.
package enum SubscriptionReorderLayout: Sendable {
    /// 允许的测量误差 (pt): 项尺寸累加与列表主轴长度间的亚像素舍入.
    private static let measurementTolerance: CGFloat = 0.5

    // MARK: 基准矩形

    /// 按主轴顺序把各可见项的测量尺寸排入列表容器, 返回与 `itemIDs` 一一对应的基准矩形.
    ///
    /// - 纵向: 每项宽取列表宽度, 高取测量尺寸, 自列表顶边按项间间隙向下堆叠.
    /// - 横向: 每项高取测量尺寸并沿列表垂直中线居中, 宽取测量尺寸, 自列表左边按项间间隙向右堆叠.
    /// - 项间间隙 = (列表主轴长度 - 各项主轴尺寸之和) / (项数 - 1), 兼容 1pt 分隔线与 HStack spacing.
    /// - Returns: 任一尺寸缺失/非正、列表矩形为空、ID 重复或尺寸之和超出列表时返回 `nil` (fail-closed).
    package static func itemRects(
        itemIDs: [String],
        sizes: [String: CGSize],
        listRect: CGRect,
        axis: SubscriptionReorderAxis
    ) -> [CGRect]? {
        guard !itemIDs.isEmpty,
              listRect.width > 0,
              listRect.height > 0,
              Set(itemIDs).count == itemIDs.count else {
            return nil
        }
        let itemSizes = itemIDs.compactMap { sizes[$0] }
        guard itemSizes.count == itemIDs.count,
              itemSizes.allSatisfy({ $0.width > 0 && $0.height > 0 }) else {
            return nil
        }

        switch axis {
        case .vertical:
            let heights = itemSizes.map(\.height)
            let totalHeight = heights.reduce(0, +)
            guard totalHeight <= listRect.height + measurementTolerance else { return nil }
            let gap = itemGap(count: itemIDs.count, span: listRect.height, itemExtents: heights)
            var y = listRect.minY
            var rects: [CGRect] = []
            rects.reserveCapacity(itemIDs.count)
            for (index, height) in heights.enumerated() {
                rects.append(CGRect(
                    x: listRect.minX,
                    y: y,
                    width: listRect.width,
                    height: height
                ))
                if index < heights.count - 1 { y += height + gap }
            }
            return rects

        case .horizontal:
            let widths = itemSizes.map(\.width)
            let totalWidth = widths.reduce(0, +)
            guard totalWidth <= listRect.width + measurementTolerance else { return nil }
            let gap = itemGap(count: itemIDs.count, span: listRect.width, itemExtents: widths)
            var x = listRect.minX
            var rects: [CGRect] = []
            rects.reserveCapacity(itemIDs.count)
            for (index, size) in itemSizes.enumerated() {
                rects.append(CGRect(
                    x: x,
                    y: listRect.minY + (listRect.height - size.height) / 2,
                    width: size.width,
                    height: size.height
                ))
                if index < itemSizes.count - 1 { x += size.width + gap }
            }
            return rects
        }
    }

    // MARK: 重排后的落位矩形

    /// 计算把 `sourceIndex` 项移到 `destinationIndex` 后每一项的目标矩形.
    ///
    /// 松手提交时数据层同步重排, 视图按新顺序布局; 内核以本函数返回的目标矩形为基准,
    /// 为兄弟项计算 FLIP 初始位移 (含避让偏移的旧视觉坐标 - 新布局坐标) 并让浮出卡片飞向 `landedRect`.
    ///
    /// - Returns: 合法移动时返回 `(landedRect, afterRectsByID)`; 段数 `≤ 1`、下标越界、
    ///   重复 ID 或矩形数量不匹配时返回 `nil`.
    package static func reorderedRects(
        itemIDs: [String],
        rects: [CGRect],
        sourceIndex: Int,
        destinationIndex: Int,
        axis: SubscriptionReorderAxis
    ) -> (landedRect: CGRect, afterRectsByID: [String: CGRect])? {
        let count = itemIDs.count
        guard SubscriptionReorderPolicy.canReorder(sectionCount: count),
              rects.count == count,
              Set(itemIDs).count == count,
              sourceIndex >= 0,
              sourceIndex < count,
              destinationIndex >= 0,
              destinationIndex < count,
              destinationIndex != sourceIndex else {
            return nil
        }

        var reorderedIDs = itemIDs
        let movedID = reorderedIDs.remove(at: sourceIndex)
        reorderedIDs.insert(movedID, at: destinationIndex)

        var originalByID: [String: CGRect] = [:]
        for (id, rect) in zip(itemIDs, rects) {
            originalByID[id] = rect
        }

        let gap: CGFloat
        let cursorStart: CGFloat
        switch axis {
        case .vertical:
            let heights = rects.map(\.height)
            let first = rects[0]
            let last = rects[count - 1]
            gap = itemGap(count: count, span: last.maxY - first.minY, itemExtents: heights)
            cursorStart = first.minY
        case .horizontal:
            let widths = rects.map(\.width)
            let first = rects[0]
            let last = rects[count - 1]
            gap = itemGap(count: count, span: last.maxX - first.minX, itemExtents: widths)
            cursorStart = first.minX
        }

        var cursor = cursorStart
        var afterByID: [String: CGRect] = [:]
        afterByID.reserveCapacity(count)
        for (index, id) in reorderedIDs.enumerated() {
            guard let original = originalByID[id] else { return nil }
            let next: CGRect
            switch axis {
            case .vertical:
                next = CGRect(
                    x: original.minX,
                    y: cursor,
                    width: original.width,
                    height: original.height
                )
                if index < count - 1 { cursor += original.height + gap }
            case .horizontal:
                next = CGRect(
                    x: cursor,
                    y: original.minY,
                    width: original.width,
                    height: original.height
                )
                if index < count - 1 { cursor += original.width + gap }
            }
            afterByID[id] = next
        }
        guard let landed = afterByID[movedID] else { return nil }
        return (landedRect: landed, afterRectsByID: afterByID)
    }

    // MARK: 内部

    /// 项间间隙: `(span - 各项尺寸之和) / (项数 - 1)`, 负值收敛为 0.
    private static func itemGap(
        count: Int,
        span: CGFloat,
        itemExtents: [CGFloat]
    ) -> CGFloat {
        guard count > 1 else { return 0 }
        let total = itemExtents.reduce(0, +)
        return max(0, (span - total) / CGFloat(count - 1))
    }
}
