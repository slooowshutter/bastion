//! Card E25. GitHub logins and the git config of an organization: the folder
//! of a login, the question to `gh` if it works, and the file that
//! `GIT_CONFIG_GLOBAL` names (CONTRACTS-2.md section 7). Card E1703: the
//! login "GitHub on this machine" (CONTRACTS-17.md 4.1).

use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};

use pitwall_core::EngineError;
use pitwall_core::limits::TOOL_TIMEOUT;
use pitwall_protocol::pb;

use crate::tools::{self, Tools};

/// The text of the git config of an organization, exactly as section 7 shows
/// it, with 4 spaces before each key and a line end at the end:
/// the two includes of the host user (`<home>/.config/git/config`, then
/// `<home>/.gitconfig`), the `[user]` block with the lines that are not
/// empty, and, with `gh` (the organization has a login), the `[credential]`
/// block with the absolute path of `gh`. `INVALID_ARGUMENT` for a name or an
/// email with a control character.
pub fn gitconfig_text(home: &Path, git_name: &str, git_email: &str, gh: Option<&Path>) -> Result<String, EngineError> {
    if has_control(git_name) {
        return Err(EngineError::invalid("the git name of the organization holds a control character"));
    }
    if has_control(git_email) {
        return Err(EngineError::invalid("the git email of the organization holds a control character"));
    }
    let mut text = String::new();
    for file in [home.join(".config/git/config"), home.join(".gitconfig")] {
        text.push_str("[include]\n    path = ");
        text.push_str(&path_value(&file));
        text.push('\n');
    }
    if !git_name.is_empty() || !git_email.is_empty() {
        text.push_str("[user]\n");
        if !git_name.is_empty() {
            text.push_str("    name = ");
            text.push_str(&quoted(git_name));
            text.push('\n');
        }
        if !git_email.is_empty() {
            text.push_str("    email = ");
            text.push_str(&quoted(git_email));
            text.push('\n');
        }
    }
    if let Some(gh) = gh {
        text.push_str("[credential \"https://github.com\"]\n    helper =\n    helper = !");
        text.push_str(&path_value(gh));
        text.push_str(" auth git-credential\n");
    }
    Ok(text)
}

/// A control character is anything below U+0020 and U+007F. Git reads such a
/// value in more than one way, so the engine refuses it.
fn has_control(value: &str) -> bool {
    value.chars().any(|c| c < '\u{20}' || c == '\u{7f}')
}

/// A value in the quoting of git config: the value in double quotes, with a
/// `\` before each `"` and each `\`.
fn quoted(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for c in value.chars() {
        if c == '"' || c == '\\' {
            out.push('\\');
        }
        out.push(c);
    }
    out.push('"');
    out
}

/// A path as git config wants it: as it is, unless it holds a `"`, a `\`, a
/// `#`, a `;`, or starts or ends with a space. Then it is quoted, so that git
/// reads it as one value and not as a comment or a trimmed one.
fn path_value(path: &Path) -> String {
    let value = path.to_string_lossy().into_owned();
    if value.contains(['"', '\\', '#', ';']) || value.starts_with(' ') || value.ends_with(' ') {
        quoted(&value)
    } else {
        value
    }
}

/// Writes the git config of an organization with mode 0600, as a new file
/// beside it and a rename. The folder above it is made with mode 0700 when
/// it is missing.
pub fn write_gitconfig(file: &Path, text: &str) -> Result<(), EngineError> {
    let parent = match file.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent,
        _ => Path::new("."),
    };
    if !parent.exists() {
        std::fs::create_dir_all(parent).map_err(|error| EngineError::internal("the folder of the git config", error))?;
        std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700))
            .map_err(|error| EngineError::internal("the mode of the folder of the git config", error))?;
    }
    let name = file
        .file_name()
        .map_or_else(|| "gitconfig".to_string(), |name| name.to_string_lossy().into_owned());
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    for _ in 0..100 {
        let count = COUNTER.fetch_add(1, Ordering::Relaxed);
        let temp = parent.join(format!(".{name}.pitwall-{}-{count}.tmp", std::process::id()));
        let mut options = std::fs::OpenOptions::new();
        options.write(true).create_new(true).mode(0o600);
        let mut handle = match options.open(&temp) {
            Ok(handle) => handle,
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(EngineError::internal("the git config", error)),
        };
        if let Err(error) = handle.write_all(text.as_bytes()) {
            drop(handle);
            let _ = std::fs::remove_file(&temp);
            return Err(EngineError::internal("the git config", error));
        }
        drop(handle);
        if let Err(error) = std::fs::rename(&temp, file) {
            let _ = std::fs::remove_file(&temp);
            return Err(EngineError::internal("the git config", error));
        }
        return Ok(());
    }
    Err(EngineError::internal("the git config", "no free name beside the target"))
}

/// Makes the folder of a login with mode 0700. It may exist: its mode is set
/// again. Nothing is written into it: `gh` does that.
pub fn make_login_folder(folder: &Path) -> Result<(), EngineError> {
    std::fs::create_dir_all(folder).map_err(|error| EngineError::internal("the folder of the login", error))?;
    std::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o700))
        .map_err(|error| EngineError::internal("the mode of the folder of the login", error))
}

/// The ID of the login "GitHub on this machine" (CONTRACTS-17.md 4.1): a
/// fixed UUID v4.
pub const HOST_LOGIN_ID: &str = "00000000-0000-4000-8000-00000000c1a0";

/// Its name in the lists of the app.
pub const HOST_LOGIN_NAME: &str = "GitHub on this machine";

/// The folder of the login "GitHub on this machine": `link`, its folder in
/// `state/gh/`, is a link to `own`, the `~/.config/gh` of the host user, so
/// every path that sets `GH_CONFIG_DIR` works unchanged. False, and nothing
/// is touched, when `own` is not a folder. A link that points elsewhere (or
/// nowhere) is removed itself, never followed, and made again. A real
/// folder or file at `link` stays as it is, with a warning: then false, and
/// the login is not offered. The engine never removes what a link points
/// to.
pub async fn link_host_login(own: &Path, link: &Path) -> Result<bool, EngineError> {
    match tokio::fs::metadata(own).await {
        Ok(metadata) if metadata.is_dir() => {}
        Ok(_) => return Ok(false),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(false),
        Err(error) => return Err(EngineError::internal("the gh folder of the host user", error)),
    }
    match tokio::fs::symlink_metadata(link).await {
        Ok(metadata) if metadata.file_type().is_symlink() => {
            let points_to = tokio::fs::read_link(link)
                .await
                .map_err(|error| EngineError::internal("the link of the GitHub login of this machine", error))?;
            if points_to == own {
                return Ok(true);
            }
            // `remove_file` of a link removes the link, not its target.
            tokio::fs::remove_file(link)
                .await
                .map_err(|error| EngineError::internal("the old link of the GitHub login of this machine", error))?;
        }
        Ok(_) => {
            tracing::warn!(
                folder = %link.display(),
                "the folder of the GitHub login of this machine is no link; it stays, and the login is not offered"
            );
            return Ok(false);
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(EngineError::internal("the folder of the GitHub login of this machine", error)),
    }
    if let Some(parent) = link.parent() {
        tokio::fs::create_dir_all(parent)
            .await
            .map_err(|error| EngineError::internal("the folder of the GitHub logins", error))?;
    }
    tokio::fs::symlink(own, link)
        .await
        .map_err(|error| EngineError::internal("the link of the GitHub login of this machine", error))?;
    Ok(true)
}

/// The variable that a process gets for this login: `GH_CONFIG_DIR`.
pub fn login_env(folder: &Path) -> Vec<(String, String)> {
    vec![("GH_CONFIG_DIR".to_string(), folder.to_string_lossy().into_owned())]
}

/// Asks `gh auth status --hostname github.com` with the environment of
/// the login. Status 0: `LoggedIn` and the account name, which is the word
/// after "account " in what `gh` printed (on stdout or stderr). Any other
/// status: `LoggedOut` and an empty name. An error only when `gh` cannot
/// run at all.
pub async fn check(tools: &Tools, folder: &Path) -> Result<(pb::GitLoginState, String), EngineError> {
    let run = tools::run(
        &tools.gh,
        &["auth", "status", "--hostname", "github.com"],
        folder,
        &login_env(folder),
        TOOL_TIMEOUT,
    )
    .await?;
    if !run.success() {
        return Ok((pb::GitLoginState::LoggedOut, String::new()));
    }
    let account = account_in(&run.stdout).or_else(|| account_in(&run.stderr)).unwrap_or_default();
    Ok((pb::GitLoginState::LoggedIn, account))
}

/// The word after "account " up to the next space, in what `gh` printed.
fn account_in(text: &str) -> Option<String> {
    let marker = "account ";
    let at = text.find(marker)?;
    let rest = &text[at + marker.len()..];
    let end = rest.find(' ').unwrap_or(rest.len());
    Some(rest[..end].to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;

    fn fake_gh(dir: &Path, script: &str) -> Tools {
        let gh = dir.join("fake-gh");
        std::fs::write(&gh, format!("#!/bin/sh\n{script}\n")).expect("script");
        std::fs::set_permissions(&gh, std::fs::Permissions::from_mode(0o755)).expect("mode");
        let git = ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed");
        Tools { git, gh }
    }

    #[tokio::test]
    async fn e25_check_takes_the_first_of_two_accounts() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = dir.path().join("login");
        make_login_folder(&folder).expect("make");
        let tools = fake_gh(
            dir.path(),
            "echo 'github.com'\necho '  ✓ Logged in to github.com account first (keyring)'\necho '  ✓ Logged in to github.com account second (keyring)'\nexit 0",
        );
        assert_eq!(
            check(&tools, &folder).await.expect("asked"),
            (pb::GitLoginState::LoggedIn, "first".to_string())
        );
    }

    #[tokio::test]
    async fn e25_check_with_no_account_line_is_logged_in_with_no_name() {
        let dir = tempfile::tempdir().expect("temp dir");
        let folder = dir.path().join("login");
        make_login_folder(&folder).expect("make");
        let tools = fake_gh(dir.path(), "echo 'logged in to github.com'\nexit 0");
        assert_eq!(
            check(&tools, &folder).await.expect("asked"),
            (pb::GitLoginState::LoggedIn, String::new())
        );
    }

    #[test]
    fn e25_gitconfig_with_a_hash_in_the_home_path_is_read_by_git() {
        let dir = tempfile::tempdir().expect("temp dir");
        let home = dir.path().join("home#of");
        std::fs::create_dir_all(home.join(".config/git")).expect("home");
        std::fs::write(home.join(".config/git/config"), "[alias]\n    xdg = log\n").expect("write");
        std::fs::write(home.join(".gitconfig"), "[alias]\n    home = status\n").expect("write");
        let file = dir.path().join("state/gitconfig/org-1");
        write_gitconfig(&file, &gitconfig_text(&home, "", "", None).expect("text")).expect("write");
        let get = |key: &str| {
            let output = std::process::Command::new("git")
                .args(["config", "--global", "--includes", key])
                .current_dir(dir.path())
                .env("GIT_CONFIG_GLOBAL", &file)
                .env("GIT_CONFIG_NOSYSTEM", "1")
                .output()
                .expect("git");
            String::from_utf8_lossy(&output.stdout).trim().to_string()
        };
        assert_eq!(get("alias.xdg"), "log", "the include of ~/.config/git/config is read");
        assert_eq!(get("alias.home"), "status", "the include of ~/.gitconfig is read");
    }
}
