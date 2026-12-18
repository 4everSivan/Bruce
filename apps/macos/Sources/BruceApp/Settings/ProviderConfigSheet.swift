import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - ProviderConfigDraft

/// 单个 Provider 配置弹窗的编辑草稿: 关闭弹窗时整体复位 (C278).
struct ProviderConfigDraft {
    var values: [String: String] = [:]
    var pasteText: String = ""
    var editing: Bool = false
    var zhipuSiteIsCN: Bool = true

    var hasInput: Bool {
        if values.values.contains(where: {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            return true
        }
        return !pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - ProviderConfigConfirmation

/// 配置弹窗内的模态确认层请求 (C278): 统一挂载在当前 sheet 内, 取消保留已填输入.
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
            return "移除 \(provider.displayName) 服务?"
        case .removeAccount(_, _, let displayName):
            return "移除 \(displayName) 账号?"
        case .importVolcengineFromCCSwitch:
            return "从 CC Switch 导入火山引擎凭证?"
        case .discoverCodexFromCCSwitch:
            return "从 CC Switch 发现 Codex 账号?"
        }
    }

    var message: String {
        switch self {
        case .removeService:
            return "将删除该服务的全部账号凭证并停止查询; 重新添加需再次配置"
        case .removeAccount:
            return "只删除 Bruce 本地保存的该账号凭证, 不会修改 CC Switch、Codex CLI 或第三方服务上的账号"
        case .importVolcengineFromCCSwitch:
            return "只读访问 CC Switch 数据库, 不会修改 CC Switch 的任何数据"
        case .discoverCodexFromCCSwitch:
            return "只读发现账号元数据. 不导入、不保存、不使用 CC Switch 持有的 Codex 登录令牌, 也不会回写 CC Switch"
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

// MARK: - ProviderConfigAccountItem

struct ProviderConfigAccountItem: Identifiable {
    let accountID: String
    let displayName: String
    let authorizationState: ProviderAccountAuthorizationState
    let storageBlocked: Bool

    var id: String { accountID }
    var needsReauthorization: Bool { authorizationState == .needsReauthorization }
}

// MARK: - ProviderConfigKind

enum ProviderConfigKind {
    case apiKey
    case localCLI
    case oauthLogin
}

// MARK: - ProviderConfigSheet

/// C278 统一订阅配置弹窗外框: 标题 / 状态横幅 / 账号区 / 内容壳 / 页脚 / 确认层.
/// 三类内容壳 (API Key / 本机 CLI / OAuth 登录) 共用同一外框与状态机:
/// - 移除服务、移除账号、CC Switch 导入/发现确认挂在当前 sheet 内;
/// - 取消确认只关确认层, 保留已填输入;
/// - 保存并验证成功才关闭, 失败保留输入与错误;
/// - 移除成功关闭, 失败留窗重试; busy 时禁用移除/验证/账号操作.
struct ProviderConfigSheet<Content: View>: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    let id: SubscriptionProviderID
    let kind: ProviderConfigKind
    @Binding var draft: ProviderConfigDraft
    @Binding var confirmation: ProviderConfigConfirmation?
    @Binding var renameRequest: AccountRenameRequest?
    let showsSave: Bool
    let canSave: Bool
    let onSave: (@escaping (Bool) -> Void) -> Void
    let onReverify: () -> Void
    let onRemoveService: (@escaping (Bool) -> Void) -> Void
    let onRemoveAccount: (String, @escaping (Bool) -> Void) -> Void
    let onImportVolcengine: (@escaping (Bool) -> Void) -> Void
    let onDiscoverCodex: () -> Void
    let onClose: () -> Void
    let content: () -> Content

    private var busy: Bool {
        model.busySubscriptionProviders.contains(id)
    }

    private var configured: Bool {
        model.subscriptionCredentialConfigured[id] ?? false
    }

    private var accounts: [ProviderConfigAccountItem] {
        if id == .codex {
            return model.codexAccountStatuses.map { status in
                let state: ProviderAccountAuthorizationState
                switch status.authorizationState {
                case .connected: state = .connected
                case .needsReauthorization: state = .needsReauthorization
                case .revoked: state = .revoked
                }
                return ProviderConfigAccountItem(
                    accountID: status.accountID,
                    displayName: status.displayName,
                    authorizationState: state,
                    storageBlocked: status.storageBlocked
                )
            }
        }
        return (model.providerAccountSummaries[id] ?? []).map { summary in
            ProviderConfigAccountItem(
                accountID: summary.accountID,
                displayName: summary.displayName,
                authorizationState: summary.authorizationState,
                storageBlocked: false
            )
        }
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                // dg-head
                HStack(spacing: 8) {
                    ProviderBrandBadge(providerID: id.rawValue, name: id.displayName, size: 20)
                        .accessibilityHidden(true)
                    Text("配置 \(id.displayName)")
                        .font(.system(size: 15, weight: .semibold))
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)

                // dg-body
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ProviderStatusBanner(
                            configured: configured,
                            status: model.subscriptionProviders[id]?.verificationStatus ?? .none,
                            lastVerifiedAt: model.subscriptionProviders[id]?.lastVerifiedAt
                        )
                        if !accounts.isEmpty {
                            accountArea
                        }
                        content()
                        SubscriptionInlineErrorView(provider: id)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                }

                footer
            }
            .frame(width: 460, height: 480)

            if let confirmation {
                confirmationOverlay(confirmation)
            }
        }
        .sheet(item: $renameRequest) { request in
            AccountRenameSheet(request: request)
        }
    }

    // MARK: 账号区 (唯一实现)

    private var accountArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("已配置账号 (\(accounts.count))")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(accounts) { account in
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                    Text(account.displayName)
                        .font(.system(size: 12))
                        .lineLimit(1)
                    Spacer()
                    accountStateLabel(account)
                    if account.needsReauthorization {
                        if id == .codex {
                            Button("重新授权") {
                                coordinator.loginCodexNewAccount()
                            }
                            .font(.caption)
                            .disabled(busy)
                        } else if id == .grokBot {
                            Button("重新登录") {
                                coordinator.loginGrokBotNewAccount()
                            }
                            .font(.caption)
                            .disabled(busy)
                        }
                    }
                    Button {
                        renameRequest = AccountRenameRequest(
                            provider: id,
                            accountID: account.accountID,
                            displayName: account.displayName,
                            existingDisplayNames: accounts.map(\.displayName)
                        )
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(busy)
                    .accessibilityLabel("重命名账号 \(account.displayName)")
                    Button {
                        confirmation = .removeAccount(
                            provider: id,
                            accountID: account.accountID,
                            displayName: account.displayName
                        )
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(busy)
                    .accessibilityLabel("移除账号 \(account.displayName)")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Color(NSColor.controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
            }
        }
    }

    private func accountStateLabel(_ account: ProviderConfigAccountItem) -> some View {
        let (text, icon): (String, String)
        switch account.authorizationState {
        case .connected:
            if account.storageBlocked {
                text = "存储异常, 正在重试"
                icon = "exclamationmark.triangle.fill"
            } else {
                text = "已连接"
                icon = "checkmark.circle.fill"
            }
        case .needsReauthorization:
            text = id == .codex ? "需要重新授权" : "需要重新登录"
            icon = "exclamationmark.triangle.fill"
        case .revoked:
            text = "已撤销"
            icon = "xmark.circle.fill"
        }
        let healthy = account.authorizationState == .connected && !account.storageBlocked
        return Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(healthy ? Color.secondary : Color.orange)
            .accessibilityLabel("\(account.displayName) 状态: \(text)")
    }

    // MARK: 页脚

    private var footer: some View {
        HStack(spacing: 8) {
            if SubscriptionPresentationPolicy.showsProviderRemoval(
                isAdded: model.subscriptionProviders[id] != nil,
                isConfigured: configured
            ) {
                Button("移除服务", role: .destructive) {
                    confirmation = .removeService(id)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(busy)
                .accessibilityHint("移除 \(id.displayName) 的列表条目与全部凭证")
            }
            if configured {
                Button("重新验证") {
                    onReverify()
                }
                .buttonStyle(.borderless)
                .disabled(busy)
                .accessibilityHint("用已保存凭证重新校验 \(id.displayName)")
            }
            Spacer()
            if busy {
                ProgressView().controlSize(.small)
            }
            Button(draft.hasInput ? "取消" : "关闭") {
                onClose()
            }
            .keyboardShortcut(.cancelAction)
            if showsSave {
                Button("保存并验证") {
                    onSave { success in
                        if success {
                            onClose()
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(busy || !canSave)
                .accessibilityHint("保存到本机凭据文件并验证")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: 确认层

    private func confirmationOverlay(
        _ request: ProviderConfigConfirmation
    ) -> some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                Text(request.title)
                    .font(.system(size: 14, weight: .semibold))
                Text(request.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer()
                    Button("取消") {
                        confirmation = nil
                    }
                    .keyboardShortcut(.cancelAction)
                    Button(request.confirmTitle) {
                        perform(request)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                }
            }
            .padding(18)
            .frame(width: 360)
            .background(Color(NSColor.windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(radius: 12)
        }
    }

    private func perform(_ request: ProviderConfigConfirmation) {
        switch request {
        case .removeService:
            onRemoveService { success in
                confirmation = nil
                if success {
                    onClose()
                }
            }
        case .removeAccount(_, let accountID, _):
            onRemoveAccount(accountID) { success in
                confirmation = nil
                if success {
                    // 账号区由 model 摘要驱动自动更新; 保持弹窗与输入.
                }
            }
        case .importVolcengineFromCCSwitch:
            onImportVolcengine { success in
                confirmation = nil
                if success {
                    onClose()
                }
            }
        case .discoverCodexFromCCSwitch:
            confirmation = nil
            onDiscoverCodex()
        }
    }
}
