//! Card E26. `open_project`: a folder of the host becomes a project
//! (CONTRACTS-2.md sections 3.2, 5.1 and 5.4).

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::MutexGuard;

use bastion_core::EngineError;
use bastion_core::limits::NAME_SUFFIX_MAX;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_store::{ProjectRow, Store};

use crate::SharedStore;
use crate::tools::Tools;

/// The longest project name of CONTRACTS-2.md 3.1. No shared constant holds
/// this number, so it lives here once.
const NAME_MAX_CHARS: usize = 64;

/// What the three ways to add a project share.
#[derive(Clone)]
pub struct AddContext {
    pub store: SharedStore,
    pub tools: Tools,
    /// The root of the engine. A main folder inside it is refused.
    pub root: PathBuf,
    /// The home folder of the host user, for the iCloud check.
    pub home: PathBuf,
    /// The two Finder settings of 5.4.
    pub documents_synced: bool,
    pub desktop_synced: bool,
    pub now_ms: u64,
}

/// The rules of CONTRACTS-2.md 5.4 for a main folder: `FAILED_PRECONDITION`
/// when `folder` is the root of the engine or inside it, or when iCloud syncs
/// it (`crate::folders::icloud_refusal` with the flags of the context).
/// `folder` need not exist yet: clone and create ask before they make it. Its
/// deepest part that exists is resolved (`std::fs::canonicalize`), and the
/// rest is joined to that.
pub fn check_main_folder(context: &AddContext, folder: &Path) -> Result<(), EngineError> {
    let resolved = resolve_deepest(folder)?;
    let root = std::fs::canonicalize(&context.root).map_err(|error| EngineError::internal("resolve the engine root", error))?;
    if resolved.starts_with(&root) {
        return Err(EngineError::new(
            pb::ErrorCode::FailedPrecondition,
            format!("the folder {} is inside the engine root", resolved.display()),
        ));
    }
    let home = std::fs::canonicalize(&context.home).map_err(|error| EngineError::internal("resolve the home folder", error))?;
    if let Some(reason) = crate::folders::icloud_refusal(&resolved, &home, context.documents_synced, context.desktop_synced) {
        return Err(EngineError::new(pb::ErrorCode::FailedPrecondition, reason));
    }
    Ok(())
}

/// Registers `folder` as a project and returns its row.
///
/// 1. Resolve the folder (`std::fs::canonicalize`). `NOT_FOUND` when it
///    is not a folder.
/// 2. `check_main_folder`.
/// 3. `ALREADY_EXISTS` when a project has this main folder.
/// 4. The organization: `organization_id`, or the first one of the store
///    when it is empty. `NOT_FOUND` when it does not exist.
/// 5. The kind (`crate::git::kind_of`). For a git folder: the origin and
///    the branch of `HEAD`, with `env` for git.
/// 6. The settings: `crate::project_file::defaults` with that branch
///    ("main" for a plain folder). When `bastion.json` is `Good`, its
///    values, with the branch of `HEAD` where the file names none.
/// 7. The name is the name of the folder, cut to 64 characters. When a
///    project has that name (without case), the name gets " 2", " 3", ...
///    up to `NAME_SUFFIX_MAX`, and is cut so that it still has at most 64
///    characters with its number. `ALREADY_EXISTS` when all are taken.
/// 8. Insert the row. For kind `Folder`, also insert its one workspace:
///    state READY, the name of the project, no branch, no port block.
pub async fn open_project(
    context: &AddContext,
    folder: &Path,
    organization_id: &str,
    env: &crate::git::Env,
) -> Result<ProjectRow, EngineError> {
    // 1. Resolve the folder.
    let resolved =
        std::fs::canonicalize(folder).map_err(|error| EngineError::not_found(format!("{} is not a folder: {error}", folder.display())))?;
    let metadata =
        std::fs::metadata(&resolved).map_err(|error| EngineError::not_found(format!("{} is not a folder: {error}", resolved.display())))?;
    if !metadata.is_dir() {
        return Err(EngineError::not_found(format!("{} is not a folder", resolved.display())));
    }

    // 2. The rules of a main folder.
    check_main_folder(context, &resolved)?;

    let main_path = resolved
        .to_str()
        .ok_or_else(|| EngineError::internal("the main folder path", "it is not valid UTF-8"))?
        .to_string();

    // 3. A project that already has this main folder.
    {
        let guard = lock(&context.store)?;
        if guard.project_by_main_path(&main_path).map_err(EngineError::from)?.is_some() {
            return Err(EngineError::new(
                pb::ErrorCode::AlreadyExists,
                format!("a project already has the main folder {main_path}"),
            ));
        }
    }

    // 4. The organization.
    let organization_id = {
        let guard = lock(&context.store)?;
        if organization_id.is_empty() {
            guard.first_organization_id().map_err(EngineError::from)?
        } else {
            if guard.organization(organization_id).map_err(EngineError::from)?.is_none() {
                return Err(EngineError::not_found(format!("no organization {organization_id}")));
            }
            organization_id.to_string()
        }
    };

    // 5. The kind, and for a git folder its origin and its branch.
    let kind = crate::git::kind_of(&resolved);
    let (origin_url, branch) = if kind == pb::ProjectKind::Git {
        let origin = crate::git::origin_url(&context.tools, &resolved, env).await?;
        let branch = crate::git::head_branch(&context.tools, &resolved, env).await?;
        (origin, branch)
    } else {
        (String::new(), "main".to_string())
    };

    // 6. The settings, from the project file when it is good.
    let settings = match crate::project_file::read(&resolved) {
        crate::project_file::FileState::Good(mut settings) => {
            // The file names no branch: the branch of HEAD of the main folder.
            if settings.base_branch.is_empty() {
                settings.base_branch = branch;
            }
            settings
        }
        _ => crate::project_file::defaults(&branch),
    };

    // 7. The name, numbered up when a project has it already.
    let folder_name = resolved
        .file_name()
        .map(|name| name.to_string_lossy().into_owned())
        .unwrap_or_default();
    let base = first_chars(&folder_name, NAME_MAX_CHARS);
    let taken = {
        let guard = lock(&context.store)?;
        let projects = guard.projects().map_err(EngineError::from)?;
        projects
            .into_iter()
            .map(|project| fold_name(&project.name))
            .collect::<HashSet<String>>()
    };
    let name = choose_name(&base, &taken)?;

    // 8. Insert the row, and for a plain folder its one workspace.
    let row = ProjectRow {
        project_id: new_id(),
        name,
        organization_id,
        kind,
        origin_url,
        main_path,
        settings,
        branch_prefix: String::new(),
        created_ms: context.now_ms,
        chief: false,
    };
    {
        let guard = lock(&context.store)?;
        guard.insert_project(&row).map_err(EngineError::from)?;
    }

    if kind == pb::ProjectKind::Folder {
        let workspace = pb::Workspace {
            workspace_id: new_id(),
            project_id: row.project_id.clone(),
            name: row.name.clone(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: context.now_ms,
            ..Default::default()
        };
        let inserted = {
            let guard = lock(&context.store)?;
            guard.insert_workspace(&workspace).map_err(EngineError::from)
        };
        if let Err(error) = inserted {
            // A project must not stay behind without its workspace.
            let removed = {
                let guard = lock(&context.store)?;
                guard.remove_project(&row.project_id).map_err(EngineError::from)
            };
            if let Err(remove_error) = removed {
                return Err(EngineError::internal(
                    "the workspace insert failed and the project could not be removed",
                    format!("{error}; {remove_error}"),
                ));
            }
            return Err(error);
        }
    }

    Ok(row)
}

/// Locks the store for one call. A poisoned lock is `INTERNAL`.
fn lock(store: &SharedStore) -> Result<MutexGuard<'_, Store>, EngineError> {
    store
        .lock()
        .map_err(|_| EngineError::new(pb::ErrorCode::Internal, "the store lock is poisoned"))
}

/// The resolved path of `folder`: `canonicalize` when it exists, else the
/// deepest part that exists, resolved, with the rest joined to it.
fn resolve_deepest(folder: &Path) -> Result<PathBuf, EngineError> {
    let mut current = folder.to_path_buf();
    let mut tail: Vec<std::ffi::OsString> = Vec::new();
    loop {
        if let Ok(resolved) = std::fs::canonicalize(&current) {
            let mut out = resolved;
            for part in tail.iter().rev() {
                out.push(part);
            }
            return Ok(out);
        }
        let Some(name) = current.file_name().map(|name| name.to_os_string()) else {
            return Err(EngineError::not_found(format!("cannot resolve {}", folder.display())));
        };
        let Some(parent) = current.parent() else {
            return Err(EngineError::not_found(format!("cannot resolve {}", folder.display())));
        };
        tail.push(name);
        current = parent.to_path_buf();
    }
}

/// The first `max` characters of `text`, on a character border.
fn first_chars(text: &str, max: usize) -> String {
    text.chars().take(max).collect()
}

/// A name for the uniqueness of the store: only the letters A to Z change
/// their case (`COLLATE NOCASE` of SQLite, CONTRACTS-2.md section 2).
fn fold_name(name: &str) -> String {
    name.chars()
        .map(|c| if c.is_ascii_uppercase() { c.to_ascii_lowercase() } else { c })
        .collect()
}

/// `base` with a suffix that still fits `NAME_MAX_CHARS` characters.
fn with_suffix(base: &str, suffix: &str) -> String {
    let room = NAME_MAX_CHARS.saturating_sub(suffix.chars().count());
    let mut out = first_chars(base, room);
    out.push_str(suffix);
    out
}

/// `base`, or `base` with " 2", " 3", ... up to `NAME_SUFFIX_MAX`: the first
/// name that no project has. `ALREADY_EXISTS` when all are taken.
fn choose_name(base: &str, taken: &HashSet<String>) -> Result<String, EngineError> {
    if !taken.contains(&fold_name(base)) {
        return Ok(base.to_string());
    }
    for number in 2..=NAME_SUFFIX_MAX {
        let candidate = with_suffix(base, &format!(" {number}"));
        if !taken.contains(&fold_name(&candidate)) {
            return Ok(candidate);
        }
    }
    Err(EngineError::new(
        pb::ErrorCode::AlreadyExists,
        format!("every name of {base:?} is taken"),
    ))
}

#[cfg(test)]
mod tests {
    use std::path::Path;
    use std::process::Command;
    use std::sync::{Arc, Mutex};

    use super::*;

    fn git_env() -> Vec<(String, String)> {
        [
            ("GIT_CONFIG_GLOBAL", "/dev/null"),
            ("GIT_CONFIG_NOSYSTEM", "1"),
            ("GIT_AUTHOR_NAME", "Test"),
            ("GIT_AUTHOR_EMAIL", "test@example.com"),
            ("GIT_COMMITTER_NAME", "Test"),
            ("GIT_COMMITTER_EMAIL", "test@example.com"),
        ]
        .into_iter()
        .map(|(key, value)| (key.to_string(), value.to_string()))
        .collect()
    }

    fn git_program() -> PathBuf {
        ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed")
    }

    fn git(folder: &Path, args: &[&str]) {
        let output = Command::new(git_program())
            .args(args)
            .current_dir(folder)
            .envs(git_env())
            .output()
            .expect("git runs");
        assert!(output.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&output.stderr));
    }

    fn repo(folder: &Path) {
        std::fs::create_dir_all(folder).expect("folder");
        git(folder, &["init", "-q", "-b", "main"]);
        std::fs::write(folder.join("README.md"), "# test\n").expect("write");
        git(folder, &["add", "README.md"]);
        git(folder, &["commit", "-q", "-m", "first"]);
    }

    fn world() -> (tempfile::TempDir, AddContext, PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let root = top.join("root");
        let home = top.join("home");
        for folder in [&root, &home] {
            std::fs::create_dir_all(folder).expect("folder");
        }
        let store = Store::open_in_memory(1_000).expect("store");
        let context = AddContext {
            store: Arc::new(Mutex::new(store)),
            tools: Tools {
                git: git_program(),
                gh: PathBuf::from("/no/such/gh"),
            },
            root,
            home,
            documents_synced: false,
            desktop_synced: false,
            now_ms: 5_000,
        };
        (dir, context, top)
    }

    #[tokio::test]
    async fn e26_a_folder_named_alpha_takes_the_number_two_when_alpha_exists() {
        let (_dir, context, top) = world();
        let first = top.join("home/one/alpha");
        std::fs::create_dir_all(&first).expect("folder");
        open_project(&context, &first, "", &git_env()).await.expect("first");
        let second = top.join("home/two/Alpha");
        std::fs::create_dir_all(&second).expect("folder");
        let row = open_project(&context, &second, "", &git_env()).await.expect("second");
        assert_eq!(row.name, "Alpha 2");
    }

    #[tokio::test]
    async fn e26_a_git_folder_with_a_detached_head_gets_the_base_branch_main() {
        let (_dir, context, top) = world();
        let main = top.join("home/Code/detached");
        repo(&main);
        git(&main, &["checkout", "-q", "--detach", "HEAD"]);
        let row = open_project(&context, &main, "", &git_env()).await.expect("open");
        assert_eq!(row.settings.base_branch, "main");
    }

    #[tokio::test]
    async fn e26_a_plain_folder_with_a_good_project_file_takes_its_rebuildable() {
        let (_dir, context, top) = world();
        let main = top.join("home/notes");
        std::fs::create_dir_all(&main).expect("folder");
        std::fs::write(main.join("bastion.json"), r#"{"rebuildable": ["dist"]}"#).expect("write");
        let row = open_project(&context, &main, "", &git_env()).await.expect("open");
        assert_eq!(row.settings.rebuildable, ["dist"]);
    }
}
