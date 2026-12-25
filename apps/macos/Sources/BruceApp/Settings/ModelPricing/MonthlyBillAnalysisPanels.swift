import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 品牌色共享解析（供 Hero 进度条、6 月堆叠柱图与当月明细复用）

func modelPricingVendorColor(_ vendorId: String, isDark: Bool) -> Color {
    let vendor = BuiltinCodingPlanCatalog.vendor(id: vendorId)
    let hex = ProviderBrandPalette.resolvedHex(
        for: vendor?.brandIconId ?? vendorId,
        isDark: isDark,
        fallbackLightHex: vendor?.brandColor.light,
        fallbackDarkHex: vendor?.brandColor.dark
    )
    return Color(hex: hex)
}

// MARK: - 左卡：近 6 个月按服务品牌色堆叠柱图 + 可选 API 等价虚线 (R7.2)

struct SixMonthTrendCardView: View {
    @EnvironmentObject private var billingStore: MonthlyBillingStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    let activeCrossHighlightVendorId: String?

    @State private var showEquivLine = false
    @State private var hoveredChartMonthIndex: Int?

    private var currency: BillingDisplayCurrency { billingStore.displayCurrency }
    private var fx: Double { billingStore.fxUsdCny }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("近 6 个月")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                Toggle(isOn: $showEquivLine) {
                    Text("API 等价")
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
                .toggleStyle(.checkbox)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                SettingsDemoTokens.separator.frame(height: 1)
            }

            stackedSixMonthChart
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private var stackedSixMonthChart: some View {
        let months = billingStore.months
        let rawMax = months.map { m in
            max(m.totalActualCny, showEquivLine ? m.equivApiCny : 0)
        }.max() ?? 300
        let stepVal = niceAxisStep(max(rawMax * 1.08, 100))
        let maxVal = max(stepVal, ceil((rawMax * 1.08) / stepVal) * stepVal)
        let ticks = stride(from: 0.0, through: maxVal + 0.01, by: stepVal).map { $0 }

        return GeometryReader { proxy in
            let padLeft: CGFloat = 50
            let padRight: CGFloat = 10
            let padTop: CGFloat = 14
            let padBottom: CGFloat = 24
            let plotW = max(1, proxy.size.width - padLeft - padRight)
            let plotH = max(1, proxy.size.height - padTop - padBottom)
            let count = max(1, months.count)
            let stepX = plotW / CGFloat(count)
            let barW = min(34, stepX * 0.48)

            func yOf(_ cny: Double) -> CGFloat {
                padTop + plotH - CGFloat(min(cny, maxVal) / maxVal) * plotH
            }

            return ZStack(alignment: .topLeading) {
                ForEach(Array(ticks.enumerated()), id: \.offset) { _, val in
                    let y = yOf(val)
                    Path { path in
                        path.move(to: CGPoint(x: padLeft, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width - padRight, y: y))
                    }
                    .stroke(
                        SettingsDemoTokens.separator,
                        style: StrokeStyle(lineWidth: 1, dash: val == 0 ? [] : [3, 3])
                    )

                    Text(BillingPresentationPolicy.formatMoney(cny: val, currency: currency, fxUsdCny: fx, decimals: 0))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text3)
                        .frame(width: padLeft - 6, alignment: .trailing)
                        .position(x: (padLeft - 6) / 2, y: y)
                }

                ForEach(Array(months.enumerated()), id: \.element.id) { idx, month in
                    let cx = padLeft + stepX * (CGFloat(idx) + 0.5)
                    let isSelected = month.month == billingStore.selectedMonthKey

                    if isSelected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(SettingsDemoTokens.text.opacity(0.05))
                            .frame(width: barW + 14, height: plotH)
                            .position(x: cx, y: padTop + plotH / 2)
                    }

                    ZStack(alignment: .bottom) {
                        VStack(spacing: 1) {
                            ForEach(month.entries.reversed()) { entry in
                                let segH = max(2, CGFloat(entry.actualCny / maxVal) * plotH)
                                let dimmed = activeCrossHighlightVendorId != nil && activeCrossHighlightVendorId != entry.vendorId
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(modelPricingVendorColor(entry.vendorId, isDark: colorScheme == .dark))
                                    .frame(width: barW, height: segH)
                                    .opacity(dimmed ? 0.18 : (isSelected ? 1.0 : 0.80))
                            }
                        }
                    }
                    .frame(width: barW, height: plotH, alignment: .bottom)
                    .position(x: cx, y: padTop + plotH / 2)
                    .animation(motionSuppressed ? nil : .easeOut(duration: 0.35), value: month.totalActualCny)

                    Text(BillingPresentationPolicy.shortMonthLabel(month.month))
                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? SettingsDemoTokens.text : SettingsDemoTokens.text3)
                        .position(x: cx, y: proxy.size.height - 9)

                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: stepX, height: proxy.size.height)
                        .position(x: cx, y: proxy.size.height / 2)
                        .onTapGesture {
                            withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                                billingStore.selectMonth(month.month)
                            }
                        }
                        .onHover { inside in
                            if inside {
                                hoveredChartMonthIndex = idx
                            } else if hoveredChartMonthIndex == idx {
                                hoveredChartMonthIndex = nil
                            }
                        }
                }

                if showEquivLine, months.count >= 2 {
                    Path { path in
                        for (idx, month) in months.enumerated() {
                            let pt = CGPoint(x: padLeft + stepX * (CGFloat(idx) + 0.5), y: yOf(month.equivApiCny))
                            if idx == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                        }
                    }
                    .stroke(SettingsDemoTokens.ok, style: StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                    .allowsHitTesting(false)

                    ForEach(Array(months.enumerated()), id: \.element.id) { idx, month in
                        let cx = padLeft + stepX * (CGFloat(idx) + 0.5)
                        let cy = yOf(month.equivApiCny)
                        let isSelected = month.month == billingStore.selectedMonthKey
                        Circle()
                            .fill(SettingsDemoTokens.surface)
                            .overlay(Circle().strokeBorder(SettingsDemoTokens.ok, lineWidth: 1.8))
                            .frame(width: isSelected ? 8.5 : 6.5, height: isSelected ? 8.5 : 6.5)
                            .position(x: cx, y: cy)
                            .allowsHitTesting(false)
                    }
                }

                if let hoveredIdx = hoveredChartMonthIndex, months.indices.contains(hoveredIdx) {
                    let hoveredMonth = months[hoveredIdx]
                    let cx = padLeft + stepX * (CGFloat(hoveredIdx) + 0.5)
                    let tipX = cx + 100 > proxy.size.width ? max(96, cx - 96) : min(proxy.size.width - 96, cx + 96)
                    chartHoverTooltip(month: hoveredMonth)
                        .position(x: tipX, y: max(56, padTop + 52))
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func chartHoverTooltip(month: BillingMonthSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(BillingPresentationPolicy.monthTitle(month.month))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer(minLength: 10)
                Text(BillingPresentationPolicy.formatMoney(cny: month.totalActualCny, currency: currency, fxUsdCny: fx, decimals: 2))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
            }
            ForEach(month.entries.prefix(6)) { entry in
                HStack(spacing: 6) {
                    Circle()
                        .fill(modelPricingVendorColor(entry.vendorId, isDark: colorScheme == .dark))
                        .frame(width: 6, height: 6)
                    Text(entry.displayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(BillingPresentationPolicy.formatMoney(cny: entry.actualCny, currency: currency, fxUsdCny: fx, decimals: 0))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                    Text(String(format: "%.0f%%", entry.sharePercent))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text3)
                }
            }
            if showEquivLine {
                Divider()
                HStack {
                    Text("等价 API")
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsDemoTokens.ok)
                    Spacer()
                    Text(BillingPresentationPolicy.formatMoney(cny: month.equivApiCny, currency: currency, fxUsdCny: fx, decimals: 0))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.ok)
                }
            }
        }
        .padding(9)
        .frame(width: 184)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
    }

    private func niceAxisStep(_ maxVal: Double) -> Double {
        let rough = max(1, maxVal / 3.0)
        let power = pow(10.0, floor(log10(rough)))
        let norm = rough / power
        let nice: Double = norm <= 1 ? 1 : (norm <= 2 ? 2 : (norm <= 5 ? 5 : 10))
        return nice * power
    }
}

// MARK: - 右卡：统一当月明细 + 余额流水原地抽屉 (R7.2)

struct MonthDetailListCardView: View {
    @EnvironmentObject private var billingStore: MonthlyBillingStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    let activeCrossHighlightVendorId: String?
    @Binding var hoveredDetailVendorId: String?
    @Binding var expandedBalanceVendorIds: Set<String>
    let onSwitchToCodingPlans: () -> Void
    let onOpenTopupSheet: (BillingMonthEntry) -> Void

    private var currency: BillingDisplayCurrency { billingStore.displayCurrency }
    private var fx: Double { billingStore.fxUsdCny }
    private var entries: [BillingMonthEntry] { billingStore.selectedMonthSummary?.entries ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("当月明细")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                Button("套餐 ›") {
                    onSwitchToCodingPlans()
                }
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsDemoTokens.text2)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                SettingsDemoTokens.separator.frame(height: 1)
            }

            if entries.isEmpty {
                VStack(spacing: 6) {
                    Text("当月暂无计费服务")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Button("前往 Coding Plan 配置") {
                        onSwitchToCodingPlans()
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.accent)
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                            detailEntryRow(entry: entry, divided: idx > 0)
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

    @ViewBuilder
    private func detailEntryRow(entry: BillingMonthEntry, divided: Bool) -> some View {
        let vendor = BuiltinCodingPlanCatalog.vendor(id: entry.vendorId)
        let color = modelPricingVendorColor(entry.vendorId, isDark: colorScheme == .dark)
        let isExpanded = expandedBalanceVendorIds.contains(entry.vendorId)
        let isPulsed = billingStore.spendDeltaPulse?.changedVendorIds.contains(entry.vendorId) == true
        let isCrossHovered = activeCrossHighlightVendorId == entry.vendorId

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    ModelPricingBrandIcon(
                        iconID: vendor?.brandIconId ?? entry.vendorId,
                        vendorID: entry.vendorId,
                        displayName: entry.displayName,
                        fallbackLightHex: vendor?.brandColor.light,
                        fallbackDarkHex: vendor?.brandColor.dark,
                        size: 18
                    )
                    Text(entry.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                    if let tierName = entry.tierName, !entry.isBalanceKind {
                        Text(entry.accountCount > 1 ? "\(tierName) ×\(entry.accountCount)" : tierName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsDemoTokens.text3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(BillingPresentationPolicy.formatMoney(cny: entry.actualCny, currency: currency, fxUsdCny: fx, decimals: 0))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .contentTransition(motionSuppressed ? .identity : .numericText(value: entry.actualCny))
                    Text(String(format: "%.0f%%", entry.sharePercent))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .frame(width: 30, alignment: .trailing)
                }

                GeometryReader { barProxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(SettingsDemoTokens.separator.opacity(0.55))
                        Capsule()
                            .fill(color)
                            .frame(width: max(4, barProxy.size.width * CGFloat(min(100, max(0, entry.sharePercent)) / 100.0)))
                            .animation(motionSuppressed ? nil : .easeOut(duration: 0.35), value: entry.sharePercent)
                    }
                }
                .frame(height: 3)

                HStack {
                    if entry.isBalanceKind {
                        let balText = entry.currentBalanceCny.map {
                            "余 \(BillingPresentationPolicy.formatMoney(cny: $0, currency: currency, fxUsdCny: fx, decimals: 2))"
                        } ?? "按量余额"
                        Text(balText).foregroundStyle(SettingsDemoTokens.text3)
                    } else {
                        Text("等价 \(BillingPresentationPolicy.formatMoney(cny: entry.equivApiCny, currency: currency, fxUsdCny: fx, decimals: 0))")
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    Spacer()
                    if entry.isBalanceKind {
                        Text(isExpanded ? "收起 ▾" : "流水 ▸")
                            .foregroundStyle(SettingsDemoTokens.text2)
                    } else if let ratio = entry.roiRatio {
                        Text(String(format: "%.1f×", ratio))
                            .foregroundStyle(ratio >= 1.5 ? SettingsDemoTokens.ok : (ratio >= 1 ? SettingsDemoTokens.text2 : SettingsDemoTokens.warn))
                    } else {
                        Text("—").foregroundStyle(SettingsDemoTokens.text3)
                    }
                }
                .font(.system(size: 10.5, design: .monospaced))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                isPulsed
                    ? SettingsDemoTokens.ok.opacity(0.10)
                    : (isCrossHovered ? SettingsDemoTokens.surfaceHover.opacity(0.6) : Color.clear)
            )
            .contentShape(Rectangle())
            .onHover { inside in
                hoveredDetailVendorId = inside ? entry.vendorId : (hoveredDetailVendorId == entry.vendorId ? nil : hoveredDetailVendorId)
            }
            .onTapGesture {
                if entry.isBalanceKind {
                    withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                        if expandedBalanceVendorIds.contains(entry.vendorId) {
                            expandedBalanceVendorIds.remove(entry.vendorId)
                        } else {
                            expandedBalanceVendorIds.insert(entry.vendorId)
                        }
                    }
                } else {
                    onSwitchToCodingPlans()
                }
            }

            if entry.isBalanceKind && isExpanded {
                balanceLedgerDrawer(entry: entry)
            }
        }
        .overlay(alignment: .top) {
            if divided {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
    }

    private func balanceLedgerDrawer(entry: BillingMonthEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("本月流水")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text3)
                Spacer()
                Button("+ 补录充值") {
                    onOpenTopupSheet(entry)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.accent)
                .buttonStyle(.plain)
            }

            if entry.ledgerEvents.isEmpty {
                Text("当月暂无余额变动记录")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsDemoTokens.text3)
            } else {
                ForEach(Array(entry.ledgerEvents.prefix(6).enumerated()), id: \.element.id) { idx, ev in
                    HStack(spacing: 8) {
                        Text(shortDate(ev.occurredAt))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text3)
                        Text(ev.note)
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsDemoTokens.text2)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        let sign = ev.delta > 0 ? "+" : "-"
                        let evCny = ev.currency.uppercased() == "USD" ? abs(ev.delta) * fx : abs(ev.delta)
                        Text("\(sign)\(BillingPresentationPolicy.formatMoney(cny: evCny, currency: currency, fxUsdCny: fx, decimals: 2))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ev.delta > 0 ? SettingsDemoTokens.ok : SettingsDemoTokens.text)
                    }
                    .padding(.vertical, 3)
                    .overlay(alignment: .top) {
                        if idx > 0 {
                            SettingsDemoTokens.separator.frame(height: 1)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(SettingsDemoTokens.surfaceSoft)
        .overlay(alignment: .top) {
            SettingsDemoTokens.separator.frame(height: 1)
        }
    }

    private func shortDate(_ iso: String) -> String {
        guard iso.count >= 10 else { return iso }
        let start = iso.index(iso.startIndex, offsetBy: 5)
        let end = iso.index(iso.startIndex, offsetBy: 10)
        return String(iso[start..<end])
    }
}
