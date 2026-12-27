import BruceAppCore
import BruceOnboardingCore
import Foundation

@MainActor
extension SubscriptionService {
    func refreshGoogleOneLocalState() {
        guard !model.busySubscriptionProviders.contains(.googleOne) else { return }
        googleOneProbeGeneration += 1
        let generation = googleOneProbeGeneration
        let home = homeURL
        Task { [weak self] in
            let result = await Task.detached {
                let state = GoogleOneCLI(homeURL: home).status()
                let snapshots = GoogleOneKeychainProbe(homeURL: home).localSnapshots()
                return (state, snapshots)
            }.value
            guard let self, generation == self.googleOneProbeGeneration else { return }
            self.applyGoogleOneSnapshots(result.1, activeEmail: result.0.identity?.email)
            self.publishGoogleOne(result.0)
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

    /// 启动/探测时用本机钥匙串槽与 agy CLI 文件补齐或刷新已收录账号的凭据快照.
    private func applyGoogleOneSnapshots(
        _ snapshots: [GoogleOneStoredCredential],
        activeEmail: String?
    ) {
        guard !snapshots.isEmpty else { return }
        let store = accountStore(for: .googleOne)
        guard let index = try? store.loadIndex(), !index.accounts.isEmpty else { return }
        var changed = false
        let activeLower = activeEmail?.lowercased()
        for entry in index.accounts {
            guard let record = try? store.loadRecord(for: entry.accountID),
                  let identity = GoogleOneIdentity.parseStoredJSON(record.credentialJSON),
                  let snapshot = snapshots.first(where: { $0.accountID == identity.accountID })
            else { continue }
            let existing = GoogleOneStoredCredential.parseStoredJSON(record.credentialJSON)
            let isActive = snapshot.email == activeLower
            let newerAccess = existing?.refreshToken == snapshot.refreshToken
                && (existing?.expiryTimestamp ?? 0) < (snapshot.expiryTimestamp ?? 0)
            let rotatedActiveToken = isActive && existing?.refreshToken != snapshot.refreshToken
            guard existing == nil || newerAccess || rotatedActiveToken else { continue }
            if (try? store.upsertAccount(
                accountID: entry.accountID,
                displayName: entry.displayName,
                credentialJSON: snapshot.toStoredJSON()
            )) != nil {
                changed = true
            }
        }
        if changed {
            model.setProviderAccountSummaries((try? store.summaries()) ?? [], for: .googleOne)
        }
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
        let home = homeURL
        Task { [weak self] in
            let result = await Task.detached {
                let state = GoogleOneCLI(homeURL: home).status()
                let snapshot = state.identity.flatMap {
                    GoogleOneKeychainProbe(homeURL: home).readMatchingCredential(email: $0.email)
                }
                return (state, snapshot)
            }.value
            guard let self else { return completion(false) }
            self.model.setBusySubscription(false, for: .googleOne)
            self.publishGoogleOne(result.0)
            guard let identity = result.0.identity else {
                self.model.setSettingsError(result.0.message, for: .googleOne)
                return completion(false)
            }
            guard expectedID == nil || identity.accountID == expectedID else {
                self.model.setSettingsError("当前登录已变化，请确认账号后重新收录", for: .googleOne)
                return completion(false)
            }
            self.saveGoogleOneCredential(
                snapshot: result.1,
                identity: identity,
                completion: completion
            )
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
            let home = homeURL
            Task.detached(priority: .userInitiated) { [weak self] in
                let snapshot = GoogleOneKeychainProbe(homeURL: home)
                    .readMatchingCredential(email: identity.email)
                await MainActor.run {
                    self?.saveGoogleOneCredential(snapshot: snapshot, identity: identity) { success in
                        self?.googleOneLoginStage = success ? .succeeded : nil
                    }
                }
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

    /// 人工显式触发的 Google One AI 一键切号（设置中心「切换」与看板 SW-A 共用）.
    func switchGoogleOneAccount(
        accountID: String,
        completion: @escaping (Result<String, Error>) -> Void = { _ in }
    ) {
        guard model.googleOneSwitchingAccountID == nil else { return }
        let store = accountStore(for: .googleOne)
        guard let record = try? store.loadRecord(for: accountID),
              let identity = GoogleOneIdentity.parseStoredJSON(record.credentialJSON) else {
            let error = GoogleOneSwitchError.missingSnapshot
            model.setSettingsError(error.description, for: .googleOne)
            completion(.failure(error))
            return
        }
        let storedTarget = GoogleOneStoredCredential.parseStoredJSON(record.credentialJSON)

        let index = (try? store.loadIndex()) ?? ProviderAccountIndex()
        let storedIDs = Set(index.accounts.map(\.accountID))
        let knownRefreshTokens = Dictionary(
            index.accounts.compactMap { entry -> (String, String)? in
                guard let existing = try? store.loadRecord(for: entry.accountID),
                      let parsed = GoogleOneStoredCredential.parseStoredJSON(existing.credentialJSON),
                      let refresh = parsed.refreshToken, !refresh.isEmpty else { return nil }
                return (entry.accountID, refresh)
            },
            uniquingKeysWith: { _, latest in latest }
        )
        let shortName = SubscriptionSettingsPolicy.compactAccountName(
            from: record.displayName,
            provider: .googleOne
        )
        let appSupportURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first?.appendingPathComponent("Bruce")
            ?? homeURL.appendingPathComponent("Library/Application Support/Bruce")

        model.setGoogleOneSwitchingAccountID(accountID)
        model.setSettingsError(nil, for: .googleOne)
        googleOneProbeGeneration += 1
        let home = homeURL
        let switchService = GoogleOneAccountSwitchService(
            homeURL: home,
            appSupportURL: appSupportURL
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.model.setGoogleOneSwitchingAccountID(nil) }
            do {
                try await Task.detached(priority: .userInitiated) {
                    let resolved: GoogleOneStoredCredential
                    if let storedTarget, storedTarget.isSwitchable {
                        resolved = storedTarget
                    } else if let live = GoogleOneKeychainProbe(homeURL: home)
                        .readMatchingCredential(email: identity.email), live.isSwitchable {
                        resolved = live
                    } else {
                        throw GoogleOneSwitchError.missingSnapshot
                    }
                    _ = try switchService.switchAccount(
                        to: resolved,
                        knownStoredAccountIDs: storedIDs,
                        knownRefreshTokens: knownRefreshTokens
                    )
                }.value
                self.publishGoogleOne(.signedIn(identity))
                self.onGoogleOneActiveEmailChanged?(identity.email)
                self.onProviderVerified?(.googleOne)
                completion(.success(shortName))
            } catch {
                let message = (error as? GoogleOneSwitchError)?.description
                    ?? error.localizedDescription
                self.model.setSettingsError(message, for: .googleOne)
                completion(.failure(error))
            }
        }
    }

    private func saveGoogleOneCredential(
        snapshot: GoogleOneStoredCredential?,
        identity: GoogleOneIdentity,
        completion: @escaping (Bool) -> Void
    ) {
        addSubscriptionProvider(.googleOne)
        let store = accountStore(for: .googleOne)
        let existingDisplayNames = ((try? store.loadIndex())?.accounts ?? []).map(\.displayName)
        let preferredLabel = identity.defaultShortLabel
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
            let credentialJSON = snapshot?.toStoredJSON() ?? identity.toStoredJSON()
            try store.upsertAccount(
                accountID: identity.accountID,
                displayName: displayName,
                credentialJSON: credentialJSON
            )
            try store.updateAuthorizationState(.connected, for: identity.accountID)
            model.setProviderAccountSummaries((try? store.summaries()) ?? [], for: .googleOne)
            model.setSubscriptionCredentialConfigured(true, for: .googleOne)
            publishGoogleOne(.signedIn(identity))
            completion(finishVerification(.googleOne, status: .ok))
        } catch {
            model.setSettingsError("保存 Google One AI 账号失败: \(error.localizedDescription)", for: .googleOne)
            completion(false)
        }
    }
}
