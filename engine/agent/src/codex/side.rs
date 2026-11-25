//! Card E54. What the engine reads from the answers of a Codex side
//! process (CONTRACTS-5.md 5.9): the limit windows of
//! `account/rateLimits/read` (12.3), the models of `model/list` (11.1) and
//! the names of the owner's MCP servers of `config/read` (5.8 rule 2); the
//! model list of an entry with a model provider (11.1, 17.1); and the line
//! rule of the project's own Codex config (5.10 rule 2), with the lines
//! that its notice shows (5.10 rule 3).
//!
//! **`codex_config_plain` and `codex_server_lines` are a security gate:
//! the lead reads them line by line.** They say what is known to start
//! nothing; anything else is not plain (5.10). No TOML parser: the engine
//! has none and gets none (rule 4 of AGENTS.md).
//!
//! Pure: no I/O, no clock, no log. Nothing here panics, for any value and
//! any bytes.

use pitwall_core::limits::{EVENT_TEXT_MAX_BYTES, MODEL_LIST_BYTES, MODEL_LIST_MAX, PROJECT_CONFIG_FILE_MAX_BYTES};
use pitwall_protocol::pb;
use serde_json::Value;

pub use crate::claude::usage_text::ProbeWindow;

/// The keys of a Codex project config that are known to start nothing (5.10
/// rule 2). Every other key is not plain.
const CODEX_KEYS: [&str; 6] = [
    "model",
    "model_reasoning_effort",
    "model_reasoning_summary",
    "model_verbosity",
    "personality",
    "service_tier",
];

/// One model of `model/list` (11.1).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CodexModel {
    /// `model` of the entry: what `turn/start` takes.
    pub id: String,
    /// `displayName`.
    pub name: String,
    /// `isDefault` (false when it is not a bool).
    pub is_default: bool,
    /// `supportedReasoningEfforts[].reasoningEffort`, in their order (the
    /// entries whose `reasoningEffort` is a text).
    pub efforts: Vec<String>,
}

/// One answer of `model/list`.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ModelPage {
    /// The entries of `data` in their order. An entry with no text `model`
    /// is left out. `hidden` is not read: the engine asks with
    /// `includeHidden` false.
    pub models: Vec<CodexModel>,
    /// `nextCursor` when it is a text, else `None` (null, missing).
    pub next_cursor: Option<String>,
}

/// The limit windows of the `result` of `account/rateLimits/read` (12.3).
///
/// For each entry of the object `result.rateLimitsByLimitId`, in the order
/// of its keys (as `serde_json` keeps them: sorted), or, when that key is
/// not an object, for `result.rateLimits` alone: the windows of 12.2 of
/// that entry, `primary` first, then `secondary`, each only when it is an
/// object with a number `usedPercent`:
///
/// - `name` = `<limitId>:<slot>:<windowDurationMins>` (`limitId` of the
///   entry, `codex` when it is not a text; `slot` is `primary` or
///   `secondary`; with no positive integer `windowDurationMins` the last
///   part and its `:` are left out, so a zero or a negative value reads as
///   a missing one). Example: `codex:primary:300`.
/// - `used_percent` = `usedPercent`.
/// - `resets_at_ms` = `resetsAt` (seconds) × 1,000 when it is a positive
///   integer and that product fits a `u64`, else `None` (a value from the
///   child process never panics or wraps).
/// - `status`: `limited` for a window whose `usedPercent` is 100 or more;
///   when `rateLimitReachedType` of the entry is not null or
///   `spendControlReached` is true and no window of the entry is at 100,
///   both windows are `limited`; else `allowed`.
///
/// A `result` of another form gives an empty list.
pub fn parse_rate_limits(result: &Value) -> Vec<ProbeWindow> {
    let Some(root) = result.as_object() else {
        return Vec::new();
    };

    // The entries to read: the object rateLimitsByLimitId, else rateLimits alone.
    let entries: Vec<&Value> = match root.get("rateLimitsByLimitId").and_then(Value::as_object) {
        Some(by_id) => by_id.values().collect(),
        None => root.get("rateLimits").into_iter().collect(),
    };

    let mut windows = Vec::new();
    for entry in entries {
        let Some(entry) = entry.as_object() else {
            continue;
        };

        let reached = entry.get("rateLimitReachedType").map(|value| !value.is_null()).unwrap_or(false)
            || entry.get("spendControlReached").and_then(Value::as_bool).unwrap_or(false);

        let percent = |slot: &str| {
            entry
                .get(slot)
                .and_then(Value::as_object)
                .and_then(|window| window.get("usedPercent"))
                .and_then(Value::as_f64)
        };
        let any_full = percent("primary").map(|value| value >= 100.0).unwrap_or(false)
            || percent("secondary").map(|value| value >= 100.0).unwrap_or(false);

        let limit_id = entry.get("limitId").and_then(Value::as_str).unwrap_or("codex");

        for slot in ["primary", "secondary"] {
            let Some(window) = entry.get(slot).and_then(Value::as_object) else {
                continue;
            };
            let Some(used_percent) = window.get("usedPercent").and_then(Value::as_f64) else {
                continue;
            };

            let mut name = format!("{limit_id}:{slot}");
            if let Some(minutes) = window
                .get("windowDurationMins")
                .and_then(Value::as_u64)
                .filter(|minutes| *minutes > 0)
            {
                name.push(':');
                name.push_str(&minutes.to_string());
            }
            // `resetsAt` comes from a child process: an overflow is left out
            // as if the field were absent.
            let resets_at_ms = window
                .get("resetsAt")
                .and_then(Value::as_i64)
                .filter(|seconds| *seconds > 0)
                .and_then(|seconds| u64::try_from(seconds).ok())
                .and_then(|seconds| seconds.checked_mul(1_000));
            let status = if used_percent >= 100.0 || (reached && !any_full) {
                "limited"
            } else {
                "allowed"
            };

            windows.push(ProbeWindow {
                name,
                used_percent,
                resets_at_ms,
                status,
            });
        }
    }
    windows
}

/// The models of the `result` of one `model/list` answer (11.1). A `result`
/// with no list `data` gives no model.
pub fn parse_models(result: &Value) -> ModelPage {
    let Some(data) = result.get("data").and_then(Value::as_array) else {
        return ModelPage::default();
    };

    let mut models = Vec::new();
    for entry in data {
        // A `Value` that is not an object has no `model`: it is left out.
        let Some(id) = entry.get("model").and_then(Value::as_str) else {
            continue;
        };
        let name = entry.get("displayName").and_then(Value::as_str).unwrap_or("").to_string();
        let is_default = entry.get("isDefault").and_then(Value::as_bool).unwrap_or(false);

        let mut efforts = Vec::new();
        if let Some(list) = entry.get("supportedReasoningEfforts").and_then(Value::as_array) {
            for item in list {
                // An entry that is not an object has no `reasoningEffort`.
                if let Some(effort) = item.get("reasoningEffort").and_then(Value::as_str) {
                    efforts.push(effort.to_string());
                }
            }
        }

        models.push(CodexModel {
            id: id.to_string(),
            name,
            is_default,
            efforts,
        });
    }

    let next_cursor = result.get("nextCursor").and_then(Value::as_str).map(str::to_string);
    ModelPage { models, next_cursor }
}

/// The `models` answer of `list_models` for a Codex chat (11.1), from the
/// models of every page in their order. At most `MODEL_LIST_MAX` models,
/// and the encoded `ModelChoice` messages (`prost::Message::encoded_len`)
/// at most `MODEL_LIST_BYTES` in sum: the models after the last one that
/// fits are left out, and `cut` is true. `cut` is also true when `cut` is
/// given true (the pages did not all come in `PROBE_WAIT`). `efforts` are
/// the `efforts` of the model whose `id` is `chat_model`; with
/// `chat_model` empty, of the first model with `is_default`; none when no
/// model matches.
pub fn model_list(models: &[CodexModel], chat_model: &str, cut: bool) -> pb::ModelList {
    let mut choices = Vec::new();
    let mut bytes = 0usize;
    let mut was_cut = cut;

    for model in models {
        if choices.len() >= MODEL_LIST_MAX {
            was_cut = true;
            break;
        }
        let choice = pb::ModelChoice {
            id: model.id.clone(),
            name: model.name.clone(),
            is_default: model.is_default,
            note: String::new(),
        };
        let size = prost::Message::encoded_len(&choice);
        if bytes + size > MODEL_LIST_BYTES {
            was_cut = true;
            break;
        }
        bytes += size;
        choices.push(choice);
    }

    let efforts = if chat_model.is_empty() {
        models.iter().find(|model| model.is_default)
    } else {
        models.iter().find(|model| model.id == chat_model)
    }
    .map(|model| model.efforts.clone())
    .unwrap_or_default();

    pb::ModelList {
        models: choices,
        efforts,
        cut: was_cut,
    }
}

/// The `models` answer of `list_models` for a chat whose entry has a model
/// provider (11.1, 17.1): one `ModelChoice` for each name of
/// `provider.models` in its order, `id` = `name` = the name, `is_default`
/// true for the first only; no efforts; `cut` false (the entry holds at
/// most `AGENT_MODELS_MAX`). No side process runs for it.
pub fn provider_models(provider: &pb::ModelProvider) -> pb::ModelList {
    let models = provider
        .models
        .iter()
        .enumerate()
        .map(|(index, name)| pb::ModelChoice {
            id: name.clone(),
            name: name.clone(),
            is_default: index == 0,
            note: String::new(),
        })
        .collect();
    pb::ModelList {
        models,
        efforts: Vec::new(),
        cut: false,
    }
}

/// The names of the owner's MCP servers: the keys of the object
/// `result.config.mcp_servers` of the answer to `config/read` (5.8 rule 2),
/// in the order of the keys. `None` when the answer has no such object
/// (5.8 rule 3: the start fails); an empty object gives `Some` of an empty
/// list. The names are given as they are: the caller checks them
/// (`codex::wire::server_name_ok`, and the name `pitwall`).
pub fn parse_mcp_names(result: &Value) -> Option<Vec<String>> {
    let servers = result.get("config")?.get("mcp_servers")?.as_object()?;
    Some(servers.keys().cloned().collect())
}

/// True when the bytes of `.codex/config.toml` are plain (5.10 rule 2):
///
/// 1. At most `PROJECT_CONFIG_FILE_MAX_BYTES` bytes (that many is plain).
/// 2. Valid UTF-8, with no BOM (`EF BB BF`) at the start.
/// 3. No control character (`char::is_control`) other than a tab, `\n`,
///    and a `\r` right before a `\n` (5.10 rule 2 allows "a tab and a line
///    end").
/// 4. The text is cut at each `\n`, and a `\r` at the end of a line is
///    taken off. Every line matches one of:
///    - only spaces and tabs (an empty line too);
///    - `^[ \t]*#[^\r\n]*$` (a comment);
///    - `^(model|model_reasoning_effort|model_reasoning_summary|model_verbosity|personality|service_tier)[ \t]*=[ \t]*"[^"\\\r\n]*"[ \t]*(#[^\r\n]*)?$`.
///
/// So a table (`[mcp_servers.x]`, `[projects]`), any other key, a key with
/// a space before it, a quoted key, a value that is not a basic string
/// with no `\` and no `"`, a multi-line string, and a value after the
/// string are not plain. An empty file is plain.
pub fn codex_config_plain(bytes: &[u8]) -> bool {
    if bytes.len() as u64 > PROJECT_CONFIG_FILE_MAX_BYTES {
        return false;
    }
    let Ok(text) = std::str::from_utf8(bytes) else {
        return false;
    };
    if text.starts_with('\u{feff}') {
        return false;
    }

    // No control character other than a tab, a line end, and a `\r` that a
    // `\n` follows right away.
    let mut chars = text.chars().peekable();
    while let Some(character) = chars.next() {
        match character {
            '\n' | '\t' => {}
            '\r' => {
                if chars.peek() != Some(&'\n') {
                    return false;
                }
            }
            other if other.is_control() => return false,
            _ => {}
        }
    }

    // The text is cut at each `\n`; a `\r` at the end of a line is taken off.
    text.split('\n').all(|line| plain_line(line.strip_suffix('\r').unwrap_or(line)))
}

/// One line of a Codex project config, without its line end, matches one of
/// the three patterns of 5.10 rule 2.
fn plain_line(line: &str) -> bool {
    if line.bytes().all(|byte| byte == b' ' || byte == b'\t') {
        return true;
    }
    // A comment, with leading spaces and tabs.
    if line.trim_start_matches([' ', '\t']).starts_with('#') {
        return true;
    }
    // A key line: no leading space or tab before the key.
    for key in CODEX_KEYS {
        let Some(after_key) = line.strip_prefix(key) else {
            continue;
        };
        let Some(after_eq) = after_key.trim_start_matches([' ', '\t']).strip_prefix('=') else {
            continue;
        };
        let Some(rest) = after_eq.trim_start_matches([' ', '\t']).strip_prefix('"') else {
            continue;
        };
        // The value is a basic string: no `"` and no `\` inside it.
        let Some(close) = rest.find('"') else {
            return false;
        };
        if rest[..close].contains('\\') {
            return false;
        }
        // After the string only spaces, tabs and a comment may follow.
        let after_value = rest[close + 1..].trim_start_matches([' ', '\t']);
        return after_value.is_empty() || after_value.starts_with('#');
    }
    false
}

/// The lines of `.codex/config.toml` that the notice of a refused start
/// shows (5.10 rule 3): each line whose text after its leading spaces and
/// tabs starts with `[mcp_servers.`, followed by each line after it, up to
/// the next line that starts (after its leading spaces and tabs) with `[`,
/// whose text after its leading spaces and tabs starts with `command` or
/// `args` and then spaces or tabs and `=`. The lines as they are written
/// (bytes that are not UTF-8 read as U+FFFD; a `\r` at the end taken off),
/// joined with `\n`, cut at `EVENT_TEXT_MAX_BYTES` at a character boundary.
/// Empty when the file has no such line.
pub fn codex_server_lines(bytes: &[u8]) -> String {
    let mut kept: Vec<String> = Vec::new();
    let mut in_block = false;

    for raw in bytes.split(|byte| *byte == b'\n') {
        // A `\r` at the end of a line is taken off; other bytes that are not
        // UTF-8 read as U+FFFD.
        let raw = raw.strip_suffix(b"\r").unwrap_or(raw);
        let line = String::from_utf8_lossy(raw).into_owned();
        let trimmed = line.trim_start_matches([' ', '\t']);

        if trimmed.starts_with('[') {
            in_block = trimmed.starts_with("[mcp_servers.");
            if in_block {
                kept.push(line);
            }
            continue;
        }
        if in_block && is_command_or_args(trimmed) {
            kept.push(line);
        }
    }

    let joined = kept.join("\n");
    let mut end = EVENT_TEXT_MAX_BYTES.min(joined.len());
    while end > 0 && !joined.is_char_boundary(end) {
        end -= 1;
    }
    joined[..end].to_string()
}

/// True when a line after its leading spaces and tabs starts with `command`
/// or `args` and then spaces or tabs and `=`.
fn is_command_or_args(trimmed: &str) -> bool {
    ["command", "args"].iter().any(|key| {
        trimmed
            .strip_prefix(key)
            .map(|rest| rest.trim_start_matches([' ', '\t']).starts_with('='))
            .unwrap_or(false)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn e54_a_model_list_entry_with_no_model_is_left_out() {
        let page = parse_models(&json!({"data": [
            {"model": "m", "displayName": "M"},
            {"displayName": "no model"},
            "not an object",
        ]}));
        assert_eq!(page.models.len(), 1);
        assert_eq!(page.models[0].id, "m");
    }

    #[test]
    fn e54_an_effort_entry_that_is_not_an_object_is_left_out() {
        let page = parse_models(&json!({"data": [{
            "model": "m",
            "supportedReasoningEfforts": [
                {"reasoningEffort": "low"},
                "not an object",
                {"reasoningEffort": 7},
                {"reasoningEffort": "high"},
            ]
        }]}));
        assert_eq!(page.models[0].efforts, ["low", "high"]);
    }

    #[test]
    fn e54_rate_limits_of_a_result_that_is_a_list_give_nothing() {
        assert!(parse_rate_limits(&json!([1, 2, 3])).is_empty());
    }

    #[test]
    fn e54_a_file_of_only_a_crlf_is_plain() {
        assert!(codex_config_plain(b"\r\n"));
    }

    #[test]
    fn e54_a_comment_after_a_value_may_hold_a_quote() {
        assert!(codex_config_plain(b"model = \"a\" # he said \"hi\"\n"));
    }

    #[test]
    fn e54_a_carriage_return_in_the_middle_of_a_line_is_not_plain() {
        assert!(!codex_config_plain(b"model = \"a\"\rnotify = []\n"));
    }

    #[test]
    fn e54_a_nul_byte_is_not_plain() {
        assert!(!codex_config_plain(b"model = \"a\"\0\n"));
    }

    #[test]
    fn e54_a_plain_file_with_no_line_end_at_the_end_is_plain() {
        assert!(codex_config_plain(b"service_tier = \"fast\""));
    }

    #[test]
    fn e54_a_server_line_that_ends_with_a_carriage_return_is_shown_without_it() {
        assert_eq!(
            codex_server_lines(b"[mcp_servers.x]\r\ncommand = \"y\"\r\n"),
            "[mcp_servers.x]\ncommand = \"y\""
        );
    }

    #[test]
    fn e54_a_resets_at_that_overflows_or_is_negative_is_left_out_as_absent() {
        let at = |value: Value| {
            let result = json!({"rateLimits": {"primary": {"usedPercent": 1, "resetsAt": value}}});
            parse_rate_limits(&result).remove(0).resets_at_ms
        };
        assert_eq!(at(json!(i64::MAX)), None, "a positive value whose ×1,000 overflows");
        assert_eq!(at(json!(-1)), None, "a negative value");
        assert_eq!(at(json!(5)), Some(5_000), "a normal value still scales");
    }

    #[test]
    fn e54_a_zero_or_negative_window_duration_reads_as_missing() {
        let name = |value: Value| {
            let result = json!({"rateLimits": {"primary": {"usedPercent": 1, "windowDurationMins": value}}});
            parse_rate_limits(&result).remove(0).name
        };
        assert_eq!(name(json!(0)), "codex:primary");
        assert_eq!(name(json!(-1)), "codex:primary");
        assert_eq!(name(json!(300)), "codex:primary:300");
    }
}
