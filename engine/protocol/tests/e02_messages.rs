//! Acceptance tests of card E2: typed frames, IDs, stream names and
//! positions. CONTRACTS.md sections 2.4, 3 and 6.1 (rule 4).

mod common;

use common::{golden, manifest};
use pitwall_protocol::frame::{
    FLAG_INPUT, FLAG_SNAPSHOT, FrameError, MAX_MESSAGE_FRAME, TerminalHeader,
};
use pitwall_protocol::ids::{StreamName, is_valid_id, new_id};
use pitwall_protocol::message::{
    ClientFrame, DecodeError, HostFrame, decode_client, decode_host, encode_client, encode_host,
};
use pitwall_protocol::pb;
use pitwall_protocol::position::{Advance, SeqCursor, TermCursor};

#[test]
fn e02_every_golden_message_survives_a_round_trip() {
    let mut bodies = std::collections::BTreeSet::new();
    for entry in manifest() {
        if entry["kind"] != "message" {
            continue;
        }
        let file = entry["file"].as_str().expect("file");
        let bytes = golden(file);
        let again = if entry["direction"] == "client" {
            match decode_client(&bytes).unwrap_or_else(|e| panic!("{file}: {e}")) {
                ClientFrame::Message(message) => {
                    encode_client(&message).unwrap_or_else(|e| panic!("{file}: {e}"))
                }
                other => panic!("{file}: not a message: {other:?}"),
            }
        } else {
            match decode_host(&bytes).unwrap_or_else(|e| panic!("{file}: {e}")) {
                HostFrame::Message(message) => {
                    encode_host(&message).unwrap_or_else(|e| panic!("{file}: {e}"))
                }
                other => panic!("{file}: not a message: {other:?}"),
            }
        };
        assert_eq!(again, bytes, "{file}: other bytes after the round trip");
        bodies.insert(format!(
            "{}:{}",
            entry["direction"].as_str().expect("direction"),
            entry["body"].as_str().expect("body")
        ));
    }
    // Every body of both envelopes has a golden frame.
    for body in [
        "client:hello",
        "client:ping",
        "client:subscribe",
        "client:unsubscribe",
        "client:command",
    ] {
        assert!(bodies.contains(body), "no golden frame for {body}");
    }
    for body in [
        "welcome",
        "reject",
        "pong",
        "resume_current",
        "resume_delta",
        "resume_reset",
        "host_event",
        "command_result",
        "stream_error",
        "goodbye",
    ] {
        assert!(
            bodies.contains(&format!("host:{body}")),
            "no golden frame for host:{body}"
        );
    }
}

#[test]
fn e02_decoded_values_are_the_golden_values() {
    match decode_client(&golden("client_hello.bin")).expect("decodes") {
        ClientFrame::Message(pb::ClientMessage {
            body: Some(pb::client_message::Body::Hello(hello)),
        }) => {
            assert_eq!(hello.protocol, 1);
            assert_eq!(hello.device_id, "0b9f1c5e-6a1d-4c58-9d0e-2f6f3a7b8c91");
            assert_eq!(hello.resume.len(), 2);
            assert_eq!(hello.resume[0].position, None);
            assert_eq!(
                hello.resume[1].position,
                Some(pb::Position {
                    epoch: 3,
                    at: 123_456_789
                })
            );
        }
        other => panic!("not hello: {other:?}"),
    }
    match decode_host(&golden("host_resume_reset_terminal.bin")).expect("decodes") {
        HostFrame::Message(pb::HostMessage {
            body: Some(pb::host_message::Body::ResumeReset(reset)),
        }) => {
            assert_eq!((reset.handle, reset.epoch), (7, 3));
            assert_eq!(reset.reason, pb::ResetReason::NewEpoch as i32);
            assert_eq!(
                reset.state,
                Some(pb::resume_reset::State::Terminal(pb::TerminalReset {
                    offset: 44_000_000,
                    cols: 120,
                    rows: 40,
                    snapshot_bytes: 70_000
                }))
            );
        }
        other => panic!("not resume_reset: {other:?}"),
    }
}

#[test]
fn e02_terminal_frames_have_a_direction() {
    let input = golden("term_input.bin");
    let output = golden("term_output.bin");
    let snapshot = golden("term_snapshot.bin");

    match decode_client(&input).expect("a host reads input") {
        ClientFrame::Input { header, payload } => {
            assert_eq!(
                header,
                TerminalHeader {
                    flags: FLAG_INPUT,
                    stream: 7,
                    epoch: 3,
                    offset: 0
                }
            );
            assert_eq!(payload, b"ls -la\r");
        }
        other => panic!("not input: {other:?}"),
    }
    match decode_host(&output).expect("a client reads output") {
        HostFrame::Output { header, payload } => {
            assert_eq!(
                header,
                TerminalHeader {
                    flags: 0,
                    stream: 7,
                    epoch: 3,
                    offset: 44_000_000
                }
            );
            assert_eq!(payload, b"\x1b[1;32mok\x1b[0m\r\n$ ");
        }
        other => panic!("not output: {other:?}"),
    }
    match decode_host(&snapshot).expect("a client reads a snapshot part") {
        HostFrame::Output { header, .. } => assert_eq!(header.flags & FLAG_SNAPSHOT, FLAG_SNAPSHOT),
        other => panic!("not output: {other:?}"),
    }

    assert!(
        matches!(decode_client(&output), Err(DecodeError::WrongDirection)),
        "output at a host"
    );
    assert!(
        matches!(decode_client(&snapshot), Err(DecodeError::WrongDirection)),
        "a snapshot part at a host"
    );
    assert!(
        matches!(decode_host(&input), Err(DecodeError::WrongDirection)),
        "input at a client"
    );
}

#[test]
fn e02_an_unknown_field_is_skipped_and_an_unknown_enum_number_is_kept() {
    // HostMessage { reject { code: 77, message: "x", <field 99 varint 5> }, <field 2000 bytes "zz"> }
    let reject: Vec<u8> = vec![0x08, 77, 0x12, 0x01, b'x', 0x98, 0x06, 0x05];
    let mut frame = vec![0x01, 0x12, reject.len() as u8];
    frame.extend_from_slice(&reject);
    frame.extend_from_slice(&[0x82, 0x7d, 0x02, b'z', b'z']);

    match decode_host(&frame).expect("unknown fields are not an error") {
        HostFrame::Message(pb::HostMessage {
            body: Some(pb::host_message::Body::Reject(reject)),
        }) => {
            assert_eq!(
                reject.code, 77,
                "the unknown enum number is kept as a number"
            );
            assert_eq!(reject.message, "x");
        }
        other => panic!("not reject: {other:?}"),
    }
}

#[test]
fn e02_bad_messages() {
    assert!(
        matches!(decode_host(&[0x01]), Err(DecodeError::NoBody)),
        "an envelope with no body"
    );
    assert!(matches!(decode_client(&[0x01]), Err(DecodeError::NoBody)));
    assert!(
        matches!(decode_host(&[0x01, 0xff, 0xff]), Err(DecodeError::Proto(_))),
        "bytes that are not protobuf"
    );
    assert!(matches!(
        decode_host(&[]),
        Err(DecodeError::Frame(FrameError::Empty))
    ));
    assert!(matches!(
        decode_client(&[0x09]),
        Err(DecodeError::Frame(FrameError::UnknownKind(9)))
    ));
}

#[test]
fn e02_a_message_over_the_limit_is_refused() {
    let big = pb::HostMessage {
        body: Some(pb::host_message::Body::Reject(pb::Reject {
            code: 1,
            message: "m".repeat(MAX_MESSAGE_FRAME),
            host_build: String::new(),
        })),
    };
    assert!(matches!(
        encode_host(&big),
        Err(FrameError::TooLarge { .. })
    ));
}

#[test]
fn e02_ids() {
    let id = new_id();
    assert_eq!(id.len(), 36);
    assert!(is_valid_id(&id), "{id}");
    assert_eq!(id, id.to_lowercase());
    let many: std::collections::HashSet<String> = (0..1000).map(|_| new_id()).collect();
    assert_eq!(many.len(), 1000, "IDs repeat");

    assert!(is_valid_id("3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"));
    for bad in [
        "",
        "3F8A2B1C-4D5E-4F60-8A7B-9C0D1E2F3A4B",
        "3f8a2b1c4d5e4f608a7b9c0d1e2f3a4b",
        "3f8a2b1c-4d5e-1f60-8a7b-9c0d1e2f3a4b",
        "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4",
        "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4bb",
        "3f8a2b1c_4d5e_4f60_8a7b_9c0d1e2f3a4b",
        "gf8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b",
        " 3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b",
    ] {
        assert!(!is_valid_id(bad), "{bad:?} must not be valid");
    }
}

#[test]
fn e02_stream_names() {
    let id = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b";
    assert_eq!(StreamName::parse("host"), Some(StreamName::Host));
    assert_eq!(
        StreamName::parse(&format!("term:{id}")),
        Some(StreamName::Terminal(id.to_string()))
    );
    assert_eq!(StreamName::Host.to_string(), "host");
    assert_eq!(
        StreamName::Terminal(id.to_string()).to_string(),
        format!("term:{id}")
    );
    for bad in [
        "",
        "Host",
        "host ",
        "term:",
        "term:abc",
        "term",
        "fs:x",
        &format!("term:{id}:x"),
        &format!("TERM:{id}"),
    ] {
        assert_eq!(StreamName::parse(bad), None, "{bad:?} must not parse");
    }
}

#[test]
fn e02_cursor_rules() {
    let header = |epoch: u32, offset: u64| TerminalHeader {
        flags: 0,
        stream: 1,
        epoch,
        offset,
    };
    let mut cursor = TermCursor {
        epoch: 2,
        offset: 100,
    };

    assert_eq!(cursor.accept(&header(2, 100), 10), Advance::Applied);
    assert_eq!(
        cursor,
        TermCursor {
            epoch: 2,
            offset: 110
        }
    );

    assert_eq!(
        cursor.accept(&header(2, 100), 10),
        Advance::Duplicate,
        "the same frame again"
    );
    assert_eq!(
        cursor.accept(&header(2, 50), 60),
        Advance::Duplicate,
        "a frame that ends exactly at the cursor"
    );
    assert_eq!(
        cursor.accept(&header(2, 105), 10),
        Advance::Gap,
        "a frame that overlaps the cursor"
    );
    assert_eq!(
        cursor.accept(&header(2, 111), 10),
        Advance::Gap,
        "a frame after a hole"
    );
    assert_eq!(cursor.accept(&header(1, 110), 10), Advance::WrongEpoch);
    assert_eq!(cursor.accept(&header(3, 110), 10), Advance::WrongEpoch);
    assert_eq!(
        cursor,
        TermCursor {
            epoch: 2,
            offset: 110
        },
        "only Applied moves the cursor"
    );

    assert_eq!(cursor.accept(&header(2, 110), 65_520), Advance::Applied);
    assert_eq!(cursor.offset, 110 + 65_520);

    let mut seq = SeqCursor { seq: 41 };
    assert_eq!(seq.accept(42), Advance::Applied);
    assert_eq!(seq.seq, 42);
    assert_eq!(seq.accept(42), Advance::Duplicate);
    assert_eq!(seq.accept(7), Advance::Duplicate);
    assert_eq!(seq.accept(44), Advance::Gap);
    assert_eq!(seq.seq, 42);
    assert_eq!(seq.accept(43), Advance::Applied);
}
