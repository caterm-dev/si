use super::*;

fn masks(groups: &[&str]) -> Vec<u32> {
    groups
        .iter()
        .map(|group| {
            group
                .bytes()
                .fold(0, |mask, byte| mask | (1 << (byte - b'a')))
        })
        .collect()
}

#[test]
fn grouped_caps_and_prefixes_preserve_exact_consumed_keys() -> io::Result<()> {
    let directory = Scratch::new()?;
    let mut lexicon = Lexicon::new();
    add(&mut lexicon, EN, "hello", "hello", 1000);
    add(&mut lexicon, ZH, "ni", "你", 1000);
    add(&mut lexicon, ZH, "hao", "好", 1000);
    let resources = directory.resources(&mut lexicon, None)?;
    let engine = CandidateEngine::new(&resources, None);
    let keys = masks(&["hj", "e", "l", "l", "o"]);
    let rows = engine.grouped_candidates_with_case(&keys, 1, true, BILINGUAL, None);
    assert!(
        rows.iter()
            .any(|row| row.text == "Hello" && row.spelling == "Hello" && row.consumed_keys == 5)
    );
    let keys = masks(&["nm", "ui", "hj", "as", "op"]);
    let rows = engine.grouped_candidates_with_case(&keys, 0, true, BILINGUAL, None);
    let prefix = rows
        .iter()
        .find(|row| row.text == "你" && row.consumed_keys == 2)
        .unwrap();
    assert_eq!(prefix.spelling, "ni");
    let standalone = engine.grouped_candidates(&keys[..2], BILINGUAL, None);
    assert_eq!(
        prefix.score_bits,
        standalone
            .iter()
            .find(|row| row.text == "你")
            .unwrap()
            .score_bits
    );
    assert!(
        rows.iter()
            .any(|row| row.text == "你好" && row.consumed_keys == 5 && row.lexical_tokens == 2)
    );
    let whole_end = rows.iter().position(|row| row.consumed_keys < 5).unwrap();
    assert!(rows[..whole_end].iter().all(|row| row.consumed_keys == 5));
    Ok(())
}

#[test]
fn alternatives_are_real_dictionary_paths_in_both_languages() -> io::Result<()> {
    let directory = Scratch::new()?;
    let mut lexicon = Lexicon::new();
    add(&mut lexicon, ZH, "ni'hao", "你好", 1000);
    add(&mut lexicon, ZH, "mi'hao", "米号", 500);
    add(&mut lexicon, ZH, "bu'hao", "不好", 900);
    add(&mut lexicon, EN, "nihao", "nihao", 100);
    let resources = directory.resources(&mut lexicon, None)?;
    let engine = CandidateEngine::new(&resources, None);
    let keys = masks(&["nm", "ui", "hj", "as", "op"]);
    let rows = engine.grouped_candidates(&keys, BILINGUAL, None);
    assert!(
        rows.iter()
            .any(|row| row.text == "你好" && row.spelling == "nihao")
    );
    assert!(
        rows.iter()
            .any(|row| row.text == "米号" && row.spelling == "mihao")
    );
    assert!(
        rows.iter()
            .any(|row| row.text == "nihao" && row.language == CandidateLanguage::English)
    );
    assert!(!rows.iter().any(|row| row.text == "不好"));
    assert_eq!(rows, engine.grouped_candidates(&keys, BILINGUAL, None));
    assert!(rows.iter().all(|row| {
        row.spelling
            .bytes()
            .zip(&keys)
            .all(|(byte, mask)| mask & (1 << (byte - b'a')) != 0)
    }));
    let chinese = engine.grouped_candidates(&keys, CHINESE, None);
    assert!(
        chinese
            .iter()
            .all(|row| row.language == CandidateLanguage::Chinese)
    );
    Ok(())
}

#[test]
fn exact_letter_override_and_triple_key_are_respected() -> io::Result<()> {
    let directory = Scratch::new()?;
    let mut lexicon = Lexicon::new();
    for (reading, text) in [
        ("ci", "词"),
        ("bi", "比"),
        ("vi", "synthetic-v"),
        ("gi", "synthetic-g"),
        ("hi", "hi"),
    ] {
        add(&mut lexicon, EN, reading, text, 100);
    }
    let resources = directory.resources(&mut lexicon, None)?;
    let engine = CandidateEngine::new(&resources, None);
    let rows = engine.grouped_candidates(&masks(&["cvb", "ui"]), BILINGUAL, None);
    for spelling in ["ci", "vi", "bi"] {
        assert!(rows.iter().any(|row| row.spelling == spelling));
    }
    let exact = engine.grouped_candidates(&masks(&["c", "i"]), BILINGUAL, None);
    assert!(exact.iter().all(|row| row.spelling == "ci"));
    let g = engine.grouped_candidates(&masks(&["g", "ui"]), BILINGUAL, None);
    assert!(g.iter().any(|row| row.spelling == "gi"));
    assert!(!g.iter().any(|row| row.spelling == "hi"));
    Ok(())
}

#[test]
fn composed_paths_keep_spelling_and_unique_candidate_identity() -> io::Result<()> {
    let directory = Scratch::new()?;
    let mut lexicon = Lexicon::new();
    add(&mut lexicon, ZH, "ni", "你", 200);
    add(&mut lexicon, ZH, "hao", "好", 200);
    add(&mut lexicon, ZH, "ni'hao", "你好", 200);
    let resources = directory.resources(&mut lexicon, None)?;
    let engine = CandidateEngine::new(&resources, None);
    let rows = engine.grouped_candidates(&masks(&["nm", "ui", "hj", "as", "op"]), BILINGUAL, None);
    assert_eq!(
        rows.iter()
            .filter(|row| row.text == "你好" && row.spelling == "nihao")
            .count(),
        1
    );
    // No invented final letter, completion or fallback from a chosen representative.
    assert!(
        engine
            .grouped_candidates(&masks(&["n", "i", "h", "a"]), BILINGUAL, None)
            .is_empty()
    );
    Ok(())
}

#[test]
fn invalid_empty_disabled_and_cancelled_requests_produce_no_results() -> io::Result<()> {
    let directory = Scratch::new()?;
    let mut lexicon = Lexicon::new();
    add(&mut lexicon, ZH, "ni", "你", 100);
    let resources = directory.resources(&mut lexicon, None)?;
    let engine = CandidateEngine::new(&resources, None);
    for keys in [vec![], vec![0], vec![1 << 26], vec![1; 65]] {
        assert!(engine.grouped_candidates(&keys, BILINGUAL, None).is_empty());
    }
    let keys = masks(&["nm", "ui"]);
    assert!(
        engine
            .grouped_candidates(
                &keys,
                EnabledLanguages {
                    chinese: false,
                    english: false
                },
                None
            )
            .is_empty()
    );
    let work = si_engine::ConversionWork::new(std::sync::Arc::default());
    work.cancel();
    assert!(
        engine
            .grouped_candidates(&keys, BILINGUAL, Some(&work))
            .is_empty()
    );
    Ok(())
}
