//! A sorted view over a resident index and sparse app replacement spelling groups.
//! Replacement groups contain all resident homophones, so limits apply jointly.
use super::{Entry, prefix::Prefixes};

#[derive(Clone, Copy)]
pub(super) struct Rows<'rows, 'data> {
    pub(super) base: &'rows [Entry<'data>],
    pub(super) app: &'rows [Entry<'data>],
}

impl<'rows, 'data> Rows<'rows, 'data> {
    pub(super) fn is_empty(self) -> bool {
        self.base.is_empty() && self.app.is_empty()
    }

    pub(super) fn terminals(self, depth: usize) -> (&'rows [Entry<'data>], bool) {
        let app = self.app.partition_point(|row| row.spelling.len() == depth);
        if app != 0 {
            (&self.app[..app], true)
        } else {
            let base = self.base.partition_point(|row| row.spelling.len() == depth);
            (&self.base[..base], false)
        }
    }

    pub(super) fn remaining(self, depth: usize) -> Self {
        Self {
            base: &self.base[self.base.partition_point(|row| row.spelling.len() == depth)..],
            app: &self.app[self.app.partition_point(|row| row.spelling.len() == depth)..],
        }
    }

    pub(super) fn first(self) -> Option<&'rows Entry<'data>> {
        match (self.base.first(), self.app.first()) {
            (Some(base), Some(app)) => Some(if base.spelling < app.spelling {
                base
            } else {
                app
            }),
            (base, app) => base.or(app),
        }
    }

    pub(super) fn visit(mut self, mut emit: impl FnMut(&'rows Entry<'data>)) {
        while let Some(first) = self.first() {
            if self.app.is_empty() {
                for row in self.base {
                    emit(row);
                }
                return;
            }
            if self.base.is_empty() {
                for row in self.app {
                    emit(row);
                }
                return;
            }
            let base = self
                .base
                .iter()
                .take_while(|row| row.spelling == first.spelling)
                .count();
            let app = self
                .app
                .iter()
                .take_while(|row| row.spelling == first.spelling)
                .count();
            for row in if app != 0 {
                &self.app[..app]
            } else {
                &self.base[..base]
            } {
                emit(row);
            }
            self.base = &self.base[base..];
            self.app = &self.app[app..];
        }
    }
}

pub(super) struct Query<'cache, 'rows, 'data> {
    pub(super) base: Prefixes<'cache, 'rows, 'data>,
    pub(super) app: Prefixes<'cache, 'rows, 'data>,
}

impl<'rows, 'data> Query<'_, 'rows, 'data> {
    pub(super) fn matching(
        &mut self,
        rows: Rows<'rows, 'data>,
        depth: usize,
        byte: u8,
    ) -> Rows<'rows, 'data> {
        Rows {
            base: self.base.matching(rows.base, depth, byte),
            app: self.app.matching(rows.app, depth, byte),
        }
    }
}
