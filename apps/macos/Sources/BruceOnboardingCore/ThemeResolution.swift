import Foundation

// MARK: - InterfaceStylePreference

/// 看板界面风格 (design/03 规则 27 / 33): Nothing 为默认, 另有原生、石墨、松绿.
/// 经典与旧版液态玻璃已退役 (C271), 磁盘上遗留的 `classic` / `liquidGlass`
/// 与未知值都不能解码为可选项, 也不映射到「原生」.
public enum InterfaceStylePreference: String, Codable, Equatable, Sendable, CaseIterable {
    case nothing
    case native
    case graphite
    case pine
}

// MARK: - ResolvedTheme

/// 运行时已解析的主题, 恒可安全驱动渲染.
public struct ResolvedTheme: Equatable, Sendable {
    public let interfaceStyle: InterfaceStylePreference

    public init(interfaceStyle: InterfaceStylePreference = .nothing) {
        self.interfaceStyle = interfaceStyle
    }

    /// 默认主题.
    public static let nothing = ResolvedTheme()
}

// MARK: - ThemeResolution

/// 纯函数主题解析: 未选择时为 Nothing.
public enum ThemeResolution: Sendable {
    /// - Parameter interfaceStyle: 磁盘存储的界面风格; 旧值与未知值在解码时已变为 nil.
    public static func resolve(
        interfaceStyle: InterfaceStylePreference?
    ) -> ResolvedTheme {
        ResolvedTheme(interfaceStyle: interfaceStyle ?? .nothing)
    }
}
