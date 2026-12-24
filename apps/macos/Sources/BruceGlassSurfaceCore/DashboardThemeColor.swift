import Foundation

/// 看板当前的明暗外观.
public enum DashboardAppearance: String, Equatable, Sendable, CaseIterable {
    case light
    case dark
}

/// 一个 sRGB 颜色值.
///
/// 核心模块只保存数值, 不引入 SwiftUI `Color` 或 AppKit `NSColor`, 主题表因此可以直接单测.
public struct DashboardColorToken: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// `0xRRGGBB` 写法.
    public init(_ hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// 解析 6 位 `#RRGGBB`; 非法输入返回 nil.
    public init?(hexString: String) {
        let digits = hexString.hasPrefix("#") ? hexString.dropFirst() : hexString[...]
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(value)
    }

    public static let clear = Self(0x000000, alpha: 0)

    /// 在原有不透明度上再乘一个系数.
    public func opacity(_ factor: Double) -> Self {
        Self(red: red, green: green, blue: blue, alpha: alpha * factor)
    }

    /// 叠在不透明底色 `background` 上之后的实际颜色.
    public func composited(over background: Self) -> Self {
        func mix(_ top: Double, _ bottom: Double) -> Double { top * alpha + bottom * (1 - alpha) }
        return Self(
            red: mix(red, background.red),
            green: mix(green, background.green),
            blue: mix(blue, background.blue)
        )
    }

    /// WCAG 相对亮度 (忽略不透明度).
    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 对比度; 半透明颜色须先用 `composited(over:)` 叠到底色上.
    public func contrast(with other: Self) -> Double {
        let (high, low) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (high + 0.05) / (low + 0.05)
    }

    /// sRGB 色度 (`max(R,G,B) - min(R,G,B)`), 用于校验石墨主题保持中性单色无彩噪.
    public var chroma: Double {
        max(red, max(green, blue)) - min(red, min(green, blue))
    }
}

/// 主题里的一个颜色: 浅 / 深两值, 或系统语义色.
public enum DashboardThemeColor: Equatable, Sendable {
    /// 系统语义色, 由 SwiftUI 按当前外观解析. 只有 Nothing 沿用, 保持其历史外观.
    public enum SystemInk: Equatable, Sendable {
        case primary
        case secondary
        case orange
    }

    case fixed(light: DashboardColorToken, dark: DashboardColorToken)
    case system(SystemInk, opacity: Double)

    public static let clear = Self.fixed(light: .clear, dark: .clear)

    /// 浅色与深色各给一个 `0xRRGGBB`.
    public static func hex(_ light: UInt32, _ dark: UInt32) -> Self {
        .fixed(light: DashboardColorToken(light), dark: DashboardColorToken(dark))
    }

    /// 浅色用黑、深色用白, 各自取不透明度.
    public static func overlay(_ light: Double, _ dark: Double) -> Self {
        .fixed(
            light: DashboardColorToken(0x000000, alpha: light),
            dark: DashboardColorToken(0xFFFFFF, alpha: dark)
        )
    }

    public func opacity(_ light: Double, _ dark: Double) -> Self {
        switch self {
        case let .fixed(lightToken, darkToken):
            .fixed(light: lightToken.opacity(light), dark: darkToken.opacity(dark))
        case let .system(ink, opacity):
            // 系统语义色没有分明暗的不透明度, 两值必须一致.
            .system(ink, opacity: opacity * light)
        }
    }

    public func opacity(_ factor: Double) -> Self { opacity(factor, factor) }

    /// 当前外观下的固定色值; 系统语义色没有固定值, 返回 nil.
    public func token(for appearance: DashboardAppearance) -> DashboardColorToken? {
        guard case let .fixed(light, dark) = self else { return nil }
        return appearance == .dark ? dark : light
    }
}
