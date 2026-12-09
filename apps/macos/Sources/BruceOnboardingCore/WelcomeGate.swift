import Foundation

/// 首次启动欢迎向导的唯一判定 (C269, design/10 §4.2 R1)。
///
/// macOS 配置层与双端对拍表现层此前各写一份、且对 `welcomeCompletedVersion == 0`
/// 的处理不一致; 现统一在这里, 两层只做输入适配。
public enum WelcomeGate {
    /// - 已记录完成版本且达到当前欢迎版本: 不展示；
    /// - 未记录 (nil / 0) 但已完成基础授权 (同意条款 + 钥匙串访问): 存量用户平滑免打扰；
    /// - 其余情况展示。
    public static func shouldPresent(
        welcomeCompletedVersion: Int?,
        consentConfirmed: Bool,
        keychainAccessConfigured: Bool
    ) -> Bool {
        let completed = welcomeCompletedVersion ?? 0
        if completed > 0, completed >= OnboardingConfiguration.currentWelcomeVersion {
            return false
        }
        if completed == 0, consentConfirmed, keychainAccessConfigured {
            return false
        }
        return true
    }
}
