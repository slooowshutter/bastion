//! Tests of card E1901 (to-do 24, CONTRACTS-3.md 5.11) in the decoders: a
//! Claude `system` `api_retry` frame and a Codex `error` notification with
//! `willRetry` true each give one stored `api_retry` event, the same when
//! the journal is read again.

mod replay;

use pitwall_agent::decode::{AgentKind, AnyDecoder};
use pitwall_agent::journal::Source;
use pitwall_core::limits::EVENT_TEXT_MAX_BYTES;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use replay::*;
use serde_json::{Value, json};

const AUTH_EXPIRED: &str = include_str!("../../../tests/fixtures/claude-stream/auth-expired.frames.jsonl");

fn retry_of(event: &pb::AgentEvent) -> &pb::ApiRetry {
    match &event.body {
        Some(Body::ApiRetry(retry)) => retry,
        other => panic!("not an api_retry: {other:?}"),
    }
}

fn claude_frame(attempt: Value, status: Value, delay: Value) -> Value {
    json!({"type": "system", "subtype": "api_retry", "attempt": attempt, "max_retries": 10,
           "retry_delay_ms": delay, "error_status": status, "error": "overloaded",
           "session_id": "s", "uuid": "u"})
}

#[test]
fn e1901_a_claude_api_retry_is_one_stored_event_with_its_five_keys() {
    let mut live = Live::new(AgentKind::Claude);
    live.turn(1);
    let events = live.agent(&claude_frame(json!(3), json!(529), json!(8_000)));
    assert_eq!(kinds(&events), ["api_retry"]);
    let event = &events[0];
    assert!(event.raw_ref.is_some(), "stored: PLAN.md section 4 keeps each retry");
    assert_eq!(event.turn_id, turn_id(1));
    assert_eq!(event.item_id, "");
    assert_eq!(
        retry_of(event),
        &pb::ApiRetry {
            attempt: 3,
            max_retries: 10,
            retry_delay_ms: 8_000,
            error_status: 529,
            error: "overloaded".to_string(),
            message: String::new(),
        }
    );
}

#[test]
fn e1901_a_claude_api_retry_with_no_status_or_odd_keys_reads_as_far_as_it_goes() {
    let mut live = Live::new(AgentKind::Claude);
    live.turn(1);
    // A connection that broke has no HTTP status: `null`.
    let events = live.agent(&claude_frame(json!(1), Value::Null, json!(512)));
    assert_eq!(retry_of(&events[0]).error_status, 0);
    assert_eq!(retry_of(&events[0]).attempt, 1);
    let events = live.agent(&json!({"type": "system", "subtype": "api_retry", "attempt": "two", "error_status": -1}));
    let retry = retry_of(&events[0]);
    assert_eq!(
        (retry.attempt, retry.max_retries, retry.retry_delay_ms, retry.error_status),
        (0, 0, 0, 0)
    );
    assert_eq!(retry.error, "");
    let events = live.agent(&json!({"type": "system", "subtype": "api_retry", "attempt": 1_u64 << 40}));
    assert_eq!(retry_of(&events[0]).attempt, u32::MAX);
}

#[test]
fn e1901_a_long_error_is_cut_at_the_limit_of_an_event_text() {
    let mut live = Live::new(AgentKind::Claude);
    live.turn(1);
    let mut frame = claude_frame(json!(2), json!(500), json!(4_000));
    frame["error"] = json!("é".repeat(EVENT_TEXT_MAX_BYTES));
    let events = live.agent(&frame);
    let error = &retry_of(&events[0]).error;
    assert!(error.len() <= EVENT_TEXT_MAX_BYTES && !error.is_empty());
    assert!(error.chars().all(|c| c == 'é'), "cut at a character border");
}

#[test]
fn e1901_the_retry_of_host_14_is_an_event_and_the_turn_still_fails() {
    let mut live = Live::new(AgentKind::Claude);
    live.turn(1);
    let mut events = Vec::new();
    for line in AUTH_EXPIRED.lines().filter(|line| !line.trim().is_empty()) {
        events.extend(live.push(Source::Agent, line.as_bytes()));
    }
    let retries: Vec<&pb::ApiRetry> = events
        .iter()
        .filter_map(|event| match &event.body {
            Some(Body::ApiRetry(retry)) => Some(retry),
            _ => None,
        })
        .collect();
    assert_eq!(retries.len(), 1);
    assert_eq!(
        (
            retries[0].attempt,
            retries[0].max_retries,
            retries[0].retry_delay_ms,
            retries[0].error_status
        ),
        (1, 10, 509, 401)
    );
    assert_eq!(retries[0].error, "authentication_failed");
    assert!(
        !events
            .iter()
            .any(|event| matches!(&event.body, Some(Body::Raw(raw)) if raw.native_type == "system/api_retry")),
        "no more a raw event"
    );
    assert_eq!(end_of_turn(&events, 1).status(), pb::TurnStatus::Failed);
}

/// CONTRACTS-3.md 5.1 rules 2, 5 and 6: the same records give the same
/// stored events when the journal is read again, also from a state.
#[test]
fn e1901_the_stored_retries_are_the_same_when_the_journal_is_read_again() {
    for kind in [AgentKind::Claude, AgentKind::Codex] {
        let retry = match kind {
            AgentKind::Codex => json!({"method": "error", "params": {"willRetry": true,
                "error": {"message": "Reconnecting... 2/5", "codexErrorInfo": {"responseStreamDisconnected": {"httpStatusCode": 502}}}}}),
            _ => claude_frame(json!(2), json!(529), json!(4_000)),
        };
        let mut first = Live::new(kind);
        first.turn(1);
        let state = first.decoder.state();
        let mut live = Vec::new();
        for frame in [&retry, &retry] {
            live.extend(first.agent(frame));
        }
        let mut again = Live::new(kind);
        again.decoder = AnyDecoder::from_state(kind, &state).expect("from_state");
        let mut read = Vec::new();
        for frame in [&retry, &retry] {
            read.extend(again.agent(frame));
        }
        // The places and times of the two plays differ: the rest is the same.
        let stored = |events: &[pb::AgentEvent]| -> Vec<(String, Option<Body>)> {
            events
                .iter()
                .filter(|event| event.raw_ref.is_some())
                .map(|event| (event.turn_id.clone(), event.body.clone()))
                .collect()
        };
        assert_eq!(stored(&live), stored(&read), "{kind:?}");
        let expected: &[&str] = match kind {
            AgentKind::Codex => &["notice", "api_retry", "notice", "api_retry"],
            _ => &["api_retry", "api_retry"],
        };
        assert_eq!(kinds(&live), expected, "{kind:?}");
        assert_eq!(first.decoder.state(), again.decoder.state(), "{kind:?}: no retry in the state");
        assert_eq!(first.decoder.state(), state, "{kind:?}: a retry changes no state");
    }
}

#[test]
fn e1901_a_codex_error_that_will_be_retried_is_its_notice_then_an_api_retry() {
    let mut live = Live::new(AgentKind::Codex);
    live.turn(1);
    let events = live.agent(
        &json!({"method": "error", "params": {"threadId": "", "turnId": "u", "willRetry": true,
        "error": {"message": "Reconnecting... 2/5",
                  "codexErrorInfo": {"responseStreamDisconnected": {"httpStatusCode": 502}},
                  "additionalDetails": "stream disconnected before completion"}}}),
    );
    assert_eq!(kinds(&events), ["notice", "api_retry"]);
    assert_eq!(notice(&events[0]).level(), pb::NoticeLevel::Warning);
    assert_eq!(notice(&events[0]).text, "Reconnecting... 2/5");
    assert!(events[1].raw_ref.is_some());
    assert_eq!(events[1].turn_id, turn_id(1));
    assert_eq!(
        retry_of(&events[1]),
        &pb::ApiRetry {
            attempt: 2,
            max_retries: 5,
            retry_delay_ms: 0,
            error_status: 502,
            error: "stream disconnected before completion".to_string(),
            message: "Reconnecting... 2/5".to_string(),
        }
    );
}

#[test]
fn e1901_a_codex_retry_with_no_count_or_status_has_zeros_and_its_text() {
    let mut live = Live::new(AgentKind::Codex);
    live.turn(1);
    for (error, attempt, max, status) in [
        (json!({"message": "Reconnecting... waiting for network"}), 0, 0, 0),
        (
            json!({"message": "Reconnecting... 3/5", "codexErrorInfo": "serverOverloaded"}),
            3,
            5,
            0,
        ),
        (
            json!({"message": "Reconnecting... 1/5", "codexErrorInfo": {"httpConnectionFailed": {"httpStatusCode": null}}}),
            1,
            5,
            0,
        ),
        (json!({"message": "try 4/x then 12/40"}), 12, 40, 0),
    ] {
        let message = error["message"].as_str().unwrap_or_default().to_string();
        let events = live.agent(&json!({"method": "error", "params": {"willRetry": true, "error": error}}));
        assert_eq!(kinds(&events), ["notice", "api_retry"], "{message}");
        let retry = retry_of(&events[1]);
        assert_eq!(
            (retry.attempt, retry.max_retries, retry.error_status),
            (attempt, max, status),
            "{message}"
        );
        assert_eq!(retry.error, message, "with no details, the error is the text");
        assert_eq!(retry.message, message);
    }
    // Not retried: the notice only, as before.
    let events = live.agent(&json!({"method": "error", "params": {"willRetry": false, "error": {"message": "Reconnecting... 5/5"}}}));
    assert_eq!(kinds(&events), ["notice"]);
}
