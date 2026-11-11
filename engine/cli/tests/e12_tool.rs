//! Acceptance tests of card E12: `pitwall frames --json` and the first
//! checks of `pitwall doctor`. CONTRACTS.md sections 2.4 and 9.2.
//! `term attach` needs a running engine: the lead tests it with card E11.

use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::Command;

use pitwall_cli::doctor::run_checks;
use pitwall_cli::frames::{Direction, frame_to_json};
use pitwall_core::Paths;

fn frames_dir() -> PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/frames")
}

fn manifest() -> Vec<serde_json::Value> {
    serde_json::from_slice::<serde_json::Value>(
        &std::fs::read(frames_dir().join("manifest.json")).expect("manifest"),
    )
    .expect("JSON")
    .as_array()
    .expect("a list")
    .clone()
}

fn direction(entry: &serde_json::Value) -> Direction {
    if entry["direction"] == "client" {
        Direction::Client
    } else {
        Direction::Host
    }
}

#[test]
fn e12_every_golden_frame_becomes_one_line_of_json() {
    for entry in manifest() {
        let file = entry["file"].as_str().expect("file");
        let frame = std::fs::read(frames_dir().join(file)).expect("frame");
        let line =
            frame_to_json(&frame, direction(&entry)).unwrap_or_else(|e| panic!("{file}: {e}"));
        assert!(!line.contains('\n'), "{file}: one line");
        let json: serde_json::Value =
            serde_json::from_str(&line).unwrap_or_else(|e| panic!("{file}: not JSON: {e}"));
        assert_eq!(json["kind"], entry["kind"], "{file}");

        if entry["kind"] == "message" {
            assert_eq!(json["direction"], entry["direction"], "{file}");
            let body = entry["body"].as_str().expect("body");
            // proto3 JSON names are lowerCamelCase: resume_reset becomes resumeReset.
            let mut camel = String::new();
            let mut upper = false;
            for c in body.chars() {
                if c == '_' {
                    upper = true;
                } else if upper {
                    camel.push(c.to_ascii_uppercase());
                    upper = false;
                } else {
                    camel.push(c);
                }
            }
            assert!(
                json["message"].get(&camel).is_some(),
                "{file}: no {camel} in {line}"
            );
            if let Some(expect) = entry.get("json").and_then(|j| j.as_object()) {
                for (pointer, value) in expect {
                    assert_eq!(
                        json.pointer(pointer),
                        Some(value),
                        "{file}: {pointer} in {line}"
                    );
                }
            }
        } else {
            assert_eq!(json["flags"], entry["flags"], "{file}");
            assert_eq!(json["stream"], entry["stream"], "{file}");
            assert_eq!(json["epoch"], entry["epoch"], "{file}");
            assert_eq!(
                json["offset"], entry["offset"],
                "{file}: the offset is a string of digits"
            );
            assert_eq!(json["payload_len"], entry["payload_len"], "{file}");
            assert!(
                json["payload"].is_string(),
                "{file}: the payload is base64 text"
            );
        }
    }
}

#[test]
fn e12_a_terminal_frame_has_exactly_the_form_of_the_contract() {
    let frame = std::fs::read(frames_dir().join("term_input.bin")).expect("frame");
    let line = frame_to_json(&frame, Direction::Client).expect("JSON");
    let json: serde_json::Value = serde_json::from_str(&line).expect("JSON");
    assert_eq!(
        json,
        serde_json::json!({ "kind": "terminal", "flags": 1, "stream": 7, "epoch": 3, "offset": "0", "payload_len": 7, "payload": "bHMgLWxhDQ==" })
    );
}

#[test]
fn e12_a_bad_frame_is_an_error_with_its_cause() {
    assert!(frame_to_json(&[], Direction::Host).is_err());
    assert!(frame_to_json(&[0x07, 1, 2], Direction::Host).is_err());
    assert!(
        frame_to_json(&[0x01, 0xff, 0xff], Direction::Host).is_err(),
        "bytes that are not protobuf"
    );
    let error = frame_to_json(&[0x02, 0, 1], Direction::Host)
        .expect_err("a terminal frame shorter than its header");
    assert!(!error.is_empty());
}

#[test]
fn e12_the_tool_prints_frames_as_json() {
    let tool = env!("CARGO_BIN_EXE_pitwall");
    let dir = frames_dir();
    let output = Command::new(tool)
        .args(["frames", "--json", "--from", "host"])
        .arg(dir.join("host_welcome.bin"))
        .arg(dir.join("term_output.bin"))
        .output()
        .expect("the tool runs");
    assert!(
        output.status.success(),
        "stderr: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    let text = String::from_utf8(output.stdout).expect("utf-8");
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines.len(), 2, "one line for each file: {text}");
    let welcome: serde_json::Value = serde_json::from_str(lines[0]).expect("JSON");
    assert_eq!(
        welcome.pointer("/message/welcome/hostName"),
        Some(&serde_json::json!("Home Mac"))
    );
    let output_frame: serde_json::Value = serde_json::from_str(lines[1]).expect("JSON");
    assert_eq!(output_frame["offset"], "44000000");

    let hello = Command::new(tool)
        .args(["frames", "--json", "--from", "client"])
        .arg(dir.join("client_hello.bin"))
        .output()
        .expect("the tool runs");
    assert!(hello.status.success());
    assert!(String::from_utf8_lossy(&hello.stdout).contains("\"hello\""));

    // A file that is not a frame: an error on stderr, and a status that is not 0.
    let bad = Command::new(tool)
        .args(["frames", "--json", "--from", "host"])
        .arg(dir.join("manifest.json"))
        .output()
        .expect("the tool runs");
    assert!(!bad.status.success());
    assert!(!bad.stderr.is_empty());
}

#[tokio::test]
async fn e12_doctor_runs_the_four_first_checks_in_order() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path());

    // Nothing exists yet.
    let checks = run_checks(&paths).await;
    let names: Vec<&str> = checks.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(
        names,
        ["state-folder", "engine", "free-disk", "terminal-count"]
    );
    assert!(!checks[0].ok, "no state folder");
    assert!(!checks[1].ok, "no engine");
    assert!(
        checks.iter().all(|c| !c.detail.is_empty()),
        "every check says what it found: {checks:?}"
    );

    // A state folder with the wrong mode.
    std::fs::create_dir_all(paths.state()).expect("mkdir");
    std::fs::set_permissions(paths.state(), std::fs::Permissions::from_mode(0o755)).expect("chmod");
    assert!(!run_checks(&paths).await[0].ok, "mode 0755 is too open");

    // The right mode.
    std::fs::set_permissions(paths.state(), std::fs::Permissions::from_mode(0o700)).expect("chmod");
    let checks = run_checks(&paths).await;
    assert!(checks[0].ok, "{:?}", checks[0]);
    assert!(!checks[1].ok, "still no engine");
    assert!(
        checks[3].detail.chars().any(|c| c.is_ascii_digit()),
        "terminal-count shows numbers: {:?}",
        checks[3]
    );
}

#[test]
fn e12_the_tool_doctor_fails_when_a_check_fails() {
    let dir = tempfile::tempdir().expect("temp dir");
    let output = Command::new(env!("CARGO_BIN_EXE_pitwall"))
        .arg("--root")
        .arg(dir.path())
        .arg("doctor")
        .output()
        .expect("the tool runs");
    assert!(
        !output.status.success(),
        "no engine and no state folder: the status is not 0"
    );
    let text = String::from_utf8_lossy(&output.stdout);
    for name in ["state-folder", "engine", "free-disk", "terminal-count"] {
        assert!(text.contains(name), "no line for {name}: {text}");
    }
}
