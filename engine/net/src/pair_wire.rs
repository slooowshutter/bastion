//! Card E715 (lead). Pairing on the wire, host side: a first frame
//! `pair_request`, its answers, and the connection of the asker while it
//! waits. CONTRACTS-7.md sections 4.3 and 4.4, with the book of
//! `pairing.rs` and the bytes of `keys.rs`.

use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;

use crate::carrier::CarrierRx;
use crate::conn::{Host, Outbox, PeerInfo, Via};

/// Serves a connection whose first frame is `pair_request`, on a connection
/// whose version is 2 (`conn.rs` checked step 1, 2.2), until it ends. `Ok`
/// with a reason for the log: the connection ends with no `goodbye`. `Err`:
/// `conn.rs` sends it as a `goodbye` and closes.
///
/// 4.3, in this order:
/// 2. `via` is `Local`: `reject` `PAIR_REFUSED` "Pair on the tailnet.".
/// 3. The fields, each with its own `reject` `PAIR_REFUSED` and the message of
///    4.3 step 3, in the order of that step: `device_id` (`is_valid_id`),
///    `name`, `kind` (`PHONE` or `MAC`), `public_key`
///    (`keys::is_valid_public_key`), `client_nonce` (`AUTH_NONCE_BYTES`),
///    `proof` (`PAIR_PROOF_BYTES`). The name follows the name rule of section
///    1, the same list of scalars as the phone, in the same order: empty
///    ("The name is empty."), then the first forbidden scalar ("The name
///    can't hold U+XXXX.", 4 to 6 upper-case hex digits), then longer than
///    `DEVICE_NAME_MAX` scalars ("The name is longer than 40 characters.").
///    The list is written out in the code; there is no Unicode table and no
///    Unicode version to pick. `tests/fixtures/keys/names.json` holds the
///    answer for each name. A field error is not a try: the book is not
///    called.
/// 4. to 9. `PairBook::request` with `paired_already` =
///    `host.devices.key_of(device_id).is_some()`, `peer.address` as the peer,
///    `peer.machine`, and `PendingParts` from `host.registry.host_id()`,
///    `host.name` and the host key (`keys::host_key`). `peer.address` is
///    `None` (a carrier with no address, never the WebSocket of `ws.rs`):
///    `reject` `PAIR_REFUSED` "Pairing refused.", with no call of the book
///    (no try), and one `warn` line that says the request had no address.
///    `Refused`: that `reject` `PAIR_REFUSED`. `Kept`: the `pair_pending`,
///    then the signed `pair_result`, then close. `Waiting`: the
///    `pair_pending`, then the table of 4.4.
///
/// 4.4, while it waits: `ping` gets `pong`; `pair_cancel` goes to
/// `PairBook::cancel` with its ticket (true: one `info` line "pairing
/// canceled by the device" with the offer ID and the device ID, then the
/// outcome comes through the waiter; false: `Err` `BAD_FRAME`); any other
/// frame: `Err` `BAD_FRAME`; no frame for `PING_TIMEOUT`: close. When the
/// waiter gives `WaitEnd::Outcome`, the host sends `pair_result { outcome,
/// signature }` (the pair result input of 3.3 signed with the host key) and
/// closes; `WaitEnd::Replaced`: close with no message. `host.stopping`
/// turns true: close.
///
/// `PairBook::disconnected` with the ticket is called by a drop guard (a
/// private struct whose `Drop` calls it) made right after the book answers
/// `Waiting`, and disarmed only by `WaitEnd::Replaced`. So every other end
/// clears `connected`: the carrier closes, a bad frame, the time, the engine
/// stops, and also a panic, an abort or a cancellation of this future (D75:
/// "Allow" never stores a device that no phone holds). The guard calls the
/// book with no await (it is sync).
///
/// Every call of the book that takes its lock (`request`, `cancel`,
/// `disconnected` outside the drop guard) runs in
/// `tokio::task::spawn_blocking` (`pairing.rs`); the drop guard calls
/// `disconnected` directly, as no await is possible in `Drop`.
pub(crate) async fn serve<R: CarrierRx>(
    rx: &mut R,
    outbox: &Outbox,
    request: pb::PairRequest,
    peer: &PeerInfo,
    via: Via,
    host: &Host,
) -> Result<&'static str, EngineError> {
    let _ = (rx, outbox, request, peer, via, host);
    not_built("E715")
}
