import BruceTestSupport
import Foundation
@testable import BruceOnboardingCore

// MARK: - Credential rotation merge / login discovery

extension BruceOnboardingCoreHarness {
    // MARK: - Credential rotation merge

    /// 仅支持有多账号 record 的 provider 走轮换写回.
    static func rotationMergeMapsKnownProviders() throws {
        try coreExpect(
            CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "claude"),
            "claude 必须支持按账号轮换"
        )
        try coreExpect(
            CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "grok"),
            "grok 必须支持按账号轮换"
        )
        try coreExpect(
            !CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "stepfun"),
            "stepfun 已切换 API Key, 不参与 OAuth 轮换"
        )
        try coreExpect(
            !CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "kimi"),
            "kimi 不参与 OAuth 轮换"
        )
        try coreExpect(
            !CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "ollama"),
            "ollama API Key 不参与 OAuth 轮换"
        )
        try coreExpect(
            !CredentialRotationMerge.supportsAccountScopedRotation(forProvider: "unknown"),
            "未知 provider 不得轮换"
        )
    }

    /// C278: stepfun 已切换官方 API Key, 不再产生轮换写回.
    static func rotationMergeStepFunSupported() throws {
        let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: StepFunCredential.encode(apiKey: "sk-old"),
            update: CredentialRotationUpdate(
                provider: "stepfun",
                accountId: "acc-1",
                tokens: ["access_token": "new-refreshed-token"]
            ),
            providerID: .stepfun
        )
        try coreExpect(
            merged == nil,
            "stepfun 不再参与轮换写回, got \(merged ?? "nil")"
        )
    }

    /// T41: ollama API Key 不参与 OAuth 轮换, 无令牌写回.
    static func rotationMergeOllamaRejected() throws {
        let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: "ollama-old-key",
            update: CredentialRotationUpdate(
                provider: "ollama",
                accountId: "acc-1",
                tokens: ["access_token": "new-token"]
            ),
            providerID: .ollama
        )
        try coreExpect(merged == nil, "ollama 不轮换必须返回 nil, got \(merged ?? "nil")")
    }

    /// kimi: API key 不参与 OAuth 轮换.
    static func rotationMergeKimiRejected() throws {
        let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: #"{"access_token":"old-a"}"#,
            update: CredentialRotationUpdate(
                provider: "kimi",
                accountId: "default",
                tokens: ["access_token": "new-a", "refresh_token": "new-r"]
            ),
            providerID: .kimi
        )
        try coreExpect(merged == nil, "kimi 不轮换必须返回 nil, got \(merged ?? "nil")")
    }

    /// Codex 令牌链由 CodexTokenManager 独占, rotation 条目被明确拒绝.
    static func rotationMergeCodexRejected() throws {
        let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: nil,
            update: CredentialRotationUpdate(
                provider: "codex",
                accountId: "acc-1",
                tokens: ["access_token": "na", "refresh_token": "nr"]
            ),
            providerID: .codex
        )
        try coreExpect(
            merged == nil,
            "codex 轮换写回必须被拒绝, got \(merged ?? "nil")"
        )
    }

    /// 白名单外键被过滤; 空令牌返回 nil.
    static func rotationMergeFiltersKeysAndRejectsUnknown() throws {
        let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: #"{"keep":"yes"}"#,
            update: CredentialRotationUpdate(
                provider: "claude",
                accountId: "default",
                tokens: ["access_token": "a", "evil": "x"]
            ),
            providerID: .claude
        )
        // C171: Claude 写回恒生成 Collector 可读的嵌套 claudeAiOauth.
        try coreExpect(
            merged == #"{"access_token":"a","claudeAiOauth":{"accessToken":"a"},"keep":"yes"}"#,
            "白名单外键必须过滤, got \(merged ?? "nil")"
        )
        try coreExpect(
            CredentialRotationMerge.mergedAccountJSON(
                existingCredentialJSON: nil,
                update: CredentialRotationUpdate(
                    provider: "claude", accountId: "default",
                    tokens: ["access_token": "a"]
                ),
                providerID: .claude
            ) != nil,
            "有效令牌必须生成新 JSON"
        )
        try coreExpect(
            CredentialRotationMerge.mergedAccountJSON(
                existingCredentialJSON: nil,
                update: CredentialRotationUpdate(
                    provider: "claude", accountId: "default",
                    tokens: ["access_token": ""]
                ),
                providerID: .claude
            ) == nil,
            "空令牌必须返回 nil"
        )
    }

    /// Claude OAuth 轮换写回时必须同步更新嵌套的 claudeAiOauth 字段 (accessToken, refreshToken, expiresAt).
    static func rotationMergeClaudeUpdatesNestedOAuthFields() throws {
        let existing = """
        {
            "claudeAiOauth": {
                "accessToken": "old-access",
                "refreshToken": "old-refresh",
                "expiresAt": 1700000000000,
                "scopes": ["user:read"]
            }
        }
        """
        let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: existing,
            update: CredentialRotationUpdate(
                provider: "claude",
                accountId: "claude-cli",
                tokens: [
                    "access_token": "new-access",
                    "refresh_token": "new-refresh",
                    "expiry": "1700028800"
                ]
            ),
            providerID: .claude
        )
        guard let merged,
              let data = merged.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = dict["claudeAiOauth"] as? [String: Any] else {
            throw CoreTestFailure.expectation("claude 轮换写回未能生成合法的嵌套 JSON: \(merged ?? "nil")")
        }

        try coreExpect(
            oauth["accessToken"] as? String == "new-access",
            "claudeAiOauth.accessToken 未被更新"
        )
        try coreExpect(
            oauth["refreshToken"] as? String == "new-refresh",
            "claudeAiOauth.refreshToken 未被更新"
        )
        try coreExpect(
            oauth["expiresAt"] as? Int64 == 1700028800000,
            "claudeAiOauth.expiresAt 毫秒数未被正确更新"
        )
        try coreExpect(
            (oauth["scopes"] as? [String]) == ["user:read"],
            "claudeAiOauth 原有 scopes 必须被保留"
        )
        try coreExpect(
            dict["access_token"] as? String == "new-access",
            "顶层 access_token 未被同步更新"
        )
    }

    /// C171: 首次写回零配置 claude-cli (尚无已存记录) 也必须生成 Collector 可读的嵌套
    /// claudeAiOauth; 只写顶层键时 Collector 读不到新 refresh token, 下一轮回落到已被
    /// 轮换作废的 CLI 令牌.
    static func rotationMergeClaudeCreatesNestedOAuthForNewCLIRecord() throws {
        let merged = CredentialRotationMerge.mergedAccountJSON(
            existingCredentialJSON: nil,
            update: CredentialRotationUpdate(
                provider: "claude",
                accountId: "claude-cli",
                tokens: [
                    "access_token": "new-access",
                    "refresh_token": "new-refresh",
                    "expiry": "1700028800"
                ]
            ),
            providerID: .claude
        )
        guard let merged,
              let data = merged.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = dict["claudeAiOauth"] as? [String: Any] else {
            throw CoreTestFailure.expectation("新建 claude-cli 记录缺少嵌套 claudeAiOauth: \(merged ?? "nil")")
        }
        try coreExpect(oauth["accessToken"] as? String == "new-access", "accessToken 未写入嵌套条目")
        try coreExpect(oauth["refreshToken"] as? String == "new-refresh", "refreshToken 未写入嵌套条目")
        try coreExpect(oauth["expiresAt"] as? Int64 == 1700028800000, "expiresAt 应为毫秒")
    }

    /// C172: Claude 轮换写回与 Windows lifecycle::merge_claude_tokens 共享对拍
    /// (tests/fixtures/credential-rotation-parity), 只比 expectedKey 下的嵌套条目.
    static func rotationMergeClaudeMatchesSharedParityFixture() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/credential-rotation-parity/claude.json")
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        guard let cases = fixture?["cases"] as? [[String: Any]], !cases.isEmpty else {
            throw CoreTestFailure.expectation("credential rotation parity fixture 格式无效")
        }
        for item in cases {
            let name = item["name"] as? String ?? "?"
            guard let tokens = item["tokens"] as? [String: String],
                  let key = item["expectedKey"] as? String,
                  let expected = item["expected"] as? [String: Any] else {
                throw CoreTestFailure.expectation("parity case 格式无效: \(name)")
            }
            var existing: String?
            if let oauth = item["oauth"] as? [String: Any] {
                existing = String(
                    data: try JSONSerialization.data(withJSONObject: oauth, options: [.sortedKeys]),
                    encoding: .utf8
                )
            }
            let merged = CredentialRotationMerge.mergedAccountJSON(
                existingCredentialJSON: existing,
                update: CredentialRotationUpdate(provider: "claude", accountId: "acc", tokens: tokens),
                providerID: .claude
            )
            guard let merged,
                  let dict = (try? JSONSerialization.jsonObject(with: Data(merged.utf8))) as? [String: Any],
                  let nested = dict[key] as? [String: Any] else {
                throw CoreTestFailure.expectation("\(name): 缺少嵌套条目 \(key): \(merged ?? "nil")")
            }
            try coreExpect(
                (nested as NSDictionary).isEqual(to: expected),
                "\(name): 与 Windows 对拍不一致, got \(nested)"
            )
        }
    }

    // MARK: - 任务 5: 登录接入与账号发现

    /// 永不触发的 stub OAuth 客户端 (登录测试只验证入库, 不发起网络).
    final class StubOAuthClient: CodexOAuthClientProtocol {
        func refreshRequest(refreshToken: String) -> URLRequest {
            URLRequest(url: URL(string: "https://example.invalid/token")!)
        }
        func perform(
            _ request: URLRequest,
            session: (any URLSessionProtocol)?
        ) async -> Result<CodexTokenResponse, CodexOAuthClientError> {
            .failure(.networkUnreachable)
        }
    }

    /// 1. Bruce 设备码登录成功后写入 credentialOrigin=Bruce 的完整 v2 记录.
    static func codexLoginStoresCompleteV2Record() async throws {
        let memory = InMemoryCredentialStore()
        let store = CodexCredentialStore(store: memory)
        let client = StubOAuthClient()
        let manager = CodexTokenManager(store: store, client: client)
        let idToken = try makeUnsignedJWT(payload: [
            "https://api.openai.com/auth": ["chatgpt_account_id": "acct-7"],
            "email": "login@example.com",
        ])
        let tokens = CodexDeviceFlow.TokenSet(
            idToken: idToken,
            accessToken: "at-login",
            refreshToken: "rt-login",
            expiresIn: 3600,
            receivedAt: Date(timeIntervalSince1970: 1_752_000_000)
        )
        let accountID = CodexIDTokenParser.accountID(of: tokens.idToken)
        try coreExpect(accountID == "acct-7", "账号 id 解析失败")
        try await manager.storeLoginResult(
            accountID: accountID!,
            email: "login@example.com",
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            idToken: tokens.idToken,
            expiresAt: tokens.receivedAt.addingTimeInterval(tokens.expiresIn ?? 0)
        )
        let record = try store.loadRecord(for: "acct-7")
        try coreExpect(record != nil, "v2 记录必须存在")
        try coreExpect(record?.credentialOrigin == .Bruce, "来源必须为 Bruce")
        try coreExpect(record?.authorizationState == .connected, "必须为已连接")
        try coreExpect(record?.accessToken == "at-login", "access token 不符")
        try coreExpect(record?.refreshToken == "rt-login", "refresh token 不符")
        try coreExpect(record?.email == "login@example.com", "email 不符")
        // 旧整体账号库键不得写入
        let legacy = try memory.loadCredential(
            forAccount: SubscriptionCredentialAccount.codexAccounts
        )
        try coreExpect(legacy == nil, "登录不得写旧整体账号库")
        // 完整令牌不进入 v2 索引
        let index = try store.loadIndex()
        try coreExpect(index.accounts.count == 1, "索引账号数不符")
        try coreExpect(
            index.accounts.first?.email == "login@example.com",
            "索引 email 不符"
        )
    }

    /// 2. CC Switch 发现只保存账号元数据, 状态为 needsReauthorization.
    static func ccSwitchDiscoveryKeepsMetadataOnly() async throws {
        let memory = InMemoryCredentialStore()
        let store = CodexCredentialStore(store: memory)
        let json = """
            {"accounts": {
              "acct-a": {"email": "a@example.com",
                         "refresh_token": "rt-a", "access_token": "at-a"},
              "acct-b": {"email": "b@example.com",
                         "refresh_token": "rt-b", "access_token": "at-b"}
            }}
            """
        let discovered = try CodexDiscovery.fromCCSwitchAccountsJSON(json)
        try coreExpect(discovered.count == 2, "CC Switch 账号数不符")
        try coreExpect(
            discovered.allSatisfy { $0.authorizationState == .needsReauthorization },
            "发现账号必须为 needsReauthorization"
        )
        try coreExpect(
            discovered.allSatisfy { $0.credentialOrigin == .legacyCCSwitchDiscovery },
            "发现账号来源必须为 legacyCCSwitchDiscovery"
        )
        try store.saveDiscoveredAccounts(discovered, now: Date(timeIntervalSince1970: 1_752_000_000))
        let record = try store.loadRecord(for: "acct-a")
        try coreExpect(record != nil, "记录必须存在")
        try coreExpect(record?.email == "a@example.com", "email 不符")
        try coreExpect(record?.accessToken == nil, "不得保存 access token")
        try coreExpect(record?.refreshToken == nil, "不得保存 refresh token")
        try coreExpect(record?.authorizationState == .needsReauthorization, "状态不符")
        // 旧整体账号库键不得写入
        let legacy = try memory.loadCredential(
            forAccount: SubscriptionCredentialAccount.codexAccounts
        )
        try coreExpect(legacy == nil, "发现不得写旧整体账号库")
        let index = try store.loadIndex()
        try coreExpect(index.accounts.count == 2, "索引账号数不符")
    }

    /// 3. Codex CLI 发现同样只保存元数据, 不导入 token.
    static func cliDiscoveryKeepsMetadataOnly() throws {
        let memory = InMemoryCredentialStore()
        let store = CodexCredentialStore(store: memory)
        let json = """
            {"tokens": {
              "account_id": "acct-c",
              "refresh_token": "rt-c",
              "access_token": "at-c",
              "id_token": "id-c",
              "email": "c@example.com"
            }}
            """
        let discovered = try CodexDiscovery.fromCLIAuthJSON(json)
        try coreExpect(discovered.count == 1, "CLI 账号数不符")
        try coreExpect(
            discovered.allSatisfy { $0.authorizationState == .needsReauthorization },
            "CLI 发现账号必须为 needsReauthorization"
        )
        try coreExpect(
            discovered.allSatisfy { $0.credentialOrigin == .legacyCCSwitchDiscovery },
            "CLI 发现来源不符"
        )
        try store.saveDiscoveredAccounts(discovered, now: Date(timeIntervalSince1970: 1_752_000_000))
        let record = try store.loadRecord(for: "acct-c")
        try coreExpect(record?.email == "c@example.com", "email 不符")
        try coreExpect(record?.accessToken == nil, "不得保存 access token")
        try coreExpect(record?.refreshToken == nil, "不得保存 refresh token")
        try coreExpect(record?.idToken == nil, "不得保存 id token")
        // CLI 认证文件键不得写入 Keychain
        let legacy = try memory.loadCredential(
            forAccount: SubscriptionCredentialAccount.codexAccounts
        )
        try coreExpect(legacy == nil, "CLI 发现不得写旧整体账号库")
    }

    /// 4. “发现”不会修改被读取文件的内容哈希、大小和修改时间.
    static func discoveryNeverWritesSourceFiles() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-discovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempDir, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let ccURL = tempDir.appendingPathComponent("codex_oauth_auth.json")
        let ccJSON = """
            {"accounts": {
              "acct-a": {"email": "a@example.com",
                         "refresh_token": "rt-a", "access_token": "at-a"}
            }}
            """
        try Data(ccJSON.utf8).write(to: ccURL)
        let cliURL = tempDir.appendingPathComponent("auth.json")
        let cliJSON = """
            {"tokens": {
              "account_id": "acct-c",
              "refresh_token": "rt-c",
              "access_token": "at-c"
            }}
            """
        try Data(cliJSON.utf8).write(to: cliURL)

        let ccBefore = try snapshot(of: ccURL)
        let cliBefore = try snapshot(of: cliURL)
        let memory = InMemoryCredentialStore()
        let store = CodexCredentialStore(store: memory)
        // 与设置页两个"发现"按钮同样的步骤: 读文件文本 → 解析 → 只存账号元数据.
        let now = Date(timeIntervalSince1970: 1_752_000_000)
        try store.saveDiscoveredAccounts(
            CodexDiscovery.fromCCSwitchAccountsJSON(String(contentsOf: ccURL, encoding: .utf8)), now: now
        )
        try store.saveDiscoveredAccounts(
            CodexDiscovery.fromCLIAuthJSON(String(contentsOf: cliURL, encoding: .utf8)), now: now
        )
        let found = Set(try store.loadIndex().accounts.map(\.accountID))
        try coreExpect(
            found == ["acct-a", "acct-c"], "两处来源的账号都应被发现"
        )
        let ccAfter = try snapshot(of: ccURL)
        let cliAfter = try snapshot(of: cliURL)
        try coreExpect(ccAfter == ccBefore, "CC Switch 文件被修改")
        try coreExpect(cliAfter == cliBefore, "CLI 认证文件被修改")
    }

    static func snapshot(of url: URL) throws -> (Data, UInt64, Date) {
        let data = try Data(contentsOf: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (
            data,
            (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
            (attributes[.modificationDate] as? Date) ?? Date.distantPast
        )
    }

    /// 5. 重新授权只替换当前账号记录, 不覆盖其他账号.
    static func reauthorizationReplacesOnlyCurrentAccount() async throws {
        let memory = InMemoryCredentialStore()
        let store = CodexCredentialStore(store: memory)
        let now = Date(timeIntervalSince1970: 1_752_000_000)
        try store.saveDiscoveredAccounts(
            [CodexDiscovery.Account(
                accountID: "acct-a", email: "a@example.com",
                authorizationState: .needsReauthorization,
                credentialOrigin: .legacyCCSwitchDiscovery
            )],
            now: now
        )
        try store.saveRecord(CodexAccountRecord(
            accountID: "acct-b",
            email: "b@example.com",
            accessToken: "at-b",
            refreshToken: "rt-b",
            accessTokenExpiresAt: now.addingTimeInterval(3600),
            authorizationState: .connected,
            credentialOrigin: .Bruce,
            updatedAt: now
        ))
        // 重新授权 acct-a: 替换该账号记录
        try store.saveRecord(CodexAccountRecord(
            accountID: "acct-a",
            email: "a@example.com",
            accessToken: "at-a-new",
            refreshToken: "rt-a-new",
            accessTokenExpiresAt: now.addingTimeInterval(3600),
            authorizationState: .connected,
            credentialOrigin: .Bruce,
            updatedAt: now
        ))
        let recordA = try store.loadRecord(for: "acct-a")
        try coreExpect(recordA?.accessToken == "at-a-new", "acct-a 未被替换")
        try coreExpect(recordA?.credentialOrigin == .Bruce, "acct-a 来源未更新")
        let recordB = try store.loadRecord(for: "acct-b")
        try coreExpect(recordB?.accessToken == "at-b", "acct-b 被覆盖")
        try coreExpect(recordB?.refreshToken == "rt-b", "acct-b 被覆盖")
        let index = try store.loadIndex()
        try coreExpect(index.accounts.count == 2, "索引账号数不符")
    }

    /// 6. 断开账号删除 Bruce Keychain 记录, 不写第三方文件.
    static func disconnectRemovesRecordButKeepsOthers() async throws {
        let memory = InMemoryCredentialStore()
        let store = CodexCredentialStore(store: memory)
        let now = Date(timeIntervalSince1970: 1_752_000_000)
        for (id, email) in ["acct-a": "a@example.com", "acct-b": "b@example.com"] {
            try store.saveRecord(CodexAccountRecord(
                accountID: id,
                email: email,
                accessToken: "at-\(id)",
                refreshToken: "rt-\(id)",
                accessTokenExpiresAt: now.addingTimeInterval(3600),
                authorizationState: .connected,
                credentialOrigin: .Bruce,
                updatedAt: now
            ))
        }
        try store.deleteRecord(for: "acct-a")
        let recordA = try store.loadRecord(for: "acct-a")
        try coreExpect(recordA == nil, "acct-a 记录必须删除")
        let recordB = try store.loadRecord(for: "acct-b")
        try coreExpect(recordB?.accessToken == "at-acct-b", "acct-b 必须保留")
        let keychainKeyA = CodexCredentialKeys.accountKey(for: "acct-a")
        let keychainValueA = try memory.loadCredential(forAccount: keychainKeyA)
        try coreExpect(keychainValueA == nil, "Keychain 项必须删除")
        let index = try store.loadIndex()
        try coreExpect(index.accounts.count == 1, "索引必须只保留 acct-b")
        try coreExpect(index.accounts.first?.accountID == "acct-b", "索引剩余账号不符")
    }

}
