//! Card E24. Folder tokens, the folder list for the picker, and the check
//! for a folder that iCloud syncs (CONTRACTS-2.md sections 5.2 and 5.4).
//! Only the disk and memory.

// The stubs do not use their arguments. Card E24 removes this line.
#![allow(unused_variables)]
use std::path::{Path, PathBuf};

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

/// The table from token to folder, in memory. At most `FOLDER_TOKENS_MAX`
/// entries: above that, the oldest go.
#[derive(Debug, Default)]
pub struct FolderTokens {
    _private: (),
}

impl FolderTokens {
    pub fn new() -> FolderTokens {
        not_built("E24")
    }

    /// The token of a folder: 64 lower-case hex characters from 32 random
    /// bytes. The same path gets the same token again while it is in the table.
    pub fn token_for(&mut self, folder: &Path) -> String {
        not_built("E24")
    }

    /// The folder of a token. `None` for a token that this table does not have.
    pub fn folder_of(&self, token: &str) -> Option<PathBuf> {
        not_built("E24")
    }

    /// How many tokens the table holds.
    pub fn len(&self) -> usize {
        not_built("E24")
    }

    pub fn is_empty(&self) -> bool {
        not_built("E24")
    }
}

/// The answer to `list_folder` for `folder`: its crumbs, the token of its
/// parent (empty at the top of the disk), its own token, and its folders by
/// the rules of 5.2. `is_project` says if a folder is the main folder of a
/// project. `NOT_FOUND` when `folder` is not a folder,
/// `INVALID_ARGUMENT` when it cannot be read.
pub fn list_folder(tokens: &mut FolderTokens, folder: &Path, is_project: &dyn Fn(&Path) -> bool) -> Result<pb::FolderList, EngineError> {
    not_built("E24")
}

/// Why a main folder is refused because iCloud syncs it, or `None`.
/// `folder` is resolved already. `documents_synced` and
/// `desktop_synced` are the two Finder settings of 5.4. The text names
/// the setting to switch off.
pub fn icloud_refusal(folder: &Path, home: &Path, documents_synced: bool, desktop_synced: bool) -> Option<String> {
    not_built("E24")
}
