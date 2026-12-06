//! Card E22. The project file `bastion.json` and the rules of a settings
//! path (CONTRACTS-2.md sections 4 and 3.1), and its key `"icon"` (card
//! E3201, CONTRACTS-32.md section 5). Only the disk.

use std::path::Path;

use bastion_core::EngineError;
use bastion_core::limits::PROJECT_FILE_MAX_BYTES;
use bastion_protocol::pb::{self, ErrorCode};

/// The name of the file, at the top of the main folder.
pub const PROJECT_FILE: &str = "bastion.json";

/// The six keys the engine writes, in the order of the contract (section 4).
/// Every other key of an old file is kept.
const KNOWN_KEYS: [&str; 6] = ["version", "baseBranch", "copyList", "sharedFolders", "setupCommand", "rebuildable"];

/// The path of the owner's pick of an icon (CONTRACTS-32.md section 5). It
/// comes after the six settings and before the keys that the engine does not
/// know, and only a pick of a path writes it.
const ICON_KEY: &str = "icon";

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
    read_with_icon(main).0
}

/// `read`, and the path that the key `"icon"` names (CONTRACTS-32.md section
/// 5): empty when the file is not `Good`, has no such key, or names a path
/// that breaks the rule of a found icon. A wrong `"icon"` does not make the
/// file `Broken`: it is not one of the settings.
pub fn read_with_icon(main: &Path) -> (FileState, String) {
    let object = match read_object(main) {
        Ok(Some(object)) => object,
        Ok(None) => return (FileState::Missing, String::new()),
        Err(reason) => return (FileState::Broken(reason), String::new()),
    };
    match settings_of(&object) {
        Ok(settings) => {
            let icon = match object.get(ICON_KEY) {
                Some(serde_json::Value::String(path)) if crate::project_icons::path_is_valid(path) => path.clone(),
                _ => String::new(),
            };
            (FileState::Good(settings), icon)
        }
        Err(reason) => (FileState::Broken(reason), String::new()),
    }
}

/// The object of the file. `Ok(None)`: no file. `Err`: one line that says
/// why it cannot be read.
fn read_object(main: &Path) -> Result<Option<serde_json::Map<String, serde_json::Value>>, String> {
    let path = main.join(PROJECT_FILE);
    let metadata = match std::fs::metadata(&path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(one_line(&format!("the project file cannot be read: {error}"))),
    };
    // The size of the file is checked before the whole file is read.
    if metadata.len() > PROJECT_FILE_MAX_BYTES {
        return Err(format!("the project file is larger than {PROJECT_FILE_MAX_BYTES} bytes"));
    }
    let text = std::fs::read_to_string(&path).map_err(|error| one_line(&format!("the project file cannot be read: {error}")))?;
    // A byte order mark is not JSON: serde_json refuses it, so the file is
    // `Broken`. That matches "not JSON" of section 4.
    parse_object(&text).map(Some)
}

/// The object of a file that `read` calls `Good`, or `None` when there is no
/// file. A `Broken` file is `FAILED_PRECONDITION` with its reason: it is never
/// written over.
fn good_object(main: &Path) -> Result<Option<serde_json::Map<String, serde_json::Value>>, EngineError> {
    let broken = |reason| EngineError::new(ErrorCode::FailedPrecondition, reason);
    let Some(object) = read_object(main).map_err(broken)? else {
        return Ok(None);
    };
    settings_of(&object).map_err(broken)?;
    Ok(Some(object))
}

/// Writes the five settings into `<main>/bastion.json`: `version` 1, the
/// keys in the order of the contract, 2 spaces of indent, a line end at the
/// end. The `"icon"` of the old file stays, after them; a key of the old file
/// that the engine does not know stays too, after the known ones, in the order
/// of the names. An old file that `read` calls `Broken` is never replaced: the
/// answer is `FAILED_PRECONDITION` with its reason, and the file stays as it
/// is. A new file beside it, then a rename.
pub fn write(main: &Path, settings: &pb::ProjectSettings) -> Result<(), EngineError> {
    let old = good_object(main)?.unwrap_or_default();
    let mut entries = vec![
        ("version".to_string(), serde_json::json!(1)),
        ("baseBranch".to_string(), serde_json::Value::String(settings.base_branch.clone())),
        ("copyList".to_string(), serde_json::json!(settings.copy_list)),
        ("sharedFolders".to_string(), serde_json::json!(settings.shared_folders)),
        (
            "setupCommand".to_string(),
            serde_json::Value::String(settings.setup_command.clone()),
        ),
        ("rebuildable".to_string(), serde_json::json!(settings.rebuildable)),
    ];
    entries.extend(after_settings(old));
    write_atomically(main, &render(&entries))
}

/// Writes `"icon": "<path>"` into `<main>/bastion.json` (CONTRACTS-32.md
/// section 5): the pick of a file of the project. Every other key stays with
/// its value, in the order of `write`; a setting that the file does not
/// have is not added. No file: nothing is written, a file is never made for
/// an icon. A `Broken` file: `FAILED_PRECONDITION`, and it stays as it is.
pub fn write_icon(main: &Path, path: &str) -> Result<(), EngineError> {
    let Some(mut old) = good_object(main)? else {
        return Ok(());
    };
    old.insert(ICON_KEY.to_string(), serde_json::Value::String(path.to_string()));
    let mut entries: Vec<(String, serde_json::Value)> = KNOWN_KEYS
        .iter()
        .filter_map(|key| old.remove(*key).map(|value| (key.to_string(), value)))
        .collect();
    entries.extend(after_settings(old));
    write_atomically(main, &render(&entries))
}

/// The keys of an old file that come after the settings: `"icon"` first,
/// then the keys that the engine does not know, in the order of their names
/// (a `serde_json::Map` is sorted).
fn after_settings(mut old: serde_json::Map<String, serde_json::Value>) -> Vec<(String, serde_json::Value)> {
    let icon = old.remove(ICON_KEY).map(|value| (ICON_KEY.to_string(), value));
    icon.into_iter()
        .chain(old.into_iter().filter(|(key, _)| !KNOWN_KEYS.contains(&key.as_str())))
        .collect()
}

/// The text of the file: one entry per line, 2 spaces of indent, a line end
/// at the end.
fn render(entries: &[(String, serde_json::Value)]) -> String {
    let lines: Vec<String> = entries.iter().map(|(key, value)| entry(key, value)).collect();
    format!("{{\n{}\n}}\n", lines.join(",\n"))
}

/// Reads the settings out of the object of a file. `Err` is one line that
/// says why the file cannot be read.
fn settings_of(object: &serde_json::Map<String, serde_json::Value>) -> Result<pb::ProjectSettings, String> {
    if let Some(version) = object.get("version") {
        match version.as_u64() {
            Some(1) => {}
            Some(_) => return Err("the project file is from a newer version".to_string()),
            None => return Err("the version of the project file is not a number".to_string()),
        }
    }
    let settings = pb::ProjectSettings {
        base_branch: text_value(object, "baseBranch")?.unwrap_or_default(),
        copy_list: text_list(object, "copyList")?.unwrap_or_else(|| vec![DEFAULT_COPY_LIST.to_string()]),
        shared_folders: text_list(object, "sharedFolders")?.unwrap_or_default(),
        setup_command: text_value(object, "setupCommand")?.unwrap_or_default(),
        rebuildable: text_list(object, "rebuildable")?.unwrap_or_default(),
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

    fn text_of(main: &Path) -> String {
        std::fs::read_to_string(main.join(PROJECT_FILE)).expect("read")
    }

    #[test]
    fn e3201_the_icon_key_is_read_when_it_keeps_the_path_rule() {
        let dir = tempfile::tempdir().expect("temp dir");
        assert_eq!(read_with_icon(dir.path()), (FileState::Missing, String::new()));
        write_raw(dir.path(), r#"{"version": 1, "icon": "brand/mark.svg"}"#);
        assert_eq!(read_with_icon(dir.path()), (FileState::Good(defaults("")), "brand/mark.svg".into()));
        // A wrong icon is no icon, and the settings still count.
        for wrong in [r#""../x.png""#, r#""notes.txt""#, "5", "null", r#"["a.png"]"#] {
            write_raw(dir.path(), &format!(r#"{{"version": 1, "icon": {wrong}}}"#));
            assert_eq!(
                read_with_icon(dir.path()),
                (FileState::Good(defaults("")), String::new()),
                "{wrong}"
            );
        }
        // A broken file names no icon.
        write_raw(dir.path(), r#"{"version": 2, "icon": "logo.svg"}"#);
        assert!(matches!(read_with_icon(dir.path()), (FileState::Broken(_), icon) if icon.is_empty()));
    }

    #[test]
    fn e3201_write_icon_keeps_every_key_and_adds_no_setting() {
        let dir = tempfile::tempdir().expect("temp dir");
        write_icon(dir.path(), "logo.svg").expect("no file");
        assert!(!dir.path().join(PROJECT_FILE).exists(), "never made for an icon");

        write_raw(
            dir.path(),
            r#"{"zeta": [1], "baseBranch": "main", "icon": "old.png", "alpha": {"a": true}, "version": 1}"#,
        );
        write_icon(dir.path(), "public/favicon.svg").expect("written");
        let expected = "{\n  \"version\": 1,\n  \"baseBranch\": \"main\",\n  \"icon\": \"public/favicon.svg\",\n  \"alpha\": {\n    \"a\": true\n  },\n  \"zeta\": [\n    1\n  ]\n}\n";
        assert_eq!(text_of(dir.path()), expected);
        assert_eq!(read_with_icon(dir.path()).1, "public/favicon.svg");

        // A write of the settings keeps the icon, after them.
        write(dir.path(), &defaults("main")).expect("settings");
        let text = text_of(dir.path());
        let (rebuildable, icon, alpha) = (text.find("rebuildable"), text.find("\"icon\""), text.find("alpha"));
        assert!(rebuildable < icon && icon < alpha, "{text}");
        assert_eq!(
            read_with_icon(dir.path()),
            (FileState::Good(defaults("main")), "public/favicon.svg".into())
        );
    }

    #[test]
    fn e3201_write_icon_never_writes_over_a_broken_file() {
        let dir = tempfile::tempdir().expect("temp dir");
        let broken = "<<<<<<< HEAD\n{}\n=======\n{}\n>>>>>>> other\n";
        write_raw(dir.path(), broken);
        let error = write_icon(dir.path(), "logo.svg").expect_err("a broken file");
        assert_eq!(error.code, ErrorCode::FailedPrecondition);
        assert_eq!(text_of(dir.path()), broken);
    }
}
