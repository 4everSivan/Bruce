import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// Codex 订阅管理区内容壳: 设备码登录 / 本机与 CC Switch 发现.
/// 账号列表与重新授权入口由 `ProviderConfigSheet` 统一账号区承载 (C278).
struct CodexProviderSettingsSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    var onRequestCCSwitchDiscovery: () -> Void

    private var busy: Bool {
        model.busySubscriptionProviders.contains(.codex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("登录新账号") {
                    coordinator.loginCodexNewAccount()
                }
                .disabled(busy)
                .accessibilityHint("在浏览器中完成 Codex 官方设备码登录并入库")
                if coordinator.codexCLIAuthFileExists() {
                    Button("发现本机 CLI 账号") {
                        coordinator.importCodexFromLocalCLI()
                    }
                    .disabled(busy)
                    .accessibilityHint("只读发现 Codex CLI 的当前登录账号元数据, 不导入登录令牌")
                }
            }
            if coordinator.codexCCAccountsFileExists() {
                Button("发现 CC Switch 账号") {
                    onRequestCCSwitchDiscovery()
                }
                .disabled(busy)
                .accessibilityHint("只读发现 CC Switch 管理的 Codex 账号元数据, 不导入登录令牌")
            }
            // 凭证获取引导: 设备码登录为主路径, 本机 / CC Switch 导入为只读补充.
            ProviderCredentialGuide.view(ProviderCredentialGuide(
                summary: "通过 OpenAI 官方设备码登录获取额度; 也可只读导入本机 CLI 或 CC Switch 已登录账号的元数据.",
                linkTitle: "打开 Codex 设备码登录页",
                linkURL: URL(string: "https://auth.openai.com/codex/device")
            ))
            // 迁移结果提示 (任务 7): 阻断性错误显示可操作提示, 不泄露
            // 账号 ID/邮箱/token 或 Keychain 名称.
            if let message = model.codexMigrationStatus.userMessage {
                Label(message, systemImage: model.codexMigrationStatus.isBlocking
                    ? "xmark.octagon.fill"
                    : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(model.codexMigrationStatus.isBlocking
                        ? Color.orange
                        : Color.secondary)
                    .padding(.vertical, 2)
            }
            if let login = coordinator.codexDeviceLogin {
                deviceLoginView(
                    login,
                    openPage: { coordinator.reopenCodexLoginPage() },
                    cancel: { coordinator.cancelCodexLogin() }
                )
            }
        }
    }

    /// 设备码登录展示: 一次性验证码大字 + 打开登录页 + 轮询状态.
    /// 验证码由服务端下发, 可展示可复制; token 不进入 UI.
    private func deviceLoginView(
        _ login: DeviceLoginPresentation,
        openPage: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("一次性验证码")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(login.userCode)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .textSelection(.enabled)
                .accessibilityLabel("一次性验证码 \(login.userCode)")
            HStack {
                Button("打开登录页", action: openPage)
                    .accessibilityHint("在浏览器中打开验证页并输入验证码")
                switch login.stage {
                case .waitingAuthorization, .finishing:
                    Button("取消", role: .cancel, action: cancel)
                        .accessibilityHint("停止等待授权")
                case .succeeded, .failed, .timedOut:
                    Button("关闭", action: cancel)
                        .accessibilityHint("收起登录状态")
                }
            }
            switch login.stage {
            case .waitingAuthorization:
                Label("等待浏览器授权…", systemImage: "arrow.clockwise")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .finishing:
                Label("正在完成登录…", systemImage: "arrow.clockwise")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .succeeded:
                Label("登录成功", systemImage: "checkmark.circle.fill")
                    .font(.caption)
            case .failed(let reason):
                Label("登录失败: \(reason)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .timedOut:
                Label("等待授权超时, 请重新点击登录", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }
}
