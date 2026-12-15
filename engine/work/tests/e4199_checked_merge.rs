//! Only the temporary engine's stand-ins can receive these commands.
mod common;
mod support;

use bastion_core::limits::CHECKS_MAX;
use bastion_net::version::check_command;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{
    self, ErrorCode, MergeMethod, PullMergeTarget, PullRequestState, command::Body, command_result::Result as Outcome,
};
use bastion_store::{FIRST_ORGANIZATION_ID, GitLoginRow, ProjectRow, Store};
use bastion_term::registry::Upper;
use common::engine_world::{EngineWorld, PATIENCE};
use serde_json::{Value, json};
use tokio::fs;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

const HEAD: &str = "0123456789abcdef0123456789abcdef01234567";

const GIT: &str = r#"#!/bin/sh
case "$*" in
  "rev-parse --verify --quiet refs/heads/team/work") cat head ;;
  "rev-list --left-right"*) echo "0 0" ;;
  "rev-list --count"*) echo 0 ;;
  *status*|*diff*|fetch*) exit 0 ;;
  *) exit 1 ;;
esac
"#;

const GH: &str = r#"
[ -n "$GH_CONFIG_DIR" ] || exit 1
case "$*" in
  "pr view 42 --repo owner/repo --json "*baseRefName*)
    echo view >> calls
    if [ -e merged ]; then file=result; else file=view; fi
    if [ -e "hold-$file" ]; then
      : > waiting
      while [ -e "hold-$file" ]; do sleep 0.05; done
    fi
    cat "$file" ;;
  "pr merge "*)
    echo "$*" >> calls
    [ ! -e refuse ] || exit 1
    : > merged ;;
  "pr list --repo owner/repo --head team/work "*) echo '[{"number":42,"url":"https://github.com/owner/repo/pull/42","state":"OPEN","isDraft":false,"headRefName":"team/work","isCrossRepository":false}]' ;;
  "pr view 42 --repo owner/repo --json statusCheckRollup,"*) cat view ;;
  *) exit 1 ;;
esac
"#;

fn view() -> Value {
    json!({
        "number":42, "url":"https://github.com/owner/repo/pull/42", "state":"OPEN", "isDraft":false,
        "headRefName":"team/work", "isCrossRepository":false, "baseRefName":"release", "headRefOid":HEAD,
        "mergeable":"MERGEABLE", "reviewDecision":"APPROVED", "mergeStateStatus":"CLEAN",
        "statusCheckRollup":[
            {"__typename":"StatusContext","context":"deploy","state":"SUCCESS"},
            {"__typename":"CheckRun","name":"build","status":"COMPLETED","conclusion":"SUCCESS",
             "startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:02:00Z"}
        ]
    })
}

async fn update(w: &EngineWorld, change: impl FnOnce(&Store) -> TestResult + Send + 'static) -> TestResult {
    let store = w.store.clone();
    tokio::task::spawn_blocking(move || {
        let store = store.lock().map_err(|_| "store lock")?;
        change(&store)
    })
    .await?
}

async fn world() -> TestResult<(EngineWorld, PullMergeTarget)> {
    let w = EngineWorld::new_with(GH, true).await;
    fs::write(w.top.join("git-bin/git"), GIT).await?;
    let target = PullMergeTarget {
        workspace_id: new_id(),
        workspace_created_ms: 2_000,
        project_id: new_id(),
        project_created_ms: 1_000,
        organization_id: FIRST_ORGANIZATION_ID.into(),
        git_login_id: new_id(),
        repo: "owner/repo".into(),
        branch: "team/work".into(),
        number: 42,
        base: "release".into(),
        head: HEAD.into(),
    };
    let folder = w.folder(&target.workspace_id);
    fs::create_dir_all(&folder).await?;
    fs::write(folder.join("head"), HEAD).await?;
    fs::write(folder.join("view"), view().to_string()).await?;
    let mut result = view();
    result["state"] = json!("MERGED");
    result["reviewDecision"] = json!("");
    result["mergeable"] = json!("UNKNOWN");
    result["mergeStateStatus"] = json!("UNKNOWN");
    fs::write(folder.join("result"), result.to_string()).await?;
    let t = target.clone();
    update(&w, move |s| {
        let mut org = s.organization(&t.organization_id)?.ok_or("missing organization")?;
        s.insert_git_login(&GitLoginRow {
            git_login_id: t.git_login_id.clone(),
            name: "work".into(),
            created_ms: 1_000,
        })?;
        org.git_login_id = t.git_login_id;
        s.update_organization(&org)?;
        s.insert_project(&ProjectRow {
            project_id: t.project_id.clone(),
            name: "demo".into(),
            organization_id: t.organization_id,
            kind: pb::ProjectKind::Git,
            origin_url: "https://github.com/owner/repo.git".into(),
            main_path: folder.to_string_lossy().into_owned(),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            created_ms: t.project_created_ms,
            chief: false,
        })?;
        s.insert_workspace(&pb::Workspace {
            workspace_id: t.workspace_id,
            project_id: t.project_id,
            name: "work".into(),
            branch: t.branch,
            state: pb::WorkspaceState::Ready as i32,
            created_ms: t.workspace_created_ms,
            ..Default::default()
        })?;
        Ok(())
    })
    .await?;
    Ok((w, target))
}

fn prepare(t: &PullMergeTarget) -> Body {
    Body::PreparePullMerge(pb::PreparePullMerge {
        workspace_id: t.workspace_id.clone(),
        workspace_created_ms: t.workspace_created_ms,
        number: t.number,
    })
}

fn confirm(t: &PullMergeTarget) -> Body {
    Body::ConfirmPullMerge(pb::ConfirmPullMerge {
        target: Some(t.clone()),
        method: MergeMethod::Squash as i32,
    })
}

#[tokio::test]
async fn e4199_explicit_app_review_then_one_pinned_merge_even_on_resend() -> TestResult {
    let (w, t) = world().await?;
    let dir = w.folder(&t.workspace_id);
    for (body, stored) in [(prepare(&t), false), (confirm(&t), true)] {
        let rule = body.rule();
        assert!(rule.app_only && rule.beside && rule.stored == stored);
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        assert!(check_command(1, &command).is_err());
        assert!(check_command(2, &command).is_ok());
        let reply = w.engine.execute_from(command, &support::cli()).await;
        assert!(matches!(reply.result, Some(Outcome::Error(e)) if e.message == "Use the app."));
    }
    let refresh = Body::RefreshPullRequest(pb::RefreshPullRequest {
        workspace_id: t.workspace_id.clone(),
    });
    assert!(matches!(w.run(refresh).await, Ok(Outcome::PullRequest(old)) if old.review_decision == "APPROVED"));
    assert_eq!(w.run(prepare(&t)).await, Ok(Outcome::PullMergeTarget(t.clone())));
    assert_eq!(fs::read_to_string(dir.join("calls")).await?, "view\n");
    let id = new_id();
    let (first, second) = tokio::join!(w.run_with(&id, confirm(&t)), w.run_with(&id, confirm(&t)));
    assert_eq!(first, second);
    assert_eq!(first, w.run_with(&id, confirm(&t)).await);
    let Ok(Outcome::PullRequest(pull)) = first else {
        return Err("no confirmed result".into());
    };
    assert_eq!(pull.state, PullRequestState::Merged as i32);
    assert!(pull.review_decision.is_empty() && pull.number == t.number);
    let expected = format!("view\nview\npr merge 42 --repo owner/repo --squash --match-head-commit={HEAD}\nview\n");
    assert_eq!(fs::read_to_string(dir.join("calls")).await?, expected);
    fs::write(dir.join(".git"), "").await?;
    let state = w.engine.watch_git(t.workspace_id).await?.borrow().clone();
    assert_eq!(state.pull_request, Some(pull));
    assert_eq!(state.check_timings.len(), 2);
    assert_eq!(state.check_timings[0].completed_at, "2026-12-01T10:02:00Z");
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4199_changed_identity_or_missing_method_never_invokes_merge() -> TestResult {
    let (w, t) = world().await?;
    let dir = w.folder(&t.workspace_id);
    let invalid = Body::ConfirmPullMerge(pb::ConfirmPullMerge {
        target: Some(t.clone()),
        ..Default::default()
    });
    assert!(matches!(w.run(invalid).await, Err(e) if e.code == ErrorCode::InvalidArgument as i32));
    let stale = PullMergeTarget {
        workspace_created_ms: t.workspace_created_ms + 1,
        ..t.clone()
    };
    assert!(w.run(prepare(&stale)).await.is_err());
    for wrong in [
        stale,
        PullMergeTarget {
            project_id: new_id(),
            ..t.clone()
        },
        PullMergeTarget {
            project_created_ms: t.project_created_ms + 1,
            ..t.clone()
        },
        PullMergeTarget {
            organization_id: new_id(),
            ..t.clone()
        },
        PullMergeTarget {
            git_login_id: new_id(),
            ..t.clone()
        },
        PullMergeTarget {
            branch: "other".into(),
            ..t.clone()
        },
        PullMergeTarget {
            repo: "other/repo".into(),
            ..t.clone()
        },
        PullMergeTarget { number: 0, ..t.clone() },
        PullMergeTarget {
            base: String::new(),
            ..t.clone()
        },
        PullMergeTarget {
            head: "short".into(),
            ..t.clone()
        },
    ] {
        assert!(w.run(confirm(&wrong)).await.is_err());
    }
    assert!(!fs::try_exists(dir.join("calls")).await?);
    fs::write(dir.join("head"), "b".repeat(HEAD.len())).await?;
    assert!(w.run(confirm(&t)).await.is_err());
    assert_eq!(fs::read_to_string(dir.join("calls")).await?, "view\n");
    let mut moved = view();
    moved["headRefOid"] = json!("b".repeat(HEAD.len()));
    fs::write(dir.join("view"), moved.to_string()).await?;
    assert!(w.run(confirm(&t)).await.is_err(), "both heads moved after preparation");
    assert!(!fs::try_exists(dir.join("merged")).await?);
    fs::write(dir.join("view"), view().to_string()).await?;
    fs::write(dir.join("head"), HEAD).await?;
    fs::write(dir.join("refuse"), "").await?;
    assert!(matches!(w.run(confirm(&t)).await, Err(e) if e.message == bastion_work::pulls::MERGE_REFUSED));
    assert!(!fs::try_exists(dir.join("merged")).await?);
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4199_confirm_checks_fresh_identity_and_eligibility() -> TestResult {
    let (w, t) = world().await?;
    let dir = w.folder(&t.workspace_id);
    assert_eq!(w.run(prepare(&t)).await, Ok(Outcome::PullMergeTarget(t.clone())));
    let failed = json!([{"__typename":"StatusContext","context":"check","state":"FAILURE"}]);
    let busy = json!([{"__typename":"CheckRun","name":"check","status":"IN_PROGRESS","conclusion":""}]);
    let passed = json!({"__typename":"StatusContext", "context":"build", "state":"SUCCESS"});
    let full = (0..CHECKS_MAX)
        .map(|id| json!({"__typename":"StatusContext","context":id.to_string(),"state":"SUCCESS"}))
        .collect();
    for (field, value) in [
        ("number", json!(43)),
        ("url", json!("https://github.com/other/repo/pull/42")),
        ("state", json!("CLOSED")),
        ("isDraft", json!(true)),
        ("isCrossRepository", json!(true)),
        ("headRefName", json!("other")),
        ("baseRefName", json!("main")),
        ("headRefOid", json!("a".repeat(HEAD.len()))),
        ("mergeable", json!("UNKNOWN")),
        ("mergeable", json!("CONFLICTING")),
        ("mergeStateStatus", json!("BEHIND")),
        ("reviewDecision", json!("REVIEW_REQUIRED")),
        ("reviewDecision", json!("CHANGES_REQUESTED")),
        ("reviewDecision", json!("unknown")),
        ("statusCheckRollup", failed),
        ("statusCheckRollup", busy),
        ("statusCheckRollup", Value::Null),
        ("statusCheckRollup", json!([passed, passed])),
        (
            "statusCheckRollup",
            json!([{"__typename":"CheckRun", "name":"build", "status":"COMPLETED", "conclusion":"CANCELLED"}]),
        ),
        ("statusCheckRollup", json!([{"__typename":"unknown","name":"build"}])),
        (
            "statusCheckRollup",
            json!([{"__typename":"CheckRun","name":"","status":"COMPLETED","conclusion":"SUCCESS"}]),
        ),
        ("statusCheckRollup", Value::Array(full)),
    ] {
        let mut changed = view();
        changed[field] = value;
        fs::write(dir.join("view"), changed.to_string()).await?;
        assert!(w.run(confirm(&t)).await.is_err(), "{field}");
    }
    assert!(!fs::try_exists(dir.join("merged")).await?);
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4199_a_queue_keeps_the_verified_open_state_without_inventing_approval() -> TestResult {
    let (w, t) = world().await?;
    let dir = w.folder(&t.workspace_id);
    let mut open = view();
    open["statusCheckRollup"] = json!([]);
    open["reviewDecision"] = json!("");
    fs::write(dir.join("view"), open.to_string()).await?;
    fs::write(dir.join("result"), open.to_string()).await?;
    assert_eq!(w.run(prepare(&t)).await, Ok(Outcome::PullMergeTarget(t.clone())));
    let reply = w.run(confirm(&t)).await;
    assert!(
        matches!(reply, Ok(Outcome::PullRequest(pull)) if pull.state == PullRequestState::Open as i32 && pull.review_decision.is_empty())
    );
    assert!(fs::try_exists(dir.join("merged")).await?);
    w.registry.shutdown().await;
    Ok(())
}

const UNCERTAIN: &str = "GitHub accepted the merge request. The result could not be verified.";

#[tokio::test]
async fn e4199_unverified_readback_is_never_success_or_a_retry() -> TestResult {
    for reply in ["malformed".to_owned(), {
        let mut moved = view();
        moved["headRefOid"] = json!("d".repeat(HEAD.len()));
        moved.to_string()
    }] {
        let (w, t) = world().await?;
        let dir = w.folder(&t.workspace_id);
        fs::write(dir.join("result"), reply).await?;
        let id = new_id();
        let reply = w.run_with(&id, confirm(&t)).await;
        assert!(matches!(&reply, Err(error) if error.code == ErrorCode::ToolFailed as i32 && error.message == UNCERTAIN));
        assert_eq!(reply, w.run_with(&id, confirm(&t)).await);
        assert_eq!(fs::read_to_string(dir.join("calls")).await?.matches("pr merge").count(), 1);
        w.registry.shutdown().await;
    }
    Ok(())
}

#[tokio::test]
async fn e4199_workspace_replaced_during_a_request_does_not_inherit_the_merge() -> TestResult {
    for after in [false, true] {
        let (w, t) = world().await?;
        let dir = w.folder(&t.workspace_id);
        let hold = dir.join(if after { "hold-result" } else { "hold-view" });
        fs::write(&hold, "").await?;
        let replace = async {
            tokio::time::timeout(PATIENCE, async {
                while !fs::try_exists(dir.join("waiting")).await? {
                    tokio::task::yield_now().await;
                }
                std::io::Result::Ok(())
            })
            .await??;
            let id = t.workspace_id.clone();
            update(&w, move |s| {
                let mut row = s.workspace(&id)?.ok_or("missing workspace")?;
                s.remove_workspace(&id)?;
                row.created_ms += 1;
                s.insert_workspace(&row)?;
                Ok(())
            })
            .await?;
            fs::remove_file(hold).await?;
            TestResult::Ok(())
        };
        let (reply, replaced) = tokio::join!(w.run(confirm(&t)), replace);
        replaced?;
        if after {
            assert!(matches!(reply, Err(e) if e.message == UNCERTAIN));
        } else {
            assert!(matches!(reply, Err(e) if e.code == ErrorCode::FailedPrecondition as i32));
        }
        assert_eq!(fs::try_exists(dir.join("merged")).await?, after);
        fs::write(dir.join(".git"), "").await?;
        let state = w.engine.watch_git(t.workspace_id).await?.borrow().clone();
        assert!(state.pull_request.is_none() && state.check_timings.is_empty());
        w.registry.shutdown().await;
    }
    Ok(())
}
