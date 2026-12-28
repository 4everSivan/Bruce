import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - 订阅 provider 凭证字段与引导描述

/// 单个凭证输入框的描述 (API key / AK / SK 共用同一组件).
struct APIKeyFieldDescriptor: Identifiable {
    let id: String // 取值键, 如 "apiKey" / "accessKey" / "secretKey"
    let label: String // 字段标题, 显示在输入框上方
    let placeholder: String
    let accessibilityLabel: String
    let isOptional: Bool

    init(
        id: String,
        label: String,
        placeholder: String,
        accessibilityLabel: String,
        isOptional: Bool = false
    ) {
        self.id = id
        self.label = label
        self.placeholder = placeholder
        self.accessibilityLabel = accessibilityLabel
        self.isOptional = isOptional
    }
}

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
