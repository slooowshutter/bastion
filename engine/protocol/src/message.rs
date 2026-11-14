//! Card E2. Typed frames: the frame codec of E1 plus the generated types.

use prost::Message as _;

use crate::frame::{self, FLAG_INPUT, Frame, FrameError, TerminalHeader};
use crate::pb;

#[derive(Debug, thiserror::Error)]
pub enum DecodeError {
    #[error(transparent)]
    Frame(#[from] FrameError),
    #[error("bad protobuf: {0}")]
    Proto(#[from] prost::DecodeError),
    /// The `body` oneof of the envelope is not set.
    #[error("message with no body")]
    NoBody,
    /// A terminal frame that this side must not get: an input frame at a
    /// client, or a frame with no `FLAG_INPUT` at a host.
    #[error("terminal frame in the wrong direction")]
    WrongDirection,
}

// A decoded frame lives for one step of a loop. A box for each message would
// cost more than the bytes that it saves.
#[allow(clippy::large_enum_variant)]
/// What a host reads from a client.
#[derive(Debug, PartialEq)]
pub enum ClientFrame<'a> {
    Message(pb::ClientMessage),
    /// A terminal frame with `FLAG_INPUT`.
    Input {
        header: TerminalHeader,
        payload: &'a [u8],
    },
}

// A decoded frame lives for one step of a loop. A box for each message would
// cost more than the bytes that it saves.
#[allow(clippy::large_enum_variant)]
/// What a client reads from a host.
#[derive(Debug, PartialEq)]
pub enum HostFrame<'a> {
    Message(pb::HostMessage),
    /// A terminal frame without `FLAG_INPUT`. `FLAG_SNAPSHOT` can be set.
    Output {
        header: TerminalHeader,
        payload: &'a [u8],
    },
}

/// Makes the message frame of `message`. `TooLarge` over `MAX_MESSAGE_FRAME`.
pub fn encode_client(message: &pb::ClientMessage) -> Result<Vec<u8>, FrameError> {
    let mut out = Vec::new();
    frame::encode_message(&message.encode_to_vec(), &mut out)?;
    Ok(out)
}

/// Makes the message frame of `message`. `TooLarge` over `MAX_MESSAGE_FRAME`.
pub fn encode_host(message: &pb::HostMessage) -> Result<Vec<u8>, FrameError> {
    let mut out = Vec::new();
    frame::encode_message(&message.encode_to_vec(), &mut out)?;
    Ok(out)
}

/// Reads a frame that a client sent. An unknown protobuf field is skipped.
/// An unknown enum number is kept as its number.
pub fn decode_client(frame: &[u8]) -> Result<ClientFrame<'_>, DecodeError> {
    match frame::decode(frame)? {
        Frame::Message(body) => {
            let message = pb::ClientMessage::decode(body)?;
            if message.body.is_none() {
                return Err(DecodeError::NoBody);
            }
            Ok(ClientFrame::Message(message))
        }
        Frame::Terminal { header, payload } => {
            if header.flags & FLAG_INPUT == 0 {
                return Err(DecodeError::WrongDirection);
            }
            Ok(ClientFrame::Input { header, payload })
        }
    }
}

/// Reads a frame that a host sent. An unknown protobuf field is skipped.
/// An unknown enum number is kept as its number.
pub fn decode_host(frame: &[u8]) -> Result<HostFrame<'_>, DecodeError> {
    match frame::decode(frame)? {
        Frame::Message(body) => {
            let message = pb::HostMessage::decode(body)?;
            if message.body.is_none() {
                return Err(DecodeError::NoBody);
            }
            Ok(HostFrame::Message(message))
        }
        Frame::Terminal { header, payload } => {
            if header.flags & FLAG_INPUT != 0 {
                return Err(DecodeError::WrongDirection);
            }
            Ok(HostFrame::Output { header, payload })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::frame::{FLAG_SNAPSHOT, MAX_MESSAGE_FRAME};

    #[test]
    fn e02_client_message_round_trip() {
        let message = pb::ClientMessage {
            body: Some(pb::client_message::Body::Ping(pb::Ping { nonce: 99 })),
        };
        let frame = encode_client(&message).expect("encodes");
        match decode_client(&frame).expect("decodes") {
            ClientFrame::Message(got) => assert_eq!(got, message),
            other => panic!("not a message: {other:?}"),
        }
    }

    #[test]
    fn e02_an_empty_client_envelope_is_no_body() {
        assert!(matches!(decode_client(&[0x01]), Err(DecodeError::NoBody)));
    }

    #[test]
    fn e02_snapshot_output_has_no_input_flag() {
        let header = TerminalHeader {
            flags: FLAG_SNAPSHOT,
            stream: 4,
            epoch: 1,
            offset: 0,
        };
        let mut frame = Vec::new();
        frame::encode_terminal(header, b"snap", &mut frame).expect("encodes");
        match decode_host(&frame).expect("decodes") {
            HostFrame::Output { header: got, payload } => {
                assert_eq!(got, header);
                assert_eq!(payload, b"snap");
            }
            other => panic!("not output: {other:?}"),
        }
        assert!(matches!(decode_client(&frame), Err(DecodeError::WrongDirection)));
    }

    #[test]
    fn e02_a_client_message_over_the_limit_is_refused() {
        let big = pb::ClientMessage {
            body: Some(pb::client_message::Body::Hello(pb::Hello {
                protocol: 1,
                build: String::new(),
                device_id: String::new(),
                token: "t".repeat(MAX_MESSAGE_FRAME),
                session_id: String::new(),
                resume: Vec::new(),
                ..Default::default()
            })),
        };
        assert!(matches!(encode_client(&big), Err(FrameError::TooLarge { .. })));
    }
}
