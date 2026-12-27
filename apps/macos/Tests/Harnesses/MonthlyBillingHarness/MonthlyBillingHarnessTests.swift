import Foundation
import XCTest
@testable import BruceAppCore
@testable import BruceOnboardingCore

final class MonthlyBillingHarnessTests: XCTestCase {
    @MainActor
    func testGoogleOneCatalogUpgradeAndTierSelection() throws {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["BRUCE_REPO_ROOT"]
            ?? URL(fileURLWithPath: #filePath).path.components(separatedBy: "/apps/macos/Tests/").first)
        let data = try Data(contentsOf: URL(fileURLWithPath: root).appendingPathComponent("config/coding-plans.json"))
        var catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var vendors = try XCTUnwrap(catalog["vendors"] as? [[String: Any]])
        let index = try XCTUnwrap(vendors.firstIndex { $0["id"] as? String == "google_ai" })
        vendors[index]["integratedProviderId"] = NSNull()
        vendors[index]["aliasProviderIds"] = []
        catalog["vendors"] = vendors
        catalog["updatedAt"] = "2026-12-25.1"
        let old = try JSONSerialization.data(withJSONObject: catalog)
        let prior = try BuiltinCodingPlanCatalog.validateAndParse(data: old, builtinUpdatedAt: "2026-12-25.1")
        XCTAssertFalse(prior.vendors[index].isIntegrated)
        XCTAssertThrowsError(try BuiltinCodingPlanCatalog.validateAndParse(data: old)) {
            XCTAssertEqual($0 as? CodingPlanCatalogError, .staleVersionComparedToBuiltin("2026-12-25.1"))
        }

        BuiltinCodingPlanCatalog.setActiveCatalog(nil)
        func resolve(_ preferences: BillingUserPreferences, plan: String) throws -> ResolvedCodingPlanRow {
            let services = ["google_one", "googleOne"].map {
                AgentServiceItem(id: $0, name: "Example", status: "ok", windows: [],
                                 kind: "windows", plan: plan, provider: $0)
            }
            let result = BillingPresentationPolicy.reconcile(
                preferences: preferences, catalog: BuiltinCodingPlanCatalog.allVendors,
                fxUsdCny: 7.2, enabledProviderIDs: ["googleOne"], services: services,
                currentMonth: "2026-12", updatedAtISO: "2026-12-27T10:00:00Z"
            )
            return try XCTUnwrap(result.rows.first { $0.vendor.id == "google_ai" })
        }
        let auto = try resolve(BillingUserPreferences(), plan: "g1-pro-tier")
        XCTAssertTrue(auto.included && auto.isAutoDetected)
        XCTAssertEqual(auto.activeTier.id, "pro")
        XCTAssertEqual(auto.accountCount, 2)
        XCTAssertEqual(auto.totalPriceNative, auto.activeTier.monthly * 2, accuracy: 0.001)

        let selected = BillingPresentationPolicy.selectTier(
            vendorId: "google_ai", tierId: "pro", defaultCycleView: .monthly, in: BillingUserPreferences()
        )
        let restored = try JSONDecoder().decode(BillingUserPreferences.self, from: JSONEncoder().encode(selected))
        let manual = try resolve(restored, plan: "ultra")
        XCTAssertTrue(manual.included)
        XCTAssertEqual(manual.activeTier.id, "pro")
        XCTAssertFalse(manual.isAutoDetected)
        let excluded = BillingPresentationPolicy.excludeVendor(vendorId: "google_ai", in: restored).updated
        XCTAssertFalse(try resolve(excluded, plan: "pro").included)
    }

    @MainActor
    func testHarness() async throws {
        try await MonthlyBillingHarness.main()
    }
}
