import BruceAppCore
import SwiftUI

/// 两池共用列宽。窄栏先收起重复的「已用」，再按池换行，保留完整的周期和数值。
struct GoogleOneQuotaSummary: View {
    let rows: [AccountQuotaDigest.PoolRow]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            columns(compact: false)
            columns(compact: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.title) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        title(row)
                        HStack(spacing: 12) {
                            value(row.fiveHour, label: "5h")
                            value(row.weekly, label: "每周")
                        }
                    }
                }
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(SettingsDemoTokens.text2)
    }

    private func columns(compact: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: compact ? 6 : 9, verticalSpacing: 4) {
            ForEach(rows, id: \.title) { row in
                GridRow {
                    title(row)
                    Text(compact ? "5h" : "5h 已用")
                    percent(row.fiveHour)
                    Text("·").foregroundStyle(SettingsDemoTokens.text3)
                    Text(compact ? "每周" : "每周 已用")
                    percent(row.weekly)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize()
    }

    private func title(_ row: AccountQuotaDigest.PoolRow) -> some View {
        Text(row.title).fontWeight(.medium).foregroundStyle(SettingsDemoTokens.text)
    }

    private func value(_ window: AccountQuotaWindowDigest?, label: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
            percent(window)
        }
    }

    private func percent(_ window: AccountQuotaWindowDigest?) -> some View {
        Text(window.map { "\($0.usedPercent)%" } ?? "—")
            .fontWeight(.semibold)
            .foregroundStyle(window?.level.settingsColor ?? SettingsDemoTokens.text2)
            .gridColumnAlignment(.trailing)
    }
}

extension AccountQuotaWindowDigest.Level {
    var settingsColor: Color {
        switch self {
        case .normal: SettingsDemoTokens.text
        case .warning: SettingsDemoTokens.warn
        case .critical: SettingsDemoTokens.danger
        }
    }
}
