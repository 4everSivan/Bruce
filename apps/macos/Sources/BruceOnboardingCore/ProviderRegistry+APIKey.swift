import Foundation

// 以 API Key 接入的服务, 每家一份描述 (C320).

extension ProviderRegistry {
    static let kimi = ProviderDescriptor(
        id: .kimi,
        displayName: "Kimi",
        credentialAccounts: [SubscriptionCredentialAccount.kimiAPIKey],
        injectionKind: .kimiAPIKeyEnv,
        setup: .apiKey(.singleKey(
            placeholder: "输入 Kimi API Key", accessibilityLabel: "Kimi For Coding API key"
        ) { key, _ in
            .checked(
                ProviderConnectionVerifier.verifyKimiAPIKey(key),
                accountID: ProviderAccountIDGenerator.kimiAccountID(apiKey: key), credentialJSON: key
            )
        }),
        credential: .plainKey(
            accountID: { ProviderAccountIDGenerator.kimiAccountID(apiKey: $0) },
            check: { .status(ProviderConnectionVerifier.verifyKimiAPIKey($0)) }
        )
    )

    static let deepseek = ProviderDescriptor(
        id: .deepseek,
        displayName: "DeepSeek",
        credentialAccounts: [SubscriptionCredentialAccount.deepseekAPIKey],
        injectionKind: .deepseekAPIKeyEnv,
        setup: .apiKey(.singleKey(
            placeholder: "输入 DeepSeek API Key", accessibilityLabel: "DeepSeek API key"
        ) { key, _ in
            guard !key.isEmpty else { return .incomplete(message: "请输入 DeepSeek API key") }
            return .ready(
                accountID: ProviderAccountIDGenerator.deepseekAccountID(apiKey: key), credentialJSON: key
            )
        }),
        credential: .plainKey(
            accountID: { ProviderAccountIDGenerator.deepseekAccountID(apiKey: $0) },
            check: { key in .online { await $0.verifyDeepSeek(apiKey: key) } },
            rotate: { _, tokens in tokens["access_token"] ?? tokens["refresh_token"] }
        )
    )

    /// 凭证为 `{"accessKey","secretKey"}`; 完整额度试查由 Collector 承担.
    static let volcengine = ProviderDescriptor(
        id: .volcengine,
        displayName: "火山引擎",
        credentialAccounts: [
            SubscriptionCredentialAccount.volcengineAccessKey,
            SubscriptionCredentialAccount.volcengineSecretKey,
        ],
        injectionKind: .volcengineUsageScriptKeys,
        setup: .apiKey(APIKeyForm(
            fields: [
                APIKeyFieldDescriptor(
                    id: "accessKey", label: "Access Key",
                    placeholder: "Access Key", accessibilityLabel: "火山引擎 Access Key"
                ),
                APIKeyFieldDescriptor(
                    id: "secretKey", label: "Secret Key",
                    placeholder: "Secret Key", accessibilityLabel: "火山引擎 Secret Key"
                ),
            ],
            encode: { values in
                let (accessKey, secretKey) = (values.trimmed("accessKey"), values.trimmed("secretKey"))
                return .checked(
                    ProviderConnectionVerifier.verifyVolcengineCredentials(
                        accessKey: accessKey, secretKey: secretKey
                    ),
                    accountID: ProviderAccountIDGenerator.volcengineAccountID(accessKey: accessKey),
                    credentialJSON: volcengineJSON(accessKey, secretKey)
                )
            },
            merge: { stored, edit in
                guard !edit.key.isEmpty || !edit.secret.isEmpty else { return .unchanged }
                var (accessKey, secretKey) = (edit.key, edit.secret)
                if case let .akSk(storedAccess, storedSecret)? = stored.flatMap(
                    StoredCredentialParser.volcengineKeys
                ) {
                    if accessKey.isEmpty { accessKey = storedAccess }
                    if secretKey.isEmpty { secretKey = storedSecret }
                }
                guard !accessKey.isEmpty, !secretKey.isEmpty else {
                    return .incomplete(message: "请同时提供有效的 Access Key 与 Secret Key")
                }
                return .save(["accessKey": accessKey, "secretKey": secretKey])
            }
        )),
        credential: StoredCredentialFormat(
            parse: StoredCredentialParser.volcengineKeys,
            adoptLegacy: {
                (ProviderAccountIDGenerator.volcengineAccountID(accessKey: $0[0]), volcengineJSON($0[0], $0[1]))
            },
            preview: { raw, _ in
                guard case let .akSk(accessKey, secretKey)? = StoredCredentialParser.volcengineKeys(raw) else {
                    return AccountCredentialPreview()
                }
                return AccountCredentialPreview(
                    maskedAccessKey: AccountCredentialPreview.maskSecret(accessKey),
                    hasSecretKey: !secretKey.isEmpty
                )
            },
            rotate: { existing, tokens in
                var root = CredentialJSON.object(from: existing) ?? [:]
                if let accessKey = tokens["access_token"] { root["accessKey"] = accessKey }
                if let secretKey = tokens["refresh_token"] { root["secretKey"] = secretKey }
                return CredentialJSON.text(from: root)
            },
            check: { raw in
                guard case let .akSk(accessKey, secretKey)? = StoredCredentialParser.volcengineKeys(raw) else {
                    return .unusable(message: "火山引擎凭证形态不兼容，请重新填写 AK/SK")
                }
                return .status(ProviderConnectionVerifier.verifyVolcengineCredentials(
                    accessKey: accessKey, secretKey: secretKey
                ))
            },
            bridgeFields: { raw in
                guard let object = CredentialJSON.object(from: raw),
                      let accessKey = object["accessKey"] as? String,
                      let secretKey = object["secretKey"] as? String else { return nil }
                return ["accessKeyId": .string(accessKey), "secretAccessKey": .string(secretKey)]
            }
        )
    )

    private static func volcengineJSON(_ accessKey: String, _ secretKey: String) -> String {
        CredentialJSON.text(from: ["accessKey": accessKey, "secretKey": secretKey]) ?? "{}"
    }

    /// 凭证为 `{"api_key","base_url"}`; 完整额度试查由 Collector 承担.
    static let zhipu = ProviderDescriptor(
        id: .zhipu,
        displayName: "Z.ai",
        credentialAccounts: [
            SubscriptionCredentialAccount.zhipuAPIKey,
            SubscriptionCredentialAccount.zhipuBaseURL,
        ],
        injectionKind: .zhipuAPIKeyEnv,
        setup: .apiKey(.singleKey(
            placeholder: "输入 Z.ai API Key", accessibilityLabel: "Z.ai API key",
            merge: { stored, edit in
                let baseURL = ZhipuSite.baseURL(isCN: edit.zhipuSiteIsCN)
                var storedKey = ""
                var siteChanged = false
                if case let .zhipu(key, storedURL)? = stored.flatMap(StoredCredentialParser.zhipuKey) {
                    storedKey = key
                    siteChanged = storedURL != baseURL
                }
                guard !edit.key.isEmpty || siteChanged else { return .unchanged }
                return .save(["apiKey": edit.key.isEmpty ? storedKey : edit.key, "baseURL": baseURL])
            }
        ) { key, values in
            let baseURL = values.trimmed("baseURL")
            return .checked(
                ProviderConnectionVerifier.verifyZhipuCredentials(apiKey: key, baseURL: baseURL),
                accountID: ProviderAccountIDGenerator.zhipuAccountID(apiKey: key),
                credentialJSON: zhipuJSON(key, baseURL)
            )
        }),
        credential: StoredCredentialFormat(
            parse: StoredCredentialParser.zhipuKey,
            adoptLegacy: {
                (ProviderAccountIDGenerator.zhipuAccountID(apiKey: $0[0]), zhipuJSON($0[0], $0[1]))
            },
            preview: { raw, _ in
                guard case let .zhipu(key, baseURL)? = StoredCredentialParser.zhipuKey(raw) else {
                    return AccountCredentialPreview(
                        maskedAPIKey: AccountCredentialPreview.maskSecret(raw), zhipuSiteIsCN: true
                    )
                }
                return AccountCredentialPreview(
                    maskedAPIKey: AccountCredentialPreview.maskSecret(key),
                    zhipuSiteIsCN: !baseURL.lowercased().contains("api.z.ai")
                )
            },
            check: { raw in
                guard case let .zhipu(key, baseURL)? = StoredCredentialParser.zhipuKey(raw) else {
                    return .unusable(message: "Z.ai 凭证形态不兼容，请重新填写 API Key")
                }
                return .status(ProviderConnectionVerifier.verifyZhipuCredentials(apiKey: key, baseURL: baseURL))
            },
            bridgeFields: { raw in
                guard let object = CredentialJSON.object(from: raw),
                      let key = object["api_key"] as? String,
                      let baseURL = object["base_url"] as? String else { return nil }
                return ["api_key": .string(key), "base_url": .string(baseURL)]
            }
        )
    )

    private static func zhipuJSON(_ key: String, _ baseURL: String) -> String {
        CredentialJSON.text(from: ["api_key": key, "base_url": baseURL]) ?? "{}"
    }

    /// 凭证为 `{"apiKey"[,"workspaceId"]}` (C204); Collector 收到的是整个对象.
    static let opencodeGo = ProviderDescriptor(
        id: .opencodeGo,
        displayName: "OpenCode",
        collectorAppID: "opencode-go",
        credentialAccounts: [SubscriptionCredentialAccount.opencodeGoOAuth],
        injectionKind: .opencodeGoQuotaAccounts,
        setup: .apiKey(.singleKey(
            placeholder: "oc_sk_...", accessibilityLabel: "OpenCode Console API Key",
            extraFields: [APIKeyFieldDescriptor(
                id: "workspaceId", label: "Workspace ID",
                placeholder: "wrk_...（选填）", accessibilityLabel: "OpenCode Workspace ID",
                isOptional: true
            )],
            merge: { stored, edit in
                let object = CredentialJSON.object(from: stored) ?? [:]
                let storedKey = CredentialJSON.apiKey(in: object) ?? ""
                let storedWorkspace = storedKey.isEmpty ? "" : object["workspaceId"] as? String ?? ""
                guard !edit.key.isEmpty || edit.workspaceID != storedWorkspace else { return .unchanged }
                let key = edit.key.isEmpty ? storedKey : edit.key
                guard !key.isEmpty else {
                    return .incomplete(message: "未读取到原有 API Key，请输入新密钥")
                }
                return .save(["apiKey": key, "workspaceId": edit.workspaceID])
            }
        ) { key, values in
            guard !key.isEmpty else {
                return .incomplete(message: "OpenCode 凭证无效, 请粘贴 API Key (oc_sk_...)")
            }
            var payload = ["apiKey": key]
            let workspaceID = values.trimmed("workspaceId")
            if !workspaceID.isEmpty { payload["workspaceId"] = workspaceID }
            return .ready(
                accountID: ProviderAccountIDGenerator.opencodeGoAccountID(apiKey: key),
                credentialJSON: CredentialJSON.text(from: payload) ?? "{}"
            )
        }),
        consoleLink: ("打开 OpenCode Console", "https://opencode.ai/console"),
        credential: StoredCredentialFormat(
            adoptLegacy: { values in
                let key = CredentialJSON.object(from: values[0])?["apiKey"] as? String
                return (ProviderAccountIDGenerator.opencodeGoAccountID(apiKey: key ?? values[0]), values[0])
            },
            preview: { raw, _ in
                guard let object = CredentialJSON.object(from: raw) else {
                    return AccountCredentialPreview(maskedAPIKey: AccountCredentialPreview.maskSecret(raw))
                }
                let workspaceID = (object["workspaceId"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return AccountCredentialPreview(
                    maskedAPIKey: AccountCredentialPreview.maskSecret(CredentialJSON.apiKey(in: object) ?? ""),
                    workspaceId: workspaceID.isEmpty ? nil : workspaceID
                )
            },
            rotate: CredentialRotationMerge.topLevel,
            check: {
                .evaluated(
                    SubscriptionCredentialEvaluator.opencodeGoStatus(of: $0),
                    unusable: "OpenCode 凭证不完整，请重新填写"
                )
            },
            bridgeFields: StoredCredentialFormat.oauthBridgeFields
        )
    )

    /// 凭证为 `{"api_key"}` (C278); 旧网页登录令牌不迁移, 由启动清理删除.
    static let stepfun = ProviderDescriptor(
        id: .stepfun,
        displayName: "StepFun",
        credentialAccounts: [SubscriptionCredentialAccount.stepfunToken],
        injectionKind: .stepfunQuotaAccounts,
        setup: .apiKey(.singleKey(
            placeholder: "输入 StepFun API Key", accessibilityLabel: "StepFun API Key"
        ) { key, _ in
            .checked(
                ProviderConnectionVerifier.verifyStepFunAPIKeyFormat(key),
                accountID: ProviderAccountIDGenerator.stepfunAccountID(apiKey: key),
                credentialJSON: StepFunCredential.encode(apiKey: key)
            )
        }),
        consoleLink: ("打开 StepFun 控制台", "https://platform.stepfun.com"),
        credential: StoredCredentialFormat(
            parse: { StepFunCredential.apiKey(from: $0).map { .apiKey($0) } },
            preview: { raw, _ in
                .apiKey(raw, parsed: StepFunCredential.apiKey(from: raw).map { .apiKey($0) })
            },
            check: { raw in
                guard let key = StepFunCredential.apiKey(from: raw) else { return .status(.needsRelogin) }
                return .online { await $0.verifyStepFun(apiKey: key) }
            },
            bridgeFields: { StepFunCredential.apiKey(from: $0).map { ["api_key": .string($0)] } }
        )
    )

    /// 凭证为 API Key 原文; 填了账户余额时为 `{"apiKey","balance"}`.
    static let jev = ProviderDescriptor(
        id: .jev,
        displayName: "Jev",
        credentialAccounts: [SubscriptionCredentialAccount.jevAPIKey],
        injectionKind: .jevAPIKeyEnv,
        setup: .apiKey(.singleKey(
            placeholder: "输入 Jev API Key", accessibilityLabel: "TypeSafe Jev API Key",
            extraFields: [APIKeyFieldDescriptor(
                id: "balance", label: "账户余额 (USD)",
                placeholder: "选填（如 10.00）", accessibilityLabel: "TypeSafe Jev 账户余额",
                isOptional: true
            )]
        ) { key, values in
            var json = key
            if let balance = Double(values.trimmed("balance")), balance.isFinite, balance >= 0 {
                json = CredentialJSON.text(from: ["apiKey": key, "balance": balance]) ?? key
            }
            return .checked(
                ProviderConnectionVerifier.verifyJevAPIKey(key),
                accountID: ProviderAccountIDGenerator.jevAccountID(apiKey: key), credentialJSON: json
            )
        }),
        consoleLink: ("打开 TypeSafe 控制台", "https://console.typesafe.ai/keys"),
        credential: StoredCredentialFormat(
            parse: StoredCredentialParser.jevKey,
            adoptLegacy: { (ProviderAccountIDGenerator.jevAccountID(apiKey: $0[0]), $0[0]) },
            preview: { raw, _ in .apiKey(raw, parsed: StoredCredentialParser.jevKey(raw)) },
            check: { raw in
                var key = raw
                if case let .apiKey(parsed)? = StoredCredentialParser.jevKey(raw) { key = parsed }
                return .status(ProviderConnectionVerifier.verifyJevAPIKey(key))
            },
            bridgeFields: { raw in
                let object = CredentialJSON.object(from: raw) ?? [:]
                var fields: [String: JSONValue] = [
                    "api_key": .string(CredentialJSON.apiKey(in: object) ?? raw),
                ]
                if let balance = (object["balance"] as? NSNumber)?.doubleValue {
                    fields["balance"] = .double(balance)
                }
                return fields
            }
        )
    )

    /// 三窗口额度 (5h/7d/30d) 由 Collector 读取套餐权益与逐单台账.
    static let cline = ProviderDescriptor(
        id: .cline,
        displayName: "Cline",
        credentialAccounts: [SubscriptionCredentialAccount.clineAPIKey],
        injectionKind: .clineQuotaAccounts,
        setup: .apiKey(.singleKey(
            placeholder: "输入 Cline API Key", accessibilityLabel: "Cline API Key"
        ) { key, _ in
            .checked(
                ProviderConnectionVerifier.verifyClineAPIKey(key),
                accountID: ProviderAccountIDGenerator.clineAccountID(apiKey: key), credentialJSON: key
            )
        }),
        consoleLink: ("打开 Cline 控制台", "https://app.cline.bot"),
        credential: .plainKey(
            accountID: { ProviderAccountIDGenerator.clineAccountID(apiKey: $0) },
            check: { .status(ProviderConnectionVerifier.verifyClineAPIKey($0)) },
            bridgeFields: { raw in
                guard !raw.isEmpty else { return nil }
                let key = CredentialJSON.object(from: raw).flatMap(CredentialJSON.apiKey)
                return ["api_key": .string(key ?? raw)]
            }
        )
    )

    static let ollama = ProviderDescriptor(
        id: .ollama,
        displayName: "Ollama",
        credentialAccounts: [SubscriptionCredentialAccount.ollamaAPIKey],
        injectionKind: .ollamaQuotaAccounts,
        setup: .apiKey(.singleKey(
            placeholder: "输入 Ollama API Key", accessibilityLabel: "Ollama API Key"
        ) { key, _ in
            guard !key.isEmpty else { return .incomplete(message: "请输入 Ollama API Key") }
            guard !key.contains(where: \.isWhitespace) else {
                return .rejected(.failed(reason: "API Key 格式不合理"))
            }
            return .ready(
                accountID: ProviderAccountIDGenerator.ollamaAccountID(apiKey: key), credentialJSON: key
            )
        }),
        consoleLink: ("打开 Ollama 控制台", "https://ollama.com/settings/keys"),
        credential: .plainKey(
            accountID: { ProviderAccountIDGenerator.ollamaAccountID(apiKey: $0) },
            check: { raw in
                guard case let .apiKey(key)? = StoredCredentialParser.plainKey(raw) else {
                    return .unusable(message: "Ollama 凭证形态不兼容，请重新填写 API Key")
                }
                return .online { await $0.verifyOllama(apiKey: key) }
            },
            bridgeFields: { $0.isEmpty ? nil : ["api_key": .string($0)] }
        )
    )
}
