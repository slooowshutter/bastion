//! Only temporary worktrees. The ignored marker counts executions without
//! making the revision dirty merely by observing a successful check.
mod common;

use bastion_core::Paths;
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, CheckWorkspaceCommand, ErrorCode, WorkspaceState, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use common::{engine_world::EngineWorld, git, move_world::mac, repo};
use prost::Message;
use sha2::{Digest, Sha256};
use tokio::runtime::{Builder, Runtime};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

fn fixture(rt: &Runtime, line: &str) -> TestResult<(EngineWorld, pb::Workspace, CheckWorkspaceCommand)> {
    let world = rt.block_on(EngineWorld::new("exit 1"));
    setup(rt, world, line)
}

fn setup(rt: &Runtime, world: EngineWorld, line: &str) -> TestResult<(EngineWorld, pb::Workspace, CheckWorkspaceCommand)> {
    let main = world.main("checks");
    repo(&main);
    std::fs::write(main.join(".gitignore"), "checked.log\n")?;
    git(&main, &["add", ".gitignore"]);
    git(&main, &["commit", "-qm", "Ignore the test marker"]);
    let project = rt.block_on(world.open(&main));
    let workspace = rt.block_on(world.workspace(&project.project_id));
    let owner = world
        .registry
        .host_snapshot()
        .organizations
        .into_iter()
        .find(|org| org.organization_id == project.organization_id)
        .ok_or("missing organization")?;
    let target = pb::ReadBranchCommits {
        workspace_id: workspace.workspace_id.clone(),
        project_id: project.project_id,
        workspace_created_ms: workspace.created_ms,
        branch: workspace.branch.clone(),
        base_branch: project.settings.ok_or("missing settings")?.base_branch,
    };
    let Ok(Outcome::BranchCommits(history)) = rt.block_on(world.run(Body::ReadBranchCommits(target.clone()))) else {
        return Err("missing branch history".into());
    };
    let run = pb::RunWorkspaceCommand {
        target: Some(target),
        project_created_ms: project.created_ms,
        organization_id: owner.organization_id,
        organization_created_ms: owner.created_ms,
        git_login_id: owner.git_login_id,
        origin_sha256: Sha256::digest(project.origin_url.as_bytes()).to_vec(),
        port: workspace.port_base,
        command: line.into(),
    };
    let check = CheckWorkspaceCommand {
        run: Some(run),
        head: history.head,
        base: history.base,
    };
    Ok((world, workspace, check))
}

fn command(ask: CheckWorkspaceCommand) -> pb::Command {
    pb::Command {
        command_id: new_id(),
        body: Some(Body::CheckWorkspaceCommand(ask)),
    }
}

fn refusal(world: &EngineWorld, result: &pb::CommandResult, code: ErrorCode) -> TestResult<String> {
    let Some(Outcome::Error(error)) = &result.result else {
        return Err("expected a refused check".into());
    };
    assert_eq!(error.code, code as i32);
    assert!(!error.message.is_empty());
    for text in [
        "checked.log",
        "e4528-private",
        "printf",
        "BASTION_",
        world.top.to_str().ok_or("fixture root")?,
    ] {
        assert!(!error.message.contains(text));
    }
    Ok(error.message.clone())
}

#[test]
fn e4528_a_paired_owner_checks_once_without_launching_a_terminal_or_agent() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let (world, workspace, ask) = fixture(
        &rt,
        r#"printf '%s\n' "$BASTION_WORKSPACE" "$BASTION_PORT" "$BASTION_BASE_BRANCH" >> checked.log"#,
    )?;
    let owner = mac(&world);
    let cli = Caller {
        device_id: CLI_DEVICE_ID.into(),
        local: true,
        ..Default::default()
    };
    let before = world.registry.terminals_of(&workspace.workspace_id);
    let chats = world.registry.host_snapshot().chats;
    let check = command(ask);
    assert!(!format!("{check:?}").contains("checked.log"));
    assert!(world.engine.beside(&check));
    let execute = |caller: &Caller| world.engine.execute_from(check.clone(), caller);
    assert_eq!(
        refusal(&world, &rt.block_on(execute(&cli)), ErrorCode::FailedPrecondition)?,
        "Use the app."
    );
    let (first, duplicate) = rt.block_on(async { tokio::join!(execute(&owner), execute(&owner)) });
    assert!(matches!(first.result, Some(Outcome::Done(_))));
    assert_eq!(first, duplicate);
    assert_eq!(first, rt.block_on(execute(&owner)));
    let stored = world
        .store
        .lock()
        .map_err(|_| "store lock")?
        .stored_result(&check.command_id, 0, 0)?;
    assert_eq!(stored, Some(first.encode_to_vec()));

    DeviceStore::open(&Paths::new(world.top.join("root")).devices_file())?.revoke(&owner.device_id)?;
    refusal(&world, &rt.block_on(execute(&owner)), ErrorCode::FailedPrecondition)?;
    assert_eq!(world.registry.terminals_of(&workspace.workspace_id), before);
    assert_eq!(world.registry.host_snapshot().chats, chats);
    let witness = world.folder(&workspace.workspace_id).join("checked.log");
    assert_eq!(
        std::fs::read_to_string(witness)?,
        format!("{}\n{}\nmain\n", workspace.name, workspace.port_base)
    );
    rt.block_on(world.registry.shutdown());
    Ok(())
}

#[test]
fn e4528_nonzero_exit_and_its_stored_reply_never_include_subprocess_diagnostics() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let (world, workspace, ask) = fixture(
        &rt,
        "printf ran >> checked.log; printf e4528-private-out; printf e4528-private-err >&2; pwd >&2; exit 1",
    )?;
    let owner = mac(&world);
    let check = command(ask);
    let first = rt.block_on(world.engine.execute_from(check.clone(), &owner));
    refusal(&world, &first, ErrorCode::ToolFailed)?;
    assert_eq!(first, rt.block_on(world.engine.execute_from(check.clone(), &owner)));
    let stored = world
        .store
        .lock()
        .map_err(|_| "store lock")?
        .stored_result(&check.command_id, 0, 0)?;
    assert_eq!(stored, Some(first.encode_to_vec()));
    assert_eq!(
        std::fs::read_to_string(world.folder(&workspace.workspace_id).join("checked.log"))?,
        "ran"
    );
    rt.block_on(world.registry.shutdown());
    Ok(())
}

#[test]
fn e4528_untracked_changes_block_success_and_prevent_another_launch() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let (world, workspace, ask) = fixture(&rt, "printf ran >> checked.log; printf e4528-private > untracked")?;
    let owner = mac(&world);
    let check = || rt.block_on(world.engine.execute_from(command(ask.clone()), &owner));
    let tree = world.folder(&workspace.workspace_id);
    refusal(&world, &check(), ErrorCode::FailedPrecondition)?;
    assert_eq!(std::fs::read_to_string(tree.join("untracked"))?, "e4528-private");
    refusal(&world, &check(), ErrorCode::FailedPrecondition)?;
    assert_eq!(std::fs::read_to_string(tree.join("checked.log"))?, "ran");
    rt.block_on(world.registry.shutdown());
    Ok(())
}

#[test]
fn e4528_a_clean_commit_during_status_prevents_launch_or_success() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    for after_launch in [false, true] {
        let world = rt.block_on(EngineWorld::new_with("exit 1", true));
        let (world, workspace, ask) = setup(&rt, world, "printf ran >> checked.log")?;
        let tree = world.folder(&workspace.workspace_id);
        let next = git(&tree, &["commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "Concurrent commit"]);
        // Only Check's local Git environment, never the background Git stream. The ignored
        // marker selects the status before the shell or the one after it has exited.
        let wrapper = world.top.join("git-bin/git");
        let staged = wrapper.with_extension("new");
        let original = std::fs::read_to_string(&wrapper)?;
        let script = format!(
            r#"#!/bin/sh
if [ "$GIT_GRAFT_FILE" = /dev/null ] && [ "$PWD" = '{}' ] && [ {} checked.log ]; then
    case " $* " in
        *" status "*) git update-ref HEAD '{}' '{}' || exit 1 ;;
    esac
fi
{original}"#,
            tree.display(),
            if after_launch { "-f" } else { "! -f" },
            next.trim(),
            ask.head
        );
        std::fs::copy(&wrapper, &staged)?;
        std::fs::write(&staged, script)?;
        std::fs::rename(staged, wrapper)?;
        let result = rt.block_on(world.engine.execute_from(command(ask), &mac(&world)));
        refusal(&world, &result, ErrorCode::FailedPrecondition)?;
        assert_eq!(git(&tree, &["rev-parse", "HEAD"]), next);
        assert_eq!(tree.join("checked.log").try_exists()?, after_launch);
        rt.block_on(world.registry.shutdown());
    }
    Ok(())
}

#[test]
fn e4528_head_base_origin_and_registration_are_checked_before_any_effect() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let (world, workspace, ask) = fixture(&rt, "printf ran >> checked.log")?;
    let owner = mac(&world);
    let tree = world.folder(&workspace.workspace_id);
    let main = world.main("checks");
    let reject = |change, code| -> TestResult {
        let result = rt.block_on(world.engine.execute_from(command(change), &owner));
        refusal(&world, &result, code)?;
        assert!(!tree.join("checked.log").try_exists()?);
        Ok(())
    };
    let mut malformed = ask.clone();
    malformed.head = "HEAD".into();
    reject(malformed, ErrorCode::InvalidArgument)?;
    let mut wrong = ask.clone();
    wrong.run.as_mut().ok_or("missing run")?.project_created_ms += 1;
    reject(wrong, ErrorCode::FailedPrecondition)?;
    let mut stale = ask.clone();
    stale
        .run
        .as_mut()
        .and_then(|r| r.target.as_mut())
        .ok_or("missing target")?
        .workspace_created_ms += 1;
    reject(stale, ErrorCode::FailedPrecondition)?;
    world.set_state(&workspace.workspace_id, WorkspaceState::Moving);
    reject(ask.clone(), ErrorCode::FailedPrecondition)?;
    world.set_state(&workspace.workspace_id, WorkspaceState::Ready);
    git(&tree, &["commit", "--allow-empty", "-qm", "New head"]);
    reject(ask.clone(), ErrorCode::FailedPrecondition)?;
    let mut current = ask;
    current.head = git(&tree, &["rev-parse", "HEAD"]).trim().into();
    git(&main, &["commit", "--allow-empty", "-qm", "New base"]);
    reject(current.clone(), ErrorCode::FailedPrecondition)?;
    current.base = git(&main, &["rev-parse", "HEAD"]).trim().into();
    git(
        &main,
        &["remote", "add", "origin", world.origin("unreviewed").to_str().ok_or("origin")?],
    );
    reject(current.clone(), ErrorCode::FailedPrecondition)?;
    git(&main, &["remote", "remove", "origin"]);

    // The other worktree has the same branch and commit, but belongs to a different repository.
    std::fs::rename(&tree, world.top.join("original"))?;
    let other = world.main("copy");
    git(
        &world.top,
        &["clone", "-q", main.to_str().ok_or("main")?, other.to_str().ok_or("copy")?],
    );
    git(&other, &["remote", "remove", "origin"]);
    git(
        &other,
        &[
            "worktree",
            "add",
            "-qb",
            &workspace.branch,
            tree.to_str().ok_or("tree")?,
            &current.head,
        ],
    );
    assert_eq!(git(&tree, &["rev-parse", "HEAD"]).trim(), current.head);
    reject(current, ErrorCode::FailedPrecondition)?;
    rt.block_on(world.registry.shutdown());
    Ok(())
}
