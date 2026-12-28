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
            // 顶栏: 左纯净图标+名称; 右 [校验] [删除] | [出口路线胶囊]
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

                HStack(spacing: 3) {
                    if hasAccounts {
                        if busy {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.85)
                                .frame(width: 24, height: 24)
                        } else {
                            FluentGhostIconButton(
                                systemName: "checkmark.seal",
                                iconSize: 13,
                                helpText: "校验凭据",
                                accessibilityLabelText: "校验 \(id.displayName) 凭据"
                            ) {
                                coordinator.verifyProviderCredentials(id)
                            }
                        }
                    }

                    FluentGhostIconButton(
                        systemName: "trash",
                        iconSize: 13,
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
                        .padding(.leading, 3).padding(.trailing, 8)

                    serviceRouteCapsule(for: id, egressState: egress)
                }
            }
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) {
                SettingsDemoTokens.separator.frame(height: 1)
            }

            // 单行出口校验失败警示条 (仅受保护服务校验失败/阻断时展示)
            if case let .failed(_, title, detail) = egress {
                serviceEgressIssueBar(title: title, detail: detail)
            }

            SubscriptionInlineErrorView(provider: id)

            // 账号列表或空态 (T63 S2: Google One AI 未收录本机登录以虚线卡置于已有账号下方, 无顶部横幅)
            let unmanagedGoogleOne = (id == .googleOne) ? model.googleOneUnmanagedLogin : nil
            if hasAccounts || unmanagedGoogleOne != nil {
                HStack {
                    Text("账号")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    if id != .codebuddy {
                        Button("＋ 添加账号") {
                            openAddAccountSheet(for: id)
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    }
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
                        if let unmanaged = unmanagedGoogleOne {
                            googleOneUnmanagedAccountCard(unmanaged, busy: busy)
                        }
                    }
                }
            } else if id == .codex && model.codexIndexUnavailable {
                VStack(spacing: 10) {
                    Text("暂时无法读取 ChatGPT 账号")
                        .font(.system(size: 13, weight: .medium))
                    Button("重新读取") { coordinator.refreshCodexAccountIndex() }
                        .fluentButton(.plain)
                        .disabled(busy)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if id == .codebuddy {
                codebuddyEmptyState(busy: busy)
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
        .onChange(of: id, initial: true) { _, selected in
            if selected == .codex { coordinator.refreshCodexAccountIndex() }
        }
    }

    /// T66: CodeBuddy 未登录 / 已失效空态 — 本机 CLI 引导 + 重新检测,
    /// 不提供「＋ 添加账号」与任何凭据粘贴入口.
    private func codebuddyEmptyState(busy: Bool) -> some View {
        let presentation = SubscriptionSettingsPolicy.codebuddyLocalPresentation(
            for: model.codebuddyLocalStatus
        )
        let emptyTitle = presentation.emptyTitle.isEmpty
            ? "未检测到本机 CodeBuddy 登录态"
            : presentation.emptyTitle
        let emptyGuidance = presentation.emptyGuidance.isEmpty
            ? "在终端登录 CodeBuddy CLI"
            : presentation.emptyGuidance
        return VStack(spacing: 6) {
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
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            .accessibilityHidden(true)
            .padding(.bottom, 4)

            Text(emptyTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)

            Text(emptyGuidance)
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsDemoTokens.text2)

            Button("重新检测") {
                coordinator.refreshOfficialLocalAvailability()
            }
            .fluentButton(.primary)
            .disabled(busy)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    // 顶栏胶囊已选国家时仅展示纯净 16pt 同心圆形国旗 + ▾（不显示国家文字、不叠感叹号）
                    EgressCircularFlagView(countryCode: code, diameter: 16)
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Text("直连")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2.opacity(0.75))
            }
            .padding(.leading, boundCode != nil ? 4 : 8)
            .padding(.trailing, 7)
            .frame(height: 24)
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
        let codebuddyPresentation = provider == .codebuddy
            ? SubscriptionSettingsPolicy.codebuddyLocalPresentation(for: model.codebuddyLocalStatus)
            : nil
        let allowsDigest = account.authorizationState == .connected
            || (codebuddyPresentation?.hasAccountRow == true)
        let rawDigest = allowsDigest
            ? model.subscriptionQuotaDigest(
                for: provider,
                accountDisplayName: account.displayName,
                totalAccountCount: totalCount
            )
            : nil
        let digest: AccountQuotaDigest? = {
            guard let rawDigest else { return nil }
            if codebuddyPresentation?.forcesSnapshot == true, !rawDigest.isStaleSnapshot {
                return AccountQuotaDigest(
                    windows: rawDigest.windows,
                    balanceText: rawDigest.balanceText,
                    isStaleSnapshot: true
                )
            }
            return rawDigest
        }()
        let poolRows = digest?.poolRows ?? []
        let healthy = codebuddyPresentation?.accountIsConnected
            ?? (account.authorizationState == .connected && !account.storageBlocked)
        let statusText = accountStatusNote(provider: provider, account: account)
        let isActiveGoogleOne = provider == .googleOne
            && coordinator.isGoogleOneActiveAccount(accountID: account.accountID)
        let isSwitchingGoogleOne = provider == .googleOne
            && model.googleOneSwitchingAccountID == account.accountID
        let anyGoogleOneSwitching = provider == .googleOne
            && model.googleOneSwitchingAccountID != nil

        return HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        isActiveGoogleOne
                            ? SettingsDemoTokens.ok.opacity(0.14)
                            : SettingsDemoTokens.surfaceHover
                    )
                    .frame(width: 24, height: 24)
                Image(systemName: "person")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isActiveGoogleOne ? SettingsDemoTokens.ok : SettingsDemoTokens.text2)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: poolRows.isEmpty ? 2.5 : 6) {
                HStack(spacing: 6) {
                    Text(shortName)
                        .font(.system(size: 12.5, weight: isActiveGoogleOne ? .semibold : .medium))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .lineLimit(1)
                    if isActiveGoogleOne {
                        Text("使用中")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.ok)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule().fill(SettingsDemoTokens.ok.opacity(0.14))
                            )
                    }
                    if let plan, !plan.isEmpty {
                        SubscriptionPlanTag(text: plan)
                    }
                    if !poolRows.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                accountStatus(healthy: healthy, text: statusText)
                            }
                            FluentStatusDot(level: healthy ? .ok : .warn)
                                .accessibilityLabel(statusText)
                        }
                        .layoutPriority(-1)
                        .help(statusText)
                        if digest?.isStaleSnapshot == true {
                            Text("快照")
                                .font(.system(size: 10.5))
                                .foregroundStyle(SettingsDemoTokens.text2)
                                .fixedSize()
                        }
                    }
                }

                if !poolRows.isEmpty, let digest {
                    GoogleOneQuotaSummary(rows: poolRows)
                        .help(digest.tooltip)
                } else {
                    HStack(spacing: 6) {
                        accountStatus(healthy: healthy, text: statusText)
                        if let digest, !digest.isEmpty {
                            Rectangle()
                                .fill(SettingsDemoTokens.separator)
                                .frame(width: 1, height: 10)
                            accountQuotaInlineView(digest)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 3) {
                if provider == .googleOne && !isActiveGoogleOne && !account.needsReauthorization {
                    if isSwitchingGoogleOne {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.8)
                            .frame(width: 36, height: 22)
                    } else {
                        Button("切换") {
                            coordinator.switchGoogleOneAccount(accountID: account.accountID) { result in
                                if case .success(let switchedName) = result {
                                    model.postSettingsToast("已切换至 \(switchedName)", tone: .ok)
                                }
                            }
                        }
                        .fluentButton(.plain)
                        .disabled(busy || anyGoogleOneSwitching)
                        .accessibilityLabel("切换到账号 \(shortName)")
                    }
                }

                if account.needsReauthorization {
                    if provider == .googleOne {
                        Button("重新授权") {
                            accountSheetMode = .editAccount(
                                provider: provider, accountID: account.accountID, displayName: account.displayName
                            )
                            coordinator.loginGoogleOne(expectedID: account.accountID)
                        }
                        .fluentButton(.plain)
                        .disabled(busy)
                    } else if provider == .codex {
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
        .background(
            isActiveGoogleOne
                ? SettingsDemoTokens.ok.opacity(0.06)
                : SettingsDemoTokens.window
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isActiveGoogleOne
                        ? SettingsDemoTokens.ok.opacity(0.55)
                        : SettingsDemoTokens.separator,
                    lineWidth: 1
                )
        )
    }

    /// T63 S2: 本机 Antigravity 已登录但未收录的账号以虚线边框账号卡置于已有账号下方 (无顶部横幅).
    private func googleOneUnmanagedAccountCard(
        _ credential: GoogleOneIdentity,
        busy: Bool
    ) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(SettingsDemoTokens.surfaceHover.opacity(0.75))
                    .frame(width: 24, height: 24)
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text2)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(credential.email)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    FluentStatusDot(level: .off)
                    Text("本机已登录 · 未收录")
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button("忽略") {
                    coordinator.ignoreUnmanagedGoogleOneAccount()
                }
                .fluentButton(.plain)
                .disabled(busy)

                Button("收录") {
                    coordinator.collectUnmanagedGoogleOneAccount { success in
                        if success {
                            model.postSettingsToast("已收录 \(credential.defaultShortLabel)", tone: .ok)
                        }
                    }
                }
                .fluentButton(.primary)
                .disabled(busy)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(SettingsDemoTokens.surfaceSoft.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    SettingsDemoTokens.borderStrong,
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("发现未收录本机账号 \(credential.email)")
    }

    @ViewBuilder
    private func accountStatus(healthy: Bool, text: String) -> some View {
        FluentStatusDot(level: healthy ? .ok : .warn)
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(healthy ? SettingsDemoTokens.ok : SettingsDemoTokens.warn)
            .fixedSize()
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
                            .foregroundStyle(window.level.settingsColor)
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

    private func accountStatusNote(
        provider: SubscriptionProviderID,
        account: ProviderConfigAccountItem
    ) -> String {
        if provider == .codebuddy {
            return SubscriptionSettingsPolicy.codebuddyLocalPresentation(
                for: model.codebuddyLocalStatus
            ).accountStatusText
        }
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
        if id == .codebuddy {
            let presentation = SubscriptionSettingsPolicy.codebuddyLocalPresentation(
                for: model.codebuddyLocalStatus
            )
            guard presentation.hasAccountRow,
                  model.subscriptionCredentialConfigured[id] ?? false else {
                return []
            }
            return [
                ProviderConfigAccountItem(
                    accountID: "codebuddy-local-cli",
                    displayName: "本机 CLI",
                    authorizationState: presentation.accountIsConnected
                        ? .connected
                        : .needsReauthorization,
                    storageBlocked: false,
                    isVirtualLocalCLI: true
                )
            ]
        }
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
            if id == .googleOne {
                // T63 S2: Google One AI 账号列表首位恒为当前活跃账号, 与看板 SW-A 完全一致.
                let active = stored.filter { coordinator.isGoogleOneActiveAccount(accountID: $0.accountID) }
                let inactive = stored.filter { !coordinator.isGoogleOneActiveAccount(accountID: $0.accountID) }
                return active + inactive
            }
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

    // MARK: - 弹窗入口与配置保存 (C288 新增 / 编辑账号双态)

    private func openAddAccountSheet(for id: SubscriptionProviderID) {
        configDrafts[id] = ProviderConfigDraft()
        configConfirmation = nil
        accountSheetMode = .addAccount(id)
    }

    func providerConfigKind(_ id: SubscriptionProviderID) -> ProviderConfigKind {
        SubscriptionProviderConfigCatalog.kind(for: id)
    }

    @ViewBuilder
    func subscriptionAccountSheet(_ mode: SubscriptionAccountSheetMode) -> some View {
        switch mode {
        case .addAccount(let id):
            let draft = draftBinding(for: id)
            AddSubscriptionAccountSheet(
                id: id,
                kind: providerConfigKind(id),
                draft: draft,
                confirmation: $configConfirmation,
                canSave: canSaveProviderConfig(id),
                onSave: { completion in
                    saveProviderConfig(id, completion: completion)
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

    func canSaveProviderConfig(_ id: SubscriptionProviderID) -> Bool {
        SubscriptionProviderConfigCatalog.canSave(
            id,
            draft: configDrafts[id] ?? ProviderConfigDraft()
        )
    }

    func saveProviderConfig(
        _ id: SubscriptionProviderID,
        completion: @escaping (Bool) -> Void
    ) {
        SubscriptionProviderConfigCatalog.save(
            id,
            draft: configDrafts[id] ?? ProviderConfigDraft(),
            coordinator: coordinator,
            completion: completion
        )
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
