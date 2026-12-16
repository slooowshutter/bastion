//! Local worktrees only. Replace the bare fixture's origin after workspace
//! creation, so no fetch or push ever uses the synthetic address.
mod common;

use bastion_protocol::pb::{self, ErrorCode, command::Body, command_result::Result as Outcome};
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, move_world::as_mac};
use sha2::{Digest, Sha256};
use tokio::runtime::{Builder, Runtime};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;
const ORIGIN: &str = "https://example.invalid/team/project.git";
const OTHER: &str = "https://example.invalid/team/another.git";

fn request(rt: &Runtime, world: &EngineWorld) -> TestResult<(pb::Workspace, pb::RunWorkspaceCommand)> {
    let project = rt.block_on(world.project("sample", ""));
    let workspace = rt.block_on(world.workspace(&project.project_id));
    let owner = world
        .registry
        .host_snapshot()
        .organizations
        .into_iter()
        .find(|o| o.organization_id == project.organization_id)
        .ok_or("missing organization")?;
    let mut stored = world.row(&project.project_id);
    stored.origin_url = ORIGIN.into();
    world.store.lock().map_err(|_| "store lock")?.update_project(&stored)?;
    git(&world.main("sample"), &["remote", "set-url", "origin", ORIGIN]);
    let run = pb::RunWorkspaceCommand {
        target: Some(pb::ReadBranchCommits {
            workspace_id: workspace.workspace_id.clone(),
            project_id: project.project_id,
            workspace_created_ms: workspace.created_ms,
            branch: workspace.branch.clone(),
            base_branch: stored.settings.base_branch,
        }),
        project_created_ms: project.created_ms,
        organization_id: owner.organization_id,
        organization_created_ms: owner.created_ms,
        git_login_id: owner.git_login_id,
        origin_sha256: Sha256::digest(ORIGIN.as_bytes()).to_vec(),
        port: workspace.port_base,
        command: "printf launched > e4497.run".into(),
    };
    Ok((workspace, run))
}

fn finish(rt: &Runtime, world: &EngineWorld, terminal: &str) -> TestResult {
    let session = world.registry.session(terminal).ok_or("missing Run session")?;
    let mut status = session.status();
    let epoch = status.borrow().epoch;
    rt.block_on(async {
        session.input(epoch, b"exit\n").await?;
        tokio::time::timeout(PATIENCE, status.wait_for(|s| s.exit.is_some())).await??;
        TestResult::Ok(())
    })?;
    rt.block_on(world.registry.shutdown());
    Ok(())
}

#[test]
fn e4497_unchanged_tracking_refs_cannot_authorize_a_different_or_ambiguous_origin() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let (workspace, run) = request(&rt, &world)?;
    let main = world.main("sample");
    let tree = world.folder(&workspace.workspace_id);
    let before = world.registry.terminals_of(&workspace.workspace_id);
    let base = git(&main, &["rev-parse", "origin/main"]);
    let launch = || rt.block_on(as_mac(&world, Body::RunWorkspaceCommand(run.clone())));
    let refuse = || -> TestResult {
        let Err(error) = launch() else {
            return Err("unverified launch".into());
        };
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
        assert_eq!(
            error.message,
            "The workspace, branch or project could not be verified. Review Run again."
        );
        assert_eq!(git(&main, &["rev-parse", "origin/main"]), base);
        assert_eq!(world.registry.terminals_of(&workspace.workspace_id), before);
        assert!(!tree.join("e4497.run").try_exists()?);
        Ok(())
    };

    git(&main, &["remote", "set-url", "origin", OTHER]);
    refuse()?;
    git(&main, &["config", "remote.origin.url", &format!("{ORIGIN}\n{OTHER}")]);
    refuse()?;
    git(&main, &["config", "--remove-section", "remote.origin"]);
    refuse()?;
    git(&main, &["remote", "add", "origin", ORIGIN]);
    git(&main, &["config", "--add", "remote.origin.url", OTHER]);
    refuse()?;
    git(&main, &["config", "--replace-all", "remote.origin.url", ORIGIN]);
    git(&main, &["config", "extensions.worktreeConfig", "true"]);
    git(&tree, &["config", "--worktree", "remote.origin.url", OTHER]);
    refuse()?;
    git(&tree, &["config", "--worktree", "--unset", "remote.origin.url"]);
    git(
        &main,
        &["remote", "set-url", "origin", "https://owner@example.invalid/team/project.git"],
    );
    let Ok(Outcome::Terminal(info)) = launch() else {
        return Err("valid sanitized origin refused".into());
    };
    finish(&rt, &world, &info.terminal_id)?;
    assert_eq!(std::fs::read_to_string(tree.join("e4497.run"))?, "launched");
    Ok(())
}

#[test]
fn e4497_failed_second_origin_read_never_sends_the_reviewed_line() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let world = rt.block_on(EngineWorld::new_with("exit 1", true));
    let (workspace, run) = request(&rt, &world)?;
    let tree = world.folder(&workspace.workspace_id);
    let before = world.registry.terminals_of(&workspace.workspace_id);
    let git = world.top.join("git-bin/git");
    let original = std::fs::read_to_string(&git)?;
    // Make only the second lookup in the worktree fail. No sleeps or
    // assumptions about the scheduling of the new shell.
    let failure = format!(
        r#"#!/bin/sh
if [ "$PWD" = '{}' ]; then
    case " $* " in
        *" remote get-url --all origin "*)
            if [ -f .checked ]; then echo 'private diagnostic' >&2; exit 1; fi
            : > .checked
            ;;
    esac
fi
{original}"#,
        tree.display()
    );
    std::fs::write(git, failure)?;
    let Err(error) = rt.block_on(as_mac(&world, Body::RunWorkspaceCommand(run))) else {
        return Err("unchecked launch".into());
    };
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    assert_eq!(
        error.message,
        "The workspace could not be verified. No command was sent. Check the Run terminal."
    );
    let mut after = world.registry.terminals_of(&workspace.workspace_id);
    after.retain(|id| !before.contains(id));
    assert_eq!(after.len(), 1);
    finish(&rt, &world, &after[0])?;
    assert!(!tree.join("e4497.run").try_exists()?);
    Ok(())
}
