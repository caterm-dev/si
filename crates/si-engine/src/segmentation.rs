//! Frequency-scored segmentation of written text against immutable lexicons.

mod addresses;
mod histories;

use std::ops::Range;
use std::sync::Arc;

use si_lexicon::{Lexicon, Word, WordId};

use crate::han;
use crate::pinyin::{canonical_syllable, word_reading};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SegmentKind {
    Word(WordId),
    UserWord(WordId),
    NewEnglishWord,
    /// Only the scheme and host enter the user lexicon.
    WebAddress {
        host_end: usize,
        user_info_bytes: usize,
    },
    Letter,
    Number,
    Ambiguous,
    Unknown,
    Space,
    Boundary,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Segment {
    /// UTF-8 byte range into the original text.
    pub range: Range<usize>,
    pub kind: SegmentKind,
}

/// An index over exact output spellings, shared by all paragraphs in one import.
pub struct Segmenter<'a> {
    lexicon: &'a Lexicon,
    user: Option<&'a Lexicon>,
    entries: Arc<si_runtime::Array<Entry>>,
    search_ids: Option<Arc<si_runtime::Array<u32>>>,
    overlay: Vec<Entry>,
    total: f64,
    normalize_inherited: bool,
    unknown_score: f64,
}

// User observations add at most this many pseudo-counts per written word.
const USER_COUNT_LIMIT: f64 = 32.0;

// One bit expressed in the natural-log units used by path scores.
const SEGMENT_PENALTY: f64 = std::f64::consts::LN_2;

// Only dictionary word/user-word identities belong in the retained index. The
// larger public SegmentKind also represents transient URLs and other input spans.
#[derive(Clone, Copy)]
#[repr(C)]
struct StoredKind {
    id: WordId,
    user: u16,
    ambiguous: u16,
}
impl StoredKind {
    fn segment(self) -> SegmentKind {
        if self.ambiguous != 0 {
            SegmentKind::Ambiguous
        } else if self.user != 0 {
            SegmentKind::UserWord(self.id)
        } else {
            SegmentKind::Word(self.id)
        }
    }
}
#[derive(Clone, Copy)]
#[repr(C)]
struct Entry {
    kind: StoredKind,
    score: f64,
    mass: f64,
}
// SAFETY: repr(C) WordId/u16/u16 followed by two f64s. All bit patterns
// are valid, and neither record contains padding, pointers or references.
unsafe impl si_runtime::Element for Entry {}
const _: () = assert!(size_of::<Entry>() == 24);

/// Written-text queries binary search a small subset of the full index.
/// The order and exact f64 scores are inherited from the regular builder.
pub(crate) struct RuntimeSegments {
    search_ids: Arc<si_runtime::Array<u32>>,
    entries: Arc<si_runtime::Array<Entry>>,
    total: f64,
}

impl RuntimeSegments {
    pub(crate) fn write(lexicon: &Lexicon, out: &mut si_runtime::Writer) {
        let base = Segmenter::new(lexicon);
        out.array(&[base.total.to_bits()]);
        // Binary search touches many distant pages. Keep just the ordinals
        // together so only actual matches need the full scoring record.
        out.array(
            &base
                .entries
                .iter()
                .map(|row| row.kind.id.0)
                .collect::<Vec<_>>(),
        );
        out.cold_array(&base.entries);
    }

    pub(crate) fn read(lexicon: &Lexicon, input: &mut si_runtime::Reader) -> std::io::Result<Self> {
        let totals = input.array::<u64>()?;
        let &[total] = &*totals else {
            return Err(std::io::ErrorKind::InvalidData.into());
        };
        let total = f64::from_bits(total);
        let search_ids = input.array::<u32>()?;
        let entries = input.cold_array::<Entry>()?;
        if !total.is_finite()
            || total < 0.5
            || entries.len() > lexicon.len()
            || search_ids.len() != entries.len()
            || search_ids.iter().any(|&id| id as usize >= lexicon.len())
            || (input.full_validation()
                && !entries
                    .iter()
                    .map(|row| row.kind.id.0)
                    .eq(search_ids.iter().copied()))
            || (input.full_validation()
                && entries.iter().any(|entry| {
                    entry.kind.id.0 as usize >= lexicon.len()
                        || entry.kind.user != 0
                        || entry.kind.ambiguous > 1
                        || !entry.score.is_finite()
                        || !entry.mass.is_finite()
                }))
        {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
        Ok(Self {
            entries: Arc::new(entries),
            search_ids: Arc::new(search_ids),
            total,
        })
    }

    pub(crate) fn bind<'a>(&self, lexicon: &'a Lexicon) -> Segmenter<'a> {
        Segmenter {
            lexicon,
            user: None,
            entries: Arc::clone(&self.entries),
            search_ids: Some(Arc::clone(&self.search_ids)),
            overlay: Vec::new(),
            total: self.total,
            normalize_inherited: false,
            unknown_score: (0.5 / self.total).ln() - SEGMENT_PENALTY,
        }
    }
}

#[derive(Clone, Copy)]
struct EntryView<'a> {
    text: &'a str,
    kind: SegmentKind,
    score: f64,
    mass: f64,
}
impl Entry {
    fn text<'a>(self, base: &'a Lexicon, user: Option<&'a Lexicon>) -> &'a str {
        let lexicon = if self.kind.user != 0 {
            user.expect("user entry")
        } else {
            base
        };
        lexicon.text(self.kind.id).expect("segment word")
    }
    fn view<'a>(self, base: &'a Lexicon, user: Option<&'a Lexicon>) -> EntryView<'a> {
        EntryView {
            text: self.text(base, user),
            kind: self.kind.segment(),
            score: self.score,
            mass: self.mass,
        }
    }
}

#[derive(Clone, Copy)]
struct Step {
    score: f64,
    previous: usize,
    kind: SegmentKind,
}

impl<'a> Segmenter<'a> {
    pub fn new(lexicon: &'a Lexicon) -> Self {
        Self::with_overlay(lexicon, None)
    }

    pub(crate) fn base_lexicon(&self) -> Option<&'a Lexicon> {
        self.user.is_none().then_some(self.lexicon)
    }

    pub(crate) fn with_user(lexicon: &'a Lexicon, user: &'a Lexicon) -> Self {
        Self::with_overlay(lexicon, Some(user))
    }

    fn with_overlay(lexicon: &'a Lexicon, user: Option<&'a Lexicon>) -> Self {
        let mut base = lexicon
            .words_by_text()
            .map(|word| {
                let observed = user.and_then(|user| {
                    let reading = word.reading?;
                    user.find_reading(reading.index, reading.key, word.text)
                        .and_then(|id| user.word(id))
                });
                (
                    word.text,
                    SegmentKind::Word(word.id),
                    word.count as f64,
                    observed.map_or(0.0, |word| word.count as f64),
                )
            })
            .peekable();
        let mut additional = user
            .into_iter()
            .flat_map(Lexicon::words_by_text)
            .filter(|word| is_user_only(lexicon, *word))
            .map(|word| {
                (
                    word.text,
                    SegmentKind::UserWord(word.id),
                    0.0,
                    word.count as f64,
                )
            })
            .peekable();
        let mut entries = Vec::with_capacity(lexicon.len() + user.map_or(0, Lexicon::len));
        let mut rows = Vec::new();
        while base.peek().is_some() || additional.peek().is_some() {
            let text = match (base.peek(), additional.peek()) {
                (Some(a), Some(b)) => a.0.min(b.0),
                (Some(a), None) | (None, Some(a)) => a.0,
                (None, None) => unreachable!(),
            };
            rows.clear();
            while base.peek().is_some_and(|row| row.0 == text) {
                rows.push(base.next().unwrap());
            }
            while additional.peek().is_some_and(|row| row.0 == text) {
                rows.push(additional.next().unwrap());
            }
            // Only readings of one written form need sorting to preserve the exact
            // floating-point sum order; do not allocate full-dictionary build rows.
            rows.sort_unstable_by(|a, b| a.2.total_cmp(&b.2).then_with(|| a.3.total_cmp(&b.3)));
            let (_, mut kind, _, _) = rows[0];
            let end = rows.len();
            let base_count: f64 = rows[..end].iter().map(|row| row.2).sum();
            let user_count: f64 = rows[..end].iter().map(|row| row.3).sum();
            if end > 1
                || matches!(kind, SegmentKind::Word(id)
                if lexicon.word(id).unwrap().reading.is_none())
            {
                kind = SegmentKind::Ambiguous;
            }
            let (id, is_user) = match rows[0].1 {
                SegmentKind::Word(id) => (id, false),
                SegmentKind::UserWord(id) => (id, true),
                _ => unreachable!("dictionary identity"),
            };
            entries.push(Entry {
                kind: StoredKind {
                    id,
                    user: u16::from(is_user),
                    ambiguous: u16::from(kind == SegmentKind::Ambiguous),
                },
                score: base_count + user_count.min(USER_COUNT_LIMIT) + 1.0,
                mass: base_count + user_count.min(USER_COUNT_LIMIT) + 1.0,
            });
        }
        // Add-one word smoothing and a half-count unknown outcome. Precompute logs
        // once per immutable index, outside the per-request segmentation path.
        let total = 0.5 + entries.iter().map(|entry| entry.score).sum::<f64>();
        for entry in &mut entries {
            entry.score = (entry.score / total).ln() - SEGMENT_PENALTY;
        }
        entries.shrink_to_fit();
        Self {
            lexicon,
            user,
            entries: Arc::new(entries.into()),
            search_ids: None,
            overlay: Vec::new(),
            total,
            normalize_inherited: false,
            unknown_score: (0.5 / total).ln() - SEGMENT_PENALTY,
        }
    }

    /// Build only changed written forms over a resident base-only segmenter.
    /// The base table and its precomputed scores remain shared across app switches.
    pub(crate) fn with_shared_user(base: &Self, user: &'a Lexicon) -> Self {
        assert!(base.user.is_none());
        let mut words: Vec<_> = user.words().filter(|word| word.reading.is_some()).collect();
        words.sort_unstable_by(|left, right| {
            left.text
                .cmp(right.text)
                .then_with(|| left.count.cmp(&right.count))
        });
        let mut overlay = Vec::new();
        let mut total = base.total;
        for words in words.chunk_by(|left, right| left.text == right.text) {
            let text = words[0].text;
            let original = base
                .entries
                .binary_search_by_key(&text, |row| row.text(base.lexicon, base.user))
                .ok()
                .map(|index| base.entries[index]);
            // Match the eager segmenter's count order exactly, including multiple readings.
            let mut observed: Vec<_> = words
                .iter()
                .filter(|word| !is_user_only(base.lexicon, **word))
                .map(|word| {
                    let reading = word.reading.expect("paired reading");
                    let id = base
                        .lexicon
                        .find_reading(reading.index, reading.key, word.text)
                        .expect("paired ID");
                    (
                        base.lexicon.word(id).unwrap().count as f64,
                        word.count as f64,
                    )
                })
                .collect();
            observed.extend(
                words
                    .iter()
                    .filter(|word| is_user_only(base.lexicon, **word))
                    .map(|word| (0.0, word.count as f64)),
            );
            observed.sort_unstable_by(|left, right| {
                left.0
                    .total_cmp(&right.0)
                    .then_with(|| left.1.total_cmp(&right.1))
            });
            let observed: f64 = observed.iter().map(|row| row.1).sum();
            let additions = words
                .iter()
                .filter(|word| is_user_only(base.lexicon, **word))
                .count();
            if original.is_none() && additions == 0 {
                continue;
            }
            let kind = match original {
                Some(row) if additions == 0 => row.kind.segment(),
                Some(_) => SegmentKind::Ambiguous,
                None if additions == 1 => SegmentKind::UserWord(
                    words
                        .iter()
                        .find(|word| is_user_only(base.lexicon, **word))
                        .unwrap()
                        .id,
                ),
                None => SegmentKind::Ambiguous,
            };
            let mass = original.map_or(1.0, |row| row.mass) + observed.min(USER_COUNT_LIMIT);
            total += mass - original.map_or(0.0, |row| row.mass);
            let mut stored = original.map_or_else(
                || StoredKind {
                    id: words[0].id,
                    user: 1,
                    ambiguous: 0,
                },
                |row| row.kind,
            );
            stored.ambiguous = u16::from(kind == SegmentKind::Ambiguous);
            overlay.push(Entry {
                kind: stored,
                mass,
                score: 0.0,
            });
        }
        for row in &mut overlay {
            row.score = (row.mass / total).ln() - SEGMENT_PENALTY;
        }
        overlay.shrink_to_fit();
        Self {
            lexicon: base.lexicon,
            user: Some(user),
            entries: Arc::clone(&base.entries),
            search_ids: base.search_ids.clone(),
            overlay,
            total,
            normalize_inherited: base.total != total,
            unknown_score: (0.5 / total).ln() - SEGMENT_PENALTY,
        }
    }

    /// Written-form suffixes and counts from the immutable base index.
    pub(crate) fn base_completions<'s>(
        &'s self,
        prefix: &'s str,
    ) -> impl Iterator<Item = (&'a str, f64)> + 's {
        assert!(self.user.is_none());
        let start = self
            .entries
            .partition_point(|row| row.text(self.lexicon, None) <= prefix);
        self.entries[start..].iter().map_while(move |row| {
            let suffix = row.text(self.lexicon, None).strip_prefix(prefix)?;
            Some((suffix, row.mass - 1.0))
        })
    }

    /// Choose the highest-scoring complete path, preserving exact source byte ranges.
    /// ASCII runs keep their existing whole-run/known-spelling rules.
    pub fn segment(&self, text: &str) -> std::vec::IntoIter<Segment> {
        self.segment_text(text, false)
    }

    pub(crate) fn segment_user_ingest(&self, text: &str) -> std::vec::IntoIter<Segment> {
        self.segment_text(text, true)
    }

    fn segment_text(&self, text: &str, recognize_addresses: bool) -> std::vec::IntoIter<Segment> {
        let recognize_email = recognize_addresses && text.as_bytes().contains(&b'@');
        let mut steps = vec![None; text.len() + 1];
        steps[0] = Some(Step {
            score: 0.0,
            previous: 0,
            kind: SegmentKind::Boundary,
        });
        for (start, _) in text.char_indices() {
            let Some(previous) = steps[start] else {
                continue;
            };
            let mut offer = |length: usize, kind: SegmentKind, score: f64| {
                let next = Step {
                    score: previous.score + score,
                    previous: start,
                    kind,
                };
                let slot = &mut steps[start + length];
                // Equal scores prefer the longer final edge. Traversal and ties are
                // independent of lexicon word-ID allocation.
                if slot.is_none_or(|old: Step| {
                    next.score > old.score
                        || (next.score == old.score && next.previous < old.previous)
                }) {
                    *slot = Some(next);
                }
            };
            self.visit_edges(
                text,
                start,
                recognize_addresses,
                recognize_email,
                &mut offer,
            );
        }
        let mut segments = Vec::new();
        let mut end = text.len();
        while end != 0 {
            let step = steps[end].expect("every source scalar has a fallback");
            let range = step.previous..end;
            let kind = self.resolved_kind(&text[range.clone()], step.kind);
            segments.push(Segment { range, kind });
            end = step.previous;
        }
        segments.reverse();
        segments.into_iter()
    }

    fn resolved_kind(&self, surface: &str, kind: SegmentKind) -> SegmentKind {
        if kind == SegmentKind::Ambiguous && surface.chars().all(han::is_han) {
            self.resolve_han(surface).unwrap_or(kind)
        } else {
            kind
        }
    }

    fn visit_edges(
        &self,
        text: &str,
        start: usize,
        recognize_addresses: bool,
        recognize_email: bool,
        mut offer: impl FnMut(usize, SegmentKind, f64),
    ) {
        let remaining = &text[start..];
        let first = remaining.chars().next().expect("source scalar boundary");
        let preceding = text.as_bytes()[..start].last().copied();
        if recognize_email && let Some(length) = addresses::email_prefix_len(remaining, preceding) {
            offer(length, SegmentKind::NewEnglishWord, self.unknown_score);
            return;
        }
        if first.is_ascii_alphanumeric() {
            let url = if recognize_addresses && !matches!(preceding, Some(b'@' | b'.')) {
                addresses::web_prefix(remaining)
            } else {
                None
            };
            let (length, kind, score) = match url {
                Some(url) => (
                    url.consumed_bytes,
                    SegmentKind::WebAddress {
                        host_end: url.host_end,
                        user_info_bytes: url.user_info_bytes,
                    },
                    self.unknown_score,
                ),
                None => self.ascii(remaining, first, recognize_addresses),
            };
            offer(length, kind, score);
        } else if first.is_alphanumeric() {
            self.matches(remaining, |length, entry| {
                offer(length, entry.kind, entry.score)
            });
            // A single unknown scalar remains available even when a longer word
            // matches, so a poor match cannot hide a better following word.
            offer(first.len_utf8(), SegmentKind::Unknown, self.unknown_score);
        } else {
            let kind = match first {
                '\r' | '\n' | '\u{2028}' | '\u{2029}' => SegmentKind::Boundary,
                character if character.is_whitespace() => SegmentKind::Space,
                _ => SegmentKind::Boundary,
            };
            offer(first.len_utf8(), kind, 0.0);
        }
    }

    fn resolve_han(&self, surface: &str) -> Option<SegmentKind> {
        let prediction = word_reading(surface)?;
        let base = self
            .lexicon
            .words_for_text(surface)
            .map(|word| (word, SegmentKind::Word(word.id)));
        let user = self
            .user
            .into_iter()
            .flat_map(|lexicon| lexicon.words_for_text(surface))
            .filter(|word| is_user_only(self.lexicon, *word))
            .map(|word| (word, SegmentKind::UserWord(word.id)));
        let mut matches = base.chain(user).filter(|(word, _)| {
            word.reading
                .and_then(|reading| std::str::from_utf8(reading.key).ok())
                .is_some_and(|key| {
                    key.split('\'')
                        .map(canonical_syllable)
                        .eq(prediction.split('\''))
                })
        });
        let (_, kind) = matches.next()?;
        matches.next().is_none().then_some(kind)
    }

    fn ascii(
        &self,
        text: &str,
        first: char,
        recognize_addresses: bool,
    ) -> (usize, SegmentKind, f64) {
        let mut longest = None;
        self.matches(text, |length, entry| {
            // Previously learned addresses still need the address boundary rules.
            if recognize_addresses
                && ((entry.text.contains(['.', ':'])
                    && addresses::web_prefix(entry.text).is_some())
                    || (entry.text.contains('@')
                        && addresses::email_prefix_len(entry.text, None).is_some()))
            {
                return;
            }
            if longest.is_none_or(|(old, _, _)| length > old) {
                longest = Some((length, entry.kind, entry.score));
            }
        });
        if first.is_ascii_digit() {
            let digits = text.bytes().take_while(u8::is_ascii_digit).count();
            return longest
                .filter(|(length, _, _)| *length > digits)
                .unwrap_or((digits, SegmentKind::Number, self.unknown_score));
        }
        if first.is_ascii_alphabetic() {
            if let Some(matched) = longest.filter(|(length, _, _)| *length > 1) {
                return matched;
            }
            let letters = text.bytes().take_while(u8::is_ascii_alphabetic).count();
            return if letters == 1 {
                (1, SegmentKind::Letter, self.unknown_score)
            } else {
                (letters, SegmentKind::NewEnglishWord, self.unknown_score)
            };
        }
        unreachable!("ASCII alphanumeric input")
    }

    fn matches(&self, text: &str, mut visit: impl FnMut(usize, EntryView<'a>)) {
        visit_matches(
            &self.entries,
            self.search_ids.as_deref().map(|ids| &**ids),
            self.lexicon,
            self.user,
            text,
            |length, mut entry| {
                if self
                    .overlay
                    .binary_search_by_key(&entry.text, |row| row.text(self.lexicon, self.user))
                    .is_err()
                {
                    // Use the same division/log operation as an eager index. Adding a
                    // log-denominator delta changes rounding and can reorder tied paths.
                    if self.normalize_inherited {
                        entry.score = (entry.mass / self.total).ln() - SEGMENT_PENALTY;
                    }
                    visit(length, entry);
                }
            },
        );
        visit_matches(&self.overlay, None, self.lexicon, self.user, text, visit);
    }
}

fn visit_matches<'a>(
    entries: &[Entry],
    search_ids: Option<&[u32]>,
    base: &'a Lexicon,
    user: Option<&'a Lexicon>,
    text: &str,
    mut visit: impl FnMut(usize, EntryView<'a>),
) {
    let mut rows = 0..entries.len();
    let word = |i: usize| match search_ids {
        Some(ids) => base.text(WordId(ids[i])).unwrap(),
        None => entries[i].text(base, user),
    };
    for (offset, character) in text.char_indices() {
        if matches!(character, '\r' | '\n' | '\u{2028}' | '\u{2029}') {
            break;
        }
        let end = offset + character.len_utf8();
        let unit = &text[offset..end];
        // Every entry in this range already matches the preceding UTF-8 bytes.
        let partition = |mut range: Range<usize>, upper: bool| {
            while range.start < range.end {
                let mid = range.start + (range.end - range.start) / 2;
                let suffix = &word(mid)[offset..];
                let before = if upper {
                    suffix.starts_with(unit)
                } else {
                    suffix < unit
                };
                if before {
                    range.start = mid + 1;
                } else {
                    range.end = mid;
                }
            }
            range.start
        };
        rows.start = partition(rows.clone(), false);
        rows.end = partition(rows.clone(), true);
        if rows.is_empty() {
            break;
        }
        let splits_run = text.as_bytes().get(end).is_some_and(|next| {
            (character.is_ascii_alphabetic() && next.is_ascii_alphabetic())
                || (character.is_ascii_digit() && next.is_ascii_digit())
        });
        if !splits_run && word(rows.start).len() == end {
            visit(end, entries[rows.start].view(base, user));
        }
    }
}

fn is_user_only(base: &Lexicon, word: Word<'_>) -> bool {
    word.reading.is_some_and(|reading| {
        base.find_reading(reading.index, reading.key, word.text)
            .is_none()
    })
}

#[cfg(test)]
mod overlay_tests {
    use super::*;
    use si_lexicon::IndexId;

    #[test]
    fn sparse_written_forms_preserve_eager_segmentation_and_history_scores() {
        let mut base = Lexicon::new();
        for (text, reading, count) in [
            ("一", "yi", 10000),
            ("天", "tian", 100),
            ("一天", "yi'tian", 1),
            ("外", "wai", 50),
            ("咖啡", "ka'fei", 100),
            ("行", "xing", 40),
            ("行", "hang", 30),
        ] {
            base.add_reading(IndexId(0), reading.as_bytes(), text, count)
                .unwrap();
        }
        base.add_reading(IndexId(1), b"hello", "hello", 10).unwrap();
        base.add_word("<s>", 0).unwrap();
        let mut user = Lexicon::new();
        for (text, reading, count) in [
            ("一天", "yi'tian", 1000),
            ("一", "yi", 3),
            ("天外", "tian'wai", 10),
            ("咖啡", "ka'fei", 9),
            ("行", "xing", 15),
            ("行", "heng", 5),
        ] {
            user.add_reading(IndexId(0), reading.as_bytes(), text, count)
                .unwrap();
        }
        user.add_reading(IndexId(1), b"zxqword", "ZxqWord", 4)
            .unwrap();
        user.add_word("<s>", 0).unwrap();
        user.add_word("<num>", 0).unwrap();
        let base_index = Segmenter::new(&base);
        let actual = Segmenter::with_shared_user(&base_index, &user);
        assert!(Arc::ptr_eq(&actual.entries, &base_index.entries));
        let expected = Segmenter::with_user(&base, &user);
        for text in [
            "一天天外咖啡",
            "一天，一天。",
            "行咖啡",
            "hello ZxqWord",
            "helloZxqWord",
            "🦉 一天 <s> 123",
            "unknownzxq",
            "",
        ] {
            assert_eq!(
                actual.segment(text).collect::<Vec<_>>(),
                expected.segment(text).collect::<Vec<_>>(),
                "{text}"
            );
            let histories = |index: &Segmenter<'_>| {
                index
                    .histories(text, Vec::new(), |mut history, segment| {
                        history.push(segment.kind);
                        history
                    })
                    .unwrap()
            };
            let left = histories(&actual);
            let right = histories(&expected);
            assert_eq!(left.len(), right.len());
            for ((left_score, left), (right_score, right)) in left.into_iter().zip(right) {
                assert_eq!(left, right, "{text}");
                assert!((left_score - right_score).abs() < 1e-10, "{text}");
            }
        }
    }
}
