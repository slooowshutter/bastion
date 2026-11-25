//! Acceptance tests of card E1601: nothing waits in silence
//! (CONTRACTS-16.md 2.2). Before git runs for a diff or for the checkpoint
//! of a prompt, the engine looks at the worktree folder and at the git
//! folder of the main clone; a look that fails ends the command at once
//! with its text and starts no git process. A git command that fails gives
//! its cause to the app, with no path of the host.
//!
//! The folder that the engine may not read is a folder of mode 000: the
//! look then fails as when macOS refuses the grant. A look that macOS holds
//! back with no answer is the look's own wait (`FOLDER_ACCESS_WAIT`),
//! tested with a look that never answers in `engine.rs` (CONTRACTS-2.md
//! 5.3b): its table and its looks are private there.
//!
//! The engine's git is a stand-in that writes each call into `calls`, that
//! holds each `ls-files` of a worktree tree (it has an index of its own,
//! `GIT_INDEX_FILE`) while the file `hold` is there, and writes `held`
//! meanwhile: so a diff holds the line of the workspace, as a checkpoint
//! whose git waits for macOS. It fails a command with the argument named
//! in `fail-on`, with the text of `said` on stderr.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use common::codex_world::{CodexWorld, notices};
use common::engine_world::{EngineWorld, PATIENCE};
use common::write;
use pitwall_core::limits::FOLDER_ACCESS_WAIT;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_term::registry::Upper;

/// The text of a look that macOS refuses (CONTRACTS-2.md 5.3b).
const REFUSED: &str =
    "macOS does not let the engine read this folder. On the host: System Settings > Privacy & Security > Files and Folders, allow pitwalld";

/// The most a command may take when its look fails (2.2 rule 4).
fn at_once() -> Duration {
    FOLDER_ACCESS_WAIT + Duration::from_secs(1)
}

/// The stand-in git of the module doc, in the folder `git-bin` of the
/// world, in the place of the one of `EngineWorld::new_with`.
struct Git {
    here: PathBuf,
}

impl Git {
    fn install(top: &Path) -> Git {
        let here = top.join("git-bin");
        let real = ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed");
        let script = format!(
            "#!/bin/sh\nhere='{here}'\necho \"$*\" >> \"$here/calls\"\nfor arg in \"$@\"; do\n  if [ \"$arg\" = ls-files ] && [ -n \"$GIT_INDEX_FILE\" ]; then\n    while [ -e \"$here/hold\" ]; do : > \"$here/held\"; /bin/sleep 0.05; done\n    break\n  fi\ndone\nif [ -e \"$here/fail-on\" ]; then\n  for arg in \"$@\"; do\n    if [ \"$arg\" = \"$(/bin/cat \"$here/fail-on\")\" ]; then /bin/cat \"$here/said\" >&2; exit 128; fi\n  done\nfi\nexec '{real}' \"$@\"\n",
            here = here.display(),
            real = real.display()
        );
        write(&here.join("git"), &script);
        std::fs::set_permissions(here.join("git"), std::fs::Permissions::from_mode(0o755)).expect("mode");
        Git { here }
    }

    /// Every git command that the engine started so far.
    fn calls(&self) -> Vec<String> {
        std::fs::read_to_string(self.here.join("calls"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// Each command with the argument `argument` fails and prints `said`.
    fn fail(&self, argument: &str, said: &str) {
        write(&self.here.join("fail-on"), argument);
        write(&self.here.join("said"), said);
    }

    fn mend(&self) {
        let _ = std::fs::remove_file(self.here.join("fail-on"));
    }

    fn hold(&self, on: bool) {
        match on {
            true => write(&self.here.join("hold"), "1"),
            false => {
                let _ = std::fs::remove_file(self.here.join("hold"));
            }
        }
    }

    async fn held(&self) {
        let deadline = Instant::now() + PATIENCE;
        while !self.here.join("held").exists() {
            assert!(Instant::now() < deadline, "no ls-files waited: {:?}", self.calls());
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    }
}

/// A folder that the engine may not read, as when macOS refuses it, until
/// the drop.
struct Refused {
    folder: PathBuf,
    mode: u32,
}

impl Refused {
    fn new(folder: &Path) -> Refused {
        let mode = std::fs::metadata(folder).expect("the folder").permissions().mode();
        std::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o000)).expect("mode 000");
        Refused {
            folder: folder.to_path_buf(),
            mode,
        }
    }
}

impl Drop for Refused {
    fn drop(&mut self) {
        let _ = std::fs::set_permissions(&self.folder, std::fs::Permissions::from_mode(self.mode));
    }
}

/// A diff of the workspace in a task of its own, whose git waits in the
/// worktree tree while `hold` is there: it holds the line of the workspace.
async fn held_diff(engine: &pitwall_work::engine::Engine, git_bin: &Git, workspace_id: &str) -> tokio::task::JoinHandle<pb::CommandResult> {
    git_bin.hold(true);
    let (engine, workspace_id) = (engine.clone(), workspace_id.to_string());
    let task = tokio::spawn(async move {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(diff_body(&workspace_id)),
        };
        engine.execute(command, true).await
    });
    git_bin.held().await;
    task
}

fn diff_body(workspace_id: &str) -> Body {
    Body::DiffWorkspace(pb::DiffWorkspace {
        workspace_id: workspace_id.into(),
    })
}

/// No path of the temp root of the world, in any form, in a text.
fn no_path(text: &str, top: &Path) {
    let top = top.to_string_lossy();
    assert!(!text.contains(top.as_ref()), "a path of the host: {text}");
    assert!(!text.contains("/tmp/") && !text.contains("/private/"), "a path of the host: {text}");
}

// ---------------------------------------------------------------- the diff

#[tokio::test(flavor = "multi_thread")]
async fn e1601_a_look_that_fails_ends_the_diff_at_once_with_its_text_and_runs_no_git() {
    let w = EngineWorld::new_with("exit 1", true).await;
    let git_bin = Git::install(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let folder = w.folder(id.as_str());
    write(&folder.join("new.txt"), "new\n");
    let Ok(Outcome::Diff(before)) = w.run(diff_body(&id)).await else {
        panic!("a diff that works");
    };
    assert_eq!(before.files.len(), 1, "{before:?}");

    // A checkpoint or a diff holds the line of the workspace: its git
    // waits, as one that waits for macOS.
    let first = held_diff(&w.engine, &git_bin, &id).await;

    // The git folder of the main clone, then the worktree folder: each
    // look that fails ends the diff at once with its text, though the line
    // is held, and starts no git process.
    for refused in [w.main("alpha").join(".git"), folder.clone()] {
        let calls = git_bin.calls();
        let refusal = Refused::new(&refused);
        let error = tokio::time::timeout(at_once(), w.run(diff_body(&id)))
            .await
            .expect("the diff ends at once, though the line is held")
            .expect_err("the look fails");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{refused:?}");
        assert_eq!(error.message, REFUSED, "{refused:?}");
        no_path(&error.message, &w.top);
        assert_eq!(git_bin.calls(), calls, "no git process for {refused:?}");
        drop(refusal);
    }

    // The diff that waited goes on, and a diff that works is unchanged.
    git_bin.hold(false);
    let held = first.await.expect("the first diff").result.expect("a result");
    assert_eq!(held, Outcome::Diff(before.clone()));
    let Ok(Outcome::Diff(after)) = w.run(diff_body(&id)).await else {
        panic!("a diff that works");
    };
    assert_eq!(after, before);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1601_a_git_that_fails_gives_the_diff_its_cause_with_no_path_of_the_host() {
    let w = EngineWorld::new_with("exit 1", true).await;
    let git_bin = Git::install(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let folder = w.folder(id.as_str());
    let home = w.top.join("home");
    write(&folder.join("new.txt"), "new\n");

    // Each step of the diff: the worktree tree, the merge base and the
    // diff itself. Git prints a warning, then its cause with a path in the
    // worktree and one in the home folder, then a blank line.
    let said = format!(
        "warning: the first line\nfatal: cannot read '{}/new.txt' near {}/Code/alpha/.git/worktrees/{id}\n\n",
        folder.display(),
        home.display()
    );
    let told = format!("git could not make the diff: fatal: cannot read 'the workspace/new.txt' near ~/Code/alpha/.git/worktrees/{id}");
    for step in ["write-tree", "merge-base", "--raw"] {
        git_bin.fail(step, &said);
        let error = w.run(diff_body(&id)).await.expect_err("git fails");
        assert_eq!(error.code, ErrorCode::ToolFailed as i32, "{step}");
        assert_eq!(error.message, told, "{step}");
        no_path(&error.message, &w.top);
    }

    // A long cause is cut to 300 bytes at a character boundary.
    let long = format!("fatal: {}", "\u{e9}".repeat(400));
    git_bin.fail("--raw", &format!("{long}\n"));
    let error = w.run(diff_body(&id)).await.expect_err("git fails");
    let cause = error
        .message
        .strip_prefix("git could not make the diff: ")
        .expect("the cause after the text");
    assert_eq!(cause.len(), 299, "\"fatal: \" and 146 of the 2-byte characters");
    assert!(long.starts_with(cause));

    // Nothing that git printed: the text alone.
    git_bin.fail("--raw", "");
    let error = w.run(diff_body(&id)).await.expect_err("git fails");
    assert_eq!(error.message, "git could not make the diff");

    git_bin.mend();
    assert!(matches!(w.run(diff_body(&id)).await, Ok(Outcome::Diff(_))));
    assert_eq!(w.tmp_files(), [""; 0], "no file left in state/tmp");
    w.registry.shutdown().await;
}

// ------------------------------------------------- the checkpoint of a prompt

/// An engine with the stand-in git, a git project `demo` with one
/// workspace, and a Codex chat whose agent is the scripted stand-in.
async fn chat_world() -> (CodexWorld, Git, String) {
    let c = CodexWorld::new_on(EngineWorld::new_with("exit 1", true).await, "text", &[]).await;
    let git_bin = Git::install(&c.w.top);
    // A mode of the stand-in with no wait and no error: each turn ends.
    c.set("mode", "e1601");
    let chat = c.chat().await;
    (c, git_bin, chat.chat_id)
}

fn warnings(events: &[pb::AgentEvent]) -> Vec<String> {
    notices(events)
        .into_iter()
        .filter(|notice| notice.level() == pb::NoticeLevel::Warning)
        .map(|notice| notice.text)
        .collect()
}

fn checkpoints(events: &[pb::AgentEvent]) -> Vec<pb::CheckpointKind> {
    events
        .iter()
        .filter_map(|event| match &event.body {
            Some(EventBody::Checkpoint(checkpoint)) if !checkpoint.restored => Some(checkpoint.kind()),
            _ => None,
        })
        .collect()
}

fn completed(events: &[pb::AgentEvent]) -> Vec<pb::TurnStatus> {
    events
        .iter()
        .filter_map(common::codex_world::turn_completed)
        .map(pb::TurnCompleted::status)
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e1601_a_look_that_fails_before_a_prompt_is_the_notice_runs_no_git_and_the_prompt_goes_on() {
    let (c, git_bin, chat_id) = chat_world().await;

    // A checkpoint that works is unchanged: both, and no notice.
    c.send(&chat_id, "one").await;
    c.turns(&chat_id, 1).await;
    let made = c
        .wait(&chat_id, "the checkpoints of turn 1", |events| checkpoints(events).len() == 2)
        .await;
    assert_eq!(checkpoints(&made), [pb::CheckpointKind::BeforePrompt, pb::CheckpointKind::TurnEnd]);
    assert_eq!(warnings(&made), [""; 0]);

    // A diff holds the line of the workspace, and the git folder of the
    // main clone may not be read.
    let first = held_diff(&c.w.engine, &git_bin, &c.workspace.workspace_id).await;
    let refusal = Refused::new(&c.w.main("demo").join(".git"));
    let calls = git_bin.calls();
    let begun = Instant::now();
    c.send(&chat_id, "two").await;
    let events = c
        .wait(&chat_id, "the notice before the prompt", |events| !warnings(events).is_empty())
        .await;
    assert!(begun.elapsed() < at_once(), "{:?}", begun.elapsed());
    assert_eq!(
        warnings(&events)[0],
        format!("The checkpoint before this prompt could not be made: {REFUSED}")
    );
    let events = c
        .wait(&chat_id, "turn 2 and its notices", |events| {
            completed(events).len() == 2 && warnings(events).len() == 2
        })
        .await;
    assert_eq!(
        warnings(&events),
        [
            format!("The checkpoint before this prompt could not be made: {REFUSED}"),
            format!("The checkpoint at the end of this turn could not be made: {REFUSED}"),
        ]
    );
    assert_eq!(
        completed(&events),
        [pb::TurnStatus::Completed, pb::TurnStatus::Completed],
        "the prompt is delivered"
    );
    assert_eq!(checkpoints(&events).len(), 2, "no checkpoint of turn 2");
    // A checkpoint begins with `rev-parse` (`commit_of` of `HEAD`). The
    // listing of the places of the agent before a prompt (CONTRACTS-5.md
    // 5.10) runs `ls-files`, which is not this card's.
    let after: Vec<String> = git_bin.calls().split_off(calls.len());
    let others: Vec<&String> = after.iter().filter(|call| !call.contains("ls-files")).collect();
    assert_eq!(others, [""; 0], "no git process of a checkpoint");
    for text in warnings(&events) {
        no_path(&text, &c.w.top);
    }
    // The diff that waited goes on.
    drop(refusal);
    git_bin.hold(false);
    let held = first.await.expect("the diff").result;
    assert!(matches!(held, Some(Outcome::Diff(_))), "{held:?}");
    c.w.engine.stop_agents().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1601_a_git_that_fails_in_a_checkpoint_gives_the_notice_its_cause() {
    let (c, git_bin, chat_id) = chat_world().await;
    let folder = c.folder();
    let home = c.w.top.join("home");
    let id = c.workspace.workspace_id.clone();
    git_bin.fail(
        "write-tree",
        &format!(
            "error: one\nfatal: unable to write '{}/.context' with {}/Code/demo/.git/worktrees/{id}/index\n",
            folder.display(),
            home.display()
        ),
    );
    c.send(&chat_id, "one").await;
    let events = c
        .wait(&chat_id, "turn 1 and its notices", |events| {
            completed(events).len() == 1 && warnings(events).len() == 2
        })
        .await;
    let cause = format!("fatal: unable to write 'the workspace/.context' with ~/Code/demo/.git/worktrees/{id}/index");
    assert_eq!(
        warnings(&events),
        [
            format!("The checkpoint before this prompt could not be made: {cause}"),
            format!("The checkpoint at the end of this turn could not be made: {cause}"),
        ]
    );
    assert_eq!(completed(&events), [pb::TurnStatus::Completed], "the prompt is delivered");
    for text in warnings(&events) {
        no_path(&text, &c.w.top);
    }

    // Git mended: the next checkpoints are made.
    git_bin.mend();
    c.send(&chat_id, "two").await;
    let events = c
        .wait(&chat_id, "the checkpoints of turn 2", |events| checkpoints(events).len() == 2)
        .await;
    assert_eq!(warnings(&events).len(), 2, "no new notice");
    c.w.engine.stop_agents().await;
}
