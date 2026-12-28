import BruceTestSupport
import Foundation
@testable import BruceAppCore
@testable import BruceOnboardingCore

private struct BillingHarnessFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else {
        throw BillingHarnessFailure(message: message)
    }
}

/// 内存 Mock 传输层，用于测试 MonthlyBillingStore 状态机、脉冲、容错与方案 1 取消/撤销。
@MainActor
private final class MockBillingTransport: BillingBridgeTransport {
    var reportQueue: [Result<BillingMonthlyReport, Error>] = []
    var syncedSnapshots: [(month: String, snapshots: [BillingMonthPlanSnapshotInput])] = []
    var topups: [BillingManualTopupRequest] = []

    func queryMonthly(months: Int, now: Date, timeZone: TimeZone) async throws -> BillingMonthlyReport {
        guard !reportQueue.isEmpty else {
            return BillingMonthlyReport(fxUsdCny: 7.2, months: [])
        }
        let next = reportQueue.count > 1 ? reportQueue.removeFirst() : reportQueue[0]
        return try next.get()
    }

    func syncMonthSnapshot(
        month: String,
        snapshots: [BillingMonthPlanSnapshotInput]
    ) async throws -> BillingSyncSnapshotReceipt {
        syncedSnapshots.append((month, snapshots))
        return BillingSyncSnapshotReceipt(month: month, writtenCount: snapshots.count)
    }

    func recordManualTopup(
        _ request: BillingManualTopupRequest
    ) async throws -> BillingManualTopupReceipt {
        topups.append(request)
        let ev = BillingLedgerEventItem(
            id: Int64(topups.count),
            providerId: request.providerId,
            accountId: request.accountId,
            occurredAt: request.occurredAt,
            month: request.month,
            kind: "manual_topup",
            delta: request.amount,
            balanceAfter: nil,
            currency: request.currency,
            note: request.note,
            source: "manual"
        )
        return BillingManualTopupReceipt(event: ev)
    }
}

@MainActor
struct MonthlyBillingHarness {
    static func main() async throws {
        var passed = 0
        func run(_ title: String, _ body: () async throws -> Void) async throws {
            print("MonthlyBilling: \(title)")
            try await body()
            passed += 1
        }

        try await run("R5.1: CollectorRunInput 不再注入已退役的 context.pricingOverrides") {
            try await testCollectorRunInputOmitsPricingOverrides()
        }
        try await run("R6.2/R7.3: 订阅服务自动加载与方案 1 取消计费解耦 + 撤销恢复") {
            try await testSubscriptionAutoLoadAndScheme1CancelDecoupling()
        }
        try await run("R6.3: 多账号订阅份数 (×2) 与自定义实付总额最高优先级") {
            try testMultiAccountSubscriptionAndCustomPricePriority()
        }
        try await run("R4.3: CNY/USD 无漂移折算与零数据月 Markdown 导出无 NaN") {
            try testCurrencyConversionAndMarkdownExport()
        }
        try await run("R7.5/R4.2: 实时消耗增量脉冲检测、切月不误触与失败保留旧快照") {
            try await testSpendDeltaPulseAndFailureRetention()
        }
        try await run("R4.2/R6.3: 真实 Bruce-collector Bridge module=\"billing\" 端到端往返") {
            try await testRealCollectorBridgeBillingRoundTrip()
        }

        print("MonthlyBilling tests passed: \(passed)")
    }

    private static func testCollectorRunInputOmitsPricingOverrides() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-billing-runinput-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configStore = try OnboardingConfigurationStore(configDirectory: tempDir)
        let legacyJSON = """
        {
          "schemaVersion": 3,
          "selectedModules": ["agent-usage"],
          "consentVersion": 1,
          "keychainAccess": {
            "bruceStoreConfigured": true,
            "bruceStoreStorageVersion": 2,
            "externalSources": []
          },
          "pricingOverrides": {
            "k3-agent": {"inputPricePerMillion": 8.0, "outputPricePerMillion": 40.0}
          }
        }
        """
        try Data(legacyJSON.utf8).write(to: tempDir.appendingPathComponent("onboarding-v1.json"))

        let provider = OnboardingRunInputProvider(
            configStore: configStore,
            credentialStore: InMemoryCredentialStore()
        )
        let input = try await provider.runInput(for: .agentUsage)
        try expect(
            input.context["pricingOverrides"] == nil,
            "CollectorRunInput 不得再注入 context.pricingOverrides"
        )
    }

    private static func testSubscriptionAutoLoadAndScheme1CancelDecoupling() async throws {
        let transport = MockBillingTransport()
        var savedPrefs: BillingUserPreferences?
        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-25T10:00:00+08:00")!
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!

        let store = MonthlyBillingStore(
            transport: transport,
            initialPreferences: BillingUserPreferences(),
            savePreferences: { savedPrefs = $0 },
            nowProvider: { fixedNow },
            timeZoneProvider: { shanghai },
            undoTimeoutSeconds: 30
        )

        let artifact = AgentUsageArtifact(
            schemaVersion: 1,
            module: .agentUsage,
            generatedAt: "2026-12-25T10:00:00+08:00",
            agents: [],
            services: [
                AgentServiceItem(id: "zhipu_a", name: "Z.ai", status: "ok", windows: [], kind: "windows", plan: "pro", provider: "zhipu"),
                AgentServiceItem(id: "claude_a", name: "Claude", status: "ok", windows: [], kind: "windows", plan: nil, provider: "claude"),
            ],
            totalCostUsd: nil
        )
        let enabledProviders: Set<String> = ["zhipu", "claude"]

        // 1. 首次刷新自动从订阅服务加载并识别 Z.ai Pro
        await store.refresh(artifact: artifact, enabledProviderIDs: enabledProviders)
        let zhipuRow = store.resolvedPlans.first { $0.vendor.id == "zhipu" }
        try expect(zhipuRow?.included == true, "已启用的 Z.ai 须自动计入账单")
        try expect(zhipuRow?.activeTier.id == "pro", "Z.ai plan=pro 须自动识别为 pro 档")
        try expect(zhipuRow?.isAutoDetected == true, "Z.ai 须标记为自动识别态")

        // 2. 方案 1：再点已选档位取消计费 -> 产生撤销提示且不改订阅监控
        await store.toggleOrSelectTier(vendorId: "zhipu", tierId: "pro")
        let excludedZhipu = store.resolvedPlans.first { $0.vendor.id == "zhipu" }
        try expect(excludedZhipu?.included == false, "再点已选档位须取消计费")
        try expect(excludedZhipu?.userExcludedExplicitly == true, "取消计费须记录解耦排除标记")
        try expect(store.pendingUndo?.vendorId == "zhipu", "取消计费须弹出 4 秒撤销提示")
        try expect(savedPrefs?.vendorSelections["zhipu"]?.userExcludedExplicitly == true, "排除标记须持久化")

        // 3. 下一轮采集刷新（订阅服务 zhipu 仍为 enabled=true）：绝不得强行把 zhipu 拉回计费！
        await store.refresh(artifact: artifact, enabledProviderIDs: enabledProviders)
        let stillExcluded = store.resolvedPlans.first { $0.vendor.id == "zhipu" }
        try expect(stillExcluded?.included == false, "下轮刷新不得把用户取消计费的 zhipu 重新拉回")

        // 4. 点击撤销一键恢复计入
        await store.undoCancelVendorBilling()
        let restored = store.resolvedPlans.first { $0.vendor.id == "zhipu" }
        try expect(restored?.included == true, "撤销后 zhipu 须立即恢复计入")
        try expect(store.pendingUndo == nil, "撤销后应清除 Toast")
    }

    private static func testMultiAccountSubscriptionAndCustomPricePriority() throws {
        let services = [
            AgentServiceItem(id: "claude_acc_1", name: "Claude 1", status: "ok", windows: [], kind: "windows", plan: nil, provider: "claude"),
            AgentServiceItem(id: "claude_acc_2", name: "Claude 2", status: "ok", windows: [], kind: "windows", plan: nil, provider: "claude"),
        ]
        let prefs = BillingUserPreferences(
            vendorSelections: [
                "claude": CodingPlanVendorSelection(
                    included: true,
                    selectedTierId: "max",
                    billingCycle: .monthly,
                    accountCount: 1,
                    hasCustomAccountCount: false,
                    customMonthlyPrice: nil,
                    userExcludedExplicitly: false
                ),
            ]
        )
        let res = BillingPresentationPolicy.reconcile(
            preferences: prefs,
            catalog: BuiltinCodingPlanCatalog.allVendors,
            fxUsdCny: 7.2,
            enabledProviderIDs: ["claude"],
            services: services,
            currentMonth: "2026-12",
            updatedAtISO: "2026-12-25T10:00:00Z"
        )
        let claude = res.rows.first { $0.vendor.id == "claude" }!
        try expect(claude.accountCount == 2, "2 个 Claude 账号须自动核算为 ×2")
        try expect(abs(claude.totalPriceNative - 200.0) < 1e-6, "2 份 Max($100) 原币总额应为 $200")
        try expect(abs(claude.totalPriceCny - 1440.0) < 1e-6, "折合 CNY 应为 ¥1440")

        // 自定义优惠实付总额优先级最高
        var customPrefs = res.preferences
        customPrefs.vendorSelections["claude"]?.billingCycle = .custom
        customPrefs.vendorSelections["claude"]?.customMonthlyPrice = 160.0
        let customRes = BillingPresentationPolicy.reconcile(
            preferences: customPrefs,
            catalog: BuiltinCodingPlanCatalog.allVendors,
            fxUsdCny: 7.2,
            enabledProviderIDs: ["claude"],
            services: services,
            currentMonth: "2026-12",
            updatedAtISO: "2026-12-25T10:00:00Z"
        )
        let customClaude = customRes.rows.first { $0.vendor.id == "claude" }!
        try expect(abs(customClaude.totalPriceNative - 160.0) < 1e-6, "customMonthlyPrice 须覆盖默认 ×N 计价")
        try expect(abs(customClaude.totalPriceCny - 1152.0) < 1e-6, "自定义总额折合 CNY 应为 ¥1152")
    }

    private static func testCurrencyConversionAndMarkdownExport() throws {
        // CNY <-> USD 始终基于统一 CNY 基数折算，无往返漂移
        let cny = 720.0
        let usd = BillingPresentationPolicy.convertFromCny(cny, to: .usd, fxUsdCny: 7.2)
        try expect(abs(usd - 100.0) < 1e-9, "720 CNY / 7.2 应精确等于 100 USD")
        try expect(
            BillingPresentationPolicy.formatMoney(cny: cny, currency: .usd, fxUsdCny: 7.2, decimals: 2) == "$100.00",
            "USD 展示格式正确"
        )

        // 零数据月导出无 NaN / Infinity
        let emptyMonth = BillingMonthSummary(
            month: "2026-07",
            daysElapsed: 31,
            totalDays: 31,
            isCurrentMonth: false,
            totalActualCny: 0,
            fixedSubscriptionCny: 0,
            balanceSpendCny: 0,
            equivApiCny: 0,
            netSavedCny: 0,
            roiRatio: nil,
            blendedPer1MCny: nil,
            apiPer1MCny: nil,
            cacheSavingsCny: 0,
            cacheHitRate: nil,
            totalTokens: 0,
            dailySpendCny: 0,
            projectedMonthCny: 0,
            fxUsdCny: 7.2,
            entries: []
        )
        let md = BillingPresentationPolicy.exportMarkdown(month: emptyMonth, currency: .cny)
        try expect(md.contains("2026年7月"), "月报标题应含目标月份")
        try expect(!md.contains("NaN") && !md.contains("inf") && !md.contains("Inf"), "空月导出不得出现 NaN 或 Infinity")
    }

    private static func testSpendDeltaPulseAndFailureRetention() async throws {
        let transport = MockBillingTransport()
        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-25T10:00:00+08:00")!
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!

        func makeReport(decDsSpend: Double) -> BillingMonthlyReport {
            let nov = BillingMonthSummary(
                month: "2026-11", daysElapsed: 30, totalDays: 30, isCurrentMonth: false,
                totalActualCny: 720, fixedSubscriptionCny: 720, balanceSpendCny: 0,
                equivApiCny: 1500, netSavedCny: 780, roiRatio: 1500 / 720,
                blendedPer1MCny: 2.0, apiPer1MCny: 4.0, cacheSavingsCny: 200,
                cacheHitRate: 0.5, totalTokens: 360_000_000, dailySpendCny: 24,
                projectedMonthCny: 720, fxUsdCny: 7.2, entries: []
            )
            let total = 720 + decDsSpend
            let dec = BillingMonthSummary(
                month: "2026-12", daysElapsed: 25, totalDays: 31, isCurrentMonth: true,
                totalActualCny: total, fixedSubscriptionCny: 720, balanceSpendCny: decDsSpend,
                equivApiCny: 2000, netSavedCny: max(0, 2000 - total), roiRatio: 2000 / total,
                blendedPer1MCny: 2.0, apiPer1MCny: 5.0, cacheSavingsCny: 300,
                cacheHitRate: 0.6, totalTokens: 400_000_000, dailySpendCny: total / 25,
                projectedMonthCny: 720 + (decDsSpend / 25) * 31, fxUsdCny: 7.2,
                entries: [
                    BillingMonthEntry(
                        vendorId: "claude", displayName: "Claude", tierName: "Max",
                        accountCount: 1, billingKind: "subscription", actualCny: 720,
                        sharePercent: 720 / total * 100, equivApiCny: 1800, tokens: 300_000_000,
                        roiRatio: 2.5, currentBalanceCny: nil, ledgerEvents: []
                    ),
                    BillingMonthEntry(
                        vendorId: "deepseek", displayName: "DeepSeek", tierName: nil,
                        accountCount: 2, billingKind: "balance", actualCny: decDsSpend,
                        sharePercent: decDsSpend / total * 100, equivApiCny: 200, tokens: 100_000_000,
                        roiRatio: decDsSpend > 0 ? 200 / decDsSpend : nil, currentBalanceCny: 100, ledgerEvents: []
                    ),
                ]
            )
            return BillingMonthlyReport(fxUsdCny: 7.2, months: [nov, dec])
        }

        transport.reportQueue = [
            .success(makeReport(decDsSpend: 50.0)),
            .success(makeReport(decDsSpend: 54.50)),
            .failure(BillingClientError.collector("模拟查询临时失败")),
        ]

        let store = MonthlyBillingStore(
            transport: transport,
            nowProvider: { fixedNow },
            timeZoneProvider: { shanghai }
        )

        // 第 1 轮加载无基线，不弹脉冲
        await store.refresh(artifact: nil, enabledProviderIDs: [])
        try expect(store.spendDeltaPulse == nil, "首次加载不应弹消耗增量脉冲")

        // 第 2 轮当月 DeepSeek 消耗增加 ¥4.50 -> 准确触发脉冲
        await store.refresh(artifact: nil, enabledProviderIDs: [])
        try expect(store.spendDeltaPulse != nil, "当月实付增加须触发增量脉冲")
        try expect(abs((store.spendDeltaPulse?.deltaCny ?? 0) - 4.50) < 1e-6, "deltaCny 应为 4.50")
        try expect(store.spendDeltaPulse?.changedVendorIds == ["deepseek"], "变动供应商集合应仅含 deepseek")

        // 切至历史月时自动清除脉冲、不误弹
        store.selectMonth("2026-11")
        try expect(store.spendDeltaPulse == nil, "切换历史月须清除脉冲")

        // 第 3 轮查询失败 -> 保留上一份有效报告且暴露 lastError
        await store.refresh(artifact: nil, enabledProviderIDs: [])
        try expect(store.report != nil && store.report?.months.count == 2, "失败时须保留已有账单快照")
        try expect(store.lastError != nil, "失败时须记录可诊断错误")
    }

    private static func testRealCollectorBridgeBillingRoundTrip() async throws {
        let repoRoot = resolveRepoRoot()
        let rustBinary = repoRoot.appendingPathComponent("core/collector/target/debug/Bruce-collector")
        guard FileManager.default.isExecutableFile(atPath: rustBinary.path) else {
            throw BillingHarnessFailure(message: "缺少已编译的 Bruce-collector: \(rustBinary.path)")
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bruce-bridge-billing-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let billingDB = tempDir.appendingPathComponent("billing-ledger-v1.sqlite")
        let usageDB = tempDir.appendingPathComponent("missing-usage-history.sqlite")
        let client = CollectorBillingBridgeClient(
            executableURL: rustBinary,
            homeURL: tempDir,
            pathOverrides: [
                "billing_ledger_db": billingDB.path,
                "usage_history_db": usageDB.path,
            ]
        )

        let fixedNow = ISO8601DateFormatter().date(from: "2026-12-25T10:00:00+08:00")!
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!

        // 1. 写入 12 月快照
        let syncReceipt = try await client.syncMonthSnapshot(
            month: "2026-12",
            snapshots: [
                BillingMonthPlanSnapshotInput(
                    month: "2026-12",
                    vendorId: "zhipu",
                    tierId: "pro",
                    cycle: "monthly",
                    accountCount: 1,
                    unitPrice: 538.0,
                    currency: "CNY",
                    included: true,
                    autoDetected: true,
                    updatedAt: "2026-12-25T10:00:00+08:00"
                ),
            ]
        )
        try expect(syncReceipt.writtenCount == 1, "syncMonthSnapshot 须写入 1 条")

        // 2. 补录一笔 DeepSeek 充值
        let topupReceipt = try await client.recordManualTopup(
            BillingManualTopupRequest(
                providerId: "deepseek",
                accountId: "deepseek_main",
                occurredAt: "2026-12-22T12:00:00+08:00",
                month: "2026-12",
                amount: 150.0,
                currency: "CNY",
                note: "端到端单测补录"
            )
        )
        try expect(topupReceipt.event.kind == "manual_topup", "manual_topup 事件类型匹配")

        // 3. 查询近 6 个月账单
        let report = try await client.queryMonthly(months: 6, now: fixedNow, timeZone: shanghai)
        try expect(report.months.count == 6, "queryMonthly 须返回 6 个自然月")
        let dec = report.months.last!
        try expect(dec.month == "2026-12", "末月须为 2026-12")
        try expect(abs(dec.totalActualCny - 538.0) < 1e-6, "12 月实付总额应为 538 CNY")
        try expect(dec.entries.contains(where: { $0.vendorId == "zhipu" }), "应含 zhipu 订阅行")
        try expect(
            dec.entries.first(where: { $0.vendorId == "deepseek" })?.ledgerEvents.count == 1,
            "应含补录的 DeepSeek 流水记录"
        )
    }

    private static func resolveRepoRoot() -> URL {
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
}
