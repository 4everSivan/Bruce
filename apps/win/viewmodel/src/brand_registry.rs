//! 本文件由 scripts/gen-brand-registry.mjs 生成, 请勿手改 (C263)。
//!
//! 唯一事实源: `config/brand-registry.json`。修改后运行
//! `node scripts/gen-brand-registry.mjs`; verify-local 以 `--check` 拦截漂移。

/// 注册表版本 (与 JSON `schemaVersion` 一致)。
pub const SCHEMA_VERSION: u32 = 1;

/// Nothing 深色档 (亮→暗)。
pub const NOTHING_RAMP_DARK: [&str; 5] = ["#8CCB98", "#5FAF6E", "#4A9E5C", "#35854A", "#2A6B3C"];

/// Nothing 浅色档 (杏色, 深→浅)。
pub const NOTHING_RAMP_LIGHT: [&str; 5] = ["#946A08", "#B8860B", "#D4A843", "#E3BE6B", "#F0D69A"];

/// 已知 agent 的固定档位; 未知 agent 由调用方用 FNV-1a 散列落档。
pub fn nothing_agent_tier(agent_id: &str) -> Option<usize> {
    match agent_id {
        "antigravity" => Some(3),
        "claude-code" => Some(1),
        "codebuddy" => Some(2),
        "codex" => Some(2),
        "dsh" => Some(1),
        "grok" => Some(2),
        "kimi-code-cli" => Some(0),
        "kimi-work" => Some(4),
        "opencode" => Some(4),
        "pi" => Some(4),
        "zcode" => Some(3),
        _ => None,
    }
}

/// 多账号分组展示名 (C268: 与 mac/Windows 前端同一份注册表)。
pub fn provider_display_name(provider_id: &str) -> Option<&'static str> {
    match provider_id {
        "claude" => Some("Claude"),
        "cline" => Some("Cline"),
        "codebuddy" => Some("CodeBuddy"),
        "codex" => Some("ChatGPT"),
        "deepseek" => Some("DeepSeek"),
        "googleOne" => Some("Google One AI"),
        "grok" => Some("Grok"),
        "grokBot" => Some("Grok Bot"),
        "jev" => Some("Jev"),
        "kimi" => Some("Kimi"),
        "ollama" => Some("Ollama"),
        "opencodeGo" => Some("OpenCode"),
        "stepfun" => Some("StepFun"),
        "volcengine" => Some("火山引擎"),
        "zhipu" => Some("Z.ai"),
        _ => None,
    }
}

/// 状态码 -> 中文态名 (双端统一词表, C268)。
pub fn status_label(state: &str) -> Option<&'static str> {
    match state {
        "authRequired" => Some("需要授权"),
        "empty" => Some("暂无数据"),
        "error" => Some("失败"),
        "failed" => Some("刷新失败"),
        "fresh" => Some("正常"),
        "idle" => Some("等待刷新"),
        "loading" => Some("刷新中"),
        "notConfigured" => Some("未配置"),
        "ok" => Some("正常"),
        "partial" => Some("部分失败"),
        "ready" => Some("可刷新"),
        "refreshing" => Some("刷新中"),
        "stale" => Some("数据过期"),
        "unavailable" => Some("不可用"),
        _ => None,
    }
}

/// 采集态 -> 灯色 (C268); 调用方把字符串映射到 StatusTone。
pub fn collection_tone(module_state: &str, has_data: bool) -> &'static str {
    if has_data {
        match module_state {
            "idle" => "ok",
            "loading" => "ok",
            "refreshing" => "ok",
            _ => collection_tone_base(module_state),
        }
    } else {
        collection_tone_base(module_state)
    }
}

/// 采集态基础灯色 (不含 hasData 覆盖)。
pub fn collection_tone_base(module_state: &str) -> &'static str {
    match module_state {
        "authRequired" => "warn",
        "empty" => "neutral",
        "error" => "error",
        "failed" => "error",
        "fresh" => "ok",
        "idle" => "neutral",
        "loading" => "neutral",
        "notConfigured" => "neutral",
        "ok" => "ok",
        "partial" => "warn",
        "ready" => "ok",
        "refreshing" => "neutral",
        "stale" => "warn",
        "unavailable" => "error",
        _ => "neutral",
    }
}

/// 订阅 section 状态 -> 灯色。
pub fn section_tone(status: &str) -> &'static str {
    match status {
        "authRequired" => "warn",
        "empty" => "neutral",
        "error" => "error",
        "failed" => "error",
        "fresh" => "ok",
        "idle" => "neutral",
        "notConfigured" => "neutral",
        "ok" => "ok",
        "partial" => "warn",
        "ready" => "ok",
        "stale" => "warn",
        "unavailable" => "error",
        _ => "neutral",
    }
}
