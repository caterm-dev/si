//! Share immutable matches within one conversion without sharing client state.

use std::collections::HashMap;
use std::sync::Arc;

mod preparation;
use super::ConversionWork;
use super::Language;
use super::input::Input;
use super::lookup::{CorrectionBudget, CorrectionCache, Lookup, Match};
use super::start_competition::ColumnEffect;
use preparation::Preparation;
pub(in crate::conversion) use preparation::{CachedPreparation, StoredMatch};

const MAX_MATCHES: usize = 32_768;
const MAX_QUERIES: usize = 512;

pub(super) struct RequestLookup<'lookup, 'data> {
    lookup: &'lookup Lookup<'data>,
    work: Option<&'lookup ConversionWork>,
    matches: HashMap<(Language, usize, usize), Vec<Match<'data>>>,
    stored: usize,
    corrections: CorrectionCache<'data>,
    suffixes: Option<Arc<[bool]>>,
    preparation: Option<Preparation<'lookup>>,
}

impl<'lookup, 'data> RequestLookup<'lookup, 'data> {
    pub(super) fn new(lookup: &'lookup Lookup<'data>) -> Self {
        Self::with_work(lookup, None)
    }

    pub(super) fn with_work(
        lookup: &'lookup Lookup<'data>,
        work: Option<&'lookup ConversionWork>,
    ) -> Self {
        Self {
            lookup,
            work,
            matches: HashMap::new(),
            stored: 0,
            corrections: CorrectionCache::default(),
            suffixes: None,
            preparation: None,
        }
    }

    pub(super) fn for_conversion(
        lookup: &'lookup Lookup<'data>,
        work: Option<&'lookup ConversionWork>,
        owner: &Arc<()>,
        input: &Input<'_>,
    ) -> Self {
        let mut request = Self::with_work(lookup, work);
        request.preparation = work.and_then(|work| Preparation::new(work, owner, input));
        request
    }

    pub(super) fn preparation_enabled(&self) -> bool {
        self.preparation.is_some()
    }

    pub(super) fn previous_column(&mut self, start: usize) -> Option<ColumnEffect> {
        self.preparation.as_mut()?.previous_column(start)
    }

    pub(super) fn retain_column(&mut self, start: usize, column: ColumnEffect, hit: bool) {
        if let Some(preparation) = &mut self.preparation {
            preparation.retain_column(start, column, hit);
        }
    }

    pub(super) fn finish(&mut self) {
        if let Some(preparation) = self.preparation.take() {
            preparation.finish();
        }
    }

    pub(super) fn is_cancelled(&self) -> bool {
        self.work.is_some_and(ConversionWork::is_cancelled)
    }

    pub(super) fn visit(
        &mut self,
        language: Language,
        input: &Input<'_>,
        start: usize,
        limit: usize,
        mut emit: impl FnMut(Match<'data>),
    ) {
        let key = (language, start, limit);
        if let Some(rows) = self.matches.get(&key) {
            rows.iter().copied().for_each(emit);
            return;
        }
        let available = MAX_MATCHES - self.stored;
        let mut rows = Vec::new();
        let mut overflow = false;
        let restored = self
            .preparation
            .as_ref()
            .and_then(|cached| cached.restore(self.lookup, input, language, start, limit));
        let (after, stable) = restored.unwrap_or_default();
        let mut collect = |edge| {
            if rows.len() < available {
                rows.push(edge);
            } else {
                overflow = true;
            }
            emit(edge);
        };
        if after == 0 {
            self.lookup
                .visit(language, input, start, limit, &mut collect);
        } else {
            let ordinary = stable.partition_point(|edge| !edge.is_abbreviated());
            stable[..ordinary].iter().copied().for_each(&mut collect);
            let mut abbreviations = false;
            self.lookup
                .visit_after(language, input, start, limit, after, |edge| {
                    if edge.is_abbreviated() && !abbreviations {
                        stable[ordinary..].iter().copied().for_each(&mut collect);
                        abbreviations = true;
                    }
                    collect(edge);
                });
            if !abbreviations {
                stable[ordinary..].iter().copied().for_each(&mut collect);
            }
        }
        if !overflow && let Some(preparation) = &mut self.preparation {
            preparation.retain(language, start, limit, input, &rows);
        }
        if !overflow && self.matches.len() < MAX_QUERIES {
            self.stored += rows.len();
            self.matches.insert(key, rows);
        }
    }

    pub(super) fn correction_suffixes(&mut self, input: &Input<'_>) -> Arc<[bool]> {
        Arc::clone(
            self.suffixes
                .get_or_insert_with(|| self.lookup.correction_suffixes(input, self.work).into()),
        )
    }

    pub(super) fn visit_corrections(
        &mut self,
        input: &Input<'_>,
        start: usize,
        limit: usize,
        budget: &mut CorrectionBudget,
        suffixes: &[bool],
        emit: impl FnMut(Match<'data>),
    ) {
        self.lookup.visit_corrections(
            input,
            start,
            limit,
            budget,
            suffixes,
            &mut self.corrections,
            emit,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::conversion::ConversionCache;
    use crate::resources::EngineConfig;
    use si_lexicon::{IndexId, Lexicon};

    #[test]
    fn retained_lexical_rows_preserve_order_aliases_separators_and_changed_graphemes() {
        let mut lexicon = Lexicon::new();
        for (index, reading, text) in [
            (0, "ni", "你"),
            (0, "ni'hao", "你好"),
            (0, "ni'hao'peng'you", "你好朋友"),
            (0, "lv", "绿"),
            (0, "lv'se", "绿色"),
            (0, "xi'an", "西安"),
            (0, "xian", "先"),
            (0, "ju'e", "巨额"),
            (1, "ni", "ni"),
            (1, "nih", "nih"),
            (1, "hello", "hello"),
            (1, "helloworld", "helloworld"),
            (1, "deploy", "deploy"),
        ] {
            lexicon
                .add_reading(IndexId(index), reading.as_bytes(), text, 100)
                .unwrap();
        }
        let lookup = Lookup::new(&lexicon, None, None, EngineConfig::default());
        let cache = Arc::new(ConversionCache::default());
        let owner = Arc::new(());
        let mut hits = 0;
        for source in [
            "n",
            "ni",
            "nih",
            "niha",
            "nihao",
            "nihaopengyou",
            "nihao'pengyou",
            "nihao",
            "niha",
            "NIHAO",
            "nihao",
            "lu",
            "lu:",
            "lu:se",
            "lu:se",
            "lu\u{0308}se",
            "lüse",
            "lvse",
            "jv",
            "jv'e",
            "ju'e",
            "xian",
            "xi'an",
            "xian",
            "helloworld",
            "hello'world",
            "hello",
        ] {
            let input = Input::new(source);
            let work = ConversionWork::new(Arc::clone(&cache));
            let mut query = RequestLookup::for_conversion(&lookup, Some(&work), &owner, &input);
            for language in Language::ALL {
                for start in 0..input.len() {
                    let identity = |edge: Match<'_>| {
                        (
                            edge.end,
                            edge.missing,
                            edge.row,
                            edge.word.ids,
                            edge.is_abbreviated(),
                        )
                    };
                    let mut expected = Vec::new();
                    lookup.visit(language, &input, start, input.len(), |edge| {
                        expected.push(identity(edge))
                    });
                    let mut actual = Vec::new();
                    query.visit(language, &input, start, input.len(), |edge| {
                        actual.push(identity(edge))
                    });
                    assert_eq!(actual, expected, "{source} {language:?} {start}");
                }
            }
            query.finish();
            hits += cache.preparation_statistics().0;
            assert!(cache.statistics().1 <= preparation::MAX_BYTES);
        }
        assert!(hits > 0);
        let input = Input::new("helloworld");
        let work = ConversionWork::new(Arc::clone(&cache));
        let mut query = RequestLookup::for_conversion(&lookup, Some(&work), &Arc::new(()), &input);
        query.visit(Language::English, &input, 0, input.len(), |_| {});
        query.finish();
        assert_eq!(cache.preparation_statistics().0, 0);
        cache.clear();
        assert_eq!(cache.statistics(), (0, 0));
    }
}
