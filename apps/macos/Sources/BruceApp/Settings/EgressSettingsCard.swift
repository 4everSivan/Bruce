import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - C288 出口校验右侧工作区（内嵌至「订阅服务」左右分栏）

/// 出口校验配置工作区:
/// - 1:1 复用仪表盘柔化圆形国旗 (`EgressCircularFlagView`) 与异常 `!` 角标;
/// - 去除冗余标题说明、底部长脚注、重复 `💡 7897` 与「受保护服务」标签;
/// - 通道卡片内受保护服务只展示 24pt 纯品牌图标 (悬停右上角现移除 `×`) + 虚线 `＋`;
/// - 22pt 紧凑 PORT 输入框与无框 24pt 探测/删除图标视觉对齐;
/// - 解散通道弹确认层，明确告知不删除订阅凭据。
struct EgressWorkspaceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var coordinator: OnboardingCoordinator
    let providers: [SubscriptionProviderID]

    @State private var showsCreateModal = false
    @State private var dissolveConfirmCountry: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            headerBar

            if coordinator.egressGroups.groups.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(coordinator.egressGroups.groups, id: \.country) { group in
                            EgressChannelCardView(
                                coordinator: coordinator,
                                group: group,
                                allConfiguredProviders: providers,
                                onRequestDissolve: {
                                    dissolveConfirmCountry = group.country
                                }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $showsCreateModal) {
            CreateChannelSheet(
                coordinator: coordinator,
                allConfiguredProviders: providers,
                isPresented: $showsCreateModal
            )
        }
        .confirmationDialog(
            dissolveDialogTitle,
            isPresented: Binding(
                get: { dissolveConfirmCountry != nil },
                set: { if !$0 { dissolveConfirmCountry = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("解散通道", role: .destructive) {
                guard let country = dissolveConfirmCountry else { return }
                let name = localizedCountryName(country)
                coordinator.updateEgressGroups { try $0.removeCountry(country) }
                dissolveConfirmCountry = nil
                model.postSettingsToast("已解散 \(name) (\(country)) 通道", tone: .ok)
            }
            Button("取消", role: .cancel) {
                dissolveConfirmCountry = nil
            }
        } message: {
            Text("该通道下受保护的服务将恢复自由直连，不会删除任何订阅账号凭据。")
        }
    }

    private var dissolveDialogTitle: String {
        guard let country = dissolveConfirmCountry else { return "解散出口通道？" }
        return "解散 \(localizedCountryName(country)) (\(country)) 出口通道？"
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(SettingsDemoTokens.accent.opacity(0.14))
                    .frame(width: 28, height: 28)
                Image(systemName: "shield")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.accent)
            }
            .accessibilityHidden(true)

            Text("出口校验")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)

            Spacer()

            Button("＋ 新建通道") {
                showsCreateModal = true
            }
            .fluentButton(.primary)
            .help("创建新的国家出口代理通道")
        }
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) {
            SettingsDemoTokens.separator.frame(height: 1)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(SettingsDemoTokens.window)
                    .frame(width: 44, height: 44)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                SettingsDemoTokens.borderStrong,
                                style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                            )
                    )
                Image(systemName: "shield")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            .accessibilityHidden(true)

            Text("暂无出口通道")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)

            Button("＋ 新建通道") {
                showsCreateModal = true
            }
            .fluentButton(.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 兼容旧引用名的薄包装 (如有外部预览直接引用).
struct EgressSettingsCard: View {
    @ObservedObject var coordinator: OnboardingCoordinator
    let providers: [SubscriptionProviderID]

    var body: some View {
        EgressWorkspaceView(coordinator: coordinator, providers: providers)
    }
}

// MARK: - 常用国家目录 (与看板矢量国旗目录一致)

private struct QuickCountryItem: Identifiable {
    let code: String
    let name: String

    var id: String { code }
}

private let popularCountries: [QuickCountryItem] = [
    QuickCountryItem(code: "US", name: "美国"),
    QuickCountryItem(code: "JP", name: "日本"),
    QuickCountryItem(code: "SG", name: "新加坡"),
    QuickCountryItem(code: "GB", name: "英国"),
    QuickCountryItem(code: "DE", name: "德国"),
    QuickCountryItem(code: "KR", name: "韩国"),
]

private func localizedCountryName(_ code: String) -> String {
    if let item = popularCountries.first(where: { $0.code == code.uppercased() }) {
        return item.name
    }
    return Locale.current.localizedString(forRegionCode: code) ?? code
}

// MARK: - 新建出口通道弹窗 (1:1 圆标国旗 + 去冗余编号与说明)

private struct CreateChannelSheet: View {
    @ObservedObject var coordinator: OnboardingCoordinator
    let allConfiguredProviders: [SubscriptionProviderID]
    @Binding var isPresented: Bool

    @State private var selectedCountry: String = "JP"
    @State private var customCountry: String = ""
    @State private var portText: String = "7897"
    @State private var selectedProviders: Set<SubscriptionProviderID> = []
    @State private var errorMessage: String?

    private var effectiveCountry: String {
        let custom = customCountry.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return custom.isEmpty ? selectedCountry : custom
    }

    private var canCreate: Bool {
        let code = effectiveCountry
        let exists = coordinator.egressGroups.groups.contains { $0.country == code }
        guard EgressCountryGroups.isValidCountryCode(code), !exists else { return false }
        guard let port = UInt16(portText), port > 0 else { return false }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "shield")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.accent)
                Text("新建出口通道")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                FluentGhostIconButton(
                    systemName: "xmark",
                    iconSize: 11,
                    helpText: "关闭"
                ) {
                    isPresented = false
                }
            }

            countrySection
            portSection
            if !allConfiguredProviders.isEmpty {
                servicesSection
            }

            if let error = errorMessage {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.danger)
            }

            HStack {
                Spacer()
                Button("取消") {
                    isPresented = false
                }
                .fluentButton(.plain)
                .keyboardShortcut(.cancelAction)

                Button("创建") {
                    commitCreateChannel()
                }
                .fluentButton(.primary)
                .disabled(!canCreate)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            initDefaults()
        }
    }

    private var countrySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("出口国家")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2)
                Spacer()
                TextField("ISO 码", text: $customCountry)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 76)
                    .onChange(of: customCountry) { _, val in
                        let filtered = String(
                            val.uppercased().filter { $0.isASCII && $0.isLetter }.prefix(2)
                        )
                        if filtered != val { customCountry = filtered }
                        errorMessage = nil
                    }
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3),
                spacing: 7
            ) {
                ForEach(popularCountries) { item in
                    let isSelected = customCountry.isEmpty && selectedCountry == item.code
                    let alreadyExists = coordinator.egressGroups.groups.contains { $0.country == item.code }

                    Button {
                        customCountry = ""
                        selectedCountry = item.code
                        errorMessage = nil
                    } label: {
                        HStack(spacing: 8) {
                            EgressCircularFlagView(countryCode: item.code, diameter: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(SettingsDemoTokens.text)
                                Text(item.code)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(SettingsDemoTokens.text3)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? SettingsDemoTokens.accent.opacity(0.14) : SettingsDemoTokens.window
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isSelected ? SettingsDemoTokens.accent : SettingsDemoTokens.separator,
                                    lineWidth: 1
                                )
                        )
                        .opacity(alreadyExists ? 0.38 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(alreadyExists)
                }
            }
        }
    }

    private var portSection: some View {
        HStack(spacing: 10) {
            Text("代理端口")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text2)

            Spacer()

            CompactPortCapsule(portText: $portText) {}

            Button {
                portText = "7897"
            } label: {
                Text("💡 7897")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.accent)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(SettingsDemoTokens.accent.opacity(0.14))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("填入常用混合端口 7897")
        }
    }

    private var servicesSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("保护服务")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text2)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(allConfiguredProviders, id: \.rawValue) { provider in
                    let isChecked = selectedProviders.contains(provider)
                    Button {
                        if isChecked {
                            selectedProviders.remove(provider)
                        } else {
                            selectedProviders.insert(provider)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: 12))
                                .foregroundStyle(isChecked ? SettingsDemoTokens.accent : SettingsDemoTokens.text3)
                            ProviderBrandBadge(providerID: provider.rawValue, name: provider.displayName, size: 17)
                            Text(provider.displayName)
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsDemoTokens.text)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            isChecked ? SettingsDemoTokens.accent.opacity(0.12) : SettingsDemoTokens.window
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isChecked ? SettingsDemoTokens.accent : SettingsDemoTokens.separator,
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func initDefaults() {
        if let firstAvail = popularCountries.first(where: { item in
            !coordinator.egressGroups.groups.contains { $0.country == item.code }
        }) {
            selectedCountry = firstAvail.code
        }
        selectedProviders = []
        customCountry = ""
        portText = "7897"
        errorMessage = nil
    }

    private func commitCreateChannel() {
        let trimmed = effectiveCountry
        guard EgressCountryGroups.isValidCountryCode(trimmed) else {
            errorMessage = "请输入 2 位 ISO 国家代码"
            return
        }
        if coordinator.egressGroups.groups.contains(where: { $0.country == trimmed }) {
            errorMessage = "该国家通道已存在"
            return
        }
        guard let port = UInt16(portText), port > 0 else {
            errorMessage = "请输入有效端口号 (1–65535)"
            return
        }

        coordinator.updateEgressGroups { try $0.addCountry(trimmed) }
        coordinator.updateEgressGroups { try $0.setProxyPort(port, for: trimmed) }
        for provider in selectedProviders {
            coordinator.updateEgressGroups { try $0.assign(provider, to: trimmed) }
        }
        isPresented = false
    }
}

// MARK: - 出口通道卡片 (24pt 圆标国旗 + 22pt PORT + 无框图标 + 纯图标服务簇)

private struct EgressChannelCardView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var coordinator: OnboardingCoordinator
    let group: EgressCountryGroup
    let allConfiguredProviders: [SubscriptionProviderID]
    let onRequestDissolve: () -> Void

    @State private var portText: String = ""
    @State private var routeResult: String?
    @State private var testing: Bool = false
    @State private var showsAddServicePopover = false

    private var countryName: String {
        localizedCountryName(group.country)
    }

    private var unassignedProviders: [SubscriptionProviderID] {
        allConfiguredProviders.filter { provider in
            !coordinator.egressGroups.groups.contains { $0.providers.contains(provider) }
        }
    }

    private var statusPresentation: EgressChannelStatusPresentation {
        SubscriptionSettingsPolicy.channelStatus(
            testing: testing,
            routeResult: routeResult,
            persistedResult: group.lastTestResult,
            port: group.proxyPort
        )
    }

    private var dotLevel: FluentStatusDot.Level {
        switch statusPresentation.level {
        case .ok: return .ok
        case .warn: return .warn
        case .danger: return .danger
        case .off: return .off
        }
    }

    private var statusTextColor: Color {
        switch statusPresentation.level {
        case .ok: return SettingsDemoTokens.ok
        case .warn: return SettingsDemoTokens.warn
        case .danger: return SettingsDemoTokens.danger
        case .off: return SettingsDemoTokens.text3
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                EgressCircularFlagWithStatusView(
                    countryCode: group.country,
                    diameter: 24,
                    hasIssue: statusPresentation.isFailed
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(countryName) (\(group.country))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                    HStack(spacing: 5) {
                        FluentStatusDot(level: dotLevel)
                        Text(statusPresentation.text)
                            .font(.system(size: 11))
                            .foregroundStyle(statusTextColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .help(statusPresentation.text)
                }

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    CompactPortCapsule(portText: $portText) {
                        commitPort()
                    }

                    Rectangle()
                        .fill(SettingsDemoTokens.separator)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 3)

                    probeButton

                    FluentGhostIconButton(
                        systemName: "trash",
                        iconSize: 14,
                        isDestructive: true,
                        helpText: "解散此通道（不删除订阅凭据）",
                        accessibilityLabelText: "解散 \(countryName) 通道",
                        action: onRequestDissolve
                    )
                }
            }

            // 底部直接呈现 24pt 纯品牌图标簇 + 虚线「＋」按钮 (无「受保护服务」冗余标签)
            if !group.providers.isEmpty || !unassignedProviders.isEmpty {
                HStack(spacing: 6) {
                    ForEach(group.providers, id: \.rawValue) { provider in
                        ProtectedServiceIconBadge(provider: provider) {
                            coordinator.updateEgressGroups { $0.remove(provider) }
                            model.postSettingsToast("\(provider.displayName) 已移出 \(countryName) 保护", tone: .ok)
                        }
                    }

                    if !unassignedProviders.isEmpty {
                        Button {
                            showsAddServicePopover = true
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(
                                        SettingsDemoTokens.borderStrong,
                                        style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                                    )
                                    .frame(width: 24, height: 24)
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(SettingsDemoTokens.text2)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("添加受保护服务")
                        .accessibilityLabel("向 \(countryName) 通道添加受保护服务")
                        .popover(isPresented: $showsAddServicePopover, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(unassignedProviders, id: \.rawValue) { provider in
                                    Button {
                                        coordinator.updateEgressGroups { try $0.assign(provider, to: group.country) }
                                        showsAddServicePopover = false
                                        model.postSettingsToast("\(provider.displayName) 已加入 \(countryName) 保护", tone: .ok)
                                    } label: {
                                        HStack(spacing: 8) {
                                            ProviderBrandBadge(providerID: provider.rawValue, name: provider.displayName, size: 18)
                                            Text(provider.displayName)
                                                .font(.system(size: 12))
                                                .foregroundStyle(SettingsDemoTokens.text)
                                            Spacer(minLength: 4)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(6)
                            .frame(minWidth: 170)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
                .overlay(alignment: .top) {
                    SettingsDemoTokens.separator.frame(height: 1)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(SettingsDemoTokens.window)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    statusPresentation.isFailed
                        ? SettingsDemoTokens.issueBadge.opacity(0.45)
                        : SettingsDemoTokens.separator,
                    lineWidth: 1
                )
        )
        .onAppear {
            portText = group.proxyPort.map(String.init) ?? ""
            routeResult = group.lastTestResult
        }
        .onChange(of: group.lastTestResult) { _, next in
            if !testing {
                routeResult = next
            }
        }
        .onChange(of: portText) { _, newText in
            let digits = String(newText.filter { $0.isASCII && $0.isNumber }.prefix(5))
            if digits != newText {
                portText = digits
                return
            }
            if let port = UInt16(digits), port > 0 {
                if group.proxyPort != port {
                    routeResult = nil
                    coordinator.updateEgressGroups { try? $0.setProxyPort(port, for: group.country) }
                }
            } else if digits.isEmpty {
                if group.proxyPort != nil {
                    routeResult = nil
                    coordinator.updateEgressGroups { try? $0.setProxyPort(nil, for: group.country) }
                }
            }
        }
    }

    private var probeButton: some View {
        Button {
            runRouteTest()
        } label: {
            Group {
                if testing {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.85)
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(group.proxyPort == nil || testing)
        .opacity((group.proxyPort == nil || testing) ? 0.38 : 1)
        .help("探测出口线路")
        .accessibilityLabel("探测 \(countryName) 出口线路")
    }

    private func commitPort() {
        let digits = portText.filter { $0.isASCII && $0.isNumber }
        if let port = UInt16(digits), port > 0 {
            coordinator.updateEgressGroups { try? $0.setProxyPort(port, for: group.country) }
        } else if digits.isEmpty {
            coordinator.updateEgressGroups { try? $0.setProxyPort(nil, for: group.country) }
        }
    }

    private func runRouteTest() {
        guard let port = group.proxyPort else { return }
        testing = true
        routeResult = nil
        let name = countryName
        let code = group.country
        Task {
            let result = await EgressRouteTester.test(port: port, expected: code)
            if coordinator.egressGroups.groups.first(where: { $0.country == code })?.proxyPort == port {
                routeResult = result
                coordinator.updateEgressGroups { $0.setLastTestResult(result, for: code) }
            }
            testing = false
            let tone: FeedbackToastTone
            if result.hasPrefix("线路探测匹配") {
                tone = .ok
            } else if result.hasPrefix("出口国家不匹配") {
                tone = .danger
            } else {
                tone = .warn
            }
            model.postSettingsToast("\(name) (\(code))：\(result)", tone: tone)
        }
    }
}

// MARK: - 22pt 精简 PORT 输入胶囊

private struct CompactPortCapsule: View {
    @Binding var portText: String
    var onCommit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text("PORT")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text3)
            TextField("7897", text: $portText)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text)
                .frame(width: 38)
                .multilineTextAlignment(.center)
                .onSubmit(onCommit)
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .help("回环代理端口（如 7897）")
    }
}

// MARK: - 24pt 纯品牌图标受保护服务 Badge (悬停右上角现移除 ×)

private struct ProtectedServiceIconBadge: View {
    let provider: SubscriptionProviderID
    let onRemove: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onRemove) {
            ZStack(alignment: .topTrailing) {
                ProviderBrandBadge(
                    providerID: provider.rawValue,
                    name: provider.displayName,
                    size: 24
                )
                if isHovered {
                    ZStack {
                        Circle()
                            .fill(SettingsDemoTokens.danger)
                            .frame(width: 13, height: 13)
                        Image(systemName: "xmark")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                    .overlay(
                        Circle()
                            .strokeBorder(SettingsDemoTokens.window, lineWidth: 1.5)
                    )
                    .offset(x: 4, y: -4)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("\(provider.displayName)（点击移出通道，不删除凭据）")
        .accessibilityLabel("\(provider.displayName) 已受保护，点击移出")
    }
}
