import AppKit
import BruceAppCore
import SwiftUI

/// 请求明细详情 Sheet（design/14 §4.2.6–§4.2.7；T46 从 RequestLogView 拆出）。
struct RequestLogDetailSheet: View {
    let entry: RequestLogEntryModel
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(SettingsDemoTokens.separator)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("身份") {
                        detailGrid([
                            ("时间", RequestLogFormat.dateTime(entry.occurredAt), true),
                            ("Agent", RequestLogViewModel.agentName(entry.agentId), false),
                            ("工程", entry.project ?? "—", false),
                            ("数据来源", "本机会话日志", false),
                        ])
                    }
                    section("模型") {
                        detailGrid([
                            ("模型", entry.displayModel, true),
                            ("原始模型名", entry.rawModel ?? entry.model ?? "—", true),
                            ("计价模型", entry.pricingModelText, true),
                            ("保真度", entry.fidelity == "exact" ? "精确（来源给出 Token 计数）" : "估算", false),
                        ])
                    }
                    section("Token") {
                        HStack(spacing: 8) {
                            tokenCell("新鲜输入", entry.input)
                            tokenCell("输出", entry.output)
                            tokenCell("缓存读", entry.cacheRead)
                            tokenCell("缓存写", entry.cacheCreation)
                        }
                        Text(tokenNote)
                            .font(.system(size: 10))
                            .foregroundStyle(SettingsDemoTokens.text3)
                            .padding(.top, 8)
                    }
                    section("性能") {
                        detailGrid([
                            ("速度", entry.speedText, false),
                            ("总耗时", RequestLogFormat.duration(entry.latencyMs), false),
                            ("首字", RequestLogFormat.duration(entry.firstTokenMs), false),
                            ("来源", entry.timingSourceText, false),
                        ])
                    }
                    section("费用") {
                        detailGrid([
                            ("合计", RequestLogFormat.rowCost(entry.costUsd), true),
                            ("状态", "\(entry.statusCode) · 已完成", false),
                        ])
                    }
                    section("请求 ID") {
                        HStack(spacing: 8) {
                            Text(entry.requestId)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(SettingsDemoTokens.text2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(copied ? "已复制" : "复制") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(entry.requestId, forType: .string)
                                copied = true
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(9)
                        .background(SettingsDemoTokens.bg, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
                        )
                    }
                }
                .padding(.horizontal, 18)
            }
        }
        .frame(width: 480)
        .frame(maxHeight: 560)
        .background(SettingsDemoTokens.surface)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 14))
                .foregroundStyle(SettingsDemoTokens.accent)
                .frame(width: 28, height: 28)
                .background(
                    SettingsDemoTokens.accent.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text("请求详情")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(RequestLogFormat.dateTime(entry.occurredAt)) · \(RequestLogViewModel.agentName(entry.agentId))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(SettingsDemoTokens.text3)
            content()
        }
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SettingsDemoTokens.separator.opacity(0.7))
                .frame(height: 1)
        }
    }

    private func detailGrid(_ rows: [(String, String, Bool)]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.0)
                        .font(.system(size: 10))
                        .foregroundStyle(SettingsDemoTokens.text3)
                    Text(row.1)
                        .font(.system(size: row.2 ? 10.8 : 12, design: row.2 ? .monospaced : .default))
                        .lineLimit(1)
                }
            }
        }
    }

    private func tokenCell(_ title: String, _ value: UInt64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(SettingsDemoTokens.text3)
            Text(RequestLogFormat.count(value))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .padding(.horizontal, 9)
        .background(SettingsDemoTokens.bg, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    private var tokenNote: String {
        entry.agentId == "antigravity"
            ? "Antigravity Token 口径：输入不含缓存，输出已包含思考；不再二次扣减或累加。"
            : "Token 口径与聚合一致：输入为已排除缓存的新鲜输入，输出为模型返回的完成量。"
    }
}
