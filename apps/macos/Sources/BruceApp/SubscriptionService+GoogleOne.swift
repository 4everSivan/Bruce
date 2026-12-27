import BruceAppCore
import BruceOnboardingCore
import Foundation

@MainActor
extension SubscriptionService {
    func refreshGoogleOneLocalState() {
        guard !model.busySubscriptionProviders.contains(.googleOne) else { return }
        googleOneProbeGeneration += 1
        let generation = googleOneProbeGeneration
        let cli = GoogleOneCLI(homeURL: homeURL)
        Task { [weak self] in
            let state = await Task.detached { cli.status() }.value
            guard let self, generation == self.googleOneProbeGeneration else { return }
            self.publishGoogleOne(state)
        }
    }

    private func publishGoogleOne(_ state: GoogleOneLoginState) {
        let candidate = state.identity.flatMap { identity -> GoogleOneIdentity? in
            guard !model.googleOneIgnoredEmails.contains(identity.email),
                  !(model.providerAccountSummaries[.googleOne] ?? []).contains(where: {
                      $0.accountID == identity.accountID
                  }) else { return nil }
            return identity
        }
        model.setGoogleOneLocalState(
            activeEmail: state.identity?.email,
            unmanagedLogin: candidate,
            agySupported: state != .unsupported && state != .unavailable && state != .unidentified
        )
        onGoogleOneActiveEmailChanged?(state.identity?.email)
    }

    func isGoogleOneActiveAccount(accountID: String) -> Bool {
        guard let email = model.googleOneActiveEmail else { return false }
        return ProviderAccountIDGenerator.googleOneAccountID(email: email) == accountID
    }

    func collectUnmanagedGoogleOneAccount(completion: @escaping (Bool) -> Void = { _ in }) {
        guard let candidate = model.googleOneUnmanagedLogin else { return completion(false) }
        importGoogleOneFromCLI(expectedID: candidate.accountID, completion: completion)
    }

    func ignoreUnmanagedGoogleOneAccount() {
        guard let email = model.googleOneUnmanagedLogin?.email else { return }
        model.ignoreGoogleOneUnmanagedEmail(email)
    }

    func importGoogleOneFromCLI(
        expectedID: String? = nil,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        guard !model.busySubscriptionProviders.contains(.googleOne) else { return completion(false) }
        googleOneLoginStage = nil
        googleOneProbeGeneration += 1
        model.setBusySubscription(true, for: .googleOne)
        model.setSettingsError(nil, for: .googleOne)
        let cli = GoogleOneCLI(homeURL: homeURL)
        Task { [weak self] in
            let state = await Task.detached { cli.status() }.value
            guard let self else { return completion(false) }
            self.model.setBusySubscription(false, for: .googleOne)
            self.publishGoogleOne(state)
            guard let identity = state.identity else {
                self.model.setSettingsError(state.message, for: .googleOne)
                return completion(false)
            }
            guard expectedID == nil || identity.accountID == expectedID else {
                self.model.setSettingsError("当前登录已变化，请确认账号后重新收录", for: .googleOne)
                return completion(false)
            }
            self.saveGoogleOneIdentity(identity, completion: completion)
        }
    }

    /// 仅用户点击时启动一次官方登录。任务结束前保持互斥，避免取消后旧结果覆盖新请求。
    func loginGoogleOne(expectedID: String?) {
        guard googleOneLoginTask == nil, !model.busySubscriptionProviders.contains(.googleOne) else { return }
        googleOneProbeGeneration += 1
        model.setSettingsError(nil, for: .googleOne)
        model.setBusySubscription(true, for: .googleOne)
        googleOneLoginStage = .waitingAuthorization
        let cli = GoogleOneCLI(homeURL: homeURL)
        googleOneLoginTask = Task.detached(priority: .userInitiated) { [weak self] in
            let result = await cli.browserLogin(expectedID: expectedID) { [weak self] in
                await self?.confirmingGoogleOneLogin()
            }
            await self?.finishGoogleOneLogin(result)
        }
    }

    func cancelGoogleOneLogin() {
        googleOneLoginTask?.cancel()
        googleOneLoginStage = nil
    }

    private func confirmingGoogleOneLogin() {
        guard !Task.isCancelled, googleOneLoginStage != nil else { return }
        googleOneLoginStage = .finishing
    }

    private func finishGoogleOneLogin(_ result: GoogleOneBrowserLoginResult) {
        googleOneLoginTask = nil
        model.setBusySubscription(false, for: .googleOne)
        guard !Task.isCancelled, googleOneLoginStage != nil else { return }
        switch result {
        case .confirmed(let identity):
            publishGoogleOne(.signedIn(identity))
            saveGoogleOneIdentity(identity) { success in
                self.googleOneLoginStage = success ? .succeeded : nil
            }
        case .rejected(let state):
            publishGoogleOne(state)
            googleOneLoginStage = .failed(state.identity == nil
                ? state.message : "登录账号与当前账号不符，请选择原账号重新授权")
        case .failed:
            googleOneLoginStage = .failed("官方登录未完成，请重试")
        case .timedOut:
            googleOneLoginStage = .timedOut
        case .cancelled:
            googleOneLoginStage = nil
        }
    }

    func switchGoogleOneAccount(
        accountID: String,
        completion: @escaping (Result<String, Error>) -> Void = { _ in }
    ) {
        let error = GoogleOneSwitchError.managedByClient
        model.setSettingsError(error.description, for: .googleOne)
        completion(.failure(error))
    }

    private func saveGoogleOneIdentity(
        _ credential: GoogleOneIdentity,
        completion: @escaping (Bool) -> Void
    ) {
        addSubscriptionProvider(.googleOne)
        let store = accountStore(for: .googleOne)
        let existingDisplayNames = ((try? store.loadIndex())?.accounts ?? []).map(\.displayName)
        let preferredLabel = credential.defaultShortLabel
        let composedName = ProviderAccountNaming.compose(provider: .googleOne, label: preferredLabel)
        let displayName: String
        if !existingDisplayNames.contains(where: { $0.caseInsensitiveCompare(composedName) == .orderedSame }) {
            displayName = composedName
        } else {
            displayName = ProviderAccountNaming.defaultDisplayName(
                for: .googleOne,
                existingDisplayNames: existingDisplayNames
            )
        }

        do {
            try store.upsertAccount(
                accountID: credential.accountID,
                displayName: displayName,
                credentialJSON: credential.toStoredJSON()
            )
            try store.updateAuthorizationState(.connected, for: credential.accountID)
            model.setProviderAccountSummaries((try? store.summaries()) ?? [], for: .googleOne)
            model.setSubscriptionCredentialConfigured(true, for: .googleOne)
            publishGoogleOne(.signedIn(credential))
            completion(finishVerification(.googleOne, status: .ok))
        } catch {
            model.setSettingsError("保存 Google One AI 账号失败: \(error.localizedDescription)", for: .googleOne)
            completion(false)
        }
    }
}
