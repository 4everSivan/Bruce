import Foundation

// MARK: - AppearancePreference

/// 应用外观偏好. system 跟随系统; 持久化为 rawValue 字符串.
public enum AppearancePreference: String, Codable, Equatable, Sendable, CaseIterable {
    case system
    case light
    case dark

    /// 面板底栏外观按钮的循环顺序, 与设置中心分段选择器一致:
    /// 跟随系统 -> 浅色 -> 深色 -> 跟随系统. 以 `allCases` (声明顺序)
    /// 为准, 保证循环顺序与选项集合永不脱节.
    public var next: AppearancePreference {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return all[0] }
        return all[(index + 1) % all.count]
    }
}

// MARK: - MotionPreference

/// 全局界面动效偏好 (C145). system 跟随系统「减弱动态效果」; always 始终播放
/// (忽略系统设置, 供本机开启减弱动态效果但希望看到应用内动效的用户显式 opt-in);
/// never 始终不播放. 持久化为 rawValue 字符串.
public enum MotionPreference: String, Codable, Equatable, Sendable, CaseIterable {
    case system
    case always
    case never

    /// 唯一裁决点: 是否抑制动效. 只此一处组合应用偏好与系统值,
    /// 调用方不得自行展开判定, 否则双端语义会漂移.
    public func suppressesMotion(systemReduceMotion: Bool) -> Bool {
        switch self {
        case .system: return systemReduceMotion
        case .always: return false
        case .never: return true
        }
    }
}

// MARK: - OnboardingConfiguration

/// 非敏感配置. 持久化到 Application Support/Bruce/config/onboarding-v1.json.
public struct OnboardingConfiguration: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 3
    public static let currentWelcomeVersion = 1

    public var schemaVersion: Int
    public var selectedModules: Set<String>
    public var consentVersion: Int?
    /// 首次启动欢迎向导完成版本 (T22, 10-首次启动欢迎与引导向导 §4.2 R1).
    /// nil 表示未记录; 旧版本已同时完成 consentVersion 与 keychainAccessConfigured 的存量用户平滑免打扰.
    public var welcomeCompletedVersion: Int?
    /// 菜单栏指标 rawValue 有序列表. nil 使用应用默认值.
    public var menuBarMetrics: [String]?
    /// 菜单栏是否仅显示图标 (隐藏文字指标). nil/false 表示显示指标.
    public var menuBarIconOnly: Bool?
    /// 订阅 provider 配置, 键为 SubscriptionProviderID rawValue.
    /// v1 配置文件无此键, 加载时按缺省 (全部未配置) 处理.
    public var subscriptionProviders: [String: SubscriptionProviderConfiguration]
    /// 仅保存分组配置；实际启用保护还要求采集链路接入专用代理门禁。
    public var egressGroups: EgressCountryGroups
    // T58 (R5.1/R5.2): macOS 手动改价 pricingOverrides 已退役；旧配置文件中的遗留键由
    // JSONDecoder 按未知键静默忽略，写盘时不再输出。
    /// 月度账单与 Coding Plan 用户计费偏好 (T58, design/18 R6.1)。
    public var billingPreferences: BillingUserPreferences?
    /// 自动刷新间隔 (分钟). nil (含 JSON 显式 null) 表示使用默认 30 分钟.
    /// 合法区间见 `refreshIntervalRange`; 3 / 6 为设置页预设, 其余值经「自定义」输入 (C160).
    public var refreshIntervalMinutes: Int?
    /// 外观偏好. nil (含 JSON 显式 null 或非法值) 表示跟随系统.
    public var appearanceMode: AppearancePreference?
    /// 看板界面风格. nil 表示未选择 (含缺键与无法识别的旧值), 由 ThemeResolution 解析为 Nothing.
    public var interfaceStyle: InterfaceStylePreference?
    /// 订阅 provider 展示顺序 (rawValue 列表). nil 表示使用 CaseIterable 默认顺序;
    /// 用户在设置页调整顺序后写入. 仅包含已添加的 provider.
    public var subscriptionProviderOrder: [String]?
    /// 全局快捷键 (打开/关闭仪表盘). nil (含 JSON 显式 null) 表示未设置, 不劫持任何键.
    public var dashboardHotkey: GlobalHotkey?
    /// 统一的 Keychain 访问配置.
    /// 只保存授权状态和外部来源白名单, 不保存系统密码或任何凭证内容.
    public var keychainAccess: KeychainAccessConfiguration
    /// 旧调用方兼容属性. 生产逻辑应使用 KeychainAccessPolicy.
    public var keychainAccessConfigured: Bool {
        get { keychainAccess.bruceStoreReady }
        set {
            keychainAccess.bruceStoreConfigured = newValue
            keychainAccess.bruceStoreStorageVersion = newValue
                ? KeychainAccessConfiguration.currentBruceStoreStorageVersion : 0
        }
    }
    // C209: 「系统通知/额度预警气泡」与「锁屏暂停订阅刷新」配置键已退役,
    // 预警气泡与锁屏订阅抑制为恒开默认行为, 不再持久化开关
    // (旧配置文件中的遗留键由 JSONDecoder 按未知键忽略).
    /// 全局界面动效偏好 (C145). nil 表示跟随系统.
    public var motionPreference: MotionPreference?
    /// 是否开启开机自启动 (12-开机自启动.md, T25). nil 表示未显式配置，以系统真实状态为准.
    public var launchAtLogin: Bool?

    /// 默认自动刷新间隔 (分钟).
    public static let defaultRefreshIntervalMinutes = 30
    /// 设置页分段选择器预置的刷新间隔 (分钟); 其余合法值经「自定义」输入 (C160).
    public static let presetRefreshIntervalMinutes: [Int] = [3, 6]
    /// 自定义刷新间隔的合法区间 (分钟), 与 Windows `refresh_interval_secs` 的 60–86400 秒钳制一致 (C160).
    public static let refreshIntervalRange: ClosedRange<Int> = 1...1440

    /// 解析设置页「自定义」刷新间隔输入 (C167): 去首尾空白后须全为 ASCII 数字且落在
    /// `refreshIntervalRange` 内, 否则 nil (调用方回到当前生效值, 不写盘).
    public static func customRefreshIntervalMinutes(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(trimmed),
              refreshIntervalRange.contains(value) else {
            return nil
        }
        return value
    }

    /// 解析后的刷新间隔: nil 或超出合法区间的值一律回落默认 30 分钟.
    public var resolvedRefreshIntervalMinutes: Int {
        guard let value = refreshIntervalMinutes,
              Self.refreshIntervalRange.contains(value) else {
            return Self.defaultRefreshIntervalMinutes
        }
        return value
    }

    /// 解析后的外观偏好: nil 一律回落跟随系统.
    public var resolvedAppearanceMode: AppearancePreference {
        appearanceMode ?? .system
    }

    /// 解析后的全局动效偏好: nil (含 JSON 显式 null 或非法值) 一律回落跟随系统.
    public var resolvedMotionPreference: MotionPreference {
        motionPreference ?? .system
    }

    /// 解析后的全局快捷键: nil 一律回落未设置.
    public var resolvedDashboardHotkey: GlobalHotkey? {
        dashboardHotkey
    }

    /// 判定当前配置在启动时是否应自动弹出首次启动欢迎向导 (T22, 10-首次启动欢迎与引导向导 §4.2 R1).
    /// - 已记录 `welcomeCompletedVersion >= currentWelcomeVersion` 时返回 false;
    /// - 存量老用户平滑免打扰: `welcomeCompletedVersion == nil` 但已同时满足
    ///   `consentVersion == requiredConsentVersion` 与 `keychainAccessConfigured == true` 时返回 false;
    /// - 其余情况 (全新首次启动或尚未完成基础授权) 返回 true.
    public func shouldPresentWelcomeOnStartup(
        requiredConsentVersion: Int = 1
    ) -> Bool {
        WelcomeGate.shouldPresent(
            welcomeCompletedVersion: welcomeCompletedVersion,
            consentConfirmed: consentVersion == requiredConsentVersion,
            keychainAccessConfigured: keychainAccessConfigured
        )
    }

    /// 静态入口: 当配置文件尚不存在 (`configuration == nil`) 时为全新安装, 返回 true.
    public static func shouldPresentWelcomeOnStartup(
        configuration: OnboardingConfiguration?,
        requiredConsentVersion: Int = 1
    ) -> Bool {
        guard let configuration else { return true }
        return configuration.shouldPresentWelcomeOnStartup(
            requiredConsentVersion: requiredConsentVersion
        )
    }

    /// 运行态主题: 未选择或磁盘上是已退役 / 未知值时为 Nothing.
    public var resolvedTheme: ResolvedTheme {
        ThemeResolution.resolve(interfaceStyle: interfaceStyle)
    }

    public init(
        schemaVersion: Int = OnboardingConfiguration.currentSchemaVersion,
        selectedModules: Set<String> = [],
        consentVersion: Int? = nil,
        welcomeCompletedVersion: Int? = nil,
        menuBarMetrics: [String]? = nil,
        menuBarIconOnly: Bool? = nil,
        subscriptionProviders: [String: SubscriptionProviderConfiguration] = [:],
        egressGroups: EgressCountryGroups = EgressCountryGroups(),
        billingPreferences: BillingUserPreferences? = nil,
        refreshIntervalMinutes: Int? = nil,
        appearanceMode: AppearancePreference? = nil,
        interfaceStyle: InterfaceStylePreference? = nil,
        subscriptionProviderOrder: [String]? = nil,
        dashboardHotkey: GlobalHotkey? = nil,
        keychainAccessConfigured: Bool = false,
        keychainAccess: KeychainAccessConfiguration? = nil,
        motionPreference: MotionPreference? = nil,
        launchAtLogin: Bool? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.selectedModules = selectedModules
        self.consentVersion = consentVersion
        self.welcomeCompletedVersion = welcomeCompletedVersion
        self.menuBarMetrics = menuBarMetrics
        self.menuBarIconOnly = menuBarIconOnly
        self.subscriptionProviders = subscriptionProviders
        self.egressGroups = egressGroups
        self.billingPreferences = billingPreferences
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.appearanceMode = appearanceMode
        self.interfaceStyle = interfaceStyle
        self.subscriptionProviderOrder = subscriptionProviderOrder
        self.dashboardHotkey = dashboardHotkey
        self.keychainAccess = keychainAccess ?? KeychainAccessConfiguration(
            bruceStoreConfigured: keychainAccessConfigured
        )
        self.motionPreference = motionPreference
        self.launchAtLogin = launchAtLogin
    }
    /// 自定义解码: 旧版本配置缺失的键一律回落缺省, 不因新增字段拒绝加载.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        selectedModules = try container.decodeIfPresent(Set<String>.self, forKey: .selectedModules) ?? []
        consentVersion = try container.decodeIfPresent(Int.self, forKey: .consentVersion)
        welcomeCompletedVersion = try container.decodeIfPresent(Int.self, forKey: .welcomeCompletedVersion)
        menuBarMetrics = try container.decodeIfPresent([String].self, forKey: .menuBarMetrics)
        menuBarIconOnly = try container.decodeIfPresent(Bool.self, forKey: .menuBarIconOnly)
        subscriptionProviders = try container.decodeIfPresent(
            [String: SubscriptionProviderConfiguration].self,
            forKey: .subscriptionProviders
        ) ?? [:]
        if container.contains(.egressGroups) {
            // 显式 null 或损坏不能解释为未分组。
            egressGroups = try container.decode(EgressCountryGroups.self, forKey: .egressGroups)
        } else {
            egressGroups = EgressCountryGroups()
        }
        // T58 (R5.2): 遗留 pricingOverrides 键静默忽略；新增 billingPreferences 缺失回落 nil。
        billingPreferences = try container.decodeIfPresent(
            BillingUserPreferences.self,
            forKey: .billingPreferences
        )
        // 显式 null 与缺键一样按 nil (默认 30 分钟) 处理
        refreshIntervalMinutes = try container.decodeIfPresent(
            Int.self, forKey: .refreshIntervalMinutes
        )
        // 非法字符串与缺键一样按 nil (跟随系统) 处理
        appearanceMode = try? container.decodeIfPresent(
            AppearancePreference.self, forKey: .appearanceMode
        )
        // 非法字符串与缺键一样按 nil (由 ThemeResolution 回落)
        interfaceStyle = try? container.decodeIfPresent(
            InterfaceStylePreference.self, forKey: .interfaceStyle
        )
        // 旧配置缺该键或显式 null 一律按 nil, 不因新增字段拒绝加载
        subscriptionProviderOrder = try container.decodeIfPresent(
            [String].self, forKey: .subscriptionProviderOrder
        )
        // 旧配置缺该键或显式 null 一律按 nil, 不因新增字段拒绝加载
        dashboardHotkey = try container.decodeIfPresent(
            GlobalHotkey.self, forKey: .dashboardHotkey
        )
        // 新配置存在但损坏时必须 default-deny, 不回退到旧布尔值.
        if container.contains(.keychainAccess) {
            keychainAccess = (try? container.decodeIfPresent(
                KeychainAccessConfiguration.self, forKey: .keychainAccess
            )) ?? KeychainAccessConfiguration()
        } else {
            // 兼容旧配置: 保留旧布尔值供迁移/展示, 但缺少 setup marker 时
            // 不开放自动 Bruce Store 访问.
            keychainAccess = KeychainAccessConfiguration(
                bruceStoreConfigured: try container.decodeIfPresent(
                    Bool.self, forKey: .keychainAccessConfigured
                ) ?? false,
                // The legacy boolean predates the explicit setup marker.
                bruceStoreStorageVersion: 0
            )
        }
        // C209: 旧配置中的 systemNotificationsEnabled / pauseSubscriptionRefreshOnScreenLock
        // 遗留键按未知键忽略, 不再读取; 预警气泡与锁屏订阅抑制恒开.
        // 全局动效偏好: 旧配置缺该键 (或值非法) 一律回落跟随系统 (C145).
        motionPreference = (try? container.decodeIfPresent(
            MotionPreference.self, forKey: .motionPreference
        )) ?? nil
        // 开机自启动偏好: 旧配置缺该键时按 nil 处理 (T25).
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case selectedModules
        case consentVersion
        case welcomeCompletedVersion
        case menuBarMetrics
        case menuBarIconOnly
        case subscriptionProviders
        case egressGroups
        case billingPreferences
        case refreshIntervalMinutes
        case appearanceMode
        case interfaceStyle
        case subscriptionProviderOrder
        case dashboardHotkey
        case keychainAccess
        case keychainAccessConfigured
        case motionPreference
        case launchAtLogin
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(selectedModules, forKey: .selectedModules)
        try container.encodeIfPresent(consentVersion, forKey: .consentVersion)
        try container.encodeIfPresent(welcomeCompletedVersion, forKey: .welcomeCompletedVersion)
        try container.encodeIfPresent(menuBarMetrics, forKey: .menuBarMetrics)
        try container.encodeIfPresent(menuBarIconOnly, forKey: .menuBarIconOnly)
        try container.encode(subscriptionProviders, forKey: .subscriptionProviders)
        try container.encode(egressGroups, forKey: .egressGroups)
        try container.encodeIfPresent(billingPreferences, forKey: .billingPreferences)
        try container.encodeIfPresent(
            refreshIntervalMinutes, forKey: .refreshIntervalMinutes
        )
        try container.encodeIfPresent(appearanceMode, forKey: .appearanceMode)
        try container.encodeIfPresent(interfaceStyle, forKey: .interfaceStyle)
        try container.encodeIfPresent(
            subscriptionProviderOrder, forKey: .subscriptionProviderOrder
        )
        try container.encodeIfPresent(dashboardHotkey, forKey: .dashboardHotkey)
        try container.encode(keychainAccess, forKey: .keychainAccess)
        try container.encodeIfPresent(motionPreference, forKey: .motionPreference)
        try container.encodeIfPresent(launchAtLogin, forKey: .launchAtLogin)
    }
}
