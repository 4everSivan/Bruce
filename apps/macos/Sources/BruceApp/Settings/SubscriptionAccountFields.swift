import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// 设置和引导共用的新增账号内容。外层负责导航、提交以及来自第三方的导入确认。
struct SubscriptionAccountFields: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    let id: SubscriptionProviderID
    @Binding var draft: ProviderConfigDraft
    let onImportRequest: (ProviderConfigConfirmation) -> Void
    let onImported: () -> Void

    private var busy: Bool { model.busySubscriptionProviders.contains(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch SubscriptionProviderConfigCatalog.kind(for: id) {
            case .apiKey:
                FluentCard {
                    VStack(alignment: .leading, spacing: 12) { apiKeyForm }
                        .padding(14)
                }
                if id == .volcengine && coordinator.ccSwitchDatabaseExists() {
                    FluentCard {
                        SubscriptionAccountAction(
                            symbol: "square.and.arrow.down", title: "从 CC Switch 导入",
                            detail: "读取已保存的火山引擎密钥", accessory: "chevron.right", primary: false
                        ) { onImportRequest(.importVolcengineFromCCSwitch) }
                    }
                    .disabled(busy)
                }
            case .localCLI:
                localCLIForm
            case .oauthLogin:
                oauthForm
            }
            SubscriptionInlineErrorView(provider: id)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var apiKeyForm: some View {
        ForEach(SubscriptionProviderConfigCatalog.apiKeyFields(for: id)) { field in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(field.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    if field.id == "apiKey", let link = SubscriptionProviderConfigCatalog.consoleLink(for: id) {
                        Link("\(link.title) ↗", destination: link.url)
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

    private func fieldBinding(for key: String) -> Binding<String> {
        Binding(
            get: { draft.values[key] ?? "" },
            set: { draft.values[key] = $0 }
        )
    }

    @ViewBuilder
    private var localCLIForm: some View {
        if id == .codebuddy {
            codebuddyLocalCLIForm
        } else {
            otherLocalCLIForm
        }
    }

    /// T66: CodeBuddy 本机 CLI 壳 — 仅状态 + 重新检测 + 一句引导,
    /// 不提供凭据留存、从本机导入、粘贴或保存入口.
    private var codebuddyLocalCLIForm: some View {
        let presentation = SubscriptionSettingsPolicy.codebuddyLocalPresentation(
            for: model.codebuddyLocalStatus
        )
        let dotLevel: FluentStatusDot.Level = {
            switch model.codebuddyLocalStatus {
            case .valid: return .ok
            case .refreshPending, .expired: return .warn
            case .missing, .malformed: return .off
            }
        }()
        return VStack(alignment: .leading, spacing: 0) {
            FluentCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        FluentStatusDot(level: dotLevel)
                        Text(presentation.shellTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text)
                        Spacer()
                        Button("重新检测") {
                            coordinator.refreshOfficialLocalAvailability()
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    Text(presentation.shellGuidance)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }
        }
        .disabled(busy)
    }

    private var otherLocalCLIForm: some View {
        let available = id == .claude ? model.claudeLocalAvailable : model.grokLocalAvailable
        return VStack(alignment: .leading, spacing: 10) {
            FluentCard {
                SubscriptionAccountAction(
                    symbol: "desktopcomputer", title: "从本机导入",
                    detail: "使用 \(id.displayName) CLI 当前登录的账号",
                    accessory: "chevron.right", primary: true
                ) {
                    if id == .claude {
                        coordinator.importClaudeFromLocal { if $0 { onImported() } }
                    } else {
                        coordinator.importGrokFromLocal { if $0 { onImported() } }
                    }
                }
                SubscriptionAccountAction(
                    symbol: "doc.on.clipboard", title: "粘贴凭证", detail: "手动填写登录凭证并校验",
                    accessory: draft.editing ? "chevron.up" : "chevron.down", primary: false, divided: true
                ) { draft.editing.toggle() }
                if draft.editing {
                    TextEditor(text: $draft.pasteText)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(height: 76)
                        .padding(5)
                        .background(SettingsDemoTokens.window)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                        )
                        .padding([.horizontal, .bottom], 14)
                        .accessibilityLabel("登录凭证")
                }
            }
            HStack(spacing: 6) {
                FluentStatusDot(level: available ? .ok : .off)
                Text(available ? "已检测到本机登录" : "未检测到本机登录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                Spacer()
                Button("重新检测") { coordinator.refreshOfficialLocalAvailability() }
                    .fluentButton(.plain)
            }
        }
        .disabled(busy)
    }

    @ViewBuilder
    private var oauthForm: some View {
        if id == .codex {
            FluentCard {
                SubscriptionAccountAction(
                    symbol: "number.square", title: "设备码登录", detail: "在浏览器中输入设备码，授权 ChatGPT 账号",
                    accessory: "arrow.up.right", primary: true
                ) { coordinator.loginCodexNewAccount() }
                if coordinator.codexCLIAuthFileExists() {
                    SubscriptionAccountAction(
                        symbol: "desktopcomputer", title: "从本机导入", detail: "从 Codex CLI 识别账号，导入后需授权",
                        accessory: "chevron.right", primary: false, divided: true
                    ) {
                        coordinator.importCodexFromLocalCLI { if $0 { onImported() } }
                    }
                }
                if coordinator.codexCCAccountsFileExists() {
                    SubscriptionAccountAction(
                        symbol: "square.and.arrow.down", title: "从 CC Switch 导入",
                        detail: "只导入账号信息，登录凭证需单独授权",
                        accessory: "chevron.right", primary: false, divided: true
                    ) { onImportRequest(.discoverCodexFromCCSwitch) }
                }
            }
            .disabled(busy)
            if let login = coordinator.codexDeviceLogin {
                CodexDeviceLoginProgressBox(
                    login: login, onOpenPage: { coordinator.reopenCodexLoginPage() },
                    onCancel: { coordinator.cancelCodexLogin() }
                )
            }
        } else if id == .googleOne {
            GoogleOneLoginFields(onImported: onImported)
        } else {
            FluentCard {
                SubscriptionAccountAction(
                    symbol: "globe", title: "浏览器登录", detail: "在浏览器中登录并授权 Grok Bot",
                    accessory: "arrow.up.right", primary: true
                ) { coordinator.loginGrokBotNewAccount() }
            }
            .disabled(busy)
            if let login = coordinator.grokBotLogin {
                GrokBotLoginProgressBox(
                    login: login, onOpenPage: { coordinator.reopenGrokBotLoginPage() },
                    onCancel: { coordinator.cancelGrokBotLogin() }
                )
            }
        }
    }
}

/// 设置与首次引导共用同一组操作。每行都是独立的键盘焦点和点击目标。
struct GoogleOneLoginChoices: View {
    let login: () -> Void
    let importLocal: () -> Void

    var body: some View {
        FluentCard {
            SubscriptionAccountAction(
                symbol: "globe", title: "浏览器登录", detail: "在浏览器中选择 Google 账号并授权",
                accessory: "arrow.up.right", primary: true, action: login
            )
            SubscriptionAccountAction(
                symbol: "desktopcomputer", title: "从本机导入", detail: "使用 Antigravity 当前登录的账号",
                accessory: "chevron.right", primary: false, divided: true, action: importLocal
            )
        }
    }
}

struct SubscriptionAccountAction: View {
    let symbol: String
    let title: String
    let detail: String
    let accessory: String
    let primary: Bool
    var divided = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        if divided {
            SettingsDemoTokens.separator.frame(height: 1).padding(.leading, 56)
        }
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(primary ? SettingsDemoTokens.accent : SettingsDemoTokens.text2)
                    .frame(width: 30, height: 30)
                    .background(primary ? SettingsDemoTokens.accent.opacity(0.12) : SettingsDemoTokens.surfaceHover,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: accessory)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovering || primary ? SettingsDemoTokens.accent : SettingsDemoTokens.text2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(hovering ? SettingsDemoTokens.surfaceHover : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}
