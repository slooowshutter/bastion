//! Tests of card E7 (lead): stream resume. CONTRACTS.md section 6.

mod common;

use std::time::Duration;

use bastion_core::EngineError;
use bastion_protocol::frame::FLAG_SNAPSHOT;
use bastion_protocol::message::{HostFrame, decode_host};
use bastion_protocol::pb::host_message::Body;
use bastion_protocol::pb::{self, ResetReason};
use bastion_protocol::position::{Advance, TermCursor};
use bastion_term::resume::{self, ResumePlan};
use bastion_term::screen::Screen;
use bastion_term::session::TerminalSession;
use common::{PATIENCE, log_from, sh, small_log, start, wait_for};
use tokio::sync::mpsc;
use tokio::task::JoinHandle;

const HANDLE: u16 = 7;

/// A client of one terminal stream, as CONTRACTS.md section 6.3 describes it.
#[derive(Default)]
struct Viewer {
    /// The copy: the snapshot of the last reset (empty with none), then the
    /// bytes that were applied after it.
    snapshot: Vec<u8>,
    size: (u16, u16),
    bytes: Vec<u8>,
    cursor: Option<TermCursor>,
    /// Snapshot bytes that are still to come.
    snapshot_left: u64,
    answers: Vec<String>,
    resets: Vec<ResetReason>,
}

impl Viewer {
    /// A viewer that holds the first `at` bytes of `log` from an earlier connection.
    fn holding(log: &[u8], epoch: u32, at: u64) -> Viewer {
        Viewer {
            bytes: log[..at as usize].to_vec(),
            cursor: Some(TermCursor { epoch, offset: at }),
            size: (80, 24),
            ..Viewer::default()
        }
    }

    fn position(&self) -> Option<pb::Position> {
        self.cursor.map(|c| pb::Position {
            epoch: c.epoch,
            at: c.offset,
        })
    }

    fn apply(&mut self, frame: &[u8]) {
        match decode_host(frame).expect("a frame of the host decodes") {
            HostFrame::Message(pb::HostMessage { body: Some(body) }) => match body {
                Body::ResumeCurrent(current) => {
                    assert_eq!(current.handle, u32::from(HANDLE));
                    self.answers.push("current".into());
                }
                Body::ResumeDelta(delta) => {
                    let cursor = self.cursor.expect("a delta only for a viewer with a position");
                    assert_eq!(
                        (delta.handle, delta.epoch, delta.from),
                        (u32::from(HANDLE), cursor.epoch, cursor.offset)
                    );
                    self.answers.push(format!("delta to {}", delta.to));
                }
                Body::ResumeReset(reset) => {
                    let Some(pb::resume_reset::State::Terminal(terminal)) = reset.state else {
                        panic!("a terminal reset has a TerminalReset")
                    };
                    self.resets.push(ResetReason::try_from(reset.reason).expect("a known reason"));
                    self.answers.push("reset".into());
                    self.snapshot.clear();
                    self.bytes.clear();
                    self.size = (terminal.cols as u16, terminal.rows as u16);
                    self.snapshot_left = terminal.snapshot_bytes;
                    self.cursor = Some(TermCursor {
                        epoch: reset.epoch,
                        offset: terminal.offset,
                    });
                }
                other => panic!("not a message of a terminal stream: {other:?}"),
            },
            HostFrame::Message(_) => panic!("a message with no body"),
            HostFrame::Output { header, payload } => {
                assert_eq!(header.stream, HANDLE);
                if header.flags & FLAG_SNAPSHOT != 0 {
                    assert_eq!(header.offset, self.snapshot.len() as u64, "snapshot parts come in order");
                    self.snapshot.extend_from_slice(payload);
                    self.snapshot_left = self
                        .snapshot_left
                        .checked_sub(payload.len() as u64)
                        .expect("more snapshot bytes than announced");
                } else {
                    assert_eq!(self.snapshot_left, 0, "output before the snapshot was whole");
                    let cursor = self.cursor.as_mut().expect("output only after a resume answer");
                    assert_eq!(
                        cursor.accept(&header, payload.len()),
                        Advance::Applied,
                        "frame at {} for a viewer at {}",
                        header.offset,
                        cursor.offset
                    );
                    self.bytes.extend_from_slice(payload);
                }
            }
        }
    }

    fn offset(&self) -> u64 {
        if self.snapshot_left > 0 {
            0
        } else {
            self.cursor.map_or(0, |c| c.offset)
        }
    }

    /// What the viewer shows.
    fn screen(&self) -> String {
        let mut screen = Screen::new(self.size.0, self.size.1);
        screen.process(&self.snapshot);
        screen.process(&self.bytes);
        screen.fingerprint()
    }
}

/// Starts `resume::serve` for a viewer. Frames arrive on the channel.
fn serve(
    session: &TerminalSession,
    position: Option<pb::Position>,
    queue: usize,
) -> (mpsc::Receiver<Vec<u8>>, JoinHandle<Result<(), EngineError>>) {
    let (tx, rx) = mpsc::channel::<Vec<u8>>(queue);
    let task = tokio::spawn(resume::serve(session.clone(), HANDLE, position, move |frame: Vec<u8>| {
        let tx = tx.clone();
        async move {
            tx.send(frame)
                .await
                .map_err(|_| EngineError::internal("test", "the viewer is gone"))
        }
    }));
    (rx, task)
}

/// Feeds frames to the viewer until it holds everything up to `end`.
async fn follow(viewer: &mut Viewer, rx: &mut mpsc::Receiver<Vec<u8>>, end: u64) {
    while viewer.answers.is_empty() || viewer.offset() < end {
        let frame = tokio::time::timeout(PATIENCE, rx.recv())
            .await
            .expect("a frame in time")
            .expect("the stream goes on");
        viewer.apply(&frame);
    }
}

fn straight(log: &[u8]) -> String {
    let mut screen = Screen::new(80, 24);
    screen.process(log);
    screen.fingerprint()
}

const LINES: &str = "i=0; while [ $i -lt 400 ]; do printf 'line %s \\033[1;3%sm colored \\033[0m\\r\\n' $i $((i % 7)); i=$((i+1)); done; read x; echo more-output; read y";

#[tokio::test(flavor = "multi_thread")]
async fn e07_resume_any_cut_equals_straight() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start(LINES, dir.path()).await;
    wait_for(&session, "line 399 ").await;
    tokio::time::sleep(Duration::from_millis(100)).await;
    let log = log_from(&session, 0);
    let (epoch, end) = (session.log().epoch(), log.len() as u64);

    let mut cuts: Vec<u64> = (0..=50).map(|i| end * i / 50).collect();
    cuts.extend([1, 2, end - 1]);
    for cut in cuts {
        let mut viewer = Viewer::holding(&log, epoch, cut);
        let (mut rx, task) = serve(&session, viewer.position(), 64);
        follow(&mut viewer, &mut rx, end).await;
        task.abort();
        assert_eq!(viewer.bytes, log, "a viewer that resumed at {cut} does not hold the log");
        let expected = if cut == end {
            "current".to_string()
        } else {
            format!("delta to {end}")
        };
        assert_eq!(viewer.answers, [expected], "the answer for a viewer at {cut}");
    }

    // A viewer with no copy: a snapshot, then the rest. It shows the same screen.
    let mut fresh = Viewer::default();
    let (mut rx, task) = serve(&session, None, 64);
    follow(&mut fresh, &mut rx, end).await;
    task.abort();
    assert_eq!(fresh.resets, [ResetReason::First]);
    assert_eq!(fresh.screen(), straight(&log));
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e07_live_bytes_follow_the_answer_with_nothing_between() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start(LINES, dir.path()).await;
    wait_for(&session, "line 399 ").await;
    let epoch = session.log().epoch();
    let log = log_from(&session, 0);

    // The viewer subscribes at the end, and output comes right after.
    let mut viewer = Viewer::holding(&log, epoch, log.len() as u64);
    let (mut rx, task) = serve(&session, viewer.position(), 64);
    session.input(epoch, b"\n").await.expect("input");
    wait_for(&session, "more-output").await;
    tokio::time::sleep(Duration::from_millis(100)).await;
    let end = session.log().end();
    follow(&mut viewer, &mut rx, end).await;
    assert_eq!(
        viewer.bytes,
        log_from(&session, 0),
        "the live bytes continue the copy with no gap and no repeat"
    );
    assert!(viewer.answers[0] == "current" || viewer.answers[0].starts_with("delta"));
    task.abort();
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e07_new_epoch_resets_viewer() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("echo hello; read x", dir.path()).await;
    wait_for(&session, "hello").await;
    let (epoch, end) = (session.log().epoch(), session.log().end());

    let reason_for = |position: Option<pb::Position>| {
        let session = session.clone();
        async move {
            match resume::plan(&session, position).await.expect("a plan") {
                ResumePlan::Reset {
                    reason,
                    epoch: new_epoch,
                    offset,
                    snapshot,
                    ..
                } => {
                    assert_eq!(new_epoch, epoch, "a reset carries the epoch of the terminal");
                    assert!(offset <= end + 64);
                    assert!(String::from_utf8_lossy(&snapshot).contains("hello"));
                    Some(reason)
                }
                _ => None,
            }
        }
    };
    assert_eq!(reason_for(None).await, Some(ResetReason::First));
    assert_eq!(
        reason_for(Some(pb::Position { epoch: epoch + 1, at: 3 })).await,
        Some(ResetReason::NewEpoch),
        "a client from a later epoch"
    );
    assert_eq!(
        reason_for(Some(pb::Position { epoch: 0, at: 3 })).await,
        Some(ResetReason::NewEpoch),
        "a client from an older epoch"
    );
    assert_eq!(
        reason_for(Some(pb::Position { epoch, at: end + 1 })).await,
        Some(ResetReason::Ahead)
    );
    assert_eq!(
        resume::plan(&session, Some(pb::Position { epoch, at: end })).await.expect("a plan"),
        ResumePlan::Current { epoch, offset: end }
    );
    assert_eq!(
        resume::plan(&session, Some(pb::Position { epoch, at: 2 })).await.expect("a plan"),
        ResumePlan::Delta { epoch, from: 2, to: end }
    );
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e07_a_gap_in_the_log_gets_a_reset() {
    // A small log: segments of 1,000 bytes and 10,000 bytes for a day.
    let dir = tempfile::tempdir().expect("temp dir");
    let session = TerminalSession::start(sh(LINES), dir.path(), None, small_log())
        .await
        .expect("the session starts");
    wait_for_tail(&session, "line 399 ").await;
    let (epoch, end) = (session.log().epoch(), session.log().end());
    assert!(end > 12_000, "the script printed {end} bytes");

    let plan = resume::plan(&session, Some(pb::Position { epoch, at: 6_000 }))
        .await
        .expect("a plan");
    assert!(
        matches!(
            plan,
            ResumePlan::Reset {
                reason: ResetReason::Gap,
                ..
            }
        ),
        "a viewer inside the removed middle: {plan:?}"
    );
    let plan = resume::plan(&session, Some(pb::Position { epoch, at: 100 })).await.expect("a plan");
    assert!(
        matches!(
            plan,
            ResumePlan::Reset {
                reason: ResetReason::Gap,
                ..
            }
        ),
        "a viewer before the removed middle: {plan:?}"
    );
    let plan = resume::plan(&session, Some(pb::Position { epoch, at: end - 200 }))
        .await
        .expect("a plan");
    assert_eq!(
        plan,
        ResumePlan::Delta {
            epoch,
            from: end - 200,
            to: end
        },
        "a viewer after the gap gets the exact bytes"
    );

    // The reset gives a viewer that shows the same as the terminal itself.
    let mut viewer = Viewer::default();
    let (mut rx, task) = serve(&session, Some(pb::Position { epoch, at: 6_000 }), 64);
    follow(&mut viewer, &mut rx, end).await;
    task.abort();
    assert_eq!(viewer.resets, [ResetReason::Gap]);
    let own = session.snapshot().await.expect("snapshot");
    let mut host = Screen::new(own.cols, own.rows);
    host.process(&own.bytes);
    assert_eq!(viewer.screen(), host.fingerprint());
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e07_a_closed_terminal_ends_its_streams_after_the_last_byte() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("echo one; read x; echo last-words", dir.path()).await;
    wait_for(&session, "one").await;
    let epoch = session.log().epoch();
    let mut viewer = Viewer::default();
    let (mut rx, task) = serve(&session, None, 64);

    session.input(epoch, b"\n").await.expect("input");
    wait_for(&session, "last-words").await;
    session.stop().await;
    let end = session.log().end();
    follow(&mut viewer, &mut rx, end).await;
    assert!(
        String::from_utf8_lossy(&[viewer.snapshot.clone(), viewer.bytes.clone()].concat()).contains("last-words"),
        "the rest of the log arrives before the end"
    );
    let result = tokio::time::timeout(PATIENCE, task)
        .await
        .expect("serve ends after a stop")
        .expect("the task");
    assert_eq!(result, Ok(()));
    assert!(rx.recv().await.is_none(), "nothing comes after the end");
}

#[tokio::test(flavor = "multi_thread")]
async fn e07_a_viewer_that_falls_32_mib_behind_gets_a_reset() {
    // 34 MB of output while one viewer does not read at all.
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start(
        "read go; head -c 34000000 /dev/zero | tr '\\0' 'x'; echo; echo the-end; read x",
        dir.path(),
    )
    .await;
    let epoch = session.log().epoch();
    let mut stuck = Viewer::default();
    let (mut rx, task) = serve(&session, None, 1);
    follow(&mut stuck, &mut rx, session.log().end()).await;

    session.input(epoch, b"\n").await.expect("input");
    // As long as the log grows: on a busy Mac 34 MB take minutes.
    let mut end = session.end();
    let mut seen = 0;
    while seen <= 34_000_000 {
        seen = *tokio::time::timeout(PATIENCE, end.wait_for(|e| *e > seen))
            .await
            .expect("the output goes on")
            .expect("the end channel");
    }
    wait_for_tail(&session, "the-end").await;
    let end = session.log().end();

    // A viewer that comes back from far behind.
    let plan = resume::plan(&session, Some(pb::Position { epoch, at: 10 })).await.expect("a plan");
    assert!(
        matches!(
            plan,
            ResumePlan::Reset {
                reason: ResetReason::TooFarBehind,
                ..
            }
        ),
        "{} bytes behind",
        end - 10
    );
    let near = end - 1_000_000;
    assert_eq!(
        resume::plan(&session, Some(pb::Position { epoch, at: near }))
            .await
            .expect("a plan"),
        ResumePlan::Delta {
            epoch,
            from: near,
            to: end
        }
    );

    // The stuck viewer reads again. It was never a queue in memory: it gets a
    // reset in the middle of its stream, and then shows the right screen.
    follow(&mut stuck, &mut rx, end).await;
    task.abort();
    assert!(
        stuck.resets.contains(&ResetReason::TooFarBehind),
        "the resets of the stuck viewer: {:?}",
        stuck.resets
    );
    let own = session.snapshot().await.expect("snapshot");
    let mut host = Screen::new(own.cols, own.rows);
    host.process(&own.bytes);
    assert_eq!(stuck.screen(), host.fingerprint());
    session.stop().await;
}

/// Like `wait_for`, but looks only at the last bytes of a large log.
async fn wait_for_tail(session: &TerminalSession, needle: &str) {
    let deadline = std::time::Instant::now() + PATIENCE;
    loop {
        let end = session.log().end();
        let tail = log_from(session, end.saturating_sub(4_000));
        if String::from_utf8_lossy(&tail).contains(needle) {
            return;
        }
        assert!(std::time::Instant::now() < deadline, "no {needle:?} at the end of the log");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}
