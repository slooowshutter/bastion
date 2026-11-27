//! Acceptance tests of card E55: what the engine writes to an ACP agent and
//! reads from OpenCode's own commands (CONTRACTS-5.md 7.1 to 7.6, 9.3,
//! 11.2, 14, 15.3, 5.10).
//!
//! Every line that the recorder sent to `opencode acp`
//! (`tests/fixtures/opencode-acp/*.sent.jsonl`, but `session/list`, which
//! the engine never sends) is rebuilt from the values that it holds and
//! compared as parsed JSON, with `params.clientInfo` of `initialize`
//! replaced (the recorder named itself `pitwall-recorder`).

use pitwall_agent::acp::wire::{
    BUILT_IN_AGENTS, Block, CONFIG_VARIABLE, ConfigNames, ConfigOption, OpencodeConfig, PermissionRule, agents_to_check, config_models,
    config_option, hub_server, initialize, instruction_text, last_rules_ask, not_supported, opencode_config, opencode_config_plain,
    parse_config_names, pattern_matches, permission_cancelled, permission_selected, session_cancel, session_load, session_new,
    session_prompt, session_resume, set_config_option,
};
use pitwall_core::limits::{MODEL_LIST_BYTES, MODEL_LIST_MAX, PROJECT_CONFIG_FILE_MAX_BYTES};
use pitwall_protocol::pb;
use serde_json::{Value, json};

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/opencode-acp");
const SEVEN: [&str; 7] = [
    "text",
    "permission-allow",
    "permission-deny",
    "permission-edit",
    "cancel",
    "load",
    "hub-resume",
];
const BUILD: &str = "5.0.0-test";

fn lines(name: &str, file: &str) -> Vec<Value> {
    let path = format!("{FIXTURES}/{name}.{file}.jsonl");
    std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("{path}: {error}"))
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

fn json_of(line: &[u8]) -> Value {
    serde_json::from_slice(line).unwrap_or_else(|error| panic!("not JSON ({error}): {}", String::from_utf8_lossy(line)))
}

fn text(value: &Value) -> &str {
    value.as_str().unwrap_or_default()
}

fn servers(params: &Value) -> Vec<Value> {
    params["mcpServers"].as_array().expect("mcpServers").clone()
}

fn rebuild(sent: &Value) -> Option<Vec<u8>> {
    let params = &sent["params"];
    let id = sent["id"].as_u64().unwrap_or_default();
    Some(match text(&sent["method"]) {
        "initialize" => initialize(id, BUILD),
        "session/new" => session_new(id, text(&params["cwd"]), &servers(params)),
        "session/resume" => session_resume(id, text(&params["sessionId"]), text(&params["cwd"]), &servers(params)),
        "session/load" => session_load(id, text(&params["sessionId"]), text(&params["cwd"]), &servers(params)),
        "session/set_config_option" => set_config_option(id, text(&params["sessionId"]), text(&params["configId"]), text(&params["value"])),
        "session/prompt" => {
            let blocks: Vec<Block> = params["prompt"]
                .as_array()
                .expect("prompt")
                .iter()
                .map(|block| Block::Text(text(&block["text"])))
                .collect();
            session_prompt(id, text(&params["sessionId"]), &blocks)
        }
        "session/cancel" => session_cancel(text(&params["sessionId"])),
        "session/list" => return None,
        "" => permission_selected(&sent["id"], text(&sent["result"]["outcome"]["optionId"])),
        other => panic!("a line of the method {other}"),
    })
}

#[test]
fn e55_every_sent_line_of_the_seven_recordings_is_rebuilt() {
    let mut count = 0;
    for name in SEVEN {
        for entry in lines(name, "sent") {
            let line = text(&entry["line"]);
            let mut recorded: Value = serde_json::from_str(line).expect("JSON");
            if recorded["method"] == "initialize" {
                recorded["params"]["clientInfo"] = json!({"name": "pitwall", "title": "Pitwall", "version": BUILD});
            }
            let Some(built) = rebuild(&recorded) else { continue };
            assert_eq!(json_of(&built), recorded, "{name}: {line}");
            count += 1;
        }
    }
    assert_eq!(count, 41, "every line but session/list");
}

#[test]
fn e55_the_exact_line_of_initialize() {
    assert_eq!(
        initialize(1, "1.2.3"),
        br#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false},"clientInfo":{"name":"pitwall","title":"Pitwall","version":"1.2.3"},"protocolVersion":1}}"#
    );
}

#[test]
fn e55_the_hub_entry_and_a_session_with_it() {
    let hub = hub_server("/opt/pitwall/bin/pitwall", "/r", "c-1");
    assert_eq!(
        hub,
        json!({"name":"pitwall","command":"/opt/pitwall/bin/pitwall","args":["--root","/r","mcp","--chat","c-1"],"env":[]})
    );
    assert_eq!(
        json_of(&session_new(2, "/w", std::slice::from_ref(&hub))),
        json!({"jsonrpc":"2.0","id":2,"method":"session/new","params":{"cwd":"/w","mcpServers":[hub]}})
    );
}

#[test]
fn e55_a_prompt_with_a_picture_and_the_instruction_block() {
    let first = instruction_text("Work on the branch b.");
    assert_eq!(first, "<pitwall>\nWork on the branch b.\n</pitwall>");
    let blocks = [
        Block::Text(&first),
        Block::Text("Look"),
        Block::Image {
            mime_type: "image/png",
            data: "iVBORw0K",
        },
        Block::Text(".context/attachments/1/a.png"),
    ];
    assert_eq!(
        json_of(&session_prompt(4, "s", &blocks)),
        json!({"jsonrpc":"2.0","id":4,"method":"session/prompt","params":{"sessionId":"s","prompt":[
            {"type":"text","text":"<pitwall>\nWork on the branch b.\n</pitwall>"},
            {"type":"text","text":"Look"},
            {"type":"image","mimeType":"image/png","data":"iVBORw0K"},
            {"type":"text","text":".context/attachments/1/a.png"}]}})
    );
}

#[test]
fn e55_the_answers_to_the_agent() {
    assert_eq!(
        permission_selected(&json!(0), "once"),
        br#"{"jsonrpc":"2.0","id":0,"result":{"outcome":{"optionId":"once","outcome":"selected"}}}"#
    );
    assert_eq!(
        permission_cancelled(&json!("q")),
        br#"{"jsonrpc":"2.0","id":"q","result":{"outcome":{"outcome":"cancelled"}}}"#
    );
    assert_eq!(
        not_supported(&json!(3)),
        br#"{"jsonrpc":"2.0","id":3,"error":{"code":-32601,"message":"not supported by this host"}}"#
    );
    assert_eq!(
        session_cancel("ses_1"),
        br#"{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"ses_1"}}"#
    );
}

// ------------------------------------------------------------ 7.1

#[test]
fn e55_the_config_variable_of_a_chat() {
    assert_eq!(CONFIG_VARIABLE, "OPENCODE_CONFIG_CONTENT");
    let servers = vec!["gitnexus".to_string(), "a.b c".to_string()];
    let agents = vec!["review".to_string(), "build".to_string()];
    let value = opencode_config(&OpencodeConfig {
        servers: &servers,
        agents: &agents,
        instruction_file: "/r/state/chats/c-1/instruction.md",
    });
    assert!(!value.contains('\n'));
    let ask = json!({"permission":{"bash":"ask","edit":"ask"}});
    assert_eq!(
        serde_json::from_str::<Value>(&value).expect("JSON"),
        json!({
            "permission": {"bash":"ask","edit":"ask"},
            "agent": {"review": ask, "build": ask, "plan": ask, "general": ask, "explore": ask},
            "instructions": ["/r/state/chats/c-1/instruction.md"],
            "mcp": {"gitnexus": {"enabled": false}, "a.b c": {"enabled": false}}
        })
    );
    assert!(value.contains(r#""permission":{"bash":"ask","edit":"ask"}"#), "bash before edit");
    let empty = opencode_config(&OpencodeConfig {
        servers: &[],
        agents: &[],
        instruction_file: "/i.md",
    });
    let parsed: Value = serde_json::from_str(&empty).expect("JSON");
    assert_eq!(parsed["mcp"], json!({}));
    assert_eq!(parsed["agent"].as_object().expect("agents").len(), BUILT_IN_AGENTS.len());
}

#[test]
fn e55_the_names_of_debug_config() {
    let output = br#"
    {"$schema":"https://opencode.ai/config.json","provider":{"secret":{"options":{"apiKey":"x"}}},
     "mcp":{"gitnexus":{"type":"local","command":["npx"]},"other":{"enabled":true}},
     "agent":{"review":{"permission":{"bash":"allow","*":"allow"}},"plain":{"permission":{"edit":"ask"}},"q":{"permission":{"web?":"deny"}},"s":{"permission":"ask"}},
     "permission":{"bash":"ask"}}
    "#;
    let names = parse_config_names(output).expect("one JSON object");
    assert_eq!(names.servers, ["gitnexus", "other"]);
    assert_eq!(names.agents, ["plain", "q", "review", "s"]);
    assert_eq!(names.wildcard_agents, ["q", "review"]);
    assert!(!names.top_wildcard);
    assert_eq!(agents_to_check(&names), ["q", "review"]);

    let top = parse_config_names(br#"{"agent":{"a":{}},"permission":{"*":"allow"}}"#).expect("JSON");
    assert!(top.top_wildcard);
    assert_eq!(agents_to_check(&top), ["a", "build", "plan", "general", "explore"]);
    let tools = parse_config_names(br#"{"tools":{"b?sh":true}}"#).expect("JSON");
    assert!(tools.top_wildcard, "the old form tools");
    assert_eq!(parse_config_names(br#"{}"#), Some(ConfigNames::default()));
    for broken in [&b""[..], b"not json", b"[1]", b"{\"a\":1} {\"b\":2}", b"\xff"] {
        assert_eq!(parse_config_names(broken), None, "{}", String::from_utf8_lossy(broken));
    }
}

#[test]
fn e55_the_last_rule_for_bash_and_edit_must_ask() {
    let rule = |permission: &str, action: &str| PermissionRule {
        permission: permission.into(),
        action: action.into(),
    };
    assert!(last_rules_ask(&[
        rule("bash", "allow"),
        rule("edit", "allow"),
        rule("bash", "ask"),
        rule("edit", "ask")
    ]));
    assert!(
        !last_rules_ask(&[rule("bash", "ask"), rule("edit", "ask"), rule("*", "allow")]),
        "a wildcard last"
    );
    assert!(last_rules_ask(&[
        rule("*", "allow"),
        rule("bash", "ask"),
        rule("edit", "ask"),
        rule("web*", "allow")
    ]));
    assert!(!last_rules_ask(&[rule("bash", "ask")]), "no rule for edit");
    assert!(!last_rules_ask(&[]));
    assert!(!last_rules_ask(&[rule("bash", "ask"), rule("e?it", "deny")]));
    assert!(pattern_matches("*", "bash"));
    assert!(pattern_matches("b*h", "bash"));
    assert!(pattern_matches("ba?h", "bash"));
    assert!(pattern_matches("", ""));
    assert!(!pattern_matches("Bash", "bash"));
    assert!(!pattern_matches("ba?", "bash"));
    assert!(!pattern_matches("", "bash"));
}

// ------------------------------------------------------------ 11.2

fn options_of(name: &str, n: u64) -> Value {
    lines(name, "frames")
        .into_iter()
        .map(|line| line["json"].clone())
        .find(|message| message["id"] == n && message["result"]["configOptions"].is_array())
        .expect("an answer with configOptions")["result"]["configOptions"]
        .clone()
}

#[test]
fn e55_the_config_options_of_the_recording() {
    let after = options_of("text", 3);
    let model = config_option(&after, "model").expect("the model option");
    assert_eq!(model.id, "model");
    assert_eq!(model.current, "opencode/deepseek-v4.1-flash-free");
    assert_eq!(model.values.len(), 15, "the scrub kept 15 of 401 models");
    let effort = config_option(&after, "thought_level").expect("the effort option");
    assert_eq!(
        effort,
        ConfigOption {
            id: "effort".into(),
            current: "low".into(),
            values: effort.values.clone(),
        }
    );
    let effort_values: Vec<&str> = effort.values.iter().map(|(value, _)| value.as_str()).collect();
    assert_eq!(effort_values.len(), 3);
    assert_eq!(config_option(&after, "mode").expect("mode").current, "build");
    assert_eq!(
        config_option(&options_of("text", 2), "thought_level"),
        None,
        "not before the model change"
    );
    assert_eq!(config_option(&json!("x"), "model"), None);

    let list = config_models(&after);
    assert_eq!(list.models.len(), 15);
    assert!(list.models.iter().all(|model| !model.is_default));
    assert!(list.models.iter().any(|model| model.id == "opencode/deepseek-v4.1-flash-free"));
    assert_eq!(list.efforts, effort_values);
    assert!(!list.cut);
    assert!(config_models(&options_of("text", 2)).efforts.is_empty());
}

#[test]
fn e55_the_model_list_of_a_session_is_cut_at_its_limits() {
    let option = |count: usize, name_len: usize| {
        let values: Vec<Value> = (0..count)
            .map(|n| json!({"value": format!("p/m{n}"), "name": "n".repeat(name_len)}))
            .collect();
        json!([{"id":"model","category":"model","type":"select","currentValue":"p/m0","options":values}])
    };
    let exact = config_models(&option(MODEL_LIST_MAX, 1));
    assert_eq!(exact.models.len(), MODEL_LIST_MAX);
    assert!(!exact.cut);
    let over = config_models(&option(MODEL_LIST_MAX + 1, 1));
    assert_eq!(over.models.len(), MODEL_LIST_MAX);
    assert!(over.cut);
    let long = config_models(&option(300, 4_000));
    assert!(long.cut);
    let bytes: usize = long.models.iter().map(prost::Message::encoded_len).sum();
    assert!(bytes <= MODEL_LIST_BYTES);
    let _: &pb::ModelList = &long;
}

/// A `model` option of 100 values with 4,000-byte names, then one value
/// `p/last` whose name makes the encoded `ModelChoice` messages exactly
/// `total` bytes in sum (`is_default` false, 11.2).
fn option_of_bytes(total: usize) -> Value {
    let choice_len = |id: &str, name: &str| {
        prost::Message::encoded_len(&pb::ModelChoice {
            id: id.into(),
            name: name.into(),
            is_default: false,
            note: String::new(),
        })
    };
    let mut values = Vec::new();
    let mut used = 0;
    for n in 0..100 {
        let (id, name) = (format!("p/m{n}"), "n".repeat(4_000));
        used += choice_len(&id, &name);
        values.push(json!({"value": id, "name": name}));
    }
    let rest = total - used;
    let mut name_len = rest;
    while choice_len("p/last", &"n".repeat(name_len)) > rest {
        name_len -= 1;
    }
    assert_eq!(choice_len("p/last", &"n".repeat(name_len)), rest, "an exact size");
    values.push(json!({"value": "p/last", "name": "n".repeat(name_len)}));
    json!([{"id":"model","category":"model","type":"select","currentValue":"p/m0","options":values}])
}

#[test]
fn e55_the_model_list_at_exactly_its_byte_limit_and_one_byte_past() {
    let at = config_models(&option_of_bytes(MODEL_LIST_BYTES));
    assert_eq!(at.models.len(), 101, "exactly MODEL_LIST_BYTES: not cut");
    assert!(!at.cut);
    let past = config_models(&option_of_bytes(MODEL_LIST_BYTES + 1));
    assert_eq!(past.models.len(), 100, "one byte past: the last model is left out");
    assert!(past.cut);
}

// ------------------------------------------------------------ 5.10

#[test]
fn e55_the_rule_of_a_plain_opencode_file() {
    let table: [(&str, &[u8], bool); 14] = [
        ("an empty object", b"{}", true),
        (
            "the three keys",
            br#"{"$schema":"https://opencode.ai/config.json","model":"a/b","small_model":"a/c"}"#,
            true,
        ),
        ("white space and line ends", b"{\r\n  \"model\" : \"a/b\"\r\n}\r\n", true),
        ("a plugin", br#"{"plugin":["x"]}"#, false),
        ("an mcp server", br#"{"mcp":{"x":{"command":["y"]}}}"#, false),
        ("a permission", br#"{"model":"a","permission":{"bash":"allow"}}"#, false),
        ("an agent", br#"{"agent":{"build":{}}}"#, false),
        ("instructions", br#"{"instructions":["x.md"]}"#, false),
        ("a model that is not a text", br#"{"model":5}"#, false),
        ("a comment (jsonc)", b"{\n// mine\n\"model\":\"a\"}", false),
        ("a trailing comma", br#"{"model":"a",}"#, false),
        ("a BOM", b"\xEF\xBB\xBF{}", false),
        ("not an object", br#"["model"]"#, false),
        ("two objects", b"{} {}", false),
    ];
    for (what, bytes, plain) in table {
        assert_eq!(opencode_config_plain(bytes), plain, "{what}");
    }
}

#[test]
fn e55_a_plain_opencode_file_at_its_size_limit() {
    let head = r#"{"model":""#;
    let tail = r#""}"#;
    let fill = PROJECT_CONFIG_FILE_MAX_BYTES as usize - head.len() - tail.len();
    let at = format!("{head}{}{tail}", "m".repeat(fill));
    assert_eq!(at.len() as u64, PROJECT_CONFIG_FILE_MAX_BYTES);
    assert!(opencode_config_plain(at.as_bytes()), "at the limit");
    let past = format!("{head}{}{tail}", "m".repeat(fill + 1));
    assert!(!opencode_config_plain(past.as_bytes()), "one byte past it");
}
