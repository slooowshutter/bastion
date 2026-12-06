//! Test 11 (CONTRACTS-5.md 19.2, card E63): the rows that no earlier card
//! tests by name, and nothing else. Every other row of the table has a test
//! of E59, E60, E61 or E66 that checks exactly that row; `tests/chat/test11.sh`
//! names each of them and does not repeat it.
//!
//! No real agent: the schema of the recordings and the replay agent only.

mod common;

use std::collections::BTreeSet;
use std::path::Path;

use bastion_agent::codex::wire::{self, Input};
use bastion_protocol::pb;
use common::codex_world::{CodexWorld, approvals, items, turn_completed};
use serde_json::Value;

const SCHEMA: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/codex-stream/schema");
const WIRE: &str = include_str!("../../agent/src/codex/wire.rs");

fn schema(file: &str) -> Value {
    let path = Path::new(SCHEMA).join(file);
    let text = std::fs::read_to_string(&path).unwrap_or_else(|error| panic!("{}: {error}", path.display()));
    serde_json::from_str(&text).expect("JSON")
}

/// The definition that a `$ref` names.
fn resolve<'a>(defs: &'a Value, schema: &'a Value) -> &'a Value {
    match schema["$ref"].as_str().and_then(|name| name.strip_prefix("#/definitions/")) {
        Some(name) => &defs[name],
        None => schema,
    }
}

/// Every key of `value` is a property of `schema`, down through objects,
/// lists, `$ref`, `anyOf` and `oneOf` (a union holds when one of its
/// variants does). The error names the path of the first key that is not.
fn keys_in_schema(defs: &Value, schema: &Value, value: &Value, path: &str) -> Result<(), String> {
    let schema = resolve(defs, schema);
    for union in ["anyOf", "oneOf"] {
        if let Some(variants) = schema[union].as_array() {
            let mut errors = Vec::new();
            for variant in variants {
                match keys_in_schema(defs, variant, value, path) {
                    Ok(()) => return Ok(()),
                    Err(error) => errors.push(error),
                }
            }
            // A null variant takes any value that is not an object or a list.
            return Err(errors.join(" | "));
        }
    }
    match value {
        Value::Object(map) => {
            let Some(properties) = schema["properties"].as_object() else {
                return Err(format!("{path}: the schema has no properties for an object"));
            };
            for (key, inner) in map {
                let Some(property) = properties.get(key) else {
                    return Err(format!("{path}.{key} is not a property"));
                };
                keys_in_schema(defs, property, inner, &format!("{path}.{key}"))?;
            }
            Ok(())
        }
        Value::Array(list) => {
            let Some(items) = schema.get("items") else {
                return Ok(());
            };
            list.iter()
                .enumerate()
                .try_for_each(|(n, item)| keys_in_schema(defs, items, item, &format!("{path}[{n}]")))
        }
        _ => Ok(()),
    }
}

/// Every method that `wire.rs` writes: the first text after each
/// `rpc::request(` and `rpc::notification(` of the code (not the tests).
fn methods_in_source() -> BTreeSet<String> {
    let code = WIRE.split("#[cfg(test)]").next().expect("the code");
    let mut found = BTreeSet::new();
    for call in ["rpc::request(", "rpc::notification("] {
        for part in code.split(call).skip(1) {
            let after = part.split("Dialect::Bare,").nth(1).expect("the dialect");
            let open = after.find('"').expect("a method");
            let close = after[open + 1..].find('"').expect("the end of the method");
            found.insert(after[open + 1..open + 1 + close].to_string());
        }
    }
    found
}

/// Schema row of 19.2, first half: every method that `codex/wire.rs`
/// writes is a request of `ClientRequest.json` or a notification of
/// `ClientNotification.json`, and every param key that it writes (also
/// below the top: `clientInfo`, the blocks of `input`) is a property of that
/// method's params. Each line is built in every form that the code has.
#[test]
fn e63_schema_every_method_and_param_key_of_wire_is_in_the_schema() {
    let request = schema("ClientRequest.json");
    let notification = schema("ClientNotification.json");
    let lines: Vec<Vec<u8>> = vec![
        wire::initialize(0, "5.0.0"),
        wire::initialized(),
        wire::thread_start(1, "/w", "", "Instruction."),
        wire::thread_start(1, "/w", "gpt-5.6", "Instruction."),
        wire::thread_resume(2, "t", "/w", "", "Instruction."),
        wire::thread_resume(2, "t", "/w", "gpt-5.6", "Instruction."),
        wire::turn_start(3, "t", &[Input::Text("hi")], "", ""),
        wire::turn_start(
            3,
            "t",
            &[
                Input::Text("hi"),
                Input::Picture {
                    absolute: "/w/a.png",
                    relative: ".context/a.png",
                },
                Input::File {
                    relative: ".context/b.txt",
                },
            ],
            "gpt-5.6",
            "low",
        ),
        wire::turn_interrupt(4, "t", "turn"),
        // CONTRACTS-3.md 18.5 rule 2: the `input` of `turn/start`.
        wire::turn_steer(
            8,
            "t",
            "turn",
            &[
                Input::Text("hi"),
                Input::Picture {
                    absolute: "/w/a.png",
                    relative: ".context/a.png",
                },
            ],
        ),
        wire::config_read(5),
        wire::rate_limits_read(6),
        wire::model_list(7, None),
        wire::model_list(7, Some("cursor")),
    ];
    let mut written = BTreeSet::new();
    for line in &lines {
        let line: Value = serde_json::from_slice(line).expect("a JSON line");
        let method = line["method"].as_str().expect("a method").to_string();
        let (file, defs, variants) = if line.get("id").is_some() {
            ("ClientRequest.json", &request["definitions"], &request["oneOf"])
        } else {
            ("ClientNotification.json", &notification["definitions"], &notification["oneOf"])
        };
        let variant = variants
            .as_array()
            .expect("variants")
            .iter()
            .find(|variant| variant["properties"]["method"]["enum"] == serde_json::json!([method]))
            .unwrap_or_else(|| panic!("{method} is not in {file}"));
        let wanted = variant["required"].as_array().expect("required");
        match (line.get("params"), variant["properties"].get("params")) {
            (Some(params), Some(schema)) => {
                if let Err(error) = keys_in_schema(defs, schema, params, &method) {
                    panic!("{error}: {line}");
                }
            }
            (None, None) => {}
            (None, Some(schema)) => {
                assert!(
                    !wanted.iter().any(|name| name == "params") || schema["type"] == "null",
                    "{method} needs params: {line}"
                );
            }
            (Some(_), None) => panic!("{method} writes params that {file} does not have: {line}"),
        }
        written.insert(method);
    }
    // No method that this test does not build: a new one in `wire.rs`
    // must come here, or it would go to the agent unchecked.
    assert_eq!(written, methods_in_source(), "the methods that wire.rs writes");
    assert_eq!(written.len(), 10);
}

/// The checker itself: a key that the schema does not have is found, at
/// any depth, so the test above cannot pass for the wrong reason.
#[test]
fn e63_schema_a_key_that_is_not_a_property_is_found() {
    let request = schema("ClientRequest.json");
    let defs = &request["definitions"];
    let turn = request["oneOf"]
        .as_array()
        .expect("variants")
        .iter()
        .find(|variant| variant["properties"]["method"]["enum"] == serde_json::json!(["turn/start"]))
        .expect("turn/start");
    let schema = &turn["properties"]["params"];
    let good = serde_json::json!({"threadId": "t", "input": [{"type": "text", "text": "x"}]});
    assert_eq!(keys_in_schema(defs, schema, &good, "turn/start"), Ok(()));
    let top = serde_json::json!({"threadId": "t", "input": [], "sandboxPolicy_typo": 1});
    assert!(keys_in_schema(defs, schema, &top, "turn/start").is_err());
    let deep = serde_json::json!({"threadId": "t", "input": [{"type": "text", "texte": "x"}]});
    assert!(keys_in_schema(defs, schema, &deep, "turn/start").is_err());
}

/// `git commit` in a worktree, `profile-commit` (19.2): the four tool
/// calls, in order, are `printf`, `git add`, `git commit` and `git
/// update-ref` of `main`; each `COMPLETED`, with no approval. (The
/// flags of the profile are `e59_a_commit_in_a_worktree_with_the_profile_of_5_7`.)
#[tokio::test(flavor = "multi_thread")]
async fn e63_profile_commit_runs_printf_add_commit_and_update_ref() {
    let c = CodexWorld::new("profile-commit", &["--hub-ready", "--only-hub"]).await;
    let chat = c.chat().await;
    c.send(&chat.chat_id, "Do these steps").await;
    let events = c.turns(&chat.chat_id, 1).await;
    assert_eq!(
        events.iter().find_map(turn_completed).expect("the end").status(),
        pb::TurnStatus::Completed
    );
    assert!(approvals(&events).is_empty());
    let calls: Vec<pb::Item> = items(&events)
        .into_iter()
        .filter(|item| item.kind() == pb::ItemKind::ToolCall)
        .collect();
    assert!(calls.iter().all(|call| call.status() == pb::ToolStatus::Completed));
    let text = |call: &pb::Item| format!("{} {}", call.input_json, call.title);
    let commands: Vec<String> = calls.iter().map(text).collect();
    let wanted = ["printf", "git add", "git commit", "git update-ref"];
    assert_eq!(commands.len(), 4, "{commands:?}");
    for (command, part) in commands.iter().zip(wanted) {
        assert!(command.contains(part), "{part} in {command}");
    }
    assert!(commands[3].contains("main"), "{}", commands[3]);
}
