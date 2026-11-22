//! Card E1204. The logs (CONTRACTS-12.md section 10): the list, clear and
//! delete, the level and the retention, and the read of a file.

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;

use crate::engine::Engine;

impl Engine {
    /// `list_log_files` (10.2).
    pub(crate) async fn list_log_files(&self) -> Result<pb::LogFiles, EngineError> {
        not_built("E1204")
    }

    /// `log_file_action` (10.2).
    pub(crate) async fn log_file_action(&self, action: pb::LogFileAction) -> Result<pb::LogFiles, EngineError> {
        let _ = action;
        not_built("E1204")
    }

    /// `set_log_settings` (10.2).
    pub(crate) async fn set_log_settings(&self, set: pb::SetLogSettings) -> Result<pb::LogFiles, EngineError> {
        let _ = set;
        not_built("E1204")
    }

    /// `read_log_file` (10.2).
    pub(crate) async fn read_log_file(&self, read: pb::ReadLogFile) -> Result<pb::LogChunk, EngineError> {
        let _ = read;
        not_built("E1204")
    }
}
