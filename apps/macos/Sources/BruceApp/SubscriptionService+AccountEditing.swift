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
        let newKey = rawAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let newSecret = rawSecretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let workspace = rawWorkspaceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let paste = rawCLIPaste.trimmingCharacters(in: .whitespacesAndNewlines)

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

        switch provider {
        case .codex, .grokBot, .googleOne, .codebuddy:
            applyLabelChangeIfNeeded(provider: provider, accountID: accountID, label: label)
            model.postSettingsToast("已保存账号配置", tone: .ok)
            completion(true)

        case .claude:
            if !paste.isEmpty {
                importClaudeFromPaste(paste) { [weak self] ok in
                    guard let self, ok else { completion(false); return }
                    let newID = Self.claudeAccessToken(from: paste)
                        .map { ProviderAccountIDGenerator.claudeAccountID(accessToken: $0) }
                        ?? self.latestAccountID(for: .claude)
                        ?? accountID
                    self.replaceOldAccountIfMoved(provider: .claude, oldID: accountID, newID: newID)
                    self.applyLabelChangeIfNeeded(provider: .claude, accountID: newID, label: label)
                    self.model.postSettingsToast("已保存账号配置", tone: .ok)
                    completion(true)
                }
            } else {
                applyLabelChangeIfNeeded(provider: .claude, accountID: accountID, label: label)
                model.postSettingsToast("已保存账号配置", tone: .ok)
                completion(true)
            }

        case .grok:
            if !paste.isEmpty {
                importGrokFromPaste(paste) { [weak self] ok in
                    guard let self, ok else { completion(false); return }
                    let newID = self.latestAccountID(for: .grok) ?? accountID
                    self.replaceOldAccountIfMoved(provider: .grok, oldID: accountID, newID: newID)
                    self.applyLabelChangeIfNeeded(provider: .grok, accountID: newID, label: label)
                    self.model.postSettingsToast("已保存账号配置", tone: .ok)
                    completion(true)
                }
            } else {
                applyLabelChangeIfNeeded(provider: .grok, accountID: accountID, label: label)
                model.postSettingsToast("已保存账号配置", tone: .ok)
                completion(true)
            }

        case .zhipu:
            let baseURL = zhipuSiteIsCN
                ? "https://open.bigmodel.cn/api/paas/v4"
                : "https://api.z.ai/api/paas/v4"
            let existing = existingZhipuCredentials(accountID: accountID)
            let effectiveKey = newKey.isEmpty ? (existing?.key ?? "") : newKey
            let siteChanged = existing.map { $0.baseURL != baseURL } ?? false
            if !newKey.isEmpty || siteChanged {
                guard !effectiveKey.isEmpty else {
                    model.setSettingsError("未读取到原有 API Key，请输入新密钥", for: .zhipu)
                    completion(false)
                    return
                }
                let targetID = ProviderAccountIDGenerator.zhipuAccountID(apiKey: effectiveKey)
                saveAndVerifyZhipu(apiKey: effectiveKey, baseURL: baseURL) { [weak self] ok in
                    guard let self, ok else { completion(false); return }
                    self.replaceOldAccountIfMoved(provider: .zhipu, oldID: accountID, newID: targetID)
                    self.applyLabelChangeIfNeeded(provider: .zhipu, accountID: targetID, label: label)
                    self.model.postSettingsToast("已保存账号配置", tone: .ok)
                    completion(true)
                }
            } else {
                applyLabelChangeIfNeeded(provider: .zhipu, accountID: accountID, label: label)
                model.postSettingsToast("已保存账号配置", tone: .ok)
                completion(true)
            }

        case .opencodeGo:
            let existing = existingOpenCodeCredentials(accountID: accountID)
            let effectiveKey = newKey.isEmpty ? (existing?.apiKey ?? "") : newKey
            let workspaceChanged = (existing?.workspaceId ?? "") != workspace
            if !newKey.isEmpty || workspaceChanged {
                guard !effectiveKey.isEmpty else {
                    model.setSettingsError("未读取到原有 API Key，请输入新密钥", for: .opencodeGo)
                    completion(false)
                    return
                }
                let targetID = ProviderAccountIDGenerator.opencodeGoAccountID(apiKey: effectiveKey)
                saveAndVerifyOpenCodeGo(apiKey: effectiveKey, workspaceId: workspace) { [weak self] ok in
                    guard let self, ok else { completion(false); return }
                    self.replaceOldAccountIfMoved(provider: .opencodeGo, oldID: accountID, newID: targetID)
                    self.applyLabelChangeIfNeeded(provider: .opencodeGo, accountID: targetID, label: label)
                    self.model.postSettingsToast("已保存账号配置", tone: .ok)
                    completion(true)
                }
            } else {
                applyLabelChangeIfNeeded(provider: .opencodeGo, accountID: accountID, label: label)
                model.postSettingsToast("已保存账号配置", tone: .ok)
                completion(true)
            }

        case .volcengine:
            if !newKey.isEmpty || !newSecret.isEmpty {
                let existing = existingVolcengineCredentials(accountID: accountID)
                let effectiveAK = newKey.isEmpty ? (existing?.ak ?? "") : newKey
                let effectiveSK = newSecret.isEmpty ? (existing?.sk ?? "") : newSecret
                guard !effectiveAK.isEmpty, !effectiveSK.isEmpty else {
                    model.setSettingsError("请同时提供有效的 Access Key 与 Secret Key", for: .volcengine)
                    completion(false)
                    return
                }
                let targetID = ProviderAccountIDGenerator.volcengineAccountID(accessKey: effectiveAK)
                saveAndVerifyVolcengine(accessKey: effectiveAK, secretKey: effectiveSK) { [weak self] ok in
                    guard let self, ok else { completion(false); return }
                    self.replaceOldAccountIfMoved(provider: .volcengine, oldID: accountID, newID: targetID)
                    self.applyLabelChangeIfNeeded(provider: .volcengine, accountID: targetID, label: label)
                    self.model.postSettingsToast("已保存账号配置", tone: .ok)
                    completion(true)
                }
            } else {
                applyLabelChangeIfNeeded(provider: .volcengine, accountID: accountID, label: label)
                model.postSettingsToast("已保存账号配置", tone: .ok)
                completion(true)
            }

        case .kimi, .deepseek, .stepfun, .cline, .ollama, .jev:
            if !newKey.isEmpty {
                saveSimpleAPIKeyReplacement(
                    provider: provider,
                    oldAccountID: accountID,
                    newKey: newKey,
                    label: label,
                    completion: completion
                )
            } else {
                applyLabelChangeIfNeeded(provider: provider, accountID: accountID, label: label)
                model.postSettingsToast("已保存账号配置", tone: .ok)
                completion(true)
            }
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
        switch id {
        case .kimi:
            return ProviderConnectionVerifier.verifyKimiAPIKey(record.credentialJSON)
        case .deepseek:
            return await verifier.verifyDeepSeek(apiKey: record.credentialJSON, session: nil)
        case .volcengine:
            guard case let .akSk(ak, sk) = StoredCredentialParser.parse(
                provider: .volcengine, credentialJSON: record.credentialJSON
            ) else {
                model.setSettingsError("火山引擎凭证形态不兼容，请重新填写 AK/SK", for: .volcengine)
                return nil
            }
            return ProviderConnectionVerifier.verifyVolcengineCredentials(accessKey: ak, secretKey: sk)
        case .zhipu:
            guard case let .zhipu(key, base) = StoredCredentialParser.parse(
                provider: .zhipu, credentialJSON: record.credentialJSON
            ) else {
                model.setSettingsError("Z.ai 凭证形态不兼容，请重新填写 API Key", for: .zhipu)
                return nil
            }
            return ProviderConnectionVerifier.verifyZhipuCredentials(apiKey: key, baseURL: base)
        case .claude:
            switch SubscriptionCredentialEvaluator.claudeStatus(of: record.credentialJSON, now: Date()) {
            case .valid, .refreshPending: return .ok
            case .expired: return .needsRelogin
            case .missing, .malformed:
                model.setSettingsError("Claude 凭证无效，请重新同步或粘贴", for: .claude)
                return nil
            }
        case .grok:
            switch SubscriptionCredentialEvaluator.grokStatus(of: record.credentialJSON, now: Date()) {
            case .valid, .refreshPending: return .ok
            case .expired: return .needsRelogin
            case .missing, .malformed:
                model.setSettingsError("Grok 凭证无效，请重新同步或粘贴", for: .grok)
                return nil
            }
        case .grokBot:
            switch SubscriptionCredentialEvaluator.grokBotStatus(of: record.credentialJSON, now: Date()) {
            case .valid, .refreshPending: return .ok
            case .expired: return .needsRelogin
            case .missing, .malformed:
                model.setSettingsError("Grok Bot 凭证无效，请重新通过浏览器登录", for: .grokBot)
                return nil
            }
        case .opencodeGo:
            switch SubscriptionCredentialEvaluator.opencodeGoStatus(of: record.credentialJSON) {
            case .valid, .refreshPending: return .ok
            case .expired: return .needsRelogin
            case .missing, .malformed:
                model.setSettingsError("OpenCode 凭证不完整，请重新填写", for: .opencodeGo)
                return nil
            }
        case .stepfun:
            guard let apiKey = StepFunCredential.apiKey(from: record.credentialJSON) else {
                purgeLegacyStepFunCredentials()
                return .needsRelogin
            }
            return await verifier.verifyStepFun(apiKey: apiKey)
        case .cline:
            let key: String
            if case let .apiKey(parsed) = StoredCredentialParser.parse(
                provider: .cline, credentialJSON: record.credentialJSON
            ) {
                key = parsed
            } else {
                key = record.credentialJSON
            }
            return ProviderConnectionVerifier.verifyClineAPIKey(key)
        case .ollama:
            guard case let .apiKey(key) = StoredCredentialParser.parse(
                provider: .ollama, credentialJSON: record.credentialJSON
            ) else {
                model.setSettingsError("Ollama 凭证形态不兼容，请重新填写 API Key", for: .ollama)
                return nil
            }
            return await verifier.verifyOllama(apiKey: key)
        case .jev:
            let key: String
            if case let .apiKey(parsed) = StoredCredentialParser.parse(
                provider: .jev, credentialJSON: record.credentialJSON
            ) {
                key = parsed
            } else {
                key = record.credentialJSON
            }
            return ProviderConnectionVerifier.verifyJevAPIKey(key)
        case .codex:
            return nil
        case .googleOne:
            guard let snapshot = GoogleOneStoredCredential.parseStoredJSON(record.credentialJSON),
                  snapshot.isSwitchable else {
                return .needsRelogin
            }
            return .ok
        case .codebuddy:
            // T66: 无持久记录, 由 reverify 的零配置本地探测分支承担.
            return nil
        }
    }

    private func saveSimpleAPIKeyReplacement(
        provider: SubscriptionProviderID,
        oldAccountID: String,
        newKey: String,
        label: String,
        completion: @escaping (Bool) -> Void
    ) {
        let onDone: (String) -> ((Bool) -> Void) = { [weak self] targetID in
            { ok in
                guard let self, ok else { completion(false); return }
                self.replaceOldAccountIfMoved(provider: provider, oldID: oldAccountID, newID: targetID)
                self.applyLabelChangeIfNeeded(provider: provider, accountID: targetID, label: label)
                self.model.postSettingsToast("已保存账号配置", tone: .ok)
                completion(true)
            }
        }
        switch provider {
        case .kimi:
            let targetID = ProviderAccountIDGenerator.kimiAccountID(apiKey: newKey)
            saveAndVerifyKimi(apiKey: newKey, completion: onDone(targetID))
        case .deepseek:
            let targetID = ProviderAccountIDGenerator.deepseekAccountID(apiKey: newKey)
            saveAndVerifyDeepSeek(apiKey: newKey, completion: onDone(targetID))
        case .stepfun:
            let targetID = ProviderAccountIDGenerator.stepfunAccountID(apiKey: newKey)
            saveAndVerifyStepFun(apiKey: newKey, completion: onDone(targetID))
        case .cline:
            let targetID = ProviderAccountIDGenerator.clineAccountID(apiKey: newKey)
            saveAndVerifyCline(apiKey: newKey, completion: onDone(targetID))
        case .ollama:
            let targetID = ProviderAccountIDGenerator.ollamaAccountID(apiKey: newKey)
            saveAndVerifyOllama(apiKey: newKey, completion: onDone(targetID))
        case .jev:
            let targetID = ProviderAccountIDGenerator.jevAccountID(apiKey: newKey)
            saveAndVerifyJev(apiKey: newKey, balance: nil, completion: onDone(targetID))
        default:
            completion(false)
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

    private func existingZhipuCredentials(accountID: String) -> (key: String, baseURL: String)? {
        guard let record = try? accountStore(for: .zhipu).loadRecord(for: accountID),
              case let .zhipu(key, base) = StoredCredentialParser.parse(
                  provider: .zhipu, credentialJSON: record.credentialJSON
              ) else {
            return nil
        }
        return (key, base)
    }

    private func existingOpenCodeCredentials(accountID: String) -> (apiKey: String, workspaceId: String)? {
        guard let record = try? accountStore(for: .opencodeGo).loadRecord(for: accountID),
              let data = record.credentialJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apiKey = (dict["apiKey"] as? String) ?? (dict["api_key"] as? String),
              !apiKey.isEmpty else {
            return nil
        }
        let workspace = (dict["workspaceId"] as? String) ?? ""
        return (apiKey, workspace)
    }

    private func existingVolcengineCredentials(accountID: String) -> (ak: String, sk: String)? {
        guard let record = try? accountStore(for: .volcengine).loadRecord(for: accountID),
              case let .akSk(ak, sk) = StoredCredentialParser.parse(
                  provider: .volcengine, credentialJSON: record.credentialJSON
              ) else {
            return nil
        }
        return (ak, sk)
    }
}
