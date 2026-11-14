//! What the two binaries share. `pitwalld` is the engine (card E11, lead).
//! `pitwall` is its command-line tool: the command line and `tool.rs` are of
//! card E11, `mcp.rs` is of card E40, `pair.rs` of card E706, the three
//! other parts of card E12.

pub mod attach;
pub mod doctor;
pub mod frames;
pub mod mcp;
pub mod pair;
pub mod tool;
