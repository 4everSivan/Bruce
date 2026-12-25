import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - Tab 2: Coding Plan 矩阵 (T59, design/18 R7.3)

private enum CodingPlanScopeFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case integrated = "已接入"
    case domestic = "国内"
    case overseas = "国外"

    var id: String { rawValue }
}

/// 供应商 Coding Plan 矩阵：
/// - 仅保留 全部 / 已接入 / 国内 / 国外 四分类（无「其他」，无「订阅服务 ›」跳转入口）；
/// - 1 厂商 1 行，分为「已计入」与「未计入」两段；
/// - 方案 1 极简取消计费（零常驻控件）：再点高亮档位 OR 悬停行末浮现 `×`，不改动订阅服务监控开关。
struct CodingPlanMatrixView: View {
    @EnvironmentObject private var billingStore: MonthlyBillingStore
    @EnvironmentObject private var pricingSync: PricingCatalogSyncService
    @Environment(\.motionSuppressed) private var motionSuppressed

    let onEditVendorDetail: (ResolvedCodingPlanRow) -> Void

    @State private var scope: CodingPlanScopeFilter = .all

    private var currency: BillingDisplayCurrency { billingStore.displayCurrency }
    private var fx: Double { billingStore.fxUsdCny }

    private var allRows: [ResolvedCodingPlanRow] { billingStore.resolvedPlans }

    private var scopedRows: [ResolvedCodingPlanRow] {
        switch scope {
        case .all:
            return allRows
        case .integrated:
            return allRows.filter { $0.vendor.isIntegrated }
        case .domestic:
            return allRows.filter { $0.vendor.region == .domestic }
        case .overseas:
            return allRows.filter { $0.vendor.region == .overseas }
        }
    }

    private var includedRows: [ResolvedCodingPlanRow] { scopedRows.filter(\.included) }
    private var excludedRows: [ResolvedCodingPlanRow] { scopedRows.filter { !$0.included } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar
            matrixCard
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 顶栏筛选与动态合计

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(CodingPlanScopeFilter.allCases) { item in
                    let selected = scope == item
                    Button {
                        withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.16)) {
                            scope = item
                        }
                    } label: {
                        Text("\(item.rawValue) (\(count(for: item)))")
                            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? SettingsDemoTokens.accent : SettingsDemoTokens.text2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(
                                selected ? SettingsDemoTokens.accent.opacity(0.12) : SettingsDemoTokens.surface,
                                in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .strokeBorder(
                                        selected ? SettingsDemoTokens.accent.opacity(0.35) : SettingsDemoTokens.separator,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                Button {
                    let next: CodingPlanCycleView = billingStore.codingPlanCycleView == .monthly ? .annual : .monthly
                    withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.18)) {
                        billingStore.setCodingPlanCycleView(next)
                    }
                } label: {
                    Text(billingStore.codingPlanCycleView == .monthly ? "月付" : "年付折月")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(SettingsDemoTokens.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    let totalCny = billingStore.totalIncludedCodingPlanCny
                    Text(BillingPresentationPolicy.formatMoney(cny: totalCny, currency: currency, fxUsdCny: fx, decimals: 2))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .contentTransition(motionSuppressed ? .identity : .numericText(value: totalCny))
                    Text("/月")
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsDemoTokens.text3)
                }
            }
        }
    }

    // MARK: - 主矩阵卡片（固定列头 + 内滚分组）

    private var matrixCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("厂商")
                    .frame(width: 142, alignment: .leading)
                Text("档位")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("月费")
                    .frame(width: 94, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(SettingsDemoTokens.text3)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(SettingsDemoTokens.surfaceSoft)
            .overlay(alignment: .bottom) {
                SettingsDemoTokens.separator.frame(height: 1)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    if !includedRows.isEmpty {
                        sectionHeader("已计入（\(includedRows.count)）")
                        ForEach(Array(includedRows.enumerated()), id: \.element.id) { idx, row in
                            CodingPlanVendorRowView(
                                row: row,
                                cycleView: billingStore.codingPlanCycleView,
                                displayCurrency: currency,
                                fxUsdCny: fx,
                                divided: idx > 0,
                                onSelectTier: { tierId in
                                    Task {
                                        await billingStore.toggleOrSelectTier(
                                            vendorId: row.vendor.id,
                                            tierId: tierId
                                        )
                                    }
                                },
                                onEditDetail: { onEditVendorDetail(row) },
                                onCancelBilling: {
                                    Task {
                                        await billingStore.cancelVendorBilling(vendorId: row.vendor.id)
                                    }
                                }
                            )
                        }
                    }

                    if !excludedRows.isEmpty {
                        sectionHeader("未计入（\(excludedRows.count)）", topDivider: !includedRows.isEmpty)
                        ForEach(Array(excludedRows.enumerated()), id: \.element.id) { idx, row in
                            CodingPlanVendorRowView(
                                row: row,
                                cycleView: billingStore.codingPlanCycleView,
                                displayCurrency: currency,
                                fxUsdCny: fx,
                                divided: idx > 0,
                                onSelectTier: { tierId in
                                    Task {
                                        await billingStore.toggleOrSelectTier(
                                            vendorId: row.vendor.id,
                                            tierId: tierId
                                        )
                                    }
                                },
                                onEditDetail: { onEditVendorDetail(row) },
                                onCancelBilling: {}
                            )
                        }
                    }
                }
            }
        }
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private func sectionHeader(_ title: String, topDivider: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text3)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(SettingsDemoTokens.surfaceSoft.opacity(0.65))
        .overlay(alignment: .top) {
            if topDivider {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
        .overlay(alignment: .bottom) {
            SettingsDemoTokens.separator.frame(height: 1)
        }
    }

    // MARK: - 底栏：GitHub 同步版本 + Claude 第三方声明

    private var footerBar: some View {
        HStack {
            HStack(spacing: 10) {
                Text("GitHub · \(pricingSync.codingPlansUpdatedAt)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text3)
                Button(pricingSync.stage == .syncing ? "同步中…" : "同步") {
                    pricingSync.syncNow()
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.accent)
                .buttonStyle(.plain)
                .disabled(pricingSync.stage == .syncing)
            }

            Spacer()

            Text("Claude 价目采自第三方")
                .font(.system(size: 11))
                .foregroundStyle(SettingsDemoTokens.text3)
        }
    }

    private func count(for filter: CodingPlanScopeFilter) -> Int {
        switch filter {
        case .all: return allRows.count
        case .integrated: return allRows.filter { $0.vendor.isIntegrated }.count
        case .domestic: return allRows.filter { $0.vendor.region == .domestic }.count
        case .overseas: return allRows.filter { $0.vendor.region == .overseas }.count
        }
    }
}

// MARK: - 单行厂商（方案 1 悬停浮现 × 与再点已选档位淡红提示）

private struct CodingPlanVendorRowView: View {
    let row: ResolvedCodingPlanRow
    let cycleView: CodingPlanCycleView
    let displayCurrency: BillingDisplayCurrency
    let fxUsdCny: Double
    let divided: Bool
    let onSelectTier: (String) -> Void
    let onEditDetail: () -> Void
    let onCancelBilling: () -> Void

    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var isRowHovered = false
    @State private var hoveredTierId: String?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // 18pt 无框官方矢量品牌徽章 + 厂商名
            HStack(spacing: 9) {
                ModelPricingBrandIcon(
                    iconID: row.vendor.brandIconId,
                    vendorID: row.vendor.id,
                    displayName: row.vendor.displayName,
                    fallbackLightHex: row.vendor.brandColor.light,
                    fallbackDarkHex: row.vendor.brandColor.dark,
                    size: 18
                )
                Text(row.vendor.displayName)
                    .font(.system(size: 12.5, weight: row.included ? .semibold : .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
            }
            .frame(width: 142, alignment: .leading)

            // 档位胶囊组
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(row.vendor.tiers) { tier in
                        tierPill(tier)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 方案 1 价格与悬停浮现 ×（静止态零常驻控件）
            HStack(spacing: 4) {
                if row.included {
                    Button(action: onEditDetail) {
                        HStack(spacing: 4) {
                            if row.billingCycle == .custom {
                                Circle()
                                    .fill(SettingsDemoTokens.warn)
                                    .frame(width: 5, height: 5)
                            }
                            if row.accountCount > 1 && row.billingCycle != .custom {
                                Text("×\(row.accountCount)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(SettingsDemoTokens.text2)
                            }
                            Text(BillingPresentationPolicy.formatMoney(cny: row.totalPriceCny, currency: displayCurrency, fxUsdCny: fxUsdCny, decimals: 0))
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(isRowHovered ? SettingsDemoTokens.surfaceHover : Color.clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("点击调整月付、年付折月、账号份数或优惠实付")

                    if isRowHovered {
                        Button(action: onCancelBilling) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(SettingsDemoTokens.text2)
                                .frame(width: 20, height: 20)
                                .background(SettingsDemoTokens.surfaceHover, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("取消计入月度账单（不影响订阅服务监控）")
                        .transition(motionSuppressed ? .identity : .opacity.combined(with: .scale(scale: 0.85)))
                    }
                } else {
                    Text("—")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text3)
                }
            }
            .frame(width: 94, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .opacity(row.included ? 1.0 : (isRowHovered ? 0.96 : 0.72))
        .background(isRowHovered ? SettingsDemoTokens.surfaceHover.opacity(0.42) : Color.clear)
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.14)) {
                isRowHovered = inside
            }
        }
        .overlay(alignment: .top) {
            if divided {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
    }

    private func tierPill(_ tier: CodingPlanTier) -> some View {
        let isSelected = row.included && row.activeTier.id.caseInsensitiveCompare(tier.id) == .orderedSame
        let isHovered = hoveredTierId == tier.id
        let isCancelHint = isSelected && isHovered
        let price = cycleView == .annual ? tier.annualMonthly : tier.monthly
        let priceText = BillingPresentationPolicy.formatNativeMoney(amount: price, currency: row.vendor.currency)

        let bgColor: Color = {
            if isCancelHint { return SettingsDemoTokens.danger.opacity(0.14) }
            if isSelected {
                return row.isAutoDetected ? SettingsDemoTokens.ok.opacity(0.14) : SettingsDemoTokens.accent.opacity(0.14)
            }
            return isHovered ? SettingsDemoTokens.surfaceHover : SettingsDemoTokens.bg
        }()

        let borderColor: Color = {
            if isCancelHint { return SettingsDemoTokens.danger.opacity(0.45) }
            if isSelected {
                return row.isAutoDetected ? SettingsDemoTokens.ok.opacity(0.45) : SettingsDemoTokens.accent.opacity(0.45)
            }
            return SettingsDemoTokens.separator
        }()

        let textColor: Color = {
            if isCancelHint { return SettingsDemoTokens.danger }
            if isSelected {
                return row.isAutoDetected ? SettingsDemoTokens.ok : SettingsDemoTokens.accent
            }
            return SettingsDemoTokens.text
        }()

        let tooltipLines = [
            "\(row.vendor.displayName) \(tier.name) · 月付 \(BillingPresentationPolicy.formatNativeMoney(amount: tier.monthly, currency: row.vendor.currency)) · 年付折月 \(BillingPresentationPolicy.formatNativeMoney(amount: tier.annualMonthly, currency: row.vendor.currency))",
            tier.note,
            row.vendor.quotaRule.isEmpty ? nil : "配额规则：\(row.vendor.quotaRule)",
            row.vendor.priceSource.isEmpty ? nil : "来源：\(row.vendor.priceSource)",
            isSelected ? "再次点击可取消计入账单（不影响订阅服务监控）" : nil,
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")

        return Button {
            onSelectTier(tier.id)
        } label: {
            HStack(spacing: 4) {
                Text(tier.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                Text(priceText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .opacity(0.85)
            }
            .foregroundStyle(textColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(bgColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.12)) {
                hoveredTierId = inside ? tier.id : (hoveredTierId == tier.id ? nil : hoveredTierId)
            }
        }
        .help(tooltipLines)
    }
}
