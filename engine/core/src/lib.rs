//! Types that every engine crate shares: the limits, the error type, the
//! paths on disk and the build string. CONTRACTS.md sections 5, 9 and 10.

pub mod error;
pub mod limits;
pub mod log_level;
pub mod paths;
pub mod secret;
pub mod text;

pub use bastion_protocol::not_built;
pub use error::EngineError;
pub use paths::Paths;
pub use secret::Secret;

/// The build string of this engine. `hello.build` must equal it (exact build
/// match, ARCHITECTURE.md section 5.2). The release and deploy scripts set
/// `BASTION_BUILD` at compile time to the commit. A plain `cargo build` gives
/// "dev".
pub const BUILD: &str = match option_env!("BASTION_BUILD") {
    Some(build) => build,
    None => "dev",
};

/// "macos" or "linux", for `welcome.os`.
pub const OS: &str = if cfg!(target_os = "macos") { "macos" } else { "linux" };

/// "arm64" or "x86_64", for `welcome.arch`.
pub const ARCH: &str = if cfg!(target_arch = "aarch64") { "arm64" } else { "x86_64" };
