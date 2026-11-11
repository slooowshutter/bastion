//! Card E25. GitHub logins: the folder of a login, its `gitconfig`, and
//! the question to `gh` if it works (CONTRACTS-2.md section 7).

// The stubs do not use their arguments. Card E25 removes this line.
#![allow(unused_variables)]
use std::path::Path;

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::tools::Tools;

/// The text of the file `gitconfig` of a login, exactly as section 7
/// shows it, with 4 spaces before each key and a line end at the end.
/// `INVALID_ARGUMENT` for a name or an email with a control character.
pub fn gitconfig_text(home: &Path, git_name: &str, git_email: &str) -> Result<String, EngineError> {
    not_built("E25")
}

/// Makes the folder of a login with mode 0700 (it may exist: its mode is
/// set again) and writes `gitconfig` in it with mode 0600, as a new file
/// beside it and a rename.
pub fn write_login_folder(folder: &Path, gitconfig: &str) -> Result<(), EngineError> {
    not_built("E25")
}

/// The variables that a process gets for this login: `GH_CONFIG_DIR` and
/// `GIT_CONFIG_GLOBAL`, in this order.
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
