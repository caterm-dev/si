//! Storage-only app learning: compare one previous snapshot and append new paragraphs.
pub mod data;
mod filter;
use crate::segmentation::Segmenter;

use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use si_gram::GramBuilder;
use si_lexicon::Lexicon;

use super::super::{AppLearningConfig, EngineResources, lock_destination, pruning::prune_with};
use super::{Binding, ingest, snapshot};

const FILES: [&str; 3] = ["app.silex", "app.sigram", "meta-v1.txt"];

/// Only the previous accepted snapshot is retained, independently for each app.
/// Source text is transient; edits append observations. Capacity pruning may remove old counts.
pub struct AppLearningSession {
    binding: Binding,
    directory: PathBuf,
    bundle: String,
    previous: BTreeMap<String, Vec<String>>,
    last_matched_words: usize,
    revision: u64,
    config: AppLearningConfig,
}

impl AppLearningSession {
    pub fn open(directory: PathBuf, bundle: String) -> io::Result<Self> {
        Self::open_with_config(directory, bundle, AppLearningConfig::default())
    }

    pub fn open_with_config(
        directory: PathBuf,
        bundle: String,
        config: AppLearningConfig,
    ) -> io::Result<Self> {
        Self::open_bound(directory, bundle, config, Binding::default())
    }

    pub fn open_with_base(
        directory: PathBuf,
        bundle: String,
        base: &EngineResources,
    ) -> io::Result<Self> {
        Self::open_bound(
            directory,
            bundle,
            AppLearningConfig::default(),
            Binding {
                registry: base.registry.clone(),
                app: true,
            },
        )
    }

    fn open_bound(
        directory: PathBuf,
        bundle: String,
        config: AppLearningConfig,
        binding: Binding,
    ) -> io::Result<Self> {
        if bundle.is_empty()
            || bundle.len() > 255
            || !bundle
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b".-_".contains(&b))
        {
            return Err(invalid("invalid application identifier"));
        }
        private_directory(&directory)?;
        let _lock = lock_destination(&directory.join("model"), false)?;
        recover(&directory, &bundle, &binding)?;
        let mut model = if directory.join(FILES[2]).exists() {
            Some(read_state(&directory, &bundle, &binding)?)
        } else {
            if FILES[..2].iter().any(|name| directory.join(name).exists()) {
                return Err(invalid("incomplete app model"));
            }
            None
        };
        let revision = if model.is_some() {
            revision_at(&directory, &bundle)?
        } else {
            0
        };
        let mut session = Self {
            binding,
            directory,
            bundle,
            previous: BTreeMap::new(),
            last_matched_words: 0,
            revision,
            config,
        };
        // A lower configured limit also applies to an existing valid model. Finish any old
        // transaction first, then publish the trimmed pair as one new revision.
        if let Some(model) = model.as_mut() {
            let filtered = filter::retain_chinese(model)?;
            if filtered || file_bytes(&session.directory)? > config.max_model_bytes {
                session.publish(model, None)?;
            }
        }
        Ok(session)
    }

    pub fn max_snapshot_bytes(&self) -> usize {
        self.config.max_snapshot_bytes
    }

    /// Chinese word occurrences in newly ingested paragraphs, before capacity pruning.
    pub fn last_matched_words(&self) -> usize {
        self.last_matched_words
    }

    /// Compare exact paragraph occurrences with the previous snapshot, irrespective of order.
    /// Repetitions in one snapshot are preserved; returning to older unseen-in-last text counts again.
    pub fn observe(&mut self, base: &Lexicon, text: &[&str]) -> io::Result<bool> {
        self.observe_indexed("", base, None, text)
    }

    /// Reuse the resident base-only written-text index; ingestion builds only
    /// the app's changed written forms. File publication remains unchanged.
    pub fn observe_with_base_index(
        &mut self,
        base_index: &Segmenter<'_>,
        text: &[&str],
    ) -> io::Result<bool> {
        self.observe_source("", base_index, text)
    }

    /// Share the persisted revision while comparing only snapshots from this source.
    pub fn observe_source(
        &mut self,
        source: &str,
        index: &Segmenter<'_>,
        text: &[&str],
    ) -> io::Result<bool> {
        let base = index
            .base_lexicon()
            .ok_or_else(|| invalid("expected a base-only text index"))?;
        self.observe_indexed(source, base, Some(index), text)
    }

    pub fn forget_source(&mut self, source: &str) {
        self.previous.remove(source);
    }

    fn remember(&mut self, source: &str, text: &[&str]) {
        if text.is_empty() {
            self.forget_source(source);
        } else {
            self.previous.insert(
                source.to_owned(),
                text.iter().map(|p| (*p).to_owned()).collect(),
            );
        }
    }

    fn observe_indexed(
        &mut self,
        source: &str,
        base: &Lexicon,
        base_index: Option<&Segmenter<'_>>,
        text: &[&str],
    ) -> io::Result<bool> {
        self.last_matched_words = 0;
        if text
            .iter()
            .try_fold(0usize, |total, p| total.checked_add(p.len()))
            .is_none_or(|bytes| bytes > self.config.max_snapshot_bytes)
        {
            return Ok(false);
        }
        if text.iter().any(|p| p.is_empty()) {
            return Err(invalid("empty app paragraph"));
        }
        let _lock = lock_destination(&self.directory.join("model"), false)?;
        recover(&self.directory, &self.bundle, &self.binding)?;
        let revision = if self.directory.join(FILES[2]).exists() {
            revision_at(&self.directory, &self.bundle)?
        } else {
            0
        };
        if revision != self.revision {
            return Err(invalid("app model changed externally"));
        }
        let mut remaining = BTreeMap::<&str, usize>::new();
        for paragraph in self.previous.get(source).into_iter().flatten() {
            *remaining.entry(paragraph).or_default() += 1;
        }
        let mut added = Vec::new();
        for &paragraph in text {
            match remaining.get_mut(paragraph) {
                Some(count) if *count > 0 => *count -= 1,
                _ => added.push(paragraph),
            }
        }
        if added.is_empty() {
            self.remember(source, text);
            return Ok(false);
        }
        let mut model = if self.revision == 0 {
            empty_state()
        } else {
            read_state(&self.directory, &self.bundle, &self.binding)?
        };
        let report = ingest::observe_app_indexed(
            &mut model,
            base,
            base_index,
            added.into_iter().map(Ok),
            self.config.max_order,
        )?;
        self.publish(&mut model, Some((source, text)))?;
        self.last_matched_words = report.matched_words;
        Ok(true)
    }

    fn publish(
        &mut self,
        model: &mut snapshot::State,
        observation: Option<(&str, &[&str])>,
    ) -> io::Result<()> {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(io::Error::other)?
            .as_secs();
        let revision = self
            .revision
            .checked_add(1)
            .ok_or_else(|| invalid("app revision overflow"))?;
        let metadata = |words, grams| {
            format!(
                "SI-APP-LEARNING-1\n{}\n{now}\n{revision}\n{words}\n{grams}\n{}\n",
                self.bundle,
                observation.map_or(0, |(_, text)| text.len())
            )
        };
        let minimum_pair = empty_state();
        let minimum_bytes =
            minimum_pair.grams.serialized_size() + self.binding.size(&mut Lexicon::new())?;
        if self.config.max_model_bytes < minimum_bytes + metadata(0, 0).len() as u64 {
            return Err(invalid(
                "app capacity is smaller than empty model and metadata",
            ));
        }
        let before = metadata(
            model.lexicon.len(),
            model.grams.sizes().iter().sum::<usize>(),
        );
        let budget = self
            .config
            .max_model_bytes
            .saturating_sub(before.len() as u64)
            .max(minimum_bytes);
        prune_with(&mut model.lexicon, &mut model.grams, budget, |lex| {
            self.binding.size(lex)
        })?;
        let metadata = metadata(
            model.lexicon.len(),
            model.grams.sizes().iter().sum::<usize>(),
        );
        let staged = self.directory.join(".pending");
        remove_directory(&staged)?;
        private_directory(&staged)?;
        self.binding.save(
            &mut model.lexicon,
            &mut model.grams,
            &staged.join(FILES[0]),
            &staged.join(FILES[1]),
        )?;
        let mut meta = snapshot::private_file(&staged.join(FILES[2]))?;
        meta.write_all(metadata.as_bytes())?;
        meta.sync_all()?;
        if let Err(error) = sync_files(&staged, self.config.max_model_bytes) {
            // An unarmed oversized write must not remain as retained model data.
            let _ = remove_directory(&staged);
            return Err(error);
        }
        // The marker commits a roll-forward transaction. Temporary files are removed on success.
        // Advance memory as soon as the marker exists: a failed rename must not double-count on retry.
        let marker = snapshot::private_file(&self.directory.join(".publishing"))?;
        if let Some((source, text)) = observation {
            self.remember(source, text);
        }
        self.revision = revision;
        marker.sync_all()?;
        sync(&self.directory)?;
        recover(&self.directory, &self.bundle, &self.binding)
    }
}

fn empty_state() -> snapshot::State {
    snapshot::State {
        lexicon: Lexicon::new(),
        grams: GramBuilder::new().finish().expect("empty grams"),
        batches: BTreeSet::new(),
    }
}

fn read_state(directory: &Path, bundle: &str, binding: &Binding) -> io::Result<snapshot::State> {
    if !fs::symlink_metadata(directory)?.is_dir() {
        return Err(invalid("app model requires a regular directory"));
    }
    revision_at(directory, bundle)?;
    for name in FILES {
        let meta = fs::symlink_metadata(directory.join(name))?;
        if !meta.is_file() {
            return Err(invalid("app model requires regular files"));
        }
    }
    let (lexicon, grams) = binding.open(&directory.join(FILES[0]), &directory.join(FILES[1]))?;
    Ok(snapshot::State {
        lexicon,
        grams,
        batches: BTreeSet::new(),
    })
}

fn revision_at(directory: &Path, bundle: &str) -> io::Result<u64> {
    let path = directory.join(FILES[2]);
    let info = fs::symlink_metadata(&path)?;
    if !info.is_file() || info.len() > 4096 {
        return Err(invalid("invalid app metadata"));
    }
    let meta = fs::read_to_string(path)?;
    let lines: Vec<_> = meta.lines().collect();
    if lines.len() != 7
        || lines[0] != "SI-APP-LEARNING-1"
        || lines[1] != bundle
        || lines[2..].iter().any(|line| line.parse::<u64>().is_err())
    {
        return Err(invalid("invalid app metadata or identity"));
    }
    lines[3]
        .parse()
        .map_err(|_| invalid("invalid app revision"))
}

/// Call under the app lock. If interrupted, finish publishing the one staged model on next open.
fn recover(directory: &Path, bundle: &str, binding: &Binding) -> io::Result<()> {
    let marker = directory.join(".publishing");
    let staged = directory.join(".pending");
    if !marker.exists() {
        return remove_directory(&staged);
    }
    let info = fs::symlink_metadata(&marker)?;
    if !info.is_file() || info.len() != 0 {
        return Err(invalid("invalid app publication marker"));
    }
    if !fs::symlink_metadata(&staged)?.is_dir() {
        return Err(invalid("invalid app staging directory"));
    }
    // Validate the complete proposed pair before changing any remaining fixed file.
    let candidate = |name: &str| {
        let path = staged.join(name);
        if path.exists() {
            path
        } else {
            directory.join(name)
        }
    };
    let meta_directory = if staged.join(FILES[2]).exists() {
        &staged
    } else {
        directory
    };
    revision_at(meta_directory, bundle)?;
    for name in FILES {
        let meta = fs::symlink_metadata(candidate(name))?;
        if !meta.is_file() {
            return Err(invalid("invalid staged app file"));
        }
    }
    binding.open(&candidate(FILES[0]), &candidate(FILES[1]))?;
    for name in FILES {
        let source = staged.join(name);
        if source.exists() {
            if !fs::symlink_metadata(&source)?.is_file() {
                return Err(invalid("invalid staged app file"));
            }
            fs::rename(source, directory.join(name))?;
        }
    }
    read_state(directory, bundle, binding)?;
    sync(directory)?;
    fs::remove_file(marker)?;
    sync(directory)?;
    remove_directory(&staged)?;
    sync(directory)
}

fn sync_files(directory: &Path, max_bytes: u64) -> io::Result<()> {
    let mut bytes = 0;
    for name in FILES {
        let path = directory.join(name);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
        }
        bytes = total_bytes(bytes, fs::metadata(&path)?.len())?;
        File::open(path)?.sync_all()?;
    }
    if bytes > max_bytes {
        return Err(invalid("app model byte capacity reached"));
    }
    sync(directory)
}

fn file_bytes(directory: &Path) -> io::Result<u64> {
    FILES.iter().try_fold(0, |total, name| {
        total_bytes(total, fs::symlink_metadata(directory.join(name))?.len())
    })
}

fn total_bytes(total: u64, next: u64) -> io::Result<u64> {
    total
        .checked_add(next)
        .ok_or_else(|| invalid("app model byte size overflow"))
}

fn private_directory(path: &Path) -> io::Result<()> {
    if !path.exists() {
        let mut builder = fs::DirBuilder::new();
        builder.recursive(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            builder.mode(0o700);
        }
        builder.create(path)?;
    }
    let metadata = fs::symlink_metadata(path)?;
    if !metadata.is_dir() {
        return Err(invalid("app profile must be a regular directory"));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if metadata.permissions().mode() & 0o077 != 0 {
            return Err(invalid("app profile is not private"));
        }
    }
    Ok(())
}

fn remove_directory(path: &Path) -> io::Result<()> {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() => fs::remove_dir_all(path),
        Ok(_) => Err(invalid("app staging path must be a regular directory")),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e),
    }
}

fn sync(path: &Path) -> io::Result<()> {
    #[cfg(unix)]
    File::open(path)?.sync_all()?;
    Ok(())
}
fn invalid(message: &'static str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

#[cfg(test)]
mod tests {
    use super::*;
    use si_gram::GramOrder;
    use si_lexicon::IndexId;
    use std::sync::atomic::{AtomicU64, Ordering};
    const BUNDLE: &str = "org.example.synthetic";

    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            static ID: AtomicU64 = AtomicU64::new(0);
            Self(std::env::temp_dir().join(format!(
                "si-app-simple-{}-{}",
                std::process::id(),
                ID.fetch_add(1, Ordering::Relaxed)
            )))
        }
        fn session(&self) -> AppLearningSession {
            AppLearningSession::open(self.0.clone(), BUNDLE.into()).unwrap()
        }
        fn model(&self) -> snapshot::State {
            read_state(&self.0, BUNDLE, &Binding::default()).unwrap()
        }
        fn entries(&self) -> BTreeSet<String> {
            fs::read_dir(&self.0)
                .unwrap()
                .map(|e| e.unwrap().file_name().into_string().unwrap())
                .collect()
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }
    fn base() -> Lexicon {
        let mut lexicon = Lexicon::new();
        for word in ["甲", "乙", "丙", "丁", "戊"] {
            lexicon
                .add_reading(
                    IndexId(0),
                    crate::pinyin::word_reading(word).unwrap().as_bytes(),
                    word,
                    100,
                )
                .unwrap();
        }
        lexicon
    }
    fn count(state: &snapshot::State, text: &str) -> u64 {
        state
            .lexicon
            .words()
            .filter(|w| w.text == text)
            .map(|w| w.count)
            .sum()
    }

    #[test]
    fn english_words_and_addresses_are_excluded_and_break_chinese_adjacency() {
        for indexed in [false, true] {
            let fixture = Fixture::new();
            let mut session = fixture.session();
            let mut base = base();
            base.add_reading(IndexId(1), b"hello", "hello", 100)
                .unwrap();
            let index = Segmenter::new(&base);
            let paragraphs = [
                "甲乙 hello 丙丁",
                "甲乙HELLO丙丁",
                "甲乙 NovelZxq 丙丁",
                "甲乙 wobuzhidao 丙丁",
                "甲乙 https://example.test/path?q=hello 丙丁",
                "甲乙 user+tag@example.test 丙丁",
                "甲乙 A 丙丁",
            ];
            if indexed {
                session
                    .observe_with_base_index(&index, &paragraphs)
                    .unwrap();
            } else {
                session.observe(&base, &paragraphs).unwrap();
            }
            let state = fixture.model();
            assert_eq!(state.lexicon.len(), 4);
            assert!(state.lexicon.words().all(ingest::is_chinese));
            let ids = ["甲", "乙", "丙", "丁"].map(|s| state.lexicon.find_word(s).unwrap());
            assert_eq!(state.grams.sizes(), [2, 0, 0, 0]);
            assert_eq!(state.grams.count(&ids[..2]), Some(paragraphs.len() as u64));
            assert_eq!(state.grams.count(&ids[2..]), Some(paragraphs.len() as u64));
            assert_eq!(state.grams.count(&ids[1..3]), None);
            for word in state.lexicon.words() {
                assert_eq!(word.count, paragraphs.len() as u64);
            }
            state.grams.check_lexicon(&state.lexicon).unwrap();
        }
    }

    #[test]
    fn matched_words_count_only_new_chinese_occurrences() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        let base = base();
        let text = ["甲 乙 甲", "hello"];
        assert!(session.observe(&base, &text).unwrap());
        assert_eq!(session.last_matched_words(), 3);
        assert!(!session.observe(&base, &text).unwrap());
        assert_eq!(session.last_matched_words(), 0);
        assert!(session.observe(&base, &["甲 乙 甲", "world"]).unwrap());
        assert_eq!(session.last_matched_words(), 0);
        assert!(session.observe(&base, &["甲 乙 甲", "甲"]).unwrap());
        assert_eq!(session.last_matched_words(), 1);
    }

    #[test]
    fn english_only_samples_leave_no_vocabulary_or_grams() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        let mut base = base();
        base.add_reading(IndexId(1), b"hello", "hello", 100)
            .unwrap();
        let text = ["hello WORLD NovelZxq user@example.test https://example.test/path"];
        assert!(session.observe(&base, &text).unwrap());
        let state = fixture.model();
        assert!(state.lexicon.is_empty());
        assert_eq!(state.grams.sizes(), [0; 4]);
        assert!(!session.observe(&base, &text).unwrap());
    }

    #[test]
    fn legacy_english_is_filtered_for_conversion_and_atomically_removed_on_session_open() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        let mut state = empty_state();
        let english = state
            .lexicon
            .add_reading(IndexId(1), b"hello", "hello", 9)
            .unwrap();
        let other = state
            .lexicon
            .add_reading(IndexId(1), b"world", "world", 8)
            .unwrap();
        let ids: Vec<_> = base()
            .words()
            .map(|word| {
                let reading = word.reading.unwrap();
                state
                    .lexicon
                    .add_reading(reading.index, reading.key, word.text, word.count)
                    .unwrap()
            })
            .collect();
        state.lexicon.add_key(IndexId(0), b"alias", ids[0]).unwrap();
        let mut grams = GramBuilder::new();
        grams.set_max_order(si_gram::GramOrder::Fivegram);
        grams.observe(&ids).unwrap();
        grams.add(&[english, other], 9).unwrap();
        grams.add(&[english, ids[0]], 8).unwrap();
        state.grams = grams.finish().unwrap();
        state.grams.bind_lexicon(&state.lexicon).unwrap();
        session.publish(&mut state, None).unwrap();
        drop(session);
        let before: Vec<_> = FILES
            .iter()
            .map(|name| fs::read(fixture.0.join(name)).unwrap())
            .collect();
        let resources = data::AppDataSnapshot::open(fixture.0.clone(), BUNDLE.into())
            .unwrap()
            .into_resources()
            .unwrap();
        assert_eq!(resources.lexicon().len(), 5);
        assert_eq!(resources.grams().unwrap().sizes(), [4, 3, 2, 1]);
        for (name, bytes) in FILES.iter().zip(before) {
            assert_eq!(fs::read(fixture.0.join(name)).unwrap(), bytes);
        }
        let session = fixture.session();
        assert_eq!(session.revision, 2);
        let state = fixture.model();
        assert_eq!(state.lexicon.len(), 5);
        assert!(state.lexicon.words().all(ingest::is_chinese));
        assert_eq!(
            state
                .lexicon
                .exact(IndexId(0), b"alias")
                .next()
                .unwrap()
                .text,
            "甲"
        );
        assert!(state.lexicon.words().all(|word| word.count == 100));
        assert_eq!(state.grams.sizes(), [4, 3, 2, 1]);
        assert!(!state.grams.uses_surface_tokens());
        assert!(state.grams.bigrams().all(|(_, count)| count == 1));
        state.grams.check_lexicon(&state.lexicon).unwrap();
        drop(session);
        assert_eq!(fixture.session().revision, 2);
    }

    #[test]
    fn identical_and_reordered_snapshots_do_not_write_but_only_the_previous_is_remembered() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        let base = base();
        session.observe(&base, &["甲 乙", "丙 丁"]).unwrap();
        let before = fs::read(fixture.0.join(FILES[2])).unwrap();
        assert!(!session.observe(&base, &["甲 乙", "丙 丁"]).unwrap());
        assert!(!session.observe(&base, &["丙 丁", "甲 乙"]).unwrap());
        assert_eq!(fs::read(fixture.0.join(FILES[2])).unwrap(), before);
        session.observe(&base, &["丙 丁", "戊 甲"]).unwrap();
        session.observe(&base, &["甲 乙", "丙 丁"]).unwrap();
        assert_eq!(count(&fixture.model(), "甲"), 3);
        assert_eq!(count(&fixture.model(), "丙"), 1);
        assert_eq!(session.previous[""], ["甲 乙", "丙 丁"]);
    }

    #[test]
    fn changed_paragraphs_append_without_retracting_old_words_or_grams() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        let base = base();
        session.observe(&base, &["甲", "乙 丙", "丁"]).unwrap();
        session.observe(&base, &["甲", "乙 戊", "丁"]).unwrap();
        let state = fixture.model();
        assert_eq!(count(&state, "甲"), 1);
        assert_eq!(count(&state, "乙"), 2);
        assert_eq!(count(&state, "丙"), 1);
        assert_eq!(count(&state, "戊"), 1);
        let 乙 = state.lexicon.find_word("乙").unwrap();
        let 丙 = state.lexicon.find_word("丙").unwrap();
        let 戊 = state.lexicon.find_word("戊").unwrap();
        assert_eq!(state.grams.count(&[乙, 丙]), Some(1));
        assert_eq!(state.grams.count(&[乙, 戊]), Some(1));
    }

    #[test]
    fn occurrence_difference_and_empty_snapshots_preserve_the_simple_policy() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        let base = base();
        session.observe(&base, &["甲 乙", "甲 乙"]).unwrap();
        assert!(!session.observe(&base, &["甲 乙", "甲 乙"]).unwrap());
        session
            .observe(&base, &["甲 乙", "甲 乙", "甲 乙"])
            .unwrap();
        assert_eq!(count(&fixture.model(), "甲"), 3);
        assert!(!session.observe(&base, &[]).unwrap());
        assert!(session.previous.is_empty());
        session.observe(&base, &["甲 乙"]).unwrap();
        assert_eq!(count(&fixture.model(), "甲"), 4);
    }

    #[test]
    fn fixed_files_are_private_and_restart_starts_with_an_empty_previous_snapshot() {
        let fixture = Fixture::new();
        let base = base();
        fixture.session().observe(&base, &["甲 乙"]).unwrap();
        fixture.session().observe(&base, &["甲 乙"]).unwrap();
        assert_eq!(count(&fixture.model(), "甲"), 2);
        assert_eq!(
            fixture.entries(),
            FILES
                .into_iter()
                .chain(["model.lock"])
                .map(str::to_owned)
                .collect()
        );
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(
                fs::metadata(&fixture.0).unwrap().permissions().mode() & 0o777,
                0o700
            );
            for name in FILES {
                assert_eq!(
                    fs::metadata(fixture.0.join(name))
                        .unwrap()
                        .permissions()
                        .mode()
                        & 0o777,
                    0o600
                );
            }
        }
        assert!(
            !fs::read_to_string(fixture.0.join(FILES[2]))
                .unwrap()
                .contains("甲 乙")
        );
    }

    #[test]
    fn stale_writers_and_invalid_snapshots_leave_the_existing_model_unchanged() {
        let fixture = Fixture::new();
        let base = base();
        let mut first = fixture.session();
        let mut stale = fixture.session();
        first.observe(&base, &["甲 乙"]).unwrap();
        assert!(stale.observe(&base, &["丙 丁"]).is_err());
        assert!(
            !first
                .observe(
                    &base,
                    &[&"x".repeat(AppLearningConfig::default().max_snapshot_bytes + 1)]
                )
                .unwrap()
        );
        assert!(!first.observe(&base, &["甲 乙"]).unwrap());
        assert_eq!(count(&fixture.model(), "丙"), 0);
        assert_eq!(count(&fixture.model(), "甲"), 1);
    }

    #[test]
    fn publication_recovery_finishes_each_interrupted_file_boundary() {
        for moved in 0..=3 {
            let fixture = Fixture::new();
            let base = base();
            fixture.session().observe(&base, &["甲 乙"]).unwrap();
            let mut state = fixture.model();
            ingest::observe(&mut state, &base, [Ok("丙 丁")], GramOrder::Fourgram).unwrap();
            let staged = fixture.0.join(".pending");
            private_directory(&staged).unwrap();
            state.lexicon.save(staged.join(FILES[0])).unwrap();
            state.grams.bind_lexicon(&state.lexicon).unwrap();
            state.grams.save(staged.join(FILES[1])).unwrap();
            writeln!(
                snapshot::private_file(&staged.join(FILES[2])).unwrap(),
                "SI-APP-LEARNING-1\n{BUNDLE}\n0\n2\n{}\n{}\n1",
                state.lexicon.len(),
                state.grams.sizes().iter().sum::<usize>()
            )
            .unwrap();
            sync_files(&staged, AppLearningConfig::default().max_model_bytes).unwrap();
            snapshot::private_file(&fixture.0.join(".publishing"))
                .unwrap()
                .sync_all()
                .unwrap();
            for name in FILES.iter().take(moved) {
                fs::rename(staged.join(name), fixture.0.join(name)).unwrap();
            }
            let session = fixture.session();
            assert_eq!(session.revision, 2);
            assert_eq!(count(&fixture.model(), "甲"), 1);
            assert_eq!(count(&fixture.model(), "丙"), 1);
            assert_eq!(fixture.entries().len(), 4);
        }
    }

    #[test]
    fn retry_after_an_interrupted_publication_does_not_count_the_batch_twice() {
        let fixture = Fixture::new();
        let base = base();
        let mut session = fixture.session();
        session.observe(&base, &["甲 乙"]).unwrap();
        let mut state = fixture.model();
        ingest::observe(&mut state, &base, [Ok("丙 丁")], GramOrder::Fourgram).unwrap();
        // Block the second rename after the transaction has been armed and its first file moved.
        fs::remove_file(fixture.0.join(FILES[1])).unwrap();
        private_directory(&fixture.0.join(FILES[1])).unwrap();
        assert!(
            session
                .publish(&mut state, Some(("", &["甲 乙", "丙 丁"])))
                .is_err()
        );
        fs::remove_dir(fixture.0.join(FILES[1])).unwrap();
        assert!(!session.observe(&base, &["甲 乙", "丙 丁"]).unwrap());
        assert_eq!(count(&fixture.model(), "甲"), 1);
        assert_eq!(count(&fixture.model(), "丙"), 1);
        assert_eq!(fixture.entries().len(), 4);
    }

    #[test]
    fn corrupt_staged_files_are_rejected_before_replacing_valid_fixed_files() {
        let fixture = Fixture::new();
        let base = base();
        fixture.session().observe(&base, &["甲 乙"]).unwrap();
        let before: Vec<_> = FILES
            .iter()
            .map(|name| fs::read(fixture.0.join(name)).unwrap())
            .collect();
        let staged = fixture.0.join(".pending");
        private_directory(&staged).unwrap();
        for name in FILES {
            fs::copy(fixture.0.join(name), staged.join(name)).unwrap();
        }
        fs::write(staged.join(FILES[0]), b"invalid lexicon").unwrap();
        snapshot::private_file(&fixture.0.join(".publishing"))
            .unwrap()
            .sync_all()
            .unwrap();
        assert!(AppLearningSession::open(fixture.0.clone(), BUNDLE.into()).is_err());
        for (name, bytes) in FILES.iter().zip(before) {
            assert_eq!(fs::read(fixture.0.join(name)).unwrap(), bytes);
        }
    }

    #[test]
    fn snapshot_byte_boundary_is_512_kib_and_overflow_does_not_replace_the_previous_snapshot() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        let base = base();
        let exact = " ".repeat(session.max_snapshot_bytes() - "甲 乙".len()) + "甲 乙";
        assert!(session.observe(&base, &[&exact]).unwrap());
        let before = fs::read(fixture.0.join(FILES[2])).unwrap();
        assert!(!session.observe(&base, &[&(exact.clone() + "é")]).unwrap());
        assert_eq!(
            session.previous[""].as_slice(),
            std::slice::from_ref(&exact)
        );
        assert!(!session.observe(&base, &[&exact]).unwrap());
        assert_eq!(fs::read(fixture.0.join(FILES[2])).unwrap(), before);
        assert_eq!(count(&fixture.model(), "甲"), 1);
    }

    #[test]
    fn paragraph_count_has_no_separate_quota() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        assert!(session.observe(&base(), &vec!["甲 乙"; 300]).unwrap());
        assert_eq!(count(&fixture.model(), "甲"), 300);
    }

    #[test]
    fn model_file_limit_counts_only_the_combined_64_mib_boundary() {
        let fixture = Fixture::new();
        private_directory(&fixture.0).unwrap();
        let lexicon = snapshot::private_file(&fixture.0.join(FILES[0])).unwrap();
        snapshot::private_file(&fixture.0.join(FILES[1])).unwrap();
        let mut meta = snapshot::private_file(&fixture.0.join(FILES[2])).unwrap();
        writeln!(meta, "SI-APP-LEARNING-1\n{BUNDLE}\n0\n1\n0\n0\n0").unwrap();
        let metadata_bytes = fs::metadata(fixture.0.join(FILES[2])).unwrap().len();
        let max_bytes = AppLearningConfig::default().max_model_bytes;
        lexicon.set_len(max_bytes - metadata_bytes).unwrap();
        assert!(sync_files(&fixture.0, max_bytes).is_ok());
        lexicon.set_len(max_bytes - metadata_bytes + 1).unwrap();
        assert!(sync_files(&fixture.0, max_bytes).is_err());
    }

    #[test]
    fn configured_order_controls_new_gram_observations() {
        for max_order in [GramOrder::Bigram, GramOrder::Fourgram, GramOrder::Fivegram] {
            let fixture = Fixture::new();
            let config = AppLearningConfig {
                max_order,
                ..AppLearningConfig::default()
            };
            let mut session =
                AppLearningSession::open_with_config(fixture.0.clone(), BUNDLE.into(), config)
                    .unwrap();
            session.observe(&base(), &["甲 乙 丙 丁 戊"]).unwrap();
            let state = fixture.model();
            let ids: Vec<_> = ["甲", "乙", "丙", "丁", "戊"]
                .map(|word| state.lexicon.find_word(word).unwrap())
                .into();
            assert_eq!(state.grams.count(&ids[..2]), Some(1));
            assert_eq!(
                state.grams.count(&ids[..4]),
                (max_order != GramOrder::Bigram).then_some(1)
            );
            assert_eq!(
                state.grams.count(&ids),
                (max_order == GramOrder::Fivegram).then_some(1)
            );
        }
    }

    #[test]
    fn configured_snapshot_limit_skips_overflow_without_changing_the_previous_snapshot() {
        let fixture = Fixture::new();
        let config = AppLearningConfig {
            max_snapshot_bytes: 7,
            ..AppLearningConfig::default()
        };
        let mut session =
            AppLearningSession::open_with_config(fixture.0.clone(), BUNDLE.into(), config).unwrap();
        assert!(session.observe(&base(), &["甲 乙"]).unwrap());
        assert!(!session.observe(&base(), &["甲 乙é"]).unwrap());
        assert_eq!(session.previous[""], ["甲 乙"]);
        assert!(!session.observe(&base(), &["甲 乙"]).unwrap());
        assert_eq!(count(&fixture.model(), "甲"), 1);
    }

    #[test]
    fn shared_budget_applies_across_sources_without_resetting_their_comparisons() {
        let fixture = Fixture::new();
        let mut writer = fixture.session();
        let base = base();
        let index = Segmenter::new(&base);
        assert!(writer.observe_source("first", &index, &["甲 乙"]).unwrap());
        let budget = file_bytes(&fixture.0).unwrap();
        writer.config.max_model_bytes = budget;
        assert!(
            writer
                .observe_source("second", &index, &["丙 丁 戊"])
                .unwrap()
        );
        assert!(file_bytes(&fixture.0).unwrap() <= budget);
        assert!(fixture.model().lexicon.len() < 5);
        assert!(!writer.observe_source("first", &index, &["甲 乙"]).unwrap());
        assert!(
            !writer
                .observe_source("second", &index, &["丙 丁 戊"])
                .unwrap()
        );
    }

    #[test]
    fn configured_model_limit_prunes_and_publishes_without_pausing_learning() {
        let fixture = Fixture::new();
        fixture.session().observe(&base(), &["甲 乙"]).unwrap();
        let before: Vec<_> = FILES
            .iter()
            .map(|name| fs::read(fixture.0.join(name)).unwrap())
            .collect();
        let config = AppLearningConfig {
            max_model_bytes: before.iter().map(|bytes| bytes.len() as u64).sum(),
            ..AppLearningConfig::default()
        };
        let mut session =
            AppLearningSession::open_with_config(fixture.0.clone(), BUNDLE.into(), config).unwrap();
        assert!(session.observe(&base(), &["丙 丁 戊"]).unwrap());
        assert_eq!(session.previous[""], ["丙 丁 戊"]);
        assert_eq!(session.revision, 2);
        assert!(file_bytes(&fixture.0).unwrap() <= config.max_model_bytes);
        let state = fixture.model();
        state.grams.check_lexicon(&state.lexicon).unwrap();
        assert!(state.lexicon.len() < 5);
        assert!(!session.observe(&base(), &["丙 丁 戊"]).unwrap());
        assert!(!fixture.0.join(".pending").exists());
        assert!(!fixture.0.join(".publishing").exists());
    }

    #[test]
    fn lowering_capacity_prunes_existing_models_and_preserves_frequent_words_on_open() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        session.observe(&base(), &["甲 乙 丙 丁 戊"]).unwrap();
        session.observe(&base(), &["甲"; 10]).unwrap();
        drop(session);
        // Choose a capacity that can retain the frequent word plus current-format
        // headers and metadata, independently of the snapshot encoding version.
        let mut frequent = fixture.model();
        frequent.lexicon.retain(|word| word.text == "甲").unwrap();
        let budget = frequent.lexicon.serialized_size().unwrap()
            + empty_state().grams.serialized_size()
            + fs::metadata(fixture.0.join(FILES[2])).unwrap().len()
            + 8;
        let config = AppLearningConfig {
            max_model_bytes: budget,
            ..AppLearningConfig::default()
        };
        let session =
            AppLearningSession::open_with_config(fixture.0.clone(), BUNDLE.into(), config).unwrap();
        assert_eq!(session.revision, 3);
        assert!(session.previous.is_empty());
        assert!(file_bytes(&fixture.0).unwrap() <= budget);
        let state = fixture.model();
        assert_eq!(count(&state, "甲"), 11);
        assert!(state.lexicon.len() < 5);
        assert_eq!(state.grams.sizes(), [0; 4]);
        state.grams.check_lexicon(&state.lexicon).unwrap();
        drop(session);
        assert_eq!(
            AppLearningSession::open_with_config(fixture.0.clone(), BUNDLE.into(), config)
                .unwrap()
                .revision,
            3
        );
    }

    #[test]
    fn impossible_capacity_preserves_fixed_files_and_unaccepted_snapshot() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        session.observe(&base(), &["甲 乙"]).unwrap();
        let before: Vec<_> = FILES
            .iter()
            .map(|name| fs::read(fixture.0.join(name)).unwrap())
            .collect();
        session.config.max_model_bytes = 1;
        assert!(session.observe(&base(), &["丙 丁"]).is_err());
        assert_eq!(session.previous[""], ["甲 乙"]);
        assert_eq!(session.revision, 1);
        assert!(
            AppLearningSession::open_with_config(fixture.0.clone(), BUNDLE.into(), session.config)
                .is_err()
        );
        for (name, bytes) in FILES.iter().zip(before) {
            assert_eq!(fs::read(fixture.0.join(name)).unwrap(), bytes);
        }
        assert!(!fixture.0.join(".publishing").exists());
    }

    #[test]
    fn interrupted_pruned_publication_recovers_without_counting_the_snapshot_again() {
        let fixture = Fixture::new();
        let mut session = fixture.session();
        session.observe(&base(), &["甲 乙"]).unwrap();
        session.config.max_model_bytes = file_bytes(&fixture.0).unwrap();
        let mut state = fixture.model();
        ingest::observe(&mut state, &base(), [Ok("丙 丁 戊")], GramOrder::Fourgram).unwrap();
        fs::remove_file(fixture.0.join(FILES[2])).unwrap();
        private_directory(&fixture.0.join(FILES[2])).unwrap();
        assert!(
            session
                .publish(&mut state, Some(("", &["丙 丁 戊"])))
                .is_err()
        );
        fs::remove_dir(fixture.0.join(FILES[2])).unwrap();
        assert!(!session.observe(&base(), &["丙 丁 戊"]).unwrap());
        assert_eq!(session.revision, 2);
        assert!(file_bytes(&fixture.0).unwrap() <= session.config.max_model_bytes);
        let saved = fixture.model();
        assert_eq!(
            saved.lexicon.words().collect::<Vec<_>>(),
            state.lexicon.words().collect::<Vec<_>>()
        );
        saved.grams.check_lexicon(&saved.lexicon).unwrap();
        assert!(!fixture.0.join(".pending").exists());
    }
}
