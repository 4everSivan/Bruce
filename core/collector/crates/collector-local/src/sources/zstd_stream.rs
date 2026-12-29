//! 单帧 zstd 会话文件的流式解码 (C323)。
//!
//! Codex 会把较早的 rollout 压缩为 `.jsonl.zst`: 整个文件是一个 zstd 帧 (实测窗口 2 MiB、
//! 解压后单帧可达上百 MB)。这里逐块解码并随时取出, 驻留内存约为窗口 + 一块, 与文件大小
//! 无关; 不复用 dsh 的 `MultiFrameReader` —— 它为逐帧隔离会把整帧解进内存, 并以 8 MiB 封顶。

use super::READ_BUFFER_BYTES;
use ruzstd::frame_decoder::BlockDecodingStrategy;
use ruzstd::FrameDecoder;
use std::fs::File;
use std::io::{self, BufRead, BufReader, Read};
use std::path::Path;

/// 压缩会话的文件名后缀。
pub(super) const COMPRESSED_JSONL_SUFFIX: &str = ".jsonl.zst";

/// 单个文件的解压上限: 正常会话远小于此, 只用于挡住解压炸弹。
const MAX_DECOMPRESSED_BYTES: u64 = 2 * 1024 * 1024 * 1024;

pub(super) fn is_compressed_jsonl(path: &Path) -> bool {
    path.file_name()
        .and_then(|name| name.to_str())
        .is_some_and(|name| name.ends_with(COMPRESSED_JSONL_SUFFIX))
}

/// 打开会话文件为行读取器: `.jsonl.zst` 走流式解码, 其余按未压缩 JSONL 读。
pub(super) fn open_jsonl_reader(path: &Path) -> io::Result<Box<dyn BufRead>> {
    let source = BufReader::with_capacity(READ_BUFFER_BYTES, File::open(path)?);
    if !is_compressed_jsonl(path) {
        return Ok(Box::new(source));
    }
    Ok(Box::new(BufReader::with_capacity(
        READ_BUFFER_BYTES,
        ZstdStreamReader::new(source, MAX_DECOMPRESSED_BYTES),
    )))
}

/// 依次解码串接的 zstd 帧。任何损坏、截断或超限都上报 `InvalidData`: 调用方按「读取失败」
/// 处理整个文件 (沿用旧缓存或本轮不计入), 不会把解出一半的内容当成完整会话落盘。
struct ZstdStreamReader<R: BufRead> {
    source: R,
    frame: FrameDecoder,
    in_frame: bool,
    produced: u64,
    limit: u64,
}

impl<R: BufRead> ZstdStreamReader<R> {
    fn new(source: R, limit: u64) -> Self {
        Self {
            source,
            frame: FrameDecoder::new(),
            in_frame: false,
            produced: 0,
            limit,
        }
    }
}

impl<R: BufRead> Read for ZstdStreamReader<R> {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if out.is_empty() {
            return Ok(0);
        }
        loop {
            if self.in_frame {
                if self.frame.can_collect() > 0 {
                    let read = self.frame.read(out)?;
                    if read > 0 {
                        self.produced = self.produced.saturating_add(read as u64);
                        if self.produced > self.limit {
                            return Err(invalid("decompressed session exceeds the size limit"));
                        }
                        return Ok(read);
                    }
                }
                if self.frame.is_finished() {
                    self.in_frame = false;
                    continue;
                }
                self.frame
                    .decode_blocks(&mut self.source, BlockDecodingStrategy::UptoBlocks(1))
                    .map_err(|_| invalid("compressed session cannot be decoded"))?;
                continue;
            }
            if self.source.fill_buf()?.is_empty() {
                return Ok(0);
            }
            self.frame
                .init(&mut self.source)
                .map_err(|_| invalid("compressed session has an invalid frame header"))?;
            self.in_frame = true;
        }
    }
}

fn invalid(message: &'static str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

#[cfg(test)]
mod tests {
    use super::super::tests_dsh::zstd_raw_frame;
    use super::*;

    fn decode(bytes: &[u8], limit: u64) -> io::Result<Vec<u8>> {
        let mut out = Vec::new();
        ZstdStreamReader::new(bytes, limit).read_to_end(&mut out)?;
        Ok(out)
    }

    #[test]
    fn streams_a_frame_larger_than_its_window_and_concatenated_frames() {
        let large: Vec<u8> = (0..3 * 1024 * 1024_u32).map(|n| (n % 251) as u8).collect();
        let mut bytes = zstd_raw_frame(&large);
        bytes.extend_from_slice(&zstd_raw_frame(b"tail"));
        let decoded = decode(&bytes, u64::MAX).unwrap();
        assert_eq!(decoded.len(), large.len() + 4);
        assert_eq!(&decoded[..large.len()], large.as_slice());
        assert_eq!(&decoded[large.len()..], b"tail");
    }

    #[test]
    fn rejects_garbage_truncation_and_oversized_content() {
        assert!(decode(b"not a zstd stream", u64::MAX).is_err());
        let whole = zstd_raw_frame(&[b'x'; 4096]);
        assert!(decode(&whole[..whole.len() - 10], u64::MAX).is_err());
        assert!(decode(&whole, 1024).is_err());
        assert_eq!(decode(&whole, 4096).unwrap().len(), 4096);
        assert!(decode(&[], u64::MAX).unwrap().is_empty());
    }
}
