import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension SettingsView {
    // MARK: - 订阅额度面板

    /// 订阅 provider 的标签式管理: 顶部 Picker 只列未配置的 provider,
    /// 点击添加后其管理组出现在下方列表 (默认收起为一行).
    /// 读取本机文件和真实网络验证都只由用户点击触发;
    /// 失败经 model.settingsErrorMessage 提示 (fail-closed).
    var subscriptionPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            FluentCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visibleSubscriptionProviders.enumerated()), id: \.element) { index, id in
                        subscriptionProviderRow(id, divided: index > 0)
                    }
                    if visibleSubscriptionProviders.isEmpty {
                        FluentRow("尚未配置任何订阅 Provider", sub: "从下方添加服务")
                    }
                }
                .animation(
                    motionSuppressed ? nil : .spring(response: 0.25, dampingFraction: 0.8),
                    value: visibleSubscriptionProviders
                )
                HStack(spacing: 10) {
                    Text("添加服务")
                        .font(.system(size: 13))
                        .foregroundStyle(SettingsDemoTokens.text)
                    Spacer()
                    // C026: 同一原生 NSPopUpButton 控件, 每个选项前带该 provider 的品牌图形。
                    ProviderPopUpPicker(
                        providers: unconfiguredSubscriptionProviders,
                        placeholder: "选择 Provider",
                        hint: "只列出尚未配置的订阅 Provider",
                        selection: $providerToAdd
                    )
                    .fixedSize()
                    .accessibilityHint("只列出尚未配置的订阅 Provider")
                    Button("添加…") {
                        guard let id = providerToAdd else { return }
                        // Phase 4: 持久化"已添加"状态, 跨会话保持
                        coordinator.addSubscriptionProvider(id)
                        addedSubscriptionProviders.insert(id)
                        pendingNewSubscriptionProvider = id
                        configuringProvider = id
                        providerToAdd = nil
                    }
                    .fluentButton(.primary)
                    .disabled(providerToAdd == nil)
                    .accessibilityHint("将所选 Provider 加入上方列表并打开配置窗口")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .accessibilityElement(children: .contain)
            // T40: Grok Bot 改走在线 OAuth 出站查额, 与其他出站 Provider 一并纳入出口国家保护。
            EgressSettingsCard(
                coordinator: coordinator,
                providers: visibleSubscriptionProviders
            )
                .id("egress-settings")
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.accentColor.opacity(highlightEgressSettings ? 0.7 : 0), lineWidth: 2)
                        .allowsHitTesting(false)
                }
        }
        .onAppear {
            coordinator.refreshOfficialLocalAvailability()
        }
    }

    /// 当前在设置中心向用户展示并允许配置的 Provider 集合（Jev 因官方未开放查额 API 暂作界面屏蔽，底层完整保留）.
    var availableSubscriptionProviders: [SubscriptionProviderID] {
        SubscriptionProviderID.allCases.filter { $0 != .jev }
    }

    /// 已在列表中展示的 provider: 配置中已添加 (持久化) 或本次会话刚添加.
    /// Phase 4: 未手动添加不显示 (与"全部手动添加"决策一致).
    var visibleSubscriptionProviders: [SubscriptionProviderID] {
        let order = model.subscriptionProviderOrder.filter { $0 != .jev }
        let inOrder = Set(order)
        let isVisible = { (id: SubscriptionProviderID) -> Bool in
            guard id != .jev else { return false }
            return (self.model.subscriptionProviders[id] != nil)
                || self.addedSubscriptionProviders.contains(id)
        }
        let ordered = order.filter(isVisible)
        let unordered = availableSubscriptionProviders.filter {
            !inOrder.contains($0) && isVisible($0)
        }
        return ordered + unordered
    }

    /// 尚未进入列表的 provider, 供添加 Picker 选择.
    var unconfiguredSubscriptionProviders: [SubscriptionProviderID] {
        availableSubscriptionProviders.filter {
            !visibleSubscriptionProviders.contains($0)
        }
    }

    /// 单个 provider 行 (design/04 规则 13): 行首由 26pt 品牌徽章起排, 顺序按
    /// `subscriptionProviderOrder` 只读对齐仪表盘 (排序唯一入口在仪表盘订阅卡长按拖拽);
    /// 名称/副标题 + 状态尾件 + 配置按钮 + 启用开关; 点击「配置」弹出独立配置窗口 (sheet).
    func subscriptionProviderRow(
        _ id: SubscriptionProviderID,
        divided: Bool
    ) -> some View {
        HStack(spacing: 10) {
            // 品牌图形徽章 (C026 方案 A): 26pt 品牌色瓷砖 + 白色图形, 与仪表盘同图形语言;
            // 未收录图形的 provider (Jev) 回退首字母。
            ProviderBrandBadge(providerID: id.rawValue, name: id.displayName, size: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(id.displayName)
                    .font(.system(size: 13))
                    .foregroundStyle(SettingsDemoTokens.text)
                Text(subscriptionRowSubtitle(id))
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
            }
            Spacer(minLength: 8)
            // 套餐标签 (C024): 由仪表盘移入设置中心, 与凭证形态/状态同排展示.
            if let plan = model.subscriptionPlan(for: id) {
                SubscriptionPlanTag(text: plan)
            }
            subscriptionStatusTail(id)
            Button("配置") {
                pendingNewSubscriptionProvider = nil
                configuringProvider = id
            }
            .fluentButton()
            .accessibilityHint("打开 \(id.displayName) 的配置窗口")
            subscriptionEnabledToggle(id)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .optimisticRowFeedback(
            failure: subscriptionToggleFailures[id],
            onRetry: {
                let target = subscriptionToggleRetryTargets[id]
                    ?? !(model.subscriptionProviders[id]?.enabled ?? false)
                performOptimisticSubscriptionToggle(id, enabled: target)
            },
            onDismiss: {
                subscriptionToggleFailures.removeValue(forKey: id)
                subscriptionToggleRetryTargets.removeValue(forKey: id)
            }
        )
        .overlay(alignment: .top) {
            if divided {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// demo .r-sub: 凭证形态 + 账号数摘要.
    func subscriptionRowSubtitle(_ id: SubscriptionProviderID) -> String {
        let kind: String
        switch id {
        case .kimi: kind = "Web 令牌"
        case .deepseek, .volcengine, .zhipu, .jev, .cline, .stepfun, .opencodeGo, .ollama: kind = "API Key"
        case .codex: kind = "OAuth 设备码"
        case .claude, .grok: kind = "CLI 登录态"
        case .grokBot: kind = "OAuth 登录"
        }
        let count = model.providerAccountSummaries[id]?.count ?? 0
        return count > 1 ? "\(kind) · \(count) 个账号" : kind
    }

    /// demo .r-tail: 纯文字状态, ok 绿 / warn 黄 / 其他灰.
    func subscriptionStatusTail(_ id: SubscriptionProviderID) -> some View {
        let configured = model.subscriptionCredentialConfigured[id] ?? false
        let status = model.subscriptionProviders[id]?.verificationStatus ?? .none
        let text: String
        let tint: Color
        if !configured {
            text = "未配置"
            tint = SettingsDemoTokens.text3
        } else {
            switch status {
            case .ok:
                text = "已配置"
                tint = SettingsDemoTokens.ok
            case .failed:
                text = "验证失败"
                tint = SettingsDemoTokens.warn
            case .needsRelogin:
                text = "需重新登录"
                tint = SettingsDemoTokens.warn
            case .none:
                text = "已配置"
                tint = SettingsDemoTokens.ok
            }
        }
        return Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(tint)
    }

    /// demo .r-tog: 启用开关 (C287 乐观更新: 立即切换显示, 后台保存失败回滚 + 整行 6px 抖动 + 原地重试).
    func subscriptionEnabledToggle(_ id: SubscriptionProviderID) -> some View {
        let configured = model.subscriptionCredentialConfigured[id] ?? false
        let binding = Binding<Bool>(
            get: {
                subscriptionToggleOverrides[id]
                    ?? (model.subscriptionProviders[id]?.enabled ?? false)
            },
            set: { enabled in
                performOptimisticSubscriptionToggle(id, enabled: enabled)
            }
        )
        return Toggle("", isOn: binding)
            .labelsHidden()
            .controlSize(.small)
            .disabled(!configured)
            .accessibilityLabel("\(id.displayName) 启用开关")
    }

    private func performOptimisticSubscriptionToggle(
        _ id: SubscriptionProviderID,
        enabled: Bool
    ) {
        subscriptionToggleOverrides[id] = enabled
        subscriptionToggleFailures.removeValue(forKey: id)
        Task { @MainActor in
            await Task.yield()
            let result = coordinator.setSubscriptionProviderEnabledResult(
                id,
                enabled,
                postErrorToModel: false
            )
            subscriptionToggleOverrides.removeValue(forKey: id)
            switch result {
            case .success:
                subscriptionToggleRetryTargets.removeValue(forKey: id)
                subscriptionToggleFailures.removeValue(forKey: id)
            case .failure(let error):
                let nextGen = (subscriptionToggleFailures[id]?.shakeGeneration ?? 0) + 1
                subscriptionToggleRetryTargets[id] = enabled
                subscriptionToggleFailures[id] = OptimisticRowFailure(
                    reason: error.reason,
                    shakeGeneration: nextGen
                )
            }
        }
    }

    // MARK: - 统一配置弹窗 (C278)

    /// 三类内容壳: API Key / 本机 CLI / OAuth 登录.
    func providerConfigKind(_ id: SubscriptionProviderID) -> ProviderConfigKind {
        switch id {
        case .kimi, .deepseek, .volcengine, .zhipu, .stepfun, .jev, .cline, .opencodeGo, .ollama:
            return .apiKey
        case .claude, .grok:
            return .localCLI
        case .codex, .grokBot:
            return .oauthLogin
        }
    }

    /// 统一配置弹窗: 共用标题 / 状态横幅 / 账号区 / 确认层 / 页脚.
    func providerConfigSheet(_ id: SubscriptionProviderID) -> some View {
        let draft = draftBinding(for: id)
        let kind = providerConfigKind(id)
        return ProviderConfigSheet(
            id: id,
            kind: kind,
            draft: draft,
            confirmation: $configConfirmation,
            renameRequest: $configRenameRequest,
            showsSave: kind != .oauthLogin,
            canSave: canSaveProviderConfig(id),
            onSave: { completion in
                saveProviderConfig(id, completion: completion)
            },
            onReverify: {
                coordinator.reverify(id)
            },
            onRemoveService: { completion in
                coordinator.removeSubscriptionProvider(id, completion: completion)
            },
            onRemoveAccount: { accountID, completion in
                coordinator.removeAccount(
                    accountID: accountID,
                    from: id,
                    completion: completion
                )
            },
            onImportVolcengine: { completion in
                coordinator.importVolcengineFromCCSwitch(completion: completion)
            },
            onDiscoverCodex: {
                coordinator.importCodexFromCCSwitch()
            },
            onClose: {
                configuringProvider = nil
            },
            content: {
                providerConfigContent(id, draft: draft)
            }
        )
    }

    /// Provider 专属内容 (字段/引导/附加区), 由统一配置壳包裹.
    @ViewBuilder
    func providerConfigContent(
        _ id: SubscriptionProviderID,
        draft: Binding<ProviderConfigDraft>
    ) -> some View {
        switch id {
        case .kimi:
            ProviderAPIKeyFormContent(
                id: .kimi,
                fields: apiKeyFields(for: .kimi),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 kimi.com/code 申请 Kimi For Coding API key",
                    linkTitle: nil,
                    linkURL: nil
                ),
                footnote: nil,
                extra: .none
            )
        case .deepseek:
            ProviderAPIKeyFormContent(
                id: .deepseek,
                fields: apiKeyFields(for: .deepseek),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 DeepSeek 平台获取 API key",
                    linkTitle: nil,
                    linkURL: nil
                ),
                footnote: nil,
                extra: .none
            )
        case .volcengine:
            ProviderAPIKeyFormContent(
                id: .volcengine,
                fields: apiKeyFields(for: .volcengine),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在火山引擎控制台获取 Access Key 与 Secret Key",
                    linkTitle: nil,
                    linkURL: nil
                ),
                footnote: "此处仅做本地格式校验, 完整额度试查由 Collector 运行时承担",
                extra: .ccSwitchImport {
                    configConfirmation = .importVolcengineFromCCSwitch
                }
            )
        case .zhipu:
            ProviderAPIKeyFormContent(
                id: .zhipu,
                fields: apiKeyFields(for: .zhipu),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 Z.ai（BigModel）控制台获取 API key",
                    linkTitle: nil,
                    linkURL: nil
                ),
                footnote: "此处仅做本地格式校验, 完整额度试查由 Collector 运行时承担",
                extra: .sitePicker(draft.zhipuSiteIsCN)
            )
        case .stepfun:
            ProviderAPIKeyFormContent(
                id: .stepfun,
                fields: apiKeyFields(for: .stepfun),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 StepFun 开放平台获取官方 API Key",
                    linkTitle: "打开 StepFun 控制台",
                    linkURL: URL(string: "https://platform.stepfun.com")
                ),
                footnote: "Step Plan 套餐用量通过官方 API Key 在线查询; 仅支持国内站",
                extra: .none
            )
        case .jev:
            ProviderAPIKeyFormContent(
                id: .jev,
                fields: apiKeyFields(for: .jev),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 TypeSafe 控制台获取 Jev API Key 与充值余额",
                    linkTitle: "打开 TypeSafe 控制台",
                    linkURL: URL(string: "https://console.typesafe.ai/keys")
                ),
                footnote: "由于 TypeSafe 暂未开放余额查询接口, 填写充值余额可在看板统一展示余额胶囊",
                extra: .none
            )
        case .cline:
            ProviderAPIKeyFormContent(
                id: .cline,
                fields: apiKeyFields(for: .cline),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 Cline 控制台 Settings > API Keys 创建 API Key",
                    linkTitle: "打开 Cline 控制台",
                    linkURL: URL(string: "https://app.cline.bot")
                ),
                footnote: "ClinePass 三窗口额度 (5h / 7d / 30d) 由采集端读取账户计划与逐单台账自动计算",
                extra: .none
            )
        case .opencodeGo:
            ProviderAPIKeyFormContent(
                id: .opencodeGo,
                fields: apiKeyFields(for: .opencodeGo),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 OpenCode Console 获取 API Key",
                    linkTitle: "打开 OpenCode Console",
                    linkURL: URL(string: "https://opencode.ai/console")
                ),
                footnote: "Workspace ID 仅多工作区账号需要; 留空时由服务端按 Key 推断",
                extra: .none
            )
        case .ollama:
            ProviderAPIKeyFormContent(
                id: .ollama,
                fields: apiKeyFields(for: .ollama),
                draft: draft,
                guide: ProviderCredentialGuide(
                    summary: "在 Ollama 控制台创建 API Key",
                    linkTitle: "打开 Ollama 控制台",
                    linkURL: URL(string: "https://ollama.com/settings/keys")
                ),
                footnote: "API Key 不过期; 套餐额度与充值余额通过 Ollama 云端接口在线查询",
                extra: .none
            )
        case .claude:
            ClaudeProviderSettingsSection(
                claudePasteText: draft.pasteText,
                claudeEditing: draft.editing
            )
        case .grok:
            GrokProviderSettingsSection(
                grokPasteText: draft.pasteText,
                grokEditing: draft.editing
            )
        case .codex:
            CodexProviderSettingsSection(
                onRequestCCSwitchDiscovery: {
                    configConfirmation = .discoverCodexFromCCSwitch
                }
            )
        case .grokBot:
            GrokBotProviderSettingsSection()
        }
    }

    func apiKeyFields(for id: SubscriptionProviderID) -> [APIKeyFieldDescriptor] {
        switch id {
        case .kimi:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "sk-•••••••••••••••• (输入后不回显)",
                accessibilityLabel: "Kimi For Coding API key"
            )]
        case .deepseek:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "sk-•••••••••••••••• (输入后不回显)",
                accessibilityLabel: "DeepSeek API key"
            )]
        case .volcengine:
            return [
                APIKeyFieldDescriptor(
                    id: "accessKey", label: "Access Key",
                    placeholder: "AK•••••••• (输入后不回显)",
                    accessibilityLabel: "火山引擎 Access Key"
                ),
                APIKeyFieldDescriptor(
                    id: "secretKey", label: "Secret Key",
                    placeholder: "SK•••••••• (输入后不回显)",
                    accessibilityLabel: "火山引擎 Secret Key"
                ),
            ]
        case .zhipu:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "•••••••• (输入后不回显)",
                accessibilityLabel: "Z.ai API key"
            )]
        case .stepfun:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "•••••••• (输入后不回显)",
                accessibilityLabel: "StepFun API Key"
            )]
        case .jev:
            return [
                APIKeyFieldDescriptor(
                    id: "apiKey", label: "API Key",
                    placeholder: "•••••••• (输入后不回显)",
                    accessibilityLabel: "TypeSafe Jev API Key"
                ),
                APIKeyFieldDescriptor(
                    id: "balance", label: "账户余额 (USD，选填)",
                    placeholder: "输入在控制台充值的当前余额 (如 10.00)",
                    accessibilityLabel: "TypeSafe Jev 账户余额",
                    isOptional: true
                ),
            ]
        case .cline:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "•••••••• (输入后不回显)",
                accessibilityLabel: "Cline API Key"
            )]
        case .opencodeGo:
            return [
                APIKeyFieldDescriptor(
                    id: "apiKey", label: "API Key",
                    placeholder: "oc_sk-•••••••• (输入后不回显)",
                    accessibilityLabel: "OpenCode Console API Key"
                ),
                APIKeyFieldDescriptor(
                    id: "workspaceId", label: "Workspace ID (选填)",
                    placeholder: "wrk_... (多工作区账号填写, 留空按 Key 推断)",
                    accessibilityLabel: "OpenCode Workspace ID",
                    isOptional: true
                ),
            ]
        case .ollama:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "•••••••• (输入后不回显)",
                accessibilityLabel: "Ollama API Key"
            )]
        case .claude, .grok, .codex, .grokBot:
            return []
        }
    }

    func canSaveProviderConfig(_ id: SubscriptionProviderID) -> Bool {
        let draft = configDrafts[id] ?? ProviderConfigDraft()
        switch providerConfigKind(id) {
        case .apiKey:
            return apiKeyFields(for: id).allSatisfy { field in
                if field.isOptional { return true }
                return !(draft.values[field.id] ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        case .localCLI:
            return !draft.pasteText
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .oauthLogin:
            return false
        }
    }

    func saveProviderConfig(
        _ id: SubscriptionProviderID,
        completion: @escaping (Bool) -> Void
    ) {
        let draft = configDrafts[id] ?? ProviderConfigDraft()
        let values = draft.values
        switch id {
        case .kimi:
            coordinator.saveAndVerifyKimi(apiKey: values["apiKey"] ?? "", completion: completion)
        case .deepseek:
            coordinator.saveAndVerifyDeepSeek(apiKey: values["apiKey"] ?? "", completion: completion)
        case .volcengine:
            coordinator.saveAndVerifyVolcengine(
                accessKey: values["accessKey"] ?? "",
                secretKey: values["secretKey"] ?? "",
                completion: completion
            )
        case .zhipu:
            coordinator.saveAndVerifyZhipu(
                apiKey: values["apiKey"] ?? "",
                baseURL: draft.zhipuSiteIsCN
                    ? "https://open.bigmodel.cn/api/paas/v4"
                    : "https://api.z.ai/api/paas/v4",
                completion: completion
            )
        case .stepfun:
            coordinator.saveAndVerifyStepFun(
                apiKey: values["apiKey"] ?? "",
                completion: completion
            )
        case .jev:
            let balanceText = (values["balance"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyJev(
                apiKey: values["apiKey"] ?? "",
                balance: Double(balanceText),
                completion: completion
            )
        case .cline:
            coordinator.saveAndVerifyCline(apiKey: values["apiKey"] ?? "", completion: completion)
        case .opencodeGo:
            coordinator.saveAndVerifyOpenCodeGo(
                apiKey: (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                workspaceId: (values["workspaceId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                completion: completion
            )
        case .ollama:
            coordinator.saveAndVerifyOllama(
                apiKey: values["apiKey"] ?? "",
                completion: completion
            )
        case .claude:
            coordinator.importClaudeFromPaste(draft.pasteText, completion: completion)
        case .grok:
            coordinator.importGrokFromPaste(draft.pasteText, completion: completion)
        case .codex, .grokBot:
            completion(false)
        }
    }

    func draftBinding(for id: SubscriptionProviderID) -> Binding<ProviderConfigDraft> {
        Binding(
            get: { configDrafts[id] ?? ProviderConfigDraft() },
            set: { newValue in
                var copy = configDrafts
                copy[id] = newValue
                configDrafts = copy
            }
        )
    }

    /// 配置窗关闭后的统一收尾: 复位草稿/确认层, 并对未保存凭据的新添加项回滚空条目.
    func finalizeProviderConfigClose() {
        configDrafts.removeAll()
        configConfirmation = nil
        configRenameRequest = nil
        if let pending = pendingNewSubscriptionProvider {
            _ = coordinator.rollbackAddedSubscriptionProviderIfUnconfigured(pending)
            pendingNewSubscriptionProvider = nil
        }
    }

    /// 订阅套餐标签 (C024): 套餐名从仪表盘移入设置中心后的小型描边标签.
    struct SubscriptionPlanTag: View {
        let text: String

        var body: some View {
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(SettingsDemoTokens.text2)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SettingsDemoTokens.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(SettingsDemoTokens.separator, lineWidth: 0.5)
                )
                .accessibilityLabel("订阅套餐 \(text)")
        }
    }
}
