//! 模型名归一: 版本号写法、参数规模与运营后缀的识别, 供价卡匹配使用。

pub(super) fn pricing_version_neutral(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = String::with_capacity(s.len());
    for (i, ch) in s.char_indices() {
        if ch == '.'
            && i > 0
            && i + 1 < bytes.len()
            && bytes[i - 1].is_ascii_digit()
            && bytes[i + 1].is_ascii_digit()
        {
            out.push('-');
        } else {
            out.push(ch);
        }
    }
    out
}

pub(super) fn collapse_separators(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut prev_dash = false;
    for ch in s.chars() {
        if ch.is_whitespace() || ch == '_' || ch == '-' {
            if !out.is_empty() && !prev_dash {
                out.push('-');
                prev_dash = true;
            }
        } else {
            out.push(ch);
            prev_dash = false;
        }
    }
    if out.ends_with('-') {
        out.pop();
    }
    out
}

pub(super) fn starts_with_param_size(tag: &str) -> bool {
    let first = tag
        .split(|c: char| c == '-' || c == '_' || c.is_whitespace())
        .next()
        .unwrap_or("");
    is_param_size_token(first)
}

fn is_param_size_token(tok: &str) -> bool {
    let bytes = tok.as_bytes();
    if bytes.len() < 2 {
        return false;
    }
    let last = *bytes.last().unwrap();
    if last != b'b' && last != b'm' {
        return false;
    }
    let core = &tok[..tok.len() - 1];
    let mut parts = core.split('x');
    let Some(first) = parts.next() else {
        return false;
    };
    let is_num = |p: &str| {
        !p.is_empty()
            && p.split('.').count() <= 2
            && p.split('.')
                .all(|seg| !seg.is_empty() && seg.bytes().all(|b| b.is_ascii_digit()))
    };
    if !is_num(first) {
        return false;
    }
    match (parts.next(), parts.next()) {
        (None, None) => true,
        (Some(second), None) => is_num(second),
        _ => false,
    }
}

pub(super) fn is_pricing_modifier_group(inner: &str) -> bool {
    let tokens: Vec<&str> = inner
        .split(|c: char| c.is_whitespace() || matches!(c, '-' | '_' | ',' | '/'))
        .filter(|t| !t.is_empty())
        .collect();
    !tokens.is_empty() && tokens.iter().all(|t| is_pricing_operational_token(t))
}

fn is_pricing_operational_token(tok: &str) -> bool {
    if (tok.len() == 8 || tok.len() == 4 || (tok.len() == 6 && tok.starts_with("20")))
        && tok.bytes().all(|b| b.is_ascii_digit())
    {
        return true;
    }
    matches!(
        tok,
        "cloud"
            | "local"
            | "direct"
            | "api"
            | "online"
            | "offline"
            | "proxy"
            | "relay"
            | "vip"
            | "svip"
            | "free"
            | "paid"
            | "enterprise"
            | "standard"
            | "dedicated"
            | "flex"
            | "priority"
            | "batch"
            | "tiered"
            | "nitro"
            | "floor"
            | "exacto"
            | "byok"
            | "fast"
            | "faster"
            | "speed"
            | "instant"
            | "thinking"
            | "nothinking"
            | "nonthinking"
            | "extended"
            | "reasoning"
            | "search"
            | "web"
            | "latest"
            | "current"
            | "default"
            | "stable"
            | "beta"
            | "alpha"
            | "exp"
            | "experimental"
            | "1m"
            | "200k"
            | "minimal"
            | "low"
            | "medium"
            | "med"
            | "high"
            | "xhigh"
            | "effort"
            | "mode"
    )
}

pub(super) fn is_pricing_tier_or_version_token(tok: &str) -> bool {
    if is_param_size_token(tok) {
        return true;
    }
    // 1-2 位纯数字通常是子版本号 (如 claude-opus-5-7 中的 7), 4/6/8 位数字是日期快照
    if (1..=2).contains(&tok.len()) && tok.bytes().all(|b| b.is_ascii_digit()) {
        return true;
    }
    if tok.ends_with('k')
        && tok.len() >= 2
        && tok[..tok.len() - 1].bytes().all(|b| b.is_ascii_digit())
        && tok != "200k"
    {
        return true;
    }
    matches!(
        tok,
        "pro"
            | "flash"
            | "mini"
            | "lite"
            | "nano"
            | "micro"
            | "tiny"
            | "small"
            | "large"
            | "air"
            | "plus"
            | "max"
            | "ultra"
            | "turbo"
            | "long"
            | "opus"
            | "sonnet"
            | "haiku"
            | "fable"
            | "mythos"
            | "sol"
            | "astra"
            | "terra"
            | "luna"
            | "argon"
            | "carbon"
            | "hydrogen"
            | "neon"
            | "codex"
            | "coder"
            | "code"
            | "chat"
            | "reasoner"
            | "instruct"
            | "vision"
            | "audio"
            | "realtime"
            | "embed"
            | "embedding"
            | "agent"
            | "review"
            | "lightning"
            | "spark"
            | "contributor"
    )
}
