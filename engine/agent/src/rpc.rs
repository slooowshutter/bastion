//! Card E50. One line of JSON-RPC, read and written by pure functions
//! (CONTRACTS-5.md 4.3). The decoders of Codex and ACP and the
//! conversations of the lead use them, so the form of a message is written
//! in one place.
//!
//! Codex speaks JSON-RPC with no `"jsonrpc"` key (`Dialect::Bare`). An ACP
//! agent puts `"jsonrpc":"2.0"` in every message (`Dialect::V2`).
//!
//! Pure: no I/O, no clock, no log. Nothing here panics, for any value.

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
    let Some(object) = message.as_object() else {
        return Shape::Other;
    };
    // An `"id"` counts only when it is a number or a text; another value is
    // `Other`. A `"method"` counts only when it is a text.
    let id = match object.get("id") {
        Some(value) if value.is_number() || value.is_string() => Some(value),
        Some(_) => return Shape::Other,
        None => None,
    };
    let method = match object.get("method") {
        Some(value) => match value.as_str() {
            Some(text) => Some(text),
            None => return Shape::Other,
        },
        None => None,
    };
    match (method, id) {
        (Some(method), Some(id)) => Shape::Request { id, method },
        (Some(method), None) => Shape::Notification { method },
        (None, Some(id)) => {
            if object.contains_key("result") {
                Shape::Result { id }
            } else if let Some(error) = object.get("error").and_then(Value::as_object) {
                let code = error.get("code").and_then(Value::as_i64).unwrap_or(0);
                let message = error.get("message").and_then(Value::as_str).unwrap_or("");
                Shape::Error { id, code, message }
            } else {
                Shape::Other
            }
        }
        (None, None) => Shape::Other,
    }
}

/// The compact JSON text of one string value: `serde_json` escapes a `"`, a
/// `\` and a control character, so the text holds no line end. `Value`'s
/// `Display` never fails, so no builder can fail.
fn json_string(text: &str) -> String {
    Value::String(text.to_string()).to_string()
}

/// The prefix of a line: `"jsonrpc":"2.0",` only for `Dialect::V2`.
fn dialect_prefix(dialect: Dialect) -> &'static str {
    match dialect {
        Dialect::Bare => "",
        Dialect::V2 => "\"jsonrpc\":\"2.0\",",
    }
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
    let mut line = String::from("{");
    line.push_str(dialect_prefix(dialect));
    line.push_str("\"id\":");
    line.push_str(&id.to_string());
    line.push_str(",\"method\":");
    line.push_str(&json_string(method));
    if let Some(params) = params {
        line.push_str(",\"params\":");
        line.push_str(&params.to_string());
    }
    line.push('}');
    line.into_bytes()
}

/// One notification line (4.3 rule 2): `"jsonrpc"` (V2 only), `"method"`,
/// `"params"` (left out when `None`), in this order, as `request` writes
/// them. Example, `Dialect::Bare`: `{"method":"initialized"}`.
pub fn notification(dialect: Dialect, method: &str, params: Option<Value>) -> Vec<u8> {
    let mut line = String::from("{");
    line.push_str(dialect_prefix(dialect));
    line.push_str("\"method\":");
    line.push_str(&json_string(method));
    if let Some(params) = params {
        line.push_str(",\"params\":");
        line.push_str(&params.to_string());
    }
    line.push('}');
    line.into_bytes()
}

/// One answer line (4.3 rule 2): `"jsonrpc"` (V2 only), `"id"`,
/// `"result"`, in this order. `id` is written back as the JSON value that
/// came, a number or a text (4.3 rule 3). Example, `Dialect::Bare`:
/// `{"id":0,"result":{"decision":"accept"}}`.
pub fn result(dialect: Dialect, id: &Value, result: Value) -> Vec<u8> {
    let mut line = String::from("{");
    line.push_str(dialect_prefix(dialect));
    line.push_str("\"id\":");
    line.push_str(&id.to_string());
    line.push_str(",\"result\":");
    line.push_str(&result.to_string());
    line.push('}');
    line.into_bytes()
}

/// One error answer line: `"jsonrpc"` (V2 only), `"id"`, `"error"`, in
/// this order, and `"error"` is `{"code":<code>,"message":<message>}`.
/// `id` as in `result`. Example, `Dialect::Bare`:
/// `{"id":3,"error":{"code":-32601,"message":"not supported by this host"}}`.
pub fn error(dialect: Dialect, id: &Value, code: i64, message: &str) -> Vec<u8> {
    let mut line = String::from("{");
    line.push_str(dialect_prefix(dialect));
    line.push_str("\"id\":");
    line.push_str(&id.to_string());
    line.push_str(",\"error\":{\"code\":");
    line.push_str(&code.to_string());
    line.push_str(",\"message\":");
    line.push_str(&json_string(message));
    line.push_str("}}");
    line.into_bytes()
}

/// The JSON text of an `id`, as `serde_json` writes the value: `0` for the
/// number 0, `"abc"` with its two quotes for the text abc. It is the part
/// `<id>` of the request ID of an approval (4.4 rule 4), so a number and
/// the text of the same digits never give the same text.
pub fn id_text(id: &Value) -> String {
    id.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn parsed(line: &[u8]) -> Value {
        serde_json::from_slice(line).expect("a JSON line")
    }

    #[test]
    fn e50_a_negative_and_a_float_id_are_kept_as_they_came() {
        for id in [json!(-7), json!(1.5)] {
            let line = result(Dialect::Bare, &id, json!({}));
            assert_eq!(parsed(&line)["id"], id, "{id}");
            assert_eq!(line, format!("{{\"id\":{id},\"result\":{{}}}}").into_bytes());
            assert_eq!(id_text(&id), id.to_string());
        }
    }

    #[test]
    fn e50_an_error_code_above_i64_gives_code_zero() {
        let message = json!({"id":1,"error":{"code":9223372036854775808u64,"message":"big"}});
        assert_eq!(
            shape(&message),
            Shape::Error {
                id: &json!(1),
                code: 0,
                message: "big"
            }
        );
    }

    #[test]
    fn e50_a_message_with_result_and_error_is_a_result() {
        let message = json!({"id":2,"result":null,"error":{"code":-1,"message":"x"}});
        assert_eq!(shape(&message), Shape::Result { id: &json!(2) });
    }

    #[test]
    fn e50_a_quote_a_backslash_and_a_line_end_in_params_stay_on_one_line() {
        let text = "a \"quote\", a \\ backslash and a\nline end";
        let line = request(Dialect::Bare, 1, "m", Some(json!({"text": text})));
        assert!(!line.contains(&b'\n'), "no line end in the line");
        assert_eq!(parsed(&line)["params"]["text"], json!(text));
    }

    #[test]
    fn e50_only_a_missing_params_leaves_the_key_out() {
        assert_eq!(
            request(Dialect::Bare, 1, "m", Some(Value::Null)),
            br#"{"id":1,"method":"m","params":null}"#
        );
        assert_eq!(request(Dialect::Bare, 1, "m", None), br#"{"id":1,"method":"m"}"#);
        assert_eq!(
            notification(Dialect::V2, "m", Some(Value::Null)),
            br#"{"jsonrpc":"2.0","method":"m","params":null}"#
        );
        assert_eq!(notification(Dialect::V2, "m", None), br#"{"jsonrpc":"2.0","method":"m"}"#);
    }
}
