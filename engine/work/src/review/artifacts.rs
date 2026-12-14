//! Explicit, bounded reads of untrusted pages. The ordinary editor allows
//! some links, so it cannot establish that a page is an artifact.

use super::{Engine, EngineError, ErrorCode, Path, Ready, failed, files, pb};
use crate::helpers::{open_below, open_folder};
use bastion_core::limits::FILE_READ_MAX_BYTES;
use bastion_protocol::ids::is_valid_id;
use rustix::fs::{AtFlags, FileType, Mode, OFlags, Stat, fstat, openat, statat};
use std::fs::File;
use std::io::Read;

fn changed() -> EngineError {
    failed(
        ErrorCode::FailedPrecondition,
        "The workspace or page changed. Choose the page again.",
    )
}

fn unreadable(cause: impl std::fmt::Display) -> EngineError {
    EngineError::internal("The artifact could not be read", cause)
}

fn filename(path: &str) -> Result<&str, EngineError> {
    files::check_path(path)?;
    path.strip_prefix(".context/artifacts/")
        .filter(|name| name.strip_suffix(".html").is_some_and(|stem| !stem.is_empty()))
        .filter(|name| !name.contains(['/', '\\']))
        .filter(|name| !name.contains(['\u{061c}', '\u{200e}', '\u{200f}']))
        .filter(|name| !name.contains(|ch: char| matches!(ch, '\u{2028}'..='\u{202e}' | '\u{2066}'..='\u{2069}')))
        .ok_or_else(|| EngineError::invalid("Choose a single HTML file from the workspace artifacts folder."))
}

impl Engine {
    fn artifact_workspace(&self, ask: &pb::ReadWorkspaceArtifact) -> Result<Ready, EngineError> {
        let ready = self.ready(&ask.workspace_id)?;
        let row = &ready.workspace;
        if row.workspace_id != ask.workspace_id
            || row.created_ms != ask.workspace_created_ms
            || row.project_id != ready.project.project_id
            || row.archived_ms != 0
            || row.moved_ms != 0
            || !row.move_id.is_empty()
            || !row.moved_to_host_id.is_empty()
        {
            return Err(changed());
        }
        Ok(ready)
    }

    pub(crate) fn workspace_artifact(&self, ask: pb::ReadWorkspaceArtifact) -> Result<pb::FileContent, EngineError> {
        if !is_valid_id(&ask.workspace_id) || ask.workspace_created_ms == 0 {
            return Err(EngineError::invalid("Choose a saved workspace."));
        }
        let name = filename(&ask.path)?;
        let before = self.artifact_workspace(&ask)?;
        let data = read_page(&before.folder, name)?;
        let after = self.artifact_workspace(&ask)?;
        if before.workspace.project_id != after.workspace.project_id || before.folder != after.folder {
            return Err(changed());
        }
        Ok(pb::FileContent {
            path: ask.path,
            revision: files::revision(&data),
            bytes: data.len() as u64,
            text: true,
            data,
            ..Default::default()
        })
    }
}

fn same_page(a: &Stat, b: &Stat) -> bool {
    a.st_dev == b.st_dev
        && a.st_ino == b.st_ino
        && a.st_size == b.st_size
        && a.st_mtime == b.st_mtime
        && a.st_mtime_nsec == b.st_mtime_nsec
        && a.st_ctime == b.st_ctime
        && a.st_ctime_nsec == b.st_ctime_nsec
        && b.st_nlink == 1
        && FileType::from_raw_mode(b.st_mode).is_file()
}

fn directory(path: &Path) -> Result<std::os::fd::OwnedFd, EngineError> {
    let root = open_folder(path).map_err(unreadable)?;
    let context = open_below(root, ".context", None).map_err(unreadable)?;
    open_below(context, "artifacts", None).map_err(unreadable)
}

fn read_page(path: &Path, name: &str) -> Result<Vec<u8>, EngineError> {
    let parent = directory(path)?;
    let seen = statat(&parent, name, AtFlags::SYMLINK_NOFOLLOW).map_err(unreadable)?;
    if !FileType::from_raw_mode(seen.st_mode).is_file() || seen.st_nlink != 1 {
        return Err(EngineError::invalid("The artifact must be a regular file without links."));
    }
    let size = u64::try_from(seen.st_size).map_err(unreadable)?;
    if size == 0 || size > FILE_READ_MAX_BYTES {
        return Err(EngineError::invalid("The artifact is empty or too large to view."));
    }

    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
    let file = File::from(openat(&parent, name, flags, Mode::empty()).map_err(unreadable)?);
    if !same_page(&seen, &fstat(&file).map_err(unreadable)?) {
        return Err(changed());
    }
    let mut data = Vec::with_capacity(size as usize);
    (&file).take(size + 1).read_to_end(&mut data).map_err(unreadable)?;
    if data.len() as u64 != size || !same_page(&seen, &fstat(&file).map_err(unreadable)?) {
        return Err(changed());
    }
    // A rename of an enclosing folder leaves the original handles usable.
    let latest = statat(directory(path)?, name, AtFlags::SYMLINK_NOFOLLOW).map_err(unreadable)?;
    if !same_page(&seen, &latest) {
        return Err(changed());
    }
    if data.contains(&0) || std::str::from_utf8(&data).is_err() {
        return Err(EngineError::invalid("The artifact must contain UTF-8 text without NUL bytes."));
    }
    Ok(data)
}
