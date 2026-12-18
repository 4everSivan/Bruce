import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// Grok Bot 订阅管理区内容壳 (T40, design/02 规则 18): 独立浏览器 PKCE OAuth 登录.
/// 账号列表/重命名/移除/重新登录统一由 `ProviderConfigSheet` 账号区承载 (C278).
struct GrokBotProviderSettingsSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    private var busy: Bool {
        model.busySubscriptionProviders.contains(.grokBot)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("通过官方浏览器 PKCE 登录获取独立令牌 (不依赖打开 Grok Bot 客户端、不读取钥匙串), 支持多账号管理与自动续期。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("登录新账号") {
                coordinator.loginGrokBotNewAccount()
            }
            .disabled(busy)
            .accessibilityHint("在浏览器中打开 Grok Bot / Cursor 官方登录页并完成授权")

            if let login = coordinator.grokBotLogin {
                pkceLoginView(
                    login,
                    openPage: { coordinator.reopenGrokBotLoginPage() },
                    cancel: { coordinator.cancelGrokBotLogin() }
                )
            }
        }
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
