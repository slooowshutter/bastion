//! The backup that `Store::open` writes before it migrates an old database.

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
/// are in the copy.
pub(crate) fn write(conn: &Connection, path: &Path, found: u32) -> Result<()> {
    let target = backup_path(path, found).ok_or_else(|| failed(path))?;
    let text = target.to_str().ok_or_else(|| failed(&target))?;
    // `VACUUM INTO` refuses a file that exists.
    match std::fs::remove_file(&target) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => {
            tracing::warn!(path = %target.display(), %error, "an old backup could not be replaced");
            return Err(failed(&target));
        }
    }
    let sql = format!("VACUUM INTO '{}'", text.replace('\'', "''"));
    if let Err(error) = conn.execute_batch(&sql) {
        tracing::warn!(path = %target.display(), %error, "the backup could not be written");
        // Nothing half-written stays.
        let _ = std::fs::remove_file(&target);
        return Err(failed(&target));
    }
    use std::os::unix::fs::PermissionsExt;
    if let Err(error) = std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o600)) {
        tracing::warn!(path = %target.display(), %error, "the mode of the backup could not be set");
        let _ = std::fs::remove_file(&target);
        return Err(failed(&target));
    }
    prune(path);
    Ok(())
}

/// The number in `<name>.v<number>.bak`, when `file` has exactly that form.
fn version_of(name: &str, file: &str) -> Option<u64> {
    let digits = file.strip_prefix(name)?.strip_prefix(".v")?.strip_suffix(".bak")?;
    if digits.is_empty() || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok()
}

/// Removes every backup of this database but the `KEEP` of highest version.
/// A failure is logged: an extra old backup is no reason to stop the open.
fn prune(path: &Path) {
    let (Some(name), Some(folder)) = (path.file_name().and_then(|n| n.to_str()), path.parent()) else {
        return;
    };
    let folder = if folder.as_os_str().is_empty() { Path::new(".") } else { folder };
    let entries = match std::fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(error) => {
            tracing::warn!(path = %folder.display(), %error, "the backups could not be listed");
            return;
        }
    };
    let mut found: Vec<(u64, PathBuf)> = entries
        .flatten()
        .filter_map(|entry| {
            let file = entry.file_name();
            Some((version_of(name, file.to_str()?)?, entry.path()))
        })
        .collect();
    found.sort_by_key(|(version, _)| std::cmp::Reverse(*version));
    for (_, old) in found.into_iter().skip(KEEP) {
        if let Err(error) = std::fs::remove_file(&old) {
            tracing::warn!(path = %old.display(), %error, "an old backup could not be removed");
        }
    }
}
