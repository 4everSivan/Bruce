import Foundation
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// 用量卡: 标题 + LIVE 呼吸灯, hero 总量, 输入/输出/缓存四格细分,
/// 按月 chip 网格与半年热力图; 14 日柱状图与 agent 图例已移至逐小时卡顶部.
/// 视觉以 panel-layout-v8.html 为准; 外层玻璃卡片容器由面板装配层统一提供,
/// 本组件只排内容.
/// 颜色、字体与图形样式一律取自 `ThemeSpec`, 不按主题名分支.
struct UsageHeroCard: View {
    let viewModel: UsageHeroViewModel
    /// 卡片收起态 (定稿方案 C 变体 2): 收起时只渲染标题行 + 迷你摘要.
    var isCollapsed: Bool = false
    var onToggleCollapse: () -> Void = {}
    /// C271: Tab 模式不再渲染卡内标题行 (标题已上移到顶栏); 栈模式保持默认 true.
    var showsHeader: Bool = true

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed
    /// 模型用量: 展开态与周期选择 (窗口档位 或 点击按月卡指定自然月).
    @State private var modelsExpanded = false
    @State private var modelSelection: ModelUsageSelection = .tier(0)
    /// 展开态正文的自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0

    enum ModelUsageSelection: Equatable {
        case tier(Int)
        case month(String)
    }

    init(
        viewModel: UsageHeroViewModel,
        isCollapsed: Bool = false,
        showsHeader: Bool = true,
        onToggleCollapse: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.isCollapsed = isCollapsed
        self.showsHeader = showsHeader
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
    }

    /// 展开态内容 (不含标题行; 标题行由 CollapsibleCardHeader 承担, 全周期唯一不跳动).
    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            heroRow
                .padding(.top, 8)
            dividerLine
                .padding(.top, 12)
            breakdownRow
                .padding(.top, 10)
            if !viewModel.monthly.isEmpty {
                monthlySection
                    .padding(.top, 12)
            }
            if let models = viewModel.models {
                modelUsageSection(models)
                    .padding(.top, 12)
            }
            if !viewModel.heatmap.isEmpty {
                sectionTitle("热力图 · 近半年")
                    .padding(.top, 12)
                heatmapView
                    .padding(.top, 4)
                heatmapFooter
                    .padding(.top, 5)
            }
        }
    }

    // MARK: 收起态迷你摘要

    /// 收起态 (C235 方案 A4): 左侧今日总量 (与 hero 同色);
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
                .foregroundStyle(theme.heroStyle)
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

    private var heroRow: some View {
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
    }

    /// Hero 总量数字: 44pt, 极长数值弹性压缩防碰撞 (C275); 静态渲染, 不呼吸 (C233).
    /// Nothing 把小数点画成 4x4 实心方块压基线 (左右各 3.5pt); 系统字体主题把单位降一级.
    private var heroNumber: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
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
        .foregroundStyle(theme.heroStyle)
        // C271: 数字本体静态氛围辉光 (方案 C); 纯阴影, 无动画无定时器. 只有 Nothing 给出辉光色.
        .shadow(
            color: theme.heroGlow.opacity(colorScheme == .dark ? 0.55 : 0.42),
            radius: colorScheme == .dark ? 5 : 3
        )
        .shadow(
            color: theme.heroGlow.opacity(colorScheme == .dark ? 0.30 : 0.24),
            radius: colorScheme == .dark ? 16 : 11
        )
    }

    /// "586.6M" 拆成数字与单位两段.
    @ViewBuilder
    private var systemHeroText: some View {
        let digits = viewModel.totalTokensText.prefix { !$0.isLetter }
        let suffix = viewModel.totalTokensText.dropFirst(digits.count)
        theme.number(String(digits), size: 44, tracking: -2.4)
        if !suffix.isEmpty {
            Text(suffix)
                .font(theme.font(.heroSuffix, instrument: NothingFont.display(28)))
                .foregroundStyle(theme.heroSuffixStyle)
                .padding(.leading, 2)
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

    // MARK: 按月统计

    /// 标题行 (右侧并入半年汇总) + 3 列月度 chip 网格 (当月高亮);
    /// 原型 usage-monthly-v2 变体 2.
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
                    monthlyChip(month)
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

    /// 月度 chip: 点击联动下方模型用量区块; 当月单独取底色与描边.
    /// 选中卡 (非当月) 以 accent 描边与标签色标记.
    @ViewBuilder
    private func monthlyChip(_ month: UsageMonthlyTotal) -> some View {
        if viewModel.models != nil && !month.key.isEmpty {
            Button {
                modelSelection = .month(month.key)
            } label: {
                chipContent(month)
            }
            .buttonStyle(.plain)
        } else {
            chipContent(month)
        }
    }

    private func chipContent(_ month: UsageMonthlyTotal) -> some View {
        let isSelected = modelSelection == .month(month.key) && !month.key.isEmpty
        return VStack(alignment: .leading, spacing: 1) {
            Text(month.label)
                .font(theme.font(.micro, instrument: NothingFont.mono(9)))
                .tracking(theme.tracking(0.81))
                .foregroundStyle(
                    month.isCurrent
                        ? theme.chipCurrentInk
                        : (isSelected ? theme.accent : theme.secondary)
                )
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
                    isSelected
                        ? theme.accent
                        : (month.isCurrent ? theme.chipCurrentBorder : theme.chipBorder),
                    lineWidth: 1
                )
        )
        .accessibilityElement(children: .combine)
        .accessibilityHint(viewModel.models != nil ? "点击查看该月模型用量" : "")
    }

    // MARK: 模型用量 (按月下方; 三档窗口 + 月卡联动, 默认本月、前 3 + 展开)

    private var modelRows: [UsageModelRow] {
        guard let models = viewModel.models else { return [] }
        switch modelSelection {
        case .tier(let index):
            guard models.tiers.indices.contains(index) else { return [] }
            let limit = modelsExpanded ? models.tiers[index].rows.count : min(3, models.tiers[index].rows.count)
            return Array(models.tiers[index].rows.prefix(limit))
        case .month(let key):
            guard let period = models.months.first(where: { $0.id == key }) else { return [] }
            let limit = modelsExpanded ? period.rows.count : min(3, period.rows.count)
            return Array(period.rows.prefix(limit))
        }
    }

    private var modelPeriodSuffix: String {
        guard let models = viewModel.models, case .month(let key) = modelSelection,
              let period = models.months.first(where: { $0.id == key }) else {
            return ""
        }
        return " · " + period.label
    }

    private func modelUsageSection(_ models: UsageModelUsageSection) -> some View {
        let rows = modelRows
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 5) {
                    sectionTitle("模型用量" + modelPeriodSuffix)
                    expandButton
                }
                Spacer()
                tierSegment(models)
            }
            .padding(.bottom, 2)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                modelRow(row, color: theme.modelColor(dataHex: row.colorHex, index: index))
            }
            if rows.isEmpty {
                Text("暂无模型数据")
                    .font(theme.font(.label, instrument: .system(size: 10)))
                    .foregroundStyle(theme.faint)
                    .padding(.vertical, 6)
            }
        }
    }

    private var expandButton: some View {
        Button {
            modelsExpanded.toggle()
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .rotationEffect(.degrees(modelsExpanded ? 180 : 0))
                .frame(width: 17, height: 17)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.subdued)
        .accessibilityLabel(modelsExpanded ? "收起全部模型" : "展开全部模型")
        .accessibilityAddTraits(modelsExpanded ? .isSelected : [])
    }

    private func isActiveTier(_ index: Int) -> Bool {
        guard case .tier(let selected) = modelSelection else { return false }
        return selected == index
    }

    private func tierSegment(_ models: UsageModelUsageSection) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(models.tiers.enumerated()), id: \.offset) { index, period in
                Button {
                    modelSelection = .tier(index)
                } label: {
                    Text(period.label)
                        .font(theme.font(.microStrong, instrument: NothingFont.mono(8.5, weight: .semibold)))
                        .tracking(theme.tracking(0.5))
                        .textCase(theme.labelCase)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(
                                cornerRadius: theme.segmentThumbRadius, style: .continuous
                            )
                            .fill(isActiveTier(index) ? theme.segmentActive : Color.clear)
                            .shadow(
                                color: isActiveTier(index) ? theme.segmentShadow : .clear,
                                radius: 1.5, y: 0.5
                            )
                        )
                        .foregroundStyle(
                            isActiveTier(index) ? theme.segmentActiveInk : theme.subdued
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: theme.segmentTrackRadius, style: .continuous)
                .fill(theme.segmentTrack)
        )
        .overlay {
            RoundedRectangle(cornerRadius: theme.segmentTrackRadius, style: .continuous)
                .strokeBorder(theme.segmentBorder, lineWidth: 1)
        }
    }

    private func modelRow(_ row: UsageModelRow, color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: theme.modelSwatchRadius)
                .fill(color)
                .frame(width: 7, height: 7)
            Text(row.name)
                .font(theme.font(.label, instrument: NothingFont.mono(9.5, weight: .medium)))
                .tracking(theme.tracking(0.4))
                .textCase(theme.labelCase)
                .foregroundStyle(theme.ink.opacity(0.9))
                .lineLimit(1)
                .frame(maxWidth: 112, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: theme.barRadius)
                        .fill(theme.barTrack)
                    RoundedRectangle(cornerRadius: theme.barRadius)
                        .fill(color)
                        .frame(width: max(0, proxy.size.width * row.share))
                }
            }
            .frame(height: 4)
            .frame(minWidth: 36)
            Text(row.pctText)
                .font(theme.font(.microNumber, instrument: .system(size: 8.5)))
                .monospacedDigit()
                .foregroundStyle(theme.faint)
                .frame(width: 28, alignment: .trailing)
            // 数值列按 "10000M" 量级预留 56pt 宽并单行显示, 过千数值 (如 5626.4M) 不折行 (C275 380pt).
            theme.number(row.totalText, size: 11)
                .font(theme.font(.detailValue, instrument: .system(size: 10.5, weight: .semibold)))
                .monospacedDigit()
                .foregroundStyle(theme.ink.opacity(0.9))
                .lineLimit(1)
                .frame(width: 56, alignment: .trailing)
        }
        .padding(.vertical, 4.5)
    }

    // MARK: 用量热力图

    /// 周列 × 周日行 (周一起) 网格: 列等宽撑满卡片, 格子正方形随列宽缩放;
    /// level 0 淡槽, 1-5 为主题 accent 透明度档; 窗口外与未来格同样绘制空槽 (C219).
    private var heatmapView: some View {
        HeatmapGridView(weeks: viewModel.heatmap)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("用量热力图")
    }

    /// 底部单行: 起始日期居左 · 程度图例水平居中 · 截止日期居右 (C202);
    /// 日期与网格左右缘对齐, 图例居中于整格宽度, 不再占据第二行.
    private var heatmapFooter: some View {
        ZStack {
            HStack(spacing: 0) {
                Text(heatmapBoundaryText(first: true))
                Spacer(minLength: 8)
                Text(heatmapBoundaryText(first: false))
            }
            heatmapLegend
        }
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

    /// 程度图例 (GitHub 风格): 「少」 + level 0-5 格子 + 「多」, 居中于底部单行.
    private var heatmapLegend: some View {
        HStack(spacing: 3) {
            Text("少")
            heatmapLevelSwatch(0)
            ForEach(1...5, id: \.self) { level in
                heatmapLevelSwatch(level)
            }
            Text("多")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("热力图程度图例: 颜色从少到多")
    }

    private func heatmapLevelSwatch(_ level: Int) -> some View {
        RoundedRectangle(cornerRadius: theme.heatCellRadius, style: .continuous)
            .fill(Self.heatmapColor(level: level, theme: theme))
            .frame(width: 9, height: 9)
    }

    /// 热力图网格: 填充格取主题 heatFill 的透明度档; C213 起静态, 不挂呼吸或相位动画.
    /// C179: 整张网格由一个 CALayer 宿主视图承载 (每格一个纯色子层), 避免逐格
    /// SwiftUI 视图在展开首帧集中建树; 图层只承载颜色与几何, 不承载动画.
    private struct HeatmapGridView: View {
        let weeks: [UsageHeatmapWeek]
        @Environment(\.theme) private var theme

        var body: some View {
            HeatmapGridLayout(columns: weeks.count, rows: 7, spacing: HeatmapLayerView.spacing) {
                HeatmapLayerGrid(
                    weeks: weeks,
                    theme: theme
                )
            }
        }
    }

    /// 把格子配色按当前外观解析成 CGColor 交给图层宿主 (C179).
    /// 主题或外观变化都会带来新的 `theme`, 触发 updateNSView 重新解析颜色.
    private struct HeatmapLayerGrid: NSViewRepresentable {
        let weeks: [UsageHeatmapWeek]
        let theme: ThemeSpec

        func makeNSView(context: Context) -> HeatmapLayerView {
            HeatmapLayerView()
        }

        func updateNSView(_ view: HeatmapLayerView, context: Context) {
            var cells: [HeatmapLayerView.Cell] = []
            for (column, week) in weeks.enumerated() {
                for (row, cell) in week.cells.enumerated() {
                    // C219: 窗口外 / 未来格同样绘制空槽, 网格恒为 7×N 完整矩形.
                    cells.append(HeatmapLayerView.Cell(
                        column: column,
                        row: row,
                        color: UsageHeroCard.heatmapColor(level: cell?.level ?? 0, theme: theme)
                            .resolve(in: context.environment).cgColor
                    ))
                }
            }
            view.update(
                columns: weeks.count,
                cells: cells,
                cornerRadius: theme.heatCellRadius
            )
        }
    }

    /// 填充格与图例共用: 0 档为空槽, 1-5 档固定 20/40/60/80/100%.
    private static func heatmapColor(level: Int, theme: ThemeSpec) -> Color {
        guard level > 0 else { return theme.heatTrack }
        return theme.heatFill.opacity([0.2, 0.4, 0.6, 0.8, 1.0][min(level, 5) - 1])
    }
}

// MARK: - 热力图网格尺寸

/// 热力图网格尺寸 (C179): 宽度撑满, 高度由宽度推出 —— 列等宽正方形格 × 行数 + 行间距,
/// 与旧逐格 HStack (列 maxWidth: .infinity) + aspectRatio(1) 的自然高度一致.
private struct HeatmapGridLayout: Layout {
    let columns: Int
    let rows: Int
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard columns > 0, rows > 0 else { return .zero }
        // 无宽度提议时按 Shape 默认理想边长 10pt 估算, 与旧逐格网格的理想尺寸一致.
        let width = proposal.width ?? CGFloat(columns) * 10 + spacing * CGFloat(columns - 1)
        let side = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return CGSize(width: width, height: side * CGFloat(rows) + spacing * CGFloat(rows - 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

// MARK: - 热力图格子图层宿主

/// 热力图格子图层宿主 (C179): 每格一个纯色 CALayer, 列等宽正方形、边缘对齐像素网格.
/// C213 起格子层只承载静态颜色与几何, 不挂任何呼吸/相位动画; 宿主仍避免逐格
/// SwiftUI 视图在卡片展开首帧集中建树.
private final class HeatmapLayerView: NSView {
    struct Cell: Equatable {
        let column: Int
        let row: Int
        let color: CGColor
    }

    static let spacing: CGFloat = 3

    private var columns = 0
    private var cells: [Cell] = []
    private var cellLayers: [CALayer] = []
    private var cornerRadius: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("HeatmapLayerView does not support NSCoder initialization")
    }

    override var isFlipped: Bool { true }

    /// 装饰性网格: 不拦截点击与拖拽, 事件交给下层卡片.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(columns: Int, cells: [Cell], cornerRadius: CGFloat) {
        guard columns != self.columns
            || cells != self.cells
            || cornerRadius != self.cornerRadius
        else { return }
        let rebuilt = cells.count != cellLayers.count

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if rebuilt {
            cellLayers.forEach { $0.removeFromSuperlayer() }
            cellLayers = cells.map { _ in CALayer() }
            cellLayers.forEach { layer?.addSublayer($0) }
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
    }

    override func layout() {
        super.layout()
        guard columns > 0, cellLayers.count == cells.count else { return }
        let scale = max(window?.backingScaleFactor ?? 2, 1)
        let side = (bounds.width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (cellLayer, cell) in zip(cellLayers, cells) {
            let x = CGFloat(cell.column) * (side + Self.spacing)
            let y = CGFloat(cell.row) * (side + Self.spacing)
            cellLayer.frame = CGRect(
                x: snap(x),
                y: snap(y),
                width: snap(x + side) - snap(x),
                height: snap(y + side) - snap(y)
            )
        }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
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

// 命令行工具链 (无 Xcode) 缺少 PreviewsMacros 插件, 用 canImport 守住,
// 保证 swift build 在两种工具链下都能通过; Xcode 下预览照常生效.
#if DEBUG && canImport(PreviewsMacros)
/// 预览 fixture: 以 artifact JSON 经 PanelViewModelMapper 生成真实 view model,
/// 覆盖 4 个 agent, 2-4 段堆叠, 成本文案和完整四格细分.
/// (UsageHeroViewModel 暂无 package 级构造器, 不能直接 memberwise 构造.)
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

    /// 14 日总量形态对齐 mockup (首尾低, 中间起伏, 今天最高).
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
