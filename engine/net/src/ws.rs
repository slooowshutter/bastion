//! Card E8 (lead). The WebSocket carrier and its listener.
//! CONTRACTS.md section 11.1.

use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::{ConnectInfo, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{IntoResponse, Response};
use bastion_core::EngineError;
use bastion_core::limits::{self, MAX_MESSAGE_FRAME};
use bytes::Bytes;
use futures_util::stream::{SplitSink, SplitStream};
use futures_util::{SinkExt, StreamExt};
use hyper_util::rt::{TokioIo, TokioTimer};
use tokio::net::TcpListener;
use tower::ServiceExt;

use crate::carrier::{CarrierError, CarrierRx, CarrierTx};
use crate::conn::{self, Host, PeerInfo, Via};
use crate::fwd;

/// The path of the WebSocket on a host.
pub const SOCKET_PATH: &str = "/v1/socket";

/// True for an address of a tailnet: `100.64.0.0/10` or `fd7a:115c:a1e0::/48`.
pub fn is_tailnet_address(address: IpAddr) -> bool {
    match address {
        IpAddr::V4(v4) => v4.octets()[0] == 100 && (v4.octets()[1] & 0b1100_0000) == 64,
        IpAddr::V6(v6) => v6.segments()[..3] == [0xfd7a, 0x115c, 0xa1e0],
    }
}

/// Who a peer is, as Tailscale says it.
pub trait PeerIdentity: Send + Sync + 'static {
    /// True when the device at `peer` belongs to the same Tailscale user as
    /// this host.
    fn is_owner(&self, peer: SocketAddr) -> impl Future<Output = bool> + Send;

    /// The Tailscale name of the machine at `peer`: the first label of
    /// `Node.Name` of `tailscale whois` (CONTRACTS-7.md 4.3 step 9). Empty
    /// when not known. Asked after `is_owner` for each WebSocket connection,
    /// so it must answer from what `is_owner` learned, with no new process
    /// (card E715 does that for `TailscaleIdentity`).
    fn machine_name(&self, _peer: SocketAddr) -> impl Future<Output = String> + Send {
        async { String::new() }
    }
}

pub(crate) struct Shared<I> {
    identity: I,
    pub(crate) host: Host,
    /// The values of the `Host` header that name this host, in lower case,
    /// each with its port.
    names: Vec<String>,
    /// False only in tests, which have no tailnet.
    peers_must_be_tailnet: bool,
    /// The open connections of the forwards (CONTRACTS-6.md 11.2).
    pub(crate) forwards: Arc<fwd::Counts>,
}

impl<I: PeerIdentity> Shared<I> {
    /// The checks of CONTRACTS.md section 11.1, numbers 2 to 5, for the
    /// main socket and for a forward. `Err` says why the peer is refused.
    pub(crate) async fn check_peer(&self, peer: SocketAddr, headers: &HeaderMap) -> Result<(), &'static str> {
        if self.peers_must_be_tailnet && !is_tailnet_address(peer.ip()) {
            return Err("the peer is not in the tailnet");
        }
        if headers.contains_key(header::ORIGIN) {
            return Err("the request has an Origin header");
        }
        let named = headers.get(header::HOST).and_then(|h| h.to_str().ok()).map(str::to_ascii_lowercase);
        if !named.is_some_and(|name| self.names.contains(&name)) {
            return Err("the Host header does not name this host");
        }
        if !self.identity.is_owner(peer).await {
            return Err("the peer is not a device of the owner");
        }
        Ok(())
    }
}

/// Listens for WebSocket connections on `addresses` and serves each one with
/// `conn::serve`. Every address must pass `is_tailnet_address`: any other
/// address, `0.0.0.0` and loopback included, is refused with
/// `INVALID_ARGUMENT` before anything listens. `names` are the names of this
/// host that a `Host` header may hold, each with the port. It returns only
/// when a listener panics.
pub async fn listen<I: PeerIdentity>(addresses: &[SocketAddr], names: Vec<String>, identity: I, host: Host) -> Result<(), EngineError> {
    let listeners = bind(addresses).await?;
    Err(serve(listeners, names, identity, host).await)
}

/// The first half of `listen`: checks the addresses and binds them. `bastiond`
/// does this before it loads any terminal, so an engine that cannot listen
/// does not start (CONTRACTS.md section 11.1, check 1).
pub async fn bind(addresses: &[SocketAddr]) -> Result<Vec<TcpListener>, EngineError> {
    if addresses.is_empty() {
        return Err(EngineError::invalid("no tailnet address to listen on"));
    }
    if let Some(bad) = addresses.iter().find(|a| !is_tailnet_address(a.ip())) {
        return Err(EngineError::invalid(format!(
            "{bad} is not an address of the tailnet. The engine never listens anywhere else"
        )));
    }
    let mut listeners = Vec::new();
    for address in addresses {
        let listener = TcpListener::bind(address)
            .await
            .map_err(|e| EngineError::internal(&format!("listening on {address}"), e))?;
        listeners.push(listener);
    }
    Ok(listeners)
}

/// The second half of `listen`: serves the listeners of `bind`. It returns
/// only when a listener panics: an accept that fails is logged, and the
/// listener goes on (`next_connection`).
pub async fn serve<I: PeerIdentity>(listeners: Vec<TcpListener>, names: Vec<String>, identity: I, host: Host) -> EngineError {
    // The addresses of a pairing and of a keyed handshake (CONTRACTS-7.md 3.1).
    let mut bound = Vec::new();
    for listener in &listeners {
        match listener.local_addr() {
            Ok(address) => bound.push(address),
            Err(error) => return EngineError::internal("the address of a WebSocket listener", error),
        }
    }
    host.devices.pair_book().set_addresses(bound);
    let shared = Arc::new(Shared {
        identity,
        host,
        names: lower(names),
        peers_must_be_tailnet: true,
        forwards: Default::default(),
    });
    let mut tasks = tokio::task::JoinSet::new();
    for listener in listeners {
        tasks.spawn(run(listener, shared.clone()));
    }
    match tasks.join_next().await {
        Some(Err(error)) => EngineError::internal("a WebSocket listener failed", error),
        _ => EngineError::internal("a WebSocket listener", "ended"),
    }
}

/// For tests only: listens on a loopback port that the system picks, with no
/// tailnet check of the peer. The other checks stay. `bastiond` never calls
/// it (CONTRACTS.md section 11.1).
#[doc(hidden)]
pub async fn listen_on_loopback_for_tests<I: PeerIdentity>(identity: I, host: Host) -> std::io::Result<SocketAddr> {
    listen_on_loopback_port_for_tests(identity, host, 0).await
}

/// For tests only: `listen_on_loopback_for_tests` on the port `port` of
/// `127.0.0.1` (0: the system picks), for the host of card E711
/// (CONTRACTS-7.md 16.1). Its address is the listen address of the pairing
/// book of `host` (CONTRACTS-7.md 3.1).
#[doc(hidden)]
pub async fn listen_on_loopback_port_for_tests<I: PeerIdentity>(identity: I, host: Host, port: u16) -> std::io::Result<SocketAddr> {
    let listener = TcpListener::bind(("127.0.0.1", port)).await?;
    let address = listener.local_addr()?;
    host.devices.pair_book().set_addresses(vec![address]);
    let shared = Arc::new(Shared {
        identity,
        host,
        names: vec![address.to_string()],
        peers_must_be_tailnet: false,
        forwards: Default::default(),
    });
    tokio::spawn(run(listener, shared));
    Ok(address)
}

async fn run<I: PeerIdentity>(listener: TcpListener, shared: Arc<Shared<I>>) {
    let app = axum::Router::new()
        .route(SOCKET_PATH, axum::routing::get(upgrade::<I>))
        // Check 1b with CONTRACTS-6.md 11.2: every other path is a 404.
        .route(
            &format!("{}/{{workspace_id}}/{{port}}", fwd::FORWARD_PATH),
            axum::routing::get(fwd::upgrade::<I>),
        )
        .with_state(shared);
    // Not `axum::serve`: it has no timeout for the request head, so a peer
    // that opens a connection and sends nothing would hold it for ever,
    // before any check has run.
    loop {
        let (stream, peer) = next_connection(|| listener.accept()).await;
        let app = app.clone();
        tokio::spawn(async move {
            let service = hyper::service::service_fn(move |mut request: hyper::Request<hyper::body::Incoming>| {
                request.extensions_mut().insert(ConnectInfo(peer));
                app.clone().oneshot(request)
            });
            let served = hyper::server::conn::http1::Builder::new()
                .timer(TokioTimer::new())
                .header_read_timeout(limits::HANDSHAKE_TIMEOUT)
                .serve_connection(TokioIo::new(stream), service)
                .with_upgrades()
                .await;
            if let Err(error) = served {
                tracing::debug!(%peer, %error, "an HTTP connection ended with an error");
            }
        });
    }
}

/// The next connection that `accept` takes. An accept that fails (no file
/// handle left, a peer that went away before it was taken) is logged with
/// its cause and tried again after `ACCEPT_RETRY_WAIT`: one such error must
/// not stop the listener, and with it the engine and every agent.
async fn next_connection<T, F: Future<Output = std::io::Result<T>>>(mut accept: impl FnMut() -> F) -> T {
    loop {
        match accept().await {
            Ok(accepted) => return accepted,
            Err(error) => {
                tracing::warn!(%error, "the WebSocket listener did not take a connection");
                tokio::time::sleep(limits::ACCEPT_RETRY_WAIT).await;
            }
        }
    }
}

/// The checks of CONTRACTS.md section 11.1, numbers 2 to 6, then the upgrade.
/// A path other than `/v1/socket` never comes here: a forward goes to
/// `fwd::upgrade`, and for every other path the router answers 404.
async fn upgrade<I: PeerIdentity>(
    State(shared): State<Arc<Shared<I>>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    upgrade: Result<WebSocketUpgrade, axum::extract::ws::rejection::WebSocketUpgradeRejection>,
) -> Response {
    let refuse = |why: &str| {
        tracing::warn!(%peer, why, "WebSocket request refused");
        StatusCode::FORBIDDEN.into_response()
    };
    if let Err(why) = shared.check_peer(peer, &headers).await {
        return refuse(why);
    }
    let upgrade = match upgrade {
        Ok(upgrade) => upgrade,
        Err(rejection) => return rejection.into_response(),
    };
    let host = shared.host.clone();
    let peer_info = PeerInfo {
        name: peer.to_string(),
        address: Some(peer.ip()),
        machine: shared.identity.machine_name(peer).await,
    };
    upgrade
        .max_message_size(MAX_MESSAGE_FRAME)
        .max_frame_size(MAX_MESSAGE_FRAME)
        .on_upgrade(move |socket: WebSocket| async move {
            let (sink, stream) = socket.split();
            conn::serve_from(WsRx { stream }, WsTx { sink, closed: false }, peer_info, Via::Tailnet, host).await;
        })
}

fn lower(names: Vec<String>) -> Vec<String> {
    names.into_iter().map(|n| n.to_ascii_lowercase()).collect()
}

struct WsRx {
    stream: SplitStream<WebSocket>,
}

struct WsTx {
    sink: SplitSink<WebSocket, Message>,
    closed: bool,
}

impl CarrierRx for WsRx {
    async fn recv(&mut self) -> Result<Option<Bytes>, CarrierError> {
        loop {
            match self.stream.next().await {
                None | Some(Ok(Message::Close(_))) => return Ok(None),
                Some(Ok(Message::Binary(frame))) => return Ok(Some(frame)),
                Some(Ok(Message::Text(_))) => {
                    return Err(CarrierError::BadFrame("a WebSocket text message".to_string()));
                }
                // The WebSocket layer answers a ping itself.
                Some(Ok(Message::Ping(_) | Message::Pong(_))) => {}
                // A message over the limit ends here too: the layer refused it before it held it.
                Some(Err(error)) => return Err(CarrierError::Io(std::io::Error::other(error))),
            }
        }
    }
}

impl CarrierTx for WsTx {
    async fn send(&mut self, frame: Bytes) -> Result<(), CarrierError> {
        if self.closed {
            return Err(CarrierError::Closed);
        }
        self.sink
            .send(Message::Binary(frame))
            .await
            .map_err(|e| CarrierError::Io(std::io::Error::other(e)))
    }

    async fn close(&mut self) {
        if !self.closed {
            self.closed = true;
            // The peer can be gone already. Then there is nobody to close for.
            let _ = self.sink.close().await;
        }
    }
}

/// The identity check with the `tailscale` program of this host.
// Tested on the own tailnet address of the laptop (`i2_host_role.rs`). A peer
// on another machine waits for the home Mac (IMPLEMENTATION.md, I2).
pub struct TailscaleIdentity {
    program: String,
    /// The Tailscale user of this host.
    user_id: i64,
    /// What `whois` said about a peer address, and when.
    answers: std::sync::Mutex<HashMap<IpAddr, Whois>>,
}

/// One answer of `tailscale whois` for a peer address.
struct Whois {
    at: Instant,
    owner: bool,
    /// The first label of `Node.Name`; empty when not known.
    machine: String,
}

/// What `tailscale status` says about this host.
pub struct TailnetSelf {
    pub identity: TailscaleIdentity,
    /// The tailnet addresses of this host.
    pub addresses: Vec<IpAddr>,
    /// Its names, without a port: each address, the DNS name and the short name.
    pub names: Vec<String>,
}

impl TailscaleIdentity {
    /// An identity that runs `program` as its `tailscale` and takes
    /// `user_id` as the Tailscale user of this host, with an empty cache: for
    /// tests with a fake `tailscale` script (card E715, CONTRACTS-7.md 15.1).
    #[doc(hidden)]
    pub fn with_program(program: String, user_id: i64) -> TailscaleIdentity {
        TailscaleIdentity {
            program,
            user_id,
            answers: Default::default(),
        }
    }

    /// Asks Tailscale who this host is. An error when Tailscale does not run.
    pub async fn load() -> Result<TailnetSelf, EngineError> {
        let mut last = EngineError::not_found("the tailscale program was not found");
        for program in [
            "tailscale",
            "/usr/local/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        ] {
            match json_of(program, &["status", "--json"]).await {
                Ok(status) => {
                    // The addresses stay in the status of a tailnet that is
                    // switched off, but nothing can listen on them.
                    let state = status["BackendState"].as_str().unwrap_or("unknown");
                    if state != "Running" {
                        return Err(EngineError::new(
                            bastion_protocol::pb::ErrorCode::Internal,
                            format!(
                                "Tailscale is not connected on this host (its state is {state}). The role host listens on the tailnet only"
                            ),
                        ));
                    }
                    let me = &status["Self"];
                    let user_id = me["UserID"]
                        .as_i64()
                        .ok_or_else(|| EngineError::internal("tailscale status", "no Self.UserID"))?;
                    let addresses: Vec<IpAddr> = me["TailscaleIPs"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(|ip| ip.as_str()?.parse().ok())
                        .collect();
                    let names = names_of(me, &addresses);
                    return Ok(TailnetSelf {
                        identity: TailscaleIdentity {
                            program: program.to_string(),
                            user_id,
                            answers: Default::default(),
                        },
                        addresses,
                        names,
                    });
                }
                Err(error) => last = error,
            }
        }
        Err(last)
    }
}

impl TailscaleIdentity {
    /// The `tailscale` program that `load` found.
    pub fn program(&self) -> &str {
        &self.program
    }
}

impl PeerIdentity for TailscaleIdentity {
    async fn is_owner(&self, peer: SocketAddr) -> bool {
        // One answer of Tailscale counts for a short time, so a peer that
        // asks without end does not start a process for each request.
        let known = self
            .lock()
            .get(&peer.ip())
            .filter(|whois| whois.at.elapsed() < WHOIS_KEPT)
            .map(|whois| whois.owner);
        if let Some(owner) = known {
            return owner;
        }
        let (owner, machine) = match json_of(&self.program, &["whois", "--json", &peer.to_string()]).await {
            // A device with a tag belongs to no user, so it is never the owner.
            Ok(whois) => {
                let owner = whois["UserProfile"]["ID"].as_i64() == Some(self.user_id)
                    && whois["Node"]["Tags"].as_array().is_none_or(|tags| tags.is_empty());
                let machine = whois["Node"]["Name"]
                    .as_str()
                    .and_then(|name| name.split('.').next())
                    .unwrap_or_default();
                (owner, machine.to_string())
            }
            Err(error) => {
                tracing::warn!(%peer, %error, "tailscale whois failed, the peer is refused");
                (false, String::new())
            }
        };
        let mut answers = self.lock();
        answers.retain(|_, whois| whois.at.elapsed() < WHOIS_KEPT);
        answers.insert(
            peer.ip(),
            Whois {
                at: Instant::now(),
                owner,
                machine,
            },
        );
        owner
    }

    /// From the cache of `is_owner` only: no new run of `tailscale`. The
    /// owner sees it, so it follows the name rule (section 1): the scalars
    /// that the rule forbids are taken out, and it is cut to
    /// `DEVICE_NAME_MAX` characters.
    async fn machine_name(&self, peer: SocketAddr) -> String {
        let machine = self
            .lock()
            .get(&peer.ip())
            .filter(|whois| whois.at.elapsed() < WHOIS_KEPT)
            .map(|whois| whois.machine.clone())
            .unwrap_or_default();
        // One scalar alone is never empty nor too long, so the check of the
        // rule refuses it only when it is forbidden.
        machine
            .chars()
            .filter(|&c| crate::pairing::check_device_name(c.encode_utf8(&mut [0u8; 4])).is_ok())
            .take(limits::DEVICE_NAME_MAX)
            .collect()
    }
}

impl TailscaleIdentity {
    fn lock(&self) -> std::sync::MutexGuard<'_, HashMap<IpAddr, Whois>> {
        self.answers.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// The names of this host that a `Host` header may hold, without the port:
/// each tailnet address, the DNS name of the tailnet, and its short name.
/// The short name is the first label of the DNS name. (`Self.HostName` is the
/// name of the computer, which can hold spaces and is no DNS name.)
fn names_of(me: &serde_json::Value, addresses: &[IpAddr]) -> Vec<String> {
    let mut names: Vec<String> = addresses
        .iter()
        .map(|a| if a.is_ipv6() { format!("[{a}]") } else { a.to_string() })
        .collect();
    let dns = me["DNSName"].as_str().unwrap_or_default().trim_end_matches('.');
    if !dns.is_empty() {
        names.push(dns.to_string());
        names.extend(dns.split('.').next().filter(|short| *short != dns).map(str::to_string));
    }
    names
}

/// How long one answer of `tailscale whois` counts.
const WHOIS_KEPT: Duration = Duration::from_secs(30);

/// How long a run of the `tailscale` program may take.
const TAILSCALE_WAIT: Duration = Duration::from_secs(5);

pub(crate) async fn json_of(program: &str, arguments: &[&str]) -> Result<serde_json::Value, EngineError> {
    let run = tokio::process::Command::new(program)
        .args(arguments)
        .stdin(std::process::Stdio::null())
        .kill_on_drop(true)
        .output();
    let output = tokio::time::timeout(TAILSCALE_WAIT, run)
        .await
        .map_err(|_| EngineError::internal(&format!("running {program}"), "no answer in 5 seconds"))?
        .map_err(|e| EngineError::internal(&format!("running {program}"), e))?;
    if !output.status.success() {
        return Err(EngineError::internal(
            &format!("{program} {}", arguments.join(" ")),
            String::from_utf8_lossy(&output.stderr).trim(),
        ));
    }
    serde_json::from_slice(&output.stdout).map_err(|e| EngineError::internal(&format!("the output of {program}"), e))
}

#[cfg(test)]
mod tests {
    use super::{is_tailnet_address, names_of};

    #[test]
    fn e08_the_names_of_this_host_come_from_its_dns_name() {
        let me = serde_json::json!({
            "HostName": "Marc's Mac mini",
            "DNSName": "marcs-mac-mini.tail1234.ts.net.",
        });
        let addresses = ["100.101.102.103".parse().expect("v4"), "fd7a:115c:a1e0::1".parse().expect("v6")];
        assert_eq!(
            names_of(&me, &addresses),
            [
                "100.101.102.103",
                "[fd7a:115c:a1e0::1]",
                "marcs-mac-mini.tail1234.ts.net",
                "marcs-mac-mini"
            ]
        );
        // No DNS name: the addresses only. The name of the computer is never a name here.
        assert_eq!(
            names_of(&serde_json::json!({ "HostName": "x" }), &addresses[..1]),
            ["100.101.102.103"]
        );
    }

    #[test]
    fn e08_tailnet_addresses() {
        for inside in [
            "100.64.0.0",
            "100.64.0.1",
            "100.100.50.3",
            "100.127.255.255",
            "fd7a:115c:a1e0::1",
            "fd7a:115c:a1e0:ab12:4843:cd96:6258:b240",
        ] {
            assert!(is_tailnet_address(inside.parse().expect("an address")), "{inside}");
        }
        for outside in [
            "0.0.0.0",
            "127.0.0.1",
            "100.63.255.255",
            "100.128.0.0",
            "192.168.1.5",
            "10.0.0.1",
            "101.64.0.1",
            "::",
            "::1",
            "fd7a:115c:a1e1::1",
            "fe80::1",
        ] {
            assert!(!is_tailnet_address(outside.parse().expect("an address")), "{outside}");
        }
    }
}

/// Card E715: `machine_name` reads only a fresh entry of the cache, and
/// gives it by the name rule.
#[cfg(test)]
mod e715_tests {
    use super::*;

    fn with_entry(at: Instant, machine: &str) -> (TailscaleIdentity, SocketAddr) {
        let identity = TailscaleIdentity::with_program("/nonexistent/tailscale".into(), 42);
        let peer: SocketAddr = "100.64.0.9:51000".parse().expect("an address");
        identity.lock().insert(
            peer.ip(),
            Whois {
                at,
                owner: true,
                machine: machine.into(),
            },
        );
        (identity, peer)
    }

    #[tokio::test]
    async fn e715_machine_name_of_an_old_entry_is_empty() {
        let fresh = Instant::now().checked_sub(WHOIS_KEPT - Duration::from_secs(1)).expect("an instant");
        let (identity, peer) = with_entry(fresh, "marcs-iphone");
        assert_eq!(identity.machine_name(peer).await, "marcs-iphone");
        let old = Instant::now().checked_sub(WHOIS_KEPT + Duration::from_secs(1)).expect("an instant");
        let (identity, peer) = with_entry(old, "marcs-iphone");
        assert_eq!(identity.machine_name(peer).await, "");
    }

    #[tokio::test]
    async fn e715_machine_name_follows_the_name_rule() {
        let limit = bastion_core::limits::DEVICE_NAME_MAX;
        let (identity, peer) = with_entry(Instant::now(), "a\u{202E}b\u{0}c\u{200D}d");
        assert_eq!(identity.machine_name(peer).await, "abc\u{200D}d");
        let (identity, peer) = with_entry(Instant::now(), &"\u{1F600}".repeat(limit + 1));
        assert_eq!(identity.machine_name(peer).await, "\u{1F600}".repeat(limit));
        let (identity, peer) = with_entry(Instant::now(), &"x".repeat(limit));
        assert_eq!(identity.machine_name(peer).await, "x".repeat(limit));
        let (identity, peer) = with_entry(Instant::now(), "\u{2066}\u{FEFF}");
        assert_eq!(identity.machine_name(peer).await, "", "nothing left is empty, not `host`");
    }
}

#[cfg(test)]
mod fix_net_tests {
    use std::time::Instant;

    use rustix::io::Errno;

    use super::*;

    /// An accept that fails (no file handle left, a peer that went away)
    /// is no end of the listener: it waits `ACCEPT_RETRY_WAIT` and takes
    /// the next connection.
    #[tokio::test]
    async fn fix_net_an_accept_error_does_not_end_the_listener() {
        let errors = [Errno::MFILE, Errno::CONNABORTED];
        let mut calls = 0;
        let started = Instant::now();
        let accepted = next_connection(|| {
            calls += 1;
            let answer = match errors.get(calls - 1) {
                Some(errno) => Err(std::io::Error::from(*errno)),
                None => Ok(calls),
            };
            async { answer }
        })
        .await;
        assert_eq!(accepted, 3, "the third accept is taken");
        assert!(started.elapsed() >= limits::ACCEPT_RETRY_WAIT * 2, "a pause after each error");
    }
}
