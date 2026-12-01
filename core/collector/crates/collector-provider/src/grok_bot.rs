//! Grok Bot 独立 PKCE OAuth 在线周用量与自动续期 (T40, design/02 规则 18).
//!
//! 主用网页控制台同源端点 `POST https://cursor.com/api/dashboard/get-sand-usage-status`
//! （以访问令牌 JWT 的 `sub` 末段派生 `WorkosCursorSessionToken` Cookie，天然无需
//! 桌面端 `x-cursor-checksum`），到期前或 401/403 时经 `POST https://api2.cursor.sh/oauth/token`
//! 自动续期并按 C171 输出 `credentialUpdates`。不读取任何本机客户端缓存、加密会话或钥匙串。

use crate::{
    clamp_percent, invalid_credential, provider_headers, send_json, service_result, window,
    CancellationToken, HttpClient, ProviderError, ProviderRequest, QuotaProvider,
};
use chrono::DateTime;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

/// Grok Bot 在线周用量主端点 (cursor.com 网页控制台同源)。
pub const GROK_BOT_USAGE_URL: &str = "https://cursor.com/api/dashboard/get-sand-usage-status";
/// Cursor / Grok Bot OAuth 公开续期端点。
pub const GROK_BOT_OAUTH_TOKEN_URL: &str = "https://api2.cursor.sh/oauth/token";
/// Cursor CLI / Grok Bot 公开 OAuth Client ID (无 Client Secret)。
pub const GROK_BOT_OAUTH_CLIENT_ID: &str = "KbZUR41cY7W6zRSdpSUJ7I7mLYBKOCmB";
/// 浏览器 PKCE 登录入口。
pub const GROK_BOT_LOGIN_URL: &str = "https://cursor.com/loginDeepControl";
/// PKCE 授权轮询端点。
pub const GROK_BOT_AUTH_POLL_URL: &str = "https://api2.cursor.sh/auth/poll";
/// 账号标识长度上限 (与目录表账号 ID 上限同口径)。
pub const GROK_BOT_MAX_ACCOUNT_BYTES: usize = 256;
/// 主动续期提前量 (秒)，对齐 Claude OAuth 规则 13。
pub const GROK_BOT_REFRESH_SKEW_SECS: i64 = 60;

const WEEK_MINUTES: u64 = 7 * 24 * 60;
const PLAN_MAX_CHARS: usize = 40;
const MAX_USER_ID_BYTES: usize = 128;

/// 从 Grok Bot 访问令牌 JWT 载荷解析出的非敏感元数据 (不验签)。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GrokBotJwtClaims {
    /// 原始 `sub` (如 `grok|user_...`)，用于派生稳定账号键，不得进入日志或 artifact。
    pub sub: String,
    /// `sub` 末段 (`|` 之后，无 `|` 时取全串)，用于拼装 `WorkosCursorSessionToken` Cookie。
    pub user_id: String,
    /// JWT `exp` (Unix epoch 秒)。
    pub exp: Option<i64>,
}

/// 账号键: `sha256(sub)` 十六进制前 16 位。服务 ID 为 `grokbot_<账号键>`,
/// 原始 `sub` 不进入 artifact。
pub fn grok_bot_account_key(account: &str) -> String {
    let digest = Sha256::digest(account.as_bytes());
    format!("{digest:x}")[..16].to_owned()
}

/// PKCE S256 原始 SHA-256 摘要 (32 字节)，供桌面端无额外依赖生成 `code_challenge`。
pub fn grok_bot_pkce_s256_digest(verifier: &str) -> [u8; 32] {
    Sha256::digest(verifier.as_bytes()).into()
}

/// 账号标识 (`sub`) 是否可接受: 非空、不超长、无控制字符。
pub fn is_valid_grok_bot_account(account: &str) -> bool {
    !account.is_empty()
        && account.len() <= GROK_BOT_MAX_ACCOUNT_BYTES
        && !account.chars().any(char::is_control)
}

fn is_safe_header_token(token: &str) -> bool {
    !token.is_empty()
        && !token
            .chars()
            .any(|ch| ch.is_control() || ch.is_whitespace() || ch == ';')
}

fn is_safe_cookie_user_id(user_id: &str) -> bool {
    !user_id.is_empty()
        && user_id.len() <= MAX_USER_ID_BYTES
        && user_id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

/// 无外部依赖的 RFC 4648 base64url 解码 (兼容无填充或带 `=` 填充)。
fn decode_base64url(input: &str) -> Option<Vec<u8>> {
    let trimmed = input.trim_end_matches('=');
    let mut out = Vec::with_capacity(trimmed.len() * 3 / 4);
    let mut buffer: u32 = 0;
    let mut bits: u32 = 0;
    for byte in trimmed.bytes() {
        let value = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'-' | b'+' => 62,
            b'_' | b'/' => 63,
            _ => return None,
        };
        buffer = (buffer << 6) | u32::from(value);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push(((buffer >> bits) & 0xff) as u8);
        }
    }
    Some(out)
}

/// 解析 Grok Bot JWT 访问令牌的 `sub`、Cookie 用 `user_id` 与 `exp`。
pub fn parse_grok_bot_jwt(token: &str) -> Option<GrokBotJwtClaims> {
    if !is_safe_header_token(token) {
        return None;
    }
    let mut parts = token.split('.');
    let _header = parts.next()?;
    let payload_b64 = parts.next()?;
    if payload_b64.is_empty() {
        return None;
    }
    let payload_bytes = decode_base64url(payload_b64)?;
    let payload: Value = serde_json::from_slice(&payload_bytes).ok()?;
    let object = payload.as_object()?;
    let sub = object
        .get("sub")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| is_valid_grok_bot_account(value))?;
    let user_id = sub.rsplit('|').next().unwrap_or(sub);
    if !is_safe_cookie_user_id(user_id) {
        return None;
    }
    let exp = object
        .get("exp")
        .and_then(|value| match value {
            Value::Number(num) => num.as_f64(),
            Value::String(text) => text.trim().parse::<f64>().ok(),
            _ => None,
        })
        .filter(|secs| secs.is_finite() && *secs > 0.0)
        .map(|secs| secs as i64);
    Some(GrokBotJwtClaims {
        sub: sub.to_owned(),
        user_id: user_id.to_owned(),
        exp,
    })
}

/// 由访问令牌 JWT 派生 `cursor.com` 会话 Cookie 头值。
pub fn grok_bot_session_cookie(access_token: &str) -> Result<String, ProviderError> {
    let claims = parse_grok_bot_jwt(access_token).ok_or_else(invalid_credential)?;
    Ok(format!(
        "WorkosCursorSessionToken={}%3A%3A{}",
        claims.user_id, access_token
    ))
}

#[derive(Debug, Clone)]
struct GrokBotOAuthCredentials {
    access_token: String,
    refresh_token: Option<String>,
    expiry_secs: Option<i64>,
}

fn parse_expiry_secs(value: Option<&Value>) -> Option<i64> {
    let raw = match value? {
        Value::Number(num) => num.as_f64(),
        Value::String(text) => {
            let trimmed = text.trim();
            if trimmed.is_empty() {
                return None;
            }
            if let Ok(num) = trimmed.parse::<f64>() {
                Some(num)
            } else {
                return DateTime::parse_from_rfc3339(trimmed)
                    .ok()
                    .map(|dt| dt.timestamp());
            }
        }
        _ => None,
    }?;
    if !raw.is_finite() || raw <= 0.0 {
        return None;
    }
    let secs = if raw > 1_000_000_000_000.0 {
        raw / 1_000.0
    } else {
        raw
    };
    Some(secs as i64)
}

fn parse_credentials(credential: &Value) -> Result<GrokBotOAuthCredentials, ProviderError> {
    let object = credential.as_object().ok_or_else(invalid_credential)?;
    let access_token = object
        .get("access_token")
        .or_else(|| object.get("accessToken"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| !value.is_empty());
    let Some(access_token) = access_token else {
        // 旧 T39 纯账号字符串记录 (仅含 account 字段) 给出明确重登提示。
        if object
            .get("account")
            .and_then(Value::as_str)
            .is_some_and(|value| !value.trim().is_empty())
        {
            return Err(ProviderError::new(
                "PROVIDER_AUTH_REJECTED",
                "credential",
                "Grok Bot 已升级为在线 OAuth 登录, 请重新登录",
                false,
            ));
        }
        return Err(invalid_credential());
    };
    let claims = parse_grok_bot_jwt(access_token).ok_or_else(invalid_credential)?;
    let refresh_token = object
        .get("refresh_token")
        .or_else(|| object.get("refreshToken"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| is_safe_header_token(value))
        .map(str::to_owned);
    let expiry_secs = parse_expiry_secs(
        object
            .get("expiry")
            .or_else(|| object.get("expires_at"))
            .or_else(|| object.get("expiresAt")),
    )
    .or(claims.exp);

    Ok(GrokBotOAuthCredentials {
        access_token: access_token.to_owned(),
        refresh_token,
        expiry_secs,
    })
}

#[derive(Debug, Clone)]
struct RefreshedGrokBotToken {
    access_token: String,
    refresh_token: String,
    expiry_secs: Option<i64>,
}

fn refresh_grok_bot_token(
    request: &ProviderRequest,
    refresh_token: &str,
    http: &dyn HttpClient,
    cancellation: &CancellationToken,
) -> Result<RefreshedGrokBotToken, ProviderError> {
    let body = serde_json::to_vec(&json!({
        "client_id": GROK_BOT_OAUTH_CLIENT_ID,
        "grant_type": "refresh_token",
        "refresh_token": refresh_token,
    }))
    .map_err(|_| invalid_credential())?;

    let response = send_json(
        request,
        http,
        cancellation,
        "POST",
        GROK_BOT_OAUTH_TOKEN_URL.to_owned(),
        provider_headers(&[
            ("Content-Type", "application/json".to_owned()),
            ("Accept", "application/json".to_owned()),
        ]),
        Some(body),
        Some("Grok Bot 凭证刷新失败, 请重新登录"),
    )?;

    let object = response.as_object().ok_or_else(|| {
        ProviderError::new(
            "PROVIDER_REMOTE_REJECTED",
            "refresh",
            "Grok Bot 刷新响应格式无效",
            false,
        )
    })?;

    if object.get("shouldLogout").and_then(Value::as_bool) == Some(true) {
        return Err(ProviderError::new(
            "PROVIDER_AUTH_REJECTED",
            "refresh",
            "Grok Bot 登录已失效, 请重新登录",
            false,
        ));
    }

    let new_access = object
        .get("access_token")
        .or_else(|| object.get("accessToken"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .ok_or_else(|| {
            ProviderError::new(
                "PROVIDER_REMOTE_REJECTED",
                "refresh",
                "Grok Bot 刷新响应缺少有效 access_token",
                false,
            )
        })?;
    let claims = parse_grok_bot_jwt(new_access).ok_or_else(|| {
        ProviderError::new(
            "PROVIDER_REMOTE_REJECTED",
            "refresh",
            "Grok Bot 刷新响应的 access_token 无效",
            false,
        )
    })?;

    let new_refresh = object
        .get("refresh_token")
        .or_else(|| object.get("refreshToken"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| is_safe_header_token(value))
        .unwrap_or(refresh_token);

    Ok(RefreshedGrokBotToken {
        access_token: new_access.to_owned(),
        refresh_token: new_refresh.to_owned(),
        expiry_secs: claims.exp,
    })
}

fn query_grok_bot_usage(
    request: &ProviderRequest,
    access_token: &str,
    now_epoch: i64,
    http: &dyn HttpClient,
    cancellation: &CancellationToken,
) -> Result<Option<Value>, ProviderError> {
    let cookie = grok_bot_session_cookie(access_token)?;
    let payload = send_json(
        request,
        http,
        cancellation,
        "POST",
        GROK_BOT_USAGE_URL.to_owned(),
        provider_headers(&[
            ("Content-Type", "application/json".to_owned()),
            ("Accept", "application/json".to_owned()),
            ("Origin", "https://cursor.com".to_owned()),
            ("Referer", "https://cursor.com/dashboard".to_owned()),
            ("Cookie", cookie),
        ]),
        Some(b"{}".to_vec()),
        Some("Grok Bot 登录已失效, 请重新登录"),
    )?;
    parse_grok_bot_usage_response(&payload, now_epoch)
}

/// 解析 `POST https://cursor.com/api/dashboard/get-sand-usage-status` 响应。
/// 刻意忽略 `dashboardUrl` / `unifiedBillingUrl` / `upgradeRecommendation` / `planUpgrades`
/// 等可能含账号信息的 URL 字段。
pub fn parse_grok_bot_usage_response(
    document: &Value,
    now_epoch: i64,
) -> Result<Option<Value>, ProviderError> {
    let root = document.as_object().ok_or_else(format_drift)?;

    let included_limit_zero = match root.get("includedLimitZero") {
        None | Some(Value::Null) => None,
        Some(Value::Bool(flag)) => Some(*flag),
        Some(_) => return Err(format_drift()),
    };
    let has_non_zero = match root.get("hasNonZeroIncludedLimit") {
        None | Some(Value::Null) => None,
        Some(Value::Bool(flag)) => Some(*flag),
        Some(_) => return Err(format_drift()),
    };
    let has_included_limit = match (included_limit_zero, has_non_zero) {
        (Some(true), _) => false,
        (_, Some(flag)) => flag,
        (Some(false), None) => true,
        (None, None) => return Err(format_drift()),
    };

    if !has_included_limit {
        if let Some(trial_end) = parse_optional_rfc3339(root.get("sandTrialExpiresAt"))? {
            if trial_end > now_epoch {
                return Ok(Some(empty_state("试用期用量暂不展示, 请在 Grok Bot 查看")));
            }
        }
        return Ok(Some(empty_state("当前套餐不含 Grok Bot 每周用量")));
    }

    let percent = root
        .get("usagePercent")
        .and_then(Value::as_f64)
        .filter(|value| value.is_finite())
        .ok_or_else(format_drift)?;

    let resets_at = parse_optional_rfc3339(root.get("nextResetTimestampUtc"))?;
    if resets_at.is_some_and(|reset| reset <= now_epoch) {
        return Ok(Some(empty_state("周额度已重置, 正在等待服务端更新")));
    }

    let is_unified = root.get("isUnified").and_then(Value::as_bool) == Some(true);
    let (label, window_key, plan) = if is_unified {
        (
            "共享每周用量",
            "weekly_shared",
            plan_string(root.get("cursorPlanName"))
                .or_else(|| plan_string(root.get("grokPlanLabel"))),
        )
    } else {
        (
            "Grok Bot 每周用量",
            "weekly",
            plan_string(root.get("grokPlanLabel"))
                .or_else(|| plan_string(root.get("cursorPlanName"))),
        )
    };

    Ok(Some(service_result(
        "windows",
        plan.map(Value::String),
        vec![window(
            label,
            window_key,
            "block",
            clamp_percent(percent),
            Some(WEEK_MINUTES),
            resets_at,
        )],
    )))
}

fn parse_optional_rfc3339(value: Option<&Value>) -> Result<Option<i64>, ProviderError> {
    match value {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(text)) => {
            let trimmed = text.trim();
            if trimmed.is_empty() {
                return Ok(None);
            }
            DateTime::parse_from_rfc3339(trimmed)
                .map(|dt| Some(dt.timestamp()))
                .map_err(|_| format_drift())
        }
        Some(_) => Err(format_drift()),
    }
}

fn plan_string(value: Option<&Value>) -> Option<String> {
    value
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|text| !text.is_empty())
        .map(|text| text.chars().take(PLAN_MAX_CHARS).collect())
}

fn empty_state(note: &str) -> Value {
    json!({
        "status": "empty",
        "kind": null,
        "windows": [],
        "note": note,
    })
}

fn format_drift() -> ProviderError {
    ProviderError::new(
        "PROVIDER_INVALID_PAYLOAD",
        "parse",
        "Grok Bot 接口响应格式已变化",
        false,
    )
}

/// Grok Bot 在线周用量 Provider (T40)。
#[derive(Debug, Clone, Copy, Default)]
pub struct GrokBotProvider;

impl QuotaProvider for GrokBotProvider {
    fn app(&self) -> &str {
        "grok-bot"
    }

    fn query(
        &self,
        request: &ProviderRequest,
        http: &dyn HttpClient,
        cancellation: &CancellationToken,
    ) -> Result<Option<Value>, ProviderError> {
        cancellation.check().map_err(ProviderError::from_runtime)?;
        let Some(credential) = request.credential.as_ref() else {
            return Ok(None);
        };
        let creds = parse_credentials(credential)?;
        let now_epoch = crate::captured_epoch(&request.captured_at);

        let mut active_token = creds.access_token;
        let mut active_refresh = creds.refresh_token;
        let mut active_expiry = creds.expiry_secs;
        let mut refreshed = false;

        // 1. 访问令牌已过期或剩余 <= 60s 时，若有 refresh_token 先主动续期 (C254: 失败立即返回)。
        if let Some(ref rt) = active_refresh {
            if active_expiry.is_some_and(|exp| exp <= now_epoch + GROK_BOT_REFRESH_SKEW_SECS) {
                let next = refresh_grok_bot_token(request, rt, http, cancellation)?;
                active_token = next.access_token;
                active_refresh = Some(next.refresh_token);
                active_expiry = next.expiry_secs;
                refreshed = true;
            }
        }

        // 2. 查额。
        let mut query_result =
            query_grok_bot_usage(request, &active_token, now_epoch, http, cancellation);

        // 3. 尚未刷新且遭 401/403 鉴权拒绝时，尝试刷新一次并重查一次。
        if !refreshed {
            if let Some(ref rt) = active_refresh {
                let auth_rejected = matches!(
                    &query_result,
                    Err(err)
                        if matches!(
                            err.diagnostic.code.as_str(),
                            "PROVIDER_AUTH_REJECTED" | "PROVIDER_PERMISSION_DENIED"
                        )
                );
                if auth_rejected {
                    match refresh_grok_bot_token(request, rt, http, cancellation) {
                        Ok(next) => {
                            active_token = next.access_token;
                            active_refresh = Some(next.refresh_token);
                            active_expiry = next.expiry_secs;
                            refreshed = true;
                            query_result = query_grok_bot_usage(
                                request,
                                &active_token,
                                now_epoch,
                                http,
                                cancellation,
                            );
                        }
                        Err(err)
                            if matches!(
                                err.diagnostic.code.as_str(),
                                "PROVIDER_CANCELLED" | "PROVIDER_AUTH_REJECTED"
                            ) =>
                        {
                            return Err(err);
                        }
                        Err(_) => {}
                    }
                }
            }
        }

        // 4. 刷新成功后无论查额成败均产出 credential_update (C171)。
        let update = refreshed.then(|| {
            let mut map = serde_json::Map::new();
            map.insert("access_token".to_owned(), Value::String(active_token));
            if let Some(rt) = active_refresh {
                map.insert("refresh_token".to_owned(), Value::String(rt));
            }
            if let Some(exp) = active_expiry {
                map.insert("expiry".to_owned(), Value::String(exp.to_string()));
            }
            Value::Object(map)
        });
        crate::providers::attach_credential_update(query_result, update)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{finalize_provider_outcome, HttpRequest, HttpResponse};
    use std::collections::VecDeque;
    use std::sync::Mutex;
    use std::time::Duration;

    const ACCOUNT_SUB: &str = "grok|user_FIXTURE0000000000000000000";
    // 2026-12-01T02:59:11Z
    const NOW: i64 = 1_796_093_951;
    // 2026-12-07T13:57:41Z
    const RESET_EPOCH: i64 = 1_796_651_861;

    fn b64url(bytes: &[u8]) -> String {
        const TABLE: &[u8; 64] =
            b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        let mut out = String::new();
        let mut i = 0;
        while i < bytes.len() {
            let b0 = bytes[i];
            let b1 = *bytes.get(i + 1).unwrap_or(&0);
            let b2 = *bytes.get(i + 2).unwrap_or(&0);
            let triple = (u32::from(b0) << 16) | (u32::from(b1) << 8) | u32::from(b2);
            out.push(TABLE[((triple >> 18) & 0x3f) as usize] as char);
            out.push(TABLE[((triple >> 12) & 0x3f) as usize] as char);
            if i + 1 < bytes.len() {
                out.push(TABLE[((triple >> 6) & 0x3f) as usize] as char);
            }
            if i + 2 < bytes.len() {
                out.push(TABLE[(triple & 0x3f) as usize] as char);
            }
            i += 3;
        }
        out
    }

    fn make_jwt(sub: &str, exp: i64) -> String {
        let header = b64url(br#"{"alg":"HS256","typ":"JWT"}"#);
        let payload = b64url(
            json!({"sub": sub, "exp": exp, "type": "session"})
                .to_string()
                .as_bytes(),
        );
        format!("{header}.{payload}.fixture-sig")
    }

    fn fixture() -> Value {
        serde_json::from_str(include_str!(
            "../../../../../tests/fixtures/grok-bot/sand-usage-x-premium.json"
        ))
        .unwrap()
    }

    fn usage_with(overrides: Value) -> Value {
        let mut doc = fixture();
        let obj = doc.as_object_mut().unwrap();
        for (k, v) in overrides.as_object().unwrap() {
            obj.insert(k.clone(), v.clone());
        }
        doc
    }

    struct MockHttp {
        responses: Mutex<VecDeque<Result<HttpResponse, ProviderError>>>,
        requests: Mutex<Vec<HttpRequest>>,
    }

    impl MockHttp {
        fn new(responses: Vec<Result<HttpResponse, ProviderError>>) -> Self {
            Self {
                responses: Mutex::new(responses.into()),
                requests: Mutex::new(Vec::new()),
            }
        }

        fn recorded(&self) -> Vec<HttpRequest> {
            self.requests.lock().unwrap().clone()
        }
    }

    impl HttpClient for MockHttp {
        fn send(
            &self,
            request: HttpRequest,
            _cancellation: &CancellationToken,
        ) -> Result<HttpResponse, ProviderError> {
            self.requests.lock().unwrap().push(request);
            self.responses
                .lock()
                .unwrap()
                .pop_front()
                .expect("unexpected extra HTTP request")
        }
    }

    fn ok_json(value: &Value) -> Result<HttpResponse, ProviderError> {
        Ok(HttpResponse {
            status: 200,
            body: serde_json::to_vec(value).unwrap(),
        })
    }

    fn status_resp(status: u16, body: &str) -> Result<HttpResponse, ProviderError> {
        Ok(HttpResponse {
            status,
            body: body.as_bytes().to_vec(),
        })
    }

    fn make_request(credential: Option<Value>) -> ProviderRequest {
        ProviderRequest {
            account_id: Some(grok_bot_account_key(ACCOUNT_SUB)),
            captured_at: "2026-12-01T02:59:11Z".to_owned(),
            timeout: Duration::from_secs(5),
            max_response_body_bytes: 64 * 1024,
            credential,
        }
    }

    #[test]
    fn account_key_keeps_stable_sha256_prefix_parity_anchor() {
        let key = grok_bot_account_key(ACCOUNT_SUB);
        assert_eq!(key.len(), 16);
        assert!(key.chars().all(|c| c.is_ascii_hexdigit()));
        assert_eq!(grok_bot_account_key("grok|user_01"), "f827599c055f9a8a");
    }

    #[test]
    fn jwt_parsing_and_cookie_derivation_handle_valid_and_invalid_tokens() {
        let jwt = make_jwt("grok|user_01ABC", NOW + 3600);
        let claims = parse_grok_bot_jwt(&jwt).unwrap();
        assert_eq!(claims.sub, "grok|user_01ABC");
        assert_eq!(claims.user_id, "user_01ABC");
        assert_eq!(claims.exp, Some(NOW + 3600));
        let cookie = grok_bot_session_cookie(&jwt).unwrap();
        assert_eq!(
            cookie,
            format!("WorkosCursorSessionToken=user_01ABC%3A%3A{jwt}")
        );

        assert!(parse_grok_bot_jwt("not-a-jwt").is_none());
        let bad_sub = make_jwt("grok|bad;id", NOW + 3600);
        assert!(parse_grok_bot_jwt(&bad_sub).is_none());
        assert!(parse_grok_bot_jwt(&format!("{jwt}; injected=1")).is_none());
    }

    #[test]
    fn parses_x_premium_unified_response_fixture() {
        let result = parse_grok_bot_usage_response(&fixture(), NOW)
            .unwrap()
            .unwrap();
        assert_eq!(result["kind"], "windows");
        assert_eq!(result["plan"], "Premium");
        let windows = result["windows"].as_array().unwrap();
        assert_eq!(windows.len(), 1);
        assert_eq!(windows[0]["label"], "共享每周用量");
        assert_eq!(windows[0]["windowKey"], "weekly_shared");
        assert_eq!(windows[0]["windowMode"], "block");
        assert_eq!(windows[0]["windowMinutes"], 10080);
        assert_eq!(windows[0]["resetsAt"], RESET_EPOCH);
        let used = windows[0]["usedPercent"].as_f64().unwrap();
        assert!((used - 0.238_353_196_099_674_98).abs() < 1e-9);
        // 账号识别 URL 不进入输出。
        let serialized = result.to_string();
        assert!(!serialized.contains("cursor.com"));
    }

    #[test]
    fn parses_non_unified_legacy_plan_identity() {
        let doc = usage_with(json!({"isUnified": false}));
        let result = parse_grok_bot_usage_response(&doc, NOW).unwrap().unwrap();
        assert_eq!(result["plan"], "Grok Bot Plan");
        assert_eq!(result["windows"][0]["label"], "Grok Bot 每周用量");
        assert_eq!(result["windows"][0]["windowKey"], "weekly");
    }

    #[test]
    fn clamps_usage_percent_boundaries() {
        for (raw, expected) in [(0.0, 0.0), (100.0, 100.0), (140.0, 100.0), (-3.0, 0.0)] {
            let result =
                parse_grok_bot_usage_response(&usage_with(json!({"usagePercent": raw})), NOW)
                    .unwrap()
                    .unwrap();
            assert_eq!(result["windows"][0]["usedPercent"], expected);
        }
    }

    #[test]
    fn handles_empty_states_for_no_limit_trial_and_past_reset() {
        let no_limit = usage_with(json!({"hasNonZeroIncludedLimit": false}));
        let res = parse_grok_bot_usage_response(&no_limit, NOW)
            .unwrap()
            .unwrap();
        assert_eq!(res["status"], "empty");
        assert!(res["note"].as_str().unwrap().contains("不含"));

        let trial = usage_with(json!({
            "hasNonZeroIncludedLimit": false,
            "sandTrialExpiresAt": "2026-12-10T00:00:00Z"
        }));
        let res = parse_grok_bot_usage_response(&trial, NOW).unwrap().unwrap();
        assert_eq!(res["status"], "empty");
        assert!(res["note"].as_str().unwrap().contains("试用"));

        let expired_reset = usage_with(json!({"nextResetTimestampUtc": "2026-11-30T00:00:00Z"}));
        let res = parse_grok_bot_usage_response(&expired_reset, NOW)
            .unwrap()
            .unwrap();
        assert_eq!(res["status"], "empty");
        assert!(res["note"].as_str().unwrap().contains("已重置"));
    }

    #[test]
    fn rejects_format_drift_instead_of_zero() {
        let cases = [
            usage_with(json!({"usagePercent": null})),
            usage_with(json!({"usagePercent": "12"})),
            usage_with(json!({"hasNonZeroIncludedLimit": null})),
            usage_with(json!({"nextResetTimestampUtc": "not-a-timestamp"})),
            usage_with(json!({"includedLimitZero": "no"})),
            json!([]),
        ];
        for doc in cases {
            let err = parse_grok_bot_usage_response(&doc, NOW).unwrap_err();
            assert_eq!(err.diagnostic.code, "PROVIDER_INVALID_PAYLOAD", "{doc}");
        }
    }

    #[test]
    fn provider_queries_web_endpoint_with_derived_cookie_and_origin() {
        let jwt = make_jwt(ACCOUNT_SUB, NOW + 86_400);
        let http = MockHttp::new(vec![ok_json(&fixture())]);
        let req = make_request(Some(json!({
            "display_name": "Grok Bot · 账号 1",
            "access_token": jwt,
            "refresh_token": "fixture-rt",
            "expiry": (NOW + 86_400).to_string()
        })));
        let result = GrokBotProvider
            .query(&req, &http, &CancellationToken::new())
            .unwrap()
            .unwrap();
        assert_eq!(result["plan"], "Premium");
        assert!(result.get("credential_update").is_none());

        let sent = http.recorded();
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0].method, "POST");
        assert_eq!(sent[0].url, GROK_BOT_USAGE_URL);
        assert_eq!(
            sent[0].headers.get("Origin").map(String::as_str),
            Some("https://cursor.com")
        );
        assert!(sent[0]
            .headers
            .get("Cookie")
            .unwrap()
            .starts_with("WorkosCursorSessionToken=user_FIXTURE0000000000000000000%3A%3A"));
        assert_eq!(sent[0].body.as_deref(), Some(b"{}".as_slice()));
    }

    #[test]
    fn provider_proactively_refreshes_expiring_token_and_emits_credential_update() {
        let expiring = make_jwt(ACCOUNT_SUB, NOW + 30);
        let fresh = make_jwt(ACCOUNT_SUB, NOW + 5_184_000);
        let http = MockHttp::new(vec![
            ok_json(&json!({"access_token": fresh, "shouldLogout": false})),
            ok_json(&fixture()),
        ]);
        let req = make_request(Some(json!({
            "display_name": "Grok Bot · 账号 1",
            "access_token": expiring,
            "refresh_token": "fixture-rt",
            "expiry": (NOW + 30).to_string()
        })));
        let raw = GrokBotProvider.query(&req, &http, &CancellationToken::new());
        let outcome = finalize_provider_outcome(
            "grok-bot",
            json!({"status": "ok", "windows": []}),
            req.account_id.as_deref(),
            raw,
        );
        assert_eq!(outcome.service["status"], "ok");
        assert_eq!(outcome.credential_updates.len(), 1);
        assert_eq!(outcome.credential_updates[0]["provider"], "grok-bot");
        assert_eq!(
            outcome.credential_updates[0]["credentials"]["access_token"],
            fresh
        );
        assert_eq!(
            outcome.credential_updates[0]["credentials"]["refresh_token"],
            "fixture-rt"
        );
        assert_eq!(
            outcome.credential_updates[0]["credentials"]["expiry"],
            (NOW + 5_184_000).to_string()
        );
        let sent = http.recorded();
        assert_eq!(sent.len(), 2);
        assert_eq!(sent[0].url, GROK_BOT_OAUTH_TOKEN_URL);
        assert_eq!(sent[1].url, GROK_BOT_USAGE_URL);
    }

    #[test]
    fn provider_retries_once_on_401_and_preserves_update_when_retry_fails() {
        let initial = make_jwt(ACCOUNT_SUB, NOW + 86_400);
        let fresh = make_jwt(ACCOUNT_SUB, NOW + 5_184_000);
        let http = MockHttp::new(vec![
            status_resp(401, "unauthorized"),
            ok_json(
                &json!({"access_token": fresh, "refresh_token": "rotated-rt", "shouldLogout": false}),
            ),
            status_resp(429, "rate limited"),
        ]);
        let req = make_request(Some(json!({
            "display_name": "Grok Bot · 账号 1",
            "access_token": initial,
            "refresh_token": "old-rt"
        })));
        let raw = GrokBotProvider.query(&req, &http, &CancellationToken::new());
        let err = raw.as_ref().unwrap_err();
        assert_eq!(err.diagnostic.code, "PROVIDER_RATE_LIMIT");
        let outcome = finalize_provider_outcome(
            "grok-bot",
            json!({"status": "ok", "windows": []}),
            req.account_id.as_deref(),
            raw,
        );
        assert_eq!(outcome.service["failureKind"], "rateLimit");
        assert_eq!(outcome.credential_updates.len(), 1);
        assert_eq!(
            outcome.credential_updates[0]["credentials"]["access_token"],
            fresh
        );
        assert_eq!(
            outcome.credential_updates[0]["credentials"]["refresh_token"],
            "rotated-rt"
        );
    }

    #[test]
    fn provider_rejects_should_logout_and_legacy_t39_account_record() {
        let expiring = make_jwt(ACCOUNT_SUB, NOW - 10);
        let http = MockHttp::new(vec![ok_json(&json!({"shouldLogout": true}))]);
        let req = make_request(Some(json!({
            "display_name": "Grok Bot",
            "access_token": expiring,
            "refresh_token": "dead-rt"
        })));
        let err = GrokBotProvider
            .query(&req, &http, &CancellationToken::new())
            .unwrap_err();
        assert_eq!(err.diagnostic.code, "PROVIDER_AUTH_REJECTED");
        assert_eq!(http.recorded().len(), 1);

        let legacy_http = MockHttp::new(vec![]);
        let legacy_req = make_request(Some(json!({
            "display_name": "Grok Bot",
            "account": ACCOUNT_SUB
        })));
        let err = GrokBotProvider
            .query(&legacy_req, &legacy_http, &CancellationToken::new())
            .unwrap_err();
        assert_eq!(err.diagnostic.code, "PROVIDER_AUTH_REJECTED");
        assert!(legacy_http.recorded().is_empty());
    }
}
