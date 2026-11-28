//! Acceptance tests of card E5a: the mode tracker. CONTRACTS.md section 7.6
//! and the doc comments of `modes.rs`.

use bastion_term::modes::ModeTracker;

#[test]
fn e05a_a_new_tracker_is_in_the_start_state() {
    let tracker = ModeTracker::new();
    assert_eq!(tracker.private_mode(1004), None);
    assert_eq!(tracker.keyboard_flags(), 0);
    assert_eq!(tracker.scroll_region(), None);
    assert_eq!(tracker.title(), "");
    assert_eq!(tracker.restore(), b"");
    assert_eq!(tracker, ModeTracker::default());
}

#[test]
fn e05a_private_modes_are_remembered() {
    let mut tracker = ModeTracker::new();
    tracker.csi(&[1004], b"?", 'h');
    tracker.csi(&[7, 2026, 12], b"?", 'l');
    tracker.csi(&[2026], b"?", 'h');
    assert_eq!(tracker.private_mode(1004), Some(true));
    assert_eq!(tracker.private_mode(7), Some(false));
    assert_eq!(tracker.private_mode(12), Some(false));
    assert_eq!(tracker.private_mode(2026), Some(true));
    assert_eq!(tracker.private_mode(25), None);

    // Without the "?" these are ANSI modes, which the tracker ignores.
    tracker.csi(&[4], b"", 'h');
    assert_eq!(tracker.private_mode(4), None);
}

#[test]
fn e05a_restore_writes_modes_in_rising_order_and_leaves_some_out() {
    let mut tracker = ModeTracker::new();
    tracker.csi(&[2004, 1004, 1049, 25, 1], b"?", 'h');
    tracker.csi(&[7], b"?", 'l');
    tracker.csi(&[2026, 1000, 1002, 1003, 1005, 1006, 9, 6, 47], b"?", 'h');
    tracker.csi(&[12], b"?", 'h');
    // 1, 9, 25, 47, 1000, 1002, 1003, 1005, 1006, 1049 and 2004 belong to
    // vt100. 2026 holds only while a program draws. Mode 6 (origin mode)
    // changes what a cursor position means, so the screen model writes it
    // itself, after the cursor (`Screen::snapshot`).
    assert_eq!(tracker.restore(), b"\x1b[?7l\x1b[?12h\x1b[?1004h");
    assert_eq!(tracker.private_mode(6), Some(true));
}

#[test]
fn e05a_keyboard_stack() {
    let mut tracker = ModeTracker::new();
    tracker.csi(&[1], b">", 'u');
    assert_eq!(tracker.keyboard_flags(), 1);
    tracker.csi(&[5], b">", 'u');
    assert_eq!(tracker.keyboard_flags(), 5);
    assert_eq!(tracker.restore(), b"\x1b[>1u\x1b[>5u", "one push for each entry, from the bottom");

    tracker.csi(&[8, 2], b"=", 'u');
    assert_eq!(tracker.keyboard_flags(), 13, "mode 2 adds bits");
    tracker.csi(&[4, 3], b"=", 'u');
    assert_eq!(tracker.keyboard_flags(), 9, "mode 3 removes bits");
    tracker.csi(&[3], b"=", 'u');
    assert_eq!(tracker.keyboard_flags(), 3, "no mode sets the flags");
    tracker.csi(&[7, 1], b"=", 'u');
    assert_eq!(tracker.keyboard_flags(), 7, "mode 1 sets the flags");

    tracker.csi(&[], b"<", 'u');
    assert_eq!(tracker.keyboard_flags(), 1, "a pop with no number takes one entry");
    tracker.csi(&[5], b"<", 'u');
    assert_eq!(
        tracker.keyboard_flags(),
        0,
        "a pop of more entries than there are empties the stack"
    );
    assert_eq!(tracker.restore(), b"");

    tracker.csi(&[2], b"=", 'u');
    assert_eq!(tracker.keyboard_flags(), 2, "a change on an empty stack makes the first entry");
    tracker.csi(&[0], b"<", 'u');
    assert_eq!(tracker.keyboard_flags(), 0, "a pop of 0 takes one entry");

    // To remove bits from an empty stack leaves 0.
    let mut empty = ModeTracker::new();
    empty.csi(&[5, 3], b"=", 'u');
    assert_eq!(empty.keyboard_flags(), 0);

    // The query `CSI ? u` changes nothing.
    tracker.csi(&[4], b">", 'u');
    tracker.csi(&[], b"?", 'u');
    assert_eq!(tracker.keyboard_flags(), 4);
}

#[test]
fn e05a_keyboard_stack_is_bounded() {
    let max = bastion_core::limits::KEYBOARD_STACK_MAX;
    assert_eq!(max, 16);
    let mut tracker = ModeTracker::new();
    for flags in 1..=(max as u16 + 3) {
        tracker.csi(&[flags], b">", 'u');
    }
    assert_eq!(tracker.keyboard_flags(), max as u16 + 3, "the newest entry is on top");
    let pushes = tracker.restore().split(|b| *b == b'u').filter(|part| !part.is_empty()).count();
    assert_eq!(pushes, max, "a full stack drops its oldest entry");
    assert!(tracker.restore().starts_with(b"\x1b[>4u"), "entries 1, 2 and 3 were dropped");
}

#[test]
fn e05a_scroll_region() {
    let mut tracker = ModeTracker::new();
    tracker.csi(&[2, 20], b"", 'r');
    assert_eq!(tracker.scroll_region(), Some((2, 20)));
    assert_eq!(tracker.restore(), b"\x1b[2;20r");
    tracker.csi(&[], b"", 'r');
    assert_eq!(tracker.scroll_region(), None, "no parameters: no region");
    tracker.csi(&[5, 10], b"", 'r');
    tracker.csi(&[1], b"", 'r');
    assert_eq!(tracker.scroll_region(), None, "a top of 1 with no bottom: no region");
    tracker.csi(&[5, 10], b"", 'r');
    tracker.csi(&[0], b"", 'r');
    assert_eq!(tracker.scroll_region(), None, "a top of 0 with no bottom: no region");

    // A top with no bottom: from that row to the last row.
    tracker.csi(&[5], b"", 'r');
    assert_eq!(tracker.scroll_region(), Some((5, 0)));
    assert_eq!(tracker.restore(), b"\x1b[5r");
    tracker.csi(&[5, 0], b"", 'r');
    assert_eq!(tracker.scroll_region(), Some((5, 0)));
    tracker.csi(&[], b"", 'r');

    // `CSI ? r` restores private modes in xterm. It is not a scroll region.
    tracker.csi(&[3, 9], b"?", 'r');
    assert_eq!(tracker.scroll_region(), None);
}

#[test]
fn e05a_title() {
    let mut tracker = ModeTracker::new();
    tracker.osc(&[b"0", b"first"]);
    assert_eq!(tracker.title(), "first");
    tracker.osc(&[b"2", b"vim CONTRACTS.md"]);
    assert_eq!(tracker.title(), "vim CONTRACTS.md");
    tracker.osc(&[b"1", b"icon name only"]);
    tracker.osc(&[b"8", b"", b"https://example.com"]);
    tracker.osc(&[b"2"]);
    tracker.osc(&[]);
    assert_eq!(tracker.title(), "vim CONTRACTS.md", "other OSC sequences change nothing");
    tracker.osc(&[b"2", b"caf\xc3\xa9 \xff"]);
    assert_eq!(
        tracker.title(),
        "caf\u{e9} \u{fffd}",
        "bytes that are not UTF-8 become the replacement character"
    );
    assert_eq!(tracker.restore(), "\x1b]2;caf\u{e9} \u{fffd}\x07".as_bytes());
    tracker.osc(&[b"2", b""]);
    assert_eq!(tracker.restore(), b"", "an empty title is not written");

    // The parser cut the title at each `;`: the parts are joined again.
    tracker.osc(&[b"0", b"make", b" test", b""]);
    assert_eq!(tracker.title(), "make; test;");

    // A title over the limit is cut at a character border.
    let max = bastion_core::limits::TITLE_MAX_BYTES;
    assert_eq!(max, 256);
    let long = "\u{e9}".repeat(200);
    tracker.osc(&[b"2", long.as_bytes()]);
    assert_eq!(
        tracker.title(),
        "\u{e9}".repeat(128),
        "400 bytes of a 2-byte letter are cut to 256 bytes"
    );
    let odd = format!("a{long}");
    tracker.osc(&[b"2", odd.as_bytes()]);
    assert_eq!(tracker.title().len(), 255, "never cut inside a character");
}

#[test]
fn e05a_restore_order_is_modes_keyboard_region_title() {
    let mut tracker = ModeTracker::new();
    tracker.osc(&[b"2", b"t"]);
    tracker.csi(&[3, 9], b"", 'r');
    tracker.csi(&[3], b">", 'u');
    tracker.csi(&[1004], b"?", 'h');
    assert_eq!(tracker.restore(), b"\x1b[?1004h\x1b[>3u\x1b[3;9r\x1b]2;t\x07");
}

#[test]
fn e05a_resets() {
    let mut full = ModeTracker::new();
    full.osc(&[b"2", b"keep me"]);
    full.csi(&[3, 9], b"", 'r');
    full.csi(&[3], b">", 'u');
    full.csi(&[1004], b"?", 'h');

    let mut soft = full.clone();
    soft.csi(&[], b"!", 'p');
    assert_eq!(soft.private_mode(1004), None);
    assert_eq!(soft.keyboard_flags(), 0);
    assert_eq!(soft.scroll_region(), None);
    assert_eq!(soft.title(), "keep me", "the soft reset keeps the title");

    let mut hard = full.clone();
    hard.esc(b"", b'c');
    assert_eq!(hard, ModeTracker::new(), "ESC c is a full reset");

    let mut other = full.clone();
    other.esc(b"", b'7');
    other.esc(b"(", b'B');
    other.esc(b"", b'=');
    assert_eq!(other, full, "other escape sequences change nothing");

    full.reset();
    assert_eq!(full, ModeTracker::new());
}

#[test]
fn e05a_other_sequences_are_ignored() {
    let mut tracker = ModeTracker::new();
    tracker.csi(&[1, 31], b"", 'm');
    tracker.csi(&[2], b"", 'J');
    tracker.csi(&[6], b"", 'n');
    tracker.csi(&[4], b" ", 'q');
    tracker.csi(&[0], b">", 'c');
    tracker.csi(&[2026], b"?$", 'p');
    assert_eq!(tracker, ModeTracker::new());
}
