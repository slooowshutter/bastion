//! The agent kind `codex`: `codex app-server`, JSON-RPC over stdin and
//! stdout (CONTRACTS-5.md sections 5 and 6).

pub mod decode;
pub mod process;
pub mod side;
pub mod wire;
