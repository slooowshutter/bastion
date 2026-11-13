//! Card E50. One line of JSON-RPC, read and written by pure functions
//! (CONTRACTS-5.md 4.3). The decoders of Codex and ACP and the
//! conversations of the lead use them, so the form of a message is written
//! in one place.
//!
//! Codex speaks JSON-RPC with no `"jsonrpc"` key (`Dialect::Bare`). An ACP
//! agent puts `"jsonrpc":"2.0"` in every message (`Dialect::V2`).
//!
//! Pure: no I/O, no clock, no log. Nothing here panics, for any value.

use pitwall_protocol::not_built;
use serde_json::Value;

/// The two forms of JSON-RPC on the wire of an agent (4.3).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Dialect {
    /// No `"jsonrpc"` key in any message (Codex).
    Bare,
    /// `"jsonrpc":"2.0"` as the first key of every message (ACP).
    V2,
}

/// What one parsed message is (4.3). The values borrow from the message.
#[derive(Debug, Clone, PartialEq)]
pub enum Shape<'a> {
    /// An `"id"` and a text `"method"`. Both sides send requests.
    Request { id: &'a Value, method: &'a str },
    /// A text `"method"` and no `"id"` key.
    Notification { method: &'a str },
    /// An `"id"` and a `"result"` key (of any value, `null` too), and no
    /// `"method"` key.
    Result { id: &'a Value },
    /// An `"id"`, an `"error"` that is an object, and no `"method"` and no
    /// `"result"` key.
    Error { id: &'a Value, code: i64, message: &'a str },
    /// An object of another form, or a value that is not an object.
    Other,
}

/// The shape of one message (4.3 rule 1).
///
/// The rules, in this order:
///
/// 1. A value that is not an object is `Other`.
/// 2. The key `"jsonrpc"` is not looked at: a message with it and one
///    without it have the same shape, for both dialects (Codex took
///    requests without it, and a later version can add it).
/// 3. An `"id"` counts only when it is a number or a text. An `"id"` key
///    with another value (`null`, `true`, an object, a list) makes the
///    message `Other`. A `"method"` counts only when it is a text: a
///    `"method"` key with another value makes the message `Other`.
/// 4. A text `"method"` with an `"id"`: `Request`. With no `"id"` key:
///    `Notification`.
/// 5. No `"method"` key, an `"id"`, and a `"result"` key: `Result` (also
///    when an `"error"` key is there too).
/// 6. No `"method"` key, an `"id"`, no `"result"` key, and an `"error"`
///    that is an object: `Error`, with `code` = `error.code` when it is an
///    integer that fits in an `i64` (else 0) and `message` =
///    `error.message` when it is a text (else empty).
/// 7. Anything else is `Other`: `{}`, `{"id":1}`, an `"error"` that is
///    not an object.
///
/// Other keys of the message are not looked at.
pub fn shape(message: &Value) -> Shape<'_> {
    let _ = message;
    not_built("E50")
}

/// One request line (4.3 rule 2): the top-level keys in this order,
/// `"jsonrpc":"2.0"` (only for `Dialect::V2`), `"id"`, `"method"`,
/// `"params"`. With `params` `None` the key `"params"` is left out. No
/// space between the tokens of the top level and no line end: the caller
/// adds `\n` when it writes the line. The order of the keys inside
/// `params` is the one of `serde_json` (sorted): JSON-RPC gives it no
/// meaning.
///
/// Example, `Dialect::Bare`: `{"id":1,"method":"initialize","params":{…}}`.
/// `Dialect::V2`: `{"jsonrpc":"2.0","id":4,"method":"session/prompt","params":{…}}`.
pub fn request(dialect: Dialect, id: u64, method: &str, params: Option<Value>) -> Vec<u8> {
    let _ = (dialect, id, method, params);
    not_built("E50")
}

/// One notification line (4.3 rule 2): `"jsonrpc"` (V2 only), `"method"`,
/// `"params"` (left out when `None`), in this order, as `request` writes
/// them. Example, `Dialect::Bare`: `{"method":"initialized"}`.
pub fn notification(dialect: Dialect, method: &str, params: Option<Value>) -> Vec<u8> {
    let _ = (dialect, method, params);
    not_built("E50")
}

/// One answer line (4.3 rule 2): `"jsonrpc"` (V2 only), `"id"`,
/// `"result"`, in this order. `id` is written back as the JSON value that
/// came, a number or a text (4.3 rule 3). Example, `Dialect::Bare`:
/// `{"id":0,"result":{"decision":"accept"}}`.
pub fn result(dialect: Dialect, id: &Value, result: Value) -> Vec<u8> {
    let _ = (dialect, id, result);
    not_built("E50")
}

/// One error answer line: `"jsonrpc"` (V2 only), `"id"`, `"error"`, in
/// this order, and `"error"` is `{"code":<code>,"message":<message>}`.
/// `id` as in `result`. Example, `Dialect::Bare`:
/// `{"id":3,"error":{"code":-32601,"message":"not supported by this host"}}`.
pub fn error(dialect: Dialect, id: &Value, code: i64, message: &str) -> Vec<u8> {
    let _ = (dialect, id, code, message);
    not_built("E50")
}

/// The JSON text of an `id`, as `serde_json` writes the value: `0` for the
/// number 0, `"abc"` with its two quotes for the text abc. It is the part
/// `<id>` of the request ID of an approval (4.4 rule 4), so a number and
/// the text of the same digits never give the same text.
pub fn id_text(id: &Value) -> String {
    let _ = id;
    not_built("E50")
}
