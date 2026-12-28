import BruceAppCore
import BruceOnboardingCore
import Foundation

// MARK: - C288 账号级脱敏配置读取、原地编辑与单账号校验

@MainActor
extension SubscriptionService {
    /// 读取指定账号的非敏感配置摘要 (供「配置账号」编辑页展示, 严禁暴露明文密钥).
    func accountCredentialPreview(
        for id: SubscriptionProviderID,
        accountID: String
    ) -> AccountCredentialPreview {
        guard keychainAccessConfigured else { return AccountCredentialPreview() }
        if id == .codex {
            if let record = try? codexStore.loadRecord(for: accountID) {
                return AccountCredentialPreview.from(codexRecord: record)
            }
            if let index = try? codexStore.loadIndex(),
               let entry = index.entry(for: accountID) {
                return AccountCredentialPreview(
                    oauthIdentity: entry.email.flatMap(AccountCredentialPreview.maskEmail)
                        ?? String(entry.accountID.prefix(8))
                )
            }
            return AccountCredentialPreview(oauthIdentity: String(accountID.prefix(8)))
        }

        let store = accountStore(for: id)
        if let record = try? store.loadRecord(for: accountID) {
            return AccountCredentialPreview.from(provider: id, record: record)
        }
        return AccountCredentialPreview()
    }

    /// 新建 API Key 账号后若用户填写了自定义名称, 立即写入该账号标签.
    func applyCustomLabelForNewAccount(
        provider: SubscriptionProviderID,
        accountID: String,
        label: String
    ) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        renameAccount(accountID: accountID, from: provider, label: trimmed)
    }

    /// 原地编辑已配置账号: 支持改名、留空保留原密钥、修改 Z.ai 站点或 OpenCode Workspace ID、
    /// 以及输入新密钥/粘贴新凭证替换原账号凭据.
    func updateAccountConfiguration(
        provider: SubscriptionProviderID,
        accountID: String,
        label rawLabel: String,
        newAPIKey rawAPIKey: String,
        newSecretKey rawSecretKey: String,
        workspaceId rawWorkspaceId: String,
        zhipuSiteIsCN: Bool,
        cliPaste rawCLIPaste: String,
        completion: @escaping (Bool) -> Void
    ) {
        let label = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        // 先校验名称合法性 (非空且无冲突), 避免凭据已改但改名失败.
        if !label.isEmpty {
            if let validationError = validateRenameCandidate(
                provider: provider,
                accountID: accountID,
                label: label
            ) {
                model.setSettingsError(validationError, for: provider)
                completion(false)
                return
            }
        }

        // 换了密钥时账号标识随之改变: 先移除旧账号, 再处理名称.
        func finish(_ newID: String) {
            replaceOldAccountIfMoved(provider: provider, oldID: accountID, newID: newID)
            applyLabelChangeIfNeeded(provider: provider, accountID: newID, label: label)
            model.postSettingsToast("已保存账号配置", tone: .ok)
            completion(true)
        }

        if let form = ProviderRegistry.descriptor(for: provider).apiKeyForm {
            let stored = try? accountStore(for: provider).loadRecord(for: accountID)
            switch form.merge(stored?.credentialJSON, APIKeyForm.Edit(
                key: rawAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
                secret: rawSecretKey.trimmingCharacters(in: .whitespacesAndNewlines),
                workspaceID: rawWorkspaceId.trimmingCharacters(in: .whitespacesAndNewlines),
                zhipuSiteIsCN: zhipuSiteIsCN
            )) {
            case .unchanged:
                finish(accountID)
            case .incomplete(let message):
                model.setSettingsError(message, for: provider)
                completion(false)
            case .save(let values):
                saveAndVerifyAPIKey(provider, values: values) { newID in
                    if let newID { finish(newID) } else { completion(false) }
                }
            }
            return
        }

        let paste = rawCLIPaste.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !paste.isEmpty, provider == .claude || provider == .grok else {
            finish(accountID)
            return
        }
        importFromPaste(provider, paste: paste) { [self] ok in
            guard ok else {
                completion(false)
                return
            }
            let pastedID = provider == .claude
                ? Self.claudeAccessToken(from: paste).map(ProviderAccountIDGenerator.claudeAccountID)
                : nil
            finish(pastedID ?? latestAccountID(for: provider) ?? accountID)
        }
    }

    /// 校验单个账号凭据 (供编辑页「校验此账号」与顶栏校验入口使用).
    func verifyAccount(accountID: String, from id: SubscriptionProviderID) async {
        if id == .codex {
            guard publishCodexSummaryFromIndex() else { return }
            await publishCodexAccountStatuses()
            onProviderVerified?(.codex)
            model.postSettingsToast("已刷新 Codex 账号状态", tone: .ok)
            return
        }
        let store = accountStore(for: id)
        guard let record = try? store.loadRecord(for: accountID) else {
            await reverify(id)
            return
        }
        model.setBusySubscription(true, for: id)
        defer { model.setBusySubscription(false, for: id) }

        let status = await verifyRecord(record, for: id)
        if let status {
            if status == .ok {
                try? store.updateAuthorizationState(.connected, for: accountID)
                if let summaries = try? store.summaries() {
                    model.setProviderAccountSummaries(summaries, for: id)
                }
                model.postSettingsToast("\(id.displayName) 凭据校验通过", tone: .ok)
            } else if status == .needsRelogin {
                try? store.updateAuthorizationState(.needsReauthorization, for: accountID)
                if let summaries = try? store.summaries() {
                    model.setProviderAccountSummaries(summaries, for: id)
                }
            }
            finishVerification(id, status: status, preserveEnabled: id == .googleOne)
        }
    }

    /// 服务顶栏无框校验按钮入口: 复用既有 reverify 并在通过时弹出轻量 Toast.
    func verifyProviderCredentials(_ id: SubscriptionProviderID) async {
        if id == .codex {
            guard publishCodexSummaryFromIndex() else { return }
            await publishCodexAccountStatuses()
            onProviderVerified?(.codex)
            model.postSettingsToast("已刷新 Codex 账号状态", tone: .ok)
            return
        }
        await reverify(id)
        if model.subscriptionProviders[id]?.verificationStatus == .ok {
            model.postSettingsToast("\(id.displayName) 凭据校验通过", tone: .ok)
        }
    }

    // MARK: - Private Helpers

    private func verifyRecord(
        _ record: ProviderAccountRecord,
        for id: SubscriptionProviderID
    ) async -> SubscriptionVerificationStatus? {
        if id == .stepfun, StepFunCredential.isLegacy(record.credentialJSON) {
            purgeLegacyStepFunCredentials()
        }
        switch ProviderRegistry.descriptor(for: id).credential.check(record.credentialJSON) {
        case .status(let status):
            return status
        case .online(let request):
            return await request(verifier)
        case .unusable(let message):
            model.setSettingsError(message, for: id)
            return nil
        case .unsupported:
            return nil
        }
    }

    private func validateRenameCandidate(
        provider: SubscriptionProviderID,
        accountID: String,
        label: String
    ) -> String? {
        do {
            let valid = try ProviderAccountNaming.validateLabel(label)
            let candidate = ProviderAccountNaming.compose(provider: provider, label: valid)
            guard ProviderAccountNaming.fitsCollectorLimit(candidate) else {
                return ProviderAccountNamingError.tooLong.message
            }
            let existing: [String]
            let current: String?
            if provider == .codex {
                existing = model.codexAccountStatuses.map(\.displayName)
                current = model.codexAccountStatuses.first(where: { $0.accountID == accountID })?.displayName
            } else {
                let summaries = model.providerAccountSummaries[provider] ?? []
                existing = summaries.map(\.displayName)
                current = summaries.first(where: { $0.accountID == accountID })?.displayName
            }
            if ProviderAccountNaming.isDuplicate(
                candidate,
                provider: provider,
                existingDisplayNames: existing,
                excludingDisplayName: current
            ) {
                return ProviderAccountNamingError.duplicate.message
            }
            return nil
        } catch let error as ProviderAccountNamingError {
            return error.message
        } catch {
            return "账号名称无效"
        }
    }

    private func applyLabelChangeIfNeeded(
        provider: SubscriptionProviderID,
        accountID: String,
        label: String
    ) {
        let currentDisplay: String?
        if provider == .codex {
            currentDisplay = model.codexAccountStatuses
                .first(where: { $0.accountID == accountID })?.displayName
        } else {
            currentDisplay = (model.providerAccountSummaries[provider] ?? [])
                .first(where: { $0.accountID == accountID })?.displayName
        }
        let currentLabel = currentDisplay.map {
            SubscriptionSettingsPolicy.compactAccountName(from: $0, provider: provider)
        } ?? ""
        guard !label.isEmpty, label != currentLabel else { return }
        renameAccount(accountID: accountID, from: provider, label: label)
    }

    private func replaceOldAccountIfMoved(
        provider: SubscriptionProviderID,
        oldID: String,
        newID: String
    ) {
        guard oldID != newID, provider != .codex else { return }
        let store = accountStore(for: provider)
        try? store.removeAccount(accountID: oldID)
        if let summaries = try? store.summaries() {
            model.setProviderAccountSummaries(summaries, for: provider)
        }
    }

    private func latestAccountID(for provider: SubscriptionProviderID) -> String? {
        let store = accountStore(for: provider)
        return (try? store.loadIndex())?.accounts.last?.accountID
    }
}
