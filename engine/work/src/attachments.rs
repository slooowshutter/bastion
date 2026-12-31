//! Card E39. The upload of attachments: the parts of a file that the owner
//! attached go to `<workspace>/.context/attachments/<upload_id>/`
//! (CONTRACTS-3.md sections 15.1 and 15.2).
//!
//! **No state in memory.** What the engine holds for an upload is on the
//! disk: the size of its `.part` file, or the complete file. So an upload
//! goes on from the right place after a cut and after an engine restart.
//!
//! **Who calls.** The engine (`engine.rs`, the lead) finds the workspace,
//! checks that it is `READY`, and calls `upload` with its folder. It lets
//! one `upload` of one `upload_id` run at a time. It calls `sweep_parts`
//! for each workspace at its start, on a blocking thread.
//!
//! **No link is followed.** The size of `.part` and of the complete file is
//! read with `symlink_metadata`. A thing at one of the two places that is
//! not a regular file (a link, a folder) is a write that failed. So is a
//! `.context`, an `attachments` or a folder of an upload that is a link, and
//! `.part` is opened with `O_NOFOLLOW`.

use std::io::{self, Write};
use std::path::Path;
use std::time::{Duration, SystemTime};

use bastion_core::EngineError;
use bastion_core::limits::{ATTACHMENT_IMAGE_MAX_BYTES, ATTACHMENT_MAX_BYTES, UPLOAD_CHUNK_MAX_BYTES};
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb;

use crate::helpers::{open_below, open_folder};

/// The file of an upload that did not end, in the folder of the upload.
const PART_NAME: &str = ".part";

/// The folder of the attachments, from the folder of a workspace.
const ATTACHMENTS: &str = ".context/attachments";

/// A clean name has at most this many bytes of UTF-8 (section 15.2).
const CLEAN_NAME_MAX_BYTES: usize = 200;

/// An extension, with its `.`, has at most this many bytes (section 15.2).
const EXTENSION_MAX_BYTES: usize = 16;

/// A media type has at most this many characters (section 15.1, rule 6).
const MEDIA_TYPE_MAX: usize = 100;

/// The name that replaces a name that cannot be used (section 15.2).
const FALLBACK_NAME: &str = "attachment";

/// The message of every `TOOL_FAILED` of `upload`. It holds no path: the
/// text of the system error goes to the log only.
const WRITE_FAILED: &str = "the attachment could not be written on the host";

/// The clean name of an attachment (section 15.2). Pure, and it never
/// fails. The steps, in this order:
///
/// 1. Keep the part after the last `/` or `\`. With none, all of `name`.
/// 2. Each control character (below U+0020, and U+007F) becomes `_`.
/// 3. Remove the spaces (U+0020 only) at both ends.
/// 4. **The extension** of the name of step 3 is the text from its last `.`
///    to its end, the `.` included, when that `.` is not the first
///    character and the text has 2 to `EXTENSION_MAX_BYTES` bytes. Else the
///    name has no extension. So `shot.png` has `.png`, and `.env`, `a.` and
///    `..` have none. `.env.png` has `.png`.
/// 5. A name of more than `CLEAN_NAME_MAX_BYTES` bytes is cut. With an
///    extension: the text before the extension is cut to the most whole
///    characters that fit in `CLEAN_NAME_MAX_BYTES` minus the bytes of the
///    extension, and the extension follows. With none: the name is cut to
///    the most whole characters that fit in `CLEAN_NAME_MAX_BYTES` bytes.
///    A character is never cut in two.
/// 6. A name that is then empty, `.` or `..`, or that starts with `.`, is
///    replaced: `attachment` plus the extension of step 4 when there is
///    one. So `.env` gives `attachment` and `.env.png` gives
///    `attachment.png`.
///
/// The result is never empty, never starts with `.`, holds no `/`, no `\`
/// and no control character, and has at most `CLEAN_NAME_MAX_BYTES` bytes.
pub fn clean_name(name: &str) -> String {
    let base = match name.rfind(['/', '\\']) {
        Some(i) => &name[i + 1..],
        None => name,
    };

    let replaced: String = base
        .chars()
        .map(|c| if (c as u32) < 0x20 || c as u32 == 0x7f { '_' } else { c })
        .collect();

    let trimmed = replaced.trim_matches(' ');

    let extension = extension_of(trimmed);
    let stem = &trimmed[..trimmed.len() - extension.len()];
    let stem = cut_to_bytes(stem, CLEAN_NAME_MAX_BYTES - extension.len());

    let mut result = String::with_capacity(stem.len() + extension.len());
    result.push_str(stem);
    result.push_str(extension);

    if result.is_empty() || result == "." || result == ".." || result.starts_with('.') {
        result = format!("{FALLBACK_NAME}{extension}");
    }
    result
}

/// The extension of a name (step 4 of `clean_name`), `.` included, or `""`.
fn extension_of(name: &str) -> &str {
    match name.rfind('.') {
        Some(dot) if dot != 0 => {
            let extension = &name[dot..];
            if (2..=EXTENSION_MAX_BYTES).contains(&extension.len()) {
                return extension;
            }
            ""
        }
        _ => "",
    }
}

/// The longest prefix of `s` that is at most `max` bytes and holds whole
/// characters only.
fn cut_to_bytes(s: &str, max: usize) -> &str {
    if s.len() <= max {
        return s;
    }
    let mut end = 0;
    for (i, c) in s.char_indices() {
        let next = i + c.len_utf8();
        if next > max {
            break;
        }
        end = next;
    }
    &s[..end]
}

/// True when `media_type` is `<type>/<subtype>`: 3 to `MEDIA_TYPE_MAX`
/// printable ASCII characters with no space, exactly one `/`, with text at
/// both sides of it (section 15.1, rule 6).
fn valid_media_type(media_type: &str) -> bool {
    let bytes = media_type.as_bytes();
    if bytes.len() < 3 || bytes.len() > MEDIA_TYPE_MAX {
        return false;
    }
    if !bytes.iter().all(|b| (0x21..=0x7e).contains(b)) {
        return false;
    }
    let mut parts = media_type.split('/');
    matches!(
        (parts.next(), parts.next(), parts.next()),
        (Some(kind), Some(subtype), None) if !kind.is_empty() && !subtype.is_empty()
    )
}

/// The `path` of a complete upload, relative to the folder of the workspace.
fn complete_path(upload_id: &str, name: &str) -> String {
    format!("{ATTACHMENTS}/{upload_id}/{name}")
}

/// The size of the regular file at `path`, or `None` when there is nothing
/// there. A thing that is not a regular file (a link, a folder) is an error,
/// so that no link is ever followed.
async fn regular_size(path: &Path) -> io::Result<Option<u64>> {
    match tokio::fs::symlink_metadata(path).await {
        Ok(metadata) if metadata.file_type().is_file() => Ok(Some(metadata.len())),
        Ok(_) => Err(io::Error::other("not a regular file")),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e),
    }
}

/// The `TOOL_FAILED` of a write that failed, with the cause in the log. The
/// text of the system error can hold a path of the host, so it never goes
/// into the message.
fn write_failed(cause: io::Error) -> EngineError {
    tracing::warn!(error = %cause, "the attachment could not be written on the host");
    EngineError::new(pb::ErrorCode::ToolFailed, WRITE_FAILED)
}

fn chief_image_name(media_type: &str) -> Option<String> {
    crate::chats::IMAGE_TYPES
        .contains(&media_type)
        .then(|| media_type.replace('/', "."))
}

/// A prompt cannot name a partial upload or relabel an image.
pub(crate) fn is_chief_image(attachment: &pb::Attachment) -> bool {
    let Some((id, name)) = attachment
        .path
        .strip_prefix(".context/attachments/")
        .and_then(|path| path.split_once('/'))
    else {
        return false;
    };
    is_valid_id(id) && chief_image_name(&attachment.media_type).as_deref() == Some(name)
}

pub(crate) async fn upload_chief_image(state: &Path, mut part: pb::UploadAttachment) -> Result<pb::UploadStatus, EngineError> {
    part.name = chief_image_name(&part.media_type).ok_or_else(crate::chief::home::own)?;
    if part.total_bytes > ATTACHMENT_IMAGE_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "Chief accepts images up to {ATTACHMENT_IMAGE_MAX_BYTES} bytes."
        )));
    }
    upload_to(state, &part, true).await
}

/// Check the assembled signature before the final write. It may span
/// several parts and the first part can predate an engine restart.
fn prepare_chief_image(state: &Path, id: &str, media_type: &str, offset: u64, data: &[u8], last: bool) -> Result<(), EngineError> {
    use rustix::fs::{Mode, OFlags, openat};
    use std::io::Read;

    let state = open_folder(state).map_err(write_failed)?;
    let context = open_below(state, ".context", Some(0o700)).map_err(write_failed)?;
    if !last {
        return Ok(());
    }
    // The longest signature is RIFF, four length bytes and WEBP.
    let mut prefix = Vec::new();
    if offset != 0 {
        let attachments = open_below(context, "attachments", None).map_err(write_failed)?;
        let folder = open_below(attachments, id, None).map_err(write_failed)?;
        let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::CLOEXEC;
        let fd = openat(&folder, PART_NAME, flags, Mode::empty()).map_err(|error| write_failed(error.into()))?;
        std::fs::File::from(fd).take(12).read_to_end(&mut prefix).map_err(write_failed)?;
    }
    prefix.extend(data.iter().take(12 - prefix.len()));
    let matches = match media_type {
        "image/png" => prefix.starts_with(b"\x89PNG\r\n\x1a\n"),
        "image/jpeg" => prefix.starts_with(b"\xff\xd8\xff"),
        "image/gif" => prefix.starts_with(b"GIF87a") || prefix.starts_with(b"GIF89a"),
        "image/webp" => prefix.starts_with(b"RIFF") && prefix.get(8..) == Some(b"WEBP"),
        _ => false,
    };
    if matches { Ok(()) } else { Err(crate::chief::home::own()) }
}

/// The write of step 7 and the end of step 8, on a blocking thread:
/// `fsync` and rename are blocking calls. Returns the size of `.part` after
/// the write.
///
/// Every folder is opened from the one above it with no link followed
/// (`helpers::open_below`), and `.part` and its rename take no path: a link
/// that an agent puts on the way, also after the look of `upload`, never
/// takes the owner's upload out of the workspace.
fn write_part(attachments: &Path, folder: &Path, part_path: &Path, complete: &Path, data: &[u8], last: bool) -> io::Result<u64> {
    use rustix::fs::{Mode, OFlags, openat, renameat};
    fn name(path: &Path) -> io::Result<&std::ffi::OsStr> {
        path.file_name().ok_or_else(|| io::Error::other("a path of an upload has no name"))
    }
    let context = attachments
        .parent()
        .ok_or_else(|| io::Error::other("the attachments have no folder above"))?;
    let workspace = context.parent().ok_or_else(|| io::Error::other(".context has no folder above"))?;
    // `.context` exists (the caller checked); the two folders below it are
    // ours, made with mode 0700.
    let context = open_below(open_folder(workspace)?, &name(context)?.to_string_lossy(), None)?;
    let attachments = open_below(context, &name(attachments)?.to_string_lossy(), Some(0o700))?;
    let folder = open_below(attachments, &name(folder)?.to_string_lossy(), Some(0o700))?;
    let (part_name, complete_name) = (name(part_path)?, name(complete)?);
    let flags = OFlags::WRONLY | OFlags::CREATE | OFlags::APPEND | OFlags::NOFOLLOW | OFlags::CLOEXEC;
    let mut file = std::fs::File::from(openat(&folder, part_name, flags, Mode::from_raw_mode(0o600))?);
    if !data.is_empty() {
        file.write_all(data)?;
    }
    let size = file.metadata()?.len();

    if last {
        file.sync_all()?;
        drop(file);
        renameat(&folder, part_name, &folder, complete_name)?;
    }
    Ok(size)
}

/// Takes one part of an upload (section 15.1, rules 1 to 6). `workspace` is
/// the folder of a `READY` workspace: the caller checked. `part.workspace_id`
/// is not read here.
///
/// The folder of the upload is
/// `<workspace>/.context/attachments/<part.upload_id>/`. Its `.part` file
/// holds the bytes of an upload that did not end. `<name>` is
/// `clean_name(&part.name)`. The steps, in this order:
///
/// 1. **The checks**, each `INVALID_ARGUMENT`, before anything on the disk:
///    - `part.upload_id` is not a UUID v4 (`bastion_protocol::ids::is_valid_id`).
///    - `part.media_type` is not `<type>/<subtype>`: it must have 3 to
///      `MEDIA_TYPE_MAX` characters, every one printable ASCII with no space
///      (0x21 to 0x7E), exactly one `/`, and text at both sides of it.
///    - `part.data` has more than `UPLOAD_CHUNK_MAX_BYTES` bytes.
///    - `part.total_bytes` is above `ATTACHMENT_MAX_BYTES`.
/// 2. **Complete already.** When the folder of the upload holds a regular
///    file `<name>`: nothing is written, and the answer is `path`, `received`
///    the size of that file, `complete` true. This is so for every part,
///    with any offset and with `last` true or false.
/// 3. `received` is the size of `.part`, and 0 when there is none.
/// 4. **Order.** `part.offset` is not `received`: nothing is written, and
///    the answer is `path` empty, `received`, `complete` false. This is no
///    error, also for a part with `last` true.
/// 5. `received` plus the bytes of `part.data` is above `part.total_bytes`:
///    `INVALID_ARGUMENT`, and nothing is written.
/// 6. `part.last` is true and `received` plus the bytes of `part.data` is
///    below `part.total_bytes`: `INVALID_ARGUMENT`, and nothing is written.
/// 7. **The write.** Makes `attachments/` and the folder of the upload when
///    they are missing (mode 0700). It does not make `.context`. Appends
///    `part.data` to `.part` (made with mode 0600 when missing). A part
///    with no data and `last` false writes nothing, and can make the
///    folders and an empty `.part`.
/// 8. **The end**, for `part.last` true: `fsync` on `.part`, then a rename
///    of `.part` to `<name>` in the same folder. The answer is `path`
///    `.context/attachments/<upload_id>/<name>`, `received` =
///    `part.total_bytes`, `complete` true. A part with `last` true, no data
///    and `total_bytes` 0 makes an empty complete file.
/// 9. For `part.last` false the answer is `path` empty, `received` the new
///    size of `.part`, `complete` false. The upload is not complete before
///    a part with `last` true, also when `.part` has `total_bytes` bytes.
///
/// `path` of a complete answer is relative to the folder of the workspace,
/// with `/`, and always `.context/attachments/<upload_id>/<name>`.
///
/// **A write that failed** (a folder that cannot be made, `.context` that
/// is missing, an open, a write, the `fsync` or the rename that failed, a
/// size that cannot be read, a thing at the place of `.part` or of `<name>`
/// that is not a regular file): `TOOL_FAILED` with the message
/// `WRITE_FAILED`, exactly. The cause goes to the log with
/// `tracing::warn!`, never into the message: the text of a system error can
/// hold a path of the host.
///
/// No blocking call: `tokio::fs`, or `spawn_blocking`.
pub async fn upload(workspace: &Path, part: &pb::UploadAttachment) -> Result<pb::UploadStatus, EngineError> {
    upload_to(workspace, part, false).await
}

async fn upload_to(workspace: &Path, part: &pb::UploadAttachment, chief: bool) -> Result<pb::UploadStatus, EngineError> {
    if !is_valid_id(&part.upload_id) {
        return Err(EngineError::invalid("upload_id is not a UUID v4"));
    }
    if !valid_media_type(&part.media_type) {
        return Err(EngineError::invalid("media_type is not a type/subtype"));
    }
    if part.data.len() > UPLOAD_CHUNK_MAX_BYTES {
        return Err(EngineError::invalid("the part holds more than UPLOAD_CHUNK_MAX_BYTES bytes"));
    }
    if part.total_bytes > ATTACHMENT_MAX_BYTES {
        return Err(EngineError::invalid("total_bytes is above ATTACHMENT_MAX_BYTES"));
    }

    let name = clean_name(&part.name);
    let attachments = workspace.join(ATTACHMENTS);
    let folder = attachments.join(&part.upload_id);
    let complete = folder.join(&name);
    let part_path = folder.join(PART_NAME);

    if let Some(size) = regular_size(&complete).await.map_err(write_failed)? {
        return Ok(pb::UploadStatus {
            path: complete_path(&part.upload_id, &name),
            received: size,
            complete: true,
        });
    }

    let received = regular_size(&part_path).await.map_err(write_failed)?.unwrap_or(0);

    if part.offset != received {
        return Ok(pb::UploadStatus {
            path: String::new(),
            received,
            complete: false,
        });
    }

    let new_len = received + part.data.len() as u64;
    if new_len > part.total_bytes {
        return Err(EngineError::invalid("the part would pass total_bytes"));
    }
    if part.last && new_len < part.total_bytes {
        return Err(EngineError::invalid("the last part holds fewer bytes than total_bytes"));
    }

    let data = part.data.clone();
    let last = part.last;
    let image = chief.then(|| (workspace.to_path_buf(), part.upload_id.clone(), part.media_type.clone()));
    let written = crate::helpers::blocking(move || {
        if let Some((state, id, media_type)) = image {
            prepare_chief_image(&state, &id, &media_type, received, &data, last)?;
        }
        write_part(&attachments, &folder, &part_path, &complete, &data, last).map_err(write_failed)
    })
    .await?;

    if part.last {
        Ok(pb::UploadStatus {
            path: complete_path(&part.upload_id, &name),
            received: part.total_bytes,
            complete: true,
        })
    } else {
        Ok(pb::UploadStatus {
            path: String::new(),
            received: written,
            complete: false,
        })
    }
}

/// Removes the uploads that did not end (section 15.1, rule 8). Not async:
/// the caller decides on which thread it runs.
///
/// For each folder directly under `<workspace>/.context/attachments/` (an
/// entry that is not a folder, and a link, are skipped; a `.context` or an
/// `attachments` that is a link is not entered): when it holds a
/// regular file `.part` whose modification time is more than `max_age`
/// before `now`, that file is removed. A `.part` with a modification time
/// after `now`, or exactly `max_age` before it, stays. When the folder is
/// empty after a removal, the folder is removed too. A folder that was
/// empty before, and a folder with no `.part`, stay as they are.
///
/// A file with another name is never removed, whatever its age: a complete
/// attachment stays.
///
/// Returns how many `.part` files it removed. A missing
/// `.context/attachments/` folder, or a missing `.context`, is `Ok(0)`.
/// Every other error of the file system is returned at once.
pub fn sweep_parts(workspace: &Path, now: SystemTime, max_age: Duration) -> std::io::Result<usize> {
    let attachments = workspace.join(ATTACHMENTS);
    for folder in [workspace.join(".context"), attachments.clone()] {
        match std::fs::symlink_metadata(&folder) {
            Ok(metadata) if metadata.is_dir() => {}
            // A link leads out of the workspace: nothing there is removed.
            Ok(_) => {
                tracing::warn!(folder = %folder.display(), "a folder of the attachments is a link or a file: no sweep");
                return Ok(0);
            }
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(0),
            Err(e) => return Err(e),
        }
    }
    let entries = match std::fs::read_dir(&attachments) {
        Ok(entries) => entries,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(0),
        Err(e) => return Err(e),
    };

    let mut removed = 0;
    for entry in entries {
        let entry = entry?;
        // `file_type` of an entry never follows a link, so a link is skipped.
        if !entry.file_type()?.is_dir() {
            continue;
        }
        let folder = entry.path();
        let part = folder.join(PART_NAME);

        let metadata = match std::fs::symlink_metadata(&part) {
            Ok(metadata) => metadata,
            Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
            Err(e) => return Err(e),
        };
        if !metadata.file_type().is_file() {
            continue;
        }

        let age = match now.duration_since(metadata.modified()?) {
            Ok(age) => age,
            // A `.part` with a time after `now` stays.
            Err(_) => continue,
        };
        if age <= max_age {
            continue;
        }

        std::fs::remove_file(&part)?;
        removed += 1;
        if is_empty(&folder)? {
            std::fs::remove_dir(&folder)?;
        }
    }
    Ok(removed)
}

/// True when the folder holds no entry.
fn is_empty(folder: &Path) -> std::io::Result<bool> {
    Ok(std::fs::read_dir(folder)?.next().is_none())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    const ID: &str = "11111111-1111-4111-8111-111111111111";
    const OTHER: &str = "22222222-2222-4222-8222-222222222222";

    fn workspace() -> (tempfile::TempDir, PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = std::fs::canonicalize(dir.path()).expect("resolve");
        std::fs::create_dir(folder.join(".context")).expect(".context");
        (dir, folder)
    }

    fn part(total: u64, offset: u64, data: &[u8], last: bool) -> pb::UploadAttachment {
        pb::UploadAttachment {
            workspace_id: "33333333-3333-4333-8333-333333333333".into(),
            upload_id: ID.into(),
            name: "shot.png".into(),
            media_type: "image/png".into(),
            total_bytes: total,
            offset,
            data: data.to_vec(),
            last,
        }
    }

    #[test]
    fn e39_clean_name_cuts_a_three_byte_character_at_a_boundary() {
        let name = format!("{}.png", "\u{3042}".repeat(100));
        assert_eq!(name.len(), 304);
        let cut = clean_name(&name);
        assert_eq!(cut, format!("{}.png", "\u{3042}".repeat(65)));
        assert!(cut.len() <= CLEAN_NAME_MAX_BYTES);
        assert!(cut.ends_with(".png"));
    }

    #[test]
    fn e39_clean_name_of_dot_dot_is_attachment() {
        assert_eq!(clean_name(".."), "attachment");
    }

    #[tokio::test]
    async fn e39_an_empty_last_part_completes_an_empty_file() {
        let (_dir, ws) = workspace();
        let done = upload(&ws, &part(0, 0, b"", true)).await.expect("empty upload");
        let path = format!(".context/attachments/{ID}/shot.png");
        assert_eq!(
            done,
            pb::UploadStatus {
                path: path.clone(),
                received: 0,
                complete: true,
            }
        );
        assert_eq!(std::fs::read(ws.join(&path)).expect("read"), b"");
    }

    #[tokio::test]
    async fn e39_two_uploads_of_the_same_name_are_two_files() {
        let (_dir, ws) = workspace();
        let mut first = part(3, 0, b"abc", true);
        first.name = "shot.png".into();
        let mut second = part(3, 0, b"xyz", true);
        second.upload_id = OTHER.into();
        second.name = "shot.png".into();

        assert!(upload(&ws, &first).await.expect("first").complete);
        assert!(upload(&ws, &second).await.expect("second").complete);

        let first_path = ws.join(format!(".context/attachments/{ID}/shot.png"));
        let second_path = ws.join(format!(".context/attachments/{OTHER}/shot.png"));
        assert_eq!(std::fs::read(&first_path).expect("read first"), b"abc");
        assert_eq!(std::fs::read(&second_path).expect("read second"), b"xyz");
    }

    #[test]
    fn e39_sweep_keeps_a_part_of_one_hour_and_a_complete_file_of_any_age() {
        let (_dir, ws) = workspace();
        let now = SystemTime::now();
        let attachments = ws.join(ATTACHMENTS);
        std::fs::create_dir_all(attachments.join(ID)).expect("folder");
        std::fs::create_dir_all(attachments.join(OTHER)).expect("folder");

        let part_file = attachments.join(ID).join(PART_NAME);
        let part_handle = std::fs::File::create(&part_file).expect("file");
        part_handle.set_modified(now - Duration::from_secs(3_600)).expect("set the time");

        let complete_file = attachments.join(OTHER).join("shot.png");
        let complete_handle = std::fs::File::create(&complete_file).expect("file");
        complete_handle
            .set_modified(now - Duration::from_secs(10 * 365 * 24 * 3_600))
            .expect("set the time");

        assert_eq!(sweep_parts(&ws, now, Duration::from_secs(86_400)).expect("sweep"), 0);
        assert!(part_file.exists(), "a part of one hour stays");
        assert!(complete_file.exists(), "a complete file stays at any age");
    }

    /// Fix wave "work", item 3: an agent that links `.context`,
    /// `.context/attachments` or the folder of an upload elsewhere gets no
    /// byte of the owner's upload written there.
    #[tokio::test]
    async fn fix_work_a_linked_folder_of_the_attachments_is_refused() {
        for linked in [".context", ATTACHMENTS, &format!("{ATTACHMENTS}/{ID}")] {
            let (dir, ws) = workspace();
            let outside = dir.path().join("outside");
            std::fs::create_dir_all(&outside).expect("outside");
            let link = ws.join(linked);
            if link.exists() {
                std::fs::remove_dir(&link).expect("make room");
            }
            std::fs::create_dir_all(link.parent().expect("parent")).expect("folders");
            std::os::unix::fs::symlink(&outside, &link).expect("link");
            let error = upload(&ws, &part(3, 0, b"abc", true)).await.expect_err(linked);
            assert_eq!(
                (error.code, error.message.as_str()),
                (pb::ErrorCode::ToolFailed, WRITE_FAILED),
                "{linked}"
            );
            let written: Vec<_> = std::fs::read_dir(&outside).expect("outside").collect();
            assert!(written.is_empty(), "{linked}: {written:?}");
        }
    }

    /// Fix wave "work", item 3: `.part` is opened with no link followed, so a
    /// link put there after the look of `upload` writes nothing through it.
    #[test]
    fn fix_work_a_part_that_is_a_link_is_never_appended_to() {
        let (dir, ws) = workspace();
        let outside = dir.path().join("outside.txt");
        std::fs::write(&outside, "the owner's\n").expect("outside");
        let (attachments, folder) = (ws.join(ATTACHMENTS), ws.join(ATTACHMENTS).join(ID));
        std::fs::create_dir_all(&folder).expect("folder");
        let part_path = folder.join(PART_NAME);
        std::os::unix::fs::symlink(&outside, &part_path).expect("link");
        write_part(&attachments, &folder, &part_path, &folder.join("shot.png"), b"abc", false).expect_err("a link");
        assert_eq!(std::fs::read_to_string(&outside).expect("read"), "the owner's\n");
    }

    /// Fix wave "work", item 3: the sweep never reaches through a linked
    /// attachments folder.
    #[test]
    fn fix_work_the_sweep_does_not_follow_a_linked_attachments_folder() {
        let (dir, ws) = workspace();
        let outside = dir.path().join("outside");
        std::fs::create_dir_all(outside.join(ID)).expect("outside");
        let part_file = outside.join(ID).join(PART_NAME);
        std::fs::File::create(&part_file)
            .expect("file")
            .set_modified(SystemTime::now() - Duration::from_secs(10 * 86_400))
            .expect("set the time");
        std::os::unix::fs::symlink(&outside, ws.join(ATTACHMENTS)).expect("link");
        assert_eq!(sweep_parts(&ws, SystemTime::now(), Duration::from_secs(86_400)).expect("sweep"), 0);
        assert!(part_file.exists());
    }

    /// The lead's finding 6: each folder of an upload is opened from the
    /// one above it with no link followed, so a link at the place of the
    /// folder of the upload, or of `attachments`, writes nothing outside
    /// and makes no folder there.
    #[test]
    fn fix_agents_engine_no_folder_of_an_upload_is_reached_through_a_link() {
        for linked in [ATTACHMENTS.to_string(), format!("{ATTACHMENTS}/{ID}")] {
            let (dir, ws) = workspace();
            let outside = dir.path().join("outside");
            std::fs::create_dir(&outside).expect("outside");
            let link = ws.join(&linked);
            std::fs::create_dir_all(link.parent().expect("parent")).expect("folders");
            std::os::unix::fs::symlink(&outside, &link).expect("link");
            let (attachments, folder) = (ws.join(ATTACHMENTS), ws.join(ATTACHMENTS).join(ID));
            let error = write_part(
                &attachments,
                &folder,
                &folder.join(PART_NAME),
                &folder.join("shot.png"),
                b"abc",
                true,
            )
            .expect_err("a link on the way");
            assert!(crate::helpers::is_in_the_way(&error), "{linked}: {error}");
            assert_eq!(std::fs::read_dir(&outside).expect("read").count(), 0, "{linked}");
        }
    }
}
