//! Check whether conditional sequence scores can be reused across changing
//! candidate pools without changing any score bits. This is an experiment,
//! not an application cache or a model-quality evaluation.

use std::collections::HashMap;
use std::io;
use std::path::Path;
use std::time::Instant;

use si_engine::resources::{EngineResources, RerankerConfig};
use si_engine::{
    CandidateEngine, ConversionOptions, ConversionPreferences, CorrectionSensitivity,
    EnabledLanguages, PrecedingTextCache, SmallReranker,
};
use si_neural::Reranker;

// Fixed experimental bounds, matching the current bundled 16/16 configuration.
// They are explicit so a future default change cannot silently change this run.
const CONTEXT_TOKENS: usize = 16;
const CANDIDATE_TOKENS: usize = 16;

pub(super) fn run(args: Vec<String>) -> io::Result<()> {
    let [lexicon, grams, model] = args.as_slice() else {
        return Err(io::Error::other(
            "expected lexicon, grams and model directory",
        ));
    };
    let resources = EngineResources::open(Path::new(lexicon), Some(Path::new(grams)))?;
    let engine = CandidateEngine::new(&resources, None).with_pinyin_correction(true);
    let model = Reranker::open(Path::new(model))?;
    let config = RerankerConfig::default();
    let context_cache = PrecedingTextCache::default();
    let context = "正在讨论输入法的性能问题。";
    let mut cache: HashMap<String, f64> = HashMap::new();
    println!(
        "trace,input,candidates,reusable_scores,bit_mismatches,max_abs_error,full_ms,missing_only_ms"
    );
    let mut total_reused = 0;
    let mut total_mismatches = 0;
    for source in [
        "nihaopengyou",
        "woxiangyaodeploy",
        "womenxuexizhongwen",
        "woaiSwiftshurufa",
    ] {
        // A new composition starts with an empty experimental cache.
        cache.clear();
        for end in 1..=source.len() {
            let input = &source[..end];
            let rows = engine.convert_with_cached_context(
                input,
                EnabledLanguages::default(),
                false,
                &[],
                ConversionPreferences::default(),
                Some(context),
                ConversionOptions {
                    correction: Some(CorrectionSensitivity::Conservative),
                    reranker: None,
                },
                Some(&context_cache),
            );
            let mut texts = Vec::new();
            for index in SmallReranker::pool_indices(&rows, input.len(), config) {
                let text = rows[index].text.as_str();
                if !texts.contains(&text) {
                    texts.push(text);
                }
            }
            if texts.len() < 2 {
                continue;
            }
            let start = Instant::now();
            let Some(full) =
                model.bounded_sequence_scores(context, &texts, CONTEXT_TOKENS, CANDIDATE_TOKENS)?
            else {
                continue;
            };
            let full_ms = start.elapsed().as_secs_f64() * 1000.0;
            let missing: Vec<_> = texts
                .iter()
                .copied()
                .filter(|text| !cache.contains_key(*text))
                .collect();
            let start = Instant::now();
            if !missing.is_empty() {
                let subset = model
                    .bounded_sequence_scores(context, &missing, CONTEXT_TOKENS, CANDIDATE_TOKENS)?
                    .ok_or_else(|| io::Error::other("subset scoring unexpectedly abstained"))?;
                if subset.context_tokens_used != full.context_tokens_used {
                    return Err(io::Error::other(
                        "candidate pool changed the effective model context",
                    ));
                }
                for (text, score) in missing.iter().zip(subset.scores) {
                    cache.insert((*text).to_owned(), score);
                }
            }
            let missing_ms = start.elapsed().as_secs_f64() * 1000.0;
            let mut mismatches = 0;
            let mut error = 0.0_f64;
            for (text, score) in texts.iter().zip(&full.scores) {
                let cached = cache[*text];
                mismatches += usize::from(cached.to_bits() != score.to_bits());
                error = error.max((cached - score).abs());
            }
            let reused = texts.len() - missing.len();
            total_reused += reused;
            total_mismatches += mismatches;
            println!(
                "{source},{input},{},{reused},{mismatches},{error:.12},{full_ms:.4},{missing_ms:.4}",
                texts.len()
            );
        }
    }
    eprintln!("reused_scores={total_reused} changed_score_bits={total_mismatches}");
    if total_mismatches > 0 {
        return Err(io::Error::other(
            "candidate pool changed sequence score bits",
        ));
    }
    Ok(())
}
