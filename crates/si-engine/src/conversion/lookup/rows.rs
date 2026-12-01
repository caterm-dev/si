//! Sorted base, user and app views. Each overlay replaces whole spelling groups,
//! including inherited homophones, so search limits apply jointly.
use super::{Entry, prefix::Prefixes};

#[derive(Clone, Copy, Default)]
pub(super) struct Rows<'rows, 'data> {
    pub(super) layers: [&'rows [Entry<'data>]; 3],
}

impl<'rows, 'data> Rows<'rows, 'data> {
    pub(super) fn single(rows: &'rows [Entry<'data>]) -> Self {
        Self {
            layers: [rows, &[], &[]],
        }
    }

    pub(super) fn is_empty(self) -> bool {
        self.layers.iter().all(|rows| rows.is_empty())
    }

    pub(super) fn terminals(self, depth: usize) -> (&'rows [Entry<'data>], usize) {
        for (layer, rows) in self.layers.iter().enumerate().rev() {
            let end = rows.partition_point(|row| row.spelling.len() == depth);
            if end != 0 {
                return (&rows[..end], layer);
            }
        }
        (&[], 0)
    }

    pub(super) fn remaining(self, depth: usize) -> Self {
        Self {
            layers: self
                .layers
                .map(|rows| &rows[rows.partition_point(|row| row.spelling.len() == depth)..]),
        }
    }

    pub(super) fn first(self) -> Option<&'rows Entry<'data>> {
        self.layers
            .iter()
            .filter_map(|rows| rows.first())
            .min_by(|a, b| a.spelling.cmp(&b.spelling))
    }

    pub(super) fn split_letter(self, depth: usize, letter: u8) -> (Self, Self) {
        let ends = self
            .layers
            .map(|rows| rows.partition_point(|row| row.spelling[depth] == letter));
        (
            Self {
                layers: std::array::from_fn(|i| &self.layers[i][..ends[i]]),
            },
            Self {
                layers: std::array::from_fn(|i| &self.layers[i][ends[i]..]),
            },
        )
    }

    pub(super) fn visit(mut self, mut emit: impl FnMut(&'rows Entry<'data>)) {
        while let Some(first) = self.first() {
            let ends = self
                .layers
                .map(|rows| rows.partition_point(|row| row.spelling == first.spelling));
            let layer = ends
                .iter()
                .rposition(|&end| end != 0)
                .expect("nonempty group");
            for row in &self.layers[layer][..ends[layer]] {
                emit(row);
            }
            for (rows, end) in self.layers.iter_mut().zip(ends) {
                *rows = &rows[end..];
            }
        }
    }
}

pub(super) struct Query<'cache, 'rows, 'data> {
    pub(super) layers: [Prefixes<'cache, 'rows, 'data>; 3],
}

impl<'rows, 'data> Query<'_, 'rows, 'data> {
    pub(super) fn matching(
        &mut self,
        rows: Rows<'rows, 'data>,
        depth: usize,
        byte: u8,
    ) -> Rows<'rows, 'data> {
        Rows {
            layers: std::array::from_fn(|i| self.layers[i].matching(rows.layers[i], depth, byte)),
        }
    }
}
