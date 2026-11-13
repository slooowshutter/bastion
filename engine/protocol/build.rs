//! Makes the Rust types from `proto/pitwall/v1/pitwall.proto`. Needs `protoc` on PATH.

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let proto = "../../proto/pitwall/v1/pitwall.proto";
    println!("cargo:rerun-if-changed={proto}");
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR")?);
    prost_build::Config::new()
        .file_descriptor_set_path(out.join("pitwall.desc"))
        .compile_protos(&[proto], &["../../proto"])?;
    Ok(())
}
