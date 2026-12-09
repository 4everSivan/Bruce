import Foundation
import XCTest
@testable import BruceGlassSurfaceCore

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

final class DashboardGlassSurfaceHarnessTests: XCTestCase {
    @MainActor
    func testHarness() throws {
        try DashboardGlassSurfaceHarness.main()
    }
}
