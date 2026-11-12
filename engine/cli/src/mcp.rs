//! Card E40. `pitwall mcp --chat <chat_id>`: the program that an agent
//! starts as a stdio MCP server. It only carries lines between the agent
//! and the tool hub of the engine (CONTRACTS-3.md section 16.1).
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
/// back (section 16.1). One call at a time, in the order of the lines.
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
///    flushes, and goes on with the next line.
/// 4. A line that is not UTF-8 is sent with each bad sequence replaced by
///    U+FFFD (`String::from_utf8_lossy`): the hub then answers it.
/// 5. Every other line is sent as it is, as the command
///    `hub_call { chat_id, message }` (`pb::command::Body::HubCall`) with
///    `client.command`, and `run` waits for its result:
///    - `hub_reply` with a `reply` that is not empty: `run` writes `reply`
///      and `\n` to `output`, and flushes. The agent waits for that line.
///    - `hub_reply` with an empty `reply` (a notification): nothing is
///      written.
///    - `error`: `run` ends with `Err` of the message of that error.
///    - Any other result, or none: `run` ends with `Err` that says what
///      came.
///    - An error of `client.command` (the engine closed the connection):
///      `run` ends with `Err` of `crate::tool::text_of` of that error.
///
/// At the end of `input`: `Ok(())`. An error of a read of `input` or of a
/// write to `output` ends `run` with `Err` that holds the text of that
/// error.
///
/// `run` writes nothing else to `output`: no log, no banner. It does not
/// read the messages: the hub answers a line that is not JSON.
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
