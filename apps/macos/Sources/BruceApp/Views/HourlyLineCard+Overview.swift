import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension HourlyLineCard {
    // MARK: - 「全部」总览页 (A1 · 同构排行 + 项目胶囊)

    @ViewBuilder
    var allAgentsCabin: some View {
        if viewModel.rows.isEmpty {
            emptyAllCabin
        } else {
            let summary = viewModel.allSummary
            let firstAgentColor = theme.agentColor(viewModel.rows[0].agentID)
            VStack(alignment: .leading, spacing: 6.5) {
                identityHeaderRow(
                    title: theme.usesInstrumentType ? "ALL AGENTS" : "全部 Agent",
                    pillText: "\(viewModel.rows.count) 活跃",
                    deltaText: summary.dayDeltaText,
                    deltaNegative: summary.dayDeltaNegative,
                    savingsText: summary.cacheSavingsText
                )

                kpiThreeRow(
                    tokenLabel: theme.usesInstrumentType ? "TOTAL" : "今日合计",
                    tokenText: summary.totalTokensText,
                    tokenAccent: theme.usesInstrumentType ? firstAgentColor : theme.display,
                    costLabel: theme.usesInstrumentType ? "TOTAL COST" : "合计费用",
                    costText: summary.costText,
                    cacheLabel: theme.usesInstrumentType ? "AVG CACHE" : "整体命中",
                    cacheText: summary.tokenComposition.cacheHitRateText,
                    cacheRate: summary.tokenComposition.cacheHitRate
                )

                allStackedTrendSection(summary: summary)

                hairlineDivider

                allAgentLeaderboardSection

                if !summary.projects.isEmpty {
                    hairlineDivider
                    projectChipsSection(
                        title: theme.usesInstrumentType ? "TOP PROJECTS" : "全盘项目分布",
                        countText: "跨 \(viewModel.rows.count) 个 Agent",
                        projects: summary.projects,
                        colorAgentID: viewModel.rows[0].agentID
                    )
                }
            }
        }
    }

    /// 今日无量时的全部页: 若近 14 日有历史则保留 14 日迷你堆叠条 + 空态引导; 否则直接空态.
    private var emptyAllCabin: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasHistory {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(theme.usesInstrumentType ? "ALL AGENTS" : "全部 Agent")
                        .font(theme.font(.title, instrument: NothingFont.ui(12.5, weight: .semibold)))
                        .foregroundStyle(theme.display)
                    Spacer(minLength: 6)
                    Text("近 14 日有历史记录")
                        .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                        .foregroundStyle(theme.tertiary)
                }
                let maxDay = max(dailyDays.map(\.total).max() ?? 0, 1)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(dailyDays.enumerated()), id: \.offset) { _, day in
                        stackedBarColumn(
                            total: day.total,
                            maxTotal: maxDay,
                            segments: day.segments,
                            height: 34,
                            dimmed: false,
                            isolatedAgentID: nil
                        )
                    }
                }
                .frame(height: 34)
                hairlineDivider
            }
            emptyTodayState
        }
    }

    /// 全盘 A1 堆叠趋势图 (24时 / 14日 切换 + 悬停实时读数).
    private func allStackedTrendSection(summary: HourlyAllSummary) -> some View {
        let is24h = chartSpan == .hours24
        let slotCount = is24h ? summary.hourlySlots.count : dailyDays.count
        let maxTotal: Int = if is24h {
            max(summary.hourlySlots.map(\.total).max() ?? 0, 1)
        } else {
            max(dailyDays.map(\.total).max() ?? 0, 1)
        }

        let peakReadout: (label: String, valueText: String, costText: String?) = {
            if is24h {
                let peak = summary.hourlySlots.max(by: { $0.total < $1.total })
                return (peak?.label ?? "00:00", peak?.totalText ?? "0", nil)
            } else {
                let peak = dailyDays.max(by: { $0.total < $1.total })
                let date = peak?.date ?? ""
                return (Self.dayLabelWithWeekday(date), peak?.totalText ?? "0", summary.dailyCostByDate[date])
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

        return VStack(alignment: .leading, spacing: 3) {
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
                    Text("峰值 \(peakReadout.label) · \(peakReadout.valueText)")
                        .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                        .monospacedDigit()
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                chartSpanSegmentedControl
            }

            HStack(alignment: .bottom, spacing: is24h ? 2 : 3.5) {
                if is24h {
                    ForEach(Array(summary.hourlySlots.enumerated()), id: \.offset) { index, slot in
                        stackedBarColumn(
                            total: slot.total,
                            maxTotal: maxTotal,
                            segments: slot.segments,
                            height: 36,
                            dimmed: hoveredChartIndex != nil && hoveredChartIndex != index,
                            isolatedAgentID: hoveredAllAgentID,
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
                            height: 36,
                            dimmed: hoveredChartIndex != nil && hoveredChartIndex != index,
                            isolatedAgentID: hoveredAllAgentID,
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
            .frame(height: 36)

            chartAxisRow
        }
    }

    private func stackedBarColumn(
        total: Int,
        maxTotal: Int,
        segments: [UsageChartSegment],
        height: CGFloat,
        dimmed: Bool,
        isolatedAgentID: String?,
        highlighted: Bool = false
    ) -> some View {
        let barHeight: CGFloat = total == 0
            ? 2
            : max(4, height * 0.96 * CGFloat(total) / CGFloat(max(maxTotal, 1)))
        let positive = segments.filter { $0.value > 0 }
        let segSum = max(positive.reduce(0) { $0 + $1.value }, 1)
        let corner = CGFloat(min(theme.barRadius, 2))
        return ZStack(alignment: .bottom) {
            if highlighted {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(theme.accent.opacity(0.14))
            }
            VStack(spacing: 0) {
                ForEach(Array(positive.enumerated()).reversed(), id: \.offset) { _, segment in
                    let isMuted = isolatedAgentID != nil && isolatedAgentID != segment.agentID
                    theme.agentColor(segment.agentID)
                        .opacity(isMuted ? 0.18 : 1)
                        .frame(height: barHeight * CGFloat(segment.value) / CGFloat(segSum))
                }
                if positive.isEmpty {
                    (total > 0 ? theme.levelNormal : theme.columnTrack)
                        .frame(height: barHeight)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: barHeight)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: corner,
                    bottomLeadingRadius: min(corner, 0.5),
                    bottomTrailingRadius: min(corner, 0.5),
                    topTrailingRadius: corner,
                    style: .continuous
                )
            )
            .opacity(dimmed ? 0.48 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .bottom)
        .contentShape(Rectangle())
    }

    /// 全部页 A1 「Agent 分布排行」: 4.5pt 全景占比条 + 可点击全宽单行排行.
    private var allAgentLeaderboardSection: some View {
        let hoveredRow = hoveredAllAgentID.flatMap { id in
            viewModel.rows.first(where: { $0.agentID == id })
        }
        let maxAgentTotal = max(viewModel.rows.first?.todayTotal ?? 0, 1)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                sectionEyebrow(theme.usesInstrumentType ? "AGENT SHARE" : "Agent 分布排行")
                Spacer(minLength: 4)
                Text(
                    hoveredRow.map { "\($0.name) · 命中 \($0.tokenComposition.cacheHitRateText) · 点击进详情" }
                        ?? "\(viewModel.rows.count) 个活跃 · 点击切入"
                )
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                .foregroundStyle(hoveredRow != nil ? theme.primary : theme.tertiary)
                .lineLimit(1)
            }

            // 4.5pt 全景多段占比构成带
            GeometryReader { proxy in
                let gap: CGFloat = theme.usesInstrumentType ? 1.5 : 2
                let totalGap = gap * CGFloat(max(viewModel.rows.count - 1, 0))
                let usable = max(proxy.size.width - totalGap, 1)
                HStack(spacing: gap) {
                    ForEach(viewModel.rows, id: \.agentID) { row in
                        let isDimmed = hoveredAllAgentID != nil && hoveredAllAgentID != row.agentID
                        RoundedRectangle(cornerRadius: CGFloat(min(theme.barRadius, 2)), style: .continuous)
                            .fill(theme.agentColor(row.agentID))
                            .frame(width: max(3, usable * row.share), height: 4.5)
                            .opacity(isDimmed ? 0.25 : 1)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    hoveredAllAgentID = row.agentID
                                } else if hoveredAllAgentID == row.agentID {
                                    hoveredAllAgentID = nil
                                }
                            }
                            .onTapGesture {
                                selectTab(.agent(row.agentID))
                            }
                            .dashboardStackReorderExcludeControl()
                    }
                }
            }
            .frame(height: 5)

            // 紧凑全宽排行行 (点击直接切入该 Agent 的 C3 聚焦舱)
            VStack(spacing: 1.5) {
                ForEach(viewModel.rows, id: \.agentID) { row in
                    let isHl = hoveredAllAgentID == row.agentID
                    let rel = Double(row.todayTotal) / Double(maxAgentTotal)
                    Button {
                        selectTab(.agent(row.agentID))
                    } label: {
                        HStack(spacing: 6) {
                            AgentBrandBadge(
                                asset: AgentBrandPalette.asset(forAgent: row.agentID),
                                seriesHex: row.color.hex,
                                size: theme.usesInstrumentType ? 10 : 12,
                                agentID: row.agentID,
                                fallbackMonogram: Self.monogram(row.name)
                            )
                            Text(row.name)
                                .font(isHl
                                    ? theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold))
                                    : theme.font(.agentRow, instrument: NothingFont.mono(9.5)))
                                .foregroundStyle(theme.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: 72, alignment: .leading)
                            inlineProgressBar(share: rel, color: theme.agentColor(row.agentID), height: 3)
                                .frame(maxWidth: .infinity)
                            Text(Self.sharePercentText(row.share))
                                .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                                .monospacedDigit()
                                .foregroundStyle(theme.primary)
                                .frame(width: 26, alignment: .trailing)
                            Text(row.todayTotalText)
                                .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                                .monospacedDigit()
                                .foregroundStyle(theme.secondary)
                                .frame(width: 35, alignment: .trailing)
                            Text(row.costText ?? "—")
                                .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                                .monospacedDigit()
                                .foregroundStyle(row.costText != nil ? theme.tertiary : theme.tertiary.opacity(0.6))
                                .frame(width: 38, alignment: .trailing)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(isHl ? theme.primary : theme.tertiary)
                                .frame(width: 8)
                        }
                        .frame(height: 18)
                        .padding(.horizontal, 4)
                        .background(
                            isHl ? theme.controlFill.opacity(0.65) : Color.clear,
                            in: RoundedRectangle(cornerRadius: CGFloat(theme.innerRadius), style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, -4)
                    .onHover { hovering in
                        if hovering {
                            hoveredAllAgentID = row.agentID
                        } else if hoveredAllAgentID == row.agentID {
                            hoveredAllAgentID = nil
                        }
                    }
                }
            }
            .dashboardStackReorderExcludeControl()
        }
    }
}
