import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 18pt 无框品牌图形（支持远端新增供应商 brandColor + 首字符降级，R1.4 / R7）

struct ModelPricingBrandIcon: View {
    let iconID: String
    let vendorID: String
    let displayName: String
    var fallbackLightHex: String? = nil
    var fallbackDarkHex: String? = nil
    var size: CGFloat = 18

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = Color(
            hex: ProviderBrandPalette.resolvedHex(
                for: iconID,
                isDark: colorScheme == .dark,
                fallbackLightHex: fallbackLightHex,
                fallbackDarkHex: fallbackDarkHex
            )
        )
        Group {
            if let shapes = ProviderBrandGlyph.resolvedShapes(for: iconID, size: size) {
                ZStack {
                    ForEach(Array(shapes.enumerated()), id: \.offset) { _, shape in
                        Path(shape.path)
                            .fill(shape.colorHex.map { Color(hex: $0) } ?? color, style: FillStyle(eoFill: shape.eoFill))
                            .opacity(shape.opacity)
                    }
                }
            } else {
                Text(String(displayName.prefix(1)).uppercased())
                    .font(.system(size: size * 0.62, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: size, height: size)
                    .background(color.opacity(colorScheme == .dark ? 0.16 : 0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Coding Plan 月付/年付/优惠实付/份数调整 Sheet

struct VendorBillingDetailSheet: View {
    let row: ResolvedCodingPlanRow
    let onSave: (String, CodingPlanBillingCycle, Int, Double?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTierId: String
    @State private var cycle: CodingPlanBillingCycle
    @State private var accountCount: Int
    @State private var customPriceText: String

    init(
        row: ResolvedCodingPlanRow,
        onSave: @escaping (String, CodingPlanBillingCycle, Int, Double?) -> Void
    ) {
        self.row = row
        self.onSave = onSave
        _selectedTierId = State(initialValue: row.activeTier.id)
        _cycle = State(initialValue: row.billingCycle)
        _accountCount = State(initialValue: max(1, row.accountCount))
        if let custom = row.customMonthlyPrice {
            _customPriceText = State(initialValue: String(format: "%.2f", custom))
        } else {
            _customPriceText = State(initialValue: String(format: "%.2f", row.totalPriceNative))
        }
    }

    private var currencySymbol: String { row.vendor.currency == .cny ? "¥" : "$" }

    private var canSave: Bool {
        if cycle == .custom {
            guard let val = Double(customPriceText.trimmingCharacters(in: .whitespaces)),
                  val.isFinite, val >= 0 else {
                return false
            }
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ModelPricingBrandIcon(
                    iconID: row.vendor.brandIconId,
                    vendorID: row.vendor.id,
                    displayName: row.vendor.displayName,
                    fallbackLightHex: row.vendor.brandColor.light,
                    fallbackDarkHex: row.vendor.brandColor.dark,
                    size: 20
                )
                Text("\(row.vendor.displayName) · 实付设置")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 10) {
                Picker("套餐档位", selection: $selectedTierId) {
                    ForEach(row.vendor.tiers) { tier in
                        Text("\(tier.name) (\(BillingPresentationPolicy.formatNativeMoney(amount: tier.monthly, currency: row.vendor.currency))/月)")
                            .tag(tier.id)
                    }
                }

                Picker("计费方式", selection: $cycle) {
                    Text("月付原价").tag(CodingPlanBillingCycle.monthly)
                    Text("年付折月").tag(CodingPlanBillingCycle.annual)
                    Text("优惠 / 自定义实付总额").tag(CodingPlanBillingCycle.custom)
                }
                .pickerStyle(.segmented)

                if cycle != .custom {
                    Stepper("订阅份数（多账号）：\(accountCount) 份", value: $accountCount, in: 1...20)
                        .font(.system(size: 12))
                } else {
                    HStack {
                        Text("当月实付总额 (\(row.vendor.currency.rawValue))")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsDemoTokens.text2)
                        Spacer()
                        HStack(spacing: 4) {
                            Text(currencySymbol)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text2)
                            TextField("0.00", text: $customPriceText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 110)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .fluentButton(.plain)
                Button("保存") {
                    let customVal = cycle == .custom
                        ? Double(customPriceText.trimmingCharacters(in: .whitespaces))
                        : nil
                    onSave(selectedTierId, cycle, accountCount, customVal)
                    dismiss()
                }
                .fluentButton(.primary)
                .disabled(!canSave)
            }
        }
        .padding(18)
        .frame(width: 390)
        .background(SettingsDemoTokens.window)
    }
}

// MARK: - 余额厂商手动补录充值 Sheet (R3.4)

struct ManualTopupSheet: View {
    let entry: BillingMonthEntry
    let monthKey: String
    let onSubmit: (String, String, String, Double, String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var currency = "CNY"
    @State private var date = Date()
    @State private var note = "手动补录充值"

    private var parsedAmount: Double? {
        guard let v = Double(amountText.trimmingCharacters(in: .whitespaces)),
              v.isFinite, v > 0 else { return nil }
        return v
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(entry.displayName) · 补录充值")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("充值金额")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    Picker("", selection: $currency) {
                        Text("CNY ¥").tag("CNY")
                        Text("USD $").tag("USD")
                    }
                    .labelsHidden()
                    .frame(width: 90)
                    TextField("200.00", text: $amountText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 120)
                }

                DatePicker("充值日期", selection: $date, displayedComponents: [.date])
                    .font(.system(size: 12))

                HStack {
                    Text("备注")
                        .font(.system(size: 12))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Spacer()
                    TextField("如 微信 / 支付宝充值", text: $note)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(width: 215)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .fluentButton(.plain)
                Button("确认补录") {
                    guard let amount = parsedAmount else { return }
                    let accountId = entry.ledgerEvents.first?.accountId ?? "\(entry.vendorId)_manual"
                    let iso = ISO8601DateFormatter().string(from: date)
                    let month = BillingPresentationPolicy.currentMonthKey(now: date)
                    onSubmit(accountId, iso, month, amount, currency, note)
                    dismiss()
                }
                .fluentButton(.primary)
                .disabled(parsedAmount == nil)
            }
        }
        .padding(18)
        .frame(width: 370)
        .background(SettingsDemoTokens.window)
    }
}

// MARK: - 月度账单 Markdown 导出 Sheet (R7.2)

struct MonthlyBillExportSheet: View {
    let monthLabel: String
    let markdown: String

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("导出月报 · \(monthLabel)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                Button(copied ? "已复制" : "复制 Markdown") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(markdown, forType: .string)
                    copied = true
                }
                .fluentButton(.primary)
            }

            ScrollView {
                Text(markdown)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(minHeight: 300, maxHeight: 380)
            .background(SettingsDemoTokens.bg)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .fluentButton(.plain)
            }
        }
        .padding(18)
        .frame(width: 560)
        .background(SettingsDemoTokens.window)
    }
}
