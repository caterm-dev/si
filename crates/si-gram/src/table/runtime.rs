//! Disposable native query directories. Always validate ranges before traversing
//! them, including the terminating empty slot required by linear probing.
use super::{
    Directory, Table,
    counts::{BLOCK_ROWS, Block, Counts},
};
use crate::GramModel;
use si_runtime::{Array, Reader, Writer};
use std::io;
use std::num::NonZeroU64;

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "invalid runtime gram index")
}

impl GramModel {
    pub fn write_runtime(&self, out: &mut Writer) -> io::Result<()> {
        if self.surface_tokens || self.legacy_word_order {
            return Err(invalid());
        }
        out.array(&[self.word_order.map_or(0, NonZeroU64::get)]);
        self.bigrams.write_runtime(out);
        self.trigrams.write_runtime(out);
        self.fourgrams.write_runtime(out);
        self.fivegrams.write_runtime(out);
        Ok(())
    }

    pub fn read_runtime(input: &mut Reader) -> io::Result<Self> {
        let checksum = input.array::<u64>()?;
        let &[word_order] = &*checksum else {
            return Err(invalid());
        };
        Ok(Self {
            word_order: NonZeroU64::new(word_order),
            legacy_word_order: false,
            surface_tokens: false,
            bigrams: Table::read_runtime(input)?,
            trigrams: Table::read_runtime(input)?,
            fourgrams: Table::read_runtime(input)?,
            fivegrams: Table::read_runtime(input)?,
        })
    }
}

impl<const N: usize> Table<N> {
    fn write_runtime(&self, out: &mut Writer) {
        out.array(&self.next);
        out.array(&self.counts.bytes);
        out.array(
            &self
                .counts
                .blocks
                .iter()
                .map(|b| b.width)
                .collect::<Vec<_>>(),
        );
        match &self.directory {
            Directory::Empty => out.array::<u8>(&[0]),
            Directory::Dense(offsets) => {
                out.array::<u8>(&[1]);
                out.array(offsets);
            }
            Directory::Hash {
                keys,
                slots,
                group_slots,
                ends,
                ..
            } => {
                out.array::<u8>(&[2]);
                out.array(keys);
                out.array(slots);
                out.array(group_slots);
                out.array(ends);
            }
        }
    }

    fn read_runtime(input: &mut Reader) -> io::Result<Self> {
        let next: Array<u32> = input.array()?;
        let len = next.len();
        let bytes = input.array()?;
        let widths = input.array::<u8>()?;
        if len > u32::MAX as usize || widths.len() != len.div_ceil(BLOCK_ROWS) {
            return Err(invalid());
        }
        let blocks = widths
            .iter()
            .scan(0u64, |offset, &width| {
                let block = Block {
                    offset: *offset,
                    width,
                };
                *offset += BLOCK_ROWS as u64 * width as u64;
                Some(block)
            })
            .collect();
        let counts = Counts { len, blocks, bytes };
        counts.validate()?;
        let directory = match &*input.array::<u8>()? {
            [0] if len == 0 => Directory::Empty,
            [1] if N == 2 => {
                let offsets = input.array::<u32>()?;
                if offsets.len() < 2
                    || offsets.len() > 2_097_152
                    || offsets[0] != 0
                    || offsets.last() != Some(&(len as u32))
                    || !offsets.is_sorted()
                {
                    return Err(invalid());
                }
                Directory::Dense(offsets)
            }
            [2] => {
                let keys = input.array::<u32>()?;
                let slots = input.array::<u32>()?;
                let group_slots = input.array::<u32>()?;
                let ends = input.array::<u32>()?;
                let groups = ends.len();
                if !slots.len().is_power_of_two()
                    || groups == 0
                    || groups > slots.len() / 2
                    || slots.len().checked_mul(N - 1) != Some(keys.len())
                    || group_slots.len() != groups
                    || ends[0] == 0
                    || ends.last() != Some(&(len as u32))
                    || ends.windows(2).any(|pair| pair[0] >= pair[1])
                    || slots.iter().filter(|&&slot| slot != 0).count() != groups
                    || group_slots
                        .iter()
                        .enumerate()
                        .any(|(i, &slot)| slots.get(slot as usize) != Some(&(i as u32 + 1)))
                {
                    return Err(invalid());
                }
                Directory::Hash {
                    history_len: N - 1,
                    keys,
                    slots,
                    group_slots,
                    ends,
                }
            }
            _ => return Err(invalid()),
        };
        let mut table = Self {
            directory,
            counts,
            next_max: next.iter().copied().max().unwrap_or(0),
            next,
            groups: 0,
            history_max: 0,
        };
        let mut groups = 0;
        let mut history_max = 0;
        let mut previous = None;
        for (history, range) in table.groups() {
            if previous >= Some(history)
                || table.directory.range(&history[..N - 1]) != range
                || table.next[range].windows(2).any(|w| w[0] >= w[1])
            {
                return Err(invalid());
            }
            previous = Some(history);
            history_max = history_max.max(*history.iter().max().unwrap());
            groups += 1;
        }
        table.groups = groups;
        table.history_max = history_max;
        Ok(table)
    }
}
