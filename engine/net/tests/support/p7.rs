//! Shared change S1 (lead). What the acceptance tests of the engine cards of
//! part 7 share: the test vectors of CONTRACTS-7.md 3.3, the inputs of 3.3
//! built by hand, a device key and a phone made with `ring` alone, a host on
//! the local socket and on a loopback WebSocket, and a raw carrier.
//!
//! Nothing here calls `keys.rs`, so a test that checks the host against
//! these helpers does not check the host against itself. Included by
//! `#[path = "support/p7.rs"] mod p7;`.
#![allow(dead_code)]

use std::net::{IpAddr, SocketAddr};
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::time::Duration;

use bytes::Bytes;
use pitwall_core::Paths;
use pitwall_net::carrier::{CarrierRx, CarrierTx};
use pitwall_net::client::{self, Client, Credentials, WsClientRx, WsClientTx};
use pitwall_net::conn::{self, Host, PeerInfo, Via};
use pitwall_net::devices::{CLI_DEVICE_ID, DeviceStore, PairedDevice};
use pitwall_net::local::{self, LocalListener, LocalRx, LocalTx};
use pitwall_net::pairing::{Ask, Claim, NewOffer, PairBook, PendingParts};
use pitwall_net::ws::{self, PeerIdentity};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::message::{HostFrame, decode_host, encode_client};
use pitwall_protocol::pb;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_term::registry::{Registry, RegistryOptions};
use ring::signature::{ECDSA_P256_SHA256_FIXED, ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair, UnparsedPublicKey};
use tokio::sync::{broadcast, watch};

pub const PATIENCE: Duration = Duration::from_secs(20);
pub const BUILD: &str = pitwall_core::BUILD;
/// The host name of every test host but one: 15 characters, 17 UTF-8 bytes.
pub const HOST_NAME: &str = "Marc\u{2019}s Mac mini";
/// The name of the phone of the vectors: 13 characters, 15 UTF-8 bytes.
pub const PHONE_NAME: &str = "Marc\u{2019}s iPhone";
/// What `Owner::machine_name` answers (CONTRACTS-7.md 4.3 step 9).
pub const MACHINE: &str = "marcs-iphone";
/// `PAIR_OFFER_TTL` in milliseconds.
pub const TTL_MS: u64 = pitwall_core::limits::PAIR_OFFER_TTL.as_millis() as u64;
/// A time on the clock of a test: 14 Nov 2026.
pub const T0: u64 = 1_794_400_000_000;

// ------------------------------------------------------------------ vectors

pub fn hx(text: &str) -> Vec<u8> {
    hex::decode(text).unwrap_or_else(|e| panic!("not hex: {text}: {e}"))
}

/// One key pair of the vectors.
pub struct VectorKey {
    pub pkcs8: Vec<u8>,
    pub scalar: Vec<u8>,
    pub public: Vec<u8>,
}

/// One row of the table of 3.3: its input, and its HMAC or its signature.
pub struct Row {
    pub input: Vec<u8>,
    pub output: Vec<u8>,
}

/// `tests/fixtures/keys/vectors.json` (CONTRACTS-7.md 3.3).
pub struct Vectors {
    pub host: VectorKey,
    pub device: VectorKey,
    pub code: String,
    pub typed: String,
    pub host_id: String,
    pub device_id: String,
    pub client_nonce: Vec<u8>,
    pub host_nonce: Vec<u8>,
    pub expires_ms: u64,
    pub addresses: Vec<IpAddr>,
    pub name: String,
    pub host_name: String,
    pub kind: i32,
    pub outcome: i32,
    pub reject_code: i32,
    pub pair_key_input: Vec<u8>,
    pub pair_key: Vec<u8>,
    pub request_proof: Row,
    pub pending_proof: Row,
    pub cancel_proof: Row,
    pub pair_result: Row,
    pub host_proof: Row,
    pub device_proof: Row,
    pub reject: Row,
    pub short_signature: Vec<u8>,
    pub host_fingerprint: String,
}

impl Vectors {
    /// The addresses as a frame holds them.
    pub fn address_bytes(&self) -> Vec<Vec<u8>> {
        self.addresses.iter().map(|ip| ip_bytes(*ip)).collect()
    }
}

pub fn vectors_path() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/keys/vectors.json")
}

pub fn vectors() -> Vectors {
    let text = std::fs::read(vectors_path()).expect("tests/fixtures/keys/vectors.json");
    let v: serde_json::Value = serde_json::from_slice(&text).expect("the vectors are JSON");
    let s = |key: &str| v[key].as_str().unwrap_or_else(|| panic!("no {key}")).to_string();
    let key = |name: &str| VectorKey {
        pkcs8: hx(v[name]["pkcs8"].as_str().expect("pkcs8")),
        scalar: hx(v[name]["scalar"].as_str().expect("scalar")),
        public: hx(v[name]["public"].as_str().expect("public")),
    };
    let row = |name: &str, out: &str| Row {
        input: hx(v[name]["input"].as_str().expect("input")),
        output: hx(v[name][out].as_str().expect("output")),
    };
    Vectors {
        host: key("host"),
        device: key("device"),
        code: s("code"),
        typed: s("typed"),
        host_id: s("host_id"),
        device_id: s("device_id"),
        client_nonce: hx(&s("client_nonce")),
        host_nonce: hx(&s("host_nonce")),
        expires_ms: v["expires_ms"].as_u64().expect("expires_ms"),
        addresses: v["addresses"]
            .as_array()
            .expect("addresses")
            .iter()
            .map(|a| a.as_str().expect("an address").parse().expect("an IP"))
            .collect(),
        name: s("name"),
        host_name: s("host_name"),
        kind: v["kind"].as_i64().expect("kind") as i32,
        outcome: v["outcome"].as_i64().expect("outcome") as i32,
        reject_code: v["reject_code"].as_i64().expect("reject_code") as i32,
        pair_key_input: hx(v["pair_key"]["input"].as_str().expect("pair key input")),
        pair_key: hx(v["pair_key"]["sha256"].as_str().expect("pair key")),
        request_proof: row("request_proof", "hmac"),
        pending_proof: row("pending_proof", "hmac"),
        cancel_proof: row("cancel_proof", "hmac"),
        pair_result: row("pair_result", "signature"),
        host_proof: row("host_proof", "signature"),
        device_proof: row("device_proof", "signature"),
        reject: row("reject", "signature"),
        short_signature: hx(v["short_signature"]["signature"].as_str().expect("short signature")),
        host_fingerprint: s("host_fingerprint"),
    }
}

/// `tests/fixtures/keys/names.json` (CONTRACTS-7.md section 1, "Name
/// rule"): each name with its answer, `ok`, `empty`, `too long` or
/// `forbidden U+XXXX`.
pub fn names() -> Vec<(String, String)> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/keys/names.json");
    let text = std::fs::read(&path).expect("tests/fixtures/keys/names.json");
    let list: Vec<serde_json::Value> = serde_json::from_slice(&text).expect("the names are JSON");
    list.iter()
        .map(|entry| {
            let field = |key: &str| entry[key].as_str().unwrap_or_else(|| panic!("no {key} in {entry}")).to_string();
            (field("name"), field("answer"))
        })
        .collect()
}

// ------------------------------------------------------------- with `ring`

pub fn ip_bytes(ip: IpAddr) -> Vec<u8> {
    match ip {
        IpAddr::V4(v4) => v4.octets().to_vec(),
        IpAddr::V6(v6) => v6.octets().to_vec(),
    }
}

pub fn sha256(data: &[u8]) -> Vec<u8> {
    ring::digest::digest(&ring::digest::SHA256, data).as_ref().to_vec()
}

/// The pair key of 3.3, by hand.
pub fn pair_key(code: &str) -> Vec<u8> {
    sha256(&[b"pitwall-v2-pair-key".as_slice(), code.as_bytes()].concat())
}

pub fn hmac(key: &[u8], input: &[u8]) -> Vec<u8> {
    ring::hmac::sign(&ring::hmac::Key::new(ring::hmac::HMAC_SHA256, key), input)
        .as_ref()
        .to_vec()
}

/// True when `signature` (`r ‖ s`) of `input` verifies with `public`.
pub fn verifies(public: &[u8], input: &[u8], signature: &[u8]) -> bool {
    UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, public)
        .verify(input, signature)
        .is_ok()
}

pub fn random_bytes(count: usize) -> Vec<u8> {
    (0..count).map(|_| rand::random::<u8>()).collect()
}

/// The inputs of the table of 3.3, built by hand from the contract.
pub mod input {
    fn id(text: &str) -> &[u8] {
        assert_eq!(text.len(), 36, "an ID of 36 bytes: {text}");
        text.as_bytes()
    }

    pub fn a(addresses: &[Vec<u8>]) -> Vec<u8> {
        let mut out = vec![addresses.len() as u8];
        for address in addresses {
            out.push(address.len() as u8);
            out.extend_from_slice(address);
        }
        out
    }

    pub fn n(text: &str) -> Vec<u8> {
        let mut out = vec![text.len() as u8];
        out.extend_from_slice(text.as_bytes());
        out
    }

    pub fn request(device_id: &str, kind: i32, device_key: &[u8], client_nonce: &[u8], name: &str) -> Vec<u8> {
        [
            b"pitwall-v2-pair-request".as_slice(),
            id(device_id),
            &[kind as u8],
            device_key,
            client_nonce,
            &n(name),
        ]
        .concat()
    }

    /// The pending proof input of a `pair_pending`, for this device.
    pub fn pending(pending: &super::pb::PairPending, device_id: &str, device_key: &[u8], client_nonce: &[u8]) -> Vec<u8> {
        [
            b"pitwall-v2-pair-pending".as_slice(),
            id(&pending.host_id),
            &pending.host_key,
            id(device_id),
            device_key,
            client_nonce,
            &pending.host_nonce,
            &pending.expires_ms.to_be_bytes(),
            &a(&pending.addresses),
            &n(&pending.host_name),
        ]
        .concat()
    }

    pub fn cancel(host_id: &str, device_id: &str, client_nonce: &[u8], host_nonce: &[u8]) -> Vec<u8> {
        [
            b"pitwall-v2-pair-cancel".as_slice(),
            id(host_id),
            id(device_id),
            client_nonce,
            host_nonce,
        ]
        .concat()
    }

    pub fn result(host_id: &str, device_id: &str, device_key: &[u8], client_nonce: &[u8], host_nonce: &[u8], outcome: i32) -> Vec<u8> {
        [
            b"pitwall-v2-pair-result".as_slice(),
            id(host_id),
            id(device_id),
            device_key,
            client_nonce,
            host_nonce,
            &[outcome as u8],
        ]
        .concat()
    }

    pub fn host_proof(host_id: &str, client_nonce: &[u8], host_nonce: &[u8], addresses: &[Vec<u8>]) -> Vec<u8> {
        [
            b"pitwall-v2-host-proof".as_slice(),
            id(host_id),
            client_nonce,
            host_nonce,
            &a(addresses),
        ]
        .concat()
    }

    pub fn device_proof(host_id: &str, host_key: &[u8], device_id: &str, client_nonce: &[u8], host_nonce: &[u8]) -> Vec<u8> {
        [
            b"pitwall-v2-device-proof".as_slice(),
            id(host_id),
            host_key,
            id(device_id),
            client_nonce,
            host_nonce,
        ]
        .concat()
    }

    pub fn reject(host_id: &str, client_nonce: &[u8], host_nonce: &[u8], code: i32) -> Vec<u8> {
        [
            b"pitwall-v2-reject".as_slice(),
            id(host_id),
            client_nonce,
            host_nonce,
            &[code as u8],
        ]
        .concat()
    }
}

/// A P-256 key pair of a device, with `ring`.
pub struct DeviceKey {
    pair: EcdsaKeyPair,
    pub pkcs8: Vec<u8>,
    pub public: Vec<u8>,
}

impl DeviceKey {
    pub fn from_pkcs8(pkcs8: &[u8]) -> DeviceKey {
        let rng = ring::rand::SystemRandom::new();
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, pkcs8, &rng).expect("ring reads the key");
        let public = pair.public_key().as_ref().to_vec();
        DeviceKey {
            pair,
            pkcs8: pkcs8.to_vec(),
            public,
        }
    }

    pub fn generate() -> DeviceKey {
        let rng = ring::rand::SystemRandom::new();
        let pkcs8 = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &rng).expect("a new key");
        DeviceKey::from_pkcs8(pkcs8.as_ref())
    }

    pub fn sign(&self, message: &[u8]) -> Vec<u8> {
        let rng = ring::rand::SystemRandom::new();
        self.pair.sign(&rng, message).expect("signs").as_ref().to_vec()
    }
}

/// A phone that pairs, with everything that it sends.
pub struct Phone {
    pub device_id: String,
    pub key: DeviceKey,
    pub name: String,
    pub kind: i32,
    pub client_nonce: Vec<u8>,
}

impl Phone {
    /// A new phone: a new ID, a new key, a new nonce, kind `PHONE`.
    pub fn new(name: &str) -> Phone {
        Phone {
            device_id: new_id(),
            key: DeviceKey::generate(),
            name: name.to_string(),
            kind: pb::DeviceKind::Phone as i32,
            client_nonce: random_bytes(32),
        }
    }

    /// The phone of the vectors.
    pub fn of_vectors(v: &Vectors) -> Phone {
        Phone {
            device_id: v.device_id.clone(),
            key: DeviceKey::from_pkcs8(&v.device.pkcs8),
            name: v.name.clone(),
            kind: v.kind,
            client_nonce: v.client_nonce.clone(),
        }
    }

    pub fn proof(&self, code: &str) -> Vec<u8> {
        let request = input::request(&self.device_id, self.kind, &self.key.public, &self.client_nonce, &self.name);
        hmac(&pair_key(code), &request)
    }

    /// The `pair_request` of this phone for `code` (4.3).
    pub fn request(&self, code: &str) -> pb::PairRequest {
        pb::PairRequest {
            protocol: 2,
            protocol_min: 2,
            build: BUILD.to_string(),
            device_id: self.device_id.clone(),
            name: self.name.clone(),
            kind: self.kind,
            public_key: self.key.public.clone(),
            client_nonce: self.client_nonce.clone(),
            proof: self.proof(code),
        }
    }

    pub fn claim(&self, code: &str) -> Claim {
        Claim {
            device_id: self.device_id.clone(),
            public_key: self.key.public.clone(),
            client_nonce: self.client_nonce.clone(),
            proof: self.proof(code),
        }
    }

    /// What `pair_wire.rs` gives the book for this phone.
    pub fn ask(&self, code: &str, peer: &str) -> Ask {
        Ask {
            claim: self.claim(code),
            name: self.name.clone(),
            kind: pb::DeviceKind::try_from(self.kind).unwrap_or(pb::DeviceKind::Unspecified),
            machine: MACHINE.to_string(),
            peer: peer.parse().expect("an IP"),
        }
    }

    /// True when the proof of `pending` holds with the pair key of `code`.
    pub fn pending_holds(&self, code: &str, pending: &pb::PairPending) -> bool {
        let bytes = input::pending(pending, &self.device_id, &self.key.public, &self.client_nonce);
        hmac(&pair_key(code), &bytes) == pending.proof
    }

    pub fn cancel_proof(&self, code: &str, pending: &pb::PairPending) -> Vec<u8> {
        hmac(
            &pair_key(code),
            &input::cancel(&pending.host_id, &self.device_id, &self.client_nonce, &pending.host_nonce),
        )
    }

    /// True when `result` is signed with the `host_key` of `pending`.
    pub fn result_holds(&self, pending: &pb::PairPending, result: &pb::PairResult) -> bool {
        let bytes = input::result(
            &pending.host_id,
            &self.device_id,
            &self.key.public,
            &self.client_nonce,
            &pending.host_nonce,
            result.outcome,
        );
        verifies(&pending.host_key, &bytes, &result.signature)
    }

    /// The device as the host stores it after "Allow".
    pub fn paired(&self, approved_by: &str, paired_ms: u64) -> PairedDevice {
        PairedDevice {
            device_id: self.device_id.clone(),
            name: self.name.clone(),
            kind: pb::DeviceKind::try_from(self.kind).unwrap_or(pb::DeviceKind::Unspecified),
            public_key: self.key.public.clone(),
            paired_ms,
            approved_by: approved_by.to_string(),
        }
    }
}

// --------------------------------------------------------------- the host

/// Every peer is the owner, and its machine is `MACHINE`.
pub struct Owner;

impl PeerIdentity for Owner {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }

    async fn machine_name(&self, _peer: SocketAddr) -> String {
        MACHINE.to_string()
    }
}

/// A registry in `root`, with no upper engine.
pub async fn registry_in(root: &std::path::Path) -> Registry {
    let mut options = RegistryOptions::new(Paths::new(root));
    options.shell = vec!["/bin/sh".into()];
    Registry::load(options).await.expect("the registry loads")
}

/// A host with the host key of the vectors in `state/host_key.p8`, a token
/// device, the local socket, and a loopback WebSocket listener.
pub struct TestHost {
    pub dir: tempfile::TempDir,
    stopping: watch::Sender<bool>,
    pub paths: Paths,
    pub ws: SocketAddr,
    pub registry: Registry,
    pub devices: DeviceStore,
    pub host: Host,
    /// A token device of this host (the Mac app).
    pub mac: Credentials,
}

impl TestHost {
    pub async fn start() -> TestHost {
        TestHost::start_named(HOST_NAME).await
    }

    pub async fn start_named(name: &str) -> TestHost {
        let dir = tempfile::Builder::new().prefix("pw7").tempdir_in("/tmp").expect("temp dir in /tmp");
        let paths = Paths::new(dir.path());
        std::fs::create_dir_all(paths.state()).expect("the state folder");
        std::fs::set_permissions(paths.state(), std::fs::Permissions::from_mode(0o700)).expect("mode");
        let key_file = paths.state().join("host_key.p8");
        std::fs::write(&key_file, vectors().host.pkcs8).expect("the host key file");
        std::fs::set_permissions(&key_file, std::fs::Permissions::from_mode(0o600)).expect("mode");
        let registry = registry_in(dir.path()).await;
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let mac_id = new_id();
        let token = devices.issue(&mac_id, "Mac").expect("a token");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: name.into(),
            build: BUILD.into(),
            devices: devices.clone(),
            registry: registry.clone(),
            stopping: stopped,
        };
        let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
        let local_host = host.clone();
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "local test client".into(), Via::Local, local_host.clone()));
            }
        });
        let ws = ws::listen_on_loopback_for_tests(Owner, host.clone())
            .await
            .expect("the test listener");
        TestHost {
            dir,
            stopping,
            paths,
            ws,
            registry,
            devices,
            host,
            mac: Credentials {
                device_id: mac_id,
                token,
                build: BUILD.into(),
            },
        }
    }

    pub fn book(&self) -> &PairBook {
        self.devices.pair_book()
    }

    /// A clock that the test moves, starting at `T0`.
    pub fn fixed_clock(&self) -> std::sync::Arc<std::sync::atomic::AtomicU64> {
        let time = std::sync::Arc::new(std::sync::atomic::AtomicU64::new(T0));
        let read = time.clone();
        self.book()
            .set_clock(std::sync::Arc::new(move || read.load(std::sync::atomic::Ordering::SeqCst)));
        time
    }

    /// A new offer, made by the tool on the local socket.
    pub fn begin(&self) -> NewOffer {
        self.book().begin(self.book().now(), CLI_DEVICE_ID, &self.registry)
    }

    pub fn parts(&self) -> PendingParts {
        PendingParts {
            host_id: self.registry.host_id(),
            host_name: self.host.name.clone(),
            host_key: vectors().host.public,
        }
    }

    /// The offer of the snapshot of the `host` stream now.
    pub fn offer(&self) -> Option<pb::PairOfferInfo> {
        self.registry.subscribe_host().snapshot.pair_offer
    }

    pub fn events(&self) -> Events {
        Events(self.registry.subscribe_host().events)
    }

    pub async fn raw_ws(&self) -> Raw {
        let url = format!("ws://{}{}", self.ws, ws::SOCKET_PATH);
        let (rx, tx) = client::dial_ws(&url).await.expect("connect");
        Raw::Ws(rx, tx)
    }

    pub async fn raw_local(&self) -> Raw {
        let (rx, tx) = local::connect(&self.paths.socket()).await.expect("connect");
        Raw::Local(rx, tx)
    }

    /// The Mac, a token device, on the local socket with protocol 2.
    pub async fn mac(&self) -> Client {
        Client::connect_local(&self.paths.socket(), &self.mac)
            .await
            .expect("the token device connects")
    }

    /// A carrier to this host that `conn::serve_from` serves as the
    /// WebSocket does (`Via::Tailnet`), with `address` as the IP of the peer:
    /// the seam that lets a test speak from many addresses with no network.
    pub fn raw_from(&self, address: Option<IpAddr>) -> Raw {
        let (client, server) = tokio::net::UnixStream::pair().expect("a socket pair");
        let (rx, tx) = local::split(server);
        let peer = PeerInfo {
            name: format!("test peer {address:?}"),
            address,
            machine: MACHINE.to_string(),
        };
        tokio::spawn(conn::serve_from(rx, tx, peer, Via::Tailnet, self.host.clone()));
        let (rx, tx) = local::split(client);
        Raw::Local(rx, tx)
    }

    /// The engine stops.
    pub fn stop(&self) {
        let _ = self.stopping.send(true);
    }
}

// ------------------------------------------------------------------ the log

/// Every log line of this test process from the first call on, one line per
/// event: the message and each field as `name=value`. The subscriber is the
/// global one, so lines of tasks and of blocking threads are in it too.
/// Other tests of the same binary write to it as well: a test looks for its
/// own IDs.
pub fn log_lines() -> String {
    log_buffer().lock().unwrap_or_else(|p| p.into_inner()).clone()
}

/// Starts the capture of `log_lines`. Call it before the code under test.
pub fn capture_log() {
    let _ = log_buffer();
}

fn log_buffer() -> &'static std::sync::Mutex<String> {
    static BUFFER: std::sync::OnceLock<&'static std::sync::Mutex<String>> = std::sync::OnceLock::new();
    BUFFER.get_or_init(|| {
        let buffer: &'static std::sync::Mutex<String> = Box::leak(Box::new(std::sync::Mutex::new(String::new())));
        tracing::subscriber::set_global_default(Capture(buffer)).expect("the only subscriber of this test binary");
        buffer
    })
}

struct Capture(&'static std::sync::Mutex<String>);

struct Line(String);

impl tracing::field::Visit for Line {
    fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
        self.0.push_str(&format!(" {}={:?}", field.name(), value));
    }

    fn record_str(&mut self, field: &tracing::field::Field, value: &str) {
        self.0.push_str(&format!(" {}={}", field.name(), value));
    }
}

impl tracing::Subscriber for Capture {
    fn enabled(&self, _: &tracing::Metadata<'_>) -> bool {
        true
    }
    fn new_span(&self, span: &tracing::span::Attributes<'_>) -> tracing::span::Id {
        let mut line = Line(format!("span {}", span.metadata().name()));
        span.record(&mut line);
        self.0.lock().unwrap_or_else(|p| p.into_inner()).push_str(&(line.0 + "\n"));
        tracing::span::Id::from_u64(1)
    }
    fn record(&self, _: &tracing::span::Id, values: &tracing::span::Record<'_>) {
        let mut line = Line("span record".into());
        values.record(&mut line);
        self.0.lock().unwrap_or_else(|p| p.into_inner()).push_str(&(line.0 + "\n"));
    }
    fn record_follows_from(&self, _: &tracing::span::Id, _: &tracing::span::Id) {}
    fn event(&self, event: &tracing::Event<'_>) {
        let mut line = Line(event.metadata().level().to_string());
        event.record(&mut line);
        self.0.lock().unwrap_or_else(|p| p.into_inner()).push_str(&(line.0 + "\n"));
    }
    fn enter(&self, _: &tracing::span::Id) {}
    fn exit(&self, _: &tracing::span::Id) {}
}

/// The events of the `host` stream from the moment of `TestHost::events`.
pub struct Events(pub broadcast::Receiver<(u64, Event)>);

impl Events {
    /// The next event, within `PATIENCE`.
    pub async fn next(&mut self) -> Event {
        let (_, event) = tokio::time::timeout(PATIENCE, self.0.recv())
            .await
            .expect("an event in time")
            .expect("the stream lives");
        event
    }

    /// Every event that came until now.
    pub fn drain(&mut self) -> Vec<Event> {
        let mut out = Vec::new();
        while let Ok((_, event)) = self.0.try_recv() {
            out.push(event);
        }
        out
    }

    /// The next `pair_offer_ended`, skipping other events.
    pub async fn ended(&mut self) -> pb::PairOfferEnded {
        loop {
            if let Event::PairOfferEnded(ended) = self.next().await {
                return ended;
            }
        }
    }

    /// The next `pair_offer_upserted`, skipping other events.
    pub async fn upserted(&mut self) -> pb::PairOfferInfo {
        loop {
            if let Event::PairOfferUpserted(info) = self.next().await {
                return info;
            }
        }
    }
}

/// A carrier with no client code.
pub enum Raw {
    Local(LocalRx, LocalTx),
    Ws(WsClientRx, WsClientTx),
}

impl Raw {
    pub async fn send(&mut self, body: FromClient) {
        let frame = encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes");
        self.send_bytes(frame).await;
    }

    pub async fn send_bytes(&mut self, frame: Vec<u8>) {
        let sent = match self {
            Raw::Local(_, tx) => tx.send(Bytes::from(frame)).await,
            Raw::Ws(_, tx) => tx.send(Bytes::from(frame)).await,
        };
        sent.expect("send");
    }

    pub async fn close(&mut self) {
        match self {
            Raw::Local(_, tx) => tx.close().await,
            Raw::Ws(_, tx) => tx.close().await,
        }
    }

    /// The next message. `None`: the host closed.
    pub async fn message(&mut self) -> Option<FromHost> {
        self.message_within(PATIENCE).await
    }

    /// The next message, waiting at most `patience`. `None`: the host closed.
    pub async fn message_within(&mut self, patience: Duration) -> Option<FromHost> {
        loop {
            let received = match self {
                Raw::Local(rx, _) => tokio::time::timeout(patience, rx.recv()).await,
                Raw::Ws(rx, _) => tokio::time::timeout(patience, rx.recv()).await,
            }
            .expect("the host sent something or closed in time");
            match received {
                Ok(Some(frame)) => match decode_host(&frame).expect("a frame of the host decodes") {
                    HostFrame::Message(message) => return message.body,
                    HostFrame::Output { .. } => {}
                },
                Ok(None) | Err(_) => return None,
            }
        }
    }

    /// Wants the end of the connection, with no message before it.
    pub async fn closed_silently(&mut self) {
        let next = self.message().await;
        assert!(next.is_none(), "the host closes with no message, not {next:?}");
    }
}

/// The code in three groups of four with a dash, as the Mac shows it.
pub fn grouped(code: &str) -> String {
    format!("{}-{}-{}", &code[0..4], &code[4..8], &code[8..12])
}

/// The `reject` of a message, or a panic that names what came.
pub fn reject_of(message: Option<FromHost>) -> pb::Reject {
    match message {
        Some(FromHost::Reject(reject)) => reject,
        other => panic!("not a reject: {other:?}"),
    }
}

/// The error of a `goodbye`, or a panic that names what came.
pub fn goodbye_of(message: Option<FromHost>) -> pb::Error {
    match message {
        Some(FromHost::Goodbye(goodbye)) => goodbye.error.expect("a goodbye with an error"),
        other => panic!("not a goodbye: {other:?}"),
    }
}

pub fn pending_of(message: Option<FromHost>) -> pb::PairPending {
    match message {
        Some(FromHost::PairPending(pending)) => pending,
        other => panic!("not a pair_pending: {other:?}"),
    }
}

pub fn result_of(message: Option<FromHost>) -> pb::PairResult {
    match message {
        Some(FromHost::PairResult(result)) => result,
        other => panic!("not a pair_result: {other:?}"),
    }
}

pub fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("a clock after 1970")
        .as_millis() as u64
}
