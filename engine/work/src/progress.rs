//! Part 17, wave 2 (CONTRACTS-17.md 7): where each workspace is, who it
//! waits on, what is left before merge, and the owner's test items from
//! `.context/review.json`. Card E1712.

use pitwall_protocol::{not_built, pb};

use crate::engine::Engine;
use pitwall_core::EngineError;

impl Engine {
    /// `answer_test_item` (CONTRACTS-17.md 7.4 rule 4): stores the owner's
    /// answer, publishes the workspace's progress, and with DOES_NOT_WORK
    /// sends the prompt of that rule to the chat that was active last. An
    /// unknown workspace or item is `NOT_FOUND`.
    pub(crate) async fn answer_test_item(&self, answer: &pb::AnswerTestItem) -> Result<(), EngineError> {
        let _ = (self, answer);
        not_built("E1712")
    }
}
