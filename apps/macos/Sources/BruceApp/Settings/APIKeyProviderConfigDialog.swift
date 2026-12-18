import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 状态横幅 (demo statusbanner)

/// P2 配置对话框顶部状态横幅: 圆点 + 文案, ok 绿底 / warn 黄底 / 未配置灰底,
/// 配色取自 _adflow_backup/original_docs/design/settings-layout-demo.html 的 statusbanner token.
struct ProviderStatusBanner: View {
    let configured: Bool
    let status: SubscriptionVerificationStatus
    let lastVerifiedAt: String?

    private var resolved: (text: String, tint: Color) {
        if !configured {
            return ("未配置", .secondary)
        }
        switch status {
        case .ok:
            var text = "已配置"
            if let when = Self.formatVerified(lastVerifiedAt) {
                text += " · 上次验证 \(when)"
            }
            text += " · 验证通过"
            return (text, SettingsDemoTokens.ok)
        case .failed(let reason):
            return ("验证失败: \(reason)", SettingsDemoTokens.warn)
        case .needsRelogin:
            return ("需要重新登录", SettingsDemoTokens.warn)
        case .none:
            return ("已配置 · 未验证", .secondary)
        }
    }

    var body: some View {
        let (text, tint) = resolved
        HStack(spacing: 8) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .lineLimit(2)
            Spacer()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            tint.opacity(configured ? 0.13 : 0.08),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    /// ISO8601 → 「M月d日 HH:mm」; 解析失败不显示时间.
    private static func formatVerified(_ iso: String?) -> String? {
        guard let iso,
              let date = ISODate.parse(iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - API Key 类 provider 表单内容壳 (C278)

/// API Key 壳内容: 字段组 + 固定说明 + 附加区 (站点选择 / CC Switch 导入) +
/// 引导行 + 脚注. 标题/状态横幅/账号区/页脚/确认层由 ProviderConfigSheet 统一提供.
struct ProviderAPIKeyFormContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    let id: SubscriptionProviderID
    let fields: [APIKeyFieldDescriptor]
    @Binding var draft: ProviderConfigDraft
    let guide: ProviderCredentialGuide
    let footnote: String?
    let extra: APIKeyProviderExtra

    private var busy: Bool {
        model.busySubscriptionProviders.contains(id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(fields) { field in
                fieldGroup(field)
            }
            Text("只保存到本应用的本机凭据文件 (仅当前用户可读), 不会写入其他应用的数据库")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            extraView
            guideLine
            if let footnote {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// demo .field: label (12px semibold secondary) 在上, 全宽输入框居中.
    private func fieldGroup(_ field: APIKeyFieldDescriptor) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(field.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            SecureField(field.placeholder, text: binding(for: field.id))
                .textFieldStyle(.roundedBorder)
                .disabled(busy)
                .accessibilityLabel(field.accessibilityLabel)
                .accessibilityHint("密钥只保存到本应用的本机凭据文件")
        }
    }

    /// demo .guide-line: 地球图标 + 灰字 + 可选 accent 外链.
    private var guideLine: some View {
        HStack(spacing: 5) {
            Image(systemName: "globe")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(guide.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
            if let linkURL = guide.linkURL, let linkTitle = guide.linkTitle {
                Link(linkTitle, destination: linkURL)
                    .font(.system(size: 11.5))
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var extraView: some View {
        switch extra {
        case .none:
            EmptyView()
        case .sitePicker(let isCN):
            Picker("站点", selection: isCN) {
                Text("国内站 (open.bigmodel.cn)").tag(true)
                Text("国外站 (api.z.ai)").tag(false)
            }
            .pickerStyle(.radioGroup)
            .disabled(busy)
            .accessibilityLabel("\(id.displayName)站点")
        case .ccSwitchImport(let onRequest):
            if coordinator.ccSwitchDatabaseExists() {
                Button("从 CC Switch 导入") { onRequest() }
                    .disabled(busy)
                    .accessibilityHint("只读导入 CC Switch 中 \(id.displayName) 的 AK/SK")
            }
        }
    }

    private func binding(for key: String) -> Binding<String> {
        Binding(
            get: { draft.values[key] ?? "" },
            set: { draft.values[key] = $0 }
        )
    }
}
