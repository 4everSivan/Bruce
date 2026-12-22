import AppKit
import Foundation

/// Pure visibility/focus cadence policy for the request-log page
/// (design/14 §4.2.11.5). Kept separate so tests can exercise the timing rules
/// without a real window or scheduler.
package struct RequestLogRefreshPolicy: Equatable, Sendable {
    package var focusedInterval: TimeInterval
    package var unfocusedInterval: TimeInterval
    package var refocusMinimumGap: TimeInterval
    package var reloadDebounce: TimeInterval

    package init(
        focusedInterval: TimeInterval = 60,
        unfocusedInterval: TimeInterval = 120,
        refocusMinimumGap: TimeInterval = 10,
        reloadDebounce: TimeInterval = 0.25
    ) {
        self.focusedInterval = focusedInterval
        self.unfocusedInterval = unfocusedInterval
        self.refocusMinimumGap = refocusMinimumGap
        self.reloadDebounce = reloadDebounce
    }

    package func observeInterval(visible: Bool, focused: Bool) -> TimeInterval? {
        guard visible else { return nil }
        return focused ? focusedInterval : unfocusedInterval
    }

    package func shouldObserveOnFocus(
        visible: Bool,
        lastCycleCompletedAt: Date?,
        now: Date
    ) -> Bool {
        guard visible else { return false }
        guard let lastCycleCompletedAt else { return true }
        return now.timeIntervalSince(lastCycleCompletedAt) >= refocusMinimumGap
    }
}

/// macOS request-log foreground refresh coordinator (design/14 §4.2.11.5).
/// Single cadence source: calls the existing RefreshScheduler observation
/// intent, cancels/trampolines reloads (true debounce), and never touches the
/// scheduler's main quota schedule.
@MainActor
package final class RequestLogRefreshCoordinator {
    private let policy: RequestLogRefreshPolicy
    private let clock: @MainActor () -> Date
    private let timerScheduler: RunnerTimerScheduling
    private let observe: @MainActor () async -> LocalObservationOutcome
    private let onReload: @MainActor (_ manual: Bool) async -> Void

    private var visible = false
    private var focused = false
    private var lastCycleCompletedAt: Date?
    private var timerToken: RunnerTimerToken?
    private var reloadTimerToken: RunnerTimerToken?
    private var observationTask: Task<Void, Never>?
    private var manualReloadPending = false
    nonisolated(unsafe) private var focusObservers: [NSObjectProtocol] = []

    package convenience init(
        policy: RequestLogRefreshPolicy = RequestLogRefreshPolicy(),
        observe: @escaping @MainActor () async -> LocalObservationOutcome,
        onReload: @escaping @MainActor (_ manual: Bool) async -> Void
    ) {
        self.init(
            policy: policy,
            clock: { Date() },
            timerScheduler: DispatchRunnerTimerScheduler(),
            observe: observe,
            onReload: onReload
        )
    }

    init(
        policy: RequestLogRefreshPolicy = RequestLogRefreshPolicy(),
        clock: @escaping @MainActor () -> Date,
        timerScheduler: RunnerTimerScheduling,
        observe: @escaping @MainActor () async -> LocalObservationOutcome,
        onReload: @escaping @MainActor (_ manual: Bool) async -> Void
    ) {
        self.policy = policy
        self.clock = clock
        self.timerScheduler = timerScheduler
        self.observe = observe
        self.onReload = onReload
    }

    deinit {
        if !focusObservers.isEmpty {
            let center = NotificationCenter.default
            for observer in focusObservers {
                center.removeObserver(observer)
            }
        }
    }

    package func pageAppeared() {
        guard !visible else { return }
        visible = true
        registerFocusObservers()
        focused = NSApplication.shared.isActive
        cancelTimer()
        triggerObservation()
    }

    package func pageDisappeared() {
        guard visible else { return }
        visible = false
        focused = false
        unregisterFocusObservers()
        cancelTimer()
        cancelReloadTimer()
        manualReloadPending = false
    }

    /// Manual refresh reuses any in-flight observation (scheduler attaches too)
    /// and always reloads the existing request DB, even when skipped/failed.
    package func manualRefresh() async {
        guard visible else { return }
        manualReloadPending = true
        cancelTimer()
        if observationTask == nil {
            startObservationTask()
        }
        let task = observationTask
        await task?.value
    }

    /// Called when the scheduler's `localRefreshCycleID` advances for any real
    /// agentUsage cycle (background full refresh or another observer).
    package func schedulerCycleAdvanced(outcome: LocalObservationOutcome = .completed) {
        guard visible else { return }
        guard outcome != .skipped else { return }
        scheduleDebouncedReload()
    }

    private func registerFocusObservers() {
        guard focusObservers.isEmpty else { return }
        let center = NotificationCenter.default
        focusObservers.append(
            center.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.setFocused(true) }
            }
        )
        focusObservers.append(
            center.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.setFocused(false) }
            }
        )
    }

    private func unregisterFocusObservers() {
        let center = NotificationCenter.default
        for observer in focusObservers {
            center.removeObserver(observer)
        }
        focusObservers = []
    }

    func setFocused(_ next: Bool) {
        guard visible, focused != next else { return }
        focused = next
        cancelTimer()
        if focused {
            if policy.shouldObserveOnFocus(
                visible: visible,
                lastCycleCompletedAt: lastCycleCompletedAt,
                now: clock()
            ) {
                if observationTask == nil {
                    triggerObservation()
                }
            } else if observationTask == nil {
                scheduleNext()
            }
        } else if observationTask == nil {
            scheduleNext()
        }
    }

    private func triggerObservation() {
        guard visible, observationTask == nil else { return }
        cancelTimer()
        startObservationTask()
    }

    private func startObservationTask() {
        guard observationTask == nil else { return }
        observationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.observe()
            await self.finishObservation(outcome)
        }
    }

    private func finishObservation(_ outcome: LocalObservationOutcome) async {
        observationTask = nil
        lastCycleCompletedAt = clock()
        let shouldReload = manualReloadPending || outcome != .skipped
        let manual = manualReloadPending
        manualReloadPending = false
        if shouldReload {
            if manual {
                cancelReloadTimer()
                await onReload(true)
            } else {
                scheduleDebouncedReload()
            }
        }
        if visible {
            scheduleNext()
        }
    }

    private func scheduleNext() {
        guard visible, observationTask == nil else { return }
        cancelTimer()
        guard let interval = policy.observeInterval(visible: visible, focused: focused) else {
            return
        }
        timerToken = timerScheduler.schedule(after: interval) { [weak self] in
            self?.timerFired()
        }
    }

    private func timerFired() {
        timerToken = nil
        guard visible, observationTask == nil else { return }
        triggerObservation()
    }

    private func cancelTimer() {
        timerToken?.cancel()
        timerToken = nil
    }

    /// Cancel any pending reload timer and replace it: a true debounce (the
    /// previous queued task is cancelled, never allowed to fire together).
    private func scheduleDebouncedReload() {
        cancelReloadTimer()
        reloadTimerToken = timerScheduler.schedule(after: policy.reloadDebounce) { [weak self] in
            guard let self else { return }
            self.reloadTimerToken = nil
            Task { @MainActor [onReload] in
                await onReload(false)
            }
        }
    }

    private func cancelReloadTimer() {
        reloadTimerToken?.cancel()
        reloadTimerToken = nil
    }
}
