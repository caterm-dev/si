mod correction;
mod prefix;
mod rows;

pub(super) use correction::CorrectionBudget;

use rows::{Query, Rows};
use si_lexicon::WordId;
use std::borrow::Cow;
use std::collections::{BTreeSet, HashMap};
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
    pub(super) end: usize,
    pub(super) word: Lexeme<'a>,
    pub(super) missing: usize,
    reading: &'a str,
    abbreviated: bool,
    pub(super) correction_cost: f64,
    pub(super) correction_kind: Option<super::CorrectionKind>,
}

impl Match<'_> {
    pub(super) fn verbatim(text: &str, end: usize) -> Match<'_> {
        Match {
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
        }
    }

    pub(super) fn cuts(self, start: usize, input: &Input<'_>) -> Vec<usize> {
        let mut cuts = Vec::new();
        if self.word.language == Language::Chinese
            && !self.abbreviated
            && self.correction_cost == 0.0
        {
            let mut position = start;
            for syllable in self.reading.split('\'') {
                position += lookup_syllable(syllable).len();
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
    entries: [Vec<Entry<'a>>; 2],
    abbreviated: HashMap<Vec<u8>, Vec<Entry<'a>>>,
    correction_order: OnceLock<HashMap<Vec<u8>, correction::CorrectionRows>>,
    resident: Option<Arc<Lookup<'a>>>,
    app_ids: HashMap<WordIds, WordId>,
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
        let lexicons = [Some(base), user, app];
        Self::indexed(lexicons, lexicons, config, true)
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
                            other.find_reading(primary.index, primary.key, word.text)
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
                    count: if !skip_duplicates {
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
                if language == Language::Chinese && primary.key == key.key {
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
        }
        for rows in abbreviated.values_mut() {
            rows.sort_unstable_by(abbreviation_order);
            rows.truncate(ABBREVIATION_ROWS);
        }
        Self {
            search_config: config.candidate_search,
            correction_config: config.pinyin_correction,
            entries,
            abbreviated,
            correction_order: OnceLock::new(),
            resident: None,
            app_ids: HashMap::new(),
            aliases,
            prefixes: Default::default(),
        }
    }

    pub(super) fn app_snapshot(
        resident: Arc<Self>,
        base: &'a Lexicon,
        user: Option<&'a Lexicon>,
        app: &'a Lexicon,
        config: EngineConfig,
    ) -> Self {
        let resident = resident.resident.clone().unwrap_or(resident);
        let mut lookup = Self::indexed(
            [None, None, Some(app)],
            [Some(base), user, Some(app)],
            config,
            false,
        );
        for word in app.words() {
            let Some(reading) = word.reading else {
                continue;
            };
            let ids = WordIds {
                base: base.find_reading(reading.index, reading.key, word.text),
                user: user
                    .and_then(|user| user.find_reading(reading.index, reading.key, word.text)),
                app: None,
            };
            if ids.base.is_some() || ids.user.is_some() {
                lookup.app_ids.insert(ids, word.id);
            }
        }
        let mut affected = BTreeSet::new();
        for (language, entries) in lookup.entries.iter().enumerate() {
            for row in entries {
                affected.insert((language, row.spelling.to_vec()));
                let ids = WordIds {
                    app: None,
                    ..row.word.ids
                };
                if let Some(aliases) = resident.aliases.get(&ids) {
                    affected.extend(aliases.iter().cloned());
                }
            }
        }
        let mut copied: [Vec<Entry<'a>>; 2] = Default::default();
        for (language, spelling) in affected {
            let rows = &resident.entries[language];
            let start = rows.partition_point(|row| row.spelling.as_ref() < spelling.as_slice());
            for row in rows[start..]
                .iter()
                .take_while(|row| row.spelling.as_ref() == spelling.as_slice())
            {
                let mut row = row.clone();
                row.word = lookup.app_word(row.word);
                copied[language].push(row);
            }
        }
        for (language, mut rows) in copied.into_iter().enumerate() {
            rows.append(&mut lookup.entries[language]);
            rows.sort_by(entry_order);
            rows.dedup_by(|right, left| entry_order(left, right).is_eq());
            lookup.entries[language] = rows;
        }
        for (key, app_rows) in &mut lookup.abbreviated {
            let mut combined: Vec<_> = resident
                .abbreviated
                .get(key)
                .into_iter()
                .flatten()
                .cloned()
                .collect();
            // Duplicates retain the resident lexical count used by abbreviation limits.
            for row in app_rows.iter_mut() {
                if let Some(old) = combined.iter().find(|old| {
                    old.reading == row.reading
                        && old.word.text == row.word.text
                        && old.word.ids.base == row.word.ids.base
                        && old.word.ids.user == row.word.ids.user
                }) {
                    row.word.count = old.word.count;
                }
            }
            combined.append(app_rows);
            combined.sort_by(abbreviation_order);
            combined.dedup_by(|right, left| {
                left.reading == right.reading
                    && left.word.text == right.word.text
                    && left.word.ids.base == right.word.ids.base
                    && left.word.ids.user == right.word.ids.user
            });
            combined.truncate(ABBREVIATION_ROWS);
            *app_rows = combined;
        }
        lookup.resident = Some(resident);
        lookup
    }

    fn app_word(&self, mut word: Lexeme<'a>) -> Lexeme<'a> {
        if word.ids.app.is_none() {
            word.ids.app = self.app_ids.get(&word.ids).copied();
        }
        word
    }

    fn query(&self, language: Language) -> (Rows<'_, 'a>, Query<'_, '_, 'a>) {
        let resident = self.resident.as_deref().unwrap_or(self);
        let base = resident.entries[language as usize].as_slice();
        let app = if self.resident.is_some() {
            self.entries[language as usize].as_slice()
        } else {
            &[]
        };
        (
            Rows { base, app },
            Query {
                base: resident.prefixes[language as usize].query(base),
                app: self.prefixes[language as usize].query(app),
            },
        )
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
        Self {
            search_config: config.candidate_search,
            correction_config: config.pinyin_correction,
            entries,
            abbreviated: HashMap::new(),
            correction_order: OnceLock::new(),
            resident: None,
            app_ids: HashMap::new(),
            aliases: HashMap::new(),
            prefixes: Default::default(),
        }
    }

    /// Visit exact lexical spans, then eligible completions at the input end.
    pub(super) fn visit(
        &self,
        language: Language,
        input: &Input<'_>,
        start: usize,
        limit: usize,
        mut emit: impl FnMut(Match<'a>),
    ) {
        let (mut rows, mut prefixes) = self.query(language);
        for (depth, &byte) in input.spelling(language)[start..limit].iter().enumerate() {
            if byte == 0 {
                break;
            }
            rows = prefixes.matching(rows, depth, byte);
            if rows.is_empty() {
                break;
            }
            let length = depth + 1;
            let end = start + length;
            let (terminals, _) = rows.terminals(length);
            let eligible = if end == input.len() {
                rows
            } else {
                Rows {
                    base: terminals,
                    app: &[],
                }
            };
            let mut separators = input.separators(start, end).peekable();
            let first_separator = separators.peek().copied();
            let english = language == Language::English;
            if english
                && first_separator.is_some_and(|cut| cut < length)
                && rows.first().unwrap().word.personal.is_none()
            {
                break;
            }
            eligible.visit(|row| {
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
                } else {
                    separators.peek().is_none()
                        || matches_separators(row.reading, separators.clone())
                };
                if permits_separators
                    && (missing <= self.search_config.completion_missing_letter_limit
                        || row.word.personal.is_some())
                {
                    emit(Match {
                        end,
                        word: self.app_word(row.word),
                        missing,
                        reading: row.reading,
                        abbreviated: false,
                        correction_cost: 0.0,
                        correction_kind: None,
                    });
                }
            });
            rows = rows.remaining(length);
        }
        if language == Language::Chinese {
            for end in (start + 2)..=limit.min(start + 7) {
                let key = &input.spelling(language)[start..end];
                if key.contains(&0) {
                    break;
                }
                let Some(rows) = self.abbreviated.get(key).or_else(|| {
                    self.resident
                        .as_ref()
                        .and_then(|resident| resident.abbreviated.get(key))
                }) else {
                    continue;
                };
                let separators = input.separators(start, end);
                for row in rows {
                    if separators
                        .clone()
                        .all(|cut| cut == key.len() - 1 || cut == key.len())
                    {
                        emit(Match {
                            end,
                            word: self.app_word(row.word),
                            missing: 0,
                            reading: row.reading,
                            abbreviated: true,
                            correction_cost: 0.0,
                            correction_kind: None,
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
