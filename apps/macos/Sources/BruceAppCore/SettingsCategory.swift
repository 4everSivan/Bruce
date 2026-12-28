import Foundation

/// 设置窗口侧边栏分类 (C157 / C293 / C307): 从 SettingsView 私有枚举上移,
/// 供菜单栏仪表盘的空态 CTA 做深链；C293 起 macOS 将原独立「授权与隐私」收拢进基础配置页,
/// C307 起按使用频率重排为 基础配置 / 订阅服务 / 模型用量 / 模型计费 / 请求日志 / 系统维护.
package enum SettingsCategory: String, CaseIterable, Identifiable, Sendable {
    case general, subscription, agentUsage, modelPricing, requestLog, maintenance

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .general: return "基础配置"
        case .subscription: return "订阅服务"
        case .agentUsage: return "模型用量"
        case .modelPricing: return "模型计费"
        case .requestLog: return "请求日志"
        case .maintenance: return "系统维护"
        }
    }

    package var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .agentUsage: return "chart.bar"
        case .requestLog: return "list.bullet.rectangle"
        case .modelPricing: return "dollarsign.circle"
        case .subscription: return "cloud"
        case .maintenance: return "wrench.and.screwdriver"
        }
    }
}
