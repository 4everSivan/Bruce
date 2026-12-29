import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension HourlyLineCard {
    // MARK: - 「全部」总览页（身份行 + 3-KPI + 24时/14日堆叠趋势 + M1 全盘 Top-10 模型）

    var allAgentsCabin: some View {
        let summary = viewModel.allSummary
        let firstAgentID = viewModel.rows.first?.agentID ?? ""
        let tokenAccent = theme.usesInstrumentType ? theme.accent : theme.display

        return VStack(alignment: .leading, spacing: 8) {
            identityHeaderRow(
                title: theme.usesInstrumentType ? "ALL AGENTS" : "全部 Agent",
                pillText: "\(viewModel.rows.count) 活跃"
            )

            kpiThreeRow(
                tokenLabel: theme.usesInstrumentType ? "TOTAL" : "今日合计",
                tokenValue: summary.totalTokens,
                tokenText: summary.totalTokensText,
                tokenAccent: tokenAccent,
                costLabel: theme.usesInstrumentType ? "TOTAL COST" : "合计费用",
                costText: summary.costText,
                cacheLabel: theme.usesInstrumentType ? "AVG CACHE" : "整体命中",
                cacheText: summary.tokenComposition.cacheHitRateText,
                cacheRate: summary.tokenComposition.cacheHitRate
            )

            allStackedTrendSection(summary: summary)

            if !summary.models.isEmpty {
                hairlineDivider
                modelsListSection(summary.models, colorAgentID: firstAgentID)
            }
        }
    }

    /// 今日暂无（近 14 日有历史）同构空态: 静默 3-KPI + 可交互 14D/24H 趋势图 + 单行「今日暂无用量」.
    var emptyTodayWithHistoryCabin: some View {
        VStack(alignment: .leading, spacing: 8) {
            kpiThreeRow(
                tokenLabel: theme.usesInstrumentType ? "TOTAL" : "今日合计",
                tokenValue: 0,
                tokenText: "0",
                tokenAccent: theme.tertiary,
                costLabel: theme.usesInstrumentType ? "TOTAL COST" : "合计费用",
                costText: nil,
                cacheLabel: theme.usesInstrumentType ? "AVG CACHE" : "整体命中",
                cacheText: "—",
                cacheRate: nil,
                muted: true
            )

            allStackedTrendSection(summary: viewModel.allSummary)

            hairlineDivider

            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .regular))
                    .opacity(0.72)
                Text("今日暂无用量")
                    .font(theme.font(.agentRow, instrument: NothingFont.mono(9.5)))
            }
            .foregroundStyle(theme.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Agent 用量，今日暂无用量")
        }
    }

    /// 全盘堆叠趋势图 (24时 / 14日 切换 + 悬停实时读数 + 柱高平滑过渡).
    func allStackedTrendSection(summary: HourlyAllSummary) -> some View {
        let is24h = chartSpan == .hours24
        let slotCount = is24h ? summary.hourlySlots.count : dailyDays.count
        let maxTotal: Int = if is24h {
            max(summary.hourlySlots.map(\.total).max() ?? 0, 1)
        } else {
            max(dailyDays.map(\.total).max() ?? 0, 1)
        }

        let peakReadout: (label: String, valueText: String) = {
            if is24h {
                let peak = summary.hourlySlots.max(by: { $0.total < $1.total })
                return (peak?.label ?? "00:00", peak?.totalText ?? "0")
            } else {
                let peak = dailyDays.max(by: { $0.total < $1.total })
                let date = peak?.date ?? ""
                return (Self.dayLabelWithWeekday(date), peak?.totalText ?? "0")
            }
        }()

        let hoveredReadout: (label: String, valueText: String, costText: String?)? = {
            guard let idx = hoveredChartIndex, idx >= 0, idx < slotCount else { return nil }
            if is24h {
                let slot = summary.hourlySlots[idx]
                return (slot.label, slot.totalText, nil)
            } else {
                let day = dailyDays[idx]
                return (Self.dayLabelWithWeekday(day.date), day.totalText, summary.dailyCostByDate[day.date])
            }
        }()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                if let hovered = hoveredReadout {
                    HStack(spacing: 4) {
                        Text(hovered.label)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.accent)
                        Text("· \(hovered.valueText)\(hovered.costText.map { " · \($0)" } ?? "")")
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                            .foregroundStyle(theme.primary)
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                } else {
                    peakReadoutView(label: peakReadout.label, valueText: peakReadout.valueText)
                }
                Spacer(minLength: 4)
                chartSpanSegmentedControl
            }
            .frame(minHeight: 19)

            HStack(alignment: .bottom, spacing: is24h ? 2 : 3.5) {
                if is24h {
                    ForEach(Array(summary.hourlySlots.enumerated()), id: \.offset) { index, slot in
                        stackedBarColumn(
                            total: slot.total,
                            maxTotal: maxTotal,
                            segments: slot.segments,
                            height: 38,
                            dimmed: hoveredChartIndex != nil && hoveredChartIndex != index,
                            highlighted: hoveredChartIndex == index
                        )
                        .onHover { hovering in
                            if hovering {
                                hoveredChartIndex = index
                            } else if hoveredChartIndex == index {
                                hoveredChartIndex = nil
                            }
                        }
                    }
                } else {
                    ForEach(Array(dailyDays.enumerated()), id: \.offset) { index, day in
                        stackedBarColumn(
                            total: day.total,
                            maxTotal: maxTotal,
                            segments: day.segments,
                            height: 38,
                            dimmed: hoveredChartIndex != nil && hoveredChartIndex != index,
                            highlighted: hoveredChartIndex == index
                        )
                        .onHover { hovering in
                            if hovering {
                                hoveredChartIndex = index
                            } else if hoveredChartIndex == index {
                                hoveredChartIndex = nil
                            }
                        }
                    }
                }
            }
            .frame(height: 38)

            chartAxisRow
        }
    }

    private func stackedBarColumn(
        total: Int,
        maxTotal: Int,
        segments: [UsageChartSegment],
        height: CGFloat,
        dimmed: Bool,
        highlighted: Bool = false
    ) -> some View {
        let barHeight: CGFloat = total == 0
            ? 2
            : max(4, (height - 2) * CGFloat(total) / CGFloat(max(maxTotal, 1)))
        let positive = segments.filter { $0.value > 0 }
        let segSum = max(positive.reduce(0) { $0 + $1.value }, 1)
        let corner = CGFloat(min(theme.barRadius, 2))
        let barAnimation: Animation? = allowsDataUpdateAnimation
            ? .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38)
            : nil

        return ZStack(alignment: .bottom) {
            if highlighted {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(theme.accent.opacity(0.14))
            }
            VStack(spacing: 0) {
                ForEach(Array(positive.enumerated()).reversed(), id: \.offset) { _, segment in
                    theme.agentColor(segment.agentID)
                        .frame(height: barHeight * CGFloat(segment.value) / CGFloat(segSum))
                }
                if positive.isEmpty {
                    (total > 0 ? theme.levelNormal : theme.columnTrack)
                        .frame(height: barHeight)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: barHeight)
            .animation(barAnimation, value: barHeight)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: corner,
                    bottomLeadingRadius: min(corner, 0.5),
                    bottomTrailingRadius: min(corner, 0.5),
                    topTrailingRadius: corner,
                    style: .continuous
                )
            )
            .opacity(dimmed ? 0.42 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .bottom)
        .contentShape(Rectangle())
    }
}
