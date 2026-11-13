//! Card E45 (lead). Moving a file or a folder for an archive and for its
//! restore (CONTRACTS-6.md 7.4 step 5 and 7.5 step 4), so that no byte is
//! lost at any moment: the place that keeps a file is written before the
//! file is removed from where it was, and a move that stopped in the middle
//! (a crash, a full disk) can run again.
//!
//! Only the disk, and not async: the caller decides on which thread it runs
//! (the exception to rule 9 of AGENTS.md, as for `copy.rs`).

use std::io::{ErrorKind, Read};
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};

/// What happens when the target holds something else at the place of a
/// file that moves.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Conflict {
    /// The move stops with `MoveError::Taken`. Nothing is written over.
    Refuse,
    /// The file that moves gets a name beside the one that is there:
    /// `<name>.pitwall-kept-<n>`. Both stay.
    Beside,
    /// The file that moves takes the place. Only for a target that the
    /// engine itself just made from something that it still holds: the
    /// files of a checkpoint in a new worktree, the git folder of a new
    /// worktree.
    Replace,
}

#[derive(Debug, thiserror::Error)]
pub enum MoveError {
    /// The target holds another file at this place, and `Conflict::Refuse`.
    #[error("{0} is there already, with other bytes")]
    Taken(PathBuf),
    #[error("{what} {path}: {source}")]
    Io {
        what: &'static str,
        path: PathBuf,
        source: std::io::Error,
    },
}

fn io(what: &'static str, path: &Path) -> impl FnOnce(std::io::Error) -> MoveError {
    let path = path.to_path_buf();
    move |source| MoveError::Io { what, path, source }
}

/// What is at a path, with no link followed. `None`: nothing.
fn look(path: &Path) -> Result<Option<std::fs::Metadata>, MoveError> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) => Ok(Some(meta)),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(error) => Err(io("look at", path)(error)),
    }
}

/// Moves `src` to `dest`. A `src` that is not there is no error: it moved
/// already.
///
/// With nothing at `dest`: a rename. Across two disks: a copy to a new file
/// beside `dest` (`<name>.pitwall-part-<random>`, made new, never an old
/// file), `fsync`, a rename to `dest`, and only then the removal of the
/// source, file by file. A kill in the middle can leave such a part file.
///
/// With a folder at both places, each entry of `src` moves into `dest` by
/// these same rules, and the empty `src` is removed. With the same bytes at
/// both places (a move across two disks that stopped before the removal),
/// the source is removed. With something else at `dest`: `conflict` says.
///
/// No link is followed: a link moves as a link.
pub fn move_into(src: &Path, dest: &Path, conflict: Conflict) -> Result<(), MoveError> {
    move_tree(src, dest, conflict, &|from, to| std::fs::rename(from, to))
}

type Rename<'a> = &'a dyn Fn(&Path, &Path) -> std::io::Result<()>;

/// `move_into`, with the rename given: a test passes one that fails as a
/// rename across two disks does.
fn move_tree(src: &Path, dest: &Path, conflict: Conflict, rename: Rename<'_>) -> Result<(), MoveError> {
    let Some(from) = look(src)? else { return Ok(()) };
    let Some(to) = look(dest)? else {
        if let Some(parent) = dest.parent() {
            std::fs::create_dir_all(parent).map_err(io("make the folder", parent))?;
        }
        return match rename(src, dest) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == ErrorKind::CrossesDevices => copy_over(src, &from, dest, conflict, rename),
            Err(error) => Err(io("move", src)(error)),
        };
    };
    if from.is_dir() && to.is_dir() {
        return merge(src, dest, conflict, rename);
    }
    if same(src, &from, dest, &to)? {
        // `dest` keeps these bytes: the source can go.
        return std::fs::remove_file(src).map_err(io("remove the moved", src));
    }
    match conflict {
        Conflict::Refuse => Err(MoveError::Taken(dest.to_path_buf())),
        Conflict::Beside => move_tree(src, &free_beside(dest)?, conflict, rename),
        // A rename takes the place of a file in one step.
        Conflict::Replace => match rename(src, dest) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == ErrorKind::CrossesDevices => copy_over(src, &from, dest, conflict, rename),
            Err(error) => Err(io("move", src)(error)),
        },
    }
}

/// Syncs a folder: the names in it are on the disk after that.
fn sync_folder(folder: &Path) -> Result<(), MoveError> {
    std::fs::File::open(folder)
        .and_then(|folder| folder.sync_all())
        .map_err(io("sync the folder", folder))
}

/// Every entry of the folder `src` into the folder `dest`, then the
/// removal of the empty `src`.
fn merge(src: &Path, dest: &Path, conflict: Conflict, rename: Rename<'_>) -> Result<(), MoveError> {
    for entry in std::fs::read_dir(src).map_err(io("read the folder", src))? {
        let name = entry.map_err(io("read the folder", src))?.file_name();
        move_tree(&src.join(&name), &dest.join(&name), conflict, rename)?;
    }
    // Only an empty folder goes: `remove_dir` removes nothing else.
    std::fs::remove_dir(src).map_err(io("remove the moved folder", src))
}

/// The first name `<dest>.pitwall-kept-<n>` that nothing has.
fn free_beside(dest: &Path) -> Result<PathBuf, MoveError> {
    let name = dest.file_name().unwrap_or_default().to_os_string();
    for n in 1u32.. {
        let mut beside = name.clone();
        beside.push(format!(".pitwall-kept-{n}"));
        let candidate = dest.with_file_name(beside);
        if look(&candidate)?.is_none() {
            return Ok(candidate);
        }
    }
    Err(MoveError::Taken(dest.to_path_buf()))
}

/// True when both places hold the same thing: two links to the same
/// target, or two plain files with the same bytes.
fn same(src: &Path, from: &std::fs::Metadata, dest: &Path, to: &std::fs::Metadata) -> Result<bool, MoveError> {
    if from.file_type().is_symlink() && to.file_type().is_symlink() {
        let first = std::fs::read_link(src).map_err(io("read the link", src))?;
        let second = std::fs::read_link(dest).map_err(io("read the link", dest))?;
        return Ok(first == second);
    }
    if !(from.file_type().is_file() && to.file_type().is_file()) || from.len() != to.len() {
        return Ok(false);
    }
    same_bytes(src, dest).map_err(io("compare", src))
}

/// True when the two plain files hold the same bytes.
pub fn same_bytes(first: &Path, second: &Path) -> std::io::Result<bool> {
    let (mut first, mut second) = (std::fs::File::open(first)?, std::fs::File::open(second)?);
    let (mut a, mut b) = (vec![0u8; 64 * 1024], vec![0u8; 64 * 1024]);
    loop {
        let got = first.read(&mut a)?;
        if got == 0 {
            // The second must be at its end too.
            return Ok(second.read(&mut b)? == 0);
        }
        match second.read_exact(&mut b[..got]) {
            Ok(()) => {}
            // The second is shorter.
            Err(error) if error.kind() == ErrorKind::UnexpectedEof => return Ok(false),
            Err(error) => return Err(error),
        }
        if a[..got] != b[..got] {
            return Ok(false);
        }
    }
}

/// The move across two disks: `dest` is written and synced first, then the
/// source is removed.
fn copy_over(src: &Path, from: &std::fs::Metadata, dest: &Path, conflict: Conflict, rename: Rename<'_>) -> Result<(), MoveError> {
    let kind = from.file_type();
    if kind.is_dir() {
        std::fs::DirBuilder::new()
            .mode(from.permissions().mode() | 0o700)
            .create(dest)
            .map_err(io("make the folder", dest))?;
        // The name of the new folder must be on the disk before a source
        // under it goes.
        if let Some(parent) = dest.parent() {
            sync_folder(parent)?;
        }
        return merge(src, dest, conflict, rename);
    }
    if kind.is_symlink() {
        let target = std::fs::read_link(src).map_err(io("read the link", src))?;
        // With `Replace` a file can be at the place.
        if look(dest)?.is_some() {
            std::fs::remove_file(dest).map_err(io("replace", dest))?;
        }
        std::os::unix::fs::symlink(target, dest).map_err(io("make the link", dest))?;
    } else if kind.is_file() {
        // A new file with a name that nothing has: `create_new` never
        // writes into a file that is there, and never follows a link.
        let mut part = dest.file_name().unwrap_or_default().to_os_string();
        part.push(format!(".pitwall-part-{:032x}", rand::random::<u128>()));
        let part = dest.with_file_name(part);
        let written = (|| -> std::io::Result<()> {
            let mut reader = std::fs::File::open(src)?;
            let mut file = std::fs::File::options().write(true).create_new(true).open(&part)?;
            std::io::copy(&mut reader, &mut file)?;
            file.set_permissions(from.permissions())?;
            file.set_modified(from.modified()?)?;
            file.sync_all()?;
            std::fs::rename(&part, dest)
        })();
        if let Err(error) = written {
            // Only when this call made it: a name that was taken is not ours.
            if error.kind() != ErrorKind::AlreadyExists {
                let _ = std::fs::remove_file(&part);
            }
            return Err(io("copy", src)(error));
        }
    } else {
        // A socket or a pipe holds no bytes to keep.
        tracing::info!(path = %src.display(), "a special file is not kept: it has no content");
    }
    // The name of the copy must be on the disk before the source goes.
    if let Some(parent) = dest.parent() {
        sync_folder(parent)?;
    }
    std::fs::remove_file(src).map_err(io("remove the moved", src))
}

/// Removes the folder `top` and the folders in it when no file is in any
/// of them: only `remove_dir` runs, which removes nothing but an empty
/// folder. True when `top` is gone.
pub fn remove_empty_tree(top: &Path) -> bool {
    if let Ok(entries) = std::fs::read_dir(top) {
        for entry in entries.flatten() {
            if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                remove_empty_tree(&entry.path());
            }
        }
    }
    match std::fs::remove_dir(top) {
        Ok(()) => true,
        Err(error) => error.kind() == ErrorKind::NotFound,
    }
}

/// True when every folder between `root` and the last part of `relative`
/// is a real folder, and not a link: a move under `root` then touches
/// nothing outside it.
pub fn stays_inside(root: &Path, relative: &Path) -> bool {
    let mut here = root.to_path_buf();
    let mut parts = relative.components().peekable();
    while let Some(part) = parts.next() {
        if !matches!(part, std::path::Component::Normal(_)) {
            return false;
        }
        if parts.peek().is_none() {
            return true;
        }
        here.push(part);
        if !std::fs::symlink_metadata(&here).is_ok_and(|meta| meta.is_dir()) {
            return false;
        }
    }
    false
}

/// The bytes of a file, or of every plain file of a folder, with no link
/// followed.
pub fn tree_bytes(path: &Path) -> u64 {
    let Ok(meta) = std::fs::symlink_metadata(path) else { return 0 };
    if !meta.is_dir() {
        return meta.len();
    }
    let Ok(entries) = std::fs::read_dir(path) else { return 0 };
    entries.flatten().map(|entry| tree_bytes(&entry.path())).sum()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(path: &Path, text: &str) {
        std::fs::create_dir_all(path.parent().expect("parent")).expect("folders");
        std::fs::write(path, text).expect("write");
    }

    fn read(path: &Path) -> String {
        std::fs::read_to_string(path).expect("read")
    }

    /// A rename that fails as one across two disks does.
    fn other_disk(_: &Path, _: &Path) -> std::io::Result<()> {
        Err(std::io::Error::from(ErrorKind::CrossesDevices))
    }

    #[test]
    fn e45_a_move_is_a_rename_and_a_second_one_does_nothing() {
        let dir = tempfile::tempdir().expect("temp");
        let (src, dest) = (dir.path().join("w/data"), dir.path().join("keep/deep/data"));
        write(&src.join("a/big.bin"), "bytes");
        std::os::unix::fs::symlink("/nowhere", src.join("link")).expect("link");
        move_into(&src, &dest, Conflict::Refuse).expect("move");
        assert!(!src.exists());
        assert_eq!(read(&dest.join("a/big.bin")), "bytes");
        assert_eq!(std::fs::read_link(dest.join("link")).expect("link"), Path::new("/nowhere"));
        // The source is gone: the move ran already.
        move_into(&src, &dest, Conflict::Refuse).expect("again");
        assert_eq!(read(&dest.join("a/big.bin")), "bytes");
    }

    #[test]
    fn e45_across_two_disks_the_copy_is_there_before_the_source_goes() {
        let dir = tempfile::tempdir().expect("temp");
        let (src, dest) = (dir.path().join("w/data"), dir.path().join("keep/data"));
        write(&src.join("a/one.txt"), "one");
        write(&src.join("two.sh"), "two");
        std::fs::set_permissions(src.join("two.sh"), std::fs::Permissions::from_mode(0o755)).expect("mode");
        std::os::unix::fs::symlink("a/one.txt", src.join("link")).expect("link");
        let old = std::time::SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(1_000_000_000);
        std::fs::File::options()
            .write(true)
            .open(src.join("two.sh"))
            .and_then(|file| file.set_modified(old))
            .expect("time");
        move_tree(&src, &dest, Conflict::Refuse, &other_disk).expect("move");
        assert!(!src.exists(), "the source is removed after the copy");
        assert_eq!(read(&dest.join("a/one.txt")), "one");
        assert_eq!(read(&dest.join("two.sh")), "two");
        let meta = std::fs::metadata(dest.join("two.sh")).expect("meta");
        assert_eq!(meta.permissions().mode() & 0o777, 0o755);
        assert_eq!(meta.modified().expect("time"), old);
        assert_eq!(std::fs::read_link(dest.join("link")).expect("link"), Path::new("a/one.txt"));
        let names: Vec<String> = std::fs::read_dir(&dest)
            .expect("read")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        assert!(names.iter().all(|name| !name.contains("pitwall-part")), "{names:?}");
    }

    /// A crash between the copy and the removal of the source leaves both.
    /// The move runs again: the copy stays, the source goes, and a file
    /// that was not copied yet is copied.
    #[test]
    fn e45_a_move_that_stopped_after_the_copy_goes_on() {
        let dir = tempfile::tempdir().expect("temp");
        let (src, dest) = (dir.path().join("w/data"), dir.path().join("keep/data"));
        write(&src.join("done.txt"), "done");
        write(&src.join("not-yet.txt"), "not yet");
        write(&dest.join("done.txt"), "done");
        write(&dest.join("gone-from-source.txt"), "moved before");
        // A part file that the crash left: it is never opened again.
        let part = dest.join("not-yet.txt.pitwall-part-000102030405060708090a0b0c0d0e0f");
        write(&part, "half");
        move_tree(&src, &dest, Conflict::Refuse, &other_disk).expect("move");
        assert!(!src.exists());
        assert_eq!(read(&dest.join("done.txt")), "done");
        assert_eq!(read(&dest.join("not-yet.txt")), "not yet");
        assert_eq!(read(&dest.join("gone-from-source.txt")), "moved before");
        assert_eq!(read(&part), "half");
    }

    #[test]
    fn e45_other_bytes_at_the_target_are_never_written_over() {
        let dir = tempfile::tempdir().expect("temp");
        let (src, dest) = (dir.path().join("w/data"), dir.path().join("main/data"));
        write(&src.join("a.txt"), "of the workspace");
        write(&src.join("b.txt"), "b");
        write(&dest.join("a.txt"), "of the owner");
        let error = move_into(&src, &dest, Conflict::Refuse).expect_err("refused");
        assert!(matches!(&error, MoveError::Taken(path) if path == &dest.join("a.txt")), "{error}");
        assert_eq!(read(&dest.join("a.txt")), "of the owner");
        assert_eq!(read(&src.join("a.txt")), "of the workspace", "the source stays");

        // `Beside`: both stay, the one that moves under a new name.
        move_into(&src, &dest, Conflict::Beside).expect("beside");
        assert_eq!(read(&dest.join("a.txt")), "of the owner");
        assert_eq!(read(&dest.join("a.txt.pitwall-kept-1")), "of the workspace");
        assert_eq!(read(&dest.join("b.txt")), "b");
        assert!(!src.exists());
        // A third version gets the next number.
        write(&src.join("a.txt"), "a third");
        move_into(&src, &dest, Conflict::Beside).expect("beside again");
        assert_eq!(read(&dest.join("a.txt.pitwall-kept-2")), "a third");
        assert_eq!(read(&dest.join("a.txt.pitwall-kept-1")), "of the workspace");
    }

    #[test]
    fn e45_replace_puts_the_moving_file_at_its_place() {
        for cross in [false, true] {
            let dir = tempfile::tempdir().expect("temp");
            let (src, dest) = (dir.path().join("keep"), dir.path().join("w"));
            write(&src.join("a/export.csv"), "a,b\r\n");
            write(&src.join("new.txt"), "new");
            write(&dest.join("a/export.csv"), "a,b\n");
            write(&dest.join("a/other.txt"), "stays");
            if cross {
                move_tree(&src, &dest, Conflict::Replace, &other_disk).expect("move");
            } else {
                move_into(&src, &dest, Conflict::Replace).expect("move");
            }
            assert_eq!(read(&dest.join("a/export.csv")), "a,b\r\n", "across two disks: {cross}");
            assert_eq!(read(&dest.join("a/other.txt")), "stays");
            assert_eq!(read(&dest.join("new.txt")), "new");
            assert!(!src.exists());
        }
    }

    #[test]
    fn e45_a_folder_moves_into_the_empty_folder_at_its_place() {
        let dir = tempfile::tempdir().expect("temp");
        let (src, dest) = (dir.path().join("keep/sub"), dir.path().join("w/sub"));
        write(&src.join(".git/HEAD"), "ref");
        write(&src.join("s.txt"), "s");
        std::fs::create_dir_all(&dest).expect("the empty folder");
        move_into(&src, &dest, Conflict::Beside).expect("move");
        assert_eq!(read(&dest.join(".git/HEAD")), "ref");
        assert_eq!(read(&dest.join("s.txt")), "s");
        assert!(!src.exists());
    }

    #[test]
    fn e45_only_empty_folders_are_removed() {
        let dir = tempfile::tempdir().expect("temp");
        let top = dir.path().join("archive");
        std::fs::create_dir_all(top.join("files/a/b")).expect("folders");
        std::fs::create_dir_all(top.join("context")).expect("folders");
        assert!(remove_empty_tree(&top));
        assert!(!top.exists());
        write(&top.join("files/a/left.txt"), "left");
        std::fs::create_dir_all(top.join("context")).expect("folders");
        assert!(!remove_empty_tree(&top), "a file is left: the folder stays");
        assert_eq!(read(&top.join("files/a/left.txt")), "left");
        assert!(!top.join("context").exists());
        assert!(remove_empty_tree(&dir.path().join("none")), "nothing there");
    }

    #[test]
    fn e45_a_path_through_a_link_does_not_stay_inside() {
        let dir = tempfile::tempdir().expect("temp");
        let root = dir.path().join("w");
        write(&root.join("real/file"), "x");
        write(&dir.path().join("outside/file"), "x");
        std::os::unix::fs::symlink(dir.path().join("outside"), root.join("link")).expect("link");
        assert!(stays_inside(&root, Path::new("real/file")));
        assert!(stays_inside(&root, Path::new("top")));
        assert!(!stays_inside(&root, Path::new("link/file")));
        assert!(!stays_inside(&root, Path::new("../outside/file")));
        assert!(!stays_inside(&root, Path::new("/etc/passwd")));
        assert!(!stays_inside(&root, Path::new("missing/file")));
        // A link as the last part is the thing that moves, not a way out.
        assert!(stays_inside(&root, Path::new("link")));
    }

    #[test]
    fn e45_the_bytes_of_a_tree_and_the_same_bytes() {
        let dir = tempfile::tempdir().expect("temp");
        write(&dir.path().join("t/a"), "12345");
        write(&dir.path().join("t/b/c"), "123");
        std::os::unix::fs::symlink("/usr", dir.path().join("t/link")).expect("link");
        let link = std::fs::symlink_metadata(dir.path().join("t/link")).expect("meta").len();
        assert_eq!(tree_bytes(&dir.path().join("t")), 8 + link);
        assert_eq!(tree_bytes(&dir.path().join("t/a")), 5);
        write(&dir.path().join("same"), "12345");
        write(&dir.path().join("longer"), "123456");
        write(&dir.path().join("other"), "12349");
        write(&dir.path().join("zeros"), "\0\0\0\0\0\0");
        write(&dir.path().join("fewer-zeros"), "\0\0\0");
        assert!(!same_bytes(&dir.path().join("zeros"), &dir.path().join("fewer-zeros")).expect("compare"));
        assert!(same_bytes(&dir.path().join("t/a"), &dir.path().join("same")).expect("compare"));
        assert!(!same_bytes(&dir.path().join("t/a"), &dir.path().join("longer")).expect("compare"));
        assert!(!same_bytes(&dir.path().join("longer"), &dir.path().join("t/a")).expect("compare"));
        assert!(!same_bytes(&dir.path().join("t/a"), &dir.path().join("other")).expect("compare"));
    }

    /// The checker of card E45, finding 8. Across two disks a file is
    /// copied to `<name>.pitwall-part` beside its target, with no look at
    /// what has that name: a file of the owner with that name is written
    /// over, and then renamed away.
    #[test]
    fn e45_check_a_part_named_file_at_the_target_is_not_written_over() {
        let dir = tempfile::tempdir().expect("temp");
        let (src, dest) = (dir.path().join("w/data"), dir.path().join("main/data"));
        write(&src.join("a"), "of the workspace");
        write(&dest.join("a.pitwall-part"), "of the owner, in the main folder");
        move_tree(&src, &dest, Conflict::Refuse, &other_disk).expect("move");
        assert_eq!(read(&dest.join("a.pitwall-part")), "of the owner, in the main folder");
    }
}
