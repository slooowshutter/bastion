//! All refs and history are confined to the engine world's temporary repositories.
mod common;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome};
use common::engine_world::EngineWorld;
use common::{git, repo, write};
use tokio::runtime::{Builder, Runtime};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

fn target(workspace: &pb::Workspace) -> pb::ReadBranchCommits {
    pb::ReadBranchCommits {
        workspace_id: workspace.workspace_id.clone(),
        project_id: workspace.project_id.clone(),
        workspace_created_ms: workspace.created_ms,
        branch: workspace.branch.clone(),
        base_branch: "main".into(),
    }
}

fn read(rt: &Runtime, world: &EngineWorld, ask: &pb::ReadBranchCommits) -> TestResult<pb::BranchCommits> {
    match rt.block_on(world.run(Body::ReadBranchCommits(ask.clone()))) {
        Ok(Outcome::BranchCommits(report)) => Ok(report),
        Ok(_) => Err("unexpected result kind".into()),
        Err(error) => Err(error.message.into()),
    }
}

#[test]
fn e3823_local_history_keeps_merge_parents_binary_files_and_odd_path_bytes() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let w = rt.block_on(EngineWorld::new("exit 1"));
    let main = w.main("local");
    repo(&main);
    let project = rt.block_on(w.open(&main));
    let workspace = rt.block_on(w.workspace(&project.project_id));
    let ask = target(&workspace);
    let tree = w.folder(&ask.workspace_id);
    let empty = read(&rt, &w, &ask)?;
    assert!(empty.commits.is_empty() && !empty.cut && !empty.remote_base);
    assert_eq!(empty.head, empty.base);

    write(&tree.join("line\nwith\ttab"), "a\nb\n");
    std::fs::write(tree.join("binary"), b"\0\xff")?;
    git(&tree, &["add", "--", "line\nwith\ttab", "binary"]);
    git(&tree, &["commit", "-qm", "Add files"]);
    git(&tree, &["switch", "-qc", "side"]);
    write(&tree.join("side"), "line\n");
    git(&tree, &["add", "side"]);
    git(&tree, &["commit", "-qm", "Side"]);
    git(&tree, &["switch", "-q", &ask.branch]);
    git(&tree, &["commit", "--allow-empty", "-qm", "Empty"]);
    git(&tree, &["merge", "-q", "--no-ff", "-m", "Merge", "side"]);
    write(&tree.join("README.md"), "Uncommitted changes\n");
    let report = read(&rt, &w, &ask)?;
    assert_eq!(report.target.as_ref(), Some(&ask));
    assert_eq!(report.head, git(&tree, &["rev-parse", "HEAD"]).trim());
    assert_eq!(report.base, empty.base);
    assert_eq!(report.commits.len(), 4);
    let merge = &report.commits[0];
    assert_eq!(merge.subject, "Merge");
    assert_eq!((merge.files, merge.lines_added, merge.lines_removed), (1, 1, 0));
    let first = &report.commits[3];
    assert_eq!(first.subject, "Add files");
    assert_eq!((first.files, first.lines_added, first.lines_removed), (2, 2, 0));
    assert!(report.commits.iter().any(|row| row.subject == "Empty" && row.files == 0));
    assert!(report.commits.iter().all(|row| row.committed_ms > 0));
    assert!(!format!("{report:?}").contains("with\ttab"));
    rt.block_on(w.registry.shutdown());
    Ok(())
}

#[test]
fn e3823_tracking_base_is_local_only_and_absent_refs_are_not_empty_history() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let w = rt.block_on(EngineWorld::new("exit 1"));
    let main = w.main("origin");
    let origin = w.origin("origin");
    repo(&origin);
    git(
        &w.top,
        &["clone", "-q", origin.to_str().ok_or("origin")?, main.to_str().ok_or("main")?],
    );
    let project = rt.block_on(w.open(&main));
    let ask = target(&rt.block_on(w.workspace(&project.project_id)));
    let original = git(&main, &["rev-parse", "origin/main"]);
    git(&main, &["commit", "--allow-empty", "-qm", "Local base advanced"]);
    git(&origin, &["commit", "--allow-empty", "-qm", "Remote advanced"]);
    let report = read(&rt, &w, &ask)?;
    assert!(report.remote_base);
    assert_eq!(report.base, original.trim());
    assert_eq!(git(&main, &["rev-parse", "origin/main"]), original);
    git(&main, &["update-ref", "-d", "refs/remotes/origin/main"]);
    assert!(read(&rt, &w, &ask).is_err());
    rt.block_on(w.registry.shutdown());
    Ok(())
}

#[test]
fn e3823_rejects_stale_targets_detached_shallow_or_replaced_worktrees() -> TestResult {
    let rt = Builder::new_current_thread().enable_all().build()?;
    let w = rt.block_on(EngineWorld::new("exit 1"));
    let main = w.main("current");
    repo(&main);
    let project = rt.block_on(w.open(&main));
    let ask = target(&rt.block_on(w.workspace(&project.project_id)));
    let tree = w.folder(&ask.workspace_id);
    for edit in [
        |q: &mut pb::ReadBranchCommits| q.project_id = new_id(),
        |q: &mut pb::ReadBranchCommits| q.workspace_created_ms += 1,
        |q: &mut pb::ReadBranchCommits| q.branch = "other".into(),
        |q: &mut pb::ReadBranchCommits| q.base_branch = "main^".into(),
    ] {
        let mut stale = ask.clone();
        edit(&mut stale);
        assert!(read(&rt, &w, &stale).is_err());
    }
    let shallow = main.join(".git/shallow");
    write(&shallow, &git(&main, &["rev-parse", "HEAD"]));
    assert!(read(&rt, &w, &ask).is_err());
    std::fs::remove_file(shallow)?;
    git(&tree, &["switch", "-q", "--detach"]);
    assert!(read(&rt, &w, &ask).is_err());
    git(&tree, &["switch", "-qc", "different"]);
    assert!(read(&rt, &w, &ask).is_err());
    std::fs::rename(&tree, w.top.join("previous"))?;
    let other = w.main("different");
    repo(&other);
    git(&other, &["worktree", "add", "-qb", &ask.branch, tree.to_str().ok_or("worktree")?]);
    assert!(read(&rt, &w, &ask).is_err());
    rt.block_on(w.registry.shutdown());
    Ok(())
}
