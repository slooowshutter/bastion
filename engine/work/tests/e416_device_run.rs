//! Card E416: `run_device_command` on a Local engine (CONTRACTS-4.md 14.5,
//! rules 2 to 9). `device_run::run` is called directly, with a temp folder
//! as the home folder.

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use bastion_core::limits::{
    DEVICE_COMMAND_MAX_BYTES, DEVICE_CWD_MAX_BYTES, DEVICE_OUTPUT_MAX_BYTES, DEVICE_RUN_MAX_TIMEOUT, STOP_STEP_WAIT, TOOL_DRAIN,
};
use bastion_protocol::pb;
use bastion_work::device_run::run;

/// No run of this file may take longer than this, even when it is built wrongly.
const RUN_WAIT: Duration = Duration::from_secs(30);
/// Room for a loaded machine above the times that the contract gives.
const SLACK: Duration = Duration::from_secs(3);
/// Printed before the part of the output that a test compares, so that a
/// profile of the login shell that prints something does not count.
const BEGIN: &str = "@@BEGIN@@";

fn home() -> (tempfile::TempDir, PathBuf) {
    let dir = tempfile::tempdir().expect("temp dir");
    // `pwd -P` gives the real path (on macOS /var is /private/var).
    let real = dir.path().canonicalize().expect("canonical home");
    (dir, real)
}

fn command(command: &str, cwd: &str, timeout_s: u32) -> pb::RunDeviceCommand {
    pb::RunDeviceCommand {
        command: command.to_string(),
        cwd: cwd.to_string(),
        timeout_s,
    }
}

async fn run_ok(request: &pb::RunDeviceCommand, home: &Path) -> (pb::DeviceRunResult, Duration) {
    let start = Instant::now();
    let result = tokio::time::timeout(RUN_WAIT, run(request, home))
        .await
        .expect("the run ended in time")
        .expect("the run is accepted");
    (result, start.elapsed())
}

async fn refused(request: &pb::RunDeviceCommand, home: &Path) {
    let result = tokio::time::timeout(RUN_WAIT, run(request, home))
        .await
        .expect("the run ended in time");
    match result {
        Err(error) => assert_eq!(error.code, pb::ErrorCode::InvalidArgument, "{error}"),
        Ok(result) => panic!("accepted, but must be INVALID_ARGUMENT: {result:?}"),
    }
}

/// The output after the line `BEGIN`.
fn body(output: &str) -> &str {
    let marker = format!("{BEGIN}\n");
    let at = output.find(&marker).unwrap_or_else(|| panic!("no {BEGIN} in {output:?}"));
    &output[at + marker.len()..]
}

/// The login shell of this user in the user database (the last field of its entry).
fn login_shell() -> String {
    let uid = std::process::Command::new("id").arg("-u").output().expect("id -u");
    let uid = String::from_utf8(uid.stdout).expect("utf-8").trim().to_string();
    let entry = if cfg!(target_os = "macos") {
        std::process::Command::new("id").arg("-P").arg(&uid).output().expect("id -P")
    } else {
        std::process::Command::new("getent")
            .arg("passwd")
            .arg(&uid)
            .output()
            .expect("getent passwd")
    };
    let entry = String::from_utf8(entry.stdout).expect("utf-8");
    entry.trim().rsplit(':').next().expect("a shell field").to_string()
}

fn base_name(program: &str) -> String {
    let name = program.trim().trim_start_matches('-');
    Path::new(name)
        .file_name()
        .map(|name| name.to_string_lossy().into_owned())
        .unwrap_or_default()
}

fn pid_alive(pid: &str) -> bool {
    std::process::Command::new("kill")
        .arg("-0")
        .arg(pid)
        .stderr(std::process::Stdio::null())
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

/// The bytes that the login shell prints by itself (profiles), usually none.
async fn noise(home: &Path) -> usize {
    let (result, _) = run_ok(&command("true", "", 10), home).await;
    result.output.len()
}

#[tokio::test]
async fn e416_runs_in_the_login_shell() {
    let (_dir, home) = home();
    let shell = login_shell();
    // The login shell reads the profile of `home` (never the one of the
    // owner of this Mac): `HOME` is `home` (14.5 rule 5). A profile that
    // prints something comes before the marker.
    let profile = "echo 'hello from the profile'\nBASTION_E416_PROFILE=read\nexport BASTION_E416_PROFILE\n";
    for name in [".zprofile", ".bash_profile", ".profile"] {
        std::fs::write(home.join(name), profile).expect("a profile");
    }
    let request = command(
        &format!("echo {BEGIN}; echo \"$0\"; echo \"$TERM\"; echo \"$HOME\"; echo \"$BASTION_E416_PROFILE\""),
        "",
        10,
    );
    let (result, _) = run_ok(&request, &home).await;
    assert_eq!(result.exit_code, Some(0), "{result:?}");
    let lines: Vec<&str> = body(&result.output).lines().collect();
    assert_eq!(lines.len(), 4, "{lines:?}");
    assert_eq!(base_name(lines[0]), base_name(&shell), "the shell of the user database");
    assert_eq!(lines[1], "dumb");
    assert_eq!(lines[2], home.to_str().expect("UTF-8"));
    assert_eq!(lines[3], "read", "the profile of the home folder was not read");
    assert!(!result.timed_out);
    assert!(!result.output_cut);
    assert_eq!(result.signal, "");
}

#[tokio::test]
async fn e416_exit_code() {
    let (_dir, home) = home();
    let (result, _) = run_ok(&command("exit 7", "", 10), &home).await;
    assert_eq!(result.exit_code, Some(7));
    assert_eq!(result.signal, "");
    assert!(!result.timed_out);

    let (result, _) = run_ok(&command("true", "", 10), &home).await;
    assert_eq!(result.exit_code, Some(0));
    assert_eq!(result.signal, "");

    let (result, _) = run_ok(&command("false", "", 10), &home).await;
    assert_eq!(result.exit_code, Some(1));
}

#[tokio::test]
async fn e416_signal_name() {
    let (_dir, home) = home();
    let (result, _) = run_ok(&command("kill -KILL $$", "", 10), &home).await;
    assert_eq!(result.exit_code, None, "{result:?}");
    assert_eq!(result.signal, "SIGKILL");
    assert!(!result.timed_out);

    let (result, _) = run_ok(&command("kill -TERM $$", "", 10), &home).await;
    assert_eq!(result.exit_code, None, "{result:?}");
    assert_eq!(result.signal, "SIGTERM");
    assert!(!result.timed_out);
}

#[tokio::test]
async fn e416_stdout_and_stderr_in_order() {
    let (_dir, home) = home();
    let request = command(
        &format!("echo {BEGIN}; echo one; echo two 1>&2; echo three; echo four 1>&2; printf five"),
        "",
        10,
    );
    let (result, _) = run_ok(&request, &home).await;
    assert_eq!(result.exit_code, Some(0));
    assert_eq!(body(&result.output), "one\ntwo\nthree\nfour\nfive");
}

#[tokio::test]
async fn e416_output_cut() {
    let (_dir, home) = home();
    let before = noise(&home).await;
    let print = |count: usize| format!("head -c {count} /dev/zero | tr '\\0' a");

    // Exactly the limit: all of it, not cut.
    let (result, _) = run_ok(&command(&print(DEVICE_OUTPUT_MAX_BYTES - before), "", 20), &home).await;
    assert_eq!(result.exit_code, Some(0));
    assert_eq!(result.output.len(), DEVICE_OUTPUT_MAX_BYTES);
    assert!(!result.output_cut);

    // One byte more: the limit is kept, the rest is dropped.
    let (result, _) = run_ok(&command(&print(DEVICE_OUTPUT_MAX_BYTES - before + 1), "", 20), &home).await;
    assert_eq!(result.exit_code, Some(0));
    assert_eq!(result.output.len(), DEVICE_OUTPUT_MAX_BYTES);
    assert!(result.output_cut);

    // Much more than a pipe holds: it is read to the end, so the program exits by itself.
    let (result, elapsed) = run_ok(&command(&format!("{}; exit 3", print(DEVICE_OUTPUT_MAX_BYTES * 8)), "", 20), &home).await;
    assert_eq!(result.exit_code, Some(3), "{:?}", result.signal);
    assert!(!result.timed_out);
    assert_eq!(result.output.len(), DEVICE_OUTPUT_MAX_BYTES);
    assert!(result.output.ends_with('a'));
    assert!(result.output_cut);
    assert!(elapsed < Duration::from_secs(10), "{elapsed:?}");
}

#[tokio::test]
async fn e416_time_limit_stops_the_group() {
    let (_dir, home) = home();
    let pid_file = home.join("pid");
    // The shell and its child ignore SIGTERM, so only the SIGKILL to the group stops them.
    let request = command(&format!("trap '' TERM; sleep 30 & echo $! > '{}'; wait", pid_file.display()), "", 1);
    let (result, elapsed) = run_ok(&request, &home).await;
    assert!(result.timed_out, "{result:?}");
    // The shell may end on its own once its child got SIGTERM: only timed_out and the end of the group count.
    let least = Duration::from_secs(1) + STOP_STEP_WAIT;
    assert!(elapsed >= least, "{elapsed:?}");
    assert!(result.duration_ms >= least.as_millis() as u64, "{}", result.duration_ms);
    assert!(elapsed < least + TOOL_DRAIN + SLACK, "{elapsed:?}");

    // The child in the background is gone too: the group got the signal.
    let pid = std::fs::read_to_string(&pid_file).expect("the pid file").trim().to_string();
    let gone_by = Instant::now() + Duration::from_secs(3);
    while pid_alive(&pid) && Instant::now() < gone_by {
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(!pid_alive(&pid), "the child {pid} still runs");

    // A program that stops at SIGTERM ends at the first step.
    let start = Instant::now();
    let (result, _) = run_ok(&command("sleep 30", "", 1), &home).await;
    assert!(result.timed_out, "{result:?}");
    assert_eq!(result.exit_code, None);
    assert!(start.elapsed() < Duration::from_secs(1) + TOOL_DRAIN + SLACK);
}

#[tokio::test]
async fn e416_cwd_home_and_tilde() {
    let (_dir, home) = home();
    std::fs::create_dir_all(home.join("sub/deeper")).expect("folders");
    let pwd = format!("echo {BEGIN}; pwd -P");
    let cases = [
        (String::new(), home.clone()),
        ("~".to_string(), home.clone()),
        ("~/sub".to_string(), home.join("sub")),
        ("~/sub/deeper".to_string(), home.join("sub/deeper")),
        (home.join("sub").display().to_string(), home.join("sub")),
    ];
    for (cwd, want) in cases {
        let (result, _) = run_ok(&command(&pwd, &cwd, 10), &home).await;
        assert_eq!(result.exit_code, Some(0), "cwd {cwd:?}");
        assert_eq!(body(&result.output), format!("{}\n", want.display()), "cwd {cwd:?}");
    }
}

#[tokio::test]
async fn e416_cwd_tilde_user_is_refused() {
    let (_dir, home) = home();
    std::fs::create_dir_all(home.join("sub")).expect("folder");
    for cwd in ["~root", "~root/", "~nobody/sub", "sub", "./sub", "~sub"] {
        refused(&command("true", cwd, 10), &home).await;
    }
}

#[tokio::test]
async fn e416_cwd_must_exist() {
    let (_dir, home) = home();
    std::fs::write(home.join("a-file"), b"x").expect("a file");
    let missing = home.join("missing").display().to_string();
    let a_file = home.join("a-file").display().to_string();
    for cwd in [missing.as_str(), a_file.as_str(), "~/missing", "~/a-file"] {
        refused(&command("true", cwd, 10), &home).await;
    }
}

#[tokio::test]
async fn e416_command_rules() {
    let (_dir, home) = home();
    // Exactly the limit runs.
    let at_limit = format!("true #{}", "x".repeat(DEVICE_COMMAND_MAX_BYTES - "true #".len()));
    assert_eq!(at_limit.len(), DEVICE_COMMAND_MAX_BYTES);
    let (result, _) = run_ok(&command(&at_limit, "", 10), &home).await;
    assert_eq!(result.exit_code, Some(0));

    // One more byte, a NUL, and empty are refused.
    let past = format!("{at_limit}x");
    refused(&command(&past, "", 10), &home).await;
    refused(&command("echo a\0b", "", 10), &home).await;
    refused(&command("", "", 10), &home).await;
}

#[tokio::test]
async fn e416_cwd_max_bytes() {
    let (_dir, home) = home();
    let padded = |len: usize| {
        let base = home.display().to_string();
        format!("{base}{}", "/".repeat(len - base.len()))
    };
    // macOS takes no path of PATH_MAX (1,024) bytes, the value of the limit, so
    // the longest folder that the system takes is one byte below it.
    let longest = padded(DEVICE_CWD_MAX_BYTES - 1);
    let (result, _) = run_ok(&command(&format!("echo {BEGIN}; pwd -P"), &longest, 10), &home).await;
    assert_eq!(result.exit_code, Some(0));
    assert_eq!(body(&result.output), format!("{}\n", home.display()));

    // One past the limit, and a NUL, are refused.
    refused(&command("true", &padded(DEVICE_CWD_MAX_BYTES + 1), 10), &home).await;
    let with_nul = format!("{}\0", home.display());
    refused(&command("true", &with_nul, 10), &home).await;
}

#[tokio::test]
async fn e416_timeout_rules() {
    let (_dir, home) = home();
    let max = u32::try_from(DEVICE_RUN_MAX_TIMEOUT.as_secs()).expect("fits u32");
    refused(&command("true", "", 0), &home).await;
    refused(&command("true", "", max + 1), &home).await;

    let (result, _) = run_ok(&command("true", "", 1), &home).await;
    assert_eq!(result.exit_code, Some(0));
    assert!(!result.timed_out);
    let (result, _) = run_ok(&command("true", "", max), &home).await;
    assert_eq!(result.exit_code, Some(0));
    assert!(!result.timed_out);
}

#[tokio::test]
async fn e416_stdin_is_empty() {
    let (_dir, home) = home();
    // `cat` ends at once on /dev/null; on an open pipe it would wait for the time limit.
    let request = command(&format!("echo {BEGIN}; cat; echo \"rc=$?\""), "", 5);
    let (result, elapsed) = run_ok(&request, &home).await;
    assert!(!result.timed_out, "{result:?}");
    assert_eq!(result.exit_code, Some(0));
    assert_eq!(body(&result.output), "rc=0\n");
    assert!(elapsed < Duration::from_secs(4), "{elapsed:?}");
}

#[tokio::test]
async fn e416_background_child_does_not_hold_it() {
    let (_dir, home) = home();
    let pid_file = home.join("pid");
    let request = command(
        &format!("sleep 30 & echo $! > '{}'; echo {BEGIN}; echo hi", pid_file.display()),
        "",
        20,
    );
    let (result, elapsed) = run_ok(&request, &home).await;
    // The child holds the pipe; the run still ends about TOOL_DRAIN after the shell.
    if let Ok(pid) = std::fs::read_to_string(&pid_file) {
        let _ = std::process::Command::new("kill").arg(pid.trim()).status();
    }
    assert_eq!(result.exit_code, Some(0), "{result:?}");
    assert!(!result.timed_out);
    assert_eq!(body(&result.output), "hi\n");
    assert!(elapsed < TOOL_DRAIN + SLACK, "{elapsed:?}");
}
