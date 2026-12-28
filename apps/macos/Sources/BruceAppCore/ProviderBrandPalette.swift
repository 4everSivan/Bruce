import Foundation

// MARK: - ProviderBrandPalette

/// 订阅 Provider 品牌色板 (双端唯一事实源)。
///
/// Windows 端 apps/win/src/app.js 的 `PROVIDER_COLORS` 镜像本表 (既有约定:
/// 品牌色板以 mac 侧为唯一事实源)。Z.ai 自 C026 起改用官方锁版深色
/// #2D2D2D (取代旧蓝 #3859ff), 与 z.ai 官方 logo 的深色瓷砖保持一致。
package enum ProviderBrandPalette {
    /// 品牌色十六进制值; 未知 provider 返回中性灰 (与徽章兜底同一语义)。
    package static func hex(for providerID: String) -> String {
        switch providerID {
        case "kimi":
            return "#0a84ff"
        case "deepseek":
            return "#4d6bfe"
        case "volcengine":
            return "#ff6a00"
        case "zhipu":
            return "#2D2D2D"
        case "codex", "openai":
            return "#10a37f"
        case "claude":
            return "#191919"
        case "grok", "grokBot":
            return "#111111"
        case "opencodeGo", "opencode-go", "opencode":
            return "#8a63d2"
        case "stepfun":
            return "#0c5efc"
        case "jev":
            return "#e551ba"
        case "cline":
            return "#18181b"
        case "ollama":
            return "#000000"
        case "codebuddy":
            return "#5B3DF5"
        case "bailian":
            return "#615ced"
        case "minimax":
            return "#f23f5e"
        case "tencent":
            return "#006eff"
        case "copilot":
            return "#24292f"
        case "cursor":
            return "#18181b"
        case "googleOne", "google_one", "google-one", "google_ai", "gemini":
            return "#4285f4"
        default:
            return "#8e8e93"
        }
    }

    /// 品牌色兜底中性灰常量。
    package static let neutralFallbackHex = "#8e8e93"

    /// 深色品牌色 (claude / grok / grokBot / zhipu / cline / ollama / copilot / cursor): Nothing 主题深色表面不可读,
    /// `grokBot` 保持白色球体 `#FFFFFF`, `claude` 取高对比暖白 `#EAE6DF`, 其余按对应高对比浅色或 secondary 灰 `#999999` 兜底。
    package static func isDarkBrand(_ providerID: String) -> Bool {
        switch providerID {
        case "claude", "grok", "grokBot", "zhipu", "cline", "ollama", "copilot", "cursor":
            return true
        default:
            return false
        }
    }

    /// Nothing 深色表面下的深色品牌前景色; 非深色品牌返回 nil (沿用品牌本色)。
    package static func nothingDarkHex(for providerID: String) -> String? {
        guard isDarkBrand(providerID) else { return nil }
        switch providerID {
        case "claude":
            return "#EAE6DF"
        case "grokBot":
            return "#FFFFFF"
        case "copilot":
            return "#c9d1d9"
        case "cursor":
            return "#e4e4e7"
        default:
            return "#999999"
        }
    }

    /// 供远端动态新增供应商使用的品牌色解析 (T56, design/18 R1.4):
    /// 已内置 provider 走固定品牌色板 (深色模式取高对比色); 未内置的远端新供应商回落到
    /// coding-plans.json 声明的 `fallbackLightHex` / `fallbackDarkHex`, 仍缺省才回退中性灰。
    package static func resolvedHex(
        for providerID: String,
        isDark: Bool,
        fallbackLightHex: String? = nil,
        fallbackDarkHex: String? = nil
    ) -> String {
        let builtin = hex(for: providerID)
        if builtin != neutralFallbackHex {
            if isDark, let darkHex = nothingDarkHex(for: providerID) {
                return darkHex
            }
            return builtin
        }
        let candidate = isDark ? (fallbackDarkHex ?? fallbackLightHex) : fallbackLightHex
        if let candidate, isValidHexColor(candidate) {
            return candidate
        }
        return neutralFallbackHex
    }

    private static func isValidHexColor(_ text: String) -> Bool {
        guard text.count == 7, text.hasPrefix("#") else { return false }
        return text.dropFirst().allSatisfy(\.isHexDigit)
    }
}
