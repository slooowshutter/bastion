//! Small helpers that several files of the crate had each written again
//! (fix wave "work", 25 Nov 2026): the atomic write of a file.

use std::fs::{File, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

/// Makes the new file `path` (never an existing one, and no link followed)
/// with `mode`, less the umask as `open` does, fills it with `fill`, and
/// syncs it to the disk. On any failure after the open the file is removed.
pub(crate) fn write_new(path: &Path, mode: u32, fill: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(mode)
        .custom_flags(rustix::fs::OFlags::NOFOLLOW.bits() as i32)
        .open(path)?;
    let written = fill(&mut file).and_then(|()| file.sync_all());
    if written.is_err() {
        drop(file);
        remove_left(path);
    }
    written
}

/// The atomic write: `write_new` of `temp`, then a rename of `temp` over
/// `target`. A reader sees the old file or the new one, never a part, and
/// `temp` never stays behind after a failure.
pub(crate) fn write_via(temp: &Path, target: &Path, mode: u32, fill: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    write_new(temp, mode, fill)?;
    std::fs::rename(temp, target).inspect_err(|_| remove_left(temp))
}

/// `write_via` with `data`, and a temporary name beside `target` that no
/// other write takes.
pub(crate) fn write_atomic(target: &Path, mode: u32, data: &[u8]) -> io::Result<()> {
    write_via(&temp_beside(target), target, mode, |file| file.write_all(data))
}

/// `.<name>.pitwall-<random>.tmp` in the folder of `target`.
pub(crate) fn temp_beside(target: &Path) -> PathBuf {
    let name = target.file_name().map_or_else(|| "file".into(), |name| name.to_string_lossy());
    target.with_file_name(format!(".{name}.pitwall-{:032x}.tmp", rand::random::<u128>()))
}

/// Removes a file that a failed write made; a removal that fails too is a
/// `warn` line with its cause.
fn remove_left(path: &Path) {
    if let Err(error) = std::fs::remove_file(path)
        && error.kind() != io::ErrorKind::NotFound
    {
        tracing::warn!(path = %path.display(), %error, "a file of a failed write could not be removed");
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;

    use super::*;

    fn names(folder: &Path) -> Vec<String> {
        let mut names: Vec<String> = std::fs::read_dir(folder)
            .expect("read")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    }

    #[test]
    fn fix_work_an_atomic_write_replaces_the_file_and_leaves_nothing_else() {
        let dir = tempfile::tempdir().expect("temp");
        let target = dir.path().join("secrets.json");
        std::fs::write(&target, "old").expect("old");
        write_atomic(&target, 0o600, b"new").expect("written");
        assert_eq!(std::fs::read_to_string(&target).expect("read"), "new");
        let mode = std::fs::metadata(&target).expect("meta").permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        assert_eq!(names(dir.path()), ["secrets.json"]);
    }

    #[test]
    fn fix_work_a_failed_write_leaves_the_old_file_and_no_temporary_one() {
        let dir = tempfile::tempdir().expect("temp");
        let target = dir.path().join("file");
        std::fs::write(&target, "old").expect("old");
        let temp = dir.path().join("file.new");
        let error = write_via(&temp, &target, 0o644, |_| Err(io::Error::other("the disk is full"))).expect_err("fails");
        assert_eq!(error.to_string(), "the disk is full");
        // A rename that fails: the target is a folder.
        std::fs::create_dir(dir.path().join("folder")).expect("folder");
        std::fs::write(dir.path().join("folder/x"), "x").expect("x");
        write_atomic(&dir.path().join("folder"), 0o644, b"new").expect_err("a full folder is not replaced");
        assert_eq!(std::fs::read_to_string(&target).expect("read"), "old");
        assert_eq!(names(dir.path()), ["file", "folder"]);
    }

    #[test]
    fn fix_work_a_new_file_never_takes_an_existing_name_or_follows_a_link() {
        let dir = tempfile::tempdir().expect("temp");
        let outside = dir.path().join("outside");
        std::fs::write(&outside, "the owner's").expect("outside");
        let link = dir.path().join("link");
        std::os::unix::fs::symlink(&outside, &link).expect("link");
        write_new(&link, 0o600, |file| file.write_all(b"x")).expect_err("a link");
        write_new(&outside, 0o600, |file| file.write_all(b"x")).expect_err("there");
        assert_eq!(std::fs::read_to_string(&outside).expect("read"), "the owner's");
        assert!(std::fs::symlink_metadata(&link).expect("still there").is_symlink());
    }
}
