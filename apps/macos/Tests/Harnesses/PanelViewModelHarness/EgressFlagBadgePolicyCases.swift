import Foundation

import BruceAppCore
import BruceOnboardingCore

/// 40pt 品牌徽章右下角出口国旗角标策略与矢量目录用例 (C284 · design/11 §3.2).
enum EgressFlagBadgePolicyCases {
    private struct Failure: Error, CustomStringConvertible { let description: String }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(description: message) }
    }

    static func run() throws {
        try unmanagedReturnsNone()
        try allowedValidCountryReturnsNormalizedFlagAndTooltip()
        try issueAlwaysOverridesCountryFlagAndBlockedFailsClosed()
        try blockedMismatchTooltipPreservesPrivacyMasking()
        try vectorCatalogCoversPopularCountriesAndAllValidISO()
        try nonVectorISOCountriesFallbackToEmojiAndInvalidFailClosed()
    }

    // MARK: 角标槽位策略

    private static func unmanagedReturnsNone() throws {
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: nil, hasIssue: false) == .none,
            "未分组且无告警服务不得展示任何右下角角标"
        )
    }

    private static func allowedValidCountryReturnsNormalizedFlagAndTooltip() throws {
        let withIP = EgressPresentationInfo(
            status: .allowed, reason: nil, expected: " jp ", observed: "JP", maskedIp: "203.104.***.***"
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: withIP, hasIssue: false)
                == .countryFlag(countryCode: "JP", tooltip: "探测出口：203.104.***.*** (JP)"),
            "放行态应返回归一化大写国家码与脱敏 IP 提示"
        )

        let withoutIP = EgressPresentationInfo(
            status: .allowed, reason: nil, expected: "US", observed: "US", maskedIp: nil
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: withoutIP, hasIssue: false)
                == .countryFlag(countryCode: "US", tooltip: "预设出口：US"),
            "无脱敏 IP 时应回退为预设出口提示"
        )

        let missingExpected = EgressPresentationInfo(
            status: .allowed, reason: nil, expected: nil, observed: "US", maskedIp: "104.28.***.***"
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: missingExpected, hasIssue: false) == .none,
            "缺少期望国家码时必须 fail-closed 不渲染国旗角标"
        )

        let invalidExpected = EgressPresentationInfo(
            status: .allowed, reason: nil, expected: "ZZ", observed: "ZZ", maskedIp: nil
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: invalidExpected, hasIssue: false) == .none,
            "非法国家码时必须 fail-closed 不渲染国旗角标"
        )
    }

    private static func issueAlwaysOverridesCountryFlagAndBlockedFailsClosed() throws {
        let blocked = EgressPresentationInfo(
            status: .blocked, reason: "EGRESS_COUNTRY_MISMATCH",
            expected: "JP", observed: "US", maskedIp: "104.28.***.***"
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: blocked, hasIssue: true) == .issue,
            "出口阻断态右下角必须让位给 ! 告警角标"
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: blocked, hasIssue: false) == .none,
            "阻断态即使外部未挂告警也不得错误展示放行国旗 (fail-closed)"
        )

        let allowed = EgressPresentationInfo(
            status: .allowed, reason: nil, expected: "SG", observed: "SG", maskedIp: "45.32.***.***"
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: allowed, hasIssue: true) == .issue,
            "出口放行但查额失败时, 右下角仍由 ! 告警角标接管, 不得双角标叠加"
        )
        try expect(
            EgressFlagBadgePolicy.cornerBadge(egress: nil, hasIssue: true) == .issue,
            "未分组服务刷新失败时仍展示 ! 告警角标"
        )
    }

    private static func blockedMismatchTooltipPreservesPrivacyMasking() throws {
        let withIP = EgressPresentationInfo(
            status: .blocked, reason: "EGRESS_COUNTRY_MISMATCH",
            expected: "JP", observed: "US", maskedIp: "104.28.***.***"
        )
        try expect(
            EgressFlagBadgePolicy.tooltip(for: withIP) == "预期 JP · 探测为 US · 出口 IP：104.28.***.***",
            "阻断不匹配提示应保留脱敏 IP 与国家对比"
        )

        let withoutIP = EgressPresentationInfo(
            status: .blocked, reason: "EGRESS_CN_DIRECT",
            expected: "SG", observed: "CN", maskedIp: nil
        )
        try expect(
            EgressFlagBadgePolicy.tooltip(for: withoutIP) == "预期 SG · 探测为 CN",
            "无脱敏 IP 的国内阻断提示应保留国家对比"
        )

        let allowedMinimal = EgressPresentationInfo(
            status: .allowed, reason: nil, expected: nil, observed: nil, maskedIp: nil
        )
        try expect(
            EgressFlagBadgePolicy.tooltip(for: allowedMinimal) == "出口已校验放行",
            "无国家与 IP 兜底提示应保持稳定"
        )
    }

    // MARK: 矢量目录与回退

    private static func vectorCatalogCoversPopularCountriesAndAllValidISO() throws {
        let popular = ["JP", "US", "SG", "GB", "DE", "KR"]
        for code in popular {
            guard case .vector(let country) = EgressFlagBadgePolicy.artwork(for: code) else {
                throw Failure(description: "常用国家 \(code) 必须命中精绘矢量国旗")
            }
            try expect(country.rawValue == code, "矢量枚举值应与国家码一致: \(code)")
        }

        for country in EgressFlagArtwork.VectorCountry.allCases {
            try expect(
                EgressCountryGroups.isValidCountryCode(country.rawValue),
                "矢量国旗目录成员 \(country.rawValue) 必须是合法 ISO 3166-1 两位国家码"
            )
            try expect(
                EgressFlagBadgePolicy.artwork(for: country.rawValue.lowercased()) == .vector(country),
                "小写国家码 \(country.rawValue.lowercased()) 应归一化并命中矢量国旗"
            )
        }
    }

    private static func nonVectorISOCountriesFallbackToEmojiAndInvalidFailClosed() throws {
        for code in ["IS", "ZA", "TR", "NZ", "MX"] {
            let expectedEmoji = EgressCountryGroups.flagEmoji(for: code)
            try expect(!expectedEmoji.isEmpty, "测试前置: \(code) 应有国旗 Emoji")
            try expect(
                EgressFlagBadgePolicy.artwork(for: code) == .emoji(expectedEmoji),
                "非常用合法 ISO 国家 \(code) 应自动回退至圆形裁切 Emoji"
            )
        }

        for invalid in ["", " ", "12", "ZZ", "EU", "JPN", "U"] {
            try expect(
                EgressFlagBadgePolicy.artwork(for: invalid) == .none,
                "非法国家码 '\(invalid)' 必须 fail-closed 返回 .none"
            )
        }
    }
}
