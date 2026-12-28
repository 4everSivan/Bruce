#![deny(unsafe_code)]

//! Request timing value object shared by parsers, caches, the request-log store
//! and the Bridge contract (design/14 §4.2.11.1).

use serde::{Deserialize, Serialize};

/// Upper/lower plausibility bounds for timestamp-reconstructed request timing.
pub const ESTIMATED_MIN_LATENCY_MS: i64 = 100;
pub const ESTIMATED_MAX_LATENCY_MS: i64 = 3_600_000;

/// How a request timing value was obtained.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TimingSource {
    /// The source recorded exact timing fields (e.g. Antigravity / ZCode).
    Native,
    /// Reconstructed from session-log timestamps (Claude Code / Codex).
    Estimated,
}

impl TimingSource {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Native => "native",
            Self::Estimated => "estimated",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "native" => Some(Self::Native),
            "estimated" => Some(Self::Estimated),
            _ => None,
        }
    }
}

/// Validated request latency / first-token timing with provenance.
///
/// Invariants enforced by constructors:
/// - `latency_ms > 0`
/// - `first_token_ms`, when present, satisfies `0 < first_token_ms <= latency_ms`
///   (invalid values are downgraded to `None` without discarding valid latency)
/// - `Estimated` additionally requires latency within
///   [`ESTIMATED_MIN_LATENCY_MS`, `ESTIMATED_MAX_LATENCY_MS`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct RequestTiming {
    pub latency_ms: i64,
    pub first_token_ms: Option<i64>,
    pub source: TimingSource,
}

impl RequestTiming {
    fn valid_first_token(first_token_ms: Option<i64>, latency_ms: i64) -> Option<i64> {
        first_token_ms.filter(|value| *value > 0 && *value <= latency_ms)
    }

    pub fn native(latency_ms: i64, first_token_ms: Option<i64>) -> Option<Self> {
        (latency_ms > 0).then(|| Self {
            latency_ms,
            first_token_ms: Self::valid_first_token(first_token_ms, latency_ms),
            source: TimingSource::Native,
        })
    }

    pub fn estimated(latency_ms: i64, first_token_ms: Option<i64>) -> Option<Self> {
        (ESTIMATED_MIN_LATENCY_MS..=ESTIMATED_MAX_LATENCY_MS)
            .contains(&latency_ms)
            .then(|| Self {
                latency_ms,
                first_token_ms: Self::valid_first_token(first_token_ms, latency_ms),
                source: TimingSource::Estimated,
            })
    }

    /// Build estimated timing from absolute timestamps in milliseconds.
    pub fn estimated_between(
        start_ms: i64,
        end_ms: i64,
        first_token_at_ms: Option<i64>,
    ) -> Option<Self> {
        let latency_ms = end_ms.checked_sub(start_ms)?;
        let first_token_ms = first_token_at_ms.and_then(|at| at.checked_sub(start_ms));
        Self::estimated(latency_ms, first_token_ms)
    }

    /// Deterministic, commutative and associative merge for cache replay,
    /// append merging and cross-file dedupe (design/14 §4.2.11.2).
    #[must_use]
    pub fn merge_preferred(self, other: Self) -> Self {
        if self.preference_key() >= other.preference_key() {
            self
        } else {
            other
        }
    }

    fn preference_key(&self) -> (u8, u8, i64, i64) {
        let source_rank = match self.source {
            TimingSource::Estimated => 0,
            TimingSource::Native => 1,
        };
        let has_first = u8::from(self.first_token_ms.is_some());
        (
            source_rank,
            has_first,
            self.latency_ms,
            self.first_token_ms.unwrap_or(i64::MIN),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn native_keeps_latency_and_downgrades_invalid_first_token() {
        let timing = RequestTiming::native(2_500, Some(0)).unwrap();
        assert_eq!(timing.latency_ms, 2_500);
        assert_eq!(timing.first_token_ms, None);
        assert_eq!(timing.source, TimingSource::Native);

        let timing = RequestTiming::native(2_500, Some(3_000)).unwrap();
        assert_eq!(timing.first_token_ms, None);
        assert!(RequestTiming::native(0, Some(1)).is_none());
    }

    #[test]
    fn estimated_applies_plausibility_bounds() {
        assert!(RequestTiming::estimated(99, None).is_none());
        assert!(RequestTiming::estimated(100, None).is_some());
        assert!(RequestTiming::estimated(3_600_000, None).is_some());
        assert!(RequestTiming::estimated(3_600_001, None).is_none());
    }

    #[test]
    fn estimated_between_uses_millisecond_difference() {
        let timing =
            RequestTiming::estimated_between(1_000_000, 1_000_250, Some(1_000_100)).unwrap();
        assert_eq!(timing.latency_ms, 250);
        assert_eq!(timing.first_token_ms, Some(100));
        assert_eq!(timing.source, TimingSource::Estimated);
    }

    #[test]
    fn merge_preferred_is_commutative_associative_and_idempotent() {
        let a = RequestTiming::estimated(1_200, None).unwrap();
        let b = RequestTiming::estimated(1_500, Some(300)).unwrap();
        let c = RequestTiming::native(2_000, None).unwrap();
        assert_eq!(a.merge_preferred(b), b.merge_preferred(a));
        assert_eq!(
            a.merge_preferred(b).merge_preferred(c),
            a.merge_preferred(b.merge_preferred(c))
        );
        assert_eq!(a.merge_preferred(a), a);
        assert_eq!(a.merge_preferred(c), c);
    }
}
