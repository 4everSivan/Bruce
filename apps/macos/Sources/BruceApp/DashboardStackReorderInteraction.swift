import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 顶层卡片几何登记

/// 在共用登记之上补充各卡标题行高度, 用于界定展开态卡片可拖的标题行区域 (design/03 规则 34 · C295).
@MainActor
final class DashboardStackReorderGeometryRegistry: ReorderGeometryRegistry {
    private var headerHeights: [String: CGFloat] = [:]

    /// 卡片顶部内边距与标题行下方轻度触控余量，保证标题行整条区域手感自然.
    private static let cardTopPadding: CGFloat = 11
    private static let defaultHeaderHeight: CGFloat = 20
    private static let headerLowerSlack: CGFloat = 4

    func updateHeaderHeight(_ height: CGFloat, for cardID: DashboardCardID) {
        guard height > 0 else { return }
        headerHeights[cardID.rawValue] = height
    }

    /// 由未经位移变换的卡片基准矩形与标题行自然高度推导标题行命中带.
    func headerBandRect(for itemID: String, in cardRect: CGRect) -> CGRect {
        let headerH = headerHeights[itemID] ?? Self.defaultHeaderHeight
        let bandHeight = min(
            cardRect.height,
            Self.cardTopPadding + headerH + Self.headerLowerSlack
        )
        return CGRect(
            x: cardRect.minX,
            y: cardRect.minY,
            width: cardRect.width,
            height: bandHeight
        )
    }
}

// MARK: - 标题行测量与控件排除环境

private struct DashboardStackReorderRegistryKey: EnvironmentKey {
    static let defaultValue: DashboardStackReorderGeometryRegistry? = nil
}

extension EnvironmentValues {
    /// 由纵向级联卡栈根视图注入; Tab 模式/浮出副本为 nil 时相关修饰器自动降级为 no-op.
    var dashboardStackReorderRegistry: DashboardStackReorderGeometryRegistry? {
        get { self[DashboardStackReorderRegistryKey.self] }
        set { self[DashboardStackReorderRegistryKey.self] = newValue }
    }
}

private struct DashboardStackReorderHeaderModifier: ViewModifier {
    let cardID: DashboardCardID?
    @Environment(\.dashboardStackReorderRegistry) private var registry

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
            guard let cardID else { return }
            registry?.updateHeaderHeight(height, for: cardID)
        }
    }
}

extension View {
    /// 上报顶层卡片标题行自然高度，供纵向级联长按排序界定标题行拖拽与短点收放区域 (C295).
    func dashboardStackReorderHeader(cardID: DashboardCardID?) -> some View {
        modifier(DashboardStackReorderHeaderModifier(cardID: cardID))
    }

    /// 标记卡片内的独立操作控件或内层托管区，点击时交还控件不触发外层拖拽 (`expansion` 默认外扩 2pt，托管区传 0 避免边界缝隙).
    func dashboardStackReorderExcludeControl(isActive: Bool = true, expansion: CGFloat = 2) -> some View {
        modifier(ReorderExcludedControlModifier(
            \.dashboardStackReorderRegistry, isActive: isActive, expansion: expansion
        ))
    }
}

// MARK: - 顶层卡片的排序规则

/// 纵向级联顶层卡片的长按浮出排序 (design/03 规则 34 · C295):
/// - 标题行与收起态整卡可拖，短点切换展开/收起；
/// - 展开态正文放行给卡内交互，只旁路观察短点以收起卡片；
/// - 具体裁决见 `SubscriptionReorderPolicy.stackPointerAction`。
struct DashboardStackReorderRules: ReorderRules {
    var panelVisible: Bool
    var visibleCardIDs: [DashboardCardID]
    var collapsedCards: Set<DashboardCardID>
    var existingOrder: [DashboardCardID]
    var theme: ResolvedTheme
    var colorScheme: ColorScheme?
    var hostWindow: NSWindow?
    var onReorder: ([DashboardCardID]) -> Void
    var onHeaderQuickClick: (DashboardCardID) -> Void
    var content: (DashboardCardID) -> AnyView

    var itemIDs: [String] { visibleCardIDs.map(\.rawValue) }
    var floatingHorizontalPadding: CGFloat { 0 }
    var acceptsQuickClick: Bool { true }

    func press(
        at point: CGPoint, in registry: DashboardStackReorderGeometryRegistry
    ) -> ReorderPress? {
        guard registry.isPointVisibleInViewport(point),
              let layout = registry.itemLayout(itemIDs: itemIDs),
              let index = layout.rects.firstIndex(where: { $0.contains(point) })
        else { return nil }
        let cardID = visibleCardIDs[index]
        let header = registry.headerBandRect(for: cardID.rawValue, in: layout.rects[index])
        let decision = SubscriptionReorderPolicy.stackPointerAction(
            inHeader: header.contains(point),
            isCollapsed: collapsedCards.contains(cardID),
            canReorderOuter: SubscriptionReorderPolicy.canReorder(sectionCount: visibleCardIDs.count),
            isExcludedControl: registry.containsControl(at: point)
        )
        let action: ReorderPress.Action = switch decision {
        case .armOuterDragAndQuickToggle: .arm(observesClick: true)
        case .observeQuickToggleOnly: .observeClick
        case .passThrough: .passThrough
        }
        return ReorderPress(
            itemID: cardID.rawValue, action: action, rects: layout.rects, listRect: layout.listRect
        )
    }

    func quickClick(_ itemID: String) {
        DashboardCardID(rawValue: itemID).map(onHeaderQuickClick)
    }

    func reorder(_ itemIDs: [String], by intent: SubscriptionReorderCommitIntent) -> (() -> Void)? {
        SubscriptionReorderPolicy.reorderedCardOrder(
            visibleCardIDs: itemIDs.compactMap(DashboardCardID.init(rawValue:)),
            movingFrom: intent.sourceIndex,
            toGap: intent.gap,
            existingOrder: existingOrder
        ).map { merged in { onReorder(merged) } }
    }

    func floatingContent(for itemID: String) -> AnyView {
        DashboardCardID(rawValue: itemID).map(content) ?? AnyView(EmptyView())
    }
}
