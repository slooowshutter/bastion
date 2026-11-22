//! Card E1001. `pitwall voice key --agent <agent_id>` and `pitwall voice off`
//! (CONTRACTS-10.md section 4).
//!
//! The API key of ElevenLabs comes on stdin, never on the command line,
//! which other users of the host can see. It never goes to a log, an
//! argument or an error text. Each function prints nothing; an error is the
//! text that `bin/pitwall.rs` prints as "pitwall: <text>".

use std::io::BufRead;
use std::os::fd::AsFd;

use pitwall_core::limits::MAX_MESSAGE_FRAME;
use pitwall_net::client::Client;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use rustix::termios::{self, LocalModes, OptionalActions};

use crate::tool;

/// The error of an empty stdin: an empty key would turn voice off.
pub const NO_KEY: &str = "no key came on stdin. Pipe the ElevenLabs API key in, or run: pitwall voice off";

/// `pitwall voice key --agent <agent_id>`: sends `set_voice_key { api_key,
/// agent_id }`. The engine checks both, and its error is the error.
pub async fn voice_key(client: &mut Client, agent_id: &str, api_key: String) -> Result<(), String> {
    tool::command(
        client,
        Body::SetVoiceKey(pb::SetVoiceKey {
            api_key,
            agent_id: agent_id.to_string(),
        }),
    )
    .await?;
    Ok(())
}

/// `pitwall voice off`: sends `set_voice_key` with an empty key, and the
/// engine removes the voice file.
pub async fn voice_off(client: &mut Client) -> Result<(), String> {
    tool::command(client, Body::SetVoiceKey(pb::SetVoiceKey::default())).await?;
    Ok(())
}

/// The key of `pitwall voice key`, from stdin. Blocking: run it before the
/// connection, or off the async threads. On a terminal it asks on stderr
/// and turns the echo off while the key is typed, so the key is not on the
/// screen; the echo comes back in every case.
pub fn key_from_stdin() -> Result<String, String> {
    let stdin = std::io::stdin();
    let Ok(saved) = termios::tcgetattr(stdin.as_fd()) else {
        // Not a terminal: a pipe or a file.
        return read_key(stdin.lock());
    };
    eprint!("ElevenLabs API key (not shown): ");
    let mut quiet = saved.clone();
    quiet.local_modes.remove(LocalModes::ECHO);
    termios::tcsetattr(stdin.as_fd(), OptionalActions::Now, &quiet).map_err(|error| format!("stdin: {error}"))?;
    let key = read_key(stdin.lock());
    let restored = termios::tcsetattr(stdin.as_fd(), OptionalActions::Now, &saved);
    eprintln!();
    restored.map_err(|error| format!("stdin: {error}"))?;
    key
}

/// The first line of `input`, trimmed: the key. At most one frame is read.
/// Empty: `NO_KEY`. No error holds a byte of what was read.
pub fn read_key(input: impl BufRead) -> Result<String, String> {
    let limit = u64::try_from(MAX_MESSAGE_FRAME).unwrap_or(u64::MAX);
    let mut line = Vec::new();
    input
        .take(limit)
        .read_until(b'\n', &mut line)
        .map_err(|error| format!("stdin: {error}"))?;
    let text = String::from_utf8(line).map_err(|_| "the key on stdin is not UTF-8".to_string())?;
    let key = text.trim();
    if key.is_empty() {
        return Err(NO_KEY.to_string());
    }
    Ok(key.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e1001_the_key_is_the_first_line_trimmed() {
        assert_eq!(read_key(&b"  test-key \nsecond line\n"[..]), Ok("test-key".to_string()));
        assert_eq!(read_key(&b"test-key"[..]), Ok("test-key".to_string()));
        assert_eq!(read_key(&b""[..]), Err(NO_KEY.to_string()));
        assert_eq!(read_key(&b"   \n"[..]), Err(NO_KEY.to_string()));
        assert!(read_key(&[0xff, 0xfe, b'\n'][..]).is_err());
    }
}
