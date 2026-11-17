//! Card E801b. `pitwall machine probe` (CONTRACTS-8.md 4.4, 4.5): the lines
//! of the script in the mode `probe`, the cleaning of what a machine prints,
//! the checks of 4.4 (and the fewer required ones of `--update`), the
//! tailnet rule (D1), and the JSON lines of the tool.
//!
//! What the script prints is untrusted (4.1 rule 5): each line is split at
//! its first space, each value that the tool uses is checked, and each value
//! that it shows is cleaned first (`clean`). Nothing changes on either side
//! (D3).

use std::path::PathBuf;
use std::process::ExitCode;

use pitwall_protocol::not_built;

use crate::machine_ssh::{MachineArgs, MachineError, Programs, ScriptRun, Target};

/// The check names of 4.4, in the order of the table: the order of the
/// lines.
/// `desktop` and `icloud` only on a Mac, `systemd`, `linger` and `curl` only
/// on Linux.
pub const CHECKS: [&str; 17] = [
    "ssh",
    "system",
    "tailscale",
    "tailnet",
    "root",
    "disk",
    "desktop",
    "icloud",
    "systemd",
    "linger",
    "git",
    "gh",
    "claude",
    "codex",
    "opencode",
    "curl",
    "engine",
];

/// The checks that stay required with `--update` (4.1 rule 9).
pub const UPDATE_REQUIRED: [&str; 5] = ["ssh", "system", "root", "git", "gh"];

/// The most characters of a value that the tool shows (4.1 rule 5).
pub const SHOWN_MAX: usize = 200;

/// One line `{"kind":"check",…}` of 4.5.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CheckLine {
    /// A name of `CHECKS`.
    pub name: String,
    pub ok: bool,
    pub required: bool,
    /// What was found, cleaned: a version, `macos arm64`, free GB, `mine`.
    pub value: String,
    /// The text of 4.4 for people, with the names of the machine cleaned.
    /// Empty when the check passed and 4.4 gives no text for that.
    pub text: String,
    /// The one command of 4.4, or empty.
    pub command: String,
}

/// The line `{"kind":"end",…}` of 4.5.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct EndLine {
    /// Every required check passed.
    pub ready: bool,
    pub os: String,
    pub arch: String,
    /// `Self.HostName` of the machine, cleaned, cut to `DEVICE_NAME_MAX`
    /// characters, `machine` when empty.
    pub host_name: String,
    /// The first IPv4 of the tailnet rule, or empty.
    pub address: String,
    /// The build of the engine there, or empty.
    pub engine: String,
}

/// What a probe found: the lines it prints, in order, then its end.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Probed {
    pub checks: Vec<CheckLine>,
    pub end: EndLine,
    /// The user and the home folder that the script said, unchecked
    /// (`machine_install.rs` checks the home folder before it uses it).
    pub user: String,
    pub home: String,
}

impl CheckLine {
    /// The JSON line of 4.5, with no line end: the keys in the order of 4.5,
    /// written with `serde_json`.
    pub fn json(&self) -> String {
        not_built("E801b")
    }
}

impl EndLine {
    /// The JSON line of 4.5, with no line end.
    pub fn json(&self) -> String {
        not_built("E801b")
    }
}

/// A value of the machine as the tool may show it (4.1 rule 5): the control
/// characters and the scalars that the name rule of CONTRACTS-7.md section 1
/// forbids taken out (`pitwall_net::pairing::forbidden`), then cut to
/// `SHOWN_MAX` characters.
pub fn clean(value: &str) -> String {
    let _ = value;
    not_built("E801b")
}

/// The local `tailscale` programs that the tool tries, in order (4.1 rule
/// 2): the list of `ws.rs` (`tailscale` on the PATH,
/// `/usr/local/bin/tailscale`, the program of the app), plus
/// `/opt/homebrew/bin/tailscale`.
pub fn local_tailscale() -> Vec<PathBuf> {
    not_built("E801b")
}

/// The checks of 4.4 from one run of the script in the mode `probe` and the
/// client's own `tailscale status --json` (`None`: no local Tailscale
/// answered), for `target`; with `update`, only `UPDATE_REQUIRED` are
/// required (4.1 rule 9). The lines of the run are read as 4.3 prints them
/// (`<word> <text>`); a line that does not parse, a value that fails its
/// check (a number that is not one, an `os` that is not a word of the
/// script) counts as missing, and its check fails with its text. `ssh`
/// passes only for status 0 and the line `end ok`, and an output that was
/// cut fails it. The tailnet rule (D1): the machine's `Self.TailscaleIPs`
/// are tailnet addresses (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`) with at
/// least one IPv4; its `Self.UserID` equals the client's `Self.UserID`; its
/// `Self.Tags` is absent or empty; and the client's `Peer` map holds a peer
/// whose `TailscaleIPs` hold that IPv4, with the same `UserID` and no
/// `Tags`. `disk` needs `MACHINE_DISK_MIN_BYTES` free and says "low" below
/// `DISK_LOW_BYTES`; `git` needs `GIT_MIN_VERSION`; `root` passes for
/// `mine`, for `missing` with `sudo yes`, and with the test options for
/// `missing writable`. Every value and every name of the machine in a text
/// is `clean`ed.
pub fn evaluate(target: &Target, run: &ScriptRun, client_status: Option<&serde_json::Value>, update: bool) -> Probed {
    let _ = (target, run, client_status, update);
    not_built("E801b")
}

/// One probe of a machine: the assignments of the mode `probe` (with
/// `PW_PATH` of the macOS template, 4.2) and the script through
/// `programs.ssh` within `MACHINE_PROBE_TIMEOUT`, the client's own status
/// from the first program of `tailscale` that answers, then `evaluate`.
/// Rule 1, 7 and 8 refuse before anything runs.
pub async fn probe_with(programs: &Programs, tailscale: &[PathBuf], args: &MachineArgs, update: bool) -> Result<Probed, MachineError> {
    let _ = (programs, tailscale, args, update);
    not_built("E801b")
}

/// `pitwall machine probe <ssh name> [--update] [test options]`: one JSON
/// line for each check, then the end line, on standard output and nothing
/// else there. Status 0 only when `ready`; 2 with `pitwall: not an SSH name`
/// (or the text of a test option) on standard error for a refused argument;
/// 1 otherwise.
pub async fn probe(args: &MachineArgs, update: bool) -> ExitCode {
    let _ = (args, update);
    not_built("E801b")
}
