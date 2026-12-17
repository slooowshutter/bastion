//! A real local worktree, shell and device store under the temporary engine root.
mod common;

use bastion_core::Paths;
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{self, ErrorCode, WorkspaceState, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, move_world::mac, repo};
use prost::Message;
use sha2::{Digest, Sha256};
use tokio::runtime::{Builder, Runtime};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

fn fixture(rt: &Runtime) -> TestResult<(EngineWorld, pb::Workspace, pb::RunWorkspaceCommand)> {
    let world = rt.block_on(EngineWorld::new("exit 1"));
    let main = world.main("development");
    repo(&main);
    let project = rt.block_on(world.open(&main));
    let workspace = rt.block_on(world.workspace(&project.project_id));
    let org = world
        .registry
        .host_snapshot()
        .organizations
        .into_iter()
        .find(|org| org.organization_id == project.organization_id)
        .ok_or("organization not listed")?;
    let request = pb::RunWorkspaceCommand {
        target: Some(pb::ReadBranchCommits {
            workspace_id: workspace.workspace_id.clone(),
            project_id: project.project_id,
            workspace_created_ms: workspace.created_ms,
            branch: workspace.branch.clone(),
            base_branch: project.settings.ok_or("missing settings")?.base_branch,
        }),
        project_created_ms: project.created_ms,
        organization_id: org.organization_id,
        organization_created_ms: org.created_ms,
        git_login_id: org.git_login_id,
        origin_sha256: Sha256::digest(project.origin_url.as_bytes()).to_vec(),
        port: workspace.port_base,
        command: r#"printf '%s\n' "$BASTION_WORKSPACE" "$BASTION_PROJECT_ROOT" "$BASTION_PORT" "$BASTION_BASE_BRANCH" >> e4474.run"#.into(),
    };
    Ok((world, workspace, request))
}

fn command(request: pb::RunWorkspaceCommand) -> pb::Command {
    pb::Command {
        command_id: new_id(),
        body: Some(Body::RunWorkspaceCommand(request)),
    }
}

fn refusal(reply: pb::CommandResult, code: ErrorCode) -> TestResult<String> {
    let Some(Outcome::Error(error)) = reply.result else {
        return Err("expected refusal".into());
    };
    assert_eq!(error.code, code as i32);
    assert!(!error.message.is_empty());
    assert!(!error.message.contains("e4474.run") && !error.message.contains("BASTION_"));
    Ok(error.message)
}

#[test]
fn e4474_only_the_owner_can_launch_or_replay_one_run_in_the_selected_worktree() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let (world, workspace, request) = fixture(&rt)?;
    let owner = mac(&world);
    let cli = Caller {
        device_id: CLI_DEVICE_ID.into(),
        local: true,
        ..Default::default()
    };
    let before = world.registry.terminals_of(&workspace.workspace_id);
    let run = command(request);
    let execute = |caller: &Caller| world.engine.execute_from(run.clone(), caller);
    assert_eq!(refusal(rt.block_on(execute(&cli)), ErrorCode::FailedPrecondition)?, "Use the app.");

    let (first, concurrent) = rt.block_on(async { tokio::join!(execute(&owner), execute(&owner)) });
    assert_eq!(first, concurrent);
    assert_eq!(first, rt.block_on(execute(&owner)));
    let stored = world.store.lock().map_err(|_| "store lock")?.stored_result(&run.command_id, 0, 0)?;
    assert_eq!(stored, Some(first.encode_to_vec()));
    let Some(Outcome::Terminal(info)) = first.result else {
        return Err("missing Run terminal".into());
    };
    assert_eq!(info.name, "Run");
    assert_eq!(info.workspace_id, workspace.workspace_id);
    assert_eq!(info.state, pb::TerminalState::Running as i32);
    assert!(is_valid_id(&info.terminal_id) && info.created_ms > 0 && info.restarts == 0 && info.exit.is_none());
    assert!(info.folder.is_empty() && !before.contains(&info.terminal_id));
    assert_eq!(world.registry.terminals_of(&workspace.workspace_id).len(), before.len() + 1);

    DeviceStore::open(&Paths::new(world.top.join("root")).devices_file())?.revoke(&owner.device_id)?;
    let message = refusal(rt.block_on(execute(&owner)), ErrorCode::FailedPrecondition)?;
    assert_eq!(message, "Run a workspace command from Bastion on a Mac.");

    // Exit is queued after any duplicate input, so the complete file proves a single execution.
    let session = world.registry.session(&info.terminal_id).ok_or("missing Run session")?;
    rt.block_on(async {
        let mut status = session.status();
        session.input(info.epoch, b"exit\n").await?;
        tokio::time::timeout(PATIENCE, status.wait_for(|s| s.exit.is_some())).await??;
        TestResult::Ok(())
    })?;
    rt.block_on(world.registry.close(&info.terminal_id));
    assert!(world.registry.session(&info.terminal_id).is_none());
    rt.block_on(world.registry.shutdown());
    let output = std::fs::read_to_string(world.folder(&workspace.workspace_id).join("e4474.run"))?;
    assert_eq!(
        output,
        format!(
            "{}\n{}\n{}\nmain\n",
            workspace.name,
            world.main("development").display(),
            workspace.port_base
        )
    );
    Ok(())
}

#[test]
fn e4474_rejects_wrong_metadata_moved_or_replaced_worktrees_before_opening() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let (world, workspace, request) = fixture(&rt)?;
    let owner = mac(&world);
    let tree = world.folder(&workspace.workspace_id);
    let before = world.registry.terminals_of(&workspace.workspace_id);
    let reject = |ask, code| -> TestResult {
        let message = refusal(rt.block_on(world.engine.execute_from(command(ask), &owner)), code)?;
        assert!(!message.contains(&*world.top.to_string_lossy()));
        assert_eq!(world.registry.terminals_of(&workspace.workspace_id), before);
        Ok(())
    };
    for input in ["", "   ", "printf e4474.run\nprintf again", "printf e4474.run\u{202e}"] {
        reject(
            pb::RunWorkspaceCommand {
                command: input.into(),
                ..request.clone()
            },
            ErrorCode::InvalidArgument,
        )?;
    }
    for edit in [
        |ask: &mut pb::RunWorkspaceCommand| ask.project_created_ms += 1,
        |ask: &mut pb::RunWorkspaceCommand| ask.organization_id = new_id(),
        |ask: &mut pb::RunWorkspaceCommand| ask.organization_created_ms += 1,
        |ask: &mut pb::RunWorkspaceCommand| ask.git_login_id = new_id(),
        |ask: &mut pb::RunWorkspaceCommand| ask.origin_sha256 = Sha256::digest(b"another project").to_vec(),
        |ask: &mut pb::RunWorkspaceCommand| ask.port += 1,
    ] {
        let mut stale = request.clone();
        edit(&mut stale);
        reject(stale, ErrorCode::FailedPrecondition)?;
    }
    let mut stale = request.clone();
    stale.target.as_mut().ok_or("missing branch target")?.workspace_created_ms += 1;
    reject(stale, ErrorCode::FailedPrecondition)?;
    for state in [WorkspaceState::Moving, WorkspaceState::Moved, WorkspaceState::Archived] {
        world.set_state(&workspace.workspace_id, state);
        reject(request.clone(), ErrorCode::FailedPrecondition)?;
    }
    world.set_state(&workspace.workspace_id, WorkspaceState::Ready);
    git(&tree, &["switch", "-q", "--detach"]);
    reject(request.clone(), ErrorCode::FailedPrecondition)?;
    std::fs::rename(&tree, world.top.join("original"))?;
    let other = world.main("other");
    repo(&other);
    git(
        &other,
        &["worktree", "add", "-qb", &workspace.branch, tree.to_str().ok_or("worktree")?],
    );
    reject(request, ErrorCode::FailedPrecondition)?;
    rt.block_on(world.registry.shutdown());
    Ok(())
}
