import SwiftUI
import BruceAppCore

/// 全域模型用量排行与跨源归并卡片 (design/06 §4.4 · T55 L1 融合升级).
///
/// 承接从菜单栏 Token 用量卡移出的模型用量排行:
/// - 与左侧「时序趋势」卡片严格等高, 列表区内置垂直滚动浏览全部模型与多渠道下钻, 绝不撑破双栏结构;
/// - 支持「本月 / 近 3 月 / 近 6 月」独立周期与「合并 / 原始」视图切换;
/// - 去除冗余次要徽章与说明文案, 让层级与排版自解释.
struct CanonicalModelAnalyticsCard: View {
    let canonicalModels: [CanonicalModelSummary]
    @Binding var rankingPeriod: WorkbenchModelRankingPeriod

    @State private var isMergedView = true
    @State private var expandedKeys: Set<String> = []

    private var allRawSources: [ModelSourceContribution] {
        var list: [ModelSourceContribution] = []
        for model in canonicalModels {
            if model.sources.isEmpty {
                list.append(ModelSourceContribution(
                    rawModelName: model.canonicalKey == "unknown" ? "未标注模型" : model.canonicalKey,
                    agentID: "",
                    agentDisplayName: "通用",
                    tokens: model.totalTokens,
                    tokensText: model.totalTokensText,
                    costUsd: model.estimatedCostUsd,
                    costText: model.costText,
                    shareOfModelPercent: 100.0
                ))
            } else {
                list.append(contentsOf: model.sources)
            }
        }
        return list.sorted { $0.tokens > $1.tokens }
    }

    var body: some View {
        FluentCard {
            VStack(alignment: .leading, spacing: 10) {
                // 第一行: 标题 + 合并/原始切换 (去除冗余计数胶囊)
                HStack(alignment: .center, spacing: 8) {
                    Text("模型用量排行")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    FluentSegmentedPicker(
                        options: [
                            ("合并", true),
                            ("原始", false)
                        ],
                        selection: $isMergedView
                    )
                }

                // 第二行: 本月 / 近 3 月 / 近 6 月独立周期切换
                FluentSegmentedPicker(
                    options: WorkbenchModelRankingPeriod.allCases.map { ($0.displayName, $0) },
                    selection: $rankingPeriod
                )

                // 列表区内置滚动: 卡片整体与左侧「时序趋势」等高, 展开渠道或浏览全部模型均不撑破双栏
                if canonicalModels.isEmpty {
                    Spacer(minLength: 0)
                    emptyModelsPlaceholder
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        if isMergedView {
                            LazyVStack(spacing: 6) {
                                ForEach(Array(canonicalModels.enumerated()), id: \.element.id) { idx, model in
                                    canonicalModelRow(model, rank: idx + 1)
                                }
                            }
                            .padding(.trailing, 2)
                        } else {
                            LazyVStack(spacing: 6) {
                                ForEach(Array(allRawSources.enumerated()), id: \.offset) { index, src in
                                    rawSourceRow(src, rank: index + 1)
                                }
                            }
                            .padding(.trailing, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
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

    // MARK: - 原始渠道平铺行

    private func rawSourceRow(_ src: ModelSourceContribution, rank: Int) -> some View {
        HStack(spacing: 8) {
            rankBadge(rank)

            VStack(alignment: .leading, spacing: 1) {
                Text(src.rawModelName)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(src.rawModelName)
                Text(src.agentDisplayName)
                    .font(.system(size: 10))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 1) {
                Text(src.tokensText)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                if let cost = src.costText {
                    Text(cost)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.ok)
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            SettingsDemoTokens.bg.opacity(0.42),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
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
