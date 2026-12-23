//! Build-local, little-endian array cache. Only immutable app resources may be
//! mapped. The editable dictionary and gram formats remain independent of this.
use std::fs::File;
use std::hash::{DefaultHasher, Hasher};
use std::io::{self, Read, Write};
use std::ops::Deref;
use std::path::Path;
use std::sync::Arc;

const MAGIC: &[u8; 8] = b"SIINDEX\x01";
const HEADER: usize = 32;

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
        Ok(Self { ptr, len })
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

/// Mapped arrays become private vectors only on explicit mutation.
pub struct Array<T>(Storage<T>);
enum Storage<T> {
    Owned(Vec<T>),
    Mapped {
        // Keep the already validated slice next to its owner. Lookups need
        // neither an extra indirection through Arc nor an offset calculation.
        slice: std::ptr::NonNull<[T]>,
        _map: Arc<Mapping>,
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
pub struct Writer(Vec<u8>);
impl Writer {
    pub fn array<T: Element>(&mut self, items: &[T]) {
        self.0
            .extend_from_slice(&(items.len() as u64).to_le_bytes());
        // SAFETY: Element has no padding or uninitialized bytes.
        let bytes =
            unsafe { std::slice::from_raw_parts(items.as_ptr().cast(), size_of_val(items)) };
        self.0.extend_from_slice(bytes);
        self.0.resize(self.0.len().next_multiple_of(8), 0);
    }

    pub fn save(self, output: &Path, lexicon: &Path, grams: &Path) -> io::Result<()> {
        if cfg!(target_endian = "big") {
            return Err(io::ErrorKind::Unsupported.into());
        }
        let mut hash = DefaultHasher::new();
        hash.write(&self.0);
        let tags = [fingerprint(lexicon)?, fingerprint(grams)?, hash.finish()];
        let mut file = File::create_new(output)?;
        file.write_all(MAGIC)?;
        for tag in tags {
            file.write_all(&tag.to_le_bytes())?;
        }
        file.write_all(&self.0)
    }
}

pub struct Reader {
    map: Arc<Mapping>,
    offset: usize,
}

impl Reader {
    /// # Safety
    /// The index file must never be modified in place or truncated while any
    /// reader or array is live. Replacing the file by rename is safe.
    pub unsafe fn open(path: &Path, lexicon: &Path, grams: &Path) -> io::Result<Self> {
        if cfg!(target_endian = "big") {
            return Err(io::ErrorKind::Unsupported.into());
        }
        let map = Arc::new(unsafe { Mapping::open(path)? });
        let data = map.bytes();
        // Sequential verification faults pages in before the first query.
        let mut hash = DefaultHasher::new();
        hash.write(&data[HEADER..]);
        if &data[..8] != MAGIC
            || data[8..16] != fingerprint(lexicon)?.to_le_bytes()
            || data[16..24] != fingerprint(grams)?.to_le_bytes()
            || data[24..HEADER] != hash.finish().to_le_bytes()
        {
            return Err(invalid());
        }
        Ok(Self {
            map,
            offset: HEADER,
        })
    }

    pub fn array<T: Element>(&mut self) -> io::Result<Array<T>> {
        let bytes = self.map.bytes().get(self.offset..).ok_or_else(invalid)?;
        let header = bytes.first_chunk::<8>().ok_or_else(invalid)?;
        let len = usize::try_from(u64::from_le_bytes(*header)).map_err(|_| invalid())?;
        let offset = self.offset + 8;
        if len > (bytes.len() - 8) / size_of::<T>()
            || !self.map.bytes()[offset..].as_ptr().cast::<T>().is_aligned()
        {
            return Err(invalid());
        }
        self.offset = (offset + len * size_of::<T>()).next_multiple_of(8);
        Ok(Array(Storage::Mapped {
            slice: std::ptr::NonNull::slice_from_raw_parts(
                std::ptr::NonNull::from(&bytes[8..]).cast::<T>(),
                len,
            ),
            _map: self.map.clone(),
        }))
    }

    pub fn finish(self) -> io::Result<()> {
        if self.offset == self.map.bytes().len() {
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
        Writer(u64::MAX.to_le_bytes().to_vec()).save(&cache, &source, &source)?;
        // SAFETY: the test owns the immutable file through reader drop.
        let mut reader = unsafe { Reader::open(&cache, &source, &source)? };
        assert!(reader.array::<u64>().is_err());
        std::fs::remove_dir_all(dir)
    }
}
