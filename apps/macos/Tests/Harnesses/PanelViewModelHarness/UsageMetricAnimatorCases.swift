import Foundation
@testable import BruceAppCore

/// C295 Token 用量卡原位数据更新插值与热力图变更检测单测。
enum UsageMetricAnimatorCases {
    private enum Failure: Error, CustomStringConvertible {
        case expectation(String)

        var description: String {
            switch self {
            case .expectation(let message):
                return message
            }
        }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() {
            throw Failure.expectation(message)
        }
    }

    static func run() throws {
        try tokenCountParsingAndInterpolation()
        try currencyParsingAndInterpolation()
        try percentAndBreakdownParsingAndInterpolation()
        try signedDayDeltaParsingAndInterpolation()
        try speedAndIdentityPillParsingAndInterpolation()
        try placeholderCrossfadeAvoidsZeroRamp()
        try emphasisPulseAndCrossfadeOpacityCurves()
        try heatmapChangedCellDetectionIsolatesRealDataUpdates()
    }

    private static func tokenCountParsingAndInterpolation() throws {
        try expect(
            UsageMetricAnimator.parseTokenCount("900") == .tokenCount(900),
            "纯整数 token 应精确解析"
        )
        try expect(
            UsageMetricAnimator.parseTokenCount("70.5K") == .tokenCount(70_500),
            "K 后缀应乘 1_000"
        )
        try expect(
            UsageMetricAnimator.parseTokenCount("124.3M") == .tokenCount(124_300_000),
            "M 后缀应乘 1_000_000"
        )
        try expect(
            UsageMetricAnimator.parseTokenCount("5.24B") == .tokenCount(5_240_000_000),
            "B 后缀应乘 1_000_000_000"
        )
        try expect(
            UsageMetricAnimator.parseTokenCount("—") == nil,
            "占位符不应解析为数值"
        )

        let fromVal = UsageMetricValue.tokenCount(124_000_000)
        let toVal = UsageMetricValue.tokenCount(126_000_000)
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "124M",
                toText: "126M",
                fromValue: fromVal,
                toValue: toVal,
                progress: 0
            ) == "124M",
            "progress=0 必须严格返回起始文案"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "124M",
                toText: "126M",
                fromValue: fromVal,
                toValue: toVal,
                progress: 0.5
            ) == "125M",
            "progress=0.5 应插值至 125M"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "124M",
                toText: "126M",
                fromValue: fromVal,
                toValue: toVal,
                progress: 1
            ) == "126M",
            "progress=1 必须严格返回目标文案"
        )
    }

    private static func currencyParsingAndInterpolation() throws {
        let fromCost = UsageMetricAnimator.parseCurrency("≈ ¥1.00")
        let toCost = UsageMetricAnimator.parseCurrency("≈ ¥2.00")
        try expect(
            fromCost == .currency(prefix: "≈ ¥", amount: 1.0, decimals: 2)
                && toCost == .currency(prefix: "≈ ¥", amount: 2.0, decimals: 2),
            "应解析带前缀人民币金额与小数位"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "≈ ¥1.00",
                toText: "≈ ¥2.00",
                fromValue: fromCost,
                toValue: toCost,
                progress: 0.5
            ) == "≈ ¥1.50",
            "人民币费用中点应平滑插值至 ≈ ¥1.50"
        )

        let fromSave = UsageMetricAnimator.parseCurrency("省 ¥1.20")
        let toSave = UsageMetricAnimator.parseCurrency("省 ¥1.60")
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "省 ¥1.20",
                toText: "省 ¥1.60",
                fromValue: fromSave,
                toValue: toSave,
                progress: 0.5
            ) == "省 ¥1.40",
            "缓存省费胶囊中点应平滑插值至 省 ¥1.40"
        )

        let threeDec = UsageMetricAnimator.parseCurrency("≈ ¥0.035")
        try expect(
            threeDec == .currency(prefix: "≈ ¥", amount: 0.035, decimals: 3),
            "3 位小额费用应保留 3 位小数精度"
        )
        try expect(
            UsageMetricAnimator.parseCurrency("—") == nil,
            "空成本占位不应解析为金额"
        )
    }

    private static func percentAndBreakdownParsingAndInterpolation() throws {
        let hitFrom = UsageMetricAnimator.parseBreakdown(UsageBreakdownItem(label: "缓存命中率", valueText: "90%"))
        let hitTo = UsageMetricAnimator.parseBreakdown(UsageBreakdownItem(label: "缓存命中率", valueText: "98%"))
        try expect(
            hitFrom == .percent(90) && hitTo == .percent(98),
            "缓存命中率应解析为无符号百分比"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "90%",
                toText: "98%",
                fromValue: hitFrom,
                toValue: hitTo,
                progress: 0.5
            ) == "94%",
            "缓存命中率中点应插值至 94%"
        )

        let inputItem = UsageBreakdownItem(label: "输入", value: 3_200_000)
        try expect(
            UsageMetricAnimator.parseBreakdown(inputItem) == .tokenCount(3_200_000),
            "四格细分 token 项应直接消费原始整数值"
        )
        try expect(
            UsageMetricAnimator.parsePercent("↑14%") == nil,
            "环比箭头文本不应误判为无符号命中率"
        )
    }

    private static func signedDayDeltaParsingAndInterpolation() throws {
        let down = UsageMetricAnimator.parseDayDelta("↓10%")
        let up = UsageMetricAnimator.parseDayDelta("↑10%")
        let flat = UsageMetricAnimator.parseDayDelta("持平")
        let capped = UsageMetricAnimator.parseDayDelta("↑999%+")
        try expect(
            down == .dayDelta(-10) && up == .dayDelta(10) && flat == .dayDelta(0) && capped == .dayDelta(999),
            "有符号环比应准确解析正/负/持平/封顶形态"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "↓10%",
                toText: "↑10%",
                fromValue: down,
                toValue: up,
                progress: 0.5
            ) == "持平",
            "负转正环比跨 0 时中点应自然经过持平"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "↑10%",
                toText: "↑999%+",
                fromValue: up,
                toValue: capped,
                progress: 1.0
            ) == "↑999%+",
            "封顶环比终帧必须严格保留 ↑999%+"
        )
    }

    /// C334: Agent 用量卡模型输出速度（无 ≈）与身份行胶囊原位插值单测。
    private static func speedAndIdentityPillParsingAndInterpolation() throws {
        try expect(PanelFormat.speedText(nil) == "—", "空速率应显示占位符 —")
        try expect(PanelFormat.speedText(0) == "—", "零速率应显示占位符 —")
        try expect(PanelFormat.speedText(0.42) == "0.4/s", "低速应保留 1 位小数且不含 ≈")
        try expect(PanelFormat.speedText(68.4) == "68/s", "常规速率应四舍五入取整且不含 ≈")
        try expect(!PanelFormat.speedText(112.6).contains("≈"), "速度文案不得包含 ≈")

        let slow = UsageMetricAnimator.parseSpeed("40/s")
        let fast = UsageMetricAnimator.parseSpeed("80/s")
        let sub = UsageMetricAnimator.parseSpeed("0.8/s")
        try expect(slow == .speed(40) && fast == .speed(80) && sub == .speed(0.8), "速度文案应准确解析")
        try expect(UsageMetricAnimator.parseSpeed("—") == nil, "占位符不应解析为速度")
        try expect(UsageMetricAnimator.parseSpeed("≈ 68/s") == nil, "带 ≈ 的旧文案不应误解析")
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "40/s",
                toText: "80/s",
                fromValue: slow,
                toValue: fast,
                progress: 0.5
            ) == "60/s",
            "速度中点应平滑插值至 60/s"
        )
        try expect(
            !UsageMetricAnimator.canInterpolate(from: nil, to: fast),
            "无样本占位 — 切换真实速度应走柔和淡切而非从 0 伪增长"
        )

        let shareFrom = UsageMetricAnimator.parseIdentityPill("占 20%")
        let shareTo = UsageMetricAnimator.parseIdentityPill("占 60%")
        let activeFrom = UsageMetricAnimator.parseIdentityPill("2 活跃")
        let activeTo = UsageMetricAnimator.parseIdentityPill("4 活跃")
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "占 20%",
                toText: "占 60%",
                fromValue: shareFrom,
                toValue: shareTo,
                progress: 0.5
            ) == "占 40%",
            "占比胶囊中点应平滑插值至 占 40%"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "2 活跃",
                toText: "4 活跃",
                fromValue: activeFrom,
                toValue: activeTo,
                progress: 0.5
            ) == "3 活跃",
            "活跃计数胶囊中点应平滑插值至 3 活跃"
        )
        try expect(
            !UsageMetricAnimator.canInterpolate(from: activeTo, to: shareTo),
            "全部页活跃数切单 Agent 占比应走柔和淡切"
        )
    }

    private static func placeholderCrossfadeAvoidsZeroRamp() throws {
        let placeholder = UsageMetricAnimator.parseBreakdown(UsageBreakdownItem(label: "缓存命中率", valueText: "—"))
        let target = UsageMetricAnimator.parseBreakdown(UsageBreakdownItem(label: "缓存命中率", valueText: "97%"))
        try expect(
            !UsageMetricAnimator.canInterpolate(from: placeholder, to: target),
            "占位符切真实值不应走数值从 0 伪计数"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "—",
                toText: "97%",
                fromValue: placeholder,
                toValue: target,
                progress: 0.2
            ) == "—",
            "淡切前半段保持旧占位"
        )
        try expect(
            UsageMetricAnimator.interpolatedText(
                fromText: "—",
                toText: "97%",
                fromValue: placeholder,
                toValue: target,
                progress: 0.6
            ) == "97%",
            "淡切后半段直落真实值"
        )
    }

    private static func emphasisPulseAndCrossfadeOpacityCurves() throws {
        try expect(UsageMetricAnimator.emphasisPulse(progress: 0) == 0, "起点脉冲为 0")
        try expect(UsageMetricAnimator.emphasisPulse(progress: 1) == 0, "终点脉冲为 0")
        try expect(abs(UsageMetricAnimator.emphasisPulse(progress: 0.5) - 1.0) < 0.001, "中点脉冲达峰 1.0")
        try expect(
            UsageMetricAnimator.crossfadeOpacity(progress: 0.5, isNumericInterpolation: true) == 1.0,
            "数值插值全程保持不透明度 1.0"
        )
        let dip = UsageMetricAnimator.crossfadeOpacity(progress: 0.38, isNumericInterpolation: false)
        try expect(dip >= 0.20 && dip <= 0.30, "非数值淡切在切换点温和下探至约 0.24")
    }

    private static func heatmapChangedCellDetectionIsolatesRealDataUpdates() throws {
        let day1 = UsageHeatmapCell(date: "2026-12-25", total: 100_000, level: 1)
        let day2Before = UsageHeatmapCell(date: "2026-12-26", total: 50_000, level: 1)
        let day2After = UsageHeatmapCell(date: "2026-12-26", total: 150_000, level: 2)

        // 真实数据刷新：仅第 1 格变更
        try expect(
            UsageMetricAnimator.changedHeatmapCellIndices(
                previous: [day1, day2Before],
                current: [day1, day2After]
            ) == [1],
            "同日窗口真实用量更新应仅命中变更格子"
        )

        // 主题 / 深浅切换：数据完全一致，不应误触发数据更新动效
        try expect(
            UsageMetricAnimator.changedHeatmapCellIndices(
                previous: [day1, day2After],
                current: [day1, day2After]
            ).isEmpty,
            "外观或主题切换导致重绘但数值未变时应返回空集"
        )

        // 跨日平移：日期错位，不应在整表误触发更新动效
        let day3 = UsageHeatmapCell(date: "2026-12-27", total: 0, level: 0)
        try expect(
            UsageMetricAnimator.changedHeatmapCellIndices(
                previous: [day1, day2After],
                current: [day2After, day3]
            ).isEmpty,
            "跨日窗口平移日期不等时应返回空集"
        )
    }
}
