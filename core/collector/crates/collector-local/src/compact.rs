//! 统一存储的紧凑载荷编码 (C317)。
//!
//! 只服务可再生缓存: 整数变长编码, 字符串在单个载荷内驻留 (首次写原文, 之后写下标)。
//! 载荷格式由调用方的版本身份约束; 读取时任何越界、非法值或剩余字节都返回 `None`,
//! 由调用方按损坏重建。

use collector_domain::{RequestTiming, TimingSource};
use std::collections::HashMap;

#[derive(Default)]
pub(crate) struct Writer {
    bytes: Vec<u8>,
    names: HashMap<String, u64>,
}

impl Writer {
    pub(crate) fn number(&mut self, mut value: u64) {
        while value >= 0x80 {
            self.bytes.push(value as u8 | 0x80);
            value >>= 7;
        }
        self.bytes.push(value as u8);
    }

    /// 重复出现的名称 (模型、供应商、项目)。
    pub(crate) fn name(&mut self, value: &str) {
        if let Some(&index) = self.names.get(value) {
            self.number(index);
            return;
        }
        self.number(0);
        self.text(value);
        let index = self.names.len() as u64 + 1;
        self.names.insert(value.to_owned(), index);
    }

    /// 基本不重复的文本 (去重键、适配器状态)。
    pub(crate) fn text(&mut self, value: &str) {
        self.number(value.len() as u64);
        self.bytes.extend_from_slice(value.as_bytes());
    }

    pub(crate) fn fixed(&mut self, value: u128) {
        self.bytes.extend_from_slice(&value.to_be_bytes());
    }

    pub(crate) fn option<T>(&mut self, value: Option<T>, write: impl FnOnce(&mut Self, T)) {
        self.number(u64::from(value.is_some()));
        if let Some(value) = value {
            write(self, value);
        }
    }

    pub(crate) fn list<T: Compact>(&mut self, values: &[T]) {
        self.number(values.len() as u64);
        for value in values {
            value.write(self);
        }
    }
}

pub(crate) struct Reader<'a> {
    bytes: &'a [u8],
    names: Vec<String>,
}

impl<'a> Reader<'a> {
    fn take(&mut self, length: usize) -> Option<&'a [u8]> {
        if length > self.bytes.len() {
            return None;
        }
        let (head, tail) = self.bytes.split_at(length);
        self.bytes = tail;
        Some(head)
    }

    pub(crate) fn number(&mut self) -> Option<u64> {
        let mut value = 0u64;
        for shift in (0..64).step_by(7) {
            let byte = *self.take(1)?.first()?;
            let part = u64::from(byte & 0x7f);
            if part << shift >> shift != part {
                return None;
            }
            value |= part << shift;
            if byte & 0x80 == 0 {
                return Some(value);
            }
        }
        None
    }

    pub(crate) fn name(&mut self) -> Option<String> {
        match self.number()? {
            0 => {
                let value = self.text()?;
                self.names.push(value.clone());
                Some(value)
            }
            index => self.names.get(usize::try_from(index).ok()? - 1).cloned(),
        }
    }

    pub(crate) fn text(&mut self) -> Option<String> {
        let length = usize::try_from(self.number()?).ok()?;
        String::from_utf8(self.take(length)?.to_vec()).ok()
    }

    pub(crate) fn fixed(&mut self) -> Option<u128> {
        Some(u128::from_be_bytes(self.take(16)?.try_into().ok()?))
    }

    /// 外层 `None` 表示载荷损坏, 内层为值本身是否存在。
    pub(crate) fn option<T>(
        &mut self,
        read: impl FnOnce(&mut Self) -> Option<T>,
    ) -> Option<Option<T>> {
        match self.number()? {
            0 => Some(None),
            1 => read(self).map(Some),
            _ => None,
        }
    }

    pub(crate) fn list<T: Compact>(&mut self) -> Option<Vec<T>> {
        let length = usize::try_from(self.number()?).ok()?;
        // 每个元素至少一字节: 损坏的长度不会触发超量预分配。
        if length > self.bytes.len() {
            return None;
        }
        (0..length).map(|_| T::read(self)).collect()
    }
}

pub(crate) trait Compact: Sized {
    fn write(&self, out: &mut Writer);
    fn read(input: &mut Reader<'_>) -> Option<Self>;
}

pub(crate) fn encode<T: Compact>(value: &T) -> Vec<u8> {
    let mut out = Writer::default();
    value.write(&mut out);
    out.bytes
}

pub(crate) fn decode<T: Compact>(bytes: &[u8]) -> Option<T> {
    let mut input = Reader {
        bytes,
        names: Vec::new(),
    };
    let value = T::read(&mut input)?;
    input.bytes.is_empty().then_some(value)
}

impl Compact for u64 {
    fn write(&self, out: &mut Writer) {
        out.number(*self);
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        input.number()
    }
}

impl Compact for u32 {
    fn write(&self, out: &mut Writer) {
        out.number(u64::from(*self));
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        u32::try_from(input.number()?).ok()
    }
}

/// ZigZag: 小幅负数同样只占一两个字节。
impl Compact for i64 {
    fn write(&self, out: &mut Writer) {
        out.number(((self << 1) ^ (self >> 63)) as u64);
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        let value = input.number()?;
        Some((value >> 1) as i64 ^ -((value & 1) as i64))
    }
}

impl Compact for RequestTiming {
    fn write(&self, out: &mut Writer) {
        self.latency_ms.write(out);
        out.option(self.first_token_ms, |out, value| value.write(out));
        out.number(match self.source {
            TimingSource::Native => 0,
            TimingSource::Estimated => 1,
        });
    }

    fn read(input: &mut Reader<'_>) -> Option<Self> {
        Some(Self {
            latency_ms: i64::read(input)?,
            first_token_ms: input.option(i64::read)?,
            source: match input.number()? {
                0 => TimingSource::Native,
                1 => TimingSource::Estimated,
                _ => return None,
            },
        })
    }
}

#[cfg(test)]
mod tests {
    use super::{decode, encode, Compact, Reader, Writer};
    use collector_domain::{RequestTiming, TimingSource};

    #[derive(Debug, PartialEq)]
    struct Sample {
        numbers: Vec<u64>,
        signed: Vec<i64>,
        names: Vec<Option<String>>,
        key: u128,
        timing: Option<RequestTiming>,
    }

    impl Compact for Sample {
        fn write(&self, out: &mut Writer) {
            out.list(&self.numbers);
            out.list(&self.signed);
            out.number(self.names.len() as u64);
            for name in &self.names {
                out.option(name.as_deref(), Writer::name);
            }
            out.fixed(self.key);
            out.option(self.timing, |out, value| value.write(out));
        }

        fn read(input: &mut Reader<'_>) -> Option<Self> {
            Some(Self {
                numbers: input.list()?,
                signed: input.list()?,
                names: (0..input.number()?)
                    .map(|_| input.option(Reader::name))
                    .collect::<Option<_>>()?,
                key: input.fixed()?,
                timing: input.option(RequestTiming::read)?,
            })
        }
    }

    fn sample() -> Sample {
        Sample {
            numbers: vec![0, 127, 128, 300, u64::MAX],
            signed: vec![0, -1, 1, i64::MIN, i64::MAX, 1_785_211_200_000],
            names: ["gpt-6", "gpt-6", "", "模型", "gpt-6"]
                .into_iter()
                .map(|name| Some(name.to_owned()))
                .chain([None])
                .collect(),
            key: u128::MAX - 7,
            timing: Some(RequestTiming {
                latency_ms: 1_200,
                first_token_ms: Some(300),
                source: TimingSource::Estimated,
            }),
        }
    }

    #[test]
    fn round_trips_extreme_values_and_repeated_names() {
        assert_eq!(decode::<Sample>(&encode(&sample())), Some(sample()));
    }

    #[test]
    fn any_truncation_or_trailing_byte_is_rejected() {
        let bytes = encode(&sample());
        for length in 0..bytes.len() {
            assert!(
                decode::<Sample>(&bytes[..length]).is_none(),
                "长度 {length}"
            );
        }
        let mut longer = bytes;
        longer.push(0);
        assert!(decode::<Sample>(&longer).is_none());
    }

    #[test]
    fn absurd_lengths_and_unknown_tags_do_not_allocate_or_panic() {
        assert!(decode::<Sample>(&[0xff; 12]).is_none());
        assert!(decode::<Sample>(&[0xff, 0xff, 0xff, 0xff, 0x0f]).is_none());
        assert!(decode::<RequestTiming>(&[2, 0, 9]).is_none());
        assert!(decode::<RequestTiming>(&[2, 7, 0]).is_none());
    }
}
