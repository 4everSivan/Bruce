import Foundation
import XCTest
@testable import BruceOnboardingCore

final class BruceOnboardingCoreHarnessTests: XCTestCase {
    @MainActor
    func testHarness() async throws {
        try await BruceOnboardingCoreHarness.main()
    }
}
