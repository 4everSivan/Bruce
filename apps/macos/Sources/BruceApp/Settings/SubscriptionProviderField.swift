import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 订阅 provider 的就地错误提示

/// 设置页 provider 行的就地错误提示 (橙色, 可诊断, 不回显凭证).
struct SubscriptionInlineErrorView: View {
    let provider: SubscriptionProviderID
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let message = model.subscriptionErrorMessages[provider] {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityLabel("\(provider.displayName) 错误: \(message)")
        }
    }
}
