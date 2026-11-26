//! The backup that `Store::open` writes before it migrates an old database,
//! and puts back when the check after the migration fails.

use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use rusqlite::Connection;

use crate::{Result, StoreError};

/// How many backups of one database stay.
const KEEP: usize = 3;

fn failed(path: &Path) -> StoreError {
    StoreError::Backup(path.display().to_string())
}

/// The path of the backup of `path` at version `found`.
fn backup_path(path: &Path, found: u32) -> Option<PathBuf> {
    let name = path.file_name()?.to_str()?;
    Some(path.with_file_name(format!("{name}.v{found}.bak")))
}

/// Writes `<file name>.v<found>.bak` beside the database, with mode 0600, and
/// keeps the three backups with the highest version numbers. `VACUUM INTO`
/// reads through the connection, so pages that are still in the `-wal` file
/// are in the copy. The path of the backup.
pub(crate) fn write(conn: &Connection, path: &Path, found: u32) -> Result<PathBuf> {
    let target = backup_path(path, found).ok_or_else(|| failed(path))?;
    let text = target.to_str().ok_or_else(|| failed(&target))?;
    // `VACUUM INTO` refuses a file that is not empty.
    match std::fs::remove_file(&target) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => {
            tracing::warn!(path = %target.display(), %error, "an old backup could not be replaced");
            return Err(failed(&target));
        }
    }
    // Made empty with mode 0600 first, so no byte of the store is ever in a
    // file that others may read: `VACUUM INTO` writes into an empty file.
    if let Err(error) = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&target) {
        tracing::warn!(path = %target.display(), %error, "the backup could not be made");
        return Err(failed(&target));
    }
    let sql = format!("VACUUM INTO '{}'", text.replace('\'', "''"));
    if let Err(error) = conn.execute_batch(&sql) {
        tracing::warn!(path = %target.display(), %error, "the backup could not be written");
        // Nothing half-written stays.
        remove_half(&target);
        return Err(failed(&target));
    }
    if let Err(error) = std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o600)) {
        tracing::warn!(path = %target.display(), %error, "the mode of the backup could not be set");
        remove_half(&target);
        return Err(failed(&target));
    }
    prune(path);
    Ok(target)
}

/// Removes a backup that was not written whole. A failure is logged: the
/// open fails anyway, and the next one replaces the file.
fn remove_half(target: &Path) {
    if let Err(error) = std::fs::remove_file(target)
        && error.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(path = %target.display(), %error, "a backup that is not whole could not be removed");
    }
}

/// Puts the backup `backup` in the place of the database `path`, whose
/// connection is closed: a copy beside it (mode 0600) is renamed over it,
/// after the `-wal` and `-shm` files of the failed migration are gone, so
/// that no page of them is read with the backup. The backup stays.
pub(crate) fn restore(backup: &Path, path: &Path) -> std::io::Result<()> {
    let name = path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or_else(|| std::io::Error::other(format!("{} has no file name", path.display())))?;
    let copy = path.with_file_name(format!("{name}.restore"));
    let copied = std::fs::copy(backup, &copy).and_then(|_| std::fs::set_permissions(&copy, std::fs::Permissions::from_mode(0o600)));
    if let Err(error) = copied {
        if let Err(left) = std::fs::remove_file(&copy)
            && left.kind() != std::io::ErrorKind::NotFound
        {
            tracing::warn!(path = %copy.display(), error = %left, "a half copy of the backup could not be removed");
        }
        return Err(error);
    }
    for suffix in ["-wal", "-shm"] {
        match std::fs::remove_file(path.with_file_name(format!("{name}{suffix}"))) {
            Ok(()) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => return Err(error),
        }
    }
    std::fs::rename(&copy, path)
}

/// The backups beside the database at `path` (the text of
/// `Connection::path`), for the text of an error: "The backups beside it:
/// <names>." from the lowest version, or "There is no backup beside it.".
pub(crate) fn shown(path: Option<&str>) -> String {
    let mut found = path
        .filter(|path| !path.is_empty())
        .map(|path| list(Path::new(path)))
        .unwrap_or_default();
    found.sort_by_key(|(version, _)| *version);
    let names: Vec<String> = found
        .iter()
        .filter_map(|(_, file)| Some(file.file_name()?.to_string_lossy().into_owned()))
        .collect();
    if names.is_empty() {
        "There is no backup beside it.".to_string()
    } else {
        format!("The backups beside it: {}.", names.join(", "))
    }
}

/// The number in `<name>.v<number>.bak`, when `file` has exactly that form.
fn version_of(name: &str, file: &str) -> Option<u64> {
    let digits = file.strip_prefix(name)?.strip_prefix(".v")?.strip_suffix(".bak")?;
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

/// The backups of this database, with their version, in no order. A folder
/// that cannot be read is logged and gives none.
fn list(path: &Path) -> Vec<(u64, PathBuf)> {
    let (Some(name), Some(folder)) = (path.file_name().and_then(|n| n.to_str()), path.parent()) else {
        return Vec::new();
    };
    let folder = if folder.as_os_str().is_empty() { Path::new(".") } else { folder };
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) => {
            tracing::warn!(path = %folder.display(), %error, "the backups could not be listed");
            return Vec::new();
        }
    };
    entries
        .flatten()
        .filter_map(|entry| {
            let file = entry.file_name();
            Some((version_of(name, file.to_str()?)?, entry.path()))
        })
        .collect()
}

/// Removes every backup of this database but the `KEEP` of highest version.
/// A failure is logged: an extra old backup is no reason to stop the open.
fn prune(path: &Path) {
    let mut found = list(path);
    found.sort_by_key(|(version, _)| std::cmp::Reverse(*version));
    for (_, old) in found.into_iter().skip(KEEP) {
        if let Err(error) = std::fs::remove_file(&old) {
            tracing::warn!(path = %old.display(), %error, "an old backup could not be removed");
        }
    }
}
