//! Acceptance tests of card E706: `bastion token list`, `bastion pair new |
//! list | allow | deny | end` and the doctor check `host-key`
//! (CONTRACTS-7.md 8.2, 4.5, 3.1). The tool runs as the binary against an
//! engine of the test (the connection layer of `bastion-net`, with no upper
//! engine), on the local socket of a temp root. The asker is made in the
//! pairing book, as the wire would make it.

use std::net::SocketAddr;
use std::os::unix::fs::PermissionsExt;
use std::process::{Command, Output};

use bastion_cli::doctor::check_host_key;
use bastion_core::Paths;
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_net::keys;
use bastion_net::local::LocalListener;
use bastion_net::pairing::{Ask, AskAnswer, Claim, NewOffer, PendingParts, WaitEnd, Waiter};
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{DeviceKind, PairOutcome};
use bastion_term::registry::{Registry, RegistryOptions};
use tokio::sync::watch;

const TOOL: &str = env!("CARGO_BIN_EXE_bastion");
const HOST_NAME: &str = "Marc\u{2019}s Mac mini";
const PHONE_NAME: &str = "Marc\u{2019}s iPhone";
const MACHINE: &str = "marcs-iphone";

fn vectors() -> serde_json::Value {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/keys/vectors.json");
    serde_json::from_slice(&std::fs::read(path).expect("the vectors")).expect("JSON")
}

fn unhex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).expect("hex"))
        .collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// A public key that passes every check: the device key of the vectors.
fn device_key() -> Vec<u8> {
    unhex(vectors()["device"]["public"].as_str().expect("public"))
}

struct Owner;

impl PeerIdentity for Owner {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }
}

/// An engine of the test on a temp root: the local socket with the token of
/// the tool, and a loopback WebSocket listener for the listen address.
struct TestEngine {
    dir: tempfile::TempDir,
    _stopping: watch::Sender<bool>,
    ws: SocketAddr,
    registry: Registry,
    devices: DeviceStore,
}

impl TestEngine {
    async fn start() -> TestEngine {
        let dir = tempfile::Builder::new()
            .prefix("pw706")
            .tempdir_in("/tmp")
            .expect("temp dir in /tmp");
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry");
        let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
        let token = devices.issue(CLI_DEVICE_ID, "cli").expect("the token of the tool");
        std::fs::write(paths.cli_token(), token).expect("cli.token");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: HOST_NAME.into(),
            build: bastion_core::BUILD.into(),
            devices: devices.clone(),
            registry: registry.clone(),
            stopping: stopped,
        };
        let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
        let local = host.clone();
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "tool".into(), Via::Local, local.clone()));
            }
        });
        let ws = ws::listen_on_loopback_for_tests(Owner, host).await.expect("the listener");
        TestEngine {
            dir,
            _stopping: stopping,
            ws,
            registry,
            devices,
        }
    }

    /// Runs `bastion --root <root> <args>` off the runtime.
    async fn tool(&self, args: &[&str]) -> Output {
        let root = self.dir.path().to_path_buf();
        let args: Vec<String> = args.iter().map(|a| a.to_string()).collect();
        tokio::task::spawn_blocking(move || {
            Command::new(TOOL)
                .arg("--root")
                .arg(root)
                .args(args)
                .output()
                .expect("the tool runs")
        })
        .await
        .expect("the tool")
    }

    async fn ok(&self, args: &[&str]) -> Vec<String> {
        let output = self.tool(args).await;
        assert!(
            output.status.success(),
            "bastion {args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        String::from_utf8(output.stdout)
            .expect("utf-8")
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// Wants status 1 and the one error line.
    async fn fails(&self, args: &[&str], line: &str) {
        let output = self.tool(args).await;
        assert_eq!(output.status.code(), Some(1), "bastion {args:?}");
        assert_eq!(String::from_utf8_lossy(&output.stderr).trim_end(), line, "bastion {args:?}");
    }

    fn begin(&self) -> NewOffer {
        let book = self.devices.pair_book();
        book.begin(book.now(), CLI_DEVICE_ID, &self.registry)
    }

    /// An asker on the live offer, as `pair_wire.rs` makes one.
    fn ask(&self, code: &str, machine: &str) -> (String, u64, Waiter) {
        let book = self.devices.pair_book();
        let device_id = new_id();
        let public_key = device_key();
        let client_nonce = keys::nonce().to_vec();
        let request = keys::request_input(&device_id, DeviceKind::Phone as i32, &public_key, &client_nonce, PHONE_NAME).expect("input");
        let proof = keys::hmac(&keys::pair_key(code), &request).to_vec();
        let ask = Ask {
            claim: Claim {
                device_id: device_id.clone(),
                public_key,
                client_nonce,
                proof,
            },
            name: PHONE_NAME.into(),
            kind: DeviceKind::Phone,
            machine: machine.into(),
            peer: "127.0.0.1".parse().expect("an IP"),
        };
        let parts = PendingParts {
            host_id: self.registry.host_id(),
            host_name: HOST_NAME.into(),
            host_key: unhex(vectors()["host"]["public"].as_str().expect("public")),
        };
        match book.request(book.now(), &ask, false, &parts, &self.registry) {
            AskAnswer::Waiting { ticket, wait, .. } => (device_id, ticket, wait),
            other => panic!("not waiting: {other:?}"),
        }
    }
}

fn grouped(code: &str) -> String {
    format!("{}-{}-{}", &code[0..4], &code[4..8], &code[8..12])
}

/// 4.5: `pair new` prints the link, then the code in groups and its minutes.
#[tokio::test(flavor = "multi_thread")]
async fn e706_pair_new_prints_link() {
    let engine = TestEngine::start().await;
    let lines = engine.ok(&["pair", "new"]).await;
    assert_eq!(lines.len(), 2, "{lines:?}");
    let offer = engine.registry.subscribe_host().snapshot.pair_offer.expect("an offer lives");
    assert_eq!(offer.created_by, CLI_DEVICE_ID);
    let prefix = format!(
        "bastion://pair?v=1&host=127.0.0.1&port={}&name=Marc%E2%80%99s%20Mac%20mini&code=",
        engine.ws.port()
    );
    let code = lines[0]
        .strip_prefix(&prefix)
        .unwrap_or_else(|| panic!("not the link: {}", lines[0]));
    assert_eq!(keys::read_code(code).as_deref(), Some(code));
    assert_eq!(lines[1], format!("Code: {} (works once, for 10 minutes)", grouped(code)));
}

/// 4.5: `pair list` in each state of the offer.
#[tokio::test(flavor = "multi_thread")]
async fn e706_pair_list() {
    let engine = TestEngine::start().await;
    assert_eq!(engine.ok(&["pair", "list"]).await, ["No pairing offer."]);
    let offer = engine.begin();
    assert_eq!(
        engine.ok(&["pair", "list"]).await,
        [format!("Offer {}: no phone asks yet, 10 min left", offer.offer_id)]
    );
    let (device_id, ticket, _wait) = engine.ask(&offer.code, MACHINE);
    assert_eq!(
        engine.ok(&["pair", "list"]).await,
        [format!(
            "Offer {}: {PHONE_NAME} (phone, {MACHINE}) asks, device {device_id}, connected",
            offer.offer_id
        )]
    );
    let book = engine.devices.pair_book();
    book.disconnected(book.now(), ticket, &engine.registry);
    assert_eq!(
        engine.ok(&["pair", "list"]).await,
        [format!(
            "Offer {}: {PHONE_NAME} (phone, {MACHINE}) asks, device {device_id}, not connected",
            offer.offer_id
        )]
    );
    let offer = engine.begin();
    let (device_id, _, _wait) = engine.ask(&offer.code, "");
    assert_eq!(
        engine.ok(&["pair", "list"]).await,
        [format!(
            "Offer {}: {PHONE_NAME} (phone) asks, device {device_id}, connected",
            offer.offer_id
        )]
    );
}

/// 4.5: `pair allow` with the first 8 characters of the device ID stores the
/// device, approved by the tool.
#[tokio::test(flavor = "multi_thread")]
async fn e706_pair_allow_by_device_id() {
    let engine = TestEngine::start().await;
    let offer = engine.begin();
    let (device_id, _, wait) = engine.ask(&offer.code, MACHINE);
    assert!(engine.ok(&["pair", "allow", &device_id[..8]]).await.is_empty());
    assert_eq!(wait.await.ok(), Some(WaitEnd::Outcome(PairOutcome::Allowed)));
    let entry = engine
        .devices
        .list()
        .expect("list")
        .into_iter()
        .find(|d| d.device_id == device_id)
        .expect("stored");
    assert!(entry.keyed);
    assert_eq!(entry.approved_by, CLI_DEVICE_ID);
    // The full ID works too, for `deny`.
    let offer = engine.begin();
    let (device_id, _, wait) = engine.ask(&offer.code, MACHINE);
    assert!(engine.ok(&["pair", "deny", &device_id]).await.is_empty());
    assert_eq!(wait.await.ok(), Some(WaitEnd::Outcome(PairOutcome::Denied)));
    assert_eq!(engine.devices.key_of(&device_id), None);
}

/// 4.5: no asker, or another device ID: one error line, status 1, and no
/// command is sent; an error of the engine is printed as it is.
#[tokio::test(flavor = "multi_thread")]
async fn e706_allow_without_asker_fails() {
    let engine = TestEngine::start().await;
    let line = "bastion: no phone with this device ID asks now";
    let someone = new_id();
    engine.fails(&["pair", "allow", &someone], line).await;
    let offer = engine.begin();
    engine.fails(&["pair", "allow", &someone], line).await;
    engine.fails(&["pair", "deny", &someone[..8]], line).await;
    let (device_id, ticket, mut wait) = engine.ask(&offer.code, MACHINE);
    engine.fails(&["pair", "allow", &someone], line).await;
    engine.fails(&["pair", "allow", &device_id[..7]], line).await;
    assert!(wait.try_recv().is_err(), "nothing was sent");
    let book = engine.devices.pair_book();
    book.disconnected(book.now(), ticket, &engine.registry);
    engine
        .fails(
            &["pair", "allow", &device_id],
            "bastion: Marc\u{2019}s iPhone is not connected now. Open Bastion on Marc\u{2019}s iPhone to allow it.",
        )
        .await;
    assert!(engine.registry.subscribe_host().snapshot.pair_offer.and_then(|o| o.asker).is_some());
}

/// 4.5: `pair end` ends the live offer; with none it does nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e706_pair_end() {
    let engine = TestEngine::start().await;
    assert!(engine.ok(&["pair", "end"]).await.is_empty());
    let offer = engine.begin();
    let mut events = engine.registry.subscribe_host().events;
    assert!(engine.ok(&["pair", "end"]).await.is_empty());
    let (_, event) = tokio::time::timeout(std::time::Duration::from_secs(20), events.recv())
        .await
        .expect("in time")
        .expect("an event");
    assert_eq!(
        event,
        bastion_protocol::pb::host_event::Event::PairOfferEnded(bastion_protocol::pb::PairOfferEnded {
            offer_id: offer.offer_id,
            outcome: PairOutcome::Canceled as i32,
        })
    );
}

/// 8.2: `token list` with no engine, one line for each device.
#[tokio::test(flavor = "multi_thread")]
async fn e706_token_list() {
    let dir = tempfile::Builder::new()
        .prefix("pw706")
        .tempdir_in("/tmp")
        .expect("temp dir in /tmp");
    let paths = Paths::new(dir.path());
    let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
    let laptop = new_id();
    devices.issue(&laptop, "laptop").expect("a token device");
    let old = new_id();
    devices.issue(&old, "old").expect("a token device");
    devices.revoke(&old).expect("revoke");
    // The keyed devices are written by hand, in the form of CONTRACTS-7.md 12.1.
    let phone = new_id();
    let studio = new_id();
    let file = paths.devices_file();
    let mut json: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).expect("devices.json")).expect("JSON");
    for (id, name, kind, revoked) in [(&phone, PHONE_NAME, "phone", false), (&studio, "Studio", "mac", true)] {
        json["devices"].as_array_mut().expect("devices").push(serde_json::json!({
            "device_id": id,
            "name": name,
            "token_sha256": "",
            "revoked": revoked,
            "kind": kind,
            "public_key": hex(&device_key()),
            "paired_ms": 1_794_400_000_000u64,
            "approved_by": CLI_DEVICE_ID,
        }));
    }
    std::fs::write(&file, serde_json::to_vec_pretty(&json).expect("encodes")).expect("write");
    let output = tokio::task::spawn_blocking(move || {
        Command::new(TOOL)
            .arg("--root")
            .arg(paths.root())
            .args(["token", "list"])
            .output()
            .expect("the tool runs")
    })
    .await
    .expect("the tool");
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
    assert_eq!(
        String::from_utf8(output.stdout).expect("utf-8"),
        format!(
            "{laptop}  laptop  token  -  -\n{old}  old  token  -  -  revoked\n{phone}  {PHONE_NAME}  key  phone  2026-11-11 12:26\n{studio}  Studio  key  mac  2026-11-11 12:26  revoked\n"
        )
    );
    let empty = tempfile::tempdir().expect("temp dir");
    let output = Command::new(TOOL)
        .arg("--root")
        .arg(empty.path())
        .args(["token", "list"])
        .output()
        .expect("the tool runs");
    assert!(output.status.success());
    assert!(output.stdout.is_empty(), "no device, no line");
}

/// 3.1: the check `host-key`.
#[test]
fn e706_doctor_host_key() {
    let dir = tempfile::tempdir().expect("temp dir");
    let paths = Paths::new(dir.path());
    let missing = check_host_key(&paths);
    assert_eq!(missing.name, "host-key");
    assert!(missing.ok, "a missing file passes: the next start makes it ({})", missing.detail);
    std::fs::create_dir_all(paths.state()).expect("state");
    let file = keys::key_file(&paths.state());
    let v = vectors();
    let pkcs8 = unhex(v["host"]["pkcs8"].as_str().expect("pkcs8"));
    std::fs::write(&file, &pkcs8).expect("write");
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600)).expect("mode");
    let good = check_host_key(&paths);
    assert!(good.ok, "{}", good.detail);
    assert!(
        good.detail.contains(v["host_fingerprint"].as_str().expect("fingerprint")),
        "{}",
        good.detail
    );
    let scalar = v["host"]["scalar"].as_str().expect("scalar");
    assert!(
        !good.detail.contains(scalar) && !good.detail.contains(&hex(&pkcs8)),
        "no private key in the detail"
    );
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o644)).expect("mode");
    let open = check_host_key(&paths);
    assert!(!open.ok, "mode 0644 fails: {}", open.detail);
    assert_eq!(std::fs::read(&file).expect("read"), pkcs8, "the check changes nothing");
    assert_eq!(std::fs::metadata(&file).expect("meta").permissions().mode() & 0o777, 0o644);
    std::fs::write(&file, b"not a key").expect("write");
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600)).expect("mode");
    let bad = check_host_key(&paths);
    assert!(!bad.ok, "a file that does not parse fails: {}", bad.detail);
}
