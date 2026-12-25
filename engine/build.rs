//! ONNX Runtime's macOS library calls `__isPlatformVersionAtLeast`, which lives in
//! clang's own runtime. Rust links without that runtime, so it is added here.
fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=model.onnx");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("macos") || std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("x86_64") {
        return;
    }
    let clang = std::process::Command::new("clang").arg("--print-runtime-dir").output().expect("clang is missing: run xcode-select --install");
    println!("cargo:rustc-link-search=native={}", String::from_utf8_lossy(&clang.stdout).trim());
    println!("cargo:rustc-link-lib=static=clang_rt.osx");
    // The version ONNX Runtime was built for; an older target only hides that the engine needs it.
    println!("cargo:rustc-env=MACOSX_DEPLOYMENT_TARGET=13.4");
}
