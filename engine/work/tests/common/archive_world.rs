//! What the tests of card E45 share (`tests/e45_archive.rs`, and the crash
//! tests in `src/archive_crash_tests.rs`): a workspace that holds every
//! kind of work that an archive must keep, a picture of its files, and the
//! four commands.

use std::collections::BTreeMap;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::{LostChoice, WorkspaceState};

use super::engine_world::{EngineWorld, PATIENCE};
use super::{git, write};

/// The project file of the test project.
pub const PROJECT_FILE: &str = r#"{"copyList": [".env*"], "sharedFolders": ["data"]}"#;

/// The size of the file that no checkpoint takes: 11 MiB.
pub const BIG: u64 = 11 * 1024 * 1024;

/// A workspace with work in it.
pub struct Work {
    pub project: pb::Project,
    pub workspace: pb::Workspace,
    /// The worktree.
    pub folder: PathBuf,
    /// The main folder of the project.
    pub main: PathBuf,
}

impl Work {
    pub fn id(&self) -> &str {
        &self.workspace.workspace_id
    }
}

/// The project `alpha`: tracked files, `.env` in the copy list, the shared
/// folder `data`, and the folders `build/`, `cache/` and `node_modules/`
/// that git ignores.
pub async fn project(w: &EngineWorld) -> pb::Project {
    let main = w.main("alpha");
    std::fs::create_dir_all(&main).expect("folder");
    super::repo(&main);
    write(&main.join("src/lib.rs"), "pub fn one() -> u32 {\n    1\n}\n");
    write(&main.join("old.txt"), "an old file\n");
    write(&main.join("run.sh"), "#!/bin/sh\necho run\n");
    std::fs::set_permissions(main.join("run.sh"), std::fs::Permissions::from_mode(0o755)).expect("mode");
    write(&main.join(".gitignore"), ".env*\n*.log\nbuild/\ncache/\nnode_modules/\n");
    write(&main.join(".env"), "SECRET=1\n");
    write(&main.join("pitwall.json"), PROJECT_FILE);
    git(&main, &["add", "."]);
    git(&main, &["commit", "-q", "-m", "settings"]);
    // Not in git: the shared folder is the owner's own.
    write(&main.join("data/shared.txt"), "shared by every workspace\n");
    super::with_origin(&main, &w.origin("alpha"));
    w.open(&main).await
}

/// A workspace of `project` with every kind of work: a changed file, a
/// staged change, a staged new file, a deleted file, untracked files, a
/// changed copy of `.env`, a file that is too big for a checkpoint, an
/// ignored file and an ignored folder, a repository of its own with a
/// commit and one with none, and a note in `.context/`.
pub async fn work_in(w: &EngineWorld, project: &pb::Project) -> Work {
    let workspace = w.workspace(&project.project_id).await;
    let folder = w.folder(&workspace.workspace_id);
    write(&folder.join("README.md"), "# test\n\nchanged, not staged\n");
    write(&folder.join("src/lib.rs"), "pub fn one() -> u32 {\n    2\n}\n");
    git(&folder, &["add", "src/lib.rs"]);
    write(&folder.join("staged-new.txt"), "new and staged\n");
    git(&folder, &["add", "staged-new.txt"]);
    std::fs::remove_file(folder.join("old.txt")).expect("remove");
    write(&folder.join("notes/todo.txt"), "untracked\n");
    write(&folder.join("tool.sh"), "#!/bin/sh\necho tool\n");
    std::fs::set_permissions(folder.join("tool.sh"), std::fs::Permissions::from_mode(0o755)).expect("mode");
    write(&folder.join(".env"), "SECRET=2\n");
    big_file(&folder.join("big.bin"));
    write(&folder.join("top.log"), "a log\n");
    write(&folder.join("build/out/o.bin"), "12345");
    write(&folder.join("build/out/p.bin"), "123");
    write(&folder.join("sub/s.txt"), "in a repository of its own\n");
    git(&folder.join("sub"), &["init", "-q", "-b", "main"]);
    git(&folder.join("sub"), &["add", "."]);
    git(&folder.join("sub"), &["commit", "-q", "-m", "sub"]);
    write(&folder.join("sub/later.txt"), "not committed there\n");
    std::fs::create_dir_all(folder.join("fresh")).expect("folder");
    git(&folder.join("fresh"), &["init", "-q", "-b", "main"]);
    write(&folder.join("fresh/f.txt"), "a repository with no commit\n");
    write(&folder.join(".context/plan.md"), "the plan\n");
    Work {
        project: project.clone(),
        workspace,
        folder,
        main: w.main("alpha"),
    }
}

/// Adds the submodule `lib` to a workspace, as the owner would with `git
/// submodule add`, with a commit in it that was never pushed. The answer
/// is that commit.
pub fn submodule(w: &EngineWorld, work: &Work) -> String {
    let library = w.top.join("library");
    if !library.exists() {
        super::repo(&library);
    }
    let from = library.to_str().expect("utf-8");
    git(
        &work.folder,
        &["-c", "protocol.file.allow=always", "submodule", "--quiet", "add", from, "lib"],
    );
    write(&work.folder.join("lib/local.txt"), "a commit that is only here\n");
    git(&work.folder.join("lib"), &["add", "local.txt"]);
    git(&work.folder.join("lib"), &["commit", "-q", "-m", "local work"]);
    write(&work.folder.join("lib/dirty.txt"), "not committed in the submodule\n");
    git(&work.folder.join("lib"), &["rev-parse", "HEAD"])
}

/// The project and one workspace with work.
pub async fn work(w: &EngineWorld) -> Work {
    let project = project(w).await;
    work_in(w, &project).await
}

/// A file of `BIG` bytes with no blocks on the disk, and bytes at its
/// start and at its end.
pub fn big_file(path: &Path) {
    use std::io::{Seek, SeekFrom, Write};
    let mut file = std::fs::File::create(path).expect("create");
    file.write_all(b"start").expect("write");
    file.set_len(BIG).expect("size");
    file.seek(SeekFrom::Start(BIG - 3)).expect("seek");
    file.write_all(b"end").expect("write");
}

/// Every file and link under `folder` except its own `.git`: the path,
/// with the mode and the bytes of a file, or the target of a link.
pub fn picture(folder: &Path) -> BTreeMap<String, String> {
    fn walk(top: &Path, dir: &Path, into: &mut BTreeMap<String, String>) {
        for entry in std::fs::read_dir(dir).expect("read a folder") {
            let entry = entry.expect("entry");
            let path = entry.path();
            let relative = path.strip_prefix(top).expect("under the top").to_string_lossy().into_owned();
            if relative == ".git" {
                continue;
            }
            let meta = std::fs::symlink_metadata(&path).expect("meta");
            if meta.file_type().is_symlink() {
                let target = std::fs::read_link(&path).expect("link");
                into.insert(relative, format!("link to {}", target.display()));
            } else if meta.is_dir() {
                walk(top, &path, into);
            } else {
                // The index of a repository of its own holds file times
                // that git may write again: its bytes are not the work.
                let bytes = std::fs::read(&path).expect("read");
                let sum = bytes
                    .iter()
                    .fold(0u64, |sum, byte| sum.wrapping_mul(1_099_511_628_211).wrapping_add(u64::from(*byte)));
                into.insert(
                    relative,
                    format!("{:o} {} bytes {sum:x}", meta.permissions().mode() & 0o777, bytes.len()),
                );
            }
        }
    }
    let mut files = BTreeMap::new();
    walk(folder, folder, &mut files);
    files
}

/// `git status --porcelain` with the index letter taken out, as a restore
/// gives the work back (CONTRACTS-6.md 7.5 step 3): a staged change is a
/// change, and a staged new file is untracked.
pub fn status(folder: &Path) -> Vec<String> {
    let mut lines: Vec<String> = git(folder, &["status", "--porcelain"])
        .lines()
        .map(|line| {
            let (index, tree, path) = (&line[..1], &line[1..2], &line[3..]);
            match (index, tree) {
                // A staged submodule comes back as a folder that git does not track.
                ("A", _) if folder.join(path).is_dir() => format!("?? {path}/"),
                ("?", _) | ("A", _) => format!("?? {path}"),
                (" ", tree) => format!(" {tree} {path}"),
                (index, " ") => format!(" {index} {path}"),
                (_, tree) => format!(" {tree} {path}"),
            }
        })
        .collect();
    lines.sort();
    lines
}

pub async fn preview(w: &EngineWorld, workspace_id: &str) -> Result<pb::ArchivePreview, pb::Error> {
    let body = Body::PreviewArchive(pb::PreviewArchive {
        workspace_id: workspace_id.to_string(),
    });
    match w.run(body).await? {
        Outcome::ArchivePreview(preview) => Ok(preview),
        other => panic!("preview_archive: {other:?}"),
    }
}

/// One choice for each entry of a preview: `named` says what, and every
/// other entry is kept.
pub fn choices(preview: &pb::ArchivePreview, named: &[(&str, LostChoice)]) -> Vec<pb::ArchiveChoice> {
    preview
        .lost
        .iter()
        .map(|entry| pb::ArchiveChoice {
            path: entry.path.clone(),
            choice: named
                .iter()
                .find(|(path, _)| *path == entry.path)
                .map_or(LostChoice::Keep, |(_, choice)| *choice) as i32,
        })
        .collect()
}

pub fn archive_body(workspace_id: &str, choices: Vec<pb::ArchiveChoice>) -> Body {
    Body::ArchiveWorkspace(pb::ArchiveWorkspace {
        workspace_id: workspace_id.to_string(),
        choices,
    })
}

pub async fn archive(w: &EngineWorld, workspace_id: &str, choices: Vec<pb::ArchiveChoice>) -> Result<pb::Workspace, pb::Error> {
    match w.run(archive_body(workspace_id, choices)).await? {
        Outcome::Workspace(workspace) => Ok(workspace),
        other => panic!("archive_workspace: {other:?}"),
    }
}

/// A preview, then an archive that keeps every entry.
pub async fn archive_keeping_all(w: &EngineWorld, workspace_id: &str) -> pb::Workspace {
    let seen = preview(w, workspace_id).await.expect("the preview");
    archive(w, workspace_id, choices(&seen, &[])).await.expect("the archive")
}

pub fn restore_body(workspace_id: &str) -> Body {
    Body::RestoreWorkspace(pb::RestoreWorkspace {
        workspace_id: workspace_id.to_string(),
    })
}

pub async fn restore(w: &EngineWorld, workspace_id: &str) -> Result<pb::Workspace, pb::Error> {
    match w.run(restore_body(workspace_id)).await? {
        Outcome::Workspace(workspace) => Ok(workspace),
        other => panic!("restore_workspace: {other:?}"),
    }
}

pub fn delete_body(workspace_id: &str, name: &str) -> Body {
    Body::DeleteWorkspace(pb::DeleteWorkspace {
        workspace_id: workspace_id.to_string(),
        name: name.to_string(),
    })
}

pub async fn delete(w: &EngineWorld, workspace_id: &str, name: &str) -> Result<(), pb::Error> {
    match w.run(delete_body(workspace_id, name)).await? {
        Outcome::Done(_) => Ok(()),
        other => panic!("delete_workspace: {other:?}"),
    }
}

/// Waits until the workspace of the store passes `done`. `None`: the row
/// is gone.
pub async fn stored_when(
    w: &EngineWorld,
    workspace_id: &str,
    what: &str,
    done: impl Fn(Option<&pb::Workspace>) -> bool,
) -> Option<pb::Workspace> {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let now = w.store.lock().expect("lock").workspace(workspace_id).expect("read");
        if done(now.as_ref()) {
            return now;
        }
        assert!(Instant::now() < deadline, "{what} did not happen: {now:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// Waits until the workspace has `state` and no error.
pub async fn in_state(w: &EngineWorld, workspace_id: &str, state: WorkspaceState) -> pb::Workspace {
    let what = format!("the state {state:?}");
    stored_when(w, workspace_id, &what, |now| {
        now.is_some_and(|now| now.state == state as i32 && now.error.is_none())
    })
    .await
    .expect("the workspace")
}

/// The two archive columns of a workspace.
pub fn archive_columns(w: &EngineWorld, workspace_id: &str) -> (u32, String) {
    w.store.lock().expect("lock").archive_of(workspace_id).expect("read")
}

/// The intents that are open.
pub fn open_intents(w: &EngineWorld) -> Vec<(String, u32)> {
    let intents = w.store.lock().expect("lock").open_intents().expect("read");
    intents.into_iter().map(|intent| (intent.kind, intent.step)).collect()
}

/// `state/archive/<id>` of a workspace.
pub fn kept(w: &EngineWorld, workspace_id: &str) -> PathBuf {
    w.top.join("root/state/archive").join(workspace_id)
}

/// The checkpoint refs of a workspace in the repository of the project.
pub fn checkpoint_refs(main: &Path, workspace_id: &str) -> Vec<String> {
    let prefix = format!("refs/pitwall/cp/{workspace_id}/");
    git(main, &["for-each-ref", "--format=%(refname)", &prefix])
        .lines()
        .map(str::to_string)
        .collect()
}
