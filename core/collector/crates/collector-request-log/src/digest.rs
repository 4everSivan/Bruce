#![deny(unsafe_code)]

//! 已写入行的摘要 (C315): 来源给出全部行时, 只写与上次不同的行。
//!
//! 每个来源一条, 每个请求键 16 字节 (键与内容的 64 位散列), 与行同一事务提交。内容散列含
//! [`SyncStamp`], 因此价卡、映射或日期变化后没有一行能对上, 自然变成一次全量写入 (每日校准)。
//! 摘要只用来省写, 缺失、损坏或散列算法变化都只会多写, 而重复写入是幂等的。

use collector_domain::RequestRecord;
use rusqlite::{params, OptionalExtension, Transaction};
use std::collections::BTreeMap;
use std::hash::{DefaultHasher, Hash, Hasher};

use crate::error::RequestLogError;
use crate::store::RequestLogStore;
use crate::sync::SyncStamp;

const PAIR_BYTES: usize = 16;

/// 请求键散列 → 该键全部行的内容散列。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RowDigest(BTreeMap<u64, u64>);

fn hash_of(value: &impl Hash) -> u64 {
    let mut hasher = DefaultHasher::new();
    value.hash(&mut hasher);
    hasher.finish()
}

impl RowDigest {
    pub fn of(rows: &[RequestRecord], stamp: &SyncStamp) -> Self {
        let seed = hash_of(stamp);
        let mut digest = BTreeMap::new();
        for row in rows {
            // 同一键出现多次时按顺序折叠, 任一次变化都会让整组重写。
            let content = digest.entry(hash_of(&row.key)).or_insert(seed);
            *content = hash_of(&(*content, row));
        }
        Self(digest)
    }

    /// `rows` 中与 `previous` 不同的行; `self` 须由同一批行算得。
    pub fn changed<'a>(
        &self,
        previous: &Self,
        rows: &'a [RequestRecord],
    ) -> Vec<&'a RequestRecord> {
        let differs = |row: &&RequestRecord| {
            let key = hash_of(&row.key);
            self.0.get(&key) != previous.0.get(&key)
        };
        rows.iter().filter(differs).collect()
    }

    fn encode(&self) -> Vec<u8> {
        let mut bytes = Vec::with_capacity(self.0.len() * PAIR_BYTES);
        for (key, content) in &self.0 {
            bytes.extend_from_slice(&key.to_le_bytes());
            bytes.extend_from_slice(&content.to_le_bytes());
        }
        bytes
    }

    fn decode(bytes: &[u8]) -> Self {
        let word = |bytes: &[u8]| u64::from_le_bytes(bytes.try_into().unwrap_or_default());
        let (pairs, _) = bytes.as_chunks::<PAIR_BYTES>();
        let pairs = pairs
            .iter()
            .map(|pair| (word(&pair[..8]), word(&pair[8..])));
        Self(pairs.collect())
    }
}

impl RequestLogStore {
    /// 该来源上次写入的摘要; 没有时为空摘要, 即每一行都算变化。
    pub fn row_digest(&self, agent_id: &str) -> Result<RowDigest, RequestLogError> {
        if !self.has_table("request_log_digest")? {
            return Ok(RowDigest::default());
        }
        let bytes: Option<Vec<u8>> = self
            .connection
            .query_row(
                "SELECT rows FROM request_log_digest WHERE agent_id = ?1",
                [agent_id],
                |row| row.get(0),
            )
            .optional()?;
        Ok(bytes.map_or_else(RowDigest::default, |bytes| RowDigest::decode(&bytes)))
    }
}

pub(crate) fn save(
    transaction: &Transaction<'_>,
    agent_id: &str,
    digest: &RowDigest,
) -> rusqlite::Result<()> {
    transaction.execute(
        "INSERT INTO request_log_digest (agent_id, rows) VALUES (?1, ?2)
         ON CONFLICT (agent_id) DO UPDATE SET rows = excluded.rows",
        params![agent_id, digest.encode()],
    )?;
    Ok(())
}
