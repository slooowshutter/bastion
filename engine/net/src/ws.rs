//! Card E8 (lead). The WebSocket carrier and its listener.
//! CONTRACTS.md section 11.1.

use std::net::{IpAddr, SocketAddr};

use pitwall_core::{EngineError, not_built};

use crate::conn::Host;

/// The path of the WebSocket on a host.
pub const SOCKET_PATH: &str = "/v1/socket";

/// True for an address of a tailnet: `100.64.0.0/10` or `fd7a:115c:a1e0::/48`.
pub fn is_tailnet_address(address: IpAddr) -> bool {
    let _ = address;
    not_built("E8")
}

/// Who a peer is, as Tailscale says it.
pub trait PeerIdentity: Send + Sync + 'static {
    /// True when the device at `peer` belongs to the same Tailscale user as
    /// this host.
    fn is_owner(&self, peer: SocketAddr) -> impl Future<Output = bool> + Send;
}

/// Listens for WebSocket connections on `addresses` and serves each one with
/// `conn::serve`. Every address must pass `is_tailnet_address`: any other
/// address, `0.0.0.0` and loopback included, is refused with
/// `INVALID_ARGUMENT` before anything listens. It returns when a listener
/// fails.
pub async fn listen<I: PeerIdentity>(
    addresses: &[SocketAddr],
    identity: I,
    host: Host,
) -> Result<(), EngineError> {
    let _ = (addresses, identity, host);
    not_built("E8")
}
