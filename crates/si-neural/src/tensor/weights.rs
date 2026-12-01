//! Immutable tensor weights retain their file precision. FP32 fallback widens
//! only a bounded row tile, never a second persistent model copy.
use std::collections::BTreeMap;
use std::io::{BufReader, Read, Seek, SeekFrom};
use std::path::Path;

use super::{Matrix, half, multiply};
use crate::{Result, WeightFormat, invalid};

const FALLBACK_ROWS: usize = 64;

enum Values {
    Float(Vec<f32>),
    Half(Vec<u16>),
}

pub(crate) struct WeightMatrix {
    pub rows: usize,
    pub cols: usize,
    values: Values,
    compute_half: bool,
}

impl WeightMatrix {
    #[cfg(test)]
    pub(crate) fn from_float(rows: usize, cols: usize, values: Vec<f32>) -> Self {
        assert_eq!(rows * cols, values.len());
        Self {
            rows,
            cols,
            values: Values::Float(values),
            compute_half: false,
        }
    }

    #[cfg(test)]
    pub(super) fn from_half(
        rows: usize,
        cols: usize,
        values: Vec<u16>,
        compute_half: bool,
    ) -> Self {
        debug_assert_eq!(rows * cols, values.len());
        Self {
            rows,
            cols,
            values: Values::Half(values),
            compute_half,
        }
    }

    pub fn prepare_half(&mut self) {
        if let Values::Float(values) = &self.values {
            let Some(packed) = half::pack(values) else {
                return;
            };
            self.values = Values::Half(packed);
        }
        self.compute_half = true;
    }

    /// Split packed Q/K/V weights without widening them to runtime states.
    pub fn select_rows(&self, indices: impl IntoIterator<Item = usize>) -> Self {
        let values = match &self.values {
            Values::Float(values) => Values::Float(
                indices
                    .into_iter()
                    .flat_map(|i| values[i * self.cols..(i + 1) * self.cols].iter().copied())
                    .collect(),
            ),
            Values::Half(values) => Values::Half(
                indices
                    .into_iter()
                    .flat_map(|i| values[i * self.cols..(i + 1) * self.cols].iter().copied())
                    .collect(),
            ),
        };
        let len = match &values {
            Values::Float(v) => v.len(),
            Values::Half(v) => v.len(),
        };
        Self {
            rows: len / self.cols,
            cols: self.cols,
            values,
            compute_half: self.compute_half,
        }
    }

    /// Only requested embedding rows become FP32 activations.
    pub fn select_as_f32(&self, indices: impl IntoIterator<Item = usize>) -> Matrix {
        let mut values = Vec::new();
        for i in indices {
            match &self.values {
                Values::Float(v) => {
                    values.extend_from_slice(&v[i * self.cols..(i + 1) * self.cols])
                }
                Values::Half(v) => values.extend(
                    v[i * self.cols..(i + 1) * self.cols]
                        .iter()
                        .map(|&v| half::widen(v)),
                ),
            }
        }
        Matrix {
            rows: values.len() / self.cols,
            cols: self.cols,
            values,
        }
    }

    pub fn add_position(&self, output: &mut [f32], index: usize, scale: f32) {
        let start = index * self.cols;
        match &self.values {
            Values::Float(values) => {
                for (x, position) in output.iter_mut().zip(&values[start..start + self.cols]) {
                    *x = *x * scale + position;
                }
            }
            Values::Half(values) => {
                for (x, &position) in output.iter_mut().zip(&values[start..start + self.cols]) {
                    *x = *x * scale + half::widen(position);
                }
            }
        }
    }

    pub(super) fn project(&self, input: &Matrix) -> Matrix {
        let mut output = Matrix::zeros(input.rows, self.rows);
        if input.rows == 0 {
            return output;
        }
        match &self.values {
            Values::Float(values) => multiply(input, values, self.rows, &mut output, 0),
            Values::Half(values) => {
                if self.compute_half && half::multiply(values, input, &mut output) {
                    return output;
                }
                // Bound scratch independently of vocabulary and FFN output size.
                let mut tile = Vec::with_capacity(FALLBACK_ROWS.min(self.rows) * self.cols);
                for (i, rows) in values.chunks(FALLBACK_ROWS * self.cols).enumerate() {
                    tile.clear();
                    tile.extend(rows.iter().map(|&v| half::widen(v)));
                    multiply(
                        input,
                        &tile,
                        rows.len() / self.cols,
                        &mut output,
                        i * FALLBACK_ROWS,
                    );
                }
            }
        }
        output
    }
}

pub(crate) struct Weights {
    format: WeightFormat,
    reader: BufReader<std::fs::File>,
    entries: BTreeMap<String, (Vec<usize>, u64)>,
}

impl Weights {
    pub fn open(
        path: &Path,
        shapes: BTreeMap<String, Vec<usize>>,
        format: WeightFormat,
    ) -> Result<Self> {
        let bytes_per_weight = match format {
            WeightFormat::F32 => 4,
            WeightFormat::F16 => 2,
        };
        let mut offset = 0_u64;
        let mut entries = BTreeMap::new();
        for (name, shape) in shapes {
            if !matches!(shape.len(), 1 | 2) || shape.iter().any(|&n| n == 0 || n > 65_536) {
                return Err(invalid("invalid tensor dimensions"));
            }
            entries.insert(name, (shape.clone(), offset));
            offset += shape.iter().map(|&n| n as u64).product::<u64>() * bytes_per_weight;
            if offset / bytes_per_weight > 128 * 1024 * 1024 {
                return Err(invalid("weight bundle exceeds limit"));
            }
        }
        let file = std::fs::File::open(path)?;
        if file.metadata()?.len() != offset {
            return Err(invalid("weight size mismatch"));
        }
        Ok(Self {
            format,
            reader: BufReader::new(file),
            entries,
        })
    }

    fn read(&mut self, name: &str, expected: &[usize]) -> Result<Values> {
        let (shape, offset) = self
            .entries
            .remove(name)
            .ok_or_else(|| invalid(format!("missing tensor {name}")))?;
        if shape != expected {
            return Err(invalid(format!("unexpected shape for tensor {name}")));
        }
        self.reader.seek(SeekFrom::Start(offset))?;
        let count = shape.iter().product::<usize>();
        match self.format {
            WeightFormat::F32 => {
                let mut bytes = vec![0; count * 4];
                self.reader.read_exact(&mut bytes)?;
                let values: Vec<_> = bytes
                    .chunks_exact(4)
                    .map(|v| f32::from_le_bytes(v.try_into().unwrap()))
                    .collect();
                if values.iter().any(|x| !x.is_finite()) {
                    return Err(invalid("nonfinite tensor weight"));
                }
                Ok(Values::Float(values))
            }
            WeightFormat::F16 => {
                let mut bytes = vec![0; count * 2];
                self.reader.read_exact(&mut bytes)?;
                let values: Vec<_> = bytes
                    .chunks_exact(2)
                    .map(|v| u16::from_le_bytes(v.try_into().unwrap()))
                    .collect();
                if values.iter().any(|v| v & 0x7c00 == 0x7c00) {
                    return Err(invalid("nonfinite tensor weight"));
                }
                Ok(Values::Half(values))
            }
        }
    }

    pub fn matrix(&mut self, name: &str, rows: usize, cols: usize) -> Result<WeightMatrix> {
        Ok(WeightMatrix {
            rows,
            cols,
            values: self.read(name, &[rows, cols])?,
            compute_half: false,
        })
    }

    /// Small normalization/bias vectors stay FP32; large matrices never widen.
    pub fn vector(&mut self, name: &str, width: usize) -> Result<Vec<f32>> {
        Ok(match self.read(name, &[width])? {
            Values::Float(values) => values,
            Values::Half(values) => values.into_iter().map(half::widen).collect(),
        })
    }

    pub fn finish(self) -> Result<()> {
        if !self.entries.is_empty() {
            return Err(invalid("unexpected tensors in weight bundle"));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    struct File(std::path::PathBuf);
    impl File {
        fn new(bits: &[u16]) -> Self {
            static NEXT: AtomicUsize = AtomicUsize::new(0);
            let path = std::env::temp_dir().join(format!(
                "si-half-weights-{}-{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            std::fs::write(
                &path,
                bits.iter()
                    .flat_map(|v| v.to_le_bytes())
                    .collect::<Vec<_>>(),
            )
            .unwrap();
            Self(path)
        }
    }
    impl Drop for File {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }

    #[test]
    fn half_loading_and_qkv_splits_retain_only_binary16_storage() {
        let file = File::new(&[0x8000, 1, 0x3c01, 0x7bff, 0x4000, 0xc000]);
        let mut reader = Weights::open(
            &file.0,
            BTreeMap::from([("qkv".into(), vec![3, 2])]),
            WeightFormat::F16,
        )
        .unwrap();
        let weights = reader.matrix("qkv", 3, 2).unwrap();
        reader.finish().unwrap();
        assert!(matches!(&weights.values, Values::Half(v) if v.len()*2 == 12));
        let first = weights.select_as_f32([0]);
        assert_eq!(first.values[0].to_bits(), (-0.0_f32).to_bits());
        assert_eq!(first.values[1], 1.0 / 16_777_216.0);
        let split = weights.select_rows(1..3);
        assert!(matches!(&split.values, Values::Half(v) if v == &[0x3c01, 0x7bff, 0x4000, 0xc000]));
        drop(weights);
        assert_eq!(split.select_as_f32([1]).values, vec![2.0, -2.0]);
    }

    #[test]
    fn nonfinite_and_truncated_half_tensors_are_rejected() {
        for bits in [0x7c00, 0xfc00, 0x7c01, 0xffff] {
            let file = File::new(&[bits]);
            let mut reader = Weights::open(
                &file.0,
                BTreeMap::from([("weight".into(), vec![1, 1])]),
                WeightFormat::F16,
            )
            .unwrap();
            assert!(reader.matrix("weight", 1, 1).is_err());
        }
        let file = File::new(&[0]);
        assert!(
            Weights::open(
                &file.0,
                BTreeMap::from([("weight".into(), vec![2, 1])]),
                WeightFormat::F16
            )
            .is_err()
        );
    }

    #[cfg(all(
        target_os = "macos",
        target_arch = "aarch64",
        not(feature = "portable-matmul")
    ))]
    #[test]
    fn legacy_half_preparation_replaces_float_storage_and_preserves_overflow_fallback() {
        let mut normal = WeightMatrix::from_float(1, 1, vec![0.25]);
        normal.prepare_half();
        assert!(matches!(normal.values, Values::Half(_)));
        let mut overflow = WeightMatrix::from_float(1, 1, vec![70_000.0]);
        overflow.prepare_half();
        assert!(matches!(overflow.values, Values::Float(_)));
        assert_eq!(
            Matrix {
                rows: 1,
                cols: 1,
                values: vec![1.0]
            }
            .project(&overflow)
            .values,
            vec![70_000.0]
        );
    }
}
