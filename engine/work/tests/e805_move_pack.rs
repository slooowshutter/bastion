//! Card E805. The pack format of a move (CONTRACTS-8.md 7.5): the writer
//! and the reader, `pitwall_work::move_pack`.
//!
//! The reader is a security gate: a package comes from another host. So
//! most tests here make a pack byte by byte, with the small encoder below
//! (the format of 7.5 is the contract: the encoder is test support, not the
//! thing tested), and check that a pack that breaks a rule is refused whole,
//! that the folder it was read into is gone, and that nothing was written
//! outside it.

use std::collections::BTreeMap;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::{MOVE_PACK_ENTRIES_MAX, MOVE_PACK_PATH_MAX_BYTES};
use pitwall_protocol::pb::ErrorCode;
use pitwall_work::move_pack::{PackCount, PackEntry, PackError, PackKind, read_pack, write_pack};

// ------------------------------------------------------------ the format

/// One entry of a pack as 7.5 writes it.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Raw {
    kind: u8,
    path: Vec<u8>,
    mode: u32,
    data: Vec<u8>,
}

fn file(path: &str, mode: u32, data: &[u8]) -> Raw {
    Raw {
        kind: 1,
        path: path.as_bytes().to_vec(),
        mode,
        data: data.to_vec(),
    }
}

fn folder(path: &str, mode: u32) -> Raw {
    Raw {
        kind: 2,
        path: path.as_bytes().to_vec(),
        mode,
        data: Vec::new(),
    }
}

fn link(path: &str, target: &str) -> Raw {
    Raw {
        kind: 3,
        path: path.as_bytes().to_vec(),
        mode: 0o777,
        data: target.as_bytes().to_vec(),
    }
}

/// The bytes of one entry: kind u8, path length u16 BE, path, mode u32 BE,
/// size u64 BE, data.
fn entry_bytes(raw: &Raw) -> Vec<u8> {
    let mut out = vec![raw.kind];
    out.extend_from_slice(&(raw.path.len() as u16).to_be_bytes());
    out.extend_from_slice(&raw.path);
    out.extend_from_slice(&raw.mode.to_be_bytes());
    out.extend_from_slice(&(raw.data.len() as u64).to_be_bytes());
    out.extend_from_slice(&raw.data);
    out
}

/// A whole pack: the header, the entries, the end.
fn pack_bytes(entries: &[Raw]) -> Vec<u8> {
    let mut out = b"PWPACK1\n".to_vec();
    for raw in entries {
        out.extend(entry_bytes(raw));
    }
    out.push(0);
    out
}

/// The entries of a pack that the writer made. Fails the test for bytes
/// that are not the format of 7.5.
fn decode(bytes: &[u8]) -> Vec<Raw> {
    assert!(bytes.starts_with(b"PWPACK1\n"), "the header of 7.5");
    let mut at = 8;
    let mut out = Vec::new();
    loop {
        let kind = bytes[at];
        at += 1;
        if kind == 0 {
            assert_eq!(at, bytes.len(), "nothing after the end");
            return out;
        }
        let length = u16::from_be_bytes([bytes[at], bytes[at + 1]]) as usize;
        at += 2;
        let path = bytes[at..at + length].to_vec();
        at += length;
        let mode = u32::from_be_bytes(bytes[at..at + 4].try_into().expect("4 bytes"));
        at += 4;
        let size = u64::from_be_bytes(bytes[at..at + 8].try_into().expect("8 bytes")) as usize;
        at += 8;
        let data = bytes[at..at + size].to_vec();
        at += size;
        out.push(Raw { kind, path, mode, data });
    }
}

// --------------------------------------------------------------- helpers

/// A new folder under /tmp, resolved (on macOS /tmp is /private/tmp).
fn temp() -> (tempfile::TempDir, PathBuf) {
    let dir = tempfile::Builder::new().prefix("pw805").tempdir_in("/tmp").expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    (dir, top)
}

fn put(path: &Path, bytes: &[u8], mode: u32) {
    std::fs::create_dir_all(path.parent().expect("a parent")).expect("folders");
    std::fs::write(path, bytes).expect("write");
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).expect("mode");
}

/// What a read of `entries` as a pack of `kind` gives, the folder it read
/// into (`<top>/out`), and a file beside it that no pack may touch.
struct Read {
    _dir: tempfile::TempDir,
    top: PathBuf,
    into: PathBuf,
    result: Result<PackCount, PackError>,
}

fn read_raw(kind: PackKind, bytes: &[u8], copy_list: &[&str]) -> Read {
    let (dir, top) = temp();
    put(&top.join("outside/keep.txt"), b"the owner's\n", 0o644);
    let pack = top.join("the.pack");
    std::fs::write(&pack, bytes).expect("write the pack");
    let into = top.join("out");
    let copy_list: Vec<String> = copy_list.iter().map(|pattern| pattern.to_string()).collect();
    let result = read_pack(kind, &pack, &into, &copy_list);
    Read {
        _dir: dir,
        top,
        into,
        result,
    }
}

fn read_entries(kind: PackKind, entries: &[Raw], copy_list: &[&str]) -> Read {
    read_raw(kind, &pack_bytes(entries), copy_list)
}

/// Every file, folder and link under `top` but `outside/` and the pack:
/// path, then `file <mode> <bytes>`, `folder <mode>` or `link <target>`.
fn picture(top: &Path) -> BTreeMap<String, String> {
    fn walk(top: &Path, dir: &Path, into: &mut BTreeMap<String, String>) {
        let mut entries: Vec<_> = std::fs::read_dir(dir).expect("read a folder").map(|e| e.expect("entry")).collect();
        entries.sort_by_key(|entry| entry.file_name());
        for entry in entries {
            let path = entry.path();
            let relative = path.strip_prefix(top).expect("under the top").to_string_lossy().into_owned();
            let meta = std::fs::symlink_metadata(&path).expect("meta");
            if meta.file_type().is_symlink() {
                let target = std::fs::read_link(&path).expect("link");
                into.insert(relative, format!("link {}", target.display()));
            } else if meta.is_dir() {
                into.insert(relative.clone(), format!("folder {:o}", meta.permissions().mode() & 0o777));
                walk(top, &path, into);
            } else {
                let bytes = std::fs::read(&path).expect("read");
                into.insert(
                    relative,
                    format!("file {:o} {}", meta.permissions().mode() & 0o777, String::from_utf8_lossy(&bytes)),
                );
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(top, top, &mut out);
    out
}

/// The pack was refused whole: `Damaged`, the folder it read into is gone,
/// and the file outside is as it was.
fn assert_damaged(read: &Read, what: &str) {
    match &read.result {
        Err(PackError::Damaged(_)) => {}
        other => panic!("{what}: not refused as damaged: {other:?}"),
    }
    assert!(!read.into.exists(), "{what}: the folder of a refused pack is removed");
    assert_eq!(
        std::fs::read(read.top.join("outside/keep.txt")).expect("the file outside"),
        b"the owner's\n",
        "{what}: nothing outside was written"
    );
    let outside: Vec<String> = picture(&read.top.join("outside")).into_keys().collect();
    assert_eq!(outside, ["keep.txt"], "{what}: nothing new outside");
}

/// The error a client reads for a refused pack (7.5).
fn assert_client_text(error: PackError, code: ErrorCode, text: &str) {
    let error: EngineError = error.into();
    assert_eq!((error.code, error.message.as_str()), (code, text));
}

/// A source folder with every kind of entry of a worktree.
fn source_tree(top: &Path) -> PathBuf {
    let src = top.join("src");
    put(&src.join("README.md"), b"# read me\n", 0o644);
    put(&src.join("bin/run.sh"), b"#!/bin/sh\necho run\n", 0o755);
    put(&src.join("notes/deep/one.txt"), b"one\n", 0o600);
    put(&src.join(".context/plan.md"), b"the plan\n", 0o644);
    std::fs::create_dir_all(src.join("empty")).expect("an empty folder");
    std::fs::set_permissions(src.join("empty"), std::fs::Permissions::from_mode(0o750)).expect("mode");
    std::os::unix::fs::symlink("notes/deep/one.txt", src.join("to-one")).expect("a link");
    std::os::unix::fs::symlink("../README.md", src.join("bin/readme")).expect("a link");
    src
}

// ----------------------------------------------------------------- tests

/// 7.5: a folder with files, folders, an empty folder and links goes
/// through the writer and the reader and comes out the same: the bytes,
/// the modes (`mode & 0o777`), the links as links with their target text.
/// The count says the entries and the bytes of the pack file.
#[test]
fn e805_round_trip() {
    let (_dir, top) = temp();
    let src = source_tree(&top);
    // Links travel only in shared.pack (CONTRACTS-8.md 7.5).
    let pack = top.join("shared.pack");
    let entries = [PackEntry {
        path: "tree".into(),
        from: src.clone(),
    }];
    let written = write_pack(PackKind::Shared, &entries, &pack).expect("the writer");
    assert_eq!(
        written.bytes,
        std::fs::metadata(&pack).expect("the pack").len(),
        "the bytes of the pack file"
    );
    let raw = decode(&std::fs::read(&pack).expect("read the pack"));
    assert_eq!(written.entries, raw.len() as u64, "every entry but the end is counted");
    // A folder comes before what it holds.
    for (k, entry) in raw.iter().enumerate() {
        let path = String::from_utf8(entry.path.clone()).expect("UTF-8");
        if let Some((parent, _)) = path.rsplit_once('/') {
            let before = raw[..k].iter().any(|e| e.kind == 2 && e.path == parent.as_bytes());
            assert!(before, "the folder {parent} comes before {path}");
        }
    }
    let into = top.join("unpacked");
    let read = read_pack(PackKind::Shared, &pack, &into, &[]).expect("the reader");
    assert_eq!(read.entries, written.entries);
    let mut want = picture(&src);
    want = want.into_iter().map(|(path, what)| (format!("tree/{path}"), what)).collect();
    want.insert(
        "tree".into(),
        format!("folder {:o}", std::fs::metadata(&src).expect("meta").permissions().mode() & 0o777),
    );
    assert_eq!(picture(&into), want, "the same files, modes and links");
    assert!(
        std::fs::symlink_metadata(into.join("tree/to-one"))
            .expect("meta")
            .file_type()
            .is_symlink(),
        "a link comes back as a link"
    );
}

/// 7.5: the writer follows no link. A link that stays inside the pack goes
/// in as a link with its target text, and nothing below it is read. A link
/// out of the pack stops the writer (a pack the writer makes is one the
/// reader takes: lead, 18 Nov, after E806b), and the bytes of the secret
/// it points at are nowhere. A FIFO is left out.
#[test]
fn e805_links_not_followed() {
    let (_dir, top) = temp();
    put(&top.join("secret/key.txt"), b"SECRET-BYTES-805\n", 0o600);
    let src = top.join("src");
    put(&src.join("a.txt"), b"a\n", 0o644);
    put(&src.join("inner/b.txt"), b"b\n", 0o644);
    std::os::unix::fs::symlink("inner", src.join("away")).expect("a link to a folder inside");
    std::os::unix::fs::symlink("a.txt", src.join("key")).expect("a link to a file inside");
    let fifo = src.join("pipe");
    let made = std::process::Command::new("/usr/bin/mkfifo")
        .arg(&fifo)
        .status()
        .expect("mkfifo runs");
    assert!(made.success(), "a FIFO");
    let pack = top.join("shared.pack");
    write_pack(
        PackKind::Shared,
        &[PackEntry {
            path: "data".into(),
            from: src,
        }],
        &pack,
    )
    .expect("the writer");
    let raw = decode(&std::fs::read(&pack).expect("read the pack"));
    let away = raw.iter().find(|e| e.path == b"data/away").expect("the link to a folder");
    assert_eq!((away.kind, away.data.as_slice()), (3, b"inner".as_slice()));
    let key = raw.iter().find(|e| e.path == b"data/key").expect("the link to a file");
    assert_eq!(
        (key.kind, key.data.as_slice()),
        (3, b"a.txt".as_slice()),
        "a link to a file is a link"
    );
    assert!(raw.iter().all(|e| !e.path.starts_with(b"data/away/")), "nothing below a link");
    assert!(raw.iter().all(|e| e.path != b"data/pipe"), "a FIFO is left out");

    let out = top.join("out");
    put(&out.join("a.txt"), b"a\n", 0o644);
    std::os::unix::fs::symlink(top.join("secret"), out.join("away")).expect("a link to a folder outside");
    let past = top.join("out.pack");
    let error = write_pack(
        PackKind::Shared,
        &[PackEntry {
            path: "data".into(),
            from: out,
        }],
        &past,
    )
    .expect_err("a link out of the pack");
    assert!(matches!(error, PackError::CannotTravel(_)), "{error:?}");
    let bytes = std::fs::read(&past).unwrap_or_default();
    assert!(
        !bytes.windows(16).any(|window| window == b"SECRET-BYTES-805"),
        "the writer read through a link"
    );
}

/// 7.5: a path whose parent is a link (not a folder entry that this pack
/// made before it) refuses the whole pack: no entry writes through a link.
#[test]
fn e805_parent_link_refused() {
    let read = read_entries(
        PackKind::Worktree,
        &[folder("b", 0o755), link("a", "b"), file("a/x", 0o644, b"through the link\n")],
        &[],
    );
    assert_damaged(&read, "a file under a link");
    // The parent may also be missing, or a file.
    for (entries, what) in [
        (vec![file("a/x", 0o644, b"x")], "a file with no folder entry before it"),
        (vec![file("a", 0o644, b"x"), file("a/x", 0o644, b"x")], "a file under a file"),
        (vec![file("a/x", 0o644, b"x"), folder("a", 0o755)], "a folder entry after its file"),
    ] {
        assert_damaged(&read_entries(PackKind::Worktree, &entries, &[]), what);
    }
}

/// 7.5, the path rule of CONTRACTS-6.md 3.1: empty, absolute, an empty, `.`
/// or `..` part, a NUL or a control character, not UTF-8. Each refuses the
/// whole pack, and nothing is written outside.
#[test]
fn e805_dotdot_refused() {
    let cases: Vec<(Vec<u8>, &str)> = vec![
        (b"../outside/x".to_vec(), "a .. part"),
        (b"a/../../outside/x".to_vec(), "a .. part inside"),
        (b"./x".to_vec(), "a . part"),
        (b"a//x".to_vec(), "an empty part"),
        (b"a/".to_vec(), "an empty last part"),
        (b"".to_vec(), "an empty path"),
        (b"/tmp/x".to_vec(), "an absolute path"),
        (b"x\0y".to_vec(), "a NUL"),
        (b"x\ny".to_vec(), "a line end"),
        (b"x\x1by".to_vec(), "a control character"),
        (vec![b'x', 0xff, 0xfe], "not UTF-8"),
    ];
    for (path, what) in cases {
        // A path below `a` gets its folder entry first, so only the rule
        // of the path refuses it.
        let mut entries = Vec::new();
        if path.starts_with(b"a/") {
            entries.push(folder("a", 0o755));
        }
        entries.push(Raw {
            kind: 1,
            path,
            mode: 0o644,
            data: b"x".to_vec(),
        });
        assert_damaged(&read_entries(PackKind::Worktree, &entries, &[]), what);
    }
}

/// 7.5: a `.git` part, with no regard to case, refuses the pack (a pack
/// must never write a git folder: hooks run code). `.gitignore` is a name
/// like any other.
#[test]
fn e805_git_part_refused() {
    for (entries, what) in [
        (vec![folder(".git", 0o755), file(".git/config", 0o644, b"x")], ".git"),
        (vec![folder("a", 0o755), folder("a/.GIT", 0o755)], ".GIT below"),
        (vec![file(".Git", 0o644, b"x")], ".Git as a file"),
        (vec![link(".git", "elsewhere")], ".git as a link"),
    ] {
        assert_damaged(&read_entries(PackKind::Worktree, &entries, &[]), what);
    }
    let read = read_entries(PackKind::Worktree, &[file(".gitignore", 0o644, b"*.log\n")], &[]);
    read.result.as_ref().expect(".gitignore is a file like another");
    assert_eq!(std::fs::read(read.into.join(".gitignore")).expect("read"), b"*.log\n");
}

/// 7.5: a path seen twice refuses the pack, for any two kinds.
#[test]
fn e805_twice_refused() {
    for (entries, what) in [
        (vec![file("a", 0o644, b"1"), file("a", 0o644, b"2")], "a file twice"),
        (vec![folder("a", 0o755), folder("a", 0o755)], "a folder twice"),
        (vec![folder("a", 0o755), file("a", 0o644, b"1")], "a folder then a file"),
        (vec![file("a", 0o644, b"1"), link("a", "b")], "a file then a link"),
    ] {
        assert_damaged(&read_entries(PackKind::Worktree, &entries, &[]), what);
    }
}

/// 7.5: data shorter than its size, no end, anything after the end,
/// another first line, a kind it does not know: each refuses the pack.
#[test]
fn e805_truncated_refused() {
    let whole = pack_bytes(&[file("a.txt", 0o644, b"0123456789")]);
    // Cut inside the data of the file: the end byte and two data bytes gone.
    let short = whole[..whole.len() - 3].to_vec();
    assert_damaged(&read_raw(PackKind::Worktree, &short, &[]), "data shorter than its size");
    let no_end = whole[..whole.len() - 1].to_vec();
    assert_damaged(&read_raw(PackKind::Worktree, &no_end, &[]), "no end");
    let mut after = whole.clone();
    after.push(0);
    assert_damaged(&read_raw(PackKind::Worktree, &after, &[]), "a byte after the end");
    let mut header = whole.clone();
    header[6] = b'2';
    assert_damaged(&read_raw(PackKind::Worktree, &header, &[]), "another first line");
    let unknown = pack_bytes(&[Raw {
        kind: 4,
        path: b"a".to_vec(),
        mode: 0o644,
        data: Vec::new(),
    }]);
    assert_damaged(&read_raw(PackKind::Worktree, &unknown, &[]), "a kind it does not know");
    assert_damaged(&read_raw(PackKind::Worktree, b"", &[]), "an empty file");
}

/// 12, `MOVE_PACK_ENTRIES_MAX`: the writer writes a pack of exactly that many
/// entries and the reader reads it; one entry more is `TooLarge` for the
/// writer (and its file is removed) and refuses the pack for the reader.
#[test]
fn e805_entries_at_limit() {
    let (_dir, top) = temp();
    let src = top.join("many");
    std::fs::create_dir_all(&src).expect("folder");
    // The folder entry and its files: MOVE_PACK_ENTRIES_MAX entries.
    for k in 0..MOVE_PACK_ENTRIES_MAX - 1 {
        std::fs::write(src.join(format!("f{k:06}")), b"").expect("a file");
    }
    let pack = top.join("at.pack");
    let entries = [PackEntry {
        path: "many".into(),
        from: src.clone(),
    }];
    let written = write_pack(PackKind::Shared, &entries, &pack).expect("a pack at the limit");
    assert_eq!(written.entries, MOVE_PACK_ENTRIES_MAX as u64);
    let read = read_pack(PackKind::Shared, &pack, &top.join("at"), &[]).expect("the reader at the limit");
    assert_eq!(read.entries, MOVE_PACK_ENTRIES_MAX as u64);
    std::fs::remove_dir_all(top.join("at")).expect("clean");

    std::fs::write(src.join("one-more"), b"").expect("a file");
    let past = top.join("past.pack");
    match write_pack(PackKind::Shared, &entries, &past) {
        Err(error @ PackError::TooLarge(_)) => assert_eq!(EngineError::from(error).code, ErrorCode::LimitExceeded),
        other => panic!("one entry past the limit: {other:?}"),
    }
    assert!(!past.exists(), "the file of a refused writer is removed");

    let mut raw = vec![folder("m", 0o755)];
    raw.extend((0..MOVE_PACK_ENTRIES_MAX).map(|k| file(&format!("m/f{k:06}"), 0o644, b"")));
    assert_damaged(
        &read_entries(PackKind::Shared, &raw, &[]),
        "one entry past the limit for the reader",
    );
}

/// 12, `MOVE_PACK_PATH_MAX_BYTES`: a path of exactly that many bytes is not
/// refused by the limit (the disk of this host may still refuse the name:
/// then it is an error of the disk, never `Damaged`); one byte more refuses
/// the pack, and so does a link target one byte past it. The writer takes a
/// path at the limit and refuses one past it.
#[test]
fn e805_path_at_limit() {
    let at = "p".repeat(MOVE_PACK_PATH_MAX_BYTES);
    let past = "p".repeat(MOVE_PACK_PATH_MAX_BYTES + 1);
    let read = read_entries(PackKind::Worktree, &[file(&at, 0o644, b"x")], &[]);
    match &read.result {
        Ok(_) | Err(PackError::Io { .. }) => {}
        other => panic!("a path at the limit is not refused by the limit: {other:?}"),
    }
    assert_damaged(
        &read_entries(PackKind::Worktree, &[file(&past, 0o644, b"x")], &[]),
        "a path past the limit",
    );
    let target_past = format!("a/{}", "t".repeat(MOVE_PACK_PATH_MAX_BYTES - 1));
    assert_damaged(
        &read_entries(PackKind::Shared, &[link("l", &target_past)], &[]),
        "a link target past the limit",
    );

    let (_dir, top) = temp();
    put(&top.join("small.txt"), b"x", 0o644);
    let entry = |path: &str| {
        [PackEntry {
            path: path.to_string(),
            from: top.join("small.txt"),
        }]
    };
    let written = write_pack(PackKind::Worktree, &entry(&at), &top.join("at.pack")).expect("a path at the limit");
    assert_eq!(written.entries, 1);
    let raw = decode(&std::fs::read(top.join("at.pack")).expect("read"));
    assert_eq!(raw[0].path.len(), MOVE_PACK_PATH_MAX_BYTES);
    match write_pack(PackKind::Worktree, &entry(&past), &top.join("past.pack")) {
        Err(PackError::TooLarge(_)) => {}
        other => panic!("a path past the limit: {other:?}"),
    }
}

/// 7.5: `chats.pack` holds no link. The reader refuses a pack of the kind
/// `Chats` with one link in it; the writer leaves a link out (with a log
/// line) and writes the rest.
#[test]
fn e805_link_in_chats_refused() {
    let entries = [
        folder("journal", 0o700),
        folder("journal/c", 0o700),
        file("journal/c/000001.seg", 0o600, b"records"),
        link("journal/c/000002.seg", "000001.seg"),
    ];
    assert_damaged(&read_entries(PackKind::Chats, &entries, &[]), "a link in chats.pack");
    // worktree.pack holds no link either (CONTRACTS-8.md 7.5).
    assert_damaged(&read_entries(PackKind::Worktree, &entries, &[]), "a link in worktree.pack");
    // The same pack is fine as a shared pack: the link stays inside.
    read_entries(PackKind::Shared, &entries, &[])
        .result
        .expect("a link inside a shared pack");

    let (_dir, top) = temp();
    let src = top.join("chat");
    put(&src.join("000001.seg"), b"records", 0o600);
    std::os::unix::fs::symlink("000001.seg", src.join("000002.seg")).expect("a link");
    let pack = top.join("chats.pack");
    write_pack(
        PackKind::Chats,
        &[PackEntry {
            path: "journal/c".into(),
            from: src,
        }],
        &pack,
    )
    .expect("the writer");
    let raw = decode(&std::fs::read(&pack).expect("read"));
    assert!(raw.iter().all(|entry| entry.kind != 3), "no link in chats.pack: {raw:?}");
    assert!(raw.iter().any(|entry| entry.path == b"journal/c/000001.seg"), "the rest is written");
}

/// 7.5: in `shared.pack` (the one pack that holds links), a link whose target is
/// absolute, or that leaves the root of the pack once joined to the folder
/// of the link, refuses the pack; a link that stays inside is made as a
/// link.
#[test]
fn e805_escaping_link_refused() {
    for kind in [PackKind::Shared] {
        for (entries, what) in [
            (vec![link("l", "/etc/passwd")], "an absolute target"),
            (vec![link("l", "../outside/keep.txt")], "a target above the root"),
            (
                vec![folder("d", 0o755), link("d/l", "../../outside")],
                "a target above the root from below",
            ),
            (
                vec![folder("d", 0o755), link("d/l", "x/../../..")],
                "a target that climbs out at its end",
            ),
        ] {
            assert_damaged(&read_entries(kind, &entries, &[]), &format!("{kind:?}: {what}"));
        }
        let read = read_entries(
            kind,
            &[folder("d", 0o755), file("ok.txt", 0o644, b"ok"), link("d/l", "../ok.txt")],
            &[],
        );
        read.result.as_ref().expect("a link that stays inside");
        let made = read.into.join("d/l");
        assert!(
            std::fs::symlink_metadata(&made).expect("meta").file_type().is_symlink(),
            "made as a link"
        );
        assert_eq!(std::fs::read_link(&made).expect("target"), Path::new("../ok.txt"));
    }
}

/// 7.5: in `worktree.pack`, a link at `.context`, or at a path that the copy
/// list matches, refuses the pack (both are written into the worktree by
/// the engine later). The same links are fine in `shared.pack`, which has
/// no such rule.
#[test]
fn e805_link_at_context_refused() {
    let copy_list = [".env*", "config/*.json"];
    for (entries, what) in [
        (vec![folder("x", 0o755), link(".context", "x")], ".context as a link"),
        (
            vec![file("real.env", 0o644, b"A=1"), link(".env", "real.env")],
            ".env of the copy list",
        ),
        (
            vec![
                folder("config", 0o755),
                file("config/a.txt", 0o644, b"{}"),
                link("config/app.json", "a.txt"),
            ],
            "config/app.json of the copy list",
        ),
    ] {
        assert_damaged(&read_entries(PackKind::Worktree, &entries, &copy_list), what);
        read_entries(PackKind::Shared, &entries, &copy_list)
            .result
            .unwrap_or_else(|error| panic!("{what} in shared.pack: {error:?}"));
    }
}

/// 7.5: a name that the disk takes as one already made (here two Unicode
/// forms of one name, which APFS does not tell apart) is
/// `FAILED_PRECONDITION` with the text of 7.5 and the path; the pack is
/// refused.
#[test]
fn e805_name_collision_text() {
    let composed = "caf\u{e9}.txt";
    let decomposed = "cafe\u{301}.txt";
    let read = read_entries(
        PackKind::Worktree,
        &[file(composed, 0o644, b"one"), file(decomposed, 0o644, b"two")],
        &[],
    );
    match read.result {
        Err(PackError::SameName(path)) => {
            assert_eq!(path, decomposed, "the path as in the pack");
            assert_client_text(
                PackError::SameName(path.clone()),
                ErrorCode::FailedPrecondition,
                &format!("two files of the package have the same name on this disk: {decomposed}"),
            );
        }
        other => panic!("two names of one file: {other:?}"),
    }
    // A damaged pack reads as one fixed text for a client.
    assert_client_text(
        PackError::Damaged("why, for the log".into()),
        ErrorCode::FailedPrecondition,
        "the package is damaged",
    );
}

/// 7.5: each file is made with `mode & 0o777` (never a set-user-ID bit), and
/// each folder gets its mode once its entries are in (a folder of mode 0500
/// still gets its files).
#[test]
fn e805_modes_kept() {
    let read = read_entries(
        PackKind::Worktree,
        &[
            file("private.txt", 0o600, b"p"),
            file("run.sh", 0o755, b"#!/bin/sh\n"),
            file("setuid", 0o4755, b"s"),
            folder("locked", 0o500),
            file("locked/in.txt", 0o644, b"in"),
            folder("group", 0o750),
        ],
        &[],
    );
    read.result.as_ref().expect("the reader");
    let mode = |path: &str| std::fs::symlink_metadata(read.into.join(path)).expect("meta").permissions().mode() & 0o7777;
    assert_eq!(mode("private.txt"), 0o600);
    assert_eq!(mode("run.sh"), 0o755);
    assert_eq!(mode("setuid"), 0o755, "no set-user-ID bit");
    assert_eq!(mode("locked"), 0o500);
    assert_eq!(mode("group"), 0o750);
    assert_eq!(std::fs::read(read.into.join("locked/in.txt")).expect("read"), b"in");
    // Let the temp folder go.
    std::fs::set_permissions(read.into.join("locked"), std::fs::Permissions::from_mode(0o700)).expect("mode");
}

/// 7.5: the reader makes the folder it reads into; one that is there
/// already is not written into.
#[test]
fn e805_into_must_be_new() {
    let (_dir, top) = temp();
    let pack = top.join("the.pack");
    std::fs::write(&pack, pack_bytes(&[file("a.txt", 0o644, b"a")])).expect("write");
    let into = top.join("there");
    put(&into.join("old.txt"), b"old", 0o644);
    assert!(read_pack(PackKind::Worktree, &pack, &into, &[]).is_err(), "a folder that exists");
    assert!(!into.join("a.txt").exists(), "nothing written into it");
    assert_eq!(std::fs::read(into.join("old.txt")).expect("read"), b"old");
}
