//! Offline deletion of one primary identity and its dependent word grams.
use std::io;
use std::path::Path;

use si_gram::GramBuilder;
use si_lexicon::{IndexId, Lexicon, WordId};

use super::{check_destination, open_compatible_grams, paragraph_snapshot, with_destination};

/// Delete one exact primary identity, including its aliases. Surviving words keep
/// their relative order and counts, but IDs are remapped. When a paired word-gram
/// file is supplied, remove rows containing the word and remap all other rows.
/// Passing None is only appropriate for a standalone lexicon with no paired grams.
/// Returns the number of removed gram rows. Retry an interrupted paired edit with
/// the same paths and identity to finish publication without repeating deletion.
pub fn delete_lexicon_word(
    path: &Path,
    grams: Option<&Path>,
    index: IndexId,
    reading: &[u8],
    text: &str,
) -> io::Result<usize> {
    let Some(grams) = grams else {
        return with_destination(path, true, || {
            let mut lexicon = Lexicon::open(path)?;
            remove_word(&mut lexicon, index, reading, text)?;
            super::word_ids::save(&mut lexicon, path)?;
            Ok(0)
        });
    };
    let paths = paragraph_snapshot::Paths::new(path, grams)?;
    let _locks = paths.lock_destinations()?;
    let mut request = index.0.to_le_bytes().to_vec();
    request.extend_from_slice(&(reading.len() as u64).to_le_bytes());
    request.extend_from_slice(reading);
    request.extend_from_slice(text.as_bytes());
    if let Some(removed) = paths.recover_deletion(&request)? {
        return Ok(removed);
    }
    check_destination(&paths.lexicon, true)?;
    check_destination(&paths.grams, true)?;
    let mut lexicon = Lexicon::open(&paths.lexicon)?;
    let model = open_compatible_grams(&paths.grams, &lexicon)?;
    let mapping = remove_word(&mut lexicon, index, reading, text)?;
    let mut builder = GramBuilder::new();
    let mut removed = 0;
    macro_rules! keep {
        ($rows:expr) => {
            for (ids, count) in $rows {
                let next: Option<Vec<_>> = ids.iter().map(|id| mapping[id.0 as usize]).collect();
                if let Some(next) = next {
                    builder.add(&next, count).map_err(io::Error::other)?;
                } else {
                    removed += 1;
                }
            }
        };
    }
    keep!(model.bigrams());
    keep!(model.trigrams());
    keep!(model.fourgrams());
    keep!(model.fivegrams());
    let mut model = builder.finish().map_err(io::Error::other)?;
    model.bind_lexicon(&lexicon)?;
    paths.save_deletion(&mut lexicon, &model, &request, removed)
}

fn remove_word(
    lexicon: &mut Lexicon,
    index: IndexId,
    reading: &[u8],
    text: &str,
) -> io::Result<Vec<Option<WordId>>> {
    let id = lexicon.find_reading(index, reading, text).ok_or_else(|| {
        io::Error::new(
            io::ErrorKind::InvalidInput,
            "word identity is absent from the lexicon",
        )
    })?;
    lexicon
        .retain(|word| word.id != id)
        .map_err(io::Error::other)
}
