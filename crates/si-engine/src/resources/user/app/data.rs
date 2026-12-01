//! Locked, immutable app-model inspection and revision-checked entry deletion.
use std::io;
use std::path::{Path, PathBuf};

use si_gram::GramBuilder;
use si_lexicon::{Word, WordId};

use super::*;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum DataKind {
    Words,
    Grams,
}

#[derive(Debug, Eq, PartialEq)]
pub struct DataWord {
    pub text: String,
    pub reading: Vec<u8>,
    pub index: u32,
    pub count: u64,
}

impl From<Word<'_>> for DataWord {
    fn from(word: Word<'_>) -> Self {
        Self {
            text: word.text.to_owned(),
            reading: word.reading.map_or_else(Vec::new, |r| r.key.to_vec()),
            index: word.reading.map_or(u32::MAX, |r| r.index.0),
            count: word.count,
        }
    }
}

#[derive(Debug, Eq, PartialEq)]
pub struct DataEntry {
    /// Ordinal in this snapshot and kind only. Never reuse across refreshed snapshots.
    pub id: usize,
    pub words: Vec<DataWord>,
    pub count: u64,
}

pub struct DataPage {
    pub entries: Vec<DataEntry>,
    pub total: usize,
}

struct Row {
    ids: [WordId; 5],
    length: usize,
    count: u64,
}

impl Row {
    fn new<const N: usize>(ids: [WordId; N], count: u64) -> Self {
        let mut row = Self {
            ids: [WordId(0); 5],
            length: N,
            count,
        };
        row.ids[..N].copy_from_slice(&ids);
        row
    }

    fn words(&self) -> &[WordId] {
        &self.ids[..self.length]
    }
}

struct QueryIndex {
    kind: DataKind,
    search: String,
    ascending: bool,
    ids: Vec<usize>,
}

pub struct AppDataSnapshot {
    directory: PathBuf,
    bundle: String,
    model: snapshot::State,
    pub revision: u64,
    pub updated: u64,
    query: Option<QueryIndex>,
}

impl AppDataSnapshot {
    /// Transfer one locked paired snapshot into an immutable conversion resource.
    /// This never opens a learning session or changes saved counts.
    pub fn into_resources(mut self) -> io::Result<crate::resources::EngineResources> {
        // Enabled conversion also filters legacy pairs before a sampling session opens.
        filter::retain_chinese(&mut self.model)?;
        Ok(crate::resources::EngineResources {
            lexicon: self.model.lexicon,
            grams: Some(self.model.grams),
        })
    }

    /// Requires an existing saved profile. Reading does not open a learning session, prune the
    /// model, or migrate legacy slots. Armed publications are recovered under the existing lock.
    pub fn open(directory: PathBuf, bundle: String) -> io::Result<Self> {
        if !fs::symlink_metadata(&directory)?.is_dir() {
            return Err(invalid("app data requires an existing directory"));
        }
        let _lock = lock_destination(&directory.join("model"), false)?;
        recover(&directory, &bundle)?;
        let active = active_directory(&directory)?;
        let model = read_state(&active, &bundle)?;
        let metadata = fs::read_to_string(active.join(FILES[2]))?;
        let updated = metadata
            .lines()
            .nth(2)
            .unwrap()
            .parse()
            .map_err(io::Error::other)?;
        Ok(Self {
            revision: revision_at(&active, &bundle)?,
            updated,
            directory,
            bundle,
            model,
            query: None,
        })
    }

    pub fn words(&self) -> usize {
        self.model.lexicon.len()
    }

    pub fn grams(&self) -> usize {
        self.model.grams.sizes().iter().sum()
    }

    /// Retain only numeric row IDs for the current filtered/sorted query. Transfer at most 100
    /// owned rows per page; the paired model and query index stay off the frontend's UI thread.
    pub fn page(
        &mut self,
        kind: DataKind,
        search: &str,
        ascending: bool,
        offset: usize,
        limit: usize,
    ) -> io::Result<DataPage> {
        if !(1..=100).contains(&limit) {
            return Err(invalid("invalid app data page size"));
        }
        let search = search.to_lowercase();
        if self
            .query
            .as_ref()
            .is_none_or(|q| q.kind != kind || q.search != search || q.ascending != ascending)
        {
            let mut ids: Vec<_> = (0..match kind {
                DataKind::Words => self.words(),
                DataKind::Grams => self.grams(),
            })
                .filter(|&id| {
                    if search.is_empty() {
                        return true;
                    }
                    let row = self.row(kind, id).unwrap();
                    let words = row.words();
                    let text = words
                        .iter()
                        .map(|&id| self.model.lexicon.word(id).unwrap().text)
                        .collect::<Vec<_>>()
                        .join(" ");
                    text.to_lowercase().contains(&search)
                        || words.iter().any(|&id| {
                            self.model
                                .lexicon
                                .word(id)
                                .unwrap()
                                .reading
                                .is_some_and(|r| {
                                    String::from_utf8_lossy(r.key)
                                        .to_lowercase()
                                        .contains(&search)
                                })
                        })
                })
                .collect();
            ids.sort_unstable_by_key(|&id| {
                let count = self.row(kind, id).unwrap().count;
                (if ascending { count } else { u64::MAX - count }, id)
            });
            self.query = Some(QueryIndex {
                kind,
                search,
                ascending,
                ids,
            });
        }
        let query = self.query.as_ref().unwrap();
        Ok(DataPage {
            total: query.ids.len(),
            entries: query
                .ids
                .iter()
                .skip(offset)
                .take(limit)
                .map(|&id| self.entry(kind, id).unwrap())
                .collect(),
        })
    }

    fn row(&self, kind: DataKind, mut id: usize) -> Option<Row> {
        if kind == DataKind::Words {
            let word = self.model.lexicon.word(WordId(u32::try_from(id).ok()?))?;
            return Some(Row::new([word.id], word.count));
        }
        macro_rules! row {
            ($rows:expr) => {{
                let rows = $rows;
                if id < rows.len() {
                    return rows
                        .into_iter()
                        .nth(id)
                        .map(|(ids, count)| Row::new(ids, count));
                }
                id -= rows.len();
            }};
        }
        row!(self.model.grams.bigrams());
        row!(self.model.grams.trigrams());
        row!(self.model.grams.fourgrams());
        self.model
            .grams
            .fivegrams()
            .nth(id)
            .map(|(ids, count)| Row::new(ids, count))
    }

    fn entry(&self, kind: DataKind, id: usize) -> Option<DataEntry> {
        let row = self.row(kind, id)?;
        Some(DataEntry {
            id,
            count: row.count,
            words: row
                .words()
                .iter()
                .map(|&id| self.model.lexicon.word(id).unwrap().into())
                .collect(),
        })
    }

    /// Delete only against this exact revision. The optional live learning session preserves its
    /// previous-snapshot comparison, so an unchanged next sample cannot immediately undo deletion.
    /// WouldBlock means stale data; the frontend must refresh rather than retry old row ordinals.
    pub fn delete(
        &self,
        kind: DataKind,
        id: usize,
        session: Option<&mut AppLearningSession>,
    ) -> io::Result<()> {
        let expected = self
            .entry(kind, id)
            .ok_or_else(|| invalid("unknown app data row"))?;
        if !fs::symlink_metadata(&self.directory)?.is_dir() {
            return Err(stale());
        }
        let _lock = lock_destination(&self.directory.join("model"), false)?;
        recover(&self.directory, &self.bundle)?;
        let active = active_directory(&self.directory)?;
        if revision_at(&active, &self.bundle)? != self.revision {
            return Err(stale());
        }
        let mut current = Self::read_locked(&active, self)?;
        if current.entry(kind, id).as_ref() != Some(&expected) {
            return Err(stale());
        }
        if let Some(session) = session.as_ref()
            && (session.directory != self.directory
                || session.bundle != self.bundle
                || session.revision != self.revision)
        {
            return Err(stale());
        }
        let removed = current.row(kind, id).unwrap();
        let removed_ids = removed.words();
        let mapping = if kind == DataKind::Words {
            Some(
                current
                    .model
                    .lexicon
                    .retain(|word| word.id != removed_ids[0])
                    .map_err(io::Error::other)?,
            )
        } else {
            None
        };
        let surface = current.model.grams.uses_surface_tokens();
        let mut builder = GramBuilder::new();
        macro_rules! keep {
            ($rows:expr) => {
                for (ids, count) in $rows {
                    if kind == DataKind::Grams && ids.as_slice() == removed_ids {
                        continue;
                    }
                    let next: Option<Vec<_>> = ids
                        .iter()
                        .map(|&id| {
                            mapping
                                .as_ref()
                                .map_or(Some(id), |mapping| mapping[id.0 as usize])
                        })
                        .collect();
                    if let Some(next) = next {
                        builder.add(&next, count).map_err(io::Error::other)?;
                    }
                }
            };
        }
        keep!(current.model.grams.bigrams());
        keep!(current.model.grams.trigrams());
        keep!(current.model.grams.fourgrams());
        keep!(current.model.grams.fivegrams());
        current.model.grams = builder.finish().map_err(io::Error::other)?;
        if surface {
            current
                .model
                .grams
                .bind_surface_lexicon(&current.model.lexicon)?;
        } else {
            current.model.grams.bind_lexicon(&current.model.lexicon)?;
        }
        // A management action must not prune unrelated statistics under a newly lowered limit.
        let max_model_bytes = file_bytes(&active)?.saturating_add(4096);
        migrate_legacy(&self.directory, &self.bundle)?;
        let mut detached = AppLearningSession {
            directory: self.directory.clone(),
            bundle: self.bundle.clone(),
            previous: Vec::new(),
            revision: self.revision,
            config: AppLearningConfig::default(),
        };
        let session = session.unwrap_or(&mut detached);
        let config = session.config;
        session.config.max_model_bytes = max_model_bytes;
        let previous = session.previous.clone();
        let paragraphs: Vec<_> = previous.iter().map(String::as_str).collect();
        let result = session.publish(&mut current.model, &paragraphs);
        session.config = config;
        result
    }

    fn read_locked(active: &Path, original: &Self) -> io::Result<Self> {
        Ok(Self {
            model: read_state(active, &original.bundle)?,
            directory: original.directory.clone(),
            bundle: original.bundle.clone(),
            revision: original.revision,
            updated: original.updated,
            query: None,
        })
    }
}

fn active_directory(directory: &Path) -> io::Result<PathBuf> {
    if directory.join(FILES[2]).exists() {
        return Ok(directory.to_owned());
    }
    let slot = fs::read_to_string(directory.join("current"))?;
    if !["snapshot-a\n", "snapshot-b\n"].contains(&slot.as_str()) {
        return Err(invalid("invalid legacy app pointer"));
    }
    Ok(directory.join(slot.trim()))
}

fn stale() -> io::Error {
    io::Error::new(
        io::ErrorKind::WouldBlock,
        "app data changed; refresh before deleting",
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use si_lexicon::IndexId;
    use std::sync::atomic::{AtomicU64, Ordering};

    const BUNDLE: &str = "org.example.data";
    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            static ID: AtomicU64 = AtomicU64::new(0);
            Self(std::env::temp_dir().join(format!(
                "si-app-data-{}-{}",
                std::process::id(),
                ID.fetch_add(1, Ordering::Relaxed)
            )))
        }
        fn seed(&self) -> AppLearningSession {
            let mut session = AppLearningSession::open(self.0.clone(), BUNDLE.into()).unwrap();
            let mut model = empty_state();
            let mut ids = Vec::new();
            for (text, reading, count) in [
                ("alpha", "alpha", 8),
                ("beta", "beta", 3),
                ("gamma", "gamma", 5),
                ("行", "hang", 9),
                ("行", "xing", 4),
                ("e\u{301}", "accent", 2),
                ("é", "precomposed", 1),
            ] {
                ids.push(
                    model
                        .lexicon
                        .add_reading(IndexId(1), reading.as_bytes(), text, count)
                        .unwrap(),
                );
            }
            model.lexicon.add_key(IndexId(1), b"b", ids[1]).unwrap();
            let mut builder = GramBuilder::new();
            builder.add(&ids[..2], 7).unwrap();
            builder.add(&ids[1..3], 6).unwrap();
            builder.add(&ids[..3], 5).unwrap();
            builder.add(&ids[..4], 4).unwrap();
            builder.add(&ids[..5], 3).unwrap();
            model.grams = builder.finish().unwrap();
            model.grams.bind_lexicon(&model.lexicon).unwrap();
            session.publish(&mut model, &["alpha beta gamma"]).unwrap();
            session
        }
        fn snapshot(&self) -> AppDataSnapshot {
            AppDataSnapshot::open(self.0.clone(), BUNDLE.into()).unwrap()
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn pages_preserve_reading_identity_unicode_counts_and_ordered_sequences() {
        let fixture = Fixture::new();
        fixture.seed();
        let mut data = fixture.snapshot();
        assert_eq!((data.words(), data.grams(), data.revision), (7, 5, 1));
        let first = data.page(DataKind::Words, "", false, 0, 2).unwrap();
        assert_eq!(first.total, 7);
        assert_eq!(
            first.entries.iter().map(|e| e.count).collect::<Vec<_>>(),
            [9, 8]
        );
        let second = data.page(DataKind::Words, "", false, 2, 2).unwrap();
        assert_eq!(
            second.entries.iter().map(|e| e.count).collect::<Vec<_>>(),
            [5, 4]
        );
        let same_text = data.page(DataKind::Words, "行", false, 0, 100).unwrap();
        assert_eq!(
            same_text
                .entries
                .iter()
                .map(|e| e.words[0].reading.as_slice())
                .collect::<Vec<_>>(),
            [b"hang".as_slice(), b"xing".as_slice()]
        );
        assert_eq!(
            data.page(DataKind::Words, "ACCENT", false, 0, 100)
                .unwrap()
                .entries[0]
                .words[0]
                .text
                .as_bytes(),
            "e\u{301}".as_bytes()
        );
        let ascending = data.page(DataKind::Words, "", true, 0, 100).unwrap();
        assert_eq!(
            ascending.entries[0].words[0].text.as_bytes(),
            "é".as_bytes()
        );
        let grams = data
            .page(DataKind::Grams, "ALPHA BETA", false, 0, 100)
            .unwrap();
        assert_eq!(grams.total, 4);
        assert_eq!(
            grams
                .entries
                .iter()
                .map(|e| e.words.len())
                .collect::<Vec<_>>(),
            [2, 3, 4, 5]
        );
        assert!(
            data.page(DataKind::Grams, "no match", false, 0, 100)
                .unwrap()
                .entries
                .is_empty()
        );
        assert!(data.page(DataKind::Words, "", false, 0, 101).is_err());
    }

    #[test]
    fn deleting_a_word_remaps_all_orders_and_preserves_surviving_counts_and_aliases() {
        let fixture = Fixture::new();
        let mut session = fixture.seed();
        let data = fixture.snapshot();
        data.delete(DataKind::Words, 0, Some(&mut session)).unwrap();
        let mut after = fixture.snapshot();
        assert_eq!((after.words(), after.grams(), after.revision), (6, 1, 2));
        assert_eq!(session.previous, ["alpha beta gamma"]);
        assert_eq!(session.revision, 2);
        assert!(!after.model.grams.uses_surface_tokens());
        after
            .model
            .grams
            .check_lexicon(&after.model.lexicon)
            .unwrap();
        let beta = after.model.lexicon.exact(IndexId(1), b"b").next().unwrap();
        assert_eq!((beta.text, beta.count, beta.id.0), ("beta", 3, 0));
        let grams = after.page(DataKind::Grams, "", false, 0, 100).unwrap();
        assert_eq!(grams.entries[0].count, 6);
        assert_eq!(
            grams.entries[0]
                .words
                .iter()
                .map(|w| w.text.as_str())
                .collect::<Vec<_>>(),
            ["beta", "gamma"]
        );
        // The unchanged previous sample must not put the removed word back.
        assert!(
            !session
                .observe(&Lexicon::new(), &["alpha beta gamma"])
                .unwrap()
        );
        assert_eq!(fixture.snapshot().words(), 6);
    }

    #[test]
    fn deleting_a_gram_preserves_words_and_overlapping_higher_orders_and_rejects_a_stale_delete() {
        let fixture = Fixture::new();
        fixture.seed();
        let mut data = fixture.snapshot();
        let before = data.page(DataKind::Words, "", false, 0, 100).unwrap();
        data.delete(DataKind::Grams, 0, None).unwrap();
        let mut after = fixture.snapshot();
        assert_eq!(after.grams(), 4);
        assert_eq!(
            after
                .page(DataKind::Words, "", false, 0, 100)
                .unwrap()
                .entries,
            before.entries
        );
        assert_eq!(after.model.grams.sizes(), [1, 1, 1, 1]);
        let files: Vec<_> = FILES
            .iter()
            .map(|file| fs::read(fixture.0.join(file)).unwrap())
            .collect();
        assert_eq!(
            data.delete(DataKind::Words, 1, None).unwrap_err().kind(),
            io::ErrorKind::WouldBlock
        );
        assert_eq!(
            files,
            FILES
                .iter()
                .map(|file| fs::read(fixture.0.join(file)).unwrap())
                .collect::<Vec<_>>()
        );
        // An already-open inspector remains a fixed snapshot even after another writer changes files.
        assert_eq!(
            data.page(DataKind::Grams, "", false, 0, 100).unwrap().total,
            5
        );
    }

    #[test]
    fn same_surface_different_readings_can_be_deleted_independently() {
        let fixture = Fixture::new();
        fixture.seed();
        let data = fixture.snapshot();
        data.delete(DataKind::Words, 3, None).unwrap();
        let mut after = fixture.snapshot();
        let rows = after.page(DataKind::Words, "行", false, 0, 100).unwrap();
        assert_eq!(rows.total, 1);
        assert_eq!(
            (
                rows.entries[0].words[0].reading.as_slice(),
                rows.entries[0].count
            ),
            (b"xing".as_slice(), 4)
        );
        after
            .model
            .grams
            .check_lexicon(&after.model.lexicon)
            .unwrap();
    }

    #[test]
    fn missing_profiles_are_not_created_and_legacy_browsing_does_not_migrate() {
        let fixture = Fixture::new();
        assert!(AppDataSnapshot::open(fixture.0.clone(), BUNDLE.into()).is_err());
        assert!(!fixture.0.exists());
        fixture.seed();
        let legacy = fixture.0.join("snapshot-a");
        private_directory(&legacy).unwrap();
        for name in FILES {
            fs::rename(fixture.0.join(name), legacy.join(name)).unwrap();
        }
        fs::write(fixture.0.join("current"), "snapshot-a\n").unwrap();
        assert_eq!(fixture.snapshot().words(), 7);
        assert!(fixture.0.join("current").exists());
        assert!(!fixture.0.join(FILES[2]).exists());
        fixture.snapshot().delete(DataKind::Words, 0, None).unwrap();
        assert!(!fixture.0.join("current").exists());
        assert_eq!(fixture.snapshot().words(), 6);
    }

    #[test]
    fn corrupt_pairs_and_invalid_ordinals_never_replace_existing_data() {
        let fixture = Fixture::new();
        fixture.seed();
        let data = fixture.snapshot();
        assert!(data.delete(DataKind::Grams, usize::MAX, None).is_err());
        fs::write(fixture.0.join(FILES[1]), b"corrupt fixture").unwrap();
        assert!(AppDataSnapshot::open(fixture.0.clone(), BUNDLE.into()).is_err());
        assert!(data.delete(DataKind::Words, 0, None).is_err());
        assert_eq!(
            fs::read(fixture.0.join(FILES[1])).unwrap(),
            b"corrupt fixture"
        );
    }
}
