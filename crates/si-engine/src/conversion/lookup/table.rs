//! Compact immutable query rows. Base rows borrow metadata through their WordId;
//! normalized spellings share one byte pool instead of one allocation per word.
use super::{Entry, Language, Lexeme, WordId, WordIds};
use si_lexicon::Lexicon;
use std::borrow::Cow;

const PRIMARY: u32 = u32::MAX;
// Bundled records encode a short cold reading as a 25-bit key byte offset
// and a 6-bit length. Longer readings use the checked hot string pool.
const COLD: u32 = 1 << 31;
fn cold_span(tag: u32) -> std::ops::Range<usize> {
    let start = ((tag & !COLD) >> 6) as usize;
    start..start + (tag & 63) as usize
}

#[derive(Clone, Copy)]
#[repr(C)]
struct Record {
    start: u32,
    end: u32,
    word: u32,
    reading: u32,
}

// SAFETY: four consecutive u32 fields with no padding.
unsafe impl si_runtime::Element for Record {}

pub(super) struct Table<'a> {
    records: Cow<'a, [Record]>,
    spelling: Cow<'a, [u8]>,
    words: Vec<Lexeme<'a>>,
    readings: Vec<&'a str>,
    base: Option<&'a Lexicon>,
    language: Language,
    correction_ranges: Option<&'a [u32]>,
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
            records: Cow::Owned(Vec::with_capacity(rows.len())),
            spelling: Cow::Owned(Vec::new()),
            words: Vec::new(),
            readings: Vec::new(),
            base,
            language,
            correction_ranges: None,
        };
        // Sorted equal spellings reuse one pool span. Abbreviation lists have empty keys.
        let mut last = (0_usize, 0_usize);
        for row in rows {
            let (start, end) = if &table.spelling[last.0..last.1] == row.spelling.as_ref() {
                last
            } else {
                let start = table.spelling.len();
                table.spelling.to_mut().extend_from_slice(&row.spelling);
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
            table.records.to_mut().push(Record {
                start: u32::try_from(start).expect("lookup spelling capacity"),
                end: u32::try_from(end).expect("lookup spelling capacity"),
                word,
                reading,
            });
        }
        table.spelling.to_mut().shrink_to_fit();
        table.words.shrink_to_fit();
        table.readings.shrink_to_fit();
        table
    }

    pub(super) fn base(base: &'a Lexicon, language: Language) -> Self {
        Self {
            records: Cow::Owned(Vec::new()),
            spelling: Cow::Owned(Vec::new()),
            words: Vec::new(),
            readings: Vec::new(),
            base: Some(base),
            language,
            correction_ranges: None,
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
            self.spelling.to_mut().extend_from_slice(spelling);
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
        self.records.to_mut().push(Record {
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
        self.records.to_mut().sort_unstable_by(|a, b| {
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
        self.records.to_mut().shrink_to_fit();
        self.spelling.to_mut().shrink_to_fit();
        self.readings.shrink_to_fit();
    }

    pub(super) fn correction_ranges(&self) -> Cow<'_, [u32]> {
        if let Some(ranges) = self.correction_ranges {
            return Cow::Borrowed(ranges);
        }
        let mut ranges = Vec::new();
        if self.language == Language::Chinese {
            let dictionary = self.slice();
            let mut start = 0;
            while start < dictionary.len() {
                let spelling = dictionary.spelling(start);
                let end = start
                    + dictionary
                        .sub(start..dictionary.len())
                        .partition(|key| key == spelling);
                if end - start > super::correction::MAX_ROWS_PER_SPELLING {
                    ranges.extend([start as u32, end as u32]);
                }
                start = end;
            }
        }
        Cow::Owned(ranges)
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
        let id = WordId(row.word);
        let word = if let Some(base) = table.base {
            Lexeme {
                text: base.text(id).expect("base word"),
                ids: WordIds {
                    base: Some(id),
                    ..WordIds::default()
                },
                language: table.language,
                personal: None,
                verbatim: false,
                count: base.count(id).expect("base count"),
            }
        } else {
            table.words[row.word as usize]
        };
        let reading = if row.reading == PRIMARY {
            let key = table.base.unwrap().word(id).unwrap().reading.unwrap().key;
            std::str::from_utf8(key).expect("validated primary reading")
        } else if row.reading & COLD != 0 && table.correction_ranges.is_some() {
            let bytes = table
                .base
                .unwrap()
                .key_bytes(cold_span(row.reading))
                .expect("validated key range");
            std::str::from_utf8(bytes).expect("validated cold reading")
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

    /// Reject impossible completions before loading their word or reading.
    /// Personal phrases live in an independent table and can exceed the cap.
    pub(super) fn bounded(self, limit: usize) -> impl Iterator<Item = Row<'r, 'a>> {
        let limit = if self.table.is_some_and(|t| t.base.is_some()) {
            limit
        } else {
            usize::MAX
        };
        self.records
            .iter()
            .enumerate()
            .filter(move |(_, row)| (row.end - row.start) as usize <= limit)
            .map(move |(i, _)| self.get(i))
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

/// Immutable conversion rows built once from the editable dictionary. Alias
/// readings and the frequent primary readings share the hot UTF-8 pool.
pub(super) struct RuntimeTable {
    records: si_runtime::Array<Record>,
    spelling: si_runtime::Array<u8>,
    pool: si_runtime::Text,
    ends: si_runtime::Array<u32>,
    alias_rows: si_runtime::Array<u32>,
    corrections: si_runtime::Array<u32>,
}

impl Table<'_> {
    pub(super) fn write(&self, out: &mut si_runtime::Writer, frequent: &[bool]) {
        let mut records = self.records.to_vec();
        let mut pool = Vec::new();
        let mut ends = Vec::new();
        let mut push = |reading: &str| {
            pool.extend_from_slice(reading.as_bytes());
            ends.push(u32::try_from(pool.len()).expect("reading pool size"));
            ends.len() as u32 - 1
        };
        for reading in &self.readings {
            push(reading);
        }
        for row in &mut records {
            if row.reading != PRIMARY {
                continue;
            }
            let base = self.base.unwrap();
            let span = base.primary_key_range(WordId(row.word)).unwrap();
            if !frequent[row.word as usize] && span.start < (1 << 25) - 1 && span.len() < 64 {
                row.reading = COLD | ((span.start as u32) << 6) | span.len() as u32;
            } else {
                row.reading = push(std::str::from_utf8(base.key_bytes(span).unwrap()).unwrap());
            }
        }
        let aliases = self
            .records
            .iter()
            .enumerate()
            .filter_map(|(i, r)| (r.reading != PRIMARY).then_some(i as u32))
            .collect::<Vec<_>>();
        out.array(&aliases);
        out.array(&self.correction_ranges());
        out.search_array(&records);
        out.search_array(&self.spelling);
        out.array(&pool);
        out.array(&ends);
    }
}

impl RuntimeTable {
    pub(super) fn read(input: &mut si_runtime::Reader, base: &Lexicon) -> std::io::Result<Self> {
        let alias_rows = input.array::<u32>()?;
        let corrections = input.array::<u32>()?;
        let records = input.search_array::<Record>()?;
        let spelling = input.search_array::<u8>()?;
        let pool = si_runtime::Text::read(input)?;
        let ends = input.array::<u32>()?;
        if alias_rows.iter().any(|&id| id as usize >= records.len())
            || corrections.len() % 2 != 0
            || corrections
                .chunks_exact(2)
                .any(|r| r[0] >= r[1] || r[1] as usize > records.len())
            || !ends.is_sorted()
            || ends.last().copied().unwrap_or(0) as usize != pool.len()
            || ends.iter().any(|&end| !pool.is_char_boundary(end as usize))
            || input.full_validation()
                && records.iter().any(|r| {
                    r.start > r.end
                        || r.end as usize > spelling.len()
                        || r.word as usize >= base.len()
                        || if r.reading & COLD != 0 {
                            let span = cold_span(r.reading);
                            base.primary_key_range(WordId(r.word)) != Some(span.clone())
                                || base
                                    .key_bytes(span)
                                    .is_none_or(|key| std::str::from_utf8(key).is_err())
                        } else {
                            r.reading as usize >= ends.len()
                        }
                })
        {
            return Err(std::io::Error::new(
                std::io::ErrorKind::InvalidData,
                "invalid conversion table",
            ));
        }
        Ok(Self {
            records,
            spelling,
            pool,
            ends,
            alias_rows,
            corrections,
        })
    }

    pub(super) fn bind<'a>(&'a self, base: &'a Lexicon, language: Language) -> Table<'a> {
        let mut start = 0;
        let readings = self
            .ends
            .iter()
            .map(|&end| {
                let reading = &self.pool[start..end as usize];
                start = end as usize;
                reading
            })
            .collect();
        Table {
            records: Cow::Borrowed(&self.records),
            spelling: Cow::Borrowed(&self.spelling),
            words: Vec::new(),
            readings,
            base: Some(base),
            language,
            correction_ranges: Some(&self.corrections),
        }
    }

    pub(super) fn aliases(&self) -> impl Iterator<Item = (WordId, &[u8])> {
        self.alias_rows
            .iter()
            .map(|&i| &self.records[i as usize])
            .map(|r| {
                (
                    WordId(r.word),
                    &self.spelling[r.start as usize..r.end as usize],
                )
            })
    }
}
