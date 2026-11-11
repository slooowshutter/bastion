//! Acceptance tests of card E9: the local socket carrier.
//! CONTRACTS.md sections 2.3 and 11.3.

use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::time::Duration;

use bytes::Bytes;
use pitwall_core::limits::{MAX_MESSAGE_FRAME, MAX_SOCKET_PATH};
use pitwall_net::carrier::{CarrierError, CarrierRx, CarrierTx};
use pitwall_net::local::{self, LocalListener};
use tokio::io::AsyncWriteExt;
use tokio::net::UnixStream;

const PATIENCE: Duration = Duration::from_secs(20);

/// A short folder for sockets. The temp folder of macOS is too long for some tests.
fn short_dir() -> tempfile::TempDir {
    tempfile::Builder::new()
        .prefix("pw")
        .tempdir_in("/tmp")
        .expect("temp dir in /tmp")
}

fn socket_in(dir: &tempfile::TempDir) -> PathBuf {
    dir.path().join("state").join("pitwalld.sock")
}

async fn patient<T>(what: &str, future: impl Future<Output = T>) -> T {
    tokio::time::timeout(PATIENCE, future)
        .await
        .unwrap_or_else(|_| panic!("{what}: nothing in {PATIENCE:?}"))
}

#[tokio::test]
async fn e09_frames_travel_both_ways_in_order() {
    let dir = short_dir();
    let path = socket_in(&dir);
    let listener = LocalListener::bind(&path).expect("bind");
    let (accepted, connected) = tokio::join!(listener.accept(), local::connect(&path));
    let (mut server_rx, mut server_tx) = accepted.expect("accept");
    let (mut client_rx, mut client_tx) = connected.expect("connect");

    let frames: Vec<Bytes> = vec![
        Bytes::from_static(&[0x01]),
        Bytes::from(vec![0x02; 65_536]),
        Bytes::from_static(b"\x01hello"),
    ];
    for frame in &frames {
        client_tx.send(frame.clone()).await.expect("send");
    }
    for frame in &frames {
        assert_eq!(
            patient("recv", server_rx.recv())
                .await
                .expect("recv")
                .as_ref(),
            Some(frame)
        );
    }
    server_tx
        .send(Bytes::from_static(b"\x01back"))
        .await
        .expect("send back");
    assert_eq!(
        patient("recv", client_rx.recv()).await.expect("recv"),
        Some(Bytes::from_static(b"\x01back"))
    );
}

#[tokio::test]
async fn e09_the_largest_frame_passes_and_a_larger_one_is_refused() {
    let dir = short_dir();
    let path = socket_in(&dir);
    let listener = LocalListener::bind(&path).expect("bind");
    let (accepted, connected) = tokio::join!(listener.accept(), local::connect(&path));
    let (mut server_rx, _server_tx) = accepted.expect("accept");
    let (_client_rx, mut client_tx) = connected.expect("connect");

    let largest = Bytes::from(vec![0x01; MAX_MESSAGE_FRAME]);
    let sender = tokio::spawn(async move {
        client_tx
            .send(largest)
            .await
            .expect("the largest frame is sent");
        let refused = client_tx
            .send(Bytes::from(vec![0x01; MAX_MESSAGE_FRAME + 1]))
            .await;
        assert!(
            matches!(refused, Err(CarrierError::BadFrame(_))),
            "send must refuse a frame over the limit: {refused:?}"
        );
        assert!(
            matches!(
                client_tx.send(Bytes::new()).await,
                Err(CarrierError::BadFrame(_))
            ),
            "send must refuse an empty frame"
        );
        client_tx
    });
    assert_eq!(
        patient("recv", server_rx.recv())
            .await
            .expect("recv")
            .map(|f| f.len()),
        Some(MAX_MESSAGE_FRAME)
    );
    patient("sender", sender).await.expect("sender task");
}

#[tokio::test]
async fn e09_a_bad_length_from_the_peer_is_a_bad_frame() {
    for prefix in [
        [0u8, 0, 0, 0],
        (MAX_MESSAGE_FRAME as u32 + 1).to_le_bytes(),
        [0xff, 0xff, 0xff, 0xff],
    ] {
        let dir = short_dir();
        let path = socket_in(&dir);
        let listener = LocalListener::bind(&path).expect("bind");
        let (accepted, raw) = tokio::join!(listener.accept(), UnixStream::connect(&path));
        let (mut server_rx, _server_tx) = accepted.expect("accept");
        let mut raw = raw.expect("raw connect");
        // Only the 4 bytes of the length: the error must not wait for the frame.
        raw.write_all(&prefix).await.expect("write");
        let got = patient("recv", server_rx.recv()).await;
        assert!(
            matches!(got, Err(CarrierError::BadFrame(_))),
            "length {prefix:?} must be a bad frame, got {got:?}"
        );
    }
}

#[tokio::test]
async fn e09_the_end_between_records_is_a_normal_close_and_inside_a_record_an_error() {
    let dir = short_dir();
    let path = socket_in(&dir);
    let listener = LocalListener::bind(&path).expect("bind");

    let (accepted, raw) = tokio::join!(listener.accept(), UnixStream::connect(&path));
    let (mut server_rx, _server_tx) = accepted.expect("accept");
    let mut raw = raw.expect("raw connect");
    raw.write_all(&[2, 0, 0, 0, 0x01, 0x07])
        .await
        .expect("write");
    drop(raw);
    assert_eq!(
        patient("recv", server_rx.recv()).await.expect("recv"),
        Some(Bytes::from_static(&[0x01, 0x07]))
    );
    assert_eq!(
        patient("recv", server_rx.recv())
            .await
            .expect("the end between two records"),
        None
    );

    let (accepted, raw) = tokio::join!(listener.accept(), UnixStream::connect(&path));
    let (mut server_rx, _server_tx) = accepted.expect("accept");
    let mut raw = raw.expect("raw connect");
    raw.write_all(&[9, 0, 0, 0, 0x01, 0x07])
        .await
        .expect("write");
    drop(raw);
    assert!(
        matches!(
            patient("recv", server_rx.recv()).await,
            Err(CarrierError::Io(_))
        ),
        "the end inside a record is an error"
    );
}

#[tokio::test]
async fn e09_recv_can_be_dropped_and_called_again() {
    let dir = short_dir();
    let path = socket_in(&dir);
    let listener = LocalListener::bind(&path).expect("bind");
    let (accepted, raw) = tokio::join!(listener.accept(), UnixStream::connect(&path));
    let (mut server_rx, _server_tx) = accepted.expect("accept");
    let mut raw = raw.expect("raw connect");

    // One record of 6 bytes, written in three parts with a pause after each.
    // The reader gives up on each recv after a short time and calls it again.
    let writer = tokio::spawn(async move {
        for part in [
            &[6u8, 0][..],
            &[0, 0, 0x01, b'a'][..],
            &[b'b', b'c', b'd', b'e'][..],
        ] {
            raw.write_all(part).await.expect("write");
            tokio::time::sleep(Duration::from_millis(120)).await;
        }
        raw
    });
    let mut frame = None;
    for _ in 0..400 {
        match tokio::time::timeout(Duration::from_millis(15), server_rx.recv()).await {
            Ok(got) => {
                frame = got.expect("recv");
                break;
            }
            Err(_) => continue,
        }
    }
    assert_eq!(
        frame,
        Some(Bytes::from_static(b"\x01abcde")),
        "a dropped recv lost bytes"
    );
    writer.await.expect("writer task");
}

#[tokio::test]
async fn e09_close_then_send_fails() {
    let dir = short_dir();
    let path = socket_in(&dir);
    let listener = LocalListener::bind(&path).expect("bind");
    let (accepted, connected) = tokio::join!(listener.accept(), local::connect(&path));
    let (mut server_rx, _server_tx) = accepted.expect("accept");
    let (_client_rx, mut client_tx) = connected.expect("connect");

    client_tx
        .send(Bytes::from_static(b"\x01last"))
        .await
        .expect("send");
    client_tx.close().await;
    assert!(matches!(
        client_tx.send(Bytes::from_static(b"\x01more")).await,
        Err(CarrierError::Closed)
    ));
    assert_eq!(
        patient("recv", server_rx.recv()).await.expect("recv"),
        Some(Bytes::from_static(b"\x01last")),
        "close sends what was buffered"
    );
    assert_eq!(patient("recv", server_rx.recv()).await.expect("recv"), None);
}

#[tokio::test]
async fn e09_the_socket_and_its_folder_are_private() {
    let dir = short_dir();
    let path = socket_in(&dir);
    let _listener = LocalListener::bind(&path).expect("bind makes the folder");
    let folder = std::fs::metadata(path.parent().expect("parent"))
        .expect("folder")
        .permissions()
        .mode()
        & 0o777;
    let socket = std::fs::metadata(&path)
        .expect("socket")
        .permissions()
        .mode()
        & 0o777;
    assert_eq!(folder, 0o700, "the folder of the socket");
    assert_eq!(socket, 0o600, "the socket file");
}

#[tokio::test]
async fn e09_a_stale_file_is_replaced_and_a_live_socket_is_not() {
    let dir = short_dir();
    let path = socket_in(&dir);
    std::fs::create_dir_all(path.parent().expect("parent")).expect("mkdir");

    // A socket file that nobody listens on: left over by an engine that died.
    drop(std::os::unix::net::UnixListener::bind(&path).expect("std bind"));
    assert!(path.exists(), "std leaves the file behind");
    let listener = LocalListener::bind(&path).expect("a stale socket file is replaced");

    let second = LocalListener::bind(&path);
    assert_eq!(
        second.err().map(|e| e.kind()),
        Some(std::io::ErrorKind::AddrInUse),
        "a second engine on the same socket"
    );
    assert!(
        path.exists(),
        "the failed bind must not remove the socket of the first engine"
    );
    let (accepted, connected) = tokio::join!(listener.accept(), local::connect(&path));
    accepted.expect("the first listener still works");
    connected.expect("connect");

    drop(listener);
    assert!(!path.exists(), "drop removes the socket file");
}

#[tokio::test]
async fn e09_a_path_that_is_too_long_is_refused_with_its_cause() {
    let dir = short_dir();
    let long = dir
        .path()
        .join("x".repeat(MAX_SOCKET_PATH))
        .join("pitwalld.sock");
    let error = LocalListener::bind(&long)
        .err()
        .expect("a path over the limit");
    let text = error.to_string();
    assert!(
        text.contains(&MAX_SOCKET_PATH.to_string()),
        "the error names the limit: {text}"
    );
    assert!(
        !long.parent().expect("parent").exists(),
        "nothing is made for a path that is refused"
    );
}

#[tokio::test]
async fn e09_connect_to_nothing_is_an_error() {
    let dir = short_dir();
    assert!(local::connect(&socket_in(&dir)).await.is_err());
}
