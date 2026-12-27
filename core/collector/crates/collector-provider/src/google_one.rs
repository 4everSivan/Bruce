//! Google One AI 订阅额度 Hybrid 查额引擎 (T62, design/02 规则 22)。
//!
//! - 快路径（约 1s）：有效 `access_token` 直连控制面：
//!   1. `POST loadCodeAssist`（Daily → Sandbox → Prod，消费级附 `X-Aicode-Account-Track: consumer`，
//!      归一化 5 档位并识别 Workspace）；
//!   2. `POST retrieveUserQuotaSummary`（仅 Daily → Sandbox，故意不回退 Prod）；
//! - 双池映射：严格只输出 `gemini`（Gemini Models）与 `third_party`（Claude and GPT models）
//!   两个真实额度池（每池 `5h` + `weekly`），不虚构 Argon 第 3 池；
//!   proto3 零值缺省 `remainingFraction` 还原为 `0.0`（即 `100%` 已用）；
//! - 慢路径 / 续期降级（零硬编码 OAuth 密钥）：仅当账号标记为本机活跃槽（`is_active == true`）
//!   且令牌缺省/临期/401 时，先探 `agy login --help` 含 `--no-browser`（阻断旧版 `< 1.5.28`），
//!   再调 `agy --print /usage --output-format json`（清 `GEMINI_API_KEY` / `GOOGLE_GEMINI_BASE_URL`、
//!   限时 + Drop 强杀子进程）并回读刷新后令牌经 `credentialUpdates` 写回 Bruce 副本。

use crate::{
    bounded_http_body, captured_epoch, clamp_percent, invalid_credential, invalid_payload, number,
    provider_headers, reset_epoch, service_result, CancellationToken, HttpClient, HttpRequest,
    HttpResponse, ProviderError, ProviderRequest, QuotaProvider,
};
use serde_json::{json, Map, Value};
use sha2::{Digest, Sha256};
use std::io::Read;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

/// `loadCodeAssist` 端点降级链：Daily → Sandbox → Prod。
pub const GOOGLE_ONE_LOAD_CODE_ASSIST_URLS: [&str; 3] = [
    "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist",
    "https://daily-cloudcode-pa.sandbox.googleapis.com/v1internal:loadCodeAssist",
    "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist",
];

/// `retrieveUserQuotaSummary` 端点降级链：仅 Daily → Sandbox，故意不回退 Prod。
pub const GOOGLE_ONE_QUOTA_SUMMARY_URLS: [&str; 2] = [
    "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary",
    "https://daily-cloudcode-pa.sandbox.googleapis.com/v1internal:retrieveUserQuotaSummary",
];

/// 消费级 / 统一会话账号轨道请求头。
pub const GOOGLE_ONE_ACCOUNT_TRACK_HEADER: &str = "X-Aicode-Account-Track";
pub const GOOGLE_ONE_ACCOUNT_TRACK_CONSUMER: &str = "consumer";
/// 主动续期提前量（秒）。
pub const GOOGLE_ONE_REFRESH_SKEW_SECS: i64 = 60;

const FIVE_HOUR_MINUTES: u64 = 5 * 60;
const WEEKLY_MINUTES: u64 = 7 * 24 * 60;
const GOOGLE_ONE_USER_AGENT: &str = "antigravity/1.15.8";
const AGY_MIN_VERSION_FLAG: &str = "--no-browser";
const AGY_KEYCHAIN_UNIFIED_SERVICE: &str = "gemini:antigravity-unified";
const AGY_KEYCHAIN_LEGACY_SERVICE: &str = "gemini:antigravity";
const GO_KEYRING_B64_PREFIX: &str = "go-keyring-base64:";

/// 账号键：`sha256(lowercase(email))` 十六进制前 16 位。
pub fn google_one_account_key(email: &str) -> String {
    let normalized = email.trim().to_ascii_lowercase();
    let digest = Sha256::digest(normalized.as_bytes());
    format!("{digest:x}")[..16].to_owned()
}

/// 403 响应的精细分类 (design/02 规则 22)。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GoogleOne403Kind {
    /// 地区不支持（不锁号，可换节点重试）。
    RegionUnsupported,
    /// 高置信 TOS 封禁 / 停用。
    TosBanned,
    /// 需要安全验证挑战（VALIDATION_REQUIRED）。
    ValidationRequired,
    /// 账号当前无订阅额度资格（not_eligible）。
    NotEligible,
}

/// 解析 403 响应体并映射到精细分类与 ProviderError。
pub fn classify_google_one_403(body: &[u8]) -> (GoogleOne403Kind, ProviderError) {
    let text = extract_error_text(body);
    let lower = text.to_ascii_lowercase();

    if lower.contains("unsupported_region")
        || lower.contains("not available in your country")
        || lower.contains("location is not supported")
        || lower.contains("ineligible_country")
        || lower.contains("region_not_supported")
        || lower.contains("geo_blocked")
        || (lower.contains("region") && lower.contains("not supported"))
    {
        return (
            GoogleOne403Kind::RegionUnsupported,
            ProviderError::new(
                "PROVIDER_REGION_UNSUPPORTED",
                "response",
                "当前出口地区暂不支持 Google One AI（请切换出口节点后重试）",
                true,
            ),
        );
    }

    if lower.contains("validation_required")
        || lower.contains("account_verification")
        || lower.contains("verify your account")
        || lower.contains("verification required")
        || lower.contains("security_challenge")
    {
        return (
            GoogleOne403Kind::ValidationRequired,
            ProviderError::new(
                "PROVIDER_AUTH_REJECTED",
                "response",
                "Google 账号需要安全验证 (VALIDATION_REQUIRED)",
                false,
            ),
        );
    }

    if lower.contains("account_banned")
        || lower.contains("tos_violation")
        || lower.contains("terms of service")
        || lower.contains("account has been suspended")
        || lower.contains("account suspended")
        || lower.contains("account disabled")
        || lower.contains("banned")
        || lower.contains("abuse")
    {
        return (
            GoogleOne403Kind::TosBanned,
            ProviderError::new(
                "PROVIDER_PERMISSION_DENIED",
                "response",
                "Google One AI 账号受限或已被封禁 (banned)",
                false,
            ),
        );
    }

    (
        GoogleOne403Kind::NotEligible,
        ProviderError::new(
            "PROVIDER_PERMISSION_DENIED",
            "response",
            "当前账号暂无 Google One AI 额度资格 (not_eligible)",
            false,
        ),
    )
}

fn extract_error_text(body: &[u8]) -> String {
    if let Ok(json) = serde_json::from_slice::<Value>(body) {
        let mut parts = Vec::new();
        if let Some(error) = json.get("error").and_then(Value::as_object) {
            for key in ["status", "message", "reason"] {
                if let Some(val) = error.get(key).and_then(Value::as_str) {
                    parts.push(val.to_owned());
                }
            }
            if let Some(details) = error.get("details").and_then(Value::as_array) {
                for detail in details {
                    if let Some(obj) = detail.as_object() {
                        for key in ["reason", "message", "domain"] {
                            if let Some(val) = obj.get(key).and_then(Value::as_str) {
                                parts.push(val.to_owned());
                            }
                        }
                    }
                }
            }
        }
        if !parts.is_empty() {
            return parts.join(" | ");
        }
    }
    String::from_utf8_lossy(body).into_owned()
}

/// `loadCodeAssist` 解析结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LoadCodeAssistResult {
    pub project_id: Option<String>,
    /// 归一化档位：`FREE` / `PLUS` / `PRO` / `ULTRA` / `ENTERPRISE`。
    pub tier: String,
    pub is_workspace_user: bool,
    /// 原始档位标识（便于诊断与 planAliases 匹配）。
    pub raw_tier_id: Option<String>,
}

/// 解析 `loadCodeAssist` 响应：提取 `cloudaicompanionProject`、5 档位归一化与 Workspace 识别。
pub fn parse_load_code_assist(payload: &Value) -> LoadCodeAssistResult {
    let project_id = payload.get("cloudaicompanionProject").and_then(|value| {
        if let Some(text) = value.as_str() {
            let trimmed = text.trim();
            (!trimmed.is_empty()).then(|| trimmed.to_owned())
        } else {
            value
                .as_object()
                .and_then(|obj| obj.get("id").or_else(|| obj.get("projectId")))
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_owned)
        }
    });

    let explicit_workspace = payload
        .get("isWorkspaceUser")
        .or_else(|| payload.get("is_workspace_user"))
        .and_then(Value::as_bool)
        .unwrap_or(false);

    let paid_tier = extract_tier_id(payload.get("paidTier"));
    let current_tier = extract_tier_id(payload.get("currentTier"));
    let allowed_tier = payload
        .get("allowedTiers")
        .and_then(Value::as_array)
        .and_then(|tiers| {
            tiers
                .iter()
                .find(|tier| {
                    tier.get("isDefault")
                        .and_then(Value::as_bool)
                        .unwrap_or(false)
                })
                .or_else(|| tiers.first())
                .and_then(|tier| extract_tier_id(Some(tier)))
        });

    let raw_tier_id = paid_tier.or(current_tier).or(allowed_tier);
    let tier_is_workspace = raw_tier_id.as_deref().is_some_and(|raw| {
        let lower = raw.to_ascii_lowercase();
        lower.starts_with("ws-") || lower.contains("workspace") || lower.contains("enterprise")
    });
    let is_workspace_user = explicit_workspace || tier_is_workspace;
    let tier = normalize_google_one_tier(raw_tier_id.as_deref(), is_workspace_user);

    LoadCodeAssistResult {
        project_id,
        tier,
        is_workspace_user,
        raw_tier_id,
    }
}

fn extract_tier_id(tier_value: Option<&Value>) -> Option<String> {
    let value = tier_value?;
    if let Some(text) = value.as_str() {
        let trimmed = text.trim();
        return (!trimmed.is_empty()).then(|| trimmed.to_owned());
    }
    let obj = value.as_object()?;
    for key in ["id", "tierId", "name"] {
        if let Some(text) = obj.get(key).and_then(Value::as_str) {
            let trimmed = text.trim();
            if !trimmed.is_empty() {
                return Some(trimmed.to_owned());
            }
        }
    }
    None
}

/// 将上游档位归一为 `FREE` / `PLUS` / `PRO` / `ULTRA` / `ENTERPRISE`。
pub fn normalize_google_one_tier(raw: Option<&str>, is_workspace_user: bool) -> String {
    if is_workspace_user {
        return "ENTERPRISE".to_owned();
    }
    let Some(raw) = raw else {
        return "FREE".to_owned();
    };
    let lower = raw.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return "FREE".to_owned();
    }
    if lower.starts_with("ws-") || lower.contains("workspace") || lower.contains("enterprise") {
        return "ENTERPRISE".to_owned();
    }
    if lower.contains("ultra") || lower.contains("helium") {
        return "ULTRA".to_owned();
    }
    if lower.contains("pro") || lower == "standard-tier" || lower.contains("g1-pro") {
        return "PRO".to_owned();
    }
    if lower.contains("plus") || lower.contains("g1-plus") {
        return "PLUS".to_owned();
    }
    "FREE".to_owned()
}

/// 刷新后从活跃槽回读的令牌。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GoogleOneRefreshedToken {
    pub access_token: String,
    pub refresh_token: Option<String>,
    pub expiry_secs: Option<i64>,
    pub email: Option<String>,
}

/// 可注入的官方 `agy` CLI 运行器，用于版本门控、活跃槽降级刷新与单元测试隔离。
pub trait AgyCliRunner: Send + Sync {
    /// 执行 `agy login --help`，供调用方检查是否含 `--no-browser`。
    fn login_help(&self, timeout: Duration) -> Result<String, ProviderError>;

    /// 执行 `agy --print /usage --output-format json`（需清除代理/API Key 覆盖环境变量）。
    fn print_usage_json(&self, timeout: Duration) -> Result<String, ProviderError>;

    /// 从当前本机活跃 Antigravity 钥匙串槽只读回读刷新后的令牌（仅限活跃邮箱匹配时返回）。
    fn read_refreshed_active_token(
        &self,
        expected_email: Option<&str>,
    ) -> Option<GoogleOneRefreshedToken>;
}

/// 子进程超时/提前 Drop 强制回收守卫（等价 kill_on_drop，无 unsafe）。
struct ChildKillGuard(Option<Child>);

impl ChildKillGuard {
    fn new(child: Child) -> Self {
        Self(Some(child))
    }

    fn wait_with_output(mut self, timeout: Duration) -> Result<(i32, Vec<u8>, Vec<u8>), String> {
        let mut child = self.0.take().ok_or_else(|| "子进程句柄缺失".to_owned())?;
        let stdout_handle = child.stdout.take().map(|mut reader| {
            std::thread::spawn(move || {
                let mut buf = Vec::new();
                let _ = reader.read_to_end(&mut buf);
                buf
            })
        });
        let stderr_handle = child.stderr.take().map(|mut reader| {
            std::thread::spawn(move || {
                let mut buf = Vec::new();
                let _ = reader.read_to_end(&mut buf);
                buf
            })
        });

        let deadline = Instant::now() + timeout;
        let status = loop {
            match child.try_wait() {
                Ok(Some(status)) => break status,
                Ok(None) => {
                    if Instant::now() >= deadline {
                        let _ = child.kill();
                        let _ = child.wait();
                        return Err("命令执行超时".to_owned());
                    }
                    std::thread::sleep(Duration::from_millis(25));
                }
                Err(error) => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(format!("等待子进程失败: {error}"));
                }
            }
        };

        let stdout = stdout_handle
            .and_then(|handle| handle.join().ok())
            .unwrap_or_default();
        let stderr = stderr_handle
            .and_then(|handle| handle.join().ok())
            .unwrap_or_default();
        Ok((status.code().unwrap_or(-1), stdout, stderr))
    }
}

impl Drop for ChildKillGuard {
    fn drop(&mut self) {
        if let Some(mut child) = self.0.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

/// 生产环境 `agy` CLI 运行器。
#[derive(Debug, Default, Clone, Copy)]
pub struct SystemAgyCliRunner;

impl SystemAgyCliRunner {
    fn run_agy(args: &[&str], timeout: Duration) -> Result<(i32, String, String), ProviderError> {
        let mut cmd = Command::new("agy");
        cmd.args(args)
            .env_remove("GEMINI_API_KEY")
            .env_remove("GOOGLE_GEMINI_BASE_URL")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        let child = cmd.spawn().map_err(|error| {
            if error.kind() == std::io::ErrorKind::NotFound {
                ProviderError::new(
                    "PROVIDER_CLI_UNAVAILABLE",
                    "credential",
                    "未找到 agy CLI，请先安装 Antigravity CLI >= 1.5.28",
                    false,
                )
            } else {
                ProviderError::new(
                    "PROVIDER_CLI_UNAVAILABLE",
                    "credential",
                    format!("启动 agy CLI 失败: {error}"),
                    true,
                )
            }
        })?;
        let (code, stdout, stderr) = ChildKillGuard::new(child)
            .wait_with_output(timeout)
            .map_err(|message| {
                ProviderError::new(
                    "PROVIDER_TIMEOUT",
                    "request",
                    format!("agy {message}"),
                    true,
                )
            })?;
        Ok((
            code,
            String::from_utf8_lossy(&stdout).into_owned(),
            String::from_utf8_lossy(&stderr).into_owned(),
        ))
    }
}

impl AgyCliRunner for SystemAgyCliRunner {
    fn login_help(&self, timeout: Duration) -> Result<String, ProviderError> {
        let (_code, stdout, stderr) = Self::run_agy(&["login", "--help"], timeout)?;
        Ok(format!("{stdout}\n{stderr}"))
    }

    fn print_usage_json(&self, timeout: Duration) -> Result<String, ProviderError> {
        let (code, stdout, stderr) =
            Self::run_agy(&["--print", "/usage", "--output-format", "json"], timeout)?;
        if code != 0 {
            let hint = stderr.trim();
            let msg = if hint.is_empty() {
                format!("agy 用量查询退出码 {code}")
            } else {
                format!(
                    "agy 用量查询失败: {}",
                    hint.chars().take(80).collect::<String>()
                )
            };
            return Err(ProviderError::new(
                "PROVIDER_AUTH_REJECTED",
                "request",
                msg,
                true,
            ));
        }
        Ok(stdout)
    }

    fn read_refreshed_active_token(
        &self,
        expected_email: Option<&str>,
    ) -> Option<GoogleOneRefreshedToken> {
        #[cfg(target_os = "macos")]
        {
            let home = std::env::var_os("HOME").map(std::path::PathBuf::from)?;
            let unified_marker = home.join(".gemini").join("antigravity-unified-session");
            let services = if unified_marker.exists() {
                [AGY_KEYCHAIN_UNIFIED_SERVICE, AGY_KEYCHAIN_LEGACY_SERVICE]
            } else {
                [AGY_KEYCHAIN_LEGACY_SERVICE, AGY_KEYCHAIN_UNIFIED_SERVICE]
            };
            for service in services {
                let child = Command::new("/usr/bin/security")
                    .args(["find-generic-password", "-s", service, "-w"])
                    .stdin(Stdio::null())
                    .stdout(Stdio::piped())
                    .stderr(Stdio::null())
                    .spawn()
                    .ok()?;
                let (code, stdout, _) = ChildKillGuard::new(child)
                    .wait_with_output(Duration::from_secs(2))
                    .ok()?;
                if code != 0 {
                    continue;
                }
                let raw = String::from_utf8_lossy(&stdout);
                if let Some(parsed) = parse_agy_keychain_secret(raw.trim()) {
                    if let Some(expected) = expected_email {
                        if let Some(actual) = parsed.email.as_deref() {
                            if !actual.eq_ignore_ascii_case(expected.trim()) {
                                return None;
                            }
                        }
                    }
                    return Some(parsed);
                }
            }
            None
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = expected_email;
            None
        }
    }
}

/// 解码 `go-keyring-base64:<b64>` 或纯 JSON 格式的 Antigravity 钥匙串载荷。
pub fn parse_agy_keychain_secret(raw: &str) -> Option<GoogleOneRefreshedToken> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let json_bytes = if let Some(b64) = trimmed.strip_prefix(GO_KEYRING_B64_PREFIX) {
        decode_base64_standard(b64.trim())?
    } else {
        trimmed.as_bytes().to_vec()
    };
    let value: Value = serde_json::from_slice(&json_bytes).ok()?;
    let obj = value.as_object()?;
    let access_token = obj
        .get("access_token")
        .or_else(|| obj.get("accessToken"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())?
        .to_owned();
    let refresh_token = obj
        .get("refresh_token")
        .or_else(|| obj.get("refreshToken"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let expiry_secs = parse_expiry_secs(
        obj.get("expiry_timestamp")
            .or_else(|| obj.get("expiry"))
            .or_else(|| obj.get("expiry_date"))
            .or_else(|| obj.get("expires_at")),
    );
    let email = obj
        .get("email")
        .or_else(|| obj.get("id_token_email"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .or_else(|| {
            obj.get("id_token")
                .and_then(Value::as_str)
                .and_then(extract_jwt_email)
        });
    Some(GoogleOneRefreshedToken {
        access_token,
        refresh_token,
        expiry_secs,
        email,
    })
}

fn decode_base64_standard(input: &str) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(input.len() * 3 / 4);
    let mut buffer: u32 = 0;
    let mut bits: u32 = 0;
    for byte in input.bytes() {
        if byte == b'=' || byte.is_ascii_whitespace() {
            continue;
        }
        let val = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' | b'-' => 62,
            b'/' | b'_' => 63,
            _ => return None,
        };
        buffer = (buffer << 6) | u32::from(val);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push(((buffer >> bits) & 0xff) as u8);
        }
    }
    Some(out)
}

fn extract_jwt_email(jwt: &str) -> Option<String> {
    let payload_b64 = jwt.split('.').nth(1)?;
    let bytes = decode_base64_standard(payload_b64)?;
    let val: Value = serde_json::from_slice(&bytes).ok()?;
    val.get("email")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
}

/// 校验 `agy login --help` 输出是否支持 `--no-browser`（即 `agy >= 1.5.28`）。
pub fn ensure_agy_supports_unified_session(help_output: &str) -> Result<(), ProviderError> {
    if help_output.contains(AGY_MIN_VERSION_FLAG) {
        Ok(())
    } else {
        Err(ProviderError::new(
            "PROVIDER_OUTDATED_CLI",
            "credential",
            "agy CLI 版本过旧（缺少 --no-browser），请升级至 >= 1.5.28 以支持 2.40+ 统一会话",
            false,
        ))
    }
}

#[derive(Debug, Clone)]
struct GoogleOneCredentials {
    email: Option<String>,
    access_token: Option<String>,
    expiry_secs: Option<i64>,
    project_id: Option<String>,
    is_active: bool,
    is_consumer_track: bool,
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
                return collector_domain::parse_rfc3339_or_naive_utc(trimmed)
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

fn parse_credentials(credential: &Value) -> Result<GoogleOneCredentials, ProviderError> {
    let object = credential.as_object().ok_or_else(invalid_credential)?;
    let access_token = object
        .get("access_token")
        .or_else(|| object.get("accessToken"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.chars().any(|c| c.is_control() || c.is_whitespace()))
        .map(str::to_owned);
    let email = object
        .get("email")
        .or_else(|| object.get("id_token_email"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let project_id = object
        .get("project_id")
        .or_else(|| object.get("projectId"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let expiry_secs = parse_expiry_secs(
        object
            .get("expiry_timestamp")
            .or_else(|| object.get("expiry"))
            .or_else(|| object.get("expires_at"))
            .or_else(|| object.get("expiresAt")),
    );
    let is_active = object
        .get("is_active")
        .or_else(|| object.get("isActive"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let is_consumer_track = object
        .get("account_track")
        .and_then(Value::as_str)
        .map(|track| !track.eq_ignore_ascii_case("enterprise"))
        .unwrap_or(true);

    if access_token.is_none() && !is_active {
        return Err(invalid_credential());
    }

    Ok(GoogleOneCredentials {
        email,
        access_token,
        expiry_secs,
        project_id,
        is_active,
        is_consumer_track,
    })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum QuotaPool {
    Gemini,
    ThirdParty,
}

impl QuotaPool {
    fn key(self) -> &'static str {
        match self {
            Self::Gemini => "gemini",
            Self::ThirdParty => "third_party",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum QuotaWindowSlot {
    FiveHour,
    Weekly,
}

impl QuotaWindowSlot {
    fn suffix(self) -> &'static str {
        match self {
            Self::FiveHour => "5h",
            Self::Weekly => "weekly",
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::FiveHour => "每 5 小时",
            Self::Weekly => "每周",
        }
    }

    fn window_mode(self) -> &'static str {
        match self {
            Self::FiveHour => "rolling",
            Self::Weekly => "block",
        }
    }

    fn window_minutes(self) -> u64 {
        match self {
            Self::FiveHour => FIVE_HOUR_MINUTES,
            Self::Weekly => WEEKLY_MINUTES,
        }
    }
}

fn classify_pool(text: &str) -> Option<QuotaPool> {
    let lower = text.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return None;
    }
    if lower.contains("third_party")
        || lower.contains("thirdparty")
        || lower.contains("third-party")
        || lower.contains("claude")
        || lower.contains("gpt")
        || lower.contains("openai")
        || lower.contains("anthropic")
    {
        return Some(QuotaPool::ThirdParty);
    }
    if lower.contains("gemini") || lower.contains("google") {
        return Some(QuotaPool::Gemini);
    }
    None
}

fn classify_window_slot(
    obj: &Map<String, Value>,
    extra_hint: Option<&str>,
) -> Option<QuotaWindowSlot> {
    let mut hints: Vec<String> = Vec::new();
    if let Some(hint) = extra_hint {
        hints.push(hint.to_owned());
    }
    for key in [
        "window",
        "windowType",
        "window_type",
        "period",
        "type",
        "duration",
        "bucketId",
        "bucket_id",
        "id",
        "label",
        "name",
    ] {
        if let Some(val) = obj.get(key).and_then(Value::as_str) {
            hints.push(val.to_owned());
        }
    }
    for hint in &hints {
        let lower = hint.to_ascii_lowercase();
        if lower.contains("weekly")
            || lower.contains("week")
            || lower.contains("7d")
            || lower.contains("seven_day")
            || lower.contains("sevenday")
            || lower.contains("7_day")
            || lower.contains("168h")
            || lower.contains("604800")
        {
            return Some(QuotaWindowSlot::Weekly);
        }
        if lower.contains("5h")
            || lower.contains("five_hour")
            || lower.contains("fivehour")
            || lower.contains("5_hour")
            || lower.contains("5-hour")
            || lower.contains("short")
            || lower.contains("300m")
            || lower.contains("18000")
        {
            return Some(QuotaWindowSlot::FiveHour);
        }
    }
    if let Some(mins) = number(
        obj.get("windowMinutes")
            .or_else(|| obj.get("window_minutes")),
    ) {
        if (mins - 300.0).abs() < 1.0 {
            return Some(QuotaWindowSlot::FiveHour);
        }
        if (mins - 10080.0).abs() < 1.0 {
            return Some(QuotaWindowSlot::Weekly);
        }
    }
    if let Some(secs) = number(
        obj.get("windowSeconds")
            .or_else(|| obj.get("window_seconds")),
    ) {
        if (secs - 18000.0).abs() < 60.0 {
            return Some(QuotaWindowSlot::FiveHour);
        }
        if (secs - 604800.0).abs() < 60.0 {
            return Some(QuotaWindowSlot::Weekly);
        }
    }
    None
}

fn bucket_pool_hint(obj: &Map<String, Value>) -> Option<QuotaPool> {
    for key in [
        "pool",
        "poolId",
        "pool_id",
        "group",
        "modelGroup",
        "model_group",
        "modelFamily",
        "model_family",
        "bucketId",
        "bucket_id",
        "id",
        "name",
        "label",
        "title",
    ] {
        if let Some(val) = obj.get(key).and_then(Value::as_str) {
            if let Some(pool) = classify_pool(val) {
                return Some(pool);
            }
        }
    }
    if let Some(models) = obj.get("models").and_then(Value::as_array) {
        for model in models {
            if let Some(name) = model.as_str() {
                if let Some(pool) = classify_pool(name) {
                    return Some(pool);
                }
            }
        }
    }
    None
}

fn has_proto3_presence_marker(obj: &Map<String, Value>) -> bool {
    [
        "resetTime",
        "reset_time",
        "resetsAt",
        "resets_at",
        "bucketId",
        "bucket_id",
        "window",
        "windowType",
        "window_type",
        "period",
        "duration",
        "label",
        "modelGroup",
        "model_group",
        "pool",
    ]
    .iter()
    .any(|key| obj.get(*key).is_some_and(|value| !value.is_null()))
}

fn extract_used_percent(obj: &Map<String, Value>) -> Option<f64> {
    if let Some(rem_frac) = number(
        obj.get("remainingFraction")
            .or_else(|| obj.get("remaining_fraction")),
    ) {
        return Some(clamp_percent((1.0 - rem_frac) * 100.0));
    }
    if let Some(rem_pct) = number(
        obj.get("remainingPercent")
            .or_else(|| obj.get("remaining_percent")),
    ) {
        return Some(clamp_percent(100.0 - rem_pct));
    }
    if let Some(used_pct) = number(obj.get("usedPercent").or_else(|| obj.get("used_percent"))) {
        return Some(clamp_percent(used_pct));
    }
    if let Some(used_frac) = number(obj.get("usedFraction").or_else(|| obj.get("used_fraction"))) {
        return Some(clamp_percent(used_frac * 100.0));
    }
    // Proto3 零值规则：remainingFraction == 0.0 在 JSON 中被省略，只要桶含存在性标记即还原为 100% 已用。
    if has_proto3_presence_marker(obj) {
        return Some(100.0);
    }
    None
}

fn parse_bucket_entry(
    obj: &Map<String, Value>,
    inherited_pool: Option<QuotaPool>,
    slot_hint: Option<&str>,
) -> Option<((QuotaPool, QuotaWindowSlot), Value)> {
    let pool = inherited_pool.or_else(|| bucket_pool_hint(obj))?;
    let slot = classify_window_slot(obj, slot_hint)?;
    let used_percent = extract_used_percent(obj)?;
    let resets_at = reset_epoch(
        obj.get("resetTime")
            .or_else(|| obj.get("reset_time"))
            .or_else(|| obj.get("resetsAt"))
            .or_else(|| obj.get("resets_at")),
    );

    let window_key = format!("{}_{}", pool.key(), slot.suffix());
    let entry = json!({
        "label": slot.label(),
        "windowKey": window_key,
        "windowMode": slot.window_mode(),
        "usedPercent": used_percent,
        "windowMinutes": slot.window_minutes(),
        "resetsAt": resets_at,
        "pool": pool.key(),
    });
    Some(((pool, slot), entry))
}

fn collect_windows_from_pool_obj(
    pool: QuotaPool,
    obj: &Map<String, Value>,
    out: &mut std::collections::BTreeMap<(QuotaPool, QuotaWindowSlot), Value>,
) {
    for array_key in ["windows", "buckets", "limits", "quotas"] {
        if let Some(items) = obj.get(array_key).and_then(Value::as_array) {
            for item in items {
                if let Some(item_obj) = item.as_object() {
                    if let Some((key, win)) = parse_bucket_entry(item_obj, Some(pool), None) {
                        out.entry(key).or_insert(win);
                    }
                }
            }
        }
    }
    for (slot_key, hint) in [
        ("fiveHour", "5h"),
        ("five_hour", "5h"),
        ("5h", "5h"),
        ("shortWindow", "5h"),
        ("short", "5h"),
        ("weekly", "weekly"),
        ("week", "weekly"),
        ("sevenDay", "weekly"),
        ("seven_day", "weekly"),
        ("7d", "weekly"),
    ] {
        if let Some(slot_obj) = obj.get(slot_key).and_then(Value::as_object) {
            if let Some((key, win)) = parse_bucket_entry(slot_obj, Some(pool), Some(hint)) {
                out.entry(key).or_insert(win);
            }
        }
    }
}

/// 解析 `retrieveUserQuotaSummary` 或 `agy --print /usage --output-format json` 响应。
///
/// 严格仅映射 2 个真实额度池：`gemini`（Gemini Models）与 `third_party`（Claude and GPT models），
/// 每池 `5h` 与 `weekly`，忽略任何未知第 3 池；proto3 缺省 `remainingFraction` 还原为 100% 已用。
pub fn parse_google_one_quota_summary(
    payload: &Value,
    plan: Option<String>,
) -> Result<Value, ProviderError> {
    let root = payload
        .as_object()
        .and_then(|obj| {
            obj.get("summary")
                .or_else(|| obj.get("usage"))
                .or_else(|| obj.get("quota"))
                .or_else(|| obj.get("data"))
                .and_then(Value::as_object)
                .or(Some(obj))
        })
        .ok_or_else(invalid_payload)?;

    let mut windows_map: std::collections::BTreeMap<(QuotaPool, QuotaWindowSlot), Value> =
        std::collections::BTreeMap::new();

    // 1. 扁平桶数组（retrieveUserQuotaSummary 主形态）
    for key in [
        "buckets",
        "userQuotaBuckets",
        "quotaBuckets",
        "modelQuotas",
        "quotas",
        "windows",
    ] {
        if let Some(items) = root.get(key).and_then(Value::as_array) {
            for item in items {
                if let Some(obj) = item.as_object() {
                    if let Some((map_key, win)) = parse_bucket_entry(obj, None, None) {
                        windows_map.entry(map_key).or_insert(win);
                    }
                }
            }
        }
    }

    // 2. 分组池数组（pools / modelGroups / groups）
    for key in ["pools", "modelGroups", "model_groups", "groups"] {
        if let Some(groups) = root.get(key).and_then(Value::as_array) {
            for group in groups {
                if let Some(group_obj) = group.as_object() {
                    if let Some(pool) = bucket_pool_hint(group_obj) {
                        collect_windows_from_pool_obj(pool, group_obj, &mut windows_map);
                    }
                }
            }
        }
    }

    // 3. 分组池对象（gemini / thirdParty / third_party / claudeAndGpt）
    for (key, value) in root {
        let Some(pool) = classify_pool(key) else {
            continue;
        };
        if let Some(pool_obj) = value.as_object() {
            collect_windows_from_pool_obj(pool, pool_obj, &mut windows_map);
        } else if let Some(items) = value.as_array() {
            for item in items {
                if let Some(item_obj) = item.as_object() {
                    if let Some((map_key, win)) = parse_bucket_entry(item_obj, Some(pool), None) {
                        windows_map.entry(map_key).or_insert(win);
                    }
                }
            }
        }
    }

    let resolved_plan = plan
        .or_else(|| {
            root.get("plan")
                .or_else(|| root.get("tier"))
                .and_then(Value::as_str)
                .map(|raw| normalize_google_one_tier(Some(raw), false))
        })
        .map(Value::String);

    let windows: Vec<Value> = windows_map.into_values().collect();
    if windows.is_empty()
        && !root.contains_key("buckets")
        && !root.contains_key("userQuotaBuckets")
        && !root.contains_key("quotaBuckets")
        && !root.contains_key("pools")
        && !root.contains_key("modelGroups")
        && !root.contains_key("gemini")
        && !root.contains_key("third_party")
        && !root.contains_key("thirdParty")
    {
        return Err(invalid_payload());
    }

    Ok(service_result("windows", resolved_plan, windows))
}

/// Google One AI Hybrid 订阅额度采集器。
pub struct GoogleOneProvider {
    cli: Box<dyn AgyCliRunner>,
}

impl Default for GoogleOneProvider {
    fn default() -> Self {
        Self {
            cli: Box::new(SystemAgyCliRunner),
        }
    }
}

impl GoogleOneProvider {
    /// 测试用构造器：注入 mock `agy` CLI 运行器，不触碰本机进程或钥匙串。
    pub fn with_cli_runner(cli: Box<dyn AgyCliRunner>) -> Self {
        Self { cli }
    }

    fn post_with_fallback(
        request: &ProviderRequest,
        urls: &[&str],
        token: &str,
        body: Vec<u8>,
        include_consumer_track: bool,
        http: &dyn HttpClient,
        cancellation: &CancellationToken,
    ) -> Result<Value, ProviderError> {
        let mut last_error: Option<ProviderError> = None;
        for url in urls {
            cancellation.check().map_err(ProviderError::from_runtime)?;
            let mut header_entries: Vec<(&str, String)> = vec![
                ("Authorization", format!("Bearer {token}")),
                ("Content-Type", "application/json".to_owned()),
                ("Accept", "application/json".to_owned()),
                ("User-Agent", GOOGLE_ONE_USER_AGENT.to_owned()),
            ];
            if include_consumer_track {
                header_entries.push((
                    GOOGLE_ONE_ACCOUNT_TRACK_HEADER,
                    GOOGLE_ONE_ACCOUNT_TRACK_CONSUMER.to_owned(),
                ));
            }
            let response: HttpResponse = match http.send(
                HttpRequest {
                    method: "POST".to_owned(),
                    url: (*url).to_owned(),
                    headers: provider_headers(&header_entries),
                    body: Some(body.clone()),
                    timeout: request.timeout,
                    max_response_body_bytes: request.max_response_body_bytes,
                },
                cancellation,
            ) {
                Ok(resp) => resp,
                Err(error) => {
                    if error.diagnostic.code == "PROVIDER_CANCELLED"
                        || error.diagnostic.code == "PROVIDER_TIMEOUT"
                    {
                        return Err(error);
                    }
                    last_error = Some(error);
                    continue;
                }
            };

            if response.status == 401 {
                return Err(ProviderError::new(
                    "PROVIDER_AUTH_REJECTED",
                    "response",
                    "Google One AI 访问令牌已失效 (HTTP 401)",
                    false,
                ));
            }
            if response.status == 403 {
                let (_kind, error) = classify_google_one_403(&response.body);
                return Err(error);
            }
            if response.status == 429 {
                return Err(ProviderError::new(
                    "PROVIDER_RATE_LIMIT",
                    "response",
                    "Google One AI 请求触发限流 (HTTP 429)",
                    true,
                ));
            }
            if response.status == 404 || (500..=599).contains(&response.status) {
                last_error = Some(ProviderError::new(
                    "PROVIDER_SERVER_ERROR",
                    "response",
                    format!("Google One AI 服务暂时不可用 (HTTP {})", response.status),
                    true,
                ));
                continue;
            }
            let status = response.status;
            let raw_body = bounded_http_body(response, request.max_response_body_bytes)?;
            return serde_json::from_slice(&raw_body).map_err(|_| {
                ProviderError::new(
                    "PROVIDER_INVALID_JSON",
                    "parse",
                    format!("Google One AI 响应不是有效 JSON (HTTP {status})"),
                    false,
                )
            });
        }
        Err(last_error.unwrap_or_else(|| {
            ProviderError::new(
                "PROVIDER_TRANSPORT_ERROR",
                "request",
                "Google One AI 请求失败",
                true,
            )
        }))
    }

    fn query_direct(
        request: &ProviderRequest,
        creds: &GoogleOneCredentials,
        token: &str,
        http: &dyn HttpClient,
        cancellation: &CancellationToken,
    ) -> Result<Value, ProviderError> {
        let load_body = serde_json::to_vec(&json!({
            "metadata": { "ideType": "ANTIGRAVITY" }
        }))
        .map_err(|_| invalid_payload())?;

        let load_json = Self::post_with_fallback(
            request,
            &GOOGLE_ONE_LOAD_CODE_ASSIST_URLS,
            token,
            load_body,
            creds.is_consumer_track,
            http,
            cancellation,
        )?;
        let load_info = parse_load_code_assist(&load_json);
        let project_id = load_info.project_id.or_else(|| creds.project_id.clone());

        let quota_body = match project_id.as_deref() {
            Some(project) if !project.is_empty() => {
                serde_json::to_vec(&json!({ "project": project }))
            }
            _ => serde_json::to_vec(&json!({})),
        }
        .map_err(|_| invalid_payload())?;

        let quota_json = Self::post_with_fallback(
            request,
            &GOOGLE_ONE_QUOTA_SUMMARY_URLS,
            token,
            quota_body,
            creds.is_consumer_track,
            http,
            cancellation,
        )?;
        parse_google_one_quota_summary(&quota_json, Some(load_info.tier))
    }

    fn query_via_agy_fallback(
        &self,
        request: &ProviderRequest,
        creds: &GoogleOneCredentials,
        cancellation: &CancellationToken,
    ) -> Result<Value, ProviderError> {
        cancellation.check().map_err(ProviderError::from_runtime)?;
        let help = self.cli.login_help(request.timeout)?;
        ensure_agy_supports_unified_session(&help)?;

        let raw_output = self.cli.print_usage_json(request.timeout)?;
        let parsed_json: Value = serde_json::from_str(raw_output.trim()).map_err(|_| {
            ProviderError::new(
                "PROVIDER_INVALID_JSON",
                "parse",
                "agy --print /usage 输出不是有效 JSON",
                false,
            )
        })?;
        let mut result = parse_google_one_quota_summary(&parsed_json, None)?;

        if let Some(refreshed) = self.cli.read_refreshed_active_token(creds.email.as_deref()) {
            let mut update = Map::new();
            update.insert(
                "access_token".to_owned(),
                Value::String(refreshed.access_token),
            );
            if let Some(rt) = refreshed.refresh_token {
                update.insert("refresh_token".to_owned(), Value::String(rt));
            }
            if let Some(exp) = refreshed.expiry_secs {
                update.insert("expiry".to_owned(), Value::String(exp.to_string()));
            }
            if let Some(obj) = result.as_object_mut() {
                obj.insert("credential_update".to_owned(), Value::Object(update));
            }
        }
        Ok(result)
    }
}

impl QuotaProvider for GoogleOneProvider {
    fn app(&self) -> &str {
        "google-one"
    }

    fn query(
        &self,
        request: &ProviderRequest,
        http: &dyn HttpClient,
        cancellation: &CancellationToken,
    ) -> Result<Option<Value>, ProviderError> {
        let Some(raw_credential) = request.credential.as_ref() else {
            return Err(invalid_credential());
        };
        let creds = parse_credentials(raw_credential)?;
        let now_epoch = captured_epoch(&request.captured_at);
        let token_expired = creds
            .expiry_secs
            .is_some_and(|exp| exp <= now_epoch + GOOGLE_ONE_REFRESH_SKEW_SECS);

        // 1. 快路径：有效未过期 access_token 直连控制面
        if let Some(token) = creds.access_token.as_deref() {
            if !token_expired {
                match Self::query_direct(request, &creds, token, http, cancellation) {
                    Ok(value) => return Ok(Some(value)),
                    Err(error) if error.diagnostic.code == "PROVIDER_AUTH_REJECTED" => {
                        if creds.is_active {
                            return self
                                .query_via_agy_fallback(request, &creds, cancellation)
                                .map(Some);
                        }
                        return Err(ProviderError::new(
                            "PROVIDER_AUTH_REJECTED",
                            "response",
                            "非活跃账号令牌已过期，请切换为活跃账号后刷新",
                            false,
                        ));
                    }
                    Err(error) => return Err(error),
                }
            }
        }

        // 2. 令牌缺失或已临期：仅活跃槽降级调用官方 agy 续期，后台绝不切号
        if creds.is_active {
            return self
                .query_via_agy_fallback(request, &creds, cancellation)
                .map(Some);
        }

        Err(ProviderError::new(
            "PROVIDER_AUTH_REJECTED",
            "credential",
            "非活跃账号令牌已过期，请切换为活跃账号后刷新",
            false,
        ))
    }
}
