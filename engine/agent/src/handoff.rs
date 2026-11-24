//! Card E1401. The handoff of CONTRACTS-14.md 4.2 and 4.3: the text of a chat
//! that an agent gets when it comes into the chat, written from the stored
//! events, with no model call.
//!
//! The writer is fed one event at a time, so the events of a chat are never
//! all in memory at once. It never fails and never panics.

use std::collections::HashMap;

use pitwall_protocol::pb;

/// What the writer needs besides the events.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HandoffInput {
    /// The agent comes back with its own session.
    pub returning: bool,
    /// The path of the file, relative to the folder of the workspace.
    pub file: String,
    /// The number in the chat of the first turn of the range, from 1.
    pub first_turn_no: u32,
    /// The name of the agent of the first turn of the range.
    pub first_name: String,
    /// `turn_id` -> the name of the agent of that turn, from `chat_turn`.
    pub names: HashMap<String, String>,
}

/// The texts of a handoff.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Handoff {
    /// The whole text, at most `HANDOFF_FILE_MAX_BYTES`.
    pub file_text: String,
    /// The text of the first prompt, at most `HANDOFF_PROMPT_MAX_BYTES`.
    pub prompt_text: String,
    /// The count of `turn_started` events of the range.
    pub turns: u32,
}

/// Writes a handoff from the stored events of its range, in order.
#[derive(Debug)]
pub struct HandoffWriter {
    _private: (),
}

impl HandoffWriter {
    pub fn new(input: HandoffInput) -> HandoffWriter {
        let _ = input;
        pitwall_protocol::not_built("E1401")
    }

    /// Takes the next stored event of the range.
    pub fn push(&mut self, event: &pb::AgentEvent) {
        let _ = event;
        pitwall_protocol::not_built("E1401")
    }

    /// The texts, by 4.3.
    pub fn finish(self) -> Handoff {
        pitwall_protocol::not_built("E1401")
    }
}
