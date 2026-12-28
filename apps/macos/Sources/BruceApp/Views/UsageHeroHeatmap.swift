import AppKit
import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 热力图悬停模型与 P1 详细浮泡

struct HoveredHeatmapCell: Equatable {
    let cell: UsageHeatmapCell
    let column: Int
    let row: Int
    let center: CGPoint
    let cellSide: CGFloat
    let gridSize: CGSize
    let isToday: Bool
}

struct HeatmapGridView: View {
    let weeks: [UsageHeatmapWeek]
    let panelVisible: Bool
    let motionSuppressed: Bool
    let revealGeneration: Int
    @Binding var hoveredCell: HoveredHeatmapCell?

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HeatmapGridLayout(
            columns: weeks.count,
            rows: 7,
            spacing: HeatmapLayerView.spacing,
            edgeInset: HeatmapLayerView.edgeInset
        ) {
            HeatmapLayerGrid(
                weeks: weeks,
                theme: theme,
                panelVisible: panelVisible,
                motionSuppressed: motionSuppressed,
                revealGeneration: revealGeneration,
                onHoverChange: { hovered in
                    hoveredCell = hovered
                }
            )
        }
        .overlay(alignment: .topLeading) {
            if let hovered = hoveredCell {
                heatmapPopover(for: hovered)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(motionSuppressed ? nil : .easeOut(duration: 0.12), value: hoveredCell?.cell.date)
    }

    /// P1 详细浮泡: 水平钳制防左右裁切, 顶两行 (row <= 1) 自动翻转至格下方防顶裁切.
    private func heatmapPopover(for hovered: HoveredHeatmapCell) -> some View {
        let popoverWidth: CGFloat = 204
        let halfW = popoverWidth / 2
        let clampedX = min(
            max(halfW, hovered.center.x),
            max(halfW, hovered.gridSize.width - halfW)
        )
        let flipBelow = hovered.row <= 1
        let anchorY = flipBelow
            ? hovered.center.y + hovered.cellSide / 2 + 8
            : hovered.center.y - hovered.cellSide / 2 - 8
        let cell = hovered.cell
        let weekday = Self.weekdayText(for: cell.date)
        let hasBreakdown = cell.total > 0 && (cell.input > 0 || cell.output > 0 || cell.cacheHitRateText != nil)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(weekday.isEmpty ? cell.date : "\(cell.date) · \(weekday)")
                    .font(theme.font(.microNumber, instrument: NothingFont.mono(9.5)))
                    .foregroundStyle(theme.secondary)
                Spacer(minLength: 4)
                if hovered.isToday {
                    Text("今天")
                        .font(theme.font(.captionNumberStrong, instrument: NothingFont.mono(8.5, weight: .bold)))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            theme.accent.opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(cell.total > 0 ? "\(PanelFormat.tokenCount(cell.total)) tokens" : "当日无记录")
                    .font(theme.font(.figure, instrument: NothingFont.mono(12.5, weight: .bold)))
                    .monospacedDigit()
                    .foregroundStyle(theme.display)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let costText = cell.costText {
                    Text(costText)
                        .font(theme.font(.microNumberStrong, instrument: NothingFont.mono(10, weight: .semibold)))
                        .monospacedDigit()
                        .foregroundStyle(theme.statusOK)
                        .lineLimit(1)
                }
            }

            if hasBreakdown {
                Rectangle()
                    .fill(theme.border)
                    .frame(height: 1)
                HStack(spacing: 0) {
                    Text("入 \(PanelFormat.tokenCount(cell.input))")
                    Spacer(minLength: 4)
                    Text("出 \(PanelFormat.tokenCount(cell.output))")
                    if let hit = cell.cacheHitRateText {
                        Spacer(minLength: 4)
                        Text("命中 \(hit)")
                    }
                }
                .font(theme.font(.captionNumber, instrument: NothingFont.mono(8.5)))
                .monospacedDigit()
                .foregroundStyle(theme.tertiary)
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: popoverWidth, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(theme.panelFill)
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(theme.cardFill)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(theme.borderStrong, lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.52 : 0.16),
            radius: 12,
            y: 4
        )
        .fixedSize(horizontal: false, vertical: true)
        .alignmentGuide(.top) { d in
            flipBelow ? -anchorY : d[.bottom] - anchorY
        }
        .alignmentGuide(.leading) { _ in
            -(clampedX - halfW)
        }
    }

    private static let dateParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    private static func weekdayText(for dateKey: String) -> String {
        guard let date = dateParser.date(from: dateKey) else { return "" }
        let idx = Calendar.current.component(.weekday, from: date) - 1
        guard weekdays.indices.contains(idx) else { return "" }
        return weekdays[idx]
    }
}

/// 把格子配色按当前外观解析成 CGColor 交给图层宿主 (C179 / T55).
private struct HeatmapLayerGrid: NSViewRepresentable {
    let weeks: [UsageHeatmapWeek]
    let theme: ThemeSpec
    let panelVisible: Bool
    let motionSuppressed: Bool
    let revealGeneration: Int
    let onHoverChange: (HoveredHeatmapCell?) -> Void

    func makeNSView(context: Context) -> HeatmapLayerView {
        let view = HeatmapLayerView()
        view.onHoverChange = onHoverChange
        return view
    }

    func updateNSView(_ view: HeatmapLayerView, context: Context) {
        view.onHoverChange = onHoverChange
        var cells: [HeatmapLayerView.Cell] = []
        let totalCount = weeks.count * 7
        for (column, week) in weeks.enumerated() {
            for (row, cell) in week.cells.enumerated() {
                let idx = column * 7 + row
                cells.append(HeatmapLayerView.Cell(
                    column: column,
                    row: row,
                    color: UsageHeroCard.heatmapColor(level: cell?.level ?? 0, theme: theme)
                        .resolve(in: context.environment).cgColor,
                    data: cell,
                    isToday: idx == totalCount - 1
                ))
            }
        }
        let accentCG = theme.accent.resolve(in: context.environment).cgColor
        let heatCG = theme.heatFill.resolve(in: context.environment).cgColor
        view.update(
            columns: weeks.count,
            cells: cells,
            cornerRadius: theme.heatCellRadius,
            accentColor: accentCG,
            heatColor: heatCG,
            panelVisible: panelVisible,
            motionSuppressed: motionSuppressed,
            revealGeneration: revealGeneration
        )
    }
}

// MARK: - 热力图网格尺寸

/// 热力图网格尺寸 (C179 / T55): 宽度撑满, 内含对称 edgeInset 容纳首末列悬停放大描边与今日脉动光环不被卡片 .clipped() 裁切.
private struct HeatmapGridLayout: Layout {
    let columns: Int
    let rows: Int
    let spacing: CGFloat
    let edgeInset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard columns > 0, rows > 0 else { return .zero }
        let width = proposal.width ?? (CGFloat(columns) * 10 + spacing * CGFloat(columns - 1) + edgeInset * 2)
        let usableWidth = max(0, width - edgeInset * 2)
        let side = max(0, (usableWidth - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return CGSize(
            width: width,
            height: side * CGFloat(rows) + spacing * CGFloat(rows - 1) + edgeInset * 2
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

// MARK: - 热力图格子图层宿主 (C179 / T55: 单宿主 CALayer + NSTrackingArea + A1 轻动效)

/// 热力图格子图层宿主: 每格一个纯色 CALayer, 列等宽正方形、边缘对齐像素网格;
/// T55 新增指针悬停追踪 (P1 详情浮泡) 与受 panelVisible/motionSuppressed 门控的 A1 轻动效
/// (一次性对角波浪入场 + 仅今日末格单层脉冲光环), 严禁全图 182 格常驻呼吸循环.
final class HeatmapLayerView: NSView {
    struct Cell: Equatable {
        let column: Int
        let row: Int
        let color: CGColor
        let data: UsageHeatmapCell?
        let isToday: Bool
    }

    static let spacing: CGFloat = 3
    /// 四边内部安全留白: 容纳首末列/首末行 1.32x 悬停描边 (约 1.5pt) 与今日 1.70x 脉动光环 (约 3.3pt),
    /// 彻底避免被外层 UsageHeroCard.clipped() 裁切右边框或左边框.
    static let edgeInset: CGFloat = 3.5

    var onHoverChange: ((HoveredHeatmapCell?) -> Void)?

    private var columns = 0
    private var cells: [Cell] = []
    private var cellLayers: [CALayer] = []
    private let todayPulseLayer = CALayer()
    private var cornerRadius: CGFloat = 0
    private var accentColor: CGColor = NSColor.controlAccentColor.cgColor
    private var heatColor: CGColor = NSColor.controlAccentColor.cgColor
    private var panelVisible = true
    private var motionSuppressed = false
    private var lastRevealGeneration = 0
    private var hoveredIndex: Int? = nil
    private var hoverTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        todayPulseLayer.isHidden = true
        todayPulseLayer.zPosition = -1
        layer?.addSublayer(todayPulseLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("HeatmapLayerView does not support NSCoder initialization")
    }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopAllAnimations()
            clearHover()
        } else {
            updateTodayPulse()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateHover(at: point)
    }

    override func mouseEntered(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateHover(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        clearHover()
    }

    func update(
        columns: Int,
        cells: [Cell],
        cornerRadius: CGFloat,
        accentColor: CGColor,
        heatColor: CGColor,
        panelVisible: Bool,
        motionSuppressed: Bool,
        revealGeneration: Int
    ) {
        let dataChanged = columns != self.columns
            || cells != self.cells
            || cornerRadius != self.cornerRadius
        let generationChanged = revealGeneration != self.lastRevealGeneration
        let visibilityOrMotionChanged = panelVisible != self.panelVisible
            || motionSuppressed != self.motionSuppressed

        self.accentColor = accentColor
        self.heatColor = heatColor
        self.panelVisible = panelVisible
        self.motionSuppressed = motionSuppressed

        if dataChanged {
            let previousCells = self.cells
            let rebuilt = cells.count != cellLayers.count
            let changedIndices: Set<Int>
            if !rebuilt,
               !generationChanged,
               panelVisible,
               !motionSuppressed
            {
                changedIndices = UsageMetricAnimator.changedHeatmapCellIndices(
                    previous: previousCells.map(\.data),
                    current: cells.map(\.data)
                )
            } else {
                changedIndices = []
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if rebuilt {
                cellLayers.forEach { $0.removeFromSuperlayer() }
                cellLayers = cells.map { _ in CALayer() }
                cellLayers.forEach { layer?.addSublayer($0) }
                hoveredIndex = nil
            }
            for (index, cell) in cells.enumerated() {
                let cellLayer = cellLayers[index]
                cellLayer.backgroundColor = cell.color
                cellLayer.opacity = 1
                cellLayer.cornerRadius = cornerRadius
                cellLayer.cornerCurve = .continuous
            }
            CATransaction.commit()

            self.columns = columns
            self.cells = cells
            self.cornerRadius = cornerRadius
            needsLayout = true
            layoutSubtreeIfNeeded()

            if !changedIndices.isEmpty {
                animateChangedCells(changedIndices, previousCells: previousCells)
            }
        }

        if !panelVisible || motionSuppressed {
            stopAllAnimations()
            if !panelVisible {
                clearHover()
            }
            self.lastRevealGeneration = revealGeneration
            return
        }

        if generationChanged {
            self.lastRevealGeneration = revealGeneration
            playWaveEntrance()
        }

        if dataChanged || visibilityOrMotionChanged || generationChanged {
            updateTodayPulse()
        }
    }

    override func layout() {
        super.layout()
        guard columns > 0, cellLayers.count == cells.count else { return }
        let gridRect = bounds.insetBy(dx: Self.edgeInset, dy: Self.edgeInset)
        guard gridRect.width > 0, gridRect.height > 0 else { return }
        let scale = max(window?.backingScaleFactor ?? 2, 1)
        let side = (gridRect.width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (cellLayer, cell) in zip(cellLayers, cells) {
            let x = gridRect.minX + CGFloat(cell.column) * (side + Self.spacing)
            let y = gridRect.minY + CGFloat(cell.row) * (side + Self.spacing)
            let frame = CGRect(
                x: snap(x),
                y: snap(y),
                width: snap(x + side) - snap(x),
                height: snap(y + side) - snap(y)
            )
            cellLayer.frame = frame
            if cell.isToday {
                todayPulseLayer.frame = frame
                todayPulseLayer.cornerRadius = cornerRadius
                todayPulseLayer.cornerCurve = .continuous
            }
        }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    // MARK: 悬停命中与图层高亮

    private func updateHover(at point: NSPoint) {
        let gridRect = bounds.insetBy(dx: Self.edgeInset, dy: Self.edgeInset)
        guard columns > 0, !cells.isEmpty, gridRect.width > 0, gridRect.height > 0, gridRect.contains(point) else {
            clearHover()
            return
        }
        let side = (gridRect.width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)
        let pitch = side + Self.spacing
        guard pitch > 0 else { return }

        let col = Int(floor((point.x - gridRect.minX) / pitch))
        let row = Int(floor((point.y - gridRect.minY) / pitch))
        guard col >= 0, col < columns, row >= 0, row < 7 else {
            clearHover()
            return
        }
        let index = col * 7 + row
        guard cells.indices.contains(index), let data = cells[index].data else {
            clearHover()
            return
        }

        if hoveredIndex != index {
            applyHoverVisual(oldIndex: hoveredIndex, newIndex: index)
            hoveredIndex = index
            updateTodayPulse()
            let frame = cellLayers[index].frame
            onHoverChange?(HoveredHeatmapCell(
                cell: data,
                column: col,
                row: row,
                center: CGPoint(x: frame.midX, y: frame.midY),
                cellSide: frame.width,
                gridSize: bounds.size,
                isToday: cells[index].isToday
            ))
        }
    }

    private func clearHover() {
        guard let old = hoveredIndex else { return }
        applyHoverVisual(oldIndex: old, newIndex: nil)
        hoveredIndex = nil
        updateTodayPulse()
        onHoverChange?(nil)
    }

    private func applyHoverVisual(oldIndex: Int?, newIndex: Int?) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(motionSuppressed ? 0 : 0.14)
        CATransaction.setAnimationTimingFunction(
            CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        )
        if let oldIndex, cellLayers.indices.contains(oldIndex) {
            let layer = cellLayers[oldIndex]
            layer.zPosition = 0
            layer.transform = CATransform3DIdentity
            layer.borderWidth = 0
            layer.borderColor = nil
        }
        if let newIndex, cellLayers.indices.contains(newIndex) {
            let layer = cellLayers[newIndex]
            layer.zPosition = 10
            layer.transform = CATransform3DMakeScale(1.32, 1.32, 1)
            layer.borderWidth = 1.5
            layer.borderColor = accentColor
        }
        CATransaction.commit()
    }

    // MARK: A1 轻动效 (对角波浪入场 + 仅今日末格轻脉动)

    private func playWaveEntrance() {
        guard panelVisible, !motionSuppressed, !cellLayers.isEmpty else { return }
        let now = CACurrentMediaTime()
        let timing = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        for (layer, cell) in zip(cellLayers, cells) {
            layer.removeAnimation(forKey: "t55.waveEntrance")
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0.0
            opacity.toValue = 1.0

            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.48
            scale.toValue = 1.0

            let group = CAAnimationGroup()
            group.animations = [opacity, scale]
            group.duration = 0.28
            group.beginTime = now + Double(cell.column + cell.row) * 0.010
            group.timingFunction = timing
            group.fillMode = .backwards
            group.isRemovedOnCompletion = true
            layer.add(group, forKey: "t55.waveEntrance")
        }
    }

    private func updateTodayPulse() {
        let todayHasUsage = (cells.last?.data?.total ?? 0) > 0
        let shouldPulse = panelVisible
            && !motionSuppressed
            && window != nil
            && hoveredIndex == nil
            && todayHasUsage

        guard shouldPulse else {
            todayPulseLayer.removeAllAnimations()
            todayPulseLayer.isHidden = true
            return
        }

        todayPulseLayer.backgroundColor = heatColor
        todayPulseLayer.isHidden = false
        guard todayPulseLayer.animation(forKey: "t55.todayPulse") == nil else { return }

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 1.70

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.52
        opacity.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [scale, opacity]
        group.duration = 2.6
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        todayPulseLayer.add(group, forKey: "t55.todayPulse")
    }

    private func animateChangedCells(_ indices: Set<Int>, previousCells: [Cell]) {
        guard panelVisible, !motionSuppressed else { return }
        let outCurve = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        let settleCurve = CAMediaTimingFunction(name: .easeInEaseOut)
        for index in indices where cellLayers.indices.contains(index) && previousCells.indices.contains(index) {
            let cellLayer = cellLayers[index]
            let oldColor = previousCells[index].color
            let newColor = cells[index].color

            if oldColor != newColor {
                cellLayer.removeAnimation(forKey: "c295.cellColorUpdate")
                let colorAnim = CABasicAnimation(keyPath: "backgroundColor")
                colorAnim.fromValue = oldColor
                colorAnim.toValue = newColor
                colorAnim.duration = 0.38
                colorAnim.timingFunction = outCurve
                colorAnim.isRemovedOnCompletion = true
                cellLayer.add(colorAnim, forKey: "c295.cellColorUpdate")
            }

            if index != hoveredIndex {
                cellLayer.removeAnimation(forKey: "c295.cellPopUpdate")
                let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
                scaleAnim.values = [1.0, 1.24, 1.0]
                scaleAnim.keyTimes = [0.0, 0.35, 1.0]
                scaleAnim.timingFunctions = [outCurve, settleCurve]
                scaleAnim.duration = 0.40
                scaleAnim.isRemovedOnCompletion = true
                cellLayer.add(scaleAnim, forKey: "c295.cellPopUpdate")
            }
        }
    }

    private func stopAllAnimations() {
        for layer in cellLayers {
            layer.removeAllAnimations()
        }
        todayPulseLayer.removeAllAnimations()
        todayPulseLayer.isHidden = true
    }
}
