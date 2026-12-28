import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 交互控件排除环境

private struct SubscriptionReorderRegistryKey: EnvironmentKey {
    static let defaultValue: ReorderGeometryRegistry? = nil
}

extension EnvironmentValues {
    /// 由订阅卡根视图注入。
    var subscriptionReorderRegistry: ReorderGeometryRegistry? {
        get { self[SubscriptionReorderRegistryKey.self] }
        set { self[SubscriptionReorderRegistryKey.self] = newValue }
    }
}

extension View {
    /// 标记一个卡内独立交互控件 (按钮 / 可点击量条), 长按排序手势命中该区域时交还常规交互.
    func subscriptionReorderExcludeControl(isActive: Bool = true) -> some View {
        modifier(ReorderExcludedControlModifier(\.subscriptionReorderRegistry, isActive: isActive))
    }
}

// MARK: - 订阅段落的排序规则

/// 订阅卡展开态纵向列表的长按浮出排序 (design/03 规则 34 · T54): 整段都可拖,
/// 落位后与完整服务顺序合并。
struct SubscriptionReorderRules: ReorderRules {
    var panelVisible: Bool
    var itemIDs: [String]
    var existingOrder: [SubscriptionProviderID]
    var theme: ResolvedTheme
    var colorScheme: ColorScheme?
    var hostWindow: NSWindow?
    var onReorder: ([SubscriptionProviderID]) -> Void
    /// C295: 纵向级联展开态短点收缩订阅卡; 单卡模式不收缩.
    var acceptsQuickClick: Bool
    var onQuickClick: () -> Void
    var content: (String) -> AnyView

    var floatingHorizontalPadding: CGFloat { SubscriptionReorderPolicy.slotHorizontalOutset }

    func press(at point: CGPoint, in registry: ReorderGeometryRegistry) -> ReorderPress? {
        let outset = SubscriptionReorderPolicy.slotHorizontalOutset
        guard SubscriptionReorderPolicy.canReorder(sectionCount: itemIDs.count),
              registry.isPointVisibleInViewport(point, horizontalOutset: outset),
              !registry.containsControl(at: point),
              let layout = registry.itemLayout(itemIDs: itemIDs),
              let index = layout.rects.firstIndex(where: {
                  $0.insetBy(dx: -outset, dy: 0).contains(point)
              })
        else { return nil }
        return ReorderPress(
            itemID: itemIDs[index],
            action: .arm(observesClick: acceptsQuickClick),
            rects: layout.rects,
            listRect: layout.listRect
        )
    }

    func quickClick(_ itemID: String) {
        onQuickClick()
    }

    func reorder(_ itemIDs: [String], by intent: SubscriptionReorderCommitIntent) -> (() -> Void)? {
        SubscriptionReorderPolicy.mergedProviderOrder(
            visibleSectionIDs: itemIDs,
            movingFrom: intent.sourceIndex,
            toGap: intent.gap,
            existingOrder: existingOrder
        ).map { merged in { onReorder(merged) } }
    }

    func floatingContent(for itemID: String) -> AnyView {
        content(itemID)
    }
}
