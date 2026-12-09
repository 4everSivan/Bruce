import BruceOnboardingCore
import SwiftUI

extension SettingsView {
    // MARK: - 授权与隐私面板

    var consentPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            FluentCard {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("模型用量")
                            .font(.system(size: 13))
                            .foregroundStyle(SettingsDemoTokens.text)
                        Text("允许按授权范围采集本机会话用量")
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsDemoTokens.text2)
                    }
                    Spacer()
                    Toggle("", isOn: moduleBinding(.agentUsage))
                        .labelsHidden()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                VStack(alignment: .leading, spacing: 6) {
                    Text("授权后应用将:")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    summaryLine("扫描本机 Agent 会话目录和 CC Switch 数据库 (只读)")
                    summaryLine("每 \(coordinator.refreshIntervalMinutes) 分钟自动刷新已授权模块")
                    let enabledProviders = coordinator
                        .enabledConfiguredSubscriptionProviders
                    if enabledProviders.isEmpty {
                        summaryLine("未配置启用的订阅额度 Provider, 不会访问云端额度接口")
                    } else {
                        let names = enabledProviders.map(\.displayName)
                            .joined(separator: " / ")
                        summaryLine("确认授权后查询已启用订阅 Provider 的云端额度: \(names)")
                    }
                    summaryLine("可随时在此撤销授权暂停采集")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .overlay(alignment: .top) {
                    SettingsDemoTokens.separator.frame(height: 1)
                }

                HStack {
                    if coordinator.consentConfirmed {
                        HStack(spacing: 6) {
                            FluentStatusDot(level: .ok)
                            Text("当前授权有效")
                                .font(.system(size: 12.5))
                                .foregroundStyle(SettingsDemoTokens.ok)
                        }
                    }
                    Spacer()
                    if coordinator.consentConfirmed {
                        Button("撤销全部授权") {
                            coordinator.revokeAllConsent()
                        }
                        .fluentButton(.danger)
                        .accessibilityHint("停止所有模块的自动采集")
                    } else {
                        Button("确认授权") {
                            coordinator.confirmConsent(
                                selectedModules: coordinator.selectedModules
                            )
                        }
                        .fluentButton(.primary)
                        .disabled(coordinator.selectedModules.isEmpty)
                        .accessibilityHint("允许已选模块按 \(coordinator.refreshIntervalMinutes) 分钟周期采集")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .overlay(alignment: .top) {
                    SettingsDemoTokens.separator.frame(height: 1)
                }
            }
        }
    }

    // MARK: - Helpers

    func moduleBinding(_ module: CollectorModule) -> Binding<Bool> {
        Binding(
            get: { coordinator.selectedModules.contains(module) },
            set: { selected in
                if selected {
                    coordinator.selectedModules.insert(module)
                } else {
                    coordinator.selectedModules.remove(module)
                }
            }
        )
    }

    func summaryLine(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle")
            .font(.caption)
            .foregroundStyle(SettingsDemoTokens.text2)
    }
}
