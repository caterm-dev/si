mod conversion;
mod gram;
mod lexicon;
mod model_reuse;
mod support;

use std::env;
use std::num::NonZeroU32;
use std::process::ExitCode;

const USAGE: &str = "Usage: si-benchmark lexicon [words] [queries]\n       si-benchmark gram [grams-per-order] [queries]\n       si-benchmark conversion <base.silex> <base.sigram> [iterations] [model-directory|off] [context|fragment|none] [conservative|higher|off]\n       si-benchmark model-reuse <base.silex> <base.sigram> <model-directory>";

fn main() -> ExitCode {
    let mut args = env::args().skip(1);
    let benchmark = match args.next().as_deref() {
        Some("-h" | "--help") | None => {
            println!("{USAGE}");
            return ExitCode::SUCCESS;
        }
        Some("lexicon") => lexicon::run,
        Some("gram") => gram::run,
        Some("conversion") => return report(conversion::run(args.collect())),
        Some("model-reuse") => return report(model_reuse::run(args.collect())),
        _ => return usage_error(),
    };
    let rows = args
        .next()
        .as_deref()
        .unwrap_or("1000000")
        .parse::<NonZeroU32>();
    let queries = args
        .next()
        .as_deref()
        .unwrap_or("100000")
        .parse::<NonZeroU32>();
    let (Ok(rows), Ok(queries), None) = (rows, queries, args.next()) else {
        return usage_error();
    };

    report(benchmark(rows.get(), queries.get()))
}

fn report(result: Result<(), impl std::fmt::Display>) -> ExitCode {
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Benchmark failed: {error}");
            ExitCode::FAILURE
        }
    }
}

fn usage_error() -> ExitCode {
    eprintln!("{USAGE}");
    ExitCode::from(2)
}
