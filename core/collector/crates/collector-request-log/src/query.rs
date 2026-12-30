#![deny(unsafe_code)]

//! Read-only request-log queries: one WAL snapshot, three SQL statements and
//! one streaming pass producing summary plus provider/model statistics
//! (design/17 §4.2.5).

use collector_domain::{is_speed_eligible, TimingSource};
use rusqlite::{params, params_from_iter, types::Value};
use std::collections::HashMap;

use crate::error::RequestLogError;
use crate::schema::{RequestLogEntry, LEGACY_SCHEMA_VERSION_V1, SCHEMA_VERSION};
use crate::stats::{RequestLogStats, RequestLogStatsAccumulator, StatsObservation};
use crate::store::RequestLogStore;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ModelSpeedAggregate {
    pub output_tokens: u64,
    pub latency_ms: u64,
}

/// C340 (P0-04): 供历史台账升级期核验跨日/跨月重复入账的只读请求级证据（在本轮 request_log 更新前读取）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PriorRequestSnapshot {
    pub request_key: String,
    pub occurred_at: i64,
    pub model: Option<String>,
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_creation: u64,
    pub cache_creation_1h: u64,
}

#[derive(Debug, Clone, Default)]
pub struct RequestLogFilter {
    pub start: i64,
    pub end: i64,
    pub agent_ids: Vec<String>,
    pub model: Option<String>,
    pub status: Option<u16>,
    pub page: u32,
    pub page_size: u32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct RequestLogPage {
    pub total: u64,
    /// Sum of the four normalized token buckets over the filtered set.
    pub tokens: u64,
    /// Sum of priced rows over the filtered set; unpriced rows contribute 0.
    pub cost_usd: f64,
    pub avg_tokens: u64,
    pub priced_request_count: u64,
    pub unpriced_request_count: u64,
    /// Distinct models present in the filtered set, for the UI model menu.
    pub models: Vec<String>,
    /// Provider/model aggregates from the same single-pass scan.
    pub stats: RequestLogStats,
    pub entries: Vec<RequestLogEntry>,
}

impl RequestLogStore {
    pub fn query(&self, filter: &RequestLogFilter) -> Result<RequestLogPage, RequestLogError> {
        let (where_clause, values) = filter_clause(filter, true);
        let provider_id_select = if self.schema_version == SCHEMA_VERSION {
            "provider_id"
        } else {
            "NULL AS provider_id"
        };
        let timing_source_select = if self.schema_version == LEGACY_SCHEMA_VERSION_V1 {
            "NULL AS timing_source"
        } else {
            "timing_source"
        };
        // C257: 汇总 / 分页 / 分面必须来自同一 WAL 快照，避免并发写入导致跨查询不一致。
        let transaction = self.connection.unchecked_transaction()?;

        // SQL 1: single streaming scan drives summary + provider/model aggregates.
        let mut accumulator = RequestLogStatsAccumulator::new();
        {
            let mut statement = transaction.prepare(&format!(
                "SELECT agent_id, {provider_id_select}, pricing_model, model, raw_model,
                        input, output, cache_read, cache_creation, cost_usd,
                        status_code, latency_ms, first_token_ms, {timing_source_select}
                 FROM request_log WHERE {where_clause}"
            ))?;
            let mut rows = statement.query(params_from_iter(values.iter()))?;
            while let Some(row) = rows.next()? {
                let agent_id: String = row.get(0)?;
                let provider_id: Option<String> = row.get(1)?;
                let pricing_model: Option<String> = row.get(2)?;
                let model: Option<String> = row.get(3)?;
                let raw_model: Option<String> = row.get(4)?;
                let input = row.get::<_, i64>(5)?.max(0) as u64;
                let output = row.get::<_, i64>(6)?.max(0) as u64;
                let cache_read = row.get::<_, i64>(7)?.max(0) as u64;
                let cache_creation = row.get::<_, i64>(8)?.max(0) as u64;
                let cost_usd: Option<f64> = row.get(9)?;
                let status_code = u16::try_from(row.get::<_, i64>(10)?).unwrap_or(200);
                let latency_ms: Option<i64> = row.get(11)?;
                let first_token_ms: Option<i64> = row.get(12)?;
                let timing_source = parse_timing_source(row.get(13)?);
                accumulator.observe(StatsObservation {
                    agent_id: &agent_id,
                    provider_id: provider_id.as_deref(),
                    pricing_model: pricing_model.as_deref(),
                    model: model.as_deref(),
                    raw_model: raw_model.as_deref(),
                    input,
                    output,
                    cache_read,
                    cache_creation,
                    cost_usd,
                    status_code,
                    latency_ms,
                    first_token_ms,
                    timing_source,
                });
            }
        }
        let (summary, stats) = accumulator.finish();

        // SQL 2: paginated detail rows from the same snapshot.
        let page_size = filter.page_size.clamp(1, 200) as i64;
        let page = filter.page.min(1000) as i64;
        let mut page_values = values;
        page_values.push(Value::Integer(page_size));
        page_values.push(Value::Integer(page * page_size));
        let entries = {
            let mut statement = transaction.prepare(&format!(
                "SELECT agent_id, request_key, occurred_at, model, raw_model, {provider_id_select}, project,
                        input, output, cache_read, cache_creation, cache_creation_1h,
                        cost_usd, pricing_model, status_code, fidelity, latency_ms, first_token_ms,
                        {timing_source_select}
                 FROM request_log WHERE {where_clause}
                 ORDER BY occurred_at DESC, request_key ASC
                 LIMIT ? OFFSET ?"
            ))?;
            let rows = statement
                .query_map(params_from_iter(page_values), row_to_entry)?
                .collect::<Result<Vec<_>, _>>()?;
            rows
        };

        // SQL 3: model menu facet; keeps the agent/status filters but drops model.
        let (facet_clause, facet_values) = filter_clause(filter, false);
        let models = {
            let mut models_statement = transaction.prepare(&format!(
                "SELECT DISTINCT model FROM request_log
                 WHERE {facet_clause} AND model IS NOT NULL
                 ORDER BY model ASC LIMIT 256"
            ))?;
            let rows = models_statement
                .query_map(params_from_iter(facet_values), |row| row.get(0))?
                .collect::<Result<Vec<String>, _>>()?;
            rows
        };
        transaction.commit()?;

        Ok(RequestLogPage {
            total: summary.total,
            tokens: summary.tokens,
            cost_usd: summary.cost_usd,
            avg_tokens: summary.avg_tokens,
            priced_request_count: summary.priced_request_count,
            unpriced_request_count: summary.unpriced_request_count,
            models,
            stats,
            entries,
        })
    }

    /// 按 `(agent_id, lowercased_model)` 聚合时间窗口内达标请求的输出速率分子分母 (C334)。
    /// 门槛与 `RequestLogStatsAccumulator` 完全一致 (`is_speed_eligible`)。
    pub fn model_speed_aggregates(
        &self,
        start_ms: i64,
        end_ms: i64,
    ) -> Result<HashMap<(String, String), ModelSpeedAggregate>, RequestLogError> {
        let mut statement = self.connection.prepare(
            "SELECT agent_id, model, raw_model, output, latency_ms, status_code
             FROM request_log
             WHERE occurred_at >= ?1 AND occurred_at <= ?2
               AND latency_ms IS NOT NULL",
        )?;
        let mut rows = statement.query(params![start_ms, end_ms])?;
        let mut aggregates: HashMap<(String, String), ModelSpeedAggregate> = HashMap::new();
        while let Some(row) = rows.next()? {
            let agent_id: String = row.get(0)?;
            let model: Option<String> = row.get(1)?;
            let raw_model: Option<String> = row.get(2)?;
            let output = row.get::<_, i64>(3)?.max(0) as u64;
            let latency_ms: Option<i64> = row.get(4)?;
            let status_code = u16::try_from(row.get::<_, i64>(5)?).unwrap_or(200);
            if !is_speed_eligible(status_code, output, latency_ms) {
                continue;
            }
            let Some(latency) = latency_ms.and_then(|v| u64::try_from(v).ok()) else {
                continue;
            };
            let model_key = [model.as_deref(), raw_model.as_deref()]
                .into_iter()
                .flatten()
                .map(str::trim)
                .find(|value| !value.is_empty())
                .map(str::to_ascii_lowercase);
            let Some(model_key) = model_key else {
                continue;
            };
            let entry = aggregates.entry((agent_id, model_key)).or_default();
            entry.output_tokens = entry.output_tokens.saturating_add(output);
            entry.latency_ms = entry.latency_ms.saturating_add(latency);
        }
        Ok(aggregates)
    }

    /// C340 (P0-04): 在本轮 `request_log` 更新之前，只读提取指定来源在 `[min_occurred_at, max_occurred_at]`
    /// 时间窗内以及给定 `request_keys` 集合对应的既有请求行，用于精确核验旧版跨日/跨月重复入账。
    pub fn prior_requests_for_reconcile(
        &self,
        agent_id: &str,
        request_keys: &[String],
        min_occurred_at: i64,
        max_occurred_at: i64,
    ) -> Result<Vec<PriorRequestSnapshot>, RequestLogError> {
        let mut values = vec![
            Value::Text(agent_id.to_owned()),
            Value::Integer(min_occurred_at),
            Value::Integer(max_occurred_at),
        ];
        let sql = if request_keys.is_empty() {
            "SELECT request_key, occurred_at, model, input, output, cache_read, cache_creation, cache_creation_1h
             FROM request_log
             WHERE agent_id = ?1 AND occurred_at >= ?2 AND occurred_at <= ?3"
                .to_owned()
        } else {
            let placeholders = vec!["?"; request_keys.len()].join(", ");
            values.extend(request_keys.iter().cloned().map(Value::Text));
            format!(
                "SELECT request_key, occurred_at, model, input, output, cache_read, cache_creation, cache_creation_1h
                 FROM request_log
                 WHERE agent_id = ?1 AND ((occurred_at >= ?2 AND occurred_at <= ?3) OR request_key IN ({placeholders}))"
            )
        };
        let mut statement = self.connection.prepare(&sql)?;
        let mut rows = statement.query(params_from_iter(values.iter()))?;
        let mut out = Vec::new();
        while let Some(row) = rows.next()? {
            out.push(PriorRequestSnapshot {
                request_key: row.get(0)?,
                occurred_at: row.get(1)?,
                model: row.get(2)?,
                input: row.get::<_, i64>(3)?.max(0) as u64,
                output: row.get::<_, i64>(4)?.max(0) as u64,
                cache_read: row.get::<_, i64>(5)?.max(0) as u64,
                cache_creation: row.get::<_, i64>(6)?.max(0) as u64,
                cache_creation_1h: row.get::<_, i64>(7)?.max(0) as u64,
            });
        }
        Ok(out)
    }
}

/// Parameterized `WHERE` body for a filter; `include_model` is false for the
/// model facet so the menu keeps listing alternatives to the selected model.
fn filter_clause(filter: &RequestLogFilter, include_model: bool) -> (String, Vec<Value>) {
    let mut clauses = vec!["occurred_at >= ?".to_owned(), "occurred_at <= ?".to_owned()];
    let mut values = vec![Value::Integer(filter.start), Value::Integer(filter.end)];
    if !filter.agent_ids.is_empty() {
        let placeholders = vec!["?"; filter.agent_ids.len()].join(", ");
        clauses.push(format!("agent_id IN ({placeholders})"));
        values.extend(filter.agent_ids.iter().cloned().map(Value::Text));
    }
    if include_model {
        if let Some(model) = filter.model.as_ref().filter(|model| !model.is_empty()) {
            clauses.push("model = ?".to_owned());
            values.push(Value::Text(model.clone()));
        }
    }
    if let Some(status) = filter.status {
        clauses.push("status_code = ?".to_owned());
        values.push(Value::Integer(i64::from(status)));
    }
    (clauses.join(" AND "), values)
}

fn parse_timing_source(value: Option<String>) -> Option<TimingSource> {
    value.as_deref().and_then(TimingSource::parse)
}

fn row_to_entry(row: &rusqlite::Row<'_>) -> rusqlite::Result<RequestLogEntry> {
    Ok(RequestLogEntry {
        agent_id: row.get(0)?,
        request_key: row.get(1)?,
        occurred_at: row.get(2)?,
        model: row.get(3)?,
        raw_model: row.get(4)?,
        provider_id: row.get(5)?,
        project: row.get(6)?,
        input: row.get::<_, i64>(7)?.max(0) as u64,
        output: row.get::<_, i64>(8)?.max(0) as u64,
        cache_read: row.get::<_, i64>(9)?.max(0) as u64,
        cache_creation: row.get::<_, i64>(10)?.max(0) as u64,
        cache_creation_1h: row.get::<_, i64>(11)?.max(0) as u64,
        cost_usd: row.get(12)?,
        pricing_model: row.get(13)?,
        status_code: u16::try_from(row.get::<_, i64>(14)?).unwrap_or(200),
        fidelity: row.get(15)?,
        latency_ms: row.get(16)?,
        first_token_ms: row.get(17)?,
        timing_source: parse_timing_source(row.get(18)?),
    })
}
