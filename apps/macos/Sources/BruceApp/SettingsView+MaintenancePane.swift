import AppKit
import BruceAppCore
import SwiftUI
import UniformTypeIdentifiers

/// 系统维护 Bento 固定行高 (C307): 上排功能卡 56pt、下排动作卡 48pt,
/// 配合底部 64pt 状态槽 / 32pt 底注还原 demo 的 232 / 128pt 卡片高度.
enum MaintenanceBentoLayout {
    static let topRowHeight: CGFloat = 56
    static let actionRowHeight: CGFloat = 48
}

extension SettingsView {
    // MARK: - 系统维护面板 (C307: 与基础配置页同构的 2×2 Bento)

    /// 系统维护: 上排「软件更新 / 模型价格表」等高常驻状态槽, 下排「数据 / 诊断」等高动作卡 + 安全底注.
    var maintenancePane: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 16) {
            GridRow {
                maintenanceCell("软件更新") {
                    SoftwareUpdateCard()
                }
                maintenanceCell("模型价格表") {
                    PricingCatalogSyncCard()
                }
            }
            GridRow {
                maintenanceCell("数据") {
                    maintenanceDataCard
                }
                maintenanceCell("诊断") {
                    maintenanceDiagnosticsCard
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

    private func maintenanceCell<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            bentoCaptionBar(title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var maintenanceDataCard: some View {
        FluentCard {
            VStack(spacing: 0) {
                FluentRow("清理用量缓存", minHeight: MaintenanceBentoLayout.actionRowHeight) {
                    Button("清理") {
                        showsClearCacheConfirm = true
                    }
                    .fluentButton(.danger)
                    .accessibilityHint("删除本应用生成的快照缓存, 不影响配置与凭证")
                }
                FluentRow("导出账单", divided: true, minHeight: MaintenanceBentoLayout.actionRowHeight) {
                    Button("导出…") {
                        exportBilling()
                    }
                    .fluentButton()
                    .accessibilityHint("选择位置保存 token 用量与花费统计 CSV")
                }
                Spacer(minLength: 0)
                maintenanceFootnote("仅删除快照缓存")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var maintenanceDiagnosticsCard: some View {
        FluentCard {
            VStack(spacing: 0) {
                FluentRow("诊断信息", minHeight: MaintenanceBentoLayout.actionRowHeight) {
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
                    .disabled(diagnosticExportActive)
                    .accessibilityHint("显示导出前的脱敏 JSON 内容")
                }
                FluentRow("导出诊断包", divided: true, minHeight: MaintenanceBentoLayout.actionRowHeight) {
                    Button("导出…") {
                        exportDiagnostics()
                    }
                    .fluentButton()
                    .disabled(diagnosticExportActive)
                    .accessibilityHint("选择位置保存不含业务数据的 ZIP 文件")
                }
                if diagnosticExportActive,
                   let snapshot = diagnosticExportSnapshot,
                   snapshot.isVisible {
                    diagnosticExportProgressStage(snapshot)
                }
                Spacer(minLength: 0)
                maintenanceFootnote("不含凭证与业务数据")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func maintenanceFootnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(SettingsDemoTokens.text3)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsDemoTokens.surfaceSoft)
            .overlay(alignment: .top) {
                SettingsDemoTokens.separator.frame(height: 1)
            }
    }

    func clearCache() {
        do {
            try coordinator.clearSnapshotCaches()
            model.postSettingsToast("用量快照缓存已清理", tone: .ok)
        } catch {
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
            model.postSettingsToast("账单已导出 · \(destination.lastPathComponent)", tone: .ok)
        } catch {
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

    /// C287: 诊断包后台分阶段导出进度条 (开始 0.5s 后显现, 1s 后给出剩余时间).
    private func diagnosticExportProgressStage(_ snapshot: ProgressETASnapshot) -> some View {
        let percent = Int((snapshot.fraction * 100).rounded())
        let stageTitle = diagnosticExportProgress?.stageTitle ?? "正在生成诊断包…"
        let meta: String = if let remaining = snapshot.remainingText, !remaining.isEmpty {
            "\(stageTitle) · \(percent)% · \(remaining)"
        } else {
            "\(stageTitle) · \(percent)%"
        }
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Color.primary.opacity(0.10)
                    SettingsDemoTokens.accent
                        .frame(width: proxy.size.width * snapshot.fraction)
                        .animation(
                            motionSuppressed ? nil : .easeOut(duration: 0.25),
                            value: snapshot.fraction
                        )
                }
                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            }
            .frame(height: 4)
            Text(meta)
                .font(.system(size: 11.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SettingsDemoTokens.text2)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            SettingsDemoTokens.separator.frame(height: 1)
        }
    }

    func exportDiagnostics() {
        guard !diagnosticExportActive else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = diagnostics.suggestedFilename()
        panel.message = "导出不含 Artifact、账号信息或凭证的最小诊断包"
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }
        let start = ProcessInfo.processInfo.systemUptime
        diagnosticExportActive = true
        diagnosticExportProgress = DiagnosticExportProgress(fraction: 0.05, stageTitle: "准备导出诊断包…")
        diagnosticExportETACalculator.reset(startedAt: start)
        diagnosticExportSnapshot = diagnosticExportETACalculator.update(fraction: 0.05, at: start)

        diagnosticExportTickTask?.cancel()
        diagnosticExportTickTask = Task { @MainActor in
            while !Task.isCancelled && diagnosticExportActive {
                do {
                    try await Task.sleep(for: .milliseconds(250))
                } catch {
                    break
                }
                guard diagnosticExportActive else { break }
                let now = ProcessInfo.processInfo.systemUptime
                let fraction = diagnosticExportProgress?.fraction ?? 0.05
                diagnosticExportSnapshot = diagnosticExportETACalculator.update(
                    fraction: fraction,
                    at: now
                )
            }
        }

        Task { @MainActor in
            defer {
                diagnosticExportTickTask?.cancel()
                diagnosticExportTickTask = nil
                diagnosticExportActive = false
                diagnosticExportProgress = nil
                diagnosticExportSnapshot = nil
            }
            do {
                try await diagnostics.exportWithProgress(to: destination) { progress in
                    diagnosticExportProgress = progress
                    let now = ProcessInfo.processInfo.systemUptime
                    diagnosticExportSnapshot = diagnosticExportETACalculator.update(
                        fraction: progress.fraction,
                        at: now
                    )
                }
                model.postSettingsToast("诊断包已导出 · \(destination.lastPathComponent)", tone: .ok)
            } catch {
                model.postSettingsToast("诊断包导出失败，未写入业务数据", tone: .danger)
            }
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
