//! The fixes of the review of 14 Nov to card E62 (CONTRACTS-5.md section 16
//! rules 5 and 6), with the real `git`. Each test fails on the code before
//! its fix.

mod common;

use std::path::{Path, PathBuf};

use common::{git, git_env, repo, write};
use bastion_protocol::pb::{CheckpointKind, ErrorCode};
use bastion_work::checkpoint;
use bastion_work::tools::Tools;

const WS: &str = "62626262-6262-4262-8262-626262626262";

/// What a git command printed, without its line end.
fn said(folder: &Path, args: &[&str]) -> String {
    git(folder, args).trim().to_string()
}

struct World {
    _dir: tempfile::TempDir,
    top: PathBuf,
    tools: Tools,
    tree: PathBuf,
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
            tools: common::tools(&top, "exit 1"),
            top,
            _dir: dir,
            tree,
        }
    }

    fn common(&self) -> PathBuf {
        self.top.join("main/.git")
    }

    fn git_dir(&self) -> PathBuf {
        self.common().join("worktrees/w")
    }

    async fn take(&self, last: Option<(u32, &str)>) -> Result<checkpoint::Taken, bastion_core::EngineError> {
        checkpoint::take_after(&self.tools, &self.tree, &git_env(), WS, CheckpointKind::TurnEnd, "t", last).await
    }

    /// Removes the loose file of an object.
    fn remove_object(&self, id: &str) {
        let path = self.common().join("objects").join(&id[..2]).join(&id[2..]);
        std::fs::remove_file(&path).expect("the loose object");
    }
}

/// A `git` that writes the index file and the pathspec files of each run
/// into `<top>/log`, then runs the real one.
fn logging_git(world: &World) -> (Tools, PathBuf) {
    use std::os::unix::fs::PermissionsExt;
    let log = world.top.join("log");
    let script = world.top.join("bin/git");
    write(
        &script,
        &format!(
            "#!/bin/sh\nlog='{}'\necho \"INDEX=$GIT_INDEX_FILE\" >> \"$log\"\n\
             for arg in \"$@\"; do case \"$arg\" in --pathspec-from-file=*) echo \"SPEC=${{arg#--pathspec-from-file=}}\" >> \"$log\";; esac; done\n\
             exec '{}' \"$@\"\n",
            log.display(),
            world.tools.git.display()
        ),
    );
    std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).expect("mode");
    let tools = Tools {
        git: script,
        gh: world.tools.gh.clone(),
    };
    (tools, log)
}

/// Finding 1: the files that git reads after the engine wrote them (the
/// index of the checkpoint and the lists of pathspecs) are in `<gitdir>/info`,
/// which the sandbox of Codex keeps read-only, never in `<gitdir>` itself.
#[tokio::test]
async fn e62_the_scratch_files_of_a_checkpoint_are_out_of_reach_of_the_agent() {
    let w = World::new();
    // A staged gitlink (so `add -u` gets its excludes) and an untracked file.
    let inner = w.tree.join("inner");
    repo(&inner);
    git(&w.tree, &["add", "inner"]);
    write(&w.tree.join("src/a.txt"), "a2\n");
    write(&w.tree.join("new.txt"), "new\n");
    let (tools, log) = logging_git(&w);
    checkpoint::take_after(&tools, &w.tree, &git_env(), WS, CheckpointKind::TurnEnd, "t", None)
        .await
        .expect("a checkpoint");
    let log = std::fs::read_to_string(&log).expect("the log");
    let info = w.git_dir().join("info");
    let mut seen = 0;
    let files = log
        .lines()
        .filter_map(|line| line.strip_prefix("INDEX=").or_else(|| line.strip_prefix("SPEC=")))
        .filter(|file| !file.is_empty());
    for file in files {
        seen += 1;
        assert!(Path::new(file).starts_with(&info), "{file} is not in {}", info.display());
    }
    assert!(seen >= 3, "the index and both lists: {log}");
}

/// Finding 2: a `commit-graph` that names another tree for a checkpoint
/// commit does not make the check hash that tree.
#[tokio::test]
async fn e62_a_forged_commit_graph_does_not_fool_the_check() {
    let w = World::new();
    let intact_tree = said(&w.tree, &["rev-parse", "HEAD^{tree}"]);
    write(&w.tree.join("src/a.txt"), "only in the checkpoint\n");
    let taken = w.take(None).await.expect("a checkpoint");
    let tree = said(&w.tree, &["rev-parse", &format!("{}^{{tree}}", taken.commit_id)]);
    let blob = said(&w.tree, &["rev-parse", &format!("{}:src/a.txt", taken.commit_id)]);
    // The graph says that the checkpoint has the tree of HEAD, whose objects
    // are all there; the blob of the checkpoint is gone.
    git(&w.top.join("main"), &["commit-graph", "write", "--reachable"]);
    let graph = w.common().join("objects/info/commit-graph");
    let mut bytes = std::fs::read(&graph).expect("the graph");
    let (from, to) = (hex(&tree), hex(&intact_tree));
    let at = bytes
        .windows(from.len())
        .position(|window| window == from.as_slice())
        .expect("the tree in the graph");
    bytes[at..at + to.len()].copy_from_slice(&to);
    std::fs::remove_file(&graph).expect("remove");
    std::fs::write(&graph, &bytes).expect("forge");
    w.remove_object(&blob);
    let error = checkpoint::check_objects(
        &w.tools,
        &w.tree,
        &git_env(),
        taken.n,
        &taken.commit_id,
        std::time::Duration::from_secs(60),
    )
    .await
    .expect_err("the blob of the checkpoint is gone");
    assert_eq!(error.code, ErrorCode::FailedPrecondition, "{}", error.message);
}

fn hex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).expect("hex"))
        .collect()
}

/// Finding 6: the newest row whose commit is gone does not stop the next
/// checkpoint.
#[tokio::test]
async fn e62_a_gone_commit_of_the_newest_row_does_not_stop_the_next_checkpoint() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let first = w.take(None).await.expect("checkpoint 1");
    w.remove_object(&first.commit_id);
    write(&w.tree.join("src/a.txt"), "a3\n");
    let next = w.take(Some((first.n, &first.commit_id))).await.expect("checkpoint 2");
    assert_eq!(next.n, first.n + 1);
    assert!(next.made);
}

/// Finding 7: a ref planted below the next number (as `packed-refs` can
/// hold it) does not stop a checkpoint, and the repair deletes names that
/// are not the engine's, but keeps `index-<n>`.
#[tokio::test]
async fn e62_a_planted_ref_in_the_way_does_not_stop_a_checkpoint() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let first = w.take(None).await.expect("checkpoint 1");
    let planted = format!("refs/bastion/cp/{WS}/{}/x", first.n + 1);
    git(&w.tree, &["update-ref", &planted, &first.commit_id]);
    git(&w.tree, &["pack-refs", "--all"]);
    write(&w.tree.join("src/a.txt"), "a3\n");
    let next = w.take(Some((first.n, &first.commit_id))).await.expect("checkpoint 2");
    assert_eq!(next.n, first.n + 1);
    assert_eq!(said(&w.tree, &["for-each-ref", "--format=%(refname)", &planted]), "");

    let odd = format!("refs/bastion/cp/{WS}/0{}", first.n);
    let index = format!("refs/bastion/cp/{WS}/index-{}", first.n);
    git(&w.tree, &["update-ref", &odd, &first.commit_id]);
    git(&w.tree, &["update-ref", &index, &first.commit_id]);
    let rows = [(first.n, first.commit_id.clone()), (next.n, next.commit_id.clone())];
    let repairs = checkpoint::repair_refs(&w.tools, &w.tree, &git_env(), WS, &rows)
        .await
        .expect("the repair");
    assert_eq!(repairs.len(), 1, "{repairs:?}");
    assert_eq!(said(&w.tree, &["for-each-ref", "--format=%(refname)", &odd]), "");
    assert_eq!(said(&w.tree, &["for-each-ref", "--format=%(refname)", &index]), index);
}

/// Finding 7, for an archive: a ref planted below `index-<n>` does not stop
/// `keep_index`.
#[tokio::test]
async fn e62_a_planted_ref_in_the_way_does_not_stop_keep_index() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "staged\n");
    git(&w.tree, &["add", "src/a.txt"]);
    let first = w.take(None).await.expect("checkpoint 1");
    let planted = format!("refs/bastion/cp/{WS}/index-{}/x", first.n);
    git(&w.tree, &["update-ref", &planted, &first.commit_id]);
    git(&w.tree, &["pack-refs", "--all"]);
    checkpoint::keep_index(&w.tools, &w.tree, &git_env(), WS, first.n)
        .await
        .expect("the index is kept");
    let kept = said(&w.tree, &["rev-parse", &format!("refs/bastion/cp/{WS}/index-{}^{{tree}}", first.n)]);
    assert_eq!(kept, said(&w.tree, &["write-tree"]));
}

/// Finding 11: the repair reads every ref, also past the output limit of a
/// tool (64 KiB, about 670 refs).
#[tokio::test]
async fn e62_the_repair_reads_every_ref_of_a_long_list() {
    let w = World::new();
    write(&w.tree.join("src/a.txt"), "a2\n");
    let first = w.take(None).await.expect("checkpoint 1");
    let count = 800u32;
    let mut input = String::new();
    for n in 2..=count {
        input.push_str(&format!("create refs/bastion/cp/{WS}/{n} {}\n", first.commit_id));
    }
    let mut child = std::process::Command::new("git")
        .args(["update-ref", "--stdin"])
        .current_dir(&w.tree)
        .envs(git_env())
        .stdin(std::process::Stdio::piped())
        .spawn()
        .expect("git");
    std::io::Write::write_all(&mut child.stdin.take().expect("stdin"), input.as_bytes()).expect("input");
    assert!(child.wait().expect("git ends").success());
    let rows: Vec<(u32, String)> = (1..=count).map(|n| (n, first.commit_id.clone())).collect();
    let repairs = checkpoint::repair_refs(&w.tools, &w.tree, &git_env(), WS, &rows)
        .await
        .expect("the repair");
    assert_eq!(repairs, Vec::<String>::new());
}
