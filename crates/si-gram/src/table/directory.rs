//! History directories. Only the disposable runtime index stores hash slots.
use crate::BuildError;
use si_runtime::Array;
use std::ops::Range;

pub(crate) enum Directory {
    Empty,
    Dense(Array<u32>),
    Hash {
        history_len: usize,
        keys: Array<u32>,
        slots: Array<u32>,
        group_slots: Array<u32>,
        ends: Array<u32>,
    },
}

fn hash(words: &[u32]) -> u64 {
    fn mix(mut v: u64) -> u64 {
        v ^= v >> 30;
        v = v.wrapping_mul(0xbf58476d1ce4e5b9);
        v ^= v >> 27;
        v = v.wrapping_mul(0x94d049bb133111eb);
        v ^ (v >> 31)
    }
    let mut key = u64::from(words[0]) << 32 | u64::from(*words.get(1).unwrap_or(&0));
    for &word in &words[2.min(words.len())..] {
        key = mix(key ^ u64::from(word));
    }
    mix(key)
}

impl Directory {
    pub(crate) fn build(
        histories: &[u32],
        history_len: usize,
        ends: Vec<u32>,
    ) -> Result<Self, BuildError> {
        if ends.is_empty() {
            return Ok(Self::Empty);
        }
        let groups = ends.len();
        let span = u64::from(histories[histories.len() - history_len]) + 2;
        // Dense direct indexing is bounded for sparse or adversarially large ordinals.
        if history_len == 1 && span <= 2_097_152 && span <= groups as u64 * 8 + 1_024 {
            let mut offsets = vec![0; span as usize];
            let mut previous = 0;
            for (i, &history) in histories.iter().enumerate() {
                offsets[previous..history as usize + 1].fill(if i == 0 { 0 } else { ends[i - 1] });
                previous = history as usize + 1;
            }
            offsets[previous..].fill(*ends.last().unwrap());
            return Ok(Self::Dense(offsets.into()));
        }
        let capacity = groups
            .checked_mul(2)
            .and_then(usize::checked_next_power_of_two)
            .filter(|&n| n <= u32::MAX as usize)
            .ok_or(BuildError::CapacityExceeded)?;
        let key_len = capacity
            .checked_mul(history_len)
            .ok_or(BuildError::CapacityExceeded)?;
        let mut keys = vec![0; key_len];
        let mut slots = vec![0; capacity];
        let mut group_slots = Vec::with_capacity(groups);
        for (group, words) in histories.chunks_exact(history_len).enumerate() {
            let mut slot = hash(words) as usize & (capacity - 1);
            while slots[slot] != 0 {
                slot = (slot + 1) & (capacity - 1);
            }
            slots[slot] = group as u32 + 1;
            keys[slot * history_len..(slot + 1) * history_len].copy_from_slice(words);
            group_slots.push(slot as u32);
        }
        Ok(Self::Hash {
            history_len,
            keys: keys.into(),
            slots: slots.into(),
            group_slots: group_slots.into(),
            ends: ends.into(),
        })
    }

    pub(crate) fn range(&self, history: &[u32]) -> Range<usize> {
        match self {
            Self::Empty => 0..0,
            Self::Dense(ends) => {
                let i = history[0] as usize;
                if i >= ends.len() - 1 {
                    0..0
                } else {
                    ends[i] as usize..ends[i + 1] as usize
                }
            }
            Self::Hash {
                history_len,
                keys,
                slots,
                ends,
                ..
            } => {
                let mask = slots.len() - 1;
                let mut slot = hash(history) as usize & mask;
                loop {
                    let group = slots[slot];
                    if group == 0 {
                        return 0..0;
                    }
                    if &keys[slot * history_len..(slot + 1) * history_len] == history {
                        let group = group as usize - 1;
                        return if group == 0 {
                            0
                        } else {
                            ends[group - 1] as usize
                        }..ends[group] as usize;
                    }
                    slot = (slot + 1) & mask;
                }
            }
        }
    }

    pub(crate) fn next_group(&self, cursor: &mut usize) -> Option<([u32; 4], Range<usize>)> {
        match self {
            Self::Empty => None,
            Self::Dense(ends) => {
                while *cursor + 1 < ends.len() {
                    let i = *cursor;
                    *cursor += 1;
                    if ends[i] != ends[i + 1] {
                        return Some(([i as u32, 0, 0, 0], ends[i] as usize..ends[i + 1] as usize));
                    }
                }
                None
            }
            Self::Hash {
                history_len,
                keys,
                group_slots,
                ends,
                ..
            } => {
                let group = *cursor;
                let slot = *group_slots.get(group)? as usize;
                *cursor += 1;
                let mut words = [0; 4];
                words[..*history_len]
                    .copy_from_slice(&keys[slot * history_len..(slot + 1) * history_len]);
                Some((
                    words,
                    if group == 0 {
                        0
                    } else {
                        ends[group - 1] as usize
                    }..ends[group] as usize,
                ))
            }
        }
    }
}
