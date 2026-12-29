import AppKit
import BruceAppCore
import SwiftUI

// MARK: - 维护页「软件更新」卡 (07-软件更新 §4.2 R3 / R4, 方案 B)

/// demo PART U 新增 token; 其余取自 SettingsDemoTokens.
private enum UpdateCardTokens {
    /// --accent #0a84ff（版本流箭头、更新说明链接、进度条填充）.
    static let accent = Color(hex: "0A84FF")
    /// --meter-track rgba(255,255,255,.12).
    static let meterTrack = Color.adaptive(
        light: Color.black.opacity(0.10),
        dark: Color.white.opacity(0.12)
    )
    /// .ok-tick #5ec273.
    static let okTick = Color(hex: "5EC273")
    /// .ver-flow .from 删除线 rgba(255,255,255,.35).
    static let strikethrough = Color.adaptive(
        light: Color.black.opacity(0.35),
        dark: Color.white.opacity(0.35)
    )
}

/// 三行 (自动检查 / 当前版本 / 检查更新) + 底部固定 64pt 状态槽 (C329: 方案 A · V2 紧凑横幅).
struct SoftwareUpdateCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updates: SoftwareUpdateService
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var showsNotesPopover = false
    /// C287: 检查更新 300ms 门槛 + 500ms 最短保持; 下载进度 0.5s 显露 + 1s 给出剩余时间.
    @StateObject private var checkLoadingGate = DelayedLoadingGateObserver()
    @State private var manualCheckPending = false
    @State private var downloadETACalculator = ProgressETACalculator()
    @State private var downloadETASnapshot: ProgressETASnapshot?
    @State private var downloadTickTask: Task<Void, Never>?
    @State private var wasDownloading = false

    var body: some View {
        // 「今天 HH:mm」跨午夜要变成日期, 按分钟重绘.
        TimelineView(.everyMinute) { context in
            card(now: context.date)
        }
        .onAppear {
            syncUpdatePhase(updates.phase)
        }
        .onChange(of: updates.phase) { _, next in
            syncUpdatePhase(next)
        }
        .onDisappear {
            checkLoadingGate.reset()
            stopDownloadTicker()
        }
    }

    private func syncUpdatePhase(_ phase: UpdatePhase) {
        checkLoadingGate.update(isLoading: phase == .checking)

        if case .available = phase {
            // 更新说明 popover 仅在 available 态存在；离开发布态时收起.
        } else if showsNotesPopover {
            showsNotesPopover = false
        }

        if manualCheckPending, phase != .checking {
            manualCheckPending = false
            if case .latest = phase {
                model.postSettingsToast("已是最新版本", tone: .ok)
            }
        }

        switch phase {
        case .downloading(_, let progress):
            let now = ProcessInfo.processInfo.systemUptime
            if !wasDownloading {
                wasDownloading = true
                downloadETACalculator.reset(startedAt: now)
                startDownloadTicker()
            }
            let fraction = UpdatePresentation.downloadFraction(progress)
            downloadETASnapshot = downloadETACalculator.update(fraction: fraction, at: now)
        case .ready(let release):
            let finishedDownload = wasDownloading
            wasDownloading = false
            stopDownloadTicker()
            downloadETASnapshot = nil
            if finishedDownload {
                model.postSettingsToast("\(release.version.tag) 已下载完成，重启后生效", tone: .ok)
            }
        default:
            if wasDownloading {
                wasDownloading = false
                stopDownloadTicker()
                downloadETASnapshot = nil
            }
        }
    }

    private func startDownloadTicker() {
        stopDownloadTicker()
        downloadTickTask = Task { @MainActor in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(250))
                } catch {
                    break
                }
                guard case .downloading(_, let progress) = updates.phase else {
                    break
                }
                let now = ProcessInfo.processInfo.systemUptime
                let fraction = UpdatePresentation.downloadFraction(progress)
                downloadETASnapshot = downloadETACalculator.update(fraction: fraction, at: now)
            }
        }
    }

    private func stopDownloadTicker() {
        downloadTickTask?.cancel()
        downloadTickTask = nil
    }

    private func card(now: Date) -> some View {
        let versionValue = UpdatePresentation.currentVersion(updates.localVersion)
        return FluentCard {
            VStack(spacing: 0) {
                FluentRow(
                    UpdateCopy.autoCheckTitle,
                    minHeight: MaintenanceBentoLayout.topRowHeight
                ) {
                    // C146: 状态由开关开合位置表达, 行内不再重复「已开启 / 已关闭」.
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { updates.autoCheckEnabled },
                            set: { updates.setAutoCheckEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .help(UpdateCopy.autoCheckSubtitle)
                FluentRow(
                    UpdateCopy.currentVersionTitle,
                    divided: true,
                    minHeight: MaintenanceBentoLayout.topRowHeight
                ) {
                    Text(versionValue)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(SettingsDemoTokens.text2)
                }
                FluentRow(
                    UpdateCopy.checkTitle,
                    divided: true,
                    minHeight: MaintenanceBentoLayout.topRowHeight
                ) {
                    Button {
                        manualCheckPending = true
                        Task { await updates.checkNow() }
                    } label: {
                        HStack(spacing: 5) {
                            FullTurnSpinningIcon(
                                systemName: "arrow.clockwise",
                                isSpinning: updates.phase == .checking,
                                font: .system(size: 11, weight: .medium)
                            )
                            Text(UpdateCopy.checkButton)
                        }
                    }
                    .fluentButton()
                    .disabled(updates.isDevelopmentBuild || !updates.phase.allowsManualCheck)
                }
                Spacer(minLength: 0)
                stage(now: now)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: 状态区

    /// C307: 常驻底部状态槽 —— 有阶段结果时就地呈现, 否则显示上次检查时间, 卡片高度不跳动.
    @ViewBuilder
    private func stage(now: Date) -> some View {
        let content = UpdatePresentation.stage(
            for: updates.phase,
            localVersion: updates.localVersion,
            canSelfInstall: updates.canSelfInstall,
            now: now,
            calendar: .current
        )
        let effectiveContent: UpdateStageContent? = {
            if updates.phase == .checking {
                return checkLoadingGate.showsLoading ? content : nil
            }
            if checkLoadingGate.showsLoading {
                return .spinner(text: UpdateCopy.checking)
            }
            return content == .hidden ? nil : content
        }()
        FluentCardSlot {
            Group {
                if let effectiveContent {
                    stageBody(effectiveContent)
                } else {
                    Text(
                        UpdatePresentation.lastCheckSubtitle(
                            updates.lastCheckAt,
                            now: now,
                            calendar: .current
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
    private func stageBody(_ content: UpdateStageContent) -> some View {
        switch content {
        case .hidden:
            EmptyView()
        case .spinner(let text):
            HStack(spacing: 8) {
                UpdateSpinner()
                Text(text)
            }
        case .confirmation(let text):
            HStack(spacing: 8) {
                okTick
                Text(text)
            }
        case .banner(let banner):
            availableStage(banner)
        case .download(let fraction, let meta, let actions):
            downloadStage(fraction: fraction, meta: meta, actions: actions)
        case .ready(let text, let actions):
            HStack(spacing: 8) {
                okTick
                Text(text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    actionButtons(actions)
                }
            }
        case .failure(let title, let detail, let actions):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .foregroundStyle(SettingsDemoTokens.warn)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    HStack(spacing: 10) {
                        actionButtons(actions)
                    }
                }
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(detail)
            }
        case .skipped(let text, let actions):
            HStack(spacing: 8) {
                Text(text)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    actionButtons(actions)
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func downloadStage(
        fraction: Double,
        meta: String,
        actions: [UpdateStageAction]
    ) -> some View {
        if downloadETASnapshot?.isVisible == true {
            let displayMeta: String = if let remaining = downloadETASnapshot?.remainingText, !remaining.isEmpty {
                "\(meta) · \(remaining)"
            } else {
                meta
            }
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        UpdateCardTokens.meterTrack
                        UpdateCardTokens.accent
                            .frame(width: proxy.size.width * fraction)
                            .animation(
                                motionSuppressed ? nil : .easeOut(duration: 0.3),
                                value: fraction
                            )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                }
                .frame(height: 4)
                HStack(spacing: 10) {
                    Text(displayMeta)
                        .font(.system(size: 11.5, design: .monospaced))
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    actionButtons(actions)
                }
            }
        } else {
            // C287: 0.5 秒门槛内先不显露进度条, 仅保留轻量取消入口避免极速任务闪跳.
            HStack(spacing: 10) {
                Text("正在连接下载源…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.text2)
                Spacer(minLength: 0)
                actionButtons(actions)
            }
        }
    }

    private var okTick: some View {
        Text("✓")
            .fontWeight(.semibold)
            .foregroundStyle(UpdateCardTokens.okTick)
    }

    // MARK: 横幅 (C329 方案 A · V2: 固定 64pt 槽内两行紧凑布局)

    @ViewBuilder
    private func availableStage(_ banner: UpdateBannerContent) -> some View {
        if let hint = banner.hint {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    bannerTitle(banner)
                    versionFlow(banner)
                    if let size = banner.sizeText {
                        sizeText(size)
                    }
                    Spacer(minLength: 0)
                    if !banner.fullNotes.isEmpty {
                        notesButton(banner)
                    }
                }
                .frame(height: 16)
                HStack(spacing: 10) {
                    Text(hint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsDemoTokens.text2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(hint)
                    Spacer(minLength: 8)
                    actionButtons(banner.actions)
                }
                .frame(height: 25)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    bannerTitle(banner)
                    versionFlow(banner)
                    if let size = banner.sizeText {
                        sizeText(size)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 16)
                HStack(spacing: 10) {
                    actionButtons(banner.actions)
                    Spacer(minLength: 8)
                    if !banner.fullNotes.isEmpty {
                        notesButton(banner)
                    }
                }
                .frame(height: 25)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func bannerTitle(_ banner: UpdateBannerContent) -> some View {
        Text(banner.title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(SettingsDemoTokens.text)
            .lineLimit(1)
    }

    private func versionFlow(_ banner: UpdateBannerContent) -> some View {
        HStack(spacing: 5) {
            Text(banner.fromVersion)
                .foregroundStyle(SettingsDemoTokens.text3)
                .strikethrough(color: UpdateCardTokens.strikethrough)
            Text("→")
                .fontWeight(.semibold)
                .foregroundStyle(UpdateCardTokens.accent)
            Text(banner.toVersion)
                .fontWeight(.semibold)
                .foregroundStyle(SettingsDemoTokens.text)
        }
        .font(.system(size: 11.5, design: .monospaced))
        .fixedSize(horizontal: true, vertical: false)
    }

    private func sizeText(_ size: String) -> some View {
        Text(size)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(SettingsDemoTokens.text3)
            .lineLimit(1)
            .padding(.leading, 3)
    }

    /// V2 排版: 「更新说明」位于动作行右端, 点击以 popover 展示全量更新说明 (不再内联撑高卡片).
    private func notesButton(_ banner: UpdateBannerContent) -> some View {
        Button {
            showsNotesPopover.toggle()
        } label: {
            Text(UpdateCopy.notesButton)
                .font(.system(size: 11.5))
                .foregroundStyle(UpdateCardTokens.accent)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .popover(isPresented: $showsNotesPopover, arrowEdge: .bottom) {
            notesPopover(banner)
        }
        .accessibilityLabel("\(UpdateCopy.notesButton) \(banner.toVersion)")
    }

    private func notesPopover(_ banner: UpdateBannerContent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(UpdateCopy.notesButton) · \(banner.toVersion)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SettingsDemoTokens.text)
            Text(banner.fullNotes)
                .font(.system(size: 11.5))
                .lineSpacing(3)
                .foregroundStyle(SettingsDemoTokens.text2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }

    // MARK: 动作

    private func actionButtons(_ actions: [UpdateStageAction]) -> some View {
        ForEach(actions, id: \.self) { action in
            Button(action.title) {
                perform(action)
            }
            .fluentButton(buttonRole(action.role))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func buttonRole(_ role: UpdateStageAction.Role) -> FluentButtonRole {
        switch role {
        case .primary: return .primary
        case .plain: return .plain
        case .link: return .link
        }
    }

    private func perform(_ action: UpdateStageAction) {
        switch action {
        case .downloadAndInstall:
            updates.startDownload()
        case .skipVersion:
            showsNotesPopover = false
            updates.skipCurrentVersion()
        case .openReleasePage:
            if case .available(let release) = updates.phase {
                NSWorkspace.shared.open(release.releasePageURL)
            }
        case .cancelDownload:
            updates.cancelDownload()
        case .installAndRelaunch:
            updates.installAndRelaunch()
        case .later:
            updates.postponeInstall()
        case .retry:
            Task { await updates.checkNow() }
        case .manualDownload:
            NSWorkspace.shared.open(UpdateRepository.latestReleasePageURL)
        case .resumeChecks:
            updates.resumeSkippedVersion()
        }
    }
}

// MARK: - 导航角标 (demo .nav-dot)

/// 6pt settings-accent 圆点 + 发光 (box-shadow 0 0 6px rgba(76,156,255,.8)).
struct SoftwareUpdateNavigationBadge: View {
    var body: some View {
        Circle()
            .fill(SettingsDemoTokens.accent)
            .frame(width: 6, height: 6)
            .shadow(color: Color(hex: "4C9CFF").opacity(0.8), radius: 3)
            .help(UpdateCopy.navigationBadge)
            .accessibilityLabel(UpdateCopy.navigationBadge)
    }
}

// MARK: - spinner (demo .update-spinner)

/// 12pt 圆环: meter-track 底环 + settings-accent 顶部弧, 0.8 秒一圈.
private struct UpdateSpinner: View {
    @Environment(\.motionSuppressed) private var motionSuppressed
    @State private var spinning = false

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(UpdateCardTokens.meterTrack, lineWidth: 2)
            Circle()
                .inset(by: 1)
                .trim(from: 0, to: 0.25)
                .stroke(SettingsDemoTokens.accent, lineWidth: 2)
                .rotationEffect(.degrees(-135))
        }
        .frame(width: 12, height: 12)
        .rotationEffect(.degrees(spinning ? 360 : 0))
        .animation(
            motionSuppressed ? nil : .linear(duration: 0.8).repeatForever(autoreverses: false),
            value: spinning
        )
        .onAppear { spinning = !motionSuppressed }
        .accessibilityHidden(true)
    }
}
