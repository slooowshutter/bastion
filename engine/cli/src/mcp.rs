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

use pitwall_core::limits::HUB_MESSAGE_MAX_BYTES;
use pitwall_net::client::Client;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncWrite, AsyncWriteExt};

/// The line that `run` writes for a line of its input that it does not
/// send to the engine because it is above `HUB_MESSAGE_MAX_BYTES`.
const TOO_LARGE: &str = r#"{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"message too large"}}"#;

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
    loop {
        raw.clear();
        let read = input.read_until(b'\n', &mut raw).await.map_err(|error| error.to_string())?;
        if read == 0 {
            return Ok(());
        }
        let Some(message) = line_of(&raw) else {
            continue;
        };
        if message.len() > HUB_MESSAGE_MAX_BYTES {
            write_line(&mut output, TOO_LARGE).await?;
            continue;
        }
        // The part 3 loop carries one line at a time. Card E405 makes the
        // loop above, where a call goes side by side (rule 5).
        if goes_beside(message) {
            pitwall_core::not_built("E405");
        }
        let call = Body::HubCall(pb::HubCall {
            chat_id: chat_id.to_string(),
            message: String::from_utf8_lossy(message).into_owned(),
        });
        match client.command(call).await.map_err(crate::tool::text_of)?.result {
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

    #[test]
    fn e40_the_too_large_line_is_a_json_rpc_error() {
        let value: serde_json::Value = serde_json::from_str(TOO_LARGE).expect("valid JSON");
        assert_eq!(value["jsonrpc"], "2.0");
        assert_eq!(value["id"], serde_json::Value::Null);
        assert_eq!(value["error"]["code"], -32600);
        assert_eq!(value["error"]["message"], "message too large");
    }
}
