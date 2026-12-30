#![deny(unsafe_code)]

//! Request-log upsert merge and retention pruning (C053 split).

use collector_domain::{normalize_provider_id, TimingSource};
use rusqlite::params;

use crate::error::RequestLogError;
use crate::schema::RequestLogEntry;
use crate::store::RequestLogStore;
use crate::sync::{SyncStamp, SyncUpdate};

/// Row counts from one [`RequestLogStore::merge`] (design/14 §3.5.6).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct MergeOutcome {
    /// Rows inserted or actually updated; unchanged replays are not counted.
    pub written: usize,
    /// Rows older than the cutoff that were deleted.
    pub pruned: usize,
}

impl RequestLogStore {
    /// Merge one scan's entries, then prune detail older than `cutoff`.
    ///
    /// Token counters never shrink; a rewritten response can only grow. Cost and
    /// `pricing_model` follow the current price table whenever the replayed row
    /// covers the stored tokens (C249), so request-log totals stay consistent
    /// with the aggregate artifact, which prices its buckets on every run; a
    /// partial replay can only fill a missing cost. The `WHERE` guard mirrors
    /// the `SET` list so a replayed, unchanged row is not rewritten.
    ///
    /// `provider_id` is defensively normalized here again (design/17 §4.2.1) so
    /// no direct caller can persist URL/path/credential-like strings; a new
    /// non-empty value overwrites, while NULL never clears a stored value.
    pub fn merge(
        &mut self,
        entries: &[RequestLogEntry],
        cutoff: i64,
    ) -> Result<MergeOutcome, RequestLogError> {
        self.merge_synced(entries, cutoff, None)
    }

    /// [`Self::merge`] plus the per-source revisions those entries bring the
    /// store to, committed in the same transaction (C317).
    pub fn merge_synced(
        &mut self,
        entries: &[RequestLogEntry],
        cutoff: i64,
        sync: Option<(&SyncStamp, &[SyncUpdate])>,
    ) -> Result<MergeOutcome, RequestLogError> {
        // C257: WAL 下 DEFERRED 事务的读升级写会绕过 busy_timeout 直接 SQLITE_BUSY。
        let transaction = self
            .connection
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
        let mut written = 0;
        {
            let mut statement = transaction.prepare_cached(&merge_sql())?;
            for entry in entries {
                let provider_id = entry.provider_id.as_deref().and_then(normalize_provider_id);
                written += statement.execute(params![
                    entry.agent_id,
                    entry.request_key,
                    entry.occurred_at,
                    entry.model,
                    entry.raw_model,
                    provider_id,
                    entry.project,
                    entry.input as i64,
                    entry.output as i64,
                    entry.cache_read as i64,
                    entry.cache_creation as i64,
                    entry.cache_creation_1h as i64,
                    entry.cost_usd,
                    entry.pricing_model,
                    entry.status_code as i64,
                    entry.fidelity,
                    entry.latency_ms,
                    entry.first_token_ms,
                    entry.timing_source.map(TimingSource::as_str),
                ])?;
            }
        }
        let pruned =
            transaction.execute("DELETE FROM request_log WHERE occurred_at < ?1", [cutoff])?;
        if let Some((stamp, updates)) = sync {
            crate::sync::apply(&transaction, stamp, updates)?;
        }
        transaction.commit()?;
        // C257/C286: -wal/-shm 可能在本轮写入时重建，权限随之漂移；写后经 collector-sqlite 重新收紧。
        collector_sqlite::restrict_sidecar_files(&self.connection);
        Ok(MergeOutcome { written, pruned })
    }
}

/// Upsert used by [`RequestLogStore::merge`]. `COVERS` holds when the replayed
/// row has at least the stored tokens in every column, i.e. it describes the
/// same (or a more complete) response, so its cost reflects the merged row.
fn merge_sql() -> String {
    const COVERS: &str = "excluded.input >= request_log.input
        AND excluded.output >= request_log.output
        AND excluded.cache_read >= request_log.cache_read
        AND excluded.cache_creation >= request_log.cache_creation
        AND excluded.cache_creation_1h >= request_log.cache_creation_1h";
    const NEW_TIMING: &str =
        "excluded.latency_ms IS NOT NULL AND excluded.timing_source IS NOT NULL";
    const TIMING_ALLOWED: &str =
        "NOT (request_log.timing_source IS 'native' AND excluded.timing_source IS 'estimated')";
    format!(
        "INSERT INTO request_log (
            agent_id, request_key, occurred_at, model, raw_model, provider_id, project,
            input, output, cache_read, cache_creation, cache_creation_1h,
            cost_usd, pricing_model, status_code, fidelity, latency_ms, first_token_ms, timing_source
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19)
        ON CONFLICT(agent_id, request_key) DO UPDATE SET
            occurred_at = CASE
                WHEN {COVERS} THEN excluded.occurred_at
                ELSE request_log.occurred_at
            END,
            input = MAX(request_log.input, excluded.input),
            output = MAX(request_log.output, excluded.output),
            cache_read = MAX(request_log.cache_read, excluded.cache_read),
            cache_creation = MAX(request_log.cache_creation, excluded.cache_creation),
            cache_creation_1h = MAX(request_log.cache_creation_1h, excluded.cache_creation_1h),
            cost_usd = CASE
                WHEN {COVERS} THEN excluded.cost_usd
                WHEN request_log.cost_usd IS NULL THEN excluded.cost_usd
                ELSE request_log.cost_usd
            END,
            pricing_model = CASE
                WHEN {COVERS} THEN excluded.pricing_model
                WHEN request_log.cost_usd IS NULL THEN excluded.pricing_model
                ELSE request_log.pricing_model
            END,
            model = COALESCE(excluded.model, request_log.model),
            raw_model = COALESCE(excluded.raw_model, request_log.raw_model),
            provider_id = COALESCE(excluded.provider_id, request_log.provider_id),
            project = COALESCE(excluded.project, request_log.project),
            status_code = CASE
                WHEN excluded.status_code = 200 THEN 200
                ELSE request_log.status_code
            END,
            fidelity = excluded.fidelity,
            latency_ms = CASE
                WHEN {NEW_TIMING} AND request_log.latency_ms IS NULL THEN excluded.latency_ms
                WHEN {NEW_TIMING} AND {COVERS} AND {TIMING_ALLOWED} THEN excluded.latency_ms
                ELSE request_log.latency_ms
            END,
            first_token_ms = CASE
                WHEN {NEW_TIMING} AND request_log.latency_ms IS NULL THEN excluded.first_token_ms
                WHEN {NEW_TIMING} AND {COVERS} AND {TIMING_ALLOWED} THEN
                    CASE
                        WHEN request_log.timing_source IS NULL
                            OR request_log.timing_source IS NOT excluded.timing_source
                        THEN excluded.first_token_ms
                        ELSE COALESCE(excluded.first_token_ms, request_log.first_token_ms)
                    END
                ELSE request_log.first_token_ms
            END,
            timing_source = CASE
                WHEN {NEW_TIMING} AND request_log.latency_ms IS NULL THEN excluded.timing_source
                WHEN {NEW_TIMING} AND {COVERS} AND {TIMING_ALLOWED} THEN excluded.timing_source
                ELSE request_log.timing_source
            END
        WHERE excluded.input > request_log.input
            OR excluded.output > request_log.output
            OR excluded.cache_read > request_log.cache_read
            OR excluded.cache_creation > request_log.cache_creation
            OR excluded.cache_creation_1h > request_log.cache_creation_1h
            OR (({COVERS})
                AND (excluded.occurred_at IS NOT request_log.occurred_at
                    OR excluded.cost_usd IS NOT request_log.cost_usd
                    OR excluded.pricing_model IS NOT request_log.pricing_model))
            OR (request_log.cost_usd IS NULL AND excluded.cost_usd IS NOT NULL)
            OR (excluded.model IS NOT NULL AND excluded.model IS NOT request_log.model)
            OR (excluded.raw_model IS NOT NULL AND excluded.raw_model IS NOT request_log.raw_model)
            OR (excluded.provider_id IS NOT NULL AND excluded.provider_id IS NOT request_log.provider_id)
            OR (excluded.project IS NOT NULL AND excluded.project IS NOT request_log.project)
            OR (excluded.status_code = 200 AND request_log.status_code <> 200)
            OR excluded.fidelity IS NOT request_log.fidelity
            OR (
                {NEW_TIMING}
                AND (
                    (
                        request_log.latency_ms IS NULL
                        AND (
                            excluded.latency_ms IS NOT request_log.latency_ms
                            OR excluded.first_token_ms IS NOT request_log.first_token_ms
                            OR excluded.timing_source IS NOT request_log.timing_source
                        )
                    )
                    OR (
                        {COVERS}
                        AND {TIMING_ALLOWED}
                        AND (
                            excluded.latency_ms IS NOT request_log.latency_ms
                            OR excluded.timing_source IS NOT request_log.timing_source
                            OR (
                                request_log.timing_source IS NULL
                                OR request_log.timing_source IS NOT excluded.timing_source
                            )
                            OR (
                                request_log.timing_source IS NOT NULL
                                AND excluded.first_token_ms IS NOT NULL
                                AND excluded.first_token_ms IS NOT request_log.first_token_ms
                            )
                        )
                    )
                )
            )"
    )
}
