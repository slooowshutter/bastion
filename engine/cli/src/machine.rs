//! Card E801b. `bastion machine probe` (CONTRACTS-8.md 4.4, 4.5): the lines
//! of the script in the mode `probe`, the cleaning of what a machine prints,
//! the checks of 4.4 (and the fewer required ones of `--update`), the
//! tailnet rule (D1), and the JSON lines of the tool.
//!
//! What the script prints is untrusted (4.1 rule 5): each line is split at
//! its first space, each value that the tool uses is checked, and each value
//! that it shows is cleaned first (`clean`). Nothing changes on either side
//! (D3).

use std::collections::HashMap;
use std::io;
use std::net::{IpAddr, Ipv4Addr};
use std::path::PathBuf;
use std::process::{ExitCode, Stdio};

use bastion_core::limits::{DEVICE_NAME_MAX, DISK_LOW_BYTES, GIT_MIN_VERSION, MACHINE_DISK_MIN_BYTES, MACHINE_PROBE_TIMEOUT};
use bastion_net::pairing::forbidden;
use bastion_net::ws::is_tailnet_address;
use serde::Serialize;
use serde_json::Value;
use tokio::io::AsyncWriteExt;

use crate::doctor::git_new_enough;
use crate::machine_ssh::{
    ENGINE_PLIST, MachineArgs, MachineError, Mode, Programs, SCRIPT, ScriptRun, Target, Values, assignments, job_path, run_script, target,
};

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
        json_line(&CheckJson {
            kind: "check",
            name: &self.name,
            ok: self.ok,
            required: self.required,
            value: &self.value,
            text: &self.text,
            command: &self.command,
        })
    }
}

impl EndLine {
    /// The JSON line of 4.5, with no line end.
    pub fn json(&self) -> String {
        json_line(&EndJson {
            kind: "end",
            ready: self.ready,
            os: &self.os,
            arch: &self.arch,
            host_name: &self.host_name,
            address: &self.address,
            engine: &self.engine,
        })
    }
}

// The fields in the order of 4.5: the app reads the lines as they are, and
// `serde_json::Map` would sort the keys.
#[derive(Serialize)]
struct CheckJson<'a> {
    kind: &'static str,
    name: &'a str,
    ok: bool,
    required: bool,
    value: &'a str,
    text: &'a str,
    command: &'a str,
}

#[derive(Serialize)]
struct EndJson<'a> {
    kind: &'static str,
    ready: bool,
    os: &'a str,
    arch: &'a str,
    host_name: &'a str,
    address: &'a str,
    engine: &'a str,
}

fn json_line(line: &impl Serialize) -> String {
    serde_json::to_string(line).unwrap_or_else(|error| {
        // Text and booleans always serialize: this is never reached.
        tracing::error!(%error, "a JSON line could not be written");
        String::new()
    })
}

/// A value of the machine as the tool may show it (4.1 rule 5): the control
/// characters and the scalars that the name rule of CONTRACTS-7.md section 1
/// forbids taken out (`bastion_net::pairing::forbidden`), then cut to
/// `SHOWN_MAX` characters.
pub fn clean(value: &str) -> String {
    value
        .chars()
        .filter(|&c| !c.is_control() && !forbidden(c))
        .take(SHOWN_MAX)
        .collect()
}

/// The local `tailscale` programs that the tool tries, in order (4.1 rule
/// 2): the list of `ws.rs` (`tailscale` on the PATH,
/// `/usr/local/bin/tailscale`, the program of the app), plus
/// `/opt/homebrew/bin/tailscale`.
pub fn local_tailscale() -> Vec<PathBuf> {
    [
        "tailscale",
        "/usr/local/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
    ]
    .into_iter()
    .map(PathBuf::from)
    .collect()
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
    evaluate_run(target, Some(run), client_status, update)
}

/// `evaluate`, with `None` for a run that did not end (its wait, or ssh
/// did not start).
fn evaluate_run(target: &Target, run: Option<&ScriptRun>, client_status: Option<&Value>, update: bool) -> Probed {
    // 4.4 "When SSH fails": no verdict from a probe that did not run.
    let answered = run.is_some_and(|run| run.status != Some(SSH_OWN_FAILURE));
    let no_run = ScriptRun::default();
    let run = run.unwrap_or(&no_run);
    let said = Said::read(if answered { &run.lines } else { &[] });
    let name = target.ssh_name.as_str();
    let user = match clean(said.user) {
        user if user.is_empty() => "the user".to_string(),
        user => user,
    };
    let (mac, linux) = (said.os == Some("macos"), said.os == Some("linux"));
    let on_linux = |command: &str| if linux { command.to_string() } else { String::new() };
    let status = MachineTailscale::of(said.tailscale);
    let machine_json = match &status {
        MachineTailscale::Json(json) => Some(json),
        _ => None,
    };
    let tailnet = tailnet(machine_json, client_status);
    let engine = said.engine.filter(|build| *build != "none").map(clean).unwrap_or_default();

    let mut checks = Vec::new();
    for check in CHECKS {
        let (ok, value, text, command) = match check {
            "ssh" => {
                let ok = run.status == Some(0) && !run.cut && run.lines.last().is_some_and(|line| line == "end ok");
                let mut text =
                    format!("Bastion cannot reach {name} with SSH. `ssh {name}` must work in a terminal with a key, with no password.");
                // 255 is ssh's own failure, a host key that `known_hosts` lacks among them (4.1 rule 3).
                if run.status == Some(SSH_OWN_FAILURE) {
                    text.push_str(&format!(" Connect once with `ssh {name}` in a terminal to accept its key."));
                }
                verdict(ok, String::new(), text, format!("ssh {name} true"))
            }
            "system" => {
                let ok = matches!(
                    (said.os, said.arch),
                    (Some("macos"), Some("arm64")) | (Some("linux"), Some("arm64" | "x86_64"))
                );
                let found = format!("{} {}", said.os.unwrap_or("unknown"), said.arch.unwrap_or("unknown"));
                let text = format!("Bastion runs on Apple silicon Macs and on Linux (arm64 or x86_64). {name} is {found}.");
                verdict(ok, found, text, String::new())
            }
            "tailscale" => {
                let state = machine_json.and_then(|json| json["BackendState"].as_str());
                let value = match status {
                    MachineTailscale::Missing => "missing".to_string(),
                    _ => clean(state.unwrap_or_default()),
                };
                let (text, command) = match status {
                    MachineTailscale::Missing => (format!("Tailscale is not installed on {name}."), String::new()),
                    MachineTailscale::Empty if linux => (
                        format!("{user} cannot read the status of Tailscale on {name}."),
                        "sudo tailscale set --operator=$USER".to_string(),
                    ),
                    _ => (format!("Tailscale is not connected on {name}."), on_linux("sudo tailscale up")),
                };
                verdict(state == Some("Running"), value, text, command)
            }
            "tailnet" => {
                let text = match tailnet {
                    Err(Refused::Tagged) => format!("{name} has a Tailscale tag. Log it in as your own user, with no tag."),
                    _ => format!(
                        "{name} is not on your tailnet as your own user. Bastion connects only to machines of your tailnet and user."
                    ),
                };
                let value = tailnet.as_ref().map(Ipv4Addr::to_string).unwrap_or_default();
                verdict(tailnet.is_ok(), value, text, on_linux("sudo tailscale up --force-reauth"))
            }
            "root" => {
                let sudo = said.sudo == Some(true);
                let ok = match said.root {
                    Some("mine") => true,
                    Some("missing") => sudo,
                    Some("missing writable") => target.test,
                    _ => false,
                };
                let root = &target.root;
                let (text, command) = if said.root == Some("other") {
                    (format!("{root} belongs to another user."), format!("sudo chown $USER {root}"))
                } else {
                    (
                        format!("{root} is missing, and sudo needs a password there."),
                        format!("sudo mkdir -p {root} && sudo chown $USER {root}"),
                    )
                };
                // A test root is often under /tmp, where a link or another user's folder can be planted.
                let command = if target.test { String::new() } else { command };
                verdict(ok, said.root.unwrap_or_default().to_string(), text, command)
            }
            "disk" => {
                let free = said.disk_kib.and_then(|kib| kib.checked_mul(1024));
                let value = match free {
                    Some(free) if free < DISK_LOW_BYTES => format!("{} GB, low", gb(free)),
                    Some(free) => format!("{} GB", gb(free)),
                    None => String::new(),
                };
                let need = gb(MACHINE_DISK_MIN_BYTES);
                let text = match free {
                    Some(free) => format!("{name} has {} GB free. Bastion needs {need} GB.", gb(free)),
                    None => format!("{name} did not say how much space is free. Bastion needs {need} GB."),
                };
                verdict(free.is_some_and(|free| free >= MACHINE_DISK_MIN_BYTES), value, text, String::new())
            }
            "desktop" if mac => verdict(
                said.desktop == Some(true),
                yes_no_text(said.desktop),
                format!(
                    "Nobody is logged in to the desktop of {name}. The engine runs in the desktop session (ARCHITECTURE.md 4.3): log in there once, and turn on automatic login."
                ),
                String::new(),
            ),
            "icloud" if mac => verdict(
                said.icloud == "0 0",
                clean(said.icloud),
                format!(
                    "iCloud syncs Desktop and Documents on {name}. Turn it off in System Settings > Apple Account > iCloud > Drive (ARCHITECTURE.md 13, item 1)."
                ),
                String::new(),
            ),
            "systemd" if linux => verdict(
                said.systemd == Some(true),
                yes_no_text(said.systemd),
                format!("systemd does not run for {user} on {name}."),
                String::new(),
            ),
            "linger" if linux => verdict(
                said.linger == "yes" || said.sudo == Some(true),
                clean(said.linger),
                format!("The services of {user} would stop when {user} logs out of {name}."),
                "sudo loginctl enable-linger $USER".to_string(),
            ),
            "git" => {
                let (major, minor) = GIT_MIN_VERSION;
                let version = said.tool("git");
                let command = if mac {
                    "xcode-select --install".to_string()
                } else {
                    on_linux("sudo apt install git")
                };
                verdict(
                    version.is_some_and(git_new_enough),
                    clean(version.unwrap_or_default()),
                    format!("git {major}.{minor} or later is needed on {name}."),
                    command,
                )
            }
            "gh" => {
                let version = said.tool("gh");
                let command = if mac {
                    "brew install gh".to_string()
                } else {
                    on_linux("sudo apt install gh")
                };
                verdict(
                    version.is_some(),
                    clean(version.unwrap_or_default()),
                    format!("gh is needed on {name}: the engine finds git and gh together."),
                    command,
                )
            }
            "claude" | "codex" | "opencode" => {
                let version = said.tool(check);
                verdict(
                    version.is_some(),
                    clean(version.unwrap_or_default()),
                    format!("{check} is not on the PATH of the engine on {name}. Install it there to use it."),
                    String::new(),
                )
            }
            "curl" if linux => {
                let version = said.tool("curl");
                verdict(
                    version.is_some(),
                    clean(version.unwrap_or_default()),
                    format!("curl is needed on {name} for notifications to a paired phone."),
                    "sudo apt install curl".to_string(),
                )
            }
            "engine" => {
                let text = if engine.is_empty() {
                    String::new()
                } else {
                    format!("Bastion build {engine} is there: install updates it.")
                };
                (true, engine.clone(), text, String::new())
            }
            // A check of another OS.
            _ => continue,
        };
        let (ok, value, text, command) = if answered || check == "ssh" {
            (ok, value, text, command)
        } else {
            (false, String::new(), NOT_CHECKED.to_string(), String::new())
        };
        let required = if update {
            UPDATE_REQUIRED.contains(&check)
        } else {
            !SHOWN_ONLY.contains(&check)
        };
        checks.push(CheckLine {
            name: check.to_string(),
            ok,
            required,
            value,
            text,
            command,
        });
    }

    let end = EndLine {
        ready: checks.iter().all(|line| line.ok || !line.required),
        os: said.os.unwrap_or_default().to_string(),
        arch: said.arch.unwrap_or_default().to_string(),
        host_name: host_name(machine_json),
        address: tailnet.as_ref().map(Ipv4Addr::to_string).unwrap_or_default(),
        engine,
    };
    Probed {
        checks,
        end,
        user: said.user.to_string(),
        home: said.home.to_string(),
    }
}

/// The checks of 4.4 that are shown, never required.
const SHOWN_ONLY: [&str; 5] = ["claude", "codex", "opencode", "curl", "engine"];

/// The text of every check but `ssh` when the machine did not answer (4.4).
pub(crate) const NOT_CHECKED: &str = "Not checked: the machine did not answer.";

/// The exit status of ssh for its own errors (`man ssh`).
const SSH_OWN_FAILURE: i32 = 255;

/// A tenth of a GB of 10^9 bytes: the texts give free space with one decimal.
const GB_TENTH: u64 = 100_000_000;

/// What the lines of the script said, each value checked (4.1 rule 5). A
/// value that fails its check is `None`: missing, never a pass. A later line
/// wins: what a login file of the machine prints comes before the script.
#[derive(Default)]
struct Said<'a> {
    os: Option<&'static str>,
    arch: Option<&'static str>,
    user: &'a str,
    home: &'a str,
    disk_kib: Option<u64>,
    root: Option<&'static str>,
    sudo: Option<bool>,
    tailscale: Option<&'a str>,
    /// `tool <name> <version>`: the version, or `-` for a program not found.
    tools: HashMap<&'a str, &'a str>,
    desktop: Option<bool>,
    icloud: &'a str,
    systemd: Option<bool>,
    linger: &'a str,
    engine: Option<&'a str>,
}

impl<'a> Said<'a> {
    fn read(lines: &'a [String]) -> Said<'a> {
        let mut said = Said::default();
        for line in lines {
            let Some((word, value)) = line.split_once(' ') else {
                continue;
            };
            match word {
                "os" => said.os = one_of(value, &["macos", "linux", "other"]),
                "arch" => said.arch = one_of(value, &["arm64", "x86_64", "other"]),
                "user" => said.user = value,
                "home" => said.home = value,
                "disk_kib" => said.disk_kib = digits(value),
                "root" => said.root = one_of(value, &["mine", "other", "missing writable", "missing"]),
                "sudo" => said.sudo = yes_no(value),
                "tailscale" => said.tailscale = Some(value),
                "tool" => {
                    let (name, version) = value.split_once(' ').unwrap_or((value, "-"));
                    said.tools.insert(name, version);
                }
                "desktop" => said.desktop = yes_no(value),
                "icloud" => said.icloud = value,
                "systemd" => said.systemd = yes_no(value),
                "linger" => said.linger = value,
                "engine" => said.engine = Some(value),
                _ => {}
            }
        }
        said
    }

    /// The version line of a program that the script found.
    fn tool(&self, name: &str) -> Option<&'a str> {
        self.tools.get(name).copied().filter(|version| *version != "-")
    }
}

fn one_of(value: &str, words: &[&'static str]) -> Option<&'static str> {
    words.iter().copied().find(|word| *word == value)
}

fn yes_no(value: &str) -> Option<bool> {
    match value {
        "yes" => Some(true),
        "no" => Some(false),
        _ => None,
    }
}

fn yes_no_text(value: Option<bool>) -> String {
    match value {
        Some(true) => "yes".into(),
        Some(false) => "no".into(),
        None => String::new(),
    }
}

/// Digits only: `str::parse` would take a `+` too.
fn digits(value: &str) -> Option<u64> {
    if value.is_empty() || !value.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    value.parse().ok()
}

/// Bytes in GB of 10^9 bytes, one decimal at most, rounded down: a machine
/// just below the need never reads as having it.
fn gb(bytes: u64) -> String {
    let tenths = bytes / GB_TENTH;
    match tenths % 10 {
        0 => (tenths / 10).to_string(),
        tenth => format!("{}.{tenth}", tenths / 10),
    }
}

/// A check that passes with no text and no command, or fails with both.
fn verdict(ok: bool, value: String, text: String, command: String) -> (bool, String, String, String) {
    if ok {
        (true, value, String::new(), String::new())
    } else {
        (false, value, text, command)
    }
}

/// The value of the line `tailscale` of the script.
enum MachineTailscale {
    /// `missing`, or no line at all.
    Missing,
    /// The program is there, and its status gave nothing to this user.
    Empty,
    /// A JSON object.
    Json(Value),
    /// Anything else.
    Bad,
}

impl MachineTailscale {
    fn of(value: Option<&str>) -> MachineTailscale {
        match value {
            None | Some("missing") => MachineTailscale::Missing,
            Some("") => MachineTailscale::Empty,
            Some(text) => match serde_json::from_str::<Value>(text) {
                Ok(json) if json.is_object() => MachineTailscale::Json(json),
                Ok(_) | Err(_) => MachineTailscale::Bad,
            },
        }
    }
}

/// Why the tailnet rule refused a machine: each has its text in 4.4.
enum Refused {
    NotOwn,
    Tagged,
}

/// The tailnet rule (D1): the machine's IPv4 when it passes. The client's
/// own status decides; the machine's `Self` must only agree with it.
fn tailnet(machine: Option<&Value>, client: Option<&Value>) -> Result<Ipv4Addr, Refused> {
    let me = &machine.ok_or(Refused::NotOwn)?["Self"];
    let address = first_ipv4(&me["TailscaleIPs"]).ok_or(Refused::NotOwn)?;
    if !untagged(&me["Tags"]) {
        return Err(Refused::Tagged);
    }
    let client = client.ok_or(Refused::NotOwn)?;
    let user = &client["Self"]["UserID"];
    if user.is_null() || me["UserID"] != *user {
        return Err(Refused::NotOwn);
    }
    let peers = client["Peer"].as_object().ok_or(Refused::NotOwn)?;
    let mut tagged = false;
    for peer in peers.values().filter(|peer| holds(&peer["TailscaleIPs"], address)) {
        if !untagged(&peer["Tags"]) {
            tagged = true;
        } else if peer["UserID"] == *user {
            return Ok(address);
        }
    }
    Err(if tagged { Refused::Tagged } else { Refused::NotOwn })
}

/// The first IPv4 of a list of addresses that are all tailnet addresses.
fn first_ipv4(list: &Value) -> Option<Ipv4Addr> {
    let addresses = list
        .as_array()?
        .iter()
        .map(|address| address.as_str()?.parse::<IpAddr>().ok())
        .collect::<Option<Vec<IpAddr>>>()?;
    if !addresses.iter().all(|address| is_tailnet_address(*address)) {
        return None;
    }
    addresses.into_iter().find_map(|address| match address {
        IpAddr::V4(v4) => Some(v4),
        IpAddr::V6(_) => None,
    })
}

/// A list of addresses of a status holds `address`.
fn holds(list: &Value, address: Ipv4Addr) -> bool {
    list.as_array().into_iter().flatten().any(|item| {
        item.as_str()
            .and_then(|text| text.parse::<IpAddr>().ok())
            .is_some_and(|ip| ip == IpAddr::V4(address))
    })
}

/// `Tags` absent, `null` or `[]`.
fn untagged(tags: &Value) -> bool {
    tags.is_null() || tags.as_array().is_some_and(Vec::is_empty)
}

/// `Self.HostName` of the machine, cleaned, cut to `DEVICE_NAME_MAX`
/// characters, `machine` when nothing is left (4.5).
fn host_name(machine: Option<&Value>) -> String {
    let name: String = clean(machine.and_then(|json| json["Self"]["HostName"].as_str()).unwrap_or_default())
        .chars()
        .take(DEVICE_NAME_MAX)
        .collect();
    if name.is_empty() { "machine".into() } else { name }
}

/// One probe of a machine: the assignments of the mode `probe` (with
/// `PW_PATH` of the macOS template, 4.2) and the script through
/// `programs.ssh` within `MACHINE_PROBE_TIMEOUT`, the client's own status
/// from the first program of `tailscale` that answers, then `evaluate`.
/// Rule 1, 7 and 8 refuse before anything runs.
pub async fn probe_with(programs: &Programs, tailscale: &[PathBuf], args: &MachineArgs, update: bool) -> Result<Probed, MachineError> {
    let target = target(args)?;
    let Some(job_path) = job_path(ENGINE_PLIST) else {
        return Err(MachineError::Io {
            what: "read the PATH of the LaunchAgent template",
            source: io::Error::new(io::ErrorKind::InvalidData, "the template has no PATH"),
        });
    };
    let values = Values {
        job_path,
        ..Values::default()
    };
    let mut input = assignments(Mode::Probe, &target, &values)?.into_bytes();
    input.extend_from_slice(SCRIPT.as_bytes());
    // The two sides at once: one probe waits `MACHINE_PROBE_TIMEOUT` at most.
    let (run, client) = tokio::join!(
        run_script(programs, &target, &input, MACHINE_PROBE_TIMEOUT),
        client_status(tailscale)
    );
    Ok(evaluate(&target, &run?, client.as_ref(), update))
}

/// The client's own `tailscale status --json`: the first program that
/// answers with a JSON object, run with an argument list. `None` when none
/// does within `MACHINE_PROBE_TIMEOUT`.
async fn client_status(programs: &[PathBuf]) -> Option<Value> {
    let first = async {
        for program in programs {
            let run = tokio::process::Command::new(program)
                .args(["status", "--json"])
                .stdin(Stdio::null())
                .kill_on_drop(true)
                .output()
                .await;
            match run {
                Ok(output) if output.status.success() => match serde_json::from_slice::<Value>(&output.stdout) {
                    Ok(status) if status.is_object() => return Some(status),
                    Ok(_) => tracing::debug!(program = %program.display(), "tailscale status is not a JSON object"),
                    Err(error) => tracing::debug!(program = %program.display(), %error, "tailscale status is not JSON"),
                },
                Ok(output) => tracing::debug!(program = %program.display(), status = %output.status, "tailscale status failed"),
                Err(error) => tracing::debug!(program = %program.display(), %error, "tailscale did not start"),
            }
        }
        tracing::warn!("no local tailscale answered: the check tailnet fails");
        None
    };
    tokio::time::timeout(MACHINE_PROBE_TIMEOUT, first).await.unwrap_or_else(|_| {
        tracing::warn!("the local tailscale did not answer in time: the check tailnet fails");
        None
    })
}

/// `bastion machine probe <ssh name> [--update] [test options]`: one JSON
/// line for each check, then the end line, on standard output and nothing
/// else there. Status 0 only when `ready`; 2 with `bastion: not an SSH name`
/// (or the text of a test option) on standard error for a refused argument;
/// 1 otherwise.
pub async fn probe(args: &MachineArgs, update: bool) -> ExitCode {
    let probed = match probe_with(&Programs::default(), &local_tailscale(), args, update).await {
        Ok(probed) => probed,
        Err(error) => {
            log(&format!("bastion: {error}")).await;
            match not_answered(args, &error, update) {
                Some(probed) => probed,
                None => return ExitCode::from(2),
            }
        }
    };
    let mut text = String::new();
    for line in probed.checks.iter().map(CheckLine::json).chain([probed.end.json()]) {
        text.push_str(&line);
        text.push('\n');
    }
    let mut out = tokio::io::stdout();
    if let Err(error) = async {
        out.write_all(text.as_bytes()).await?;
        out.flush().await
    }
    .await
    {
        log(&format!("bastion: the lines could not be written: {error}")).await;
        return ExitCode::FAILURE;
    }
    if probed.end.ready { ExitCode::SUCCESS } else { ExitCode::FAILURE }
}

/// The lines of a probe whose run did not end (its wait, or ssh did not
/// start, 4.4 "When SSH fails"); the cause goes to the log. `None` for a
/// refused argument (status 2).
fn not_answered(args: &MachineArgs, error: &MachineError, update: bool) -> Option<Probed> {
    if matches!(
        error,
        MachineError::NotSshName | MachineError::Options(_) | MachineError::LineEnd(_)
    ) {
        return None;
    }
    Some(evaluate_run(&target(args).ok()?, None, None, update))
}

/// One line on standard error, the log of the app.
async fn log(line: &str) {
    let mut err = tokio::io::stderr();
    let line = format!("{}\n", line.replace('\n', " "));
    // tokio writes standard error on a thread of its own: without the flush
    // a status returned at once can end the process before the line is out
    // (e801b saw an empty standard error with status 2, 21 Nov).
    if let Err(error) = async {
        err.write_all(line.as_bytes()).await?;
        err.flush().await
    }
    .await
    {
        tracing::warn!(%error, "standard error could not be written");
    }
}

#[cfg(test)]
mod tests {
    use bastion_core::limits::PORT_STABLE;
    use serde_json::json;

    use super::*;

    fn stable() -> Target {
        Target {
            ssh_name: "build-box".into(),
            root: "/opt/bastion".into(),
            port: PORT_STABLE,
            suffix: String::new(),
            test: false,
            in_root: false,
            ssh_config: None,
        }
    }

    fn machine_status() -> Value {
        json!({"BackendState": "Running",
            "Self": {"HostName": "build-box", "UserID": 42, "TailscaleIPs": ["100.64.0.7", "fd7a:115c:a1e0::7"]}})
    }

    fn client_status() -> Value {
        json!({"BackendState": "Running", "Self": {"UserID": 42, "TailscaleIPs": ["100.64.0.1"]},
            "Peer": {"nodekey:7": {"UserID": 42, "TailscaleIPs": ["100.64.0.7"]}}})
    }

    /// A Linux machine that passes every check, with this machine status.
    fn lines(status: &Value) -> Vec<String> {
        [
            "os linux",
            "arch arm64",
            "user marc",
            "home /home/marc",
            "disk_kib 52428800",
            "root mine",
            "sudo yes",
            &format!("tailscale {status}"),
            "tool git git version 2.43.0",
            "tool gh gh version 2.45.0",
            "tool claude 2.1.322 (Claude Code)",
            "tool codex -",
            "tool opencode -",
            "tool curl curl 8.5.0",
            "systemd yes",
            "linger yes",
            "engine none",
            "end ok",
        ]
        .map(String::from)
        .to_vec()
    }

    /// `lines` with the line that starts with `prefix` replaced by `line`.
    fn with(lines: &[String], prefix: &str, line: &str) -> Vec<String> {
        lines
            .iter()
            .map(|l| if l.starts_with(prefix) { line.to_string() } else { l.clone() })
            .collect()
    }

    fn evaluated(lines: &[String], client: &Value) -> Probed {
        let run = ScriptRun {
            status: Some(0),
            lines: lines.to_vec(),
            cut: false,
        };
        evaluate(&stable(), &run, Some(client), false)
    }

    fn check<'a>(probed: &'a Probed, name: &str) -> &'a CheckLine {
        probed
            .checks
            .iter()
            .find(|line| line.name == name)
            .unwrap_or_else(|| panic!("no check {name}"))
    }

    #[test]
    fn e801b_all_pass_baseline() {
        let probed = evaluated(&lines(&machine_status()), &client_status());
        assert!(probed.end.ready, "{:?}", probed.checks);
        assert_eq!(probed.end.address, "100.64.0.7");
    }

    #[test]
    fn e801b_tailscale_json_array() {
        let array = json!([machine_status()]);
        let probed = evaluated(&lines(&array), &client_status());
        let tailscale = check(&probed, "tailscale");
        assert!(!tailscale.ok);
        assert_eq!(tailscale.text, "Tailscale is not connected on build-box.");
        assert!(!check(&probed, "tailnet").ok);
        assert_eq!(probed.end.host_name, "machine");
        assert_eq!(probed.end.address, "");
        assert!(!probed.end.ready);
    }

    #[test]
    fn e801b_user_id_text_against_number() {
        let mut text = machine_status();
        text["Self"]["UserID"] = json!("42");
        let probed = evaluated(&lines(&text), &client_status());
        assert!(!check(&probed, "tailnet").ok);

        // The other way: the client says text, the machine a number.
        let mut client = client_status();
        client["Self"]["UserID"] = json!("42");
        client["Peer"]["nodekey:7"]["UserID"] = json!("42");
        let probed = evaluated(&lines(&machine_status()), &client);
        assert!(!check(&probed, "tailnet").ok);
        assert!(!probed.end.ready);

        // Text on both sides, the peer a number: still no match.
        let mut client = client_status();
        client["Self"]["UserID"] = json!("42");
        let probed = evaluated(&lines(&text), &client);
        assert!(!check(&probed, "tailnet").ok);
    }

    #[test]
    fn e801b_peer_ipv4_among_other_addresses() {
        let mut client = client_status();
        client["Peer"]["nodekey:7"]["TailscaleIPs"] = json!(["fd7a:115c:a1e0::7", "100.64.0.9", "not an address", "100.64.0.7"]);
        client["Peer"]["nodekey:9"] = json!({"UserID": 42, "TailscaleIPs": ["100.64.0.10"]});
        let probed = evaluated(&lines(&machine_status()), &client);
        let tailnet = check(&probed, "tailnet");
        assert!(tailnet.ok, "{tailnet:?}");
        assert_eq!(tailnet.value, "100.64.0.7");
        assert_eq!(probed.end.address, "100.64.0.7");

        // A tagged peer with the same IPv4 next to one that passes.
        client["Peer"]["nodekey:8"] = json!({"UserID": 42, "TailscaleIPs": ["100.64.0.7"], "Tags": ["tag:x"]});
        assert!(check(&evaluated(&lines(&machine_status()), &client), "tailnet").ok);
    }

    #[test]
    fn e801b_disk_sign_or_space() {
        for value in [
            "+52428800",
            "-52428800",
            " 52428800",
            "52428800 ",
            "5242 8800",
            "",
            "５２４２８８００",
            "99999999999999999999",
            "18014398509481984",
        ] {
            let probed = evaluated(
                &with(&lines(&machine_status()), "disk_kib ", &format!("disk_kib {value}")),
                &client_status(),
            );
            let disk = check(&probed, "disk");
            assert!(!disk.ok, "{value:?}: {disk:?}");
            assert_eq!(disk.value, "", "{value:?}");
            assert!(!probed.end.ready);
        }
    }

    #[test]
    fn e801b_tool_line_no_space() {
        let probed = evaluated(&with(&lines(&machine_status()), "tool gh ", "tool gh"), &client_status());
        assert!(!check(&probed, "gh").ok);
        assert!(!probed.end.ready);
        let probed = evaluated(&with(&lines(&machine_status()), "tool git ", "tool git"), &client_status());
        assert!(!check(&probed, "git").ok);
        // Found, with a version that printed nothing.
        let probed = evaluated(&with(&lines(&machine_status()), "tool gh ", "tool gh "), &client_status());
        assert!(check(&probed, "gh").ok);
    }

    #[test]
    fn e801b_end_ok_first() {
        let mut first = lines(&machine_status());
        first.pop();
        first.insert(0, "end ok".into());
        let probed = evaluated(&first, &client_status());
        assert!(!check(&probed, "ssh").ok);
        assert!(check(&probed, "system").ok, "the other lines are still read");
        assert!(!probed.end.ready);
    }

    #[test]
    fn e801b_clean_at_limit_and_lone_zwj() {
        let at = "x".repeat(SHOWN_MAX);
        assert_eq!(clean(&at), at);
        assert_eq!(clean(&format!("{at}y")), at);
        assert_eq!(clean("\u{200d}"), "\u{200d}");
        assert_eq!(clean("a\u{200d}b"), "a\u{200d}b");
        let joined = "\u{200d}".repeat(SHOWN_MAX);
        assert_eq!(clean(&joined), joined);
    }

    #[test]
    fn e801b_ssh_host_key_sentence() {
        let run = ScriptRun {
            status: Some(SSH_OWN_FAILURE),
            ..ScriptRun::default()
        };
        let probed = evaluate(&stable(), &run, Some(&client_status()), false);
        assert!(
            check(&probed, "ssh")
                .text
                .ends_with("Connect once with `ssh build-box` in a terminal to accept its key.")
        );
        let run = ScriptRun {
            status: Some(1),
            ..ScriptRun::default()
        };
        let probed = evaluate(&stable(), &run, Some(&client_status()), false);
        assert!(!check(&probed, "ssh").text.contains("Connect once"));
    }

    /// 4.4 "When SSH fails": only `ssh` says why; every other line is "not
    /// checked", with no value and no command to copy.
    fn assert_not_checked(probed: &Probed) {
        let names: Vec<&str> = probed.checks.iter().map(|line| line.name.as_str()).collect();
        assert_eq!(
            names,
            [
                "ssh",
                "system",
                "tailscale",
                "tailnet",
                "root",
                "disk",
                "git",
                "gh",
                "claude",
                "codex",
                "opencode",
                "engine"
            ]
        );
        let ssh = check(probed, "ssh");
        assert!(
            !ssh.ok && ssh.text.starts_with("Bastion cannot reach build-box with SSH."),
            "{ssh:?}"
        );
        assert_eq!(ssh.command, "ssh build-box true");
        for line in probed.checks.iter().filter(|line| line.name != "ssh") {
            assert!(!line.ok, "{line:?}");
            assert_eq!(line.text, NOT_CHECKED, "{line:?}");
            assert_eq!((line.value.as_str(), line.command.as_str()), ("", ""), "{line:?}");
        }
        assert_eq!(
            probed.end,
            EndLine {
                ready: false,
                host_name: "machine".into(),
                ..EndLine::default()
            }
        );
    }

    #[test]
    fn e801b_status_255_not_checked() {
        // What a dropped connection printed before it ended counts for nothing.
        let run = ScriptRun {
            status: Some(SSH_OWN_FAILURE),
            lines: lines(&machine_status()),
            cut: false,
        };
        let probed = evaluate(&stable(), &run, Some(&client_status()), false);
        assert_not_checked(&probed);
        let all: String = probed.checks.iter().map(|line| format!("{} {}", line.text, line.command)).collect();
        assert!(
            !all.contains("not installed") && !all.contains("0 GB") && !all.contains("sudo"),
            "{all}"
        );
        assert_not_checked(&evaluate(
            &stable(),
            &ScriptRun {
                status: Some(SSH_OWN_FAILURE),
                ..ScriptRun::default()
            },
            None,
            true,
        ));
    }

    #[tokio::test]
    async fn e801b_timeout_not_checked() {
        let dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
        let ssh = dir.path().join("ssh");
        std::fs::write(&ssh, "#!/bin/sh\ncat > /dev/null\nexec sleep 30\n").expect("write");
        std::fs::set_permissions(&ssh, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        let programs = Programs {
            ssh,
            scp: dir.path().join("no-scp"),
        };
        let run = run_script(&programs, &stable(), b"PW_MODE='probe'\n", std::time::Duration::from_secs(1)).await;
        let Err(error) = run else { panic!("the run ended: {run:?}") };
        assert!(matches!(error, MachineError::Timeout(..)), "{error:?}");
        let args = MachineArgs {
            ssh_name: "build-box".into(),
            ..MachineArgs::default()
        };
        let probed = not_answered(&args, &error, false).expect("lines, not a refusal");
        assert_not_checked(&probed);
        assert!(check(&probed, "ssh").text.ends_with("with no password."), "no host key sentence");

        let no_ssh = MachineError::Io {
            what: "start ssh",
            source: io::Error::from(io::ErrorKind::NotFound),
        };
        assert_not_checked(&not_answered(&args, &no_ssh, false).expect("lines"));
        assert!(not_answered(&args, &MachineError::NotSshName, false).is_none());
    }

    #[test]
    fn e801b_missing_writable_needs_test_options() {
        let missing = with(&lines(&machine_status()), "root ", "root missing writable");
        let root = check(&evaluated(&missing, &client_status()), "root").clone();
        assert!(!root.ok, "sudo yes does not pass it on the stable root: {root:?}");
        let test = Target {
            root: "/tmp/pw-p8".into(),
            test: true,
            ..stable()
        };
        let run = ScriptRun {
            status: Some(0),
            lines: with(&lines(&machine_status()), "root ", "root other"),
            cut: false,
        };
        let probed = evaluate(&test, &run, Some(&client_status()), false);
        let root = check(&probed, "root");
        assert_eq!((root.ok, root.text.as_str()), (false, "/tmp/pw-p8 belongs to another user."));
        assert_eq!(root.command, "", "no chown to copy for a root under /tmp");
    }

    #[test]
    fn e801b_later_line_wins() {
        let mut later = lines(&machine_status());
        later.insert(0, "os other".into());
        assert!(check(&evaluated(&later, &client_status()), "system").ok);
        let mut later = lines(&machine_status());
        later.insert(2, "os other".into());
        assert!(!check(&evaluated(&later, &client_status()), "system").ok);
        let mut later = lines(&machine_status());
        later.insert(10, "tool gh".into());
        assert!(
            !check(&evaluated(&later, &client_status()), "gh").ok,
            "a bad later tool line resets it"
        );
    }

    #[test]
    fn e801b_disk_unreadable_no_number() {
        let probed = evaluated(&with(&lines(&machine_status()), "disk_kib ", "disk_kib x"), &client_status());
        assert_eq!(
            check(&probed, "disk").text,
            "build-box did not say how much space is free. Bastion needs 10 GB."
        );
    }

    #[test]
    fn e801b_gb_text() {
        assert_eq!(gb(MACHINE_DISK_MIN_BYTES), "10");
        assert_eq!(gb(MACHINE_DISK_MIN_BYTES - 1024), "9.9");
        assert_eq!(gb(53_687_091_200), "53.6");
        assert_eq!(gb(0), "0");
    }
}
