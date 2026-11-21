//! Acceptance tests of card E50: one line of JSON-RPC (CONTRACTS-5.md 4.3),
//! against every line that the recorder sent to `codex app-server`
//! (`tests/fixtures/codex-stream/`, no `"jsonrpc"` key) and to `opencode acp`
//! (`tests/fixtures/opencode-acp/`, `"jsonrpc":"2.0"`), and every frame
//! that the two agents printed.
//!
//! A rebuilt line is compared with the recorded one as parsed JSON (the
//! order of the keys inside `params` and `result` is free, 4.3 rule 2), and
//! in the order of its top-level keys.

use std::fmt;

use pitwall_agent::rpc::{Dialect, Shape, error, id_text, notification, request, result, shape};
use serde::de::{Deserialize, Deserializer, IgnoredAny, MapAccess, Visitor};
use serde_json::{Value, json};

const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures");

/// The keys of the top level of one JSON object, in the order of its text.
struct KeyOrder(Vec<String>);

impl<'de> Deserialize<'de> for KeyOrder {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<KeyOrder, D::Error> {
        struct Keys;
        impl<'de> Visitor<'de> for Keys {
            type Value = KeyOrder;
            fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
                f.write_str("an object")
            }
            fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<KeyOrder, A::Error> {
                let mut keys = Vec::new();
                while let Some(key) = map.next_key::<String>()? {
                    map.next_value::<IgnoredAny>()?;
                    keys.push(key);
                }
                Ok(KeyOrder(keys))
            }
        }
        deserializer.deserialize_map(Keys)
    }
}

fn key_order(line: &[u8]) -> Vec<String> {
    serde_json::from_slice::<KeyOrder>(line).expect("an object").0
}

/// The recorded files of one set: `codex-stream` or `opencode-acp`.
fn files(set: &str, kind: &str) -> Vec<(String, Vec<Value>)> {
    let folder = format!("{FIXTURES}/{set}");
    let mut found: Vec<(String, Vec<Value>)> = std::fs::read_dir(&folder)
        .unwrap_or_else(|error| panic!("{folder}: {error}"))
        .map(|entry| entry.expect("an entry").path())
        .filter(|path| path.to_string_lossy().ends_with(&format!(".{kind}.jsonl")))
        .map(|path| {
            let text = std::fs::read_to_string(&path).expect("read");
            let lines = text.lines().map(|line| serde_json::from_str(line).expect("a JSON line")).collect();
            (path.file_name().expect("a name").to_string_lossy().into_owned(), lines)
        })
        .collect();
    found.sort_by(|one, other| one.0.cmp(&other.0));
    assert!(!found.is_empty(), "no {kind} file in {folder}");
    found
}

/// Rebuilds one recorded sent line with the four builders.
fn rebuild(dialect: Dialect, line: &str) -> Vec<u8> {
    let message: Value = serde_json::from_str(line).expect("a sent line is JSON");
    let params = message.get("params").cloned();
    match shape(&message) {
        Shape::Request { id, method } => request(dialect, id.as_u64().expect("a host request ID is a number"), method, params),
        Shape::Notification { method } => notification(dialect, method, params),
        Shape::Result { id } => result(dialect, id, message["result"].clone()),
        Shape::Error { id, code, message: text } => error(dialect, id, code, text),
        Shape::Other => panic!("a sent line of another form: {line}"),
    }
}

fn check_set(set: &str, dialect: Dialect) -> usize {
    let mut count = 0;
    for (name, lines) in files(set, "sent") {
        for entry in lines {
            let line = entry["line"].as_str().expect("line");
            let built = rebuild(dialect, line);
            let recorded: Value = serde_json::from_str(line).expect("JSON");
            let parsed: Value = serde_json::from_slice(&built).unwrap_or_else(|e| panic!("{name}: not JSON: {e}"));
            assert_eq!(parsed, recorded, "{name}: {line}");
            assert_eq!(
                key_order(&built),
                key_order(line.as_bytes()),
                "{name}: the order of the top-level keys of {line}"
            );
            assert!(!built.ends_with(b"\n"), "{name}: no line end");
            // No space between the tokens: the text is as long as the
            // compact form of the same value.
            assert_eq!(
                built.len(),
                serde_json::to_vec(&parsed).expect("JSON").len(),
                "{name}: a space in {line}"
            );
            count += 1;
        }
    }
    count
}

#[test]
fn e50_every_line_sent_to_codex_is_rebuilt() {
    let count = check_set("codex-stream", Dialect::Bare);
    assert!(count >= 60, "every sent line of the fifteen recordings: {count}");
}

#[test]
fn e50_every_line_sent_to_opencode_is_rebuilt() {
    let count = check_set("opencode-acp", Dialect::V2);
    assert!(count >= 40, "every sent line of the seven recordings: {count}");
}

#[test]
fn e50_every_frame_of_both_agents_has_a_shape() {
    for set in ["codex-stream", "opencode-acp"] {
        for (name, lines) in files(set, "frames") {
            for frame in lines {
                let message = &frame["json"];
                assert_ne!(shape(message), Shape::Other, "{name}: frame {}", frame["n"]);
            }
        }
    }
}

#[test]
fn e50_the_four_shapes_of_recorded_frames() {
    // Codex: an agent request (hub, frame 18), a notification, an answer.
    let elicitation = json!({"method":"mcpServer/elicitation/request","id":0,"params":{"serverName":"pitwall"}});
    assert_eq!(
        shape(&elicitation),
        Shape::Request {
            id: &json!(0),
            method: "mcpServer/elicitation/request"
        }
    );
    let status = json!({"method":"thread/status/changed","params":{},"emittedAtMs":1});
    assert_eq!(
        shape(&status),
        Shape::Notification {
            method: "thread/status/changed"
        }
    );
    let answer = json!({"id":3,"result":{"turn":{}}});
    assert_eq!(shape(&answer), Shape::Result { id: &json!(3) });
    // ACP: the same with "jsonrpc".
    let permission = json!({"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{}});
    assert_eq!(
        shape(&permission),
        Shape::Request {
            id: &json!(0),
            method: "session/request_permission"
        }
    );
    let prompt_answer = json!({"jsonrpc":"2.0","id":4,"result":{"stopReason":"end_turn"}});
    assert_eq!(shape(&prompt_answer), Shape::Result { id: &json!(4) });
    // A result of null is a result.
    assert_eq!(shape(&json!({"id":"x","result":null})), Shape::Result { id: &json!("x") });
}

#[test]
fn e50_an_error_answer_and_its_defaults() {
    let failed = json!({"id":7,"error":{"code":-32601,"message":"not supported by this host"}});
    assert_eq!(
        shape(&failed),
        Shape::Error {
            id: &json!(7),
            code: -32601,
            message: "not supported by this host"
        }
    );
    let bare = json!({"jsonrpc":"2.0","id":"a","error":{}});
    assert_eq!(
        shape(&bare),
        Shape::Error {
            id: &json!("a"),
            code: 0,
            message: ""
        }
    );
    let odd = json!({"id":1,"error":{"code":1.5,"message":7}});
    assert_eq!(
        shape(&odd),
        Shape::Error {
            id: &json!(1),
            code: 0,
            message: ""
        }
    );
}

#[test]
fn e50_other_forms() {
    for message in [
        json!([1, 2]),
        json!("text"),
        json!(5),
        json!(null),
        json!({}),
        json!({"id":1}),
        json!({"method":5}),
        json!({"id":null,"method":"x"}),
        json!({"id":{"a":1},"result":{}}),
        json!({"id":[1],"result":{}}),
        json!({"id":true,"result":{}}),
        json!({"id":1,"error":"broken"}),
        json!({"result":{}}),
    ] {
        assert_eq!(shape(&message), Shape::Other, "{message}");
    }
}

#[test]
fn e50_the_builders_write_the_keys_in_the_order_of_the_recordings() {
    assert_eq!(
        request(Dialect::Bare, 1, "initialize", Some(json!({"a":1}))),
        br#"{"id":1,"method":"initialize","params":{"a":1}}"#
    );
    assert_eq!(
        request(Dialect::Bare, 2, "account/rateLimits/read", None),
        br#"{"id":2,"method":"account/rateLimits/read"}"#
    );
    assert_eq!(
        request(Dialect::V2, 3, "session/new", Some(json!({"cwd":"/w"}))),
        br#"{"jsonrpc":"2.0","id":3,"method":"session/new","params":{"cwd":"/w"}}"#
    );
    assert_eq!(notification(Dialect::Bare, "initialized", None), br#"{"method":"initialized"}"#);
    assert_eq!(
        notification(Dialect::V2, "session/cancel", Some(json!({"sessionId":"s"}))),
        br#"{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"s"}}"#
    );
    assert_eq!(
        result(Dialect::Bare, &json!(0), json!({"decision":"accept"})),
        br#"{"id":0,"result":{"decision":"accept"}}"#
    );
    assert_eq!(
        result(Dialect::V2, &json!("r-1"), json!({})),
        br#"{"jsonrpc":"2.0","id":"r-1","result":{}}"#
    );
    assert_eq!(
        error(Dialect::Bare, &json!(3), -32601, "not supported by this host"),
        br#"{"id":3,"error":{"code":-32601,"message":"not supported by this host"}}"#
    );
    assert_eq!(
        error(Dialect::V2, &json!("q"), -32601, "a \"quoted\" text"),
        br#"{"jsonrpc":"2.0","id":"q","error":{"code":-32601,"message":"a \"quoted\" text"}}"#
    );
}

#[test]
fn e50_an_id_is_sent_back_as_the_value_that_came() {
    let line = result(Dialect::Bare, &json!("7"), json!({}));
    assert_eq!(serde_json::from_slice::<Value>(&line).expect("JSON")["id"], json!("7"));
    let line = result(Dialect::Bare, &json!(7), json!({}));
    assert_eq!(serde_json::from_slice::<Value>(&line).expect("JSON")["id"], json!(7));
}

#[test]
fn e50_the_text_of_an_id() {
    assert_eq!(id_text(&json!(0)), "0");
    assert_eq!(id_text(&json!(12)), "12");
    assert_eq!(id_text(&json!("abc")), "\"abc\"");
    assert_eq!(id_text(&json!("0")), "\"0\"");
    assert_ne!(id_text(&json!(0)), id_text(&json!("0")));
}
