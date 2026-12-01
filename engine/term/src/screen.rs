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

use bastion_core::limits::{SEQUENCE_HOLD_BYTES, SNAPSHOT_HEAD_BYTES, SNAPSHOT_LINES};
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
    /// this snapshot continues at `end of the log - behind`. At most
    /// `SNAPSHOT_HEAD_BYTES`.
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

/// Takes what the scanner reports for plain text, and keeps none of it.
struct Unheard;

impl vte::Perform for Unheard {}

/// Where the output is, by the rules of the state machine that every
/// terminal parser follows.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Place {
    /// Between two sequences.
    Ground,
    /// After ESC, before the byte that ends the sequence or says its kind.
    Escape,
    /// In a CSI sequence, before its final byte.
    Csi,
    /// In the body of a string sequence.
    String(Kind),
    /// After the ESC that ends a string. The next byte should be `\`.
    StringEnd(Kind),
}

/// The kinds of string sequences.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Kind {
    /// `ESC ]`. BEL ends it too.
    Osc,
    /// `ESC P`.
    Dcs,
    /// `ESC X`, `ESC ^` and `ESC _` (SOS, PM, APC).
    Other,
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
    /// A string sequence met its ESC: the verdict of the string. The next
    /// byte (`\`) closes it.
    closing: Option<Verdict>,
    /// Where the output is: between sequences, or inside one.
    place: Place,
    /// The places in `held` of control bytes that ran inside a sequence
    /// (`ESC [ 6 LF n` runs the line feed). A blanked query keeps them.
    ran_inside: Vec<usize>,
    /// The first bytes of the unfinished sequence: ESC, and the byte that
    /// says its kind. For a snapshot inside a very long sequence.
    opener: Vec<u8>,
    /// How many bytes the character that is held still needs.
    utf8_left: u8,
    /// The cursor that `ESC 7` saved, for the normal screen and for the
    /// alternate one. `ESC 8` goes back to it, so a snapshot must hold it.
    saved_cursor: [Option<(u16, u16)>; 2],
    /// The bytes that set the colors that `ESC 7` saved. One slot for both
    /// screens: that is how `vt100` keeps them.
    saved_colors: Option<Vec<u8>>,
    /// The normal screen as snapshot bytes, taken when the alternate screen
    /// was entered. The normal screen cannot change while the other is shown.
    saved_normal: Option<Vec<u8>>,
    /// The last `saved_normal`, kept after the alternate screen was left.
    normal_kept: Option<Vec<u8>>,
    /// The normal screen changed since `normal_kept` was taken.
    normal_changed: bool,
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
            place: Place::Ground,
            ran_inside: Vec::new(),
            opener: Vec::new(),
            saved_cursor: [None, None],
            saved_colors: None,
            utf8_left: 0,
            saved_normal: None,
            normal_kept: None,
            normal_changed: true,
        }
    }

    /// Takes raw output of the PTY.
    pub fn process(&mut self, raw: &[u8]) -> Processed {
        let mut out = Processed::default();
        let mut rest = raw;
        while let Some(&byte) = rest.first() {
            // Plain text between two sequences goes in one piece: one byte
            // at a time costs two parser calls for each printed character.
            let resting = self.place == Place::Ground && self.held.is_empty() && self.utf8_left == 0 && self.released == 0;
            let run = if resting { plain_run(rest) } else { 0 };
            if run > 0 {
                self.process_plain(&rest[..run], &mut out);
                rest = &rest[run..];
            } else {
                self.process_byte(byte, &mut out);
                rest = &rest[1..];
            }
        }
        out
    }

    /// A run of `plain_run` while no sequence is open: what one byte at a
    /// time gives, in one call to each parser. Plain text cannot switch
    /// the screen or save the cursor, and every byte of it goes to the log.
    fn process_plain(&mut self, run: &[u8], out: &mut Processed) {
        // The scanner reads the run so that its state stays right. What it
        // reports is one `Plain` for each character, and a list of them
        // would keep the room of the longest run for ever.
        self.scanner.advance(&mut Unheard, run);
        // A run is never empty, and its characters change the screen in use.
        if !self.parser.screen().alternate_screen() {
            self.normal_changed = true;
        }
        self.parser.process(run);
        out.log.extend_from_slice(run);
    }

    /// One byte, with what the scanner reports for it.
    fn process_byte(&mut self, byte: u8, out: &mut Processed) {
        self.collector.events.clear();
        self.scanner.advance(&mut self.collector, &[byte]);
        // Lent out and given back below, so that its room serves the next byte.
        let mut events = std::mem::take(&mut self.collector.events);

        // The screen must be saved before `vt100` switches to the other
        // one. The capture is costly (the whole scrollback), so the last
        // one is used again when the normal screen did not change since:
        // a program that switches back and forth a thousand times in one
        // write must not hold this terminal for seconds.
        if !self.parser.screen().alternate_screen() {
            if events.iter().any(enters_alternate_screen) {
                let kept = self.normal_kept.take().filter(|_| !self.normal_changed);
                self.saved_normal = Some(kept.unwrap_or_else(|| self.normal_capture()));
                self.normal_changed = false;
            } else if !events.iter().all(switches_screen) {
                self.normal_changed = true;
            }
        }
        self.track_saved_cursor(&events);
        self.parser.process(&[byte]);
        if !self.parser.screen().alternate_screen()
            && let Some(saved) = self.saved_normal.take()
        {
            self.normal_kept = Some(saved);
        }

        self.place(byte, &mut events, out);
        events.clear();
        self.collector.events = events;
        if !self.held.is_empty() && (self.held.len() > SEQUENCE_HOLD_BYTES || self.released > 0) {
            // Too long to be a query, or its head is out already: let it flow.
            self.released += self.held.len();
            out.log.append(&mut self.held);
            self.ran_inside.clear();
        }
    }

    /// Puts one byte in its place: it goes on with the held sequence, ends
    /// it, or starts a new one. The scanner says what a sequence means. Where
    /// a sequence ends is decided here, by the rules of the same state
    /// machine, because the scanner is silent in three cases: a control byte
    /// that runs inside a sequence, a sequence that it ignores, and a
    /// character that an ESC cuts.
    fn place(&mut self, byte: u8, events: &mut Vec<Event>, out: &mut Processed) {
        const ESC: u8 = 0x1b;
        let aborts = byte == 0x18 || byte == 0x1a;
        match self.place {
            Place::Ground => {
                if byte == ESC {
                    // What is held is a cut character. It is over.
                    if !self.held.is_empty() {
                        self.finish(Verdict::Pass, out);
                    }
                    self.open(byte);
                    return;
                }
                // The bytes of one character stay together until it is whole,
                // so that a snapshot never falls between them.
                let more = match byte {
                    0x80..=0xbf if self.utf8_left > 0 => self.utf8_left - 1,
                    0xc2..=0xdf => 1,
                    0xe0..=0xef => 2,
                    0xf0..=0xf4 => 3,
                    _ => 0,
                };
                let starts_character = byte >= 0xc2 && more > 0;
                if (starts_character || byte < 0x80) && !self.held.is_empty() {
                    // What is held is a character that never got its end.
                    self.finish(Verdict::Pass, out);
                }
                self.held.push(byte);
                self.utf8_left = more;
                if byte == 0x05 {
                    // ENQ: the answerback query.
                    self.finish(Verdict::Query(Vec::new()), out);
                } else if more == 0 {
                    self.finish(Verdict::Pass, out);
                }
            }
            Place::Escape | Place::Csi => {
                self.held.push(byte);
                if byte == ESC {
                    // The unfinished sequence is dropped by every parser. It
                    // stays in front of the new one, as one piece.
                    self.place = Place::Escape;
                    return;
                }
                let dispatched = self.verdict_of(events);
                let ends = match (self.place, byte) {
                    _ if aborts => true,
                    (Place::Escape, b'[') => {
                        self.enter(Place::Csi, byte);
                        false
                    }
                    (Place::Escape, b']') => {
                        self.enter(Place::String(Kind::Osc), byte);
                        false
                    }
                    (Place::Escape, b'P') => {
                        self.enter(Place::String(Kind::Dcs), byte);
                        false
                    }
                    (Place::Escape, b'X' | b'^' | b'_') => {
                        self.enter(Place::String(Kind::Other), byte);
                        false
                    }
                    // Intermediate bytes of an escape sequence.
                    (Place::Escape, 0x20..=0x2f) => false,
                    (Place::Escape, 0x30..=0x7e) | (Place::Csi, 0x40..=0x7e) => true,
                    _ => false,
                };
                if ends || dispatched.is_some() {
                    // No verdict: a sequence that the parser ignores, or one that CAN or SUB cut.
                    self.finish(dispatched.unwrap_or(Verdict::Pass), out);
                } else if byte < 0x20 {
                    // A control byte that runs inside the sequence.
                    self.ran_inside.push(self.held.len() - 1);
                }
            }
            Place::String(kind) => {
                self.held.push(byte);
                let found = self.string_verdict(kind, events);
                if byte == ESC {
                    self.closing = Some(found.unwrap_or(Verdict::Pass));
                    self.place = Place::StringEnd(kind);
                } else if aborts || (byte == 0x07 && kind == Kind::Osc) {
                    self.finish(found.unwrap_or(Verdict::Pass), out);
                }
            }
            Place::StringEnd(kind) => {
                let closed = self.closing.take().unwrap_or(Verdict::Pass);
                if byte == b'\\' {
                    // The end of the string, in every well-formed stream.
                    self.held.push(byte);
                    let closed = if kind == Kind::Other && self.holds_graphics_query() {
                        Verdict::Query(Vec::new())
                    } else {
                        closed
                    };
                    self.finish(closed, out);
                    return;
                }
                // The string ended at its ESC, and that ESC opened a new
                // sequence. The ESC must stay in the log: it is what ends the
                // string for a viewer. So the new sequence has its first byte
                // in the log already, and it passes whole: if it is a query,
                // it is not blanked and the host does not answer it.
                self.finish(Verdict::Pass, out);
                self.opener = vec![ESC];
                self.place = Place::Escape;
                self.released = 1;
                self.place(byte, events, out);
            }
        }
    }

    /// Follows what `vt100` does with the saved cursor, before it runs the
    /// sequence: `ESC 7` saves the cursor of the screen in use. `CSI ? 1049 h`
    /// saves it too and empties the alternate screen, which forgets what was
    /// saved there. `ESC c` forgets everything.
    fn track_saved_cursor(&mut self, events: &[Event]) {
        for event in events {
            let screen = self.parser.screen();
            let active = usize::from(screen.alternate_screen());
            match event {
                Event::Esc { intermediates, byte: b'7' } if intermediates.is_empty() => {
                    self.saved_cursor[active] = Some(screen.cursor_position());
                    self.saved_colors = Some(screen.attributes_formatted().into_bytes());
                }
                Event::Esc { intermediates, byte: b'c' } if intermediates.is_empty() => {
                    self.saved_cursor = [None, None];
                    self.saved_colors = None;
                }
                Event::Csi {
                    params,
                    intermediates,
                    action: 'h',
                } if intermediates.as_slice() == b"?" && params.contains(&1049) => {
                    self.saved_cursor[active] = Some(screen.cursor_position());
                    self.saved_colors = Some(screen.attributes_formatted().into_bytes());
                    self.saved_cursor[1] = None;
                }
                _ => {}
            }
        }
    }

    /// A new sequence starts with this ESC.
    fn open(&mut self, esc: u8) {
        self.held.push(esc);
        self.opener = vec![esc];
        self.place = Place::Escape;
    }

    /// The byte after ESC said what kind of sequence this is.
    fn enter(&mut self, place: Place, byte: u8) {
        self.opener = vec![0x1b, byte];
        self.place = place;
    }

    /// What the scanner reported for a byte of an escape or CSI sequence.
    /// `None`: nothing was dispatched.
    fn verdict_of(&mut self, events: &mut Vec<Event>) -> Option<Verdict> {
        let mut verdict = None;
        for event in events.drain(..) {
            match event {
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
                    verdict = Some(if intermediates.is_empty() && byte == b'Z' {
                        // The terminal ID query.
                        Verdict::Query(Vec::new())
                    } else {
                        self.tracker.esc(&intermediates, byte);
                        Verdict::Pass
                    });
                }
                // A control byte that ran, or a part of a string: no verdict.
                _ => {}
            }
        }
        verdict
    }

    /// What the scanner reported for a byte of a string sequence. `None`:
    /// the string goes on, or it is of a kind that the scanner does not read.
    fn string_verdict(&mut self, kind: Kind, events: &mut Vec<Event>) -> Option<Verdict> {
        let mut verdict = None;
        for event in events.drain(..) {
            match event {
                Event::Osc { params, bell } => {
                    verdict = Some(match osc_query(&params, bell) {
                        Some(reply) => Verdict::Query(reply),
                        None => {
                            let borrowed: Vec<&[u8]> = params.iter().map(Vec::as_slice).collect();
                            self.tracker.osc(&borrowed);
                            Verdict::Pass
                        }
                    });
                }
                Event::Hook { intermediates, action } if kind == Kind::Dcs => {
                    self.dcs = Some(match (intermediates.as_slice(), action) {
                        (b"+", 'q') => Verdict::Query(b"\x1bP0+r\x1b\\".to_vec()),
                        (b"$", 'q') => Verdict::Query(b"\x1bP0$r\x1b\\".to_vec()),
                        _ => Verdict::Pass,
                    });
                }
                Event::Unhook => verdict = Some(self.dcs.take().unwrap_or(Verdict::Pass)),
                _ => {}
            }
        }
        verdict
    }

    /// Moves the finished sequence to the log, blanked when it is a query.
    fn finish(&mut self, verdict: Verdict, out: &mut Processed) {
        match verdict {
            // A query whose head is in the log already cannot be blanked. It
            // passes whole, and the host stays silent.
            Verdict::Query(reply) if self.released == 0 => {
                // A control byte that ran inside the query ran in the screen
                // model too. A viewer must run it as well, so it stays.
                let ran = std::mem::take(&mut self.ran_inside);
                out.log.extend(
                    self.held
                        .iter()
                        .enumerate()
                        .map(|(at, byte)| if ran.contains(&at) { *byte } else { 0 }),
                );
                out.replies.extend_from_slice(&reply);
                self.held.clear();
            }
            _ => out.log.append(&mut self.held),
        }
        self.released = 0;
        self.utf8_left = 0;
        self.ran_inside.clear();
        self.opener.clear();
        self.dcs = None;
        self.closing = None;
        self.place = Place::Ground;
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
        // After a character in the last column the model keeps the cursor
        // one past it, until the next character wraps. A terminal reports
        // the last column then.
        let (row, col) = (row + 1, col.min(self.cols - 1) + 1);
        let reply = match (intermediates, action) {
            (b"", 'n') if alone && first == 5 => "\x1b[0n".to_string(),
            (b"", 'n') if alone && first == 6 => format!("\x1b[{row};{col}R"),
            (b"?", 'n') if alone && first == 6 => format!("\x1b[?{row};{col};1R"),
            (b"", 'c') if alone && first == 0 => "\x1b[?62;22c".to_string(),
            (b">", 'c') if alone && first == 0 => "\x1b[>1;10;0c".to_string(),
            (b"=", 'c') if alone && first == 0 => String::new(),
            (b">", 'q') if alone && first == 0 => "\x1bP>|Bastion\x1b\\".to_string(),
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
        self.ran_inside.clear();
        std::mem::take(&mut self.held)
    }

    /// True when bytes of an unfinished sequence wait for `release_held`.
    pub fn holds(&self) -> bool {
        !self.held.is_empty()
    }

    // ponytail: a resize while the alternate screen is in use leaves the
    // saved bytes of the normal screen at the old size. A viewer of a
    // snapshot then sees the normal screen laid out for the old size after
    // the program leaves the alternate screen, until the shell draws again.
    pub fn resize(&mut self, cols: u16, rows: u16) {
        (self.cols, self.rows) = (cols.max(1), rows.max(1));
        self.parser.screen_mut().set_size(nonzero(self.rows), nonzero(self.cols));
        self.normal_changed = true;
        // A terminal drops the scroll region when its size changes.
        self.tracker.clear_scroll_region();
        for saved in self.saved_cursor.iter_mut().flatten() {
            *saved = (saved.0.min(self.rows - 1), saved.1.min(self.cols - 1));
        }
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
    // ponytail: the scroll region and the origin mode are kept as one value,
    // but a terminal keeps them for the normal screen and for the alternate
    // screen apart. A program that sets a region on one screen and then
    // switches without a reset of it (vim resets it) leaves a viewer of a
    // snapshot with a region that the host does not have, until the next
    // resize. Keep them for each screen when a real program shows this. The
    // random test of this file finds it in 55 of 40,000 outputs.
    // ponytail: a second known gap. A control byte that ran inside a sequence
    // that is still open (`ESC [ 1 2`, then a line feed, and no final byte
    // yet) is in the snapshot and also in the bytes that the viewer reads
    // after it, so that one viewer runs it twice. It needs output that was
    // cut in the middle of a sequence and a snapshot in that same moment.
    // The fix is a copy of the open sequence without such bytes, kept for
    // the snapshot. Do it when a view shows a line too low after a reset.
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
        // The contents can end with colors on. What follows moves the cursor
        // and may draw the last character of a full line again: with no colors.
        bytes.extend_from_slice(b"\x1b[m");
        // The cursor that `ESC 7` saved, with its colors, before the cursor
        // of now. A screen with no saved cursor has it at the top left.
        // ponytail: the origin mode that `ESC 7` also saves is not kept.
        let saved = self.saved_cursor[usize::from(screen.alternate_screen())];
        if saved.is_some() || self.saved_colors.is_some() {
            let (row, col) = saved.unwrap_or((0, 0));
            let (row, col) = (row.min(self.rows - 1), col.min(self.cols - 1));
            bytes.extend_from_slice(self.saved_colors.as_deref().unwrap_or_default());
            bytes.extend_from_slice(format!("\x1b[{};{}H\x1b7\x1b[m", row + 1, col + 1).as_bytes());
        }
        bytes.extend_from_slice(screen.cursor_state_formatted().as_bytes());
        // The origin mode last: with it on, a cursor position counts from the
        // top of the scroll region, and switching it on moves the cursor there.
        // ponytail: a cursor that waits to wrap at the end of a full line
        // loses that state here. Only with the origin mode on.
        if self.tracker.private_mode(6) == Some(true) {
            let (row, col) = screen.cursor_position();
            let top = self.tracker.scroll_region().map_or(1, |(top, _)| top.max(1));
            let row = (row + 1).saturating_sub(top - 1).max(1);
            bytes.extend_from_slice(format!("\x1b[?6h\x1b[{};{}H", row, col.min(self.cols - 1) + 1).as_bytes());
        }
        bytes.extend_from_slice(screen.attributes_formatted().as_bytes());
        // Inside an unfinished sequence the viewer reads its head again from
        // the log. Inside a very long one (a string with no end, megabytes of
        // an inline picture) it gets only the bytes that open it: its parser
        // is then in the same place, and it goes on at the end of the log.
        let behind = if self.released > SNAPSHOT_HEAD_BYTES {
            bytes.extend_from_slice(&self.opener);
            if matches!(self.place, Place::StringEnd(_)) {
                bytes.push(0x1b);
            }
            0
        } else {
            self.released
        };
        Snapshot {
            bytes,
            cols: self.cols,
            rows: self.rows,
            behind,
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
        // A program can keep its cursor above its last lines (an input box
        // with a status line under it). The notice comes after all of them.
        let (row, col) = self.parser.screen().cursor_position();
        let last_text = self
            .parser
            .screen()
            .rows(0, self.cols)
            .enumerate()
            .filter(|(_, text)| !text.trim().is_empty())
            .map(|(at, _)| at as u16)
            .last();
        let (row, col) = match last_text {
            Some(last) if last > row => (last, 0),
            _ => (row, col),
        };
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
    /// colors and no empty lines at the end. For `bastion term read`.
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

/// How many bytes at the head of `raw` are plain text: control bytes and
/// whole characters, up to the first ESC or ENQ. Between two sequences,
/// `place` puts each of them in the log as it is, and the scanner reports
/// only `Plain` for them. A cut or a broken character ends the run, so
/// that `place` sees its bytes one at a time.
fn plain_run(raw: &[u8]) -> usize {
    let mut at = 0;
    while let Some(&byte) = raw.get(at) {
        let len = match byte {
            0x05 | 0x1b => break,
            0x00..=0x7f => 1,
            0xc2..=0xdf => 2,
            0xe0..=0xef => 3,
            0xf0..=0xf4 => 4,
            _ => break,
        };
        match raw.get(at + 1..at + len) {
            Some(tail) if tail.iter().all(|byte| (0x80..=0xbf).contains(byte)) => at += len,
            _ => break,
        }
    }
    at
}

/// True for a sequence that only switches between the two screens.
fn switches_screen(event: &Event) -> bool {
    matches!(event, Event::Csi { params, intermediates, action: 'h' | 'l' }
        if intermediates.as_slice() == b"?" && params.iter().all(|p| *p == 47 || *p == 1049))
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

#[cfg(test)]
mod tests {
    use super::*;

    /// The way before plain runs: each byte alone, through the scanner and `place`.
    fn one_at_a_time(screen: &mut Screen, raw: &[u8]) -> Processed {
        let mut out = Processed::default();
        for &byte in raw {
            screen.process_byte(byte, &mut out);
        }
        out
    }

    /// Everything that a client can see of a screen: its snapshot, its
    /// state and its title.
    fn seen(screen: &Screen) -> (Snapshot, String, String) {
        (screen.snapshot(), screen.fingerprint(), screen.title().to_string())
    }

    /// Text, colours, UTF-8, the saved cursor, the alternate screen in and
    /// out, queries, broken characters, and an unfinished query at the end.
    fn varied() -> Vec<u8> {
        let mut raw = Vec::new();
        raw.extend_from_slice(b"$ ls\r\nplain text\tafter a tab\x07\x08\x7f\x0e\x0f\r\n");
        raw.extend_from_slice("caf\u{e9} \u{2500}\u{2502} \u{1f642} end\r\n".as_bytes());
        raw.extend_from_slice(b"\x1b[31mred\x1b[0m \x1b[1;32mbold green\x1b[m\r\n");
        raw.extend_from_slice(b"\x1b[5;3Hsaved\x1b7 moved\x1b8 back\r\n");
        raw.extend_from_slice(b"\x1b]0;a title\x07");
        raw.extend_from_slice(b"\x1b[?1049h\x1b[Halternate \xe2\x94\x80\x1b7\x1b[6n\x1b[?1049l");
        raw.extend_from_slice(b"back\x05\x1b[c after the queries\r\n");
        raw.extend_from_slice(b"broken \xff \x80 \xc3A \xe2\x94 \xf0\x9f\x99 \xe0\x80\x80 \xed\xa0\x80 \xc0\xaf\r\n");
        raw.extend_from_slice(b"\x1bP+q544e\x1b\\\x1b]11;?\x1b\\\x1b[12\x18cancelled\r\n");
        raw.extend_from_slice(b"\x1b[?1049h\x1b[2Jin alt\x1b[?1049l\x1b[?47hold alt\x1b[?47l");
        for line in 0..40 {
            raw.extend_from_slice(format!("line {line} \u{2500}\u{2500}\r\n").as_bytes());
        }
        raw.extend_from_slice(b"\x1b[6");
        raw
    }

    #[test]
    fn e05_plain_runs_give_what_one_byte_at_a_time_gives() {
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/recordings");
        let mut inputs = vec![(varied(), 30, 8)];
        for name in ["shell", "vim", "htop", "claude", "codex"] {
            let raw = std::fs::read(dir.join(format!("{name}.bin"))).expect("recording");
            let meta: serde_json::Value =
                serde_json::from_slice(&std::fs::read(dir.join(format!("{name}.json"))).expect("meta")).expect("JSON");
            let size = |key: &str| meta[key].as_u64().expect("a size") as u16;
            inputs.push((raw, size("cols"), size("rows")));
        }
        for (raw, cols, rows) in inputs {
            let mut before = Screen::new(cols, rows);
            let expected = one_at_a_time(&mut before, &raw);
            let expected_seen = seen(&before);
            let expected_held = before.release_held();

            // In one piece, one byte for each call, and in pieces of 1 to 7
            // bytes that cut characters and sequences.
            for piece in [raw.len().max(1), 1, 0] {
                let mut screen = Screen::new(cols, rows);
                let mut out = Processed::default();
                let (mut at, mut step) = (0, 1);
                while at < raw.len() {
                    let end = (at + if piece == 0 { step } else { piece }).min(raw.len());
                    let processed = screen.process(&raw[at..end]);
                    out.log.extend(processed.log);
                    out.replies.extend(processed.replies);
                    (at, step) = (end, step % 7 + 1);
                }
                assert_eq!(out, expected, "pieces of {piece}: the log and the answers");
                assert_eq!(seen(&screen), expected_seen, "pieces of {piece}: the screen");
                assert_eq!(screen.release_held(), expected_held, "pieces of {piece}: the held bytes");
            }
        }
    }

    #[test]
    fn e05_a_long_plain_run_leaves_no_large_buffer_behind() {
        let mut screen = Screen::new(80, 24);
        let mut raw = b"\x1b[31m".to_vec();
        raw.extend(std::iter::repeat_n(b'x', 64 * 1024));
        screen.process(&raw);
        // A replay of the log gives runs this long. Every terminal would keep
        // their room for its whole life.
        let kept = screen.collector.events.capacity();
        assert!(kept <= 16, "{kept} events of room kept after a plain run");
    }

    #[test]
    fn e05_plain_runs_agree_with_one_byte_at_a_time_in_random_output() {
        const PIECES: [&[u8]; 18] = [
            b"hello ",
            "w\u{e9}b \u{2502}\u{1f642}".as_bytes(),
            b"\r\n",
            b"\t\x08\x07",
            b"\x1b[1;31m",
            b"\x1b[0m",
            b"\x1b[2J",
            b"\x1b[?1049h",
            b"\x1b[?1049l",
            b"\x1b]0;title\x07",
            b"\x1b7",
            b"\x1b8",
            b"\x1b[6n",
            b"\x05",
            b"\xc3",
            b"\xe2\x94",
            b"\x80\xff",
            b"\x1b[12",
        ];
        let mut seed = 0x2545_f491_4f6c_dd1du64;
        let mut roll = |sides: usize| {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            ((seed >> 33) as usize) % sides
        };
        for round in 0..300 {
            let (mut new, mut old) = (Screen::new(20, 5), Screen::new(20, 5));
            for _ in 0..(5 + roll(20)) {
                let mut raw = Vec::new();
                for _ in 0..(1 + roll(6)) {
                    raw.extend_from_slice(PIECES[roll(PIECES.len())]);
                }
                assert_eq!(new.process(&raw), one_at_a_time(&mut old, &raw), "round {round}");
                // Sometimes the wait for the rest of a sequence runs out.
                if roll(5) == 0 {
                    assert_eq!(new.release_held(), old.release_held(), "round {round}");
                }
                assert_eq!(seen(&new), seen(&old), "round {round}");
            }
        }
    }
}
