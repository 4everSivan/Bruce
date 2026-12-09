import BruceAppCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    // MARK: - 菜单栏指标

    func moveMenuBarMetric(
        _ dragged: MenuBarMetric,
        onto target: MenuBarMetric
    ) {
        var metrics = model.menuBarMetrics
        guard let fromIndex = metrics.firstIndex(of: dragged),
              let toIndex = metrics.firstIndex(of: target),
              fromIndex != toIndex else {
            return
        }
        metrics.remove(at: fromIndex)
        metrics.insert(dragged, at: toIndex)
        coordinator.setMenuBarMetrics(metrics)
    }

    var isPreviewLight: Bool {
        switch coordinator.appearanceMode {
        case .light: return true
        case .dark: return false
        case .system: return colorScheme == .light
        }
    }

    var liveQuotaRatio: Double {
        let summary = model.makeMenuBarSummary()
        let quotaPercentage: Double?
        if model.menuBarMetrics.contains(.minimumRemainingQuota) {
            quotaPercentage = summary.minimumRemainingQuota ?? summary.averageRemainingQuota
        } else {
            quotaPercentage = summary.averageRemainingQuota ?? summary.minimumRemainingQuota
        }
        guard let percentage = quotaPercentage, percentage.isFinite else { return 0.68 }
        return max(0.0, min(100.0, percentage)) / 100.0
    }

    func metricValue(_ metric: MenuBarMetric) -> String {
        let summary = model.makeMenuBarSummary()
        let formatter = MenuBarMetricFormatter()
        return formatter.string(for: metric, summary: summary)
    }

    var menuBarPreviewText: String {
        let summary = model.makeMenuBarSummary()
        let formatter = MenuBarMetricFormatter()
        return model.menuBarMetrics.map { formatter.string(for: $0, summary: summary, uppercaseUnit: true) }
            .joined(separator: " / ")
    }

    /// C183: 德系包豪斯单轨星规预览图标
    var menuBarPreviewIcon: some View {
        let ratio = liveQuotaRatio

        func colorForRatio(_ r: Double) -> Color {
            if r < 0.20 {
                return isPreviewLight ? Color(red: 0.86, green: 0.15, blue: 0.15) : Color(red: 1.0, green: 0.27, blue: 0.23)
            } else if r <= 0.50 {
                return isPreviewLight ? Color(red: 0.85, green: 0.47, blue: 0.02) : Color(red: 1.0, green: 0.72, blue: 0.0)
            } else {
                return isPreviewLight ? Color(red: 0.08, green: 0.50, blue: 0.24) : Color(red: 0.19, green: 0.82, blue: 0.35)
            }
        }

        let orbitColor = colorForRatio(ratio)
        let trackColor = isPreviewLight
            ? Color.black.opacity(0.18)
            : Color.white.opacity(0.22)

        let orbitRadius: CGFloat = 6.4
        let angleDeg = ratio * 360.0 - 90.0
        let angleRad = angleDeg * .pi / 180.0
        let satOffsetX = orbitRadius * cos(angleRad)
        let satOffsetY = orbitRadius * sin(angleRad)

        return ZStack {
            // 单轨底规
            Circle()
                .stroke(trackColor, lineWidth: 1.4)
                .frame(width: orbitRadius * 2, height: orbitRadius * 2)

            // 整体订阅额度弧线
            Circle()
                .trim(from: 0, to: CGFloat(ratio))
                .stroke(orbitColor, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: orbitRadius * 2, height: orbitRadius * 2)

            // 卫星定位点 (外圆 + 高光微核)
            Circle()
                .fill(orbitColor)
                .frame(width: 3.6, height: 3.6)
                .offset(x: satOffsetX, y: satOffsetY)

            Circle()
                .fill(isPreviewLight ? Color(white: 0.96) : Color.white)
                .frame(width: 1.5, height: 1.5)
                .offset(x: satOffsetX, y: satOffsetY)
        }
        .frame(width: 16, height: 16)
    }

    /// 模拟 macOS 菜单栏条带预览.
    var menuBarPreviewStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("菜单栏实时预览")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2)
                Spacer()
                Text("所见即所得 · 联动外观与排版")
                    .font(.system(size: 10.5))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            ZStack(alignment: .top) {
                LinearGradient(
                    colors: isPreviewLight
                        ? [Color(hex: "D8E1EC"), Color(hex: "C2CFDE"), Color(hex: "B0C0D4")]
                        : [Color(hex: "101319"), Color(hex: "17202E"), Color(hex: "0C0E14")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(height: 56)

                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "apple.logo")
                            .font(.system(size: 12))
                        Text("Finder")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(isPreviewLight ? Color.black.opacity(0.85) : Color.white.opacity(0.9))

                    Spacer()

                    HStack(spacing: 6) {
                        menuBarPreviewIcon
                        if !coordinator.menuBarIconOnly {
                            Text(menuBarPreviewText)
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        }
                    }
                    .foregroundStyle(isPreviewLight ? Color.black.opacity(0.9) : Color.white.opacity(0.95))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isPreviewLight ? Color.black.opacity(0.06) : Color.white.opacity(0.12))
                    )

                    HStack(spacing: 8) {
                        Image(systemName: "wifi")
                            .font(.system(size: 10.5))
                        Image(systemName: "switch.2")
                            .font(.system(size: 10.5))
                        Text(Date.now, format: .dateTime.hour().minute())
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(isPreviewLight ? Color.black.opacity(0.7) : Color.white.opacity(0.75))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    (isPreviewLight ? Color.white.opacity(0.7) : Color(hex: "12141A").opacity(0.7))
                        .background(.ultraThinMaterial)
                )
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(isPreviewLight ? Color.black.opacity(0.08) : Color.white.opacity(0.08))
                        .frame(height: 1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    /// 方案 B: 现代磁吸悬浮卡片区 (包含已选指标拖拽与待选指标池).
    var menuBarReorderableCardsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("已选指标")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text)
                Spacer()
                Text("\(model.menuBarMetrics.count) / \(MenuBarMetricConfiguration.maximumCount)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(SettingsDemoTokens.text3)
            }

            Text("菜单栏将按下列序号在左至右紧凑展示; 拖动点阵手柄调整顺序")
                .font(.system(size: 11.5))
                .foregroundStyle(SettingsDemoTokens.text2)

            VStack(spacing: 8) {
                ForEach(model.menuBarMetrics) { metric in
                    let order = (model.menuBarMetrics.firstIndex(of: metric) ?? 0) + 1
                    selectedMetricCard(metric, order: order)
                        .onDrop(
                            of: [.text],
                            delegate: LiveReorderDropDelegate<MenuBarMetric>(
                                target: metric,
                                motionSuppressed: motionSuppressed,
                                move: moveMenuBarMetric
                            )
                        )
                }
            }
            .animation(
                motionSuppressed ? nil : .spring(response: 0.25, dampingFraction: 0.8),
                value: model.menuBarMetrics
            )

            let unselected = MenuBarMetric.allCases.filter { !model.menuBarMetrics.contains($0) }
            if !unselected.isEmpty {
                SettingsDemoTokens.separator.frame(height: 1)
                    .padding(.vertical, 2)

                HStack {
                    Text("待选指标")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text)
                    Spacer()
                    if model.menuBarMetrics.count >= MenuBarMetricConfiguration.maximumCount {
                        Text("已达到 3 项展示上限")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsDemoTokens.warn)
                    }
                }

                VStack(spacing: 6) {
                    ForEach(unselected) { metric in
                        unselectedMetricCard(metric)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    /// 现代悬浮卡片: 点阵手柄 + 序号 + 图标与名称 + 实时数值 + 移除按钮.
    func selectedMetricCard(_ metric: MenuBarMetric, order: Int) -> some View {
        let value = metricValue(metric)
        let canRemove = model.menuBarMetrics.count > 1

        return HStack(spacing: 10) {
            // 6 点点阵手柄
            VStack(spacing: 2.5) {
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
            }
            .foregroundStyle(SettingsDemoTokens.text3)
            .frame(width: 14, height: 20)
            .contentShape(Rectangle())
            .draggable(metric.rawValue)
            .help("按住拖拽以调整指标在菜单栏的展示顺序")

            // 序号徽章
            Text("#\(order)")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text2)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(SettingsDemoTokens.surfaceHover, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

            // 图标与名称
            Image(systemName: metric.systemImage)
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsDemoTokens.accent)
                .frame(width: 18)

            Text(metric.title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text)

            Spacer()

            // 实时数值预览
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.ok)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(SettingsDemoTokens.ok.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

            // 移除按钮
            Button {
                var metrics = model.menuBarMetrics
                guard metrics.count > 1 else { return }
                metrics.removeAll { $0 == metric }
                withAnimation(motionSuppressed ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                    coordinator.setMenuBarMetrics(metrics)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13.5))
                    .foregroundStyle(canRemove ? SettingsDemoTokens.danger : SettingsDemoTokens.text3.opacity(0.3))
            }
            .buttonStyle(.plain)
            .disabled(!canRemove)
            .help(canRemove ? "从菜单栏移除" : "至少保留 1 项指标")
            .accessibilityLabel("移除\(metric.title)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(SettingsDemoTokens.bg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    /// 待选指标卡片: 图标与名称 + 实时数值 + 添加按钮.
    func unselectedMetricCard(_ metric: MenuBarMetric) -> some View {
        let value = metricValue(metric)
        let isFull = model.menuBarMetrics.count >= MenuBarMetricConfiguration.maximumCount

        return HStack(spacing: 10) {
            Image(systemName: metric.systemImage)
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsDemoTokens.text3)
                .frame(width: 18)

            Text(metric.title)
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsDemoTokens.text2)

            Spacer()

            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.text3)

            Button {
                var metrics = model.menuBarMetrics
                guard !metrics.contains(metric),
                      metrics.count < MenuBarMetricConfiguration.maximumCount else {
                    return
                }
                metrics.append(metric)
                withAnimation(motionSuppressed ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                    coordinator.setMenuBarMetrics(metrics)
                }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(isFull ? SettingsDemoTokens.text3.opacity(0.3) : SettingsDemoTokens.accent)
            }
            .buttonStyle(.plain)
            .disabled(isFull)
            .help(isFull ? "已达到 3 项展示上限" : "添加至菜单栏")
            .accessibilityLabel("添加\(metric.title)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SettingsDemoTokens.bg.opacity(0.45), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator.opacity(0.6), lineWidth: 1)
        )
        .opacity(isFull ? 0.6 : 1.0)
    }
}
