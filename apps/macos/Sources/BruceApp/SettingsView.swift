import BruceAppCore
import BruceOnboardingCore
import Foundation
import SwiftUI

/// 设置页: 左侧边栏分类导航 + 右侧单分类面板, Fluent 平面视觉
/// (token 与组件见 Settings/FluentSettingsChrome.swift, 1:1 对齐
/// _adflow_backup/original_docs/design/settings-layout-demo.html).
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var coordinator: OnboardingCoordinator
    @EnvironmentObject var diagnostics: DiagnosticService
    @EnvironmentObject var updates: SoftwareUpdateService
    @EnvironmentObject var pricingSync: PricingCatalogSyncService
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.motionSuppressed) var motionSuppressed

    var onReopenWelcome: () -> Void = {}

    /// 侧边栏选中分类.
    @State var category = SettingsCategory.general
    @State var diagnosticsPreview = ""
    @State var showsDiagnosticsPreview = false
    // 订阅额度分区输入态 (编辑态由配置对话框内部管理)
    @State var deepseekValues: [String: String] = [:]
    @State var volcengineValues: [String: String] = [:]
    @State var showsVolcengineCCImportConfirm = false
    @State var zhipuValues: [String: String] = [:]
    @State var zhipuSiteIsCN = true
    @State var kimiValues: [String: String] = [:]
    @State var stepfunValues: [String: String] = [:]
    @State var showsStepFunWebLogin = false
    @State var stepfunLoginSite: StepFunSite = .domestic
    @State var jevValues: [String: String] = [:]
    @State var clineValues: [String: String] = [:]
    @State var claudePasteText = ""
    @State var claudeEditing = false
    @State var grokPasteText = ""
    @State var grokEditing = false
    @State var opencodeGoValues: [String: String] = [:]
    @State var showsCodexCCImportConfirm = false
    // 订阅额度标签式管理: 本次会话点击添加的 provider 与 P2 配置 sheet 目标
    @State var addedSubscriptionProviders: Set<SubscriptionProviderID> = []
    /// 当前在配置 sheet 中打开的 provider (P2 对话框).
    @State var configuringProvider: SubscriptionProviderID?
    @State var providerToAdd: SubscriptionProviderID?
    // C209: 系统通知授权探针随「额度预警气泡」开关退役一并删除 —— 气泡投递不依赖系统通知权限。
    // 首次启动时引导配置 Bruce 自有 Keychain 访问权限
    @State var showsKeychainAccessGuide = false
    /// C156: 同一面板的两种用途 —— 首次未配置的自动引导 (false) 与主动查看/重新配置 (true).
    @State var keychainGuideShowsStatus = false
    @State var didEvaluateKeychainAccessGuide = false
    // 外部 CLI 来源由独立 sheet 管理, 避免在通用页内堆叠两个开关.
    @State var showsExternalKeychainSourceManager = false
    // 数据管理: 清理确认与操作反馈
    @State var showsClearCacheConfirm = false
    @State var dataActionMessage: String?
    @State var accountRemovalRequest: AccountRemovalRequest?
    @State var accountRenameRequest: AccountRenameRequest?
    /// 统一悬浮错误胶囊状态 (C111: 零抖动、4s倒计时、手动✕关闭、Tab切换自动失效)
    @State private var activeToastMessage: String?
    @State var highlightEgressSettings = false

    struct AccountRemovalRequest {
        let provider: SubscriptionProviderID
        let accountID: String
        let displayName: String
    }

    /// 侧边栏分类由 BruceAppCore.SettingsCategory 提供 (C157: 空态 CTA 深链复用).

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                // C152: 侧栏宽度按窗口内容宽度锁定比例, 窗口缩放时左右比例不变.
                sidebar(width: SettingsWindowMetrics.sidebarWidth(forContentWidth: proxy.size.width))
                // demo: 侧栏与内容之间是 1px 平面分隔线, 非系统 Divider 的半透明黑
                Rectangle()
                    .fill(SettingsDemoTokens.separator)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            crumb("设置 / \(category.title)")
                            paneTitle(category.title)
                            paneContent
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onAppear { navigateToEgressIfRequested(scroll) }
                    .onChange(of: coordinator.requestedEgressSettings) { _, _ in
                        navigateToEgressIfRequested(scroll)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SettingsDemoTokens.window)
                .overlay(alignment: .top) {
                    // 统一悬浮极客高斯胶囊 (C111: 绝对 0px 布局抖动，8pt圆角 + 42pt高 + 420pt固定宽)
                    if let message = activeToastMessage {
                        SettingsFloatingToastView(
                            message: message,
                            tone: .warn,
                            onDismiss: {
                                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                                    activeToastMessage = nil
                                    model.setSettingsError(nil)
                                }
                            }
                        )
                        .padding(.top, 14)
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity
                        ))
                    }
                }
                // P2 配置对话框: 挂在右侧内容 ScrollView 上, 与 body 根的
                // showsDiagnosticsPreview sheet 错开挂载点, 避免同视图双 sheet 冲突.
                .sheet(isPresented: Binding(
                    get: { configuringProvider != nil },
                    set: { isPresented in
                        if !isPresented { configuringProvider = nil }
                    }
                )) {
                    if let id = configuringProvider {
                        providerConfigSheet(id)
                    }
                }
            }
        }
        .preferredColorScheme(coordinator.appearanceMode.colorScheme)
        .environment(\.BruceResolvedTheme, coordinator.resolvedTheme)
        .sheet(isPresented: $showsDiagnosticsPreview) {
            diagnosticsPreviewSheet
        }
        // 订阅相关确认对话框提升到 body 级: 触发按钮在 P2 配置 sheet 内,
        // 挂在被遮罩的面板视图下可能无法呈现.
        .confirmationDialog(
            "从 CC Switch 导入火山引擎凭证?",
            isPresented: $showsVolcengineCCImportConfirm,
            titleVisibility: .visible
        ) {
            Button("导入") {
                coordinator.importVolcengineFromCCSwitch()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只读访问 CC Switch 数据库, 不会修改 CC Switch 的任何数据")
        }
        .confirmationDialog(
            "从 CC Switch 发现 Codex 账号?",
            isPresented: $showsCodexCCImportConfirm,
            titleVisibility: .visible
        ) {
            Button("发现账号") {
                coordinator.importCodexFromCCSwitch()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只读发现账号元数据. 不导入、不保存、不使用 CC Switch 持有的 Codex 登录令牌, 也不会回写 CC Switch")
        }
        .confirmationDialog(
            accountRemovalRequest.map { "移除 \($0.displayName) 账号?" } ?? "移除账号?",
            isPresented: Binding(
                get: { accountRemovalRequest != nil },
                set: { isPresented in
                    if !isPresented {
                        accountRemovalRequest = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("移除账号", role: .destructive) {
                guard let request = accountRemovalRequest else { return }
                accountRemovalRequest = nil
                coordinator.removeAccount(
                    accountID: request.accountID,
                    from: request.provider
                )
            }
            Button("取消", role: .cancel) {
                accountRemovalRequest = nil
            }
        } message: {
            Text("只删除 Bruce 本地保存的该账号凭证, 不会修改 CC Switch、Codex CLI 或第三方服务上的账号")
        }
        .onChange(of: model.settingsErrorMessage) { _, message in
            if let message {
                announce(message)
                withAnimation(motionSuppressed ? nil : .spring(response: 0.35, dampingFraction: 0.75)) {
                    activeToastMessage = message
                }
            } else {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                    activeToastMessage = nil
                }
            }
        }
        .onChange(of: category) { _, _ in
            // Tab 切换自动清除当前页面的瞬时提示，杜绝跨 Tab 污染 (C111)
            if activeToastMessage != nil {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.15)) {
                    activeToastMessage = nil
                    model.setSettingsError(nil)
                }
            }
        }
        .sheet(isPresented: $showsKeychainAccessGuide, onDismiss: {
            // C156: 关闭后复位, 下一次首次引导仍走解释文案.
            keychainGuideShowsStatus = false
        }) {
            keychainAccessGuide
        }
        .onChange(of: model.requestedSettingsCategory) { _, _ in
            consumeRequestedCategory()
        }
        .onAppear {
            consumeRequestedCategory()
            presentKeychainAccessGuideIfNeeded()
            coordinator.refreshLaunchAtLoginStatus()
            if let initialError = model.settingsErrorMessage {
                activeToastMessage = initialError
            }
        }
    }

    private func navigateToEgressIfRequested(_ scroll: ScrollViewProxy) {
        guard coordinator.requestedEgressSettings else { return }
        category = .subscription
        coordinator.requestedEgressSettings = false
        DispatchQueue.main.async {
            withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.25)) {
                scroll.scrollTo("egress-settings", anchor: .center)
                highlightEgressSettings = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                highlightEgressSettings = false
            }
        }
    }

    /// C157: 消费仪表盘空态卡发起的分类深链; 只取一次, 读完清空.
    private func consumeRequestedCategory() {
        guard let requested = model.requestedSettingsCategory else { return }
        category = requested
        model.requestedSettingsCategory = nil
    }

    // MARK: - 面板切换

    @ViewBuilder
    var paneContent: some View {
        switch category {
        case .general: generalPane
        case .agentUsage: agentUsagePane
        case .requestLog: RequestLogView(collectorURL: model.collectorExecutableURL)
        case .modelPricing: modelPricingPane
        case .subscription: subscriptionPane
        case .consent: consentPane
        case .maintenance: maintenancePane
        }
    }

    var modelPricingPane: some View {
        ModelPricingSettingsView()
    }

    // MARK: - Agent 用量面板

    // MARK: - Agent 用量面板 (全景分析与 Token 统计工作台)

    var agentUsagePane: some View {
        AgentUsageWorkbenchView()
    }
}
