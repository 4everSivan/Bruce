import BruceAppCore
import SwiftUI

// MARK: - 40pt 品牌徽章右下角国旗/告警统一角标 (C284 · design/11 §3.2)

/// 14pt 柔化圆形国旗角标视觉参数 (定稿方案 E: flag_circle · br · soft).
enum EgressFlagCornerBadgeMetrics {
    /// 国旗圆标直径 (pt).
    static let diameter: CGFloat = 14
    /// `destinationOut` 透空环单侧宽度 (pt); 透空圆直径 = diameter + 2 * cutoutHalo = 18pt.
    static let cutoutHalo: CGFloat = 2
    /// 相对 40pt 徽章右下角的溢出偏移 (pt); 透空圆偏移 = cornerOutset + cutoutHalo = 5pt, 严格同心.
    static let cornerOutset: CGFloat = 3
    /// 柔化滤镜参数: 抑制深色模式与克制色系下的高饱和刺眼感.
    static let softSaturation: Double = 0.68
    static let softContrast: Double = 0.93
    /// 圆形内描边线宽 (pt), 防止浅色国旗 (如 JP/SG) 在白底发虚或在深底过曝.
    static let rimLineWidth: CGFloat = 0.75
}

/// 40pt 品牌徽章右下角统一角标修饰器:
/// - `.issue`: 复用既有 `IssueBadge` 橙色 `!` 角标 (告警优先级最高);
/// - `.countryFlag`: 以同心 `destinationOut` 透空环叠加 14pt 柔化圆形国旗, 悬停展示脱敏 IP;
/// - `.none`: 原样透传, 零额外离屏合成开销.
struct ProviderLogoCornerBadge: ViewModifier {
    let badge: EgressLogoCornerBadge
    let size: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        switch badge {
        case .none:
            content
        case .issue:
            content.modifier(IssueBadge(isActive: true, size: size))
        case let .countryFlag(countryCode, tooltip):
            let diameter = EgressFlagCornerBadgeMetrics.diameter
            let halo = EgressFlagCornerBadgeMetrics.cutoutHalo
            let outset = EgressFlagCornerBadgeMetrics.cornerOutset
            content
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .frame(width: diameter + halo * 2, height: diameter + halo * 2)
                        .offset(x: outset + halo, y: outset + halo)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .overlay(alignment: .bottomTrailing) {
                    EgressCircularFlagView(countryCode: countryCode, diameter: diameter)
                        .offset(x: outset, y: outset)
                        .help(tooltip)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("出口国家 \(countryCode)")
                        .accessibilityValue(tooltip)
                }
        }
    }
}

// MARK: - 14pt 柔化圆形国旗视图

/// 设置页专用: 柔化圆形国旗 + 可选右下角橙色 `!` 告警角标 (C288).
/// 用于出口校验通道国旗、左栏出口校验叠层国旗以及路线弹层菜单项.
struct EgressCircularFlagWithStatusView: View {
    let countryCode: String
    var diameter: CGFloat = 15
    var hasIssue: Bool = false

    private var badgeDiameter: CGFloat { max(9, round(diameter * 0.52)) }

    var body: some View {
        if hasIssue {
            let halo: CGFloat = 1.6
            let outset: CGFloat = 2.5
            EgressCircularFlagView(countryCode: countryCode, diameter: diameter)
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .frame(width: badgeDiameter + halo * 2, height: badgeDiameter + halo * 2)
                        .offset(x: outset + halo, y: outset + halo)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .overlay(alignment: .bottomTrailing) {
                    SettingsIssueBadgeCircle(diameter: badgeDiameter)
                        .offset(x: outset, y: outset)
                }
        } else {
            EgressCircularFlagView(countryCode: countryCode, diameter: diameter)
        }
    }
}

/// 设置页左栏 24pt 品牌徽章右下角统一槽位 (C288):
/// - `.protectedOK`: 同心透空环 + 12pt 柔化圆形国旗;
/// - `.failed`: 同心透空环 + 12pt 1:1 仪表盘橙底深墨 `!` 角标;
/// - `.direct`: 原样透传.
struct SettingsProviderCornerBadgeModifier: ViewModifier {
    let egressState: SubscriptionServiceEgressState
    var badgeDiameter: CGFloat = 12

    @ViewBuilder
    func body(content: Content) -> some View {
        switch egressState {
        case .direct:
            content
        case let .protectedOK(countryCode, tooltip):
            let halo: CGFloat = 2
            let outset: CGFloat = 3
            content
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .frame(width: badgeDiameter + halo * 2, height: badgeDiameter + halo * 2)
                        .offset(x: outset + halo, y: outset + halo)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .overlay(alignment: .bottomTrailing) {
                    EgressCircularFlagView(countryCode: countryCode, diameter: badgeDiameter)
                        .offset(x: outset, y: outset)
                        .help(tooltip)
                }
        case let .failed(_, title, detail):
            let halo: CGFloat = 2
            let outset: CGFloat = 3
            content
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .frame(width: badgeDiameter + halo * 2, height: badgeDiameter + halo * 2)
                        .offset(x: outset + halo, y: outset + halo)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .overlay(alignment: .bottomTrailing) {
                    SettingsIssueBadgeCircle(diameter: badgeDiameter)
                        .offset(x: outset, y: outset)
                        .help("\(title) · \(detail)")
                }
        }
    }
}

/// 14pt 圆形柔化微国旗: 常用出口国家用 CoreGraphics/Canvas 精绘矢量, 其余 ISO 国家回退圆形裁切柔化 Emoji.
/// 不依赖主题名分支, 仅随系统明暗外观微调亮度与内描边对比度 (T50).
struct EgressCircularFlagView: View {
    let countryCode: String
    var diameter: CGFloat = EgressFlagCornerBadgeMetrics.diameter

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        artworkLayer
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())
            .saturation(EgressFlagCornerBadgeMetrics.softSaturation)
            .contrast(EgressFlagCornerBadgeMetrics.softContrast)
            .brightness(colorScheme == .dark ? -0.05 : -0.02)
            .overlay {
                Circle()
                    .strokeBorder(
                        colorScheme == .dark
                            ? Color.white.opacity(0.20)
                            : Color.black.opacity(0.14),
                        lineWidth: EgressFlagCornerBadgeMetrics.rimLineWidth
                    )
            }
            .contentShape(Circle())
    }

    @ViewBuilder
    private var artworkLayer: some View {
        switch EgressFlagBadgePolicy.artwork(for: countryCode) {
        case let .vector(country):
            EgressVectorFlagCanvas(country: country)
        case let .emoji(flag):
            Text(flag)
                .font(.system(size: diameter * 1.38))
                .lineLimit(1)
                .fixedSize()
                .frame(width: diameter, height: diameter)
        case .none:
            Circle().fill(Color.secondary.opacity(0.25))
        }
    }
}

// MARK: - 常用国家精绘矢量国旗 Canvas

/// 针对圆形微角标 (14pt) 优化构图的矢量国旗绘制器.
///
/// 相比将 4:3 国旗生硬截方, 本绘制器在正方形画布内略微收敛角部元素 (如 US 星区、SG 新月、TW 青天),
/// 使 14pt 圆形裁切后核心识别符号完整、居中且边缘锐利.
private struct EgressVectorFlagCanvas: View {
    let country: EgressFlagArtwork.VectorCountry

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let full = CGRect(origin: .zero, size: size)

            switch country {
            case .jp:
                fill(context, full, 0xF3F4F6)
                fillCircle(context, center: CGPoint(x: w * 0.5, y: h * 0.5), radius: w * 0.27, hex: 0xC62E3D)

            case .us:
                fill(context, full, 0xF2F3F5)
                let stripes = 7
                let stripeH = h / CGFloat(stripes)
                for index in stride(from: 0, to: stripes, by: 2) {
                    fill(context, CGRect(x: 0, y: CGFloat(index) * stripeH, width: w, height: stripeH), 0xC93B44)
                }
                let canton = CGRect(x: 0, y: 0, width: w * 0.56, height: h * 0.55)
                fill(context, canton, 0x354B82)
                let starPoints: [(CGFloat, CGFloat)] = [
                    (0.23, 0.21), (0.37, 0.21), (0.49, 0.21),
                    (0.30, 0.34), (0.43, 0.34),
                    (0.23, 0.46), (0.37, 0.46), (0.49, 0.46),
                ]
                for (px, py) in starPoints {
                    fillCircle(context, center: CGPoint(x: w * px, y: h * py), radius: w * 0.036, hex: 0xF2F3F5)
                }

            case .sg:
                fill(context, CGRect(x: 0, y: 0, width: w, height: h * 0.5), 0xD13B46)
                fill(context, CGRect(x: 0, y: h * 0.5, width: w, height: h * 0.5), 0xF3F4F6)
                fillCircle(context, center: CGPoint(x: w * 0.36, y: h * 0.27), radius: w * 0.145, hex: 0xF3F4F6)
                fillCircle(context, center: CGPoint(x: w * 0.42, y: h * 0.27), radius: w * 0.12, hex: 0xD13B46)
                let sgStars: [(CGFloat, CGFloat)] = [(0.52, 0.21), (0.52, 0.33), (0.61, 0.27)]
                for (px, py) in sgStars {
                    fillCircle(context, center: CGPoint(x: w * px, y: h * py), radius: w * 0.034, hex: 0xF3F4F6)
                }

            case .gb:
                drawUnionJack(context, in: full)

            case .de:
                drawHorizontalBands(context, in: full, colors: [0x262629, 0xC93535, 0xE5B83B])

            case .kr:
                fill(context, full, 0xF3F4F6)
                let center = CGPoint(x: w * 0.5, y: h * 0.5)
                let radius = w * 0.24
                var topHalf = Path()
                topHalf.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                topHalf.closeSubpath()
                context.fill(topHalf, with: .color(hexColor(0xCD2E3A)))
                var bottomHalf = Path()
                bottomHalf.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
                bottomHalf.closeSubpath()
                context.fill(bottomHalf, with: .color(hexColor(0x285496)))
                fillCircle(context, center: CGPoint(x: w * 0.5 - radius * 0.5, y: h * 0.5), radius: radius * 0.5, hex: 0xCD2E3A)
                fillCircle(context, center: CGPoint(x: w * 0.5 + radius * 0.5, y: h * 0.5), radius: radius * 0.5, hex: 0x285496)
                let barColor = hexColor(0x262629)
                let bars: [(CGPoint, CGPoint)] = [
                    (CGPoint(x: w * 0.19, y: h * 0.28), CGPoint(x: w * 0.29, y: h * 0.18)),
                    (CGPoint(x: w * 0.71, y: h * 0.18), CGPoint(x: w * 0.81, y: h * 0.28)),
                    (CGPoint(x: w * 0.19, y: h * 0.72), CGPoint(x: w * 0.29, y: h * 0.82)),
                    (CGPoint(x: w * 0.71, y: h * 0.82), CGPoint(x: w * 0.81, y: h * 0.72)),
                ]
                for (start, end) in bars {
                    var line = Path()
                    line.move(to: start)
                    line.addLine(to: end)
                    context.stroke(line, with: .color(barColor), lineWidth: max(1, w * 0.085))
                }

            case .fr:
                drawVerticalBands(context, in: full, colors: [0x2C4C9B, 0xF3F4F6, 0xCF383F])

            case .nl:
                drawHorizontalBands(context, in: full, colors: [0xBE2C37, 0xF3F4F6, 0x294B8B])

            case .it:
                drawVerticalBands(context, in: full, colors: [0x268C4E, 0xF3F4F6, 0xCF383F])

            case .ie:
                drawVerticalBands(context, in: full, colors: [0x268C4E, 0xF3F4F6, 0xE5832E])

            case .ca:
                fill(context, CGRect(x: 0, y: 0, width: w * 0.26, height: h), 0xCF2E35)
                fill(context, CGRect(x: w * 0.26, y: 0, width: w * 0.48, height: h), 0xF3F4F6)
                fill(context, CGRect(x: w * 0.74, y: 0, width: w * 0.26, height: h), 0xCF2E35)
                var leaf = Path()
                leaf.move(to: CGPoint(x: w * 0.50, y: h * 0.25))
                leaf.addLine(to: CGPoint(x: w * 0.65, y: h * 0.48))
                leaf.addLine(to: CGPoint(x: w * 0.56, y: h * 0.62))
                leaf.addLine(to: CGPoint(x: w * 0.52, y: h * 0.75))
                leaf.addLine(to: CGPoint(x: w * 0.48, y: h * 0.75))
                leaf.addLine(to: CGPoint(x: w * 0.44, y: h * 0.62))
                leaf.addLine(to: CGPoint(x: w * 0.35, y: h * 0.48))
                leaf.closeSubpath()
                context.fill(leaf, with: .color(hexColor(0xCF2E35)))

            case .au:
                fill(context, full, 0x223A78)
                drawUnionJack(context, in: CGRect(x: 0, y: 0, width: w * 0.54, height: h * 0.52))
                let stars: [(CGFloat, CGFloat, CGFloat)] = [
                    (0.32, 0.74, 0.065), (0.74, 0.30, 0.048),
                    (0.66, 0.52, 0.045), (0.81, 0.50, 0.045), (0.74, 0.72, 0.052),
                ]
                for (px, py, rad) in stars {
                    fillCircle(context, center: CGPoint(x: w * px, y: h * py), radius: w * rad, hex: 0xF3F4F6)
                }

            case .ch:
                fill(context, full, 0xD12E34)
                fill(context, CGRect(x: w * 0.40, y: h * 0.22, width: w * 0.20, height: h * 0.56), 0xF3F4F6)
                fill(context, CGRect(x: w * 0.22, y: h * 0.40, width: w * 0.56, height: h * 0.20), 0xF3F4F6)

            case .se:
                fill(context, full, 0x2663A5)
                fill(context, CGRect(x: w * 0.32, y: 0, width: w * 0.16, height: h), 0xEBC234)
                fill(context, CGRect(x: 0, y: h * 0.42, width: w, height: h * 0.16), 0xEBC234)

            case .no:
                fill(context, full, 0xC82C38)
                fill(context, CGRect(x: w * 0.30, y: 0, width: w * 0.22, height: h), 0xF3F4F6)
                fill(context, CGRect(x: 0, y: h * 0.39, width: w, height: h * 0.22), 0xF3F4F6)
                fill(context, CGRect(x: w * 0.35, y: 0, width: w * 0.12, height: h), 0x243D7A)
                fill(context, CGRect(x: 0, y: h * 0.44, width: w, height: h * 0.12), 0x243D7A)

            case .fi:
                fill(context, full, 0xF3F4F6)
                fill(context, CGRect(x: w * 0.32, y: 0, width: w * 0.17, height: h), 0x244B8A)
                fill(context, CGRect(x: 0, y: h * 0.415, width: w, height: h * 0.17), 0x244B8A)

            case .hk:
                fill(context, full, 0xCA2A36)
                for index in 0..<5 {
                    let angle = (Double(index) * 72.0 - 90.0) * .pi / 180.0
                    let px = w * 0.5 + CGFloat(cos(angle)) * w * 0.15
                    let py = h * 0.5 + CGFloat(sin(angle)) * h * 0.15
                    fillCircle(context, center: CGPoint(x: px, y: py), radius: w * 0.088, hex: 0xF3F4F6)
                }
                fillCircle(context, center: CGPoint(x: w * 0.5, y: h * 0.5), radius: w * 0.045, hex: 0xCA2A36)

            case .tw:
                fill(context, full, 0xCC2932)
                fill(context, CGRect(x: 0, y: 0, width: w * 0.55, height: h * 0.55), 0x23387A)
                fillCircle(context, center: CGPoint(x: w * 0.34, y: h * 0.33), radius: w * 0.135, hex: 0xF3F4F6)
                fillCircle(context, center: CGPoint(x: w * 0.34, y: h * 0.33), radius: w * 0.095, hex: 0x23387A)
                fillCircle(context, center: CGPoint(x: w * 0.34, y: h * 0.33), radius: w * 0.072, hex: 0xF3F4F6)

            case .ru:
                drawHorizontalBands(context, in: full, colors: [0xF3F4F6, 0x2A55A3, 0xCC3333])

            case .pl:
                drawHorizontalBands(context, in: full, colors: [0xF3F4F6, 0xD03242])

            case .ua:
                drawHorizontalBands(context, in: full, colors: [0x2B67B6, 0xE8C434])

            case .in:
                drawHorizontalBands(context, in: full, colors: [0xE68838, 0xF3F4F6, 0x2D8847])
                fillCircle(context, center: CGPoint(x: w * 0.5, y: h * 0.5), radius: w * 0.095, hex: 0x253B82)

            case .th:
                fill(context, CGRect(x: 0, y: 0, width: w, height: h * 0.17), 0xC82D3A)
                fill(context, CGRect(x: 0, y: h * 0.17, width: w, height: h * 0.16), 0xF3F4F6)
                fill(context, CGRect(x: 0, y: h * 0.33, width: w, height: h * 0.34), 0x2D3469)
                fill(context, CGRect(x: 0, y: h * 0.67, width: w, height: h * 0.16), 0xF3F4F6)
                fill(context, CGRect(x: 0, y: h * 0.83, width: w, height: h * 0.17), 0xC82D3A)

            case .vn:
                fill(context, full, 0xD22B2B)
                fillStar(context, center: CGPoint(x: w * 0.5, y: h * 0.51), outerRadius: w * 0.25, hex: 0xF2C938)

            case .my:
                fill(context, full, 0xF2F3F5)
                let stripes = 7
                let stripeH = h / CGFloat(stripes)
                for index in stride(from: 0, to: stripes, by: 2) {
                    fill(context, CGRect(x: 0, y: CGFloat(index) * stripeH, width: w, height: stripeH), 0xCC2E3A)
                }
                fill(context, CGRect(x: 0, y: 0, width: w * 0.58, height: h * 0.56), 0x243472)
                fillCircle(context, center: CGPoint(x: w * 0.31, y: h * 0.32), radius: w * 0.125, hex: 0xF0C234)
                fillCircle(context, center: CGPoint(x: w * 0.36, y: h * 0.32), radius: w * 0.10, hex: 0x243472)
                fillCircle(context, center: CGPoint(x: w * 0.45, y: h * 0.32), radius: w * 0.055, hex: 0xF0C234)

            case .br:
                fill(context, full, 0x228C4A)
                var diamond = Path()
                diamond.move(to: CGPoint(x: w * 0.5, y: h * 0.16))
                diamond.addLine(to: CGPoint(x: w * 0.84, y: h * 0.5))
                diamond.addLine(to: CGPoint(x: w * 0.5, y: h * 0.84))
                diamond.addLine(to: CGPoint(x: w * 0.16, y: h * 0.5))
                diamond.closeSubpath()
                context.fill(diamond, with: .color(hexColor(0xEDC432)))
                fillCircle(context, center: CGPoint(x: w * 0.5, y: h * 0.5), radius: w * 0.18, hex: 0x243A7A)
            }
        }
    }

    // MARK: 绘制基元

    private func hexColor(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }

    private func fill(_ context: GraphicsContext, _ rect: CGRect, _ hex: UInt32) {
        context.fill(Path(rect), with: .color(hexColor(hex)))
    }

    private func fillCircle(_ context: GraphicsContext, center: CGPoint, radius: CGFloat, hex: UInt32) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: rect), with: .color(hexColor(hex)))
    }

    private func drawHorizontalBands(_ context: GraphicsContext, in rect: CGRect, colors: [UInt32]) {
        let bandH = rect.height / CGFloat(colors.count)
        for (index, hex) in colors.enumerated() {
            let band = CGRect(x: rect.minX, y: rect.minY + CGFloat(index) * bandH, width: rect.width, height: bandH + 0.25)
            fill(context, band, hex)
        }
    }

    private func drawVerticalBands(_ context: GraphicsContext, in rect: CGRect, colors: [UInt32]) {
        let bandW = rect.width / CGFloat(colors.count)
        for (index, hex) in colors.enumerated() {
            let band = CGRect(x: rect.minX + CGFloat(index) * bandW, y: rect.minY, width: bandW + 0.25, height: rect.height)
            fill(context, band, hex)
        }
    }

    private func drawUnionJack(_ context: GraphicsContext, in rect: CGRect) {
        fill(context, rect, 0x2C447C)
        let diag1 = Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        context.stroke(diag1, with: .color(hexColor(0xF2F3F5)), lineWidth: rect.width * 0.20)
        context.stroke(diag1, with: .color(hexColor(0xC8353F)), lineWidth: rect.width * 0.095)

        let crossW = rect.width * 0.30
        let crossH = rect.height * 0.30
        fill(context, CGRect(x: rect.midX - crossW * 0.5, y: rect.minY, width: crossW, height: rect.height), 0xF2F3F5)
        fill(context, CGRect(x: rect.minX, y: rect.midY - crossH * 0.5, width: rect.width, height: crossH), 0xF2F3F5)

        let redW = rect.width * 0.165
        let redH = rect.height * 0.165
        fill(context, CGRect(x: rect.midX - redW * 0.5, y: rect.minY, width: redW, height: rect.height), 0xC8353F)
        fill(context, CGRect(x: rect.minX, y: rect.midY - redH * 0.5, width: rect.width, height: redH), 0xC8353F)
    }

    private func fillStar(_ context: GraphicsContext, center: CGPoint, outerRadius: CGFloat, hex: UInt32) {
        let innerRadius = outerRadius * 0.40
        var path = Path()
        for index in 0..<10 {
            let angle = (Double(index) * 36.0 - 90.0) * .pi / 180.0
            let radius = index.isMultiple(of: 2) ? outerRadius : innerRadius
            let point = CGPoint(
                x: center.x + CGFloat(cos(angle)) * radius,
                y: center.y + CGFloat(sin(angle)) * radius
            )
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        context.fill(path, with: .color(hexColor(hex)))
    }
}
