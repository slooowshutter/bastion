//! Acceptance tests of card E13a: the draft of `deploy/deploy-host.sh` and
//! the LaunchAgent file. ARCHITECTURE.md section 4.3. The real run on a Mac
//! is the work of the lead (card E13).
#![cfg(target_os = "macos")]

use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};

fn repo() -> PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .expect("the repository")
}

fn deploy(args: &[&str]) -> (bool, String, String) {
    let output = Command::new("/bin/bash")
        .arg(repo().join("deploy/deploy-host.sh"))
        .args(args)
        .output()
        .expect("bash runs");
    (
        output.status.success(),
        String::from_utf8_lossy(&output.stdout).to_string(),
        String::from_utf8_lossy(&output.stderr).to_string(),
    )
}

/// The plist as JSON, through `plutil`. It fails when the text is not a valid plist.
fn plist_json(plist: &str) -> serde_json::Value {
    let mut child = Command::new("/usr/bin/plutil")
        .args(["-convert", "json", "-o", "-", "-"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("plutil runs");
    child.stdin.take().expect("stdin").write_all(plist.as_bytes()).expect("write");
    let output = child.wait_with_output().expect("plutil ends");
    assert!(
        output.status.success(),
        "not a valid plist: {}\n{plist}",
        String::from_utf8_lossy(&output.stdout)
    );
    serde_json::from_slice(&output.stdout).expect("JSON from plutil")
}

#[test]
fn e13a_the_plist_of_the_test_engine() {
    let (ok, plist, stderr) = deploy(&["--print-plist", "--test", "--local"]);
    assert!(ok, "stderr: {stderr}");
    let json = plist_json(&plist);
    let home = std::env::var("HOME").expect("HOME");
    let root = format!("{home}/.bastion-test");

    assert_eq!(json["Label"], "com.marclamy.bastion.engine.test");
    assert_eq!(
        json["ProgramArguments"],
        serde_json::json!([format!("{root}/bin/bastiond"), "--role", "host", "--root", root, "--port", "7434"]),
        "absolute paths, and the fixed path of the binary"
    );
    assert_eq!(json["RunAtLoad"], true);
    assert_eq!(
        json["KeepAlive"],
        serde_json::json!({ "SuccessfulExit": false }),
        "start again after a crash, stay down after a clean stop"
    );
    assert_eq!(json["ProcessType"], "Interactive");
    assert_eq!(json["LimitLoadToSessionType"], "Aqua");
    assert_eq!(json["AbandonProcessGroup"], true);
    assert_eq!(json["ExitTimeOut"], 30);
    assert_eq!(json["ThrottleInterval"], 5);
    assert_eq!(json["SoftResourceLimits"]["NumberOfFiles"], 65536);
    assert_eq!(json["WorkingDirectory"], home.as_str());
    assert!(
        json["EnvironmentVariables"]["PATH"]
            .as_str()
            .expect("PATH")
            .contains("/opt/homebrew/bin")
    );
    assert_eq!(json["EnvironmentVariables"]["LANG"], "en_US.UTF-8");
    assert_eq!(json["StandardOutPath"], format!("{root}/state/bastiond.out.log").as_str());
    assert_eq!(json["StandardErrorPath"], format!("{root}/state/bastiond.err.log").as_str());
    assert!(json.get("EnablePressuredExit").is_none());
}

#[test]
fn e13a_the_plist_of_the_stable_engine() {
    let (ok, plist, stderr) = deploy(&["--print-plist", "--local"]);
    assert!(ok, "stderr: {stderr}");
    let json = plist_json(&plist);
    let home = std::env::var("HOME").expect("HOME");
    assert_eq!(json["Label"], "com.marclamy.bastion.engine");
    assert_eq!(
        json["ProgramArguments"][0],
        format!("{home}/.bastion/bin/bastiond").as_str(),
        "--local uses the root with no sudo"
    );
    assert_eq!(json["ProgramArguments"][6], "7433");

    let (ok, plist, stderr) = deploy(&["--print-plist", "home-mac"]);
    assert!(ok, "stderr: {stderr}");
    let remote = plist_json(&plist);
    assert_eq!(
        remote["ProgramArguments"][0], "/opt/bastion/bin/bastiond",
        "a host over SSH uses /opt/bastion"
    );
    assert_eq!(remote["ProgramArguments"][4], "/opt/bastion");
}

#[test]
fn e13a_a_dry_run_prints_every_step_and_changes_nothing() {
    let home = std::env::var("HOME").expect("HOME");
    let agent = PathBuf::from(&home).join("Library/LaunchAgents/com.marclamy.bastion.engine.test.plist");
    let existed = agent.exists();

    let (ok, out, stderr) = deploy(&["--dry-run", "--test", "--local"]);
    assert!(ok, "stderr: {stderr}");
    let steps: Vec<&str> = out.lines().filter(|l| l.starts_with("+ ")).collect();
    let position = |needle: &str| {
        steps
            .iter()
            .position(|s| s.contains(needle))
            .unwrap_or_else(|| panic!("no step with {needle:?} in:\n{out}"))
    };

    let build = position("cargo build --release");
    assert!(
        steps[build].contains("BASTION_BUILD="),
        "the build string is set at compile time: {}",
        steps[build]
    );
    let sign = position("codesign");
    let rename = position(&format!(
        "mv -f {home}/.bastion-test/bin/bastiond.new {home}/.bastion-test/bin/bastiond"
    ));
    let bootout = position("launchctl bootout");
    let bootstrap = position("launchctl bootstrap");
    let doctor = position("doctor");
    assert!(
        build < sign && sign < rename,
        "build, then sign the new file, then rename it over the fixed path"
    );
    assert!(
        rename < bootout && bootout < bootstrap && bootstrap < doctor,
        "replace the binary, then start the job again, then check"
    );
    assert!(
        steps[bootstrap].contains("gui/"),
        "the job belongs to the desktop session: {}",
        steps[bootstrap]
    );
    assert!(steps[bootstrap].contains("com.marclamy.bastion.engine.test.plist"));
    assert!(position("bastion.new") > build, "the tool is replaced in the same way");
    assert!(!out.contains("sudo"), "--local needs no sudo");

    assert_eq!(agent.exists(), existed, "a dry run wrote the LaunchAgent file");
    assert!(
        !PathBuf::from(&home).join(".bastion-test/bin/bastiond.new").exists(),
        "a dry run copied a binary"
    );
}

#[test]
fn e13a_bad_arguments_are_refused() {
    let (ok, _, stderr) = deploy(&["--dry-run"]);
    assert!(!ok, "no target");
    assert!(!stderr.is_empty());
    let (ok, _, _) = deploy(&["--dry-run", "--local", "home-mac"]);
    assert!(!ok, "--local and a host at once");
    let (ok, _, _) = deploy(&["--dry-run", "--no-such-option", "--local"]);
    assert!(!ok, "an unknown option");
}

/// Found by the checker of part 2: the engine was stopped while its Keeper
/// lived. So it left its terminals to the Keeper, and they then ended by a
/// hang-up, with no stop sequence. The Keeper goes first, then a pause in
/// which the engine sees that, then the engine.
#[test]
fn e13a_the_keeper_stops_before_its_engine() {
    for args in [
        ["--dry-run", "--test", "--remove", "--local"],
        ["--dry-run", "--test", "--restart-keeper", "--local"],
    ] {
        let (ok, out, stderr) = deploy(&args);
        assert!(ok, "stderr: {stderr}");
        let steps: Vec<&str> = out.lines().filter(|l| l.starts_with("+ ")).collect();
        let position = |start: &str, end: &str| {
            steps
                .iter()
                .position(|s| s.starts_with(start) && s.ends_with(end))
                .unwrap_or_else(|| panic!("no step {start} ... {end} in:\n{out}"))
        };
        let keeper = position("+ launchctl bootout", "/com.marclamy.bastion.keeper.test");
        let keeper_gone = position("+ /bin/sh -c", "/com.marclamy.bastion.keeper.test");
        let pause = position("+ sleep ", "");
        let engine = position("+ launchctl bootout", "/com.marclamy.bastion.engine.test");
        assert!(
            keeper < keeper_gone && keeper_gone < pause && pause < engine,
            "{args:?}: the Keeper, then the pause, then the engine:\n{out}"
        );
        // KEEPER_RETRY is 1 second: the pause is longer.
        let seconds: f64 = steps[pause]["+ sleep ".len()..].parse().expect("a number of seconds");
        assert!(seconds > bastion_core::limits::KEEPER_RETRY.as_secs_f64(), "{}", steps[pause]);
    }
}

/// `bastion doctor` is green with no Keeper, because a Local engine has
/// none by design. A deploy is not: its last step fails when the Keeper
/// does not hold the terminals. The step is taken from the dry run and
/// run here with a script in the place of `bastion`.
#[test]
fn e13a_a_deploy_fails_when_no_keeper_holds_the_terminals() {
    let home = std::env::var("HOME").expect("HOME");
    let (ok, out, stderr) = deploy(&["--dry-run", "--test", "--local"]);
    assert!(ok, "stderr: {stderr}");
    let step = out
        .lines()
        .rfind(|line| line.starts_with("+ /bin/sh -c ") && line.contains("doctor"))
        .unwrap_or_else(|| panic!("no doctor step in:\n{out}"));
    let arguments = format!(" sh {home}/.bastion-test/bin/bastion {home}/.bastion-test ");
    let script = &step["+ /bin/sh -c ".len()..step.rfind(&arguments).expect("the arguments of the step")];

    let dir = tempfile::tempdir().expect("temp dir");
    let fake = dir.path().join("bastion");
    std::fs::write(&fake, "#!/bin/sh\ncat \"$(dirname \"$0\")/doctor.out\"\n").expect("script");
    std::fs::set_permissions(&fake, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    let check = |keeper_line: &str| {
        std::fs::write(
            dir.path().join("doctor.out"),
            format!("ok    store       the store has version 1\n{keeper_line}\n"),
        )
        .expect("write");
        Command::new("/bin/sh")
            .args(["-c", script, "sh"])
            .arg(&fake)
            .arg(dir.path())
            .arg("/usr/bin:/bin")
            .output()
            .expect("sh runs")
    };
    let with = check("ok    keeper      the Keeper holds 0 descriptors");
    assert!(with.status.success(), "{}", String::from_utf8_lossy(&with.stderr));
    assert!(
        String::from_utf8_lossy(&with.stdout).contains("the Keeper holds 0 descriptors"),
        "the lines of doctor are shown"
    );
    let without = check("ok    keeper      no Keeper runs on this root: the terminals end with the engine");
    assert!(!without.status.success(), "a deploy with no Keeper was green");
    assert!(String::from_utf8_lossy(&without.stderr).contains("Keeper"));
}
