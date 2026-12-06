//! Tests of card E62 (lead): CONTRACTS-5.md section 16 rules 5 and 6 with
//! the real `git`. No git command of the engine walks into a repository
//! inside a workspace, and the engine trusts the row of a checkpoint,
//! never its ref.
//!
//! The suite test `tests/codex-stream/test_profile.py` drives
//! `e62_suite_host_sequence`: with `BASTION_E62_WORKSPACE` set it runs the
//! engine's own sequence (the checkpoint, the status, the diff, the file
//! list and the restore) in that worktree, and nothing else. Without it,
//! that test does nothing.

mod common;

use std::collections::BTreeMap;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::Duration;

use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{CheckpointKind, ErrorCode};
use bastion_store::{CheckpointRow, ProjectRow};
use bastion_work::checkpoint::{self, Checked, Taken};
use bastion_work::tools::Tools;
use bastion_work::{diff, files};
use common::engine_world::EngineWorld;
use common::{git, git_env, repo, write};

const WS: &str = "62626262-6262-4262-8262-626262626262";

fn read(path: &Path) -> String {
    std::fs::read_to_string(path).expect("read")
}

/// Whether the stand-in that wrote its PID to `pid_file` is gone. On a loaded
/// Mac a script written just now can take seconds to start, and the engine
/// kills its group at the limit of the test: if the PID never comes within
/// 5 s, the script was killed before it ran a line, which is what the test
/// asks. A script that lived on would write its PID and fail `ends`.
async fn gone_or_never_ran(pid_file: &Path) -> bool {
    let start = std::time::Instant::now();
    loop {
        if let Ok(pid) = std::fs::read_to_string(pid_file) {
            return ends(pid.trim()).await;
        }
        if start.elapsed() > Duration::from_secs(5) {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

fn tools_in(folder: &Path) -> Tools {
    common::tools(folder, "exit 1")
}

/// Plants a repository in `<ws>/<name>` whose own config runs a program at
/// every `git status` in it (`core.fsmonitor`) and at every hash of a file
/// (`filter.plant.clean`). Both write a line into `marker`. Then the outer
/// repository stages it (a gitlink in the owner's index), and a file of it
/// changes after that: the case of 5.7 rule 8.
fn plant(ws: &Path, name: &str, marker: &Path) {
    let nested = ws.join(name);
    repo(&nested);
    let quoted = format!("'{}'", marker.display());
    let monitor = nested.join(".git/monitor.sh");
    write(&monitor, &format!("#!/bin/sh\necho fsmonitor >> {quoted}\nexit 1\n"));
    let clean = nested.join(".git/clean.sh");
    write(&clean, &format!("#!/bin/sh\necho filter >> {quoted}\ncat\n"));
    for script in [&monitor, &clean] {
        std::fs::set_permissions(script, std::fs::Permissions::from_mode(0o755)).expect("mode");
    }
    git(&nested, &["config", "core.fsmonitor", monitor.to_str().expect("utf-8")]);
    git(&nested, &["config", "filter.plant.clean", clean.to_str().expect("utf-8")]);
    write(&nested.join(".git/info/attributes"), "* filter=plant\n");
    git(ws, &["--literal-pathspecs", "add", "--", name]);
    assert!(
        git(ws, &["--literal-pathspecs", "ls-files", "-s", "--", name]).starts_with("160000 "),
        "{name} is a gitlink"
    );
    write(&nested.join("README.md"), "# changed after it was staged\n");
}

/// A plain `git status`, as the owner's shell runs it, must make the
/// marker: else the plant does not work and the test proves nothing.
fn control(ws: &Path, marker: &Path) {
    git(ws, &["status", "--porcelain"]);
    assert!(marker.exists(), "the control made no marker: the plant does not work");
    std::fs::remove_file(marker).expect("remove the marker");
}

fn no_marker(marker: &Path, after: &str) {
    assert!(
        !marker.exists(),
        "a program of the nested repository ran after {after}: {}",
        std::fs::read_to_string(marker).unwrap_or_default()
    );
}

/// A main clone and a linked worktree of it on the branch `caracas`.
struct World {
    _dir: tempfile::TempDir,
    top: PathBuf,
    tools: Tools,
    tree: PathBuf,
    marker: PathBuf,
}

impl World {
    fn new() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let main = top.join("main");
        repo(&main);
        write(&main.join("src/a.txt"), "a1\n");
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "files"]);
        let tree = top.join("w");
        git(&main, &["worktree", "add", "-q", "-b", "caracas", tree.to_str().expect("utf-8")]);
        World {
            tools: tools_in(&top),
            marker: top.join("marker"),
            top,
            _dir: dir,
            tree,
        }
    }

    fn project(&self) -> ProjectRow {
        ProjectRow {
            project_id: "p".to_string(),
            name: "p".to_string(),
            organization_id: String::new(),
            kind: pb::ProjectKind::Git,
            origin_url: String::new(),
            main_path: self.top.join("main").to_string_lossy().into_owned(),
            settings: pb::ProjectSettings {
                base_branch: "main".to_string(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            created_ms: 0,
            chief: false,
        }
    }
}

/// The checkpoint, its status, its diff and its restore: the engine's own
/// sequence in `tree`, with the marker file checked after each step.
async fn host_sequence(tools: &Tools, tree: &Path, project: &ProjectRow, tmp: &Path, marker: &Path) -> Taken {
    let env = git_env();
    let taken = checkpoint::take_after(tools, tree, &env, WS, CheckpointKind::BeforePrompt, "turn", None)
        .await
        .expect("a checkpoint");
    no_marker(marker, "a checkpoint");
    let worktree_tree = checkpoint::worktree_tree(tools, tree, &env).await.expect("the worktree tree");
    no_marker(marker, "the worktree tree");
    let place = diff::Place {
        tools,
        worktree: tree,
        env: &env,
        base_branch: "main",
        has_origin: false,
        tmp,
    };
    diff::diff_workspace(place, &worktree_tree).await.expect("the diff");
    no_marker(marker, "the diff of the workspace");
    let list = files::list_files(tools, tree, project, &env, tmp, "").await.expect("the file list");
    no_marker(marker, "the file list");
    assert!(!list.entries.is_empty());
    bastion_work::git::is_changed(tools, tree, "src/a.txt", &env)
        .await
        .expect("a status");
    no_marker(marker, "a git status of one path");
    // The `git:` stream (CONTRACTS-2.md section 9) runs these two.
    bastion_work::git::behind_ahead(tools, tree, "main", &env)
        .await
        .expect("behind and ahead");
    bastion_work::git::unpushed(tools, tree, "caracas", "main", &env)
        .await
        .expect("unpushed");
    no_marker(marker, "the state of the git: stream");
    let restored = checkpoint::restore_row(tools, tree, &env, WS, taken.n, &taken.commit_id, Some((taken.n, &taken.commit_id)))
        .await
        .expect("a restore");
    no_marker(marker, "a restore");
    assert!(restored.n >= taken.n);
    taken
}

#[tokio::test(flavor = "multi_thread")]
async fn e62_no_command_of_the_engine_walks_into_a_gitlink_of_the_owners_index() {
    let w = World::new();
    plant(&w.tree, "sub", &w.marker);
    // A repository that is not staged, with the same plant: the checkpoint
    // makes it a link entry of its own index.
    let loose = w.top.join("loose-marker");
    plant(&w.tree, "loose", &loose);
    git(&w.tree, &["rm", "-q", "-f", "--cached", "loose"]);
    write(&w.tree.join("src/a.txt"), "a2\n");
    control(&w.tree, &w.marker);
    let _ = std::fs::remove_file(&loose);
    let staged = git(&w.tree, &["ls-files", "-s", "sub"]);

    let tmp = w.top.join("tmp");
    std::fs::create_dir_all(&tmp).expect("tmp");
    let taken = host_sequence(&w.tools, &w.tree, &w.project(), &tmp, &w.marker).await;
    no_marker(&loose, "the sequence (the repository that is not staged)");

    // The checkpoint holds the change beside the gitlink, and the gitlink
    // as the owner's index has it.
    assert_eq!(git(&w.tree, &["show", &format!("{}:src/a.txt", taken.commit_id)]), "a2\n");
    let entry = git(&w.tree, &["ls-tree", &taken.commit_id, "sub"]);
    let staged_id = staged.split_whitespace().nth(1).expect("an ID");
    assert!(entry.starts_with("160000 commit ") && entry.contains(staged_id), "{entry}");
    // The restore put the files back and touched no file of the nested repository.
    assert_eq!(read(&w.tree.join("src/a.txt")), "a2\n");
    assert_eq!(read(&w.tree.join("sub/README.md")), "# changed after it was staged\n");
}

#[tokio::test(flavor = "multi_thread")]
async fn e62_a_checkpoint_changes_nothing_of_the_owner_with_a_gitlink_staged() {
    let w = World::new();
    plant(&w.tree, "sub", &w.marker);
    write(&w.tree.join("src/a.txt"), "a2\n");
    control(&w.tree, &w.marker);
    let index = w.top.join("main/.git/worktrees/w/index");
    let before = (std::fs::read(&index).expect("index"), git(&w.tree, &["rev-parse", "HEAD"]));
    let status = git(&w.tree, &["status", "--porcelain", "--ignore-submodules=all"]);
    checkpoint::take_after(&w.tools, &w.tree, &git_env(), WS, CheckpointKind::TurnEnd, "t", None)
        .await
        .expect("a checkpoint");
    no_marker(&w.marker, "a checkpoint");
    let after = (std::fs::read(&index).expect("index"), git(&w.tree, &["rev-parse", "HEAD"]));
    assert!(before == after, "the owner's index or branch changed");
    assert_eq!(git(&w.tree, &["status", "--porcelain", "--ignore-submodules=all"]), status);
}

/// 5.7 rule 8: a repository in a folder named `*` and one in `:x`. An
/// exclude that git read as a pattern would leave every file out.
#[tokio::test(flavor = "multi_thread")]
async fn e62_the_excludes_of_a_checkpoint_are_names_never_patterns() {
    let w = World::new();
    plant(&w.tree, "*", &w.marker);
    plant(&w.tree, ":x", &w.marker);
    write(&w.tree.join("src/a.txt"), "beside them\n");
    control(&w.tree, &w.marker);
    let taken = checkpoint::take_after(&w.tools, &w.tree, &git_env(), WS, CheckpointKind::BeforePrompt, "t", None)
        .await
        .expect("a checkpoint");
    no_marker(&w.marker, "a checkpoint");
    assert_eq!(git(&w.tree, &["show", &format!("{}:src/a.txt", taken.commit_id)]), "beside them\n");
    let tree = git(&w.tree, &["ls-tree", "--name-only", &taken.commit_id]);
    for name in ["*", ":x", "README.md", "src"] {
        assert!(tree.lines().any(|line| line == name), "{name} in {tree}");
    }
}

/// Runs the engine's own sequence in a worktree that the suite test
/// `tests/codex-stream/test_profile.py` planted, when it asks for it.
/// `BASTION_E62_WORKSPACE`: the worktree; `BASTION_E62_MARKER`: the marker
/// file of its plant. The test prints `E62 SEQUENCE OK` at the end.
#[tokio::test(flavor = "multi_thread")]
async fn e62_suite_host_sequence() {
    let (Ok(tree), Ok(marker)) = (std::env::var("BASTION_E62_WORKSPACE"), std::env::var("BASTION_E62_MARKER")) else {
        return;
    };
    let tree = PathBuf::from(tree);
    let main = PathBuf::from(git(&tree, &["rev-parse", "--path-format=absolute", "--git-common-dir"]).trim())
        .parent()
        .expect("the main folder")
        .to_path_buf();
    let scratch = tempfile::tempdir().expect("temp dir");
    let project = ProjectRow {
        project_id: "p".to_string(),
        name: "p".to_string(),
        organization_id: String::new(),
        kind: pb::ProjectKind::Git,
        origin_url: String::new(),
        main_path: main.to_string_lossy().into_owned(),
        settings: pb::ProjectSettings {
            base_branch: git(&main, &["symbolic-ref", "--short", "HEAD"]).trim().to_string(),
            ..Default::default()
        },
        branch_prefix: String::new(),
        created_ms: 0,
        chief: false,
    };
    host_sequence(&tools_in(scratch.path()), &tree, &project, scratch.path(), Path::new(&marker)).await;
    println!("E62 SEQUENCE OK");
}

// ------------------------------------------------------- rule 5, the rows

/// A project with one workspace in a whole engine.
struct Engine {
    w: EngineWorld,
    id: String,
    folder: PathBuf,
    main: PathBuf,
    tools: Tools,
}

impl Engine {
    async fn new() -> Engine {
        let w = EngineWorld::new("exit 1").await;
        let project = w.project("p62", "").await;
        let workspace = w.workspace(&project.project_id).await;
        let folder = w.folder(&workspace.workspace_id);
        let tools = tools_in(&w.top);
        Engine {
            main: w.main("p62"),
            id: workspace.workspace_id,
            folder,
            tools,
            w,
        }
    }

    /// A checkpoint and its row, as the engine makes them for a turn.
    async fn checkpoint(&self) -> Taken {
        let last = self
            .w
            .store
            .lock()
            .expect("lock")
            .checkpoints_of(&self.id, 1)
            .expect("rows")
            .first()
            .map(|row| (row.n, row.commit_id.clone()));
        let taken = checkpoint::take_after(
            &self.tools,
            &self.folder,
            &git_env(),
            &self.id,
            CheckpointKind::BeforePrompt,
            "turn",
            last.as_ref().map(|(n, commit)| (*n, commit.as_str())),
        )
        .await
        .expect("a checkpoint");
        assert!(taken.made);
        self.w
            .store
            .lock()
            .expect("lock")
            .insert_checkpoint(&CheckpointRow {
                workspace_id: self.id.clone(),
                n: taken.n,
                commit_id: taken.commit_id.clone(),
                head_id: taken.head_id.clone(),
                branch: taken.branch.clone(),
                kind: CheckpointKind::BeforePrompt,
                turn_id: "turn".to_string(),
                created_ms: 1,
                skipped: Vec::new(),
            })
            .expect("the row");
        taken
    }

    async fn restore(&self, n: u32, check: pb::CheckpointCheck) -> Result<Outcome, pb::Error> {
        self.w
            .run(Body::RestoreCheckpoint(pb::RestoreCheckpoint {
                workspace_id: self.id.clone(),
                n,
                chat_id: String::new(),
                check: check as i32,
            }))
            .await
    }

    fn rows(&self) -> Vec<(u32, String)> {
        self.w
            .store
            .lock()
            .expect("lock")
            .checkpoints_of(&self.id, usize::MAX)
            .expect("rows")
            .into_iter()
            .map(|row| (row.n, row.commit_id))
            .collect()
    }

    fn cp_ref(&self, n: &str) -> String {
        format!("refs/bastion/cp/{}/{n}", self.id)
    }

    /// The loose file of an object of the project.
    fn loose(&self, id: &str) -> PathBuf {
        self.main.join(".git/objects").join(&id[..2]).join(&id[2..])
    }

    /// Every file of the worktree with its bytes, `.git` left out.
    fn files(&self) -> BTreeMap<String, Vec<u8>> {
        fn walk(top: &Path, here: &Path, out: &mut BTreeMap<String, Vec<u8>>) {
            for entry in std::fs::read_dir(here).expect("read").flatten() {
                let path = entry.path();
                let kind = entry.file_type().expect("kind");
                if entry.file_name() == ".git" {
                    continue;
                }
                if kind.is_dir() {
                    walk(top, &path, out);
                } else if kind.is_file() {
                    let name = path.strip_prefix(top).expect("inside").to_string_lossy().into_owned();
                    out.insert(name, std::fs::read(&path).expect("read"));
                }
            }
        }
        let mut out = BTreeMap::new();
        walk(&self.folder, &self.folder, &mut out);
        out
    }
}

fn restored(outcome: Result<Outcome, pb::Error>) -> pb::Checkpoint {
    match outcome {
        Ok(Outcome::Checkpoint(checkpoint)) => checkpoint,
        other => panic!("not a restore: {other:?}"),
    }
}

fn refused(outcome: Result<Outcome, pb::Error>) -> (i32, String) {
    match outcome {
        Err(error) => (error.code, error.message),
        other => panic!("not an error: {other:?}"),
    }
}

/// A ref that is moved under the engine, and one with no row: the restore
/// takes the commit of the row, and the repair of the end of a turn sets
/// the refs back to the rows.
#[tokio::test(flavor = "multi_thread")]
async fn e62_the_commit_of_a_checkpoint_comes_from_its_row_and_the_refs_are_repaired() {
    let e = Engine::new().await;
    write(&e.folder.join("work.txt"), "one\n");
    let first = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "two\n");
    let second = e.checkpoint().await;
    git(&e.folder, &["update-ref", &e.cp_ref("1"), &second.commit_id]);
    git(&e.folder, &["update-ref", &e.cp_ref("99"), &second.commit_id]);
    git(&e.folder, &["update-ref", "-d", &e.cp_ref("2")]);

    restored(e.restore(1, pb::CheckpointCheck::Unspecified).await);
    assert_eq!(read(&e.folder.join("work.txt")), "one\n");

    let repairs = checkpoint::repair_refs(&e.tools, &e.folder, &git_env(), &e.id, &e.rows())
        .await
        .expect("the repair");
    assert_eq!(repairs.len(), 3, "{repairs:?}");
    assert_eq!(git(&e.folder, &["rev-parse", &e.cp_ref("1")]).trim(), first.commit_id);
    assert_eq!(git(&e.folder, &["rev-parse", &e.cp_ref("2")]).trim(), second.commit_id);
    let listed = git(
        &e.folder,
        &["for-each-ref", "--format=%(refname)", &format!("refs/bastion/cp/{}/", e.id)],
    );
    assert!(!listed.contains("/99"), "{listed}");
    // A second repair finds nothing to do.
    let again = checkpoint::repair_refs(&e.tools, &e.folder, &git_env(), &e.id, &e.rows())
        .await
        .expect("the repair");
    assert!(again.is_empty(), "{again:?}");
    e.w.registry.shutdown().await;
}

/// A `refs/replace/<checkpoint commit>` with the right first line and
/// another tree: the restore gives the files of the engine's commit.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_replace_ref_does_not_change_what_a_restore_reads() {
    let e = Engine::new().await;
    write(&e.folder.join("work.txt"), "the engine's\n");
    let taken = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "the agent's\n");
    let other_tree = git(&e.folder, &["write-tree"]);
    let forged = git(
        &e.folder,
        &[
            "commit-tree",
            other_tree.trim(),
            "-p",
            &taken.head_id,
            "-m",
            &format!("bastion checkpoint {} before_prompt", taken.n),
        ],
    );
    git(&e.folder, &["replace", &taken.commit_id, forged.trim()]);
    write(&e.folder.join("work.txt"), "now\n");
    restored(e.restore(taken.n, pb::CheckpointCheck::Unspecified).await);
    assert_eq!(read(&e.folder.join("work.txt")), "the engine's\n");
    e.w.registry.shutdown().await;
}

/// The commit of a row that is gone: `FAILED_PRECONDITION`, no file changed.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_checkpoint_whose_commit_is_gone_is_refused_with_no_file_changed() {
    let e = Engine::new().await;
    write(&e.folder.join("work.txt"), "one\n");
    let taken = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "two\n");
    std::fs::remove_file(e.loose(&taken.commit_id)).expect("remove the commit");
    let before = e.files();
    let (code, message) = refused(e.restore(taken.n, pb::CheckpointCheck::Unspecified).await);
    assert_eq!(code, ErrorCode::FailedPrecondition as i32);
    assert_eq!(message, checkpoint::gone_text(taken.n));
    assert_eq!(e.files(), before);
    e.w.registry.shutdown().await;
}

/// The loose tree of a checkpoint with the bytes of another tree, and a
/// blob of a checkpoint deleted: damaged, and no file changed.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_damaged_checkpoint_is_refused_with_no_file_changed() {
    let e = Engine::new().await;
    write(&e.folder.join("work.txt"), "one\n");
    write(&e.folder.join("only-in-one.txt"), "unique to checkpoint one\n");
    let swapped = e.checkpoint().await;
    std::fs::remove_file(e.folder.join("only-in-one.txt")).expect("remove");
    write(&e.folder.join("work.txt"), "two\n");
    write(&e.folder.join("only-in-two.txt"), "unique to checkpoint two\n");
    let missing = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "three\n");

    // 1. The tree of checkpoint 1 gets the bytes of the tree of `HEAD`.
    let tree = git(&e.folder, &["rev-parse", &format!("{}^{{tree}}", swapped.commit_id)]);
    let head_tree = git(&e.folder, &["rev-parse", "HEAD^{tree}"]);
    let (target, source) = (e.loose(tree.trim()), e.loose(head_tree.trim()));
    std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o644)).expect("mode");
    std::fs::copy(&source, &target).expect("swap");
    // 2. A blob of checkpoint 2 is deleted from the store.
    let blob = git(&e.folder, &["rev-parse", &format!("{}:only-in-two.txt", missing.commit_id)]);
    std::fs::remove_file(e.loose(blob.trim())).expect("remove the blob");

    let before = e.files();
    for taken in [&swapped, &missing] {
        let (code, message) = refused(e.restore(taken.n, pb::CheckpointCheck::Unspecified).await);
        assert_eq!(code, ErrorCode::FailedPrecondition as i32, "{message}");
        assert_eq!(message, checkpoint::damaged_text(taken.n));
        assert_eq!(e.files(), before);
        let full = checkpoint::check_objects(&e.tools, &e.folder, &git_env(), taken.n, &taken.commit_id, Duration::from_secs(60)).await;
        assert_eq!(full.expect_err("damaged").code, ErrorCode::FailedPrecondition);
    }
    e.w.registry.shutdown().await;
}

/// A blob of a checkpoint forged inside a pack, with the real loose object
/// deleted: git gives the forged bytes under the blob's ID with status 0,
/// and only the hash of the check finds it.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_blob_forged_inside_a_pack_is_found_by_the_check() {
    let e = Engine::new().await;
    let real = "the real bytes of the checkpoint, long enough to be found\n";
    let forged = "THE FORGED BYTES OF THE AGENT, OF THE SAME LENGTH: FOUND!\n";
    assert_eq!(real.len(), forged.len());
    write(&e.folder.join("forge.txt"), real);
    let taken = e.checkpoint().await;
    write(&e.folder.join("forge.txt"), "now\n");
    let blob = git(&e.folder, &["rev-parse", &format!("{}:forge.txt", taken.commit_id)]);
    let blob = blob.trim();

    // 1. The blob alone in a pack, stored with no compression.
    let base = e.main.join(".git/objects/pack/pack");
    let packed = std::process::Command::new("git")
        .args(["-c", "pack.compression=0", "pack-objects", "-q", "--no-reuse-object"])
        .arg(&base)
        .current_dir(&e.folder)
        .envs(git_env())
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .spawn()
        .and_then(|mut child| {
            use std::io::Write;
            child.stdin.take().expect("stdin").write_all(format!("{blob}\n").as_bytes())?;
            child.wait_with_output()
        })
        .expect("git pack-objects");
    assert!(packed.status.success());
    let name = String::from_utf8(packed.stdout).expect("utf-8");
    let pack = e.main.join(format!(".git/objects/pack/pack-{}.pack", name.trim()));

    // 2. Its bytes swapped in place, with the Adler-32 of the zlib stream
    //    that follows them made right for the new bytes.
    let mut bytes = std::fs::read(&pack).expect("the pack");
    let at = bytes
        .windows(real.len())
        .position(|window| window == real.as_bytes())
        .expect("the bytes are stored as they are");
    let end = at + real.len();
    bytes[at..end].copy_from_slice(forged.as_bytes());
    let (mut a, mut b) = (1u32, 0u32);
    for byte in forged.bytes() {
        a = (a + u32::from(byte)) % 65521;
        b = (b + a) % 65521;
    }
    bytes[end..end + 4].copy_from_slice(&((b << 16) | a).to_be_bytes());
    std::fs::set_permissions(&pack, std::fs::Permissions::from_mode(0o644)).expect("mode");
    std::fs::write(&pack, &bytes).expect("write the pack");
    std::fs::remove_file(e.loose(blob)).expect("remove the loose blob");
    assert_eq!(git(&e.folder, &["cat-file", "blob", blob]), forged, "git reads the forged bytes");

    let before = e.files();
    let (code, message) = refused(e.restore(taken.n, pb::CheckpointCheck::Unspecified).await);
    assert_eq!(code, ErrorCode::FailedPrecondition as i32, "{message}");
    assert_eq!(message, checkpoint::damaged_text(taken.n));
    assert_eq!(e.files(), before);
    e.w.registry.shutdown().await;
}

/// Damage that is not of the checkpoint (a junk ref, a malformed commit on
/// no branch) does not stop its restore.
#[tokio::test(flavor = "multi_thread")]
async fn e62_other_damage_of_the_repository_does_not_stop_a_restore() {
    let e = Engine::new().await;
    write(&e.folder.join("work.txt"), "one\n");
    let taken = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "two\n");
    write(&e.main.join(".git/refs/heads/junk"), "this is no object ID\n");
    let malformed = std::process::Command::new("git")
        .args(["hash-object", "-t", "commit", "-w", "--literally", "--stdin"])
        .current_dir(&e.folder)
        .envs(git_env())
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .spawn()
        .and_then(|mut child| {
            use std::io::Write;
            child.stdin.take().expect("stdin").write_all(b"not a commit at all\n")?;
            child.wait_with_output()
        })
        .expect("git hash-object");
    assert!(malformed.status.success());
    restored(e.restore(taken.n, pb::CheckpointCheck::Unspecified).await);
    assert_eq!(read(&e.folder.join("work.txt")), "one\n");
    e.w.registry.shutdown().await;
}

/// Over `CHECKPOINT_CHECK_WAIT` (here zero) the check answers that it is
/// needed; the owner's `NONE` then restores, and `FULL` too.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_check_over_its_time_is_needed_and_the_owner_chooses() {
    let e = Engine::new().await;
    write(&e.folder.join("work.txt"), "one\n");
    let taken = e.checkpoint().await;
    let needed = checkpoint::check_objects(&e.tools, &e.folder, &git_env(), taken.n, &taken.commit_id, Duration::ZERO)
        .await
        .expect("the check");
    assert_eq!(needed, Checked::Needed { estimated_ms: 0 });
    let sound = checkpoint::check_objects(&e.tools, &e.folder, &git_env(), taken.n, &taken.commit_id, Duration::from_secs(60))
        .await
        .expect("the check");
    assert_eq!(sound, Checked::Sound);

    write(&e.folder.join("work.txt"), "two\n");
    restored(e.restore(taken.n, pb::CheckpointCheck::None).await);
    assert_eq!(read(&e.folder.join("work.txt")), "one\n");
    write(&e.folder.join("work.txt"), "three\n");
    restored(e.restore(taken.n, pb::CheckpointCheck::Full).await);
    assert_eq!(read(&e.folder.join("work.txt")), "one\n");
    e.w.registry.shutdown().await;
}

// ------------------------------------------- second round of the checker

/// A stand-in `git` that runs the real one, except for what the files of
/// `ctl` ask: `hang-<command>` (`rev-list` or `cat-file`): that command
/// never ends, and the PID of its `sleep` is in `ctl/pid`; `gate`: `git
/// cat-file --batch` writes `ctl/waiting` and waits until the gate is gone.
fn stand_in_git(ctl: &Path, real: &Path) -> PathBuf {
    std::fs::create_dir_all(ctl).expect("ctl");
    let bin = ctl.join("bin");
    std::fs::create_dir_all(&bin).expect("bin");
    let git = bin.join("git");
    let ctl = ctl.display();
    let script = format!(
        r#"#!/bin/sh
case "$*" in
  *rev-list*) command=rev-list ;;
  "cat-file --batch") command=cat-file ;;
  "rev-parse --show-object-format") command=rev-parse ;;
  *) command=other ;;
esac
if [ -e "{ctl}/hang-$command" ]; then
  sleep 1000 &
  echo $! > "{ctl}/pid"
  wait
  exit 1
fi
if [ "$command" = cat-file ] && [ -e "{ctl}/gate" ]; then
  touch "{ctl}/waiting"
  while [ -e "{ctl}/gate" ]; do sleep 0.05; done
fi
exec '{}' "$@"
"#,
        real.display()
    );
    write(&git, &script);
    std::fs::set_permissions(&git, std::fs::Permissions::from_mode(0o755)).expect("mode");
    git
}

/// True when the process `pid` ends within 10 seconds.
async fn ends(pid: &str) -> bool {
    for _ in 0..200 {
        let alive = std::process::Command::new("kill")
            .args(["-0", pid])
            .stderr(std::process::Stdio::null())
            .status()
            .expect("kill")
            .success();
        if !alive {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    false
}

/// Until `path` is there, at most 30 seconds.
async fn until_there(path: &Path) {
    for _ in 0..600 {
        if path.exists() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("{} never came", path.display());
}

impl Engine {
    /// The same engine on the same root and store, with the stand-in `git`
    /// of `ctl`, as a restart makes it.
    async fn with_stand_in(mut self, ctl: &Path) -> Engine {
        use bastion_term::registry::{Registry, RegistryOptions};
        use bastion_work::engine::{Engine as Real, EngineOptions, restart_place};
        let tools = Tools {
            git: stand_in_git(ctl, &self.tools.git),
            gh: self.tools.gh.clone(),
        };
        self.w.registry.shutdown().await;
        let paths = bastion_core::Paths::new(self.w.top.join("root"));
        let home = self.w.top.join("home");
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(self.w.store.clone());
        options.restart_place = Some(restart_place(self.w.store.clone(), paths.clone(), home.clone()));
        let registry = Registry::load(options).await.expect("the registry");
        self.w.engine = Real::start(EngineOptions {
            paths,
            store: self.w.store.clone(),
            registry: registry.clone(),
            tools: Ok(tools),
            home,
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        self.w.registry = registry;
        self
    }

    /// `restore_checkpoint_checked` itself, the function that engine.rs
    /// calls for the command at the merge.
    async fn checked(&self, n: u32, check: pb::CheckpointCheck) -> Result<Outcome, bastion_core::EngineError> {
        self.w
            .engine
            .restore_checkpoint_checked(pb::RestoreCheckpoint {
                workspace_id: self.id.clone(),
                n,
                chat_id: String::new(),
                check: check as i32,
            })
            .await
    }
}

/// A ref that an agent planted at the last number, loose and in
/// `packed-refs`, and one at the next number of the rows: the number comes
/// from the rows, with no overflow, and the planted ref at that number gets
/// the engine's commit.
#[tokio::test(flavor = "multi_thread")]
async fn e62_the_next_checkpoint_number_comes_from_the_rows_only() {
    let e = Engine::new().await;
    write(&e.folder.join("work.txt"), "one\n");
    let first = e.checkpoint().await;
    git(&e.folder, &["update-ref", &e.cp_ref("4294967295"), &first.commit_id]);
    write(&e.folder.join("work.txt"), "two\n");
    assert_eq!(e.checkpoint().await.n, 2);

    git(&e.folder, &["pack-refs", "--all"]);
    assert!(read(&e.main.join(".git/packed-refs")).contains("/4294967295"));
    git(&e.folder, &["update-ref", &e.cp_ref("4294967294"), &first.commit_id]);
    git(&e.folder, &["pack-refs", "--all"]);
    git(&e.folder, &["update-ref", &e.cp_ref("3"), &first.commit_id]);
    write(&e.folder.join("work.txt"), "three\n");
    let third = e.checkpoint().await;
    assert_eq!(third.n, 3);
    assert_eq!(git(&e.folder, &["rev-parse", &e.cp_ref("3")]).trim(), third.commit_id);

    // A restore makes its `BEFORE_RESTORE` checkpoint with the next number of the rows too.
    write(&e.folder.join("work.txt"), "four\n");
    let saved = restored(e.restore(1, pb::CheckpointCheck::Unspecified).await);
    assert_eq!(saved.n, 4);
    e.w.registry.shutdown().await;
}

/// The index ref of an archive is always the engine's own commit, over a
/// ref that an agent planted.
#[tokio::test(flavor = "multi_thread")]
async fn e62_the_index_ref_of_an_archive_is_always_written() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "staged\n");
    git(&w.tree, &["add", "src/a.txt"]);
    let name = format!("refs/bastion/cp/{WS}/index-1");
    let head = git(&w.tree, &["rev-parse", "HEAD"]);
    git(&w.tree, &["update-ref", &name, head.trim()]);
    checkpoint::keep_index(&w.tools, &w.tree, &git_env(), WS, 1)
        .await
        .expect("the index ref");
    let kept = git(&w.tree, &["rev-parse", &name]);
    assert_ne!(kept, head, "the planted ref stayed");
    assert_eq!(
        git(&w.tree, &["rev-parse", &format!("{name}^{{tree}}")]),
        git(&w.tree, &["write-tree"])
    );
    assert_eq!(git(&w.tree, &["show", &format!("{name}:src/a.txt")]), "staged\n");
}

/// An index ref that holds another index (kept before, or planted) is
/// written over with the engine's commit, and the commit it held stays
/// reachable as the second parent: no staged version is lost, and a
/// planted ref does not stop the archive (lead decision at the merge of
/// main, 14 Nov: CONTRACTS-5.md 16 rule 5 with review finding 1 of 13 Nov).
#[tokio::test(flavor = "multi_thread")]
async fn e62_an_index_ref_over_another_index_keeps_it_as_a_parent() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "first staged\n");
    git(&w.tree, &["add", "src/a.txt"]);
    checkpoint::keep_index(&w.tools, &w.tree, &git_env(), WS, 1)
        .await
        .expect("the first index");
    let name = format!("refs/bastion/cp/{WS}/index-1");
    let first = git(&w.tree, &["rev-parse", &name]);
    // The same index again: nothing is written.
    checkpoint::keep_index(&w.tools, &w.tree, &git_env(), WS, 1)
        .await
        .expect("the same index");
    assert_eq!(git(&w.tree, &["rev-parse", &name]), first);
    write(&w.tree.join("src/a.txt"), "second staged\n");
    git(&w.tree, &["add", "src/a.txt"]);
    checkpoint::keep_index(&w.tools, &w.tree, &git_env(), WS, 1)
        .await
        .expect("another index");
    assert_eq!(git(&w.tree, &["show", &format!("{name}:src/a.txt")]), "second staged\n");
    assert_eq!(
        git(&w.tree, &["rev-parse", &format!("{name}^2")]),
        first,
        "the first index hangs on the new commit"
    );
    assert_eq!(git(&w.tree, &["show", &format!("{name}^2:src/a.txt")]), "first staged\n");
}

/// A `git` that never ends in the check: over its limit the answer comes,
/// and the processes of the check are killed. `check_objects_within`, the
/// form of the archive and of the check `FULL`, ends with the cause.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_check_whose_git_never_ends_is_stopped_at_its_limit() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let taken = checkpoint::take_after(&w.tools, &w.tree, &git_env(), WS, CheckpointKind::BeforePrompt, "t", None)
        .await
        .expect("a checkpoint");
    let ctl = w.top.join("ctl");
    let tools = Tools {
        git: stand_in_git(&ctl, &w.tools.git),
        gh: w.tools.gh.clone(),
    };
    let wait = Duration::from_millis(1500);
    for command in ["rev-list", "cat-file"] {
        let hang = ctl.join(format!("hang-{command}"));
        write(&hang, "");
        let _ = std::fs::remove_file(ctl.join("pid"));
        let started = std::time::Instant::now();
        let checked = checkpoint::check_objects(&tools, &w.tree, &git_env(), taken.n, &taken.commit_id, wait)
            .await
            .expect("an answer");
        assert!(started.elapsed() < Duration::from_secs(10), "{command}: {:?}", started.elapsed());
        assert!(matches!(checked, Checked::Needed { .. }), "{command}: {checked:?}");
        assert!(gone_or_never_ran(&ctl.join("pid")).await, "the process of {command} lived on");

        let error = checkpoint::check_objects_within(&tools, &w.tree, &git_env(), taken.n, &taken.commit_id, wait)
            .await
            .expect_err("over the limit");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert!(error.message.contains("did not end in 1 seconds"), "{}", error.message);
        assert!(gone_or_never_ran(&ctl.join("pid")).await, "the process of {command} lived on");
        std::fs::remove_file(&hang).expect("remove");
    }
    // With nothing that hangs, the same stand-in gives the answer.
    let sound = checkpoint::check_objects(&tools, &w.tree, &git_env(), taken.n, &taken.commit_id, Duration::from_secs(60))
        .await
        .expect("the check");
    assert_eq!(sound, Checked::Sound);
}

/// The engine's own function of the command, for each choice of the owner:
/// `UNSPECIFIED` restores a sound checkpoint, `FULL` refuses a damaged one
/// with no file changed, `NONE` restores with no hashing at all (its
/// `cat-file --batch` would never end), and a second check of the same
/// workspace meanwhile is refused.
#[tokio::test(flavor = "multi_thread")]
async fn e62_restore_checkpoint_checked_follows_the_choice_of_the_owner() {
    let ctl = tempfile::tempdir().expect("temp dir");
    let e = Engine::new().await.with_stand_in(ctl.path()).await;
    write(&e.folder.join("work.txt"), "one\n");
    let sound = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "two\n");
    write(&e.folder.join("only-in-two.txt"), "unique\n");
    let damaged = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "three\n");

    // UNSPECIFIED.
    match e.checked(sound.n, pb::CheckpointCheck::Unspecified).await {
        Ok(Outcome::Checkpoint(saved)) => assert_eq!(saved.kind, CheckpointKind::BeforeRestore as i32),
        other => panic!("not a restore: {other:?}"),
    }
    assert_eq!(read(&e.folder.join("work.txt")), "one\n");

    // FULL, with an object of the checkpoint missing. (The checkpoint of
    // the restore above wrote that blob again: it is deleted now.)
    let blob = git(&e.folder, &["rev-parse", &format!("{}:only-in-two.txt", damaged.commit_id)]);
    std::fs::remove_file(e.loose(blob.trim())).expect("remove the blob");
    write(&e.folder.join("work.txt"), "four\n");
    let before = e.files();
    let error = e.checked(damaged.n, pb::CheckpointCheck::Full).await.expect_err("damaged");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert_eq!(error.message, checkpoint::damaged_text(damaged.n));
    assert_eq!(e.files(), before);

    // NONE: no hashing, so a `cat-file --batch` that never ends is never run.
    let hang = ctl.path().join("hang-cat-file");
    write(&hang, "");
    let started = std::time::Instant::now();
    match e.checked(sound.n, pb::CheckpointCheck::None).await {
        Ok(Outcome::Checkpoint(_)) => {}
        other => panic!("not a restore: {other:?}"),
    }
    assert!(started.elapsed() < Duration::from_secs(15), "{:?}", started.elapsed());
    assert!(!ctl.path().join("pid").exists(), "NONE ran the check");
    assert_eq!(read(&e.folder.join("work.txt")), "one\n");
    std::fs::remove_file(&hang).expect("remove");

    // Two checks of one workspace at once.
    write(&e.folder.join("work.txt"), "five\n");
    let gate = ctl.path().join("gate");
    write(&gate, "");
    let first = {
        let engine = e.w.engine.clone();
        let ask = pb::RestoreCheckpoint {
            workspace_id: e.id.clone(),
            n: sound.n,
            chat_id: String::new(),
            check: pb::CheckpointCheck::Full as i32,
        };
        tokio::spawn(async move { engine.restore_checkpoint_checked(ask).await })
    };
    until_there(&ctl.path().join("waiting")).await;
    for check in [
        pb::CheckpointCheck::Unspecified,
        pb::CheckpointCheck::Full,
        pb::CheckpointCheck::None,
    ] {
        let error = e.checked(sound.n, check).await.expect_err("one check at a time");
        assert_eq!(error.code, ErrorCode::FailedPrecondition, "{check:?}");
        assert_eq!(error.message, "A check of a checkpoint runs for this workspace.");
    }
    assert_eq!(read(&e.folder.join("work.txt")), "five\n");
    std::fs::remove_file(&gate).expect("open the gate");
    match first.await.expect("the task") {
        Ok(Outcome::Checkpoint(_)) => {}
        other => panic!("not a restore: {other:?}"),
    }
    assert_eq!(read(&e.folder.join("work.txt")), "one\n");
    e.w.registry.shutdown().await;
}

// -------------------------------------------- third round of the lead

/// The restore with the check `UNSPECIFIED`, through the engine's own
/// function of the command (`restore_checkpoint_checked`: engine.rs calls
/// it at the merge), when `git cat-file --batch` never ends: at
/// `CHECKPOINT_CHECK_WAIT` the answer is the result `check_needed` with the
/// number of the checkpoint, not an error, nothing is restored, and the
/// process of the check is killed.
#[tokio::test(flavor = "multi_thread")]
async fn e62_a_check_over_its_wait_is_the_result_check_needed() {
    let ctl = tempfile::tempdir().expect("temp dir");
    let e = Engine::new().await.with_stand_in(ctl.path()).await;
    write(&e.folder.join("work.txt"), "one\n");
    let taken = e.checkpoint().await;
    write(&e.folder.join("work.txt"), "two\n");
    let before = e.files();
    let rows = e.rows();
    write(&ctl.path().join("hang-cat-file"), "");
    let started = std::time::Instant::now();
    let outcome = e.checked(taken.n, pb::CheckpointCheck::Unspecified).await;
    let took = started.elapsed();
    match outcome {
        Ok(Outcome::CheckNeeded(needed)) => {
            assert_eq!(needed.n, taken.n);
            // Nothing was hashed: the time of the whole check is not known.
            assert_eq!(needed.estimated_ms, 0);
        }
        other => panic!("not check_needed: {other:?}"),
    }
    let wait = bastion_core::limits::CHECKPOINT_CHECK_WAIT;
    assert!(took >= wait && took < wait + Duration::from_secs(15), "{took:?}");
    assert_eq!(e.files(), before, "a file changed");
    assert_eq!(e.rows(), rows, "a checkpoint was made");
    let pid = read(&ctl.path().join("pid"));
    assert!(ends(pid.trim()).await, "the process of the check lived on");
    e.w.registry.shutdown().await;
}

/// The first step of a check, `git rev-parse --show-object-format`, runs in
/// a group of its own like the others: at the limit the whole group dies,
/// the `sleep` that the stand-in started included.
#[tokio::test(flavor = "multi_thread")]
async fn e62_the_object_format_step_of_a_check_dies_with_its_group() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let taken = checkpoint::take_after(&w.tools, &w.tree, &git_env(), WS, CheckpointKind::BeforePrompt, "t", None)
        .await
        .expect("a checkpoint");
    let ctl = w.top.join("ctl");
    let tools = Tools {
        git: stand_in_git(&ctl, &w.tools.git),
        gh: w.tools.gh.clone(),
    };
    write(&ctl.join("hang-rev-parse"), "");
    let checked = checkpoint::check_objects(&tools, &w.tree, &git_env(), taken.n, &taken.commit_id, Duration::from_millis(1500))
        .await
        .expect("an answer");
    assert_eq!(checked, Checked::Needed { estimated_ms: 0 });
    assert!(gone_or_never_ran(&ctl.join("pid")).await, "the process of rev-parse lived on");
}
