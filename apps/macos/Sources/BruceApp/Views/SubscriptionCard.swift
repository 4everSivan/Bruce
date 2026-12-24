import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// 订阅用量卡: 标题行、provider 段列表与底栏 (design/03 规则 32).
// 段版式见 SubscriptionProviderSectionView, 共用部件见 SubscriptionCardComponents.
// 只排内容, 卡片容器 (纯色背景, 圆角) 由装配层统一提供.
// 数据全部来自 BruceAppCore 的 SubscriptionViewModel, 组件不读取任何凭证或 artifact.

/// 订阅用量卡: 标题行 + 若干 provider 段, 段间 1pt 分隔线.
/// 每个 provider 段头部行尾带独立定向刷新按钮 (设计契约), 状态与动作
/// 全部经参数注入; 组件不读取凭证, artifact 或 AppModel.
struct SubscriptionCard: View {
    let viewModel: SubscriptionViewModel
    /// 卡片收起态 (定稿方案 C 变体 2): 收起时只渲染标题行 + 迷你摘要.
    var isCollapsed: Bool = false
    var onToggleCollapse: () -> Void = {}
    /// C271: Tab 模式不再渲染卡内标题行 (标题已上移到顶栏); 栈模式保持默认 true.
    var showsHeader: Bool = true
    /// 各 Provider 刷新按钮呈现状态, key 为 SubscriptionProviderID rawValue;
    /// section 无法归一为已知 Provider 或缺键时不渲染按钮 (fail-closed).
    var refreshControls: [String: SubscriptionRefreshControlPresentation] = [:]
    /// Provider 定向刷新动作; 目标由 section ID 经
    /// SubscriptionRefreshControlPolicy 解析, 与按钮禁用态共用同一解析.
    var onRefreshProvider: (SubscriptionProviderID) -> Void = { _ in }
    /// 断网横幅「全部重试」: 与底栏「刷新」同一条全量刷新链路.
    var onRefreshAll: () -> Void = {}
    var onOpenSubscriptionSettings: () -> Void = {}
    /// 面板可见性: 隐藏时不得挂载逐帧动画载体 (C044, 见 DashboardPanelAnimationPolicy).
    var panelVisible: Bool = true
    /// 首次呈现即展开账号的段 ID; 仅供预览与渲染核对, 正式装配不传.
    var initiallyExpandedSectionIDs: Set<String> = []

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.motionSuppressed) private var motionSuppressed
    /// 展开态正文的自然高度 (C148); 折叠时容器按显式高度动画收到 0.
    @State private var expandedHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeader {
                CollapsibleCardHeader(
                    title: "订阅用量",
                    isCollapsed: isCollapsed,
                    onToggle: onToggleCollapse,
                    cardID: .subscription
                ) {
                    EmptyView()
                } mini: {
                    collapsedMini
                }
                // 徽章与角标比标题行高, 只放宽竖直方向; 水平仍按原样裁切.
                .clipShape(SideRelaxedClip(dx: 0, dy: 7))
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
            .clipShape(SideRelaxedClip(dx: SubscriptionCardLayout.tintOutset))
        }
    }

    private var sharedOutage: SubscriptionCardPolicy.SharedOutage? {
        SubscriptionCardPolicy.sharedOutage(in: viewModel.sections)
    }

    /// 至少一个 Provider 可刷新且当前没有刷新在途时, 才允许「全部重试」.
    private var canRetryAll: Bool {
        refreshControls.values.contains(where: \.isEnabled)
            && !refreshControls.values.contains(where: \.showsProgress)
    }

    /// 展开态内容 (不含标题行; 标题行由 CollapsibleCardHeader 承担).
    private var expandedContent: some View {
        let outage = sharedOutage
        return VStack(alignment: .leading, spacing: 0) {
            if let outage {
                SharedOutageBanner(
                    outage: outage, canRetry: canRetryAll, onRetryAll: onRefreshAll
                )
            }
            ForEach(Array(viewModel.sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    Rectangle()
                        .fill(SubscriptionCardStyle.border(colorScheme))
                        .frame(height: 1)
                        .opacity(hidesDivider(above: index, outage: outage) ? 0 : 1)
                }
                SubscriptionProviderSectionView(
                    section: section,
                    isFirst: index == 0 && outage == nil,
                    isInSharedOutage: outage?.sectionIDs.contains(section.id) ?? false,
                    refreshControl: refreshControl(for: section),
                    onOpenSettings: onOpenSubscriptionSettings,
                    panelVisible: panelVisible,
                    initiallyExpanded: initiallyExpandedSectionIDs.contains(section.id)
                )
            }

            // 订阅卡底栏: 左侧为 Nothing 三档阈值图例, 右侧与图例平齐展示最后刷新时间 (updatedText).
            SubscriptionFooterView(
                updatedText: viewModel.updatedText,
                colorScheme: colorScheme
            )
        }
    }

    /// 整段染色的段自带边界, 紧邻它的分隔线隐去 (仍占位, 间距不变).
    private func hidesDivider(
        above index: Int, outage: SubscriptionCardPolicy.SharedOutage?
    ) -> Bool {
        [viewModel.sections[index - 1], viewModel.sections[index]].contains { section in
            SubscriptionCardPolicy.isFullyDown(section)
                && outage?.sectionIDs.contains(section.id) != true
        }
    }

    // MARK: 收起态迷你摘要

    /// 收起条 (design/03 规则 32): 各 provider 一组「品牌徽章 + 迷你量条」, 量条取最紧张窗口.
    /// 超过 4 个 provider 时量条移到徽章下方; 无窗口的 provider (纯余额型) 只在有告警时出现.
    private var collapsedMini: some View {
        let sections = viewModel.sections.filter {
            $0.collapsedPeakWindow != nil || SubscriptionCardPolicy.hasIssue($0)
        }
        let outage = sharedOutage
        // 横向可用约 235pt: 超过 8 个 provider 时收小徽章与间距, 不挤出卡片.
        let isDense = sections.count > 8
        let badgeSize: CGFloat = isDense ? 15 : 20
        let pairLayout = sections.count > 4
            ? AnyLayout(VStackLayout(spacing: 3))
            : AnyLayout(HStackLayout(spacing: 6))
        return HStack(spacing: isDense ? 3 : 10) {
            if let outage {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SubscriptionCardStyle.issue)
                    .accessibilityLabel(outage.title)
            }
            ForEach(sections, id: \.id) { section in
                pairLayout {
                    ProviderBrandBadge(
                        providerID: section.badgeProviderID,
                        name: section.name,
                        size: badgeSize
                    )
                    .modifier(IssueBadge(
                        isActive: SubscriptionCardPolicy.hasIssue(section)
                            && outage?.sectionIDs.contains(section.id) != true,
                        size: badgeSize
                    ))
                    if let peak = section.collapsedPeakWindow {
                        MiniMeterBar(
                            usedFraction: peak.usedPercent / 100,
                            isStale: SubscriptionCardPolicy.isFullyDown(section)
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        // 占位沿用 15pt 徽章的行高, 标题行高度不随徽章变大.
        .frame(height: 15)
    }

    /// 解析 section 的刷新按钮呈现与动作; 未知 Provider 或缺呈现状态时
    /// 返回 nil, 该 section 不渲染刷新按钮.
    private func refreshControl(
        for section: SubscriptionProviderSection
    ) -> ProviderRefreshControl? {
        guard let provider = SubscriptionRefreshControlPolicy.providerID(
            forSectionID: section.id
        ), let presentation = refreshControls[provider.rawValue] else {
            return nil
        }
        return ProviderRefreshControl(
            presentation: presentation,
            action: { onRefreshProvider(provider) }
        )
    }
}

// MARK: - 订阅卡底栏 (三档阈值图例 + 最后刷新时间)

/// 订阅卡底部栏: 1pt 边框分隔线, 左侧 Nothing 三档阈值图例 (<50/50–79/≥80),
/// 右侧与图例平齐展示最后刷新时间 (updatedText).
private struct SubscriptionFooterView: View {
    let updatedText: String?
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(SubscriptionCardStyle.border(colorScheme))
                .frame(height: 1)
                .padding(.top, 11)

            HStack(alignment: .center, spacing: 0) {
                HStack(spacing: 12) {
                    legendItem(color: SubscriptionCardStyle.success, text: "<50")
                    legendItem(color: SubscriptionCardStyle.warning, text: "50–79")
                    legendItem(color: SubscriptionCardStyle.critical, text: "≥80")
                }

                if let updatedText {
                    Spacer(minLength: 8)
                    Text(updatedText)
                        .font(NothingFont.mono(9))
                        .foregroundStyle(SubscriptionCardStyle.disabled(colorScheme))
                }
            }
            .padding(.top, 10)
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            Rectangle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .font(NothingFont.mono(9))
                .foregroundStyle(SubscriptionCardStyle.disabled(colorScheme))
        }
    }
}

// MARK: - 预览 fixture

private extension SubscriptionViewModel {
    /// 覆盖 mockup 全部数据形态: 多窗口 provider, ownRow, 高消耗橙/红告警, extraText,
    /// Codex 多账号 (其中一个登录过期), 单账号整段失败, 余额沉底段.
    static var previewFixture: SubscriptionViewModel {
        SubscriptionViewModel(sections: [
            SubscriptionProviderSection(
                id: "kimi",
                name: "Kimi",
                plan: "Fixture Plan",
                status: "ok",
                note: nil,
                extraText: "加量包余额 38%",
                windows: [
                    SubscriptionWindowRow(label: "每 5 小时", usedPercent: 68, resetText: "15:00", ownRow: false),
                    SubscriptionWindowRow(label: "每周", usedPercent: 39, resetText: "3 天后", ownRow: false),
                    SubscriptionWindowRow(label: "每月", usedPercent: 52, resetText: "18 天后", ownRow: false),
                    SubscriptionWindowRow(label: "赠送额度", usedPercent: 81, resetText: "", ownRow: true),
                    SubscriptionWindowRow(label: "加量包", usedPercent: 88, resetText: "", ownRow: true),
                ],
                balance: nil,
                accountCountText: nil
            ),
            SubscriptionProviderSection(
                id: "volcengine",
                name: "火山引擎",
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [
                    SubscriptionWindowRow(label: "每 5 小时", usedPercent: 74, resetText: "14:00", ownRow: false),
                    SubscriptionWindowRow(label: "每周", usedPercent: 46, resetText: "5 天后", ownRow: false),
                    SubscriptionWindowRow(label: "每月", usedPercent: 63, resetText: "21 天后", ownRow: false),
                ],
                balance: nil,
                accountCountText: nil
            ),
            SubscriptionProviderSection(
                id: "codex",
                name: "ChatGPT",
                plan: nil,
                status: "error",
                note: nil,
                extraText: nil,
                windows: [],
                accounts: [
                    CodexAccountViewModel(
                        id: "codex-personal",
                        name: "sivan…",
                        plan: "个人版",
                        status: "ok",
                        note: nil,
                        windows: [
                            SubscriptionWindowRow(label: "每 5 小时", usedPercent: 57, resetText: "16:00", ownRow: false),
                            SubscriptionWindowRow(label: "每周", usedPercent: 96, resetText: "2 天后", ownRow: false),
                        ]
                    ),
                    CodexAccountViewModel(
                        id: "codex-work",
                        name: "work…",
                        plan: "团队版",
                        status: "error",
                        note: "授权已过期, 请重新登录",
                        windows: [
                            SubscriptionWindowRow(label: "每 5 小时", usedPercent: 92, resetText: "13:30", ownRow: false),
                            SubscriptionWindowRow(label: "每周", usedPercent: 71, resetText: "4 天后", ownRow: false),
                        ]
                    ),
                ],
                collapsedWindow: SubscriptionWindowRow(label: "每 5 小时", usedPercent: 92, resetText: "13:30", ownRow: false),
                balance: nil,
                accountCountText: "2 个账号",
                failureIssue: SubscriptionIssuePresentation(
                    title: "凭据失效", detail: "1/2 个账号刷新失败",
                    tooltip: "work…：授权已过期, 请重新登录"
                )
            ),
            SubscriptionProviderSection(
                id: "openai",
                name: "OpenAI",
                plan: nil,
                status: "error",
                note: "用量接口超时, 显示上次快照",
                extraText: nil,
                windows: [
                    SubscriptionWindowRow(label: "每月", usedPercent: 12, resetText: "24 天后", ownRow: false),
                ],
                accounts: [],
                collapsedWindow: nil,
                balance: nil,
                accountCountText: nil,
                lastSuccessText: "上次成功 14:20",
                failureIssue: SubscriptionIssuePresentation(
                    title: "网络异常", detail: "用量接口超时", tooltip: "用量接口超时"
                )
            ),
            SubscriptionProviderSection(
                id: "deepseek",
                name: "DeepSeek",
                plan: nil,
                status: "ok",
                note: nil,
                extraText: nil,
                windows: [],
                
                balance: BalanceRow(amount: 38.21, currency: "CNY"),
                accountCountText: "按量付费"
            ),
        ])
    }
}

// MARK: - 预览

// 命令行 swift build 无法解析 #Preview 宏插件 (PreviewsMacros),
// 这里用 PreviewProvider, Xcode 画布同样可直接预览;
// canImport 守住无 Xcode 工具链, 与 UsageHeroCard 的处理一致.
#if DEBUG && canImport(PreviewsMacros)
struct SubscriptionCard_Previews: PreviewProvider {
    /// 预览呈现矩阵: kimi/volcengine 常态可点; codex (多账号) 定向刷新中
    /// (spinner+禁用); deepseek 模拟全量刷新冲突禁用;
    /// openai 非已知 SubscriptionProviderID, 不渲染按钮 (fail-closed).
    private static var previewControls: [String: SubscriptionRefreshControlPresentation] {
        func make(
            _ name: String, refreshing: Bool = false, enabled: Bool = true
        ) -> SubscriptionRefreshControlPresentation {
            SubscriptionRefreshControlPolicy.make(
                displayName: name,
                isProviderRefreshing: refreshing,
                isFullRefreshRunning: !enabled,
                isRunnable: true
            )
        }
        return [
            "kimi": make("Kimi"),
            "volcengine": make("火山引擎"),
            "codex": make("ChatGPT", refreshing: true, enabled: false),
            "deepseek": make("DeepSeek", enabled: false),
        ]
    }

    static var previews: some View {
        SubscriptionCard(
            viewModel: .previewFixture,
            refreshControls: previewControls,
            onRefreshProvider: { _ in },
            initiallyExpandedSectionIDs: ["codex"]
        )
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(12)
            .frame(width: 400)
            .background(
                LinearGradient(
                    colors: [Color(hex: "#dce8f2"), Color(hex: "#e9e4ef"), Color(hex: "#f2ede4")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .previewDisplayName("订阅用量卡")
    }
}
#endif
