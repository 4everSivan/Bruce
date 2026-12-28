import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore
import CoreGraphics

private enum SurfaceTestFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw SurfaceTestFailure.expectation(message)
    }
}

/// T50: 看板主题表与面板底面判定 (design/03 规则 27 / 33).
struct DashboardGlassSurfaceHarness {
    static func main() throws {
        try nothingKeepsShippedValues()
        try shapesMatchDesign()
        try newThemesUseFixedColors()
        try newThemesKeepTextReadable()
        try newThemesShareAlertColors()
        try agentColorsAreStableAndDistinct()
        try agentGlyphsStayVisible()
        try glassFallsBackToSolid()
        try dragMotionPalettesCoverAllThemesAndAppearances()
        try dragMotionNothingShapeAndStaticZeroRegression()
        try dragMotionGraphiteIsStrictlyMonochrome()
        try dragMotionNativeAndPineKeepThemeAccentAndContrast()
        try heroThermalPalettesCoverNonNothingAndKeepContrast()
        try folderTabShapesAndNothingFilledGlyphContrast()
        try alertBubbleSurfaceAndRadiiCoverAllThemes()
        try heroBackdropPalettesAreDistinctAndGraphiteIsMonochrome()
        try codebuddyBrandBadgeTokensAcrossThemes()
        print("DashboardGlassSurfaceHarness: 全部通过 (17)")
    }

    private static let newStyles: [InterfaceStylePreference] = [.native, .graphite, .pine]

    // MARK: T66 CodeBuddy 订阅品牌徽章

    /// CodeBuddy 品牌色/图形在所有主题下解析一致, 白字图形在品牌瓷砖上具备可读对比度 (>= 4.5:1),
    /// 且 40pt 订阅卡徽章几何不退化.
    private static func codebuddyBrandBadgeTokensAcrossThemes() throws {
        let hex = ProviderBrandPalette.hex(for: "codebuddy")
        try expect(hex == "#5B3DF5", "CodeBuddy 品牌色应为 #5B3DF5, got \(hex)")
        try expect(
            !ProviderBrandPalette.isDarkBrand("codebuddy"),
            "CodeBuddy 品牌色不应进入深色兜底集合"
        )
        guard let glyph = ProviderBrandGlyphData.glyphs["codebuddy"] else {
            throw SurfaceTestFailure.expectation("CodeBuddy 缺少品牌图形数据")
        }
        try expect(!glyph.source.isEmpty, "CodeBuddy 图形必须登记来源")
        guard let shapes = ProviderBrandGlyph.resolvedShapes(for: "codebuddy", size: 40) else {
            throw SurfaceTestFailure.expectation("CodeBuddy 40pt 图形解析失败")
        }
        let union = shapes.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        try expect(
            union.width > 4 && union.height > 4 && union.maxX <= 40.001 && union.maxY <= 40.001,
            "CodeBuddy 40pt 徽章图形越界或退化: \(union)"
        )
        guard let tile = DashboardColorToken(hexString: hex) else {
            throw SurfaceTestFailure.expectation("CodeBuddy 品牌色解析失败")
        }
        for appearance in DashboardAppearance.allCases {
            let resolved = ProviderBrandPalette.resolvedHex(
                for: "codebuddy",
                isDark: appearance == .dark
            )
            try expect(resolved == hex, "\(appearance.rawValue) CodeBuddy 品牌色被改写: \(resolved)")
            try expect(
                tile.contrast(with: DashboardColorToken(0xFFFFFF)) >= 4.5,
                "CodeBuddy 白字图形在品牌瓷砖上对比度不足"
            )
            for style in InterfaceStylePreference.allCases {
                let panel = palette(style).colors.panelFill.token(for: appearance) ?? .clear
                let card = (palette(style).colors.cardFill.token(for: appearance) ?? .clear)
                    .composited(over: panel)
                try expect(
                    card.contrast(with: tile) >= 2.0,
                    "\(style.rawValue) \(appearance.rawValue) CodeBuddy 品牌瓷砖与卡片底色区分不足"
                )
            }
        }
    }

    private static func palette(_ style: InterfaceStylePreference) -> DashboardThemePalette {
        .palette(for: style)
    }

    // MARK: Nothing 基线

    /// Nothing 是回归基线: 加入新主题不得改动它的取值.
    private static func nothingKeepsShippedValues() throws {
        let colors = palette(.nothing).colors
        try expect(colors.cardFill == .hex(0xFFFFFF, 0x111111), "Nothing 卡片底色")
        try expect(colors.cardEdgeTop == .hex(0xE8E8E8, 0x222222), "Nothing 卡片描边")
        try expect(colors.cardEdgeBottom == colors.cardEdgeTop, "Nothing 描边不得有渐变")
        try expect(colors.chromeFill == .hex(0xF5F5F5, 0x000000), "Nothing 顶栏与底栏底色")
        try expect(colors.accent == .hex(0xD4A843, 0x4A9E5C), "Nothing 强调色")
        try expect(colors.controlInk == .hex(0x1A1A1A, 0xE8E8E8), "Nothing 控件前景")
        try expect(colors.levelNormal == .hex(0x4A9E5C, 0x4A9E5C), "Nothing <50 阈值色")
        try expect(colors.levelWarning == .hex(0xD4A843, 0xD4A843), "Nothing 50–79 阈值色")
        try expect(colors.levelCritical == .hex(0xD71921, 0xD71921), "Nothing ≥80 阈值色")
        try expect(colors.cardShadow == .clear, "Nothing 不得有卡片投影")
        try expect(palette(.nothing).glassTint == nil, "Nothing 不得使用系统玻璃")
        try expect(palette(.nothing).typography == .instrument, "Nothing 使用仪器字体")
        for agentID in ["claude-code", "codex", "some-future-agent"] {
            let color = palette(.nothing).series.agentColor(agentID)
            for (appearance, isDark) in [(DashboardAppearance.light, false), (.dark, true)] {
                let hex = PanelAgentColor.nothingRampHex(agentID: agentID, darkMode: isDark)
                try expect(
                    color.token(for: appearance) == DashboardColorToken(hexString: hex),
                    "Nothing 的 \(agentID) 系列色必须沿用品牌登记表"
                )
            }
        }
    }

    // MARK: 新主题取值

    private static func shapesMatchDesign() throws {
        let radii: [(InterfaceStylePreference, Double, Double, Double)] = [
            (.nothing, 14, 8, 6), (.native, 20, 12, 7), (.graphite, 16, 10, 6), (.pine, 18, 11, 7),
        ]
        for (style, panel, card, inner) in radii {
            let shape = palette(style).shape
            try expect(
                (shape.panelRadius, shape.cardRadius, shape.innerRadius) == (panel, card, inner),
                "\(style.rawValue) 圆角必须为 \(panel) / \(card) / \(inner)"
            )
            try expect(
                shape.castsWindowShadow == (style != .nothing),
                "只有 Nothing 的面板不带投影"
            )
        }
        for style in InterfaceStylePreference.allCases {
            try expect(palette(style).style == style, "\(style.rawValue) 主题表对应错误")
        }
    }

    /// 新主题不得混入系统语义色: 混入后对比度无法由单测保证.
    private static func newThemesUseFixedColors() throws {
        for style in newStyles {
            for child in Mirror(reflecting: palette(style).colors).children {
                guard let color = child.value as? DashboardThemeColor else { continue }
                try expect(
                    color.token(for: .light) != nil,
                    "\(style.rawValue).\(child.label ?? "?") 必须是固定色值"
                )
            }
        }
    }

    /// 正文与注脚在各自底色上的对比度不低于 4.5:1.
    private static func newThemesKeepTextReadable() throws {
        var failures: [String] = []
        for style in newStyles {
            let theme = palette(style)
            let colors = theme.colors
            for appearance in DashboardAppearance.allCases {
                func token(_ color: DashboardThemeColor) -> DashboardColorToken {
                    color.token(for: appearance) ?? .clear
                }
                let panel = token(colors.panelFill)
                let card = token(colors.cardFill).composited(over: panel)
                func check(
                    _ name: String, _ ink: DashboardThemeColor, on background: DashboardColorToken
                ) {
                    let ratio = token(ink).composited(over: background).contrast(with: background)
                    guard ratio < 4.5 else { return }
                    let rounded = (ratio * 100).rounded() / 100
                    failures.append("\(style.rawValue) \(appearance.rawValue) \(name) \(rounded)")
                }

                let cardInks: [(String, DashboardThemeColor)] = [
                    ("display", colors.display), ("primary", colors.primary),
                    ("secondary", colors.secondary), ("tertiary", colors.tertiary),
                    ("ink", colors.ink.opacity(0.9)), ("subdued", colors.subdued),
                    ("faint", colors.faint), ("quiet", colors.quiet),
                    ("cardTitle", colors.cardTitle), ("negativeDelta", colors.negativeDelta),
                    ("accent", colors.accent), ("heroTop", colors.heroTop),
                    ("heroBottom", colors.heroBottom), ("levelNormalInk", colors.levelNormalInk),
                    ("levelWarningInk", colors.levelWarningInk),
                    ("levelCriticalInk", colors.levelCriticalInk), ("issueInk", colors.issueInk),
                ]
                for (name, ink) in cardInks { check(name, ink, on: card) }

                for (name, ink) in [
                    ("primary", colors.primary), ("headerStatus", colors.headerStatus),
                    ("tertiary", colors.tertiary), ("quiet", colors.quiet), ("accent", colors.accent),
                ] {
                    check("顶栏 \(name)", ink, on: panel)
                }

                // 局部底色上的文字.
                func over(_ fill: DashboardThemeColor, _ base: DashboardColorToken) -> DashboardColorToken {
                    token(fill).composited(over: base)
                }
                let issue = over(colors.issueFill, card)
                check("染色段 issueInk", colors.issueInk, on: issue)
                check("染色段 secondary", colors.secondary, on: issue)
                check("染色段 tertiary", colors.tertiary, on: issue)
                check("月份卡 secondary", colors.secondary, on: over(colors.chipFill, card))
                check("当月卡 label", colors.chipCurrentInk, on: over(colors.chipCurrentFill, card))
                check("当月卡 primary", colors.primary, on: over(colors.chipCurrentFill, card))
                let track = over(colors.segmentTrack, card)
                check("分段 subdued", colors.subdued, on: track)
                check("分段选中", colors.segmentActiveInk, on: over(colors.segmentActive, track))
                check("底栏按钮", colors.controlInk, on: over(colors.controlFill, panel))
            }
        }
        try expect(failures.isEmpty, "对比度不足 4.5: \(failures.joined(separator: "; "))")
    }

    /// 三档阈值里的告警色三套新主题一致, 换主题不改变告警含义.
    private static func newThemesShareAlertColors() throws {
        for style in newStyles {
            let colors = palette(style).colors
            try expect(colors.levelWarning == .hex(0xEB7A0C, 0xFF9F0A), "\(style.rawValue) 橙")
            try expect(colors.levelCritical == .hex(0xE5352B, 0xFF5A52), "\(style.rawValue) 红")
            try expect(colors.levelWarningInk == .hex(0xA34E00, 0xFFC252), "\(style.rawValue) 橙字")
            try expect(colors.levelCriticalInk == .hex(0xC4201A, 0xFF9A93), "\(style.rawValue) 红字")
        }
    }

    // MARK: 系列色

    private static let knownAgents = [
        "claude-code", "codex", "kimi-code-cli", "kimi-work", "opencode", "zcode",
        "codebuddy", "dsh", "antigravity", "grok", "pi",
    ]

    private static func agentColorsAreStableAndDistinct() throws {
        for style in newStyles {
            let series = palette(style).series
            try expect(
                series.agentColor("some-future-agent") == series.agentColor("some-future-agent"),
                "未登记 agent 必须稳定落色"
            )
            // 常见四家在任何主题里都互不相同.
            let common = ["claude-code", "codex", "kimi-code-cli", "opencode"].map(series.agentColor)
            for (index, color) in common.enumerated() {
                try expect(!common[(index + 1)...].contains(color), "\(style.rawValue) 常见 agent 撞色")
            }
        }
        let native = palette(.native)
        try expect(
            native.lineColor(agentID: "codex") == native.series.agentColor("codex"),
            "原生主题的折线跟随 agent 色"
        )
        let graphite = palette(.graphite)
        try expect(
            graphite.lineColor(agentID: "codex") == graphite.lineColor(agentID: "claude-code"),
            "石墨主题的折线为同一单色"
        )
    }

    /// 系列色瓷砖上的图形不得与瓷砖混为一体.
    private static func agentGlyphsStayVisible() throws {
        for style in newStyles {
            for agentID in knownAgents + ["some-future-agent"] {
                for appearance in DashboardAppearance.allCases {
                    let tile = palette(style).series.agentColor(agentID).token(for: appearance)
                    let glyph = palette(style).agentGlyph(agentID: agentID, appearance: appearance)
                    let ratio = tile?.contrast(with: glyph) ?? 0
                    try expect(
                        ratio >= 2.4,
                        "\(style.rawValue) \(appearance.rawValue) \(agentID) 徽章对比度仅 \(ratio)"
                    )
                }
            }
        }
    }

    // MARK: 面板底面

    /// 原生主题: 旧系统或「降低透明度」时为中性实色; 其余主题任何情况都是实色.
    private static func glassFallsBackToSolid() throws {
        for appearance in DashboardAppearance.allCases {
            for style in InterfaceStylePreference.allCases {
                for supportsGlass in [true, false] {
                    for reduceTransparency in [true, false] {
                        let surface = DashboardPanelSurfacePolicy.resolve(
                            style: style,
                            appearance: appearance,
                            supportsSystemGlass: supportsGlass,
                            reduceTransparency: reduceTransparency
                        )
                        switch surface {
                        case let .systemGlass(tint):
                            try expect(
                                style == .native && supportsGlass && !reduceTransparency,
                                "\(style.rawValue) 不应使用系统玻璃"
                            )
                            try expect(tint.alpha > 0.5, "玻璃衬底过薄, 小字对比度无法保证")
                        case let .solid(color):
                            try expect(
                                style != .native || !supportsGlass || reduceTransparency,
                                "原生主题在可用时必须使用系统玻璃"
                            )
                            try expect(color.alpha == 1, "\(style.rawValue) 实色底必须不透明")
                        }
                    }
                }
            }
        }
        try expect(
            DashboardPanelSurfacePolicy.solidFill(style: .native, appearance: .light)
                == DashboardColorToken(0xECECEE)
                && DashboardPanelSurfacePolicy.solidFill(style: .native, appearance: .dark)
                == DashboardColorToken(0x1E1E20),
            "原生主题的回退底色为中性灰"
        )
    }

    // MARK: T53-2 订阅卡片拖拽动效色板 (四套主题 × 深/浅共 8 组)

    /// 全部 4 套主题 × 深/浅 8 组动效色板字段完整且全部为固定 sRGB 值 (无系统语义色).
    private static func dragMotionPalettesCoverAllThemesAndAppearances() throws {
        for style in InterfaceStylePreference.allCases {
            let drag = palette(style).dragMotion
            for child in Mirror(reflecting: drag).children {
                guard let color = child.value as? DashboardThemeColor else { continue }
                for appearance in DashboardAppearance.allCases {
                    try expect(
                        color.token(for: appearance) != nil,
                        "\(style.rawValue).dragMotion.\(child.label ?? "?")(\(appearance.rawValue)) 必须为固定色值"
                    )
                }
            }
            for appearance in DashboardAppearance.allCases {
                let requiredVisible: [(String, DashboardThemeColor)] = [
                    ("hoverTint", drag.hoverTint),
                    ("armBackground", drag.armBackground),
                    ("armRing", drag.armRing),
                    ("armTrack", drag.armTrack),
                    ("armBarEdge", drag.armBarEdge),
                    ("armBarCenter", drag.armBarCenter),
                    ("armBarTip", drag.armBarTip),
                    ("armBarGlow", drag.armBarGlow),
                    ("insertionLine", drag.insertionLine),
                    ("insertionBarEdge", drag.insertionBarEdge),
                    ("insertionBarCenter", drag.insertionBarCenter),
                    ("insertionGlow", drag.insertionGlow),
                    ("insertionCapFill", drag.insertionCapFill),
                    ("insertionCapRing", drag.insertionCapRing),
                    ("insertionCapGlow", drag.insertionCapGlow),
                    ("ghostFill", drag.ghostFill),
                    ("ghostBorder", drag.ghostBorder),
                    ("floatFill", drag.floatFill),
                    ("floatBorder", drag.floatBorder),
                    ("floatShadowPrimary", drag.floatShadowPrimary),
                    ("floatShadowSecondary", drag.floatShadowSecondary),
                    ("outsideCancelBorder", drag.outsideCancelBorder),
                ]
                for (name, color) in requiredVisible {
                    let alpha = color.token(for: appearance)?.alpha ?? 0
                    try expect(
                        alpha > 0,
                        "\(style.rawValue) \(appearance.rawValue) dragMotion.\(name) 不透明度必须 > 0"
                    )
                }
                let ghostOpacity = drag.ghostContentOpacity(for: appearance)
                try expect(
                    ghostOpacity > 0.1 && ghostOpacity < 0.4,
                    "\(style.rawValue) \(appearance.rawValue) 原位虚影内容透明度应在合理区间: \(ghostOpacity)"
                )
            }
            try expect(
                drag.floatCornerRadius == palette(style).shape.cardRadius,
                "\(style.rawValue) 浮出卡片圆角必须与卡片圆角同源"
            )
            let expectedSlotRadius = max(4.0, palette(style).shape.cardRadius - 4.0)
            try expect(
                drag.slotCornerRadius == expectedSlotRadius,
                "\(style.rawValue) 悬停/蓄力/虚影槽圆角必须严格同心 (cardRadius - 4 = \(expectedSlotRadius)), got \(drag.slotCornerRadius)"
            )
        }
    }

    /// Nothing: 方形端帽、0pt 线圆角、无高光、深荧光绿/浅琥珀金，且静止态色板与形状零变化.
    private static func dragMotionNothingShapeAndStaticZeroRegression() throws {
        let nothing = palette(.nothing)
        let drag = nothing.dragMotion
        try expect(drag.insertionCapShape == .square, "Nothing 端帽必须为方形")
        try expect(drag.insertionBarRadius == 0, "Nothing 插入线圆角必须为 0pt")
        try expect(drag.insertionCapRadius == 1, "Nothing 方形端帽圆角必须为 1pt")
        try expect(!drag.showsFloatSpecular && drag.floatSpecular == .clear, "Nothing 浮出卡不得带高光")
        try expect(drag.insertionBarEdge == drag.insertionBarCenter, "Nothing 插入线为纯实色条无渐变")
        try expect(
            drag.armBarEdge == drag.armBarCenter && drag.armBarCenter == drag.armBarTip,
            "Nothing 蓄力条必须为纯实色无渐变"
        )
        try expect(drag.slotCornerRadius == 4, "Nothing 同心槽圆角必须为 4pt")
        try expect(drag.insertionLine == .hex(0xC4901D, 0x30D158), "Nothing 插入线色值应为浅琥珀金/深荧光绿")
        try expect(drag.insertionCapFill == .hex(0xB8860B, 0x30D158), "Nothing 端帽色值")
        try expect(drag.floatFill == .hex(0xFFFFFF, 0x151716), "Nothing 浮出卡底色")

        // 非拖拽静止态逐项复核: 接入动效色板不得改动任何静止态 token.
        try expect(nothing.shape.panelRadius == 14 && nothing.shape.cardRadius == 8, "Nothing 静止态圆角不变")
        try expect(nothing.shape.dotRadius == 0 && nothing.shape.meterSegmentRadius == 0, "Nothing 静止态方角不变")
        try expect(!nothing.shape.castsWindowShadow && nothing.colors.cardShadow == .clear, "Nothing 静止态零阴影不变")
        try expect(nothing.colors.panelFill == .hex(0xF7F7F7, 0x000000), "Nothing 静止态面板底色不变")
        try expect(nothing.colors.cardFill == .hex(0xFFFFFF, 0x111111), "Nothing 静止态卡片底色不变")
    }

    /// 石墨主题: 插入线、端帽、浮出描边与全部非告警动效色板保持纯单色 (零彩色噪点)，彩色仅留给越界取消告警.
    private static func dragMotionGraphiteIsStrictlyMonochrome() throws {
        let drag = palette(.graphite).dragMotion
        try expect(drag.insertionCapShape == .circle && drag.insertionBarRadius > 0, "石墨为圆形端帽与胶囊条")
        try expect(drag.insertionBarEdge == .hex(0x525258, 0xB8B8C0), "石墨插入线边缘色")
        try expect(drag.insertionBarCenter == .hex(0x1D1D1F, 0xFFFFFF), "石墨插入线中心色")
        try expect(drag.insertionCapFill == .hex(0x1D1D1F, 0xF2F2F5), "石墨端帽色")
        try expect(drag.floatFill == .hex(0xFFFFFF, 0x29292D), "石墨浮出卡底色")

        let monochromeFields: [(String, DashboardThemeColor)] = [
            ("hoverTint", drag.hoverTint),
            ("armBackground", drag.armBackground),
            ("armRing", drag.armRing),
            ("armTrack", drag.armTrack),
            ("armBarEdge", drag.armBarEdge),
            ("armBarCenter", drag.armBarCenter),
            ("armBarTip", drag.armBarTip),
            ("armBarGlow", drag.armBarGlow),
            ("insertionLine", drag.insertionLine),
            ("insertionBarEdge", drag.insertionBarEdge),
            ("insertionBarCenter", drag.insertionBarCenter),
            ("insertionGlow", drag.insertionGlow),
            ("insertionCapFill", drag.insertionCapFill),
            ("insertionCapRing", drag.insertionCapRing),
            ("insertionCapGlow", drag.insertionCapGlow),
            ("ghostFill", drag.ghostFill),
            ("ghostBorder", drag.ghostBorder),
            ("floatFill", drag.floatFill),
            ("floatBorder", drag.floatBorder),
            ("floatSpecular", drag.floatSpecular),
            ("floatShadowPrimary", drag.floatShadowPrimary),
            ("floatShadowSecondary", drag.floatShadowSecondary),
            ("floatShadowRing", drag.floatShadowRing),
        ]
        for (name, color) in monochromeFields {
            for appearance in DashboardAppearance.allCases {
                let token = color.token(for: appearance) ?? .clear
                // 全部中性灰单色: red == green (零红绿彩偏), chroma <= 8/255 (~0.032, 沿用石墨主题苹果中性灰基线).
                try expect(
                    abs(token.red - token.green) < 1e-6 && token.chroma <= 0.035,
                    "石墨 \(appearance.rawValue) \(name) 出现彩色噪点: r=\(token.red) g=\(token.green) b=\(token.blue) chroma=\(token.chroma)"
                )
            }
        }

        // 石墨插入线与端帽在各自卡片底色上具备高对比度 (>= 4.5:1).
        for appearance in DashboardAppearance.allCases {
            let panel = palette(.graphite).colors.panelFill.token(for: appearance) ?? .clear
            let card = (palette(.graphite).colors.cardFill.token(for: appearance) ?? .clear).composited(over: panel)
            let lineRatio = (drag.insertionLine.token(for: appearance) ?? .clear).contrast(with: card)
            let capRatio = (drag.insertionCapFill.token(for: appearance) ?? .clear).contrast(with: card)
            try expect(
                lineRatio >= 4.5 && capRatio >= 4.5,
                "石墨 \(appearance.rawValue) 插入线/端帽对比度不足: line=\(lineRatio) cap=\(capRatio)"
            )
        }
    }

    /// 原生 (冰蓝/系统蓝) 与松绿 (翡翠/深松绿) 具备对应主题主色、圆形端帽、顶部高光与图形对比度 (>= 3:1).
    private static func dragMotionNativeAndPineKeepThemeAccentAndContrast() throws {
        // 原生玻璃
        let native = palette(.native)
        let nativeDrag = native.dragMotion
        try expect(nativeDrag.insertionCapShape == .circle && nativeDrag.insertionBarRadius > 0, "原生为圆形端帽")
        try expect(nativeDrag.showsFloatSpecular, "原生浮出卡必须含顶部高光发线")
        try expect(nativeDrag.insertionBarEdge == .hex(0x0060D6, 0x3D97FF), "原生插入线边缘系统蓝")
        try expect(nativeDrag.insertionBarCenter == .hex(0x3D9BFF, 0x99CBFF), "原生插入线中心流光蓝")
        try expect(nativeDrag.insertionCapFill == .hex(0x0060D6, 0x8AC4FF), "原生端帽色")
        try expect(nativeDrag.floatFill == .hex(0xFFFFFF, 0x242936), "原生浮出卡底色")

        // 松绿
        let pine = palette(.pine)
        let pineDrag = pine.dragMotion
        try expect(pineDrag.insertionCapShape == .circle && pineDrag.insertionBarRadius > 0, "松绿为圆形端帽")
        try expect(pineDrag.showsFloatSpecular, "松绿浮出卡必须含顶部高光发线")
        try expect(pineDrag.insertionBarEdge == .hex(0x125C30, 0x3FBF77), "松绿插入线边缘翡翠/深松绿")
        try expect(pineDrag.insertionBarCenter == .hex(0x2B9A57, 0x86E8AF), "松绿插入线中心高光绿")
        try expect(pineDrag.insertionCapFill == .hex(0x1B7A41, 0x7FE0A8), "松绿端帽色")
        try expect(pineDrag.floatFill == .hex(0xFFFFFF, 0x1B2822), "松绿浮出卡底色")

        // 蓝/绿主色色相验证 + 图形对比度 >= 3:1 (WCAG non-text)
        for appearance in DashboardAppearance.allCases {
            let nativeToken = nativeDrag.insertionLine.token(for: appearance) ?? .clear
            try expect(
                nativeToken.blue > nativeToken.red && nativeToken.blue > nativeToken.green && nativeToken.chroma > 0.35,
                "原生 \(appearance.rawValue) 插入线必须呈高饱和系统蓝"
            )
            let pineToken = pineDrag.insertionLine.token(for: appearance) ?? .clear
            try expect(
                pineToken.green > pineToken.red && pineToken.green > pineToken.blue && pineToken.chroma > 0.30,
                "松绿 \(appearance.rawValue) 插入线必须呈高饱和松绿色"
            )

            for theme in [native, pine] {
                let panel = theme.colors.panelFill.token(for: appearance) ?? .clear
                let card = (theme.colors.cardFill.token(for: appearance) ?? .clear).composited(over: panel)
                let lineRatio = (theme.dragMotion.insertionLine.token(for: appearance) ?? .clear).contrast(with: card)
                let capRatio = (theme.dragMotion.insertionCapFill.token(for: appearance) ?? .clear).contrast(with: card)
                try expect(
                    lineRatio >= 3.0 && capRatio >= 3.0,
                    "\(theme.style.rawValue) \(appearance.rawValue) 插入线/端帽对比度不足 3:1: line=\(lineRatio) cap=\(capRatio)"
                )
            }
        }
    }

    // MARK: T55 非 Nothing 大数字字体与 T1 5 档升温色板

    private static func heroThermalPalettesCoverNonNothingAndKeepContrast() throws {
        // Nothing 保持锁定基线: heroThermal 为 nil, typography 为 .instrument
        let nothing = palette(.nothing)
        try expect(nothing.heroThermal == nil, "T55: Nothing 主题 heroThermal 必须保持 nil 锁定基线")
        try expect(nothing.typography == .instrument, "T55: Nothing 主题字体必须保持 .instrument")

        var failures: [String] = []
        for style in newStyles {
            let theme = palette(style)
            guard case .system(_, _, heroSuffixFollowsHero: true, heroFont: .spaceGrotesk) = theme.typography else {
                throw SurfaceTestFailure.expectation("T55: \(style.rawValue) 非 Nothing 大数字必须使用 Space Grotesk")
            }
            guard let thermal = theme.heroThermal else {
                throw SurfaceTestFailure.expectation("T55: \(style.rawValue) 缺少 heroThermal T1 升温色板")
            }
            try expect(thermal.levels.count == 5, "T55: \(style.rawValue) 必须提供 5 档 UsageTier 升温色")

            // 边界阈值映射精确对齐 UsageTier (0 / <100M / <200M / <300M / <400M / >=400M)
            try expect(thermal.stop(for: 0) == thermal.idle, "\(style.rawValue) 0 应落入 idle")
            try expect(thermal.stop(for: 1) == thermal.levels[0], "\(style.rawValue) 1 应落入 Lv.1")
            try expect(thermal.stop(for: 99_999_999) == thermal.levels[0], "\(style.rawValue) <100M 应落入 Lv.1")
            try expect(thermal.stop(for: 100_000_000) == thermal.levels[1], "\(style.rawValue) 100M 应落入 Lv.2")
            try expect(thermal.stop(for: 199_999_999) == thermal.levels[1], "\(style.rawValue) <200M 应落入 Lv.2")
            try expect(thermal.stop(for: 200_000_000) == thermal.levels[2], "\(style.rawValue) 200M 应落入 Lv.3")
            try expect(thermal.stop(for: 299_999_999) == thermal.levels[2], "\(style.rawValue) <300M 应落入 Lv.3")
            try expect(thermal.stop(for: 300_000_000) == thermal.levels[3], "\(style.rawValue) 300M 应落入 Lv.4")
            try expect(thermal.stop(for: 399_999_999) == thermal.levels[3], "\(style.rawValue) <400M 应落入 Lv.4")
            try expect(thermal.stop(for: 400_000_000) == thermal.levels[4], "\(style.rawValue) >=400M 应落入 Lv.5")
            try expect(thermal.stop(for: 1_280_000_000) == thermal.levels[4], "\(style.rawValue) 1.28B 应落入 Lv.5")

            let allStops: [(String, DashboardHeroThermalStop)] = [
                ("Lv0", thermal.idle),
                ("Lv1", thermal.levels[0]),
                ("Lv2", thermal.levels[1]),
                ("Lv3", thermal.levels[2]),
                ("Lv4", thermal.levels[3]),
                ("Lv5", thermal.levels[4]),
            ]
            for appearance in DashboardAppearance.allCases {
                let panel = theme.colors.panelFill.token(for: appearance) ?? .clear
                let card = (theme.colors.cardFill.token(for: appearance) ?? .clear).composited(over: panel)
                for (name, stop) in allStops {
                    guard let topToken = stop.top.token(for: appearance),
                          let bottomToken = stop.bottom.token(for: appearance) else {
                        failures.append("\(style.rawValue) \(appearance.rawValue) \(name) 必须为固定 sRGB")
                        continue
                    }
                    let topRatio = topToken.contrast(with: card)
                    let botRatio = bottomToken.contrast(with: card)
                    if topRatio < 4.5 {
                        failures.append("\(style.rawValue) \(appearance.rawValue) \(name).top \(String(format: "%.2f", topRatio))")
                    }
                    if botRatio < 4.5 {
                        failures.append("\(style.rawValue) \(appearance.rawValue) \(name).bottom \(String(format: "%.2f", botRatio))")
                    }
                }
            }
        }

        // 石墨 200M 以下 (Lv.0-2) 保持低彩噪金属中性灰, Lv.3-5 升温出现暖金/铜/红
        let graphiteThermal = palette(.graphite).heroThermal!
        for appearance in DashboardAppearance.allCases {
            for (idx, stop) in [graphiteThermal.idle, graphiteThermal.levels[0], graphiteThermal.levels[1]].enumerated() {
                for token in [stop.top.token(for: appearance)!, stop.bottom.token(for: appearance)!] {
                    try expect(
                        token.chroma <= 0.05,
                        "T55: 石墨 \(appearance.rawValue) Lv.\(idx) 应保持低饱和中性灰, chroma=\(token.chroma)"
                    )
                }
            }
            let lv5 = graphiteThermal.levels[4].bottom.token(for: appearance)!
            try expect(
                lv5.red > lv5.green && lv5.red > lv5.blue && lv5.chroma > 0.35,
                "T55: 石墨 \(appearance.rawValue) Lv.5 应呈高饱和徕卡朱红"
            )
        }

        try expect(failures.isEmpty, "T55 升温色板对比度不足 4.5: \(failures.joined(separator: "; "))")
    }

    // MARK: T60 文件夹页签形状与 Nothing 顶栏圆角实底对比度

    private static func folderTabShapesAndNothingFilledGlyphContrast() throws {
        let expected: [(InterfaceStylePreference, Double, Bool, Bool)] = [
            (.nothing, 3, false, true),
            (.native, 7, true, false),
            (.graphite, 6, false, false),
            (.pine, 7, false, false),
        ]
        for (style, radius, trueColor, topAccent) in expected {
            let shape = palette(style).shape
            try expect(shape.folderTabRadius == radius, "T60: \(style.rawValue) 页签圆角应为 \(radius)")
            try expect(shape.folderTabUsesTrueColor == trueColor, "T60: \(style.rawValue) 顶栏真彩徽章开关不符")
            try expect(shape.folderTabShowsTopAccent == topAccent, "T60: \(style.rawValue) 顶栏强调边线开关不符")
        }

        // Nothing 顶栏圆角实底色块在所有已知/未知 Agent × 深浅模式下自动选出高对比度图形色 (≥ 4.5:1)
        let nothing = palette(.nothing)
        for appearance in DashboardAppearance.allCases {
            for agentID in knownAgents + ["some-future-agent"] {
                let tile = nothing.series.agentColor(agentID).token(for: appearance)!
                let glyph = nothing.agentFilledGlyph(agentID: agentID, appearance: appearance)
                let ratio = tile.contrast(with: glyph)
                try expect(
                    ratio >= 4.5,
                    "T60: Nothing \(appearance.rawValue) 顶栏 \(agentID) 实底图形对比度不足 4.5: \(String(format: "%.2f", ratio))"
                )
            }
        }
        // 非 Nothing 主题继续与 agentGlyph 一致并维持既定 ≥ 2.4 可读性基线
        for style in newStyles {
            let theme = palette(style)
            for appearance in DashboardAppearance.allCases {
                for agentID in knownAgents {
                    let tile = theme.series.agentColor(agentID).token(for: appearance)!
                    let glyph = theme.agentFilledGlyph(agentID: agentID, appearance: appearance)
                    try expect(
                        glyph == theme.agentGlyph(agentID: agentID, appearance: appearance),
                        "T60: \(style.rawValue) \(appearance.rawValue) \(agentID) 应沿用 agentGlyph"
                    )
                    try expect(
                        tile.contrast(with: glyph) >= 2.4,
                        "T60: \(style.rawValue) \(appearance.rawValue) 顶栏 \(agentID) 对比度不足 2.4"
                    )
                }
            }
        }
    }

    // MARK: C292 状态预警气泡四主题表面与圆角

    private static func alertBubbleSurfaceAndRadiiCoverAllThemes() throws {
        let expectedRadii: [(InterfaceStylePreference, Double)] = [
            (.nothing, 8), (.native, 14), (.graphite, 11), (.pine, 12),
        ]
        for (style, expected) in expectedRadii {
            let actual = palette(style).shape.alertBubbleRadius
            try expect(
                actual == expected,
                "C292: \(style.rawValue) 预警气泡圆角必须为 \(expected)pt, got \(actual)"
            )
        }

        for appearance in DashboardAppearance.allCases {
            for style in InterfaceStylePreference.allCases {
                for supportsGlass in [true, false] {
                    for reduceTransparency in [true, false] {
                        let surface = DashboardPanelSurfacePolicy.resolveAlertBubble(
                            style: style,
                            appearance: appearance,
                            supportsSystemGlass: supportsGlass,
                            reduceTransparency: reduceTransparency
                        )
                        switch surface {
                        case let .systemGlass(tint):
                            try expect(
                                style == .native && supportsGlass && !reduceTransparency,
                                "C292: \(style.rawValue) 不应使用系统玻璃气泡"
                            )
                            try expect(tint.alpha > 0.5, "C292: 玻璃气泡衬底过薄")
                        case let .solid(color):
                            try expect(
                                style != .native || !supportsGlass || reduceTransparency,
                                "C292: 原生主题支持系统玻璃时预警气泡必须使用系统玻璃"
                            )
                            try expect(color.alpha == 1, "C292: \(style.rawValue) 实色气泡底必须不透明")
                        }
                    }
                }
            }
        }

        try expect(
            DashboardPanelSurfacePolicy.alertBubbleSolidFill(style: .nothing, appearance: .light)
                == DashboardColorToken(0xFFFFFF)
                && DashboardPanelSurfacePolicy.alertBubbleSolidFill(style: .nothing, appearance: .dark)
                == DashboardColorToken(0x000000),
            "C292: Nothing 预警气泡保持纯白/纯黑实色基线"
        )
        try expect(
            DashboardPanelSurfacePolicy.alertBubbleSolidFill(style: .graphite, appearance: .dark)
                == DashboardColorToken(0x1F1F21)
                && DashboardPanelSurfacePolicy.alertBubbleSolidFill(style: .pine, appearance: .dark)
                == DashboardColorToken(0x141C18),
            "C292: 石墨与松绿深色预警气泡与卡片实色底一致"
        )

        var contrastFailures: [String] = []
        for style in newStyles {
            let colors = palette(style).colors
            for appearance in DashboardAppearance.allCases {
                let bg = DashboardPanelSurfacePolicy.alertBubbleSolidFill(
                    style: style,
                    appearance: appearance
                )
                let checks: [(String, DashboardThemeColor)] = [
                    ("display", colors.display),
                    ("secondary", colors.secondary),
                    ("levelNormalInk", colors.levelNormalInk),
                    ("levelWarningInk", colors.levelWarningInk),
                    ("levelCriticalInk", colors.levelCriticalInk),
                    ("issueInk", colors.issueInk),
                ]
                for (name, ink) in checks {
                    let token = (ink.token(for: appearance) ?? .clear).composited(over: bg)
                    let ratio = token.contrast(with: bg)
                    if ratio < 4.5 {
                        contrastFailures.append("\(style.rawValue) \(appearance.rawValue) \(name) \(String(format: "%.2f", ratio))")
                    }
                }
            }
        }
        try expect(
            contrastFailures.isEmpty,
            "C292 预警气泡文字对比度不足 4.5: \(contrastFailures.joined(separator: "; "))"
        )
    }

    // MARK: C295 四主题 Token 用量卡专属底纹与固定 sRGB 令牌

    private static func heroBackdropPalettesAreDistinctAndGraphiteIsMonochrome() throws {
        let expectedBackdrops: [(InterfaceStylePreference, DashboardThemeShape.HeroBackdrop)] = [
            (.nothing, .dotGrid),
            (.native, .opticalHairlineGrid),
            (.graphite, .brushedMicroRules),
            (.pine, .washiLinenWeave),
        ]
        var seen: Set<DashboardThemeShape.HeroBackdrop> = []
        for (style, expected) in expectedBackdrops {
            let p = palette(style)
            try expect(
                p.shape.heroBackdrop == expected,
                "C295: \(style.rawValue) Token 底纹必须为 \(expected.rawValue), got \(p.shape.heroBackdrop.rawValue)"
            )
            try expect(
                p.shape.showsDotGrid == (style == .nothing),
                "C295: 仅 Nothing 的 showsDotGrid 应为 true"
            )
            seen.insert(p.shape.heroBackdrop)

            for appearance in DashboardAppearance.allCases {
                let tint = p.colors.heroBackdropTint.token(for: appearance)
                try expect(
                    tint != nil && (tint?.alpha ?? 0) > 0,
                    "C295: \(style.rawValue) \(appearance.rawValue) heroBackdropTint 必须为非空固定色值"
                )
                let glow = p.colors.heroBackdropGlow.token(for: appearance)
                try expect(
                    glow != nil,
                    "C295: \(style.rawValue) \(appearance.rawValue) heroBackdropGlow 必须为固定色值"
                )
                if style == .nothing {
                    try expect(
                        p.colors.heroBackdropGlow == .clear,
                        "C295: Nothing 保持既有纯点阵，不叠加额外光晕"
                    )
                } else {
                    try expect(
                        (glow?.alpha ?? 0) > 0 && (glow?.alpha ?? 1) <= 0.10,
                        "C295: \(style.rawValue) \(appearance.rawValue) heroBackdropGlow 应保持极轻柔克制半透明 (<=0.10)"
                    )
                }
            }
        }
        try expect(seen.count == 4, "C295: 四套主题 Token 底纹必须互不相同")

        // 石墨主题严格保持纯中性灰、零彩噪
        let graphiteColors = palette(.graphite).colors
        for appearance in DashboardAppearance.allCases {
            for (name, color) in [
                ("heroBackdropTint", graphiteColors.heroBackdropTint),
                ("heroBackdropGlow", graphiteColors.heroBackdropGlow),
            ] {
                guard let token = color.token(for: appearance) else {
                    throw SurfaceTestFailure.expectation("C295: 石墨 \(name) 缺少固定色值")
                }
                let spread = max(token.red, token.green, token.blue) - min(token.red, token.green, token.blue)
                try expect(
                    spread <= 0.02,
                    "C295: 石墨 \(appearance.rawValue) \(name) 必须保持中性灰 (chroma=\(spread))"
                )
            }
        }
    }
}
