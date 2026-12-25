import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - Tab 1: 月度账单 (T59, design/18 R7.2 / R7.5)

/// 统一月度支出分析页：无预算、无优化建议、不割裂订阅与余额；
/// Hero 占比条下方零常驻品牌文字（悬停色段显现磨砂品牌胶囊），下方 4 KPI + 57:43 弹性铺满双栏。
struct MonthlyBillView: View {
    @EnvironmentObject private var billingStore: MonthlyBillingStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    let onSwitchToCodingPlans: () -> Void
    let onOpenExportSheet: () -> Void
    let onOpenTopupSheet: (BillingMonthEntry) -> Void

    @State private var hoveredHeroVendorId: String?
    @State private var hoveredDetailVendorId: String?
    @State private var expandedBalanceVendorIds: Set<String> = []
    @State private var liveDotPhase = false

    private var currency: BillingDisplayCurrency { billingStore.displayCurrency }
    private var fx: Double { billingStore.fxUsdCny }
    private var summary: BillingMonthSummary? { billingStore.selectedMonthSummary }
    private var previousSummary: BillingMonthSummary? { billingStore.previousMonthSummary }
    private var activeCrossHighlightVendorId: String? { hoveredDetailVendorId ?? hoveredHeroVendorId }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            heroCard
            kpiRow
            mainSplitSection
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            if !motionSuppressed {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                    liveDotPhase = true
                }
            }
        }
    }

    // MARK: - Hero 总支出卡

    private var heroCard: some View {
        let actualCny = summary?.totalActualCny ?? 0
        let prevCny = previousSummary?.totalActualCny ?? actualCny
        let momPercent: Double? = prevCny > 0 ? ((actualCny - prevCny) / prevCny) * 100 : nil
        let displayActual = BillingPresentationPolicy.convertFromCny(actualCny, to: currency, fxUsdCny: fx)
        let equivCny = summary?.equivApiCny ?? 0
        let netSavedCny = summary?.netSavedCny ?? 0
        let tokens = summary?.totalTokens ?? 0
        let isCurrent = summary?.isCurrentMonth ?? true
        let projectedCny = summary?.projectedMonthCny ?? actualCny
        let entries = summary?.entries ?? []

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(BillingPresentationPolicy.formatMoney(cny: actualCny, currency: currency, fxUsdCny: fx, decimals: 2))
                        .font(.system(size: 30, weight: .bold, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .contentTransition(motionSuppressed ? .identity : .numericText(value: displayActual))
                        .animation(motionSuppressed ? nil : .easeOut(duration: 0.35), value: displayActual)

                    if let momPercent {
                        let arrow = momPercent >= 0 ? "↑" : "↓"
                        Text(String(format: "%@ %.1f%%", arrow, abs(momPercent)))
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(momPercent > 10 ? SettingsDemoTokens.warn : SettingsDemoTokens.text2)
                    }

                    if let pulse = billingStore.spendDeltaPulse, pulse.month == summary?.month {
                        Text("+\(BillingPresentationPolicy.formatMoney(cny: pulse.deltaCny, currency: currency, fxUsdCny: fx, decimals: 2))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.ok)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SettingsDemoTokens.ok.opacity(0.14), in: Capsule())
                            .transition(motionSuppressed ? .identity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    monthStepper(isCurrent: isCurrent)
                    Button("导出") {
                        onOpenExportSheet()
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(SettingsDemoTokens.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                    )
                    .buttonStyle(.plain)
                }
            }

            // 品牌色占比进度条：条下零常驻品牌文字，悬停任意色段浮现磨砂品牌胶囊
            heroProportionBar(entries: entries)

            // 精炼单行等价与净省摘要
            HStack(alignment: .center, spacing: 14) {
                HStack(spacing: 14) {
                    HStack(spacing: 4) {
                        Text("等价 API")
                            .foregroundStyle(SettingsDemoTokens.text2)
                        Text(BillingPresentationPolicy.formatMoney(cny: equivCny, currency: currency, fxUsdCny: fx, decimals: 0))
                            .fontWeight(.semibold)
                            .foregroundStyle(SettingsDemoTokens.text)
                            .contentTransition(motionSuppressed ? .identity : .numericText(value: equivCny))
                        Text("(\(BillingPresentationPolicy.formatTokens(tokens)))")
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }

                    HStack(spacing: 4) {
                        Text("净省")
                            .foregroundStyle(SettingsDemoTokens.text2)
                        Text(netSavedCny > 0 ? "+\(BillingPresentationPolicy.formatMoney(cny: netSavedCny, currency: currency, fxUsdCny: fx, decimals: 0))" : "—")
                            .fontWeight(.semibold)
                            .foregroundStyle(SettingsDemoTokens.ok)
                            .contentTransition(motionSuppressed ? .identity : .numericText(value: netSavedCny))
                    }
                }

                Spacer(minLength: 8)

                Text(
                    isCurrent
                        ? "月底预测 \(BillingPresentationPolicy.formatMoney(cny: projectedCny, currency: currency, fxUsdCny: fx, decimals: 0))"
                        : "当月已结账"
                )
                .foregroundStyle(SettingsDemoTokens.text3)
            }
            .font(.system(size: 11.5, design: .monospaced))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private func monthStepper(isCurrent: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                    billingStore.stepMonth(delta: -1)
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(billingStore.canStepMonth(delta: -1) ? SettingsDemoTokens.text : SettingsDemoTokens.text3)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!billingStore.canStepMonth(delta: -1))

            HStack(spacing: 5) {
                if isCurrent {
                    Circle()
                        .fill(SettingsDemoTokens.ok)
                        .frame(width: 5.5, height: 5.5)
                        .opacity(motionSuppressed ? 1.0 : (liveDotPhase ? 0.35 : 1.0))
                }
                Text(BillingPresentationPolicy.monthTitle(billingStore.selectedMonthKey))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
            }
            .padding(.horizontal, 6)

            Button {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                    billingStore.stepMonth(delta: 1)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(billingStore.canStepMonth(delta: 1) ? SettingsDemoTokens.text : SettingsDemoTokens.text3)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!billingStore.canStepMonth(delta: 1))
        }
        .background(SettingsDemoTokens.bg)
        .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private func heroProportionBar(entries: [BillingMonthEntry]) -> some View {
        let positiveEntries = entries.filter { $0.sharePercent > 0.01 }
        return GeometryReader { proxy in
            let totalWidth = max(1, proxy.size.width)
            let gap: CGFloat = positiveEntries.count > 1 ? 2 : 0
            let usableWidth = max(1, totalWidth - gap * CGFloat(max(0, positiveEntries.count - 1)))

            ZStack(alignment: .leading) {
                if positiveEntries.isEmpty {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(SettingsDemoTokens.separator.opacity(0.6))
                        .frame(height: 7)
                } else {
                    HStack(spacing: gap) {
                        ForEach(positiveEntries) { entry in
                            let segWidth = max(4, usableWidth * CGFloat(entry.sharePercent / 100.0))
                            let isHovered = hoveredHeroVendorId == entry.vendorId
                            let isDimmed = activeCrossHighlightVendorId != nil && activeCrossHighlightVendorId != entry.vendorId
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(modelPricingVendorColor(entry.vendorId, isDark: colorScheme == .dark))
                                .frame(width: segWidth, height: isHovered ? 10 : 7)
                                .opacity(isDimmed ? 0.24 : 1.0)
                                .onHover { inside in
                                    withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.14)) {
                                        if inside {
                                            hoveredHeroVendorId = entry.vendorId
                                        } else if hoveredHeroVendorId == entry.vendorId {
                                            hoveredHeroVendorId = nil
                                        }
                                    }
                                }
                                .onTapGesture {
                                    if entry.isBalanceKind {
                                        toggleBalanceDrawer(entry.vendorId)
                                    } else {
                                        onSwitchToCodingPlans()
                                    }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .animation(motionSuppressed ? nil : .easeOut(duration: 0.35), value: positiveEntries.map(\.sharePercent))

                    if let hoveredId = hoveredHeroVendorId,
                       let hoveredEntry = positiveEntries.first(where: { $0.vendorId == hoveredId }) {
                        let centerX = segmentCenterX(
                            vendorId: hoveredId,
                            entries: positiveEntries,
                            usableWidth: usableWidth,
                            gap: gap
                        )
                        let clampedX = min(max(centerX, 95), max(95, totalWidth - 95))
                        heroHoverBrandPill(entry: hoveredEntry)
                            .position(x: clampedX, y: -14)
                            .allowsHitTesting(false)
                            .transition(motionSuppressed ? .identity : .opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
            }
            .frame(height: 12, alignment: .center)
        }
        .frame(height: 12)
        .zIndex(20)
    }

    private func heroHoverBrandPill(entry: BillingMonthEntry) -> some View {
        let vendor = BuiltinCodingPlanCatalog.vendor(id: entry.vendorId)
        return HStack(spacing: 6) {
            ModelPricingBrandIcon(
                iconID: vendor?.brandIconId ?? entry.vendorId,
                vendorID: entry.vendorId,
                displayName: entry.displayName,
                fallbackLightHex: vendor?.brandColor.light,
                fallbackDarkHex: vendor?.brandColor.dark,
                size: 14
            )
            Text(entry.displayName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)
            Text("·")
                .foregroundStyle(SettingsDemoTokens.text3)
            Text(BillingPresentationPolicy.formatMoney(cny: entry.actualCny, currency: currency, fxUsdCny: fx, decimals: 0))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text)
            Text(String(format: "%.0f%%", entry.sharePercent))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 8, x: 0, y: 3)
    }

    private func segmentCenterX(
        vendorId: String,
        entries: [BillingMonthEntry],
        usableWidth: CGFloat,
        gap: CGFloat
    ) -> CGFloat {
        var cursor: CGFloat = 0
        for entry in entries {
            let width = max(4, usableWidth * CGFloat(entry.sharePercent / 100.0))
            if entry.vendorId == vendorId {
                return cursor + width / 2
            }
            cursor += width + gap
        }
        return usableWidth / 2
    }

    // MARK: - 4 格独立 KPI

    private var kpiRow: some View {
        let roi = summary?.roiRatio
        let blended = summary?.blendedPer1MCny
        let api1m = summary?.apiPer1MCny
        let cacheSavings = summary?.cacheSavingsCny ?? 0
        let hitRate = summary?.cacheHitRate
        let daily = summary?.dailySpendCny
        let activeCount = summary?.entries.count ?? 0
        let isCurrent = summary?.isCurrentMonth ?? true
        let daysElapsed = summary?.daysElapsed ?? 0
        let totalDays = summary?.totalDays ?? 30

        return HStack(spacing: 10) {
            kpiTile(
                label: "综合回本",
                value: roi.map { String(format: "%.2f×", $0) } ?? "—",
                numericSeed: roi ?? 0,
                valueColor: (roi ?? 1) >= 1 ? SettingsDemoTokens.text : SettingsDemoTokens.warn,
                subtitle: "\(activeCount) 个活跃服务"
            )
            kpiTile(
                label: "百万 Token 实付",
                value: blended.map { BillingPresentationPolicy.formatMoney(cny: $0, currency: currency, fxUsdCny: fx, decimals: 2) } ?? "—",
                numericSeed: blended ?? 0,
                valueColor: SettingsDemoTokens.text,
                subtitle: api1m.map { "API 均价 \(BillingPresentationPolicy.formatMoney(cny: $0, currency: currency, fxUsdCny: fx, decimals: 2))" } ?? "API 均价 —"
            )
            kpiTile(
                label: "缓存省费",
                value: cacheSavings > 0 ? BillingPresentationPolicy.formatMoney(cny: cacheSavings, currency: currency, fxUsdCny: fx, decimals: 0) : "—",
                numericSeed: cacheSavings,
                valueColor: SettingsDemoTokens.text,
                subtitle: hitRate.map { String(format: "命中 %.1f%%", $0 * 100) } ?? "命中 —"
            )
            kpiTile(
                label: "日均花费",
                value: daily.map { BillingPresentationPolicy.formatMoney(cny: $0, currency: currency, fxUsdCny: fx, decimals: 2) } ?? "—",
                numericSeed: daily ?? 0,
                valueColor: SettingsDemoTokens.text,
                subtitle: isCurrent ? "第 \(daysElapsed) / \(totalDays) 天" : "共 \(totalDays) 天"
            )
        }
    }

    private func kpiTile(
        label: String,
        value: String,
        numericSeed: Double,
        valueColor: Color,
        subtitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text2)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .monospaced))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(motionSuppressed ? .identity : .numericText(value: numericSeed))
            Text(subtitle)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text3)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    // MARK: - 57:43 主分析双栏（撑满剩余高度）

    private var mainSplitSection: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 10
            let total = max(1, proxy.size.width - spacing)
            let leftWidth = floor(total * 0.57)
            let rightWidth = max(1, total - leftWidth)

            HStack(spacing: spacing) {
                SixMonthTrendCardView(
                    activeCrossHighlightVendorId: activeCrossHighlightVendorId
                )
                .frame(width: leftWidth, height: proxy.size.height)

                MonthDetailListCardView(
                    activeCrossHighlightVendorId: activeCrossHighlightVendorId,
                    hoveredDetailVendorId: $hoveredDetailVendorId,
                    expandedBalanceVendorIds: $expandedBalanceVendorIds,
                    onSwitchToCodingPlans: onSwitchToCodingPlans,
                    onOpenTopupSheet: onOpenTopupSheet
                )
                .frame(width: rightWidth, height: proxy.size.height)
            }
        }
    }

    private func toggleBalanceDrawer(_ vendorId: String) {
        withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
            if expandedBalanceVendorIds.contains(vendorId) {
                expandedBalanceVendorIds.remove(vendorId)
            } else {
                expandedBalanceVendorIds.insert(vendorId)
            }
        }
    }
}
