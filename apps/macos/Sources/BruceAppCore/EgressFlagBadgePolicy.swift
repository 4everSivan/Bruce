import BruceOnboardingCore
import Foundation

// MARK: - 40pt 品牌徽章右下角出口角标展示策略 (C284 · design/11 §3.2)

/// 订阅卡 40pt 品牌徽章右下角槽位的唯一呈现形态.
///
/// 告警角标 (`!`) 与出口国旗共用右下角槽位; 存在告警时由 `.issue` 接管,
/// 避免单枚徽章同时叠加两个角标造成视觉杂乱.
package enum EgressLogoCornerBadge: Equatable, Sendable {
    /// 未分组、无有效国家码, 或阻断态未处于告警时 fail-closed 不展示放行国旗.
    case none
    /// 存在出口阻断或刷新失败告警: 右下角展示既有橙色 `!` 告警角标.
    case issue
    /// 受保护且校验放行: 右下角展示 14pt 柔化圆形国旗角标 (含脱敏 IP 悬停提示).
    case countryFlag(countryCode: String, tooltip: String)
}

/// 14pt 圆形国旗角标的绘制载体: 常用出口国家走精绘矢量, 其余 ISO 国家回退系统国旗 Emoji.
package enum EgressFlagArtwork: Equatable, Sendable {
    /// 内置精绘矢量国旗覆盖的常用代理出口国家 (大写 ISO 3166-1 两位代码).
    package enum VectorCountry: String, CaseIterable, Equatable, Sendable {
        case jp = "JP"
        case us = "US"
        case sg = "SG"
        case gb = "GB"
        case de = "DE"
        case kr = "KR"
        case fr = "FR"
        case nl = "NL"
        case it = "IT"
        case ie = "IE"
        case ca = "CA"
        case au = "AU"
        case ch = "CH"
        case se = "SE"
        case no = "NO"
        case fi = "FI"
        case hk = "HK"
        case tw = "TW"
        case ru = "RU"
        case pl = "PL"
        case ua = "UA"
        case `in` = "IN"
        case th = "TH"
        case vn = "VN"
        case my = "MY"
        case br = "BR"
    }

    case vector(VectorCountry)
    case emoji(String)
    case none
}

/// 出口国旗角标纯策略: 判定 40pt 徽章角标槽位、生成脱敏悬停文案与解析国旗载体.
package enum EgressFlagBadgePolicy: Sendable {
    /// 判定 40pt 品牌徽章右下角应展示的角标.
    ///
    /// - Parameters:
    ///   - egress: collector 上报的出口探测结果; nil 表示未分组服务.
    ///   - hasIssue: 当前段是否存在独立展示的告警行 (出口阻断或非合并断网的刷新失败).
    package static func cornerBadge(
        egress: EgressPresentationInfo?,
        hasIssue: Bool
    ) -> EgressLogoCornerBadge {
        if hasIssue {
            return .issue
        }
        guard let egress, egress.status == .allowed else {
            return .none
        }
        guard let code = normalizedCountryCode(egress.expected) else {
            return .none
        }
        return .countryFlag(countryCode: code, tooltip: tooltip(for: egress))
    }

    /// 生成脱敏出口提示文案, 供国旗角标与阻断告警行共用.
    ///
    /// 遵守隐私最小暴露原则: 只展示国家代码与脱敏 IP, 不暴露完整公网 IP.
    package static func tooltip(for egress: EgressPresentationInfo) -> String {
        let expectedDisplay = normalizedCountryCode(egress.expected)
            ?? egress.expected?.trimmingCharacters(in: .whitespacesAndNewlines)
        let observedDisplay = normalizedCountryCode(egress.observed)
            ?? egress.observed?.trimmingCharacters(in: .whitespacesAndNewlines)

        if egress.status == .blocked,
           let expected = expectedDisplay,
           let observed = observedDisplay,
           !expected.isEmpty, !observed.isEmpty,
           expected != observed {
            let ipSuffix = egress.maskedIp.map { " · 出口 IP：\($0)" } ?? ""
            return "预期 \(expected) · 探测为 \(observed)\(ipSuffix)"
        }
        let expectedSuffix = expectedDisplay.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
        if let maskedIp = egress.maskedIp {
            return "探测出口：\(maskedIp)\(expectedSuffix)"
        } else if let expected = expectedDisplay, !expected.isEmpty {
            return "预设出口：\(expected)"
        } else {
            return "出口已校验放行"
        }
    }

    /// 为指定国家代码解析国旗绘制载体; 非合法两位 ISO 代码 fail-closed 返回 `.none`.
    package static func artwork(for rawCountryCode: String) -> EgressFlagArtwork {
        guard let code = normalizedCountryCode(rawCountryCode) else {
            return .none
        }
        if let vector = EgressFlagArtwork.VectorCountry(rawValue: code) {
            return .vector(vector)
        }
        let emoji = EgressCountryGroups.flagEmoji(for: code)
        return emoji.isEmpty ? .none : .emoji(emoji)
    }

    /// 归一化并校验 ISO 3166-1 两位国家代码; 非法输入返回 nil.
    package static func normalizedCountryCode(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard EgressCountryGroups.isValidCountryCode(normalized) else {
            return nil
        }
        return normalized
    }
}
