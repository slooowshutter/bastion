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

/// The release number of this engine (CONTRACTS-24.md 2.1): `BASTION_VERSION`
/// at compile time, which the release workflow sets. 0 when it is not set or
/// not a number: a build from a dev Mac, or a plain `cargo build`.
pub const VERSION: u32 = match option_env!("BASTION_VERSION") {
    Some(text) => parse_version(text),
    None => 0,
};

/// The digits of `text` as a number; 0 for an empty text, a text with
/// anything but ASCII digits, or a number past `u32::MAX`.
const fn parse_version(text: &str) -> u32 {
    let bytes = text.as_bytes();
    if bytes.is_empty() {
        return 0;
    }
    let mut value: u64 = 0;
    let mut at = 0;
    while at < bytes.len() {
        let byte = bytes[at];
        if !byte.is_ascii_digit() {
            return 0;
        }
        value = value * 10 + (byte - b'0') as u64;
        if value > u32::MAX as u64 {
            return 0;
        }
        at += 1;
    }
    value as u32
}

/// Where the host looks for the newest release (CONTRACTS-24.md 3.3).
pub const RELEASES_URL: &str = "https://api.github.com/repos/slooowshutter/bastion/releases/latest";

/// "macos" or "linux", for `welcome.os`.
pub const OS: &str = if cfg!(target_os = "macos") { "macos" } else { "linux" };

/// "arm64" or "x86_64", for `welcome.arch`.
pub const ARCH: &str = if cfg!(target_arch = "aarch64") { "arm64" } else { "x86_64" };

#[cfg(test)]
mod tests {
    use super::parse_version;

    #[test]
    fn e2401_parse_version() {
        assert_eq!(parse_version("14"), 14);
        assert_eq!(parse_version("0"), 0);
        assert_eq!(parse_version(""), 0);
        assert_eq!(parse_version("v14"), 0);
        assert_eq!(parse_version("1.2"), 0);
        assert_eq!(parse_version("4294967295"), u32::MAX);
        assert_eq!(parse_version("4294967296"), 0);
    }
}
