//! Acceptance tests of card E39: the upload of attachments
//! (CONTRACTS-3.md sections 15.1 and 15.2).
//!
//! A workspace is a temp folder with a `.context` folder. No engine runs
//! here: `upload` keeps nothing in memory, so each call stands alone.

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

use bastion_core::limits::{ATTACHMENT_MAX_BYTES, UPLOAD_CHUNK_MAX_BYTES, UPLOAD_PART_MAX_AGE};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_work::attachments::{clean_name, sweep_parts, upload};

const ID: &str = "11111111-1111-4111-8111-111111111111";
const OTHER: &str = "22222222-2222-4222-8222-222222222222";

/// The folder of a workspace with its `.context` folder.
fn workspace() -> (tempfile::TempDir, PathBuf) {
    let dir = tempfile::tempdir().expect("temp dir");
    let folder = std::fs::canonicalize(dir.path()).expect("resolve");
    std::fs::create_dir(folder.join(".context")).expect(".context");
    (dir, folder)
}

/// One part of the upload `ID` of a file `shot.png`.
fn part(total: usize, offset: usize, data: &[u8], last: bool) -> pb::UploadAttachment {
    pb::UploadAttachment {
        workspace_id: "33333333-3333-4333-8333-333333333333".into(),
        upload_id: ID.into(),
        name: "shot.png".into(),
        media_type: "image/png".into(),
        total_bytes: total as u64,
        offset: offset as u64,
        data: data.to_vec(),
        last,
    }
}

fn status(path: &str, received: usize, complete: bool) -> pb::UploadStatus {
    pb::UploadStatus {
        path: path.into(),
        received: received as u64,
        complete,
    }
}

/// 1,000 bytes that are not all the same.
fn bytes() -> Vec<u8> {
    (0..1_000u32).map(|i| (i % 251) as u8).collect()
}

fn folder_of(workspace: &Path, id: &str) -> PathBuf {
    workspace.join(".context/attachments").join(id)
}

fn mode_of(path: &Path) -> u32 {
    std::fs::symlink_metadata(path).expect("metadata").permissions().mode() & 0o777
}

/// The names in a folder, sorted.
fn names_in(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(folder)
        .expect("read the folder")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

const SHOT: &str = ".context/attachments/11111111-1111-4111-8111-111111111111/shot.png";

#[tokio::test]
async fn e39_a_file_in_three_parts_is_complete_with_its_exact_bytes() {
    let (_dir, ws) = workspace();
    let file = bytes();
    let folder = folder_of(&ws, ID);

    let first = upload(&ws, &part(1_000, 0, &file[..400], false)).await.expect("part 1");
    assert_eq!(first, status("", 400, false));
    assert_eq!(names_in(&folder), [".part"]);
    assert_eq!(std::fs::read(folder.join(".part")).expect("read"), &file[..400]);
    assert_eq!(mode_of(&ws.join(".context/attachments")), 0o700);
    assert_eq!(mode_of(&folder), 0o700);
    assert_eq!(mode_of(&folder.join(".part")), 0o600);

    let second = upload(&ws, &part(1_000, 400, &file[400..800], false)).await.expect("part 2");
    assert_eq!(second, status("", 800, false));

    let third = upload(&ws, &part(1_000, 800, &file[800..], true)).await.expect("part 3");
    assert_eq!(third, status(SHOT, 1_000, true));
    assert_eq!(names_in(&folder), ["shot.png"], "the .part file is gone");
    assert_eq!(std::fs::read(ws.join(SHOT)).expect("read"), file);
    assert_eq!(mode_of(&ws.join(SHOT)), 0o600);
}

#[tokio::test]
async fn e39_a_part_that_comes_again_is_answered_and_not_written_twice() {
    let (_dir, ws) = workspace();
    let file = bytes();
    let part_file = folder_of(&ws, ID).join(".part");
    upload(&ws, &part(1_000, 0, &file[..400], false)).await.expect("part 1");
    upload(&ws, &part(1_000, 400, &file[400..800], false)).await.expect("part 2");

    // The first part again, and the second one again: the answer says where to go on.
    let again = upload(&ws, &part(1_000, 0, &file[..400], false)).await.expect("part 1 again");
    assert_eq!(again, status("", 800, false));
    let again = upload(&ws, &part(1_000, 400, &file[400..800], false)).await.expect("part 2 again");
    assert_eq!(again, status("", 800, false));
    assert_eq!(std::fs::read(&part_file).expect("read"), &file[..800]);

    // A `last` part with an old offset is no error either, and ends nothing.
    let again = upload(&ws, &part(1_000, 400, &file[400..], true)).await.expect("an old last part");
    assert_eq!(again, status("", 800, false));
    assert_eq!(std::fs::read(&part_file).expect("read"), &file[..800]);
}

#[tokio::test]
async fn e39_a_part_with_an_offset_ahead_is_answered_and_not_written() {
    let (_dir, ws) = workspace();
    let file = bytes();
    upload(&ws, &part(1_000, 0, &file[..400], false)).await.expect("part 1");

    let ahead = upload(&ws, &part(1_000, 800, &file[800..], true)).await.expect("a part ahead");
    assert_eq!(ahead, status("", 400, false));
    assert_eq!(std::fs::read(folder_of(&ws, ID).join(".part")).expect("read"), &file[..400]);

    // Ahead of an upload that has nothing yet: `received` is 0.
    let mut other = part(1_000, 400, &file[400..800], false);
    other.upload_id = OTHER.into();
    assert_eq!(upload(&ws, &other).await.expect("a part ahead"), status("", 0, false));
    let other_part = folder_of(&ws, OTHER).join(".part");
    assert!(!other_part.exists() || std::fs::read(&other_part).expect("read").is_empty());
}

#[tokio::test]
async fn e39_last_with_fewer_bytes_than_the_total_is_refused() {
    let (_dir, ws) = workspace();
    let file = bytes();
    upload(&ws, &part(1_000, 0, &file[..400], false)).await.expect("part 1");

    let error = upload(&ws, &part(1_000, 400, &file[400..800], true))
        .await
        .expect_err("too few bytes");
    assert_eq!(error.code, ErrorCode::InvalidArgument);
    let folder = folder_of(&ws, ID);
    assert_eq!(names_in(&folder), [".part"]);
    assert_eq!(
        std::fs::read(folder.join(".part")).expect("read"),
        &file[..400],
        "nothing was written"
    );

    // The upload goes on after the refusal.
    let end = upload(&ws, &part(1_000, 400, &file[400..], true)).await.expect("the rest");
    assert_eq!(end, status(SHOT, 1_000, true));
}

#[tokio::test]
async fn e39_a_part_that_would_pass_the_total_is_refused() {
    let (_dir, ws) = workspace();
    let file = bytes();
    upload(&ws, &part(500, 0, &file[..400], false)).await.expect("part 1");

    for last in [false, true] {
        let error = upload(&ws, &part(500, 400, &file[400..800], last))
            .await
            .expect_err("too many bytes");
        assert_eq!(error.code, ErrorCode::InvalidArgument, "last {last}");
    }
    assert_eq!(std::fs::read(folder_of(&ws, ID).join(".part")).expect("read"), &file[..400]);
}

#[tokio::test]
async fn e39_the_sizes_above_the_limits_are_refused() {
    let (_dir, ws) = workspace();

    // One byte above the limit of a part.
    let big = vec![7u8; UPLOAD_CHUNK_MAX_BYTES + 1];
    let error = upload(&ws, &part(big.len(), 0, &big, true)).await.expect_err("a part too big");
    assert_eq!(error.code, ErrorCode::InvalidArgument);

    // One byte above the limit of a file.
    let mut too_long = part(0, 0, b"abc", false);
    too_long.total_bytes = ATTACHMENT_MAX_BYTES + 1;
    let error = upload(&ws, &too_long).await.expect_err("a file too big");
    assert_eq!(error.code, ErrorCode::InvalidArgument);

    assert!(
        !ws.join(".context/attachments").exists(),
        "a refused part makes nothing on the disk"
    );

    // Both limits themselves are allowed.
    let full = vec![7u8; UPLOAD_CHUNK_MAX_BYTES];
    let mut at_limit = part(0, 0, &full, false);
    at_limit.total_bytes = ATTACHMENT_MAX_BYTES;
    let taken = upload(&ws, &at_limit).await.expect("a part at the limit");
    assert_eq!(taken, status("", UPLOAD_CHUNK_MAX_BYTES, false));
}

#[tokio::test]
async fn e39_an_upload_id_that_is_not_a_uuid_v4_is_refused() {
    let (_dir, ws) = workspace();
    for id in [
        "",
        "shot",
        "..",
        "../../../etc",
        "11111111-1111-1111-8111-111111111111",
        "11111111-1111-4111-8111-11111111111",
        "11111111-1111-4111-8111-1111111111111",
        "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
        "11111111/1111-4111-8111-111111111111",
    ] {
        let mut bad = part(3, 0, b"abc", true);
        bad.upload_id = id.into();
        let error = upload(&ws, &bad).await.expect_err("a bad upload_id");
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{id:?}");
    }
    assert!(
        !ws.join(".context/attachments").exists(),
        "a refused part makes nothing on the disk"
    );
}

#[tokio::test]
async fn e39_a_bad_media_type_is_refused() {
    let (_dir, ws) = workspace();
    let long = format!("image/{}", "a".repeat(95));
    for media_type in [
        "",
        "png",
        "/png",
        "image/",
        "/",
        "image/png/extra",
        "image /png",
        "image/p ng",
        "image/png\n",
        "image/pn\u{7f}g",
        "imagé/png",
        long.as_str(),
    ] {
        let mut bad = part(3, 0, b"abc", true);
        bad.media_type = media_type.into();
        let error = upload(&ws, &bad).await.expect_err("a bad media type");
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{media_type:?}");
    }
    assert!(
        !ws.join(".context/attachments").exists(),
        "a refused part makes nothing on the disk"
    );

    // 100 characters, and the signs that real types hold, are allowed.
    let longest = format!("image/{}", "a".repeat(94));
    for (id, media_type) in [(ID, longest.as_str()), (OTHER, "application/vnd.api+json;v=1.0")] {
        let mut good = part(3, 0, b"abc", true);
        good.upload_id = id.into();
        good.media_type = media_type.into();
        assert!(upload(&ws, &good).await.expect("a good media type").complete, "{media_type:?}");
    }
}

#[tokio::test]
async fn e39_a_part_for_a_complete_upload_answers_the_same_again() {
    let (_dir, ws) = workspace();
    let file = bytes();
    upload(&ws, &part(1_000, 0, &file[..600], false)).await.expect("part 1");
    let end = upload(&ws, &part(1_000, 600, &file[600..], true)).await.expect("part 2");
    assert_eq!(end, status(SHOT, 1_000, true));

    // The last part again, as a client sends it after a cut.
    let again = upload(&ws, &part(1_000, 600, &file[600..], true))
        .await
        .expect("the last part again");
    assert_eq!(again, status(SHOT, 1_000, true));
    // Any other part of that upload gets the same answer.
    let again = upload(&ws, &part(1_000, 0, &file[..600], false))
        .await
        .expect("the first part again");
    assert_eq!(again, status(SHOT, 1_000, true));

    assert_eq!(names_in(&folder_of(&ws, ID)), ["shot.png"]);
    assert_eq!(std::fs::read(ws.join(SHOT)).expect("read"), file, "nothing was written twice");
}

/// The first two parts on one runtime, the rest on a new one: what a new
/// engine process knows of the upload is only what is on the disk.
#[test]
fn e39_an_upload_goes_on_after_an_engine_restart() {
    let (_dir, ws) = workspace();
    let file = bytes();
    let runtime = || tokio::runtime::Builder::new_current_thread().enable_all().build().expect("runtime");

    let before = runtime();
    before.block_on(async {
        upload(&ws, &part(1_000, 0, &file[..300], false)).await.expect("part 1");
        upload(&ws, &part(1_000, 300, &file[300..600], false)).await.expect("part 2");
    });
    drop(before);

    let after = runtime();
    after.block_on(async {
        // The client asks where the engine is with a part that it sent already.
        let asked = upload(&ws, &part(1_000, 0, &file[..300], false)).await.expect("part 1 again");
        assert_eq!(asked, status("", 600, false));
        let end = upload(&ws, &part(1_000, 600, &file[600..], true)).await.expect("the rest");
        assert_eq!(end, status(SHOT, 1_000, true));
    });
    assert_eq!(std::fs::read(ws.join(SHOT)).expect("read"), file);
}

#[tokio::test]
async fn e39_the_path_holds_the_clean_name() {
    let (_dir, ws) = workspace();
    let mut named = part(3, 0, b"abc", true);
    named.name = "/Users/owner/Desktop/Screen shot\t1.png".into();
    let done = upload(&ws, &named).await.expect("upload");
    let path = format!(".context/attachments/{ID}/Screen shot_1.png");
    assert_eq!(done, status(&path, 3, true));
    assert_eq!(std::fs::read(ws.join(&path)).expect("read"), b"abc");

    let mut hidden = part(3, 0, b"abc", true);
    hidden.upload_id = OTHER.into();
    hidden.name = "../../.env".into();
    let done = upload(&ws, &hidden).await.expect("upload");
    assert_eq!(done, status(&format!(".context/attachments/{OTHER}/attachment"), 3, true));
    assert_eq!(names_in(&ws.join(".context/attachments")), [ID, OTHER]);
}

#[tokio::test]
async fn e39_a_write_that_failed_is_tool_failed_with_a_fixed_text() {
    // The workspace has no `.context` folder: `upload` does not make it.
    let dir = tempfile::tempdir().expect("temp dir");
    let ws = std::fs::canonicalize(dir.path()).expect("resolve");
    let error = upload(&ws, &part(3, 0, b"abc", true)).await.expect_err("no .context");
    assert_eq!(error.code, ErrorCode::ToolFailed);
    assert_eq!(error.message, "the attachment could not be written on the host");
    assert!(!ws.join(".context").exists());
}

#[test]
fn e39_clean_name_keeps_the_part_after_the_last_slash() {
    assert_eq!(clean_name("shot.png"), "shot.png");
    assert_eq!(clean_name("/Users/owner/Desktop/shot 1.png"), "shot 1.png");
    assert_eq!(clean_name("C:\\Users\\owner\\shot.png"), "shot.png");
    assert_eq!(clean_name("a/b\\c.txt"), "c.txt");
    assert_eq!(clean_name("a\\b/c.txt"), "c.txt");
    assert_eq!(clean_name("../../etc/passwd"), "passwd");
    assert_eq!(clean_name("Ünïcödé 日本.txt"), "Ünïcödé 日本.txt");
}

#[test]
fn e39_clean_name_replaces_control_characters_and_trims_spaces() {
    assert_eq!(clean_name("a\tb\u{7f}c\n.txt"), "a_b_c_.txt");
    assert_eq!(clean_name("\u{0}\u{1f}"), "__");
    assert_eq!(clean_name("  notes.md  "), "notes.md");
    assert_eq!(clean_name("dir/  notes.md "), "notes.md");
    // A tab is a control character, not a space: it stays, as `_`.
    assert_eq!(clean_name("\tnotes.md "), "_notes.md");
}

#[test]
fn e39_clean_name_replaces_a_name_that_cannot_be_used() {
    for name in ["", "   ", ".", "..", "dir/", "dir\\", "a/..", " . ", ".env", ".gitignore", "..."] {
        assert_eq!(clean_name(name), "attachment", "{name:?}");
    }
    // The extension is kept when the name has one.
    assert_eq!(clean_name(".env.png"), "attachment.png");
    assert_eq!(clean_name("..hidden.tar"), "attachment.tar");
    // A `.` at the end is no extension.
    assert_eq!(clean_name("a."), "a.");
}

#[test]
fn e39_clean_name_cuts_a_long_name_and_keeps_the_extension() {
    let long = format!("{}.png", "a".repeat(300));
    assert_eq!(clean_name(&long), format!("{}.png", "a".repeat(196)));

    // Exactly 200 bytes is not cut.
    let fits = format!("{}.png", "a".repeat(196));
    assert_eq!(clean_name(&fits), fits);

    // No extension: the first 200 bytes.
    assert_eq!(clean_name(&"b".repeat(300)), "b".repeat(200));

    // An extension of 16 bytes with its `.` is kept, one of 17 is not.
    let ext16 = format!("{}.{}", "a".repeat(300), "x".repeat(15));
    assert_eq!(clean_name(&ext16), format!("{}.{}", "a".repeat(184), "x".repeat(15)));
    let ext17 = format!("{}.{}", "a".repeat(190), "x".repeat(16));
    assert_eq!(clean_name(&ext17), format!("{}.{}", "a".repeat(190), "x".repeat(9)));

    // A character of 2 bytes is never cut in two: 97 of them are 194 bytes,
    // and one more would pass the 195 bytes that `.jpeg` leaves.
    let wide = format!("{}.jpeg", "é".repeat(150));
    let cut = clean_name(&wide);
    assert_eq!(cut, format!("{}.jpeg", "é".repeat(97)));
    assert!(cut.len() <= 200);
}

/// An upload folder with one file of a given age.
fn aged(ws: &Path, id: &str, name: &str, age: Duration, now: SystemTime) -> PathBuf {
    let folder = folder_of(ws, id);
    std::fs::create_dir_all(&folder).expect("folder");
    let path = folder.join(name);
    let file = std::fs::File::create(&path).expect("file");
    file.set_modified(now - age).expect("set the time");
    path
}

#[test]
fn e39_sweep_parts_removes_an_old_part_and_its_empty_folder() {
    let (_dir, ws) = workspace();
    let now = SystemTime::now();
    let hour = Duration::from_secs(3_600);
    let old = aged(&ws, ID, ".part", UPLOAD_PART_MAX_AGE + hour, now);
    let new = aged(&ws, OTHER, ".part", hour, now);
    // A complete file is kept at any age.
    let third = "33333333-3333-4333-8333-333333333333";
    let complete = aged(&ws, third, "shot.png", UPLOAD_PART_MAX_AGE * 30, now);
    // An old part beside a file: the part goes, the folder stays.
    let fourth = "44444444-4444-4444-8444-444444444444";
    let beside = aged(&ws, fourth, ".part", UPLOAD_PART_MAX_AGE * 2, now);
    let kept = aged(&ws, fourth, "notes.txt", UPLOAD_PART_MAX_AGE * 2, now);

    assert_eq!(sweep_parts(&ws, now, UPLOAD_PART_MAX_AGE).expect("sweep"), 2);
    assert!(!old.exists(), "the old part is removed");
    assert!(!folder_of(&ws, ID).exists(), "and its empty folder");
    assert!(new.exists(), "a new part stays");
    assert!(complete.exists(), "a complete file stays");
    assert!(!beside.exists());
    assert!(kept.exists());
    assert_eq!(names_in(&ws.join(".context/attachments")), [OTHER, third, fourth]);

    // A second sweep finds nothing.
    assert_eq!(sweep_parts(&ws, now, UPLOAD_PART_MAX_AGE).expect("sweep"), 0);
}

#[test]
fn e39_sweep_parts_with_no_folder_removes_nothing() {
    let (_dir, ws) = workspace();
    // A whole second, so that a file system with coarse times keeps it exactly.
    let now = SystemTime::UNIX_EPOCH + Duration::from_secs(1_800_000_000);
    assert_eq!(sweep_parts(&ws, now, UPLOAD_PART_MAX_AGE).expect("no attachments folder"), 0);
    let bare = tempfile::tempdir().expect("temp dir");
    assert_eq!(sweep_parts(bare.path(), now, UPLOAD_PART_MAX_AGE).expect("no .context folder"), 0);

    // A part of exactly the age stays, and one that is 1 second older goes.
    let edge = aged(&ws, ID, ".part", UPLOAD_PART_MAX_AGE, now);
    assert_eq!(sweep_parts(&ws, now, UPLOAD_PART_MAX_AGE).expect("sweep"), 0);
    assert!(edge.exists());
    assert_eq!(
        sweep_parts(&ws, now + Duration::from_secs(1), UPLOAD_PART_MAX_AGE).expect("sweep"),
        1
    );
    assert!(!edge.exists());
}
