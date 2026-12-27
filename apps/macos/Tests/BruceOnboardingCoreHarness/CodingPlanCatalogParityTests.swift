import Foundation
@testable import BruceOnboardingCore

// MARK: - T56 Coding Plan 目录契约、纯数据新增与跨端夹具对拍 (design/18 R1/R2)

@MainActor
func codingPlanBuiltinCatalogCompleteness() throws {
    BuiltinCodingPlanCatalog.setActiveCatalog(nil)
    let subs = BuiltinCodingPlanCatalog.subscriptionVendors
    let balances = BuiltinCodingPlanCatalog.balanceVendors
    let domesticSubs = subs.filter { $0.region == .domestic }
    let overseasSubs = subs.filter { $0.region == .overseas }
    let integratedSubs = subs.filter { $0.isIntegrated }

    try coreExpect(BuiltinCodingPlanCatalog.builtinSchemaVersion == 1, "Coding Plan schemaVersion 须为 1")
    try coreExpect(BuiltinCodingPlanCatalog.currentFxRates.usdCny > 0, "USD_CNY 参考汇率须为正数")
    try coreExpect(subs.count == 16, "内置 Coding Plan 订阅厂商应为 16 家，实际 \(subs.count)")
    try coreExpect(domesticSubs.count == 7, "国内 Coding Plan 应为 7 家，实际 \(domesticSubs.count)")
    try coreExpect(overseasSubs.count == 9, "国外 Coding Plan 应为 9 家，实际 \(overseasSubs.count)")
    try coreExpect(integratedSubs.count == 11, "已接入额度监控的 Coding Plan 应为 11 家，实际 \(integratedSubs.count)")
    try coreExpect(balances.count == 1 && balances[0].id == "deepseek", "余额型厂商首批应为 DeepSeek")
    try coreExpect(
        BuiltinCodingPlanCatalog.vendor(forProviderID: "grokBot")?.id == "grok",
        "grokBot 须经 aliasProviderIds 匹配到 grok 厂商"
    )
    try coreExpect(
        BuiltinCodingPlanCatalog.vendor(forProviderID: "googleOne")?.id == "google_ai"
            && BuiltinCodingPlanCatalog.vendor(forProviderID: "google_one")?.id == "google_ai",
        "googleOne / google_one 须匹配到 google_ai 厂商 (T62)"
    )
}

/// R2.3 + R1.5: 加载 tests/fixtures/coding-plan-billing-parity/cases.json，
/// 在 Swift 侧全量对拍目录校验/防降级、档位识别、声明式归因及纯数据注入虚构新供应商用例。
@MainActor
func codingPlanParityFixtureMatchesRust() throws {
    let repoRoot = resolveCodingPlanRepoRoot()
    let fixtureURL = repoRoot.appendingPathComponent("tests/fixtures/coding-plan-billing-parity/cases.json")
    let fixtureData = try Data(contentsOf: fixtureURL)
    guard let root = try JSONSerialization.jsonObject(with: fixtureData) as? [String: Any] else {
        throw NSError(domain: "CodingPlanParity", code: 1, userInfo: [NSLocalizedDescriptionKey: "fixture 格式无效"])
    }

    // 1. 目录校验与防倒退
    let validationCases = root["catalogValidation"] as? [[String: Any]] ?? []
    try coreExpect(!validationCases.isEmpty, "catalogValidation 用例不得为空")
    for item in validationCases {
        let name = item["name"] as? String ?? "?"
        let baseline = item["builtinUpdatedAt"] as? String ?? ""
        let expectedAccepted = item["expectedAccepted"] as? Bool ?? false
        let catalogData = try JSONSerialization.data(withJSONObject: item["catalog"] ?? [:])
        let decision = try CodingPlanPolicyClient.validate(
            catalogData: catalogData,
            builtinUpdatedAt: baseline
        )
        try coreExpect(
            decision.accepted == expectedAccepted,
            "catalogValidation[\(name)] accepted 期望 \(expectedAccepted)，实际 \(decision.accepted) (code=\(decision.code ?? "nil"))"
        )
        if expectedAccepted {
            if let expectedUpdatedAt = item["expectedUpdatedAt"] as? String {
                try coreExpect(decision.updatedAt == expectedUpdatedAt, "catalogValidation[\(name)] updatedAt 不一致")
            }
            let parsed = try BuiltinCodingPlanCatalog.validateAndParse(
                data: catalogData,
                source: .synced,
                builtinUpdatedAt: baseline
            )
            try coreExpect(parsed.updatedAt == decision.updatedAt, "catalogValidation[\(name)] 解析结果一致")
        } else {
            let expectedCode = item["expectedCode"] as? String
            try coreExpect(
                decision.code == expectedCode,
                "catalogValidation[\(name)] 错误码期望 \(expectedCode ?? "nil")，实际 \(decision.code ?? "nil")"
            )
        }
    }

    // 构造含虚构新供应商的扩展目录 JSON（验证 R1.5 纯数据零改代码扩展）
    let builtinJSONURL = repoRoot.appendingPathComponent("config/coding-plans.json")
    let builtinRaw = try Data(contentsOf: builtinJSONURL)
    var extendedObj = try JSONSerialization.jsonObject(with: builtinRaw) as? [String: Any] ?? [:]
    var vendors = extendedObj["vendors"] as? [[String: Any]] ?? []
    guard let syntheticVendor = root["syntheticVendor"] as? [String: Any] else {
        throw NSError(domain: "CodingPlanParity", code: 2, userInfo: [NSLocalizedDescriptionKey: "缺少 syntheticVendor"])
    }
    vendors.append(syntheticVendor)
    extendedObj["vendors"] = vendors
    let extendedData = try JSONSerialization.data(withJSONObject: extendedObj)

    // 确认纯数据注入后的解析结果具备分类筛选、颜色与档位信息
    let parsedExtended = try BuiltinCodingPlanCatalog.validateAndParse(
        data: extendedData,
        source: .synced,
        builtinUpdatedAt: BuiltinCodingPlanCatalog.builtinUpdatedAt
    )
    let acme = parsedExtended.vendors.first { $0.id == "acme_ai" }
    try coreExpect(acme != nil, "虚构新供应商 acme_ai 应自动解析进目录")
    try coreExpect(acme?.region == .overseas && acme?.brandColor.light == "#00b894", "新供应商分类与品牌色应直接生效")

    // 2. 档位自动识别 (7 家自动 + 3 家空值 + 虚构新供应商)
    let tierCases = root["resolvePlanTier"] as? [[String: Any]] ?? []
    try coreExpect(!tierCases.isEmpty, "resolvePlanTier 用例不得为空")
    for item in tierCases {
        let name = item["name"] as? String ?? "?"
        let vendorId = item["vendorId"] as? String ?? ""
        let plan = item["plan"] as? String
        let useSynthetic = item["useSyntheticVendor"] as? Bool ?? false
        let expectedTier = item["expectedTierId"] as? String
        let expectedAuto = item["expectedAutoDetected"] as? Bool ?? false

        let resolved = try CodingPlanPolicyClient.resolvePlanTier(
            vendorId: vendorId,
            plan: plan,
            catalogData: useSynthetic ? extendedData : nil
        )
        try coreExpect(
            resolved.tierId == expectedTier,
            "resolvePlanTier[\(name)] tierId 期望 \(expectedTier ?? "nil")，实际 \(resolved.tierId ?? "nil")"
        )
        try coreExpect(
            resolved.autoDetected == expectedAuto,
            "resolvePlanTier[\(name)] autoDetected 期望 \(expectedAuto)，实际 \(resolved.autoDetected)"
        )
    }

    // 3. 声明式四级优先级归因 (含虚构新供应商零改代码验证)
    let attrCases = root["attribution"] as? [[String: Any]] ?? []
    try coreExpect(!attrCases.isEmpty, "attribution 用例不得为空")
    for item in attrCases {
        let name = item["name"] as? String ?? "?"
        let agentId = item["agentId"] as? String
        let model = item["model"] as? String ?? ""
        let activeVendorIds = item["activeVendorIds"] as? [String] ?? []
        let useSynthetic = item["useSyntheticVendor"] as? Bool ?? false
        let expectedVendor = item["expectedVendorId"] as? String
        let expectedBy = item["expectedMatchedBy"] as? String ?? ""

        let decision = try CodingPlanPolicyClient.attributeModel(
            agentId: agentId,
            model: model,
            activeVendorIds: activeVendorIds,
            codingPlansData: useSynthetic ? extendedData : nil
        )
        try coreExpect(
            decision.vendorId == expectedVendor,
            "attribution[\(name)] vendorId 期望 \(expectedVendor ?? "nil")，实际 \(decision.vendorId ?? "nil")"
        )
        try coreExpect(
            decision.matchedBy.rawValue == expectedBy,
            "attribution[\(name)] matchedBy 期望 \(expectedBy)，实际 \(decision.matchedBy.rawValue)"
        )
    }
}

private func resolveCodingPlanRepoRoot() -> URL {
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

/// T58 (R5.2 / R6.1): 旧版含非空 pricingOverrides 的 onboarding-v1.json 宽容加载且写盘不再输出，
/// BillingUserPreferences 0600 原子往返持久化完整保留字段。
@MainActor
func billingPreferencesAndLegacyPricingOverridesCompatibility() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("Bruce-billing-prefs-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let store = try OnboardingConfigurationStore(configDirectory: tempDir)
    let legacyJSON = """
    {
      "schemaVersion": 3,
      "selectedModules": ["agent-usage"],
      "consentVersion": 1,
      "pricingOverrides": {
        "k3-agent": {
          "inputPricePerMillion": 9.99,
          "outputPricePerMillion": 29.99,
          "currency": "USD",
          "note": "legacy manual override"
        }
      }
    }
    """
    let fileURL = tempDir.appendingPathComponent("onboarding-v1.json")
    try Data(legacyJSON.utf8).write(to: fileURL)

    guard var loaded = store.load() else {
        throw NSError(domain: "BillingPrefs", code: 1, userInfo: [NSLocalizedDescriptionKey: "旧版含 pricingOverrides 配置解码失败"])
    }
    try coreExpect(loaded.consentVersion == 1, "其余配置字段须无损保留")
    try coreExpect(loaded.billingPreferences == nil, "旧配置缺省 billingPreferences 为 nil")

    loaded.billingPreferences = BillingUserPreferences(
        displayCurrency: .usd,
        codingPlanCycleView: .annual,
        vendorSelections: [
            "claude": CodingPlanVendorSelection(
                included: true,
                selectedTierId: "max",
                billingCycle: .custom,
                accountCount: 2,
                hasCustomAccountCount: true,
                customMonthlyPrice: 180.0,
                userExcludedExplicitly: false
            ),
            "codex": CodingPlanVendorSelection(
                included: false,
                selectedTierId: "plus",
                billingCycle: .monthly,
                accountCount: 1,
                hasCustomAccountCount: false,
                customMonthlyPrice: nil,
                userExcludedExplicitly: true
            ),
        ]
    )
    try store.save(loaded)

    // 确认 0600 权限且写盘不再包含废弃的 pricingOverrides 键
    let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    try coreExpect(perms == 0o600, "onboarding-v1.json 权限必须为 0600，实际 \(String(perms, radix: 8))")
    let writtenText = try String(contentsOf: fileURL, encoding: .utf8)
    try coreExpect(!writtenText.contains("pricingOverrides"), "重新写盘不得再输出已退役的 pricingOverrides")

    guard let reloaded = store.load(), let prefs = reloaded.billingPreferences else {
        throw NSError(domain: "BillingPrefs", code: 2, userInfo: [NSLocalizedDescriptionKey: "billingPreferences 回读失败"])
    }
    try coreExpect(prefs.displayCurrency == .usd, "displayCurrency 往返一致")
    try coreExpect(prefs.codingPlanCycleView == .annual, "codingPlanCycleView 往返一致")
    try coreExpect(prefs.vendorSelections["claude"]?.customMonthlyPrice == 180.0, "customMonthlyPrice 往返一致")
    try coreExpect(prefs.vendorSelections["claude"]?.accountCount == 2, "accountCount 往返一致")
    try coreExpect(prefs.vendorSelections["codex"]?.userExcludedExplicitly == true, "userExcludedExplicitly 往返一致")
}
