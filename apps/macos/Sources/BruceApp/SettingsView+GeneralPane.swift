import BruceAppCore
import BruceOnboardingCore
import Foundation
import SwiftUI

extension SettingsView {
    // MARK: - 通用面板 (C293: 对称 50/50 严密对齐 2×2 Bento 网格)

    private static let topRowCardHeight: CGFloat = 292
    private static let bottomRowHeight: CGFloat = 43

    /// 通用偏好: 上排「外观 / 菜单栏」等高齐平, 下排「运行与快捷键 / 授权与隐私」4×43pt 等高贯通.
    var generalPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            // ROW 1: 外观 ｜ 菜单栏
            HStack(alignment: .top, spacing: 14) {
                appearanceColumn
                    .frame(maxWidth: .infinity)
                menuBarColumn
                    .frame(maxWidth: .infinity)
            }

            // ROW 2: 运行与快捷键 ｜ 授权与隐私
            HStack(alignment: .top, spacing: 14) {
                runtimeAndShortcutsColumn
                    .frame(maxWidth: .infinity)
                privacyAndConsentColumn
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Row 1 Left: 外观

    private var appearanceColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            bentoCaptionBar("外观")

            FluentCard {
                // 界面风格 4 格微缩看板选卡 (T50: 列出全部主题并写入 coordinator.setInterfaceStyle)
                HStack(spacing: 8) {
                    ForEach(InterfaceStylePreference.allCases, id: \.self) { style in
                        ThemeStyleTileButton(
                            style: style,
                            selected: coordinator.interfaceStyle == style
                        ) {
                            coordinator.setInterfaceStyle(style)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bentoRow("配色模式", divided: true) {
                    FluentSegmentedPicker(
                        options: [
                            ("跟随系统", AppearancePreference.system),
                            ("浅色", AppearancePreference.light),
                            ("深色", AppearancePreference.dark),
                        ],
                        selection: Binding(
                            get: { coordinator.appearanceMode },
                            set: { coordinator.setAppearanceMode($0) }
                        )
                    )
                }

                // C145: 全局界面动效总开关.
                bentoRow("界面动效", divided: true) {
                    FluentSegmentedPicker(
                        options: [
                            ("跟随系统", MotionPreference.system),
                            ("始终播放", .always),
                            ("始终关闭", .never),
                        ],
                        selection: Binding(
                            get: { coordinator.motionPreference },
                            set: { coordinator.setMotionPreference($0) }
                        ),
                        accessibilityHintText: "选择界面动效策略"
                    )
                }

                // 仪表盘卡片布局 2 格线框示意卡
                HStack(spacing: 8) {
                    DashboardLayoutTileButton(
                        title: "纵向级联",
                        mode: .stack,
                        selected: model.layoutMode == .stack
                    ) {
                        model.setLayoutMode(.stack)
                    }
                    DashboardLayoutTileButton(
                        title: "顶栏 Tab",
                        mode: .tabbed,
                        selected: model.layoutMode == .tabbed
                    ) {
                        model.setLayoutMode(.tabbed)
                    }
                }
                .padding(10)
                .overlay(alignment: .top) {
                    SettingsDemoTokens.separator.frame(height: 1)
                }
            }
            .frame(height: Self.topRowCardHeight)
        }
    }

    // MARK: - Row 1 Right: 菜单栏

    private var menuBarColumn: some View {
        let iconOnly = menuBarIconOnlyOptimistic ?? coordinator.menuBarIconOnly
        let count = model.menuBarMetrics.count
        let maxCount = MenuBarMetricConfiguration.maximumCount

        return VStack(alignment: .leading, spacing: 6) {
            bentoCaptionBar("菜单栏") {
                if !iconOnly {
                    Text("\(count) / \(maxCount)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            count >= maxCount ? SettingsDemoTokens.warn : SettingsDemoTokens.text3
                        )
                }
            }

            FluentCard {
                menuBarPreviewStrip(expanded: iconOnly)

                bentoRow("仅显示图标", height: 40, divided: true) {
                    Toggle("", isOn: Binding(
                        get: { menuBarIconOnlyOptimistic ?? coordinator.menuBarIconOnly },
                        set: { performOptimisticMenuBarIconOnly($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                .optimisticRowFeedback(
                    failure: menuBarIconOnlyFailure,
                    onRetry: {
                        let target = menuBarIconOnlyRetryTarget ?? !coordinator.menuBarIconOnly
                        performOptimisticMenuBarIconOnly(target)
                    },
                    onDismiss: {
                        menuBarIconOnlyFailure = nil
                        menuBarIconOnlyRetryTarget = nil
                    }
                )

                if !iconOnly {
                    SettingsDemoTokens.separator.frame(height: 1)
                    menuBarReorderableCardsSection
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(height: Self.topRowCardHeight)
        }
    }

    // MARK: - Row 2 Left: 运行与快捷键

    private var runtimeAndShortcutsColumn: some View {
        let customUnderFloor = !OnboardingConfiguration.presetRefreshIntervalMinutes
            .contains(coordinator.refreshIntervalMinutes)
            && coordinator.refreshIntervalMinutes < 3

        return VStack(alignment: .leading, spacing: 6) {
            bentoCaptionBar("运行与快捷键")

            FluentCard {
                HStack(alignment: .center, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("刷新间隔")
                            .font(.system(size: 12.5))
                            .foregroundStyle(SettingsDemoTokens.text)
                            .fixedSize()
                        if customUnderFloor {
                            Text("订阅≥3分")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(SettingsDemoTokens.warn)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(
                                    SettingsDemoTokens.warn.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                )
                                .fixedSize()
                        }
                    }
                    Spacer(minLength: 6)
                    // C160: 预设 3 / 6 分钟, 其余 1–1440 分钟经「自定义」输入.
                    RefreshIntervalControl(coordinator: coordinator)
                }
                .padding(.horizontal, 13)
                .frame(height: Self.bottomRowHeight)
                .help("订阅额度最快 3 分钟查询一次")

                bentoRow("开机自启动", divided: true) {
                    HStack(spacing: 6) {
                        if coordinator.launchAtLoginStatus.needsApproval {
                            Button("系统设置") {
                                coordinator.openSystemLoginItemsSettings()
                            }
                            .fluentButton()
                            .help("需在系统设置中允许开机自启动")
                        }
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { launchAtLoginOptimistic ?? coordinator.launchAtLoginEnabled },
                                set: { performOptimisticLaunchAtLogin(enabled: $0) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
                .optimisticRowFeedback(
                    failure: launchAtLoginFailure,
                    onRetry: {
                        let target = launchAtLoginRetryTarget ?? !coordinator.launchAtLoginEnabled
                        performOptimisticLaunchAtLogin(enabled: target)
                    },
                    onDismiss: {
                        launchAtLoginFailure = nil
                        launchAtLoginRetryTarget = nil
                    }
                )

                bentoRow("全局快捷键", divided: true) {
                    GlobalHotkeyRecorder()
                }

                // C211 / C293: 固定卡片快捷键就近配对键帽与功能名, 去掉重复副标题.
                bentoRow("卡片快捷键", divided: true) {
                    HStack(spacing: 8) {
                        cardShortcutBadge("⌘1", label: "用量")
                        cardShortcutBadge("⌘2", label: "订阅")
                        cardShortcutBadge("⌘3", label: "Agent")
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("卡片快捷键：⌘1 用量 · ⌘2 订阅 · ⌘3 Agent 用量，固定不可修改")
                }
            }
        }
    }

    // MARK: - Row 2 Right: 授权与隐私 (C293: 原独立页与凭据/CLI 三合一)

    private var privacyAndConsentColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            bentoCaptionBar("授权与隐私")

            FluentCard {
                bentoRow("模型用量") {
                    Toggle("", isOn: moduleBinding(.agentUsage))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .help("只读扫描本机会话目录与 CC Switch 数据库")

                bentoRow("凭据存储", divided: true) {
                    HStack(spacing: 8) {
                        // C154: 已配置为静默态, 仅未配置/被阻断需要处置时提示.
                        switch coordinator.keychainAccessState {
                        case .allowed:
                            EmptyView()
                        case .notConfigured:
                            Text("未配置")
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsDemoTokens.warn)
                        case .blocked:
                            Text("访问被阻断")
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsDemoTokens.warn)
                        }
                        Button("配置") {
                            // C156: 打开凭据存储面板, 由面板确认后再写配置.
                            keychainGuideShowsStatus = true
                            showsKeychainAccessGuide = true
                        }
                        .fluentButton()
                    }
                }

                // C293: 外部 CLI 来源由二级弹窗升级为行内切换胶囊, 省去弹窗跳转.
                bentoRow("外部 CLI 来源", divided: true) {
                    HStack(spacing: 6) {
                        externalCLISourcePill(
                            title: "Claude",
                            source: .claudeCLI
                        )
                        externalCLISourcePill(
                            title: "Grok",
                            source: .grokCLI
                        )
                    }
                }
                .help("仅读取已开启来源，不保存凭证")

                // 授权状态 + 按需 ⓘ 范围弹层 + 撤销/确认主按钮
                HStack(alignment: .center, spacing: 8) {
                    HStack(spacing: 6) {
                        FluentStatusDot(level: coordinator.consentConfirmed ? .ok : .warn)
                        Text(coordinator.consentConfirmed ? "已授权" : "未授权")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(
                                coordinator.consentConfirmed
                                    ? SettingsDemoTokens.ok
                                    : SettingsDemoTokens.warn
                            )
                        Button {
                            showsConsentScopePopover.toggle()
                        } label: {
                            Text("i")
                                .font(.system(size: 10, weight: .semibold, design: .serif))
                                .foregroundStyle(SettingsDemoTokens.text3)
                                .frame(width: 16, height: 16)
                                .overlay(
                                    Circle().strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                                )
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("查看当前授权范围")
                        .accessibilityLabel("查看当前授权范围")
                        .popover(isPresented: $showsConsentScopePopover, arrowEdge: .top) {
                            consentScopePopoverContent
                        }
                    }

                    Spacer(minLength: 6)

                    if coordinator.consentConfirmed {
                        Button("撤销全部授权") {
                            coordinator.revokeAllConsent()
                        }
                        .fluentButton(.danger)
                        .accessibilityHint("停止所有模块的自动采集")
                    } else {
                        Button("确认授权") {
                            coordinator.confirmConsent(
                                selectedModules: coordinator.selectedModules
                            )
                        }
                        .fluentButton(.primary)
                        .disabled(coordinator.selectedModules.isEmpty)
                        .accessibilityHint("允许已选模块按 \(coordinator.refreshIntervalMinutes) 分钟周期采集")
                    }
                }
                .padding(.horizontal, 13)
                .frame(height: Self.bottomRowHeight)
                .background(SettingsDemoTokens.surfaceSoft)
                .overlay(alignment: .top) {
                    SettingsDemoTokens.separator.frame(height: 1)
                }
            }
        }
    }

    // MARK: - Bento 局部构件

    private func bentoCaptionBar<Tail: View>(
        _ title: String,
        @ViewBuilder tail: () -> Tail
    ) -> some View {
        HStack(alignment: .center) {
            paneCaption(title)
            Spacer()
            tail()
        }
        .frame(height: 18)
    }

    private func bentoCaptionBar(_ title: String) -> some View {
        bentoCaptionBar(title) { EmptyView() }
    }

    private func bentoRow<Tail: View>(
        _ title: String,
        height: CGFloat = bottomRowHeight,
        divided: Bool = false,
        @ViewBuilder tail: () -> Tail
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsDemoTokens.text)
                .fixedSize()
            Spacer(minLength: 6)
            tail()
        }
        .padding(.horizontal, 13)
        .frame(height: height)
        .overlay(alignment: .top) {
            if divided {
                SettingsDemoTokens.separator.frame(height: 1)
            }
        }
    }

    private func cardShortcutBadge(_ key: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    SettingsDemoTokens.surfaceHover,
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                }
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsDemoTokens.text2)
        }
        .fixedSize()
    }

    private func externalCLISourcePill(
        title: String,
        source: KeychainExternalSource
    ) -> some View {
        let isOn = coordinator.externalKeychainSources.contains(source)
        return Button {
            coordinator.setExternalKeychainSource(source, enabled: !isOn)
        } label: {
            HStack(spacing: 4) {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(SettingsDemoTokens.accent)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isOn ? SettingsDemoTokens.text : SettingsDemoTokens.text3)
            }
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(
                isOn
                    ? SettingsDemoTokens.accent.opacity(0.14)
                    : SettingsDemoTokens.surfaceSoft,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(
                        isOn
                            ? SettingsDemoTokens.accent.opacity(0.48)
                            : SettingsDemoTokens.separator,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) CLI 来源")
        .accessibilityValue(isOn ? "已开启" : "未开启")
    }

    private var consentScopePopoverContent: some View {
        let enabledProviders = coordinator.enabledConfiguredSubscriptionProviders
        return VStack(alignment: .leading, spacing: 7) {
            Text("当前授权范围")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)
            consentScopeLine("只读扫描本机会话目录与 CC Switch 数据库")
            consentScopeLine("每 \(coordinator.refreshIntervalMinutes) 分钟自动刷新已授权模块")
            if enabledProviders.isEmpty {
                consentScopeLine("未配置启用的订阅 Provider，不访问云端额度接口")
            } else {
                let names = enabledProviders.map(\.displayName).joined(separator: " / ")
                consentScopeLine("查询已启用订阅的云端额度：\(names)")
            }
        }
        .padding(12)
        .frame(width: 290, alignment: .leading)
    }

    private func consentScopeLine(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle")
            .font(.system(size: 11.5))
            .foregroundStyle(SettingsDemoTokens.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    func moduleBinding(_ module: CollectorModule) -> Binding<Bool> {
        Binding(
            get: { coordinator.selectedModules.contains(module) },
            set: { selected in
                if selected {
                    coordinator.selectedModules.insert(module)
                } else {
                    coordinator.selectedModules.remove(module)
                }
            }
        )
    }

    // MARK: - 凭据存储面板

    func presentKeychainAccessGuideIfNeeded() {
        guard !didEvaluateKeychainAccessGuide else { return }
        didEvaluateKeychainAccessGuide = true
        guard !coordinator.keychainAccessConfigured,
              !coordinator.shouldPresentWelcomeOnStartup else {
            return
        }
        DispatchQueue.main.async {
            showsKeychainAccessGuide = true
        }
    }

    var keychainAccessGuide: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(
                keychainGuideShowsStatus ? "凭据存储" : "配置凭据存储",
                systemImage: "key.fill"
            )
            .font(.system(size: 16, weight: .semibold))
            if keychainGuideShowsStatus {
                // C156: 主动打开时给出状态与存储位置, 写操作仍要用户再确认一次.
                VStack(alignment: .leading, spacing: 6) {
                    Text(keychainAccessStatusText)
                        .font(.system(size: 13))
                        .foregroundStyle(keychainAccessStatusColor)
                    Text("存储位置: ~/Library/Application Support/Bruce/credentials.json (仅当前用户可读写, 权限 0600)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("凭证只保存在本机文件, 不写入 macOS 钥匙串; 重新配置会重建访问状态并重试一次凭证读取。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Bruce 把订阅凭证保存在本应用的本机凭据文件中 (仅当前用户可读)。旧版本存入 macOS 钥匙串的凭证会在读取时自动迁移到该文件; 后台读取从不弹出系统密码框, 仅在你主动操作时系统才可能要求输入一次 macOS 登录密码。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text("Bruce 不会保存你的系统密码, 配置文件只记录访问状态。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button(keychainGuideShowsStatus ? "关闭" : "稍后") {
                    showsKeychainAccessGuide = false
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button(keychainGuideShowsStatus ? "重新配置" : "现在配置") {
                    showsKeychainAccessGuide = false
                    coordinator.configureKeychainAccess()
                }
                .fluentButton(.primary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 430)
    }

    /// C287: 开机自启动乐观切换 — 立即显示切换结果, 异步调用 SMAppService 与写盘;
    /// 失败时退回原态、触发整行 6px 水平轻抖并原地提供重试.
    func performOptimisticLaunchAtLogin(enabled: Bool) {
        launchAtLoginOptimistic = enabled
        launchAtLoginFailure = nil
        Task { @MainActor in
            await Task.yield()
            let result = coordinator.setLaunchAtLoginResult(
                enabled: enabled,
                postErrorToModel: false
            )
            launchAtLoginOptimistic = nil
            switch result {
            case .success:
                launchAtLoginRetryTarget = nil
                launchAtLoginFailure = nil
            case .failure(let error):
                let nextGen = (launchAtLoginFailure?.shakeGeneration ?? 0) + 1
                launchAtLoginRetryTarget = enabled
                launchAtLoginFailure = OptimisticRowFailure(
                    reason: error.reason,
                    shakeGeneration: nextGen
                )
            }
        }
    }

    /// C287: 菜单栏「仅显示图标」乐观切换 — 立即生效并异步写盘;
    /// 失败时回滚原态、整行 6px 轻抖并原地提供重试.
    func performOptimisticMenuBarIconOnly(_ iconOnly: Bool) {
        menuBarIconOnlyOptimistic = iconOnly
        menuBarIconOnlyFailure = nil
        Task { @MainActor in
            await Task.yield()
            let result = coordinator.setMenuBarIconOnlyResult(
                iconOnly,
                postErrorToModel: false
            )
            menuBarIconOnlyOptimistic = nil
            switch result {
            case .success:
                menuBarIconOnlyRetryTarget = nil
                menuBarIconOnlyFailure = nil
            case .failure(let error):
                let nextGen = (menuBarIconOnlyFailure?.shakeGeneration ?? 0) + 1
                menuBarIconOnlyRetryTarget = iconOnly
                menuBarIconOnlyFailure = OptimisticRowFailure(
                    reason: error.reason,
                    shakeGeneration: nextGen
                )
            }
        }
    }

    /// 凭据存储面板里的当前状态文案与配色.
    private var keychainAccessStatusText: String {
        switch coordinator.keychainAccessState {
        case .allowed: return "当前状态: 已配置"
        case .notConfigured: return "当前状态: 未配置"
        case .blocked: return "当前状态: 访问被阻断"
        }
    }

    private var keychainAccessStatusColor: Color {
        switch coordinator.keychainAccessState {
        case .allowed: return SettingsDemoTokens.ok
        case .notConfigured, .blocked: return SettingsDemoTokens.warn
        }
    }
}

// MARK: - 外观微缩选卡 (C293: 同心渐进圆角 + 视觉自解释)

private struct ThemeStyleTileButton: View {
    let style: InterfaceStylePreference
    let selected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                swatchPreview
                    .frame(height: 52)
                Text(style.displayName)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? SettingsDemoTokens.text : SettingsDemoTokens.text2)
                    .lineLimit(1)
                    .padding(.bottom, 2)
            }
            .padding(4)
            .frame(maxWidth: .infinity)
            .background(
                selected
                    ? SettingsDemoTokens.accent.opacity(0.10)
                    : SettingsDemoTokens.surfaceSoft,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        selected
                            ? SettingsDemoTokens.accent
                            : (isHovering ? SettingsDemoTokens.borderStrong : SettingsDemoTokens.separator),
                        lineWidth: selected ? 1.4 : 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel("界面风格 \(style.displayName)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var swatchPreview: some View {
        let palette = swatchPalette
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if style == .nothing {
                    Text(":::")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundStyle(palette.fg.opacity(0.85))
                } else {
                    Capsule()
                        .fill(palette.fg.opacity(0.55))
                        .frame(width: 24, height: 5)
                }
                Spacer(minLength: 2)
                Circle()
                    .fill(palette.dot)
                    .frame(width: 6, height: 6)
            }

            Spacer(minLength: 4)

            if style == .nothing {
                VStack(alignment: .leading, spacing: 5) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.14))
                            Rectangle()
                                .fill(palette.fg)
                                .frame(width: proxy.size.width * 0.74)
                        }
                    }
                    .frame(height: 3)
                    HStack(spacing: 4) {
                        Rectangle().fill(Color.white.opacity(0.22)).frame(height: 3)
                        Rectangle().fill(Color.white.opacity(0.48)).frame(width: 14, height: 3)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: proxy.size.width * 0.66)
                        }
                    }
                    .frame(height: 3)
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 26, height: 2.5)
                }
                .padding(5)
                .background(palette.card, in: RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            }
        }
        .padding(7)
        .background(palette.bg, in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }

    private var swatchPalette: (bg: Color, card: Color, fg: Color, accent: Color, dot: Color) {
        switch style {
        case .nothing:
            return (Color(hex: "141416"), Color(hex: "1E1E22"), Color(hex: "F5F5F5"), Color(hex: "E5E5E5"), Color(hex: "E5534B"))
        case .native:
            return (Color(hex: "182334"), Color.white.opacity(0.10), Color(hex: "EFF6FF"), Color(hex: "4C9CFF"), Color(hex: "4C9CFF"))
        case .graphite:
            return (Color(hex: "222224"), Color(hex: "303034"), Color(hex: "E5E5E5"), Color(hex: "A1A1AA"), Color(hex: "A1A1AA"))
        case .pine:
            return (Color(hex: "13241F"), Color(hex: "1C342C"), Color(hex: "ECFDF5"), Color(hex: "34D399"), Color(hex: "34D399"))
        }
    }
}

private struct DashboardLayoutTileButton: View {
    let title: String
    let mode: DashboardLayoutMode
    let selected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                wireframeIcon
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                selected
                    ? SettingsDemoTokens.accent.opacity(0.10)
                    : SettingsDemoTokens.surfaceSoft,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        selected
                            ? SettingsDemoTokens.accent
                            : (isHovering ? SettingsDemoTokens.borderStrong : SettingsDemoTokens.separator),
                        lineWidth: selected ? 1.4 : 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel("仪表盘卡片布局 \(title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var wireframeIcon: some View {
        let primaryFill = selected ? SettingsDemoTokens.accent : SettingsDemoTokens.text3
        return Group {
            if mode == .stack {
                VStack(alignment: .leading, spacing: 3) {
                    RoundedRectangle(cornerRadius: 1).fill(primaryFill).frame(height: 3)
                    RoundedRectangle(cornerRadius: 1).fill(SettingsDemoTokens.text3.opacity(0.65)).frame(height: 3)
                    RoundedRectangle(cornerRadius: 1).fill(SettingsDemoTokens.text3.opacity(0.40)).frame(width: 14, height: 3)
                }
            } else {
                VStack(spacing: 3) {
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 1).fill(primaryFill).frame(height: 3)
                        RoundedRectangle(cornerRadius: 1).fill(SettingsDemoTokens.text3.opacity(0.40)).frame(height: 3)
                        RoundedRectangle(cornerRadius: 1).fill(SettingsDemoTokens.text3.opacity(0.40)).frame(height: 3)
                    }
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(SettingsDemoTokens.text3.opacity(0.32))
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .padding(4)
        .frame(width: 28, height: 24)
        .background(SettingsDemoTokens.bg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .accessibilityHidden(true)
    }
}

// MARK: - 刷新间隔 (C160 / C167 / C293)

/// 刷新间隔选择: 预设 3 / 6 分钟, 其余合法值经「自定义」输入 (1–1440 整数分钟).
/// 自定义值默认以只读胶囊呈现, 只有点击分段或数值胶囊后才渲染并聚焦输入框 (C160).
private struct RefreshIntervalControl: View {
    @ObservedObject var coordinator: OnboardingCoordinator
    @State private var customEditing = false
    @State private var customText = ""
    @FocusState private var customFocused: Bool

    private enum Choice: Hashable {
        case preset(Int)
        case custom
    }

    private var minutes: Int { coordinator.refreshIntervalMinutes }

    private var isPreset: Bool {
        OnboardingConfiguration.presetRefreshIntervalMinutes.contains(minutes)
    }

    private var selection: Choice {
        if customEditing { return .custom }
        return isPreset ? .preset(minutes) : .custom
    }

    var body: some View {
        HStack(spacing: 6) {
            FluentSegmentedPicker(
                options: OnboardingConfiguration.presetRefreshIntervalMinutes.map {
                    ("\($0) 分钟", Choice.preset($0))
                } + [("自定义", Choice.custom)],
                selection: Binding(
                    get: { selection },
                    set: { next in
                        switch next {
                        case .preset(let value):
                            customEditing = false
                            coordinator.setRefreshIntervalMinutes(value)
                        case .custom:
                            beginCustomEditing()
                        }
                    }
                ),
                accessibilityHintText: "选择自动刷新间隔",
                horizontalPadding: 7.5,
                verticalPadding: 3
            )
            if customEditing {
                TextField("", text: $customText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 46)
                    .focused($customFocused)
                    .onAppear { customFocused = true }
                    .onSubmit { commitCustom(leavingField: false) }
                    .onChange(of: customText) { _, next in
                        let digits = next.filter { $0.isASCII && $0.isNumber }
                        if digits != next { customText = digits }
                    }
                Text("分")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .fixedSize()
            } else if !isPreset {
                Button {
                    beginCustomEditing()
                } label: {
                    Text("\(minutes) 分")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            SettingsDemoTokens.surfaceHover,
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("点击修改自定义刷新间隔")
                .accessibilityLabel("自定义刷新间隔 \(minutes) 分钟，点击编辑")
            }
        }
        .onAppear { customText = String(minutes) }
        .onChange(of: minutes) { _, next in
            if !customFocused { customText = String(next) }
        }
        // C167: 焦点离开输入框同样提交, 与 Windows `change` 同语义.
        .onChange(of: customFocused) { _, focused in
            if !focused && customEditing {
                commitCustom(leavingField: true)
            }
        }
    }

    private func beginCustomEditing() {
        guard !customEditing else { return }
        customText = String(minutes)
        customEditing = true
    }

    /// 回车或焦点离开时提交. 非法值回到当前生效值; 值未变不重写配置 (C167).
    private func commitCustom(leavingField: Bool) {
        guard let value = OnboardingConfiguration.customRefreshIntervalMinutes(from: customText) else {
            customText = String(minutes)
            if leavingField { customEditing = false }
            return
        }
        if value != minutes {
            coordinator.setRefreshIntervalMinutes(value)
        }
        customEditing = false
        customText = String(value)
    }
}
