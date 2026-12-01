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
    entries: Arc<Vec<Entry<'a>>>,
    overlay: Vec<Entry<'a>>,
    total: f64,
    normalize_inherited: bool,
    unknown_score: f64,
}

// User observations add at most this many pseudo-counts per written word.
const USER_COUNT_LIMIT: f64 = 32.0;

// One bit expressed in the natural-log units used by path scores.
const SEGMENT_PENALTY: f64 = std::f64::consts::LN_2;

#[derive(Clone, Copy)]
struct Entry<'a> {
    text: &'a str,
    kind: SegmentKind,
    score: f64,
    mass: f64,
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
        let mut rows: Vec<_> = lexicon
            .words()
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
            .collect();
        if let Some(user) = user {
            rows.extend(
                user.words()
                    .filter(|word| is_user_only(lexicon, *word))
                    .map(|word| {
                        (
                            word.text,
                            SegmentKind::UserWord(word.id),
                            0.0,
                            word.count as f64,
                        )
                    }),
            );
        }
        // Sort counts too, so summation and ties do not depend on word IDs/import order.
        rows.sort_unstable_by(|left, right| {
            left.0
                .cmp(right.0)
                .then_with(|| left.2.total_cmp(&right.2))
                .then_with(|| left.3.total_cmp(&right.3))
        });
        let mut entries = Vec::new();
        let mut position = 0;
        while position < rows.len() {
            let (text, mut kind, _, _) = rows[position];
            let end = position + rows[position..].partition_point(|row| row.0 == text);
            let base_count: f64 = rows[position..end].iter().map(|row| row.2).sum();
            let user_count: f64 = rows[position..end].iter().map(|row| row.3).sum();
            if end - position > 1
                || matches!(kind, SegmentKind::Word(id)
                if lexicon.word(id).unwrap().reading.is_none())
            {
                kind = SegmentKind::Ambiguous;
            }
            entries.push(Entry {
                text,
                kind,
                score: base_count + user_count.min(USER_COUNT_LIMIT) + 1.0,
                mass: base_count + user_count.min(USER_COUNT_LIMIT) + 1.0,
            });
            position = end;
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
            entries: Arc::new(entries),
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
                .binary_search_by_key(&text, |row| row.text)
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
                Some(row) if additions == 0 => row.kind,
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
            overlay.push(Entry {
                text,
                kind,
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
            overlay,
            total,
            normalize_inherited: base.total != total,
            unknown_score: (0.5 / total).ln() - SEGMENT_PENALTY,
        }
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

    fn matches(&self, text: &str, mut visit: impl FnMut(usize, Entry<'a>)) {
        visit_matches(self.entries.as_slice(), text, |length, mut entry| {
            if self
                .overlay
                .binary_search_by_key(&entry.text, |row| row.text)
                .is_err()
            {
                // Use the same division/log operation as an eager index. Adding a
                // log-denominator delta changes rounding and can reorder tied paths.
                if self.normalize_inherited {
                    entry.score = (entry.mass / self.total).ln() - SEGMENT_PENALTY;
                }
                visit(length, entry);
            }
        });
        visit_matches(&self.overlay, text, visit);
    }
}

fn visit_matches<'a>(
    mut entries: &[Entry<'a>],
    text: &str,
    mut visit: impl FnMut(usize, Entry<'a>),
) {
    for (offset, character) in text.char_indices() {
        if matches!(character, '\r' | '\n' | '\u{2028}' | '\u{2029}') {
            break;
        }
        let end = offset + character.len_utf8();
        let unit = &text[offset..end];
        // Every entry in this range already matches the preceding UTF-8 bytes.
        let start = entries.partition_point(|entry| &entry.text[offset..] < unit);
        entries = &entries[start..];
        let end_of_range = entries.partition_point(|entry| entry.text[offset..].starts_with(unit));
        entries = &entries[..end_of_range];
        let Some(&entry) = entries.first() else {
            break;
        };
        let splits_run = text.as_bytes().get(end).is_some_and(|next| {
            (character.is_ascii_alphabetic() && next.is_ascii_alphabetic())
                || (character.is_ascii_digit() && next.is_ascii_digit())
        });
        if entry.text.len() == end && !splits_run {
            visit(end, entry);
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
