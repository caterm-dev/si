use super::*;
use crate::conversion::input::Input;
use crate::conversion::lookup::Lookup;
use si_gram::GramBuilder;
use si_lexicon::IndexId;

#[test]
fn corrected_bounds_cover_exact_scores_with_base_user_and_app_histories() {
    let mut lexicon = Lexicon::new();
    let ids: Vec<_> = (0..8)
        .map(|i| {
            lexicon
                .add_reading(IndexId(0), b"ba", &format!("合成{i}"), 1 + 10_u64.pow(i))
                .unwrap()
        })
        .collect();
    let mut base = GramBuilder::new();
    let mut user = GramBuilder::new();
    let mut app = GramBuilder::new();
    for (i, &next) in ids.iter().enumerate() {
        let count = 1 + 13_u64.pow(i as u32);
        base.add(&[ids[0], next], count).unwrap();
        base.add(&[ids[0], ids[1], next], count + 5).unwrap();
        user.add(&[ids[0], ids[1], ids[2], ids[3], next], count + 17)
            .unwrap();
        app.add(&[ids[0], ids[1], ids[2], ids[3], next], count + 31)
            .unwrap();
    }
    let base = base.finish().unwrap();
    let user = user.finish().unwrap();
    let app = app.finish().unwrap();
    let total_count = lexicon.words().map(|word| word.count as f64).sum();
    for strengthened in [false, true] {
        let mut config = EngineConfig::default();
        if strengthened {
            config.statistical_scoring.base_word_gram_reward_cap_bits = 32.0;
            config
                .statistical_scoring
                .word_gram_interpolation_weight_limit = 0.8;
            config.statistical_scoring.app_word_gram_weight_limit = 0.8;
        }
        let corpus = |grams, history_limit| Corpus {
            lexicon: &lexicon,
            grams: Some(grams),
            history_limit,
            total_count,
        };
        let model = Scoring {
            config,
            base: corpus(&base, 3),
            user: Some(corpus(&user, 4)),
            app: Some(corpus(&app, 4)),
            base_incoming: Arc::new(vec![0.0; lexicon.len()].into()),
            start_token: None,
            base_contexts: Arc::new(Mutex::new(None)),
            user_contexts: Arc::new(Mutex::new(None)),
            app_contexts: Mutex::new(None),
        };
        let lookup = Lookup::new(&lexicon, Some(&lexicon), Some(&lexicon), config);
        let input = Input::new("ba");
        let mut words = Vec::new();
        lookup.visit(Language::Chinese, &input, 0, input.len(), |edge| {
            words.push(edge.word)
        });
        let mut histories = vec![History::default()];
        let mut history = History::default();
        for &id in &ids[..5] {
            history = model.extend_history(
                history,
                Language::Chinese,
                WordIds {
                    base: Some(id),
                    user: Some(id),
                    app: Some(id),
                },
            );
            histories.push(history);
        }
        let mut scoring = model.session(Arc::default());
        let bounds = scoring.completion_bounds(histories.iter().copied());
        for history in histories {
            for word in &words {
                for missing in [0, 1, 8] {
                    let word = WordScore::new(*word);
                    let upper = scoring.completion_upper_bits(&bounds, &word, missing);
                    for corrected in [false, true] {
                        let (_, actual) = scoring.step(history, &word, missing, 2, corrected);
                        assert!(actual.base <= upper && actual.personalized <= upper);
                        for prefix in [-1_000_000.0, -1_000.0, -1.0, -0.0] {
                            for context in [-12.0, -2.0, 0.0, 8.0] {
                                let optimistic = ((prefix + (upper - 8.0).next_up()).next_up()
                                    + context)
                                    .next_up();
                                let actual = (prefix + (actual.personalized - 8.0)) + context;
                                assert!(actual <= optimistic);
                            }
                        }
                    }
                }
            }
        }
    }
}
