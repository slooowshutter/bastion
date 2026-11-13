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
    let kind = match frame.first() {
        Some(kind) => *kind,
        None => return Err(FrameError::Empty),
    };
    match kind {
        KIND_MESSAGE => {
            if frame.len() > MAX_MESSAGE_FRAME {
                return Err(FrameError::TooLarge {
                    len: frame.len(),
                    max: MAX_MESSAGE_FRAME,
                });
            }
            Ok(Frame::Message(&frame[1..]))
        }
        KIND_TERMINAL => {
            if frame.len() > MAX_TERMINAL_FRAME {
                return Err(FrameError::TooLarge {
                    len: frame.len(),
                    max: MAX_TERMINAL_FRAME,
                });
            }
            if frame.len() < HEADER_LEN {
                return Err(FrameError::TooShort);
            }
            if frame.len() == HEADER_LEN {
                return Err(FrameError::EmptyPayload);
            }
            let header = TerminalHeader {
                flags: frame[1],
                stream: u16::from_le_bytes([frame[2], frame[3]]),
                epoch: u32::from_le_bytes([frame[4], frame[5], frame[6], frame[7]]),
                offset: u64::from_le_bytes([frame[8], frame[9], frame[10], frame[11], frame[12], frame[13], frame[14], frame[15]]),
            };
            Ok(Frame::Terminal {
                header,
                payload: &frame[HEADER_LEN..],
            })
        }
        other => Err(FrameError::UnknownKind(other)),
    }
}

/// Appends a message frame to `out`: the kind byte, then `body`.
/// `TooLarge` when the frame would pass `MAX_MESSAGE_FRAME`. `out` is then
/// unchanged.
pub fn encode_message(body: &[u8], out: &mut Vec<u8>) -> Result<(), FrameError> {
    let len = 1 + body.len();
    if len > MAX_MESSAGE_FRAME {
        return Err(FrameError::TooLarge {
            len,
            max: MAX_MESSAGE_FRAME,
        });
    }
    out.push(KIND_MESSAGE);
    out.extend_from_slice(body);
    Ok(())
}

/// Appends a terminal frame to `out`: the header, then `payload`.
/// `EmptyPayload` for 0 bytes, `TooLarge` for more than
/// `MAX_TERMINAL_PAYLOAD` bytes. `out` is then unchanged.
pub fn encode_terminal(header: TerminalHeader, payload: &[u8], out: &mut Vec<u8>) -> Result<(), FrameError> {
    if payload.is_empty() {
        return Err(FrameError::EmptyPayload);
    }
    let len = HEADER_LEN + payload.len();
    if payload.len() > MAX_TERMINAL_PAYLOAD {
        return Err(FrameError::TooLarge {
            len,
            max: MAX_TERMINAL_FRAME,
        });
    }
    out.push(KIND_TERMINAL);
    out.push(header.flags);
    out.extend_from_slice(&header.stream.to_le_bytes());
    out.extend_from_slice(&header.epoch.to_le_bytes());
    out.extend_from_slice(&header.offset.to_le_bytes());
    out.extend_from_slice(payload);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn header(flags: u8) -> TerminalHeader {
        TerminalHeader {
            flags,
            stream: 7,
            epoch: 3,
            offset: 1_000,
        }
    }

    #[test]
    fn e01_decode_reports_the_first_bad_thing() {
        assert_eq!(decode(&[]), Err(FrameError::Empty));
        assert_eq!(decode(&[0xff]), Err(FrameError::UnknownKind(0xff)));
        let mut terminal = vec![KIND_TERMINAL; HEADER_LEN];
        assert_eq!(decode(&terminal), Err(FrameError::EmptyPayload));
        terminal.pop();
        assert_eq!(decode(&terminal), Err(FrameError::TooShort));
    }

    #[test]
    fn e01_message_frame_keeps_all_body_bytes() {
        let mut out = Vec::new();
        encode_message(&[0, 1, 2, 3, 4], &mut out).expect("encodes");
        assert_eq!(out, [KIND_MESSAGE, 0, 1, 2, 3, 4]);
        assert_eq!(decode(&out), Ok(Frame::Message(&[0, 1, 2, 3, 4])));
    }

    #[test]
    fn e01_unknown_flag_bits_survive_a_round_trip() {
        let header = header(0b1111_1111);
        let mut out = Vec::new();
        encode_terminal(header, b"body", &mut out).expect("encodes");
        match decode(&out).expect("decodes") {
            Frame::Terminal { header: got, payload } => {
                assert_eq!(got, header);
                assert_eq!(payload, b"body");
            }
            other => panic!("not a terminal frame: {other:?}"),
        }
    }

    #[test]
    fn e01_encoders_append_and_never_clear() {
        let mut out = b"pre".to_vec();
        encode_message(b"x", &mut out).expect("encodes");
        encode_message(b"y", &mut out).expect("encodes");
        assert_eq!(out, [b'p', b'r', b'e', KIND_MESSAGE, b'x', KIND_MESSAGE, b'y']);
    }

    #[test]
    fn e01_refused_terminal_encode_leaves_out_untouched() {
        let mut out = b"keep".to_vec();
        assert_eq!(encode_terminal(header(0), &[], &mut out), Err(FrameError::EmptyPayload));
        assert_eq!(out, b"keep");
    }

    #[test]
    fn e01_largest_terminal_payload_is_valid() {
        let payload = vec![9u8; MAX_TERMINAL_PAYLOAD];
        let mut out = Vec::new();
        encode_terminal(header(FLAG_INPUT), &payload, &mut out).expect("the largest payload");
        assert_eq!(out.len(), MAX_TERMINAL_FRAME);
        assert_eq!(
            decode(&out),
            Ok(Frame::Terminal {
                header: header(FLAG_INPUT),
                payload: &payload
            })
        );
    }
}
