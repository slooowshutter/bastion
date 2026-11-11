//! Card E1. Records on the local socket. CONTRACTS.md section 2.3.
//!
//! A byte stream has no message borders, so each frame travels as one record:
//! a `u32` little-endian length, then that many bytes of frame. The length is
//! 1 to `MAX_MESSAGE_FRAME`.

use crate::frame::{FrameError, MAX_MESSAGE_FRAME};

/// Length of the prefix of a record.
pub const RECORD_PREFIX_LEN: usize = 4;

/// Appends one record to `out`: the length of `frame`, then `frame`.
/// `Empty` for 0 bytes, `TooLarge` for more than `MAX_MESSAGE_FRAME` bytes.
/// `out` is then unchanged.
pub fn encode_record(frame: &[u8], out: &mut Vec<u8>) -> Result<(), FrameError> {
    if frame.is_empty() {
        return Err(FrameError::Empty);
    }
    if frame.len() > MAX_MESSAGE_FRAME {
        return Err(FrameError::TooLarge {
            len: frame.len(),
            max: MAX_MESSAGE_FRAME,
        });
    }
    out.extend_from_slice(&(frame.len() as u32).to_le_bytes());
    out.extend_from_slice(frame);
    Ok(())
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
    if buf.len() < RECORD_PREFIX_LEN {
        return Ok(None);
    }
    let len = u32::from_le_bytes([buf[0], buf[1], buf[2], buf[3]]);
    if len == 0 {
        return Err(FrameError::Empty);
    }
    if len as usize > MAX_MESSAGE_FRAME {
        return Err(FrameError::TooLarge {
            len: len as usize,
            max: MAX_MESSAGE_FRAME,
        });
    }
    let end = RECORD_PREFIX_LEN + len as usize;
    if buf.len() < end {
        return Ok(None);
    }
    Ok(Some((&buf[RECORD_PREFIX_LEN..end], end)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e01_decode_record_needs_the_whole_prefix() {
        assert_eq!(decode_record(&[]), Ok(None));
        assert_eq!(decode_record(&[1]), Ok(None));
        assert_eq!(decode_record(&[1, 0]), Ok(None));
        assert_eq!(decode_record(&[1, 0, 0]), Ok(None));
    }

    #[test]
    fn e01_record_prefix_is_little_endian() {
        let mut out = Vec::new();
        encode_record(&[9, 8, 7, 6], &mut out).expect("encodes");
        assert_eq!(out, [4, 0, 0, 0, 9, 8, 7, 6]);
        assert_eq!(decode_record(&out), Ok(Some((&[9, 8, 7, 6][..], 8))));
    }

    #[test]
    fn e01_decode_record_takes_only_the_first_record() {
        let mut stream = Vec::new();
        encode_record(&[1, 2], &mut stream).expect("encodes");
        encode_record(&[3, 4, 5], &mut stream).expect("encodes");
        let (frame, used) = decode_record(&stream).expect("no error").expect("a record");
        assert_eq!(frame, &[1, 2]);
        assert_eq!(used, RECORD_PREFIX_LEN + 2);
    }

    #[test]
    fn e01_encode_record_refuses_and_leaves_out() {
        let mut out = b"keep".to_vec();
        assert_eq!(encode_record(&[], &mut out), Err(FrameError::Empty));
        assert_eq!(out, b"keep");
    }

    #[test]
    fn e01_zero_length_prefix_is_empty_before_the_frame() {
        assert_eq!(decode_record(&[0, 0, 0, 0]), Err(FrameError::Empty));
    }
}
