//! Build-local, little-endian array cache. Only immutable app resources may be
//! mapped. The editable dictionary and gram formats remain independent of this.
use std::fs::File;
use std::hash::{DefaultHasher, Hasher};
use std::io::{self, Read, Write};
use std::ops::Deref;
use std::path::Path;
use std::sync::Arc;

const MAGIC: &[u8; 8] = b"SIINDEX\x04";
const HEADER: usize = 56;

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "invalid SI runtime index")
}

// This cache is built with the same toolchain as its reader. These fingerprints
// detect stale or damaged resources, and are independent of bundle signing.
fn fingerprint(path: &Path) -> io::Result<u64> {
    let mut file = File::open(path)?;
    let mut hash = DefaultHasher::new();
    let mut left = file.metadata()?.len();
    let mut block = [0; 16384];
    while left > 0 {
        let n = left.min(block.len() as u64) as usize;
        file.read_exact(&mut block[..n])?;
        hash.write(&block[..n]);
        left -= n as u64;
    }
    Ok(hash.finish())
}

#[cfg(unix)]
struct Mapping {
    ptr: std::ptr::NonNull<u8>,
    len: usize,
}

// SAFETY: the mapping is read-only and remains live until its last owner drops.
#[cfg(unix)]
unsafe impl Send for Mapping {}
#[cfg(unix)]
unsafe impl Sync for Mapping {}

#[cfg(unix)]
impl Mapping {
    unsafe fn open(path: &Path) -> io::Result<Self> {
        use std::os::fd::AsRawFd;
        let file = File::open(path)?;
        let meta = file.metadata()?;
        if !meta.is_file() || !(HEADER as u64..=isize::MAX as u64).contains(&meta.len()) {
            return Err(invalid());
        }
        let len = meta.len() as usize;
        // SAFETY: a live file descriptor, with the caller guaranteeing immutability.
        let address = unsafe {
            libc::mmap(
                std::ptr::null_mut(),
                len,
                libc::PROT_READ,
                libc::MAP_PRIVATE,
                file.as_raw_fd(),
                0,
            )
        };
        if address == libc::MAP_FAILED {
            return Err(io::Error::last_os_error());
        }
        let Some(ptr) = std::ptr::NonNull::new(address.cast()) else {
            unsafe { libc::munmap(address, len) };
            return Err(invalid());
        };
        let mapping = Self { ptr, len };
        #[cfg(target_os = "macos")]
        mapping.advise_search(&file);
        Ok(mapping)
    }

    // Ask for the contiguous search data while fingerprints are checked.
    // macOS may ignore this hint. It never locks pages or changes the result.
    #[cfg(target_os = "macos")]
    fn advise_search(&self, file: &File) {
        use std::os::fd::AsRawFd;
        let data = self.bytes();
        if &data[..8] != MAGIC {
            return;
        }
        let hot = u64::from_le_bytes(data[32..40].try_into().unwrap());
        let search = u64::from_le_bytes(data[48..56].try_into().unwrap());
        let Some(start) = (HEADER as u64).checked_add(hot) else {
            return;
        };
        let Some(end) = start
            .checked_add(search)
            .filter(|&v| v <= data.len() as u64)
        else {
            return;
        };
        const CHUNK: usize = 1024 * 1024;
        for pos in (start..end).step_by(CHUNK) {
            let hint = libc::radvisory {
                ra_offset: pos as libc::off_t,
                ra_count: (end - pos).min(CHUNK as u64) as libc::c_int,
            };
            // SAFETY: a valid open descriptor and initialized advisory struct.
            unsafe {
                libc::fcntl(file.as_raw_fd(), libc::F_RDADVISE, &hint);
            }
        }
    }

    fn bytes(&self) -> &[u8] {
        // SAFETY: the exact live range of this immutable mapping.
        unsafe { std::slice::from_raw_parts(self.ptr.as_ptr(), self.len) }
    }
}

#[cfg(unix)]
impl Drop for Mapping {
    fn drop(&mut self) {
        // SAFETY: this is the sole owner of the original mapped range.
        unsafe { libc::munmap(self.ptr.as_ptr().cast(), self.len) };
    }
}

#[cfg(not(unix))]
struct Mapping(Vec<u8>);
#[cfg(not(unix))]
impl Mapping {
    unsafe fn open(_: &Path) -> io::Result<Self> {
        Err(io::ErrorKind::Unsupported.into())
    }
    fn bytes(&self) -> &[u8] {
        &self.0
    }
}

/// # Safety
/// Elements must have a fixed, padding-free layout, no invalid bit patterns,
/// no pointers or interior mutability, nonzero size and alignment at most 8.
pub unsafe trait Element: Copy + Send + Sync + 'static {}
unsafe impl Element for u8 {}
unsafe impl Element for u32 {}
unsafe impl Element for u64 {}
// IEEE 754 binary64 has no padding or invalid bit patterns.
unsafe impl Element for f64 {}

/// Mapped arrays become private vectors only on explicit mutation.
pub struct Array<T>(Storage<T>);
enum Storage<T> {
    Owned(Vec<T>),
    Mapped {
        // Keep the already validated slice next to its owner. Lookups need
        // neither an extra indirection through Arc nor an offset calculation.
        slice: std::ptr::NonNull<[T]>,
        _map: Arc<StorageBytes>,
    },
}

// SAFETY: the pointer only addresses immutable, validated elements in the
// retained mapping. Owned vectors have the same Send/Sync bounds.
unsafe impl<T: Element> Send for Array<T> {}
unsafe impl<T: Element> Sync for Array<T> {}

impl<T> Default for Array<T> {
    fn default() -> Self {
        Vec::new().into()
    }
}
impl<T> From<Vec<T>> for Array<T> {
    fn from(value: Vec<T>) -> Self {
        Self(Storage::Owned(value))
    }
}
impl<T: Element> Deref for Array<T> {
    type Target = [T];
    #[inline]
    fn deref(&self) -> &[T] {
        match &self.0 {
            Storage::Owned(vec) => vec,
            // SAFETY: Reader checked alignment and extent. The mapping
            // lives at least as long as this borrow of the array.
            Storage::Mapped { slice, .. } => unsafe { slice.as_ref() },
        }
    }
}
impl<T: Element> Array<T> {
    pub fn make_mut(&mut self) -> &mut Vec<T> {
        if let Storage::Mapped { .. } = self.0 {
            *self = self.to_vec().into();
        }
        let Storage::Owned(vec) = &mut self.0 else {
            unreachable!()
        };
        vec
    }
}

#[derive(Default)]
pub struct Writer {
    hot: Vec<u8>,
    search: Vec<u8>,
    cold: Vec<u8>,
}
fn append<T: Element>(buffer: &mut Vec<u8>, items: &[T]) {
    // SAFETY: Element excludes padding and invalid byte representations.
    let bytes = unsafe { std::slice::from_raw_parts(items.as_ptr().cast(), size_of_val(items)) };
    buffer.extend_from_slice(bytes);
    buffer.resize(buffer.len().next_multiple_of(8), 0);
}

impl Writer {
    pub fn array<T: Element>(&mut self, items: &[T]) {
        self.hot
            .extend_from_slice(&(items.len() as u64).to_le_bytes());
        append(&mut self.hot, items);
    }
    /// Frequently traversed by short prefixes. Read ahead without making
    /// the pages resident in the process until they are actually used.
    pub fn search_array<T: Element>(&mut self, items: &[T]) {
        self.hot
            .extend_from_slice(&(items.len() as u64).to_le_bytes());
        append(&mut self.search, items);
    }
    pub fn cold_array<T: Element>(&mut self, items: &[T]) {
        self.hot
            .extend_from_slice(&(items.len() as u64).to_le_bytes());
        append(&mut self.cold, items);
    }

    pub fn save(self, output: &Path, lexicon: &Path, grams: &Path) -> io::Result<()> {
        if cfg!(target_endian = "big") {
            return Err(io::ErrorKind::Unsupported.into());
        }
        let mut hash = DefaultHasher::new();
        hash.write(&self.hot);
        let mut cold = DefaultHasher::new();
        cold.write(&self.search);
        cold.write(&self.cold);
        let tags = [
            fingerprint(lexicon)?,
            fingerprint(grams)?,
            hash.finish(),
            self.hot.len() as u64,
            cold.finish(),
            self.search.len() as u64,
        ];
        let mut file = File::create_new(output)?;
        file.write_all(MAGIC)?;
        for tag in tags {
            file.write_all(&tag.to_le_bytes())?;
        }
        file.write_all(&self.hot)?;
        file.write_all(&self.search)?;
        file.write_all(&self.cold)
    }
}

// A build may be given an arbitrary output path. Validate an owned copy
// before publication, without trusting that path to be immutable.
enum StorageBytes {
    Mapped(Mapping),
    Owned(Vec<u8>),
}
impl StorageBytes {
    fn bytes(&self) -> &[u8] {
        match self {
            Self::Mapped(map) => map.bytes(),
            Self::Owned(data) => data,
        }
    }
}

enum Section {
    Hot,
    Search,
    Cold,
}

pub struct Reader {
    map: Arc<StorageBytes>,
    offset: usize,
    end: usize,
    search: usize,
    search_end: usize,
    cold: usize,
    full: bool,
}

impl Reader {
    /// # Safety
    /// The index file must never be modified in place or truncated while any
    /// reader or array is live. Replacing the file by rename is safe.
    pub unsafe fn open(path: &Path, lexicon: &Path, grams: &Path) -> io::Result<Self> {
        let map = unsafe { Mapping::open(path)? };
        Self::load(StorageBytes::Mapped(map), lexicon, grams, true)
    }

    /// # Safety
    /// Only for the immutable app bundle checked by the build. The index
    /// must remain unmodified for the lifetime of every derived array.
    pub unsafe fn bundled(path: &Path, lexicon: &Path, grams: &Path) -> io::Result<Self> {
        let map = unsafe { Mapping::open(path)? };
        Self::load(StorageBytes::Mapped(map), lexicon, grams, false)
    }

    pub fn check(path: &Path, lexicon: &Path, grams: &Path) -> io::Result<Self> {
        Self::load(
            StorageBytes::Owned(std::fs::read(path)?),
            lexicon,
            grams,
            true,
        )
    }

    pub fn full_validation(&self) -> bool {
        self.full
    }

    fn load(storage: StorageBytes, lexicon: &Path, grams: &Path, full: bool) -> io::Result<Self> {
        if cfg!(target_endian = "big") {
            return Err(io::ErrorKind::Unsupported.into());
        }
        let map = Arc::new(storage);
        let data = map.bytes();
        if data.len() < HEADER {
            return Err(invalid());
        }
        let len = usize::try_from(u64::from_le_bytes(data[32..40].try_into().unwrap()))
            .map_err(|_| invalid())?;
        let end = HEADER
            .checked_add(len)
            .filter(|&e| e <= data.len())
            .ok_or_else(invalid)?;
        let search_len = usize::try_from(u64::from_le_bytes(data[48..56].try_into().unwrap()))
            .map_err(|_| invalid())?;
        let search_end = end
            .checked_add(search_len)
            .filter(|&v| v <= data.len())
            .ok_or_else(invalid)?;
        let mut hash = DefaultHasher::new();
        hash.write(&data[HEADER..end]);
        if full {
            let mut cold = DefaultHasher::new();
            cold.write(&data[end..search_end]);
            cold.write(&data[search_end..]);
            if data[40..48] != cold.finish().to_le_bytes() {
                return Err(invalid());
            }
        }
        if &data[..8] != MAGIC
            || data[8..16] != fingerprint(lexicon)?.to_le_bytes()
            || data[16..24] != fingerprint(grams)?.to_le_bytes()
            || data[24..32] != hash.finish().to_le_bytes()
        {
            return Err(invalid());
        }
        Ok(Self {
            map,
            offset: HEADER,
            end,
            search: end,
            search_end,
            cold: search_end,
            full,
        })
    }

    pub fn array<T: Element>(&mut self) -> io::Result<Array<T>> {
        self.read(Section::Hot)
    }

    pub fn cold_array<T: Element>(&mut self) -> io::Result<Array<T>> {
        self.read(Section::Cold)
    }

    pub fn search_array<T: Element>(&mut self) -> io::Result<Array<T>> {
        self.read(Section::Search)
    }

    fn read<T: Element>(&mut self, section: Section) -> io::Result<Array<T>> {
        let data = self.map.bytes();
        let header = data
            .get(self.offset..self.end)
            .and_then(|s| s.first_chunk::<8>())
            .ok_or_else(invalid)?;
        let len = usize::try_from(u64::from_le_bytes(*header)).map_err(|_| invalid())?;
        self.offset += 8;
        let (offset, limit) = match section {
            Section::Hot => (&mut self.offset, self.end),
            Section::Search => (&mut self.search, self.search_end),
            Section::Cold => (&mut self.cold, data.len()),
        };
        let bytes = data.get(*offset..limit).ok_or_else(invalid)?;
        if len > bytes.len() / size_of::<T>() || !bytes.as_ptr().cast::<T>().is_aligned() {
            return Err(invalid());
        }
        *offset = (*offset + len * size_of::<T>()).next_multiple_of(8);
        Ok(Array(Storage::Mapped {
            slice: std::ptr::NonNull::slice_from_raw_parts(
                std::ptr::NonNull::from(bytes).cast::<T>(),
                len,
            ),
            _map: self.map.clone(),
        }))
    }

    pub fn finish(self) -> io::Result<()> {
        if self.offset == self.end
            && self.search == self.search_end
            && self.cold == self.map.bytes().len()
        {
            Ok(())
        } else {
            Err(invalid())
        }
    }
}

/// UTF-8 checked at load time. Edits only accept valid text.
#[derive(Default)]
pub struct Text(Array<u8>);

impl From<String> for Text {
    fn from(value: String) -> Self {
        Self(value.into_bytes().into())
    }
}
impl Deref for Text {
    type Target = str;
    #[inline]
    fn deref(&self) -> &str {
        // SAFETY: all constructors validate UTF-8, and push_str preserves it.
        unsafe { std::str::from_utf8_unchecked(&self.0) }
    }
}
impl Text {
    pub fn read(input: &mut Reader) -> io::Result<Self> {
        let bytes = input.array()?;
        std::str::from_utf8(&bytes).map_err(|_| invalid())?;
        Ok(Self(bytes))
    }
    pub fn push_str(&mut self, s: &str) {
        self.0.make_mut().extend_from_slice(s.as_bytes());
    }
    pub fn shrink_to_fit(&mut self) {
        self.0.make_mut().shrink_to_fit();
    }
}

#[cfg(all(test, unix, target_endian = "little"))]
mod tests {
    use super::*;

    #[test]
    fn checked_slices_outlive_reader_and_edits_detach() -> io::Result<()> {
        let dir = std::env::temp_dir().join(format!("si-array-{}", std::process::id()));
        std::fs::create_dir(&dir)?;
        let source = dir.join("source");
        let cache = dir.join("index");
        std::fs::write(&source, b"fixture")?;
        let mut writer = Writer::default();
        writer.array(b"abc");
        writer.array(&[1u64, u64::MAX]);
        writer.array::<u32>(&[]);
        writer.save(&cache, &source, &source)?;
        // SAFETY: no in-place changes, even after the directory is unlinked.
        let open = || unsafe { Reader::open(&cache, &source, &source) };
        let mut reader = open()?;
        let mut other = open()?;
        let mut text = Text::read(&mut reader)?;
        let mut words = reader.array::<u64>()?;
        assert!(reader.array::<u32>()?.is_empty());
        assert!(reader.array::<u8>().is_err());
        reader.finish()?;
        let original_text = Text::read(&mut other)?;
        let original_words = other.array::<u64>()?;
        assert!(other.finish().is_err());
        std::fs::remove_dir_all(dir)?;
        text.push_str("你");
        words.make_mut()[0] = 2;
        assert_eq!(&*text, "abc你");
        assert_eq!(&*original_text, "abc");
        assert_eq!(&*words, &[2, u64::MAX]);
        assert_eq!(&*original_words, &[1, u64::MAX]);
        Ok(())
    }

    #[test]
    fn reject_overflowing_length_even_with_matching_fingerprints() -> io::Result<()> {
        let dir = std::env::temp_dir().join(format!("si-array-invalid-{}", std::process::id()));
        std::fs::create_dir(&dir)?;
        let source = dir.join("source");
        let cache = dir.join("index");
        std::fs::write(&source, b"fixture")?;
        Writer {
            hot: u64::MAX.to_le_bytes().to_vec(),
            ..Writer::default()
        }
        .save(&cache, &source, &source)?;
        // SAFETY: the test owns the immutable file through reader drop.
        let mut reader = unsafe { Reader::open(&cache, &source, &source)? };
        assert!(reader.array::<u64>().is_err());
        std::fs::remove_dir_all(dir)
    }
}
