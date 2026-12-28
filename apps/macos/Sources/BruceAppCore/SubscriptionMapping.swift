import BruceOnboardingCore
import Foundation

// MARK: - Subscription mapping

extension PanelViewModelMapper {
    // MARK: 订阅卡

    func makeSubscription(
        _ artifact: AgentUsageArtifact,
        now: Date,
        providerOrder: [String],
        diagnostics: inout [PanelDiagnostic]
    ) -> SubscriptionViewModel? {
        // 按 provider 分组所有 service.
        // 同一 provider 的多个 service (多账号) 分组成一个 section;
        // 单个 service 直接作为 section.
        struct ProviderGroup {
            let providerID: String
            let displayName: String
            var services: [(service: AgentServiceItem, windows: [SubscriptionWindowRow], note: String?)] = []
        }
        var groups: [String: ProviderGroup] = [:]
        var groupOrder: [String] = []

        for service in artifact.services {
            let kind = service.kind
            let note = normalizedNote(service.note)
            let hasWindows = !service.windows.isEmpty
            let hasBalance = service.balance != nil

            if SubscriptionPresentationPolicy.shouldSkipPlaceholder(
                kind: kind,
                hasWindows: hasWindows,
                hasBalance: hasBalance,
                status: service.status
            ) {
                diagnostics.append(.serviceSkipped(
                    serviceID: service.id,
                    status: service.status,
                    note: note ?? ""
                ))
                continue
            }

            let providerID = SubscriptionPresentationPolicy.providerID(for: service)
            let idleGoogleOne = providerID == "googleOne" && service.status == "empty" && service.isCurrent == false
            if service.status != "ok" && !idleGoogleOne {
                diagnostics.append(.serviceIssue(
                    serviceID: service.id,
                    status: service.status,
                    note: note ?? ""
                ))
            }

            let windows = service.windows.compactMap { raw -> SubscriptionWindowRow? in
                parseWindow(raw, serviceID: service.id, now: now, diagnostics: &diagnostics)
            }
            // C186: 出口阻断快照的重置时间列统一显示「已拦截」，阻断优先于窗口过期「刷新中」。
            let displayWindows = applyingEgressBlockedText(windows, service: service)

            if SubscriptionPresentationPolicy.isProviderTemporarilyDisabled(providerID) {
                continue
            }
            let displayName = SubscriptionPresentationPolicy.displayName(
                serviceID: service.id, serviceName: service.name
            )

            if groups[providerID] == nil {
                groups[providerID] = ProviderGroup(providerID: providerID, displayName: displayName)
                groupOrder.append(providerID)
            }
            groups[providerID]?.services.append((service, displayWindows, note))
        }

        // 按 provider 组装 sections.
        var sections: [SubscriptionProviderSection] = []
        for providerID in groupOrder {
            guard let group = groups[providerID] else { continue }
            let services = group.services

            if services.count == 1 {
                // 单账号: 直接作为 section, 保持现有展示.
                // section 名称只用 provider 分组名 (不显示账号名, 无需区分);
                // accounts 携带单条记录 (供测试和 UI 取 lastSuccessText 等),
                // 但 isMultiAccount 为 false, 不触发折叠.
                let svc = services[0]

                let accountVM = CodexAccountViewModel(
                    id: svc.service.id,
                    name: SubscriptionPresentationPolicy.accountShortName(
                        from: svc.service.name, providerID: providerID
                    ),
                    plan: svc.service.plan,
                    status: svc.service.status,
                    note: svc.note,
                    windows: svc.windows,
                    lastSuccessText: lastSuccessText(for: svc.service, now: now),
                    lastSuccessAt: lastSuccessDate(for: svc.service),
                    hasProtectedSnapshot: svc.service.egress?.status == .blocked && svc.service.freshness == "stale",
                    isActive: svc.service.isCurrent ?? false
                )
                // C246: 单账号失败卡; 出口阻断时策略返回 nil, 由出口卡独占提示.
                let failureIssue = SubscriptionPresentationPolicy.failureIssue(
                    accounts: [SubscriptionFailureAccount(
                        name: accountVM.name,
                        status: svc.service.status,
                        failureKind: svc.service.failureKind,
                        note: svc.note
                    )],
                    egressBlocked: svc.service.egress?.status == .blocked
                )

                sections.append(SubscriptionProviderSection(
                    id: svc.service.id,
                    name: SubscriptionPresentationPolicy.groupDisplayName(providerID: providerID),
                    plan: svc.service.plan,
                    status: svc.service.status,
                    note: svc.note,
                    // T41: Ollama 的金额信息改由窗口 amountDetail 在进度条内展示,
                    // 旧快照残留的 extra 小字不再进入段头。
                    extraText: providerID == "ollama"
                        ? nil
                        : SubscriptionPresentationPolicy.extraText(normalizedNote(svc.service.extra)),
                    windows: svc.windows,
                    accounts: [accountVM],
                    collapsedWindow: nil,
                    balance: svc.service.balance.map { amount in
                        // currency=="credits" 为 Codex Credits 判别键 (非货币):
                        // label "Credits" + 千分位两位小数; 货币余额保持 balanceText;
                        // 两者均以 section 头部元数据胶囊渲染 (C011)。
                        if svc.service.currency == "credits" {
                            BalanceRow(creditsBalance: amount)
                        } else if providerID == "deepseek" {
                            // C305: DeepSeek 透传充值/赠金分项与可用状态; 旧快照缺分项时回退为充值=总额、赠金=0.
                            BalanceRow(
                                amount: amount,
                                currency: svc.service.currency,
                                toppedUpAmount: svc.service.toppedUpBalance ?? amount,
                                grantedAmount: svc.service.grantedBalance ?? 0,
                                isAvailable: svc.service.isAvailable ?? true
                            )
                        } else {
                            BalanceRow(amount: amount, currency: svc.service.currency)
                        }
                    },
                    accountCountText: nil,
                    egress: svc.service.egress,
                    hasProtectedSnapshot: svc.service.egress?.status == .blocked && svc.service.freshness == "stale",
                    // C224: 单账号段不渲染账号子卡, 上次成功时间提到 section 级供卡片直接呈现.
                    lastSuccessText: accountVM.lastSuccessText,
                    failureIssue: failureIssue
                ))
            } else {
                // 多账号: 分组成 section + accounts + collapsedWindow.
                let accountVMs: [CodexAccountViewModel] = services.map { item in
                    CodexAccountViewModel(
                        id: item.service.id,
                        name: SubscriptionPresentationPolicy.accountShortName(
                            from: item.service.name, providerID: providerID
                        ),
                        plan: item.service.plan,
                        status: item.service.status,
                        note: item.note,
                        // T41: 多账号沿用既定行为 (账号子卡仅窗口行), 不展示金额明细; 保留 pool 供双池切换.
                        windows: item.windows.map { row in
                            SubscriptionWindowRow(
                                label: row.label,
                                usedPercent: row.usedPercent,
                                resetText: row.resetText,
                                ownRow: row.ownRow,
                                windowMinutes: row.windowMinutes,
                                amountDetail: nil,
                                pool: row.pool
                            )
                        },
                        lastSuccessText: lastSuccessText(for: item.service, now: now),
                        lastSuccessAt: lastSuccessDate(for: item.service),
                        tag: SubscriptionPresentationPolicy.accountTag(
                            from: item.service.name,
                            providerID: providerID,
                            totalAccountCount: services.count
                        ),
                        hasProtectedSnapshot: item.service.egress?.status == .blocked && item.service.freshness == "stale",
                        isActive: item.service.isCurrent ?? false
                    )
                }
                // 未激活的 AGY 行展示独立历史，但不参与当前刷新结果和风险窗口汇总。
                let queried = providerID == "googleOne" ? accountVMs.filter { $0.status != "empty" } : accountVMs
                let groupStatus = queried.isEmpty ? "empty" : SubscriptionPresentationPolicy.codexGroupStatus(
                    from: queried.map(\.status)
                )
                let collapsed = SubscriptionPresentationPolicy.collapsedWindow(
                    from: queried
                )
                // C246: 多账号按 provider 聚合一张失败卡, 逐账号原因收进 tooltip.
                let failureAccounts = zip(accountVMs, services).map { account, item in
                    SubscriptionFailureAccount(
                        name: account.name,
                        status: item.service.status,
                        failureKind: item.service.failureKind,
                        note: item.note
                    )
                }
                let failureIssue = SubscriptionPresentationPolicy.failureIssue(
                    accounts: failureAccounts,
                    egressBlocked: services.contains { $0.service.egress?.status == .blocked }
                )

                sections.append(SubscriptionProviderSection(
                    id: providerID,
                    name: SubscriptionPresentationPolicy.groupDisplayName(providerID: providerID),
                    plan: nil,
                    status: groupStatus,
                    note: nil,
                    extraText: nil,
                    windows: [],
                    accounts: accountVMs,
                    collapsedWindow: collapsed,
                    balance: nil,
                    accountCountText: "\(accountVMs.count) 个账号",
                    egress: services.compactMap { $0.service.egress }.first(where: { $0.status == .blocked })
                        ?? services.compactMap { $0.service.egress }.first,
                    hasProtectedSnapshot: services.allSatisfy { $0.service.egress?.status == .blocked && $0.service.freshness == "stale" },
                    failureIssue: failureIssue
                ))
            }
        }

        guard !sections.isEmpty else {
            return nil
        }

        // 用户自定义顺序优先; 无自定义顺序时余额型沉底, 其余保持 artifact 顺序.
        let sorted: [SubscriptionProviderSection]
        if providerOrder.isEmpty {
            sorted = sections.enumerated().sorted { lhs, rhs in
                let lhsBalance = lhs.element.balance != nil
                let rhsBalance = rhs.element.balance != nil
                if lhsBalance != rhsBalance {
                    return !lhsBalance
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        } else {
            let orderIndex = Dictionary(
                providerOrder.enumerated().map { ($0.element, $0.offset) },
                uniquingKeysWith: { a, _ in a }
            )
            sorted = sections.enumerated().sorted { lhs, rhs in
                let lhsIdx = orderIndex[SubscriptionPresentationPolicy.providerID(forServiceID: lhs.element.id)] ?? Int.max
                let rhsIdx = orderIndex[SubscriptionPresentationPolicy.providerID(forServiceID: rhs.element.id)] ?? Int.max
                if lhsIdx != rhsIdx {
                    return lhsIdx < rhsIdx
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }

        return SubscriptionViewModel(
            sections: sorted,
            updatedText: updatedText(from: artifact.generatedAt)
        )
    }

    /// 订阅卡右上角更新时间: "最后更新 HH:mm" (24 小时制, 跟随 mapper 时区);
    /// generatedAt 解析失败返回 nil, 卡片不渲染该文案.
    func updatedText(from generatedAt: String) -> String? {
        guard let date = Self.parseISODate(generatedAt) else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = calendar.timeZone
        return "最后更新 " + formatter.string(from: date)
    }

    func parseWindow(
        _ raw: JSONValue,
        serviceID: String,
        now: Date,
        diagnostics: inout [PanelDiagnostic]
    ) -> SubscriptionWindowRow? {
        guard case .object(let object) = raw else {
            diagnostics.append(.windowDropped(serviceID: serviceID, reason: "窗口条目不是对象"))
            return nil
        }
        guard let label = object["label"]?.stringValue else {
            diagnostics.append(.windowDropped(serviceID: serviceID, reason: "缺少 label"))
            return nil
        }
        guard let usedPercent = object["usedPercent"]?.doubleValue else {
            diagnostics.append(.windowDropped(serviceID: serviceID, reason: "缺少 usedPercent: \(label)"))
            return nil
        }
        let clamped = min(100, max(0, usedPercent))
        let minutes = object["windowMinutes"]?.intValue
        let resetsAt = object["resetsAt"].flatMap(Self.parseResetDate)
        let pool = object["pool"]?.stringValue
        return SubscriptionWindowRow(
            label: PanelFormat.windowLabel(rawLabel: label, windowMinutes: minutes),
            usedPercent: clamped,
            resetText: PanelFormat.resetText(
                resetsAt: resetsAt,
                now: now,
                calendar: calendar
            ),
            ownRow: object["ownRow"]?.boolValue ?? false,
            windowMinutes: minutes,
            amountDetail: Self.parseWindowAmountDetail(object["amountDetail"]),
            pool: pool
        )
    }

    /// T41: 解析窗口金额明细; 缺字段或字段类型不符按无明细处理 (fail-closed 不展示).
    private static func parseWindowAmountDetail(
        _ raw: JSONValue?
    ) -> SubscriptionWindowAmountDetail? {
        guard case .object(let object)? = raw,
              let used = object["usedAmount"]?.doubleValue,
              let remaining = object["remainingAmount"]?.doubleValue,
              let currency = object["currency"]?.stringValue,
              !currency.isEmpty else {
            return nil
        }
        return SubscriptionWindowAmountDetail(
            usedAmount: used,
            remainingAmount: remaining,
            currency: currency
        )
    }

    /// 出口阻断快照（egress blocked + freshness stale）的窗口重置时间列改「已拦截」。
    /// 阻断期间不会再有成功查额，借用窗口的 resetsAt 不再前进，继续输出倒计时/过期后的
    /// 「刷新中」会误导为刷新在途；阻断态优先显示拦截结论，解除阻断后自动恢复真实倒计时。
    func applyingEgressBlockedText(
        _ windows: [SubscriptionWindowRow],
        service: AgentServiceItem
    ) -> [SubscriptionWindowRow] {
        guard service.egress?.status == .blocked,
              service.freshness == "stale" else {
            return windows
        }
        return windows.map { row in
            SubscriptionWindowRow(
                label: row.label,
                usedPercent: row.usedPercent,
                resetText: "已拦截",
                ownRow: row.ownRow,
                windowMinutes: row.windowMinutes,
                amountDetail: row.amountDetail,
                pool: row.pool
            )
        }
    }

    /// freshness=stale 且有 capturedAt 时显示"上次成功 HH:mm";
    /// freshness=fresh/unavailable 或无 capturedAt 时不显示.
    func lastSuccessText(
        for service: AgentServiceItem,
        now: Date
    ) -> String? {
        guard let date = lastSuccessDate(for: service) else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = calendar.timeZone
        let prefix = "上次成功 "
        return prefix + formatter.string(from: date)
    }

    /// 上次成功的真实时间; 口径与 lastSuccessText 相同, 无可用旧快照时为 nil.
    func lastSuccessDate(for service: AgentServiceItem) -> Date? {
        guard service.freshness == "stale", let capturedAt = service.capturedAt else {
            return nil
        }
        return Self.parseISODate(capturedAt)
    }
}

// JSONValue 读取访问器已下沉 BruceOnboardingCore (C268)。
