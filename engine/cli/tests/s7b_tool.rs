//! Shared change S1, second part (card S7b, lead): the command line of the
//! tool knows the entries of CONTRACTS-7.md 8.2 for `pair` and `token list`.

use std::process::Command;

const TOOL: &str = env!("CARGO_BIN_EXE_pitwall");

#[test]
fn s7b_pair_and_token_list_are_commands() {
    for args in [
        vec!["pair", "--help"],
        vec!["pair", "new", "--help"],
        vec!["pair", "list", "--help"],
        vec!["pair", "allow", "--help"],
        vec!["pair", "deny", "--help"],
        vec!["pair", "end", "--help"],
        vec!["token", "list", "--help"],
    ] {
        let output = Command::new(TOOL).args(&args).output().expect("the tool runs");
        assert!(
            output.status.success(),
            "pitwall {args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
    }
    // `allow` and `deny` need the device ID.
    let output = Command::new(TOOL).args(["pair", "allow"]).output().expect("the tool runs");
    assert_eq!(output.status.code(), Some(1));
    // With no engine, `pair` says so in one line.
    let empty = tempfile::tempdir().expect("temp dir");
    let output = Command::new(TOOL)
        .arg("--root")
        .arg(empty.path())
        .args(["pair", "list"])
        .output()
        .expect("the tool runs");
    assert_eq!(output.status.code(), Some(1));
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(stderr.starts_with("pitwall: ") && stderr.lines().count() == 1, "{stderr}");
}
