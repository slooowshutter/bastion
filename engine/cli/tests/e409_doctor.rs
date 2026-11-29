//! Acceptance test of card E409: the doctor check `secrets`
//! (CONTRACTS-4.md section 17, the file form of 7.1).
//!
//! The files are written by hand in a temp root, with their modes set
//! here, so the check is tested on its own, with no store and no engine.

use std::os::unix::fs::PermissionsExt;
use std::path::Path;

use bastion_cli::doctor::{Check, check_secrets};
use bastion_core::Paths;

/// The text of a file that does not parse (section 17).
const DOES_NOT_PARSE: &str =
    "The secrets file does not parse. Move it away; the engine then starts with no secrets, and each server asks for its secret again.";

const SERVER: &str = "0b9f6f55-4a8e-4c44-9a59-1f2d7c5e8a10";

fn set_mode(path: &Path, mode: u32) {
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).expect("set the mode");
}

/// A value that no detail may hold, made fresh for each run.
fn marker() -> String {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("a clock after 1970")
        .as_nanos();
    format!("pw-marker-{:x}-{:x}", nanos, std::process::id())
}

/// A file of the form of 7.1 with three slots, each holding the marker.
fn secrets_file(marker: &str) -> String {
    serde_json::json!({
        "version": 1,
        "secrets": {
            format!("{SERVER}/env:API_KEY"): marker,
            format!("{SERVER}/header"): format!("Bearer {marker}"),
            format!("{SERVER}/oauth"): format!("{{\"access_token\":\"{marker}\"}}"),
        }
    })
    .to_string()
}

/// The numbers written in a detail, with the temp folder taken out first
/// (its random name can hold digits).
fn numbers_in(detail: &str, top: &Path) -> Vec<String> {
    let mut text = detail.to_string();
    for form in [top.to_path_buf(), std::fs::canonicalize(top).unwrap_or_else(|_| top.to_path_buf())] {
        text = text.replace(&*form.to_string_lossy(), "");
    }
    text.split(|c: char| !c.is_ascii_digit())
        .filter(|part| !part.is_empty())
        .map(str::to_string)
        .collect()
}

fn assert_no_value(check: &Check, marker: &str) {
    assert!(!check.detail.contains(marker), "the detail holds a secret value: {}", check.detail);
    assert!(
        !check.detail.contains("Bearer"),
        "the detail holds a secret value: {}",
        check.detail
    );
}

#[test]
fn e409_doctor_check_secrets() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path().join("root"));
    let state = paths.state();
    std::fs::create_dir_all(&state).expect("state folder");
    let folder = state.join("secrets");
    let file = folder.join("secrets.json");
    let marker = marker();

    // No folder `state/secrets/`: it passes.
    let check = check_secrets(&paths);
    assert_eq!(check.name, "secrets");
    assert!(check.ok, "no folder must pass: {}", check.detail);

    // The folder with mode 0700 and no file: it passes.
    std::fs::create_dir(&folder).expect("secrets folder");
    set_mode(&folder, 0o700);
    let check = check_secrets(&paths);
    assert_eq!(check.name, "secrets");
    assert!(check.ok, "a folder 0700 with no file must pass: {}", check.detail);

    // A file of mode 0600 that parses: it passes, names the count of slots
    // (three) and holds no value.
    std::fs::write(&file, secrets_file(&marker)).expect("secrets file");
    set_mode(&file, 0o600);
    let check = check_secrets(&paths);
    assert_eq!(check.name, "secrets");
    assert!(check.ok, "a file 0600 that parses must pass: {}", check.detail);
    assert!(
        numbers_in(&check.detail, dir.path()).contains(&"3".to_string()),
        "the detail names the count of slots: {}",
        check.detail
    );
    assert_no_value(&check, &marker);

    // The folder with mode 0755: it fails, and says what is wrong.
    set_mode(&folder, 0o755);
    let check = check_secrets(&paths);
    assert_eq!(check.name, "secrets");
    assert!(!check.ok, "a folder 0755 must fail: {}", check.detail);
    assert!(!check.detail.is_empty(), "a failed check says what is wrong");
    assert_no_value(&check, &marker);
    set_mode(&folder, 0o700);

    // The file with mode 0644: it fails, and says what is wrong.
    set_mode(&file, 0o644);
    let check = check_secrets(&paths);
    assert_eq!(check.name, "secrets");
    assert!(!check.ok, "a file 0644 must fail: {}", check.detail);
    assert!(!check.detail.is_empty(), "a failed check says what is wrong");
    assert_no_value(&check, &marker);

    // A file of mode 0600 that does not parse: it fails with the fixed text.
    let whole = secrets_file(&marker);
    std::fs::write(&file, &whole[..whole.len() - 2]).expect("cut secrets file");
    set_mode(&file, 0o600);
    let check = check_secrets(&paths);
    assert_eq!(check.name, "secrets");
    assert!(!check.ok, "a file that does not parse must fail: {}", check.detail);
    assert!(check.detail.contains(DOES_NOT_PARSE), "the fixed text: {}", check.detail);
    assert_no_value(&check, &marker);
}
