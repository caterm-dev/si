//! Password derivation for SI vault format 1. No conversion state or file access.
use argon2::{Algorithm, Argon2, Params, Version};

/// # Safety
/// The password and salt must be readable for `length` and 16 bytes respectively.
/// Output must be separately writable for 32 bytes. No pointers are retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_vault_derive_key(
    password: *const u8,
    length: usize,
    salt: *const u8,
    output: *mut u8,
) -> bool {
    if password.is_null() || length == 0 || salt.is_null() || output.is_null() {
        return false;
    }
    // RFC 9106, section 4, second recommended profile.
    let Ok(params) = Params::new(65536, 3, 4, Some(32)) else {
        return false;
    };
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    // SAFETY: the caller guarantees the buffer lengths and exclusive output.
    let (password, salt, output) = unsafe {
        (
            std::slice::from_raw_parts(password, length),
            std::slice::from_raw_parts(salt, 16),
            std::slice::from_raw_parts_mut(output, 32),
        )
    };
    argon.hash_password_into(password, salt, output).is_ok()
}
