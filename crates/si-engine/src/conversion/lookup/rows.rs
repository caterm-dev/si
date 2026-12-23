//! Sorted base/user/app views; overlays replace complete spelling groups.
use super::{
    prefix::Prefixes,
    table::{Row, Slice},
};

#[derive(Clone, Copy, Default)]
pub(super) struct Rows<'rows, 'data> {
    pub(super) layers: [Slice<'rows, 'data>; 3],
}
impl<'r, 'a> Rows<'r, 'a> {
    pub(super) fn single(rows: Slice<'r, 'a>) -> Self {
        Self {
            layers: [rows, Slice::default(), Slice::default()],
        }
    }
    pub(super) fn is_empty(self) -> bool {
        self.layers.iter().all(|rows| rows.is_empty())
    }
    pub(super) fn terminals(self, depth: usize) -> (Slice<'r, 'a>, usize) {
        for (layer, &rows) in self.layers.iter().enumerate().rev() {
            let end = rows.partition(|key| key.len() == depth);
            if end != 0 {
                return (rows.sub(0..end), layer);
            }
        }
        (Slice::default(), 0)
    }
    pub(super) fn remaining(self, depth: usize) -> Self {
        Self {
            layers: self
                .layers
                .map(|rows| rows.sub(rows.partition(|key| key.len() == depth)..rows.len())),
        }
    }
    pub(super) fn first_spelling(self) -> Option<&'r [u8]> {
        self.layers
            .iter()
            .filter(|rows| !rows.is_empty())
            .map(|rows| rows.spelling(0))
            .min()
    }
    pub(super) fn first(self) -> Option<Row<'r, 'a>> {
        self.layers
            .iter()
            .filter_map(|rows| rows.first())
            .min_by(|a, b| a.spelling.cmp(b.spelling))
    }
    pub(super) fn split_letter(self, depth: usize, letter: u8) -> (Self, Self) {
        let ends = self
            .layers
            .map(|rows| rows.partition(|key| key[depth] == letter));
        (
            Self {
                layers: std::array::from_fn(|i| self.layers[i].sub(0..ends[i])),
            },
            Self {
                layers: std::array::from_fn(|i| self.layers[i].sub(ends[i]..self.layers[i].len())),
            },
        )
    }
    pub(super) fn visit(self, mut emit: impl FnMut(Row<'r, 'a>)) {
        self.any(|row| {
            emit(row);
            false
        });
    }

    pub(super) fn any(self, matches: impl FnMut(Row<'r, 'a>) -> bool) -> bool {
        self.any_bounded(usize::MAX, matches)
    }

    pub(super) fn visit_bounded(self, limit: usize, mut emit: impl FnMut(Row<'r, 'a>)) {
        self.any_bounded(limit, |row| {
            emit(row);
            false
        });
    }

    fn any_bounded(mut self, limit: usize, mut matches: impl FnMut(Row<'r, 'a>) -> bool) -> bool {
        while let Some(first) = self.first_spelling() {
            // The highest layer owns the entire homophone group. Skip shadowed
            // groups, then stream until another layer has a competing spelling.
            let layer = self
                .layers
                .iter()
                .rposition(|rows| !rows.is_empty() && rows.spelling(0) == first)
                .expect("nonempty group");
            let active = std::mem::take(&mut self.layers[layer]);
            for rows in &mut self.layers[..layer] {
                if !rows.is_empty() && rows.spelling(0) == first {
                    *rows = rows.sub(rows.partition(|key| key == first)..rows.len());
                }
            }
            let end = self
                .first_spelling()
                .map_or(active.len(), |next| active.partition(|key| key < next));
            if active.sub(0..end).bounded(limit).any(&mut matches) {
                return true;
            }
            self.layers[layer] = active.sub(end..active.len());
        }
        false
    }
}
pub(super) struct Query<'cache, 'rows, 'data> {
    pub(super) layers: [Prefixes<'cache, 'rows, 'data>; 3],
}
impl<'r, 'a> Query<'_, 'r, 'a> {
    pub(super) fn matching(&mut self, rows: Rows<'r, 'a>, depth: usize, byte: u8) -> Rows<'r, 'a> {
        Rows {
            layers: std::array::from_fn(|i| self.layers[i].matching(rows.layers[i], depth, byte)),
        }
    }
}
