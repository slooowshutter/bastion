//! Acceptance tests of card E44d: the merge, the details and the refresh of
//! the pull request of a workspace (CONTRACTS-6.md 5.7).
//!
//! No test talks to GitHub. `gh` is a script that writes each of its runs
//! into `gh/calls` and answers from the files of the folder `gh`, as in
//! `e44_pulls.rs`; origin is a bare repository beside the main clone.

mod common;

use std::path::{Path, PathBuf};

use bastion_core::limits::{PR_COMMENT_MAX_BYTES, PR_COMMENTS_MAX};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{CheckState, ErrorCode, MergeMethod, PullRequestState};
use bastion_store::GitLoginRow;
use bastion_term::registry::Upper;
use bastion_work::pulls::{
    BRANCH_UNREAD, MERGE_BLOCKED, MERGE_CHECKS, MERGE_CONFLICTS, MERGE_DRAFT, MERGE_NOT_PUSHED, MERGE_REFUSED, NO_ANSWER,
    NO_OPEN_PULL_REQUEST, NOT_LOGGED_IN, Place, merge_pull_request, read_pull_request, refresh_pull_request,
};
use bastion_work::tools::Tools;
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, git_env, repo, with_origin, write};
use serde_json::{Value, json};

/// The script in the place of `gh`.
///
/// - Each run adds one line to `gh/calls`: every argument in `[` `]`.
/// - `gh/pr-list.status` (and `pr-view`, `pr-merge`) makes that command
///   fail with that status, and print `gh/pr-list.stderr`.
/// - Else `pr list` prints `gh/list.json` and `pr view` prints
///   `gh/view.json`. `pr merge` prints nothing, and puts `gh/merged.json`
///   in the place of `gh/view.json` when it exists: the read back.
const GH: &str = r#"dir="$(dirname "$0")/gh"
{ for a in "$@"; do printf '[%s]' "$a"; done; printf '\n'; } >> "$dir/calls"
what="$1-$2"
if [ -e "$dir/$what.status" ]; then
  [ -e "$dir/$what.stderr" ] && cat "$dir/$what.stderr" >&2
  exit "$(cat "$dir/$what.status")"
fi
case "$what" in
  pr-list) cat "$dir/list.json" ;;
  pr-view) cat "$dir/view.json" ;;
  pr-merge) [ -e "$dir/merged.json" ] && cp "$dir/merged.json" "$dir/view.json"; true ;;
  *) echo "unexpected: gh $*" >&2; exit 9 ;;
esac"#;

const REPO: &str = "acme/app";
const BRANCH: &str = "caracas";

fn gh_folder(top: &Path) -> PathBuf {
    let gh = top.join("gh");
    std::fs::create_dir_all(&gh).expect("folder");
    write(&gh.join("list.json"), "[]");
    write(&gh.join("view.json"), r#"{"statusCheckRollup":[]}"#);
    write(&gh.join("calls"), "");
    gh
}

fn calls_in(gh: &Path) -> Vec<String> {
    std::fs::read_to_string(gh.join("calls"))
        .expect("the calls")
        .lines()
        .map(str::to_string)
        .collect()
}

fn fail(gh: &Path, what: &str, status: i32, stderr: &str) {
    write(&gh.join(format!("{what}.status")), &status.to_string());
    write(&gh.join(format!("{what}.stderr")), stderr);
}

/// One entry of `gh pr list`.
fn listed(number: u32, branch: &str, state: &str) -> Value {
    json!({"number": number, "url": format!("https://github.com/acme/app/pull/{number}"), "state": state,
           "isDraft": false, "headRefName": branch, "isCrossRepository": false, "updatedAt": "2026-12-05T10:00:00Z"})
}

/// What `gh pr view` prints of an open pull request that GitHub would merge.
fn mergeable(head: &str) -> Value {
    json!({
        "statusCheckRollup": [{"__typename": "CheckRun", "name": "test", "workflowName": "CI", "status": "COMPLETED",
                               "conclusion": "SUCCESS", "detailsUrl": "https://github.com/acme/app/actions/runs/1",
                               "startedAt": "2026-12-05T10:00:00Z"}],
        "mergeable": "MERGEABLE",
        "reviewDecision": "APPROVED",
        "mergeStateStatus": "CLEAN",
        "headRefOid": head,
    })
}

/// The read back after a merge.
fn merged_view() -> Value {
    json!({"number": 12, "url": "https://github.com/acme/app/pull/12", "state": "MERGED", "isDraft": false,
           "statusCheckRollup": [], "mergeable": "UNKNOWN", "reviewDecision": "APPROVED", "mergeStateStatus": "UNKNOWN"})
}

struct World {
    _dir: tempfile::TempDir,
    tools: Tools,
    /// The worktree, on the branch `caracas`, made from `origin/main`.
    ws: PathBuf,
    tmp: PathBuf,
    gh: PathBuf,
    env: Vec<(String, String)>,
}

impl World {
    fn new() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (main, origin, ws, tmp) = (top.join("main"), top.join("origin.git"), top.join("w"), top.join("tmp"));
        repo(&main);
        with_origin(&main, &origin);
        git(
            &main,
            &["worktree", "add", "-q", "-b", BRANCH, ws.to_str().expect("utf-8"), "origin/main"],
        );
        std::fs::create_dir_all(&tmp).expect("tmp");
        World {
            tools: common::tools(&top, GH),
            gh: gh_folder(&top),
            _dir: dir,
            ws,
            tmp,
            env: git_env(),
        }
    }

    fn place(&self) -> Place<'_> {
        Place {
            tools: &self.tools,
            worktree: &self.ws,
            env: &self.env,
            repo: REPO,
            branch: BRANCH,
            base_branch: "main",
            tmp: &self.tmp,
        }
    }

    /// One more commit on the branch. Gives its ID.
    fn commit(&self, name: &str) -> String {
        commit_in(&self.ws, name);
        git(&self.ws, &["rev-parse", "HEAD"]).trim().to_string()
    }

    /// An open pull request #12 of the branch, whose view is `view`.
    fn open_pr(&self, view: &Value) {
        write(&self.gh.join("list.json"), &json!([listed(12, BRANCH, "OPEN")]).to_string());
        write(&self.gh.join("view.json"), &view.to_string());
    }

    fn calls(&self) -> Vec<String> {
        calls_in(&self.gh)
    }

    fn merges(&self) -> Vec<String> {
        self.calls().into_iter().filter(|call| call.starts_with("[pr][merge]")).collect()
    }
}

fn commit_in(folder: &Path, name: &str) {
    write(&folder.join(name), name);
    git(folder, &["add", name]);
    git(folder, &["commit", "-q", "-m", name]);
}

fn refusal(error: &bastion_core::EngineError) -> (ErrorCode, &str) {
    (error.code, error.message.as_str())
}

// ------------------------------------------------------------ the merge

#[tokio::test]
async fn e44d_a_merge_runs_gh_with_the_method_and_the_head_of_the_branch() {
    for (method, flag) in [
        (MergeMethod::Merge, "--merge"),
        (MergeMethod::Squash, "--squash"),
        (MergeMethod::Rebase, "--rebase"),
    ] {
        let w = World::new();
        let head = w.commit("one.txt");
        w.open_pr(&mergeable(&head));
        write(&w.gh.join("merged.json"), &merged_view().to_string());

        let merged = merge_pull_request(w.place(), method as i32).await.expect("merged");
        assert_eq!(merged.number, 12);
        assert_eq!(merged.state, PullRequestState::Merged as i32);
        assert_eq!(merged.url, "https://github.com/acme/app/pull/12");
        assert_eq!((merged.review_decision.as_str(), merged.conflicts), ("APPROVED", false));

        let calls = w.calls();
        assert_eq!(calls.len(), 4, "{calls:?}");
        assert!(
            calls[0].starts_with("[pr][list][--repo][acme/app][--head][caracas][--state][open]"),
            "{}",
            calls[0]
        );
        assert_eq!(
            calls[1],
            "[pr][view][12][--repo][acme/app][--json][statusCheckRollup,mergeable,reviewDecision,mergeStateStatus,headRefOid]"
        );
        assert_eq!(
            calls[2],
            format!("[pr][merge][12][--repo][acme/app][{flag}][--match-head-commit={head}]")
        );
        assert!(
            calls[3].starts_with("[pr][view][12][--repo][acme/app][--json][number,url,state,"),
            "{}",
            calls[3]
        );
        for never in ["--admin", "--auto", "--delete-branch", "-d"] {
            assert!(!calls[2].contains(&format!("[{never}]")), "{never}");
        }
    }
}

#[tokio::test]
async fn e44d_a_merge_with_no_method_or_no_open_pull_request_runs_no_merge() {
    let w = World::new();
    let head = w.commit("one.txt");
    w.open_pr(&mergeable(&head));
    let error = merge_pull_request(w.place(), MergeMethod::Unspecified as i32)
        .await
        .expect_err("no method");
    assert_eq!(error.code, ErrorCode::InvalidArgument);
    let error = merge_pull_request(w.place(), 99).await.expect_err("an unknown method");
    assert_eq!(error.code, ErrorCode::InvalidArgument);
    assert_eq!(w.calls(), [""; 0], "nothing ran before the method was checked");

    // The list holds only a pull request of another branch.
    write(&w.gh.join("list.json"), &json!([listed(3, "lima", "OPEN")]).to_string());
    let error = merge_pull_request(w.place(), MergeMethod::Squash as i32).await.expect_err("none");
    assert_eq!(refusal(&error), (ErrorCode::FailedPrecondition, NO_OPEN_PULL_REQUEST));
    assert_eq!(w.merges(), [""; 0]);
}

#[tokio::test]
async fn e44d_a_merge_refuses_what_github_should_not_merge_yet() {
    let w = World::new();
    let head = w.commit("one.txt");
    let with = |change: &dyn Fn(&mut Value)| {
        let mut view = mergeable(&head);
        change(&mut view);
        view
    };
    let failed_check = json!([{"__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "FAILURE"}]);
    let running_check = json!([{"__typename": "StatusContext", "context": "ci/x", "state": "PENDING"}]);
    let cases: Vec<(&str, Value, &str)> = vec![
        ("conflicts", with(&|v| v["mergeable"] = json!("CONFLICTING")), MERGE_CONFLICTS),
        ("dirty", with(&|v| v["mergeStateStatus"] = json!("DIRTY")), MERGE_CONFLICTS),
        (
            "a failed check",
            with(&|v| v["statusCheckRollup"] = failed_check.clone()),
            MERGE_CHECKS,
        ),
        (
            "a running check",
            with(&|v| v["statusCheckRollup"] = running_check.clone()),
            MERGE_CHECKS,
        ),
        ("blocked", with(&|v| v["mergeStateStatus"] = json!("BLOCKED")), MERGE_BLOCKED),
        ("behind", with(&|v| v["mergeStateStatus"] = json!("BEHIND")), MERGE_BLOCKED),
        (
            "not computed yet",
            with(&|v| v["mergeStateStatus"] = json!("UNKNOWN")),
            MERGE_BLOCKED,
        ),
        ("no merge state", with(&|v| v["mergeStateStatus"] = json!("")), MERGE_BLOCKED),
        ("another head", with(&|v| v["headRefOid"] = json!("a".repeat(40))), MERGE_NOT_PUSHED),
    ];
    for (why, view, text) in cases {
        w.open_pr(&view);
        let error = merge_pull_request(w.place(), MergeMethod::Squash as i32).await.expect_err(why);
        assert_eq!(refusal(&error), (ErrorCode::FailedPrecondition, text), "{why}");
    }
    // A draft.
    let mut draft = listed(12, BRANCH, "OPEN");
    draft["isDraft"] = json!(true);
    write(&w.gh.join("list.json"), &json!([draft]).to_string());
    write(&w.gh.join("view.json"), &mergeable(&head).to_string());
    let error = merge_pull_request(w.place(), MergeMethod::Squash as i32)
        .await
        .expect_err("a draft");
    assert_eq!(refusal(&error), (ErrorCode::FailedPrecondition, MERGE_DRAFT));

    // GitHub has the branch as it was: a commit here is not pushed.
    w.open_pr(&mergeable(&head));
    w.commit("two.txt");
    let error = merge_pull_request(w.place(), MergeMethod::Squash as i32)
        .await
        .expect_err("not pushed");
    assert_eq!(refusal(&error), (ErrorCode::FailedPrecondition, MERGE_NOT_PUSHED));

    // A head that is no commit ID is GitHub's fault.
    w.open_pr(&with(&|v| v["headRefOid"] = json!("--exec=x")));
    let error = merge_pull_request(w.place(), MergeMethod::Squash as i32)
        .await
        .expect_err("a bad head");
    assert_eq!(error.code, ErrorCode::ToolFailed);

    assert_eq!(w.merges(), [""; 0], "gh never merged");
}

#[tokio::test]
async fn e44d_a_merge_with_no_branch_here_is_not_pushed_and_a_git_that_cannot_run_has_its_text() {
    let w = World::new();
    let head = w.commit("one.txt");
    w.open_pr(&mergeable(&head));
    let place = Place {
        branch: "lima",
        ..w.place()
    };
    write(&w.gh.join("list.json"), &json!([listed(12, "lima", "OPEN")]).to_string());
    let error = merge_pull_request(place, MergeMethod::Squash as i32)
        .await
        .expect_err("no such branch");
    assert_eq!(refusal(&error), (ErrorCode::FailedPrecondition, MERGE_NOT_PUSHED));

    let broken = Tools {
        git: w.ws.join("no-such-git"),
        ..w.tools.clone()
    };
    w.open_pr(&mergeable(&head));
    let error = merge_pull_request(
        Place {
            tools: &broken,
            ..w.place()
        },
        MergeMethod::Squash as i32,
    )
    .await
    .expect_err("no git");
    assert_eq!(refusal(&error), (ErrorCode::ToolFailed, BRANCH_UNREAD));
    assert_eq!(w.merges(), [""; 0]);
}

#[tokio::test]
async fn e44d_a_merge_that_github_refuses_has_a_fixed_text() {
    let w = World::new();
    let head = w.commit("one.txt");
    for (status, stderr, text) in [
        (
            1,
            "GraphQL: Head branch was modified. Review and try the merge again. /Users/ana/secret\n",
            MERGE_REFUSED,
        ),
        (
            1,
            "X Pull request acme/app#12 is not mergeable: the base branch policy prohibits the merge.\n",
            MERGE_REFUSED,
        ),
        (4, "To get started with GitHub CLI, please run:  gh auth login\n", NOT_LOGGED_IN),
        (1, "error connecting to api.github.com\n", NO_ANSWER),
    ] {
        w.open_pr(&mergeable(&head));
        fail(&w.gh, "pr-merge", status, stderr);
        let error = merge_pull_request(w.place(), MergeMethod::Merge as i32).await.expect_err("refused");
        assert_eq!(refusal(&error), (ErrorCode::ToolFailed, text), "{stderr}");
        assert!(!error.message.contains("/Users"));
    }
}

#[tokio::test]
async fn e44d_a_merge_whose_read_back_fails_answers_the_pull_request_merged() {
    let w = World::new();
    let head = w.commit("one.txt");
    w.open_pr(&mergeable(&head));
    write(&w.gh.join("merged.json"), "not json");
    let merged = merge_pull_request(w.place(), MergeMethod::Squash as i32).await.expect("merged");
    assert_eq!((merged.number, merged.state), (12, PullRequestState::Merged as i32));
    assert_eq!((merged.checks_passed, merged.review_decision.as_str()), (1, "APPROVED"));
    assert_eq!(merged.merge_state, "", "a merged pull request has no merge state");
    assert_eq!(w.merges().len(), 1);

    // A merge queue: GitHub took the merge and the pull request is still open.
    let w = World::new();
    let head = w.commit("one.txt");
    w.open_pr(&mergeable(&head));
    let mut queued = merged_view();
    queued["state"] = json!("OPEN");
    write(&w.gh.join("merged.json"), &queued.to_string());
    let answer = merge_pull_request(w.place(), MergeMethod::Squash as i32).await.expect("queued");
    assert_eq!(answer.state, PullRequestState::Open as i32);
}

// ---------------------------------------------------------- the details

fn details_view() -> Value {
    let comments: Vec<Value> = (1..=PR_COMMENTS_MAX + 2)
        .map(|n| {
            json!({"author": {"login": format!("user{n}")}, "body": format!("comment {n}"),
                   "createdAt": format!("2026-12-05T10:{:02}:00Z", n % 60),
                   "url": format!("https://github.com/acme/app/pull/12#issuecomment-{n}")})
        })
        .collect();
    json!({
        "title": "Merge from the app",
        "body": "## What\nA body in **Markdown**.",
        "comments": comments,
        "reviews": [
            {"author": {"login": "ana"}, "state": "CHANGES_REQUESTED", "body": "Please rename it.", "submittedAt": "2026-12-05T09:00:00Z"},
            {"author": {"login": "ana"}, "state": "APPROVED", "body": "", "submittedAt": "2026-12-05T11:00:00Z"},
            {"author": null, "state": "<b>NEW</b>", "body": "x".repeat(PR_COMMENT_MAX_BYTES + 10), "submittedAt": "yesterday"},
        ],
        "statusCheckRollup": [
            {"__typename": "CheckRun", "name": "test", "workflowName": "CI", "status": "COMPLETED", "conclusion": "FAILURE",
             "detailsUrl": "https://github.com/acme/app/actions/runs/2", "startedAt": "2026-12-05T10:00:00Z"},
            {"__typename": "StatusContext", "context": "deploy", "state": "PENDING", "targetUrl": "javascript:alert(1)"},
        ],
        "mergeable": "MERGEABLE",
        "reviewDecision": "APPROVED",
        "mergeStateStatus": "UNSTABLE",
    })
}

#[tokio::test]
async fn e44d_details_hold_the_body_the_comments_the_reviews_and_the_checks() {
    let w = World::new();
    write(
        &w.gh.join("list.json"),
        &json!([listed(9, BRANCH, "CLOSED"), listed(12, BRANCH, "OPEN"), listed(4, "lima", "OPEN")]).to_string(),
    );
    write(&w.gh.join("view.json"), &details_view().to_string());

    let details = read_pull_request(w.place()).await.expect("the details");
    let pull_request = details.pull_request.expect("the pull request");
    assert_eq!((pull_request.number, pull_request.state), (12, PullRequestState::Open as i32));
    assert_eq!(
        (pull_request.review_decision.as_str(), pull_request.merge_state.as_str()),
        ("APPROVED", "UNSTABLE")
    );
    assert_eq!((pull_request.checks_failed, pull_request.checks_pending), (1, 1));
    let names: Vec<(&str, i32, &str)> = pull_request
        .checks
        .iter()
        .map(|check| (check.name.as_str(), check.state, check.url.as_str()))
        .collect();
    assert_eq!(
        names,
        [
            ("CI / test", CheckState::Failed as i32, "https://github.com/acme/app/actions/runs/2"),
            ("deploy", CheckState::Pending as i32, ""),
        ]
    );
    assert_eq!(details.title, "Merge from the app");
    assert_eq!(details.body, "## What\nA body in **Markdown**.");

    // The newest comments, oldest first.
    assert!(details.cut);
    assert_eq!(details.comments.len(), PR_COMMENTS_MAX);
    assert_eq!(
        details.comments[0],
        pb::PullRequestComment {
            author: "user3".into(),
            body: "comment 3".into(),
            created_at: "2026-12-05T10:03:00Z".into(),
            url: "https://github.com/acme/app/pull/12#issuecomment-3".into(),
        }
    );
    assert_eq!(
        details.comments.last().map(|c| c.author.as_str()),
        Some(format!("user{}", PR_COMMENTS_MAX + 2).as_str())
    );

    // Each review with GitHub's word, and only GitHub's words.
    let reviews: Vec<(&str, &str, &str)> = details
        .reviews
        .iter()
        .map(|review| (review.author.as_str(), review.state.as_str(), review.submitted_at.as_str()))
        .collect();
    assert_eq!(
        reviews,
        [
            ("ana", "CHANGES_REQUESTED", "2026-12-05T09:00:00Z"),
            ("ana", "APPROVED", "2026-12-05T11:00:00Z"),
            ("", "", ""),
        ]
    );
    assert_eq!(details.reviews[0].body, "Please rename it.");
    assert_eq!(details.reviews[2].body.len(), PR_COMMENT_MAX_BYTES);

    let calls = w.calls();
    assert_eq!(
        calls,
        [
            "[pr][list][--repo][acme/app][--head][caracas][--state][all][--limit][200][--json][number,url,state,isDraft,headRefName,isCrossRepository,updatedAt]",
            "[pr][view][12][--repo][acme/app][--json][title,body,comments,reviews,statusCheckRollup,mergeable,reviewDecision,mergeStateStatus]",
        ]
    );
}

#[tokio::test]
async fn e44d_a_branch_with_no_pull_request_has_empty_details_and_a_merged_one_shows() {
    let w = World::new();
    assert_eq!(
        read_pull_request(w.place()).await.expect("no pull request"),
        pb::PullRequestDetails::default()
    );
    assert_eq!(refresh_pull_request(w.place()).await.expect("no pull request"), None);
    assert_eq!(w.calls().len(), 2, "one list each, and no view");

    // A merged one is still the pull request of the branch.
    write(&w.gh.join("list.json"), &json!([listed(12, BRANCH, "MERGED")]).to_string());
    write(
        &w.gh.join("view.json"),
        &json!({"title": "Done", "body": null, "comments": null}).to_string(),
    );
    let details = read_pull_request(w.place()).await.expect("the details");
    assert_eq!(details.pull_request.map(|pr| pr.state), Some(PullRequestState::Merged as i32));
    assert_eq!((details.title.as_str(), details.body.as_str(), details.cut), ("Done", "", false));
    assert!(details.comments.is_empty() && details.reviews.is_empty());
}

#[tokio::test]
async fn e44d_a_refresh_reads_the_pull_request_its_checks_and_its_review() {
    let w = World::new();
    w.open_pr(
        &json!({"statusCheckRollup": [], "mergeable": "CONFLICTING", "reviewDecision": "CHANGES_REQUESTED",
                      "mergeStateStatus": "DIRTY"}),
    );
    let fresh = refresh_pull_request(w.place()).await.expect("read").expect("a pull request");
    assert_eq!((fresh.number, fresh.conflicts), (12, true));
    assert_eq!(
        (fresh.review_decision.as_str(), fresh.merge_state.as_str()),
        ("CHANGES_REQUESTED", "DIRTY")
    );
    let calls = w.calls();
    assert!(
        calls[0].starts_with("[pr][list][--repo][acme/app][--head][caracas][--state][all]"),
        "{}",
        calls[0]
    );
    assert_eq!(
        calls[1],
        "[pr][view][12][--repo][acme/app][--json][statusCheckRollup,mergeable,reviewDecision,mergeStateStatus]"
    );

    // A failure of gh is one of the fixed texts, also for the details.
    fail(&w.gh, "pr-list", 4, "gh auth login\n");
    let error = refresh_pull_request(w.place()).await.expect_err("no login");
    assert_eq!(refusal(&error), (ErrorCode::ToolFailed, NOT_LOGGED_IN));
    let error = read_pull_request(w.place()).await.expect_err("no login");
    assert_eq!(refusal(&error), (ErrorCode::ToolFailed, NOT_LOGGED_IN));
}

// ------------------------------------------------- through the engine

/// Makes the project one of GitHub for the engine, with a login, as
/// `e44_pulls.rs` does. The remote of git stays the bare repository.
fn on_github(w: &EngineWorld, project: &pb::Project, with_login: bool) {
    let store = w.store.lock().expect("lock");
    let mut row = store.project(&project.project_id).expect("read").expect("the project");
    row.origin_url = "https://github.com/acme/app.git".into();
    store.update_project(&row).expect("update");
    if with_login {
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
}

fn merge_body(workspace_id: &str) -> Body {
    Body::MergePullRequest(pb::MergePullRequest {
        workspace_id: workspace_id.into(),
        method: MergeMethod::Squash as i32,
    })
}

fn read_body(workspace_id: &str) -> Body {
    Body::ReadPullRequest(pb::ReadPullRequest {
        workspace_id: workspace_id.into(),
    })
}

fn refresh_body(workspace_id: &str) -> Body {
    Body::RefreshPullRequest(pb::RefreshPullRequest {
        workspace_id: workspace_id.into(),
    })
}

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

#[tokio::test(flavor = "multi_thread")]
async fn e44d_the_engine_refuses_a_workspace_with_no_github_origin_or_no_login() {
    let w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let bodies = || [merge_body(id), read_body(id), refresh_body(id)];

    for body in bodies() {
        let error = w.run(body).await.expect_err("no GitHub origin");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, "this project has no GitHub origin")
        );
    }
    on_github(&w, &project, false);
    for body in bodies() {
        let error = w.run(body).await.expect_err("no login");
        assert_eq!(
            (error.code, error.message.as_str()),
            (
                ErrorCode::FailedPrecondition as i32,
                "the organization of this project has no GitHub login"
            )
        );
    }
    on_github(&w, &project, true);
    w.set_state(id, pb::WorkspaceState::Archived);
    for body in bodies() {
        let error = w.run(body).await.expect_err("not ready");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    }
    assert_eq!(calls_in(&gh), [""; 0], "gh never ran");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e44d_the_engine_merges_once_and_the_git_stream_shows_it() {
    let w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let folder = w.folder(id);
    on_github(&w, &project, true);
    commit_in(&folder, "one.txt");
    let head = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();
    write(&gh.join("list.json"), &json!([listed(12, &workspace.branch, "OPEN")]).to_string());
    write(&gh.join("view.json"), &mergeable(&head).to_string());
    write(&gh.join("merged.json"), &merged_view().to_string());

    let mut states = w.engine.watch_git(id.clone()).await.expect("subscribe");
    state_where(&mut states, |state| state.pull_request.as_ref().is_some_and(|pr| pr.number == 12)).await;

    let command_id = new_id();
    let merged = match w.run_with(&command_id, merge_body(id)).await {
        Ok(Outcome::PullRequest(merged)) => merged,
        other => panic!("not merged: {other:?}"),
    };
    assert_eq!(merged.state, PullRequestState::Merged as i32);
    let merges = || calls_in(&gh).into_iter().filter(|call| call.starts_with("[pr][merge]")).count();
    assert_eq!(merges(), 1);
    // A resend after a cut gets the first answer, and merges nothing twice.
    assert_eq!(w.run_with(&command_id, merge_body(id)).await, Ok(Outcome::PullRequest(merged)));
    assert_eq!(merges(), 1);

    let state = state_where(&mut states, |state| {
        state
            .pull_request
            .as_ref()
            .is_some_and(|pr| pr.state == PullRequestState::Merged as i32)
    })
    .await;
    assert_eq!(state.pull_request.map(|pr| pr.number), Some(12));
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e44d_a_refresh_shows_in_the_git_stream_before_the_next_round() {
    let w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    on_github(&w, &project, true);

    let mut states = w.engine.watch_git(id.clone()).await.expect("subscribe");
    // The first round ran and found nothing; the next is `PR_INTERVAL` away.
    let deadline = tokio::time::Instant::now() + PATIENCE;
    while !calls_in(&gh).iter().any(|call| call.starts_with("[pr][list]")) {
        assert!(tokio::time::Instant::now() < deadline, "the first round never ran");
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    // Its answer is kept before the refresh: else it would replace it.
    tokio::time::sleep(std::time::Duration::from_secs(1)).await;
    assert_eq!(w.run(refresh_body(id)).await, Ok(Outcome::Done(pb::Done {})));

    // The owner opened a pull request on GitHub, then came back to the app.
    write(&gh.join("list.json"), &json!([listed(12, &workspace.branch, "OPEN")]).to_string());
    write(
        &gh.join("view.json"),
        &json!({"statusCheckRollup": [], "reviewDecision": "REVIEW_REQUIRED", "mergeStateStatus": "BLOCKED"}).to_string(),
    );
    let fresh = match w.run(refresh_body(id)).await {
        Ok(Outcome::PullRequest(fresh)) => fresh,
        other => panic!("no pull request: {other:?}"),
    };
    assert_eq!((fresh.number, fresh.review_decision.as_str()), (12, "REVIEW_REQUIRED"));
    let state = tokio::time::timeout(
        std::time::Duration::from_secs(10),
        state_where(&mut states, |state| state.pull_request.is_some()),
    )
    .await
    .expect("the stream shows it well before the next round");
    assert_eq!(state.pull_request, Some(fresh));

    // The details read the same pull request.
    let details = match w.run(read_body(id)).await {
        Ok(Outcome::PullRequestDetails(details)) => details,
        other => panic!("no details: {other:?}"),
    };
    assert_eq!(details.pull_request.map(|pr| pr.number), Some(12));
    w.registry.shutdown().await;
}
