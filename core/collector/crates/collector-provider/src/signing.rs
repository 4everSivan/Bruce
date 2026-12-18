//! Cryptographic signing (HMAC-SHA256 / VolcEngine) helpers (C053).

use crate::{captured_epoch, provider_headers};
use chrono::{DateTime, Utc};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fmt::Write as _;

fn sha256_hex(value: &[u8]) -> String {
    let digest = Sha256::digest(value);
    hex_bytes(&digest)
}

fn hex_bytes(value: &[u8]) -> String {
    let mut output = String::with_capacity(value.len() * 2);
    for byte in value {
        let _ = write!(&mut output, "{byte:02x}");
    }
    output
}

fn hmac_sha256(key: &[u8], message: &[u8]) -> [u8; 32] {
    let mut normalized = [0u8; 64];
    if key.len() > 64 {
        normalized[..32].copy_from_slice(&Sha256::digest(key));
    } else {
        normalized[..key.len()].copy_from_slice(key);
    }
    let mut inner_key = [0u8; 64];
    let mut outer_key = [0u8; 64];
    for index in 0..64 {
        inner_key[index] = normalized[index] ^ 0x36;
        outer_key[index] = normalized[index] ^ 0x5c;
    }
    let mut inner = Sha256::new();
    inner.update(inner_key);
    inner.update(message);
    let inner_digest = inner.finalize();
    let mut outer = Sha256::new();
    outer.update(outer_key);
    outer.update(inner_digest);
    outer.finalize().into()
}

fn hmac_hex(key: &[u8], message: &[u8]) -> String {
    hex_bytes(&hmac_sha256(key, message))
}

fn base64_decode_text(value: &str) -> Option<String> {
    let mut output = Vec::new();
    let mut accumulator = 0u32;
    let mut bits = 0u8;
    for byte in value.bytes().filter(|byte| !byte.is_ascii_whitespace()) {
        if byte == b'=' {
            break;
        }
        let digit = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' | b'-' => 62,
            b'/' | b'_' => 63,
            _ => return None,
        };
        accumulator = (accumulator << 6) | u32::from(digit);
        bits += 6;
        while bits >= 8 {
            bits -= 8;
            output.push((accumulator >> bits) as u8);
            if bits > 0 {
                accumulator &= (1 << bits) - 1;
            } else {
                accumulator = 0;
            }
        }
    }
    String::from_utf8(output)
        .ok()
        .filter(|value| !value.is_empty())
}

pub(crate) fn volc_secret_candidates(raw: &str) -> Vec<String> {
    let mut candidates = vec![raw.to_owned()];
    let mut current = raw.to_owned();
    for _ in 0..2 {
        let Some(decoded) = base64_decode_text(&current) else {
            break;
        };
        if candidates.contains(&decoded) {
            break;
        }
        current = decoded.clone();
        candidates.push(decoded);
    }
    candidates
}

pub(crate) fn volc_credential_field<'a>(credential: &'a Value, key: &str) -> Option<&'a str> {
    let object = credential.as_object()?;
    let nested = object.get("usage_script").and_then(Value::as_object);
    nested
        .and_then(|value| value.get(key))
        .or_else(|| object.get(key))
        .and_then(Value::as_str)
        .filter(|value| !value.is_empty())
}

pub(crate) fn volc_headers(
    secret: &str,
    access_key: &str,
    captured_at: &str,
    query: &str,
) -> BTreeMap<String, String> {
    let epoch = captured_epoch(captured_at);
    let date = DateTime::<Utc>::from_timestamp(epoch, 0).unwrap_or_else(Utc::now);
    let x_date = date.format("%Y%m%dT%H%M%SZ").to_string();
    let short_date = date.format("%Y%m%d").to_string();
    let payload_hash = sha256_hex(b"");
    let signed_headers = "host;x-date;x-content-sha256;content-type";
    let canonical_headers = format!(
        "host:open.volcengineapi.com\nx-date:{x_date}\nx-content-sha256:{payload_hash}\ncontent-type:application/json; charset=utf-8\n"
    );
    let canonical = format!("GET\n/\n{query}\n{canonical_headers}{signed_headers}\n{payload_hash}");
    let scope = format!("{short_date}/cn-beijing/ark/request");
    let string_to_sign = format!(
        "HMAC-SHA256\n{x_date}\n{scope}\n{}",
        sha256_hex(canonical.as_bytes())
    );
    let date_key = hmac_sha256(secret.as_bytes(), short_date.as_bytes());
    let region_key = hmac_sha256(&date_key, b"cn-beijing");
    let service_key = hmac_sha256(&region_key, b"ark");
    let signing_key = hmac_sha256(&service_key, b"request");
    let signature = hmac_hex(&signing_key, string_to_sign.as_bytes());
    provider_headers(&[
        (
            "Authorization",
            format!(
                "HMAC-SHA256 Credential={access_key}/{scope}, SignedHeaders={signed_headers}, Signature={signature}"
            ),
        ),
        ("x-date", x_date),
        ("x-content-sha256", payload_hash),
        (
            "content-type",
            "application/json; charset=utf-8".to_owned(),
        ),
    ])
}
