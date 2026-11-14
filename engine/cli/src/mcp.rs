//! Card E40. `pitwall mcp --chat <chat_id>`: the program that an agent
//! starts as a stdio MCP server. It only carries lines between the agent
//! and the tool hub of the engine (CONTRACTS-3.md section 16.1, and
//! CONTRACTS-4.md 5.5 for the calls side by side).
//!
//! ```text
//! claude ──stdio── pitwall mcp --chat <chat_id> ──local socket── engine (the hub)
//! ```
//!
//! The command line (`pitwall.rs`, the lead) connects to the engine with
//! `tool::connect`, calls `run` with its stdin and stdout, prints an `Err`
//! on stderr and then ends with the exit status 1.

use pitwall_core::limits::{HUB_MESSAGE_MAX_BYTES, PING_INTERVAL};
use pitwall_net::client::Client;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncWrite, AsyncWriteExt};
use tokio::time::{Instant, MissedTickBehavior};

/// The line that `run` writes for a line of its input that it does not
/// send to the engine because it is above `HUB_MESSAGE_MAX_BYTES`.
const TOO_LARGE: &str = r#"{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"message too large"}}"#;

/// The most of one line that `run` holds: a message of the limit and its
/// line end, `\r\n`.
const HELD_MAX: usize = HUB_MESSAGE_MAX_BYTES + 2;

/// Carries the JSON-RPC messages of an agent to the hub and the replies
/// back (CONTRACTS-4.md 5.5). `tools/call` lines go side by side; every
/// other line waits for its answer.
///
/// `run` is **one loop** that waits at once for three things: the next line
/// of `input` (read in a task of its own that sends whole lines over a
/// channel, because a read of a line is not cancel-safe), the next frame of
/// the engine (`client.next`, which reads a channel and can be raced in
/// `tokio::select!` with no loss), and a ping timer of `PING_INTERVAL`. It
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
///    and goes on with the next line. Of such a line `run` holds no more
///    than the limit and a line end in memory, also when its `\n` never
///    comes.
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
    let mut line = Line::default();
    // `command` pings on its own while it waits. This beat covers the wait
    // for the next line, and starts again after each command.
    let mut beat = tokio::time::interval_at(Instant::now() + PING_INTERVAL, PING_INTERVAL);
    beat.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        // A tick drops the read in the middle: what it read stays in `line`.
        let more = tokio::select! {
            more = line.read(&mut input) => more.map_err(|error| error.to_string())?,
            _ = beat.tick() => {
                keep_alive(client).await?;
                continue;
            }
        };
        if !more {
            return Ok(());
        }
        let whole = std::mem::take(&mut line);
        let message = match whole.message() {
            Message::Blank => continue,
            Message::TooLarge => {
                write_line(&mut output, TOO_LARGE).await?;
                continue;
            }
            Message::Send(message) => message,
        };
        // The part 3 loop carries one line at a time. Card E405 makes the
        // loop above, where a call goes side by side (rule 5).
        if goes_beside(message) {
            pitwall_core::not_built("E405");
        }
        let call = Body::HubCall(pb::HubCall {
            chat_id: chat_id.to_string(),
            message: String::from_utf8_lossy(message).into_owned(),
        });
        let result = client.command(call).await.map_err(crate::tool::text_of)?;
        beat.reset();
        match result.result {
            Some(Outcome::HubReply(reply)) if !reply.reply.is_empty() => {
                write_line(&mut output, &reply.reply).await?;
            }
            Some(Outcome::HubReply(_)) => {}
            Some(Outcome::Error(error)) => return Err(error.message),
            Some(other) => return Err(format!("the engine answered {other:?}")),
            None => return Err("the engine sent a result with nothing in it".to_string()),
        }
    }
}

/// One ping, and its pong. The engine answers at once, so a pong that has
/// not come in two intervals means that the engine is gone (CONTRACTS.md
/// 4.3: the client closes when two pings in a row got no pong).
async fn keep_alive(client: &mut Client) -> Result<(), String> {
    match tokio::time::timeout(PING_INTERVAL * 2, client.ping()).await {
        Ok(Ok(_pong)) => Ok(()),
        Ok(Err(error)) => Err(crate::tool::text_of(error)),
        Err(_) => Err("the engine did not answer a ping".to_string()),
    }
}

/// One line of the input, read in parts.
#[derive(Default)]
struct Line {
    /// The line, with its `\n` once it came. Never more than `HELD_MAX`
    /// bytes: past that, only its last byte and the `\n`.
    bytes: Vec<u8>,
    /// The line went past `HELD_MAX`: it is not sent.
    over: bool,
    /// With `over`: every byte before the one in `bytes` is a space or a tab.
    blank: bool,
}

/// What `run` does with a whole line.
enum Message<'a> {
    /// Rule 2: nothing.
    Blank,
    /// Rule 3: `TOO_LARGE`.
    TooLarge,
    Send(&'a [u8]),
}

impl Line {
    /// Reads up to the end of the line. `false` at the end of the input
    /// with nothing read. A `select!` may drop this future at its `await`,
    /// which comes before anything is taken from `input`: nothing is lost,
    /// and the next call goes on with the same line.
    async fn read<R: AsyncBufRead + Unpin>(&mut self, input: &mut R) -> std::io::Result<bool> {
        loop {
            let available = input.fill_buf().await?;
            if available.is_empty() {
                // The last line of the input can have no `\n`.
                return Ok(!self.bytes.is_empty());
            }
            let (part, ended) = match available.iter().position(|byte| *byte == b'\n') {
                Some(end) => (&available[..=end], true),
                None => (available, false),
            };
            let taken = part.len();
            self.hold(part);
            input.consume(taken);
            if ended {
                return Ok(true);
            }
        }
    }

    /// Adds a part of the line, which ends at its `\n` if it has one.
    fn hold(&mut self, part: &[u8]) {
        if !self.over && self.bytes.len() + part.len() <= HELD_MAX {
            self.bytes.extend_from_slice(part);
            return;
        }
        // Past the limit the line is not sent, but rule 2 still comes first:
        // a blank line is skipped. Only what decides that stays.
        let (body, ended) = match part.split_last() {
            Some((b'\n', body)) => (body, true),
            _ => (part, false),
        };
        if !self.over {
            let held = std::mem::take(&mut self.bytes);
            self.over = true;
            self.blank = true;
            self.pass(&held);
        }
        self.pass(body);
        if ended {
            self.bytes.push(b'\n');
        }
    }

    /// Past the limit: keeps whether all the bytes but the last one are
    /// spaces or tabs, and the last one, since a `\r` there is part of the
    /// line end.
    fn pass(&mut self, bytes: &[u8]) {
        if let Some((&last, before)) = bytes.split_last() {
            self.blank = self.blank && self.bytes.iter().chain(before).all(|byte| matches!(byte, b' ' | b'\t'));
            self.bytes.clear();
            self.bytes.push(last);
        }
    }

    fn message(&self) -> Message<'_> {
        match line_of(&self.bytes) {
            None if !self.over || self.blank => Message::Blank,
            Some(message) if !self.over && message.len() <= HUB_MESSAGE_MAX_BYTES => Message::Send(message),
            _ => Message::TooLarge,
        }
    }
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

    /// What `run` does with each line of `input`, read in parts of at most
    /// `part` bytes: "blank", "too large", or the message.
    async fn lines_of(input: &[u8], part: usize) -> Vec<String> {
        let mut input = tokio::io::BufReader::with_capacity(part, input);
        let mut seen = Vec::new();
        let mut line = Line::default();
        while line.read(&mut input).await.expect("a read of memory") {
            assert!(line.bytes.len() <= HELD_MAX, "{} bytes held", line.bytes.len());
            seen.push(match std::mem::take(&mut line).message() {
                Message::Blank => "blank".to_string(),
                Message::TooLarge => "too large".to_string(),
                Message::Send(message) => String::from_utf8_lossy(message).into_owned(),
            });
        }
        seen
    }

    #[tokio::test]
    async fn lead_a_line_past_the_limit_is_not_held_and_the_next_one_is_sent() {
        // Review finding 16.
        let mut input = vec![b'x'; HELD_MAX * 4];
        input.extend_from_slice(b"\n{}\n");
        for part in [1000, HELD_MAX, input.len()] {
            assert_eq!(lines_of(&input, part).await, ["too large", "{}"], "parts of {part}");
        }
        // Also when the input ends with no line end.
        assert_eq!(lines_of(&input[..HELD_MAX * 4], 1000).await, ["too large"]);
    }

    #[tokio::test]
    async fn lead_the_limit_counts_the_message_without_its_line_end() {
        // Review finding 16: holding less must not move the limit.
        let fits = "a".repeat(HUB_MESSAGE_MAX_BYTES);
        for part in [1000, 7, HELD_MAX] {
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
        let spaces = " \t".repeat(HELD_MAX);
        for part in [1000, 7, HELD_MAX] {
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

    #[test]
    fn e40_the_too_large_line_is_a_json_rpc_error() {
        let value: serde_json::Value = serde_json::from_str(TOO_LARGE).expect("valid JSON");
        assert_eq!(value["jsonrpc"], "2.0");
        assert_eq!(value["id"], serde_json::Value::Null);
        assert_eq!(value["error"]["code"], -32600);
        assert_eq!(value["error"]["message"], "message too large");
    }
}
