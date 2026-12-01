//! FP32 runtime states and independently stored immutable model weights.

mod half;
mod weights;
pub(crate) use weights::{WeightMatrix, Weights};

pub(crate) struct Matrix {
    pub rows: usize,
    pub cols: usize,
    pub values: Vec<f32>,
}

impl Matrix {
    pub fn zeros(rows: usize, cols: usize) -> Self {
        Self {
            rows,
            cols,
            values: vec![0.0; rows * cols],
        }
    }

    pub fn row(&self, index: usize) -> &[f32] {
        &self.values[index * self.cols..(index + 1) * self.cols]
    }

    pub fn row_mut(&mut self, index: usize) -> &mut [f32] {
        &mut self.values[index * self.cols..(index + 1) * self.cols]
    }

    pub fn select_rows(&self, indices: impl IntoIterator<Item = usize>) -> Self {
        let values: Vec<_> = indices
            .into_iter()
            .flat_map(|i| self.row(i).iter().copied())
            .collect();
        Self {
            rows: values.len() / self.cols,
            cols: self.cols,
            values,
        }
    }

    pub fn add(&mut self, other: Self) {
        debug_assert_eq!((self.rows, self.cols), (other.rows, other.cols));
        for (lhs, rhs) in self.values.iter_mut().zip(other.values) {
            *lhs += rhs;
        }
    }

    pub fn project(&self, weights: &WeightMatrix) -> Self {
        assert_eq!(self.cols, weights.cols);
        weights.project(self)
    }
}

#[cfg(all(target_os = "macos", not(feature = "portable-matmul")))]
#[link(name = "Accelerate", kind = "framework")]
unsafe extern "C" {
    fn cblas_sgemm(
        order: i32,
        trans_a: i32,
        trans_b: i32,
        m: i32,
        n: i32,
        k: i32,
        alpha: f32,
        a: *const f32,
        lda: i32,
        b: *const f32,
        ldb: i32,
        beta: f32,
        c: *mut f32,
        ldc: i32,
    );
}

#[cfg(all(target_os = "macos", not(feature = "portable-matmul")))]
fn multiply(input: &Matrix, weights: &[f32], rows: usize, output: &mut Matrix, column: usize) {
    // Dimensions are validated against the bundle limits, and all three matrices
    // are contiguous, disjoint buffers with the row strides passed to BLAS.
    unsafe {
        cblas_sgemm(
            101,
            111,
            112,
            input.rows as i32,
            rows as i32,
            input.cols as i32,
            1.0,
            input.values.as_ptr(),
            input.cols as i32,
            weights.as_ptr(),
            input.cols as i32,
            0.0,
            output.values[column..].as_mut_ptr(),
            output.cols as i32,
        );
    }
}

#[cfg(any(not(target_os = "macos"), feature = "portable-matmul"))]
fn multiply(input: &Matrix, weights: &[f32], rows: usize, output: &mut Matrix, column: usize) {
    for i in 0..input.rows {
        for (j, result) in output.row_mut(i)[column..column + rows]
            .iter_mut()
            .enumerate()
        {
            *result = dot(input.row(i), &weights[j * input.cols..(j + 1) * input.cols]);
        }
    }
}

pub(crate) fn dot(a: &[f32], b: &[f32]) -> f32 {
    a.iter().zip(b).map(|(x, y)| x * y).sum()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scalar(value: f32) -> Matrix {
        Matrix {
            rows: 1,
            cols: 1,
            values: vec![value],
        }
    }

    fn half_weight(bits: u16) -> WeightMatrix {
        WeightMatrix::from_half(1, 1, vec![bits], true)
    }

    #[test]
    fn half_projection_owns_weights_across_models_and_threads() {
        let first = half_weight(0x4000);
        let second = half_weight(0xc200);
        std::thread::scope(|scope| {
            for _ in 0..4 {
                scope.spawn(|| {
                    for _ in 0..8 {
                        let input = scalar(0.5);
                        assert_eq!(input.project(&first).values, vec![1.0]);
                        assert_eq!(input.project(&second).values, vec![-1.5]);
                    }
                });
            }
        });
    }

    #[test]
    fn half_projection_falls_back_for_unrepresentable_activations() {
        let weights = half_weight(0x3c00);
        assert_eq!(scalar(70_000.0).project(&weights).values, vec![70_000.0]);
    }

    #[test]
    fn selected_embedding_rows_become_independent_fp32_states() {
        let weights = half_weight(0x3c00);
        let mut row = weights.select_as_f32([0]);
        row.values[0] = 4.0;
        assert_eq!(scalar(2.0).project(&weights).values, vec![2.0]);
        assert_eq!(row.values, vec![4.0]);
    }

    #[test]
    fn tiled_half_fallback_preserves_rows_across_tile_boundaries() {
        let weights = WeightMatrix::from_half(
            131,
            2,
            (0..131)
                .flat_map(|i| [0x3c00, if i % 2 == 0 { 0x4000 } else { 0xc000 }])
                .collect(),
            false,
        );
        let input = Matrix {
            rows: 2,
            cols: 2,
            values: vec![70_000.0, 2.0, 3.0, 4.0],
        };
        let output = input.project(&weights);
        for i in 0..131 {
            let sign = if i % 2 == 0 { 1.0 } else { -1.0 };
            assert_eq!(output.row(0)[i], 70_000.0 + sign * 4.0);
            assert_eq!(output.row(1)[i], 3.0 + sign * 8.0);
        }
        let empty = Matrix::zeros(0, 2).project(&weights);
        assert_eq!((empty.rows, empty.cols), (0, 131));
        assert!(empty.values.is_empty());
    }

    #[cfg(all(
        target_os = "macos",
        target_arch = "aarch64",
        not(feature = "portable-matmul")
    ))]
    #[test]
    fn native_projection_uses_half_operands_with_float_output() {
        let weights = half_weight(0x3c00);
        assert_eq!(scalar(1.0003).project(&weights).values, vec![1.0]);
        assert_eq!(
            scalar(0.0001).project(&weights).values[0],
            half::widen(0x068e)
        );
    }
}
