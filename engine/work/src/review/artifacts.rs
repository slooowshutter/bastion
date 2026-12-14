//! Explicit, bounded reads of untrusted pages. The ordinary editor allows
//! some links, so it cannot establish that a page is an artifact.

use super::{Engine, EngineError, ErrorCode, Path, Ready, failed, files, pb};
use crate::helpers::{open_below, open_folder};
use bastion_core::limits::FILE_READ_MAX_BYTES;
use bastion_protocol::ids::is_valid_id;
use rustix::fs::{AtFlags, FileType, Mode, OFlags, Stat, fstat, openat, statat};
use std::fs::File;
use std::io::Read;

mod archived;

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
    pub(crate) fn saved_artifacts(&self) -> Result<pb::SavedArtifacts, EngineError> {
        let list = self.store(|s| s.saved_artifacts())?;
        for saved in &list.entries {
            filename(&saved.source.as_ref().ok_or_else(changed)?.path)?;
        }
        Ok(list)
    }

    pub(crate) fn saved_artifact(&self, read: pb::ReadSavedArtifact) -> Result<pb::FileContent, EngineError> {
        let saved = read.saved.ok_or_else(changed)?;
        let source = saved.source.as_ref().ok_or_else(changed)?;
        filename(&source.path)?;
        let data = self.store(|s| s.saved_artifact_text(&saved))?.into_bytes();
        if files::revision(&data) != saved.revision {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "The saved page no longer matches its revision.",
            ));
        }
        Ok(pb::FileContent {
            path: source.path.clone(),
            revision: saved.revision,
            bytes: saved.bytes,
            data,
            text: true,
            ..Default::default()
        })
    }

    pub(crate) fn change_saved_artifact(&self, change: pb::ChangeSavedArtifact) -> Result<pb::SavedArtifacts, EngineError> {
        use pb::change_saved_artifact::Action;
        let action = change.action.ok_or_else(changed)?;
        let content = match &action {
            Action::Save(save) => {
                let page = self.workspace_artifact(save.source.clone().ok_or_else(changed)?)?;
                if page.revision != save.revision {
                    return Err(changed());
                }
                Some(String::from_utf8(page.data).map_err(|error| unreadable(error.utf8_error()))?)
            }
            Action::Remove(saved) => {
                filename(&saved.source.as_ref().ok_or_else(changed)?.path)?;
                None
            }
        };
        self.store(|s| s.change_saved_artifact(&change.expected_revision, &action, content.as_deref(), crate::engine::now_ms()))
    }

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
        let data = read_page(|| directory(&before.folder), name)?;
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

fn read_page(directory: impl Fn() -> Result<std::os::fd::OwnedFd, EngineError>, name: &str) -> Result<Vec<u8>, EngineError> {
    let parent = directory()?;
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
    let current = directory()?;
    let first = fstat(&parent).map_err(unreadable)?;
    let last = fstat(&current).map_err(unreadable)?;
    if (first.st_dev, first.st_ino) != (last.st_dev, last.st_ino) {
        return Err(changed());
    }
    let latest = statat(&current, name, AtFlags::SYMLINK_NOFOLLOW).map_err(unreadable)?;
    if !same_page(&seen, &latest) {
        return Err(changed());
    }
    if data.contains(&0) || std::str::from_utf8(&data).is_err() {
        return Err(EngineError::invalid("The artifact must contain UTF-8 text without NUL bytes."));
    }
    Ok(data)
}
