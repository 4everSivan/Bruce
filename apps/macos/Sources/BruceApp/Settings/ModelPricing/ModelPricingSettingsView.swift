import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 模型计费三页签主外壳 (T59, design/18 R7.1 / R8)

enum ModelPricingSubTab: String, CaseIterable, Identifiable {
    case monthlyBill = "月度账单"
    case codingPlans = "Coding Plan"
    case modelRates = "模型单价"

    var id: String { rawValue }
}

/// 设置中心「模型计费」全高铺满工作台：
/// 单行顶栏（标题 + 滑动分段器 + 币种切换）+ 全高三页签独立内滚容器 + 方案 1 撤销悬浮胶囊。
struct ModelPricingSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @EnvironmentObject private var pricingSync: PricingCatalogSyncService
    @EnvironmentObject private var billingStore: MonthlyBillingStore
    @Environment(\.motionSuppressed) private var motionSuppressed

    @Namespace private var tabNamespace
    @State private var activeTab: ModelPricingSubTab = .monthlyBill
    @State private var editingVendorRow: ResolvedCodingPlanRow?
    @State private var topupTargetEntry: BillingMonthEntry?
    @State private var showsExportSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            topHeaderBar

            Group {
                switch activeTab {
                case .monthlyBill:
                    MonthlyBillView(
                        onSwitchToCodingPlans: { switchTab(.codingPlans) },
                        onOpenExportSheet: { showsExportSheet = true },
                        onOpenTopupSheet: { entry in topupTargetEntry = entry }
                    )
                case .codingPlans:
                    CodingPlanMatrixView(
                        onEditVendorDetail: { row in editingVendorRow = row }
                    )
                case .modelRates:
                    ModelRateTableView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) {
            if let undo = billingStore.pendingUndo {
                undoToastBanner(undo)
                    .padding(.top, 42)
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
        }
        .animation(motionSuppressed ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: billingStore.pendingUndo?.id)
        .task {
            await billingStore.syncIfArtifactChanged(
                artifactRevision: model.currentArtifactRevision,
                artifact: model.decodedAgentUsageArtifact(),
                enabledProviderIDs: coordinator.enabledSubscriptionProviderIDs
            )
        }
        .onChange(of: model.currentArtifactRevision) { _, newRevision in
            Task {
                await billingStore.syncIfArtifactChanged(
                    artifactRevision: newRevision,
                    artifact: model.decodedAgentUsageArtifact(),
                    enabledProviderIDs: coordinator.enabledSubscriptionProviderIDs
                )
            }
        }
        .onChange(of: coordinator.enabledSubscriptionProviderIDs) { _, enabledIDs in
            Task {
                await billingStore.syncIfArtifactChanged(
                    artifactRevision: model.currentArtifactRevision,
                    artifact: model.decodedAgentUsageArtifact(),
                    enabledProviderIDs: enabledIDs
                )
            }
        }
        .sheet(item: $editingVendorRow) { row in
            VendorBillingDetailSheet(row: row) { tierId, cycle, accountCount, customPrice in
                Task {
                    await billingStore.updateVendorBillingDetail(
                        vendorId: row.vendor.id,
                        tierId: tierId,
                        cycle: cycle,
                        accountCount: accountCount,
                        customMonthlyPrice: customPrice
                    )
                }
            }
        }
        .sheet(item: $topupTargetEntry) { entry in
            ManualTopupSheet(
                entry: entry,
                monthKey: billingStore.selectedMonthKey
            ) { accountId, occurredAt, month, amount, currency, note in
                Task {
                    let ok = await billingStore.recordManualTopup(
                        providerId: entry.vendorId,
                        accountId: accountId,
                        occurredAt: occurredAt,
                        month: month,
                        amount: amount,
                        currency: currency,
                        note: note
                    )
                    if ok {
                        model.postSettingsToast("已补录 \(entry.displayName) 充值", tone: .ok)
                    }
                }
            }
        }
        .sheet(isPresented: $showsExportSheet) {
            MonthlyBillExportSheet(
                monthLabel: BillingPresentationPolicy.monthTitle(billingStore.selectedMonthKey),
                markdown: billingStore.exportSelectedMonthMarkdown()
            )
        }
    }

    // MARK: - 顶栏：标题 + matchedGeometryEffect 滑动分段器 + 币种切换

    private var topHeaderBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("模型计费")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                slidingTabBar
                currencyToggleButton
            }
        }
    }

    private var slidingTabBar: some View {
        HStack(spacing: 2) {
            ForEach(ModelPricingSubTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    switchTab(tab)
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? SettingsDemoTokens.segSelectedText : SettingsDemoTokens.text2)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(SettingsDemoTokens.segSelectedBg)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                            .strokeBorder(SettingsDemoTokens.segSelectedBorder, lineWidth: 0.8)
                                    )
                                    .shadow(color: Color.black.opacity(0.10), radius: 2, x: 0, y: 1)
                                    .matchedGeometryEffect(id: "mp_tab_thumb", in: tabNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(SettingsDemoTokens.segTrack)
        .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private var currencyToggleButton: some View {
        Button {
            let next: BillingDisplayCurrency = billingStore.displayCurrency == .cny ? .usd : .cny
            withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.22)) {
                billingStore.setDisplayCurrency(next)
            }
        } label: {
            Text(billingStore.displayCurrency == .cny ? "¥ CNY" : "$ USD")
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(SettingsDemoTokens.surface)
                .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(String(format: "参考汇率 1 USD ≈ ¥%.2f", billingStore.fxUsdCny))
    }

    // MARK: - 方案 1 取消计费 4 秒撤销悬浮胶囊

    private func undoToastBanner(_ undo: BillingCancelUndoState) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(SettingsDemoTokens.warn)
                .frame(width: 6, height: 6)
            Text("已取消 \(undo.vendorName) 计费（额度监控不变）")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text)
            Button("撤销") {
                Task {
                    await billingStore.undoCancelVendorBilling()
                }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(SettingsDemoTokens.accent)
            .buttonStyle(.plain)

            Button {
                billingStore.dismissUndoToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
    }

    private func switchTab(_ tab: ModelPricingSubTab) {
        guard activeTab != tab else { return }
        withAnimation(motionSuppressed ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
            activeTab = tab
        }
    }
}
