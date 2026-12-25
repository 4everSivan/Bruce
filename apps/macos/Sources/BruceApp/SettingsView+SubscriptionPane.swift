import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension SettingsView {
    // MARK: - 订阅服务面板 (C288: 方案 A3 左右分栏三态单选工作台)

    var subscriptionPane: some View {
        HStack(spacing: 0) {
            subscriptionLeftRail
            Rectangle()
                .fill(SettingsDemoTokens.separator)
                .frame(width: 1)
            subscriptionRightPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsDemoTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .overlay {
            if let confirmation = subscriptionMainConfirmation {
                SubscriptionConfirmationOverlay(
                    request: confirmation,
                    busy: confirmationBusy(confirmation),
                    onCancel: { subscriptionMainConfirmation = nil },
                    onConfirm: { performMainConfirmation(confirmation) }
                )
            }
        }
        .onAppear {
            coordinator.refreshOfficialLocalAvailability()
            reconcileSubscriptionSelection(preferInitial: true)
        }
        .onChange(of: visibleSubscriptionProviders) { _, _ in
            reconcileSubscriptionSelection(preferInitial: false)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Provider 集合与选中态协调

    /// 当前在设置中心向用户展示并允许配置的 Provider 集合（Jev 因官方未开放查额 API 暂作界面屏蔽）.
    var availableSubscriptionProviders: [SubscriptionProviderID] {
        SubscriptionProviderID.allCases.filter { $0 != .jev }
    }

    /// 已在列表中展示的 provider: 按 `subscriptionProviderOrder` 只读对齐仪表盘.
    var visibleSubscriptionProviders: [SubscriptionProviderID] {
        let order = model.subscriptionProviderOrder.filter { $0 != .jev }
        let inOrder = Set(order)
        let isVisible = { (id: SubscriptionProviderID) -> Bool in
            guard id != .jev else { return false }
            return (self.model.subscriptionProviders[id] != nil)
                || self.addedSubscriptionProviders.contains(id)
        }
        let ordered = order.filter(isVisible)
        let unordered = availableSubscriptionProviders.filter {
            !inOrder.contains($0) && isVisible($0)
        }
        return ordered + unordered
    }

    /// 尚未添加的 provider, 供「添加服务」页与左栏 3 微图标叠层预览使用.
    var unconfiguredSubscriptionProviders: [SubscriptionProviderID] {
        availableSubscriptionProviders.filter {
            !visibleSubscriptionProviders.contains($0)
        }
    }

    private func reconcileSubscriptionSelection(preferInitial: Bool) {
        if preferInitial {
            if case .provider(let id) = subscriptionRailSelection,
               visibleSubscriptionProviders.contains(id) {
                return
            }
            if subscriptionRailSelection == .egress || subscriptionRailSelection == .addService {
                return
            }
            subscriptionRailSelection = SubscriptionSettingsPolicy.initialSelection(
                visibleProviders: visibleSubscriptionProviders
            )
            return
        }
        subscriptionRailSelection = SubscriptionSettingsPolicy.reconcileSelection(
            subscriptionRailSelection,
            visibleProviders: visibleSubscriptionProviders
        )
    }

    // MARK: - 左栏 (服务列表 + 居中空态 + 底部「添加服务」/ 分隔线 /「出口校验」)

    private var subscriptionLeftRail: some View {
        VStack(spacing: 0) {
            if visibleSubscriptionProviders.isEmpty {
                railEmptyState
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(visibleSubscriptionProviders, id: \.self) { id in
                            subscriptionRailServiceItem(id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 7)
                }
            }

            // 左栏底部固定入口: 添加服务 + 分隔线 + 出口校验
            VStack(spacing: 2) {
                railAddServiceEntry

                Rectangle()
                    .fill(SettingsDemoTokens.separator)
                    .frame(height: 1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)

                railEgressEntry
            }
            .padding(6)
            .overlay(alignment: .top) {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .background(SettingsDemoTokens.surfaceSoft)
    }

    private var railEmptyState: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(SettingsDemoTokens.window)
                    .frame(width: 32, height: 32)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(
                                SettingsDemoTokens.borderStrong,
                                style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                            )
                    )
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            .opacity(0.85)
            .accessibilityHidden(true)

            Text("暂无服务")
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsDemoTokens.text3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func subscriptionRailServiceItem(_ id: SubscriptionProviderID) -> some View {
        let isSelected = subscriptionRailSelection == .provider(id)
        let accounts = accountItems(for: id)
        let egressState = egressState(for: id)
        let hasWarn = accounts.contains { $0.authorizationState != .connected || $0.storageBlocked }
        let dotLevel: FluentStatusDot.Level = egressState.isFailed
            ? .warn
            : (accounts.isEmpty ? .off : (hasWarn ? .warn : .ok))

        return Button {
            subscriptionRailSelection = .provider(id)
            showsRoutePopover = false
        } label: {
            HStack(spacing: 9) {
                ProviderBrandBadge(providerID: id.rawValue, name: id.displayName, size: 24)
                    .modifier(SettingsProviderCornerBadgeModifier(egressState: egressState, badgeDiameter: 12))
                Text(id.displayName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    if accounts.count > 1 {
                        Text("\(accounts.count)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    FluentStatusDot(level: dotLevel)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? SettingsDemoTokens.railSelected : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSelected ? SettingsDemoTokens.railSelectedBorder : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var railAddServiceEntry: some View {
        let isSelected = subscriptionRailSelection == .addService
        let preview = Array(unconfiguredSubscriptionProviders.prefix(3))
        let cutoutBg = isSelected ? SettingsDemoTokens.railSelected : SettingsDemoTokens.surfaceSoft

        return Button {
            addServiceSearchQuery = ""
            subscriptionRailSelection = .addService
            showsRoutePopover = false
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(SettingsDemoTokens.accent.opacity(0.14))
                        .frame(width: 22, height: 22)
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.accent)
                }
                Text("添加服务")
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !preview.isEmpty {
                    HStack(spacing: -5) {
                        ForEach(preview, id: \.self) { pid in
                            ProviderBrandBadge(providerID: pid.rawValue, name: pid.displayName, size: 16)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(cutoutBg)
                                        .padding(-1.5)
                                )
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? SettingsDemoTokens.railSelected : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSelected ? SettingsDemoTokens.railSelectedBorder : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var railEgressEntry: some View {
        let isSelected = subscriptionRailSelection == .egress
        let groups = coordinator.egressGroups.groups
        let cutoutBg = isSelected ? SettingsDemoTokens.railSelected : SettingsDemoTokens.surfaceSoft

        return Button {
            subscriptionRailSelection = .egress
            showsRoutePopover = false
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(SettingsDemoTokens.accent.opacity(0.14))
                        .frame(width: 22, height: 22)
                    Image(systemName: "shield")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.accent)
                }
                Text("出口校验")
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !groups.isEmpty {
                    HStack(spacing: 4) {
                        HStack(spacing: -4) {
                            ForEach(Array(groups.prefix(3)), id: \.country) { group in
                                let failed = channelIsFailed(group)
                                EgressCircularFlagWithStatusView(
                                    countryCode: group.country,
                                    diameter: 15,
                                    hasIssue: failed
                                )
                                .background(
                                    Circle()
                                        .fill(cutoutBg)
                                        .padding(-1.5)
                                )
                            }
                        }
                        if groups.count > 3 {
                            Text("+\(groups.count - 3)")
                                .font(.system(size: 10))
                                .foregroundStyle(SettingsDemoTokens.text3)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? SettingsDemoTokens.railSelected : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isSelected ? SettingsDemoTokens.railSelectedBorder : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 右侧三态互斥工作区

    private var subscriptionRightPane: some View {
        Group {
            switch subscriptionRailSelection {
            case .egress:
                EgressWorkspaceView(
                    coordinator: coordinator,
                    providers: visibleSubscriptionProviders
                )
            case .addService:
                addServiceWorkspace
            case .provider(let id):
                if visibleSubscriptionProviders.contains(id) {
                    serviceDetailWorkspace(id)
                } else if let first = visibleSubscriptionProviders.first {
                    serviceDetailWorkspace(first)
                } else {
                    emptyWorkspaceState
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 右侧 1: 空态工作区

    private var emptyWorkspaceState: some View {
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
                Image(systemName: "creditcard")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            .accessibilityHidden(true)

            Text("暂无订阅服务")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)

            Button("＋ 添加服务") {
                addServiceSearchQuery = ""
                subscriptionRailSelection = .addService
            }
            .fluentButton(.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 右侧 2:「添加服务」3 列搜索网格

    private var addServiceWorkspace: some View {
        let unconfigured = unconfiguredSubscriptionProviders
        let q = addServiceSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = unconfigured.filter { id in
            guard !q.isEmpty else { return true }
            return id.displayName.lowercased().contains(q) || id.rawValue.lowercased().contains(q)
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(SettingsDemoTokens.accent.opacity(0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.accent)
                }
                Text("添加服务")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                if !unconfigured.isEmpty {
                    TextField("搜索服务…", text: $addServiceSearchQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .frame(width: 176)
                }
            }
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) {
                SettingsDemoTokens.separator.frame(height: 1)
            }

            if unconfigured.isEmpty {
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
                        Image(systemName: "checkmark.seal")
                            .font(.system(size: 18))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    Text("全部服务已添加")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                VStack {
                    Text("无匹配服务")
                        .font(.system(size: 13))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                        spacing: 8
                    ) {
                        ForEach(filtered, id: \.self) { id in
                            AddServiceGridCard(provider: id) {
                                coordinator.addSubscriptionProvider(id)
                                addedSubscriptionProviders.insert(id)
                                addServiceSearchQuery = ""
                                subscriptionRailSelection = .provider(id)
                                model.postSettingsToast("已添加 \(id.displayName)", tone: .ok)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 右侧 3: 服务详情 (顶栏 + 单行出口失败警示 + 账号列表/空态)

    private func serviceDetailWorkspace(_ id: SubscriptionProviderID) -> some View {
        let accounts = accountItems(for: id)
        let hasAccounts = !accounts.isEmpty
        let busy = model.busySubscriptionProviders.contains(id)
        let egress = egressState(for: id)

        return VStack(alignment: .leading, spacing: 13) {
            // 顶栏: 左纯净图标+名称; 右 [校验] [删除] | [出口路线胶囊] [开关]
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    ProviderBrandBadge(providerID: id.rawValue, name: id.displayName, size: 28)
                        .accessibilityHidden(true)
                    Text(id.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    if hasAccounts {
                        if busy {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.85)
                                .frame(width: 24, height: 24)
                        } else {
                            FluentGhostIconButton(
                                systemName: "checkmark.seal",
                                iconSize: 14,
                                helpText: "校验凭据",
                                accessibilityLabelText: "校验 \(id.displayName) 凭据"
                            ) {
                                coordinator.verifyProviderCredentials(id)
                            }
                        }
                    }

                    FluentGhostIconButton(
                        systemName: "trash",
                        iconSize: 14,
                        isDestructive: true,
                        isDisabled: busy,
                        helpText: "移除服务",
                        accessibilityLabelText: "移除 \(id.displayName) 服务"
                    ) {
                        subscriptionMainConfirmation = .removeService(id)
                    }

                    Rectangle()
                        .fill(SettingsDemoTokens.separator)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 4)

                    HStack(spacing: 8) {
                        serviceRouteCapsule(for: id, egressState: egress)
                        subscriptionEnabledToggle(id)
                    }
                }
            }
            .padding(.bottom, 12)
            .optimisticRowFeedback(
                failure: subscriptionToggleFailures[id],
                onRetry: {
                    let target = subscriptionToggleRetryTargets[id]
                        ?? !(model.subscriptionProviders[id]?.enabled ?? false)
                    performOptimisticSubscriptionToggle(id, enabled: target)
                },
                onDismiss: {
                    subscriptionToggleFailures.removeValue(forKey: id)
                    subscriptionToggleRetryTargets.removeValue(forKey: id)
                }
            )
            .overlay(alignment: .bottom) {
                SettingsDemoTokens.separator.frame(height: 1)
            }

            // 单行出口校验失败警示条 (仅受保护服务校验失败/阻断时展示)
            if case let .failed(_, title, detail) = egress {
                serviceEgressIssueBar(title: title, detail: detail)
            }

            SubscriptionInlineErrorView(provider: id)

            // 账号列表或空态
            if hasAccounts {
                HStack {
                    Text("账号")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    Button("＋ 添加账号") {
                        openAddAccountSheet(for: id)
                    }
                    .fluentButton(.plain)
                    .disabled(busy)
                }

                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(accounts) { account in
                            accountRowCard(
                                provider: id,
                                account: account,
                                totalCount: accounts.count,
                                busy: busy
                            )
                        }
                    }
                }
            } else {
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
                        Image(systemName: "key")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    .accessibilityHidden(true)

                    Text("尚未配置账号")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)

                    Button("＋ 添加账号") {
                        openAddAccountSheet(for: id)
                    }
                    .fluentButton(.primary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 顶栏 A3-a 出口路线胶囊 + 轻量弹层菜单

    private func serviceRouteCapsule(
        for id: SubscriptionProviderID,
        egressState: SubscriptionServiceEgressState
    ) -> some View {
        let boundCode = egressState.countryCode
        let tooltip: String
        switch egressState {
        case .direct:
            tooltip = "当前：直连 — 点击切换查额出口"
        case let .protectedOK(code, tip):
            tooltip = "当前出口：\(code) · \(tip) — 点击切换"
        case let .failed(code, title, detail):
            tooltip = "当前出口：\(code) · \(title) · \(detail) — 点击切换"
        }

        return Button {
            showsRoutePopover.toggle()
        } label: {
            HStack(spacing: 4) {
                if let code = boundCode {
                    // 顶栏胶囊已选国家时仅展示纯净 14pt 圆形国旗 + ▾（不显示国家文字、不叠感叹号）
                    EgressCircularFlagView(countryCode: code, diameter: 14)
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Text("直连")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2.opacity(0.75))
            }
            .padding(.leading, boundCode != nil ? 4 : 6)
            .padding(.trailing, 6)
            .frame(height: 22)
            .background(SettingsDemoTokens.window)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    egressState.isFailed
                        ? SettingsDemoTokens.issueBadge.opacity(0.55)
                        : (boundCode != nil ? SettingsDemoTokens.borderStrong : SettingsDemoTokens.separator),
                    lineWidth: 1
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .accessibilityLabel(boundCode.map { "\(id.displayName) 出口国家 \($0)" } ?? "\(id.displayName) 直连")
        .popover(isPresented: $showsRoutePopover, arrowEdge: .bottom) {
            routeMenuPopover(for: id, boundCode: boundCode)
        }
    }

    private func routeMenuPopover(
        for id: SubscriptionProviderID,
        boundCode: String?
    ) -> some View {
        let groups = coordinator.egressGroups.groups
        return VStack(alignment: .leading, spacing: 2) {
            routeMenuRow(
                isSelected: boundCode == nil,
                action: {
                    coordinator.updateEgressGroups { $0.remove(id) }
                    showsRoutePopover = false
                    model.postSettingsToast("\(id.displayName) 已切换为直连", tone: .ok)
                }
            ) {
                Image(systemName: "globe")
                    .font(.system(size: 12.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .frame(width: 15)
                Text("直连")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsDemoTokens.text)
            }

            SettingsDemoTokens.separator.frame(height: 1).padding(.vertical, 3)

            if groups.isEmpty {
                Text("暂无出口通道")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsDemoTokens.text3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else {
                ForEach(groups, id: \.country) { group in
                    let isSel = boundCode == group.country.uppercased()
                    let failed = channelIsFailed(group)
                    let name = Locale.current.localizedString(forRegionCode: group.country) ?? group.country
                    routeMenuRow(
                        isSelected: isSel,
                        action: {
                            coordinator.updateEgressGroups { try $0.assign(id, to: group.country) }
                            showsRoutePopover = false
                            model.postSettingsToast("\(id.displayName) 已切换至 \(name) (\(group.country))", tone: .ok)
                        }
                    ) {
                        EgressCircularFlagWithStatusView(
                            countryCode: group.country,
                            diameter: 15,
                            hasIssue: failed
                        )
                        Text("\(name) (\(group.country))")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsDemoTokens.text)
                        Spacer(minLength: 8)
                        if failed {
                            Text("校验失败")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(SettingsDemoTokens.issueBadge)
                        }
                    }
                }
            }

            SettingsDemoTokens.separator.frame(height: 1).padding(.vertical, 3)

            Button {
                showsRoutePopover = false
                subscriptionRailSelection = .egress
            } label: {
                HStack {
                    Text("出口校验")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.accent)
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.accent)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(6)
        .frame(minWidth: 210)
    }

    private func routeMenuRow<Label: View>(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(isSelected ? "✓" : "")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(SettingsDemoTokens.accent)
                    .frame(width: 13)
                label()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isSelected ? SettingsDemoTokens.accent.opacity(0.14) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 单行出口校验失败警示条

    private func serviceEgressIssueBar(title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                SettingsIssueBadgeCircle(diameter: 14)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.issueBadge)
                    .fixedSize()
                Rectangle()
                    .fill(SettingsDemoTokens.separator)
                    .frame(width: 1, height: 11)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("排查 →") {
                subscriptionRailSelection = .egress
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(SettingsDemoTokens.accent)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(SettingsDemoTokens.issueBadge.opacity(0.11))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(SettingsDemoTokens.issueBadge.opacity(0.34), lineWidth: 1)
        )
        .help("\(title) · \(detail)")
    }

    // MARK: 账号卡片 (含账号级套餐标签 + 纯文字额度描述)

    private func accountRowCard(
        provider: SubscriptionProviderID,
        account: ProviderConfigAccountItem,
        totalCount: Int,
        busy: Bool
    ) -> some View {
        let shortName = SubscriptionSettingsPolicy.compactAccountName(
            from: account.displayName,
            provider: provider
        )
        let plan = model.subscriptionPlan(
            for: provider,
            accountDisplayName: account.displayName,
            totalAccountCount: totalCount
        )
        let digest = account.authorizationState == .connected
            ? model.subscriptionQuotaDigest(
                for: provider,
                accountDisplayName: account.displayName,
                totalAccountCount: totalCount
            )
            : nil
        let healthy = account.authorizationState == .connected && !account.storageBlocked
        let statusText = accountStatusNote(provider: provider, account: account)

        return HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(SettingsDemoTokens.surfaceHover)
                    .frame(width: 24, height: 24)
                Image(systemName: "person")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(shortName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                    if let plan, !plan.isEmpty {
                        SubscriptionPlanTag(text: plan)
                    }
                }

                HStack(spacing: 6) {
                    FluentStatusDot(level: healthy ? .ok : .warn)
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundStyle(healthy ? SettingsDemoTokens.ok : SettingsDemoTokens.warn)
                        .fixedSize()

                    if let digest, !digest.isEmpty {
                        Rectangle()
                            .fill(SettingsDemoTokens.separator)
                            .frame(width: 1, height: 10)
                        accountQuotaInlineView(digest)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 3) {
                if account.needsReauthorization {
                    if provider == .codex {
                        Button("重新授权") {
                            coordinator.loginCodexNewAccount()
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    } else if provider == .grokBot {
                        Button("重新授权") {
                            coordinator.loginGrokBotNewAccount()
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    }
                }

                FluentGhostIconButton(
                    systemName: "pencil",
                    iconSize: 13,
                    isDisabled: busy,
                    helpText: "查看与编辑账号配置",
                    accessibilityLabelText: "配置账号 \(shortName)"
                ) {
                    if account.isVirtualLocalCLI {
                        openAddAccountSheet(for: provider)
                    } else {
                        accountSheetMode = .editAccount(
                            provider: provider,
                            accountID: account.accountID,
                            displayName: account.displayName
                        )
                    }
                }

                if !account.isVirtualLocalCLI {
                    FluentGhostIconButton(
                        systemName: "trash",
                        iconSize: 13,
                        isDestructive: true,
                        isDisabled: busy,
                        helpText: "移除账号",
                        accessibilityLabelText: "移除账号 \(shortName)"
                    ) {
                        subscriptionMainConfirmation = .removeAccount(
                            provider: provider,
                            accountID: account.accountID,
                            displayName: shortName
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(SettingsDemoTokens.window)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func accountQuotaInlineView(_ digest: AccountQuotaDigest) -> some View {
        HStack(spacing: 5) {
            if let balanceText = digest.balanceText {
                HStack(spacing: 3) {
                    Text("余额")
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Text(balanceText)
                        .fontWeight(.medium)
                        .foregroundStyle(SettingsDemoTokens.text)
                }
            } else {
                ForEach(Array(digest.windows.enumerated()), id: \.offset) { index, window in
                    if index > 0 {
                        Text("·")
                            .foregroundStyle(SettingsDemoTokens.text3)
                    }
                    HStack(spacing: 2) {
                        Text("\(window.label) 已用")
                            .foregroundStyle(SettingsDemoTokens.text2)
                        Text("\(window.usedPercent)%")
                            .fontWeight(.medium)
                            .foregroundStyle(quotaValueColor(window.level))
                    }
                }
                if digest.isStaleSnapshot {
                    Text("快照")
                        .font(.system(size: 10.5))
                        .foregroundStyle(SettingsDemoTokens.text3)
                }
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .lineLimit(1)
        .truncationMode(.tail)
        .help(digest.tooltip)
    }

    private func quotaValueColor(_ level: AccountQuotaWindowDigest.Level) -> Color {
        switch level {
        case .normal: return SettingsDemoTokens.text
        case .warning: return SettingsDemoTokens.warn
        case .critical: return SettingsDemoTokens.danger
        }
    }

    private func accountStatusNote(
        provider: SubscriptionProviderID,
        account: ProviderConfigAccountItem
    ) -> String {
        switch account.authorizationState {
        case .connected:
            if account.storageBlocked {
                return "存储异常"
            }
            if provider == .zhipu {
                let preview = coordinator.accountCredentialPreview(for: .zhipu, accountID: account.accountID)
                if let isCN = preview.zhipuSiteIsCN {
                    return isCN ? "国内站" : "国外站"
                }
            }
            return "已连接"
        case .needsReauthorization:
            return "需重新授权"
        case .revoked:
            return "已撤销"
        }
    }

    // MARK: - 账号与出口数据汇总 Helper

    func accountItems(for id: SubscriptionProviderID) -> [ProviderConfigAccountItem] {
        if id == .codex {
            return model.codexAccountStatuses.map { status in
                let state: ProviderAccountAuthorizationState
                switch status.authorizationState {
                case .connected: state = .connected
                case .needsReauthorization: state = .needsReauthorization
                case .revoked: state = .revoked
                }
                return ProviderConfigAccountItem(
                    accountID: status.accountID,
                    displayName: status.displayName,
                    authorizationState: state,
                    storageBlocked: status.storageBlocked
                )
            }
        }
        let stored = (model.providerAccountSummaries[id] ?? []).map { summary in
            ProviderConfigAccountItem(
                accountID: summary.accountID,
                displayName: summary.displayName,
                authorizationState: summary.authorizationState,
                storageBlocked: false
            )
        }
        if !stored.isEmpty {
            return stored
        }
        // Claude / Grok 零配置本机 CLI 自动跟随时, 在主视图呈现一条只读跟随账号行而非误导性空态.
        let localReady = (id == .claude && model.claudeLocalAvailable)
            || (id == .grok && model.grokLocalAvailable)
        if localReady && (model.subscriptionCredentialConfigured[id] ?? false) {
            let needsRelogin = model.subscriptionProviders[id]?.verificationStatus == .needsRelogin
            return [
                ProviderConfigAccountItem(
                    accountID: "local-cli-auto",
                    displayName: "本机 CLI",
                    authorizationState: needsRelogin ? .needsReauthorization : .connected,
                    storageBlocked: false,
                    isVirtualLocalCLI: true
                )
            ]
        }
        return []
    }

    private func egressState(for id: SubscriptionProviderID) -> SubscriptionServiceEgressState {
        SubscriptionSettingsPolicy.serviceEgressState(
            for: id,
            groups: coordinator.egressGroups,
            runtimeEgress: model.subscriptionEgressInfo(for: id)
        )
    }

    private func channelIsFailed(_ group: EgressCountryGroup) -> Bool {
        if group.providers.contains(where: { model.subscriptionEgressInfo(for: $0)?.status == .blocked }) {
            return true
        }
        return SubscriptionSettingsPolicy.channelStatus(
            testing: false,
            routeResult: nil,
            persistedResult: group.lastTestResult,
            port: group.proxyPort
        ).isFailed
    }

    // MARK: - 启用开关 (C287 乐观更新保留)

    func subscriptionEnabledToggle(_ id: SubscriptionProviderID) -> some View {
        let configured = model.subscriptionCredentialConfigured[id] ?? false
        let binding = Binding<Bool>(
            get: {
                subscriptionToggleOverrides[id]
                    ?? (model.subscriptionProviders[id]?.enabled ?? false)
            },
            set: { enabled in
                performOptimisticSubscriptionToggle(id, enabled: enabled)
            }
        )
        return Toggle("", isOn: binding)
            .labelsHidden()
            .controlSize(.small)
            .disabled(!configured)
            .accessibilityLabel("\(id.displayName) 启用开关")
    }

    private func performOptimisticSubscriptionToggle(
        _ id: SubscriptionProviderID,
        enabled: Bool
    ) {
        subscriptionToggleOverrides[id] = enabled
        subscriptionToggleFailures.removeValue(forKey: id)
        Task { @MainActor in
            await Task.yield()
            let result = coordinator.setSubscriptionProviderEnabledResult(
                id,
                enabled,
                postErrorToModel: false
            )
            subscriptionToggleOverrides.removeValue(forKey: id)
            switch result {
            case .success:
                subscriptionToggleRetryTargets.removeValue(forKey: id)
                subscriptionToggleFailures.removeValue(forKey: id)
            case .failure(let error):
                let nextGen = (subscriptionToggleFailures[id]?.shakeGeneration ?? 0) + 1
                subscriptionToggleRetryTargets[id] = enabled
                subscriptionToggleFailures[id] = OptimisticRowFailure(
                    reason: error.reason,
                    shakeGeneration: nextGen
                )
            }
        }
    }

    // MARK: - 弹窗入口与配置保存 (C288 新增 / 编辑账号双态)

    private func openAddAccountSheet(for id: SubscriptionProviderID) {
        configDrafts[id] = ProviderConfigDraft()
        configConfirmation = nil
        accountSheetMode = .addAccount(id)
    }

    func providerConfigKind(_ id: SubscriptionProviderID) -> ProviderConfigKind {
        switch id {
        case .kimi, .deepseek, .volcengine, .zhipu, .stepfun, .jev, .cline, .opencodeGo, .ollama:
            return .apiKey
        case .claude, .grok:
            return .localCLI
        case .codex, .grokBot:
            return .oauthLogin
        }
    }

    @ViewBuilder
    func subscriptionAccountSheet(_ mode: SubscriptionAccountSheetMode) -> some View {
        switch mode {
        case .addAccount(let id):
            let draft = draftBinding(for: id)
            let link = consoleLink(for: id)
            AddSubscriptionAccountSheet(
                id: id,
                kind: providerConfigKind(id),
                draft: draft,
                confirmation: $configConfirmation,
                fields: apiKeyFields(for: id),
                consoleLinkTitle: link?.title,
                consoleLinkURL: link?.url,
                canSave: canSaveProviderConfig(id),
                onSave: { completion in
                    saveProviderConfig(id, completion: completion)
                },
                onImportVolcengine: { completion in
                    coordinator.importVolcengineFromCCSwitch(completion: completion)
                },
                onDiscoverCodex: {
                    coordinator.importCodexFromCCSwitch()
                },
                onClose: {
                    accountSheetMode = nil
                }
            )
        case .editAccount(let provider, let accountID, let displayName):
            let accounts = accountItems(for: provider)
            let matched = accounts.first { $0.accountID == accountID }
            let plan = model.subscriptionPlan(
                for: provider,
                accountDisplayName: matched?.displayName ?? displayName,
                totalAccountCount: max(1, accounts.count)
            )
            EditSubscriptionAccountSheet(
                provider: provider,
                accountID: accountID,
                initialDisplayName: matched?.displayName ?? displayName,
                kind: providerConfigKind(provider),
                accountState: matched?.authorizationState ?? .connected,
                planTag: plan,
                onClose: {
                    accountSheetMode = nil
                }
            )
        }
    }

    private func consoleLink(for id: SubscriptionProviderID) -> (title: String, url: URL)? {
        switch id {
        case .stepfun:
            return URL(string: "https://platform.stepfun.com").map { ("打开 StepFun 控制台", $0) }
        case .cline:
            return URL(string: "https://app.cline.bot").map { ("打开 Cline 控制台", $0) }
        case .opencodeGo:
            return URL(string: "https://opencode.ai/console").map { ("打开 OpenCode Console", $0) }
        case .ollama:
            return URL(string: "https://ollama.com/settings/keys").map { ("打开 Ollama 控制台", $0) }
        case .jev:
            return URL(string: "https://console.typesafe.ai/keys").map { ("打开 TypeSafe 控制台", $0) }
        default:
            return nil
        }
    }

    func apiKeyFields(for id: SubscriptionProviderID) -> [APIKeyFieldDescriptor] {
        switch id {
        case .kimi:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Kimi API Key",
                accessibilityLabel: "Kimi For Coding API key"
            )]
        case .deepseek:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 DeepSeek API Key",
                accessibilityLabel: "DeepSeek API key"
            )]
        case .volcengine:
            return [
                APIKeyFieldDescriptor(
                    id: "accessKey", label: "Access Key",
                    placeholder: "Access Key",
                    accessibilityLabel: "火山引擎 Access Key"
                ),
                APIKeyFieldDescriptor(
                    id: "secretKey", label: "Secret Key",
                    placeholder: "Secret Key",
                    accessibilityLabel: "火山引擎 Secret Key"
                ),
            ]
        case .zhipu:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Z.ai API Key",
                accessibilityLabel: "Z.ai API key"
            )]
        case .stepfun:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 StepFun API Key",
                accessibilityLabel: "StepFun API Key"
            )]
        case .jev:
            return [
                APIKeyFieldDescriptor(
                    id: "apiKey", label: "API Key",
                    placeholder: "输入 Jev API Key",
                    accessibilityLabel: "TypeSafe Jev API Key"
                ),
                APIKeyFieldDescriptor(
                    id: "balance", label: "账户余额 (USD)",
                    placeholder: "选填（如 10.00）",
                    accessibilityLabel: "TypeSafe Jev 账户余额",
                    isOptional: true
                ),
            ]
        case .cline:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Cline API Key",
                accessibilityLabel: "Cline API Key"
            )]
        case .opencodeGo:
            return [
                APIKeyFieldDescriptor(
                    id: "apiKey", label: "API Key",
                    placeholder: "oc_sk_...",
                    accessibilityLabel: "OpenCode Console API Key"
                ),
                APIKeyFieldDescriptor(
                    id: "workspaceId", label: "Workspace ID",
                    placeholder: "wrk_...（选填）",
                    accessibilityLabel: "OpenCode Workspace ID",
                    isOptional: true
                ),
            ]
        case .ollama:
            return [APIKeyFieldDescriptor(
                id: "apiKey", label: "API Key",
                placeholder: "输入 Ollama API Key",
                accessibilityLabel: "Ollama API Key"
            )]
        case .claude, .grok, .codex, .grokBot:
            return []
        }
    }

    func canSaveProviderConfig(_ id: SubscriptionProviderID) -> Bool {
        let draft = configDrafts[id] ?? ProviderConfigDraft()
        switch providerConfigKind(id) {
        case .apiKey:
            return apiKeyFields(for: id).allSatisfy { field in
                if field.isOptional { return true }
                return !(draft.values[field.id] ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        case .localCLI:
            return !draft.pasteText
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .oauthLogin:
            return false
        }
    }

    func saveProviderConfig(
        _ id: SubscriptionProviderID,
        completion: @escaping (Bool) -> Void
    ) {
        let draft = configDrafts[id] ?? ProviderConfigDraft()
        let values = draft.values
        let customLabel = draft.accountLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        let finishWithLabel: (String?) -> ((Bool) -> Void) = { derivedAccountID in
            { success in
                if success, let derivedAccountID, !customLabel.isEmpty {
                    coordinator.applyCustomLabelForNewAccount(
                        provider: id,
                        accountID: derivedAccountID,
                        label: customLabel
                    )
                }
                completion(success)
            }
        }

        switch id {
        case .kimi:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyKimi(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.kimiAccountID(apiKey: key))
            )
        case .deepseek:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyDeepSeek(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.deepseekAccountID(apiKey: key))
            )
        case .volcengine:
            let ak = (values["accessKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyVolcengine(
                accessKey: ak,
                secretKey: values["secretKey"] ?? "",
                completion: finishWithLabel(ProviderAccountIDGenerator.volcengineAccountID(accessKey: ak))
            )
        case .zhipu:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyZhipu(
                apiKey: key,
                baseURL: draft.zhipuSiteIsCN
                    ? "https://open.bigmodel.cn/api/paas/v4"
                    : "https://api.z.ai/api/paas/v4",
                completion: finishWithLabel(ProviderAccountIDGenerator.zhipuAccountID(apiKey: key))
            )
        case .stepfun:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyStepFun(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.stepfunAccountID(apiKey: key))
            )
        case .jev:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let balanceText = (values["balance"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyJev(
                apiKey: key,
                balance: Double(balanceText),
                completion: finishWithLabel(ProviderAccountIDGenerator.jevAccountID(apiKey: key))
            )
        case .cline:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyCline(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.clineAccountID(apiKey: key))
            )
        case .opencodeGo:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyOpenCodeGo(
                apiKey: key,
                workspaceId: (values["workspaceId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                completion: finishWithLabel(ProviderAccountIDGenerator.opencodeGoAccountID(apiKey: key))
            )
        case .ollama:
            let key = (values["apiKey"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.saveAndVerifyOllama(
                apiKey: key,
                completion: finishWithLabel(ProviderAccountIDGenerator.ollamaAccountID(apiKey: key))
            )
        case .claude:
            coordinator.importClaudeFromPaste(draft.pasteText, completion: completion)
        case .grok:
            coordinator.importGrokFromPaste(draft.pasteText, completion: completion)
        case .codex, .grokBot:
            completion(false)
        }
    }

    func draftBinding(for id: SubscriptionProviderID) -> Binding<ProviderConfigDraft> {
        Binding(
            get: { configDrafts[id] ?? ProviderConfigDraft() },
            set: { newValue in
                var copy = configDrafts
                copy[id] = newValue
                configDrafts = copy
            }
        )
    }

    func finalizeProviderConfigClose() {
        configDrafts.removeAll()
        configConfirmation = nil
        configRenameRequest = nil
    }

    // MARK: - 主视图删除确认执行

    private func confirmationBusy(_ request: ProviderConfigConfirmation) -> Bool {
        switch request {
        case .removeService(let p):
            return model.busySubscriptionProviders.contains(p)
        case .removeAccount(let p, _, _):
            return model.busySubscriptionProviders.contains(p)
        case .importVolcengineFromCCSwitch:
            return model.busySubscriptionProviders.contains(.volcengine)
        case .discoverCodexFromCCSwitch:
            return model.busySubscriptionProviders.contains(.codex)
        }
    }

    private func performMainConfirmation(_ request: ProviderConfigConfirmation) {
        switch request {
        case .removeService(let provider):
            coordinator.removeSubscriptionProvider(provider) { success in
                subscriptionMainConfirmation = nil
                if success {
                    addedSubscriptionProviders.remove(provider)
                    coordinator.updateEgressGroups { $0.remove(provider) }
                    reconcileSubscriptionSelection(preferInitial: false)
                    model.postSettingsToast("已移除 \(provider.displayName)", tone: .ok)
                }
            }
        case .removeAccount(let provider, let accountID, let displayName):
            coordinator.removeAccount(accountID: accountID, from: provider) { success in
                subscriptionMainConfirmation = nil
                if success {
                    model.postSettingsToast("已移除「\(displayName)」", tone: .ok)
                }
            }
        case .importVolcengineFromCCSwitch, .discoverCodexFromCCSwitch:
            subscriptionMainConfirmation = nil
        }
    }

    // MARK: - 账号级订阅套餐标签 (C024 / C288)

    struct SubscriptionPlanTag: View {
        let text: String

        var body: some View {
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(SettingsDemoTokens.text2)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SettingsDemoTokens.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(SettingsDemoTokens.separator, lineWidth: 0.5)
                )
                .accessibilityLabel("订阅套餐 \(text)")
        }
    }
}

// MARK: - 「添加服务」网格卡片

private struct AddServiceGridCard: View {
    let provider: SubscriptionProviderID
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ProviderBrandBadge(
                    providerID: provider.rawValue,
                    name: provider.displayName,
                    size: 26
                )
                Text(provider.displayName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                isHovered
                    ? SettingsDemoTokens.accent.opacity(0.14)
                    : SettingsDemoTokens.window
            )
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isHovered ? SettingsDemoTokens.accent : SettingsDemoTokens.separator,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("添加 \(provider.displayName)")
    }
}
