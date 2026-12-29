import AppKit
import BruceAppCore
import BruceOnboardingCore
import Foundation

@MainActor
extension SubscriptionService {
    /// DeepSeek: API key 写 Keychain 后做真实网络试查 (用户点击触发).
    /// C020 移除月度账本后, 保存路径回归普通 API Key 写入
    /// (不再有 usageTrackingID 预写/回滚事务).
    func saveAndVerifyDeepSeek(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        Task { @MainActor in
            let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                model.setSettingsError("请输入 DeepSeek API key", for: .deepseek)
                completion(false)
                return
            }
            model.setBusySubscription(true, for: .deepseek)
            defer { model.setBusySubscription(false, for: .deepseek) }

            let accountID = ProviderAccountIDGenerator.deepseekAccountID(apiKey: key)
            let saved = saveProviderAccountCredential(
                for: .deepseek,
                accountID: accountID,
                credentialJSON: key
            )
            if !saved {
                model.setSettingsError("DeepSeek 凭证写入本机凭据文件失败", for: .deepseek)
                completion(false)
                return
            }
            model.setSubscriptionCredentialConfigured(true, for: .deepseek)

            let status = await verifier.verifyDeepSeek(apiKey: key, session: nil)
            finishVerification(.deepseek, status: status)
            completion(status == .ok)
        }
    }

    /// 火山引擎手动录入: 仅结构校验, 完整额度试查由 Collector 运行时承担.
    func saveAndVerifyVolcengine(
        accessKey: String,
        secretKey: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        let ak = accessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let sk = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ProviderConnectionVerifier.verifyVolcengineCredentials(
            accessKey: ak, secretKey: sk
        )
        guard status == .ok else {
            finishVerification(.volcengine, status: status)
            completion(false)
            return
        }
        // 多账号路径: AK/SK 合成 JSON 写入 ProviderAccountStore.
        let accountID = ProviderAccountIDGenerator.volcengineAccountID(accessKey: ak)
        let dict: [String: String] = ["accessKey": ak, "secretKey": sk]
        let data = (try? JSONSerialization.data(
            withJSONObject: dict, options: [.sortedKeys]
        )) ?? Data()
        let credentialJSON = String(data: data, encoding: .utf8) ?? "{}"
        guard saveProviderAccountCredential(
            for: .volcengine,
            accountID: accountID,
            credentialJSON: credentialJSON
        ) else {
            completion(false)
            return
        }
        model.setSubscriptionCredentialConfigured(true, for: .volcengine)
        finishVerification(.volcengine, status: status)
        completion(true)
    }

    /// 智谱 Coding Plan 手动录入: 仅结构校验, 完整额度试查由 Collector 运行时承担.
    /// 凭证以 {"api_key":..., "base_url":...} JSON 写入 ProviderAccountStore.
    func saveAndVerifyZhipu(
        apiKey: String,
        baseURL: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ProviderConnectionVerifier.verifyZhipuCredentials(
            apiKey: key, baseURL: base
        )
        guard status == .ok else {
            finishVerification(.zhipu, status: status)
            completion(false)
            return
        }
        // 多账号路径: api_key + base_url 合成 JSON 写入 ProviderAccountStore.
        let accountID = ProviderAccountIDGenerator.zhipuAccountID(apiKey: key)
        let dict: [String: String] = ["api_key": key, "base_url": base]
        let data = (try? JSONSerialization.data(
            withJSONObject: dict, options: [.sortedKeys]
        )) ?? Data()
        let credentialJSON = String(data: data, encoding: .utf8) ?? "{}"
        guard saveProviderAccountCredential(
            for: .zhipu,
            accountID: accountID,
            credentialJSON: credentialJSON
        ) else {
            completion(false)
            return
        }
        model.setSubscriptionCredentialConfigured(true, for: .zhipu)
        finishVerification(.zhipu, status: status)
        completion(true)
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
                saveAndVerifyVolcengine(
                accessKey: credentials.accessKey,
                secretKey: credentials.secretKey,
                completion: completion
                )
            }
        }
    }

    /// Kimi For Coding 手动录入: 仅结构校验, 完整额度试查由 Collector 运行时承担.
    /// 凭证为 API key 字符串 (走 api.kimi.com/coding/v1/usages, 与 CC Switch 一致).
    func saveAndVerifyKimi(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ProviderConnectionVerifier.verifyKimiAPIKey(key)
        guard status == .ok else {
            finishVerification(.kimi, status: status)
            completion(false)
            return
        }
        let accountID = ProviderAccountIDGenerator.kimiAccountID(apiKey: key)
        guard saveProviderAccountCredential(
            for: .kimi,
            accountID: accountID,
            credentialJSON: key
        ) else {
            completion(false)
            return
        }
        model.setSubscriptionCredentialConfigured(true, for: .kimi)
        finishVerification(.kimi, status: status)
        completion(true)
    }

    /// C278: StepFun (Step Plan) 个人 API Key 录入 (只支持国内站).
    /// 保存后执行官方在线校验 (GET /step_plan/v1/usage, Bearer API Key), 成功才回调 true.
    func saveAndVerifyStepFun(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ProviderConnectionVerifier.verifyStepFunAPIKeyFormat(key)
        guard status == .ok else {
            finishVerification(.stepfun, status: status)
            completion(false)
            return
        }
        Task { @MainActor in
            model.setBusySubscription(true, for: .stepfun)
            defer { model.setBusySubscription(false, for: .stepfun) }
            purgeLegacyStepFunCredentials()
            let store = accountStore(for: .stepfun)
            let accountID = ProviderAccountIDGenerator.stepfunAccountID(apiKey: key)
            guard saveProviderAccountCredential(
                for: .stepfun,
                accountID: accountID,
                credentialJSON: StepFunCredential.encode(apiKey: key)
            ) else {
                completion(false)
                return
            }
            model.setSubscriptionCredentialConfigured(true, for: .stepfun)
            if let summaries = try? store.summaries() {
                model.setProviderAccountSummaries(summaries, for: .stepfun)
            }
            let verifyStatus = await verifier.verifyStepFun(apiKey: key)
            finishVerification(.stepfun, status: verifyStatus)
            completion(verifyStatus == .ok)
        }
    }

    /// T41: Ollama API Key 录入. 保存裸 key 到 ollamaQuotaAccounts 后执行真实在线试查
    /// (GET /api/balance): 200 通过; 401 key 无效; 403 账号停用; 其余 fail-closed.
    func saveAndVerifyOllama(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            model.setSettingsError("请输入 Ollama API Key", for: .ollama)
            completion(false)
            return
        }
        guard !key.contains(where: { $0.isWhitespace }) else {
            finishVerification(.ollama, status: .failed(reason: "API Key 格式不合理"))
            completion(false)
            return
        }
        Task { @MainActor in
            model.setBusySubscription(true, for: .ollama)
            defer { model.setBusySubscription(false, for: .ollama) }
            let store = accountStore(for: .ollama)
            let accountID = ProviderAccountIDGenerator.ollamaAccountID(apiKey: key)
            guard saveProviderAccountCredential(
                for: .ollama,
                accountID: accountID,
                credentialJSON: key
            ) else {
                completion(false)
                return
            }
            model.setSubscriptionCredentialConfigured(true, for: .ollama)
            if let summaries = try? store.summaries() {
                model.setProviderAccountSummaries(summaries, for: .ollama)
            }
            let verifyStatus = await verifier.verifyOllama(apiKey: key)
            finishVerification(.ollama, status: verifyStatus)
            completion(verifyStatus == .ok)
        }
    }

    /// TypeSafe Jev: 录入 API Key 与可选账户余额.
    func saveAndVerifyJev(
        apiKey: String,
        balance: Double? = nil,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ProviderConnectionVerifier.verifyJevAPIKey(key)
        guard status == .ok else {
            finishVerification(.jev, status: status)
            completion(false)
            return
        }
        let store = accountStore(for: .jev)
        let accountID = ProviderAccountIDGenerator.jevAccountID(apiKey: key)

        let credentialJSON: String
        if let balance, balance >= 0 {
            let dict: [String: Any] = [
                "apiKey": key,
                "balance": balance,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: dict),
               let str = String(data: data, encoding: .utf8) {
                credentialJSON = str
            } else {
                credentialJSON = key
            }
        } else {
            credentialJSON = key
        }

        guard saveProviderAccountCredential(
            for: .jev,
            accountID: accountID,
            credentialJSON: credentialJSON
        ) else {
            completion(false)
            return
        }
        model.setSubscriptionCredentialConfigured(true, for: .jev)
        if let summaries = try? store.summaries() {
            model.setProviderAccountSummaries(summaries, for: .jev)
        }
        finishVerification(.jev, status: status)
        completion(true)
    }

    /// Cline / ClinePass: 录入 API Key (app.cline.bot Settings > API Keys 创建).
    /// 三窗口额度 (5h/7d/30d) 由 collector 出站读取 plan entitlements 与逐单台账.
    func saveAndVerifyCline(apiKey: String, completion: @escaping (Bool) -> Void = { _ in }) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ProviderConnectionVerifier.verifyClineAPIKey(key)
        guard status == .ok else {
            finishVerification(.cline, status: status)
            completion(false)
            return
        }
        let store = accountStore(for: .cline)
        let accountID = ProviderAccountIDGenerator.clineAccountID(apiKey: key)
        guard saveProviderAccountCredential(
            for: .cline,
            accountID: accountID,
            credentialJSON: key
        ) else {
            completion(false)
            return
        }
        model.setSubscriptionCredentialConfigured(true, for: .cline)
        if let summaries = try? store.summaries() {
            model.setProviderAccountSummaries(summaries, for: .cline)
        }
        finishVerification(.cline, status: status)
        completion(true)
    }

    // MARK: - Claude / Grok 手动导入 (Phase 2/3)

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
            let key = Self.grokKey(from: json) ?? json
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

    // MARK: - OpenCode 手动配置 (Console API Key 表单, C205)

    /// OpenCode: 表单保存入口 (C205). 结构化组装 {apiKey[, workspaceId]} 后
    /// 复用 C204 的统一保存流 (评估器判定 -> Keychain -> 状态迁移).
    func saveAndVerifyOpenCodeGo(
        apiKey: String,
        workspaceId: String,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let workspace = workspaceId.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: String] = ["apiKey": key]
        if !workspace.isEmpty {
            payload["workspaceId"] = workspace
        }
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            completion(saveOpenCodeGoOAuthJSON(json))
        } else {
            model.setSettingsError("OpenCode 凭证无效, 请填写 API Key (oc_sk_...)", for: .opencodeGo)
            completion(false)
        }
    }

    /// OpenCode: 统一保存入口 (evaluator 判定 -> Keychain -> 状态迁移).
    @discardableResult
    func saveOpenCodeGoOAuthJSON(_ json: String) -> Bool {
        let status = SubscriptionCredentialEvaluator.opencodeGoStatus(of: json)
        switch status {
            case .missing, .malformed:
            model.setSettingsError(
                "OpenCode 凭证无效, 请粘贴 API Key (oc_sk_...)",
                for: .opencodeGo
            )
            return false
            // refreshPending 仅 Claude 评估器会产出; 此处防御性同 valid 收口.
            case .valid, .refreshPending:
            let apiKey = Self.opencodeGoAPIKey(from: json) ?? json
            let accountID = ProviderAccountIDGenerator.opencodeGoAccountID(
                apiKey: apiKey
            )
            guard saveProviderAccountCredential(
                for: .opencodeGo,
                accountID: accountID,
                credentialJSON: json
            ) else { return false }
            model.setSubscriptionCredentialConfigured(true, for: .opencodeGo)
            finishVerification(.opencodeGo, status: .ok)
            return true
            case .expired:
            model.setSettingsError(
                "OpenCode 配置方式已升级, 旧会话凭证不再支持, 请改用 API Key (oc_sk_...)",
                for: .opencodeGo
            )
            finishVerification(.opencodeGo, status: .needsRelogin)
            return false
        }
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

    /// 从 OpenCode 凭证 JSON 提取 apiKey (C204 身份字段); 失败返回 nil.
    static func opencodeGoAPIKey(from json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            return nil
        }
        let apiKey = (dict["apiKey"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return apiKey.isEmpty ? nil : apiKey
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
