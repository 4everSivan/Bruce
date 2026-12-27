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
            }

            ScrollView(.vertical, showsIndicators: false) {
                SubscriptionAccountFields(
                    id: provider,
                    draft: $draft,
                    onImportRequest: importAccounts,
                    onImported: { onConnected(provider) }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer(minLength: 0)

            actionRow
        }
        .onAppear {
            coordinator.addSubscriptionProvider(provider)
            model.setSettingsError(nil, for: provider)
        }
        .onChange(of: coordinator.googleOneLoginStage) { _, stage in
            if provider == .googleOne, stage == .succeeded {
                onConnected(.googleOne)
            }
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

    private func importAccounts(_ request: ProviderConfigConfirmation) {
        switch request {
        case .importVolcengineFromCCSwitch:
            coordinator.importVolcengineFromCCSwitch { if $0 { onConnected(.volcengine) } }
        case .discoverCodexFromCCSwitch:
            coordinator.importCodexFromCCSwitch { if $0 { onConnected(.codex) } }
        case .removeService, .removeAccount:
            break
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
        if provider == .googleOne {
            coordinator.cancelGoogleOneLogin()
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
}
