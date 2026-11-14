//! Card E705 (lead). The keyed handshake on the wire, host side: the host
//! proves itself first over a fresh nonce of the device, then the device
//! proves itself with its key. CONTRACTS-7.md section 3.2 (the host), with
//! the bytes of 3.3 (`keys.rs`) and the device entries of 12.1
//! (`DeviceStore::key_of`).

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::carrier::CarrierRx;
use crate::conn::{Host, Outbox, Via};

/// How a keyed handshake ends, when the host does not end it with a
/// `goodbye` (that is the `Err` of `handshake`).
// Card E705 makes both variants; `conn.rs` reads them.
#[allow(dead_code)]
#[derive(Debug)]
pub(crate) enum KeyedEnd {
    /// The device proved itself. `conn.rs` sends `welcome` (version 2), then
    /// handles `resume` as `hello.resume`, with `Caller.device_id` =
    /// `device_id` (3.2 host step 7).
    Proven { device_id: String, resume: Vec<pb::Subscribe> },
    /// The connection ends with no `goodbye`: a `reject` was sent, or no
    /// frame came in time. The text is for the log.
    Closed(&'static str),
}

/// The host side of 3.2, for a first frame `hello` with `client_nonce` set,
/// on a connection whose version is 2 (`conn.rs` checked step 1, 2.2).
///
/// 2. `client_nonce` not `AUTH_NONCE_BYTES` long, or `device_id`, `token` or
///    `resume` not empty: `Err` `BAD_FRAME`.
/// 3. `via` is `Local`: `reject` `UNKNOWN_DEVICE` "A keyed device connects on
///    the tailnet only." (no signature), `Closed`.
/// 4. A fresh `host_nonce` (`keys::nonce`); `key_challenge { host_id,
///    host_key, host_nonce, addresses, signature }` with the host key of
///    `keys::host_key(&host.devices)`, the addresses of
///    `host.devices.pair_book().addresses()` in their frame form, and the
///    signature of the host proof input.
/// 5. The next frame must be `key_proof`, at most `MAX_HELLO_BYTES` long,
///    else `Err` `BAD_FRAME`. No frame before `deadline` (the open of the
///    carrier plus `HANDSHAKE_TIMEOUT`): `Closed` with no message (CONTRACTS.md
///    4.2 `silent`). The carrier closed: `Closed`.
/// 6. The device of `key_proof.device_id` (`DeviceStore::key_of`, only when
///    the ID passes `is_valid_id`). The signature of the device proof input
///    (with the host's own key) is verified in every case, against a fixed
///    dummy key when the ID is not valid, the device is unknown or has no
///    key. Revoked (a keyed or a token device): `reject` `REVOKED`, whatever
///    the signature (D26: a revoked ID may show). An ID that is
///    not valid, an unknown device, a token device, or a signature that does
///    not verify: `reject` `UNKNOWN_DEVICE`. Each of these two rejects carries
///    `signature`: the reject input of 3.3 for this `client_nonce`,
///    `host_nonce` and code, signed with the host key. Then `Closed`.
/// 7. `Proven`.
///
/// A host key that cannot be loaded ends the connection with `Err`
/// `INTERNAL` and its cause.
pub(crate) async fn handshake<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    hello: pb::Hello,
    via: Via,
    host: &Host,
    deadline: tokio::time::Instant,
) -> Result<KeyedEnd, EngineError> {
    let _ = (rx, outbox, hello, via, host, deadline);
    not_built("E705")
}
