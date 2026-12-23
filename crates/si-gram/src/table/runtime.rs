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
        HotRows::write(self, out);
        out.array(&[self.next_max, self.history_max, self.groups as u32]);
        out.search_array(&self.next);
        out.search_array(&self.counts.bytes);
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
                out.search_array(keys);
                out.array(slots);
                out.cold_array(group_slots);
                out.array(ends);
            }
        }
    }

    fn read_runtime(input: &mut Reader) -> io::Result<Self> {
        let hot = HotRows::read(input)?;
        let max = input.array::<u32>()?;
        let &[next_max, history_max, group_count] = &*max else {
            return Err(invalid());
        };
        let next: Array<u32> = input.search_array()?;
        let len = next.len();
        let bytes = input.search_array()?;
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
        if input.full_validation() {
            counts.validate()?;
            if next.iter().copied().max().unwrap_or(0) != next_max {
                return Err(invalid());
            }
        } else {
            counts.validate_layout()?;
        }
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
                let keys = input.search_array::<u32>()?;
                let slots = input.array::<u32>()?;
                let group_slots = input.cold_array::<u32>()?;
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
                    || input.full_validation()
                        && group_slots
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
        let table = Self {
            directory,
            counts,
            next_max,
            hot,
            next,
            groups: group_count as usize,
            history_max,
        };
        if !input.full_validation() {
            return Ok(table);
        }
        let mut groups = 0;
        let mut history_max = 0;
        let mut previous = None;
        for (history, range) in table.groups() {
            if previous >= Some(history)
                || table.directory.range(&history[..N - 1]) != range
                || table.next[range.clone()].windows(2).any(|w| w[0] >= w[1])
            {
                return Err(invalid());
            }
            if let Some(hot) = &table.hot
                && let Some(context) = hot.context(&range)
                && !context.continuations().eq(range
                    .clone()
                    .map(|i| (crate::WordId(table.next[i]), table.counts.get(i))))
            {
                return Err(invalid());
            }
            previous = Some(history);
            history_max = history_max.max(*history.iter().max().unwrap());
            groups += 1;
        }
        if table.groups != groups || table.history_max != history_max {
            return Err(invalid());
        }
        Ok(table)
    }
}

/// Cache entire successor lists in descending order of observed history mass.
/// Never cut a list or change the canonical ordering used by iteration and saves.
pub(super) struct HotRows {
    starts: std::collections::HashMap<usize, usize>,
    next: Array<u32>,
    counts: Counts,
}

impl HotRows {
    fn write<const N: usize>(table: &Table<N>, out: &mut Writer) {
        // Per-order bounds limit both payload size and history directory cost.
        const MAX_ROWS: usize = 131_072;
        const MAX_GROUPS: usize = 4096;
        let mut ranked: Vec<_> = table
            .groups()
            .map(|(_, range)| {
                let mass: u128 = range.clone().map(|i| table.counts.get(i) as u128).sum();
                (std::cmp::Reverse(mass), range.start, range.end)
            })
            .collect();
        ranked.sort_unstable();
        let mut starts = Vec::new();
        let mut next = Vec::new();
        let mut counts = Vec::new();
        for (_, start, end) in ranked.into_iter().take(MAX_GROUPS) {
            if next.len() + end - start > MAX_ROWS {
                continue;
            }
            starts.extend([start as u32, next.len() as u32]);
            next.extend_from_slice(&table.next[start..end]);
            counts.extend((start..end).map(|i| table.counts.get(i)));
        }
        out.array(&starts);
        out.array(&next);
        out.array(&counts);
    }

    fn read(input: &mut Reader) -> io::Result<Option<Box<Self>>> {
        let offsets = input.array::<u32>()?;
        let next = input.array::<u32>()?;
        let values = input.array::<u64>()?;
        if values.len() != next.len() || offsets.len() % 2 != 0 || values.contains(&0) {
            return Err(invalid());
        }
        if next.is_empty() {
            return Ok(None);
        }
        let starts = offsets
            .chunks_exact(2)
            .map(|pair| (pair[0] as usize, pair[1] as usize))
            .collect();
        Ok(Some(Box::new(Self {
            starts,
            next,
            counts: Counts::from_values(&values),
        })))
    }

    #[inline]
    pub(super) fn context(&self, range: &std::ops::Range<usize>) -> Option<crate::Context<'_>> {
        let &start = self.starts.get(&range.start)?;
        Some(crate::Context {
            next: self.next.get(start..start.checked_add(range.len())?)?,
            counts: super::counts::View {
                counts: &self.counts,
                start,
            },
        })
    }
}
