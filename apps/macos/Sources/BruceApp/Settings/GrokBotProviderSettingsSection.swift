import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// Grok Bot 订阅管理区 (T40, design/02 规则 18): 独立浏览器 PKCE OAuth 登录、多账号列表与重命名/移除.
/// 无需启动 Grok Bot 客户端, 不读取外部加密文件与系统钥匙串; 访问令牌到期自动续期.
struct GrokBotProviderSettingsSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    var onRemove: () -> Void
    var onRemoveAccount: (String, String) -> Void
    var onRenameAccount: (String, String) -> Void

    private var summaries: [ProviderAccountSummary] {
        model.providerAccountSummaries[.grokBot] ?? []
    }

    private var busy: Bool {
        model.busySubscriptionProviders.contains(.grokBot)
    }

    var body: some View {
        managementStack {
            Text("通过官方浏览器 PKCE 登录获取独立令牌 (不依赖打开 Grok Bot 客户端、不读取钥匙串), 支持多账号管理与自动续期。")
                .font(.caption)
                .foregroundStyle(.secondary)

            managementActionRow(
                configured: model.subscriptionProviders[.grokBot] != nil,
                removeHint: "从列表移除 Grok Bot 订阅并清除已保存账号",
                remove: onRemove
            ) {
                Button("登录新账号") {
                    coordinator.loginGrokBotNewAccount()
                }
                .disabled(busy)
                .accessibilityHint("在浏览器中打开 Grok Bot / Cursor 官方登录页并完成授权")
                if busy {
                    ProgressView().controlSize(.small)
                }
            }

            if !summaries.isEmpty {
                grokBotAccountsList
            }

            if let login = coordinator.grokBotLogin {
                pkceLoginView(
                    login,
                    openPage: { coordinator.reopenGrokBotLoginPage() },
                    cancel: { coordinator.cancelGrokBotLogin() }
                )
            }

            SubscriptionInlineErrorView(provider: .grokBot)
        }
    }

    @ViewBuilder
    private var grokBotAccountsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(summaries, id: \.accountID) { summary in
                HStack(spacing: 6) {
                    Text(summary.displayName)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    accountStatusLabel(summary)
                    if summary.authorizationState == .needsReauthorization {
                        Button("重新登录") {
                            coordinator.loginGrokBotNewAccount()
                        }
                        .font(.caption)
                        .disabled(busy)
                        .accessibilityHint("在浏览器中重新完成该 Grok Bot 账号授权")
                    }
                    Button {
                        onRenameAccount(summary.accountID, summary.displayName)
                    } label: {
                        Image(systemName: "pencil")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("重命名账号 \(summary.displayName)")
                    Button {
                        onRemoveAccount(summary.accountID, summary.displayName)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(busy)
                    .accessibilityLabel("移除账号 \(summary.displayName)")
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func accountStatusLabel(_ summary: ProviderAccountSummary) -> some View {
        let (text, icon): (String, String)
        switch summary.authorizationState {
        case .connected:
            text = "已连接"
            icon = "checkmark.circle.fill"
        case .needsReauthorization:
            text = "需要重新登录"
            icon = "exclamationmark.triangle.fill"
        case .revoked:
            text = "已撤销"
            icon = "xmark.circle.fill"
        }
        return Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(summary.authorizationState == .connected ? Color.secondary : Color.orange)
            .accessibilityLabel("\(summary.displayName) 状态: \(text)")
    }

    private func pkceLoginView(
        _ login: GrokBotLoginPresentation,
        openPage: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                switch login.stage {
                case .waitingAuthorization:
                    ProgressView().controlSize(.small)
                    Text("等待浏览器完成授权确认…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .finishing:
                    ProgressView().controlSize(.small)
                    Text("正在保存凭据并验证…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .succeeded:
                    Label("登录成功", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                case .timedOut:
                    Label("等待授权超时, 请重新发起登录", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                case .failed(let reason):
                    Label("登录失败: \(reason)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            HStack(spacing: 8) {
                Button("打开登录页", action: openPage)
                    .accessibilityHint("重新在系统浏览器打开官方授权页")
                switch login.stage {
                case .waitingAuthorization, .finishing:
                    Button("取消", role: .cancel, action: cancel)
                        .accessibilityHint("取消本次 Grok Bot 登录")
                case .succeeded, .failed, .timedOut:
                    Button("关闭", action: cancel)
                        .accessibilityHint("收起登录状态提示")
                }
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
