import SwiftUI

/// C183 德系包豪斯单轨星规图标 (设置页菜单栏实时预览与首次启动欢迎向导右侧预览共用).
///
/// 通过 `Animatable` 对 `ratio` 插值, 当外部包裹 `animation` 时弧线与轨道卫星同步沿圆周平滑滑行.
struct MenuBarOrbitGauge: View, @MainActor Animatable {
    /// 剩余额度比例 (0...1).
    var ratio: Double
    /// 当前仿真菜单栏底色是否为浅色.
    let isLight: Bool
    /// 图标尺寸 (默认 16pt).
    var size: CGFloat = 16

    var animatableData: Double {
        get { ratio }
        set { ratio = newValue }
    }

    private var clampedRatio: Double {
        guard ratio.isFinite else { return 0.68 }
        return max(0.0, min(1.0, ratio))
    }

    private var orbitColor: Color {
        if clampedRatio < 0.20 {
            return isLight
                ? Color(red: 0.86, green: 0.15, blue: 0.15)
                : Color(red: 1.0, green: 0.27, blue: 0.23)
        } else if clampedRatio <= 0.50 {
            return isLight
                ? Color(red: 0.85, green: 0.47, blue: 0.02)
                : Color(red: 1.0, green: 0.72, blue: 0.0)
        } else {
            return isLight
                ? Color(red: 0.08, green: 0.50, blue: 0.24)
                : Color(red: 0.19, green: 0.82, blue: 0.35)
        }
    }

    private var trackColor: Color {
        isLight ? Color.black.opacity(0.18) : Color.white.opacity(0.22)
    }

    var body: some View {
        let scale = size / 16.0
        let orbitRadius: CGFloat = 6.4 * scale
        let lineWidth: CGFloat = 1.4 * scale
        let angleRad = (clampedRatio * 360.0 - 90.0) * .pi / 180.0
        let satOffsetX = orbitRadius * cos(angleRad)
        let satOffsetY = orbitRadius * sin(angleRad)

        ZStack {
            Circle()
                .stroke(trackColor, lineWidth: lineWidth)
                .frame(width: orbitRadius * 2, height: orbitRadius * 2)

            Circle()
                .trim(from: 0, to: CGFloat(clampedRatio))
                .stroke(orbitColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: orbitRadius * 2, height: orbitRadius * 2)

            Circle()
                .fill(orbitColor)
                .frame(width: 3.6 * scale, height: 3.6 * scale)
                .offset(x: satOffsetX, y: satOffsetY)

            Circle()
                .fill(isLight ? Color(white: 0.96) : Color.white)
                .frame(width: 1.5 * scale, height: 1.5 * scale)
                .offset(x: satOffsetX, y: satOffsetY)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
