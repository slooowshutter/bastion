//! Card E5 (lead). The screen model of one terminal. CONTRACTS.md sections
//! 7.4 to 7.6.
//!
//! It takes the raw output of the PTY and gives three things: the bytes for
//! the log (with terminal queries blanked out), the answers to those queries
//! for the PTY, and on request a snapshot.
//!
//! Two parsers read every byte. The `vt100` crate keeps the screen. A second
//! `vte` parser, the scanner, finds where each escape sequence starts and
//! ends, which is what `vt100` does not tell. Both are the same parser code,
//! so they always agree on where a sequence ends.

use std::num::NonZeroU16;

use pitwall_core::limits::{SEQUENCE_HOLD_BYTES, SNAPSHOT_LINES};
use vt100::capture::{BasicFormattedCaptureRange, BasicFormattedCaptureState};

use crate::modes::ModeTracker;

/// The result of `Screen::process`.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Processed {
    /// What goes to the log. Bytes come out in the order they went in, and
    /// each query is replaced by NUL bytes of the same length. Bytes of an
    /// unfinished sequence at the end are held back and come later.
    pub log: Vec<u8>,
    /// The answers to the queries. They go to the input of the PTY.
    pub replies: Vec<u8>,
}

/// A snapshot: bytes that bring a terminal view in its start state to the
/// state of this screen.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Snapshot {
    pub bytes: Vec<u8>,
    pub cols: u16,
    pub rows: u16,
    /// Bytes at the end of what `process` gave to the log that are the head
    /// of an unfinished sequence. They are not in the snapshot. A viewer of
    /// this snapshot continues at `end of the log - behind`.
    pub behind: usize,
}

/// One finished piece of the output, as the scanner saw it.
enum Event {
    /// A printed character, or a control byte other than ENQ.
    Plain,
    /// ENQ (0x05): the answerback query.
    Enq,
    Csi {
        params: Vec<u16>,
        intermediates: Vec<u8>,
        action: char,
    },
    Esc {
        intermediates: Vec<u8>,
        byte: u8,
    },
    Osc {
        params: Vec<Vec<u8>>,
        bell: bool,
    },
    /// The head of a DCS sequence.
    Hook {
        intermediates: Vec<u8>,
        action: char,
    },
    /// One byte of the body of a DCS sequence.
    Put,
    /// The end of a DCS sequence.
    Unhook,
}

/// Collects what the scanner reports for one byte.
#[derive(Default)]
struct Collector {
    events: Vec<Event>,
}

impl vte::Perform for Collector {
    fn print(&mut self, _c: char) {
        self.events.push(Event::Plain);
    }

    fn execute(&mut self, byte: u8) {
        self.events.push(if byte == 0x05 { Event::Enq } else { Event::Plain });
    }

    fn hook(&mut self, _params: &vte::Params, intermediates: &[u8], _ignore: bool, action: char) {
        self.events.push(Event::Hook {
            intermediates: intermediates.to_vec(),
            action,
        });
    }

    fn put(&mut self, _byte: u8) {
        self.events.push(Event::Put);
    }

    fn unhook(&mut self) {
        self.events.push(Event::Unhook);
    }

    fn osc_dispatch(&mut self, params: &[&[u8]], bell_terminated: bool) {
        self.events.push(Event::Osc {
            params: params.iter().map(|p| p.to_vec()).collect(),
            bell: bell_terminated,
        });
    }

    fn csi_dispatch(&mut self, params: &vte::Params, intermediates: &[u8], _ignore: bool, action: char) {
        let params = params.iter().map(|sub| sub.first().copied().unwrap_or(0)).collect();
        self.events.push(Event::Csi {
            params,
            intermediates: intermediates.to_vec(),
            action,
        });
    }

    fn esc_dispatch(&mut self, intermediates: &[u8], _ignore: bool, byte: u8) {
        self.events.push(Event::Esc {
            intermediates: intermediates.to_vec(),
            byte,
        });
    }
}

/// What to do with a finished sequence.
enum Verdict {
    /// Not a query: it goes to the log as it is.
    Pass,
    /// A query of CONTRACTS.md section 7.5: blank it, and send this answer
    /// (which can be empty).
    Query(Vec<u8>),
}

/// The screen model.
pub struct Screen {
    parser: vt100::Parser,
    scanner: vte::Parser,
    collector: Collector,
    tracker: ModeTracker,
    cols: u16,
    rows: u16,
    /// Bytes of the unfinished sequence that are not in the log yet.
    held: Vec<u8>,
    /// Bytes of the unfinished sequence that are in the log already.
    released: usize,
    /// Inside a DCS sequence: its verdict, known from its head.
    dcs: Option<Verdict>,
    /// An OSC or DCS sequence ended with ESC. The next byte (`\`) closes it.
    closing: Option<Verdict>,
    /// Set when a finished string leaves the first bytes of the next
    /// sequence in the log: the value of `released` after `finish`.
    carry: usize,
    /// The normal screen as snapshot bytes, taken when the alternate screen
    /// was entered. The normal screen cannot change while the other is shown.
    saved_normal: Option<Vec<u8>>,
}

impl Screen {
    pub fn new(cols: u16, rows: u16) -> Screen {
        let (cols, rows) = (cols.max(1), rows.max(1));
        Screen {
            parser: vt100::Parser::new(nonzero(rows), nonzero(cols), SNAPSHOT_LINES),
            scanner: vte::Parser::new(),
            collector: Collector::default(),
            tracker: ModeTracker::new(),
            cols,
            rows,
            held: Vec::new(),
            released: 0,
            dcs: None,
            closing: None,
            carry: 0,
            saved_normal: None,
        }
    }

    /// Takes raw output of the PTY.
    pub fn process(&mut self, raw: &[u8]) -> Processed {
        let mut out = Processed::default();
        for &byte in raw {
            self.collector.events.clear();
            self.scanner.advance(&mut self.collector, &[byte]);
            let events = std::mem::take(&mut self.collector.events);
            self.held.push(byte);

            // The screen must be saved before `vt100` switches to the other one.
            if !self.parser.screen().alternate_screen() && events.iter().any(enters_alternate_screen) {
                self.saved_normal = Some(self.normal_capture());
            }
            self.parser.process(&[byte]);
            if !self.parser.screen().alternate_screen() {
                self.saved_normal = None;
            }

            if let Some(verdict) = self.judge(byte, events) {
                self.finish(verdict, &mut out);
            } else if self.held.len() > SEQUENCE_HOLD_BYTES || (self.released > 0 && !self.held.is_empty()) {
                // Too long to be a query, or its head is out already: let it flow.
                self.released += self.held.len();
                out.log.append(&mut self.held);
            }
        }
        out
    }

    /// Decides what the byte just read finished. `None`: the sequence goes on.
    fn judge(&mut self, byte: u8, events: Vec<Event>) -> Option<Verdict> {
        let mut verdict = None;
        if let Some(closed) = self.closing.take() {
            // The byte after the ESC of a string end. It is `\` in every well-formed stream.
            if byte == b'\\' {
                return Some(closed);
            }
            // If not, that ESC also opened a new sequence, and this byte goes
            // on with it. The string passes as it is. When the new sequence is
            // not finished by this byte, its first two bytes are in the log
            // already, so it can no longer be blanked.
            verdict = Some(Verdict::Pass);
            if events.is_empty() {
                self.carry = 2;
            }
        }
        for event in events {
            match event {
                Event::Plain => verdict = Some(Verdict::Pass),
                Event::Enq => verdict = Some(Verdict::Query(Vec::new())),
                Event::Csi {
                    params,
                    intermediates,
                    action,
                } => {
                    verdict = Some(match self.csi_query(&params, &intermediates, action) {
                        Some(reply) => Verdict::Query(reply),
                        None => {
                            self.tracker.csi(&params, &intermediates, action);
                            Verdict::Pass
                        }
                    });
                }
                Event::Esc { intermediates, byte } => {
                    verdict = Some(if intermediates.is_empty() && byte == b'Z' || self.holds_graphics_query() {
                        // The terminal ID query, and the end of a graphics query.
                        Verdict::Query(Vec::new())
                    } else {
                        self.tracker.esc(&intermediates, byte);
                        Verdict::Pass
                    });
                }
                Event::Osc { params, bell } => {
                    let found = match osc_query(&params, bell) {
                        Some(reply) => Verdict::Query(reply),
                        None => {
                            let borrowed: Vec<&[u8]> = params.iter().map(Vec::as_slice).collect();
                            self.tracker.osc(&borrowed);
                            Verdict::Pass
                        }
                    };
                    if byte == 0x1b {
                        self.closing = Some(found);
                    } else {
                        verdict = Some(found);
                    }
                }
                Event::Hook { intermediates, action } => {
                    self.dcs = Some(match (intermediates.as_slice(), action) {
                        (b"+", 'q') => Verdict::Query(b"\x1bP0+r\x1b\\".to_vec()),
                        (b"$", 'q') => Verdict::Query(b"\x1bP0$r\x1b\\".to_vec()),
                        _ => Verdict::Pass,
                    });
                }
                Event::Put => {}
                Event::Unhook => {
                    let found = self.dcs.take().unwrap_or(Verdict::Pass);
                    if byte == 0x1b {
                        self.closing = Some(found);
                    } else {
                        verdict = Some(found);
                    }
                }
            }
        }
        verdict
    }

    /// Moves the finished sequence to the log, blanked when it is a query.
    fn finish(&mut self, verdict: Verdict, out: &mut Processed) {
        match verdict {
            // A query whose head is in the log already cannot be blanked. It
            // passes whole, and the host stays silent: the viewer answers it.
            Verdict::Query(reply) if self.released == 0 => {
                out.log.resize(out.log.len() + self.held.len(), 0);
                out.replies.extend_from_slice(&reply);
                self.held.clear();
            }
            _ => out.log.append(&mut self.held),
        }
        self.released = std::mem::take(&mut self.carry);
    }

    /// True when the held bytes are a graphics protocol query: `APC G`, with
    /// `a=q` in the part before the first `;`. The parser reports nothing for
    /// an APC sequence, so its bytes are read here.
    fn holds_graphics_query(&self) -> bool {
        self.held.strip_prefix(b"\x1b_G").is_some_and(|body| {
            let head = body.split(|b| *b == b';' || *b == 0x1b).next().unwrap_or(&[]);
            head.split(|b| *b == b',').any(|part| part == b"a=q")
        })
    }

    /// The answer to a CSI query of CONTRACTS.md section 7.5, or `None` when
    /// the sequence is not a query.
    fn csi_query(&self, params: &[u16], intermediates: &[u8], action: char) -> Option<Vec<u8>> {
        let first = params.first().copied().unwrap_or(0);
        let alone = params.len() <= 1;
        let (row, col) = self.parser.screen().cursor_position();
        let (row, col) = (row + 1, col + 1);
        let reply = match (intermediates, action) {
            (b"", 'n') if alone && first == 5 => "\x1b[0n".to_string(),
            (b"", 'n') if alone && first == 6 => format!("\x1b[{row};{col}R"),
            (b"?", 'n') if alone && first == 6 => format!("\x1b[?{row};{col};1R"),
            (b"", 'c') if alone && first == 0 => "\x1b[?62;22c".to_string(),
            (b">", 'c') if alone && first == 0 => "\x1b[>1;10;0c".to_string(),
            (b"=", 'c') if alone && first == 0 => String::new(),
            (b">", 'q') if alone && first == 0 => "\x1bP>|Pitwall\x1b\\".to_string(),
            (b"?$", 'p') if alone => {
                let value = match (KNOWN_MODES.contains(&first), self.tracker.private_mode(first)) {
                    (false, _) => 0,
                    (true, Some(true)) => 1,
                    (true, Some(false)) => 2,
                    (true, None) => {
                        if MODES_SET_AT_START.contains(&first) {
                            1
                        } else {
                            2
                        }
                    }
                };
                format!("\x1b[?{first};{value}$y")
            }
            (b"$", 'p') => String::new(),
            (b"?", 'u') if alone && first == 0 => String::new(),
            (b"", 't') if alone && first == 18 => format!("\x1b[8;{};{}t", self.rows, self.cols),
            (b"", 't') if alone && [14, 15, 16, 19, 20, 21].contains(&first) => String::new(),
            (b"?", 'n') if alone && [15, 25, 26, 996].contains(&first) => String::new(),
            (b"*", 'y') => String::new(),
            _ => return None,
        };
        Some(reply.into_bytes())
    }

    /// Gives up the wait for the rest of an unfinished sequence and returns
    /// the held bytes for the log. The session calls it when `SEQUENCE_HOLD`
    /// passed with no new output.
    pub fn release_held(&mut self) -> Vec<u8> {
        self.released += self.held.len();
        std::mem::take(&mut self.held)
    }

    /// True when bytes of an unfinished sequence wait for `release_held`.
    pub fn holds(&self) -> bool {
        !self.held.is_empty()
    }

    pub fn resize(&mut self, cols: u16, rows: u16) {
        (self.cols, self.rows) = (cols.max(1), rows.max(1));
        self.parser.screen_mut().set_size(nonzero(self.rows), nonzero(self.cols));
    }

    pub fn size(&self) -> (u16, u16) {
        (self.cols, self.rows)
    }

    /// The scrollback and the screen of the normal screen as snapshot bytes
    /// (CONTRACTS.md section 7.6, items 1 and 2). Only valid while the normal
    /// screen is the active one.
    fn normal_capture(&self) -> Vec<u8> {
        let screen = self.parser.screen();
        let mut text = String::new();
        let mut state = BasicFormattedCaptureState::new();
        // Writing to a String cannot fail.
        let _ = screen.write_contents_formatted_basic(&mut text, BasicFormattedCaptureRange::Full(&mut state));
        let mut bytes = text.replace('\n', "\r\n").into_bytes();
        bytes.extend_from_slice(screen.contents_formatted().as_bytes());
        bytes
    }

    /// The snapshot of the current state.
    pub fn snapshot(&self) -> Snapshot {
        let screen = self.parser.screen();
        let mut bytes = if screen.alternate_screen() {
            let mut bytes = self.saved_normal.clone().unwrap_or_default();
            bytes.extend_from_slice(b"\x1b[?1049h");
            bytes.extend_from_slice(screen.contents_formatted().as_bytes());
            bytes
        } else {
            self.normal_capture()
        };
        bytes.extend_from_slice(screen.input_mode_formatted().as_bytes());
        bytes.extend_from_slice(&self.tracker.restore());
        bytes.extend_from_slice(screen.cursor_state_formatted().as_bytes());
        bytes.extend_from_slice(screen.attributes_formatted().as_bytes());
        Snapshot {
            bytes,
            cols: self.cols,
            rows: self.rows,
            behind: self.released,
        }
    }

    /// Puts this terminal back into a plain state before the restart notice
    /// (CONTRACTS.md section 7.7), and returns the bytes that do the same in
    /// a viewer: leave the alternate screen, switch off the mouse, bracketed
    /// paste, application cursor keys, focus reports and the keypad mode,
    /// empty the keyboard protocol stack, drop the origin mode and the scroll
    /// region, wrap lines again, use the ASCII character set, reset the
    /// colors, show the cursor.
    ///
    /// The cursor stays where it is, so the notice comes after the history
    /// and never over it. Two things would move it:
    /// - `ESC [ ? 1049 l` puts the cursor back to a saved place, also when
    ///   the alternate screen is not in use. So it is sent only when it is.
    /// - Dropping the origin mode or the scroll region moves the cursor to
    ///   the first line. So the bytes end with the place of the cursor.
    pub fn restart_reset(&mut self) -> Vec<u8> {
        let mut bytes = Vec::new();
        if self.parser.screen().alternate_screen() {
            bytes.extend_from_slice(b"\x1b[?1049l");
            self.process(&bytes);
        }
        // After the alternate screen is left: the cursor of the normal screen.
        let (row, col) = self.parser.screen().cursor_position();
        let rest = format!(
            "\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l\x1b[?1l\x1b[?1004l\x1b>\x1b[<99u\x1b[?6l\x1b[r\x1b[{};{}H\x1b[?7h\x1b(B\x0f\x1b[0m\x1b[?25h",
            row + 1,
            col + 1
        );
        self.process(rest.as_bytes());
        bytes.extend_from_slice(rest.as_bytes());
        bytes
    }

    /// The visible screen as plain text: one line for each row, with no
    /// colors and no empty lines at the end. For `pitwall term read`.
    pub fn text(&self) -> String {
        let text = self.parser.screen().contents();
        format!("{}\n", text.trim_end_matches('\n'))
    }

    /// The window title that the program set.
    pub fn title(&self) -> &str {
        self.tracker.title()
    }

    /// Everything that a snapshot must keep, as text. Two screens with the
    /// same text show the same thing. For tests.
    pub fn fingerprint(&self) -> String {
        let screen = self.parser.screen();
        let mut history = String::new();
        let mut state = BasicFormattedCaptureState::new();
        let _ = screen.write_contents_formatted_basic(&mut history, BasicFormattedCaptureRange::Full(&mut state));
        format!(
            "alt={} cursor={:?} hidden={}\nstate={:?}\nmodes={:?}\nhistory={:?}",
            screen.alternate_screen(),
            screen.cursor_position(),
            screen.hide_cursor(),
            screen.state_formatted(),
            String::from_utf8_lossy(&self.tracker.restore()),
            history,
        )
    }
}

/// The private modes that the host reports as known (CONTRACTS.md section 7.5).
const KNOWN_MODES: [u16; 17] = [
    1, 6, 7, 12, 25, 47, 1000, 1002, 1003, 1004, 1005, 1006, 1047, 1048, 1049, 2004, 2026,
];
/// The known modes that are set when a terminal starts.
const MODES_SET_AT_START: [u16; 2] = [7, 25];

fn nonzero(value: u16) -> NonZeroU16 {
    NonZeroU16::new(value).unwrap_or(NonZeroU16::MIN)
}

/// True for `CSI ? 47 h` and `CSI ? 1049 h`, the two forms that `vt100` knows.
fn enters_alternate_screen(event: &Event) -> bool {
    matches!(event, Event::Csi { params, intermediates, action: 'h' }
        if intermediates.as_slice() == b"?" && params.iter().any(|p| *p == 47 || *p == 1049))
}

/// The answer to an OSC query of CONTRACTS.md section 7.5, or `None` when the
/// sequence is not a query. The answer ends as the query ended.
fn osc_query(params: &[Vec<u8>], bell: bool) -> Option<Vec<u8>> {
    // Every OSC whose last part is `?` asks something.
    if params.len() < 2 || params.last().is_none_or(|last| last.as_slice() != b"?") {
        return None;
    }
    let name = params[0].as_slice();
    let color = match name {
        b"10" | b"12" if params.len() == 2 => "rgb:f4f4/f4f4/f5f5",
        b"11" if params.len() == 2 => "rgb:0000/0000/0000",
        _ => return Some(Vec::new()),
    };
    let mut reply = b"\x1b]".to_vec();
    reply.extend_from_slice(name);
    reply.push(b';');
    reply.extend_from_slice(color.as_bytes());
    reply.extend_from_slice(if bell { b"\x07" } else { b"\x1b\\" });
    Some(reply)
}
