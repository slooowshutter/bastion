//! Card E21. Shared folders, the `.context` folder and the exclude file
//! (CONTRACTS-2.md section 6.1 "The shared folders", and 6.5). Only the disk.

use std::collections::BTreeSet;
use std::io::ErrorKind;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};

use pitwall_core::EngineError;
use pitwall_protocol::pb;

/// A number that no other call in this process shares, for the temp file.
static TEMP_SEQUENCE: AtomicU64 = AtomicU64::new(0);

/// The error of a state that does not allow the work (the code of section 6.1).
fn precondition(message: impl Into<String>) -> EngineError {
    EngineError::new(pb::ErrorCode::FailedPrecondition, message)
}

/// True when git tracks `entry` or a path under it. `data` does not match
/// `database/x`: the part after `entry` must start with `/`.
fn is_tracked(entry: &str, tracked: &BTreeSet<String>) -> bool {
    if tracked.contains(entry) {
        return true;
    }
    let under = format!("{entry}/");
    tracked.iter().any(|path| path.starts_with(&under))
}

/// True when `content` holds `line` as a whole line. A line that ends with a
/// `\r` (a file from Windows) still matches the text without it. Every other
/// line stays exactly as it is.
fn has_line(content: &str, line: &str) -> bool {
    content
        .split('\n')
        .any(|existing| existing.strip_suffix('\r').unwrap_or(existing) == line)
}

/// Adds `line` to the exclude file when the file does not have that exact
/// line. Every other line stays as it is. The file and its folder are made
/// when they are missing. A file that does not end with a line end gets one
/// before the new line. Written as a new file beside it, then a rename.
/// Returns true when the line was added.
pub fn add_exclude_line(exclude_file: &Path, line: &str) -> Result<bool, EngineError> {
    let existing = match std::fs::read_to_string(exclude_file) {
        Ok(text) => text,
        Err(error) if error.kind() == ErrorKind::NotFound => String::new(),
        Err(error) => {
            return Err(EngineError::internal("read the exclude file", error));
        }
    };
    if has_line(&existing, line) {
        return Ok(false);
    }

    let mut content = existing;
    if !content.is_empty() && !content.ends_with('\n') {
        content.push('\n');
    }
    content.push_str(line);
    content.push('\n');

    let parent = exclude_file
        .parent()
        .ok_or_else(|| EngineError::internal("write the exclude file", "the path has no folder"))?;
    std::fs::create_dir_all(parent).map_err(|error| EngineError::internal("make the folder of the exclude file", error))?;

    let name = exclude_file.file_name().and_then(|name| name.to_str()).unwrap_or("exclude");
    let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
    let temp = parent.join(format!(".{name}.pitwall-{sequence}.tmp"));

    std::fs::write(&temp, content).map_err(|error| EngineError::internal("write the exclude file", error))?;
    if let Err(error) = std::fs::rename(&temp, exclude_file) {
        let _ = std::fs::remove_file(&temp);
        return Err(EngineError::internal("replace the exclude file", error));
    }
    Ok(true)
}

/// What `link_shared` found at the place of the link in the worktree.
enum Place {
    /// Nothing is there.
    Missing,
    /// A link that already points at the real folder.
    Linked,
    /// A real folder with nothing in it.
    EmptyDir,
}

/// Looks at everything that can refuse the entry, before anything is made.
fn check_place(main: &Path, worktree: &Path, entry: &str) -> Result<Place, EngineError> {
    let real = main.join(entry);
    match std::fs::metadata(&real) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => return Err(precondition(format!("{entry} is not a folder in the main folder"))),
        Err(error) if error.kind() == ErrorKind::NotFound => {}
        Err(error) => {
            return Err(EngineError::internal("look at the shared folder", error));
        }
    }

    let link = worktree.join(entry);
    match std::fs::symlink_metadata(&link) {
        Ok(meta) => {
            let kind = meta.file_type();
            if kind.is_symlink() {
                let target = std::fs::read_link(&link).map_err(|error| EngineError::internal("read the link", error))?;
                if target != real {
                    return Err(precondition(format!("{entry} is a link that points somewhere else")));
                }
                Ok(Place::Linked)
            } else if kind.is_dir() {
                let mut entries = std::fs::read_dir(&link).map_err(|error| EngineError::internal("read the worktree folder", error))?;
                if entries.next().is_some() {
                    return Err(precondition(format!("{entry} is a folder with something in it")));
                }
                Ok(Place::EmptyDir)
            } else {
                Err(precondition(format!("{entry} is a file in the worktree")))
            }
        }
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(Place::Missing),
        Err(error) => Err(EngineError::internal("look at the place of the link", error)),
    }
}

/// Makes the link `<worktree>/<entry>` point at `<main>/<entry>`. The real
/// folder is made first when it is missing.
fn place_link(main: &Path, worktree: &Path, entry: &str, place: Place) -> Result<(), EngineError> {
    let real = main.join(entry);
    std::fs::create_dir_all(&real).map_err(|error| EngineError::internal("make the shared folder", error))?;

    let link = worktree.join(entry);
    match place {
        Place::Linked => Ok(()),
        Place::Missing | Place::EmptyDir => {
            if matches!(place, Place::EmptyDir) {
                std::fs::remove_dir(&link).map_err(|error| EngineError::internal("remove the empty folder", error))?;
            }
            if let Some(parent) = link.parent() {
                std::fs::create_dir_all(parent).map_err(|error| EngineError::internal("make the folder above the link", error))?;
            }
            std::os::unix::fs::symlink(&real, &link).map_err(|error| EngineError::internal("make the link", error))
        }
    }
}

/// One entry of `shared_folders`: steps 1 to 5 of the contract.
/// `tracked` holds the paths that git tracks in the worktree: when `entry`
/// or a path under it is in there, the answer is `FAILED_PRECONDITION`
/// with the path. A second call for the same entry changes nothing.
pub fn link_shared(main: &Path, worktree: &Path, entry: &str, tracked: &BTreeSet<String>, exclude_file: &Path) -> Result<(), EngineError> {
    if is_tracked(entry, tracked) {
        return Err(precondition(format!("git tracks {entry}")));
    }
    let place = check_place(main, worktree, entry)?;

    place_link(main, worktree, entry, place)?;
    add_exclude_line(exclude_file, &format!("/{entry}"))?;
    Ok(())
}

/// Makes `.context/` in the worktree (it may exist) and adds the line
/// `.context/` to the exclude file.
pub fn make_context(worktree: &Path, exclude_file: &Path) -> Result<(), EngineError> {
    std::fs::create_dir_all(worktree.join(".context")).map_err(|error| EngineError::internal("make the context folder", error))?;
    add_exclude_line(exclude_file, ".context/")?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folders() -> (tempfile::TempDir, std::path::PathBuf, std::path::PathBuf, std::path::PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (main, worktree) = (top.join("main"), top.join("w"));
        std::fs::create_dir_all(&main).expect("main");
        std::fs::create_dir_all(&worktree).expect("worktree");
        let exclude = main.join(".git/info/exclude");
        (dir, main, worktree, exclude)
    }

    #[test]
    fn e21_a_link_that_points_somewhere_else_is_refused_and_stays() {
        let (_dir, main, worktree, exclude) = folders();
        let elsewhere = main.join("elsewhere");
        std::fs::create_dir_all(&elsewhere).expect("elsewhere");
        let link = worktree.join("data");
        std::os::unix::fs::symlink(&elsewhere, &link).expect("link");
        let error = link_shared(&main, &worktree, "data", &BTreeSet::new(), &exclude).expect_err("a link that points somewhere else");
        assert_eq!(error.code, pb::ErrorCode::FailedPrecondition);
        assert_eq!(std::fs::read_link(&link).expect("target"), elsewhere);
        assert!(!main.join("data").exists());
        assert!(!exclude.exists());
    }

    #[test]
    fn e21_a_plain_file_at_the_link_place_is_refused() {
        let (_dir, main, worktree, exclude) = folders();
        let link = worktree.join("data");
        std::fs::write(&link, "work\n").expect("file");
        let error = link_shared(&main, &worktree, "data", &BTreeSet::new(), &exclude).expect_err("a file at the place of the link");
        assert_eq!(error.code, pb::ErrorCode::FailedPrecondition);
        assert!(link.is_file());
        assert!(!exclude.exists());
    }

    #[test]
    fn e21_windows_line_ends_stay_on_old_lines() {
        let dir = tempfile::tempdir().expect("temp dir");
        let exclude = dir.path().join("exclude");
        std::fs::write(&exclude, "a\r\nb\r\n").expect("write");
        assert!(
            !add_exclude_line(&exclude, "b").expect("matches"),
            "an old Windows line still matches"
        );
        assert!(add_exclude_line(&exclude, "c").expect("add"));
        assert_eq!(
            std::fs::read(&exclude).expect("read"),
            b"a\r\nb\r\nc\n",
            "the old lines keep their \\r\\n"
        );
    }
}
