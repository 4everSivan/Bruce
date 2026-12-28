import AppKit
import SwiftUI
import BruceAppCore

/// 全域模型用量排行与跨源归并卡片 (design/06 §4.4 · T55 / C290 单行周期顶栏).
///
/// 承接从菜单栏 Token 用量卡移出的模型用量排行:
/// - 与左侧「时序趋势」卡片严格等高、单行 24pt 顶栏齐平, 列表区内置垂直滚动浏览全部模型与多渠道下钻;
/// - 顶栏右侧直接承接「本月 / 近 3 月 / 近 6 月」独立周期切换, 始终展示归并视图并保留多来源「N ▾」下钻;
/// - 压制 macOS 原生粗滚动条并改为悬停显隐的极细悬浮滚动条, 显隐零布局占位、卡片零抖动伸缩.
struct CanonicalModelAnalyticsCard: View {
    let canonicalModels: [CanonicalModelSummary]
    @Binding var rankingPeriod: WorkbenchModelRankingPeriod

    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var expandedKeys: Set<String> = []
    @State private var isHoveringCard = false
    @State private var scrollController = SlimOverlayScrollController()

    var body: some View {
        FluentCard {
            VStack(alignment: .leading, spacing: 10) {
                // C290: 单行顶栏与左侧「时序趋势」基准线齐平 — 标题 + 本月/近 3 月/近 6 月切换
                HStack(alignment: .center, spacing: 8) {
                    Text("模型用量排行")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 4)

                    FluentSegmentedPicker(
                        options: WorkbenchModelRankingPeriod.allCases.map { ($0.displayName, $0) },
                        selection: $rankingPeriod,
                        horizontalPadding: 7.5,
                        verticalPadding: 2.5
                    )
                }
                .frame(height: 24)
                .padding(.horizontal, 14)

                // 列表区内置滚动: 卡片整体与左侧「时序趋势」等高, 原生粗滚动条永久压制为 0pt 占位,
                // 右侧 14pt 留白槽内以悬浮极细滑块仅在悬停卡片且可滚动时淡入, 显隐零抖动伸缩.
                if canonicalModels.isEmpty {
                    Spacer(minLength: 0)
                    emptyModelsPlaceholder
                        .padding(.horizontal, 14)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            SlimOverlayScrollBridge(
                                controller: scrollController,
                                contentVersion: scrollContentVersion
                            )
                            .frame(width: 0, height: 0)

                            VStack(spacing: 6) {
                                ForEach(Array(canonicalModels.enumerated()), id: \.element.id) { idx, model in
                                    canonicalModelRow(model, rank: idx + 1)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .scrollIndicators(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .trailing) {
                        SlimOverlayScrollbar(
                            coordinateSpaceName: "SlimRankingScrollbarTrack",
                            metrics: scrollController.metrics,
                            isHostHovered: isHoveringCard,
                            motionSuppressed: motionSuppressed,
                            onDragFraction: { fraction in
                                scrollController.scrollTo(fraction: fraction)
                            }
                        )
                    }
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onHover { hovering in
            isHoveringCard = hovering
        }
    }

    private var scrollContentVersion: Int {
        var hasher = Hasher()
        hasher.combine(rankingPeriod)
        hasher.combine(canonicalModels.count)
        hasher.combine(expandedKeys.count)
        for key in expandedKeys.sorted() {
            hasher.combine(key)
        }
        return hasher.finalize()
    }

    // MARK: - 排名徽章

    private func rankBadge(_ rank: Int) -> some View {
        let fg: Color
        let bg: Color
        switch rank {
        case 1:
            fg = SettingsDemoTokens.accent
            bg = SettingsDemoTokens.accent.opacity(0.18)
        case 2:
            fg = Color(hex: "A855F7")
            bg = Color(hex: "A855F7").opacity(0.16)
        case 3:
            fg = SettingsDemoTokens.ok
            bg = SettingsDemoTokens.ok.opacity(0.16)
        default:
            fg = SettingsDemoTokens.text2
            bg = SettingsDemoTokens.surfaceHover
        }
        return Text("\(rank)")
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(fg)
            .frame(width: 20, height: 20)
            .background(bg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    // MARK: - 归并后模型排行行

    private func canonicalModelRow(_ model: CanonicalModelSummary, rank: Int) -> some View {
        let isExpanded = expandedKeys.contains(model.canonicalKey)
        let hasMultipleSources = model.sources.count > 1

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                rankBadge(rank)

                // 厂商品牌徽章 (T47 配置页统一 18pt 规格)
                AgentBrandBadge(
                    asset: AgentBrandPalette.asset(forModelKey: model.canonicalKey),
                    seriesHex: model.colorHex,
                    size: AgentBrandBadge.configurationSize,
                    followsTheme: false,
                    fallbackMonogram: String(model.displayName.prefix(1)).uppercased(),
                    frameless: true
                )

                // 名称 + 极简多渠道展开指示 + 份额条
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(model.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help("\(model.displayName) · \(model.vendor)")

                        if hasMultipleSources {
                            HStack(spacing: 2) {
                                Text("\(model.sources.count)")
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 7.5, weight: .bold))
                            }
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.accent)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(
                                SettingsDemoTokens.accent.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            )
                            .fixedSize()
                            .help(isExpanded ? "收起 \(model.sources.count) 个来源渠道" : "展开 \(model.sources.count) 个来源渠道")
                        }
                    }

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(SettingsDemoTokens.surfaceHover)
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(Color(hex: model.colorHex))
                                .frame(
                                    width: max(
                                        2,
                                        proxy.size.width * CGFloat(min(1.0, max(0.0, model.sharePercent / 100.0)))
                                    )
                                )
                        }
                    }
                    .frame(height: 4.5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 右侧 Token / 占比 / 费用
                VStack(alignment: .trailing, spacing: 1.5) {
                    Text(model.totalTokensText)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(String(format: "%.1f%%", model.sharePercent))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text2)

                        if let costText = model.costText {
                            Text(costText)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.ok)
                        }
                    }
                    .lineLimit(1)
                }
                .fixedSize()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7.5)
            .background(
                SettingsDemoTokens.bg.opacity(0.45),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard hasMultipleSources else { return }
                if isExpanded {
                    expandedKeys.remove(model.canonicalKey)
                } else {
                    expandedKeys.insert(model.canonicalKey)
                }
            }

            // 展开后的各来源贡献下钻列表 (在固定高度 ScrollView 内平滑展开, 不拉伸外卡)
            if isExpanded && hasMultipleSources {
                VStack(spacing: 4) {
                    ForEach(model.sources) { src in
                        HStack(spacing: 6) {
                            Text("↳")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text3)

                            Text(src.rawModelName)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help("\(src.rawModelName) · \(src.agentDisplayName)")

                            Text(src.agentDisplayName)
                                .font(.system(size: 9.5))
                                .foregroundStyle(SettingsDemoTokens.text2)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(
                                    SettingsDemoTokens.surfaceHover,
                                    in: RoundedRectangle(cornerRadius: 3, style: .continuous)
                                )
                                .fixedSize()

                            Spacer(minLength: 4)

                            HStack(spacing: 4) {
                                Text(src.tokensText)
                                    .foregroundStyle(SettingsDemoTokens.text2)
                                if let cost = src.costText {
                                    Text(cost)
                                        .foregroundStyle(SettingsDemoTokens.ok)
                                }
                            }
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            SettingsDemoTokens.surface.opacity(0.72),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                    }
                }
                .padding(.leading, 8)
            }
        }
    }

    private var emptyModelsPlaceholder: some View {
        HStack {
            Spacer()
            Text("暂无模型消耗数据")
                .font(.system(size: 12))
                .foregroundStyle(SettingsDemoTokens.text3)
            Spacer()
        }
        .padding(.vertical, 24)
    }
}

