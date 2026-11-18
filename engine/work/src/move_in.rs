//! Card E808a. The target of a move: `move_in_begin` (CONTRACTS-8.md 7.7),
//! with the checks of the names of a manifest, the lacks, the project and
//! its organization, and a stale move. `move_in_finish` checks the lacks
//! again with `lacks` (card E809a, 7.8 step 1).
//!
//! The names of a manifest come from another host: every ID, file name,
//! hash, branch, name, origin and need is checked before anything is stored
//! or looked up (CONTRACTS-8.md section 11).

use std::collections::{HashMap, HashSet};
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::{
    AGENT_ID_MAX, MOVE_DISK_SPARE_BYTES, MOVE_MANIFEST_MAX_BYTES, MOVE_PACKAGE_MAX_BYTES, NAME_SUFFIX_MAX, TOOL_TIMEOUT,
};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::{ErrorCode, MoveLackKind, MoveState, WorkspaceState};
use pitwall_store::{MoveRow, MoveRowState, MoveSide, ProjectRow, StoreError};
use prost::Message;

use crate::chats::accounts::{account_folder, codex_folder, config_folder, kind_accounts};
use crate::engine::{Engine, MOVE_IN, failed, now_ms};
use crate::move_package::{MANIFEST_VERSION, PACKAGE_FILES};
use crate::project_file::check_branch_name;
use crate::tools::run;

/// The start of the text of a refused name (7.7 step 2), followed by the
/// name of the field of the manifest.
pub const REFUSED_NAME: &str = "the manifest holds a value that this host refuses: ";
/// The text of a manifest that differs from the stored one for a known
/// `move_id` (7.7 step 1).
pub const OTHER_MANIFEST: &str = "this move is open here with another manifest";

/// The text of the lack `VERSION` (7.7).
const VERSION_TEXT: &str = "This package comes from another version of Pitwall. Update both hosts.";

/// A `move_id` that this host holds as the source of a move: never a row of
/// the side `in` beside it.
const OWN_MOVE: &str = "this move is a move of this host as its source";

/// A `project_id` of the call that names a plain folder (7.7: the owner
/// chooses a project of kind `GIT`).
const NOT_GIT: &str = "the chosen project is not a git project of this host";

/// `git worktree list` failed: what git printed can hold a path of the host,
/// so it goes to the log only.
const WORKTREES_FAILED: &str = "git could not list the worktrees of the project. The log of the engine has the cause.";

/// `origin_url` of a manifest, at most (7.7 step 2).
const ORIGIN_MAX_BYTES: usize = 2_048;

/// A project name and an account name (CONTRACTS-2.md 3.1, `check_name`), at
/// most, in characters.
const NAME_MAX_CHARS: usize = 64;

/// The step of `move_in_finish` that writes the workspace row (7.8 step 5):
/// from it on, a move cannot be cancelled here.
const ROW_STEP: u32 = 5;

/// The unit of the `DISK` text, as `move_out` counts it.
const GB: u64 = 1_000_000_000;

/// The kinds of the table of 7.7, in its order: the order of `lacks`.
const TABLE: [MoveLackKind; 10] = [
    MoveLackKind::Version,
    MoveLackKind::Workspace,
    MoveLackKind::Organization,
    MoveLackKind::Project,
    MoveLackKind::GithubLogin,
    MoveLackKind::Tools,
    MoveLackKind::Agent,
    MoveLackKind::Account,
    MoveLackKind::Branch,
    MoveLackKind::Disk,
];

/// Where the project of a move comes from on this host (7.7, "The project
/// and its organization"), in the order of the rule.
#[derive(Debug, Clone, PartialEq)]
pub enum ProjectSource {
    /// A project here: the project of the `MOVED` row of the workspace, the
    /// project that the owner chose, or the one whose normalized origin
    /// equals the manifest's. The workspace takes its organization.
    Existing(Box<ProjectRow>),
    /// A clone of the GitHub origin with the login of `organization_id`
    /// (`will_clone`).
    Clone,
    /// No origin: a project made from the bundle.
    FromBundle,
}

/// What the checks of 7.7 step 3 found.
#[derive(Debug, Clone, PartialEq)]
pub struct Lacks {
    /// Each failing check, one entry with its kind and the text of the table
    /// of 7.7, in the order of the table.
    pub lacks: Vec<pb::MoveLack>,
    pub project: Option<ProjectSource>,
    /// The organization that takes the workspace: that of an existing
    /// project, else `organization_id` of the call.
    pub organization_id: String,
    /// The workspace is here as `MOVED` (step 6 of 7.8 keeps its old copy).
    pub replaces_old_copy: bool,
    /// Free bytes on the volume of the root.
    pub free_bytes: u64,
}

/// Which call checks the lacks.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LackCall<'a> {
    /// `move_in_begin`: `DISK` asks for 3 × `manifest.bytes` +
    /// `MOVE_DISK_SPARE_BYTES`.
    Begin,
    /// Step 1 of `move_in_finish` for this `move_id`: `DISK` asks for 2 ×
    /// `manifest.bytes` + `MOVE_DISK_SPARE_BYTES`, and `WORKSPACE` and
    /// `BRANCH` leave out this move's own row and branch (7.8 step 1).
    Finish(&'a str),
}

/// The normalized origin of 7.7: trimmed; one trailing `/` and then one
/// trailing `.git` dropped; `git@<host>:<path>` and
/// `ssh://[<user>@]<host>[:<port>]/<path>` become `<host>/<path>`;
/// `https://`, `http://` and `git://` drop the scheme and any `<user>@`; the
/// host in lower case, and for `github.com` the path too. Two origins match
/// when their normalized texts are equal. An empty origin gives "".
pub fn normalized_origin(origin: &str) -> String {
    let text = origin.trim();
    let text = text.strip_suffix('/').unwrap_or(text);
    let text = text.strip_suffix(".git").unwrap_or(text);
    let (host, path) = if let Some(rest) = text.strip_prefix("ssh://") {
        let (authority, path) = rest.split_once('/').unwrap_or((rest, ""));
        let host = without_user(authority);
        (host.split_once(':').map_or(host, |(host, _port)| host), path)
    } else if let Some(rest) = ["https://", "http://", "git://"]
        .iter()
        .find_map(|scheme| text.strip_prefix(scheme))
    {
        let (authority, path) = rest.split_once('/').unwrap_or((rest, ""));
        (without_user(authority), path)
    } else if let Some((_user, host, path)) = scp_like(text) {
        (host, path)
    } else {
        return text.to_string();
    };
    let host = host.to_lowercase();
    let path = if host == "github.com" {
        path.to_lowercase()
    } else {
        path.to_string()
    };
    if path.is_empty() { host } else { format!("{host}/{path}") }
}

/// The host of an authority, `<host>[:<port>]`, without its `<user>@`.
fn without_user(authority: &str) -> &str {
    authority.rsplit_once('@').map_or(authority, |(_user, host)| host)
}

/// `<user>@<host>:<path>` (the form of `git@github.com:a/b`), with each part
/// not empty, no `/` before the `:` and no `://`.
fn scp_like(text: &str) -> Option<(&str, &str, &str)> {
    if text.contains("://") {
        return None;
    }
    let (before, path) = text.split_once(':')?;
    let (user, host) = before.split_once('@')?;
    let fine = !user.is_empty() && !host.is_empty() && !path.is_empty() && !before.contains('/');
    fine.then_some((user, host, path))
}

/// The names of 7.7 step 2. `head` is true for a call with `check_only`: then
/// `move_id`, `checkpoint_n`, `checkpoint_commit`, `head_commit`,
/// `checkpoint_max` and `files` must be empty or 0 and are not checked
/// further. `INVALID_ARGUMENT` `REFUSED_NAME` followed by the name of the
/// first field that fails, as the schema names it (for example `branch`,
/// `files`, `needs`, `organization_id`), unless all hold:
/// `move_id`, `workspace_id`, `source_host_id`, every entry of `chat_ids` and
/// a non-empty `organization_id` pass `is_valid_id`; each `files[].name` is
/// one of the five of 7.4, at most once each, and each `sha256` is 64
/// lower-case hex characters; `checkpoint_commit` and `head_commit` are 40
/// or 64 lower-case hex characters; `checkpoint_n` is 1 or more and at most
/// `checkpoint_max`; `branch` and `base_branch` pass the branch rule of
/// CONTRACTS-2.md 3.1 (`git check-ref-format --branch` is the caller's, with
/// the tools); `project_name` the project-name rule and `name` the
/// workspace-name rule there; `origin_url` is empty, or at most 2,048 bytes
/// with no space and no control character, not starting with `-`, and starts
/// with `https://`, `http://`, `ssh://`, `git://` or is
/// `<user>@<host>:<path>`; each `needs` entry has an `agent_id` of the rule
/// of CONTRACTS-5.md 3.1 and an `account` that is `a`, `provider:<p>` with
/// `<p>` of the provider rule there, or an account name of `check_name` of
/// `update_organization` that is not `.` or `..`.
pub fn check_manifest(manifest: &pb::MoveManifest, organization_id: &str, head: bool) -> Result<(), EngineError> {
    let m = manifest;
    let commit_or_empty = |commit: &str| if head { commit.is_empty() } else { is_commit(commit) };
    let checks: [(&str, bool); 15] = [
        ("move_id", if head { m.move_id.is_empty() } else { is_valid_id(&m.move_id) }),
        ("workspace_id", is_valid_id(&m.workspace_id)),
        ("source_host_id", is_valid_id(&m.source_host_id)),
        ("chat_ids", m.chat_ids.iter().all(|id| is_valid_id(id))),
        ("organization_id", organization_id.is_empty() || is_valid_id(organization_id)),
        ("files", if head { m.files.is_empty() } else { files_ok(&m.files) }),
        ("checkpoint_commit", commit_or_empty(&m.checkpoint_commit)),
        ("head_commit", commit_or_empty(&m.head_commit)),
        (
            "checkpoint_n",
            if head {
                m.checkpoint_n == 0
            } else {
                (1..=m.checkpoint_max).contains(&m.checkpoint_n)
            },
        ),
        ("checkpoint_max", !head || m.checkpoint_max == 0),
        // ASCII only: a volume of macOS takes an NFC and an NFD name as one
        // branch, and only case twins can be compared without a dependency.
        ("branch", m.branch.is_ascii() && check_branch_name(&m.branch).is_ok()),
        ("base_branch", m.base_branch.is_ascii() && check_branch_name(&m.base_branch).is_ok()),
        // With no origin it is the folder of the new project (7.8 step 3).
        (
            "project_name",
            name_ok(&m.project_name) && (!m.origin_url.is_empty() || folder_name_ok(&m.project_name)),
        ),
        ("name", workspace_name_ok(&m.name)),
        ("origin_url", origin_ok(&m.origin_url)),
    ];
    if let Some((field, _)) = checks.iter().find(|(_, fine)| !fine) {
        return Err(refused(field));
    }
    if !m.needs.iter().all(|need| agent_id_ok(&need.agent_id) && account_ok(&need.account)) {
        return Err(refused("needs"));
    }
    Ok(())
}

/// The error of 7.7 step 2 for one field: only its name, never its value.
fn refused(field: &str) -> EngineError {
    EngineError::invalid(format!("{REFUSED_NAME}{field}"))
}

fn is_lower_hex(text: &str) -> bool {
    text.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
}

/// A commit of SHA-1 or SHA-256: 40 or 64 lower-case hex characters.
fn is_commit(text: &str) -> bool {
    matches!(text.len(), 40 | 64) && is_lower_hex(text)
}

/// Each name one of the five of 7.4, at most once, each `sha256` 64
/// lower-case hex characters, and their sizes at most
/// `MOVE_PACKAGE_MAX_BYTES` together: what `move_write` takes is bounded
/// (section 11).
fn files_ok(files: &[pb::MoveFile]) -> bool {
    let mut seen = HashSet::new();
    let total = files.iter().try_fold(0u64, |sum, file| sum.checked_add(file.bytes));
    total.is_some_and(|total| total <= MOVE_PACKAGE_MAX_BYTES)
        && files.iter().all(|file| {
            PACKAGE_FILES.contains(&file.name.as_str())
                && seen.insert(file.name.as_str())
                && file.sha256.len() == 64
                && is_lower_hex(&file.sha256)
        })
}

/// The name rule of CONTRACTS-2.md 3.1 (`check_name`): 1 to 64 characters,
/// no `/`, no control character. `check_name` trims a name it stores; a
/// name of a manifest is used as it came (a folder, a text), so a space or a
/// control character at its ends is refused.
fn name_ok(name: &str) -> bool {
    name == name.trim()
        && (1..=NAME_MAX_CHARS).contains(&name.chars().count())
        && !name.contains('/')
        && !name.chars().any(|c| c.is_control() || is_format(c))
}

/// A Unicode format character that turns or hides text (bidi, zero-width):
/// a name with one could read as another in a text of the app (lead, check
/// of E808a). `origin_url` is printable ASCII, which leaves them out too.
fn is_format(c: char) -> bool {
    matches!(
        c,
        '\u{00AD}'
            | '\u{061C}'
            | '\u{180E}'
            | '\u{200B}'..='\u{200F}'
            | '\u{2028}'..='\u{202E}'
            | '\u{2060}'..='\u{2064}'
            | '\u{2066}'..='\u{2069}'
            | '\u{FEFF}'
            | '\u{FFF9}'..='\u{FFFB}'
            | '\u{E0000}'..='\u{E007F}'
    )
}

/// The project folder name rule of CONTRACTS-2.md 3.1:
/// `[A-Za-z0-9._-]{1,64}`, not `.` or `..`, not starting with `.` or `-`.
fn folder_name_ok(name: &str) -> bool {
    (1..=NAME_MAX_CHARS).contains(&name.len())
        && !name.starts_with(['.', '-'])
        && name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

/// The workspace-name rule of CONTRACTS-2.md 3.1: a city of the list, or a
/// city with `-2` up to `-<NAME_SUFFIX_MAX>`.
fn workspace_name_ok(name: &str) -> bool {
    let cities = crate::names::cities();
    if cities.contains(&name) {
        return true;
    }
    let Some((city, suffix)) = name.rsplit_once('-') else {
        return false;
    };
    cities.contains(&city)
        && !suffix.starts_with('0')
        && suffix.bytes().all(|byte| byte.is_ascii_digit())
        && suffix.parse::<u32>().is_ok_and(|n| (2..=NAME_SUFFIX_MAX).contains(&n))
}

/// `origin_url` of 7.7 step 2. Printable ASCII only: a space, a control
/// character, or a bidi or zero-width character that would make the text of
/// `PROJECT` read as another origin, is refused.
fn origin_ok(origin: &str) -> bool {
    if origin.is_empty() {
        return true;
    }
    let scheme = ["https://", "http://", "ssh://", "git://"]
        .iter()
        .any(|scheme| origin.starts_with(scheme));
    origin.len() <= ORIGIN_MAX_BYTES
        && origin.chars().all(|c| c.is_ascii_graphic())
        && !origin.starts_with('-')
        && (scheme || scp_like(origin).is_some())
}

/// The agent ID of CONTRACTS-5.md 3.1: 1 to `AGENT_ID_MAX` characters of
/// `a` to `z`, `0` to `9` and `-`, the first a letter.
fn agent_id_ok(id: &str) -> bool {
    (1..=AGENT_ID_MAX).contains(&id.chars().count())
        && id
            .chars()
            .enumerate()
            .all(|(at, c)| c.is_ascii_lowercase() || (at > 0 && (c.is_ascii_digit() || c == '-')))
}

/// The provider of CONTRACTS-5.md 17.1: 1 to `AGENT_ID_MAX` characters of
/// letters, digits, `_`, `-` and `.`.
fn provider_ok(provider: &str) -> bool {
    (1..=AGENT_ID_MAX).contains(&provider.chars().count())
        && provider.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.'))
}

/// An account of a need: `a`, `provider:<p>`, or a name of `check_name`
/// that is not `.` or `..` (it becomes a part of a path, 13.1).
fn account_ok(account: &str) -> bool {
    if account == "a" {
        return true;
    }
    if let Some(provider) = account.strip_prefix("provider:") {
        return provider_ok(provider);
    }
    name_ok(account) && ![".", ".."].contains(&account.trim())
}

/// "owner/name" of a GitHub origin (CONTRACTS-6.md 5.1) whose two parts pass
/// the repository rule of CONTRACTS-2.md 3.1, and its name: the folder that
/// a clone makes.
fn github_name(origin: &str) -> Option<String> {
    let repo = crate::pulls::github_repo(origin)?;
    let (owner, name) = repo.split_once('/')?;
    let part_ok = |part: &str| {
        (1..=100).contains(&part.chars().count())
            && part != "."
            && part != ".."
            && !part.starts_with('-')
            && part.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
    };
    (part_ok(owner) && part_ok(name)).then(|| name.to_string())
}

/// The bytes that `DISK` asks for when `free` bytes are not enough: `times`
/// × `bytes` + `MOVE_DISK_SPARE_BYTES`, at most `u64::MAX`. `None` when they
/// fit.
fn disk_short(free: u64, bytes: u64, times: u64) -> Option<u64> {
    let need = bytes.saturating_mul(times).saturating_add(MOVE_DISK_SPARE_BYTES);
    (free < need).then_some(need)
}

/// One entry of `lacks`.
fn lack(kind: MoveLackKind, text: String) -> pb::MoveLack {
    pb::MoveLack { kind: kind as i32, text }
}

/// The lack `WORKSPACE`.
fn workspace_lack(host: &str) -> pb::MoveLack {
    lack(MoveLackKind::Workspace, format!("This workspace is on {host} already."))
}

/// The lacks in the order of the table of 7.7; two of one kind keep their
/// order.
fn in_table_order(lacks: &mut [pb::MoveLack]) {
    lacks.sort_by_key(|lack| TABLE.iter().position(|kind| *kind == lack.kind()).unwrap_or(TABLE.len()));
}

/// True when two branch names are one branch here: a volume of macOS folds
/// case, so `refs/heads/Main` is the file of `refs/heads/main`.
fn same_branch(one: &str, other: &str) -> bool {
    one == other || one.to_lowercase() == other.to_lowercase()
}

/// True when `porcelain` (`git worktree list --porcelain`) has `branch`, or
/// a case twin of it, checked out in a worktree that is not one of `own`.
fn checked_out_elsewhere(porcelain: &str, branch: &str, own: &[PathBuf]) -> bool {
    let mut folder: Option<&str> = None;
    for line in porcelain.lines() {
        if let Some(path) = line.strip_prefix("worktree ") {
            folder = Some(path);
        } else if line
            .strip_prefix("branch refs/heads/")
            .is_some_and(|there| same_branch(there, branch))
            && !folder.is_some_and(|path| own.iter().any(|mine| mine == Path::new(path)))
        {
            return true;
        }
    }
    false
}

/// The name of this host for people, as `pitwalld` names it when it gets no
/// `--name`: the name of the computer without the `.local` of macOS.
fn host_name() -> String {
    let name = rustix::system::uname().nodename().to_string_lossy().into_owned();
    let name = name.strip_suffix(".local").unwrap_or(&name);
    if name.is_empty() {
        "Pitwall host".to_string()
    } else {
        name.to_string()
    }
}

/// The free bytes of the volume of `path`, for this user, off the runtime.
async fn free_bytes(path: &Path) -> Result<u64, EngineError> {
    let path = path.to_path_buf();
    tokio::task::spawn_blocking(move || rustix::fs::statvfs(&path))
        .await
        .map_err(|error| EngineError::internal("the free space of the root", error))?
        .map(|stat| stat.f_bavail.saturating_mul(stat.f_frsize))
        .map_err(|error| EngineError::internal("the free space of the root", error))
}

/// `folder` with its deepest part that exists resolved, and the rest joined
/// to it, as `add_open` resolves a main folder. `None` when no part resolves.
fn resolved(folder: &Path) -> Option<PathBuf> {
    let mut tail = Vec::new();
    let mut current = folder;
    loop {
        if let Ok(real) = std::fs::canonicalize(current) {
            return Some(tail.iter().rev().fold(real, |path, part| path.join(part)));
        }
        tail.push(current.file_name()?.to_os_string());
        current = current.parent()?;
    }
}

impl Engine {
    /// `move_in_begin` (7.7), in this order: 1. a known `move_id` (a row of
    /// the side `in`): another manifest is `INVALID_ARGUMENT`
    /// `OTHER_MANIFEST`, else the answer is its `state` (`OPEN` with
    /// `files[].received`, `FINISHING` with the `step` of its intent and the
    /// `error` of the workspace row, `FINISHED`, `CANCELLED`) and nothing
    /// more is checked; 2. `check_manifest` (and `git check-ref-format
    /// --branch` of both branches); 3. `lacks`; 4. an open `in` move of the
    /// same workspace with another `move_id` that has not begun step 5 of
    /// `move_in_finish` is cancelled first (7.9, `move_cancel_in`), one that
    /// has gives the lack `WORKSPACE`; 5. with no lack and no `check_only`:
    /// the row (side `in`, the manifest, `organization_id`, `project_id`),
    /// the folder `state/moves/<move_id>/` (mode 0700), and each file of the
    /// manifest with `received` 0. With `check_only`, or with a lack, nothing
    /// is stored and `move_id` is empty. `will_clone`, `replaces_old_copy`
    /// and `free_bytes` come from the lacks.
    pub(crate) async fn move_in_begin(&self, ask: pb::MoveInBegin) -> Result<pb::MoveInStatus, EngineError> {
        let manifest = ask.manifest.unwrap_or_default();
        // 1. Where a known move stands, before any check (W10). The ID is
        // only a value of a query here.
        if !manifest.move_id.is_empty()
            && let Some(row) = self.store(|s| s.move_row(&manifest.move_id))?
        {
            // A move of this host as its source is never checked, nor does
            // it cancel anything (step 4).
            return self.won(&row, &manifest).await;
        }
        // 2. The names.
        check_manifest(&manifest, &ask.organization_id, ask.check_only)?;
        self.check_ref_format(&manifest).await?;
        // 3. The lacks.
        let found = self
            .lacks(&manifest, &ask.organization_id, &ask.project_id, LackCall::Begin)
            .await?;
        let mut status = pb::MoveInStatus {
            will_clone: found.project == Some(ProjectSource::Clone),
            replaces_old_copy: found.replaces_old_copy,
            free_bytes: found.free_bytes,
            lacks: found.lacks,
            ..Default::default()
        };
        if ask.check_only || !status.lacks.is_empty() {
            return Ok(status);
        }
        // 4. A stale move of the workspace.
        if self.stale_move_holds(&manifest).await? {
            status.lacks.push(workspace_lack(&host_name()));
            return Ok(status);
        }
        // 5. The move opens.
        self.open_move(&manifest, &ask.organization_id, &ask.project_id, status).await
    }

    /// The lacks of 7.7 step 3, all of them, each with its kind and its
    /// fixed text (the table of 7.7, with `<host>` the name of this host),
    /// and the project and organization of the rule of 7.7. Nothing changes.
    /// `call` says which call asks (begin, or step 1 of a finish).
    // Called by `move_in_finish` (card E809a, step 1) too.
    pub(crate) async fn lacks(
        &self,
        manifest: &pb::MoveManifest,
        organization_id: &str,
        project_id: &str,
        call: LackCall<'_>,
    ) -> Result<Lacks, EngineError> {
        let host = host_name();
        let mut lacks = Vec::new();

        if manifest.version != MANIFEST_VERSION || manifest.encoded_len() > MOVE_MANIFEST_MAX_BYTES {
            lacks.push(lack(MoveLackKind::Version, VERSION_TEXT.to_string()));
        }

        let here = self.store(|s| s.workspace(&manifest.workspace_id))?;
        let moved = here.as_ref().filter(|w| w.state == WorkspaceState::Moved as i32);
        let own_row = |w: &pb::Workspace| matches!(call, LackCall::Finish(move_id) if w.state == WorkspaceState::Moving as i32 && w.move_id == move_id);
        if here.as_ref().is_some_and(|w| moved.is_none() && !own_row(w)) {
            lacks.push(workspace_lack(&host));
        }

        let (project, project_lack) = self.project_source(manifest, project_id, moved, &host).await?;
        lacks.extend(project_lack);
        let organization_id = match &project {
            Some(ProjectSource::Existing(row)) => row.organization_id.clone(),
            _ => self.organization_or_first(organization_id)?,
        };
        let organization = self.store(|s| s.organization(&organization_id))?;
        let existing = matches!(project, Some(ProjectSource::Existing(_)));
        if !existing && organization.is_none() {
            lacks.push(lack(MoveLackKind::Organization, format!("Choose an organization of {host}.")));
        }
        if project == Some(ProjectSource::Clone)
            && let Some(organization) = &organization
            && !self.github_login_works(organization).await
        {
            lacks.push(lack(
                MoveLackKind::GithubLogin,
                format!(
                    "The organization {} has no GitHub login on {host}, so the project cannot be cloned.",
                    organization.name
                ),
            ));
        }
        if self.tools().is_err() {
            lacks.push(lack(MoveLackKind::Tools, format!("git and gh are needed on {host}.")));
        }
        lacks.extend(self.need_lacks(&manifest.needs, organization.as_ref(), &host).await?);
        if let Some(ProjectSource::Existing(row)) = &project {
            lacks.extend(self.branch_lack(row, manifest, &host).await?);
        }

        let free = free_bytes(self.paths().root()).await?;
        let times = match call {
            LackCall::Begin => 3,
            LackCall::Finish(_) => 2,
        };
        if let Some(need) = disk_short(free, manifest.bytes, times) {
            lacks.push(lack(
                MoveLackKind::Disk,
                format!("{host} needs {} GB free for this move.", need.div_ceil(GB)),
            ));
        }

        in_table_order(&mut lacks);
        Ok(Lacks {
            lacks,
            project,
            organization_id,
            replaces_old_copy: moved.is_some(),
            free_bytes: free,
        })
    }

    /// Step 1: the state of a move of the side `in` that this host knows.
    async fn known_move(&self, row: &MoveRow, manifest: &pb::MoveManifest) -> Result<pb::MoveInStatus, EngineError> {
        let stored =
            pb::MoveManifest::decode(row.manifest.as_slice()).map_err(|error| EngineError::internal("the manifest of a move", error))?;
        if &stored != manifest {
            return Err(EngineError::invalid(OTHER_MANIFEST));
        }
        let mut status = pb::MoveInStatus {
            move_id: row.move_id.clone(),
            ..Default::default()
        };
        match row.state {
            MoveRowState::Finished => status.set_state(MoveState::Finished),
            MoveRowState::Cancelled => status.set_state(MoveState::Cancelled),
            MoveRowState::Open => match self.finish_intent(&row.workspace_id)? {
                Some(step) => {
                    status.set_state(MoveState::Finishing);
                    status.step = step;
                    status.error = self
                        .store(|s| s.workspace(&row.workspace_id))?
                        .filter(|workspace| workspace.move_id == row.move_id)
                        .and_then(|workspace| workspace.error);
                }
                None => {
                    status.set_state(MoveState::Open);
                    status.files = self.received(&row.move_id, &stored.files).await?;
                }
            },
        }
        Ok(status)
    }

    /// The step of the open intent `move_in` of a workspace: `move_in_finish`
    /// began. `None` when it has none.
    fn finish_intent(&self, workspace_id: &str) -> Result<Option<u32>, EngineError> {
        Ok(self
            .store(|s| s.open_intents())?
            .into_iter()
            .find(|intent| intent.kind == MOVE_IN && intent.subject_id == workspace_id)
            .map(|intent| intent.step))
    }

    /// `received` of each file of a stored manifest: its length on the disk
    /// (7.6), 0 when it is not there.
    async fn received(&self, move_id: &str, files: &[pb::MoveFile]) -> Result<Vec<pb::MoveFileStatus>, EngineError> {
        let folder = self.paths().move_folder(move_id);
        let names: Vec<String> = files.iter().map(|file| file.name.clone()).collect();
        let looked = tokio::task::spawn_blocking(move || {
            names
                .into_iter()
                .map(|name| {
                    let received = match std::fs::symlink_metadata(folder.join(&name)) {
                        Ok(meta) if meta.is_file() => meta.len(),
                        Ok(_) => 0,
                        Err(error) if error.kind() == std::io::ErrorKind::NotFound => 0,
                        Err(error) => return Err(error),
                    };
                    Ok(pb::MoveFileStatus { name, received })
                })
                .collect::<std::io::Result<Vec<_>>>()
        })
        .await
        .map_err(|error| EngineError::internal("what arrived of a move", error))?;
        looked.map_err(|error| {
            tracing::error!(%error, %move_id, "a file of a move could not be looked at");
            EngineError::internal("what arrived of a move", error)
        })
    }

    /// The end of step 2: `git check-ref-format --branch` takes `branch` and
    /// `base_branch` as they are (`@{-1}` would name another branch). With no
    /// git the lack `TOOLS` stops the move, so nothing is asked here.
    async fn check_ref_format(&self, manifest: &pb::MoveManifest) -> Result<(), EngineError> {
        let Ok(tools) = self.tools() else {
            return Ok(());
        };
        for (field, branch) in [("branch", &manifest.branch), ("base_branch", &manifest.base_branch)] {
            let done = run(
                &tools.git,
                &["check-ref-format", "--branch", branch],
                self.paths().root(),
                &[],
                TOOL_TIMEOUT,
            )
            .await?;
            if !done.success() || done.stdout.strip_suffix('\n').unwrap_or(&done.stdout) != branch.as_str() {
                return Err(refused(field));
            }
        }
        Ok(())
    }

    /// The project of 7.7 and the lack `PROJECT`, in the order of the rule:
    /// the project of the `MOVED` row, the chosen project (of kind `GIT`, else
    /// `FAILED_PRECONDITION` `NOT_GIT`; `NOT_FOUND` when it is not here), a
    /// project with the same normalized origin, a clone of a GitHub origin,
    /// the bundle with no origin.
    async fn project_source(
        &self,
        manifest: &pb::MoveManifest,
        project_id: &str,
        moved: Option<&pb::Workspace>,
        host: &str,
    ) -> Result<(Option<ProjectSource>, Option<pb::MoveLack>), EngineError> {
        let existing = |row: ProjectRow| Ok((Some(ProjectSource::Existing(Box::new(row))), None));
        if let Some(old) = moved
            && let Some(row) = self.store(|s| s.project(&old.project_id))?
        {
            return existing(row);
        }
        if !project_id.is_empty() {
            // The text of `NOT_FOUND` names the ID: only a checked one.
            if !is_valid_id(project_id) {
                return Err(EngineError::not_found("the chosen project is not on this host"));
            }
            let row = self.project(project_id)?;
            if row.kind != pb::ProjectKind::Git {
                return Err(failed(ErrorCode::FailedPrecondition, NOT_GIT));
            }
            return existing(row);
        }
        if !manifest.origin_url.is_empty() {
            let wanted = normalized_origin(&manifest.origin_url);
            let same = self
                .store(|s| s.projects())?
                .into_iter()
                .find(|row| row.kind == pb::ProjectKind::Git && !row.origin_url.is_empty() && normalized_origin(&row.origin_url) == wanted);
            if let Some(row) = same {
                return existing(row);
            }
        }
        let (source, folder_name) = if manifest.origin_url.is_empty() {
            (ProjectSource::FromBundle, manifest.project_name.clone())
        } else {
            match github_name(&manifest.origin_url) {
                Some(name) => (ProjectSource::Clone, name),
                None => {
                    let text = format!("Clone {} on {host} first.", manifest.origin_url);
                    return Ok((None, Some(lack(MoveLackKind::Project, text))));
                }
            }
        };
        let project_lack = |text: String| Ok((Some(source.clone()), Some(lack(MoveLackKind::Project, text))));
        // 5.3b: the projects folder answers in time.
        let projects = match self.checked_projects_folder().await {
            Ok(folder) => folder,
            Err(error) if error.code == ErrorCode::FailedPrecondition => return project_lack(error.message),
            Err(error) => return Err(error),
        };
        // 5.4: iCloud does not sync it. Then the folder of the new project.
        let options = &self.inner.options;
        let (home, synced) = (options.home.clone(), (options.documents_synced, options.desktop_synced));
        let target = projects.join(&folder_name);
        let (icloud, taken) = tokio::task::spawn_blocking(move || {
            let folder = resolved(&projects).unwrap_or(projects);
            let home = std::fs::canonicalize(&home).unwrap_or(home);
            let icloud = crate::folders::icloud_refusal(&folder, &home, synced.0, synced.1);
            // A folder that cannot be looked at counts as there: a clone
            // into it would fail.
            let taken = std::fs::symlink_metadata(&target).map_or_else(|error| error.kind() != std::io::ErrorKind::NotFound, |_| true);
            (icloud, taken)
        })
        .await
        .map_err(|error| EngineError::internal("the projects folder", error))?;
        if let Some(reason) = icloud {
            return project_lack(reason);
        }
        if taken {
            return project_lack(format!(
                "A folder {folder_name} is in the projects folder of {host}: choose its project, or move it away."
            ));
        }
        Ok((Some(source), None))
    }

    /// The organization has a GitHub login here, and it is logged in.
    async fn github_login_works(&self, organization: &pb::Organization) -> bool {
        if organization.git_login_id.is_empty() {
            return false;
        }
        match self.logged_in_env(&organization.git_login_id).await {
            Ok(_) => true,
            Err(error) => {
                tracing::info!(%error, organization = %organization.organization_id, "the GitHub login of an organization cannot clone a moved project");
                false
            }
        }
    }

    /// The lacks `AGENT` (an agent of `needs` that is not in the registry
    /// here, or whose program is not found) and `ACCOUNT` (13.1): an account
    /// that is not `a` and not an account of `organization` for the kind of
    /// the agent, or whose config folder is not here (`a` included:
    /// `codex_folder` for Codex, `<home>/.claude` or `account_folder` for
    /// Claude); the kind `acp` takes `a` only, with no folder.
    /// `provider:<p>` needs the agent entry only.
    async fn need_lacks(
        &self,
        needs: &[pb::MoveNeed],
        organization: Option<&pb::Organization>,
        host: &str,
    ) -> Result<Vec<pb::MoveLack>, EngineError> {
        let mut agents: HashMap<&str, Option<pb::Agent>> = HashMap::new();
        let mut lacks = Vec::new();
        for need in needs {
            if agents.contains_key(need.agent_id.as_str()) {
                continue;
            }
            let entry = self.store(|s| s.agent(&need.agent_id))?;
            let found = match &entry {
                Some(agent) => match self.agent_program(agent).await? {
                    Some(program) => {
                        program.is_absolute()
                            && tokio::fs::metadata(&program)
                                .await
                                .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
                    }
                    None => false,
                },
                None => false,
            };
            if !found {
                let label = entry.as_ref().map_or(need.agent_id.as_str(), |agent| agent.name.as_str());
                lacks.push(lack(MoveLackKind::Agent, format!("{label} is not installed on {host}.")));
            }
            agents.insert(need.agent_id.as_str(), entry);
        }
        let home = &self.inner.options.home;
        let mut seen = HashSet::new();
        for need in needs {
            let account = need.account.as_str();
            if account.starts_with("provider:") || !seen.insert((need.agent_id.as_str(), account)) {
                continue;
            }
            let Some(Some(agent)) = agents.get(need.agent_id.as_str()) else {
                continue;
            };
            let kind = match agent.kind() {
                pb::AgentKind::Claude => Some("claude"),
                pb::AgentKind::Codex => Some("codex"),
                pb::AgentKind::Acp | pb::AgentKind::Unspecified => None,
            };
            let named = account == "a"
                || kind
                    .zip(organization)
                    .is_some_and(|(kind, organization)| kind_accounts(organization, kind).iter().any(|name| name == account));
            let folder = match kind {
                Some("codex") => codex_folder(home, account),
                Some("claude") if account == "a" => Some(config_folder(home, account)),
                Some(kind) => account_folder(home, kind, account),
                None => None,
            };
            let has_folder = match folder {
                Some(folder) => tokio::fs::metadata(&folder).await.is_ok_and(|meta| meta.is_dir()),
                None => false,
            };
            let fine = match kind {
                Some(_) => named && has_folder,
                None => account == "a",
            };
            if !fine {
                lacks.push(lack(
                    MoveLackKind::Account,
                    format!(
                        "The account {account} of {} has no folder on {host}: log in to it in a terminal of {host} first.",
                        agent.name
                    ),
                ));
            }
        }
        Ok(lacks)
    }

    /// The lack `BRANCH` for a project here: the branch is its base branch,
    /// or it is checked out in a worktree that is not the folder of this
    /// workspace (its old copy, or what this move makes). With no git the
    /// lack `TOOLS` stops the move.
    async fn branch_lack(
        &self,
        project: &ProjectRow,
        manifest: &pb::MoveManifest,
        host: &str,
    ) -> Result<Option<pb::MoveLack>, EngineError> {
        let branch = &manifest.branch;
        if same_branch(branch, &project.settings.base_branch) {
            return Ok(Some(lack(
                MoveLackKind::Branch,
                format!("The branch {branch} is the base branch of the project on {host}."),
            )));
        }
        let Ok(tools) = self.tools() else {
            return Ok(None);
        };
        let env = self.project_env(project)?;
        let listed = run(
            &tools.git,
            &["worktree", "list", "--porcelain"],
            Path::new(&project.main_path),
            &env,
            TOOL_TIMEOUT,
        )
        .await
        .and_then(|done| done.ok("git worktree list"))
        .map_err(|error| {
            tracing::error!(%error, project = %project.project_id, "the worktrees of a project could not be listed for a move");
            failed(ErrorCode::ToolFailed, WORKTREES_FAILED)
        })?;
        let own = self.paths().workspace(&manifest.workspace_id);
        let mut own = vec![own.clone(), tokio::fs::canonicalize(&own).await.unwrap_or(own)];
        own.dedup();
        Ok(checked_out_elsewhere(&listed.stdout, branch, &own).then(|| {
            lack(
                MoveLackKind::Branch,
                format!("The branch {branch} is checked out in another folder of {host}."),
            )
        }))
    }

    /// Step 4: an open `in` move of the workspace with another `move_id`.
    /// One whose `move_in_finish` began step 5 holds the workspace: true.
    /// Else it is cancelled (`move_cancel_in`), and the answer is false; a
    /// cancel that is refused (the finish reached step 5 meanwhile) holds it
    /// too.
    async fn stale_move_holds(&self, manifest: &pb::MoveManifest) -> Result<bool, EngineError> {
        let Some(stale) = self.store(|s| s.open_move_of(&manifest.workspace_id, MoveSide::In))? else {
            return Ok(false);
        };
        if stale.move_id == manifest.move_id {
            return Ok(false);
        }
        if self.finish_intent(&manifest.workspace_id)?.is_some_and(|step| step >= ROW_STEP) {
            return Ok(true);
        }
        tracing::warn!(stale = %stale.move_id, new = %manifest.move_id, workspace = %manifest.workspace_id, "an open move of this workspace is cancelled first: a new move replaces it");
        match self.move_cancel_in(&stale).await {
            Ok(()) => Ok(false),
            Err(error) if error.code == ErrorCode::FailedPrecondition => {
                tracing::warn!(%error, stale = %stale.move_id, "the open move of this workspace could not be cancelled: it holds the workspace");
                Ok(true)
            }
            Err(error) => Err(error),
        }
    }

    /// Step 5: the folder of the move (mode 0700), then its row. The unique
    /// index `move_open` lets one open move of a workspace in: a begin that
    /// lost to another one of the same move answers as step 1, one that lost
    /// to another move gets the lack `WORKSPACE`, and its folder goes.
    async fn open_move(
        &self,
        manifest: &pb::MoveManifest,
        organization_id: &str,
        project_id: &str,
        mut status: pb::MoveInStatus,
    ) -> Result<pb::MoveInStatus, EngineError> {
        // A row of this ID here is the one that won; its folder is never touched.
        if let Some(row) = self.store(|s| s.move_row(&manifest.move_id))? {
            return self.won(&row, manifest).await;
        }
        let folder = self.paths().move_folder(&manifest.move_id);
        let made = folder.clone();
        tokio::task::spawn_blocking(move || {
            std::fs::DirBuilder::new().recursive(true).mode(0o700).create(&made)?;
            std::fs::set_permissions(&made, std::fs::Permissions::from_mode(0o700))
        })
        .await
        .map_err(|error| EngineError::internal("the folder of a move", error))?
        .map_err(|error| {
            tracing::error!(%error, move_id = %manifest.move_id, "the folder of a move could not be made");
            EngineError::internal("the folder of a move", error)
        })?;
        let row = MoveRow {
            move_id: manifest.move_id.clone(),
            workspace_id: manifest.workspace_id.clone(),
            side: MoveSide::In,
            manifest: manifest.encode_to_vec(),
            include_shared: Vec::new(),
            target_host_id: String::new(),
            organization_id: organization_id.to_string(),
            project_id: project_id.to_string(),
            state: MoveRowState::Open,
            created_ms: now_ms(),
            done_ms: None,
        };
        match self.store(|s| Ok(s.insert_move(&row)))? {
            Ok(()) => {}
            Err(StoreError::Exists(_)) => {
                if let Some(row) = self.store(|s| s.move_row(&manifest.move_id))? {
                    return self.won(&row, manifest).await;
                }
                self.remove_folder(folder, &manifest.move_id).await;
                status.lacks.push(workspace_lack(&host_name()));
                return Ok(status);
            }
            Err(error) => {
                self.remove_folder(folder, &manifest.move_id).await;
                return Err(error.into());
            }
        }
        tracing::info!(move_id = %manifest.move_id, workspace = %manifest.workspace_id, "a move opened on this host as its target");
        status.move_id = manifest.move_id.clone();
        status.files = manifest
            .files
            .iter()
            .map(|file| pb::MoveFileStatus {
                name: file.name.clone(),
                received: 0,
            })
            .collect();
        Ok(status)
    }

    /// The answer for a row of this `move_id` here: at step 1, or a row
    /// that another call wrote.
    async fn won(&self, row: &MoveRow, manifest: &pb::MoveManifest) -> Result<pb::MoveInStatus, EngineError> {
        match row.side {
            MoveSide::In => self.known_move(row, manifest).await,
            MoveSide::Out => Err(failed(ErrorCode::FailedPrecondition, OWN_MOVE)),
        }
    }

    /// Removes the folder of a move that did not open. A failure is logged:
    /// the answer is the one of the move.
    async fn remove_folder(&self, folder: PathBuf, move_id: &str) {
        let removed = tokio::task::spawn_blocking(move || match std::fs::remove_dir_all(&folder) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error.to_string()),
            _ => Ok(()),
        })
        .await
        .unwrap_or_else(|error| Err(error.to_string()));
        if let Err(error) = removed {
            tracing::error!(%error, %move_id, "the folder of a move that did not open could not be removed");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "0b7c4a4e-7f3e-4c41-9d6b-2f0e7c1a9b10";
    const OTHER: &str = "6f1a2b3c-4d5e-4f60-8a1b-2c3d4e5f6a7b";

    fn hash() -> String {
        "0".repeat(64)
    }

    /// A whole manifest that passes every rule.
    fn good() -> pb::MoveManifest {
        pb::MoveManifest {
            version: 1,
            move_id: ID.to_string(),
            source_host_id: OTHER.to_string(),
            workspace_id: OTHER.to_string(),
            name: "lisbon".to_string(),
            branch: "pw-moved".to_string(),
            start_ref: "main".to_string(),
            project_name: "beta".to_string(),
            origin_url: String::new(),
            base_branch: "main".to_string(),
            organization_id: ID.to_string(),
            organization_name: "Personal".to_string(),
            checkpoint_n: 1,
            checkpoint_commit: "a".repeat(40),
            head_commit: "b".repeat(40),
            needs: Vec::new(),
            files: vec![pb::MoveFile {
                name: "rows.json".to_string(),
                bytes: 2,
                sha256: hash(),
            }],
            bytes: 2,
            checkpoint_max: 1,
            chat_ids: Vec::new(),
        }
    }

    fn field_of(manifest: &pb::MoveManifest) -> Option<String> {
        check_manifest(manifest, "", false)
            .err()
            .map(|error| error.message.trim_start_matches(REFUSED_NAME).to_string())
    }

    #[test]
    fn e808a_origin_at_its_limit() {
        let mut manifest = good();
        let head = "https://github.com/";
        manifest.origin_url = format!("{head}{}", "a".repeat(ORIGIN_MAX_BYTES - head.len()));
        assert_eq!(manifest.origin_url.len(), 2_048);
        assert_eq!(field_of(&manifest), None);
        manifest.origin_url.push('a');
        assert_eq!(field_of(&manifest).as_deref(), Some("origin_url"));
        for fine in ["git@github.com:o/r.git", "ssh://h/r", "git://h/r", "http://h/r"] {
            manifest.origin_url = fine.to_string();
            assert_eq!(field_of(&manifest), None, "{fine}");
        }
        for bad in [
            "github.com:o/r",
            "@h:p",
            "u@:p",
            "u@h:",
            "a/b@h:p",
            "https://h/\tr",
            "ext::sh",
            "https://h/o/\u{202e}r",
            "https://h/o/\u{200b}r",
            "https://h/é",
        ] {
            manifest.origin_url = bad.to_string();
            assert_eq!(field_of(&manifest).as_deref(), Some("origin_url"), "{bad:?}");
        }
    }

    #[test]
    fn e808a_checkpoint_n_at_checkpoint_max() {
        let mut manifest = good();
        manifest.checkpoint_max = 7;
        manifest.checkpoint_n = 7;
        assert_eq!(field_of(&manifest), None);
        manifest.checkpoint_n = 8;
        assert_eq!(field_of(&manifest).as_deref(), Some("checkpoint_n"));
        // A head has no checkpoint at all.
        let mut head = good();
        head.move_id.clear();
        head.files.clear();
        (head.checkpoint_n, head.checkpoint_commit, head.head_commit) = (0, String::new(), String::new());
        head.checkpoint_max = 1;
        let error = check_manifest(&head, "", true).expect_err("a head with a checkpoint_max");
        assert_eq!(error.message, format!("{REFUSED_NAME}checkpoint_max"));
        head.checkpoint_max = 0;
        check_manifest(&head, "", true).expect("a head");
    }

    #[test]
    fn e808a_commit_of_64_characters() {
        let mut manifest = good();
        manifest.checkpoint_commit = "c".repeat(64);
        manifest.head_commit = "d".repeat(64);
        assert_eq!(field_of(&manifest), None);
        manifest.head_commit = "d".repeat(63);
        assert_eq!(field_of(&manifest).as_deref(), Some("head_commit"));
        manifest.head_commit = "d".repeat(65);
        assert_eq!(field_of(&manifest).as_deref(), Some("head_commit"));
        manifest.head_commit = format!("{}g", "d".repeat(39));
        assert_eq!(field_of(&manifest).as_deref(), Some("head_commit"));
    }

    fn with_need(agent_id: &str, account: &str) -> pb::MoveManifest {
        let mut manifest = good();
        manifest.needs = vec![pb::MoveNeed {
            agent_id: agent_id.to_string(),
            account: account.to_string(),
        }];
        manifest
    }

    #[test]
    fn e808a_provider_account() {
        for fine in [
            "provider:local",
            "provider:Open_Router-2.x",
            format!("provider:{}", "p".repeat(AGENT_ID_MAX)).as_str(),
        ] {
            assert_eq!(field_of(&with_need("codex-local", fine)), None, "{fine}");
        }
        for bad in [
            "provider:",
            "provider:a/b",
            "provider:a b",
            "provider:é",
            format!("provider:{}", "p".repeat(AGENT_ID_MAX + 1)).as_str(),
        ] {
            assert_eq!(field_of(&with_need("codex", bad)).as_deref(), Some("needs"), "{bad:?}");
        }
    }

    #[test]
    fn e808a_account_that_check_name_refuses() {
        for fine in ["a", "b", "Claude b", "x".repeat(NAME_MAX_CHARS).as_str()] {
            assert_eq!(field_of(&with_need("claude", fine)), None, "{fine}");
        }
        for bad in [
            "",
            "   ",
            ".",
            "..",
            " .. ",
            "b/c",
            "b\u{7}",
            "b\n",
            " b",
            "b ",
            "x".repeat(NAME_MAX_CHARS + 1).as_str(),
        ] {
            assert_eq!(field_of(&with_need("claude", bad)).as_deref(), Some("needs"), "{bad:?}");
        }
        for bad_agent in ["", "Claude", "1claude", "-claude", "cl_aude", "c".repeat(AGENT_ID_MAX + 1).as_str()] {
            assert_eq!(field_of(&with_need(bad_agent, "a")).as_deref(), Some("needs"), "{bad_agent:?}");
        }
    }

    /// With no origin, `project_name` is the folder of the new project: the
    /// project folder name rule too. With an origin, only the name rule.
    #[test]
    fn e808a_project_name_as_a_folder() {
        let mut manifest = good();
        for fine in ["beta", "beta.v2_x-1", "B"] {
            manifest.project_name = fine.into();
            assert_eq!(field_of(&manifest), None, "{fine}");
        }
        for bad in ["My Project", ".hidden", ".git", "-x", "..", ".", "été", "a:b"] {
            manifest.project_name = bad.into();
            assert_eq!(field_of(&manifest).as_deref(), Some("project_name"), "{bad:?}");
        }
        manifest.origin_url = "https://github.com/owner/r".into();
        manifest.project_name = "My Project".into();
        assert_eq!(field_of(&manifest), None, "with an origin the name rule only");
        manifest.project_name = ".hidden".into();
        assert_eq!(field_of(&manifest), None);
    }

    /// Bidi and zero-width characters are refused in every name, an account
    /// and the origin.
    #[test]
    fn e808a_format_characters_refused() {
        for format in [
            '\u{00AD}',
            '\u{061C}',
            '\u{180E}',
            '\u{200B}',
            '\u{200F}',
            '\u{2028}',
            '\u{2029}',
            '\u{202A}',
            '\u{202E}',
            '\u{2060}',
            '\u{2064}',
            '\u{2066}',
            '\u{2069}',
            '\u{FEFF}',
            '\u{FFF9}',
            '\u{FFFB}',
            '\u{E0001}',
            '\u{E007F}',
        ] {
            let mut manifest = good();
            manifest.origin_url = "https://github.com/owner/r".into();
            manifest.project_name = format!("my{format}beta");
            assert_eq!(field_of(&manifest).as_deref(), Some("project_name"), "{format:?}");
            manifest.project_name = "beta".into();
            manifest.name = format!("lis{format}bon");
            assert_eq!(field_of(&manifest).as_deref(), Some("name"), "{format:?}");
            manifest.name = "lisbon".into();
            manifest.origin_url = format!("https://github.com/owner/r{format}");
            assert_eq!(field_of(&manifest).as_deref(), Some("origin_url"), "{format:?}");
            assert_eq!(
                field_of(&with_need("claude", &format!("b{format}"))).as_deref(),
                Some("needs"),
                "{format:?}"
            );
        }
        assert!(!is_format('\u{2065}') && !is_format('\u{2070}') && !is_format('\u{200A}'));
    }

    #[test]
    fn e808a_project_name_with_a_space_at_an_end() {
        let mut manifest = good();
        // With an origin a space inside a name is fine (the name rule only).
        manifest.origin_url = "https://github.com/owner/r".into();
        manifest.project_name = "my beta".into();
        assert_eq!(field_of(&manifest), None);
        for bad in [" beta", "beta ", "beta\u{3000}", "\tbeta"] {
            manifest.project_name = bad.into();
            assert_eq!(field_of(&manifest).as_deref(), Some("project_name"), "{bad:?}");
        }
    }

    /// The files of a whole manifest hold at most `MOVE_PACKAGE_MAX_BYTES`
    /// together; a sum that does not fit a `u64` is refused.
    #[test]
    fn e808a_files_at_the_package_limit() {
        let mut manifest = good();
        manifest.files.push(pb::MoveFile {
            name: "repo.bundle".into(),
            bytes: MOVE_PACKAGE_MAX_BYTES - 2,
            sha256: hash(),
        });
        assert_eq!(field_of(&manifest), None);
        manifest.files[1].bytes += 1;
        assert_eq!(field_of(&manifest).as_deref(), Some("files"));
        manifest.files[1].bytes = u64::MAX;
        assert_eq!(field_of(&manifest).as_deref(), Some("files"));
    }

    /// A branch that is not ASCII is refused: its NFC and NFD forms are one
    /// branch on a volume of macOS, and no compare here tells them apart.
    #[test]
    fn e808a_branch_not_ascii_refused() {
        let mut manifest = good();
        manifest.branch = "caf\u{e9}".into();
        assert_eq!(field_of(&manifest).as_deref(), Some("branch"));
        manifest.branch = "cafe\u{301}".into();
        assert_eq!(field_of(&manifest).as_deref(), Some("branch"));
        manifest.branch = "pw/cafe".into();
        manifest.base_branch = "caf\u{e9}".into();
        assert_eq!(field_of(&manifest).as_deref(), Some("base_branch"));
        manifest.base_branch = "Main".into();
        assert_eq!(field_of(&manifest), None);
    }

    #[test]
    fn e808a_first_failing_field_is_named() {
        let mut manifest = good();
        manifest.branch = "a b".into();
        manifest.name = "Lisbon".into();
        manifest.origin_url = "-x".into();
        assert_eq!(field_of(&manifest).as_deref(), Some("branch"));
        manifest.workspace_id = "w".into();
        assert_eq!(field_of(&manifest).as_deref(), Some("workspace_id"));
    }

    #[test]
    fn e808a_workspace_name_rule() {
        for fine in [
            "lisbon",
            "lisbon-2",
            format!("lisbon-{NAME_SUFFIX_MAX}").as_str(),
            "cape-town",
            "cape-town-3",
        ] {
            assert!(workspace_name_ok(fine), "{fine}");
        }
        for bad in [
            "",
            "lisbon-1",
            "lisbon-02",
            "lisbon-+2",
            format!("lisbon-{}", NAME_SUFFIX_MAX + 1).as_str(),
            "nowhere",
            "lisbon-x",
            "LISBON",
        ] {
            assert!(!workspace_name_ok(bad), "{bad:?}");
        }
    }

    /// The lacks come in the order of the table of 7.7, whatever the order
    /// of the checks; two of one kind keep theirs.
    #[test]
    fn e808a_lacks_in_table_order() {
        let mut lacks: Vec<pb::MoveLack> = [
            (MoveLackKind::Disk, "disk"),
            (MoveLackKind::Agent, "first agent"),
            (MoveLackKind::Branch, "branch"),
            (MoveLackKind::Tools, "tools"),
            (MoveLackKind::Version, "version"),
            (MoveLackKind::Account, "account"),
            (MoveLackKind::Agent, "second agent"),
            (MoveLackKind::GithubLogin, "login"),
            (MoveLackKind::Project, "project"),
            (MoveLackKind::Organization, "organization"),
            (MoveLackKind::Workspace, "workspace"),
        ]
        .into_iter()
        .map(|(kind, text)| lack(kind, text.to_string()))
        .collect();
        in_table_order(&mut lacks);
        let texts: Vec<&str> = lacks.iter().map(|lack| lack.text.as_str()).collect();
        assert_eq!(
            texts,
            [
                "version",
                "workspace",
                "organization",
                "project",
                "login",
                "tools",
                "first agent",
                "second agent",
                "account",
                "branch",
                "disk"
            ]
        );
    }

    /// `DISK` at begin: exactly 3 × `bytes` + `MOVE_DISK_SPARE_BYTES` free
    /// is enough, one byte less is not; at finish twice; 3 × `bytes` above
    /// `u64::MAX` saturates and never fits.
    #[test]
    fn e808a_disk_at_its_edge() {
        let bytes = 123_456_789;
        let need = 3 * bytes + MOVE_DISK_SPARE_BYTES;
        assert_eq!(disk_short(need, bytes, 3), None, "exactly the need is free");
        assert_eq!(disk_short(need - 1, bytes, 3), Some(need), "one byte less");
        assert_eq!(disk_short(need - bytes, bytes, 2), None, "twice at finish");
        assert_eq!(disk_short(u64::MAX - 1, u64::MAX / 3 + 1, 3), Some(u64::MAX));
        assert_eq!(disk_short(u64::MAX - 1, u64::MAX / 3, 3), Some(u64::MAX), "the spare saturates too");
        assert_eq!(disk_short(u64::MAX, u64::MAX, 3), None, "a full u64 of free bytes holds anything");
        assert_eq!(disk_short(MOVE_DISK_SPARE_BYTES, 0, 3), None);
    }

    #[test]
    fn e808a_checked_out_in_another_worktree() {
        let porcelain = "worktree /r/main\nHEAD 1111\nbranch refs/heads/main\n\n\
                         worktree /r/w/old\nHEAD 2222\nbranch refs/heads/pw-moved\n\n\
                         worktree /r/w/other\nHEAD 3333\ndetached\n\n";
        let own = [PathBuf::from("/r/w/old")];
        assert!(!checked_out_elsewhere(porcelain, "pw-moved", &own), "its own old copy");
        assert!(checked_out_elsewhere(porcelain, "pw-moved", &[]));
        assert!(checked_out_elsewhere(porcelain, "main", &own));
        assert!(!checked_out_elsewhere(porcelain, "spare", &own));
        assert!(!checked_out_elsewhere(porcelain, "pw", &[]), "a whole name only");
    }

    /// A volume of macOS folds case: `PW-Moved` is the branch `pw-moved`,
    /// `Main` is `main`.
    #[test]
    fn e808a_case_twin_is_the_same_branch() {
        let porcelain = "worktree /r/main\nHEAD 1111\nbranch refs/heads/main\n\n\
                         worktree /r/w/other\nHEAD 2222\nbranch refs/heads/pw-moved\n\n";
        assert!(checked_out_elsewhere(porcelain, "PW-Moved", &[]));
        assert!(checked_out_elsewhere(porcelain, "MAIN", &[]));
        assert!(!checked_out_elsewhere(porcelain, "PW-Moved", &[PathBuf::from("/r/w/other")]));
        assert!(same_branch("Main", "main"));
        assert!(same_branch("ÉTÉ", "été"));
        assert!(!same_branch("main", "main2"));
    }

    /// The order of the table through `lacks` itself: `ORGANIZATION` (an
    /// organization that is not here) before `PROJECT` (a folder of that
    /// name), before `TOOLS`, though `lacks` finds the project first.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808a_lacks_of_an_engine_in_table_order() {
        let dir = tempfile::Builder::new().prefix("pw808a").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        std::fs::create_dir_all(top.join("home/Code/epsilon")).expect("folder");
        let (engine, registry) = engine_at(&top).await;
        let mut manifest = good();
        manifest.project_name = "epsilon".into();
        let found = engine.lacks(&manifest, OTHER, "", LackCall::Begin).await.expect("the lacks");
        let kinds: Vec<MoveLackKind> = found.lacks.iter().map(|lack| lack.kind()).collect();
        assert_eq!(
            kinds,
            [MoveLackKind::Organization, MoveLackKind::Project, MoveLackKind::Tools],
            "{:?}",
            found.lacks
        );
        assert_eq!(found.project, Some(ProjectSource::FromBundle));
        registry.shutdown().await;
    }

    /// 13.1: the config folder of every need is looked at, `a` included
    /// (`<home>/.claude`, `<home>/.codex`); `a` of an ACP agent has none.
    #[tokio::test(flavor = "multi_thread")]
    async fn e808a_account_a_needs_its_folder() {
        let dir = tempfile::Builder::new().prefix("pw808a").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let (engine, registry) = engine_at(&top).await;
        let mut manifest = good();
        manifest.needs = ["claude", "codex", "opencode"]
            .into_iter()
            .map(|agent_id| pb::MoveNeed {
                agent_id: agent_id.into(),
                account: "a".into(),
            })
            .collect();
        let accounts = |found: &Lacks| -> Vec<String> {
            found
                .lacks
                .iter()
                .filter(|lack| lack.kind() == MoveLackKind::Account)
                .map(|lack| lack.text.clone())
                .collect()
        };
        let found = engine.lacks(&manifest, "", "", LackCall::Begin).await.expect("the lacks");
        let missing = accounts(&found);
        assert_eq!(missing.len(), 2, "{missing:?}");
        assert!(
            missing[0].starts_with("The account a of Claude Code has no folder on "),
            "{missing:?}"
        );
        assert!(missing[1].starts_with("The account a of Codex has no folder on "), "{missing:?}");
        for folder in ["home/.claude", "home/.codex"] {
            std::fs::create_dir_all(top.join(folder)).expect("an account folder");
        }
        let found = engine.lacks(&manifest, "", "", LackCall::Begin).await.expect("the lacks");
        assert_eq!(accounts(&found), Vec::<String>::new());
        registry.shutdown().await;
    }

    /// An engine on `top/root`, home `top/home`, with no git and no gh.
    async fn engine_at(top: &Path) -> (Engine, pitwall_term::registry::Registry) {
        use std::sync::{Arc, Mutex};

        use pitwall_store::Store;
        use pitwall_term::registry::{Registry, RegistryOptions};

        for folder in ["root/state", "home/Code"] {
            std::fs::create_dir_all(top.join(folder)).expect("folder");
        }
        let paths = pitwall_core::Paths::new(top.join("root"));
        let store = Arc::new(Mutex::new(Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = Registry::load(options).await.expect("the registry");
        let engine = Engine::start(crate::engine::EngineOptions {
            paths,
            store,
            registry: registry.clone(),
            tools: Err(EngineError::not_found("no git and no gh in this test")),
            home: top.join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (engine, registry)
    }

    #[test]
    fn e808a_github_name_of_an_origin() {
        assert_eq!(github_name("https://github.com/owner/gamma.git").as_deref(), Some("gamma"));
        assert_eq!(github_name("git@github.com:owner/.github").as_deref(), Some(".github"));
        assert_eq!(github_name("https://gitlab.com/owner/delta"), None);
        assert_eq!(github_name("https://github.com/owner/-x"), None);
        assert_eq!(github_name("https://github.com/owner/a/b"), None);
    }
}
