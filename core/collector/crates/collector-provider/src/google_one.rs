//! Google One AI scopes every quota read to the identity reported by the official CLI.
use crate::{
    invalid_credential, invalid_payload, reset_epoch, service_result, CancellationToken,
    HttpClient, ProviderError, ProviderRequest, QuotaProvider,
};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::io::Read;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const FIVE_HOUR_MINUTES: u64 = 300;
const WEEKLY_MINUTES: u64 = 10080;

/// 账号键：`sha256(lowercase(email))` 十六进制前 16 位。
pub fn google_one_account_key(email: &str) -> String {
    let normalized = email.trim().to_ascii_lowercase();
    let digest = Sha256::digest(normalized.as_bytes());
    format!("{digest:x}")[..16].to_owned()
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

/// Only CLI quota buckets are authoritative. The top-level usage field is token usage.
pub fn parse_google_one_quota_summary(payload: &Value) -> Result<Value, ProviderError> {
    if payload.get("error").is_some_and(|v| !v.is_null())
        || payload
            .get("status")
            .and_then(Value::as_str)
            .is_some_and(|s| !matches!(s, "SUCCESS" | "success" | "ok" | "completed"))
    {
        return Err(invalid_payload());
    }
    let groups = payload
        .pointer("/command/data/groups")
        .and_then(Value::as_array)
        .ok_or_else(invalid_payload)?;
    let mut windows = std::collections::BTreeMap::new();
    for group in groups {
        for bucket in group
            .get("buckets")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
        {
            let (pool, slot) = match bucket["id"].as_str() {
                Some("gemini-5h") => (QuotaPool::Gemini, QuotaWindowSlot::FiveHour),
                Some("gemini-weekly") => (QuotaPool::Gemini, QuotaWindowSlot::Weekly),
                Some("3p-5h") => (QuotaPool::ThirdParty, QuotaWindowSlot::FiveHour),
                Some("3p-weekly") => (QuotaPool::ThirdParty, QuotaWindowSlot::Weekly),
                _ => continue,
            };
            let resets_at =
                reset_epoch(bucket.get("reset_time").or_else(|| bucket.get("resetTime")));
            let remaining = match bucket
                .get("remaining_fraction")
                .or_else(|| bucket.get("remainingFraction"))
            {
                Some(n) => n
                    .as_f64()
                    .filter(|n| (0.0..=1.0).contains(n))
                    .ok_or_else(invalid_payload)?,
                None if resets_at.is_some() => 0.0,
                None => return Err(invalid_payload()),
            };
            let window = json!({
                "label": slot.label(), "windowKey": format!("{}_{}",pool.key(),slot.suffix()),
                "windowMode": slot.window_mode(), "usedPercent": (1.0 - remaining) * 100.0,
                "windowMinutes": slot.window_minutes(), "resetsAt": resets_at, "pool": pool.key()
            });
            if windows.insert((pool, slot), window).is_some() {
                return Err(invalid_payload());
            }
        }
    }
    if windows.is_empty() {
        return Err(invalid_payload());
    }
    let plan = payload
        .pointer("/command/data/plan")
        .and_then(Value::as_str)
        .map(str::to_ascii_uppercase)
        .filter(|s| matches!(s.as_str(), "FREE" | "PLUS" | "PRO" | "ULTRA" | "ENTERPRISE"))
        .map(Value::String);
    Ok(service_result(
        "windows",
        plan,
        windows.into_values().collect(),
    ))
}

fn unavailable() -> ProviderError {
    ProviderError::new(
        "PROVIDER_CLI_UNAVAILABLE",
        "credential",
        "请安装或升级能显示登录邮箱的官方 agy CLI",
        false,
    )
}

fn inactive() -> ProviderError {
    ProviderError::new(
        "PROVIDER_INACTIVE_ACCOUNT",
        "credential",
        "未确认该账号为当前登录，请在官方客户端登录后重新导入",
        false,
    )
}

pub(crate) fn command_error(output: &str) -> ProviderError {
    let (code, message) = if output.contains("429") || output.contains("RESOURCE_EXHAUSTED") {
        ("PROVIDER_RATE_LIMIT", "官方 CLI 限流，请稍后刷新")
    } else if output.contains("403") || output.contains("PERMISSION_DENIED") {
        (
            "PROVIDER_PERMISSION_DENIED",
            "官方 CLI 拒绝访问，请在官方客户端检查账号",
        )
    } else {
        ("PROVIDER_CLI_ERROR", "官方 CLI 查询失败，请检查登录状态")
    };
    ProviderError::new(code, "request", message, false)
}

fn resolve_agy() -> Result<(PathBuf, PathBuf), ProviderError> {
    let home = std::env::home_dir().ok_or_else(unavailable)?;
    let bin = [
        home.join(".local/bin/agy"),
        PathBuf::from("/opt/homebrew/bin/agy"),
        PathBuf::from("/usr/local/bin/agy"),
    ]
    .into_iter()
    .find(|p| p.is_file())
    .ok_or_else(unavailable)?;
    Ok((home, bin))
}

pub(crate) trait AgyCliRunner: Send + Sync {
    fn run(
        &self,
        args: &[&str],
        deadline: Instant,
        cancel: &CancellationToken,
        port: Option<u16>,
    ) -> Result<String, ProviderError>;
}

const PROXY_ENV_KEYS: [&str; 8] = [
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "ALL_PROXY",
    "NO_PROXY",
    "http_proxy",
    "https_proxy",
    "all_proxy",
    "no_proxy",
];

pub(crate) fn resolved_proxy_env(
    port: Option<u16>,
    env_lookup: impl Fn(&str) -> Option<String>,
) -> Vec<(String, String)> {
    if let Some(port) = port {
        let proxy = format!("http://127.0.0.1:{port}");
        return vec![
            ("HTTP_PROXY".to_owned(), proxy.clone()),
            ("HTTPS_PROXY".to_owned(), proxy.clone()),
            ("http_proxy".to_owned(), proxy.clone()),
            ("https_proxy".to_owned(), proxy),
        ];
    }
    PROXY_ENV_KEYS
        .into_iter()
        .filter_map(|key| {
            let value = env_lookup(key)?;
            let trimmed = value.trim();
            (!trimmed.is_empty()).then(|| (key.to_owned(), trimmed.to_owned()))
        })
        .collect()
}

struct SystemAgyCliRunner;

impl AgyCliRunner for SystemAgyCliRunner {
    fn run(
        &self,
        args: &[&str],
        deadline: Instant,
        cancel: &CancellationToken,
        port: Option<u16>,
    ) -> Result<String, ProviderError> {
        let (home, bin) = resolve_agy()?;
        let timeout =
            || ProviderError::new("PROVIDER_TIMEOUT", "request", "官方 CLI 查询超时", false);
        let mut cmd = Command::new(bin);
        cmd.args(args)
            .current_dir(&home)
            .env_clear()
            .env("HOME", &home)
            .env("LANG", "en_US.UTF-8")
            .env("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        for (key, value) in resolved_proxy_env(port, |key| std::env::var(key).ok()) {
            cmd.env(key, value);
        }
        cancel.check().map_err(ProviderError::from_runtime)?;
        if Instant::now() >= deadline {
            return Err(timeout());
        }
        let mut child = cmd.spawn().map_err(|_| unavailable())?;
        let (tx, rx) = std::sync::mpsc::channel();
        let drain = |stderr: bool, mut stream: Box<dyn Read + Send>| {
            let tx = tx.clone();
            std::thread::spawn(move || {
                let mut bytes = Vec::new();
                let read = stream.by_ref().take(1_048_577).read_to_end(&mut bytes);
                let _ = tx.send((stderr, read, bytes));
            });
        };
        drain(false, Box::new(child.stdout.take().expect("piped stdout")));
        drain(true, Box::new(child.stderr.take().expect("piped stderr")));
        let status = loop {
            if cancel.check().is_err() || Instant::now() >= deadline {
                let _ = child.kill();
                let _ = child.wait();
                cancel.check().map_err(ProviderError::from_runtime)?;
                return Err(timeout());
            }
            match child.try_wait() {
                Ok(Some(status)) => break status,
                Ok(None) => std::thread::sleep(Duration::from_millis(20)),
                Err(_) => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(command_error(""));
                }
            }
        };
        let mut text = String::new();
        for _ in 0..2 {
            let (stderr, read, bytes) = rx
                .recv_timeout(deadline.saturating_duration_since(Instant::now()))
                .map_err(|_| timeout())?;
            if read.is_err() || bytes.len() > 1_048_576 {
                return Err(invalid_payload());
            }
            if !bytes.is_empty() && !(status.success() && stderr && args == ["usage", "--json"]) {
                text.push_str(&String::from_utf8_lossy(&bytes));
                text.push('\n');
            }
        }
        if !status.success() {
            return Err(command_error(&text));
        }
        Ok(text)
    }
}

/// CLI login output is not a stable identity unless exactly one signed-in line is present.
fn verify_status(text: &str, expected: &str) -> Result<(), ProviderError> {
    let mut lines = text
        .lines()
        .filter_map(|line| line.trim().strip_prefix("Signed in as "));
    let email = lines
        .next()
        .and_then(|line| line.split_whitespace().next())
        .ok_or_else(inactive)?
        .trim_end_matches('.');
    if lines.next().is_some() || !email.contains('@') || google_one_account_key(email) != expected {
        return Err(inactive());
    }
    Ok(())
}

pub struct GoogleOneProvider {
    pub(crate) cli: Box<dyn AgyCliRunner>,
}

impl Default for GoogleOneProvider {
    fn default() -> Self {
        Self {
            cli: Box::new(SystemAgyCliRunner),
        }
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
        let credential = request.credential.as_ref().ok_or_else(invalid_credential)?;
        if credential["is_active"] != true {
            return Err(inactive());
        }
        let id = request
            .account_id
            .as_deref()
            .ok_or_else(invalid_credential)?;
        let deadline = Instant::now() + request.timeout.min(Duration::from_secs(30));
        let run = |args: &[&str]| {
            cancellation.check().map_err(ProviderError::from_runtime)?;
            self.cli
                .run(args, deadline, cancellation, http.loopback_proxy_port())
        };
        let help = run(&["login", "--help"])?;
        if !help.split_whitespace().any(|v| v == "--status") {
            return Err(unavailable());
        }
        let status = || verify_status(&run(&["login", "--status"])?, id);
        status()?;
        let usage_help = run(&["usage", "--help"])?;
        if !usage_help.split_whitespace().any(|v| v == "--json") {
            return Err(unavailable());
        }
        let raw = run(&["usage", "--json"])?;
        if raw.len() > request.max_response_body_bytes {
            return Err(invalid_payload());
        }
        let payload: Value = serde_json::from_str(raw.trim()).map_err(|_| invalid_payload())?;
        if payload["status"] == "ERROR" || !payload["error"].is_null() {
            return Err(command_error(&raw));
        }
        let quota = parse_google_one_quota_summary(&payload)?;
        status()?;
        cancellation.check().map_err(ProviderError::from_runtime)?;
        Ok(Some(quota))
    }
}
