//! App-owned credential storage. Secrets never cross the metadata IPC boundary.
//! Windows uses a protected DACL for the process token SID before secret writes.

mod ccswitch;
mod claude_local;
mod codex_device;
mod codex_local;
mod grok_bot_pkce;
mod grok_local;
mod lifecycle;
#[cfg(windows)]
mod windows_security;
pub use ccswitch::{
    database_path as ccswitch_database_path, import_credentials as ccswitch_volcengine_credentials,
};
pub use claude_local::{local_claude_status, with_local_claude, ClaudeLocalStatus};
pub use codex_device::{
    account_id_of as codex_account_id_of, exchange as codex_device_exchange,
    poll_once as codex_device_poll_once, start as codex_device_start, CodexLoginAccount,
    DeviceAuthError as CodexDeviceAuthError, DeviceAuthorization as CodexDeviceAuthorization,
    DeviceGrant as CodexDeviceGrant, PollOutcome as CodexPollOutcome,
    VERIFICATION_URL as CODEX_VERIFICATION_URL,
};
pub use codex_local::{
    discover_from_files as codex_discover_from_files, discovery_sources as codex_discovery_sources,
    metadata_payload as codex_metadata_payload,
};
pub use grok_bot_pkce::{
    cancel_session as grok_bot_login_cancel, parse_poll_response as grok_bot_parse_poll_response,
    pkce_s256_challenge as grok_bot_pkce_s256_challenge,
    poll_session_once as grok_bot_login_poll_once, start_session as grok_bot_login_start,
    GrokBotLoginAccount, GrokBotLoginError, GrokBotLoginStart, GrokBotPollOutcome,
};
pub use grok_local::{local_grok_status, with_local_grok, GrokLocalStatus};
pub use lifecycle::{collect_with_recovery, collect_with_recovery_using, CodexRefreshError};

use collector_bridge::ALLOWED_CREDENTIAL_FIELDS;
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::Write,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        Mutex, OnceLock,
    },
};

pub type CredentialPayloads = BTreeMap<String, Value>;
static STORE_LOCK: Mutex<()> = Mutex::new(());
const MAX_CREDENTIAL_BYTES: u64 = 4 * 1024 * 1024;

/// 已验证凭据的进程内快照 (C262): 采集每轮、看板面板构造与写前 DeepSeek 变更对比
/// 都走 `load_credentials`; 文件只由本进程的 STORE_LOCK 写路径改写, 读路径无需每拍
/// 重读 + 全量校验。成功落盘后立即发布新快照。
static CREDENTIALS_CACHE: Mutex<Option<(PathBuf, CredentialPayloads)>> = Mutex::new(None);
/// 缓存发布代数: 面板缓存以它作失效键, 避免仅凭时间窗口漏掉凭据增删。
static CREDENTIALS_REVISION: AtomicU64 = AtomicU64::new(0);

/// 当前进程内已发布凭据快照的代数 (单调递增)。
pub fn credential_revision() -> u64 {
    CREDENTIALS_REVISION.load(Ordering::Relaxed)
}

pub fn app_data_root(home: &Path) -> PathBuf {
    app_data_root_with(home, std::env::var_os("APPDATA").as_deref())
}
pub fn app_data_root_with(home: &Path, app_data: Option<&std::ffi::OsStr>) -> PathBuf {
    #[cfg(windows)]
    {
        if let Some(value) = app_data.filter(|value| !value.to_string_lossy().trim().is_empty()) {
            return value
                .to_str()
                .map(|s| PathBuf::from(s.trim()))
                .unwrap_or_else(|| PathBuf::from(value))
                .join("Bruce");
        }
        home.join("AppData").join("Roaming").join("Bruce")
    }
    #[cfg(not(windows))]
    {
        let _ = app_data;
        home.join("Library/Application Support/Bruce-Windows-Dev")
    }
}
fn credentials_path(root: &Path) -> PathBuf {
    root.join("credentials.json")
}
fn is_allowed_field(key: &str) -> bool {
    ALLOWED_CREDENTIAL_FIELDS.contains(&key)
}
fn valid_id(id: &str) -> bool {
    !id.trim().is_empty() && id.len() <= 256 && !id.chars().any(char::is_control)
}
fn nonempty_string(value: Option<&Value>) -> bool {
    value
        .and_then(Value::as_str)
        .is_some_and(|s| !s.trim().is_empty() && s.len() <= 32_768)
}
/// Validate the collector account-map contract, including required provider keys.
/// Error messages never interpolate credential values or arbitrary input keys.
pub fn validate_credential_payload(field: &str, payload: &Value) -> Result<(), String> {
    if !is_allowed_field(field) {
        return Err("未知凭证字段".to_owned());
    }
    let object = payload.as_object().ok_or("凭证必须是 JSON 对象")?;
    if object.len() > 64 {
        return Err("凭证账号数量超过上限".to_owned());
    }
    if matches!(field, "providerMeta" | "claudeOAuth" | "grokOAuth") {
        return Ok(());
    }
    for (id, account) in object {
        if !valid_id(id) {
            return Err("凭证账号 ID 无效".to_owned());
        }
        let account = account.as_object().ok_or("凭证账号必须是 JSON 对象")?;
        let (allowed, required): (&[&str], &[&str]) = match field {
            "kimiQuotaAccounts"
            | "deepseekQuotaAccounts"
            | "jevQuotaAccounts"
            | "clineQuotaAccounts"
            | "stepfunQuotaAccounts" => (&["display_name", "api_key"], &["api_key"]),
            "zhipuQuotaAccounts" => (
                &["display_name", "api_key", "base_url"],
                &["api_key", "base_url"],
            ),
            "volcengineQuotaAccounts" => (
                &["display_name", "accessKeyId", "secretAccessKey"],
                &["accessKeyId", "secretAccessKey"],
            ),
            "codexQuotaAccounts" => (
                &[
                    "display_name",
                    "email",
                    "access_token",
                    "refresh_token",
                    "id_token",
                    "expiry",
                    "authorization_state",
                ],
                &["display_name"],
            ),
            "claudeQuotaAccounts" | "grokQuotaAccounts" | "opencodeGoQuotaAccounts" => {
                (&["display_name", "oauth"], &[])
            }
            // T40: Grok Bot 独立 PKCE OAuth 多账号凭证 (expiry 统一以字符串 epoch 秒落盘).
            "grokBotQuotaAccounts" => (
                &["display_name", "access_token", "refresh_token", "expiry"],
                &["access_token"],
            ),
            _ => return Err("凭证字段不受支持".to_owned()),
        };
        if field == "grokBotQuotaAccounts"
            && account.contains_key("account")
            && !account.contains_key("access_token")
        {
            return Err("Grok Bot 已升级为在线 OAuth 登录，请重新登录".to_owned());
        }
        if account.keys().any(|key| !allowed.contains(&key.as_str()))
            || required
                .iter()
                .any(|key| !nonempty_string(account.get(*key)))
            || account.get("display_name").is_some_and(|value| {
                !nonempty_string(Some(value)) || value.as_str().is_some_and(|s| s.len() > 256)
            })
        {
            return Err("凭证账号字段无效或缺少必填值".to_owned());
        }
        // T40: access_token 必须是合法 JWT 且账号键由 JWT sub 派生 (与 Collector / mac 同口径).
        if field == "grokBotQuotaAccounts" {
            let token = account
                .get("access_token")
                .and_then(Value::as_str)
                .unwrap_or_default();
            let claims = collector_provider::parse_grok_bot_jwt(token)
                .ok_or_else(|| "Grok Bot access_token 不是合法 JWT".to_owned())?;
            if collector_provider::grok_bot_account_key(&claims.sub) != *id {
                return Err("Grok Bot 账号键与令牌主体不匹配".to_owned());
            }
            if let Some(refresh) = account.get("refresh_token").and_then(Value::as_str) {
                if refresh.trim().is_empty()
                    || refresh
                        .chars()
                        .any(|ch| ch.is_whitespace() || ch.is_control() || ch == ';')
                {
                    return Err("Grok Bot refresh_token 格式无效".to_owned());
                }
            }
            if let Some(expiry) = account.get("expiry").and_then(Value::as_str) {
                if expiry.trim().parse::<i64>().is_err() {
                    return Err("Grok Bot expiry 必须为 epoch 秒字符串".to_owned());
                }
            }
        }
        // C084: 只读发现写入的是 metadata-only 记录 (authorization_state = reauthRequired,
        // 无令牌), 故 access_token 必填放宽为「非元数据记录才必填」; 可出站的账号形状
        // 仍然完整, 采集端另有 reauthRequired 过滤 (collector.rs)。
        if field == "codexQuotaAccounts"
            && account.get("authorization_state").and_then(Value::as_str) != Some("reauthRequired")
            && !nonempty_string(account.get("access_token"))
        {
            return Err("Codex 账号缺少 access_token".to_owned());
        }
        if matches!(
            field,
            "claudeQuotaAccounts" | "grokQuotaAccounts" | "opencodeGoQuotaAccounts"
        ) {
            let oauth = account.get("oauth").ok_or("OAuth 凭证必须是 JSON 对象")?;
            validate_oauth_shape(field, oauth)?;
        }
        for key in ["refresh_token", "id_token", "expiry", "authorization_state"] {
            if account.get(key).is_some_and(|value| !value.is_string()) {
                return Err("令牌字段必须为字符串".to_owned());
            }
        }
        validate_credential_format(field, account)?;
    }
    Ok(())
}
/// Provider 专属格式校验 (C092 / 设计规则 27)。
///
/// 逐条对应 mac `ProviderConnectionVerifier` 的本地结构校验: Kimi / Jev 非空且无空白;
/// 火山 AK/SK 非空、无空白且长度 ≥8; Z.ai 非空、无空白且含 `.`, base URL 主机为
/// bigmodel.cn / api.z.ai; StepFun API Key 非空且无空白; Cline 非空、无空白且长度 ≥16。
/// 只拦「形状明显不合规」的密钥; StepFun 另做真实在线校验 (见 `StepFunProbe`)。
fn validate_credential_format(
    field: &str,
    account: &serde_json::Map<String, Value>,
) -> Result<(), String> {
    let text = |key: &str| account.get(key).and_then(Value::as_str).unwrap_or("");
    for key in ["api_key", "accessKeyId", "secretAccessKey"] {
        if text(key).chars().any(char::is_whitespace) {
            return Err(format!("{key} 含空白字符, 格式不合理"));
        }
    }
    match field {
        "volcengineQuotaAccounts" => {
            for key in ["accessKeyId", "secretAccessKey"] {
                if text(key).chars().count() < 8 {
                    return Err(format!("{key} 长度不足 8 位, 格式不合理"));
                }
            }
        }
        "clineQuotaAccounts" if text("api_key").chars().count() < 16 => {
            return Err("api_key 长度不足 16 位, 格式不合理".to_owned());
        }
        "zhipuQuotaAccounts" if !text("api_key").contains('.') => {
            return Err("API key 格式不合理 (应为 id.secret 形式)".to_owned());
        }
        "zhipuQuotaAccounts" if !zhipu_host_allowed(text("base_url")) => {
            return Err("Base URL 必须是 Z.ai 个人版站点".to_owned());
        }
        "stepfunQuotaAccounts" if text("api_key").trim().is_empty() => {
            return Err("API Key 为空".to_owned());
        }
        "kimiQuotaAccounts" | "jevQuotaAccounts" if text("api_key").trim().is_empty() => {
            return Err("API key 为空".to_owned());
        }
        _ => {}
    }
    Ok(())
}
/// Z.ai 个人版站点主机白名单 (对齐 mac: host 含 bigmodel.cn 或 api.z.ai)。
fn zhipu_host_allowed(base_url: &str) -> bool {
    // C252: 必须是 https，且主机精确等于白名单域或为其子域 —— `.contains()` 会被
    // `bigmodel.cn.attacker.com` / `https://evil.com/?bigmodel.cn` 绕过。
    let Some(host) = https_host(base_url) else {
        return false;
    };
    host_matches_domain(&host, "bigmodel.cn") || host_matches_domain(&host, "api.z.ai")
}
/// 取 https URL 主机 (小写, 去端口与用户信息); 非 https 或无法解析时返回 None。
fn https_host(url: &str) -> Option<String> {
    let lower = url.trim().to_ascii_lowercase();
    let rest = lower.strip_prefix("https://")?;
    let authority = rest.split(['/', '?', '#']).next()?;
    let host = authority.rsplit('@').next()?.split(':').next()?;
    let host = host.trim_end_matches('.');
    (!host.is_empty()).then(|| host.to_owned())
}
/// 主机精确等于 `domain` 或为其子域 (`*.domain`)，不接受子串匹配。
fn host_matches_domain(host: &str, domain: &str) -> bool {
    host == domain || host.ends_with(&format!(".{domain}"))
}
/// OAuth 形状契约 (C081 / 设计规则 21)。
///
/// 三家 OAuth Provider 的 `oauth` 必须是采集端解析器认得的原生形状 —— 形状不对时
/// 采集端既不报错也查不出额度 (静默失效), 故在写入前拦下。逐条对应
/// `collector-provider` 的 `claude_token` / `parse_claude_oauth_credentials`、
/// `grok_token`、`opencode_credential`。
fn validate_oauth_shape(field: &str, oauth: &Value) -> Result<(), String> {
    let object = oauth.as_object().ok_or("OAuth 凭证必须是 JSON 对象")?;
    match field {
        "claudeQuotaAccounts" => claude_oauth_ready(object),
        "grokQuotaAccounts" => grok_oauth_ready(object),
        "opencodeGoQuotaAccounts" => opencode_go_oauth_ready(object),
        _ => Ok(()),
    }
}
fn claude_oauth_ready(object: &serde_json::Map<String, Value>) -> Result<(), String> {
    let entry = object
        .get("claudeAiOauth")
        .or_else(|| object.get("claude.ai_oauth"))
        .and_then(Value::as_object)
        .ok_or("Claude 凭证需 claudeAiOauth 包装")?;
    nonempty_string(entry.get("accessToken"))
        .then_some(())
        .ok_or_else(|| "Claude 凭证缺少 accessToken".to_owned())
}
fn grok_oauth_ready(object: &serde_json::Map<String, Value>) -> Result<(), String> {
    grok_oauth_has_token(object)
        .then_some(())
        .ok_or_else(|| "Grok 凭证需 key 或 https://auth.x.ai:: 作用域条目".to_owned())
}
fn opencode_go_oauth_ready(object: &serde_json::Map<String, Value>) -> Result<(), String> {
    // C204: apiKey 必填 (workspaceId 为可选高级字段); 旧 {auth, workspaceId} Cookie
    // 形状直接拒绝, 文案直指「重新粘贴」改用 Console API Key。
    nonempty_string(object.get("apiKey"))
        .then_some(())
        .ok_or_else(|| {
            "OpenCode GO 凭证缺少 apiKey, 请改用 Console API Key (oc_sk_...) 重新粘贴".to_owned()
        })
}
/// 对齐 `collector-provider::grok_token`: 顶层 `key`, 或作用域条目
/// (`https://auth.x.ai::*` / `*/sign-in`) 内的 `key`。
fn grok_oauth_has_token(object: &serde_json::Map<String, Value>) -> bool {
    if nonempty_string(object.get("key")) {
        return true;
    }
    object.iter().any(|(scope, value)| {
        let Some(entry) = value.as_object() else {
            return false;
        };
        let scoped = scope.starts_with("https://auth.x.ai::")
            || scope == "https://accounts.x.ai/sign-in"
            || scope.contains("/sign-in");
        scoped && nonempty_string(entry.get("key"))
    })
}
/// 逐账号容错 (C081): 单个账号形状不合法时只丢弃该账号, 不牵连同字段的其它可用记录;
/// 全部账号都不合法时该字段整体消失 (fail-closed)。磁盘文件不被改写。
fn retain_valid_accounts(field: &str, value: &Value) -> Option<Value> {
    let accounts = value.as_object()?;
    let kept: serde_json::Map<String, Value> = accounts
        .iter()
        .filter(|(id, account)| {
            valid_id(id)
                && validate_credential_payload(field, &json!({ id.as_str(): (*account).clone() }))
                    .is_ok()
        })
        .map(|(id, account)| (id.clone(), account.clone()))
        .collect();
    (!kept.is_empty()).then_some(Value::Object(kept))
}
pub fn merge_credentials(
    existing: &CredentialPayloads,
    patch: &BTreeMap<String, Option<Value>>,
) -> Result<CredentialPayloads, String> {
    let mut merged = existing.clone();
    for (key, value) in patch {
        if !is_allowed_field(key) {
            return Err("未知凭证字段".to_owned());
        }
        match value {
            Some(value) => {
                validate_credential_payload(key, value)?;
                merged.insert(key.clone(), value.clone());
            }
            None => {
                merged.remove(key);
            }
        }
    }
    Ok(merged)
}
/// 原始读取: 只做字段白名单, **不做**形状过滤 (C092)。
///
/// 变更路径 (保存 / 移除) 与元数据上报必须看到文件真实内容 —— 否则任何一次写入都会
/// 顺手抹掉形状不合规的账号, 用户既看不到原因也无从处置; 采集消费路径走
/// `load_credentials` 的 fail-closed 过滤, 不把坏形状送进采集。
pub fn read_raw_credentials(root: &Path) -> CredentialPayloads {
    let path = credentials_path(root);
    if reject_link(&path).is_err() {
        return CredentialPayloads::new();
    }
    if !fs::metadata(&path).is_ok_and(|m| m.is_file() && m.len() <= MAX_CREDENTIAL_BYTES) {
        return CredentialPayloads::new();
    }
    let Ok(raw) = fs::read(&path) else {
        return CredentialPayloads::new();
    };
    // C252: Windows 密文先解包；旧明文文件无前缀，保持兼容读取 (下次写入自动迁移)。
    let Some(raw) = decode_store_bytes(&raw) else {
        return CredentialPayloads::new();
    };
    let Ok(Value::Object(map)) = serde_json::from_slice::<Value>(&raw) else {
        return CredentialPayloads::new();
    };
    map.into_iter()
        .filter(|(key, _)| is_allowed_field(key.as_str()))
        .collect()
}

/// Windows 凭据文件的 DPAPI 密文前缀 (C252)；旧明文文件没有前缀。
#[cfg(windows)]
const DPAPI_MAGIC: &[u8] = b"BRUCE-DPAPI-V1\n";

fn encode_store_bytes(body: &[u8]) -> Result<Vec<u8>, String> {
    #[cfg(windows)]
    {
        let cipher = windows_security::protect(body)?;
        let mut encoded = Vec::with_capacity(DPAPI_MAGIC.len() + cipher.len());
        encoded.extend_from_slice(DPAPI_MAGIC);
        encoded.extend_from_slice(&cipher);
        Ok(encoded)
    }
    #[cfg(not(windows))]
    {
        Ok(body.to_vec())
    }
}

/// 解包存储内容; Windows 上密文损坏/跨用户时返回 None (fail-closed)，明文则原样返回。
fn decode_store_bytes(raw: &[u8]) -> Option<Vec<u8>> {
    #[cfg(windows)]
    {
        if let Some(cipher) = raw.strip_prefix(DPAPI_MAGIC) {
            return windows_security::unprotect(cipher).ok();
        }
    }
    Some(raw.to_vec())
}
/// 解码后的凭据文件字节 (诊断/测试用): Windows 上先做 DPAPI 解密再返回明文 JSON。
pub fn read_credential_store_bytes(root: &Path) -> Option<Vec<u8>> {
    let raw = fs::read(credentials_path(root)).ok()?;
    decode_store_bytes(&raw)
}

/// 采集 / 展示消费路径: 逐字段与逐账号 fail-closed 过滤 (规则 21)。
pub fn load_credentials(root: &Path) -> CredentialPayloads {
    {
        let cache = CREDENTIALS_CACHE
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        if let Some((cached_root, payloads)) = cache.as_ref() {
            if cached_root == root {
                return payloads.clone();
            }
        }
    }
    let payloads = validated_payloads(read_raw_credentials(root));
    store_credentials_cache(root, &payloads);
    payloads
}

fn validated_payloads(payloads: CredentialPayloads) -> CredentialPayloads {
    payloads
        .into_iter()
        .filter_map(|(key, value)| {
            if validate_credential_payload(&key, &value).is_ok() {
                return Some((key, value));
            }
            retain_valid_accounts(&key, &value).map(|value| (key, value))
        })
        .collect()
}

fn store_credentials_cache(root: &Path, payloads: &CredentialPayloads) {
    let mut cache = CREDENTIALS_CACHE
        .lock()
        .unwrap_or_else(|error| error.into_inner());
    *cache = Some((root.to_path_buf(), validated_payloads(payloads.clone())));
    CREDENTIALS_REVISION.fetch_add(1, Ordering::Relaxed);
}
pub fn save_credentials(root: &Path, payloads: &CredentialPayloads) -> Result<(), String> {
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    save_unlocked(root, payloads)
}

/// 旧版明文 credentials.json 原地迁移为 DPAPI 密文 (C252)，启动时调用一次。
///
/// 仅 Windows 有实际动作；文件缺失 / 已是密文 / 无法解析时返回 false，不阻断启动。
/// 迁移保留白名单字段（与其他写入路径同口径），畸形账号原样保留在明文 JSON 内一起加密。
pub fn migrate_plaintext_credentials(root: &Path) -> Result<bool, String> {
    #[cfg(not(windows))]
    {
        let _ = root;
        Ok(false)
    }
    #[cfg(windows)]
    {
        migrate_plaintext_credentials_windows(root)
    }
}

#[cfg(windows)]
fn migrate_plaintext_credentials_windows(root: &Path) -> Result<bool, String> {
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    let path = credentials_path(root);
    let Ok(raw) = fs::read(&path) else {
        return Ok(false);
    };
    if raw.starts_with(DPAPI_MAGIC) {
        return Ok(false);
    }
    let Ok(Value::Object(map)) = serde_json::from_slice::<Value>(&raw) else {
        return Ok(false);
    };
    let payloads: CredentialPayloads = map
        .into_iter()
        .filter(|(key, _)| is_allowed_field(key.as_str()))
        .collect();
    write_payloads_unchecked(root, &payloads)?;
    Ok(true)
}
/// UI mutation and token write-back read the latest file inside the same lock.
/// 读原始内容 (C092): 写入不得顺手抹掉形状不合规的账号, 它们只由「移除服务」显式删除。
pub fn save_credentials_patch(
    root: &Path,
    patch: &BTreeMap<String, Option<Value>>,
) -> Result<(), String> {
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    let merged = merge_credentials(&read_raw_credentials(root), patch)?;
    // C252: 只校验本次修改的字段；历史畸形账号原样保留，不得阻断无关 Provider 写入。
    write_payloads_unchecked(root, &merged)
}
/// Provider 在显示名里的固定前缀 (与 mac `SubscriptionProviderID.displayName` 对齐).
fn provider_display_prefix(field: &str) -> &'static str {
    match field {
        "kimiQuotaAccounts" => "Kimi",
        "deepseekQuotaAccounts" => "DeepSeek",
        "volcengineQuotaAccounts" => "火山引擎",
        "zhipuQuotaAccounts" => "Z.ai",
        "codexQuotaAccounts" => "Codex",
        "claudeQuotaAccounts" => "Claude",
        "grokQuotaAccounts" => "Grok",
        "opencodeGoQuotaAccounts" => "OpenCode GO",
        "stepfunQuotaAccounts" => "StepFun",
        "jevQuotaAccounts" => "Jev",
        "clineQuotaAccounts" => "Cline",
        "grokBotQuotaAccounts" => "Grok Bot",
        _ => "Account",
    }
}

/// 新建账号的默认显示名: «<Provider> · 账号 N», N 为同 Provider 内最小未占用序号 (T18).
fn default_display_name(field: &str, accounts: &serde_json::Map<String, Value>) -> String {
    let prefix = provider_display_prefix(field);
    let mut number = 1;
    loop {
        let candidate = format!("{prefix} · 账号 {number}");
        let used = accounts.values().any(|account| {
            account
                .get("display_name")
                .and_then(Value::as_str)
                .is_some_and(|name| name.trim().eq_ignore_ascii_case(&candidate))
        });
        if !used {
            return candidate;
        }
        number += 1;
    }
}

pub fn save_credential_account(
    root: &Path,
    field: &str,
    account_id: &str,
    payload: &Value,
) -> Result<(), String> {
    if !field.ends_with("QuotaAccounts") || !is_allowed_field(field) || !valid_id(account_id) {
        return Err("凭证账号目标无效".to_owned());
    }
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    let mut latest = read_raw_credentials(root);
    if field == "stepfunQuotaAccounts" {
        // C278: 保存新 API Key 时顺带清理旧网页登录令牌账号, 不触碰其他 Provider.
        purge_legacy_stepfun_in(&mut latest);
    }
    upsert_account(&mut latest, field, account_id, payload)?;
    // C252: 目标账号已单独校验；其余字段（含历史畸形账号）只读保留，不做全量重校验。
    write_payloads_unchecked(root, &latest)
}

/// C278: 清理旧 StepFun 网页登录令牌账号 (缺少非空 `api_key` 的记录), 不触碰其他 Provider.
fn purge_legacy_stepfun_in(latest: &mut CredentialPayloads) -> usize {
    let (removed, empty) = {
        let Some(accounts) = latest
            .get_mut("stepfunQuotaAccounts")
            .and_then(Value::as_object_mut)
        else {
            return 0;
        };
        let legacy: Vec<String> = accounts
            .iter()
            .filter(|(_, account)| {
                !account
                    .get("api_key")
                    .and_then(Value::as_str)
                    .is_some_and(|value| !value.trim().is_empty())
            })
            .map(|(id, _)| id.clone())
            .collect();
        for id in &legacy {
            accounts.remove(id);
        }
        (legacy.len(), accounts.is_empty())
    };
    if empty {
        latest.remove("stepfunQuotaAccounts");
    }
    removed
}

/// C278: 自动删除旧 StepFun 网页登录令牌记录 (启动/设置加载/保存/验证时调用).
pub fn purge_legacy_stepfun_accounts(root: &Path) -> Result<usize, String> {
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    if !credentials_path(root).exists() {
        return Ok(0);
    }
    let mut latest = read_raw_credentials(root);
    let removed = purge_legacy_stepfun_in(&mut latest);
    if removed > 0 {
        write_payloads_unchecked(root, &latest)?;
    }
    Ok(removed)
}

/// 在原始凭据集合中插入/替换单个账号 (T18 语义): 保留既有 display_name，新账号
/// 生成默认名，只校验目标账号本身。调用方已持有 `STORE_LOCK`。
fn upsert_account(
    latest: &mut CredentialPayloads,
    field: &str,
    account_id: &str,
    payload: &Value,
) -> Result<(), String> {
    let mut payload = payload
        .as_object()
        .cloned()
        .ok_or("凭证账号必须是 JSON 对象")?;
    let existing_name = latest
        .get(field)
        .and_then(Value::as_object)
        .and_then(|accounts| accounts.get(account_id))
        .and_then(|account| account.get("display_name"))
        .and_then(Value::as_str)
        .map(str::to_owned);
    if let Some(existing_name) = existing_name.filter(|name| !name.trim().is_empty()) {
        // T18: 已存在账号保留现有 display_name —— 重新保存/令牌轮换不得覆盖
        // 用户自定义名称.
        payload.insert("display_name".to_owned(), json!(existing_name));
    } else {
        // 新建账号: 调用方给的名称若缺省或仍是原始 accountId, 统一用默认名.
        let explicit = payload
            .get("display_name")
            .and_then(Value::as_str)
            .is_some_and(|name| {
                let trimmed = name.trim();
                !trimmed.is_empty() && trimmed != account_id
            });
        if !explicit {
            let accounts = latest
                .get(field)
                .and_then(Value::as_object)
                .cloned()
                .unwrap_or_default();
            payload.insert(
                "display_name".to_owned(),
                json!(default_display_name(field, &accounts)),
            );
        }
    }
    payload
        .entry("display_name")
        .or_insert_with(|| json!(account_id));
    validate_credential_payload(field, &json!({account_id: payload}))?;
    latest
        .entry(field.to_owned())
        .or_insert_with(|| json!({}))
        .as_object_mut()
        .ok_or("凭证账号映射损坏")?
        .insert(account_id.to_owned(), json!(payload));
    Ok(())
}
/// 重命名账号 (T18): 只改目标账号的 `display_name`, 不动 token / site / 其他字段。
///
/// 走 `read_raw_credentials` 而非 `load_credentials`, 避免顺带丢弃形状不合规的
/// 其他账号 (C092); 同 Provider 内不允许重名。
pub fn rename_credential_account(
    root: &Path,
    field: &str,
    account_id: &str,
    display_name: &str,
) -> Result<(), String> {
    if !field.ends_with("QuotaAccounts") || !is_allowed_field(field) || !valid_id(account_id) {
        return Err("凭证账号目标无效".to_owned());
    }
    let trimmed = display_name.trim();
    if trimmed.is_empty() {
        return Err("账号名称不能为空".to_owned());
    }
    if trimmed.chars().count() > 32 || trimmed.len() > 256 {
        return Err("账号名称过长".to_owned());
    }
    if trimmed.chars().any(char::is_control) {
        return Err("账号名称不能包含换行或控制字符".to_owned());
    }
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    let mut latest = read_raw_credentials(root);
    let accounts = latest
        .get_mut(field)
        .and_then(Value::as_object_mut)
        .ok_or("凭证账号映射不存在")?;
    let duplicate = accounts.iter().any(|(id, account)| {
        id != account_id
            && account
                .get("display_name")
                .and_then(Value::as_str)
                .is_some_and(|name| name.trim().to_lowercase() == trimmed.to_lowercase())
    });
    if duplicate {
        return Err("该名称已被同 Provider 的其他账号使用".to_owned());
    }
    let account = accounts
        .get_mut(account_id)
        .and_then(Value::as_object_mut)
        .ok_or("凭证账号不存在")?;
    account.insert("display_name".to_owned(), json!(trimmed));
    write_payloads_unchecked(root, &latest)
}
pub fn remove_credential_account(root: &Path, field: &str, account_id: &str) -> Result<(), String> {
    if !field.ends_with("QuotaAccounts") || !is_allowed_field(field) || !valid_id(account_id) {
        return Err("凭证账号目标无效".to_owned());
    }
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    // C252: 读原始内容 —— 过滤后的加载会顺手抹掉其他 Provider 的历史畸形账号。
    let mut latest = read_raw_credentials(root);
    if let Some(accounts) = latest.get_mut(field).and_then(Value::as_object_mut) {
        accounts.remove(account_id);
        if accounts.is_empty() {
            latest.remove(field);
        }
    }
    write_payloads_unchecked(root, &latest)
}
/// 移除服务 (C089 / 设计规则 25): 同一把锁内一次性删除该 Provider 的全部凭据 ——
/// 账号映射整字段 (含读取侧已丢弃、界面不可见的不合规账号) 与 Claude / Grok 的遗留
/// 整体 OAuth 字段。单次原子写 (临时文件 + rename): 要么全部删除、要么一个都不删,
/// 不产生「删了一半」的半删状态。凭据文件不存在时无需写入。
pub fn remove_provider_credentials(root: &Path, provider: &str) -> Result<(), String> {
    let field = crate::collector::quota_credential_field(provider).ok_or("未知服务")?;
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    if !credentials_path(root).exists() {
        return Ok(());
    }
    // 读原始内容 (C092): 形状不合规的账号在读取侧已被丢弃、界面上不可见, 但移除必须
    // 把它们一并带走, 否则残留凭据会在重新添加后复活。
    let mut latest = read_raw_credentials(root);
    latest.remove(field);
    match provider {
        "claude" => latest.remove("claudeOAuth"),
        "grok" => latest.remove("grokOAuth"),
        _ => None,
    };
    write_payloads_unchecked(root, &latest)
}
/// 单条账号是否为「完整可用凭据记录」(C084 / 设计规则 23)。
///
/// 只读发现写入的 metadata-only 记录 (`authorization_state = reauthRequired`) 会在 UI 中
/// 呈现, 但**不计入「已配置」** —— 它们没有可出站的令牌 (采集端同样跳过, 见 collector.rs)。
/// codex 另要求非空 `access_token`, 与 `lifecycle` 的 `connected` 判定同口径。
fn account_is_usable(field: &str, account: &Value) -> bool {
    if account.get("authorization_state").and_then(Value::as_str) == Some("reauthRequired") {
        return false;
    }
    if field == "codexQuotaAccounts" {
        return nonempty_string(account.get("access_token"));
    }
    true
}
/// Only these explicit metadata fields are allowed over IPC.
pub fn credential_accounts(root: &Path) -> Vec<Value> {
    let mut result = Vec::new();
    for (field, payload) in load_credentials(root) {
        if !field.ends_with("QuotaAccounts") {
            continue;
        }
        if let Some(accounts) = payload.as_object() {
            for (id, value) in accounts {
                result.push(json!({"field":field,"accountId":id,"displayName":value.get("display_name").and_then(Value::as_str).unwrap_or(id),"authorizationState":value.get("authorization_state").and_then(Value::as_str),"usable":account_is_usable(&field,value)}));
            }
        }
    }
    result
}
/// 只读发现本机 Codex 账号 (C084 / 设计规则 23)。
///
/// 读取 `%USERPROFILE%\.codex\auth.json` 与 `%USERPROFILE%\.cc-switch\codex_oauth_auth.json`,
/// 以 metadata-only 记录 (`authorization_state = reauthRequired`) 写入 `codexQuotaAccounts`。
/// 已存在的账号一律不覆盖 —— 用户自己登录出来的完整记录优先。返回新增条数。
/// 外部文件只读, 绝不回写; 读取或解析失败按 fail-closed 报错, 不产生半成品记录。
pub fn import_codex_discovered(root: &Path, home: &Path) -> Result<usize, String> {
    let discovered = codex_local::discover_from_files(home)?;
    if discovered.is_empty() {
        return Ok(0);
    }
    let _guard = STORE_LOCK.lock().map_err(|_| "凭证存储事务不可用")?;
    let mut latest = read_raw_credentials(root);
    let accounts = latest
        .entry("codexQuotaAccounts".to_owned())
        .or_insert_with(|| json!({}))
        .as_object_mut()
        .ok_or("凭证账号映射损坏")?;
    let mut added = 0usize;
    for account in &discovered {
        if accounts.contains_key(&account.account_id) {
            continue;
        }
        let mut payload = codex_local::metadata_payload(account);
        let placeholder = payload
            .get("display_name")
            .and_then(Value::as_str)
            .is_none_or(|name| name == account.account_id);
        if placeholder {
            // T18: 无邮箱的发现账号使用 «Codex · 账号 N» 默认名.
            payload["display_name"] = json!(default_display_name("codexQuotaAccounts", &*accounts));
        }
        accounts.insert(account.account_id.clone(), payload);
        added += 1;
    }
    if added == 0 {
        return Ok(0);
    }
    // C252: 只写本次新增的元数据记录；其他 Provider 的历史畸形账号原样保留。
    write_payloads_unchecked(root, &latest)?;
    Ok(added)
}
/// 被读取侧丢弃的账号 (C092): 只回**字段 / 账号 ID / 原因文案**, 不含任何凭据值。
///
/// 这些账号按规则 21 不计入「已配置」、也不进账号清单 (保持 fail-closed), 但必须让用户
/// 看到原因 —— 格式校验收紧后, 旧账号只会静默变成「未配置」, 用户既不知为何、也不知该
/// 删除哪一条 (处置入口是「移除服务」, 它会连这些隐藏账号一并带走, 见规则 25)。
pub fn credential_rejections(root: &Path) -> Vec<Value> {
    let mut result = Vec::new();
    for (field, payload) in read_raw_credentials(root) {
        if !field.ends_with("QuotaAccounts") {
            continue;
        }
        let Some(accounts) = payload.as_object() else {
            continue;
        };
        for (id, value) in accounts {
            if let Err(reason) =
                validate_credential_payload(&field, &json!({id.as_str(): value.clone()}))
            {
                result.push(json!({"field":field,"accountId":id,"reason":reason}));
            }
        }
    }
    result
}
/// 读取本机 Claude 登录态并保存为 `claude-cli` 账号 (C075 设置页「读取本机登录态」)。
/// 仅只读外部文件; 无可用登录态时返回 `NotFound` 且不写入任何凭证。
pub fn follow_local_claude(root: &Path, home: &Path) -> Result<ClaudeLocalStatus, String> {
    let now_ms = chrono::Utc::now().timestamp_millis();
    let Some(oauth) = claude_local::read_local_claude_oauth(home) else {
        return Ok(ClaudeLocalStatus::NotFound);
    };
    save_credential_account(
        root,
        "claudeQuotaAccounts",
        "claude-cli",
        &claude_local::claude_cli_account(&oauth),
    )?;
    Ok(claude_local::status_of(&oauth, now_ms))
}

/// 读取本机 Grok 登录态并保存为 `grok-cli` 账号 (C085, 对齐 mac 的「从本机导入」)。
/// 仅只读外部文件; 无可用登录态时返回 `NotFound` 且不写入任何凭证。
pub fn follow_local_grok(root: &Path, home: &Path) -> Result<GrokLocalStatus, String> {
    let now_ms = chrono::Utc::now().timestamp_millis();
    let Some(oauth) = grok_local::read_local_grok_oauth(home) else {
        return Ok(GrokLocalStatus::NotFound);
    };
    save_credential_account(
        root,
        "grokQuotaAccounts",
        "grok-cli",
        &grok_local::grok_cli_account(&oauth),
    )?;
    Ok(grok_local::status_of(&oauth, now_ms))
}

/// 订阅 Provider 的验证结果 (C082)。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SubscriptionVerification {
    /// none | ok | failed | needsRelogin。
    pub status: &'static str,
    /// 失败原因 (仅 status=failed; 不回显凭据值)。
    pub reason: Option<String>,
}

impl SubscriptionVerification {
    fn none() -> Self {
        Self {
            status: "none",
            reason: None,
        }
    }
    fn failed(reason: impl Into<String>) -> Self {
        Self {
            status: "failed",
            reason: Some(reason.into()),
        }
    }
}

/// DeepSeek 真实试查边界 (可注入, 使验证逻辑的测试不触网)。
pub trait DeepSeekProbe: Send + Sync {
    fn verify(&self, api_key: &str) -> SubscriptionVerification;
}

/// C278: StepFun 官方套餐用量在线校验边界 (可注入).
pub trait StepFunProbe: Send + Sync {
    fn verify_stepfun(&self, api_key: &str) -> SubscriptionVerification;
}

/// 默认实现: GET `https://api.stepfun.com/step_plan/v1/usage` (Bearer 个人 API Key).
/// 200 且结构可解析 (schema_version=1 + quota.credit_buckets 数组) → ok;
/// 401/403 → 凭据无效或未订阅; 其余状态码/网络错误/坏结构 fail-closed.
pub struct HttpStepFunProbe;

impl StepFunProbe for HttpStepFunProbe {
    fn verify_stepfun(&self, api_key: &str) -> SubscriptionVerification {
        let agent = ureq::AgentBuilder::new()
            .timeout(std::time::Duration::from_secs(8))
            .redirects(0)
            .build();
        match agent
            .get("https://api.stepfun.com/step_plan/v1/usage")
            .set("Authorization", &format!("Bearer {api_key}"))
            .set("Accept", "application/json")
            .call()
        {
            Ok(response) => {
                let Ok(body) = response.into_string() else {
                    return SubscriptionVerification::failed("服务响应格式无效");
                };
                let Ok(Value::Object(object)) = serde_json::from_str::<Value>(&body) else {
                    return SubscriptionVerification::failed("服务响应格式无效");
                };
                let schema_ok = object.get("schema_version").and_then(Value::as_i64) == Some(1);
                let buckets_ok = object
                    .get("quota")
                    .and_then(Value::as_object)
                    .and_then(|quota| quota.get("credit_buckets"))
                    .is_some_and(Value::is_array);
                if schema_ok && buckets_ok {
                    SubscriptionVerification {
                        status: "ok",
                        reason: None,
                    }
                } else {
                    SubscriptionVerification::failed("服务响应格式无效")
                }
            }
            Err(ureq::Error::Status(401 | 403, _)) => {
                SubscriptionVerification::failed("API Key 无效或未订阅 Step Plan")
            }
            Err(ureq::Error::Status(code, _)) => {
                SubscriptionVerification::failed(format!("服务返回 HTTP {code}"))
            }
            Err(_) => SubscriptionVerification::failed("网络不可达"),
        }
    }
}

/// 默认实现: GET `api.deepseek.com/user/balance` (对齐 mac `verifyDeepSeek`):
/// 200 → ok; 401/403 → 凭据无效; 其余一律 fail-closed。响应正文不读入诊断。
///
/// 与 mac 的差异 (登记项): mac 允许同 host 重定向, 此处关闭全部重定向 ——
/// ureq 2.12 无按 host 过滤的重定向钩子, 关闭可确保 Bearer 密钥不随重定向外泄
/// (与本仓 Codex 刷新同一取舍); 代价是服务端若真的重定向, 验证按 fail-closed 报失败。
pub struct HttpDeepSeekProbe;

impl DeepSeekProbe for HttpDeepSeekProbe {
    fn verify(&self, api_key: &str) -> SubscriptionVerification {
        let agent = ureq::AgentBuilder::new()
            .timeout(std::time::Duration::from_secs(8))
            .redirects(0)
            .build();
        match agent
            .get("https://api.deepseek.com/user/balance")
            .set("Authorization", &format!("Bearer {api_key}"))
            .set("Accept", "application/json")
            .call()
        {
            Ok(_) => SubscriptionVerification {
                status: "ok",
                reason: None,
            },
            Err(ureq::Error::Status(401 | 403, _)) => {
                SubscriptionVerification::failed("API key 无效或已过期")
            }
            Err(ureq::Error::Status(code, _)) => {
                SubscriptionVerification::failed(format!("服务返回 HTTP {code}"))
            }
            Err(_) => SubscriptionVerification::failed("网络不可达"),
        }
    }
}

/// 订阅 Provider 验证 (C082 / C083 / 设计规则 22)。
///
/// 直接读磁盘原始凭据 (不做读取侧过滤), 逐个账号跑写入路径同一套
/// `validate_credential_payload` —— 这样遗留的坏形状账号会显式报 `failed` 并给出
/// 可诊断原因, 而不是静默消失成「未配置」。判定口径:
/// 至少一条可用记录且无 `reauthRequired` → ok; 存在 `reauthRequired` → needsRelogin;
/// 无任何可用记录 → failed(原因); 无该 Provider 凭据 → none。
/// DeepSeek 与 StepFun 在结构校验通过后追加一次真实试查 (对齐 mac 保存即验证语义)。
pub fn verify_subscription(root: &Path, provider: &str) -> SubscriptionVerification {
    verify_subscription_with_probes(root, provider, &HttpDeepSeekProbe, &HttpStepFunProbe)
}

pub fn verify_subscription_with(
    root: &Path,
    provider: &str,
    probe: &dyn DeepSeekProbe,
) -> SubscriptionVerification {
    verify_subscription_with_probes(root, provider, probe, &HttpStepFunProbe)
}

pub fn verify_subscription_with_probes(
    root: &Path,
    provider: &str,
    probe: &dyn DeepSeekProbe,
    stepfun_probe: &dyn StepFunProbe,
) -> SubscriptionVerification {
    if provider == "stepfun" {
        // C278: 旧网页登录令牌记录自动删除 (失败不阻断后续结构校验).
        let _ = purge_legacy_stepfun_accounts(root);
    }
    let Some(field) = crate::collector::quota_credential_field(provider) else {
        return SubscriptionVerification::failed("未知服务");
    };
    let path = credentials_path(root);
    if reject_link(&path).is_err()
        || !fs::metadata(&path).is_ok_and(|m| m.is_file() && m.len() <= MAX_CREDENTIAL_BYTES)
    {
        return SubscriptionVerification::none();
    }
    // C252: Windows 落盘为 DPAPI 密文，验证路径必须与读取路径同样先解码。
    let Some(raw) = read_credential_store_bytes(root) else {
        return SubscriptionVerification::none();
    };
    let Ok(Value::Object(map)) = serde_json::from_slice::<Value>(&raw) else {
        return SubscriptionVerification::none();
    };
    let Some(accounts) = map.get(field).and_then(Value::as_object) else {
        return SubscriptionVerification::none();
    };
    if accounts.is_empty() {
        return SubscriptionVerification::none();
    }
    let mut usable = 0usize;
    let mut needs_relogin = false;
    let mut first_error: Option<String> = None;
    let mut first_api_key: Option<String> = None;
    let now_ms = chrono::Utc::now().timestamp_millis();
    for (id, account) in accounts {
        match validate_credential_payload(field, &json!({ id.as_str(): account.clone() })) {
            Ok(()) => {
                usable += 1;
                if first_api_key.is_none() {
                    first_api_key = account
                        .get("api_key")
                        .and_then(Value::as_str)
                        .map(str::to_owned);
                }
                if account.get("authorization_state").and_then(Value::as_str)
                    == Some("reauthRequired")
                {
                    needs_relogin = true;
                }
                // C085 / 设计规则 20: 三家 OAuth Provider 的过期语义。
                if account_needs_relogin(field, account, now_ms) {
                    needs_relogin = true;
                }
            }
            Err(error) => {
                first_error.get_or_insert(error);
            }
        }
    }
    if usable == 0 {
        return SubscriptionVerification::failed(
            first_error.unwrap_or_else(|| "凭证形状无效".to_owned()),
        );
    }
    if needs_relogin {
        return SubscriptionVerification {
            status: "needsRelogin",
            reason: None,
        };
    }
    if provider == "deepseek" {
        let Some(api_key) = first_api_key else {
            return SubscriptionVerification::failed("DeepSeek 凭证缺少 api_key");
        };
        return probe.verify(&api_key);
    }
    if provider == "stepfun" {
        let Some(api_key) = first_api_key else {
            return SubscriptionVerification::failed("StepFun 凭证缺少 API Key");
        };
        return stepfun_probe.verify_stepfun(&api_key);
    }
    SubscriptionVerification {
        status: "ok",
        reason: None,
    }
}

/// 三家 OAuth Provider 的过期判定 (C085 / 设计规则 20)。
///
/// - **Claude**: `accessToken` 过期但 `refreshToken` 仍有效 (或旧凭据无
///   `refreshTokenExpiresAt`) 时按「待刷新」照常放行 (对齐 mac
///   `SubscriptionCredentialEvaluator.claudeStatus` 的 `refreshPending`); 刷新令牌亦
///   失效/缺失才算需重新登录。
/// - **Grok**: 作用域条目 `expires_at` 已过期即需重新登录 (与 `grokStatus` 同判据)。
/// - **OpenCode GO**: cookie 自身无过期字段, 不做过期判定 (仅双非空结构校验)。
fn account_needs_relogin(field: &str, account: &Value, now_ms: i64) -> bool {
    match field {
        "claudeQuotaAccounts" => {
            let Some(entry) = account
                .get("oauth")
                .and_then(Value::as_object)
                .and_then(|object| {
                    object
                        .get("claudeAiOauth")
                        .or_else(|| object.get("claude.ai_oauth"))
                })
                .and_then(Value::as_object)
            else {
                return false;
            };
            if !claude_local::is_expired(entry.get("expiresAt"), now_ms) {
                return false;
            }
            let refresh_alive = entry
                .get("refreshToken")
                .and_then(Value::as_str)
                .is_some_and(|token| !token.trim().is_empty())
                && !claude_local::is_expired(entry.get("refreshTokenExpiresAt"), now_ms);
            !refresh_alive
        }
        "grokQuotaAccounts" => {
            account
                .get("oauth")
                .and_then(Value::as_object)
                .is_some_and(|object| {
                    object
                        .values()
                        .any(|entry| claude_local::is_expired(entry.get("expires_at"), now_ms))
                })
        }
        // T40: Grok Bot 独立 OAuth 过期判定 (与 mac `grokBotStatus` 同口径):
        // access_token 过期但有 refresh_token 视作待刷新放行; 缺失 refresh_token 需重登。
        "grokBotQuotaAccounts" => {
            let now_secs = now_ms / 1000;
            let expiry = account
                .get("expiry")
                .and_then(Value::as_str)
                .and_then(|value| value.trim().parse::<i64>().ok())
                .or_else(|| {
                    account
                        .get("access_token")
                        .and_then(Value::as_str)
                        .and_then(collector_provider::parse_grok_bot_jwt)
                        .and_then(|claims| claims.exp)
                });
            let Some(exp) = expiry else {
                return false;
            };
            if exp > now_secs {
                return false;
            }
            !nonempty_string(account.get("refresh_token"))
        }
        _ => false,
    }
}

/// 订阅 Provider 验证, 计入本机 CLI 只读跟随 (C091 / 设计规则 26)。
///
/// Claude 的零配置跟随 (C075) 不落盘, 仅凭已存凭据验证会恒为 `none` —— 而验证结果
/// 驱动启用 (C090), 跟随中的 Claude 将永远无法经验证启用。故无已存凭据时按本机登录态
/// 判定: 跟随中 → ok; 已过期 → needsRelogin (与已存凭据过期同口径); 未发现 → none。
/// 已存凭据 (含形状无效) 时以其结果为准, 不被本机登录态覆盖 (手工配置优先, 对齐
/// `with_local_claude`)。
pub fn verify_subscription_following_local(
    root: &Path,
    home: &Path,
    provider: &str,
    now_ms: i64,
) -> SubscriptionVerification {
    let stored = verify_subscription(root, provider);
    if stored.status != "none" {
        return stored;
    }
    // 无已存凭据时按本机只读跟随判定: 跟随中 → ok; 已过期 → needsRelogin; 未发现 → 保持 none。
    let local = match provider {
        "claude" => match local_claude_status(home, now_ms) {
            ClaudeLocalStatus::Followed => Some(true),
            ClaudeLocalStatus::Expired => Some(false),
            ClaudeLocalStatus::NotFound => None,
        },
        // C085: Grok 与 Claude 同范式 (本机 CLI 只读跟随计入可验证状态)。
        "grok" => match local_grok_status(home, now_ms) {
            GrokLocalStatus::Followed => Some(true),
            GrokLocalStatus::Expired => Some(false),
            GrokLocalStatus::NotFound => None,
        },
        _ => None,
    };
    match local {
        Some(true) => SubscriptionVerification {
            status: "ok",
            reason: None,
        },
        Some(false) => SubscriptionVerification {
            status: "needsRelogin",
            reason: None,
        },
        None => stored,
    }
}

/// 从 CC Switch 只读导入火山引擎 AK/SK 并落盘 (C083, 对齐 mac
/// `importVolcengineFromCCSwitch`: 导入成功后立即保存并验证)。
/// 只读外部库; 未找到库或行时返回可诊断错误, 不写入任何凭证。
pub fn import_volcengine_from_cc_switch(
    root: &Path,
    home: &Path,
) -> Result<SubscriptionVerification, String> {
    let database = ccswitch::database_path(home).ok_or("未找到 CC Switch 数据库")?;
    let credentials = ccswitch::import_credentials(&database)?;
    let account_id = volcengine_account_id(&credentials.access_key);
    let payload = json!({
        "display_name": format!("火山引擎 · {account_id}"),
        "accessKeyId": credentials.access_key,
        "secretAccessKey": credentials.secret_key,
    });
    save_credential_account(root, "volcengineQuotaAccounts", &account_id, &payload)?;
    Ok(verify_subscription(root, "volcengine"))
}

/// 账号 ID: AK 的稳定散列 (同一 AK 重复导入即 upsert)。
fn volcengine_account_id(access_key: &str) -> String {
    let mut hash: u32 = 5381;
    for byte in access_key.as_bytes() {
        hash = hash.wrapping_mul(33) ^ u32::from(*byte);
    }
    format!("{hash:08x}")
}

fn save_unlocked(root: &Path, payloads: &CredentialPayloads) -> Result<(), String> {
    for (field, payload) in payloads {
        validate_credential_payload(field, payload)?;
    }
    write_payloads_unchecked(root, payloads)
}

/// 不重新校验其他账号的写入路径 (T18 重命名专用).
///
/// 文件里可能已有 C092 遗留的形状不合规账号; 重命名只改目标账号的
/// display_name, 不应因此让整次写入失败或静默丢弃其他账号.
fn write_payloads_unchecked(root: &Path, payloads: &CredentialPayloads) -> Result<(), String> {
    let body = serde_json::to_vec_pretty(payloads).map_err(|_| "凭证编码失败")?;
    if body.len() as u64 > MAX_CREDENTIAL_BYTES {
        return Err("凭证文件超过大小上限".to_owned());
    }
    // C252: Windows 落盘前统一 DPAPI 加密；其他平台保持明文 JSON (开发机兼容)。
    let encoded = encode_store_bytes(&body)?;
    if encoded.len() as u64 > MAX_CREDENTIAL_BYTES {
        return Err("凭证文件超过大小上限".to_owned());
    }
    if load_credentials(root).get("deepseekQuotaAccounts") != payloads.get("deepseekQuotaAccounts")
    {
        atomic_private_write(
            &root.join("deepseek-tracking-id"),
            uuid::Uuid::new_v4().to_string().as_bytes(),
        )?;
    }
    write_with_permissions(root, &encoded, restrict_permissions)?;
    // C262: 成功发布后刷新进程内已验证快照 (读路径与 DeepSeek 变更对比不再读盘)。
    store_credentials_cache(root, payloads);
    Ok(())
}
fn reject_link(path: &Path) -> Result<(), String> {
    match fs::symlink_metadata(path) {
        Ok(metadata) => {
            #[cfg(windows)]
            {
                use std::os::windows::fs::MetadataExt;
                if metadata.file_attributes() & 0x400 != 0 {
                    return Err("凭证路径不得为链接或重解析点".to_owned());
                }
            }
            if metadata.file_type().is_symlink() {
                return Err("凭证路径不得为链接".to_owned());
            }
            Ok(())
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(_) => Err("无法检查凭证路径".to_owned()),
    }
}
fn restrict_permissions(path: &Path, directory: bool) -> Result<(), String> {
    #[cfg(windows)]
    {
        windows_security::restrict(path, directory)
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(
            path,
            fs::Permissions::from_mode(if directory { 0o700 } else { 0o600 }),
        )
        .map_err(|_| "无法设置凭证专属权限".to_owned())
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = (path, directory);
        Err("不支持此平台的凭证权限保证".to_owned())
    }
}
/// A failed parent or file ACL prevents publication. File ACL is installed while
/// the new file is still empty; the old credential file remains untouched.
fn write_with_permissions(
    root: &Path,
    body: &[u8],
    mut secure: impl FnMut(&Path, bool) -> Result<(), String>,
) -> Result<(), String> {
    write_path_with_permissions(&credentials_path(root), body, &mut secure)
}

/// Reused by nonsecret snapshots to retain ACL and atomic-replace semantics on Windows.
pub(crate) fn atomic_private_write(path: &Path, body: &[u8]) -> Result<(), String> {
    write_path_with_permissions(path, body, restrict_permissions)
}

/// 应用私有受管数据 (快照 / 预警状态): 文件同样私有 + 原子替换，但目录级 ACL
/// 每个进程只施放一次 —— 每轮刷新重复重设 `%APPDATA%\Bruce` 的 DACL 会反复覆盖
/// 受管目录的继承规则 (C251)。
pub(crate) fn atomic_managed_write(path: &Path, body: &[u8]) -> Result<(), String> {
    write_path_with_permissions(path, body, |target, directory| {
        if directory {
            secure_directory_once(target)
        } else {
            restrict_permissions(target, false)
        }
    })
}

/// 用户可见导出文件 (账单 CSV / 工作台 JSON / 诊断报告) 的原子替换：只做临时文件 +
/// rename，不修改用户选中目录的 ACL —— 导出目标是桌面/文档等用户目录，绝不能像
/// 凭证那样剥离继承与 SYSTEM/Administrators (C251)。
pub(crate) fn atomic_export_write(path: &Path, body: &[u8]) -> Result<(), String> {
    write_path_with_permissions(path, body, |_, _| Ok(()))
}

/// 目录级私有 ACL 每进程只施放一次 (C251)；施放失败不记为已完成，下次仍会重试。
fn secure_directory_once(directory: &Path) -> Result<(), String> {
    static SECURED_DIRECTORIES: OnceLock<Mutex<BTreeSet<PathBuf>>> = OnceLock::new();
    let mut secured = SECURED_DIRECTORIES
        .get_or_init(|| Mutex::new(BTreeSet::new()))
        .lock()
        .unwrap_or_else(|error| error.into_inner());
    if secured.contains(directory) {
        return Ok(());
    }
    restrict_permissions(directory, true)?;
    secured.insert(directory.to_path_buf());
    Ok(())
}

fn write_path_with_permissions(
    path: &Path,
    body: &[u8],
    mut secure: impl FnMut(&Path, bool) -> Result<(), String>,
) -> Result<(), String> {
    let root = path.parent().ok_or("存储路径无效")?;
    reject_link(root)?;
    reject_link(path)?;
    fs::create_dir_all(root).map_err(|_| "无法创建凭证目录")?;
    secure(root, true)?;
    let temporary = root.join(format!(".credentials-{}.tmp", uuid::Uuid::new_v4()));
    let result = (|| {
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options
            .open(&temporary)
            .map_err(|_| "无法创建凭证临时文件")?;
        secure(&temporary, false)?;
        file.write_all(body).map_err(|_| "凭证写入失败")?;
        file.sync_all().map_err(|_| "凭证同步失败")?;
        drop(file);
        #[cfg(windows)]
        windows_security::replace(&temporary, path)?;
        #[cfg(not(windows))]
        fs::rename(&temporary, path).map_err(|_| "凭证原子替换失败")?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    fn temp_root() -> PathBuf {
        std::env::temp_dir().join(format!("bruce-credentials-{}", uuid::Uuid::new_v4()))
    }
    #[test]
    fn parent_permission_failure_does_not_create_a_secret_file() {
        let root = temp_root();
        assert!(write_with_permissions(&root, b"fixture-secret", |_, _| Err(
            "acl denied".to_owned()
        ))
        .is_err());
        assert!(fs::read_dir(root).unwrap().next().is_none());
    }
    #[test]
    fn file_permission_failure_is_before_plaintext_and_preserves_original() {
        let root = temp_root();
        save_credentials(&root, &CredentialPayloads::new()).unwrap();
        let original = fs::read(credentials_path(&root)).unwrap();
        let result = write_with_permissions(&root, b"fixture-secret", |path, directory| {
            if directory {
                Ok(())
            } else {
                assert!(fs::read(path).unwrap().is_empty());
                Err("acl denied".to_owned())
            }
        });
        assert!(result.is_err());
        assert_eq!(fs::read(credentials_path(&root)).unwrap(), original);
        assert_eq!(fs::read_dir(root).unwrap().count(), 1);
    }
    #[cfg(windows)]
    #[test]
    fn windows_parent_and_replaced_file_have_current_sid_only() {
        let root = temp_root();
        save_credentials(&root, &CredentialPayloads::new()).unwrap();
        save_credentials(&root, &CredentialPayloads::new()).unwrap();
        windows_security::assert_current_sid_only(&root).unwrap();
        windows_security::assert_current_sid_only(&credentials_path(&root)).unwrap();
    }

    #[cfg(unix)]
    fn set_mode(path: &Path, mode: u32) {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(mode)).unwrap();
    }

    #[cfg(unix)]
    fn mode_of(path: &Path) -> u32 {
        use std::os::unix::fs::PermissionsExt;
        fs::metadata(path).unwrap().permissions().mode() & 0o777
    }

    #[test]
    fn export_write_does_not_tighten_the_user_directory() {
        let root = temp_root();
        fs::create_dir_all(&root).unwrap();
        #[cfg(unix)]
        set_mode(&root, 0o755);
        let target = root.join("Bruce-billing.csv");
        atomic_export_write(&target, b"a,b\n").unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"a,b\n");
        #[cfg(unix)]
        assert_eq!(mode_of(&root), 0o755, "导出不得像凭证那样收紧用户目录权限");
        #[cfg(windows)]
        assert!(
            windows_security::assert_current_sid_only(&root).is_err(),
            "导出不得把用户目录改成仅当前 SID 的受保护 DACL"
        );
        let leftovers = fs::read_dir(&root)
            .unwrap()
            .filter_map(Result::ok)
            .filter(|entry| entry.file_name().to_string_lossy().starts_with('.'))
            .count();
        assert_eq!(leftovers, 0, "导出失败/成功都不得残留临时文件");
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn managed_write_secures_the_private_directory_only_once() {
        let root = temp_root();
        fs::create_dir_all(&root).unwrap();
        #[cfg(unix)]
        set_mode(&root, 0o755);
        let target = root.join("snapshot.json");
        atomic_managed_write(&target, b"{}").unwrap();
        #[cfg(unix)]
        assert_eq!(mode_of(&root), 0o700, "首次写入应收紧应用私有目录");
        #[cfg(windows)]
        windows_security::assert_current_sid_only(&root).unwrap();
        #[cfg(windows)]
        windows_security::assert_current_sid_only(&target).unwrap();

        #[cfg(unix)]
        {
            // 目录被外部调整后，后续每轮快照写入不得再次重设 ACL。
            set_mode(&root, 0o755);
            atomic_managed_write(&target, b"{}").unwrap();
            assert_eq!(mode_of(&root), 0o755, "每轮刷新不得重复重设目录 ACL");
        }
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn codex_device_login_payload_saves_through_storage_validation() {
        let root = temp_root();
        let account = codex_device::CodexLoginAccount {
            account_id: "acct-c252".into(),
            email: Some("dev@example.com".into()),
            access_token: "access-fixture".into(),
            refresh_token: "refresh-fixture".into(),
            id_token: "id-fixture".into(),
            expires_at: 1_700_000_000,
        };
        save_credential_account(
            &root,
            "codexQuotaAccounts",
            "acct-c252",
            &account.to_payload(),
        )
        .unwrap();
        let stored = load_credentials(&root)["codexQuotaAccounts"]["acct-c252"].clone();
        assert_eq!(stored["expiry"], json!("1700000000"));
        assert_eq!(stored["authorization_state"], json!("connected"));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn malformed_legacy_records_are_preserved_and_do_not_block_other_providers() {
        let root = temp_root();
        fs::create_dir_all(&root).unwrap();
        let legacy = json!({
            "kimiQuotaAccounts": {"broken": {"api_key": "has space"}},
            "codexQuotaAccounts": {}
        });
        fs::write(
            credentials_path(&root),
            serde_json::to_vec_pretty(&legacy).unwrap(),
        )
        .unwrap();

        // C252: 其他 Provider 的历史畸形账号不得阻断本次写入。
        save_credential_account(
            &root,
            "codexQuotaAccounts",
            "acct-ok",
            &json!({"access_token": "access-fixture", "authorization_state": "connected"}),
        )
        .unwrap();
        let raw = read_raw_credentials(&root);
        assert!(
            raw["kimiQuotaAccounts"]["broken"].is_object(),
            "历史畸形账号不得被静默抹除"
        );
        assert!(raw["codexQuotaAccounts"]["acct-ok"].is_object());

        // 删除账号同样只动目标记录。
        remove_credential_account(&root, "codexQuotaAccounts", "acct-ok").unwrap();
        let raw = read_raw_credentials(&root);
        assert!(raw["kimiQuotaAccounts"]["broken"].is_object());
        let _ = fs::remove_dir_all(&root);
    }

    /// C262: 读路径命中进程内已验证快照; 每次成功写入发布新代数, 供面板缓存失效。
    #[test]
    fn credentials_cache_tracks_successful_writes() {
        let root = temp_root();
        assert!(load_credentials(&root).is_empty());
        let before = credential_revision();
        save_credential_account(
            &root,
            "kimiQuotaAccounts",
            "acct-cache",
            &json!({"api_key": "kimi-fixture-key"}),
        )
        .unwrap();
        assert!(
            credential_revision() > before,
            "成功写入必须发布新的凭据代数"
        );
        assert!(load_credentials(&root)["kimiQuotaAccounts"]["acct-cache"].is_object());
        // 失败写入不改缓存: 非法字段不落盘也不发布。
        let revision = credential_revision();
        assert!(save_credential_account(&root, "notAllowed", "x", &json!({})).is_err());
        assert_eq!(credential_revision(), revision);
        let _ = fs::remove_dir_all(&root);
    }

    #[cfg(windows)]
    #[test]
    fn windows_credentials_are_dpapi_protected_and_migrate_plaintext() {
        let root = temp_root();
        fs::create_dir_all(&root).unwrap();
        let legacy = json!({"kimiQuotaAccounts": {"a": {"api_key": "kimi-fixture-key"}}});
        fs::write(
            credentials_path(&root),
            serde_json::to_vec_pretty(&legacy).unwrap(),
        )
        .unwrap();

        assert!(migrate_plaintext_credentials(&root).unwrap());
        let raw = fs::read(credentials_path(&root)).unwrap();
        assert!(raw.starts_with(DPAPI_MAGIC), "迁移后必须为 DPAPI 密文");
        assert!(
            !raw.windows(4).any(|window| window == b"kimi".as_slice()),
            "密文不得包含明文密钥片段"
        );
        assert_eq!(
            load_credentials(&root)["kimiQuotaAccounts"]["a"]["api_key"],
            json!("kimi-fixture-key")
        );
        // 已是密文时不重复迁移。
        assert!(!migrate_plaintext_credentials(&root).unwrap());
        let _ = fs::remove_dir_all(&root);
    }

    #[cfg(windows)]
    #[test]
    fn windows_dpapi_roundtrip_rejects_tampering() {
        let cipher = windows_security::protect(b"fixture-secret").unwrap();
        assert_ne!(cipher, b"fixture-secret");
        assert_eq!(
            windows_security::unprotect(&cipher).unwrap(),
            b"fixture-secret"
        );
        let mut tampered = cipher;
        if let Some(last) = tampered.last_mut() {
            *last ^= 0xff;
        }
        assert!(windows_security::unprotect(&tampered).is_err());
    }
}
