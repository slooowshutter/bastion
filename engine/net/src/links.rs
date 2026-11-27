//! Part 20 (CONTRACTS-8.md section 20): the speed between this host and each
//! device of its tailnet. `read_tailnet` lists the devices that `tailscale
//! status` knows. `test_link` pings one with `tailscale ping`, then, when a
//! Bastion app of that device is connected, measures the speed both ways
//! over that app's own connection with `speed_probe` and `speed_echo`.
//!
//! The connection layer answers both commands: only it knows which device
//! is connected from which address.

use std::collections::HashMap;
use std::net::IpAddr;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use pitwall_core::{EngineError, limits};
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{self, ErrorCode, LinkPath};
use pitwall_term::registry::Caller;
use tokio::sync::{mpsc, oneshot};

use crate::conn;
use crate::devices::{CLI_DEVICE_ID, DeviceStore};

/// The tailnet links of one engine: the connections that came over the
/// tailnet, the probes that wait for their echo, and the last test of each
/// device. Every clone of a `DeviceStore` shares it.
#[derive(Debug, Default)]
pub struct Links {
    /// The `tailscale` program that the engine found at its start. Unset: the
    /// engine does not listen on the tailnet (the role `local`).
    program: OnceLock<String>,
    state: Mutex<State>,
    /// One test at a time: two at once would share the links and halve each
    /// other's speed.
    testing: tokio::sync::Mutex<()>,
}

#[derive(Debug, Default)]
struct State {
    /// The connections over the tailnet, by `Caller.connection`.
    live: HashMap<u64, Live>,
    /// The last probe of each burst, by its ID: the connection that must
    /// echo it, and who waits.
    waiting: HashMap<u32, (u64, oneshot::Sender<()>)>,
    next_probe: u32,
    /// The last test of each device, by the address that it was asked for.
    last: HashMap<IpAddr, pb::LinkTest>,
}

#[derive(Debug, Clone)]
struct Live {
    address: IpAddr,
    device_id: String,
    /// Its `hello` set `echoes`.
    echoes: bool,
    /// Weak: a test in flight must not keep a closed connection's writer.
    outbox: mpsc::WeakSender<bytes::Bytes>,
}

/// A connection over the tailnet, from its `welcome` to its end. Dropping it
/// takes the connection out, and ends the probes that wait for it.
pub struct Joined {
    links: Arc<Links>,
    connection: u64,
}

impl Drop for Joined {
    fn drop(&mut self) {
        let mut state = self.links.lock();
        state.live.remove(&self.connection);
        // A dropped sender wakes its waiter with "gone".
        state.waiting.retain(|_, (connection, _)| *connection != self.connection);
    }
}

impl Links {
    /// The `tailscale` program of this host, found by `TailscaleIdentity::load`.
    pub fn set_program(&self, program: &str) {
        if self.program.set(program.to_string()).is_err() {
            tracing::warn!(program, "the tailscale program of the links was already set");
        }
    }

    /// A connection over the tailnet from `address` is ready. `echoes`: its
    /// `hello` set it, on protocol 2 or more.
    pub(crate) fn join(self: &Arc<Self>, connection: u64, address: IpAddr, device_id: &str, echoes: bool, outbox: &conn::Outbox) -> Joined {
        let live = Live {
            address,
            device_id: device_id.to_string(),
            echoes,
            outbox: outbox.downgrade(),
        };
        self.lock().live.insert(connection, live);
        Joined {
            links: Arc::clone(self),
            connection,
        }
    }

    /// A `speed_echo` came on `connection`. One from another connection, or
    /// for a probe that nobody waits for, is dropped.
    pub(crate) fn echoed(&self, connection: u64, id: u32) {
        let mut state = self.lock();
        if state.waiting.get(&id).is_some_and(|(from, _)| *from == connection)
            && let Some((_, waiter)) = state.waiting.remove(&id)
        {
            // The test may have given up on its timeout: nobody to wake then.
            let _ = waiter.send(());
        }
    }

    /// Answers `read_tailnet` and `test_link`.
    pub async fn execute(&self, command: pb::Command, caller: &Caller, devices: &DeviceStore) -> pb::CommandResult {
        let result = match command.body {
            Some(Body::ReadTailnet(_)) => self.read(devices).await.map(Outcome::Tailnet),
            // An agent on the host speaks as `cli`: a test sends up to
            // hundreds of MB to a phone that may be on its cellular plan.
            Some(Body::TestLink(_)) if caller.device_id == CLI_DEVICE_ID => {
                Err(EngineError::new(ErrorCode::FailedPrecondition, "Use the app."))
            }
            Some(Body::TestLink(test)) => self.test(&test.address).await.map(Outcome::LinkTest),
            // `conn.rs` sends only the two commands above.
            _ => Err(EngineError::invalid("not a command of the tailnet")),
        };
        pb::CommandResult {
            command_id: command.command_id,
            result: Some(result.unwrap_or_else(|error| Outcome::Error(error.to_pb()))),
        }
    }

    async fn read(&self, devices: &DeviceStore) -> Result<pb::Tailnet, EngineError> {
        let status = self.status().await?;
        let names = device_names(devices).await;
        let state = self.lock();
        let apps: Vec<App> = state
            .live
            .values()
            .map(|live| App {
                address: live.address,
                name: names.get(&live.device_id).cloned().unwrap_or_else(|| "A Bastion app".to_string()),
                echoes: live.echoes,
            })
            .collect();
        Ok(tailnet_of(&status, &apps, &state.last))
    }

    async fn test(&self, address: &str) -> Result<pb::LinkTest, EngineError> {
        let address: IpAddr = address
            .parse()
            .ok()
            .filter(|ip| crate::ws::is_tailnet_address(*ip))
            .ok_or_else(|| EngineError::invalid("not an address of the tailnet"))?;
        let status = self.status().await?;
        let peer = peers_of(&status)
            .into_iter()
            .find(|peer| peer.addresses.contains(&address))
            .ok_or_else(|| EngineError::not_found("No device of this tailnet has this address."))?;
        let _one = self.testing.lock().await;
        let mut test = pb::LinkTest {
            address: address.to_string(),
            ..Default::default()
        };
        let mut notes = Vec::new();
        if !peer.online {
            notes.push("The device is offline.".to_string());
        } else {
            match self.ping(address).await {
                Ok(Some(pong)) => {
                    test.ping_ms = pong.ms;
                    test.path = pong.path as i32;
                    test.relay = pong.relay;
                }
                Ok(None) => notes.push("Tailscale's ping got no answer.".to_string()),
                Err(error) => {
                    tracing::warn!(%address, %error, "tailscale ping failed");
                    notes.push("Tailscale's ping failed.".to_string());
                }
            }
            // The newest connection that echoes, else any: it says why not.
            let live = {
                let state = self.lock();
                let mut of_device: Vec<(u64, Live)> = state
                    .live
                    .iter()
                    .filter(|(_, live)| peer.addresses.contains(&live.address))
                    .map(|(connection, live)| (*connection, live.clone()))
                    .collect();
                of_device.sort_by_key(|(connection, live)| (live.echoes, *connection));
                of_device.pop()
            };
            match live {
                // The list says it (`apps` is empty): the ping is all there is.
                None => {}
                Some((_, live)) if !live.echoes => {
                    notes.push("The Bastion app on this device is too old to measure the speed: update it.".to_string())
                }
                Some((connection, live)) => {
                    if let Err(error) = self.measure(connection, &live, &mut test).await {
                        tracing::warn!(%address, %error, "a speed test ended early");
                        notes.push(error.message);
                    }
                    // A burst that timed out left its waiter; tests run one at a time, so none is another's.
                    self.lock().waiting.retain(|_, (from, _)| *from != connection);
                }
            }
        }
        test.note = notes.join(" ");
        test.tested_ms = now_ms();
        tracing::info!(
            %address,
            ping_ms = test.ping_ms,
            down_bps = test.down_bps,
            up_bps = test.up_bps,
            note = test.note,
            "a link was tested"
        );
        self.lock().last.insert(address, test.clone());
        Ok(test)
    }

    /// The round trip of the app's connection, then each way. A way that
    /// does not end in `SPEED_WAY_TIMEOUT` stops the test.
    async fn measure(&self, connection: u64, live: &Live, test: &mut pb::LinkTest) -> Result<(), EngineError> {
        let slow = |what: &str| {
            EngineError::new(
                ErrorCode::Internal,
                format!(
                    "The {what} did not end in {} s: the link is very slow.",
                    limits::SPEED_WAY_TIMEOUT.as_secs()
                ),
            )
        };
        let rtt = tokio::time::timeout(limits::SPEED_WAY_TIMEOUT, async {
            let mut best = Duration::MAX;
            for _ in 0..limits::SPEED_RTT_PROBES {
                best = best.min(self.burst(connection, live, 1, 0, 0).await?);
            }
            Ok::<_, EngineError>(best)
        })
        .await
        .map_err(|_| slow("round trip"))??;
        test.app_rtt_ms = millis(rtt);
        test.down_bps = tokio::time::timeout(limits::SPEED_WAY_TIMEOUT, self.way(connection, live, rtt, true))
            .await
            .map_err(|_| slow("download"))??;
        test.up_bps = tokio::time::timeout(limits::SPEED_WAY_TIMEOUT, self.way(connection, live, rtt, false))
            .await
            .map_err(|_| slow("upload"))??;
        Ok(())
    }

    /// Bursts of `SPEED_CHUNK_BYTES` probes, 4 times larger each time, until
    /// one takes `SPEED_BURST_MIN` or is `SPEED_BURST_MAX_BYTES`. The speed is
    /// that burst's bytes over its time less one round trip.
    async fn way(&self, connection: u64, live: &Live, rtt: Duration, down: bool) -> Result<u64, EngineError> {
        let chunk = limits::SPEED_CHUNK_BYTES;
        let mut count = 1;
        loop {
            let (fill, answer) = if down { (chunk, 0) } else { (0, chunk) };
            let took = self.burst(connection, live, count, fill, answer).await?;
            let bytes = count * chunk;
            if took >= limits::SPEED_BURST_MIN || bytes >= limits::SPEED_BURST_MAX_BYTES {
                return Ok(bits_per_second(bytes, took.saturating_sub(rtt)));
            }
            count *= 4;
        }
    }

    /// Sends `count` probes back to back and waits for the echo of the last:
    /// the echoes of one connection come in order. At most
    /// `SPEED_WINDOW_CHUNKS` probes are out at once, so a burst of hundreds of
    /// MB never waits whole in a queue of the host or of the app: every half
    /// window, the probe one window back must have come back first.
    async fn burst(&self, connection: u64, live: &Live, count: usize, fill: usize, answer: usize) -> Result<Duration, EngineError> {
        let gone = || EngineError::new(ErrorCode::Internal, "The app's connection closed during the test.");
        let window = limits::SPEED_WINDOW_CHUNKS;
        let step = (window / 2).max(1);
        let first = {
            let mut state = self.lock();
            let first = state.next_probe;
            state.next_probe = first.wrapping_add(count as u32);
            first
        };
        // The probes whose echo is waited for: each `step`-th and the last.
        let mut marks: std::collections::VecDeque<(usize, oneshot::Receiver<()>)> = std::collections::VecDeque::new();
        let started = Instant::now();
        let filler = vec![0; fill];
        for n in 0..count {
            while marks.front().is_some_and(|(mark, _)| mark + window <= n) {
                if let Some((_, back)) = marks.pop_front() {
                    back.await.map_err(|_| gone())?;
                }
            }
            let id = first.wrapping_add(n as u32);
            if (n + 1) % step == 0 || n + 1 == count {
                let (waiter, back) = oneshot::channel();
                self.lock().waiting.insert(id, (connection, waiter));
                marks.push_back((n, back));
            }
            let probe = pb::SpeedProbe {
                id,
                answer_bytes: answer as u32,
                fill: filler.clone(),
            };
            let outbox = live.outbox.upgrade().ok_or_else(gone)?;
            conn::send(&outbox, FromHost::SpeedProbe(probe)).await.map_err(|_| gone())?;
        }
        for (_, back) in marks {
            back.await.map_err(|_| gone())?;
        }
        Ok(started.elapsed())
    }

    async fn status(&self) -> Result<serde_json::Value, EngineError> {
        let program = self.program()?;
        crate::ws::json_of(program, &["status", "--json"]).await
    }

    /// The last pong of `tailscale ping`: its path, and the shortest time
    /// on that path. `None`: no pong.
    async fn ping(&self, address: IpAddr) -> Result<Option<Pong>, EngineError> {
        let program = self.program()?;
        let count = limits::SPEED_PINGS.to_string();
        let address = address.to_string();
        let run = tokio::process::Command::new(program)
            .args(["ping", "--c", &count, "--timeout", "2s", &address])
            .stdin(std::process::Stdio::null())
            .kill_on_drop(true)
            .output();
        let output = tokio::time::timeout(limits::SPEED_PING_TIMEOUT, run)
            .await
            .map_err(|_| EngineError::internal("tailscale ping", "no end in time"))?
            .map_err(|e| EngineError::internal("running tailscale ping", e))?;
        // It ends with 1 when no direct path was found, after its pongs.
        Ok(pong_of(&String::from_utf8_lossy(&output.stdout)))
    }

    fn program(&self) -> Result<&str, EngineError> {
        self.program
            .get()
            .map(String::as_str)
            .ok_or_else(|| EngineError::new(ErrorCode::FailedPrecondition, "This engine does not listen on the tailnet."))
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// A Bastion app connected over the tailnet, for the list.
struct App {
    address: IpAddr,
    name: String,
    echoes: bool,
}

/// One peer of `tailscale status --json`.
#[derive(Debug, PartialEq)]
struct Peer {
    name: String,
    os: String,
    addresses: Vec<IpAddr>,
    online: bool,
    path: LinkPath,
    relay: String,
}

#[derive(Debug, PartialEq)]
struct Pong {
    ms: u32,
    path: LinkPath,
    relay: String,
}

fn tailnet_of(status: &serde_json::Value, apps: &[App], last: &HashMap<IpAddr, pb::LinkTest>) -> pb::Tailnet {
    let mut peers = peers_of(status);
    peers.sort_by(|a, b| b.online.cmp(&a.online).then_with(|| a.name.cmp(&b.name)));
    let devices = peers
        .into_iter()
        .map(|peer| {
            let of_peer: Vec<&App> = apps.iter().filter(|app| peer.addresses.contains(&app.address)).collect();
            let mut names: Vec<String> = of_peer.iter().map(|app| app.name.clone()).collect();
            names.sort();
            names.dedup();
            // IPv4 first: the address people know.
            let address = peer.addresses.iter().find(|a| a.is_ipv4()).or(peer.addresses.first());
            pb::TailnetDevice {
                last: peer.addresses.iter().find_map(|a| last.get(a)).cloned(),
                address: address.map(IpAddr::to_string).unwrap_or_default(),
                name: peer.name,
                os: peer.os,
                online: peer.online,
                path: peer.path as i32,
                relay: peer.relay,
                testable: of_peer.iter().any(|app| app.echoes),
                apps: names,
            }
        })
        .collect();
    pb::Tailnet {
        host: short_name(&status["Self"]),
        devices,
    }
}

fn peers_of(status: &serde_json::Value) -> Vec<Peer> {
    let Some(peers) = status["Peer"].as_object() else {
        return Vec::new();
    };
    peers
        .values()
        .map(|peer| {
            let text = |key: &str| peer[key].as_str().unwrap_or_default().to_string();
            // `tailscale status` prints the same: "direct <address>" when it
            // has one, else "relay <region>", and only for an active peer.
            let (path, relay) = if !text("CurAddr").is_empty() {
                (LinkPath::Direct, String::new())
            } else if !text("PeerRelay").is_empty() {
                (LinkPath::Relay, "peer relay".to_string())
            } else if peer["Active"].as_bool() == Some(true) && !text("Relay").is_empty() {
                (LinkPath::Relay, text("Relay"))
            } else {
                (LinkPath::Unspecified, String::new())
            };
            Peer {
                name: short_name(peer),
                os: text("OS"),
                addresses: peer["TailscaleIPs"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|ip| ip.as_str()?.parse().ok())
                    .collect(),
                // A node whose key expired stays in the map, and is unreachable.
                online: peer["Online"].as_bool() == Some(true) && peer["Expired"].as_bool() != Some(true),
                path,
                relay,
            }
        })
        .collect()
}

/// The first label of the DNS name, as `tailscale status` prints it; else
/// the computer's name (an iPhone says "localhost" there).
fn short_name(node: &serde_json::Value) -> String {
    let dns = node["DNSName"].as_str().unwrap_or_default();
    match dns.split('.').next().filter(|label| !label.is_empty()) {
        Some(label) => label.to_string(),
        None => node["HostName"].as_str().unwrap_or_default().to_string(),
    }
}

/// Reads lines such as "pong from charlot (100.86.226.24) via
/// 176.130.165.0:41642 in 7ms" and "... via DERP(par) in 39ms". The first
/// pongs go through a relay while Tailscale looks for a direct path, so the
/// last one says the path.
fn pong_of(output: &str) -> Option<Pong> {
    let pongs: Vec<Pong> = output
        .lines()
        .filter(|line| line.starts_with("pong from "))
        .filter_map(|line| {
            let (_, after) = line.split_once(" via ")?;
            let (via, time) = after.rsplit_once(" in ")?;
            let (path, relay) = if let Some(region) = via.strip_prefix("DERP(") {
                (LinkPath::Relay, region.trim_end_matches(')').to_string())
            } else if via.starts_with("peer-relay") {
                (LinkPath::Relay, "peer relay".to_string())
            } else {
                (LinkPath::Direct, String::new())
            };
            Some(Pong {
                ms: millis_of(time.trim())?,
                path,
                relay,
            })
        })
        .collect();
    let last = pongs.last()?;
    let ms = pongs.iter().filter(|p| p.path == last.path).map(|p| p.ms).min().unwrap_or(last.ms);
    Some(Pong {
        ms,
        path: last.path,
        relay: last.relay.clone(),
    })
}

/// A Go duration as `tailscale ping` prints it: "7ms", "1.234s", "850µs".
fn millis_of(time: &str) -> Option<u32> {
    let (number, scale) = if let Some(ms) = time.strip_suffix("ms") {
        (ms, 1.0)
    } else if let Some(us) = time.strip_suffix("µs").or_else(|| time.strip_suffix("us")) {
        (us, 0.001)
    } else {
        (time.strip_suffix('s')?, 1000.0)
    };
    let ms = number.parse::<f64>().ok()? * scale;
    // Under a millisecond is said as 1: 0 means no pong.
    Some((ms.round() as u32).max(1))
}

fn bits_per_second(bytes: usize, took: Duration) -> u64 {
    let seconds = took.max(Duration::from_millis(1)).as_secs_f64();
    (bytes as f64 * 8.0 / seconds) as u64
}

fn millis(took: Duration) -> u32 {
    u32::try_from(took.as_millis()).unwrap_or(u32::MAX).max(1)
}

/// The names of the devices of the store, by ID. A store that cannot be read
/// gives no names: the list still shows, and the log says why.
async fn device_names(devices: &DeviceStore) -> HashMap<String, String> {
    let devices = devices.clone();
    match tokio::task::spawn_blocking(move || devices.list()).await {
        Ok(Ok(list)) => list.into_iter().map(|device| (device.device_id, device.name)).collect(),
        Ok(Err(error)) => {
            tracing::warn!(%error, "the devices were not read for the tailnet list");
            HashMap::new()
        }
        Err(error) => {
            tracing::warn!(%error, "the read of the devices did not finish");
            HashMap::new()
        }
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The output of `tailscale status --json` on a MacBook on 27 Nov 2026,
    /// cut to the fields that are read.
    fn status() -> serde_json::Value {
        serde_json::json!({
            "BackendState": "Running",
            "Self": { "DNSName": "charlot.tailf0af17.ts.net.", "HostName": "Charlot", "OS": "macOS" },
            "Peer": {
                "a": { "DNSName": "iphone181.tailf0af17.ts.net.", "HostName": "localhost", "OS": "iOS",
                       "TailscaleIPs": ["100.75.197.11", "fd7a:115c:a1e0::e63a:c50c"],
                       "CurAddr": "", "Relay": "par", "PeerRelay": "", "Active": true, "Online": true },
                "b": { "DNSName": "marcs-macbook-pro-1.tailf0af17.ts.net.", "HostName": "Marc’s MacBook Pro", "OS": "macOS",
                       "TailscaleIPs": ["fd7a:115c:a1e0::bd3a:8f16", "100.113.143.21"],
                       "CurAddr": "176.130.165.0:41642", "Relay": "par", "Active": true, "Online": true },
                "c": { "DNSName": "squires-mac-mini-1.tailf0af17.ts.net.", "HostName": "Squire’s Mac mini", "OS": "macOS",
                       "TailscaleIPs": ["100.103.209.24"], "CurAddr": "", "Relay": "nyc", "Active": false, "Online": true },
                "d": { "DNSName": "marcs-macbook-pro.tailf0af17.ts.net.", "OS": "macOS",
                       "TailscaleIPs": ["100.64.33.36"], "Online": true, "Expired": true },
                "e": { "DNSName": "", "HostName": "old-box", "OS": "linux", "TailscaleIPs": ["100.77.224.122"], "Online": false }
            }
        })
    }

    #[test]
    fn e2001_the_list_has_every_peer_online_first_with_its_path_and_apps() {
        let phone: IpAddr = "100.75.197.11".parse().expect("v4");
        let mac_v6: IpAddr = "fd7a:115c:a1e0::bd3a:8f16".parse().expect("v6");
        let apps = [
            App {
                address: phone,
                name: "Marc's iPhone".into(),
                echoes: false,
            },
            App {
                address: mac_v6,
                name: "MacBook".into(),
                echoes: true,
            },
        ];
        let mut last = HashMap::new();
        let test = pb::LinkTest {
            address: "100.113.143.21".into(),
            down_bps: 9,
            ..Default::default()
        };
        last.insert("100.113.143.21".parse().expect("v4"), test.clone());
        let tailnet = tailnet_of(&status(), &apps, &last);
        assert_eq!(tailnet.host, "charlot");
        let rows: Vec<(&str, &str, bool, i32, &str)> = tailnet
            .devices
            .iter()
            .map(|d| (d.name.as_str(), d.address.as_str(), d.online, d.path, d.relay.as_str()))
            .collect();
        assert_eq!(
            rows,
            [
                ("iphone181", "100.75.197.11", true, LinkPath::Relay as i32, "par"),
                ("marcs-macbook-pro-1", "100.113.143.21", true, LinkPath::Direct as i32, ""),
                // Idle: Tailscale does not know the path until something is sent.
                ("squires-mac-mini-1", "100.103.209.24", true, LinkPath::Unspecified as i32, ""),
                // An expired key is offline; no DNS name falls back to the computer's name.
                ("marcs-macbook-pro", "100.64.33.36", false, LinkPath::Unspecified as i32, ""),
                ("old-box", "100.77.224.122", false, LinkPath::Unspecified as i32, ""),
            ]
        );
        let phone_row = &tailnet.devices[0];
        assert_eq!(phone_row.apps, ["Marc's iPhone"]);
        assert!(!phone_row.testable, "an app that does not echo cannot be tested");
        let mac_row = &tailnet.devices[1];
        assert!(mac_row.testable, "an app connected on the IPv6 address counts");
        assert_eq!(mac_row.last, Some(test));
        assert!(tailnet.devices[2].apps.is_empty());
    }

    #[test]
    fn e2001_the_ping_keeps_the_path_of_the_last_pong() {
        let relayed_then_direct = "pong from charlot (100.86.226.24) via DERP(par) in 48ms\n\
             pong from charlot (100.86.226.24) via DERP(par) in 31ms\n\
             pong from charlot (100.86.226.24) via 176.130.165.0:41642 in 9ms\n";
        assert_eq!(
            pong_of(relayed_then_direct),
            Some(Pong {
                ms: 9,
                path: LinkPath::Direct,
                relay: String::new()
            })
        );
        let relayed = "pong from iphone181 (100.75.197.11) via DERP(par) in 39ms\n\
             pong from iphone181 (100.75.197.11) via DERP(par) in 21ms\n\
             2026/11/27 12:31:59 direct connection not established\n";
        assert_eq!(
            pong_of(relayed),
            Some(Pong {
                ms: 21,
                path: LinkPath::Relay,
                relay: "par".into()
            })
        );
        let peer_relay = "pong from box (100.1.2.3) via peer-relay(1.2.3.4:7000:vni:5) in 1.25s\n";
        assert_eq!(
            pong_of(peer_relay),
            Some(Pong {
                ms: 1250,
                path: LinkPath::Relay,
                relay: "peer relay".into()
            })
        );
        assert_eq!(pong_of("2026/11/27 12:31:59 peer's node key has expired\n"), None);
        assert_eq!(millis_of("850µs"), Some(1));
        assert_eq!(millis_of("soon"), None);
    }

    #[test]
    fn e2001_the_speed_is_the_bytes_over_the_time() {
        assert_eq!(bits_per_second(1_000_000, Duration::from_secs(1)), 8_000_000);
        // A time of 0 (a burst faster than the round trip) never divides by 0.
        assert_eq!(bits_per_second(1_000, Duration::ZERO), 8_000_000);
    }
}
