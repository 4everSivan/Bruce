import BruceAppCore
import BruceOnboardingCore
import Foundation
import SwiftUI

extension SettingsView {
    // MARK: - 通用面板

    /// 通用偏好: 外观, 看板界面风格, 自动刷新与菜单栏指标.
    var generalPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            FluentCard {
                FluentRow("配色模式") {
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
                FluentRow(
                    "界面风格",
                    divided: true
                ) {
                    FluentSegmentedPicker(
                        options: InterfaceStylePreference.allCases.map { ($0.displayName, $0) },
                        selection: Binding(
                            get: { coordinator.interfaceStyle },
                            set: { coordinator.setInterfaceStyle($0) }
                        ),
                        accessibilityHintText: "选择看板界面风格"
                    )
                }
                // C145: 全局界面动效总开关. 「始终播放」只作用于 Bruce 自身动效,
                // 用于本机已开启系统「减弱动态效果」但希望看到应用内过渡的场景.
                FluentRow(
                    "界面动效",
                    divided: true
                ) {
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
                FluentRow(
                    "仪表盘卡片布局",
                    divided: true
                ) {
                    FluentSegmentedPicker(
                        options: [
                            ("纵向级联", DashboardLayoutMode.stack),
                            ("顶栏 Tab", DashboardLayoutMode.tabbed),
                        ],
                        selection: Binding(
                            get: { model.layoutMode },
                            set: { model.setLayoutMode($0) }
                        )
                    )
                }
                FluentRow(
                    "刷新间隔",
                    sub: "订阅额度最快 3 分钟查询一次",
                    divided: true
                ) {
                    // C160: 预设 3 / 6 分钟, 其余 1–1440 分钟经「自定义」输入.
                    RefreshIntervalControl(coordinator: coordinator)
                }
                // C209: 「锁屏暂停订阅刷新」与「额度预警气泡」开关行已退役,
                // 锁屏保护与预警气泡为恒开默认行为 (见 design/02 §7.2 与 §15).
                FluentRow(
                    "开机自启动",
                    divided: true
                ) {
                    HStack(spacing: 8) {
                        if coordinator.launchAtLoginStatus.needsApproval {
                            Text("需在系统设置中允许")
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsDemoTokens.warn)
                            Button("打开系统设置") {
                                coordinator.openSystemLoginItemsSettings()
                            }
                            .fluentButton()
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
                FluentRow(
                    "凭据存储",
                    divided: true
                ) {
                    HStack(spacing: 8) {
                        // C154: 已配置为静默态, 不再重复渲染状态文字; 仅未配置/被阻断需要用户处置时提示.
                        switch coordinator.keychainAccessState {
                        case .allowed:
                            EmptyView()
                        case .notConfigured:
                            Text("未配置")
                                .font(.system(size: 12.5))
                                .foregroundStyle(SettingsDemoTokens.warn)
                        case .blocked:
                            Text("访问被阻断")
                                .font(.system(size: 12.5))
                                .foregroundStyle(SettingsDemoTokens.warn)
                        }
                        Button("配置") {
                            // C156: 打开凭据存储面板, 由面板确认后再写配置.
                            keychainGuideShowsStatus = true
                            showsKeychainAccessGuide = true
                        }
                        // C155: 与订阅额度行的同名「配置」按钮统一为中性次按钮.
                        .fluentButton()
                    }
                }
                FluentRow(
                    "外部 CLI 来源",
                    sub: "仅读取已开启来源，不保存凭证"
                ) {
                    Button("管理") {
                        showsExternalKeychainSourceManager = true
                    }
                    .fluentButton()
                }
                // 原「版本」行已迁入维护页「软件更新」卡 (07 §4.2 R3 方案 B), 避免同窗三处版本.
            }
            .sheet(isPresented: $showsExternalKeychainSourceManager) {
                ExternalKeychainSourceManagerView()
                    .environmentObject(coordinator)
            }

            paneCaption("全局快捷键")

            FluentCard {
                GlobalHotkeyRecorder()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                // C211: 固定卡片快捷键只读说明, 归入「全局快捷键」分组; 无录制/编辑控件.
                FluentRow(
                    "卡片快捷键",
                    sub: "⌘1 用量 · ⌘2 订阅 · ⌘3 Agent 用量",
                    divided: true
                ) {
                    HStack(spacing: 5) {
                        ForEach(["⌘1", "⌘2", "⌘3"], id: \.self) { key in
                            Text(key)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    SettingsDemoTokens.surfaceHover,
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                                }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("卡片快捷键：Command 1、Command 2、Command 3，固定不可修改")
                }
            }

            paneCaption("菜单栏指标")

            FluentCard {
                menuBarPreviewStrip

                SettingsDemoTokens.separator.frame(height: 1)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("仅显示图标")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(SettingsDemoTokens.text)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { menuBarIconOnlyOptimistic ?? coordinator.menuBarIconOnly },
                        set: { performOptimisticMenuBarIconOnly($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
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

                if !(menuBarIconOnlyOptimistic ?? coordinator.menuBarIconOnly) {
                    SettingsDemoTokens.separator.frame(height: 1)
                    menuBarReorderableCardsSection
                }
            }
        }
    }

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

// MARK: - 刷新间隔 (C160)

/// 刷新间隔选择: 预设 3 / 6 分钟, 其余合法值经「自定义」输入 (1–1440 整数分钟).
/// 自定义值默认只以「X 分钟 + 编辑」只读呈现, 只有用户点击分段或「编辑」后才渲染
/// 并聚焦输入框 —— 避免设置窗口打开时输入框被系统当作初始焦点 (C160).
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
        HStack(spacing: 8) {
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
                accessibilityHintText: "选择自动刷新间隔"
            )
            if customEditing {
                TextField("", text: $customText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 56)
                    .focused($customFocused)
                    .onAppear { customFocused = true }
                    .onSubmit { commitCustom(leavingField: false) }
                    .onChange(of: customText) { _, next in
                        let digits = next.filter { $0.isASCII && $0.isNumber }
                        if digits != next { customText = digits }
                    }
                Text("分钟")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .fixedSize()
            } else if !isPreset {
                Text("\(minutes) 分钟")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .fixedSize()
                Button("编辑") { beginCustomEditing() }
                    .fluentButton(.link)
            }
        }
        .onAppear { customText = String(minutes) }
        .onChange(of: minutes) { _, next in
            if !customFocused { customText = String(next) }
        }
        // C167: 焦点离开输入框 (点别处 / 切走窗口) 同样提交, 与 Windows `change` 同语义;
        // 选预设时输入框先被收起 (customEditing 已为 false), 这里不会再写一次.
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

    /// 回车或焦点离开时提交. 非法值回到当前生效值: 回车时留在输入框便于改正, 焦点离开时收起,
    /// 不留下「看起来已保存」的未保存数字; 值未变不重写配置, 避免无谓重启刷新计时 (C167).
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
