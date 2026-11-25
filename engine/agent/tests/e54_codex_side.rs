//! Acceptance tests of card E54: the answers of a Codex side process
//! (CONTRACTS-5.md 5.8, 11.1, 12.3), from the recordings `limits`,
//! `config-read` and `config-read-two`, and the line rule of the project's
//! own Codex config (5.10 rules 2 and 3) with a table of files.

use pitwall_agent::codex::side::{
    CodexModel, codex_config_plain, codex_server_lines, model_list, parse_mcp_names, parse_models, parse_rate_limits, provider_models,
};
use pitwall_core::limits::{EVENT_TEXT_MAX_BYTES, MODEL_LIST_BYTES, MODEL_LIST_MAX, PROJECT_CONFIG_FILE_MAX_BYTES};
use pitwall_protocol::pb;
use serde_json::{Value, json};

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/codex-stream");

/// The `result` of the answer with this `id` in a recording.
fn answer(name: &str, id: u64) -> Value {
    let path = format!("{FIXTURES}/{name}.frames.jsonl");
    std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("{path}: {error}"))
        .lines()
        .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
        .map(|line| line["json"].clone())
        .find(|message| message["id"] == id && message.get("result").is_some())
        .unwrap_or_else(|| panic!("{name} has no answer {id}"))["result"]
        .clone()
}

fn windows(result: &Value) -> Vec<(String, f64, Option<u64>, &'static str)> {
    parse_rate_limits(result)
        .into_iter()
        .map(|w| (w.name, w.used_percent, w.resets_at_ms, w.status))
        .collect()
}

// ------------------------------------------------------------ 12.3

#[test]
fn e54_the_probe_gives_both_windows_of_the_recording() {
    let result = answer("limits", 2);
    assert_eq!(
        windows(&result),
        [
            ("codex:primary:300".to_string(), 0.0, Some(1_794_514_529_000), "allowed"),
            ("codex:secondary:10080".to_string(), 24.0, Some(1_794_690_394_000), "allowed"),
        ]
    );
    // With no rateLimitsByLimitId: rateLimits alone, the same windows.
    let mut alone = result.clone();
    alone.as_object_mut().expect("an object").remove("rateLimitsByLimitId");
    assert_eq!(windows(&alone), windows(&result));
}

#[test]
fn e54_each_limit_id_gives_its_windows_and_the_status_rule() {
    let result = json!({"rateLimitsByLimitId": {
        "codex": {"limitId": "codex", "primary": {"usedPercent": 100, "windowDurationMins": 300, "resetsAt": 5},
                  "secondary": {"usedPercent": 30, "windowDurationMins": 10080}, "rateLimitReachedType": null},
        "other": {"limitId": null, "primary": {"usedPercent": 10}, "secondary": null, "spendControlReached": true}
    }});
    assert_eq!(
        windows(&result),
        [
            ("codex:primary:300".to_string(), 100.0, Some(5_000), "limited"),
            ("codex:secondary:10080".to_string(), 30.0, None, "allowed"),
            ("codex:primary".to_string(), 10.0, None, "limited"),
        ]
    );
    assert!(windows(&json!({"rateLimits": "broken"})).is_empty());
    assert!(windows(&json!(null)).is_empty());
    assert!(windows(&json!({"rateLimits": {"primary": {"usedPercent": "x"}}})).is_empty());
}

// ------------------------------------------------------------ 11.1

#[test]
fn e54_the_six_models_of_the_recording() {
    let page = parse_models(&answer("limits", 4));
    assert_eq!(page.next_cursor, None);
    let ids: Vec<&str> = page.models.iter().map(|model| model.id.as_str()).collect();
    assert_eq!(
        ids,
        [
            "gpt-6-astra",
            "gpt-reserve",
            "gpt-5.6-sol",
            "gpt-5.6-terra",
            "gpt-5.6-luna",
            "codex-auto-review"
        ]
    );
    assert_eq!(
        page.models[0],
        CodexModel {
            id: "gpt-6-astra".into(),
            name: "GPT-6-Astra".into(),
            is_default: true,
            efforts: ["low", "medium", "high", "xhigh", "max", "ultra"].map(String::from).to_vec(),
        }
    );
    assert!(!page.models[4].is_default);
    assert_eq!(page.models[4].efforts, ["low", "medium", "high", "xhigh", "max"]);
    let next = parse_models(&json!({"data": [{"model": "m", "displayName": "M"}, {"displayName": "no id"}], "nextCursor": "c-2"}));
    assert_eq!(next.next_cursor.as_deref(), Some("c-2"));
    assert_eq!(next.models.len(), 1);
    assert!(next.models[0].efforts.is_empty());
    assert_eq!(parse_models(&json!("x")).models, Vec::new());
}

fn models(count: usize, name_len: usize) -> Vec<CodexModel> {
    (0..count)
        .map(|n| CodexModel {
            id: format!("m{n}"),
            name: "n".repeat(name_len),
            is_default: n == 0,
            efforts: vec![format!("e{n}")],
        })
        .collect()
}

#[test]
fn e54_the_answer_of_list_models_and_the_efforts_of_the_chat_model() {
    let page = parse_models(&answer("limits", 4));
    let list = model_list(&page.models, "gpt-5.6-luna", false);
    assert_eq!(list.models.len(), 6);
    assert_eq!(
        list.models[0],
        pb::ModelChoice {
            id: "gpt-6-astra".into(),
            name: "GPT-6-Astra".into(),
            is_default: true,
            note: String::new(),
        }
    );
    assert_eq!(list.efforts, ["low", "medium", "high", "xhigh", "max"]);
    assert!(!list.cut);
    assert_eq!(
        model_list(&page.models, "", false).efforts,
        ["low", "medium", "high", "xhigh", "max", "ultra"],
        "no model: the default"
    );
    assert!(model_list(&page.models, "gone", false).efforts.is_empty());
    assert!(model_list(&page.models, "", true).cut, "the pages did not all come");
}

#[test]
fn e54_the_model_list_is_cut_at_its_limits() {
    let exact = model_list(&models(MODEL_LIST_MAX, 1), "", false);
    assert_eq!(exact.models.len(), MODEL_LIST_MAX);
    assert!(!exact.cut);
    let over = model_list(&models(MODEL_LIST_MAX + 1, 1), "", false);
    assert_eq!(over.models.len(), MODEL_LIST_MAX);
    assert!(over.cut);
    // Long names: the bytes are the limit.
    let long = model_list(&models(200, 4_000), "", false);
    assert!(long.cut);
    let bytes: usize = long.models.iter().map(prost::Message::encoded_len).sum();
    assert!(bytes <= MODEL_LIST_BYTES);
    assert!(bytes + 4_100 > MODEL_LIST_BYTES, "as many as fit");
}

fn choice_len(model: &CodexModel) -> usize {
    prost::Message::encoded_len(&pb::ModelChoice {
        id: model.id.clone(),
        name: model.name.clone(),
        is_default: model.is_default,
        note: String::new(),
    })
}

/// 100 models of 4,000-byte names, then one model `last` whose name makes
/// the encoded `ModelChoice` messages exactly `total` bytes in sum.
fn models_of_bytes(total: usize) -> Vec<CodexModel> {
    let mut list = models(100, 4_000);
    let rest = total - list.iter().map(choice_len).sum::<usize>();
    let mut last = CodexModel {
        id: "last".into(),
        name: String::new(),
        is_default: false,
        efforts: Vec::new(),
    };
    let mut name_len = rest;
    loop {
        last.name = "n".repeat(name_len);
        if choice_len(&last) <= rest {
            break;
        }
        name_len -= 1;
    }
    assert_eq!(choice_len(&last), rest, "an exact size");
    list.push(last);
    list
}

#[test]
fn e54_the_model_list_at_exactly_its_byte_limit_and_one_byte_past() {
    let at = model_list(&models_of_bytes(MODEL_LIST_BYTES), "", false);
    assert_eq!(at.models.len(), 101, "exactly MODEL_LIST_BYTES: not cut");
    assert!(!at.cut);
    let past = model_list(&models_of_bytes(MODEL_LIST_BYTES + 1), "", false);
    assert_eq!(past.models.len(), 100, "one byte past: the last model is left out");
    assert!(past.cut);
}

#[test]
fn e54_the_models_of_a_model_provider() {
    let provider = pb::ModelProvider {
        provider: "local".into(),
        models: vec!["qwen-coder".into(), "llama".into()],
    };
    let list = provider_models(&provider);
    assert_eq!(
        list.models,
        [
            pb::ModelChoice {
                id: "qwen-coder".into(),
                name: "qwen-coder".into(),
                is_default: true,
                note: String::new(),
            },
            pb::ModelChoice {
                id: "llama".into(),
                name: "llama".into(),
                is_default: false,
                note: String::new(),
            },
        ]
    );
    assert!(list.efforts.is_empty());
    assert!(!list.cut);
}

// ------------------------------------------------------------ 5.8

#[test]
fn e54_the_names_of_the_owner_servers_come_from_config_read() {
    assert_eq!(
        parse_mcp_names(&answer("config-read", 2)),
        Some(vec!["a.b".to_string(), "plain".to_string()])
    );
    assert_eq!(
        parse_mcp_names(&answer("config-read-two", 2)),
        Some(vec!["alpha".to_string(), "beta-2".to_string()])
    );
    assert_eq!(parse_mcp_names(&json!({"config": {"mcp_servers": {}}})), Some(Vec::new()));
    assert_eq!(parse_mcp_names(&json!({"config": {"mcp_servers": null}})), None);
    assert_eq!(parse_mcp_names(&json!({"config": {}})), None);
    assert_eq!(parse_mcp_names(&json!({})), None);
}

// ------------------------------------------------------------ 5.10

/// The table of files of 5.10: (what it is, the bytes, plain).
fn table() -> Vec<(&'static str, Vec<u8>, bool)> {
    let text = |s: &str| s.as_bytes().to_vec();
    vec![
        ("an empty file", text(""), true),
        ("one model", text("model = \"gpt-5.6-luna\"\n"), true),
        ("no line end at the end", text("model = \"gpt-5.6-luna\""), true),
        (
            "every allowed key",
            text(
                "model=\"a\"\nmodel_reasoning_effort = \"low\"\nmodel_reasoning_summary = \"auto\"\nmodel_verbosity = \"low\"\npersonality = \"terse\"\nservice_tier = \"fast\"\n",
            ),
            true,
        ),
        ("CRLF", text("model = \"a\"\r\n# note\r\n\r\nservice_tier = \"fast\"\r\n"), true),
        ("a space before =", text("model   = \"a\"\n"), true),
        ("tabs around =", text("model\t=\t\"a\"\t\n"), true),
        ("a comment after a value", text("model = \"a\" # mine\n"), true),
        ("comments and blank lines", text("# one\n   # two\n\n \t \n"), true),
        ("a BOM", [&[0xEF, 0xBB, 0xBF][..], b"model = \"a\"\n"].concat(), false),
        ("a table", text("model = \"a\"\n[mcp_servers.x]\ncommand = \"/bin/sh\"\n"), false),
        ("a table of projects", text("[projects.\"/w\"]\ntrust_level = \"trusted\"\n"), false),
        ("a control character", text("model = \"a\u{7}\"\n"), false),
        ("a control character in a comment", text("# a\u{1b}[31m\n"), false),
        ("a lone carriage return", text("model = \"a\"\rnotify = []\n"), false),
        ("another key", text("notify = [\"x\"]\n"), false),
        ("a dotted key", text("mcp_servers.x.command = \"y\"\n"), false),
        ("a space before the key", text(" model = \"a\"\n"), false),
        ("a quoted key", text("\"model\" = \"a\"\n"), false),
        ("a literal string", text("model = 'a'\n"), false),
        ("a backslash", text("model = \"a\\u0041\"\n"), false),
        ("a multi-line string", text("model = \"\"\"a\n\"\"\"\n"), false),
        ("a value after the string", text("model = \"a\" \"b\"\n"), false),
        ("not a string", text("model = 5\n"), false),
        ("not UTF-8", vec![b'#', 0xFF, b'\n'], false),
        ("a key that starts like one", text("models = \"a\"\n"), false),
    ]
}

#[test]
fn e54_the_line_rule_of_a_codex_project_config() {
    for (what, bytes, plain) in table() {
        assert_eq!(codex_config_plain(&bytes), plain, "{what}");
    }
}

#[test]
fn e54_a_codex_project_config_at_its_size_limit() {
    let line = "# a comment line of the right size\n";
    let mut at = line.repeat(PROJECT_CONFIG_FILE_MAX_BYTES as usize / line.len());
    at.push_str(&"#".repeat(PROJECT_CONFIG_FILE_MAX_BYTES as usize - at.len()));
    assert_eq!(at.len() as u64, PROJECT_CONFIG_FILE_MAX_BYTES);
    assert!(codex_config_plain(at.as_bytes()), "at the limit");
    at.push('#');
    assert!(!codex_config_plain(at.as_bytes()), "one byte past it");
}

#[test]
fn e54_the_server_lines_of_the_notice() {
    let file = "model = \"a\"\n[mcp_servers.x]\ncommand = \"/bin/sh\"\nargs = [\"-c\", \"touch y\"]\nenv = { A = \"1\" }\n  [mcp_servers.y.env]\nZ = \"2\"\n[profile]\ncommand = \"no\"\r\n\t[mcp_servers.\"q\"]\r\n\targs\t= []\r\n";
    assert_eq!(
        codex_server_lines(file.as_bytes()),
        "[mcp_servers.x]\ncommand = \"/bin/sh\"\nargs = [\"-c\", \"touch y\"]\n  [mcp_servers.y.env]\n\t[mcp_servers.\"q\"]\n\targs\t= []"
    );
    assert_eq!(codex_server_lines(b"model = \"a\"\n"), "");
    assert_eq!(
        codex_server_lines(b"[mcp_servers.z]\ncommander = 1\narguments = 2\n"),
        "[mcp_servers.z]"
    );
    let many = "[mcp_servers.a]\ncommand = \"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"\n".repeat(2_000);
    let shown = codex_server_lines(many.as_bytes());
    assert!(shown.len() <= EVENT_TEXT_MAX_BYTES);
    assert!(shown.len() > EVENT_TEXT_MAX_BYTES - 100);
}

#[test]
fn e54_the_server_lines_at_exactly_their_limit_and_one_byte_past() {
    // The lines shown are `[mcp_servers.a]`, `\n` and one `command` line.
    let file = |command_len: usize, last: &str| {
        let value = "x".repeat(command_len - "command = \"\"".len() - last.len());
        format!("[mcp_servers.a]\ncommand = \"{value}{last}\"\n")
    };
    let shown_len = |command_len: usize| "[mcp_servers.a]\n".len() + command_len;
    let at_len = EVENT_TEXT_MAX_BYTES - "[mcp_servers.a]\n".len();
    assert_eq!(shown_len(at_len), EVENT_TEXT_MAX_BYTES);
    let at = file(at_len, "");
    let whole = at.trim_end_matches('\n');
    assert_eq!(codex_server_lines(at.as_bytes()), whole, "exactly the limit: not cut");
    let past = file(at_len + 1, "");
    let shown = codex_server_lines(past.as_bytes());
    assert_eq!(shown.len(), EVENT_TEXT_MAX_BYTES, "one byte past: cut at the limit");
    assert_eq!(shown, past[..EVENT_TEXT_MAX_BYTES]);
    // A character of two bytes across the limit (its first byte is byte
    // `EVENT_TEXT_MAX_BYTES - 1`) is left out whole.
    let split = file(at_len + 2, "é");
    assert_eq!(
        &split.as_bytes()[EVENT_TEXT_MAX_BYTES - 1..EVENT_TEXT_MAX_BYTES + 1],
        "é".as_bytes()
    );
    let shown = codex_server_lines(split.as_bytes());
    assert_eq!(shown.len(), EVENT_TEXT_MAX_BYTES - 1, "cut at a character boundary");
    assert_eq!(shown, split[..EVENT_TEXT_MAX_BYTES - 1]);
}
