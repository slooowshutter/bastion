//! Card E716 (lead). The commands of an approver: `begin_pairing`,
//! `end_pairing` and `answer_pair`, the pair link, and the expiry task.
//! CONTRACTS-7.md sections 4.2, 4.5, 5.1 and 8.1.
//!
//! They run in the connection layer, before the upper engine (8.1, D24):
//! `conn.rs` sends them here after the version check of `version.rs` (a
//! connection of version 1 got `INVALID_ARGUMENT` "This command needs
//! protocol 2." already). None is stored for a repeated `command_id`.

use pitwall_core::not_built;
use pitwall_protocol::pb;
use pitwall_term::registry::{Caller, Registry};

use crate::devices::DeviceStore;

/// Runs one `begin_pairing`, `end_pairing` or `answer_pair` of `caller` and
/// gives its result, with the `command_id` of `command`.
///
/// **The approver** (4.5, D30): the local socket (`caller.local`), or a
/// device that the file knows, that is not revoked, and that is a token
/// device: `devices.key_of(&caller.device_id)` is `Some` with `revoked`
/// false and an empty `public_key`. Every other caller is not an approver: a
/// keyed device, a revoked device (its connection may still be open, 3.4),
/// an unknown device, and any caller when the file cannot be read (`None`).
/// The check fails closed. `is_keyed` is not the check (it answers false for
/// a revoked keyed device). A caller that is not an approver gets
/// `FAILED_PRECONDITION` "Add a phone from a Mac." for `begin_pairing`, and
/// "Answer pairing requests on your Mac." for `end_pairing` and
/// `answer_pair`, and the book is not touched.
///
/// **`begin_pairing`** (4.2): with no listen address
/// (`pair_book().addresses()` empty), `FAILED_PRECONDITION` "<host_name> does
/// not listen on the tailnet, so a phone cannot reach it.". Else
/// `PairBook::begin` with `created_by` = `caller.device_id`, one `info` line
/// "pairing offer made" with the offer ID and `created_by` (never the code,
/// the pair key or the link), and the result `pairing_offer { offer_id,
/// code, link, expires_ms }` with the link of `pair_link`. Each
/// `begin_pairing` makes a new offer, also with a `command_id` seen before
/// (8.1: none of these commands is stored). When
/// `devices.pair_book().claim_expiry_task()` is true, it starts the expiry
/// task: one tokio task with clones of `registry` and `devices`, which waits until the
/// `next_expiry` of the book on the clock of the book (or on
/// `PairBook::changed` when no offer lives, or when the clock or the offer
/// changes), then calls `PairBook::expire(now, &registry)`; so an offer
/// ends as `EXPIRED` at its `expires_ms` with no other call (3.1, D42).
/// The task reads `next_expiry` and calls `expire` inside
/// `tokio::task::spawn_blocking` (the lock of the book can wait on a file
/// lock, `pairing.rs`).
///
/// **`end_pairing`**: `PairBook::end_pairing`; the result is `done` in every
/// case.
///
/// **`answer_pair`** (4.5): a `decision` that is not `ALLOW` or `DENY`:
/// `INVALID_ARGUMENT`, and the book is not touched. `ALLOW`: in
/// `tokio::task::spawn_blocking`, `PairBook::allow` with a `store` that
/// writes the asker with `DeviceStore::store_paired` (`paired_ms` the `now`
/// given to `allow`, taken from `PairBook::now` before the call; `store`
/// calls no method of the book, `approved_by` = `caller.device_id`); a write
/// that fails answers
/// `INTERNAL` with its cause, logged. `DENY`: `PairBook::deny`. The errors of
/// the book are the result as they are (`NOT_FOUND`, `FAILED_PRECONDITION`).
/// One `info` line "pairing allowed" or "pairing denied" with the name, the
/// device ID and the approver. The result is `done`.
pub async fn execute(
    command: pb::Command,
    caller: &Caller,
    host_name: &str,
    devices: &DeviceStore,
    registry: &Registry,
) -> pb::CommandResult {
    let _ = (command, caller, host_name, devices, registry);
    not_built("E716")
}

/// The pair link of 5.1: `pitwall://pair?v=1&host=<host>&port=<port>&name=<name>&code=<code>`.
/// `host` is a bare address, never in brackets (5.1 `host`): the first IPv4
/// address of `listen` (`PairBook::listen_addresses`) when it has one, else
/// its first address, an IPv6 address written as `Ipv6Addr` displays it
/// (`fd7a:115c:a1e0::1`); `port` the port of that listener. `name` is the
/// host name with every scalar that the name rule forbids removed (section
/// 1, "Name rule"; U+200C and U+200D stay), then cut to `DEVICE_NAME_MAX`
/// characters, then percent-encoded (every byte but `A-Z a-z 0-9 - . _ ~`);
/// so the phone never finds a broken link because of the host name. `code`
/// the code. `None` when `listen` is empty.
pub fn pair_link(listen: &[std::net::SocketAddr], host_name: &str, code: &str) -> Option<String> {
    let _ = (listen, host_name, code);
    not_built("E716")
}
