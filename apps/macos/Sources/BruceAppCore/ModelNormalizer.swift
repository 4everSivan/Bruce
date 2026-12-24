import Foundation
import BruceOnboardingCore

/// 跨源模型名归一化 (design 06 §4.1, C070 修订).
///
/// 只收敛「同一型号的不同写法」—— 渠道 / 厂商前缀、`[标记]`、快照日期与 `-latest` 后缀;
/// **不做跨型号别名合并** (C070 前的子串别名表会把 `glm-4.5` 记为 GLM 5.3、把任何含 `opus`
/// 的模型记为 Claude Opus 5.5、把 `deepseek-chat` 并入 `deepseek-v4.1-flash`, 不同单价的
/// 模型被混算). 费用不在这里计算: 采集端已按单价表为每个明细桶计价.
/// Windows 侧 `apps/win/viewmodel/src/analytics.rs` 逐条镜像本文件规则.
package enum ModelNormalizer {

    // MARK: - 规范键

    /// 规范键 (Canonical Key):
    /// 1. 小写、去首尾空白; 2. 截去第一个 `[` 起的标记; 3. 以最后一个 `/` 为界剥离前缀;
    /// 4. 剥离尾部冒号部署/路由标签 (仅当冒号前精确命中价格目录模型名);
    /// 5. 剥离尾部 `-YYYYMMDD`, 其次 `-MMDD`; 6. 剥离尾部 `-latest`.
    /// 例: "cline-pass/deepseek-v4.1-flash" -> "deepseek-v4.1-flash";
    ///     "deepseek-v4.1-flash:1214-cloud" -> "deepseek-v4.1-flash";
    ///     "anthropic/claude-3-7-sonnet-20250219" -> "claude-3-7-sonnet";
    ///     "deepseek-r1[thinking]" -> "deepseek-r1"; "gpt-5.4-preview" 保持不变.
    package static func canonicalKey(for rawName: String) -> String {
        var key = rawName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let bracket = key.firstIndex(of: "[") {
            key = String(key[..<bracket]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let slash = key.lastIndex(of: "/") {
            key = String(key[key.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // C282: 冒号部署/路由标签（如 `:1214-cloud`、`:free`）仅当冒号前精确命中价格目录模型名时剥离；
        // 目录外名称保留，避免把 `llama3:8b` / `llama3:70b` 等参数标签误合并成跨型号别名。
        if let colon = key.firstIndex(of: ":") {
            let base = String(key[..<colon])
            if !base.isEmpty,
               BuiltinModelPricingCatalog.allModels.contains(where: { $0.modelName.lowercased() == base }) {
                key = base
            }
        }
        // C261: 手写尾部日期剥离，避免每次调用现场编译正则。
        for digits in [8, 4] {
            guard let dash = key.lastIndex(of: "-") else { continue }
            let suffix = key[key.index(after: dash)...]
            if suffix.count == digits, suffix.allSatisfy(\.isNumber) {
                key = String(key[..<dash])
                break
            }
        }
        if key.hasSuffix("-latest") {
            key.removeLast("-latest".count)
        }
        return key.isEmpty ? "unknown" : key
    }

    // MARK: - 展示元数据

    /// 规范键 → 目录条目的一次性索引 (C261): 旧实现每次展示都线性归一化 100+ 条目录.
    private static let catalogByCanonicalKey: [String: BuiltinModelPricing] = {
        var lookup: [String: BuiltinModelPricing] = [:]
        for entry in BuiltinModelPricingCatalog.allModels {
            let key = canonicalKey(for: entry.modelName)
            if lookup[key] == nil {
                lookup[key] = entry
            }
        }
        return lookup
    }()

    /// 内置价格目录中与规范键精确相等 (目录模型名按同一规则归一) 的条目.
    private static func catalogEntry(for canonicalKey: String) -> BuiltinModelPricing? {
        catalogByCanonicalKey[canonicalKey]
    }

    /// 展示名: 目录精确命中取目录展示名, 否则即规范键本身 (不臆造名称).
    package static func displayName(for canonicalKey: String) -> String {
        catalogEntry(for: canonicalKey)?.displayName ?? canonicalKey
    }

    /// 厂商: 目录精确命中取目录厂商, 否则按规范键前缀推断, 未知为「其他」.
    package static func vendor(for canonicalKey: String) -> String {
        if let entry = catalogEntry(for: canonicalKey) {
            return entry.vendor
        }
        for (prefixes, vendor) in vendorPrefixes where prefixes.contains(where: { canonicalKey.hasPrefix($0) }) {
            return vendor
        }
        return "其他"
    }

    /// 前缀 → 厂商 (目录未收录时的兜底, 按序匹配).
    private static let vendorPrefixes: [([String], String)] = [
        (["claude"], "Anthropic"),
        (["gpt", "o1", "o3", "o4", "codex"], "OpenAI"),
        (["deepseek"], "DeepSeek"),
        (["glm", "codegeex"], "智谱 AI (Zhipu)"),
        (["kimi", "k2", "k3", "moonshot"], "Moonshot"),
        (["gemini"], "Google"),
        (["qwen"], "阿里云 (Qwen)"),
        (["doubao"], "字节跳动 (Doubao)"),
        (["step"], "StepFun"),
        (["grok"], "xAI"),
        (["minimax", "abab"], "MiniMax"),
        (["hunyuan", "hy3", "hy4"], "腾讯混元"),
    ]

    /// 模型品牌识别色 (纯展示, 不参与统计; 按规范键子串匹配, 按序取首个).
    package static func colorHex(for canonicalKey: String) -> String {
        for (needles, hex) in brandColors where needles.contains(where: { canonicalKey.contains($0) }) {
            return hex
        }
        return "#8E8E93"
    }

    private static let brandColors: [([String], String)] = [
        (["claude", "sonnet", "opus"], "#FF9F0A"),
        (["deepseek"], "#30D158"),
        (["glm", "zhipu"], "#40C8E0"),
        (["gpt", "openai", "codex"], "#0A84FF"),
        (["gemini", "google"], "#1A73E8"),
        (["qwen", "tongyi"], "#624AFF"),
        (["doubao", "bytedance"], "#007AFF"),
        (["kimi", "k3"], "#BF5AF2"),
        (["step"], "#FF375F"),
        (["grok", "xai"], "#FFFFFF"),
        (["minimax", "abab"], "#E03E2D"),
        (["mimo", "xiaomi"], "#FF6900"),
        (["hunyuan", "tencent", "hy3", "hy4"], "#00A3FF"),
        (["baichuan"], "#E64A19"),
    ]
}
