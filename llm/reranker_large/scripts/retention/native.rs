use si_neural::Reranker;
use std::io::{self, BufRead};
use std::path::Path;

fn main() {
    let args: Vec<_> = std::env::args().collect();
    let model = Reranker::open(Path::new(&args[1])).expect("model resources");
    let context_limit = args[2].parse::<usize>().expect("context limit");
    let candidate_limit = args[3].parse::<usize>().expect("candidate limit");
    for line in io::stdin().lock().lines() {
        let line = line.expect("score request");
        let mut fields = line.split('\t');
        let context = si_engine::model_context_fragment(fields.next().unwrap());
        let candidates: Vec<_> = fields.collect();
        match model
            .bounded_sequence_scores(context, &candidates, context_limit, candidate_limit)
            .expect("native scoring")
        {
            None => println!("abstained"),
            Some(result) => println!(
                "{}",
                result
                    .scores
                    .iter()
                    .map(|score| format!("{:.17}", score * std::f64::consts::LOG2_E))
                    .collect::<Vec<_>>()
                    .join("\t")
            ),
        }
    }
}
