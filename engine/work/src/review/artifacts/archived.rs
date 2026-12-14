//! Old pages remain in the archive until restore or permanent deletion.
//! Only the named workspace is inspected, never the live worktree.
use super::{Engine, EngineError, ErrorCode, changed, failed, filename, files, pb, read_page, unreadable};
use crate::helpers::{open_below, open_folder};
use bastion_core::limits::{FILE_LIST_MAX, FILE_LIST_PAGE, FILE_LIST_PAGE_BYTES, FILE_READ_MAX_BYTES};
use bastion_protocol::ids::is_valid_id;
use prost::Message;
use rustix::fs::{AtFlags, Dir, FileType, Stat, fstat, statat};
use std::io;
use std::os::fd::OwnedFd;
use std::path::Path;

fn too_many() -> EngineError {
    failed(
        ErrorCode::FailedPrecondition,
        "There are too many archived entries to show a complete list.",
    )
}

fn folder(state: &Path, id: &str) -> io::Result<OwnedFd> {
    let root = open_folder(state)?;
    let archive = open_below(root, "archive", None)?;
    let workspace = open_below(archive, id, None)?;
    let context = open_below(workspace, "context", None)?;
    open_below(context, "artifacts", None)
}

fn same_folder(before: &Stat, after: &Stat) -> bool {
    before.st_dev == after.st_dev
        && before.st_ino == after.st_ino
        && before.st_ctime == after.st_ctime
        && before.st_ctime_nsec == after.st_ctime_nsec
        && before.st_mtime == after.st_mtime
        && before.st_mtime_nsec == after.st_mtime_nsec
}

fn eligible(dir: &OwnedFd, name: &str) -> Result<bool, EngineError> {
    let entry = statat(dir, name, AtFlags::SYMLINK_NOFOLLOW).map_err(unreadable)?;
    Ok(FileType::from_raw_mode(entry.st_mode).is_file()
        && entry.st_nlink == 1
        && u64::try_from(entry.st_size).is_ok_and(|size| (1..=FILE_READ_MAX_BYTES).contains(&size)))
}

fn pages(state: &Path, archive: &pb::ListArchivedArtifacts) -> Result<pb::ArchivedArtifacts, EngineError> {
    let id = &archive.workspace_id;
    let mut list = pb::ArchivedArtifacts {
        archive: Some(archive.clone()),
        ..Default::default()
    };
    let dir = match folder(state, id) {
        Ok(dir) => dir,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(list),
        Err(error) => return Err(unreadable(error)),
    };
    let before = fstat(&dir).map_err(unreadable)?;
    let mut count = 0;
    for entry in Dir::read_from(&dir).map_err(unreadable)? {
        let entry = entry.map_err(unreadable)?;
        let bytes = entry.file_name().to_bytes();
        if matches!(bytes, b"." | b"..") {
            continue;
        }
        count += 1;
        if count > FILE_LIST_MAX {
            return Err(too_many());
        }
        if !bytes.ends_with(b".html") {
            continue;
        }
        let Ok(name) = std::str::from_utf8(bytes) else {
            list.incomplete = true;
            continue;
        };
        let path = format!(".context/artifacts/{name}");
        if filename(&path).is_err() || !eligible(&dir, name)? {
            list.incomplete = true;
            continue;
        }
        if list.paths.len() == FILE_LIST_PAGE {
            return Err(too_many());
        }
        list.paths.push(path);
    }
    let fresh = folder(state, id).map_err(unreadable)?;
    if !same_folder(&before, &fstat(fresh).map_err(unreadable)?) {
        return Err(changed());
    }
    if list.encoded_len() > FILE_LIST_PAGE_BYTES {
        return Err(too_many());
    }
    list.paths.sort_unstable();
    Ok(list)
}

impl Engine {
    fn check_archive(&self, id: &str, created: u64, archived: u64) -> Result<pb::Workspace, EngineError> {
        if !is_valid_id(id) || created == 0 || archived == 0 {
            return Err(changed());
        }
        let row = self.workspace(id)?;
        if row.workspace_id != id
            || row.created_ms != created
            || row.archived_ms != archived
            || row.state() != pb::WorkspaceState::Archived
            || row.moved_ms != 0
            || !row.move_id.is_empty()
            || !row.moved_to_host_id.is_empty()
        {
            return Err(changed());
        }
        Ok(row)
    }

    fn with_archive<T>(
        &self,
        id: &str,
        created: u64,
        archived: u64,
        read: impl FnOnce(&Path) -> Result<T, EngineError>,
    ) -> Result<T, EngineError> {
        let before = self.check_archive(id, created, archived)?;
        // Restore, move and permanent deletion take this same line. A busy
        // archive should be selected again instead of waiting on the disk pool.
        let line = self.archive_line(id);
        let _held = line.try_lock().map_err(|_| changed())?;
        let current = self.check_archive(id, created, archived)?;
        if current.project_id != before.project_id {
            return Err(changed());
        }
        let value = read(&self.paths().state())?;
        if self.check_archive(id, created, archived)?.project_id != before.project_id {
            return Err(changed());
        }
        Ok(value)
    }

    pub(crate) fn archived_artifacts(&self, ask: pb::ListArchivedArtifacts) -> Result<pb::ArchivedArtifacts, EngineError> {
        self.with_archive(&ask.workspace_id, ask.workspace_created_ms, ask.archived_ms, |state| {
            pages(state, &ask)
        })
    }

    pub(crate) fn archived_artifact(&self, read: pb::ReadArchivedArtifact) -> Result<pb::FileContent, EngineError> {
        let source = read.source.ok_or_else(changed)?;
        let name = filename(&source.path)?;
        let id = &source.workspace_id;
        let data = self.with_archive(id, source.workspace_created_ms, read.archived_ms, |state| {
            read_page(|| folder(state, id).map_err(unreadable), name)
        })?;
        Ok(pb::FileContent {
            path: source.path,
            revision: files::revision(&data),
            bytes: data.len() as u64,
            text: true,
            data,
            ..Default::default()
        })
    }

    pub(crate) fn save_archived_artifact(&self, ask: pb::SaveArchivedArtifact) -> Result<pb::SavedArtifacts, EngineError> {
        let page = ask.page.ok_or_else(changed)?;
        let read = self.archived_artifact(pb::ReadArchivedArtifact {
            source: page.source.clone(),
            archived_ms: ask.archived_ms,
        })?;
        if read.revision != page.revision {
            return Err(changed());
        }
        let content = String::from_utf8(read.data).map_err(|error| unreadable(error.utf8_error()))?;
        self.store(|s| s.keep_archived_artifact(&ask.expected_revision, &page, ask.archived_ms, &content, crate::engine::now_ms()))
    }
}
