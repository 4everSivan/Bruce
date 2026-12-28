//! 本文件由 scripts/gen-brand-registry.mjs 生成, 请勿手改 (C268)。
//!
//! 唯一事实源: `config/brand-registry.json` 的 `providerPrefixes`。
//! 修改后运行 `node scripts/gen-brand-registry.mjs`; verify-local 以 `--check` 拦截漂移。

/// service / section ID 前缀 -> provider rawValue (按序首个命中)。
pub(crate) const PROVIDER_PREFIXES: [(&str, &str); 23] = [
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
];
