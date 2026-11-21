//! Acceptance tests of card E404: `hub::step` and `hub::call_reply`
//! (CONTRACTS-4.md sections 5.2, 5.3 and 6.5 rules 4 and 5; CONTRACTS-3.md
//! section 16.2). The hub tools are built by hand.

use pitwall_agent::hub::{CallOutcome, HubContext, HubStep, call_reply, handle, step};
use pitwall_agent::tools::{HubTool, HubToolKind};
use pitwall_core::limits::{EVENT_TEXT_MAX_BYTES, HUB_RESULT_MAX_BYTES};
use serde_json::{Value, json};

const OFF_TEXT: &str = "This tool is off in Pitwall.";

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

fn empty_schema() -> Value {
    json!({"type": "object", "properties": {}})
}

fn tool(hub_name: &str, description: &str, input_schema: Value, kind: HubToolKind) -> HubTool {
    HubTool {
        hub_name: hub_name.into(),
        description: description.into(),
        input_schema,
        kind,
        offered: true,
        why: String::new(),
        asks: false,
        read_only: true,
    }
}

fn workspace_info() -> HubTool {
    tool(
        "workspace_info",
        "Where this chat works: the project, the branch and its base, the port block, the shared folders and the host.",
        empty_schema(),
        HubToolKind::WorkspaceInfo,
    )
}

fn run_agent() -> HubTool {
    let mut run = tool(
        "run_agent",
        "Run another agent in this workspace.",
        json!({
            "type": "object",
            "properties": {"agent": {"type": "string"}, "task": {"type": "string"}, "model": {"type": "string"}},
            "required": ["agent", "task"],
        }),
        HubToolKind::RunAgent,
    );
    run.asks = true;
    run
}

fn device_run() -> HubTool {
    tool(
        "device_run",
        "Run a command on a device of the owner.",
        json!({"type": "object", "properties": {"device": {"type": "string"}, "command": {"type": "string"}}}),
        HubToolKind::DeviceRun,
    )
}

fn outside(server: &str, name: &str, hub_name: &str) -> HubTool {
    let mut outside = tool(
        hub_name,
        &format!("[{server}] The tool {name}."),
        json!({
            "type": "object",
            "properties": {"query": {"type": "string", "description": "What to look for"}},
            "required": ["query"],
            "additionalProperties": false,
        }),
        HubToolKind::Outside {
            server: server.into(),
            tool: name.into(),
        },
    );
    outside.asks = true;
    outside
}

fn not_offered(mut tool: HubTool, why: &str) -> HubTool {
    tool.offered = false;
    tool.why = why.into();
    tool.asks = false;
    tool
}

/// The tools of a chat: offered ones and ones that are not.
fn tools() -> Vec<HubTool> {
    vec![
        workspace_info(),
        run_agent(),
        device_run(),
        outside("github", "search.issues", "github__search_issues"),
        not_offered(outside("linear", "list", "linear__list"), "The server is not connected."),
        outside("notion", "search", "notion__search"),
        not_offered(outside("notion", "delete", "notion__delete"), ""),
    ]
}

/// The reply of a `Reply(Some(_))` step, checked to be one JSON-RPC line.
fn reply_of(result: HubStep) -> Value {
    match result {
        HubStep::Reply(Some(text)) => line(&text),
        other => panic!("a reply, got {other:?}"),
    }
}

/// One line of JSON-RPC 2.0, read as JSON.
fn line(text: &str) -> Value {
    assert!(!text.contains('\n') && !text.contains('\r'), "one line: {text:?}");
    let value: Value = serde_json::from_str(text).unwrap_or_else(|error| panic!("{text}: {error}"));
    assert_eq!(value["jsonrpc"], "2.0", "{text}");
    value
}

fn call(id: Value, name: &str, arguments: Option<Value>) -> String {
    let mut params = json!({"name": name});
    if let Some(arguments) = arguments {
        params["arguments"] = arguments;
    }
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/call", "params": params}).to_string()
}

fn tool_result(id: Value, text: &str, is_error: bool) -> Value {
    json!({
        "jsonrpc": "2.0",
        "id": id,
        "result": {"content": [{"type": "text", "text": text}], "isError": is_error},
    })
}

fn error(id: Value, code: i64, message: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
}

fn listed(tool: &HubTool) -> Value {
    json!({
        "name": tool.hub_name,
        "description": tool.description,
        "inputSchema": tool.input_schema,
        "annotations": {"readOnlyHint": true},
    })
}

// ------------------------------------------------------------ step

#[test]
fn e404_list_from_offered_tools() {
    let list = json!({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {"cursor": "x"}}).to_string();
    let value = reply_of(step(&list, &context(), &tools()));
    let all = tools();
    let offered: Vec<Value> = all.iter().filter(|tool| tool.offered).map(listed).collect();
    assert_eq!(offered.len(), 5);
    assert_eq!(value, json!({"jsonrpc": "2.0", "id": 2, "result": {"tools": offered}}));
    assert!(value["result"].get("nextCursor").is_none());

    // No tool offered: an empty list.
    let none: Vec<HubTool> = all.into_iter().map(|tool| not_offered(tool, "The server is off.")).collect();
    let value = reply_of(step(&list, &context(), &none));
    assert_eq!(value, json!({"jsonrpc": "2.0", "id": 2, "result": {"tools": []}}));
}

#[test]
fn e404_read_only_hint_only_on_tools_that_read() {
    let list = json!({"jsonrpc": "2.0", "id": "list-1", "method": "tools/list"}).to_string();
    let only_reads = |mut tool: HubTool, read_only: bool| {
        tool.read_only = read_only;
        tool
    };
    let tools = vec![
        workspace_info(),
        only_reads(run_agent(), false),
        only_reads(device_run(), false),
        only_reads(outside("notion", "search", "notion__search"), true),
        only_reads(outside("github", "create.issue", "github__create_issue"), false),
    ];
    let value = reply_of(step(&list, &context(), &tools));
    let listed = value["result"]["tools"].as_array().expect("a list of tools");
    assert_eq!(listed.len(), 5);
    for entry in listed {
        match entry["name"].as_str().expect("a name") {
            // `workspace_info`, and an outside tool that its server marked read-only.
            "workspace_info" | "notion__search" => assert_eq!(entry["annotations"], json!({"readOnlyHint": true}), "{entry}"),
            // Codex asks before these: no `annotations` member at all (5.2).
            _ => assert!(entry.get("annotations").is_none(), "{entry}"),
        }
    }

    // With only `workspace_info`, the list is the one of `handle` plus the annotations (5.3).
    let only = reply_of(step(&list, &context(), &[workspace_info()]));
    let mut before = line(&handle(&list, &context()).expect("a reply"));
    before["result"]["tools"][0]["annotations"] = json!({"readOnlyHint": true});
    assert_eq!(only, before);
}

#[test]
fn e404_workspace_info_answers_as_handle() {
    let messages = [
        json!({
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {"protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "claude-code", "version": "2.1.322"}},
        })
        .to_string(),
        json!({"jsonrpc": "2.0", "id": 2, "method": "initialize", "params": {"protocolVersion": "2099-01-01"}}).to_string(),
        json!({"jsonrpc": "2.0", "id": "p", "method": "ping"}).to_string(),
        json!({"jsonrpc": "2.0", "id": null, "method": "ping"}).to_string(),
        call(json!(3), "workspace_info", None),
        call(json!("info"), "workspace_info", Some(json!({}))),
        json!({"jsonrpc": "2.0", "id": 4, "method": "resources/list"}).to_string(),
        "{not json".to_string(),
        json!([{"jsonrpc": "2.0", "id": 5, "method": "ping"}]).to_string(),
        json!({"jsonrpc": "2.0", "id": 6}).to_string(),
    ];
    for message in &messages {
        let before = line(&handle(message, &context()).expect("a reply"));
        let now = reply_of(step(message, &context(), &tools()));
        assert_eq!(now, before, "{message}");
    }

    // A notification other than `notifications/cancelled` gets no reply.
    for message in [
        json!({"jsonrpc": "2.0", "method": "notifications/initialized"}).to_string(),
        json!({"jsonrpc": "2.0", "method": "ping"}).to_string(),
    ] {
        assert_eq!(handle(&message, &context()), None);
        assert_eq!(step(&message, &context(), &tools()), HubStep::Reply(None), "{message}");
    }
}

#[test]
fn e404_outside_call_is_a_step() {
    let search = outside("notion", "search", "notion__search");
    let arguments = json!({"query": "open bugs", "nested": {"a": [1, 2]}});
    let message = call(json!(7), "notion__search", Some(arguments.clone()));
    assert_eq!(
        step(&message, &context(), &tools()),
        HubStep::Call {
            id: json!(7),
            tool: search.clone(),
            arguments,
        }
    );

    // A text `id` stays a text; missing arguments are an empty object.
    let message = call(json!("call-8"), "notion__search", None);
    assert_eq!(
        step(&message, &context(), &tools()),
        HubStep::Call {
            id: json!("call-8"),
            tool: search,
            arguments: json!({}),
        }
    );

    let message = call(json!(9), "github__search_issues", Some(json!({"query": "x"})));
    assert_eq!(
        step(&message, &context(), &tools()),
        HubStep::Call {
            id: json!(9),
            tool: outside("github", "search.issues", "github__search_issues"),
            arguments: json!({"query": "x"}),
        }
    );
}

#[test]
fn e404_run_agent_and_device_run_are_steps() {
    let arguments = json!({"agent": "opencode", "task": "Fix the test"});
    let message = call(json!(11), "run_agent", Some(arguments.clone()));
    assert_eq!(
        step(&message, &context(), &tools()),
        HubStep::Call {
            id: json!(11),
            tool: run_agent(),
            arguments,
        }
    );

    let arguments = json!({"device": "MacBook", "command": "ls"});
    let message = call(json!("d-1"), "device_run", Some(arguments.clone()));
    assert_eq!(
        step(&message, &context(), &tools()),
        HubStep::Call {
            id: json!("d-1"),
            tool: device_run(),
            arguments,
        }
    );

    let message = call(json!(12), "device_run", None);
    assert_eq!(
        step(&message, &context(), &tools()),
        HubStep::Call {
            id: json!(12),
            tool: device_run(),
            arguments: json!({}),
        }
    );
}

#[test]
fn e404_cancelled_is_a_step() {
    for request_id in [json!(7), json!("call-8")] {
        let message = json!({
            "jsonrpc": "2.0",
            "method": "notifications/cancelled",
            "params": {"requestId": request_id, "reason": "The user stopped it"},
        })
        .to_string();
        assert_eq!(
            step(&message, &context(), &tools()),
            HubStep::Cancel {
                request_id: request_id.clone()
            },
            "{message}"
        );
    }

    // With no `requestId`, or no `params`: nothing to cancel and no reply.
    for message in [
        json!({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"reason": "x"}}).to_string(),
        json!({"jsonrpc": "2.0", "method": "notifications/cancelled"}).to_string(),
    ] {
        assert_eq!(step(&message, &context(), &tools()), HubStep::Reply(None), "{message}");
    }
}

#[test]
fn e404_off_tool_is_refused() {
    let message = call(json!(21), "notion__delete", Some(json!({"page": "p1"})));
    let value = reply_of(step(&message, &context(), &tools()));
    assert_eq!(value, tool_result(json!(21), OFF_TEXT, true));

    let message = call(json!("off"), "notion__delete", None);
    let value = reply_of(step(&message, &context(), &tools()));
    assert_eq!(value, tool_result(json!("off"), OFF_TEXT, true));

    // An engine tool that is off is refused the same way.
    let off = vec![not_offered(run_agent(), ""), not_offered(device_run(), "")];
    for name in ["run_agent", "device_run"] {
        let message = call(json!(22), name, Some(json!({})));
        let value = reply_of(step(&message, &context(), &off));
        assert_eq!(value, tool_result(json!(22), OFF_TEXT, true), "{name}");
    }
}

#[test]
fn e404_not_offered_gives_its_why() {
    let message = call(json!(31), "linear__list", Some(json!({"query": "x"})));
    let value = reply_of(step(&message, &context(), &tools()));
    assert_eq!(value, tool_result(json!(31), "The server is not connected.", true));

    let nested = vec![
        workspace_info(),
        not_offered(run_agent(), "A nested chat cannot start another agent."),
    ];
    let message = call(json!(32), "run_agent", Some(json!({"agent": "claude", "task": "x"})));
    let value = reply_of(step(&message, &context(), &nested));
    assert_eq!(value, tool_result(json!(32), "A nested chat cannot start another agent.", true));
}

#[test]
fn e404_arguments_not_an_object() {
    for arguments in [json!([1, 2]), json!("query"), json!(5), json!(true), Value::Null] {
        for name in ["notion__search", "workspace_info", "run_agent", "notion__delete", "nope"] {
            let message = call(json!(41), name, Some(arguments.clone()));
            let value = reply_of(step(&message, &context(), &tools()));
            assert_eq!(
                value,
                error(json!(41), -32602, "arguments must be an object"),
                "{name} with {arguments}"
            );
        }
    }
}

#[test]
fn e404_unknown_tool() {
    let message = call(json!(51), "nope", Some(json!({})));
    let value = reply_of(step(&message, &context(), &tools()));
    assert_eq!(value, error(json!(51), -32602, "unknown tool nope"));

    // An engine tool that is not in the list of the chat is unknown.
    let message = call(json!(52), "device_run", None);
    let value = reply_of(step(&message, &context(), &[workspace_info()]));
    assert_eq!(value, error(json!(52), -32602, "unknown tool device_run"));

    // The full form of a name is not a hub name.
    let message = call(json!(53), "mcp__pitwall__notion__search", None);
    let value = reply_of(step(&message, &context(), &tools()));
    assert_eq!(value, error(json!(53), -32602, "unknown tool mcp__pitwall__notion__search"));

    // No name, or a name that is not a text: the name is empty.
    for params in [json!({}), json!({"name": 5})] {
        let message = json!({"jsonrpc": "2.0", "id": 54, "method": "tools/call", "params": params}).to_string();
        let value = reply_of(step(&message, &context(), &tools()));
        assert_eq!(value, error(json!(54), -32602, "unknown tool "), "{params}");
    }
    let message = json!({"jsonrpc": "2.0", "id": 55, "method": "tools/call"}).to_string();
    let value = reply_of(step(&message, &context(), &tools()));
    assert_eq!(value, error(json!(55), -32602, "unknown tool "));
}

// ------------------------------------------------------------ call_reply

#[test]
fn e404_reply_passes_result() {
    let result = json!({
        "content": [
            {"type": "text", "text": "Two pages:\n\"Bugs\" and é"},
            {"type": "image", "data": "aGVsbG8=", "mimeType": "image/png"},
            {"type": "resource_link", "uri": "notion://page/1", "name": "Bugs"},
        ],
        "isError": false,
        "structuredContent": {"pages": [{"id": 1, "title": "Bugs"}]},
    });
    for id in [json!(61), json!("call-62"), Value::Null] {
        let text = call_reply(&id, &CallOutcome::Result(result.clone()));
        assert_eq!(line(&text), json!({"jsonrpc": "2.0", "id": id, "result": result}), "{id}");
    }
}

#[test]
fn e404_reply_cuts_large_result() {
    let id = json!(71);
    // The size of the line of a result of one text block.
    let line_len = |text: &str| {
        json!({"jsonrpc": "2.0", "id": 71, "result": {"content": [{"type": "text", "text": text}], "isError": false}})
            .to_string()
            .len()
    };
    let room = HUB_RESULT_MAX_BYTES - line_len("");
    let at = "a".repeat(room);
    assert_eq!(line_len(&at), HUB_RESULT_MAX_BYTES);

    // At the limit: passed as it came.
    let fits = json!({"content": [{"type": "text", "text": at}], "isError": false});
    let text = call_reply(&id, &CallOutcome::Result(fits.clone()));
    assert_eq!(text.len(), HUB_RESULT_MAX_BYTES);
    assert_eq!(line(&text), json!({"jsonrpc": "2.0", "id": 71, "result": fits}));

    // One byte past it: cut.
    let past = format!("{at}a");
    let text = call_reply(
        &id,
        &CallOutcome::Result(json!({"content": [{"type": "text", "text": past}], "isError": false})),
    );
    assert!(text.len() <= HUB_RESULT_MAX_BYTES, "{}", text.len());
    let value = line(&text);
    let content = value["result"]["content"].as_array().expect("content");
    assert_eq!(content.len(), 2, "the kept part and the cut line");
    let kept = content[0]["text"].as_str().expect("a text");
    assert!(past.starts_with(kept) && kept.len() < past.len());
    assert_cut_line(&content[1], past.len() - kept.len());
    assert_eq!(value["result"]["isError"], false);

    // Escapes count: quotes and line ends take two bytes each in the line.
    // The second block is made of two-byte characters, so its cut falls at a
    // character border.
    let first = "\"quoted\"\n".repeat(HUB_RESULT_MAX_BYTES / 18);
    let second = "é".repeat(HUB_RESULT_MAX_BYTES / 2);
    let large = json!({
        "content": [
            {"type": "text", "text": first},
            {"type": "image", "data": "aGVsbG8=", "mimeType": "image/png"},
            {"type": "text", "text": second},
            {"type": "text", "text": "never reached"},
        ],
        "isError": true,
        "structuredContent": {"big": second},
    });
    let text = call_reply(&json!("big"), &CallOutcome::Result(large));
    assert!(text.len() <= HUB_RESULT_MAX_BYTES, "{}", text.len());
    let value = line(&text);
    assert_eq!(value["id"], "big");
    let result = value["result"].as_object().expect("a result");
    assert!(!result.contains_key("structuredContent"), "{result:?}");
    assert_eq!(result["isError"], true);
    let content = result["content"].as_array().expect("content");
    for block in content {
        assert_eq!(block["type"], "text", "only text blocks are kept: {block}");
    }
    assert_eq!(content.len(), 3, "{content:?}");
    assert_eq!(content[0]["text"], first);
    let kept = content[1]["text"].as_str().expect("a text");
    assert!(!kept.is_empty() && second.starts_with(kept) && kept.len() < second.len());
    assert_cut_line(&content[2], second.len() - kept.len());
}

/// The last block of a cut result: `[Pitwall cut this result: <n> bytes left out]`,
/// with `n` at least the text bytes that were left out.
fn assert_cut_line(block: &Value, at_least: usize) {
    assert_eq!(block["type"], "text", "{block}");
    let text = block["text"].as_str().expect("a text");
    let n = text
        .strip_prefix("[Pitwall cut this result: ")
        .and_then(|rest| rest.strip_suffix(" bytes left out]"))
        .unwrap_or_else(|| panic!("the cut line: {text}"));
    let n: usize = n.parse().unwrap_or_else(|error| panic!("{text}: {error}"));
    assert!(n >= at_least, "{text}: at least {at_least}");
}

#[test]
fn e404_reply_of_server_error() {
    let outcome = CallOutcome::ServerError {
        server: "notion".into(),
        code: -32603,
        message: "Internal error: the page \"x\" is locked".into(),
    };
    let text = call_reply(&json!(81), &outcome);
    assert_eq!(
        line(&text),
        tool_result(
            json!(81),
            "notion answered with error -32603: Internal error: the page \"x\" is locked",
            true
        )
    );

    // The message at the limit is whole; one byte past it is cut at the limit.
    let at = "m".repeat(EVENT_TEXT_MAX_BYTES);
    let text = call_reply(
        &json!("e"),
        &CallOutcome::ServerError {
            server: "github".into(),
            code: 404,
            message: at.clone(),
        },
    );
    assert_eq!(
        line(&text),
        tool_result(json!("e"), &format!("github answered with error 404: {at}"), true)
    );
    let text = call_reply(
        &json!("e"),
        &CallOutcome::ServerError {
            server: "github".into(),
            code: 404,
            message: format!("{at}m"),
        },
    );
    assert_eq!(
        line(&text),
        tool_result(json!("e"), &format!("github answered with error 404: {at}"), true)
    );
}

#[test]
fn e404_reply_of_text() {
    let text = call_reply(
        &json!(91),
        &CallOutcome::Text {
            text: "The owner denied this tool call.\nNot now".into(),
            is_error: true,
        },
    );
    assert_eq!(
        line(&text),
        tool_result(json!(91), "The owner denied this tool call.\nNot now", true)
    );

    let text = call_reply(
        &json!("run-1"),
        &CallOutcome::Text {
            text: "Done.\n(chat: Fix the test)".into(),
            is_error: false,
        },
    );
    assert_eq!(line(&text), tool_result(json!("run-1"), "Done.\n(chat: Fix the test)", false));
}
