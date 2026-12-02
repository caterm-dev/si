//! Compact immutable query rows. Base rows borrow metadata through their WordId;
//! normalized spellings share one byte pool instead of one allocation per word.
use super::{Entry, Language, Lexeme, WordId, WordIds};
use si_lexicon::Lexicon;
use std::borrow::Cow;

const PRIMARY: u32 = u32::MAX;

#[derive(Clone, Copy)]
struct Record {
    start: u32,
    end: u32,
    word: u32,
    reading: u32,
}

pub(super) struct Table<'a> {
    records: Vec<Record>,
    spelling: Vec<u8>,
    words: Vec<Lexeme<'a>>,
    readings: Vec<&'a str>,
    base: Option<&'a Lexicon>,
    language: Language,
}

#[derive(Clone, Copy, Default)]
pub(super) struct Slice<'rows, 'data> {
    table: Option<&'rows Table<'data>>,
    records: &'rows [Record],
}

#[derive(Clone, Copy)]
pub(super) struct Row<'rows, 'data> {
    pub(super) spelling: &'rows [u8],
    pub(super) reading: &'data str,
    pub(super) word: Lexeme<'data>,
    pub(super) identity: usize,
}
impl<'a> Row<'_, 'a> {
    pub(super) fn owned(self) -> Entry<'a> {
        Entry {
            spelling: Cow::Owned(self.spelling.to_vec()),
            reading: self.reading,
            word: self.word,
        }
    }
}

impl<'a> Table<'a> {
    pub(super) fn new(rows: Vec<Entry<'a>>, base: Option<&'a Lexicon>, language: Language) -> Self {
        let mut table = Self {
            records: Vec::with_capacity(rows.len()),
            spelling: Vec::new(),
            words: Vec::new(),
            readings: Vec::new(),
            base,
            language,
        };
        // Sorted equal spellings reuse one pool span. Abbreviation lists have empty keys.
        let mut last = (0_usize, 0_usize);
        for row in rows {
            let (start, end) = if &table.spelling[last.0..last.1] == row.spelling.as_ref() {
                last
            } else {
                let start = table.spelling.len();
                table.spelling.extend_from_slice(&row.spelling);
                (start, table.spelling.len())
            };
            last = (start, end);
            let word = if let Some(base) = base {
                let id = row.word.ids.base.expect("base row ID");
                debug_assert_eq!(row.word.ids.user, None);
                debug_assert_eq!(row.word.ids.app, None);
                debug_assert!(base.word(id).is_some());
                id.0
            } else {
                let index = u32::try_from(table.words.len()).expect("lookup word capacity");
                table.words.push(row.word);
                index
            };
            let reading = if base.is_some_and(|base| {
                base.word(WordId(word))
                    .unwrap()
                    .reading
                    .is_some_and(|key| key.key == row.reading.as_bytes())
            }) {
                PRIMARY
            } else {
                let index = u32::try_from(table.readings.len()).expect("lookup reading capacity");
                table.readings.push(row.reading);
                index
            };
            table.records.push(Record {
                start: u32::try_from(start).expect("lookup spelling capacity"),
                end: u32::try_from(end).expect("lookup spelling capacity"),
                word,
                reading,
            });
        }
        table.spelling.shrink_to_fit();
        table.words.shrink_to_fit();
        table.readings.shrink_to_fit();
        table
    }

    pub(super) fn base(base: &'a Lexicon, language: Language) -> Self {
        Self {
            records: Vec::new(),
            spelling: Vec::new(),
            words: Vec::new(),
            readings: Vec::new(),
            base: Some(base),
            language,
        }
    }
    pub(super) fn push_base(&mut self, spelling: &[u8], reading: &'a str, id: WordId) {
        let span = self
            .records
            .last()
            .filter(|row| &self.spelling[row.start as usize..row.end as usize] == spelling)
            .map(|row| (row.start, row.end));
        let (start, end) = span.unwrap_or_else(|| {
            let start = u32::try_from(self.spelling.len()).expect("lookup spelling capacity");
            self.spelling.extend_from_slice(spelling);
            (
                start,
                u32::try_from(self.spelling.len()).expect("lookup spelling capacity"),
            )
        });
        let reading = if self
            .base
            .unwrap()
            .word(id)
            .unwrap()
            .reading
            .is_some_and(|key| key.key == reading.as_bytes())
        {
            PRIMARY
        } else {
            let index = u32::try_from(self.readings.len()).expect("lookup reading capacity");
            self.readings.push(reading);
            index
        };
        self.records.push(Record {
            start,
            end,
            word: id.0,
            reading,
        });
    }
    pub(super) fn finish_base(&mut self) {
        let base = self.base.unwrap();
        let spelling = &self.spelling;
        let readings = &self.readings;
        let reading = |row: &Record| {
            if row.reading == PRIMARY {
                std::str::from_utf8(base.word(WordId(row.word)).unwrap().reading.unwrap().key)
                    .unwrap()
            } else {
                readings[row.reading as usize]
            }
        };
        self.records.sort_unstable_by(|a, b| {
            spelling[a.start as usize..a.end as usize]
                .cmp(&spelling[b.start as usize..b.end as usize])
                .then_with(|| {
                    base.text(WordId(a.word))
                        .unwrap()
                        .cmp(base.text(WordId(b.word)).unwrap())
                })
                .then_with(|| reading(a).cmp(reading(b)))
                .then_with(|| a.word.cmp(&b.word))
        });
        self.records.shrink_to_fit();
        self.spelling.shrink_to_fit();
        self.readings.shrink_to_fit();
    }

    pub(super) fn slice(&self) -> Slice<'_, 'a> {
        Slice {
            table: Some(self),
            records: &self.records,
        }
    }
    #[cfg(test)]
    pub(super) fn len(&self) -> usize {
        self.records.len()
    }
    pub(super) fn iter(&self) -> impl Iterator<Item = Row<'_, 'a>> {
        self.slice().iter()
    }
}

impl<'r, 'a> Slice<'r, 'a> {
    pub(super) fn len(self) -> usize {
        self.records.len()
    }
    pub(super) fn is_empty(self) -> bool {
        self.records.is_empty()
    }
    pub(super) fn sub(self, range: std::ops::Range<usize>) -> Self {
        Self {
            records: &self.records[range],
            ..self
        }
    }
    pub(super) fn first(self) -> Option<Row<'r, 'a>> {
        (!self.is_empty()).then(|| self.get(0))
    }
    #[inline]
    pub(super) fn spelling(self, i: usize) -> &'r [u8] {
        let row = self.records[i];
        &self.table.unwrap().spelling[row.start as usize..row.end as usize]
    }
    #[inline]
    pub(super) fn get(self, i: usize) -> Row<'r, 'a> {
        let table = self.table.expect("nonempty rows");
        let row = self.records[i];
        let base_word = table
            .base
            .map(|base| base.word(WordId(row.word)).expect("base word"));
        let word = if let Some(word) = base_word {
            Lexeme {
                text: word.text,
                ids: WordIds {
                    base: Some(word.id),
                    ..WordIds::default()
                },
                language: table.language,
                personal: None,
                verbatim: false,
                count: word.count,
            }
        } else {
            table.words[row.word as usize]
        };
        let reading = if row.reading == PRIMARY {
            // SAFETY: PRIMARY is emitted only after comparing these exact bytes
            // with a valid &str in new/push_base. The lexicon is immutably borrowed
            // for the table lifetime, so this word's primary bytes cannot change.
            unsafe { std::str::from_utf8_unchecked(base_word.unwrap().reading.unwrap().key) }
        } else {
            table.readings[row.reading as usize]
        };
        Row {
            spelling: self.spelling(i),
            reading,
            word,
            identity: (&self.records[i] as *const Record) as usize,
        }
    }
    /// The token is never dereferenced. Bounds and record alignment select a
    /// normal safe slice index; the client cache separately validates its owner.
    pub(super) fn get_by_identity(self, token: usize) -> Option<Row<'r, 'a>> {
        let offset = token.checked_sub(self.records.as_ptr() as usize)?;
        let width = std::mem::size_of::<Record>();
        if offset % width != 0 || offset / width >= self.records.len() {
            return None;
        }
        Some(self.get(offset / width))
    }

    pub(super) fn iter(self) -> impl Iterator<Item = Row<'r, 'a>> {
        (0..self.len()).map(move |i| self.get(i))
    }
    #[inline]
    pub(super) fn partition(self, mut predicate: impl FnMut(&[u8]) -> bool) -> usize {
        let mut left = 0;
        let mut right = self.len();
        while left < right {
            let mid = left + (right - left) / 2;
            if predicate(self.spelling(mid)) {
                left = mid + 1;
            } else {
                right = mid;
            }
        }
        left
    }
    pub(super) fn offset_in(self, dictionary: Self) -> usize {
        (self.records.as_ptr() as usize - dictionary.records.as_ptr() as usize)
            / std::mem::size_of::<Record>()
    }
}
