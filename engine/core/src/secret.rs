//! A secret value of an outside MCP server: an environment value, a header
//! value or a token (CONTRACTS-4.md 7.3). It is here because `net` and `work`
//! both hold secrets.

use std::fmt;

/// A secret value. Its Debug prints `Secret(<n> bytes)`. No Display, no Serialize.
#[derive(Clone, PartialEq, Eq)]
pub struct Secret(String);

impl Secret {
    /// Wraps a value.
    pub fn new(value: String) -> Secret {
        Secret(value)
    }

    /// The only way to the value. Called only where the value is used:
    /// the environment of a stdio server, the header of a request, the
    /// body of a token request.
    pub fn expose(&self) -> &str {
        &self.0
    }

    /// The length of the value in bytes.
    pub fn len(&self) -> usize {
        self.0.len()
    }

    /// True for an empty value.
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

impl fmt::Debug for Secret {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "Secret({} bytes)", self.0.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e409_secret_debug_prints_only_the_length() {
        let secret = Secret::new("hunter2-marker".to_string());
        assert_eq!(format!("{secret:?}"), "Secret(14 bytes)");
        assert_eq!(secret.expose(), "hunter2-marker");
        assert_eq!(secret.len(), 14);
        assert!(!secret.is_empty());
    }
}
