//! The tool ends quietly when its reader closes the pipe (found on the 14:
//! `pitwall chat read | grep -q` printed a panic).

use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};

#[test]
fn lead_a_closed_pipe_ends_the_tool_with_no_panic() {
    let frames = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/frames");
    let files: Vec<_> = std::fs::read_dir(&frames)
        .expect("the golden frames")
        .map(|entry| entry.expect("an entry").path())
        .filter(|path| path.file_name().is_some_and(|name| name.to_string_lossy().starts_with("client_")))
        .collect();
    // Enough lines to pass the buffer of a pipe.
    let mut args: Vec<std::ffi::OsString> = vec!["frames".into(), "--from".into(), "client".into()];
    for _ in 0..200 {
        args.extend(files.iter().map(|path| path.clone().into_os_string()));
    }
    let mut child = Command::new(env!("CARGO_BIN_EXE_pitwall"))
        .args(&args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("the tool starts");
    let mut first = String::new();
    BufReader::new(child.stdout.take().expect("stdout"))
        .read_line(&mut first)
        .expect("one line");
    // The reader goes away here, as `head -1` does.
    let output = child.wait_with_output().expect("the tool ends");
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(!first.is_empty());
    assert!(!stderr.contains("panicked"), "stderr: {stderr}");
    assert_eq!(output.status.code(), Some(141));
}
