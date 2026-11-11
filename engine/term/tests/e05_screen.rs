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
