//! Acceptance tests of card E2201: the lines each workspace adds and
//! removes (CONTRACTS-22.md section 3.2 rule 6), read through the `git:`
//! stream and the `host` snapshot of a whole engine.
//!
//! A subscription runs a look at once, so a test needs no wait for the next
//! `GIT_STATE_INTERVAL`. Protocol 1 is in `net/src/version.rs`.

mod common;

use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, repo, write};
use pitwall_protocol::pb;
use pitwall_term::registry::Upper;

/// A look of now, through a subscription, as an app gets it.
async fn look(w: &EngineWorld, workspace_id: &str) -> pb::GitState {
    let states = Upper::watch_git(&w.engine, workspace_id.to_string()).await.expect("subscribe");
    states.borrow().clone()
}

fn lines(state: &pb::GitState) -> (Option<u32>, Option<u32>) {
    (state.lines_added, state.lines_removed)
}

/// The warnings of the engine from every thread: the loops of the engine
/// look beside the test, and their log counts as much as the test's own.
/// One subscriber for this whole test binary.
#[derive(Clone, Default)]
struct Warnings(Arc<Mutex<Vec<String>>>);

impl Warnings {
    fn all() -> Warnings {
        static ALL: OnceLock<Warnings> = OnceLock::new();
        ALL.get_or_init(|| {
            let warnings = Warnings::default();
            tracing::subscriber::set_global_default(warnings.clone()).expect("the only subscriber of this test binary");
            warnings
        })
        .clone()
    }

    /// The warnings that the git state of the workspace could not be read.
    fn failed_looks(&self, workspace_id: &str) -> Vec<String> {
        let lines = self.0.lock().expect("lock");
        lines
            .iter()
            .filter(|line| line.contains(workspace_id) && line.contains("could not be read"))
            .cloned()
            .collect()
    }
}

struct Text(String);

impl tracing::field::Visit for Text {
    fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
        self.0.push_str(&format!(" {}={value:?}", field.name()));
    }
}

impl tracing::Subscriber for Warnings {
    fn enabled(&self, _metadata: &tracing::Metadata<'_>) -> bool {
        true
    }
    fn new_span(&self, _span: &tracing::span::Attributes<'_>) -> tracing::span::Id {
        tracing::span::Id::from_u64(1)
    }
    fn record(&self, _span: &tracing::span::Id, _values: &tracing::span::Record<'_>) {}
    fn record_follows_from(&self, _span: &tracing::span::Id, _follows: &tracing::span::Id) {}
    fn event(&self, event: &tracing::Event<'_>) {
        if *event.metadata().level() == tracing::Level::WARN {
            let mut text = Text(String::new());
            event.record(&mut text);
            self.0.lock().expect("lock").push(text.0);
        }
    }
    fn enter(&self, _span: &tracing::span::Id) {}
    fn exit(&self, _span: &tracing::span::Id) {}
}

/// Waits until the progress of the workspace in the `host` snapshot has
/// `want` as its lines.
async fn progress_lines(w: &EngineWorld, workspace_id: &str, want: (Option<u32>, Option<u32>)) {
    let deadline = tokio::time::Instant::now() + PATIENCE;
    loop {
        let progress = w
            .registry
            .subscribe_host()
            .snapshot
            .workspace_progress
            .into_iter()
            .find(|progress| progress.workspace_id == workspace_id);
        if progress
            .as_ref()
            .is_some_and(|progress| (progress.lines_added, progress.lines_removed) == want)
        {
            return;
        }
        assert!(tokio::time::Instant::now() < deadline, "never {want:?}: {progress:?}");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

/// Rule 1: the commits of the branch and the changes not committed, staged
/// or not, against `origin/<base>`; an untracked file counts no line. The
/// progress of the workspace carries the same two numbers (rule 4).
#[tokio::test(flavor = "multi_thread")]
async fn e2201_a_branch_with_commits_and_uncommitted_changes_gives_the_sum() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let id = w.workspace(&project.project_id).await.workspace_id;
    let folder = w.folder(&id);
    // A commit of the branch: +3.
    write(&folder.join("one.txt"), "a\nb\nc\n");
    git(&folder, &["add", "one.txt"]);
    git(&folder, &["commit", "-q", "-m", "one"]);
    // Not committed: README "# test" becomes two lines (+2 -1), and a new
    // file is staged (+1).
    write(&folder.join("README.md"), "# changed\nmore\n");
    write(&folder.join("two.txt"), "two\n");
    git(&folder, &["add", "two.txt"]);
    // Untracked: nothing.
    write(&folder.join("notes.txt"), "x\ny\nz\nw\n");

    let state = look(&w, &id).await;
    assert_eq!(lines(&state), (Some(6), Some(1)), "{state:?}");
    progress_lines(&w, &id, (Some(6), Some(1))).await;
    w.registry.shutdown().await;
}

/// A clean branch at its base: 0 and 0, set, not unset.
#[tokio::test(flavor = "multi_thread")]
async fn e2201_a_clean_branch_at_its_base_gives_0_and_0() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let id = w.workspace(&project.project_id).await.workspace_id;
    let state = look(&w, &id).await;
    assert_eq!(lines(&state), (Some(0), Some(0)), "{state:?}");
    progress_lines(&w, &id, (Some(0), Some(0))).await;
    w.registry.shutdown().await;
}

/// A binary file counts no line, committed or not; the text beside it does.
#[tokio::test(flavor = "multi_thread")]
async fn e2201_a_binary_file_counts_nothing() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let id = w.workspace(&project.project_id).await.workspace_id;
    let folder = w.folder(&id);
    std::fs::write(folder.join("logo.png"), [0x89, b'P', b'N', b'G', 0, 1, 2, 0, b'\n', 3]).expect("write");
    write(&folder.join("one.txt"), "a\nb\n");
    git(&folder, &["add", "logo.png", "one.txt"]);
    git(&folder, &["commit", "-q", "-m", "logo"]);
    std::fs::write(folder.join("logo.png"), [0x89, b'P', b'N', b'G', 0, 9, 9, 0, b'\n', 4, b'\n']).expect("write");
    std::fs::write(folder.join("data.bin"), [0u8, 1, 0, b'\n', 2]).expect("write");
    git(&folder, &["add", "data.bin"]);

    let state = look(&w, &id).await;
    assert_eq!(lines(&state), (Some(2), Some(0)), "{state:?}");
    w.registry.shutdown().await;
}

/// Rule 3: no merge base (a branch with a history of its own) leaves both
/// unset, and the state still comes with its other counts. The cause is
/// logged once, not at each look, though the count of files works in the
/// same look. Back on a branch of the base, they are counted again, and
/// the same failure after that is said again.
#[tokio::test(flavor = "multi_thread")]
async fn e2201_no_merge_base_leaves_them_unset() {
    let warnings = Warnings::all();
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let folder = w.folder(&id);
    git(&folder, &["checkout", "-q", "--orphan", "lone"]);
    git(&folder, &["commit", "-q", "-m", "lone"]);
    write(&folder.join("notes.txt"), "a note\n");

    for _ in 0..3 {
        let state = look(&w, &id).await;
        assert_eq!(lines(&state), (None, None), "{state:?}");
        assert!(state.uncommitted > 0, "the files are still counted: {state:?}");
    }
    progress_lines(&w, &id, (None, None)).await;
    let logged = warnings.failed_looks(&id);
    assert_eq!(logged.len(), 1, "{logged:?}");
    assert!(logged[0].contains("no merge base"), "{logged:?}");

    git(&folder, &["checkout", "-q", &workspace.branch]);
    let state = look(&w, &id).await;
    assert_eq!(lines(&state), (Some(0), Some(0)), "{state:?}");
    progress_lines(&w, &id, (Some(0), Some(0))).await;

    git(&folder, &["checkout", "-q", "lone"]);
    for _ in 0..2 {
        assert_eq!(lines(&look(&w, &id).await), (None, None));
    }
    assert_eq!(warnings.failed_looks(&id).len(), 2, "{:?}", warnings.failed_looks(&id));
    w.registry.shutdown().await;
}

/// A criss-cross history: the base merged the branch and the branch merged
/// the base, so they have two best merge bases, which `--merge-base`
/// refuses. The lines are still counted, against one of them (review of
/// 28 Nov).
#[tokio::test(flavor = "multi_thread")]
async fn e2201_a_criss_cross_history_is_still_counted() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let id = w.workspace(&project.project_id).await.workspace_id;
    let folder = w.folder(&id);
    // b1 on the branch, m1 on the base, then each merges the other.
    write(&folder.join("one.txt"), "a\nb\nc\n");
    git(&folder, &["add", "one.txt"]);
    git(&folder, &["commit", "-q", "-m", "b1"]);
    let b1 = rev(&folder, "HEAD");
    let tree = rev(&folder, "main^{tree}");
    let m1 = out(&folder, &["commit-tree", &tree, "-p", "main", "-m", "m1"]);
    git(&folder, &["update-ref", "refs/heads/main", &m1]);
    git(&folder, &["merge", "-q", "--no-edit", &m1]);
    let m1_tree = rev(&folder, &format!("{m1}^{{tree}}"));
    let m2 = out(&folder, &["commit-tree", &m1_tree, "-p", &m1, "-p", &b1, "-m", "m2"]);
    // The base as the engine reads it: the local branch, and origin's when the project has one.
    git(&folder, &["update-ref", "refs/heads/main", &m2]);
    git(&folder, &["update-ref", "refs/remotes/origin/main", &m2]);
    let bases = out(&folder, &["merge-base", "--all", "HEAD", "main"]);
    assert_eq!(bases.lines().count(), 2, "two best merge bases: {bases}");
    // Not committed: one line more.
    write(&folder.join("two.txt"), "two\n");
    git(&folder, &["add", "two.txt"]);

    let state = look(&w, &id).await;
    let (added, removed) = lines(&state);
    assert!(added.is_some() && removed.is_some(), "counted: {state:?}");
    assert!(added.unwrap_or(0) >= 1, "the staged line at least: {state:?}");
    w.registry.shutdown().await;
}

/// What git prints for `args`, trimmed.
fn out(folder: &std::path::Path, args: &[&str]) -> String {
    let output = std::process::Command::new("git")
        .args(args)
        .current_dir(folder)
        .output()
        .expect("git runs");
    assert!(output.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&output.stderr));
    String::from_utf8_lossy(&output.stdout).trim().to_string()
}

fn rev(folder: &std::path::Path, name: &str) -> String {
    out(folder, &["rev-parse", name])
}

/// Rule 1 with no origin: the merge base with the local base branch.
#[tokio::test(flavor = "multi_thread")]
async fn e2201_with_no_origin_the_local_base_is_the_base() {
    let w = EngineWorld::new("exit 1").await;
    let main = w.main("solo");
    repo(&main);
    let project = w.open(&main).await;
    assert!(project.origin_url.is_empty(), "{project:?}");
    let id = w.workspace(&project.project_id).await.workspace_id;
    let folder = w.folder(&id);
    write(&folder.join("one.txt"), "a\nb\n");
    git(&folder, &["add", "one.txt"]);
    git(&folder, &["commit", "-q", "-m", "one"]);
    write(&folder.join("README.md"), "");

    let state = look(&w, &id).await;
    assert!(state.no_origin, "{state:?}");
    assert_eq!(lines(&state), (Some(2), Some(1)), "{state:?}");
    w.registry.shutdown().await;
}
