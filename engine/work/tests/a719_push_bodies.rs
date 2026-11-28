//! Card A719: the bodies of a push, as the host builds them (CONTRACTS-7.md
//! 7.3), are the bytes of the shared file `tests/fixtures/push/bodies.json`,
//! which the Swift tests of the phone read too. `approval.apns` is the body of
//! an approval with the one key that `xcrun simctl push` needs.

use std::path::PathBuf;

use bastion_core::limits::{APNS_PAYLOAD_MAX_BYTES, PUSH_BODY_MAX, PUSH_TITLE_MAX};
use bastion_work::push::{Notification, NotifyKind};
use bastion_work::push_rows::payload;
use serde_json::Value;

fn fixture(name: &str) -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../tests/fixtures/push")
        .join(name);
    let text = std::fs::read_to_string(&path).expect("the shared push file reads");
    serde_json::from_str(&text).expect("the shared push file is JSON")
}

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().expect("a string in the shared push file")
}

fn notification(value: &Value) -> Notification {
    Notification {
        chat_id: text(value, "chat_id").to_string(),
        workspace_name: text(value, "workspace_name").to_string(),
        kind: NotifyKind::from_name(text(value, "kind")).expect("a kind of 7.3"),
        tool_name: text(value, "tool_name").to_string(),
        deny_request_id: text(value, "deny_request_id").to_string(),
    }
}

/// The engine's `payload` writes exactly the body of each case of the shared
/// file, and what the phone reads of it is what the file says.
#[test]
fn a719_engine_builds_the_shared_bodies() {
    let file = fixture("bodies.json");
    let host = text(&file, "host_id");
    let cases = file["cases"].as_array().expect("cases");
    assert!(cases.len() >= 7, "every kind of push is in the file");
    for case in cases {
        let name = text(case, "name");
        let built = payload(host, &notification(&case["notification"]));
        assert_eq!(built, text(case, "body"), "the body of {name}");
        assert!(built.len() <= APNS_PAYLOAD_MAX_BYTES, "{name} is within the limit of Apple");
        let parsed: Value = serde_json::from_str(&built).expect("a body is JSON");
        let reads = &case["reads"];
        let pw = &parsed["pw"];
        assert_eq!(pw["v"], 1, "{name}");
        for key in ["h", "c", "k"] {
            assert_eq!(pw[key], reads[key], "{name}: pw.{key}");
        }
        assert_eq!(pw.get("r").cloned().unwrap_or(Value::Null), reads["r"], "{name}: pw.r");
        assert_eq!(parsed["aps"]["thread-id"], reads["c"], "{name}: the thread is the chat");
        assert!(
            parsed["aps"]["alert"]["title"]
                .as_str()
                .is_some_and(|t| t.chars().count() <= PUSH_TITLE_MAX),
            "{name}: title"
        );
        assert!(
            parsed["aps"]["alert"]["body"]
                .as_str()
                .is_some_and(|t| t.chars().count() <= PUSH_BODY_MAX),
            "{name}: body"
        );
        let denies = reads["r"].is_string();
        assert_eq!(
            parsed["aps"].get("category").is_some(),
            denies,
            "{name}: a category only with a request"
        );
    }
}

/// `approval.apns` is the body of the first case, with the bundle of the app
/// and nothing else added.
#[test]
fn a719_approval_apns_is_the_approval_body() {
    let file = fixture("bodies.json");
    let approval = &file["cases"][0];
    assert_eq!(text(approval, "name"), "needsYouWithDeny");
    let mut apns = fixture("approval.apns");
    let bucket = apns.as_object_mut().expect("an object").remove("Simulator Target Bucket");
    assert_eq!(bucket, Some(Value::from("com.marclamy.bastion")), "the bundle of the app");
    let built: Value = serde_json::from_str(&payload(text(&file, "host_id"), &notification(&approval["notification"]))).expect("JSON");
    assert_eq!(apns, built, "the rest is what the host builds");
}
