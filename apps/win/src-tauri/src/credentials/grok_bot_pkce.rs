//! Grok Bot 独立 PKCE 浏览器 OAuth 登录 (T40, design/02 规则 18)。
//!
//! 对齐 mac `GrokBotPKCEFlow` (`BruceOnboardingCore/GrokBotPKCEAuth.swift`):
//! 1. 本地生成 32 随机字节 `verifier` (base64url 无填充, 43 字符)、S256 `challenge` 与 UUIDv4 `uuid`;
//! 2. 拼装 `https://cursor.com/loginDeepControl?challenge=...&uuid=...&mode=login&redirectTarget=cli`
//!    交由系统默认浏览器打开;
//! 3. 轮询 `GET https://api2.cursor.sh/auth/poll?uuid=...&verifier=...`:
//!    404/429 表示待授权; 200 返回 `{accessToken, refreshToken}`;
//! 4. 只解析不验签 `accessToken` JWT 载荷, 提取 `sub` 派生 16 位 hex 账号键及 `exp`。
//!
//! 红线:
//! - PKCE `verifier` 仅存于 Rust 后端内存会话表 (`PENDING_SESSIONS`), 绝不跨 IPC 发往前端 JS;
//! - 关闭全部重定向 (`redirects(0)`), 防止 `verifier` 与令牌随重定向外泄;
//! - 错误文案绝不含任何令牌、`verifier`、`sub` 或响应正文;
//! - 任何一步失败 fail-closed, 不写入半成品凭证。

use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::Read;
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

/// 官方浏览器登录入口。
pub const LOGIN_URL: &str = collector_provider::GROK_BOT_LOGIN_URL;
/// PKCE 授权轮询端点。
pub const POLL_URL: &str = collector_provider::GROK_BOT_AUTH_POLL_URL;
/// 推荐轮询间隔 (秒)。
pub const POLL_INTERVAL_SECS: u64 = 2;
/// 单次登录最长等待时长 (秒, 10 分钟)。
pub const LOGIN_TIMEOUT_SECS: u64 = 600;

const MAX_BODY_BYTES: u64 = 64 * 1024;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(15);
const MAX_PENDING_SESSIONS: usize = 8;

/// 内存中的待完成 PKCE 会话 (`verifier` 严禁离开后端内存)。
#[derive(Debug, Clone)]
struct PendingSession {
    uuid: String,
    verifier: String,
    issued_at_secs: i64,
    expires_in_secs: u64,
}

static PENDING_SESSIONS: OnceLock<Mutex<HashMap<String, PendingSession>>> = OnceLock::new();

fn sessions() -> &'static Mutex<HashMap<String, PendingSession>> {
    PENDING_SESSIONS.get_or_init(|| Mutex::new(HashMap::new()))
}

/// 发起登录返回给前端的非敏感句柄 (不含 `verifier` 与原始 `uuid`)。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GrokBotLoginStart {
    pub login_id: String,
    pub login_url: String,
    pub interval_secs: u64,
    pub expires_in_secs: u64,
}

/// PKCE 登录错误 (文案只含状态码与固定说明, 不含令牌 / verifier / sub)。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GrokBotLoginError {
    NetworkUnreachable,
    HttpError(u16),
    InvalidResponse(&'static str),
}

impl GrokBotLoginError {
    pub fn message(&self) -> String {
        match self {
            Self::NetworkUnreachable => "网络不可达".to_owned(),
            Self::HttpError(code) => format!("服务返回 HTTP {code}"),
            Self::InvalidResponse(detail) => format!("响应不合法: {detail}"),
        }
    }
}

/// 单次轮询结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GrokBotPollOutcome {
    Pending,
    Expired,
    Authorized(GrokBotLoginAccount),
}

/// 一次成功登录的账号产物 (可直接写入 `grokBotQuotaAccounts`)。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GrokBotLoginAccount {
    /// 稳定账号键: `sha256(sub)[..16]`。
    pub account_id: String,
    pub access_token: String,
    pub refresh_token: Option<String>,
    pub expiry: Option<i64>,
}

impl GrokBotLoginAccount {
    /// 生成 `grokBotQuotaAccounts` 单条载荷 (C252: `expiry` 必须为字符串 epoch 秒)。
    pub fn to_payload(&self) -> Value {
        let mut account = serde_json::Map::new();
        account.insert("access_token".to_owned(), json!(self.access_token));
        if let Some(refresh) = self.refresh_token.as_deref() {
            account.insert("refresh_token".to_owned(), json!(refresh));
        }
        if let Some(expiry) = self.expiry {
            account.insert("expiry".to_owned(), json!(expiry.to_string()));
        }
        Value::Object(account)
    }
}

/// 生成 32 随机字节并编码为 base64url (无填充, 43 字符); 复用两枚 v4 UUID 避免引入额外随机库。
pub fn generate_code_verifier() -> String {
    let mut bytes = Vec::with_capacity(32);
    bytes.extend_from_slice(uuid::Uuid::new_v4().as_bytes());
    bytes.extend_from_slice(uuid::Uuid::new_v4().as_bytes());
    URL_SAFE_NO_PAD.encode(bytes)
}

/// RFC 7636 PKCE S256: `base64url_no_pad(SHA256(verifier))`。
pub fn pkce_s256_challenge(verifier: &str) -> String {
    let digest = collector_provider::grok_bot_pkce_s256_digest(verifier);
    URL_SAFE_NO_PAD.encode(digest)
}

/// 拼装官方浏览器登录地址 (`mode=login&redirectTarget=cli`)。
pub fn build_login_url(challenge: &str, uuid: &str) -> String {
    format!("{LOGIN_URL}?challenge={challenge}&uuid={uuid}&mode=login&redirectTarget=cli")
}

/// 创建一次新的 PKCE 登录会话并登记于后端内存表。
pub fn start_session(now_secs: i64) -> GrokBotLoginStart {
    let login_id = uuid::Uuid::new_v4().to_string();
    let uuid = uuid::Uuid::new_v4().to_string();
    let verifier = generate_code_verifier();
    let challenge = pkce_s256_challenge(&verifier);
    let login_url = build_login_url(&challenge, &uuid);

    if let Ok(mut guard) = sessions().lock() {
        guard.retain(|_, session| {
            now_secs.saturating_sub(session.issued_at_secs) < session.expires_in_secs as i64
        });
        while guard.len() >= MAX_PENDING_SESSIONS {
            let Some(oldest_key) = guard
                .iter()
                .min_by_key(|(_, session)| session.issued_at_secs)
                .map(|(key, _)| key.clone())
            else {
                break;
            };
            guard.remove(&oldest_key);
        }
        guard.insert(
            login_id.clone(),
            PendingSession {
                uuid,
                verifier,
                issued_at_secs: now_secs,
                expires_in_secs: LOGIN_TIMEOUT_SECS,
            },
        );
    }

    GrokBotLoginStart {
        login_id,
        login_url,
        interval_secs: POLL_INTERVAL_SECS,
        expires_in_secs: LOGIN_TIMEOUT_SECS,
    }
}

/// 取消并清除指定登录会话。
pub fn cancel_session(login_id: &str) {
    if let Ok(mut guard) = sessions().lock() {
        guard.remove(login_id);
    }
}

fn is_safe_token(token: &str) -> bool {
    !token.is_empty()
        && token.len() <= 8192
        && !token
            .chars()
            .any(|ch| ch.is_control() || ch.is_whitespace() || ch == ';')
}

/// 解析 `/auth/poll` 响应: 404/429 待授权; 200 提取 JWT 与可选 `refreshToken`; 其余 fail-closed。
pub fn parse_poll_response(
    body: &[u8],
    status: u16,
) -> Result<GrokBotPollOutcome, GrokBotLoginError> {
    if status == 404 || status == 429 {
        return Ok(GrokBotPollOutcome::Pending);
    }
    if status != 200 {
        return Err(GrokBotLoginError::HttpError(status));
    }
    let object = serde_json::from_slice::<Value>(body)
        .ok()
        .and_then(|value| value.as_object().cloned())
        .ok_or(GrokBotLoginError::InvalidResponse("轮询响应不是 JSON 对象"))?;

    let access_token = object
        .get("accessToken")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_owned();
    if !is_safe_token(&access_token) {
        return Err(GrokBotLoginError::InvalidResponse("缺少有效 accessToken"));
    }
    let claims = collector_provider::parse_grok_bot_jwt(&access_token).ok_or(
        GrokBotLoginError::InvalidResponse("accessToken 不是合法 JWT"),
    )?;
    let refresh_token = object
        .get("refreshToken")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| is_safe_token(value))
        .map(str::to_owned);

    Ok(GrokBotPollOutcome::Authorized(GrokBotLoginAccount {
        account_id: collector_provider::grok_bot_account_key(&claims.sub),
        access_token,
        refresh_token,
        expiry: claims.exp,
    }))
}

fn read_body(response: ureq::Response) -> Vec<u8> {
    let mut body = Vec::new();
    let _ = response
        .into_reader()
        .take(MAX_BODY_BYTES)
        .read_to_end(&mut body);
    body
}

fn poll_http(uuid: &str, verifier: &str) -> Result<GrokBotPollOutcome, GrokBotLoginError> {
    let agent = ureq::AgentBuilder::new()
        .timeout(REQUEST_TIMEOUT)
        .redirects(0)
        .build();
    match agent
        .get(POLL_URL)
        .query("uuid", uuid)
        .query("verifier", verifier)
        .set("Accept", "application/json")
        .call()
    {
        Ok(response) => {
            let status = response.status();
            parse_poll_response(&read_body(response), status)
        }
        Err(ureq::Error::Status(code, _)) => parse_poll_response(&[], code),
        Err(_) => Err(GrokBotLoginError::NetworkUnreachable),
    }
}

/// 按 `login_id` 执行一次阻塞轮询 (须在 `off_main_thread` 内调用)。
/// 会话缺失或超时返回 `Expired`; 授权完成或失败后从内存表摘除会话。
pub fn poll_session_once(
    login_id: &str,
    now_secs: i64,
) -> Result<GrokBotPollOutcome, GrokBotLoginError> {
    let creds = {
        let Ok(mut guard) = sessions().lock() else {
            return Ok(GrokBotPollOutcome::Expired);
        };
        let Some(session) = guard.get(login_id) else {
            return Ok(GrokBotPollOutcome::Expired);
        };
        if now_secs.saturating_sub(session.issued_at_secs) >= session.expires_in_secs as i64 {
            guard.remove(login_id);
            return Ok(GrokBotPollOutcome::Expired);
        }
        (session.uuid.clone(), session.verifier.clone())
    };

    let outcome = poll_http(&creds.0, &creds.1);
    match &outcome {
        Ok(GrokBotPollOutcome::Pending) => {}
        _ => cancel_session(login_id),
    }
    outcome
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_jwt(sub: &str, exp: i64) -> String {
        let header = URL_SAFE_NO_PAD.encode(br#"{"alg":"HS256","typ":"JWT"}"#);
        let payload = URL_SAFE_NO_PAD.encode(
            serde_json::to_vec(&json!({ "sub": sub, "exp": exp, "type": "session" })).unwrap(),
        );
        format!("{header}.{payload}.fixture-sig")
    }

    #[test]
    fn pkce_s256_matches_rfc7636_test_vector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
        let expected = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM";
        assert_eq!(pkce_s256_challenge(verifier), expected);
    }

    #[test]
    fn start_session_keeps_verifier_server_side_and_builds_expected_url() {
        let started = start_session(1_796_093_951);
        assert!(started
            .login_url
            .starts_with("https://cursor.com/loginDeepControl?challenge="));
        assert!(started.login_url.contains("&mode=login&redirectTarget=cli"));
        assert_eq!(started.interval_secs, POLL_INTERVAL_SECS);
        assert_eq!(started.expires_in_secs, LOGIN_TIMEOUT_SECS);
        // 取消后再次轮询应直接判定 Expired, 不发起网络请求。
        cancel_session(&started.login_id);
        assert_eq!(
            poll_session_once(&started.login_id, 1_796_093_955).unwrap(),
            GrokBotPollOutcome::Expired
        );
    }

    #[test]
    fn expired_session_returns_expired_without_network() {
        let started = start_session(1_796_000_000);
        let outcome =
            poll_session_once(&started.login_id, 1_796_000_000 + LOGIN_TIMEOUT_SECS as i64)
                .unwrap();
        assert_eq!(outcome, GrokBotPollOutcome::Expired);
    }

    #[test]
    fn parse_poll_response_handles_pending_authorized_and_errors() {
        assert_eq!(
            parse_poll_response(b"Not found", 404).unwrap(),
            GrokBotPollOutcome::Pending
        );
        assert_eq!(
            parse_poll_response(b"", 429).unwrap(),
            GrokBotPollOutcome::Pending
        );
        assert_eq!(
            parse_poll_response(b"", 500).unwrap_err(),
            GrokBotLoginError::HttpError(500)
        );
        assert!(matches!(
            parse_poll_response(br#"{"accessToken":"not-a-jwt"}"#, 200),
            Err(GrokBotLoginError::InvalidResponse(_))
        ));

        let jwt = make_jwt("grok|user_01", 1_801_235_861);
        let body = serde_json::to_vec(&json!({
            "accessToken": jwt,
            "refreshToken": "fixture-rt",
            "authId": "grok|user_01"
        }))
        .unwrap();
        let GrokBotPollOutcome::Authorized(account) = parse_poll_response(&body, 200).unwrap()
        else {
            panic!("200 合法响应应返回 Authorized");
        };
        assert_eq!(account.account_id, "f827599c055f9a8a");
        assert_eq!(account.refresh_token.as_deref(), Some("fixture-rt"));
        assert_eq!(account.expiry, Some(1_801_235_861));
        let payload = account.to_payload();
        assert_eq!(payload["access_token"], jwt);
        assert_eq!(payload["refresh_token"], "fixture-rt");
        // C252: expiry 必须是字符串 epoch 秒
        assert_eq!(payload["expiry"], "1801235861");
    }
}
