// 本文件由 scripts/gen-brand-registry.mjs 生成, 请勿手改 (C263)。
// 修改 config/brand-registry.json 后运行 node scripts/gen-brand-registry.mjs;
// verify-local 以 --check 拦截漂移。
package enum BrandRegistryGenerated {
    /// 注册表版本 (与 JSON schemaVersion 一致)。
    package static let schemaVersion = 1

    /// Nothing 深色档 (亮→暗)。
    package static let nothingRampDark: [String] = [
        "#8CCB98",
        "#5FAF6E",
        "#4A9E5C",
        "#35854A",
        "#2A6B3C",
    ]

    /// Nothing 浅色档 (杏色, 深→浅)。
    package static let nothingRampLight: [String] = [
        "#946A08",
        "#B8860B",
        "#D4A843",
        "#E3BE6B",
        "#F0D69A",
    ]

    /// 已知 agent 的固定档位; 未知 agent 由调用方用 FNV-1a 散列落档。
    package static let nothingAgentTiers: [String: Int] = [
        "antigravity": 3,
        "claude-code": 1,
        "codebuddy": 2,
        "codex": 2,
        "dsh": 1,
        "grok": 2,
        "kimi-code-cli": 0,
        "kimi-work": 4,
        "opencode": 4,
        "pi": 4,
        "zcode": 3,
    ]

    /// service / section ID 前缀 -> provider rawValue (按序首个命中, C268)。
    package static let providerPrefixes: [(prefix: String, provider: String)] = [
        ("codex", "codex"),
        ("codebuddy", "codebuddy"),
        ("claude", "claude"),
        ("kimi", "kimi"),
        ("deepseek", "deepseek"),
        ("volcengine", "volcengine"),
        ("volc", "volcengine"),
        ("zhipu", "zhipu"),
        ("glm", "zhipu"),
        ("grokBot", "grokBot"),
        ("grokbot", "grokBot"),
        ("grok-bot", "grokBot"),
        ("grok", "grok"),
        ("opencode", "opencodeGo"),
        ("stepfun", "stepfun"),
        ("step", "stepfun"),
        ("cline", "cline"),
        ("jev", "jev"),
        ("ollama", "ollama"),
        ("googleOne", "googleOne"),
        ("googleone", "googleOne"),
        ("google_one", "googleOne"),
        ("google-one", "googleOne"),
    ]

    /// 多账号分组展示名 (C268)。
    package static let providerDisplayNames: [String: String] = [
        "claude": "Claude",
        "cline": "Cline",
        "codebuddy": "CodeBuddy",
        "codex": "ChatGPT",
        "deepseek": "DeepSeek",
        "googleOne": "Google One AI",
        "grok": "Grok",
        "grokBot": "Grok Bot",
        "jev": "Jev",
        "kimi": "Kimi",
        "ollama": "Ollama",
        "opencodeGo": "OpenCode",
        "stepfun": "StepFun",
        "volcengine": "火山引擎",
        "zhipu": "Z.ai",
    ]

    /// 状态码 -> 中文态名 (双端统一词表, C268)。
    package static let statusLabels: [String: String] = [
        "authRequired": "需要授权",
        "empty": "暂无数据",
        "error": "失败",
        "failed": "刷新失败",
        "fresh": "正常",
        "idle": "等待刷新",
        "loading": "刷新中",
        "notConfigured": "未配置",
        "ok": "正常",
        "partial": "部分失败",
        "ready": "可刷新",
        "refreshing": "刷新中",
        "stale": "数据过期",
        "unavailable": "不可用",
    ]

    /// 采集态基础灯色。
    package static let collectionTones: [String: String] = [
        "authRequired": "warn",
        "empty": "neutral",
        "error": "error",
        "failed": "error",
        "fresh": "ok",
        "idle": "neutral",
        "loading": "neutral",
        "notConfigured": "neutral",
        "ok": "ok",
        "partial": "warn",
        "ready": "ok",
        "refreshing": "neutral",
        "stale": "warn",
        "unavailable": "error",
    ]

    /// 有数据时 idle / refreshing / loading 的灯色覆盖。
    package static let collectionTonesWithData: [String: String] = [
        "idle": "ok",
        "loading": "ok",
        "refreshing": "ok",
    ]

    /// 订阅 section 状态 -> 灯色。
    package static let sectionTones: [String: String] = [
        "authRequired": "warn",
        "empty": "neutral",
        "error": "error",
        "failed": "error",
        "fresh": "ok",
        "idle": "neutral",
        "notConfigured": "neutral",
        "ok": "ok",
        "partial": "warn",
        "ready": "ok",
        "stale": "warn",
        "unavailable": "error",
    ]
}
