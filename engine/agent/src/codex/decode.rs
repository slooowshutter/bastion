//! Card E51. The decoder of Codex: it turns the records of a chat
//! journal into the events of the schema (CONTRACTS-5.md section 6, 4.4, 9.2, 12.1, 12.2 and 12.4).
//!
//! `push`, `state` and `from_state` have the signature and the six rules
//! of CONTRACTS-3.md 5.1, and the seven rules of CONTRACTS-5.md 4.4. The
//! rows of the notes are those of `crate::notes_events`: this decoder
//! implements `NoteState` on its state and calls `notes_events::push` for a
//! record with the source `Engine`. Every event gets `notes_events::bound`
//! as the last step.

use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::decode::DecodeError;
use crate::journal::{RecordRef, Source};

/// Changes when the same records can give other stored events
/// (CONTRACTS-5.md 4.4).
pub const DECODER_VERSION: u32 = 1;

/// The decoder of one chat. It lives as long as the engine has the chat in
/// memory, across the processes of the agent.
#[derive(Debug)]
pub struct Decoder {
    _private: (),
}

impl Decoder {
    /// A decoder at the start of a chat: no session, no turn, no open
    /// request, a count of 0 `process` notes.
    pub fn new() -> Decoder {
        not_built("E51")
    }

    /// A decoder from the text that `state` gave. It then behaves as the
    /// decoder that gave the text, for every later record with a place.
    ///
    /// `State` for a text that does not parse as a state. `Version` for a
    /// state whose `decoder_version` is not `DECODER_VERSION`.
    pub fn from_state(_state: &str) -> Result<Decoder, DecodeError> {
        not_built("E51")
    }

    /// The state as one JSON object, with the key `decoder_version` =
    /// `DECODER_VERSION`. The same state always gives the same text. It holds
    /// what CONTRACTS-5.md 4.4 rule 6 lists, and no content of the chat at a
    /// turn start.
    pub fn state(&self) -> String {
        not_built("E51")
    }

    /// Takes one record and returns its events, in their order. `at` is
    /// its place in the journal, or `None` for a line that is not journaled
    /// (`crate::decode::journaled`). It never fails and never panics, for
    /// any bytes.
    pub fn push(&mut self, _source: Source, _ts_ms: u64, _payload: &[u8], _at: Option<RecordRef>) -> Vec<pb::AgentEvent> {
        not_built("E51")
    }
}

impl Default for Decoder {
    fn default() -> Decoder {
        Decoder::new()
    }
}
