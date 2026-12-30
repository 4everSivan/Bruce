#![deny(unsafe_code)]

//! Pure single-pass aggregation for request-log summary and provider/model
//! statistics (design/17 §4.2.3–§4.2.5). No SQL or I/O in this module.

use collector_domain::{is_speed_eligible, TimingSource};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// Effective pricing-model key used to group the model stats tab
/// (design/17 §4.2.3): trimmed `pricing_model` first, then trimmed `model`,
/// then trimmed `raw_model`, all ASCII-lowercased. Empty input yields `None`
/// so the row still belongs to the `null` ("未标注模型") group.
pub(crate) fn effective_model_key(
    pricing_model: Option<&str>,
    model: Option<&str>,
    raw_model: Option<&str>,
) -> Option<String> {
    [pricing_model, model, raw_model]
        .into_iter()
        .flatten()
        .map(str::trim)
        .find(|value| !value.is_empty())
        .map(str::to_ascii_lowercase)
}

/// One filtered row passed to the accumulator. Borrowed fields are copied into
/// group keys only when needed; the accumulator owns its grouping state.
pub(crate) struct StatsObservation<'a> {
    pub agent_id: &'a str,
    pub provider_id: Option<&'a str>,
    pub pricing_model: Option<&'a str>,
    pub model: Option<&'a str>,
    pub raw_model: Option<&'a str>,
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_creation: u64,
    pub cost_usd: Option<f64>,
    pub status_code: u16,
    pub latency_ms: Option<i64>,
    pub first_token_ms: Option<i64>,
    pub timing_source: Option<TimingSource>,
}

#[derive(Debug, Clone, Default)]
struct Bucket {
    request_count: u64,
    tokens: u64,
    cost_usd: f64,
    priced_request_count: u64,
    unpriced_request_count: u64,
    cache_read_tokens: u64,
    cacheable_input_tokens: u64,
    speed_output_tokens: u64,
    speed_latency_ms: u64,
    native_first_tokens: Vec<i64>,
    estimated_first_tokens: Vec<i64>,
}

impl Bucket {
    fn observe(&mut self, row: &StatsObservation<'_>, tokens: u64) {
        self.request_count += 1;
        self.tokens = self.tokens.saturating_add(tokens);
        match row.cost_usd {
            Some(cost_usd) => {
                self.cost_usd += cost_usd;
                self.priced_request_count += 1;
            }
            None => self.unpriced_request_count += 1,
        }
        self.cache_read_tokens = self.cache_read_tokens.saturating_add(row.cache_read);
        self.cacheable_input_tokens = self
            .cacheable_input_tokens
            .saturating_add(row.input)
            .saturating_add(row.cache_creation)
            .saturating_add(row.cache_read);
        if is_speed_eligible(row.status_code, row.output, row.latency_ms) {
            self.speed_output_tokens = self.speed_output_tokens.saturating_add(row.output);
            if let Some(latency_ms) = row.latency_ms {
                self.speed_latency_ms = self
                    .speed_latency_ms
                    .saturating_add(u64::try_from(latency_ms).unwrap_or(0));
            }
        }
        let first_token = row
            .first_token_ms
            .filter(|value| (200..300).contains(&row.status_code) && *value > 0);
        if let Some(first_token_ms) = first_token {
            match row.timing_source {
                Some(TimingSource::Native) => self.native_first_tokens.push(first_token_ms),
                Some(TimingSource::Estimated) => self.estimated_first_tokens.push(first_token_ms),
                None => {}
            }
        }
    }

    fn finish(self) -> BucketSummary {
        let native_sample_count = self.native_first_tokens.len() as u64;
        let estimated_sample_count = self.estimated_first_tokens.len() as u64;
        BucketSummary {
            request_count: self.request_count,
            tokens: self.tokens,
            cost_usd: self.cost_usd,
            priced_request_count: self.priced_request_count,
            unpriced_request_count: self.unpriced_request_count,
            cache_read_tokens: self.cache_read_tokens,
            cacheable_input_tokens: self.cacheable_input_tokens,
            speed_output_tokens: self.speed_output_tokens,
            speed_latency_ms: self.speed_latency_ms,
            native_first_token_median_ms: median_ms(&self.native_first_tokens),
            native_first_token_sample_count: native_sample_count,
            estimated_first_token_median_ms: median_ms(&self.estimated_first_tokens),
            estimated_first_token_sample_count: estimated_sample_count,
        }
    }
}

struct BucketSummary {
    request_count: u64,
    tokens: u64,
    cost_usd: f64,
    priced_request_count: u64,
    unpriced_request_count: u64,
    cache_read_tokens: u64,
    cacheable_input_tokens: u64,
    speed_output_tokens: u64,
    speed_latency_ms: u64,
    native_first_token_median_ms: Option<i64>,
    native_first_token_sample_count: u64,
    estimated_first_token_median_ms: Option<i64>,
    estimated_first_token_sample_count: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderStatRow {
    pub agent_id: String,
    pub provider_id: Option<String>,
    pub request_count: u64,
    pub tokens: u64,
    pub cost_usd: f64,
    pub priced_request_count: u64,
    pub unpriced_request_count: u64,
    pub cache_read_tokens: u64,
    pub cacheable_input_tokens: u64,
    pub speed_output_tokens: u64,
    pub speed_latency_ms: u64,
    pub native_first_token_median_ms: Option<i64>,
    pub native_first_token_sample_count: u64,
    pub estimated_first_token_median_ms: Option<i64>,
    pub estimated_first_token_sample_count: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelStatRow {
    pub model: Option<String>,
    pub request_count: u64,
    pub tokens: u64,
    pub cost_usd: f64,
    pub priced_request_count: u64,
    pub unpriced_request_count: u64,
    pub cache_read_tokens: u64,
    pub cacheable_input_tokens: u64,
    pub speed_output_tokens: u64,
    pub speed_latency_ms: u64,
    pub native_first_token_median_ms: Option<i64>,
    pub native_first_token_sample_count: u64,
    pub estimated_first_token_median_ms: Option<i64>,
    pub estimated_first_token_sample_count: u64,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct RequestLogStats {
    pub providers: Vec<ProviderStatRow>,
    pub models: Vec<ModelStatRow>,
}

impl ProviderStatRow {
    fn from_summary(agent_id: String, provider_id: Option<String>, summary: BucketSummary) -> Self {
        Self {
            agent_id,
            provider_id,
            request_count: summary.request_count,
            tokens: summary.tokens,
            cost_usd: summary.cost_usd,
            priced_request_count: summary.priced_request_count,
            unpriced_request_count: summary.unpriced_request_count,
            cache_read_tokens: summary.cache_read_tokens,
            cacheable_input_tokens: summary.cacheable_input_tokens,
            speed_output_tokens: summary.speed_output_tokens,
            speed_latency_ms: summary.speed_latency_ms,
            native_first_token_median_ms: summary.native_first_token_median_ms,
            native_first_token_sample_count: summary.native_first_token_sample_count,
            estimated_first_token_median_ms: summary.estimated_first_token_median_ms,
            estimated_first_token_sample_count: summary.estimated_first_token_sample_count,
        }
    }
}

impl ModelStatRow {
    fn from_summary(model: Option<String>, summary: BucketSummary) -> Self {
        Self {
            model,
            request_count: summary.request_count,
            tokens: summary.tokens,
            cost_usd: summary.cost_usd,
            priced_request_count: summary.priced_request_count,
            unpriced_request_count: summary.unpriced_request_count,
            cache_read_tokens: summary.cache_read_tokens,
            cacheable_input_tokens: summary.cacheable_input_tokens,
            speed_output_tokens: summary.speed_output_tokens,
            speed_latency_ms: summary.speed_latency_ms,
            native_first_token_median_ms: summary.native_first_token_median_ms,
            native_first_token_sample_count: summary.native_first_token_sample_count,
            estimated_first_token_median_ms: summary.estimated_first_token_median_ms,
            estimated_first_token_sample_count: summary.estimated_first_token_sample_count,
        }
    }
}

/// Summary fields that are additive with provider/model totals.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub(crate) struct RequestLogSummaryStats {
    pub total: u64,
    pub tokens: u64,
    pub cost_usd: f64,
    pub avg_tokens: u64,
    pub priced_request_count: u64,
    pub unpriced_request_count: u64,
}

/// Single-pass accumulator: every observed row increments exactly one provider
/// bucket, one model bucket and the summary counters, which by construction
/// preserves `sum(providers) == sum(models) == summary` for additive fields.
#[derive(Debug, Default)]
pub(crate) struct RequestLogStatsAccumulator {
    total: u64,
    tokens: u64,
    cost_usd: f64,
    priced_request_count: u64,
    unpriced_request_count: u64,
    providers: HashMap<(String, Option<String>), Bucket>,
    models: HashMap<Option<String>, Bucket>,
}

impl RequestLogStatsAccumulator {
    pub(crate) fn new() -> Self {
        Self::default()
    }

    pub(crate) fn observe(&mut self, row: StatsObservation<'_>) {
        let tokens = row
            .input
            .saturating_add(row.output)
            .saturating_add(row.cache_read)
            .saturating_add(row.cache_creation);
        self.total += 1;
        self.tokens = self.tokens.saturating_add(tokens);
        match row.cost_usd {
            Some(cost_usd) => {
                self.cost_usd += cost_usd;
                self.priced_request_count += 1;
            }
            None => self.unpriced_request_count += 1,
        }
        let provider_key = (row.agent_id.to_owned(), row.provider_id.map(str::to_owned));
        self.providers
            .entry(provider_key)
            .or_default()
            .observe(&row, tokens);
        let model_key = effective_model_key(row.pricing_model, row.model, row.raw_model);
        self.models
            .entry(model_key)
            .or_default()
            .observe(&row, tokens);
    }

    pub(crate) fn finish(self) -> (RequestLogSummaryStats, RequestLogStats) {
        let summary = RequestLogSummaryStats {
            total: self.total,
            tokens: self.tokens,
            cost_usd: self.cost_usd,
            avg_tokens: self.tokens.checked_div(self.total).unwrap_or(0),
            priced_request_count: self.priced_request_count,
            unpriced_request_count: self.unpriced_request_count,
        };
        let mut providers: Vec<ProviderStatRow> = self
            .providers
            .into_iter()
            .map(|((agent_id, provider_id), bucket)| {
                ProviderStatRow::from_summary(agent_id, provider_id, bucket.finish())
            })
            .collect();
        providers.sort_by(|left, right| {
            right
                .request_count
                .cmp(&left.request_count)
                .then_with(|| left.agent_id.cmp(&right.agent_id))
                .then_with(|| {
                    provider_order_key(&left.provider_id)
                        .cmp(provider_order_key(&right.provider_id))
                })
        });
        let mut models: Vec<ModelStatRow> = self
            .models
            .into_iter()
            .map(|(model, bucket)| ModelStatRow::from_summary(model, bucket.finish()))
            .collect();
        models.sort_by(|left, right| {
            right
                .request_count
                .cmp(&left.request_count)
                .then_with(|| model_order_key(&left.model).cmp(model_order_key(&right.model)))
        });
        (summary, RequestLogStats { providers, models })
    }
}

fn provider_order_key(provider_id: &Option<String>) -> &str {
    provider_id.as_deref().unwrap_or("")
}

fn model_order_key(model: &Option<String>) -> &str {
    model.as_deref().unwrap_or("")
}

/// Integer-millisecond median with downward rounding for even counts
/// (design/17 §4.2.4): odd -> `samples[n / 2]`, even ->
/// `lower + (upper - lower) / 2`.
pub(crate) fn median_ms(samples: &[i64]) -> Option<i64> {
    if samples.is_empty() {
        return None;
    }
    let mut sorted = samples.to_vec();
    sorted.sort_unstable();
    let len = sorted.len();
    if len % 2 == 1 {
        Some(sorted[len / 2])
    } else {
        let lower = sorted[len / 2 - 1];
        let upper = sorted[len / 2];
        Some(lower + (upper - lower) / 2)
    }
}
