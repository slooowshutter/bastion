//! The agent kind `claude`: Claude Code in stream mode.

pub mod debug_log;
pub mod decode;
pub mod driver;
// Card E1202 (CONTRACTS-12.md 9.1 to 9.4): what Claude says it loads.
pub mod inventory;
pub mod probe;
pub mod usage_text;
