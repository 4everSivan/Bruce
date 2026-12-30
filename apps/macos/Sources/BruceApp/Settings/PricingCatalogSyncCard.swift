import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 维护页「模型价格表」卡 (09-模型价格表远端同步 §4.2 R5, 布局 1)

private enum PricingCardTokens {
    static let okTick = SettingsDemoTokens.ok
}

/// 三行 (自动同步 / 当前价格表 / 同步价格表) + 底部状态区 (pricing-sync-stage).
struct PricingCatalogSyncCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pricingSync: PricingCatalogSyncService
    /// C287: 同步中状态区遵守 300ms 门槛 + 500ms 最短保持, 避免卡片底部闪跳.
    @StateObject private var stageLoadingGate = DelayedLoadingGateObserver()
    @State private var manualSyncPending = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            card(now: context.date)
        }
        .onAppear {
            stageLoadingGate.update(isLoading: pricingSync.stage == .syncing)
        }
        .onChange(of: pricingSync.stage) { _, next in
            stageLoadingGate.update(isLoading: next == .syncing)
            guard manualSyncPending, next != .syncing else { return }
            manualSyncPending = false
            switch next {
            case .upToDate(let updatedAt, let count):
                model.postSettingsToast("模型价格表已是最新 · \(updatedAt)（\(count) 款）", tone: .ok)
            case .updated(let updatedAt, _, let added, let adjusted):
                model.postSettingsToast(
                    "价格表已更新至 \(updatedAt)（新增 \(added) / 调价 \(adjusted)）",
                    tone: .ok
                )
            case .restored(let updatedAt, _):
                model.postSettingsToast("已恢复内置基准价格表 · \(updatedAt)", tone: .info)
            case .idle, .syncing, .failed:
                // 失败已由 PricingCatalogSyncService 经 settingsErrorMessage 派发 Toast, 不重复.
                break
            }
        }
        .onDisappear {
            stageLoadingGate.reset()
        }
    }

    private func card(now: Date) -> some View {
        let lastSync = PricingCatalogPresentation.lastSyncSubtitle(
            pricingSync.lastSyncAt,
            now: now,
            calendar: .current
        )
        return FluentCard {
            VStack(spacing: 0) {
                // 行 1: 自动同步价格表 (24h 周期收进 hover tooltip)
                FluentRow(
                    PricingCopy.autoSyncTitle,
                    minHeight: MaintenanceBentoLayout.topRowHeight
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { pricingSync.autoSyncEnabled },
                            set: { pricingSync.setAutoSyncEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .help(PricingCopy.autoSyncSubtitle)

                // 行 2: 当前价格表 (来源/模型数在空闲状态槽呈现, 行内只留修订日期)
                FluentRow(
                    PricingCopy.currentCatalogTitle,
                    divided: true,
                    minHeight: MaintenanceBentoLayout.topRowHeight
                ) {
                    HStack(spacing: 8) {
                        Text(pricingSync.currentUpdatedAt)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(SettingsDemoTokens.text2)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        if pricingSync.currentSource == .synced {
                            Button(PricingCopy.restoreButton) {
                                pricingSync.restoreBuiltin()
                            }
                            .fluentButton()
                            // C307: 半宽卡内锁定按钮固有宽度, 防止被行内弹性布局压到 minWidth 64 后中文逐字换行.
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(!PricingCatalogPresentation.isRestoreButtonEnabled(for: pricingSync.stage))
                        }
                    }
                }

                // 行 3: 同步价格表 (C287: 按下即转 640ms 整圈 + 结束 Toast)
                FluentRow(
                    PricingCopy.syncCatalogTitle,
                    divided: true,
                    minHeight: MaintenanceBentoLayout.topRowHeight
                ) {
                    HStack(spacing: 10) {
                        Text(lastSync)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsDemoTokens.text3)
                            .lineLimit(1)
                            .fixedSize()
                        Button {
                            manualSyncPending = true
                            pricingSync.syncNow()
                        } label: {
                            HStack(spacing: 5) {
                                FullTurnSpinningIcon(
                                    systemName: "arrow.clockwise",
                                    isSpinning: pricingSync.stage == .syncing,
                                    font: .system(size: 11, weight: .medium)
                                )
                                Text(PricingCopy.syncButton)
                                    .lineLimit(1)
                            }
                        }
                        .fluentButton()
                        // C307: 固定按钮单行固有宽度, 避免与固定宽度 meta 挤占时被压缩成竖排.
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(!PricingCatalogPresentation.isSyncButtonEnabled(for: pricingSync.stage))
                    }
                }
                Spacer(minLength: 0)
                stage()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// C307: 常驻底部状态槽 —— 空闲时展示当前价格表来源摘要, 同步中/结果/失败就地替换.
    @ViewBuilder
    private func stage() -> some View {
        let display = PricingCatalogPresentation.stageDisplay(for: pricingSync.stage)
        let shouldShow: Bool = switch display {
        case .hidden:
            false
        case .spinner:
            stageLoadingGate.showsLoading
        case .confirmation, .failure:
            !stageLoadingGate.showsLoading
        }
        FluentCardSlot {
            Group {
                if shouldShow {
                    stageBody(display)
                } else if stageLoadingGate.showsLoading {
                    stageBody(.spinner(text: PricingCopy.syncingText))
                } else {
                    Text(
                        PricingCatalogPresentation.currentCatalogSubtitle(
                            source: pricingSync.currentSource,
                            modelCount: pricingSync.currentModelCount
                        )
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text3)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(SettingsDemoTokens.text2)
        }
    }

    @ViewBuilder
    private func stageBody(_ display: PricingStageDisplay) -> some View {
        switch display {
        case .hidden:
            EmptyView()
        case .spinner(let text):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(text)
            }
        case .confirmation(let text):
            HStack(spacing: 8) {
                Text("✓")
                    .fontWeight(.semibold)
                    .foregroundStyle(PricingCardTokens.okTick)
                Text(text)
            }
        case .failure(let title, let detail, _):
            // C329: 固定 64pt 状态槽内两行紧凑布局（标题 + 重试 / 单行说明 + tooltip）.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .foregroundStyle(SettingsDemoTokens.warn)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button(PricingCopy.retry) {
                        pricingSync.syncNow()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SettingsDemoTokens.accent)
                    .underline()
                    .fixedSize(horizontal: true, vertical: false)
                }
                Text(detail)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(detail)
            }
        }
    }
}
