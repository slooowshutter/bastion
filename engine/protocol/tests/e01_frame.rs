//! Acceptance tests of card E1: the frame codec and the records.
//! CONTRACTS.md section 2.

mod common;

use common::{Rng, golden, manifest};
use pitwall_protocol::frame::{
    FLAG_INPUT, FLAG_SNAPSHOT, Frame, FrameError, HEADER_LEN, KIND_MESSAGE, KIND_TERMINAL,
    MAX_MESSAGE_FRAME, MAX_TERMINAL_FRAME, MAX_TERMINAL_PAYLOAD, TerminalHeader, decode,
    encode_message, encode_terminal,
};
use pitwall_protocol::record::{RECORD_PREFIX_LEN, decode_record, encode_record};

#[test]
fn e01_constants_are_the_contract() {
    assert_eq!(HEADER_LEN, 16);
    assert_eq!(MAX_TERMINAL_FRAME, 65_536);
    assert_eq!(MAX_TERMINAL_PAYLOAD, 65_520);
    assert_eq!(MAX_MESSAGE_FRAME, 1_048_576);
    assert_eq!((KIND_MESSAGE, KIND_TERMINAL), (0x01, 0x02));
    assert_eq!((FLAG_INPUT, FLAG_SNAPSHOT), (0x01, 0x02));
    assert_eq!(RECORD_PREFIX_LEN, 4);
}

#[test]
fn e01_golden_frames_decode_and_encode_again() {
    let entries = manifest();
    assert!(
        entries.len() >= 34,
        "the manifest has only {} entries",
        entries.len()
    );
    for entry in entries {
        let file = entry["file"].as_str().expect("file");
        let bytes = golden(file);
        let mut again = Vec::new();
        match decode(&bytes).unwrap_or_else(|e| panic!("{file}: {e}")) {
            Frame::Message(body) => {
                assert_eq!(entry["kind"], "message", "{file}");
                assert_eq!(body, &bytes[1..], "{file}: body");
                encode_message(body, &mut again).unwrap_or_else(|e| panic!("{file}: {e}"));
            }
            Frame::Terminal { header, payload } => {
                assert_eq!(entry["kind"], "terminal", "{file}");
                assert_eq!(
                    u64::from(header.flags),
                    entry["flags"].as_u64().expect("flags"),
                    "{file}: flags"
                );
                assert_eq!(
                    u64::from(header.stream),
                    entry["stream"].as_u64().expect("stream"),
                    "{file}: stream"
                );
                assert_eq!(
                    u64::from(header.epoch),
                    entry["epoch"].as_u64().expect("epoch"),
                    "{file}: epoch"
                );
                assert_eq!(
                    header.offset.to_string(),
                    entry["offset"].as_str().expect("offset"),
                    "{file}: offset"
                );
                assert_eq!(
                    payload.len() as u64,
                    entry["payload_len"].as_u64().expect("payload_len"),
                    "{file}: payload length"
                );
                assert_eq!(payload, &bytes[HEADER_LEN..], "{file}: payload");
                encode_terminal(header, payload, &mut again)
                    .unwrap_or_else(|e| panic!("{file}: {e}"));
            }
        }
        assert_eq!(again, bytes, "{file}: the encoder wrote other bytes");
    }
}

#[test]
fn e01_decode_borrows_and_does_not_copy() {
    let bytes = golden("term_output_max.bin");
    match decode(&bytes).expect("decodes") {
        Frame::Terminal { payload, .. } => assert!(
            std::ptr::eq(payload.as_ptr(), bytes[HEADER_LEN..].as_ptr()),
            "the payload was copied"
        ),
        other => panic!("not a terminal frame: {other:?}"),
    }
    let bytes = golden("host_welcome.bin");
    match decode(&bytes).expect("decodes") {
        Frame::Message(body) => assert!(
            std::ptr::eq(body.as_ptr(), bytes[1..].as_ptr()),
            "the body was copied"
        ),
        other => panic!("not a message frame: {other:?}"),
    }
}

#[test]
fn e01_header_layout_is_little_endian() {
    let header = TerminalHeader {
        flags: FLAG_SNAPSHOT,
        stream: 0x1234,
        epoch: 0x0506_0708,
        offset: 0x1112_1314_1516_1718,
    };
    let mut out = Vec::new();
    encode_terminal(header, b"z", &mut out).expect("encodes");
    assert_eq!(
        out,
        [
            0x02, 0x02, 0x34, 0x12, 0x08, 0x07, 0x06, 0x05, 0x18, 0x17, 0x16, 0x15, 0x14, 0x13,
            0x12, 0x11, b'z'
        ]
    );
}

#[test]
fn e01_unknown_flag_bits_are_kept() {
    let bytes = golden("term_unknown_flag.bin");
    match decode(&bytes).expect("an unknown flag bit is not an error") {
        Frame::Terminal { header, payload } => {
            assert_eq!(header.flags, 0x84);
            assert_eq!(payload, b"x");
        }
        other => panic!("not a terminal frame: {other:?}"),
    }
}

#[test]
fn e01_decode_errors() {
    assert_eq!(decode(&[]), Err(FrameError::Empty));
    assert_eq!(decode(&[0x00]), Err(FrameError::UnknownKind(0x00)));
    assert_eq!(decode(&[0x03, 1, 2, 3]), Err(FrameError::UnknownKind(0x03)));
    assert_eq!(
        decode(&[KIND_MESSAGE]),
        Ok(Frame::Message(&[])),
        "a message frame with an empty body is valid"
    );

    let mut terminal = vec![KIND_TERMINAL; 15];
    assert_eq!(decode(&terminal), Err(FrameError::TooShort));
    terminal.push(0);
    assert_eq!(decode(&terminal), Err(FrameError::EmptyPayload));
    terminal.push(b'a');
    assert!(decode(&terminal).is_ok());
    assert_eq!(decode(&[KIND_TERMINAL]), Err(FrameError::TooShort));
}

#[test]
fn e01_limits_at_the_edge() {
    let mut message = vec![KIND_MESSAGE; MAX_MESSAGE_FRAME];
    assert!(
        decode(&message).is_ok(),
        "a message frame of exactly 1 MiB is valid"
    );
    message.push(0);
    assert_eq!(
        decode(&message),
        Err(FrameError::TooLarge {
            len: MAX_MESSAGE_FRAME + 1,
            max: MAX_MESSAGE_FRAME
        })
    );

    let mut terminal = vec![0u8; MAX_TERMINAL_FRAME];
    terminal[0] = KIND_TERMINAL;
    assert!(
        decode(&terminal).is_ok(),
        "a terminal frame of exactly 64 KiB is valid"
    );
    terminal.push(0);
    assert_eq!(
        decode(&terminal),
        Err(FrameError::TooLarge {
            len: MAX_TERMINAL_FRAME + 1,
            max: MAX_TERMINAL_FRAME
        })
    );
}

#[test]
fn e01_encode_refuses_and_leaves_out_unchanged() {
    let header = TerminalHeader {
        flags: 0,
        stream: 1,
        epoch: 1,
        offset: 0,
    };
    let mut out = b"keep".to_vec();

    assert_eq!(
        encode_terminal(header, &[], &mut out),
        Err(FrameError::EmptyPayload)
    );
    assert_eq!(
        encode_terminal(header, &vec![0u8; MAX_TERMINAL_PAYLOAD + 1], &mut out),
        Err(FrameError::TooLarge {
            len: MAX_TERMINAL_FRAME + 1,
            max: MAX_TERMINAL_FRAME
        })
    );
    assert_eq!(
        encode_message(&vec![0u8; MAX_MESSAGE_FRAME], &mut out),
        Err(FrameError::TooLarge {
            len: MAX_MESSAGE_FRAME + 1,
            max: MAX_MESSAGE_FRAME
        })
    );
    assert_eq!(out, b"keep", "a refused encode changed the buffer");

    encode_terminal(header, &vec![7u8; MAX_TERMINAL_PAYLOAD], &mut out)
        .expect("the largest payload");
    assert_eq!(
        out.len(),
        4 + MAX_TERMINAL_FRAME,
        "encode appends and keeps what was there"
    );
    out.clear();
    encode_message(&vec![7u8; MAX_MESSAGE_FRAME - 1], &mut out).expect("the largest body");
    assert_eq!(out.len(), MAX_MESSAGE_FRAME);
}

#[test]
fn e01_ten_thousand_random_frames_round_trip() {
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    let mut out = Vec::new();
    for round in 0..10_000 {
        out.clear();
        if rng.below(2) == 0 {
            let len = rng.below(300) as usize;
            let body = rng.bytes(len);
            encode_message(&body, &mut out).expect("encodes");
            assert_eq!(decode(&out), Ok(Frame::Message(&body)), "round {round}");
        } else {
            let header = TerminalHeader {
                flags: rng.next() as u8,
                stream: rng.next() as u16,
                epoch: rng.next() as u32,
                offset: rng.next(),
            };
            // Mostly small payloads, and now and then one near the limit.
            let len = if rng.below(50) == 0 {
                MAX_TERMINAL_PAYLOAD - rng.below(3) as usize
            } else {
                1 + rng.below(400) as usize
            };
            let payload = rng.bytes(len);
            encode_terminal(header, &payload, &mut out).expect("encodes");
            assert_eq!(out.len(), HEADER_LEN + len, "round {round}");
            assert_eq!(
                decode(&out),
                Ok(Frame::Terminal {
                    header,
                    payload: &payload
                }),
                "round {round}"
            );
        }
    }
}

#[test]
fn e01_records_round_trip_at_every_split() {
    let frames: Vec<Vec<u8>> = vec![
        golden("client_ping.bin"),
        golden("term_input.bin"),
        golden("host_welcome.bin"),
        vec![KIND_MESSAGE],
    ];
    let mut stream = Vec::new();
    for frame in &frames {
        encode_record(frame, &mut stream).expect("encodes");
    }
    assert_eq!(
        &stream[..4],
        &(frames[0].len() as u32).to_le_bytes(),
        "the prefix is a u32, little-endian"
    );

    // Feed the stream one byte at a time, as a socket can.
    let mut buffer: Vec<u8> = Vec::new();
    let mut seen: Vec<Vec<u8>> = Vec::new();
    for byte in &stream {
        buffer.push(*byte);
        while let Some((frame, used)) = decode_record(&buffer).expect("no error") {
            seen.push(frame.to_vec());
            buffer.drain(..used);
        }
    }
    assert_eq!(seen, frames);
    assert!(buffer.is_empty());
}

#[test]
fn e01_record_needs_more_bytes() {
    assert_eq!(decode_record(&[]), Ok(None));
    assert_eq!(decode_record(&[5, 0, 0]), Ok(None), "3 bytes of the prefix");
    assert_eq!(
        decode_record(&[5, 0, 0, 0, 1, 2, 3, 4]),
        Ok(None),
        "4 of 5 bytes of the frame"
    );
    let whole = [5u8, 0, 0, 0, 1, 2, 3, 4, 5, 99];
    assert_eq!(
        decode_record(&whole),
        Ok(Some((&whole[4..9], 9))),
        "a record, then the start of the next one"
    );
}

#[test]
fn e01_record_errors_are_known_after_the_prefix() {
    assert_eq!(decode_record(&[0, 0, 0, 0]), Err(FrameError::Empty));
    let over = (MAX_MESSAGE_FRAME as u32 + 1).to_le_bytes();
    assert_eq!(
        decode_record(&over),
        Err(FrameError::TooLarge {
            len: MAX_MESSAGE_FRAME + 1,
            max: MAX_MESSAGE_FRAME
        })
    );
    let edge = (MAX_MESSAGE_FRAME as u32).to_le_bytes();
    assert_eq!(
        decode_record(&edge),
        Ok(None),
        "a length of exactly 1 MiB is valid"
    );
    assert_eq!(
        decode_record(&[0xff, 0xff, 0xff, 0xff]),
        Err(FrameError::TooLarge {
            len: u32::MAX as usize,
            max: MAX_MESSAGE_FRAME
        })
    );

    let mut out = b"keep".to_vec();
    assert_eq!(encode_record(&[], &mut out), Err(FrameError::Empty));
    assert_eq!(
        encode_record(&vec![0u8; MAX_MESSAGE_FRAME + 1], &mut out),
        Err(FrameError::TooLarge {
            len: MAX_MESSAGE_FRAME + 1,
            max: MAX_MESSAGE_FRAME
        })
    );
    assert_eq!(out, b"keep");
}
