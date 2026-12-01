//! Credential write-back/recovery. Neither transport errors nor diagnostics contain response bodies.
use super::*;
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use collector_domain::{BridgeResponse, Diagnostic, ResponseStatus};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CodexRefreshError {
    InvalidGrant,
    RateLimited,
    Transient,
    InvalidResponse,
}
fn diagnostic(response: &mut BridgeResponse, code: &str, retryable: bool) {
    response.diagnostics.push(Diagnostic::new(
        code,
        "security",
        "credentials",
        code,
        retryable,
    ));
    if response.status == ResponseStatus::Success {
        response.status = ResponseStatus::Partial;
    }
}

pub fn collect_with_recovery(
    root: &Path,
    credentials: CredentialPayloads,
    collect: impl FnMut(CredentialPayloads) -> Result<BridgeResponse, String>,
) -> Result<BridgeResponse, String> {
    collect_with_recovery_using(root, credentials, collect, refresh_codex)
}

/// Tests inject both the collector and OAuth transport; production performs at most one retry.
pub fn collect_with_recovery_using(
    root: &Path,
    initial: CredentialPayloads,
    mut collect: impl FnMut(CredentialPayloads) -> Result<BridgeResponse, String>,
    mut refresh: impl FnMut(&Value) -> Result<Value, CodexRefreshError>,
) -> Result<BridgeResponse, String> {
    let mut first = collect(initial.clone())?;
    apply_updates(root, &initial, &mut first)?;
    let challenges =
        collector_credential::validate_credential_challenges(&json!(first.credential_challenges))
            .map_err(|_| "CREDENTIAL_CHALLENGE_INVALID")?;
    first.credential_challenges.clear();
    let mut refreshed = serde_json::Map::new();
    let mut seen = std::collections::BTreeSet::new();
    for challenge in challenges {
        let id = challenge["accountId"].as_str().unwrap();
        if !seen.insert(id.to_owned()) {
            continue;
        }
        let Some(expected) = initial.get("codexQuotaAccounts").and_then(|v| v.get(id)) else {
            continue;
        };
        // A removed or manually replaced account must never be recreated by an in-flight request.
        let current = load_credentials(root);
        if current.get("codexQuotaAccounts").and_then(|v| v.get(id)) != Some(expected) {
            continue;
        }
        let result = if nonempty_string(expected.get("refresh_token")) {
            refresh(expected)
        } else {
            Err(CodexRefreshError::InvalidGrant)
        };
        match result {
            Ok(tokens) => {
                let Some(fields) = tokens.as_object() else {
                    diagnostic(&mut first, "CREDENTIAL_REFRESH_INVALID", false);
                    continue;
                };
                if !nonempty_string(fields.get("access_token"))
                    || fields.keys().any(|k| {
                        !["access_token", "refresh_token", "id_token", "expiry"]
                            .contains(&k.as_str())
                    })
                    || fields.values().any(|v| !v.is_string())
                    || !identity_matches(id, &tokens)
                {
                    diagnostic(&mut first, "CREDENTIAL_REFRESH_INVALID", false);
                    continue;
                }
                let mut updated = expected.clone();
                for (key, value) in fields {
                    updated[key] = value.clone();
                }
                updated["authorization_state"] = json!("connected");
                if compare_and_replace(root, "codexQuotaAccounts", id, expected, &updated)? {
                    refreshed.insert(id.to_owned(), updated);
                }
            }
            Err(CodexRefreshError::InvalidGrant) => {
                let mut updated = expected.clone();
                updated["authorization_state"] = json!("reauthRequired");
                compare_and_replace(root, "codexQuotaAccounts", id, expected, &updated)?;
                diagnostic(&mut first, "CREDENTIAL_REAUTH_REQUIRED", false);
            }
            Err(CodexRefreshError::RateLimited) => {
                diagnostic(&mut first, "PROVIDER_RATE_LIMIT", true)
            }
            Err(CodexRefreshError::Transient) => {
                diagnostic(&mut first, "CREDENTIAL_REFRESH_UNAVAILABLE", true)
            }
            Err(CodexRefreshError::InvalidResponse) => {
                diagnostic(&mut first, "CREDENTIAL_REFRESH_INVALID", false)
            }
        }
    }
    if refreshed.is_empty() {
        return Ok(first);
    }
    let retry_payload = CredentialPayloads::from([(
        "codexQuotaAccounts".into(),
        Value::Object(refreshed.clone()),
    )]);
    let mut retry = match collect(retry_payload.clone()) {
        Ok(r) => r,
        Err(_) => {
            diagnostic(&mut first, "CREDENTIAL_RETRY_FAILED", true);
            return Ok(first);
        }
    };
    apply_updates(root, &retry_payload, &mut retry)?;
    let challenges =
        collector_credential::validate_credential_challenges(&json!(retry.credential_challenges))
            .map_err(|_| "CREDENTIAL_CHALLENGE_INVALID")?;
    for challenge in challenges {
        let id = challenge["accountId"].as_str().unwrap();
        if let Some(expected) = refreshed.get(id) {
            let mut updated = expected.clone();
            updated["authorization_state"] = json!("reauthRequired");
            compare_and_replace(root, "codexQuotaAccounts", id, expected, &updated)?;
            diagnostic(&mut retry, "CREDENTIAL_REAUTH_REQUIRED", false);
        }
    }
    // Retry-only artifacts contain no local usage: replace matching Codex services only.
    let mut merged_retry = false;
    if let Some(services) = retry
        .artifact
        .as_ref()
        .and_then(|a| a.get("services"))
        .and_then(Value::as_array)
    {
        if let Some(current) = first
            .artifact
            .as_mut()
            .and_then(|a| a.get_mut("services"))
            .and_then(Value::as_array_mut)
        {
            for service in services {
                if !refreshed
                    .keys()
                    .any(|id| service["id"] == collector_provider::codex_service_id(id))
                {
                    continue;
                }
                if let Some(existing) = current
                    .iter_mut()
                    .find(|v| v.get("id") == service.get("id"))
                {
                    *existing = service.clone();
                    merged_retry = true;
                }
            }
        }
    }
    first.diagnostics.extend(retry.diagnostics);
    if merged_retry && retry.status == ResponseStatus::Success {
        let has_failed_entries = first.artifact.as_ref().is_some_and(|artifact| {
            ["agents", "services"].iter().any(|key| {
                artifact
                    .get(*key)
                    .and_then(Value::as_array)
                    .is_some_and(|entries| {
                        entries.iter().any(|entry| {
                            matches!(entry["status"].as_str(), Some("error" | "partial"))
                        })
                    })
            })
        });
        // Match mac ArtifactFinalizer: successful self-healing does not retain
        // obsolete provider failures. Keep security/store diagnostics intact.
        if !has_failed_entries {
            first.diagnostics.retain(|d| d.category != "provider");
            first.status = if first.diagnostics.is_empty() {
                ResponseStatus::Success
            } else {
                ResponseStatus::Partial
            };
        }
    }
    Ok(first)
}

fn compare_and_replace(
    root: &Path,
    field: &str,
    id: &str,
    expected: &Value,
    updated: &Value,
) -> Result<bool, String> {
    let _guard = STORE_LOCK
        .lock()
        .map_err(|_| "CREDENTIAL_STORE_LOCK_FAILED")?;
    // C252: 读原始内容并只按本次轮换的账号写回；不得顺手抹掉其他 Provider 的畸形旧记录。
    let mut latest = read_raw_credentials(root);
    if latest.get(field).and_then(|v| v.get(id)) != Some(expected) {
        return Ok(false);
    }
    latest.get_mut(field).unwrap()[id] = updated.clone();
    write_payloads_unchecked(root, &latest)?;
    Ok(true)
}
fn apply_updates(
    root: &Path,
    expected: &CredentialPayloads,
    response: &mut BridgeResponse,
) -> Result<(), String> {
    let updates =
        collector_credential::validate_credential_updates(&json!(response.credential_updates))
            .map_err(|_| "CREDENTIAL_UPDATE_INVALID")?;
    response.credential_updates.clear();
    // 不看 status: C171 起整轮失败的 error envelope 也会带回已轮换的令牌。
    for update in updates {
        match update["provider"].as_str() {
            Some("stepfun") => apply_stepfun_update(root, expected, &update)?,
            Some("claude") => apply_claude_update(root, expected, &update)?,
            Some("grok-bot") => apply_grok_bot_update(root, expected, &update)?,
            // Kimi API keys do not rotate (same rule as mac CredentialRotationMerge).
            _ => diagnostic(response, "CREDENTIAL_UPDATE_UNSUPPORTED", false),
        }
    }
    Ok(())
}
fn apply_stepfun_update(
    root: &Path,
    expected: &CredentialPayloads,
    update: &Value,
) -> Result<(), String> {
    let id = update["accountId"].as_str().unwrap();
    let Some(old) = expected.get("stepfunQuotaAccounts").and_then(|v| v.get(id)) else {
        return Ok(());
    };
    let Some(token) = update["credentials"]
        .get("access_token")
        .or_else(|| update["credentials"].get("refresh_token"))
        .filter(|v| nonempty_string(Some(v)))
    else {
        return Ok(());
    };
    let mut updated = old.clone();
    updated["token"] = token.clone();
    compare_and_replace(root, "stepfunQuotaAccounts", id, old, &updated)?;
    Ok(())
}
/// 零配置跟随账号: 采集闭包内由 `with_local_claude` 注入, 不在 `expected` 里。
const CLAUDE_FOLLOW_ACCOUNT: &str = "claude-cli";
/// C172: Claude 轮换写回 (对齐 mac CredentialUpdateCoordinator): 用户账号仍须与本轮
/// 发出时一致 (中途被删除 / 替换则放弃, 同 C009); 跟随账号合并进已存记录, 尚无记录时
/// 自动建立。
fn apply_claude_update(
    root: &Path,
    expected: &CredentialPayloads,
    update: &Value,
) -> Result<(), String> {
    let id = update["accountId"].as_str().unwrap();
    let _guard = STORE_LOCK
        .lock()
        .map_err(|_| "CREDENTIAL_STORE_LOCK_FAILED")?;
    // C252: 读原始内容并按目标账号写回；轮换不得抹掉其他 Provider 的历史畸形记录。
    let mut latest = read_raw_credentials(root);
    let stored = latest.get("claudeQuotaAccounts").and_then(|v| v.get(id));
    let base = if id == CLAUDE_FOLLOW_ACCOUNT {
        stored
            .cloned()
            .unwrap_or_else(|| json!({"display_name": "Claude CLI", "oauth": {}}))
    } else {
        let Some(sent) = expected.get("claudeQuotaAccounts").and_then(|v| v.get(id)) else {
            return Ok(());
        };
        if stored != Some(sent) {
            return Ok(());
        }
        sent.clone()
    };
    let updated = merge_claude_tokens(base, &update["credentials"]);
    // 新建的跟随账号必须带 accessToken 才能通过存储校验; 缺失时放弃, 不让整轮失败。
    if validate_oauth_shape("claudeQuotaAccounts", &updated["oauth"]).is_err() {
        return Ok(());
    }
    latest
        .entry("claudeQuotaAccounts".to_owned())
        .or_insert_with(|| json!({}))
        .as_object_mut()
        .ok_or("凭证账号映射损坏")?
        .insert(id.to_owned(), updated);
    write_payloads_unchecked(root, &latest)?;
    Ok(())
}
/// 与 mac `CredentialRotationMerge` (Claude) 同口径: 令牌写入嵌套 `claudeAiOauth` (已有
/// `claude.ai_oauth` 时沿用), `expiry` 秒 → `expiresAt` 毫秒, 其余字段 (如 scopes) 保留。
/// Windows 账号只允许 display_name / oauth, 故不写 mac 那份顶层令牌键。
fn merge_claude_tokens(mut account: Value, tokens: &Value) -> Value {
    if !account.get("oauth").is_some_and(Value::is_object) {
        account["oauth"] = json!({});
    }
    let oauth = account["oauth"].as_object_mut().unwrap();
    let key = if !oauth.contains_key("claudeAiOauth")
        && oauth.get("claude.ai_oauth").is_some_and(Value::is_object)
    {
        "claude.ai_oauth"
    } else {
        "claudeAiOauth"
    };
    let entry = oauth.entry(key).or_insert_with(|| json!({}));
    if !entry.is_object() {
        *entry = json!({});
    }
    let token = |name: &str| {
        tokens
            .get(name)
            .and_then(Value::as_str)
            .filter(|v| !v.is_empty())
    };
    if let Some(access) = token("access_token") {
        entry["accessToken"] = json!(access);
    }
    if let Some(refresh) = token("refresh_token") {
        entry["refreshToken"] = json!(refresh);
    }
    if let Some(secs) = token("expiry").and_then(|v| v.parse::<f64>().ok()) {
        entry["expiresAt"] = json!((secs * 1000.0) as i64);
    }
    account
}
/// T40: Grok Bot 独立 OAuth 令牌轮换写回 (对齐 mac `CredentialRotationMerge` 与 C171/C252):
/// - 校验新 `access_token` 为同一 `accountId` 派生的合法 JWT;
/// - 服务端未轮换 `refresh_token` 时保留旧 `refresh_token`;
/// - `expiry` 统一存为字符串 epoch 秒 (若更新未显式带 `expiry` 则回退 JWT `exp`);
/// - 经 `compare_and_replace` 在 `STORE_LOCK` 内基于原始凭据原子写回, 中途被删除/替换则放弃。
fn apply_grok_bot_update(
    root: &Path,
    expected: &CredentialPayloads,
    update: &Value,
) -> Result<(), String> {
    let id = update["accountId"].as_str().unwrap();
    let Some(old) = expected.get("grokBotQuotaAccounts").and_then(|v| v.get(id)) else {
        return Ok(());
    };
    let creds = &update["credentials"];
    let Some(access_token) = creds
        .get("access_token")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| !value.is_empty())
    else {
        return Ok(());
    };
    let Some(claims) = collector_provider::parse_grok_bot_jwt(access_token) else {
        return Ok(());
    };
    if collector_provider::grok_bot_account_key(&claims.sub) != id {
        return Ok(());
    }
    let mut updated = old.clone();
    updated["access_token"] = json!(access_token);
    if let Some(refresh_token) = creds
        .get("refresh_token")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| {
            !value.is_empty()
                && !value
                    .chars()
                    .any(|ch| ch.is_whitespace() || ch.is_control() || ch == ';')
        })
    {
        updated["refresh_token"] = json!(refresh_token);
    }
    let next_expiry = creds
        .get("expiry")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|value| value.parse::<i64>().is_ok())
        .map(str::to_owned)
        .or_else(|| claims.exp.map(|exp| exp.to_string()));
    if let Some(expiry) = next_expiry {
        updated["expiry"] = json!(expiry);
    }
    compare_and_replace(root, "grokBotQuotaAccounts", id, old, &updated)?;
    Ok(())
}
fn identity_matches(id: &str, tokens: &Value) -> bool {
    for key in ["access_token", "id_token"] {
        let Some(token) = tokens.get(key).and_then(Value::as_str) else {
            continue;
        };
        let Some(payload) = token.split('.').nth(1) else {
            continue;
        };
        if payload.len() > 32_768 {
            return false;
        }
        if let Ok(bytes) = URL_SAFE_NO_PAD.decode(payload) {
            if let Ok(claims) = serde_json::from_slice::<Value>(&bytes) {
                if let Some(actual) = claims
                    .get("https://api.openai.com/auth")
                    .and_then(|auth| auth.get("chatgpt_account_id"))
                    .and_then(Value::as_str)
                {
                    if actual != id {
                        return false;
                    }
                }
            }
        }
    }
    true
}
fn refresh_codex(account: &Value) -> Result<Value, CodexRefreshError> {
    use std::io::Read;
    let token = account
        .get("refresh_token")
        .and_then(Value::as_str)
        .ok_or(CodexRefreshError::InvalidGrant)?;
    // Same public client/end point as the mac App; redirect disabled to avoid disclosing the refresh token.
    let agent = ureq::AgentBuilder::new()
        .timeout(std::time::Duration::from_secs(30))
        .redirects(0)
        .build();
    let response = agent
        .post("https://auth.openai.com/oauth/token")
        .send_form(&[
            ("grant_type", "refresh_token"),
            ("client_id", "app_EMoamEEZ73f0CkXaXp7hrann"),
            ("refresh_token", token),
        ]);
    let response = match response {
        Ok(r) => r,
        Err(ureq::Error::Status(code, response)) => {
            if code == 429 {
                return Err(CodexRefreshError::RateLimited);
            }
            if code == 401 || code == 403 {
                return Err(CodexRefreshError::InvalidGrant);
            }
            if code >= 500 {
                return Err(CodexRefreshError::Transient);
            }
            let mut body = Vec::new();
            let _ = response.into_reader().take(65_537).read_to_end(&mut body);
            let error = serde_json::from_slice::<Value>(&body).ok();
            return Err(
                if error
                    .as_ref()
                    .and_then(|v| v.get("error"))
                    .and_then(Value::as_str)
                    == Some("invalid_grant")
                {
                    CodexRefreshError::InvalidGrant
                } else {
                    CodexRefreshError::InvalidResponse
                },
            );
        }
        Err(_) => return Err(CodexRefreshError::Transient),
    };
    let mut bytes = Vec::new();
    response
        .into_reader()
        .take(65_537)
        .read_to_end(&mut bytes)
        .map_err(|_| CodexRefreshError::Transient)?;
    if bytes.len() > 65_536 {
        return Err(CodexRefreshError::InvalidResponse);
    }
    let body: Value =
        serde_json::from_slice(&bytes).map_err(|_| CodexRefreshError::InvalidResponse)?;
    if !nonempty_string(body.get("access_token")) {
        return Err(CodexRefreshError::InvalidResponse);
    }
    let mut result = serde_json::Map::new();
    for key in ["access_token", "refresh_token", "id_token"] {
        if let Some(value) = body.get(key).filter(|v| nonempty_string(Some(v))) {
            result.insert(key.into(), value.clone());
        }
    }
    let seconds = body
        .get("expires_in")
        .and_then(Value::as_i64)
        .filter(|n| *n > 0 && *n <= 2_592_000)
        .unwrap_or(3600);
    result.insert(
        "expiry".into(),
        json!((chrono::Utc::now() + chrono::Duration::seconds(seconds)).to_rfc3339()),
    );
    Ok(Value::Object(result))
}

#[cfg(test)]
mod tests {
    use super::*;
    use collector_domain::ResponseStatus;
    fn root() -> PathBuf {
        std::env::temp_dir().join(format!("c009-recovery-{}", uuid::Uuid::new_v4()))
    }
    fn response() -> BridgeResponse {
        BridgeResponse {
            schema_version: 1,
            run_id: "fixture".into(),
            generated_at: "2026-10-08T00:00:00Z".into(),
            status: ResponseStatus::Partial,
            artifact: Some(json!({})),
            credential_updates: vec![],
            credential_challenges: vec![],
            diagnostics: vec![],
        }
    }
    fn stored() -> CredentialPayloads {
        serde_json::from_value(json!({"codexQuotaAccounts":{"a":{"display_name":"A","access_token":"old-fixture","refresh_token":"refresh-fixture"}},"stepfunQuotaAccounts":{"s":{"token":"old-step-fixture"}}})).unwrap()
    }
    #[test]
    fn rotation_is_persisted_without_deleting_other_accounts() {
        let root = root();
        let creds = stored();
        save_credentials(&root, &creds).unwrap();
        let result=collect_with_recovery_using(&root,creds, |_| {let mut r=response();r.credential_updates.push(json!({"provider":"stepfun","accountId":"s","kind":"oauthTokens","operation":"replace","credentials":{"access_token":"new-step-fixture"}}));Ok(r)}, |_|panic!("no codex challenge")).unwrap();
        assert_eq!(
            load_credentials(&root)["stepfunQuotaAccounts"]["s"]["token"],
            "new-step-fixture"
        );
        assert!(load_credentials(&root).contains_key("codexQuotaAccounts"));
        assert!(result.credential_updates.is_empty());
    }
    #[test]
    fn challenge_refreshes_once_persists_then_retries_once() {
        let root = root();
        let creds = stored();
        save_credentials(&root, &creds).unwrap();
        let mut calls = 0;
        let mut refreshes = 0;
        let result = collect_with_recovery_using(
            &root,
            creds,
            |payload| {
                calls += 1;
                let mut r = response();
                if calls == 2 {
                    assert_eq!(
                        payload["codexQuotaAccounts"]["a"]["access_token"],
                        "new-fixture"
                    );
                }
                r.credential_challenges
                    .push(json!({"provider":"codex","accountId":"a","reason":"accessRejected"}));
                Ok(r)
            },
            |_| {
                refreshes += 1;
                Ok(json!({"access_token":"new-fixture"}))
            },
        )
        .unwrap();
        assert_eq!((calls, refreshes), (2, 1));
        assert_eq!(
            load_credentials(&root)["codexQuotaAccounts"]["a"]["refresh_token"],
            "refresh-fixture"
        );
        assert!(result.credential_challenges.is_empty());
    }
    #[test]
    fn concurrent_user_replacement_wins_over_inflight_refresh() {
        let root = root();
        let creds = stored();
        save_credentials(&root, &creds).unwrap();
        let mut calls = 0;
        collect_with_recovery_using(&root,creds, |_|{calls+=1;let mut r=response();r.credential_challenges.push(json!({"provider":"codex","accountId":"a","reason":"accessRejected"}));Ok(r)}, |_| {save_credential_account(&root,"codexQuotaAccounts","a",&json!({"display_name":"new user","access_token":"user-fixture","refresh_token":"user-refresh"})).unwrap();Ok(json!({"access_token":"late-fixture"}))}).unwrap();
        assert_eq!(
            load_credentials(&root)["codexQuotaAccounts"]["a"]["access_token"],
            "user-fixture"
        );
        assert_eq!(calls, 1);
    }
    #[test]
    fn invalid_grant_requires_reauth_and_has_no_secret_diagnostic() {
        let root = root();
        let creds = stored();
        save_credentials(&root, &creds).unwrap();
        let r = collect_with_recovery_using(
            &root,
            creds,
            |_| {
                let mut r = response();
                r.credential_challenges
                    .push(json!({"provider":"codex","accountId":"a","reason":"accessRejected"}));
                Ok(r)
            },
            |_| Err(CodexRefreshError::InvalidGrant),
        )
        .unwrap();
        assert_eq!(
            load_credentials(&root)["codexQuotaAccounts"]["a"]["authorization_state"],
            "reauthRequired"
        );
        assert!(r
            .diagnostics
            .iter()
            .any(|d| d.code == "CREDENTIAL_REAUTH_REQUIRED"));
        assert!(!serde_json::to_string(&r)
            .unwrap()
            .contains("refresh-fixture"));
    }

    #[test]
    fn refreshed_tokens_cannot_switch_account_identity() {
        let root = root();
        let creds = stored();
        save_credentials(&root, &creds).unwrap();
        let claims = URL_SAFE_NO_PAD.encode(
            br#"{"https://api.openai.com/auth":{"chatgpt_account_id":"different-account"}}"#,
        );
        let mut calls = 0;
        let result = collect_with_recovery_using(
            &root,
            creds,
            |_| {
                calls += 1;
                let mut r = response();
                r.credential_challenges
                    .push(json!({"provider":"codex","accountId":"a","reason":"accessRejected"}));
                Ok(r)
            },
            |_| Ok(json!({"access_token": format!("fixture.{claims}.fixture")})),
        )
        .unwrap();
        assert_eq!(calls, 1, "identity mismatch must not trigger a retry");
        assert_eq!(
            load_credentials(&root)["codexQuotaAccounts"]["a"]["access_token"],
            "old-fixture"
        );
        assert!(result
            .diagnostics
            .iter()
            .any(|d| d.code == "CREDENTIAL_REFRESH_INVALID"));
    }

    #[test]
    fn successful_recovery_finalizes_status_without_losing_local_usage_or_other_failures() {
        for other_failed in [false, true] {
            let root = root();
            let creds = stored();
            save_credentials(&root, &creds).unwrap();
            let service_id = collector_provider::codex_service_id("a");
            let mut calls = 0;
            let result = collect_with_recovery_using(
                &root,
                creds,
                |_| {
                    calls += 1;
                    let mut r = response();
                    r.artifact = Some(
                        json!({"agents": [{"id":"local-fixture", "status":"ok"}], "services": [
                            {"id":service_id,"status":if calls == 1 {"error"} else {"ok"}},
                            {"id":"other","status":if other_failed {"error"} else {"ok"}}
                        ]}),
                    );
                    if calls == 1 {
                        r.diagnostics.push(Diagnostic::new(
                            "PROVIDER_AUTH_REJECTED",
                            "provider",
                            "quota",
                            "fixture",
                            false,
                        ));
                        r.credential_challenges.push(
                            json!({"provider":"codex","accountId":"a","reason":"accessRejected"}),
                        );
                    } else {
                        r.status = ResponseStatus::Success;
                        r.artifact.as_mut().unwrap()["agents"] = json!([]);
                    }
                    Ok(r)
                },
                |_| Ok(json!({"access_token":"new-fixture"})),
            )
            .unwrap();
            assert_eq!(
                result.artifact.as_ref().unwrap()["agents"][0]["id"],
                "local-fixture"
            );
            assert_eq!(
                result.status,
                if other_failed {
                    ResponseStatus::Partial
                } else {
                    ResponseStatus::Success
                }
            );
            assert_eq!(result.diagnostics.is_empty(), !other_failed);
        }
    }
    fn claude_user_account() -> Value {
        json!({"display_name":"Claude A","oauth":{"claudeAiOauth":{"accessToken":"old-access","refreshToken":"old-refresh","expiresAt":1_700_000_000_000_i64,"scopes":["user:inference"]}}})
    }
    fn claude_update(id: &str) -> Value {
        json!({"provider":"claude","accountId":id,"kind":"oauthTokens","operation":"replace","credentials":{"access_token":"new-access","refresh_token":"new-refresh","expiry":"1700028800"}})
    }
    fn claude_entry(root: &Path, id: &str) -> Value {
        load_credentials(root)["claudeQuotaAccounts"][id]["oauth"]["claudeAiOauth"].clone()
    }
    fn has_unsupported(response: &BridgeResponse) -> bool {
        response
            .diagnostics
            .iter()
            .any(|d| d.code == "CREDENTIAL_UPDATE_UNSUPPORTED")
    }
    #[test]
    fn claude_rotation_is_persisted_for_user_account() {
        // C172: 此前 Claude 更新记 UNSUPPORTED 丢弃, 服务端已轮换的 refresh token 随之丢失
        let root = root();
        let creds: CredentialPayloads =
            serde_json::from_value(json!({"claudeQuotaAccounts":{"acc":claude_user_account()}}))
                .unwrap();
        save_credentials(&root, &creds).unwrap();
        let result = collect_with_recovery_using(
            &root,
            creds,
            |_| {
                let mut r = response();
                r.credential_updates.push(claude_update("acc"));
                Ok(r)
            },
            |_| panic!("no codex challenge"),
        )
        .unwrap();
        assert!(!has_unsupported(&result));
        let entry = claude_entry(&root, "acc");
        assert_eq!(entry["accessToken"], "new-access");
        assert_eq!(entry["refreshToken"], "new-refresh");
        assert_eq!(entry["expiresAt"], 1_700_028_800_000_i64);
        assert_eq!(entry["scopes"], json!(["user:inference"]));
        assert_eq!(
            load_credentials(&root)["claudeQuotaAccounts"]["acc"]["display_name"],
            "Claude A"
        );
    }
    #[test]
    fn claude_follow_account_is_created_on_first_rotation_even_from_error_envelope() {
        // 跟随账号在采集闭包内注入、不在 expected 里; error envelope (C171) 同样写回
        let root = root();
        let result = collect_with_recovery_using(
            &root,
            CredentialPayloads::new(),
            |_| {
                let mut r = response();
                r.status = ResponseStatus::Error;
                r.artifact = None;
                r.credential_updates.push(claude_update("claude-cli"));
                Ok(r)
            },
            |_| panic!("no codex challenge"),
        )
        .unwrap();
        assert!(!has_unsupported(&result));
        let stored = &load_credentials(&root)["claudeQuotaAccounts"]["claude-cli"];
        assert_eq!(stored["display_name"], "Claude CLI");
        assert_eq!(
            stored["oauth"]["claudeAiOauth"]["refreshToken"],
            "new-refresh"
        );
        assert_eq!(
            stored["oauth"]["claudeAiOauth"]["expiresAt"],
            1_700_028_800_000_i64
        );
    }
    #[test]
    fn claude_user_replacement_midrun_wins_over_inflight_rotation() {
        let root = root();
        let creds: CredentialPayloads =
            serde_json::from_value(json!({"claudeQuotaAccounts":{"acc":claude_user_account()}}))
                .unwrap();
        save_credentials(&root, &creds).unwrap();
        collect_with_recovery_using(
            &root,
            creds,
            |_| {
                save_credential_account(
                    &root,
                    "claudeQuotaAccounts",
                    "acc",
                    &json!({"display_name":"user","oauth":{"claudeAiOauth":{"accessToken":"user-access"}}}),
                )
                .unwrap();
                let mut r = response();
                r.credential_updates.push(claude_update("acc"));
                Ok(r)
            },
            |_| panic!("no codex challenge"),
        )
        .unwrap();
        assert_eq!(claude_entry(&root, "acc")["accessToken"], "user-access");
    }
    #[test]
    fn non_rotating_provider_updates_remain_unsupported() {
        let root = root();
        let result = collect_with_recovery_using(
            &root,
            CredentialPayloads::new(),
            |_| {
                let mut r = response();
                r.credential_updates.push(json!({"provider":"kimi","accountId":"k","kind":"oauthTokens","operation":"replace","credentials":{"access_token":"x"}}));
                Ok(r)
            },
            |_| panic!("no codex challenge"),
        )
        .unwrap();
        assert!(has_unsupported(&result));
    }
    #[test]
    fn claude_merge_matches_shared_parity_fixture() {
        // 与 mac CredentialRotationMerge 共享 tests/fixtures/credential-rotation-parity
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../tests/fixtures/credential-rotation-parity/claude.json");
        let fixture: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        for case in fixture["cases"].as_array().unwrap() {
            let mut account = json!({"display_name": "fixture"});
            if !case["oauth"].is_null() {
                account["oauth"] = case["oauth"].clone();
            }
            let merged = merge_claude_tokens(account, &case["tokens"]);
            let key = case["expectedKey"].as_str().unwrap();
            assert_eq!(merged["oauth"][key], case["expected"], "{}", case["name"]);
        }
    }
    fn grok_bot_jwt(sub: &str, exp: i64) -> String {
        let header = URL_SAFE_NO_PAD.encode(br#"{"alg":"HS256","typ":"JWT"}"#);
        let payload = URL_SAFE_NO_PAD.encode(
            serde_json::to_vec(&json!({"sub": sub, "exp": exp, "type": "session"})).unwrap(),
        );
        format!("{header}.{payload}.fixture-sig")
    }
    #[test]
    fn grok_bot_rotation_updates_access_token_and_preserves_refresh_token_even_on_error() {
        let root = root();
        let account_id = collector_provider::grok_bot_account_key("grok|user_01");
        let old_jwt = grok_bot_jwt("grok|user_01", 1_796_000_000);
        let new_jwt = grok_bot_jwt("grok|user_01", 1_806_000_000);
        let creds: CredentialPayloads = serde_json::from_value(json!({
            "grokBotQuotaAccounts": {
                account_id.clone(): {
                    "display_name": "Grok Bot · 主账号",
                    "access_token": old_jwt,
                    "refresh_token": "fixture-rt",
                    "expiry": "1796000000"
                }
            }
        }))
        .unwrap();
        save_credentials(&root, &creds).unwrap();
        let result = collect_with_recovery_using(
            &root,
            creds,
            |_| {
                let mut r = response();
                r.status = ResponseStatus::Error;
                r.artifact = None;
                r.credential_updates.push(json!({
                    "provider": "grok-bot",
                    "accountId": account_id,
                    "kind": "oauthTokens",
                    "operation": "replace",
                    "credentials": {
                        "access_token": new_jwt,
                        "expiry": "1806000000"
                    }
                }));
                Ok(r)
            },
            |_| panic!("no codex challenge"),
        )
        .unwrap();
        assert!(!has_unsupported(&result));
        let stored = &load_credentials(&root)["grokBotQuotaAccounts"][&account_id];
        assert_eq!(stored["display_name"], "Grok Bot · 主账号");
        assert_eq!(stored["access_token"], new_jwt);
        assert_eq!(stored["refresh_token"], "fixture-rt");
        assert_eq!(stored["expiry"], "1806000000");
    }
    #[test]
    fn grok_bot_rotation_skips_when_user_replaced_account_midrun() {
        let root = root();
        let account_id = collector_provider::grok_bot_account_key("grok|user_01");
        let old_jwt = grok_bot_jwt("grok|user_01", 1_796_000_000);
        let user_jwt = grok_bot_jwt("grok|user_01", 1_809_000_000);
        let stale_jwt = grok_bot_jwt("grok|user_01", 1_806_000_000);
        let creds: CredentialPayloads = serde_json::from_value(json!({
            "grokBotQuotaAccounts": {
                account_id.clone(): {
                    "display_name": "Grok Bot · 账号 1",
                    "access_token": old_jwt,
                    "refresh_token": "rt-old",
                    "expiry": "1796000000"
                }
            }
        }))
        .unwrap();
        save_credentials(&root, &creds).unwrap();
        collect_with_recovery_using(
            &root,
            creds,
            |_| {
                save_credential_account(
                    &root,
                    "grokBotQuotaAccounts",
                    &account_id,
                    &json!({
                        "access_token": user_jwt,
                        "refresh_token": "rt-user",
                        "expiry": "1809000000"
                    }),
                )
                .unwrap();
                let mut r = response();
                r.credential_updates.push(json!({
                    "provider": "grok-bot",
                    "accountId": account_id,
                    "kind": "oauthTokens",
                    "operation": "replace",
                    "credentials": {
                        "access_token": stale_jwt,
                        "expiry": "1806000000"
                    }
                }));
                Ok(r)
            },
            |_| panic!("no codex challenge"),
        )
        .unwrap();
        let stored = &load_credentials(&root)["grokBotQuotaAccounts"][&account_id];
        assert_eq!(stored["access_token"], user_jwt);
        assert_eq!(stored["refresh_token"], "rt-user");
    }
}
