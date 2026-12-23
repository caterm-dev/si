//! Language-independent word storage and byte-key lookup.
//!
//! ```
//! use si_lexicon::{IndexId, Lexicon};
//!
//! let mut lexicon = Lexicon::new();
//! let full = IndexId(0);
//! let initials = IndexId(1);
//! let word = lexicon.add_reading(full, b"chong'qing", "重庆", 42)?;
//! lexicon.add_key(initials, b"cq", word)?;
//! lexicon.compact()?;
//! assert_eq!(lexicon.exact(initials, b"cq").next().unwrap().id, word);
//! assert_eq!(lexicon.word(word).unwrap().count, 42);
//! # Ok::<(), si_lexicon::EditError>(())
//! ```

mod file;
mod index;

use si_runtime::{Array, Text};
use std::collections::HashMap;
use std::fmt;
use std::io;
use std::path::Path;
use std::sync::Arc;

use index::{KeyIndex, PendingIndex, Postings, merge_keys};

/// Stable across additions and compaction within one dictionary. Pruning may remap ordinals.
#[repr(transparent)]
#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub struct WordId(pub u32);

/// Identifies a key space, such as a full-spelling index or an initials index.
#[repr(transparent)]
#[derive(Clone, Copy, Debug, Eq, Hash, Ord, PartialEq, PartialOrd)]
pub struct IndexId(pub u32);

/// The primary lookup index and reading that identify a lexeme.
#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub struct Reading<'a> {
    pub index: IndexId,
    pub key: &'a [u8],
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Word<'a> {
    pub id: WordId,
    pub text: &'a str,
    pub count: u64,
    pub reading: Option<Reading<'a>>,
}

#[derive(Clone, Copy, Default)]
struct ReadingRecord {
    index: u32,
    end: u32,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum EditError {
    EmptyText,
    EmptyKey,
    UnknownWord,
    CountOverflow,
    CapacityExceeded,
    UnresolvedReading,
    InvalidRestoreId,
    DuplicateEntry,
}

impl fmt::Display for EditError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(match self {
            Self::EmptyText => "word text is empty",
            Self::EmptyKey => "lookup key is empty",
            Self::UnknownWord => "word ID is out of range for this dictionary",
            Self::CountOverflow => "word count exceeds u64",
            Self::CapacityExceeded => "dictionary section exceeds the format's 32-bit limit",
            Self::UnresolvedReading => {
                "existing entry has an unresolved reading; rebuild from the original CSV"
            }
            Self::InvalidRestoreId => "word IDs must be consecutive and start at zero",
            Self::DuplicateEntry => "the same word and primary reading already have an ID",
        })
    }
}

impl std::error::Error for EditError {}
impl From<EditError> for io::Error {
    fn from(error: EditError) -> Self {
        io::Error::other(error)
    }
}

/// One independently editable dictionary. A saved file contains a single snapshot.
#[derive(Default)]
pub struct Lexicon {
    // Only learned snapshots can refer to immutable Main words. Zero denotes
    // an inline row. Other values are one plus the compact Main ordinal.
    shared: Option<Box<SharedWords>>,
    text: Text,
    ends: Array<u32>,
    counts: Array<u64>,
    // Loaded words reference the packed lookup key. Newly appended words retain
    // independent primary bytes until saved, without duplicating the loaded prefix.
    shared_readings: Array<u32>,
    readings: Vec<ReadingRecord>,
    reading_bytes: Vec<u8>,
    text_order: Array<u32>,
    pending_words: HashMap<Box<str>, u32>,
    pending_variants: HashMap<u32, Vec<u32>>,
    index: KeyIndex,
    pending_keys: PendingIndex,
}

struct SharedWords {
    base: Arc<Lexicon>,
    ordinals: Vec<u32>,
}

impl Lexicon {
    /// Restore an exact primary identity without copying its text or reading.
    pub fn restore_shared(
        &mut self,
        base: &Arc<Lexicon>,
        source: WordId,
        count: u64,
    ) -> Result<(), EditError> {
        let word = base.word(source).ok_or(EditError::UnknownWord)?;
        if base.shared.is_some() || self.find_entry(word.text, word.reading).is_some() {
            return Err(EditError::DuplicateEntry);
        }
        let len = self.len();
        let shared = self.shared.get_or_insert_with(|| {
            Box::new(SharedWords {
                base: Arc::clone(base),
                ordinals: vec![0; len],
            })
        });
        if !Arc::ptr_eq(&shared.base, base) {
            return Err(EditError::UnknownWord);
        }
        shared.ordinals.resize(len, 0);
        let id = self.insert_entry(word.text, word.reading, count, true)?;
        self.shared.as_mut().unwrap().ordinals.push(source.0 + 1);
        if let Some(r) = word.reading {
            self.add_key(r.index, r.key, id)?;
        }
        Ok(())
    }

    fn source(&self, ordinal: u32) -> Option<(&Lexicon, WordId)> {
        let shared = self.shared.as_ref()?;
        let id = shared.ordinals.get(ordinal as usize)?.checked_sub(1)?;
        Some((&shared.base, WordId(id)))
    }

    /// A cached ordinal is valid only for this exact immutable base allocation.
    pub fn shared_word_id(&self, id: WordId, base: &Lexicon) -> Option<WordId> {
        let (owner, source) = self.source(id.0)?;
        std::ptr::eq(owner, base).then_some(source)
    }

    fn materialize(&mut self) -> Result<(), EditError> {
        if self.shared.is_some() {
            *self = self.retained(|_| true)?.0;
        }
        Ok(())
    }

    pub fn new() -> Self {
        Self::default()
    }

    pub fn len(&self) -> usize {
        self.counts.len()
    }

    pub fn is_empty(&self) -> bool {
        self.counts.is_empty()
    }

    /// Add a surface-only token, for example to a character table.
    pub fn add_word(&mut self, text: &str, count: u64) -> Result<WordId, EditError> {
        self.add_entry(text, None, count)
    }

    /// Add or increment one exact spelling and primary reading.
    /// An alternative lookup key can be attached to the returned ID with add_key.
    pub fn add_reading(
        &mut self,
        index: IndexId,
        key: &[u8],
        text: &str,
        count: u64,
    ) -> Result<WordId, EditError> {
        if key.is_empty() {
            return Err(EditError::EmptyKey);
        }
        if self.find_entry(text, None).is_some() {
            return Err(EditError::UnresolvedReading);
        }
        let id = self.add_entry(text, Some(Reading { index, key }), count)?;
        self.add_key(index, key, id)?;
        Ok(id)
    }

    fn add_entry(
        &mut self,
        text: &str,
        reading: Option<Reading<'_>>,
        count: u64,
    ) -> Result<WordId, EditError> {
        if text.is_empty() {
            return Err(EditError::EmptyText);
        }
        if let Some(id) = self.find_entry(text, reading) {
            self.add_count(id, count)?;
            return Ok(id);
        }

        self.insert_entry(text, reading, count, false)
    }

    /// Restore one word at its original ID, in ascending ID order.
    /// The optional primary reading is also registered as a lookup key.
    pub fn restore_word(
        &mut self,
        id: WordId,
        text: &str,
        count: u64,
        reading: Option<Reading<'_>>,
    ) -> Result<(), EditError> {
        if id.0 as usize != self.len() {
            return Err(EditError::InvalidRestoreId);
        }
        if text.is_empty() {
            return Err(EditError::EmptyText);
        }
        if reading.is_some_and(|reading| reading.key.is_empty()) {
            return Err(EditError::EmptyKey);
        }
        if self.find_entry(text, reading).is_some() {
            return Err(EditError::DuplicateEntry);
        }
        self.insert_entry(text, reading, count, false)?;
        if let Some(reading) = reading {
            self.add_key(reading.index, reading.key, id)?;
        }
        Ok(())
    }

    fn insert_entry(
        &mut self,
        text: &str,
        reading: Option<Reading<'_>>,
        count: u64,
        shared: bool,
    ) -> Result<WordId, EditError> {
        let ordinal = section_end(self.len(), 1)? - 1;
        let stored = if shared { "" } else { text };
        let reading = if shared { None } else { reading };
        let end = section_end(self.text.len(), stored.len())?;
        let key = reading.map_or(&[][..], |reading| reading.key);
        let reading_end = section_end(self.reading_bytes.len(), key.len())?;
        self.text.push_str(stored);
        self.ends.make_mut().push(end);
        self.counts.make_mut().push(count);
        self.readings.push(ReadingRecord {
            index: reading.map_or(0, |reading| reading.index.0),
            end: reading_end,
        });
        self.reading_bytes.extend_from_slice(key);
        if let Some(&first) = self.pending_words.get(text) {
            self.pending_variants
                .entry(first)
                .or_default()
                .push(ordinal);
        } else {
            self.pending_words.insert(text.into(), ordinal);
        }
        Ok(WordId(ordinal))
    }

    /// Associate an opaque key with an existing word without changing its count.
    /// Returns false if the association already exists.
    pub fn add_key(&mut self, index: IndexId, key: &[u8], word: WordId) -> Result<bool, EditError> {
        if key.is_empty() {
            return Err(EditError::EmptyKey);
        }
        if word.0 as usize >= self.len() {
            return Err(EditError::UnknownWord);
        }
        section_end(0, key.len())?;
        let key = (index, key);
        if self.index.get(key).binary_search(&word.0).is_ok() {
            return Ok(false);
        }
        Ok(self.pending_keys.insert(key, word.0))
    }

    /// Resolve a spelling only when it has a single entry.
    pub fn find_word(&self, text: &str) -> Option<WordId> {
        let mut entries = self.words_for_text(text);
        let id = entries.next()?.id;
        entries.next().is_none().then_some(id)
    }

    /// Find an exact entry by its primary reading, independent of aliases.
    pub fn find_reading(&self, index: IndexId, key: &[u8], text: &str) -> Option<WordId> {
        self.find_entry(text, Some(Reading { index, key }))
    }

    fn find_entry(&self, text: &str, reading: Option<Reading<'_>>) -> Option<WordId> {
        self.words_for_text(text)
            .find(|word| word.reading == reading)
            .map(|word| word.id)
    }

    /// Visit all lexemes with the exact output text.
    pub fn words_for_text<'a>(&'a self, text: &'a str) -> impl Iterator<Item = Word<'a>> + 'a {
        let start = self
            .text_order
            .partition_point(|&id| self.word_text(id) < text);
        let pending = self.pending_words.get(text).copied();
        let variants = pending.and_then(|id| self.pending_variants.get(&id));
        self.text_order[start..]
            .iter()
            .copied()
            .take_while(move |&id| self.word_text(id) == text)
            .chain(pending)
            .chain(variants.into_iter().flatten().copied())
            .map(|id| self.entry(id))
    }

    pub fn word(&self, id: WordId) -> Option<Word<'_>> {
        ((id.0 as usize) < self.len()).then(|| self.entry(id.0))
    }

    /// Access frequency without faulting in the primary lookup key.
    pub fn count(&self, id: WordId) -> Option<u64> {
        self.counts.get(id.0 as usize).copied()
    }

    pub fn counts(&self) -> &[u64] {
        &self.counts
    }

    /// Borrow the exact output text without decoding a primary reading or count.
    pub fn text(&self, id: WordId) -> Option<&str> {
        ((id.0 as usize) < self.len()).then(|| self.word_text(id.0))
    }

    /// Direct range in the immutable key pool for derived conversion indexes.
    pub fn primary_key_range(&self, id: WordId) -> Option<std::ops::Range<usize>> {
        let position = self.shared_readings.get(id.0 as usize)?.checked_sub(1)? as usize;
        let end = self.index.records[position].key_end as usize;
        Some(end - self.index.key(position).1.len()..end)
    }

    pub fn key_bytes(&self, range: std::ops::Range<usize>) -> Option<&[u8]> {
        self.index.keys.get(range)
    }

    /// Add observations to an existing entry without changing its identity or keys.
    pub fn add_count(&mut self, id: WordId, count: u64) -> Result<(), EditError> {
        let current = self
            .counts
            .make_mut()
            .get_mut(id.0 as usize)
            .ok_or(EditError::UnknownWord)?;
        *current = current.checked_add(count).ok_or(EditError::CountOverflow)?;
        Ok(())
    }

    /// Replace the raw count without changing the word's identity or lookup keys.
    pub fn set_count(&mut self, id: WordId, count: u64) -> Result<(), EditError> {
        *self
            .counts
            .make_mut()
            .get_mut(id.0 as usize)
            .ok_or(EditError::UnknownWord)? = count;
        Ok(())
    }

    /// Visit words in ascending ID order, including words without lookup keys.
    pub fn words(&self) -> impl ExactSizeIterator<Item = Word<'_>> {
        (0..self.len()).map(|ordinal| self.entry(ordinal as u32))
    }

    /// Visit words in exact text/primary-identity order, merging only pending IDs.
    /// The immutable packed text-order index is borrowed rather than duplicated.
    pub fn words_by_text(&self) -> impl Iterator<Item = Word<'_>> {
        let mut pending: Vec<_> = self
            .pending_words
            .values()
            .copied()
            .chain(self.pending_variants.values().flatten().copied())
            .collect();
        pending.sort_unstable_by(|&a, &b| self.identity(a).cmp(&self.identity(b)));
        let mut packed = self.text_order.iter().copied().peekable();
        let mut pending = pending.into_iter().peekable();
        std::iter::from_fn(move || {
            let id = match (packed.peek(), pending.peek()) {
                (Some(&a), Some(&b)) if self.identity(a) <= self.identity(b) => packed.next(),
                (Some(_), None) => packed.next(),
                (_, Some(_)) => pending.next(),
                (None, None) => None,
            }?;
            Some(self.entry(id))
        })
    }

    /// Visit all lookup associations in index, key and word-ID order.
    pub fn lookup_keys(&self) -> impl Iterator<Item = (Reading<'_>, WordId)> {
        merge_keys(self.index.iter(), self.pending_keys.iter())
            .flat_map(|((index, key), ids)| ids.map(move |id| (Reading { index, key }, WordId(id))))
    }

    /// Keep selected words, their primary readings and every surviving lookup alias.
    /// Returns old-ID -> new-ID mappings; removed words map to None. Surviving order and counts
    /// are preserved. Paired gram files must be remapped or rebuilt before using the new IDs.
    /// A failed rebuild leaves this dictionary unchanged.
    pub fn retain(
        &mut self,
        mut keep: impl FnMut(Word<'_>) -> bool,
    ) -> Result<Vec<Option<WordId>>, EditError> {
        let (next, mapping) = self.retained(&mut keep)?;
        *self = next;
        Ok(mapping)
    }

    fn retained(
        &self,
        mut keep: impl FnMut(Word<'_>) -> bool,
    ) -> Result<(Self, Vec<Option<WordId>>), EditError> {
        let mut next = Self::new();
        let mut mapping = vec![None; self.len()];
        for word in self.words().filter(|word| keep(*word)) {
            let id = WordId(next.len() as u32);
            next.restore_word(id, word.text, word.count, word.reading)?;
            mapping[word.id.0 as usize] = Some(id);
        }
        for (reading, id) in self.lookup_keys() {
            if let Some(id) = mapping[id.0 as usize] {
                next.add_key(reading.index, reading.key, id)?;
            }
        }
        next.compact()?;
        Ok((next, mapping))
    }

    /// Exact size of a snapshot saved in the current file format; performs no file I/O.
    pub fn serialized_size(&mut self) -> Result<u64, EditError> {
        self.materialize()?;
        self.compact()?;
        file::serialized_size(self)
    }

    /// Remove the lowest-count words until the saved dictionary fits `max_bytes`.
    /// Equal counts remove lower old IDs first. Returns the ID mapping used by `retain`.
    /// Even an empty dictionary needs its file header; smaller limits fail without deleting words.
    pub fn prune_to_bytes(&mut self, max_bytes: u64) -> Result<Vec<Option<WordId>>, EditError> {
        self.prune_with_size(max_bytes, Self::serialized_size)
    }

    /// Keep the same tie ordering for alternative on-disk profile encodings.
    pub fn prune_with_size<E: From<EditError>>(
        &mut self,
        max_bytes: u64,
        measure: impl Fn(&mut Self) -> Result<u64, E>,
    ) -> Result<Vec<Option<WordId>>, E> {
        let size = measure(self)?;
        if max_bytes < measure(&mut Self::new())? {
            return Err(EditError::CapacityExceeded.into());
        }
        if size <= max_bytes {
            return Ok((0..self.len()).map(|id| Some(WordId(id as u32))).collect());
        }
        let mut order: Vec<_> = self.words().map(|word| (word.count, word.id.0)).collect();
        order.sort_unstable();
        let mut rank = vec![0; self.len()];
        for (index, &(_, id)) in order.iter().enumerate() {
            rank[id as usize] = index;
        }
        // Shared trie paths and integer widths make per-word byte costs nonadditive.
        // Removing more lowest-count entries cannot add components, keys or wider values.
        // Measure retained snapshots to find the smallest removal prefix that fits.
        let mut low = 1;
        let mut high = self.len();
        while low < high {
            let removed = low + (high - low) / 2;
            let (mut candidate, _) = self.retained(|word| rank[word.id.0 as usize] >= removed)?;
            if measure(&mut candidate)? <= max_bytes {
                high = removed;
            } else {
                low = removed + 1;
            }
        }
        Ok(self.retain(|word| rank[word.id.0 as usize] >= low)?)
    }

    /// Exact key lookup in ascending word-ID order.
    pub fn exact(&self, index: IndexId, key: &[u8]) -> impl Iterator<Item = Word<'_>> {
        let key = (index, key);
        Postings::new(self.index.get(key), self.pending_keys.get(key))
            .map(|ordinal| self.entry(ordinal))
    }

    /// Visit keys starting with prefix in byte order, then words by ID.
    /// A word assigned to multiple matching keys appears once for each key.
    pub fn prefix<'a>(
        &'a self,
        index: IndexId,
        prefix: &'a [u8],
    ) -> impl Iterator<Item = (&'a [u8], Word<'a>)> + 'a {
        let key = (index, prefix);
        let packed = self
            .index
            .from(key)
            .take_while(move |&((space, key), _)| space == index && key.starts_with(prefix));
        let pending = self
            .pending_keys
            .from(key)
            .take_while(move |&((space, key), _)| space == index && key.starts_with(prefix));
        merge_keys(packed, pending)
            .flat_map(move |((_, key), ids)| ids.map(move |id| (key, self.entry(id))))
    }

    /// Merge edits into the packed arrays. Existing IDs and query order are preserved.
    pub fn compact(&mut self) -> Result<(), EditError> {
        if !self.pending_keys.is_empty() {
            let mut packed = KeyIndex::default();
            let mut remap = vec![0; self.index.records.len()];
            let mut previous = 0;
            for (position, (key, words)) in
                merge_keys(self.index.iter(), self.pending_keys.iter()).enumerate()
            {
                if previous < self.index.records.len() && self.index.key(previous) == key {
                    remap[previous] = position as u32;
                    previous += 1;
                }
                packed.push(key, words)?;
            }
            for reference in self.shared_readings.make_mut() {
                if *reference != 0 {
                    *reference = remap[*reference as usize - 1] + 1;
                }
            }
            self.index = packed;
            self.pending_keys = PendingIndex::default();
        }
        if !self.pending_words.is_empty() {
            let mut order = std::mem::take(self.text_order.make_mut());
            order.extend(self.pending_words.values().copied());
            order.extend(self.pending_variants.values().flatten().copied());
            order.sort_unstable_by(|&left, &right| self.identity(left).cmp(&self.identity(right)));
            self.text_order = order.into();
            self.pending_words = HashMap::new();
            self.pending_variants = HashMap::new();
        }
        Ok(())
    }

    /// Freeze restored profile keys and trim staging allocations. Shared rows
    /// borrow their primary readings. Inline rows use the same packed lookup
    /// references as ordinary loaded SILEX snapshots.
    pub fn finish_profile(&mut self) -> Result<(), EditError> {
        self.compact()?;
        let mut references = vec![0; self.len()];
        for (i, (key, words)) in self.index.iter().enumerate() {
            for &id in words {
                if self.source(id).is_none()
                    && self.reading(id).is_some_and(|r| (r.index, r.key) == key)
                {
                    references[id as usize] = i as u32 + 1;
                }
            }
        }
        self.shared_readings = references.into();
        self.readings.clear();
        self.reading_bytes.clear();
        self.trim_storage();
        Ok(())
    }

    /// Open and validate a dictionary snapshot.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        file::open(path.as_ref())
    }

    /// Compact and atomically replace the given file with the current snapshot.
    pub fn save(&mut self, path: impl AsRef<Path>) -> io::Result<()> {
        self.materialize()
            .and_then(|_| self.compact())
            .map_err(|error| io::Error::new(io::ErrorKind::InvalidInput, error))?;
        file::save(self, path.as_ref())
    }

    fn word_text(&self, ordinal: u32) -> &str {
        if let Some((base, id)) = self.source(ordinal) {
            return base.word_text(id.0);
        }
        &self.text[span(&self.ends, ordinal as usize)]
    }

    fn reading(&self, ordinal: u32) -> Option<Reading<'_>> {
        if let Some((base, id)) = self.source(ordinal) {
            return base.reading(id.0);
        }
        let position = ordinal as usize;
        if let Some(&reference) = self.shared_readings.get(position) {
            return (reference != 0).then(|| {
                let (index, key) = self.index.key(reference as usize - 1);
                Reading { index, key }
            });
        }
        let position = position - self.shared_readings.len();
        let row = self.readings[position];
        let start = position.checked_sub(1).map_or(0, |i| self.readings[i].end);
        (start != row.end).then(|| Reading {
            index: IndexId(row.index),
            key: &self.reading_bytes[start as usize..row.end as usize],
        })
    }

    fn identity(&self, ordinal: u32) -> (&str, Option<Reading<'_>>) {
        (self.word_text(ordinal), self.reading(ordinal))
    }

    fn entry(&self, ordinal: u32) -> Word<'_> {
        let (text, reading) = self.identity(ordinal);
        Word {
            id: WordId(ordinal),
            text,
            count: self.counts[ordinal as usize],
            reading,
        }
    }
}

fn section_end(start: usize, length: usize) -> Result<u32, EditError> {
    start
        .checked_add(length)
        .and_then(|end| u32::try_from(end).ok())
        .ok_or(EditError::CapacityExceeded)
}

fn span(ends: &[u32], position: usize) -> std::ops::Range<usize> {
    let start = position.checked_sub(1).map_or(0, |previous| ends[previous]);
    start as usize..ends[position] as usize
}
