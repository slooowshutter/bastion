//! Card E2. Typed frames: the frame codec of E1 plus the generated types.

use crate::frame::{FrameError, TerminalHeader};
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
    let _ = message;
    crate::not_built("E2")
}

/// Makes the message frame of `message`. `TooLarge` over `MAX_MESSAGE_FRAME`.
pub fn encode_host(message: &pb::HostMessage) -> Result<Vec<u8>, FrameError> {
    let _ = message;
    crate::not_built("E2")
}

/// Reads a frame that a client sent. An unknown protobuf field is skipped.
/// An unknown enum number is kept as its number.
pub fn decode_client(frame: &[u8]) -> Result<ClientFrame<'_>, DecodeError> {
    let _ = frame;
    crate::not_built("E2")
}

/// Reads a frame that a host sent. An unknown protobuf field is skipped.
/// An unknown enum number is kept as its number.
pub fn decode_host(frame: &[u8]) -> Result<HostFrame<'_>, DecodeError> {
    let _ = frame;
    crate::not_built("E2")
}
