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

    func launchGoogleOneAgyLoginInTerminal() {
        let cli = GoogleOneCLI(homeURL: homeURL)
        Task { [weak self] in
            let state = await Task.detached { cli.status() }.value
            guard let self else { return }
            guard let executable = cli.executable, state == .signedOut || state.identity != nil else {
                self.model.setSettingsError(state.message, for: .googleOne)
                return
            }
            // Pass the resolved path as an AppleScript argument, never as script text.
            let script = """
            on run argv
                set agyPath to quoted form of (item 1 of argv)
                tell application "Terminal" to do script (agyPath & " login")
            end run
            """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script, executable]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [weak self] process in
                let ok = process.terminationStatus == 0
                Task { @MainActor in
                    if ok {
                        self?.model.postSettingsToast("请完成官方登录后点击「从本机 Antigravity 导入」", tone: .ok)
                    } else {
                        self?.model.setSettingsError("无法打开终端，请手动执行 agy login", for: .googleOne)
                    }
                }
            }
            do { try process.run() } catch {
                self.model.setSettingsError("无法打开终端，请手动执行 agy login", for: .googleOne)
            }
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
            finishVerification(.googleOne, status: .ok)
            publishGoogleOne(.signedIn(credential))
            completion(true)
        } catch {
            model.setSettingsError("保存 Google One AI 账号失败: \(error.localizedDescription)", for: .googleOne)
            completion(false)
        }
    }
}
