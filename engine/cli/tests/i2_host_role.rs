//! The role `host` of `pitwalld` on a real tailnet address (IMPLEMENTATION.md
//! step I2, CONTRACTS.md sections 4 and 11). It needs Tailscale in the state
//! `Running` on this machine. Without it the test prints why and passes,
//! because a builder and the gate have no tailnet.

use std::net::{IpAddr, TcpStream};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use pitwall_core::BUILD;
use pitwall_net::client::{Client, ClientError, Credentials};
use pitwall_protocol::pb::{self, RejectCode};

const ENGINE: &str = env!("CARGO_BIN_EXE_pitwalld");
const TOOL: &str = env!("CARGO_BIN_EXE_pitwall");

/// The tailnet addresses of this machine, when Tailscale runs.
fn tailnet_addresses() -> Option<Vec<IpAddr>> {
    let output = Command::new("tailscale").args(["status", "--json"]).output().ok()?;
    let status: serde_json::Value = serde_json::from_slice(&output.stdout).ok()?;
    if status["BackendState"] != "Running" {
        return None;
    }
    Some(
        status["Self"]["TailscaleIPs"]
            .as_array()?
            .iter()
            .filter_map(|ip| ip.as_str()?.parse().ok())
            .collect(),
    )
}

#[tokio::test]
async fn i2_the_role_host_serves_the_owner_on_the_tailnet_and_nobody_on_loopback() {
    let Some(addresses) = tailnet_addresses().filter(|a| !a.is_empty()) else {
        eprintln!("i2: SKIPPED, Tailscale is not running on this machine");
        return;
    };
    let root = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir in /tmp");
    let port = 20000 + (std::process::id() % 20000) as u16;
    /// The engine never lives on after a failed test.
    struct Stop(std::process::Child);
    impl Drop for Stop {
        fn drop(&mut self) {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }
    let engine = Command::new(ENGINE)
        .args(["--role", "host", "--name", "I2 test", "--port", &port.to_string(), "--root"])
        .arg(root.path())
        .env("SHELL", "/bin/sh")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .expect("pitwalld starts");
    let mut engine = Stop(engine);
    let engine = &mut engine.0;
    let tool = |args: &[&str]| {
        Command::new(TOOL)
            .arg("--root")
            .arg(root.path())
            .args(args)
            .output()
            .expect("the tool runs")
    };
    let started = Instant::now();
    while !tool(&["term", "list"]).status.success() {
        if let Some(status) = engine.try_wait().expect("wait") {
            let mut text = String::new();
            use std::io::Read;
            engine.stderr.take().expect("stderr").read_to_string(&mut text).expect("read");
            panic!("pitwalld --role host ended with {status}: {text}");
        }
        assert!(
            started.elapsed() < Duration::from_secs(10),
            "the engine was not ready in 10 seconds"
        );
        std::thread::sleep(Duration::from_millis(20));
    }

    let printed = String::from_utf8(tool(&["token", "new", "laptop"]).stdout).expect("utf-8");
    let mut lines = printed.lines();
    let device = lines.next().and_then(|l| l.strip_prefix("device ")).expect("device line");
    let token = lines.next().and_then(|l| l.strip_prefix("token ")).expect("token line");
    let credentials = Credentials {
        device_id: device.to_string(),
        token: token.to_string(),
        build: BUILD.to_string(),
    };

    // A tailnet address serves: the handshake, a ping and a command. This
    // machine may not reach each of its own addresses (with NordVPN on, the
    // IPv6 one timed out on 11 Nov 2026), so one that serves is enough, and
    // the others are printed.
    let mut served = 0;
    for address in &addresses {
        let host = match address {
            IpAddr::V4(v4) => v4.to_string(),
            IpAddr::V6(v6) => format!("[{v6}]"),
        };
        let url = format!("ws://{host}:{port}/v1/socket");
        let mut client = match tokio::time::timeout(Duration::from_secs(5), Client::connect_ws(&url, &credentials)).await {
            Ok(Ok(client)) => client,
            Ok(Err(ClientError::Carrier(error))) => {
                eprintln!("i2: {url} is not reachable from this machine: {error}");
                continue;
            }
            Ok(Err(error)) => panic!("{url}: {error}"),
            Err(_) => {
                eprintln!("i2: {url} is not reachable from this machine: no answer in 5 seconds");
                continue;
            }
        };
        eprintln!("i2: {url} serves");
        served += 1;
        assert_eq!(client.welcome().build, BUILD);
        client.ping().await.expect("pong");
        let result = client
            .command(pb::command::Body::ListTerminals(pb::ListTerminals {}))
            .await
            .expect("a result");
        assert!(
            matches!(result.result, Some(pb::command_result::Result::Terminals(_))),
            "{result:?}"
        );
        client.close().await;

        // The token is still checked on the tailnet.
        let wrong = Credentials {
            token: "0".repeat(token.len()),
            ..credentials.clone()
        };
        assert!(matches!(
            Client::connect_ws(&url, &wrong).await,
            Err(ClientError::Rejected(reject)) if reject.code == RejectCode::UnknownDevice as i32
        ));
    }

    assert!(served > 0, "no tailnet address served");

    // Nothing listens on this port outside the tailnet.
    for other in ["127.0.0.1", "::1"] {
        assert!(TcpStream::connect((other, port)).is_err(), "{other}:{port} is open");
    }
    let listening = Command::new("lsof")
        .args(["-nP", &format!("-iTCP:{port}"), "-sTCP:LISTEN"])
        .output()
        .expect("lsof");
    let listening = String::from_utf8_lossy(&listening.stdout);
    assert!(
        !listening.contains("*:") && !listening.contains("0.0.0.0") && !listening.contains("127.0.0.1"),
        "{listening}"
    );

    let killed = Command::new("kill")
        .args(["-TERM", &engine.id().to_string()])
        .status()
        .expect("kill");
    assert!(killed.success());
    let status = engine.wait().expect("wait");
    assert!(status.success(), "the planned stop of the role host: {status}");
}
