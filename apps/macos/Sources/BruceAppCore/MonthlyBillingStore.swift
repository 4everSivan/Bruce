import BruceOnboardingCore
import Combine
import Foundation

// MARK: - 实时消耗增量脉冲与撤销提示模型 (T58, design/18 R7.3 / R7.5)

package struct BillingSpendDeltaPulse: Equatable, Sendable {
    package let id: UUID
    package let month: String
    package let deltaCny: Double
    package let changedVendorIds: Set<String>

    package init(
        id: UUID = UUID(),
        month: String,
        deltaCny: Double,
        changedVendorIds: Set<String>
    ) {
        self.id = id
        self.month = month
        self.deltaCny = deltaCny
        self.changedVendorIds = changedVendorIds
    }
}

package struct BillingCancelUndoState: Equatable, Sendable, Identifiable {
    package let id: UUID
    package let vendorId: String
    package let vendorName: String
    package let previousSelection: CodingPlanVendorSelection?

    package init(
        id: UUID = UUID(),
        vendorId: String,
        vendorName: String,
        previousSelection: CodingPlanVendorSelection?
    ) {
        self.id = id
        self.vendorId = vendorId
        self.vendorName = vendorName
        self.previousSelection = previousSelection
    }
}

// MARK: - 月度账单与 Coding Plan 状态协调器 (T58, design/18 R4/R6/R7.5)

@MainActor
package final class MonthlyBillingStore: ObservableObject {
    @Published package private(set) var report: BillingMonthlyReport?
    @Published package private(set) var selectedMonthKey: String
    @Published package private(set) var isLoading = false
    @Published package private(set) var lastError: String?
    @Published package private(set) var preferences: BillingUserPreferences
    @Published package private(set) var resolvedPlans: [ResolvedCodingPlanRow] = []
    @Published package private(set) var spendDeltaPulse: BillingSpendDeltaPulse?
    @Published package private(set) var pendingUndo: BillingCancelUndoState?

    private let transport: any BillingBridgeTransport
    private let savePreferences: @MainActor (BillingUserPreferences) -> Void
    private let nowProvider: @Sendable () -> Date
    private let timeZoneProvider: @Sendable () -> TimeZone
    private let undoTimeoutSeconds: Double

    private var lastKnownEnabledProviders: Set<String>?
    private var lastSyncedSnapshotSignature: String?
    private var lastServices: [AgentServiceItem] = []
    private var lastObservedArtifactRevision: UInt64 = 0
    private var undoDismissTask: Task<Void, Never>?
    private var pulseClearTask: Task<Void, Never>?

    package init(
        transport: any BillingBridgeTransport,
        initialPreferences: BillingUserPreferences = BillingUserPreferences(),
        savePreferences: @escaping @MainActor (BillingUserPreferences) -> Void = { _ in },
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        timeZoneProvider: @escaping @Sendable () -> TimeZone = { .autoupdatingCurrent },
        undoTimeoutSeconds: Double = 4.0
    ) {
        self.transport = transport
        self.preferences = initialPreferences
        self.savePreferences = savePreferences
        self.nowProvider = nowProvider
        self.timeZoneProvider = timeZoneProvider
        self.undoTimeoutSeconds = undoTimeoutSeconds
        self.selectedMonthKey = BillingPresentationPolicy.currentMonthKey(
            now: nowProvider(),
            timeZone: timeZoneProvider()
        )
        recomputePlans(
            enabledProviderIDs: [],
            services: [],
            persistChanges: false
        )
    }

    // MARK: - 派生计算属性

    package var fxUsdCny: Double {
        report?.fxUsdCny ?? BuiltinCodingPlanCatalog.currentFxRates.usdCny
    }

    package var displayCurrency: BillingDisplayCurrency {
        preferences.displayCurrency
    }

    package var codingPlanCycleView: CodingPlanCycleView {
        preferences.codingPlanCycleView
    }

    package var months: [BillingMonthSummary] {
        report?.months ?? []
    }

    package var selectedMonthSummary: BillingMonthSummary? {
        guard let months = report?.months, !months.isEmpty else { return nil }
        return months.first(where: { $0.month == selectedMonthKey }) ?? months.last
    }

    package var previousMonthSummary: BillingMonthSummary? {
        guard let months = report?.months,
              let idx = months.firstIndex(where: { $0.month == selectedMonthKey }),
              idx > 0 else {
            return nil
        }
        return months[idx - 1]
    }

    package var includedPlanRows: [ResolvedCodingPlanRow] {
        resolvedPlans.filter(\.included)
    }

    package var excludedPlanRows: [ResolvedCodingPlanRow] {
        resolvedPlans.filter { !$0.included }
    }

    package var totalIncludedCodingPlanCny: Double {
        includedPlanRows.reduce(0) { $0 + $1.totalPriceCny }
    }

    // MARK: - 生命周期刷新（随 artifactRevision / 订阅变更触发）

    package func syncIfArtifactChanged(
        artifactRevision: UInt64,
        artifact: AgentUsageArtifact?,
        enabledProviderIDs: Set<String>
    ) async {
        let needsInitialLoad = report == nil
        guard needsInitialLoad || artifactRevision != lastObservedArtifactRevision || enabledProviderIDs != lastKnownEnabledProviders else {
            return
        }
        lastObservedArtifactRevision = artifactRevision
        await refresh(
            artifact: artifact,
            enabledProviderIDs: enabledProviderIDs,
            forceSyncSnapshot: false
        )
    }

    package func refresh(
        artifact: AgentUsageArtifact?,
        enabledProviderIDs: Set<String>,
        forceSyncSnapshot: Bool = false
    ) async {
        let services = artifact?.services ?? lastServices
        lastServices = services
        let reconciliation = recomputePlans(
            enabledProviderIDs: enabledProviderIDs,
            services: services,
            persistChanges: true
        )

        isLoading = true
        defer { isLoading = false }

        // 若当月套餐快照较上次同步有变化（或强制同步），先同步写入当月不可变快照
        let signature = snapshotSignature(reconciliation.currentMonthSnapshots)
        if forceSyncSnapshot || signature != lastSyncedSnapshotSignature {
            let currentMonth = BillingPresentationPolicy.currentMonthKey(
                now: nowProvider(),
                timeZone: timeZoneProvider()
            )
            do {
                _ = try await transport.syncMonthSnapshot(
                    month: currentMonth,
                    snapshots: reconciliation.currentMonthSnapshots
                )
                lastSyncedSnapshotSignature = signature
            } catch {
                lastError = error.localizedDescription
            }
        }

        // 单次 Bridge queryMonthly 拉取近 6 个月完整聚合
        do {
            let previousReport = report
            let fetched = try await transport.queryMonthly(
                months: 6,
                now: nowProvider(),
                timeZone: timeZoneProvider()
            )
            report = fetched
            lastError = nil

            if !fetched.months.contains(where: { $0.month == selectedMonthKey }),
               let latest = fetched.months.last {
                selectedMonthKey = latest.month
            }

            detectSpendDeltaPulse(previous: previousReport, current: fetched)
        } catch {
            // 保留上一份有效账单快照，不清空界面 (R4.2)
            lastError = error.localizedDescription
        }
    }

    // MARK: - 月份与币种切换

    package func selectMonth(_ monthKey: String) {
        guard selectedMonthKey != monthKey else { return }
        selectedMonthKey = monthKey
        // 切月份不误触消耗增量脉冲 (R7.5)
        spendDeltaPulse = nil
    }

    package func stepMonth(delta: Int) {
        guard let months = report?.months,
              let idx = months.firstIndex(where: { $0.month == selectedMonthKey }) else {
            return
        }
        let target = idx + delta
        guard months.indices.contains(target) else { return }
        selectMonth(months[target].month)
    }

    package func canStepMonth(delta: Int) -> Bool {
        guard let months = report?.months,
              let idx = months.firstIndex(where: { $0.month == selectedMonthKey }) else {
            return false
        }
        return months.indices.contains(idx + delta)
    }

    package func setDisplayCurrency(_ currency: BillingDisplayCurrency) {
        guard preferences.displayCurrency != currency else { return }
        preferences.displayCurrency = currency
        savePreferences(preferences)
    }

    package func setCodingPlanCycleView(_ cycleView: CodingPlanCycleView) {
        guard preferences.codingPlanCycleView != cycleView else { return }
        preferences.codingPlanCycleView = cycleView
        savePreferences(preferences)
        _ = recomputePlans(
            enabledProviderIDs: lastKnownEnabledProviders ?? [],
            services: lastServices,
            persistChanges: false
        )
    }

    // MARK: - Coding Plan 选档 / 方案 1 取消计费 + 撤销 / 自定义实付 (R6.2 / R6.3 / R7.3)

    package func toggleOrSelectTier(vendorId: String, tierId: String) async {
        if let row = resolvedPlans.first(where: { $0.vendor.id == vendorId }),
           row.included,
           row.activeTier.id.caseInsensitiveCompare(tierId) == .orderedSame {
            await cancelVendorBilling(vendorId: vendorId)
            return
        }
        pendingUndo = nil
        undoDismissTask?.cancel()
        preferences = BillingPresentationPolicy.selectTier(
            vendorId: vendorId,
            tierId: tierId,
            defaultCycleView: preferences.codingPlanCycleView,
            in: preferences
        )
        savePreferences(preferences)
        await syncAndRefreshAfterPreferenceChange()
    }

    package func cancelVendorBilling(vendorId: String) async {
        let vendorName = resolvedPlans.first(where: { $0.vendor.id == vendorId })?.vendor.displayName ?? vendorId
        let (updated, previous) = BillingPresentationPolicy.excludeVendor(
            vendorId: vendorId,
            in: preferences
        )
        preferences = updated
        savePreferences(preferences)

        let undo = BillingCancelUndoState(
            vendorId: vendorId,
            vendorName: vendorName,
            previousSelection: previous
        )
        pendingUndo = undo
        scheduleUndoDismiss(undoId: undo.id)

        await syncAndRefreshAfterPreferenceChange()
    }

    package func undoCancelVendorBilling() async {
        guard let undo = pendingUndo else { return }
        undoDismissTask?.cancel()
        pendingUndo = nil
        preferences = BillingPresentationPolicy.restoreVendor(
            vendorId: undo.vendorId,
            previousSelection: undo.previousSelection,
            in: preferences
        )
        savePreferences(preferences)
        await syncAndRefreshAfterPreferenceChange()
    }

    package func dismissUndoToast() {
        undoDismissTask?.cancel()
        pendingUndo = nil
    }

    package func updateVendorBillingDetail(
        vendorId: String,
        tierId: String,
        cycle: CodingPlanBillingCycle,
        accountCount: Int,
        customMonthlyPrice: Double?
    ) async {
        pendingUndo = nil
        undoDismissTask?.cancel()
        var selection = preferences.vendorSelections[vendorId] ?? CodingPlanVendorSelection()
        selection.included = true
        selection.selectedTierId = tierId
        selection.billingCycle = cycle
        selection.accountCount = max(1, accountCount)
        selection.hasCustomAccountCount = true
        selection.customMonthlyPrice = cycle == .custom ? customMonthlyPrice : nil
        selection.userExcludedExplicitly = false
        preferences.vendorSelections[vendorId] = selection
        savePreferences(preferences)
        await syncAndRefreshAfterPreferenceChange()
    }

    // MARK: - 手动补录充值与月报导出 (R3.4 / R4.3)

    @discardableResult
    package func recordManualTopup(
        providerId: String,
        accountId: String,
        occurredAt: String,
        month: String,
        amount: Double,
        currency: String,
        note: String
    ) async -> Bool {
        guard amount.isFinite, amount > 0 else {
            lastError = "充值金额必须为大于 0 的数字"
            return false
        }
        isLoading = true
        defer { isLoading = false }
        do {
            _ = try await transport.recordManualTopup(
                BillingManualTopupRequest(
                    providerId: providerId,
                    accountId: accountId,
                    occurredAt: occurredAt,
                    month: month,
                    amount: amount,
                    currency: currency,
                    note: note
                )
            )
            lastError = nil
            let fetched = try await transport.queryMonthly(
                months: 6,
                now: nowProvider(),
                timeZone: timeZoneProvider()
            )
            report = fetched
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    package func exportSelectedMonthMarkdown() -> String {
        guard let summary = selectedMonthSummary else {
            return "# Bruce AI 月度账单\n\n暂无可导出的月度账单数据。\n"
        }
        return BillingPresentationPolicy.exportMarkdown(
            month: summary,
            currency: preferences.displayCurrency
        )
    }

    /// 供外部（如双表热同步完成后）重新解析目录并刷新账单。
    package func reloadAfterCatalogSync(
        artifact: AgentUsageArtifact?,
        enabledProviderIDs: Set<String>
    ) async {
        await refresh(
            artifact: artifact,
            enabledProviderIDs: enabledProviderIDs,
            forceSyncSnapshot: true
        )
    }

    // MARK: - Private Helpers

    @discardableResult
    private func recomputePlans(
        enabledProviderIDs: Set<String>,
        services: [AgentServiceItem],
        persistChanges: Bool
    ) -> BillingReconciliationResult {
        let now = nowProvider()
        let tz = timeZoneProvider()
        let month = BillingPresentationPolicy.currentMonthKey(now: now, timeZone: tz)
        let iso = ISO8601DateFormatter().string(from: now)

        let result = BillingPresentationPolicy.reconcile(
            preferences: preferences,
            catalog: BuiltinCodingPlanCatalog.allVendors,
            fxUsdCny: fxUsdCny,
            enabledProviderIDs: enabledProviderIDs,
            previousEnabledProviderIDs: lastKnownEnabledProviders,
            services: services,
            currentMonth: month,
            updatedAtISO: iso
        )
        lastKnownEnabledProviders = enabledProviderIDs
        resolvedPlans = result.rows
        if result.preferences != preferences {
            preferences = result.preferences
            if persistChanges {
                savePreferences(preferences)
            }
        }
        return result
    }

    private func syncAndRefreshAfterPreferenceChange() async {
        await refresh(
            artifact: nil,
            enabledProviderIDs: lastKnownEnabledProviders ?? [],
            forceSyncSnapshot: true
        )
    }

    private func detectSpendDeltaPulse(
        previous: BillingMonthlyReport?,
        current: BillingMonthlyReport
    ) {
        guard let previous,
              let currentMonth = current.months.first(where: \.isCurrentMonth),
              let previousMonth = previous.months.first(where: { $0.month == currentMonth.month }) else {
            return
        }
        // 仅在当前选中当月且实付严格增长 >= 0.005 元时触发增量脉冲 (R7.5)
        guard selectedMonthKey == currentMonth.month else { return }
        let delta = currentMonth.totalActualCny - previousMonth.totalActualCny
        guard delta >= 0.005 else { return }

        let prevByVendor = Dictionary(uniqueKeysWithValues: previousMonth.entries.map { ($0.vendorId, $0.actualCny) })
        var changed = Set<String>()
        for entry in currentMonth.entries {
            let old = prevByVendor[entry.vendorId] ?? 0
            if entry.actualCny - old >= 0.005 {
                changed.insert(entry.vendorId)
            }
        }
        let pulse = BillingSpendDeltaPulse(
            month: currentMonth.month,
            deltaCny: delta,
            changedVendorIds: changed
        )
        spendDeltaPulse = pulse
        pulseClearTask?.cancel()
        pulseClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled, let self, self.spendDeltaPulse?.id == pulse.id else { return }
            self.spendDeltaPulse = nil
        }
    }

    private func scheduleUndoDismiss(undoId: UUID) {
        undoDismissTask?.cancel()
        guard undoTimeoutSeconds > 0 else { return }
        undoDismissTask = Task { [weak self] in
            let nanos = UInt64(max(0.1, self?.undoTimeoutSeconds ?? 4.0) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self, self.pendingUndo?.id == undoId else { return }
            self.pendingUndo = nil
        }
    }

    private func snapshotSignature(_ snapshots: [BillingMonthPlanSnapshotInput]) -> String {
        snapshots
            .map { "\($0.month)|\($0.vendorId)|\($0.tierId)|\($0.cycle)|\($0.accountCount)|\($0.unitPrice)|\($0.currency)|\($0.included)|\($0.autoDetected)" }
            .joined(separator: ";")
    }
}
