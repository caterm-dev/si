//! SILEX v4: shared component tries and width-selected, little-endian arrays.
//!
//! Components are opaque byte strings separated by an apostrophe. This is a lossless
//! storage codec, not a Pinyin validator: empty components and non-UTF-8 keys work too.
//! Pinyin keys naturally share syllable paths. Each other key is one component.
use std::collections::{BTreeSet, HashMap};
use std::io::{self, Read, Write};

use super::{invalid, read_array, read_bytes, read_items, read_u32};
use crate::index::{KeyIndex, Postings};
use crate::{EditError, IndexId, Lexicon, section_end};

pub(super) const MAGIC: &[u8; 8] = b"SILEX\0\x04\0";
const HEADER_SIZE: u64 = 40;
const DIRECTORY_SIZE: u64 = 32;
const NONE: u32 = u32::MAX;

fn width(maximum: u32) -> u8 {
    ((u32::BITS - maximum.leading_zeros()).max(1).div_ceil(8)) as u8
}

fn count_width(maximum: u64) -> u8 {
    [1, 2, 4, 8]
        .into_iter()
        .find(|&bytes| bytes == 8 || maximum < (1_u64 << (8 * bytes)))
        .unwrap()
}

fn write_packed(
    output: &mut impl Write,
    values: impl IntoIterator<Item = u64>,
    width: u8,
) -> io::Result<()> {
    for value in values {
        output.write_all(&value.to_le_bytes()[..width as usize])?;
    }
    Ok(())
}

fn read_packed(input: &mut impl Read, count: usize, width: u8) -> io::Result<Vec<u32>> {
    read_items(count, || {
        let mut bytes = [0; 4];
        input.read_exact(&mut bytes[..width as usize])?;
        Ok(u32::from_le_bytes(bytes))
    })
}

#[derive(Clone, Copy)]
struct Directory {
    index: u32,
    tokens: u32,
    token_bytes: u32,
    nodes: u32,
    keys: u32,
    postings: u32,
    widths: [u8; 4],
    key_bytes: u32,
}

impl Directory {
    fn size(self, word_width: u8) -> u64 {
        let [token_end, label, child_end, posting_end] = self.widths;
        u64::from(self.tokens) * u64::from(token_end)
            + u64::from(self.token_bytes)
            + u64::from(self.nodes) * u64::from(label + child_end)
            + u64::from(self.nodes).div_ceil(8)
            + u64::from(self.keys) * u64::from(posting_end)
            + u64::from(self.postings) * u64::from(word_width)
    }

    fn write(self, output: &mut impl Write) -> io::Result<()> {
        for value in [
            self.index,
            self.tokens,
            self.token_bytes,
            self.nodes,
            self.keys,
            self.postings,
        ] {
            output.write_all(&value.to_le_bytes())?;
        }
        output.write_all(&self.widths)?;
        output.write_all(&self.key_bytes.to_le_bytes())
    }

    fn read(input: &mut impl Read) -> io::Result<Self> {
        let row = Self {
            index: read_u32(input)?,
            tokens: read_u32(input)?,
            token_bytes: read_u32(input)?,
            nodes: read_u32(input)?,
            keys: read_u32(input)?,
            postings: read_u32(input)?,
            widths: read_array(input)?,
            key_bytes: read_u32(input)?,
        };
        if row.tokens == 0
            || row.nodes < 2
            || row.keys == 0
            || row.keys >= row.nodes
            || row.postings < row.keys
            || row.key_bytes < row.keys
            || row.widths.iter().any(|&w| !(1..=4).contains(&w))
        {
            return Err(invalid("invalid component-trie directory"));
        }
        Ok(row)
    }
}

struct Node {
    label: u32,
    children: u32,
    end: u32,
    terminal: u32,
}

struct Partition {
    directory: Directory,
    token_ends: Vec<u32>,
    token_bytes: Vec<u8>,
    labels: Vec<u32>,
    child_ends: Vec<u32>,
    terminals: Vec<u8>,
    keys: Vec<usize>,
    posting_ends: Vec<u32>,
}

impl Partition {
    fn build(lexicon: &Lexicon, range: std::ops::Range<usize>) -> Result<Self, EditError> {
        let index = lexicon.index.key(range.start).0;
        let mut tokens = BTreeSet::new();
        for position in range.clone() {
            tokens.extend(lexicon.index.key(position).1.split(|&b| b == b'\''));
        }
        let mut token_ends = Vec::with_capacity(tokens.len());
        let mut token_bytes = Vec::new();
        let mut token_ids = HashMap::with_capacity(tokens.len());
        for (id, token) in tokens.into_iter().enumerate() {
            token_ids.insert(token, id as u32);
            let end = section_end(token_bytes.len(), token.len())?;
            token_bytes.extend_from_slice(token);
            token_ends.push(end);
        }
        let mut keys: Vec<_> = range.collect();
        keys.sort_unstable_by(|&a, &b| {
            lexicon
                .index
                .key(a)
                .1
                .split(|&v| v == b'\'')
                .cmp(lexicon.index.key(b).1.split(|&v| v == b'\''))
        });
        let mut nodes = vec![Node {
            label: 0,
            children: 0,
            end: 0,
            terminal: NONE,
        }];
        let mut stack = vec![0_usize];
        let mut previous = Vec::new();
        for &position in &keys {
            let path: Vec<_> = lexicon
                .index
                .key(position)
                .1
                .split(|&v| v == b'\'')
                .map(|component| token_ids[component])
                .collect();
            let common = previous
                .iter()
                .zip(&path)
                .take_while(|(a, b)| a == b)
                .count();
            while stack.len() > common + 1 {
                let node = stack.pop().unwrap();
                nodes[node].end = nodes.len() as u32;
            }
            for &label in &path[common..] {
                section_end(nodes.len(), 1)?;
                nodes[*stack.last().unwrap()].children += 1;
                stack.push(nodes.len());
                nodes.push(Node {
                    label,
                    children: 0,
                    end: 0,
                    terminal: NONE,
                });
            }
            nodes[*stack.last().unwrap()].terminal = position as u32;
            previous = path;
        }
        while let Some(node) = stack.pop() {
            nodes[node].end = nodes.len() as u32;
        }
        let mut order = Vec::with_capacity(nodes.len());
        let mut labels = Vec::with_capacity(nodes.len());
        let mut child_ends = Vec::with_capacity(nodes.len());
        let mut terminals = vec![0_u8; nodes.len().div_ceil(8)];
        let mut posting_ends = Vec::with_capacity(keys.len());
        keys.clear();
        order.push(0_usize);
        let mut posting_count = 0_usize;
        let mut key_bytes = 0_usize;
        for i in 0..nodes.len() {
            let original = order[i];
            let node = &nodes[original];
            let mut child = original + 1;
            for _ in 0..node.children {
                order.push(child);
                child = nodes[child].end as usize;
            }
            labels.push(node.label);
            child_ends.push((order.len() - 1) as u32);
            if node.terminal != NONE {
                terminals[i / 8] |= 1 << (i % 8);
                let position = node.terminal as usize;
                let key = lexicon.index.key(position).1;
                key_bytes = section_end(key_bytes, key.len())? as usize;
                posting_count =
                    section_end(posting_count, lexicon.index.words(position).len())? as usize;
                keys.push(position);
                posting_ends.push(posting_count as u32);
            }
        }
        let directory = Directory {
            index: index.0,
            tokens: token_ends.len() as u32,
            token_bytes: token_bytes.len() as u32,
            nodes: nodes.len() as u32,
            keys: keys.len() as u32,
            postings: posting_count as u32,
            widths: [
                width(token_bytes.len() as u32),
                width(token_ends.len().saturating_sub(1) as u32),
                width((nodes.len() - 1) as u32),
                width(posting_count as u32),
            ],
            key_bytes: key_bytes as u32,
        };
        Ok(Self {
            directory,
            token_ends,
            token_bytes,
            labels,
            child_ends,
            terminals,
            keys,
            posting_ends,
        })
    }

    fn write(&self, lexicon: &Lexicon, word_width: u8, output: &mut impl Write) -> io::Result<()> {
        let [token_end, label, child_end, posting_end] = self.directory.widths;
        write_packed(
            output,
            self.token_ends.iter().copied().map(u64::from),
            token_end,
        )?;
        output.write_all(&self.token_bytes)?;
        write_packed(output, self.labels.iter().copied().map(u64::from), label)?;
        write_packed(
            output,
            self.child_ends.iter().copied().map(u64::from),
            child_end,
        )?;
        output.write_all(&self.terminals)?;
        write_packed(
            output,
            self.posting_ends.iter().copied().map(u64::from),
            posting_end,
        )?;
        write_packed(
            output,
            self.keys
                .iter()
                .flat_map(|&position| lexicon.index.words(position).iter().copied().map(u64::from)),
            word_width,
        )
    }
}

pub(super) struct Plan {
    partitions: Vec<Partition>,
    readings: Vec<u32>,
    widths: [u8; 4],
    nodes: u32,
}

impl Plan {
    pub(super) fn new(lexicon: &Lexicon) -> Result<Self, EditError> {
        let mut partitions = Vec::new();
        let mut start = 0;
        let mut total_nodes = 0_usize;
        while start < lexicon.index.records.len() {
            let index = lexicon.index.key(start).0;
            let mut end = start + 1;
            while end < lexicon.index.records.len() && lexicon.index.key(end).0 == index {
                end += 1;
            }
            let partition = Partition::build(lexicon, start..end)?;
            total_nodes = section_end(total_nodes, partition.directory.nodes as usize)? as usize;
            partitions.push(partition);
            start = end;
        }
        let mut readings = vec![0; lexicon.len()];
        let mut terminal = 0_u32;
        for partition in &partitions {
            for &position in &partition.keys {
                terminal += 1;
                let (index, key) = lexicon.index.key(position);
                for &id in lexicon.index.words(position) {
                    if lexicon.reading(id) == Some(crate::Reading { index, key }) {
                        readings[id as usize] = terminal;
                    }
                }
            }
        }
        if readings
            .iter()
            .enumerate()
            .any(|(i, &reference)| reference == 0 && lexicon.reading(i as u32).is_some())
        {
            return Err(EditError::UnresolvedReading);
        }
        let widths = [
            width(lexicon.text.len() as u32),
            count_width(lexicon.counts.iter().copied().max().unwrap_or(0)),
            width(lexicon.len().saturating_sub(1) as u32),
            width(terminal),
        ];
        Ok(Self {
            partitions,
            readings,
            widths,
            nodes: total_nodes as u32,
        })
    }

    pub(super) fn size(&self, lexicon: &Lexicon) -> u64 {
        HEADER_SIZE
            + DIRECTORY_SIZE * self.partitions.len() as u64
            + lexicon.len() as u64 * self.widths.iter().map(|&v| u64::from(v)).sum::<u64>()
            + lexicon.text.len() as u64
            + self
                .partitions
                .iter()
                .map(|p| p.directory.size(self.widths[2]))
                .sum::<u64>()
    }

    pub(super) fn write(&self, lexicon: &Lexicon, output: &mut impl Write) -> io::Result<()> {
        output.write_all(MAGIC)?;
        for value in [
            lexicon.len() as u32,
            lexicon.text.len() as u32,
            self.partitions.len() as u32,
            lexicon.index.records.len() as u32,
            lexicon.index.postings.len() as u32,
            self.nodes,
        ] {
            output.write_all(&value.to_le_bytes())?;
        }
        output.write_all(&self.widths)?;
        output.write_all(&[0; 4])?;
        for p in &self.partitions {
            p.directory.write(output)?;
        }
        write_packed(
            output,
            lexicon.ends.iter().copied().map(u64::from),
            self.widths[0],
        )?;
        write_packed(output, lexicon.counts.iter().copied(), self.widths[1])?;
        write_packed(
            output,
            lexicon.text_order.iter().copied().map(u64::from),
            self.widths[2],
        )?;
        write_packed(
            output,
            self.readings.iter().copied().map(u64::from),
            self.widths[3],
        )?;
        output.write_all(lexicon.text.as_bytes())?;
        for p in &self.partitions {
            p.write(lexicon, self.widths[2], output)?;
        }
        Ok(())
    }
}

pub(super) fn decode(input: &mut impl Read, size: u64) -> io::Result<Lexicon> {
    if size < HEADER_SIZE {
        return Err(invalid("truncated compact dictionary header"));
    }
    let words = read_u32(input)? as usize;
    let text_size = read_u32(input)? as usize;
    let partitions = read_u32(input)? as usize;
    let keys = read_u32(input)? as usize;
    let postings = read_u32(input)? as usize;
    let nodes = read_u32(input)? as usize;
    let widths: [u8; 4] = read_array(input)?;
    if read_array::<4>(input)? != [0; 4]
        || widths.iter().enumerate().any(|(i, &w)| {
            if i == 1 {
                ![1, 2, 4, 8].contains(&w)
            } else {
                !(1..=4).contains(&w)
            }
        })
    {
        return Err(invalid(
            "unsupported compact dictionary flags or integer widths",
        ));
    }
    let word_bytes =
        words as u64 * widths.iter().map(|&w| u64::from(w)).sum::<u64>() + text_size as u64;
    let base = HEADER_SIZE + DIRECTORY_SIZE * partitions as u64 + word_bytes;
    if base > size {
        return Err(invalid("compact dictionary sections exceed file size"));
    }
    let directories = read_items(partitions, || Directory::read(input))?;
    let expected = base + directories.iter().map(|d| d.size(widths[2])).sum::<u64>();
    if expected != size
        || directories.iter().map(|d| u64::from(d.keys)).sum::<u64>() != keys as u64
        || directories
            .iter()
            .map(|d| u64::from(d.postings))
            .sum::<u64>()
            != postings as u64
        || directories.iter().map(|d| u64::from(d.nodes)).sum::<u64>() != nodes as u64
        || directories
            .windows(2)
            .any(|pair| pair[0].index >= pair[1].index)
    {
        return Err(invalid(
            "compact dictionary directory does not match file sections",
        ));
    }
    let ends = read_packed(input, words, widths[0])?;
    let counts = read_items(words, || {
        let mut bytes = [0; 8];
        input.read_exact(&mut bytes[..widths[1] as usize])?;
        Ok(u64::from_le_bytes(bytes))
    })?;
    let text_order = read_packed(input, words, widths[2])?;
    let references = read_packed(input, words, widths[3])?;
    let text = String::from_utf8(read_bytes(input, text_size)?)
        .map_err(|_| invalid("invalid UTF-8 word data"))?;
    super::validate_ends(ends.iter().copied(), text_size)?;
    if ends.iter().any(|&end| !text.is_char_boundary(end as usize))
        || text_order.iter().any(|&id| id as usize >= words)
        || references.iter().any(|&key| key as usize > keys)
    {
        return Err(invalid("invalid compact word span or reference"));
    }
    let mut index = KeyIndex::default();
    // Section lengths are validated above. Reserve once rather than retaining
    // geometrically grown reconstruction buffers until the end of loading.
    let key_bytes = directories
        .iter()
        .map(|d| u64::from(d.key_bytes))
        .sum::<u64>();
    let key_bytes = u32::try_from(key_bytes)
        .map_err(|_| invalid("dictionary key bytes exceed section capacity"))?;
    // The declared reconstructed size is not yet proven against trie paths.
    // Cap speculative reservation by validated file size for malformed inputs.
    let key_bytes = usize::try_from(u64::from(key_bytes).min(size))
        .map_err(|_| invalid("dictionary key bytes exceed address space"))?;
    index
        .keys
        .make_mut()
        .try_reserve_exact(key_bytes)
        .map_err(io::Error::other)?;
    index
        .records
        .make_mut()
        .try_reserve_exact(keys)
        .map_err(io::Error::other)?;
    index
        .postings
        .make_mut()
        .try_reserve_exact(postings)
        .map_err(io::Error::other)?;
    for directory in directories {
        decode_partition(input, directory, widths[2], words, &mut index)?;
    }
    // The editable API exposes exact byte-order iteration and borrowed complete keys.
    // Restore that representation; v4 storage traversal is independent of public ID order.
    let mut order: Vec<_> = (0..index.records.len()).collect();
    order.sort_unstable_by(|&a, &b| index.key(a).cmp(&index.key(b)));
    let mut sorted = KeyIndex::default();
    sorted.keys.make_mut().reserve_exact(index.keys.len());
    sorted.records.make_mut().reserve_exact(index.records.len());
    sorted
        .postings
        .make_mut()
        .reserve_exact(index.postings.len());
    let mut remap = vec![0_u32; order.len()];
    for (new_position, position) in order.into_iter().enumerate() {
        remap[position] = new_position as u32;
        sorted
            .push(
                index.key(position),
                Postings::new(index.words(position), &[]),
            )
            .map_err(io::Error::other)?;
    }
    let lexicon = Lexicon {
        text: text.into(),
        ends: ends.into(),
        counts: counts.into(),
        shared_readings: references
            .into_iter()
            .map(|reference| {
                if reference == 0 {
                    0
                } else {
                    remap[reference as usize - 1] + 1
                }
            })
            .collect::<Vec<_>>()
            .into(),
        text_order: text_order.into(),
        index: sorted,
        ..Lexicon::new()
    };
    super::validate_lexicon(&lexicon, true)?;
    Ok(lexicon)
}

fn decode_partition(
    input: &mut impl Read,
    d: Directory,
    word_width: u8,
    word_count: usize,
    index: &mut KeyIndex,
) -> io::Result<()> {
    let [token_end, label, child_end, posting_end] = d.widths;
    let token_ends = read_packed(input, d.tokens as usize, token_end)?;
    let token_bytes = read_bytes(input, d.token_bytes as usize)?;
    let mut previous = 0;
    let mut previous_token = None;
    for &end in &token_ends {
        if end < previous || end > d.token_bytes {
            return Err(invalid("invalid component span"));
        }
        let token = &token_bytes[previous as usize..end as usize];
        if token.contains(&b'\'') || previous_token.is_some_and(|p| p >= token) {
            return Err(invalid("invalid component dictionary order"));
        }
        previous_token = Some(token);
        previous = end;
    }
    if previous != d.token_bytes {
        return Err(invalid("invalid component dictionary size"));
    }
    let labels = read_packed(input, d.nodes as usize, label)?;
    let child_ends = read_packed(input, d.nodes as usize, child_end)?;
    let terminals = read_bytes(input, (d.nodes as usize).div_ceil(8))?;
    if terminals[0] & 1 != 0
        || labels[0] != 0
        || labels.iter().skip(1).any(|&v| v >= d.tokens)
        || terminals
            .iter()
            .map(|&v| v.count_ones() as usize)
            .sum::<usize>()
            != d.keys as usize
        || (!d.nodes.is_multiple_of(8) && terminals.last().unwrap() >> (d.nodes % 8) != 0)
    {
        return Err(invalid("invalid trie labels or terminal bits"));
    }
    let posting_ends = read_packed(input, d.keys as usize, posting_end)?;
    super::validate_ends(posting_ends.iter().copied(), d.postings as usize)?;
    let postings = read_packed(input, d.postings as usize, word_width)?;
    if postings.iter().any(|&id| id as usize >= word_count) {
        return Err(invalid("invalid trie posting ID"));
    }
    let mut parents = vec![0; d.nodes as usize];
    previous = 0;
    for (parent, &end) in child_ends.iter().enumerate() {
        if end < previous || end >= d.nodes || (end > previous && previous < parent as u32) {
            return Err(invalid("invalid trie child range"));
        }
        let children = previous as usize + 1..end as usize + 1;
        if labels[children.clone()]
            .windows(2)
            .any(|pair| pair[0] >= pair[1])
        {
            return Err(invalid("invalid trie child label order"));
        }
        parents[children].fill(parent as u32);
        previous = end;
    }
    if previous != d.nodes - 1 {
        return Err(invalid("unreachable trie nodes"));
    }
    let mut terminal = 0;
    let mut posting_start = 0;
    let mut key_bytes = 0_usize;
    let mut path = Vec::new();
    let mut key = Vec::new();
    for i in 1..d.nodes as usize {
        if terminals[i / 8] & (1 << (i % 8)) == 0 {
            continue;
        }
        path.clear();
        key.clear();
        let mut node = i;
        while node != 0 {
            path.push(labels[node]);
            node = parents[node] as usize;
        }
        for (part, &token) in path.iter().rev().enumerate() {
            if part != 0 {
                key.push(b'\'');
            }
            let end = token_ends[token as usize];
            let start = token.checked_sub(1).map_or(0, |p| token_ends[p as usize]);
            key.extend_from_slice(&token_bytes[start as usize..end as usize]);
            if key.len() > d.key_bytes as usize {
                return Err(invalid("trie key exceeds declared size"));
            }
        }
        key_bytes = key_bytes
            .checked_add(key.len())
            .ok_or_else(|| invalid("trie key size overflow"))?;
        if key.is_empty() || key_bytes > d.key_bytes as usize {
            return Err(invalid("invalid trie key size"));
        }
        let posting_end = posting_ends[terminal] as usize;
        let ids = &postings[posting_start..posting_end];
        if ids.windows(2).any(|pair| pair[0] >= pair[1]) {
            return Err(invalid("invalid trie posting order"));
        }
        index
            .push((IndexId(d.index), &key), Postings::new(ids, &[]))
            .map_err(io::Error::other)?;
        terminal += 1;
        posting_start = posting_end;
    }
    if key_bytes != d.key_bytes as usize {
        return Err(invalid("trie key bytes do not match directory"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> Vec<u8> {
        let mut lexicon = Lexicon::new();
        let first = lexicon
            .add_reading(IndexId(0), b"ni'hao", "你好", 300)
            .unwrap();
        lexicon
            .add_reading(IndexId(0), b"ni'men", "你们", 100)
            .unwrap();
        lexicon.add_key(IndexId(1), b"hello", first).unwrap();
        lexicon.compact().unwrap();
        let mut bytes = Vec::new();
        Plan::new(&lexicon)
            .unwrap()
            .write(&lexicon, &mut bytes)
            .unwrap();
        bytes
    }

    #[test]
    fn truncated_and_mutated_compact_files_never_panic() {
        let original = fixture();
        for length in 0..original.len() {
            assert!(super::super::decode(&original[..length], length as u64).is_err());
        }
        for offset in 8..original.len() {
            for replacement in [0, 1, 0x7f, 0xff] {
                let mut bytes = original.clone();
                bytes[offset] = replacement;
                // Some mutations are valid count/text changes. Every accepted snapshot must
                // remain encodable and reproduce every exposed word and lookup association.
                if let Ok(lexicon) = super::super::decode(bytes.as_slice(), bytes.len() as u64) {
                    let mut output = Vec::new();
                    Plan::new(&lexicon)
                        .unwrap()
                        .write(&lexicon, &mut output)
                        .unwrap();
                    let reopened =
                        super::super::decode(output.as_slice(), output.len() as u64).unwrap();
                    assert_eq!(
                        lexicon.words().collect::<Vec<_>>(),
                        reopened.words().collect::<Vec<_>>()
                    );
                    assert_eq!(
                        lexicon.lookup_keys().collect::<Vec<_>>(),
                        reopened.lookup_keys().collect::<Vec<_>>()
                    );
                }
            }
        }
    }

    #[test]
    fn invalid_flags_widths_counts_and_root_terminal_are_rejected() {
        let original = fixture();
        for offset in [8, 16, 20, 24, 28, 32, 33, 34, 35, 36, 40 + 24] {
            let mut bytes = original.clone();
            bytes[offset] = 0xff;
            assert!(
                super::super::decode(bytes.as_slice(), bytes.len() as u64).is_err(),
                "offset {offset}"
            );
        }
        let mut bytes = original.clone();
        let first = Directory::read(&mut &bytes[40..]).unwrap();
        let words = u32::from_le_bytes(bytes[8..12].try_into().unwrap()) as usize;
        let text = u32::from_le_bytes(bytes[12..16].try_into().unwrap()) as usize;
        let partitions = u32::from_le_bytes(bytes[16..20].try_into().unwrap()) as usize;
        let word_widths = bytes[32..36].iter().map(|&w| w as usize).sum::<usize>();
        let bit_offset = 40
            + 32 * partitions
            + words * word_widths
            + text
            + first.tokens as usize * first.widths[0] as usize
            + first.token_bytes as usize
            + first.nodes as usize * (first.widths[1] + first.widths[2]) as usize;
        bytes[bit_offset] |= 1;
        assert!(super::super::decode(bytes.as_slice(), bytes.len() as u64).is_err());
    }
}
