import Foundation
import BruceOnboardingCore

/// 刷新触发原因; 与 `RefreshScope` 正交, 描述"为什么刷新"而非"刷新什么".
package enum RefreshTriggerReason: Equatable, Sendable {
    case timer
    case manual
    case wake
    /// 失败后的自动退避重试. 与 `.timer` / `.manual` 区分, 断网闸门据此
    /// 判断是否属于直接用户动作; `includesManual` 只负责额度预警抑制, 不再混用.
    case backoff
    /// 请求日志页前台轻观测: 只跑本机采集, 不参与主排程/告警/状态回调 (design/14 §4.2.11.5).
    case observe
}

/// 刷新范围: 全量 (`all`) 或定向到一组订阅 Provider (`subscriptionProviders`).
///
/// 定向范围把刷新目标从隐含的「整个 agentUsage」提升为显式集合; 定向运行
/// 仍走同一条调度/执行/发布链路, 只在 Collector 输入与快照合并阶段缩窄到目标.
package enum RefreshScope: Equatable, Sendable {
    /// 整个 agentUsage 模块 (默认, 与历史全量刷新语义一致).
    case all
    /// 定向到指定订阅 Provider 集合 (去重, 非空).
    case subscriptionProviders(Set<SubscriptionProviderID>)
}

extension RefreshScope {
    /// 定向目标 Provider 集合 (`.all` 返回空集).
    package var targetProviders: Set<SubscriptionProviderID> {
        switch self {
        case .all:
            return []
        case .subscriptionProviders(let providers):
            return providers
        }
    }

    /// 是否定向刷新 (仅含一个或一组 Provider, 不含整个模块).
    package var isTargeted: Bool {
        switch self {
        case .all:
            return false
        case .subscriptionProviders:
            return true
        }
    }
}

/// 单个订阅 Provider 的定向刷新状态回调 (独立于模块级 run state).
///
/// 设计: 定向刷新仍走模块级 `refreshing` 状态, 但按钮只消费目标 Provider 的
/// 该状态, 不消费 `busySubscriptionProviders` (凭证导入 busy), 避免凭证导入
/// 进行中被误显示为额度刷新.
package enum SubscriptionRefreshState: Equatable, Sendable {
    case started
    case finished
    case failed
    case cancelled
}

package struct RefreshIntent: Equatable, Sendable {
    package var reason: RefreshTriggerReason
    package var includesManual: Bool
    /// 刷新范围; 默认 `.all` 保持历史全量调用方源码兼容.
    package var scope: RefreshScope
    /// 本轮是否强制查询外部订阅额度 (手动刷新与窗口边界唤醒).
    /// 为 false 时仍可能因额度周期到期而查询, 由共享额度门禁 (`QuotaPolicyComputing.plan`, collector-policy) 判定.
    package var forceQuotaRefresh: Bool
    /// C212: Agent 卡卡内刷新只做本机会话采集, 不查询订阅额度;
    /// 上一份 services 由 pipeline 原样回填.
    package var localUsageOnly: Bool

    package init(
        reason: RefreshTriggerReason,
        includesManual: Bool,
        scope: RefreshScope = .all,
        forceQuotaRefresh: Bool = false,
        localUsageOnly: Bool = false
    ) {
        self.reason = reason
        self.includesManual = includesManual
        self.scope = scope
        self.forceQuotaRefresh = forceQuotaRefresh
        self.localUsageOnly = localUsageOnly
    }

    package static func manual() -> RefreshIntent {
        RefreshIntent(reason: .manual, includesManual: true, forceQuotaRefresh: true)
    }

    /// C212: 手动触发但只跑本地采集, 不发起订阅额度查询.
    package static func manualLocalUsage() -> RefreshIntent {
        RefreshIntent(
            reason: .manual,
            includesManual: true,
            forceQuotaRefresh: false,
            localUsageOnly: true
        )
    }

    /// 前台请求日志页的轻观测意图 (design/14 §4.2.11.5): 非手动、仅本机采集、
    /// 不推进主排程/告警/状态；由 RefreshScheduler.observeLocalUsage 使用.
    package static func observeLocal() -> RefreshIntent {
        RefreshIntent(
            reason: .observe,
            includesManual: false,
            forceQuotaRefresh: false,
            localUsageOnly: true
        )
    }

    package static func timer(forceQuotaRefresh: Bool = false) -> RefreshIntent {
        RefreshIntent(
            reason: .timer,
            includesManual: false,
            forceQuotaRefresh: forceQuotaRefresh
        )
    }

    package static func wake(forceQuotaRefresh: Bool = false) -> RefreshIntent {
        RefreshIntent(
            reason: .wake,
            includesManual: false,
            forceQuotaRefresh: forceQuotaRefresh
        )
    }

    /// 自动退避重试: includesManual 仅沿用上一轮的手动标记以抑制额度预警,
    /// 不表示本次是用户直接动作。scope 沿用失败轮的作用域 (C185),
    /// localUsageOnly 沿用失败轮的本地限定 (C334), 避免本地采集失败后的重试
    /// 放大成全量查询与其它 provider 的出口探测。
    package static func backoff(
        includesManual: Bool,
        scope: RefreshScope = .all,
        localUsageOnly: Bool = false
    ) -> RefreshIntent {
        RefreshIntent(
            reason: .backoff,
            includesManual: includesManual,
            scope: scope,
            localUsageOnly: localUsageOnly
        )
    }

    /// 构造定向刷新意图 (单 Provider 按钮点击入口).
    package static func subscription(_ provider: SubscriptionProviderID) -> RefreshIntent {
        RefreshIntent(
            reason: .manual,
            includesManual: true,
            scope: .subscriptionProviders([provider]),
            forceQuotaRefresh: true
        )
    }
}

package enum RefreshIntentMerge {
    package static func merge(existing: RefreshIntent?, incoming: RefreshIntent) -> RefreshIntent {
        guard let existing else { return incoming }
        // observe 不进入 pending 队列；若调用方误合并，保留非 observe 意图。
        if existing.reason == .observe { return incoming }
        if incoming.reason == .observe { return existing }
        let includesManual = existing.includesManual
            || incoming.includesManual
            || existing.reason == .manual
            || incoming.reason == .manual
        let reason: RefreshTriggerReason
        if includesManual {
            reason = .manual
        } else {
            reason = existing.reason
        }
        // 范围合并契约:
        // - 任一全量意图优先: 一次全量刷新不被局部请求削弱.
        // - 两个定向意图按 Provider 集合取并集 (去重).
        // - 全量 + 定向 = 全量.
        let scope: RefreshScope
        switch (existing.scope, incoming.scope) {
        case (.all, _), (_, .all):
            scope = .all
        case let (.subscriptionProviders(a), .subscriptionProviders(b)):
            scope = .subscriptionProviders(a.union(b))
        }
        return RefreshIntent(
            reason: reason,
            includesManual: includesManual,
            scope: scope,
            forceQuotaRefresh: existing.forceQuotaRefresh || incoming.forceQuotaRefresh,
            // C212: 只有两个意图都要求本地专用时才保持 localOnly; 任一全量意图
            // (含定时/手动全量) 合并后按全量执行, 不削弱既有刷新范围.
            localUsageOnly: existing.localUsageOnly && incoming.localUsageOnly
        )
    }
}
