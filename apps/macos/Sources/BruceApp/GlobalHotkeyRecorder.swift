import AppKit
import Carbon.HIToolbox
import BruceOnboardingCore
import SwiftUI

/// 全局快捷键交互式录制胶囊 (C293):
/// 点击胶囊进入录制态, 捕获下一个按键组合并提交校验; 已设快捷键在胶囊内附 `✕` 清除.
/// 校验失败以轻弹层提示, 保持所属行高恒定不打破 Bento 网格对齐.
struct GlobalHotkeyRecorder: View {
    @EnvironmentObject private var coordinator: OnboardingCoordinator
    @State private var isRecording = false
    @State private var recordingError: String?
    @State private var keyDownMonitor: Any?
    @State private var isHovering = false

    private var hasHotkey: Bool {
        coordinator.dashboardHotkey != nil
    }

    private var pillLabel: String {
        if isRecording { return "请按下快捷键…" }
        return coordinator.dashboardHotkey?.displayString ?? "点击录制"
    }

    private var pillLabelColor: Color {
        if isRecording { return SettingsDemoTokens.accent }
        return hasHotkey ? SettingsDemoTokens.text : SettingsDemoTokens.text3
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(pillLabel)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(pillLabelColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                isRecording
                    ? "正在录制全局快捷键，按 Esc 取消"
                    : (coordinator.dashboardHotkey?.displayString ?? "未设置全局快捷键，点击录制")
            )

            if hasHotkey && !isRecording {
                Button {
                    coordinator.setDashboardHotkey(nil)
                    recordingError = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(SettingsDemoTokens.text3)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("清除快捷键")
                .accessibilityLabel("清除全局快捷键")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, hasHotkey && !isRecording ? 7 : 10)
        .frame(height: 26)
        .background(
            SettingsDemoTokens.segTrack,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isRecording
                        ? SettingsDemoTokens.accent
                        : (isHovering ? SettingsDemoTokens.borderStrong : SettingsDemoTokens.separator),
                    lineWidth: isRecording ? 1.2 : 1
                )
        )
        .shadow(
            color: isRecording ? SettingsDemoTokens.accent.opacity(0.22) : .clear,
            radius: 3,
            x: 0,
            y: 0
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .help(isRecording ? "请按下包含修饰键的组合，Esc 取消" : "点击录制全局唤出快捷键")
        .popover(
            isPresented: Binding(
                get: { recordingError != nil },
                set: { presented in
                    if !presented { recordingError = nil }
                }
            ),
            arrowEdge: .top
        ) {
            if let recordingError {
                Label(recordingError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsDemoTokens.warn)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private func startRecording() {
        recordingError = nil
        isRecording = true
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKeyDown(event)
            return nil
        }
    }

    private func stopRecording() {
        if let keyDownMonitor {
            NSEvent.removeMonitor(keyDownMonitor)
            self.keyDownMonitor = nil
        }
        isRecording = false
    }

    private func handleKeyDown(_ event: NSEvent) {
        // Esc 且无修饰键: 取消录制
        if event.keyCode == UInt16(kVK_Escape),
           Self.modifiers(from: event.modifierFlags).isEmpty {
            recordingError = nil
            stopRecording()
            return
        }
        let hotkey = GlobalHotkey(
            keyCode: UInt32(event.keyCode),
            modifiers: Self.modifiers(from: event.modifierFlags)
        )
        switch hotkey.validation {
        case .valid:
            coordinator.setDashboardHotkey(hotkey)
            recordingError = nil
            stopRecording()
        case .requiresModifier:
            recordingError = "快捷键需至少一个修饰键，请重试"
        case .unsupportedKey:
            recordingError = "该键不支持，请换一个"
        case .systemReserved:
            recordingError = "该组合被系统保留，请换一个"
        }
    }

    /// 事件修饰标志 -> 修饰键列表 (只取四类修饰键).
    private static func modifiers(from flags: NSEvent.ModifierFlags) -> [HotkeyModifier] {
        var result: [HotkeyModifier] = []
        if flags.contains(.command) { result.append(.command) }
        if flags.contains(.control) { result.append(.control) }
        if flags.contains(.option) { result.append(.option) }
        if flags.contains(.shift) { result.append(.shift) }
        return result
    }
}
