use super::*;
use si_gram::GramBuilder;
use si_lexicon::Lexicon;
use std::path::PathBuf;
use std::sync::atomic::{AtomicUsize, Ordering};

struct Fixture {
    path: PathBuf,
    resources: EngineResources,
}
impl Fixture {
    fn new(mut lexicon: Lexicon, grams: Option<GramBuilder>) -> Self {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let path = std::env::temp_dir().join(format!(
            "si-app-index-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&path).unwrap();
        lexicon.save(path.join("words.silex")).unwrap();
        let gram_path = grams.map(|builder| {
            let mut model = builder.finish().unwrap();
            model.bind_lexicon(&lexicon).unwrap();
            let file = path.join("words.sigram");
            model.save(&file).unwrap();
            file
        });
        Self {
            resources: EngineResources::open(&path.join("words.silex"), gram_path.as_deref())
                .unwrap(),
            path,
        }
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.path);
    }
}

fn add(lexicon: &mut Lexicon, language: u32, reading: &str, text: &str, count: u64) -> WordId {
    lexicon
        .add_reading(IndexId(language), reading.as_bytes(), text, count)
        .unwrap()
}

fn equivalent(actual: Vec<Candidate>, expected: Vec<Candidate>, source: &str) {
    assert_eq!(actual.len(), expected.len(), "{source}");
    for (mut actual, mut expected) in actual.into_iter().zip(expected) {
        assert_eq!(actual.text, expected.text, "{source}");
        assert_eq!(actual.score_bits.is_some(), expected.score_bits.is_some());
        if let (Some(left), Some(right)) = (actual.score_bits, expected.score_bits) {
            assert!((left - right).abs() < 1e-9, "{source}");
        }
        assert!(
            (actual.context_adjustment - expected.context_adjustment).abs() < 1e-9,
            "{source}"
        );
        actual.score_bits = None;
        expected.score_bits = None;
        actual.context_adjustment = 0.0;
        expected.context_adjustment = 0.0;
        assert_eq!(actual, expected, "{source}");
    }
}

#[test]
fn shared_app_indexes_preserve_eager_search_limits_aliases_and_context() {
    let mut base = Lexicon::new();
    let kan = add(&mut base, 0, "kan", "看", 10);
    let mut variants = Vec::new();
    for i in 0..180 {
        let text = char::from_u32(0x4e00 + i).unwrap().to_string();
        variants.push((
            text.clone(),
            add(&mut base, 0, "shu", &text, 180 - i as u64),
        ));
    }
    add(&mut base, 0, "xi'an", "西安", 20);
    add(&mut base, 0, "xian", "先", 10);
    let english = add(&mut base, 1, "foozxq", "FooZxq", 10);
    base.add_key(IndexId(1), b"aliaszxq", english).unwrap();
    add(&mut base, 1, "cafe", "Café", 10);
    let mut base_grams = GramBuilder::new();
    base_grams.add(&[kan, variants[0].1], 100).unwrap();
    let base = Fixture::new(base, Some(base_grams));
    let mut user = Lexicon::new();
    add(&mut user, 1, "globalzxq", "GlobalZxq", 20);
    add(&mut user, 0, "shu", &variants[1].0, 50);
    let user = Fixture::new(user, None);
    let mut app = Lexicon::new();
    let app_kan = add(&mut app, 0, "kan", "看", 10);
    let preferred = add(&mut app, 0, "shu", &variants[179].0, 1_000_000);
    add(&mut app, 0, "nv'hai", "女孩", 20);
    add(&mut app, 0, "xian", "先", 40);
    add(&mut app, 1, "foozxq", "FooZxq", 100);
    add(&mut app, 1, "cafe", "Cafe\u{301}", 30);
    add(&mut app, 1, "appzxq", "AppZxq", 20);
    let mut grams = GramBuilder::new();
    grams.add(&[app_kan, preferred], 100).unwrap();
    let app = Fixture::new(app, Some(grams));
    let config = EngineConfig::default();
    let resident = CandidateEngine::new(&base.resources, Some(&user.resources));
    resident.prepare_pinyin_correction();
    let actual = resident
        .app_snapshot(&app.resources)
        .with_pinyin_correction(true);
    let expected = CandidateEngine::indexed(
        &base.resources,
        Some(&user.resources),
        Some(&app.resources),
        config,
    )
    .with_pinyin_correction(true);
    let cache = PrecedingTextCache::default();
    for source in [
        "shu",
        "suh",
        "kansuh",
        "suhappzxq",
        "suhglobalzxq",
        "nvhai",
        "nu:hai'appzxq",
        "xi'an",
        "xian",
        "xaian",
        "aliaszxq",
        "cafe",
        "cafeappzxq",
        "appz",
        "UnknownZxq",
        "",
    ] {
        for preceding in [None, Some(""), Some("看"), Some("FooZxq ")] {
            for preview in [false, true] {
                for languages in [
                    EnabledLanguages::default(),
                    EnabledLanguages {
                        chinese: true,
                        english: false,
                    },
                    EnabledLanguages {
                        chinese: false,
                        english: true,
                    },
                    EnabledLanguages {
                        chinese: false,
                        english: false,
                    },
                ] {
                    let options = ConversionOptions {
                        correction: Some(CorrectionSensitivity::Conservative),
                        reranker: None,
                    };
                    equivalent(
                        actual.convert_with_cached_context(
                            source,
                            languages,
                            preview,
                            &[],
                            ConversionPreferences::default(),
                            preceding,
                            options,
                            Some(&cache),
                        ),
                        expected.convert_with_options(
                            source,
                            languages,
                            preview,
                            &[],
                            ConversionPreferences::default(),
                            preceding,
                            options,
                        ),
                        source,
                    );
                }
            }
        }
    }
    let corrected = actual.candidates("kansuh", EnabledLanguages::default());
    assert!(
        corrected
            .iter()
            .any(|row| row.text == format!("看{}", variants[179].0) && row.is_corrected()),
        "{:?}",
        corrected.iter().take(5).collect::<Vec<_>>()
    );
}

#[test]
fn app_snapshots_survive_resident_drop_and_do_not_retain_another_apps_words() {
    let mut base = Lexicon::new();
    for text in ["hello", "star", "swift"] {
        add(&mut base, 1, text, text, 10);
    }
    let base = Fixture::new(base, None);
    let make_app = |name: &str, prefer_star: bool| {
        let mut words = Lexicon::new();
        let hello = add(&mut words, 1, "hello", "hello", 10);
        let star = add(&mut words, 1, "star", "star", 10);
        let swift = add(&mut words, 1, "swift", "swift", 10);
        add(&mut words, 1, &name.to_ascii_lowercase(), name, 10);
        let mut grams = GramBuilder::new();
        grams
            .add(&[hello, if prefer_star { star } else { swift }], 100)
            .unwrap();
        Fixture::new(words, Some(grams))
    };
    let one = make_app("ZxqOne", true);
    let two = make_app("ZxqTwo", false);
    let (first, second, again) = {
        let resident = CandidateEngine::new(&base.resources, None);
        let first = resident.app_snapshot(&one.resources);
        let second = first.app_snapshot(&two.resources);
        let again = second.app_snapshot(&one.resources);
        (first, second, again)
    };
    for source in ["zxqone", "zxqtwo", "hellozxqone", "hellozxqtwo"] {
        assert_eq!(
            first.candidates(source, EnabledLanguages::default()),
            again.candidates(source, EnabledLanguages::default())
        );
    }
    assert!(
        !second
            .candidates("zxqone", EnabledLanguages::default())
            .iter()
            .any(|row| row.text == "ZxqOne")
    );
    let cache = PrecedingTextCache::default();
    for (engine, preferred) in [
        (&first, "star"),
        (&second, "swift"),
        (&again, "star"),
        (&second, "swift"),
    ] {
        for source in ["star", "swift"] {
            let rows = engine.convert_with_cached_context(
                source,
                EnabledLanguages::default(),
                false,
                &[],
                ConversionPreferences::default(),
                Some("hello "),
                ConversionOptions::default(),
                Some(&cache),
            );
            let row = rows
                .iter()
                .find(|row| row.text == source && row.language == CandidateLanguage::English)
                .unwrap();
            if source == preferred {
                assert!(row.context_adjustment > 0.0);
            } else {
                assert_eq!(row.context_adjustment, 0.0);
            }
        }
    }
    std::thread::scope(|scope| {
        for engine in [&first, &second, &again] {
            scope.spawn(move || {
                let expected = engine.candidates("hellozxqone", EnabledLanguages::default());
                for _ in 0..10 {
                    assert_eq!(
                        engine.candidates("hellozxqone", EnabledLanguages::default()),
                        expected
                    );
                }
            });
        }
    });
}

#[test]
fn app_abbreviation_limits_do_not_promote_shared_words_by_app_raw_counts() {
    let mut base = Lexicon::new();
    let mut shared = Vec::new();
    for i in 0..64 {
        let text = format!("书{}", char::from_u32(0x4e00 + i).unwrap());
        add(&mut base, 0, "shu'hao", &text, if i < 32 { 30 } else { 1 });
        if i >= 32 {
            shared.push(text);
        }
    }
    let base = Fixture::new(base, None);
    let mut app = Lexicon::new();
    for text in shared {
        add(&mut app, 0, "shu'hao", &text, 1000);
    }
    add(&mut app, 0, "shu'hao", "书好新", 50);
    let app = Fixture::new(app, None);
    let resident = CandidateEngine::new(&base.resources, None);
    let actual = resident.app_snapshot(&app.resources);
    let expected = CandidateEngine::indexed(
        &base.resources,
        None,
        Some(&app.resources),
        EngineConfig::default(),
    );
    for source in ["sh", "shuh", "shuhao", "shuhaox"] {
        equivalent(
            actual.candidates(source, EnabledLanguages::default()),
            expected.candidates(source, EnabledLanguages::default()),
            source,
        );
    }
    assert!(
        actual
            .candidates("sh", EnabledLanguages::default())
            .iter()
            .any(|row| row.text == "书好新" && !row.completion)
    );
}

#[test]
fn sparse_user_versions_preserve_eager_ranking_aliases_and_context() {
    let mut words = Lexicon::new();
    let kan = add(&mut words, 0, "kan", "看", 10);
    let mut variants = Vec::new();
    for i in 0..180 {
        let text = char::from_u32(0x4e00 + i).unwrap().to_string();
        variants.push((
            text.clone(),
            add(&mut words, 0, "shu", &text, 180 - i as u64),
        ));
    }
    let english = add(&mut words, 1, "foozxq", "FooZxq", 10);
    words.add_key(IndexId(1), b"aliaszxq", english).unwrap();
    add(&mut words, 0, "nv'hai", "女孩", 10);
    add(&mut words, 0, "xi'an", "西安", 10);
    add(&mut words, 0, "xian", "先", 10);
    let mut grams = GramBuilder::new();
    grams.add(&[kan, variants[0].1], 100).unwrap();
    let base = Fixture::new(words, Some(grams));
    let make_user = |preferred: usize, name: &str| {
        let mut words = Lexicon::new();
        let kan = add(&mut words, 0, "kan", "看", 10);
        let shu = add(&mut words, 0, "shu", &variants[preferred].0, 1_000_000);
        add(&mut words, 1, "foozxq", "FooZxq", 100);
        let extra = add(&mut words, 1, name, name, 10);
        words.add_key(IndexId(1), b"useraliaszxq", extra).unwrap();
        let mut grams = GramBuilder::new();
        grams.add(&[kan, shu], 100).unwrap();
        Fixture::new(words, Some(grams))
    };
    let one = make_user(179, "firstzxq");
    let two = make_user(178, "secondzxq");
    let root = CandidateEngine::new(&base.resources, None).with_pinyin_correction(true);
    let first = root.user_snapshot(&one.resources);
    // Replacing a user snapshot must not inherit the old user's entries or caches.
    let second = first.user_snapshot(&two.resources);
    let empty = Fixture::new(Lexicon::new(), Some(GramBuilder::new()));
    let cleared = second.user_snapshot(&empty.resources);
    let cache = PrecedingTextCache::default();
    for (actual, resources) in [
        (&first, &one.resources),
        (&second, &two.resources),
        (&cleared, &empty.resources),
    ] {
        let expected = CandidateEngine::indexed(
            &base.resources,
            Some(resources),
            None,
            EngineConfig::default(),
        )
        .with_pinyin_correction(true);
        for source in [
            "shu",
            "suh",
            "kansuh",
            "aliaszxq",
            "useraliaszxq",
            "firstzxq",
            "secondzxq",
            "kanshufirstzxq",
            "nu:hai'",
            "xi'an",
            "xaian",
            "UnknownZxq",
            "",
        ] {
            for preceding in [None, Some(""), Some("看"), Some("FooZxq ")] {
                for preview in [false, true] {
                    for languages in [
                        EnabledLanguages::default(),
                        EnabledLanguages {
                            chinese: true,
                            english: false,
                        },
                        EnabledLanguages {
                            chinese: false,
                            english: true,
                        },
                        EnabledLanguages {
                            chinese: false,
                            english: false,
                        },
                    ] {
                        equivalent(
                            actual.convert_with_cached_context(
                                source,
                                languages,
                                preview,
                                &[],
                                ConversionPreferences::default(),
                                preceding,
                                ConversionOptions {
                                    correction: Some(CorrectionSensitivity::Conservative),
                                    reranker: None,
                                },
                                Some(&cache),
                            ),
                            expected.convert_with_options(
                                source,
                                languages,
                                preview,
                                &[],
                                ConversionPreferences::default(),
                                preceding,
                                ConversionOptions {
                                    correction: Some(CorrectionSensitivity::Conservative),
                                    reranker: None,
                                },
                            ),
                            source,
                        );
                    }
                }
            }
        }
    }
    assert!(
        !second
            .candidates("firstzxq", EnabledLanguages::default())
            .iter()
            .any(|row| row.text == "firstzxq" && row.language != CandidateLanguage::Literal)
    );
    assert_eq!(
        cleared.candidates("shu", EnabledLanguages::default()),
        root.candidates("shu", EnabledLanguages::default())
    );
    std::thread::scope(|scope| {
        for engine in [&first, &second, &cleared] {
            scope.spawn(move || {
                let expected = engine.candidates("kansuh", EnabledLanguages::default());
                for _ in 0..10 {
                    assert_eq!(
                        engine.candidates("kansuh", EnabledLanguages::default()),
                        expected
                    );
                }
            });
        }
    });
}

#[test]
fn user_and_app_overlay_replacements_do_not_retain_previous_layers() {
    let mut words = Lexicon::new();
    add(&mut words, 1, "hello", "hello", 10);
    let base = Fixture::new(words, None);
    let make = |name: &str| {
        let mut words = Lexicon::new();
        add(&mut words, 1, name, name, 10);
        Fixture::new(words, Some(GramBuilder::new()))
    };
    let old_user = make("olduserzxq");
    let user = make("userzxq");
    let app = make("appzxq");
    let other_app = make("otherappzxq");
    let root = CandidateEngine::new(&base.resources, None);
    let old = root.user_snapshot(&old_user.resources);
    let old_lookup = Arc::downgrade(&old.lookup);
    let combined = old.app_snapshot(&app.resources);
    let old_app_lookup = Arc::downgrade(&combined.lookup);
    let updated = combined.user_snapshot(&user.resources);
    drop(combined);
    drop(old);
    assert!(old_lookup.upgrade().is_none());
    assert!(old_app_lookup.upgrade().is_none());
    let combined = updated.app_snapshot(&app.resources);
    let app_lookup = Arc::downgrade(&combined.lookup);
    let changed_app = combined.app_snapshot(&other_app.resources);
    drop(combined);
    assert!(app_lookup.upgrade().is_none());
    drop(updated);
    drop(root);
    for source in ["hellouserzxqotherappzxq", "olduserzxq", "appzxq"] {
        equivalent(
            changed_app.candidates(source, EnabledLanguages::default()),
            CandidateEngine::indexed(
                &base.resources,
                Some(&user.resources),
                Some(&other_app.resources),
                EngineConfig::default(),
            )
            .candidates(source, EnabledLanguages::default()),
            source,
        );
    }
}

#[test]
fn shared_base_ingestion_preserves_user_and_app_saved_statistics() {
    use crate::resources::user::{
        UserModelStore,
        app::{AppLearningSession, data::AppDataSnapshot},
    };
    let mut lexicon = Lexicon::new();
    for (reading, text, count) in [
        ("yi", "一", 100),
        ("tian", "天", 10),
        ("yi'tian", "一天", 1),
        ("ka'fei", "咖啡", 10),
    ] {
        add(&mut lexicon, 0, reading, text, count);
    }
    add(&mut lexicon, 1, "hello", "hello", 10);
    let base = Fixture::new(lexicon, None);
    let engine = CandidateEngine::new(&base.resources, None);
    let index = engine.base_text_index();
    let eager_user = UserModelStore::new(base.path.join("eager.si-user"));
    let sparse_user = UserModelStore::new(base.path.join("sparse.si-user"));
    let bundle = "org.example.synthetic";
    let eager_app_path = base.path.join("eager-app");
    let sparse_app_path = base.path.join("sparse-app");
    let mut eager_app = AppLearningSession::open(eager_app_path.clone(), bundle.into()).unwrap();
    let mut sparse_app = AppLearningSession::open(sparse_app_path.clone(), bundle.into()).unwrap();
    let compare = |one: EngineResources, two: EngineResources| {
        assert_eq!(
            one.lexicon().words().collect::<Vec<_>>(),
            two.lexicon().words().collect::<Vec<_>>()
        );
        one.grams()
            .unwrap()
            .save(base.path.join("eager.sigram"))
            .unwrap();
        two.grams()
            .unwrap()
            .save(base.path.join("sparse.sigram"))
            .unwrap();
        assert_eq!(
            std::fs::read(base.path.join("eager.sigram")).unwrap(),
            std::fs::read(base.path.join("sparse.sigram")).unwrap()
        );
    };
    for (batch, paragraphs) in [
        (
            "first",
            vec!["一天咖啡 hello Quivora", "Visit https://example.test/a"],
        ),
        ("second", vec!["hello Quivora 咖啡", "一天，一天。"]),
        ("repeat", vec!["一天，一天。", "hello Quivora 咖啡"]),
    ] {
        assert_eq!(
            eager_user
                .ingest(
                    base.resources.lexicon(),
                    batch,
                    paragraphs.iter().copied().map(Ok)
                )
                .unwrap(),
            sparse_user
                .ingest_with_base_index(&index, batch, paragraphs.iter().copied().map(Ok))
                .unwrap()
        );
        compare(
            eager_user.load().unwrap().unwrap(),
            sparse_user.load().unwrap().unwrap(),
        );
        assert_eq!(
            eager_app
                .observe(base.resources.lexicon(), &paragraphs)
                .unwrap(),
            sparse_app
                .observe_with_base_index(&index, &paragraphs)
                .unwrap()
        );
        compare(
            AppDataSnapshot::open(eager_app_path.clone(), bundle.into())
                .unwrap()
                .into_resources()
                .unwrap(),
            AppDataSnapshot::open(sparse_app_path.clone(), bundle.into())
                .unwrap()
                .into_resources()
                .unwrap(),
        );
    }
}
