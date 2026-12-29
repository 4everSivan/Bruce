import Foundation
import XCTest
@testable import BruceAppCore
import BruceOnboardingCore

private enum TestSupport {
    static var repoRoot: URL {
        if let root = ProcessInfo.processInfo.environment["BRUCE_REPO_ROOT"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        var candidate = URL(fileURLWithPath: #filePath)
        while candidate.path != "/" {
            if FileManager.default.fileExists(
                atPath: candidate.appendingPathComponent("core/collector/Cargo.toml").path
            ) {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    }

    static var rustBinary: URL {
        repoRoot.appendingPathComponent("core/collector/target/debug/Bruce-collector")
    }
}

final class SettingsWindowMetricsHarnessTests: XCTestCase {
    @MainActor
    func testDisabledProvidersKeepLocalRowsWithoutEnablingCollection() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "T66-\(UUID().uuidString)"))
        let model = AppModel(collapsedDefaults: defaults)
        for id in [SubscriptionProviderID.codebuddy, .claude, .grok] {
            XCTAssertNil(model.localCLIAccount(for: id))
            model.setCodebuddyLocalStatus(id == .codebuddy ? .valid : .missing)
            model.setClaudeLocalAvailable(id == .claude)
            model.setGrokLocalAvailable(id == .grok)
            model.setSubscriptionCredentialConfigured(true, for: id)
            // 添加服务发布空配置并重置 configured 后，顶栏校验入口仍应有账号行。
            model.setSubscriptionProviders([id: SubscriptionProviderConfiguration()])
            model.setSubscriptionCredentialConfigured(false, for: id)
            XCTAssertEqual(model.localCLIAccount(for: id)?.authorizationState, .connected)
            XCTAssertEqual(model.subscriptionProviders[id]?.enabled, false)
            XCTAssertEqual(model.subscriptionCredentialConfigured[id], false)
            if id != .codebuddy {
                let stored = ProviderAccountSummary(
                    accountID: "stored", displayName: "Stored", authorizationState: .needsReauthorization
                )
                model.setProviderAccountSummaries([stored], for: id)
                XCTAssertNil(model.localCLIAccount(for: id), "已存账号优先")
            }
        }
        model.setCodebuddyLocalStatus(.refreshPending)
        XCTAssertEqual(model.localCLIAccount(for: .codebuddy)?.authorizationState, .needsReauthorization)
        model.setSubscriptionCredentialConfigured(true, for: .codebuddy)
        for status in [SubscriptionCredentialStatus.expired, .malformed, .missing] {
            model.setCodebuddyLocalStatus(status)
            XCTAssertNil(model.localCLIAccount(for: .codebuddy))
        }
    }

    func testLocalFeedbackDoesNotClaimRemoteSuccess() {
        for id in [SubscriptionProviderID.codebuddy, .claude, .grok] {
            let detected = LocalCLIVerification(provider: id, login: .valid)
            XCTAssertEqual(detected.status, .ok)
            XCTAssertEqual(detected.tone, .info)
            XCTAssertEqual(detected.message, "已检测到本机 \(id.displayName) 登录态，正在刷新额度")
            for status in [SubscriptionCredentialStatus.missing, .malformed] {
                XCTAssertEqual(LocalCLIVerification(provider: id, login: status).status, .needsRelogin)
            }
        }
        let pending = LocalCLIVerification(provider: .codebuddy, login: .refreshPending)
        XCTAssertEqual(pending.tone, .warn)
        XCTAssertEqual(pending.message, "CodeBuddy 登录态待续期，请运行一次 CodeBuddy CLI")
        XCTAssertEqual(LocalCLIVerification(provider: .codebuddy, login: .expired).status, .needsRelogin)
        XCTAssertEqual(LocalCLIVerification(provider: .claude, login: .expired).status, .ok)
        XCTAssertEqual(LocalCLIVerification(provider: .grok, login: .expired).status, .needsRelogin)
    }

    @MainActor
    func testHarness() throws {
        try SettingsWindowMetricsHarness.main()
    }
}
