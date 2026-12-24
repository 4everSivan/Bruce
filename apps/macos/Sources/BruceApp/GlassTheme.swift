import AppKit
import BruceOnboardingCore
import SwiftUI

// MARK: - Shared color helpers

extension Color {
    /// 解析 6 位 #RRGGBB 颜色; 非法输入稳定回退为黑色.
    init(hex: String) {
        var text = hex
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        guard text.count == 6, let value = UInt64(text, radix: 16) else {
            self = .black
            return
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }

    /// 按系统配色模式返回明暗两套颜色.
    static func adaptive(light: Color, dark: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(isDark ? dark : light)
        })
    }
}

// MARK: - 界面风格文案

extension InterfaceStylePreference {
    /// 设置中心与首次引导共用的名称.
    var displayName: String {
        switch self {
        case .nothing: "Nothing"
        case .native: "原生"
        case .graphite: "石墨"
        case .pine: "松绿"
        }
    }

    /// 首次引导选项卡上的一句说明.
    var summary: String {
        switch self {
        case .nothing: "点阵与等宽字"
        case .native: "系统玻璃与蓝"
        case .graphite: "黑白灰实色"
        case .pine: "松绿与圆体字"
        }
    }
}

// MARK: - 主题环境

/// 看板的已解析主题. 只由看板根视图注入; 设置、引导与预警气泡不注入, 恒为默认的 Nothing.
private struct BruceResolvedThemeKey: EnvironmentKey {
    static let defaultValue = ResolvedTheme.nothing
}

extension EnvironmentValues {
    var BruceResolvedTheme: ResolvedTheme {
        get { self[BruceResolvedThemeKey.self] }
        set { self[BruceResolvedThemeKey.self] = newValue }
    }
}
