//! Projects and workspaces of the engine: what the engine does on the disk
//! and with `git` and `gh` (CONTRACTS-2.md sections 3 to 7).
//!
//! `tools.rs` is the lead's. Each other file belongs to one card, named in
//! its head. The files that only touch the disk (`names`, `copy`, `shared`,
//! `project_file`, `folders`) are not async: their caller decides on which
//! thread they run. That is the exception to rule 9 of AGENTS.md for them.

pub mod add_clone;
pub mod add_create;
pub mod add_open;
pub mod copy;
pub mod folders;
pub mod git;
pub mod logins;
pub mod names;
pub mod project_file;
pub mod shared;
pub mod tools;

/// The store, shared by the tasks of the engine. Lock it for one call and
/// never across an `await`.
pub type SharedStore = std::sync::Arc<std::sync::Mutex<pitwall_store::Store>>;
