import AppKit
import BruceAppCore
import BruceOnboardingCore
import SwiftUI

extension SettingsView {
    // MARK: 顶栏 A3-a 出口路线胶囊 + 轻量弹层菜单

    func serviceRouteCapsule(
        for id: SubscriptionProviderID,
        egressState: SubscriptionServiceEgressState
    ) -> some View {
        let boundCode = egressState.countryCode
        let tooltip: String
        switch egressState {
        case .direct:
            tooltip = "当前：直连 — 点击切换查额出口"
        case let .protectedOK(code, tip):
            tooltip = "当前出口：\(code) · \(tip) — 点击切换"
        case let .failed(code, title, detail):
            tooltip = "当前出口：\(code) · \(title) · \(detail) — 点击切换"
        }

        return Button {
            showsRoutePopover.toggle()
        } label: {
            HStack(spacing: 4) {
                if let code = boundCode {
                    // 顶栏胶囊已选国家时仅展示纯净 16pt 同心圆形国旗 + ▾（不显示国家文字、不叠感叹号）
                    EgressCircularFlagView(countryCode: code, diameter: 16)
                } else {
                    Image(systemName: "globe")
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                    Text("直连")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.text2.opacity(0.75))
            }
            .padding(.leading, boundCode != nil ? 4 : 8)
            .padding(.trailing, 7)
            .frame(height: 24)
            .background(SettingsDemoTokens.window)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    egressState.isFailed
                        ? SettingsDemoTokens.issueBadge.opacity(0.55)
                        : (boundCode != nil ? SettingsDemoTokens.borderStrong : SettingsDemoTokens.separator),
                    lineWidth: 1
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .accessibilityLabel(boundCode.map { "\(id.displayName) 出口国家 \($0)" } ?? "\(id.displayName) 直连")
        .popover(isPresented: $showsRoutePopover, arrowEdge: .bottom) {
            routeMenuPopover(for: id, boundCode: boundCode)
        }
    }

    private func routeMenuPopover(
        for id: SubscriptionProviderID,
        boundCode: String?
    ) -> some View {
        let groups = coordinator.egressGroups.groups
        return VStack(alignment: .leading, spacing: 2) {
            routeMenuRow(
                isSelected: boundCode == nil,
                action: {
                    coordinator.updateEgressGroups { $0.remove(id) }
                    showsRoutePopover = false
                    model.postSettingsToast("\(id.displayName) 已切换为直连", tone: .ok)
                }
            ) {
                Image(systemName: "globe")
                    .font(.system(size: 12.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .frame(width: 15)
                Text("直连")
                    .font(.system(size: 12))
                    .foregroundStyle(SettingsDemoTokens.text)
            }

            SettingsDemoTokens.separator.frame(height: 1).padding(.vertical, 3)

            if groups.isEmpty {
                Text("暂无出口通道")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsDemoTokens.text3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else {
                ForEach(groups, id: \.country) { group in
                    let isSel = boundCode == group.country.uppercased()
                    let failed = channelIsFailed(group)
                    let name = Locale.current.localizedString(forRegionCode: group.country) ?? group.country
                    routeMenuRow(
                        isSelected: isSel,
                        action: {
                            coordinator.updateEgressGroups { try $0.assign(id, to: group.country) }
                            showsRoutePopover = false
                            model.postSettingsToast("\(id.displayName) 已切换至 \(name) (\(group.country))", tone: .ok)
                        }
                    ) {
                        EgressCircularFlagWithStatusView(
                            countryCode: group.country,
                            diameter: 15,
                            hasIssue: failed
                        )
                        Text("\(name) (\(group.country))")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsDemoTokens.text)
                        Spacer(minLength: 8)
                        if failed {
                            Text("校验失败")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(SettingsDemoTokens.issueBadge)
                        }
                    }
                }
            }

            SettingsDemoTokens.separator.frame(height: 1).padding(.vertical, 3)

            Button {
                showsRoutePopover = false
                subscriptionRailSelection = .egress
            } label: {
                HStack {
                    Text("出口校验")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SettingsDemoTokens.accent)
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.accent)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(6)
        .frame(minWidth: 210)
    }

    private func routeMenuRow<Label: View>(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(isSelected ? "✓" : "")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(SettingsDemoTokens.accent)
                    .frame(width: 13)
                label()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isSelected ? SettingsDemoTokens.accent.opacity(0.14) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 单行出口校验失败警示条

    func serviceEgressIssueBar(title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                SettingsIssueBadgeCircle(diameter: 14)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SettingsDemoTokens.issueBadge)
                    .fixedSize()
                Rectangle()
                    .fill(SettingsDemoTokens.separator)
                    .frame(width: 1, height: 11)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("排查 →") {
                subscriptionRailSelection = .egress
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(SettingsDemoTokens.accent)
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(SettingsDemoTokens.issueBadge.opacity(0.11))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(SettingsDemoTokens.issueBadge.opacity(0.34), lineWidth: 1)
        )
        .help("\(title) · \(detail)")
    }
}
