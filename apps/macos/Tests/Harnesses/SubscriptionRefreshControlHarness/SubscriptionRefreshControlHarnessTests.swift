import Foundation
import XCTest
@testable import BruceAppCore
@testable import BruceOnboardingCore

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

final class SubscriptionRefreshControlHarnessTests: XCTestCase {
    @MainActor
    func testChatGPTAccountListUsesIndexAcrossColdAndPartialRefreshes() {
        let model = AppModel()
        let index = CodexAccountIndex(accounts: [
            .init(credentialKeyHash: "b", accountID: "b", email: "second@example.invalid",
                  authorizationState: .needsReauthorization, credentialOrigin: .legacyCCSwitchDiscovery),
            .init(credentialKeyHash: "a", accountID: "a", email: "first@example.invalid",
                  customName: " 工作 ", authorizationState: .connected, credentialOrigin: .Bruce)
        ])
        XCTAssertTrue(model.codexIndexUnavailable)
        model.setCodexAccountIndex(index.accountStatuses)
        model.applyCodexRuntime(.init())
        XCTAssertEqual(model.codexAccountStatuses.map(\.displayName), ["Codex · 工作", "Codex · second"])
        XCTAssertFalse(model.codexIndexUnavailable)

        let partial = CodexTokenManagerState(accounts: [
            .init(accountID: "a", displayName: "旧名称", authorizationState: .needsReauthorization,
                  credentialOrigin: .Bruce, storageBlocked: true, updatedAt: nil)
        ])
        model.applyCodexRuntime(partial)
        XCTAssertEqual(model.codexAccountStatuses.map(\.accountID), ["a", "b"])
        XCTAssertEqual(model.codexAccountStatuses.map(\.storageBlocked), [true, false])
        XCTAssertEqual(model.codexAccountStatuses.map(\.authorizationState), [.needsReauthorization, .needsReauthorization])
        XCTAssertEqual(model.codexAccountStatuses.first?.displayName, "Codex · 工作")

        model.setCodexAccountIndex(index.accountStatuses.filter { $0.accountID == "b" })
        model.applyCodexRuntime(partial)
        XCTAssertEqual(model.codexAccountStatuses.map(\.accountID), ["b"])
        model.setCodexAccountIndex(nil)
        XCTAssertTrue(model.codexIndexUnavailable)
        model.setCodexAccountIndex([])
        model.applyCodexRuntime(partial)
        XCTAssertFalse(model.codexIndexUnavailable)
        XCTAssertTrue(model.codexAccountStatuses.isEmpty)
    }

    @MainActor
    func testHarness() throws {
        try SubscriptionRefreshControlHarness.main()
    }
}
