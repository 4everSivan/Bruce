import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 四主题材质底纹背景

/// Token 用量卡四主题专属静态浅色材质底纹 (design/03 规则 33 · C295).
/// 仅依据 `DashboardThemeShape.HeroBackdrop` 枚举分支，零主题名判断、零动画零模糊，
/// 统一施以底部渐隐遮罩（非 Nothing 同步施加极细左右缘羽化），只衬托上半区 Hero 与四格细分，不干扰月度与热力图。
struct UsageHeroBackdropView: View {
    let style: DashboardThemeShape.HeroBackdrop
    let tint: Color
    let glow: Color

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            glowLayer
            patternLayer
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: verticalFadeStart),
                    .init(color: .clear, location: verticalFadeEnd),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var verticalFadeStart: CGFloat {
        switch style {
        case .dotGrid: 0.42
        case .opticalHairlineGrid: 0.22
        case .brushedMicroRules: 0.24
        case .washiLinenWeave: 0.26
        }
    }

    private var verticalFadeEnd: CGFloat {
        style == .dotGrid ? 0.88 : 0.84
    }

    @ViewBuilder
    private var glowLayer: some View {
        switch style {
        case .dotGrid:
            EmptyView()
        case .opticalHairlineGrid:
            // 原生 Liquid Glass: 极淡顶部光学折射垂向高光，无角落色斑
            LinearGradient(
                stops: [
                    .init(color: glow, location: 0.0),
                    .init(color: glow.opacity(0.30), location: 0.28),
                    .init(color: .clear, location: 0.60),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .brushedMicroRules:
            // 石墨: 极克制顶部阳极金属垂向柔光，严格纯中性灰
            LinearGradient(
                stops: [
                    .init(color: glow, location: 0.0),
                    .init(color: .clear, location: 0.48),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .washiLinenWeave:
            // 松绿: 极淡顶部松雾自然垂向浸润，无角落雷达光斑
            LinearGradient(
                stops: [
                    .init(color: glow, location: 0.0),
                    .init(color: glow.opacity(0.32), location: 0.30),
                    .init(color: .clear, location: 0.62),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    @ViewBuilder
    private var patternLayer: some View {
        if style == .dotGrid {
            patternCanvas
        } else {
            patternCanvas
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.05),
                            .init(color: .black, location: 0.95),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
        }
    }

    private var patternCanvas: some View {
        Canvas { ctx, size in
            guard size.width > 0, size.height > 0 else { return }
            switch style {
            case .dotGrid:
                let spacing: CGFloat = 16
                let cols = Int(size.width / spacing) + 1
                let rows = Int(size.height / spacing) + 1
                for col in 0..<cols {
                    for row in 0..<rows {
                        let x = spacing / 2 + CGFloat(col) * spacing
                        let y = spacing / 2 + CGFloat(row) * spacing
                        let dot = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                        ctx.fill(Path(ellipseIn: dot), with: .color(tint))
                    }
                }

            case .opticalHairlineGrid:
                // 原生: 24pt 对称精密光学 0.5pt 发丝微格 (对齐半像素，零十字噪点)
                let pitch: CGFloat = 24
                let remainderX = size.width.truncatingRemainder(dividingBy: pitch)
                let startX = remainderX > 0 ? remainderX / 2 : pitch / 2
                var path = Path()
                var x = startX
                while x < size.width {
                    let snappedX = floor(x) + 0.5
                    path.move(to: CGPoint(x: snappedX, y: 0))
                    path.addLine(to: CGPoint(x: snappedX, y: size.height))
                    x += pitch
                }
                var y: CGFloat = 18
                while y < size.height {
                    let snappedY = floor(y) + 0.5
                    path.move(to: CGPoint(x: 0, y: snappedY))
                    path.addLine(to: CGPoint(x: size.width, y: snappedY))
                    y += pitch
                }
                ctx.stroke(path, with: .color(tint), lineWidth: 0.5)

            case .brushedMicroRules:
                // 石墨: 7pt 精密水平阳极拉丝 0.5pt 微纹 (纯中性灰，德系硬件表面质感)
                let pitch: CGFloat = 7
                var path = Path()
                var y: CGFloat = 6
                while y < size.height {
                    let snappedY = floor(y) + 0.5
                    path.move(to: CGPoint(x: 0, y: snappedY))
                    path.addLine(to: CGPoint(x: size.width, y: snappedY))
                    y += pitch
                }
                ctx.stroke(path, with: .color(tint), lineWidth: 0.5)

            case .washiLinenWeave:
                // 松绿: 16×7.5pt 交错和纸亚麻微织纹 (自然长短交替纤丝，无同心弧线)
                let colPitch: CGFloat = 16
                let rowPitch: CGFloat = 7.5
                let cols = Int(size.width / colPitch) + 2
                let rows = Int(size.height / rowPitch) + 1
                var path = Path()
                for row in 0..<rows {
                    let y = floor(5 + CGFloat(row) * rowPitch) + 0.5
                    let rowOffset: CGFloat = (row % 2 == 0) ? 4 : (4 + colPitch / 2)
                    for col in 0..<cols {
                        let x = rowOffset + CGFloat(col) * colPitch
                        guard x < size.width + 6 else { continue }
                        let length: CGFloat = ((row + col) % 2 == 0) ? 4.2 : 2.4
                        path.move(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x + length, y: y))
                    }
                }
                ctx.stroke(
                    path,
                    with: .color(tint),
                    style: StrokeStyle(lineWidth: 0.65, lineCap: .round)
                )
            }
        }
        .opacity(patternOpacity)
    }

    private var patternOpacity: Double {
        switch style {
        case .dotGrid:
            return 0.13
        case .opticalHairlineGrid:
            return colorScheme == .dark ? 0.085 : 0.075
        case .brushedMicroRules:
            return colorScheme == .dark ? 0.060 : 0.052
        case .washiLinenWeave:
            return colorScheme == .dark ? 0.105 : 0.092
        }
    }
}
