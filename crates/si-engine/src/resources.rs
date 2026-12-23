//! Resource loading and offline import shared by SI frontends.

mod csv_output;
mod engine_config;
mod learn;
mod learning_config;
mod lexicon_delete;
mod paragraph;
mod paragraph_review;
mod paragraph_snapshot;
mod progress;
mod pruning;
mod review;
mod snapshot_csv;
mod source;
pub mod user;
mod word_ids;
use std::sync::Arc;
use word_ids::Registry;
pub use word_ids::build_word_ids;

use std::ffi::OsString;
use std::fs::{self, OpenOptions};
use std::io;
use std::path::{Path, PathBuf};

use si_gram::{BigramModel, GramBuilder, GramModel};
use si_lexicon::{IndexId, Lexicon, WordId};

pub use si_gram::{GramOrder, GramSizes};

pub use engine_config::{
    CandidateSearchConfig, EngineConfig, FieldContextConfig, PinyinCorrectionConfig,
    RerankerConfig, SpellingScoringConfig, StatisticalScoringConfig,
};
pub use learning_config::{AppLearningConfig, LearningConfig, SiConfig};
pub use lexicon_delete::delete_lexicon_word;
pub use progress::CorpusProgress;
use progress::ProgressReporter;
pub use pruning::{ModelPruning, prune_model_to_bytes};

/// The resources used by a conversion engine.
pub struct EngineResources {
    lexicon: Arc<Lexicon>,
    registry: Option<Arc<Registry>>,
    grams: Option<GramModel>,
    pub(crate) runtime: Option<Runtime>,
}

pub(crate) struct Runtime {
    pub(crate) segments: crate::segmentation::RuntimeSegments,
    pub(crate) lookup: crate::conversion::RuntimeLookup,
    pub(crate) incoming: Arc<si_runtime::Array<f64>>,
}

impl EngineResources {
    pub fn open(lexicon: &Path, grams: Option<&Path>) -> io::Result<Self> {
        paragraph_snapshot::check_no_pending_ingest(lexicon)?;
        if let Some(grams) = grams {
            paragraph_snapshot::check_no_pending_ingest(grams)?;
        }
        let registry = word_ids::read(lexicon)?;
        let lexicon = Arc::new(Lexicon::open(lexicon)?);
        let registry = Registry::load(&lexicon, &registry, true)?;
        let grams = grams
            .map(|path| open_compatible_grams(path, &lexicon))
            .transpose()?;
        Ok(Self {
            registry,
            lexicon,
            grams,
            runtime: None,
        })
    }

    pub(crate) fn incoming_masses(&self) -> Arc<si_runtime::Array<f64>> {
        if let Some(runtime) = &self.runtime {
            return Arc::clone(&runtime.incoming);
        }
        // Preserve the gram iteration order and the exact lexeme identities.
        let mut incoming = vec![0.0; self.lexicon.len()];
        if let Some(grams) = self.grams() {
            for ([_, next], count) in grams.bigrams() {
                incoming[next.0 as usize] += count as f64;
            }
        }
        Arc::new(incoming.into())
    }

    /// Build from the same immutable pair that will ship with the app.
    pub fn prepare_runtime(lexicon: &Path, grams: &Path, output: &Path) -> io::Result<()> {
        let resources = Self::open(lexicon, Some(grams))?;
        let mut writer = si_runtime::Writer::default();
        writer.array(&[word_ids::checksum(&word_ids::read(lexicon)?)]);
        resources.lexicon.write_runtime(&mut writer)?;
        resources
            .grams
            .as_ref()
            .unwrap()
            .write_runtime(&mut writer)?;
        crate::conversion::RuntimeLookup::write(&resources.lexicon, &mut writer);
        crate::segmentation::RuntimeSegments::write(&resources.lexicon, &mut writer);
        // Keep one slot per word for constant-time scoring without a private
        // expansion on open. Only lookups of unseen transitions need these pages.
        writer.cold_array(&resources.incoming_masses());
        drop(resources);
        writer.save(output, lexicon, grams)?;
        Self::read_runtime(si_runtime::Reader::check(output, lexicon, grams)?, lexicon).map(drop)
    }

    /// # Safety
    /// The runtime index must remain immutable until all resources have dropped.
    pub unsafe fn open_runtime(lexicon: &Path, grams: &Path, index: &Path) -> io::Result<Self> {
        unsafe { Self::load_runtime(lexicon, grams, index, false) }
    }

    /// # Safety
    /// Only use an immutable app bundle fully checked during packaging.
    pub unsafe fn open_bundled(lexicon: &Path, grams: &Path, index: &Path) -> io::Result<Self> {
        unsafe { Self::load_runtime(lexicon, grams, index, true) }
    }

    unsafe fn load_runtime(
        lexicon: &Path,
        grams: &Path,
        index: &Path,
        bundled: bool,
    ) -> io::Result<Self> {
        paragraph_snapshot::check_no_pending_ingest(lexicon)?;
        paragraph_snapshot::check_no_pending_ingest(grams)?;
        let reader = if bundled {
            unsafe { si_runtime::Reader::bundled(index, lexicon, grams)? }
        } else {
            unsafe { si_runtime::Reader::open(index, lexicon, grams)? }
        };
        Self::read_runtime(reader, lexicon)
    }

    fn read_runtime(mut reader: si_runtime::Reader, path: &Path) -> io::Result<Self> {
        let full = reader.full_validation();
        let data = word_ids::read(path)?;
        if *reader.array::<u64>()? != [word_ids::checksum(&data)] {
            return Err(word_ids::invalid());
        }
        let lexicon = Arc::new(Lexicon::read_runtime(&mut reader)?);
        let registry = Registry::load(&lexicon, &data, full)?;
        let grams = GramModel::read_runtime(&mut reader)?;
        let lookup = crate::conversion::RuntimeLookup::read(&mut reader, &lexicon)?;
        let segments = crate::segmentation::RuntimeSegments::read(&lexicon, &mut reader)?;
        let incoming = Arc::new(reader.cold_array::<f64>()?);
        if incoming.len() != lexicon.len()
            || (full && incoming.iter().any(|&mass| !mass.is_finite() || mass < 0.0))
        {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid incoming counts",
            ));
        }
        reader.finish()?;
        if full {
            grams.check_lexicon(&lexicon)?;
        }
        Ok(Self {
            registry,
            lexicon,
            grams: Some(grams),
            runtime: Some(Runtime {
                lookup,
                incoming,
                segments,
            }),
        })
    }

    /// Persistent Main identity for a physical ordinal, when a registry is installed.
    pub fn stable_word_id(&self, dense: WordId) -> Option<u32> {
        let registry = self.registry.as_ref()?;
        ((dense.0 as usize) < self.lexicon.len()).then(|| registry.stable(dense))
    }

    pub fn lexicon(&self) -> &Lexicon {
        &self.lexicon
    }

    pub fn grams(&self) -> Option<&GramModel> {
        self.grams.as_ref()
    }
}

/// A maintained text,reading,weight CSV or a directory of them, and its key space.
pub struct LexiconSource {
    pub index: IndexId,
    pub path: PathBuf,
}

#[derive(Debug, Eq, PartialEq)]
pub struct LexiconImport {
    pub rows: usize,
    pub words: usize,
}

#[derive(Debug, Default, Eq, PartialEq)]
pub struct LexiconMerge {
    pub rows: usize,
    pub added: usize,
    pub updated: usize,
    pub unchanged: usize,
}

#[derive(Debug, Eq, PartialEq)]
pub struct CorpusImport {
    pub sentences: usize,
    pub unknown_tokens: usize,
    pub grams: GramSizes,
}

#[derive(Debug, Default, Eq, PartialEq)]
pub struct ParagraphImport {
    pub paragraphs: usize,
    pub matched_words: usize,
    /// Preserved for reports recovered from older versions that added English words.
    pub added_english_words: usize,
    pub letter_placeholders: usize,
    pub number_placeholders: usize,
    pub unknown_characters: usize,
    pub ambiguous_words: usize,
    pub grams: GramSizes,
    pub review: Option<LexiconReview>,
    pub english_review: Option<LexiconReview>,
}

#[derive(Debug, Default, Eq, PartialEq)]
pub struct LexiconLearning {
    /// Number of words added by order. Learning currently uses only bigrams.
    pub added: [usize; 3],
    pub review: Option<LexiconReview>,
}

#[derive(Debug, Eq, PartialEq)]
pub struct LexiconReview {
    pub path: PathBuf,
    pub rows: usize,
}

/// Build a new dictionary at its own file path.
pub fn build_lexicon(output: &Path, sources: &[LexiconSource]) -> io::Result<LexiconImport> {
    require_sources(sources)?;
    with_destination(output, false, || {
        let mut lexicon = Lexicon::new();
        let rows = read_lexicon_sources(sources, &mut lexicon)?;
        lexicon.save(output)?;
        Ok(LexiconImport {
            rows,
            words: lexicon.len(),
        })
    })
}

/// Re-encode a snapshot using the current format. A distinct output must be new;
/// passing the same path twice atomically upgrades it under the normal writer lock.
/// No vocabulary, count, alias or word ID is changed.
pub fn repack_lexicon(source: &Path, output: &Path) -> io::Result<usize> {
    with_destination(output, source == output, || {
        let mut lexicon = Lexicon::open(source)?;
        lexicon.save(output)?;
        Ok(lexicon.len())
    })
}

/// Merge CSV totals into an existing dictionary without changing IDs or aliases.
/// Existing counts are retained unless `overwrite_weight` explicitly replaces them.
pub fn merge_lexicon(
    path: &Path,
    sources: &[LexiconSource],
    overwrite_weight: bool,
) -> io::Result<LexiconMerge> {
    require_sources(sources)?;
    with_destination(path, true, || {
        let mut lexicon = Lexicon::open(path)?;
        let mut incoming = Lexicon::new();
        let rows = read_lexicon_sources(sources, &mut incoming)?;
        let mut report = LexiconMerge {
            rows,
            ..LexiconMerge::default()
        };
        for word in incoming.words() {
            let reading = word.reading.expect("CSV entries have primary readings");
            if let Some(id) = lexicon.find_reading(reading.index, reading.key, word.text) {
                if overwrite_weight
                    && lexicon.word(id).expect("resolved word ID").count != word.count
                {
                    lexicon
                        .set_count(id, word.count)
                        .map_err(io::Error::other)?;
                    report.updated += 1;
                } else {
                    report.unchanged += 1;
                }
            } else {
                lexicon
                    .add_reading(reading.index, reading.key, word.text, word.count)
                    .map_err(io::Error::other)?;
                report.added += 1;
            }
        }
        if report.added > 0 || report.updated > 0 {
            word_ids::save(&mut lexicon, path)?;
        }
        Ok(report)
    })
}

/// Append one new primary word identity. An existing identity is never incremented.
pub fn add_lexicon_word(
    path: &Path,
    index: IndexId,
    reading: &[u8],
    text: &str,
    count: u64,
) -> io::Result<WordId> {
    if text.trim().is_empty()
        || text.chars().any(char::is_control)
        || reading.is_empty()
        || !std::str::from_utf8(reading)
            .is_ok_and(|key| !key.trim().is_empty() && !key.chars().any(char::is_control))
    {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "invalid word text or reading",
        ));
    }
    with_destination(path, true, || {
        let mut lexicon = Lexicon::open(path)?;
        if lexicon.find_reading(index, reading, text).is_some() {
            return Err(io::Error::new(
                io::ErrorKind::AlreadyExists,
                "word identity already exists in the lexicon",
            ));
        }
        let id = lexicon
            .add_reading(index, reading, text, count)
            .map_err(io::Error::other)?;
        word_ids::save(&mut lexicon, path)?;
        Ok(id)
    })
}

/// Set an existing primary word identity's absolute count, preserving IDs and aliases.
pub fn update_lexicon_count(
    path: &Path,
    index: IndexId,
    reading: &[u8],
    text: &str,
    count: u64,
) -> io::Result<()> {
    with_destination(path, true, || {
        let mut lexicon = Lexicon::open(path)?;
        let id = lexicon.find_reading(index, reading, text).ok_or_else(|| {
            io::Error::new(
                io::ErrorKind::InvalidInput,
                "word identity is absent from the lexicon",
            )
        })?;
        if lexicon.word(id).expect("resolved word ID").count != count {
            lexicon.set_count(id, count).map_err(io::Error::other)?;
            lexicon.save(path)?;
        }
        Ok(())
    })
}

/// Export all word IDs, counts and lookup keys to a new CSV file.
pub fn export_lexicon(source: &Path, output: &Path) -> io::Result<usize> {
    let lexicon = Lexicon::open(source)?;
    snapshot_csv::export(&lexicon, output, None)
}

/// Export one primary lookup index and its aliases in the snapshot CSV format.
pub fn export_lexicon_index(source: &Path, output: &Path, index: IndexId) -> io::Result<usize> {
    let lexicon = Lexicon::open(source)?;
    snapshot_csv::export(&lexicon, output, Some(index))
}

/// Restore a complete CSV snapshot at a new path without renumbering word IDs.
pub fn restore_lexicon(source: &Path, output: &Path) -> io::Result<LexiconImport> {
    with_destination(output, false, || {
        let (mut lexicon, report) = snapshot_csv::restore(source)?;
        lexicon.save(output)?;
        Ok(report)
    })
}

/// Learn Han words from adjacent tokens and export candidates with unresolved readings.
pub fn learn_lexicon(
    path: &Path,
    grams: &Path,
    config: &LearningConfig,
) -> io::Result<LexiconLearning> {
    with_destination(path, true, || {
        let mut lexicon = Lexicon::open(path)?;
        let model = BigramModel::open(grams)?;
        let characters;
        let surface_tokens = if model.uses_surface_tokens() {
            characters = source::han_lexicon(&lexicon)?;
            model.check_lexicon(&characters)?;
            Some(&characters)
        } else {
            model.check_lexicon(&lexicon)?;
            None
        };
        let mut review = review::ReviewCsv::new(path);
        let added = learn::add_words(&mut lexicon, &model, surface_tokens, config, &mut review)?;
        let review = review.finish()?;
        if added != 0 {
            word_ids::save(&mut lexicon, path)?;
        }
        Ok(LexiconLearning {
            added: [added, 0, 0],
            review,
        })
    })
}

/// Build a new gram model from pre-tokenized UTF-8 corpus files.
pub fn build_corpus(
    lexicon: &Path,
    output: &Path,
    sources: &[PathBuf],
) -> io::Result<CorpusImport> {
    count_corpus_with_progress(lexicon, output, sources, CorpusCountMode::Build, |_| {})
}

/// Add observations to an existing gram model.
pub fn add_corpus(lexicon: &Path, output: &Path, sources: &[PathBuf]) -> io::Result<CorpusImport> {
    count_corpus_with_progress(lexicon, output, sources, CorpusCountMode::Add, |_| {})
}

/// Atomically prune one order from an existing corpus snapshot using its paired lexicon.
pub fn prune_corpus(
    lexicon: &Path,
    grams: &Path,
    order: GramOrder,
    min_count: u64,
) -> io::Result<usize> {
    with_destination(grams, true, || {
        let lexicon = Lexicon::open(lexicon)?;
        let mut model = GramModel::open(grams)?;
        let tokens = if model.uses_surface_tokens() {
            source::han_lexicon(&lexicon)?
        } else {
            lexicon
        };
        let removed = model.prune(&tokens, order, min_count)?;
        if removed > 0 {
            model.save(grams)?;
        }
        Ok(removed)
    })
}

/// Segment raw paragraphs and create or update the paired lexicon and gram files.
pub fn ingest_corpus(
    lexicon: &Path,
    grams: &Path,
    sources: &[PathBuf],
) -> io::Result<ParagraphImport> {
    ingest_corpus_with_progress(lexicon, grams, sources, |_| {})
}

/// Import raw paragraphs with progress updates during reading and publication.
pub fn ingest_corpus_with_progress(
    lexicon: &Path,
    grams: &Path,
    sources: &[PathBuf],
    notify: impl FnMut(CorpusProgress),
) -> io::Result<ParagraphImport> {
    ingest_corpus_with_order(
        lexicon,
        grams,
        sources,
        SiConfig::default().base_max_order,
        notify,
    )
}

/// Import raw paragraphs with a maximum word-gram order for this batch.
pub fn ingest_corpus_with_order(
    lexicon: &Path,
    grams: &Path,
    sources: &[PathBuf],
    max_order: GramOrder,
    mut notify: impl FnMut(CorpusProgress),
) -> io::Result<ParagraphImport> {
    require_sources(sources)?;
    let paths = paragraph_snapshot::Paths::new(lexicon, grams)?;
    let _locks = paths.lock_destinations()?;
    paths.check_destinations()?;
    if let Some(report) = paths.recover(sources)? {
        return Ok(report);
    }
    let mut progress = ProgressReporter::new(sources.len(), &mut notify);
    paragraph::ingest(&paths, sources, max_order, &mut progress)
}

/// Delete the gram snapshot under the same locks used by paragraph imports.
/// Returns false when there is no gram snapshot at the requested path.
pub fn clear_corpus_grams(lexicon: &Path, grams: &Path) -> io::Result<bool> {
    paragraph_snapshot::Paths::new(lexicon, grams)?.clear_grams()
}

/// Build a new gram model from contiguous runs of known Han characters.
pub fn build_han_corpus(
    lexicon: &Path,
    output: &Path,
    sources: &[PathBuf],
) -> io::Result<CorpusImport> {
    count_corpus_with_progress(lexicon, output, sources, CorpusCountMode::BuildHan, |_| {})
}

/// Add Han-character observations to an existing character gram model.
pub fn add_han_corpus(
    lexicon: &Path,
    output: &Path,
    sources: &[PathBuf],
) -> io::Result<CorpusImport> {
    count_corpus_with_progress(lexicon, output, sources, CorpusCountMode::AddHan, |_| {})
}

fn read_lexicon_sources(sources: &[LexiconSource], lexicon: &mut Lexicon) -> io::Result<usize> {
    let mut rows = 0;
    for input in sources {
        rows += source::read_lexicon(input, lexicon)?;
    }
    Ok(rows)
}

pub enum CorpusCountMode {
    Build,
    Add,
    BuildHan,
    AddHan,
}

/// Count corpus grams and report progress without changing the final summary.
pub fn count_corpus_with_progress(
    lexicon: &Path,
    output: &Path,
    sources: &[PathBuf],
    mode: CorpusCountMode,
    notify: impl FnMut(CorpusProgress),
) -> io::Result<CorpusImport> {
    count_corpus_with_order(
        lexicon,
        output,
        sources,
        mode,
        SiConfig::default().base_max_order,
        notify,
    )
}

/// Count new corpus observations through the selected order and retain saved counts.
pub fn count_corpus_with_order(
    lexicon: &Path,
    output: &Path,
    sources: &[PathBuf],
    mode: CorpusCountMode,
    max_order: GramOrder,
    mut notify: impl FnMut(CorpusProgress),
) -> io::Result<CorpusImport> {
    require_sources(sources)?;
    let update = matches!(mode, CorpusCountMode::Add | CorpusCountMode::AddHan);
    let use_surfaces = matches!(mode, CorpusCountMode::BuildHan | CorpusCountMode::AddHan);
    let mut progress = ProgressReporter::new(sources.len(), &mut notify);
    with_destination(output, update, || {
        let lexicon = Lexicon::open(lexicon)?;
        let characters;
        let (tokens, lookup) = if use_surfaces {
            characters = source::han_lexicon(&lexicon)?;
            (&characters, source::CorpusLookup::han(&characters))
        } else {
            (&lexicon, source::CorpusLookup::Words(&lexicon))
        };
        let mut builder = if update {
            let model = GramModel::open(output)?;
            if model.uses_surface_tokens() != use_surfaces {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "gram tokenization differs; rebuild the model with the requested corpus mode",
                ));
            }
            model.check_lexicon(tokens)?;
            model.into_builder()
        } else {
            GramBuilder::new()
        };
        builder.set_max_order(max_order);
        let mut counts = progress::ProgressCounts::default();
        for input in sources {
            source::read_corpus(input, &lookup, &mut builder, &mut counts, &mut progress)?;
        }
        progress.phase(CorpusProgress::BuildingGrams);
        let mut model = builder.finish().map_err(io::Error::other)?;
        if use_surfaces {
            model.bind_surface_lexicon(tokens)?;
        } else {
            model.bind_lexicon(tokens)?;
        }
        progress.phase(CorpusProgress::Saving);
        model.save(output)?;
        Ok(CorpusImport {
            sentences: counts.records,
            unknown_tokens: counts.unknown_tokens,
            grams: model.sizes(),
        })
    })
}

fn open_compatible_grams(path: &Path, lexicon: &Lexicon) -> io::Result<GramModel> {
    let model = GramModel::open(path)?;
    if model.uses_surface_tokens() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "surface character grams are for vocabulary discovery; load a word gram model",
        ));
    }
    model.check_lexicon(lexicon)?;
    Ok(model)
}

fn require_sources<T>(sources: &[T]) -> io::Result<()> {
    if sources.is_empty() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "at least one source file is required",
        ));
    }
    Ok(())
}

fn with_destination<T>(
    path: &Path,
    update: bool,
    import: impl FnOnce() -> io::Result<T>,
) -> io::Result<T> {
    let _lock = lock_destination(path, !update)?;
    paragraph_snapshot::check_no_pending_ingest(path)?;
    check_destination(path, update)?;
    if update && path.extension().is_some_and(|s| s == "silex") {
        word_ids::recover(path)?;
    }
    import()
}

fn lock_destination(path: &Path, create_parents: bool) -> io::Result<fs::File> {
    let mut lock_name =
        OsString::from(path.file_name().ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidInput, "missing output filename")
        })?);
    lock_name.push(".lock");
    if create_parents && let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let mut options = OpenOptions::new();
    options.write(true).create(true).truncate(false);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    // Hold a stable sidecar lock through read, import and atomic replacement.
    let lock = options.open(path.with_file_name(lock_name))?;
    lock.lock()?;
    Ok(lock)
}

fn check_destination(path: &Path, update: bool) -> io::Result<()> {
    match fs::symlink_metadata(path) {
        Ok(metadata) if update && metadata.is_file() => Ok(()),
        Ok(_) if update => Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "update requires a regular snapshot file",
        )),
        Ok(_) => Err(io::Error::new(
            io::ErrorKind::AlreadyExists,
            "destination already exists; choose a new output path",
        )),
        Err(error) if !update && error.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}
