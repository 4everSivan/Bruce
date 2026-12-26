import BruceAppCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    // MARK: - 菜单栏指标 (C293: 紧凑等高卡 + 无冗余标签与序号)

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
            Circle()
                .stroke(trackColor, lineWidth: 1.4)
                .frame(width: orbitRadius * 2, height: orbitRadius * 2)

            Circle()
                .trim(from: 0, to: CGFloat(ratio))
                .stroke(orbitColor, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: orbitRadius * 2, height: orbitRadius * 2)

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

    /// 模拟 macOS 菜单栏条带预览; `expanded` 为 true 时随「仅显示图标」伸展填满上排卡高, 保持底排零位移.
    func menuBarPreviewStrip(expanded: Bool) -> some View {
        let iconOnly = menuBarIconOnlyOptimistic ?? coordinator.menuBarIconOnly
        return ZStack(alignment: .top) {
            LinearGradient(
                colors: isPreviewLight
                    ? [Color(hex: "D8E1EC"), Color(hex: "C2CFDE"), Color(hex: "B0C0D4")]
                    : [Color(hex: "101319"), Color(hex: "17202E"), Color(hex: "0C0E14")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(maxWidth: .infinity, maxHeight: expanded ? .infinity : 54)
            .frame(height: expanded ? nil : 54)

            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 11.5))
                    Text("Finder")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(isPreviewLight ? Color.black.opacity(0.85) : Color.white.opacity(0.9))

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    menuBarPreviewIcon
                    if !iconOnly {
                        Text(menuBarPreviewText)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .foregroundStyle(isPreviewLight ? Color.black.opacity(0.9) : Color.white.opacity(0.95))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isPreviewLight ? Color.black.opacity(0.06) : Color.white.opacity(0.12))
                )

                Text(Date.now, format: .dateTime.hour().minute())
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isPreviewLight ? Color.black.opacity(0.65) : Color.white.opacity(0.72))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                (isPreviewLight ? Color.white.opacity(0.72) : Color(hex: "12141A").opacity(0.74))
                    .background(.ultraThinMaterial)
            )
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(isPreviewLight ? Color.black.opacity(0.08) : Color.white.opacity(0.08))
                    .frame(height: 1)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: expanded ? .infinity : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(iconOnly ? "菜单栏实时预览：仅显示图标" : "菜单栏实时预览：\(menuBarPreviewText)")
    }

    /// 紧凑拖拽已选列表 + 下方「+」待选胶囊 (C293: 移除冗余 #1 序号与标题行).
    var menuBarReorderableCardsSection: some View {
        let unselected = MenuBarMetric.allCases.filter { !model.menuBarMetrics.contains($0) }

        return VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 6) {
                ForEach(model.menuBarMetrics) { metric in
                    selectedMetricCard(metric)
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

            Spacer(minLength: 6)

            if !unselected.isEmpty {
                SettingsDemoTokens.separator.frame(height: 1)
                    .padding(.bottom, 8)

                CompactChipWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(unselected) { metric in
                        unselectedMetricChip(metric)
                    }
                }
            }
        }
        .padding(10)
    }

    /// 已选指标紧凑行: 6 点点阵手柄 + 图标与名称 + 实时数值 + 移除按钮.
    func selectedMetricCard(_ metric: MenuBarMetric) -> some View {
        let value = metricValue(metric)
        let canRemove = model.menuBarMetrics.count > 1

        return HStack(spacing: 8) {
            VStack(spacing: 2.5) {
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.2, height: 2.2)
                    Circle().frame(width: 2.2, height: 2.2)
                }
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.2, height: 2.2)
                    Circle().frame(width: 2.2, height: 2.2)
                }
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.2, height: 2.2)
                    Circle().frame(width: 2.2, height: 2.2)
                }
            }
            .foregroundStyle(SettingsDemoTokens.text3)
            .frame(width: 12, height: 18)
            .contentShape(Rectangle())
            .draggable(metric.rawValue)
            .help("拖拽调整展示顺序")

            Image(systemName: metric.systemImage)
                .font(.system(size: 12))
                .foregroundStyle(SettingsDemoTokens.accent)
                .frame(width: 16)

            Text(metric.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SettingsDemoTokens.text)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(SettingsDemoTokens.ok)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    SettingsDemoTokens.ok.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                )

            Button {
                var metrics = model.menuBarMetrics
                guard metrics.count > 1 else { return }
                metrics.removeAll { $0 == metric }
                withAnimation(motionSuppressed ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                    coordinator.setMenuBarMetrics(metrics)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(canRemove ? SettingsDemoTokens.danger.opacity(0.85) : SettingsDemoTokens.text3.opacity(0.3))
            }
            .buttonStyle(.plain)
            .disabled(!canRemove)
            .help(canRemove ? "从菜单栏移除" : "至少保留 1 项指标")
            .accessibilityLabel("移除\(metric.title)")
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(SettingsDemoTokens.bg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
        )
    }

    /// 待选指标紧凑「+」胶囊: 未满上限可一键添加, 满 3 项自动置灰.
    func unselectedMetricChip(_ metric: MenuBarMetric) -> some View {
        let value = metricValue(metric)
        let isFull = model.menuBarMetrics.count >= MenuBarMetricConfiguration.maximumCount

        return Button {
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
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isFull ? SettingsDemoTokens.text3 : SettingsDemoTokens.accent)
                Text(metric.title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(
                SettingsDemoTokens.surfaceSoft,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(SettingsDemoTokens.separator, lineWidth: 1)
            )
            .opacity(isFull ? 0.42 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isFull)
        .help(isFull ? "已达 3 项展示上限（当前：\(value)）" : "添加至菜单栏（当前：\(value)）")
        .accessibilityLabel("添加\(metric.title)")
    }
}

// MARK: - 紧凑流式换行容器 (待选指标胶囊)

private struct CompactChipWrapLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + verticalSpacing
                lineHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(
            width: maxWidth.isFinite ? maxWidth : usedWidth,
            height: subviews.isEmpty ? 0 : y + lineHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + verticalSpacing
                lineHeight = 0
            }
            view.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
