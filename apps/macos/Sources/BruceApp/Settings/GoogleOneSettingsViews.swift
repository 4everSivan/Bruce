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

/// 设置与首次引导共用同一组操作。每行都是独立的键盘焦点和点击目标。
struct GoogleOneLoginChoices: View {
    let login: () -> Void
    let importLocal: () -> Void

    var body: some View {
        FluentCard {
            LoginChoice(
                symbol: "globe", title: "浏览器登录", detail: "在浏览器中选择 Google 账号并授权",
                accessory: "arrow.up.right", primary: true, action: login
            )
            SettingsDemoTokens.separator.frame(height: 1).padding(.leading, 56)
            LoginChoice(
                symbol: "desktopcomputer", title: "从本机导入", detail: "使用 Antigravity 当前登录的账号",
                accessory: "chevron.right", primary: false, action: importLocal
            )
        }
    }

    private struct LoginChoice: View {
        let symbol: String
        let title: String
        let detail: String
        let accessory: String
        let primary: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(primary ? SettingsDemoTokens.accent : SettingsDemoTokens.text2)
                        .frame(width: 30, height: 30)
                        .background(primary ? SettingsDemoTokens.accent.opacity(0.12) : SettingsDemoTokens.surfaceHover,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SettingsDemoTokens.text)
                        Text(detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsDemoTokens.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: accessory)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovering || primary ? SettingsDemoTokens.accent : SettingsDemoTokens.text2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(hovering ? SettingsDemoTokens.surfaceHover : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityLabel(title)
            .accessibilityHint(detail)
        }
    }
}
