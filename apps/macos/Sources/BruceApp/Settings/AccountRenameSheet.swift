import BruceAppCore
import BruceOnboardingCore
import SwiftUI

// MARK: - AccountRenameRequest

/// 账号重命名请求: 只携带非敏感展示信息与同 Provider 现有名称,
/// 供弹窗做即时重名校验. 不含任何凭证.
struct AccountRenameRequest: Identifiable {
    let provider: SubscriptionProviderID
    let accountID: String

    var id: String { "\(provider.rawValue):\(accountID)"
    }
}

// MARK: - AccountRenameSheet
