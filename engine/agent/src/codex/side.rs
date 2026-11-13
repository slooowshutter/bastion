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

use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use serde_json::Value;

pub use crate::claude::usage_text::ProbeWindow;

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
///   `secondary`; with no integer `windowDurationMins` the last part and
///   its `:` are left out). Example: `codex:primary:300`.
/// - `used_percent` = `usedPercent`.
/// - `resets_at_ms` = `resetsAt` (seconds) × 1,000 when it is a positive
///   integer, else `None`.
/// - `status`: `limited` for a window whose `usedPercent` is 100 or more;
///   when `rateLimitReachedType` of the entry is not null or
///   `spendControlReached` is true and no window of the entry is at 100,
///   both windows are `limited`; else `allowed`.
///
/// A `result` of another form gives an empty list.
pub fn parse_rate_limits(result: &Value) -> Vec<ProbeWindow> {
    let _ = result;
    not_built("E54")
}

/// The models of the `result` of one `model/list` answer (11.1). A `result`
/// with no list `data` gives no model.
pub fn parse_models(result: &Value) -> ModelPage {
    let _ = result;
    not_built("E54")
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
    let _ = (models, chat_model, cut);
    not_built("E54")
}

/// The `models` answer of `list_models` for a chat whose entry has a model
/// provider (11.1, 17.1): one `ModelChoice` for each name of
/// `provider.models` in its order, `id` = `name` = the name, `is_default`
/// true for the first only; no efforts; `cut` false (the entry holds at
/// most `AGENT_MODELS_MAX`). No side process runs for it.
pub fn provider_models(provider: &pb::ModelProvider) -> pb::ModelList {
    let _ = provider;
    not_built("E54")
}

/// The names of the owner's MCP servers: the keys of the object
/// `result.config.mcp_servers` of the answer to `config/read` (5.8 rule 2),
/// in the order of the keys. `None` when the answer has no such object
/// (5.8 rule 3: the start fails); an empty object gives `Some` of an empty
/// list. The names are given as they are: the caller checks them
/// (`codex::wire::server_name_ok`, and the name `pitwall`).
pub fn parse_mcp_names(result: &Value) -> Option<Vec<String>> {
    let _ = result;
    not_built("E54")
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
    let _ = bytes;
    not_built("E54")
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
    let _ = bytes;
    not_built("E54")
}
