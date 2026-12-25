import SwiftUI
import BruceAppCore

/// 全域模型用量排行与跨源归并卡片 (design/06 §4.4 · T55 L1 融合升级).
///
/// 承接从菜单栏 Token 用量卡移出的模型用量排行:
/// - 保留「合并视图 / 原始渠道」切换与多渠道来源树下钻;
/// - 支持「同步上方 / 本月 / 近 3 月 / 近 6 月」独立周期切换;
/// - 默认展示 Top 5 并在超出时提供「展开全部 / 收起」, 在双栏主区与时序趋势平衡并列.
struct CanonicalModelAnalyticsCard: View {
    let canonicalModels: [CanonicalModelSummary]
    @Binding var rankingPeriod: WorkbenchModelRankingPeriod
    /// L1 双栏模式下采用紧凑行内排布, 避免窄栏折行.
    var compactColumn: Bool = true

    @State private var isMergedView = true
    @State private var expandedKeys: Set<String> = []
    @State private var showsAllRows = false

    private static let defaultVisibleLimit = 5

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

    private var displayedCanonicalModels: [CanonicalModelSummary] {
        if showsAllRows || canonicalModels.count <= Self.defaultVisibleLimit {
            return canonicalModels
        }
        return Array(canonicalModels.prefix(Self.defaultVisibleLimit))
    }

    private var displayedRawSources: [ModelSourceContribution] {
        if showsAllRows || allRawSources.count <= Self.defaultVisibleLimit {
            return allRawSources
        }
        return Array(allRawSources.prefix(Self.defaultVisibleLimit))
    }

    private var totalItemCount: Int {
        isMergedView ? canonicalModels.count : allRawSources.count
    }

    var body: some View {
        FluentCard {
            VStack(alignment: .leading, spacing: 10) {
                // 第一行: 标题 + 模型数 + 合并/原始切换
                HStack(alignment: .center, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("模型用量排行")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text)
                            .lineLimit(1)
                        Text("\(canonicalModels.count) 款")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(SettingsDemoTokens.ok)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                SettingsDemoTokens.ok.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                            )
                    }

                    Spacer(minLength: 4)

                    FluentSegmentedPicker(
                        options: [
                            ("合并", true),
                            ("原始", false)
                        ],
                        selection: $isMergedView
                    )
                }

                // 第二行: 周期切换 (同步上方 / 本月 / 近 3 月 / 近 6 月)
                FluentSegmentedPicker(
                    options: WorkbenchModelRankingPeriod.allCases.map { ($0.displayName, $0) },
                    selection: $rankingPeriod
                )

                if canonicalModels.isEmpty {
                    emptyModelsPlaceholder
                } else if isMergedView {
                    VStack(spacing: 6) {
                        ForEach(Array(displayedCanonicalModels.enumerated()), id: \.element.id) { idx, model in
                            canonicalModelRow(model, rank: idx + 1)
                        }
                    }
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(displayedRawSources.enumerated()), id: \.offset) { index, src in
                            rawSourceRow(src, rank: index + 1)
                        }
                    }
                }

                if totalItemCount > Self.defaultVisibleLimit {
                    Button {
                        showsAllRows.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Spacer()
                            Text(showsAllRows ? "收起排行" : "展开全部 \(totalItemCount) 项")
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: showsAllRows ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                            Spacer()
                        }
                        .foregroundStyle(SettingsDemoTokens.accent)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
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

                // 名称 + 渠道徽章 + 份额条
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(model.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help("\(model.displayName) (\(model.vendor))")

                        if !compactColumn {
                            Text(model.vendor)
                                .font(.system(size: 9.5))
                                .foregroundStyle(SettingsDemoTokens.text3)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(
                                    SettingsDemoTokens.surfaceHover,
                                    in: RoundedRectangle(cornerRadius: 3, style: .continuous)
                                )
                        }

                        if hasMultipleSources {
                            Button {
                                if isExpanded {
                                    expandedKeys.remove(model.canonicalKey)
                                } else {
                                    expandedKeys.insert(model.canonicalKey)
                                }
                            } label: {
                                HStack(spacing: 2) {
                                    Text("\(model.sources.count) 渠道")
                                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 7.5, weight: .bold))
                                }
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(SettingsDemoTokens.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    SettingsDemoTokens.accent.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 3, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help(isExpanded ? "收起渠道明细" : "展开 \(model.sources.count) 个渠道明细")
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

            // 展开后的各来源贡献下钻列表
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
                                .help(src.rawModelName)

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
                                Text("\(src.tokensText) (\(String(format: "%.0f%%", src.shareOfModelPercent)))")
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
            Text("该周期暂无模型消耗数据")
                .font(.system(size: 12))
                .foregroundStyle(SettingsDemoTokens.text3)
            Spacer()
        }
        .padding(.vertical, 24)
    }
}
