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

/// A host on another machine (the home Mac), from this one. It runs only with
/// `PITWALL_I2_URL` (ws://<tailnet address>:<port>/v1/socket), `PITWALL_I2_BUILD`
/// (the build string of that host) and `PITWALL_I2_PAIR` (a file with the two
/// lines that `pitwall token new` printed). It opens a terminal there, types
/// into `cat`, and prints the key-to-echo delay (test 2 of ARCHITECTURE.md
/// section 16).
#[tokio::test]
async fn i2_a_host_on_another_machine_serves_a_terminal() {
    use pitwall_net::client::Incoming;
    use pitwall_protocol::ids::StreamName;
    let (Ok(url), Ok(build), Ok(pair)) = (
        std::env::var("PITWALL_I2_URL"),
        std::env::var("PITWALL_I2_BUILD"),
        std::env::var("PITWALL_I2_PAIR"),
    ) else {
        eprintln!("i2: SKIPPED, no PITWALL_I2_URL, PITWALL_I2_BUILD and PITWALL_I2_PAIR");
        return;
    };
    let pair = std::fs::read_to_string(pair).expect("the pair file");
    let mut lines = pair.lines();
    let device = lines.next().and_then(|l| l.strip_prefix("device ")).expect("device line");
    let token = lines.next().and_then(|l| l.strip_prefix("token ")).expect("token line");
    let credentials = Credentials {
        device_id: device.to_string(),
        token: token.to_string(),
        build,
    };

    // The checks of the handshake hold across two machines.
    let wrong = Credentials {
        token: "0".repeat(token.len()),
        ..credentials.clone()
    };
    assert!(matches!(
        Client::connect_ws(&url, &wrong).await,
        Err(ClientError::Rejected(reject)) if reject.code == RejectCode::UnknownDevice as i32
    ));
    let other_build = Credentials {
        build: "not-the-build".into(),
        ..credentials.clone()
    };
    // Another build is taken, with the version that both speak (CONTRACTS-7.md 2.1 rule 2).
    assert!(matches!(
        Client::connect_ws(&url, &other_build).await,
        Ok(client) if client.welcome().protocol == 2
    ));

    let dial = Instant::now();
    let mut client = Client::connect_ws(&url, &credentials)
        .await
        .unwrap_or_else(|error| panic!("{url}: {error}"));
    eprintln!(
        "i2: connected and welcomed in {:?}, host {:?}",
        dial.elapsed(),
        client.welcome().host_name
    );
    let mut pings: Vec<Duration> = Vec::new();
    for _ in 0..20 {
        let at = Instant::now();
        client.ping().await.expect("pong");
        pings.push(at.elapsed());
    }
    pings.sort();
    eprintln!("i2: ping, 20 times: median {:?}, longest {:?}", pings[10], pings[19]);

    let opened = client
        .command(pb::command::Body::OpenTerminal(pb::OpenTerminal {
            folder: String::new(),
            cols: 80,
            rows: 24,
            ..Default::default()
        }))
        .await
        .expect("a result");
    let Some(pb::command_result::Result::Terminal(terminal)) = opened.result else {
        panic!("open_terminal: {opened:?}")
    };
    client
        .subscribe(1, &StreamName::Terminal(terminal.terminal_id.clone()), None)
        .await
        .expect("subscribe");

    // Reads output until `needle` shows, and gives the time it took. `None`
    // after `limit`.
    async fn until(client: &mut Client, needle: &[u8], limit: Duration) -> Option<Duration> {
        let at = Instant::now();
        let mut seen: Vec<u8> = Vec::new();
        loop {
            let left = limit.checked_sub(at.elapsed())?;
            let next = tokio::time::timeout(left, client.next()).await.ok()?.expect("no carrier error");
            match next.expect("the host closed") {
                Incoming::Output { payload, .. } => {
                    seen.extend_from_slice(&payload);
                    if seen.windows(needle.len()).any(|window| window == needle) {
                        return Some(at.elapsed());
                    }
                }
                Incoming::Message(_) => {}
            }
        }
    }
    // `cat` reads lines, and the terminal itself echoes each key. The login
    // shell of a person can ask a question at its start and eat the first
    // keys (oh-my-zsh did, on the home Mac), so this tries until `cat` runs:
    // then a line comes back two times, from the terminal and from `cat`.
    let limit = Duration::from_secs(20);
    let mut cat_runs = false;
    for round in 0..5 {
        tokio::time::sleep(Duration::from_secs(1)).await;
        client.input(1, terminal.epoch, b"\nexec cat\n").await.expect("input");
        tokio::time::sleep(Duration::from_secs(1)).await;
        let line = format!("ready-{round}");
        client
            .input(1, terminal.epoch, format!("{line}\n").as_bytes())
            .await
            .expect("input");
        if until(&mut client, format!("{line}\r\n{line}").as_bytes(), Duration::from_secs(3))
            .await
            .is_some()
        {
            cat_runs = true;
            break;
        }
    }
    assert!(cat_runs, "cat did not start in the terminal");

    let mut delays: Vec<Duration> = Vec::new();
    for round in 0..200u32 {
        let key = [b'a' + (round % 26) as u8, b'0' + (round % 10) as u8, b'#'];
        client.input(1, terminal.epoch, &key).await.expect("input");
        delays.push(until(&mut client, &key, limit).await.expect("the echo of a key"));
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    delays.sort();
    eprintln!(
        "i2: key to echo, 200 keys: median {:?}, 95th {:?}, longest {:?}",
        delays[100], delays[190], delays[199]
    );
    // The 5 ms output window of the host is inside this number.
    assert!(
        delays[100] < Duration::from_millis(250),
        "the median key-to-echo delay is {:?}",
        delays[100]
    );

    let closed = client
        .command(pb::command::Body::CloseTerminal(pb::CloseTerminal {
            terminal_id: terminal.terminal_id,
        }))
        .await
        .expect("a result");
    assert!(matches!(closed.result, Some(pb::command_result::Result::Done(_))), "{closed:?}");
    client.close().await;
}

/// The hour drill with no hands (test 3 of ARCHITECTURE.md section 16): a
/// terminal of the host printed one line each second, "drill <n> <time>",
/// with no viewer. A client that connects after it must get every line. It
/// runs with the three variables above and `PITWALL_I2_DRILL` (the terminal
/// ID) and `PITWALL_I2_DRILL_LINES` (how many lines).
#[tokio::test]
async fn i2_a_viewer_that_comes_after_an_hour_gets_the_whole_hour() {
    use pitwall_net::client::Incoming;
    use pitwall_protocol::ids::StreamName;
    let var = |name: &str| std::env::var(name).ok();
    let (Some(url), Some(build), Some(pair), Some(terminal), Some(lines)) = (
        var("PITWALL_I2_URL"),
        var("PITWALL_I2_BUILD"),
        var("PITWALL_I2_PAIR"),
        var("PITWALL_I2_DRILL"),
        var("PITWALL_I2_DRILL_LINES"),
    ) else {
        eprintln!("i2: SKIPPED, no PITWALL_I2_DRILL");
        return;
    };
    let lines: u32 = lines.parse().expect("a number of lines");
    let pair = std::fs::read_to_string(pair).expect("the pair file");
    let mut pair = pair.lines();
    let credentials = Credentials {
        device_id: pair
            .next()
            .and_then(|l| l.strip_prefix("device "))
            .expect("device line")
            .to_string(),
        token: pair.next().and_then(|l| l.strip_prefix("token ")).expect("token line").to_string(),
        build,
    };
    let mut client = Client::connect_ws(&url, &credentials)
        .await
        .unwrap_or_else(|error| panic!("{url}: {error}"));
    client.subscribe(1, &StreamName::Terminal(terminal), None).await.expect("subscribe");
    // Everything that the host sends in 10 seconds: the snapshot with its
    // scrollback, then live output. (Not "until quiet": the job may still
    // print, and a client that only reads sends no ping.)
    let mut seen: Vec<u8> = Vec::new();
    let end = tokio::time::Instant::now() + Duration::from_secs(10);
    while let Ok(next) = tokio::time::timeout_at(end, client.next()).await {
        match next.expect("no carrier error").expect("the host closed") {
            Incoming::Output { payload, .. } => seen.extend_from_slice(&payload),
            Incoming::Message(_) => {}
        }
    }
    let text = String::from_utf8_lossy(&seen);
    let missing: Vec<u32> = (1..=lines).filter(|n| !text.contains(&format!("drill {n} "))).collect();
    eprintln!(
        "i2: {} bytes for the viewer, {} of {lines} lines found",
        seen.len(),
        lines as usize - missing.len()
    );
    assert!(
        missing.is_empty(),
        "lines that the viewer did not get: {:?}",
        &missing[..missing.len().min(20)]
    );
    client.close().await;
}
