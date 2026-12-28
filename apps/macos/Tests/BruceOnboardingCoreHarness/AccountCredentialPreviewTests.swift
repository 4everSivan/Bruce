import BruceTestSupport
import Foundation
@testable import BruceOnboardingCore

// MARK: - C288 账号脱敏配置快照测试

private struct AccountCredentialPreviewTestFailure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw AccountCredentialPreviewTestFailure(description: message)
    }
}

extension BruceOnboardingCoreHarness {
    static func accountCredentialPreviewMaskingAndParsing() throws {
        // 1. 密钥与邮箱脱敏 (绝不泄露完整明文)
        try expect(
            AccountCredentialPreview.maskSecret("sk-oc-12345678908f2a") == "sk-oc•••••••8f2a",
            "长密钥应保留前 5 后 4 位脱敏"
        )
        try expect(
            AccountCredentialPreview.maskSecret("short12") == "sh••••••",
            "短密钥应只保留前 2 位脱敏"
        )
        try expect(AccountCredentialPreview.maskSecret("   ") == nil, "空串应返回 nil")
        try expect(
            AccountCredentialPreview.maskEmail("sivan@gmail.com") == "siv***@gmail.com",
            "邮箱应按前 3 位脱敏"
        )
        try expect(
            AccountCredentialPreview.maskEmail("ab@x.io") == "a***@x.io",
            "短邮箱前缀应保留 1 位脱敏"
        )

        let now = Date(timeIntervalSince1970: 1_766_600_000)

        // 2. DeepSeek 裸 API Key
        let dsRecord = ProviderAccountRecord(
            accountID: "sk-ds-12",
            displayName: "DeepSeek · 账号 1",
            credentialJSON: "sk-ds-secret-token-3d91",
            authorizationState: .connected,
            updatedAt: now
        )
        let dsPreview = AccountCredentialPreview.from(provider: .deepseek, record: dsRecord)
        try expect(dsPreview.maskedAPIKey == "sk-ds•••••••3d91", "DeepSeek 脱敏摘要错误")
        try expect(!(dsPreview.maskedAPIKey?.contains("secret") ?? false), "不得暴露明文片段")

        // 3. StepFun JSON API Key
        let sfRecord = ProviderAccountRecord(
            accountID: "sf1",
            displayName: "StepFun · 账号 1",
            credentialJSON: StepFunCredential.encode(apiKey: "step-live-abcdef9988"),
            authorizationState: .connected,
            updatedAt: now
        )
        let sfPreview = AccountCredentialPreview.from(provider: .stepfun, record: sfRecord)
        try expect(sfPreview.maskedAPIKey == "step-•••••••9988", "StepFun 脱敏摘要错误")

        // 4. 火山引擎 AK/SK
        let volcRecord = ProviderAccountRecord(
            accountID: "AKLT1234",
            displayName: "火山引擎 · 主账号",
            credentialJSON: #"{"accessKey":"AKLT123456789c4d","secretKey":"SUPER_SECRET_SK"}"#,
            authorizationState: .connected,
            updatedAt: now
        )
        let volcPreview = AccountCredentialPreview.from(provider: .volcengine, record: volcRecord)
        try expect(volcPreview.maskedAccessKey == "AKLT1•••••••9c4d", "火山 AK 脱敏错误")
        try expect(volcPreview.hasSecretKey, "火山 SK 应标记已保存")
        try expect(volcPreview.maskedAPIKey == nil, "火山不应回填 maskedAPIKey")

        // 5. Z.ai 国内站与国外站识别
        let zhipuCN = ProviderAccountRecord(
            accountID: "zp1",
            displayName: "Z.ai · 账号 1",
            credentialJSON: #"{"api_key":"4a9f00001111e21c.aB8x","base_url":"https://open.bigmodel.cn/api/paas/v4"}"#,
            authorizationState: .connected,
            updatedAt: now
        )
        let zpCNPreview = AccountCredentialPreview.from(provider: .zhipu, record: zhipuCN)
        try expect(zpCNPreview.zhipuSiteIsCN == true, "Z.ai 国内站判定错误")
        try expect(zpCNPreview.maskedAPIKey == "4a9f0•••••••aB8x", "Z.ai 脱敏摘要错误")

        let zhipuGlobal = ProviderAccountRecord(
            accountID: "zp2",
            displayName: "Z.ai · 国际号",
            credentialJSON: #"{"api_key":"9b1c00001111f32d.zZ9y","base_url":"https://api.z.ai/api/paas/v4"}"#,
            authorizationState: .connected,
            updatedAt: now
        )
        let zpGlobalPreview = AccountCredentialPreview.from(provider: .zhipu, record: zhipuGlobal)
        try expect(zpGlobalPreview.zhipuSiteIsCN == false, "Z.ai 国外站判定错误")

        // 6. OpenCode Workspace ID 回显与密钥脱敏
        let ocRecord = ProviderAccountRecord(
            accountID: "oc1",
            displayName: "OpenCode · 主工作区",
            credentialJSON: #"{"apiKey":"oc_sk_12345678908f2a","workspaceId":"wrk_01J9X8K2M4"}"#,
            authorizationState: .connected,
            updatedAt: now
        )
        let ocPreview = AccountCredentialPreview.from(provider: .opencodeGo, record: ocRecord)
        try expect(ocPreview.maskedAPIKey == "oc_sk•••••••8f2a", "OpenCode 脱敏摘要错误")
        try expect(ocPreview.workspaceId == "wrk_01J9X8K2M4", "OpenCode Workspace ID 回显错误")

        // 7. Claude 本机 CLI 与 Codex OAuth 脱敏身份
        let claudeRecord = ProviderAccountRecord(
            accountID: "cl1",
            displayName: "Claude · 本机 CLI",
            credentialJSON: #"{"claudeAiOauth":{"accessToken":"secret_tok"}}"#,
            authorizationState: .connected,
            updatedAt: now
        )
        let claudePreview = AccountCredentialPreview.from(provider: .claude, record: claudeRecord)
        try expect(claudePreview.cliSourceSummary == "本机 Claude CLI（静默只读）", "Claude 来源描述错误")

        let codexRecord = CodexAccountRecord(
            accountID: "acct-1234567890",
            email: "sivan@gmail.com",
            customName: "主账号",
            accessToken: "secret_access_token",
            refreshToken: "secret_refresh_token",
            authorizationState: .connected,
            credentialOrigin: .Bruce,
            updatedAt: now
        )
        let codexPreview = AccountCredentialPreview.from(codexRecord: codexRecord)
        try expect(codexPreview.oauthIdentity == "siv***@gmail.com", "Codex 邮箱脱敏错误")
        try expect(codexPreview.maskedAPIKey == nil, "Codex 不得暴露 token")

        // 8. 保留原密钥修改名称 / Z.ai 站点 / OpenCode Workspace ID 正常落盘且脱敏摘要同步更新
        let credStore = InMemoryCredentialStore()
        let zhipuStore = ProviderAccountStore(provider: .zhipu, credentialStore: credStore)
        let zhipuKey = "4a9f00001111e21c.aB8x"
        let zhipuID = ProviderAccountIDGenerator.zhipuAccountID(apiKey: zhipuKey)
        _ = try zhipuStore.addAccount(
            accountID: zhipuID,
            displayName: "Z.ai · 账号 1",
            credentialJSON: #"{"api_key":"4a9f00001111e21c.aB8x","base_url":"https://open.bigmodel.cn/api/paas/v4"}"#,
            now: now
        )
        try zhipuStore.renameAccount(accountID: zhipuID, displayName: "Z.ai · 主力号", now: now)
        try zhipuStore.upsertAccount(
            accountID: zhipuID,
            displayName: "Z.ai · 账号 2",
            credentialJSON: #"{"api_key":"4a9f00001111e21c.aB8x","base_url":"https://api.z.ai/api/paas/v4"}"#,
            now: now
        )
        guard let reloadedZhipu = try zhipuStore.loadRecord(for: zhipuID) else {
            throw AccountCredentialPreviewTestFailure(description: "Z.ai 落盘记录丢失")
        }
        try expect(reloadedZhipu.displayName == "Z.ai · 主力号", "切换站点不得丢失自定义名称")
        let reloadedZhipuPreview = AccountCredentialPreview.from(provider: .zhipu, record: reloadedZhipu)
        try expect(reloadedZhipuPreview.zhipuSiteIsCN == false, "Z.ai 站点切换未落盘")
        try expect(reloadedZhipuPreview.maskedAPIKey == "4a9f0•••••••aB8x", "Z.ai 保留原密钥摘要错误")

        let opencodeStore = ProviderAccountStore(provider: .opencodeGo, credentialStore: credStore)
        let ocKey = "oc_sk_12345678908f2a"
        let ocID = ProviderAccountIDGenerator.opencodeGoAccountID(apiKey: ocKey)
        _ = try opencodeStore.addAccount(
            accountID: ocID,
            displayName: "OpenCode · 主工作区",
            credentialJSON: #"{"apiKey":"oc_sk_12345678908f2a","workspaceId":"wrk_OLD"}"#,
            now: now
        )
        try opencodeStore.upsertAccount(
            accountID: ocID,
            displayName: "OpenCode · 账号 2",
            credentialJSON: #"{"apiKey":"oc_sk_12345678908f2a","workspaceId":"wrk_NEW99"}"#,
            now: now
        )
        try opencodeStore.renameAccount(accountID: ocID, displayName: "OpenCode · 团队区", now: now)
        guard let reloadedOC = try opencodeStore.loadRecord(for: ocID) else {
            throw AccountCredentialPreviewTestFailure(description: "OpenCode 落盘记录丢失")
        }
        try expect(reloadedOC.displayName == "OpenCode · 团队区", "OpenCode 改名未落盘")
        let reloadedOCPreview = AccountCredentialPreview.from(provider: .opencodeGo, record: reloadedOC)
        try expect(reloadedOCPreview.workspaceId == "wrk_NEW99", "OpenCode Workspace ID 未落盘")
        try expect(reloadedOCPreview.maskedAPIKey == "oc_sk•••••••8f2a", "OpenCode 保留原密钥摘要错误")
    }
}
