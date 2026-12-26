import AppKit
import BruceAppCore
import BruceOnboardingCore
import Foundation

@MainActor
extension SubscriptionService {
    /// 静默只读探测本机 Antigravity 2.40+ 统一会话与旧槽, 更新活跃邮箱、未收录发现与 agy 版本状态 (零弹窗).
    func refreshGoogleOneLocalState() {
        let home = homeURL
        let storedIDs = Set((model.providerAccountSummaries[.googleOne] ?? []).map(\.accountID))
        let ignored = model.googleOneIgnoredEmails

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let probe = GoogleOneKeychainProbe(homeURL: home)
            let result = probe.probeActiveLogin()
            let unmanaged = GoogleOneKeychainProbe.detectUnmanagedAccount(
                probe: result,
                storedAccountIDs: storedIDs,
                ignoredEmails: ignored
            )
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.setGoogleOneLocalState(
                    activeEmail: result.activeEmail,
                    unmanagedLogin: unmanaged,
                    agySupported: result.agySupportsNoBrowser
                )
                self.onGoogleOneActiveEmailChanged?(result.activeEmail)
            }
        }
    }

    /// 判定指定 Google One AI accountID 是否为当前本机活跃账号.
    func isGoogleOneActiveAccount(accountID: String) -> Bool {
        guard let activeEmail = model.googleOneActiveEmail?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !activeEmail.isEmpty else {
            return false
        }
        let store = accountStore(for: .googleOne)
        guard let record = try? store.loadRecord(for: accountID),
              let cred = GoogleOneStoredCredential.parseStoredJSON(record.credentialJSON) else {
            return false
        }
        return cred.email.lowercased() == activeEmail
    }

    /// 收录设置中心 S2 虚线卡发现的本机未收录 Antigravity 登录态.
    func collectUnmanagedGoogleOneAccount(completion: @escaping (Bool) -> Void = { _ in }) {
        guard let candidate = model.googleOneUnmanagedLogin else {
            completion(false)
            return
        }
        saveGoogleOneCredential(candidate, completion: completion)
    }

    /// 忽略当前发现的本机未收录 Antigravity 登录态 (隐藏虚线卡).
    func ignoreUnmanagedGoogleOneAccount() {
        guard let email = model.googleOneUnmanagedLogin?.email else { return }
        model.ignoreGoogleOneUnmanagedEmail(email)
    }

    /// 从本机 Antigravity 钥匙串主动导入当前活跃账号 (零弹窗).
    func importGoogleOneFromLocalKeychain(completion: @escaping (Bool) -> Void = { _ in }) {
        model.setBusySubscription(true, for: .googleOne)
        model.setSettingsError(nil, for: .googleOne)
        let home = homeURL

        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                GoogleOneKeychainProbe(homeURL: home).probeActiveLogin()
            }.value
            guard let self else {
                completion(false)
                return
            }
            self.model.setBusySubscription(false, for: .googleOne)
            guard let active = result.activeCredential else {
                self.model.setSettingsError(
                    "未检测到本机 Antigravity 登录态，请先通过 agy login --no-browser 登录",
                    for: .googleOne
                )
                completion(false)
                return
            }
            self.saveGoogleOneCredential(active, completion: completion)
        }
    }

    /// 通过粘贴 `go-keyring-base64:...` 或 JSON 会话导入 Google One AI 账号 (零硬编码密钥).
    func importGoogleOneFromPaste(
        _ rawText: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = GoogleOneStoredCredential.decodeKeychainSecret(
            trimmed,
            service: GoogleOneStoredCredential.unifiedServiceName,
            account: "default"
        ) else {
            model.setSettingsError("未能解析 Google One AI 会话内容，请核对 JSON 或 go-keyring-base64 文本", for: .googleOne)
            completion(false)
            return
        }
        saveGoogleOneCredential(parsed, completion: completion)
    }

    /// 校验 agy >= 1.5.28 (--no-browser) 后打开系统终端执行 `agy login --no-browser`,
    /// 彻底避免在 Bruce 内硬编码任何 Google OAuth 密钥.
    func launchGoogleOneAgyLoginInTerminal() {
        model.setSettingsError(nil, for: .googleOne)
        let home = homeURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let probe = GoogleOneKeychainProbe(homeURL: home)
            let supported = probe.probeAgySupportsNoBrowser()
            DispatchQueue.main.async {
                guard let self else { return }
                guard supported else {
                    self.model.setSettingsError(
                        "未检测到支持 --no-browser 的 agy CLI（需 >= 1.5.28），请升级后重试",
                        for: .googleOne
                    )
                    return
                }
                let script = #"tell application "Terminal" to do script "agy login --no-browser""#
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                do {
                    try process.run()
                    self.model.postSettingsToast("已在终端启动 agy login --no-browser，登录完成后点击「从本机导入」", tone: .ok)
                } catch {
                    self.model.setSettingsError("无法拉起终端，请手动执行 agy login --no-browser", for: .googleOne)
                }
            }
        }
    }

    /// 人工显式触发的安全零弹窗钥匙串切号 (借鉴 cc-switch 范式, T63-2 / T64-3 共用).
    func switchGoogleOneAccount(
        accountID: String,
        completion: @escaping (Result<String, Error>) -> Void = { _ in }
    ) {
        guard model.googleOneSwitchingAccountID == nil else {
            return
        }
        let store = accountStore(for: .googleOne)
        guard let record = try? store.loadRecord(for: accountID),
              let target = GoogleOneStoredCredential.parseStoredJSON(record.credentialJSON) else {
            let error = GoogleOneSwitchError.invalidTargetPayload
            model.setSettingsError(error.description, for: .googleOne)
            completion(.failure(error))
            return
        }

        let index = (try? store.loadIndex()) ?? ProviderAccountIndex()
        let storedIDs = Set(index.accounts.map(\.accountID))
        var knownRefreshTokens: [String: String] = [:]
        for entry in index.accounts {
            if let existingRecord = try? store.loadRecord(for: entry.accountID),
               let parsed = GoogleOneStoredCredential.parseStoredJSON(existingRecord.credentialJSON),
               let rt = parsed.refreshToken, !rt.isEmpty {
                knownRefreshTokens[entry.accountID] = rt
            }
        }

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

        let switchService = GoogleOneAccountSwitchService(
            homeURL: homeURL,
            appSupportURL: appSupportURL,
            usageQueryGate: googleOneUsageQueryGate
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.model.setGoogleOneSwitchingAccountID(nil) }

            do {
                let receipt = try await switchService.switchAccount(
                    to: target,
                    knownStoredAccountIDs: storedIDs,
                    knownRefreshTokens: knownRefreshTokens
                )
                self.model.setGoogleOneActiveEmail(receipt.activeEmail)
                self.onGoogleOneActiveEmailChanged?(receipt.activeEmail)
                self.refreshGoogleOneLocalState()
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
        _ credential: GoogleOneStoredCredential,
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
            refreshGoogleOneLocalState()
            completion(true)
        } catch {
            model.setSettingsError("保存 Google One AI 账号失败: \(error.localizedDescription)", for: .googleOne)
            completion(false)
        }
    }
}
