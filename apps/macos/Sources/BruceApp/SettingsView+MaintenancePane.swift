import AppKit
import BruceAppCore
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    // MARK: - 维护面板 (软件更新 + 数据 + 诊断)

    /// 维护: 软件更新 (方案 B 置顶), 清理可再生缓存 (仅本应用快照), 账单导出, 诊断包预览与导出.
    var maintenancePane: some View {
        VStack(alignment: .leading, spacing: 14) {
            paneCaption(UpdateCopy.caption)
            SoftwareUpdateCard()

            paneCaption(PricingCopy.caption)
            PricingCatalogSyncCard()

            paneCaption("数据")
            FluentCard {
                FluentRow("清理用量缓存", sub: "仅删除本应用快照, 不影响配置, 凭证与账单统计") {
                    Button("清理") {
                        showsClearCacheConfirm = true
                    }
                    .fluentButton(.danger)
                    .accessibilityHint("删除本应用生成的快照缓存, 不影响配置与凭证")
                }
                FluentRow("导出账单", sub: "token 用量与花费统计 CSV", divided: true) {
                    Button("导出…") {
                        exportBilling()
                    }
                    .fluentButton()
                    .accessibilityHint("选择位置保存 token 用量与花费统计 CSV")
                }
                if let dataActionMessage {
                    Text(dataActionMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .overlay(alignment: .top) {
                            SettingsDemoTokens.separator.frame(height: 1)
                        }
                }
            }

            paneCaption("诊断")
            FluentCard {
                FluentRow("诊断信息", sub: "最近采集错误与模块状态, 脱敏 JSON") {
                    Button("预览") {
                        do {
                            diagnosticsPreview = try diagnostics.preview()
                            model.setSettingsError(nil)
                            showsDiagnosticsPreview = true
                        } catch {
                            model.setSettingsError("诊断预览生成失败")
                        }
                    }
                    .fluentButton()
                    .accessibilityHint("显示导出前的脱敏 JSON 内容")
                }
                FluentRow("导出诊断包", sub: "脱敏后 zip, 不含 Artifact 与凭证", divided: true) {
                    Button("导出…") {
                        exportDiagnostics()
                    }
                    .fluentButton()
                    .accessibilityHint("选择位置保存不含业务数据的 ZIP 文件")
                }
            }
        }
        .confirmationDialog(
            "确认清理缓存?",
            isPresented: $showsClearCacheConfirm,
            titleVisibility: .visible
        ) {
            Button("清理", role: .destructive) {
                clearCache()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除本应用生成的快照缓存, 配置, 凭证与账单统计不受影响")
        }
    }

    func clearCache() {
        do {
            try coordinator.clearSnapshotCaches()
            dataActionMessage = "缓存已清理"
            model.setSettingsError(nil)
        } catch {
            dataActionMessage = nil
            model.setSettingsError("缓存清理失败")
        }
    }

    func exportBilling() {
        guard let csv = model.billingReportCSV() else {
            model.setSettingsError("暂无可导出的用量数据, 请先刷新")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.billingFilename()
        panel.message = "导出 token 用量与花费统计 (CSV)"
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }
        do {
            // BOM 保证 Excel 正确识别 UTF-8 中文.
            try ("\u{FEFF}" + csv).write(
                to: destination,
                atomically: true,
                encoding: .utf8
            )
            dataActionMessage = "账单已导出"
            model.setSettingsError(nil)
        } catch {
            dataActionMessage = nil
            model.setSettingsError("账单导出失败")
        }
    }

    static func billingFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "Bruce-billing-\(formatter.string(from: Date())).csv"
    }

    // MARK: - 诊断预览弹层

    var diagnosticsPreviewSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("诊断预览")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("关闭") {
                    showsDiagnosticsPreview = false
                }
                .keyboardShortcut(.cancelAction)
            }
            Text("以下内容与导出包中的 report.json 一致")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView([.horizontal, .vertical]) {
                Text(diagnosticsPreview)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel("脱敏诊断 JSON 预览")
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 460)
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = diagnostics.suggestedFilename()
        panel.message = "导出不含 Artifact、账号信息或凭证的最小诊断包"
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }
        do {
            try diagnostics.export(to: destination)
            model.setSettingsError(nil)
            announce("诊断包已导出")
        } catch {
            model.setSettingsError("诊断包导出失败, 未写入业务数据")
        }
    }

    func announce(_ message: String) {
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}
