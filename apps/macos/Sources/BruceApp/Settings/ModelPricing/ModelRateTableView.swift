import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - Tab 3: 模型单价（纯只读 GitHub 同步表，T59, design/18 R5.1 / R7.4）

private enum ModelRateFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case hasUsage = "有用量"
    case tiered = "分档"

    var id: String { rawValue }
}

/// 极简只读模型基准单价表：
/// 彻底移除手动编辑列、校准弹窗与底部 onboarding-v1.json 预览；
/// 全高铺满并支持点击行原地展开说明与峰谷/长上下文/缓存倍率详情。
struct ModelRateTableView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var pricingSync: PricingCatalogSyncService
    @EnvironmentObject private var billingStore: MonthlyBillingStore
    @Environment(\.motionSuppressed) private var motionSuppressed

    @State private var searchText = ""
    @State private var filter: ModelRateFilter = .all
    @State private var expandedModelName: String?

    private struct UsageInfo {
        let totalTokens: Int
        let costUsd: Double?
    }

    private var allModels: [BuiltinModelPricing] {
        BuiltinModelPricingCatalog.allModels
    }

    private var usageMap: [String: UsageInfo] {
        guard let artifact = model.decodedAgentUsageArtifact() else { return [:] }
        var result: [String: UsageInfo] = [:]
        for agent in artifact.agents {
            if let todayModels = agent.todayModels {
                for item in todayModels {
                    let key = normalizeKey(item.model)
                    let prev = result[key]
                    let tokens = (prev?.totalTokens ?? 0) + item.total
                    let cost = (prev?.costUsd ?? 0) + (item.costUsd ?? 0)
                    result[key] = UsageInfo(totalTokens: tokens, costUsd: cost > 0 ? cost : nil)
                }
            } else if let models = agent.models {
                for (name, total) in models {
                    let key = normalizeKey(name)
                    let prev = result[key]
                    result[key] = UsageInfo(totalTokens: (prev?.totalTokens ?? 0) + total, costUsd: prev?.costUsd)
                }
            }
        }
        return result
    }

    private var filteredModels: [BuiltinModelPricing] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let usage = usageMap
        return allModels.filter { item in
            if !q.isEmpty {
                let hit = item.modelName.lowercased().contains(q)
                    || item.displayName.lowercased().contains(q)
                    || item.vendor.lowercased().contains(q)
                if !hit { return false }
            }
            switch filter {
            case .all:
                return true
            case .hasUsage:
                return (usage[normalizeKey(item.modelName)]?.totalTokens ?? 0) > 0
            case .tiered:
                return isTieredPricing(item)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar
            tableCard
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 搜索与 3 筛选胶囊

    private var toolbar: some View {
        let usage = usageMap
        let usedCount = allModels.filter { (usage[normalizeKey($0.modelName)]?.totalTokens ?? 0) > 0 }.count
        let tieredCount = allModels.filter(isTieredPricing).count

        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsDemoTokens.text3)
                TextField("搜索模型或厂商...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(SettingsDemoTokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )
            .frame(maxWidth: 260)

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                filterPill(.all, count: allModels.count)
                filterPill(.hasUsage, count: usedCount)
                filterPill(.tiered, count: tieredCount)
            }
        }
    }

    private func filterPill(_ item: ModelRateFilter, count: Int) -> some View {
        let selected = filter == item
        return Button {
            withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.15)) {
                filter = item
            }
        } label: {
            Text("\(item.rawValue) (\(count))")
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? SettingsDemoTokens.accent : SettingsDemoTokens.text2)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    selected ? SettingsDemoTokens.accent.opacity(0.12) : SettingsDemoTokens.surface,
                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(
                            selected ? SettingsDemoTokens.accent.opacity(0.35) : SettingsDemoTokens.separator,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 全高只读单价表

    private var tableCard: some View {
        let usage = usageMap
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("模型").frame(maxWidth: .infinity, alignment: .leading)
                Text("用量").frame(width: 68, alignment: .trailing)
                Text("输入").frame(width: 64, alignment: .trailing)
                Text("输出").frame(width: 64, alignment: .trailing)
                Text("缓存").frame(width: 68, alignment: .trailing)
                Text("分档").frame(width: 84, alignment: .leading)
                Text("等价").frame(width: 78, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(SettingsDemoTokens.text3)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(SettingsDemoTokens.surfaceSoft)
            .overlay(alignment: .bottom) {
                SettingsDemoTokens.separator.frame(height: 1)
            }

            if filteredModels.isEmpty {
                Text("没有匹配的模型单价记录")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsDemoTokens.text3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredModels.enumerated()), id: \.element.modelName) { idx, item in
                            modelRow(item: item, usage: usage[normalizeKey(item.modelName)], divided: idx > 0)
                        }
                    }
                }
            }
        }
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private func modelRow(item: BuiltinModelPricing, usage: UsageInfo?, divided: Bool) -> some View {
        let isExpanded = expandedModelName == item.modelName
        let tierBadge = tierLabel(for: item)
        let tokens = usage?.totalTokens ?? 0
        let equivCny = (usage?.costUsd ?? 0) * billingStore.fxUsdCny

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.modelName)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                    Text(item.vendor)
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsDemoTokens.text3)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(tokens > 0 ? BillingPresentationPolicy.formatTokens(UInt64(tokens)) : "—")
                    .font(.system(size: 11.5, weight: tokens > 0 ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(tokens > 0 ? SettingsDemoTokens.ok : SettingsDemoTokens.text3)
                    .frame(width: 68, alignment: .trailing)

                Text(String(format: "$%.2f", item.inputPricePerMillion))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .frame(width: 64, alignment: .trailing)

                Text(String(format: "$%.2f", item.outputPricePerMillion))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .frame(width: 64, alignment: .trailing)

                Text(item.cacheReadPricePerMillion.map { String(format: "$%.3f", $0) } ?? "—")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .frame(width: 68, alignment: .trailing)

                Text(tierBadge ?? "—")
                    .font(.system(size: 10.5))
                    .foregroundStyle(tierBadge != nil ? SettingsDemoTokens.accent : SettingsDemoTokens.text3)
                    .lineLimit(1)
                    .frame(width: 84, alignment: .leading)

                Text(equivCny > 0 ? BillingPresentationPolicy.formatMoney(cny: equivCny, currency: billingStore.displayCurrency, fxUsdCny: billingStore.fxUsdCny, decimals: 2) : "—")
                    .font(.system(size: 11.5, weight: equivCny > 0 ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(equivCny > 0 ? SettingsDemoTokens.text : SettingsDemoTokens.text3)
                    .frame(width: 78, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(motionSuppressed ? nil : .easeInOut(duration: 0.16)) {
                    expandedModelName = isExpanded ? nil : item.modelName
                }
            }

            if isExpanded {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .fontWeight(.semibold)
                        .foregroundStyle(SettingsDemoTokens.text)
                    if !item.defaultNote.isEmpty {
                        Text("·")
                            .foregroundStyle(SettingsDemoTokens.text3)
                        Text(item.defaultNote)
                            .foregroundStyle(SettingsDemoTokens.text2)
                    }
                    Spacer()
                }
                .font(.system(size: 11))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(SettingsDemoTokens.surfaceSoft)
                .overlay(alignment: .top) {
                    SettingsDemoTokens.separator.frame(height: 1)
                }
            }
        }
        .overlay(alignment: .top) {
            if divided {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
    }

    // MARK: - 底栏

    private var footerBar: some View {
        HStack {
            HStack(spacing: 10) {
                Text("GitHub · \(pricingSync.currentUpdatedAt)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text3)
                Button(pricingSync.stage == .syncing ? "同步中…" : "同步") {
                    pricingSync.syncNow()
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.accent)
                .buttonStyle(.plain)
                .disabled(pricingSync.stage == .syncing)
            }
            Spacer()
            Text("USD / 1M Tokens")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text3)
        }
    }

    // MARK: - Helpers

    private func isTieredPricing(_ item: BuiltinModelPricing) -> Bool {
        tierLabel(for: item) != nil
    }

    private func tierLabel(for item: BuiltinModelPricing) -> String? {
        let note = item.defaultNote
        if note.contains("峰谷") || note.contains("闲时") || note.contains("高峰") {
            return "峰谷分档"
        }
        if note.contains("长上下文") || note.contains(">200") || note.contains(">256") || note.contains("256K") {
            return "长上下文"
        }
        if note.contains("缓存写") || note.contains("1.25×") || note.contains("2×") {
            return "缓存写倍率"
        }
        return nil
    }

    private func normalizeKey(_ s: String) -> String {
        var str = s.lowercased()
        if let idx = str.firstIndex(of: "[") { str = String(str[..<idx]) }
        if let idx = str.lastIndex(of: "/") { str = String(str[str.index(after: idx)...]) }
        return str.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
