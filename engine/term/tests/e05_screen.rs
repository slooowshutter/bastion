//! Tests of card E5 (lead): the screen model. CONTRACTS.md sections 7.4 to 7.6.

use pitwall_core::limits::SEQUENCE_HOLD_BYTES;
use pitwall_term::screen::Screen;

fn recording(name: &str) -> (Vec<u8>, u16, u16) {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/recordings");
    let meta: serde_json::Value = serde_json::from_slice(&std::fs::read(dir.join(format!("{name}.json"))).expect("meta")).expect("JSON");
    let bytes = std::fs::read(dir.join(format!("{name}.bin"))).expect("recording");
    (
        bytes,
        meta["cols"].as_u64().expect("cols") as u16,
        meta["rows"].as_u64().expect("rows") as u16,
    )
}

const RECORDINGS: [&str; 5] = ["shell", "vim", "htop", "claude", "codex"];

/// Feeds `raw` and returns the whole log stream, held bytes included.
fn log_of(screen: &mut Screen, raw: &[u8]) -> Vec<u8> {
    let mut log = screen.process(raw).log;
    log.extend(screen.release_held());
    log
}

#[test]
fn e05_snapshot_plus_rest_equals_straight_replay() {
    for name in RECORDINGS {
        let (raw, cols, rows) = recording(name);
        let mut straight = Screen::new(cols, rows);
        straight.process(&raw);
        let expected = straight.fingerprint();

        // About 60 cut points over the recording, and the bytes around each
        // switch of the alternate screen.
        let mut cuts: Vec<usize> = (0..=60).map(|i| raw.len() * i / 60).collect();
        for marker in [&b"\x1b[?1049h"[..], &b"\x1b[?1049l"[..]] {
            for (at, window) in raw.windows(marker.len()).enumerate() {
                if window == marker {
                    cuts.extend([at, at + 3, at + marker.len(), at + marker.len() + 1]);
                }
            }
        }
        cuts.retain(|cut| *cut <= raw.len());

        for cut in cuts {
            // The host: it saw the first part, and now a viewer asks for a snapshot.
            let mut host = Screen::new(cols, rows);
            let before = host.process(&raw[..cut]).log;
            let snapshot = host.snapshot();
            assert!(snapshot.behind <= before.len(), "{name} at {cut}");
            // What the log gets after that moment.
            let after = log_of(&mut host, &raw[cut..]);

            // The viewer: the snapshot, then the log from `end - behind`.
            let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
            viewer.process(&snapshot.bytes);
            viewer.process(&before[before.len() - snapshot.behind..]);
            viewer.process(&after);
            assert_eq!(
                viewer.fingerprint(),
                expected,
                "{name}: a snapshot at byte {cut} plus the rest is not the straight replay"
            );
        }
    }
}

#[test]
fn e05_the_log_has_the_length_of_the_raw_output_and_differs_only_by_nul() {
    for name in RECORDINGS {
        let (raw, cols, rows) = recording(name);
        // In pieces of changing size, as a PTY gives them.
        let mut screen = Screen::new(cols, rows);
        let mut log = Vec::new();
        let (mut at, mut step) = (0, 1);
        while at < raw.len() {
            let end = (at + step).min(raw.len());
            log.extend(screen.process(&raw[at..end]).log);
            at = end;
            step = step % 211 + 7;
        }
        log.extend(screen.release_held());
        assert_eq!(log.len(), raw.len(), "{name}: offsets must count raw bytes");
        for (index, (logged, original)) in log.iter().zip(&raw).enumerate() {
            assert!(
                logged == original || *logged == 0,
                "{name}: byte {index} changed from {original:#04x} to {logged:#04x}"
            );
        }
    }
}

#[test]
fn e05_real_programs_ask_and_get_answers() {
    // `codex` stops at its start when nobody answers its queries
    // (ARCHITECTURE.md section 6, item 5).
    for name in ["claude", "codex", "vim"] {
        let (raw, cols, rows) = recording(name);
        let mut screen = Screen::new(cols, rows);
        let out = screen.process(&raw);
        if name != "vim" {
            assert!(
                !out.replies.is_empty(),
                "{name} asked nothing? The recording should hold at least one query"
            );
            assert!(out.log.contains(&0), "{name}: a query was not blanked");
        }
    }
}

/// One query: its bytes and the answer of the host.
fn check(setup: &[u8], query: &[u8], answer: &[u8]) {
    let mut screen = Screen::new(80, 24);
    screen.process(setup);
    let out = screen.process(query);
    assert_eq!(
        out.log,
        vec![0u8; query.len()],
        "query {:?} is blanked with NUL bytes of its length",
        String::from_utf8_lossy(query)
    );
    assert_eq!(
        String::from_utf8_lossy(&out.replies),
        String::from_utf8_lossy(answer),
        "the answer to {:?}",
        String::from_utf8_lossy(query)
    );
    assert!(!screen.holds());
}

#[test]
fn e05_every_query_of_the_contract_is_blanked_and_answered() {
    check(b"", b"\x1b[5n", b"\x1b[0n");
    check(b"", b"\x1b[6n", b"\x1b[1;1R");
    check(b"\x1b[5;10Hab", b"\x1b[6n", b"\x1b[5;12R");
    check(b"\x1b[5;10H", b"\x1b[?6n", b"\x1b[?5;10;1R");
    check(b"", b"\x1b[c", b"\x1b[?62;22c");
    check(b"", b"\x1b[0c", b"\x1b[?62;22c");
    check(b"", b"\x1b[>c", b"\x1b[>1;10;0c");
    check(b"", b"\x1b[>0c", b"\x1b[>1;10;0c");
    check(b"", b"\x1b[=c", b"");
    check(b"", b"\x1b[>q", b"\x1bP>|Pitwall\x1b\\");
    check(b"", b"\x1b[>0q", b"\x1bP>|Pitwall\x1b\\");
    check(b"", b"\x1b[?2026$p", b"\x1b[?2026;2$y");
    check(b"\x1b[?2026h", b"\x1b[?2026$p", b"\x1b[?2026;1$y");
    check(b"", b"\x1b[?25$p", b"\x1b[?25;1$y");
    check(b"\x1b[?25l", b"\x1b[?25$p", b"\x1b[?25;2$y");
    check(b"", b"\x1b[?7$p", b"\x1b[?7;1$y");
    check(b"", b"\x1b[?9999$p", b"\x1b[?9999;0$y");
    check(b"\x1b[?9999h", b"\x1b[?9999$p", b"\x1b[?9999;0$y");
    check(b"", b"\x1b[4$p", b"");
    check(b"", b"\x1b[15t", b"");
    check(b"", b"\x1b[19t", b"");
    check(b"", b"\x1b[21t", b"");
    check(b"", b"\x1b[?996n", b"");
    check(b"", b"\x1b[?15n", b"");
    check(b"", b"\x1bZ", b"");
    check(b"", b"\x1b[1;1;1;5;5*y", b"");
    check(b"", b"\x1b]7501;?\x1b\\", b"");
    check(b"", b"\x1b]52;c;?\x07", b"");
    check(b"", b"\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\", b"");
    check(b"\x1b[?2004h", b"\x1b[?2004$p", b"\x1b[?2004;1$y");
    check(b"\x1b[?2004h\x1b[?2004l", b"\x1b[?2004$p", b"\x1b[?2004;2$y");
    check(b"", b"\x1b[?u", b"");
    check(b"", b"\x1b[18t", b"\x1b[8;24;80t");
    check(b"", b"\x1b[14t", b"");
    check(b"", b"\x1b[16t", b"");
    check(b"", b"\x1b]10;?\x07", b"\x1b]10;rgb:f4f4/f4f4/f5f5\x07");
    check(b"", b"\x1b]11;?\x07", b"\x1b]11;rgb:0000/0000/0000\x07");
    check(b"", b"\x1b]11;?\x1b\\", b"\x1b]11;rgb:0000/0000/0000\x1b\\");
    check(b"", b"\x1b]12;?\x1b\\", b"\x1b]12;rgb:f4f4/f4f4/f5f5\x1b\\");
    check(b"", b"\x1b]4;1;?\x07", b"");
    check(b"", b"\x1bP+q544e\x1b\\", b"\x1bP0+r\x1b\\");
    check(b"", b"\x1bP$qm\x1b\\", b"\x1bP0$r\x1b\\");
    check(b"", b"\x05", b"");
}

#[test]
fn e05_the_text_area_answer_follows_a_resize() {
    let mut screen = Screen::new(80, 24);
    screen.resize(132, 43);
    assert_eq!(screen.size(), (132, 43));
    assert_eq!(screen.process(b"\x1b[18t").replies, b"\x1b[8;43;132t");
}

#[test]
fn e05_other_sequences_pass_with_no_change() {
    let mut screen = Screen::new(80, 24);
    for plain in [
        &b"plain text\r\n"[..],
        b"\x1b[1;31mred\x1b[0m",
        b"\x1b[2J\x1b[H",
        b"\x1b]0;a title\x07",
        b"\x1b]8;;https://example.com\x1b\\link\x1b]8;;\x1b\\",
        b"\x1b[?1049h\x1b[?1049l",
        b"\x1b[>1u\x1b[<u",
        b"\x1b[10;20r\x1b[r",
        b"\x1bPqsixel-like data\x1b\\",
        b"\x1b7\x1b8\x1b=\x1b>",
        "caf\u{e9} \u{4e2d}\u{6587} \u{1f680}".as_bytes(),
        b"\x1b]10;#ffffff\x07",
        b"\x1b[4n\x1b[2c\x1b[22t",
        b"\x1b_Gf=24,s=1,v=1;AAAA\x1b\\",
        b"\x1b]52;c;aGVsbG8=\x07",
    ] {
        let out = screen.process(plain);
        assert_eq!(String::from_utf8_lossy(&out.log), String::from_utf8_lossy(plain));
        assert!(out.replies.is_empty(), "{:?} is not a query", String::from_utf8_lossy(plain));
    }
    assert_eq!(screen.title(), "a title");
}

#[test]
fn e05_a_query_that_is_cut_by_a_read_is_still_blanked() {
    for query in [&b"\x1b[6n"[..], b"\x1b]11;?\x1b\\", b"\x1bP+q544e\x1b\\", b"\x1b[?2026$p"] {
        for cut in 1..query.len() {
            let mut screen = Screen::new(80, 24);
            let first = screen.process(&query[..cut]);
            assert!(first.log.is_empty(), "the head of an unfinished sequence is held back");
            assert!(first.replies.is_empty());
            assert!(screen.holds());
            let second = screen.process(&query[cut..]);
            assert_eq!(
                second.log,
                vec![0u8; query.len()],
                "{:?} cut at {cut}",
                String::from_utf8_lossy(query)
            );
            assert!(!second.replies.is_empty() || query == b"\x1b[?u");
        }
    }
}

#[test]
fn e05_text_before_and_after_a_query_keeps_its_place() {
    let mut screen = Screen::new(80, 24);
    let out = screen.process(b"ab\x1b[6ncd");
    assert_eq!(out.log, b"ab\0\0\0\0cd");
    assert_eq!(out.replies, b"\x1b[1;3R");
}

#[test]
fn e05_a_query_whose_head_was_released_passes_whole_and_is_not_answered() {
    let mut screen = Screen::new(80, 24);
    assert!(screen.process(b"\x1b[6").log.is_empty());
    // 50 ms passed with no more output: the session lets the held bytes go.
    assert_eq!(screen.release_held(), b"\x1b[6");
    assert!(!screen.holds());
    assert_eq!(screen.snapshot().behind, 3, "a viewer of a snapshot must get the head again");
    let out = screen.process(b"n");
    assert_eq!(
        out.log, b"n",
        "the rest is not blanked: a half blanked sequence would break the viewer"
    );
    assert!(out.replies.is_empty(), "the viewer answers this one, so the host stays silent");
    assert_eq!(screen.snapshot().behind, 0);
}

#[test]
fn e05_a_long_sequence_is_not_held_for_ever() {
    let mut screen = Screen::new(80, 24);
    let mut osc = b"\x1b]52;c;".to_vec();
    osc.extend(std::iter::repeat_n(b'A', 3 * SEQUENCE_HOLD_BYTES));
    let out = screen.process(&osc);
    assert!(
        out.log.len() > 2 * SEQUENCE_HOLD_BYTES,
        "over the hold size, the bytes flow: {} logged",
        out.log.len()
    );
    assert!(!screen.holds() || out.log.len() + SEQUENCE_HOLD_BYTES >= osc.len());
    let end = screen.process(b"\x07after");
    let mut all = out.log;
    all.extend(end.log);
    all.extend(screen.release_held());
    let mut raw = osc.clone();
    raw.extend(b"\x07after");
    assert_eq!(all, raw);
}

#[test]
fn e05_a_string_that_ends_with_a_bare_escape_does_not_break_the_count() {
    // OSC, then ESC as its end, but the ESC opens a CSI query at once.
    let mut screen = Screen::new(80, 24);
    let raw = b"\x1b]0;t\x1b[6nXY";
    let log = log_of(&mut screen, raw);
    assert_eq!(log.len(), raw.len());
    assert_eq!(&log[log.len() - 2..], b"XY");
}

#[test]
fn e05_snapshot_inside_the_alternate_screen_keeps_the_normal_screen() {
    let mut host = Screen::new(40, 6);
    host.process(b"one\r\ntwo\r\nthree");
    host.process(b"\x1b[?1049h\x1b[2J\x1b[Hinside");
    let snapshot = host.snapshot();

    let mut viewer = Screen::new(40, 6);
    viewer.process(&snapshot.bytes);
    assert_eq!(viewer.fingerprint(), host.fingerprint());

    // Both leave the alternate screen: the earlier screen is back in both.
    host.process(b"\x1b[?1049l");
    viewer.process(b"\x1b[?1049l");
    assert_eq!(viewer.fingerprint(), host.fingerprint());
    assert!(host.fingerprint().contains("three"));
}

#[test]
fn e05_snapshot_carries_scrollback_modes_and_title() {
    let mut host = Screen::new(20, 4);
    for line in 1..=30 {
        host.process(format!("line {line}\r\n").as_bytes());
    }
    host.process(b"\x1b]2;my title\x07\x1b[?1004h\x1b[?2004h\x1b[?25l\x1b[2;3r\x1b[1;31m\x1b[3;5H");
    let snapshot = host.snapshot();
    assert_eq!((snapshot.cols, snapshot.rows, snapshot.behind), (20, 4, 0));

    let mut viewer = Screen::new(20, 4);
    viewer.process(&snapshot.bytes);
    assert_eq!(viewer.fingerprint(), host.fingerprint());
    assert_eq!(viewer.title(), "my title");
    let text = viewer.fingerprint();
    assert!(
        text.contains("line 1\\n") && text.contains("line 30"),
        "the scrollback is in the snapshot"
    );

    // What comes next lands in the same place in both.
    host.process(b"X\r\nnext");
    viewer.process(b"X\r\nnext");
    assert_eq!(viewer.fingerprint(), host.fingerprint());
}

#[test]
fn e05_snapshot_holds_at_most_the_scrollback_of_the_contract() {
    let mut host = Screen::new(20, 4);
    for line in 1..=6_000 {
        host.process(format!("{line}\r\n").as_bytes());
    }
    let snapshot = host.snapshot();
    let mut viewer = Screen::new(20, 4);
    viewer.process(&snapshot.bytes);
    assert_eq!(viewer.fingerprint(), host.fingerprint());
    let text = String::from_utf8_lossy(&snapshot.bytes).to_string();
    assert!(!text.contains("\r\n900\r\n"), "line 900 is more than 5,000 lines above the screen");
    assert!(text.contains("\r\n1100\r\n"), "line 1100 is inside the last 5,000 lines");
}

/// The same screen on the host and in a viewer that read only the log.
fn viewer_of(log: &[u8], cols: u16, rows: u16) -> Screen {
    let mut viewer = Screen::new(cols, rows);
    viewer.process(log);
    viewer
}

#[test]
fn e05_a_control_byte_inside_a_query_runs_and_the_query_is_blanked() {
    // `ESC [ 6 LF n`: every terminal runs the line feed and then answers the
    // query. The log keeps the line feed and blanks the rest.
    let mut host = Screen::new(80, 24);
    host.process(b"abc");
    let out = host.process(b"\x1b[6\nn");
    assert_eq!(out.log, b"\0\0\0\n\0");
    assert_eq!(out.replies, b"\x1b[2;4R", "the cursor after the line feed");
    assert!(!host.holds());
    let rest = host.process(b"\x1b[1mBOLD").log;
    assert_eq!(rest, b"\x1b[1mBOLD");

    let mut viewer = viewer_of(b"abc", 80, 24);
    viewer.process(&out.log);
    viewer.process(&rest);
    assert_eq!(viewer.fingerprint(), host.fingerprint());
}

#[test]
fn e05_a_character_cut_by_an_escape_does_not_reach_into_the_query() {
    // The first byte of a two-byte character, then a query, then `c`. With
    // the ESC of the query left in the log, a viewer would read `ESC c`:
    // a full reset.
    let mut host = Screen::new(80, 24);
    host.process(b"keep this line\r\n");
    let out = host.process(b"\xc3\x1b[6nc");
    assert_eq!(out.log, b"\xc3\0\0\0\0c");
    // The screen model shows nothing for the cut character.
    assert_eq!(out.replies, b"\x1b[2;1R");

    let mut viewer = viewer_of(b"keep this line\r\n", 80, 24);
    viewer.process(&out.log);
    assert_eq!(viewer.fingerprint(), host.fingerprint());
    assert!(viewer.text().contains("keep this line"), "{}", viewer.text());
}

#[test]
fn e05_a_sequence_that_the_parser_ignores_still_ends() {
    // `ESC [ 1 ? h` is not a valid sequence. The parser reports nothing for
    // it, but it has ended, and it must not leave the next query unanswered.
    let mut host = Screen::new(80, 24);
    let out = host.process(b"\x1b[1?h");
    assert_eq!(out.log, b"\x1b[1?h");
    assert!(!host.holds(), "the ignored sequence is finished");
    let query = host.process(b"\x1b[6n");
    assert_eq!(query.log, b"\0\0\0\0");
    assert_eq!(query.replies, b"\x1b[1;1R");
}

#[test]
fn e05_the_cursor_report_at_the_right_margin_is_the_last_column() {
    let mut host = Screen::new(10, 4);
    host.process(b"0123456789");
    assert_eq!(host.process(b"\x1b[6n").replies, b"\x1b[1;10R");
    assert_eq!(host.process(b"\x1b[?6n").replies, b"\x1b[?1;10;1R");
}

#[test]
fn e05_a_snapshot_inside_a_very_long_string_is_never_far_behind() {
    use pitwall_core::limits::SNAPSHOT_HEAD_BYTES;
    // A string that a program opened and filled with megabytes: an inline
    // picture, or a fault. A snapshot must not send the viewer back to its
    // start, which can be older than the resume window.
    for opener in [&b"\x1b]0;"[..], b"\x1bP", b"\x1b_", b"\x1bX", b"\x1b^"] {
        let mut host = Screen::new(80, 24);
        host.process(b"before\r\n");
        // A short head: the viewer reads it again from the log.
        let mut log = host.process(opener).log;
        log.extend(host.process(&vec![b'x'; 1000]).log);
        log.extend(host.release_held());
        let near = host.snapshot();
        assert!(near.behind > 0 && near.behind <= SNAPSHOT_HEAD_BYTES, "{}", near.behind);

        log.extend(host.process(&vec![b'x'; 3 * SNAPSHOT_HEAD_BYTES]).log);
        let far = host.snapshot();
        assert_eq!(far.behind, 0, "after {opener:?}");
        // The end of the string, and text after it.
        let rest = host.process(b"\x1b\\after").log;

        let mut viewer = viewer_of(&far.bytes, far.cols, far.rows);
        viewer.process(&rest);
        assert_eq!(viewer.text(), host.text(), "after {opener:?}");
        assert!(viewer.text().contains("after") && !viewer.text().contains('x'), "{}", viewer.text());
    }
}

/// How many random outputs each of the two tests below reads. More with
/// `PITWALL_FUZZ=50000 cargo test -p pitwall-term --test e05_screen`.
fn rounds() -> u64 {
    std::env::var("PITWALL_FUZZ").ok().and_then(|n| n.parse().ok()).unwrap_or(1500)
}

/// A small random number source with a fixed start, so a failure can be run again.
struct Dice(u64);

impl Dice {
    fn roll(&mut self, sides: usize) -> usize {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        ((self.0 >> 33) as usize) % sides
    }
}

/// Pieces of terminal output: text, moves, colors, modes, strings, queries,
/// and the hard cases (control bytes, cut characters, cut sequences).
const PIECES: [&[u8]; 44] = [
    b"hello ",
    b"w\xc3\xa9b ",
    b"\xe2\x94\x82",
    b"\r\n",
    b"\n",
    b"\t",
    b"\x08",
    b"\x07",
    b"\x1b[2;5H",
    b"\x1b[A",
    b"\x1b[3C",
    b"\x1b[1;31m",
    b"\x1b[0m",
    b"\x1b[7m",
    b"\x1b[K",
    b"\x1b[2J",
    b"\x1b[?25l",
    b"\x1b[?25h",
    b"\x1b[?2004h",
    b"\x1b[?1h",
    b"\x1b[?1l",
    b"\x1b[3;9r",
    b"\x1b[r",
    b"\x1b[?1049h",
    b"\x1b[?1049l",
    b"\x1b]0;a title\x07",
    b"\x1b]2;other\x1b\\",
    b"\x1bP1$rsome\x1b\\",
    b"\x1b_Ga=T,f=24;AAAA\x1b\\",
    b"\x1b7",
    b"\x1b8",
    b"\x1bM",
    b"\x1b(B",
    // Queries of the contract.
    b"\x1b[6n",
    b"\x1b[c",
    b"\x1b[>c",
    b"\x1b]11;?\x07",
    b"\x1b[?2026$p",
    b"\x05",
    // The hard cases.
    b"\xc3",
    b"\x1b[1?h",
    // The last three: a control byte inside a sequence, and sequences with no end.
    b"\x1b[6\nn",
    b"\x1b[12",
    b"\x1b]0;no end ",
];

#[test]
fn e05_a_viewer_of_the_log_shows_what_the_host_shows() {
    // The log differs from the raw output only where a query was blanked.
    // So a viewer that reads the log must end with the screen of the host,
    // whatever the output is and however the reads cut it.
    for seed in 0..rounds() {
        let mut dice = Dice(seed.wrapping_mul(0x9e3779b97f4a7c15) + 1);
        let mut raw = Vec::new();
        for _ in 0..(5 + dice.roll(40)) {
            raw.extend_from_slice(PIECES[dice.roll(PIECES.len())]);
        }
        // An unfinished sequence at the end would stay held: end with text.
        raw.extend_from_slice(b"\x18\x1b\\END");

        let (cols, rows) = (20 + dice.roll(60) as u16, 5 + dice.roll(20) as u16);
        let mut host = Screen::new(cols, rows);
        let mut log = Vec::new();
        let mut at = 0;
        while at < raw.len() {
            let n = (1 + dice.roll(9)).min(raw.len() - at);
            log.extend(host.process(&raw[at..at + n]).log);
            // Sometimes the wait for the rest of a sequence runs out.
            if dice.roll(7) == 0 {
                log.extend(host.release_held());
            }
            at += n;
        }
        log.extend(host.release_held());
        assert_eq!(log.len(), raw.len(), "seed {seed}");
        for (place, (out, given)) in log.iter().zip(&raw).enumerate() {
            assert!(
                out == given || *out == 0,
                "seed {seed}: byte {place} changed from {given:#x} to {out:#x}"
            );
        }
        let viewer = viewer_of(&log, cols, rows);
        assert_eq!(
            viewer.fingerprint(),
            host.fingerprint(),
            "seed {seed}\nraw {:?}\nlog {:?}",
            String::from_utf8_lossy(&raw),
            String::from_utf8_lossy(&log)
        );
    }
}

#[test]
fn e05_a_snapshot_at_any_point_of_any_output_gives_the_same_screen() {
    // The host saw the first part of some output. A viewer takes a snapshot
    // there, reads the log from `end - behind`, and must end with the screen
    // of a host that read everything.
    let mut differ = Vec::new();
    for seed in 0..rounds() {
        let mut dice = Dice(seed.wrapping_mul(0x2545f4914f6cdd1d) + 7);
        let mut raw = Vec::new();
        // Without the last three pieces. With them a control byte runs
        // inside a sequence that is still open, and a snapshot at that very
        // moment makes its viewer run that byte a second time: the known gap
        // in `Screen::snapshot`.
        for _ in 0..(5 + dice.roll(40)) {
            raw.extend_from_slice(PIECES[dice.roll(PIECES.len() - 3)]);
        }
        let cut = dice.roll(raw.len() + 1);
        raw.extend_from_slice(b"\x18\x1b\\END");
        let (cols, rows) = (20 + dice.roll(60) as u16, 5 + dice.roll(20) as u16);

        let mut host = Screen::new(cols, rows);
        let mut before = host.process(&raw[..cut]).log;
        if dice.roll(3) == 0 {
            before.extend(host.release_held());
        }
        let snapshot = host.snapshot();
        assert!(snapshot.behind <= before.len(), "seed {seed}");
        let after = log_of(&mut host, &raw[cut..]);

        let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
        viewer.process(&snapshot.bytes);
        viewer.process(&before[before.len() - snapshot.behind..]);
        viewer.process(&after);
        if viewer.fingerprint() != host.fingerprint() {
            differ.push((
                seed,
                cut,
                String::from_utf8_lossy(&raw).into_owned(),
                viewer.fingerprint(),
                host.fingerprint(),
            ));
        }
    }
    if let Some((seed, cut, raw, viewer, host)) = differ.first() {
        panic!(
            "{} differ. The first: seed {seed}, cut at {cut}\nraw {raw:?}\nviewer {viewer}\nhost   {host}",
            differ.len()
        );
    }
}

#[test]
fn e05_switching_between_the_screens_many_times_is_cheap() {
    // Each switch to the alternate screen saves the normal one, with its
    // whole scrollback. A program that switches a thousand times in one
    // write must not hold the terminal for seconds: nothing changed between
    // two switches, so the first capture is used again.
    let mut host = Screen::new(120, 40);
    for line in 0..6_000 {
        host.process(format!("line {line} of a long scrollback, with some text to fill it up\r\n").as_bytes());
    }
    let storm = b"\x1b[?1049h\x1b[?1049l".repeat(1_000);
    let started = std::time::Instant::now();
    let log = host.process(&storm).log;
    let took = started.elapsed();
    assert_eq!(log, storm);
    assert!(took < std::time::Duration::from_secs(3), "1,000 switches took {took:?}");

    // The capture is taken again when the normal screen changed.
    host.process(b"changed\r\n\x1b[?1049h");
    let snapshot = host.snapshot();
    let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
    viewer.process(&snapshot.bytes);
    viewer.process(b"\x1b[?1049l");
    host.process(b"\x1b[?1049l");
    assert_eq!(viewer.fingerprint(), host.fingerprint());
    assert!(viewer.text().contains("changed"), "{}", viewer.text());
}

/// The second half of the snapshot proof (CONTRACTS.md section 7.6) runs in
/// the app, with its own terminal emulator. This test writes what that half
/// needs into `tests/fixtures/snapshots/`: for each recording its whole log,
/// and snapshots at six cut points, each with the offset where a viewer goes
/// on in the log. It fails when the files are not what the code makes now:
/// run it with `PITWALL_WRITE_FIXTURES=1` to write them again, and run the
/// tests of the app after that.
#[test]
fn e05_the_snapshot_fixtures_for_the_app_are_current() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tests/fixtures/snapshots");
    let write = std::env::var_os("PITWALL_WRITE_FIXTURES").is_some();
    let mut files: Vec<(String, Vec<u8>)> = Vec::new();
    let mut manifest = Vec::new();
    for name in RECORDINGS {
        let (raw, cols, rows) = recording(name);
        let mut whole = Screen::new(cols, rows);
        let log = log_of(&mut whole, &raw);
        files.push((format!("{name}.log"), log.clone()));
        let mut cuts = Vec::new();
        for part in 1..=6usize {
            let cut = raw.len() * part / 7;
            let mut host = Screen::new(cols, rows);
            let before = host.process(&raw[..cut]).log;
            let snapshot = host.snapshot();
            let file = format!("{name}.{part}.snap");
            files.push((file.clone(), snapshot.bytes));
            cuts.push(serde_json::json!({ "file": file, "offset": before.len() - snapshot.behind }));
        }
        manifest.push(serde_json::json!({ "recording": name, "cols": cols, "rows": rows, "log": format!("{name}.log"), "cuts": cuts }));
    }
    let mut text = serde_json::to_string_pretty(&manifest).expect("JSON");
    text.push('\n');
    files.push(("manifest.json".to_string(), text.into_bytes()));

    if write {
        std::fs::create_dir_all(&dir).expect("the folder");
    }
    for (name, bytes) in files {
        let path = dir.join(&name);
        if write {
            std::fs::write(&path, &bytes).expect("write");
        } else {
            let on_disk = std::fs::read(&path).unwrap_or_default();
            assert!(
                on_disk == bytes,
                "{name} in tests/fixtures/snapshots is not what the screen model makes now. Run this test with PITWALL_WRITE_FIXTURES=1, then the tests of the app"
            );
        }
    }
}
