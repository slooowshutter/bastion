//! Acceptance tests of card E44: pushes, pull requests and checks
//! (CONTRACTS-6.md section 5).
//!
//! No test talks to GitHub. `gh` is a script that writes each of its runs
//! into `gh/calls` and answers from the files of the folder `gh`; origin is
//! a bare repository beside the main clone, so `git push` is the real one.
//! The last tests go through a whole engine.

mod common;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::Command;

use bastion_core::limits::{CHECKS_MAX, PR_BODY_MAX_BYTES, PR_LIST_MAX, PR_TITLE_MAX};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{CheckState, ErrorCode, PullRequestState, WorkspaceState};
use bastion_store::GitLoginRow;
use bastion_term::registry::Upper;
use bastion_work::pulls::{
    CheckCounts, GH_FAILED, NO_ANSWER, NO_COMMIT, NOT_LOGGED_IN, ORIGIN_MOVED, PUSH_FAILED, PUSH_REFUSED, Place, PushRefusal, checks_of,
    create_pull_request, gh_error, github_repo, open_pull_request, pull_requests_of, push, push_branch, push_refusal, round,
};
use bastion_work::tools::Tools;
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, git_env, repo, with_origin, write};
use serde_json::json;

/// The script in the place of `gh`. Its folder `gh` is beside it.
///
/// - Each run adds one line to `gh/calls`: every argument in `[` `]`.
/// - Each run adds `<folder>|<GH_CONFIG_DIR>` to `gh/where`.
/// - `gh/pr-list.status` (and `pr-view`, `pr-create`) makes that command
///   fail with that status, and print `gh/pr-list.stderr`.
/// - Else `pr list` prints `gh/list.json`, `pr view` prints `gh/view.json`,
///   and `pr create` prints `gh/create.out` and keeps the body file as
///   `gh/body`, with its mode in `gh/body.mode`.
const GH: &str = r#"dir="$(dirname "$0")/gh"
{ for a in "$@"; do printf '[%s]' "$a"; done; printf '\n'; } >> "$dir/calls"
printf '%s|%s\n' "$PWD" "${GH_CONFIG_DIR:-none}" >> "$dir/where"
what="$1-$2"
if [ -e "$dir/$what.status" ]; then
  [ -e "$dir/$what.stderr" ] && cat "$dir/$what.stderr" >&2
  exit "$(cat "$dir/$what.status")"
fi
case "$what" in
  pr-list) cat "$dir/list.json" ;;
  pr-view) cat "$dir/view.json" ;;
  pr-create)
    prev=""
    for a in "$@"; do
      if [ "$prev" = "--body-file" ]; then cp "$a" "$dir/body"; ls -l "$a" | cut -c1-10 > "$dir/body.mode"; fi
      prev="$a"
    done
    cat "$dir/create.out" ;;
  *) echo "unexpected: gh $*" >&2; exit 9 ;;
esac"#;

const REPO: &str = "acme/app";

/// The files that the script answers from, with no pull request at all.
fn gh_folder(top: &Path) -> PathBuf {
    let gh = top.join("gh");
    std::fs::create_dir_all(&gh).expect("folder");
    write(&gh.join("list.json"), "[]");
    write(&gh.join("view.json"), r#"{"statusCheckRollup":[]}"#);
    write(&gh.join("create.out"), "");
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

/// Makes one command of the script fail.
fn fail(gh: &Path, what: &str, status: i32, stderr: &str) {
    write(&gh.join(format!("{what}.status")), &status.to_string());
    write(&gh.join(format!("{what}.stderr")), stderr);
}

fn names_in(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(folder)
        .expect("read the folder")
        .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

/// The commit of a branch of a repository, or `None`.
fn branch_at(repository: &Path, branch: &str) -> Option<String> {
    let output = Command::new("git")
        .args(["rev-parse", "--verify", "--quiet", &format!("refs/heads/{branch}")])
        .current_dir(repository)
        .envs(git_env())
        .output()
        .expect("git runs");
    output
        .status
        .success()
        .then(|| String::from_utf8_lossy(&output.stdout).trim().to_string())
}

struct World {
    _dir: tempfile::TempDir,
    tools: Tools,
    top: PathBuf,
    main: PathBuf,
    origin: PathBuf,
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
            &["worktree", "add", "-q", "-b", "caracas", ws.to_str().expect("utf-8"), "origin/main"],
        );
        std::fs::create_dir_all(&tmp).expect("tmp");
        let mut env = git_env();
        env.push(("GH_CONFIG_DIR".into(), top.join("gh-login").to_string_lossy().into_owned()));
        World {
            tools: common::tools(&top, GH),
            gh: gh_folder(&top),
            _dir: dir,
            top,
            main,
            origin,
            ws,
            tmp,
            env,
        }
    }

    fn place(&self) -> Place<'_> {
        Place {
            tools: &self.tools,
            worktree: &self.ws,
            env: &self.env,
            repo: REPO,
            branch: "caracas",
            base_branch: "main",
            tmp: &self.tmp,
        }
    }

    /// One more commit on the branch of the workspace. Gives its ID.
    fn commit(&self, name: &str) -> String {
        write(&self.ws.join(name), name);
        git(&self.ws, &["add", name]);
        git(&self.ws, &["commit", "-q", "-m", name]);
        git(&self.ws, &["rev-parse", "HEAD"]).trim().to_string()
    }

    /// Another clone pushes one commit to the branch at origin. Gives its ID.
    fn other_pushes(&self, name: &str) -> String {
        let other = self.top.join(format!("other-{name}"));
        git(
            &self.top,
            &["clone", "-q", self.origin.to_str().expect("utf-8"), other.to_str().expect("utf-8")],
        );
        git(&other, &["checkout", "-q", "caracas"]);
        write(&other.join(name), name);
        git(&other, &["add", name]);
        git(&other, &["commit", "-q", "-m", name]);
        git(&other, &["push", "-q", "origin", "caracas"]);
        git(&other, &["rev-parse", "HEAD"]).trim().to_string()
    }

    fn calls(&self) -> Vec<String> {
        calls_in(&self.gh)
    }
}

fn check(name: &str, state: CheckState, url: &str) -> pb::Check {
    pb::Check {
        name: name.into(),
        state: state as i32,
        url: url.into(),
    }
}

fn pull_request(number: u32, state: PullRequestState) -> pb::PullRequest {
    pb::PullRequest {
        number,
        url: format!("https://github.com/acme/app/pull/{number}"),
        state: state as i32,
        ..Default::default()
    }
}

/// One entry of `gh pr list`.
fn listed(number: u32, branch: &str, state: &str, updated: &str) -> serde_json::Value {
    json!({
        "number": number,
        "url": format!("https://github.com/acme/app/pull/{number}"),
        "state": state,
        "isDraft": false,
        "headRefName": branch,
        "isCrossRepository": false,
        "updatedAt": updated,
    })
}

/// The answer of `gh pr view … --json statusCheckRollup` with five checks.
const ROLLUP: &str = r#"{"statusCheckRollup":[
 {"__typename":"CheckRun","name":"test","workflowName":"CI","status":"COMPLETED","conclusion":"SUCCESS",
  "detailsUrl":"https://github.com/acme/app/actions/runs/1/job/2","startedAt":"2026-11-12T10:00:00Z","completedAt":"2026-11-12T10:03:00Z"},
 {"__typename":"CheckRun","name":"lint","workflowName":"CI","status":"IN_PROGRESS","conclusion":"",
  "detailsUrl":"https://github.com/acme/app/actions/runs/1/job/3","startedAt":"2026-11-12T10:00:01Z","completedAt":"0001-01-01T00:00:00Z"},
 {"__typename":"CheckRun","name":"build","workflowName":"","status":"COMPLETED","conclusion":"FAILURE",
  "detailsUrl":"http://insecure.example/x","startedAt":"2026-11-12T10:00:02Z","completedAt":"2026-11-12T10:01:00Z"},
 {"__typename":"StatusContext","context":"ci/circleci","state":"PENDING","targetUrl":"https://circleci.com/x","startedAt":"2026-11-12T10:00:05Z"},
 {"__typename":"StatusContext","context":"vercel","state":"SUCCESS","targetUrl":"javascript:alert(1)","startedAt":"2026-11-12T10:00:06Z"}
]}"#;

fn rollup_checks() -> Vec<pb::Check> {
    vec![
        check("CI / lint", CheckState::Pending, "https://github.com/acme/app/actions/runs/1/job/3"),
        check("CI / test", CheckState::Passed, "https://github.com/acme/app/actions/runs/1/job/2"),
        check("build", CheckState::Failed, ""),
        check("ci/circleci", CheckState::Pending, "https://circleci.com/x"),
        check("vercel", CheckState::Passed, ""),
    ]
}

/// Pull request 12 of the branch, open, with the five checks of `ROLLUP`.
fn twelve_with_checks() -> pb::PullRequest {
    pb::PullRequest {
        checks: rollup_checks(),
        checks_passed: 2,
        checks_failed: 1,
        checks_pending: 2,
        ..pull_request(12, PullRequestState::Open)
    }
}

// ------------------------------------------------------ the pure functions

/// The lead's `github_repo`: it passes before the card is built.
#[test]
fn p60_the_origin_rule_takes_the_three_forms_of_github() {
    for origin in [
        "https://github.com/acme/app",
        "https://github.com/acme/app.git",
        "https://github.com/acme/app/",
        "git@github.com:acme/app.git",
        "git@github.com:acme/app",
        "ssh://git@github.com/acme/app.git",
        "ssh://git@github.com/acme/app",
    ] {
        assert_eq!(github_repo(origin).as_deref(), Some("acme/app"), "{origin}");
    }
    assert_eq!(
        github_repo("https://github.com/Acme-Co/My.App_2.git").as_deref(),
        Some("Acme-Co/My.App_2")
    );
    assert_eq!(github_repo("git@github.com:acme/.github").as_deref(), Some("acme/.github"));
    for origin in [
        "",
        "/Users/ana/repos/app.git",
        "file:///Users/ana/repos/app.git",
        "https://gitlab.com/acme/app.git",
        "https://github.com.evil.example/acme/app",
        "https://token@github.com/acme/app.git",
        "https://user:token@github.com/acme/app.git",
        "http://github.com/acme/app",
        "https://github.com/acme",
        "https://github.com/acme/app/extra",
        "https://github.com//app",
        "https://github.com/acme/",
        "https://github.com/acme/..",
        "https://github.com/-acme/app",
        "https://github.com/acme/app name",
        "https://github.com/acme/app?x=1",
        "git@github.com:acme/app --upload-pack=x",
        "git@gitlab.com:acme/app.git",
    ] {
        assert_eq!(github_repo(origin), None, "{origin}");
    }
}

#[test]
fn e44_the_porcelain_line_of_a_refused_push_says_why() {
    // The real outputs of git 2.54.
    let moved = [
        "To /tmp/o.git\n!\trefs/heads/feat:refs/heads/feat\t[rejected] (fetch first)\nDone\n",
        "To /tmp/o.git\n!\trefs/heads/feat:refs/heads/feat\t[rejected] (non-fast-forward)\nDone\n",
        "To /tmp/o.git\n!\trefs/heads/feat:refs/heads/feat\t[rejected] (stale info)\nDone\n",
        "To /tmp/o.git\n!\trefs/heads/feat:refs/heads/feat\t[rejected] (remote ref updated since checkout)\nDone\n",
        "!\trefs/heads/a/b:refs/heads/a/b\t[rejected] (fetch first)",
    ];
    for output in moved {
        assert_eq!(push_refusal(output), PushRefusal::Moved, "{output}");
    }
    let refused = [
        "To /tmp/o.git\n!\trefs/heads/feat:refs/heads/feat\t[remote rejected] (pre-receive hook declined)\nDone\n",
        "To github.com:acme/app.git\n!\trefs/heads/main:refs/heads/main\t[remote rejected] (protected branch hook declined)\nDone\n",
        "!\trefs/heads/feat:refs/heads/feat\t[rejected] (already exists)\n",
        // The words of a moved branch in a line of another kind do not count.
        "!\trefs/heads/feat:refs/heads/feat\t[remote rejected] (fetch first)\n",
    ];
    for output in refused {
        assert_eq!(push_refusal(output), PushRefusal::Refused, "{output}");
    }
    let other = [
        "",
        "Done\n",
        "To /tmp/o.git\n \trefs/heads/feat:refs/heads/feat\te48e9c9..39cb4cc\nDone\n",
        "*\trefs/heads/feat:refs/heads/feat\t[new branch]\nDone\n",
        // Not the line of a ref: a branch with an odd name, a line of a hook.
        "To /tmp/[rejected] (fetch first)\nDone\n",
        "! [rejected] (fetch first)\n",
    ];
    for output in other {
        assert_eq!(push_refusal(output), PushRefusal::Other, "{output}");
    }
}

#[test]
fn e44_the_error_of_gh_is_one_of_three_fixed_texts() {
    let table = [
        (Some(4), "", NOT_LOGGED_IN),
        (Some(4), "error connecting to api.github.com", NOT_LOGGED_IN),
        (
            Some(1),
            "To get started with GitHub CLI, please run:  gh auth login\n",
            NOT_LOGGED_IN,
        ),
        (Some(1), "You are not logged into any GitHub hosts.", NOT_LOGGED_IN),
        (Some(1), "HTTP 401: Bad credentials (https://api.github.com/graphql)", NOT_LOGGED_IN),
        (Some(1), "error: Authentication failed", NOT_LOGGED_IN),
        (
            Some(1),
            "error connecting to api.github.com\ncheck your internet connection",
            NO_ANSWER,
        ),
        (Some(1), "dial tcp: lookup api.github.com: Could not resolve host", NO_ANSWER),
        (Some(1), "connect: connection refused", NO_ANSWER),
        (Some(1), "context deadline exceeded (Client.Timeout exceeded)", NO_ANSWER),
        (Some(1), "net/http: request timed out", NO_ANSWER),
        (Some(1), "HTTP 502: Bad Gateway", NO_ANSWER),
        (Some(1), "HTTP 503: Service Unavailable", NO_ANSWER),
        (
            Some(1),
            "GraphQL: Could not resolve to a Repository with the name 'acme/app'.",
            GH_FAILED,
        ),
        (Some(1), "HTTP 404: Not Found", GH_FAILED),
        (
            Some(1),
            "pull request create failed: GraphQL: No commits between main and caracas",
            GH_FAILED,
        ),
        (Some(1), "", GH_FAILED),
        (Some(2), "", GH_FAILED),
        (None, "", GH_FAILED),
    ];
    for (status, stderr, text) in table {
        assert_eq!(gh_error(status, stderr), text, "{status:?} {stderr:?}");
    }
    assert_eq!(NO_ANSWER, "GitHub did not answer");
    assert_eq!(NOT_LOGGED_IN, "the GitHub login of this organization is not logged in");
    assert_eq!(GH_FAILED, "gh failed");
}

#[test]
fn e44_the_checks_of_a_pull_request_have_names_states_and_safe_urls() {
    let (checks, counts) = checks_of(ROLLUP).expect("the checks");
    assert_eq!(checks, rollup_checks(), "sorted by name: an upper case letter is first");
    assert_eq!(
        counts,
        CheckCounts {
            passed: 2,
            failed: 1,
            pending: 2,
        }
    );
    // No check at all, in the three ways that `gh` can say it.
    for none in [r#"{"statusCheckRollup":[]}"#, r#"{"statusCheckRollup":null}"#, "{}"] {
        assert_eq!(checks_of(none).expect("no checks"), (Vec::new(), CheckCounts::default()), "{none}");
    }
    for bad in [
        "",
        "not json",
        "[]",
        "12",
        r#"{"statusCheckRollup":"x"}"#,
        r#"{"statusCheckRollup":{}}"#,
    ] {
        let error = checks_of(bad).expect_err(bad);
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, GH_FAILED), "{bad}");
    }
}

#[test]
fn e44_every_conclusion_and_every_state_has_its_check_state() {
    use CheckState::*;
    let runs = [
        ("QUEUED", "", Pending),
        ("IN_PROGRESS", "", Pending),
        ("WAITING", "", Pending),
        ("PENDING", "SUCCESS", Pending),
        ("", "SUCCESS", Pending),
        ("COMPLETED", "SUCCESS", Passed),
        ("COMPLETED", "NEUTRAL", Passed),
        ("COMPLETED", "SKIPPED", Skipped),
        ("COMPLETED", "CANCELLED", Cancelled),
        ("COMPLETED", "FAILURE", Failed),
        ("COMPLETED", "TIMED_OUT", Failed),
        ("COMPLETED", "ACTION_REQUIRED", Failed),
        ("COMPLETED", "STARTUP_FAILURE", Failed),
        ("COMPLETED", "STALE", Failed),
        ("COMPLETED", "", Failed),
        ("COMPLETED", "SOMETHING_NEW", Failed),
        ("completed", "success", Passed),
    ];
    let contexts = [
        ("SUCCESS", Passed),
        ("PENDING", Pending),
        ("EXPECTED", Pending),
        ("FAILURE", Failed),
        ("ERROR", Failed),
        ("", Failed),
        ("SOMETHING_NEW", Failed),
        ("success", Passed),
    ];
    let mut entries = Vec::new();
    let mut expected = Vec::new();
    for (i, (status, conclusion, state)) in runs.iter().enumerate() {
        entries.push(json!({"__typename": "CheckRun", "name": format!("r{i:02}"), "status": status, "conclusion": conclusion}));
        expected.push(check(&format!("r{i:02}"), *state, ""));
    }
    for (i, (word, state)) in contexts.iter().enumerate() {
        // With no `__typename`, a `context` makes a status.
        entries.push(json!({"context": format!("s{i:02}"), "state": word}));
        expected.push(check(&format!("s{i:02}"), *state, ""));
    }
    // Another kind of entry, and one that is no object, are skipped.
    entries.push(json!({"__typename": "Deployment", "name": "zzz"}));
    entries.push(json!("text"));
    let (checks, counts) = checks_of(&json!({ "statusCheckRollup": entries }).to_string()).expect("the checks");
    assert_eq!(checks, expected);
    // SKIPPED and CANCELLED are in no count.
    assert_eq!(
        counts,
        CheckCounts {
            passed: 5,
            failed: 11,
            pending: 7,
        }
    );
}

#[test]
fn e44_of_two_checks_with_one_name_the_newest_counts() {
    let run = |conclusion: &str, started: &str| {
        json!({"__typename": "CheckRun", "name": "test", "workflowName": "CI", "status": "COMPLETED",
               "conclusion": conclusion, "startedAt": started, "detailsUrl": format!("https://x.example/{conclusion}")})
    };
    // The newer one is first in the list: the time decides, not the place.
    let rollup = json!({"statusCheckRollup": [
        run("SUCCESS", "2026-11-12T10:05:00Z"),
        run("FAILURE", "2026-11-12T10:00:00Z"),
        run("CANCELLED", ""),
    ]});
    let (checks, counts) = checks_of(&rollup.to_string()).expect("the checks");
    assert_eq!(checks, [check("CI / test", CheckState::Passed, "https://x.example/SUCCESS")]);
    assert_eq!(
        counts,
        CheckCounts {
            passed: 1,
            failed: 0,
            pending: 0,
        }
    );
    // The same time: the later one of the list.
    let rollup = json!({"statusCheckRollup": [
        run("SUCCESS", "2026-11-12T10:05:00Z"),
        run("FAILURE", "2026-11-12T10:05:00Z"),
    ]});
    let (checks, _) = checks_of(&rollup.to_string()).expect("the checks");
    assert_eq!(checks, [check("CI / test", CheckState::Failed, "https://x.example/FAILURE")]);
    // A check run and a status with the same name are one name too.
    let rollup = json!({"statusCheckRollup": [
        {"__typename": "StatusContext", "context": "deploy", "state": "PENDING", "startedAt": "2026-11-12T10:09:00Z"},
        {"__typename": "CheckRun", "name": "deploy", "status": "COMPLETED", "conclusion": "SUCCESS", "startedAt": "2026-11-12T10:01:00Z"},
    ]});
    let (checks, _) = checks_of(&rollup.to_string()).expect("the checks");
    assert_eq!(checks, [check("deploy", CheckState::Pending, "")]);
}

#[test]
fn e44_the_checks_are_cut_at_checks_max_and_counted_before_the_cut() {
    let count = CHECKS_MAX + 50;
    // In the wrong order, so the sort is seen.
    let entries: Vec<serde_json::Value> = (0..count)
        .rev()
        .map(|i| json!({"__typename": "CheckRun", "name": format!("c{i:03}"), "status": "COMPLETED", "conclusion": "SUCCESS"}))
        .collect();
    let (checks, counts) = checks_of(&json!({ "statusCheckRollup": entries }).to_string()).expect("the checks");
    assert_eq!(checks.len(), CHECKS_MAX);
    assert_eq!(checks[0].name, "c000");
    assert_eq!(checks[CHECKS_MAX - 1].name, format!("c{:03}", CHECKS_MAX - 1));
    assert_eq!(counts.passed as usize, count);
}

#[test]
fn e44_each_branch_has_one_pull_request_an_open_one_first() {
    let mut fork = listed(40, "caracas", "OPEN", "2026-11-12T12:00:00Z");
    fork["isCrossRepository"] = json!(true);
    let mut draft = listed(21, "lima", "OPEN", "2026-11-10T10:00:00Z");
    draft["isDraft"] = json!(true);
    let mut bad_url = listed(33, "quito", "CLOSED", "2026-11-09T10:00:00Z");
    bad_url["url"] = json!("http://github.com/acme/app/pull/33");
    let list = json!([
        // An older open one wins over a newer closed one, and a fork's does not count.
        listed(12, "caracas", "OPEN", "2026-11-01T10:00:00Z"),
        listed(15, "caracas", "CLOSED", "2026-11-11T10:00:00Z"),
        fork,
        draft,
        // No open one: the newest.
        listed(30, "bogota", "CLOSED", "2026-11-02T10:00:00Z"),
        listed(31, "bogota", "MERGED", "2026-11-05T10:00:00Z"),
        listed(29, "bogota", "CLOSED", "2026-11-03T10:00:00Z"),
        bad_url,
        // Two open ones: the newest.
        listed(50, "marc/two", "OPEN", "2026-11-04T10:00:00Z"),
        listed(51, "marc/two", "OPEN", "2026-11-06T10:00:00Z"),
        // Skipped: no number, no branch, no object.
        listed(0, "zero", "OPEN", "2026-11-06T10:00:00Z"),
        listed(60, "", "OPEN", "2026-11-06T10:00:00Z"),
        "text",
    ]);
    let found = pull_requests_of(&list.to_string()).expect("the list");
    let expected: HashMap<String, pb::PullRequest> = [
        ("caracas", pull_request(12, PullRequestState::Open)),
        ("lima", pull_request(21, PullRequestState::Draft)),
        ("bogota", pull_request(31, PullRequestState::Merged)),
        (
            "quito",
            pb::PullRequest {
                url: String::new(),
                ..pull_request(33, PullRequestState::Closed)
            },
        ),
        ("marc/two", pull_request(51, PullRequestState::Open)),
    ]
    .into_iter()
    .map(|(branch, pr)| (branch.to_string(), pr))
    .collect();
    assert_eq!(found, expected);

    // The fresh ask of 5.3 has no `state` and no `updatedAt`: an entry is open.
    let fresh =
        r#"[{"number":7,"url":"https://github.com/acme/app/pull/7","isDraft":true,"isCrossRepository":false,"headRefName":"caracas"}]"#;
    let found = pull_requests_of(fresh).expect("the list");
    assert_eq!(found.get("caracas"), Some(&pull_request(7, PullRequestState::Draft)));
    assert_eq!(pull_requests_of("[]").expect("an empty list"), HashMap::new());
    for bad in ["", "not json", "{}", "null"] {
        let error = pull_requests_of(bad).expect_err(bad);
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, GH_FAILED), "{bad}");
    }
}

// ----------------------------------------------------------- 5.2 the push

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_push_sends_the_branch_and_sets_its_upstream() {
    let w = World::new();
    let head = w.commit("one.txt");
    assert_eq!(branch_at(&w.origin, "caracas"), None);
    // The worktree was made from origin/main: that is its upstream until now.
    assert_eq!(
        git(&w.ws, &["rev-parse", "--abbrev-ref", "caracas@{upstream}"]).trim(),
        "origin/main"
    );

    push(w.place(), false).await.expect("a push");
    assert_eq!(branch_at(&w.origin, "caracas"), Some(head));
    assert_eq!(
        git(&w.ws, &["rev-parse", "--abbrev-ref", "caracas@{upstream}"]).trim(),
        "origin/caracas"
    );
    assert_eq!(
        branch_at(&w.origin, "main"),
        branch_at(&w.main, "main"),
        "main at origin did not move"
    );
    // A push with nothing new is no error. A second commit goes too.
    push(w.place(), false).await.expect("nothing to push");
    let second = w.commit("two.txt");
    push(w.place(), false).await.expect("a push");
    assert_eq!(branch_at(&w.origin, "caracas"), Some(second));
    assert_eq!(w.calls(), [""; 0], "a push asks GitHub nothing");
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_push_runs_the_hooks() {
    let w = World::new();
    w.commit("one.txt");
    let hook = w.main.join(".git/hooks/pre-push");
    let marker = w.top.join("hook-ran");
    write(
        &hook,
        &format!("#!/bin/sh\necho \"$GH_CONFIG_DIR\" >> '{}'\nexit 0\n", marker.display()),
    );
    std::fs::set_permissions(&hook, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    push(w.place(), false).await.expect("a push");
    // The hook ran, and git had the environment of the workspace.
    assert_eq!(
        std::fs::read_to_string(&marker).expect("the pre-push hook ran").trim(),
        w.top.join("gh-login").to_str().expect("utf-8")
    );

    // A hook that says no stops the push: git could not push.
    write(&hook, "#!/bin/sh\necho 'the tests fail in /Users/ana/secret' >&2\nexit 1\n");
    let second = w.commit("two.txt");
    let error = push(w.place(), false).await.expect_err("the hook said no");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, PUSH_FAILED));
    assert_ne!(branch_at(&w.origin, "caracas"), Some(second));
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_push_to_a_branch_that_moved_at_origin_is_a_failed_precondition() {
    let w = World::new();
    w.commit("one.txt");
    push(w.place(), false).await.expect("a push");
    let theirs = w.other_pushes("theirs.txt");
    w.commit("two.txt");

    // Origin has a commit that this worktree never fetched.
    let error = push(w.place(), false).await.expect_err("origin moved");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, ORIGIN_MOVED));
    assert_eq!(ORIGIN_MOVED, "origin has commits that this branch does not have");
    assert_eq!(branch_at(&w.origin, "caracas"), Some(theirs.clone()));
    // A force push does not replace a commit that this worktree never had.
    let error = push(w.place(), true).await.expect_err("the lease does not hold");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, ORIGIN_MOVED));
    assert_eq!(branch_at(&w.origin, "caracas"), Some(theirs.clone()));
    // After a fetch the branch is behind: the same answer with no force.
    git(&w.ws, &["fetch", "-q", "origin"]);
    let error = push(w.place(), false).await.expect_err("behind");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, ORIGIN_MOVED));
    // And a force push now: the lease alone would hold (the fetch made it
    // fresh), and `--force-if-includes` keeps the commit of the other one.
    let error = push(w.place(), true)
        .await
        .expect_err("the commit of origin was never in this branch");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, ORIGIN_MOVED));
    assert_eq!(branch_at(&w.origin, "caracas"), Some(theirs));
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_force_push_after_a_rebase_replaces_what_this_worktree_pushed() {
    let w = World::new();
    w.commit("one.txt");
    push(w.place(), false).await.expect("a push");
    // The owner rewrites the commit that is at origin.
    git(&w.ws, &["commit", "-q", "--amend", "-m", "one, again"]);
    let amended = git(&w.ws, &["rev-parse", "HEAD"]).trim().to_string();
    let error = push(w.place(), false).await.expect_err("not a fast forward");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, ORIGIN_MOVED));
    push(w.place(), true).await.expect("a force push with the lease");
    assert_eq!(branch_at(&w.origin, "caracas"), Some(amended));
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_push_that_origin_refuses_or_that_git_cannot_do_has_a_fixed_text() {
    let w = World::new();
    w.commit("one.txt");
    // A hook of origin says no.
    let hook = w.origin.join("hooks/pre-receive");
    write(&hook, "#!/bin/sh\necho 'policy of /srv/git/secret' >&2\nexit 1\n");
    std::fs::set_permissions(&hook, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    let error = push(w.place(), false).await.expect_err("origin said no");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, PUSH_REFUSED));
    assert_eq!(PUSH_REFUSED, "origin refused the push");
    assert_eq!(branch_at(&w.origin, "caracas"), None);
    std::fs::remove_file(&hook).expect("remove the hook");

    // Origin is not there.
    git(
        &w.main,
        &["remote", "set-url", "origin", w.top.join("gone.git").to_str().expect("utf-8")],
    );
    let error = push(w.place(), false).await.expect_err("no origin");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, PUSH_FAILED));
    assert_eq!(PUSH_FAILED, "git could not push");
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_push_branch_answers_with_the_open_pull_request_of_the_branch() {
    let w = World::new();
    let head = w.commit("one.txt");
    // No pull request: the push worked, and that is all.
    assert_eq!(push_branch(w.place(), false).await.expect("a push"), None);
    assert_eq!(branch_at(&w.origin, "caracas"), Some(head));
    assert_eq!(
        w.calls(),
        ["[pr][list][--repo][acme/app][--head][caracas][--state][open][--json][number,url,isDraft,isCrossRepository,headRefName]"]
    );
    assert_eq!(open_pull_request(w.place()).await.expect("an ask"), None);

    // An open one: it is the answer, with its checks.
    let fresh =
        r#"[{"number":12,"url":"https://github.com/acme/app/pull/12","isDraft":false,"isCrossRepository":false,"headRefName":"caracas"}]"#;
    write(&w.gh.join("list.json"), fresh);
    write(&w.gh.join("view.json"), ROLLUP);
    write(&w.gh.join("calls"), "");
    w.commit("two.txt");
    assert_eq!(push_branch(w.place(), false).await.expect("a push"), Some(twelve_with_checks()));
    assert_eq!(
        w.calls(),
        [
            "[pr][list][--repo][acme/app][--head][caracas][--state][open][--json][number,url,isDraft,isCrossRepository,headRefName]",
            "[pr][view][12][--repo][acme/app][--json][statusCheckRollup,mergeable]",
        ]
    );
    // `gh` ran in the worktree, with the login that the engine gave.
    let place = format!("{}|{}", w.ws.display(), w.top.join("gh-login").display());
    let places = std::fs::read_to_string(w.gh.join("where")).expect("where");
    assert!(places.lines().all(|line| line == place), "{places}");
    assert_eq!(names_in(&w.tmp), [""; 0]);

    // A pull request of a fork with the same branch name is not this one.
    write(
        &w.gh.join("list.json"),
        &fresh.replace("\"isCrossRepository\":false", "\"isCrossRepository\":true"),
    );
    assert_eq!(open_pull_request(w.place()).await.expect("an ask"), None);
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_gh_that_fails_after_a_push_does_not_fail_the_push() {
    let w = World::new();
    let head = w.commit("one.txt");
    fail(&w.gh, "pr-list", 1, "error connecting to api.github.com\n");
    assert_eq!(push_branch(w.place(), false).await.expect("the push worked"), None);
    assert_eq!(branch_at(&w.origin, "caracas"), Some(head));
    // The ask alone says why.
    let error = open_pull_request(w.place()).await.expect_err("gh failed");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, NO_ANSWER));
    // A push that fails asks nothing.
    write(&w.gh.join("calls"), "");
    w.other_pushes("theirs.txt");
    w.commit("two.txt");
    let error = push_branch(w.place(), false).await.expect_err("origin moved");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    assert_eq!(w.calls(), [""; 0]);
}

// -------------------------------------------------- 5.3 the pull request

const VIEW_SEVEN: &str = r#"{"number":7,"url":"https://github.com/acme/app/pull/7","state":"OPEN","isDraft":true,
 "statusCheckRollup":[{"__typename":"CheckRun","name":"test","workflowName":"CI","status":"QUEUED","conclusion":"",
 "detailsUrl":"https://github.com/acme/app/actions/runs/9/job/1","startedAt":"2026-11-12T11:00:00Z"}]}"#;

#[tokio::test(flavor = "multi_thread")]
async fn e44_create_pushes_the_branch_and_makes_the_pull_request() {
    let w = World::new();
    let head = w.commit("one.txt");
    write(
        &w.gh.join("create.out"),
        "Creating pull request for caracas into main in acme/app\n\nhttps://github.com/acme/app/pull/7\n",
    );
    write(&w.gh.join("view.json"), VIEW_SEVEN);
    let title = "--web is no option: fix the list";
    let body = "Made with Bastion.\n\n`@ana` asked for it.\n";

    let made = create_pull_request(w.place(), title, body, true).await.expect("a pull request");
    assert_eq!(
        made,
        pb::PullRequest {
            existed: false,
            number: 7,
            url: "https://github.com/acme/app/pull/7".into(),
            state: PullRequestState::Draft as i32,
            checks: vec![check(
                "CI / test",
                CheckState::Pending,
                "https://github.com/acme/app/actions/runs/9/job/1"
            )],
            checks_passed: 0,
            checks_failed: 0,
            checks_pending: 1,
            conflicts: false,
            review_decision: String::new(),
            merge_state: String::new(),
        }
    );
    assert_eq!(branch_at(&w.origin, "caracas"), Some(head), "the branch was pushed first");
    let calls = w.calls();
    assert_eq!(calls.len(), 3, "{calls:?}");
    assert_eq!(
        calls[0],
        "[pr][list][--repo][acme/app][--head][caracas][--state][open][--json][number,url,isDraft,isCrossRepository,headRefName]"
    );
    let create = format!(
        "[pr][create][--repo][acme/app][--base][main][--head][caracas][--title={title}][--body-file][{}/bastion-pr-",
        w.tmp.display()
    );
    assert!(calls[1].starts_with(&create), "{}", calls[1]);
    assert!(calls[1].ends_with("][--draft]"), "{}", calls[1]);
    assert_eq!(
        calls[2],
        "[pr][view][7][--repo][acme/app][--json][number,url,state,isDraft,statusCheckRollup,mergeable]"
    );
    // The body went through a private file, which is gone.
    assert_eq!(std::fs::read_to_string(w.gh.join("body")).expect("the body"), body);
    assert_eq!(
        std::fs::read_to_string(w.gh.join("body.mode")).expect("the mode").trim(),
        "-rw-------"
    );
    assert_eq!(names_in(&w.tmp), [""; 0]);

    // Not a draft: no `--draft`.
    write(&w.gh.join("calls"), "");
    create_pull_request(w.place(), "Second", "", false).await.expect("a pull request");
    let calls = w.calls();
    assert!(calls[1].contains("[--title=Second][--body-file]"), "{}", calls[1]);
    assert!(!calls[1].contains("--draft"), "{}", calls[1]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_create_gives_the_open_pull_request_that_the_branch_has_already() {
    let w = World::new();
    w.commit("one.txt");
    write(
        &w.gh.join("list.json"),
        r#"[{"number":12,"url":"https://github.com/acme/app/pull/12","isDraft":false,"isCrossRepository":false,"headRefName":"caracas"}]"#,
    );
    write(&w.gh.join("view.json"), ROLLUP);
    let found = create_pull_request(w.place(), "A title", "A body", false)
        .await
        .expect("the one that exists");
    assert_eq!(
        found,
        pb::PullRequest {
            existed: true,
            ..twelve_with_checks()
        }
    );
    let calls = w.calls();
    assert!(
        calls.iter().all(|call| !call.starts_with("[pr][create]")),
        "nothing was made: {calls:?}"
    );
    assert!(branch_at(&w.origin, "caracas").is_some(), "the new commits were pushed to it");
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_create_refuses_a_branch_with_no_commit_and_a_bad_title_before_anything_runs() {
    let w = World::new();
    // The branch is where origin/main is. A bad title is refused first.
    let error = create_pull_request(w.place(), "", "", false).await.expect_err("a bad title");
    assert_eq!(error.code, ErrorCode::InvalidArgument);
    let error = create_pull_request(w.place(), "A title", "", false).await.expect_err("no commit");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, NO_COMMIT));
    assert_eq!(NO_COMMIT, "the branch has no commit to propose");
    // Work that is not committed is no commit.
    write(&w.ws.join("draft.txt"), "not committed\n");
    let error = create_pull_request(w.place(), "A title", "", false).await.expect_err("no commit");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);

    w.commit("one.txt");
    let long = "t".repeat(PR_TITLE_MAX + 1);
    for title in ["", long.as_str(), "two\nlines", "a\ttab", "bell\u{7}"] {
        let error = create_pull_request(w.place(), title, "", false).await.expect_err("a bad title");
        assert_eq!(error.code, ErrorCode::InvalidArgument, "{title:?}");
    }
    let body = "b".repeat(PR_BODY_MAX_BYTES + 1);
    let error = create_pull_request(w.place(), "A title", &body, false)
        .await
        .expect_err("a long body");
    assert_eq!(error.code, ErrorCode::InvalidArgument);
    assert_eq!(branch_at(&w.origin, "caracas"), None, "nothing was pushed");
    assert_eq!(w.calls(), [""; 0], "gh never ran");

    // The limits themselves are fine: characters, not bytes, for the title.
    write(&w.gh.join("create.out"), "https://github.com/acme/app/pull/7\n");
    write(&w.gh.join("view.json"), VIEW_SEVEN);
    let title = "\u{e9}".repeat(PR_TITLE_MAX);
    let body = "b".repeat(PR_BODY_MAX_BYTES);
    let made = create_pull_request(w.place(), &title, &body, false).await.expect("at the limits");
    assert_eq!(made.number, 7);
    assert_eq!(
        std::fs::read_to_string(w.gh.join("body")).expect("the body").len(),
        PR_BODY_MAX_BYTES
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_create_answers_a_failure_of_gh_with_a_fixed_text_and_removes_the_body() {
    let w = World::new();
    w.commit("one.txt");
    fail(
        &w.gh,
        "pr-create",
        1,
        "pull request create failed: GraphQL: was submitted too quickly (createPullRequest) /Users/ana\n",
    );
    let error = create_pull_request(w.place(), "A title", "secret body", false)
        .await
        .expect_err("gh failed");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, GH_FAILED));
    assert_eq!(names_in(&w.tmp), [""; 0], "the body file is removed after a failure too");

    fail(
        &w.gh,
        "pr-create",
        4,
        "To get started with GitHub CLI, please run:  gh auth login\n",
    );
    let error = create_pull_request(w.place(), "A title", "", false).await.expect_err("no login");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, NOT_LOGGED_IN));

    // `gh` ended well and printed no address.
    std::fs::remove_file(w.gh.join("pr-create.status")).expect("no failure");
    write(&w.gh.join("create.out"), "Creating pull request for caracas into main\n");
    let error = create_pull_request(w.place(), "A title", "", false).await.expect_err("no address");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, GH_FAILED));

    // The fresh ask fails: nothing is made.
    write(&w.gh.join("calls"), "");
    fail(&w.gh, "pr-list", 1, "HTTP 502: Bad Gateway\n");
    let error = create_pull_request(w.place(), "A title", "", false).await.expect_err("no answer");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, NO_ANSWER));
    assert_eq!(w.calls().len(), 1, "{:?}", w.calls());
    assert_eq!(names_in(&w.tmp), [""; 0]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_create_stops_at_a_push_that_fails() {
    let w = World::new();
    w.commit("one.txt");
    push(w.place(), false).await.expect("a push");
    w.other_pushes("theirs.txt");
    w.commit("two.txt");
    let error = create_pull_request(w.place(), "A title", "", false)
        .await
        .expect_err("origin moved");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, ORIGIN_MOVED));
    assert_eq!(w.calls(), [""; 0], "gh never ran");
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_create_counts_the_branch_and_not_the_head_of_the_worktree() {
    let w = World::new();
    // Another branch gets a commit, and the worktree is switched to it.
    // `caracas` (the branch of the workspace) has no commit ahead of the
    // base: the count must ask `refs/heads/caracas`, not `HEAD`.
    git(&w.ws, &["checkout", "-q", "-b", "other"]);
    w.commit("other.txt");
    let error = create_pull_request(w.place(), "A title", "", false)
        .await
        .expect_err("the branch has no commit");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, NO_COMMIT));
    assert_eq!(w.calls(), [""; 0], "gh never ran");
    assert_eq!(branch_at(&w.origin, "caracas"), None, "nothing was pushed");
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_create_answers_done_with_no_pull_request_when_the_read_back_fails() {
    let w = World::new();
    w.commit("one.txt");
    // `gh pr create` works and prints the address, but reading the new pull
    // request back fails: no error, so the owner never makes a second one.
    write(&w.gh.join("create.out"), "https://github.com/acme/app/pull/7\n");
    fail(&w.gh, "pr-view", 1, "error connecting to api.github.com\n");
    let made = create_pull_request(w.place(), "A title", "A body", false)
        .await
        .expect("no error: the pull request exists on GitHub all the same");
    assert_eq!(made, pb::PullRequest::default());
    assert_eq!(names_in(&w.tmp), [""; 0], "the body file is removed");
    assert!(w.calls().iter().any(|call| call.starts_with("[pr][create]")), "{:?}", w.calls());
}

// ------------------------------------------------------- 5.4 the round

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_round_reads_the_list_and_the_checks_of_the_watched_branches() {
    let w = World::new();
    let list = json!([
        listed(12, "caracas", "OPEN", "2026-11-12T10:00:00Z"),
        listed(31, "bogota", "MERGED", "2026-11-05T10:00:00Z"),
    ]);
    write(&w.gh.join("list.json"), &list.to_string());
    write(&w.gh.join("view.json"), ROLLUP);
    // `lima` is watched and has no pull request.
    let branches = ["caracas".to_string(), "lima".to_string()];

    let found = round(&w.tools, &w.main, &w.env, REPO, &branches, &w.tmp).await.expect("a round");
    let expected: HashMap<String, pb::PullRequest> = [
        ("caracas".to_string(), twelve_with_checks()),
        // Not watched: it is in the answer, with no checks.
        ("bogota".to_string(), pull_request(31, PullRequestState::Merged)),
    ]
    .into_iter()
    .collect();
    assert_eq!(found, expected);
    assert_eq!(
        w.calls(),
        [
            format!(
                "[pr][list][--repo][acme/app][--state][all][--limit][{PR_LIST_MAX}][--json][number,url,state,isDraft,headRefName,isCrossRepository,updatedAt]"
            ),
            "[pr][view][12][--repo][acme/app][--json][statusCheckRollup,mergeable]".to_string(),
        ]
    );
    // `gh` ran in the main folder, with the login of the project.
    let place = format!("{}|{}", w.main.display(), w.top.join("gh-login").display());
    let places = std::fs::read_to_string(w.gh.join("where")).expect("where");
    assert!(places.lines().all(|line| line == place), "{places}");
    assert_eq!(names_in(&w.tmp), [""; 0]);

    // A project with no pull request.
    write(&w.gh.join("list.json"), "[]");
    assert_eq!(
        round(&w.tools, &w.main, &w.env, REPO, &branches, &w.tmp).await.expect("a round"),
        HashMap::new()
    );
}

/// CONTRACTS-6.md 5.6 rule 2: `mergeable` of the same `gh pr view` sets
/// `conflicts` of an open PR, and only of an open one.
#[tokio::test(flavor = "multi_thread")]
async fn e44c_a_round_marks_an_open_pull_request_with_conflicts() {
    let w = World::new();
    let list = json!([listed(12, "caracas", "OPEN", "2026-11-12T10:00:00Z")]);
    write(&w.gh.join("list.json"), &list.to_string());
    write(&w.gh.join("view.json"), r#"{"statusCheckRollup":[],"mergeable":"CONFLICTING"}"#);
    let branches = ["caracas".to_string()];
    let found = round(&w.tools, &w.main, &w.env, REPO, &branches, &w.tmp).await.expect("a round");
    assert!(found.get("caracas").is_some_and(|pr| pr.conflicts), "{found:?}");

    write(&w.gh.join("view.json"), r#"{"statusCheckRollup":[],"mergeable":"UNKNOWN"}"#);
    let found = round(&w.tools, &w.main, &w.env, REPO, &branches, &w.tmp).await.expect("a round");
    assert!(found.get("caracas").is_some_and(|pr| !pr.conflicts), "{found:?}");

    let list = json!([listed(12, "caracas", "MERGED", "2026-11-12T10:00:00Z")]);
    write(&w.gh.join("list.json"), &list.to_string());
    write(&w.gh.join("view.json"), r#"{"statusCheckRollup":[],"mergeable":"CONFLICTING"}"#);
    let found = round(&w.tools, &w.main, &w.env, REPO, &branches, &w.tmp).await.expect("a round");
    assert!(
        found.get("caracas").is_some_and(|pr| !pr.conflicts),
        "a merged PR has no conflicts: {found:?}"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_round_that_fails_says_one_of_the_three_texts() {
    let w = World::new();
    let branches = ["caracas".to_string()];
    let run = || round(&w.tools, &w.main, &w.env, REPO, &branches, &w.tmp);

    fail(&w.gh, "pr-list", 4, "To get started with GitHub CLI, please run:  gh auth login\n");
    let error = run().await.expect_err("no login");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, NOT_LOGGED_IN));
    fail(&w.gh, "pr-list", 1, "error connecting to api.github.com\n");
    assert_eq!(run().await.expect_err("no network").message, NO_ANSWER);
    fail(
        &w.gh,
        "pr-list",
        1,
        "GraphQL: Could not resolve to a Repository with the name 'acme/app' (/Users/ana)\n",
    );
    assert_eq!(run().await.expect_err("no repository").message, GH_FAILED);
    std::fs::remove_file(w.gh.join("pr-list.status")).expect("no failure");

    // The list is not JSON.
    write(&w.gh.join("list.json"), "<html>Unicorn!</html>");
    assert_eq!(run().await.expect_err("not json").message, GH_FAILED);
    // The list works and the checks fail: the round fails.
    write(
        &w.gh.join("list.json"),
        &json!([listed(12, "caracas", "OPEN", "2026-11-12T10:00:00Z")]).to_string(),
    );
    fail(&w.gh, "pr-view", 1, "HTTP 503: Service Unavailable\n");
    let error = run().await.expect_err("the checks failed");
    assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, NO_ANSWER));
    assert_eq!(names_in(&w.tmp), [""; 0]);
}

// ------------------------------------------------- through the engine

/// Makes the project one of GitHub for the engine: the origin of its row,
/// and a login for its organization. The remote of git stays the bare
/// repository of the test, so nothing leaves this machine.
fn on_github(w: &EngineWorld, project: &pb::Project, with_login: bool) {
    let store = w.store.lock().expect("lock");
    let mut row = store.project(&project.project_id).expect("read").expect("the project");
    row.origin_url = "git@github.com:acme/app.git".into();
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

fn push_body(workspace_id: &str) -> Body {
    Body::PushBranch(pb::PushBranch {
        workspace_id: workspace_id.into(),
        force: false,
    })
}

fn create_body(workspace_id: &str) -> Body {
    Body::CreatePullRequest(pb::CreatePullRequest {
        workspace_id: workspace_id.into(),
        title: "A title".into(),
        body: "A body".into(),
        draft: false,
    })
}

fn commit_in(folder: &Path, name: &str) {
    write(&folder.join(name), name);
    git(folder, &["add", name]);
    git(folder, &["commit", "-q", "-m", name]);
}

/// The lead's wiring: it passes before the card is built.
#[tokio::test(flavor = "multi_thread")]
async fn p60_the_engine_refuses_a_push_with_no_github_origin_or_no_login() {
    let w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    commit_in(&w.folder(id), "one.txt");

    // The origin is a path of this host.
    for body in [push_body(id), create_body(id)] {
        let error = w.run(body).await.expect_err("no GitHub origin");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
        assert_eq!(error.message, "this project has no GitHub origin");
    }
    on_github(&w, &project, false);
    for body in [push_body(id), create_body(id)] {
        let error = w.run(body).await.expect_err("no login");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
        assert_eq!(error.message, "the organization of this project has no GitHub login");
    }
    on_github(&w, &project, true);
    for state in [WorkspaceState::Archiving, WorkspaceState::Archived, WorkspaceState::Failed] {
        w.set_state(id, state);
        for body in [push_body(id), create_body(id)] {
            let error = w.run(body).await.expect_err("not ready");
            assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{state:?}");
        }
    }
    // A plain folder has no branch.
    let folder = w.top.join("home/Code/notes");
    write(&folder.join("todo.md"), "- one\n");
    let plain = w.open(&folder).await;
    let only = w.only_workspace(&plain.project_id);
    let error = w.run(push_body(&only.workspace_id)).await.expect_err("a plain folder");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);

    assert_eq!(branch_at(&w.origin("alpha"), &workspace.branch), None, "nothing was pushed");
    assert_eq!(calls_in(&gh), [""; 0], "gh never ran");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_the_engine_pushes_and_a_push_sent_again_gets_the_first_answer() {
    let w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    let folder = w.folder(id);
    on_github(&w, &project, true);
    commit_in(&folder, "one.txt");
    let head = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();

    // No pull request: `done`.
    let command_id = new_id();
    assert_eq!(w.run_with(&command_id, push_body(id)).await, Ok(Outcome::Done(pb::Done {})));
    assert_eq!(branch_at(&w.origin("alpha"), &workspace.branch), Some(head));
    // `git` and `gh` had the login of the organization of the workspace.
    let places = std::fs::read_to_string(gh.join("where")).expect("where");
    let login = w.top.join("root/state/gh");
    for line in places.lines() {
        let (cwd, config) = line.split_once('|').expect("two parts");
        assert_eq!(cwd, folder.to_str().expect("utf-8"));
        assert!(config.starts_with(login.to_str().expect("utf-8")), "{config}");
    }
    // The same command again: the stored answer, and no second run.
    let calls = calls_in(&gh).len();
    assert_eq!(w.run_with(&command_id, push_body(id)).await, Ok(Outcome::Done(pb::Done {})));
    assert_eq!(calls_in(&gh).len(), calls);

    // With an open pull request the answer is that one.
    write(
        &gh.join("list.json"),
        &json!([listed(12, &workspace.branch, "OPEN", "2026-11-12T10:00:00Z")]).to_string(),
    );
    write(&gh.join("view.json"), ROLLUP);
    commit_in(&folder, "two.txt");
    assert_eq!(w.run(push_body(id)).await, Ok(Outcome::PullRequest(twelve_with_checks())));
    // `create_pull_request` finds it.
    let found = w.run(create_body(id)).await;
    assert_eq!(
        found,
        Ok(Outcome::PullRequest(pb::PullRequest {
            existed: true,
            ..twelve_with_checks()
        }))
    );
    assert_eq!(w.tmp_files(), [""; 0]);
    w.registry.shutdown().await;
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

#[tokio::test(flavor = "multi_thread")]
async fn e44_the_git_stream_shows_the_pull_request_of_the_branch() {
    let w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    on_github(&w, &project, true);
    commit_in(&w.folder(id), "one.txt");
    write(
        &gh.join("list.json"),
        &json!([listed(12, &workspace.branch, "OPEN", "2026-11-12T10:00:00Z")]).to_string(),
    );
    write(&gh.join("view.json"), ROLLUP);

    let mut states = w.engine.watch_git(id.clone()).await.expect("subscribe");
    // The answer of the subscribe waits for no round.
    let first = states.borrow().clone();
    assert_eq!((first.unpushed, first.pr_error.as_str()), (1, ""));
    let state = state_where(&mut states, |state| state.pull_request.is_some()).await;
    assert_eq!(state.pull_request, Some(twelve_with_checks()));
    assert_eq!((state.unpushed, state.pr_error.as_str()), (1, ""));
    let calls = calls_in(&gh);
    assert_eq!(calls.len(), 2, "one list and the checks of the one watched branch: {calls:?}");
    assert!(calls[0].starts_with("[pr][list][--repo][acme/app][--state][all]"), "{}", calls[0]);
    // The round ran in the main folder.
    let places = std::fs::read_to_string(gh.join("where")).expect("where");
    assert!(
        places
            .lines()
            .all(|line| line.starts_with(&format!("{}|", w.main("alpha").display()))),
        "{places}"
    );

    // A push shows at once: nothing is left to push.
    write(&gh.join("list.json"), "[]");
    assert_eq!(w.run(push_body(id)).await, Ok(Outcome::Done(pb::Done {})));
    let state = state_where(&mut states, |state| state.unpushed == 0).await;
    assert_eq!(
        state.pull_request,
        Some(twelve_with_checks()),
        "the last state stays until the next round"
    );
    assert_eq!(w.tmp_files(), [""; 0]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e44_a_round_that_fails_sets_pr_error_and_stops_no_stream() {
    let w = EngineWorld::new(GH).await;
    let gh = gh_folder(&w.top);
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    on_github(&w, &project, true);
    fail(&gh, "pr-list", 4, "To get started with GitHub CLI, please run:  gh auth login\n");

    let mut states = w.engine.watch_git(id.clone()).await.expect("subscribe");
    let state = state_where(&mut states, |state| !state.pr_error.is_empty()).await;
    assert_eq!(state.pr_error, NOT_LOGGED_IN);
    assert_eq!(state.pull_request, None);
    // The stream goes on: a commit is counted at the next look.
    assert_eq!((state.branch.as_str(), state.unpushed), (workspace.branch.as_str(), 0));
    commit_in(&w.folder(id), "one.txt");
    let mut again = w.engine.watch_git(id.clone()).await.expect("a second subscribe");
    let state = state_where(&mut again, |state| state.unpushed == 1).await;
    assert_eq!(state.pr_error, NOT_LOGGED_IN);
    w.registry.shutdown().await;
}
