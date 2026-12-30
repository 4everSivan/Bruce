import AppKit
import SwiftUI
import BruceAppCore
import BruceOnboardingCore
import UniformTypeIdentifiers

/// Agent 用量分析与 Token 统计工作台顶层视图 (design/06 §4.4 · T55 L1 双栏融合 + S3 折叠探针).
struct AgentUsageWorkbenchView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var timeRange: AnalyticsTimeRange = .sevenDays
    /// T55 S3: 底部会话探针展开状态 (默认收起为单行摘要条; 遇异常自动展开).
    @State private var probesExpanded: Bool = false
    /// C287: 仅追踪用户手动点击「重新检查」, 完成后发轻量 Toast.
    @State private var manualRescanPending: Bool = false

    var body: some View {
        let snapshot = model.analyticsSnapshot(range: timeRange)

        return VStack(alignment: .leading, spacing: 14) {
            // 顶部时间切片与导出工具条
            headerToolbar

            // 4 格核心 KPI 磁贴
            kpiTilesGrid(snapshot.kpi)

            // T55 L1 / C332 黄金双栏主区: 左 57% 时序趋势决定行高, 右 43% 用量排行严格等高内滚动并统一跟随顶部时间切片
            DualColumnSplitLayout(leftRatio: 0.57, spacing: 12) {
                TimelineChartCard(
                    points: snapshot.timeline.points,
                    granularity: snapshot.timeline.granularity,
                    availableAgents: snapshot.agents,
                    availableModels: snapshot.models
                )

                CanonicalModelAnalyticsCard(
                    canonicalModels: snapshot.models
                )
            }

            // 多 Agent 协同矩阵与工程下钻
            AgentComparisonMatrixCard(agents: snapshot.agents)

            // Token 构成四象限与今日活跃时段
            TokenCompositionCard(
                kpi: snapshot.kpi,
                hourlyTokens: snapshot.todayHourlyTokens
            )

            // T55 S3 底部会话探针折叠摘要条 (遇异常自动展开, 展开为 3 列紧凑微格)
            sessionProbeFooterCard
        }
        .onChange(of: model.busyModules.contains(.agentUsage)) { wasBusy, isBusy in
            guard manualRescanPending, wasBusy, !isBusy else { return }
            manualRescanPending = false
            let probes = (model.moduleResults[.agentUsage]?.localDependencies ?? [])
                .filter { $0.kind == .sessionDirectory }
            let ready = probes.filter { $0.status == .available }.count
            let rustAvailable = coordinator.collectorRuntimeStatus == .rustAvailable
            if !rustAvailable {
                model.postSettingsToast("依赖检查完成：Collector 不可用", tone: .warn)
            } else {
                model.postSettingsToast("依赖检查完成 · \(ready)/\(probes.count) 个会话源就绪", tone: .ok)
            }
        }
    }

    // MARK: - 顶部时间切片与工具栏

    private var headerToolbar: some View {
        HStack(alignment: .center, spacing: 10) {
            FluentSegmentedPicker(
                options: AnalyticsTimeRange.allCases.map { ($0.displayName, $0) },
                selection: $timeRange
            )

            Spacer()

            Button("导出 CSV 账单") {
                exportCSV()
            }
            .fluentButton()
            .help("导出归一化模型与 Token 账单 CSV")

            Button("导出 JSON 明细") {
                exportJSON()
            }
            .fluentButton()
            .help("导出完整会话用量 JSON 原始结构")
        }
    }

    // MARK: - 4 格核心 KPI 磁贴 (C344 3B: 非对称主次层级, 总 Token 主卡 1.45× 视觉焦点)

    private func kpiTilesGrid(_ kpi: AnalyticsKPISummary) -> some View {
        AsymmetricKPIStripLayout(heroWeight: 1.45, spacing: 12) {
            kpiTile(
                title: "总 Token",
                value: kpi.totalTokensText,
                sub: "\(kpi.equivalentMText) Tokens",
                tag: timeRange.displayName,
                color: SettingsDemoTokens.accent,
                isHero: true
            )

            kpiTile(
                title: "费用",
                value: kpi.costText,
                sub: kpi.averageCostPerMillionText,
                tag: kpi.costTagText,
                color: SettingsDemoTokens.ok
            )

            kpiTile(
                title: "缓存收益",
                value: kpi.cacheHitRateText,
                sub: kpi.cacheSavedCostText,
                tag: "已省",
                color: SettingsDemoTokens.ok
            )

            kpiTile(
                title: "活跃 Agent",
                value: "\(kpi.activeAgentsCount) 个",
                sub: kpi.topAgentText,
                tag: "全域",
                color: SettingsDemoTokens.tokenOutput
            )
        }
    }

    private func kpiTile(
        title: String,
        value: String,
        sub: String,
        tag: String,
        color: Color,
        isHero: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isHero ? SettingsDemoTokens.text : SettingsDemoTokens.text2)
                Spacer()
                Text(tag)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        color.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
            }

            Text(value)
                .font(.system(size: isHero ? 22 : 18, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(isHero ? color : SettingsDemoTokens.text)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Text(sub)
                .font(.system(size: 11))
                .foregroundStyle(SettingsDemoTokens.text3)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if isHero {
                LinearGradient(
                    colors: [color.opacity(0.11), SettingsDemoTokens.surface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                SettingsDemoTokens.surface
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SettingsDemoTokens.radiusCard, style: .continuous)
                .strokeBorder(
                    isHero ? color.opacity(0.28) : SettingsDemoTokens.separator,
                    lineWidth: 1
                )
        )
    }

    // MARK: - 底部会话探针折叠摘要条 (T55 S3: 常态单行摘要 + 异常自动展开 + 3 列微格矩阵)

    private var sessionProbeFooterCard: some View {
        let result = model.moduleResults[.agentUsage]
        let sessionProbes = (result?.localDependencies ?? [])
            .filter { $0.kind == .sessionDirectory }
        let busy = model.busyModules.contains(.agentUsage)
        let rustAvailable = coordinator.collectorRuntimeStatus == .rustAvailable
        let readyProbes = sessionProbes.filter { $0.status == .available }
        let unauthorizedProbes = sessionProbes.filter { $0.status != .available && $0.status != .missing }
        let missingSessionNames = Set(
            sessionProbes
                .filter { $0.status == .missing }
                .compactMap { $0.detail }
        )
        let warnings = visibleAgentUsageWarnings(
            result?.warnings ?? [],
            missingSessionNames: missingSessionNames
        )
        let hasIssues = !rustAvailable || !unauthorizedProbes.isEmpty || !warnings.isEmpty
        let isExpanded = probesExpanded || hasIssues

        let summaryHeadline: String = if !rustAvailable {
            "Collector 不可用"
        } else if !unauthorizedProbes.isEmpty {
            "\(unauthorizedProbes.count) 项未授权"
        } else if !warnings.isEmpty {
            "\(warnings.count) 条告警"
        } else {
            "会话来源"
        }

        return FluentCard {
            VStack(alignment: .leading, spacing: 0) {
                // 单行折叠摘要条 (去除冗余次要描述, 让图标与计数自解释; 4B: 就绪启用呼吸脉冲)
                HStack(spacing: 10) {
                    FluentStatusDot(level: hasIssues ? .warn : .ok, pulsing: !hasIssues)

                    Text(summaryHeadline)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(hasIssues ? SettingsDemoTokens.warn : SettingsDemoTokens.text)
                        .lineLimit(1)

                    if !readyProbes.isEmpty {
                        HStack(spacing: -5) {
                            ForEach(Array(readyProbes.prefix(6).enumerated()), id: \.offset) { _, probe in
                                probeBrandBadge(for: probe.detail ?? "会话源")
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                            .strokeBorder(SettingsDemoTokens.surface, lineWidth: 1.5)
                                    )
                            }
                        }
                        .accessibilityHidden(true)
                    }

                    if !sessionProbes.isEmpty {
                        Text("\(readyProbes.count)/\(sessionProbes.count)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text2)
                    }

                    Spacer(minLength: 6)

                    if !sessionProbes.isEmpty {
                        Button {
                            withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.18)) {
                                probesExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(isExpanded ? "收起" : "详情")
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                        }
                        .fluentButton()
                        .disabled(hasIssues)
                        .help(hasIssues ? "存在异常时保持展开" : (isExpanded ? "收起会话源" : "展开全部会话源"))
                    }

                    Button {
                        manualRescanPending = true
                        coordinator.rescan()
                    } label: {
                        HStack(spacing: 5) {
                            FullTurnSpinningIcon(
                                systemName: "arrow.clockwise",
                                isSpinning: busy,
                                font: .system(size: 11, weight: .medium)
                            )
                            Text("重新检查")
                        }
                    }
                    .fluentButton()
                    .disabled(busy)
                    .accessibilityLabel("重新检查 Agent 用量依赖")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                // 展开态: 3 列紧凑微格矩阵 (保留未安装置灰项)
                if isExpanded {
                    SettingsDemoTokens.separator.frame(height: 1)

                    VStack(alignment: .leading, spacing: 8) {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3),
                            spacing: 6
                        ) {
                            collectorProbeGridCell(rustAvailable: rustAvailable)
                            ForEach(Array(sessionProbes.enumerated()), id: \.offset) { _, probe in
                                sessionProbeGridCell(probe)
                            }
                        }

                        ForEach(warnings, id: \.self) { warning in
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsDemoTokens.warn)
                                Text(warning)
                                    .font(.system(size: 11))
                                    .foregroundStyle(SettingsDemoTokens.text2)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                SettingsDemoTokens.warn.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                        }

                        Text("仅本机分析")
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func collectorProbeGridCell(rustAvailable: Bool) -> some View {
        HStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill((rustAvailable ? SettingsDemoTokens.ok : SettingsDemoTokens.warn).opacity(0.16))
                Image(systemName: "cpu")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(rustAvailable ? SettingsDemoTokens.ok : SettingsDemoTokens.warn)
            }
            .frame(width: AgentBrandBadge.configurationSize, height: AgentBrandBadge.configurationSize)

            Text("Rust Collector")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text)
                .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                FluentStatusDot(level: rustAvailable ? .ok : .warn)
                Text(rustAvailable ? "可用" : "不可用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(rustAvailable ? SettingsDemoTokens.text2 : SettingsDemoTokens.warn)
            }
            .fixedSize()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(
            (rustAvailable ? SettingsDemoTokens.bg.opacity(0.55) : SettingsDemoTokens.warn.opacity(0.10)),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    rustAvailable ? SettingsDemoTokens.separator.opacity(0.65) : SettingsDemoTokens.warn.opacity(0.5),
                    lineWidth: 1
                )
        )
    }

    private func sessionProbeGridCell(_ probe: DependencyProbe) -> some View {
        let name = probe.detail ?? "会话源"
        let isAvailable = probe.status == .available
        let isMissing = probe.status == .missing
        let isWarn = !isAvailable && !isMissing

        return HStack(spacing: 7) {
            probeBrandBadge(for: name)

            Text(name)
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsDemoTokens.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(name)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                if !isMissing {
                    FluentStatusDot(level: isAvailable ? .ok : .warn)
                }
                Text(isAvailable ? "就绪" : isMissing ? "未安装" : "未授权")
                    .font(.system(size: 10.5, weight: isWarn ? .semibold : .regular))
                    .foregroundStyle(
                        isAvailable
                            ? SettingsDemoTokens.text2
                            : isMissing ? SettingsDemoTokens.text3 : SettingsDemoTokens.warn
                    )
            }
            .fixedSize()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(
            (isWarn ? SettingsDemoTokens.warn.opacity(0.10) : SettingsDemoTokens.bg.opacity(0.55)),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isWarn ? SettingsDemoTokens.warn.opacity(0.55) : SettingsDemoTokens.separator.opacity(0.65),
                    lineWidth: 1
                )
        )
        .opacity(isMissing ? 0.52 : 1.0)
    }

    private func probeBrandBadge(for displayName: String) -> some View {
        let meta = Self.probeAgentMeta(for: displayName)
        return AgentBrandBadge(
            asset: meta.agentID.flatMap { AgentBrandPalette.asset(forAgent: $0) },
            seriesHex: meta.colorHex,
            size: AgentBrandBadge.configurationSize,
            followsTheme: false,
            fallbackMonogram: String(displayName.prefix(1)).uppercased(),
            frameless: true
        )
    }

    private static func probeAgentMeta(for displayName: String) -> (agentID: String?, colorHex: String) {
        switch displayName {
        case "Claude Code": return ("claude-code", "#D97757")
        case "Codex CLI": return ("codex", "#10A37F")
        case "Kimi Code CLI": return ("kimi-code-cli", "#4C9CFF")
        case "Kimi Work": return ("kimi-work", "#4C9CFF")
        case "OpenCode": return ("opencode", "#A855F7")
        case "ZCode": return ("zcode", "#6366F1")
        case "CodeBuddy": return ("codebuddy", "#5B3DF5")
        case "Pi": return ("pi", "#EC4899")
        case "DSH": return ("dsh", "#4D6BFE")
        case "Antigravity CLI", "Antigravity IDE": return ("antigravity", "#6366F1")
        default: return (nil, "#64748B")
        }
    }

    // MARK: - 数据导出实现

    private func exportCSV() {
        let canonicalModels = model.analyticsSnapshot(range: timeRange).models
        var csv = "CanonicalModel,Vendor,TotalTokens,EstimatedCostUSD,SharePercent,SourceCount\n"
        let quoted = { (text: String) in "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        for m in canonicalModels {
            let cost = m.estimatedCostUsd.map { String(format: "%.4f", $0) } ?? ""
            csv += "\(quoted(m.displayName)),\(quoted(m.vendor)),\(m.totalTokens),\(cost),\(String(format: "%.2f", m.sharePercent)),\(m.sources.count)\n"
        }

        saveTextToFile(content: csv, defaultName: "bruce_agent_usage_\(Date.now.formatted(.iso8601.year().month().day())).csv")
    }

    private func exportJSON() {
        guard let artifact = model.decodedAgentUsageArtifact() else {
            model.postSettingsToast("当前暂无已缓存的 Agent 用量数据", tone: .warn)
            return
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(artifact), let jsonStr = String(data: data, encoding: .utf8) else {
            model.postSettingsToast("数据格式化失败", tone: .danger)
            return
        }

        saveTextToFile(content: jsonStr, defaultName: "bruce_agent_usage_artifact.json")
    }

    private func saveTextToFile(content: String, defaultName: String) {
        let savePanel = NSSavePanel()
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = defaultName

        if savePanel.runModal() == .OK, let url = savePanel.url {
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                model.postSettingsToast("已导出 \(url.lastPathComponent)", tone: .ok)
            } catch {
                model.postSettingsToast("导出保存失败：\(error.localizedDescription)", tone: .danger)
            }
        }
    }

    private func visibleAgentUsageWarnings(
        _ warnings: [String],
        missingSessionNames: Set<String>
    ) -> [String] {
        warnings.filter { warning in
            guard !warning.hasPrefix("Kimi Work ") else { return false }
            let duplicatesMissingSource = missingSessionNames.contains { name in
                warning == "\(name) 不可用" || warning == "\(name) 暂不可用"
            }
            return !duplicatesMissingSource
        }
    }
}

// MARK: - 等高比例双栏布局 (左列决定行高, 右列严格对齐同高且内滚动, 滚动容器内高度零塌陷)

private struct DualColumnSplitLayout: Layout {
    let leftRatio: CGFloat
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else {
            return subviews.first?.sizeThatFits(proposal) ?? .zero
        }
        let totalWidth = proposal.width ?? 800
        let usable = max(0, totalWidth - spacing)
        let leftWidth = (usable * leftRatio).rounded(.down)
        let leftSize = subviews[0].sizeThatFits(ProposedViewSize(width: leftWidth, height: nil))
        return CGSize(width: totalWidth, height: leftSize.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else {
            subviews.first?.place(at: bounds.origin, proposal: proposal)
            return
        }
        let usable = max(0, bounds.width - spacing)
        let leftWidth = (usable * leftRatio).rounded(.down)
        let rightWidth = max(0, usable - leftWidth)
        let lockedHeight = bounds.height
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: leftWidth, height: lockedHeight)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX + leftWidth + spacing, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: rightWidth, height: lockedHeight)
        )
    }
}

// MARK: - 非对称主次 KPI 横向布局 (C344 3B: 首卡权重 heroWeight, 其余均分且全行严格等高)

private struct AsymmetricKPIStripLayout: Layout {
    let heroWeight: CGFloat
    let spacing: CGFloat

    private func widths(totalWidth: CGFloat, count: Int) -> [CGFloat] {
        guard count > 0 else { return [] }
        if count == 1 { return [totalWidth] }
        let usable = max(0, totalWidth - spacing * CGFloat(count - 1))
        let totalWeight = heroWeight + CGFloat(count - 1)
        let heroW = (usable * (heroWeight / totalWeight)).rounded(.down)
        let restCount = count - 1
        let restUsable = max(0, usable - heroW)
        let baseW = (restUsable / CGFloat(restCount)).rounded(.down)
        var result = [heroW]
        for idx in 0..<restCount {
            if idx == restCount - 1 {
                result.append(max(0, restUsable - baseW * CGFloat(restCount - 1)))
            } else {
                result.append(baseW)
            }
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totalWidth = proposal.width ?? 800
        let colWidths = widths(totalWidth: totalWidth, count: subviews.count)
        let maxHeight = zip(subviews, colWidths).reduce(CGFloat(0)) { current, pair in
            max(current, pair.0.sizeThatFits(ProposedViewSize(width: pair.1, height: nil)).height)
        }
        return CGSize(width: totalWidth, height: maxHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let colWidths = widths(totalWidth: bounds.width, count: subviews.count)
        var x = bounds.minX
        for (subview, width) in zip(subviews, colWidths) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width + spacing
        }
    }
}
