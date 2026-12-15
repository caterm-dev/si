mod compact;

use std::ffi::OsString;
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufReader, BufWriter, Read, Write};
use std::num::NonZeroU64;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use crate::{BigramModel, GramModel, GramSizes, MAX_ORDER, Table};

const MAGIC_V4: &[u8; 8] = b"SIGRAM\x04\0";
const SURFACE_MAGIC_V4: &[u8; 8] = b"SIGRAM\x04\x01";
const MAGIC_V3: &[u8; 8] = b"SIGRAM\x03\0";
const SURFACE_MAGIC_V3: &[u8; 8] = b"SIGRAM\x03\x01";
const MAGIC_V2: &[u8; 8] = b"SIGRAM\x02\0";
const MAGIC_V1: &[u8; 8] = b"SIGRAM\x01\0";
const PREFIX_BYTES: u64 = 16;
const LEGACY_MAX_ORDER: usize = 4;
static NEXT_TEMP: AtomicU64 = AtomicU64::new(0);

pub(crate) fn open(path: &Path) -> io::Result<GramModel> {
    let (mut reader, header) = open_header(path)?;
    Ok(GramModel {
        word_order: header.word_order,
        legacy_word_order: header.legacy_word_order,
        surface_tokens: header.surface_tokens,
        bigrams: read_model_table(&mut reader, &header)?,
        trigrams: read_model_table(&mut reader, &header)?,
        fourgrams: read_model_table(&mut reader, &header)?,
        fivegrams: read_model_table(&mut reader, &header)?,
    })
}

pub(crate) fn open_bigrams(path: &Path) -> io::Result<BigramModel> {
    let (mut reader, header) = open_header(path)?;
    Ok(BigramModel {
        word_order: header.word_order,
        legacy_word_order: header.legacy_word_order,
        surface_tokens: header.surface_tokens,
        bigrams: read_model_table(&mut reader, &header)?,
    })
}

struct Header {
    word_order: Option<NonZeroU64>,
    legacy_word_order: bool,
    surface_tokens: bool,
    sizes: GramSizes,
    compact: Option<Vec<compact::Section>>,
}

fn open_header(path: &Path) -> io::Result<(BufReader<File>, Header)> {
    let file = File::open(path)?;
    let size = file.metadata()?.len();
    let mut reader = BufReader::new(file);
    if size < PREFIX_BYTES {
        return Err(invalid("unsupported gram file header"));
    }
    let magic = read_array(&mut reader)?;
    if &magic == compact::MAGIC {
        let header = compact::header(&mut reader, size)?;
        return Ok((reader, header));
    }
    let word_order = match &magic {
        MAGIC_V3 | SURFACE_MAGIC_V3 | MAGIC_V2 | MAGIC_V4 | SURFACE_MAGIC_V4 => {
            NonZeroU64::new(u64::from_le_bytes(read_array(&mut reader)?))
        }
        MAGIC_V1 => {
            // Version 1 stored a caller-assigned dictionary number here.
            let _: [u8; 8] = read_array(&mut reader)?;
            None
        }
        _ => return Err(invalid("unsupported gram file header")),
    };
    let (header_prefix, highest) = if matches!(&magic, MAGIC_V4 | SURFACE_MAGIC_V4) {
        let highest = u32::from_le_bytes(read_array(&mut reader)?) as usize;
        if !(2..=MAX_ORDER).contains(&highest) {
            return Err(invalid("unsupported gram order"));
        }
        (PREFIX_BYTES + 4, highest)
    } else {
        (PREFIX_BYTES, LEGACY_MAX_ORDER)
    };
    let mut expected = header_prefix + 4 * (highest - 1) as u64;
    if size < expected {
        return Err(invalid("truncated gram header"));
    }
    let mut sizes = GramSizes::default();
    for (order, slot) in (2..=highest).zip(&mut sizes) {
        let len = u32::from_le_bytes(read_array(&mut reader)?);
        *slot = len as usize;
        expected += (4 * order + 8) as u64 * u64::from(len);
    }
    if size != expected {
        return Err(invalid("gram row counts do not match file size"));
    }

    Ok((
        reader,
        Header {
            word_order,
            legacy_word_order: &magic == MAGIC_V2,
            surface_tokens: matches!(&magic, SURFACE_MAGIC_V3 | SURFACE_MAGIC_V4),
            sizes,
            compact: None,
        },
    ))
}

fn read_model_table<const N: usize>(
    reader: &mut impl Read,
    header: &Header,
) -> io::Result<Table<N>> {
    if let Some(sections) = &header.compact {
        compact::read_table(reader, sections.get(N - 2))
    } else {
        read_table(reader, header.sizes[N - 2])
    }
}

fn read_table<const N: usize>(reader: &mut impl Read, len: usize) -> io::Result<Table<N>> {
    let mut keys = Vec::new();
    keys.try_reserve_exact(len).map_err(io::Error::other)?;
    for _ in 0..len {
        let mut key = [0; N];
        for ordinal in &mut key {
            *ordinal = u32::from_le_bytes(read_array(reader)?);
        }
        if keys.last().is_some_and(|previous| *previous >= key) {
            return Err(invalid("gram keys are unsorted or repeated"));
        }
        keys.push(key);
    }

    let mut counts = Vec::new();
    counts.try_reserve_exact(len).map_err(io::Error::other)?;
    for _ in 0..len {
        let count = u64::from_le_bytes(read_array(reader)?);
        if count == 0 {
            return Err(invalid("stored gram counts must be positive"));
        }
        counts.push(count);
    }
    Table::from_sorted(keys, counts).map_err(io::Error::other)
}

fn read_array<const N: usize>(reader: &mut impl Read) -> io::Result<[u8; N]> {
    let mut bytes = [0; N];
    reader.read_exact(&mut bytes)?;
    Ok(bytes)
}

fn invalid(message: &'static str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, message)
}

pub(super) fn serialized_size(model: &GramModel) -> u64 {
    compact::size(model)
}

pub(crate) fn save(model: &GramModel, path: &Path) -> io::Result<()> {
    let (temporary, file) = create_temporary(path)?;
    let result = (|| {
        let mut writer = BufWriter::new(file);
        compact::write(model, &mut writer)?;
        writer.flush()?;
        writer.get_ref().sync_all()?;
        drop(writer);
        fs::rename(&temporary, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(temporary);
    }
    result
}

fn create_temporary(path: &Path) -> io::Result<(PathBuf, File)> {
    let name = path
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "missing gram filename"))?;
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    loop {
        let sequence = NEXT_TEMP.fetch_add(1, Ordering::Relaxed);
        let mut filename = OsString::from(".");
        filename.push(name);
        filename.push(format!(".{}.{sequence}.tmp", std::process::id()));
        let temporary = path.with_file_name(filename);
        match options.open(&temporary) {
            Ok(file) => return Ok((temporary, file)),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error),
        }
    }
}
