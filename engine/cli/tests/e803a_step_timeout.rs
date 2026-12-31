//! Acceptance test of card E803a: `MACHINE_STEP_TIMEOUT` (CONTRACTS-8.md
//! 4.1 rule 6, 12): one copy or one run of the script in `install` that
//! goes past its wait is killed, and its step fails. The real wait is 900
//! seconds, so the test gives a short one through `install_within`, the
//! form of `install_with` that takes the wait (`install_with` passes
//! `MACHINE_STEP_TIMEOUT`).

#[path = "support/machine_fakes.rs"]
mod machine_fakes;

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use bastion_cli::machine_install::{InstallArgs, install_within};
use bastion_cli::machine_ssh::MachineArgs;
use bastion_core::BUILD;
use bastion_core::limits::{MACHINE_STEP_TIMEOUT, MACHINE_TURN_WAIT};
use machine_fakes::{FakeMachine, NAME, client_status, gone_soon, linux_lines, script, temp};

/// A folder for `--programs` with the programs of a Linux arm64 machine.
fn programs_folder(top: &Path) -> PathBuf {
    let folder = top.join("programs/linux-arm64");
    std::fs::create_dir_all(&folder).expect("folder");
    script(&folder.join("bastiond"), "exit 0");
    script(&folder.join("bastion"), "exit 0");
    std::fs::write(folder.join("BUILD"), format!("{BUILD}\n")).expect("write BUILD");
    top.join("programs")
}

fn machine(dir: &Path) -> FakeMachine {
    let fake = FakeMachine::new(dir);
    fake.reply("probe", &linux_lines());
    fake.reply("root", &["step root".to_string(), "end ok".into()]);
    fake.reply("install", &["step programs".to_string()]);
    fake.client(&client_status());
    fake
}

/// The last step line that the tool wrote: (name, state).
fn last_step(out: &[u8]) -> (String, String) {
    let text = String::from_utf8_lossy(out);
    let line = text
        .lines()
        .rev()
        .filter_map(|line| serde_json::from_str::<serde_json::Value>(line).ok())
        .find(|line| line["kind"] == "step")
        .expect("a step line");
    (
        line["name"].as_str().unwrap_or_default().to_string(),
        line["state"].as_str().unwrap_or_default().to_string(),
    )
}

/// The wait of a step. The good steps before the one that hangs have it too:
/// with one second they went past it on a busy Mac.
const STEP_WAIT: Duration = Duration::from_secs(5);

#[tokio::test]
async fn e803a_step_timeout() {
    assert!(MACHINE_STEP_TIMEOUT > MACHINE_TURN_WAIT, "one step holds the wait for the turns");
    let args = |dir: &Path| InstallArgs {
        machine: MachineArgs {
            ssh_name: NAME.into(),
            ..MachineArgs::default()
        },
        programs: Some(programs_folder(dir)),
        ..InstallArgs::default()
    };

    // The run of the script in the mode install does not end.
    let dir = temp();
    let fake = machine(dir.path());
    fake.hang("install");
    let tool = dir.path().join("bastion");
    let (mut out, mut log) = (Vec::new(), Vec::new());
    let started = Instant::now();
    let passed = install_within(
        &fake.programs,
        std::slice::from_ref(&fake.tailscale),
        &tool,
        &args(dir.path()),
        STEP_WAIT,
        &mut out,
        &mut log,
    )
    .await;
    assert!(!passed);
    assert!(started.elapsed() < Duration::from_secs(20), "{:?}", started.elapsed());
    assert_eq!(last_step(&out), ("install".to_string(), "fail".to_string()));
    let runs = fake.order().iter().filter(|run| run.starts_with("ssh ")).count();
    let pid = fake.ssh_pid(runs).expect("the run of install");
    assert!(gone_soon(pid), "the ssh process of the step was killed");

    // The copy does not end.
    let dir = temp();
    let fake = machine(dir.path());
    fake.hang("scp");
    let (mut out, mut log) = (Vec::new(), Vec::new());
    let started = Instant::now();
    let passed = install_within(
        &fake.programs,
        std::slice::from_ref(&fake.tailscale),
        &tool,
        &args(dir.path()),
        STEP_WAIT,
        &mut out,
        &mut log,
    )
    .await;
    assert!(!passed);
    assert!(started.elapsed() < Duration::from_secs(20));
    assert_eq!(last_step(&out), ("copy".to_string(), "fail".to_string()));
    assert!(!fake.order().iter().any(|run| run == "ssh install"));
}
