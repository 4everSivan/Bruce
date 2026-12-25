import Foundation

// MARK: - 用户计费偏好 (T58, design/18 R6.1)

public enum BillingDisplayCurrency: String, Codable, Equatable, Sendable, CaseIterable {
    case cny = "CNY"
    case usd = "USD"

    public var symbol: String {
        switch self {
        case .cny: return "¥"
        case .usd: return "$"
        }
    }
}

public enum CodingPlanCycleView: String, Codable, Equatable, Sendable, CaseIterable {
    case monthly
    case annual
}

public enum CodingPlanBillingCycle: String, Codable, Equatable, Sendable, CaseIterable {
    case monthly
    case annual
    case custom
}

/// 单家供应商的计费选档、份数、自定义实付总额与解耦排除标记 (R6.1–R6.3)。
public struct CodingPlanVendorSelection: Codable, Equatable, Sendable {
    /// 是否计入当月账单。
    public var included: Bool
    /// 用户手选档位 ID；为 nil 时优先采用订阅服务自动识别档位，再回落厂商默认首档。
    public var selectedTierId: String?
    /// 计费周期：月付 / 年付折月 / 自定义优惠实付。
    public var billingCycle: CodingPlanBillingCycle
    /// 订阅份数（默认 1；多账号时自动同步活跃账号数，也可在弹窗覆盖）。
    public var accountCount: Int
    /// 用户是否手动指定过份数（为 false 时随「订阅服务」多账号数自动同步）。
    public var hasCustomAccountCount: Bool
    /// `billingCycle == .custom` 时的该厂商原币实付月费总额（最高优先级）。
    public var customMonthlyPrice: Double?
    /// 用户在 Coding Plan 页主动取消计费的解耦标记：
    /// 为 true 时下次采集刷新不得因「订阅服务已启用」自动重新拉回计费，也不改动订阅监控开关。
    public var userExcludedExplicitly: Bool

    public init(
        included: Bool = true,
        selectedTierId: String? = nil,
        billingCycle: CodingPlanBillingCycle = .monthly,
        accountCount: Int = 1,
        hasCustomAccountCount: Bool = false,
        customMonthlyPrice: Double? = nil,
        userExcludedExplicitly: Bool = false
    ) {
        self.included = included
        self.selectedTierId = selectedTierId
        self.billingCycle = billingCycle
        self.accountCount = max(1, accountCount)
        self.hasCustomAccountCount = hasCustomAccountCount
        self.customMonthlyPrice = customMonthlyPrice
        self.userExcludedExplicitly = userExcludedExplicitly
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        included = try container.decodeIfPresent(Bool.self, forKey: .included) ?? true
        selectedTierId = try container.decodeIfPresent(String.self, forKey: .selectedTierId)
        billingCycle = (try? container.decodeIfPresent(CodingPlanBillingCycle.self, forKey: .billingCycle)) ?? .monthly
        let decodedCount = try container.decodeIfPresent(Int.self, forKey: .accountCount) ?? 1
        accountCount = max(1, decodedCount)
        hasCustomAccountCount = try container.decodeIfPresent(Bool.self, forKey: .hasCustomAccountCount) ?? false
        customMonthlyPrice = try container.decodeIfPresent(Double.self, forKey: .customMonthlyPrice)
        userExcludedExplicitly = try container.decodeIfPresent(Bool.self, forKey: .userExcludedExplicitly) ?? false
    }
}

/// 持久化于 `onboarding-v1.json` 的用户计费偏好（非敏感，0600 原子写盘）。
public struct BillingUserPreferences: Codable, Equatable, Sendable {
    public var displayCurrency: BillingDisplayCurrency
    public var codingPlanCycleView: CodingPlanCycleView
    public var vendorSelections: [String: CodingPlanVendorSelection]

    public init(
        displayCurrency: BillingDisplayCurrency = .cny,
        codingPlanCycleView: CodingPlanCycleView = .monthly,
        vendorSelections: [String: CodingPlanVendorSelection] = [:]
    ) {
        self.displayCurrency = displayCurrency
        self.codingPlanCycleView = codingPlanCycleView
        self.vendorSelections = vendorSelections
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        displayCurrency = (try? container.decodeIfPresent(BillingDisplayCurrency.self, forKey: .displayCurrency)) ?? .cny
        codingPlanCycleView = (try? container.decodeIfPresent(CodingPlanCycleView.self, forKey: .codingPlanCycleView)) ?? .monthly
        vendorSelections = try container.decodeIfPresent(
            [String: CodingPlanVendorSelection].self,
            forKey: .vendorSelections
        ) ?? [:]
    }
}
