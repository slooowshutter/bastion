//! Acceptance tests of card E808a: the target of a move, `move_in_begin`
//! (CONTRACTS-8.md 7.7, 8.2): a known move, the names of a manifest, the
//! lacks, the project and its organization. The target alone is tested: a
//! manifest is made by hand, as a source could make any manifest (section
//! 11), and the bytes of a file of the package are put on the disk of the
//! target as `move_write` would (`received` is the length on the disk,
//! 7.6). The cancel of a stale move (7.7 step 4) is `move_cancel_in` of card
//! E808b, a later card: its test is `e808b_new_move_replaces_stale_open`.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::sync::{Arc, Mutex};

use bastion_core::limits::{MOVE_DISK_SPARE_BYTES, MOVE_MANIFEST_MAX_BYTES};
use bastion_core::{EngineError, Paths};
use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{ErrorCode, MoveLackKind, MoveState, WorkspaceState};
use bastion_store::{MoveRowState, MoveSide, Store};
use bastion_term::registry::{Caller, Registry, RegistryOptions, Upper};
use bastion_work::engine::{Engine, EngineOptions};
use bastion_work::move_in::{check_manifest, normalized_origin};
use common::engine_world::EngineWorld;
use common::move_world::{PERSONAL, assert_error, begin, begin_body, move_folder, move_rows, ok, refused};
use common::{git, repo, write};
use prost::Message;
use serde_json::json;
use sha2::{Digest, Sha256};

const REFUSED_NAME: &str = "the manifest holds a value that this host refuses: ";
const OTHER_MANIFEST: &str = "this move is open here with another manifest";
const VERSION_TEXT: &str = "This package comes from another version of Bastion. Update both hosts.";

/// The two files of the hand-made package.
const BUNDLE: &[u8] = b"the bytes of a bundle, which the target only keeps\n";
const ROWS: &[u8] = b"{\"version\":1}";

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// The head of a manifest of a source (7.1): a workspace `lisbon` on the
/// branch `pw-moved` of the project `beta` with no origin, of the
/// organization Personal, with no chat.
fn head() -> pb::MoveManifest {
    pb::MoveManifest {
        version: 1,
        move_id: String::new(),
        source_host_id: new_id(),
        workspace_id: new_id(),
        name: "lisbon".to_string(),
        branch: "pw-moved".to_string(),
        start_ref: "main".to_string(),
        project_name: "beta".to_string(),
        origin_url: String::new(),
        base_branch: "main".to_string(),
        organization_id: PERSONAL.to_string(),
        organization_name: "Personal".to_string(),
        checkpoint_n: 0,
        checkpoint_commit: String::new(),
        head_commit: String::new(),
        needs: Vec::new(),
        files: Vec::new(),
        bytes: 4096,
        checkpoint_max: 0,
        chat_ids: Vec::new(),
    }
}

/// The whole manifest of `head`: a move ID, the checkpoint, and two files.
fn full(head: &pb::MoveManifest) -> pb::MoveManifest {
    let files: Vec<pb::MoveFile> = [("repo.bundle", BUNDLE), ("rows.json", ROWS)]
        .iter()
        .map(|(name, bytes)| pb::MoveFile {
            name: name.to_string(),
            bytes: bytes.len() as u64,
            sha256: hex(&Sha256::digest(bytes)),
        })
        .collect();
    pb::MoveManifest {
        move_id: new_id(),
        checkpoint_n: 1,
        checkpoint_max: 1,
        checkpoint_commit: "a".repeat(40),
        head_commit: "b".repeat(40),
        bytes: files.iter().map(|file| file.bytes).sum(),
        files,
        ..head.clone()
    }
}

/// A change of a manifest, for the tables of cases.
type Change = dyn Fn(&mut pb::MoveManifest);

fn kinds(status: &pb::MoveInStatus) -> Vec<MoveLackKind> {
    status.lacks.iter().map(|lack| lack.kind()).collect()
}

/// A target whose `claude` is the fake agent of the tests (the lack
/// `AGENT` looks for the program of an agent, CONTRACTS-5.md 3.4).
async fn target() -> EngineWorld {
    let w = EngineWorld::new("exit 1").await;
    let claude = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/common/e45_agent.py");
    write(
        &Paths::new(w.top.join("root")).settings_file(),
        &json!({ "claude_path": claude }).to_string(),
    );
    w
}

/// Nothing of a move is stored on `w`: no row, no folder of a move, no
/// intent.
fn nothing_stored(w: &EngineWorld) {
    assert!(move_rows(w).is_empty(), "{:?}", move_rows(w));
    let moves = Paths::new(w.top.join("root")).moves();
    let entries = std::fs::read_dir(&moves).map(|entries| entries.count()).unwrap_or(0);
    assert_eq!(entries, 0, "no folder in {}", moves.display());
    let intents = w.store.lock().expect("lock").open_intents().expect("read");
    assert!(intents.is_empty(), "{intents:?}");
}

// ------------------------------------------------------- 7.7 step 2

/// 7.7 step 2: every name of a manifest is checked before anything is
/// stored or looked up; the first field that fails is named. Through
/// `check_manifest`, and through `move_in_begin`, which stores nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_bad_names_refused() {
    let good = full(&head());
    check_manifest(&good, PERSONAL, false).expect("a good manifest passes");
    check_manifest(&head(), PERSONAL, true).expect("a good head passes");
    check_manifest(&head(), "", true).expect("an empty organization passes");

    let mut cases: Vec<(&str, pb::MoveManifest)> = Vec::new();
    let mut case = |field: &'static str, change: &Change| {
        let mut bad = good.clone();
        change(&mut bad);
        cases.push((field, bad));
    };
    case("move_id", &|m| m.move_id = "not-an-id".into());
    case("workspace_id", &|m| m.workspace_id = "../w".into());
    case("source_host_id", &|m| m.source_host_id = String::new());
    case("chat_ids", &|m| m.chat_ids = vec!["chat".into()]);
    case("files", &|m| m.files[0].name = "lost.json".into());
    case("files", &|m| m.files[0].name = "../repo.bundle".into());
    case("files", &|m| m.files[1].name = "repo.bundle".into());
    case("files", &|m| m.files[0].sha256 = m.files[0].sha256.to_uppercase());
    case("files", &|m| m.files[0].sha256 = "ab".into());
    case("checkpoint_commit", &|m| m.checkpoint_commit = "xyz".into());
    case("checkpoint_commit", &|m| m.checkpoint_commit = "A".repeat(40));
    case("head_commit", &|m| m.head_commit = "b".repeat(39));
    case("checkpoint_n", &|m| m.checkpoint_n = 0);
    case("checkpoint_n", &|m| m.checkpoint_n = 2);
    case("branch", &|m| m.branch = "--upload-pack=x".into());
    case("branch", &|m| m.branch = "a..b".into());
    case("branch", &|m| m.branch = "a b".into());
    case("branch", &|m| m.branch = String::new());
    case("base_branch", &|m| m.base_branch = "main~1".into());
    case("project_name", &|m| m.project_name = "a/b".into());
    case("project_name", &|m| m.project_name = String::new());
    case("name", &|m| m.name = "Lisbon".into());
    case("name", &|m| m.name = "../lisbon".into());
    case("origin_url", &|m| m.origin_url = "-oProxyCommand=x".into());
    case("origin_url", &|m| m.origin_url = "file:///etc/x".into());
    case("origin_url", &|m| m.origin_url = "https://a b/c".into());
    case("origin_url", &|m| {
        m.origin_url = format!("https://github.com/{}", "a".repeat(2_048))
    });
    for (agent_id, account) in [("../claude", "a"), ("claude", ".."), ("claude", "b/c"), ("claude", "provider:")] {
        let mut bad = good.clone();
        bad.needs = vec![pb::MoveNeed {
            agent_id: agent_id.into(),
            account: account.into(),
        }];
        cases.push(("needs", bad));
    }
    let w = target().await;
    for (field, bad) in &cases {
        let error = check_manifest(bad, PERSONAL, false).expect_err(field);
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::InvalidArgument, format!("{REFUSED_NAME}{field}").as_str()),
            "{bad:?}"
        );
        let error = refused(field, begin(&w, bad, PERSONAL, "", false).await);
        assert_error(&error, ErrorCode::InvalidArgument, &format!("{REFUSED_NAME}{field}"));
    }
    // The organization of the call.
    let error = check_manifest(&good, "not-an-id", false).expect_err("organization_id");
    assert_eq!(error.message, format!("{REFUSED_NAME}organization_id"));
    // A head has none of the fields of a whole manifest.
    let heads: [(&str, &Change); 3] = [
        ("move_id", &|m| m.move_id = new_id()),
        ("checkpoint_n", &|m| m.checkpoint_n = 1),
        ("files", &|m| m.files = full(&head()).files),
    ];
    for (field, change) in heads {
        let mut bad = head();
        change(&mut bad);
        let error = check_manifest(&bad, PERSONAL, true).expect_err(field);
        assert_eq!(error.message, format!("{REFUSED_NAME}{field}"));
        let error = refused(field, begin(&w, &bad, PERSONAL, "", true).await);
        assert_error(&error, ErrorCode::InvalidArgument, &format!("{REFUSED_NAME}{field}"));
    }
    // A branch that only `git check-ref-format --branch` refuses.
    let mut bad = good.clone();
    bad.branch = "topic.lock".into();
    let error = refused("branch", begin(&w, &bad, PERSONAL, "", false).await);
    assert_error(&error, ErrorCode::InvalidArgument, &format!("{REFUSED_NAME}branch"));
    nothing_stored(&w);
    w.registry.shutdown().await;
}

// ------------------------------------------------------- 7.7 step 3

/// 7.7 step 3 and its table: each lack alone, with its kind and its text.
/// With a lack, or with `check_only`, nothing is stored.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_each_lack() {
    let w = target().await;
    let alpha = w.project("alpha", "").await;
    let here = w.workspace(&alpha.project_id).await;
    std::fs::create_dir_all(w.main("epsilon")).expect("a folder in the projects folder");

    let clean = ok("move_in_begin", begin(&w, &head(), PERSONAL, "", true).await);
    assert!(clean.lacks.is_empty(), "{:?}", clean.lacks);
    assert_eq!((clean.move_id.as_str(), clean.state()), ("", MoveState::Unspecified));
    assert!(!clean.will_clone && !clean.replaces_old_copy, "{clean:?}");
    assert!(clean.free_bytes > 0);

    let github_login = "The organization Personal has no GitHub login on ";
    let cases: Vec<(MoveLackKind, &Change, &str, &str)> = vec![
        (MoveLackKind::Version, &|m| m.version = 2, VERSION_TEXT, ""),
        (MoveLackKind::Organization, &|_| {}, "Choose an organization of ", "."),
        (
            MoveLackKind::Project,
            &|m| m.origin_url = "https://gitlab.com/owner/delta".into(),
            "Clone https://gitlab.com/owner/delta on ",
            " first.",
        ),
        (
            MoveLackKind::Project,
            &|m| m.project_name = "epsilon".into(),
            "A folder epsilon is in the projects folder of ",
            ": choose its project, or move it away.",
        ),
        (
            MoveLackKind::GithubLogin,
            &|m| m.origin_url = "https://github.com/owner/gamma".into(),
            github_login,
            ", so the project cannot be cloned.",
        ),
        (
            MoveLackKind::Agent,
            &|m| {
                m.needs = vec![pb::MoveNeed {
                    agent_id: "nosuch".into(),
                    account: "a".into(),
                }]
            },
            "nosuch is not installed on ",
            ".",
        ),
        (
            MoveLackKind::Account,
            &|m| {
                m.needs = vec![pb::MoveNeed {
                    agent_id: "claude".into(),
                    account: "zz".into(),
                }]
            },
            "The account zz of ",
            " first.",
        ),
        (MoveLackKind::Disk, &|m| m.bytes = 1 << 60, "", " GB free for this move."),
    ];
    for (kind, change, starts, ends) in cases {
        let mut manifest = head();
        change(&mut manifest);
        let organization = if kind == MoveLackKind::Organization {
            new_id()
        } else {
            PERSONAL.to_string()
        };
        let status = ok("move_in_begin", begin(&w, &manifest, &organization, "", true).await);
        assert_eq!(kinds(&status), vec![kind], "{:?}", status.lacks);
        let text = &status.lacks[0].text;
        assert!(text.starts_with(starts) && text.ends_with(ends), "{kind:?}: {text}");
        if kind == MoveLackKind::GithubLogin {
            assert!(status.will_clone, "a GitHub origin with no project here is a clone");
        }
    }
    // A workspace with this ID is here, and it is not MOVED.
    let mut manifest = head();
    manifest.workspace_id = here.workspace_id.clone();
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", true).await);
    assert_eq!(kinds(&status), vec![MoveLackKind::Workspace], "{:?}", status.lacks);
    let text = &status.lacks[0].text;
    assert!(text.starts_with("This workspace is on ") && text.ends_with(" already."), "{text}");
    // All of them at once: each is one entry.
    let mut manifest = full(&head());
    manifest.version = 2;
    manifest.bytes = 1 << 60;
    manifest.project_name = "epsilon".into();
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", false).await);
    assert_eq!(
        kinds(&status),
        vec![MoveLackKind::Version, MoveLackKind::Project, MoveLackKind::Disk]
    );
    assert!(status.move_id.is_empty(), "a lack opens no move: {status:?}");
    nothing_stored(&w);
    w.registry.shutdown().await;
}

/// 7.7, the lack `TOOLS`: an engine with no `git` or no `gh`.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_no_tools_lack() {
    let dir = tempfile::Builder::new().prefix("pw-e808a").tempdir_in("/tmp").expect("temp dir");
    let top = std::fs::canonicalize(dir.path()).expect("resolve");
    for folder in ["root/state", "home/Code"] {
        std::fs::create_dir_all(top.join(folder)).expect("folder");
    }
    let paths = Paths::new(top.join("root"));
    let store = Arc::new(Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
    let mut options = RegistryOptions::new(paths.clone());
    options.shell = vec!["/bin/sh".into()];
    options.store = Some(store.clone());
    let registry = Registry::load(options).await.expect("the registry");
    let engine = Engine::start(EngineOptions {
        paths: paths.clone(),
        store,
        registry: registry.clone(),
        tools: Err(EngineError::not_found("no git and no gh in this test")),
        home: top.join("home"),
        documents_synced: false,
        desktop_synced: false,
    })
    .await
    .expect("the engine");
    let mac = new_id();
    DeviceStore::open(&paths.devices_file())
        .expect("the devices")
        .issue(&mac, "MacBook")
        .expect("a token device");
    let caller = Caller {
        device_id: mac,
        local: true,
        connection: 1,
        peer_pid: None,
    };
    let command = pb::Command {
        command_id: new_id(),
        body: Some(begin_body(&head(), PERSONAL, "", true)),
    };
    match Upper::execute_from(&engine, command, &caller).await.result {
        Some(Outcome::MoveInStatus(status)) => {
            assert!(kinds(&status).contains(&MoveLackKind::Tools), "{:?}", status.lacks);
            let lack = status.lacks.iter().find(|lack| lack.kind() == MoveLackKind::Tools).expect("TOOLS");
            assert!(
                lack.text.starts_with("git and gh are needed on ") && lack.text.ends_with('.'),
                "{}",
                lack.text
            );
        }
        other => panic!("move_in_begin: {other:?}"),
    }
    registry.shutdown().await;
}

/// 7.7: with `check_only` nothing is stored and the answer has no move ID;
/// a whole manifest with a lack stores nothing either.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_check_only_stores_nothing() {
    let w = target().await;
    let manifest = head();
    for _ in 0..2 {
        let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", true).await);
        assert!(status.lacks.is_empty(), "{:?}", status.lacks);
        assert!(status.move_id.is_empty() && status.files.is_empty(), "{status:?}");
        assert_eq!(status.state(), MoveState::Unspecified);
    }
    let mut lacking = full(&head());
    lacking.bytes = 1 << 60;
    let status = ok("move_in_begin", begin(&w, &lacking, PERSONAL, "", false).await);
    assert_eq!(kinds(&status), vec![MoveLackKind::Disk]);
    assert!(status.move_id.is_empty() && status.files.is_empty(), "{status:?}");
    nothing_stored(&w);
    w.registry.shutdown().await;
}

/// 7.7 step 5: with no lack the move opens: the row (side `in`, the
/// manifest, the organization and the chosen project), the folder (mode
/// 0700), each file with `received` 0.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_begin_opens_the_move() {
    let w = target().await;
    let manifest = full(&head());
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", false).await);
    assert!(status.lacks.is_empty(), "{:?}", status.lacks);
    assert_eq!(status.move_id, manifest.move_id);
    assert_eq!(status.state(), MoveState::Unspecified, "a new move");
    let files: Vec<(&str, u64)> = status.files.iter().map(|file| (file.name.as_str(), file.received)).collect();
    assert_eq!(files, vec![("repo.bundle", 0), ("rows.json", 0)]);
    let folder = move_folder(&w, &manifest.move_id);
    let mode = std::fs::metadata(&folder).expect("the folder of the move").permissions().mode() & 0o777;
    assert_eq!(mode, 0o700);
    let rows = move_rows(&w);
    assert_eq!(rows.len(), 1, "{rows:?}");
    let row = &rows[0];
    assert_eq!((row.side, row.state), (MoveSide::In, MoveRowState::Open));
    assert_eq!(
        (row.workspace_id.as_str(), row.organization_id.as_str(), row.project_id.as_str()),
        (manifest.workspace_id.as_str(), PERSONAL, "")
    );
    assert_eq!(
        pb::MoveManifest::decode(row.manifest.as_slice()).expect("the stored manifest"),
        manifest
    );
    w.registry.shutdown().await;
}

// ------------------------------------------------------- 7.7 step 1

/// 7.7 step 1, W10: a target that knows a `move_id` answers where the move
/// stands, and checks nothing more: `OPEN` with the bytes of each file on
/// its disk, `FINISHING` with the step of `move_in_finish`, `FINISHED`,
/// `CANCELLED`.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_known_move_gives_state() {
    let w = target().await;
    let manifest = full(&head());
    ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", false).await);
    let folder = move_folder(&w, &manifest.move_id);
    std::fs::write(folder.join("repo.bundle"), &BUNDLE[..10]).expect("ten bytes arrived");
    // A lack that came since is not looked at for a known move.
    std::fs::create_dir_all(w.main("beta")).expect("a folder in the projects folder");

    let open = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", false).await);
    assert_eq!(open.state(), MoveState::Open);
    assert!(open.lacks.is_empty(), "{:?}", open.lacks);
    let files: Vec<(&str, u64)> = open.files.iter().map(|file| (file.name.as_str(), file.received)).collect();
    assert_eq!(files, vec![("repo.bundle", 10), ("rows.json", 0)]);

    let intent = {
        let store = w.store.lock().expect("lock");
        let intent = store.open_intent("move_in", &manifest.workspace_id, 2_000).expect("an intent");
        store.set_intent_step(&intent, 3).expect("the step");
        intent
    };
    let finishing = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", false).await);
    assert_eq!((finishing.state(), finishing.step), (MoveState::Finishing, 3), "{finishing:?}");
    assert!(finishing.error.is_none());

    {
        let store = w.store.lock().expect("lock");
        store.close_intent(&intent, 3_000).expect("close");
        store.end_move(&manifest.move_id, MoveRowState::Finished, 3_000).expect("finished");
    }
    let finished = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", false).await);
    assert_eq!(finished.state(), MoveState::Finished);

    // Another project name: the folder `beta` made above is the lack
    // PROJECT for a project of that name (lead, 18 Nov).
    let mut other = full(&head());
    other.project_name = "gamma".into();
    ok("move_in_begin", begin(&w, &other, PERSONAL, "", false).await);
    w.store
        .lock()
        .expect("lock")
        .end_move(&other.move_id, MoveRowState::Cancelled, 3_000)
        .expect("cancelled");
    let cancelled = ok("move_in_begin", begin(&w, &other, PERSONAL, "", false).await);
    assert_eq!(cancelled.state(), MoveState::Cancelled);
    w.registry.shutdown().await;
}

/// 7.7 step 1: a known `move_id` with another manifest is refused, and the
/// stored manifest stays.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_other_manifest_refused() {
    let w = target().await;
    let manifest = full(&head());
    ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", false).await);
    let mut other = manifest.clone();
    other.name = "porto".to_string();
    let error = refused("move_in_begin", begin(&w, &other, PERSONAL, "", false).await);
    assert_error(&error, ErrorCode::InvalidArgument, OTHER_MANIFEST);
    let row = w
        .store
        .lock()
        .expect("lock")
        .move_row(&manifest.move_id)
        .expect("read")
        .expect("the row");
    assert_eq!(pb::MoveManifest::decode(row.manifest.as_slice()).expect("decode"), manifest);
    w.registry.shutdown().await;
}

// ------------------------------------------------------------ limits

/// `MOVE_MANIFEST_MAX_BYTES`: an encoded manifest of exactly the limit is
/// read; one byte more is the lack `VERSION`. (`organization_name` is a
/// text that no rule of 7.7 step 2 checks: it pads the manifest.)
#[tokio::test(flavor = "multi_thread")]
async fn e808a_manifest_at_limit() {
    let w = target().await;
    let mut manifest = head();
    let mut pad = MOVE_MANIFEST_MAX_BYTES - manifest.encoded_len();
    loop {
        manifest.organization_name = "x".repeat(pad);
        let len = manifest.encoded_len();
        match len.cmp(&MOVE_MANIFEST_MAX_BYTES) {
            std::cmp::Ordering::Equal => break,
            std::cmp::Ordering::Less => pad += MOVE_MANIFEST_MAX_BYTES - len,
            std::cmp::Ordering::Greater => pad -= len - MOVE_MANIFEST_MAX_BYTES,
        }
    }
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", true).await);
    assert!(!kinds(&status).contains(&MoveLackKind::Version), "{:?}", status.lacks);
    manifest.organization_name.push('x');
    assert_eq!(manifest.encoded_len(), MOVE_MANIFEST_MAX_BYTES + 1);
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", true).await);
    assert_eq!(kinds(&status), vec![MoveLackKind::Version]);
    assert_eq!(status.lacks[0].text, VERSION_TEXT);
    w.registry.shutdown().await;
}

/// `MOVE_DISK_SPARE_BYTES`, the lack `DISK` at begin: the volume of the
/// root needs 3 × `manifest.bytes` + `MOVE_DISK_SPARE_BYTES`. The free bytes
/// come from the answer itself (`free_bytes`); the two manifests are 64 MiB
/// on each side of the limit (the other processes of this Mac write while
/// the test runs: the exact byte is the card's unit test).
#[tokio::test(flavor = "multi_thread")]
async fn e808a_disk_at_limit() {
    let w = target().await;
    let first = ok("move_in_begin", begin(&w, &head(), PERSONAL, "", true).await);
    let free = first.free_bytes;
    assert!(
        free > MOVE_DISK_SPARE_BYTES + 512 * 1024 * 1024,
        "this volume has {free} bytes free"
    );
    let at_limit = (free - MOVE_DISK_SPARE_BYTES) / 3;
    let margin = 64 * 1024 * 1024;
    let mut manifest = head();
    manifest.bytes = at_limit - margin;
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", true).await);
    assert!(!kinds(&status).contains(&MoveLackKind::Disk), "{:?}", status.lacks);
    manifest.bytes = at_limit + margin;
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, "", true).await);
    assert_eq!(kinds(&status), vec![MoveLackKind::Disk]);
    assert!(
        status.lacks[0].text.ends_with(" GB free for this move."),
        "{}",
        status.lacks[0].text
    );
    w.registry.shutdown().await;
}

// ------------------------------------- the project and its organization

/// 7.7, "The normalized origin", with a table.
#[test]
fn e808a_origin_normalized() {
    let table = [
        ("https://github.com/Owner/Repo.git", "github.com/owner/repo"),
        ("https://github.com/owner/repo/", "github.com/owner/repo"),
        ("https://github.com/owner/repo.git/", "github.com/owner/repo"),
        ("https://github.com/o/r.git.git", "github.com/o/r.git"),
        ("  https://GitHub.com/owner/repo.git\n", "github.com/owner/repo"),
        ("git@github.com:Owner/Repo.git", "github.com/owner/repo"),
        ("ssh://git@github.com/owner/repo.git", "github.com/owner/repo"),
        ("ssh://git@github.com:22/Owner/Repo", "github.com/owner/repo"),
        ("ssh://example.com:2222/Team/Repo.git", "example.com/Team/Repo"),
        ("https://user@github.com/owner/repo", "github.com/owner/repo"),
        ("http://Example.COM/Team/Repo/", "example.com/Team/Repo"),
        ("git://Example.com/Team/Repo.git", "example.com/Team/Repo"),
        ("me@Host.Example:path/to/Repo.git", "host.example/path/to/Repo"),
        ("", ""),
    ];
    for (origin, want) in table {
        assert_eq!(normalized_origin(origin), want, "{origin:?}");
    }
    // Two origins match when their normalized texts are equal.
    assert_eq!(
        normalized_origin("git@github.com:owner/alpha"),
        normalized_origin("https://github.com/Owner/Alpha.git")
    );
    assert_ne!(
        normalized_origin("https://gitlab.com/Owner/Alpha"),
        normalized_origin("https://gitlab.com/owner/alpha")
    );
}

/// 7.7, 8.2: a project here whose normalized origin is the manifest's is
/// the project, and the workspace takes its organization: the
/// `organization_id` of the call is not read (no lack `ORGANIZATION` for an
/// organization that is not here), no clone. With no such project, it is.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_matched_project_org_wins() {
    let w = target().await;
    let main = w.main("alpha");
    repo(&main);
    git(&main, &["remote", "add", "origin", "https://github.com/Owner/Alpha.git"]);
    let project = w.open(&main).await;
    assert!(!project.origin_url.is_empty(), "{project:?}");

    let mut manifest = head();
    manifest.origin_url = "git@github.com:owner/alpha".into();
    manifest.project_name = "alpha".into();
    let status = ok("move_in_begin", begin(&w, &manifest, &new_id(), "", true).await);
    assert!(status.lacks.is_empty(), "{:?}", status.lacks);
    assert!(!status.will_clone);

    manifest.origin_url = "https://github.com/owner/other".into();
    manifest.project_name = "other".into();
    let status = ok("move_in_begin", begin(&w, &manifest, &new_id(), "", true).await);
    assert!(kinds(&status).contains(&MoveLackKind::Organization), "{:?}", status.lacks);
    assert!(status.will_clone);
    w.registry.shutdown().await;
}

/// 7.7 `BRANCH`: the base branch of the project here, and a branch checked
/// out in another worktree here, are refused; a branch of that name that is
/// not checked out passes (7.8 step 4 moves it only when it loses nothing).
#[tokio::test(flavor = "multi_thread")]
async fn e808a_branch_base_or_checked_out_refused() {
    let w = target().await;
    let alpha = w.project("alpha", "").await;
    let busy = w.workspace(&alpha.project_id).await;
    git(&w.main("alpha"), &["branch", "spare"]);
    let mut manifest = head();
    manifest.project_name = "alpha".into();

    manifest.branch = "main".into();
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, &alpha.project_id, true).await);
    assert_eq!(kinds(&status), vec![MoveLackKind::Branch], "{:?}", status.lacks);
    assert!(
        status.lacks[0]
            .text
            .starts_with("The branch main is the base branch of the project on "),
        "{}",
        status.lacks[0].text
    );

    manifest.branch = busy.branch.clone();
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, &alpha.project_id, true).await);
    assert_eq!(kinds(&status), vec![MoveLackKind::Branch], "{:?}", status.lacks);
    let text = &status.lacks[0].text;
    assert!(
        text.starts_with(&format!("The branch {} is checked out in another folder of ", busy.branch)),
        "{text}"
    );

    manifest.branch = "spare".into();
    let status = ok("move_in_begin", begin(&w, &manifest, PERSONAL, &alpha.project_id, true).await);
    assert!(status.lacks.is_empty(), "{:?}", status.lacks);
    w.registry.shutdown().await;
}

/// 7.7, D7: the workspace is here as `MOVED` (its old copy): no lack
/// `WORKSPACE`, its project is the project (a folder of that name and an
/// organization that is not here do not count), its own branch in its old
/// copy is no lack, and `replaces_old_copy` says that step 6 keeps the old
/// copy.
#[tokio::test(flavor = "multi_thread")]
async fn e808a_moved_workspace_is_replaced() {
    let w = target().await;
    let alpha = w.project("alpha", "").await;
    let old = w.workspace(&alpha.project_id).await;
    w.set_state(&old.workspace_id, WorkspaceState::Moved);
    let mut manifest = head();
    manifest.workspace_id = old.workspace_id.clone();
    manifest.name = old.name.clone();
    manifest.branch = old.branch.clone();
    manifest.project_name = "alpha".into();
    let status = ok("move_in_begin", begin(&w, &manifest, &new_id(), "", true).await);
    assert!(status.lacks.is_empty(), "{:?}", status.lacks);
    assert!(status.replaces_old_copy);
    assert!(!status.will_clone);
    w.registry.shutdown().await;
}
