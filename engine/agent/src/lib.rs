//! The chats of the engine below the session manager: the journal of a chat,
//! the decoder that turns its records into events, and the fold that turns
//! events into usage rows (CONTRACTS-3.md sections 2, 4, 5 and 9).
//!
//! `notes.rs`, `notes_events.rs`, `decode.rs`, `decoder_core.rs` (what the
//! three decoders share) and this file are the lead's.
//! Each other file belongs to one card, named in its head: `journal.rs`
//! (E33), `claude/decode.rs` (E34), `usage.rs` (E35), `hub.rs` (E40),
//! `claude/usage_text.rs` (E41), `rpc.rs` (E50), `codex/decode.rs` (E51),
//! `acp/decode.rs` (E52), `codex/wire.rs` (E53), `codex/side.rs` (E54),
//! `acp/wire.rs` (E55), `tools.rs` (E403) and `mcp_client.rs` (E406).
//!
//! These files are not async. `journal.rs` touches the disk with blocking
//! calls, and its caller decides on which thread they run. That is the
//! exception to rule 9 of AGENTS.md for it. The decoder and the fold are
//! pure: no clock, no file, no log of content.
//!
//! An event is stored when its `raw_ref` is set, and only then (section
//! 5.1, rule 3). There is no other mark.

pub mod acp;
pub mod claude;
pub mod codex;
pub mod decode;
mod decoder_core;
pub mod hub;
pub mod journal;
pub mod mcp_client;
pub mod notes;
pub mod notes_events;
pub mod rpc;
pub mod tools;
pub mod usage;

pub use journal::{RecordRef, Source};
