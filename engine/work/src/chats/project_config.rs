//! Card E66 (the lead). The project's own config of an agent in a
//! workspace, as the owner sees it and allows it (CONTRACTS-5.md 5.10
//! rules 5 to 7): `read_project_config` and `allow_project_config`.
//!
//! The walk of the places of 5.10 rule 1, the plain rules of each agent
//! (`codex::side::codex_config_plain`, `acp::wire::opencode_config_plain`,
//! the Claude rules of this card) and the digest
//! (`config_digest::project_config_digest`) are what these two read.

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `read_project_config { workspace_id, kind }` (section 2, 5.10 rule
    /// 5). `NOT_FOUND` for a workspace that is not there; `INVALID_ARGUMENT`
    /// for the kind `UNSPECIFIED`. Each file of the places of rule 1 of that
    /// kind, with its relative path, its size, the start of its text
    /// (`PROJECT_CONFIG_SHOW_BYTES`) and if it is plain; the whole answer at
    /// most `FILE_READ_MAX_BYTES` (`cut`); and the digest of rule 6, empty
    /// above `PROJECT_CONFIG_FILES_MAX` or `PROJECT_CONFIG_TOTAL_MAX_BYTES`.
    /// It runs beside the other commands; its result is not stored.
    pub(crate) async fn read_project_config(&self, read: pb::ReadProjectConfig) -> Result<pb::ProjectConfig, EngineError> {
        let _ = read;
        not_built("E66")
    }

    /// `allow_project_config { workspace_id, kind, digest }` (section 2,
    /// 5.10 rule 5). `NOT_FOUND` for a workspace that is not there;
    /// `INVALID_ARGUMENT` for a digest that is not 64 hex characters;
    /// `FAILED_PRECONDITION` when the digest of the files of now is another
    /// one. Else the digest goes into `workspace.codex_config_ok`,
    /// `opencode_config_ok` or `claude_config_ok`. Its result is not stored.
    pub(crate) async fn allow_project_config(&self, allow: pb::AllowProjectConfig) -> Result<(), EngineError> {
        let _ = allow;
        not_built("E66")
    }
}
