import AppKit
import BruceAppCore
import BruceOnboardingCore
import Foundation

@MainActor
extension SubscriptionService {
    /// API Key 类服务的唯一保存入口 (C320): 按表单规则校验 → 写入本机凭据文件 → 状态迁移;
    /// 需要在线试查的服务在写入后发一次请求. 成功时回调账号标识, 否则回调 nil.
    func saveAndVerifyAPIKey(
        _ id: SubscriptionProviderID,
        values: APIKeyForm.Values,
        completion: @escaping (String?) -> Void = { _ in }
    ) {
        let descriptor = ProviderRegistry.descriptor(for: id)
        guard let form = descriptor.apiKeyForm else {
            completion(nil)
            return
        }
        let accountID: String
        let credentialJSON: String
        switch form.encode(values) {
        case .incomplete(let message):
            model.setSettingsError(message, for: id)
            completion(nil)
            return
        case .rejected(let status):
            finishVerification(id, status: status)
            completion(nil)
            return
        case let .ready(readyID, readyJSON):
            (accountID, credentialJSON) = (readyID, readyJSON)
        }

        func save() -> Bool {
            guard saveProviderAccountCredential(
                for: id, accountID: accountID, credentialJSON: credentialJSON
            ) else { return false }
            model.setSubscriptionCredentialConfigured(true, for: id)
            // 在线试查可能要几秒, 先让新账号出现在列表里.
            if let summaries = try? accountStore(for: id).summaries() {
                model.setProviderAccountSummaries(summaries, for: id)
            }
            return true
        }

        guard case .online(let request) = descriptor.credential.check(credentialJSON) else {
            // 完整额度试查由 Collector 运行时承担.
            guard save() else {
                completion(nil)
                return
            }
            finishVerification(id, status: .ok)
            completion(accountID)
            return
        }
        Task { @MainActor in
            model.setBusySubscription(true, for: id)
            defer { model.setBusySubscription(false, for: id) }
            if id == .stepfun { purgeLegacyStepFunCredentials() }
            guard save() else {
                completion(nil)
                return
            }
            let status = await request(verifier)
            finishVerification(id, status: status)
            completion(status == .ok ? accountID : nil)
        }
    }

    /// 火山引擎从 CC Switch 导入 (用户在确认对话框同意后调用).
    /// 只读 CC 数据库, 禁止任何写入.
    func importVolcengineFromCCSwitch(completion: @escaping (Bool) -> Void = { _ in }) {
        Task { @MainActor in
            model.setBusySubscription(true, for: .volcengine)
            defer { model.setBusySubscription(false, for: .volcengine) }
            let databaseURL = homeURL
            .appendingPathComponent(".cc-switch/cc-switch.db")
            let result = await ccSwitchImporter.importCredentials(
            databaseURL: databaseURL
            )
            switch result {
                case .failure(let error):
                model.setSettingsError(
                    "从 CC Switch 导入火山引擎失败: \(error.description)",
                    for: .volcengine
                )
                completion(false)
                case .success(let credentials):
                saveAndVerifyAPIKey(
                    .volcengine,
                    values: ["accessKey": credentials.accessKey, "secretKey": credentials.secretKey],
                    completion: { completion($0 != nil) }
                )
            }
        }
    }

    // MARK: - Claude / Grok 手动导入 (Phase 2/3)

    /// 粘贴导入的统一入口; 其余服务没有粘贴方式.
    func importFromPaste(
        _ id: SubscriptionProviderID, paste: String, completion: @escaping (Bool) -> Void
    ) {
        if id == .claude {
            importClaudeFromPaste(paste, completion: completion)
        } else if id == .grok {
            importGrokFromPaste(paste, completion: completion)
        } else {
            completion(false)
        }
    }

    /// Claude: 从本机 CLI 登录态只读导入 (C059: Keychain 静默优先 → 凭证文件回退,
    /// 与 cc-switch 读取序一致; 全程 UISkip 绝不弹窗).
    func importClaudeFromLocal(completion: @escaping (Bool) -> Void = { _ in }) {
        switch localProbe.claudeLocalCredentialForImport() {
            case .failure(let error):
                model.setSettingsError(
                    "Claude 本机凭证导入失败: \(error.description)", for: .claude
                )
                completion(false)
            case .success(let json):
                completion(saveClaudeOAuthJSON(json))
        }
    }

    /// Claude: 引导粘贴导入 (纯 token 或 claudeAiOauth 同构 JSON).
    func importClaudeFromPaste(_ paste: String, completion: @escaping (Bool) -> Void = { _ in }) {
        switch ClaudePasteParser.parse(paste) {
            case .failure(let error):
            model.setSettingsError(
                "Claude 凭证解析失败: \(error.description)", for: .claude
            )
            completion(false)
            case .success(let json):
            completion(saveClaudeOAuthJSON(json))
        }
    }

    /// Claude: 统一保存入口 (evaluator 判定 -> Keychain -> 状态迁移).
    @discardableResult
    func saveClaudeOAuthJSON(_ json: String) -> Bool {
        let status = SubscriptionCredentialEvaluator.claudeStatus(
        of: json, now: Date()
        )
        var saved = false
        switch status {
            case .missing, .malformed:
            model.setSettingsError("Claude 凭证无效, 请重新粘贴", for: .claude)
            refreshOfficialLocalAvailability()
            return false
            case .valid, .refreshPending:
                // refreshPending (C059): 访问令牌过期但刷新令牌还活着 — 照常入库验证
                // (与 cc-switch「过期也试一把」一致), 查询失败自然落到 needsRelogin,
                // UI 按「运行一次 Claude CLI 可恢复」提示而非要求重新登录.
                // 多账号路径: 写入 ProviderAccountStore (upsert).
                let access = Self.claudeAccessToken(from: json) ?? json
                let accountID = ProviderAccountIDGenerator.claudeAccountID(accessToken: access)
                guard saveProviderAccountCredential(
                    for: .claude,
                    accountID: accountID,
                    credentialJSON: json
                ) else {
                    refreshOfficialLocalAvailability()
                    return false
                }
                model.setSubscriptionCredentialConfigured(true, for: .claude)
                finishVerification(.claude, status: .ok)
                saved = true
            case .expired:
            // 过期凭证保留粘贴入口, 提示重新登录 (不写入 Keychain)
            model.setSettingsError("Claude 登录已过期, 请粘贴新凭证", for: .claude)
            finishVerification(.claude, status: .needsRelogin)
        }
        refreshOfficialLocalAvailability()
        return saved
    }

    /// Grok: 从本机 CLI 凭证文件只读导入.
    func importGrokFromLocal(completion: @escaping (Bool) -> Void = { _ in }) {
        let fileURL = GrokCLICredentialImporter.defaultFileURL(homeURL)
        switch GrokCLICredentialImporter().importCredentials(fileURL: fileURL) {
            case .failure(let error):
            model.setSettingsError(
                "Grok 本机凭证导入失败: \(error.description)", for: .grok
            )
            completion(false)
            case .success(let json):
            completion(saveGrokOAuthJSON(json))
        }
    }

    /// Grok: 引导粘贴导入 (纯 token 或 auth.json 同构 JSON).
    func importGrokFromPaste(_ paste: String, completion: @escaping (Bool) -> Void = { _ in }) {
        switch GrokPasteParser.parse(paste) {
            case .failure(let error):
            model.setSettingsError(
                "Grok 凭证解析失败: \(error.description)", for: .grok
            )
            completion(false)
            case .success(let json):
            completion(saveGrokOAuthJSON(json))
        }
    }

    /// Grok: 统一保存入口 (evaluator 判定 -> Keychain -> 状态迁移).
    @discardableResult
    func saveGrokOAuthJSON(_ json: String) -> Bool {
        let status = SubscriptionCredentialEvaluator.grokStatus(
        of: json, now: Date()
        )
        var saved = false
        switch status {
            case .missing, .malformed:
            model.setSettingsError("Grok 凭证无效, 请重新粘贴", for: .grok)
            refreshOfficialLocalAvailability()
            return false
            // refreshPending 仅 Claude 评估器会产出; 此处防御性同 valid 收口.
            case .valid, .refreshPending:
            // 多账号路径: 写入 ProviderAccountStore (upsert).
            let key = StoredCredentialParser.grokKey(from: json) ?? json
            let accountID = ProviderAccountIDGenerator.grokAccountID(key: key)
            guard saveProviderAccountCredential(
                for: .grok,
                accountID: accountID,
                credentialJSON: json
            ) else {
                refreshOfficialLocalAvailability()
                return false
            }
            model.setSubscriptionCredentialConfigured(true, for: .grok)
            finishVerification(.grok, status: .ok)
            saved = true
            case .expired:
            // 过期凭证保留粘贴入口, 提示重新登录 (不写入 Keychain)
            model.setSettingsError("Grok 登录已过期, 请粘贴新凭证", for: .grok)
            finishVerification(.grok, status: .needsRelogin)
        }
        refreshOfficialLocalAvailability()
        return saved
    }

    /// CodeBuddy 仅跟随本机，Claude/Grok 优先使用已保存的账号。
    /// 索引读取失败或已存记录损坏时不能静默切换到另一个本机账号。
    func reverify(_ id: SubscriptionProviderID, showToast: Bool = false) async {
        if id == .codebuddy {
            await verifyLocalCLI(id, showToast: showToast)
            return
        }
        let store = accountStore(for: id)
        guard let index = try? store.loadIndex() else {
            model.setSettingsError("\(id.displayName) 无法读取账号索引", for: id)
            return
        }
        if index.accounts.isEmpty && (id == .claude || id == .grok) {
            await verifyLocalCLI(id, showToast: showToast)
            return
        }
        guard let last = index.accounts.last,
              let record = try? store.loadRecord(for: last.accountID) else {
            model.setSettingsError("\(id.displayName) 未找到已保存凭证", for: id)
            return
        }
        model.setBusySubscription(true, for: id)
        defer { model.setBusySubscription(false, for: id) }
        switch id {
        case .kimi:
            finishVerification(
                .kimi,
                status: ProviderConnectionVerifier.verifyKimiAPIKey(record.credentialJSON)
            )
        case .deepseek:
            finishVerification(
                .deepseek,
                status: await verifier.verifyDeepSeek(
                    apiKey: record.credentialJSON, session: nil
                )
            )
        case .volcengine:
            guard case let .akSk(ak, sk) = StoredCredentialParser.parse(
                provider: .volcengine, credentialJSON: record.credentialJSON
            ) else {
                model.setSettingsError(
                    "火山引擎凭证形态不兼容, 请重新粘贴 AK/SK", for: .volcengine
                )
                return
            }
            finishVerification(
                .volcengine,
                status: ProviderConnectionVerifier.verifyVolcengineCredentials(
                    accessKey: ak, secretKey: sk
                )
            )
        case .zhipu:
            guard case let .zhipu(key, base) = StoredCredentialParser.parse(
                provider: .zhipu, credentialJSON: record.credentialJSON
            ) else {
                model.setSettingsError(
                    "Z.ai 凭证形态不兼容, 请重新粘贴 API key", for: .zhipu
                )
                return
            }
            finishVerification(
                .zhipu,
                status: ProviderConnectionVerifier.verifyZhipuCredentials(
                    apiKey: key, baseURL: base
                )
            )
        case .claude:
            switch SubscriptionCredentialEvaluator.claudeStatus(
                of: record.credentialJSON, now: Date()
            ) {
            case .valid, .refreshPending:
                // refreshPending 照常放行验证 (C059), 实查询 401 才落 needsRelogin.
                finishVerification(.claude, status: .ok)
            case .missing, .malformed:
                model.setSettingsError("Claude 凭证无效, 请重新粘贴", for: .claude)
            case .expired:
                finishVerification(.claude, status: .needsRelogin)
            }
        case .grok:
            switch SubscriptionCredentialEvaluator.grokStatus(
                of: record.credentialJSON, now: Date()
            ) {
            case .valid, .refreshPending:
                finishVerification(.grok, status: .ok)
            case .missing, .malformed:
                model.setSettingsError("Grok 凭证无效, 请重新粘贴", for: .grok)
            case .expired:
                finishVerification(.grok, status: .needsRelogin)
            }
        case .grokBot:
            // T40: 独立 PKCE OAuth 凭证校验; 旧 T39 纯账号字符串判 expired → needsRelogin.
            switch SubscriptionCredentialEvaluator.grokBotStatus(
                of: record.credentialJSON, now: Date()
            ) {
            case .valid, .refreshPending:
                finishVerification(.grokBot, status: .ok)
            case .expired:
                finishVerification(.grokBot, status: .needsRelogin)
            case .missing, .malformed:
                model.setSettingsError("Grok Bot 凭证无效, 请重新通过浏览器登录", for: .grokBot)
            }
        case .opencodeGo:
            switch SubscriptionCredentialEvaluator.opencodeGoStatus(
                of: record.credentialJSON
            ) {
            case .valid, .refreshPending:
                finishVerification(.opencodeGo, status: .ok)
            case .missing, .malformed:
                model.setSettingsError("OpenCode 凭证不完整, 请重新粘贴", for: .opencodeGo)
            case .expired:
                finishVerification(.opencodeGo, status: .needsRelogin)
            }
        case .stepfun:
            // C278: 只接受新 API Key 形状; 旧网页登录令牌记录自动清理并按待重配提示.
            guard let apiKey = StepFunCredential.apiKey(from: record.credentialJSON) else {
                purgeLegacyStepFunCredentials()
                model.setSettingsError(
                    "StepFun 凭证已升级为官方 API Key, 请重新配置", for: .stepfun
                )
                finishVerification(.stepfun, status: .needsRelogin)
                return
            }
            finishVerification(
                .stepfun,
                status: await verifier.verifyStepFun(apiKey: apiKey)
            )
        case .jev:
            let key: String
            if let parsed = StoredCredentialParser.parse(provider: .jev, credentialJSON: record.credentialJSON),
               case .apiKey(let k) = parsed {
                key = k
            } else {
                key = record.credentialJSON
            }
            finishVerification(
                .jev,
                status: ProviderConnectionVerifier.verifyJevAPIKey(key)
            )
        case .codex:
            // Codex 走 token manager, 不提供本地重新验证.
            model.setSettingsError(
                "\(id.displayName) 暂不支持重新验证", for: id
            )
        case .cline:
            let key: String
            if let parsed = StoredCredentialParser.parse(provider: .cline, credentialJSON: record.credentialJSON),
               case .apiKey(let k) = parsed {
                key = k
            } else {
                key = record.credentialJSON
            }
            finishVerification(
                .cline,
                status: ProviderConnectionVerifier.verifyClineAPIKey(key)
            )
        case .ollama:
            guard case let .apiKey(key) = StoredCredentialParser.parse(
                provider: .ollama, credentialJSON: record.credentialJSON
            ) else {
                model.setSettingsError(
                    "Ollama 凭证形态不兼容, 请重新填写 API Key", for: .ollama
                )
                return
            }
            finishVerification(
                .ollama,
                status: await verifier.verifyOllama(apiKey: key)
            )
        case .googleOne:
            await verifyGoogleOneProvider()
        case .codebuddy:
            // 前面已按零配置本地探测分支返回; 此处仅为枚举穷尽兜底.
            break
        }
        if showToast, model.subscriptionProviders[id]?.verificationStatus == .ok,
           model.subscriptionErrorMessages[id] == nil {
            model.postSettingsToast("\(id.displayName) 凭据校验通过", tone: .ok)
        }
    }

    /// Google One 多账号服务级校验：以当前官方 CLI 活跃身份 + 该账号的本机凭据快照为准.
    /// 校验失败只更新服务状态并保留 enabled，绝不停用服务或清空账号列表.
    private func verifyGoogleOneProvider() async {
        let store = accountStore(for: .googleOne)
        let index = (try? store.loadIndex()) ?? ProviderAccountIndex()
        guard !index.accounts.isEmpty else {
            model.setSettingsError("Google One AI 未找到已保存账号", for: .googleOne)
            finishVerification(.googleOne, status: .needsRelogin, preserveEnabled: true)
            return
        }
        let home = homeURL
        let state = await Task.detached { GoogleOneCLI(homeURL: home).status() }.value
        guard let identity = state.identity else {
            model.setSettingsError("Google One AI 验证失败: \(state.message)", for: .googleOne)
            finishVerification(.googleOne, status: .needsRelogin, preserveEnabled: true)
            return
        }
        guard index.accounts.contains(where: { $0.accountID == identity.accountID }),
              let record = try? store.loadRecord(for: identity.accountID),
              let snapshot = GoogleOneStoredCredential.parseStoredJSON(record.credentialJSON),
              snapshot.isSwitchable else {
            model.setSettingsError(
                "Google One AI 验证失败: 当前活跃账号缺少本机凭据快照，请先重新授权或从本机导入",
                for: .googleOne
            )
            finishVerification(.googleOne, status: .needsRelogin, preserveEnabled: true)
            return
        }
        finishVerification(.googleOne, status: .ok)
    }

    /// 只读复探本机登录态。保存验证状态成功后才提示用户，避免沿用上一次的成功结果。
    private func verifyLocalCLI(_ id: SubscriptionProviderID, showToast: Bool) async {
        model.setBusySubscription(true, for: id)
        defer { model.setBusySubscription(false, for: id) }
        let login: SubscriptionCredentialStatus
        switch id {
        case .codebuddy:
            login = localProbe.codebuddyLocalCredentialStatus()
            model.setCodebuddyLocalStatus(login)
        case .claude:
            // 静默 Keychain 探测会等待子进程，不阻塞主线程。
            let status = await Task.detached(priority: .userInitiated) { [localProbe] in
                localProbe.claudeLocalCredentialStatus()
            }.value
            login = status ?? .missing
            model.setClaudeLocalAvailable(status != nil)
        case .grok:
            let available = localProbe.grokLocalAuthAvailable()
            login = available ? .valid : .missing
            model.setGrokLocalAvailable(available)
        default:
            return
        }
        let result = LocalCLIVerification(provider: id, login: login)
        guard finishVerification(id, status: result.status) else { return }
        if result.status == .needsRelogin {
            model.setSettingsError(result.message, for: id)
        }
        if showToast {
            model.postSettingsToast(result.message, tone: result.tone)
        }
    }

    /// Codex: 从 CLI `~/.codex/auth.json` 发现账号 (用户点击触发).
    /// 只保存账号元数据 (needsReauthorization), 不导入 token.
    func importCodexFromLocalCLI(completion: @escaping (Bool) -> Void = { _ in }) {
        let fileURL = homeURL.appendingPathComponent(".codex/auth.json")
        guard let json = readCredentialFile(fileURL, usage: "Codex CLI 认证文件") else {
            completion(false)
            return
        }
        do {
            let accounts = try CodexDiscovery.fromCLIAuthJSON(json)
            try codexStore.saveDiscoveredAccounts(
            accounts, now: Date()
            )
        } catch {
            model.setSettingsError("Codex 认证文件解析失败, 仅发现账号元数据", for: .codex)
            completion(false)
            return
        }
        finishCodexDiscoveryImport()
        completion(true)
    }

    /// Codex: 从 CC Switch 账号库发现账号 (用户在确认对话框同意后调用).
    /// 只读 `~/.cc-switch/codex_oauth_auth.json`, 不回写 CC.
    /// 只保存账号元数据 (needsReauthorization), 不导入 token.
    func importCodexFromCCSwitch(completion: @escaping (Bool) -> Void = { _ in }) {
        let fileURL = homeURL.appendingPathComponent(
        ".cc-switch/codex_oauth_auth.json"
        )
        guard let json = readCredentialFile(fileURL, usage: "CC Switch Codex 账号库") else {
            completion(false)
            return
        }
        do {
            let accounts = try CodexDiscovery.fromCCSwitchAccountsJSON(json)
            try codexStore.saveDiscoveredAccounts(
            accounts, now: Date()
            )
        } catch {
            model.setSettingsError("CC Switch Codex 账号库解析失败, 仅发现账号元数据", for: .codex)
            completion(false)
            return
        }
        finishCodexDiscoveryImport()
        completion(true)
    }

    /// 发现导入的公共收尾: 发布摘要与验证状态.
    /// 发现的账号是 metadata-only (无 token), 不标记"已配置";
    /// "已配置"只在存在真实完整 record 时成立 (fail-closed).
    func finishCodexDiscoveryImport() {
        publishCodexSummaryFromIndex()
        publishCodexCredentialConfigured()
        finishVerification(.codex, status: .none)
    }

    /// 按真实完整 record 发布 Codex"已配置"状态, 索引状态不作数.
    func publishCodexCredentialConfigured() {
        let configured = (try? codexStore.hasConfiguredCredentials()) ?? false
        model.setSubscriptionCredentialConfigured(configured, for: .codex)
    }

    /// Codex: 设备码登录新账号 (用户点击触发, 全程网络只由该点击发起).
    /// UI 展示 user_code 并打开官方验证页; 轮询带过期超时与任务取消;
    /// 成功后复用账号库合并逻辑写入 Keychain 并设为 active, 刷新摘要.
    /// 每步失败都给出可诊断错误, 不写半成品凭证 (fail-closed).
    func loginCodexNewAccount() {
        codexLoginTask?.cancel()
        model.setBusySubscription(true, for: .codex)
        model.setSettingsError(nil)
        codexLoginTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.model.setBusySubscription(false, for: .codex) }
            let flow = CodexDeviceFlow()

            let authorization: DeviceAuthorization
            switch await flow.start() {
                case .failure(let error):
                guard error != .cancelled else { return }
                self.codexDeviceLogin = nil
                self.model.setSettingsError(
                    "Codex 登录发起失败: \(error.description)", for: .codex
                )
                return
                case .success(let parsed):
                authorization = parsed
            }

            self.codexDeviceLogin = DeviceLoginPresentation(
            userCode: authorization.userCode,
            verificationURL: authorization.verificationURL,
            stage: .waitingAuthorization
            )
            self.openInBrowser(authorization.verificationURL)

            let grant: CodexDeviceFlow.DeviceGrant
            switch await flow.pollUntilAuthorized(authorization) {
                case .failure(let error):
                if error == .cancelled { self.codexDeviceLogin = nil }
                else { self.finishCodexLogin(with: error) }
                return
                case .success(let parsed):
                grant = parsed
            }

            self.codexDeviceLogin?.stage = .finishing
            switch await flow.exchange(grant) {
                case .failure(let error):
                if error == .cancelled { self.codexDeviceLogin = nil }
                else { self.finishCodexLogin(with: error) }
                return
                case .success(let account):
                do {
                    // 交由 token manager 保存完整 v2 记录 (credentialOrigin=Bruce),
                    // 独立 token 链, 不再合并进旧整体账号库.
                    // 保留服务端 expires_in 和收到时刻, 按
                    // expires_in > JWT exp > 1 小时 计算过期时间.
                    try await self.codexTokenManager.storeLoginResult(
                    accountID: account.accountID,
                    email: account.email,
                    accessToken: account.accessToken,
                    refreshToken: account.refreshToken,
                    idToken: account.idToken,
                    expiresAt: CodexTokenExpiry.expiresAt(
                        from: CodexTokenResponse(
                            accessToken: account.accessToken,
                            refreshToken: account.refreshToken,
                            idToken: account.idToken,
                            expiresIn: account.expiresIn,
                            receivedAt: account.receivedAt
                        ),
                        jwtExp: CodexTokenExpiry.jwtExp(of: account.idToken)
                    )
                    )
                } catch {
                    self.codexDeviceLogin = nil
                    self.model.setSettingsError(
                    "Codex 凭证写入本机凭据文件失败, 登录未完成", for: .codex
                )
                    return
                }
                self.publishCodexCredentialConfigured()
                self.publishCodexSummaryFromIndex()
                self.finishVerification(.codex, status: .ok)
                guard self.codexDeviceLogin != nil else { return }
                self.codexDeviceLogin?.stage = .succeeded
                // 成功状态短暂展示后收起
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self.codexDeviceLogin = nil
            }
        }
    }

    /// 取消进行中的 Codex 设备码登录并收起展示.
    func cancelCodexLogin() {
        codexLoginTask?.cancel()
        codexLoginTask = nil
        codexDeviceLogin = nil
        model.setBusySubscription(false, for: .codex)
    }

    /// 重新打开 Codex 验证页 (用户误关浏览器时点击).
    func reopenCodexLoginPage() {
        guard let url = codexDeviceLogin?.verificationURL else { return }
        openInBrowser(url)
    }

    /// Codex 轮询或换码失败的统一收尾, 均 fail-closed.
    func finishCodexLogin(with error: DeviceAuthError) {
        switch error {
            case .authorizationExpired:
            codexDeviceLogin?.stage = .timedOut
            case .authorizationDenied:
            codexDeviceLogin?.stage = .failed("授权被拒绝")
            default:
            codexDeviceLogin?.stage = .failed(error.description)
        }
        model.setSettingsError("Codex 登录未完成: \(error.description)", for: .codex)
    }
}
