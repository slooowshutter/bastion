//! Acceptance tests of card E405: `bastion mcp` carries `tools/call` side
//! by side (CONTRACTS-4.md 5.5), against the fake engine of
//! `support/fake_hub.rs` over `UnixStream::pair()` (5.5 rule 8).
//!
//! The input of `run` is fed line by line through an in-memory pipe, each
//! line after a pause that the test gives, and its output is read line by
//! line with the time each line came. `run` is called in the task of the
//! test, so its panic is the failure of the test.

#[path = "support/fake_hub.rs"]
mod fake_hub;

use std::collections::BTreeSet;
use std::time::{Duration, Instant};

use fake_hub::{Answers, FakeHub, Seen};
use bastion_cli::mcp::run;
use bastion_core::limits::{AGENT_STOP_WAIT, HUB_CALLS_MAX, PING_INTERVAL};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};

const CHAT: &str = "5d1c7a52-8e44-4b1a-9c55-0a6f4e2b7d19";

/// The longest that one `run` of these tests may take, the pings test too.
const RUN_LIMIT: Duration = Duration::from_secs(60);

/// The line of `run` for a call above `HUB_CALLS_MAX` (5.5 rule 3).
fn too_many(id: u64) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32000, "message": "too many tool calls at once"}})
}

fn tool_call(id: u64) -> String {
    format!(r#"{{"jsonrpc":"2.0","id":{id},"method":"tools/call","params":{{"name":"workspace_info","arguments":{{}}}}}}"#)
}

fn tool_result(id: u64, text: &str) -> String {
    json!({"jsonrpc": "2.0", "id": id, "result": {"content": [{"type": "text", "text": text}], "isError": false}}).to_string()
}

fn ms(millis: u64) -> Duration {
    Duration::from_millis(millis)
}

/// What one `run` did.
struct Ran {
    result: Result<(), String>,
    /// Each line of the output, with the time it came.
    lines: Vec<(Instant, String)>,
    /// When the input ended.
    input_end: Instant,
    /// When `run` returned.
    ended: Instant,
    seen: Vec<Seen>,
}

impl Ran {
    fn texts(&self) -> Vec<&str> {
        self.lines.iter().map(|(_, line)| line.as_str()).collect()
    }

    fn json_lines(&self) -> Vec<Value> {
        self.lines
            .iter()
            .map(|(_, line)| serde_json::from_str(line).unwrap_or_else(|error| panic!("a line that is not JSON: {line}: {error}")))
            .collect()
    }

    /// The ids of the `hub_call`s that the fake got, in order.
    fn call_ids(&self) -> Vec<Value> {
        self.seen
            .iter()
            .filter_map(|seen| match seen {
                Seen::Call { id, .. } => Some(id.clone()),
                _ => None,
            })
            .collect()
    }

    /// The place in `seen` of the call of this method and id.
    fn call_at(&self, method: &str, id: &Value) -> usize {
        self.seen
            .iter()
            .position(|seen| matches!(seen, Seen::Call { method: m, id: i, .. } if m == method && i == id))
            .unwrap_or_else(|| panic!("the fake never got {method} {id}: {:?}", self.seen))
    }

    /// The place in `seen` of the reply to the call of this method and id.
    fn replied_at(&self, method: &str, id: &Value) -> usize {
        self.seen
            .iter()
            .position(|seen| matches!(seen, Seen::Replied { method: m, id: i, .. } if m == method && i == id))
            .unwrap_or_else(|| panic!("the fake never replied to {method} {id}: {:?}", self.seen))
    }
}

/// Runs `run` against a fake hub with these answers. Each line of `input`
/// is written after its pause; then the input ends. `capacity` is the size
/// of the pipe of the output: a small one makes each write go in parts.
async fn carry(answers: Answers, input: Vec<(Duration, String)>, capacity: usize) -> Ran {
    let (hub, mut client) = FakeHub::start(answers).await;
    let (mut feed, stdin) = tokio::io::duplex(1 << 20);
    let (stdout, from_run) = tokio::io::duplex(capacity);

    let feeder = async move {
        for (pause, line) in input {
            tokio::time::sleep(pause).await;
            feed.write_all(line.as_bytes()).await.expect("feed a line");
            feed.write_all(b"\n").await.expect("feed a line end");
        }
        feed.shutdown().await.expect("end the input");
        drop(feed);
        Instant::now()
    };
    let reader = async move {
        let mut lines = Vec::new();
        let mut from_run = BufReader::new(from_run).lines();
        while let Some(line) = from_run.next_line().await.expect("read the output of run") {
            lines.push((Instant::now(), line));
        }
        lines
    };
    let running = async {
        let result = run(&mut client, CHAT, BufReader::new(stdin), stdout).await;
        (result, Instant::now())
    };
    let ((result, ended), input_end, lines) = tokio::time::timeout(RUN_LIMIT, async { tokio::join!(running, feeder, reader) })
        .await
        .expect("run ends");
    let seen = hub.seen();
    let unexpected: Vec<&String> = seen
        .iter()
        .filter_map(|seen| match seen {
            Seen::Other { what } => Some(what),
            _ => None,
        })
        .collect();
    assert!(
        unexpected.is_empty(),
        "the fake got frames that are not hello, ping or hub_call: {unexpected:?}"
    );
    Ran {
        result,
        lines,
        input_end,
        ended,
        seen,
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e405_two_calls_overlap() {
    // The first call is slow, the second fast: the second is sent while the
    // first waits, and its reply is written first.
    let first = r#"{"jsonrpc":"2.0", "id":1 ,"method":"tools/call","params":{"name":"slow","arguments":{}}}"#;
    let answers = Answers::new().on("tools/call", json!(1), ms(1500), &tool_result(1, "slow")).on(
        "tools/call",
        json!(2),
        ms(100),
        &tool_result(2, "fast"),
    );
    let ran = carry(answers, vec![(ms(0), first.to_string()), (ms(0), tool_call(2))], 1 << 20).await;

    assert_eq!(ran.result, Ok(()));
    assert_eq!(ran.texts(), [tool_result(2, "fast"), tool_result(1, "slow")]);
    assert!(
        ran.call_at("tools/call", &json!(2)) < ran.replied_at("tools/call", &json!(1)),
        "the second call is sent while the first waits: {:?}",
        ran.seen
    );
    // Each call is sent as it came, for the chat of `run`.
    let calls: Vec<(String, String)> = ran
        .seen
        .iter()
        .filter_map(|seen| match seen {
            Seen::Call { chat_id, message, .. } => Some((chat_id.clone(), message.clone())),
            _ => None,
        })
        .collect();
    assert_eq!(calls, [(CHAT.to_string(), first.to_string()), (CHAT.to_string(), tool_call(2))]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e405_a_ping_passes_a_waiting_call() {
    let ping = r#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#;
    let pong = r#"{"jsonrpc":"2.0","id":2,"result":{}}"#;
    let answers = Answers::new()
        .on("tools/call", json!(1), ms(1500), &tool_result(1, "done"))
        .on("ping", json!(2), ms(0), pong);
    let ran = carry(answers, vec![(ms(0), tool_call(1)), (ms(100), ping.to_string())], 1 << 20).await;

    assert_eq!(ran.result, Ok(()));
    assert_eq!(ran.texts(), [pong.to_string(), tool_result(1, "done")]);
    assert!(
        ran.replied_at("ping", &json!(2)) < ran.replied_at("tools/call", &json!(1)),
        "the ping is sent and answered while the call waits: {:?}",
        ran.seen
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e405_cancel_passes_waiting_calls() {
    let cancel = r#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1,"reason":"the user stopped it"}}"#;
    let ping = r#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#;
    let pong = r#"{"jsonrpc":"2.0","id":3,"result":{}}"#;
    // The cancelled call gets an empty reply: nothing is written for it.
    let answers = Answers::new()
        .on("tools/call", json!(1), ms(1500), "")
        .on("tools/call", json!(2), ms(1500), &tool_result(2, "kept"))
        .on("notifications/cancelled", Value::Null, ms(0), "")
        .on("ping", json!(3), ms(0), pong);
    let input = vec![
        (ms(0), tool_call(1)),
        (ms(0), tool_call(2)),
        (ms(100), cancel.to_string()),
        (ms(0), ping.to_string()),
    ];
    let ran = carry(answers, input, 1 << 20).await;

    assert_eq!(ran.result, Ok(()));
    let cancelled = ran.call_at("notifications/cancelled", &Value::Null);
    assert!(
        cancelled < ran.replied_at("tools/call", &json!(1)),
        "the cancel passes call 1: {:?}",
        ran.seen
    );
    assert!(
        cancelled < ran.replied_at("tools/call", &json!(2)),
        "the cancel passes call 2: {:?}",
        ran.seen
    );
    assert!(
        ran.replied_at("ping", &json!(3)) < ran.replied_at("tools/call", &json!(2)),
        "{:?}",
        ran.seen
    );
    assert!(
        ran.seen
            .iter()
            .any(|seen| matches!(seen, Seen::Call { message, .. } if message == cancel)),
        "the cancel is sent as it came: {:?}",
        ran.seen
    );
    assert_eq!(ran.texts(), [pong.to_string(), tool_result(2, "kept")]);
}

#[tokio::test(flavor = "multi_thread")]
async fn e405_ninth_call_gets_an_error_at_once() {
    let over = HUB_CALLS_MAX as u64 + 1;
    let later = over + 1;
    let mut answers = Answers::new();
    let mut input = Vec::new();
    for id in 1..=over {
        answers = answers.on("tools/call", json!(id), ms(800), &tool_result(id, "slow"));
        input.push((ms(0), tool_call(id)));
    }
    // When the calls that waited are answered, a new call goes again.
    answers = answers.on("tools/call", json!(later), ms(0), &tool_result(later, "later"));
    input.push((ms(2500), tool_call(later)));
    let ran = carry(answers, input, 1 << 20).await;

    assert_eq!(ran.result, Ok(()));
    let lines = ran.json_lines();
    assert_eq!(lines.len(), HUB_CALLS_MAX + 2, "{:?}", ran.texts());
    // The line of the call above the limit comes at once, before any reply.
    assert_eq!(lines[0], too_many(over));
    let first_reply = ran
        .seen
        .iter()
        .find_map(|seen| match seen {
            Seen::Replied { at, .. } => Some(*at),
            _ => None,
        })
        .expect("the fake replied");
    assert!(ran.lines[0].0 < first_reply, "the error line comes before any reply");
    // At the limit every call is sent; the one above it never is.
    let answered: BTreeSet<u64> = lines[1..=HUB_CALLS_MAX]
        .iter()
        .map(|line| line["id"].as_u64().expect("an id"))
        .collect();
    assert_eq!(answered, (1..over).collect::<BTreeSet<u64>>());
    assert_eq!(
        lines[HUB_CALLS_MAX + 1],
        serde_json::from_str::<Value>(&tool_result(later, "later")).expect("JSON")
    );
    let mut sent: Vec<u64> = ran.call_ids().iter().map(|id| id.as_u64().expect("an id")).collect();
    sent.sort_unstable();
    let mut expected: Vec<u64> = (1..over).collect();
    expected.push(later);
    assert_eq!(sent, expected, "the call above the limit is not sent");
}

#[tokio::test(flavor = "multi_thread")]
async fn e405_lines_never_mix() {
    // Large replies that come at the same time, into an output that takes
    // a few bytes at a time: each must still be one whole line.
    let mut answers = Answers::new();
    let mut input = Vec::new();
    let mut expected = Vec::new();
    for id in 1..=HUB_CALLS_MAX as u64 {
        let filler = char::from(b'a' + id as u8).to_string().repeat(100_000);
        let reply = tool_result(id, &filler);
        answers = answers.on("tools/call", json!(id), ms(300), &reply);
        input.push((ms(0), tool_call(id)));
        expected.push(reply);
    }
    let ran = carry(answers, input, 64).await;

    assert_eq!(ran.result, Ok(()));
    let mut got: Vec<String> = ran.texts().iter().map(|line| line.to_string()).collect();
    assert_eq!(got.len(), HUB_CALLS_MAX, "one line for each reply");
    got.sort();
    expected.sort();
    assert!(got == expected, "a line is not one whole reply");
}

#[tokio::test(flavor = "multi_thread")]
async fn e405_end_of_input_waits_for_answers() {
    // The input ends while two calls wait: both replies are written, then
    // `run` ends with `Ok`.
    let answers = Answers::new().on("tools/call", json!(1), ms(800), &tool_result(1, "one")).on(
        "tools/call",
        json!(2),
        ms(1200),
        &tool_result(2, "two"),
    );
    let ran = carry(answers, vec![(ms(0), tool_call(1)), (ms(0), tool_call(2))], 1 << 20).await;
    assert_eq!(ran.result, Ok(()));
    assert_eq!(ran.texts(), [tool_result(1, "one"), tool_result(2, "two")]);

    // A call that is not answered in time: `run` waits `AGENT_STOP_WAIT`
    // after the end of the input, then ends with `Ok` and writes nothing.
    let answers = Answers::new().on("tools/call", json!(3), RUN_LIMIT * 2, &tool_result(3, "late"));
    let ran = carry(answers, vec![(ms(0), tool_call(3))], 1 << 20).await;
    assert_eq!(ran.result, Ok(()));
    assert!(ran.lines.is_empty(), "{:?}", ran.texts());
    let waited = ran.ended.duration_since(ran.input_end);
    assert!(waited >= AGENT_STOP_WAIT - ms(250), "run waited only {waited:?}");
    assert!(waited <= AGENT_STOP_WAIT + ms(3000), "run waited {waited:?}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e405_pings_while_calls_wait() {
    // One call that waits longer than `PING_INTERVAL`: a `ping` frame goes
    // out when nothing was sent for `PING_INTERVAL`, and its pong is dropped.
    let wait = PING_INTERVAL + ms(2000);
    let answers = Answers::new().on("tools/call", json!(1), wait, &tool_result(1, "long"));
    // The input stays open until after the reply (the end of the input
    // would wait only `AGENT_STOP_WAIT`): a blank line, which `run` skips
    // and does not send, comes after the reply, then the input ends.
    let input = vec![(ms(0), tool_call(1)), (wait + ms(1000), String::new())];
    let ran = carry(answers, input, 1 << 20).await;

    assert_eq!(ran.result, Ok(()));
    assert_eq!(ran.texts(), [tool_result(1, "long")], "the pong gives no line");
    let call = match &ran.seen[ran.call_at("tools/call", &json!(1))] {
        Seen::Call { at, .. } => *at,
        _ => unreachable!(),
    };
    let replied = ran.replied_at("tools/call", &json!(1));
    let pings: Vec<Instant> = ran.seen[..replied]
        .iter()
        .filter_map(|seen| match seen {
            Seen::Ping { at } => Some(*at),
            _ => None,
        })
        .collect();
    let first = *pings.first().expect("a ping while the call waits");
    let quiet = first.duration_since(call);
    assert!(quiet >= PING_INTERVAL - ms(250), "a ping after only {quiet:?} of quiet");
    assert!(quiet <= PING_INTERVAL + ms(2000), "the first ping after {quiet:?} of quiet");
    assert_eq!(pings.len(), 1, "one ping in {wait:?}: {pings:?}");
}

/// F1E (finding 18): the line of a call above the limit has the members in
/// the order of 5.5 rule 3, and a large integer `id` as it came. The old line
/// sorted the members and made the `id` a float.
#[tokio::test(flavor = "multi_thread")]
async fn e405_too_many_line_is_written_as_the_contract_says() {
    let mut answers = Answers::new();
    let mut input = Vec::new();
    for id in 1..=HUB_CALLS_MAX as u64 {
        answers = answers.on("tools/call", json!(id), ms(300), &tool_result(id, "slow"));
        input.push((ms(0), tool_call(id)));
    }
    let big = "18446744073709551616000";
    input.push((
        ms(0),
        format!(r#"{{"jsonrpc":"2.0","id":{big},"method":"tools/call","params":{{"name":"workspace_info","arguments":{{}}}}}}"#),
    ));
    let ran = carry(answers, input, 1 << 20).await;
    assert_eq!(ran.result, Ok(()));
    assert_eq!(
        ran.texts()[0],
        format!(r#"{{"jsonrpc":"2.0","id":{big},"error":{{"code":-32000,"message":"too many tool calls at once"}}}}"#)
    );
}
