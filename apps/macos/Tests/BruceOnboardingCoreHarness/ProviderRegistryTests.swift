@testable import BruceOnboardingCore
import Foundation
import XCTest

/// 服务描述表 (C320). 各家的具体行为由 VisualBaselineHarness 的 ProviderBehaviourTests 逐条比对.
final class ProviderRegistryTests: XCTestCase {
    /// 描述是查表取得的, 漏登记要在这里发现, 而不是等到运行时.
    func testEveryProviderIsRegisteredOnceInOrder() {
        XCTAssertEqual(ProviderRegistry.all.map(\.id), SubscriptionProviderID.allCases)
        for id in SubscriptionProviderID.allCases {
            XCTAssertEqual(ProviderRegistry.descriptor(for: id).id, id)
        }
        XCTAssertEqual(
            Set(ProviderRegistry.all.map(\.injectionKind.rawValue)).count, ProviderRegistry.all.count,
            "两家服务不能写入同一个注入键"
        )
        XCTAssertEqual(Set(ProviderRegistry.all.map(\.collectorAppID)).count, ProviderRegistry.all.count)
    }

    /// 余额里的「inf」「nan」能转成数字却写不进 JSON, 应按没有填写处理.
    func testJevIgnoresBalancesThatCannotBeStored() throws {
        let form = try XCTUnwrap(ProviderRegistry.descriptor(for: .jev).apiKeyForm)
        for balance in ["inf", "-inf", "nan", "1e999", "-1", "abc", ""] {
            guard case let .ready(_, json) = form.encode(["apiKey": "fixture-key", "balance": balance]) else {
                XCTFail("余额 \(balance) 不应阻止保存")
                continue
            }
            XCTAssertEqual(json, "fixture-key", "余额 \(balance)")
        }
        XCTAssertEqual(
            form.encode(["apiKey": " fixture-key ", "balance": " 12.5 "]),
            .ready(
                accountID: ProviderAccountIDGenerator.jevAccountID(apiKey: "fixture-key"),
                credentialJSON: #"{"apiKey":"fixture-key","balance":12.5}"#
            )
        )
    }
}
