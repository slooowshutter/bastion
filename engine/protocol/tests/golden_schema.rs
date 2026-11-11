//! Lead test of Step 0, not a card test. It proves that the golden frames
//! and the schema fit together: prost reads each message frame and writes
//! the same bytes. If it fails, the schema broke rule 2 of its head (field
//! order), or the golden frames are stale.

use pitwall_protocol::pb;
use prost::Message;

fn frames_dir() -> std::path::PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/frames")
}

#[test]
fn prost_writes_the_bytes_of_every_golden_message() {
    let manifest: serde_json::Value = serde_json::from_slice(
        &std::fs::read(frames_dir().join("manifest.json")).expect("manifest"),
    )
    .expect("manifest is JSON");
    let mut checked = 0;
    for entry in manifest.as_array().expect("manifest is a list") {
        if entry["kind"] != "message" {
            continue;
        }
        let file = entry["file"].as_str().expect("file");
        let frame = std::fs::read(frames_dir().join(file)).expect("frame file");
        assert_eq!(frame[0], 0x01, "{file}: kind byte");
        let body = &frame[1..];
        let again = if entry["direction"] == "client" {
            let message = pb::ClientMessage::decode(body).unwrap_or_else(|e| panic!("{file}: {e}"));
            assert!(message.body.is_some(), "{file}: no body");
            message.encode_to_vec()
        } else {
            let message = pb::HostMessage::decode(body).unwrap_or_else(|e| panic!("{file}: {e}"));
            assert!(message.body.is_some(), "{file}: no body");
            message.encode_to_vec()
        };
        assert_eq!(again, body, "{file}: prost wrote other bytes");
        checked += 1;
    }
    assert!(
        checked >= 29,
        "only {checked} message frames in the manifest"
    );
}
