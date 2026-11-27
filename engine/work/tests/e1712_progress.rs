//! Card E1712: the progress of a workspace (CONTRACTS-17.md 7). The table
//! test of the pure function (7.1 to 7.3), the reading of
//! `.context/review.json` (7.4 rule 2), the answers and their resets (7.4
//! rule 3), `answer_test_item` and its prompt (7.4 rule 4), the publish
//! rule (7.6), and protocol 1, which gets nothing of it (6.1).
//!
//! The tests named `e1712_live_` run a whole engine: its progress loop reads
//! `GitWatch::latest` and `GitWatch::changes` (card E1711, 8.3), so they
//! pass once E1711 is merged. The rest are pure.

mod common;

use std::path::Path;
use std::time::{Duration, Instant};

use common::claude_world::ClaudeWorld;
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, write};
use pitwall_core::limits::{
    PROGRESS_EVERY, REVIEW_FILE_MAX_BYTES, TEST_ITEMS_MAX, TEST_LATER_FOR, TEST_NOTE_MAX_BYTES, TEST_TEXT_MAX_BYTES,
};
use pitwall_net::version::{HostNumbers, check_command};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::{
    CheckState, ErrorCode, LeftState, LeftWho, PullRequestState, SessionState, TestAnswer, WaitsOn, WorkspaceStage,
};
use pitwall_store::test_answers::TestAnswerRow;
use pitwall_work::progress::{
    Facts, READING_GIT, Review, ReviewError, ReviewItem, TEST_STEPS_MAX, fix_prompt, progress, read_review, test_items,
};
use serde_json::json;

// ------------------------------------------------------- the table (7.1 to 7.3)

const PR: &str = "https://github.com/o/r/pull/7";

fn chat(state: SessionState, pending_approvals: u32, active_ms: u64) -> pb::Chat {
    pb::Chat {
        chat_id: new_id(),
        workspace_id: "w".into(),
        state: state as i32,
        pending_approvals,
        active_ms,
        ..Default::default()
    }
}

fn git_state(ahead: u32, uncommitted: u32, unpushed: u32, pull_request: Option<pb::PullRequest>) -> Option<pb::GitState> {
    Some(pb::GitState {
        branch: "ana/caracas".into(),
        ahead,
        uncommitted,
        unpushed,
        pull_request,
        ..Default::default()
    })
}

fn check(name: &str, state: CheckState, url: &str) -> pb::Check {
    pb::Check {
        name: name.into(),
        state: state as i32,
        url: url.into(),
    }
}

fn pull(
    state: PullRequestState,
    checks: Vec<pb::Check>,
    review_decision: &str,
    merge_state: &str,
    conflicts: bool,
) -> Option<pb::PullRequest> {
    Some(pb::PullRequest {
        number: 7,
        url: PR.into(),
        state: state as i32,
        checks,
        conflicts,
        review_decision: review_decision.into(),
        merge_state: merge_state.into(),
        ..Default::default()
    })
}

fn item(id: &str, title: &str, answer: TestAnswer) -> pb::TestItem {
    pb::TestItem {
        id: id.into(),
        title: title.into(),
        answer: answer as i32,
        ..Default::default()
    }
}

fn facts(chats: Vec<pb::Chat>, git: Option<pb::GitState>, tests: Vec<pb::TestItem>) -> Facts {
    Facts {
        workspace: pb::Workspace {
            workspace_id: "w".into(),
            created_ms: 100,
            ..Default::default()
        },
        chats,
        git,
        base: "main".into(),
        tests,
        now_ms: 9_000,
    }
}

use LeftState::{Done as D, NotDone as N, Unknown as U};
use LeftWho::{Agent as A, Github as G, Unspecified as X, You as Y};

type Expected<'a> = (&'a str, LeftState, LeftWho, &'a str, &'a str);

/// The rows when no git state came yet: only rows 1, 3 and 7 are known.
fn reading(agent: Expected<'static>) -> Vec<Expected<'static>> {
    let unknown = |id| (id, U, X, READING_GIT, "");
    vec![
        agent,
        unknown("committed"),
        ("questions", D, X, "", ""),
        unknown("pr_open"),
        unknown("ci"),
        unknown("preview"),
        unknown("reviews"),
        unknown("up_to_date"),
        unknown("merge"),
    ]
}

fn expect(name: &str, facts: &Facts, stage: WorkspaceStage, waits_on: WaitsOn, next: &str, idle_since_ms: u64, rows: &[Expected<'_>]) {
    let got = progress(facts);
    let got_rows: Vec<Expected<'_>> = got
        .left
        .iter()
        .map(|row| (row.id.as_str(), row.state(), row.who(), row.text.as_str(), row.url.as_str()))
        .collect();
    assert_eq!(got_rows, rows, "{name}: the rows");
    assert_eq!(
        (got.stage(), got.waits_on(), got.next.as_str(), got.idle_since_ms),
        (stage, waits_on, next, idle_since_ms),
        "{name}"
    );
    assert_eq!((got.workspace_id.as_str(), got.updated_ms), ("w", 9_000), "{name}");
    assert_eq!(got.tests, facts.tests, "{name}: the items as they came");
}

#[test]
fn e1712_the_table_of_stages_marks_and_rows() {
    use CheckState::{Cancelled, Failed, Passed, Pending, Skipped};
    use PullRequestState::{Closed, Draft, Merged, Open};
    use SessionState::{Exited, Idle, LimitWait, RequiresAction, Running};
    use WaitsOn as W;
    use WorkspaceStage as S;
    let no_pr = |agent: Expected<'static>, committed: Expected<'static>, questions: Expected<'static>| {
        vec![
            agent,
            committed,
            questions,
            ("pr_open", N, A, "No PR yet", ""),
            ("merge", N, Y, "Merge it", ""),
        ]
    };
    let agent_done = ("agent_done", D, X, "", "");
    let committed = ("committed", D, X, "", "");
    let questions = ("questions", D, X, "", "");

    expect(
        "no git state yet",
        &facts(vec![], None, vec![]),
        S::Building,
        W::Idle,
        "",
        100,
        &reading(agent_done),
    );
    expect(
        // The lead, 25 Nov: an idea has no work yet, so no PR row, no merge row
        // and no "open the PR".
        "an idea: no commit, no change, no PR",
        &facts(vec![chat(Idle, 0, 500), chat(Exited, 0, 300)], git_state(0, 0, 0, None), vec![]),
        S::Idea,
        W::Idle,
        "",
        500,
        &[agent_done, committed, questions],
    );
    expect(
        "an agent works",
        &facts(vec![chat(Running, 0, 900)], git_state(1, 3, 2, None), vec![]),
        S::Building,
        W::Working,
        "next: the agent finishes",
        0,
        &no_pr(
            ("agent_done", N, A, "An agent is working", ""),
            ("committed", N, A, "3 files not committed, 2 commits not pushed", ""),
            questions,
        ),
    );
    expect(
        "an approval waits in a turn",
        &facts(
            vec![chat(RequiresAction, 1, 900), chat(Idle, 1, 800)],
            git_state(1, 1, 1, None),
            vec![],
        ),
        S::Building,
        W::You,
        // The lead, 25 Nov: an agent that waits for an answer waits on the owner.
        "next: answer 2 approvals",
        0,
        &no_pr(
            ("agent_done", N, Y, "An agent waits for your answer", ""),
            ("committed", N, A, "1 file not committed, 1 commit not pushed", ""),
            ("questions", N, Y, "2 approvals wait", ""),
        ),
    );
    expect(
        "one approval waits, nothing runs",
        &facts(vec![chat(Idle, 1, 800)], git_state(1, 0, 0, None), vec![]),
        S::Building,
        W::You,
        "next: answer 1 approval",
        0,
        &no_pr(agent_done, committed, ("questions", N, Y, "1 approval waits", "")),
    );
    expect(
        "stopped at the usage limit",
        &facts(vec![chat(LimitWait, 0, 800)], None, vec![]),
        S::Building,
        W::Stopped,
        "next: the agent finishes",
        0,
        &reading(("agent_done", N, A, "Waits at the usage limit", "")),
    );
    let mut failed = facts(vec![], None, vec![]);
    failed.workspace.error = Some(pb::Error {
        code: ErrorCode::ToolFailed as i32,
        message: "the setup command failed".into(),
    });
    expect("the setup failed", &failed, S::Building, W::You, "", 0, &reading(agent_done));
    expect(
        "ready for a PR",
        &facts(vec![chat(Idle, 0, 700)], git_state(2, 0, 0, None), vec![]),
        S::ReadyForPr,
        W::Idle,
        "next: open the PR",
        700,
        &no_pr(agent_done, committed, questions),
    );
    // With no origin, git gives `ahead` 0 (no `origin/<base>`) and the
    // commits since the base as `unpushed`.
    let alone = |uncommitted: u32, unpushed: u32| {
        let mut alone = facts(vec![], git_state(0, uncommitted, unpushed, None), vec![]);
        if let Some(git) = alone.git.as_mut() {
            git.no_origin = true;
        }
        alone
    };
    expect(
        "no origin, no commit: an idea, with no PR and no merge",
        &alone(0, 0),
        S::Idea,
        W::Idle,
        "",
        100,
        &[agent_done, committed, questions],
    );
    expect(
        "no origin, two commits: ready, and nowhere to push",
        &alone(0, 2),
        S::ReadyForPr,
        W::Idle,
        "",
        100,
        &[agent_done, committed, questions],
    );
    expect(
        "no origin, a change not committed",
        &alone(2, 1),
        S::Building,
        W::Idle,
        "next: commit and push",
        100,
        &[agent_done, ("committed", N, A, "2 files not committed", ""), questions],
    );
    expect(
        "an agent compacts: it works",
        &facts(vec![chat(SessionState::Compacting, 0, 900)], git_state(1, 0, 0, None), vec![]),
        S::Building,
        W::Working,
        "next: the agent finishes",
        0,
        &no_pr(("agent_done", N, A, "An agent is working", ""), committed, questions),
    );
    expect(
        "a draft whose checks fail, whose preview builds, with changes asked and conflicts",
        &facts(
            vec![],
            git_state(
                3,
                0,
                0,
                pull(
                    Draft,
                    vec![
                        check("lint", Failed, "https://ci/lint"),
                        check("test", Failed, ""),
                        check("build", Pending, ""),
                        check("Vercel", Pending, "https://vercel/building"),
                    ],
                    "CHANGES_REQUESTED",
                    "DIRTY",
                    true,
                ),
            ),
            vec![],
        ),
        S::InReview,
        W::Idle,
        "next: open the PR",
        100,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", N, A, "Draft", PR),
            ("ci", N, A, "2 checks fail: lint, test", "https://ci/lint"),
            ("preview", N, G, "The preview builds", "https://vercel/building"),
            ("reviews", N, A, "Changes asked", PR),
            ("up_to_date", N, A, "Conflicts with main", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
    expect(
        "open, checks run, a review waits, behind the base",
        &facts(
            vec![],
            git_state(
                3,
                0,
                0,
                pull(
                    Open,
                    vec![
                        check("build", Pending, ""),
                        check("test", Pending, ""),
                        check("lint", Pending, ""),
                        check("netlify/my-site/deploy-preview", Passed, "https://netlify/preview"),
                        check("e2e", Skipped, ""),
                        check("old", Cancelled, ""),
                    ],
                    "REVIEW_REQUIRED",
                    "BEHIND",
                    false,
                ),
            ),
            vec![],
        ),
        S::InReview,
        W::Github,
        "next: checks run",
        0,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("ci", N, G, "3 checks run", PR),
            ("preview", D, X, "", "https://netlify/preview"),
            ("reviews", N, G, "Waits for a review", PR),
            ("up_to_date", N, A, "Behind main", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
    expect(
        "one check fails, and the preview failed",
        &facts(
            vec![],
            git_state(
                1,
                0,
                0,
                pull(
                    Open,
                    vec![check("lint", Failed, ""), check("VERCEL – app", Failed, "https://vercel/failed")],
                    "",
                    "CLEAN",
                    false,
                ),
            ),
            vec![],
        ),
        S::InReview,
        W::Idle,
        "next: fix 1 check",
        100,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("ci", N, A, "1 check fails: lint", PR),
            ("preview", N, A, "The preview failed", "https://vercel/failed"),
            ("up_to_date", D, X, "", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
    expect(
        "only the preview's check, and it failed: no CI row",
        &facts(
            vec![],
            git_state(1, 0, 0, pull(Open, vec![check("Vercel", Failed, "")], "", "", false)),
            vec![],
        ),
        S::InReview,
        W::Idle,
        "next: fix the preview",
        100,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("preview", N, A, "The preview failed", PR),
            ("up_to_date", D, X, "", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
    let preview_only = |state: CheckState| {
        facts(
            vec![],
            git_state(1, 0, 0, pull(Open, vec![check("Vercel", state, "https://vercel/x")], "", "", false)),
            vec![],
        )
    };
    let with_preview = |preview: Expected<'static>| {
        vec![
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            preview,
            ("up_to_date", D, X, "", PR),
            ("merge", N, Y, "Merge it", PR),
        ]
    };
    expect(
        "a cancelled preview failed",
        &preview_only(Cancelled),
        S::InReview,
        W::Idle,
        "next: fix the preview",
        100,
        &with_preview(("preview", N, A, "The preview failed", "https://vercel/x")),
    );
    for state in [Skipped, CheckState::Unspecified] {
        expect(
            "a preview that only skipped is not done",
            &preview_only(state),
            S::InReview,
            W::Idle,
            "next: fix the preview",
            100,
            &with_preview(("preview", N, A, "The preview was skipped", PR)),
        );
    }
    expect(
        "one check runs",
        &facts(
            vec![],
            git_state(1, 0, 0, pull(Open, vec![check("lint", Pending, "")], "", "", false)),
            vec![],
        ),
        S::InReview,
        W::Github,
        "next: checks run",
        0,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("ci", N, G, "1 check runs", PR),
            ("up_to_date", D, X, "", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
    let green = || pull(Open, vec![check("lint", Passed, "")], "APPROVED", "CLEAN", false);
    let reviewed = |tested: Expected<'static>| {
        vec![
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("ci", D, X, "", PR),
            tested,
            ("reviews", D, X, "", PR),
            ("up_to_date", D, X, "", PR),
            ("merge", N, Y, "Merge it", PR),
        ]
    };
    expect(
        "the owner tests: the first open item is next",
        &facts(
            vec![],
            git_state(1, 0, 0, green()),
            vec![
                item("a", "Sign in", TestAnswer::Works),
                item("b", "Billing", TestAnswer::Later),
                item("c", "Sign-up form", TestAnswer::Open),
            ],
        ),
        S::InReview,
        W::You,
        "next: you test \u{201c}Sign-up form\u{201d}",
        0,
        &reviewed(("tested", N, Y, "2 of 3 to test", PR)),
    );
    expect(
        "only an item for later",
        &facts(vec![], git_state(1, 0, 0, green()), vec![item("b", "Billing", TestAnswer::Later)]),
        S::InReview,
        W::You,
        "next: you test \u{201c}Billing\u{201d}",
        0,
        &reviewed(("tested", N, Y, "1 of 1 to test", PR)),
    );
    expect(
        "an item does not work: the agent fixes it",
        &facts(
            vec![chat(Idle, 0, 400)],
            git_state(1, 0, 0, green()),
            vec![
                item("a", "Sign in", TestAnswer::Open),
                item("c", "Sign-up form", TestAnswer::DoesNotWork),
            ],
        ),
        S::InReview,
        W::Idle,
        "next: the agent fixes Sign-up form",
        400,
        &reviewed(("tested", N, A, "The agent fixes: Sign-up form", PR)),
    );
    let ready = || {
        pull(
            Open,
            vec![check("lint", Passed, ""), check("Vercel", Passed, "https://vercel/ready")],
            "APPROVED",
            "CLEAN",
            false,
        )
    };
    expect(
        "ready to merge",
        &facts(
            vec![chat(Idle, 0, 400)],
            git_state(1, 0, 0, ready()),
            vec![item("a", "Sign in", TestAnswer::Works)],
        ),
        S::ReadyToMerge,
        W::You,
        "next: you merge",
        0,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("ci", D, X, "", PR),
            ("preview", D, X, "", "https://vercel/ready"),
            ("tested", D, X, "", PR),
            ("reviews", D, X, "", PR),
            ("up_to_date", D, X, "", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
    expect(
        "ready but an agent works again",
        &facts(vec![chat(Running, 0, 400)], git_state(1, 0, 0, ready()), vec![]),
        S::InReview,
        W::Working,
        "next: the agent finishes",
        0,
        &[
            ("agent_done", N, A, "An agent is working", ""),
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("ci", D, X, "", PR),
            ("preview", D, X, "", "https://vercel/ready"),
            ("reviews", D, X, "", PR),
            ("up_to_date", D, X, "", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
    expect(
        "merged",
        &facts(
            vec![chat(Idle, 0, 400)],
            git_state(2, 0, 0, pull(Merged, vec![check("lint", Passed, "")], "APPROVED", "", false)),
            vec![],
        ),
        S::Merged,
        W::Nobody,
        "",
        0,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", D, X, "", PR),
            ("ci", D, X, "", PR),
            ("reviews", D, X, "", PR),
            ("merge", D, X, "", PR),
        ],
    );
    expect(
        "closed without a merge",
        &facts(vec![], git_state(2, 0, 0, pull(Closed, vec![], "", "", false)), vec![]),
        S::Closed,
        W::Nobody,
        "next: open the PR",
        0,
        &[
            agent_done,
            committed,
            questions,
            ("pr_open", N, A, "No PR yet", PR),
            ("merge", N, Y, "Merge it", PR),
        ],
    );
}

// ------------------------------------------------- the answers (7.4 rule 3)

fn review_item(id: &str, title: &str, url: &str) -> ReviewItem {
    ReviewItem {
        id: id.into(),
        title: title.into(),
        url: url.into(),
        steps: vec!["Open it".into()],
        expect: "It works".into(),
    }
}

fn answer_row(item_id: &str, answer: TestAnswer, title: &str, url: &str, answered_ms: u64, later_until_ms: u64) -> TestAnswerRow {
    TestAnswerRow {
        workspace_id: "w".into(),
        item_id: item_id.into(),
        answer,
        note: if answer == TestAnswer::DoesNotWork {
            "It shows an error".into()
        } else {
            String::new()
        },
        title: title.into(),
        url: url.into(),
        answered_ms,
        later_until_ms,
    }
}

#[test]
fn e1712_answers_hold_until_their_reset() {
    let review = Review {
        items: vec![
            review_item("works", "Sign in", "/login"),
            review_item("renamed", "Sign in again", "/login"),
            review_item("moved", "Billing", "/billing/new"),
            review_item("broken", "Sign-up", "/signup"),
            review_item("fixed", "Profile", "/me"),
            review_item("later", "Settings", "/settings"),
            review_item("new", "Search", "/search"),
        ],
        modified_ms: 5_000,
    };
    let answers = [
        answer_row("works", TestAnswer::Works, "Sign in", "/login", 1_000, 0),
        // WORKS was given to another title or another address.
        answer_row("renamed", TestAnswer::Works, "Sign in", "/login", 1_000, 0),
        answer_row("moved", TestAnswer::Works, "Billing", "/billing", 1_000, 0),
        // DOES_NOT_WORK after the file was written, and before.
        answer_row("broken", TestAnswer::DoesNotWork, "Sign-up", "/signup", 6_000, 0),
        answer_row("fixed", TestAnswer::DoesNotWork, "Profile", "/me", 4_000, 0),
        answer_row("later", TestAnswer::Later, "Settings", "/settings", 1_000, 10_000),
        // An answer to an item that the file no longer has.
        answer_row("gone", TestAnswer::Works, "Gone", "", 1_000, 0),
    ];
    let answer_of = |now_ms: u64| -> Vec<(String, TestAnswer)> {
        test_items(&review, &answers, now_ms)
            .into_iter()
            .map(|item| (item.id.clone(), item.answer()))
            .collect()
    };
    let named =
        |list: &[(&str, TestAnswer)]| -> Vec<(String, TestAnswer)> { list.iter().map(|(id, answer)| (id.to_string(), *answer)).collect() };
    assert_eq!(
        answer_of(9_999),
        named(&[
            ("works", TestAnswer::Works),
            ("renamed", TestAnswer::Open),
            ("moved", TestAnswer::Open),
            ("broken", TestAnswer::DoesNotWork),
            ("fixed", TestAnswer::Open),
            ("later", TestAnswer::Later),
            ("new", TestAnswer::Open),
        ])
    );
    // LATER ends at `later_until_ms`.
    assert_eq!(answer_of(10_000)[5], ("later".to_string(), TestAnswer::Open));

    let items = test_items(&review, &answers, 9_999);
    let broken = &items[3];
    assert_eq!(
        (broken.note.as_str(), broken.answered_ms, broken.later_until_ms),
        ("It shows an error", 6_000, 0)
    );
    assert_eq!((items[5].answered_ms, items[5].later_until_ms), (1_000, 10_000));
    // An item that is open again carries no answer of before.
    let fixed = &items[4];
    assert_eq!((fixed.note.as_str(), fixed.answered_ms), ("", 0));
    // The texts of the file, as they are.
    assert_eq!(
        (
            items[0].title.as_str(),
            items[0].url.as_str(),
            items[0].steps.as_slice(),
            items[0].expect.as_str()
        ),
        ("Sign in", "/login", &["Open it".to_string()][..], "It works")
    );
}

// ------------------------------------------------- the file (7.4 rule 2)

fn review_file(folder: &Path, text: &str) {
    write(&folder.join(".context/review.json"), text);
}

#[test]
fn e1712_the_review_file_is_read_by_its_rules() {
    let dir = tempfile::tempdir().expect("temp dir");
    let folder = dir.path();
    // No `.context`, then no file: no items, and no complaint.
    assert_eq!(read_review(folder), Ok(Review::default()));
    std::fs::create_dir(folder.join(".context")).expect("folder");
    assert_eq!(read_review(folder), Ok(Review::default()));

    let long = "é".repeat(400);
    let file = json!({
        "items": [
            {"id": "signup", "title": "Test the new sign-up form", "url": "/signup",
             "steps": ["Sign up with a new email", long], "expect": "You land on the dashboard", "proof": "shot.png"},
            {"title": long, "url": "https://preview.example.com/a", "expect": long},
            {"title": "Plain http", "url": "http://localhost:4312/x"},
            {"title": "Not an address", "url": "javascript:alert(1)"},
            {"title": "Relative", "url": "signup"},
            {"title": "No url"}
        ]
    });
    review_file(folder, &file.to_string());
    let review = read_review(folder).expect("a good file");
    let cut = "é".repeat(TEST_TEXT_MAX_BYTES / 2);
    assert_eq!(
        review.items,
        [
            ReviewItem {
                id: "signup".into(),
                title: "Test the new sign-up form".into(),
                url: "/signup".into(),
                steps: vec!["Sign up with a new email".into(), cut.clone()],
                expect: "You land on the dashboard".into(),
            },
            ReviewItem {
                id: "1".into(),
                title: cut.clone(),
                url: "https://preview.example.com/a".into(),
                steps: vec![],
                expect: cut.clone(),
            },
            ReviewItem {
                id: "2".into(),
                title: "Plain http".into(),
                url: "http://localhost:4312/x".into(),
                ..Default::default()
            },
            ReviewItem {
                id: "3".into(),
                title: "Not an address".into(),
                ..Default::default()
            },
            ReviewItem {
                id: "4".into(),
                title: "Relative".into(),
                ..Default::default()
            },
            ReviewItem {
                id: "5".into(),
                title: "No url".into(),
                ..Default::default()
            },
        ]
    );
    // A text is cut at a character boundary: a two-byte character is never split.
    let odd = format!("a{}", "é".repeat(300));
    review_file(folder, &json!({"items": [{"title": odd}]}).to_string());
    let title = read_review(folder).expect("read").items[0].title.clone();
    assert_eq!(title.len(), TEST_TEXT_MAX_BYTES - 1);
    // Its modification time, to the millisecond.
    let modified = std::fs::metadata(folder.join(".context/review.json"))
        .and_then(|meta| meta.modified())
        .expect("mtime")
        .duration_since(std::time::UNIX_EPOCH)
        .expect("after 1970")
        .as_millis() as u64;
    assert_eq!(read_review(folder).expect("read").modified_ms, modified);

    // At most TEST_ITEMS_MAX items.
    let many: Vec<_> = (0..TEST_ITEMS_MAX + 5).map(|n| json!({"title": format!("Item {n}")})).collect();
    review_file(folder, &json!({ "items": many }).to_string());
    let items = read_review(folder).expect("read").items;
    assert_eq!(items.len(), TEST_ITEMS_MAX);
    assert_eq!(items[TEST_ITEMS_MAX - 1].title, format!("Item {}", TEST_ITEMS_MAX - 1));

    // The size limit: the last byte that fits, and one more.
    let body = json!({"items": [{"title": "Big"}]}).to_string();
    let fits = format!("{body}{}", " ".repeat(REVIEW_FILE_MAX_BYTES as usize - body.len()));
    review_file(folder, &fits);
    assert_eq!(read_review(folder).expect("at the limit").items.len(), 1);
    review_file(folder, &format!("{fits} "));
    assert_eq!(
        read_review(folder),
        Err(ReviewError::TooBig(REVIEW_FILE_MAX_BYTES + 1)),
        "a file above the limit is no items"
    );

    // Not JSON, and JSON of another shape.
    for bad in [
        "not json",
        "[]",
        r#"{"items": {}}"#,
        r#"{"things": []}"#,
        r#"{"items": [{"id": "a"}]}"#,
        r#"{"items": [{"title": 3}]}"#,
        r#"{"items": [{"title": "a", "steps": "one"}]}"#,
        r#"{"items": ["a"]}"#,
    ] {
        review_file(folder, bad);
        assert!(matches!(read_review(folder), Err(ReviewError::Shape(_))), "{bad} is no items");
    }
    // The parser's words in the log are cut.
    review_file(folder, &format!(r#"{{"items": [{{"title": "a", "{}": }}]}}"#, "k".repeat(5_000)));
    let Err(ReviewError::Shape(words)) = read_review(folder) else {
        panic!("not JSON")
    };
    assert!(words.len() <= 200, "{} bytes", words.len());
}

#[test]
fn e1712_an_address_of_the_agent_never_leads_to_another_host() {
    let dir = tempfile::tempdir().expect("temp dir");
    let folder = dir.path();
    let urls = [
        ("/signup", "/signup"),
        ("/settings/billing?tab=2#plan", "/settings/billing?tab=2#plan"),
        ("https://preview.example.com/a", "https://preview.example.com/a"),
        ("http://localhost:4312/x", "http://localhost:4312/x"),
        // A browser reads these as another host.
        ("//evil.com/x", ""),
        ("/\\evil.com", ""),
        ("/\t/evil.com", ""),
        // A control, a space or a bidi character anywhere.
        ("/sign up", ""),
        ("/signup\n", ""),
        ("https://a.example.com/\u{0}x", ""),
        ("https://a.example.com/\u{202e}x", ""),
        ("/x\u{a0}y", ""),
        // Not an address of the rule.
        ("javascript:alert(1)", ""),
        ("signup", ""),
        ("ftp://a.example.com/", ""),
        ("HTTPS://A.EXAMPLE.COM/", ""),
    ];
    let items: Vec<_> = urls
        .iter()
        .enumerate()
        .map(|(n, (url, _))| json!({"id": format!("u{n}"), "title": "t", "url": url}))
        .collect();
    review_file(folder, &json!({ "items": items }).to_string());
    let got: Vec<String> = read_review(folder).expect("read").items.into_iter().map(|item| item.url).collect();
    let want: Vec<String> = urls.iter().map(|(_, kept)| kept.to_string()).collect();
    assert_eq!(got, want);
}

#[test]
fn e1712_the_texts_of_the_agent_are_cleaned_and_its_items_capped() {
    let dir = tempfile::tempdir().expect("temp dir");
    let folder = dir.path();
    let steps: Vec<String> = (0..TEST_STEPS_MAX + 3).map(|n| format!("Step {n}")).collect();
    let file = json!({
        "items": [
            {"id": format!("{}\u{1b}", "i".repeat(100)), "title": "  Sign\nup\tform \u{202e}evil\u{7}  ",
             "steps": steps, "expect": "Line one\nLine\ttwo\r\u{2066}\u{1b}[31m"},
            {"id": "same", "title": "First"},
            {"id": "same", "title": "Second, dropped"},
            {"title": "Index id"},
            {"id": "\u{200f}", "title": "Only a bidi id"}
        ]
    });
    review_file(folder, &file.to_string());
    let items = read_review(folder).expect("read").items;
    assert_eq!(items[0].id, "i".repeat(64), "an id is cut to 64 bytes, its control taken out");
    assert_eq!(items[0].title, "Sign up form evil", "one line, no control, no bidi");
    assert_eq!(items[0].steps.len(), TEST_STEPS_MAX);
    assert_eq!(items[0].steps[TEST_STEPS_MAX - 1], format!("Step {}", TEST_STEPS_MAX - 1));
    assert_eq!(items[0].expect, "Line one\nLine two[31m", "a line break stays");
    let ids: Vec<(&str, &str)> = items.iter().map(|item| (item.id.as_str(), item.title.as_str())).collect();
    assert_eq!(
        ids[1..],
        [("same", "First"), ("3", "Index id"), ("4", "Only a bidi id")],
        "the first of two items with one ID counts"
    );
}

#[test]
fn e1712_the_review_file_is_never_followed_through_a_link() {
    let dir = tempfile::tempdir().expect("temp dir");
    let good = json!({"items": [{"title": "Secret"}]}).to_string();
    let elsewhere = dir.path().join("elsewhere");
    write(&elsewhere.join("review.json"), &good);

    // The file is a link.
    let one = dir.path().join("one");
    std::fs::create_dir_all(one.join(".context")).expect("folder");
    std::os::unix::fs::symlink(elsewhere.join("review.json"), one.join(".context/review.json")).expect("link");
    assert_eq!(read_review(&one), Err(ReviewError::Link), "a link is no items");

    // The folder `.context` is a link.
    let two = dir.path().join("two");
    std::fs::create_dir_all(&two).expect("folder");
    std::os::unix::fs::symlink(&elsewhere, two.join(".context")).expect("link");
    assert_eq!(read_review(&two), Err(ReviewError::NotAFolder), "a linked .context is no items");
    // `.context` is a file.
    let five = dir.path().join("five");
    write(&five.join(".context"), "a file");
    assert_eq!(read_review(&five), Err(ReviewError::NotAFolder));

    // Not a regular file: a folder, and a pipe that nobody writes to (the
    // read must not wait for a writer).
    let three = dir.path().join("three");
    std::fs::create_dir_all(three.join(".context/review.json")).expect("folder");
    assert_eq!(read_review(&three), Err(ReviewError::NotAFile), "a folder is no items");
    let four = dir.path().join("four");
    std::fs::create_dir_all(four.join(".context")).expect("folder");
    let made = std::process::Command::new("mkfifo")
        .arg(four.join(".context/review.json"))
        .status()
        .expect("mkfifo runs");
    assert!(made.success());
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let _ = tx.send(read_review(&four) == Err(ReviewError::NotAFile));
    });
    assert_eq!(rx.recv_timeout(Duration::from_secs(5)), Ok(true), "a pipe is no items, at once");
}

#[test]
fn e1712_the_prompt_of_an_item_that_does_not_work() {
    // A quote in the title cannot end the quote of the prompt.
    assert_eq!(
        fix_prompt("The \"Save\" button", ""),
        "The owner tested \"The \\\"Save\\\" button\" and it does not work. Fix it, then write .context/review.json again."
    );
    assert_eq!(
        fix_prompt("Test the new sign-up form", "The button does nothing"),
        "The owner tested \"Test the new sign-up form\" and it does not work: The button does nothing. \
         Fix it, then write .context/review.json again."
    );
}

// ------------------------------------------------------- protocol 1 (6.1)

#[test]
fn e1712_protocol_1_gets_nothing_of_it() {
    let progress = pb::WorkspaceProgress {
        workspace_id: "w".into(),
        stage: WorkspaceStage::Idea as i32,
        ..Default::default()
    };
    let mut snapshot = pb::HostSnapshot {
        workspace_progress: vec![progress.clone()],
        ..Default::default()
    };
    let mut old = HostNumbers::start(1, 10, &mut snapshot);
    assert!(snapshot.workspace_progress.is_empty(), "the snapshot of protocol 1 has no progress");
    assert_eq!(old.number(11, &Event::WorkspaceProgressUpserted(progress.clone())), None);
    let removed = Event::WorkspaceRemoved(pb::Removed { id: "w".into() });
    assert_eq!(old.number(12, &removed), Some(11), "no gap where the progress was");

    let mut snapshot = pb::HostSnapshot {
        workspace_progress: vec![progress.clone()],
        ..Default::default()
    };
    let mut new = HostNumbers::start(2, 10, &mut snapshot);
    assert_eq!(snapshot.workspace_progress, std::slice::from_ref(&progress));
    assert_eq!(new.number(11, &Event::WorkspaceProgressUpserted(progress)), Some(11));

    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::AnswerTestItem(pb::AnswerTestItem::default())),
    };
    let refused = check_command(1, &command).expect_err("protocol 1");
    assert_eq!(
        (refused.code, refused.message.as_str()),
        (ErrorCode::InvalidArgument, "This command needs protocol 2.")
    );
    assert!(check_command(2, &command).is_ok());
}

// ---------------------------------------------- a whole engine (needs E1711)

const TWO_ITEMS: &str = r#"{"items": [
    {"id": "signup", "title": "Test the new sign-up form", "url": "/signup", "steps": ["Sign up with a new email"], "expect": "You land on the dashboard"},
    {"id": "billing", "title": "Billing", "url": "https://preview.example.com/billing"}
]}"#;

fn snapshot_progress(w: &EngineWorld, workspace_id: &str) -> Option<pb::WorkspaceProgress> {
    w.registry
        .subscribe_host()
        .snapshot
        .workspace_progress
        .into_iter()
        .find(|progress| progress.workspace_id == workspace_id)
}

/// Waits until the progress of the workspace in the snapshot is `what`.
async fn progress_until(
    w: &EngineWorld,
    workspace_id: &str,
    what: &str,
    done: impl Fn(&pb::WorkspaceProgress) -> bool,
) -> pb::WorkspaceProgress {
    let deadline = Instant::now() + PATIENCE;
    loop {
        if let Some(progress) = snapshot_progress(w, workspace_id)
            && done(&progress)
        {
            return progress;
        }
        assert!(Instant::now() < deadline, "never: {what}: {:?}", snapshot_progress(w, workspace_id));
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

fn answer_body(workspace_id: &str, item_id: &str, answer: TestAnswer, note: &str) -> Body {
    Body::AnswerTestItem(pb::AnswerTestItem {
        workspace_id: workspace_id.into(),
        item_id: item_id.into(),
        answer: answer as i32,
        note: note.into(),
    })
}

async fn answer(w: &EngineWorld, workspace_id: &str, item_id: &str, answer: TestAnswer, note: &str) {
    match w.run(answer_body(workspace_id, item_id, answer, note)).await {
        Ok(Outcome::Done(_)) => {}
        other => panic!("answer_test_item: {other:?}"),
    }
}

fn answers_of(item: &[pb::TestItem]) -> Vec<(&str, TestAnswer)> {
    item.iter().map(|item| (item.id.as_str(), item.answer())).collect()
}

fn stored(w: &EngineWorld, workspace_id: &str) -> Vec<TestAnswerRow> {
    w.store.lock().expect("lock").test_answers(workspace_id).expect("read")
}

#[tokio::test(flavor = "multi_thread")]
async fn e1712_live_answers_are_stored_and_published_before_done() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    // A new workspace gets its progress, with no item yet.
    let first = progress_until(&w, &id, "a first progress", |_| true).await;
    assert!(first.tests.is_empty() && first.left.iter().all(|row| row.id != "tested"));
    review_file(&w.folder(&id), TWO_ITEMS);

    let refused = |outcome: Result<Outcome, pb::Error>| outcome.expect_err("refused").code;
    let unknown = w.run(answer_body(&new_id(), "signup", TestAnswer::Works, "")).await;
    assert_eq!(refused(unknown), ErrorCode::NotFound as i32, "an unknown workspace");
    let unknown = w.run(answer_body(&id, "nothing", TestAnswer::Works, "")).await;
    assert_eq!(refused(unknown), ErrorCode::NotFound as i32, "an unknown item");
    let unspecified = w.run(answer_body(&id, "signup", TestAnswer::Unspecified, "")).await;
    assert_eq!(refused(unspecified), ErrorCode::InvalidArgument as i32);
    assert!(stored(&w, &id).is_empty());

    // WORKS: stored with the item's title and address, and in the snapshot
    // when the command answers.
    answer(&w, &id, "signup", TestAnswer::Works, "a note is only for DOES_NOT_WORK").await;
    let rows = stored(&w, &id);
    assert_eq!(rows.len(), 1);
    assert_eq!(
        (rows[0].answer, rows[0].note.as_str(), rows[0].title.as_str(), rows[0].url.as_str()),
        (TestAnswer::Works, "", "Test the new sign-up form", "/signup")
    );
    let now = snapshot_progress(&w, &id).expect("a progress");
    assert_eq!(
        answers_of(&now.tests),
        [("signup", TestAnswer::Works), ("billing", TestAnswer::Open)]
    );
    let tested = now.left.iter().find(|row| row.id == "tested").expect("the row of the tests");
    assert_eq!(
        (tested.state(), tested.who(), tested.text.as_str()),
        (LeftState::NotDone, LeftWho::You, "1 of 2 to test")
    );
    assert_eq!(now.tests[0].steps, ["Sign up with a new email"]);

    // LATER: until 12 hours from now. OPEN takes the answer back.
    let asked = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("after 1970")
        .as_millis() as u64;
    answer(&w, &id, "billing", TestAnswer::Later, "").await;
    let later = stored(&w, &id).into_iter().find(|row| row.item_id == "billing").expect("the row");
    let hours = TEST_LATER_FOR.as_millis() as u64;
    assert!(later.later_until_ms >= asked + hours && later.later_until_ms <= later.answered_ms + hours);
    answer(&w, &id, "billing", TestAnswer::Open, "").await;
    assert_eq!(stored(&w, &id).len(), 1);
    assert_eq!(
        answers_of(&snapshot_progress(&w, &id).expect("a progress").tests),
        [("signup", TestAnswer::Works), ("billing", TestAnswer::Open)]
    );

    // The agent changes the title of the item: WORKS no longer holds.
    review_file(
        &w.folder(&id),
        &TWO_ITEMS.replace("Test the new sign-up form", "Test the sign-up form"),
    );
    answer(&w, &id, "billing", TestAnswer::Open, "").await;
    assert_eq!(
        answers_of(&snapshot_progress(&w, &id).expect("a progress").tests),
        [("signup", TestAnswer::Open), ("billing", TestAnswer::Open)]
    );
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1712_live_the_progress_is_sent_when_it_changes_and_at_most_once_a_period() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    review_file(&w.folder(&id), TWO_ITEMS);
    progress_until(&w, &id, "a first progress", |_| true).await;
    // The first answer reads the file; the period of that publish ends.
    answer(&w, &id, "billing", TestAnswer::Open, "").await;
    tokio::time::sleep(PROGRESS_EVERY + Duration::from_millis(200)).await;

    let mut host = w.registry.subscribe_host();
    let mut sent = Vec::new();
    // Nothing changes: no event.
    answer(&w, &id, "billing", TestAnswer::Open, "").await;
    answer(&w, &id, "signup", TestAnswer::Works, "").await;
    answer(&w, &id, "billing", TestAnswer::Later, "").await;
    let quiet = Instant::now() + PROGRESS_EVERY * 2;
    while Instant::now() < quiet {
        if let Ok(Ok((_, Event::WorkspaceProgressUpserted(progress)))) =
            tokio::time::timeout(Duration::from_millis(100), host.events.recv()).await
            && progress.workspace_id == id
        {
            sent.push(progress);
        }
    }
    let answers: Vec<_> = sent.iter().map(|progress| answers_of(&progress.tests)).collect();
    assert_eq!(
        answers,
        [
            vec![("signup", TestAnswer::Works), ("billing", TestAnswer::Open)],
            vec![("signup", TestAnswer::Works), ("billing", TestAnswer::Later)],
        ],
        "one event for each change, none for the answer that changed nothing"
    );
    // `updated_ms` is the time of the publish.
    let gap = sent[1].updated_ms - sent[0].updated_ms;
    assert!(
        gap >= PROGRESS_EVERY.as_millis() as u64 - 5,
        "the second came {gap} ms after the first"
    );
    assert_eq!(snapshot_progress(&w, &id).expect("kept in the snapshot"), sent[1]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1712_live_a_new_review_file_reaches_the_progress_by_itself() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    progress_until(&w, &id, "a first progress", |progress| progress.tests.is_empty()).await;
    // No command and no chat: the look of every GIT_STATE_INTERVAL finds it.
    review_file(&w.folder(&id), TWO_ITEMS);
    let progress = progress_until(&w, &id, "the two items", |progress| progress.tests.len() == 2).await;
    let tested = progress.left.iter().find(|row| row.id == "tested").expect("the row of the tests");
    assert_eq!(tested.text, "2 of 2 to test");
    // A file of another shape: no items.
    review_file(&w.folder(&id), r#"{"items": "none"}"#);
    progress_until(&w, &id, "no items", |progress| progress.tests.is_empty()).await;
    w.registry.shutdown().await;
}

/// A prompt that reached the stand-in `claude` holds `text`.
fn prompted(w: &ClaudeWorld, text: &str) -> bool {
    w.prompts().iter().any(|prompt| {
        prompt["content"]
            .as_array()
            .is_some_and(|blocks| blocks.iter().any(|block| block["text"].as_str() == Some(text)))
    })
}

async fn until_prompted(w: &ClaudeWorld, text: &str) {
    let deadline = Instant::now() + PATIENCE;
    while !prompted(w, text) {
        assert!(Instant::now() < deadline, "the prompt never reached the agent: {:?}", w.prompts());
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1712_live_does_not_work_prompts_the_chat_that_was_active_last() {
    let w = ClaudeWorld::new().await;
    let id = w.c.workspace.workspace_id.clone();
    let quiet = w.claude_chat().await;
    let active = w.claude_chat().await;
    w.c.send(&active.chat_id, "go").await;
    w.c.turns(&active.chat_id, 1).await;
    review_file(&w.folder(), TWO_ITEMS);

    let note = "x".repeat(TEST_NOTE_MAX_BYTES + 10);
    answer(&w.c.w, &id, "signup", TestAnswer::DoesNotWork, &note).await;
    let row = stored(&w.c.w, &id).remove(0);
    assert_eq!((row.answer, row.note.len()), (TestAnswer::DoesNotWork, TEST_NOTE_MAX_BYTES));
    let progress = snapshot_progress(&w.c.w, &id).expect("a progress");
    assert_eq!(progress.tests[0].answer(), TestAnswer::DoesNotWork);
    assert_eq!(progress.tests[0].note.len(), TEST_NOTE_MAX_BYTES);

    let text = fix_prompt("Test the new sign-up form", &"x".repeat(TEST_NOTE_MAX_BYTES));
    until_prompted(&w, &text).await;
    // The second turn is the one of the chat that was active last.
    w.c.turns(&active.chat_id, 2).await;
    assert_eq!(
        w.c.listed(&quiet.chat_id).last_seq,
        quiet.last_seq,
        "nothing reached the other chat"
    );

    // The agent writes the file again: the item is open again.
    std::thread::sleep(Duration::from_millis(5));
    review_file(&w.folder(), TWO_ITEMS);
    answer(&w.c.w, &id, "billing", TestAnswer::Open, "").await;
    let progress = snapshot_progress(&w.c.w, &id).expect("a progress");
    assert_eq!(progress.tests[0].answer(), TestAnswer::Open);
    w.c.w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1712_live_does_not_work_in_a_workspace_with_no_chat_starts_one() {
    let w = ClaudeWorld::new().await;
    let other = w.c.w.workspace(&w.c.project.project_id).await;
    let id = other.workspace_id.clone();
    review_file(&w.c.w.folder(&id), TWO_ITEMS);
    answer(&w.c.w, &id, "billing", TestAnswer::DoesNotWork, "").await;
    let chats: Vec<pb::Chat> =
        w.c.w
            .registry
            .subscribe_host()
            .snapshot
            .chats
            .into_iter()
            .filter(|chat| chat.workspace_id == id)
            .collect();
    assert_eq!(chats.len(), 1, "a new chat");
    assert_eq!(chats[0].agent, "claude", "of the default agent");
    until_prompted(&w, &fix_prompt("Billing", "")).await;
    w.c.w.registry.shutdown().await;
}

/// Needs E1711: the git facts of a workspace that no app shows.
#[tokio::test(flavor = "multi_thread")]
async fn e1712_live_git_facts_move_the_stage() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = workspace.workspace_id.clone();
    let row = |progress: &pb::WorkspaceProgress, id: &str| progress.left.iter().find(|row| row.id == id).cloned();
    // Nothing done yet: an idea. The origin is no GitHub repository: no PR
    // ever comes, so "open the PR" stays next.
    progress_until(&w, &id, "an idea", |progress| progress.stage() == WorkspaceStage::Idea).await;

    let folder = w.folder(&id);
    write(&folder.join("one.txt"), "one");
    git(&folder, &["add", "one.txt"]);
    git(&folder, &["commit", "-q", "-m", "one"]);
    let building = progress_until(&w, &id, "building", |progress| progress.stage() == WorkspaceStage::Building).await;
    let committed = row(&building, "committed").expect("the row");
    assert_eq!(
        (committed.state(), committed.who(), committed.text.as_str()),
        (LeftState::NotDone, LeftWho::Agent, "1 commit not pushed")
    );
    assert_eq!(
        (building.waits_on(), building.next.as_str()),
        (WaitsOn::Idle, "next: commit and push")
    );

    git(&folder, &["push", "-q", "-u", "origin", &format!("HEAD:{}", workspace.branch)]);
    let ready = progress_until(&w, &id, "ready for a PR", |progress| progress.stage() == WorkspaceStage::ReadyForPr).await;
    assert_eq!(ready.next, "next: open the PR");
    w.registry.shutdown().await;
}
