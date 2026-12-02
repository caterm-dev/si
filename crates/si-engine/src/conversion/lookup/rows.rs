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
    pub(super) fn visit(mut self, mut emit: impl FnMut(Row<'r, 'a>)) {
        while let Some(first) = self.first_spelling() {
            let ends = self.layers.map(|rows| rows.partition(|key| key == first));
            let layer = ends
                .iter()
                .rposition(|&end| end != 0)
                .expect("nonempty group");
            for row in self.layers[layer].sub(0..ends[layer]).iter() {
                emit(row);
            }
            for (rows, end) in self.layers.iter_mut().zip(ends) {
                *rows = rows.sub(end..rows.len());
            }
        }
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
