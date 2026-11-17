//! Card E805. The pack format of a move (CONTRACTS-8.md 7.5): one file that
//! holds many files, written by the source and read by the target.
//!
//! ```text
//! "PWPACK1\n"                                              8 bytes
//! entry:  kind u8 (1 file, 2 folder, 3 link) | path length u16 BE | path |
//!         mode u32 BE (the permission bits) | size u64 BE | data (size bytes)
//! end:    kind 0, and nothing after it
//! ```
//!
//! Only the disk, and not async: the caller decides on which thread it runs
//! (the exception to rule 9 of AGENTS.md, as for `moves.rs` and `copy.rs`).
//! The reader is a security gate: a package comes from another host, and a
//! source that is broken or hostile must never make it write outside the
//! folder it unpacks into (CONTRACTS-8.md section 11).

use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb::ErrorCode;

/// The first 8 bytes of every pack.
pub const PACK_MAGIC: &[u8; 8] = b"PWPACK1\n";

/// The kind byte of an entry.
pub const KIND_END: u8 = 0;
pub const KIND_FILE: u8 = 1;
pub const KIND_FOLDER: u8 = 2;
pub const KIND_LINK: u8 = 3;

/// The texts of 7.5 that a client reads.
pub const DAMAGED: &str = "the package is damaged";
/// Followed by the path, as the reader found it.
pub const SAME_NAME: &str = "two files of the package have the same name on this disk: ";

/// Which pack of a package: each has its own rule for links (7.5).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PackKind {
    /// `worktree.pack`: a link is allowed when its target is relative and,
    /// joined to the folder of the link, stays inside the root of the pack;
    /// never at `.context` or at a path that the copy list matches.
    Worktree,
    /// `chats.pack`: no link at all. The writer leaves a link out with a log
    /// line; the reader refuses the whole pack for one.
    Chats,
    /// `shared.pack`: a link as in `Worktree`, with no rule of the copy list.
    Shared,
}

/// One thing that the writer puts into a pack.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackEntry {
    /// Its path in the pack: relative, parts joined with `/`. Every part of
    /// the path above it becomes a folder entry first, so the reader finds a
    /// parent before its child.
    pub path: String,
    /// Where it is on this disk. A file, a folder (walked: every entry below
    /// it, with `symlink_metadata`, no link followed) or a link (written as a
    /// link, with its target text).
    pub from: PathBuf,
}

/// What a pack holds.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct PackCount {
    /// Entries of every kind but the end.
    pub entries: u64,
    /// The bytes of the pack file, header and end included.
    pub bytes: u64,
}

/// Why a pack was not written or not read.
#[derive(Debug, thiserror::Error)]
pub enum PackError {
    /// The reader refused the pack (7.5). The text says why, for the log of
    /// the engine; a client reads only `DAMAGED`.
    #[error("the package is damaged: {0}")]
    Damaged(String),
    /// A name that the disk takes as one already made: a case or a Unicode
    /// form that the volume does not tell apart. The path, as in the pack.
    #[error("two files of the package have the same name on this disk: {0}")]
    SameName(String),
    /// The writer met more than `MOVE_PACK_ENTRIES_MAX` entries, or a path or
    /// a link target above `MOVE_PACK_PATH_MAX_BYTES`. The text says which.
    #[error("{0}")]
    TooLarge(String),
    /// A read or a write of the disk failed.
    #[error("{what} {path}: {source}")]
    Io {
        what: &'static str,
        path: PathBuf,
        source: std::io::Error,
    },
}

impl From<PackError> for EngineError {
    /// `Damaged`: `FAILED_PRECONDITION` `the package is damaged`, the cause in
    /// the log only. `SameName`: `FAILED_PRECONDITION` with its text.
    /// `TooLarge`: `LIMIT_EXCEEDED` with its text. `Io`: `INTERNAL`.
    fn from(error: PackError) -> EngineError {
        match error {
            PackError::Damaged(why) => {
                tracing::error!(why, "a pack of a move was refused");
                EngineError::new(ErrorCode::FailedPrecondition, DAMAGED)
            }
            PackError::SameName(path) => EngineError::new(ErrorCode::FailedPrecondition, format!("{SAME_NAME}{path}")),
            PackError::TooLarge(text) => EngineError::new(ErrorCode::LimitExceeded, text),
            error @ PackError::Io { .. } => EngineError::internal("a pack of a move", error),
        }
    }
}

/// Writes the pack `to` (a new file: an existing one is `Io`) from
/// `entries`, in their order, as 7.5 says: the header, a folder entry for
/// each parent of a path that no entry before named, then each entry (a
/// folder before what it holds; the entries of a folder in the order of
/// their names as bytes), then the end. A file's data is its bytes, a
/// link's data is its target text, a folder has size 0; `mode` is the
/// permission bits (`mode & 0o7777`). No link is followed. A FIFO, a socket
/// or a device is left out with a log line, and so is any link in a
/// `Chats` pack. An entry whose `from` is missing is `Io`.
///
/// `PackError::TooLarge` past `MOVE_PACK_ENTRIES_MAX` entries, or for a path
/// or a link target above `MOVE_PACK_PATH_MAX_BYTES`; the file `to` is
/// removed then. The writer applies no path rule of the reader: the source
/// writes only paths of its own folders.
pub fn write_pack(kind: PackKind, entries: &[PackEntry], to: &Path) -> Result<PackCount, PackError> {
    let _ = (kind, entries, to);
    not_built("E805")
}

/// Reads the pack `pack` into `into`, a folder that must not exist (its
/// parent must): the reader makes it, mode 0700, and every folder below it.
///
/// The whole pack is refused (`PackError::Damaged`, and `into` is removed
/// with what was written) for: another first 8 bytes; more than
/// `MOVE_PACK_ENTRIES_MAX` entries; a path or a link target above
/// `MOVE_PACK_PATH_MAX_BYTES`; a path that breaks the path rule of
/// CONTRACTS-6.md 3.1 (empty, absolute, an empty, `.` or `..` part, a NUL or
/// a control character, not UTF-8, a `.git` part in any case); a path whose
/// parent is not a folder entry that this pack made before it; a path seen
/// twice; an unknown kind; data shorter than its size; anything after the
/// end, or no end; a link in a `Chats` pack; in a `Worktree` or `Shared`
/// pack, a link whose target is absolute or, joined to the folder of the
/// link, leaves the root of the pack; in a `Worktree` pack, a link at
/// `.context` or at a path that a pattern of `copy_list` matches
/// (`copy::matches`).
///
/// Each file is made with `O_CREAT | O_EXCL | O_NOFOLLOW` and the mode
/// `mode & 0o777`; a folder with `mode & 0o777` once its entries are in; a
/// link only as a link. A name that the disk reports as made already
/// (`EEXIST` for a path this pack has not seen) is `PackError::SameName`.
pub fn read_pack(kind: PackKind, pack: &Path, into: &Path, copy_list: &[String]) -> Result<PackCount, PackError> {
    let _ = (kind, pack, into, copy_list);
    not_built("E805")
}
