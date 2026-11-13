//! Card E48 (lead). The forward of a port of a workspace
//! (CONTRACTS-6.md section 11.2): the endpoint `/v1/fwd/<workspace_id>/<port>`
//! of a host, the pump that moves the bytes, and a client of it.
//!
//! One WebSocket is one TCP connection to the port. The bytes of the TCP
//! stream are binary messages, and never frames of the protocol.

use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::Instant;

use axum::extract::ws::{WebSocket, WebSocketUpgrade};
use axum::extract::{ConnectInfo, Path, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{IntoResponse, Response};
use bytes::Bytes;
use futures_util::{Sink, SinkExt, Stream, StreamExt};
use pitwall_core::limits::{
    FORWARD_CHUNK_BYTES, FORWARD_CONNECTIONS_MAX, FORWARD_DIAL_TIMEOUT, FORWARDS_MAX, HANDSHAKE_TIMEOUT, PING_INTERVAL, PING_TIMEOUT,
};
use pitwall_protocol::ids::is_valid_id;
use pitwall_protocol::pb::ErrorCode;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio_tungstenite::tungstenite;

use crate::conn::LAST_WORDS;
use crate::devices::{CLI_DEVICE_ID, DeviceCheck};
use crate::ws::{PeerIdentity, Shared};

/// The start of the path of a forward. The whole path is
/// `/v1/fwd/<workspace_id>/<port>`.
pub const FORWARD_PATH: &str = "/v1/fwd";

/// The open connections of the forwards of one host, counted for each
/// device, workspace and port.
#[derive(Default)]
pub(crate) struct Counts {
    open: Mutex<HashMap<(String, String, u16), usize>>,
}

/// One counted connection. The count goes down when it is dropped.
struct Counted {
    counts: Arc<Counts>,
    key: (String, String, u16),
}

impl Counts {
    /// Counts one more connection of a forward. `None`: the device has
    /// `FORWARDS_MAX` other forwards open, or this forward has
    /// `FORWARD_CONNECTIONS_MAX` connections.
    fn take(self: &Arc<Counts>, device_id: &str, workspace_id: &str, port: u16) -> Option<Counted> {
        let key = (device_id.to_string(), workspace_id.to_string(), port);
        let mut open = self.open.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        match open.get_mut(&key) {
            Some(count) if *count >= FORWARD_CONNECTIONS_MAX => return None,
            Some(count) => *count += 1,
            None => {
                if open.keys().filter(|(device, _, _)| device == device_id).count() >= FORWARDS_MAX {
                    return None;
                }
                open.insert(key.clone(), 1);
            }
        }
        Some(Counted { counts: self.clone(), key })
    }
}

impl Drop for Counted {
    fn drop(&mut self) {
        let mut open = self.counts.open.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(count) = open.get_mut(&self.key) {
            *count -= 1;
            if *count == 0 {
                open.remove(&self.key);
            }
        }
    }
}

/// The device ID and the token of `Authorization: Bearer <device_id>:<token>`.
/// `None` for anything else, and for a request with two such headers.
fn bearer(headers: &HeaderMap) -> Option<(&str, &str)> {
    let mut all = headers.get_all(header::AUTHORIZATION).iter();
    let (one, None) = (all.next()?, all.next()) else { return None };
    one.to_str().ok()?.strip_prefix("Bearer ")?.split_once(':')
}

/// The port of a path: `1` to `65535` in plain digits.
fn port_of(text: &str) -> Option<u16> {
    let plain = !text.starts_with('0') && text.bytes().all(|b| b.is_ascii_digit());
    text.parse().ok().filter(|port| plain && *port != 0)
}

/// The endpoint of a forward. The checks, in this order, each before the
/// upgrade, in plain HTTP:
///
/// 1. The path names a workspace ID and a port from 1 to 65535: else 404
///    (check 1b of CONTRACTS.md 11.1; any other path never comes here).
/// 2. The checks 2 to 5 of the main socket: else 403.
/// 3. The header `Authorization: Bearer <device_id>:<token>` names a device
///    of this host that is not revoked and not the device `cli`, with its
///    token, compared in constant time: else 403.
/// 4. The workspace is `READY` and the port is one of its ports in a scan
///    that runs now: else 404. This comes after the token, so that a peer
///    with no token learns nothing about the workspaces and their ports.
/// 5. The limits of section 11.2, point 5: else 429.
/// 6. The port takes a connection on `127.0.0.1` or `[::1]`: else 404.
pub(crate) async fn upgrade<I: PeerIdentity>(
    State(shared): State<Arc<Shared<I>>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    path: Result<Path<(String, String)>, axum::extract::rejection::PathRejection>,
    headers: HeaderMap,
    upgrade: Result<WebSocketUpgrade, axum::extract::ws::rejection::WebSocketUpgradeRejection>,
) -> Response {
    // A path that does not even decode (`%ff`) is a path that is not known.
    let Ok(Path((workspace_id, port))) = path else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let Some(port) = port_of(&port).filter(|_| is_valid_id(&workspace_id)) else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let refuse = |why: &str| {
        tracing::warn!(%peer, why, "forward refused");
        StatusCode::FORBIDDEN.into_response()
    };
    if let Err(why) = shared.check_peer(peer, &headers).await {
        return refuse(why);
    }
    let Some((device_id, token)) = bearer(&headers) else {
        return refuse("no Authorization header with a device and its token");
    };
    // The device `cli` works on the local socket only, as on the main socket.
    if device_id == CLI_DEVICE_ID || shared.host.devices.check(device_id, token) != DeviceCheck::Ok {
        return refuse("unknown device, wrong token, or a revoked device");
    }
    let not_found = |why: &dyn std::fmt::Display| {
        tracing::warn!(%peer, device = device_id, workspace = %workspace_id, port, %why, "forward refused: not found");
        StatusCode::NOT_FOUND.into_response()
    };
    let Some(upper) = shared.host.registry.upper() else {
        return not_found(&"this engine has no workspaces");
    };
    let targets = match upper.forward_target(workspace_id.clone(), port).await {
        Ok(targets) => targets,
        Err(error) if error.code == ErrorCode::NotFound => return not_found(&error),
        Err(error) => {
            tracing::error!(%peer, workspace = %workspace_id, port, %error, "the ports could not be scanned for a forward");
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        }
    };
    let Some(counted) = shared.forwards.take(device_id, &workspace_id, port) else {
        tracing::warn!(%peer, device = device_id, workspace = %workspace_id, port, "forward refused: too many forwards or connections");
        return StatusCode::TOO_MANY_REQUESTS.into_response();
    };
    let upgrade = match upgrade {
        Ok(upgrade) => upgrade,
        Err(rejection) => return rejection.into_response(),
    };
    let mut tcp = None;
    for target in &targets {
        match tokio::time::timeout(HANDSHAKE_TIMEOUT, TcpStream::connect(target)).await {
            Ok(Ok(stream)) => {
                tcp = Some(stream);
                break;
            }
            Ok(Err(error)) => tracing::debug!(%target, %error, "a port of a forward took no connection"),
            Err(_) => tracing::debug!(%target, "a port of a forward did not answer in time"),
        }
    }
    let Some(tcp) = tcp else {
        return not_found(&"the port takes no connection on loopback");
    };
    tracing::info!(%peer, device = device_id, workspace = %workspace_id, port, "forward opened");
    let mut stopping = shared.host.stopping.clone();
    upgrade
        .max_message_size(FORWARD_CHUNK_BYTES)
        .max_frame_size(FORWARD_CHUNK_BYTES)
        .on_upgrade(move |socket: WebSocket| async move {
            let stop = async move {
                // A sender that is gone: the engine ends.
                let _ = stopping.wait_for(|stopping| *stopping).await;
            };
            let end = pump(socket, tcp, stop).await;
            tracing::info!(%peer, workspace = %workspace_id, port, end, "forward closed");
            drop(counted);
        })
}

/// What the pump needs from a WebSocket message. Two libraries, one for the
/// host and one for the client, have each their type.
pub(crate) trait Frame: Send + 'static {
    fn binary(bytes: Bytes) -> Self;
    fn ping() -> Self;
    fn part(self) -> Part;
}

pub(crate) enum Part {
    Data(Bytes),
    Pong,
    Close,
    /// A ping (the library answers it), or a frame with no meaning here.
    Nothing,
    /// A text message: a forward has none.
    Text,
}

impl Frame for axum::extract::ws::Message {
    fn binary(bytes: Bytes) -> Self {
        Self::Binary(bytes)
    }
    fn ping() -> Self {
        Self::Ping(Bytes::new())
    }
    fn part(self) -> Part {
        match self {
            Self::Binary(bytes) => Part::Data(bytes),
            Self::Pong(_) => Part::Pong,
            Self::Close(_) => Part::Close,
            Self::Ping(_) => Part::Nothing,
            Self::Text(_) => Part::Text,
        }
    }
}

impl Frame for tungstenite::Message {
    fn binary(bytes: Bytes) -> Self {
        Self::Binary(bytes)
    }
    fn ping() -> Self {
        Self::Ping(Bytes::new())
    }
    fn part(self) -> Part {
        match self {
            Self::Binary(bytes) => Part::Data(bytes),
            Self::Pong(_) => Part::Pong,
            Self::Close(_) => Part::Close,
            Self::Ping(_) | Self::Frame(_) => Part::Nothing,
            Self::Text(_) => Part::Text,
        }
    }
}

/// Moves the bytes between a WebSocket and a TCP connection until one side
/// ends, `stop` ends, or the peer gave no sign of life for `PING_TIMEOUT`. Returns why, for
/// the log.
///
/// Each direction moves one chunk at a time: it reads the next chunk only
/// after the one before was written to the other side. So a side that reads
/// slowly slows the other side down, and nothing queues here but one chunk
/// of `FORWARD_CHUNK_BYTES` for each direction.
///
/// When one side ends, every byte that was read from it was written to the
/// other side already. Then both are closed: no half-close.
pub(crate) async fn pump<S, M, E>(socket: S, tcp: TcpStream, stop: impl Future<Output = ()> + Send) -> &'static str
where
    S: Stream<Item = Result<M, E>> + Sink<M> + Unpin + Send,
    M: Frame,
{
    let (mut sink, mut stream) = socket.split();
    let (mut tcp_rx, mut tcp_tx) = tcp.into_split();
    // The last sign of life of the peer: any message from it.
    let alive_at = Mutex::new(Instant::now());
    let alive = || *alive_at.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Instant::now();
    // True while this side waits in its write to the port. It reads no
    // message then (one chunk at a time), so it sees no sign of life, and
    // the peer is not the one that is slow.
    let (writing, mut written) = tokio::sync::watch::channel(false);

    let down = async {
        let mut chunk = vec![0u8; FORWARD_CHUNK_BYTES];
        let mut ping = tokio::time::interval_at(tokio::time::Instant::now() + PING_INTERVAL, PING_INTERVAL);
        loop {
            tokio::select! {
                read = tcp_rx.read(&mut chunk) => match read {
                    Ok(0) => return "the port closed the connection",
                    Ok(count) => {
                        // `send` returns when the message is with the system.
                        if sink.send(M::binary(Bytes::copy_from_slice(&chunk[..count]))).await.is_err() {
                            return "the WebSocket failed";
                        }
                    }
                    Err(_) => return "the connection to the port failed",
                },
                _ = ping.tick() => {
                    if sink.send(M::ping()).await.is_err() {
                        return "the WebSocket failed";
                    }
                }
            }
        }
    };
    let up = async {
        loop {
            let part = stream.next().await.map(|message| message.map(Frame::part));
            if matches!(part, Some(Ok(_))) {
                alive();
            }
            match part {
                Some(Ok(Part::Data(bytes))) => {
                    writing.send_replace(true);
                    let wrote = tcp_tx.write_all(&bytes).await;
                    // The clock of the silence starts again from here.
                    alive();
                    writing.send_replace(false);
                    if wrote.is_err() {
                        return "the connection to the port failed";
                    }
                }
                Some(Ok(Part::Pong | Part::Nothing)) => {}
                Some(Ok(Part::Text)) => return "the peer sent a text message",
                Some(Ok(Part::Close)) | None => return "the peer closed the WebSocket",
                // A message over `FORWARD_CHUNK_BYTES` ends here too.
                Some(Err(_)) => return "the WebSocket failed",
            }
        }
    };
    let silence = async {
        // The peer sends a ping in each interval and answers each of ours:
        // `PING_TIMEOUT` with no message at all, and it is gone. Not while
        // this side waits in its write to the port: a port that reads
        // slowly (a paused download, a server at a breakpoint) slows the
        // forward down and does not end it. A peer that goes away in that
        // time is found by the write that fails, or after it by this clock.
        loop {
            if written.wait_for(|writing| !*writing).await.is_err() {
                return "the pump ended";
            }
            let waited = alive_at.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).elapsed();
            if waited >= PING_TIMEOUT {
                return "no sign of life of the peer in time";
            }
            tokio::select! {
                () = tokio::time::sleep(PING_TIMEOUT - waited) => {}
                _ = written.changed() => {}
            }
        }
    };
    let end = tokio::select! {
        end = down => end,
        end = up => end,
        end = silence => end,
        () = stop => "the engine stops",
    };
    // Both sides are closed, and each gets a moment to take what was
    // written to it: a socket that is dropped with unread input resets the
    // connection, and the other side can lose the last bytes with it.
    let close = async {
        let _ = tcp_tx.shutdown().await;
        let _ = sink.close().await;
        let ws_end =
            async { while matches!(stream.next().await.map(|m| m.map(Frame::part)), Some(Ok(part)) if !matches!(part, Part::Close)) {} };
        let tcp_end = async {
            let mut rest = [0u8; 4096];
            while matches!(tcp_rx.read(&mut rest).await, Ok(count) if count > 0) {}
        };
        tokio::join!(ws_end, tcp_end);
    };
    let _ = tokio::time::timeout(LAST_WORDS, close).await;
    end
}

/// Why a forward could not be opened on the host.
#[derive(Debug, thiserror::Error)]
pub enum ForwardError {
    /// The host answered in plain HTTP: 403 for the device or its token,
    /// 404 for the workspace or the port, 429 for the limits.
    #[error("the host refused the forward with HTTP {0}")]
    Refused(u16),
    #[error("the forward could not be opened: {0}")]
    Failed(String),
}

/// Where a forward goes, and as which device.
#[derive(Clone)]
pub struct ForwardTo {
    /// The address of the host engine, `<host>:<port>`.
    pub host: String,
    pub workspace_id: String,
    pub port: u16,
    pub device_id: String,
    pub token: String,
}

type ClientSocket = tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<TcpStream>>;

/// Opens the WebSocket of one connection of a forward. The device ID and
/// the token go in the header `Authorization`, never in the URL.
pub async fn dial(to: &ForwardTo) -> Result<ClientSocket, ForwardError> {
    use tungstenite::client::IntoClientRequest;
    let failed = |error: &dyn std::fmt::Display| ForwardError::Failed(error.to_string());
    let url = format!("ws://{}{FORWARD_PATH}/{}/{}", to.host, to.workspace_id, to.port);
    let mut request = url.into_client_request().map_err(|e| failed(&e))?;
    let mut bearer = header::HeaderValue::from_str(&format!("Bearer {}:{}", to.device_id, to.token)).map_err(|e| failed(&e))?;
    // Kept out of every debug print of the request.
    bearer.set_sensitive(true);
    request.headers_mut().insert(header::AUTHORIZATION, bearer);
    let config = tungstenite::protocol::WebSocketConfig::default()
        .max_message_size(Some(FORWARD_CHUNK_BYTES))
        .max_frame_size(Some(FORWARD_CHUNK_BYTES));
    let answer = tokio_tungstenite::connect_async_with_config(request, Some(config), false);
    match tokio::time::timeout(FORWARD_DIAL_TIMEOUT, answer).await {
        Ok(Ok((socket, _))) => Ok(socket),
        Ok(Err(tungstenite::Error::Http(response))) => Err(ForwardError::Refused(response.status().as_u16())),
        Ok(Err(error)) => Err(failed(&error)),
        Err(_) => Err(failed(&format!(
            "the host did not answer in {} seconds",
            FORWARD_DIAL_TIMEOUT.as_secs()
        ))),
    }
}

/// The client side of a forward (section 11.2, points 1, 2, 4 and 5): for
/// each TCP connection that `listener` accepts, one WebSocket to the host.
/// With `FORWARD_CONNECTIONS_MAX` connections open, one more is closed at
/// once. It returns when the listener fails.
pub async fn serve_client(listener: TcpListener, to: ForwardTo) -> std::io::Error {
    let room = Arc::new(tokio::sync::Semaphore::new(FORWARD_CONNECTIONS_MAX));
    loop {
        let (tcp, _) = match listener.accept().await {
            Ok(accepted) => accepted,
            Err(error) => return error,
        };
        let Ok(permit) = room.clone().try_acquire_owned() else {
            tracing::warn!(port = to.port, "a connection of a forward is closed: too many are open");
            continue;
        };
        let to = to.clone();
        tokio::spawn(async move {
            match dial(&to).await {
                Ok(socket) => {
                    pump(socket, tcp, std::future::pending()).await;
                }
                Err(error) => tracing::warn!(%error, port = to.port, "a connection of a forward could not be opened"),
            }
            drop(permit);
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e48_a_port_of_a_path_is_1_to_65535_in_plain_digits() {
        for (text, port) in [("1", Some(1)), ("3000", Some(3000)), ("65535", Some(65535))] {
            assert_eq!(port_of(text), port, "{text}");
        }
        for text in ["0", "65536", "", "080", "+80", "-1", "80 ", "8o", "٣٠٠٠", "99999999999"] {
            assert_eq!(port_of(text), None, "{text:?}");
        }
    }

    #[test]
    fn e48_the_bearer_header_holds_a_device_and_a_token() {
        let with = |values: &[&str]| {
            let mut headers = HeaderMap::new();
            for value in values {
                headers.append(header::AUTHORIZATION, value.parse().expect("a header value"));
            }
            headers
        };
        assert_eq!(bearer(&with(&["Bearer dev:tok"])), Some(("dev", "tok")));
        for bad in [
            &[][..],
            &["Bearer dev"],
            &["Basic dev:tok"],
            &["bearer dev:tok"],
            &["Bearer dev:tok", "Bearer dev:tok"],
        ] {
            assert_eq!(bearer(&with(bad)), None, "{bad:?}");
        }
    }

    #[test]
    fn e48_the_host_counts_the_forwards_and_their_connections() {
        let counts = Arc::new(Counts::default());
        let ws = "11111111-1111-4111-8111-111111111111";
        // One forward takes `FORWARD_CONNECTIONS_MAX` connections, and no more.
        let mut held: Vec<Counted> = (0..FORWARD_CONNECTIONS_MAX)
            .map(|_| counts.take("a", ws, 3000).expect("room"))
            .collect();
        assert!(counts.take("a", ws, 3000).is_none());
        // A connection that ended makes room.
        held.pop();
        held.push(counts.take("a", ws, 3000).expect("room again"));
        // A device has `FORWARDS_MAX` forwards, and no more. Another device has its own.
        for port in 1..FORWARDS_MAX as u16 {
            held.push(counts.take("a", ws, 3000 + port).expect("another forward"));
        }
        assert!(counts.take("a", ws, 9000).is_none());
        assert!(counts.take("b", ws, 9000).is_some());
        // The connections of a forward that is open are not new forwards.
        assert!(counts.take("a", ws, 3001).is_some());
        drop(held);
        assert!(counts.open.lock().expect("lock").is_empty());
    }
}
