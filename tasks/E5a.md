# E5a Mode tracker
Status: merged
Part: 1   Wave: 1   Writer: builder   Needs: Step 0

Goal: Write the mode tracker: a small struct that remembers the terminal modes that the `vt100` crate forgets, and that can write the bytes that set them again.

Contract:
- `CONTRACTS.md` section 7.6, item 5.
- The doc comments in `engine/term/src/modes.rs`. They list every sequence that the tracker reacts to, and the exact output of `restore`.

You may change:
- engine/term/src/modes.rs

You must not change: everything else. Never a test that existed before or a `Cargo.toml`.

Tests that exist and must pass: every `e05a_` test in `engine/term/tests/e05a_modes.rs`. Run `cd engine && cargo test -p bastion-term e05a_`.

Tests that you add: a `#[cfg(test)] mod tests` in `modes.rs` for cases that the acceptance tests do not reach, for example several modes in one sequence where one is in the left-out list. Names start with `e05a_`.

Done when:
- `scripts/gate.sh E5a --rust` prints `GATE PASSED`.
- No `not_built("E5a")` is left.

Not in this card: a parser. The caller parses with the `vte` crate and calls `csi`, `esc` and `osc` for each finished sequence. You never see raw bytes. Not here either: the screen, the cursor, colors, the answers to queries.

Traps:
- The struct derives `Debug, Clone, PartialEq, Eq, Default`, and `ModeTracker::new()` must equal `ModeTracker::default()`. So keep only fields whose default is the start state, and use a `BTreeMap<u16, bool>` for the private modes: it keeps them in rising order for `restore`, and two equal states compare equal.
- `intermediates` holds the private marker first. So `CSI ? 1004 h` arrives as `csi(&[1004], b"?", 'h')`, and a plain `CSI 4 h` arrives with empty `intermediates`: ignore it.
- `CSI ? Pm $ p` is a query (intermediates `?$`), not a mode change. Ignore it.
- `restore` writes escape sequences as bytes: `CSI` is `ESC [` (`0x1b 0x5b`), `OSC` is `ESC ]`, `BEL` is `0x07`. Numbers are decimal with no padding.
- `restore` leaves out the modes 1, 9, 25, 47, 1000, 1002, 1003, 1005, 1006, 1049, 2004 and 2026. Mode 6 is written. They are still remembered and `private_mode` still returns them.
- The keyboard stack holds at most `bastion_core::limits::KEYBOARD_STACK_MAX` entries. A push on a full stack removes the oldest entry first.
- The title is text. Join the parts after the first with `;`, read the bytes with `String::from_utf8_lossy`, then cut to `bastion_core::limits::TITLE_MAX_BYTES` bytes at a character border (`str::is_char_boundary`).
- A scroll region with a top of 2 or more and no bottom is kept as `(top, 0)`, and `restore` writes it as `CSI top r`.
- The soft reset `CSI ! p` arrives as `csi(&[], b"!", 'p')`. It clears everything except the title. `ESC c` arrives as `esc(b"", b'c')` and clears everything.

Review: merged in round 1. Builder time of the first round: 61 seconds. The lead ran check-card, the Rust gate and the e05a tests, and read the file. One note, fixed by the lead after the merge: a change with mode 3 (remove bits) on an empty keyboard stack pushed the flags instead of 0.
