//! Tests of card E45: archive, restore and delete of a workspace
//! (CONTRACTS-6.md section 7, and section 2 for the commands of older parts
//! in the new states), with a real registry, a real store and the real
//! `git`. A fake `claude` stands for the agent: the real one never runs.
//!
//! A kill of the engine at each step is tested inside the crate
//! (`src/archive_crash_tests.rs`), where a test can stop the engine at a
//! line. The moves and the lost list have their own tests beside them
//! (`src/moves.rs`, `src/lost.rs`).

mod common;

use std::path::Path;
use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::prompt_block::Block;
use bastion_protocol::pb::{ErrorCode, LostChoice, LostWhy, SessionState, WorkspaceState, WorkspaceStep};
use bastion_term::registry::Upper;
use bastion_work::engine::Engine;
use common::archive_world::{
    BIG, Work, archive, archive_body, archive_columns, archive_keeping_all, checkpoint_refs, choices, delete, delete_body, in_state, kept,
    open_intents, picture, preview, project, restore, status, stored_when, submodule, work, work_in,
};
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, write};
use serde_json::{Value, json};

/// The texts of CONTRACTS-6.md section 7.
const NOT_ON_BRANCH: &str = "the worktree is not on the branch of this workspace";
const IN_OPERATION: &str = "finish or abort the git operation first";
const CHECKPOINT_FAILED: &str = "the checkpoint failed: nothing was archived";
const FILES_CHANGED: &str = "files changed since the preview";
const BRANCH_MOVED: &str = "the branch has new commits since the archive: make a new workspace from it";
const CHECKED_OUT: &str = "the branch is checked out in another folder";
const NAME_DIFFERS: &str = "the name does not match";

fn refused(result: Result<impl std::fmt::Debug, pb::Error>, code: ErrorCode) -> String {
    let error = result.expect_err("refused");
    assert_eq!(error.code, code as i32, "{error:?}");
    error.message
}

/// A workspace that no archive touched: `READY`, with its files, no
/// intent and no archive column.
fn untouched(w: &EngineWorld, work: &Work, before: &std::collections::BTreeMap<String, String>) {
    let stored = w.stored_workspace(work.id());
    assert_eq!(stored.state, WorkspaceState::Ready as i32, "{stored:?}");
    assert_eq!((stored.step, &stored.error, stored.archived_ms), (0, &None, 0));
    assert_eq!(&picture(&work.folder), before, "no file changed");
    assert_eq!(archive_columns(w, work.id()), (0, String::new()));
    assert!(open_intents(w).is_empty(), "{:?}", open_intents(w));
    assert!(!kept(w, work.id()).exists());
}

fn lost_of(preview: &pb::ArchivePreview) -> Vec<(&str, u64, LostWhy)> {
    preview
        .lost
        .iter()
        .map(|entry| (entry.path.as_str(), entry.bytes, entry.why()))
        .collect()
}

async fn open_terminal(w: &EngineWorld, workspace_id: &str) -> Result<pb::TerminalInfo, pb::Error> {
    let open = Body::OpenTerminal(pb::OpenTerminal {
        workspace_id: workspace_id.to_string(),
        cols: 80,
        rows: 24,
        ..Default::default()
    });
    match w.run(open).await? {
        Outcome::Terminal(info) => Ok(info),
        other => panic!("open_terminal: {other:?}"),
    }
}

// ------------------------------------------------------------- 7.2

#[tokio::test(flavor = "multi_thread")]
async fn e45_a_plain_folder_is_never_archived() {
    let w = EngineWorld::new("exit 1").await;
    let main = w.main("plain");
    write(&main.join("notes.txt"), "the owner's own folder\n");
    let project = w.open(&main).await;
    let workspace = w.only_workspace(&project.project_id);
    let id = &workspace.workspace_id;
    for result in [preview(&w, id).await.map(|_| ()), archive(&w, id, Vec::new()).await.map(|_| ())] {
        let text = refused(result, ErrorCode::FailedPrecondition);
        assert!(text.contains("plain folder"), "{text}");
    }
    assert_eq!(w.stored_workspace(id).state, WorkspaceState::Ready as i32);
    assert_eq!(
        std::fs::read_to_string(main.join("notes.txt")).expect("read"),
        "the owner's own folder\n"
    );
    assert!(open_intents(&w).is_empty());
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_only_a_ready_workspace_is_archived_and_only_an_archived_one_comes_back_or_goes() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    let before = picture(&work.folder);
    // `READY`: no restore and no delete.
    refused(restore(&w, id).await, ErrorCode::FailedPrecondition);
    refused(delete(&w, id, &work.workspace.name).await, ErrorCode::FailedPrecondition);
    untouched(&w, &work, &before);
    for state in [
        WorkspaceState::Creating,
        WorkspaceState::Failed,
        WorkspaceState::Archiving,
        WorkspaceState::Archived,
        WorkspaceState::Restoring,
        WorkspaceState::Moved,
    ] {
        w.set_state(id, state);
        refused(preview(&w, id).await, ErrorCode::FailedPrecondition);
        refused(archive(&w, id, Vec::new()).await, ErrorCode::FailedPrecondition);
        if state != WorkspaceState::Archived {
            refused(restore(&w, id).await, ErrorCode::FailedPrecondition);
            refused(delete(&w, id, &work.workspace.name).await, ErrorCode::FailedPrecondition);
        }
        assert_eq!(picture(&work.folder), before, "{state:?}");
        assert_eq!(w.stored_workspace(id).state, state as i32);
    }
    refused(preview(&w, &new_id()).await, ErrorCode::NotFound);
    refused(archive(&w, &new_id(), Vec::new()).await, ErrorCode::NotFound);
    refused(restore(&w, &new_id()).await, ErrorCode::NotFound);
    refused(delete(&w, &new_id(), "x").await, ErrorCode::NotFound);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_a_worktree_on_another_branch_is_not_archived() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    git(&work.folder, &["checkout", "-q", "-b", "elsewhere"]);
    let before = picture(&work.folder);
    assert_eq!(refused(preview(&w, id).await, ErrorCode::FailedPrecondition), NOT_ON_BRANCH);
    assert_eq!(
        refused(archive(&w, id, Vec::new()).await, ErrorCode::FailedPrecondition),
        NOT_ON_BRANCH
    );
    untouched(&w, &work, &before);
    // A `HEAD` that names no branch.
    git(&work.folder, &["checkout", "-q", "--detach"]);
    assert_eq!(refused(preview(&w, id).await, ErrorCode::FailedPrecondition), NOT_ON_BRANCH);
    assert_eq!(
        refused(archive(&w, id, Vec::new()).await, ErrorCode::FailedPrecondition),
        NOT_ON_BRANCH
    );
    untouched(&w, &work, &before);
    // Back on its branch, the preview works.
    git(&work.folder, &["checkout", "-q", &work.workspace.branch]);
    preview(&w, id).await.expect("on the branch again");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_git_in_the_middle_of_an_operation_refuses_an_archive() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    let git_dir = std::path::PathBuf::from(git(&work.folder, &["rev-parse", "--absolute-git-dir"]).trim());
    let before = picture(&work.folder);
    for (name, folder) in [
        ("MERGE_HEAD", false),
        ("CHERRY_PICK_HEAD", false),
        ("REVERT_HEAD", false),
        ("BISECT_LOG", false),
        ("rebase-merge", true),
        ("rebase-apply", true),
    ] {
        let mark = git_dir.join(name);
        if folder {
            std::fs::create_dir(&mark).expect("folder");
        } else {
            // The commit of `HEAD`, as git writes it.
            write(&mark, &git(&work.folder, &["rev-parse", "HEAD"]));
        }
        assert_eq!(
            refused(preview(&w, id).await, ErrorCode::FailedPrecondition),
            IN_OPERATION,
            "{name}"
        );
        assert_eq!(
            refused(archive(&w, id, Vec::new()).await, ErrorCode::FailedPrecondition),
            IN_OPERATION,
            "{name}"
        );
        if folder {
            std::fs::remove_dir(&mark).expect("remove");
        } else {
            std::fs::remove_file(&mark).expect("remove");
        }
        untouched(&w, &work, &before);
    }
    preview(&w, id).await.expect("no operation any more");
    w.registry.shutdown().await;
}

// ------------------------------------------------------------- 7.3

#[tokio::test(flavor = "multi_thread")]
async fn e45_the_preview_lists_what_an_archive_would_lose_and_changes_nothing() {
    let w = EngineWorld::new("exit 1").await;
    let project = project(&w).await;
    // `gen` is a folder that the project builds again.
    let main = w.main("alpha");
    write(
        &main.join("bastion.json"),
        r#"{"copyList": [".env*"], "sharedFolders": ["data"], "rebuildable": ["gen"]}"#,
    );
    let work = work_in(&w, &project).await;
    let (id, folder) = (work.id(), &work.folder);
    // What no entry names: a build folder at the top and deeper, a folder
    // of `rebuildable`, a file of a write that did not end, and a copy of
    // a master file that did not change.
    write(&folder.join("node_modules/m/i.js"), "js");
    write(&folder.join("pkg/node_modules/m/i.js"), "js");
    write(&folder.join("pkg/x.log"), "four");
    write(&folder.join("gen/out.log"), "built again");
    write(&folder.join("target/huge.log"), "built again");
    write(&folder.join(".bastion-write-0123"), "half a write");
    git(&main, &["config", "core.excludesFile", "/dev/null"]);
    write(&folder.join(".env.local"), "only in this workspace\n");
    write(&main.join(".env.same"), "same\n");
    write(&folder.join(".env.same"), "same\n");
    let terminal = open_terminal(&w, id).await.expect("a terminal");
    let before = picture(folder);
    let status_before = git(folder, &["status", "--porcelain"]);
    let index_before = std::fs::read(Path::new(git(folder, &["rev-parse", "--absolute-git-dir"]).trim()).join("index")).expect("index");

    let seen = preview(&w, id).await.expect("the preview");
    let nested = |name: &str| {
        picture(&folder.join(name))
            .values()
            .map(|what| what.split(' ').nth(1).expect("bytes").parse::<u64>().expect("a number"))
            .sum::<u64>()
            + common::archive_world::picture(&folder.join(name).join(".git"))
                .values()
                .map(|what| what.split(' ').nth(1).expect("bytes").parse::<u64>().expect("a number"))
                .sum::<u64>()
    };
    assert_eq!(
        lost_of(&seen),
        vec![
            (".env", 9, LostWhy::ChangedCopy),
            (".env.local", 23, LostWhy::ChangedCopy),
            ("big.bin", BIG, LostWhy::TooLarge),
            ("build/", 8, LostWhy::Ignored),
            ("fresh/", nested("fresh"), LostWhy::NestedRepo),
            ("pkg/x.log", 4, LostWhy::Ignored),
            ("sub/", nested("sub"), LostWhy::NestedRepo),
            ("top.log", 6, LostWhy::Ignored),
        ],
        "sorted by path, with the bytes of each"
    );
    assert!(seen.lost.iter().all(|entry| entry.count == 0));
    // Part 17 (CONTRACTS-17.md 3.3): every new workspace also has its own
    // live "Setup" terminal, which the archive closes too.
    assert_eq!(seen.live_terminals.len(), 2, "{:?}", seen.live_terminals);
    assert!(seen.live_terminals.contains(&terminal.terminal_id));
    assert!(seen.running_chats.is_empty());

    // Nothing changed: no file, no index, no status, no ref, no state.
    untouched(&w, &work, &before);
    assert_eq!(git(folder, &["status", "--porcelain"]), status_before);
    let index_after = std::fs::read(Path::new(git(folder, &["rev-parse", "--absolute-git-dir"]).trim()).join("index")).expect("index");
    assert_eq!(index_after, index_before);
    assert!(checkpoint_refs(&work.main, id).is_empty(), "a preview makes no checkpoint");
    assert!(w.tmp_files().is_empty(), "{:?}", w.tmp_files());
    assert!(w.registry.session(&terminal.terminal_id).is_some(), "the terminal lives");
    w.registry.shutdown().await;
}

// ------------------------------------------------------------- 7.4

#[tokio::test(flavor = "multi_thread")]
async fn e45_the_choices_are_checked_before_anything_changes() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let (id, folder) = (work.id(), &work.folder);
    write(&folder.join("cache/c1.bin"), "cache one");
    write(&folder.join("logs/a.log"), "a");
    write(&folder.join("logs/b.log"), "b");
    write(&folder.join("src/gen.log"), "beside tracked files");
    let terminal = open_terminal(&w, id).await.expect("a terminal");
    let before = picture(folder);
    let seen = preview(&w, id).await.expect("the preview");
    let invalid = |sent: Vec<pb::ArchiveChoice>| {
        let (w, work, before) = (&w, &work, &before);
        async move {
            let text = refused(archive(w, work.id(), sent).await, ErrorCode::InvalidArgument);
            untouched(w, work, before);
            text
        }
    };
    let all = choices(&seen, &[]);

    // A missing choice.
    assert_eq!(invalid(all[1..].to_vec()).await, "\".env\" has no choice");
    assert_eq!(invalid(Vec::new()).await, "\".env\" has no choice");
    // A choice for a path that is not an entry.
    let mut more = all.clone();
    more.push(pb::ArchiveChoice {
        path: "README.md".to_string(),
        choice: LostChoice::Delete as i32,
    });
    assert_eq!(invalid(more.clone()).await, "\"README.md\" is not an entry of the lost list");
    // The entry `…` of a list that has none.
    more[all.len()].path = "…".to_string();
    more[all.len()].choice = LostChoice::Keep as i32;
    assert_eq!(invalid(more).await, "\"…\" is not an entry of the lost list");
    // A choice that is none of the three.
    let mut none = all.clone();
    none[0].choice = 0;
    assert!(invalid(none).await.contains("is not MOVE_TO_SHARED, KEEP or DELETE"));

    // MOVE_TO_SHARED: the worktree tree holds a path under the top.
    let shared = |named: &[(&str, LostChoice)]| choices(&seen, named);
    let text = invalid(shared(&[("src/gen.log", LostChoice::MoveToShared)])).await;
    assert!(text.starts_with("\"src\" holds files that git tracks"), "{text}");
    // A repository with a commit is a link in the tree: its top holds a path.
    let text = invalid(shared(&[("sub/", LostChoice::MoveToShared)])).await;
    assert!(text.starts_with("\"sub\" holds files"), "{text}");
    // Every entry under the top has the same choice.
    let text = invalid(shared(&[("logs/a.log", LostChoice::MoveToShared)])).await;
    assert!(text.starts_with("\"logs/b.log\" is under \"logs\" too"), "{text}");
    // Not a changed copy.
    let text = invalid(shared(&[(".env", LostChoice::MoveToShared)])).await;
    assert!(text.contains("changed copy"), "{text}");
    // Only a folder.
    let text = invalid(shared(&[("top.log", LostChoice::MoveToShared)])).await;
    assert_eq!(text, "\"top.log\" is not a folder: only a folder can become a shared folder");
    // The main folder has the top already, with something in it.
    write(&work.main.join("cache/of-the-owner.txt"), "the owner's");
    let text = invalid(shared(&[("cache/", LostChoice::MoveToShared)])).await;
    assert!(text.starts_with("\"cache\" exists in the main folder already"), "{text}");
    std::fs::remove_file(work.main.join("cache/of-the-owner.txt")).expect("remove");
    // The project file cannot be written.
    write(&work.main.join("bastion.json"), "{ not json");
    let text = invalid(shared(&[("cache/", LostChoice::MoveToShared)])).await;
    assert!(text.starts_with("the project file cannot be read"), "{text}");
    assert_eq!(std::fs::read_to_string(work.main.join("bastion.json")).expect("read"), "{ not json");
    assert!(
        std::fs::read_dir(work.main.join("cache"))
            .expect("the empty folder")
            .next()
            .is_none()
    );

    // Nothing was stopped by any of these.
    assert!(w.registry.session(&terminal.terminal_id).is_some(), "the terminal lives");
    assert!(checkpoint_refs(&work.main, id).is_empty());
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_an_archive_keeps_moves_and_deletes_by_the_choices() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let (id, folder) = (work.id().to_string(), work.folder.clone());
    write(&folder.join("cache/c1.bin"), "cache one");
    write(&folder.join("cache/deep/c2.bin"), "cache two");
    // An empty folder of that name in the main folder is no obstacle.
    std::fs::create_dir(work.main.join("cache")).expect("folder");
    let terminal = open_terminal(&w, &id).await.expect("a terminal");
    let before = picture(&folder);
    let head = git(&folder, &["rev-parse", "HEAD"]);
    let mut host = w.registry.subscribe_host();

    let seen = preview(&w, &id).await.expect("the preview");
    let chosen = choices(
        &seen,
        &[
            ("cache/", LostChoice::MoveToShared),
            ("top.log", LostChoice::Delete),
            ("build/", LostChoice::Delete),
        ],
    );
    let command_id = new_id();
    let archived = match w.run_with(&command_id, archive_body(&id, chosen.clone())).await {
        Ok(Outcome::Workspace(workspace)) => workspace,
        other => panic!("archive_workspace: {other:?}"),
    };

    // Step 8: the state, the time, and the port block is free.
    assert_eq!(archived.state, WorkspaceState::Archived as i32);
    assert_eq!((archived.step, &archived.error), (0, &None));
    assert!(archived.archived_ms > 0);
    assert_eq!(w.stored_workspace(&id), archived);
    assert!(open_intents(&w).is_empty());
    let next = w.workspace(&work.project.project_id).await;
    assert_eq!(next.port_base, archived.port_base, "the block of an archived workspace is free");
    // The states on the `host` stream, in their order.
    let mut states = Vec::new();
    while let Ok((_, event)) = host.events.try_recv() {
        if let Event::WorkspaceUpserted(workspace) = event
            && workspace.workspace_id == id
        {
            states.push((workspace.state(), workspace.step()));
        }
    }
    assert_eq!(
        states,
        [
            (WorkspaceState::Archiving, WorkspaceStep::Archive),
            (WorkspaceState::Archived, WorkspaceStep::Unspecified)
        ]
    );
    // Step 2: the terminal is closed.
    assert!(w.registry.session(&terminal.terminal_id).is_none());
    // Steps 3 and 7: checkpoints of the kind BEFORE_ARCHIVE only (the one
    // of step 3, and the one right before the worktree went, which no
    // longer holds what step 5 moved), and the number of the newest in the row.
    let rows = w.store.lock().expect("lock").checkpoints_of(&id, 10).expect("read");
    assert!(rows.len() == 1 || rows.len() == 2, "{rows:?}");
    assert!(rows.iter().all(|row| row.kind == pb::CheckpointKind::BeforeArchive));
    assert_eq!(archive_columns(&w, &id).0, rows[0].n);
    // Each checkpoint has its ref, and the ref that keeps the owner's index.
    let refs = checkpoint_refs(&work.main, &id);
    for row in &rows {
        for name in [format!("{}", row.n), format!("index-{}", row.n)] {
            assert!(refs.contains(&format!("refs/bastion/cp/{id}/{name}")), "{name} in {refs:?}");
        }
    }
    assert_eq!(refs.len(), rows.len() * 2);
    // Step 5, KEEP: under `state/archive/<id>/files/`, at its path.
    let files = kept(&w, &id).join("files");
    let kept_now = picture(&files);
    for path in [".env", "big.bin", "fresh/f.txt", "sub/s.txt", "sub/later.txt", "sub/.git/HEAD"] {
        assert_eq!(kept_now.get(path), before.get(path), "{path}");
    }
    assert!(!files.join("top.log").exists() && !files.join("build").exists() && !files.join("cache").exists());
    // MOVE_TO_SHARED: in the main folder, and in the shared folders of the project file.
    assert_eq!(std::fs::read_to_string(work.main.join("cache/c1.bin")).expect("read"), "cache one");
    assert_eq!(
        std::fs::read_to_string(work.main.join("cache/deep/c2.bin")).expect("read"),
        "cache two"
    );
    assert_eq!(w.row(&work.project.project_id).settings.shared_folders, ["data", "cache"]);
    let file: Value = serde_json::from_str(&std::fs::read_to_string(work.main.join("bastion.json")).expect("read")).expect("json");
    assert_eq!(file["sharedFolders"], json!(["data", "cache"]));
    // Step 6: `.context`.
    assert_eq!(
        std::fs::read_to_string(kept(&w, &id).join("context/plan.md")).expect("read"),
        "the plan\n"
    );
    // Step 7: the worktree is gone, from the disk and from git. The branch stays.
    assert!(!folder.exists());
    assert!(!git(&work.main, &["worktree", "list", "--porcelain"]).contains(&id));
    assert_eq!(git(&work.main, &["rev-parse", &format!("refs/heads/{}", archived.branch)]), head);
    // The shared folder was not touched.
    assert_eq!(
        std::fs::read_to_string(work.main.join("data/shared.txt")).expect("read"),
        "shared by every workspace\n"
    );
    // The same command again: the stored result, and nothing runs.
    match w.run_with(&command_id, archive_body(&id, chosen)).await {
        Ok(Outcome::Workspace(again)) => assert_eq!(again, archived),
        other => panic!("the repeat: {other:?}"),
    }

    // The restore: what was deleted is gone, and what moved is a link.
    let restored = restore(&w, &id).await.expect("the restore");
    assert_eq!(restored.state, WorkspaceState::Ready as i32);
    let after = picture(&folder);
    let mut expected: std::collections::BTreeMap<String, String> = before
        .into_iter()
        .filter(|(path, _)| !path.starts_with("cache/") && !path.starts_with("build/") && path != "top.log")
        .collect();
    expected.insert("cache".to_string(), format!("link to {}", work.main.join("cache").display()));
    assert_eq!(after, expected);
    // The block went to the workspace that was made in between.
    assert_ne!(restored.port_base, 0);
    assert_ne!(restored.port_base, next.port_base);
    w.registry.shutdown().await;
}

/// 7.3 and 7.4: a list above `LOST_LIST_MAX` ends with the entry `…`,
/// which can only be kept, and which holds for every entry that the
/// client did not see.
#[tokio::test(flavor = "multi_thread")]
async fn e45_the_rest_of_a_long_list_is_kept_as_a_whole() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let (id, folder) = (work.id().to_string(), work.folder.clone());
    for n in 0..1_005 {
        write(&folder.join(format!("logs/f{n:04}.log")), &format!("log {n}\n"));
    }
    let before = picture(&folder);
    let seen = preview(&w, &id).await.expect("the preview");
    assert_eq!(seen.lost.len(), 1_001, "LOST_LIST_MAX entries and the rest");
    let rest = seen.lost.last().expect("the rest");
    // What sorts after the first thousand: nine logs, `sub/` and `top.log`.
    assert_eq!((rest.path.as_str(), rest.count, rest.why()), ("…", 11, LostWhy::Unspecified));
    assert!(rest.bytes > 9 * 9);
    assert!(seen.lost.iter().all(|entry| entry.path != "sub/" && entry.path != "top.log"));
    let paths: Vec<&str> = seen.lost[..1_000].iter().map(|entry| entry.path.as_str()).collect();
    assert!(paths.windows(2).all(|pair| pair[0] < pair[1]), "sorted by path");

    // The rest is never deleted and never moved, and it needs its choice.
    for wrong in [LostChoice::Delete, LostChoice::MoveToShared] {
        let text = refused(archive(&w, &id, choices(&seen, &[("…", wrong)])).await, ErrorCode::InvalidArgument);
        assert_eq!(text, "the entry \"…\" can only be kept");
    }
    let mut no_rest = choices(&seen, &[]);
    no_rest.pop();
    assert_eq!(
        refused(archive(&w, &id, no_rest.clone()).await, ErrorCode::InvalidArgument),
        "\"…\" has no choice"
    );
    // A choice for an entry that the owner did not see.
    no_rest.push(pb::ArchiveChoice {
        path: "top.log".to_string(),
        choice: LostChoice::Delete as i32,
    });
    refused(archive(&w, &id, no_rest).await, ErrorCode::InvalidArgument);
    untouched(&w, &work, &before);

    // The shown logs are deleted by choice. Everything of the rest is kept.
    let delete_shown: Vec<(&str, LostChoice)> = paths
        .iter()
        .filter(|path| path.starts_with("logs/"))
        .map(|path| (*path, LostChoice::Delete))
        .collect();
    archive(&w, &id, choices(&seen, &delete_shown)).await.expect("the archive");
    let files = picture(&kept(&w, &id).join("files"));
    assert_eq!(files.keys().filter(|path| path.starts_with("logs/")).count(), 9);
    for path in ["logs/f0996.log", "logs/f1004.log", "top.log", "sub/s.txt", "big.bin"] {
        assert_eq!(files.get(path), before.get(path), "{path}");
    }
    restore(&w, &id).await.expect("the restore");
    let expected: std::collections::BTreeMap<String, String> = before
        .into_iter()
        .filter(|(path, _)| !path.starts_with("logs/") || path.as_str() >= "logs/f0996.log")
        .collect();
    assert_eq!(picture(&folder), expected);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_a_checkpoint_that_fails_ends_the_archive_with_nothing_moved() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id();
    let before = picture(&work.folder);
    let seen = preview(&w, id).await.expect("the preview");
    // A file where the refs of this workspace must be a folder: git cannot
    // write the ref of the checkpoint.
    let refs = work.main.join(".git/refs/bastion/cp");
    write(&refs.join(id), "in the way\n");
    let text = refused(archive(&w, id, choices(&seen, &[])).await, ErrorCode::ToolFailed);
    assert_eq!(text, CHECKPOINT_FAILED);
    untouched(&w, &work, &before);
    // With the ref free again the archive works.
    std::fs::remove_file(refs.join(id)).expect("remove");
    archive(&w, id, choices(&seen, &[])).await.expect("the archive");
    w.registry.shutdown().await;
}

/// Puts the fake agent `tests/common/e45_agent.py` in the place of
/// `claude` for the engine of `w`. Its head says what steers it.
fn fake_agent(w: &EngineWorld) {
    let claude = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/common/e45_agent.py");
    write(
        &Paths::new(w.top.join("root")).settings_file(),
        &json!({ "claude_path": claude }).to_string(),
    );
}

fn lines(w: &EngineWorld, name: &str) -> Vec<Value> {
    std::fs::read_to_string(w.top.join(name))
        .unwrap_or_default()
        .lines()
        .map(|line| serde_json::from_str(line).expect("a line of JSON"))
        .collect()
}

async fn chat(w: &EngineWorld, workspace_id: &str) -> Result<String, pb::Error> {
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace_id.to_string(),
        ..Default::default()
    });
    match w.run(create).await? {
        Outcome::Chat(chat) => Ok(chat.chat_id),
        other => panic!("create_chat: {other:?}"),
    }
}

fn send(chat_id: &str, text: &str) -> Body {
    Body::SendPrompt(pb::SendPrompt {
        steer: false,
        chat_id: chat_id.to_string(),
        prompt_id: new_id(),
        blocks: vec![pb::PromptBlock {
            block: Some(Block::Text(text.to_string())),
        }],
    })
}

fn listed(w: &EngineWorld, chat_id: &str) -> pb::Chat {
    let snapshot = w.registry.subscribe_host().snapshot;
    snapshot
        .chats
        .into_iter()
        .find(|chat| chat.chat_id == chat_id)
        .expect("the chat is on the host stream")
}

/// Waits until `done`. At the end of the patience, `seen` says what the
/// test looked at.
async fn until<T: std::fmt::Debug>(what: &str, seen: impl Fn() -> T, done: impl Fn(&T) -> bool) {
    let deadline = Instant::now() + PATIENCE * 2;
    loop {
        let now = seen();
        if done(&now) {
            return;
        }
        assert!(Instant::now() < deadline, "{what} did not happen: {now:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// Step 1 of an archive, the commands of older parts in the new states
/// (section 2), and the chats after a restore.
#[tokio::test(flavor = "multi_thread")]
async fn e45_an_archive_stops_the_chats_and_the_old_commands_are_refused_until_the_restore() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    let chat_id = chat(&w, &id).await.expect("a chat");
    w.run(send(&chat_id, "first")).await.expect("the first prompt");
    until(
        "the end of the first turn",
        || listed(&w, &chat_id),
        |chat| chat.state() == SessionState::Idle,
    )
    .await;
    // The second turn stays open, and a third prompt waits behind it.
    write(&w.top.join("hold"), "");
    w.run(send(&chat_id, "second")).await.expect("the second prompt");
    until("the second turn", || lines(&w, "prompts.jsonl"), |prompts| prompts.len() == 2).await;
    w.run(send(&chat_id, "third")).await.expect("the third prompt");
    until("a prompt that waits", || listed(&w, &chat_id), |chat| chat.queued == 1).await;
    let before = picture(&work.folder);

    let seen = preview(&w, &id).await.expect("the preview");
    assert_eq!(seen.running_chats, std::slice::from_ref(&chat_id), "the chat with a turn that runs");
    let archived = archive(&w, &id, choices(&seen, &[])).await.expect("the archive");
    assert_eq!(archived.state, WorkspaceState::Archived as i32);

    // The turn got the interrupt line, the process was stopped, and the queue stays.
    let controls: Vec<String> = lines(&w, "controls.jsonl")
        .iter()
        .map(|line| format!("{} {}", line["subtype"].as_str().expect("subtype"), line["held"]))
        .collect();
    assert_eq!(controls, ["initialize false", "interrupt true"]);
    assert_eq!(lines(&w, "ends.jsonl").len(), 1, "the process ended");
    let now = listed(&w, &chat_id);
    assert_eq!(now.state(), SessionState::Exited);
    assert_eq!(now.queued, 1, "the queue stays");
    assert_eq!(lines(&w, "prompts.jsonl").len(), 2, "the queue did not start");

    // Section 2: what is refused in `ARCHIVED`, and what still works.
    let state_refuses = |result: Result<Outcome, pb::Error>| refused(result, ErrorCode::FailedPrecondition);
    state_refuses(w.run(send(&chat_id, "fourth")).await);
    state_refuses(w.run(Body::RetryChat(pb::RetryChat { chat_id: chat_id.clone() })).await);
    refused(chat(&w, &id).await, ErrorCode::FailedPrecondition);
    refused(open_terminal(&w, &id).await, ErrorCode::FailedPrecondition);
    state_refuses(
        w.run(Body::RestoreCheckpoint(pb::RestoreCheckpoint {
            workspace_id: id.clone(),
            n: 1,
            chat_id: String::new(),
            ..Default::default()
        }))
        .await,
    );
    state_refuses(
        w.run(Body::UploadAttachment(pb::UploadAttachment {
            workspace_id: id.clone(),
            upload_id: new_id(),
            name: "a.txt".to_string(),
            data: b"a".to_vec(),
            last: true,
            ..Default::default()
        }))
        .await,
    );
    state_refuses(
        w.run(Body::ListFiles(pb::ListFiles {
            workspace_id: id.clone(),
            after: String::new(),
        }))
        .await,
    );
    let watched = Upper::watch_git(&w.engine, id.clone()).await;
    assert_eq!(watched.expect_err("no git stream").code, ErrorCode::FailedPrecondition);
    assert_eq!(lines(&w, "prompts.jsonl").len(), 2, "no prompt reached an agent");
    // The journals stay: the events and the checkpoints are read.
    match w
        .run(Body::ReadEvents(pb::ReadEvents {
            chat_id: chat_id.clone(),
            before_seq: listed(&w, &chat_id).last_seq + 1,
        }))
        .await
    {
        Ok(Outcome::Events(events)) => assert!(!events.events.is_empty()),
        other => panic!("read_events: {other:?}"),
    }
    match w.run(Body::ListCheckpoints(pb::ListCheckpoints { workspace_id: id.clone() })).await {
        Ok(Outcome::Checkpoints(list)) => assert!(!list.checkpoints.is_empty()),
        other => panic!("list_checkpoints: {other:?}"),
    }
    Upper::watch_session(&w.engine, chat_id.clone(), None, false)
        .await
        .expect("the session stream of a chat of an archived workspace");

    // The restore: the files are back, the chat is as it was, and the next
    // prompt starts a process that resumes the session.
    std::fs::remove_file(w.top.join("hold")).expect("remove");
    restore(&w, &id).await.expect("the restore");
    assert_eq!(picture(&work.folder), before);
    assert_eq!(listed(&w, &chat_id).queued, 1);
    w.run(send(&chat_id, "after the restore"))
        .await
        .expect("a prompt after the restore");
    until(
        "the turns after the restore",
        || lines(&w, "prompts.jsonl"),
        |prompts| prompts.len() == 4,
    )
    .await;
    let starts = lines(&w, "starts.jsonl");
    assert_eq!(starts.len(), 2);
    assert_eq!(starts[0]["resume"], "");
    assert_ne!(starts[1]["resume"], "", "the process after the restore resumes the session");
    assert_eq!(starts[1]["cwd"], starts[0]["cwd"], "in the same folder");
    let prompts: Vec<String> = lines(&w, "prompts.jsonl")
        .iter()
        .map(|line| line["text"][0].as_str().expect("text").to_string())
        .collect();
    assert_eq!(
        prompts,
        ["first", "second", "third", "after the restore"],
        "the queue went on in its order"
    );
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.4 step 4: a file that came after the preview, while the archive
/// stopped the agents, has no choice. The archive stops, and the
/// workspace is `READY` with every file.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_file_that_came_after_the_preview_stops_the_archive() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    // An agent that takes half a second to end: step 1 lasts that long.
    write(&w.top.join("slow"), "");
    let chat_id = chat(&w, &id).await.expect("a chat");
    w.run(send(&chat_id, "first")).await.expect("a prompt");
    until(
        "the end of the turn",
        || listed(&w, &chat_id),
        |chat| chat.state() == SessionState::Idle,
    )
    .await;
    let seen = preview(&w, &id).await.expect("the preview");

    // A process that the engine does not know writes a file as soon as the archive began.
    let (store, late) = (w.store.clone(), work.folder.join("late.log"));
    let watched = id.clone();
    let writer = std::thread::spawn(move || {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let state = store
                .lock()
                .expect("lock")
                .workspace(&watched)
                .expect("read")
                .expect("the workspace")
                .state;
            if state == WorkspaceState::Archiving as i32 {
                std::fs::write(&late, "came after the preview\n").expect("write");
                return;
            }
            assert!(Instant::now() < deadline, "the archive never began");
            std::thread::sleep(Duration::from_millis(2));
        }
    });
    let result = archive(&w, &id, choices(&seen, &[])).await;
    writer.join().expect("the writer");
    assert_eq!(refused(result, ErrorCode::FailedPrecondition), FILES_CHANGED);

    let stored = w.stored_workspace(&id);
    assert_eq!(stored.state, WorkspaceState::Ready as i32);
    assert_eq!((stored.step, &stored.error, stored.archived_ms), (0, &None, 0));
    assert_eq!(archive_columns(&w, &id), (0, String::new()), "the archive columns are cleared");
    assert!(open_intents(&w).is_empty());
    assert!(!kept(&w, &id).join("files").exists(), "nothing was moved");
    assert!(work.folder.join("big.bin").exists() && work.folder.join("late.log").exists());
    // The new preview shows the file, and with a choice for it the archive works.
    let again = preview(&w, &id).await.expect("the new preview");
    assert!(again.lost.iter().any(|entry| entry.path == "late.log"));
    archive(&w, &id, choices(&again, &[])).await.expect("the archive");
    assert_eq!(
        std::fs::read_to_string(kept(&w, &id).join("files/late.log")).expect("kept"),
        "came after the preview\n"
    );
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.1: a step from 4 on that fails leaves the workspace in `ARCHIVING`
/// with `step` and `error`. A start of the engine leaves it there. The
/// same command again goes on from that step with the stored choices: the
/// choices of the resend are not read.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_resend_goes_on_from_the_step_that_failed_with_the_stored_choices() {
    let mut w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id().to_string();
    let before = picture(&work.folder);
    let seen = preview(&w, &id).await.expect("the preview");
    // A file where the folder of the archives must be: step 5 cannot keep anything.
    let archives = w.top.join("root/state/archive");
    write(&archives, "in the way\n");
    let chosen = choices(&seen, &[("top.log", LostChoice::Delete)]);
    let error = archive(&w, &id, chosen).await.expect_err("step 5 fails");
    assert_eq!(error.code, ErrorCode::Internal as i32);
    assert!(error.message.starts_with("the archive stopped at a step."), "{error:?}");
    assert!(!error.message.contains(&*w.top.to_string_lossy()), "no path of the host: {error:?}");

    let stuck = w.stored_workspace(&id);
    assert_eq!(stuck.state, WorkspaceState::Archiving as i32);
    assert_eq!(stuck.step, WorkspaceStep::Archive as i32);
    assert_eq!(stuck.error.as_ref().expect("the error"), &error);
    assert_eq!(open_intents(&w), [("archive".to_string(), 5)]);
    assert_eq!(picture(&work.folder), before, "nothing was moved, nothing was removed");
    let (checkpoint, stored_choices) = archive_columns(&w, &id);
    assert_ne!(checkpoint, 0);
    assert!(stored_choices.contains("top.log"));
    // Section 2: in this state only the same archive is taken.
    refused(preview(&w, &id).await, ErrorCode::FailedPrecondition);
    refused(restore(&w, &id).await, ErrorCode::FailedPrecondition);
    refused(delete(&w, &id, &stuck.name).await, ErrorCode::FailedPrecondition);
    refused(open_terminal(&w, &id).await, ErrorCode::FailedPrecondition);

    // A start of the engine leaves an archive with an error for the owner.
    w.restart(true).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(w.stored_workspace(&id), stuck);
    assert_eq!(picture(&work.folder), before);

    // Still in the way: the resend fails at the same step.
    let again = archive(&w, &id, Vec::new()).await.expect_err("still in the way");
    assert_eq!(again, error);
    assert_eq!(open_intents(&w), [("archive".to_string(), 5)]);

    // The way is free. The resend names other choices: they are not read.
    std::fs::remove_file(&archives).expect("remove");
    let wrong: Vec<pb::ArchiveChoice> = seen
        .lost
        .iter()
        .map(|entry| pb::ArchiveChoice {
            path: entry.path.clone(),
            choice: LostChoice::Delete as i32,
        })
        .collect();
    let archived = archive(&w, &id, wrong).await.expect("the resend goes on");
    assert_eq!(archived.state, WorkspaceState::Archived as i32);
    assert_eq!(archived.error, None);
    assert!(open_intents(&w).is_empty());
    let files = picture(&kept(&w, &id).join("files"));
    assert_eq!(files.get("big.bin"), before.get("big.bin"), "kept, as the first command said");
    assert_eq!(files.get(".env"), before.get(".env"));
    assert!(!files.contains_key("top.log"), "deleted, as the first command said");
    // The row names the checkpoint that was taken right before the worktree went.
    let rows = w.store.lock().expect("lock").checkpoints_of(&id, 10).expect("read");
    assert_eq!(archive_columns(&w, &id).0, rows[0].n);
    assert!(rows[0].n >= checkpoint);

    restore(&w, &id).await.expect("the restore");
    let mut expected = before.clone();
    expected.remove("top.log");
    assert_eq!(picture(&work.folder), expected);
    w.registry.shutdown().await;
}

// ------------------------------------------------------------- 7.5

#[tokio::test(flavor = "multi_thread")]
async fn e45_a_restore_brings_every_byte_back_as_work_that_is_not_staged() {
    let w = EngineWorld::new("exit 1").await;
    let project = project(&w).await;
    let main = w.main("alpha");
    write(
        &main.join("bastion.json"),
        r#"{"copyList": [".env*"], "sharedFolders": ["data"], "setupCommand": "echo setup > setup.out"}"#,
    );
    let work = work_in(&w, &project).await;
    let (id, folder) = (work.id().to_string(), work.folder.clone());
    let before = picture(&folder);
    let status_before = status(&folder);
    let raw_before = git(&folder, &["status", "--porcelain"]);
    assert!(
        raw_before.contains("M  src/lib.rs") && raw_before.contains("A  staged-new.txt"),
        "{raw_before}"
    );
    let head = git(&folder, &["rev-parse", "HEAD"]);
    let first_setup = work.workspace.setup_terminal_id.clone();
    assert!(!first_setup.is_empty());
    let shared_before = picture(&main.join("data"));

    let archived = archive_keeping_all(&w, &id).await;
    assert!(!folder.exists());
    assert_eq!(picture(&main.join("data")), shared_before, "the shared folder was not touched");
    let mut host = w.registry.subscribe_host();
    let restored = restore(&w, &id).await.expect("the restore");

    assert_eq!(restored.state, WorkspaceState::Ready as i32);
    assert_eq!((restored.step, &restored.error, restored.archived_ms), (0, &None, 0));
    assert_eq!(restored.port_base, archived.port_base, "the old block, which was free");
    assert_eq!(w.stored_workspace(&id), restored);
    assert_eq!(archive_columns(&w, &id), (0, String::new()));
    assert!(open_intents(&w).is_empty());
    assert!(!kept(&w, &id).exists(), "the folder of the archive is removed");
    let mut states = Vec::new();
    while let Ok((_, event)) = host.events.try_recv() {
        if let Event::WorkspaceUpserted(workspace) = event
            && workspace.workspace_id == id
        {
            states.push((workspace.state(), workspace.step()));
        }
    }
    assert_eq!(states.first(), Some(&(WorkspaceState::Restoring, WorkspaceStep::Restore)));
    assert_eq!(states.last(), Some(&(WorkspaceState::Ready, WorkspaceStep::Unspecified)));

    // Every byte of every file, the modes, the links.
    assert_eq!(picture(&folder), before);
    assert_eq!(picture(&main.join("data")), shared_before);
    // On its branch, at the same commit, with the work not staged.
    assert_eq!(git(&folder, &["branch", "--show-current"]).trim(), archived.branch);
    assert_eq!(git(&folder, &["rev-parse", "HEAD"]), head);
    assert_eq!(status(&folder), status_before);
    let raw_after = git(&folder, &["status", "--porcelain"]);
    assert!(
        raw_after.contains(" M src/lib.rs") && raw_after.contains("?? staged-new.txt"),
        "{raw_after}"
    );
    assert!(
        git(&folder, &["diff", "--cached", "--name-only"]).trim().is_empty(),
        "nothing is staged"
    );
    // The kept `.env` stays: the copy step does not replace it.
    assert_eq!(std::fs::read_to_string(folder.join(".env")).expect("read"), "SECRET=2\n");
    // The setup command, in a new terminal, typed and not entered (it is not approved).
    assert_ne!(restored.setup_terminal_id, first_setup);
    assert!(w.registry.session(&restored.setup_terminal_id).is_some());
    assert!(!folder.join("setup.out").exists());

    // A second archive and restore of the same workspace.
    archive_keeping_all(&w, &id).await;
    restore(&w, &id).await.expect("the second restore");
    assert_eq!(picture(&folder), before);
    assert_eq!(status(&folder), status_before);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e45_a_restore_refuses_a_branch_that_moved_and_makes_a_branch_that_is_gone() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let (id, folder) = (work.id().to_string(), work.folder.clone());
    let before = picture(&folder);
    let head = git(&folder, &["rev-parse", "HEAD"]).trim().to_string();
    let archived = archive_keeping_all(&w, &id).await;
    let branch_ref = format!("refs/heads/{}", archived.branch);
    let kept_before = picture(&kept(&w, &id));

    // A commit on the branch that the checkpoint does not know.
    let tree = git(&work.main, &["rev-parse", &format!("{head}^{{tree}}")]).trim().to_string();
    let newer = git(&work.main, &["commit-tree", &tree, "-p", &head, "-m", "after the archive"])
        .trim()
        .to_string();
    git(&work.main, &["update-ref", &branch_ref, &newer]);
    assert_eq!(refused(restore(&w, &id).await, ErrorCode::FailedPrecondition), BRANCH_MOVED);
    assert_eq!(w.stored_workspace(&id), archived, "nothing changes");
    assert_eq!(picture(&kept(&w, &id)), kept_before);
    assert!(!folder.exists() && open_intents(&w).is_empty());
    assert_eq!(
        git(&work.main, &["rev-parse", &branch_ref]).trim(),
        newer,
        "the new commit is not hidden"
    );

    // The branch is checked out in another folder.
    git(&work.main, &["update-ref", &branch_ref, &head]);
    let elsewhere = w.top.join("elsewhere");
    git(
        &work.main,
        &["worktree", "add", "-q", elsewhere.to_str().expect("utf-8"), &archived.branch],
    );
    assert_eq!(refused(restore(&w, &id).await, ErrorCode::FailedPrecondition), CHECKED_OUT);
    assert_eq!(w.stored_workspace(&id), archived);
    assert!(!folder.exists() && open_intents(&w).is_empty());
    git(&work.main, &["worktree", "remove", "--force", elsewhere.to_str().expect("utf-8")]);

    // Something at the place of the worktree that the engine did not make.
    write(&folder.join("not-ours.txt"), "not of the engine\n");
    refused(restore(&w, &id).await, ErrorCode::FailedPrecondition);
    assert_eq!(
        std::fs::read_to_string(folder.join("not-ours.txt")).expect("read"),
        "not of the engine\n"
    );
    std::fs::remove_dir_all(&folder).expect("remove");

    // The branch is gone: it is made again at the head of the checkpoint.
    git(&work.main, &["branch", "-D", &archived.branch]);
    let restored = restore(&w, &id).await.expect("the restore");
    assert_eq!(restored.state, WorkspaceState::Ready as i32);
    assert_eq!(git(&work.main, &["rev-parse", &branch_ref]).trim(), head);
    assert_eq!(git(&folder, &["branch", "--show-current"]).trim(), archived.branch);
    assert_eq!(picture(&folder), before);
    w.registry.shutdown().await;
}

/// A submodule that the owner fetched in the workspace has its git folder
/// under the worktree's own folder in the repository of the project, which
/// goes with the worktree. A commit that was made in the submodule and
/// never pushed must come back with the restore.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_submodule_of_the_workspace_keeps_its_commits_over_an_archive() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let (id, folder) = (work.id().to_string(), work.folder.clone());
    let local = submodule(&w, &work);
    let before = picture(&folder);

    let seen = preview(&w, &id).await.expect("the preview");
    assert!(
        seen.lost
            .iter()
            .any(|entry| entry.path == "lib/" && entry.why() == LostWhy::NestedRepo),
        "{:?}",
        seen.lost
    );
    archive(&w, &id, choices(&seen, &[])).await.expect("the archive");
    assert!(!folder.exists());
    restore(&w, &id).await.expect("the restore");

    assert_eq!(picture(&folder), before);
    assert_eq!(
        git(&folder.join("lib"), &["rev-parse", "HEAD"]),
        local,
        "the commit of the submodule is back"
    );
    assert_eq!(git(&folder.join("lib"), &["status", "--porcelain"]).trim(), "?? dirty.txt");
    assert!(git(&folder.join("lib"), &["log", "--oneline"]).contains("local work"));
    assert!(!kept(&w, &id).exists(), "nothing is left in the archive");
    w.registry.shutdown().await;
}

/// A folder that the workspace kept, under a name that the project shares
/// since the archive: step 4 of the restore cannot put a link there. The
/// error names the folder and says what the owner can do from the app (no
/// terminal opens in `RESTORING`), and the resend after that works.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_kept_folder_at_the_name_of_a_shared_folder_says_what_to_do() {
    let w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let (id, folder) = (work.id().to_string(), work.folder.clone());
    let before = picture(&folder);
    archive_keeping_all(&w, &id).await;
    // `build` was kept with the archive. Now the project shares that name.
    let file = work.main.join("bastion.json");
    write(&file, r#"{"copyList": [".env*"], "sharedFolders": ["data", "build"]}"#);

    let error = restore(&w, &id).await.expect_err("step 4 cannot link it");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    assert_eq!(
        error.message,
        "\"build\" is a folder with files in this workspace, and a shared folder of the project: \
         take it out of the shared folders of the project, then restore again"
    );
    assert!(!error.message.contains(&*w.top.to_string_lossy()));
    let stuck = w.stored_workspace(&id);
    assert_eq!(stuck.state, WorkspaceState::Restoring as i32);
    assert_eq!(stuck.error.as_ref(), Some(&error));
    assert_eq!(
        std::fs::read_to_string(folder.join("build/out/o.bin")).expect("the kept folder is whole"),
        "12345"
    );
    // The same answer for as long as the project shares the name.
    assert_eq!(restore(&w, &id).await.expect_err("still shared"), error);

    // What the text says, as the app does it: the settings of the project.
    let mut settings = w.row(&work.project.project_id).settings;
    settings.shared_folders.retain(|entry| entry != "build");
    let update = Body::UpdateProject(pb::UpdateProject {
        project_id: work.project.project_id.clone(),
        name: work.project.name.clone(),
        organization_id: work.project.organization_id.clone(),
        branch_prefix: work.project.branch_prefix.clone(),
        settings: Some(settings),
        approve_setup: false,
    });
    w.run(update).await.expect("update_project works while a workspace restores");
    let restored = restore(&w, &id).await.expect("the resend goes on");
    assert_eq!(restored.state, WorkspaceState::Ready as i32);
    assert_eq!(picture(&folder), before);
    w.registry.shutdown().await;
}

/// 7.1: a step of a restore that fails leaves `RESTORING` with `step` and
/// `error`, and the same command again goes on.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_restore_that_failed_goes_on_at_the_resend() {
    let mut w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let (id, folder) = (work.id().to_string(), work.folder.clone());
    let before = picture(&folder);
    let status_before = status(&folder);
    archive_keeping_all(&w, &id).await;
    // The shared folder of the main folder is a file now: step 4 cannot link it.
    let data = work.main.join("data");
    std::fs::rename(&data, work.main.join("data-aside")).expect("aside");
    write(&data, "a file in the way\n");

    let error = restore(&w, &id).await.expect_err("step 4 fails");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    assert!(!error.message.contains(&*w.top.to_string_lossy()), "no path of the host: {error:?}");
    let stuck = w.stored_workspace(&id);
    assert_eq!(stuck.state, WorkspaceState::Restoring as i32);
    assert_eq!(stuck.step, WorkspaceStep::Restore as i32);
    assert_eq!(stuck.error.as_ref().expect("the error"), &error);
    assert_eq!(open_intents(&w), [("restore".to_string(), 4)]);
    // In this state only the same restore is taken.
    refused(archive(&w, &id, Vec::new()).await, ErrorCode::FailedPrecondition);
    refused(delete(&w, &id, &stuck.name).await, ErrorCode::FailedPrecondition);
    refused(open_terminal(&w, &id).await, ErrorCode::FailedPrecondition);
    // A start of the engine leaves it for the owner.
    w.restart(true).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(w.stored_workspace(&id), stuck);

    std::fs::remove_file(&data).expect("remove");
    std::fs::rename(work.main.join("data-aside"), &data).expect("back");
    let restored = restore(&w, &id).await.expect("the resend goes on");
    assert_eq!(restored.state, WorkspaceState::Ready as i32);
    assert_eq!(restored.error, None);
    assert_eq!(picture(&folder), before);
    assert_eq!(status(&folder), status_before);
    assert!(open_intents(&w).is_empty());
    assert!(!kept(&w, &id).exists());
    w.registry.shutdown().await;
}

// ------------------------------------------------------------- 7.6

#[tokio::test(flavor = "multi_thread")]
async fn e45_delete_removes_an_archived_workspace_and_nothing_else() {
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    let other = work_in(&w, &work.project).await;
    // A chat with a turn in each workspace: journals, usage rows, checkpoints.
    let (chat_id, other_chat) = (chat(&w, &id).await.expect("a chat"), chat(&w, other.id()).await.expect("a chat"));
    w.run(send(&chat_id, "first")).await.expect("a prompt");
    w.run(send(&other_chat, "first")).await.expect("a prompt");
    for chat in [&chat_id, &other_chat] {
        until(
            "the end of the turn",
            || listed(&w, chat),
            |chat| chat.state() == SessionState::Idle,
        )
        .await;
    }
    let usage = |w: &EngineWorld| -> Vec<String> {
        let store = w.store.lock().expect("lock");
        let query = pb::UsageQuery {
            from_ms: 0,
            to_ms: u64::MAX / 2,
            group_by: vec![pb::UsageKey::Workspace as i32],
            ..Default::default()
        };
        let report = store.usage_query(&query).expect("the usage");
        let mut keys: Vec<String> = report.rows.iter().flat_map(|row| row.keys.clone()).collect();
        keys.sort();
        keys
    };
    let usage_before = usage(&w);
    assert_eq!(usage_before.len(), 2, "{usage_before:?}");
    let archived = archive_keeping_all(&w, &id).await;
    let journal = w.top.join("root/state/chats").join(&chat_id);
    let other_journal = picture(&w.top.join("root/state/chats").join(&other_chat));
    assert!(journal.is_dir() && kept(&w, &id).join("files/big.bin").exists());
    assert!(!checkpoint_refs(&work.main, &id).is_empty());
    let other_refs = checkpoint_refs(&work.main, other.id());
    let other_before = picture(&other.folder);
    let main_before = picture(&work.main);
    let branches = git(&work.main, &["branch", "--list"]);

    // Only with its name.
    for wrong in ["", "nope", &archived.name.to_uppercase(), &format!("{} ", archived.name)] {
        assert_eq!(refused(delete(&w, &id, wrong).await, ErrorCode::InvalidArgument), NAME_DIFFERS);
    }
    // The other workspace is `READY`: it cannot be deleted.
    refused(delete(&w, other.id(), &other.workspace.name).await, ErrorCode::FailedPrecondition);
    assert!(journal.is_dir() && kept(&w, &id).join("files/big.bin").exists());
    assert_eq!(w.stored_workspace(&id), archived);

    let mut host = w.registry.subscribe_host();
    let command_id = new_id();
    assert!(matches!(
        w.run_with(&command_id, delete_body(&id, &archived.name)).await,
        Ok(Outcome::Done(_))
    ));

    // The rows, the journals, the checkpoint refs and the kept files are gone.
    {
        let store = w.store.lock().expect("lock");
        assert_eq!(store.workspace(&id).expect("read"), None);
        assert!(store.chats_of(&id).expect("read").is_empty());
        assert!(store.chat(&chat_id).expect("read").is_none());
        assert!(store.checkpoints_of(&id, 10).expect("read").is_empty());
    }
    assert!(open_intents(&w).is_empty());
    assert!(!journal.exists() && !kept(&w, &id).exists());
    assert!(checkpoint_refs(&work.main, &id).is_empty());
    // The events of the `host` stream, and its snapshot.
    let mut removed = Vec::new();
    while let Ok((_, event)) = host.events.try_recv() {
        match event {
            Event::ChatRemoved(gone) => removed.push(format!("chat {}", gone.id)),
            Event::WorkspaceRemoved(gone) => removed.push(format!("workspace {}", gone.id)),
            _ => {}
        }
    }
    assert_eq!(removed, [format!("chat {chat_id}"), format!("workspace {id}")]);
    let snapshot = w.registry.subscribe_host().snapshot;
    assert!(snapshot.workspaces.iter().all(|workspace| workspace.workspace_id != id));
    assert!(snapshot.chats.iter().all(|chat| chat.chat_id != chat_id));
    refused(
        w.run(Body::ReadEvents(pb::ReadEvents {
            chat_id: chat_id.clone(),
            ..Default::default()
        }))
        .await,
        ErrorCode::NotFound,
    );

    // What stays: the branch, the usage rows, the main folder, and everything of the other workspace.
    assert_eq!(git(&work.main, &["branch", "--list"]), branches, "the branch stays");
    assert_eq!(usage(&w), usage_before, "the usage rows stay");
    assert_eq!(picture(&work.main), main_before);
    assert_eq!(picture(&other.folder), other_before);
    assert_eq!(checkpoint_refs(&work.main, other.id()), other_refs);
    assert_eq!(picture(&w.top.join("root/state/chats").join(&other_chat)), other_journal);
    assert_eq!(w.stored_workspace(other.id()).state, WorkspaceState::Ready as i32);
    w.run(send(&other_chat, "second")).await.expect("the other chat works");

    // The same command again: its stored result. A new one: no such workspace.
    assert!(matches!(
        w.run_with(&command_id, delete_body(&id, &archived.name)).await,
        Ok(Outcome::Done(_))
    ));
    refused(delete(&w, &id, &archived.name).await, ErrorCode::NotFound);
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.6: a delete that stops in the middle keeps its intent. The workspace
/// cannot come back then (some of it is gone), and the same delete again
/// goes on to the end.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_delete_that_failed_goes_on_at_the_resend_and_no_restore_comes_between() {
    use std::os::unix::fs::PermissionsExt;
    let w = EngineWorld::new("exit 1").await;
    fake_agent(&w);
    let work = work(&w).await;
    let id = work.id().to_string();
    let chat_id = chat(&w, &id).await.expect("a chat");
    w.run(send(&chat_id, "first")).await.expect("a prompt");
    until(
        "the end of the turn",
        || listed(&w, &chat_id),
        |chat| chat.state() == SessionState::Idle,
    )
    .await;
    let archived = archive_keeping_all(&w, &id).await;
    let journal = w.top.join("root/state/chats").join(&chat_id);
    assert!(journal.is_dir());
    // The folder of its checkpoint refs cannot be written: git cannot remove them.
    let refs = work.main.join(".git/refs/bastion/cp").join(&id);
    std::fs::set_permissions(&refs, std::fs::Permissions::from_mode(0o555)).expect("mode");

    let error = delete(&w, &id, &archived.name).await.expect_err("the refs stay");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    assert!(error.message.starts_with("the delete stopped."), "{error:?}");
    assert!(!error.message.contains(&*w.top.to_string_lossy()), "no path of the host: {error:?}");
    // The journal went first. The rows, the refs and the kept files are there.
    assert!(!journal.exists());
    assert_eq!(w.stored_workspace(&id), archived);
    assert!(!checkpoint_refs(&work.main, &id).is_empty());
    assert!(kept(&w, &id).join("files/big.bin").exists(), "the kept files go after the refs");
    assert_eq!(open_intents(&w), [("delete".to_string(), 0)]);
    let text = refused(restore(&w, &id).await, ErrorCode::FailedPrecondition);
    assert_eq!(text, "a delete of this workspace did not finish: send the delete again");
    assert_eq!(w.stored_workspace(&id), archived);

    std::fs::set_permissions(&refs, std::fs::Permissions::from_mode(0o755)).expect("mode");
    delete(&w, &id, &archived.name).await.expect("the resend goes on");
    assert_eq!(w.store.lock().expect("lock").workspace(&id).expect("read"), None);
    assert!(open_intents(&w).is_empty());
    assert!(!kept(&w, &id).exists() && checkpoint_refs(&work.main, &id).is_empty());
    w.engine.stop_agents().await;
    w.registry.shutdown().await;
}

/// 7.1: nothing else is deleted at a start. Refs and folders that look
/// orphaned stay, and `bastion doctor` names them.
#[tokio::test(flavor = "multi_thread")]
async fn e45_a_start_of_the_engine_deletes_nothing_that_looks_orphaned() {
    let mut w = EngineWorld::new("exit 1").await;
    let work = work(&w).await;
    let id = work.id().to_string();
    archive_keeping_all(&w, &id).await;
    let stranger = new_id();
    let head = git(&work.main, &["rev-parse", "HEAD"]).trim().to_string();
    git(&work.main, &["update-ref", &format!("refs/bastion/cp/{stranger}/1"), &head]);
    write(
        &w.top.join("root/state/archive").join(&stranger).join("files/kept.bin"),
        "of another store",
    );
    write(
        &w.top.join("root/state/chats").join(&stranger).join("1.seg"),
        "a journal with no chat",
    );
    write(&w.top.join("root/w").join(&stranger).join("file.txt"), "a folder with no workspace");
    // An intent of a workspace that is not there, as after a store from a backup.
    let intent = w.store.lock().expect("lock").open_intent("delete", &stranger, 5).expect("intent");
    let root_before = picture(&w.top.join("root/state/archive"));
    let kept_before = picture(&kept(&w, &id));

    w.restart(true).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(picture(&w.top.join("root/state/archive")), root_before);
    assert_eq!(picture(&kept(&w, &id)), kept_before);
    assert_eq!(checkpoint_refs(&work.main, &stranger).len(), 1);
    assert!(w.top.join("root/state/chats").join(&stranger).join("1.seg").exists());
    assert!(w.top.join("root/w").join(&stranger).join("file.txt").exists());
    assert_eq!(w.stored_workspace(&id).state, WorkspaceState::Archived as i32);
    assert!(open_intents(&w).is_empty(), "the intent {intent} of no workspace is closed");
    // The orphans are named.
    let orphans = Engine::orphans_of(&w.store.lock().expect("lock"), &Paths::new(w.top.join("root")));
    assert!(
        orphans.contains(&format!("the folder w/{stranger} has no workspace")),
        "{orphans:?}"
    );
    assert!(
        orphans.contains(&format!("the folder state/archive/{stranger} has no workspace")),
        "{orphans:?}"
    );
    assert_eq!(orphans.len(), 2, "an archived workspace with no folder is no orphan: {orphans:?}");
    // The archive is whole after the restart.
    stored_when(&w, &id, "the archived state", |now| {
        now.is_some_and(|now| now.state == WorkspaceState::Archived as i32)
    })
    .await;
    in_state(&w, &id, WorkspaceState::Archived).await;
    restore(&w, &id).await.expect("the restore after a restart");
    w.registry.shutdown().await;
}
