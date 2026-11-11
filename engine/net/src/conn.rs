//! Cards E7 and E8 (lead). One connection of a client, on any carrier:
//! the handshake, the pings, the subscriptions and the commands.
//! CONTRACTS.md section 4.

use pitwall_core::not_built;
use pitwall_term::registry::Registry;

use crate::carrier::{CarrierRx, CarrierTx};
use crate::devices::DeviceStore;

/// What every connection of one engine shares.
#[derive(Clone)]
pub struct Host {
    /// Name of the host for people.
    pub name: String,
    /// The build string that `hello.build` must equal.
    pub build: String,
    pub devices: DeviceStore,
    pub registry: Registry,
}

/// Serves one connection until it ends: waits for `hello`, answers `welcome`
/// or `reject`, then handles pings, subscribes, commands and input frames.
/// `peer` names the other side in the log.
pub async fn serve<R: CarrierRx, T: CarrierTx>(rx: R, tx: T, peer: String, host: Host) {
    let _ = (rx, tx, peer, host);
    not_built("E8")
}
