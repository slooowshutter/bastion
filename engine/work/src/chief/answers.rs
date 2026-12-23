//! E4548. Only the stored answer proves completion, including after a reconnect.
use bastion_core::EngineError;
use bastion_protocol::pb;

use crate::engine::Engine;

impl Engine {
    pub(crate) async fn read_chief_answers(&self, target: pb::ReadChiefAnswers) -> Result<pb::ChiefAnswers, EngineError> {
        self.store_blocking(move |engine| engine.store(|store| store.chief_answers(target)))
            .await
            .map_err(|error| {
                // A malformed stored message can contain private fields. Expose only the failure class.
                tracing::warn!(code = ?error.code, "could not read Chief answers");
                EngineError::new(error.code, "Chief answers could not be verified.")
            })
    }
}
