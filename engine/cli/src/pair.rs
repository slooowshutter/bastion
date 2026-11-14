//! Card E706 (builder). The tool for devices and pairing: `pitwall token
//! list` and `pitwall pair new | list | allow | deny | end`.
//! CONTRACTS-7.md sections 8.2, 4.5 and 3.4.
//!
//! Each function returns what the tool prints, line by line, or the text
//! of its error: `bin/pitwall.rs` prints the lines on stdout, and an error
//! as one line "pitwall: <text>" on stderr with status 1. The code and the
//! link go to stdout only, never to a log. Minutes are counted on the clock
//! of this machine up to `expires_ms`, rounded up.

use pitwall_core::{Paths, not_built};
use pitwall_net::client::Client;

/// `pitwall token list` (8.2), with no engine: one line for each device of
/// `devices.json`, in the order of the file (`DeviceStore::list`):
/// `<device id>  <name>  token|key  <kind>  <paired date>`, and `  revoked`
/// at the end of a revoked device. Two spaces between the fields. `<kind>`
/// is `phone` or `mac`, and `-` for a token device; `<paired date>` is the
/// date of `paired_ms` in UTC as `YYYY-MM-DD`, and `-` for a token device.
/// No file: no line. A file that does not parse: its error. 8.2 says only
/// `<paired date>`: the `-` of a token device and the UTC `YYYY-MM-DD` form
/// are the choices of S7b, asserted by `e706_token_list`.
pub fn token_list(paths: &Paths) -> Result<Vec<String>, String> {
    let _ = paths;
    not_built("E706")
}

/// `pitwall pair new` (4.5): sends `begin_pairing` and prints two lines: the
/// link, then `Code: K7QD-M2XR-9FTP (works once, for <m> minutes)`, the code
/// in three groups of four with a dash. An error answer is the error, with
/// its message as it is ("Add a phone from a Mac.", "<host> does not listen
/// on the tailnet, so a phone cannot reach it.").
pub async fn pair_new(client: &mut Client) -> Result<Vec<String>, String> {
    let _ = client;
    not_built("E706")
}

/// `pitwall pair list` (4.5): reads `pair_offer` of the snapshot of the
/// `host` stream and gives one line: `No pairing offer.`, or `Offer <offer
/// id>: no phone asks yet, <m> min left`, or `Offer <offer id>: <name>
/// (<kind>, <machine>) asks, device <device id>, connected` (or `not
/// connected`), where `<kind>` is `phone` or `mac`, and `(<kind>)` alone when
/// the machine is empty. `<m>` is the minutes up to `expires_ms` on the
/// clock of this machine, rounded up. The contract fixes none of these
/// forms: they are the choices of S7b, asserted by `e706_pair_list`.
pub async fn pair_list(client: &mut Client) -> Result<String, String> {
    let _ = client;
    not_built("E706")
}

/// `pitwall pair allow <device id>` (4.5): reads the offer from the
/// snapshot; `device` must be the device ID of its asker, or its first 8
/// characters. No offer, no asker, or another device ID: the error "no phone
/// with this device ID asks now", and no command is sent. Else it sends
/// `answer_pair { offer_id, device_id, ALLOW }`; an error answer is the
/// error, with its message as it is.
pub async fn pair_allow(client: &mut Client, device: &str) -> Result<(), String> {
    let _ = (client, device);
    not_built("E706")
}

/// `pitwall pair deny <device id>`: as `pair_allow`, with `DENY`.
pub async fn pair_deny(client: &mut Client, device: &str) -> Result<(), String> {
    let _ = (client, device);
    not_built("E706")
}

/// `pitwall pair end`: `end_pairing` of the live offer of the snapshot. No
/// offer: nothing is sent, and it succeeds.
pub async fn pair_end(client: &mut Client) -> Result<(), String> {
    let _ = client;
    not_built("E706")
}
