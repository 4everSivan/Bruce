import AppKit
import Foundation
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// 用量卡 (design/03 规则 35 · T55):
/// - Nothing 保持 Doto 点阵大数字、方形小数点与双层辉光回归基线;
/// - 非 Nothing 主题 (原生 / 石墨 / 松绿) 采用已内置 Space Grotesk 大数字、H1 平衡双栏
///   (纵向栈与 Tab 双模式均不渲染左上眉标) 与 T1 主题专属 5 档升温色板;
/// - 四格细分 + 纯静态按月 6 格 + 近半年热力图 (P1 悬停详细浮泡 + A1 波浪入场/今日脉动);
/// - 原卡内模型用量排行已迁至设置中心「模型用量」, 热力图标题行右侧保留「模型排行 →」深链.
/// 颜色、字体与图形样式一律取自 `ThemeSpec`, 不按主题名分支.
struct UsageHeroCard: View {
    let viewModel: UsageHeroViewModel
    /// 卡片收起态 (定稿方案 C 变体 2): 收起时只渲染标题行 + 迷你摘要.
    var isCollapsed: Bool = false
    /// C271: Tab 模式不再渲染卡内标题行 (标题已上移到顶栏); 栈模式保持默认 true.
    var showsHeader: Bool = true
    /// C044 / T55: 面板可见性门控, 隐藏时停止全部热力图图层动画.
    var panelVisible: Bool = true
    /// T55: 点击「模型排行 →」深链直达设置中心「模型用量」页.
    var onOpenModelUsage: (() -> Void)? = nil
    var onToggleCollapse: () -> Void = {}

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed

    /// 展开态正文的自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0
    /// T55: 热力图当前悬停格 (同步驱动 P1 详细浮泡与底部图例档位高亮).
    @State private var hoveredHeatmapCell: HoveredHeatmapCell? = nil
    /// T55 A1: 热力图波浪入场代数; 展开或面板重新可见时递增一次.
    @State private var heatmapRevealGeneration: Int = 1

    init(
        viewModel: UsageHeroViewModel,
        isCollapsed: Bool = false,
        showsHeader: Bool = true,
        panelVisible: Bool = true,
        onOpenModelUsage: (() -> Void)? = nil,
        onToggleCollapse: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.isCollapsed = isCollapsed
        self.showsHeader = showsHeader
        self.panelVisible = panelVisible
        self.onOpenModelUsage = onOpenModelUsage
        self.onToggleCollapse = onToggleCollapse
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                CollapsibleCardHeader(
                    title: "Token 用量",
                    isCollapsed: isCollapsed,
                    onToggle: onToggleCollapse,
                    cardID: .usage
                ) {
                    EmptyView()
                } mini: {
                    collapsedMini
                }
            }
            // C148: 正文高度是显式可动画值, 由标题行按钮的同一条 withAnimation 驱动.
            ZStack(alignment: .top) {
                if !isCollapsed {
                    expandedContent
                        .readingNaturalHeight(into: $expandedHeight)
                        // C148: 正文淡出比外框收拢更快收尾, 避免半透明文字在收拢过程中拖成残影.
                        .transition(.opacity.animation(motionSuppressed ? nil : .easeOut(duration: 0.22)))
                }
            }
            .frame(
                height: isCollapsed
                    ? DashboardSwapHeight.collapsed
                    : DashboardSwapHeight.target(measured: expandedHeight),
                alignment: .top
            )
            .clipped()
        }
        .clipped()
        .background {
            // 16pt 点阵网格, 底部渐隐.
            if theme.showsDotGrid {
                DotGridBackground(color: theme.secondary)
            }
        }
        .onChange(of: panelVisible) { _, visible in
            if visible && !isCollapsed {
                heatmapRevealGeneration &+= 1
            } else {
                hoveredHeatmapCell = nil
            }
        }
        .onChange(of: isCollapsed) { _, collapsed in
            if !collapsed && panelVisible {
                heatmapRevealGeneration &+= 1
            } else {
                hoveredHeatmapCell = nil
            }
        }
    }

    /// 展开态内容 (不含标题行; 标题行由 CollapsibleCardHeader 承担, 全周期唯一不跳动).
    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            heroRow
                .padding(.top, showsHeader ? 6 : 4)
            dividerLine
                .padding(.top, 11)
            breakdownRow
                .padding(.top, 10)
            if !viewModel.monthly.isEmpty {
                monthlySection
                    .padding(.top, 12)
            }
            if !viewModel.heatmap.isEmpty {
                heatmapHeaderRow
                    .padding(.top, 13)
                heatmapView
                    .padding(.top, 1.5)
                heatmapFooter
                    .padding(.top, 2.5)
            }
        }
    }

    // MARK: 收起态迷你摘要

    /// 收起态 (C235 方案 A4): 左侧今日总量 (与 hero 升温色同源);
    /// 右侧双行: 主行「命中率 | 今日成本」(缺值显示 disabled 态 "—"),
    /// 次行「较昨日 · 省费 · 本月」(缺失子项省略, 全空时整行不渲染).
    private var collapsedMini: some View {
        let summary = viewModel.collapsedSummary
        let hasHit = summary.cacheHitRateText != "—"
        let hasCost = viewModel.costText != nil
        let subItems = Self.collapsedSubItems(summary)

        return HStack(alignment: .center, spacing: 6) {
            theme.number(viewModel.totalTokensText, size: 16)
                .font(theme.font(.summary, instrument: NothingFont.display(16, weight: .bold)))
                .tracking(0)
                .monospacedDigit()
                .foregroundStyle(theme.heroStyle(for: viewModel.totalTokens))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .fixedSize()
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(alignment: .center, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("命中")
                            .font(theme.font(.micro, instrument: NothingFont.mono(9)))
                            .foregroundStyle(theme.secondary)
                        Text(summary.cacheHitRateText)
                            .font(theme.font(.value, instrument: NothingFont.mono(11.5, weight: .bold)))
                            .monospacedDigit()
                            .foregroundStyle(hasHit ? theme.primary : theme.tertiary)
                    }
                    Rectangle()
                        .fill(theme.borderStrong)
                        .frame(width: 1, height: 10)
                    theme.number(viewModel.costText ?? "—", size: 12)
                        .font(theme.font(.value, instrument: NothingFont.mono(11.5, weight: .bold)))
                        .monospacedDigit()
                        .foregroundStyle(hasCost ? theme.primary : theme.tertiary)
                }
                .lineLimit(1)
                if !subItems.isEmpty {
                    fittedSubLine(subItems)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private enum CollapsedSubTone {
        case positive
        case negative
        case neutral
    }

    private struct CollapsedSubItem {
        let prefix: String
        let value: String
        let tone: CollapsedSubTone
    }

    private static let dayDeltaPrefix = "较昨日"

    private static func collapsedSubItems(_ summary: UsageCollapsedSummary) -> [CollapsedSubItem] {
        var items: [CollapsedSubItem] = []
        if let delta = summary.dayDeltaText {
            let tone: CollapsedSubTone = if summary.dayDeltaNegative {
                .negative
            } else if delta == "持平" {
                .neutral
            } else {
                .positive
            }
            items.append(CollapsedSubItem(prefix: dayDeltaPrefix, value: delta, tone: tone))
        }
        if let savings = summary.cacheSavingsText {
            items.append(CollapsedSubItem(prefix: "省", value: savings, tone: .positive))
        }
        if let month = summary.monthTotalText {
            items.append(CollapsedSubItem(prefix: "本月", value: month, tone: .neutral))
        }
        return items
    }

    /// 栏宽固定. 系统字体主题放不下时先缩短「较昨日」标签, 数字始终完整且不缩小;
    /// Nothing 沿用整行缩放.
    @ViewBuilder
    private func fittedSubLine(_ items: [CollapsedSubItem]) -> some View {
        if theme.usesInstrumentType {
            collapsedSubLine(items)
        } else {
            ViewThatFits(in: .horizontal) {
                collapsedSubLine(items).fixedSize()
                collapsedSubLine(items, dayDeltaPrefix: "昨日").fixedSize()
                collapsedSubLine(items, dayDeltaPrefix: "").fixedSize()
                collapsedSubLine(items)
            }
        }
    }

    @ViewBuilder
    private func collapsedSubLine(
        _ items: [CollapsedSubItem], dayDeltaPrefix: String = dayDeltaPrefix
    ) -> some View {
        let secondaryColor = theme.secondary
        let regularFont = theme.font(.captionNumber, instrument: NothingFont.mono(9))
        let boldFont = theme.font(
            .captionNumberStrong, instrument: NothingFont.mono(9, weight: .semibold)
        )
        let dotColor = theme.tertiary

        HStack(alignment: .firstTextBaseline, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Text("·")
                        .foregroundStyle(dotColor)
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(item.prefix == Self.dayDeltaPrefix ? dayDeltaPrefix : item.prefix)
                        .foregroundStyle(secondaryColor)
                    Text(item.value)
                        .font(item.tone == .neutral ? regularFont : boldFont)
                        .foregroundStyle(collapsedSubColor(item.tone, secondary: secondaryColor))
                }
            }
        }
        .font(regularFont)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private func collapsedSubColor(_ tone: CollapsedSubTone, secondary: Color) -> Color {
        switch tone {
        case .positive: theme.accent
        case .negative: theme.negativeDelta
        case .neutral: secondary
        }
    }

    // MARK: Hero 行

    /// Nothing 保持既有单行仪器排版; 非 Nothing 采用 H1 平衡双栏 (无左上眉标):
    /// 左大数字 (Space Grotesk + T1 5 档升温色), 右上下双行 (估算费用 + 较昨日/省费胶囊).
    @ViewBuilder
    private var heroRow: some View {
        if theme.usesInstrumentType {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                heroNumber
                Text("tokens")
                    .font(theme.font(.heroUnit, instrument: NothingFont.mono(10)))
                    .tracking(theme.tracking(0.9))
                    .textCase(theme.labelCase)
                    .foregroundStyle(theme.secondary)
                    .fixedSize()
                Spacer(minLength: 6)
                if let costText = viewModel.costText {
                    theme.number(costText, size: 15)
                        .font(theme.font(.cost, instrument: NothingFont.mono(15)))
                        .monospacedDigit()
                        .foregroundStyle(theme.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    heroNumber
                    Text("tokens")
                        .font(theme.font(.heroUnit, instrument: NothingFont.mono(10)))
                        .foregroundStyle(theme.tertiary)
                        .fixedSize()
                }
                Spacer(minLength: 6)
                heroRightMetrics
            }
        }
    }

    /// H1 平衡双栏右侧: 上行估算费用 + 下行较昨日环比/缓存省费胶囊 (两者皆空时省略胶囊).
    private var heroRightMetrics: some View {
        let summary = viewModel.collapsedSummary
        let hasDelta = summary.dayDeltaText != nil
        let hasSavings = summary.cacheSavingsText != nil

        return VStack(alignment: .trailing, spacing: 4) {
            theme.number(viewModel.costText ?? "—", size: 15)
                .font(theme.font(.cost, instrument: NothingFont.mono(15)))
                .monospacedDigit()
                .foregroundStyle(viewModel.costText != nil ? theme.primary : theme.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            if hasDelta || hasSavings {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let delta = summary.dayDeltaText {
                        Text(delta)
                            .font(theme.font(.microNumberStrong, instrument: NothingFont.mono(9, weight: .bold)))
                            .foregroundStyle(
                                summary.dayDeltaNegative
                                    ? theme.negativeDelta
                                    : (delta == "持平" ? theme.secondary : theme.statusOK)
                            )
                    }
                    if hasDelta && hasSavings {
                        Text("·")
                            .font(theme.font(.micro, instrument: NothingFont.mono(9)))
                            .foregroundStyle(theme.tertiary)
                    }
                    if let savings = summary.cacheSavingsText {
                        Text("省 \(savings)")
                            .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                            .foregroundStyle(theme.secondary)
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(theme.chipFill, in: Capsule())
            }
        }
        .fixedSize(horizontal: true, vertical: true)
    }

    /// Hero 总量数字: 极长数值弹性压缩防碰撞 (C275); 静态渲染, 不呼吸 (C233).
    /// Nothing 把小数点画成 4x4 实心方块压基线 (左右各 3.5pt); 非 Nothing 主题使用 Space Grotesk + T1 升温色.
    private var heroNumber: some View {
        let thermalGlow = theme.heroThermalGlow(for: viewModel.totalTokens)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            if !theme.usesInstrumentType {
                systemHeroText
            } else if let dotIndex = viewModel.totalTokensText.firstIndex(of: ".") {
                Text(String(viewModel.totalTokensText[..<dotIndex]))
                Rectangle()
                    .fill(theme.accent)
                    .frame(width: 4, height: 4)
                    .padding(.horizontal, 3.5)
                Text(String(viewModel.totalTokensText[viewModel.totalTokensText.index(after: dotIndex)...]))
            } else {
                Text(viewModel.totalTokensText)
            }
        }
        .font(theme.font(.hero, instrument: NothingFont.display(44, weight: .bold)))
        .tracking(theme.tracking(-0.88))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .foregroundStyle(theme.heroStyle(for: viewModel.totalTokens))
        // C271: 数字本体静态氛围辉光 (方案 C); 纯阴影, 无动画无定时器. 只有 Nothing 给出 heroGlow.
        .shadow(
            color: theme.heroGlow.opacity(colorScheme == .dark ? 0.55 : 0.42),
            radius: colorScheme == .dark ? 5 : 3
        )
        .shadow(
            color: theme.heroGlow.opacity(colorScheme == .dark ? 0.30 : 0.24),
            radius: colorScheme == .dark ? 16 : 11
        )
        // T55 T1: 非 Nothing 深色高热档柔和热晕 (浅色与低载为 clear/0).
        .shadow(color: thermalGlow.color, radius: thermalGlow.radius)
    }

    /// "149.8M" 拆成数字与单位两段; Space Grotesk 本身小数点紧致, 直接等宽数字紧字距.
    @ViewBuilder
    private var systemHeroText: some View {
        let digits = viewModel.totalTokensText.prefix { !$0.isLetter }
        let suffix = viewModel.totalTokensText.dropFirst(digits.count)
        if theme.usesGroteskHero {
            Text(String(digits))
                .tracking(-1.8)
        } else {
            theme.number(String(digits), size: 44, tracking: -2.4)
        }
        if !suffix.isEmpty {
            Text(suffix)
                .font(theme.font(.heroSuffix, instrument: NothingFont.display(28)))
                .tracking(theme.usesGroteskHero ? -0.6 : 0)
                .foregroundStyle(theme.heroSuffixStyle(for: viewModel.totalTokens))
                .opacity(0.86)
                .padding(.leading, 1.5)
        }
    }

    // MARK: 分隔线

    private var dividerLine: some View {
        Rectangle()
            .fill(theme.border)
            .frame(height: 1)
    }

    // MARK: 四格细分

    private var breakdownRow: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(viewModel.breakdown.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(theme.border)
                        .frame(width: 1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label)
                        .font(theme.font(.label, instrument: NothingFont.mono(9.5)))
                        .tracking(theme.tracking(0.7))
                        .textCase(theme.labelCase)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    theme.number(item.valueText, size: 13)
                        .font(theme.font(.figure, instrument: NothingFont.mono(12.5, weight: .bold)))
                        .monospacedDigit()
                        .foregroundStyle(theme.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        // 数值自取高度, 不因标签行高取整而被压缩.
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, index == 0 ? 0 : 9)
                .padding(.trailing, index == viewModel.breakdown.count - 1 ? 0 : 9)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: 按月统计 (T55: 纯静态只读, 移除点击交互)

    /// 标题行 (右侧并入半年汇总) + 3 列静态月度 chip 网格 (当月高亮).
    private var monthlySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("按月 · 近 6 个月")
                Spacer()
                if let halfYear = viewModel.halfYear {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        theme.number("近半年 ", size: 10)
                        theme.number(halfYear.totalText, size: 10)
                            .font(theme.font(.microNumberStrong, instrument: NothingFont.mono(9, weight: .bold)))
                        theme.number(" · 月均 \(halfYear.averageText)", size: 10)
                    }
                    .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
                    .tracking(theme.tracking(0.54))
                    .monospacedDigit()
                    .foregroundStyle(theme.tertiary)
                }
            }
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 6),
                    count: 3
                ),
                spacing: 6
            ) {
                ForEach(Array(viewModel.monthly.enumerated()), id: \.offset) { _, month in
                    chipContent(month)
                }
            }
        }
    }

    /// 区块小标题.
    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(theme.font(.section, instrument: NothingFont.mono(10)))
            .tracking(theme.tracking(0.9))
            .textCase(theme.labelCase)
            .foregroundStyle(theme.secondary)
    }

    /// 纯静态月度 chip (T55 去掉点击与选中态, 仅当月单独取底色与描边).
    private func chipContent(_ month: UsageMonthlyTotal) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(month.label)
                .font(theme.font(.micro, instrument: NothingFont.mono(9)))
                .tracking(theme.tracking(0.81))
                .foregroundStyle(month.isCurrent ? theme.chipCurrentInk : theme.secondary)
            theme.number(month.totalText, size: 13)
                .font(theme.font(.chip, instrument: NothingFont.mono(12.5)))
                .monospacedDigit()
                .foregroundStyle(theme.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            month.isCurrent ? theme.chipCurrentFill : theme.chipFill,
            in: RoundedRectangle(cornerRadius: theme.innerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.innerRadius, style: .continuous)
                .strokeBorder(
                    month.isCurrent ? theme.chipCurrentBorder : theme.chipBorder,
                    lineWidth: 1
                )
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: 用量热力图 (T55: P1 悬停详细浮泡 + A1 波浪入场与今日脉动 + 右侧「模型排行 →」深链)

    private var heatmapHeaderRow: some View {
        HStack(alignment: .firstTextBaseline) {
            sectionTitle("热力图 · 近半年")
            Spacer(minLength: 8)
            if let onOpenModelUsage {
                Button(action: onOpenModelUsage) {
                    HStack(spacing: 2.5) {
                        Text("模型排行")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(theme.font(.microStrong, instrument: NothingFont.mono(9, weight: .semibold)))
                    .tracking(theme.tracking(0.5))
                    .foregroundStyle(theme.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("前往设置中心「模型用量」查看完整模型排行")
            }
        }
    }

    private var heatmapView: some View {
        HeatmapGridView(
            weeks: viewModel.heatmap,
            panelVisible: panelVisible,
            motionSuppressed: motionSuppressed,
            revealGeneration: heatmapRevealGeneration,
            hoveredCell: $hoveredHeatmapCell
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("用量热力图")
    }

    /// 底部单行: 起始日期居左 · 程度图例水平居中 · 截止日期居右 (C202), 水平对齐热力图起止列.
    private var heatmapFooter: some View {
        ZStack {
            HStack(spacing: 0) {
                Text(heatmapBoundaryText(first: true))
                Spacer(minLength: 8)
                Text(heatmapBoundaryText(first: false))
            }
            heatmapLegend
        }
        .padding(.horizontal, HeatmapLayerView.edgeInset)
        .font(theme.font(.microNumber, instrument: NothingFont.mono(9)))
        .foregroundStyle(theme.tertiary)
    }

    /// "yyyy-MM-dd" -> "yy/MM/dd"; 取窗口首个/末个有效格.
    private func heatmapBoundaryText(first: Bool) -> String {
        let cells = viewModel.heatmap.flatMap(\.cells).compactMap { $0 }
        guard let cell = first ? cells.first : cells.last else {
            return ""
        }
        let parts = cell.date.split(separator: "-")
        guard parts.count == 3 else {
            return cell.date
        }
        return "\(parts[0].suffix(2))/\(parts[1])/\(parts[2])"
    }

    /// 程度图例 (GitHub 风格): 「少」 + level 0-5 格子 + 「多」, 悬停热力图时同步高亮对应档位.
    private var heatmapLegend: some View {
        let activeLevel = hoveredHeatmapCell?.cell.level
        return HStack(spacing: 3) {
            Text("少")
            heatmapLevelSwatch(0, highlighted: activeLevel == 0)
            ForEach(1...5, id: \.self) { level in
                heatmapLevelSwatch(level, highlighted: activeLevel == level)
            }
            Text("多")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("热力图程度图例: 颜色从少到多")
    }

    private func heatmapLevelSwatch(_ level: Int, highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: theme.heatCellRadius, style: .continuous)
            .fill(Self.heatmapColor(level: level, theme: theme))
            .frame(width: 9, height: 9)
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: theme.heatCellRadius, style: .continuous)
                        .strokeBorder(theme.accent, lineWidth: 1.5)
                }
            }
            .scaleEffect(highlighted ? 1.28 : 1.0)
            .animation(motionSuppressed ? nil : .easeOut(duration: 0.14), value: highlighted)
    }

    /// 填充格与图例共用: 0 档为空槽, 1-5 档固定 20/40/60/80/100%.
    fileprivate static func heatmapColor(level: Int, theme: ThemeSpec) -> Color {
        guard level > 0 else { return theme.heatTrack }
        return theme.heatFill.opacity([0.2, 0.4, 0.6, 0.8, 1.0][min(level, 5) - 1])
    }
}

// MARK: - 热力图悬停模型与 P1 详细浮泡

private struct HoveredHeatmapCell: Equatable {
    let cell: UsageHeatmapCell
    let column: Int
    let row: Int
    let center: CGPoint
    let cellSide: CGFloat
    let gridSize: CGSize
    let isToday: Bool
}

private struct HeatmapGridView: View {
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
private final class HeatmapLayerView: NSView {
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
            let rebuilt = cells.count != cellLayers.count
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

    private func stopAllAnimations() {
        for layer in cellLayers {
            layer.removeAllAnimations()
        }
        todayPulseLayer.removeAllAnimations()
        todayPulseLayer.isHidden = true
    }
}

// MARK: - 点阵背景

/// 用量卡点阵底纹 (Nothing): 16pt 网格 2pt 圆点, 次级墨色,
/// 整体透明度 0.13, 底部渐隐 mask 避免干扰图表; 零动画零模糊.
private struct DotGridBackground: View {
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let spacing: CGFloat = 16
            let cols = Int(size.width / spacing) + 1
            let rows = Int(size.height / spacing) + 1
            guard cols > 0, rows > 0 else {
                return
            }
            for col in 0..<cols {
                for row in 0..<rows {
                    let x = spacing / 2 + CGFloat(col) * spacing
                    let y = spacing / 2 + CGFloat(row) * spacing
                    let dot = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                    ctx.fill(Path(ellipseIn: dot), with: .color(color))
                }
            }
        }
        .opacity(0.13)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.42),
                    .init(color: .clear, location: 0.88),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Preview

#if DEBUG && canImport(PreviewsMacros)
private enum UsageHeroPreviewFixture {
    static func makeViewModel() -> UsageHeroViewModel {
        let artifact = try! JSONDecoder().decode(
            AgentUsageArtifact.self,
            from: Data(artifactJSON.utf8)
        )
        let panel = PanelViewModelMapper().make(
            agentUsage: artifact,
            moduleStatuses: [:]
        )
        guard let usage = panel.usage else {
            preconditionFailure("fixture artifact 应映射出用量卡 view model")
        }
        return usage
    }

    private static let kimiCodeTotals = [6000, 10000, 8000, 16000, 13000, 9000, 19000, 15000, 22000, 18000, 11000, 25000, 20000, 30000]
    private static let kimiWorkTotals = [3000, 5000, 5000, 9000, 7000, 6000, 12000, 8000, 13000, 10000, 8000, 16000, 11000, 19000]
    private static let claudeTotals = [0, 3000, 0, 4000, 4000, 0, 5000, 4000, 6000, 5000, 0, 7000, 5000, 9000]
    private static let codexTotals = [0, 0, 0, 2000, 0, 0, 2000, 0, 3000, 0, 0, 4000, 0, 6000]

    private static var artifactJSON: String {
        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "yyyy-MM-dd"
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        let calendar = Calendar.current
        let today = Date()

        func dailyJSON(_ totals: [Int]) -> String {
            totals.enumerated().compactMap { index, total in
                guard total > 0,
                      let date = calendar.date(byAdding: .day, value: index - 13, to: today)
                else {
                    return nil
                }
                let dateText = dayFormatter.string(from: date)
                return #"{"date":"\#(dateText)","input":\#(total * 3 / 4),"output":\#(total / 4),"total":\#(total)}"#
            }
            .joined(separator: ",")
        }

        func agentJSON(
            id: String,
            name: String,
            totals: [Int],
            today: (input: Int, output: Int, cacheRead: Int, cacheCreation: Int, total: Int)
        ) -> String {
            """
            {"id":"\(id)","name":"\(name)","status":"ok",\
            "today":{"input":\(today.input),"output":\(today.output),\
            "cacheRead":\(today.cacheRead),"cacheCreation":\(today.cacheCreation),"total":\(today.total)},\
            "daily":[\(dailyJSON(totals))],"hours":\(Array(repeating: 0, count: 24))}
            """
        }

        let generatedAt = ISODate.string(from: today)
        return """
        {"schemaVersion":1,"module":"agent-usage","generatedAt":"\(generatedAt)",\
        "agents":[
        \(agentJSON(id: "kimi-code-cli", name: "Kimi Code CLI", totals: kimiCodeTotals,
                    today: (98000, 14000, 20000, 7000, 98000))),
        \(agentJSON(id: "kimi-work", name: "Kimi Work", totals: kimiWorkTotals,
                    today: (34000, 6000, 8000, 3000, 52000))),
        \(agentJSON(id: "claude-code", name: "Claude Code", totals: claudeTotals,
                    today: (18000, 3000, 4000, 1200, 21000))),
        \(agentJSON(id: "codex", name: "Codex", totals: codexTotals,
                    today: (9000, 2000, 2000, 800, 13000)))
        ],"services":[],"totalCostUsd":0.375}
        """
    }
}

#Preview("用量卡 · 完整数据") {
    UsageHeroCard(viewModel: UsageHeroPreviewFixture.makeViewModel())
        .padding(15)
        .frame(width: 400)
        .background(Color(hex: "#e9e4ef"))
}
#endif
