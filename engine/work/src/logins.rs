//! Card E25. GitHub logins and the git config of an organization: the folder
//! of a login, the question to `gh` if it works, and the file that
//! `GIT_CONFIG_GLOBAL` names (CONTRACTS-2.md section 7).

// The stubs do not use their arguments. Card E25 removes this line.
#![allow(unused_variables)]
use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::tools::Tools;

/// The text of the git config of an organization, exactly as section 7 shows
/// it, with 4 spaces before each key and a line end at the end:
/// the two includes of the host user (`<home>/.config/git/config`, then
/// `<home>/.gitconfig`), the `[user]` block with the lines that are not
/// empty, and, with `gh` (the organization has a login), the `[credential]`
/// block with the absolute path of `gh`. `INVALID_ARGUMENT` for a name or an
/// email with a control character.
pub fn gitconfig_text(home: &Path, git_name: &str, git_email: &str, gh: Option<&Path>) -> Result<String, EngineError> {
    not_built("E25")
}

/// Writes the git config of an organization with mode 0600, as a new file
/// beside it and a rename. The folder above it is made with mode 0700 when
/// it is missing.
pub fn write_gitconfig(file: &Path, text: &str) -> Result<(), EngineError> {
    not_built("E25")
}

/// Makes the folder of a login with mode 0700. It may exist: its mode is set
/// again. Nothing is written into it: `gh` does that.
pub fn make_login_folder(folder: &Path) -> Result<(), EngineError> {
    not_built("E25")
}

/// The variable that a process gets for this login: `GH_CONFIG_DIR`.
pub fn login_env(folder: &Path) -> Vec<(String, String)> {
    not_built("E25")
}

/// Asks `gh auth status --hostname github.com` with the environment of
/// the login. Status 0: `LoggedIn` and the account name, which is the word
/// after "account " in what `gh` printed (on stdout or stderr). Any other
/// status: `LoggedOut` and an empty name. An error only when `gh` cannot
/// run at all.
pub async fn check(tools: &Tools, folder: &Path) -> Result<(pb::GitLoginState, String), EngineError> {
    not_built("E25")
}
