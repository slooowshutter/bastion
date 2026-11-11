//! Card E12. `pitwall frames --json`: a frame as JSON, for people and
//! agents. This is the only JSON mapper of the product
//! (ARCHITECTURE.md section 5.1). CONTRACTS.md section 2.4 fixes the form.

use pitwall_core::not_built;

/// Who sent a frame. A message frame does not say it itself.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    /// A client sent it: the body is a `ClientMessage`.
    Client,
    /// A host sent it: the body is a `HostMessage`.
    Host,
}

/// Turns one frame into one line of JSON, with no line break inside.
///
/// A message frame:
/// `{"kind":"message","direction":"client","message":{...}}`. The message is
/// the proto3 JSON form of the envelope, made with `prost-reflect` and its
/// default options from `pitwall_protocol::FILE_DESCRIPTOR_SET`.
///
/// A terminal frame:
/// `{"kind":"terminal","flags":1,"stream":3,"epoch":2,"offset":"0","payload_len":5,"payload":"aGVsbG8="}`.
/// `offset` is a string of decimal digits and `payload` is standard base64
/// with padding.
///
/// The error text names what is wrong with the frame.
pub fn frame_to_json(frame: &[u8], direction: Direction) -> Result<String, String> {
    let _ = (frame, direction);
    not_built("E12")
}
