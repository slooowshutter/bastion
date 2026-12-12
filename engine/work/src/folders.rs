//! Card E24. Folder tokens, the folder list for the picker, and the check
//! for a folder that iCloud syncs (CONTRACTS-2.md sections 5.2 and 5.4).
//! Only the disk and memory.

use std::collections::{HashMap, VecDeque};
use std::path::{Component, Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::{FOLDER_LIST_MAX, FOLDER_TOKENS_MAX};
use bastion_protocol::pb;

/// The table from token to folder, in memory. At most `FOLDER_TOKENS_MAX`
/// entries: above that, the oldest go.
#[derive(Debug, Default)]
pub struct FolderTokens {
    by_token: HashMap<String, PathBuf>,
    by_path: HashMap<PathBuf, String>,
    order: VecDeque<String>,
}

impl FolderTokens {
    pub fn new() -> FolderTokens {
        FolderTokens::default()
    }

    /// The token of a folder: 64 lower-case hex characters from 32 random
    /// bytes. The same path gets the same token again while it is in the table.
    pub fn token_for(&mut self, folder: &Path) -> String {
        if let Some(token) = self.by_path.get(folder) {
            return token.clone();
        }
        let token = random_token();
        while self.order.len() >= FOLDER_TOKENS_MAX {
            if let Some(oldest) = self.order.pop_front()
                && let Some(path) = self.by_token.remove(&oldest)
            {
                self.by_path.remove(&path);
            }
        }
        self.by_token.insert(token.clone(), folder.to_path_buf());
        self.by_path.insert(folder.to_path_buf(), token.clone());
        self.order.push_back(token.clone());
        token
    }

    /// The folder of a token. `None` for a token that this table does not have.
    pub fn folder_of(&self, token: &str) -> Option<PathBuf> {
        self.by_token.get(token).cloned()
    }

    /// How many tokens the table holds.
    pub fn len(&self) -> usize {
        self.by_token.len()
    }

    pub fn is_empty(&self) -> bool {
        self.by_token.is_empty()
    }
}

/// 32 random bytes as 64 lower-case hex characters.
fn random_token() -> String {
    let bytes = rand::random::<[u8; 32]>();
    let mut token = String::with_capacity(64);
    for byte in bytes {
        use std::fmt::Write as _;
        let _ = write!(token, "{byte:02x}");
    }
    token
}

/// The answer to `list_folder` for `folder`: its crumbs, the token of its
/// parent (empty at the top of the disk), its own token, and its folders by
/// the rules of 5.2. `is_project` says if a folder is the main folder of a
/// project. `NOT_FOUND` when `folder` is not a folder,
/// `INVALID_ARGUMENT` when it cannot be read.
pub fn list_folder(tokens: &mut FolderTokens, folder: &Path, is_project: &dyn Fn(&Path) -> bool) -> Result<pb::FolderList, EngineError> {
    let metadata =
        std::fs::metadata(folder).map_err(|error| EngineError::not_found(format!("{} is not a folder: {error}", folder.display())))?;
    if !metadata.is_dir() {
        return Err(EngineError::not_found(format!("{} is not a folder", folder.display())));
    }

    let read = std::fs::read_dir(folder).map_err(|error| EngineError::invalid(format!("cannot read {}: {error}", folder.display())))?;

    let mut kept = Vec::new();
    for entry in read {
        let entry = entry.map_err(|error| EngineError::invalid(format!("cannot read {}: {error}", folder.display())))?;
        let name = entry.file_name();
        let Some(name) = utf8_name(&name) else {
            continue;
        };
        if name.starts_with('.') {
            continue;
        }
        let path = entry.path();
        if is_folder(&entry, &path) {
            kept.push((name.to_string(), path));
        }
    }

    // Cut before the tokens: a folder that the cut drops needs none, and its
    // token would push out the tokens of the folders that stay.
    kept.sort_by(|a, b| a.0.to_lowercase().cmp(&b.0.to_lowercase()).then_with(|| a.0.cmp(&b.0)));
    kept.truncate(FOLDER_LIST_MAX);
    let entries = kept
        .into_iter()
        .map(|(name, path)| pb::FolderEntry {
            folder_token: tokens.token_for(&path),
            name,
            is_git: is_git(&path),
            is_project: is_project(&path),
        })
        .collect();

    let parent_token = match folder.parent() {
        Some(parent) => tokens.token_for(parent),
        None => String::new(),
    };
    let folder_token = tokens.token_for(folder);

    let crumbs = folder
        .components()
        .filter_map(|component| match component {
            Component::Normal(name) => Some(name.to_string_lossy().to_string()),
            _ => None,
        })
        .collect();

    Ok(pb::FolderList {
        crumbs,
        parent_token,
        folder_token,
        entries,
    })
}

/// A name that is not UTF-8 is left out of the list.
fn utf8_name(name: &std::ffi::OsStr) -> Option<&str> {
    name.to_str()
}

/// A directory, or a link that `metadata` resolves to a directory.
fn is_folder(entry: &std::fs::DirEntry, path: &Path) -> bool {
    match entry.file_type() {
        Ok(kind) if kind.is_dir() => true,
        Ok(kind) if kind.is_symlink() => std::fs::metadata(path).map(|meta| meta.is_dir()).unwrap_or(false),
        _ => false,
    }
}

/// `.git` as a folder or a file in `folder`.
fn is_git(folder: &Path) -> bool {
    match std::fs::symlink_metadata(folder.join(".git")) {
        Ok(meta) => meta.is_dir() || meta.is_file(),
        Err(_) => false,
    }
}

/// Why a main folder is refused because iCloud syncs it, or `None`.
/// `folder` is resolved already. `documents_synced` and
/// `desktop_synced` are the two Finder settings of 5.4. The text names
/// the setting to switch off.
pub fn icloud_refusal(folder: &Path, home: &Path, documents_synced: bool, desktop_synced: bool) -> Option<String> {
    if folder.starts_with(home.join("Library/Mobile Documents")) {
        return Some("The folder is inside iCloud Drive (~/Library/Mobile Documents), which iCloud syncs.".to_string());
    }
    if documents_synced && folder.starts_with(home.join("Documents")) {
        return Some(setting_refusal("Documents"));
    }
    if desktop_synced && folder.starts_with(home.join("Desktop")) {
        return Some(setting_refusal("Desktop"));
    }
    None
}

/// The text for a synced `Documents` or `Desktop`: it names the setting.
fn setting_refusal(which: &str) -> String {
    format!(
        "The folder is inside ~/{which}, which iCloud syncs. Switch off Desktop & Documents in \
         System Settings > iCloud > Drive."
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp() -> (tempfile::TempDir, std::path::PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let path = std::fs::canonicalize(dir.path()).expect("resolve");
        (dir, path)
    }

    #[test]
    fn e24_a_name_that_is_not_utf8_is_left_out() {
        use std::os::unix::ffi::OsStrExt;

        let (_dir, top) = temp();
        std::fs::create_dir_all(top.join("real")).expect("folder");
        let bad = std::ffi::OsStr::from_bytes(b"bad-\xff-name");
        // APFS refuses a name that is not UTF-8, so the disk cannot hold one.
        // When it can, the list is asked; either way the filter is checked.
        if std::fs::create_dir_all(top.join(bad)).is_ok() {
            let mut tokens = FolderTokens::new();
            let list = list_folder(&mut tokens, &top, &|_| false).expect("list");
            let names: Vec<&str> = list.entries.iter().map(|entry| entry.name.as_str()).collect();
            assert_eq!(names, ["real"]);
        }
        assert!(utf8_name(bad).is_none());
        assert!(utf8_name(std::ffi::OsStr::new("real")).is_some());
    }

    #[test]
    fn e24_a_dropped_token_comes_back_new() {
        let mut tokens = FolderTokens::new();
        let path = Path::new("/f/again");
        let old = tokens.token_for(path);
        for index in 1..FOLDER_TOKENS_MAX {
            tokens.token_for(&PathBuf::from(format!("/f/{index}")));
        }
        assert_eq!(tokens.len(), FOLDER_TOKENS_MAX);
        tokens.token_for(Path::new("/f/one-more"));
        assert_eq!(tokens.folder_of(&old), None, "the old token is dropped");
        let new = tokens.token_for(path);
        assert_ne!(new, old, "asked again, a new token");
        assert_eq!(tokens.folder_of(&new), Some(path.to_path_buf()));
    }

    #[test]
    fn bug_a_long_list_gives_tokens_only_to_the_folders_it_returns() {
        let (_dir, top) = temp();
        for index in 0..=FOLDER_LIST_MAX {
            std::fs::create_dir(top.join(format!("f{index:05}"))).expect("folder");
        }
        let mut tokens = FolderTokens::new();
        let first = tokens.token_for(Path::new("/older/picker"));
        for index in 0..FOLDER_TOKENS_MAX - FOLDER_LIST_MAX - 3 {
            tokens.token_for(&PathBuf::from(format!("/f/{index}")));
        }
        let list = list_folder(&mut tokens, &top, &|_| false).expect("list");
        assert_eq!(list.entries.len(), FOLDER_LIST_MAX);
        assert!(tokens.folder_of(&first).is_some(), "the token of another picker stays");
        assert!(list.entries.iter().all(|entry| tokens.folder_of(&entry.folder_token).is_some()));
    }

    #[test]
    fn e24_a_folder_that_cannot_be_read_is_invalid() {
        use std::os::unix::fs::PermissionsExt;

        let (_dir, top) = temp();
        let locked = top.join("locked");
        std::fs::create_dir_all(&locked).expect("folder");
        let mut perms = std::fs::metadata(&locked).expect("metadata").permissions();
        perms.set_mode(0o000);
        std::fs::set_permissions(&locked, perms).expect("mode");

        let mut tokens = FolderTokens::new();
        let result = list_folder(&mut tokens, &locked, &|_| false);

        let mut restore = std::fs::metadata(&locked).expect("metadata").permissions();
        restore.set_mode(0o755);
        std::fs::set_permissions(&locked, restore).expect("mode");

        let error = result.expect_err("cannot be read");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
    }
}
