//! SIGRAM v5 grouped snapshots. Runtime hash/dense directories are reconstructed.
use super::{Header, PREFIX_BYTES, invalid, read_array};
use crate::table::counts::{BLOCK_ROWS, Block, Counts};
use crate::{GramModel, MAX_ORDER, Table};
use std::io::{self, Read, Write};

pub(super) const MAGIC: &[u8; 8] = b"SIGRAM\x05\0";
const HEADER_SIZE: u64 = 32;
const DIRECTORY_SIZE: u64 = 32;

fn width(value: u64) -> u8 {
    ((64 - value.leading_zeros()).max(1).div_ceil(8)) as u8
}
fn read_u32(r: &mut impl Read) -> io::Result<u32> {
    Ok(u32::from_le_bytes(read_array(r)?))
}
fn read_u64(r: &mut impl Read) -> io::Result<u64> {
    Ok(u64::from_le_bytes(read_array(r)?))
}
fn write_packed(
    w: &mut impl Write,
    values: impl IntoIterator<Item = u64>,
    width: u8,
) -> io::Result<()> {
    for value in values {
        w.write_all(&value.to_le_bytes()[..width as usize])?;
    }
    Ok(())
}
fn read_packed(r: &mut impl Read, width: u8) -> io::Result<u64> {
    let mut bytes = [0; 8];
    r.read_exact(&mut bytes[..width as usize])?;
    Ok(u64::from_le_bytes(bytes))
}
fn read_ids(r: &mut impl Read, len: usize, width: u8) -> io::Result<Vec<u32>> {
    let mut values = Vec::new();
    values.try_reserve_exact(len).map_err(io::Error::other)?;
    for _ in 0..len {
        values.push(read_packed(r, width)? as u32);
    }
    Ok(values)
}

pub(super) struct Section {
    rows: u32,
    groups: u32,
    history_max: u32,
    next_max: u32,
    count_bytes: u64,
    widths: [u8; 4],
}
impl Section {
    fn of<const N: usize>(table: &Table<N>) -> Self {
        let count_bytes = table.counts.bytes.len() as u64;
        Self {
            rows: table.len() as u32,
            groups: table.groups as u32,
            history_max: table.history_max,
            next_max: table.next_max,
            count_bytes,
            widths: [
                width(u64::from(table.history_max)),
                width(u64::from(table.next_max)),
                width(table.len() as u64),
                width(count_bytes),
            ],
        }
    }
    fn size(&self, order: usize) -> io::Result<u64> {
        let [history, next, ends, offsets] = self.widths;
        let fixed = u64::from(self.groups)
            * ((order - 1) as u64 * u64::from(history) + u64::from(ends))
            + u64::from(self.rows) * u64::from(next)
            + u64::from(self.rows).div_ceil(BLOCK_ROWS as u64) * u64::from(offsets + 1);
        fixed
            .checked_add(self.count_bytes)
            .ok_or_else(|| invalid("gram section size overflow"))
    }
    fn write(&self, w: &mut impl Write) -> io::Result<()> {
        for value in [self.rows, self.groups, self.history_max, self.next_max] {
            w.write_all(&value.to_le_bytes())?;
        }
        w.write_all(&self.count_bytes.to_le_bytes())?;
        w.write_all(&self.widths)?;
        w.write_all(&[0; 4])
    }
    fn read(r: &mut impl Read) -> io::Result<Self> {
        let s = Self {
            rows: read_u32(r)?,
            groups: read_u32(r)?,
            history_max: read_u32(r)?,
            next_max: read_u32(r)?,
            count_bytes: read_u64(r)?,
            widths: read_array(r)?,
        };
        if read_array::<4>(r)? != [0; 4]
            || s.groups > s.rows
            || (s.rows == 0) != (s.groups == 0)
            || s.count_bytes < u64::from(s.rows)
            || s.count_bytes > 8 * u64::from(s.rows)
            || s.widths[..3].iter().any(|&v| !(1..=4).contains(&v))
            || !(1..=8).contains(&s.widths[3])
            || (s.rows == 0 && (s.history_max != 0 || s.next_max != 0))
        {
            return Err(invalid("invalid compact gram directory"));
        }
        Ok(s)
    }
}

pub(super) fn header(r: &mut impl Read, size: u64) -> io::Result<Header> {
    // Magic has been consumed; the remaining prefix keeps the pairing checksum.
    if size < HEADER_SIZE {
        return Err(invalid("truncated compact gram header"));
    }
    let word_order = std::num::NonZeroU64::new(read_u64(r)?);
    let flags = read_u32(r)?;
    let highest = read_u32(r)? as usize;
    if flags & !3 != 0 || read_array::<8>(r)? != [0; 8] || !(2..=MAX_ORDER).contains(&highest) {
        return Err(invalid("unsupported compact gram flags or order"));
    }
    let mut expected = HEADER_SIZE + DIRECTORY_SIZE * (highest - 1) as u64;
    if size < expected {
        return Err(invalid("truncated compact gram directory"));
    }
    let mut sections = Vec::with_capacity(highest - 1);
    let mut sizes = [0; MAX_ORDER - 1];
    for order in 2..=highest {
        let section = Section::read(r)?;
        expected = expected
            .checked_add(section.size(order)?)
            .ok_or_else(|| invalid("gram file size overflow"))?;
        sizes[order - 2] = section.rows as usize;
        sections.push(section);
    }
    if expected != size {
        return Err(invalid("compact gram sections do not match file size"));
    }
    Ok(Header {
        word_order,
        legacy_word_order: flags & 2 != 0,
        surface_tokens: flags & 1 != 0,
        sizes,
        compact: Some(sections),
    })
}

pub(super) fn read_table<const N: usize>(
    r: &mut impl Read,
    section: Option<&Section>,
) -> io::Result<Table<N>> {
    let Some(s) = section else {
        return Table::from_sorted(Vec::new(), Vec::new()).map_err(io::Error::other);
    };
    let [history_width, next_width, ends_width, offset_width] = s.widths;
    let history_len = (s.groups as usize)
        .checked_mul(N - 1)
        .ok_or_else(|| invalid("gram history size overflow"))?;
    let histories = read_ids(r, history_len, history_width)?;
    if histories
        .chunks_exact(N - 1)
        .zip(histories.chunks_exact(N - 1).skip(1))
        .any(|(a, b)| a >= b)
        || histories.iter().copied().max().unwrap_or(0) != s.history_max
    {
        return Err(invalid("gram histories are unsorted or have invalid IDs"));
    }
    let ends = read_ids(r, s.groups as usize, ends_width)?;
    let mut previous = 0;
    for &end in &ends {
        if end <= previous || end > s.rows {
            return Err(invalid("invalid gram history range"));
        }
        previous = end;
    }
    if previous != s.rows {
        return Err(invalid("gram history ranges do not cover rows"));
    }
    let next = read_ids(r, s.rows as usize, next_width)?;
    if next.iter().copied().max().unwrap_or(0) != s.next_max {
        return Err(invalid("invalid gram successor maximum"));
    }
    previous = 0;
    for &end in &ends {
        if next[previous as usize..end as usize]
            .windows(2)
            .any(|pair| pair[0] >= pair[1])
        {
            return Err(invalid("gram successors are unsorted or repeated"));
        }
        previous = end;
    }
    let blocks = (s.rows as usize).div_ceil(BLOCK_ROWS);
    let mut metadata = Vec::new();
    metadata
        .try_reserve_exact(blocks)
        .map_err(io::Error::other)?;
    for _ in 0..blocks {
        metadata.push(Block {
            offset: read_packed(r, offset_width)?,
            width: 0,
        });
    }
    for block in &mut metadata {
        block.width = read_array::<1>(r)?[0];
    }
    let byte_count = usize::try_from(s.count_bytes)
        .map_err(|_| invalid("gram count bytes exceed address space"))?;
    let mut bytes = Vec::new();
    bytes
        .try_reserve_exact(byte_count)
        .map_err(io::Error::other)?;
    bytes.resize(byte_count, 0);
    r.read_exact(&mut bytes)?;
    let counts = Counts {
        len: s.rows as usize,
        blocks: metadata,
        bytes: bytes.into(),
    };
    counts.validate()?;
    Table::from_grouped(histories, ends, next, counts).map_err(io::Error::other)
}

fn highest(model: &GramModel) -> usize {
    model
        .sizes()
        .iter()
        .rposition(|&n| n != 0)
        .map_or(2, |i| i + 2)
}
pub(super) fn size(model: &GramModel) -> u64 {
    let highest = highest(model);
    let sections = [
        Section::of(&model.bigrams),
        Section::of(&model.trigrams),
        Section::of(&model.fourgrams),
        Section::of(&model.fivegrams),
    ];
    HEADER_SIZE
        + DIRECTORY_SIZE * (highest - 1) as u64
        + sections
            .iter()
            .take(highest - 1)
            .enumerate()
            .map(|(i, s)| s.size(i + 2).expect("in-memory section fits u64"))
            .sum::<u64>()
}
pub(super) fn write(model: &GramModel, w: &mut impl Write) -> io::Result<()> {
    w.write_all(MAGIC)?;
    w.write_all(
        &model
            .word_order
            .map_or(0, std::num::NonZeroU64::get)
            .to_le_bytes(),
    )?;
    let flags = u32::from(model.surface_tokens) | (u32::from(model.legacy_word_order) << 1);
    w.write_all(&flags.to_le_bytes())?;
    w.write_all(&(highest(model) as u32).to_le_bytes())?;
    w.write_all(&[0; 8])?;
    debug_assert_eq!(PREFIX_BYTES + 16, HEADER_SIZE);
    let sections = [
        Section::of(&model.bigrams),
        Section::of(&model.trigrams),
        Section::of(&model.fourgrams),
        Section::of(&model.fivegrams),
    ];
    for s in sections.iter().take(highest(model) - 1) {
        s.write(w)?;
    }
    write_table(&model.bigrams, w)?;
    if highest(model) >= 3 {
        write_table(&model.trigrams, w)?;
    }
    if highest(model) >= 4 {
        write_table(&model.fourgrams, w)?;
    }
    if highest(model) >= 5 {
        write_table(&model.fivegrams, w)?;
    }
    Ok(())
}
fn write_table<const N: usize>(table: &Table<N>, w: &mut impl Write) -> io::Result<()> {
    let s = Section::of(table);
    let [history, next, ends, offsets] = s.widths;
    for (words, _) in table.groups() {
        write_packed(w, words[..N - 1].iter().copied().map(u64::from), history)?;
    }
    write_packed(w, table.groups().map(|(_, r)| r.end as u64), ends)?;
    write_packed(w, table.next.iter().copied().map(u64::from), next)?;
    write_packed(w, table.counts.blocks.iter().map(|b| b.offset), offsets)?;
    for block in &table.counts.blocks {
        w.write_all(&[block.width])?;
    }
    w.write_all(&table.counts.bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{GramBuilder, WordId};

    fn parse(bytes: &[u8]) -> io::Result<GramModel> {
        if bytes.len() < 8 || &bytes[..8] != MAGIC {
            return Err(invalid("bad magic"));
        }
        let mut r = &bytes[8..];
        let header = header(&mut r, bytes.len() as u64)?;
        let sections = header.compact.as_ref().unwrap();
        Ok(GramModel {
            word_order: header.word_order,
            legacy_word_order: header.legacy_word_order,
            surface_tokens: header.surface_tokens,
            bigrams: read_table(&mut r, sections.first())?,
            trigrams: read_table(&mut r, sections.get(1))?,
            fourgrams: read_table(&mut r, sections.get(2))?,
            fivegrams: read_table(&mut r, sections.get(3))?,
        })
    }
    #[test]
    fn truncated_and_mutated_snapshots_never_panic_or_retain_invalid_rows() {
        let mut builder = GramBuilder::new();
        builder.add(&[WordId(1), WordId(2)], 255).unwrap();
        builder.add(&[WordId(1), WordId(3)], 256).unwrap();
        builder
            .add(&[WordId(u32::MAX), WordId(3), WordId(5)], u64::MAX)
            .unwrap();
        builder
            .add(&[WordId(3), WordId(4), WordId(5), WordId(6), WordId(7)], 1)
            .unwrap();
        let model = builder.finish().unwrap();
        let mut original = Vec::new();
        write(&model, &mut original).unwrap();
        for end in 0..original.len() {
            assert!(parse(&original[..end]).is_err());
        }
        for i in 8..original.len() {
            for value in [0, 1, 0x7f, 0xff] {
                let mut bytes = original.clone();
                bytes[i] = value;
                if let Ok(model) = parse(&bytes) {
                    let mut encoded = Vec::new();
                    write(&model, &mut encoded).unwrap();
                    let new = parse(&encoded).unwrap();
                    assert_eq!(
                        model.bigrams().collect::<Vec<_>>(),
                        new.bigrams().collect::<Vec<_>>()
                    );
                    assert_eq!(
                        model.trigrams().collect::<Vec<_>>(),
                        new.trigrams().collect::<Vec<_>>()
                    );
                    assert_eq!(
                        model.fivegrams().collect::<Vec<_>>(),
                        new.fivegrams().collect::<Vec<_>>()
                    );
                    assert_eq!(model.serialized_size(), encoded.len() as u64);
                }
            }
        }
    }
    #[test]
    fn legacy_pairing_flags_survive_v5_until_explicit_rebinding() {
        let mut lexicon = si_lexicon::Lexicon::new();
        for (text, key) in [("甲", b"jia".as_slice()), ("乙", b"yi".as_slice())] {
            lexicon
                .add_reading(si_lexicon::IndexId(0), key, text, 0)
                .unwrap();
        }
        let mut wrong = si_lexicon::Lexicon::new();
        for text in ["甲", "乙"] {
            wrong
                .add_reading(si_lexicon::IndexId(1), b"other", text, 0)
                .unwrap();
        }
        let mut builder = GramBuilder::new();
        builder.add(&[WordId(0), WordId(1)], 7).unwrap();
        let mut model = builder.finish().unwrap();
        model.legacy_word_order = true;
        model.word_order = Some(crate::word_order_checksum(&lexicon, 2, true));
        let mut bytes = Vec::new();
        write(&model, &mut bytes).unwrap();
        let mut model = parse(&bytes).unwrap();
        model.check_lexicon(&lexicon).unwrap();
        model.check_lexicon(&wrong).unwrap();
        model.bind_lexicon(&lexicon).unwrap();
        assert!(model.check_lexicon(&wrong).is_err());
        let mut bytes = Vec::new();
        write(&model, &mut bytes).unwrap();
        assert!(!parse(&bytes).unwrap().legacy_word_order);
    }
}
