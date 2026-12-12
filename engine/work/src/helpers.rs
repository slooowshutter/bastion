//! Small helpers that several files of the crate had each written again
//! (fix wave "work", 25 Nov 2026): the atomic write of a file, the process
//! group of a child with the drain of its pipes, disk work on a blocking
//! thread, the error that a client reads, and a lock that a panic does not
//! poison.

use std::fs::{File, OpenOptions};
use std::io::{self, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, PoisonError};

use bastion_core::EngineError;
use bastion_core::limits::TOOL_DRAIN;
use bastion_protocol::pb::ErrorCode;
use rustix::process::{Pid, Signal, kill_process_group};
use tokio::task::JoinSet;

/// A plain `fsync`, as SQLite does by default. `File::sync_all` is
/// `F_FULLFSYNC` on a Mac, a flush of the whole drive cache that takes
/// seconds under load: making one workspace writes several files, and the
/// Mac suite's `a16_` then ran out of its 60 seconds (25 Nov 2026).
fn sync(file: &File) -> io::Result<()> {
    Ok(rustix::fs::fsync(file)?)
}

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
    let written = fill(&mut file).and_then(|()| sync(&file));
    if written.is_err() {
        drop(file);
        remove_left(path);
    }
    written
}

/// The atomic write: `write_new` of `temp`, then a rename of `temp` over
/// `target`, then a sync of the folder of `target`, so the rename is on
/// the disk too. A reader sees the old file or the new one, never a part,
/// and `temp` never stays behind after a failure. `Err`: the old file is
/// in place.
pub(crate) fn write_via(temp: &Path, target: &Path, mode: u32, fill: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    write_new(temp, mode, fill)?;
    std::fs::rename(temp, target).inspect_err(|_| remove_left(temp))?;
    sync_folder_of(target);
    Ok(())
}

/// Syncs the folder of `path`. One that fails is an `error` line with its
/// cause, not an error: the new file is in place for every reader, and
/// only a crash before the disk writes the folder could lose the rename.
fn sync_folder_of(path: &Path) {
    let folder = path
        .parent()
        .filter(|folder| !folder.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    // A plain `fsync`: `sync_all` is `F_FULLFSYNC` on a Mac, a full flush
    // of the disk at each write.
    if let Err(error) = File::open(folder).and_then(|opened| Ok(rustix::fs::fsync(&opened)?)) {
        tracing::error!(folder = %folder.display(), %error, "the folder of a written file was not synced");
    }
}

/// The flags of a folder opened with no link followed.
const FOLDER: rustix::fs::OFlags = rustix::fs::OFlags::RDONLY
    .union(rustix::fs::OFlags::DIRECTORY)
    .union(rustix::fs::OFlags::NOFOLLOW)
    .union(rustix::fs::OFlags::CLOEXEC);

/// Opens the folder `path` itself, not a link at its place.
pub(crate) fn open_folder(path: &Path) -> io::Result<OwnedFd> {
    Ok(rustix::fs::open(path, FOLDER, rustix::fs::Mode::empty())?)
}

/// Opens the folder `name` of the open folder `folder`, no link followed: a
/// link there fails with `ELOOP`, a file with `ENOTDIR` (`is_in_the_way`).
/// A missing one is made first with `make` (less the umask) when it is set.
/// A walk of opened folders takes no path, so a link put on the way after a
/// look never leads a write out.
pub(crate) fn open_below(folder: impl AsFd, name: &str, make: Option<u32>) -> io::Result<OwnedFd> {
    use rustix::fs::{Mode, RawMode, mkdirat, openat};
    use rustix::io::Errno;
    match (openat(&folder, name, FOLDER, Mode::empty()), make) {
        (Err(Errno::NOENT), Some(mode)) => {
            match mkdirat(&folder, name, Mode::from_raw_mode(mode as RawMode)) {
                Ok(()) | Err(Errno::EXIST) => {}
                Err(error) => return Err(error.into()),
            }
            Ok(openat(&folder, name, FOLDER, Mode::empty())?)
        }
        (opened, _) => Ok(opened?),
    }
}

/// True for the error of `open_below` at a link or a file on the way.
pub(crate) fn is_in_the_way(error: &io::Error) -> bool {
    matches!(error.raw_os_error(), Some(code) if code == rustix::io::Errno::LOOP.raw_os_error() || code == rustix::io::Errno::NOTDIR.raw_os_error())
}

/// `write_via` inside the open folder `folder`: the new file `temp` (no
/// link followed, never an existing one) is filled, synced and renamed to
/// `name`, then the folder is synced, all with no path. On any failure
/// `temp` is removed.
pub(crate) fn write_via_at(
    folder: &OwnedFd,
    temp: &str,
    name: &str,
    mode: u32,
    fill: impl FnOnce(&mut File) -> io::Result<()>,
) -> io::Result<()> {
    use rustix::fs::{AtFlags, Mode, OFlags, RawMode, openat, renameat, unlinkat};
    let flags = OFlags::WRONLY | OFlags::CREATE | OFlags::EXCL | OFlags::NOFOLLOW | OFlags::CLOEXEC;
    let mut file = File::from(openat(folder, temp, flags, Mode::from_raw_mode(mode as RawMode))?);
    let written = fill(&mut file)
        .and_then(|()| sync(&file))
        .and_then(|()| Ok(renameat(folder, temp, folder, name)?));
    if written.is_err()
        && let Err(error) = unlinkat(folder, temp, AtFlags::empty())
        && error != rustix::io::Errno::NOENT
    {
        tracing::warn!(%error, "a file of a failed write could not be removed");
    }
    written?;
    if let Err(error) = rustix::fs::fsync(folder) {
        tracing::error!(%error, "the folder of a written file was not synced");
    }
    Ok(())
}

/// `write_via` with `data`, and a temporary name beside `target` that no
/// other write takes.
pub(crate) fn write_atomic(target: &Path, mode: u32, data: &[u8]) -> io::Result<()> {
    write_via(&temp_beside(target), target, mode, |file| file.write_all(data))
}

/// `.<name>.bastion-<random>.tmp` in the folder of `target`.
pub(crate) fn temp_beside(target: &Path) -> PathBuf {
    let name = target.file_name().map_or_else(|| "file".into(), |name| name.to_string_lossy());
    target.with_file_name(format!(".{name}.bastion-{:032x}.tmp", rand::random::<u128>()))
}

/// Removes what is at `path`, no link followed: a folder with all it holds,
/// else the file or the link itself. Nothing there is no error.
pub(crate) fn remove_any(path: &Path) -> io::Result<()> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(path),
        Ok(_) => std::fs::remove_file(path),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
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

/// The guard of `mutex`, also when a holder panicked: each lock of the
/// crate guards data that is whole between two of its statements, so a
/// panic leaves nothing half changed behind it.
pub(crate) fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Two lower-case hex digits for each byte, in order.
pub(crate) fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// The bytes of a field of tag 1 to 15 that holds `len` bytes in a
/// protobuf message: the tag, the length, the bytes.
pub(crate) fn field_len(len: usize) -> usize {
    1 + prost::length_delimiter_len(len) + len
}

/// Disk work on a blocking thread: a package or a folder can be gigabytes.
pub(crate) async fn blocking<T: Send + 'static>(work: impl FnOnce() -> Result<T, EngineError> + Send + 'static) -> Result<T, EngineError> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|error| EngineError::internal("a task on a blocking thread", error))?
}

/// An error for a client: one of git or of the disk (`TOOL_FAILED`,
/// `INTERNAL`) becomes `text` with its code, its cause in the log only: it
/// can hold a path of the host. Every other error says what the owner can
/// do, and stays.
pub(crate) fn hidden(text: &'static str) -> impl Fn(EngineError) -> EngineError {
    move |error| match error.code {
        ErrorCode::ToolFailed | ErrorCode::Internal => {
            tracing::error!(%error, client_reads = text, "a step failed");
            EngineError::new(error.code, text)
        }
        _ => error,
    }
}

/// The login shell of the user, from the user database, not from `$SHELL`
/// (CONTRACTS.md 8.2): `id -P <uid>` on macOS, which keeps it in Directory
/// Services, `getent passwd <uid>` elsewhere. It blocks: call it on a
/// blocking thread.
pub(crate) fn login_shell() -> Result<PathBuf, EngineError> {
    let what = "the user database lookup of the login shell";
    let uid = rustix::process::getuid().as_raw().to_string();
    let lookup = if cfg!(target_os = "macos") {
        std::process::Command::new("id").arg("-P").arg(&uid).output()
    } else {
        std::process::Command::new("getent").arg("passwd").arg(&uid).output()
    }
    .map_err(|error| EngineError::internal(what, error))?;
    if !lookup.status.success() {
        return Err(EngineError::internal(what, format!("the lookup ended with {}", lookup.status)));
    }
    let entry = String::from_utf8_lossy(&lookup.stdout);
    match entry.trim().rsplit(':').next() {
        Some(shell) if !shell.is_empty() => Ok(PathBuf::from(shell)),
        _ => Err(EngineError::internal(what, "the entry has no shell field")),
    }
}

/// The process group of a child started with `process_group(0)`. Dropped
/// while armed, it gets `SIGKILL`: a run that was cancelled, or that passed
/// its time limit, leaves nothing of what it started. `ended` disarms it
/// once the leader was waited for: its ID can then be given again.
pub(crate) struct Group(Option<Pid>);

impl Group {
    pub(crate) fn of(child: &tokio::process::Child) -> Group {
        Group(child.id().and_then(|pid| Pid::from_raw(pid as i32)))
    }

    /// Sends `signal` to the group. A group that is gone already is no error.
    pub(crate) fn signal(&self, signal: Signal) {
        if let Some(group) = self.0
            && let Err(error) = kill_process_group(group, signal)
            && error != rustix::io::Errno::SRCH
        {
            tracing::warn!(%error, ?signal, "a process group could not be signalled");
        }
    }

    /// `SIGKILL` now, and nothing more at the drop.
    pub(crate) fn kill(&mut self) {
        self.signal(Signal::KILL);
        self.0 = None;
    }

    /// The leader was waited for: nothing is killed at the drop.
    pub(crate) fn ended(mut self) {
        self.0 = None;
    }
}

impl Drop for Group {
    fn drop(&mut self) {
        self.kill();
    }
}

/// Gives the readers of the pipes of a child that ended `TOOL_DRAIN` more,
/// then stops those that are left: a process that the child left behind
/// (ssh keeps one for its shared connection) can hold a pipe open. True
/// when every reader ended.
pub(crate) async fn drain(readers: &mut JoinSet<()>) -> bool {
    let all = async {
        while let Some(done) = readers.join_next().await {
            if let Err(error) = done {
                tracing::warn!(%error, "a reader of the pipe of a child failed");
            }
        }
    };
    let ended = tokio::time::timeout(TOOL_DRAIN, all).await.is_ok();
    readers.abort_all();
    ended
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

    /// The lead's finding 8: the folder sync after the rename is part of
    /// every atomic write. A folder that cannot be opened for it still gets
    /// the new file: the sync failing is logged, not an error.
    #[test]
    fn fix_agents_engine_an_atomic_write_syncs_its_folder_and_a_failed_sync_is_no_error() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("temp");
        let folder = dir.path().join("no-read");
        std::fs::create_dir(&folder).expect("folder");
        std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o300)).expect("mode");
        let written = write_atomic(&folder.join("file"), 0o600, b"new");
        std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o700)).expect("mode");
        written.expect("written");
        assert_eq!(std::fs::read(folder.join("file")).expect("read"), b"new");
        write_atomic(&dir.path().join("plain"), 0o600, b"x").expect("written");
        assert_eq!(names(dir.path()), ["no-read", "plain"]);
    }

    #[tokio::test]
    async fn fix_work_a_group_dropped_armed_is_killed_and_a_drain_ends_at_its_limit() {
        use tokio::io::AsyncReadExt;
        // A shell that leaves a child behind with its stdout.
        let mut child = tokio::process::Command::new("/bin/sh")
            .args(["-c", "sleep 30 & echo started"])
            .stdout(std::process::Stdio::piped())
            .process_group(0)
            .kill_on_drop(true)
            .spawn()
            .expect("spawn");
        let group = Group::of(&child);
        let Some(mut stdout) = child.stdout.take() else {
            panic!("no stdout")
        };
        let mut readers = JoinSet::new();
        readers.spawn(async move {
            let mut out = Vec::new();
            if let Err(error) = stdout.read_to_end(&mut out).await {
                panic!("read: {error}");
            }
        });
        child.wait().await.expect("the shell ends");
        let started = std::time::Instant::now();
        assert!(!drain(&mut readers).await, "the sleep holds the pipe");
        assert!(started.elapsed() < TOOL_DRAIN * 3);
        let Group(Some(pid)) = &group else { panic!("no group") };
        let pid = *pid;
        drop(group);
        // The group is gone once its last process is reaped by init.
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
        while rustix::process::test_kill_process_group(pid).is_ok() {
            assert!(std::time::Instant::now() < deadline, "the group still lives");
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        // A drain of readers that ended is at once.
        let mut done = JoinSet::new();
        done.spawn(async {});
        assert!(drain(&mut done).await);
    }
}
