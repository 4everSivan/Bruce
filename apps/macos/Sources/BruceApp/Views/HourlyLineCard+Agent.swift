import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension HourlyLineCard {
    // MARK: - 单 Agent 聚焦页（身份行 + 3-KPI + 24时/14日趋势 + M1 单 Agent Top-10 模型）

    func singleAgentCabin(_ agent: HourlyAgentRow) -> some View {
        let color = theme.agentColor(agent.agentID)
        let tokenAccent = theme.usesInstrumentType ? theme.accent : theme.display

        return VStack(alignment: .leading, spacing: 8) {
            identityHeaderRow(
                title: agent.name,
                pillText: "占 \(Self.sharePercentText(agent.share))"
            )

            kpiThreeRow(
                tokenLabel: theme.usesInstrumentType ? "TOTAL" : "今日用量",
                tokenValue: agent.todayTotal,
                tokenText: agent.todayTotalText,
                tokenAccent: tokenAccent,
                costLabel: theme.usesInstrumentType ? "TOTAL COST" : "估算费用",
                costText: agent.costText,
                cacheLabel: theme.usesInstrumentType ? "AVG CACHE" : "缓存命中",
                cacheText: agent.tokenComposition.cacheHitRateText,
                cacheRate: agent.tokenComposition.cacheHitRate
            )

            singleAgentTrendSection(agent, color: color)

            if !agent.models.isEmpty {
                hairlineDivider
                modelsListSection(agent.models, colorAgentID: agent.agentID)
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

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                if let hovered = hoveredReadout {
                    HStack(spacing: 4) {
                        Text(hovered.label)
                            .font(theme.font(.agentMeta, instrument: NothingFont.mono(8.5, weight: .bold)))
                            .fontWeight(.semibold)
                            .foregroundStyle(color)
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

            if is24h {
                singleAgentAreaChart(points: hours24, agentID: agent.agentID)
            } else {
                singleAgentDailyBarChart(points: daily, color: color)
            }

            chartAxisRow
        }
    }

    /// 38pt 单 Agent 24h 面积折线图 (纯 Path 绘制 + 24 列透明悬停区, 零 Swift Charts 折叠副作用).
    private func singleAgentAreaChart(points: [Int], agentID: String) -> some View {
        let maxVal = max(points.max() ?? 0, 1)
        let lineColor = theme.lineColor(agentID)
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
                                lineColor.opacity(colorScheme == .dark ? 0.28 : 0.20),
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
        .frame(height: 38)
    }

    private func singleAgentDailyBarChart(points: [HourlyDailyPoint], color: Color) -> some View {
        let maxVal = max(points.map(\.total).max() ?? 0, 1)
        let corner = CGFloat(min(theme.barRadius, 2))
        let barAnimation: Animation? = allowsDataUpdateAnimation
            ? .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38)
            : nil

        return HStack(alignment: .bottom, spacing: 3.5) {
            ForEach(Array(points.enumerated()), id: \.offset) { index, pt in
                let barH: CGFloat = pt.total == 0
                    ? 2
                    : max(4, 35 * CGFloat(pt.total) / CGFloat(maxVal))
                let isDimmed = hoveredChartIndex != nil && hoveredChartIndex != index
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(pt.total == 0 ? theme.columnTrack : color)
                        .frame(height: barH)
                        .animation(barAnimation, value: barH)
                        .opacity(isDimmed ? 0.42 : 1)
                }
                .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38, alignment: .bottom)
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
        .frame(height: 38)
    }
}
