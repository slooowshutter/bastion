//! Makes the Rust types from `proto/bastion/v1/bastion.proto`. Needs `protoc` on PATH.

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let proto = "../../proto/bastion/v1/bastion.proto";
    println!("cargo:rerun-if-changed={proto}");
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR")?);
    // The values of `SetMcpSecret`, `SetVaultKey` and `SetVoiceKey`, and the
    // code of `FinishXLogin`, are secrets: their `Debug` is written by hand
    // in `lib.rs` (CONTRACTS-4.md section 3, CONTRACTS-18.md 2.1 and 3.2).
    prost_build::Config::new()
        .skip_debug([
            "bastion.v1.SetMcpSecret",
            "bastion.v1.SetVaultKey",
            "bastion.v1.SetVoiceKey",
            "bastion.v1.FinishXLogin",
        ])
        .file_descriptor_set_path(out.join("bastion.desc"))
        .compile_protos(&[proto], &["../../proto"])?;
    Ok(())
}
