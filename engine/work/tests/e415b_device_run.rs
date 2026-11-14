//! Card E415b: the hub tool `device_run` on the host (CONTRACTS-4.md 14.3,
//! 14.7, 5.3 "Every call that waits ends"). The agent of a chat sends its
//! `hub_call` messages through `Upper::execute_from` with the `Caller` of a
//! `pitwall mcp` connection; a fake device (a `Caller` with its own device
//! ID) holds its stream with `Upper::watch_device` and answers with
//! `answer_device_run`.

mod common;
mod support;

use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use pitwall_core::limits::{
    DEVICE_COMMAND_MAX_BYTES, DEVICE_CWD_MAX_BYTES, DEVICE_OUTPUT_MAX_BYTES, DEVICE_PENDING_MAX, DEVICE_RUN_DEFAULT_TIMEOUT,
    DEVICE_RUN_MAX_TIMEOUT,
};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::device_event::Event as DeviceEvent;
use pitwall_protocol::pb::{DeviceDecision, ErrorCode};
use pitwall_term::registry::{Caller, DeviceSubscription, Upper};
use pitwall_work::engine::Waits;
use serde_json::{Value, json};
use support::{P4World, PATIENCE, device, log_capture, log_text, mcp, result_text, short_waits, tools_call};

/// A held chat, and the device `studio` with its stream.
struct Rig {
    w: P4World,
    chat_id: String,
    mac: Caller,
    stream: DeviceSubscription,
}

impl Rig {
    async fn new() -> Rig {
        Rig::with_waits(short_waits()).await
    }

    async fn with_waits(waits: Waits) -> Rig {
        let w = P4World::with_waits(waits).await;
        let (_, chat_id) = w.held_chat("plain").await;
        let mac = device(&new_id());
        register(&w, &mac, "studio").await;
        let stream = watch(&w, &mac).await;
        Rig { w, chat_id, mac, stream }
    }
}

/// The next request that reaches the device.
async fn request(stream: &mut DeviceSubscription) -> pb::DeviceRunRequest {
    match next_event(stream).await {
        DeviceEvent::Request(request) => request,
        other => panic!("not a request: {other:?}"),
    }
}

async fn next_event(stream: &mut DeviceSubscription) -> DeviceEvent {
    match tokio::time::timeout(PATIENCE, stream.events.recv()).await {
        Ok(Some(event)) => event,
        other => panic!("no event on the device: {other:?}"),
    }
}

/// Nothing reaches the device for a while.
async fn quiet(stream: &mut DeviceSubscription) {
    if let Ok(event) = tokio::time::timeout(Duration::from_millis(300), stream.events.recv()).await {
        panic!("the device got {event:?}");
    }
}

async fn register(w: &P4World, caller: &Caller, name: &str) {
    let body = Body::RegisterDevice(pb::RegisterDevice { name: name.to_string() });
    match w.exec(caller, body).await {
        Ok(Outcome::Device(_)) => {}
        other => panic!("register_device: {other:?}"),
    }
}

async fn watch(w: &P4World, caller: &Caller) -> DeviceSubscription {
    match Upper::watch_device(&w.engine, caller).await {
        Ok(subscription) => subscription,
        Err(error) => panic!("watch_device: {error}"),
    }
}

/// One call of `device_run` by the agent; the future owns its message.
async fn run(w: &P4World, caller: &Caller, chat_id: &str, arguments: Value) -> Option<Value> {
    let message = tools_call(json!(new_id()), "device_run", arguments);
    tokio::time::timeout(PATIENCE, w.hub(caller, chat_id, &message))
        .await
        .expect("the call ended in time")
}

/// The text and `isError` of a reply that must come.
fn reply_text(reply: Option<Value>) -> (String, bool) {
    result_text(&reply.expect("a reply"))
}

fn answer_body(request_id: &str, decision: DeviceDecision, result: Option<pb::DeviceRunResult>) -> Body {
    Body::AnswerDeviceRun(pb::AnswerDeviceRun {
        request_id: request_id.to_string(),
        decision: decision as i32,
        result,
    })
}

async fn answer(w: &P4World, caller: &Caller, request_id: &str, decision: DeviceDecision, result: Option<pb::DeviceRunResult>) {
    match w.exec(caller, answer_body(request_id, decision, result)).await {
        Ok(Outcome::Done(_)) => {}
        other => panic!("answer_device_run: {other:?}"),
    }
}

fn exited(code: i32, output: &str) -> pb::DeviceRunResult {
    pb::DeviceRunResult {
        exit_code: Some(code),
        output: output.to_string(),
        duration_ms: 5,
        ..Default::default()
    }
}

fn now_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).expect("clock").as_millis() as u64
}

/// The agent asks, the device answers `decision` with `result`: the text and
/// `isError` that the agent gets.
async fn outcome(r: &mut Rig, decision: DeviceDecision, result: Option<pb::DeviceRunResult>) -> (String, bool) {
    let Rig { w, chat_id, mac, stream } = r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let caller = mcp();
    let (reply, ()) = tokio::join!(run(w, &caller, chat_id, json!({ "device": "studio", "command": "date" })), async {
        let request = request(stream).await;
        answer(w, mac, &request.request_id, decision, result).await;
    });
    reply_text(reply)
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_not_connected_fails_at_once() {
    let w = P4World::new().await;
    let (_, chat_id) = w.held_chat("plain").await;
    register(&w, &device(&new_id()), "studio").await;
    let started = Instant::now();
    let (text, is_error) = reply_text(run(&w, &mcp(), &chat_id, json!({ "device": "studio", "command": "date" })).await);
    assert!(started.elapsed() < Duration::from_secs(5), "it waited");
    assert!(is_error);
    assert_eq!(text, "studio is not connected now. It must be awake, with Pitwall open.");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_unknown_device_lists_names() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    register(w, &device(&new_id()), "laptop").await;
    let caller = mcp();
    let (text, is_error) = reply_text(run(w, &caller, chat_id, json!({ "device": "nope", "command": "date" })).await);
    assert!(is_error);
    let names = text
        .strip_prefix("No device named nope. Devices: ")
        .and_then(|rest| rest.strip_suffix('.'))
        .unwrap_or_else(|| panic!("{text:?}"));
    let mut names: Vec<&str> = names.split(", ").collect();
    names.sort();
    assert_eq!(names, ["laptop", "studio"]);
    // The name is found with no case.
    let (reply, ()) = tokio::join!(run(w, &caller, chat_id, json!({ "device": "STUDIO", "command": "date" })), async {
        let request = request(stream).await;
        answer(w, mac, &request.request_id, DeviceDecision::RunOnce, Some(exited(0, "ok\n"))).await;
    });
    assert!(!reply_text(reply).1);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_host_checks_only_size_nul_and_timeout() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let caller = mcp();
    let max = DEVICE_RUN_MAX_TIMEOUT.as_secs();
    for arguments in [
        json!({ "device": "studio", "command": "" }),
        json!({ "device": "studio", "command": "x".repeat(DEVICE_COMMAND_MAX_BYTES + 1) }),
        json!({ "device": "studio", "command": "a\u{0}b" }),
        json!({ "device": "studio", "command": "date", "cwd": "/".repeat(DEVICE_CWD_MAX_BYTES + 1) }),
        json!({ "device": "studio", "command": "date", "cwd": "/tmp\u{0}" }),
        json!({ "device": "studio", "command": "date", "timeout": 0 }),
        json!({ "device": "studio", "command": "date", "timeout": max + 1 }),
    ] {
        let (text, is_error) = reply_text(run(w, &caller, chat_id, arguments.clone()).await);
        assert!(is_error && !text.is_empty(), "{arguments}: {text:?}");
    }
    quiet(stream).await;
    // At the limits, and what only the device can judge, goes as it is: no trim.
    let command = format!(" {} ", "x".repeat(DEVICE_COMMAND_MAX_BYTES - 2));
    let cwd = format!("rel/{}", "d".repeat(DEVICE_CWD_MAX_BYTES - 4));
    let arguments = json!({ "device": "studio", "command": command, "cwd": cwd, "timeout": max });
    let (_, asked) = tokio::join!(run(w, &caller, chat_id, arguments), async {
        let asked = request(stream).await;
        answer(w, mac, &asked.request_id, DeviceDecision::Deny, None).await;
        asked
    });
    assert_eq!(asked.command, command);
    assert_eq!(asked.cwd, cwd);
    assert_eq!(u64::from(asked.timeout_s), max);
    // No timeout: the default.
    let arguments = json!({ "device": "studio", "command": "date" });
    let (_, asked) = tokio::join!(run(w, &caller, chat_id, arguments), async {
        let asked = request(stream).await;
        answer(w, mac, &asked.request_id, DeviceDecision::Deny, None).await;
        asked
    });
    assert_eq!(u64::from(asked.timeout_s), DEVICE_RUN_DEFAULT_TIMEOUT.as_secs());
    assert_eq!(asked.cwd, "");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_request_reaches_the_device() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let chat = w.read_chat(chat_id).await;
    let waits = w.waits.clone();
    let caller = mcp();
    let before = now_ms();
    let arguments = json!({ "device": "studio", "command": "ls -la", "cwd": "~/Code", "timeout": 7 });
    let (reply, request) = tokio::join!(run(w, &caller, chat_id, arguments), async {
        let request = request(stream).await;
        answer(w, mac, &request.request_id, DeviceDecision::RunOnce, Some(exited(0, "total 0\n"))).await;
        request
    });
    let after = now_ms();
    assert!(!reply_text(reply).1);
    assert!(pitwall_protocol::ids::is_valid_id(&request.request_id), "{}", request.request_id);
    assert_eq!(
        (request.command.as_str(), request.cwd.as_str(), request.timeout_s),
        ("ls -la", "~/Code", 7)
    );
    assert_eq!(request.chat_title, chat.title);
    assert_eq!(request.workspace_name, "plain");
    assert!(!request.agent_name.is_empty());
    let wait = (waits.device_approval + Duration::from_secs(7) + waits.device_reply_margin).as_millis() as u64;
    assert!(
        request.expires_ms >= before + wait && request.expires_ms <= after + wait,
        "expires_ms {} is not now + {wait} ms",
        request.expires_ms
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_reset_holds_waiting_requests() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let caller = mcp();
    let (reply, ()) = tokio::join!(run(w, &caller, chat_id, json!({ "device": "studio", "command": "date" })), async {
        let request = request(stream).await;
        // The connection of the device drops, and it comes back in time.
        let back = Caller {
            connection: support::connection(),
            ..mac.clone()
        };
        *stream = watch(w, &back).await;
        let pending: Vec<&str> = stream.reset.pending.iter().map(|p| p.request_id.as_str()).collect();
        assert_eq!(pending, [request.request_id.as_str()]);
        assert_eq!(stream.reset.pending[0], request);
        answer(w, &back, &request.request_id, DeviceDecision::RunOnce, Some(exited(0, "back\n"))).await;
    });
    let (text, is_error) = reply_text(reply);
    assert!(!is_error);
    assert!(text.contains("back"), "{text:?}");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_answer_gives_result_text() {
    let mut r = Rig::new().await;
    let (text, is_error) = outcome(&mut r, DeviceDecision::RunOnce, Some(exited(0, "studio\n"))).await;
    assert!(!is_error);
    assert_eq!(text.lines().collect::<Vec<_>>(), ["exit code 0", "studio"]);
    let (text, is_error) = outcome(&mut r, DeviceDecision::Always, Some(exited(3, "no\n"))).await;
    assert!(!is_error, "a failed command is a result, not an error");
    assert!(text.starts_with("exit code 3\n"), "{text:?}");
    let killed = pb::DeviceRunResult {
        signal: "SIGKILL".to_string(),
        ..Default::default()
    };
    let (text, _) = outcome(&mut r, DeviceDecision::AllowedByList, Some(killed)).await;
    assert!(text.starts_with("stopped by SIGKILL"), "{text:?}");
    let late = pb::DeviceRunResult {
        signal: "SIGTERM".to_string(),
        timed_out: true,
        ..Default::default()
    };
    let (text, _) = outcome(&mut r, DeviceDecision::RunOnce, Some(late)).await;
    assert!(
        text.starts_with(&format!(
            "stopped after the time limit of {} seconds",
            DEVICE_RUN_DEFAULT_TIMEOUT.as_secs()
        )),
        "{text:?}"
    );
    let cut = pb::DeviceRunResult {
        output_cut: true,
        ..exited(0, "partial")
    };
    let (text, _) = outcome(&mut r, DeviceDecision::RunOnce, Some(cut)).await;
    assert!(text.contains("partial"), "{text:?}");
    assert!(
        text.trim_end()
            .ends_with(&format!("[output cut at {DEVICE_OUTPUT_MAX_BYTES} bytes]")),
        "{text:?}"
    );
    r.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_deny_no_answer_and_failed_texts() {
    let mut r = Rig::new().await;
    let (text, is_error) = outcome(&mut r, DeviceDecision::Deny, None).await;
    assert_eq!((text.as_str(), is_error), ("The owner denied this command on studio.", true));
    let (text, is_error) = outcome(&mut r, DeviceDecision::NoAnswer, None).await;
    assert!(is_error);
    let minutes = text
        .strip_prefix("Nobody answered on studio in ")
        .and_then(|rest| rest.strip_suffix(" minutes. The command did not run."))
        .unwrap_or_else(|| panic!("{text:?}"));
    assert!(minutes.parse::<u64>().is_ok(), "{text:?}");
    let failed = pb::DeviceRunResult {
        error: "The folder does not exist.".to_string(),
        ..Default::default()
    };
    let (text, is_error) = outcome(&mut r, DeviceDecision::Failed, Some(failed)).await;
    assert_eq!(
        (text.as_str(), is_error),
        ("studio could not run the command: The folder does not exist.", true)
    );
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    // Answers that do not hold together: INVALID_ARGUMENT, and the request still waits.
    let caller = mcp();
    let (reply, ()) = tokio::join!(run(w, &caller, chat_id, json!({ "device": "studio", "command": "date" })), async {
        let id = request(stream).await.request_id;
        let big = exited(0, &"x".repeat(DEVICE_OUTPUT_MAX_BYTES + 1));
        for (decision, result) in [
            (DeviceDecision::Unspecified, Some(exited(0, ""))),
            (DeviceDecision::Failed, Some(pb::DeviceRunResult::default())),
            (DeviceDecision::Failed, None),
            (DeviceDecision::RunOnce, None),
            (DeviceDecision::Always, None),
            (DeviceDecision::AllowedByList, None),
            (DeviceDecision::RunOnce, Some(big)),
        ] {
            let error = w.refused(mac, answer_body(&id, decision, result)).await;
            assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{decision:?}");
        }
        answer(w, mac, &id, DeviceDecision::RunOnce, Some(exited(0, "fine\n"))).await;
    });
    assert!(reply_text(reply).0.contains("fine"));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_answer_of_another_device_changes_nothing() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let other = device(&new_id());
    register(w, &other, "laptop").await;
    let caller = mcp();
    let (reply, ()) = tokio::join!(run(w, &caller, chat_id, json!({ "device": "studio", "command": "date" })), async {
        let id = request(stream).await.request_id;
        // Another device names the request: `done`, and nothing changes.
        answer(w, &other, &id, DeviceDecision::RunOnce, Some(exited(0, "forged\n"))).await;
        // The device `cli`, even over the tailnet, is refused (CONTRACTS-4.md section 2).
        let cli = Caller {
            local: false,
            ..support::cli()
        };
        match w
            .exec(&cli, answer_body(&id, DeviceDecision::RunOnce, Some(exited(0, "forged\n"))))
            .await
        {
            Err(error) => assert_eq!(error.code, ErrorCode::FailedPrecondition as i32),
            other => panic!("answer_device_run of the device cli: {other:?}"),
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
        // The request still waits for its own device.
        answer(w, mac, &id, DeviceDecision::RunOnce, Some(exited(0, "real\n"))).await;
        // The first answer counts.
        answer(w, mac, &id, DeviceDecision::Deny, None).await;
    });
    let (text, is_error) = reply_text(reply);
    assert!(!is_error);
    assert!(text.contains("real") && !text.contains("forged"), "{text:?}");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_expiry_cancels() {
    let waits = Waits {
        device_approval: Duration::from_millis(300),
        device_reply_margin: Duration::from_millis(200),
        ..short_waits()
    };
    let mut r = Rig::with_waits(waits).await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let caller = mcp();
    let started = Instant::now();
    let (reply, (id, cancelled)) = tokio::join!(
        run(w, &caller, chat_id, json!({ "device": "studio", "command": "date", "timeout": 1 })),
        async {
            let id = request(stream).await.request_id;
            (id, next_event(stream).await)
        }
    );
    // 300 ms + 1 s + 200 ms.
    assert!(started.elapsed() >= Duration::from_millis(1_500), "{:?}", started.elapsed());
    assert_eq!(reply_text(reply), ("studio did not answer.".to_string(), true));
    assert_eq!(cancelled, DeviceEvent::Cancelled(id.clone()));
    // A late answer changes nothing.
    answer(w, mac, &id, DeviceDecision::RunOnce, Some(exited(0, "late\n"))).await;
    let fresh = watch(
        w,
        &Caller {
            connection: support::connection(),
            ..mac.clone()
        },
    )
    .await;
    assert!(fresh.reset.pending.is_empty());
    w.stop().await;
}

/// A request waits; `end` ends the call in one of the ways of 5.3: the agent
/// gets no reply, and the device gets `cancelled`.
async fn ended_by(r: &mut Rig, caller: &Caller, end: impl AsyncFnOnce(&P4World, &Caller)) {
    let Rig { w, chat_id, mac, stream } = r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let (reply, ()) = tokio::join!(run(w, caller, chat_id, json!({ "device": "studio", "command": "date" })), async {
        let id = request(stream).await.request_id;
        end(w, caller).await;
        assert_eq!(next_event(stream).await, DeviceEvent::Cancelled(id.clone()));
        // A "Run once" after it changes nothing.
        answer(w, mac, &id, DeviceDecision::RunOnce, Some(exited(0, "late\n"))).await;
    });
    assert_eq!(reply, None, "no reply after the end of the call");
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_turn_end_cancels_the_request() {
    let mut r = Rig::new().await;
    ended_by(&mut r, &mcp(), async |w, _| w.release()).await;
    r.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_connection_end_cancels_the_request() {
    let mut r = Rig::new().await;
    ended_by(&mut r, &mcp(), async |w, caller| Upper::connection_closed(&w.engine, caller)).await;
    r.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_unregister_ends_waiting_requests() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let caller = mcp();
    let (reply, ()) = tokio::join!(run(w, &caller, chat_id, json!({ "device": "studio", "command": "date" })), async {
        request(stream).await;
        match w.exec(mac, Body::UnregisterDevice(pb::UnregisterDevice {})).await {
            Ok(Outcome::Done(_)) => {}
            other => panic!("unregister_device: {other:?}"),
        }
    });
    assert_eq!(reply_text(reply), ("studio turned the device tool off.".to_string(), true));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_pending_max() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let callers: Vec<Caller> = (0..=DEVICE_PENDING_MAX).map(|_| mcp()).collect();
    let waiting: Vec<_> = callers[..DEVICE_PENDING_MAX]
        .iter()
        .map(|caller| spawn_run(w, caller, chat_id))
        .collect();
    let mut ids = Vec::new();
    for _ in 0..DEVICE_PENDING_MAX {
        ids.push(request(stream).await.request_id);
    }
    let extra = run(
        w,
        &callers[DEVICE_PENDING_MAX],
        chat_id,
        json!({ "device": "studio", "command": "date" }),
    )
    .await;
    assert_eq!(reply_text(extra), ("studio has too many commands that wait.".to_string(), true));
    quiet(stream).await;
    for id in ids {
        answer(w, mac, &id, DeviceDecision::Deny, None).await;
    }
    let mut replies = Vec::new();
    for call in waiting {
        replies.push(tokio::time::timeout(PATIENCE, call).await.expect("in time").expect("the task"));
    }
    assert!(replies.into_iter().all(|reply| reply_text(reply).1));
    w.stop().await;
}

/// A call of `device_run` in a task of its own, so several wait at once.
fn spawn_run(w: &P4World, caller: &Caller, chat_id: &str) -> tokio::task::JoinHandle<Option<Value>> {
    let (engine, caller) = (w.engine.clone(), caller.clone());
    let call = P4World::hub_call(
        chat_id,
        &tools_call(json!(new_id()), "device_run", json!({ "device": "studio", "command": "date" })),
    );
    tokio::spawn(async move {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(call),
        };
        match Upper::execute_from(&engine, command, &caller).await.result {
            Some(Outcome::HubReply(reply)) if reply.reply.is_empty() => None,
            Some(Outcome::HubReply(reply)) => Some(serde_json::from_str(&reply.reply).expect("JSON")),
            other => panic!("hub_call: {other:?}"),
        }
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e415b_log_has_no_command() {
    log_capture();
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    let marker = format!("echo marker-{}", new_id());
    let caller = mcp();
    let (reply, ()) = tokio::join!(run(w, &caller, chat_id, json!({ "device": "studio", "command": marker })), async {
        let request = request(stream).await;
        assert_eq!(request.command, marker);
        answer(
            w,
            mac,
            &request.request_id,
            DeviceDecision::RunOnce,
            Some(exited(0, "output-of-it\n")),
        )
        .await;
    });
    assert!(!reply_text(reply).1);
    let log = log_text();
    assert!(!log.is_empty(), "the log was captured");
    assert!(!log.contains(&marker), "the command is in the log");
    assert!(!log.contains("output-of-it"), "the output is in the log");
    w.stop().await;
}

/// Code check 2, finding 13: a request that does not fit the queue of a
/// slow subscription ends that subscription, so the device subscribes again
/// and finds it in its reset. The old code dropped the request and kept the
/// stream, so the device never saw it.
#[tokio::test(flavor = "multi_thread")]
async fn e415b_a_full_queue_ends_the_subscription() {
    let mut r = Rig::new().await;
    let Rig { w, chat_id, mac, stream } = &mut r;
    let (w, chat_id, mac) = (&*w, chat_id.as_str(), &*mac);
    // A second subscription that reads at once; `stream` reads nothing.
    let mut reader = watch(
        w,
        &Caller {
            connection: support::connection(),
            ..mac.clone()
        },
    )
    .await;
    let mut queued = 0;
    while queued < DEVICE_PENDING_MAX * 2 {
        let callers: Vec<Caller> = (0..DEVICE_PENDING_MAX).map(|_| mcp()).collect();
        let calls: Vec<_> = callers.iter().map(|caller| spawn_run(w, caller, chat_id)).collect();
        for _ in 0..DEVICE_PENDING_MAX {
            let id = request(&mut reader).await.request_id;
            answer(w, mac, &id, DeviceDecision::Deny, None).await;
        }
        for call in calls {
            tokio::time::timeout(PATIENCE, call).await.expect("in time").expect("the task");
        }
        queued += DEVICE_PENDING_MAX;
    }
    let caller = mcp();
    let last = spawn_run(w, &caller, chat_id);
    let id = request(&mut reader).await.request_id;
    for _ in 0..queued {
        assert!(matches!(next_event(stream).await, DeviceEvent::Request(_)));
    }
    match tokio::time::timeout(PATIENCE, stream.events.recv()).await {
        Ok(None) => {}
        other => panic!("the full subscription goes on: {other:?}"),
    }
    let fresh = watch(
        w,
        &Caller {
            connection: support::connection(),
            ..mac.clone()
        },
    )
    .await;
    assert_eq!(
        fresh.reset.pending.iter().map(|r| r.request_id.as_str()).collect::<Vec<_>>(),
        [id.as_str()]
    );
    answer(w, mac, &id, DeviceDecision::Deny, None).await;
    let reply = tokio::time::timeout(PATIENCE, last).await.expect("in time").expect("the task");
    assert!(reply_text(reply).1);
    w.stop().await;
}
