//! Card E1. The frame codec. CONTRACTS.md section 2 is the contract.
//!
//! A frame is one WebSocket binary message, or one record on the local
//! socket (`record.rs`). Its first byte is the kind.
//!
//! ```text
//! message frame:   0x01, then the protobuf bytes of ClientMessage or HostMessage
//! terminal frame:  16-byte header, then 1 to 65,520 payload bytes
//!
//! terminal header, all numbers little-endian:
//!   byte 0      kind    0x02
//!   byte 1      flags   bit 0 FLAG_INPUT, bit 1 FLAG_SNAPSHOT, other bits ignored
//!   bytes 2-3   stream  u16, the handle of the subscription
//!   bytes 4-7   epoch   u32
//!   bytes 8-15  offset  u64
//! ```
//!
//! The read path borrows: `decode` never copies the payload.

/// Length of the terminal header.
pub const HEADER_LEN: usize = 16;
/// Largest terminal frame, header included (64 KiB).
pub const MAX_TERMINAL_FRAME: usize = 65_536;
/// Largest payload of a terminal frame.
pub const MAX_TERMINAL_PAYLOAD: usize = MAX_TERMINAL_FRAME - HEADER_LEN;
/// Largest message frame, kind byte included (1 MiB).
pub const MAX_MESSAGE_FRAME: usize = 1_048_576;

/// Kind byte of a message frame.
pub const KIND_MESSAGE: u8 = 0x01;
/// Kind byte of a terminal frame.
pub const KIND_TERMINAL: u8 = 0x02;

/// Flag: the payload is input, from a client to a host. `offset` is 0.
pub const FLAG_INPUT: u8 = 0x01;
/// Flag: the payload is a part of a snapshot. `offset` counts from the start
/// of the snapshot.
pub const FLAG_SNAPSHOT: u8 = 0x02;

/// The header of a terminal frame, without the kind byte.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TerminalHeader {
    /// All 8 bits as they are on the wire. Unknown bits are kept.
    pub flags: u8,
    pub stream: u16,
    pub epoch: u32,
    pub offset: u64,
}

/// One decoded frame. The slices point into the buffer given to `decode`.
#[derive(Debug, PartialEq, Eq)]
pub enum Frame<'a> {
    /// The protobuf bytes, without the kind byte. Can be empty.
    Message(&'a [u8]),
    Terminal {
        header: TerminalHeader,
        payload: &'a [u8],
    },
}

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum FrameError {
    #[error("empty frame")]
    Empty,
    #[error("unknown frame kind {0:#04x}")]
    UnknownKind(u8),
    #[error("terminal frame shorter than its header")]
    TooShort,
    #[error("terminal frame with no payload")]
    EmptyPayload,
    #[error("frame of {len} bytes is over the limit of {max}")]
    TooLarge { len: usize, max: usize },
}

/// Reads one frame.
///
/// Errors, checked in this order: `Empty` (0 bytes), `UnknownKind`, then for a
/// message frame `TooLarge` (more than `MAX_MESSAGE_FRAME` bytes), and for a
/// terminal frame `TooLarge` (more than `MAX_TERMINAL_FRAME` bytes),
/// `TooShort` (fewer than 16 bytes) and `EmptyPayload` (exactly 16 bytes).
pub fn decode(frame: &[u8]) -> Result<Frame<'_>, FrameError> {
    let _ = frame;
    crate::not_built("E1")
}

/// Appends a message frame to `out`: the kind byte, then `body`.
/// `TooLarge` when the frame would pass `MAX_MESSAGE_FRAME`. `out` is then
/// unchanged.
pub fn encode_message(body: &[u8], out: &mut Vec<u8>) -> Result<(), FrameError> {
    let _ = (body, out);
    crate::not_built("E1")
}

/// Appends a terminal frame to `out`: the header, then `payload`.
/// `EmptyPayload` for 0 bytes, `TooLarge` for more than
/// `MAX_TERMINAL_PAYLOAD` bytes. `out` is then unchanged.
pub fn encode_terminal(
    header: TerminalHeader,
    payload: &[u8],
    out: &mut Vec<u8>,
) -> Result<(), FrameError> {
    let _ = (header, payload, out);
    crate::not_built("E1")
}
