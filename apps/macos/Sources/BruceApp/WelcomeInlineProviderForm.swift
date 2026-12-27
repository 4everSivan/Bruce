import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - Step 2 左栏原地连接表单 (design/10 R7.3, T61)

/// 欢迎向导 Step 2 的原地服务商连接子视图:
/// 直接在 396pt 左侧控制栏内完成 API Key / AK-SK / 本机 CLI / OAuth 登录,
/// 彻底消除旧版点击「去配置」关闭欢迎窗跳往设置页的流程断点.
struct WelcomeInlineProviderForm: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @Environment(\.motionSuppressed) private var motionSuppressed

    let provider: SubscriptionProviderID
    let onBack: () -> Void
    let onConnected: (SubscriptionProviderID) -> Void

    @State private var draft = ProviderConfigDraft()
    @State private var backHovered = false

    private var kind: ProviderConfigKind {
        SubscriptionProviderConfigCatalog.kind(for: provider)
    }

    private var fields: [APIKeyFieldDescriptor] {
        SubscriptionProviderConfigCatalog.apiKeyFields(for: provider)
    }

    private var consoleLink: (title: String, url: URL)? {
        SubscriptionProviderConfigCatalog.consoleLink(for: provider)
    }

    private var busy: Bool {
        model.busySubscriptionProviders.contains(provider)
    }

    private var canSubmit: Bool {
        SubscriptionProviderConfigCatalog.canSave(provider, draft: draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: handleCancel) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .offset(x: backHovered && !motionSuppressed ? -2 : 0)
                    Text("返回")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(backHovered ? SettingsDemoTokens.text : SettingsDemoTokens.text2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(motionSuppressed ? nil : .easeOut(duration: 0.14)) {
                    backHovered = hovering
                }
            }

            HStack(spacing: 10) {
                ProviderBrandBadge(
                    providerID: provider.rawValue,
                    name: provider.displayName,
                    size: 30
                )
                Text(provider.displayName)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer(minLength: 0)
                if let link = consoleLink {
                    Link("控制台 ↗", destination: link.url)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.accent)
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    switch kind {
                    case .apiKey:
                        apiKeyFieldsSection
                    case .localCLI:
                        localCLISection
                    case .oauthLogin:
                        oauthSection
                    }

                    SubscriptionInlineErrorView(provider: provider)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            actionRow
        }
        .onAppear {
            coordinator.addSubscriptionProvider(provider)
            model.setSettingsError(nil, for: provider)
        }
        .onChange(of: coordinator.codexDeviceLogin?.stage) { _, stage in
            if provider == .codex, stage == .succeeded {
                onConnected(.codex)
            }
        }
        .onChange(of: coordinator.grokBotLogin?.stage) { _, stage in
            if provider == .grokBot, stage == .succeeded {
                onConnected(.grokBot)
            }
        }
    }

    // MARK: - API Key 表单

    @ViewBuilder
    private var apiKeyFieldsSection: some View {
        ForEach(fields) { field in
            VStack(alignment: .leading, spacing: 5) {
                Text(field.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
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

        if provider == .zhipu {
            HStack {
                Text("站点")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
                Spacer()
                FluentSegmentedPicker(
                    options: [
                        ("国内站", true),
                        ("国际站", false),
                    ],
                    selection: $draft.zhipuSiteIsCN,
                    accessibilityHintText: "选择 Z.ai 接口站点"
                )
                .disabled(busy)
            }
        }

        if provider == .volcengine && coordinator.ccSwitchDatabaseExists() {
            Button("从 CC Switch 导入") {
                coordinator.importVolcengineFromCCSwitch { success in
                    if success {
                        onConnected(.volcengine)
                    }
                }
            }
            .fluentButton(.plain)
            .disabled(busy)
        }
    }

    // MARK: - 本机 CLI 表单 (Claude / Grok)

    private var localCLISection: some View {
        let available = provider == .claude ? model.claudeLocalAvailable : model.grokLocalAvailable
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                FluentStatusDot(level: available ? .ok : .off)
                Text(available ? "本机 CLI 已就绪" : "未检测到本机 CLI")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                Button("重测") {
                    coordinator.refreshOfficialLocalAvailability()
                }
                .fluentButton(.plain)
                .disabled(busy)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                SettingsDemoTokens.surface,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )

            Button("导入本机 CLI") {
                if provider == .claude {
                    coordinator.importClaudeFromLocal { success in
                        if success { onConnected(.claude) }
                    }
                } else {
                    coordinator.importGrokFromLocal { success in
                        if success { onConnected(.grok) }
                    }
                }
            }
            .fluentButton(.primary)
            .disabled(busy)

            DisclosureGroup(isExpanded: $draft.editing) {
                TextEditor(text: $draft.pasteText)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(minHeight: 62, maxHeight: 92)
                    .padding(4)
                    .background(
                        SettingsDemoTokens.surface,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                    )
                    .disabled(busy)
                    .padding(.top, 4)
            } label: {
                Text("粘贴凭证")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
            }
        }
    }

    // MARK: - OAuth 登录表单 (Codex / Grok Bot)

    @ViewBuilder
    private var oauthSection: some View {
        if provider == .codex {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button("设备码登录") {
                        coordinator.loginCodexNewAccount()
                    }
                    .fluentButton(.primary)
                    .disabled(busy)

                    if coordinator.codexCLIAuthFileExists() {
                        Button("导入本机 CLI") {
                            coordinator.importCodexFromLocalCLI { success in
                                if success { onConnected(.codex) }
                            }
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    }
                }

                if coordinator.codexCCAccountsFileExists() {
                    Button("导入 CC Switch") {
                        coordinator.importCodexFromCCSwitch { success in
                            if success { onConnected(.codex) }
                        }
                    }
                    .fluentButton(.plain)
                    .disabled(busy)
                }

                if let login = coordinator.codexDeviceLogin {
                    CodexDeviceLoginProgressBox(
                        login: login,
                        onOpenPage: { coordinator.reopenCodexLoginPage() },
                        onCancel: { coordinator.cancelCodexLogin() }
                    )
                }
            }
        } else if provider == .googleOne {
            VStack(alignment: .leading, spacing: 10) {
                Button("从本机 Antigravity 导入") {
                    coordinator.importGoogleOneFromLocalKeychain { success in
                        if success { onConnected(.googleOne) }
                    }
                }
                .fluentButton(.primary)
                .disabled(busy)

                Button("终端 agy login --no-browser") {
                    coordinator.launchGoogleOneAgyLoginInTerminal()
                }
                .fluentButton(.plain)
                .disabled(busy)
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

    // MARK: - 底部操作行

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button("取消", action: handleCancel)
                .fluentButton(.plain)
                .frame(maxWidth: .infinity)

            if kind == .apiKey || (kind == .localCLI && draft.editing) {
                Button {
                    submitDraft()
                } label: {
                    HStack(spacing: 5) {
                        if busy {
                            ProgressView().controlSize(.small)
                        }
                        Text(busy ? "验证中…" : "连接")
                    }
                    .frame(maxWidth: .infinity)
                }
                .fluentButton(.primary)
                .disabled(busy || !canSubmit)
            }
        }
    }

    private func handleCancel() {
        if provider == .codex, coordinator.codexDeviceLogin != nil {
            coordinator.cancelCodexLogin()
        }
        if provider == .grokBot, coordinator.grokBotLogin != nil {
            coordinator.cancelGrokBotLogin()
        }
        model.setSettingsError(nil, for: provider)
        onBack()
    }

    private func submitDraft() {
        SubscriptionProviderConfigCatalog.save(
            provider,
            draft: draft,
            coordinator: coordinator
        ) { success in
            if success {
                onConnected(provider)
            }
        }
    }

    private func fieldBinding(for key: String) -> Binding<String> {
        Binding(
            get: { draft.values[key] ?? "" },
            set: { draft.values[key] = $0 }
        )
    }
}
