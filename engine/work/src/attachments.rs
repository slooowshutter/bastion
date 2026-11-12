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
//! not a regular file (a link, a folder) is a write that failed.

// The stubs do not use their arguments. Card E39 removes this line, and the
// `dead_code` line of each constant below.
#![allow(unused_variables)]

use std::path::Path;
use std::time::{Duration, SystemTime};

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

/// The file of an upload that did not end, in the folder of the upload.
#[allow(dead_code)]
const PART_NAME: &str = ".part";

/// The folder of the attachments, from the folder of a workspace.
#[allow(dead_code)]
const ATTACHMENTS: &str = ".context/attachments";

/// A clean name has at most this many bytes of UTF-8 (section 15.2).
#[allow(dead_code)]
const CLEAN_NAME_MAX_BYTES: usize = 200;

/// An extension, with its `.`, has at most this many bytes (section 15.2).
#[allow(dead_code)]
const EXTENSION_MAX_BYTES: usize = 16;

/// A media type has at most this many characters (section 15.1, rule 6).
#[allow(dead_code)]
const MEDIA_TYPE_MAX: usize = 100;

/// The name that replaces a name that cannot be used (section 15.2).
#[allow(dead_code)]
const FALLBACK_NAME: &str = "attachment";

/// The message of every `TOOL_FAILED` of `upload`. It holds no path: the
/// text of the system error goes to the log only.
#[allow(dead_code)]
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
    not_built("E39")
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
///    - `part.upload_id` is not a UUID v4 (`pitwall_protocol::ids::is_valid_id`).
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
    not_built("E39")
}

/// Removes the uploads that did not end (section 15.1, rule 8). Not async:
/// the caller decides on which thread it runs.
///
/// For each folder directly under `<workspace>/.context/attachments/` (an
/// entry that is not a folder, and a link, are skipped): when it holds a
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
    not_built("E39")
}
