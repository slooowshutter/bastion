//! Part 26 (CONTRACTS-26.md): End-to-end tests for Phone Bridge on the host:
//! `register_phone`, `watch_phone`, `answer_phone_query`, `unregister_phone`,
//! and the MCP hub tool `phone` (including JSON + JPEG image responses).

mod common;
mod support;

use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use bastion_protocol::ids::{StreamName, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::phone_event::Event as PhoneEvent;
use bastion_term::registry::{Caller, PhoneSubscription, Upper};
use serde_json::{Value, json};
use support::{P4World, PATIENCE, device, mcp, result_text, short_waits, tools_call};

async fn register_phone(w: &P4World, phone: &Caller, name: &str, capabilities: &[&str]) -> pb::PhoneBridge {
    let body = Body::RegisterPhone(pb::RegisterPhone {
        name: name.to_string(),
        capabilities: capabilities.iter().map(|s| (*s).to_string()).collect(),
    });
    match w.exec(phone, body).await {
        Ok(Outcome::PhoneBridge(pb)) => pb,
        other => panic!("register_phone: {other:?}"),
    }
}

async fn watch_phone(w: &P4World, phone: &Caller) -> PhoneSubscription {
    match Upper::watch_phone(&w.engine, phone).await {
        Ok(stream) => stream,
        Err(error) => panic!("watch_phone: {error}"),
    }
}

async fn next_phone_request(stream: &mut PhoneSubscription) -> pb::PhoneQueryRequest {
    match tokio::time::timeout(PATIENCE, stream.events.recv()).await {
        Ok(Some(PhoneEvent::Request(req))) => req,
        other => panic!("expected phone request, got {other:?}"),
    }
}

async fn answer_phone(w: &P4World, phone: &Caller, request_id: &str, result: pb::PhoneQueryResult) {
    let body = Body::AnswerPhoneQuery(pb::AnswerPhoneQuery {
        request_id: request_id.to_string(),
        result: Some(result),
    });
    match w.exec(phone, body).await {
        Ok(Outcome::Done(_)) => {}
        other => panic!("answer_phone_query: {other:?}"),
    }
}

async fn hub_list(w: &P4World, chat_id: &str) -> Value {
    let msg = json!({
        "jsonrpc": "2.0",
        "id": 1,
        "method": "tools/list",
        "params": {}
    });
    w.hub(&mcp(), chat_id, &msg).await.expect("JSON-RPC reply")
}

#[test]
fn e2601_phone_stream_name_roundtrip() {
    assert_eq!(StreamName::parse("phone"), Some(StreamName::Phone));
    assert_eq!(StreamName::Phone.to_string(), "phone");
    assert_eq!(StreamName::parse("Phone"), None);
    assert_eq!(StreamName::parse("phone:123"), None);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn e2601_register_watch_and_query_reminders() {
    let w = P4World::with_waits(short_waits()).await;
    let (_, chat_id) = w.held_chat("plain").await;

    // Before registration, `phone` is not listed in MCP tools.
    let before = hub_list(&w, &chat_id).await;
    let names_before: Vec<&str> = before["result"]["tools"]
        .as_array()
        .expect("tools array")
        .iter()
        .filter_map(|t| t["name"].as_str())
        .collect();
    assert!(!names_before.contains(&"phone"));

    // Local callers cannot register as a phone.
    let local_err = w
        .exec(
            &Caller {
                peer_pid: None,
                device_id: String::new(),
                local: true,
                connection: 1,
            },
            Body::RegisterPhone(pb::RegisterPhone {
                name: "iPhone".into(),
                capabilities: vec!["reminders".into()],
            }),
        )
        .await
        .expect_err("local caller must be refused");
    assert_eq!(local_err.code, ErrorCode::FailedPrecondition as i32);

    // Register a paired phone and subscribe to its stream.
    let phone = device(&new_id());
    let reg = register_phone(&w, &phone, "Marc iPhone", &["reminders", "photos"]).await;
    assert_eq!(reg.name, "Marc iPhone");
    assert_eq!(reg.capabilities, vec!["reminders", "photos"]);
    assert!(!reg.connected);

    let mut stream = watch_phone(&w, &phone).await;

    // Now `phone` appears in MCP tools/list.
    let after = hub_list(&w, &chat_id).await;
    let phone_tool = after["result"]["tools"]
        .as_array()
        .expect("tools array")
        .iter()
        .find(|t| t["name"] == "phone")
        .expect("phone tool should be offered");
    let desc = phone_tool["description"].as_str().expect("description");
    assert!(desc.contains("Marc iPhone"));
    assert!(desc.contains("connected"));
    assert!(desc.contains("reminders"));

    // Query `capabilities` directly without hitting the phone stream.
    let caps_msg = tools_call(json!(2), "phone", json!({ "source": "capabilities", "action": "list" }));
    let caps_reply = w.hub(&mcp(), &chat_id, &caps_msg).await.expect("reply");
    let (caps_text, caps_err) = result_text(&caps_reply);
    assert!(!caps_err);
    let caps_json: Value = serde_json::from_str(&caps_text).expect("capabilities json");
    assert_eq!(caps_json["phones"][0]["name"], "Marc iPhone");
    assert_eq!(caps_json["phones"][0]["connected"], true);

    // Query `reminders.list` — routed live to the phone stream.
    let call_msg = tools_call(
        json!(3),
        "phone",
        json!({
            "source": "reminders",
            "action": "list",
            "params": { "completed": false }
        }),
    );
    let caller = mcp();
    let call_fut = w.hub(&caller, &chat_id, &call_msg);
    let phone_fut = async {
        let req = next_phone_request(&mut stream).await;
        assert_eq!(req.source, "reminders");
        assert_eq!(req.action, "list");
        let parsed_params: Value = serde_json::from_str(&req.params_json).expect("params");
        assert_eq!(parsed_params["completed"], false);
        answer_phone(
            &w,
            &phone,
            &req.request_id,
            pb::PhoneQueryResult {
                ok: true,
                data_json: json!({ "reminders": [{ "title": "Buy milk" }], "count": 1 }).to_string(),
                error: String::new(),
                image_jpeg: Vec::new(),
                duration_ms: 12,
            },
        )
        .await;
    };
    let (reply, ()) = tokio::join!(call_fut, phone_fut);
    let (text, is_error) = result_text(&reply.expect("reply"));
    assert!(!is_error);
    let data: Value = serde_json::from_str(&text).expect("result json");
    assert_eq!(data["reminders"][0]["title"], "Buy milk");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn e2601_photo_query_returns_text_and_image_blocks() {
    let w = P4World::with_waits(short_waits()).await;
    let (_, chat_id) = w.held_chat("plain").await;
    let phone = device(&new_id());
    register_phone(&w, &phone, "iPhone", &["photos"]).await;
    let mut stream = watch_phone(&w, &phone).await;

    let fake_jpeg = vec![0xFFu8, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46];
    let call_msg = tools_call(
        json!(10),
        "phone",
        json!({
            "source": "photos",
            "action": "get_photo",
            "params": { "id": "asset-42", "ocr": true }
        }),
    );
    let caller = mcp();
    let call_fut = w.hub(&caller, &chat_id, &call_msg);
    let jpeg_clone = fake_jpeg.clone();
    let phone_fut = async {
        let req = next_phone_request(&mut stream).await;
        assert_eq!(req.source, "photos");
        assert_eq!(req.action, "get_photo");
        answer_phone(
            &w,
            &phone,
            &req.request_id,
            pb::PhoneQueryResult {
                ok: true,
                data_json: json!({ "photo": { "id": "asset-42", "ocr_text": "FLIGHT AF123" } }).to_string(),
                error: String::new(),
                image_jpeg: jpeg_clone,
                duration_ms: 45,
            },
        )
        .await;
    };
    let (reply, ()) = tokio::join!(call_fut, phone_fut);
    let parsed = reply.expect("json-rpc reply");
    assert_eq!(parsed["result"]["isError"], false);
    let content = parsed["result"]["content"].as_array().expect("content blocks");
    assert_eq!(content.len(), 2);
    assert_eq!(content[0]["type"], "text");
    assert!(content[0]["text"].as_str().expect("text").contains("FLIGHT AF123"));
    assert_eq!(content[1]["type"], "image");
    assert_eq!(content[1]["mimeType"], "image/jpeg");
    assert_eq!(content[1]["data"], BASE64.encode(&fake_jpeg));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn e2601_disabled_source_offline_and_unregister_behavior() {
    let w = P4World::with_waits(short_waits()).await;
    let (_, chat_id) = w.held_chat("plain").await;
    let phone = device(&new_id());
    register_phone(&w, &phone, "iPhone", &["reminders"]).await;

    // Disconnected phone gives a helpful error telling the user to open Bastion.
    let offline_msg = tools_call(json!(1), "phone", json!({ "source": "reminders", "action": "list" }));
    let offline_reply = w.hub(&mcp(), &chat_id, &offline_msg).await.expect("reply");
    let (offline_text, offline_err) = result_text(&offline_reply);
    assert!(offline_err);
    assert!(offline_text.contains("not connected"));

    // Connect stream, then try a disabled capability (`health`).
    let mut stream = watch_phone(&w, &phone).await;
    let disabled_msg = tools_call(json!(2), "phone", json!({ "source": "health", "action": "summary" }));
    let disabled_reply = w.hub(&mcp(), &chat_id, &disabled_msg).await.expect("reply");
    let (disabled_text, disabled_err) = result_text(&disabled_reply);
    assert!(disabled_err);
    assert!(disabled_text.contains("health"));

    // Start a request and unregister while it waits → call fails cleanly.
    let call_msg = tools_call(json!(3), "phone", json!({ "source": "reminders", "action": "list" }));
    let caller = mcp();
    let call_fut = w.hub(&caller, &chat_id, &call_msg);
    let unreg_fut = async {
        let _req = next_phone_request(&mut stream).await;
        tokio::time::sleep(Duration::from_millis(10)).await;
        assert!(matches!(
            w.exec(&phone, Body::UnregisterPhone(pb::UnregisterPhone {})).await,
            Ok(Outcome::Done(_))
        ));
    };
    let (reply, ()) = tokio::join!(call_fut, unreg_fut);
    let (text, is_err) = result_text(&reply.expect("reply"));
    assert!(is_err);
    assert!(text.contains("turned Phone Bridge off"));
}
