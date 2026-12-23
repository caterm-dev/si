//! Append-only public IDs, independent of the dense ordinal of this Main build.
//! The registry stores a permutation only when necessary. Retired identities
//! are resolvable by old profiles but do not enter the active Main vocabulary.
use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::Path;
use std::sync::Arc;

use si_lexicon::{IndexId, Lexicon, Reading, Word, WordId};

pub(super) const USER: u32 = 1 << 31;
pub(super) const APP: u32 = USER | (1 << 30);

pub(super) fn invalid() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "invalid or incompatible SI word IDs",
    )
}

pub(super) fn checksum(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf29ce484222325, |h, &b| {
        (h ^ b as u64).wrapping_mul(0x100000001b3)
    })
}

pub(super) struct Bytes<'a>(pub &'a [u8]);
impl<'a> Bytes<'a> {
    pub fn take(&mut self, n: usize) -> io::Result<&'a [u8]> {
        let (data, rest) = self.0.split_at_checked(n).ok_or_else(invalid)?;
        self.0 = rest;
        Ok(data)
    }
    pub fn u32(&mut self) -> io::Result<u32> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap()))
    }
    pub fn u64(&mut self) -> io::Result<u64> {
        Ok(u64::from_le_bytes(self.take(8)?.try_into().unwrap()))
    }
    pub fn field(&mut self) -> io::Result<&'a [u8]> {
        let len = self.u32()? as usize;
        self.take(len)
    }
    pub fn identity(&mut self) -> io::Result<(&'a str, Option<Reading<'a>>)> {
        let text = std::str::from_utf8(self.field()?).map_err(|_| invalid())?;
        let index = IndexId(self.u32()?);
        let key = self.field()?;
        if text.is_empty() || (key.is_empty() && index.0 != 0) {
            return Err(invalid());
        }
        Ok((text, (!key.is_empty()).then_some(Reading { index, key })))
    }
}

pub(super) fn field(bytes: &mut Vec<u8>, data: &[u8]) {
    bytes.extend_from_slice(&(data.len() as u32).to_le_bytes());
    bytes.extend_from_slice(data);
}

pub(super) fn identity(bytes: &mut Vec<u8>, word: Word<'_>) {
    field(bytes, word.text.as_bytes());
    bytes.extend_from_slice(&word.reading.map_or(0, |r| r.index.0).to_le_bytes());
    field(bytes, word.reading.map_or(&[], |r| r.key));
}

pub(super) struct Registry {
    pub base: Arc<Lexicon>,
    pub namespace: u64,
    // Empty for the common case where stable and physical order coincide.
    forward: Vec<u32>,
    inverse: Vec<u32>,
    retired: BTreeMap<u32, Vec<u8>>,
}

pub(super) fn read(path: &Path) -> io::Result<Vec<u8>> {
    let path = path.with_extension("siids");
    match fs::read(path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Vec::new()),
        Ok(data) if data.is_empty() => Err(invalid()),
        result => result,
    }
}

impl Registry {
    pub fn load(base: &Arc<Lexicon>, data: &[u8], full: bool) -> io::Result<Option<Arc<Self>>> {
        if data.is_empty() {
            return Ok(None);
        }
        let mut reader = Bytes(data);
        if reader.take(8)? != b"SIIDS\0\x01\0" || reader.u64()? != checksum(reader.0) {
            return Err(invalid());
        }
        let namespace = reader.u64()?;
        let order = reader.u64()?;
        let count = reader.u32()? as usize;
        let total = reader.u32()? as usize;
        let mapped = reader.u32()?;
        if count != base.len()
            || total < count
            || total > USER as usize
            || mapped > 1
            || total - count > reader.0.len() / 17
            || (mapped == 1 && count > reader.0.len() / 4)
            || (full && order != si_gram::lexicon_identity(base))
        {
            return Err(invalid());
        }
        let mut registry = Self {
            base: Arc::clone(base),
            namespace,
            forward: Vec::new(),
            inverse: Vec::new(),
            retired: BTreeMap::new(),
        };
        if mapped == 1 {
            registry.inverse = vec![u32::MAX; total];
            for dense in 0..count {
                let public = reader.u32()?;
                let slot = registry
                    .inverse
                    .get_mut(public as usize)
                    .ok_or_else(invalid)?;
                if *slot != u32::MAX {
                    return Err(invalid());
                }
                *slot = dense as u32;
                registry.forward.push(public);
            }
        }
        for _ in count..total {
            let id = reader.u32()?;
            if id as usize >= total || registry.active(id).is_some() {
                return Err(invalid());
            }
            let start = reader.0;
            let (text, reading) = reader.identity()?;
            if full && find(base, text, reading).is_some() {
                return Err(invalid());
            }
            let bytes = &start[..start.len() - reader.0.len()];
            if registry.retired.insert(id, bytes.to_vec()).is_some() {
                return Err(invalid());
            }
        }
        if !reader.0.is_empty() {
            return Err(invalid());
        }
        Ok(Some(Arc::new(registry)))
    }

    pub fn stable(&self, id: WordId) -> u32 {
        self.forward.get(id.0 as usize).copied().unwrap_or(id.0)
    }

    pub fn active(&self, id: u32) -> Option<WordId> {
        let dense = self.inverse.get(id as usize).copied().unwrap_or(id);
        ((dense as usize) < self.base.len()).then_some(WordId(dense))
    }

    pub fn resolve(&self, id: u32) -> io::Result<(&str, Option<Reading<'_>>)> {
        if let Some(word) = self.active(id).and_then(|id| self.base.word(id)) {
            return Ok((word.text, word.reading));
        }
        Bytes(self.retired.get(&id).ok_or_else(invalid)?).identity()
    }
}

pub(super) fn find(lexicon: &Lexicon, text: &str, reading: Option<Reading<'_>>) -> Option<WordId> {
    lexicon
        .words_for_text(text)
        .find(|w| w.reading == reading)
        .map(|w| w.id)
}

/// Create a new, never-overwritten registry. Supply the previous Main and its
/// sibling .siids for every release after the initial namespace is established.
pub fn build_word_ids(main: &Path, output: &Path, previous: Option<&Path>) -> io::Result<()> {
    let base = Lexicon::open(main)?;
    write(&base, output, previous)
}

fn write(base: &Lexicon, output: &Path, previous: Option<&Path>) -> io::Result<()> {
    if base.len() > USER as usize {
        return Err(invalid());
    }
    let order = si_gram::lexicon_identity(base);
    let mut retired = BTreeMap::new();
    let mut ids = vec![u32::MAX; base.len()];
    let mut namespace = order;
    let mut next = 0;
    if let Some(path) = previous {
        let old = Arc::new(Lexicon::open(path)?);
        let registry = Registry::load(&old, &read(path)?, true)?.ok_or_else(invalid)?;
        namespace = registry.namespace;
        next = (old.len() + registry.retired.len()) as u32;
        for id in 0..next {
            let (text, reading) = registry.resolve(id)?;
            let same = registry.active(id).filter(|&dense| {
                base.word(dense)
                    .is_some_and(|w| w.text == text && w.reading == reading)
            });
            if let Some(dense) = same.or_else(|| find(base, text, reading)) {
                let slot = &mut ids[dense.0 as usize];
                if *slot != u32::MAX {
                    return Err(invalid());
                }
                *slot = id;
            } else {
                let mut bytes = Vec::new();
                identity(
                    &mut bytes,
                    Word {
                        id: WordId(id),
                        text,
                        count: 0,
                        reading,
                    },
                );
                retired.insert(id, bytes);
            }
        }
    }
    for id in &mut ids {
        if *id == u32::MAX {
            if next >= USER {
                return Err(invalid());
            }
            *id = next;
            next += 1;
        }
    }
    let mapped = ids.iter().enumerate().any(|(i, &id)| i != id as usize);
    let mut bytes = Vec::new();
    bytes.extend_from_slice(&namespace.to_le_bytes());
    bytes.extend_from_slice(&order.to_le_bytes());
    for value in [base.len() as u32, next, mapped as u32] {
        bytes.extend_from_slice(&value.to_le_bytes());
    }
    if mapped {
        for id in ids {
            bytes.extend_from_slice(&id.to_le_bytes());
        }
    }
    for (id, value) in retired {
        bytes.extend_from_slice(&id.to_le_bytes());
        bytes.extend_from_slice(&value);
    }
    let mut file = File::create_new(output)?;
    file.write_all(b"SIIDS\0\x01\0")?;
    file.write_all(&checksum(&bytes).to_le_bytes())?;
    file.write_all(&bytes)?;
    file.sync_all()
}

/// The caller holds the lexicon writer lock. A crash between the two renames
/// leaves the fully synced registry next to the new lexicon for recovery.
pub(super) fn save(lexicon: &mut Lexicon, path: &Path) -> io::Result<()> {
    let target = path.with_extension("siids");
    if !target.try_exists()? {
        return lexicon.save(path);
    }
    let staged = path.with_extension("siids.next");
    write(lexicon, &staged, Some(path))?;
    if let Err(e) = lexicon.save(path) {
        let _ = fs::remove_file(staged);
        return Err(e);
    }
    fs::rename(staged, target)
}

pub(super) fn recover(path: &Path) -> io::Result<()> {
    let staged = path.with_extension("siids.next");
    if !staged.try_exists()? {
        return Ok(());
    }
    if !fs::symlink_metadata(&staged)?.is_file() {
        return Err(invalid());
    }
    let base = Arc::new(Lexicon::open(path)?);
    let live = read(path)?;
    if live.is_empty() {
        return Err(invalid());
    }
    if Registry::load(&base, &live, true).is_ok() {
        // Interrupted before the lexicon was replaced. The live pair is intact.
        return fs::remove_file(staged);
    }
    let data = fs::read(&staged)?;
    Registry::load(&base, &data, true)?.ok_or_else(invalid)?;
    if data.get(16..24) != live.get(16..24) {
        return Err(invalid());
    }
    fs::rename(staged, path.with_extension("siids"))
}

pub(super) fn stage(lexicon: &Lexicon, path: &Path, staged: &Path) -> io::Result<()> {
    if path.with_extension("siids").try_exists()? {
        write(lexicon, staged, Some(path))?;
    }
    Ok(())
}
