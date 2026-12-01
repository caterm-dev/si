//! Remove non-Chinese app vocabulary and remap only intact gram rows.
use super::super::ingest::is_chinese;
use super::*;

pub(super) fn retain_chinese(model: &mut snapshot::State) -> io::Result<bool> {
    if model.lexicon.words().all(is_chinese) {
        return Ok(false);
    }
    model.grams.check_lexicon(&model.lexicon)?;
    let mapping = model.lexicon.retain(is_chinese).map_err(io::Error::other)?;
    let surface = model.grams.uses_surface_tokens();
    let mut builder = GramBuilder::new();
    macro_rules! keep {
        ($rows:expr) => {
            for (ids, count) in $rows {
                let remapped: Option<Vec<_>> =
                    ids.iter().map(|id| mapping[id.0 as usize]).collect();
                if let Some(ids) = remapped {
                    builder.add(&ids, count).map_err(io::Error::other)?;
                }
            }
        };
    }
    keep!(model.grams.bigrams());
    keep!(model.grams.trigrams());
    keep!(model.grams.fourgrams());
    keep!(model.grams.fivegrams());
    model.grams = builder.finish().map_err(io::Error::other)?;
    if surface {
        model.grams.bind_surface_lexicon(&model.lexicon)?;
    } else {
        model.grams.bind_lexicon(&model.lexicon)?;
    }
    Ok(true)
}
