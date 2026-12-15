use std::{env, path::PathBuf, process::Command};

fn main() {
    println!("cargo:rerun-if-changed=src/tensor/half.c");
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").as_deref() {
        Ok("aarch64") => "arm64",
        Ok("x86_64") => "x86_64",
        _ => return,
    };
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos")
        || env::var_os("CARGO_FEATURE_PORTABLE_MATMUL").is_some()
    {
        return;
    }
    let out = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo output directory"));
    let status = Command::new("xcrun")
        .args([
            "clang",
            "-arch",
            arch,
            "-mmacosx-version-min=14.0",
            "-O3",
            "-std=c11",
            "-Werror",
            "-c",
            "src/tensor/half.c",
            "-o",
        ])
        .arg(out.join("half.o"))
        .status()
        .expect("compile Accelerate FP16 bridge");
    assert!(
        status.success(),
        "Accelerate FP16 bridge compilation failed"
    );
    let status = Command::new("xcrun")
        .args(["ar", "rcs"])
        .arg(out.join("libsi_half.a"))
        .arg(out.join("half.o"))
        .status()
        .expect("archive Accelerate FP16 bridge");
    assert!(status.success(), "Accelerate FP16 bridge archive failed");
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-lib=static=si_half");
}
