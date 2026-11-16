//! Acceptance tests of card E53: what the engine writes to `codex
//! app-server` (CONTRACTS-5.md 5.1 to 5.5, 5.8, 5.9, 9.2, 11.1, 12.3).
//!
//! The `sent` files of `profile-commit`, `hub` and `hub-resume` hold the
//! params of this contract (no `sandbox`, no `sandboxPolicy`, the six
//! params of `thread/resume`): each line is rebuilt from the values that it
//! holds and compared as parsed JSON, with `params.clientInfo` of
//! `initialize` replaced (the recorder named itself `pitwall-recorder`).
//! The ten older `sent` files hold `sandbox` or `sandboxPolicy` and are not
//! compared. The argument lists of the three recordings give the filesystem
//! table of the profile, byte for byte.

use pitwall_agent::codex::wire::{
    Access, ApprovalKind, ArgsError, ChatArgs, Input, ProfileEntry, approval_answer, chat_args, config_read, filesystem_table, initialize,
    initialized, model_list, not_supported, rate_limits_read, server_name_ok, side_args, thread_resume, thread_start, turn_interrupt,
    turn_start,
};
use pitwall_protocol::pb::ApprovalOption;
use serde_json::{Value, json};

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/codex-stream");
const BUILD: &str = "5.0.0-test";

fn lines(name: &str, file: &str) -> Vec<Value> {
    let path = format!("{FIXTURES}/{name}.{file}.jsonl");
    std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("{path}: {error}"))
        .lines()
        .map(|line| serde_json::from_str(line).expect("JSON"))
        .collect()
}

fn argv(name: &str) -> Vec<String> {
    let path = format!("{FIXTURES}/{name}.result.json");
    let result: Value = serde_json::from_str(&std::fs::read_to_string(&path).expect("read")).expect("JSON");
    result["argv"]
        .as_array()
        .expect("argv")
        .iter()
        .map(|arg| arg.as_str().expect("text").to_string())
        .collect()
}

fn json_of(line: &[u8]) -> Value {
    serde_json::from_slice(line).unwrap_or_else(|error| panic!("not JSON ({error}): {}", String::from_utf8_lossy(line)))
}

fn text(value: &Value) -> &str {
    value.as_str().unwrap_or_default()
}

/// Rebuilds one recorded line with the function of this card for it.
fn rebuild(sent: &Value, asked: &[(Value, String)]) -> Vec<u8> {
    let params = &sent["params"];
    let id = sent["id"].as_u64();
    match text(&sent["method"]) {
        "initialize" => initialize(id.expect("id"), BUILD),
        "initialized" => initialized(),
        "thread/start" => thread_start(
            id.expect("id"),
            text(&params["cwd"]),
            text(&params["model"]),
            text(&params["developerInstructions"]),
        ),
        "thread/resume" => thread_resume(
            id.expect("id"),
            text(&params["threadId"]),
            text(&params["cwd"]),
            text(&params["model"]),
            text(&params["developerInstructions"]),
        ),
        "turn/start" => {
            let blocks: Vec<Input> = params["input"]
                .as_array()
                .expect("input")
                .iter()
                .map(|block| Input::Text(text(&block["text"])))
                .collect();
            turn_start(
                id.expect("id"),
                text(&params["threadId"]),
                &blocks,
                text(&params["model"]),
                text(&params["effort"]),
            )
        }
        "" => {
            let (_, method) = asked
                .iter()
                .find(|(request, _)| *request == sent["id"])
                .expect("the request that this line answers");
            let kind = match method.as_str() {
                "item/commandExecution/requestApproval" => ApprovalKind::Command,
                "item/fileChange/requestApproval" => ApprovalKind::FileChange,
                _ => ApprovalKind::McpTool,
            };
            let decision = match text(&sent["result"]["decision"]).max(text(&sent["result"]["action"])) {
                "accept" => ApprovalOption::AllowOnce,
                "decline" => ApprovalOption::Deny,
                _ => ApprovalOption::DenyAndStop,
            };
            approval_answer(&sent["id"], kind, decision).expect("an answer")
        }
        other => panic!("a line of the method {other}"),
    }
}

fn check_recording(name: &str) -> usize {
    let asked: Vec<(Value, String)> = lines(name, "frames")
        .iter()
        .map(|line| &line["json"])
        .filter(|message| message.get("id").is_some() && message["method"].is_string())
        .map(|message| (message["id"].clone(), text(&message["method"]).to_string()))
        .collect();
    let mut count = 0;
    for entry in lines(name, "sent") {
        let line = text(&entry["line"]);
        let mut recorded: Value = serde_json::from_str(line).expect("JSON");
        if recorded["method"] == "initialize" {
            recorded["params"]["clientInfo"] = json!({"name": "pitwall", "title": "Pitwall", "version": BUILD});
        }
        let built = json_of(&rebuild(&recorded, &asked));
        assert_eq!(built, recorded, "{name}: {line}");
        assert!(built["params"].get("sandbox").is_none() && built["params"].get("sandboxPolicy").is_none());
        count += 1;
    }
    count
}

#[test]
fn e53_the_lines_of_profile_commit_hub_and_hub_resume_are_rebuilt() {
    assert_eq!(check_recording("profile-commit"), 4);
    assert_eq!(check_recording("hub"), 5);
    assert_eq!(check_recording("hub-resume"), 8);
}

#[test]
fn e53_the_exact_lines_of_the_handshake() {
    assert_eq!(
        initialize(1, "1.2.3"),
        br#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"pitwall","title":"Pitwall","version":"1.2.3"}}}"#
    );
    assert_eq!(initialized(), br#"{"method":"initialized"}"#);
    assert_eq!(
        json_of(&thread_start(2, "/w", "", "Be brief.")),
        json!({"id":2,"method":"thread/start","params":{"cwd":"/w","approvalPolicy":"on-request","developerInstructions":"Be brief."}}),
        "no model when the chat has none"
    );
    assert_eq!(
        json_of(&thread_resume(2, "t-1", "/w", "gpt-x", "Be brief.")),
        json!({"id":2,"method":"thread/resume","params":{"threadId":"t-1","excludeTurns":true,"cwd":"/w","model":"gpt-x",
            "approvalPolicy":"on-request","developerInstructions":"Be brief."}})
    );
}

#[test]
fn e53_a_prompt_and_an_interrupt() {
    let blocks = [
        Input::Text("Look at this"),
        Input::Picture {
            absolute: "/w/.context/attachments/1/a.png",
            relative: ".context/attachments/1/a.png",
        },
        Input::File {
            relative: ".context/attachments/1/notes.pdf",
        },
    ];
    assert_eq!(
        json_of(&turn_start(3, "t-1", &blocks, "", "")),
        json!({"id":3,"method":"turn/start","params":{"threadId":"t-1","input":[
            {"type":"text","text":"Look at this"},
            {"type":"localImage","path":"/w/.context/attachments/1/a.png"},
            {"type":"text","text":".context/attachments/1/a.png"},
            {"type":"text","text":".context/attachments/1/notes.pdf"}]}}),
        "no model and no effort when the chat has none"
    );
    assert_eq!(
        json_of(&turn_start(4, "t-1", &[Input::Text("go")], "gpt-x", "high")),
        json!({"id":4,"method":"turn/start","params":{"threadId":"t-1","input":[{"type":"text","text":"go"}],"model":"gpt-x","effort":"high"}})
    );
    assert_eq!(
        turn_interrupt(5, "t-1", "u-9"),
        br#"{"id":5,"method":"turn/interrupt","params":{"threadId":"t-1","turnId":"u-9"}}"#
    );
}

#[test]
fn e53_the_requests_of_a_side_process() {
    let recorded = |name: &str, method: &str| -> Vec<u8> {
        lines(name, "sent")
            .iter()
            .map(|entry| text(&entry["line"]).to_string())
            .find(|line| line.contains(method))
            .expect("the line")
            .into_bytes()
    };
    assert_eq!(config_read(2), recorded("config-read", "config/read"));
    assert_eq!(rate_limits_read(2), recorded("limits", "account/rateLimits/read"));
    assert_eq!(
        model_list(4, None),
        br#"{"id":4,"method":"model/list","params":{"includeHidden":false}}"#
    );
    assert_eq!(
        json_of(&model_list(5, Some("c-2"))),
        json!({"id":5,"method":"model/list","params":{"includeHidden":false,"cursor":"c-2"}})
    );
}

#[test]
fn e53_the_answers_to_an_approval() {
    let id = json!(0);
    for (kind, word) in [(ApprovalKind::Command, "decision"), (ApprovalKind::FileChange, "decision")] {
        for (decision, d) in [
            (ApprovalOption::AllowOnce, "accept"),
            (ApprovalOption::Deny, "decline"),
            (ApprovalOption::DenyAndStop, "cancel"),
        ] {
            let line = approval_answer(&id, kind, decision).expect("an answer");
            assert_eq!(json_of(&line), json!({"id":0,"result":{word: d}}));
        }
    }
    assert_eq!(
        approval_answer(&id, ApprovalKind::McpTool, ApprovalOption::AllowOnce).expect("an answer"),
        br#"{"id":0,"result":{"action":"accept","content":{}}}"#
    );
    assert_eq!(
        json_of(&approval_answer(&id, ApprovalKind::McpTool, ApprovalOption::Deny).expect("an answer")),
        json!({"id":0,"result":{"action":"decline"}})
    );
    assert_eq!(
        json_of(&approval_answer(&json!("r"), ApprovalKind::McpTool, ApprovalOption::DenyAndStop).expect("an answer")),
        json!({"id":"r","result":{"action":"cancel"}})
    );
    for other in [ApprovalOption::AllowSession, ApprovalOption::Unspecified] {
        assert_eq!(approval_answer(&id, ApprovalKind::Command, other), None, "{other:?}");
    }
    assert_eq!(
        not_supported(&json!(7)),
        br#"{"id":7,"error":{"code":-32601,"message":"not supported by this host"}}"#
    );
}

// ------------------------------------------------------------ the arguments

/// The entries of a recorded filesystem table after the four fixed ones.
fn entries_of(table: &str) -> Vec<ProfileEntry> {
    let head = r#"{":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write""#;
    let mut rest = table
        .strip_prefix(head)
        .expect("the fixed entries")
        .strip_suffix('}')
        .expect("the end");
    let mut found = Vec::new();
    while let Some(after) = rest.strip_prefix(", ") {
        let mut stream = serde_json::Deserializer::from_str(after).into_iter::<String>();
        let path = stream.next().expect("a key").expect("a JSON string");
        let after = &after[stream.byte_offset()..];
        let (access, tail) = if let Some(tail) = after.strip_prefix(r#" = "write""#) {
            (Access::Write, tail)
        } else {
            (Access::Read, after.strip_prefix(r#" = "read""#).expect("an access"))
        };
        found.push(ProfileEntry { path, access });
        rest = tail;
    }
    assert!(rest.is_empty(), "the rest of the table: {rest}");
    found
}

#[test]
fn e53_the_filesystem_table_is_the_recorded_one() {
    for name in ["profile-commit", "hub", "hub-resume"] {
        let args = argv(name);
        let table = args
            .iter()
            .find_map(|arg| arg.strip_prefix("permissions.pitwall.filesystem="))
            .expect("the profile flag");
        let entries = entries_of(table);
        assert_eq!(entries.len(), 12, "{name}");
        assert_eq!(filesystem_table(&entries), table, "{name}");
    }
    assert_eq!(
        filesystem_table(&[]),
        r#"{":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write"}"#
    );
    let odd = [ProfileEntry {
        path: "/w/a \"b\"\\c".into(),
        access: Access::Read,
    }];
    assert!(
        filesystem_table(&odd).ends_with(r#", "/w/a \"b\"\\c" = "read"}"#),
        "a path is a JSON string"
    );
    assert!(!filesystem_table(&odd).contains('\n'));
}

fn sample(owner: &[String], provider: &str) -> Result<Vec<String>, ArgsError> {
    let rest = vec!["--flag".to_string()];
    let profile = [ProfileEntry {
        path: "/w/.git/worktrees/w".into(),
        access: Access::Write,
    }];
    chat_args(&ChatArgs {
        rest: &rest,
        owner_servers: owner,
        tool: "/opt/pitwall/bin/pitwall",
        root: "/r",
        chat_id: "c-1",
        profile: &profile,
        model_provider: provider,
    })
}

#[test]
fn e53_the_arguments_of_a_chat_process() {
    let owner = vec!["alpha".to_string(), "beta-2".to_string()];
    let table = r#"{":minimal" = "read", ":root" = "read", ":project_roots" = {"." = "write"}, ":tmpdir" = "write", "/w/.git/worktrees/w" = "write"}"#;
    let wanted: Vec<String> = [
        "--flag",
        "app-server",
        "-c",
        "notify=[]",
        "-c",
        "features.multi_agent=false",
        "-c",
        "features.apps=false",
        "-c",
        "features.plugins=false",
        "-c",
        "mcp_servers.alpha.enabled=false",
        "-c",
        "mcp_servers.beta-2.enabled=false",
        "-c",
        r#"mcp_servers.pitwall.command="/opt/pitwall/bin/pitwall""#,
        "-c",
        r#"mcp_servers.pitwall.args=["--root","/r","mcp","--chat","c-1"]"#,
        "-c",
        &format!("permissions.pitwall.filesystem={table}"),
        "-c",
        "permissions.pitwall.network.enabled=false",
        "-c",
        r#"default_permissions="pitwall""#,
    ]
    .iter()
    .map(|arg| arg.to_string())
    .collect();
    assert_eq!(sample(&owner, "").expect("arguments"), wanted);
    let mut with_provider = wanted.clone();
    with_provider.extend(["-c".to_string(), r#"model_provider="local""#.to_string()]);
    assert_eq!(sample(&owner, "local").expect("arguments"), with_provider);
}

#[test]
fn e53_an_owner_server_that_cannot_be_turned_off() {
    assert_eq!(sample(&["pitwall".into()], ""), Err(ArgsError::HubName));
    assert_eq!(
        sample(&["plain".into(), "a.b".into()], ""),
        Err(ArgsError::ServerName("a.b".into()))
    );
    assert_eq!(
        sample(&["a.b".into(), "pitwall".into()], ""),
        Err(ArgsError::HubName),
        "the hub name first"
    );
    for good in ["alpha", "beta-2", "x_y", "A9", "-"] {
        assert!(server_name_ok(good), "{good}");
    }
    for bad in ["", "a.b", "a b", "é", "a\"b", "a=b", "a\n"] {
        assert!(!server_name_ok(bad), "{bad:?}");
    }
}

#[test]
fn e53_the_arguments_of_a_side_process_are_the_recorded_ones() {
    let recorded = argv("config-read");
    assert_eq!(side_args(&[], ""), recorded[1..].to_vec());
    let mut with_provider = recorded[1..].to_vec();
    with_provider.extend(["-c".to_string(), r#"model_provider="local""#.to_string()]);
    assert_eq!(side_args(&[], "local"), with_provider);
    assert_eq!(side_args(&["x".to_string()], "")[0], "x");
}
