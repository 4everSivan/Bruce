// 四套主题的取值. Nothing 逐项取自 C271 / T49 的现行外观, 是回归基线, 不得随新主题调整.

/// 三套新主题共用的告警色: 图形与文字分开取值.
private enum AlertColor {
    static let warning = DashboardThemeColor.hex(0xEB7A0C, 0xFF9F0A)
    static let critical = DashboardThemeColor.hex(0xE5352B, 0xFF5A52)
    static let warningInk = DashboardThemeColor.hex(0xA34E00, 0xFFC252)
    static let criticalInk = DashboardThemeColor.hex(0xC4201A, 0xFF9A93)
    static let fill = DashboardThemeColor.hex(0xFF9500, 0xFF9F0A)
    static let badgeInk = DashboardThemeColor.hex(0x2B1600, 0x2B1600)
    static let statusOK = DashboardThemeColor.hex(0x2B9A57, 0x41BF78)
}

extension DashboardThemePalette {
    // MARK: Nothing

    /// 默认主题: 纯色平面、1px 描边、无模糊无阴影.
    static let nothing = DashboardThemePalette(
        style: .nothing,
        colors: DashboardThemeColors(
            // 旧实现把 #F5F5F5 当作 calibrated 色写入, 屏幕上一直是 #F7F7F7; 保持逐像素一致.
            panelFill: .hex(0xF7F7F7, 0x000000),
            alertBubbleFill: .hex(0xFFFFFF, 0x000000),
            chromeFill: .hex(0xF5F5F5, 0x000000),
            chromeLine: .hex(0xE8E8E8, 0x222222),
            panelBorder: .hex(0xE8E8E8, 0x222222),
            overflowShade: .hex(0x000000, 0x000000).opacity(0.06, 0.22),
            cardFill: .hex(0xFFFFFF, 0x111111),
            cardEdgeTop: .hex(0xE8E8E8, 0x222222),
            cardEdgeBottom: .hex(0xE8E8E8, 0x222222),
            cardShadow: .clear,
            border: .hex(0xE8E8E8, 0x222222),
            borderStrong: .hex(0xCCCCCC, 0x333333),
            controlFill: .hex(0xF0F0F0, 0x1A1A1A),
            controlPressed: .hex(0xE8E8E8, 0x222222),
            controlInk: .hex(0x1A1A1A, 0xE8E8E8),
            controlBorder: .hex(0xCCCCCC, 0x333333),
            display: .hex(0x000000, 0xFFFFFF),
            primary: .hex(0x1A1A1A, 0xE8E8E8),
            secondary: .hex(0x666666, 0x999999),
            tertiary: .hex(0x999999, 0x666666),
            ink: .system(.primary, opacity: 1),
            subdued: .system(.primary, opacity: 0.5),
            faint: .system(.primary, opacity: 0.55),
            quiet: .system(.secondary, opacity: 1),
            cardTitle: .hex(0x666666, 0x999999),
            headerStatus: .hex(0x666666, 0x8A8A8A),
            negativeDelta: .hex(0xC2533B, 0xE0A854),
            accent: .hex(0xD4A843, 0x4A9E5C),
            heroTop: .hex(0xD4A843, 0x4A9E5C),
            heroBottom: .hex(0xD4A843, 0x4A9E5C),
            heroGlow: .hex(0xD4A843, 0x4A9E5C),
            heroBackdropTint: .hex(0x666666, 0x999999),
            heroBackdropGlow: .clear,
            levelNormal: .hex(0x4A9E5C, 0x4A9E5C),
            levelWarning: .hex(0xD4A843, 0xD4A843),
            levelCritical: .hex(0xD71921, 0xD71921),
            levelNormalInk: .hex(0x4A9E5C, 0x4A9E5C),
            levelWarningInk: .hex(0xD4A843, 0xD4A843),
            levelCriticalInk: .hex(0xD71921, 0xD71921),
            statusOK: .hex(0x4A9E5C, 0x4A9E5C),
            meterTrack: .hex(0xE0E0E0, 0x222222),
            barTrack: .overlay(0.07, 0.12),
            shareTrack: .hex(0xF0F0F0, 0x1A1A1A),
            columnTrack: .hex(0xF0F0F0, 0x1A1A1A),
            heatFill: .hex(0xD4A843, 0x4A9E5C),
            heatTrack: .hex(0xF0F0F0, 0x1A1A1A),
            issueInk: .system(.orange, opacity: 1),
            issueFill: .system(.orange, opacity: 0.1),
            issueLine: .system(.orange, opacity: 0.3),
            issueBadge: .system(.orange, opacity: 1),
            issueBadgeInk: .hex(0x000000, 0x000000),
            segmentTrack: .clear,
            segmentBorder: .hex(0xE8E8E8, 0x222222),
            segmentActive: .hex(0xD4A843, 0x4A9E5C),
            segmentActiveInk: .hex(0x000000, 0xFFFFFF),
            segmentShadow: .clear,
            chipFill: .clear,
            chipBorder: .hex(0xE8E8E8, 0x222222),
            chipCurrentFill: .hex(0xF0F0F0, 0x1A1A1A),
            chipCurrentBorder: .hex(0xCCCCCC, 0x333333),
            chipCurrentInk: .hex(0xD4A843, 0x4A9E5C),
            line: .hex(0xD4A843, 0x30D158),
            agentGlyph: .clear
        ),
        shape: DashboardThemeShape(
            panelRadius: 14, cardRadius: 8, alertBubbleRadius: 8, innerRadius: 6, controlRadius: 6,
            issueRadius: 8, tagRadius: 3, segmentTrackRadius: 3, segmentThumbRadius: 2,
            swatchRadius: 0, modelSwatchRadius: 1, heatCellRadius: 0, dotRadius: 0,
            barRadius: 0, meterSegmentRadius: 0, logoMinRadius: 3, logoRadiusRatio: 0.2,
            agentBadgeSize: 9,
            folderTabRadius: 3, folderTabUsesTrueColor: false, folderTabShowsTopAccent: true,
            meter: .segmented, dayColumn: .dots, agentBadge: .outlined, cardEdge: .solid,
            heroBackdrop: .dotGrid, castsWindowShadow: false
        ),
        typography: .instrument,
        series: DashboardThemeSeries(
            agents: .brandRegistry,
            shareTiers: [
                .hex(0xB8860B, 0x30D158), .hex(0xD4A843, 0x4A9E5C), .hex(0xE3BE6B, 0x2B7A42),
            ],
            linesFollowAgent: false,
            modelsUseDataColor: true
        ),
        // Nothing 动效色板: 深色终端荧光绿 #30D158 / 浅色琥珀仪器金 #C4901D + 0pt 方角条 + 方形端帽 + 无高光
        dragMotion: DashboardDragMotionPalette(
            hoverTint: .overlay(0.028, 0.032),
            armBackground: .fixed(
                light: DashboardColorToken(0xD4A843, alpha: 0.08),
                dark: DashboardColorToken(0x30D158, alpha: 0.06)
            ),
            armRing: .fixed(
                light: DashboardColorToken(0xC4901D, alpha: 0.65),
                dark: DashboardColorToken(0x4A9E5C, alpha: 0.72)
            ),
            armTrack: .fixed(
                light: DashboardColorToken(0xC4901D, alpha: 0.18),
                dark: DashboardColorToken(0x30D158, alpha: 0.16)
            ),
            armBarEdge: .hex(0xC4901D, 0x30D158),
            armBarCenter: .hex(0xC4901D, 0x30D158),
            armBarTip: .hex(0xC4901D, 0x30D158),
            armBarGlow: .fixed(
                light: DashboardColorToken(0xD4A843, alpha: 0.42),
                dark: DashboardColorToken(0x30D158, alpha: 0.50)
            ),
            insertionLine: .hex(0xC4901D, 0x30D158),
            insertionBarEdge: .hex(0xC4901D, 0x30D158),
            insertionBarCenter: .hex(0xC4901D, 0x30D158),
            insertionGlow: .fixed(
                light: DashboardColorToken(0xD4A843, alpha: 0.42),
                dark: DashboardColorToken(0x30D158, alpha: 0.45)
            ),
            insertionCapFill: .hex(0xB8860B, 0x30D158),
            insertionCapRing: .hex(0xFFFFFF, 0x111111),
            insertionCapGlow: .fixed(
                light: DashboardColorToken(0xB8860B, alpha: 0.35),
                dark: DashboardColorToken(0x30D158, alpha: 0.55)
            ),
            ghostFill: .fixed(
                light: DashboardColorToken(0xD4A843, alpha: 0.06),
                dark: DashboardColorToken(0x4A9E5C, alpha: 0.04)
            ),
            ghostBorder: .fixed(
                light: DashboardColorToken(0xB8860B, alpha: 0.38),
                dark: DashboardColorToken(0x4A9E5C, alpha: 0.34)
            ),
            ghostContentOpacityLight: 0.24,
            ghostContentOpacityDark: 0.18,
            floatFill: .hex(0xFFFFFF, 0x151716),
            floatBorder: .fixed(
                light: DashboardColorToken(0xC4901D, alpha: 0.72),
                dark: DashboardColorToken(0x4A9E5C, alpha: 0.78)
            ),
            floatSpecular: .clear,
            floatShadowPrimary: .fixed(
                light: DashboardColorToken(0x18140A, alpha: 0.18),
                dark: DashboardColorToken(0x000000, alpha: 0.72)
            ),
            floatShadowSecondary: .fixed(
                light: DashboardColorToken(0x18140A, alpha: 0.09),
                dark: DashboardColorToken(0x000000, alpha: 0.48)
            ),
            floatShadowRing: .fixed(
                light: DashboardColorToken(0xD4A843, alpha: 0.25),
                dark: DashboardColorToken(0x30D158, alpha: 0.25)
            ),
            outsideCancelBorder: .hex(0xD71921, 0xD71921),
            insertionBarRadius: 0,
            insertionCapShape: .square,
            insertionCapRadius: 1,
            floatCornerRadius: 8,
            slotCornerRadius: 4,
            showsFloatSpecular: false
        )
    )

    // MARK: 原生

    /// 系统玻璃 + 系统蓝, 每个 Agent 一个固定颜色.
    static let native = DashboardThemePalette(
        style: .native,
        colors: DashboardThemeColors(
            panelFill: .hex(0xECECEE, 0x1E1E20),
            alertBubbleFill: .hex(0xECECEE, 0x1E1E20),
            chromeFill: .clear,
            chromeLine: .overlay(0.07, 0.08),
            panelBorder: .clear,
            overflowShade: .clear,
            cardFill: .hex(0xFFFFFF, 0xFFFFFF).opacity(0.70, 0.075),
            cardEdgeTop: .hex(0xFFFFFF, 0xFFFFFF).opacity(0.95, 0.22),
            cardEdgeBottom: .overlay(0.07, 0.06),
            cardShadow: .clear,
            border: .overlay(0.08, 0.09),
            borderStrong: .overlay(0.14, 0.16),
            controlFill: .overlay(0.06, 0.10),
            controlPressed: .overlay(0.12, 0.18),
            controlInk: .overlay(0.80, 0.88),
            controlBorder: .clear,
            display: .overlay(0.92, 1),
            primary: .overlay(0.88, 0.95),
            secondary: .overlay(0.68, 0.74),
            tertiary: .overlay(0.64, 0.68),
            ink: .overlay(0.88, 0.95),
            subdued: .overlay(0.66, 0.74),
            faint: .overlay(0.64, 0.68),
            quiet: .overlay(0.64, 0.68),
            cardTitle: .overlay(0.88, 0.95),
            headerStatus: .overlay(0.68, 0.74),
            negativeDelta: AlertColor.warningInk,
            accent: .hex(0x0060D6, 0x5CABFF),
            heroTop: .overlay(0.92, 1),
            heroBottom: .overlay(0.92, 1),
            heroGlow: .clear,
            heroBackdropTint: .hex(0x3D4B5C, 0xCFE0F5),
            heroBackdropGlow: .fixed(
                light: DashboardColorToken(0x4C6888, alpha: 0.045),
                dark: DashboardColorToken(0xC8DDF8, alpha: 0.055)
            ),
            levelNormal: .hex(0x0A7AFF, 0x3D97FF),
            levelWarning: AlertColor.warning,
            levelCritical: AlertColor.critical,
            levelNormalInk: .overlay(0.88, 0.95),
            levelWarningInk: AlertColor.warningInk,
            levelCriticalInk: AlertColor.criticalInk,
            statusOK: AlertColor.statusOK,
            meterTrack: .overlay(0.09, 0.13),
            barTrack: .overlay(0.09, 0.13),
            shareTrack: .overlay(0.09, 0.13),
            columnTrack: .overlay(0.09, 0.13),
            heatFill: .hex(0x0A7AFF, 0x3D97FF),
            heatTrack: .overlay(0.0675, 0.0975),
            issueInk: AlertColor.warningInk,
            issueFill: AlertColor.fill.opacity(0.14, 0.13),
            issueLine: AlertColor.warningInk.opacity(0.3),
            issueBadge: AlertColor.warning,
            issueBadgeInk: AlertColor.badgeInk,
            segmentTrack: .overlay(0.06, 0.09),
            segmentBorder: .clear,
            segmentActive: .hex(0xFFFFFF, 0xFFFFFF).opacity(1, 0.17),
            segmentActiveInk: .overlay(0.88, 0.95),
            segmentShadow: .hex(0x000000, 0x000000).opacity(0.14),
            chipFill: .overlay(0.04, 0.06),
            chipBorder: .clear,
            chipCurrentFill: .hex(0x0A7AFF, 0x3D97FF).opacity(0.16),
            chipCurrentBorder: .clear,
            chipCurrentInk: .hex(0x0052BA, 0xA3D0FF),
            line: .hex(0x0A7AFF, 0x3D97FF),
            agentGlyph: .hex(0xFFFFFF, 0xFFFFFF)
        ),
        shape: DashboardThemeShape(
            panelRadius: 20, cardRadius: 12, alertBubbleRadius: 14, innerRadius: 7, controlRadius: 13,
            issueRadius: 8, tagRadius: 4, segmentTrackRadius: 7, segmentThumbRadius: 5,
            swatchRadius: 2.5, modelSwatchRadius: 2.5, heatCellRadius: 2.5, dotRadius: 1.5,
            barRadius: 5, meterSegmentRadius: 5, logoMinRadius: 4, logoRadiusRatio: 0.235,
            agentBadgeSize: 12,
            folderTabRadius: 7, folderTabUsesTrueColor: true, folderTabShowsTopAccent: false,
            meter: .continuous, dayColumn: .solid, agentBadge: .filled, cardEdge: .hairline,
            heroBackdrop: .opticalHairlineGrid, castsWindowShadow: true
        ),
        typography: .system(rounded: false, heroWeight: .semibold, heroSuffixFollowsHero: true, heroFont: .spaceGrotesk),
        series: DashboardThemeSeries(
            // 堆叠图里相邻的颜色在常见色觉缺陷下仍可区分; 徽章与名称始终同时给出身份.
            agents: .perAgent([
                "claude-code": .hex(0x0A6CFF, 0x2F7FF5),
                "codex": .hex(0x12A594, 0x1DB08F),
                "kimi-code-cli": .hex(0x7A3FD6, 0xB07CF5),
                "opencode": .hex(0xE0559A, 0xE0609F),
                "zcode": .hex(0xA8672F, 0xC08040),
                "codebuddy": .hex(0x1E9BD0, 0x2BA3D6),
                "dsh": .hex(0x6E8B1C, 0x8AA63A),
                "antigravity": .hex(0x3F4699, 0x8E9BEF),
                "grok": .hex(0x9A3F8C, 0xC062B0),
                "kimi-work": .hex(0x6E8B1C, 0x8AA63A),
                "pi": .hex(0x1E9BD0, 0x2BA3D6),
            ]),
            shareTiers: nil,
            linesFollowAgent: true,
            modelsUseDataColor: false
        ),
        // 原生玻璃动效色板: 深色冰蓝流光渐变 / 浅色 macOS 系统蓝渐变 + 圆形端帽 + 顶部高光发线
        dragMotion: DashboardDragMotionPalette(
            hoverTint: .overlay(0.032, 0.055),
            armBackground: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.075),
                dark: DashboardColorToken(0x3D97FF, alpha: 0.11)
            ),
            armRing: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.48),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.62)
            ),
            armTrack: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.14),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.18)
            ),
            armBarEdge: .hex(0x0060D6, 0x3D97FF),
            armBarCenter: .hex(0x3D9BFF, 0x7EC2FF),
            armBarTip: .hex(0x6BB4FF, 0xD2E9FF),
            armBarGlow: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.35),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.58)
            ),
            insertionLine: .hex(0x0A7AFF, 0x5CABFF),
            insertionBarEdge: .hex(0x0060D6, 0x3D97FF),
            insertionBarCenter: .hex(0x3D9BFF, 0x99CBFF),
            insertionGlow: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.36),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.56)
            ),
            insertionCapFill: .hex(0x0060D6, 0x8AC4FF),
            insertionCapRing: .hex(0xF7F8FA, 0x252934),
            insertionCapGlow: .fixed(
                light: DashboardColorToken(0x0060D6, alpha: 0.34),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.68)
            ),
            ghostFill: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.06),
                dark: DashboardColorToken(0x3D97FF, alpha: 0.065)
            ),
            ghostBorder: .fixed(
                light: DashboardColorToken(0x0060D6, alpha: 0.30),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.34)
            ),
            ghostContentOpacityLight: 0.24,
            ghostContentOpacityDark: 0.20,
            floatFill: .hex(0xFFFFFF, 0x242936),
            floatBorder: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.46),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.58)
            ),
            floatSpecular: .fixed(
                light: DashboardColorToken(0xFFFFFF, alpha: 1.0),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.22)
            ),
            floatShadowPrimary: .fixed(
                light: DashboardColorToken(0x0C2248, alpha: 0.18),
                dark: DashboardColorToken(0x040A18, alpha: 0.62)
            ),
            floatShadowSecondary: .fixed(
                light: DashboardColorToken(0x0C2248, alpha: 0.10),
                dark: DashboardColorToken(0x040A18, alpha: 0.38)
            ),
            floatShadowRing: .fixed(
                light: DashboardColorToken(0x0A7AFF, alpha: 0.20),
                dark: DashboardColorToken(0x5CABFF, alpha: 0.28)
            ),
            outsideCancelBorder: AlertColor.critical,
            insertionBarRadius: 99,
            insertionCapShape: .circle,
            insertionCapRadius: 3.5,
            floatCornerRadius: 12,
            slotCornerRadius: 8,
            showsFloatSpecular: true
        ),
        // 原生 T1 升温色板: 冰川蓝 → 澄空蓝 → 暖阳琥珀 → 炽热橘 → 熔岩绯红 (深浅均 ≥ 4.5:1)
        heroThermal: DashboardHeroThermalPalette(
            idle: DashboardHeroThermalStop(
                top: .hex(0x666D7A, 0x969EB0),
                bottom: .hex(0x585F6B, 0x929AAD)
            ),
            levels: [
                DashboardHeroThermalStop(
                    top: .hex(0x2563EB, 0xEBF5FF),
                    bottom: .hex(0x1D4ED8, 0x93C9FF)
                ),
                DashboardHeroThermalStop(
                    top: .hex(0x0060D6, 0x7CC7FF),
                    bottom: .hex(0x004BB0, 0x499BFF),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0x3D97FF, alpha: 0.22)),
                    glowRadius: 10
                ),
                DashboardHeroThermalStop(
                    top: .hex(0xA35200, 0xFFE394),
                    bottom: .hex(0x854000, 0xFFA726),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xFFA726, alpha: 0.28)),
                    glowRadius: 12
                ),
                DashboardHeroThermalStop(
                    top: .hex(0xC2410C, 0xFFB56B),
                    bottom: .hex(0x9A3008, 0xFF7538),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xFF6828, alpha: 0.34)),
                    glowRadius: 14
                ),
                DashboardHeroThermalStop(
                    top: .hex(0xC81E1E, 0xFFA090),
                    bottom: .hex(0x991B1B, 0xFF665A),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xFF3B30, alpha: 0.38)),
                    glowRadius: 16
                ),
            ]
        ),
        glassTint: .fixed(
            light: DashboardColorToken(0xF1F2F4, alpha: 0.58),
            dark: DashboardColorToken(0x15161A, alpha: 0.72)
        )
    )

    // MARK: 石墨

    /// 中性实色, 彩色只留给告警.
    static let graphite = DashboardThemePalette(
        style: .graphite,
        colors: DashboardThemeColors(
            panelFill: .hex(0xECECEF, 0x151516),
            alertBubbleFill: .hex(0xFFFFFF, 0x1F1F21),
            chromeFill: .hex(0xECECEF, 0x151516),
            chromeLine: .overlay(0.06, 0.06),
            panelBorder: .overlay(0.10, 0.10),
            overflowShade: .hex(0x000000, 0x000000).opacity(0.06, 0.22),
            cardFill: .hex(0xFFFFFF, 0x1F1F21),
            cardEdgeTop: .overlay(0.05, 0.16),
            cardEdgeBottom: .overlay(0.09, 0.05),
            cardShadow: .hex(0x000000, 0x000000).opacity(0.06, 0),
            border: .overlay(0.07, 0.07),
            borderStrong: .overlay(0.14, 0.16),
            controlFill: .overlay(0.05, 0.07),
            controlPressed: .overlay(0.10, 0.13),
            controlInk: .hex(0x3A3A3C, 0xD6D6DA),
            controlBorder: .clear,
            display: .hex(0x111113, 0xFFFFFF),
            primary: .hex(0x1D1D1F, 0xF2F2F5),
            secondary: .hex(0x5B5B60, 0xABABB2),
            tertiary: .hex(0x6A6A70, 0x9E9EA6),
            ink: .hex(0x1D1D1F, 0xF2F2F5),
            subdued: .hex(0x6A6A70, 0x9E9EA6),
            faint: .hex(0x6A6A70, 0x9E9EA6),
            quiet: .hex(0x6A6A70, 0x9E9EA6),
            cardTitle: .hex(0x1D1D1F, 0xF2F2F5),
            headerStatus: .hex(0x5B5B60, 0xABABB2),
            negativeDelta: AlertColor.warningInk,
            accent: .hex(0x1D1D1F, 0xF2F2F5),
            heroTop: .hex(0x111113, 0xFFFFFF),
            heroBottom: .hex(0x111113, 0xFFFFFF),
            heroGlow: .clear,
            heroBackdropTint: .hex(0x1D1D1F, 0xF2F2F5),
            heroBackdropGlow: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.028),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.038)
            ),
            levelNormal: .hex(0x2C2C2F, 0xE4E4E8),
            levelWarning: AlertColor.warning,
            levelCritical: AlertColor.critical,
            levelNormalInk: .hex(0x1D1D1F, 0xF2F2F5),
            levelWarningInk: AlertColor.warningInk,
            levelCriticalInk: AlertColor.criticalInk,
            statusOK: AlertColor.statusOK,
            meterTrack: .hex(0xE6E6EA, 0x333337),
            barTrack: .hex(0xE6E6EA, 0x333337),
            shareTrack: .hex(0xE6E6EA, 0x333337),
            columnTrack: .hex(0xE6E6EA, 0x333337).opacity(0.7),
            heatFill: .hex(0x2C2C2F, 0xE4E4E8),
            heatTrack: .hex(0xE6E6EA, 0x333337).opacity(0.75),
            issueInk: AlertColor.warningInk,
            issueFill: AlertColor.fill.opacity(0.12, 0.13),
            issueLine: AlertColor.warningInk.opacity(0.3),
            issueBadge: AlertColor.warning,
            issueBadgeInk: AlertColor.badgeInk,
            segmentTrack: .hex(0xF0F0F3, 0x2A2A2D),
            segmentBorder: .clear,
            segmentActive: .hex(0xFFFFFF, 0x4A4A50),
            segmentActiveInk: .hex(0x1D1D1F, 0xF2F2F5),
            segmentShadow: .hex(0x000000, 0x000000).opacity(0.14),
            chipFill: .hex(0xF5F5F7, 0x262629),
            chipBorder: .clear,
            chipCurrentFill: .hex(0xE2E2E7, 0x3B3B40),
            chipCurrentBorder: .clear,
            chipCurrentInk: .hex(0x1D1D1F, 0xF2F2F5),
            line: .hex(0x1D1D1F, 0xE4E4E8),
            agentGlyph: .hex(0xFFFFFF, 0x1F1F21)
        ),
        shape: DashboardThemeShape(
            panelRadius: 16, cardRadius: 10, alertBubbleRadius: 11, innerRadius: 6, controlRadius: 7,
            issueRadius: 7, tagRadius: 4, segmentTrackRadius: 6, segmentThumbRadius: 4,
            swatchRadius: 2, modelSwatchRadius: 2, heatCellRadius: 2, dotRadius: 1.5,
            barRadius: 2, meterSegmentRadius: 1.5, logoMinRadius: 4, logoRadiusRatio: 0.235,
            agentBadgeSize: 12,
            folderTabRadius: 6, folderTabUsesTrueColor: false, folderTabShowsTopAccent: false,
            meter: .segmented, dayColumn: .dots, agentBadge: .filled, cardEdge: .hairline,
            heroBackdrop: .brushedMicroRules, castsWindowShadow: true
        ),
        typography: .system(rounded: false, heroWeight: .semibold, heroSuffixFollowsHero: true, heroFont: .spaceGrotesk),
        series: DashboardThemeSeries(
            agents: .ramp([
                .hex(0x1D1D1F, 0xF2F2F5), .hex(0x4F4F55, 0xBDBDC4), .hex(0x737379, 0x929299),
                .hex(0x929298, 0x6F6F77), .hex(0xB4B4BA, 0x55555C),
            ]),
            shareTiers: nil,
            linesFollowAgent: false,
            modelsUseDataColor: false
        ),
        // 石墨动效色板: 纯中性银白 / 墨炭单色体系（零彩噪，彩色严格只留告警）
        dragMotion: DashboardDragMotionPalette(
            hoverTint: .overlay(0.028, 0.04),
            armBackground: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.055),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.065)
            ),
            armRing: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.34),
                dark: DashboardColorToken(0xF2F2F5, alpha: 0.42)
            ),
            armTrack: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.12),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.14)
            ),
            armBarEdge: .hex(0x5B5B60, 0xA6A6AE),
            armBarCenter: .hex(0x2C2C2F, 0xDCDCE2),
            armBarTip: .hex(0x111113, 0xFFFFFF),
            armBarGlow: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.20),
                dark: DashboardColorToken(0xF2F2F5, alpha: 0.34)
            ),
            insertionLine: .hex(0x2C2C2F, 0xE4E4E8),
            insertionBarEdge: .hex(0x525258, 0xB8B8C0),
            insertionBarCenter: .hex(0x1D1D1F, 0xFFFFFF),
            insertionGlow: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.22),
                dark: DashboardColorToken(0xF2F2F5, alpha: 0.34)
            ),
            insertionCapFill: .hex(0x1D1D1F, 0xF2F2F5),
            insertionCapRing: .hex(0xFFFFFF, 0x1F1F21),
            insertionCapGlow: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.22),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.36)
            ),
            ghostFill: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.045),
                dark: DashboardColorToken(0x000000, alpha: 0.22)
            ),
            ghostBorder: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.22),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.20)
            ),
            ghostContentOpacityLight: 0.24,
            ghostContentOpacityDark: 0.18,
            floatFill: .hex(0xFFFFFF, 0x29292D),
            floatBorder: .fixed(
                light: DashboardColorToken(0x1D1D1F, alpha: 0.30),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.28)
            ),
            floatSpecular: .fixed(
                light: DashboardColorToken(0xFFFFFF, alpha: 1.0),
                dark: DashboardColorToken(0xFFFFFF, alpha: 0.16)
            ),
            floatShadowPrimary: .fixed(
                light: DashboardColorToken(0x111113, alpha: 0.18),
                dark: DashboardColorToken(0x000000, alpha: 0.68)
            ),
            floatShadowSecondary: .fixed(
                light: DashboardColorToken(0x111113, alpha: 0.09),
                dark: DashboardColorToken(0x000000, alpha: 0.44)
            ),
            floatShadowRing: .clear,
            outsideCancelBorder: AlertColor.critical,
            insertionBarRadius: 99,
            insertionCapShape: .circle,
            insertionCapRadius: 3.5,
            floatCornerRadius: 10,
            slotCornerRadius: 6,
            showsFloatSpecular: true
        ),
        // 石墨 T1 升温色板: 200M 以下保持冷霜银/钛白纯金属中性灰, 200M 起受热渐显暖钛金 → 熔铜橙 → 徕卡朱红
        heroThermal: DashboardHeroThermalPalette(
            idle: DashboardHeroThermalStop(
                top: .hex(0x6A6A70, 0x9898A0),
                bottom: .hex(0x5B5B60, 0x8A8A92)
            ),
            levels: [
                DashboardHeroThermalStop(
                    top: .hex(0x52525B, 0xD8D8DF),
                    bottom: .hex(0x3A3A40, 0xA8A8B2)
                ),
                DashboardHeroThermalStop(
                    top: .hex(0x1C1C1F, 0xFFFFFF),
                    bottom: .hex(0x111113, 0xD6D6DE)
                ),
                DashboardHeroThermalStop(
                    top: .hex(0x8A5D0E, 0xF7E4BA),
                    bottom: .hex(0x6B4707, 0xD4A146),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xD4A146, alpha: 0.24)),
                    glowRadius: 11
                ),
                DashboardHeroThermalStop(
                    top: .hex(0xB5460E, 0xFFBE7E),
                    bottom: .hex(0x8F3206, 0xEB7C38),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xE56E29, alpha: 0.30)),
                    glowRadius: 13
                ),
                DashboardHeroThermalStop(
                    top: .hex(0xC42020, 0xFF988E),
                    bottom: .hex(0x941616, 0xF05B5F),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xE5484D, alpha: 0.36)),
                    glowRadius: 15
                ),
            ]
        )
    )

    // MARK: 松绿

    /// 偏绿的实色底, 圆体文字, 浅深两态都以松绿为强调色.
    static let pine = DashboardThemePalette(
        style: .pine,
        colors: DashboardThemeColors(
            panelFill: .hex(0xEAF0EC, 0x0C1210),
            alertBubbleFill: .hex(0xFFFFFF, 0x141C18),
            chromeFill: .hex(0xEAF0EC, 0x0C1210),
            chromeLine: .overlay(0.06, 0.06),
            panelBorder: .overlay(0.09, 0.09),
            overflowShade: .hex(0x000000, 0x000000).opacity(0.06, 0.22),
            cardFill: .hex(0xFFFFFF, 0x141C18),
            cardEdgeTop: .hex(0x0B3B20, 0xBFF5D4).opacity(0.05, 0.16),
            cardEdgeBottom: .hex(0x0B3B20, 0xBFF5D4).opacity(0.10, 0.05),
            cardShadow: .hex(0x0B3B20, 0x0B3B20).opacity(0.07, 0),
            border: .overlay(0.07, 0.07),
            borderStrong: .overlay(0.14, 0.16),
            controlFill: .hex(0xDDE7E0, 0x1A2420),
            controlPressed: .hex(0xCFDCD3, 0x25332C),
            controlInk: .hex(0x24352B, 0xCFDDD4),
            controlBorder: .clear,
            display: .hex(0x0F1A14, 0xF4FAF6),
            primary: .hex(0x16211B, 0xE9F2EC),
            secondary: .hex(0x4F5E55, 0xA2B3A9),
            tertiary: .hex(0x5E6D64, 0x8DA096),
            ink: .hex(0x16211B, 0xE9F2EC),
            subdued: .hex(0x5E6D64, 0x8DA096),
            faint: .hex(0x5E6D64, 0x8DA096),
            quiet: .hex(0x5E6D64, 0x8DA096),
            cardTitle: .hex(0x16211B, 0xE9F2EC),
            headerStatus: .hex(0x4F5E55, 0xA2B3A9),
            negativeDelta: AlertColor.warningInk,
            accent: .hex(0x1B7A41, 0x5FD391),
            heroTop: .hex(0x218649, 0x86E8AF),
            heroBottom: .hex(0x125C30, 0x3FBF77),
            heroGlow: .clear,
            heroBackdropTint: .hex(0x285B3E, 0x7EC99E),
            heroBackdropGlow: .fixed(
                light: DashboardColorToken(0x1E633B, alpha: 0.04),
                dark: DashboardColorToken(0x7EC99E, alpha: 0.05)
            ),
            levelNormal: .hex(0x2B9A57, 0x41BF78),
            levelWarning: AlertColor.warning,
            levelCritical: AlertColor.critical,
            levelNormalInk: .hex(0x1B7A41, 0x5FD391),
            levelWarningInk: AlertColor.warningInk,
            levelCriticalInk: AlertColor.criticalInk,
            statusOK: AlertColor.statusOK,
            meterTrack: .hex(0xE1EAE4, 0x26332C),
            barTrack: .hex(0xE1EAE4, 0x26332C),
            shareTrack: .hex(0xE1EAE4, 0x26332C),
            columnTrack: .hex(0xE1EAE4, 0x26332C).opacity(0.7),
            heatFill: .hex(0x2B9A57, 0x41BF78),
            heatTrack: .hex(0xE1EAE4, 0x26332C).opacity(0.75),
            issueInk: AlertColor.warningInk,
            issueFill: AlertColor.fill.opacity(0.12, 0.13),
            issueLine: AlertColor.warningInk.opacity(0.3),
            issueBadge: AlertColor.warning,
            issueBadgeInk: AlertColor.badgeInk,
            segmentTrack: .hex(0xEDF3EF, 0x1C2722),
            segmentBorder: .clear,
            segmentActive: .hex(0x1B7A41, 0x2C7F50),
            segmentActiveInk: .hex(0xFFFFFF, 0xFFFFFF),
            segmentShadow: .hex(0x000000, 0x000000).opacity(0.14),
            chipFill: .hex(0xF3F7F4, 0x19221D),
            chipBorder: .clear,
            chipCurrentFill: .hex(0xDDF0E4, 0x1D3A2A),
            chipCurrentBorder: .clear,
            chipCurrentInk: .hex(0x1B7A41, 0x7FE0A8),
            line: .hex(0x2B9A57, 0x41BF78),
            agentGlyph: .hex(0xFFFFFF, 0x141C18)
        ),
        shape: DashboardThemeShape(
            panelRadius: 18, cardRadius: 11, alertBubbleRadius: 12, innerRadius: 7, controlRadius: 9,
            issueRadius: 8, tagRadius: 4, segmentTrackRadius: 7, segmentThumbRadius: 5,
            swatchRadius: 2.5, modelSwatchRadius: 2.5, heatCellRadius: 2.5, dotRadius: 1.5,
            barRadius: 3, meterSegmentRadius: 2, logoMinRadius: 4, logoRadiusRatio: 0.235,
            agentBadgeSize: 12,
            folderTabRadius: 7, folderTabUsesTrueColor: false, folderTabShowsTopAccent: false,
            meter: .segmented, dayColumn: .dots, agentBadge: .filled, cardEdge: .hairline,
            heroBackdrop: .washiLinenWeave, castsWindowShadow: true
        ),
        typography: .system(rounded: true, heroWeight: .semibold, heroSuffixFollowsHero: true, heroFont: .spaceGrotesk),
        series: DashboardThemeSeries(
            agents: .ramp([
                .hex(0x0C3F20, 0xB4F0CD), .hex(0x1C6B39, 0x6FD99C), .hex(0x2F8F52, 0x3FAE6E),
                .hex(0x4FA370, 0x2E7D50), .hex(0x86BF9C, 0x23613E),
            ]),
            shareTiers: nil,
            linesFollowAgent: false,
            modelsUseDataColor: false
        ),
        // 松绿动效色板: 深色翡翠松绿渐变 + 墨绿绒面 / 浅色森系深松绿渐变 + 浅松雾槽与 #0B3B20 暖影
        dragMotion: DashboardDragMotionPalette(
            hoverTint: .fixed(
                light: DashboardColorToken(0x0B3B20, alpha: 0.032),
                dark: DashboardColorToken(0xBFF5D4, alpha: 0.045)
            ),
            armBackground: .fixed(
                light: DashboardColorToken(0xDDF0E4, alpha: 0.55),
                dark: DashboardColorToken(0x5FD391, alpha: 0.09)
            ),
            armRing: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.48),
                dark: DashboardColorToken(0x5FD391, alpha: 0.56)
            ),
            armTrack: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.14),
                dark: DashboardColorToken(0x5FD391, alpha: 0.16)
            ),
            armBarEdge: .hex(0x125C30, 0x3FBF77),
            armBarCenter: .hex(0x2B9A57, 0x7BE4A7),
            armBarTip: .hex(0x5FD391, 0xC7F7DB),
            armBarGlow: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.32),
                dark: DashboardColorToken(0x5FD391, alpha: 0.48)
            ),
            insertionLine: .hex(0x1B7A41, 0x5FD391),
            insertionBarEdge: .hex(0x125C30, 0x3FBF77),
            insertionBarCenter: .hex(0x2B9A57, 0x86E8AF),
            insertionGlow: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.34),
                dark: DashboardColorToken(0x5FD391, alpha: 0.48)
            ),
            insertionCapFill: .hex(0x1B7A41, 0x7FE0A8),
            insertionCapRing: .hex(0xFFFFFF, 0x141C18),
            insertionCapGlow: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.30),
                dark: DashboardColorToken(0x5FD391, alpha: 0.55)
            ),
            ghostFill: .fixed(
                light: DashboardColorToken(0xDDF0E4, alpha: 0.52),
                dark: DashboardColorToken(0x1D3A2A, alpha: 0.36)
            ),
            ghostBorder: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.30),
                dark: DashboardColorToken(0x7FE0A8, alpha: 0.32)
            ),
            ghostContentOpacityLight: 0.26,
            ghostContentOpacityDark: 0.19,
            floatFill: .hex(0xFFFFFF, 0x1B2822),
            floatBorder: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.48),
                dark: DashboardColorToken(0x5FD391, alpha: 0.56)
            ),
            floatSpecular: .fixed(
                light: DashboardColorToken(0xFFFFFF, alpha: 1.0),
                dark: DashboardColorToken(0xBFF5D4, alpha: 0.18)
            ),
            floatShadowPrimary: .fixed(
                light: DashboardColorToken(0x0B3B20, alpha: 0.20),
                dark: DashboardColorToken(0x040E09, alpha: 0.72)
            ),
            floatShadowSecondary: .fixed(
                light: DashboardColorToken(0x0B3B20, alpha: 0.11),
                dark: DashboardColorToken(0x040E09, alpha: 0.44)
            ),
            floatShadowRing: .fixed(
                light: DashboardColorToken(0x1B7A41, alpha: 0.18),
                dark: DashboardColorToken(0x5FD391, alpha: 0.24)
            ),
            outsideCancelBorder: AlertColor.critical,
            insertionBarRadius: 99,
            insertionCapShape: .circle,
            insertionCapRadius: 3.5,
            floatCornerRadius: 11,
            slotCornerRadius: 7,
            showsFloatSpecular: true
        ),
        // 松绿 T1 升温色板: 晨露薄荷 → 翡翠松绿 → 暖阳金苔 → 落日松珀 → 枫叶赤陶
        heroThermal: DashboardHeroThermalPalette(
            idle: DashboardHeroThermalStop(
                top: .hex(0x5E6D64, 0x8DA096),
                bottom: .hex(0x4F5E55, 0x7E9187)
            ),
            levels: [
                DashboardHeroThermalStop(
                    top: .hex(0x237F46, 0xCFF7E0),
                    bottom: .hex(0x176234, 0x7DE0A5)
                ),
                DashboardHeroThermalStop(
                    top: .hex(0x218649, 0x86E8AF),
                    bottom: .hex(0x125C30, 0x3FBF77),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0x3FBF77, alpha: 0.22)),
                    glowRadius: 10
                ),
                DashboardHeroThermalStop(
                    top: .hex(0x7F6B0B, 0xEAEF8C),
                    bottom: .hex(0x615004, 0xC9B93B),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xC9B93B, alpha: 0.26)),
                    glowRadius: 12
                ),
                DashboardHeroThermalStop(
                    top: .hex(0xB5570A, 0xFFCA7A),
                    bottom: .hex(0x8F4104, 0xF0892E),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xF0892E, alpha: 0.32)),
                    glowRadius: 14
                ),
                DashboardHeroThermalStop(
                    top: .hex(0xBC3222, 0xFFA485),
                    bottom: .hex(0x8E2014, 0xF06454),
                    glow: .fixed(light: .clear, dark: DashboardColorToken(0xEA5645, alpha: 0.36)),
                    glowRadius: 16
                ),
            ]
        )
    )
}
