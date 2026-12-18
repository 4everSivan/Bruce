import BruceAppCore
import BruceOnboardingCore
import SwiftUI

/// Grok 订阅管理区内容壳 (本机 CLI 登录态 / 粘贴凭证).
struct GrokProviderSettingsSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var coordinator: OnboardingCoordinator

    @Binding var grokPasteText: String
    @Binding var grokEditing: Bool

    var body: some View {
        OfficialLocalProviderSettingsSection(
            id: .grok,
            available: model.grokLocalAvailable,
            missingHint: "未检测到 Grok 登录态, 请先通过 Grok CLI 登录 (~/.grok/auth.json)",
            pasteText: $grokPasteText,
            importFromLocal: { coordinator.importGrokFromLocal() },
            pasteHint: nil,
            isEditing: $grokEditing
        )
    }
}
