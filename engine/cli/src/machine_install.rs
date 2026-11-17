//! Card E803a. `pitwall machine install` and `pitwall machine remove`
//! (CONTRACTS-8.md 5.1 to 5.3, 4.5): the programs for the OS and arch of a
//! machine and their `BUILD`, the renderer of the four service templates,
//! the copy, the steps, and the credential line.
//!
//! The card adds the two unit templates of 5.3,
//! `deploy/pitwall-engine.service.template` and
//! `deploy/pitwall-keeper.service.template`, embedded with `include_str!`
//! beside `machine_ssh::ENGINE_PLIST` and the keeper plist.
//!
//! The token of the credential lives only in the SSH channel, in memory and
//! on standard output (5.2): never in a file, an argument or a log line.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::Duration;

use pitwall_protocol::not_built;

use crate::machine_ssh::{MachineArgs, MachineError, Programs, Target};

/// The keeper LaunchAgent template (5.3).
pub const KEEPER_PLIST: &str = include_str!("../../../deploy/keeper.plist.template");

/// The steps of 5.1, in order: the `name` of their step lines (4.5).
pub const STEPS: [&str; 5] = ["probe", "root", "copy", "install", "credential"];

/// What `pitwall machine install` was given.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct InstallArgs {
    pub machine: MachineArgs,
    /// The machine runs Pitwall already: the required checks of 4.1 rule 9.
    pub update: bool,
    /// `--device-name`: step 5 runs and the credential line is written.
    pub device_name: Option<String>,
    /// `--now`: the script does not wait for running turns (`PW_NOW`).
    pub now: bool,
    /// `--programs <folder>`: the programs are `<folder>/<os>-<arch>/`.
    pub programs: Option<PathBuf>,
}

/// The programs that go to a machine (5.1), checked.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProgramSet {
    pub pitwalld: PathBuf,
    pub pitwall: PathBuf,
    /// Their build: the build of the tool (`pitwall_core::BUILD`).
    pub build: String,
}

/// The two service files of 5.3 for one machine, rendered: plists on a
/// Mac, units on Linux.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Services {
    /// The file name the script copies it from: `engine.plist` or
    /// `engine.service`.
    pub engine_name: String,
    pub engine: String,
    pub keeper_name: String,
    pub keeper: String,
}

/// The label of a service (5.3): `dev.pitwall.engine` and
/// `dev.pitwall.keeper` on a Mac, `pitwall-engine` and `pitwall-keeper` on
/// Linux (the units add `.service`), with `.<suffix>` (Mac) or `-<suffix>`
/// (Linux) for a test install. `keeper` picks the Keeper's.
pub fn label(os: &str, keeper: bool, suffix: &str) -> String {
    let _ = (os, keeper, suffix);
    not_built("E803a")
}

/// Fills `@LABEL@`, `@ROOT@`, `@PORT@` and `@HOME@` of a template (5.3). With
/// `xml`, each value has `&`, `<` and `>` escaped first (a plist). For the
/// same values, a plist is byte for byte what `deploy-host.sh
/// --print-plist` prints.
pub fn render(template: &str, label: &str, root: &str, port: u16, home: &str, xml: bool) -> String {
    let _ = (template, label, root, port, home, xml);
    not_built("E803a")
}

/// The home folder of the machine may go into a service file only when it
/// matches `^/[A-Za-z0-9._/-]+$` (4.1 rule 5). Else `MachineError::Options`
/// with "The home folder of <user> on <name> holds characters that a
/// service file cannot hold." (`user` and `ssh_name` cleaned).
pub fn check_home(home: &str, user: &str, ssh_name: &str) -> Result<(), MachineError> {
    let _ = (home, user, ssh_name);
    not_built("E803a")
}

/// The two service files of `os` (`macos` or `linux`) for `target` and the
/// home folder `home` (checked by `check_home` before).
pub fn render_services(os: &str, target: &Target, home: &str) -> Services {
    let _ = (os, target, home);
    not_built("E803a")
}

/// The programs for a machine of `os` and `arch` (5.1). `tool` is the path
/// of this tool. macOS arm64: `pitwalld` and `pitwall` beside the tool, their
/// build read with `--build` of that `pitwalld`. Linux arm64 and x86_64:
/// `<the app bundle>/Contents/Resources/engines/linux-<arch>/` (the tool is
/// `Contents/Helpers/pitwall`), their build the first line of the file
/// `BUILD` there (a Linux program cannot run on the Mac). `programs`
/// replaces both with `<programs>/<os>-<arch>/` (`macos-arm64`,
/// `linux-arm64`, `linux-x86_64`). A program that is missing, or a build
/// that is not the tool's (`pitwall_core::BUILD`), is
/// `MachineError::Options` with a text that names it.
pub async fn programs_for(tool: &Path, programs: Option<&Path>, os: &str, arch: &str) -> Result<ProgramSet, MachineError> {
    let _ = (tool, programs, os, arch);
    not_built("E803a")
}

/// The credential line of 4.5 from the lines of the script in the mode
/// `token` (5.1 step 5): `device <id>` (a valid ID) and `token <token>` (64
/// lower-case hex characters) are required, else `MachineError::Options`
/// "the token of <name> could not be read" (no part of a line in the text).
/// `name` is the `host_name` of the probe, the URL is
/// `ws://<address>:<port>/v1/socket`.
pub fn credential_line(lines: &[String], name: &str, address: &str, port: u16) -> Result<String, MachineError> {
    let _ = (lines, name, address, port);
    not_built("E803a")
}

/// The install of 5.1 with the programs given: `probe` (`machine::probe_with`;
/// not ready stops), `root` (the script, mode `root`), `copy` (`scp` of the
/// programs and the two service files into `<root>/state/tmp/install/`, once
/// `programs_for` checked them), `install` (the script, mode `install`, with
/// `PW_BUILD` and `PW_NOW`), `credential` (only with `device_name`: the
/// script, mode `token`, then `credential_line`). Each step writes its line
/// `run`, then `ok` or `fail` with its text and command (4.5) to `out`; a
/// step that fails stops the install. Each copy and each run of the script
/// has `MACHINE_STEP_TIMEOUT`. The credential line goes to `out` only; what
/// is for the log of the app goes to `log`, and never holds the token.
/// `true` when every step passed.
pub async fn install_with(
    programs: &Programs,
    tailscale: &[PathBuf],
    tool: &Path,
    args: &InstallArgs,
    out: &mut (dyn Write + Send),
    log: &mut (dyn Write + Send),
) -> bool {
    let _ = (programs, tailscale, tool, args, out, log);
    not_built("E803a")
}

/// `install_with` with `step_wait` in place of `MACHINE_STEP_TIMEOUT` for
/// each copy and each run of the script: `install_with` is this with
/// `MACHINE_STEP_TIMEOUT`, and a test reaches the wait with a short one.
pub async fn install_within(
    programs: &Programs,
    tailscale: &[PathBuf],
    tool: &Path,
    args: &InstallArgs,
    step_wait: Duration,
    out: &mut (dyn Write + Send),
    log: &mut (dyn Write + Send),
) -> bool {
    let _ = (programs, tailscale, tool, args, step_wait, out, log);
    not_built("E803a")
}

/// `pitwall machine install`: `install_with` with `Programs::default()`,
/// `machine::local_tailscale()`, this tool, standard output and standard
/// error. Status 0 when every step passed; 2 for a refused argument (as
/// `machine::probe`); 1 otherwise.
pub async fn install(args: &InstallArgs) -> ExitCode {
    let _ = args;
    not_built("E803a")
}

/// The removal of 4.3 (`remove`) with the programs given: the script in the
/// mode `remove`, within `MACHINE_STEP_TIMEOUT`, one step line `remove` to
/// `out`. The root stays. `true` when it passed.
pub async fn remove_with(programs: &Programs, args: &MachineArgs, out: &mut (dyn Write + Send), log: &mut (dyn Write + Send)) -> bool {
    let _ = (programs, args, out, log);
    not_built("E803a")
}

/// `pitwall machine remove`: `remove_with` with the fixed programs,
/// standard output and standard error. Status as `install`.
pub async fn remove(args: &MachineArgs) -> ExitCode {
    let _ = args;
    not_built("E803a")
}
