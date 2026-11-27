//! Makes the Rust types from `proto/pitwall/v1/pitwall.proto`. Needs `protoc` on PATH.

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let proto = "../../proto/pitwall/v1/pitwall.proto";
    println!("cargo:rerun-if-changed={proto}");
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR")?);
    // The values of `SetMcpSecret`, `SetVaultKey` and `SetVoiceKey`, and the
    // code of `FinishXLogin`, are secrets: their `Debug` is written by hand
    // in `lib.rs` (CONTRACTS-4.md section 3, CONTRACTS-18.md 2.1 and 3.2).
    prost_build::Config::new()
        .skip_debug([
            "pitwall.v1.SetMcpSecret",
            "pitwall.v1.SetVaultKey",
            "pitwall.v1.SetVoiceKey",
            "pitwall.v1.FinishXLogin",
        ])
        .file_descriptor_set_path(out.join("pitwall.desc"))
        .compile_protos(&[proto], &["../../proto"])?;
    Ok(())
}
