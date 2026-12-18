import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// 本机 CLI 登录态壳内容 (Claude / Grok 共用, C278): 从本机导入 + 重新检测 +
/// 粘贴兜底入口. 标题/状态横幅/账号区/页脚 (移除服务 / 重新验证 / 保存并验证) 由
/// `ProviderConfigSheet` 统一提供.
struct OfficialLocalProviderSettingsSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    let id: SubscriptionProviderID
    let available: Bool
    let missingHint: String
    @Binding var pasteText: String
    var importFromLocal: () -> Void
    /// 粘贴框上方的引导文案; nil 时回退默认提示.
    var pasteHint: String?
    /// 编辑态: 默认 `editing || !configured`, needsRelogin 时强制展开粘贴入口.
    @Binding var isEditing: Bool

    private var configured: Bool {
        model.subscriptionCredentialConfigured[id] ?? false
    }
    private var busy: Bool {
        model.busySubscriptionProviders.contains(id)
    }
    private var needsRelogin: Bool {
        model.subscriptionProviders[id]?.verificationStatus == .needsRelogin
    }
    private var showPaste: Bool {
        isEditing || !configured || needsRelogin
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if available {
                Button("从本机导入") {
                    importFromLocal()
                }
                .disabled(busy)
                .accessibilityHint("读取本机 \(id.displayName) CLI 登录凭证")
            } else if !needsRelogin {
                Text(missingHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if needsRelogin {
                Text("登录已过期, 请重新粘贴 \(id.displayName) 凭证或重新登录 CLI")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if showPaste {
                Text(pasteHint ?? "粘贴 \(id.displayName) 访问令牌或凭证 JSON")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $pasteText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 48, maxHeight: 80)
                    .disabled(busy)
                    .accessibilityLabel("\(id.displayName) 凭证粘贴框")
            } else {
                Button("更换") { isEditing = true }
                    .disabled(busy)
                    .accessibilityHint("重新粘贴 \(id.displayName) 凭证")
            }
            Button("重新检测") {
                coordinator.refreshOfficialLocalAvailability()
            }
            .disabled(busy)
            .accessibilityHint("重新读取本机 \(id.displayName) CLI 登录态")
        }
    }
}
