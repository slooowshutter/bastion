//! Part 20, live (CONTRACTS-8.md section 20): this Mac connects to a real host
//! over the tailnet as an app that answers probes, lists the host's tailnet,
//! and tests its own link. Ignored: it needs a host and a device token.
//!
//! ```text
//! PITWALL_LIVE_HOST_URL=ws://100.86.226.24:7434/v1/socket \
//! PITWALL_LIVE_DEVICE=<id> PITWALL_LIVE_TOKEN=<token> PITWALL_LIVE_ADDRESS=<this Mac's tailnet address> \
//! cargo test -p pitwall-net --test e2001_live_host -- --ignored --nocapture
//! ```

use std::time::Duration;

use bytes::Bytes;
use pitwall_net::carrier::{CarrierRx, CarrierTx};
use pitwall_net::client;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::message::{HostFrame, decode_host, encode_client};
use pitwall_protocol::pb;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_message::Body as FromHost;
use tokio::sync::mpsc;

fn env(name: &str) -> String {
    std::env::var(name).unwrap_or_else(|_| panic!("{name} is not set"))
}

fn frame(body: FromClient) -> Bytes {
    Bytes::from(encode_client(&pb::ClientMessage { body: Some(body) }).expect("encodes"))
}

fn mbit(bps: u64) -> f64 {
    bps as f64 / 1_000_000.0
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a real host on the tailnet and a device token"]
async fn e2001_live_a_real_host_tests_this_mac() {
    let (mut rx, mut tx) = client::dial_ws(&env("PITWALL_LIVE_HOST_URL")).await.expect("dial");
    let hello = FromClient::Hello(pb::Hello {
        protocol: 2,
        protocol_min: 1,
        build: pitwall_core::BUILD.into(),
        device_id: env("PITWALL_LIVE_DEVICE"),
        token: env("PITWALL_LIVE_TOKEN"),
        session_id: new_id(),
        echoes: true,
        ..Default::default()
    });
    tx.send(frame(hello)).await.expect("hello");
    // One writer: the commands of the test and the echoes of the reader.
    let (out, mut outgoing) = mpsc::channel::<Bytes>(64);
    tokio::spawn(async move {
        while let Some(frame) = outgoing.recv().await {
            if tx.send(frame).await.is_err() {
                break;
            }
        }
    });
    let (results, mut result) = mpsc::channel::<pb::CommandResult>(8);
    let echoes = out.clone();
    tokio::spawn(async move {
        let mut probes = 0u64;
        while let Ok(Some(bytes)) = rx.recv().await {
            let Ok(HostFrame::Message(message)) = decode_host(&bytes) else {
                continue;
            };
            match message.body {
                Some(FromHost::Welcome(welcome)) => println!("welcome from {} (build {})", welcome.host_name, welcome.build),
                Some(FromHost::SpeedProbe(probe)) => {
                    probes += 1;
                    let echo = pb::SpeedEcho {
                        id: probe.id,
                        fill: vec![0; probe.answer_bytes as usize],
                    };
                    if echoes.send(frame(FromClient::SpeedEcho(echo))).await.is_err() {
                        break;
                    }
                }
                Some(FromHost::CommandResult(done)) => {
                    println!("({probes} probes answered so far)");
                    let _ = results.send(done).await;
                }
                Some(FromHost::Reject(reject)) => panic!("rejected: {}", reject.message),
                _ => {}
            }
        }
    });
    let ask = |body: Body| {
        let out = out.clone();
        async move {
            let command = pb::Command {
                command_id: new_id(),
                body: Some(body),
            };
            out.send(frame(FromClient::Command(command))).await.expect("send");
        }
    };

    ask(Body::ReadTailnet(pb::ReadTailnet {})).await;
    let list = tokio::time::timeout(Duration::from_secs(30), result.recv())
        .await
        .expect("an answer in time")
        .expect("a result");
    let Some(Outcome::Tailnet(tailnet)) = list.result else {
        panic!("not a tailnet: {list:?}")
    };
    println!("\nFrom {}:", tailnet.host);
    for device in &tailnet.devices {
        println!(
            "  {:<22} {:<7} {:<15} online={:<5} path={:?} {} apps={:?} testable={}",
            device.name,
            device.os,
            device.address,
            device.online,
            device.path(),
            device.relay,
            device.apps,
            device.testable
        );
    }
    let me = env("PITWALL_LIVE_ADDRESS");
    let mine = tailnet.devices.iter().find(|d| d.address == me).expect("this Mac is in the list");
    assert!(mine.testable, "this connection asked for probes");

    for address in tailnet.devices.iter().filter(|d| d.online).map(|d| d.address.clone()) {
        ask(Body::TestLink(pb::TestLink { address: address.clone() })).await;
        let answer = tokio::time::timeout(Duration::from_secs(120), result.recv())
            .await
            .expect("an answer in time")
            .expect("a result");
        match answer.result {
            Some(Outcome::LinkTest(test)) => println!(
                "  {address:<15} ping {} ms {:?} {} | app rtt {} ms | down {:.1} Mbit/s | up {:.1} Mbit/s | {}",
                test.ping_ms,
                test.path(),
                test.relay,
                test.app_rtt_ms,
                mbit(test.down_bps),
                mbit(test.up_bps),
                test.note
            ),
            other => println!("  {address}: {other:?}"),
        }
    }
}
