//! Shared primitives for the rebuildable scan store.
//!
//! 来源文件的身份、源根摘要与内容指纹; 持久化本身见 `scan_store` (C317)。

use super::sources::SourceScanError;
use collector_runtime::CancellationToken;
use sha2::{Digest, Sha256};
use std::fs::{self, File};
use std::io::{self, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

/// 文件物理身份 (dev, inode); 非 unix 平台回落 `(0, 0)` 表示不可用。
/// C269: JSONL / SQLite / codex / dsh / antigravity 共用同一份实现。
pub(crate) fn file_identity(metadata: &fs::Metadata) -> (u64, u64) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        (metadata.dev(), metadata.ino())
    }
    #[cfg(not(unix))]
    {
        let _ = metadata;
        (0, 0)
    }
}

/// 源根集合的稳定摘要: 同一缓存根下不同源根 (多实例 / 多根扫描) 的条目互不覆盖。
/// 根路径按字典序拼接后 SHA-256, 用作存储范围的后缀。
pub(crate) fn source_roots_digest(domain: &str, roots: &[PathBuf]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(domain.as_bytes());
    hasher.update([0u8]);
    let mut sorted: Vec<&PathBuf> = roots.iter().collect();
    sorted.sort();
    for root in sorted {
        hasher.update(root.to_string_lossy().as_bytes());
        hasher.update([0u8]);
    }
    format!("{:x}", hasher.finalize())
}

/// 缓存条目的读取结果: 缺失与损坏必须区分 —— 两者计入不同的统计
/// (`cache_corruptions` 只统计后者), 并共同触发重建。
pub(crate) enum CacheLoad<T> {
    Missing,
    Corrupt,
    Entry(Box<T>),
}

/// 指定字节区间的 SHA-256 (十六进制)。区间短于 `length` 时返回 `UnexpectedEof`,
/// 防止把被截断的文件当成完整指纹。
pub(crate) fn fingerprint_range(
    path: &Path,
    start: u64,
    length: u64,
    cancellation: &CancellationToken,
) -> Result<String, SourceScanError> {
    cancellation.check()?;
    let mut file = File::open(path)?;
    file.seek(SeekFrom::Start(start))?;
    let mut hasher = Sha256::new();
    let mut remaining = length;
    let mut buffer = [0u8; 8192];
    while remaining > 0 {
        cancellation.check()?;
        let requested = remaining.min(buffer.len() as u64) as usize;
        let read = file.read(&mut buffer[..requested])?;
        if read == 0 {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "fingerprint range exceeds file size",
            )
            .into());
        }
        hasher.update(&buffer[..read]);
        remaining -= read as u64;
    }
    Ok(format!("{:x}", hasher.finalize()))
}

/// 文件是否以换行结尾 (空文件视为是), 用于判定追加解析的安全偏移。
pub(crate) fn ends_with_newline(
    path: &Path,
    size: u64,
    cancellation: &CancellationToken,
) -> Result<bool, SourceScanError> {
    if size == 0 {
        return Ok(true);
    }
    cancellation.check()?;
    let mut file = File::open(path)?;
    file.seek(SeekFrom::Start(size - 1))?;
    let mut byte = [0u8; 1];
    file.read_exact(&mut byte)?;
    Ok(byte[0] == b'\n')
}

/// 头尾指纹: size 的 LE 字节 + 首 `chunk_bytes` + (size 超过一块时) 末 `chunk_bytes`
/// 的 SHA-256, 十六进制输出。代替全文件哈希做副本判等 —— GB 级 rollout 每轮刷新全量
/// 重读会让采集卡在分钟级; 指纹只读固定量字节。同头同尾同长但中段不同的极端构造会被
/// 误判为相同副本 (可接受: 仍只计一次用量, 不会重复计数)。
pub(crate) fn fingerprint_head_tail(
    path: &Path,
    size: u64,
    chunk_bytes: u64,
    cancellation: &CancellationToken,
) -> Result<String, SourceScanError> {
    cancellation.check()?;
    let mut file = File::open(path)?;
    let mut hasher = Sha256::new();
    hasher.update(size.to_le_bytes());
    let mut buffer = vec![0u8; chunk_bytes as usize];
    // 头部块 (整文件不足一块时即全部内容). C253: `read` 允许短读 (文件系统/网络卷),
    // 单次 read 会让同文件在不同轮次得到不同指纹，必须循环读满或读到 EOF。
    let mut head_len = 0usize;
    while head_len < buffer.len() {
        let read = io::Read::by_ref(&mut file).read(&mut buffer[head_len..])?;
        if read == 0 {
            break;
        }
        head_len += read;
    }
    hasher.update(&buffer[..head_len]);
    // 中段存在时直接 seek 到末块前读取, 不重读中段.
    if size > chunk_bytes {
        cancellation.check()?;
        file.seek(SeekFrom::Start(size - chunk_bytes))?;
        let mut tail = Vec::with_capacity(chunk_bytes as usize);
        io::Read::by_ref(&mut file)
            .take(chunk_bytes)
            .read_to_end(&mut tail)?;
        hasher.update(&tail);
    }
    cancellation.check()?;
    Ok(format!("{:x}", hasher.finalize()))
}
