//! Card E803a. `bastion machine install` and `bastion machine remove`
//! (CONTRACTS-8.md 5.1 to 5.3, 4.5): the programs for the OS and arch of a
//! machine and their `BUILD`, the renderer of the four service templates,
//! the copy, the steps, and the credential line.
//!
//! The card adds the two unit templates of 5.3,
//! `deploy/bastion-engine.service.template` and
//! `deploy/bastion-keeper.service.template`, embedded with `include_str!`
//! beside `machine_ssh::ENGINE_PLIST` and the keeper plist.
//!
//! The token of the credential lives only in the SSH channel, in memory and
//! on standard output (5.2): never in a file, an argument or a log line.

use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::process::{ExitCode, Stdio};
use std::time::Duration;

use bastion_core::BUILD;
use bastion_core::limits::{MACHINE_STEP_TIMEOUT, TOOL_TIMEOUT};
use bastion_net::pairing::check_device_name;
use bastion_protocol::ids::{is_valid_id, new_id};
use serde::Serialize;

use crate::machine::{CheckLine, NOT_CHECKED, Probed, clean, evaluate, local_tailscale, probe_with};
use crate::machine_ssh::{
    ENGINE_PLIST, MachineArgs, MachineError, Mode, Programs, SCRIPT, ScriptRun, Target, Values, assignments, check_root, copy, job_path,
    run_script, target,
};

/// The keeper LaunchAgent template (5.3).
pub const KEEPER_PLIST: &str = include_str!("../../../deploy/keeper.plist.template");

/// The steps of 5.1, in order: the `name` of their step lines (4.5).
pub const STEPS: [&str; 5] = ["probe", "root", "copy", "install", "credential"];

/// The two systemd units of 5.3.
const ENGINE_UNIT: &str = include_str!("../../../deploy/bastion-engine.service.template");
const KEEPER_UNIT: &str = include_str!("../../../deploy/bastion-keeper.service.template");

/// What `bastion machine install` was given.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct InstallArgs {
    pub machine: MachineArgs,
    /// The machine runs Bastion already: the required checks of 4.1 rule 9.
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
    pub bastiond: PathBuf,
    pub bastion: PathBuf,
    /// Their build: the build of the tool (`bastion_core::BUILD`).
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

/// The label of a service (5.3): `com.marclamy.bastion.engine` and
/// `com.marclamy.bastion.keeper` on a Mac, `bastion-engine` and `bastion-keeper` on
/// Linux (the units add `.service`), with `.<suffix>` (Mac) or `-<suffix>`
/// (Linux) for a test install. `keeper` picks the Keeper's.
pub fn label(os: &str, keeper: bool, suffix: &str) -> String {
    let role = if keeper { "keeper" } else { "engine" };
    let (base, separator) = if os == "macos" {
        (format!("com.marclamy.bastion.{role}"), '.')
    } else {
        (format!("bastion-{role}"), '-')
    };
    if suffix.is_empty() {
        base
    } else {
        format!("{base}{separator}{suffix}")
    }
}

/// Fills `@LABEL@`, `@ROOT@`, `@PORT@` and `@HOME@` of a template (5.3). With
/// `xml`, each value has `&`, `<` and `>` escaped first (a plist). For the
/// same values, a plist is byte for byte what `deploy-host.sh
/// --print-plist` prints.
pub fn render(template: &str, label: &str, root: &str, port: u16, home: &str, xml: bool) -> String {
    let value = |text: &str| {
        if xml {
            text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
        } else {
            text.to_string()
        }
    };
    // One field after the other, in the order of the `sed` of `deploy-host.sh`.
    template
        .replace("@LABEL@", &value(label))
        .replace("@ROOT@", &value(root))
        .replace("@PORT@", &port.to_string())
        .replace("@HOME@", &value(home))
}

/// The home folder of the machine may go into a service file only when it
/// matches `^/[A-Za-z0-9._/-]+$` (4.1 rule 5). Else `MachineError::Options`
/// with "The home folder of <user> on <name> holds characters that a
/// service file cannot hold." (`user` and `ssh_name` cleaned).
pub fn check_home(home: &str, user: &str, ssh_name: &str) -> Result<(), MachineError> {
    // The rule of a root (4.1 rule 8) is this same pattern; only the text differs.
    check_root(home).map_err(|_| {
        MachineError::Options(format!(
            "The home folder of {} on {} holds characters that a service file cannot hold.",
            shown_user(user),
            clean(ssh_name)
        ))
    })
}

/// The two service files of `os` (`macos` or `linux`) for `target` and the
/// home folder `home` (checked by `check_home` before).
pub fn render_services(os: &str, target: &Target, home: &str) -> Services {
    let mac = os == "macos";
    let (engine, keeper, kind) = if mac {
        (ENGINE_PLIST, KEEPER_PLIST, "plist")
    } else {
        (ENGINE_UNIT, KEEPER_UNIT, "service")
    };
    let fill = |template: &str, keeper: bool| render(template, &label(os, keeper, &target.suffix), &target.root, target.port, home, mac);
    Services {
        engine_name: format!("engine.{kind}"),
        engine: fill(engine, false),
        keeper_name: format!("keeper.{kind}"),
        keeper: fill(keeper, true),
    }
}

/// The programs for a machine of `os` and `arch` (5.1). `tool` is the path
/// of this tool. macOS arm64: `bastiond` and `bastion` beside the tool, their
/// build read with `--build` of that `bastiond`. Linux arm64 and x86_64:
/// `<the app bundle>/Contents/Resources/engines/linux-<arch>/` (the tool is
/// `Contents/Helpers/bastion`), their build the first line of the file
/// `BUILD` there (a Linux program cannot run on the Mac). `programs`
/// replaces both with `<programs>/<os>-<arch>/` (`macos-arm64`,
/// `linux-arm64`, `linux-x86_64`). A program that is missing, or a build
/// that is not the tool's (`bastion_core::BUILD`), is
/// `MachineError::Options` with a text that names it.
pub async fn programs_for(tool: &Path, programs: Option<&Path>, os: &str, arch: &str) -> Result<ProgramSet, MachineError> {
    // The folders of the tool, never the working directory: a relative tool
    // path has none.
    let helpers = Some(tool).filter(|tool| tool.is_absolute()).and_then(Path::parent);
    let unknown = || MachineError::Options(format!("The folder of this tool ({}) is not known.", tool.display()));
    let folder = match (os, arch, programs) {
        ("macos", "arm64", Some(given)) | ("linux", "arm64" | "x86_64", Some(given)) => given.join(format!("{os}-{arch}")),
        ("macos", "arm64", None) => helpers.ok_or_else(unknown)?.to_path_buf(),
        ("linux", "arm64" | "x86_64", None) => helpers
            .and_then(Path::parent)
            .ok_or_else(unknown)?
            .join(format!("Resources/engines/linux-{arch}")),
        _ => return Err(MachineError::Options(format!("Bastion has no programs for {os} {arch}."))),
    };
    if !tokio::fs::metadata(&folder).await.is_ok_and(|meta| meta.is_dir()) {
        return Err(MachineError::Options(format!(
            "The programs for {os} {arch} are not found: {} is not a folder.",
            folder.display()
        )));
    }
    let (bastiond, bastion) = (folder.join("bastiond"), folder.join("bastion"));
    for program in [&bastiond, &bastion] {
        match tokio::fs::metadata(program).await {
            Ok(meta) if meta.is_file() => {}
            Ok(_) => return Err(MachineError::Options(format!("{} is not a program.", program.display()))),
            Err(error) => return Err(MachineError::Options(format!("{} is missing: {error}.", program.display()))),
        }
    }
    let (build, from) = if os == "macos" {
        (build_of(&bastiond).await?, bastiond.clone())
    } else {
        let file = folder.join("BUILD");
        match tokio::fs::read_to_string(&file).await {
            Ok(text) => (first_line(&text), file),
            Err(error) => return Err(MachineError::Options(format!("{} cannot be read: {error}.", file.display()))),
        }
    };
    if build != BUILD {
        return Err(MachineError::Options(format!(
            "{} gives the build {build:?}, not {BUILD:?}, the build of this tool.",
            from.display()
        )));
    }
    Ok(ProgramSet { bastiond, bastion, build })
}

/// The credential line of 4.5 from the lines of the script in the mode
/// `token` (5.1 step 5): `device <id>` (a valid ID) and `token <token>` (64
/// lower-case hex characters) are required, else `MachineError::Options`
/// "the token of <name> could not be read" (no part of a line in the text).
/// `name` is the `host_name` of the probe, the URL is
/// `ws://<address>:<port>/v1/socket`.
pub fn credential_line(lines: &[String], name: &str, address: &str, port: u16) -> Result<String, MachineError> {
    // A later line wins: what a login file of the machine prints comes first.
    let said = |word: &str| lines.iter().rev().find_map(|line| line.strip_prefix(word)?.strip_prefix(' '));
    let device_id = said("device").filter(|id| is_valid_id(id));
    let token = said("token").filter(|token| token.len() == 64 && token.bytes().all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f')));
    let (Some(device_id), Some(token)) = (device_id, token) else {
        return Err(MachineError::Options(format!("the token of {name} could not be read")));
    };
    let line = CredentialJson {
        kind: "credential",
        name,
        url: &format!("ws://{address}:{port}/v1/socket"),
        device_id,
        token,
    };
    serde_json::to_string(&line).map_err(|error| MachineError::Io {
        what: "write the credential line",
        source: io::Error::other(error),
    })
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
    install_within(programs, tailscale, tool, args, MACHINE_STEP_TIMEOUT, out, log).await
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
    let target = match checked(args) {
        Ok(target) => target,
        Err(error) => {
            say(log, &format!("bastion: {error}"));
            return false;
        }
    };
    let run = |mode, values| ScriptStep {
        programs,
        target: &target,
        mode,
        values,
        wait: step_wait,
    };
    // What the probe found: the steps after it are for that machine.
    let mut found = (Probed::default(), String::new());
    let mut credential = None;
    for step in STEPS {
        if step == "credential" && args.device_name.is_none() {
            continue;
        }
        if !write_line(out, log, &step_line(step, "run", &Failed::default())) {
            return false;
        }
        let (probed, job_path) = &found;
        let values = Values {
            job_path: job_path.clone(),
            ..Values::default()
        };
        let user = shown_user(&probed.user);
        let done = match step {
            "probe" => probe_step(programs, tailscale, args, &target, out, log)
                .await
                .map(|probe| found = probe),
            "root" => run(Mode::Root, values).go(&user, log).await.map(drop),
            "copy" => copy_step(programs, tool, args, &target, probed, step_wait, log).await,
            "install" => {
                let values = Values {
                    build: BUILD.to_string(),
                    now: args.now,
                    ..values
                };
                run(Mode::Install, values).go(&user, log).await.map(drop)
            }
            _ => {
                let values = Values {
                    name: args.device_name.clone().unwrap_or_default(),
                    ..values
                };
                let lines = run(Mode::Token, values).go(&user, log).await.map(|run| run.lines);
                lines.and_then(|lines| {
                    credential_line(&lines, &probed.end.host_name, &probed.end.address, target.port)
                        .map(|line| credential = Some(line))
                        .map_err(|error| {
                            say(log, &format!("bastion: {error}"));
                            fail_text(Some("token"), &target, &user)
                        })
                })
            }
        };
        let (state, failed) = match done {
            Ok(()) => ("ok", Failed::default()),
            Err(failed) => ("fail", failed),
        };
        if !write_line(out, log, &step_line(step, state, &failed)) || state == "fail" {
            return false;
        }
    }
    credential.is_none_or(|line| write_line(out, log, &line))
}

/// `bastion machine install`: `install_with` with `Programs::default()`,
/// `machine::local_tailscale()`, this tool, standard output and standard
/// error. Status 0 when every step passed; 2 for a refused argument (as
/// `machine::probe`); 1 otherwise.
pub async fn install(args: &InstallArgs) -> ExitCode {
    let mut log = io::stderr();
    if let Err(error) = checked(args) {
        say(&mut log, &format!("bastion: {error}"));
        return ExitCode::from(2);
    }
    let tool = match std::env::current_exe() {
        Ok(tool) => tool,
        Err(error) => {
            say(&mut log, &format!("bastion: the path of this tool is not known: {error}"));
            return ExitCode::FAILURE;
        }
    };
    let mut out = io::stdout();
    if install_with(&Programs::default(), &local_tailscale(), &tool, args, &mut out, &mut log).await {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

/// The removal of 4.3 (`remove`) with the programs given: the script in the
/// mode `remove`, within `MACHINE_STEP_TIMEOUT`, one step line `remove` to
/// `out`. The root stays. `true` when it passed.
pub async fn remove_with(programs: &Programs, args: &MachineArgs, out: &mut (dyn Write + Send), log: &mut (dyn Write + Send)) -> bool {
    one_step(programs, args, Mode::Remove, false, out, log).await
}

/// `bastion machine remove`: `remove_with` with the fixed programs,
/// standard output and standard error. Status as `install`.
pub async fn remove(args: &MachineArgs) -> ExitCode {
    one_step_status(args, Mode::Remove, false).await
}

/// The way back of 5.6 (`back`) with the programs given: the script in the
/// mode `back` with `PW_NOW` for `now`, within `MACHINE_STEP_TIMEOUT`, one
/// step line `back` to `out`. On the machine the previous engine and the one
/// of now trade places after the wait for turns, and the engine starts again
/// and must answer `doctor` with a Keeper. No previous engine fails with
/// "There is no previous engine on <name> to go back to." `true` when it
/// passed.
pub async fn back_with(
    programs: &Programs,
    args: &MachineArgs,
    now: bool,
    out: &mut (dyn Write + Send),
    log: &mut (dyn Write + Send),
) -> bool {
    one_step(programs, args, Mode::Back, now, out, log).await
}

/// `bastion machine back`: `back_with` with the fixed programs, standard
/// output and standard error. Status as `install`.
pub async fn back(args: &MachineArgs, now: bool) -> ExitCode {
    one_step_status(args, Mode::Back, now).await
}

/// `remove` or `back`: a refused argument is status 2, a failed step 1.
async fn one_step_status(args: &MachineArgs, mode: Mode, now: bool) -> ExitCode {
    let mut log = io::stderr();
    if let Err(error) = target(args) {
        say(&mut log, &format!("bastion: {error}"));
        return ExitCode::from(2);
    }
    if one_step(&Programs::default(), args, mode, now, &mut io::stdout(), &mut log).await {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

/// One run of the script in `mode` as one step, named as the mode, with no
/// probe before it: `remove` and `back`.
async fn one_step(
    programs: &Programs,
    args: &MachineArgs,
    mode: Mode,
    now: bool,
    out: &mut (dyn Write + Send),
    log: &mut (dyn Write + Send),
) -> bool {
    let name = mode.as_str();
    let target = match target(args) {
        Ok(target) => target,
        Err(error) => {
            say(log, &format!("bastion: {error}"));
            return false;
        }
    };
    if !write_line(out, log, &step_line(name, "run", &Failed::default())) {
        return false;
    }
    // With no probe the OS is not known: the PATH of the macOS template, as
    // the probe's (4.2). It holds every folder of the Linux one.
    let done = match job_path_of("macos") {
        Ok(job_path) => {
            let step = ScriptStep {
                programs,
                target: &target,
                mode,
                values: Values {
                    job_path,
                    now,
                    ..Values::default()
                },
                wait: MACHINE_STEP_TIMEOUT,
            };
            step.go(&shown_user(""), log).await.map(drop)
        }
        Err(failed) => Err(failed),
    };
    match done {
        Ok(()) => write_line(out, log, &step_line(name, "ok", &Failed::default())),
        Err(failed) => {
            write_line(out, log, &step_line(name, "fail", &failed));
            false
        }
    }
}

/// Why a step failed, as its line shows it: the text for people and the one
/// command (4.5). The cause goes to the log where it happened.
#[derive(Debug, Default)]
struct Failed {
    text: String,
    command: String,
}

impl Failed {
    fn text(text: String) -> Failed {
        Failed {
            text,
            command: String::new(),
        }
    }
}

// The fields in the order of 4.5: `serde_json::Map` would sort the keys.
#[derive(Serialize)]
struct StepJson<'a> {
    kind: &'static str,
    name: &'a str,
    state: &'a str,
    text: &'a str,
    command: &'a str,
}

#[derive(Serialize)]
struct CredentialJson<'a> {
    kind: &'static str,
    name: &'a str,
    url: &'a str,
    device_id: &'a str,
    token: &'a str,
}

/// The target of the arguments, and the device name by the name rule
/// (CONTRACTS-7.md 1; it refuses a line end and a NUL too, 4.2): checked
/// before anything runs.
fn checked(args: &InstallArgs) -> Result<Target, MachineError> {
    let target = target(&args.machine)?;
    if let Some(name) = &args.device_name {
        check_device_name(name).map_err(|text| MachineError::Options(format!("the device name is refused: {text}")))?;
    }
    Ok(target)
}

/// Step 1: the probe of 4.4, its check lines on `out`, then what the steps
/// after it need: a ready machine, a home folder that may go into a service
/// file, and the PATH of the engine template of its OS (`PW_PATH`, 4.2).
async fn probe_step(
    programs: &Programs,
    tailscale: &[PathBuf],
    args: &InstallArgs,
    target: &Target,
    out: &mut (dyn Write + Send),
    log: &mut (dyn Write + Send),
) -> Result<(Probed, String), Failed> {
    let mut probed = match probe_with(programs, tailscale, &args.machine, args.update).await {
        Ok(probed) => probed,
        Err(error @ (MachineError::Timeout(..) | MachineError::Io { .. })) => {
            say(log, &format!("bastion: the probe of {}: {error}", target.ssh_name));
            not_answered(target, args.update)
        }
        Err(error) => {
            say(log, &format!("bastion: the probe of {}: {error}", target.ssh_name));
            return Err(Failed::text(error.to_string()));
        }
    };
    // The URL of the credential is the address of the tailnet rule: with
    // `--update` too, it is required then.
    if args.device_name.is_some() {
        for check in probed.checks.iter_mut().filter(|check| check.name == "tailnet") {
            check.required = true;
        }
    }
    for check in &probed.checks {
        write_line(out, log, &check.json());
    }
    let failing: Vec<&CheckLine> = probed.checks.iter().filter(|check| !check.ok && check.required).collect();
    if !failing.is_empty() {
        say(log, &format!("bastion: {} is not ready", target.ssh_name));
        // Each text once: when SSH fails, every other check says "Not checked".
        let mut texts: Vec<&str> = Vec::new();
        for check in &failing {
            if !texts.contains(&check.text.as_str()) {
                texts.push(&check.text);
            }
        }
        let command = failing
            .iter()
            .map(|check| check.command.as_str())
            .find(|command| !command.is_empty());
        return Err(Failed {
            text: texts.join(" "),
            command: command.unwrap_or_default().to_string(),
        });
    }
    check_home(&probed.home, &probed.user, &target.ssh_name).map_err(|error| Failed::text(error.to_string()))?;
    let job_path = job_path_of(&probed.end.os)?;
    Ok((probed, job_path))
}

/// The lines of 4.4 "When SSH fails" for a probe that did not end (its
/// wait, or ssh did not start), as `machine probe` prints them: the check
/// `ssh` fails with its text, every other check is not checked.
fn not_answered(target: &Target, update: bool) -> Probed {
    let mut probed = evaluate(target, &ScriptRun::default(), None, update);
    for check in probed.checks.iter_mut().filter(|check| check.name != "ssh") {
        *check = CheckLine {
            name: std::mem::take(&mut check.name),
            ok: false,
            required: check.required,
            text: NOT_CHECKED.to_string(),
            ..CheckLine::default()
        };
    }
    probed
}

/// Step 3: the programs checked, the two service files rendered into a temp
/// folder of the client, one `scp` of the four, the folder removed.
async fn copy_step(
    programs: &Programs,
    tool: &Path,
    args: &InstallArgs,
    target: &Target,
    probed: &Probed,
    wait: Duration,
    log: &mut (dyn Write + Send),
) -> Result<(), Failed> {
    let set = programs_for(tool, args.programs.as_deref(), &probed.end.os, &probed.end.arch)
        .await
        .map_err(|error| {
            say(log, &format!("bastion: {error}"));
            Failed::text(error.to_string())
        })?;
    let services = render_services(&probed.end.os, target, &probed.home);
    let folder = std::env::temp_dir().join(format!("bastion-install-{}", new_id()));
    let copied = async {
        let cause = |what| move |source| MachineError::Io { what, source };
        tokio::fs::DirBuilder::new()
            .mode(0o700)
            .create(&folder)
            .await
            .map_err(cause("make a temp folder"))?;
        let (engine, keeper) = (folder.join(&services.engine_name), folder.join(&services.keeper_name));
        tokio::fs::write(&engine, &services.engine)
            .await
            .map_err(cause("write a service file"))?;
        tokio::fs::write(&keeper, &services.keeper)
            .await
            .map_err(cause("write a service file"))?;
        let files = [set.bastiond, set.bastion, engine, keeper];
        copy(programs, target, &files, &format!("{}/state/tmp/install", target.root), wait).await
    }
    .await;
    if let Err(error) = tokio::fs::remove_dir_all(&folder).await
        && error.kind() != io::ErrorKind::NotFound
    {
        say(log, &format!("bastion: {} could not be removed: {error}", folder.display()));
    }
    match copied {
        Ok(true) => Ok(()),
        Ok(false) => {
            say(log, "bastion: scp failed");
            Err(Failed::text(format!("The copy to {} failed.", target.ssh_name)))
        }
        Err(error) => {
            say(log, &format!("bastion: the copy: {error}"));
            Err(Failed::text(format!("The copy to {} failed.", target.ssh_name)))
        }
    }
}

/// One run of the script in a mode (4.3), the one way every step runs it.
struct ScriptStep<'a> {
    programs: &'a Programs,
    target: &'a Target,
    mode: Mode,
    values: Values,
    wait: Duration,
}

impl ScriptStep<'_> {
    /// The assignments, then the script, within the wait. It passed when ssh
    /// ended with 0, nothing was cut and the last line is `end ok`; else its
    /// last `fail <word>` becomes the text of 5.1 (`user`, cleaned, for the
    /// texts that name the user). Its lines are never logged: the mode token
    /// prints the token.
    async fn go(self, user: &str, log: &mut (dyn Write + Send)) -> Result<ScriptRun, Failed> {
        let (target, mode) = (self.target, self.mode.as_str());
        let mut input = assignments(self.mode, target, &self.values)
            .map_err(|error| {
                say(log, &format!("bastion: {error}"));
                Failed::text(error.to_string())
            })?
            .into_bytes();
        input.extend_from_slice(SCRIPT.as_bytes());
        let run = match run_script(self.programs, target, &input, self.wait).await {
            Ok(run) => run,
            Err(error) => {
                say(log, &format!("bastion: the mode {mode} on {}: {error}", target.ssh_name));
                return Err(match error {
                    MachineError::Timeout(_, wait) => Failed::text(format!(
                        "{} did not finish this step in {} seconds.",
                        target.ssh_name,
                        wait.as_secs()
                    )),
                    _ => cannot_reach(&target.ssh_name),
                });
            }
        };
        if run.status == Some(0) && !run.cut && run.lines.last().is_some_and(|line| line == "end ok") {
            return Ok(run);
        }
        say(
            log,
            &format!(
                "bastion: the mode {mode} on {} failed: status {:?}, output cut {}",
                target.ssh_name, run.status, run.cut
            ),
        );
        let word = run.lines.iter().rev().find_map(|line| line.strip_prefix("fail "));
        Err(match word {
            None if run.status == Some(SSH_OWN_FAILURE) => cannot_reach(&target.ssh_name),
            Some(word) if self.mode == Mode::Back => back_text(word, target, user),
            word => fail_text(word, target, user),
        })
    }
}

/// The exit status of ssh for its own errors (`man ssh`).
const SSH_OWN_FAILURE: i32 = 255;

/// The text of 5.1 for a word that the script printed after `fail`, never
/// the word itself; `None` or a word the script does not print has a text
/// of its own.
fn fail_text(word: Option<&str>, target: &Target, user: &str) -> Failed {
    let (name, root) = (&target.ssh_name, &target.root);
    let (text, command) = match word {
        // The command of the check root (4.4); none for a test root, which is
        // often under /tmp, where a link or another user's folder can be planted.
        Some("root_sudo") => (
            format!("{root} is missing, and sudo needs a password."),
            if target.test {
                String::new()
            } else {
                format!("sudo mkdir -p {root} && sudo chown $USER {root}")
            },
        ),
        // No command: 5.1 gives none, and `chown` follows a link.
        Some("root_owner") => (format!("{root} belongs to another user."), String::new()),
        Some("folders") => (format!("The folders of {root} could not be made on {name}."), String::new()),
        Some("program") => (format!("The programs could not be put into {root}/bin on {name}."), String::new()),
        Some("build") => (
            format!("The programs copied to {name} do not give the build {BUILD}."),
            String::new(),
        ),
        Some("codesign") => (format!("The programs could not be signed on {name}."), String::new()),
        Some("turns") => (
            format!("A chat of {name} still runs a turn. Install again with --now to stop it."),
            String::new(),
        ),
        Some("linger") => (
            format!("The services of {user} would stop when {user} logs out of {name}."),
            "sudo loginctl enable-linger $USER".to_string(),
        ),
        Some("service") => (format!("The services of Bastion could not be started on {name}."), String::new()),
        Some("engine") => (format!("The new engine on {name} did not answer."), String::new()),
        Some("keeper") => (format!("The new engine on {name} has no Keeper."), String::new()),
        Some("token") => (format!("Bastion could not get a device token from {name}."), String::new()),
        _ => (format!("The script of Bastion failed on {name}."), String::new()),
    };
    Failed { text, command }
}

/// The text of 5.6 for a word of the mode `back`: its own for the words
/// whose text of 5.1 names the install, else the text of 5.1.
fn back_text(word: &str, target: &Target, user: &str) -> Failed {
    let name = &target.ssh_name;
    let text = match word {
        "no_previous" => format!("There is no previous engine on {name} to go back to."),
        "turns" => format!("A chat of {name} still runs a turn. Go back again with --now to stop it."),
        "engine" => format!("The previous engine on {name} did not answer. Go back again to return to the engine it replaced."),
        "keeper" => format!("The previous engine on {name} has no Keeper."),
        _ => return fail_text(Some(word), target, user),
    };
    Failed::text(text)
}

/// The check `ssh` of 4.4: ssh did not start, or did not reach the machine.
fn cannot_reach(name: &str) -> Failed {
    Failed {
        text: format!("Bastion cannot reach {name} with SSH. `ssh {name}` must work in a terminal with a key, with no password."),
        command: format!("ssh {name} true"),
    }
}

/// `PW_PATH` (4.2): the PATH of the engine template of the OS.
fn job_path_of(os: &str) -> Result<String, Failed> {
    let template = if os == "macos" { ENGINE_PLIST } else { ENGINE_UNIT };
    job_path(template).ok_or_else(|| Failed::text("The service template of Bastion has no PATH.".to_string()))
}

/// A user of the machine as a text shows it (4.1 rule 5).
fn shown_user(user: &str) -> String {
    match clean(user) {
        user if user.is_empty() => "the user".to_string(),
        user => user,
    }
}

/// The build that `bastiond --build` prints, within `TOOL_TIMEOUT`.
async fn build_of(bastiond: &Path) -> Result<String, MachineError> {
    let run = tokio::process::Command::new(bastiond)
        .arg("--build")
        .stdin(Stdio::null())
        .kill_on_drop(true)
        .output();
    match tokio::time::timeout(TOOL_TIMEOUT, run).await {
        Ok(Ok(output)) if output.status.success() => Ok(first_line(&String::from_utf8_lossy(&output.stdout))),
        Ok(Ok(output)) => Err(MachineError::Options(format!(
            "{} --build failed: {}.",
            bastiond.display(),
            output.status
        ))),
        Ok(Err(source)) => Err(MachineError::Io {
            what: "run bastiond --build",
            source,
        }),
        Err(_) => Err(MachineError::Timeout("bastiond --build", TOOL_TIMEOUT)),
    }
}

/// The first line of a text, with no `\n` or `\r\n`.
fn first_line(text: &str) -> String {
    text.lines().next().unwrap_or_default().to_string()
}

fn step_line(name: &str, state: &str, failed: &Failed) -> String {
    let line = StepJson {
        kind: "step",
        name,
        state,
        text: &failed.text,
        command: &failed.command,
    };
    serde_json::to_string(&line).unwrap_or_else(|error| {
        // Text always serializes: this is never reached.
        tracing::error!(%error, "a step line could not be written");
        String::new()
    })
}

/// One JSON line on `out`. `false` when it could not be written: nobody
/// reads the install any more, so it stops.
fn write_line(out: &mut (dyn Write + Send), log: &mut (dyn Write + Send), line: &str) -> bool {
    match writeln!(out, "{line}").and_then(|()| out.flush()) {
        Ok(()) => true,
        Err(error) => {
            say(log, &format!("bastion: a line could not be written: {error}"));
            false
        }
    }
}

/// One line for the log of the app.
fn say(log: &mut (dyn Write + Send), line: &str) {
    if let Err(error) = writeln!(log, "{}", line.replace('\n', " ")) {
        tracing::warn!(%error, "the log could not be written");
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;

    use bastion_core::limits::PORT_STABLE;

    use super::*;

    const TOKEN: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    fn temp() -> tempfile::TempDir {
        tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir")
    }

    fn script(path: &Path, body: &str) {
        std::fs::create_dir_all(path.parent().expect("a folder")).expect("folder");
        std::fs::write(path, format!("#!/bin/sh\n{body}\n")).expect("write");
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).expect("mode");
    }

    #[test]
    fn e803a_render_escapes_each_alone() {
        for (raw, escaped) in [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;")] {
            let root = format!("/opt/a{raw}b");
            let plist = render(ENGINE_PLIST, "com.marclamy.bastion.engine", &root, 7433, "/Users/marc", true);
            assert!(plist.contains(&format!("<string>/opt/a{escaped}b/bin/bastiond</string>")), "{raw}");
            assert!(!plist.contains(&root), "{raw}");
        }
        // A unit escapes none of them.
        let unit = render(ENGINE_UNIT, "bastion-engine", "/opt/a&b<c>", 7433, "/home/m&<>", false);
        assert!(unit.contains("ExecStart=/opt/a&b<c>/bin/bastiond --role host --root /opt/a&b<c> --port 7433"));
        assert!(unit.contains("WorkingDirectory=/home/m&<>"));
        assert!(!unit.contains("&amp;") && !unit.contains("&lt;") && !unit.contains("&gt;"));
    }

    #[test]
    fn e803a_label_both_oses() {
        assert_eq!(label("macos", false, ""), "com.marclamy.bastion.engine");
        assert_eq!(label("macos", true, ""), "com.marclamy.bastion.keeper");
        assert_eq!(label("macos", false, "x1"), "com.marclamy.bastion.engine.x1");
        assert_eq!(label("macos", true, "x1"), "com.marclamy.bastion.keeper.x1");
        assert_eq!(label("linux", false, ""), "bastion-engine");
        assert_eq!(label("linux", true, ""), "bastion-keeper");
        assert_eq!(label("linux", false, "x1"), "bastion-engine-x1");
        assert_eq!(label("linux", true, "x1"), "bastion-keeper-x1");
    }

    #[test]
    fn e803a_credential_line_other_order() {
        let id = new_id();
        let lines = [format!("token {TOKEN}"), "end ok".to_string(), format!("device {id}")];
        let line = credential_line(&lines, "box", "100.64.0.9", 48100).expect("a line");
        let json: serde_json::Value = serde_json::from_str(&line).expect("JSON");
        assert_eq!(json["device_id"], id.as_str());
        assert_eq!(json["token"], TOKEN);
        assert_eq!(json["url"], "ws://100.64.0.9:48100/v1/socket");
    }

    #[tokio::test]
    async fn e803a_build_file_line_ends() {
        let dir = temp();
        let folder = dir.path().join("linux-x86_64");
        script(&folder.join("bastiond"), "exit 1");
        script(&folder.join("bastion"), "exit 1");
        for text in [BUILD.to_string(), format!("{BUILD}\r\nmore\r\n")] {
            std::fs::write(folder.join("BUILD"), &text).expect("write BUILD");
            let set = programs_for(Path::new("/nowhere/bastion"), Some(dir.path()), "linux", "x86_64")
                .await
                .expect("the programs");
            assert_eq!(set.build, BUILD, "{text:?}");
        }
    }

    /// What the script prints in the mode probe on a Mac `mac-box` that
    /// passes every check.
    fn mac_probe() -> Vec<String> {
        let machine = serde_json::json!({"BackendState": "Running",
            "Self": {"HostName": "mac-box", "UserID": 42, "TailscaleIPs": ["100.64.0.9"]}});
        [
            "os macos",
            "arch arm64",
            "user marc",
            "home /Users/marc",
            "disk_kib 52428800",
            "root mine",
            "sudo no",
            &format!("tailscale {machine}"),
            "tool git git version 2.39.5 (Apple Git-154)",
            "tool gh gh version 2.45.0 (2024-03-04)",
            "desktop yes",
            "icloud 0 0",
            "engine none",
        ]
        .map(str::to_string)
        .to_vec()
    }

    /// A fake Mac in `<dir>/fake`: its ssh prints `probe` in the mode probe,
    /// then `end ok` in every mode, and keeps its input as `stdin-<mode>`;
    /// its scp keeps each file in `copied/`; the client's tailscale sees it.
    /// The answer: the programs, the client's tailscale, and the arguments
    /// of an install of `mac-box` with programs of the Mac.
    fn fake_mac(dir: &Path, probe: &[String]) -> (Programs, PathBuf, InstallArgs) {
        let fake = dir.join("fake");
        let text = fake.to_str().expect("utf-8");
        let client = serde_json::json!({"Self": {"UserID": 42, "TailscaleIPs": ["100.64.0.1"]},
            "Peer": {"k": {"UserID": 42, "TailscaleIPs": ["100.64.0.9"]}}});
        std::fs::create_dir_all(&fake).expect("folder");
        std::fs::write(fake.join("client.json"), client.to_string()).expect("write");
        std::fs::write(fake.join("probe"), format!("{}\n", probe.join("\n"))).expect("write");
        let ssh = fake.join("ssh");
        script(
            &ssh,
            &format!(
                "cat > '{text}/stdin'\nmode=$(sed -n \"s/^PW_MODE='\\(.*\\)'\\$/\\1/p\" '{text}/stdin')\n\
                 mv '{text}/stdin' \"{text}/stdin-$mode\"\nif [ \"$mode\" = probe ]; then cat '{text}/probe'; fi\necho 'end ok'"
            ),
        );
        let scp = fake.join("scp");
        script(
            &scp,
            &format!("mkdir -p '{text}/copied'\nfor arg in \"$@\"; do if [ -f \"$arg\" ]; then cp \"$arg\" '{text}/copied/'; fi; done"),
        );
        let tailscale = fake.join("tailscale");
        script(&tailscale, &format!("cat '{text}/client.json'"));
        let programs = dir.join("programs");
        script(&programs.join("macos-arm64/bastiond"), &format!("printf '%s\\n' '{BUILD}'"));
        script(&programs.join("macos-arm64/bastion"), "exit 0");
        let args = InstallArgs {
            machine: MachineArgs {
                ssh_name: "mac-box".into(),
                ..MachineArgs::default()
            },
            programs: Some(programs),
            ..InstallArgs::default()
        };
        (Programs { ssh, scp }, tailscale, args)
    }

    /// An install: whether it passed, and the JSON lines it wrote.
    async fn run_install(programs: &Programs, tailscale: &Path, dir: &Path, args: &InstallArgs) -> (bool, Vec<serde_json::Value>) {
        let (mut out, mut log) = (Vec::new(), Vec::new());
        let passed = install_with(programs, &[tailscale.to_path_buf()], &dir.join("bastion"), args, &mut out, &mut log).await;
        let lines = String::from_utf8_lossy(&out)
            .lines()
            .map(|line| serde_json::from_str(line).expect("a JSON line"))
            .collect();
        (passed, lines)
    }

    fn checks_and_steps(lines: &[serde_json::Value]) -> (Vec<&serde_json::Value>, Vec<&serde_json::Value>) {
        (
            lines.iter().filter(|line| line["kind"] == "check").collect(),
            lines.iter().filter(|line| line["kind"] == "step").collect(),
        )
    }

    /// A probe on a Mac whose home folder is `/Users/marc`: the copy takes
    /// the two plists rendered for that home, and `PW_PATH` is the plist's.
    #[tokio::test]
    async fn e803a_mac_probe_renders_plists() {
        let dir = temp();
        let (programs, tailscale, args) = fake_mac(dir.path(), &mac_probe());
        let (passed, lines) = run_install(&programs, &tailscale, dir.path(), &args).await;
        assert!(passed, "{lines:?}");
        let fake = dir.path().join("fake");
        let copied = |name: &str| std::fs::read_to_string(fake.join("copied").join(name)).ok();
        let engine = copied("engine.plist").expect("engine.plist");
        assert_eq!(
            engine,
            render(
                ENGINE_PLIST,
                "com.marclamy.bastion.engine",
                "/opt/bastion",
                PORT_STABLE,
                "/Users/marc",
                true
            )
        );
        assert!(engine.contains("<string>/Users/marc</string>"));
        assert_eq!(
            copied("keeper.plist"),
            Some(render(
                KEEPER_PLIST,
                "com.marclamy.bastion.keeper",
                "/opt/bastion",
                PORT_STABLE,
                "/Users/marc",
                true
            ))
        );
        assert_eq!(copied("engine.service"), None);
        let root = std::fs::read_to_string(fake.join("stdin-root")).expect("the run of root");
        let path = job_path(ENGINE_PLIST).expect("the PATH of the plist");
        assert!(root.lines().any(|line| line == format!("PW_PATH='{path}'")), "{root:.600}");
    }

    /// 4.4 "When SSH fails": ssh's own failure (255), and an ssh that does
    /// not start, both print the check lines with every check but `ssh` not
    /// checked; the step says "Not checked" once.
    #[tokio::test]
    async fn e803a_ssh_fails_not_checked_once() {
        let dir = temp();
        let (mut programs, tailscale, args) = fake_mac(dir.path(), &mac_probe());
        let own_failure = dir.path().join("ssh-255");
        script(&own_failure, "cat > /dev/null\nexit 255");
        for ssh in [own_failure, dir.path().join("no-ssh")] {
            programs.ssh = ssh;
            let (passed, lines) = run_install(&programs, &tailscale, dir.path(), &args).await;
            assert!(!passed);
            let (checks, steps) = checks_and_steps(&lines);
            assert_eq!(checks.first().map(|check| &check["name"]), Some(&serde_json::json!("ssh")));
            assert!(checks.len() > 1 && checks.iter().all(|check| check["ok"] == false), "{checks:?}");
            assert!(
                checks[1..]
                    .iter()
                    .all(|check| check["text"] == NOT_CHECKED && check["command"] == "")
            );
            let failed = steps.last().expect("a step");
            assert_eq!(
                (&failed["name"], &failed["state"]),
                (&serde_json::json!("probe"), &serde_json::json!("fail"))
            );
            let text = failed["text"].as_str().unwrap_or_default();
            assert!(text.starts_with("Bastion cannot reach mac-box with SSH."), "{text}");
            assert_eq!(text.matches(NOT_CHECKED).count(), 1, "{text}");
            assert_eq!(failed["command"], "ssh mac-box true");
        }
    }

    /// 5.1 gives `root_owner` no command, and `chown` follows a link.
    #[test]
    fn e803a_root_owner_no_command() {
        let stable = target(&MachineArgs {
            ssh_name: "box".into(),
            ..MachineArgs::default()
        })
        .expect("the stable target");
        let owner = fail_text(Some("root_owner"), &stable, "marc");
        assert_eq!(owner.text, "/opt/bastion belongs to another user.");
        assert_eq!(owner.command, "");
        assert!(!fail_text(Some("root_sudo"), &stable, "marc").command.is_empty());
    }

    /// With `--device-name`, the tailnet line is required, with `--update`
    /// too: the credential's URL is its address.
    #[tokio::test]
    async fn e803a_tailnet_required_with_device_name() {
        let dir = temp();
        let probe: Vec<String> = mac_probe()
            .into_iter()
            .map(|line| {
                if line.starts_with("tailscale ") {
                    "tailscale missing".into()
                } else {
                    line
                }
            })
            .collect();
        let (programs, tailscale, mut args) = fake_mac(dir.path(), &probe);
        args.update = true;
        args.device_name = Some("MacBook".into());
        let (passed, lines) = run_install(&programs, &tailscale, dir.path(), &args).await;
        assert!(!passed);
        let (checks, steps) = checks_and_steps(&lines);
        let tailnet = checks.iter().find(|check| check["name"] == "tailnet").expect("the tailnet line");
        assert_eq!(
            (&tailnet["ok"], &tailnet["required"]),
            (&serde_json::json!(false), &serde_json::json!(true))
        );
        assert!(steps.last().is_some_and(|step| step["name"] == "probe" && step["state"] == "fail"));
        assert!(!dir.path().join("fake/stdin-root").exists(), "nothing ran after the probe");

        // An update with no credential does not need it.
        args.device_name = None;
        let (passed, lines) = run_install(&programs, &tailscale, dir.path(), &args).await;
        assert!(passed, "{lines:?}");
        let (checks, _) = checks_and_steps(&lines);
        assert!(checks.iter().any(|check| check["name"] == "tailnet" && check["required"] == false));
    }

    /// The programs never come from the working directory: a tool path with
    /// no folder, and a folder that is not there, are refused.
    #[tokio::test]
    async fn e803a_programs_no_working_directory() {
        for (tool, os, arch) in [
            ("bastion", "macos", "arm64"),
            ("Helpers/bastion", "linux", "arm64"),
            ("/bastion", "linux", "x86_64"),
        ] {
            match programs_for(Path::new(tool), None, os, arch).await {
                Err(error @ MachineError::Options(_)) => assert!(error.to_string().contains("is not known"), "{error}"),
                other => panic!("{tool}: {other:?}"),
            }
        }
        let dir = temp();
        match programs_for(Path::new("/bastion"), Some(dir.path()), "linux", "arm64").await {
            Err(error @ MachineError::Options(_)) => assert!(error.to_string().contains("not found"), "{error}"),
            other => panic!("{other:?}"),
        }
    }
}
