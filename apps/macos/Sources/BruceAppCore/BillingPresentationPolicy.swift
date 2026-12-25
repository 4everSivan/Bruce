import BruceOnboardingCore
import Foundation

// MARK: - Coding Plan 解析行模型（供 Tab 2 矩阵与快照同步共用）

package struct ResolvedCodingPlanRow: Identifiable, Equatable, Sendable {
    package let vendor: CodingPlanVendor
    package let included: Bool
    package let activeTier: CodingPlanTier
    package let detectedTierId: String?
    package let isAutoDetected: Bool
    package let billingCycle: CodingPlanBillingCycle
    package let accountCount: Int
    package let customMonthlyPrice: Double?
    package let isProviderEnabled: Bool
    package let userExcludedExplicitly: Bool
    /// 原币单份月费（或 custom 时的总额）。
    package let unitPriceNative: Double
    /// 原币当月实付总额（custom 时直接取 customMonthlyPrice，否则 unitPrice * accountCount）。
    package let totalPriceNative: Double
    /// 折合 CNY 的当月实付总额（用于排序与跨币种汇总）。
    package let totalPriceCny: Double

    package var id: String { vendor.id }
}

package struct BillingReconciliationResult: Equatable, Sendable {
    package let preferences: BillingUserPreferences
    package let rows: [ResolvedCodingPlanRow]
    package let currentMonthSnapshots: [BillingMonthPlanSnapshotInput]
}

// MARK: - 计费协调纯策略 (T58, design/18 R4.3 / R6.2 / R6.3)

package enum BillingPresentationPolicy {
    /// 统一以 CNY 为基准折算展示币种，杜绝来回切换舍入漂移 (R4.3)。
    package static func convertFromCny(
        _ amountCny: Double,
        to currency: BillingDisplayCurrency,
        fxUsdCny: Double
    ) -> Double {
        switch currency {
        case .cny:
            return amountCny
        case .usd:
            guard fxUsdCny > 0 else { return amountCny }
            return amountCny / fxUsdCny
        }
    }

    package static func convertToCny(
        _ amount: Double,
        from currency: CodingPlanCurrency,
        fxUsdCny: Double
    ) -> Double {
        switch currency {
        case .cny:
            return amount
        case .usd:
            return amount * fxUsdCny
        }
    }

    /// R6.2 + R6.3: 将用户偏好、「订阅服务」启用状态与实时采集 `services[]` 合并为
    /// 1 厂商 1 行的有效计费清单与当月 `monthly_plan_snapshots` 负载。
    package static func reconcile(
        preferences: BillingUserPreferences,
        catalog: [CodingPlanVendor],
        fxUsdCny: Double,
        enabledProviderIDs: Set<String>,
        previousEnabledProviderIDs: Set<String>? = nil,
        services: [AgentServiceItem],
        currentMonth: String,
        updatedAtISO: String,
        resolveTier: (String, String?) -> String? = { vendorID, rawPlan in
            BuiltinCodingPlanCatalog.resolvePlanTier(vendorID: vendorID, rawPlan: rawPlan)?.tierId
        }
    ) -> BillingReconciliationResult {
        var updatedPrefs = preferences
        let enabledLower = Set(enabledProviderIDs.map { $0.lowercased() })
        let previousLower = previousEnabledProviderIDs.map { Set($0.map { $0.lowercased() }) }

        var rows: [ResolvedCodingPlanRow] = []
        var snapshots: [BillingMonthPlanSnapshotInput] = []

        for vendor in catalog where vendor.billingKind == .subscription {
            guard let fallbackTier = vendor.tiers.first else { continue }

            // 匹配所有隶属本厂商的已启用 Provider（含 grokBot 等 aliasProviderIds）
            var candidateProviderIDs: [String] = []
            if let integrated = vendor.integratedProviderId {
                candidateProviderIDs.append(integrated.lowercased())
            }
            for alias in vendor.aliasProviderIds {
                candidateProviderIDs.append(alias.lowercased())
            }

            let isProviderEnabled = candidateProviderIDs.contains { enabledLower.contains($0) }
            let wasProviderEnabled = previousLower.map { prev in
                candidateProviderIDs.contains { prev.contains($0) }
            } ?? false

            // 从 AgentUsageArtifact.services 提取该厂商对应的账号数与首个非空 plan 字符串
            let matchingServices = services.filter { item in
                let rawProvider = (item.provider ?? SubscriptionPresentationPolicy.providerID(for: item)).lowercased()
                return candidateProviderIDs.contains(rawProvider)
            }
            let distinctAccountIDs = Set(matchingServices.map(\.id))
            let detectedAccountCount = max(1, distinctAccountIDs.count)

            let rawPlan = matchingServices
                .compactMap(\.plan)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            let detectedTierId = rawPlan.flatMap { resolveTier(vendor.id, $0) }

            var selection = updatedPrefs.vendorSelections[vendor.id]

            if isProviderEnabled {
                if var existing = selection {
                    if !existing.userExcludedExplicitly {
                        existing.included = true
                        if !existing.hasCustomAccountCount {
                            existing.accountCount = detectedAccountCount
                        }
                        if existing.selectedTierId == nil, let detectedTierId {
                            existing.selectedTierId = detectedTierId
                        }
                    }
                    selection = existing
                } else {
                    // 首次从「订阅服务」自动加载进计费清单 (R6.2)
                    selection = CodingPlanVendorSelection(
                        included: true,
                        selectedTierId: detectedTierId ?? fallbackTier.id,
                        billingCycle: preferences.codingPlanCycleView == .annual ? .annual : .monthly,
                        accountCount: detectedAccountCount,
                        hasCustomAccountCount: false,
                        customMonthlyPrice: nil,
                        userExcludedExplicitly: false
                    )
                }
            } else if wasProviderEnabled, var existing = selection {
                // 用户在「订阅服务」主动关闭了该 Provider -> 同步停止计入并重置排除标记
                existing.included = false
                existing.userExcludedExplicitly = false
                selection = existing
            }

            if let selection {
                updatedPrefs.vendorSelections[vendor.id] = selection
            }

            let included = selection?.included ?? false
            let effectiveTierId = selection?.selectedTierId ?? detectedTierId ?? fallbackTier.id
            let activeTier = vendor.tier(id: effectiveTierId) ?? fallbackTier
            let isAutoDetected = isProviderEnabled
                && detectedTierId != nil
                && detectedTierId?.caseInsensitiveCompare(activeTier.id) == .orderedSame
            let billingCycle = selection?.billingCycle
                ?? (preferences.codingPlanCycleView == .annual ? .annual : .monthly)
            let accountCount = max(1, selection?.accountCount ?? detectedAccountCount)
            let customPrice = selection?.customMonthlyPrice

            let unitPriceNative: Double
            let totalPriceNative: Double
            if billingCycle == .custom, let customPrice, customPrice.isFinite, customPrice >= 0 {
                unitPriceNative = customPrice
                totalPriceNative = customPrice
            } else {
                unitPriceNative = billingCycle == .annual ? activeTier.annualMonthly : activeTier.monthly
                totalPriceNative = unitPriceNative * Double(accountCount)
            }
            let totalPriceCny = convertToCny(totalPriceNative, from: vendor.currency, fxUsdCny: fxUsdCny)

            rows.append(
                ResolvedCodingPlanRow(
                    vendor: vendor,
                    included: included,
                    activeTier: activeTier,
                    detectedTierId: detectedTierId,
                    isAutoDetected: isAutoDetected,
                    billingCycle: billingCycle,
                    accountCount: accountCount,
                    customMonthlyPrice: customPrice,
                    isProviderEnabled: isProviderEnabled,
                    userExcludedExplicitly: selection?.userExcludedExplicitly ?? false,
                    unitPriceNative: unitPriceNative,
                    totalPriceNative: totalPriceNative,
                    totalPriceCny: totalPriceCny
                )
            )

            if included {
                snapshots.append(
                    BillingMonthPlanSnapshotInput(
                        month: currentMonth,
                        vendorId: vendor.id,
                        tierId: activeTier.id,
                        cycle: billingCycle.rawValue,
                        accountCount: accountCount,
                        unitPrice: unitPriceNative,
                        currency: vendor.currency.rawValue,
                        included: true,
                        autoDetected: isAutoDetected,
                        updatedAt: updatedAtISO
                    )
                )
            }
        }

        return BillingReconciliationResult(
            preferences: updatedPrefs,
            rows: rows,
            currentMonthSnapshots: snapshots
        )
    }

    // MARK: - 方案 1：极简取消计费与撤销 (R6.2 / R7.3)

    package static func excludeVendor(
        vendorId: String,
        in preferences: BillingUserPreferences
    ) -> (updated: BillingUserPreferences, previous: CodingPlanVendorSelection?) {
        var next = preferences
        let previous = next.vendorSelections[vendorId]
        var updatedSelection = previous ?? CodingPlanVendorSelection(included: false)
        updatedSelection.included = false
        updatedSelection.userExcludedExplicitly = true
        next.vendorSelections[vendorId] = updatedSelection
        return (next, previous)
    }

    package static func restoreVendor(
        vendorId: String,
        previousSelection: CodingPlanVendorSelection?,
        in preferences: BillingUserPreferences
    ) -> BillingUserPreferences {
        var next = preferences
        if let previousSelection {
            next.vendorSelections[vendorId] = previousSelection
        } else {
            next.vendorSelections.removeValue(forKey: vendorId)
        }
        return next
    }

    package static func selectTier(
        vendorId: String,
        tierId: String,
        defaultCycleView: CodingPlanCycleView,
        in preferences: BillingUserPreferences
    ) -> BillingUserPreferences {
        var next = preferences
        var selection = next.vendorSelections[vendorId] ?? CodingPlanVendorSelection(
            included: true,
            selectedTierId: tierId,
            billingCycle: defaultCycleView == .annual ? .annual : .monthly
        )
        selection.included = true
        selection.selectedTierId = tierId
        selection.userExcludedExplicitly = false
        if selection.billingCycle == .custom {
            // 用户重选标准档位时切回目录计价，避免旧自定义价覆盖新选档位
            selection.billingCycle = defaultCycleView == .annual ? .annual : .monthly
            selection.customMonthlyPrice = nil
        }
        next.vendorSelections[vendorId] = selection
        return next
    }

    // MARK: - 格式化与 Markdown 月报导出 (R4.3 / R7.2)

    package static func formatMoney(
        cny: Double,
        currency: BillingDisplayCurrency,
        fxUsdCny: Double,
        decimals: Int = 2
    ) -> String {
        let converted = convertFromCny(cny, to: currency, fxUsdCny: fxUsdCny)
        let safe = converted.isFinite ? converted : 0
        let formatted = formatNumber(safe, decimals: decimals)
        return "\(currency.symbol)\(formatted)"
    }

    package static func formatNativeMoney(
        amount: Double,
        currency: CodingPlanCurrency,
        decimals: Int? = nil
    ) -> String {
        let symbol = currency == .cny ? "¥" : "$"
        let safe = amount.isFinite ? amount : 0
        let resolvedDecimals: Int
        if let decimals {
            resolvedDecimals = decimals
        } else {
            resolvedDecimals = abs(safe.rounded() - safe) < 0.005 ? 0 : 2
        }
        return "\(symbol)\(formatNumber(safe, decimals: resolvedDecimals))"
    }

    package static func formatNumber(_ value: Double, decimals: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = decimals
        formatter.maximumFractionDigits = decimals
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.\(decimals)f", value)
    }

    package static func formatTokens(_ total: UInt64) -> String {
        if total >= 1_000_000_000 {
            return String(format: "%.2fB", Double(total) / 1_000_000_000.0)
        } else if total >= 1_000_000 {
            return String(format: "%.1fM", Double(total) / 1_000_000.0)
        } else if total >= 1_000 {
            return String(format: "%.1fK", Double(total) / 1_000.0)
        }
        return "\(total)"
    }

    package static func monthTitle(_ monthKey: String) -> String {
        let parts = monthKey.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]) else {
            return monthKey
        }
        return "\(year)年\(month)月"
    }

    package static func shortMonthLabel(_ monthKey: String) -> String {
        let parts = monthKey.split(separator: "-")
        guard parts.count == 2, let month = Int(parts[1]) else { return monthKey }
        return "\(month)月"
    }

    package static func currentMonthKey(now: Date = Date(), timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.year, .month], from: now)
        return String(format: "%04d-%02d", comps.year ?? 2026, comps.month ?? 1)
    }

    /// 导出干净、零 NaN 的月度账单 Markdown 报告 (R4.3 / R7.2)。
    package static func exportMarkdown(
        month: BillingMonthSummary,
        currency: BillingDisplayCurrency
    ) -> String {
        let fx = month.fxUsdCny > 0 ? month.fxUsdCny : 7.2
        func money(_ cny: Double, decimals: Int = 2) -> String {
            formatMoney(cny: cny, currency: currency, fxUsdCny: fx, decimals: decimals)
        }

        let roiText = month.roiRatio.map { String(format: "%.2f×", $0) } ?? "—"
        let blendedText = month.blendedPer1MCny.map { "\(money($0))/1M" } ?? "—"
        let apiPer1MText = month.apiPer1MCny.map { "\(money($0))/1M" } ?? "—"
        let hitRateText = month.cacheHitRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—"
        let dailyText = month.dailySpendCny.map { money($0) } ?? "—"
        let statusNote = month.isCurrentMonth
            ? "当月进行中（第 \(month.daysElapsed)/\(month.totalDays) 天，预计月底 \(money(month.projectedMonthCny))）"
            : "已结账（共 \(month.totalDays) 天）"

        var lines: [String] = [
            "# Bruce AI 月度账单 · \(monthTitle(month.month))",
            "",
            "> 统计状态：\(statusNote) ｜ 展示币种：\(currency.rawValue)（参考汇率 1 USD = ¥\(String(format: "%.2f", fx))）",
            "",
            "## 账单总览",
            "",
            "| 指标 | 数值 |",
            "|---|---|",
            "| 实付总支出 | **\(money(month.totalActualCny))** |",
            "| 等价 API 价值 | \(money(month.equivApiCny))（\(formatTokens(month.totalTokens)) Tokens） |",
            "| 净省金额 | +\(money(month.netSavedCny)) |",
            "| 综合回本 | \(roiText) |",
            "| 百万 Token 实付 | \(blendedText)（API 均价 \(apiPer1MText)） |",
            "| 缓存省费 | \(money(month.cacheSavingsCny))（命中率 \(hitRateText)） |",
            "| 日均花费 | \(dailyText) |",
            "",
            "## 服务支出明细",
            "",
        ]

        if month.entries.isEmpty {
            lines.append("当月暂无计费服务记录。")
        } else {
            lines.append("| 服务 | 档位 / 类型 | 实付 | 占比 | 等价 API | 回本 |")
            lines.append("|---|---|---:|---:|---:|---:|")
            for entry in month.entries {
                let kindLabel: String
                if entry.isBalanceKind {
                    kindLabel = "按量余额"
                } else {
                    let countSuffix = entry.accountCount > 1 ? " ×\(entry.accountCount)" : ""
                    kindLabel = (entry.tierName ?? "订阅") + countSuffix
                }
                let entryRoi = entry.roiRatio.map { String(format: "%.2f×", $0) } ?? "—"
                let share = String(format: "%.1f%%", entry.sharePercent)
                lines.append(
                    "| \(entry.displayName) | \(kindLabel) | \(money(entry.actualCny)) | \(share) | \(money(entry.equivApiCny)) | \(entryRoi) |"
                )
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}
