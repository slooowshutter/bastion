//! Acceptance tests of card E801b: `pitwall machine probe` (CONTRACTS-8.md
//! 4.4, 4.5, 4.1 rules 5 and 9, D1). The lines of the script are the canned
//! lines of `support/machine_fakes.rs`, as the script of 4.3 prints them;
//! the probe that runs reaches the fake `ssh` and the fake client
//! `tailscale` of that file, never a real machine.

#[path = "support/machine_fakes.rs"]
mod machine_fakes;

use std::path::PathBuf;

use machine_fakes::{
    ADDRESS, FakeMachine, NAME, client_status, linux_lines, mac_lines, machine_status, run_of, stable_target, tailscale_line, temp,
    test_target, with,
};
use pitwall_cli::machine::{CHECKS, CheckLine, EndLine, Probed, SHOWN_MAX, UPDATE_REQUIRED, clean, evaluate, local_tailscale, probe_with};
use pitwall_cli::machine_ssh::{ENGINE_PLIST, MachineArgs, Mode, SCRIPT, ScriptRun, Values, assignments, job_path, ssh_args};
use pitwall_core::limits::{DEVICE_NAME_MAX, DISK_LOW_BYTES, GIT_MIN_VERSION, MACHINE_DISK_MIN_BYTES};
use pitwall_net::pairing::forbidden;

fn check<'a>(probed: &'a Probed, name: &str) -> &'a CheckLine {
    probed
        .checks
        .iter()
        .find(|line| line.name == name)
        .unwrap_or_else(|| panic!("no check {name} in {:?}", probed.checks))
}

fn names(probed: &Probed) -> Vec<&str> {
    probed.checks.iter().map(|line| line.name.as_str()).collect()
}

fn linux(lines: &[String]) -> Probed {
    evaluate(&stable_target(), &run_of(lines), Some(&client_status()), false)
}

/// 4.4, 4.5: every check of the table gives one line, in its order (the
/// Mac checks on a Mac, the Linux ones on Linux), and the end line says the
/// machine is ready, with its OS, arch, host name and tailnet address.
#[test]
fn e801b_probe_lines_parse() {
    let probed = linux(&linux_lines());
    let want: Vec<&str> = CHECKS
        .iter()
        .copied()
        .filter(|name| !["desktop", "icloud"].contains(name))
        .collect();
    assert_eq!(names(&probed), want);
    for line in &probed.checks {
        let optional = ["claude", "codex", "opencode", "curl", "engine"].contains(&line.name.as_str());
        assert_eq!(line.required, !optional, "{line:?}");
        if !["codex", "opencode"].contains(&line.name.as_str()) {
            assert!(line.ok, "{line:?}");
        }
    }
    assert!(!check(&probed, "codex").ok, "no codex there");
    assert_eq!(check(&probed, "system").value, "linux arm64");
    assert!(check(&probed, "git").value.contains("2.43.0"), "{:?}", check(&probed, "git"));
    assert_eq!(
        probed.end,
        EndLine {
            ready: true,
            os: "linux".into(),
            arch: "arm64".into(),
            host_name: NAME.into(),
            address: ADDRESS.into(),
            engine: String::new(),
        }
    );
    assert_eq!((probed.user.as_str(), probed.home.as_str()), ("marc", "/home/marc"));

    let mac = evaluate(&stable_target(), &run_of(&mac_lines()), Some(&client_status()), false);
    let want: Vec<&str> = CHECKS
        .iter()
        .copied()
        .filter(|name| !["systemd", "linger", "curl"].contains(name))
        .collect();
    assert_eq!(names(&mac), want);
    assert!(mac.end.ready, "{:?}", mac.checks);
    assert_eq!((mac.end.os.as_str(), mac.end.arch.as_str()), ("macos", "arm64"));

    let built = linux(&with(&linux_lines(), "engine ", "engine 4cba0d8b1234"));
    assert_eq!(built.end.engine, "4cba0d8b1234");
    assert!(check(&built, "engine").ok);
    assert!(
        check(&built, "engine").text.contains("4cba0d8b1234"),
        "{:?}",
        check(&built, "engine")
    );
}

/// 4.5: one JSON object per line, the keys in the order of 4.5.
#[test]
fn e801b_json_lines() {
    let line = CheckLine {
        name: "gh".into(),
        ok: false,
        required: true,
        value: String::new(),
        text: "gh is needed on build-box: the engine finds git and gh together.".into(),
        command: "sudo apt install gh".into(),
    };
    let json = line.json();
    assert!(!json.contains('\n'));
    let value: serde_json::Value = serde_json::from_str(&json).expect("JSON");
    assert_eq!(
        value,
        serde_json::json!({"kind": "check", "name": "gh", "ok": false, "required": true, "value": "",
            "text": "gh is needed on build-box: the engine finds git and gh together.", "command": "sudo apt install gh"})
    );
    let keys = [
        "\"kind\"",
        "\"name\"",
        "\"ok\"",
        "\"required\"",
        "\"value\"",
        "\"text\"",
        "\"command\"",
    ];
    let places: Vec<usize> = keys.iter().map(|key| json.find(key).expect("a key")).collect();
    assert!(places.windows(2).all(|pair| pair[0] < pair[1]), "{json}");

    let end = EndLine {
        ready: true,
        os: "linux".into(),
        arch: "arm64".into(),
        host_name: NAME.into(),
        address: ADDRESS.into(),
        engine: String::new(),
    };
    let json = end.json();
    let value: serde_json::Value = serde_json::from_str(&json).expect("JSON");
    assert_eq!(
        value,
        serde_json::json!({"kind": "end", "ready": true, "os": "linux", "arch": "arm64", "host_name": NAME,
            "address": ADDRESS, "engine": ""})
    );
    let keys = [
        "\"kind\"",
        "\"ready\"",
        "\"os\"",
        "\"arch\"",
        "\"host_name\"",
        "\"address\"",
        "\"engine\"",
    ];
    let places: Vec<usize> = keys.iter().map(|key| json.find(key).expect("a key")).collect();
    assert!(places.windows(2).all(|pair| pair[0] < pair[1]), "{json}");
}

fn shown_ok(text: &str) -> bool {
    !text.chars().any(|c| c.is_control() || forbidden(c))
}

/// Rule 5: every value of the machine that the tool shows loses its control
/// characters and the scalars of the name rule, and is cut to 200
/// characters; the host name to `DEVICE_NAME_MAX`, `machine` when empty.
#[test]
fn e801b_values_cleaned() {
    assert_eq!(clean("a\u{7}b\u{202e}c\u{1b}[31m"), "abc[31m");
    assert_eq!(clean("zero\u{200c}joiner"), "zero\u{200c}joiner", "U+200C is allowed");
    assert_eq!(clean(&"x".repeat(300)).chars().count(), SHOWN_MAX);
    assert_eq!(clean(&"é".repeat(300)), "é".repeat(SHOWN_MAX));

    let mut status = machine_status();
    status["Self"]["HostName"] = serde_json::json!(format!("\u{202e}evil\u{7}{}", "h".repeat(60)));
    let lines = with(&linux_lines(), "tailscale ", &tailscale_line(&status));
    let lines = with(&lines, "user ", "user ma\u{1b}rc\u{2066}");
    let lines = with(&lines, "linger ", "linger no");
    let lines = with(&lines, "sudo ", "sudo no");
    let lines = with(
        &lines,
        "tool claude ",
        &format!("tool claude 2.1\u{1b}[2J\u{200f}{}", "9".repeat(400)),
    );
    let lines = with(&lines, "tool git ", "tool git git version 1.0\u{85}");
    let probed = linux(&lines);
    for line in &probed.checks {
        assert!(shown_ok(&line.value) && shown_ok(&line.text) && shown_ok(&line.command), "{line:?}");
        assert!(line.value.chars().count() <= SHOWN_MAX, "{line:?}");
    }
    let linger = check(&probed, "linger");
    assert!(!linger.ok);
    assert!(linger.text.contains("marc"), "the user, cleaned: {linger:?}");
    assert!(
        check(&probed, "claude").value.starts_with("2.1[2J9"),
        "{:?}",
        check(&probed, "claude")
    );
    assert!(shown_ok(&probed.end.host_name));
    assert!(probed.end.host_name.starts_with("evil"), "{}", probed.end.host_name);
    assert_eq!(probed.end.host_name.chars().count(), DEVICE_NAME_MAX);

    let mut unnamed = machine_status();
    unnamed["Self"]["HostName"] = serde_json::json!("\u{202e}");
    let probed = linux(&with(&linux_lines(), "tailscale ", &tailscale_line(&unnamed)));
    assert_eq!(probed.end.host_name, "machine");
}

/// Rule 5: what the script prints is untrusted: a line is split at its
/// first space, a value that fails its check counts as missing, and a line
/// the tool does not know changes nothing.
#[test]
fn e801b_untrusted_values_checked() {
    let probed = linux(&with(&linux_lines(), "disk_kib ", "disk_kib lots"));
    assert!(!check(&probed, "disk").ok);
    assert!(!probed.end.ready);

    let probed = linux(&with(&linux_lines(), "os ", "os linux; rm -rf /"));
    assert!(!check(&probed, "system").ok);
    assert!(!probed.end.ready);

    let probed = linux(&with(&linux_lines(), "arch ", "arch arm64 x"));
    assert!(!check(&probed, "system").ok);

    let probed = linux(&with(&linux_lines(), "tailscale ", "tailscale {\"BackendState\": \"Running\""));
    assert!(!check(&probed, "tailscale").ok);
    assert!(!check(&probed, "tailnet").ok);

    let probed = linux(&with(&linux_lines(), "root ", "root mine; touch /tmp/x"));
    assert!(!check(&probed, "root").ok);

    let mut lines = linux_lines();
    lines.insert(2, "garbage".into());
    lines.insert(3, "unknown_word some text".into());
    let probed = linux(&lines);
    assert!(probed.end.ready, "unknown lines change nothing: {:?}", probed.checks);

    // The build of an engine there is shown cleaned too.
    let probed = linux(&with(&linux_lines(), "engine ", "engine \u{7}"));
    assert!(shown_ok(&probed.end.engine));
}

/// `ssh` passes only for the status 0 and the line `end ok`; an output that
/// was cut fails it too. Then the machine is not ready.
#[test]
fn e801b_ssh_failure() {
    let failed = evaluate(
        &stable_target(),
        &ScriptRun {
            status: Some(255),
            lines: Vec::new(),
            cut: false,
        },
        Some(&client_status()),
        false,
    );
    let ssh = check(&failed, "ssh");
    assert!(!ssh.ok && ssh.required);
    assert!(
        ssh.text
            .starts_with("Bastion cannot reach build-box with SSH. `ssh build-box` must work in a terminal with a key, with no password."),
        "{ssh:?}"
    );
    assert_eq!(ssh.command, "ssh build-box true");
    assert!(!failed.end.ready);

    let no_end = linux(&with(&linux_lines(), "end ", ""));
    assert!(!check(&no_end, "ssh").ok);
    assert!(!no_end.end.ready);

    let mut cut = run_of(&linux_lines());
    cut.cut = true;
    let probed = evaluate(&stable_target(), &cut, Some(&client_status()), false);
    assert!(!check(&probed, "ssh").ok);
    assert!(!probed.end.ready);

    let killed = ScriptRun {
        status: None,
        ..run_of(&linux_lines())
    };
    assert!(!check(&evaluate(&stable_target(), &killed, Some(&client_status()), false), "ssh").ok);
}

/// 4.4 `system`: Apple silicon Macs and Linux arm64 or x86_64 only.
#[test]
fn e801b_system_check() {
    let x86 = linux(&with(&linux_lines(), "arch ", "arch x86_64"));
    assert!(check(&x86, "system").ok);
    let intel_mac = evaluate(
        &stable_target(),
        &run_of(&with(&mac_lines(), "arch ", "arch x86_64")),
        Some(&client_status()),
        false,
    );
    let system = check(&intel_mac, "system");
    assert!(!system.ok);
    assert_eq!(
        system.text,
        "Bastion runs on Apple silicon Macs and on Linux (arm64 or x86_64). build-box is macos x86_64."
    );
    assert!(!intel_mac.end.ready);
    let other = linux(&with(&linux_lines(), "os ", "os other"));
    assert!(!check(&other, "system").ok);
}

/// 4.4 `tailscale`: missing, or not `Running`, each with its text.
#[test]
fn e801b_tailscale_states() {
    let missing = linux(&with(&linux_lines(), "tailscale ", "tailscale missing"));
    let line = check(&missing, "tailscale");
    assert!(!line.ok && line.required);
    assert_eq!(line.text, "Tailscale is not installed on build-box.");
    let mut stopped = machine_status();
    stopped["BackendState"] = serde_json::json!("Stopped");
    let stopped = linux(&with(&linux_lines(), "tailscale ", &tailscale_line(&stopped)));
    assert_eq!(check(&stopped, "tailscale").text, "Tailscale is not connected on build-box.");
    assert!(!stopped.end.ready);
}

/// D1: the machine's user is not the client's: refused, with its text.
#[test]
fn e801b_tailnet_other_user() {
    let mut other = machine_status();
    other["Self"]["UserID"] = serde_json::json!(7);
    let probed = linux(&with(&linux_lines(), "tailscale ", &tailscale_line(&other)));
    let tailnet = check(&probed, "tailnet");
    assert!(!tailnet.ok && tailnet.required);
    assert_eq!(
        tailnet.text,
        "build-box is not on your tailnet as your own user. Bastion connects only to machines of your tailnet and user."
    );
    assert!(!probed.end.ready);

    // The machine's own word is not trusted: the client's peer says another user.
    let mut client = client_status();
    client["Peer"]["nodekey:7"]["UserID"] = serde_json::json!(7);
    let probed = evaluate(&stable_target(), &run_of(&linux_lines()), Some(&client), false);
    assert!(!check(&probed, "tailnet").ok);

    // No status of the client at all.
    let probed = evaluate(&stable_target(), &run_of(&linux_lines()), None, false);
    assert!(!check(&probed, "tailnet").ok);
    assert!(!probed.end.ready);
}

/// D1: a machine with a Tailscale tag (its own word, or the client's peer).
#[test]
fn e801b_tailnet_tagged() {
    let mut tagged = machine_status();
    tagged["Self"]["Tags"] = serde_json::json!(["tag:server"]);
    let probed = linux(&with(&linux_lines(), "tailscale ", &tailscale_line(&tagged)));
    let tailnet = check(&probed, "tailnet");
    assert!(!tailnet.ok);
    assert_eq!(
        tailnet.text,
        "build-box has a Tailscale tag. Log it in as your own user, with no tag."
    );

    let mut client = client_status();
    client["Peer"]["nodekey:7"]["Tags"] = serde_json::json!(["tag:server"]);
    let probed = evaluate(&stable_target(), &run_of(&linux_lines()), Some(&client), false);
    assert!(!check(&probed, "tailnet").ok);

    let mut empty = machine_status();
    empty["Self"]["Tags"] = serde_json::json!([]);
    let probed = linux(&with(&linux_lines(), "tailscale ", &tailscale_line(&empty)));
    assert!(check(&probed, "tailnet").ok, "an empty list of tags is no tag");
}

/// D1: the client's own `Peer` map must hold the machine's IPv4, and the
/// machine's addresses must be tailnet addresses with one IPv4.
#[test]
fn e801b_tailnet_peer_missing() {
    let mut client = client_status();
    client["Peer"] = serde_json::json!({});
    let probed = evaluate(&stable_target(), &run_of(&linux_lines()), Some(&client), false);
    assert!(!check(&probed, "tailnet").ok);
    assert!(!probed.end.ready);

    let mut client = client_status();
    client["Peer"]["nodekey:7"]["TailscaleIPs"] = serde_json::json!(["100.64.0.8"]);
    let probed = evaluate(&stable_target(), &run_of(&linux_lines()), Some(&client), false);
    assert!(!check(&probed, "tailnet").ok);

    for addresses in [
        serde_json::json!(["192.168.1.5"]),
        serde_json::json!(["fd7a:115c:a1e0::7"]),
        serde_json::json!(["100.128.0.7"]),
        serde_json::json!([]),
    ] {
        let mut status = machine_status();
        status["Self"]["TailscaleIPs"] = addresses.clone();
        let mut client = client_status();
        client["Peer"]["nodekey:7"]["TailscaleIPs"] = addresses.clone();
        let probed = evaluate(
            &stable_target(),
            &run_of(&with(&linux_lines(), "tailscale ", &tailscale_line(&status))),
            Some(&client),
            false,
        );
        assert!(!check(&probed, "tailnet").ok, "{addresses}");
        assert_eq!(probed.end.address, "", "{addresses}");
    }
    // The top of 100.64.0.0/10 is a tailnet address.
    let mut status = machine_status();
    status["Self"]["TailscaleIPs"] = serde_json::json!(["100.127.255.254"]);
    let mut client = client_status();
    client["Peer"]["nodekey:7"]["TailscaleIPs"] = serde_json::json!(["100.127.255.254"]);
    let probed = evaluate(
        &stable_target(),
        &run_of(&with(&linux_lines(), "tailscale ", &tailscale_line(&status))),
        Some(&client),
        false,
    );
    assert!(check(&probed, "tailnet").ok);
    assert_eq!(probed.end.address, "100.127.255.254");
}

/// Rule 2: the local `tailscale` of the tool: the list of `ws.rs`, plus the
/// one of Homebrew; the probe takes the first that answers.
#[tokio::test]
async fn e801b_homebrew_tailscale() {
    let list = local_tailscale();
    for program in [
        "tailscale",
        "/usr/local/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
    ] {
        assert!(list.contains(&PathBuf::from(program)), "{program} in {list:?}");
    }

    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    fake.reply("probe", &linux_lines());
    fake.client(&client_status());
    let args = MachineArgs {
        ssh_name: NAME.into(),
        ..MachineArgs::default()
    };
    let programs = [dir.path().join("no-such-tailscale"), fake.tailscale.clone()];
    let probed = probe_with(&fake.programs, &programs, &args, false).await.expect("the probe");
    assert!(probed.end.ready, "{:?}", probed.checks);
    assert!(check(&probed, "tailnet").ok);
}

/// `MACHINE_DISK_MIN_BYTES` free on the volume of the root, at the limit
/// and one KiB below; "low" below `DISK_LOW_BYTES`, as `doctor` warns.
#[test]
fn e801b_disk_at_limit() {
    assert_eq!(MACHINE_DISK_MIN_BYTES % 1024, 0);
    assert_eq!(DISK_LOW_BYTES % 1024, 0);
    let at = linux(&with(
        &linux_lines(),
        "disk_kib ",
        &format!("disk_kib {}", MACHINE_DISK_MIN_BYTES / 1024),
    ));
    let disk = check(&at, "disk");
    assert!(disk.ok && disk.required, "{disk:?}");
    assert!(format!("{} {}", disk.value, disk.text).contains("low"), "{disk:?}");
    assert!(at.end.ready);

    let below = linux(&with(
        &linux_lines(),
        "disk_kib ",
        &format!("disk_kib {}", MACHINE_DISK_MIN_BYTES / 1024 - 1),
    ));
    let disk = check(&below, "disk");
    assert!(!disk.ok);
    assert!(
        disk.text.starts_with("build-box has ") && disk.text.contains("Bastion needs"),
        "{disk:?}"
    );
    assert!(!below.end.ready);

    let not_low = linux(&with(&linux_lines(), "disk_kib ", &format!("disk_kib {}", DISK_LOW_BYTES / 1024)));
    let disk = check(&not_low, "disk");
    assert!(disk.ok && !format!("{} {}", disk.value, disk.text).contains("low"), "{disk:?}");
    let low = linux(&with(
        &linux_lines(),
        "disk_kib ",
        &format!("disk_kib {}", DISK_LOW_BYTES / 1024 - 1),
    ));
    let disk = check(&low, "disk");
    assert!(disk.ok && format!("{} {}", disk.value, disk.text).contains("low"), "{disk:?}");
}

/// `GIT_MIN_VERSION`: git at the limit passes, one minor version below
/// fails with its text; a git that is not there fails.
#[test]
fn e801b_git_at_limit() {
    let (major, minor) = GIT_MIN_VERSION;
    let git = |version: &str| linux(&with(&linux_lines(), "tool git ", &format!("tool git {version}")));
    for version in [
        format!("git version {major}.{minor}.0"),
        format!("git version {major}.{minor}.0 (Apple Git-130)"),
        format!("git version {}.0.0", major + 1),
    ] {
        let probed = git(&version);
        assert!(check(&probed, "git").ok, "{version}");
        assert!(probed.end.ready);
    }
    for version in [
        format!("git version {major}.{}.9", minor - 1),
        "-".to_string(),
        "not a version".to_string(),
    ] {
        let probed = git(&version);
        let line = check(&probed, "git");
        assert!(!line.ok && line.required, "{version}");
        assert_eq!(line.text, format!("git {major}.{minor} or later is needed on build-box."));
        assert!(!probed.end.ready);
    }
}

/// 4.4 `gh`: required, the engine runs no git command without it.
#[test]
fn e801b_gh_required() {
    let probed = linux(&with(&linux_lines(), "tool gh ", "tool gh -"));
    let gh = check(&probed, "gh");
    assert!(!gh.ok && gh.required);
    assert_eq!(gh.text, "gh is needed on build-box: the engine finds git and gh together.");
    assert!(!probed.end.ready);
    // The agents and curl are shown, not required.
    let probed = linux(&with(
        &with(&linux_lines(), "tool claude ", "tool claude -"),
        "tool curl ",
        "tool curl -",
    ));
    assert!(!check(&probed, "claude").ok && !check(&probed, "claude").required);
    assert!(!check(&probed, "curl").ok && !check(&probed, "curl").required);
    assert!(probed.end.ready);
}

/// Rule 9: with `--update` only `ssh`, `system`, `root`, `git` and `gh`
/// are required; the others are shown.
#[test]
fn e801b_update_checks() {
    let lines = with(&linux_lines(), "tailscale ", "tailscale missing");
    let lines = with(&lines, "disk_kib ", "disk_kib 1");
    let lines = with(&lines, "linger ", "linger no");
    let lines = with(&lines, "sudo ", "sudo no");
    let fresh = evaluate(&stable_target(), &run_of(&lines), None, false);
    assert!(!fresh.end.ready);
    let update = evaluate(&stable_target(), &run_of(&lines), None, true);
    assert!(update.end.ready, "{:?}", update.checks);
    for line in &update.checks {
        assert_eq!(line.required, UPDATE_REQUIRED.contains(&line.name.as_str()), "{line:?}");
    }
    assert!(!check(&update, "tailscale").ok, "shown as it is");
    let no_gh = evaluate(&stable_target(), &run_of(&with(&lines, "tool gh ", "tool gh -")), None, true);
    assert!(!no_gh.end.ready);
}

/// 4.4 `root`, and rule 7: `missing writable` passes with the test options
/// only; `missing` passes with sudo; another owner never.
#[test]
fn e801b_test_root_writable() {
    let lines = with(&with(&linux_lines(), "root ", "root missing writable"), "sudo ", "sudo no");
    let test = evaluate(&test_target(), &run_of(&lines), Some(&client_status()), false);
    assert!(check(&test, "root").ok, "{:?}", check(&test, "root"));
    assert!(test.end.ready);
    let stable = evaluate(&stable_target(), &run_of(&lines), Some(&client_status()), false);
    let root = check(&stable, "root");
    assert!(!root.ok && root.required);
    assert_eq!(root.text, "/opt/pitwall is missing, and sudo needs a password there.");
    assert_eq!(root.command, "sudo mkdir -p /opt/pitwall && sudo chown $USER /opt/pitwall");
    assert!(!stable.end.ready);

    let with_sudo = linux(&with(&linux_lines(), "root ", "root missing"));
    assert!(check(&with_sudo, "root").ok, "install makes it with sudo -n");
    let other = linux(&with(&linux_lines(), "root ", "root other"));
    let root = check(&other, "root");
    assert!(!root.ok);
    assert_eq!(root.text, "/opt/pitwall belongs to another user.");
    assert_eq!(root.command, "sudo chown $USER /opt/pitwall");
}

/// 4.4 on a Mac: someone logged in to the desktop, iCloud Drive off for
/// Desktop and Documents, each with its text.
#[test]
fn e801b_mac_checks() {
    let mac = |lines: Vec<String>| evaluate(&stable_target(), &run_of(&lines), Some(&client_status()), false);
    let nobody = mac(with(&mac_lines(), "desktop ", "desktop no"));
    let desktop = check(&nobody, "desktop");
    assert!(!desktop.ok && desktop.required);
    assert!(
        desktop.text.starts_with("Nobody is logged in to the desktop of build-box."),
        "{desktop:?}"
    );
    assert!(!nobody.end.ready);
    for value in ["1 0", "0 1", "1 1", "x"] {
        let synced = mac(with(&mac_lines(), "icloud ", &format!("icloud {value}")));
        let icloud = check(&synced, "icloud");
        assert!(!icloud.ok, "{value}");
        assert!(
            icloud.text.starts_with("iCloud syncs Desktop and Documents on build-box."),
            "{icloud:?}"
        );
    }
    // On Linux: systemd and linger; linger passes with sudo (install turns it on).
    let no_systemd = linux(&with(&linux_lines(), "systemd ", "systemd no"));
    assert!(!check(&no_systemd, "systemd").ok);
    let linger_by_sudo = linux(&with(&linux_lines(), "linger ", "linger no"));
    assert!(check(&linger_by_sudo, "linger").ok);
    let no_linger = linux(&with(&with(&linux_lines(), "linger ", "linger no"), "sudo ", "sudo no"));
    let linger = check(&no_linger, "linger");
    assert!(!linger.ok);
    assert_eq!(linger.command, "sudo loginctl enable-linger $USER");
}

/// Rule 4: one probe sends the assignments of the mode `probe` (with the
/// PATH of the macOS template) and then the script, on the ssh line.
#[tokio::test]
async fn e801b_probe_sends_assignments_and_script() {
    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    fake.reply("probe", &linux_lines());
    fake.client(&client_status());
    let args = MachineArgs {
        ssh_name: NAME.into(),
        ..MachineArgs::default()
    };
    let probed = probe_with(&fake.programs, std::slice::from_ref(&fake.tailscale), &args, false)
        .await
        .expect("the probe");
    assert!(probed.end.ready, "{:?}", probed.checks);
    assert_eq!(fake.order(), vec!["ssh probe".to_string()], "one run, nothing else changes");
    let values = Values {
        job_path: job_path(ENGINE_PLIST).expect("the PATH of the template"),
        ..Values::default()
    };
    let mut want = assignments(Mode::Probe, &stable_target(), &values)
        .expect("the assignments")
        .into_bytes();
    want.extend_from_slice(SCRIPT.as_bytes());
    assert_eq!(fake.ssh_stdin(1), want);
    let line: Vec<String> = ssh_args(&stable_target())
        .iter()
        .map(|arg| arg.to_string_lossy().into_owned())
        .collect();
    assert_eq!(fake.ssh_args(1), line);
}

fn pitwall(args: &[&str]) -> std::process::Output {
    std::process::Command::new(env!("CARGO_BIN_EXE_pitwall"))
        .args(args)
        .output()
        .expect("pitwall runs")
}

/// Rule 1 and rule 7 through the tool: `pitwall: not an SSH name` and the
/// status 2, nothing on standard output, nothing run.
#[test]
fn e801b_bad_name_status_2() {
    let out = pitwall(&["machine", "probe", "a;b"]);
    assert_eq!(out.status.code(), Some(2), "{}", String::from_utf8_lossy(&out.stderr));
    assert_eq!(String::from_utf8_lossy(&out.stderr).trim_end(), "pitwall: not an SSH name");
    assert!(out.stdout.is_empty());

    let out = pitwall(&["--root", "/tmp/pw-p8", "machine", "probe", NAME]);
    assert_eq!(
        out.status.code(),
        Some(2),
        "a test option alone: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(String::from_utf8_lossy(&out.stderr).starts_with("pitwall: "));
    assert!(out.stdout.is_empty());
}
