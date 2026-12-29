//! CodeBuddy 订阅积分共享采集层 (T65, design/02 规则 23).
//!
//! 只使用宿主本轮注入的 `codebuddyQuotaAccounts` 凭据: 先校验站点白名单与
//! 令牌过期状态，再按「汇总 → 免费类 / 付费类资源包明细」顺序 POST 腾讯计费
//! 后端 (请求头对齐 CodeBuddy CLI)。不请求企业接口、不续期令牌、不写回凭据。

use crate::{
    captured_epoch, clamp_percent, invalid_credential, invalid_payload, parse_json_response,
    provider_headers, reset_epoch, send_response, service_result, window, HttpClient, HttpResponse,
    ProviderError, ProviderRequest, QuotaProvider,
};
use chrono::{DateTime, FixedOffset, NaiveDate, NaiveDateTime, TimeZone};
use collector_runtime::CancellationToken;
use serde_json::{json, Value};
use std::collections::HashSet;

pub const CODEBUDDY_SUMMARY_PATH: &str = "/billing/meter/get-user-resource-summary";
pub const CODEBUDDY_FREE_PACKAGES_PATH: &str = "/billing/meter/get-user-resource-free-packages";
pub const CODEBUDDY_PAID_PACKAGES_PATH: &str = "/billing/meter/get-user-resource-paid-packages";

/// 免费类资源包代码 (对齐 cc-switch v4.0.64 `FREE_PACKAGE_CODES`).
pub const CODEBUDDY_FREE_PACKAGE_CODES: &[&str] = &[
    "TCACA_code_001_PqouKr6QWV",
    "TCACA_code_008_cfWoLwvjU4",
    "TCACA_code_035_ArVxJcGDsm",
    "TCACA_code_006_DbXS0lrypC",
    "TCACA_code_039_KRcQj7wUat",
    "TCACA_code_040_mi9rCYg46x",
    "TCACA_code_007_nzdH5h4Nl0",
    "TCACA_code_028_NtpWi0jzXs",
    "TCACA_code_037_WxOD3MpI2o",
    "TCACA_code_029_6wCGEWquYy",
    "TCACA_code_030_BjSt89qTvr",
];

/// 付费类资源包代码 (对齐 cc-switch v4.0.64 `PAID_PACKAGE_CODES`).
pub const CODEBUDDY_PAID_PACKAGE_CODES: &[&str] = &[
    "TCACA_code_002_AkiJS3ZHF5",
    "TCACA_code_005_maRGyrHhw1",
    "TCACA_code_003_FAnt7lcmRT",
    "TCACA_code_023_4xbGhMrE6q",
    "TCACA_code_026_BaESVICNoi",
    "TCACA_code_027_0FCGVA6vSa",
    "TCACA_code_043_6oIkxT7Z0S",
    "TCACA_code_009_0XmEQc2xOf",
    "TCACA_code_038_OhvqZtiPKr",
    "TCACA_code_036_lupO5WgNdG",
];

const PACKAGES_PAGE_SIZE: u32 = 200;
/// 资源状态: 有效、已用完 (对齐 WorkBuddy).
const PACKAGE_STATUSES: [u32; 2] = [0, 3];
/// 「切片」资源 (按天切的额度): 当天切片今晚到期, 不进入到期倒计时。
const SLICE_CAPACITY_TYPE: i64 = 4;
/// 计费后端日期时间串 (`YYYY-MM-DD HH:MM:SS`) 是北京时间。
const BEIJING_UTC_OFFSET_SECS: i32 = 8 * 3600;
/// 到期时间远于 10 年 (官方常用 2035 / 2049 占位) 视为不会过期。
const NEVER_EXPIRES_AFTER_MS: i64 = 10 * 365 * 24 * 60 * 60 * 1000;

/// 汇总响应解析后的本周期积分与套餐分组。
#[derive(Debug, Clone, PartialEq)]
pub struct CodeBuddySummary {
    pub total: f64,
    pub remaining: f64,
    pub used: f64,
    pub plan: Option<String>,
    /// `Packages[].PackageCode`, 供决定查免费类 / 付费类明细。
    pub package_codes: Vec<String>,
}

/// 单笔资源包的剩余积分与最早到期时刻 (epoch 秒; `None` 表示不会过期)。
#[derive(Debug, Clone, PartialEq)]
pub struct CodeBuddyExpiry {
    pub credits: f64,
    pub expires_at: Option<i64>,
}

struct CodeBuddyCredentials {
    access_token: String,
    uid: String,
    domain: Option<String>,
    enterprise_id: Option<String>,
    access_expires_at_ms: Option<i64>,
    refresh_expires_at_ms: Option<i64>,
    accept_language: String,
}

fn credential_value<'a>(
    object: &'a serde_json::Map<String, Value>,
    names: &[&str],
) -> Option<&'a Value> {
    names.iter().find_map(|name| object.get(*name))
}

fn credential_text(object: &serde_json::Map<String, Value>, names: &[&str]) -> Option<String> {
    credential_value(object, names)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
}

fn credential_identifier(
    object: &serde_json::Map<String, Value>,
    names: &[&str],
) -> Option<String> {
    names.iter().find_map(|name| match object.get(*name)? {
        Value::String(text) => {
            let trimmed = text.trim();
            (!trimmed.is_empty()).then(|| trimmed.to_owned())
        }
        Value::Number(number) => Some(number.to_string()),
        _ => None,
    })
}

fn expiry_ms(value: Option<&Value>) -> Option<i64> {
    reset_epoch(value).map(|seconds| seconds.saturating_mul(1000))
}

fn parse_codebuddy_credentials(credential: &Value) -> Result<CodeBuddyCredentials, ProviderError> {
    let object = credential.as_object().ok_or_else(invalid_credential)?;
    let access_token = credential_text(object, &["access_token", "accessToken"])
        .filter(|token| {
            !token
                .chars()
                .any(|ch| ch.is_control() || ch.is_whitespace())
        })
        .ok_or_else(invalid_credential)?;
    let uid = credential_identifier(object, &["uid"])
        .filter(|uid| !uid.chars().any(char::is_control))
        .ok_or_else(invalid_credential)?;
    let domain = credential_text(object, &["domain"]);
    let enterprise_id = credential_identifier(object, &["enterprise_id", "enterpriseId"]);
    let access_expires_at_ms = expiry_ms(credential_value(
        object,
        &["access_expires_at", "accessExpiresAt"],
    ));
    let refresh_expires_at_ms = expiry_ms(credential_value(
        object,
        &["refresh_expires_at", "refreshExpiresAt"],
    ));
    let accept_language =
        credential_text(object, &["accept_language", "acceptLanguage", "language"])
            .filter(|value| !value.chars().any(char::is_control))
            .unwrap_or_else(|| "zh".to_owned());
    Ok(CodeBuddyCredentials {
        access_token,
        uid,
        domain,
        enterprise_id,
        access_expires_at_ms,
        refresh_expires_at_ms,
        accept_language,
    })
}

/// `auth.domain` → 站点根地址。仅接受 `codebuddy.cn` / `codebuddy.ai` 及其子域,
/// 禁止子串或后缀伪装 (`codebuddy.cn.attacker.com`、`evilcodebuddy.cn`)。
pub fn codebuddy_base_url(domain: Option<&str>) -> Option<String> {
    let trimmed = domain?.trim().trim_end_matches('.');
    let host = trimmed.to_ascii_lowercase();
    if host.is_empty() || host.len() > 253 {
        return None;
    }
    let labels = host.split('.').collect::<Vec<_>>();
    if labels.iter().any(|label| {
        label.is_empty()
            || label.len() > 63
            || label.starts_with('-')
            || label.ends_with('-')
            || !label
                .chars()
                .all(|ch| ch.is_ascii_alphanumeric() || ch == '-')
    }) {
        return None;
    }
    let allowed = ["codebuddy.cn", "codebuddy.ai"];
    allowed
        .iter()
        .any(|suffix| host == *suffix || host.ends_with(&format!(".{suffix}")))
        .then(|| format!("https://{host}"))
}

fn empty_state(note: &str) -> Value {
    json!({
        "status": "empty",
        "kind": null,
        "windows": [],
        "note": note,
    })
}

fn captured_date(captured_at: &str) -> NaiveDate {
    DateTime::parse_from_rfc3339(captured_at)
        .map(|value| value.date_naive())
        .unwrap_or_else(|_| {
            collector_domain::parse_rfc3339_or_naive_utc(captured_at)
                .map(|value| value.date_naive())
                .unwrap_or_else(|| chrono::Utc::now().date_naive())
        })
}

fn credit_count(value: Option<&Value>) -> f64 {
    let parsed = match value {
        Some(Value::Number(number)) => number.as_f64(),
        Some(Value::String(text)) => text.trim().parse::<f64>().ok(),
        _ => None,
    };
    parsed
        .filter(|number| number.is_finite() && *number > 0.0)
        .unwrap_or(0.0)
}

/// 仅映射已知的短原因，防止服务端回显凭据、账号或网关 HTML 到诊断和看板。
fn permission_message(body: &[u8]) -> &'static str {
    const GENERIC: &str = "CodeBuddy 请求被拒绝 (HTTP 403)";
    if body.len() > 4096 {
        return GENERIC;
    }
    let Ok(payload) = serde_json::from_slice::<Value>(body) else {
        return GENERIC;
    };
    match payload
        .get("msg")
        .or_else(|| payload.get("message"))
        .and_then(Value::as_str)
    {
        Some("请求不合法") => "CodeBuddy 请求被拒绝 (HTTP 403)，请求不合法",
        Some("权限不足") => "CodeBuddy 请求被拒绝 (HTTP 403)，权限不足",
        _ => GENERIC,
    }
}

fn billing_response(response: HttpResponse, max_bytes: usize) -> Result<Value, ProviderError> {
    let (code, message) = match response.status {
        401 => (
            "PROVIDER_AUTH_REJECTED",
            "CodeBuddy 登录态已失效, 请在 CodeBuddy CLI 重新登录 (HTTP 401)",
        ),
        403 => (
            "PROVIDER_PERMISSION_DENIED",
            permission_message(&response.body),
        ),
        _ => return parse_json_response(response, max_bytes),
    };
    Err(ProviderError::new(code, "response", message, false))
}

fn codebuddy_data(payload: &Value) -> Result<&serde_json::Map<String, Value>, ProviderError> {
    let object = payload.as_object().ok_or_else(invalid_payload)?;
    let code = match object.get("code") {
        None | Some(Value::Null) => 0.0,
        Some(Value::Number(number)) => number
            .as_f64()
            .filter(|value| value.is_finite())
            .ok_or_else(invalid_payload)?,
        Some(Value::String(text)) => text
            .trim()
            .parse::<f64>()
            .ok()
            .filter(|value| value.is_finite())
            .ok_or_else(invalid_payload)?,
        Some(_) => return Err(invalid_payload()),
    };
    if code != 0.0 {
        let message = object
            .get("msg")
            .or_else(|| object.get("message"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|text| !text.is_empty())
            .map(|text| text.chars().take(200).collect::<String>())
            .unwrap_or_else(|| format!("code {code}"));
        return Err(ProviderError::new(
            "PROVIDER_INVALID_PAYLOAD",
            "parse",
            message,
            false,
        ));
    }
    object
        .get("data")
        .and_then(Value::as_object)
        .ok_or_else(invalid_payload)
}

/// 解析 `get-user-resource-summary` 响应: `Packages[]` 各包本周期总量 / 剩余 / 已用
/// 求和, `SubscriptionPackageName` 作套餐名; 非法或非正积分数按 0, 非对象脏包跳过。
pub fn parse_codebuddy_summary(payload: &Value) -> Result<CodeBuddySummary, ProviderError> {
    let data = codebuddy_data(payload)?;
    let mut summary = CodeBuddySummary {
        total: 0.0,
        remaining: 0.0,
        used: 0.0,
        plan: None,
        package_codes: Vec::new(),
    };
    for package in data
        .get("Packages")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
    {
        let Some(package) = package.as_object() else {
            continue;
        };
        summary.total += credit_count(package.get("CycleTotalCapacity"));
        summary.remaining += credit_count(package.get("CycleRemainCapacity"));
        summary.used += credit_count(package.get("CycleUsedCapacity"));
        if let Some(code) = package
            .get("PackageCode")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|text| !text.is_empty())
        {
            summary.package_codes.push(code.to_owned());
        }
    }
    summary.plan = data
        .get("SubscriptionPackageName")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .map(str::to_owned);
    Ok(summary)
}

/// 按汇总里出现的套餐分组决定要查的明细接口 (免费类在前, 付费类在后)。
pub fn codebuddy_package_detail_requests(
    summary: &CodeBuddySummary,
    today: NaiveDate,
) -> Vec<(&'static str, Value)> {
    let has_group = |group: &[&str]| {
        summary
            .package_codes
            .iter()
            .any(|code| group.contains(&code.as_str()))
    };
    let mut requests = Vec::new();
    if has_group(CODEBUDDY_FREE_PACKAGE_CODES) {
        let day = today.format("%Y-%m-%d");
        requests.push((
            CODEBUDDY_FREE_PACKAGES_PATH,
            json!({
                "PageNumber": 1,
                "PageSize": PACKAGES_PAGE_SIZE,
                "PackageCodes": CODEBUDDY_FREE_PACKAGE_CODES,
                "Status": PACKAGE_STATUSES,
                "SlicePeriodStartTime": format!("{day} 00:00:00"),
                "SlicePeriodEndTime": format!("{day} 23:59:59"),
            }),
        ));
    }
    if has_group(CODEBUDDY_PAID_PACKAGE_CODES) {
        requests.push((
            CODEBUDDY_PAID_PACKAGES_PATH,
            json!({
                "PageNumber": 1,
                "PageSize": PACKAGES_PAGE_SIZE,
                "PackageCodes": CODEBUDDY_PAID_PACKAGE_CODES,
                "Status": PACKAGE_STATUSES,
                "NeedRenewInfo": true,
            }),
        ));
    }
    requests
}

/// 计费时间: 毫秒数 (数字或数字串) 或北京时间 `YYYY-MM-DD HH:MM:SS` → epoch 毫秒。
fn billing_time(value: Option<&Value>) -> Option<i64> {
    let ms = match value? {
        Value::Number(number) => match number.as_i64() {
            Some(integer) => integer,
            None => {
                let raw = number.as_f64()?;
                if !raw.is_finite() || raw < 0.0 || raw > i64::MAX as f64 {
                    return None;
                }
                raw as i64
            }
        },
        Value::String(text) => {
            let text = text.trim();
            if text.is_empty() {
                return None;
            }
            if text.bytes().all(|byte| byte.is_ascii_digit()) {
                text.parse::<i64>().ok()?
            } else {
                let offset = FixedOffset::east_opt(BEIJING_UTC_OFFSET_SECS)?;
                let naive = NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M:%S").ok()?;
                offset
                    .from_local_datetime(&naive)
                    .single()?
                    .timestamp_millis()
            }
        }
        _ => return None,
    };
    (ms > 0).then_some(ms)
}

/// 解析免费类 / 付费类明细响应: 按 `ResourceId` 去重、跳过 `CapacityType = 4`
/// 按天切片; 每笔剩余按 `CapacityRemainPrecise → CycleCapacityRemainPrecise →
/// CycleCapacityRemain` 三级回退; 到期取资源到期与周期结束较早者, 超 10 年不过期。
pub fn parse_codebuddy_packages(
    payloads: &[Value],
    now_ms: i64,
) -> Result<Vec<CodeBuddyExpiry>, ProviderError> {
    let mut seen = HashSet::new();
    let mut expiries = Vec::new();
    for payload in payloads {
        let data = codebuddy_data(payload)?;
        for account in data
            .get("Accounts")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
        {
            let Some(account) = account.as_object() else {
                continue;
            };
            if let Some(id) = account.get("ResourceId").filter(|id| !id.is_null()) {
                if !seen.insert(id.to_string()) {
                    continue;
                }
            }
            let is_slice = credit_count(account.get("CapacityType")) == SLICE_CAPACITY_TYPE as f64
                && account
                    .get("SlicePeriodUsageDetails")
                    .and_then(Value::as_array)
                    .is_some_and(|details| !details.is_empty());
            if is_slice {
                continue;
            }
            let credits = if credit_count(account.get("CapacitySizePrecise")) > 0.0 {
                credit_count(account.get("CapacityRemainPrecise"))
            } else {
                let precise = credit_count(account.get("CycleCapacityRemainPrecise"));
                if precise > 0.0 {
                    precise
                } else {
                    credit_count(account.get("CycleCapacityRemain"))
                }
            };
            if credits <= 0.0 {
                continue;
            }
            let resource_end = billing_time(account.get("DeductionEndTime"))
                .or_else(|| billing_time(account.get("ExpiredTime")));
            let cycle_end = billing_time(account.get("CycleEndTime"));
            let expires_at = [resource_end, cycle_end]
                .into_iter()
                .flatten()
                .min()
                .filter(|at| at.saturating_sub(now_ms) < NEVER_EXPIRES_AFTER_MS)
                .map(|ms| ms.div_euclid(1000));
            expiries.push(CodeBuddyExpiry {
                credits,
                expires_at,
            });
        }
    }
    expiries.sort_by_key(|expiry| expiry.expires_at.unwrap_or(i64::MAX));
    Ok(expiries)
}

/// 组装单条「本周期积分」窗口; `total <= 0` 返回 `None` (交由上层输出 empty)。
pub fn build_codebuddy_result(
    summary: &CodeBuddySummary,
    expiries: Option<&[CodeBuddyExpiry]>,
) -> Option<Value> {
    if summary.total <= 0.0 {
        return None;
    }
    let used_percent = clamp_percent((summary.used / summary.total) * 100.0);
    let resets_at = expiries.and_then(|items| {
        items
            .iter()
            .filter(|item| item.credits > 0.0)
            .filter_map(|item| item.expires_at)
            .min()
    });
    let mut row = window(
        "本周期积分",
        "credits",
        "unknown",
        used_percent,
        None,
        resets_at,
    );
    if let Some(object) = row.as_object_mut() {
        object.insert(
            "amountDetail".to_owned(),
            json!({
                "usedAmount": summary.used,
                "remainingAmount": summary.remaining,
                "currency": "credits",
            }),
        );
    }
    Some(service_result(
        "windows",
        summary.plan.clone().map(Value::String),
        vec![row],
    ))
}

/// CodeBuddy 订阅积分 Provider (T65, design/02 规则 23)。
#[derive(Debug, Clone, Copy, Default)]
pub struct CodeBuddyProvider;

impl QuotaProvider for CodeBuddyProvider {
    fn app(&self) -> &str {
        "codebuddy"
    }

    fn query(
        &self,
        request: &ProviderRequest,
        http: &dyn HttpClient,
        cancellation: &CancellationToken,
    ) -> Result<Option<Value>, ProviderError> {
        let Some(credential) = request.credential.as_ref() else {
            return Ok(None);
        };
        let credentials = parse_codebuddy_credentials(credential)?;
        let Some(base) = codebuddy_base_url(credentials.domain.as_deref()) else {
            return Ok(Some(empty_state("认不出这个账号的站点，没有查询额度")));
        };
        let now_ms = captured_epoch(&request.captured_at).saturating_mul(1000);
        if credentials
            .refresh_expires_at_ms
            .is_some_and(|expires| expires <= now_ms)
        {
            return Ok(Some(empty_state(
                "CodeBuddy 登录态已失效，请在 CodeBuddy CLI 重新登录",
            )));
        }
        if credentials
            .access_expires_at_ms
            .is_some_and(|expires| expires <= now_ms)
        {
            return Ok(Some(empty_state(
                "CodeBuddy 登录态待续期，请运行一次 CodeBuddy CLI",
            )));
        }
        if credentials.enterprise_id.is_some() {
            return Ok(Some(empty_state("暂不支持企业账号额度")));
        }
        let domain = credentials.domain.clone().unwrap_or_default();
        let headers = provider_headers(&[
            (
                "Authorization",
                format!("Bearer {}", credentials.access_token),
            ),
            ("X-User-Id", credentials.uid.clone()),
            ("X-Product", "SaaS".to_owned()),
            ("User-Agent", "Bruce-collector".to_owned()),
            ("X-Domain", domain),
            ("Accept", "application/json".to_owned()),
            ("Content-Type", "application/json".to_owned()),
            ("Accept-Language", credentials.accept_language.clone()),
        ]);
        // 通用 auth_error 会合并 401/403 文案。此处保留响应，按计费接口语义分类。
        let post = |path: &str, body| {
            let response = send_response(
                request,
                http,
                cancellation,
                "POST",
                format!("{base}{path}"),
                headers.clone(),
                Some(body),
                None,
            )?;
            billing_response(response, request.max_response_body_bytes)
        };
        let summary_payload = post(CODEBUDDY_SUMMARY_PATH, b"{}".to_vec())?;
        let summary = parse_codebuddy_summary(&summary_payload)?;
        if summary.total <= 0.0 {
            return Ok(None);
        }
        let detail_requests =
            codebuddy_package_detail_requests(&summary, captured_date(&request.captured_at));
        let mut detail_payloads = Vec::new();
        let mut details_available = true;
        for (path, body) in detail_requests {
            let body = serde_json::to_vec(&body).map_err(|_| invalid_payload())?;
            match post(path, body) {
                Ok(payload) => detail_payloads.push(payload),
                Err(error) if error.diagnostic.code == "PROVIDER_CANCELLED" => return Err(error),
                Err(_) => {
                    details_available = false;
                    break;
                }
            }
        }
        let expiries = if details_available {
            parse_codebuddy_packages(&detail_payloads, now_ms).ok()
        } else {
            None
        };
        Ok(build_codebuddy_result(&summary, expiries.as_deref()))
    }
}
