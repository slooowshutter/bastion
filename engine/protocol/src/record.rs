//! Card E1. Records on the local socket. CONTRACTS.md section 2.3.
//!
//! A byte stream has no message borders, so each frame travels as one record:
//! a `u32` little-endian length, then that many bytes of frame. The length is
//! 1 to `MAX_MESSAGE_FRAME`.

use crate::frame::FrameError;

/// Length of the prefix of a record.
pub const RECORD_PREFIX_LEN: usize = 4;

/// Appends one record to `out`: the length of `frame`, then `frame`.
/// `Empty` for 0 bytes, `TooLarge` for more than `MAX_MESSAGE_FRAME` bytes.
/// `out` is then unchanged.
pub fn encode_record(frame: &[u8], out: &mut Vec<u8>) -> Result<(), FrameError> {
    let _ = (frame, out);
    crate::not_built("E1")
}

/// Looks at the start of `buf`.
///
/// - `Ok(None)`: `buf` does not hold a whole record yet. Read more bytes.
/// - `Ok(Some((frame, used)))`: `frame` is the first record without its
///   prefix, and `used` is the number of bytes of `buf` that it took.
/// - `Err(Empty)`: the length is 0. `Err(TooLarge)`: the length is over
///   `MAX_MESSAGE_FRAME`. Both are known after 4 bytes, before the frame is
///   read. The connection must then close.
pub fn decode_record(buf: &[u8]) -> Result<Option<(&[u8], usize)>, FrameError> {
    let _ = buf;
    crate::not_built("E1")
}
