//! Synthetic edit traces with full candidate/evidence parity before timing.

use std::collections::BTreeMap;
use std::hint::black_box;
use std::io;
use std::path::Path;
use std::sync::Arc;
use std::time::Instant;

use si_engine::resources::EngineResources;
use si_engine::{
    CandidateEngine, ConversionCache, ConversionOptions, ConversionPreferences, ConversionWork,
    CorrectionSensitivity, EnabledLanguages, PrecedingTextCache, SmallReranker,
};

const CONTEXT: &str = "正在讨论输入法的性能问题。";

pub(super) fn run(args: Vec<String>) -> io::Result<()> {
    if !(2..=6).contains(&args.len()) {
        return Err(io::Error::other(
            "expected lexicon, grams, optional iterations, model directory/off, context/fragment/none and correction mode",
        ));
    }
    let iterations = args
        .get(2)
        .map_or(Ok(30), |v| v.parse::<usize>())
        .ok()
        .filter(|v| (1..=1000).contains(v))
        .ok_or_else(|| io::Error::other("iterations must be 1..1000"))?;
    let start = Instant::now();
    let resources = EngineResources::open(Path::new(&args[0]), Some(Path::new(&args[1])))?;
    let engine = CandidateEngine::new(&resources, None).with_pinyin_correction(true);
    engine.prepare_pinyin_correction();
    eprintln!(
        "engine_open_ms={:.3}",
        start.elapsed().as_secs_f64() * 1000.0
    );
    let model = args
        .get(3)
        .filter(|path| path.as_str() != "off")
        .map(|path| SmallReranker::open(Path::new(path)))
        .transpose()?;
    // A trailing boundary exercises the sentence-start cache. Keep a
    // separate trace for conditional model scoring during ongoing typing.
    let preceding = match args.get(4).map(String::as_str).unwrap_or("context") {
        "context" => Some(CONTEXT),
        "fragment" => Some(CONTEXT.trim_end_matches('。')),
        "none" => None,
        _ => {
            return Err(io::Error::other(
                "context must be context, fragment or none",
            ));
        }
    };
    let correction = match args.get(5).map(String::as_str).unwrap_or("conservative") {
        "off" => None,
        "conservative" => Some(CorrectionSensitivity::Conservative),
        "higher" => Some(CorrectionSensitivity::HigherRecall),
        _ => {
            return Err(io::Error::other(
                "correction must be off, conservative or higher",
            ));
        }
    };
    let options = ConversionOptions {
        correction,
        reranker: model.as_ref(),
    };
    let mut traces = Vec::new();
    for source in [
        "nihaopengyou",
        "nihaopengyuo",
        "womenxuexizhongwne",
        "woxiangyaodeploy",
        "womenxuexizhongwen",
        "wobuzhdaonishibushiyigex",
        "woaiSwiftshurufa",
        "lu:se",
        "lu\u{0308}se",
        "xi'an",
    ] {
        let mut edits = Vec::new();
        let mut input = String::new();
        for ch in source.chars() {
            input.push(ch);
            edits.push(input.clone());
        }
        while !input.is_empty() {
            input.pop();
            edits.push(input.clone());
        }
        traces.push((source, edits));
    }
    traces.push((
        "middle edits",
        [
            "nihaopengyou",
            "nihaopengyuo",
            "nihaopengyou",
            "nihao'pengyou",
            "nihaopengyou",
        ]
        .map(str::to_owned)
        .to_vec(),
    ));
    println!(
        "mode,trace,kind,samples,p50_ms,p95_ms,p99_ms,max_ms,reused_frontiers,max_cache_bytes,lexical_rows,opening_columns,checksum"
    );
    let selected = std::env::var("SI_BENCHMARK_TRACE").ok();
    for (name, edits) in traces {
        if selected.as_ref().is_some_and(|selected| selected != name) {
            continue;
        }
        let append_count = if name == "middle edits" {
            0
        } else {
            name.chars().count()
        };
        let context = PrecedingTextCache::default();
        let expected: Vec<_> = edits
            .iter()
            .map(|input| {
                engine.convert_with_cached_context(
                    input,
                    EnabledLanguages::default(),
                    false,
                    &[],
                    ConversionPreferences::default(),
                    preceding,
                    options,
                    Some(&context),
                )
            })
            .collect();
        let cache = Arc::new(ConversionCache::default());
        for (input, expected) in edits.iter().zip(&expected) {
            let work = ConversionWork::new(Arc::clone(&cache));
            let actual = engine.convert_with_work(
                input,
                EnabledLanguages::default(),
                false,
                &[],
                ConversionPreferences::default(),
                preceding,
                options,
                Some(&context),
                Some(&work),
            );
            if actual != *expected {
                return Err(io::Error::other(format!(
                    "incremental candidate/evidence parity failed for synthetic trace {name}: {input}"
                )));
            }
        }
        for incremental in [false, true] {
            let mut totals = Vec::new();
            let mut steps = Vec::new();
            let mut categories = BTreeMap::<String, Vec<f64>>::new();
            let mut reused = 0;
            let mut retained = 0;
            let mut lexical = 0;
            let mut opening = 0;
            let mut checksum = 0;
            for iteration in 0..iterations + 2 {
                let cache = Arc::new(ConversionCache::default());
                let total = Instant::now();
                let mut phase_totals = [0.0; 2];
                for (index, input) in edits.iter().enumerate() {
                    let work = incremental.then(|| ConversionWork::new(Arc::clone(&cache)));
                    let start = Instant::now();
                    let rows = engine.convert_with_work(
                        black_box(input),
                        EnabledLanguages::default(),
                        false,
                        &[],
                        ConversionPreferences::default(),
                        preceding,
                        options,
                        Some(&context),
                        work.as_ref(),
                    );
                    let elapsed = start.elapsed().as_secs_f64() * 1000.0;
                    if iteration >= 2 {
                        steps.push(elapsed);
                        let phase = if append_count == 0 {
                            "middle"
                        } else if index < append_count {
                            "append"
                        } else {
                            "delete"
                        };
                        categories
                            .entry(phase.to_owned())
                            .or_default()
                            .push(elapsed);
                        categories
                            .entry(format!("step-{index:02}"))
                            .or_default()
                            .push(elapsed);
                    }
                    phase_totals[usize::from(index >= append_count)] += elapsed;
                    checksum += black_box(rows.len());
                    let (positions, bytes) = cache.statistics();
                    reused += positions;
                    let (lexical_rows, opening_columns) = cache.preparation_statistics();
                    lexical += lexical_rows;
                    opening += opening_columns;
                    retained = retained.max(bytes);
                }
                if iteration >= 2 {
                    totals.push(total.elapsed().as_secs_f64() * 1000.0);
                    if append_count > 0 {
                        categories
                            .entry("append-trace".to_owned())
                            .or_default()
                            .push(phase_totals[0]);
                        categories
                            .entry("delete-trace".to_owned())
                            .or_default()
                            .push(phase_totals[1]);
                    }
                }
            }
            categories.insert("trace".to_owned(), totals);
            categories.insert("edit".to_owned(), steps);
            for (kind, mut times) in categories {
                times.sort_by(f64::total_cmp);
                let q = |p: f64| times[((times.len() - 1) as f64 * p) as usize];
                println!(
                    "{},{name},{kind},{},{:.4},{:.4},{:.4},{:.4},{reused},{retained},{lexical},{opening},{checksum}",
                    if incremental { "incremental" } else { "fresh" },
                    times.len(),
                    q(0.5),
                    q(0.95),
                    q(0.99),
                    times[times.len() - 1]
                );
            }
        }
    }
    Ok(())
}
