import BruceAppCore
import BruceOnboardingCore
import Foundation

@MainActor
extension SubscriptionService {
    /// Grok Bot (T40, design/02 规则 18): 独立浏览器 PKCE OAuth 登录新账号 (用户点击触发).
    ///
    /// 本地生成 PKCE `verifier`/`challenge` 与 UUID, 拉起系统浏览器访问官方
    /// `cursor.com/loginDeepControl?redirectTarget=cli`, 后台轮询 `api2.cursor.sh/auth/poll`.
    /// 授权成功后按 `sha256(sub)` 前 16 位派生的账号键 upsert 至 Bruce 本机凭据文件
    /// (同账号重登保留 T18 自定义名, 异账号多账号并存); 全程不触碰客户端文件与钥匙串.
    func loginGrokBotNewAccount() {
        grokBotLoginTask?.cancel()
        model.setBusySubscription(true, for: .grokBot)
        model.setSettingsError(nil)

        let session = GrokBotPKCEFlow.makeSession()
        grokBotLogin = GrokBotLoginPresentation(
            loginURL: session.loginURL,
            stage: .waitingAuthorization
        )
        openInBrowser(session.loginURL)

        grokBotLoginTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.model.setBusySubscription(false, for: .grokBot) }

            let account: GrokBotLoginAccount
            switch await GrokBotPKCEFlow.pollUntilAuthorized(session: session) {
            case .failure(let error):
                if error == .cancelled {
                    self.grokBotLogin = nil
                } else {
                    self.finishGrokBotLogin(with: error)
                }
                return
            case .success(let parsed):
                account = parsed
            }

            self.grokBotLogin?.stage = .finishing
            let store = self.accountStore(for: .grokBot)
            guard self.saveProviderAccountCredential(
                for: .grokBot,
                accountID: account.accountID,
                credentialJSON: account.credentialJSON
            ) else {
                self.grokBotLogin = nil
                return
            }
            self.model.setProviderAccountSummaries((try? store.summaries()) ?? [], for: .grokBot)
            self.model.setSubscriptionCredentialConfigured(true, for: .grokBot)
            self.finishVerification(.grokBot, status: .ok)
            guard self.grokBotLogin != nil else { return }
            self.grokBotLogin?.stage = .succeeded
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.grokBotLogin = nil
        }
    }

    /// 取消进行中的 Grok Bot PKCE 登录并收起展示.
    func cancelGrokBotLogin() {
        grokBotLoginTask?.cancel()
        grokBotLoginTask = nil
        grokBotLogin = nil
        model.setBusySubscription(false, for: .grokBot)
    }

    /// 重新打开 Grok Bot 官方登录页 (用户误关浏览器时点击).
    func reopenGrokBotLoginPage() {
        guard let url = grokBotLogin?.loginURL else { return }
        openInBrowser(url)
    }

    /// Grok Bot 轮询失败的统一收尾, 均 fail-closed.
    private func finishGrokBotLogin(with error: DeviceAuthError) {
        switch error {
        case .authorizationExpired:
            grokBotLogin?.stage = .timedOut
        case .authorizationDenied:
            grokBotLogin?.stage = .failed("授权被拒绝")
        case .networkUnreachable:
            grokBotLogin?.stage = .failed("网络不可达, 请检查网络后重试")
        case .httpError(let code):
            grokBotLogin?.stage = .failed("服务返回 HTTP \(code)")
        case .invalidResponse(let detail):
            grokBotLogin?.stage = .failed(detail)
        case .cancelled:
            grokBotLogin = nil
        }
    }
}
