//! A profile's dense row order stays local to its atomic snapshot. On disk each
//! row and the gram code dictionary use the same public ID. Only identities
//! absent from Main and explicit extra lookup aliases need their own bytes.
use super::super::word_ids::{
    self, APP, Bytes, Registry, USER, checksum, field, identity, invalid,
};
use super::snapshot::private_file;
use si_gram::GramModel;
use si_lexicon::{IndexId, Lexicon, WordId};
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::Path;
use std::sync::Arc;

#[derive(Default, Clone)]
pub(super) struct Binding {
    pub registry: Option<Arc<Registry>>,
    pub app: bool,
}

struct Encoded {
    bytes: Vec<u8>,
    ids: Vec<u32>,
}

impl Binding {
    fn partition(&self) -> u32 {
        if self.app { APP } else { USER }
    }

    fn magic(&self) -> &'static [u8; 8] {
        if self.app {
            b"SILEX\0\x05A"
        } else {
            b"SILEX\0\x05U"
        }
    }

    fn encode(&self, lex: &Lexicon, registry: &Registry) -> io::Result<Encoded> {
        let mut ids = Vec::with_capacity(lex.len());
        let mut bytes = self.magic().to_vec();
        bytes.extend_from_slice(&registry.namespace.to_le_bytes());
        bytes.extend_from_slice(&si_gram::lexicon_identity(lex).to_le_bytes());
        bytes.extend_from_slice(&(lex.len() as u32).to_le_bytes());
        let mut local = 0;
        for word in lex.words() {
            let dense = lex
                .shared_word_id(word.id, &registry.base)
                .or_else(|| word_ids::find(&registry.base, word.text, word.reading));
            let id = if let Some(dense) = dense {
                registry.stable(dense)
            } else {
                if local >= 1 << 30 {
                    return Err(invalid());
                }
                local += 1;
                self.partition() | (local - 1)
            };
            ids.push(id);
            bytes.extend_from_slice(&id.to_le_bytes());
            if word.count < 255 {
                bytes.push(word.count as u8);
            } else {
                bytes.push(255);
                bytes.extend_from_slice(&word.count.to_le_bytes());
            }
            if id >= USER {
                identity(&mut bytes, word);
            }
        }
        for (key, id) in lex.lookup_keys() {
            if lex.word(id).unwrap().reading != Some(key) {
                bytes.extend_from_slice(&id.0.to_le_bytes());
                bytes.extend_from_slice(&key.index.0.to_le_bytes());
                field(&mut bytes, key.key);
            }
        }
        Ok(Encoded { bytes, ids })
    }

    /// Includes the gram dictionary so the existing pruning policy can account
    /// for all word-dependent bytes before budgeting the compressed gram rows.
    pub fn size(&self, lex: &mut Lexicon) -> io::Result<u64> {
        let Some(registry) = &self.registry else {
            return lex.serialized_size().map_err(io::Error::other);
        };
        let encoded = self.encode(lex, registry)?;
        Ok(encoded.bytes.len() as u64 + 8 + GramModel::profile_overhead(lex.len()))
    }

    pub fn save(
        &self,
        lex: &mut Lexicon,
        grams: &mut GramModel,
        words: &Path,
        counts: &Path,
    ) -> io::Result<()> {
        grams.bind_lexicon(lex)?;
        let Some(registry) = &self.registry else {
            lex.save(words)?;
            return grams.save(counts);
        };
        let encoded = self.encode(lex, registry)?;
        let tag = checksum(&encoded.bytes);
        let mut file = private_file(words)?;
        file.write_all(&encoded.bytes)?;
        file.write_all(&tag.to_le_bytes())?;
        file.sync_all()?;
        grams.save_profile(counts, tag, &encoded.ids)
    }

    pub fn open(&self, words: &Path, counts: &Path) -> io::Result<(Lexicon, GramModel)> {
        let mut magic = [0; 8];
        File::open(words)?.read_exact(&mut magic)?;
        if &magic != self.magic() {
            let lex = Lexicon::open(words)?;
            let grams = super::super::open_compatible_grams(counts, &lex)?;
            return Ok((lex, grams));
        }
        let registry = self.registry.as_ref().ok_or_else(|| {
            io::Error::new(
                io::ErrorKind::InvalidData,
                "linked profile requires its registered Main lexicon",
            )
        })?;
        let bytes = fs::read(words)?;
        let (bytes, tail) = bytes.split_last_chunk::<8>().ok_or_else(invalid)?;
        let tag = u64::from_le_bytes(*tail);
        let mut reader = Bytes(bytes);
        if checksum(bytes) != tag
            || reader.take(8)? != self.magic()
            || reader.u64()? != registry.namespace
        {
            return Err(invalid());
        }
        let order = reader.u64()?;
        let count = reader.u32()? as usize;
        if count > reader.0.len() / 5 {
            return Err(invalid());
        }
        let mut lex = Lexicon::new();
        let mut ids = Vec::with_capacity(count);
        let mut local = 0;
        for ordinal in 0..count {
            let id = reader.u32()?;
            ids.push(id);
            let weight = match reader.take(1)?[0] {
                255 => reader.u64()?,
                n => n as u64,
            };
            if let Some(source) = registry.active(id) {
                lex.restore_shared(&registry.base, source, weight)
                    .map_err(|_| invalid())?;
                continue;
            }
            let (text, reading) = if id < USER {
                registry.resolve(id)?
            } else {
                if id != self.partition() | local || local >= 1 << 30 {
                    return Err(invalid());
                }
                local += 1;
                reader.identity()?
            };
            lex.restore_word(WordId(ordinal as u32), text, weight, reading)
                .map_err(|_| invalid())?;
        }
        while !reader.0.is_empty() {
            let id = WordId(reader.u32()?);
            let index = IndexId(reader.u32()?);
            let key = reader.field()?;
            if !lex.add_key(index, key, id).map_err(|_| invalid())? {
                return Err(invalid());
            }
        }
        lex.finish_profile().map_err(|_| invalid())?;
        if si_gram::lexicon_identity(&lex) != order {
            return Err(invalid());
        }
        let grams = GramModel::open_profile(counts, tag, &ids)?;
        grams.check_lexicon(&lex)?;
        Ok((lex, grams))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::resources::{EngineResources, build_word_ids, pruning::prune_with};
    use si_gram::GramBuilder;

    #[test]
    fn linked_profiles_preserve_aliases_local_partitions_and_exact_pruning_budget() -> io::Result<()>
    {
        let dir = std::env::temp_dir().join(format!("si-linked-{}", std::process::id()));
        fs::create_dir(&dir)?;
        let main = dir.join("main.silex");
        let mut base = Lexicon::new();
        base.add_reading(IndexId(0), b"hang", "行", 10)?;
        base.add_reading(IndexId(0), b"xing", "行", 50)?;
        base.save(&main)?;
        build_word_ids(&main, &main.with_extension("siids"), None)?;
        let resources = EngineResources::open(&main, None)?;
        for app in [false, true] {
            let link = Binding {
                registry: resources.registry.clone(),
                app,
            };
            let prefix = if app { "app" } else { "user" };
            let words = dir.join(format!("{prefix}.silex"));
            let counts = dir.join(format!("{prefix}.sigram"));
            let mut lex = Lexicon::new();
            let first = lex.add_reading(IndexId(0), b"xing", "行", 300)?;
            let new = lex.add_reading(IndexId(0), b"jia", "甲", 1)?;
            lex.add_key(IndexId(0), b"xx", first)?;
            let last = lex.add_reading(IndexId(0), b"hang", "行", u64::MAX)?;
            let mut builder = GramBuilder::new();
            builder.add(&[last, new, first], 27).unwrap();
            let mut grams = builder.finish().unwrap();
            let size = link.size(&mut lex)? + grams.serialized_size();
            link.save(&mut lex, &mut grams, &words, &counts)?;
            assert_eq!(
                size,
                fs::metadata(&words)?.len() + fs::metadata(&counts)?.len()
            );
            let mut codes = fs::read(&counts)?;
            assert_eq!(
                u32::from_le_bytes(codes[24..28].try_into().unwrap()),
                if app { APP } else { USER }
            );
            let (mut loaded, mut grams) = link.open(&words, &counts)?;
            assert!(loaded.words().eq(lex.words()));
            assert!(loaded.lookup_keys().eq(lex.lookup_keys()));
            assert_eq!(grams.count(&[last, new, first]), Some(27));
            assert_eq!(
                loaded.shared_word_id(first, resources.lexicon()),
                Some(WordId(1))
            );
            assert_eq!(loaded.shared_word_id(new, resources.lexicon()), None);
            assert_eq!(
                loaded.shared_word_id(last, resources.lexicon()),
                Some(WordId(0))
            );
            let report = prune_with(&mut loaded, &mut grams, size - 1, |lex| link.size(lex))?;
            assert_eq!((report.removed_grams, report.removed_words), (1, 0));
            let report = prune_with(&mut loaded, &mut grams, report.bytes - 1, |lex| {
                link.size(lex)
            })?;
            assert_eq!(report.removed_words, 1);
            assert_eq!(loaded.exact(IndexId(0), b"xx").next().unwrap().count, 300);
            codes[24] ^= 1;
            fs::write(&counts, codes)?;
            assert!(link.open(&words, &counts).is_err());
        }
        fs::remove_dir_all(dir)
    }
}
