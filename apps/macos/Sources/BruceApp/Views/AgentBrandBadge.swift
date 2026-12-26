import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - Agent 品牌身份徽章

/// Agent / 模型厂商的身份徽章 (C161), 取代原先的 6–9pt 色点。
///
/// 三档口径 (与 Windows 前端 `.wb-ico` 对齐):
/// - **真彩档** (size ≥ 14pt): 有官方 App 位图用位图, 否则品牌底色 + 品牌图形,
///   外圈 1.2pt 系列色环把图标与图表折线的颜色对上;
/// - **系列色档** (size < 14pt): 系列色瓷砖 + 白色图形, 小尺寸不糊;
/// - **看板主题档** (`followsTheme`): 主题系列色 —— Nothing 为 1pt 方角描边 + 同色图形,
///   其余主题为系列色瓷砖 + 反白图形, 不引入品牌真彩;
/// - 无图形无位图 → 字标 (`π` / 名称首字符), 沿用 C026 的 fail-closed 语义。
///
/// 系列色只承担「数据量」语义 (§PanelAgentColor), 图标只承担「这是谁」。
///
/// 配置页统一规格 (2026-12-24, design/04 §5.1 规则 11): 设置中心配置页徽章
/// 统一使用 `configurationSize` (18pt) 且传 `frameless: true`，去掉系列色环与基底描边；
/// 看板与首次引导保持原尺寸/三档样式。
struct AgentBrandBadge: View {
    /// 配置页统一徽章尺寸 (design/04 §5.1 规则 11)。
    static let configurationSize: CGFloat = 18
    let asset: AgentBrandAsset?
    /// Agent / 模型系列色 (图表同源)。
    let seriesHex: String
    /// 徽章边长: 设置行 20 / 仪表盘 14 / 模型 chip 12。
    var size: CGFloat = 14
    /// 跟随看板主题时用来取主题系列色的 agent。
    var agentID: String = ""
    /// 是否跟随看板主题。设置窗口恒用 Fluent (C067), 传 false 后保持品牌真彩,
    /// 不随看板主题变化。
    var followsTheme: Bool = true
    /// 无品牌素材时的字标。
    var fallbackMonogram: String = "?"
    /// 紧凑品牌档: 允许 <14pt 仍使用品牌真彩/位图与系列色环 (C218 14 日图例 12pt)。
    /// 默认关闭, 模型 chip 等 12pt 小徽章仍走系列色档。
    var usesBrandChrome: Bool = false
    /// 配置页无框档: 关闭系列色环 (`seriesRing`) 与基底描边 (`tileBorder`)。
    /// 仅设置中心配置页传 true；看板/首次引导保持默认 false。
    var frameless: Bool = false
    /// 顶栏圆角实底档 (T60): Nothing 主题下取消 1pt 方角描边线框, 改为 5pt 圆角系列实底色块
    /// + 自动高对比图形色; 其他主题保持圆角实底一致视觉.
    var roundedFilled: Bool = false

    @Environment(\.theme) private var theme

    private var isOutlined: Bool { followsTheme && theme.agentBadge == .outlined && !roundedFilled }
    private var cornerRadius: CGFloat {
        roundedFilled ? max(3, size * 0.28) : max(1, size * 0.27)
    }
    /// 真彩档: 大尺寸 (或调用方显式开启紧凑品牌档) 且不跟随看板主题。
    private var usesBrandStyle: Bool { (size >= 14 || usesBrandChrome) && !followsTheme }
    private var monogram: String {
        let value = asset?.monogram ?? fallbackMonogram
        return value.isEmpty ? "?" : value
    }

    var body: some View {
        content
            .frame(width: size, height: size)
            .background(tileColor, in: tileShape)
            .overlay(tileBorder)
            .overlay(seriesRing)
            .accessibilityHidden(true)
    }

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isOutlined ? 1 : cornerRadius, style: .continuous)
    }

    @ViewBuilder
    private var content: some View {
        if usesBrandStyle,
           let imageName = asset?.imageName,
           let image = AgentBrandIconStore.image(named: imageName) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .clipShape(tileShape)
        } else {
            glyphOrMonogram(color: markColor)
        }
    }

    @ViewBuilder
    private func glyphOrMonogram(color: Color) -> some View {
        if let glyphID = asset?.glyphID,
           let shapes = ProviderBrandGlyph.resolvedShapes(for: glyphID, size: size) {
            ZStack {
                ForEach(Array(shapes.enumerated()), id: \.offset) { _, shape in
                    Path(shape.path)
                        .fill(color)
                        .opacity(shape.opacity)
                }
            }
        } else {
            Text(monogram)
                .font(.system(size: size * 0.54, weight: .bold))
                .foregroundStyle(color)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
    }

    private var tileColor: Color {
        if followsTheme { return isOutlined ? .clear : theme.agentColor(agentID) }
        if usesBrandStyle, let hex = asset?.tileHex, !hex.isEmpty {
            return Color(hex: hex)
        }
        return Color(hex: seriesHex)
    }

    private var markColor: Color {
        if followsTheme {
            if isOutlined {
                return theme.agentColor(agentID)
            }
            return roundedFilled
                ? theme.agentFilledGlyphColor(agentID)
                : theme.agentGlyphColor(agentID)
        }
        if usesBrandStyle, let hex = asset?.markHex, !hex.isEmpty {
            return Color(hex: hex)
        }
        return .white
    }

    @ViewBuilder
    private var tileBorder: some View {
        if followsTheme {
            if isOutlined {
                tileShape.strokeBorder(theme.agentColor(agentID), lineWidth: 1)
            }
        } else if !frameless {
            tileShape.strokeBorder(
                Color.adaptive(
                    light: Color.black.opacity(0.12),
                    dark: Color.white.opacity(0.16)
                ),
                lineWidth: 0.5
            )
        }
    }

    /// 真彩档的系列色环: 图标是品牌色, 环把「谁」与图表里的「哪条线」接上。
    @ViewBuilder
    private var seriesRing: some View {
        if usesBrandStyle && !frameless {
            RoundedRectangle(cornerRadius: cornerRadius + 1.5, style: .continuous)
                .strokeBorder(Color(hex: seriesHex).opacity(0.7), lineWidth: 1.2)
                .padding(-1.5)
        }
    }
}

// MARK: - 位图缓存

/// 官方 App 位图的运行时加载 (Assets/AgentIcons → Contents/Resources/AgentIcons)。
/// 资源缺失 (dev 直跑裸可执行) 时返回 nil, 徽章自动回退到矢量/字标。
@MainActor
enum AgentBrandIconStore {
    private static let cache = NSCache<NSString, NSImage>()
    /// C261: 缺失图标负缓存，避免每个渲染帧重复探测文件系统。
    private static let missingLock = NSLock()
    private static var missing: Set<String> = []

    static func image(named name: String) -> NSImage? {
        let key = name as NSString
        if let hit = cache.object(forKey: key) { return hit }
        missingLock.lock()
        let knownMissing = missing.contains(name)
        missingLock.unlock()
        if knownMissing { return nil }
        guard let url = iconURL(named: name),
              let image = NSImage(contentsOf: url) else {
            missingLock.lock()
            missing.insert(name)
            missingLock.unlock()
            return nil
        }
        cache.setObject(image, forKey: key)
        return image
    }

    private static func iconURL(named name: String) -> URL? {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("AgentIcons/\(name).png"),
            Bundle.main.bundleURL
                .appendingPathComponent("Contents/Resources/AgentIcons/\(name).png"),
        ]
        return candidates.compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0.path)
        }
    }
}
