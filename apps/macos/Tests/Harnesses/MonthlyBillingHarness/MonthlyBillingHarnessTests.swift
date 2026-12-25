import Foundation
import XCTest
@testable import BruceAppCore
@testable import BruceOnboardingCore

final class MonthlyBillingHarnessTests: XCTestCase {
    @MainActor
    func testHarness() async throws {
        try await MonthlyBillingHarness.main()
    }
}
