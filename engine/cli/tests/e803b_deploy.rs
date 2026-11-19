//! Acceptance tests of card E803b: `deploy-host.sh <ssh host>` does its
//! remote work through `pitwall machine install --update`, and its dry run
//! prints that command line (CONTRACTS-8.md 5.4, D2). Only dry runs: no
//! host is touched. The forms `--local`, `--dry-run --local` and
//! `--print-plist` keep their code, and the tests of card E13a pass as they
//! are.
#![cfg(target_os = "macos")]

use std::path::PathBuf;
use std::process::Command;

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

/// The printed steps: the lines that start with `+ `.
fn steps(out: &str) -> Vec<String> {
    out.lines().filter_map(|line| line.strip_prefix("+ ")).map(str::to_string).collect()
}

/// The words of the step that runs `pitwall machine <command> <host>`.
fn tool_line(out: &str, command: &str, host: &str) -> Vec<String> {
    let needle = format!(" machine {command} {host}");
    let line = steps(out)
        .into_iter()
        .find(|step| step.contains(&needle))
        .unwrap_or_else(|| panic!("no step runs `pitwall machine {command} {host}` in:\n{out}"));
    line.split_whitespace().map(str::to_string).collect()
}

/// The value after `option` in a command line.
fn option<'a>(words: &'a [String], option: &str) -> Option<&'a str> {
    words
        .iter()
        .position(|word| word == option)
        .and_then(|at| words.get(at + 1))
        .map(String::as_str)
}

/// 5.4: the dry run prints the line of the tool that the real run would
/// run: `pitwall machine install <host> --update --programs <folder of the
/// fresh build>`, after the build; the remote work has no ssh or scp of the
/// script's own.
#[test]
fn e803b_dry_run_prints_tool_line() {
    let (ok, out, stderr) = deploy(&["--dry-run", "build-box"]);
    assert!(ok, "stderr: {stderr}");
    let words = tool_line(&out, "install", "build-box");
    assert!(
        words.iter().any(|word| word.ends_with("/pitwall")),
        "the tool of the fresh build runs it: {words:?}"
    );
    assert!(words.contains(&"--update".to_string()), "{words:?}");
    let programs = option(&words, "--programs").unwrap_or_else(|| panic!("no --programs in {words:?}"));
    assert!(!programs.is_empty());
    assert!(!words.contains(&"--now".to_string()), "no --now unless asked");
    assert!(!words.contains(&"--device-name".to_string()), "a deploy makes no token");
    for test_option in ["--root", "--port", "--label-suffix"] {
        assert!(!words.contains(&test_option.to_string()), "{test_option} without --test: {words:?}");
    }
    let all = steps(&out);
    let build = all
        .iter()
        .position(|step| step.contains("cargo build --release"))
        .unwrap_or_else(|| panic!("no build in:\n{out}"));
    let tool = all
        .iter()
        .position(|step| step.contains(" machine install build-box"))
        .expect("the tool line");
    assert!(build < tool, "the build comes first:\n{out}");
    assert!(all[build].contains("PITWALL_BUILD="), "{}", all[build]);
    assert!(
        !all.iter().any(|step| step.starts_with("ssh ") || step.starts_with("scp ")),
        "the remote work is the tool's alone (D2):\n{out}"
    );

    let (ok, out, stderr) = deploy(&["--dry-run", "--now", "build-box"]);
    assert!(ok, "stderr: {stderr}");
    assert!(tool_line(&out, "install", "build-box").contains(&"--now".to_string()));
}

/// 5.4: `--test` passes the test options of the test engine of today:
/// `--root /opt/pitwall-test --port 7434 --label-suffix test`.
#[test]
fn e803b_dry_run_test_engine_options() {
    let (ok, out, stderr) = deploy(&["--dry-run", "--test", "build-box"]);
    assert!(ok, "stderr: {stderr}");
    let words = tool_line(&out, "install", "build-box");
    assert_eq!(option(&words, "--root"), Some("/opt/pitwall-test"), "{words:?}");
    assert_eq!(option(&words, "--port"), Some("7434"), "{words:?}");
    assert_eq!(option(&words, "--label-suffix"), Some("test"), "{words:?}");
    assert!(words.contains(&"--update".to_string()));
}

/// 5.4: `--remove` is `pitwall machine remove`, with the test options for
/// `--test`.
#[test]
fn e803b_dry_run_remove_calls_the_tool() {
    let (ok, out, stderr) = deploy(&["--dry-run", "--remove", "build-box"]);
    assert!(ok, "stderr: {stderr}");
    let words = tool_line(&out, "remove", "build-box");
    assert!(!words.contains(&"--root".to_string()), "{words:?}");
    assert!(
        !steps(&out).iter().any(|step| step.starts_with("ssh ")),
        "the remote work is the tool's alone:\n{out}"
    );
    let (ok, out, stderr) = deploy(&["--dry-run", "--test", "--remove", "build-box"]);
    assert!(ok, "stderr: {stderr}");
    let words = tool_line(&out, "remove", "build-box");
    assert_eq!(option(&words, "--root"), Some("/opt/pitwall-test"), "{words:?}");
    assert_eq!(option(&words, "--label-suffix"), Some("test"));
}
