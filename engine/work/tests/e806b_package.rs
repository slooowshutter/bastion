//! Card E806b. The package of a move on the source (CONTRACTS-8.md 7.3 step
//! 4, 7.4): `bastion_work::move_package`.
//!
//! A real engine with a workspace that holds every kind of work
//! (`archive_world::work`), a checkpoint of the kind `BEFORE_MOVE` made with
//! `checkpoint::take` and its row (what step 3 of `move_out_prepare` does,
//! card E806a), then the package. What it holds is read with real git and
//! with a small reader of the pack format of 7.5 (test support: the format
//! is the contract).

mod common;

use std::collections::{BTreeMap, BTreeSet};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use common::archive_world::{self, BIG, Work};
use common::engine_world::EngineWorld;
use common::{git, git_env};
use bastion_core::limits::MOVE_PACKAGE_MAX_BYTES;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::{CheckpointKind, ErrorCode};
use bastion_store::{ChatRow, CheckpointRow};
use bastion_work::move_package::{LostRecord, MoveRows, PackageRequest, file_sha256, make_package, make_package_within, manifest_head};
use sha2::{Digest, Sha256};

const CHAT_ONE: &str = "66666666-6666-4666-8666-666666666661";
const CHAT_TWO: &str = "66666666-6666-4666-8666-666666666662";

/// An engine, the project `alpha` with a workspace full of work, and a
/// checkpoint of the kind `BEFORE_MOVE` with its row.
struct Source {
    w: EngineWorld,
    work: Work,
    /// The number of the checkpoint.
    n: u32,
    commit: String,
}

impl Source {
    async fn new() -> Source {
        Source::with(|_| {}).await
    }

    /// `new`, with `more` run on the worktree before the checkpoint.
    async fn with(more: impl FnOnce(&Path)) -> Source {
        let w = EngineWorld::new("exit 0").await;
        let work = archive_world::work(&w).await;
        more(&work.folder);
        let tools = common::tools(&w.top, "exit 0");
        let id = work.id().to_string();
        let known = w.store.lock().expect("lock").checkpoint_seq(&id).expect("read");
        let taken = bastion_work::checkpoint::take(&tools, &work.folder, &git_env(), &id, CheckpointKind::BeforeMove, "", known)
            .await
            .expect("the checkpoint of step 3");
        w.store
            .lock()
            .expect("lock")
            .insert_checkpoint(&CheckpointRow {
                workspace_id: id.clone(),
                n: taken.n,
                commit_id: taken.commit_id.clone(),
                head_id: taken.head_id.clone(),
                branch: taken.branch.clone(),
                kind: CheckpointKind::BeforeMove,
                turn_id: String::new(),
                created_ms: 7_000,
                skipped: taken.skipped.clone(),
            })
            .expect("the row of the checkpoint");
        Source {
            w,
            work,
            n: taken.n,
            commit: taken.commit_id,
        }
    }

    fn id(&self) -> String {
        self.work.id().to_string()
    }

    fn request(&self, include_shared: &[&str], full_bundle: bool) -> PackageRequest {
        PackageRequest {
            move_id: new_id(),
            workspace_id: self.id(),
            include_shared: include_shared.iter().map(|entry| entry.to_string()).collect(),
            full_bundle,
            checkpoint_n: self.n,
        }
    }

    async fn package(&self, request: &PackageRequest) -> pb::MoveManifest {
        make_package(&self.w.engine, request).await.expect("the package")
    }

    fn folder(&self, move_id: &str) -> PathBuf {
        self.w.top.join("root/state/moves").join(move_id)
    }

    /// Two chats of the workspace, with their journals: `claude` of the
    /// account `b` with no transcript on this host, and `opencode` of `a`,
    /// a child of the first.
    fn chats(&self) {
        let store = self.w.store.lock().expect("lock");
        for (chat_id, agent, account) in [(CHAT_TWO, "opencode", "a"), (CHAT_ONE, "claude", "b")] {
            store
                .insert_chat(&ChatRow {
                    chat_id: chat_id.to_string(),
                    workspace_id: self.id(),
                    agent: agent.to_string(),
                    account: account.to_string(),
                    title: format!("{agent} chat"),
                    model: "a-model".into(),
                    effort: "high".into(),
                    native_session_id: String::new(),
                    last_seq: 0,
                    cuts: 1,
                    created_ms: 11_000,
                    active_ms: 12_000,
                })
                .expect("a chat row");
            store
                .set_chat_capabilities(chat_id, &["images".to_string(), "effort".to_string()])
                .expect("capabilities");
            let journal = self.w.top.join("root/state/chats").join(chat_id);
            std::fs::create_dir_all(&journal).expect("the journal folder");
            std::fs::set_permissions(&journal, std::fs::Permissions::from_mode(0o700)).expect("mode");
        }
        store.set_parent_chat_id(CHAT_TWO, CHAT_ONE).expect("a parent");
    }
}

/// One entry of a pack, by the format of 7.5.
struct Entry {
    kind: u8,
    mode: u32,
    data: Vec<u8>,
}

/// Every entry of a pack file, by path.
fn read_pack_file(path: &Path) -> BTreeMap<String, Entry> {
    let bytes = std::fs::read(path).expect("read the pack");
    assert!(bytes.starts_with(b"PWPACK1\n"), "the header of 7.5");
    let mut at = 8;
    let mut out = BTreeMap::new();
    loop {
        let kind = bytes[at];
        at += 1;
        if kind == 0 {
            assert_eq!(at, bytes.len(), "nothing after the end");
            return out;
        }
        let length = u16::from_be_bytes([bytes[at], bytes[at + 1]]) as usize;
        at += 2;
        let path = String::from_utf8(bytes[at..at + length].to_vec()).expect("UTF-8");
        at += length;
        let mode = u32::from_be_bytes(bytes[at..at + 4].try_into().expect("4 bytes"));
        at += 4;
        let size = u64::from_be_bytes(bytes[at..at + 8].try_into().expect("8 bytes")) as usize;
        at += 8;
        let data = bytes[at..at + size].to_vec();
        at += size;
        assert!(out.insert(path.clone(), Entry { kind, mode, data }).is_none(), "{path} twice");
    }
}

fn sha256_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|byte| format!("{byte:02x}")).collect()
}

/// The refs of a bundle file, as `git bundle list-heads` prints them.
fn heads(repo: &Path, bundle: &Path) -> BTreeSet<String> {
    git(repo, &["bundle", "list-heads", bundle.to_str().expect("utf-8")])
        .lines()
        .map(|line| line.split_once(' ').expect("<object> <ref>").1.to_string())
        .collect()
}

/// `git bundle verify` of a bundle in `repo`: whether it passes.
fn verifies(repo: &Path, bundle: &Path) -> bool {
    std::process::Command::new("git")
        .args(["bundle", "verify", bundle.to_str().expect("utf-8")])
        .current_dir(repo)
        .envs(git_env())
        .output()
        .expect("git runs")
        .status
        .success()
}

/// 7.4 `repo.bundle`, with an origin that is a path of the host (so no
/// origin for the manifest, and the bundle holds the base branch too): its
/// refs are exactly the branch of the workspace, the base branch and every
/// ref of `refs/bastion/cp/<workspace_id>/`, nothing of `refs/remotes/`. It
/// needs nothing: a new empty repository verifies it, and a fetch of the
/// branch from it gives `head_commit`.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_bundle_revisions_only() {
    let s = Source::new().await;
    let request = s.request(&[], false);
    let manifest = s.package(&request).await;
    let bundle = s.folder(&request.move_id).join("repo.bundle");
    let branch = s.work.workspace.branch.clone();
    let mut want: BTreeSet<String> = git(
        &s.work.main,
        &["for-each-ref", "--format=%(refname)", &format!("refs/bastion/cp/{}/", s.id())],
    )
    .lines()
    .map(str::to_string)
    .collect();
    assert!(
        want.contains(&format!("refs/bastion/cp/{}/{}", s.id(), s.n)),
        "the checkpoint ref: {want:?}"
    );
    want.insert(format!("refs/heads/{branch}"));
    want.insert("refs/heads/main".to_string());
    assert_eq!(heads(&s.work.main, &bundle), want);
    assert_eq!(manifest.origin_url, "", "a path of the host is no origin");

    let fresh = s.w.top.join("fresh-repo");
    std::fs::create_dir_all(&fresh).expect("folder");
    git(&fresh, &["init", "-q", "-b", "other"]);
    assert!(verifies(&fresh, &bundle), "a bundle with the base branch needs no other object");
    git(
        &fresh,
        &[
            "fetch",
            "-q",
            bundle.to_str().expect("utf-8"),
            &format!("refs/heads/{branch}:refs/heads/moved"),
        ],
    );
    assert_eq!(git(&fresh, &["rev-parse", "refs/heads/moved"]).trim(), manifest.head_commit);
    assert_eq!(
        manifest.head_commit,
        git(&s.work.main, &["rev-parse", &format!("refs/heads/{branch}")]).trim()
    );
}

/// 7.4 `repo.bundle` with a GitHub origin: the base branch is not in it,
/// and the objects of `refs/remotes/origin/` are left out (`^<object>`
/// lines), so a clone of origin verifies it and an empty repository does
/// not. The branch of the workspace has no commit of its own here, so its
/// tip is an object of origin and git leaves `refs/heads/<branch>` out of
/// the bundle: the bundle is made exactly as 7.4 says, and the target takes
/// `head_commit` then (lead decision on 7.8 step 4). With `full_bundle` it
/// holds the base branch, the branch and the whole history.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_bundle_thin_with_origin() {
    let s = Source::new().await;
    {
        let store = s.w.store.lock().expect("lock");
        let mut row = store.project(&s.work.project.project_id).expect("read").expect("the project");
        row.origin_url = "https://github.com/test-owner/alpha".into();
        store.update_project(&row).expect("a GitHub origin");
    }
    let thin = s.request(&[], false);
    let manifest = s.package(&thin).await;
    assert_eq!(manifest.origin_url, "https://github.com/test-owner/alpha");
    let bundle = s.folder(&thin.move_id).join("repo.bundle");
    let listed = heads(&s.work.main, &bundle);
    assert!(!listed.contains("refs/heads/main"), "no base branch with an origin: {listed:?}");
    assert!(listed.iter().all(|name| !name.starts_with("refs/remotes/")), "{listed:?}");
    assert!(listed.contains(&format!("refs/bastion/cp/{}/{}", s.id(), s.n)), "{listed:?}");
    let branch = format!("refs/heads/{}", s.work.workspace.branch);
    assert!(
        !listed.contains(&branch),
        "a branch whose tip origin has is left out by git, and the source adds nothing: {listed:?}"
    );
    assert_eq!(
        manifest.head_commit,
        git(&s.work.main, &["rev-parse", "refs/remotes/origin/main"]).trim(),
        "the head is a commit of origin: the target takes head_commit"
    );
    let empty = s.w.top.join("empty-repo");
    std::fs::create_dir_all(&empty).expect("folder");
    git(&empty, &["init", "-q", "-b", "main"]);
    assert!(!verifies(&empty, &bundle), "a thin bundle needs the objects of origin");
    let clone = s.w.top.join("origin-clone");
    git(
        &s.w.top,
        &[
            "clone",
            "-q",
            s.w.origin("alpha").to_str().expect("utf-8"),
            clone.to_str().expect("utf-8"),
        ],
    );
    assert!(verifies(&clone, &bundle), "a clone of origin has what it needs");

    let full = s.request(&[], true);
    s.package(&full).await;
    let bundle = s.folder(&full.move_id).join("repo.bundle");
    let listed = heads(&s.work.main, &bundle);
    assert!(listed.contains("refs/heads/main"), "full_bundle holds the base branch: {listed:?}");
    assert!(listed.contains(&branch), "full_bundle holds the branch: {listed:?}");
    assert!(verifies(&empty, &bundle), "full_bundle needs nothing");
}

/// 7.4, the manifest: each file of the package with its size and SHA-256,
/// in the order of 7.4 (no `shared.pack` without `include_shared`), `bytes`
/// their sum; the checkpoint, the head, the highest checkpoint number, the
/// version and the IDs. The folder has mode 0700; `lost.json` is there and
/// not in the manifest. `file_sha256` gives the same hashes.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_package_hashes() {
    let s = Source::new().await;
    let request = s.request(&[], false);
    let manifest = s.package(&request).await;
    let folder = s.folder(&request.move_id);
    let names: Vec<&str> = manifest.files.iter().map(|file| file.name.as_str()).collect();
    assert_eq!(names, ["repo.bundle", "worktree.pack", "chats.pack", "rows.json"]);
    let mut sum = 0;
    for file in &manifest.files {
        let bytes = std::fs::read(folder.join(&file.name)).expect("a file of the package");
        assert_eq!(file.bytes, bytes.len() as u64, "{}", file.name);
        assert_eq!(file.sha256, sha256_hex(&bytes), "{}", file.name);
        assert_eq!(
            file_sha256(&folder.join(&file.name)).expect("file_sha256"),
            file.sha256,
            "{}",
            file.name
        );
        sum += file.bytes;
    }
    assert_eq!(manifest.bytes, sum);
    assert_eq!(std::fs::metadata(&folder).expect("the folder").permissions().mode() & 0o777, 0o700);
    assert!(folder.join("lost.json").is_file(), "lost.json stays on the source");
    assert_eq!(manifest.version, 1);
    assert_eq!(manifest.move_id, request.move_id);
    assert_eq!(manifest.workspace_id, s.id());
    assert_eq!(manifest.source_host_id, s.w.registry.host_id());
    assert_eq!(manifest.checkpoint_n, s.n);
    assert_eq!(manifest.checkpoint_commit, s.commit);
    assert_eq!(manifest.checkpoint_max, s.n);
    assert_eq!(
        manifest.head_commit,
        git(&s.work.main, &["rev-parse", &format!("refs/heads/{}", s.work.workspace.branch)]).trim()
    );
    assert_eq!(manifest.branch, s.work.workspace.branch);
}

/// 7.4 `worktree.pack`: the files of the copy list, `.context/` whole, and
/// the lost entries of the kinds `TOO_LARGE` and `CHANGED_BYTES` of the
/// whole lost list, never of a page: here more than `LOST_LIST_MAX` ignored
/// files sort before the big file, so the page of a preview does not hold
/// it, and the package does. Ignored files and work that the checkpoint
/// holds do not travel in it.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_whole_lost_list_travels() {
    let s = Source::with(|folder| {
        for k in 0..=bastion_core::limits::LOST_LIST_MAX {
            std::fs::write(folder.join(format!("a{k:04}.log")), b"ignored\n").expect("an ignored file");
        }
    })
    .await;
    let page = archive_world::preview(&s.w, &s.id()).await.expect("the preview of an archive");
    assert!(
        page.lost.iter().all(|entry| entry.path != "big.bin"),
        "the page of a preview does not reach big.bin"
    );
    let request = s.request(&[], false);
    s.package(&request).await;
    let pack = read_pack_file(&s.folder(&request.move_id).join("worktree.pack"));
    let big = pack.get("big.bin").expect("the big file travels");
    assert_eq!((big.kind, big.data.len() as u64), (1, BIG));
    assert!(big.data.starts_with(b"start") && big.data.ends_with(b"end"));
    let env = pack.get(".env").expect("the copy list travels");
    assert_eq!(env.data, b"SECRET=2\n");
    let on_disk = std::fs::metadata(s.work.folder.join(".env")).expect("meta").permissions().mode();
    assert_eq!(env.mode & 0o777, on_disk & 0o777, "the permission bits");
    assert_eq!(
        pack.get(".context/plan.md").map(|entry| entry.data.as_slice()),
        Some(&b"the plan\n"[..]),
        ".context/ whole"
    );
    for stays in [
        "a0000.log",
        "top.log",
        "build/out/o.bin",
        "notes/todo.txt",
        "README.md",
        "sub/s.txt",
    ] {
        assert!(!pack.contains_key(stays), "{stays} is not in worktree.pack");
    }
    let tool = pack.get("tool.sh");
    assert!(tool.is_none(), "an untracked file is in the checkpoint, not in the pack");
}

/// 7.4 `shared.pack`: only with `include_shared`, each checked entry as
/// `<entry>/…` from the main folder. Without, there is no such file and no
/// line for it in the manifest.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_shared_only_when_checked() {
    let s = Source::new().await;
    let without = s.request(&[], false);
    let manifest = s.package(&without).await;
    assert!(manifest.files.iter().all(|file| file.name != "shared.pack"));
    assert!(!s.folder(&without.move_id).join("shared.pack").exists());

    let with = s.request(&["data"], false);
    let manifest = s.package(&with).await;
    let names: Vec<&str> = manifest.files.iter().map(|file| file.name.as_str()).collect();
    assert_eq!(names, ["repo.bundle", "worktree.pack", "chats.pack", "shared.pack", "rows.json"]);
    let pack = read_pack_file(&s.folder(&with.move_id).join("shared.pack"));
    assert_eq!(pack.get("data").map(|entry| entry.kind), Some(2), "the folder entry");
    assert_eq!(
        pack.get("data/shared.txt").map(|entry| entry.data.as_slice()),
        Some(&b"shared by every workspace\n"[..])
    );
    assert_eq!(pack.len(), 2, "{:?}", pack.keys().collect::<Vec<_>>());
}

/// 12, `MOVE_PACKAGE_MAX_BYTES`: a package of exactly the limit is made; one
/// byte over is `LIMIT_EXCEEDED` with the text of 7.3 step 4. The limit is
/// given to `make_package_within`; `make_package` uses
/// `MOVE_PACKAGE_MAX_BYTES`. A package made again in its folder gives the
/// same bytes.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_package_at_limit() {
    let s = Source::new().await;
    let request = s.request(&[], false);
    let first = make_package_within(&s.w.engine, &request, MOVE_PACKAGE_MAX_BYTES)
        .await
        .expect("a package far below the limit");
    let size = first.bytes;
    let at = make_package_within(&s.w.engine, &request, size)
        .await
        .expect("a package at the limit");
    assert_eq!(at.bytes, size, "made again, the same bytes");
    assert_eq!(at.files, first.files);
    match make_package_within(&s.w.engine, &request, size - 1).await {
        Err(error) => {
            assert_eq!(error.code, ErrorCode::LimitExceeded, "{error:?}");
            assert!(error.message.starts_with("the package is larger than "), "{}", error.message);
            assert!(error.message.ends_with(" GB"), "{}", error.message);
        }
        Ok(manifest) => panic!("one byte over the limit: {manifest:?}"),
    }
}

/// 7.4 `rows.json`: `{"version":1,"workspace":{…},"chats":[…],"checkpoints":[…]}`,
/// the columns of the workspace that travel, every column of each chat row
/// (capabilities and parent included) and of each checkpoint row, and
/// nothing else; it reads back as `MoveRows`.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_rows_json_columns() {
    let s = Source::new().await;
    s.chats();
    let request = s.request(&[], false);
    s.package(&request).await;
    let raw = std::fs::read(s.folder(&request.move_id).join("rows.json")).expect("rows.json");
    let value: serde_json::Value = serde_json::from_slice(&raw).expect("JSON");
    let keys = |value: &serde_json::Value| -> Vec<String> {
        let mut keys: Vec<String> = value.as_object().expect("an object").keys().cloned().collect();
        keys.sort();
        keys
    };
    assert_eq!(keys(&value), ["chats", "checkpoints", "version", "workspace"]);
    assert_eq!(value["version"], 1);
    assert_eq!(
        keys(&value["workspace"]),
        ["branch", "checkpoint_seq", "created_ms", "name", "start_ref"]
    );
    let chat_columns = [
        "account",
        "active_ms",
        "agent",
        "capabilities",
        "chat_id",
        "created_ms",
        "cuts",
        "effort",
        "last_seq",
        "model",
        "native_session_id",
        "parent_chat_id",
        "title",
        "workspace_id",
    ];
    for chat in value["chats"].as_array().expect("a list") {
        assert_eq!(keys(chat), chat_columns);
    }
    let checkpoint_columns = [
        "branch",
        "commit_id",
        "created_ms",
        "head_id",
        "kind",
        "n",
        "skipped",
        "turn_id",
        "workspace_id",
    ];
    for checkpoint in value["checkpoints"].as_array().expect("a list") {
        assert_eq!(keys(checkpoint), checkpoint_columns);
    }

    let rows: MoveRows = serde_json::from_slice(&raw).expect("MoveRows");
    let store = s.w.store.lock().expect("lock");
    let workspace = store.workspace(&s.id()).expect("read").expect("the workspace");
    assert_eq!(
        (
            rows.workspace.name.as_str(),
            rows.workspace.branch.as_str(),
            rows.workspace.start_ref.as_str()
        ),
        (workspace.name.as_str(), workspace.branch.as_str(), workspace.start_ref.as_str())
    );
    assert_eq!(rows.workspace.created_ms, workspace.created_ms);
    assert_eq!(rows.workspace.checkpoint_seq, store.checkpoint_seq(&s.id()).expect("read"));
    let mut chat_ids: Vec<&str> = rows.chats.iter().map(|chat| chat.chat_id.as_str()).collect();
    chat_ids.sort();
    assert_eq!(chat_ids, [CHAT_ONE, CHAT_TWO]);
    for chat in &rows.chats {
        let row = store.chat(&chat.chat_id).expect("read").expect("the chat");
        assert_eq!(
            (
                &chat.workspace_id,
                &chat.agent,
                &chat.account,
                &chat.title,
                &chat.model,
                &chat.effort
            ),
            (&row.workspace_id, &row.agent, &row.account, &row.title, &row.model, &row.effort)
        );
        assert_eq!(
            (&chat.native_session_id, chat.last_seq, chat.cuts, chat.created_ms, chat.active_ms),
            (&row.native_session_id, row.last_seq, row.cuts, row.created_ms, row.active_ms)
        );
        assert_eq!(chat.capabilities, store.chat_capabilities(&chat.chat_id).expect("read"));
        assert_eq!(chat.parent_chat_id, store.parent_chat_id(&chat.chat_id).expect("read"));
    }
    let stored = store.checkpoints_of(&s.id(), 1_000).expect("read");
    assert_eq!(rows.checkpoints.len(), stored.len());
    for checkpoint in &rows.checkpoints {
        let row = stored.iter().find(|row| row.n == checkpoint.n).expect("a row of the store");
        assert_eq!(
            (
                &checkpoint.workspace_id,
                &checkpoint.commit_id,
                &checkpoint.head_id,
                &checkpoint.branch
            ),
            (&row.workspace_id, &row.commit_id, &row.head_id, &row.branch)
        );
        assert_eq!(
            (checkpoint.kind, &checkpoint.turn_id, checkpoint.created_ms),
            (row.kind as i32, &row.turn_id, row.created_ms)
        );
        let skipped: Vec<(String, u64)> = checkpoint.skipped.iter().map(|file| (file.path.clone(), file.bytes)).collect();
        let want: Vec<(String, u64)> = row.skipped.iter().map(|file| (file.path.clone(), file.bytes)).collect();
        assert_eq!(skipped, want);
    }
}

/// 7.4 `lost.json`: every entry of the whole lost list, with its path, its
/// kind, its bytes and the modification time of the entry on the disk; it
/// stays on the source and is not in the manifest (7.12 compares with it).
#[tokio::test(flavor = "multi_thread")]
async fn e806b_lost_json_written() {
    let s = Source::new().await;
    let request = s.request(&[], false);
    s.package(&request).await;
    let raw = std::fs::read(s.folder(&request.move_id).join("lost.json")).expect("lost.json");
    let records: Vec<LostRecord> = serde_json::from_slice(&raw).expect("a list of LostRecord");
    let page = archive_world::preview(&s.w, &s.id()).await.expect("the preview of an archive");
    let got: Vec<(String, i32, u64)> = records
        .iter()
        .map(|record| (record.path.clone(), record.kind, record.bytes))
        .collect();
    let want: Vec<(String, i32, u64)> = page.lost.iter().map(|entry| (entry.path.clone(), entry.why, entry.bytes)).collect();
    assert_eq!(got, want, "the whole list (it is short here: the page is all of it)");
    for record in &records {
        let on_disk = s.work.folder.join(record.path.trim_end_matches('/'));
        let modified = std::fs::symlink_metadata(&on_disk)
            .expect("the entry")
            .modified()
            .expect("a time")
            .duration_since(std::time::UNIX_EPOCH)
            .expect("after 1970")
            .as_millis() as u64;
        assert_eq!(record.modified_ms, modified, "{}", record.path);
    }
}

/// 7.1, 7.2: the head of the manifest: every field of the workspace, the
/// project and its organization, the needs of the chats (one for each agent
/// and account, sorted) and their IDs; nothing of a move (`move_id`, the
/// checkpoint fields, `files`, `bytes`). Nothing changes on the disk.
#[tokio::test(flavor = "multi_thread")]
async fn e806b_head_fields() {
    let s = Source::new().await;
    s.chats();
    let head = manifest_head(&s.w.engine, &s.id()).await.expect("the head");
    let workspace = &s.work.workspace;
    assert_eq!(head.version, 1);
    assert_eq!(head.source_host_id, s.w.registry.host_id());
    assert_eq!(head.workspace_id, s.id());
    assert_eq!(
        (head.name.as_str(), head.branch.as_str(), head.start_ref.as_str()),
        (workspace.name.as_str(), workspace.branch.as_str(), workspace.start_ref.as_str())
    );
    assert_eq!(head.project_name, s.work.project.name);
    assert_eq!(head.origin_url, "");
    assert_eq!(head.base_branch, "main");
    assert_eq!(head.organization_id, bastion_store::FIRST_ORGANIZATION_ID);
    assert_eq!(head.organization_name, bastion_store::FIRST_ORGANIZATION);
    let needs: Vec<(&str, &str)> = head
        .needs
        .iter()
        .map(|need| (need.agent_id.as_str(), need.account.as_str()))
        .collect();
    assert_eq!(needs, [("claude", "b"), ("opencode", "a")]);
    assert_eq!(head.chat_ids, [CHAT_ONE, CHAT_TWO]);
    assert_eq!(head.move_id, "");
    assert_eq!((head.checkpoint_n, head.checkpoint_max, head.bytes), (0, 0, 0));
    assert_eq!((head.checkpoint_commit.as_str(), head.head_commit.as_str()), ("", ""));
    assert!(head.files.is_empty());
    assert!(!s.w.top.join("root/state/moves").exists(), "the head changes nothing");
}
