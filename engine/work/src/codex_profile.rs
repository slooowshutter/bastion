//! Card E62 (lead). The sandbox of a Codex process: the named permission
//! profile `bastion` of CONTRACTS-5.md 5.7, as the three values of its `-c`
//! flags. The git reads are in `git_folders`; the table is built from their
//! result by `filesystem_table`, which touches nothing, so the wire of card
//! E53 can take it as a value.

use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_protocol::pb;
use bastion_store::ProjectRow;

use crate::git::Env;
use crate::tools::{Tools, run};

/// The two git folders of a linked worktree, made canonical (no link in
/// the path): `<gitdir>` and `<common>` of 5.7 rule 1.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GitFolders {
    /// `git rev-parse --absolute-git-dir` in the workspace:
    /// `<main>/.git/worktrees/<name>`.
    pub git_dir: PathBuf,
    /// `git rev-parse --git-common-dir`, made absolute.
    pub common: PathBuf,
}

/// Reads the two git folders of the workspace folder `workspace`.
/// `FAILED_PRECONDITION` when they are the same folder: the workspace is a
/// main checkout, not a linked worktree, and the profile would open the
/// config and the hooks of the project. A git command that fails is
/// `TOOL_FAILED`.
pub async fn git_folders(tools: &Tools, workspace: &Path, env: &Env) -> Result<GitFolders, EngineError> {
    let said = run(
        &tools.git,
        &["rev-parse", "--absolute-git-dir"],
        workspace,
        env,
        bastion_core::limits::TOOL_TIMEOUT,
    )
    .await?
    .ok("git rev-parse --absolute-git-dir")?;
    let git_dir = tokio::fs::canonicalize(said.stdout.trim())
        .await
        .map_err(|error| EngineError::internal("the git folder of a workspace", error))?;
    let common = crate::git::common_dir(tools, workspace, env).await?;
    if git_dir == common {
        return Err(EngineError::new(
            pb::ErrorCode::FailedPrecondition,
            "this workspace is not a linked worktree: Codex gets no sandbox profile for it",
        ));
    }
    Ok(GitFolders { git_dir, common })
}

/// The real folder of each shared folder of a project (5.7 rule 2):
/// `<main>/<entry>`, made canonical. A folder that does not exist yet is
/// given as the canonical folder of its deepest part that exists, with the
/// rest of its name. Each folder once.
///
/// A folder whose real path is not inside the canonical main folder (a
/// link that an agent planted in a shared entry, to the home folder; an
/// entry with `..`), or that is the main folder itself, is left out, and
/// the log says why: the profile never opens a folder outside the project.
/// So is one with a part named `.git` (a link planted to `<main>/.git` or
/// to its `hooks`): 5.7 rule 1 keeps the config and the hooks read-only.
///
/// It reads the disk: an async caller runs it in `spawn_blocking`.
pub fn shared_folders(main: &Path, entries: &[String]) -> Result<Vec<PathBuf>, EngineError> {
    let main = std::fs::canonicalize(main).map_err(|error| EngineError::internal("the main folder of a project", error))?;
    let mut folders: Vec<PathBuf> = Vec::new();
    for entry in entries {
        let Some(real) = real_path(&main.join(entry)) else {
            tracing::warn!(%entry, "a shared folder has a name that cannot be made canonical: it is not in the sandbox profile");
            continue;
        };
        if real == main || !real.starts_with(&main) {
            tracing::warn!(
                %entry,
                real = %real.display(),
                "a shared folder is not inside the main folder of its project: it is not in the sandbox profile"
            );
            continue;
        }
        if real.components().any(|part| part.as_os_str() == ".git") {
            tracing::warn!(
                %entry,
                real = %real.display(),
                "a shared folder is in a git folder: it is not in the sandbox profile"
            );
            continue;
        }
        if !folders.contains(&real) {
            folders.push(real);
        }
    }
    Ok(folders)
}

/// `shared` without each folder that is `<common>` or `<gitdir>`, inside
/// one of them, or that holds one of them (a git folder made with
/// `--separate-git-dir` inside the main folder): 5.7 rule 1, a shared folder
/// never opens the git folders wider than the table says. Each one left out
/// is in the log.
fn outside_git_folders(shared: Vec<PathBuf>, git: &GitFolders) -> Vec<PathBuf> {
    shared
        .into_iter()
        .filter(|folder| {
            let inside = folder.starts_with(&git.common)
                || folder.starts_with(&git.git_dir)
                || git.common.starts_with(folder)
                || git.git_dir.starts_with(folder);
            if inside {
                tracing::warn!(
                    real = %folder.display(),
                    "a shared folder is in the git folder of its project: it is not in the sandbox profile"
                );
            }
            !inside
        })
        .collect()
}

/// `place` with every link resolved: the canonical path of its deepest
/// part that exists, then the rest of its name. `None`: the rest holds `..`
/// or `.`, a part is a link that leads nowhere, no part exists, or a part
/// cannot be read. Only "not found" means "not made yet": a folder that the
/// agent made unreadable must not hide a link below it (review of 14 Nov).
fn real_path(place: &Path) -> Option<PathBuf> {
    let mut rest: Vec<&std::ffi::OsStr> = Vec::new();
    let mut here = place;
    loop {
        match std::fs::canonicalize(here) {
            Ok(mut real) => {
                for part in rest.iter().rev() {
                    real.push(part);
                }
                return Some(real);
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(_) => return None,
        }
        // There, and still not canonical: a link that leads nowhere, whose
        // target could be made later, anywhere. Or a part that cannot be read.
        match std::fs::symlink_metadata(here) {
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            _ => return None,
        }
        match here.components().next_back() {
            Some(std::path::Component::Normal(name)) => rest.push(name),
            _ => return None,
        }
        here = here.parent()?;
    }
}

/// One key and its value of the table: both are TOML basic strings,
/// written as JSON strings with U+007F as `\u007f` (5.1: `serde_json`
/// leaves a DEL raw, and TOML refuses it). A path that Codex would read as
/// a pattern is `FAILED_PRECONDITION` (`profile_path_ok`): the path stays in
/// the log, not in the message.
fn entry(path: &Path, suffix: &str, access: &str) -> Result<String, EngineError> {
    let mut full = path.as_os_str().to_owned();
    full.push(suffix);
    let text = full
        .to_str()
        .ok_or_else(|| EngineError::invalid("a folder of the sandbox has a name that is not UTF-8"))?;
    if !bastion_agent::codex::wire::profile_path_ok(text) {
        tracing::warn!(path = %text, "a folder of the sandbox of Codex has *, ?, [ or ] in its path");
        return Err(EngineError::new(
            pb::ErrorCode::FailedPrecondition,
            "Codex reads *, ?, [ and ] in a folder of its sandbox as a pattern and refuses it: \
             rename the folder of this project (the log of the engine names it) to start a Codex chat here",
        ));
    }
    let key = serde_json::to_string(text)
        .map_err(|error| EngineError::internal("the sandbox profile", error))?
        .replace('\u{7f}', "\\u007f");
    Ok(format!("{key} = \"{access}\""))
}

/// The value of `permissions.bastion.filesystem` (5.7), an inline TOML
/// table on one line, in the order of the contract. `git` `None` is a
/// project of kind `FOLDER` (rule 3): only the first four entries, and no
/// shared folder. Else the git folders of rule 1 (writable: the git folder
/// of the worktree and the objects, refs, logs and `packed-refs` files of
/// the common one; read-only: `commondir`, `gitdir`, `config.worktree`,
/// `hooks`, `info` of the worktree's and `refs/bastion`), then `shared`
/// as writable (rule 2). An entry for a path that does not exist is given
/// all the same: it then cannot be made.
pub fn filesystem_table(git: Option<&GitFolders>, shared: &[PathBuf]) -> Result<String, EngineError> {
    let mut entries: Vec<String> = vec![
        "\":minimal\" = \"read\"".to_string(),
        "\":root\" = \"read\"".to_string(),
        "\":project_roots\" = {\".\" = \"write\"}".to_string(),
        "\":tmpdir\" = \"write\"".to_string(),
    ];
    if let Some(git) = git {
        let (dir, common) = (&git.git_dir, &git.common);
        entries.push(entry(dir, "", "write")?);
        for part in ["commondir", "gitdir", "config.worktree", "hooks", "info"] {
            entries.push(entry(dir, &format!("/{part}"), "read")?);
        }
        for part in ["objects", "refs", "logs"] {
            entries.push(entry(common, &format!("/{part}"), "write")?);
        }
        entries.push(entry(common, "/refs/bastion", "read")?);
        for part in ["packed-refs", "packed-refs.lock", "packed-refs.new"] {
            entries.push(entry(common, &format!("/{part}"), "write")?);
        }
        for folder in shared {
            entries.push(entry(folder, "", "write")?);
        }
    }
    Ok(format!("{{{}}}", entries.join(", ")))
}

/// The three values of the `-c` flags of 5.1 that make the sandbox, each
/// given after its own `-c`: the table, the network off, and the profile as
/// the default.
pub fn profile_args(table: &str) -> [String; 3] {
    [
        format!("permissions.bastion.filesystem={table}"),
        "permissions.bastion.network.enabled=false".to_string(),
        "default_permissions=\"bastion\"".to_string(),
    ]
}

/// The table of Codex's read-only sandbox, for a thread of Chief
/// (CONTRACTS-30.md 4.3): the two entries of 5.7 that read, and none that
/// writes, so no folder can be changed, the temp folders neither. Codex has
/// no switch that turns `apply_patch` off alone.
const READ_ONLY_TABLE: &str = r#"{":minimal" = "read", ":root" = "read"}"#;

/// The sandbox profile of a Codex process of the workspace in the folder
/// `workspace` of `project` (5.7), built at each start of a process: the
/// three values of `profile_args`. A project of kind `FOLDER` gets no git
/// read. A shared folder that is `<common>` or `<gitdir>` or inside one
/// of them is left out, with the reason in the log. Chief's own project
/// (`project.chief`) gets `READ_ONLY_TABLE`. Errors: those of
/// `git_folders` and `shared_folders`, and
/// `INVALID_ARGUMENT` for a path that is not UTF-8.
pub async fn sandbox_profile(tools: &Tools, env: &Env, workspace: &Path, project: &ProjectRow) -> Result<[String; 3], EngineError> {
    let table = if project.chief {
        READ_ONLY_TABLE.to_string()
    } else if project.kind == pb::ProjectKind::Folder {
        filesystem_table(None, &[])?
    } else {
        let git = git_folders(tools, workspace, env).await?;
        let (main, entries) = (PathBuf::from(&project.main_path), project.settings.shared_folders.clone());
        let shared = tokio::task::spawn_blocking(move || shared_folders(&main, &entries))
            .await
            .map_err(|error| EngineError::internal("the shared folders of a project", error))??;
        filesystem_table(Some(&git), &outside_git_folders(shared, &git))?
    };
    Ok(profile_args(&table))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e62_a_folder_project_has_the_first_four_entries_only() {
        let table = filesystem_table(None, &[PathBuf::from("/x")]).expect("table");
        assert_eq!(
            table,
            r#"{":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write"}"#
        );
    }

    #[test]
    fn e62_a_quote_in_a_path_stays_inside_its_string() {
        let git = GitFolders {
            git_dir: PathBuf::from("/a \"b\"/.git/worktrees/w"),
            common: PathBuf::from("/a \"b\"/.git"),
        };
        let table = filesystem_table(Some(&git), &[]).expect("table");
        assert!(table.contains(r#""/a \"b\"/.git/worktrees/w" = "write""#), "{table}");
        assert!(!table.contains('\n'));
        let [filesystem, network, default] = profile_args(&table);
        assert_eq!(filesystem, format!("permissions.bastion.filesystem={table}"));
        assert_eq!(network, "permissions.bastion.network.enabled=false");
        assert_eq!(default, "default_permissions=\"bastion\"");
    }

    #[test]
    fn e62_a_part_that_cannot_be_read_hides_no_link() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().expect("a folder");
        let main = dir.path().join("main");
        let outside = dir.path().join("outside");
        std::fs::create_dir_all(main.join("s/locked")).expect("folders");
        std::fs::create_dir_all(&outside).expect("outside");
        std::os::unix::fs::symlink(&outside, main.join("s/locked/x")).expect("the link");
        let locked = main.join("s/locked");
        std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o000)).expect("chmod 000");
        let folders = shared_folders(&main, &["s".to_string(), "s/locked/x".to_string()]);
        std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o755)).expect("chmod 755");
        let main = std::fs::canonicalize(&main).expect("main");
        assert_eq!(folders.expect("the folders"), [main.join("s")]);
    }

    #[test]
    fn e62_a_shared_folder_that_holds_a_git_folder_is_left_out() {
        let git = GitFolders {
            git_dir: PathBuf::from("/p/meta/store/worktrees/w"),
            common: PathBuf::from("/p/meta/store"),
        };
        let kept = outside_git_folders(vec![PathBuf::from("/p/meta"), PathBuf::from("/p/data")], &git);
        assert_eq!(kept, [PathBuf::from("/p/data")]);
    }

    #[test]
    fn e62_a_del_in_a_path_is_written_as_an_escape() {
        let git = GitFolders {
            git_dir: PathBuf::from("/a\u{7f}b/.git/worktrees/w"),
            common: PathBuf::from("/a\u{7f}b/.git"),
        };
        let table = filesystem_table(Some(&git), &[]).expect("table");
        assert!(!table.contains('\u{7f}'), "{table}");
        assert!(table.contains(r#""/a\u007fb/.git/worktrees/w" = "write""#), "{table}");
    }

    #[test]
    fn e62_a_path_that_codex_reads_as_a_pattern_is_refused() {
        for name in ["site [v2]", "a*", "b?"] {
            let git = GitFolders {
                git_dir: PathBuf::from(format!("/{name}/.git/worktrees/w")),
                common: PathBuf::from(format!("/{name}/.git")),
            };
            let error = filesystem_table(Some(&git), &[]).expect_err(name);
            assert_eq!(error.code, pb::ErrorCode::FailedPrecondition, "{name}");
        }
        let git = GitFolders {
            git_dir: PathBuf::from("/p/.git/worktrees/w"),
            common: PathBuf::from("/p/.git"),
        };
        assert!(filesystem_table(Some(&git), &[PathBuf::from("/p/data]")]).is_err());
        assert!(filesystem_table(Some(&git), &[PathBuf::from("/p/data")]).is_ok());
    }
}
