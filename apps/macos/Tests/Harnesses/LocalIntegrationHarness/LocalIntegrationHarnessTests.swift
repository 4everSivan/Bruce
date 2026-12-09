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

final class LocalIntegrationHarnessTests: XCTestCase {
    @MainActor
    func testHarness() async throws {
        try await LocalIntegrationHarness.run(repository: TestSupport.repoRoot, rust: TestSupport.rustBinary)
    }
}
