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

// The stub does not use its arguments. Card E40 removes this line, and the
// `dead_code` line of the constant below.
#![allow(unused_variables)]

use pitwall_core::not_built;
use pitwall_net::client::Client;
use tokio::io::{AsyncBufRead, AsyncWrite};

/// The line that `run` writes for a line of its input that it does not
/// send to the engine because it is above `HUB_MESSAGE_MAX_BYTES`.
#[allow(dead_code)]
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
    not_built("E40")
}
