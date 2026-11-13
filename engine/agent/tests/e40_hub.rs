//! Acceptance tests of card E40: the tool hub as a function of one
//! JSON-RPC message (CONTRACTS-3.md sections 16.2 to 16.4).

use std::path::Path;

use pitwall_agent::hub::{HubContext, SERVER_NAME, allowed_tools, handle, mcp_config};
use serde_json::{Value, json};

/// A workspace with a port and two shared folders.
fn context() -> HubContext {
    HubContext {
        engine_build: "0.1.0+test".into(),
        project: "Pitwall".into(),
        host: "Mac of the owner".into(),
        folder: "/Users/owner/pitwall/workspaces/caracas".into(),
        branch: "caracas".into(),
        start_ref: "origin/main".into(),
        port: Some(3_000),
        port_block: 10,
        shared: vec!["data".into(), "var/cache".into()],
    }
}

/// The reply to a message, read as JSON. It is one line.
fn reply(message: &str) -> Value {
    reply_in(message, &context())
}

fn reply_in(message: &str, ctx: &HubContext) -> Value {
    let text = handle(message, ctx).unwrap_or_else(|| panic!("{message} gets a reply"));
    assert!(!text.contains('\n') && !text.contains('\r'), "one line: {text:?}");
    let value: Value = serde_json::from_str(&text).unwrap_or_else(|error| panic!("{text}: {error}"));
    assert_eq!(value["jsonrpc"], "2.0", "{text}");
    value
}

/// The reply is an error with this code and message, and nothing else.
fn assert_error(value: &Value, id: Value, code: i64, message: &str) {
    assert_eq!(
        *value,
        json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
    );
}

const INFO_TEXT: &str = "\
project: Pitwall
host: Mac of the owner
folder: /Users/owner/pitwall/workspaces/caracas
branch: caracas, made from origin/main
ports: 3000 to 3009
shared folders: data, var/cache
attachments: .context/attachments/";

#[test]
fn e40_initialize_answers_with_a_known_version_of_the_request() {
    for version in ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"] {
        let request = json!({
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {
                "protocolVersion": version,
                "capabilities": {"roots": {}},
                "clientInfo": {"name": "claude-code", "version": "2.1.322"},
            },
        });
        assert_eq!(
            reply(&request.to_string()),
            json!({
                "jsonrpc": "2.0",
                "id": 1,
                "result": {
                    "protocolVersion": version,
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "pitwall", "version": "0.1.0+test"},
                },
            }),
            "{version}"
        );
    }
}

#[test]
fn e40_initialize_answers_2025_06_18_for_any_other_version() {
    for params in [
        json!({"protocolVersion": "2099-01-01"}),
        json!({"protocolVersion": ""}),
        json!({"protocolVersion": 20250618}),
        json!({}),
        Value::Null,
    ] {
        let request = json!({"jsonrpc": "2.0", "id": "init", "method": "initialize", "params": params});
        let value = reply(&request.to_string());
        assert_eq!(value["id"], "init");
        assert_eq!(value["result"]["protocolVersion"], "2025-06-18", "{params}");
        assert_eq!(value["result"]["capabilities"], json!({"tools": {}}));
    }
    // No `params` at all.
    let value = reply(r#"{"jsonrpc":"2.0","id":2,"method":"initialize"}"#);
    assert_eq!(value["result"]["protocolVersion"], "2025-06-18");
}

#[test]
fn e40_a_notification_gets_no_reply() {
    let ctx = context();
    for message in [
        r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        r#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3}}"#,
        r#"{"jsonrpc":"2.0","method":"notifications/not_known"}"#,
        r#"{"jsonrpc":"2.0","method":"ping"}"#,
        r#"{"jsonrpc":"2.0","method":"tools/call","params":{"name":"workspace_info"}}"#,
        r#"{"jsonrpc":"2.0","method":"no/such/method"}"#,
    ] {
        assert_eq!(handle(message, &ctx), None, "{message}");
    }
}

#[test]
fn e40_ping_answers_an_empty_result() {
    assert_eq!(
        reply(r#"{"jsonrpc":"2.0","id":7,"method":"ping"}"#),
        json!({"jsonrpc": "2.0", "id": 7, "result": {}})
    );
}

#[test]
fn e40_the_id_comes_back_as_it_came() {
    for id in [json!(0), json!(41), json!("a-text-id"), json!("7"), Value::Null] {
        let request = json!({"jsonrpc": "2.0", "id": id, "method": "ping"});
        assert_eq!(reply(&request.to_string()), json!({"jsonrpc": "2.0", "id": id, "result": {}}));
        let request = json!({"jsonrpc": "2.0", "id": id, "method": "no/such/method"});
        assert_eq!(reply(&request.to_string())["id"], id);
    }
}

#[test]
fn e40_tools_list_holds_workspace_info() {
    let expected = json!({
        "jsonrpc": "2.0",
        "id": 2,
        "result": {
            "tools": [{
                "name": "workspace_info",
                "description": "Where this chat works: the project, the branch and its base, the port block, the shared folders and the host.",
                "inputSchema": {"type": "object", "properties": {}},
                "annotations": {"readOnlyHint": true},
            }],
        },
    });
    assert_eq!(reply(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#), expected);
    assert_eq!(reply(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#), expected);
    assert_eq!(
        reply(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"cursor":"x"}}"#),
        expected
    );
}

#[test]
fn e40_only_workspace_info_is_marked_read_only() {
    let value = reply(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#);
    let tools = value["result"]["tools"].as_array().expect("tools is an array");
    assert!(tools.iter().any(|tool| tool["name"] == "workspace_info"));
    for tool in tools {
        if tool["name"] == "workspace_info" {
            // A JSON boolean, with the MCP spelling.
            assert_eq!(tool["annotations"], json!({"readOnlyHint": true}), "{tool}");
        } else {
            assert!(tool.get("annotations").is_none(), "{tool}");
        }
    }
}

#[test]
fn e40_tools_call_gives_the_text_of_workspace_info() {
    let expected = json!({
        "jsonrpc": "2.0",
        "id": 3,
        "result": {"content": [{"type": "text", "text": INFO_TEXT}], "isError": false},
    });
    for params in [
        json!({"name": "workspace_info", "arguments": {}}),
        json!({"name": "workspace_info"}),
        json!({"name": "workspace_info", "arguments": {"not": "read"}, "_meta": {"progressToken": 1}}),
    ] {
        let request = json!({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": params});
        assert_eq!(reply(&request.to_string()), expected, "{params}");
    }
}

#[test]
fn e40_workspace_info_leaves_out_what_the_workspace_does_not_have() {
    let call = r#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"workspace_info","arguments":{}}}"#;
    let text_in = |ctx: &HubContext| {
        reply_in(call, ctx)["result"]["content"][0]["text"]
            .as_str()
            .expect("a text")
            .to_string()
    };

    let mut bare = context();
    bare.port = None;
    bare.shared.clear();
    assert_eq!(
        text_in(&bare),
        "project: Pitwall\nhost: Mac of the owner\nfolder: /Users/owner/pitwall/workspaces/caracas\n\
         branch: caracas, made from origin/main\nattachments: .context/attachments/"
    );

    // A value with a quote and a backslash comes back as it was: the reply is built as JSON.
    let mut odd = context();
    odd.project = "The \"best\" one\\".into();
    odd.shared = vec!["one".into()];
    odd.port = Some(65_530);
    let text = text_in(&odd);
    assert!(text.starts_with("project: The \"best\" one\\\nhost: "), "{text}");
    assert!(text.contains("\nports: 65530 to 65539\nshared folders: one\n"), "{text}");
}

#[test]
fn e40_an_unknown_tool_is_the_error_32602() {
    let value = reply(r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"delete_everything","arguments":{}}}"#);
    assert_error(&value, json!(4), -32602, "unknown tool delete_everything");
    // The name of another server's form is not known either.
    let value = reply(r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"mcp__pitwall__workspace_info"}}"#);
    assert_error(&value, json!(4), -32602, "unknown tool mcp__pitwall__workspace_info");
    // No name.
    for message in [
        r#"{"jsonrpc":"2.0","id":4,"method":"tools/call"}"#,
        r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{}}"#,
        r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":5}}"#,
    ] {
        assert_error(&reply(message), json!(4), -32602, "unknown tool ");
    }
}

#[test]
fn e40_an_unknown_method_is_the_error_32601() {
    for method in ["resources/list", "prompts/list", "tools/call/extra", "Ping", ""] {
        let request = json!({"jsonrpc": "2.0", "id": "x", "method": method});
        assert_error(&reply(&request.to_string()), json!("x"), -32601, "method not found");
    }
}

#[test]
fn e40_a_line_that_is_not_json_is_the_error_32700() {
    for message in ["", "   ", "hello", "{", r#"{"jsonrpc":"2.0","id":1,"method":"ping""#, "{\"id\":1}}"] {
        assert_error(&reply(message), Value::Null, -32700, "parse error");
    }
}

#[test]
fn e40_a_message_with_no_method_is_the_error_32600() {
    for message in [
        r#"{"jsonrpc":"2.0","id":1}"#,
        r#"{"jsonrpc":"2.0","id":1,"result":{}}"#,
        r#"{"jsonrpc":"2.0","id":1,"method":5}"#,
        r#"{"jsonrpc":"2.0","id":1,"method":null}"#,
        r#"{}"#,
        r#"[]"#,
        r#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#,
        r#"5"#,
        r#""ping""#,
        r#"null"#,
    ] {
        assert_error(&reply(message), Value::Null, -32600, "invalid request");
    }
}

#[test]
fn e40_mcp_config_is_json_with_the_args_in_order() {
    let config = mcp_config(
        Path::new("/opt/pitwall/bin/pitwall"),
        Path::new("/opt/pitwall"),
        "11111111-1111-4111-8111-111111111111",
    );
    assert!(!config.contains('\n'), "one line: {config:?}");
    let value: Value = serde_json::from_str(&config).expect("valid JSON");
    assert_eq!(
        value,
        json!({
            "mcpServers": {
                "pitwall": {
                    "type": "stdio",
                    "command": "/opt/pitwall/bin/pitwall",
                    "args": ["--root", "/opt/pitwall", "mcp", "--chat", "11111111-1111-4111-8111-111111111111"],
                },
            },
        })
    );
    assert_eq!(SERVER_NAME, "pitwall");

    // A path of an app bundle, with a space, a quote and a backslash.
    let tool = "/Applications/Pit \"wall\".app/Contents/Helpers/pitwall";
    let root = "/Users/the owner/back\\slash/.pitwall";
    let value: Value = serde_json::from_str(&mcp_config(Path::new(tool), Path::new(root), "chat")).expect("valid JSON");
    assert_eq!(value["mcpServers"]["pitwall"]["command"], tool);
    assert_eq!(
        value["mcpServers"]["pitwall"]["args"],
        json!(["--root", root, "mcp", "--chat", "chat"])
    );
}

#[test]
fn e40_allowed_tools_names_the_tool_as_the_agent_does() {
    assert_eq!(allowed_tools(), "mcp__pitwall__workspace_info");
}
