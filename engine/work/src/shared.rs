//! Card E21. Shared folders, the `.context` folder and the exclude file
//! (CONTRACTS-2.md section 6.1 "The shared folders", and 6.5). Only the disk.

// The stubs do not use their arguments. Card E21 removes this line.
#![allow(unused_variables)]
use std::collections::BTreeSet;
use std::path::Path;

use pitwall_core::{EngineError, not_built};

/// Adds `line` to the exclude file when the file does not have that exact
/// line. Every other line stays as it is. The file and its folder are made
/// when they are missing. A file that does not end with a line end gets one
/// before the new line. Written as a new file beside it, then a rename.
/// Returns true when the line was added.
pub fn add_exclude_line(exclude_file: &Path, line: &str) -> Result<bool, EngineError> {
    not_built("E21")
}

/// One entry of `shared_folders`: steps 1 to 5 of the contract.
/// `tracked` holds the paths that git tracks in the worktree: when `entry`
/// or a path under it is in there, the answer is `FAILED_PRECONDITION`
/// with the path. A second call for the same entry changes nothing.
pub fn link_shared(main: &Path, worktree: &Path, entry: &str, tracked: &BTreeSet<String>, exclude_file: &Path) -> Result<(), EngineError> {
    not_built("E21")
}

/// Makes `.context/` in the worktree (it may exist) and adds the line
/// `.context/` to the exclude file.
pub fn make_context(worktree: &Path, exclude_file: &Path) -> Result<(), EngineError> {
    not_built("E21")
}
