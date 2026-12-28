import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension HourlyLineCard {
    // MARK: - 单 Agent 聚焦舱 (C3 · 三区平铺控高)

    func singleAgentCabin(_ agent: HourlyAgentRow) -> some View {
        let color = theme.agentColor(agent.agentID)
        return VStack(alignment: .leading, spacing: 6.5) {
            identityHeaderRow(
                title: agent.name,
                pillText: "占 \(Self.sharePercentText(agent.share))",
                deltaText: agent.dayDeltaText,
                deltaNegative: agent.dayDeltaNegative,
                savingsText: agent.cacheSavingsText
            )

            kpiThreeRow(
                tokenLabel: theme.usesInstrumentType ? "TOKENS" : "今日用量",
                tokenText: agent.todayTotalText,
                tokenAccent: theme.usesInstrumentType ? color : theme.display,
                costLabel: theme.usesInstrumentType ? "EST COST" : "估算费用",
                costText: agent.costText,
                cacheLabel: theme.usesInstrumentType ? "CACHE" : "缓存命中",
                cacheText: agent.tokenComposition.cacheHitRateText,
                cacheRate: agent.tokenComposition.cacheHitRate
            )

            singleAgentTrendSection(agent, color: color)

            hairlineDivider

            tokenCompositionStrip(agent.tokenComposition, agentID: agent.agentID)

            if !agent.models.isEmpty {
                hairlineDivider
                fullWidthModelsSection(agent.models, agentID: agent.agentID)
            }

            if !agent.projects.isEmpty {
                hairlineDivider
                projectChipsSection(
                    title: theme.usesInstrumentType ? "PROJECTS" : "项目分布",
                    countText: "\(agent.projects.count) 个工作区",
                    projects: agent.projects,
                    colorAgentID: agent.agentID
                )
            }
        }
    }

    /// 单 Agent 专属趋势图 (24时面积折线 / 14日柱图).
    private func singleAgentTrendSection(_ agent: HourlyAgentRow, color: Color) -> some View {
        let is24h = chartSpan == .hours24
        let hours24: [Int] = (0..<24).map { idx in
            agent.points.indices.contains(idx) ? agent.points[idx] : 0
        }
        let daily = agent.dailyPoints
        let count = is24h ? hours24.count : daily.count

        let peakReadout: (label: String, valueText: String) = {
            if is24h {
                let best = hours24.enumerated().max(by: { $0.element < $1.element })
                let label = String(format: "%02d:00", best?.offset ?? 0)
                return (label, PanelFormat.tokenCount(best?.element ?? 0))
            } else {
                let best = daily.max(by: { $0.total < $1.total })
                let label = best.map { "\($0.shortDate) \($0.weekday)" } ?? "—"
                return (label, best?.totalText ?? "0")
            }
        }()

        let hoveredReadout: (label: String, valueText: String, costText: String?)? = {
            guard let idx = hoveredChartIndex, idx >= 0, idx < count else { return nil }
            if is24h {
                return (String(format: "%02d:00", idx), PanelFormat.tokenCount(hours24[idx]), nil)
            } else {
                let pt = daily[idx]
                return ("\(pt.shortDate) \(pt.weekday)", pt.totalText, pt.costText)
            }
        }()

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                if let hovered = hoveredReadout {
                    HStack(spacing: 4) {
                        Text(hovered.label)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                            .fontWeight(.semibold)
                            .foregroundStyle(color)
                        Text("· \(hovered.valueText) tokens\(hovered.costText.map { " · \($0)" } ?? "")")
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

            if is24h {
                singleAgentAreaChart(points: hours24, color: color)
            } else {
                singleAgentDailyBarChart(points: daily, color: color)
            }

            chartAxisRow
        }
    }

    /// 36pt 单 Agent 24h 面积折线图 (纯 Path 绘制 + 24 列透明悬停区, 零 Swift Charts 折叠副作用).
    private func singleAgentAreaChart(points: [Int], color: Color) -> some View {
        let maxVal = max(points.max() ?? 0, 1)
        let lineColor = theme.lineColor(focusedAgent?.agentID ?? "")
        return GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            let h = max(proxy.size.height, 1)
            let baselineY = h - 3
            let usableH = max(h - 7, 1)
            let coords: [CGPoint] = points.enumerated().map { idx, val in
                let x = points.count > 1 ? w * CGFloat(idx) / CGFloat(points.count - 1) : 0
                let y = baselineY - usableH * CGFloat(val) / CGFloat(maxVal)
                return CGPoint(x: x, y: y)
            }

            ZStack {
                // 底部发丝基准线
                Path { path in
                    path.move(to: CGPoint(x: 0, y: baselineY))
                    path.addLine(to: CGPoint(x: w, y: baselineY))
                }
                .stroke(theme.border, lineWidth: 1)

                // 柔和渐变面积
                if coords.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: baselineY))
                        for pt in coords { path.addLine(to: pt) }
                        path.addLine(to: CGPoint(x: w, y: baselineY))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                lineColor.opacity(colorScheme == .dark ? 0.26 : 0.18),
                                Color.clear,
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    // 折线描边
                    Path { path in
                        path.move(to: coords[0])
                        for pt in coords.dropFirst() { path.addLine(to: pt) }
                    }
                    .stroke(
                        lineColor,
                        style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
                    )
                }

                // 悬停虚线光标 + 锚点圆
                if let idx = hoveredChartIndex, coords.indices.contains(idx) {
                    let pt = coords[idx]
                    Path { path in
                        path.move(to: CGPoint(x: pt.x, y: 2))
                        path.addLine(to: CGPoint(x: pt.x, y: baselineY))
                    }
                    .stroke(
                        lineColor.opacity(0.7),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 2])
                    )
                    Circle()
                        .fill(lineColor)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(theme.cardFill, lineWidth: 1.5))
                        .position(pt)
                }

                // 24 列透明悬停捕捉条
                HStack(spacing: 0) {
                    ForEach(0..<points.count, id: \.self) { idx in
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    hoveredChartIndex = idx
                                } else if hoveredChartIndex == idx {
                                    hoveredChartIndex = nil
                                }
                            }
                    }
                }
            }
        }
        .frame(height: 36)
    }

    private func singleAgentDailyBarChart(points: [HourlyDailyPoint], color: Color) -> some View {
        let maxVal = max(points.map(\.total).max() ?? 0, 1)
        let corner = CGFloat(min(theme.barRadius, 2))
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(points.enumerated()), id: \.offset) { index, pt in
                let barH: CGFloat = pt.total == 0
                    ? 2
                    : max(4, 34 * CGFloat(pt.total) / CGFloat(maxVal))
                let isDimmed = hoveredChartIndex != nil && hoveredChartIndex != index
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(pt.total == 0 ? theme.columnTrack : color)
                        .frame(height: barH)
                        .opacity(isDimmed ? 0.35 : 1)
                }
                .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .bottom)
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        hoveredChartIndex = index
                    } else if hoveredChartIndex == index {
                        hoveredChartIndex = nil
                    }
                }
            }
        }
        .frame(height: 36)
    }

    /// 单 Agent C3 「Token 构成」带: 4pt 四段堆叠条 + 单行四元数值.
    private func tokenCompositionStrip(
        _ composition: HourlyTokenComposition,
        agentID: String
    ) -> some View {
        let total = max(composition.total, 1)
        let values: [(kind: TokenPartKind, value: Int, text: String)] = [
            (.input, composition.input, composition.inputText),
            (.output, composition.output, composition.outputText),
            (.cacheRead, composition.cacheRead, composition.cacheReadText),
            (.cacheCreation, composition.cacheCreation, composition.cacheCreationText),
        ]
        let hoveredItem = hoveredTokenPart.flatMap { kind in
            values.first(where: { $0.kind == kind })
        }

        return VStack(alignment: .leading, spacing: 3.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                sectionEyebrow(theme.usesInstrumentType ? "TOKEN MIX" : "Token 构成")
                Spacer(minLength: 4)
                Text(
                    hoveredItem.map {
                        "\($0.kind.fullLabel) · \($0.text) (\(Self.sharePercentText(Double($0.value) / Double(total))))"
                    } ?? (theme.usesInstrumentType ? "4-PART SPLIT" : "输入 / 输出 / 缓存")
                )
                .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                .monospacedDigit()
                .foregroundStyle(hoveredItem != nil ? theme.primary : theme.tertiary)
                .lineLimit(1)
            }

            // 4pt 四段堆叠构成条
            GeometryReader { proxy in
                let gap: CGFloat = theme.usesInstrumentType ? 1.5 : 2
                let nonZero = values.filter { $0.value > 0 }
                let totalGap = gap * CGFloat(max(nonZero.count - 1, 0))
                let usable = max(proxy.size.width - totalGap, 1)
                HStack(spacing: gap) {
                    if nonZero.isEmpty {
                        RoundedRectangle(cornerRadius: CGFloat(min(theme.barRadius, 2)), style: .continuous)
                            .fill(theme.shareTrack)
                            .frame(maxWidth: .infinity, maxHeight: 4)
                    } else {
                        ForEach(nonZero, id: \.kind) { item in
                            let share = Double(item.value) / Double(total)
                            let isDimmed = hoveredTokenPart != nil && hoveredTokenPart != item.kind
                            RoundedRectangle(cornerRadius: CGFloat(min(theme.barRadius, 2)), style: .continuous)
                                .fill(theme.shareColor(agentID, index: item.kind.tierIndex))
                                .frame(width: max(3, usable * share), height: 4)
                                .opacity(isDimmed ? 0.28 : 1)
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    if hovering {
                                        hoveredTokenPart = item.kind
                                    } else if hoveredTokenPart == item.kind {
                                        hoveredTokenPart = nil
                                    }
                                }
                        }
                    }
                }
            }
            .frame(height: 4)

            // 单行四元数值
            HStack(spacing: 0) {
                ForEach(Array(values.enumerated()), id: \.element.kind) { index, item in
                    if index > 0 { Spacer(minLength: 4) }
                    let isHl = hoveredTokenPart == item.kind
                    HStack(spacing: 3.5) {
                        RoundedRectangle(cornerRadius: theme.usesInstrumentType ? 0 : 1.5, style: .continuous)
                            .fill(theme.shareColor(agentID, index: item.kind.tierIndex))
                            .frame(width: 5, height: 5)
                        Text(item.kind.shortLabel)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5)))
                            .foregroundStyle(isHl ? theme.primary : theme.tertiary)
                        Text(item.text)
                            .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(isHl ? theme.display : theme.primary)
                    }
                    .opacity(hoveredTokenPart != nil && !isHl ? 0.45 : 1)
                    .lineLimit(1)
                    .fixedSize()
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            hoveredTokenPart = item.kind
                        } else if hoveredTokenPart == item.kind {
                            hoveredTokenPart = nil
                        }
                    }
                }
            }
        }
    }

    /// 单 Agent C3 「模型分布」: 全宽紧凑单行 (模型名 + 内联细条 + 占比 + Token + 费用).
    private func fullWidthModelsSection(_ models: [DistributionBar], agentID: String) -> some View {
        VStack(alignment: .leading, spacing: 3.5) {
            HStack(alignment: .firstTextBaseline) {
                sectionEyebrow(theme.usesInstrumentType ? "MODELS" : "模型分布")
                Spacer(minLength: 6)
                Text("\(models.count) 个模型")
                    .font(theme.font(.agentAxis, instrument: NothingFont.mono(8.5)))
                    .foregroundStyle(theme.tertiary)
            }
            VStack(spacing: 2) {
                ForEach(Array(models.enumerated()), id: \.offset) { index, bar in
                    HStack(spacing: 6) {
                        Text(bar.name)
                            .font(theme.font(.agentRow, instrument: NothingFont.mono(9.5)))
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: 106, alignment: .leading)
                            .help(bar.name)
                        inlineProgressBar(
                            share: bar.share,
                            color: theme.shareColor(agentID, index: index),
                            height: 3
                        )
                        .frame(maxWidth: .infinity)
                        Text(Self.sharePercentText(bar.share))
                            .font(theme.font(.agentRowStrong, instrument: NothingFont.mono(9.5, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(theme.primary)
                            .frame(width: 26, alignment: .trailing)
                        Text(bar.totalText)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                            .monospacedDigit()
                            .foregroundStyle(theme.secondary)
                            .frame(width: 34, alignment: .trailing)
                        Text(bar.costText ?? "—")
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(9)))
                            .monospacedDigit()
                            .foregroundStyle(bar.costText != nil ? theme.tertiary : theme.tertiary.opacity(0.6))
                            .frame(width: 38, alignment: .trailing)
                    }
                    .frame(height: 16)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
