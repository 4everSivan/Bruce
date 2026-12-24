import BruceAppCore
import BruceGlassSurfaceCore
import BruceOnboardingCore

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
        print("DashboardGlassSurfaceHarness: 全部通过 (8)")
    }

    private static let newStyles: [InterfaceStylePreference] = [.native, .graphite, .pine]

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
}
