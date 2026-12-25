import Foundation
import BruceOnboardingCore

/// 跨源模型名归一化 v2 (design 06 §4.1, C070 / C282 / C289).
///
/// 四阶段确定性幂等归并管道:
/// 1. 文本与通道清洗: 小写/空白、剥离 `[...]` 与仅含修饰词的尾部 `(...)`、`/` 与已知云平台点前缀、`@` 与分隔符统一;
/// 2. 冒号标签分类: 保留参数规模标签 (`:8b` / `:70b` / `:8x7b`, 可收敛纯量化后缀), 剥离一切部署/路由标签 (`:cloud` / `:fast` / `:free` / `:0`), 无论模型是否入目录;
/// 3. 迭代剥离尾部非型号修饰词: 从右向左剥离日期快照与部署/路由/加速/推理强度修饰词, 前置目录精确命中与 `listed:false + aliasOf` 显式别名短路, 并以短名护栏保护 `mistral-medium` 等本名;
/// 4. 目录最长连字符边界前缀锚定: 兜底未知渠道自定义尾标 (如 `-cpass` / `-hk`), 以型号身份词与子版本防线严禁跨型号/跨版本误合并;
/// 5. 未入目录新模型版本分隔符规范化: `claude-*` 保留 `-`, 其余系列统一收敛为 `.` (如 `glm-5-4` → `glm-5.4`).
///
/// Windows 侧 `apps/win/viewmodel/src/analytics.rs` 逐条镜像本文件规则.
package enum ModelNormalizer {

    // MARK: - 目录索引缓存 (随活动价卡热更新自动刷新)

    private struct CatalogIndex {
        let signature: String
        let byKey: [String: BuiltinModelPricing]
        /// 版本点/横杠中性键 → 目录规范键 (如 `deepseek-v4-1-flash` → `deepseek-v4.1-flash`).
        let versionNeutralToKey: [String: String]
        /// `listed == false` 且显式声明 `aliasOf` 的归一化别名映射 (同时索引中性键).
        let aliasByKey: [String: String]
        /// 按长度降序、字典序升序排列的 `(neutralKey, canonicalKey)` 锚点列表 (Stage 4).
        let anchorCandidates: [(neutral: String, canonical: String)]
    }

    private static let indexLock = NSLock()
    private nonisolated(unsafe) static var cachedIndex: CatalogIndex?

    private static func currentIndex() -> CatalogIndex {
        let catalog = BuiltinModelPricingCatalog.activeCatalog
        let sig = "\(catalog.updatedAt)#\(catalog.models.count)#\(catalog.modelAliases.count)#\(catalog.source.rawValue)"
        indexLock.lock()
        defer { indexLock.unlock() }
        if let existing = cachedIndex, existing.signature == sig {
            return existing
        }
        let built = buildIndex(signature: sig, models: catalog.models, aliases: catalog.modelAliases)
        cachedIndex = built
        return built
    }

    private static func buildIndex(
        signature: String,
        models: [BuiltinModelPricing],
        aliases: [String: String]
    ) -> CatalogIndex {
        var byKey: [String: BuiltinModelPricing] = [:]
        var neutralToKey: [String: String] = [:]
        for entry in models {
            let key = catalogBaseKey(entry.modelName)
            guard !key.isEmpty else { continue }
            if byKey[key] == nil {
                byKey[key] = entry
            }
            let neutral = versionNeutralKey(key)
            if neutralToKey[neutral] == nil {
                neutralToKey[neutral] = key
            }
        }

        var aliasByKey: [String: String] = [:]
        for (rawAlias, rawTarget) in aliases {
            let aliasKey = catalogBaseKey(rawAlias)
            let targetBase = catalogBaseKey(rawTarget)
            let resolvedTarget = byKey[targetBase] != nil
                ? targetBase
                : (neutralToKey[versionNeutralKey(targetBase)] ?? targetBase)
            guard !aliasKey.isEmpty, !resolvedTarget.isEmpty, aliasKey != resolvedTarget else { continue }
            aliasByKey[aliasKey] = resolvedTarget
            let neutralAlias = versionNeutralKey(aliasKey)
            if aliasByKey[neutralAlias] == nil {
                aliasByKey[neutralAlias] = resolvedTarget
            }
        }

        var anchors: [(neutral: String, canonical: String)] = byKey.keys.map { key in
            (neutral: versionNeutralKey(key), canonical: key)
        }
        for (aliasKey, target) in aliasByKey {
            let neutral = versionNeutralKey(aliasKey)
            if !anchors.contains(where: { $0.neutral == neutral }) {
                anchors.append((neutral: neutral, canonical: target))
            }
        }
        anchors.sort { lhs, rhs in
            if lhs.neutral.count != rhs.neutral.count {
                return lhs.neutral.count > rhs.neutral.count
            }
            return lhs.canonical < rhs.canonical
        }

        return CatalogIndex(
            signature: signature,
            byKey: byKey,
            versionNeutralToKey: neutralToKey,
            aliasByKey: aliasByKey,
            anchorCandidates: anchors
        )
    }

    private static func catalogBaseKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasSuffix("-latest") {
            s.removeLast("-latest".count)
        }
        return s
    }

    // MARK: - 规范键 (四阶段归并管道)

    package static func canonicalKey(for rawName: String) -> String {
        let index = currentIndex()
        var s = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty { return "unknown" }

        // Stage 1: 文本与通道清洗
        if let bracket = s.firstIndex(of: "[") {
            s = String(s[..<bracket]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 仅当尾部 (...) 全为已知部署/推理/日期修饰词时剥离 (保留 Orchestrator (Neon) 等型号标识)
        while s.hasSuffix(")"), let open = s.lastIndex(of: "(") {
            let innerStart = s.index(after: open)
            let innerEnd = s.index(before: s.endIndex)
            let inner = String(s[innerStart..<innerEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard isModifierOnlyGroup(inner) else { break }
            s = String(s[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let slash = s.lastIndex(of: "/") {
            s = String(s[s.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for prefix in cloudDotPrefixes {
            if s.hasPrefix(prefix) {
                let rest = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty {
                    s = rest
                    break
                }
            }
        }
        if let at = s.firstIndex(of: "@") {
            let base = String(s[..<at]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty {
                s = base
            }
        }
        if s.isEmpty { return "unknown" }

        // Stage 2: 冒号标签智能分类 (保留参数规模标签, 剥离一切部署/路由标签)
        if let colon = s.firstIndex(of: ":") {
            let rawBase = String(s[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTag = String(s[s.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawBase.isEmpty {
                if let preservedTag = classifyParamSizeColonTag(rawTag) {
                    let cleanBase = rawBase.contains("(") ? rawBase : collapseSeparators(rawBase)
                    return cleanBase.isEmpty ? "unknown" : "\(cleanBase):\(preservedTag)"
                } else {
                    s = rawBase
                }
            }
        }

        // 若保留了含身份词的括号 (如 "orchestrator (neon)"), 保持其原空格形式不强拆
        if s.contains("(") {
            return s.isEmpty ? "unknown" : s
        }

        s = collapseSeparators(s)
        if s.isEmpty { return "unknown" }

        // Stage 3: 从右向左迭代剥离尾部非型号修饰词 (前置目录精确命中 / aliasOf 短路)
        if let hit = lookupCatalogOrAlias(s, in: index) {
            return hit
        }

        for _ in 0..<16 {
            // 优先检查尾部 -YYYY-MM-DD
            if let stripped = stripTrailingIsoDate(s), canStrip(to: stripped, in: index) {
                s = stripped
                if let hit = lookupCatalogOrAlias(s, in: index) {
                    return hit
                }
                continue
            }
            guard let dash = s.lastIndex(of: "-") else { break }
            let prefix = String(s[..<dash])
            let tail = String(s[s.index(after: dash)...])
            guard isStrippableTrailingToken(tail, prefix: prefix),
                  canStrip(to: prefix, in: index) else {
                break
            }
            s = prefix
            if let hit = lookupCatalogOrAlias(s, in: index) {
                return hit
            }
        }

        // Stage 4: 目录最长连字符边界前缀锚定 (兜底未知渠道自定义尾标, 身份词/子版本防线)
        let neutralS = versionNeutralKey(s)
        for anchor in index.anchorCandidates {
            let prefixWithDash = anchor.neutral + "-"
            guard neutralS.hasPrefix(prefixWithDash) else { continue }
            let tailPart = String(neutralS.dropFirst(prefixWithDash.count))
            guard !tailPart.isEmpty else { continue }
            let tailTokens = tailPart.split(separator: "-").map(String.init)
            if !tailTokens.contains(where: { isIdentityOrVersionToken($0) }) {
                return anchor.canonical
            }
        }

        // Stage 5: 未入目录新模型版本分隔符规范化 (claude-* 保留 '-', 其余统一 '.')
        return canonicalizeUncatalogedVersionSeparator(s)
    }

    // MARK: - 归并辅助判定 (与 Windows analytics.rs 逐条同口径)

    private static let cloudDotPrefixes: [String] = [
        "global.anthropic.",
        "apac.anthropic.",
        "us.anthropic.",
        "eu.anthropic.",
        "us.deepseek.",
        "us.amazon.",
        "eu.amazon.",
        "us.meta.",
        "eu.meta.",
        "anthropic.",
        "mistral.",
        "amazon.",
        "meta.",
    ]

    private static let operationalModifiers: Set<String> = [
        // 部署 / 路由 / 计费修饰
        "cloud", "local", "direct", "api", "online", "offline",
        "proxy", "relay", "vip", "svip", "free", "paid",
        "enterprise", "standard", "dedicated", "flex", "priority",
        "batch", "tiered", "nitro", "floor", "exacto", "byok",
        // 速度 / 延迟修饰
        "fast", "faster", "speed", "instant",
        // 运行模式 / 生命周期 / 推理强度
        "thinking", "nothinking", "nonthinking", "extended", "reasoning",
        "search", "web", "latest", "current", "default", "stable",
        "beta", "alpha", "exp", "experimental",
        "1m", "200k",
        "minimal", "low", "medium", "med", "high", "xhigh",
        "effort", "mode",
    ]

    private static let identityTokens: Set<String> = [
        // 规模 / 定位档位
        "pro", "flash", "mini", "lite", "nano", "micro", "tiny", "small", "large",
        "air", "plus", "max", "ultra", "turbo", "long", "preview",
        // 家族 / 专精词
        "opus", "sonnet", "haiku", "fable", "mythos",
        "sol", "astra", "terra", "luna",
        "argon", "carbon", "hydrogen", "neon",
        "codex", "coder", "code", "chat", "reasoner", "instruct",
        "vision", "audio", "realtime", "embed", "embedding",
        "agent", "review", "lightning", "spark", "contributor",
    ]

    private static func lookupCatalogOrAlias(_ candidate: String, in index: CatalogIndex) -> String? {
        if index.byKey[candidate] != nil {
            return candidate
        }
        if let target = index.aliasByKey[candidate] {
            return target
        }
        let neutral = versionNeutralKey(candidate)
        if let canonical = index.versionNeutralToKey[neutral] {
            return canonical
        }
        if let target = index.aliasByKey[neutral] {
            return target
        }
        return nil
    }

    private static func versionNeutralKey(_ s: String) -> String {
        let chars = Array(s)
        guard chars.count >= 3 else { return s }
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        for i in chars.indices {
            if chars[i] == ".",
               i > 0, i + 1 < chars.count,
               chars[i - 1].isASCII && chars[i - 1].isNumber,
               chars[i + 1].isASCII && chars[i + 1].isNumber {
                out.append("-")
            } else {
                out.append(chars[i])
            }
        }
        return String(out)
    }

    private static func collapseSeparators(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        var prevDash = false
        for ch in s {
            if ch.isWhitespace || ch == "_" || ch == "-" {
                if !out.isEmpty && !prevDash {
                    out.append("-")
                    prevDash = true
                }
            } else {
                out.append(ch)
                prevDash = false
            }
        }
        if out.hasSuffix("-") {
            out.removeLast()
        }
        return out
    }

    private static func isAsciiDigits(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isDateToken(_ tok: String) -> Bool {
        guard isAsciiDigits(tok) else { return false }
        if tok.count == 8 || tok.count == 4 { return true }
        if tok.count == 6 && tok.hasPrefix("20") { return true }
        return false
    }

    private static func isModifierOnlyGroup(_ inner: String) -> Bool {
        let tokens = inner.split { $0.isWhitespace || $0 == "-" || $0 == "_" || $0 == "," || $0 == "/" }
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return false }
        return tokens.allSatisfy { tok in
            !identityTokens.contains(tok) && (isDateToken(tok) || operationalModifiers.contains(tok))
        }
    }

    private static func isParamSizeToken(_ tok: String) -> Bool {
        guard tok.count >= 2, let last = tok.last, last == "b" || last == "m" else { return false }
        let core = String(tok.dropLast())
        let parts = core.split(separator: "x", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 1 || parts.count == 2 else { return false }
        let isNum: (String) -> Bool = { part in
            let segs = part.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            return (segs.count == 1 || segs.count == 2) && segs.allSatisfy(isAsciiDigits)
        }
        return parts.allSatisfy(isNum)
    }

    private static func isQuantizationOrOperationalToken(_ tok: String) -> Bool {
        if operationalModifiers.contains(tok) || isDateToken(tok) { return true }
        if tok == "fp16" || tok == "bf16" || tok == "fp8" || tok == "fp4" || tok == "int4" || tok == "int8" || tok == "f16" || tok == "f32" {
            return true
        }
        // Ollama / GGUF 常见量化段: q4, q8, q4_k_m, k, m, s, l, 0, 1, iq4, xs, nl
        if tok.hasPrefix("q") && tok.count >= 2 {
            let rest = String(tok.dropFirst())
            if rest.first.map({ $0.isASCII && $0.isNumber }) == true { return true }
        }
        if tok.hasPrefix("iq") && tok.count >= 3 {
            let rest = String(tok.dropFirst(2))
            if rest.first.map({ $0.isASCII && $0.isNumber }) == true { return true }
        }
        return tok == "k" || tok == "m" || tok == "s" || tok == "l" || tok == "xs" || tok == "nl" || tok == "0" || tok == "1"
    }

    /// 若冒号后以参数规模开头 (如 `8b`, `70b`, `8b-q4_k_m`, `8b-instruct`), 返回保留的规范参数标签; 否则返回 nil (剥离).
    private static func classifyParamSizeColonTag(_ tag: String) -> String? {
        let tokens = tag.split { $0 == "-" || $0 == "_" || $0.isWhitespace }.map(String.init).filter { !$0.isEmpty }
        guard let first = tokens.first, isParamSizeToken(first) else { return nil }
        if tokens.count == 1 {
            return first
        }
        let rest = Array(tokens.dropFirst())
        if rest.allSatisfy(isQuantizationOrOperationalToken) {
            return first
        }
        return collapseSeparators(tag)
    }

    private static func stripTrailingIsoDate(_ s: String) -> String? {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        let n = parts.count
        let y = parts[n - 3], m = parts[n - 2], d = parts[n - 1]
        guard y.count == 4, y.hasPrefix("20"), isAsciiDigits(y),
              m.count == 2, isAsciiDigits(m), (1...12).contains(Int(m) ?? 0),
              d.count == 2, isAsciiDigits(d), (1...31).contains(Int(d) ?? 0) else {
            return nil
        }
        return parts[..<(n - 3)].joined(separator: "-")
    }

    private static func isStrippableTrailingToken(_ tail: String, prefix: String) -> Bool {
        if isDateToken(tail) || operationalModifiers.contains(tail) {
            return true
        }
        // 通道修订尾标 (如 Bedrock `-v1` / `-v2`), 仅当前缀本身已含数字版本号时剥离 (不伤 `deepseek-v4`)
        if tail.hasPrefix("v"), tail.count >= 2, isAsciiDigits(String(tail.dropFirst())),
           prefix.contains(where: { $0.isASCII && $0.isNumber }) {
            return true
        }
        return false
    }

    private static func canStrip(to prefix: String, in index: CatalogIndex) -> Bool {
        guard !prefix.isEmpty else { return false }
        if lookupCatalogOrAlias(prefix, in: index) != nil { return true }
        if prefix.contains(where: { $0.isASCII && $0.isNumber }) { return true }
        return prefix.contains("-")
    }

    private static func isIdentityOrVersionToken(_ tok: String) -> Bool {
        if identityTokens.contains(tok) || isParamSizeToken(tok) {
            return true
        }
        // 1-3 位纯数字或 `v<数字>` 可能是子版本号 (如未来 `claude-opus-5-7` / `gpt-6-3`), 阻止错误锚定
        if (1...3).contains(tok.count) && isAsciiDigits(tok) {
            return true
        }
        if tok.hasPrefix("v") && tok.count >= 2 {
            let rest = String(tok.dropFirst())
            let segs = rest.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if (segs.count == 1 || segs.count == 2) && segs.allSatisfy(isAsciiDigits) {
                return true
            }
        }
        // 独立上下文窗口分档 (如 128k / 32k / 16k / 8k)
        if tok.hasSuffix("k"), tok.count >= 2, isAsciiDigits(String(tok.dropLast())), tok != "200k" {
            return true
        }
        return false
    }

    private static func canonicalizeUncatalogedVersionSeparator(_ s: String) -> String {
        if s.hasPrefix("claude-") {
            return versionNeutralKey(s)
        }
        let tokens = s.split(separator: "-").map(String.init)
        guard tokens.count >= 2 else { return s }
        var result = tokens[0]
        for i in 1..<tokens.count {
            let prev = tokens[i - 1]
            let curr = tokens[i]
            let prevEndsWithDigit = prev.last.map { $0.isASCII && $0.isNumber } ?? false
            let currIsShortMinorVersion = (1...2).contains(curr.count) && isAsciiDigits(curr)
            if prevEndsWithDigit && currIsShortMinorVersion {
                result.append(".")
                result.append(curr)
            } else {
                result.append("-")
                result.append(curr)
            }
        }
        return result
    }

    // MARK: - 展示元数据

    /// 内置价格目录中与规范键精确相等的条目 (随活动价卡同步).
    private static func catalogEntry(for canonicalKey: String) -> BuiltinModelPricing? {
        let index = currentIndex()
        if let exact = index.byKey[canonicalKey] {
            return exact
        }
        let neutral = versionNeutralKey(canonicalKey)
        if let mapped = index.versionNeutralToKey[neutral] {
            return index.byKey[mapped]
        }
        return nil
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
