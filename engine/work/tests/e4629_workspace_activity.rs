//! Activity is read through the app command lane. All worktrees and origins are temporary.
mod common;
mod support;

use bastion_core::limits::PROGRESS_EVERY;
use bastion_net::version::check_command;
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{
    self, ReadWorkspaceActivity, WorkspaceActivityEntry, WorkspaceActivityKind as Kind, WorkspaceStage as Stage, command::Body,
    command_result::Result as Outcome, host_event::Event,
};
use bastion_store::GitLoginRow;
use bastion_term::registry::Upper;
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, move_world::mac, repo};
use sha2::{Digest, Sha256};
use tokio::runtime::{Builder, Runtime};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

fn target(project: &pb::Project, workspace: &pb::Workspace) -> TestResult<ReadWorkspaceActivity> {
    Ok(ReadWorkspaceActivity {
        target: Some(pb::ReadBranchCommits {
            workspace_id: workspace.workspace_id.clone(),
            project_id: project.project_id.clone(),
            workspace_created_ms: workspace.created_ms,
            branch: workspace.branch.clone(),
            base_branch: project.settings.as_ref().ok_or("missing settings")?.base_branch.clone(),
        }),
        project_created_ms: project.created_ms,
        organization_id: project.organization_id.clone(),
        origin_sha256: Sha256::digest(project.origin_url.as_bytes()).to_vec(),
    })
}

fn read(rt: &Runtime, w: &EngineWorld, ask: &ReadWorkspaceActivity) -> TestResult<Vec<WorkspaceActivityEntry>> {
    let Ok(Outcome::WorkspaceActivity(report)) = rt.block_on(w.run(Body::ReadWorkspaceActivity(ask.clone()))) else {
        return Err("expected a workspace activity report".into());
    };
    assert_eq!(report.target.as_ref(), Some(ask));
    assert!(!report.cut);
    let mut ids = std::collections::HashSet::new();
    for entry in &report.entries {
        assert!(entry.at_ms > 0 && is_valid_id(&entry.event_id) && ids.insert(&entry.event_id));
    }
    Ok(report.entries)
}

#[test]
fn e4629_same_read_id_cannot_share_another_workspace_or_an_unverified_scope() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let w = rt.block_on(EngineWorld::new("exit 1"));
    let project = rt.block_on(w.project("targets", ""));
    let workspace = rt.block_on(w.workspace(&project.project_id));
    let ask = target(&project, &workspace)?;
    let other = target(&project, &rt.block_on(w.workspace(&project.project_id)))?;
    let id = new_id();
    let command = |query| pb::Command {
        command_id: id.clone(),
        body: Some(Body::ReadWorkspaceActivity(query)),
    };
    let cmd = command(ask.clone());
    assert!(check_command(1, &cmd).is_err() && check_command(2, &cmd).is_ok() && w.engine.beside(&cmd));
    let denied = rt.block_on(w.engine.execute_from(cmd, &support::cli()));
    assert!(matches!(denied.result, Some(Outcome::Error(error)) if error.message == "Use the app."));
    let app = mac(&w);
    let send = |target| w.engine.execute_from(command(target), &app);
    let (first, second) = rt.block_on(async { tokio::join!(send(ask.clone()), send(other.clone())) });
    for (reply, query) in [(first, &ask), (second, &other)] {
        assert!(matches!(reply.result, Some(Outcome::WorkspaceActivity(report)) if report.target.as_ref() == Some(query)));
    }
    assert!(w.store.lock().map_err(|_| "store lock")?.stored_result(&id, 0, 0)?.is_none());
    let reject = |query| -> TestResult {
        let Some(Outcome::Error(error)) = rt.block_on(send(query)).result else {
            return Err("invalid activity scope was accepted".into());
        };
        assert!(!error.message.contains("private-branch"));
        assert!(!error.message.contains(&workspace.workspace_id));
        Ok(())
    };
    for edit in [
        |t: &mut ReadWorkspaceActivity| t.project_created_ms += 1,
        |t: &mut ReadWorkspaceActivity| t.organization_id = new_id(),
        |t: &mut ReadWorkspaceActivity| t.origin_sha256[0] ^= 1,
        |t: &mut ReadWorkspaceActivity| t.origin_sha256.clear(),
        |t: &mut ReadWorkspaceActivity| t.target = None,
    ] {
        let mut changed = ask.clone();
        edit(&mut changed);
        reject(changed)?;
    }
    for edit in [
        |t: &mut pb::ReadBranchCommits| t.workspace_created_ms += 1,
        |t: &mut pb::ReadBranchCommits| t.branch = "private-branch".into(),
        |t: &mut pb::ReadBranchCommits| t.base_branch = "other".into(),
        |t: &mut pb::ReadBranchCommits| t.project_id = new_id(),
    ] {
        let mut changed = ask.clone();
        edit(changed.target.as_mut().ok_or("missing branch target")?);
        reject(changed)?;
    }
    w.set_state(&workspace.workspace_id, pb::WorkspaceState::Moving);
    reject(ask)?;
    rt.block_on(w.registry.shutdown());
    Ok(())
}

#[test]
fn e4629_only_a_completed_check_is_observed_and_a_restart_does_not_rebuild_history_from_receipts() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let mut w = rt.block_on(EngineWorld::new("exit 1"));
    let main = w.main("checks");
    repo(&main);
    let project = rt.block_on(w.open(&main));
    let workspace = rt.block_on(w.workspace(&project.project_id));
    let ask = target(&project, &workspace)?;
    let org = w
        .registry
        .host_snapshot()
        .organizations
        .into_iter()
        .find(|o| o.organization_id == ask.organization_id)
        .ok_or("missing organization")?;
    let branch = ask.target.clone().ok_or("missing branch")?;
    let Ok(Outcome::BranchCommits(refs)) = rt.block_on(w.run(Body::ReadBranchCommits(branch))) else {
        return Err("missing branch history".into());
    };
    let check = |line: &str| pb::Command {
        command_id: new_id(),
        body: Some(Body::CheckWorkspaceCommand(pb::CheckWorkspaceCommand {
            run: Some(pb::RunWorkspaceCommand {
                target: ask.target.clone(),
                project_created_ms: ask.project_created_ms,
                organization_id: ask.organization_id.clone(),
                organization_created_ms: org.created_ms,
                origin_sha256: ask.origin_sha256.clone(),
                port: workspace.port_base,
                command: line.into(),
                git_login_id: org.git_login_id.clone(),
            }),
            head: refs.head.clone(),
            base: refs.base.clone(),
        })),
    };
    let user = mac(&w);
    let bad = check("printf e4629-private-error >&2; exit 1");
    let failed = rt.block_on(w.engine.execute_from(bad.clone(), &user));
    assert!(matches!(failed.result, Some(Outcome::Error(ref err)) if err.code == pb::ErrorCode::ToolFailed as i32));
    assert_eq!(failed, rt.block_on(w.engine.execute_from(bad, &user)));
    let checks = |world: &EngineWorld| -> TestResult<Vec<WorkspaceActivityEntry>> {
        Ok(read(&rt, world, &ask)?
            .into_iter()
            .filter(|e| e.kind() == Kind::CheckPassed)
            .collect())
    };
    assert!(checks(&w)?.is_empty());
    let good = check("printf e4629-private-out");
    let done = rt.block_on(w.engine.execute_from(good.clone(), &user));
    assert!(matches!(done.result, Some(Outcome::Done(_))));
    assert_eq!(done, rt.block_on(w.engine.execute_from(good.clone(), &user)));
    let entries = checks(&w)?;
    let [entry] = entries.as_slice() else {
        return Err("expected exactly one checked revision".into());
    };
    assert_eq!(
        *entry,
        WorkspaceActivityEntry {
            event_id: entry.event_id.clone(),
            at_ms: entry.at_ms,
            kind: Kind::CheckPassed as i32,
            head: refs.head,
            ..Default::default()
        }
    );
    assert!(!format!("{entries:?}").contains("e4629-private"));
    rt.block_on(w.restart(true));
    assert_eq!(done, rt.block_on(w.engine.execute_from(good, &user)));
    assert!(checks(&w)?.is_empty());
    rt.block_on(w.registry.shutdown());
    Ok(())
}

// The registered origin has a GitHub shape, but the only Git remote stays the
// fixture's local bare repository. The engine's gh executable is this script.
const GH: &str = r#"dir="$(dirname "$0")"
case "$1-$2" in
  pr-list) cat "$dir/list.json" ;;
  pr-create) echo "https://github.com/acme/app/pull/7" ;;
  pr-view) cat "$dir/view.json" ;;
  *) exit 1 ;;
esac"#;

#[test]
fn e4629_records_an_explicit_push_and_only_a_confirmed_new_request_once() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let w = rt.block_on(EngineWorld::new(GH));
    let list = w.top.join("list.json");
    let view = w.top.join("view.json");
    std::fs::write(&list, "[]")?;
    let mut project = rt.block_on(w.project("local", ""));
    let mut workspace = rt.block_on(w.workspace(&project.project_id));
    let id = &workspace.workspace_id;
    let original = target(&project, &workspace)?;
    project.origin_url = "git@github.com:acme/app.git".into();
    {
        let store = w.store.lock().map_err(|_| "store lock")?;
        let mut row = store.project(&project.project_id)?.ok_or("missing project")?;
        row.origin_url.clone_from(&project.origin_url);
        store.update_project(&row)?;
        let mut owner = store.organization(&project.organization_id)?.ok_or("missing owner")?;
        owner.git_login_id = new_id();
        store.insert_git_login(&GitLoginRow {
            git_login_id: owner.git_login_id.clone(),
            name: "local".into(),
            created_ms: owner.created_ms,
        })?;
        store.update_organization(&owner)?;
    }
    assert!(rt.block_on(w.run(Body::ReadWorkspaceActivity(original))).is_err());
    let ask = target(&project, &workspace)?;
    let push = Body::PushBranch(pb::PushBranch {
        workspace_id: id.clone(),
        force: false,
    });
    let create = Body::CreatePullRequest(pb::CreatePullRequest {
        workspace_id: id.clone(),
        title: "private title".into(),
        body: "private body".into(),
        draft: false,
    });
    assert!(rt.block_on(w.run(create.clone())).is_err());
    git(&w.folder(id), &["commit", "--allow-empty", "-qm", "private commit"]);
    let push_id = new_id();
    for _ in 0..2 {
        assert!(matches!(rt.block_on(w.run_with(&push_id, push.clone())), Ok(Outcome::Done(_))));
    }
    let answer = |number| {
        serde_json::json!({
            "number": number, "url": format!("https://github.com/acme/app/pull/{number}"),
            "state":"OPEN", "isDraft":false, "statusCheckRollup":[]
        })
        .to_string()
    };
    std::fs::write(&view, answer(8))?;
    assert!(matches!(rt.block_on(w.run(create.clone())), Ok(Outcome::PullRequest(pr)) if pr.number == 8));
    assert!(read(&rt, &w, &ask)?.iter().all(|e| e.kind() != Kind::OpenedRequest));
    std::fs::write(&view, answer(7))?;
    let create_id = new_id();
    for _ in 0..2 {
        assert!(
            matches!(rt.block_on(w.run_with(&create_id, create.clone())), Ok(Outcome::PullRequest(pr)) if pr.number == 7 && !pr.existed)
        );
    }
    std::fs::write(
        &list,
        serde_json::json!([{
            "number": 7, "url": "https://github.com/acme/app/pull/7", "headRefName": workspace.branch,
            "isCrossRepository": false, "isDraft": false, "state": "OPEN"
        }])
        .to_string(),
    )?;
    assert!(matches!(rt.block_on(w.run(create)), Ok(Outcome::PullRequest(pr)) if pr.existed));
    let rows = read(&rt, &w, &ask)?;
    let actions: Vec<_> = rows
        .iter()
        .filter(|e| e.kind() != Kind::StageChanged)
        .map(|e| (e.kind(), e.request_number))
        .collect();
    assert_eq!(actions, [(Kind::OpenedRequest, 7), (Kind::Pushed, 0)]);
    assert!(rows.iter().all(|e| e.head.is_empty()));

    // Reusing an ID, project and branch cannot carry the previous workspace's history.
    workspace.created_ms += 1;
    {
        let store = w.store.lock().map_err(|_| "store lock")?;
        store.remove_workspace(id)?;
        store.insert_workspace(&workspace)?;
    }
    assert!(rt.block_on(w.run(Body::ReadWorkspaceActivity(ask))).is_err());
    assert!(read(&rt, &w, &target(&project, &workspace)?)?.is_empty());
    rt.block_on(w.registry.shutdown());
    Ok(())
}

#[test]
fn e4629_a_published_stage_change_is_kept_once_with_its_observed_time() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let w = rt.block_on(EngineWorld::new("exit 1"));
    let project = rt.block_on(w.project("stages", ""));
    let workspace = rt.block_on(w.workspace(&project.project_id));
    let ask = target(&project, &workspace)?;
    // Keep the publication itself. A later progress update with the same stage
    // can move the snapshot's timestamp without creating another event.
    let mut host = w.registry.subscribe_host();
    let here = |p: &pb::WorkspaceProgress, stage| p.workspace_id == workspace.workspace_id && p.stage() == stage;
    let mut wait = |wanted| -> TestResult<u64> {
        rt.block_on(async {
            tokio::time::timeout(PATIENCE, async {
                loop {
                    if let (_, Event::WorkspaceProgressUpserted(p)) = host.events.recv().await?
                        && here(&p, wanted)
                    {
                        return Ok(p.updated_ms);
                    }
                }
            })
            .await?
        })
    };
    if !host.snapshot.workspace_progress.iter().any(|p| here(p, Stage::Idea)) {
        wait(Stage::Idea)?;
    }
    std::fs::write(w.folder(&workspace.workspace_id).join("README.md"), "changed\n")?;
    let at = wait(Stage::Building)?;
    let deadline = std::time::Instant::now() + PATIENCE;
    loop {
        let rows = read(&rt, &w, &ask)?;
        let matches: Vec<_> = rows
            .iter()
            .filter(|e| e.kind() == Kind::StageChanged && e.previous == Stage::Idea as i32 && e.current == Stage::Building as i32)
            .collect();
        if !matches.is_empty() {
            assert_eq!(matches.len(), 1);
            assert_eq!(matches[0].at_ms, at);
            assert_eq!(read(&rt, &w, &ask)?, rows);
            break;
        }
        if std::time::Instant::now() >= deadline {
            return Err("missing activity for the published stage".into());
        }
        rt.block_on(async { tokio::time::sleep(PROGRESS_EVERY).await });
    }
    rt.block_on(w.registry.shutdown());
    Ok(())
}
