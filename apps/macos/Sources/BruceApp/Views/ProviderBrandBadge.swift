import SwiftUI

import BruceAppCore
import BruceOnboardingCore

// MARK: - 品牌徽章

/// Provider 品牌徽章: 品牌色瓷砖 + 品牌图形 (C026 起取代首字母字母标)。
///
/// - 图形来源与许可证见 docs/assets/provider-icons/SOURCES.json;
///   无图形数据的 provider (如 Jev) 回退首字母, 与刷新按钮同属 fail-closed 语义;
/// - 柔彩底 (S3 定稿): 品牌色低透明度底 + 品牌色图形,
///   保留品牌辨识度且彩色面积最小; 深色品牌色 (grok/zhipu/cline) 在深色表面
///   不可读, 退回 secondary 灰。
struct ProviderBrandBadge: View {
    let providerID: String
    let name: String

    /// 徽章边长: 仪表盘 15pt (段头与收起态摘要), 设置中心订阅行 26pt,
    /// 配置弹窗标题 20pt; 圆角与首字母字号按比例缩放, 15pt 保持既有定稿值。
    var size: CGFloat = 15

    /// 远端动态新增未内置供应商时的声明品牌色兜底 (T56, design/18 R1.4)。
    var fallbackLightHex: String? = nil
    var fallbackDarkHex: String? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.theme) private var theme

    /// 随尺寸等比放大; 比例与下限由主题给出 (看板之外恒为 Nothing 的 20% / 3pt)。
    private var cornerRadius: CGFloat {
        max(theme.logoMinRadius, size * theme.logoRadiusRatio)
    }

    private var resolvedShapes: [ProviderBrandGlyphShape]? {
        ProviderBrandGlyph.resolvedShapes(for: providerID, size: size)
    }

    private var isMulticolor: Bool {
        resolvedShapes.map(ProviderBrandGlyph.isMulticolor) ?? false
    }

    var body: some View {
        content
            .frame(width: size, height: size)
            .background(
                backgroundColor,
                in: RoundedRectangle(
                    cornerRadius: cornerRadius,
                    style: .continuous
                )
            )
    }

    @ViewBuilder
    private var content: some View {
        if let shapes = resolvedShapes {
            ZStack {
                // 图形已按目标尺寸适配; Path 自身即 Shape, 直接按子路径颜色与不透明度填充。
                ForEach(Array(shapes.enumerated()), id: \.offset) { _, shape in
                    Path(shape.path)
                        .fill(shape.colorHex.map { Color(hex: $0) } ?? glyphColor, style: FillStyle(eoFill: shape.eoFill))
                        .opacity(shape.opacity)
                }
            }
        } else {
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.6, weight: .bold))
                .foregroundStyle(glyphColor)
        }
    }

    private var glyphColor: Color { nothingBrandColor }

    private var backgroundColor: Color {
        if isMulticolor {
            return colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.045)
        }
        return nothingBrandColor.opacity(colorScheme == .dark ? 0.16 : 0.12)
    }

    /// Nothing 分支深色兜底 + 远端新增供应商动态品牌色回落 (T56, R1.4)。
    private var nothingBrandColor: Color {
        Color(
            hex: ProviderBrandPalette.resolvedHex(
                for: providerID,
                isDark: colorScheme == .dark,
                fallbackLightHex: fallbackLightHex,
                fallbackDarkHex: fallbackDarkHex
            )
        )
    }
}
