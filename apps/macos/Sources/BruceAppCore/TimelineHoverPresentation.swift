import CoreGraphics
import Foundation

/// 时序趋势图内悬浮卡片、绘区均值角标防碰撞与模型曲线呈现层去重配色纯逻辑 (C290).
///
/// 保持纯值无 SwiftUI / AppKit 依赖, 供 `TimelineChartCard` 消费并由 XCTest 直接锁定契约,
/// 不改动 `WorkbenchAnalytics` 跨端数据对拍口径.
package enum TimelineHoverPresentation {

    // MARK: - 1. 模型曲线呈现层去重配色与浅色对比保护

    /// 高区分度备选色板 (用于同厂多模型在时序图中撞色时自动换档).
    private static let distinctPaletteHex: [String] = [
        "#30D158", // 绿
        "#4C9CFF", // 蓝
        "#F97352", // 珊瑚橙
        "#C084FC", // 紫
        "#2DD4EC", // 青
        "#F59E0B", // 琥珀
        "#EC4899", // 玫红
        "#14B8A6", // 蓝绿
    ]

    /// 为当前可见系列分配呈现层颜色:
    /// - 仅在 `isModelMode == true` 时对同色系冲突 (如双 Gemini 同为 `#1A73E8` 或相邻高相似度蓝) 自动换档;
    /// - 浅色模式下拦截纯白/极浅色 (如 Grok `#FFFFFF`), 替换为高对比深石板色 `#475569`;
    /// - 保持确定性顺序: 首条保留原色, 冲突项按序列顺次取未占用高对比色.
    package static func resolveSeriesColorHexes(
        series: [AnalyticsChartSeriesMeta],
        isModelMode: Bool,
        isLightAppearance: Bool
    ) -> [String: String] {
        var result: [String: String] = [:]
        var usedRGB: [(r: Int, g: Int, b: Int)] = []

        for meta in series {
            var candidate = normalizedHex(meta.colorHex)
            if isLightAppearance && isTooLightForLightSurface(candidate) {
                candidate = "#475569"
            }

            if isModelMode {
                let rgb = parseRGB(candidate)
                if usedRGB.contains(where: { colorDistanceSq($0, rgb) < 5_400 }) {
                    // 从高区分度色板中挑一个与已占用色距离最远且适配当前明暗外观的颜色
                    if let replacement = distinctPaletteHex.first(where: { hex in
                        let norm = normalizedHex(hex)
                        if isLightAppearance && isTooLightForLightSurface(norm) { return false }
                        let cRgb = parseRGB(norm)
                        return !usedRGB.contains(where: { colorDistanceSq($0, cRgb) < 5_400 })
                    }) {
                        candidate = normalizedHex(replacement)
                    }
                }
                usedRGB.append(parseRGB(candidate))
            }

            result[meta.key] = candidate
        }
        return result
    }

    private static func normalizedHex(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("#") ? trimmed.uppercased() : "#\(trimmed.uppercased())"
    }

    private static func parseRGB(_ hex: String) -> (r: Int, g: Int, b: Int) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard clean.count == 6, let val = Int(clean, radix: 16) else { return (128, 128, 128) }
        return ((val >> 16) & 0xFF, (val >> 8) & 0xFF, val & 0xFF)
    }

    private static func isTooLightForLightSurface(_ hex: String) -> Bool {
        let (r, g, b) = parseRGB(hex)
        // WCAG 相对亮度近似: > 225 在纯白卡片上几乎不可见
        let luma = 0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)
        return luma > 225.0
    }

    private static func colorDistanceSq(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int)) -> Int {
        let dr = a.r - b.r
        let dg = a.g - b.g
        let db = a.b - b.b
        return dr * dr + dg * dg + db * db
    }

    // MARK: - 2. 图内悬浮用量卡明细组装 (零估算、当日降序、差额核平)

    package struct BreakdownRow: Equatable, Sendable, Identifiable {
        package let id: String
        package let name: String
        package let colorHex: String
        package let valueText: String
        package let shareText: String
        package let isMuted: Bool
    }

    package struct MetricLine: Equatable, Sendable, Identifiable {
        package var id: String { label }
        package let label: String
        package let valueText: String
        package let tone: Tone

        package enum Tone: Equatable, Sendable {
            case normal
            case positive
            case warm
        }
    }

    package struct HoverCardContent: Equatable, Sendable {
        package let label: String
        package let isPeak: Bool
        package let primaryValueText: String
        package let secondaryCostText: String?
        package let isPrimaryCost: Bool
        package let emptyText: String?
        package let breakdownRows: [BreakdownRow]
        package let footerMetric: MetricLine?
        package let costMetrics: [MetricLine]
    }

    package static func buildHoverContent(
        point: AnalyticsTimelinePoint,
        allPoints: [AnalyticsTimelinePoint],
        mode: AnalyticsChartSeriesMode,
        granularity: AnalyticsTimelineGranularity,
        series: [AnalyticsChartSeriesMeta],
        resolvedColors: [String: String],
        isPeak: Bool,
        maxVisibleRows: Int = 5
    ) -> HoverCardContent {
        let emptyLabel = granularity == .hour ? "该时段无活跃用量" : "当日无活跃用量"

        if mode == .cost {
            let avgCost = allPoints.isEmpty
                ? 0.0
                : allPoints.reduce(0.0) { $0 + $1.costUsd } / Double(allPoints.count)
            let primaryText = point.costUsd > 0 ? formatCost(point.costUsd) : "—"
            if point.totalTokens == 0 && point.costUsd == 0 {
                return HoverCardContent(
                    label: point.label,
                    isPeak: false,
                    primaryValueText: "—",
                    secondaryCostText: nil,
                    isPrimaryCost: true,
                    emptyText: emptyLabel,
                    breakdownRows: [],
                    footerMetric: nil,
                    costMetrics: []
                )
            }
            let avgPer1M: String = (point.totalTokens > 0 && point.costUsd > 0)
                ? String(format: "$%.2f", point.costUsd / (Double(point.totalTokens) / 1_000_000.0))
                : "—"
            let deltaLabel: String = {
                switch granularity {
                case .hour: return "较时均"
                case .day: return "较日均"
                case .month: return "较月均"
                }
            }()
            let deltaLine: MetricLine
            if avgCost > 0 && point.costUsd > 0 {
                let pct = Int((((point.costUsd - avgCost) / avgCost) * 100.0).rounded())
                let sign = pct >= 0 ? "+" : ""
                deltaLine = MetricLine(
                    label: deltaLabel,
                    valueText: "\(sign)\(pct)%",
                    tone: pct >= 0 ? .warm : .positive
                )
            } else {
                deltaLine = MetricLine(label: deltaLabel, valueText: "—", tone: .normal)
            }
            return HoverCardContent(
                label: point.label,
                isPeak: isPeak && point.costUsd > 0,
                primaryValueText: primaryText,
                secondaryCostText: nil,
                isPrimaryCost: true,
                emptyText: nil,
                breakdownRows: [],
                footerMetric: nil,
                costMetrics: [
                    MetricLine(label: "总用量", valueText: PanelFormat.tokenCount(point.totalTokens), tone: .normal),
                    MetricLine(label: "每 1M 均价", valueText: avgPer1M, tone: .normal),
                    deltaLine,
                ]
            )
        }

        // Token 类维度 (Agent / 模型 / Token 构成)
        let activeEntries: [(key: String, name: String, colorHex: String, value: Int)] = series.compactMap { meta in
            let val = point.seriesValues[meta.key] ?? 0
            guard val > 0 else { return nil }
            let color = resolvedColors[meta.key] ?? meta.colorHex
            return (key: meta.key, name: meta.name, colorHex: color, value: val)
        }.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }

        let secondaryCost = point.costUsd > 0 ? formatCost(point.costUsd) : nil

        if activeEntries.isEmpty && point.totalTokens == 0 {
            return HoverCardContent(
                label: point.label,
                isPeak: false,
                primaryValueText: "0",
                secondaryCostText: nil,
                isPrimaryCost: false,
                emptyText: emptyLabel,
                breakdownRows: [],
                footerMetric: nil,
                costMetrics: []
            )
        }

        var rows: [BreakdownRow] = []
        let shownEntries = Array(activeEntries.prefix(maxVisibleRows))
        for item in shownEntries {
            rows.append(BreakdownRow(
                id: item.key,
                name: item.name,
                colorHex: item.colorHex,
                valueText: PanelFormat.tokenCount(item.value),
                shareText: formatShare(item.value, total: point.totalTokens),
                isMuted: false
            ))
        }

        // 超过 maxVisibleRows 的项 (如 7 个 Agent) 或 模型模式 Top 5 以外的剩余差额核平
        if activeEntries.count > maxVisibleRows {
            let overflow = activeEntries.dropFirst(maxVisibleRows)
            let overflowSum = overflow.reduce(0) { $0 + $1.value }
            if overflowSum > 0 {
                rows.append(BreakdownRow(
                    id: "__overflow__",
                    name: "其余 \(overflow.count) 项",
                    colorHex: "#8E8E93",
                    valueText: PanelFormat.tokenCount(overflowSum),
                    shareText: formatShare(overflowSum, total: point.totalTokens),
                    isMuted: true
                ))
            }
        } else if mode == .byModel {
            let shownSum = shownEntries.reduce(0) { $0 + $1.value }
            if shownSum > 0 && point.totalTokens > shownSum {
                let remainder = point.totalTokens - shownSum
                rows.append(BreakdownRow(
                    id: "__other_models__",
                    name: "其他模型",
                    colorHex: "#8E8E93",
                    valueText: PanelFormat.tokenCount(remainder),
                    shareText: formatShare(remainder, total: point.totalTokens),
                    isMuted: true
                ))
            }
        }

        var footerMetric: MetricLine? = nil
        if mode == .byTokenType {
            let input = point.seriesValues["type_input"] ?? 0
            let cache = point.seriesValues["type_cache"] ?? 0
            let denom = input + cache
            let hitText = denom > 0
                ? String(format: "%.1f%%", (Double(cache) / Double(denom)) * 100.0)
                : "—"
            footerMetric = MetricLine(label: "缓存命中率", valueText: hitText, tone: .positive)
        }

        return HoverCardContent(
            label: point.label,
            isPeak: isPeak && point.totalTokens > 0,
            primaryValueText: PanelFormat.tokenCount(point.totalTokens),
            secondaryCostText: secondaryCost,
            isPrimaryCost: false,
            emptyText: rows.isEmpty ? emptyLabel : nil,
            breakdownRows: rows,
            footerMetric: footerMetric,
            costMetrics: []
        )
    }

    /// 绘区右上角均值微标文案 (随时间粒度与费用/Token 维度自适应).
    package static func plotAverageBadgeText(
        points: [AnalyticsTimelinePoint],
        mode: AnalyticsChartSeriesMode,
        granularity: AnalyticsTimelineGranularity
    ) -> (prefix: String, value: String)? {
        guard !points.isEmpty else { return nil }
        let prefix: String = {
            switch granularity {
            case .hour: return "时均"
            case .day: return "日均"
            case .month: return "月均"
            }
        }()
        if mode == .cost {
            let avg = points.reduce(0.0) { $0 + $1.costUsd } / Double(points.count)
            return (prefix, formatCost(avg))
        } else {
            let avg = points.reduce(0) { $0 + $1.totalTokens } / points.count
            return (prefix, PanelFormat.tokenCount(avg))
        }
    }

    private static func formatShare(_ value: Int, total: Int) -> String {
        guard total > 0, value > 0 else { return "0%" }
        let pct = Int(((Double(value) / Double(total)) * 100.0).rounded())
        return pct < 1 ? "<1%" : "\(pct)%"
    }

    private static func formatCost(_ usd: Double) -> String {
        if usd <= 0 { return "$0.00" }
        if usd < 1.0 { return String(format: "$%.4f", usd) }
        return String(format: "$%.2f", usd)
    }

    // MARK: - 3. 浮卡智能定位与右上角均值微标防碰撞

    package struct PlacementResult: Equatable, Sendable {
        package let origin: CGPoint
        package let flippedToLeft: Bool
        package let overlapsAverageBadge: Bool
    }

    /// 计算图内悬浮卡片左上角坐标 (相对绘区 plotRect 坐标系):
    /// - 优先放在虚线右侧 (`crosshairX + gap`); 右侧放不下时自动翻到左侧 (`crosshairX - gap - cardSize.width`);
    /// - 水平钳制在 `[plotRect.minX + edgeInset, plotRect.maxX - cardSize.width - edgeInset]`, 不遮挡 Y 轴;
    /// - 垂直以指针 Y 轻柔跟随并严格钳制在 `[plotRect.minY + edgeInset, plotRect.maxY - cardSize.height - edgeInset]`, 不遮挡 X 轴峰值胶囊;
    /// - 同步检测是否与绘区右上角均值微标碰撞, 供调用方淡出角标.
    package static func computeCardPlacement(
        crosshairX: CGFloat,
        pointerY: CGFloat,
        cardSize: CGSize,
        plotRect: CGRect,
        avgBadgeSize: CGSize,
        gap: CGFloat = 12,
        edgeInset: CGFloat = 4
    ) -> PlacementResult {
        var left = crosshairX + gap
        var flipped = false
        if left + cardSize.width > plotRect.maxX - edgeInset {
            left = crosshairX - gap - cardSize.width
            flipped = true
        }
        let minLeft = plotRect.minX + edgeInset
        let maxLeft = max(minLeft, plotRect.maxX - cardSize.width - edgeInset)
        left = min(max(left, minLeft), maxLeft)

        let minTop = plotRect.minY + edgeInset
        let maxTop = max(minTop, plotRect.maxY - cardSize.height - edgeInset)
        let idealTop = pointerY - cardSize.height * 0.42
        let top = min(max(idealTop, minTop), maxTop)

        let badgeRect = CGRect(
            x: plotRect.maxX - avgBadgeSize.width - 6,
            y: plotRect.minY + 4,
            width: avgBadgeSize.width,
            height: avgBadgeSize.height
        ).insetBy(dx: -6, dy: -6)
        let cardRect = CGRect(x: left, y: top, width: cardSize.width, height: cardSize.height)
        let overlaps = avgBadgeSize.width > 0 && avgBadgeSize.height > 0 && cardRect.intersects(badgeRect)

        return PlacementResult(
            origin: CGPoint(x: left, y: top),
            flippedToLeft: flipped,
            overlapsAverageBadge: overlaps
        )
    }
}
