//! Brief "chats", item 3: `stderr.log` of a stdio server is read in lines,
//! so a secret with line breaks (a PEM key in an environment variable) never
//! matched whole and was written in clear. Each of its lines is hidden now.

mod common;
mod support;

use std::time::{Duration, Instant};

use pitwall_protocol::pb::McpServerState as State;
use support::{P4World, PATIENCE};

#[tokio::test(flavor = "multi_thread")]
async fn fix_chats_a_secret_with_line_breaks_is_not_in_stderr_log() {
    let w = P4World::new().await;
    let made = w.upsert_server(P4World::echo_server("echo", &["TOKEN"], &[])).await;
    let lines = [
        "-----BEGIN TEST KEY-----",
        "MIIEowIBAAKCAQEAu1SU1LfVLPHCozMxH2Mo4lgOEePzNm0tRgeLezV6ffAt0gun",
        "VTLw7onLRnrq0/IzW7yWR7QkrmBL7jTKEn5u+qKhbwKfBstIs+bMY2Zkp18gnTxK",
        "-----END TEST KEY-----",
    ];
    w.set_secret(&made.server_id, "env:TOKEN", &lines.join("\n")).await;
    w.wait_server(&made.server_id, State::Ready).await;
    // `mcp_echo.py` writes `token is <TOKEN>` to its stderr: here four lines.
    let log = w.root().join("state/mcp").join(&made.server_id).join("stderr.log");
    let deadline = Instant::now() + PATIENCE;
    let text = loop {
        let text = std::fs::read_to_string(&log).unwrap_or_default();
        if text.lines().skip_while(|line| !line.starts_with("token is")).count() >= lines.len() {
            break text;
        }
        assert!(Instant::now() < deadline, "stderr.log never had the four lines: {text:?}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    };
    for line in lines {
        assert!(!text.contains(line), "a line of the secret is in stderr.log: {text:?}");
    }
    assert!(text.contains("token is <secret>\n<secret>\n<secret>\n<secret>\n"), "{text:?}");
    w.stop().await;
}
