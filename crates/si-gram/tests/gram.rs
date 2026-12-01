use std::fs;
use std::io;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

use si_gram::{BigramModel, BuildError, GramBuilder, GramModel, GramOrder};
use si_lexicon::{Lexicon, WordId};

#[test]
fn serialized_sizes_match_saved_empty_legacy_and_extended_order_files() -> io::Result<()> {
    let directory = ScratchDirectory::new()?;
    let path = directory.0.join("sized.sigram");
    for highest in [0, 2, 3, 4, 5] {
        let mut builder = GramBuilder::new();
        if highest != 0 {
            builder.add(&vec![WordId(0); highest], 7).unwrap();
        }
        let grams = builder.finish().unwrap();
        grams.save(&path)?;
        assert_eq!(grams.serialized_size(), fs::metadata(&path)?.len());
        assert_eq!(
            GramModel::open(&path)?.serialized_size(),
            grams.serialized_size()
        );
    }
    Ok(())
}

#[test]
fn observing_counts_overlapping_windows_within_each_sequence() {
    let [a, b, c, d] = [0, 1, 2, 3].map(WordId);
    let mut builder = GramBuilder::new();
    builder.observe(&[a, b, a, b, a]).unwrap();
    builder.observe(&[c, d]).unwrap();
    builder.observe(&[a]).unwrap();
    let model = builder.finish().unwrap();

    assert_eq!(model.sizes(), [3, 2, 2, 0]);
    assert_eq!(model.count(&[a, b]), Some(2));
    assert_eq!(model.count(&[b, a]), Some(2));
    assert_eq!(model.count(&[c, d]), Some(1));
    assert_eq!(model.count(&[a, c]), None);
    assert_eq!(model.count(&[a, b, a]), Some(2));
    assert_eq!(model.count(&[b, a, b]), Some(1));
    assert_eq!(model.count(&[a, b, a, b]), Some(1));
    assert_eq!(model.count(&[b, a, b, a]), Some(1));
}

#[test]
fn pre_counted_grams_preserve_raw_counts_and_validate_order() {
    let [a, b, c] = [0, 1, 2].map(WordId);
    let mut builder = GramBuilder::new();
    assert_eq!(builder.add(&[a], 1), Err(BuildError::InvalidOrder));
    builder.add(&[a, c], 0).unwrap();
    builder.add(&[a, b], u64::from(u32::MAX)).unwrap();
    builder.add(&[a, b], 10).unwrap();
    builder.add(&[a, b, c], u64::MAX).unwrap();
    assert_eq!(builder.add(&[a, b, c], 1), Err(BuildError::CountOverflow));
    let model = builder.finish().unwrap();

    assert_eq!(model.sizes(), [1, 1, 0, 0]);
    assert_eq!(model.count(&[a, b]), Some(u64::from(u32::MAX) + 10));
    assert_eq!(model.count(&[a, b, c]), Some(u64::MAX));
    assert_eq!(model.count(&[a]), None);
}

#[test]
fn overflowing_observation_rolls_back_every_order() {
    let [a, b, c, d, e] = [0, 1, 2, 3, 4].map(WordId);
    let mut builder = GramBuilder::new();
    builder.add(&[a, b], 7).unwrap();
    builder.set_max_order(GramOrder::Fivegram);
    builder.add(&[a, b, c, d, e], u64::MAX).unwrap();
    assert_eq!(
        builder.observe(&[a, b, c, d, e]),
        Err(BuildError::CountOverflow)
    );
    let model = builder.finish().unwrap();
    assert_eq!(model.sizes(), [1, 0, 0, 1]);
    assert_eq!(model.count(&[a, b]), Some(7));
    assert_eq!(model.count(&[a, b, c, d, e]), Some(u64::MAX));
}

#[test]
fn prepared_context_returns_only_its_sorted_continuations() {
    let [a, b, c, d, e, high] = [0, 1, 2, 3, 4, u32::MAX].map(WordId);
    let mut builder = GramBuilder::new();
    builder.add(&[high, a], 9).unwrap();
    builder.add(&[a, b, c], 12).unwrap();
    builder.add(&[a, b, c, e], 3).unwrap();
    builder.add(&[a, b, c, d], 2).unwrap();
    builder.add(&[a, b, d, e], 4).unwrap();
    let model = builder.finish().unwrap();

    assert_eq!(model.count(&[high, a]), Some(9));
    assert_eq!(model.context(&[high]).count(a), Some(9));
    assert_eq!(model.context(&[a, b]).count(c), Some(12));
    let context = model.context(&[a, b, c]);
    assert_eq!(
        context.continuations().collect::<Vec<_>>(),
        [(d, 2), (e, 3)]
    );
    assert_eq!(context.count(e), Some(3));
    assert_eq!(context.count(c), None);
    assert_eq!(model.context(&[a, b, e]).continuations().len(), 0);
    assert_eq!(model.context(&[]).continuations().len(), 0);
}

#[test]
fn bigram_reader_skips_higher_tables_and_checks_the_saved_lexicon_prefix() -> io::Result<()> {
    let scratch = ScratchDirectory::new()?;
    let path = scratch.0.join("model.sigram");
    let mut lexicon = Lexicon::new();
    let [a, b, c] = ["a", "b", "c"].map(|word| lexicon.add_word(word, 0).unwrap());
    let mut builder = GramBuilder::new();
    builder.add(&[a, b], 3).unwrap();
    builder.add(&[a, b, a, b, c], 2).unwrap();
    let mut model = builder.finish().unwrap();
    model.bind_surface_lexicon(&lexicon)?;
    model.save(&path)?;

    let mut bytes = fs::read(&path)?;
    assert_eq!(&bytes[..8], b"SIGRAM\x05\0");
    assert_eq!(u32::from_le_bytes(bytes[16..20].try_into().unwrap()), 1);
    let saved = GramModel::open(&path)?;
    assert_eq!(saved.context(&[a, b, a, b]).count(c), Some(2));
    let last_count = bytes.len() - 1;
    bytes[last_count] = 0;
    fs::write(&path, &bytes)?;
    assert!(GramModel::open(&path).is_err());

    let bigrams = BigramModel::open(&path)?;
    assert!(bigrams.uses_surface_tokens());
    assert_eq!(bigrams.bigrams().collect::<Vec<_>>(), [([a, b], 3)]);
    bigrams.check_lexicon(&lexicon)?;
    lexicon.add_word("d", 0).unwrap();
    bigrams.check_lexicon(&lexicon)?;
    let mut wrong = Lexicon::new();
    for word in ["a", "b", "x", "d"] {
        wrong.add_word(word, 0).unwrap();
    }
    assert!(bigrams.check_lexicon(&wrong).is_err());
    Ok(())
}

#[test]
fn pruning_updates_queries_and_rebinds_the_shorter_lexicon_prefix() -> io::Result<()> {
    let scratch = ScratchDirectory::new()?;
    let path = scratch.0.join("model.sigram");
    let mut lexicon = Lexicon::new();
    let [a, b, c, d, e] = ["a", "b", "c", "d", "e"].map(|word| lexicon.add_word(word, 0).unwrap());
    let mut builder = GramBuilder::new();
    builder.add(&[a, b], 1).unwrap();
    builder.add(&[a, b, c], 1).unwrap();
    builder.add(&[a, b, c, a], 1).unwrap();
    builder.add(&[a, b, c, d], 2).unwrap();
    builder.add(&[a, b, c, e], 1).unwrap();
    let mut model = builder.finish().unwrap();
    model.bind_lexicon(&lexicon)?;

    assert_eq!(model.prune(&lexicon, GramOrder::Fourgram, 2)?, 2);
    assert_eq!(model.sizes(), [1, 1, 1, 0]);
    assert_eq!(model.count(&[a, b]), Some(1));
    assert_eq!(model.count(&[a, b, c]), Some(1));
    assert_eq!(model.count(&[a, b, c, e]), None);
    assert_eq!(
        model
            .context(&[a, b, c])
            .continuations()
            .collect::<Vec<_>>(),
        [(d, 2)]
    );
    assert_eq!(model.prune(&lexicon, GramOrder::Fourgram, 2)?, 0);
    model.save(&path)?;

    let model = GramModel::open(&path)?;
    assert_eq!(model.max_word_ordinal(), Some(d.0));
    assert_eq!(model.count(&[a, b, c, d]), Some(2));
    model.check_lexicon(&lexicon)?;
    Ok(())
}

#[test]
fn snapshot_round_trip_preserves_all_orders_and_rejects_invalid_rows() -> io::Result<()> {
    let scratch = ScratchDirectory::new()?;
    let path = scratch.0.join("model.sigram");
    let [a, b, c, d] = [0, 1, 2, 3].map(WordId);
    let mut builder = GramBuilder::new();
    builder.add(&[a, b], 99).unwrap();
    builder.add(&[a, c], 90).unwrap();
    builder.add(&[a, b, c], u64::MAX).unwrap();
    builder.add(&[a, b, c, d], 4).unwrap();
    builder.finish().unwrap().save(&path)?;

    let model = GramModel::open(&path)?;
    assert_eq!(model.sizes(), [2, 1, 1, 0]);
    assert_eq!(model.count(&[a, b]), Some(99));
    assert_eq!(model.count(&[a, b, c]), Some(u64::MAX));
    assert_eq!(model.count(&[a, b, c, d]), Some(4));
    assert_eq!(
        model.context(&[a]).continuations().collect::<Vec<_>>(),
        [(b, 99), (c, 90)]
    );

    let bytes = fs::read(&path)?;
    assert_eq!(bytes.len() as u64, model.serialized_size());
    fs::write(&path, &bytes[..bytes.len() - 1])?;
    assert!(matches!(GramModel::open(&path), Err(e) if e.kind() == io::ErrorKind::InvalidData));

    let mut duplicate_key = bytes.clone();
    let highest = u32::from_le_bytes(bytes[20..24].try_into().unwrap()) as usize;
    let groups = u32::from_le_bytes(bytes[36..40].try_into().unwrap()) as usize;
    let first_table = 32 + 32 * (highest - 1);
    let next_width = bytes[57] as usize;
    let next_start = first_table + groups * (bytes[56] as usize + bytes[58] as usize);
    duplicate_key.copy_within(next_start..next_start + next_width, next_start + next_width);
    fs::write(&path, duplicate_key)?;
    assert!(matches!(GramModel::open(&path), Err(e) if e.kind() == io::ErrorKind::InvalidData));

    let mut zero_count = bytes;
    *zero_count.last_mut().unwrap() = 0;
    fs::write(&path, zero_count)?;
    assert!(matches!(GramModel::open(&path), Err(e) if e.kind() == io::ErrorKind::InvalidData));
    Ok(())
}

struct ScratchDirectory(PathBuf);

impl ScratchDirectory {
    fn new() -> io::Result<Self> {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        loop {
            let sequence = NEXT.fetch_add(1, Ordering::Relaxed);
            let path =
                std::env::temp_dir().join(format!("si-gram-{}-{sequence}", std::process::id()));
            match fs::create_dir(&path) {
                Ok(()) => return Ok(Self(path)),
                Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
                Err(error) => return Err(error),
            }
        }
    }
}

impl Drop for ScratchDirectory {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn grouped_snapshots_cover_blocks_sparse_ids_high_orders_and_builder_reuse() -> io::Result<()> {
    let scratch = ScratchDirectory::new()?;
    let path = scratch.0.join("grouped.sigram");
    let mut builder = GramBuilder::new();
    let values = [
        1,
        255,
        256,
        65_535,
        65_536,
        u64::from(u32::MAX) + 1,
        u64::MAX,
    ];
    for i in 0..800_u32 {
        let count = values[(i as usize / 127) % values.len()];
        builder.add(&[WordId(0), WordId(i)], count).unwrap();
        builder.add(&[WordId(u32::MAX), WordId(i)], count).unwrap();
        for n in 3..=5 {
            let mut key = vec![WordId(i % 19); n];
            key[n - 2] = WordId(i / 19);
            key[n - 1] = WordId(i);
            builder.add(&key, count).unwrap();
        }
    }
    let model = builder.finish().unwrap();
    model.save(&path)?;
    let reopened = GramModel::open(&path)?;
    assert_eq!(
        model.bigrams().collect::<Vec<_>>(),
        reopened.bigrams().collect::<Vec<_>>()
    );
    assert_eq!(
        model.trigrams().collect::<Vec<_>>(),
        reopened.trigrams().collect::<Vec<_>>()
    );
    assert_eq!(
        model.fourgrams().collect::<Vec<_>>(),
        reopened.fourgrams().collect::<Vec<_>>()
    );
    assert_eq!(
        model.fivegrams().collect::<Vec<_>>(),
        reopened.fivegrams().collect::<Vec<_>>()
    );
    for history in [WordId(0), WordId(u32::MAX)] {
        let context = reopened.context(&[history]);
        assert_eq!(context.continuations().len(), 800);
        for (next, count) in context.continuations() {
            assert_eq!(reopened.count(&[history, next]), Some(count));
        }
    }
    assert_eq!(reopened.max_word_ordinal(), Some(u32::MAX));
    assert!(
        reopened
            .context(&[WordId(123456)])
            .continuations()
            .next()
            .is_none()
    );
    let bytes = fs::read(&path)?;
    reopened.save(&path)?;
    assert_eq!(fs::read(&path)?, bytes);
    let mut builder = reopened.into_builder();
    builder.add(&[WordId(999), WordId(123)], 17).unwrap();
    let next = builder.finish().unwrap();
    assert_eq!(next.count(&[WordId(999), WordId(123)]), Some(17));
    assert_eq!(
        next.count(&[WordId(u32::MAX), WordId(799)]),
        model.count(&[WordId(u32::MAX), WordId(799)])
    );
    assert_eq!(next.bigrams().clone().len(), next.sizes()[0]);
    Ok(())
}

#[test]
fn all_legacy_headers_reencode_without_changing_counts_or_pairing_semantics() -> io::Result<()> {
    let scratch = ScratchDirectory::new()?;
    let path = scratch.0.join("legacy.sigram");
    for version in 1..=4 {
        for surface in [false, true] {
            if surface && version < 3 {
                continue;
            }
            let mut bytes = b"SIGRAM\0\0".to_vec();
            bytes[6] = version;
            bytes[7] = u8::from(surface);
            bytes.extend(0_u64.to_le_bytes());
            let highest = if version == 4 { 5 } else { 4 };
            if version == 4 {
                bytes.extend(5_u32.to_le_bytes());
            }
            for order in 2..=highest {
                bytes.extend(u32::from(order == 2).to_le_bytes());
            }
            for value in [u32::MAX, 0] {
                bytes.extend(value.to_le_bytes());
            }
            bytes.extend(u64::MAX.to_le_bytes());
            fs::write(&path, &bytes)?;
            let model = GramModel::open(&path)?;
            assert_eq!(model.count(&[WordId(u32::MAX), WordId(0)]), Some(u64::MAX));
            assert_eq!(model.uses_surface_tokens(), surface);
            model.save(&path)?;
            assert_eq!(&fs::read(&path)?[..8], b"SIGRAM\x05\0");
            let new = GramModel::open(&path)?;
            assert_eq!(new.count(&[WordId(u32::MAX), WordId(0)]), Some(u64::MAX));
            assert_eq!(new.uses_surface_tokens(), surface);
        }
    }
    Ok(())
}
