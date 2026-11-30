//! Card E12. `bastion frames --json`: a frame as JSON, for people and
//! agents. This is the only JSON mapper of the product
//! (ARCHITECTURE.md section 5.1). CONTRACTS.md section 2.4 fixes the form.

use bastion_protocol::frame::{self, FLAG_INPUT};
use prost_reflect::{DescriptorPool, DynamicMessage};

/// Who sent a frame. A message frame does not say it itself.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    /// A client sent it: the body is a `ClientMessage`.
    Client,
    /// A host sent it: the body is a `HostMessage`.
    Host,
}

impl Direction {
    fn name(self) -> &'static str {
        match self {
            Direction::Client => "client",
            Direction::Host => "host",
        }
    }

    fn message_name(self) -> &'static str {
        match self {
            Direction::Client => "bastion.v1.ClientMessage",
            Direction::Host => "bastion.v1.HostMessage",
        }
    }
}

/// Turns one frame into one line of JSON, with no line break inside.
///
/// A message frame:
/// `{"kind":"message","direction":"client","message":{...}}`. The message is
/// the proto3 JSON form of the envelope, made with `prost-reflect` and its
/// default options from `bastion_protocol::FILE_DESCRIPTOR_SET`.
///
/// A terminal frame:
/// `{"kind":"terminal","flags":1,"stream":3,"epoch":2,"offset":"0","payload_len":5,"payload":"aGVsbG8="}`.
/// `offset` is a string of decimal digits and `payload` is standard base64
/// with padding.
///
/// The error text names what is wrong with the frame.
pub fn frame_to_json(frame: &[u8], direction: Direction) -> Result<String, String> {
    match frame::decode(frame).map_err(|error| error.to_string())? {
        frame::Frame::Message(body) => message_to_json(body, direction),
        frame::Frame::Terminal { header, payload } => {
            terminal_direction(header.flags, direction)?;
            Ok(terminal_to_json(header, payload))
        }
    }
}

/// The proto3 JSON form of an envelope, wrapped with its kind and direction.
fn message_to_json(body: &[u8], direction: Direction) -> Result<String, String> {
    let pool = DescriptorPool::decode(bastion_protocol::FILE_DESCRIPTOR_SET)
        .map_err(|error| format!("the schema of the protocol cannot be read: {error}"))?;
    let descriptor = pool
        .get_message_by_name(direction.message_name())
        .ok_or_else(|| format!("the schema holds no message {}", direction.message_name()))?;
    let message = DynamicMessage::decode(descriptor, body).map_err(|error| error.to_string())?;
    let value = serde_json::to_value(&message).map_err(|error| error.to_string())?;
    if value.as_object().is_none_or(|fields| fields.is_empty()) {
        return Err("the envelope has no body".to_string());
    }
    let document = serde_json::json!({
        "kind": "message",
        "direction": direction.name(),
        "message": value,
    });
    serde_json::to_string(&document).map_err(|error| error.to_string())
}

/// The direction of a terminal frame is fixed by its input flag. A frame in
/// the wrong direction is an error (CONTRACTS.md section 2.4).
fn terminal_direction(flags: u8, direction: Direction) -> Result<(), String> {
    let input = flags & FLAG_INPUT != 0;
    match direction {
        Direction::Client if !input => Err("a terminal frame of a client must be input".to_string()),
        Direction::Host if input => Err("a terminal frame of a host must not be input".to_string()),
        _ => Ok(()),
    }
}

/// One terminal frame as JSON. `offset` is a string of digits, the payload is
/// standard base64 with padding.
fn terminal_to_json(header: frame::TerminalHeader, payload: &[u8]) -> String {
    let document = serde_json::json!({
        "kind": "terminal",
        "flags": header.flags,
        "stream": header.stream,
        "epoch": header.epoch,
        "offset": header.offset.to_string(),
        "payload_len": payload.len(),
        "payload": base64(payload),
    });
    serde_json::to_string(&document).unwrap_or_else(|_| "{}".to_string())
}

/// Standard base64 of `bytes`, with `=` padding. The one encoder of the tool.
fn base64(bytes: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b0 = chunk[0];
        let b1 = *chunk.get(1).unwrap_or(&0);
        let b2 = *chunk.get(2).unwrap_or(&0);
        out.push(ALPHABET[(b0 >> 2) as usize] as char);
        out.push(ALPHABET[(((b0 & 0x03) << 4) | (b1 >> 4)) as usize] as char);
        if chunk.len() > 1 {
            out.push(ALPHABET[(((b1 & 0x0f) << 2) | (b2 >> 6)) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(ALPHABET[(b2 & 0x3f) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e12_base64_of_zero_one_two_and_three_bytes() {
        assert_eq!(base64(&[]), "");
        assert_eq!(base64(&[0]), "AA==");
        assert_eq!(base64(&[0, 0]), "AAA=");
        assert_eq!(base64(&[0, 0, 0]), "AAAA");
        assert_eq!(base64(b"hello"), "aGVsbG8=");
        assert_eq!(base64(b"ls -la\r\n"), "bHMgLWxhDQo=");
        assert_eq!(base64(&[0xff, 0xfe, 0xfd]), "//79");
    }

    #[test]
    fn e12_a_terminal_frame_of_the_wrong_direction_is_an_error() {
        // An input frame at a host, and output at a client.
        let mut input = vec![frame::KIND_TERMINAL, FLAG_INPUT, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        input.push(b'x');
        assert!(frame_to_json(&input, Direction::Host).is_err());
        let mut output = vec![frame::KIND_TERMINAL, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        output.push(b'x');
        assert!(frame_to_json(&output, Direction::Client).is_err());
    }
}
