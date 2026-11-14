//! Makes the Rust types from `proto/pitwall/v1/pitwall.proto`. Needs `protoc` on PATH.

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let proto = "../../proto/pitwall/v1/pitwall.proto";
    println!("cargo:rerun-if-changed={proto}");
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR")?);
    // The value of `SetMcpSecret` is a secret: its `Debug` is written by hand
    // in `lib.rs` (CONTRACTS-4.md section 3).
    prost_build::Config::new()
        .skip_debug(["pitwall.v1.SetMcpSecret"])
        .file_descriptor_set_path(out.join("pitwall.desc"))
        .compile_protos(&[proto], &["../../proto"])?;
    Ok(())
}
