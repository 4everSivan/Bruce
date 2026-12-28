import Foundation
@testable import BruceOnboardingCore

extension BruceOnboardingCoreHarness {
    /// T66: CodeBuddy 本机 CLI 凭据只读探测、字段白名单、登录态判定与 Provider 注册.
    @MainActor
    static func codebuddyCredentialProbeAndRegistry() throws {
        // 1. Provider 注册与门禁
        let descriptor = ProviderRegistry.descriptor(for: .codebuddy)
        try coreExpect(descriptor.id == .codebuddy, "CodeBuddy descriptor id 错误")
        try coreExpect(
            descriptor.injectionKind == .codebuddyQuotaAccounts,
            "CodeBuddy injectionKind 应为 codebuddyQuotaAccounts"
        )
        try coreExpect(descriptor.credentialAccounts.isEmpty, "CodeBuddy 不应持有应用凭据槽")
        try coreExpect(
            descriptor.configuredRule == .codebuddyLocalProbe,
            "CodeBuddy configuredRule 应为 codebuddyLocalProbe"
        )
        try coreExpect(SubscriptionProviderID.codebuddy.displayName == "CodeBuddy", "CodeBuddy 展示名错误")
        try coreExpect(
            ConfiguredRuleEvaluator.evaluate(
                .codebuddyLocalProbe,
                accounts: [],
                inputs: .init(codebuddyLocalAvailable: true)
            ),
            "本机可用时 CodeBuddy 应 configured"
        )
        try coreExpect(
            !ConfiguredRuleEvaluator.evaluate(
                .codebuddyLocalProbe,
                accounts: [],
                inputs: .init(codebuddyLocalAvailable: false)
            ),
            "本机不可用时 CodeBuddy 应未配置"
        )
        try coreExpect(
            ProviderAccountKeys.legacyKeys(for: .codebuddy).isEmpty,
            "CodeBuddy 不应有旧单条凭据键"
        )
        try coreExpect(
            StoredCredentialParser.parse(
                provider: .codebuddy,
                credentialJSON: #"{"auth":{"accessToken":"tok"}}"#
            ) == nil,
            "CodeBuddy 不走通用持久凭证解析"
        )
        try coreExpect(
            CredentialRotationMerge.mergedAccountJSON(
                existingCredentialJSON: nil,
                update: CredentialRotationUpdate(
                    provider: "codebuddy",
                    accountId: "codebuddy-cli",
                    tokens: ["access_token": "rotated"]
                ),
                providerID: .codebuddy
            ) == nil,
            "CodeBuddy 不接收 Collector 轮换写回"
        )

        // 2. 沙箱临时目录探测路径
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-codebuddy-probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let authURL = CodeBuddyLocalCredentialProbe.authFileURL(homeURL: root)
        let markerURL = CodeBuddyLocalCredentialProbe.logoutMarkerURL(homeURL: root)
        try coreExpect(
            authURL.path.hasSuffix(
                "Library/Application Support/CodeBuddyExtension/Data/Public/auth/Tencent-Cloud.coding-copilot.info"
            ),
            "CodeBuddy 凭据路径与规则 23 不符: \(authURL.path)"
        )

        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
        // 2.1 文件缺失 → 未登录
        try coreExpect(
            CodeBuddyLocalCredentialProbe.status(homeURL: root, now: fixedNow) == .missing,
            "凭据文件缺失应判未登录"
        )
        let missingProbe = CodeBuddyLocalCredentialProbe.injectableCredential(homeURL: root, now: fixedNow)
        try coreExpect(missingProbe.credential == nil, "文件缺失不应注入凭据")

        // 2.2 正常登录: 只读取规则 23 字段并忽略其余敏感字段
        try FileManager.default.createDirectory(
            at: authURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let accessFutureMS = Int((fixedNow.timeIntervalSince1970 + 3600) * 1000)
        let refreshFuture = "2027-02-01T00:00:00Z"
        let credentialJSON = """
        {
          "auth": {
            "accessToken": "cb-secret-token-fixture",
            "domain": "www.codebuddy.cn",
            "expiresAt": \(accessFutureMS),
            "refreshExpiresAt": "\(refreshFuture)",
            "refreshToken": "cb-secret-refresh-fixture",
            "email": "private@example.test",
            "deviceId": "secret-device-fixture"
          },
          "account": {
            "uid": 12345,
            "enterpriseId": "ent-42",
            "nickname": "secret-nickname-fixture"
          },
          "unlisted": {"token": "secret-extra-fixture"}
        }
        """
        try Data(credentialJSON.utf8).write(to: authURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: authURL.path)
        let beforeData = try Data(contentsOf: authURL)
        let beforeEntries = try FileManager.default.contentsOfDirectory(atPath: authURL.deletingLastPathComponent().path).sorted()

        try coreExpect(
            CodeBuddyLocalCredentialProbe.status(homeURL: root, now: fixedNow) == .valid,
            "正常登录应判 valid"
        )
        let validProbe = CodeBuddyLocalCredentialProbe.injectableCredential(homeURL: root, now: fixedNow)
        guard let credential = validProbe.credential else {
            throw CoreTestFailure.expectation("正常登录应产出可注入凭据")
        }
        try coreExpect(validProbe.status == .valid, "状态应为 valid")
        let fields = credential.bridgeCredentialFields
        let expectedKeys: Set<String> = [
            "display_name", "access_token", "uid", "domain",
            "access_expires_at", "refresh_expires_at", "enterprise_id",
        ]
        try coreExpect(Set(fields.keys) == expectedKeys, "注入字段必须严格限定为规则 23 字段: \(fields.keys.sorted())")
        try coreExpect(fields["display_name"] == .string("CodeBuddy"), "display_name 错误")
        try coreExpect(fields["access_token"] == .string("cb-secret-token-fixture"), "access_token 错误")
        try coreExpect(fields["uid"] == .string("12345"), "数字 uid 应转为字符串")
        try coreExpect(fields["domain"] == .string("www.codebuddy.cn"), "domain 错误")
        try coreExpect(fields["enterprise_id"] == .string("ent-42"), "enterprise_id 错误")
        if case .double(let accessExp)? = fields["access_expires_at"] {
            try coreExpect(Int(accessExp) == accessFutureMS, "access_expires_at 数值错误")
        } else {
            throw CoreTestFailure.expectation("access_expires_at 应保留数值")
        }
        try coreExpect(fields["refresh_expires_at"] == .string(refreshFuture), "refresh_expires_at 错误")
        let encoded = String(describing: fields)
        for secret in ["cb-secret-refresh-fixture", "private@example.test", "secret-device-fixture", "secret-nickname-fixture", "secret-extra-fixture"] {
            try coreExpect(!encoded.contains(secret), "规则 23 以外字段进入注入载荷: \(secret)")
        }

        // 探测为只读: 文件内容/权限/目录项不变, 不写登出标记
        let afterData = try Data(contentsOf: authURL)
        try coreExpect(afterData == beforeData, "探测不得改写凭据文件")
        let afterEntries = try FileManager.default.contentsOfDirectory(atPath: authURL.deletingLastPathComponent().path).sorted()
        try coreExpect(afterEntries == beforeEntries, "探测不得在凭据目录创建文件: \(afterEntries)")
        try coreExpect(!FileManager.default.fileExists(atPath: markerURL.path), "探测不得写入登出标记")
        let permissions = try FileManager.default.attributesOfItem(atPath: authURL.path)[.posixPermissions] as? NSNumber
        try coreExpect(permissions?.intValue == 0o600, "探测不得改动凭据文件权限")

        // 2.3 仅 access 过期 → refreshPending, 仍可注入交 Rust 输出待续期空态
        let accessPastMS = Int((fixedNow.timeIntervalSince1970 - 60) * 1000)
        let refreshPendingJSON = """
        {"auth":{"accessToken":"tok-rp","domain":"www.codebuddy.cn","expiresAt":\(accessPastMS),"refreshExpiresAt":"\(refreshFuture)"},"account":{"uid":"u1"}}
        """
        try Data(refreshPendingJSON.utf8).write(to: authURL)
        try coreExpect(
            CodeBuddyLocalCredentialProbe.status(homeURL: root, now: fixedNow) == .refreshPending,
            "仅 access 过期应判 refreshPending"
        )
        let pendingProbe = CodeBuddyLocalCredentialProbe.injectableCredential(homeURL: root, now: fixedNow)
        try coreExpect(pendingProbe.status == .refreshPending && pendingProbe.credential != nil, "refreshPending 应允许注入")
        try coreExpect(
            SubscriptionCredentialEvaluator.codebuddyStatus(of: refreshPendingJSON, now: fixedNow) == .refreshPending,
            "Evaluator refreshPending 判定不一致"
        )

        // 2.4 refresh 过期 → expired
        let refreshPast = "2026-01-01T00:00:00Z"
        let expiredJSON = """
        {"auth":{"accessToken":"tok-ex","domain":"www.codebuddy.ai","expiresAt":\(accessFutureMS),"refreshExpiresAt":"\(refreshPast)"},"account":{"uid":"u1"}}
        """
        try Data(expiredJSON.utf8).write(to: authURL)
        try coreExpect(
            CodeBuddyLocalCredentialProbe.status(homeURL: root, now: fixedNow) == .expired,
            "refresh 过期应判 expired"
        )
        let expiredProbe = CodeBuddyLocalCredentialProbe.injectableCredential(homeURL: root, now: fixedNow)
        try coreExpect(expiredProbe.status == .expired && expiredProbe.credential != nil, "expired 快照仍应注入让 provider 输出已失效空态")
        try coreExpect(
            SubscriptionCredentialEvaluator.codebuddyStatus(of: expiredJSON, now: fixedNow) == .expired,
            "Evaluator expired 判定不一致"
        )

        // 2.5 北京时间字符串到期时间
        let beijingNow = ISO8601DateFormatter().date(from: "2027-01-15T04:00:00Z")!
        let beijingJSON = """
        {"auth":{"accessToken":"tok-bj","domain":"www.codebuddy.cn","expiresAt":"2027-01-15 12:00:01","refreshExpiresAt":"2027-02-01 00:00:00"},"account":{"uid":"u1"}}
        """
        try coreExpect(
            SubscriptionCredentialEvaluator.codebuddyStatus(of: beijingJSON, now: beijingNow) == .valid,
            "北京时间到期时间应可按 UTC+8 解析"
        )
        let beijingExpiredJSON = """
        {"auth":{"accessToken":"tok-bj","domain":"www.codebuddy.cn","expiresAt":"2027-01-15 11:59:59","refreshExpiresAt":"2027-02-01 00:00:00"},"account":{"uid":"u1"}}
        """
        try coreExpect(
            SubscriptionCredentialEvaluator.codebuddyStatus(of: beijingExpiredJSON, now: beijingNow) == .refreshPending,
            "北京时间已过期应判 refreshPending"
        )

        // 2.6 登出标记优先判未登录, 即使凭据文件仍存在
        try Data(validCredentialJSON(fixedNow: fixedNow).utf8).write(to: authURL)
        try Data().write(to: markerURL)
        try coreExpect(
            CodeBuddyLocalCredentialProbe.status(homeURL: root, now: fixedNow) == .missing,
            "存在登出标记应判未登录"
        )
        try coreExpect(
            CodeBuddyLocalCredentialProbe.injectableCredential(homeURL: root, now: fixedNow).credential == nil,
            "存在登出标记不得注入凭据"
        )
        try FileManager.default.removeItem(at: markerURL)

        // 2.7 损坏/缺字段
        try Data("{broken".utf8).write(to: authURL)
        try coreExpect(
            CodeBuddyLocalCredentialProbe.status(homeURL: root, now: fixedNow) == .malformed,
            "损坏 JSON 应判 malformed"
        )
        try coreExpect(
            SubscriptionCredentialEvaluator.codebuddyStatus(of: "{broken", now: fixedNow) == .malformed,
            "Evaluator 损坏 JSON 应判 malformed"
        )
        try Data(#"{"auth":{"domain":"www.codebuddy.cn"},"account":{"uid":"u1"}}"#.utf8).write(to: authURL)
        try coreExpect(
            CodeBuddyLocalCredentialProbe.status(homeURL: root, now: fixedNow) == .missing,
            "缺 accessToken 应判未登录"
        )
        try coreExpect(
            SubscriptionCredentialEvaluator.codebuddyStatus(
                of: #"{"auth":{"accessToken":"tok"},"account":{}}"#,
                now: fixedNow
            ) == .missing,
            "Evaluator 缺 uid 应判未登录"
        )
    }

    private static func validCredentialJSON(fixedNow: Date) -> String {
        let accessFutureMS = Int((fixedNow.timeIntervalSince1970 + 3600) * 1000)
        return """
        {"auth":{"accessToken":"cb-secret-token-fixture","domain":"www.codebuddy.cn","expiresAt":\(accessFutureMS),"refreshExpiresAt":"2027-02-01T00:00:00Z"},"account":{"uid":"u1"}}
        """
    }
}
