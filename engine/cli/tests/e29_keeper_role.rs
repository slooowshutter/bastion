//! Tests of card E29 (lead): `pitwalld --role keeper` as a real process.
//! CONTRACTS-2.md section 8.1.

use std::os::fd::AsFd;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixStream;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use pitwall_core::Paths;
use pitwall_term::keeper::KeeperClient;

const ENGINE: &str = env!("CARGO_BIN_EXE_pitwalld");

fn start(root: &std::path::Path) -> Child {
    Command::new(ENGINE)
        .args(["--role", "keeper", "--root"])
        .arg(root)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .expect("pitwalld starts")
}

async fn connect(paths: &Paths) -> KeeperClient {
    let started = Instant::now();
    loop {
        if let Ok(client) = KeeperClient::connect(&paths.keeper_socket()).await {
            return client;
        }
        assert!(
            started.elapsed() < Duration::from_secs(10),
            "the Keeper was not ready in 10 seconds"
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

fn signal(child: &Child, name: &str) {
    assert!(
        Command::new("kill")
            .args([name, &child.id().to_string()])
            .status()
            .expect("kill")
            .success()
    );
}

#[tokio::test]
async fn e29_the_role_keeper_holds_a_descriptor_and_ends_clean_on_sigterm() {
    let root = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
    let paths = Paths::new(root.path());
    let mut keeper = start(root.path());
    let client = connect(&paths).await;
    let mode = |path: std::path::PathBuf| std::fs::metadata(path).expect("there").permissions().mode() & 0o777;
    assert_eq!(mode(paths.state()), 0o700);
    assert_eq!(mode(paths.keeper_socket()), 0o600);
    assert_eq!(mode(paths.keeper_log()), 0o600);

    let (mut ours, theirs) = UnixStream::pair().expect("pair");
    client.put("t1", theirs.as_fd()).await.expect("put");
    drop(theirs);
    assert_eq!(client.list().await.expect("list"), ["t1"]);

    // A hang-up does not end it.
    signal(&keeper, "-HUP");
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(keeper.try_wait().expect("wait").is_none(), "the Keeper ended on a hang-up");
    assert_eq!(client.list().await.expect("list"), ["t1"]);

    // A second Keeper on the same root is refused, and the first stays.
    let second = start(root.path()).wait_with_output().expect("the second one ends");
    assert_eq!(second.status.code(), Some(1));
    let said = String::from_utf8_lossy(&second.stderr);
    assert!(said.starts_with("pitwalld: another Keeper runs on "), "{said}");
    assert_eq!(client.list().await.expect("the first one still holds it"), ["t1"]);

    signal(&keeper, "-TERM");
    let status = tokio::task::spawn_blocking(move || keeper.wait())
        .await
        .expect("join")
        .expect("wait");
    assert!(status.success(), "{status}");
    assert!(!paths.keeper_socket().exists(), "the socket file is removed");
    use std::io::Write;
    assert_eq!(
        ours.write(b"x").expect_err("the Keeper closed its descriptor").kind(),
        std::io::ErrorKind::BrokenPipe
    );
    let log = std::fs::read_to_string(paths.keeper_log()).expect("the log");
    assert!(log.contains("the Keeper runs") && log.contains("the Keeper stops"), "{log}");
}

#[tokio::test]
async fn e29_a_keeper_starts_over_a_socket_file_that_nobody_serves() {
    let root = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
    let paths = Paths::new(root.path());
    let mut first = start(root.path());
    connect(&paths).await;
    // A crash leaves the socket file behind.
    first.kill().expect("kill");
    first.wait().expect("wait");
    assert!(paths.keeper_socket().exists());
    let mut second = start(root.path());
    let client = connect(&paths).await;
    assert!(client.list().await.expect("list").is_empty());
    signal(&second, "-TERM");
    assert!(second.wait().expect("wait").success());
}
