import Foundation

// 以浏览器登录或本机 CLI 登录态接入的服务, 每家一份描述 (C320).

extension ProviderRegistry {
    /// 账号由 CodexCredentialStore 与 CodexTokenManager 独立管理, 不走通用账号存储;
    /// 旧整体库键只供迁移, 不得作为运行时目标.
    static let codex = ProviderDescriptor(
        id: .codex,
        displayName: "Codex",
        credentialAccounts: [],
        injectionKind: .codexQuotaAccounts,
        configuredRule: .codexHasConfiguredRecords,
        setup: .oauthLogin,
        credential: StoredCredentialFormat(
            preview: { _, accountID in AccountCredentialPreview(oauthIdentity: String(accountID.prefix(8))) }
        )
    )

    static let claude = ProviderDescriptor(
        id: .claude,
        displayName: "Claude",
        credentialAccounts: [SubscriptionCredentialAccount.claudeOAuth],
        injectionKind: .claudeMetaEnabledPlusOptionalOAuth,
        configuredRule: .claudeAppOrLocalProbe,
        setup: .localCLI,
        credential: StoredCredentialFormat(
            adoptLegacy: { values in
                let entry = CredentialJSON.object(from: values[0])?["claudeAiOauth"] as? [String: Any]
                let token = entry?["accessToken"] as? String
                return (ProviderAccountIDGenerator.claudeAccountID(accessToken: token ?? values[0]), values[0])
            },
            preview: { raw, _ in
                let object = CredentialJSON.object(from: raw) ?? [:]
                let followsCLI = object["claudeAiOauth"] != nil || object["claude.ai_oauth"] != nil
                return AccountCredentialPreview(
                    cliSourceSummary: followsCLI ? "本机 Claude CLI（静默只读）" : "已保存凭证"
                )
            },
            rotate: CredentialRotationMerge.claude,
            check: {
                .evaluated(
                    SubscriptionCredentialEvaluator.claudeStatus(of: $0, now: Date()),
                    unusable: "Claude 凭证无效，请重新同步或粘贴"
                )
            },
            bridgeFields: StoredCredentialFormat.oauthBridgeFields
        )
    )

    static let grok = ProviderDescriptor(
        id: .grok,
        displayName: "Grok",
        credentialAccounts: [SubscriptionCredentialAccount.grokOAuth],
        injectionKind: .grokMetaEnabledPlusOptionalOAuth,
        configuredRule: .grokAppOrLocalProbe,
        setup: .localCLI,
        credential: StoredCredentialFormat(
            adoptLegacy: { values in
                let key = StoredCredentialParser.grokKey(from: values[0])
                return (ProviderAccountIDGenerator.grokAccountID(key: key ?? values[0]), values[0])
            },
            preview: { raw, _ in
                let followsCLI = CredentialJSON.object(from: raw) != nil
                return AccountCredentialPreview(
                    cliSourceSummary: followsCLI ? "本机 Grok CLI（静默只读）" : "已保存凭证"
                )
            },
            rotate: CredentialRotationMerge.topLevel,
            check: {
                .evaluated(
                    SubscriptionCredentialEvaluator.grokStatus(of: $0, now: Date()),
                    unusable: "Grok 凭证无效，请重新同步或粘贴"
                )
            },
            bridgeFields: StoredCredentialFormat.oauthBridgeFields
        )
    )

    /// 独立 PKCE OAuth 登录 (T40); 旧 T39 纯账号字符串不满足 OAuth 形状, 不交给 Collector.
    static let grokBot = ProviderDescriptor(
        id: .grokBot,
        displayName: "Grok Bot",
        collectorAppID: "grok-bot",
        credentialAccounts: [SubscriptionCredentialAccount.grokBotAccount],
        injectionKind: .grokBotQuotaAccounts,
        setup: .oauthLogin,
        credential: StoredCredentialFormat(
            preview: { raw, accountID in
                AccountCredentialPreview(
                    oauthIdentity: AccountCredentialPreview.grokBotIdentity(from: raw)
                        ?? String(accountID.prefix(8))
                )
            },
            rotate: CredentialRotationMerge.grokBot,
            check: {
                .evaluated(
                    SubscriptionCredentialEvaluator.grokBotStatus(of: $0, now: Date()),
                    unusable: "Grok Bot 凭证无效，请重新通过浏览器登录"
                )
            },
            bridgeFields: { raw in
                guard let oauth = GrokBotAccountIdentity.parseStoredOAuth(from: raw) else { return nil }
                var fields: [String: JSONValue] = ["access_token": .string(oauth.accessToken)]
                if let refresh = oauth.refreshToken, !refresh.isEmpty {
                    fields["refresh_token"] = .string(refresh)
                }
                if let expiry = oauth.expiry { fields["expiry"] = .string(String(expiry)) }
                return fields
            }
        )
    )

    /// 登录由官方 CLI 托管 (T62/T63); 令牌不交给 Collector.
    static let googleOne = ProviderDescriptor(
        id: .googleOne,
        displayName: "Google One AI",
        collectorAppID: "google-one",
        credentialAccounts: [SubscriptionCredentialAccount.googleOneAccount],
        injectionKind: .googleOneQuotaAccounts,
        setup: .oauthLogin,
        credential: StoredCredentialFormat(
            preview: { raw, accountID in
                let email = GoogleOneIdentity.parseStoredJSON(raw)?.email
                return AccountCredentialPreview(
                    cliSourceSummary: "Antigravity CLI",
                    oauthIdentity: email.flatMap(AccountCredentialPreview.maskEmail)
                        ?? String(accountID.prefix(8))
                )
            },
            check: { raw in
                let snapshot = GoogleOneStoredCredential.parseStoredJSON(raw)
                return .status(snapshot?.isSwitchable == true ? .ok : .needsRelogin)
            }
        )
    )

    /// 零配置跟随本机 CLI 登录态 (T66), 没有已存账号, 令牌不落盘、不续期、不写回.
    static let codebuddy = ProviderDescriptor(
        id: .codebuddy,
        displayName: "CodeBuddy",
        credentialAccounts: [],
        injectionKind: .codebuddyQuotaAccounts,
        configuredRule: .codebuddyLocalProbe,
        setup: .localCLI,
        credential: StoredCredentialFormat(
            preview: { _, _ in AccountCredentialPreview(cliSourceSummary: "本机 CodeBuddy CLI（只读）") }
        )
    )
}
