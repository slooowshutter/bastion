//! Every number of CONTRACTS.md section 5. Code never writes one of these
//! numbers a second time. The Swift copy is `Limits.swift` in PitwallKit.

use std::time::Duration;

pub use pitwall_protocol::frame::{HEADER_LEN, MAX_MESSAGE_FRAME, MAX_TERMINAL_FRAME, MAX_TERMINAL_PAYLOAD};

/// A viewer that is at most this far behind gets the exact bytes (32 MiB).
/// Farther behind, it gets a snapshot.
pub const RESUME_WINDOW_BYTES: u64 = 32 * 1024 * 1024;

/// Lines of scrollback in a snapshot, above the screen.
pub const SNAPSHOT_LINES: usize = 5_000;

/// Output of a terminal is grouped in windows of this length. The first
/// chunk after an idle time goes out at once.
pub const OUTPUT_WINDOW: Duration = Duration::from_millis(5);

/// A client drops input that waited longer than this, with a notice.
pub const INPUT_MAX_AGE: Duration = Duration::from_secs(2);

/// A client sends a ping this often.
pub const PING_INTERVAL: Duration = Duration::from_secs(10);

/// Two missed pings, plus half an interval for the third one to arrive: a
/// host that got no frame for this long closes.
pub const PING_TIMEOUT: Duration = Duration::from_secs(25);

/// `hello` must arrive this soon after the connection opens.
pub const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);

/// The first frame of a connection is at most this large (64 KiB). A real
/// `hello` is a few hundred bytes, and a peer that has shown no token yet
/// gets little memory.
pub const MAX_HELLO_BYTES: usize = 64 * 1024;

/// The log of one terminal keeps at most this many bytes of one UTC day
/// (256 MiB, owner decision 9). Above it, the start and the end of the day
/// stay and the middle goes.
pub const LOG_DAY_LIMIT_BYTES: u64 = 256 * 1024 * 1024;

/// Size of one segment file of a terminal log (8 MiB).
pub const LOG_SEGMENT_BYTES: u64 = 8 * 1024 * 1024;

/// Wait after each step of the stop sequence: interrupt, terminate, kill.
pub const STOP_STEP_WAIT: Duration = Duration::from_secs(2);

/// A stored command result is kept this long (7 days).
pub const COMMAND_RESULT_TTL: Duration = Duration::from_secs(7 * 24 * 60 * 60);

/// A terminal is at least this big and at most this big, in both directions.
pub const MIN_TERMINAL_SIZE: u16 = 2;
pub const MAX_TERMINAL_SIZE: u16 = 1_000;

/// The size of a terminal when `open_terminal` gives 0 for both.
pub const DEFAULT_COLS: u16 = 80;
pub const DEFAULT_ROWS: u16 = 24;

/// An unfinished escape sequence at the end of the output is held back this
/// long, so that a terminal query can be removed whole (section 7.5).
pub const SEQUENCE_HOLD: Duration = Duration::from_millis(50);

/// An unfinished escape sequence is held back up to this many bytes.
pub const SEQUENCE_HOLD_BYTES: usize = 4_096;

/// Input that waits for a program that does not read it, at most (4 MiB).
/// More input for that terminal is refused with `LIMIT_EXCEEDED`.
pub const INPUT_QUEUE_BYTES: usize = 4 * 1024 * 1024;

/// Answers of the host to terminal queries are dropped while more than this
/// (64 KiB) waits for a program that does not read.
pub const ANSWER_QUEUE_BYTES: usize = 64 * 1024;

/// The screen model takes the output of a terminal in pieces of this size
/// (4 KiB), and looks for input, a stop or a snapshot between two pieces.
pub const OUTPUT_SLICE_BYTES: usize = 4 * 1024;

/// A snapshot that is taken inside an unfinished sequence lets the viewer
/// read the head of that sequence again from the log, up to this many bytes
/// (64 KiB). Inside a longer one the snapshot holds only the two bytes that
/// open it, and the viewer goes on at the end of the log.
pub const SNAPSHOT_HEAD_BYTES: usize = 64 * 1024;

/// The title of a terminal is at most this long. A longer one is cut at a
/// character border.
pub const TITLE_MAX_BYTES: usize = 256;

/// The pause between the two size changes that make a program draw again.
pub const REDRAW_PAUSE: Duration = Duration::from_millis(30);

/// The keyboard protocol stack of a terminal holds at most this many entries.
pub const KEYBOARD_STACK_MAX: usize = 16;

/// The pong of the wake probe must arrive this soon (client side).
pub const PROBE_TIMEOUT: Duration = Duration::from_secs(2);

/// `pitwall doctor` warns below this much free disk space (30 GB).
pub const DISK_LOW_BYTES: u64 = 30_000_000_000;

/// The port of the stable engine on a host, and of the test engine.
pub const PORT_STABLE: u16 = 7433;
pub const PORT_TEST: u16 = 7434;

/// Longest path of a Unix socket that macOS takes, without the final zero.
pub const MAX_SOCKET_PATH: usize = 103;
