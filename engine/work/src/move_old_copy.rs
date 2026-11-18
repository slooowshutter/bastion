//! Card E809c. Step 6 of `move_in_finish`: a workspace comes back to a host
//! that holds it as `MOVED` (CONTRACTS-8.md 7.11, D7). Nothing of the old
//! copy is lost: what a checkpoint keeps is in the checkpoint of point 2,
//! the rest in `state/moves/<move_id>/old-copy/`, which only the owner
//! removes.
//!
//! The rules of an archive hold here (`archive.rs`): a step that removes
//! comes after the step that keeps, each point can run again, and nothing
//! outside the folders of this workspace is touched: its worktree
//! `<root>/w/<id>`, its own git folder, the journals of its chats.
//!
//! `old-copy/` holds each part as `state/archive/<id>/` does for an archive
//! (CONTRACTS-6.md 7.4, decision 35; 7.11 after the check of E809c): the
//! lost entries at their paths under `files/`, `.context/` as `context/`,
//! the journal of each chat as `chats/<chat_id>/`, and the git parts under
//! `git/`. So no part can take the name of another.

use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::TOOL_TIMEOUT;
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_store::CheckpointRow;

use crate::engine::{Engine, failed, now_ms};
use crate::move_build::OLD_COPY;
use crate::move_finish::Finishing;
use crate::moves::{self, Conflict};
use crate::{checkpoint, git};

/// The parts of `old-copy/`.
const FILES: &str = "files";
const CONTEXT: &str = "context";
const CHATS: &str = "chats";
const GIT: &str = "git";
/// What `old-copy/git/` keeps of `<git folder>/worktrees/<name>/`: the git
/// folders of its submodules, the reflog of its `HEAD`, its own refs.
const GIT_PARTS: [&str; 3] = ["modules", "logs", "refs"];
/// The file in `state/moves/<move_id>/` that says: the removal of the old
/// copy began. From then on its worktree is never looked at again: a
/// worktree that is half removed must never become a checkpoint or a lost
/// list (as the mark `removing` of an archive).
const REMOVING: &str = "removing";
/// The text of CONTRACTS-6.md 7.5 step 2 (step 9 says it too): a folder at
/// the place of the worktree that is not a worktree of the project.
const FOLDER_THERE: &str = "the folder of this workspace is there already: move it away first";

/// What is at `path`, with no link followed. `None`: nothing.
async fn look(path: &Path) -> Result<Option<std::fs::Metadata>, EngineError> {
    match tokio::fs::symlink_metadata(path).await {
        Ok(meta) => Ok(Some(meta)),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(EngineError::internal("a look at the old copy", error)),
    }
}

/// Disk work on a blocking thread: a folder of the old copy can hold
/// gigabytes.
async fn blocking(work: impl FnOnce() -> Result<(), EngineError> + Send + 'static) -> Result<(), EngineError> {
    tokio::task::spawn_blocking(work)
        .await
        .map_err(|error| EngineError::internal("the disk work of an old copy", error))?
}

/// `moves::move_into` with `Conflict::Beside`. A `src` that is gone moved
/// already.
fn kept(src: &Path, dest: &Path) -> Result<(), EngineError> {
    moves::move_into(src, dest, Conflict::Beside).map_err(|error| EngineError::internal("a move of the old copy", error))
}

impl Engine {
    /// The old copy of `finishing.workspace`, after the branch check of step
    /// 4 and the row of step 5 (7.11):
    /// 1. `forget_chats_of` the workspace: the engine stops holding the chats
    ///    of the old copy;
    /// 2. a checkpoint of the old copy of the kind `BEFORE_MOVE_IN`
    ///    (`checkpoint::take_after`, `last` the highest number of the rows
    ///    here and of `rows.json`, with its commit), so its number is above
    ///    every number of the package; its row is written to the store now,
    ///    and step 8 keeps it;
    /// 3. the lost entries of the old copy (CONTRACTS-6.md 7.3, rebuildable
    ///    folders left out), its `.context/` and the journals of its chats
    ///    to `old-copy/` (`moves::move_into`, `Conflict::Beside`);
    ///    `modules/`, `logs/` and `refs/` of its git folder to
    ///    `old-copy/git/`;
    /// 4. `git worktree remove --force` and `git worktree prune`, as an
    ///    archive removes a worktree (`drop_worktree`).
    ///
    /// Each point can run again: a worktree that is gone skips 2 to 4.
    pub(crate) async fn keep_old_copy(&self, finishing: &Finishing) -> Result<(), EngineError> {
        let f = finishing;
        let id = &f.workspace.workspace_id;
        // 1. No journal of the old copy is open while it moves.
        self.forget_chats_of(id);
        self.crash_point("move_in:6:chats").await;

        let folder = self.worktree_folder(id)?;
        let old_copy = f.folder.join(OLD_COPY);
        let removing = f.folder.join(REMOVING);
        let main = Path::new(&f.project.main_path);
        let env = self.project_env(&f.project)?;
        let marked = look(&removing).await?.is_some();
        let worktree = look(&folder).await?.is_some();
        let own = match worktree {
            true => self.own_worktree(id, main, &folder, &env, marked).await?,
            false => None,
        };
        if own.is_some() && !marked {
            // 2. On every run, a resend included: what the owner did since
            // the run before is kept too.
            self.old_copy_checkpoint(f, &folder, &env).await?;
            self.crash_point("move_in:6:checkpoint").await;
            // 3. What no checkpoint keeps.
            self.keep_old_files(f, &folder, &old_copy).await?;
        }
        // 3. The journals are not in the worktree: they are kept even when
        // it is gone, for step 12 writes the moved journals at their place.
        self.keep_journals(id, &old_copy).await?;
        self.crash_point("move_in:6:journals").await;
        if worktree {
            let path = removing.clone();
            blocking(move || {
                let synced = std::fs::File::create(&path)
                    .and_then(|mark| mark.sync_all())
                    .and_then(|()| path.parent().map_or(Ok(()), |folder| std::fs::File::open(folder)?.sync_all()));
                synced.map_err(|error| EngineError::internal("the mark of the removal of an old copy", error))
            })
            .await?;
            // 3. What git keeps for this worktree alone, in its own folder
            // inside the repository, which goes with the worktree.
            if let Some(own) = &own {
                for part in GIT_PARTS {
                    let (src, dest) = (own.join(part), old_copy.join(GIT).join(part));
                    blocking(move || kept(&src, &dest)).await?;
                }
            }
            self.crash_point("move_in:6:git").await;
            // 4. In the line of the project, as an archive removes it.
            let line = self.line(&f.project.project_id);
            let _turn = line.lock().await;
            self.drop_worktree(id, main, &folder, &env).await?;
        }
        match tokio::fs::remove_file(&removing).await {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                Err(EngineError::internal("the mark of the removal of an old copy", error))
            }
            _ => Ok(()),
        }
    }

    /// The own git folder of the worktree at `folder`, which is there. A
    /// link or a file at its place, or a `.git` that names a git folder that
    /// is not this worktree's (7.11 a), is not the engine's: nothing of it is
    /// used, moved or removed, and the owner moves it away. With the mark
    /// `REMOVING` a folder with no `.git` is a worktree that git removed in
    /// part: `None`, and the removal goes on.
    async fn own_worktree(
        &self,
        id: &str,
        main: &Path,
        folder: &Path,
        env: &git::Env,
        marked: bool,
    ) -> Result<Option<PathBuf>, EngineError> {
        let real = look(folder).await?.is_some_and(|meta| meta.is_dir());
        let own = match real {
            true => self.own_git_folder(main, folder, env).await?,
            false => None,
        };
        if own.is_none() && (!real || !marked || look(&folder.join(".git")).await?.is_some()) {
            tracing::error!(workspace = %id, folder = %folder.display(), "the folder of an old copy is not a worktree of its project: nothing of it was used or removed");
            return Err(failed(ErrorCode::FailedPrecondition, FOLDER_THERE));
        }
        Ok(own)
    }

    /// Point 2, on each run: `take_after` with `last` the highest row here
    /// (a checkpoint of the old copy that a run before made) or of
    /// `rows.json`. Nothing that changed: no new number. The owner's index
    /// is kept beside it before its row is written, so a run that stopped
    /// before the row takes both again (the ref at that number has no row,
    /// and is written over). Then, as archive step 7 does, the checkpoint
    /// that keeps the old copy must be there with every object whole, before
    /// anything of the worktree goes.
    async fn old_copy_checkpoint(&self, f: &Finishing, folder: &Path, env: &git::Env) -> Result<(), EngineError> {
        let id = &f.workspace.workspace_id;
        let here = self.store(|s| s.checkpoints_of(id, 1))?;
        let package = f
            .rows
            .checkpoints
            .iter()
            .max_by_key(|row| row.n)
            .map(|row| (row.n, row.commit_id.as_str()));
        // On the same number the commit of `rows.json` is the one that step
        // 4 fetched.
        let last = match (package, here.first().map(|row| (row.n, row.commit_id.as_str()))) {
            (Some(package), Some(here)) if here.0 > package.0 => Some(here),
            (package, here) => package.or(here),
        };
        let kind = pb::CheckpointKind::BeforeMoveIn;
        let tools = self.tools()?;
        let taken = {
            let line = self.checkpoint_line(id);
            let _one_at_a_time = line.lock().await;
            checkpoint::take_after(tools, folder, env, id, kind, "", last).await?
        };
        self.keep_index(&f.workspace, &f.project, taken.n).await?;
        self.crash_point("move_in:6:index").await;
        if taken.made {
            self.store(|s| {
                s.insert_checkpoint(&CheckpointRow {
                    workspace_id: id.clone(),
                    n: taken.n,
                    commit_id: taken.commit_id.clone(),
                    head_id: taken.head_id.clone(),
                    branch: taken.branch.clone(),
                    kind,
                    turn_id: String::new(),
                    created_ms: now_ms(),
                    skipped: taken.skipped.clone(),
                })
            })?;
            tracing::info!(workspace = %id, n = taken.n, "the checkpoint of the old copy is kept");
        } else {
            tracing::info!(workspace = %id, n = taken.n, "the old copy equals checkpoint n: no new one is made");
        }
        let (main, n, commit) = (Path::new(&f.project.main_path), taken.n, taken.commit_id.as_str());
        if checkpoint::head_of(tools, main, env, n, commit).await?.is_none() {
            return Err(EngineError::internal(
                "the old copy",
                format!("its checkpoint {n} is not there: nothing was removed"),
            ));
        }
        checkpoint::check_objects_within(tools, main, env, n, commit, TOOL_TIMEOUT)
            .await
            .map_err(|error| EngineError::internal("the old copy", format!("{}: nothing was removed", error.message)))
    }

    /// Point 3 in the worktree: every entry of the lost list as it is now
    /// (an entry that moved in an earlier run is not in it any more), then
    /// `.context/`.
    async fn keep_old_files(&self, f: &Finishing, folder: &Path, old_copy: &Path) -> Result<(), EngineError> {
        let list = self.lost_of(&f.workspace, &f.project).await?;
        let files = old_copy.join(FILES);
        for entry in &list.entries {
            let (folder, relative, files) = (folder.to_path_buf(), entry.relative(), files.clone());
            blocking(move || {
                // A folder on the way that became a link since the list was
                // made would lead out of the worktree.
                if !moves::stays_inside(&folder, &relative) {
                    return Err(EngineError::internal(
                        "keep a file of an old copy",
                        format!("{} leaves the worktree", relative.display()),
                    ));
                }
                kept(&folder.join(&relative), &files.join(&relative))
            })
            .await?;
            self.crash_point("move_in:6:kept").await;
        }
        let (src, dest) = (folder.join(".context"), old_copy.join(CONTEXT));
        blocking(move || kept(&src, &dest)).await
    }

    /// Point 3 for the chats: the journal of each chat of the old copy. The
    /// rows here are still those of the old copy: step 8 comes later.
    async fn keep_journals(&self, workspace_id: &str, old_copy: &Path) -> Result<(), EngineError> {
        let chats = self.store(|s| s.chats_of(workspace_id))?;
        for chat in chats {
            // The path is built from nothing but the ID.
            if !is_valid_id(&chat.chat_id) {
                return Err(EngineError::internal("the journal of a chat", "its ID is not a UUID"));
            }
            let (src, dest) = (self.paths().chat(&chat.chat_id), old_copy.join(CHATS).join(&chat.chat_id));
            blocking(move || kept(&src, &dest)).await?;
        }
        Ok(())
    }
}

/// The worlds of the acceptance tests, for the tests below that need a
/// whole engine.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;

    use pitwall_core::Paths;
    use pitwall_protocol::ids::new_id;
    use pitwall_protocol::pb::command::Body;
    use pitwall_protocol::pb::command_result::Result as Outcome;
    use pitwall_protocol::pb::{WorkspaceState, WorkspaceStep};
    use pitwall_store::{MoveRow, MoveRowState, MoveSide};

    use super::common::engine_world::{EngineWorld, PATIENCE};
    use super::common::{git, write};
    use super::*;
    use crate::engine::MOVE_IN;
    use crate::move_package::{MoveCheckpointRow, MoveRows, MoveWorkspaceRow};

    /// A workspace whose worktree is the old copy of a send back, at step
    /// 6: its work, a checkpoint that the package holds too, what the owner
    /// did after the move, a chat with its journal, and the parts of its
    /// own git folder.
    struct OldCopy {
        w: EngineWorld,
        f: Finishing,
        /// The worktree.
        folder: PathBuf,
        main: PathBuf,
        chat_id: String,
        /// The files of the journal of the chat, with their bytes.
        journal: BTreeMap<PathBuf, Vec<u8>>,
        /// The number of the checkpoint of the package.
        package_n: u32,
    }

    impl OldCopy {
        async fn new() -> OldCopy {
            let mut w = EngineWorld::new("exit 1").await;
            let agent = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/common/e45_agent.py");
            write(&paths(&w).settings_file(), &serde_json::json!({ "claude_path": agent }).to_string());
            w.restart(true).await;
            let project = w.project("alpha", "").await;
            let workspace = w.workspace(&project.project_id).await;
            let id = workspace.workspace_id.clone();
            let folder = w.folder(&id);
            let main = w.main("alpha");
            write(&folder.join("README.md"), "# test\n\nchanged in the old copy\n");
            write(&folder.join("notes.txt"), "untracked\n");
            write(&folder.join("top.log"), "an ignored log\n");
            write(&folder.join(".env"), "SECRET=changed\n");
            write(&folder.join(".context/plan.md"), "the plan\n");
            let project_row = w.row(&project.project_id);
            // The checkpoint of the first move: here, and in `rows.json`.
            let package = w
                .engine
                .take_checkpoint(&workspace, &project_row, pb::CheckpointKind::BeforeMove, "")
                .await
                .expect("the checkpoint of the package");
            // What the owner did in the old copy after the move.
            write(&folder.join("late.txt"), "written after the move\n");
            let chat_id = match w
                .run(Body::CreateChat(pb::CreateChat {
                    workspace_id: id.clone(),
                    ..Default::default()
                }))
                .await
            {
                Ok(Outcome::Chat(chat)) => chat.chat_id,
                other => panic!("create_chat: {other:?}"),
            };
            write(&paths(&w).chat(&chat_id).join("kept.txt"), "of the old copy\n");
            let journal = files_in(&paths(&w).chat(&chat_id));
            // The parts of the own git folder: a ref of this worktree alone,
            // and the git folder of a submodule.
            git(&folder, &["update-ref", "refs/worktree/kept", "HEAD"]);
            let own = PathBuf::from(git(&folder, &["rev-parse", "--absolute-git-dir"]).trim());
            write(&own.join("modules/sub/HEAD"), "the git folder of a submodule\n");

            // The row of step 5, and what step 6 gets.
            let move_id = new_id();
            let mut workspace = w.stored_workspace(&id);
            workspace.state = WorkspaceState::Moving as i32;
            workspace.step = WorkspaceStep::MoveIn as i32;
            workspace.move_id = move_id.clone();
            let intent_id = {
                let store = w.store.lock().expect("lock");
                store.update_workspace(&workspace).expect("the row of step 5");
                let intent = store.open_intent(MOVE_IN, &id, 5_000).expect("the intent");
                store.set_intent_step(&intent, 6).expect("step 6");
                intent
            };
            let move_folder = paths(&w).move_folder(&move_id);
            std::fs::create_dir_all(&move_folder).expect("the folder of the move");
            let f = Finishing {
                row: MoveRow {
                    move_id: move_id.clone(),
                    workspace_id: id.clone(),
                    side: MoveSide::In,
                    manifest: Vec::new(),
                    include_shared: Vec::new(),
                    target_host_id: String::new(),
                    organization_id: String::new(),
                    project_id: String::new(),
                    state: MoveRowState::Open,
                    created_ms: 1_000,
                    done_ms: None,
                },
                manifest: pb::MoveManifest {
                    move_id,
                    workspace_id: id.clone(),
                    checkpoint_n: package.n,
                    checkpoint_max: package.n,
                    ..Default::default()
                },
                intent_id,
                folder: move_folder,
                rows: MoveRows {
                    version: 1,
                    workspace: MoveWorkspaceRow {
                        name: workspace.name.clone(),
                        branch: workspace.branch.clone(),
                        start_ref: workspace.start_ref.clone(),
                        created_ms: workspace.created_ms,
                        checkpoint_seq: package.n,
                    },
                    chats: Vec::new(),
                    checkpoints: vec![MoveCheckpointRow {
                        workspace_id: id.clone(),
                        n: package.n,
                        commit_id: package.commit_id.clone(),
                        head_id: package.head_id.clone(),
                        branch: package.branch.clone(),
                        kind: pb::CheckpointKind::BeforeMove as i32,
                        turn_id: String::new(),
                        created_ms: 1_000,
                        skipped: Vec::new(),
                    }],
                },
                project: project_row,
                workspace,
                old_copy: true,
                head: String::new(),
            };
            OldCopy {
                w,
                f,
                folder,
                main,
                chat_id,
                journal,
                package_n: package.n,
            }
        }

        fn old_copy(&self) -> PathBuf {
            self.f.folder.join(OLD_COPY)
        }

        async fn keep(&self) {
            self.w.engine.keep_old_copy(&self.f).await.expect("step 6");
        }

        /// Runs step 6 until `point`, where it stops for ever, as a kill
        /// there (`Engine::crash_point`); then that task is gone.
        async fn stop_at(&self, point: &str) {
            let engine = self.w.engine.clone();
            engine.crash_at(point);
            let finishing = self.f.clone();
            let task = tokio::spawn(async move { engine.keep_old_copy(&finishing).await });
            tokio::time::timeout(PATIENCE, self.w.engine.crashed())
                .await
                .unwrap_or_else(|_| panic!("step 6 never came to {point}"));
            task.abort();
            assert!(task.await.is_err_and(|error| error.is_cancelled()), "the task is gone");
            self.w.engine.crash_at("no point");
        }

        /// The own git folder of the worktree, as git names it.
        fn own(&self) -> PathBuf {
            PathBuf::from(git(&self.folder, &["rev-parse", "--absolute-git-dir"]).trim())
        }

        /// The rows of the kind `BEFORE_MOVE_IN`.
        fn kept_checkpoints(&self) -> Vec<CheckpointRow> {
            let rows = self
                .w
                .store
                .lock()
                .expect("lock")
                .checkpoints_of(&self.f.workspace.workspace_id, usize::MAX)
                .expect("read");
            rows.into_iter()
                .filter(|row| row.kind == pb::CheckpointKind::BeforeMoveIn)
                .collect()
        }

        /// The text of `path` in a commit of the project.
        fn in_commit(&self, commit: &str, path: &str) -> String {
            git(&self.main, &["show", &format!("{commit}:{path}")])
        }

        /// Whether the engine holds the chat: `read_events` looks at the
        /// question only for a chat that it holds (a new chat has no event,
        /// so the question is refused as `INVALID_ARGUMENT`); for a stored
        /// chat that it does not hold the answer is `INTERNAL`.
        async fn holds_chat(&self) -> bool {
            let read = Body::ReadEvents(pb::ReadEvents {
                chat_id: self.chat_id.clone(),
                before_seq: 1,
            });
            match self.w.run(read).await {
                Ok(_) => true,
                Err(error) => error.code != ErrorCode::NotFound as i32 && error.code != ErrorCode::Internal as i32,
            }
        }

        /// What a whole step 6 leaves, whatever stopped it before: one
        /// checkpoint of the old copy with what the owner did there, every
        /// part in `old-copy/` once, the worktree gone, no mark.
        fn assert_kept_whole(&self) {
            let kept = self.kept_checkpoints();
            assert_eq!(kept.len(), 1, "one checkpoint of the old copy: {kept:?}");
            assert!(kept[0].n > self.package_n, "{} above {}", kept[0].n, self.package_n);
            assert_eq!(
                git(
                    &self.main,
                    &[
                        "rev-parse",
                        &format!("refs/pitwall/cp/{}/{}", self.f.workspace.workspace_id, kept[0].n)
                    ]
                )
                .trim(),
                kept[0].commit_id,
                "its ref"
            );
            assert_eq!(self.in_commit(&kept[0].commit_id, "late.txt"), "written after the move\n");
            assert_eq!(
                self.in_commit(&kept[0].commit_id, "README.md"),
                "# test\n\nchanged in the old copy\n"
            );
            assert_eq!(self.in_commit(&kept[0].commit_id, "notes.txt"), "untracked\n");

            let old_copy = self.old_copy();
            let all = files_in(&old_copy);
            assert!(
                all.keys().all(|path| !path.to_string_lossy().contains(".pitwall-kept-")),
                "nothing kept twice: {:?}",
                all.keys()
            );
            assert_eq!(
                files_in(&old_copy.join(FILES)),
                BTreeMap::from([
                    (PathBuf::from(".env"), b"SECRET=changed\n".to_vec()),
                    (PathBuf::from("top.log"), b"an ignored log\n".to_vec()),
                ]),
                "the lost entries"
            );
            assert_eq!(
                files_in(&old_copy.join(CONTEXT)),
                BTreeMap::from([(PathBuf::from("plan.md"), b"the plan\n".to_vec())])
            );
            assert_eq!(files_in(&old_copy.join(CHATS).join(&self.chat_id)), self.journal, "the journal");
            assert!(!paths(&self.w).chat(&self.chat_id).exists(), "the journal moved");
            let git_parts = files_in(&old_copy.join(GIT));
            for part in ["modules/sub/HEAD", "logs/HEAD", "refs/worktree/kept"] {
                assert!(git_parts.contains_key(Path::new(part)), "{part} in {:?}", git_parts.keys());
            }

            assert!(!self.folder.exists(), "the worktree is removed");
            let listed = git(&self.main, &["worktree", "list", "--porcelain"]);
            assert!(!listed.contains(&self.f.workspace.workspace_id), "{listed}");
            assert!(!self.f.folder.join(REMOVING).exists(), "no mark is left");
        }
    }

    fn paths(w: &EngineWorld) -> Paths {
        Paths::new(w.top.join("root"))
    }

    /// Every file under `folder` (no link followed) with its bytes, by its
    /// path relative to `folder`.
    fn files_in(folder: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
        fn walk(top: &Path, dir: &Path, into: &mut BTreeMap<PathBuf, Vec<u8>>) {
            let Ok(entries) = std::fs::read_dir(dir) else { return };
            for entry in entries.flatten() {
                let path = entry.path();
                let meta = std::fs::symlink_metadata(&path).expect("look");
                if meta.is_dir() {
                    walk(top, &path, into);
                } else {
                    let bytes = std::fs::read(&path).expect("read");
                    into.insert(path.strip_prefix(top).expect("under the top").to_path_buf(), bytes);
                }
            }
        }
        let mut found = BTreeMap::new();
        walk(folder, folder, &mut found);
        found
    }

    /// 7.11: the chats leave the engine, the checkpoint holds what the
    /// owner did in the old copy, the lost entries, `.context/`, the journal
    /// and the parts of the own git folder are in `old-copy/`, then the
    /// worktree goes.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_old_copy_kept_whole() {
        let o = OldCopy::new().await;
        assert!(o.holds_chat().await, "the engine holds the chat before");
        o.keep().await;
        assert!(!o.holds_chat().await, "point 1: the engine holds the chat no more");
        o.assert_kept_whole();
        o.w.registry.shutdown().await;
    }

    /// Point 3 with a name that is taken in `old-copy/`: the file of the old
    /// copy goes beside it, and both stay.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_name_taken_in_old_copy_keeps_both() {
        let o = OldCopy::new().await;
        let files = o.old_copy().join(FILES);
        write(&files.join("top.log"), "there before\n");
        o.keep().await;
        assert_eq!(std::fs::read_to_string(files.join("top.log")).expect("read"), "there before\n");
        assert_eq!(
            std::fs::read_to_string(files.join("top.log.pitwall-kept-1")).expect("read"),
            "an ignored log\n"
        );
        o.w.registry.shutdown().await;
    }

    /// Each point can run again: a step 6 killed after each point (and in
    /// the middle of points 2, 3 and 4), then run again, and once more,
    /// keeps everything once.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_run_again_after_each_point() {
        for point in [
            "move_in:6:chats",
            "move_in:6:index",
            "move_in:6:checkpoint",
            "move_in:6:kept",
            "move_in:6:journals",
            "move_in:6:git",
            "archive:7:removed",
        ] {
            let o = OldCopy::new().await;
            o.stop_at(point).await;
            o.keep().await;
            o.keep().await;
            o.assert_kept_whole();
            o.w.registry.shutdown().await;
        }
    }

    /// A worktree that is gone skips points 2 to 4: no checkpoint, nothing
    /// of a worktree in `old-copy/`. The journals are not in the worktree,
    /// and are kept still.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_worktree_gone_skips_points_2_to_4() {
        let o = OldCopy::new().await;
        git(&o.main, &["worktree", "remove", "--force", o.folder.to_str().expect("utf-8")]);
        git(&o.main, &["worktree", "prune"]);
        o.keep().await;
        assert!(o.kept_checkpoints().is_empty());
        let old_copy = o.old_copy();
        for part in [FILES, CONTEXT, GIT] {
            assert!(!old_copy.join(part).exists(), "{part}");
        }
        assert_eq!(files_in(&old_copy.join(CHATS).join(&o.chat_id)), o.journal);
        assert!(!o.f.folder.join(REMOVING).exists());
        o.w.registry.shutdown().await;
    }

    /// A folder at the place of the worktree that is not a worktree of the
    /// project: nothing of it is removed, and the owner is told to move it
    /// away.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_foreign_folder_stays() {
        let o = OldCopy::new().await;
        git(&o.main, &["worktree", "remove", "--force", o.folder.to_str().expect("utf-8")]);
        git(&o.main, &["worktree", "prune"]);
        write(&o.folder.join("mine.txt"), "not the engine's\n");
        let error = o.w.engine.keep_old_copy(&o.f).await.expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, FOLDER_THERE));
        assert_eq!(
            std::fs::read_to_string(o.folder.join("mine.txt")).expect("read"),
            "not the engine's\n"
        );
        assert!(o.kept_checkpoints().is_empty());
        o.w.registry.shutdown().await;
    }

    /// 7.11 a: a `.git` of the old copy rewritten to name the git folder of
    /// another workspace. Nothing of that git folder is used or moved (its
    /// `modules/`, `logs/` and `refs/` stay where they are), nothing of the
    /// old copy is removed, and the owner is told to move it away.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_foreign_git_folder_untouched() {
        let o = OldCopy::new().await;
        let other = o.w.workspace(&o.f.project.project_id).await;
        let other_folder = o.w.folder(&other.workspace_id);
        git(&other_folder, &["update-ref", "refs/worktree/other", "HEAD"]);
        let other_own = PathBuf::from(git(&other_folder, &["rev-parse", "--absolute-git-dir"]).trim());
        write(&other_own.join("modules/sub/HEAD"), "the submodule of the other workspace\n");
        let own = o.own();
        let parts = |own: &Path| GIT_PARTS.map(|part| files_in(&own.join(part)));
        let (other_before, own_before) = (parts(&other_own), parts(&own));
        assert!(other_before.iter().all(|files| !files.is_empty()), "{other_before:?}");
        write(&o.folder.join(".git"), &format!("gitdir: {}\n", other_own.display()));

        let env = o.w.engine.project_env(&o.f.project).expect("env");
        let main = o.main.clone();
        assert_eq!(o.w.engine.own_git_folder(&main, &o.folder, &env).await.expect("look"), None);
        assert_eq!(
            o.w.engine.own_git_folder(&main, &other_folder, &env).await.expect("look"),
            Some(std::fs::canonicalize(&other_own).expect("real"))
        );
        let error = o.w.engine.keep_old_copy(&o.f).await.expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, FOLDER_THERE));
        assert_eq!(parts(&other_own), other_before, "the git parts of the other workspace");
        assert_eq!(parts(&own), own_before, "the git parts of the old copy");
        assert!(o.folder.join("top.log").exists() && o.folder.join("late.txt").exists());
        assert!(o.kept_checkpoints().is_empty());
        o.w.registry.shutdown().await;
    }

    /// A link at the place of the worktree is refused on every run, the run
    /// after the mark `REMOVING` too: the worktree it leads to stays.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_link_at_worktree_refused_after_mark() {
        let o = OldCopy::new().await;
        let other = o.w.workspace(&o.f.project.project_id).await;
        let other_folder = o.w.folder(&other.workspace_id);
        git(&o.main, &["worktree", "remove", "--force", o.folder.to_str().expect("utf-8")]);
        std::os::unix::fs::symlink(&other_folder, &o.folder).expect("a link");
        write(&o.f.folder.join(REMOVING), "");
        let error = o.w.engine.keep_old_copy(&o.f).await.expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, FOLDER_THERE));
        assert!(other_folder.join("README.md").exists(), "the other worktree stays");
        let listed = git(&o.main, &["worktree", "list", "--porcelain"]);
        assert!(listed.contains(&other.workspace_id), "{listed}");
        o.w.registry.shutdown().await;
    }

    /// 7.11 b: a step 6 that stopped after its checkpoint, an edit of the
    /// old copy, then a resend: the resend takes the checkpoint again, so
    /// the edit is kept before the worktree goes.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_resend_takes_the_checkpoint_again() {
        let o = OldCopy::new().await;
        o.stop_at("move_in:6:checkpoint").await;
        write(&o.folder.join("README.md"), "# test\n\nedited before the resend\n");
        o.keep().await;
        let kept = o.kept_checkpoints();
        assert_eq!(kept.len(), 2, "{kept:?}");
        assert_eq!(o.in_commit(&kept[0].commit_id, "README.md"), "# test\n\nedited before the resend\n");
        assert_eq!(o.in_commit(&kept[1].commit_id, "README.md"), "# test\n\nchanged in the old copy\n");
        assert!(!o.folder.exists());
        o.w.registry.shutdown().await;
    }

    /// An old copy that equals the newest checkpoint of the package makes no
    /// new one: that checkpoint keeps it. The rest is kept as always.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_old_copy_equal_makes_no_checkpoint() {
        let o = OldCopy::new().await;
        std::fs::remove_file(o.folder.join("late.txt")).expect("as at the move");
        o.keep().await;
        assert!(o.kept_checkpoints().is_empty());
        let rows =
            o.w.store
                .lock()
                .expect("lock")
                .checkpoints_of(&o.f.workspace.workspace_id, usize::MAX)
                .expect("read");
        assert_eq!(rows.iter().map(|row| row.n).collect::<Vec<_>>(), [o.package_n]);
        let files = files_in(&o.old_copy().join(FILES));
        assert_eq!(files.keys().collect::<Vec<_>>(), [Path::new(".env"), Path::new("top.log")]);
        assert!(!o.folder.exists());
        o.w.registry.shutdown().await;
    }

    /// 7.11 c: a checkpoint ref here at a number of the package, with
    /// another commit (as the checkpoint of an old copy that "Remove the
    /// half-made copy" left): step 4 keeps it under
    /// `refs/pitwall/kept/<id>/<n>-<move_id>` before the package's comes.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_step_4_keeps_a_ref_that_the_package_replaces() {
        use super::common::move_world::{PERSONAL, Two, begin, carry, head_of, host_id, in_finish, move_workspace, ok, prepare, preview};
        let two = Two::new().await;
        for w in [&two.source, &two.target] {
            for folder in [".claude", ".codex"] {
                std::fs::create_dir_all(w.top.join("home").join(folder)).expect("an account folder");
            }
        }
        let project = two.source.project("alpha", "").await;
        let id = two.source.workspace(&project.project_id).await.workspace_id;
        write(&two.source.folder(&id).join("README.md"), "# test\n\nchanged on A\n");
        ok("the first move", move_workspace(&two.source, &two.target, &id).await);
        write(&two.target.folder(&id).join("README.md"), "# test\n\nchanged on B\n");

        // The send back, opened on A.
        let seen = ok("preview", preview(&two.target, &id).await);
        let checked = ok("check only", begin(&two.source, &head_of(&seen), PERSONAL, "", true).await);
        assert!(checked.lacks.is_empty(), "{:?}", checked.lacks);
        let manifest = ok("prepare", prepare(&two.target, &id, &host_id(&two.source), &[], false).await);
        let main = two.source.main("alpha");
        let name = format!("refs/pitwall/cp/{id}/{}", manifest.checkpoint_max);
        let planted = git(&main, &["rev-parse", "main"]).trim().to_string();
        git(&main, &["update-ref", &name, &planted]);
        let status = ok("begin", begin(&two.source, &manifest, PERSONAL, "", false).await);
        ok("carry", carry(&two.target, &two.source, &manifest, &status).await);
        ok("the send back", in_finish(&two.source, &manifest.move_id).await);

        let kept = format!("refs/pitwall/kept/{id}/{}-{}", manifest.checkpoint_max, manifest.move_id);
        assert_eq!(git(&main, &["rev-parse", &kept]).trim(), planted, "kept");
        assert_ne!(git(&main, &["rev-parse", &name]).trim(), planted, "the package's");
        two.source.registry.shutdown().await;
        two.target.registry.shutdown().await;
    }

    /// 7.11 a in the archive: step 7 of an archive whose worktree got a
    /// `.git` that names the git folder of another workspace refuses, before
    /// it removes anything, as step 6 does. The archive stays `ARCHIVING`
    /// with the error, every file of the worktree stays, and so do the git
    /// parts of both worktrees.
    #[tokio::test(flavor = "multi_thread")]
    async fn e809c_archive_refuses_a_foreign_git_folder() {
        use super::common::archive_world::{archive_body, choices, picture, preview, stored_when, work};
        use pitwall_term::registry::Upper;
        let mut w = EngineWorld::new("exit 1").await;
        let work = work(&w).await;
        let id = work.id().to_string();
        let other = w.workspace(&work.project.project_id).await;
        let other_folder = w.folder(&other.workspace_id);
        git(&other_folder, &["update-ref", "refs/worktree/other", "HEAD"]);
        let other_own = PathBuf::from(git(&other_folder, &["rev-parse", "--absolute-git-dir"]).trim());
        write(&other_own.join("modules/sub/HEAD"), "the submodule of the other workspace\n");
        git(&work.folder, &["update-ref", "refs/worktree/kept", "HEAD"]);
        let own = PathBuf::from(git(&work.folder, &["rev-parse", "--absolute-git-dir"]).trim());
        write(&own.join("modules/sub/HEAD"), "the submodule of the archived workspace\n");

        // The archive stops for ever as its step 7 begins: a kill there.
        let seen = preview(&w, &id).await.expect("the preview");
        w.engine.crash_at("archive:7");
        let engine = w.engine.clone();
        let body = archive_body(&id, choices(&seen, &[]));
        let command = tokio::spawn(async move {
            engine
                .execute(
                    pb::Command {
                        command_id: new_id(),
                        body: Some(body),
                    },
                    true,
                )
                .await
        });
        tokio::time::timeout(PATIENCE, w.engine.crashed())
            .await
            .expect("the archive came to step 7");
        command.abort();
        // Meanwhile: an edit, and the `.git` names the other git folder.
        write(&work.folder.join("after.txt"), "written while the archive waited\n");
        write(&work.folder.join(".git"), &format!("gitdir: {}\n", other_own.display()));
        let parts = |own: &Path| GIT_PARTS.map(|part| files_in(&own.join(part)));
        let (files_before, own_before, other_before) = (picture(&work.folder), parts(&own), parts(&other_own));

        // The start goes on from step 7, which refuses.
        w.restart(false).await;
        let stopped = stored_when(&w, &id, "the refusal of step 7", |now| now.is_some_and(|now| now.error.is_some()))
            .await
            .expect("the row");
        assert_eq!(stopped.state, WorkspaceState::Archiving as i32, "{stopped:?}");
        let error = stopped.error.expect("the error");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, FOLDER_THERE)
        );
        assert_eq!(picture(&work.folder), files_before, "every file of the worktree stays");
        assert_eq!(parts(&own), own_before, "the git parts of the archived worktree");
        assert_eq!(parts(&other_own), other_before, "the git parts of the other worktree");
        w.registry.shutdown().await;
    }
}
