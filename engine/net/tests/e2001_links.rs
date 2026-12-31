//! Part 20 (CONTRACTS-8.md section 20): the speed between the host and each
//! device of its tailnet. A fake `tailscale` gives the list and the ping; a
//! phone over the tailnet answers the probes; an older app does not ask for
//! them and never gets one; the Mac asks on the local socket.

#[path = "support/p7.rs"]
mod p7;

use std::net::IpAddr;
use std::os::unix::fs::PermissionsExt;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

use bastion_net::client::Credentials;
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_message::Body as FromHost;
use p7::{BUILD, PATIENCE, Raw, TestHost};

const PHONE: &str = "100.75.197.11";
const OLD_MAC: &str = "100.113.143.21";
const MINI: &str = "100.103.209.24";
const OFF: &str = "100.77.224.122";

/// A `tailscale` that answers `status --json` and `ping` as Tailscale 1.98
/// does: the first pong through a relay, then a direct one.
fn fake_tailscale(host: &TestHost) -> String {
    let status = serde_json::json!({
        "BackendState": "Running",
        "Self": { "DNSName": "charlot.tailf0af17.ts.net.", "OS": "macOS" },
        "Peer": {
            "a": { "DNSName": "iphone181.tailf0af17.ts.net.", "HostName": "localhost", "OS": "iOS",
                   "TailscaleIPs": [PHONE], "Relay": "par", "Active": true, "Online": true },
            "b": { "DNSName": "marcs-macbook-pro-1.tailf0af17.ts.net.", "OS": "macOS",
                   "TailscaleIPs": [OLD_MAC], "CurAddr": "1.2.3.4:41641", "Active": true, "Online": true },
            "c": { "DNSName": "squires-mac-mini-1.tailf0af17.ts.net.", "OS": "macOS",
                   "TailscaleIPs": [MINI], "Online": true },
            "d": { "DNSName": "old-box.tailf0af17.ts.net.", "OS": "linux",
                   "TailscaleIPs": [OFF], "Online": false }
        }
    });
    let script = host.dir.path().join("tailscale");
    let body = format!(
        "#!/bin/sh\ncase \"$1\" in\nstatus) cat <<'EOF'\n{status}\nEOF\n;;\nping) \
         echo \"pong from x ($6) via DERP(par) in 41ms\"; echo \"pong from x ($6) via 1.2.3.4:41641 in 8ms\";;\n\
         *) exit 2;;\nesac\n"
    );
    std::fs::write(&script, body).expect("the fake tailscale");
    std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).expect("mode");
    // macOS scans a new program at its first run. On a busy Mac that took
    // longer than the 15 seconds that the engine gives a ping.
    let ran = std::process::Command::new(&script).arg("status").output();
    assert!(ran.is_ok_and(|ran| ran.status.success()), "the fake tailscale runs");
    script.to_string_lossy().into_owned()
}

/// An app over the tailnet from `address`, as a token device named `name`.
async fn app(host: &TestHost, address: &str, name: &str, echoes: bool) -> Raw {
    let device_id = new_id();
    let token = host.devices.issue(&device_id, name).expect("a token");
    let address: IpAddr = address.parse().expect("an address");
    let mut raw = host.raw_from(Some(address));
    raw.send(FromClient::Hello(pb::Hello {
        protocol: 2,
        protocol_min: 1,
        build: BUILD.into(),
        device_id,
        token,
        session_id: new_id(),
        echoes,
        ..Default::default()
    }))
    .await;
    match raw.message().await {
        Some(FromHost::Welcome(_)) => raw,
        other => panic!("not a welcome: {other:?}"),
    }
}

/// Echoes every probe, as the apps do, and counts the probes.
fn echo_all(mut raw: Raw, probes: Arc<AtomicUsize>) {
    tokio::spawn(async move {
        while let Some(message) = raw.message_within(PATIENCE * 3).await {
            if let FromHost::SpeedProbe(probe) = message {
                probes.fetch_add(1, Ordering::SeqCst);
                let echo = pb::SpeedEcho {
                    id: probe.id,
                    fill: vec![0; probe.answer_bytes as usize],
                };
                raw.send(FromClient::SpeedEcho(echo)).await;
            }
        }
    });
}

fn outcome(result: pb::CommandResult) -> Outcome {
    result.result.expect("a result")
}

async fn tailnet(mac: &mut bastion_net::client::Client) -> pb::Tailnet {
    match outcome(mac.command(Body::ReadTailnet(pb::ReadTailnet {})).await.expect("read_tailnet")) {
        Outcome::Tailnet(tailnet) => tailnet,
        other => panic!("not a tailnet: {other:?}"),
    }
}

async fn test_link(mac: &mut bastion_net::client::Client, address: &str) -> Outcome {
    let ask = Body::TestLink(pb::TestLink { address: address.into() });
    outcome(mac.command(ask).await.expect("test_link"))
}

#[tokio::test(flavor = "multi_thread")]
async fn e2001_the_host_lists_its_tailnet_and_tests_each_link() {
    let host = TestHost::start().await;
    host.devices.links().set_program(&fake_tailscale(&host));
    let phone_probes = Arc::new(AtomicUsize::new(0));
    echo_all(app(&host, PHONE, "Marc\u{2019}s iPhone", true).await, phone_probes.clone());
    let old_probes = Arc::new(AtomicUsize::new(0));
    echo_all(app(&host, OLD_MAC, "MacBook", false).await, old_probes.clone());
    let mut mac = host.mac().await;

    let list = tailnet(&mut mac).await;
    assert_eq!(list.host, "charlot");
    let names: Vec<&str> = list.devices.iter().map(|d| d.name.as_str()).collect();
    assert_eq!(names, ["iphone181", "marcs-macbook-pro-1", "squires-mac-mini-1", "old-box"]);
    let phone = &list.devices[0];
    assert_eq!(
        (phone.apps.as_slice(), phone.testable),
        (["Marc\u{2019}s iPhone".to_string()].as_slice(), true)
    );
    let old = &list.devices[1];
    assert_eq!((old.apps.as_slice(), old.testable), (["MacBook".to_string()].as_slice(), false));
    assert!(list.devices[2].apps.is_empty());

    // The phone: the ping, then the speed both ways over its connection.
    let Outcome::LinkTest(test) = test_link(&mut mac, PHONE).await else {
        panic!("not a link test")
    };
    assert_eq!(test.address, PHONE);
    assert_eq!((test.ping_ms, test.path, test.relay.as_str()), (8, pb::LinkPath::Direct as i32, ""));
    assert!(test.down_bps > 0 && test.up_bps > 0, "both ways measured: {test:?}");
    assert!(test.app_rtt_ms >= 1);
    assert_eq!(test.note, "");
    assert!(test.tested_ms > 0);
    assert!(phone_probes.load(Ordering::SeqCst) > bastion_core::limits::SPEED_RTT_PROBES as usize);
    // The list keeps it.
    assert_eq!(tailnet(&mut mac).await.devices[0].last, Some(test));

    // An app that did not ask for probes gets none: an older app closes on
    // a frame that it does not know.
    let Outcome::LinkTest(test) = test_link(&mut mac, OLD_MAC).await else {
        panic!("not a link test")
    };
    assert_eq!((test.down_bps, test.up_bps, test.ping_ms), (0, 0, 8));
    assert!(test.note.contains("too old"), "{}", test.note);
    assert_eq!(old_probes.load(Ordering::SeqCst), 0);

    // No app: the ping only.
    let Outcome::LinkTest(test) = test_link(&mut mac, MINI).await else {
        panic!("not a link test")
    };
    assert_eq!((test.down_bps, test.ping_ms), (0, 8));
    assert_eq!(test.note, "", "no app is no problem: the list says it");

    // Offline: nothing is run.
    let Outcome::LinkTest(test) = test_link(&mut mac, OFF).await else {
        panic!("not a link test")
    };
    assert_eq!((test.ping_ms, test.note.as_str()), (0, "The device is offline."));

    // Not a device of the tailnet, and not an address.
    let Outcome::Error(error) = test_link(&mut mac, "100.64.0.9").await else {
        panic!("an unknown address is refused")
    };
    assert_eq!(error.code, pb::ErrorCode::NotFound as i32);
    let Outcome::Error(error) = test_link(&mut mac, "192.168.1.5").await else {
        panic!("an address outside the tailnet is refused")
    };
    assert_eq!(error.code, pb::ErrorCode::InvalidArgument as i32);
}

#[tokio::test(flavor = "multi_thread")]
async fn e2001_an_agent_on_the_host_may_list_but_not_test() {
    let host = TestHost::start().await;
    host.devices.links().set_program(&fake_tailscale(&host));
    let token = host.devices.issue(CLI_DEVICE_ID, "cli").expect("the cli token");
    let cli = Credentials {
        device_id: CLI_DEVICE_ID.into(),
        token,
        build: BUILD.into(),
    };
    let mut cli = bastion_net::client::Client::connect_local(&host.paths.socket(), &cli)
        .await
        .expect("the cli connects");
    assert_eq!(tailnet(&mut cli).await.devices.len(), 4);
    let Outcome::Error(error) = test_link(&mut cli, PHONE).await else {
        panic!("the cli may not test")
    };
    assert_eq!(
        (error.code, error.message.as_str()),
        (pb::ErrorCode::FailedPrecondition as i32, "Use the app.")
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e2001_an_engine_off_the_tailnet_says_so() {
    let host = TestHost::start().await;
    let mut mac = host.mac().await;
    let result = mac.command(Body::ReadTailnet(pb::ReadTailnet {})).await.expect("an answer");
    let Outcome::Error(error) = outcome(result) else {
        panic!("no tailscale program: an error")
    };
    assert_eq!(error.code, pb::ErrorCode::FailedPrecondition as i32);
}

/// A slow app: it holds its echoes until no probe came for a moment. A host
/// that keeps its window sends at most `SPEED_WINDOW_CHUNKS` and a half
/// before an echo, so a burst of hundreds of MB never waits whole in a queue.
#[tokio::test(flavor = "multi_thread")]
async fn e2001_a_burst_never_has_more_than_its_window_out() {
    use bastion_net::carrier::{CarrierRx, CarrierTx};
    use bastion_protocol::message::{HostFrame, decode_host, encode_client};

    let host = TestHost::start().await;
    host.devices.links().set_program(&fake_tailscale(&host));
    let Raw::Local(mut rx, mut tx) = app(&host, PHONE, "Marc\u{2019}s iPhone", true).await else {
        panic!("a local carrier")
    };
    let (probes, mut held_up) = tokio::sync::mpsc::unbounded_channel::<pb::SpeedProbe>();
    tokio::spawn(async move {
        while let Ok(Some(frame)) = rx.recv().await {
            if let Ok(HostFrame::Message(pb::HostMessage {
                body: Some(FromHost::SpeedProbe(probe)),
            })) = decode_host(&frame)
                && probes.send(probe).is_err()
            {
                break;
            }
        }
    });
    let most = Arc::new(AtomicUsize::new(0));
    let seen = most.clone();
    tokio::spawn(async move {
        let mut held = Vec::new();
        loop {
            match tokio::time::timeout(std::time::Duration::from_millis(200), held_up.recv()).await {
                Ok(Some(probe)) => held.push(probe),
                Ok(None) => break,
                Err(_) => {
                    seen.fetch_max(held.len(), Ordering::SeqCst);
                    for probe in held.drain(..) {
                        let echo = pb::SpeedEcho {
                            id: probe.id,
                            fill: vec![0; probe.answer_bytes as usize],
                        };
                        let frame = encode_client(&pb::ClientMessage {
                            body: Some(FromClient::SpeedEcho(echo)),
                        })
                        .expect("encodes");
                        if tx.send(bytes::Bytes::from(frame)).await.is_err() {
                            return;
                        }
                    }
                }
            }
        }
    });
    let mut mac = host.mac().await;
    let Outcome::LinkTest(test) = test_link(&mut mac, PHONE).await else {
        panic!("not a link test")
    };
    assert!(test.down_bps > 0 && test.up_bps > 0, "{test:?}");
    let window = bastion_core::limits::SPEED_WINDOW_CHUNKS;
    let most = most.load(Ordering::SeqCst);
    assert!(most > window / 2, "bursts larger than half a window were sent: {most}");
    assert!(most <= window + window / 2, "at most a window and a half out at once, not {most}");
}
