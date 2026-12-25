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
    @EnvironmentObject var billingStore: MonthlyBillingStore
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.motionSuppressed) var motionSuppressed

    var onReopenWelcome: () -> Void = {}

    /// 侧边栏选中分类.
    @State var category = SettingsCategory.general
    @State var diagnosticsPreview = ""
    @State var showsDiagnosticsPreview = false
    // 订阅服务配置弹窗编辑草稿与确认层状态 (C278 / C288: 关闭弹窗时整体复位)
    @State var configDrafts: [SubscriptionProviderID: ProviderConfigDraft] = [:]
    @State var configConfirmation: ProviderConfigConfirmation?
    @State var configRenameRequest: AccountRenameRequest?
    /// C288: 「订阅服务」左栏三态单选 (服务详情 / 添加服务 / 出口校验), 统一驱动右侧工作区.
    @State var subscriptionRailSelection: SubscriptionRailSelection = .provider(.claude)
    @State var addServiceSearchQuery = ""
    @State var showsRoutePopover = false
    /// C288: 主视图移除服务/移除账号确认层.
    @State var subscriptionMainConfirmation: ProviderConfigConfirmation?
    // 本次会话新添加的 provider 与新增/编辑账号 sheet 目标
    @State var addedSubscriptionProviders: Set<SubscriptionProviderID> = []
    @State var accountSheetMode: SubscriptionAccountSheetMode?
    // C209: 系统通知授权探针随「额度预警气泡」开关退役一并删除 —— 气泡投递不依赖系统通知权限。
    // 首次启动时引导配置 Bruce 自有 Keychain 访问权限
    @State var showsKeychainAccessGuide = false
    /// C156: 同一面板的两种用途 —— 首次未配置的自动引导 (false) 与主动查看/重新配置 (true).
    @State var keychainGuideShowsStatus = false
    @State var didEvaluateKeychainAccessGuide = false
    // 外部 CLI 来源由独立 sheet 管理, 避免在通用页内堆叠两个开关.
    @State var showsExternalKeychainSourceManager = false
    // 数据管理: 清理确认
    @State var showsClearCacheConfirm = false
    /// 维护页诊断包异步导出进度状态 (C287: 0.5s 显露 + 1s 剩余时间)
    @State var diagnosticExportProgress: DiagnosticExportProgress?
    @State var diagnosticExportSnapshot: ProgressETASnapshot?
    @State var diagnosticExportActive = false
    @State var diagnosticExportETACalculator = ProgressETACalculator()
    @State var diagnosticExportTickTask: Task<Void, Never>?
    /// 通用页 / 订阅页乐观更新行级失败反馈 (C287: 6px 水平轻抖 + 原地重试)
    @State var subscriptionToggleOverrides: [SubscriptionProviderID: Bool] = [:]
    @State var subscriptionToggleFailures: [SubscriptionProviderID: OptimisticRowFailure] = [:]
    @State var subscriptionToggleRetryTargets: [SubscriptionProviderID: Bool] = [:]
    @State var launchAtLoginOptimistic: Bool?
    @State var launchAtLoginFailure: OptimisticRowFailure?
    @State var launchAtLoginRetryTarget: Bool?
    @State var menuBarIconOnlyOptimistic: Bool?
    @State var menuBarIconOnlyFailure: OptimisticRowFailure?
    @State var menuBarIconOnlyRetryTarget: Bool?
    /// 统一悬浮胶囊状态 (C111 / C287: 零抖动、4s倒计时、四语义 tone、Tab切换自动失效)
    @State private var activeToast: FeedbackToastNotification?
    @State var highlightEgressSettings = false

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
                Group {
                    if category == .subscription {
                        VStack(alignment: .leading, spacing: 14) {
                            paneTitle(category.title)
                            subscriptionPane
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else if category == .modelPricing {
                        modelPricingPane
                            .padding(.horizontal, 24)
                            .padding(.vertical, 18)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                paneTitle(category.title)
                                paneContent
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .onAppear { navigateToEgressIfRequested() }
                .onChange(of: coordinator.requestedEgressSettings) { _, _ in
                    navigateToEgressIfRequested()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SettingsDemoTokens.window)
                .overlay(alignment: .top) {
                    // 统一悬浮极客高斯胶囊 (C111 / C287: 绝对 0px 布局抖动，四语义 tone + 4s 环形倒计时)
                    if let toast = activeToast {
                        SettingsFloatingToastView(
                            message: toast.message,
                            tone: SettingsFloatingToastView.ToastTone(toast.tone),
                            onDismiss: {
                                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                                    activeToast = nil
                                    model.clearSettingsToast()
                                }
                            }
                        )
                        .id(toast.id)
                        .padding(.top, 14)
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity
                        ))
                    }
                }
                // C288: 精简「添加账号」/ 完整「配置账号」sheet, 与 body 根 sheet 错开挂载点.
                .sheet(item: $accountSheetMode, onDismiss: {
                    finalizeProviderConfigClose()
                }) { mode in
                    subscriptionAccountSheet(mode)
                }
            }
        }
        .preferredColorScheme(coordinator.appearanceMode.colorScheme)
        .sheet(isPresented: $showsDiagnosticsPreview) {
            diagnosticsPreviewSheet
        }
        .onChange(of: model.settingsToast) { _, toast in
            if let toast {
                announce(toast.message)
                withAnimation(motionSuppressed ? nil : .spring(response: 0.35, dampingFraction: 0.75)) {
                    activeToast = toast
                }
            } else {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.2)) {
                    activeToast = nil
                }
            }
        }
        .onChange(of: category) { _, _ in
            // Tab 切换自动清除当前页面的瞬时提示，杜绝跨 Tab 污染 (C111)
            if activeToast != nil {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.15)) {
                    activeToast = nil
                    model.clearSettingsToast()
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
            if let initialToast = model.settingsToast {
                activeToast = initialToast
            } else if let initialError = model.settingsErrorMessage {
                activeToast = FeedbackToastNotification(message: initialError, tone: .warn)
            }
        }
    }

    private func navigateToEgressIfRequested() {
        guard coordinator.requestedEgressSettings else { return }
        category = .subscription
        subscriptionRailSelection = .egress
        coordinator.requestedEgressSettings = false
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
