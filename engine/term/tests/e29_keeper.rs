//! Tests of card E29 (lead): the Keeper, its wire and its client.
//! CONTRACTS-2.md section 8.1 and 8.2.

use std::io::{Read, Write};
use std::os::fd::AsFd;
use std::os::unix::net::UnixStream as StdStream;
use std::path::PathBuf;
use std::time::Duration;

use pitwall_core::limits::{KEEPER_ID_MAX, KEEPER_MAX, KEEPER_WAIT};
use pitwall_term::keeper::{KeeperClient, KeeperError, Status, serve};

struct Fixture {
    _dir: tempfile::TempDir,
    socket: PathBuf,
    stop: Option<tokio::sync::oneshot::Sender<()>>,
    served: tokio::task::JoinHandle<()>,
}

/// A Keeper in this process, on a socket in a short temp folder.
fn keeper() -> Fixture {
    let dir = tempfile::Builder::new().prefix("pwk").tempdir_in("/tmp").expect("temp dir");
    let socket = dir.path().join("keeper.sock");
    let listener = tokio::net::UnixListener::bind(&socket).expect("bind");
    let (stop, stopped) = tokio::sync::oneshot::channel::<()>();
    let served = tokio::spawn(serve(listener, async {
        let _ = stopped.await;
    }));
    Fixture {
        _dir: dir,
        socket,
        stop: Some(stop),
        served,
    }
}

/// A pair of sockets, used as a pipe: what is written to the first end is
/// read from the second.
fn pipe() -> (StdStream, StdStream) {
    StdStream::pair().expect("a socket pair")
}

#[tokio::test]
async fn e29_put_take_drop_and_list() {
    let f = keeper();
    let client = KeeperClient::connect(&f.socket).await.expect("connect");
    assert!(client.list().await.expect("list").is_empty());
    assert!(client.take("t1").await.expect("take").is_none(), "missing");

    let (mut write, read) = pipe();
    client.put("t2", read.as_fd()).await.expect("put");
    client.put("t1", read.as_fd()).await.expect("put");
    assert_eq!(client.list().await.expect("list"), ["t1", "t2"], "in the order of the bytes");
    // The Keeper holds a duplicate: ours can go.
    drop(read);
    write.write_all(b"through the keeper").expect("write");
    let mut taken = StdStream::from(client.take("t1").await.expect("take").expect("there"));
    let mut buf = [0u8; 18];
    taken.read_exact(&mut buf).expect("read");
    assert_eq!(&buf, b"through the keeper");
    // The Keeper keeps its own: a second take works too.
    assert!(client.take("t1").await.expect("take again").is_some());

    client.drop_id("t1").await.expect("drop");
    client.drop_id("t1").await.expect("a second drop is no error");
    client.drop_id("never-there").await.expect("no error");
    assert_eq!(client.list().await.expect("list"), ["t2"]);
    assert!(client.take("t1").await.expect("take").is_none());
}

#[tokio::test]
async fn e29_a_descriptor_lives_on_after_the_one_who_put_it() {
    let f = keeper();
    let (mut write, read) = pipe();
    {
        let first = KeeperClient::connect(&f.socket).await.expect("connect");
        first.put("t1", read.as_fd()).await.expect("put");
    }
    drop(read);
    // The first connection is gone. The read end is open only in the Keeper:
    // a write still works (no SIGPIPE, no error).
    write.write_all(b"still open").expect("the read end is held by the Keeper");
    let second = KeeperClient::connect(&f.socket).await.expect("connect");
    let mut taken = StdStream::from(second.take("t1").await.expect("take").expect("there"));
    let mut buf = [0u8; 10];
    taken.read_exact(&mut buf).expect("read");
    assert_eq!(&buf, b"still open");
}

#[tokio::test]
async fn e29_a_second_put_closes_the_first_descriptor() {
    let f = keeper();
    let client = KeeperClient::connect(&f.socket).await.expect("connect");
    let (mut first_write, first_read) = pipe();
    let (_second_write, second_read) = pipe();
    client.put("t1", first_read.as_fd()).await.expect("put");
    drop(first_read);
    client.put("t1", second_read.as_fd()).await.expect("put again");
    assert_eq!(client.list().await.expect("list"), ["t1"]);
    // Nobody holds the read end of the first pipe now.
    assert_eq!(
        first_write.write(b"x").expect_err("the read end is closed").kind(),
        std::io::ErrorKind::BrokenPipe
    );
}

#[tokio::test]
async fn e29_two_connections_at_the_same_time() {
    let f = keeper();
    let a = KeeperClient::connect(&f.socket).await.expect("connect");
    let b = KeeperClient::connect(&f.socket).await.expect("connect");
    let (_write, read) = pipe();
    for round in 0..50 {
        let (left_id, right_id) = (format!("a{round}"), format!("b{round}"));
        let (left, right) = tokio::join!(a.put(&left_id, read.as_fd()), b.put(&right_id, read.as_fd()));
        left.expect("put a");
        right.expect("put b");
    }
    assert_eq!(a.list().await.expect("list").len(), 100);
    assert_eq!(b.list().await.expect("list").len(), 100);
}

#[tokio::test]
async fn e29_the_keeper_is_full_at_its_limit() {
    let f = keeper();
    let client = KeeperClient::connect(&f.socket).await.expect("connect");
    let (_write, read) = pipe();
    // The limit of open files of a test process is low: raise what we can.
    let raised = rustix::process::getrlimit(rustix::process::Resource::Nofile);
    if raised.current.is_some_and(|now| now < 2 * KEEPER_MAX as u64 + 64) {
        let wanted = rustix::process::Rlimit {
            current: Some(4 * KEEPER_MAX as u64),
            maximum: raised.maximum,
        };
        if rustix::process::setrlimit(rustix::process::Resource::Nofile, wanted).is_err() {
            eprintln!("e29: SKIPPED, the limit of open files cannot be raised here");
            return;
        }
    }
    for index in 0..KEEPER_MAX {
        client
            .put(&format!("t{index:04}"), read.as_fd())
            .await
            .unwrap_or_else(|error| panic!("put {index}: {error}"));
    }
    assert!(matches!(
        client.put("one-more", read.as_fd()).await,
        Err(KeeperError::Refused(Status::Full))
    ));
    // An ID that is there can still be replaced.
    client.put("t0000", read.as_fd()).await.expect("replace at the limit");
    client.drop_id("t0001").await.expect("drop");
    client.put("one-more", read.as_fd()).await.expect("room again");
}

/// One raw request, and the raw answer.
fn raw(socket: &std::path::Path, request: &[u8]) -> Vec<u8> {
    let mut stream = StdStream::connect(socket).expect("connect");
    stream
        .set_read_timeout(Some(KEEPER_WAIT + Duration::from_secs(3)))
        .expect("timeout");
    stream.write_all(request).expect("write");
    let mut answer = Vec::new();
    let mut buf = [0u8; 64];
    // Read until the Keeper has answered with a whole response, or closed.
    loop {
        match stream.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => {
                answer.extend_from_slice(&buf[..n]);
                if answer.len() >= 7 {
                    break;
                }
            }
            Err(error) => panic!("no answer: {error}"),
        }
    }
    answer
}

fn bad() -> Vec<u8> {
    vec![b'P', b'W', b'K', 1, Status::Bad as u8, 0, 0]
}

#[tokio::test(flavor = "multi_thread")]
async fn e29_what_the_wire_refuses() {
    let f = keeper();
    let socket = f.socket.clone();
    tokio::task::spawn_blocking(move || {
        // An unknown op.
        assert_eq!(raw(&socket, b"PWK\x01\x09\x02t1"), bad());
        // A put with no descriptor.
        assert_eq!(raw(&socket, b"PWK\x01\x01\x02t1"), bad());
        // An empty ID for take, and an ID with list.
        assert_eq!(raw(&socket, b"PWK\x01\x02\x00"), bad());
        assert_eq!(raw(&socket, b"PWK\x01\x04\x02t1"), bad());
        // An ID over the limit is read to its end and refused.
        let mut long = b"PWK\x01\x02".to_vec();
        long.push((KEEPER_ID_MAX + 1) as u8);
        long.extend(std::iter::repeat_n(b'x', KEEPER_ID_MAX + 1));
        assert_eq!(raw(&socket, &long), bad());
        let mut at_limit = b"PWK\x01\x02".to_vec();
        at_limit.push(KEEPER_ID_MAX as u8);
        at_limit.extend(std::iter::repeat_n(b'x', KEEPER_ID_MAX));
        assert_eq!(
            raw(&socket, &at_limit),
            [b'P', b'W', b'K', 1, Status::Missing as u8, 0, 0],
            "an ID at the limit is fine"
        );
        // Another version: `bad`, then the connection is closed.
        let mut stream = StdStream::connect(&socket).expect("connect");
        stream.write_all(b"PWK\x02\x04\x00").expect("write");
        let mut all = Vec::new();
        stream.read_to_end(&mut all).expect("the Keeper closes after its answer");
        assert_eq!(all, bad());
        // Not our protocol: closed with no answer.
        let mut stream = StdStream::connect(&socket).expect("connect");
        stream.write_all(b"GET / HTTP/1.1\r\n").expect("write");
        let mut all = Vec::new();
        stream.read_to_end(&mut all).expect("closed");
        assert!(all.is_empty(), "{all:?}");
        // Half a request: closed after the wait, and the Keeper still serves.
        let mut stream = StdStream::connect(&socket).expect("connect");
        stream.write_all(b"PWK\x01").expect("write");
        let started = std::time::Instant::now();
        let mut all = Vec::new();
        stream.read_to_end(&mut all).expect("closed");
        assert!(all.is_empty());
        assert!(
            started.elapsed() >= KEEPER_WAIT && started.elapsed() < KEEPER_WAIT + Duration::from_secs(3),
            "{:?}",
            started.elapsed()
        );
        assert_eq!(raw(&socket, b"PWK\x01\x04\x00"), [b'P', b'W', b'K', 1, 0, 0, 0], "list still works");
    })
    .await
    .expect("the raw checks");
}

#[tokio::test]
async fn e29_a_stop_closes_everything_and_a_client_sees_it() {
    let mut f = keeper();
    let client = KeeperClient::connect(&f.socket).await.expect("connect");
    let (mut write, read) = pipe();
    client.put("t1", read.as_fd()).await.expect("put");
    drop(read);
    assert!(client.is_alive().await);
    f.stop.take().expect("the stop").send(()).expect("the Keeper listens");
    (&mut f.served).await.expect("the Keeper ended");
    // The read end is closed with the Keeper.
    assert_eq!(write.write(b"x").expect_err("closed").kind(), std::io::ErrorKind::BrokenPipe);
    // A connect to a socket file with no Keeper behind it fails soon.
    let started = std::time::Instant::now();
    assert!(KeeperClient::connect(&f.socket).await.is_err());
    assert!(started.elapsed() < KEEPER_WAIT + Duration::from_secs(2));
}

/// A Keeper that answers each `list` with one ID, the number of the request,
/// and that is slow one time: its answer to the second request comes after
/// `KEEPER_WAIT`.
fn slow_once_keeper() -> (tempfile::TempDir, PathBuf, tokio::task::JoinHandle<()>) {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let dir = tempfile::Builder::new().prefix("pwk").tempdir_in("/tmp").expect("temp dir");
    let socket = dir.path().join("keeper.sock");
    let listener = tokio::net::UnixListener::bind(&socket).expect("bind");
    let served = tokio::spawn(async move {
        let (mut stream, _) = listener.accept().await.expect("accept");
        for number in 1.. {
            let mut request = [0u8; 6];
            if stream.read_exact(&mut request).await.is_err() {
                return;
            }
            if number == 2 {
                tokio::time::sleep(KEEPER_WAIT + Duration::from_millis(300)).await;
            }
            let id = format!("answer-{number}");
            let mut answer = b"PWK\x01\x00\x00\x01".to_vec();
            answer.push(id.len() as u8);
            answer.extend_from_slice(id.as_bytes());
            if stream.write_all(&answer).await.is_err() {
                return;
            }
        }
    });
    (dir, socket, served)
}

/// Found by the checker of part 2: after a timeout the late answer stayed
/// in the socket, and the next request read it as its own.
#[tokio::test]
async fn e29_after_a_timeout_the_late_answer_is_never_read_as_the_next_one() {
    let (_dir, socket, served) = slow_once_keeper();
    let client = KeeperClient::connect(&socket).await.expect("connect");
    assert!(matches!(client.list().await, Err(KeeperError::Timeout)));
    // The late answer is in the socket now.
    tokio::time::sleep(Duration::from_millis(600)).await;
    let next = client.list().await;
    assert!(next.is_err(), "the answer of the request before was read: {next:?}");
    assert!(!client.is_alive().await, "a connection that lost its place is dead");
    served.abort();
}
