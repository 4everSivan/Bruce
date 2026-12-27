import Foundation
@testable import BruceOnboardingCore

private struct MockAgy: GoogleOneCommandRunning {
    var help = "Usage: agy login [flags]\n  --status   show login"
    var status = "Signed in as User@Example.org (Google OAuth)."
    var code: Int32 = 0
    var usageHelp = "--json"

    func run(executable: String, arguments: [String], timeout: TimeInterval) -> GoogleOneCommandOutput? {
        precondition(executable == "/test/agy" && timeout <= 5)
        if arguments == ["login", "--help"] {
            return GoogleOneCommandOutput(exitCode: 0, stderr: Data(help.utf8))
        }
        if arguments == ["usage", "--help"] {
            return GoogleOneCommandOutput(exitCode: 0, stdout: Data(usageHelp.utf8))
        }
        precondition(arguments == ["login", "--status"] && help.contains("--status"))
        return GoogleOneCommandOutput(exitCode: code, stdout: Data(status.utf8))
    }

    var result: GoogleOneLoginState { GoogleOneCLI(executable: "/test/agy", runner: self).status() }
}

@MainActor func googleOneStatusAndIdentity() throws {
    let active = MockAgy().result.identity
    try coreExpect(active?.email == "user@example.org", "登录邮箱须标准化")
    try coreExpect(active?.toStoredJSON() == #"{"email":"user@example.org"}"#, "只允许保存身份元数据")
    let old = GoogleOneIdentity.parseStoredJSON(#"{"email":"user@example.org","access_token":"obsolete"}"#)
    try coreExpect(old == active, "历史记录只能读取身份")
    try coreExpect(old?.accountID == ProviderAccountIDGenerator.googleOneAccountID(email: "USER@example.org"), "账号去重")
}

@MainActor func googleOneUnsupportedOrSignedOut() throws {
    try coreExpect(MockAgy(help: "Usage of agy:").result == .unsupported, "旧版不允许尝试登录")
    try coreExpect(MockAgy(usageHelp: "").result == .unsupported, "缺少结构化用量命令不得报告就绪")
    try coreExpect(MockAgy(code: 1).result == .signedOut, "退出码 1 不得当作已登录")
}

@MainActor func googleOneAmbiguousOrFailed() throws {
    for line in ["", "Signed in", "Signed in as invalid", "error: user@example.org",
                 "Signed in as a@example.org\nSigned in as b@example.org"] {
        try coreExpect(MockAgy(status: line).result == .unidentified, "无法唯一识别时禁止收录")
    }
    try coreExpect(MockAgy(code: 2).result == .failed, "错误输出不得当作登录成功")
}

@MainActor
func googleOneRegistryRotationPreviewAndRedlines() throws {
    let desc = ProviderRegistry.descriptor(for: .googleOne)
    try coreExpect(desc.injectionKind == .googleOneQuotaAccounts, "Google One 注入类型")
    let merged = CredentialRotationMerge.mergedAccountJSON(
        existingCredentialJSON: nil,
        update: CredentialRotationUpdate(provider: "google-one", accountId: "sample", tokens: ["access_token": "obsolete"]),
        providerID: .googleOne
    )
    try coreExpect(merged == nil, "禁止令牌轮换写入")
    let record = ProviderAccountRecord(accountID: "sample", displayName: "Sample",
        credentialJSON: #"{"email":"sample@example.org"}"#, authorizationState: .connected, updatedAt: Date())
    let preview = AccountCredentialPreview.from(provider: .googleOne, record: record)
    try coreExpect(preview.oauthIdentity == "sam***@example.org", "邮箱预览脱敏")
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    for file in ["BruceOnboardingCore/GoogleOneCLI.swift", "BruceApp/SubscriptionService+GoogleOne.swift",
                 "BruceOnboardingCore/GoogleOneAccountModels.swift"] {
        let code = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
        for forbidden in ["security", "state.vscdb", "access_token", "refresh_token", "pkill", "killall", "GOC" + "SPX-", "v1internal"] {
            try coreExpect(!code.contains(forbidden), "AGY 应只通过官方 CLI 操作")
        }
    }
}
