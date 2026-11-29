//! Card E40. `bastion mcp --chat <chat_id>`: the program that an agent
//! starts as a stdio MCP server. It only carries lines between the agent
//! and the tool hub of the engine (CONTRACTS-3.md section 16.1, and
//! CONTRACTS-4.md 5.5 for the calls side by side).
//!
//! ```text
//! claude ──stdio── bastion mcp --chat <chat_id> ──local socket── engine (the hub)
//! ```
//!
//! The command line (`bastion.rs`, the lead) connects to the engine with
//! `tool::connect`, calls `run` with its stdin and stdout, prints an `Err`
//! on stderr and then ends with the exit status 1.

use std::collections::HashMap;
use std::time::Instant;

use bastion_core::limits::{AGENT_STOP_WAIT, HUB_CALLS_MAX, HUB_MESSAGE_MAX_BYTES, PING_INTERVAL};
use bastion_net::client::{Client, ClientError, Incoming};
use bastion_protocol::ids::new_id;
use bastion_protocol::message::encode_client;
use bastion_protocol::pb;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_message::Body as FromHost;
use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncWrite, AsyncWriteExt};

/// The line that `run` writes for a line of its input that it does not
/// send to the engine because it is above `HUB_MESSAGE_MAX_BYTES`.
const TOO_LARGE: &str = r#"{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"message too large"}}"#;

/// The bytes of one line that `run` keeps before its `\n`: one more than the
/// limit and a `\r`, enough to tell a line above `HUB_MESSAGE_MAX_BYTES`
/// without holding all of it.
const LINE_KEEP: usize = HUB_MESSAGE_MAX_BYTES + 2;

/// Carries the JSON-RPC messages of an agent to the hub and the replies
/// back (CONTRACTS-4.md 5.5). `tools/call` lines go side by side; every
/// other line waits for its answer.
///
/// `run` is **one loop** that waits at once for three things: the next line
/// of `input` (`read_line_capped`, which keeps what it read of a line in
/// `raw` and `cut`, so a `tokio::select!` can drop it with no loss), the
/// next frame of the engine (`client.next`, which reads a channel and can be
/// raced in `tokio::select!` with no loss), and a ping timer of `PING_INTERVAL`. It
/// sends with `client.send_frame` of a frame that it encodes itself
/// (`encode_client`), and keeps a map of the `command_id`s that wait, each
/// with what to do with its result.
///
/// For each line of `input`, until its end:
///
/// 1. The line ends at `\n`. The `\n`, and one `\r` before it, are not part
///    of the message. The last line of `input` can have no `\n`: it is a
///    line like the others.
/// 2. A line that is empty, or holds only spaces and tabs, is skipped:
///    nothing is sent and nothing is written.
/// 3. A line of more than `HUB_MESSAGE_MAX_BYTES` bytes (counted with no
///    line end) is not sent. `run` writes `TOO_LARGE` and `\n` to `output`,
///    and goes on with the next line.
/// 4. A line that is not UTF-8 is sent with each bad sequence replaced by
///    U+FFFD (`String::from_utf8_lossy`): the hub then answers it.
/// 5. A line that parses as a JSON object with `"method":"tools/call"` and
///    a member `id` is sent as `hub_call { chat_id, message }` at once, and
///    the loop goes on reading `input`. When `HUB_CALLS_MAX` such calls wait
///    already, the line is not sent: `run` writes at once the line
///    `{"jsonrpc":"2.0","id":<its id>,"error":{"code":-32000,"message":"too many tool calls at once"}}`.
///    The line is parsed only for this check; it is sent as it came.
/// 6. **Every other line** (`initialize`, `ping`, `tools/list`, a
///    notification, a line that is not JSON) is sent as `hub_call`, and
///    `input` is not read again until its answer came; the frames of the
///    engine and the ping timer are still served meanwhile.
///
/// Each result:
///
/// - `hub_reply` with a `reply` that is not empty: `run` writes `reply` and
///   `\n` to `output` when it comes, and flushes. A reply of a call can come
///   after the reply of a later line (JSON-RPC matches an answer by its
///   `id`). Only the loop writes to `output`, one whole line at a time: two
///   replies never mix.
/// - `hub_reply` with an empty `reply` (a notification): nothing is written.
/// - `error`: `run` ends with `Err` of the message of that error.
/// - Any other result: `run` ends with `Err` that says what came.
///
/// **The ping.** When nothing was sent for `PING_INTERVAL`, a `ping` frame
/// goes out; its `pong` is dropped (the host closes a client that sends
/// nothing for `PING_TIMEOUT`, and a call can wait many minutes).
///
/// **The end.** At the end of `input`, `run` waits for the answers that are
/// due, at most `AGENT_STOP_WAIT`, then ends with `Ok(())`. When the engine
/// closes the connection, `run` ends with `Err` of `crate::tool::text_of` of
/// that error (exit status 1). An error of a read of `input` or of a write
/// to `output` ends `run` with `Err` that holds the text of that error.
///
/// `run` writes nothing else to `output`: no log, no banner.
pub async fn run<R, W>(client: &mut Client, chat_id: &str, input: R, output: W) -> Result<(), String>
where
    R: AsyncBufRead + Unpin,
    W: AsyncWrite + Unpin,
{
    let mut input = input;
    let mut output = output;
    let mut raw: Vec<u8> = Vec::new();
    // True when a byte of the line that is being read was dropped (above `LINE_KEEP`).
    let mut cut = false;
    // What each `command_id` that waits is: a call that goes side by side,
    // or the one blocking line that pauses stdin. The map is the rule 2
    // "map of the `command_id`s that wait".
    let mut waiting: HashMap<String, Waiting> = HashMap::new();
    let mut reading_input = true;
    let mut end_by: Option<Instant> = None;
    let mut last_sent = Instant::now();
    let mut ping_nonce: u64 = 1;
    loop {
        if end_by.is_some() && waiting.is_empty() {
            return Ok(());
        }
        let ping_at = last_sent + PING_INTERVAL;
        let wake = match end_by {
            Some(deadline) => deadline.min(ping_at),
            None => ping_at,
        };
        tokio::select! {
            read = read_line_capped(&mut input, &mut raw, &mut cut), if reading_input => {
                let read = read.map_err(|error| error.to_string())?;
                if read == 0 && raw.is_empty() {
                    reading_input = false;
                    end_by = Some(Instant::now() + AGENT_STOP_WAIT);
                    continue;
                }
                let eof = read == 0;
                let message = match line_kind(&raw, std::mem::take(&mut cut)) {
                    Line::Blank => None,
                    Line::TooLarge => {
                        write_line(&mut output, TOO_LARGE).await?;
                        None
                    }
                    Line::Send(message) => Some(message.to_vec()),
                };
                raw.clear();
                if let Some(message) = message {
                    if goes_beside(&message) {
                        let calls = waiting.values().filter(|waited| matches!(waited, Waiting::Call)).count();
                        if calls >= HUB_CALLS_MAX {
                            write_line(&mut output, &too_many_line(&message)).await?;
                        } else {
                            let command_id = new_id();
                            send_hub_call(client, &command_id, chat_id, &message).await?;
                            waiting.insert(command_id, Waiting::Call);
                            last_sent = Instant::now();
                        }
                    } else {
                        let command_id = new_id();
                        send_hub_call(client, &command_id, chat_id, &message).await?;
                        waiting.insert(command_id, Waiting::Line);
                        reading_input = false;
                        last_sent = Instant::now();
                    }
                }
                if eof {
                    reading_input = false;
                    end_by = Some(Instant::now() + AGENT_STOP_WAIT);
                }
            }
            frame = client.next() => {
                match frame.map_err(crate::tool::text_of)? {
                    None => return Err(crate::tool::text_of(ClientError::Closed)),
                    Some(Incoming::Message(message)) => match message.body {
                        Some(FromHost::CommandResult(result)) => {
                            let waited = waiting.remove(&result.command_id);
                            match result.result {
                                Some(Outcome::HubReply(reply)) if !reply.reply.is_empty() => {
                                    write_line(&mut output, &reply.reply).await?;
                                }
                                Some(Outcome::HubReply(_)) => {}
                                Some(Outcome::Error(error)) => return Err(error.message),
                                Some(other) => return Err(format!("the engine answered {other:?}")),
                                None => return Err("the engine sent a result with nothing in it".to_string()),
                            }
                            if matches!(waited, Some(Waiting::Line)) && end_by.is_none() {
                                reading_input = true;
                            }
                        }
                        Some(FromHost::Pong(_)) => {}
                        other => return Err(format!("the engine sent {other:?}")),
                    },
                    Some(other) => return Err(format!("the engine sent {other:?}")),
                }
            }
            _ = tokio::time::sleep_until(wake.into()) => {
                if let Some(deadline) = end_by
                    && Instant::now() >= deadline
                {
                    return Ok(());
                }
                if Instant::now() >= last_sent + PING_INTERVAL {
                    let frame = encode_client(&pb::ClientMessage {
                        body: Some(FromClient::Ping(pb::Ping { nonce: ping_nonce })),
                    })
                    .map_err(|error| error.to_string())?;
                    ping_nonce = ping_nonce.wrapping_add(1);
                    client.send_frame(frame).await.map_err(crate::tool::text_of)?;
                    last_sent = Instant::now();
                }
            }
        }
    }
}

/// What one waiting `command_id` is.
enum Waiting {
    /// A `tools/call` side by side: its reply is written and the loop goes on
    /// reading `input`.
    Call,
    /// Every other line: `input` is not read again until its answer came.
    Line,
}

/// Sends one line as a `hub_call` with this `command_id`, encoded here (5.5
/// rule 2). The line is sent as it came, only lossily decoded for the text.
async fn send_hub_call(client: &mut Client, command_id: &str, chat_id: &str, message: &[u8]) -> Result<(), String> {
    let call = Body::HubCall(pb::HubCall {
        chat_id: chat_id.to_string(),
        message: String::from_utf8_lossy(message).into_owned(),
    });
    let frame = encode_client(&pb::ClientMessage {
        body: Some(FromClient::Command(pb::Command {
            command_id: command_id.to_string(),
            body: Some(call),
        })),
    })
    .map_err(|error| error.to_string())?;
    client.send_frame(frame).await.map_err(crate::tool::text_of)
}

/// True for a line that goes side by side (rule 5): a JSON object with
/// `"method":"tools/call"` and a member `id`.
fn goes_beside(message: &[u8]) -> bool {
    match serde_json::from_slice::<serde_json::Value>(message) {
        Ok(serde_json::Value::Object(object)) => {
            object.get("method").and_then(serde_json::Value::as_str) == Some("tools/call") && object.contains_key("id")
        }
        _ => false,
    }
}

/// The member `id` of a line that parses as a JSON object, as it came. `None`
/// unless it is an object with one.
fn id_of(message: &[u8]) -> Option<serde_json::Value> {
    match serde_json::from_slice::<serde_json::Value>(message) {
        Ok(serde_json::Value::Object(object)) => object.get("id").cloned(),
        _ => None,
    }
}

/// The line of rule 5 for a call above `HUB_CALLS_MAX`, with its members in
/// the order of the contract and the `id` as its text came: a large integer
/// stays an integer. The parse of `id_of` checks the line before its text is read.
fn too_many_line(message: &[u8]) -> String {
    let id = id_of(message)
        .and_then(|_| raw_id(message))
        .map_or(std::borrow::Cow::Borrowed("null"), String::from_utf8_lossy);
    format!(r#"{{"jsonrpc":"2.0","id":{id},"error":{{"code":-32000,"message":"too many tool calls at once"}}}}"#)
}

/// The text of the last member `id` of a line that is a JSON object (the one
/// that a parse keeps). `None` when it has none, or is not an object.
fn raw_id(message: &[u8]) -> Option<&[u8]> {
    let mut at = skip_space(message, 0);
    if message.get(at) != Some(&b'{') {
        return None;
    }
    at = skip_space(message, at + 1);
    let mut found = None;
    while message.get(at) == Some(&b'"') {
        let key_end = skip_value(message, at)?;
        let key = &message[at..key_end];
        at = skip_space(message, key_end);
        if message.get(at) != Some(&b':') {
            return None;
        }
        let start = skip_space(message, at + 1);
        let end = skip_value(message, start)?;
        if key == b"\"id\"" {
            found = Some(&message[start..end]);
        }
        at = skip_space(message, end);
        match message.get(at) {
            Some(b',') => at = skip_space(message, at + 1),
            _ => break,
        }
    }
    found
}

fn skip_space(text: &[u8], mut at: usize) -> usize {
    while matches!(text.get(at), Some(b' ' | b'\t' | b'\r' | b'\n')) {
        at += 1;
    }
    at
}

/// The end of the JSON value that starts at `at`: a string, an object or an
/// array as a whole, or a bare word (number, `true`, `false`, `null`).
fn skip_value(text: &[u8], at: usize) -> Option<usize> {
    let mut depth = 0usize;
    let mut in_text = false;
    let mut escaped = false;
    for (index, byte) in text.iter().enumerate().skip(at) {
        if in_text {
            match (escaped, byte) {
                (true, _) => escaped = false,
                (false, b'\\') => escaped = true,
                (false, b'"') => {
                    in_text = false;
                    if depth == 0 {
                        return Some(index + 1);
                    }
                }
                _ => {}
            }
            continue;
        }
        match byte {
            b'"' => in_text = true,
            b'{' | b'[' => depth += 1,
            b'}' | b']' if depth > 0 => {
                depth -= 1;
                if depth == 0 {
                    return Some(index + 1);
                }
            }
            b',' | b'}' | b']' | b' ' | b'\t' | b'\r' | b'\n' if depth == 0 => return Some(index),
            _ => {}
        }
    }
    (depth == 0 && !in_text).then_some(text.len())
}

/// Reads up to the next `\n` as `read_until` does, and as cancel-safe (the
/// state is `raw` and `cut`), but keeps at most `LINE_KEEP` bytes of a line
/// before its `\n`: a line above the limit is never held whole. Past
/// `LINE_KEEP`, the last byte of `raw` stands for the last byte read, and
/// `cut` becomes true as soon as the line cannot be blank (rule 2): a byte
/// that is not a space, a tab or a `\r`, or any byte after a `\r` (a `\r`
/// counts as the line end only right before `\n`). So a blank line stays
/// blank. The answer is the count of bytes read.
async fn read_line_capped<R: AsyncBufRead + Unpin>(input: &mut R, raw: &mut Vec<u8>, cut: &mut bool) -> std::io::Result<usize> {
    let mut read = 0;
    loop {
        let buffer = input.fill_buf().await?;
        if buffer.is_empty() {
            return Ok(read);
        }
        let (part, done) = match buffer.iter().position(|byte| *byte == b'\n') {
            Some(end) => (&buffer[..end], true),
            None => (buffer, false),
        };
        let keep = LINE_KEEP.saturating_sub(raw.len()).min(part.len());
        raw.extend_from_slice(&part[..keep]);
        if let Some((&last, before)) = part[keep..].split_last()
            && let Some(held) = raw.last_mut()
        {
            // `held` is the byte read before the dropped ones: a `\r` there
            // is followed by more, so it is no line end.
            if std::iter::once(&*held).chain(before).any(|byte| !matches!(byte, b' ' | b'\t')) || !matches!(last, b' ' | b'\t' | b'\r') {
                *cut = true;
            }
            *held = last;
        }
        if done {
            raw.push(b'\n');
        }
        let used = part.len() + usize::from(done);
        input.consume(used);
        read += used;
        if done {
            return Ok(read);
        }
    }
}

/// What `run` does with one whole line of `read_line_capped`.
enum Line<'a> {
    /// Rule 2: nothing is sent and nothing is written.
    Blank,
    /// Rule 3: `TOO_LARGE` is written.
    TooLarge,
    /// The message, with no line end.
    Send(&'a [u8]),
}

/// Rules 2 and 3 for a line that `read_line_capped` read into `raw`, with its `cut`.
fn line_kind(raw: &[u8], cut: bool) -> Line<'_> {
    if cut {
        return Line::TooLarge;
    }
    match line_of(raw) {
        None => Line::Blank,
        Some(message) if message.len() > HUB_MESSAGE_MAX_BYTES => Line::TooLarge,
        Some(message) => Line::Send(message),
    }
}

/// The message of one raw line, with its line end removed. `None` when the
/// line is empty or holds only spaces and tabs.
fn line_of(raw: &[u8]) -> Option<&[u8]> {
    let line = match raw.last() {
        Some(b'\n') => &raw[..raw.len() - 1],
        _ => raw,
    };
    let line = match line.last() {
        Some(b'\r') => &line[..line.len() - 1],
        _ => line,
    };
    if line.iter().all(|byte| *byte == b' ' || *byte == b'\t') {
        None
    } else {
        Some(line)
    }
}

/// Writes one line and flushes it: the agent waits for its answer.
async fn write_line<W: AsyncWrite + Unpin>(output: &mut W, line: &str) -> Result<(), String> {
    output.write_all(line.as_bytes()).await.map_err(|error| error.to_string())?;
    output.write_all(b"\n").await.map_err(|error| error.to_string())?;
    output.flush().await.map_err(|error| error.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e40_a_line_ends_at_its_line_end() {
        assert_eq!(line_of(b"hello\n"), Some(&b"hello"[..]));
        assert_eq!(line_of(b"hello\r\n"), Some(&b"hello"[..]));
        assert_eq!(line_of(b"hello"), Some(&b"hello"[..]));
        assert_eq!(line_of(b"{}\n"), Some(&b"{}"[..]));
    }

    #[test]
    fn e40_an_empty_or_blank_line_is_skipped() {
        assert_eq!(line_of(b"\n"), None);
        assert_eq!(line_of(b""), None);
        assert_eq!(line_of(b"   \n"), None);
        assert_eq!(line_of(b"\t \t\r\n"), None);
    }

    #[test]
    fn e40_the_too_large_line_is_a_json_rpc_error() {
        let value: serde_json::Value = serde_json::from_str(TOO_LARGE).expect("valid JSON");
        assert_eq!(value["jsonrpc"], "2.0");
        assert_eq!(value["id"], serde_json::Value::Null);
        assert_eq!(value["error"]["code"], -32600);
        assert_eq!(value["error"]["message"], "message too large");
    }

    #[test]
    fn e405_a_tools_call_without_an_id_goes_beside_as_any_other_line() {
        // A notification: method `tools/call` and no `id`. It waits for its
        // answer like `initialize`, and it never goes side by side.
        let notification = br#"{"jsonrpc":"2.0","method":"tools/call","params":{"name":"x"}}"#;
        assert!(!goes_beside(notification), "a notification goes side by side");
        // The same line with an `id` does go side by side.
        let request = br#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"x"}}"#;
        assert!(goes_beside(request));
    }

    #[test]
    fn e405_a_line_that_is_not_json_never_goes_beside() {
        assert!(!goes_beside(b"hello"));
        assert!(!goes_beside(b"[]"));
        assert!(!goes_beside(br#"{"id":1}"#));
        assert!(!goes_beside(br#"{"method":"tools/call"}"#));
    }

    #[test]
    fn e405_the_id_of_a_line_comes_as_it_came() {
        assert_eq!(id_of(br#"{"id":7,"method":"tools/call"}"#), Some(serde_json::json!(7)));
        assert_eq!(id_of(br#"{"id":"a","method":"tools/call"}"#), Some(serde_json::json!("a")));
        assert_eq!(id_of(br#"{"method":"tools/call"}"#), None);
        assert_eq!(id_of(b"hello"), None);
    }

    #[test]
    fn e405_the_raw_id_of_a_line_comes_as_it_came() {
        assert_eq!(raw_id(br#"{"id":7,"method":"tools/call"}"#), Some(&b"7"[..]));
        assert_eq!(raw_id(br#"{"id":"a","method":"tools/call"}"#), Some(&br#""a""#[..]));
        assert_eq!(raw_id(br#"{"method":"tools/call"}"#), None);
        assert_eq!(raw_id(b"hello"), None);
    }

    /// F1E (finding 18): the members in the order of the contract, and a large
    /// integer `id` as it came. The old line sorted the members and made the
    /// `id` a float.
    #[test]
    fn e405_too_many_line_keeps_the_order_and_the_id() {
        let big = br#"{"jsonrpc":"2.0","method":"tools/call","params":{"id":1,"s":"\"id\":2"},"id" : 18446744073709551616000 }"#;
        assert_eq!(
            too_many_line(big),
            r#"{"jsonrpc":"2.0","id":18446744073709551616000,"error":{"code":-32000,"message":"too many tool calls at once"}}"#
        );
        let text = br#"{"id":"a\"b","method":"tools/call"}"#;
        let line = too_many_line(text);
        assert!(line.starts_with(r#"{"jsonrpc":"2.0","id":"a\"b","error""#), "{line}");
        let nested = br#"{"id":{"x":[1,2]},"method":"tools/call"}"#;
        assert!(too_many_line(nested).contains(r#""id":{"x":[1,2]},"#));
        assert!(too_many_line(br#"{"method":"tools/call"}"#).contains(r#""id":null,"#));
    }

    /// F1E (finding 18): a line far above the limit is never held whole.
    #[tokio::test]
    async fn e405_a_long_line_is_not_held_whole() {
        let mut input = vec![b'x'; HUB_MESSAGE_MAX_BYTES * 3];
        input.extend_from_slice(b"\n{}\n");
        let mut reader = tokio::io::BufReader::new(&input[..]);
        let (mut raw, mut cut) = (Vec::new(), false);
        let read = read_line_capped(&mut reader, &mut raw, &mut cut).await.expect("read");
        assert_eq!(read, HUB_MESSAGE_MAX_BYTES * 3 + 1);
        assert!(cut && raw.len() <= LINE_KEEP + 1);
        let (mut raw, mut cut) = (Vec::new(), false);
        read_line_capped(&mut reader, &mut raw, &mut cut).await.expect("read");
        assert_eq!((raw.as_slice(), cut), (&b"{}\n"[..], false));

        // At the limit, with `\r\n`: kept whole.
        let mut input = vec![b'y'; HUB_MESSAGE_MAX_BYTES];
        input.extend_from_slice(b"\r\n");
        let mut reader = tokio::io::BufReader::new(&input[..]);
        let (mut raw, mut cut) = (Vec::new(), false);
        read_line_capped(&mut reader, &mut raw, &mut cut).await.expect("read");
        assert!(!cut);
        assert_eq!(line_of(&raw).map(<[u8]>::len), Some(HUB_MESSAGE_MAX_BYTES));

        // Blank above the limit stays blank.
        let mut input = vec![b' '; HUB_MESSAGE_MAX_BYTES * 2];
        input.push(b'\n');
        let mut reader = tokio::io::BufReader::new(&input[..]);
        let (mut raw, mut cut) = (Vec::new(), false);
        read_line_capped(&mut reader, &mut raw, &mut cut).await.expect("read");
        assert!(!cut && line_of(&raw).is_none());
    }

    // Main's #11 (review finding 16 of 13 Nov) had these three tests on its
    // own reader. They come back here on `read_line_capped` and `line_kind`,
    // which `run` uses.

    /// What `run` does with each line of `input`, read in parts of at most
    /// `part` bytes: "blank", "too large", or the message.
    async fn lines_of(input: &[u8], part: usize) -> Vec<String> {
        let mut input = tokio::io::BufReader::with_capacity(part, input);
        let (mut raw, mut cut) = (Vec::new(), false);
        let mut seen = Vec::new();
        loop {
            let read = read_line_capped(&mut input, &mut raw, &mut cut).await.expect("a read of memory");
            if read == 0 && raw.is_empty() {
                return seen;
            }
            assert!(raw.len() <= LINE_KEEP + 1, "{} bytes held", raw.len());
            seen.push(match line_kind(&raw, std::mem::take(&mut cut)) {
                Line::Blank => "blank".to_string(),
                Line::TooLarge => "too large".to_string(),
                Line::Send(message) => String::from_utf8_lossy(message).into_owned(),
            });
            raw.clear();
        }
    }

    #[tokio::test]
    async fn lead_a_line_past_the_limit_is_not_held_and_the_next_one_is_sent() {
        // Review finding 16.
        let mut input = vec![b'x'; LINE_KEEP * 4];
        input.extend_from_slice(b"\n{}\n");
        for part in [1000, LINE_KEEP, input.len()] {
            assert_eq!(lines_of(&input, part).await, ["too large", "{}"], "parts of {part}");
        }
        // Also when the input ends with no line end.
        assert_eq!(lines_of(&input[..LINE_KEEP * 4], 1000).await, ["too large"]);
    }

    #[tokio::test]
    async fn lead_the_limit_counts_the_message_without_its_line_end() {
        // Review finding 16: holding less must not move the limit.
        let fits = "a".repeat(HUB_MESSAGE_MAX_BYTES);
        for part in [1000, 7, LINE_KEEP] {
            let seen = lines_of(format!("{fits}\r\n{fits}\n{fits}").as_bytes(), part).await;
            assert_eq!(seen, [fits.as_str(), fits.as_str(), fits.as_str()], "parts of {part}");
            let seen = lines_of(format!("{fits}a\r\n{fits}\r\r\n{fits}a").as_bytes(), part).await;
            assert_eq!(seen, ["too large", "too large", "too large"], "parts of {part}");
        }
    }

    #[tokio::test]
    async fn lead_a_blank_line_past_the_limit_is_still_skipped() {
        // Review finding 16: rule 2 comes before rule 3, as with the whole
        // line in memory.
        let spaces = " \t".repeat(LINE_KEEP);
        for part in [1000, 7, LINE_KEEP] {
            let blank = format!("{spaces}\n{spaces}\r\n{spaces}\r");
            assert_eq!(
                lines_of(blank.as_bytes(), part).await,
                ["blank", "blank", "blank"],
                "parts of {part}"
            );
            // A `\r` that is not the line end, and a byte after the spaces.
            let not_blank = format!("{spaces}\r \n{spaces}x\n");
            assert_eq!(
                lines_of(not_blank.as_bytes(), part).await,
                ["too large", "too large"],
                "parts of {part}"
            );
        }
    }

    /// Code check 3, finding 1: a `\r` inside a line past the limit is not a
    /// line end, also when it is the last byte kept. The old reader took any
    /// dropped `\r` as blank, and `line_of` stripped a kept one, so both
    /// lines were skipped as blank and nothing was written.
    #[tokio::test]
    async fn e40_a_cr_inside_a_line_past_the_limit_is_not_blank() {
        let kept = format!("{}\r{}\n", " ".repeat(LINE_KEEP - 1), " ".repeat(10));
        let dropped = format!("{}\r{}\n", " \t".repeat(LINE_KEEP), " ".repeat(10));
        for part in [1000, 7, LINE_KEEP] {
            assert_eq!(lines_of(kept.as_bytes(), part).await, ["too large"], "parts of {part}");
            assert_eq!(lines_of(dropped.as_bytes(), part).await, ["too large"], "parts of {part}");
        }
        // The same `\r` as the last byte before `\n` is the line end.
        let ended = format!("{}\r\n", " ".repeat(LINE_KEEP + 10));
        assert_eq!(lines_of(ended.as_bytes(), 7).await, ["blank"]);
    }
}
