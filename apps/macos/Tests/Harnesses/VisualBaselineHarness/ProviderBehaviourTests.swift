import BruceTestSupport
import Foundation
import XCTest
@testable import BruceApp
@testable import BruceAppCore
@testable import BruceOnboardingCore

/// 十五家订阅服务的接入行为 (C320): 注册信息、凭证解析、迁移、脱敏摘要、令牌轮换、采集注入,
/// 以及添加、编辑、校验三条流程, 与 `tests/fixtures/provider-behaviour/recorded.json` 逐行比较。
///
/// 网络请求全部由替身应答。新增服务或有意改变行为时, 先看失败信息里的差异, 再重录:
/// `BRUCE_RECORD_PROVIDER_BEHAVIOUR=1 BRUCE_REPO_ROOT=$PWD swift test --package-path apps/macos --filter ProviderBehaviour`
final class ProviderBehaviourTests: XCTestCase {
    private typealias Record = [String: [String: [String]]]

    @MainActor
    func testMatchesRecording() throws {
        let file = BaselineEnvironment.root
            .appendingPathComponent("tests/fixtures/provider-behaviour/recorded.json")
        var current: Record = [:]
        try BaselineEnvironment.withStandIns { directory, artifacts in
            StubHTTP.exchange()
            defer { StubHTTP.exchange() }
            for provider in SubscriptionProviderID.allCases {
                let board = try ProviderBench(provider: provider, sample: BaselineSample(
                    directory: directory.appendingPathComponent(provider.rawValue),
                    artifacts: artifacts, style: .nothing, appearance: .light
                ))
                current[provider.rawValue] = [
                    "1-registry": board.registry(), "2-credentials": board.credentials(),
                    "3-injection": try board.injection(directory), "4-flows": board.flows(),
                ]
            }
        }
        if ProcessInfo.processInfo.environment["BRUCE_RECORD_PROVIDER_BEHAVIOUR"] == "1" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try (encoder.encode(current) + Data("\n".utf8)).write(to: file)
            return
        }
        let recorded = try JSONDecoder().decode(Record.self, from: Data(contentsOf: file))
        XCTAssertEqual(Set(current.keys), Set(recorded.keys), "服务清单与记录不一致")
        for (provider, parts) in current {
            for (part, lines) in parts {
                let expected = recorded[provider]?[part] ?? []
                for change in lines.difference(from: expected) {
                    switch change {
                    case let .remove(_, line, _): XCTFail("\(provider) \(part) 少了: \(line)")
                    case let .insert(_, line, _): XCTFail("\(provider) \(part) 多了: \(line)")
                    }
                }
            }
        }
    }
}

/// 对一家服务执行全部操作, 每一步记成一行文字。
@MainActor
private struct ProviderBench {
    let provider: SubscriptionProviderID
    let sample: BaselineSample

    private var model: AppModel { sample.model }
    private var coordinator: OnboardingCoordinator { sample.coordinator }
    private var catalog: SubscriptionProviderConfigCatalog.Type { SubscriptionProviderConfigCatalog.self }

    // MARK: 样例凭证 (均为虚构)

    private static let email = "someone" + "@" + "example.invalid"
    private static let jwt: String = {
        func part(_ value: String) -> String {
            Data(value.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return [part(#"{"alg":"none"}"#), part(#"{"sub":"idp|user_01","exp":1893456000}"#), "c2ln"]
            .joined(separator: ".")
    }()

    private static let samples: [(name: String, json: String)] = [
        ("空", ""), ("空白", "  "), ("纯文本", "fixture-plain-1"), ("带空格", " fixture plain "),
        ("坏 JSON", "{"), ("空对象", "{}"),
        ("api_key", #"{"api_key":" fixture-key-1 "}"#),
        ("api_key+base_url", #"{"api_key":"fixture.key-2","base_url":"https://api.z.ai/api/paas/v4"}"#),
        ("空 base_url", #"{"api_key":"fixture.key-2","base_url":""}"#),
        ("apiKey+balance", #"{"apiKey":"fixture-key-3","balance":3.5}"#),
        ("apiKey+workspaceId", #"{"apiKey":"fixture-key-4","workspaceId":" wrk_1 "}"#),
        ("accessKey+secretKey", #"{"accessKey":"fixture-access","secretKey":"fixture-secret"}"#),
        ("空 secretKey", #"{"accessKey":"fixture-access","secretKey":""}"#),
        ("claudeAiOauth", #"{"claudeAiOauth":{"accessToken":"fixture-claude","expiresAt":1893456000000,"refreshToken":"fixture-refresh"}}"#),
        ("claude.ai_oauth 已过期", #"{"claude.ai_oauth":{"accessToken":"fixture-claude-2","expiresAt":1000}}"#),
        ("claude 可刷新", #"{"claudeAiOauth":{"accessToken":"fixture-claude-3","expiresAt":1000,"refreshToken":"fixture-refresh"}}"#),
        ("grok scope", #"{"https://auth.x.ai::fixture":{"key":"fixture-grok","expires_at":"2030-01-01T00:00:00Z"}}"#),
        ("grok 已过期", #"{"https://auth.x.ai::fixture":{"key":"fixture-grok-2","expires_at":"2020-01-01T00:00:00Z"}}"#),
        ("accessToken JWT", #"{"accessToken":"\#(jwt)","refreshToken":"fixture-refresh","expiry":"1893456000","email":"\#(email)"}"#),
        ("JWT 已过期", #"{"accessToken":"\#(jwt)","expiry":"1000","sub":"idp|user_01"}"#),
        ("旧账号绑定", "idp|user_01"),
        ("只有 email", #"{"email":"\#(email)"}"#),
        ("email 缺刷新令牌", #"{"email":"\#(email)","access_token":"fixture-google"}"#),
        ("email+刷新令牌", #"{"email":"\#(email)","access_token":"fixture-google","refresh_token":"fixture-refresh"}"#),
        ("email+token", #"{"email":"\#(email)","token":{"access_token":"fixture-google","refresh_token":"fixture-refresh"},"access_token":"fixture-google"}"#),
    ]

    /// 逐一走校验与编辑流程的已存内容: 损坏的, 与各家自己的格式。
    private static let storedSamples: Set<String> = [
        "空", "坏 JSON", "空对象", "api_key+base_url", "apiKey+balance", "apiKey+workspaceId",
        "空 secretKey", "claude 可刷新", "grok 已过期", "accessToken JWT", "JWT 已过期", "旧账号绑定",
        "email 缺刷新令牌", "email+刷新令牌",
    ]

    // MARK: 1. 注册信息与表单

    func registry() -> [String] {
        let descriptor = ProviderRegistry.descriptor(for: provider)
        var lines = [
            "名称 \(provider.displayName) / 采集标识 \(provider.collectorAppID)",
            "凭证键 \(descriptor.credentialAccounts) / 旧键 \(ProviderAccountKeys.legacyKeys(for: provider))",
            "注入 \(descriptor.injectionKind) / 就绪规则 \(descriptor.configuredRule)",
            "配置方式 \(catalog.kind(for: provider))",
            "控制台 \(catalog.consoleLink(for: provider).map { "\($0.title) \($0.url)" } ?? "无")",
        ]
        let fields = catalog.apiKeyFields(for: provider)
        lines += fields.map {
            "字段 \($0.id) / \($0.label) / \($0.placeholder) / \($0.accessibilityLabel) / 选填 \($0.isOptional)"
        }
        for filled in 0...fields.count {
            var draft = ProviderConfigDraft()
            for field in fields.prefix(filled) { draft.values[field.id] = " x " }
            let empty = catalog.canSave(provider, draft: draft)
            draft.pasteText = " x "
            lines.append("填 \(filled) 项可保存 \(empty) / 另有粘贴内容 \(catalog.canSave(provider, draft: draft))")
        }
        return lines
    }

    // MARK: 2. 已存凭证

    func credentials() -> [String] {
        var lines: [String] = []
        for (name, json) in Self.samples {
            let parsed = StoredCredentialParser.parse(provider: provider, credentialJSON: json)
            lines.append("解析 \(name) → \(parsed.map { "\($0)" } ?? "无")")
            let preview = AccountCredentialPreview.from(provider: provider, record: ProviderAccountRecord(
                accountID: "fixture-account", displayName: "样例", credentialJSON: json,
                updatedAt: Date(timeIntervalSince1970: 0)
            ))
            lines.append("摘要 \(name) → \(Self.text(preview))")
        }
        for (name, json) in Self.samples {
            let store = InMemoryCredentialStore()
            let keys = ProviderAccountKeys.legacyKeys(for: provider)
            keys.enumerated().forEach { try? store.saveCredential($1 == keys[0] ? json : "\(json)#\($0)", forAccount: $1) }
            let accounts = ProviderAccountStore(provider: provider, credentialStore: store)
            let migrated = try? accounts.migrateLegacyAccountsIfNeeded(legacyKeys: keys)
            lines.append("迁移 \(name) → \(migrated.map(String.init) ?? "出错") \(Self.accounts(in: accounts))")
        }
        let tokens = ["access_token": "fixture-new", "refresh_token": "fixture-next", "expiry": "1893456000"]
        for keys in [["access_token", "refresh_token", "expiry"], ["access_token"], ["refresh_token"], []] {
            let update = CredentialRotationUpdate(
                provider: provider.rawValue, accountId: "fixture-account",
                tokens: tokens.filter { keys.contains($0.key) }
            )
            for (name, json) in [("无", nil)] + Self.samples.map({ ($0.name, Optional($0.json)) }) {
                let merged = CredentialRotationMerge.mergedAccountJSON(
                    existingCredentialJSON: json, update: update, providerID: provider
                )
                guard let merged else { continue }
                lines.append("轮换 \(keys.joined(separator: "+")) 于 \(name) → \(Self.canonical(merged))")
            }
        }
        return lines.map { $0.replacingOccurrences(of: "@", with: " at ") }
    }

    // MARK: 3. 采集注入

    func injection(_ directory: URL) throws -> [String] {
        let store = InMemoryCredentialStore()
        let accounts = ProviderAccountStore(provider: provider, credentialStore: store)
        for (index, item) in Self.samples.enumerated() where provider != .codex {
            let identity = GoogleOneIdentity.parseStoredJSON(item.json)?.accountID
            try accounts.upsertAccount(
                accountID: "\(identity ?? "账号")\(identity == nil ? "\(index)" : "")",
                displayName: "\(provider.displayName) · \(item.name)", credentialJSON: item.json
            )
        }
        var configuration = OnboardingConfiguration()
        configuration.selectedModules = [CollectorModule.agentUsage.rawValue]
        configuration.consentVersion = 1
        configuration.keychainAccessConfigured = true
        configuration.subscriptionProviders[provider.rawValue] = .init(enabled: true)
        let configStore = try OnboardingConfigurationStore(
            configDirectory: directory.appendingPathComponent("injection-\(provider.rawValue)")
        )
        try configStore.save(configuration)
        let inputs = OnboardingRunInputProvider(
            configStore: configStore, credentialStore: store,
            keychainAccessController: KeychainAccessController(
                policy: KeychainAccessPolicy(configuration: configuration.keychainAccess)
            ),
            externalCredentialReader: InMemoryExternalCredentialReader(),
            homeURL: directory
        )
        inputs.googleOneActiveEmail = Self.email.uppercased()
        let provider = provider
        let credentials: [String: JSONValue]? = Self.wait {
            try? await inputs.scopedRunInput(for: .agentUsage, providers: [provider]).credentials
        }
        guard let credentials else { return ["不注入"] }
        return credentials.sorted { $0.key < $1.key }.flatMap { key, value -> [String] in
            guard let accounts = value.objectValue else { return ["\(key) → \(Self.text(value))"] }
            return accounts.sorted { $0.key < $1.key }.map { "\(key) \($0) → \(Self.text($1))" }
        }
    }

    // MARK: 4. 添加、编辑与校验

    func flows() -> [String] {
        var lines: [String] = []
        var known: [String] = []
        /// 只写与上一步不同的部分, 记录才读得下去。
        func changes() -> String {
            let now = state()
            defer { known = now }
            let changed = now.filter { !known.contains($0) }
            return changed.isEmpty ? "无变化" : changed.joined(separator: " | ")
        }
        coordinator.addSubscriptionProvider(provider)
        func step(_ name: String, _ action: (@escaping (Bool) -> Void) -> Void) {
            StubHTTP.requests = []
            var result: Bool?
            action { result = $0 }
            Self.spin { result != nil }
            lines.append("\(name) → \(result.map(String.init) ?? "无回调") | \(changes())")
        }
        func save(_ name: String, _ values: [String: String], paste: String = "", cn: Bool = true, label: String = "") {
            var draft = ProviderConfigDraft()
            draft.values = values
            draft.pasteText = paste
            draft.zhipuSiteIsCN = cn
            draft.accountLabel = label
            step(name) { catalog.save(provider, draft: draft, coordinator: coordinator, completion: $0) }
        }
        func edit(
            _ name: String, account: String? = nil, label: String = "", key: String = "", secret: String = "",
            workspace: String = "", cn: Bool = true, paste: String = ""
        ) {
            let accountID = account ?? ids.last ?? "没有账号"
            step(name) {
                coordinator.updateAccountConfiguration(
                    provider: provider, accountID: accountID, label: label, newAPIKey: key,
                    newSecretKey: secret, workspaceId: workspace, zhipuSiteIsCN: cn, cliPaste: paste,
                    completion: $0
                )
            }
        }
        func verify(_ name: String, account: String? = nil) {
            // Google One 的服务级校验会执行本机 CLI, 这里只校验单个账号, 且账号必须存在。
            step("\(name): 校验账号") { done in
                coordinator.verifyAccount(accountID: account ?? ids.last ?? "没有账号", from: provider)
                Self.spin(0.01)
                Self.spin { provider == .googleOne || !model.busySubscriptionProviders.contains(provider) }
                done(true)
            }
            guard provider != .googleOne else { return }
            step("\(name): 校验服务") { done in
                coordinator.verifyProviderCredentials(provider)
                Self.spin(0.01)
                Self.spin { !model.busySubscriptionProviders.contains(provider) }
                done(true)
            }
        }
        func form(_ tag: String) -> [String: String] {
            [
                "apiKey": " fixture.key-\(tag) ", "accessKey": " fixture-ak-\(tag) ",
                "secretKey": " fixture-sk-\(tag) ", "workspaceId": " wrk_\(tag) ", "balance": " 12.5 ",
            ]
        }
        func claude(_ token: String, _ expiry: Int) -> String {
            #"{"claudeAiOauth":{"accessToken":"\#(token)","expiresAt":\#(expiry)}}"#
        }
        func grok(_ key: String, _ expiry: String) -> String {
            #"{"https://auth.x.ai::fixture":{"key":"\#(key)","expires_at":"\#(expiry)"}}"#
        }

        StubHTTP.status = 200
        lines.append("初始 | \(changes())")
        verify("没有账号")
        save("添加: 空表单", [:])
        save("添加: 含空格", [
            "apiKey": "a b", "accessKey": "fixture ak 1", "secretKey": "fixture sk 1", "workspaceId": "w 1",
        ], paste: "{")
        save("添加: 过短", ["apiKey": "abc", "accessKey": "abc", "secretKey": "abc", "balance": "-1"], paste: "{}")
        save("添加: 第一个", form("one-1"), paste: "fixture-token-1", label: "工作")
        save("添加: 国外站", form("two-2"), paste: claude("fixture-token-2", 1_893_456_000_000), cn: false)
        save("添加: 重复", form("two-2"), paste: grok("fixture-token-3", "2030-01-01T00:00:00Z"), label: "工作")
        save("添加: 过期粘贴", ["apiKey": "z.balance-less"], paste: claude("fixture-token-4", 1_000))
        save("添加: 过期粘贴 2", [:], paste: grok("fixture-token-5", "2020-01-01T00:00:00Z"))
        verify("已有账号")

        edit("编辑: 不改")
        edit("编辑: 改名", label: "备用")
        edit("编辑: 重名", label: "工作")
        edit("编辑: 换站点", cn: false)
        edit("编辑: 换工作区", workspace: " wrk_next ")
        edit("编辑: 换密钥", label: "换过", key: " fixture.key-three-3 ", workspace: "wrk_next", cn: false)
        edit("编辑: 换两把密钥", key: "fixture-ak-four-4", secret: "fixture-sk-four-4")
        edit("编辑: 只换第二把", secret: "fixture-sk-five-5")
        edit("编辑: 坏密钥", key: "a b", secret: "c d")
        edit("编辑: 粘贴", label: "粘贴过", paste: claude("fixture-token-6", 1_893_456_000_000))
        edit("编辑: 粘贴 2", paste: grok("fixture-token-7", "2030-01-01T00:00:00Z"))
        edit("编辑: 粘贴纯文本", paste: "fixture-token-8")
        edit("编辑: 坏粘贴", label: "不生效", paste: "{")
        edit("编辑: 账号不存在", account: "没有账号", workspace: "wrk_x", cn: false)

        for status in [401, 403, 500, 0] {
            StubHTTP.status = status
            save("网络 \(status): 添加", form("net-\(status)"))
            verify("网络 \(status)")
        }
        StubHTTP.status = 200
        save("网络恢复: 添加", form("back-9"), paste: "fixture-token-9")

        // 直接改写最近一个账号的已存内容, 模拟旧版本留下的或损坏的凭证。
        guard provider != .codex else { return lines }
        let store = ProviderAccountStore(provider: provider, credentialStore: sample.credentials)
        for (name, json) in Self.samples where Self.storedSamples.contains(name) {
            func restore() {
                _ = try? store.upsertAccount(
                    accountID: "stored", displayName: "\(provider.displayName) · 已存", credentialJSON: json
                )
            }
            restore()
            verify("已存 \(name)", account: "stored")
            edit("已存 \(name): 换站点", account: "stored", cn: false)
            restore()
            edit("已存 \(name): 换工作区", account: "stored", workspace: "wrk_2")
            restore()
            edit("已存 \(name): 只换第二把", account: "stored", secret: "fixture-sk-six-6")
        }
        return lines
    }

    private var ids: [String] { (model.providerAccountSummaries[provider] ?? []).map(\.accountID) }

    private func state() -> [String] {
        let configuration = model.subscriptionProviders[provider]
        let store = ProviderAccountStore(provider: provider, credentialStore: sample.credentials)
        let toast = model.settingsToast.map { "\($0.tone) \($0.message)" } ?? "无"
        model.postSettingsToast("—", tone: .info)
        var parts = [
            "启用 \(configuration?.enabled ?? false)",
            "校验 \(configuration.map { "\($0.verificationStatus)" } ?? "无")",
            "就绪 \(model.subscriptionCredentialConfigured[provider] ?? false)",
            "错误 \(model.subscriptionErrorMessages[provider] ?? "无")",
            "提示 \(toast)", "请求 \(StubHTTP.requests)", "列表 \(ids)",
            "存储 \((try? store.loadIndex().accounts.map(\.accountID)) ?? ["索引损坏"])",
        ]
        parts += (model.providerAccountSummaries[provider] ?? []).map {
            "显示 \($0.accountID):\($0.displayName):\($0.authorizationState)"
        }
        parts += Self.accounts(in: store).map { "已存 \($0)" }
        return parts.map { $0.replacingOccurrences(of: "@", with: " at ") }
    }

    // MARK: 文字化

    private static func accounts(in store: ProviderAccountStore) -> [String] {
        guard let index = try? store.loadIndex() else { return ["索引损坏"] }
        return index.accounts.map { entry in
            let json = (try? store.loadRecord(for: entry.accountID))?.credentialJSON
            return "\(entry.accountID):\(entry.displayName):\(entry.authorizationState):\(json.map(canonical) ?? "缺记录")"
        }
    }

    /// JSON 按键排序, 使未排序的写入也能稳定比较。
    private static func canonical(_ json: String) -> String {
        var text = json
        if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
           let data = try? JSONSerialization.data(
               withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]
           ) {
            text = String(decoding: data, as: UTF8.self)
        }
        return text.replacingOccurrences(of: jwt, with: "<JWT>").replacingOccurrences(of: "@", with: " at ")
    }

    private static func text(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        return canonical((try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "编码失败")
    }

    private static func text(_ preview: AccountCredentialPreview) -> String {
        Mirror(reflecting: preview).children.compactMap { child -> String? in
            guard let label = child.label, label != "updatedAt" else { return nil }
            let value = Mirror(reflecting: child.value)
            if value.displayStyle == .optional {
                return value.children.first.map { "\(label)=\($0.value)" }
            }
            return "\(label)=\(child.value)"
        }.joined(separator: " ")
    }

    // MARK: 等待

    private static func spin(_ seconds: Double) { BaselineRenderer.spin(seconds) }

    private static func spin(until done: () -> Bool) {
        for _ in 0..<400 where !done() { spin(0.005) }
    }

    private static func wait<Value>(_ work: @escaping @MainActor () async -> Value) -> Value {
        var value: Value?
        Task { @MainActor in value = await work() }
        while value == nil { spin(0.002) }
        return value!
    }
}

/// 本机应答的 HTTP 替身: 让全部临时会话改走它, 不发出任何真实请求。状态 0 表示断网。
private final class StubHTTP: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var requests: [String] = []

    static func exchange() {
        method_exchangeImplementations(
            class_getClassMethod(URLSessionConfiguration.self, #selector(getter: URLSessionConfiguration.ephemeral))!,
            class_getClassMethod(URLSessionConfiguration.self, #selector(URLSessionConfiguration.stubbedEphemeral))!
        )
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? "无授权头"
        let line = "\(request.httpMethod ?? "") \(url.host ?? "")\(url.path) \(authorization.hashless)"
        DispatchQueue.main.sync { Self.requests.append(line) }
        guard Self.status != 0 else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: url, statusCode: Self.status, httpVersion: nil, headerFields: nil
        )!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"schema_version":1,"quota":{"credit_buckets":[]}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private extension String {
    /// 记录里不出现授权头的字面格式, 以免被样例扫描当成真实凭证。
    var hashless: String { replacingOccurrences(of: "Bearer ", with: "携带 ") }
}

private extension URLSessionConfiguration {
    @objc class func stubbedEphemeral() -> URLSessionConfiguration {
        let configuration = stubbedEphemeral()
        configuration.protocolClasses = [StubHTTP.self]
        return configuration
    }
}
