//! Shared request-timing helpers and lightweight JSON line-head extraction
//! (design/14 §4.2.11.2). Only small scalar fields from bounded prefixes are
//! materialized; full JSON DOMs are never built here.

use collector_domain::{CollectionWindow, RequestTiming};

/// Maximum bytes inspected from the start of one JSON line by the head scanner.
/// Covers metadata placed before large content fields while keeping work bounded.
pub(super) const LINE_HEAD_BYTES: usize = 64 * 1024;

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub(super) struct HeadFields {
    pub(super) top_type: Option<String>,
    pub(super) timestamp: Option<String>,
    pub(super) uuid: Option<String>,
    pub(super) parent_uuid: Option<String>,
    pub(super) payload_type: Option<String>,
    pub(super) payload_role: Option<String>,
    pub(super) item_type: Option<String>,
    pub(super) started_at_ms: Option<i64>,
    pub(super) message_id: Option<String>,
    pub(super) stop_reason: Option<String>,
    pub(super) thinking_duration_ms: Option<i64>,
    pub(super) api_block_index: Option<i64>,
    pub(super) request_ref: Option<String>,
    pub(super) top_id: Option<String>,
    /// Top-level `provider` scalar on Claude `api-request-route` lines.
    pub(super) provider: Option<String>,
    /// `payload.model_provider` scalar on Codex `session_meta` lines.
    pub(super) model_provider: Option<String>,
}

struct Scanner<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl<'a> Scanner<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, pos: 0 }
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.pos).copied()
    }

    fn bump(&mut self) -> Option<u8> {
        let byte = self.peek()?;
        self.pos += 1;
        Some(byte)
    }

    fn skip_ws(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\n' | b'\r' | b'\t')) {
            self.pos += 1;
        }
    }

    fn consume_byte(&mut self, expected: u8) -> bool {
        if self.peek() == Some(expected) {
            self.pos += 1;
            true
        } else {
            false
        }
    }

    /// Parse a JSON string (assumes current byte is `"`). Returns None when the
    /// string is truncated or malformed; the scanner is left at end-of-input.
    fn parse_string(&mut self) -> Option<String> {
        if self.bump()? != b'"' {
            return None;
        }
        let mut out = Vec::new();
        while let Some(byte) = self.bump() {
            match byte {
                b'"' => return String::from_utf8(out).ok(),
                b'\\' => {
                    let escaped = self.bump()?;
                    match escaped {
                        b'"' | b'\\' | b'/' => out.push(escaped),
                        b'b' => out.push(0x08),
                        b'f' => out.push(0x0c),
                        b'n' => out.push(b'\n'),
                        b'r' => out.push(b'\r'),
                        b't' => out.push(b'\t'),
                        b'u' => {
                            let mut code = 0u32;
                            for _ in 0..4 {
                                let hex = self.bump()?;
                                let digit = (hex as char).to_digit(16)?;
                                code = (code << 4) | digit;
                            }
                            let character = char::from_u32(code)?;
                            let mut buffer = [0u8; 4];
                            out.extend_from_slice(character.encode_utf8(&mut buffer).as_bytes());
                        }
                        _ => return None,
                    }
                }
                byte if byte < 0x20 => return None,
                _ => out.push(byte),
            }
        }
        None
    }

    fn skip_string(&mut self) -> bool {
        if self.peek() != Some(b'"') {
            return false;
        }
        self.pos += 1;
        while let Some(byte) = self.bump() {
            if byte == b'"' {
                return true;
            }
            if byte == b'\\' && self.bump().is_none() {
                return false;
            }
        }
        false
    }

    fn parse_i64(&mut self) -> Option<i64> {
        let start = self.pos;
        if self.peek() == Some(b'-') {
            self.pos += 1;
        }
        let digits_start = self.pos;
        while matches!(self.peek(), Some(b'0'..=b'9')) {
            self.pos += 1;
        }
        if self.pos == digits_start {
            self.pos = start;
            return None;
        }
        if matches!(self.peek(), Some(b'.' | b'e' | b'E')) {
            self.skip_primitive();
            return None;
        }
        std::str::from_utf8(&self.bytes[start..self.pos])
            .ok()?
            .parse::<i64>()
            .ok()
    }

    fn skip_primitive(&mut self) {
        while let Some(byte) = self.peek() {
            if matches!(byte, b',' | b'}' | b']' | b' ' | b'\n' | b'\r' | b'\t') {
                break;
            }
            self.pos += 1;
        }
    }

    /// Skip one JSON value. On truncation the scanner moves to end-of-input.
    fn skip_value(&mut self) {
        self.skip_ws();
        match self.peek() {
            Some(b'"') => {
                if !self.skip_string() {
                    self.pos = self.bytes.len();
                }
            }
            Some(b'{') => {
                self.pos += 1;
                loop {
                    self.skip_ws();
                    if self.peek().is_none() || self.consume_byte(b'}') {
                        break;
                    }
                    if !self.skip_string() {
                        self.pos = self.bytes.len();
                        break;
                    }
                    self.skip_ws();
                    if !self.consume_byte(b':') {
                        break;
                    }
                    self.skip_value();
                    self.skip_ws();
                    if !self.consume_byte(b',') && self.peek() != Some(b'}') {
                        break;
                    }
                }
            }
            Some(b'[') => {
                self.pos += 1;
                loop {
                    self.skip_ws();
                    if self.peek().is_none() || self.consume_byte(b']') {
                        break;
                    }
                    self.skip_value();
                    self.skip_ws();
                    if !self.consume_byte(b',') && self.peek() != Some(b']') {
                        break;
                    }
                }
            }
            Some(_) => self.skip_primitive(),
            None => {}
        }
    }

    fn string_value(&mut self) -> Option<String> {
        self.skip_ws();
        if self.peek() == Some(b'"') {
            self.parse_string()
        } else {
            self.skip_value();
            None
        }
    }

    fn number_value(&mut self) -> Option<i64> {
        self.skip_ws();
        if matches!(self.peek(), Some(b'-' | b'0'..=b'9')) {
            self.parse_i64()
        } else {
            self.skip_value();
            None
        }
    }
}

fn parse_payload_fields(scanner: &mut Scanner<'_>, fields: &mut HeadFields) {
    scanner.skip_ws();
    if !scanner.consume_byte(b'{') {
        scanner.skip_value();
        return;
    }
    loop {
        scanner.skip_ws();
        if scanner.peek().is_none() || scanner.consume_byte(b'}') {
            return;
        }
        let Some(key) = scanner.parse_string() else {
            return;
        };
        scanner.skip_ws();
        if !scanner.consume_byte(b':') {
            return;
        }
        scanner.skip_ws();
        match key.as_str() {
            "type" => fields.payload_type = scanner.string_value(),
            "role" => fields.payload_role = scanner.string_value(),
            "started_at_ms" => fields.started_at_ms = scanner.number_value(),
            "model_provider" => fields.model_provider = scanner.string_value(),
            "item" => parse_item_fields(scanner, fields),
            _ => scanner.skip_value(),
        }
        scanner.skip_ws();
        let _ = scanner.consume_byte(b',');
    }
}

fn parse_item_fields(scanner: &mut Scanner<'_>, fields: &mut HeadFields) {
    scanner.skip_ws();
    if !scanner.consume_byte(b'{') {
        scanner.skip_value();
        return;
    }
    loop {
        scanner.skip_ws();
        if scanner.peek().is_none() || scanner.consume_byte(b'}') {
            return;
        }
        let Some(key) = scanner.parse_string() else {
            return;
        };
        scanner.skip_ws();
        if !scanner.consume_byte(b':') {
            return;
        }
        scanner.skip_ws();
        if key == "type" {
            fields.item_type = scanner.string_value();
        } else {
            scanner.skip_value();
        }
        scanner.skip_ws();
        let _ = scanner.consume_byte(b',');
    }
}

fn parse_content_first_type(scanner: &mut Scanner<'_>, fields: &mut HeadFields) {
    scanner.skip_ws();
    if !scanner.consume_byte(b'[') {
        scanner.skip_value();
        return;
    }
    scanner.skip_ws();
    if scanner.consume_byte(b'{') {
        loop {
            scanner.skip_ws();
            if scanner.peek().is_none() || scanner.consume_byte(b'}') {
                break;
            }
            let Some(key) = scanner.parse_string() else {
                return;
            };
            scanner.skip_ws();
            if !scanner.consume_byte(b':') {
                return;
            }
            scanner.skip_ws();
            if key == "type" {
                fields.payload_type = scanner.string_value();
            } else {
                scanner.skip_value();
            }
            scanner.skip_ws();
            let _ = scanner.consume_byte(b',');
        }
        // skip remaining array elements
        loop {
            scanner.skip_ws();
            if scanner.peek().is_none() || scanner.consume_byte(b']') {
                return;
            }
            let _ = scanner.consume_byte(b',');
            scanner.skip_value();
        }
    } else {
        scanner.skip_value();
    }
}

fn parse_message_fields(scanner: &mut Scanner<'_>, fields: &mut HeadFields) {
    scanner.skip_ws();
    if !scanner.consume_byte(b'{') {
        scanner.skip_value();
        return;
    }
    loop {
        scanner.skip_ws();
        if scanner.peek().is_none() || scanner.consume_byte(b'}') {
            return;
        }
        let Some(key) = scanner.parse_string() else {
            return;
        };
        scanner.skip_ws();
        if !scanner.consume_byte(b':') {
            return;
        }
        scanner.skip_ws();
        match key.as_str() {
            "id" => fields.message_id = scanner.string_value(),
            "stop_reason" => fields.stop_reason = scanner.string_value(),
            "content" => parse_content_first_type(scanner, fields),
            _ => scanner.skip_value(),
        }
        scanner.skip_ws();
        let _ = scanner.consume_byte(b',');
    }
}

/// Extract the small timing-related fields from the bounded prefix of a line.
pub(super) fn scan_head_fields(bytes: &[u8]) -> HeadFields {
    let limit = bytes.len().min(LINE_HEAD_BYTES);
    let mut scanner = Scanner::new(&bytes[..limit]);
    let mut fields = HeadFields::default();
    scanner.skip_ws();
    if !scanner.consume_byte(b'{') {
        return fields;
    }
    loop {
        scanner.skip_ws();
        if scanner.peek().is_none() || scanner.consume_byte(b'}') {
            return fields;
        }
        let Some(key) = scanner.parse_string() else {
            return fields;
        };
        scanner.skip_ws();
        if !scanner.consume_byte(b':') {
            return fields;
        }
        scanner.skip_ws();
        match key.as_str() {
            "type" => fields.top_type = scanner.string_value(),
            "timestamp" => fields.timestamp = scanner.string_value(),
            "uuid" => fields.uuid = scanner.string_value(),
            "parentUuid" => fields.parent_uuid = scanner.string_value(),
            "id" => fields.top_id = scanner.string_value(),
            "thinkingDurationMs" => fields.thinking_duration_ms = scanner.number_value(),
            "apiBlockIndex" => fields.api_block_index = scanner.number_value(),
            "requestRef" => fields.request_ref = scanner.string_value(),
            "provider" => fields.provider = scanner.string_value(),
            // Privacy boundary (design/17 §4.2.2): never materialize route
            // credentials; skip the value without building any DOM node.
            "credential" => scanner.skip_value(),
            "payload" => parse_payload_fields(&mut scanner, &mut fields),
            "message" => parse_message_fields(&mut scanner, &mut fields),
            _ => scanner.skip_value(),
        }
        scanner.skip_ws();
        let _ = scanner.consume_byte(b',');
    }
}

pub(super) fn parse_iso_millis(window: &CollectionWindow, value: Option<&str>) -> Option<i64> {
    window.epoch_millis_from_iso(value?)
}

pub(super) fn merge_optional_timing(
    left: Option<RequestTiming>,
    right: Option<RequestTiming>,
) -> Option<RequestTiming> {
    match (left, right) {
        (Some(left), Some(right)) => Some(left.merge_preferred(right)),
        (Some(left), None) => Some(left),
        (None, Some(right)) => Some(right),
        (None, None) => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn head_scanner_extracts_codex_events_without_full_dom() {
        let line = br#"{"timestamp":"2026-12-22T01:02:03.456Z","ordinal":1,"type":"event_msg","payload":{"type":"item_completed","thread_id":"t","turn_id":"u","item":{"type":"AgentMessage","id":"i","content":"huge"},"started_at_ms":1766365323123,"completed_at_ms":1766365324000}}"#;
        let fields = scan_head_fields(line);
        assert_eq!(fields.top_type.as_deref(), Some("event_msg"));
        assert_eq!(
            fields.timestamp.as_deref(),
            Some("2026-12-22T01:02:03.456Z")
        );
        assert_eq!(fields.payload_type.as_deref(), Some("item_completed"));
        assert_eq!(fields.item_type.as_deref(), Some("AgentMessage"));
        assert_eq!(fields.started_at_ms, Some(1_766_365_323_123));
    }

    #[test]
    fn head_scanner_handles_truncated_prefix_for_tool_output_boundary() {
        let mut line = br#"{"timestamp":"2026-12-22T01:02:03.456Z","ordinal":1,"type":"response_item","payload":{"type":"function_call_output","content":""#.to_vec();
        line.extend(std::iter::repeat_n(b'x', LINE_HEAD_BYTES * 2));
        let fields = scan_head_fields(&line);
        assert_eq!(fields.top_type.as_deref(), Some("response_item"));
        assert_eq!(fields.payload_type.as_deref(), Some("function_call_output"));
        assert_eq!(
            fields.timestamp.as_deref(),
            Some("2026-12-22T01:02:03.456Z")
        );
    }

    #[test]
    fn head_scanner_extracts_provider_and_skips_credential() {
        let line = br#"{"type":"api-request-route","provider":"anthropic","credential":"fixture-secret-value","sessionId":"s"}"#;
        let fields = scan_head_fields(line);
        assert_eq!(fields.top_type.as_deref(), Some("api-request-route"));
        assert_eq!(fields.provider.as_deref(), Some("anthropic"));
    }

    #[test]
    fn head_scanner_extracts_codex_session_meta_provider() {
        let line = br#"{"timestamp":"2026-07-28T04:00:00.000Z","type":"session_meta","payload":{"model_provider":"openai","base_instructions":"huge"}}"#;
        let fields = scan_head_fields(line);
        assert_eq!(fields.top_type.as_deref(), Some("session_meta"));
        assert_eq!(fields.model_provider.as_deref(), Some("openai"));
    }

    #[test]
    fn head_scanner_extracts_claude_timing_fields() {
        let line = br#"{"parentUuid":"p","isSidechain":false,"message":{"id":"m1","role":"assistant","content":[{"type":"thinking","thinking":"x"}],"stop_reason":"end_turn"},"thinkingDurationMs":450,"apiBlockIndex":0,"requestRef":"r1","type":"assistant","uuid":"u1","timestamp":"2026-12-22T01:02:03.987Z"}"#;
        let fields = scan_head_fields(line);
        assert_eq!(fields.top_type.as_deref(), Some("assistant"));
        assert_eq!(fields.parent_uuid.as_deref(), Some("p"));
        assert_eq!(fields.uuid.as_deref(), Some("u1"));
        assert_eq!(fields.message_id.as_deref(), Some("m1"));
        assert_eq!(fields.stop_reason.as_deref(), Some("end_turn"));
        assert_eq!(fields.payload_type.as_deref(), Some("thinking"));
        assert_eq!(fields.thinking_duration_ms, Some(450));
        assert_eq!(fields.api_block_index, Some(0));
        assert_eq!(fields.request_ref.as_deref(), Some("r1"));
        assert_eq!(
            fields.timestamp.as_deref(),
            Some("2026-12-22T01:02:03.987Z")
        );
    }
}
