//! Card E1801. Signing in to X and the bookmarks, with their folders and
//! media (CONTRACTS-18.md sections 3 and 4). The tables are
//! `pitwall_store::x_posts`. The lead's stubs: E1801 writes the bodies, and
//! may add files under `x/`.

use pitwall_core::EngineError;
use pitwall_protocol::pb;

use crate::engine::Engine;

/// The answer of a command whose card is not built yet.
fn not_built(what: &str) -> EngineError {
    EngineError::internal(what, "not built yet (card E1801)")
}

impl Engine {
    /// `begin_x_login` (3.2). Approver only: the guard checked it.
    pub(crate) async fn begin_x_login(&self, begin: pb::BeginXLogin) -> Result<pb::XLogin, EngineError> {
        let _ = begin;
        Err(not_built("begin_x_login"))
    }

    /// `finish_x_login` (3.2). Approver only: the guard checked it.
    pub(crate) async fn finish_x_login(&self, finish: pb::FinishXLogin) -> Result<pb::XAccount, EngineError> {
        let _ = finish;
        Err(not_built("finish_x_login"))
    }

    /// `sign_out_x` (3.3). Approver only: the guard checked it.
    pub(crate) async fn sign_out_x(&self) -> Result<pb::XAccount, EngineError> {
        Err(not_built("sign_out_x"))
    }

    /// `read_x_account` (3.3).
    pub(crate) async fn read_x_account(&self) -> Result<pb::XAccount, EngineError> {
        Err(not_built("read_x_account"))
    }

    /// `sync_x` (4.1).
    pub(crate) async fn sync_x(&self) -> Result<pb::XSync, EngineError> {
        Err(not_built("sync_x"))
    }

    /// `list_x_posts` (4.6).
    pub(crate) async fn list_x_posts(&self, list: pb::ListXPosts) -> Result<pb::XPosts, EngineError> {
        let _ = list;
        Err(not_built("list_x_posts"))
    }

    /// `read_x_media` (4.5).
    pub(crate) async fn read_x_media(&self, read: pb::ReadXMedia) -> Result<pb::XMediaChunk, EngineError> {
        let _ = read;
        Err(not_built("read_x_media"))
    }

    /// Called by the Vault (E1803) when the Client ID of X changes or is
    /// removed: signs X out, as `sign_out_x` does (CONTRACTS-18.md 2.2).
    // ponytail: unused until the other card of part 18 calls it.
    #[allow(dead_code)]
    pub(crate) async fn sign_out_for_vault(&self) {}
}
