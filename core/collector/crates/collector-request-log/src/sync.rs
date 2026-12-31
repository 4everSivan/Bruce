#![deny(unsafe_code)]

//! 每个来源已写入到哪个版本 (C317)。
//!
//! 与请求行同库、同事务提交: 进程在任意时刻中断, 或用户恢复旧库备份, 这里记录的版本都与库内
//! 行一致。来源下一轮给出的版本对不上时按全量重放处理, 幂等更新不会重复计数。

use rusqlite::{params, OptionalExtension, Transaction};
use std::collections::BTreeMap;

use crate::digest::RowDigest;
use crate::error::RequestLogError;
use crate::store::RequestLogStore;

/// 已写入行的计价与映射口径, 以及最近一次全量重放的本地日期。任一项不同即须全量重放。
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct SyncStamp {
    pub pricing: u64,
    pub mapping: u64,
    pub calibrated_on: String,
}

/// 一个来源本轮写入后的版本。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncUpdate {
    pub agent_id: String,
    /// 增量写入的起点版本; `None` 表示本轮写入的是全部行。
    pub base: Option<String>,
    /// 写入后的版本; `None` 表示来源本轮状态不确定, 下一轮须全量重放。
    pub revision: Option<String>,
    /// 来源给出全部行时的新摘要 (C315); 与上次相同或只给出增量时为 `None`, 保留原摘要。
    pub digest: Option<RowDigest>,
}

impl RequestLogStore {
    /// 口径与 `stamp` 相同的来源及其已写入版本。表不存在 (旧库) 时为空。
    pub fn synced_revisions(
        &self,
        stamp: &SyncStamp,
    ) -> Result<BTreeMap<String, String>, RequestLogError> {
        if !self.has_table("request_log_sync")? {
            return Ok(BTreeMap::new());
        }
        let mut statement = self.connection.prepare(
            "SELECT agent_id, revision FROM request_log_sync
             WHERE pricing = ?1 AND mapping = ?2 AND calibrated_on = ?3",
        )?;
        let rows = statement.query_map(
            params![
                stamp.pricing as i64,
                stamp.mapping as i64,
                stamp.calibrated_on
            ],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        Ok(rows.collect::<Result<_, _>>()?)
    }

    /// C340 (P0-04): 读取该来源最近一次写入 `request_log_sync` 的映射版本号；
    /// 表或行不存在（旧库）返回 `None`，用于严格区分原始旧版证据与升级后新建日志。
    pub fn agent_sync_mapping(&self, agent_id: &str) -> Result<Option<u64>, RequestLogError> {
        if !self.has_table("request_log_sync")? {
            return Ok(None);
        }
        let mapping: Option<i64> = self
            .connection
            .query_row(
                "SELECT mapping FROM request_log_sync WHERE agent_id = ?1",
                params![agent_id],
                |row| row.get(0),
            )
            .optional()?;
        Ok(mapping.and_then(|v| u64::try_from(v).ok()))
    }

    /// 旧库没有 C315 / C317 的表; 只读查询须先确认。
    pub(crate) fn has_table(&self, name: &str) -> Result<bool, RequestLogError> {
        let found = self
            .connection
            .query_row(
                "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1",
                [name],
                |_| Ok(()),
            )
            .optional()?;
        Ok(found.is_some())
    }
}

pub(crate) fn apply(
    transaction: &Transaction<'_>,
    stamp: &SyncStamp,
    updates: &[SyncUpdate],
) -> rusqlite::Result<()> {
    transaction.execute_batch(
        "CREATE TABLE IF NOT EXISTS request_log_sync (
             agent_id TEXT PRIMARY KEY,
             revision TEXT NOT NULL,
             pricing INTEGER NOT NULL,
             mapping INTEGER NOT NULL,
             calibrated_on TEXT NOT NULL
         );
         CREATE TABLE IF NOT EXISTS request_log_digest (
             agent_id TEXT PRIMARY KEY,
             rows BLOB NOT NULL
         );",
    )?;
    let (pricing, mapping) = (stamp.pricing as i64, stamp.mapping as i64);
    for update in updates {
        if let Some(digest) = &update.digest {
            crate::digest::save(transaction, &update.agent_id, digest)?;
        }
        let written = match (&update.revision, &update.base) {
            (None, _) => 0,
            (Some(revision), None) => transaction.execute(
                "INSERT INTO request_log_sync (agent_id, revision, pricing, mapping, calibrated_on)
                 VALUES (?1, ?2, ?3, ?4, ?5)
                 ON CONFLICT (agent_id) DO UPDATE SET
                     revision = excluded.revision, pricing = excluded.pricing,
                     mapping = excluded.mapping, calibrated_on = excluded.calibrated_on",
                params![
                    update.agent_id,
                    revision,
                    pricing,
                    mapping,
                    stamp.calibrated_on
                ],
            )?,
            // 起点已被别的进程改写, 或库在扫描期间被替换: 不能声称已写到新版本。
            (Some(revision), Some(base)) => transaction.execute(
                "UPDATE request_log_sync SET revision = ?2
                 WHERE agent_id = ?1 AND revision = ?3 AND pricing = ?4 AND mapping = ?5
                     AND calibrated_on = ?6",
                params![
                    update.agent_id,
                    revision,
                    base,
                    pricing,
                    mapping,
                    stamp.calibrated_on
                ],
            )?,
        };
        if written == 0 {
            transaction.execute(
                "DELETE FROM request_log_sync WHERE agent_id = ?1",
                [&update.agent_id],
            )?;
        }
    }
    Ok(())
}
