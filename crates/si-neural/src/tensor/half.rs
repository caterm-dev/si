//! Model-owned half weights and thread-local scratch, with an FP32 fallback.

#[cfg(all(
    target_os = "macos",
    target_arch = "aarch64",
    not(feature = "portable-matmul")
))]
mod native {
    use std::{cell::RefCell, ffi::c_void};

    #[link(name = "Accelerate", kind = "framework")]
    unsafe extern "C" {
        fn si_half_pack(source: *const f32, destination: *mut u16, count: usize) -> i32;
        fn si_half_context_create() -> *mut c_void;
        fn si_half_context_destroy(context: *mut c_void);
        fn si_half_multiply(
            context: *mut c_void,
            m: usize,
            n: usize,
            k: usize,
            input: *const f32,
            weights: *const u16,
            output: *mut f32,
        ) -> i32;
    }

    struct Context(*mut c_void);

    impl Drop for Context {
        fn drop(&mut self) {
            // This thread exclusively owns the allocation and its scratch buffers.
            unsafe { si_half_context_destroy(self.0) };
        }
    }

    thread_local! {
        static CONTEXT: RefCell<Context> = RefCell::new(Context(unsafe { si_half_context_create() }));
    }

    pub(super) fn pack(values: &[f32]) -> Option<Vec<u16>> {
        let mut half = vec![0; values.len()];
        // Disjoint buffers contain exactly the number of elements passed to C.
        let status = unsafe { si_half_pack(values.as_ptr(), half.as_mut_ptr(), values.len()) };
        (status == 0).then_some(half)
    }

    pub(super) fn multiply(
        weights: &[u16],
        input: &super::super::Matrix,
        output: &mut super::super::Matrix,
    ) -> bool {
        CONTEXT.with(|slot| {
            let Ok(context) = slot.try_borrow_mut() else {
                return false;
            };
            // Dimensions and buffer sizes are checked by Matrix::project. Weights
            // remain immutable, and the scratch context is exclusively borrowed.
            let status = unsafe {
                si_half_multiply(
                    context.0,
                    input.rows,
                    output.cols,
                    input.cols,
                    input.values.as_ptr(),
                    weights.as_ptr(),
                    output.values.as_mut_ptr(),
                )
            };
            status == 0
                && output
                    .values
                    .iter()
                    .fold(true, |finite, value| finite & value.is_finite())
        })
    }
}

pub(crate) struct HalfWeights {
    #[cfg(all(
        target_os = "macos",
        target_arch = "aarch64",
        not(feature = "portable-matmul")
    ))]
    values: Vec<u16>,
}

impl HalfWeights {
    pub(super) fn new(values: &[f32]) -> Option<Self> {
        #[cfg(all(
            target_os = "macos",
            target_arch = "aarch64",
            not(feature = "portable-matmul")
        ))]
        {
            native::pack(values).map(|values| Self { values })
        }
        #[cfg(not(all(
            target_os = "macos",
            target_arch = "aarch64",
            not(feature = "portable-matmul")
        )))]
        {
            let _ = values;
            None
        }
    }

    pub(super) fn multiply(&self, input: &super::Matrix, output: &mut super::Matrix) -> bool {
        #[cfg(all(
            target_os = "macos",
            target_arch = "aarch64",
            not(feature = "portable-matmul")
        ))]
        {
            native::multiply(&self.values, input, output)
        }
        #[cfg(not(all(
            target_os = "macos",
            target_arch = "aarch64",
            not(feature = "portable-matmul")
        )))]
        {
            let _ = (input, output);
            false
        }
    }
}
