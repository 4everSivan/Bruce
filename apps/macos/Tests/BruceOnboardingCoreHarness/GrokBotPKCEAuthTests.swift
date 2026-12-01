import Foundation
@testable import BruceOnboardingCore

// MARK: - Grok Bot 独立 PKCE OAuth 与轮换合并 (T40, design/02 规则 18)

extension BruceOnboardingCoreHarness {
    private static func makeGrokBotJWT(sub: String, exp: Int64) -> String {
        let header = GrokBotPKCEFlow.base64URLNoPadding(Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8))
        let payloadObj: [String: Any] = ["sub": sub, "exp": exp, "type": "session"]
        let payloadData = try! JSONSerialization.data(withJSONObject: payloadObj, options: [.sortedKeys])
        let payload = GrokBotPKCEFlow.base64URLNoPadding(payloadData)
        return "\(header).\(payload).fixture-sig"
    }

    /// 账号键锚点、JWT 解析与 PKCE S256 挑战生成必须与 Collector (`grok_bot.rs`) 同口径.
    static func grokBotAccountKeyAndJWTContract() throws {
        try coreExpect(
            GrokBotAccountIdentity.accountKey(for: "grok|user_01") == "f827599c055f9a8a",
            "账号键必须与 Collector 对拍锚点一致"
        )
        try coreExpect(
            !GrokBotAccountIdentity.isValidAccount("")
                && !GrokBotAccountIdentity.isValidAccount("a\nb")
                && !GrokBotAccountIdentity.isValidAccount(String(repeating: "a", count: 257))
                && GrokBotAccountIdentity.isValidAccount("grok|user_01"),
            "账号标识校验与 Collector 同口径"
        )

        let jwt = makeGrokBotJWT(sub: "grok|user_01ABC", exp: 1_801_235_861)
        guard let claims = GrokBotAccountIdentity.parseJWT(jwt) else {
            throw CoreTestFailure.expectation("合法 JWT 应解析成功")
        }
        try coreExpect(claims.sub == "grok|user_01ABC", "sub 应原样保留")
        try coreExpect(claims.userID == "user_01ABC", "userID 取 sub 末段")
        try coreExpect(claims.exp == 1_801_235_861, "exp 应为 epoch 秒")
        try coreExpect(GrokBotAccountIdentity.parseJWT("not-a-jwt") == nil, "非 JWT 拒绝")
        try coreExpect(
            GrokBotAccountIdentity.parseJWT(makeGrokBotJWT(sub: "grok|bad;id", exp: 1_801_235_861)) == nil,
            "含分号的 userID 拒绝"
        )

        // PKCE S256 确定性校验 (RFC 7636 公开测试向量)
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let rfcChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        let session = GrokBotPKCEFlow.makeSession(
            verifier: rfcVerifier,
            uuid: "00000000-0000-4000-8000-000000000001"
        )
        try coreExpect(session.challenge == rfcChallenge, "PKCE S256 挑战应符合 RFC 7636")
        let comps = URLComponents(url: session.loginURL, resolvingAgainstBaseURL: false)
        let query = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        try coreExpect(comps?.host == "cursor.com", "登录主机应为 cursor.com")
        try coreExpect(comps?.path == "/loginDeepControl", "登录路径应为 /loginDeepControl")
        try coreExpect(query["challenge"] == rfcChallenge, "URL challenge")
        try coreExpect(query["uuid"] == "00000000-0000-4000-8000-000000000001", "URL uuid")
        try coreExpect(query["mode"] == "login", "URL mode=login")
        try coreExpect(query["redirectTarget"] == "cli", "URL redirectTarget=cli")
    }

    /// PKCE 轮询响应解析、状态评估 (含 T39 旧绑定识别) 与轮换写回.
    static func grokBotPollEvaluatorAndRotationContract() throws {
        let now = Date(timeIntervalSince1970: 1_796_093_951)
        let validJWT = makeGrokBotJWT(sub: "grok|user_01", exp: 1_801_235_861)
        let expiredJWT = makeGrokBotJWT(sub: "grok|user_01", exp: 1_796_000_000)

        // 1. 轮询解析: 404 pending / 200 authorized / 500 error / bad JWT
        let pending = GrokBotPKCEFlow.parsePollResponse(data: Data("Not found".utf8), statusCode: 404)
        try coreExpect(pending == .success(nil), "404 应为 pending")
        let pollJSON = #"{"accessToken":"\#(validJWT)","refreshToken":"fixture-rt","authId":"grok|user_01"}"#
        let authorized = GrokBotPKCEFlow.parsePollResponse(data: Data(pollJSON.utf8), statusCode: 200)
        guard case .success(let account?) = authorized else {
            throw CoreTestFailure.expectation("200 合法轮询响应应解析为账号: \(authorized)")
        }
        try coreExpect(account.accountID == "f827599c055f9a8a", "账号键应由 JWT sub 派生")
        try coreExpect(account.refreshToken == "fixture-rt", "refreshToken 应保留")
        try coreExpect(account.expiry == 1_801_235_861, "expiry 应取自 JWT exp")

        let serverErr = GrokBotPKCEFlow.parsePollResponse(data: Data(), statusCode: 500)
        try coreExpect(serverErr == .failure(.httpError(statusCode: 500)), "500 应失败")

        // 2. 凭证状态评估: valid / refreshPending / expired (无 refresh) / T39 旧纯串 → expired
        try coreExpect(
            SubscriptionCredentialEvaluator.grokBotStatus(of: account.credentialJSON, now: now) == .valid,
            "未过期 OAuth 应 valid"
        )
        let expWithRT = GrokBotAccountIdentity.encodeStoredOAuth(
            accessToken: expiredJWT,
            refreshToken: "fixture-rt",
            expiry: 1_796_000_000
        )!
        try coreExpect(
            SubscriptionCredentialEvaluator.grokBotStatus(of: expWithRT, now: now) == .refreshPending,
            "过期但含 refreshToken 应 refreshPending"
        )
        let expNoRT = GrokBotAccountIdentity.encodeStoredOAuth(
            accessToken: expiredJWT,
            refreshToken: nil,
            expiry: 1_796_000_000
        )!
        try coreExpect(
            SubscriptionCredentialEvaluator.grokBotStatus(of: expNoRT, now: now) == .expired,
            "过期且无 refreshToken 应 expired"
        )
        try coreExpect(
            SubscriptionCredentialEvaluator.grokBotStatus(of: "grok|user_01", now: now) == .expired,
            "T39 遗留纯账号字符串绑定应判 expired (待重新登录)"
        )
        try coreExpect(
            SubscriptionCredentialEvaluator.grokBotStatus(of: "", now: now) == .missing,
            "空串应 missing"
        )
        try coreExpect(
            SubscriptionCredentialEvaluator.grokBotStatus(of: #"{"bad":1}"#, now: now) == .malformed,
            "未知 JSON 对象应 malformed"
        )

        // 3. 令牌轮换写回: 更新 accessToken 与 expiry, 服务端不轮换 refresh_token 时保留原 refreshToken
        try coreExpect(
            CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "grok-bot")
                && CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "grokBot"),
            "grok-bot 应支持账号级轮换写回"
        )
        let nextJWT = makeGrokBotJWT(sub: "grok|user_01", exp: 1_806_000_000)
        guard let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: account.credentialJSON,
            update: CredentialRotationUpdate(
                provider: "grok-bot",
                accountId: "f827599c055f9a8a",
                tokens: [
                    "access_token": nextJWT,
                    "expiry": "1806000000",
                ]
            ),
            providerID: .grokBot
        ), let parsedMerged = GrokBotAccountIdentity.parseStoredOAuth(from: merged) else {
            throw CoreTestFailure.expectation("Grok Bot 轮换写回合并失败")
        }
        try coreExpect(parsedMerged.accessToken == nextJWT, "accessToken 应更新")
        try coreExpect(parsedMerged.refreshToken == "fixture-rt", "未轮换时应保留原 refreshToken")
        try coreExpect(parsedMerged.expiry == 1_806_000_000, "expiry 应更新")
    }

    /// 注册表与各 provider 分派表: Grok Bot 走独立多账号存储、支持轮换、无旧单条键迁移.
    static func grokBotRegistryAndDispatch() throws {
        let descriptor = ProviderRegistry.descriptor(for: .grokBot)
        try coreExpect(descriptor.injectionKind == .grokBotQuotaAccounts, "injectionKind")
        try coreExpect(
            descriptor.credentialAccounts == [SubscriptionCredentialAccount.grokBotAccount],
            "credentialAccounts"
        )
        try coreExpect(descriptor.configuredRule == .allCredentialAccountsNonEmpty, "configuredRule")
        try coreExpect(SubscriptionProviderID.grokBot.displayName == "Grok Bot", "展示名")
        try coreExpect(SubscriptionProviderID.grokBot.rawValue == "grokBot", "rawValue 与 collector provider 同值")
        try coreExpect(ProviderAccountKeys.legacyKeys(for: .grokBot).isEmpty, "无旧单条键")
        try coreExpect(
            StoredCredentialParser.parse(provider: .grokBot, credentialJSON: "grok|user_01") == nil,
            "Grok Bot 不按 API key 解析"
        )
    }
}
