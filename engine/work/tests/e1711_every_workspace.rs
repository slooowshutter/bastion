//! Acceptance tests of card E1711: the git facts of every workspace
//! (CONTRACTS-17.md section 8).
//!
//! No test talks to GitHub. `gh` is a script that writes each of its runs
//! into `gh/calls` and answers from the files of the folder `gh`, as in
//! `e44_pulls.rs`; origin is a bare repository beside the main clone.
//! `latest`, `changes`, one loop for a workspace and its app, and the end of
//! a loop at an archive read the watch of the crate: their tests are in
//! `src/git_stream.rs`.

mod common;

use std::path::{Path, PathBuf};
use std::time::Duration;

use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, write};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::{ErrorCode, PullRequestState, WorkspaceState};
use pitwall_store::GitLoginRow;
use pitwall_term::registry::Upper;
use serde_json::json;

/// The script in the place of `gh`, as in `e44_pulls.rs`: each run adds one
/// line to `gh/calls`; `pr list` prints `gh/list.json`, `pr view` prints
/// `gh/view.json`.
const GH: &str = r#"dir="$(dirname "$0")/gh"
{ for a in "$@"; do printf '[%s]' "$a"; done; printf '\n'; } >> "$dir/calls"
case "$1-$2" in
  pr-list) cat "$dir/list.json" ;;
  pr-view) cat "$dir/view.json" ;;
  *) echo "unexpected: gh $*" >&2; exit 9 ;;
esac"#;

/// The answer of `gh pr view` of a branch whose review asks for changes and
/// that is behind its base.
const REVIEWED: &str = r#"{"statusCheckRollup":[
 {"__typename":"CheckRun","name":"test","workflowName":"CI","status":"COMPLETED","conclusion":"SUCCESS",
  "detailsUrl":"https://github.com/acme/app/actions/runs/1/job/2","startedAt":"2026-11-25T10:00:00Z","completedAt":"2026-11-25T10:03:00Z"}
],"mergeable":"MERGEABLE","reviewDecision":"CHANGES_REQUESTED","mergeStateStatus":"BEHIND"}"#;

/// The list of a round of the engine (one for the whole project).
const ROUND_LIST: &str = "[pr][list][--repo][acme/app][--state][all]";

/// The view of the round of the engine: the checks and the review in one run.
const VIEW: &str = "[--json][statusCheckRollup,mergeable,reviewDecision,mergeStateStatus]";

fn gh_folder(top: &Path) -> PathBuf {
    let gh = top.join("gh");
    std::fs::create_dir_all(&gh).expect("folder");
    write(&gh.join("list.json"), "[]");
    write(&gh.join("view.json"), r#"{"statusCheckRollup":[]}"#);
    write(&gh.join("calls"), "");
    gh
}

/// The runs of `gh` for pull requests (a start of the engine also asks
/// `gh auth status` of each login).
fn pr_calls(gh: &Path) -> Vec<String> {
    std::fs::read_to_string(gh.join("calls"))
        .expect("the calls")
        .lines()
        .filter(|line| line.starts_with("[pr]"))
        .map(str::to_string)
        .collect()
}

/// One entry of `gh pr list`.
fn listed(number: u32, branch: &str) -> serde_json::Value {
    json!({
        "number": number,
        "url": format!("https://github.com/acme/app/pull/{number}"),
        "state": "OPEN",
        "isDraft": false,
        "headRefName": branch,
        "isCrossRepository": false,
        "updatedAt": "2026-11-25T10:00:00Z",
    })
}

/// Makes the project one of GitHub for the engine, with a login for its
/// organization, as `on_github` of `e44_pulls.rs`. Git's remote stays the
/// bare repository of the test.
fn on_github(w: &EngineWorld, project: &pb::Project) {
    let store = w.store.lock().expect("lock");
    let mut row = store.project(&project.project_id).expect("read").expect("the project");
    row.origin_url = "git@github.com:acme/app.git".into();
    store.update_project(&row).expect("update");
    let login = GitLoginRow {
        git_login_id: new_id(),
        name: "work".into(),
        created_ms: 2_000,
    };
    store.insert_git_login(&login).expect("a login");
    let mut organization = store
        .organization(&project.organization_id)
        .expect("read")
        .expect("the organization");
    organization.git_login_id = login.git_login_id;
    store.update_organization(&organization).expect("update");
}

fn commit_in(folder: &Path, name: &str) {
    write(&folder.join(name), name);
    git(folder, &["add", name]);
    git(folder, &["commit", "-q", "-m", name]);
}

/// Waits until `done` holds.
async fn until(what: &str, done: impl Fn() -> bool) {
    let deadline = tokio::time::Instant::now() + PATIENCE;
    while !done() {
        assert!(tokio::time::Instant::now() < deadline, "never: {what}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// Waits for a state of the `git:` stream that `fine` accepts.
async fn state_where(states: &mut tokio::sync::watch::Receiver<pb::GitState>, fine: impl Fn(&pb::GitState) -> bool) -> pb::GitState {
    let deadline = tokio::time::Instant::now() + PATIENCE;
    loop {
        let state = states.borrow_and_update().clone();
        if fine(&state) {
            return state;
        }
        tokio::time::timeout_at(deadline, states.changed())
            .await
            .unwrap_or_else(|_| panic!("the git state never came: {state:?}"))
            .expect("the stream is open");
    }
}

/// 8.1 and 8.2: from its start, the engine reads the git facts of a
/// workspace that no app shows (its fetch, its pull request, the checks and
/// the review of that pull request), and not those of an archived one. The
/// first round after the start reads every READY workspace of the project,
/// and not only those whose loop had started. An app that subscribes then
/// gets that state at once, from the same loop.
#[tokio::test(flavor = "multi_thread")]
async fn e1711_from_its_start_the_engine_reads_the_git_facts_of_a_workspace_no_app_shows() {
    let mut w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let shown = w.workspace(&project.project_id).await;
    let quiet = w.workspace(&project.project_id).await;
    let archived = w.workspace(&project.project_id).await;
    let id = shown.workspace_id.clone();
    on_github(&w, &project);
    commit_in(&w.folder(&id), "one.txt");
    w.set_state(&archived.workspace_id, WorkspaceState::Archived);
    write(
        &gh.join("list.json"),
        &json!([listed(12, &shown.branch), listed(13, &archived.branch), listed(14, &quiet.branch)]).to_string(),
    );
    write(&gh.join("view.json"), REVIEWED);
    // Another clone pushes one commit to origin: only a fetch sees it.
    let other = w.top.join("other");
    git(
        &w.top,
        &[
            "clone",
            "-q",
            w.origin("alpha").to_str().expect("utf-8"),
            other.to_str().expect("utf-8"),
        ],
    );
    commit_in(&other, "theirs.txt");
    git(&other, &["push", "-q", "origin", "main"]);
    let theirs = git(&other, &["rev-parse", "HEAD"]).trim().to_string();

    // The next start of the engine. No app subscribes.
    w.restart(true).await;
    let main = w.main("alpha");
    let fetched = || git(&main, &["rev-parse", "origin/main"]).trim() == theirs;
    until("the engine fetches the project by itself", fetched).await;
    let view_of = |number: u32| format!("[pr][view][{number}][--repo][acme/app]{VIEW}");
    until("the engine reads the pull requests of the workspaces by itself", || {
        let calls = pr_calls(&gh);
        calls.contains(&view_of(12)) && calls.contains(&view_of(14))
    })
    .await;
    // Both in the first round: the calls up to the next round's list, if
    // a slow machine got that far. The archived workspace's branch is
    // never read.
    let calls = pr_calls(&gh);
    let rounds: Vec<usize> = (0..calls.len()).filter(|at| calls[*at].starts_with(ROUND_LIST)).collect();
    let first_round = &calls[rounds[0]..rounds.get(1).copied().unwrap_or(calls.len())];
    assert!(
        first_round.contains(&view_of(12)) && first_round.contains(&view_of(14)),
        "{calls:?}"
    );
    assert!(!calls.contains(&view_of(13)), "{calls:?}");

    // An app subscribes: the state of the engine's own loop.
    let mut states = Upper::watch_git(&w.engine, id.clone()).await.expect("subscribe");
    let state = state_where(&mut states, |state| state.pull_request.is_some()).await;
    assert!(state.fetched_ms > 0, "{state:?}");
    assert_eq!((state.behind, state.ahead, state.unpushed), (1, 1, 1));
    let pull_request = state.pull_request.expect("the pull request");
    assert_eq!(
        (pull_request.number, pull_request.state, pull_request.checks_passed),
        (12, PullRequestState::Open as i32, 1)
    );
    assert_eq!(
        (pull_request.review_decision.as_str(), pull_request.merge_state.as_str()),
        ("CHANGES_REQUESTED", "BEHIND")
    );
    // The archived one has no stream.
    let error = Upper::watch_git(&w.engine, archived.workspace_id.clone())
        .await
        .expect_err("an archived workspace");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);

    // A push: the command reads no review, and the stream keeps the one
    // of the round (`src/git_stream.rs` tests the rule itself).
    let pushed = w
        .engine
        .execute(
            pb::Command {
                command_id: new_id(),
                body: Some(Body::PushBranch(pb::PushBranch {
                    workspace_id: id.clone(),
                    force: false,
                })),
            },
            true,
        )
        .await;
    assert!(matches!(pushed.result, Some(Outcome::PullRequest(_))), "{pushed:?}");
    let state = state_where(&mut states, |state| state.unpushed == 0).await;
    let pull_request = state.pull_request.expect("the pull request");
    assert_eq!(pull_request.review_decision, "CHANGES_REQUESTED");
    w.registry.shutdown().await;
}
