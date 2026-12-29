mod correction;
mod grouped;
mod prefix;
mod rows;
mod table;

use table::{Slice, Table};

pub(super) use correction::{CorrectionBudget, CorrectionCache};

use rows::{Query, Rows};
use si_lexicon::WordId;
use std::borrow::Cow;
use std::collections::{BTreeMap, HashMap};
use std::sync::{Arc, OnceLock};

use si_lexicon::Lexicon;

use super::input::{Input, english_key_byte};
use super::{CandidateLanguage, Language, PersonalPhrase, WordIds};
use crate::pinyin::canonical_syllable;

use crate::resources::{CandidateSearchConfig, EngineConfig, PinyinCorrectionConfig};
const ABBREVIATION_ROWS: usize = 32;

#[derive(Clone, Copy)]
pub(super) struct Lexeme<'a> {
    pub(super) text: &'a str,
    pub(super) ids: WordIds,
    pub(super) language: Language,
    pub(super) personal: Option<bool>,
    pub(super) verbatim: bool,
    count: u64,
}

#[derive(Clone)]
struct Entry<'a> {
    spelling: Cow<'a, [u8]>,
    reading: &'a str,
    word: Lexeme<'a>,
}

impl Lexeme<'_> {
    pub(super) fn count(self) -> u64 {
        self.count
    }
}

#[derive(Clone, Copy)]
pub(super) struct Match<'a> {
    // Opaque row identity is resolved through checked immutable tables only.
    pub(super) row: Option<usize>,
    pub(super) end: usize,
    pub(super) word: Lexeme<'a>,
    pub(super) missing: usize,
    reading: &'a str,
    abbreviated: bool,
    pub(super) correction_cost: f64,
    pub(super) correction_kind: Option<super::CorrectionKind>,
    // Zero-based position in the normalized reading of this word.
    missing_key_at: Option<u8>,
}

impl Match<'_> {
    pub(super) fn verbatim(text: &str, end: usize) -> Match<'_> {
        Match {
            row: None,
            end,
            word: Lexeme {
                text,
                ids: WordIds::default(),
                language: Language::English,
                personal: None,
                verbatim: true,
                count: 0,
            },
            missing: 0,
            reading: "",
            abbreviated: false,
            correction_cost: 0.0,
            correction_kind: None,
            missing_key_at: None,
        }
    }

    pub(super) fn cuts(self, start: usize, input: &Input<'_>) -> Vec<usize> {
        let mut cuts = Vec::new();
        if self.word.language == Language::Chinese && !self.abbreviated {
            let mut reading_end = 0;
            for syllable in self.reading.split('\'') {
                reading_end += lookup_syllable(syllable).len();
                // Swaps and substitutions stay within a syllable. A missing key
                // shortens its source syllable and shifts all subsequent cuts.
                let omitted = self
                    .missing_key_at
                    .is_some_and(|at| usize::from(at) < reading_end);
                let position = start + reading_end - usize::from(omitted);
                if position >= self.end {
                    break;
                }
                cuts.push(input.source_end(position));
            }
        }
        cuts.push(input.source_end(self.end));
        cuts
    }

    pub(super) fn is_abbreviated(self) -> bool {
        self.abbreviated
    }
}

pub(super) struct Lookup<'a> {
    search_config: CandidateSearchConfig,
    correction_config: PinyinCorrectionConfig,
    entries: [Table<'a>; 2],
    abbreviated: HashMap<Vec<u8>, Table<'a>>,
    correction_order: OnceLock<HashMap<Vec<u8>, correction::CorrectionRows>>,
    resident: Option<Arc<Lookup<'a>>>,
    layer: usize,
    // Each primary identity is uniquely identified by Main, or by User
    // when it exists only in the learned dictionaries.
    paired_ids: HashMap<u64, WordId>,
    aliases: HashMap<WordIds, Vec<(usize, Vec<u8>)>>,
    prefixes: [prefix::PrefixCache; 2],
}

impl<'a> Lookup<'a> {
    pub(super) fn new(
        base: &'a Lexicon,
        user: Option<&'a Lexicon>,
        app: Option<&'a Lexicon>,
        config: EngineConfig,
    ) -> Self {
        if user.is_none() && app.is_none() {
            return Self::base(base, config);
        }
        let lexicons = [Some(base), user, app];
        Self::indexed(lexicons, lexicons, config, true)
    }

    fn base(base: &'a Lexicon, config: EngineConfig) -> Self {
        let mut entries = [
            Table::base(base, Language::Chinese),
            Table::base(base, Language::English),
        ];
        let mut abbreviated = HashMap::new();
        let mut aliases: HashMap<_, Vec<_>> = HashMap::new();
        let mut keys = base.lookup_keys().peekable();
        while let Some((key, id)) = keys.next() {
            let Some(language) = Language::from_index(key.index) else {
                continue;
            };
            let Ok(reading) = std::str::from_utf8(key.key) else {
                continue;
            };
            let Some(spelling) = lookup_spelling(language, reading) else {
                continue;
            };
            let mut offer = |id| {
                let word = base.word(id).expect("lookup word");
                let Some(primary) = word.reading.filter(|primary| primary.index == key.index)
                else {
                    return;
                };
                let row = Lexeme {
                    text: word.text,
                    ids: WordIds {
                        base: Some(id),
                        ..WordIds::default()
                    },
                    language,
                    personal: None,
                    verbatim: false,
                    count: word.count,
                };
                if key.key != primary.key {
                    aliases
                        .entry(row.ids)
                        .or_default()
                        .push((language as usize, spelling.to_vec()));
                }
                if language == Language::Chinese && key.key == primary.key {
                    add_abbreviations(&mut abbreviated, reading, row);
                }
                entries[language as usize].push_base(&spelling, reading, id);
            };
            offer(id);
            while keys.peek().is_some_and(|(next, _)| *next == key) {
                offer(keys.next().unwrap().1);
            }
        }
        for lane in &mut entries {
            lane.finish_base();
        }
        let abbreviated = abbreviated
            .into_iter()
            .map(|(key, mut rows)| {
                rows.sort_unstable_by(abbreviation_order);
                rows.truncate(ABBREVIATION_ROWS);
                (key, Table::new(rows, Some(base), Language::Chinese))
            })
            .collect();
        Self {
            search_config: config.candidate_search,
            correction_config: config.pinyin_correction,
            entries,
            abbreviated,
            correction_order: OnceLock::new(),
            resident: None,
            layer: 0,
            paired_ids: HashMap::new(),
            aliases,
            prefixes: Default::default(),
        }
    }

    fn indexed(
        sources: [Option<&'a Lexicon>; 3],
        lexicons: [Option<&'a Lexicon>; 3],
        config: EngineConfig,
        skip_duplicates: bool,
    ) -> Self {
        let mut aliases: HashMap<WordIds, Vec<(usize, Vec<u8>)>> = HashMap::new();
        let mut entries: [Vec<_>; 2] = Default::default();
        let mut abbreviated: HashMap<Vec<u8>, Vec<Entry<'a>>> = HashMap::new();
        for (source, lexicon) in sources.iter().enumerate() {
            let Some(lexicon) = lexicon else { continue };
            for (key, id) in lexicon.lookup_keys() {
                let Some(language) = Language::from_index(key.index) else {
                    continue;
                };
                let word = lexicon.word(id).expect("valid lookup word ID");
                let Some(primary) = word.reading.filter(|reading| reading.index == key.index)
                else {
                    continue;
                };
                let Ok(reading) = std::str::from_utf8(key.key) else {
                    continue;
                };
                let Some(spelling) = lookup_spelling(language, reading) else {
                    continue;
                };
                // Pair primary identities, while preserving aliases unique to any resource.
                let ids = std::array::from_fn::<_, 3, _>(|index| {
                    if index == source {
                        Some(id)
                    } else {
                        lexicons[index].and_then(|other| {
                            lexicon.shared_word_id(id, other).or_else(|| {
                                other.find_reading(primary.index, primary.key, word.text)
                            })
                        })
                    }
                });
                if skip_duplicates
                    && (0..source).any(|earlier| {
                        ids[earlier].is_some_and(|id| {
                            lexicons[earlier]
                                .unwrap()
                                .exact(key.index, key.key)
                                .any(|word| word.id == id)
                        })
                    })
                {
                    continue;
                }
                let shared_primary = !skip_duplicates
                    && key == primary
                    && lexicons[0].is_some_and(|base| lexicon.shared_word_id(id, base).is_some());
                let row = Lexeme {
                    text: word.text,
                    ids: WordIds {
                        base: ids[0],
                        user: ids[1],
                        app: ids[2],
                    },
                    language,
                    personal: None,
                    verbatim: false,
                    count: if shared_primary {
                        lexicons[0].unwrap().count(ids[0].unwrap()).unwrap()
                    } else if !skip_duplicates {
                        (0..source)
                            .find_map(|earlier| {
                                ids[earlier]
                                    .filter(|id| {
                                        lexicons[earlier]
                                            .unwrap()
                                            .exact(key.index, key.key)
                                            .any(|word| word.id == *id)
                                    })
                                    .and_then(|id| lexicons[earlier].unwrap().word(id))
                                    .map(|word| word.count)
                            })
                            .unwrap_or(word.count)
                    } else {
                        word.count
                    },
                };
                if key.key != primary.key {
                    aliases
                        .entry(row.ids)
                        .or_default()
                        .push((language as usize, spelling.to_vec()));
                }
                if !shared_primary && language == Language::Chinese && primary.key == key.key {
                    add_abbreviations(&mut abbreviated, reading, row);
                }
                entries[language as usize].push(Entry {
                    spelling,
                    reading,
                    word: row,
                });
            }
        }
        for lane in &mut entries {
            lane.sort_unstable_by(entry_order);
            lane.shrink_to_fit();
        }
        for rows in abbreviated.values_mut() {
            rows.sort_unstable_by(abbreviation_order);
            rows.truncate(ABBREVIATION_ROWS);
            rows.shrink_to_fit();
        }
        let base = if sources[0].is_some() && lexicons[1].is_none() && lexicons[2].is_none() {
            sources[0]
        } else {
            None
        };
        let entries = entries
            .into_iter()
            .enumerate()
            .map(|(i, rows)| {
                Table::new(
                    rows,
                    base,
                    if i == 0 {
                        Language::Chinese
                    } else {
                        Language::English
                    },
                )
            })
            .collect::<Vec<_>>()
            .try_into()
            .ok()
            .unwrap();
        let abbreviated = abbreviated
            .into_iter()
            .map(|(key, rows)| (key, Table::new(rows, base, Language::Chinese)))
            .collect();
        Self {
            search_config: config.candidate_search,
            correction_config: config.pinyin_correction,
            entries,
            abbreviated,
            correction_order: OnceLock::new(),
            resident: None,
            layer: 0,
            paired_ids: HashMap::new(),
            aliases,
            prefixes: Default::default(),
        }
    }

    pub(super) fn user_snapshot(
        resident: Arc<Self>,
        base: &'a Lexicon,
        user: &'a Lexicon,
        config: EngineConfig,
    ) -> Self {
        let mut resident = resident;
        while let Some(parent) = &resident.resident {
            resident = Arc::clone(parent);
        }
        Self::overlay(resident, [Some(base), Some(user), None], 1, config)
    }

    pub(super) fn app_snapshot(
        resident: Arc<Self>,
        base: &'a Lexicon,
        user: Option<&'a Lexicon>,
        app: &'a Lexicon,
        config: EngineConfig,
    ) -> Self {
        let resident = if resident.layer == 2 {
            Arc::clone(resident.resident.as_ref().expect("app parent"))
        } else {
            resident
        };
        Self::overlay(resident, [Some(base), user, Some(app)], 2, config)
    }

    /// Reuse count-only spelling groups. Copy changed groups and dense correction
    /// groups to preserve joint completion and personalized correction limits.
    fn overlay(
        resident: Arc<Self>,
        lexicons: [Option<&'a Lexicon>; 3],
        layer: usize,
        config: EngineConfig,
    ) -> Self {
        let mut sources = [None; 3];
        sources[layer] = lexicons[layer];
        let mut lookup = Self::indexed(sources, lexicons, config, false);
        lookup.layer = layer;
        lookup.resident = Some(resident);
        let resident = lookup.resident.as_ref().expect("overlay parent");
        let overlay = lexicons[layer].expect("overlay resource");
        let base = lexicons[0].expect("resident Main");
        for word in overlay.words() {
            let Some(reading) = word.reading else {
                continue;
            };
            let main_id = overlay
                .shared_word_id(word.id, base)
                .or_else(|| base.find_reading(reading.index, reading.key, word.text));
            let key = main_id.map(|id| u64::from(id.0)).or_else(|| {
                if layer != 2 {
                    return None;
                }
                lexicons[1]?
                    .find_reading(reading.index, reading.key, word.text)
                    .map(|id| (1u64 << 32) | u64::from(id.0))
            });
            if let Some(key) = key {
                lookup.paired_ids.insert(key, word.id);
            }
        }
        let mut affected = BTreeMap::<(usize, Vec<u8>), bool>::new();
        let mut copied: [Vec<Entry<'a>>; 2] = Default::default();
        for (language, entries) in lookup.entries.iter().enumerate() {
            for row in entries.iter() {
                // Every primary Main key is already indexed. A count-only
                // observation can use the resident row, including its aliases.
                let local = if layer == 1 {
                    row.word.ids.user
                } else {
                    row.word.ids.app
                };
                let inherited = local
                    .and_then(|id| overlay.shared_word_id(id, base))
                    .and_then(|id| base.word(id)?.reading)
                    .is_some_and(|r| r.key == row.reading.as_bytes());
                let changed = affected
                    .entry((language, row.spelling.to_vec()))
                    .or_default();
                if !inherited {
                    *changed = true;
                    copied[language].push(row.owned());
                }
                // An observation must also hydrate IDs on inherited aliases that
                // are absent from the changed resource's own lookup keys.
                for parent in resident.layers().into_iter().flatten() {
                    let ids = WordIds {
                        base: row.word.ids.base,
                        user: if parent.layer == 0 {
                            None
                        } else {
                            row.word.ids.user
                        },
                        app: None,
                    };
                    if let Some(aliases) = parent.aliases.get(&ids) {
                        for alias in aliases {
                            affected.entry(alias.clone()).or_default();
                        }
                    }
                }
            }
        }
        for ((language, spelling), changed) in affected {
            if !changed && language != Language::Chinese as usize {
                continue;
            }
            let rows = Rows {
                layers: resident.layers().map(|parent| {
                    parent.map_or(Slice::default(), |parent| {
                        let rows = parent.entries[language].slice();
                        let start = rows.partition(|key| key < spelling.as_slice());
                        let end = start
                            + rows
                                .sub(start..rows.len())
                                .partition(|key| key == spelling.as_slice());
                        rows.sub(start..end)
                    })
                }),
            };
            // Dense correction lists are ranked with personalized counts.
            // Keep those lists local even when all spelling rows are inherited.
            if !changed
                && rows
                    .layers
                    .iter()
                    .all(|s| s.len() <= correction::MAX_ROWS_PER_SPELLING)
            {
                continue;
            }
            rows.visit(|row| {
                let mut row = row.owned();
                row.word = lookup.word(row.word);
                copied[language].push(row);
            });
        }
        for (language, mut rows) in copied.into_iter().enumerate() {
            rows.sort_by(entry_order);
            rows.dedup_by(|right, left| entry_order(left, right).is_eq());
            rows.shrink_to_fit();
            lookup.entries[language] = Table::new(
                rows,
                None,
                if language == 0 {
                    Language::Chinese
                } else {
                    Language::English
                },
            );
        }
        // Construct replacements before borrowing the abbreviation map mutably.
        let abbreviations: Vec<_> = lookup
            .abbreviated
            .iter()
            .map(|(key, rows)| {
                let mut combined: Vec<_> = resident
                    .abbreviations(key)
                    .into_iter()
                    .flat_map(|rows| rows.iter())
                    .map(|row| row.owned())
                    .collect();
                for row in &mut combined {
                    row.word = lookup.word(row.word);
                }
                combined.extend(rows.iter().map(|row| row.owned()));
                combined.sort_by(abbreviation_order);
                combined.dedup_by(|right, left| entry_order(left, right).is_eq());
                combined.truncate(ABBREVIATION_ROWS);
                combined.shrink_to_fit();
                (key.clone(), Table::new(combined, None, Language::Chinese))
            })
            .collect();
        lookup.abbreviated.extend(abbreviations);
        lookup
    }

    fn layers(&self) -> [Option<&Self>; 3] {
        let mut layers = [None; 3];
        let mut current = Some(self);
        while let Some(index) = current {
            layers[index.layer] = Some(index);
            current = index.resident.as_deref();
        }
        layers
    }

    fn word(&self, mut word: Lexeme<'a>) -> Lexeme<'a> {
        if let Some(parent) = &self.resident {
            word = parent.word(word);
        }
        let key = word
            .ids
            .base
            .map(|id| u64::from(id.0))
            .or_else(|| word.ids.user.map(|id| (1u64 << 32) | u64::from(id.0)));
        if let Some(key) = key {
            if self.layer == 1 && word.ids.user.is_none() {
                word.ids.user = self.paired_ids.get(&key).copied();
            } else if self.layer == 2 && word.ids.app.is_none() {
                word.ids.app = self.paired_ids.get(&key).copied();
            }
        }
        word
    }

    fn abbreviations(&self, key: &[u8]) -> Option<Slice<'_, 'a>> {
        self.abbreviated.get(key).map(Table::slice).or_else(|| {
            self.resident
                .as_ref()
                .and_then(|parent| parent.abbreviations(key))
        })
    }

    fn query(&self, language: Language) -> (Rows<'_, 'a>, Query<'_, '_, 'a>) {
        let layers = self.layers();
        let rows = Rows {
            layers: layers.map(|index| {
                index.map_or(Slice::default(), |index| {
                    index.entries[language as usize].slice()
                })
            }),
        };
        let prefixes = Query {
            layers: std::array::from_fn(|i| {
                layers[i].unwrap_or(self).prefixes[language as usize].query(rows.layers[i])
            }),
        };
        (rows, prefixes)
    }

    pub(super) fn personal(phrases: &[PersonalPhrase<'a>], config: EngineConfig) -> Self {
        let mut entries: [Vec<_>; 2] = Default::default();
        for phrase in phrases.iter().take(1_000) {
            let language = match phrase.language {
                CandidateLanguage::Chinese => Language::Chinese,
                CandidateLanguage::English => Language::English,
                _ => continue,
            };
            if phrase.spelling.len() > 64 || phrase.text.is_empty() || phrase.text.len() > 1_024 {
                continue;
            }
            let spelling = if language == Language::English && phrase.spelling.contains('\'') {
                let key: Vec<_> = phrase
                    .spelling
                    .bytes()
                    .filter(|&byte| byte != b'\'')
                    .collect();
                (!key.is_empty() && key.iter().copied().all(english_key_byte))
                    .then_some(Cow::Owned(key))
            } else {
                lookup_spelling(language, phrase.spelling)
            };
            let Some(spelling) = spelling else {
                continue;
            };
            entries[language as usize].push(Entry {
                spelling,
                reading: phrase.spelling,
                word: Lexeme {
                    text: phrase.text,
                    ids: WordIds::default(),
                    language,
                    personal: Some(phrase.pinned),
                    verbatim: false,
                    count: 0,
                },
            });
        }
        for lane in &mut entries {
            lane.sort_unstable_by(|a, b| {
                a.spelling
                    .cmp(&b.spelling)
                    .then_with(|| b.word.personal.cmp(&a.word.personal))
                    .then_with(|| a.word.text.cmp(b.word.text))
                    .then_with(|| a.reading.cmp(b.reading))
            });
        }
        let entries = entries
            .into_iter()
            .enumerate()
            .map(|(i, rows)| {
                Table::new(
                    rows,
                    None,
                    if i == 0 {
                        Language::Chinese
                    } else {
                        Language::English
                    },
                )
            })
            .collect::<Vec<_>>()
            .try_into()
            .ok()
            .unwrap();
        Self {
            search_config: config.candidate_search,
            correction_config: config.pinyin_correction,
            entries,
            abbreviated: HashMap::new(),
            correction_order: OnceLock::new(),
            resident: None,
            layer: 0,
            paired_ids: HashMap::new(),
            aliases: HashMap::new(),
            prefixes: Default::default(),
        }
    }

    pub(super) fn trim_prefixes(&self) {
        for layer in self.layers().into_iter().flatten() {
            for cache in &layer.prefixes {
                cache.trim();
            }
        }
    }

    /// Visit exact lexical spans, then eligible completions at the input end.
    pub(super) fn visit(
        &self,
        language: Language,
        input: &Input<'_>,
        start: usize,
        limit: usize,
        emit: impl FnMut(Match<'a>),
    ) {
        self.visit_after(language, input, start, limit, 0, emit);
    }

    pub(super) fn restore(
        &self,
        saved: super::query::StoredMatch,
        language: Language,
        input: &Input<'_>,
        start: usize,
    ) -> Option<Match<'a>> {
        let end = usize::from(saved.end);
        let row = if saved.abbreviated {
            self.abbreviations(&input.spelling(language)[start..end])?
                .get_by_identity(saved.row)?
        } else {
            self.layers().into_iter().flatten().find_map(|layer| {
                layer.entries[language as usize]
                    .slice()
                    .get_by_identity(saved.row)
            })?
        };
        Some(Match {
            row: Some(row.identity),
            end,
            word: self.word(row.word),
            missing: usize::from(saved.missing),
            reading: row.reading,
            abbreviated: saved.abbreviated,
            correction_cost: 0.0,
            correction_kind: None,
            missing_key_at: None,
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub(super) fn visit_after(
        &self,
        language: Language,
        input: &Input<'_>,
        start: usize,
        limit: usize,
        after: usize,
        mut emit: impl FnMut(Match<'a>),
    ) {
        let (rows, mut prefixes) = self.query(language);
        let spelling = &input.spelling(language)[start..limit];
        let mut pending = Vec::new();
        let mut current = Some((rows, 0, false));
        while let Some((mut rows, from, aliased)) = current.take().or_else(|| pending.pop()) {
            for (depth, &byte) in spelling.iter().enumerate().skip(from) {
                if byte == 0 {
                    break;
                }
                // Branch only into an existing dictionary range ending in lue/lve
                // or nue/nve. Do not rewrite input: lu/lv prefixes must keep their
                // own candidates and scores regardless of the pending remainder.
                let branch_start = aliased && depth == from;
                if !branch_start
                    && language == Language::Chinese
                    && matches!(byte, b'u' | b'v')
                    && depth > 0
                    && matches!(spelling[depth - 1], b'l' | b'n')
                {
                    let alternate = if byte == b'u' { b'v' } else { b'u' };
                    let aliases = prefixes.matching(rows, depth, alternate);
                    let aliases = prefixes.matching(aliases, depth + 1, b'e');
                    if !aliases.is_empty() {
                        pending.push((aliases, depth, true));
                    }
                }
                if !branch_start {
                    rows = prefixes.matching(rows, depth, byte);
                }
                if rows.is_empty() {
                    break;
                }
                let length = depth + 1;
                let end = start + length;
                let (terminals, _) = rows.terminals(length);
                if end > after {
                    let mut separators = input.separators(start, end).peekable();
                    let first_separator = separators.peek().copied();
                    let english = language == Language::English;
                    // A contraction such as "don't" is indexed as "dont".
                    // Only exact surface matches may cross English apostrophes.
                    let contraction = english && first_separator.is_some_and(|cut| cut < length);
                    let eligible = if end == input.len()
                        && (!contraction || rows.first().unwrap().word.personal.is_some())
                    {
                        rows
                    } else {
                        Rows::single(terminals)
                    };
                    let limit =
                        length.saturating_add(self.search_config.completion_missing_letter_limit);
                    eligible.visit_bounded(limit, |row| {
                        if aliased && !matches_umlaut_aliases(row.reading, &spelling[..length]) {
                            return;
                        }
                        let missing = row.spelling.len() - length;
                        let permits_separators = if row.word.personal.is_some() {
                            let required = row
                                .reading
                                .split('\'')
                                .scan(0, |end, part| {
                                    *end += if english {
                                        part.len()
                                    } else {
                                        lookup_syllable(part).len()
                                    };
                                    Some(*end)
                                })
                                .filter(|&cut| cut < row.spelling.len() && cut <= length);
                            required.eq(separators
                                .clone()
                                .filter(|&cut| cut < length || missing != 0))
                        } else if english {
                            first_separator.is_none_or(|cut| cut == length && missing == 0)
                                || (contraction
                                    && missing == 0
                                    && row
                                        .word
                                        .text
                                        .eq_ignore_ascii_case(input.source_span(start, end)))
                        } else {
                            separators.peek().is_none()
                                || matches_separators(row.reading, separators.clone())
                        };
                        if permits_separators
                            && (missing <= self.search_config.completion_missing_letter_limit
                                || row.word.personal.is_some())
                        {
                            emit(Match {
                                row: Some(row.identity),
                                end,
                                word: self.word(row.word),
                                missing,
                                reading: row.reading,
                                abbreviated: false,
                                correction_cost: 0.0,
                                correction_kind: None,
                                missing_key_at: None,
                            });
                        }
                    });
                }
                rows = rows.remaining(length);
            }
        }
        if language == Language::Chinese {
            for end in (start + 2).max(after + 1)..=limit.min(start + 7) {
                let key = &input.spelling(language)[start..end];
                if key.contains(&0) {
                    break;
                }
                let Some(rows) = self.abbreviations(key) else {
                    continue;
                };
                let separators = input.separators(start, end);
                for row in rows.iter() {
                    if separators
                        .clone()
                        .all(|cut| cut == key.len() - 1 || cut == key.len())
                    {
                        emit(Match {
                            row: Some(row.identity),
                            end,
                            word: self.word(row.word),
                            missing: 0,
                            reading: row.reading,
                            abbreviated: true,
                            correction_cost: 0.0,
                            correction_kind: None,
                            missing_key_at: None,
                        });
                    }
                }
            }
        }
    }
}

fn entry_order(left: &Entry<'_>, right: &Entry<'_>) -> std::cmp::Ordering {
    left.spelling
        .cmp(&right.spelling)
        .then_with(|| left.word.text.cmp(right.word.text))
        .then_with(|| left.reading.cmp(right.reading))
        .then_with(|| {
            left.word
                .ids
                .base
                .map(|id| id.0)
                .cmp(&right.word.ids.base.map(|id| id.0))
        })
        .then_with(|| {
            left.word
                .ids
                .user
                .map(|id| id.0)
                .cmp(&right.word.ids.user.map(|id| id.0))
        })
        .then_with(|| {
            left.word
                .ids
                .app
                .map(|id| id.0)
                .cmp(&right.word.ids.app.map(|id| id.0))
        })
}

fn add_abbreviations<'a>(
    index: &mut HashMap<Vec<u8>, Vec<Entry<'a>>>,
    reading: &'a str,
    word: Lexeme<'a>,
) {
    let mut syllables = reading.split('\'');
    let Some(first) = syllables.next().filter(|s| s.len() > 1) else {
        return;
    };
    let Some(second) = syllables.next().filter(|s| s.len() > 1) else {
        return;
    };
    if syllables.next().is_some()
        || !first
            .bytes()
            .chain(second.bytes())
            .all(|byte| byte.is_ascii_lowercase())
    {
        return;
    }
    for key in [
        vec![first.as_bytes()[0], second.as_bytes()[0]],
        [first.as_bytes(), &second.as_bytes()[..1]].concat(),
    ] {
        let rows = index.entry(key).or_default();
        rows.push(Entry {
            spelling: Cow::Borrowed(&[]),
            reading,
            word,
        });
        if rows.len() == ABBREVIATION_ROWS * 2 {
            rows.sort_unstable_by(abbreviation_order);
            rows.truncate(ABBREVIATION_ROWS);
        }
    }
}

fn abbreviation_order(left: &Entry<'_>, right: &Entry<'_>) -> std::cmp::Ordering {
    right
        .word
        .count
        .cmp(&left.word.count)
        .then_with(|| left.word.text.cmp(right.word.text))
        .then_with(|| left.reading.cmp(right.reading))
}

fn lookup_spelling(language: Language, reading: &str) -> Option<Cow<'_, [u8]>> {
    if language == Language::English {
        return (!reading.is_empty()
            && reading.bytes().all(english_key_byte)
            && reading.bytes().any(|byte| byte.is_ascii_alphanumeric()))
        .then(|| {
            if reading.bytes().any(|byte| byte.is_ascii_uppercase()) {
                Cow::Owned(reading.as_bytes().to_ascii_lowercase())
            } else {
                Cow::Borrowed(reading.as_bytes())
            }
        });
    }

    if reading.bytes().all(|byte| byte.is_ascii_lowercase()) && !reading.is_empty() {
        let canonical = lookup_syllable(reading);
        return Some(match canonical {
            Cow::Borrowed(value) => Cow::Borrowed(value.as_bytes()),
            Cow::Owned(value) => Cow::Owned(value.into_bytes()),
        });
    }
    let mut flattened = Vec::with_capacity(reading.len());
    for syllable in reading.split('\'') {
        let syllable = lookup_syllable(syllable);
        if syllable.is_empty() || !syllable.bytes().all(|byte| byte.is_ascii_lowercase()) {
            return None;
        }
        flattened.extend_from_slice(syllable.as_bytes());
    }
    Some(Cow::Owned(flattened))
}

// A flattened lu'e or n'u'e reading must never become an umlaut alias.
// Validate differences at the dictionary's syllable boundaries, including
// an incomplete final syllable offered as a completion.
fn matches_umlaut_aliases(reading: &str, spelling: &[u8]) -> bool {
    let mut offset = 0;
    for syllable in reading.split('\'') {
        let syllable = lookup_syllable(syllable);
        let key = syllable.as_bytes();
        let umlaut = matches!(key, b"lue" | b"lve" | b"nue" | b"nve");
        for (index, &byte) in key.iter().enumerate() {
            let Some(&typed) = spelling.get(offset) else {
                return true;
            };
            if typed != byte && !(umlaut && index == 1 && matches!(typed, b'u' | b'v')) {
                return false;
            }
            offset += 1;
        }
    }
    offset == spelling.len()
}

fn matches_separators(reading: &str, separators: impl Iterator<Item = usize>) -> bool {
    let mut ends = reading.split('\'').scan(0, |end, syllable| {
        *end += lookup_syllable(syllable).len();
        Some(*end)
    });
    for separator in separators {
        if ends.find(|&end| end >= separator) != Some(separator) {
            return false;
        }
    }
    true
}

fn lookup_syllable(syllable: &str) -> Cow<'_, str> {
    let lower = if syllable.contains(|character: char| character.is_uppercase()) {
        Cow::Owned(syllable.to_lowercase())
    } else {
        Cow::Borrowed(syllable)
    };
    let canonical = match lower.as_ref() {
        "lue" | "nue" => Cow::Borrowed(lower.as_ref()),
        spelling => canonical_syllable(spelling),
    };
    match canonical {
        Cow::Owned(value) => Cow::Owned(value),
        Cow::Borrowed(value) => match &lower {
            Cow::Borrowed(original) if value == *original => Cow::Borrowed(original),
            _ => Cow::Owned(value.to_owned()),
        },
    }
}

pub(crate) struct RuntimeLookup {
    pub(super) languages: si_runtime::Array<u8>,
    entries: [table::RuntimeTable; 2],
    abbreviated: Vec<(si_runtime::Array<u8>, table::RuntimeTable)>,
}

impl RuntimeLookup {
    pub(crate) fn write(base: &Lexicon, out: &mut si_runtime::Writer) {
        // Use only public dictionary counts. Stable ID breaks frequency ties.
        const HOT_WORDS: usize = 65_536;
        let mut order: Vec<_> = (0..base.len()).collect();
        let mut frequent = vec![false; base.len()];
        if order.len() > HOT_WORDS {
            order.select_nth_unstable_by_key(HOT_WORDS, |&id| {
                (std::cmp::Reverse(base.counts()[id]), id)
            });
        }
        for &id in order.iter().take(HOT_WORDS) {
            frequent[id] = true;
        }
        for word in base.words() {
            if word.text.chars().count() == 1 {
                frequent[word.id.0 as usize] = true;
            }
        }
        // Context-only scoring needs the language but no reading bytes when
        // there are no overlay IDs to pair. Keep two bits per base word.
        let mut languages = vec![0u8; base.len().div_ceil(4)];
        for word in base.words() {
            if let Some(language) = word.reading.and_then(|r| Language::from_index(r.index)) {
                let id = word.id.0 as usize;
                languages[id / 4] |= (language as u8 + 1) << ((id % 4) * 2);
            }
        }
        out.array(&languages);
        let lookup = Lookup::base(base, EngineConfig::default());
        for table in &lookup.entries {
            table.write(out, &frequent);
        }
        let mut abbreviated: Vec<_> = lookup.abbreviated.into_iter().collect();
        abbreviated.sort_unstable_by(|a, b| a.0.cmp(&b.0));
        out.array(&[abbreviated.len() as u32]);
        for (key, table) in abbreviated {
            out.array(&key);
            table.write(out, &frequent);
        }
    }

    pub(crate) fn read(input: &mut si_runtime::Reader, base: &Lexicon) -> std::io::Result<Self> {
        let languages = input.array::<u8>()?;
        if languages.len() != base.len().div_ceil(4) {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
        let entries = [
            table::RuntimeTable::read(input, base)?,
            table::RuntimeTable::read(input, base)?,
        ];
        let count = input.array::<u32>()?;
        let &[count] = &*count else {
            return Err(std::io::ErrorKind::InvalidData.into());
        };
        let mut abbreviated = Vec::new();
        for _ in 0..count {
            let key = input.array()?;
            let table = table::RuntimeTable::read(input, base)?;
            abbreviated.push((key, table));
        }
        Ok(Self {
            languages,
            entries,
            abbreviated,
        })
    }

    pub(super) fn bind<'a>(&'a self, base: &'a Lexicon, config: EngineConfig) -> Lookup<'a> {
        let entries = Language::ALL.map(|lang| self.entries[lang as usize].bind(base, lang));
        let abbreviated = self
            .abbreviated
            .iter()
            .map(|(key, table)| (key.to_vec(), table.bind(base, Language::Chinese)))
            .collect();
        let mut aliases: HashMap<_, Vec<_>> = HashMap::new();
        for (language, table) in self.entries.iter().enumerate() {
            for (id, spelling) in table.aliases() {
                let ids = WordIds {
                    base: Some(id),
                    ..WordIds::default()
                };
                aliases
                    .entry(ids)
                    .or_default()
                    .push((language, spelling.to_vec()));
            }
        }
        Lookup {
            search_config: config.candidate_search,
            correction_config: config.pinyin_correction,
            entries,
            abbreviated,
            aliases,
            correction_order: OnceLock::new(),
            resident: None,
            layer: 0,
            paired_ids: HashMap::new(),
            prefixes: Default::default(),
        }
    }
}

#[cfg(test)]
mod snapshot_tests {
    use super::*;

    #[test]
    fn streamed_base_matches_general_index_for_aliases_unicode_and_personal_boundaries() {
        let mut base = Lexicon::new();
        for (index, key, text, count) in [
            (0, "xi'an", "西安", 10),
            (0, "xian", "先", 20),
            (0, "lü'se", "绿色", 30),
            (0, "lu:'se", "綠色", 40),
            (0, "ni'hao", "你好", 50),
            (0, "ni'hao", "拟好", 60),
            (1, "Hello", "Hello", 70),
            (1, "hello", "hello", 80),
            (1, "e", "é", 90),
            (1, "e", "e\u{301}", 100),
        ] {
            let id = base
                .add_reading(si_lexicon::IndexId(index), key.as_bytes(), text, count)
                .unwrap();
            if text == "西安" {
                base.add_key(si_lexicon::IndexId(0), b"si'an", id).unwrap();
            }
            if text == "Hello" {
                base.add_key(si_lexicon::IndexId(0), b"ha'lo", id).unwrap();
            }
        }
        let config = EngineConfig::default();
        let fast = Lookup::new(&base, None, None, config);
        let general = Lookup::indexed(
            [Some(&base), None, None],
            [Some(&base), None, None],
            config,
            true,
        );
        for lane in 0..2 {
            let rows = |lookup: &Lookup<'_>| {
                lookup.entries[lane]
                    .iter()
                    .map(|row| {
                        (
                            row.spelling.to_vec(),
                            row.reading.to_owned(),
                            row.word.text.to_owned(),
                            row.word.ids,
                            row.word.count,
                        )
                    })
                    .collect::<Vec<_>>()
            };
            assert_eq!(rows(&fast), rows(&general));
        }
        for key in [b"nh".as_slice(), b"nih", b"xa"] {
            let rows = |lookup: &Lookup<'_>| {
                lookup
                    .abbreviations(key)
                    .into_iter()
                    .flat_map(|rows| rows.iter())
                    .map(|row| {
                        (
                            row.reading.to_owned(),
                            row.word.text.to_owned(),
                            row.word.ids,
                            row.word.count,
                        )
                    })
                    .collect::<Vec<_>>()
            };
            assert_eq!(rows(&fast), rows(&general));
        }
    }

    #[test]
    fn merged_runs_stop_at_overlay_boundaries_and_keep_all_winning_homophones() {
        let make = |entries: &[(&str, &str)]| {
            let mut lexicon = Lexicon::new();
            for &(key, text) in entries {
                lexicon
                    .add_reading(si_lexicon::IndexId(0), key.as_bytes(), text, 10)
                    .unwrap();
            }
            lexicon
        };
        let base = make(&[
            ("ba", "八"),
            ("ban", "班"),
            ("bao", "包"),
            ("bei", "北"),
            ("bi", "笔"),
        ]);
        let user = make(&[("ban", "半"), ("bao", "保"), ("ben", "本")]);
        let app = make(&[("bao", "宝"), ("bao", "报"), ("bian", "边")]);
        let lookups = [&base, &user, &app]
            .map(|lexicon| Lookup::new(lexicon, None, None, EngineConfig::default()));
        let rows = Rows {
            layers: lookups.each_ref().map(|lookup| lookup.entries[0].slice()),
        };
        let mut texts = Vec::new();
        rows.visit(|row| texts.push(row.word.text));
        assert_eq!(texts, ["八", "半", "宝", "报", "北", "本", "笔", "边"]);
        let mut visited = Vec::new();
        assert!(rows.any(|row| {
            visited.push(row.word.text);
            row.word.text == "宝"
        }));
        assert_eq!(visited, ["八", "半", "宝"]);
    }

    #[test]
    fn user_and_app_snapshots_share_one_base_and_only_store_affected_spellings() {
        let mut base = Lexicon::new();
        for i in 0..4096 {
            let text = format!("synthetic{i}");
            base.add_reading(si_lexicon::IndexId(1), text.as_bytes(), &text, 10)
                .unwrap();
        }
        let make_overlay = |text: &str| {
            let mut lexicon = Lexicon::new();
            lexicon
                .add_reading(si_lexicon::IndexId(1), b"synthetic1", "synthetic1", 100)
                .unwrap();
            lexicon
                .add_reading(si_lexicon::IndexId(1), text.as_bytes(), text, 10)
                .unwrap();
            lexicon
        };
        let user_lexicon = make_overlay("userzxq");
        let app = make_overlay("appzxq");
        let config = EngineConfig::default();
        let root = Arc::new(Lookup::new(&base, None, None, config));
        let user = Arc::new(Lookup::user_snapshot(
            Arc::clone(&root),
            &base,
            &user_lexicon,
            config,
        ));
        let app = Lookup::app_snapshot(Arc::clone(&user), &base, Some(&user_lexicon), &app, config);
        assert!(std::ptr::eq(app.layers()[0].unwrap(), &*root));
        assert!(std::ptr::eq(app.layers()[1].unwrap(), &*user));
        assert_eq!(root.entries[1].len(), 4096);
        assert_eq!(user.entries[1].len(), 2);
        assert_eq!(app.entries[1].len(), 2);
    }
}
