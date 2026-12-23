//! Lossless, directly addressable counts in fixed-size width-selected blocks.
use std::io;

pub(crate) const BLOCK_ROWS: usize = 256;

#[derive(Clone, Copy)]
pub(crate) struct Block {
    pub(crate) offset: u64,
    pub(crate) width: u8,
}

#[derive(Default)]
pub(crate) struct Counts {
    pub(crate) len: usize,
    pub(crate) blocks: Vec<Block>,
    pub(crate) bytes: si_runtime::Array<u8>,
}

impl Counts {
    pub(crate) fn from_values(values: &[u64]) -> Self {
        if values.is_empty() {
            return Self::default();
        }
        let mut bytes = Vec::new();
        let mut blocks = Vec::with_capacity(values.len().div_ceil(BLOCK_ROWS));
        for chunk in values.chunks(BLOCK_ROWS) {
            let maximum = chunk.iter().copied().max().unwrap_or(0);
            let width = [1, 2, 4, 8]
                .into_iter()
                .find(|&w| w == 8 || maximum < (1_u64 << (w * 8)))
                .unwrap();
            blocks.push(Block {
                offset: bytes.len() as u64,
                width,
            });
            for count in chunk {
                bytes.extend_from_slice(&count.to_le_bytes()[..width as usize]);
            }
        }
        bytes.shrink_to_fit();
        Self {
            len: values.len(),
            blocks,
            bytes: bytes.into(),
        }
    }

    #[inline]
    pub(crate) fn get(&self, index: usize) -> u64 {
        let block = self.blocks[index / BLOCK_ROWS];
        let start = block.offset as usize + index % BLOCK_ROWS * block.width as usize;
        match block.width {
            1 => u64::from(self.bytes[start]),
            2 => u64::from(u16::from_le_bytes(
                self.bytes[start..start + 2].try_into().unwrap(),
            )),
            4 => u64::from(u32::from_le_bytes(
                self.bytes[start..start + 4].try_into().unwrap(),
            )),
            8 => u64::from_le_bytes(self.bytes[start..start + 8].try_into().unwrap()),
            _ => unreachable!("validated count block width"),
        }
    }

    pub(crate) fn validate(&self) -> io::Result<()> {
        self.validate_layout()?;
        if (0..self.len).any(|i| self.get(i) == 0) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid gram count blocks",
            ));
        }
        Ok(())
    }

    pub(crate) fn validate_layout(&self) -> io::Result<()> {
        let invalid = || io::Error::new(io::ErrorKind::InvalidData, "invalid gram count blocks");
        if self.blocks.len() != self.len.div_ceil(BLOCK_ROWS) {
            return Err(invalid());
        }
        let mut end = 0_u64;
        for (i, block) in self.blocks.iter().enumerate() {
            if block.offset != end || ![1, 2, 4, 8].contains(&block.width) {
                return Err(invalid());
            }
            let rows = BLOCK_ROWS.min(self.len - i * BLOCK_ROWS);
            end = end
                .checked_add(rows as u64 * u64::from(block.width))
                .ok_or_else(invalid)?;
        }
        if end != self.bytes.len() as u64 {
            return Err(invalid());
        }
        Ok(())
    }
}

#[derive(Clone, Copy)]
pub(crate) struct View<'a> {
    pub(crate) counts: &'a Counts,
    pub(crate) start: usize,
}
impl View<'_> {
    pub(crate) fn get(self, index: usize) -> u64 {
        self.counts.get(self.start + index)
    }
}
