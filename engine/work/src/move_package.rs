//! Card E806b. The package of a move on the source (CONTRACTS-8.md 7.3 step
//! 4, 7.4): `repo.bundle`, `worktree.pack`, `chats.pack`, `shared.pack`,
//! `rows.json` and `lost.json` in `state/moves/<move_id>/`, and the
//! manifest that describes them.
//!
//! The types of `rows.json` and `lost.json` below are the skeleton's (S8b):
//! the target reads with them (cards E807b, E809a, E809d), so the card
//! writes the functions and keeps the types as they are.

use std::collections::{BTreeMap, BTreeSet};
use std::fs::{DirBuilder, File, Permissions};
use std::io::{ErrorKind, Read, Write};
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use bastion_core::EngineError;
use bastion_core::limits::{MOVE_PACKAGE_MAX_BYTES, MOVE_ROWS_MAX_BYTES, REBUILD_FOLDERS};
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb;
use bastion_protocol::pb::{ErrorCode, LostWhy};
use bastion_store::{ChatRow, MoveRow, ProjectRow};
use prost::Message;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::checkpoint::git_fed;
use crate::copy::matches;
use crate::engine::Engine;
use crate::git::{Env, commit_of};
use crate::helpers::blocking;
use crate::lost::Lost;
use crate::move_chats_out::chats_out;
use crate::move_pack::{PackEntry, PackError, PackKind, write_pack};
use crate::tools::Tools;

/// The files of a package, in the order of the manifest (7.4). `shared.pack`
/// is there only with `include_shared`.
pub const REPO_BUNDLE: &str = "repo.bundle";
pub const WORKTREE_PACK: &str = "worktree.pack";
pub const CHATS_PACK: &str = "chats.pack";
pub const SHARED_PACK: &str = "shared.pack";
pub const ROWS_JSON: &str = "rows.json";
pub const PACKAGE_FILES: [&str; 5] = [REPO_BUNDLE, WORKTREE_PACK, CHATS_PACK, SHARED_PACK, ROWS_JSON];
/// Not in the manifest: it stays on the source after the move (7.4, 7.12).
pub const LOST_JSON: &str = "lost.json";

/// `MoveManifest.version` of this build (7.7, the lack `VERSION`).
pub const MANIFEST_VERSION: u32 = 1;

/// The manifest stored in a `move` row.
pub(crate) fn manifest_of(row: &MoveRow) -> Result<pb::MoveManifest, EngineError> {
    pb::MoveManifest::decode(row.manifest.as_slice()).map_err(|error| EngineError::internal("the manifest of a move", error))
}

/// The text of a package above the limit (7.3 step 4), followed by the
/// limit in GB (`max_bytes / 2^30`, rounded down) and ` GB`.
pub const TOO_LARGE: &str = "the package is larger than ";
/// The text of a git or disk error while the package is made (7.3 step 4).
pub const NOT_MADE: &str = "the package could not be made. The log of the engine has the cause.";

/// `rows.json` (7.4): `{"version":1,"workspace":{…},"chats":[…],"checkpoints":[…]}`.
/// At most `MOVE_ROWS_MAX_BYTES`. The keys are the column names.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveRows {
    /// 1.
    pub version: u32,
    pub workspace: MoveWorkspaceRow,
    pub chats: Vec<MoveChatRow>,
    pub checkpoints: Vec<MoveCheckpointRow>,
}

/// The columns of the `workspace` row that travel (7.4).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveWorkspaceRow {
    pub name: String,
    pub branch: String,
    pub start_ref: String,
    pub created_ms: u64,
    pub checkpoint_seq: u32,
}

/// Every column of one `chat` row (7.4, 8.1).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveChatRow {
    pub chat_id: String,
    pub workspace_id: String,
    pub agent: String,
    pub account: String,
    pub title: String,
    pub model: String,
    pub effort: String,
    pub native_session_id: String,
    pub last_seq: u64,
    pub cuts: u32,
    pub created_ms: u64,
    pub active_ms: u64,
    pub capabilities: Vec<String>,
    pub parent_chat_id: String,
}

/// Every column of one `checkpoint` row (7.4).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveCheckpointRow {
    pub workspace_id: String,
    pub n: u32,
    pub commit_id: String,
    pub head_id: String,
    pub branch: String,
    /// The number of `pb::CheckpointKind`.
    pub kind: i32,
    pub turn_id: String,
    pub created_ms: u64,
    pub skipped: Vec<MoveSkipped>,
}

/// One entry of the column `skipped` of a checkpoint.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveSkipped {
    pub path: String,
    pub bytes: u64,
}

/// `lost.json` (7.4): every entry of the whole lost list of the worktree
/// when the package was made, which "Remove the old copy" compares with
/// (7.12, card E809d).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LostRecord {
    /// As `lost::Lost::path`: relative to the worktree, a folder ends with `/`.
    pub path: String,
    /// The number of `pb::LostWhy`.
    pub kind: i32,
    pub bytes: u64,
    /// The modification time of the entry on the disk, in milliseconds
    /// since 1970 (`symlink_metadata`, no link followed). 0 when it could
    /// not be read.
    pub modified_ms: u64,
}

/// What `make_package` makes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackageRequest {
    /// The ID of the move: the folder `state/moves/<move_id>/`.
    pub move_id: String,
    pub workspace_id: String,
    /// The shared folders that travel: entries of `shared_folders` of the
    /// project (the caller checked them, 7.3).
    pub include_shared: Vec<String>,
    /// The bundle holds the whole history (7.4, `repo.bundle`).
    pub full_bundle: bool,
    /// The checkpoint of step 3 (kind `BEFORE_MOVE`), whose row is in the
    /// store: `checkpoint_n` and `checkpoint_commit` of the manifest.
    pub checkpoint_n: u32,
}

/// The head of the manifest of a workspace (7.1, 7.2): `version`
/// (`MANIFEST_VERSION`), `source_host_id` (the host ID of this engine),
/// `workspace_id`, `name`, `branch`, `start_ref`, `project_name`,
/// `origin_url` (as `Project.origin_url`), `base_branch`,
/// `organization_id`, `organization_name`, `needs` (one entry for each
/// distinct agent and account of the chats of the workspace, sorted) and
/// `chat_ids` (sorted). Every other field is empty or 0: `bytes` is the
/// preview's (card E806a). `NOT_FOUND` for no such workspace. Nothing
/// changes.
pub async fn manifest_head(engine: &Engine, workspace_id: &str) -> Result<pb::MoveManifest, EngineError> {
    let workspace = engine.workspace(workspace_id)?;
    let project = engine.project(&workspace.project_id)?;
    let chats = engine.store(|s| s.chats_of(workspace_id))?;
    head_of(engine, &workspace, &project, &chats).await
}

/// `make_package_within` with `MOVE_PACKAGE_MAX_BYTES`.
pub async fn make_package(engine: &Engine, request: &PackageRequest) -> Result<pb::MoveManifest, EngineError> {
    make_package_within(engine, request, MOVE_PACKAGE_MAX_BYTES).await
}

/// Makes the package of 7.4 in `state/moves/<move_id>/` (made with mode
/// 0700; a file there from an earlier run is made again) and answers its
/// manifest: the head of `manifest_head`, `move_id`, `checkpoint_n`, its
/// `checkpoint_commit`, `head_commit` (the commit of the branch now),
/// `checkpoint_max` (the highest checkpoint number in `rows.json`), and
/// `files` with each file's `bytes` and `sha256` (64 lower-case hex) in the
/// order of `PACKAGE_FILES`, `bytes` their sum.
///
/// - `repo.bundle`: `git bundle create <file> --stdin` in the main folder,
///   with the environment of the project, fed revisions only:
///   `refs/heads/<branch>`; every ref that `git for-each-ref
///   --format=%(refname) refs/bastion/cp/<workspace_id>/` lists; with no
///   origin or with `full_bundle`, `refs/heads/<base branch>` when it
///   exists; else one line `^<object>` for each object name of `git
///   for-each-ref --format=%(objectname) refs/remotes/origin/`. When git
///   refuses an empty bundle, it is made again with no `^` line.
/// - `worktree.pack` (`PackKind::Worktree`): each file of the copy list in
///   the worktree, `.context/` whole, and the entries of the kinds
///   `TOO_LARGE` and `CHANGED_BYTES` of the whole lost list (`lost_of`,
///   never a page).
/// - `chats.pack` (`PackKind::Chats`): `move_chats_out::chats_out`.
/// - `shared.pack` (`PackKind::Shared`), only with `include_shared`: each
///   entry as `<entry>/…`, from `<main folder>/<entry>`.
/// - `rows.json`: `MoveRows` of the workspace, its chats and its
///   checkpoints, `serde_json`; above `MOVE_ROWS_MAX_BYTES` it is
///   `LIMIT_EXCEEDED`.
/// - `lost.json`: a JSON array of `LostRecord`, one for each entry of the
///   whole lost list. Not in `files`.
///
/// The sum of the files above `max_bytes`: `LIMIT_EXCEEDED` `TOO_LARGE` and
/// the limit. A git or disk error: `TOOL_FAILED` `NOT_MADE`, the cause in
/// the log. Nothing is removed on an error: the caller goes back to `READY`
/// (card E806a). The packs are written on blocking threads.
pub async fn make_package_within(engine: &Engine, request: &PackageRequest, max_bytes: u64) -> Result<pb::MoveManifest, EngineError> {
    package(engine, request, max_bytes, MOVE_ROWS_MAX_BYTES)
        .await
        .map_err(|error| match error.code {
            // What git or the disk said can hold a path of the host.
            ErrorCode::ToolFailed | ErrorCode::Internal => {
                tracing::error!(%error, move_id = %request.move_id, "the package of a move could not be made");
                EngineError::new(ErrorCode::ToolFailed, NOT_MADE)
            }
            _ => error,
        })
}

/// The SHA-256 of a file, 64 lower-case hex characters, read in chunks.
/// Blocking. The target checks each file of a package with it (7.8 step 1).
pub fn file_sha256(path: &Path) -> Result<String, EngineError> {
    let disk = |error| EngineError::internal(&format!("the hash of {}", path.display()), error);
    let mut file = File::open(path).map_err(disk)?;
    let mut hasher = Sha256::new();
    let mut chunk = vec![0u8; HASH_CHUNK_BYTES];
    loop {
        match file.read(&mut chunk) {
            Ok(0) => break,
            Ok(read) => hasher.update(&chunk[..read]),
            Err(error) if error.kind() == ErrorKind::Interrupted => continue,
            Err(error) => return Err(disk(error)),
        }
    }
    Ok(hasher.finalize().iter().map(|byte| format!("{byte:02x}")).collect())
}

/// What `file_sha256` reads at a time: a package can be gigabytes.
const HASH_CHUNK_BYTES: usize = 1024 * 1024;

/// The head of the manifest, from rows read already.
async fn head_of(
    engine: &Engine,
    workspace: &pb::Workspace,
    project: &ProjectRow,
    chats: &[ChatRow],
) -> Result<pb::MoveManifest, EngineError> {
    // As a client sees it: a path of this host is no origin.
    let origin_url = engine.pb_project(project).await.origin_url;
    let organization_name = engine
        .store(|s| s.organization(&project.organization_id))?
        .map(|organization| organization.name)
        .unwrap_or_default();
    let needs: BTreeSet<(&str, &str)> = chats.iter().map(|chat| (chat.agent.as_str(), chat.account.as_str())).collect();
    let mut chat_ids: Vec<String> = chats.iter().map(|chat| chat.chat_id.clone()).collect();
    chat_ids.sort();
    Ok(pb::MoveManifest {
        version: MANIFEST_VERSION,
        source_host_id: engine.registry().host_id(),
        workspace_id: workspace.workspace_id.clone(),
        name: workspace.name.clone(),
        branch: workspace.branch.clone(),
        start_ref: workspace.start_ref.clone(),
        project_name: project.name.clone(),
        origin_url,
        base_branch: project.settings.base_branch.clone(),
        organization_id: project.organization_id.clone(),
        organization_name,
        needs: needs
            .into_iter()
            .map(|(agent, account)| pb::MoveNeed {
                agent_id: agent.to_string(),
                account: account.to_string(),
            })
            .collect(),
        chat_ids,
        ..Default::default()
    })
}

/// `make_package_within`, with the limit of `rows.json` as a seam for the
/// tests. Its errors are not hidden yet.
async fn package(engine: &Engine, request: &PackageRequest, max_bytes: u64, rows_max: u64) -> Result<pb::MoveManifest, EngineError> {
    // The folder is built from the ID: nothing else may name it.
    if !is_valid_id(&request.move_id) {
        return Err(EngineError::invalid("the ID of the move is not valid"));
    }
    let workspace = engine.workspace(&request.workspace_id)?;
    let worktree = engine.worktree_folder(&workspace.workspace_id)?;
    let project = engine.project(&workspace.project_id)?;
    let chats = engine.store(|s| s.chats_of(&workspace.workspace_id))?;
    let mut manifest = head_of(engine, &workspace, &project, &chats).await?;
    let (tools, env) = (engine.tools()?, engine.project_env(&project)?);
    let main = PathBuf::from(&project.main_path);
    let checkpoint = engine
        .store(|s| s.checkpoint(&workspace.workspace_id, request.checkpoint_n))?
        .ok_or_else(|| EngineError::internal("the package of a move", format!("no checkpoint {}", request.checkpoint_n)))?;
    let head_commit = commit_of(tools, &main, &format!("refs/heads/{}", workspace.branch), &env)
        .await?
        .ok_or_else(|| EngineError::internal("the package of a move", format!("no branch {}", workspace.branch)))?;

    let folder = engine.paths().move_folder(&request.move_id);
    let made = folder.clone();
    blocking(move || make_folder(&made)).await?;
    let mut measured = Measured {
        folder: folder.clone(),
        max_bytes,
        files: Vec::new(),
        bytes: 0,
    };

    let thin = !manifest.origin_url.is_empty() && !request.full_bundle;
    bundle(
        tools,
        &main,
        &env,
        &workspace,
        &project.settings.base_branch,
        thin,
        &folder.join(REPO_BUNDLE),
    )
    .await?;
    measured.add(REPO_BUNDLE).await?;

    worktree_pack(engine, &workspace, &project, &worktree, &folder).await?;
    measured.add(WORKTREE_PACK).await?;

    let (paths, home, to) = (engine.paths().clone(), engine.inner.options.home.clone(), folder.join(CHATS_PACK));
    let (journals, from) = (chats.clone(), worktree.clone());
    blocking(move || pack(PackKind::Chats, &chats_out(&paths, &home, &from, &journals)?.entries, &to)).await?;
    measured.add(CHATS_PACK).await?;

    let to = folder.join(SHARED_PACK);
    if request.include_shared.is_empty() {
        // One of an earlier run that had it is not of this package.
        blocking(move || remove_old(&to)).await?;
    } else {
        let (checked, main) = (request.include_shared.clone(), main.clone());
        blocking(move || pack(PackKind::Shared, &shared_entries(&main, &checked)?, &to)).await?;
        measured.add(SHARED_PACK).await?;
    }

    let rows = rows_of(engine, &workspace, &chats)?;
    let checkpoint_max = rows.checkpoints.iter().map(|row| row.n).max().unwrap_or(0);
    let to = folder.join(ROWS_JSON);
    blocking(move || {
        let text = serde_json::to_vec(&rows).map_err(|error| EngineError::internal("rows.json", error))?;
        if text.len() as u64 > rows_max {
            return Err(EngineError::new(
                ErrorCode::LimitExceeded,
                format!("the rows of the workspace and its chats are larger than {rows_max} bytes"),
            ));
        }
        write_new(&to, &text)
    })
    .await?;
    measured.add(ROWS_JSON).await?;
    // The names of the files, on the disk before the manifest names them.
    blocking(move || {
        File::open(&folder)
            .and_then(|opened| opened.sync_all())
            .map_err(|error| EngineError::internal("sync the package folder", error))
    })
    .await?;

    manifest.move_id = request.move_id.clone();
    manifest.checkpoint_n = request.checkpoint_n;
    manifest.checkpoint_commit = checkpoint.commit_id;
    manifest.head_commit = head_commit;
    manifest.checkpoint_max = checkpoint_max;
    manifest.bytes = measured.bytes;
    manifest.files = measured.files;
    Ok(manifest)
}

/// The files of the package so far, their sum, and the limit.
struct Measured {
    folder: PathBuf,
    max_bytes: u64,
    files: Vec<pb::MoveFile>,
    bytes: u64,
}

impl Measured {
    /// One more file: its size first, so a package above the limit is not
    /// hashed nor made further, then its hash.
    async fn add(&mut self, name: &str) -> Result<(), EngineError> {
        let path = self.folder.join(name);
        let bytes = tokio::fs::metadata(&path)
            .await
            .map_err(|error| EngineError::internal(&format!("the size of {}", path.display()), error))?
            .len();
        self.bytes += bytes;
        if self.bytes > self.max_bytes {
            return Err(EngineError::new(
                ErrorCode::LimitExceeded,
                format!("{TOO_LARGE}{} GB", self.max_bytes >> 30),
            ));
        }
        let sha256 = blocking(move || {
            // git does not sync the bundle: the bytes that the hash names
            // must be on the disk.
            File::open(&path)
                .and_then(|opened| opened.sync_all())
                .map_err(|error| EngineError::internal(&format!("sync {}", path.display()), error))?;
            file_sha256(&path)
        })
        .await?;
        self.files.push(pb::MoveFile {
            name: name.to_string(),
            bytes,
            sha256,
        });
        Ok(())
    }
}

/// `repo.bundle` (7.4): revisions only on the standard input of `git bundle
/// create <file> --stdin` in the main folder. `thin`: the objects of
/// `refs/remotes/origin/` are left out; else the base branch is in it.
async fn bundle(
    tools: &Tools,
    main: &Path,
    env: &Env,
    workspace: &pb::Workspace,
    base_branch: &str,
    thin: bool,
    to: &Path,
) -> Result<(), EngineError> {
    let mut revisions = vec![format!("refs/heads/{}", workspace.branch)];
    // Every list goes through a pipe: a long one would pass the output
    // limit of `run`.
    let checkpoints = format!("refs/bastion/cp/{}/", workspace.workspace_id);
    let listed = git_fed(tools, main, env, &["for-each-ref", "--format=%(refname)", &checkpoints], b"").await?;
    revisions.extend(String::from_utf8_lossy(&listed).lines().map(str::to_string));
    let mut not = BTreeSet::new();
    if thin {
        let listed = git_fed(
            tools,
            main,
            env,
            &["for-each-ref", "--format=%(objectname)", "refs/remotes/origin/"],
            b"",
        )
        .await?;
        not.extend(String::from_utf8_lossy(&listed).lines().map(|object| format!("^{object}")));
    } else if !base_branch.is_empty() {
        let base = format!("refs/heads/{base_branch}");
        if commit_of(tools, main, &base, env).await?.is_some() {
            revisions.push(base);
        }
    }
    let file = to
        .to_str()
        .ok_or_else(|| EngineError::internal("the bundle", "its path is not UTF-8"))?;
    let old = to.to_path_buf();
    blocking(move || remove_old(&old)).await?;
    let input = |not: &BTreeSet<String>| {
        let mut text = String::new();
        for line in revisions.iter().chain(not) {
            text.push_str(line);
            text.push('\n');
        }
        text
    };
    let args = ["bundle", "create", file, "--stdin"];
    // The refusal below is read as English text.
    let mut env = env.to_vec();
    env.push(("LC_ALL".to_string(), "C".to_string()));
    let env = env.as_slice();
    match git_fed(tools, main, env, &args, input(&not).as_bytes()).await {
        // Every revision is an object of origin (CONTRACTS-6.md 13).
        Err(error) if !not.is_empty() && error.message.contains("empty bundle") => {
            tracing::info!(%error, "a thin bundle would be empty: it is made with no object of origin left out");
            git_fed(tools, main, env, &args, input(&BTreeSet::new()).as_bytes()).await?;
        }
        made => {
            made?;
        }
    }
    Ok(())
}

/// `worktree.pack`, and `lost.json` from the same whole lost list.
async fn worktree_pack(
    engine: &Engine,
    workspace: &pb::Workspace,
    project: &ProjectRow,
    worktree: &Path,
    folder: &Path,
) -> Result<(), EngineError> {
    let (tools, env) = (engine.tools()?, engine.project_env(project)?);
    let status = git_fed(tools, worktree, &env, &IGNORED_STATUS, b"").await?;
    let lost = engine.lost_of(workspace, project).await?.entries;
    let (settings, worktree, folder) = (project.settings.clone(), worktree.to_path_buf(), folder.to_path_buf());
    blocking(move || {
        let entries = worktree_entries(&worktree, &settings, &status, &lost)?;
        pack(PackKind::Worktree, &entries, &folder.join(WORKTREE_PACK))?;
        let records = lost_records(&worktree, &lost);
        let text = serde_json::to_vec(&records).map_err(|error| EngineError::internal("lost.json", error))?;
        write_new(&folder.join(LOST_JSON), &text)
    })
    .await
}

/// The ignored files of a worktree, as the lost list reads them: a file of
/// the copy list is one of them. `status` gives them to `worktree_entries`.
pub(crate) const IGNORED_STATUS: [&str; 7] = [
    "--no-optional-locks",
    "status",
    "--porcelain=v2",
    "-z",
    "--ignored=matching",
    "--untracked-files=normal",
    "--no-renames",
];

/// The entries of `worktree.pack` (7.4): each file of the copy list that
/// git ignores (one that it does not is in the checkpoint), `.context/`,
/// and the lost entries of the kinds `TOO_LARGE` and `CHANGED_BYTES`.
/// `move_out_prepare` measures the package with it too, so a name that
/// cannot travel is refused before anything is stopped.
pub(crate) fn worktree_entries(
    worktree: &Path,
    settings: &pb::ProjectSettings,
    status: &[u8],
    lost: &[Lost],
) -> Result<Vec<PackEntry>, EngineError> {
    let mut entries = BTreeMap::new();
    for record in status.split(|byte| *byte == 0) {
        let Some(raw) = record.strip_prefix(b"! ") else { continue };
        // A name that is not UTF-8 matches no pattern; a folder is not a file.
        let Ok(path) = std::str::from_utf8(raw) else { continue };
        if path.ends_with('/') || rebuilt(path, settings) || !settings.copy_list.iter().any(|pattern| matches(pattern, path)) {
            continue;
        }
        let from = worktree.join(path);
        if kind_of(&from)?.is_some_and(|kind| kind.is_file()) {
            entries.insert(path.to_string(), from);
        }
    }
    let context = worktree.join(".context");
    if kind_of(&context)?.is_some() {
        entries.insert(".context".to_string(), context);
    }
    for entry in lost
        .iter()
        .filter(|entry| matches!(entry.why, LostWhy::TooLarge | LostWhy::ChangedBytes))
    {
        // The writer refuses such a name (7.5); a path of a pack is text.
        let Ok(path) = std::str::from_utf8(&entry.raw) else {
            let mut shown = String::new();
            for character in entry.path.chars() {
                if character.is_control() {
                    shown.extend(character.escape_default());
                } else {
                    shown.push(character);
                }
            }
            return Err(PackError::CannotTravel(shown).into());
        };
        entries.insert(path.trim_end_matches('/').to_string(), worktree.join(entry.relative()));
    }
    Ok(outermost(entries))
}

/// The entries of `shared.pack` (7.4): each checked entry as `<entry>/…`,
/// from `<main>/<entry>`. One that is missing is left out with a log line:
/// there is nothing to carry. One that is not a folder reached through
/// folders only (a link at its top or above it) stops the package: what it
/// holds is outside the main folder, and the reader would refuse a link
/// that leaves the pack (7.5).
fn shared_entries(main: &Path, checked: &[String]) -> Result<Vec<PackEntry>, EngineError> {
    let mut entries = BTreeMap::new();
    'checked: for entry in checked {
        let mut place = main.to_path_buf();
        for part in entry.split('/') {
            place.push(part);
            match kind_of(&place)? {
                Some(kind) if kind.is_dir() => {}
                Some(_) => return Err(PackError::CannotTravel(entry.clone()).into()),
                None => {
                    tracing::info!(%entry, "a checked shared folder is not in the main folder: nothing of it travels");
                    continue 'checked;
                }
            }
        }
        entries.insert(entry.clone(), place);
    }
    Ok(outermost(entries))
}

/// What the shared folders `checked` of the main folder `main` add to a
/// package: the bytes of `shared.pack` as `pack_bytes` counts them, so a
/// name in them that cannot travel refuses at the prepare. An entry that
/// `shared_entries` refuses (a link on the way to it) counts nothing here:
/// step 4 refuses it, with its package folder made then.
pub(crate) fn shared_bytes(main: &Path, checked: &[String]) -> Result<u64, EngineError> {
    // No folder checked: step 4 makes no `shared.pack`.
    if checked.is_empty() {
        return Ok(0);
    }
    let folders: Vec<String> = checked
        .iter()
        .filter(|entry| shared_entries(main, std::slice::from_ref(*entry)).is_ok())
        .cloned()
        .collect();
    Ok(crate::move_pack::pack_bytes(PackKind::Shared, &shared_entries(main, &folders)?)?.bytes)
}

/// True when a part of the path is a folder that a build makes again: never
/// in a package (7.4).
pub(crate) fn rebuilt(path: &str, settings: &pb::ProjectSettings) -> bool {
    path.split('/')
        .any(|part| REBUILD_FOLDERS.contains(&part) || settings.rebuildable.iter().any(|name| name == part))
}

/// The kind of what is at `path`, no link followed. `None`: nothing there.
fn kind_of(path: &Path) -> Result<Option<std::fs::FileType>, EngineError> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) => Ok(Some(meta.file_type())),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(error) => Err(EngineError::internal(&format!("look at {}", path.display()), error)),
    }
}

/// The entries in the order of their paths, each one that is at or below
/// an entry before it left out: the writer takes a path once (7.5).
fn outermost(entries: BTreeMap<String, PathBuf>) -> Vec<PackEntry> {
    let mut kept: BTreeSet<String> = BTreeSet::new();
    let mut out = Vec::new();
    for (path, from) in entries {
        // A path sorts after each of its parents.
        if path.match_indices('/').any(|(at, _)| kept.contains(&path[..at])) {
            continue;
        }
        kept.insert(path.clone());
        out.push(PackEntry { path, from });
    }
    out
}

/// `lost.json`: each entry with the modification time of the entry itself.
fn lost_records(worktree: &Path, lost: &[Lost]) -> Vec<LostRecord> {
    lost.iter()
        .map(|entry| {
            let place = worktree.join(entry.relative());
            let modified = std::fs::symlink_metadata(&place).and_then(|meta| meta.modified()).map(|time| {
                time.duration_since(UNIX_EPOCH)
                    .map_or(0, |since| u64::try_from(since.as_millis()).unwrap_or(u64::MAX))
            });
            let modified_ms = modified.unwrap_or_else(|error| {
                tracing::info!(%error, path = %entry.path, "the time of a lost entry could not be read: 0 in lost.json");
                0
            });
            LostRecord {
                path: entry.path.clone(),
                kind: entry.why as i32,
                bytes: entry.bytes,
                modified_ms,
            }
        })
        .collect()
}

/// `rows.json` of the workspace (7.4).
fn rows_of(engine: &Engine, workspace: &pb::Workspace, chats: &[ChatRow]) -> Result<MoveRows, EngineError> {
    let id = &workspace.workspace_id;
    let mut chat_rows = Vec::with_capacity(chats.len());
    for chat in chats {
        let (capabilities, parent_chat_id) =
            engine.store(|s| Ok((s.chat_capabilities(&chat.chat_id)?, s.parent_chat_id(&chat.chat_id)?)))?;
        chat_rows.push(MoveChatRow {
            chat_id: chat.chat_id.clone(),
            workspace_id: chat.workspace_id.clone(),
            agent: chat.agent.clone(),
            account: chat.account.clone(),
            title: chat.title.clone(),
            model: chat.model.clone(),
            effort: chat.effort.clone(),
            native_session_id: chat.native_session_id.clone(),
            last_seq: chat.last_seq,
            cuts: chat.cuts,
            created_ms: chat.created_ms,
            active_ms: chat.active_ms,
            capabilities,
            parent_chat_id,
        });
    }
    let mut checkpoints = engine.store(|s| s.checkpoints_of(id, usize::MAX))?;
    checkpoints.sort_by_key(|row| row.n);
    Ok(MoveRows {
        version: 1,
        workspace: MoveWorkspaceRow {
            name: workspace.name.clone(),
            branch: workspace.branch.clone(),
            start_ref: workspace.start_ref.clone(),
            created_ms: workspace.created_ms,
            checkpoint_seq: engine.store(|s| s.checkpoint_seq(id))?,
        },
        chats: chat_rows,
        checkpoints: checkpoints
            .into_iter()
            .map(|row| MoveCheckpointRow {
                workspace_id: row.workspace_id,
                n: row.n,
                commit_id: row.commit_id,
                head_id: row.head_id,
                branch: row.branch,
                kind: row.kind as i32,
                turn_id: row.turn_id,
                created_ms: row.created_ms,
                skipped: row
                    .skipped
                    .into_iter()
                    .map(|file| MoveSkipped {
                        path: file.path,
                        bytes: file.bytes,
                    })
                    .collect(),
            })
            .collect(),
    })
}

/// `state/moves/<move_id>/`, mode 0700, also when it is there already.
fn make_folder(folder: &Path) -> Result<(), EngineError> {
    let disk = |error| EngineError::internal(&format!("the folder {}", folder.display()), error);
    DirBuilder::new().recursive(true).mode(0o700).create(folder).map_err(disk)?;
    std::fs::set_permissions(folder, Permissions::from_mode(0o700)).map_err(disk)
}

/// A file of an earlier run goes first: every file of a package is made new.
fn remove_old(path: &Path) -> Result<(), EngineError> {
    match std::fs::remove_file(path) {
        Err(error) if error.kind() != ErrorKind::NotFound => Err(EngineError::internal(&format!("remove {}", path.display()), error)),
        _ => Ok(()),
    }
}

fn pack(kind: PackKind, entries: &[PackEntry], to: &Path) -> Result<(), EngineError> {
    remove_old(to)?;
    write_pack(kind, entries, to)?;
    Ok(())
}

/// A new file with `bytes`, mode 0600 (`rows.json` holds the titles of the
/// chats), synced to the disk.
fn write_new(path: &Path, bytes: &[u8]) -> Result<(), EngineError> {
    remove_old(path)?;
    crate::helpers::write_new(path, 0o600, |file| file.write_all(bytes))
        .map_err(|error| EngineError::internal(&format!("write {}", path.display()), error))
}

// The tests below need a whole engine and a workspace full of work, as the
// acceptance tests do: they load their helpers too, as a private module
// (as `chats.rs` and the crash tests of E45).
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod world;

#[cfg(test)]
mod tests {
    use std::collections::BTreeSet;
    use std::path::{Path, PathBuf};
    use std::process::Command;

    use bastion_protocol::ids::new_id;
    use bastion_protocol::pb::CheckpointKind;
    use bastion_store::CheckpointRow;

    use super::world::archive_world::{self, Work};
    use super::world::engine_world::EngineWorld;
    use super::world::{git, git_env, write};
    use super::*;
    use crate::move_pack::read_pack;

    /// A workspace full of work (`archive_world::work`), `more` run on its
    /// worktree, then the checkpoint of step 3 with its row. The answer is
    /// the number of the checkpoint too.
    async fn source(more: impl FnOnce(&Path)) -> (EngineWorld, Work, u32) {
        let w = EngineWorld::new("exit 0").await;
        let work = archive_world::work(&w).await;
        more(&work.folder);
        let tools = super::world::tools(&w.top, "exit 0");
        let id = work.id().to_string();
        let known = w.store.lock().expect("lock").checkpoint_seq(&id).expect("read");
        let taken = crate::checkpoint::take(&tools, &work.folder, &git_env(), &id, CheckpointKind::BeforeMove, "", known)
            .await
            .expect("the checkpoint of step 3");
        w.store
            .lock()
            .expect("lock")
            .insert_checkpoint(&CheckpointRow {
                workspace_id: id,
                n: taken.n,
                commit_id: taken.commit_id,
                head_id: taken.head_id,
                branch: taken.branch,
                kind: CheckpointKind::BeforeMove,
                turn_id: String::new(),
                created_ms: 7_000,
                skipped: taken.skipped,
            })
            .expect("the row of the checkpoint");
        (w, work, taken.n)
    }

    fn request(work: &Work, n: u32, include_shared: &[&str], full_bundle: bool) -> PackageRequest {
        PackageRequest {
            move_id: new_id(),
            workspace_id: work.id().to_string(),
            include_shared: include_shared.iter().map(|entry| entry.to_string()).collect(),
            full_bundle,
            checkpoint_n: n,
        }
    }

    fn folder_of(w: &EngineWorld, move_id: &str) -> PathBuf {
        w.top.join("root/state/moves").join(move_id)
    }

    /// Every path that the reader of 7.5 makes of a pack.
    fn unpacked(kind: PackKind, pack: &Path) -> BTreeSet<String> {
        fn walk(top: &Path, dir: &Path, into: &mut BTreeSet<String>) {
            for entry in std::fs::read_dir(dir).expect("read a folder") {
                let path = entry.expect("an entry").path();
                let relative = path.strip_prefix(top).expect("below the top").to_string_lossy().into_owned();
                if std::fs::symlink_metadata(&path).expect("look").is_dir() {
                    walk(top, &path, into);
                }
                into.insert(relative);
            }
        }
        let into = pack.with_extension("unpacked");
        read_pack(kind, pack, &into, &[]).expect("the reader takes the pack");
        let mut paths = BTreeSet::new();
        walk(&into, &into, &mut paths);
        paths
    }

    /// A GitHub origin for the project of `work`, as `Project.origin_url`.
    fn github_origin(w: &EngineWorld, work: &Work) {
        let store = w.store.lock().expect("lock");
        let mut row = store.project(&work.project.project_id).expect("read").expect("the project");
        row.origin_url = "https://github.com/test-owner/alpha".into();
        store.update_project(&row).expect("a GitHub origin");
    }

    /// `git bundle verify` in `repo`: whether it passes.
    fn verifies(repo: &Path, bundle: &Path) -> bool {
        Command::new("git")
            .args(["bundle", "verify", bundle.to_str().expect("utf-8")])
            .current_dir(repo)
            .envs(git_env())
            .output()
            .expect("git runs")
            .status
            .success()
    }

    /// 7.4 `rows.json` at `MOVE_ROWS_MAX_BYTES`, through a small limit: at
    /// exactly its size it is made, one byte less is `LIMIT_EXCEEDED`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806b_rows_at_limit() {
        let (w, work, n) = source(|_| {}).await;
        let request = request(&work, n, &[], false);
        package(&w.engine, &request, MOVE_PACKAGE_MAX_BYTES, MOVE_ROWS_MAX_BYTES)
            .await
            .expect("a package far below the limits");
        let size = std::fs::metadata(folder_of(&w, &request.move_id).join(ROWS_JSON))
            .expect("rows.json")
            .len();
        package(&w.engine, &request, MOVE_PACKAGE_MAX_BYTES, size)
            .await
            .expect("rows.json at the limit");
        match package(&w.engine, &request, MOVE_PACKAGE_MAX_BYTES, size - 1).await {
            Err(error) => assert_eq!(error.code, ErrorCode::LimitExceeded, "{error:?}"),
            Ok(manifest) => panic!("rows.json one byte over the limit: {manifest:?}"),
        }
    }

    /// 7.4 `repo.bundle` with a GitHub origin, for a branch with a commit
    /// that origin does not have: the bundle holds the branch and that
    /// commit, and a clone of origin takes the head from it.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806b_bundle_holds_own_commit() {
        let (w, work, n) = source(|folder| {
            write(&folder.join("own.txt"), "a commit of the branch only\n");
            git(folder, &["add", "own.txt"]);
            git(folder, &["commit", "-q", "-m", "own"]);
        })
        .await;
        github_origin(&w, &work);
        let request = request(&work, n, &[], false);
        let manifest = make_package(&w.engine, &request).await.expect("the package");
        let branch = format!("refs/heads/{}", work.workspace.branch);
        assert_eq!(manifest.head_commit, git(&work.main, &["rev-parse", &branch]).trim());
        assert_ne!(
            manifest.head_commit,
            git(&work.main, &["rev-parse", "refs/remotes/origin/main"]).trim(),
            "the branch has a commit of its own"
        );
        let bundle = folder_of(&w, &request.move_id).join(REPO_BUNDLE);
        let listed = git(&work.main, &["bundle", "list-heads", bundle.to_str().expect("utf-8")]);
        assert!(listed.lines().any(|line| line.ends_with(&format!(" {branch}"))), "{listed}");
        assert!(!listed.contains("refs/heads/main"), "a thin bundle: {listed}");

        let clone = w.top.join("origin-clone");
        git(
            &w.top,
            &[
                "clone",
                "-q",
                w.origin("alpha").to_str().expect("utf-8"),
                clone.to_str().expect("utf-8"),
            ],
        );
        assert!(verifies(&clone, &bundle), "a clone of origin has what the bundle needs");
        git(
            &clone,
            &[
                "fetch",
                "-q",
                bundle.to_str().expect("utf-8"),
                &format!("{branch}:refs/heads/moved"),
            ],
        );
        assert_eq!(git(&clone, &["rev-parse", "refs/heads/moved"]).trim(), manifest.head_commit);
    }

    /// CONTRACTS-6.md 13: a thin bundle whose every revision is an object of
    /// origin (here a workspace ID with no checkpoint ref, and a branch with
    /// no commit of its own) is refused by git as empty, and made again with
    /// no `^` line: it holds the branch and needs nothing.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806b_empty_thin_bundle_made_again() {
        let (w, work, _) = source(|_| {}).await;
        let row = w.row(&work.project.project_id);
        let (tools, env) = (w.engine.tools().expect("tools"), w.engine.project_env(&row).expect("env"));
        let alone = pb::Workspace {
            workspace_id: new_id(),
            ..work.workspace.clone()
        };
        let to = w.top.join("alone.bundle");
        bundle(tools, &work.main, &env, &alone, "main", true, &to)
            .await
            .expect("the bundle, made again");
        let branch = format!("refs/heads/{}", work.workspace.branch);
        let listed = git(&work.main, &["bundle", "list-heads", to.to_str().expect("utf-8")]);
        assert!(listed.lines().any(|line| line.ends_with(&format!(" {branch}"))), "{listed}");
        let empty = w.top.join("empty-repo");
        std::fs::create_dir_all(&empty).expect("folder");
        git(&empty, &["init", "-q", "-b", "main"]);
        assert!(verifies(&empty, &to), "no object of origin left out");
    }

    /// The same request made a second time in the same folder: the same
    /// files with the same bytes, and the same manifest.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806b_made_again_same_bytes() {
        let (w, work, n) = source(|_| {}).await;
        let request = request(&work, n, &["data"], false);
        let folder = folder_of(&w, &request.move_id);
        let read_all = || -> Vec<(String, Vec<u8>)> {
            let mut files: Vec<(String, Vec<u8>)> = std::fs::read_dir(&folder)
                .expect("the folder")
                .map(|entry| {
                    let entry = entry.expect("an entry");
                    let bytes = std::fs::read(entry.path()).expect("a file of the package");
                    (entry.file_name().to_string_lossy().into_owned(), bytes)
                })
                .collect();
            files.sort();
            files
        };
        let first = make_package(&w.engine, &request).await.expect("the package");
        let before = read_all();
        let again = make_package(&w.engine, &request).await.expect("the package again");
        assert_eq!(again, first);
        let names: Vec<&str> = before.iter().map(|(name, _)| name.as_str()).collect();
        assert_eq!(names, [CHATS_PACK, LOST_JSON, REPO_BUNDLE, ROWS_JSON, SHARED_PACK, WORKTREE_PACK]);
        assert!(read_all() == before, "the same bytes");
    }

    /// 7.4 `worktree.pack`: an entry that the copy list names but that is
    /// not a file in the worktree (a folder, a link) is left out; the file
    /// `.env` travels.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806b_copy_list_folder_left_out() {
        let (w, work, n) = source(|folder| {
            // A folder that the copy list and an ignore rule name: git lists
            // it as one record, and the lost list keeps it as IGNORED.
            write(&folder.join(".envs/notes.txt"), "in a folder that the copy list names\n");
            std::os::unix::fs::symlink(".env", folder.join(".env.link")).expect("a link");
        })
        .await;
        let request = request(&work, n, &[], false);
        make_package(&w.engine, &request).await.expect("the package");
        let paths = unpacked(PackKind::Worktree, &folder_of(&w, &request.move_id).join(WORKTREE_PACK));
        assert!(paths.contains(".env"), "{paths:?}");
        assert!(
            paths.iter().all(|path| !path.starts_with(".envs") && path != ".env.link"),
            "{paths:?}"
        );
    }

    /// 7.5 and 7.4: a checked shared folder that is a link in the main
    /// folder, or that is reached through a link, cannot travel: the package
    /// stops with the text of the writer, before any byte is carried.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806b_shared_link_cannot_travel() {
        let (w, work, n) = source(|_| {}).await;
        std::fs::rename(work.main.join("data"), work.main.join("real-data")).expect("move the folder");
        std::os::unix::fs::symlink("real-data", work.main.join("data")).expect("a link at the top");
        std::os::unix::fs::symlink("real-data", work.main.join("above")).expect("a link above");
        for (entry, text) in [
            ("data", "data cannot travel: rename or remove it, then move again"),
            (
                "above/shared.txt",
                "above/shared.txt cannot travel: rename or remove it, then move again",
            ),
        ] {
            match make_package(&w.engine, &request(&work, n, &[entry], false)).await {
                Err(error) => assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, text)),
                Ok(manifest) => panic!("{entry} travelled: {manifest:?}"),
            }
        }
    }

    /// 7.4: a checked shared folder that is not in the main folder is left
    /// out: there is nothing to carry, and the package is made.
    #[tokio::test(flavor = "multi_thread")]
    async fn e806b_shared_missing_left_out() {
        let (w, work, n) = source(|_| {}).await;
        std::fs::remove_dir_all(work.main.join("data")).expect("remove the shared folder");
        let request = request(&work, n, &["data"], false);
        let manifest = make_package(&w.engine, &request).await.expect("the package");
        assert!(manifest.files.iter().any(|file| file.name == SHARED_PACK));
        let paths = unpacked(PackKind::Shared, &folder_of(&w, &request.move_id).join(SHARED_PACK));
        assert!(paths.is_empty(), "{paths:?}");
    }

    /// 7.5: the writer of a `Shared` pack applies the link rule of the
    /// reader: an absolute target, one that leaves the root, and one that
    /// pops a part that is not a folder of the pack cannot travel; a link
    /// that stays inside the pack is written, and the reader takes it.
    #[test]
    fn e806b_shared_link_rule_of_reader() {
        let shared = |target: &str| {
            let dir = tempfile::tempdir().expect("a temp folder");
            write(&dir.path().join("data/shared.txt"), "shared\n");
            std::os::unix::fs::symlink(target, dir.path().join("data/link")).expect("a link");
            let pack = dir.path().join(SHARED_PACK);
            let entries = [PackEntry {
                path: "data".to_string(),
                from: dir.path().join("data"),
            }];
            let written = write_pack(PackKind::Shared, &entries, &pack);
            let read = written.is_ok().then(|| unpacked(PackKind::Shared, &pack));
            (written, read)
        };
        for target in ["/etc/hosts", "../../outside", "nofolder/../shared.txt"] {
            let (written, _) = shared(target);
            assert!(
                matches!(&written, Err(PackError::CannotTravel(path)) if path == "data/link"),
                "{target}: {written:?}"
            );
        }
        for target in ["shared.txt", "../data/shared.txt"] {
            let (written, read) = shared(target);
            assert!(written.is_ok(), "{target}: {written:?}");
            assert!(read.is_some_and(|paths| paths.contains("data/link")), "{target}");
        }
    }

    #[test]
    fn e806b_sha256_of_empty_file() {
        let dir = tempfile::tempdir().expect("a temp folder");
        let empty = dir.path().join("empty");
        std::fs::write(&empty, b"").expect("an empty file");
        assert_eq!(
            file_sha256(&empty).expect("the hash"),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
    }
}
