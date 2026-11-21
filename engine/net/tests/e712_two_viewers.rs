//! E712 (shared change S1, lead): a second viewer of a terminal
//! (CONTRACTS-7.md 11.5). What the engine does today: each viewer has its
//! own subscription, and a resize from one reaches the others as
//! `terminal_upserted` on the `host` stream.

use std::path::PathBuf;
use std::time::Duration;

use pitwall_core::Paths;
use pitwall_net::client::{Client, Credentials, Incoming};
use pitwall_net::conn::{self, Host, Via};
use pitwall_net::devices::DeviceStore;
use pitwall_net::local::LocalListener;
use pitwall_protocol::frame::FLAG_SNAPSHOT;
use pitwall_protocol::ids::{StreamName, new_id};
use pitwall_protocol::message::encode_client;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::command::Body as Command;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{self};
use pitwall_term::registry::{Registry, RegistryOptions};
use tokio::sync::watch;

const PATIENCE: Duration = Duration::from_secs(40);

struct TestHost {
    _dir: tempfile::TempDir,
    _stopping: watch::Sender<bool>,
    socket: PathBuf,
    credentials: Credentials,
}

impl TestHost {
    async fn start() -> TestHost {
        let dir = tempfile::Builder::new()
            .prefix("pw712")
            .tempdir_in("/tmp")
            .expect("temp dir in /tmp");
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry loads");
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: pitwall_core::BUILD.into(),
            devices,
            registry,
            stopping: stopped,
        };
        let socket = paths.socket();
        let listener = LocalListener::bind(&socket).expect("the local socket");
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "local test client".into(), Via::Local, host.clone()));
            }
        });
        TestHost {
            _dir: dir,
            _stopping: stopping,
            socket,
            credentials: Credentials {
                device_id,
                token,
                build: pitwall_core::BUILD.into(),
            },
        }
    }

    async fn connect(&self) -> Client {
        Client::connect_local(&self.socket, &self.credentials)
            .await
            .expect("the handshake works")
    }
}

async fn open(client: &mut Client) -> pb::TerminalInfo {
    let result = client
        .command(Command::OpenTerminal(pb::OpenTerminal {
            folder: "/tmp".into(),
            cols: 80,
            rows: 24,
            ..Default::default()
        }))
        .await
        .expect("open");
    match result.result {
        Some(Outcome::Terminal(info)) => info,
        other => panic!("not a terminal: {other:?}"),
    }
}

/// What one viewer of a terminal holds: the bytes of the log from `start`.
#[derive(Default)]
struct Viewer {
    start: u64,
    offset: u64,
    bytes: Vec<u8>,
    ready: bool,
}

impl Viewer {
    fn text(&self) -> String {
        String::from_utf8_lossy(&self.bytes).to_string()
    }

    /// Reads until `done`. Each output frame must start where the last one
    /// ended: no byte is lost or doubled. Upserts of the `host` stream go to
    /// `upserts`.
    async fn read(
        &mut self,
        client: &mut Client,
        handle: u16,
        upserts: &mut Vec<pb::TerminalInfo>,
        mut done: impl FnMut(&Viewer, &[pb::TerminalInfo]) -> bool,
    ) {
        while !done(self, upserts) {
            let incoming = tokio::time::timeout(PATIENCE, client.next())
                .await
                .expect("the stream goes on")
                .expect("no error")
                .expect("the host stays");
            match incoming {
                Incoming::Output { header, payload } if header.stream == handle => {
                    if header.flags & FLAG_SNAPSHOT != 0 {
                        continue;
                    }
                    assert_eq!(header.offset, self.offset, "output continues where the viewer is");
                    self.offset += payload.len() as u64;
                    self.bytes.extend(payload);
                }
                Incoming::Message(pb::HostMessage { body: Some(body) }) => match body {
                    FromHost::ResumeCurrent(m) if m.handle == u32::from(handle) => self.ready = true,
                    FromHost::ResumeDelta(m) if m.handle == u32::from(handle) => {
                        (self.start, self.offset, self.ready) = (m.from, m.from, true);
                    }
                    FromHost::ResumeReset(m) if m.handle == u32::from(handle) => {
                        let Some(pb::resume_reset::State::Terminal(terminal)) = m.state else {
                            panic!("not a terminal reset")
                        };
                        (self.start, self.offset, self.ready) = (terminal.offset, terminal.offset, true);
                        self.bytes.clear();
                    }
                    FromHost::HostEvent(pb::HostEvent {
                        event: Some(Event::TerminalUpserted(info)),
                        ..
                    }) => upserts.push(info),
                    _ => {}
                },
                _ => {}
            }
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e712_two_viewers_get_every_byte() {
    let host = TestHost::start().await;
    let mut a = host.connect().await;
    let mut b = host.connect().await;
    let terminal = open(&mut a).await;
    let name = StreamName::Terminal(terminal.terminal_id.clone());
    // Both from the start of the log.
    let from_start = Some(pb::Position {
        epoch: terminal.epoch,
        at: 0,
    });
    a.subscribe(3, &name, from_start).await.expect("subscribe");
    b.subscribe(5, &name, from_start).await.expect("subscribe");
    let (mut va, mut vb, mut ignored) = (Viewer::default(), Viewer::default(), Vec::new());
    va.read(&mut a, 3, &mut ignored, |v, _| v.ready).await;
    vb.read(&mut b, 5, &mut ignored, |v, _| v.ready).await;
    assert_eq!((va.start, vb.start), (0, 0), "both viewers start at the start of the log");

    // Much output, typed by one viewer only.
    a.input(3, terminal.epoch, b"seq 1 20000; echo end-of-$((6*7))\n")
        .await
        .expect("input");
    let end = |v: &Viewer, _: &[pb::TerminalInfo]| v.text().contains("end-of-42\r\n");
    va.read(&mut a, 3, &mut ignored, end).await;
    vb.read(&mut b, 5, &mut ignored, end).await;
    let common = va.bytes.len().min(vb.bytes.len());
    assert!(common > 100_000, "the output is all there: {common} bytes");
    assert!(
        va.bytes[..common] == vb.bytes[..common],
        "both viewers got the same bytes in the same order"
    );
    assert!(va.text().contains("\r\n19999\r\n20000\r\n"));
}

#[tokio::test(flavor = "multi_thread")]
async fn e712_resize_reaches_the_other_viewer() {
    let host = TestHost::start().await;
    let mut a = host.connect().await;
    let mut b = host.connect().await;
    let terminal = open(&mut a).await;
    let id = terminal.terminal_id.clone();
    b.subscribe(1, &StreamName::Host, None).await.expect("subscribe");
    let name = StreamName::Terminal(id.clone());
    b.subscribe(2, &name, None).await.expect("subscribe");
    let (mut viewer, mut upserts) = (Viewer::default(), Vec::new());
    viewer.read(&mut b, 2, &mut upserts, |v, _| v.ready).await;

    // A resize from one connection: the other gets the new size.
    let resize = |cols: u32, rows: u32| {
        Command::ResizeTerminal(pb::ResizeTerminal {
            terminal_id: id.clone(),
            cols,
            rows,
        })
    };
    a.command(resize(101, 31)).await.expect("resize");
    viewer
        .read(&mut b, 2, &mut upserts, |_, u| {
            u.iter().any(|i| i.terminal_id == id && (i.cols, i.rows) == (101, 31))
        })
        .await;

    // Two resizes at once, from the two connections.
    let frame = |cols: u32, rows: u32| {
        encode_client(&pb::ClientMessage {
            body: Some(FromClient::Command(pb::Command {
                command_id: new_id(),
                body: Some(resize(cols, rows)),
            })),
        })
        .expect("encodes")
    };
    let (sent_a, sent_b) = tokio::join!(a.send_frame(frame(117, 41)), b.send_frame(frame(123, 37)));
    sent_a.expect("send");
    sent_b.expect("send");
    // A list after both: the commands of one connection run in order, and
    // the two resizes run one after the other under the lock of the registry.
    let mut listed = None;
    for client in [&mut a, &mut b] {
        let result = client.command(Command::ListTerminals(pb::ListTerminals {})).await.expect("list");
        let Some(Outcome::Terminals(list)) = result.result else {
            panic!("not a list: {result:?}")
        };
        listed = Some((list.terminals[0].cols, list.terminals[0].rows));
    }
    let (cols, rows) = listed.expect("a size");
    assert!(
        [(117, 41), (123, 37)].contains(&(cols, rows)),
        "the last resize wins: {cols} by {rows}"
    );
    // The other viewer sees that size last on the `host` stream.
    viewer
        .read(&mut b, 2, &mut upserts, |_, u| {
            u.iter()
                .rev()
                .find(|i| i.terminal_id == id)
                .is_some_and(|i| (i.cols, i.rows) == (cols, rows))
        })
        .await;
    // And the PTY has it: the program reads its size.
    b.input(2, terminal.epoch, b"stty size; echo size-$((2*3))\n").await.expect("input");
    viewer.read(&mut b, 2, &mut upserts, |v, _| v.text().contains("size-6\r\n")).await;
    assert!(
        viewer.text().contains(&format!("{rows} {cols}\r\n")),
        "the PTY is {cols} by {rows}: {}",
        viewer.text()
    );
}
