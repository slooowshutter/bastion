//! Card E22. The project file `bastion.json` and the rules of a settings
//! path (CONTRACTS-2.md sections 4 and 3.1). Only the disk.

use std::path::Path;

use bastion_core::EngineError;
use bastion_core::limits::PROJECT_FILE_MAX_BYTES;
use bastion_protocol::pb::{self, ErrorCode};

/// The name of the file, at the top of the main folder.
pub const PROJECT_FILE: &str = "bastion.json";

/// The six keys the engine writes, in the order of the contract (section 4).
/// Every other key of an old file is kept.
const KNOWN_KEYS: [&str; 6] = ["version", "baseBranch", "copyList", "sharedFolders", "setupCommand", "rebuildable"];

/// The copy of a project that has no file yet (section 3.2).
const DEFAULT_COPY_LIST: &str = ".env*";

/// What `read` found.
#[derive(Debug, Clone, PartialEq)]
pub enum FileState {
    /// No file.
    Missing,
    /// The settings of the file. A key that the file does not have has its
    /// default (`defaults`, with `base_branch` empty: the caller knows it).
    Good(pb::ProjectSettings),
    /// The file is there and cannot be read. One line that says why.
    Broken(String),
}

/// The default settings of a project with this base branch (3.2).
pub fn defaults(base_branch: &str) -> pb::ProjectSettings {
    pb::ProjectSettings {
        base_branch: base_branch.to_string(),
        copy_list: vec![DEFAULT_COPY_LIST.to_string()],
        shared_folders: Vec::new(),
        setup_command: String::new(),
        rebuildable: Vec::new(),
    }
}

/// `INVALID_ARGUMENT` when a path of `copy_list`, `shared_folders` or
/// `rebuildable` breaks the rule of 3.1, when `base_branch` is not empty and
/// breaks `check_branch_name`, or when `setup_command` holds a control
/// character. The message names the value. An empty `base_branch` is fine
/// here: it means "the branch of HEAD", and the caller fills it in.
pub fn check_settings(settings: &pb::ProjectSettings) -> Result<(), EngineError> {
    if !settings.base_branch.is_empty() {
        check_branch_name(&settings.base_branch)?;
    }
    for list in [&settings.copy_list, &settings.shared_folders, &settings.rebuildable] {
        for path in list {
            if !path_is_valid(path) {
                return Err(EngineError::invalid(format!(
                    "the settings path {path:?} is not a relative path without a . or .. or .git part"
                )));
            }
        }
    }
    if let Some(bad) = settings.setup_command.chars().find(|c| is_forbidden_control(*c)) {
        return Err(EngineError::invalid(format!(
            "the setup command holds the control character {:?}",
            bad
        )));
    }
    Ok(())
}

/// The rule of a branch name (CONTRACTS-2.md 3.1): 1 to 255 bytes, not
/// starting with `-`, no control character, no space, no `..`, and none of
/// `~ ^ : ? * [ \`. `INVALID_ARGUMENT` with the name in the message. Such a
/// name goes to git as an argument, so this check is a security check.
pub fn check_branch_name(name: &str) -> Result<(), EngineError> {
    let bytes = name.len();
    let forbidden = name
        .chars()
        .any(|c| c == ' ' || c == '~' || c == '^' || c == ':' || c == '?' || c == '*' || c == '[' || c == '\\' || is_forbidden_control(c));
    if bytes == 0 || bytes > 255 || name.starts_with('-') || name.contains("..") || forbidden {
        return Err(EngineError::invalid(format!("the branch name {name:?} is not a valid branch name")));
    }
    Ok(())
}

/// Reads `<main>/bastion.json`. Never an error: a file that cannot be read
/// is `Broken` (section 4 lists the cases, and `check_settings` is one).
pub fn read(main: &Path) -> FileState {
    use std::io::Read;
    use std::os::unix::fs::OpenOptionsExt;
    // NONBLOCK so that a link to a pipe does not wait for a writer. The kind
    // is checked on the open file: a device never ends, and a pipe never fills.
    let opened = std::fs::OpenOptions::new()
        .read(true)
        .custom_flags(rustix::fs::OFlags::NONBLOCK.bits() as i32)
        .open(main.join(PROJECT_FILE));
    let file = match opened {
        Ok(file) => file,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return FileState::Missing,
        Err(error) => return FileState::Broken(one_line(&format!("the project file cannot be read: {error}"))),
    };
    match file.metadata() {
        Ok(metadata) if !metadata.is_file() => return FileState::Broken("the project file is not a regular file".to_string()),
        Ok(metadata) if metadata.len() > PROJECT_FILE_MAX_BYTES => {
            return FileState::Broken(format!("the project file is larger than {PROJECT_FILE_MAX_BYTES} bytes"));
        }
        Ok(_) => {}
        Err(error) => return FileState::Broken(one_line(&format!("the project file cannot be read: {error}"))),
    }
    // One byte more than the limit shows a file that grew after the check.
    let mut text = String::new();
    if let Err(error) = file.take(PROJECT_FILE_MAX_BYTES + 1).read_to_string(&mut text) {
        return FileState::Broken(one_line(&format!("the project file cannot be read: {error}")));
    }
    if text.len() as u64 > PROJECT_FILE_MAX_BYTES {
        return FileState::Broken(format!("the project file is larger than {PROJECT_FILE_MAX_BYTES} bytes"));
    }
    match settings_from_text(&text) {
        Ok(settings) => FileState::Good(settings),
        Err(reason) => FileState::Broken(reason),
    }
}

/// Writes the five settings into `<main>/bastion.json`: `version` 1, the
/// keys in the order of the contract, 2 spaces of indent, a line end at the
/// end. A key of the old file that the engine does not know stays, after the
/// known ones, in the order of the names. An old file that `read` calls `Broken` is
/// never replaced: the answer is `FAILED_PRECONDITION` with its reason, and the
/// file stays as it is. A new file beside it, then a rename.
pub fn write(main: &Path, settings: &pb::ProjectSettings) -> Result<(), EngineError> {
    let state = read(main);
    let unknown = match state {
        FileState::Broken(reason) => return Err(EngineError::new(ErrorCode::FailedPrecondition, reason)),
        FileState::Missing => Vec::new(),
        FileState::Good(_) => unknown_keys(main)?,
    };

    let known = [
        ("version", serde_json::json!(1)),
        ("baseBranch", serde_json::Value::String(settings.base_branch.clone())),
        ("copyList", serde_json::json!(settings.copy_list)),
        ("sharedFolders", serde_json::json!(settings.shared_folders)),
        ("setupCommand", serde_json::Value::String(settings.setup_command.clone())),
        ("rebuildable", serde_json::json!(settings.rebuildable)),
    ];
    let mut entries: Vec<String> = known.iter().map(|(key, value)| entry(key, value)).collect();
    for (key, value) in &unknown {
        entries.push(entry(key, value));
    }
    let mut text = String::from("{\n");
    text.push_str(&entries.join(",\n"));
    text.push_str("\n}\n");
    write_atomically(main, &text)
}

/// The unknown keys of the old file, in the order of their names. The file is
/// known to be `Good`, so its text parses.
fn unknown_keys(main: &Path) -> Result<Vec<(String, serde_json::Value)>, EngineError> {
    let path = main.join(PROJECT_FILE);
    let text = std::fs::read_to_string(&path).map_err(|error| EngineError::internal("the project file cannot be read", error))?;
    let object = parse_object(&text).map_err(|reason| EngineError::new(ErrorCode::FailedPrecondition, reason))?;
    Ok(object.into_iter().filter(|(key, _)| !KNOWN_KEYS.contains(&key.as_str())).collect())
}

/// Reads the settings out of the text of a file. `Err` is one line that says
/// why the file cannot be read.
fn settings_from_text(text: &str) -> Result<pb::ProjectSettings, String> {
    // A byte order mark is not JSON: serde_json refuses it, so the file is
    // `Broken`. That matches "not JSON" of section 4.
    let object = parse_object(text)?;
    if let Some(version) = object.get("version") {
        match version.as_u64() {
            Some(1) => {}
            Some(_) => return Err("the project file is from a newer version".to_string()),
            None => return Err("the version of the project file is not a number".to_string()),
        }
    }
    let settings = pb::ProjectSettings {
        base_branch: text_value(&object, "baseBranch")?.unwrap_or_default(),
        copy_list: text_list(&object, "copyList")?.unwrap_or_else(|| vec![DEFAULT_COPY_LIST.to_string()]),
        shared_folders: text_list(&object, "sharedFolders")?.unwrap_or_default(),
        setup_command: text_value(&object, "setupCommand")?.unwrap_or_default(),
        rebuildable: text_list(&object, "rebuildable")?.unwrap_or_default(),
    };
    check_settings(&settings).map_err(|error| one_line(&error.message))?;
    Ok(settings)
}

/// A JSON object, or a one-line reason. A file that is not JSON, or not an
/// object, is `Broken`.
fn parse_object(text: &str) -> Result<serde_json::Map<String, serde_json::Value>, String> {
    let value: serde_json::Value =
        serde_json::from_str(text).map_err(|error| one_line(&format!("the project file is not JSON: {error}")))?;
    match value {
        serde_json::Value::Object(object) => Ok(object),
        _ => Err("the project file is not an object".to_string()),
    }
}

/// A text value. `Ok(None)` when the key is missing, `Err` when it has
/// another type (the key is named in the reason).
fn text_value(object: &serde_json::Map<String, serde_json::Value>, key: &str) -> Result<Option<String>, String> {
    match object.get(key) {
        None => Ok(None),
        Some(serde_json::Value::String(text)) => Ok(Some(text.clone())),
        Some(_) => Err(format!("the key {key} is not a text")),
    }
}

/// A list of texts. `Ok(None)` when the key is missing, `Err` when it or one
/// of its items has another type.
fn text_list(object: &serde_json::Map<String, serde_json::Value>, key: &str) -> Result<Option<Vec<String>>, String> {
    match object.get(key) {
        None => Ok(None),
        Some(serde_json::Value::Array(items)) => {
            let mut out = Vec::with_capacity(items.len());
            for item in items {
                match item {
                    serde_json::Value::String(text) => out.push(text.clone()),
                    _ => return Err(format!("the key {key} is not a list of texts")),
                }
            }
            Ok(Some(out))
        }
        Some(_) => Err(format!("the key {key} is not a list of texts")),
    }
}

/// The rule of a path of 3.1: relative, non-empty, at most 255 bytes, no
/// control character, no leading `/`, and no part that is empty, `.`, `..`
/// or `.git`.
fn path_is_valid(path: &str) -> bool {
    if path.is_empty() || path.len() > 255 || path.starts_with('/') {
        return false;
    }
    if path.chars().any(is_forbidden_control) {
        return false;
    }
    path.split('/')
        .all(|part| !part.is_empty() && part != "." && part != ".." && part != ".git")
}

/// The control characters that section 3.1 forbids: below `U+0020`, and
/// `U+007F`.
fn is_forbidden_control(c: char) -> bool {
    c < '\u{20}' || c == '\u{7f}'
}

/// One entry of the file: 2 spaces, the quoted key, `: `, and the pretty
/// value with every line after the first one indented by 2 more spaces.
fn entry(key: &str, value: &serde_json::Value) -> String {
    format!("  {}: {}", quote(key), indent_pretty(value))
}

/// The JSON text of a key, with its quotes and its escapes.
fn quote(text: &str) -> String {
    serde_json::to_string(text).unwrap_or_default()
}

/// `to_string_pretty` of a value, with every line after the first one
/// indented by 2 more spaces. A scalar is one line and stays as it is.
fn indent_pretty(value: &serde_json::Value) -> String {
    let text = serde_json::to_string_pretty(value).unwrap_or_default();
    let mut lines = text.lines();
    let mut out = String::new();
    if let Some(first) = lines.next() {
        out.push_str(first);
        for line in lines {
            out.push('\n');
            out.push_str("  ");
            out.push_str(line);
        }
    }
    out
}

/// A new file beside the target, then a rename. No temp file stays behind.
/// Mode 0666 less the umask, as a file that an editor makes.
fn write_atomically(main: &Path, text: &str) -> Result<(), EngineError> {
    crate::helpers::write_atomic(&main.join(PROJECT_FILE), 0o666, text.as_bytes())
        .map_err(|error| EngineError::internal("the project file cannot be written", error))
}

/// One line: every line end becomes a space, and the ends are trimmed.
fn one_line(text: &str) -> String {
    let clean: String = text.chars().map(|c| if c == '\n' || c == '\r' { ' ' } else { c }).collect();
    clean.trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write_raw(main: &Path, text: &str) {
        std::fs::write(main.join(PROJECT_FILE), text).expect("write raw");
    }

    #[test]
    fn e22_a_version_that_is_a_text_is_broken() {
        let dir = tempfile::tempdir().expect("temp dir");
        write_raw(dir.path(), r#"{"version": "1"}"#);
        match read(dir.path()) {
            FileState::Broken(reason) => {
                assert!(reason.contains("version"), "{reason}");
                assert!(!reason.contains('\n'), "{reason:?}");
            }
            other => panic!("a text version must be broken: {other:?}"),
        }
    }

    #[test]
    fn e22_a_base_branch_that_is_null_is_broken() {
        let dir = tempfile::tempdir().expect("temp dir");
        write_raw(dir.path(), r#"{"baseBranch": null}"#);
        match read(dir.path()) {
            FileState::Broken(reason) => assert!(reason.contains("baseBranch"), "{reason}"),
            other => panic!("a null base branch must be broken: {other:?}"),
        }
    }

    #[test]
    fn e22_a_byte_order_mark_is_broken() {
        // A byte order mark is not JSON, so the file is `Broken`.
        let dir = tempfile::tempdir().expect("temp dir");
        write_raw(dir.path(), "\u{feff}{\"version\": 1}");
        assert!(matches!(read(dir.path()), FileState::Broken(_)));
    }

    #[test]
    fn e22_write_keeps_a_nested_unknown_value_in_meaning() {
        let dir = tempfile::tempdir().expect("temp dir");
        let old = r#"{"version": 1, "team": {"lead": "ana", "tags": ["x", {"deep": true}]}, "baseBranch": "main"}"#;
        write_raw(dir.path(), old);
        write(dir.path(), &defaults("develop")).expect("write");
        let text = std::fs::read_to_string(dir.path().join(PROJECT_FILE)).expect("read");
        let value: serde_json::Value = serde_json::from_str(&text).expect("JSON");
        let before: serde_json::Value = serde_json::from_str(old).expect("JSON");
        assert_eq!(value["team"], before["team"]);
        assert_eq!(value["baseBranch"], "develop");
    }
}
