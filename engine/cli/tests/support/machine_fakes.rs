//! What the tests of `bastion machine` share (cards E801a, E801b, E803a,
//! CONTRACTS-8.md sections 4 and 5): a fake machine, as small shell
//! programs in a temp folder that stand for `ssh`, `scp` and the client's
//! own `tailscale`, and record what the tool gave them; and the lines that
//! the script prints in the mode `probe` on a machine that passes every
//! check.
//!
//! The fake `ssh` reads its standard input whole (the assignments and the
//! script), takes the mode from the line `PW_MODE='<mode>'`, prints the
//! file `reply-<mode>` and exits with the number in `status-<mode>` (0 when
//! there is none); with a file `hang-<mode>` it then waits 30 seconds as
//! the same process. Each run writes `ssh-<n>.args` (one argument a line),
//! `ssh-<n>.stdin`, `ssh-<n>.pid`, and a line `ssh <mode>` to `order`. The
//! fake `scp` writes `scp-<n>.args` and `scp` to `order`, copies each of
//! its arguments that is a file into `copied/`, and exits with
//! `status-scp`, or waits with `hang-scp`. Nothing here is the tool.
#![allow(dead_code)]

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use bastion_cli::machine_ssh::{Programs, ScriptRun, Target};

/// The SSH name of every test.
pub const NAME: &str = "build-box";
/// The tailnet address of the fake machine.
pub const ADDRESS: &str = "100.64.0.7";

/// A new temp folder under `/tmp`.
pub fn temp() -> tempfile::TempDir {
    tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir")
}

/// Writes an executable shell script.
///
/// macOS scans a new program at its first run, for up to 15 seconds on a busy
/// Mac. That run is here, where no step waits for it: with `--warm` the
/// script does nothing.
pub fn script(path: &Path, body: &str) {
    std::fs::write(path, format!("#!/bin/sh\n[ \"$1\" = --warm ] && exit\n{body}\n")).expect("write a script");
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).expect("mode");
    let ran = std::process::Command::new(path).arg("--warm").status();
    assert!(ran.is_ok_and(|status| status.success()), "{} runs", path.display());
}

const SSH: &str = r#"dir='@DIR@'
n=$(cat "$dir/ssh-count" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$dir/ssh-count"
for arg in "$@"; do printf '%s\n' "$arg"; done > "$dir/ssh-$n.args"
cat > "$dir/ssh-$n.stdin"
echo $$ > "$dir/ssh-$n.pid"
mode=$(sed -n "s/^PW_MODE='\(.*\)'\$/\1/p" "$dir/ssh-$n.stdin" | head -n 1)
echo "ssh $mode" >> "$dir/order"
if [ -f "$dir/reply-$mode" ]; then cat "$dir/reply-$mode"; fi
if [ -f "$dir/hang-$mode" ]; then exec sleep 30; fi
exit "$(cat "$dir/status-$mode" 2>/dev/null || echo 0)""#;

const SCP: &str = r#"dir='@DIR@'
n=$(cat "$dir/scp-count" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$dir/scp-count"
for arg in "$@"; do printf '%s\n' "$arg"; done > "$dir/scp-$n.args"
echo $$ > "$dir/scp-$n.pid"
echo scp >> "$dir/order"
mkdir -p "$dir/copied"
for arg in "$@"; do if [ -f "$arg" ]; then cp "$arg" "$dir/copied/"; fi; done
if [ -f "$dir/hang-scp" ]; then exec sleep 30; fi
exit "$(cat "$dir/status-scp" 2>/dev/null || echo 0)""#;

const TAILSCALE: &str = r#"cat '@DIR@/client-status.json'"#;

/// A fake machine in a folder of its own.
pub struct FakeMachine {
    pub dir: PathBuf,
    pub programs: Programs,
    /// The fake client `tailscale`: it prints `client-status.json`, and
    /// fails when there is none.
    pub tailscale: PathBuf,
}

impl FakeMachine {
    pub fn new(dir: &Path) -> FakeMachine {
        let dir = dir.join("fake");
        std::fs::create_dir_all(&dir).expect("folder");
        let text = dir.to_str().expect("utf-8");
        let (ssh, scp, tailscale) = (dir.join("ssh"), dir.join("scp"), dir.join("tailscale"));
        script(&ssh, &SSH.replace("@DIR@", text));
        script(&scp, &SCP.replace("@DIR@", text));
        script(&tailscale, &TAILSCALE.replace("@DIR@", text));
        FakeMachine {
            dir,
            programs: Programs { ssh, scp },
            tailscale,
        }
    }

    /// What the script prints in `mode` on this machine.
    pub fn reply(&self, mode: &str, lines: &[String]) {
        let mut text = lines.join("\n");
        text.push('\n');
        std::fs::write(self.dir.join(format!("reply-{mode}")), text).expect("write");
    }

    /// The exit status of a run in `mode` (`scp` for the copy).
    pub fn status(&self, mode: &str, status: i32) {
        std::fs::write(self.dir.join(format!("status-{mode}")), status.to_string()).expect("write");
    }

    /// A run in `mode` (`scp` for the copy) waits 30 seconds after its reply.
    pub fn hang(&self, mode: &str) {
        std::fs::write(self.dir.join(format!("hang-{mode}")), "").expect("write");
    }

    /// The client's own `tailscale status --json`.
    pub fn client(&self, status: &serde_json::Value) {
        std::fs::write(self.dir.join("client-status.json"), status.to_string()).expect("write");
    }

    /// The runs, in order: `ssh <mode>` and `scp`.
    pub fn order(&self) -> Vec<String> {
        lines_of(&self.dir.join("order"))
    }

    /// The arguments of the `n`-th run of ssh, from 1.
    pub fn ssh_args(&self, n: usize) -> Vec<String> {
        lines_of(&self.dir.join(format!("ssh-{n}.args")))
    }

    /// The standard input of the `n`-th run of ssh, from 1.
    pub fn ssh_stdin(&self, n: usize) -> Vec<u8> {
        std::fs::read(self.dir.join(format!("ssh-{n}.stdin"))).unwrap_or_default()
    }

    /// The process ID of the `n`-th run of ssh.
    pub fn ssh_pid(&self, n: usize) -> Option<i32> {
        std::fs::read_to_string(self.dir.join(format!("ssh-{n}.pid")))
            .ok()
            .and_then(|text| text.trim().parse().ok())
    }

    /// The arguments of the `n`-th run of scp, from 1.
    pub fn scp_args(&self, n: usize) -> Vec<String> {
        lines_of(&self.dir.join(format!("scp-{n}.args")))
    }

    /// A file that scp copied, by its name.
    pub fn copied(&self, name: &str) -> Option<String> {
        std::fs::read_to_string(self.dir.join("copied").join(name)).ok()
    }

    /// Every file of this fake machine, as one text: what a test searches
    /// for a token that must not be there.
    pub fn everything(&self) -> String {
        let mut all = String::new();
        for entry in walk(&self.dir) {
            all.push_str(&String::from_utf8_lossy(&std::fs::read(&entry).unwrap_or_default()));
        }
        all
    }
}

fn walk(dir: &Path) -> Vec<PathBuf> {
    let mut found = Vec::new();
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let path = entry.path();
        if path.is_dir() {
            found.extend(walk(&path));
        } else {
            found.push(path);
        }
    }
    found
}

fn lines_of(path: &Path) -> Vec<String> {
    std::fs::read_to_string(path)
        .unwrap_or_default()
        .lines()
        .map(str::to_string)
        .collect()
}

/// True while a process with this ID is alive (a zombie counts as gone:
/// `ps` prints its state `Z`).
pub fn alive(pid: i32) -> bool {
    let output = std::process::Command::new("/bin/ps")
        .args(["-o", "state=", "-p", &pid.to_string()])
        .output()
        .expect("ps runs");
    let state = String::from_utf8_lossy(&output.stdout).trim().to_string();
    output.status.success() && !state.is_empty() && !state.starts_with('Z')
}

/// Waits up to 5 seconds for a process to end.
pub fn gone_soon(pid: i32) -> bool {
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
    while std::time::Instant::now() < deadline {
        if !alive(pid) {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
    false
}

/// The target of the stable engine on `NAME`, as rule 7 makes it with no
/// test option.
pub fn stable_target() -> Target {
    Target {
        ssh_name: NAME.into(),
        root: "/opt/bastion".into(),
        port: bastion_core::limits::PORT_STABLE,
        suffix: String::new(),
        test: false,
        in_root: false,
        ssh_config: None,
    }
}

/// A test target (rule 7): root `/tmp/pw-p8`, port 48100, suffix `p8`.
pub fn test_target() -> Target {
    Target {
        ssh_name: NAME.into(),
        root: "/tmp/pw-p8".into(),
        port: 48100,
        suffix: "p8".into(),
        test: true,
        in_root: true,
        ssh_config: None,
    }
}

/// `Self` of the machine's `tailscale status --json`: on the tailnet, the
/// user 42, no tag.
pub fn machine_status() -> serde_json::Value {
    serde_json::json!({
        "BackendState": "Running",
        "Self": {"HostName": NAME, "UserID": 42, "TailscaleIPs": [ADDRESS, "fd7a:115c:a1e0::7"]}
    })
}

/// The client's own status: the same user 42, and the machine as a peer.
pub fn client_status() -> serde_json::Value {
    serde_json::json!({
        "BackendState": "Running",
        "Self": {"HostName": "laptop", "UserID": 42, "TailscaleIPs": ["100.64.0.1"]},
        "Peer": {
            "nodekey:7": {"HostName": NAME, "UserID": 42, "TailscaleIPs": [ADDRESS, "fd7a:115c:a1e0::7"]}
        }
    })
}

/// The line `tailscale <json>` of a status.
pub fn tailscale_line(status: &serde_json::Value) -> String {
    format!("tailscale {status}")
}

/// What the script prints in the mode `probe` on a Linux arm64 machine
/// that passes every check: 50 GiB free, the root its own, sudo, systemd,
/// linger, git, gh, claude and curl, no codex and no OpenCode.
pub fn linux_lines() -> Vec<String> {
    [
        "os linux".to_string(),
        "arch arm64".into(),
        "user marc".into(),
        "home /home/marc".into(),
        "disk_kib 52428800".into(),
        "root mine".into(),
        "sudo yes".into(),
        tailscale_line(&machine_status()),
        "tool git git version 2.43.0".into(),
        "tool gh gh version 2.45.0 (2024-03-04)".into(),
        "tool claude 2.1.322 (Claude Code)".into(),
        "tool codex -".into(),
        "tool opencode -".into(),
        "tool curl curl 8.5.0 (aarch64-unknown-linux-gnu)".into(),
        "systemd yes".into(),
        "linger yes".into(),
        "engine none".into(),
        "end ok".into(),
    ]
    .to_vec()
}

/// The same on a Mac with Apple silicon, someone logged in to its desktop,
/// iCloud Drive off for Desktop and Documents, and no sudo.
pub fn mac_lines() -> Vec<String> {
    [
        "os macos".to_string(),
        "arch arm64".into(),
        "user marc".into(),
        "home /Users/marc".into(),
        "disk_kib 52428800".into(),
        "root mine".into(),
        "sudo no".into(),
        tailscale_line(&machine_status()),
        "tool git git version 2.39.5 (Apple Git-154)".into(),
        "tool gh gh version 2.45.0 (2024-03-04)".into(),
        "tool claude 2.1.322 (Claude Code)".into(),
        "tool codex -".into(),
        "tool opencode -".into(),
        "tool curl curl 8.7.1 (x86_64-apple-darwin23.0)".into(),
        "desktop yes".into(),
        "icloud 0 0".into(),
        "engine none".into(),
        "end ok".into(),
    ]
    .to_vec()
}

/// `lines` with the first line that starts with `prefix` replaced by
/// `line` (or `line` added before `end ok` when none does). An empty
/// `line` takes the line out.
pub fn with(lines: &[String], prefix: &str, line: &str) -> Vec<String> {
    let mut out: Vec<String> = lines.to_vec();
    match out.iter().position(|l| l.starts_with(prefix)) {
        Some(at) if line.is_empty() => {
            out.remove(at);
        }
        Some(at) => out[at] = line.to_string(),
        None if line.is_empty() => {}
        None => {
            let at = out.iter().position(|l| l == "end ok").unwrap_or(out.len());
            out.insert(at, line.to_string());
        }
    }
    out
}

/// A run of the script that ended with status 0 and printed `lines`.
pub fn run_of(lines: &[String]) -> ScriptRun {
    ScriptRun {
        status: Some(0),
        lines: lines.to_vec(),
        cut: false,
    }
}

/// The repository.
pub fn repo() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .expect("the repository")
}
