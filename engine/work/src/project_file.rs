//! Card E22. The project file `pitwall.json` and the rules of a settings
//! path (CONTRACTS-2.md sections 4 and 3.1). Only the disk.

// The stubs do not use their arguments. Card E22 removes this line.
#![allow(unused_variables)]
use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

/// The name of the file, at the top of the main folder.
pub const PROJECT_FILE: &str = "pitwall.json";

/// What `read` found.
#[derive(Debug, Clone, PartialEq)]
pub enum FileState {
    /// No file.
    Missing,
    /// The settings of the file. A key that the file does not have has its
    /// default (`defaults`, with `base_branch` empty: the caller knows it).
    Good(pb::ProjectSettings),
    /// The file is there and cannot be read. One line that says why.
    Broken(String),
}

/// The default settings of a project with this base branch (3.2).
pub fn defaults(base_branch: &str) -> pb::ProjectSettings {
    not_built("E22")
}

/// `INVALID_ARGUMENT` when a path of `copy_list`, `shared_folders` or
/// `rebuildable` breaks the rule of 3.1, when `base_branch` is not empty and
/// breaks `check_branch_name`, or when `setup_command` holds a control
/// character. The message names the value. An empty `base_branch` is fine
/// here: it means "the branch of HEAD", and the caller fills it in.
pub fn check_settings(settings: &pb::ProjectSettings) -> Result<(), EngineError> {
    not_built("E22")
}

/// The rule of a branch name (CONTRACTS-2.md 3.1): 1 to 255 bytes, not
/// starting with `-`, no control character, no space, no `..`, and none of
/// `~ ^ : ? * [ \`. `INVALID_ARGUMENT` with the name in the message. Such a
/// name goes to git as an argument, so this check is a security check.
pub fn check_branch_name(name: &str) -> Result<(), EngineError> {
    not_built("E22")
}

/// Reads `<main>/pitwall.json`. Never an error: a file that cannot be read
/// is `Broken` (section 4 lists the cases, and `check_settings` is one).
pub fn read(main: &Path) -> FileState {
    not_built("E22")
}

/// Writes the five settings into `<main>/pitwall.json`: `version` 1, the
/// keys in the order of the contract, 2 spaces of indent, a line end at the
/// end. A key of the old file that the engine does not know stays, after the
/// known ones, in the order of the names. An old file that `read` calls `Broken` is
/// never replaced: the answer is `FAILED_PRECONDITION` with its reason, and the
/// file stays as it is. A new file beside it, then a rename.
pub fn write(main: &Path, settings: &pb::ProjectSettings) -> Result<(), EngineError> {
    not_built("E22")
}
