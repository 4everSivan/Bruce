import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - ProviderConfigDraft

/// 单个 Provider 配置弹窗的编辑草稿: 关闭弹窗时整体复位 (C278 / C288).
struct ProviderConfigDraft {
    var values: [String: String] = [:]
    var pasteText: String = ""
    var editing: Bool = false
    var zhipuSiteIsCN: Bool = true
    var accountLabel: String = ""

    var hasInput: Bool {
        if values.values.contains(where: {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            return true
        }
        if !accountLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return !pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - ProviderConfigConfirmation

/// 订阅服务页与弹窗内的统一模态确认请求 (C278 / C288).
enum ProviderConfigConfirmation: Identifiable {
    case removeService(SubscriptionProviderID)
    case removeAccount(provider: SubscriptionProviderID, accountID: String, displayName: String)
    case importVolcengineFromCCSwitch
    case discoverCodexFromCCSwitch

    var id: String {
        switch self {
        case .removeService(let provider):
            return "remove-service:\(provider.rawValue)"
        case .removeAccount(let provider, let accountID, _):
            return "remove-account:\(provider.rawValue):\(accountID)"
        case .importVolcengineFromCCSwitch:
            return "import-volcengine-ccswitch"
        case .discoverCodexFromCCSwitch:
            return "discover-codex-ccswitch"
        }
    }

    var title: String {
        switch self {
        case .removeService(let provider):
            return "移除 \(provider.displayName) 服务？"
        case .removeAccount(_, _, let displayName):
            return "移除「\(displayName)」？"
        case .importVolcengineFromCCSwitch:
            return "从 CC Switch 导入火山引擎凭证？"
        case .discoverCodexFromCCSwitch:
            return "从 CC Switch 发现 Codex 账号？"
        }
    }

    var message: String {
        switch self {
        case .removeService:
            return "将删除该服务的全部账号凭证并停止查询；重新添加需再次配置。"
        case .removeAccount:
            return "仅删除 Bruce 本地保存的该账号凭证，不会修改 CC Switch、CLI 或第三方服务上的账号。"
        case .importVolcengineFromCCSwitch:
            return "只读访问 CC Switch 数据库，不会修改 CC Switch 的任何数据。"
        case .discoverCodexFromCCSwitch:
            return "只读发现账号元数据，不导入登录令牌，也不回写 CC Switch。"
        }
    }

    var confirmTitle: String {
        switch self {
        case .removeService:
            return "移除服务"
        case .removeAccount:
            return "移除账号"
        case .importVolcengineFromCCSwitch:
            return "导入"
        case .discoverCodexFromCCSwitch:
            return "发现账号"
        }
    }

    var destructive: Bool {
        switch self {
        case .removeService, .removeAccount:
            return true
        case .importVolcengineFromCCSwitch, .discoverCodexFromCCSwitch:
            return false
        }
    }
}

// MARK: - ProviderConfigAccountItem & Kind

struct ProviderConfigAccountItem: Identifiable {
    let accountID: String
    let displayName: String
    let authorizationState: ProviderAccountAuthorizationState
    let storageBlocked: Bool
    /// true 表示 Claude / Grok 零配置本机 CLI 自动跟随产生的只读虚拟行（无持久账号记录）.
    var isVirtualLocalCLI: Bool = false

    var id: String { accountID }
    var needsReauthorization: Bool { authorizationState == .needsReauthorization }
}

enum ProviderConfigKind {
    case apiKey
    case localCLI
    case oauthLogin
}

// MARK: - 共用订阅配置目录 (设置中心与首次启动欢迎向导同源)

/// 订阅服务商配置表单元数据、校验与保存分发单点入口 (T61 抽离, 避免设置页与欢迎页双写).
enum SubscriptionProviderConfigCatalog {
    static func kind(for id: SubscriptionProviderID) -> ProviderConfigKind {
        switch id {
        case .kimi, .deepseek, .volcengine, .zhipu, .stepfun, .jev, .cline, .opencodeGo, .ollama:
            return .apiKey
        case .claude, .grok:
            return .localCLI
        case .codex, .grokBot, .googleOne:
            return .oauthLogin
        }
    }

    static func consoleLink(for id: SubscriptionProviderID) -> (title: String, url: URL)? {
        switch id {
        case .stepfun:
            return URL(string: "https://platform.stepfun.com").map { ("打开 StepFun 控制台", $0) }
        case .cline:
            return URL(string: "https://app.cline.bot").map { ("打开 Cline 控制台", $0) }
        case .opencodeGo:
            return URL(string: "https://opencode.ai/console").map { ("打开 OpenCode Console", $0) }
        case .ollama:
            return URL(string: "https://ollama.com/settings/keys").map { ("打开 Ollama 控制台", $0) }
        case .jev:
            return URL(string: "https://console.typesafe.ai/keys").map { ("打开 TypeSafe 控制台", $0) }
        default:
            return nil
        }
    }

    static func apiKeyFields(for id: SubscriptionProviderID) -> [APIKeyFieldDescriptor] {
        switch id {
        case .kimi:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Kimi API Key",
                accessibilityLabel: "Kimi For Coding API key"
            )]
        case .deepseek:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 DeepSeek API Key",
                accessibilityLabel: "DeepSeek API key"
            )]
        case .volcengine:
            return [
                APIKeyFieldDescriptor(
                    id: "accessKey", label: "Access Key",
                    placeholder: "Access Key",
                    accessibilityLabel: "火山引擎 Access Key"
                ),
                APIKeyFieldDescriptor(
                    id: "secretKey", label: "Secret Key",
                    placeholder: "Secret Key",
                    accessibilityLabel: "火山引擎 Secret Key"
                ),
            ]
        case .zhipu:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Z.ai API Key",
                accessibilityLabel: "Z.ai API key"
            )]
        case .stepfun:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 StepFun API Key",
                accessibilityLabel: "StepFun API Key"
            )]
        case .jev:
            return [
                APIKeyFieldDescriptor(
                    id: "apiKey", label: "API Key",
                    placeholder: "输入 Jev API Key",
                    accessibilityLabel: "TypeSafe Jev API Key"
                ),
                APIKeyFieldDescriptor(
                    id: "balance", label: "账户余额 (USD)",
                    placeholder: "选填（如 10.00）",
                    accessibilityLabel: "TypeSafe Jev 账户余额",
                    isOptional: true
                ),
            ]
        case .cline:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Cline API Key",
                accessibilityLabel: "Cline API Key"
            )]
        case .opencodeGo:
            return [
                APIKeyFieldDescriptor(
                    id: "apiKey", label: "API Key",
                    placeholder: "oc_sk_...",
                    accessibilityLabel: "OpenCode Console API Key"
                ),
                APIKeyFieldDescriptor(
                    id: "workspaceId", label: "Workspace ID",
                    placeholder: "wrk_...（选填）",
                    accessibilityLabel: "OpenCode Workspace ID",
                    isOptional: true
                ),
            ]
        case .ollama:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Ollama API Key",
                accessibilityLabel: "Ollama API Key"
            )]
        case .claude, .grok, .codex, .grokBot, .googleOne:
            return []
        }
    }

    static func canSave(_ id: SubscriptionProviderID, draft: ProviderConfigDraft) -> Bool {
        switch kind(for: id) {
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

    @MainActor
    static func save(
        _ id: SubscriptionProviderID,
        draft: ProviderConfigDraft,
        coordinator: OnboardingCoordinator,
        completion: @escaping (Bool) -> Void
    ) {
        let values = draft.values
        let customLabel = draft.accountLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        let finishWithLabel: (String?) -> ((Bool) -> Void) = { derivedAccountID in
            { success in
                if success, let derivedAccountID, !customLabel.isEmpty {
                    coordinator.applyCustomLabelForNewAccount(
                        provider: id,
                        accountID: derivedAccountID,
                        label: customLabel
                    )
                }
                completion(success)
            }
        }

        switch id {
        case .kimi:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyKimi(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.kimiAccountID(apiKey: key))
            )
        case .deepseek:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyDeepSeek(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.deepseekAccountID(apiKey: key))
            )
        case .volcengine:
            let ak = (values["accessKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyVolcengine(
                accessKey: ak,
                secretKey: values["secretKey"] ?? "",
                completion: finishWithLabel(ProviderAccountIDGenerator.volcengineAccountID(accessKey: ak))
            )
        case .zhipu:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyZhipu(
                apiKey: key,
                baseURL: draft.zhipuSiteIsCN
                    ? "https://open.bigmodel.cn/api/paas/v4"
                    : "https://api.z.ai/api/paas/v4",
                completion: finishWithLabel(ProviderAccountIDGenerator.zhipuAccountID(apiKey: key))
            )
        case .stepfun:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyStepFun(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.stepfunAccountID(apiKey: key))
            )
        case .jev:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let balanceText = (values["balance"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyJev(
                apiKey: key,
                balance: Double(balanceText),
                completion: finishWithLabel(ProviderAccountIDGenerator.jevAccountID(apiKey: key))
            )
        case .cline:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyCline(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.clineAccountID(apiKey: key))
            )
        case .opencodeGo:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyOpenCodeGo(
                apiKey: key,
                workspaceId: (values["workspaceId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                completion: finishWithLabel(ProviderAccountIDGenerator.opencodeGoAccountID(apiKey: key))
            )
        case .ollama:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyOllama(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.ollamaAccountID(apiKey: key))
            )
        case .claude:
            coordinator.importClaudeFromPaste(draft.pasteText, completion: completion)
        case .grok:
            coordinator.importGrokFromPaste(draft.pasteText, completion: completion)
        case .codex, .grokBot, .googleOne:
            completion(false)
        }
    }
}

// MARK: - C288 精简「添加账号」/ 完整「配置账号」弹窗模式

enum SubscriptionAccountSheetMode: Identifiable, Equatable {
    case addAccount(SubscriptionProviderID)
    case editAccount(provider: SubscriptionProviderID, accountID: String, displayName: String)

    var id: String {
        switch self {
        case .addAccount(let provider):
            return "add:\(provider.rawValue)"
        case .editAccount(let provider, let accountID, _):
            return "edit:\(provider.rawValue):\(accountID)"
        }
    }

    var provider: SubscriptionProviderID {
        switch self {
        case .addAccount(let p): return p
        case .editAccount(let p, _, _): return p
        }
    }
}

// MARK: - 统一精简「添加账号」弹窗 (C288)

/// 去除重复的服务状态横幅、已配置账号列表与服务级移除/重验页脚，
/// 专注当前 Provider 的新增账号凭据录入（API Key / 本机 CLI / OAuth 登录）.
struct AddSubscriptionAccountSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    let id: SubscriptionProviderID
    let kind: ProviderConfigKind
    @Binding var draft: ProviderConfigDraft
    @Binding var confirmation: ProviderConfigConfirmation?
    let fields: [APIKeyFieldDescriptor]
    let consoleLinkTitle: String?
    let consoleLinkURL: URL?
    let canSave: Bool
    let onSave: (@escaping (Bool) -> Void) -> Void
    let onImportVolcengine: (@escaping (Bool) -> Void) -> Void
    let onDiscoverCodex: () -> Void
    let onClose: () -> Void

    private var busy: Bool {
        model.busySubscriptionProviders.contains(id)
    }

    var body: some View {
        if id == .googleOne {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 10) {
                    GoogleOneLoginFields(onImported: onClose)
                    SubscriptionInlineErrorView(provider: id)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .frame(width: 400)
            .fixedSize(horizontal: false, vertical: true)
            .background(SettingsDemoTokens.window)
            .onExitCommand(perform: onClose)
        } else {
            standardSheet
        }
    }

    private var standardSheet: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                header
                SettingsDemoTokens.separator.frame(height: 1)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch kind {
                        case .apiKey:
                            apiKeyForm
                        case .localCLI:
                            localCLIForm
                        case .oauthLogin:
                            oauthForm
                        }
                        SubscriptionInlineErrorView(provider: id)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 15)
                }

                SettingsDemoTokens.separator.frame(height: 1)
                footer
            }
            .frame(width: 450)
            .frame(minHeight: 260, maxHeight: 460)
            .background(SettingsDemoTokens.surface)

            if let confirmation {
                SubscriptionConfirmationOverlay(
                    request: confirmation,
                    busy: busy,
                    onCancel: { self.confirmation = nil },
                    onConfirm: { performConfirmation(confirmation) }
                )
            }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            ProviderBrandBadge(providerID: id.rawValue, name: id.displayName, size: 20)
                .accessibilityHidden(true)
            Text("添加 \(id.displayName) 账号")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)
            Spacer()
            FluentGhostIconButton(systemName: "xmark", iconSize: 11, helpText: "关闭") {
                onClose()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    // MARK: API Key 精简表单

    @ViewBuilder
    private var apiKeyForm: some View {
        ForEach(fields) { field in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(field.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    if field.id == "apiKey", let linkTitle = consoleLinkTitle, let linkURL = consoleLinkURL {
                        Link("\(linkTitle) ↗", destination: linkURL)
                            .font(.system(size: 11))
                    }
                }
                if field.id == "workspaceId" || field.id == "balance" {
                    TextField(field.placeholder, text: fieldBinding(for: field.id))
                        .textFieldStyle(.roundedBorder)
                        .disabled(busy)
                        .accessibilityLabel(field.accessibilityLabel)
                } else {
                    SecureField(field.placeholder, text: fieldBinding(for: field.id))
                        .textFieldStyle(.roundedBorder)
                        .disabled(busy)
                        .accessibilityLabel(field.accessibilityLabel)
                }
            }
        }

        if id == .zhipu {
            VStack(alignment: .leading, spacing: 5) {
                Text("站点")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2)
                Picker("站点", selection: $draft.zhipuSiteIsCN) {
                    Text("国内站 (open.bigmodel.cn)").tag(true)
                    Text("国外站 (api.z.ai)").tag(false)
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .disabled(busy)
            }
        }

        VStack(alignment: .leading, spacing: 5) {
            Text("账号名称")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text2)
            TextField("例如：主账号（选填）", text: $draft.accountLabel)
                .textFieldStyle(.roundedBorder)
                .disabled(busy)
                .accessibilityLabel("账号名称（选填）")
        }
    }

    // MARK: 本机 CLI 精简表单 (Claude / Grok)

    private var localCLIForm: some View {
        let available = id == .claude ? model.claudeLocalAvailable : model.grokLocalAvailable
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                FluentStatusDot(level: available ? .ok : .off)
                Text(available ? "本机 \(id.displayName) CLI 已就绪" : "未检测到本机 \(id.displayName) CLI 登录态")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                Button("重新检测") {
                    coordinator.refreshOfficialLocalAvailability()
                }
                .fluentButton(.plain)
                .disabled(busy)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(SettingsDemoTokens.window)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )

            Button("从本机导入") {
                if id == .claude {
                    coordinator.importClaudeFromLocal { success in
                        if success { onClose() }
                    }
                } else {
                    coordinator.importGrokFromLocal { success in
                        if success { onClose() }
                    }
                }
            }
            .fluentButton(.primary)
            .disabled(busy)

            DisclosureGroup(isExpanded: $draft.editing) {
                TextEditor(text: $draft.pasteText)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(minHeight: 58, maxHeight: 88)
                    .padding(4)
                    .background(SettingsDemoTokens.window)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                    )
                    .disabled(busy)
                    .padding(.top, 4)
            } label: {
                Text("粘贴凭证")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
            }
        }
    }

    // MARK: OAuth 登录精简表单 (Codex / Grok Bot)

    @ViewBuilder
    private var oauthForm: some View {
        if id == .codex {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button("设备码登录") {
                        coordinator.loginCodexNewAccount()
                    }
                    .fluentButton(.primary)
                    .disabled(busy)

                    if coordinator.codexCLIAuthFileExists() {
                        Button("导入本机 CLI") {
                            coordinator.importCodexFromLocalCLI { ok in
                                if ok { onClose() }
                            }
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    }

                    if coordinator.codexCCAccountsFileExists() {
                        Button("导入 CC Switch") {
                            confirmation = .discoverCodexFromCCSwitch
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    }
                }

                if let login = coordinator.codexDeviceLogin {
                    CodexDeviceLoginProgressBox(
                        login: login,
                        onOpenPage: { coordinator.reopenCodexLoginPage() },
                        onCancel: { coordinator.cancelCodexLogin() }
                    )
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Button("浏览器登录") {
                    coordinator.loginGrokBotNewAccount()
                }
                .fluentButton(.primary)
                .disabled(busy)

                if let login = coordinator.grokBotLogin {
                    GrokBotLoginProgressBox(
                        login: login,
                        onOpenPage: { coordinator.reopenGrokBotLoginPage() },
                        onCancel: { coordinator.cancelGrokBotLogin() }
                    )
                }
            }
        }
    }

    // MARK: 页脚

    private var footer: some View {
        HStack(spacing: 8) {
            if id == .volcengine && coordinator.ccSwitchDatabaseExists() {
                Button("从 CC Switch 导入") {
                    confirmation = .importVolcengineFromCCSwitch
                }
                .fluentButton(.plain)
                .disabled(busy)
            }

            Spacer()

            if busy {
                ProgressView().controlSize(.small)
            }

            Button(draft.hasInput ? "取消" : "关闭") {
                onClose()
            }
            .fluentButton(.plain)
            .keyboardShortcut(.cancelAction)

            if kind == .apiKey || (kind == .localCLI && draft.editing) {
                Button("保存并校验") {
                    onSave { success in
                        if success { onClose() }
                    }
                }
                .fluentButton(.primary)
                .disabled(busy || !canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func fieldBinding(for key: String) -> Binding<String> {
        Binding(
            get: { draft.values[key] ?? "" },
            set: { draft.values[key] = $0 }
        )
    }

    private func performConfirmation(_ request: ProviderConfigConfirmation) {
        switch request {
        case .importVolcengineFromCCSwitch:
            onImportVolcengine { success in
                confirmation = nil
                if success { onClose() }
            }
        case .discoverCodexFromCCSwitch:
            confirmation = nil
            onDiscoverCodex()
        case .removeService, .removeAccount:
            confirmation = nil
        }
    }
}

// MARK: - C288 完整「配置账号」编辑弹窗 (已配置账号点击 ✎ 直达)

/// 展示已配置账号的脱敏凭据摘要（绝不回显明文密钥）、站点、Workspace ID、CLI 来源或 OAuth 授权详情，
/// 并支持原地改名、留空保持原密钥、输入替换新密钥、单账号校验与页内重新授权。
struct EditSubscriptionAccountSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    let provider: SubscriptionProviderID
    let accountID: String
    let initialDisplayName: String
    let kind: ProviderConfigKind
    let accountState: ProviderAccountAuthorizationState
    let planTag: String?
    let onClose: () -> Void

    @State private var preview = AccountCredentialPreview()
    @State private var label: String = ""
    @State private var newAPIKey: String = ""
    @State private var newSecretKey: String = ""
    @State private var workspaceId: String = ""
    @State private var zhipuSiteIsCN: Bool = true
    @State private var cliPasteOpen: Bool = false
    @State private var cliPaste: String = ""

    private var busy: Bool {
        model.busySubscriptionProviders.contains(provider)
    }

    private var currentAccountState: ProviderAccountAuthorizationState {
        guard provider == .googleOne else { return accountState }
        return model.providerAccountSummaries[provider]?.first { $0.accountID == accountID }?.authorizationState
            ?? accountState
    }

    private var isWarn: Bool {
        currentAccountState != .connected
    }

    private var statusBannerText: String {
        let stateLabel: String
        switch currentAccountState {
        case .connected:
            stateLabel = provider == .zhipu ? (zhipuSiteIsCN ? "国内站 · 已连接" : "国外站 · 已连接") : "已连接"
        case .needsReauthorization:
            stateLabel = "需重新授权"
        case .revoked:
            stateLabel = "已撤销"
        }
        if let updated = preview.updatedAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 HH:mm"
            return "\(stateLabel) · \(formatter.string(from: updated))"
        }
        return stateLabel
    }

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ProviderBrandBadge(providerID: provider.rawValue, name: provider.displayName, size: 20)
                    .accessibilityHidden(true)
                Text("配置 \(provider.displayName) 账号")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                FluentGhostIconButton(systemName: "xmark", iconSize: 11, helpText: "关闭") {
                    onClose()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)

            SettingsDemoTokens.separator.frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    statusBanner

                    VStack(alignment: .leading, spacing: 5) {
                        Text("账号名称")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text2)
                        TextField("账号名称", text: $label)
                            .textFieldStyle(.roundedBorder)
                            .disabled(busy)
                    }

                    switch kind {
                    case .apiKey:
                        apiKeyEditFields
                    case .localCLI:
                        localCLIEditFields
                    case .oauthLogin:
                        oauthEditFields
                    }

                    SubscriptionInlineErrorView(provider: provider)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
            }

            SettingsDemoTokens.separator.frame(height: 1)

            HStack(spacing: 8) {
                Button("校验此账号") {
                    coordinator.verifyAccount(accountID: accountID, from: provider)
                }
                .fluentButton(.plain)
                .disabled(busy)

                Spacer()

                if busy {
                    ProgressView().controlSize(.small)
                }

                Button("取消") {
                    onClose()
                }
                .fluentButton(.plain)
                .keyboardShortcut(.cancelAction)

                Button("保存更改") {
                    saveEdits()
                }
                .fluentButton(.primary)
                .disabled(busy || !canSave)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 450)
        .frame(minHeight: 300, maxHeight: 500)
        .background(SettingsDemoTokens.surface)
        .onAppear {
            loadExistingConfiguration()
        }
    }

    private var statusBanner: some View {
        let tint = isWarn ? SettingsDemoTokens.warn : SettingsDemoTokens.ok
        return HStack(spacing: 8) {
            FluentStatusDot(level: isWarn ? .warn : .ok)
            Text(statusBannerText)
                .font(.system(size: 11.5))
                .foregroundStyle(tint)
                .lineLimit(1)
            Spacer()
            if let planTag, !planTag.isEmpty {
                SettingsView.SubscriptionPlanTag(text: planTag)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.11))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var apiKeyEditFields: some View {
        if provider == .volcengine {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Access Key")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    if let maskedAK = preview.maskedAccessKey {
                        Text(maskedAK)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                }
                SecureField("留空保持不变，输入即替换", text: $newAPIKey)
                    .textFieldStyle(.roundedBorder)
                    .disabled(busy)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Secret Key")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    if preview.hasSecretKey {
                        Text("已保存")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                }
                SecureField("留空保持不变，输入即替换", text: $newSecretKey)
                    .textFieldStyle(.roundedBorder)
                    .disabled(busy)
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("API Key")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    if let masked = preview.maskedAPIKey {
                        Text(masked)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                }
                SecureField("留空保持不变，输入新密钥以替换", text: $newAPIKey)
                    .textFieldStyle(.roundedBorder)
                    .disabled(busy)
            }
        }

        if provider == .opencodeGo {
            VStack(alignment: .leading, spacing: 5) {
                Text("Workspace ID")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2)
                TextField("wrk_...（选填）", text: $workspaceId)
                    .textFieldStyle(.roundedBorder)
                    .disabled(busy)
            }
        }

        if provider == .zhipu {
            VStack(alignment: .leading, spacing: 5) {
                Text("站点")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2)
                Picker("站点", selection: $zhipuSiteIsCN) {
                    Text("国内站 (open.bigmodel.cn)").tag(true)
                    Text("国外站 (api.z.ai)").tag(false)
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .disabled(busy)
            }
        }
    }

    private var localCLIEditFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            kvCard(rows: [
                ("来源", preview.cliSourceSummary ?? "本机 \(provider.displayName) CLI", false)
            ])

            HStack(spacing: 8) {
                Button("从本机同步") {
                    if provider == .claude {
                        coordinator.importClaudeFromLocal { _ in
                            loadExistingConfiguration()
                        }
                    } else {
                        coordinator.importGrokFromLocal { _ in
                            loadExistingConfiguration()
                        }
                    }
                }
                .fluentButton(.plain)
                .disabled(busy)

                Button("重新检测") {
                    coordinator.refreshOfficialLocalAvailability()
                }
                .fluentButton(.plain)
                .disabled(busy)
            }

            DisclosureGroup(isExpanded: $cliPasteOpen) {
                TextEditor(text: $cliPaste)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(minHeight: 56, maxHeight: 84)
                    .padding(4)
                    .background(SettingsDemoTokens.window)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                    )
                    .disabled(busy)
                    .padding(.top, 4)
            } label: {
                Text("粘贴凭证")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
            }
        }
    }

    private var oauthEditFields: some View {
        let authTitle: String = {
            switch provider {
            case .codex: return "设备码 OAuth"
            case .googleOne: return preview.cliSourceSummary ?? "Antigravity CLI"
            default: return "浏览器 PKCE"
            }
        }()
        return VStack(alignment: .leading, spacing: 10) {
            kvCard(rows: [
                ("授权", authTitle, false),
                ("账号", preview.oauthIdentity ?? String(accountID.prefix(8)), true),
            ])

            if provider == .codex {
                if let login = coordinator.codexDeviceLogin {
                    CodexDeviceLoginProgressBox(
                        login: login,
                        onOpenPage: { coordinator.reopenCodexLoginPage() },
                        onCancel: { coordinator.cancelCodexLogin() }
                    )
                } else {
                    Button(isWarn ? "重新授权" : "刷新授权") {
                        coordinator.loginCodexNewAccount()
                    }
                    .fluentButton(isWarn ? .primary : .plain)
                    .disabled(busy)
                }
            } else if provider == .googleOne {
                GoogleOneLoginFields(expectedID: accountID, isWarn: isWarn, onImported: onClose)
                    .onChange(of: coordinator.googleOneLoginStage) { _, stage in
                        if stage == .succeeded {
                            preview = coordinator.accountCredentialPreview(for: provider, accountID: accountID)
                        }
                    }
            } else {
                if let login = coordinator.grokBotLogin {
                    GrokBotLoginProgressBox(
                        login: login,
                        onOpenPage: { coordinator.reopenGrokBotLoginPage() },
                        onCancel: { coordinator.cancelGrokBotLogin() }
                    )
                } else {
                    Button(isWarn ? "重新授权" : "刷新授权") {
                        coordinator.loginGrokBotNewAccount()
                    }
                    .fluentButton(isWarn ? .primary : .plain)
                    .disabled(busy)
                }
            }
        }
    }

    private func kvCard(rows: [(String, String, Bool)]) -> some View {
        VStack(spacing: 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 10) {
                    Text(row.0)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text3)
                    Spacer()
                    Text(row.1)
                        .font(row.2 ? .system(size: 11, design: .monospaced) : .system(size: 11.5, weight: .medium))
                        .foregroundStyle(row.2 ? SettingsDemoTokens.text2 : SettingsDemoTokens.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(SettingsDemoTokens.window)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private func loadExistingConfiguration() {
        let loaded = coordinator.accountCredentialPreview(for: provider, accountID: accountID)
        preview = loaded
        label = SubscriptionSettingsPolicy.compactAccountName(
            from: initialDisplayName,
            provider: provider
        )
        workspaceId = loaded.workspaceId ?? ""
        zhipuSiteIsCN = loaded.zhipuSiteIsCN ?? true
    }

    private func saveEdits() {
        coordinator.updateAccountConfiguration(
            provider: provider,
            accountID: accountID,
            label: label,
            newAPIKey: newAPIKey,
            newSecretKey: newSecretKey,
            workspaceId: workspaceId,
            zhipuSiteIsCN: zhipuSiteIsCN,
            cliPaste: cliPaste
        ) { success in
            if success {
                onClose()
            }
        }
    }
}

// MARK: - 公共确认覆盖层 & OAuth 进度卡片

struct SubscriptionConfirmationOverlay: View {
    let request: ProviderConfigConfirmation
    let busy: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 11) {
                Text(request.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Text(request.message)
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer()
                    Button("取消", action: onCancel)
                        .fluentButton(.plain)
                        .keyboardShortcut(.cancelAction)
                    Button(request.confirmTitle, action: onConfirm)
                        .fluentButton(request.destructive ? .danger : .primary)
                        .disabled(busy)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
            .frame(width: 360)
            .background(SettingsDemoTokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.32), radius: 16, y: 8)
        }
    }
}

struct CodexDeviceLoginProgressBox: View {
    let login: DeviceLoginPresentation
    let onOpenPage: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("在浏览器输入验证码")
                .font(.system(size: 11))
                .foregroundStyle(SettingsDemoTokens.text2)
            Text(login.userCode)
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(SettingsDemoTokens.text)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                Button("打开登录页", action: onOpenPage)
                    .fluentButton(.primary)
                Button(login.stage == .waitingAuthorization || login.stage == .finishing ? "取消" : "关闭", action: onCancel)
                    .fluentButton(.plain)
            }
            stageLabel
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsDemoTokens.accent.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(SettingsDemoTokens.accent.opacity(0.32), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var stageLabel: some View {
        switch login.stage {
        case .waitingAuthorization:
            Label("等待浏览器授权…", systemImage: "clock")
                .font(.caption)
                .foregroundStyle(SettingsDemoTokens.text2)
        case .finishing:
            Label("正在保存凭据…", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(SettingsDemoTokens.text2)
        case .succeeded:
            Label("登录成功", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(SettingsDemoTokens.ok)
        case .failed(let reason):
            Label("登录失败：\(reason)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(SettingsDemoTokens.warn)
        case .timedOut:
            Label("授权超时，请重试", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(SettingsDemoTokens.warn)
        }
    }
}

/// 设置和首次引导共用的 AGY 授权表单。编辑时两个入口都必须匹配原账号。
struct GoogleOneLoginFields: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    var expectedID: String? = nil
    var isWarn = false
    let onImported: () -> Void

    private func login() {
        coordinator.loginGoogleOne(expectedID: expectedID)
    }

    private func importLocal() {
        coordinator.importGoogleOneFromCLI(expectedID: expectedID) { ok in
            if ok { onImported() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if expectedID == nil {
                    GoogleOneLoginChoices(login: login, importLocal: importLocal)
                } else {
                    HStack(spacing: 8) {
                        Button(isWarn ? "重新授权" : "刷新授权", action: login)
                            .fluentButton(isWarn ? .primary : .plain)
                        Button("从本机重新导入", action: importLocal)
                            .fluentButton(.plain)
                    }
                }
            }
            .disabled(model.busySubscriptionProviders.contains(.googleOne))

            if let stage = coordinator.googleOneLoginStage {
                BrowserLoginProgressBox(
                    stage: stage, finishingText: "正在确认账号…", onOpenPage: nil,
                    onCancel: { coordinator.cancelGoogleOneLogin() }
                )
                .task(id: stage) {
                    guard stage == .succeeded else { return }
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard !Task.isCancelled, coordinator.googleOneLoginStage == .succeeded else { return }
                    coordinator.cancelGoogleOneLogin()
                }
            } else if model.busySubscriptionProviders.contains(.googleOne) {
                ProgressView("正在导入账号…").controlSize(.small)
            } else if !model.googleOneAgySupported {
                Text("请安装或升级能显示登录邮箱的官方 agy CLI")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsDemoTokens.warn)
            }
        }
        .onDisappear { coordinator.cancelGoogleOneLogin() }
    }
}

struct GrokBotLoginProgressBox: View {
    let login: GrokBotLoginPresentation
    let onOpenPage: () -> Void
    let onCancel: () -> Void

    var body: some View {
        BrowserLoginProgressBox(
            stage: login.stage, finishingText: "正在保存凭据…", onOpenPage: onOpenPage, onCancel: onCancel
        )
    }
}

/// 官方 CLI 自行管理浏览器会话，只有持有登录地址的服务才提供重新打开操作。
private struct BrowserLoginProgressBox: View {
    let stage: DeviceLoginPresentation.Stage
    let finishingText: String
    let onOpenPage: (() -> Void)?
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                switch stage {
                case .waitingAuthorization:
                    ProgressView().controlSize(.small)
                    Text("等待浏览器授权…")
                        .font(.caption)
                        .foregroundStyle(SettingsDemoTokens.text2)
                case .finishing:
                    ProgressView().controlSize(.small)
                    Text(finishingText)
                        .font(.caption)
                        .foregroundStyle(SettingsDemoTokens.text2)
                case .succeeded:
                    Label("登录成功", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsDemoTokens.ok)
                case .failed(let reason):
                    Label("登录失败：\(reason)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsDemoTokens.warn)
                case .timedOut:
                    Label("授权超时，请重试", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsDemoTokens.warn)
                }
            }
            HStack(spacing: 8) {
                if let onOpenPage {
                    Button("打开登录页", action: onOpenPage)
                        .fluentButton(.primary)
                }
                Button(stage == .waitingAuthorization || stage == .finishing ? "取消" : "关闭", action: onCancel)
                    .fluentButton(.plain)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsDemoTokens.accent.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(SettingsDemoTokens.accent.opacity(0.32), lineWidth: 1)
        )
    }
}
