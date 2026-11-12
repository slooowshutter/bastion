//! Card E20. The copy list (CONTRACTS-2.md section 6.1, "The copy list").
//! Only the disk: the caller asked git which paths it tracks.

// The stubs do not use their arguments. Card E20 removes this line.
#![allow(unused_variables)]
use std::collections::BTreeSet;
use std::path::Path;

use pitwall_core::{EngineError, not_built};

/// Folder names that a command can build again (ARCHITECTURE.md 22.6). The
/// copy list never searches inside them.
pub const REBUILDABLE_DEFAULT: [&str; 11] = [
    "node_modules",
    ".venv",
    "venv",
    "target",
    ".next",
    ".turbo",
    "DerivedData",
    "__pycache__",
    ".pytest_cache",
    ".gradle",
    "Pods",
];

/// What one copy step works with. Every path is relative, with `/`.
#[derive(Debug, Clone, Default)]
pub struct CopyOptions {
    /// The patterns of `copy_list`.
    pub patterns: Vec<String>,
    /// Folder names that the search does not enter, at any depth: the
    /// default list plus `rebuildable` of the project. `.git` is never
    /// entered, whatever this list holds.
    pub skip_names: Vec<String>,
    /// The shared folders of the project: paths from the top of the main
    /// folder that the search does not enter.
    pub shared_folders: Vec<String>,
    /// The paths that git tracks in the worktree. Such a path is never copied.
    pub tracked: BTreeSet<String>,
    /// False: a file that exists in the worktree stays. True (`copy_again`):
    /// it is replaced, unless git tracks it.
    pub replace: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CopyReport {
    /// The relative paths that were copied, sorted.
    pub copied: Vec<String>,
    /// Files over `COPY_FILE_MAX_BYTES` that were left out, sorted.
    pub too_big: Vec<String>,
    /// Paths of the worktree that hold something that is not a plain file,
    /// sorted. Nothing was written there.
    pub left_alone: Vec<String>,
}

/// True when the relative path matches the pattern: `*` is any run of
/// characters except `/`, `?` is one character except `/`, and nothing
/// else is special. A pattern with no `/` is compared with the file name
/// alone. A pattern with a `/` is compared with the whole path.
pub fn matches(pattern: &str, relative_path: &str) -> bool {
    not_built("E20")
}

/// Copies every plain file of `main` that matches a pattern to the same
/// relative path of `worktree`, by the rules of the contract. The place in the
/// worktree is looked at without following a link: anything there that is not
/// a plain file (a link, also a broken one, or a folder) is left alone, also
/// with `replace`, and goes into `left_alone`. A copy is written as a new file
/// beside its target and renamed over it, never into an open old file. A file keeps
/// its mode, and folders that are missing are made. A symbolic link is never
/// copied and never followed, also when it is a folder.
///
/// More than `COPY_FILES_MAX` files to copy: `LIMIT_EXCEEDED`, and
/// nothing is copied. A file that cannot be read or written: `INTERNAL`
/// with the path and the cause.
pub fn copy_files(main: &Path, worktree: &Path, options: &CopyOptions) -> Result<CopyReport, EngineError> {
    not_built("E20")
}
